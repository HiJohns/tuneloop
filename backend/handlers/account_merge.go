package handlers

// #2445: local tuneloop cache migration for an IAM account merge (X→Y).
//
// IAM is authoritative and already moved user_org_relations (including
// functional roles) and marked X obsolete. The local staff tables below are
// keyed by the LOCAL users.id (not IAM sub), so they must follow:
//   - site_members.user_id
//   - merchant_members.user_id
//   - technician_profiles.user_id
// Business data (orders/points/notifications) intentionally stays with X for
// audit; only the staff identity moves to Y.

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/lib/pq"
	"gorm.io/gorm"

	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

const zeroUUID = "00000000-0000-0000-0000-000000000000"

// findLocalUserByIAMSub resolves the local cache row for an IAM subject.
// Legacy rows may store the IAM sub directly in users.id (without iam_sub).
func findLocalUserByIAMSub(tx *gorm.DB, iamSub string) (*models.User, error) {
	var u models.User
	if err := tx.Where("iam_sub = ?", iamSub).First(&u).Error; err == nil {
		return &u, nil
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}
	// Legacy rows may store the IAM sub in users.id. Only attempt this when
	// the subject is a UUID — Postgres rejects a cast otherwise (22P02).
	if _, parseErr := uuid.Parse(iamSub); parseErr == nil {
		if err := tx.Where("id = ?", iamSub).First(&u).Error; err == nil {
			return &u, nil
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, err
		}
	}
	return nil, gorm.ErrRecordNotFound
}

// staffMigrationResult is the per-table outcome of moving X's staff rows to Y
// (#2794 B2.3): the rows that followed the merge, the rows deliberately left on
// the retired X because IAM does not grant that organization, and the org ids we
// actually migrated into (used to pick the derived primary role).
type staffMigrationResult struct {
	Migrated int
	Skipped  int
	Orgs     []string
}

func (r *staffMigrationResult) merge(other staffMigrationResult) {
	r.Migrated += other.Migrated
	r.Skipped += other.Skipped
	r.Orgs = append(r.Orgs, other.Orgs...)
}

// mergeLocalOutcome (#3297) reports what the local merge actually changed, so
// syncMergedAccountLocal can mirror the same fact into IAM (users.name is the
// local cache of the IAM account name).
type mergeLocalOutcome struct {
	// StaffName is the admin-assigned staff name that followed the merge
	// ("" = nothing to mirror).
	StaffName string
}

// nameTransferVerdict collapses the outcome into the audited value.
func (o mergeLocalOutcome) nameTransferVerdict() string {
	if strings.TrimSpace(o.StaffName) != "" {
		return "migrated"
	}
	return "none"
}

// syncMergedAccountLocal (#2794 B3) reads the IAM authority of the surviving
// account and mirrors the merge into the local cache.
//
// Every production entry point (wechat-bind/merge, WxMergeCurrentUser and the
// user.account_merged callback) goes through this one helper: reading the
// authority at each call site is exactly how the local cache drifted above IAM
// after #2445/#2567. A failed read is returned to the caller — never downgraded
// to "no relations", which would silently drop a real IAM grant.
func syncMergedAccountLocal(db *gorm.DB, fromIAMSub, toIAMSub string) error {
	iamClient := services.NewIAMClient()
	authority, err := iamClient.GetUserRelations(toIAMSub)
	if err != nil {
		return fmt.Errorf("read IAM relations for merged account %s: %w", toIAMSub, err)
	}
	outcome, err := migrateMergedAccountLocalOutcome(db, fromIAMSub, toIAMSub, authority)
	if err != nil {
		return err
	}
	if outcome.StaffName == "" {
		return nil
	}
	// #3297: mirror the name into IAM after the local transaction committed —
	// users.name is a cache of the IAM account name, so a local-only write is
	// overwritten by the next /users/me shadow sync. A mirror failure is
	// returned (never logged and dropped): the caller reports local_sync=false
	// and the user.account_merged callback replays, which retries the mirror.
	if err := iamClient.UpdateUser(toIAMSub, &services.UpdateUserRequest{Name: outcome.StaffName}); err != nil {
		return fmt.Errorf("mirror admin-assigned staff name to IAM user %s: %w", toIAMSub, err)
	}
	return nil
}

// migrateMergedAccountLocal moves staff rows from X's local user to Y's local
// user, following the IAM authority of the merge.
//
// authority is the post-merge ACTIVE relation set of Y and is the only input
// deciding whether a staff row follows the merge: IAM grants the organization
// (relation role OWNER/ADMIN/STAFF, or a canonical functional role code) → the
// row moves; otherwise it stays on the retired X (#2794 D3, fail-closed). An
// empty slice therefore means "IAM grants nothing".
//
// Idempotent: a second run finds no rows for X, re-asserts the cache/mirror and
// records no second ACCOUNT_MERGE audit (status CAS, #2794 B2.5).
func migrateMergedAccountLocal(db *gorm.DB, fromIAMSub, toIAMSub string, authority []services.UserOrgRelation) error {
	_, err := migrateMergedAccountLocalOutcome(db, fromIAMSub, toIAMSub, authority)
	return err
}

// migrateMergedAccountLocalOutcome is migrateMergedAccountLocal plus the
// post-merge facts the caller must mirror outside the transaction (#3297: the
// admin-assigned staff name that moved with the staff identity).
func migrateMergedAccountLocalOutcome(db *gorm.DB, fromIAMSub, toIAMSub string, authority []services.UserOrgRelation) (mergeLocalOutcome, error) {
	var outcome mergeLocalOutcome
	fromIAMSub = strings.TrimSpace(fromIAMSub)
	toIAMSub = strings.TrimSpace(toIAMSub)
	if fromIAMSub == "" || toIAMSub == "" {
		return outcome, fmt.Errorf("migrateMergedAccountLocal: empty iam_sub (from=%q to=%q)", fromIAMSub, toIAMSub)
	}
	if fromIAMSub == toIAMSub {
		return outcome, fmt.Errorf("migrateMergedAccountLocal: cannot merge %s into itself", fromIAMSub)
	}

	err := db.Transaction(func(tx *gorm.DB) error {
		fromUser, err := findLocalUserByIAMSub(tx, fromIAMSub)
		if errors.Is(err, gorm.ErrRecordNotFound) {
			// Nothing cached locally for X — still ensure Y exists? No local
			// staff rows can point at X if X has no local row.
			log.Printf("[AccountMerge] local X not found (iam_sub=%s); nothing to migrate", fromIAMSub)
			return nil
		}
		if err != nil {
			return err
		}

		toUser, err := findLocalUserByIAMSub(tx, toIAMSub)
		if errors.Is(err, gorm.ErrRecordNotFound) {
			toUser = &models.User{
				ID:       uuid.NewString(),
				IAMSub:   toIAMSub,
				TenantID: fromUser.TenantID,
				OrgID:    fromUser.OrgID,
				Name:     fromUser.Name,
				Nickname: fromUser.Nickname,
				Phone:    fromUser.Phone,
				Email:    fromUser.Email,
				Role:     "USER",
				Status:   "active",
				IsShadow: true,
			}
			if toUser.TenantID == "" {
				toUser.TenantID = zeroUUID
			}
			if toUser.OrgID == "" {
				toUser.OrgID = zeroUUID
			}
			if err := tx.Create(toUser).Error; err != nil {
				return fmt.Errorf("create local user for %s: %w", toIAMSub, err)
			}
			log.Printf("[AccountMerge] created local shadow user %s for iam_sub=%s", toUser.ID, toIAMSub)
		} else if err != nil {
			return err
		}

		if fromUser.ID == toUser.ID {
			return nil
		}

		// #2567 Rev.3（Round 1 Audit Bug 1）：X 的 iam_sub 必须按**合并前**的本地值留痕。
		// Legacy 行的 iam_sub 为空，下面对它的回填只是为了让后续反查可用；审计若读回填后的
		// 值就丢失了「这是一条 legacy 行」这一事实（反查仍靠 from_local）。
		legacyFromIAMSub := fromUser.IAMSub

		// Ensure both rows carry their IAM sub for future reverse lookups.
		if fromUser.IAMSub == "" {
			if err := tx.Model(&models.User{}).Where("id = ?", fromUser.ID).Update("iam_sub", fromIAMSub).Error; err != nil {
				return err
			}
		}
		if toUser.IAMSub == "" {
			if err := tx.Model(&models.User{}).Where("id = ?", toUser.ID).Update("iam_sub", toIAMSub).Error; err != nil {
				return err
			}
		}

		// #2794 D3: every staff table gates on the same IAM grant predicate —
		// nothing follows the merge that IAM did not authorize.
		var result staffMigrationResult
		siteRes, err := migrateSiteMembers(tx, fromUser.ID, toUser.ID, authority)
		if err != nil {
			return err
		}
		result.merge(siteRes)
		merchantRes, err := migrateMerchantMembers(tx, fromUser.ID, toUser.ID, authority)
		if err != nil {
			return err
		}
		result.merge(merchantRes)
		techRes, err := migrateTechnicianProfiles(tx, fromUser.ID, toUser.ID, authority)
		if err != nil {
			return err
		}
		result.merge(techRes)

		// #3297: the name the admin entered when creating the staff account
		// follows the staff identity. Trigger = the staff rows ACTUALLY followed
		// the merge (IAM grants the org → result.Migrated > 0): a pure customer
		// merge and an ungranted merge never rename anyone (fail-closed, same
		// predicate as #2794 D3 — no second grant decision is written here).
		adminName := strings.TrimSpace(fromUser.Name)
		if adminName != "" && result.Migrated > 0 {
			outcome.StaffName = adminName
			if toUser.Name != adminName {
				if err := tx.Model(&models.User{}).Where("id = ?", toUser.ID).
					Update("name", adminName).Error; err != nil {
					return fmt.Errorf("transfer admin-assigned staff name to %s: %w", toUser.ID, err)
				}
				log.Printf("[AccountMerge] #3297 admin-assigned staff name transferred: from=%s to=%s name=%q",
					fromUser.ID, toUser.ID, adminName)
			}
		}

		// Local cache mirrors IAM authority: X obsolete, Y active.
		//
		// #2794 B2.5: the transition is a status CAS rather than an
		// unconditional UPDATE, so exactly one writer (the synchronous
		// wechat-bind/merge call or the user.account_merged replay) wins it.
		// Only that winner writes the ACCOUNT_MERGE audit — that is the
		// idempotency key, without adding DDL or touching existing rows.
		cas := tx.Model(&models.User{}).
			Where("id = ? AND status <> ?", fromUser.ID, "obsolete").
			Updates(map[string]interface{}{"status": "obsolete", "updated_at": time.Now()})
		if cas.Error != nil {
			return cas.Error
		}
		firstRun := cas.RowsAffected == 1
		if !firstRun {
			log.Printf("[AccountMerge] replay: ACCOUNT_MERGE already recorded (from=%s to=%s); migration re-run without a second audit",
				fromUser.ID, toUser.ID)
		}
		if err := tx.Model(&models.User{}).Where("id = ?", toUser.ID).
			Updates(map[string]interface{}{"status": "active", "updated_at": time.Now()}).Error; err != nil {
			return err
		}

		// #2567 D2: the three cache columns are recomputed from the membership
		// rows we just moved — never written inline. Y inherits the org identity
		// (visible in 人员管理), X falls back to the customer state.
		if err := reconcileUserCache(tx, toUser.ID); err != nil {
			return err
		}
		if err := reconcileUserCache(tx, fromUser.ID); err != nil {
			return err
		}

		// #2794 B2.4: users.roles is the mirror of the IAM authority set, whose
		// single source is services.DeriveRoles. The write OVERWRITES the column
		// (input is the known post-merge set, not an increment): a code IAM no
		// longer grants must disappear, never linger from the pre-merge cache.
		mirror := map[string]interface{}{}
		if err := setUserRolesMirror(mirror, mergedRolesMirror(authority, result.Orgs)); err != nil {
			return err
		}
		if err := tx.Model(&models.User{}).Where("id = ?", toUser.ID).Updates(mirror).Error; err != nil {
			return fmt.Errorf("write users.roles mirror for %s: %w", toUser.ID, err)
		}

		// #2567 D7（Rev.2）：X is obsolete, so its *local* pending work must be
		// closed instead of being re-homed or left dangling. IAM's
		// user_task_queues is ops-side (tuneloop must not touch the IAM DB).
		invites, sessions, err := closeMergedAccountLocalTodo(tx, fromUser.ID)
		if err != nil {
			return err
		}

		// #2567 Rev.3（Round 1 Audit Bug 1）：审计归属必须取**合并后已落库**的行。
		// reconcileUserCache 只用 SQL 写回，内存里的 fromUser/toUser 仍是合并前的值
		// （A 为纯顾客 → nil/nil/USER），直接拿它们写审计会把 org_id 写成 nil UUID、
		// to_iam_sub 写成空串，org 维度反查就断了。因此在这里重新读回两行。
		var fromAfter, toAfter models.User
		if err := tx.Where("id = ?", fromUser.ID).First(&fromAfter).Error; err != nil {
			return fmt.Errorf("reload merged-away user %s: %w", fromUser.ID, err)
		}
		if err := tx.Where("id = ?", toUser.ID).First(&toAfter).Error; err != nil {
			return fmt.Errorf("reload surviving user %s: %w", toUser.ID, err)
		}

		// #3297: a replay (result.Migrated == 0, no rows left on X) recognizes
		// "already transferred last round" so the IAM mirror stays retryable —
		// the user.account_merged callback is the retry safety net.
		if outcome.StaffName == "" && adminName != "" && toAfter.Name == adminName {
			outcome.StaffName = adminName
		}

		if firstRun {
			if err := writeAccountMergeAudit(tx, &fromAfter, &toAfter, legacyFromIAMSub, invites, sessions,
				mergeStaffSummary{
					Migrated:      result.Migrated,
					Skipped:       result.Skipped,
					AuthorityOrgs: len(authority),
				}, outcome.nameTransferVerdict()); err != nil {
				return err
			}
		}

		log.Printf("[AccountMerge] local staff data migrated: %s (%s) -> %s (%s); migrated_rows=%d skipped_rows=%d authority_orgs=%d closed invites=%d confirm_sessions=%d",
			fromUser.ID, fromIAMSub, toUser.ID, toIAMSub, result.Migrated, result.Skipped, len(authority), invites, sessions)
		return nil
	})
	return outcome, err
}

// closeMergedAccountLocalTodo closes X's *local* pending work when X becomes
// obsolete (#2567 D7 / Rev.2). Semantic is "close", not "re-home": the source
// account is retired, so its pending invites/confirmations must not continue
// under the surviving identity.
//
// Only local tables are touched — IAM's user_task_queues is ops-side and
// tuneloop is forbidden to connect to the IAM database.
func closeMergedAccountLocalTodo(tx *gorm.DB, fromLocalID string) (int64, int64, error) {
	var invites, sessions int64
	res := tx.Model(&models.StaffInvite{}).
		Where("invitee_user_id = ? AND status = ?", fromLocalID, "pending").
		Updates(map[string]interface{}{
			"status":        "rejected",
			"reject_reason": "account_merged",
			"updated_at":    time.Now(),
		})
	if res.Error != nil {
		return 0, 0, fmt.Errorf("close staff_invites for %s: %w", fromLocalID, res.Error)
	}
	invites = res.RowsAffected

	if !tx.Migrator().HasTable(&models.ConfirmationSession{}) {
		// #2543 created this table; older databases may not have it yet.
		log.Printf("[AccountMerge] confirmation_sessions table missing; skip local todo close for %s", fromLocalID)
		return invites, 0, nil
	}
	res = tx.Model(&models.ConfirmationSession{}).
		Where("user_id = ? AND status = ?", fromLocalID, "waiting").
		Updates(map[string]interface{}{"status": "cancelled", "updated_at": time.Now()})
	if res.Error != nil {
		return invites, 0, fmt.Errorf("close confirmation_sessions for %s: %w", fromLocalID, res.Error)
	}
	sessions = res.RowsAffected
	return invites, sessions, nil
}

// mergeStaffSummary is the audit view of the staff transfer (#2794 B2.6).
type mergeStaffSummary struct {
	Migrated      int
	Skipped       int
	AuthorityOrgs int
}

// transfer collapses the counters into the audited verdict: any row left behind
// because IAM did not grant its organization is reported as such, so an operator
// can tell "roles did not follow" apart from "there was nothing to move".
func (s mergeStaffSummary) transfer() string {
	if s.Skipped > 0 {
		return "skipped_no_iam_grant"
	}
	return "migrated"
}

// writeAccountMergeAudit records ACCOUNT_MERGE inside the merge transaction.
//
// Unlike the fire-and-forget writeAuditLog helper, a failure here fails the
// merge: "who absorbed which staff account" must never be lost (#2567 D5).
//
// fromUser/toUser must be the **post-merge persisted** rows: the cache triple is
// written by reconcileUserCache via SQL, so callers reload before calling
// (Rev.3 / Round 1 Audit Bug 1). legacyFromIAMSub keeps X's pre-merge local
// iam_sub (empty for legacy rows) so the audit records history instead of the
// backfilled value. staff carries the #2794 counters; the caller only reaches
// this function on the status-CAS winner, so the row is written exactly once.
func writeAccountMergeAudit(tx *gorm.DB, fromUser, toUser *models.User, legacyFromIAMSub string, invites, sessions int64, staff mergeStaffSummary, nameTransfer string) error {
	// X's iam_sub as it was before the merge backfill: empty for legacy rows is
	// the historical truth and must not be replaced by the backfilled value
	// (traceability is preserved through from_local, which is always recorded).
	fromSub := legacyFromIAMSub
	details := map[string]interface{}{
		"from_local":   fromUser.ID,
		"from_iam_sub": fromSub,
		"to_local":     toUser.ID,
		"to_iam_sub":   toUser.IAMSub,
		"org_id":       toUser.OrgID,
		"source":       "qr_bind",
		// 组织归属来自成员关系重算（reconcileUserCache），不是合并前的缓存列。
		"reconcile_source":        "membership",
		"invites_closed":          invites,
		"confirm_sessions_closed": sessions,
		// #2794：本地 staff 行是否真的跟随了 IAM 合并后的授权。
		"staff_transfer":     staff.transfer(),
		"staff_rows_skipped": staff.Skipped,
		"iam_authority_orgs": staff.AuthorityOrgs,
		// #3297：管理员设定的员工姓名是否随合并转移（migrated / none）。
		"name_transfer": nameTransfer,
	}
	b, err := json.Marshal(details)
	if err != nil {
		return fmt.Errorf("account merge audit details: %w", err)
	}
	d := string(b)
	tenant := toUser.TenantID
	if tenant == "" || tenant == zeroUUID {
		tenant = fromUser.TenantID
	}
	if tenant == "" {
		tenant = zeroUUID
	}
	row := models.AuditLog{
		ID:           uuid.NewString(),
		TenantID:     tenant,
		UserID:       toUser.ID,
		ActorName:    toUser.Name,
		Action:       "ACCOUNT_MERGE",
		ResourceType: "user",
		ResourceID:   fromUser.ID,
		Details:      &d,
		CreatedAt:    time.Now(),
	}
	if toUser.OrgID != "" && toUser.OrgID != zeroUUID {
		org := toUser.OrgID
		row.OrgID = &org
	}
	if err := tx.Create(&row).Error; err != nil {
		return fmt.Errorf("account merge audit write: %w", err)
	}
	return nil
}

// iamGrantsOrgStaff (#2794 D3) is the ONE predicate deciding whether IAM grants
// Y a staff identity in orgID after the merge. All three staff-table helpers
// gate on it — a per-helper copy would drift apart (this Issue's bug class).
func iamGrantsOrgStaff(authority []services.UserOrgRelation, orgID string) bool {
	orgID = strings.TrimSpace(orgID)
	if orgID == "" || orgID == zeroUUID {
		return false
	}
	for _, rel := range authority {
		if !strings.EqualFold(strings.TrimSpace(rel.OrgID), orgID) {
			continue
		}
		// `member` is an IAM relation role but grants no staff authority.
		switch strings.ToUpper(strings.TrimSpace(rel.Role)) {
		case services.IAMRoleOwner, services.IAMRoleAdmin, services.IAMRoleStaff:
			return true
		}
		for _, code := range rel.FunctionalRoles {
			if services.KnownRoleCode(code) {
				return true
			}
		}
	}
	return false
}

// relationRoleRank orders IAM relation roles for the derived primary role.
func relationRoleRank(role string) int {
	switch strings.ToUpper(strings.TrimSpace(role)) {
	case services.IAMRoleOwner:
		return 4
	case services.IAMRoleAdmin:
		return 3
	case services.IAMRoleStaff:
		return 2
	case "":
		return 0
	default:
		// `member` (and any other relation role) carries no staff authority.
		return 1
	}
}

// mergedRolesMirror (#2794 B2.4) derives the users.roles mirror from the IAM
// authority set: the union of the functional role codes, plus the highest
// relation role found on the organizations we actually migrated into (fallback:
// the first relation, so a merge with no grants still mirrors IAM's verdict).
func mergedRolesMirror(authority []services.UserOrgRelation, migratedOrgs []string) []string {
	union := make([]string, 0, len(authority))
	for _, rel := range authority {
		union = append(union, rel.FunctionalRoles...)
	}
	primaryRole := ""
	if rel, ok := highestRelationForOrgs(authority, migratedOrgs); ok {
		primaryRole = rel.Role
	} else if len(authority) > 0 {
		primaryRole = authority[0].Role
	}
	derived := services.DeriveRoles("", primaryRole, union)
	return services.FilterKnownRoleCodes(derived.All)
}

// highestRelationForOrgs returns the strongest relation among migratedOrgs.
func highestRelationForOrgs(authority []services.UserOrgRelation, orgIDs []string) (services.UserOrgRelation, bool) {
	var best services.UserOrgRelation
	found := false
	for _, rel := range authority {
		if !containsFold(orgIDs, rel.OrgID) {
			continue
		}
		if !found || relationRoleRank(rel.Role) > relationRoleRank(best.Role) {
			best, found = rel, true
		}
	}
	return best, found
}

func containsFold(values []string, target string) bool {
	target = strings.TrimSpace(target)
	for _, v := range values {
		if strings.EqualFold(strings.TrimSpace(v), target) {
			return true
		}
	}
	return false
}

func migrateSiteMembers(tx *gorm.DB, fromLocalID, toLocalID string, authority []services.UserOrgRelation) (staffMigrationResult, error) {
	result := staffMigrationResult{}
	var rows []models.SiteMember
	if err := tx.Where("user_id = ?", fromLocalID).Find(&rows).Error; err != nil {
		return result, err
	}
	for i := range rows {
		row := &rows[i]
		// Site staff identity hangs off the site's ORG (not the row's tenant):
		// judge with the same sites join resolveUserCache uses.
		var site models.Site
		err := tx.Where("id = ?", row.SiteID).First(&site).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			// Missing site row → cannot prove a grant → fail closed (#2794 B2.3).
			result.Skipped++
			log.Printf("[AccountMerge] site_members row %s: site %s not found; leaving it on the retired account", row.ID, row.SiteID)
			continue
		}
		if err != nil {
			return result, err
		}
		if !iamGrantsOrgStaff(authority, site.OrgID) {
			result.Skipped++
			log.Printf("[AccountMerge] site_members row %s: IAM grants no staff identity in org %s; not migrated", row.ID, site.OrgID)
			continue
		}
		var existing models.SiteMember
		err = tx.Where("tenant_id = ? AND site_id = ? AND user_id = ?", row.TenantID, row.SiteID, toLocalID).
			First(&existing).Error
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			if err := tx.Model(&models.SiteMember{}).Where("id = ?", row.ID).
				Update("user_id", toLocalID).Error; err != nil {
				return result, err
			}
		case err != nil:
			return result, err
		default:
			// Y already belongs to this site: keep one row, union roles, and
			// prefer the active/primary state.
			existing.Roles = unionStrings(existing.Roles, row.Roles, existing.Role, row.Role)
			if existing.Role == "" {
				existing.Role = row.Role
			}
			if existing.Status != "active" && row.Status == "active" {
				existing.Status = "active"
			}
			if err := tx.Save(&existing).Error; err != nil {
				return result, err
			}
			if err := tx.Where("id = ?", row.ID).Delete(&models.SiteMember{}).Error; err != nil {
				return result, err
			}
		}
		result.Migrated++
		result.Orgs = append(result.Orgs, site.OrgID)
	}
	return result, nil
}

func migrateMerchantMembers(tx *gorm.DB, fromLocalID, toLocalID string, authority []services.UserOrgRelation) (staffMigrationResult, error) {
	result := staffMigrationResult{}
	var rows []models.MerchantMember
	if err := tx.Where("user_id = ?", fromLocalID).Find(&rows).Error; err != nil {
		return result, err
	}
	for i := range rows {
		row := &rows[i]
		// A merchant org is its own tenant (merchant_members.tenant_id).
		if !iamGrantsOrgStaff(authority, row.TenantID) {
			result.Skipped++
			log.Printf("[AccountMerge] merchant_members row %s: IAM grants no staff identity in org %s; not migrated", row.ID, row.TenantID)
			continue
		}
		var existing models.MerchantMember
		// merchant_members has a global unique index on user_id.
		err := tx.Where("user_id = ?", toLocalID).First(&existing).Error
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			if err := tx.Model(&models.MerchantMember{}).Where("id = ?", row.ID).
				Update("user_id", toLocalID).Error; err != nil {
				return result, err
			}
		case err != nil:
			return result, err
		default:
			existing.CusPermCodes = pq.StringArray(unionStrings([]string(existing.CusPermCodes), []string(row.CusPermCodes)))
			if existing.Role == "" {
				existing.Role = row.Role
			}
			if existing.Status != "active" && row.Status == "active" {
				existing.Status = "active"
			}
			if err := tx.Save(&existing).Error; err != nil {
				return result, err
			}
			if err := tx.Where("id = ?", row.ID).Delete(&models.MerchantMember{}).Error; err != nil {
				return result, err
			}
		}
		result.Migrated++
		result.Orgs = append(result.Orgs, row.TenantID)
	}
	return result, nil
}

func migrateTechnicianProfiles(tx *gorm.DB, fromLocalID, toLocalID string, authority []services.UserOrgRelation) (staffMigrationResult, error) {
	result := staffMigrationResult{}
	var rows []models.TechnicianProfile
	if err := tx.Where("user_id = ?", fromLocalID).Find(&rows).Error; err != nil {
		return result, err
	}
	for i := range rows {
		row := &rows[i]
		if !iamGrantsOrgStaff(authority, row.TenantID) {
			result.Skipped++
			log.Printf("[AccountMerge] technician_profiles row %s: IAM grants no staff identity in org %s; not migrated", row.ID, row.TenantID)
			continue
		}
		var existing models.TechnicianProfile
		err := tx.Where("user_id = ? AND tenant_id = ?", toLocalID, row.TenantID).First(&existing).Error
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			if err := tx.Model(&models.TechnicianProfile{}).Where("id = ?", row.ID).
				Update("user_id", toLocalID).Error; err != nil {
				return result, err
			}
		case err != nil:
			return result, err
		default:
			// Keep Y's profile; fill empty descriptive fields from X.
			if existing.Photo == "" {
				existing.Photo = row.Photo
			}
			if existing.Bio == "" {
				existing.Bio = row.Bio
			}
			if (existing.Experience == "" || existing.Experience == "[]") && row.Experience != "" {
				existing.Experience = row.Experience
			}
			if existing.Status != "active" && row.Status == "active" {
				existing.Status = "active"
			}
			if err := tx.Save(&existing).Error; err != nil {
				return result, err
			}
			if err := tx.Where("id = ?", row.ID).Delete(&models.TechnicianProfile{}).Error; err != nil {
				return result, err
			}
		}
		result.Migrated++
		result.Orgs = append(result.Orgs, row.TenantID)
	}
	return result, nil
}

// unionStrings dedupes non-empty values while preserving first-seen order.
func unionStrings(groups ...interface{}) []string {
	out := make([]string, 0)
	seen := map[string]struct{}{}
	add := func(v string) {
		v = strings.TrimSpace(v)
		if v == "" {
			return
		}
		if _, ok := seen[v]; ok {
			return
		}
		seen[v] = struct{}{}
		out = append(out, v)
	}
	for _, g := range groups {
		switch v := g.(type) {
		case string:
			add(v)
		case []string:
			for _, s := range v {
				add(s)
			}
		case pq.StringArray:
			for _, s := range v {
				add(s)
			}
		}
	}
	return out
}
