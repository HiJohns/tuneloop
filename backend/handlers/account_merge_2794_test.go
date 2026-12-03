package handlers

// #2794: the local mirror of an account merge must follow the IAM authority.
//
//   R2  IAM grants the org (STAFF + functional code) → staff rows follow the
//       merge and users.roles mirrors the authority set.
//   R3  IAM grants nothing (relation role `member`, no functional code) → rows
//       stay on the retired X, users.role stays USER, audit reports the skip.
//   R4  Site variant: judged on sites.org_id (granted / ungranted / site row
//       missing → fail closed).
//   R5  ACCOUNT_MERGE is written once for sequential replay and for the
//       synchronous-call + callback concurrency (status CAS, #2794 B2.5).
//
// Every case logs machine-decision tokens through t.Logf; scripts/verify-2794.sh
// turns them into the Evidence Contract artifacts.

import (
	"encoding/json"
	"sync"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// iamAuthority2794 builds an IAM authority set that grants STAFF on every org.
// Shared with the #2567 / #2445 fixtures, whose assertions must not change: the
// merge merely gained an explicit input (#2794 D6).
func iamAuthority2794(orgIDs ...string) []services.UserOrgRelation {
	authority := make([]services.UserOrgRelation, 0, len(orgIDs))
	for _, orgID := range orgIDs {
		authority = append(authority, services.UserOrgRelation{OrgID: orgID, Role: services.IAMRoleStaff})
	}
	return authority
}

type mergeEnv2794 struct {
	tenantID   string
	orgID      string
	merchantID string
	siteID     string
	x          models.User // merged-away staff account
	y          models.User // surviving account (pure customer before the merge)
}

// seedMergeEnv2794 seeds X as a merchant-direct staff member and Y as a pure
// customer, i.e. the production shape from the Issue (local cache says the
// staff identity is X's).
func seedMergeEnv2794(t *testing.T) *mergeEnv2794 {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}
	tenantID := uuid.NewString()
	orgID := uuid.NewString()
	siteID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgID, Name: "合并测试网点2794", Type: "normal", Status: "active",
	}).Error)

	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, TenantID: tenantID, OrgID: tenantID, Name: "合并测试商户2794", Status: "active",
		AdminUID: uuid.NewString(), Code: testfixtures.UniqueCode("m2794"),
	}).Error)

	x := models.User{
		ID: uuid.NewString(), IAMSub: "iam-X-2794", TenantID: tenantID, OrgID: tenantID,
		Name: "原员工C", Username: "staff-2794", Phone: "13900002794", Role: "merchant_staff", Status: "active",
	}
	y := models.User{
		ID: uuid.NewString(), IAMSub: "iam-Y-2794", TenantID: zeroUUID, OrgID: zeroUUID,
		Name: "顾客A", Username: "cust-2794", Phone: "13900002795", Role: "USER", Status: "active",
	}
	require.NoError(t, db.Create(&x).Error)
	require.NoError(t, db.Create(&y).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: tenantID, MerchantID: merchantID, UserID: x.ID,
		Role: "merchant_staff", Status: "active",
	}).Error)

	return &mergeEnv2794{tenantID: tenantID, orgID: orgID, merchantID: merchantID, siteID: siteID, x: x, y: y}
}

// staffRows2794 counts the staff rows of a user across the three migrated tables.
func staffRows2794(t *testing.T, userID string) int64 {
	t.Helper()
	db := database.GetDB()
	var total int64
	for _, model := range []interface{}{&models.SiteMember{}, &models.MerchantMember{}, &models.TechnicianProfile{}} {
		var n int64
		require.NoError(t, db.Model(model).Where("user_id = ?", userID).Count(&n).Error)
		total += n
	}
	return total
}

// dropSiteMembersSiteFK2794 temporarily removes the site_members→sites foreign
// key so one sub-case can model a membership whose site row is gone (the
// fail-closed branch). Schemas without that FK are a no-op; the constraint is
// restored when the sub-case ends, before the next case truncates.
func dropSiteMembersSiteFK2794(t *testing.T, db *gorm.DB) {
	t.Helper()
	var names []string
	require.NoError(t, db.Raw(`SELECT conname FROM pg_constraint
		WHERE conrelid = 'site_members'::regclass AND contype = 'f'
		  AND confrelid = 'sites'::regclass`).Scan(&names).Error)
	restore := make([]string, 0, len(names))
	for _, name := range names {
		var def string
		require.NoError(t, db.Raw(`SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = ?`, name).Scan(&def).Error)
		require.NoError(t, db.Exec(`ALTER TABLE site_members DROP CONSTRAINT "`+name+`"`).Error)
		restore = append(restore, `ALTER TABLE site_members ADD CONSTRAINT "`+name+`" `+def)
	}
	t.Cleanup(func() {
		// Drop the dangling rows first, otherwise re-adding the FK fails
		// validation (the next SetupTestDB truncates anyway).
		if err := db.Exec(`DELETE FROM site_members WHERE site_id NOT IN (SELECT id FROM sites)`).Error; err != nil {
			t.Logf("cleanup dangling site_members rows: %v", err)
		}
		for _, stmt := range restore {
			if err := db.Exec(stmt).Error; err != nil {
				t.Logf("restore site_members FK: %v", err)
			}
		}
	})
}

// mergeAudits2794 returns every ACCOUNT_MERGE audit row (newest last).
func mergeAudits2794(t *testing.T) []models.AuditLog {
	t.Helper()
	var audits []models.AuditLog
	require.NoError(t, database.GetDB().Where("action = ?", "ACCOUNT_MERGE").Order("created_at ASC").Find(&audits).Error)
	return audits
}

func auditDetails2794(t *testing.T, audit models.AuditLog) map[string]interface{} {
	t.Helper()
	require.NotNil(t, audit.Details)
	var details map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &details))
	return details
}

// R2 + R3: the grant predicate and the roles mirror.
func TestAccountMergeMirrorFollowsIAM_2794(t *testing.T) {
	t.Run("grant_present", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		authority := []services.UserOrgRelation{{
			OrgID: env.tenantID, Role: services.IAMRoleStaff, FunctionalRoles: []string{"merchant_staff"},
		}}

		require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, authority))

		var gotX, gotY models.User
		require.NoError(t, db.Where("id = ?", env.x.ID).First(&gotX).Error)
		require.NoError(t, db.Where("id = ?", env.y.ID).First(&gotY).Error)

		var yMerchantRows int64
		require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", env.y.ID).Count(&yMerchantRows).Error)
		audits := mergeAudits2794(t)
		require.Len(t, audits, 1, "AUDIT_ROWS")
		details := auditDetails2794(t, audits[0])

		migratedRows := staffRows2794(t, env.y.ID)
		hasStaffMirror := 0
		for _, role := range gotY.Roles {
			if role == "merchant_staff" {
				hasStaffMirror = 1
			}
		}
		tenantMatch := 0
		if gotY.TenantID == env.tenantID && gotY.OrgID == env.tenantID {
			tenantMatch = 1
		}

		assert.EqualValues(t, 1, migratedRows, "MIGRATED_ROWS")
		assert.EqualValues(t, 1, yMerchantRows, "Y_MERCHANT_ROWS")
		assert.Equal(t, "merchant_staff", gotY.Role, "Y_ROLE")
		assert.Equal(t, 1, hasStaffMirror, "Y_ROLES_HAS_MERCHANT_STAFF")
		assert.Equal(t, 1, tenantMatch, "Y_TENANT_MATCH")
		assert.Equal(t, "obsolete", gotX.Status, "X_STATUS")
		assert.Equal(t, 1, len(audits), "AUDIT_ROWS")
		assert.Equal(t, "migrated", details["staff_transfer"], "AUDIT_STAFF_TRANSFER")

		t.Logf("MIGRATED_ROWS=%d", migratedRows)
		t.Logf("Y_MERCHANT_ROWS=%d", yMerchantRows)
		t.Logf("Y_ROLE=%s", gotY.Role)
		t.Logf("Y_ROLES_HAS_MERCHANT_STAFF=%d", hasStaffMirror)
		t.Logf("Y_TENANT_MATCH=%d", tenantMatch)
		t.Logf("X_STATUS=%s", gotX.Status)
		t.Logf("AUDIT_ROWS=%d", len(audits))
		t.Logf("AUDIT_STAFF_TRANSFER=%v", details["staff_transfer"])
	})

	t.Run("grant_absent", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		// The production state from the Issue: same-org conflict → IAM keeps Y's
		// `member` relation and grants nothing.
		authority := []services.UserOrgRelation{{OrgID: env.tenantID, Role: "member"}}

		require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, authority))

		var gotY models.User
		require.NoError(t, db.Where("id = ?", env.y.ID).First(&gotY).Error)

		var yMerchantRows, xMerchantRows int64
		require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", env.y.ID).Count(&yMerchantRows).Error)
		require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", env.x.ID).Count(&xMerchantRows).Error)

		audits := mergeAudits2794(t)
		require.Len(t, audits, 1, "AUDIT_ROWS")
		details := auditDetails2794(t, audits[0])

		yRowsZero := 0
		if yMerchantRows == 0 {
			yRowsZero = 1
		}
		xRowsKept := 0
		if xMerchantRows == 1 {
			xRowsKept = 1
		}
		rolesEmpty := 0
		if len(gotY.Roles) == 0 {
			rolesEmpty = 1
		}
		tenantZero := 0
		if gotY.TenantID == zeroUUID && gotY.OrgID == zeroUUID {
			tenantZero = 1
		}
		skipped, _ := details["staff_rows_skipped"].(float64)

		assert.Equal(t, 1, yRowsZero, "Y_MERCHANT_ROWS_ZERO")
		assert.Equal(t, 1, xRowsKept, "X_MERCHANT_ROWS_KEPT")
		assert.Equal(t, "USER", gotY.Role, "Y_ROLE")
		assert.Equal(t, 1, rolesEmpty, "Y_ROLES_EMPTY")
		assert.Equal(t, 1, tenantZero, "Y_TENANT_ZERO")
		assert.Equal(t, "skipped_no_iam_grant", details["staff_transfer"], "AUDIT_STAFF_TRANSFER")
		assert.EqualValues(t, 1, skipped, "AUDIT_STAFF_ROWS_SKIPPED")

		t.Logf("Y_MERCHANT_ROWS_ZERO=%d", yRowsZero)
		t.Logf("X_MERCHANT_ROWS_KEPT=%d", xRowsKept)
		t.Logf("Y_ROLE=%s", gotY.Role)
		t.Logf("Y_ROLES_EMPTY=%d", rolesEmpty)
		t.Logf("Y_TENANT_ZERO=%d", tenantZero)
		t.Logf("AUDIT_ROWS=%d", len(audits))
		t.Logf("AUDIT_STAFF_TRANSFER=%v", details["staff_transfer"])
		t.Logf("AUDIT_STAFF_ROWS_SKIPPED=%d", int(skipped))
	})

	t.Run("customer_only_relation", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		// `customer` is not a canonical functional role code: it must not be
		// mistaken for a staff grant (whitelist, not `role != ""`).
		authority := []services.UserOrgRelation{{
			OrgID: env.tenantID, Role: "member", FunctionalRoles: []string{"customer", "USER"},
		}}

		require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, authority))

		var yMerchantRows int64
		require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", env.y.ID).Count(&yMerchantRows).Error)
		migrated := 0
		if yMerchantRows > 0 {
			migrated = 1
		}
		assert.Equal(t, 0, migrated, "CUSTOMER_ONLY_MIGRATED")
		t.Logf("CUSTOMER_ONLY_MIGRATED=%d", migrated)
	})
}

// R4: the site variant is judged on sites.org_id, and a missing site row fails
// closed instead of panicking or guessing.
func TestAccountMergeSiteVariant_2794(t *testing.T) {
	seedSiteVariant := func(t *testing.T) (*mergeEnv2794, models.User) {
		t.Helper()
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		// X is a pure site employee: only site_members, no merchant_members row.
		require.NoError(t, db.Where("user_id = ?", env.x.ID).Delete(&models.MerchantMember{}).Error)
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: env.tenantID, SiteID: env.siteID, UserID: env.x.ID,
			Role: "site_member", Roles: []string{"site_member", "repair_technician"}, Status: "active",
		}).Error)
		return env, env.x
	}

	t.Run("granted", func(t *testing.T) {
		env, _ := seedSiteVariant(t)
		db := database.GetDB()
		authority := []services.UserOrgRelation{{
			OrgID: env.orgID, Role: services.IAMRoleStaff, FunctionalRoles: []string{"site_member", "repair_technician"},
		}}

		require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, authority))

		var gotY models.User
		require.NoError(t, db.Where("id = ?", env.y.ID).First(&gotY).Error)
		var ySiteRows int64
		require.NoError(t, db.Model(&models.SiteMember{}).Where("user_id = ?", env.y.ID).Count(&ySiteRows).Error)

		hasTech := 0
		for _, role := range gotY.Roles {
			if role == "repair_technician" {
				hasTech = 1
			}
		}
		migrated := 0
		if ySiteRows == 1 {
			migrated = 1
		}

		assert.Equal(t, 1, migrated, "GRANTED_MIGRATED")
		// #2949 F1 / #2626 D4: the fixture grants both roles on the same site, and
		// `users.role` is the *derived primary* role whose priority is
		// merchant_admin > site_admin > repair_technician > merchant_staff > site_member,
		// so repair_technician wins over site_member (historical baseline asserted
		// the single-value role that predates #2626).
		assert.Equal(t, "repair_technician", gotY.Role, "GRANTED_Y_ROLE")
		assert.Equal(t, 1, hasTech, "GRANTED_ROLES_HAS_REPAIR_TECH")

		t.Logf("GRANTED_MIGRATED=%d", migrated)
		t.Logf("GRANTED_Y_ROLE=%s", gotY.Role)
		t.Logf("GRANTED_ROLES=%v", gotY.Roles)
		t.Logf("GRANTED_ROLES_HAS_REPAIR_TECH=%d", hasTech)
	})

	t.Run("ungranted", func(t *testing.T) {
		env, _ := seedSiteVariant(t)
		db := database.GetDB()
		authority := []services.UserOrgRelation{{OrgID: env.orgID, Role: "member"}}

		require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, authority))

		var ySiteRows, xSiteRows int64
		require.NoError(t, db.Model(&models.SiteMember{}).Where("user_id = ?", env.y.ID).Count(&ySiteRows).Error)
		require.NoError(t, db.Model(&models.SiteMember{}).Where("user_id = ?", env.x.ID).Count(&xSiteRows).Error)

		assert.EqualValues(t, 0, ySiteRows, "UNGRANTED_Y_SITE_ROWS")
		assert.EqualValues(t, 1, xSiteRows, "UNGRANTED_X_SITE_ROWS")
		t.Logf("UNGRANTED_MIGRATED=%d", ySiteRows)
		t.Logf("UNGRANTED_Y_SITE_ROWS=%d", ySiteRows)
	})

	t.Run("missing_site_row", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		// The membership row points at a site that no longer exists: there is no
		// org to judge, so the row must stay behind (fail closed, no panic).
		// Production schemas carry a site_members→sites FK, so the dangling row
		// needs the constraint out of the way for this case only (restored below).
		//
		// X keeps its merchant membership on purpose: after the rollback the
		// merchant row must still be there, which proves the rejection happened
		// before any membership was moved (no half-migrated account).
		dropSiteMembersSiteFK2794(t, db)
		orphanSiteID := uuid.NewString()
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: env.tenantID, SiteID: orphanSiteID, UserID: env.x.ID,
			Role: "site_member", Roles: []string{"site_member"}, Status: "active",
		}).Error)

		// #2949 F1b / #2747 D3b: broken input is refused, not guessed. The
		// membership row points at a site that no longer exists, so
		// `resolveUserCache` must return an error instead of inventing an org
		// (`user_cache.go:77-81`). `migrateSiteMembers` skipping the row only
		// covers the migration phase; the cache recompute runs afterwards on X
		// and refuses, so the whole merge transaction rolls back — nothing is
		// half-committed. (Production schemas carry a site_members→sites FK, so
		// this dangling row is only reachable as corrupted input.)
		err := migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, nil)
		require.Error(t, err, "MISSING_SITE_MERGE_ERR: dangling site_member row must fail closed")
		assert.Contains(t, err.Error(), "site lookup",
			"MISSING_SITE_MERGE_ERR_KIND: rejection must come from the site lookup rule")

		var ySiteRows, xSiteRows, xMerchantRows int64
		require.NoError(t, db.Model(&models.SiteMember{}).Where("user_id = ?", env.y.ID).Count(&ySiteRows).Error)
		require.NoError(t, db.Model(&models.SiteMember{}).Where("user_id = ?", env.x.ID).Count(&xSiteRows).Error)
		require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", env.x.ID).Count(&xMerchantRows).Error)

		assert.EqualValues(t, 0, ySiteRows, "MISSING_SITE_MIGRATED")
		assert.EqualValues(t, 1, xSiteRows, "MISSING_SITE_ROWS_KEPT")
		assert.EqualValues(t, 1, xMerchantRows, "MISSING_SITE_MERCHANT_KEPT")

		// #2949 F1b: the rejection must roll the transaction back, so X is not
		// left half-retired (status CAS happens before the cache recompute).
		var xAfter models.User
		require.NoError(t, db.Where("id = ?", env.x.ID).First(&xAfter).Error)
		assert.NotEqual(t, "obsolete", xAfter.Status, "MISSING_SITE_X_STATUS: transaction must roll back")

		t.Logf("MISSING_SITE_MERGE_ERR=1")
		t.Logf("MISSING_SITE_MIGRATED=%d", ySiteRows)
		t.Logf("MISSING_SITE_ROWS_KEPT=%d", xSiteRows)
		t.Logf("MISSING_SITE_MERCHANT_KEPT=%d", xMerchantRows)
		t.Logf("MISSING_SITE_X_STATUS=%s", xAfter.Status)
	})
}

// R5: the synchronous merge call and the user.account_merged callback race on
// the same X→Y pair; the status CAS keeps the audit single-writer.
func TestAccountMergeAuditIdempotent_2794(t *testing.T) {
	env := seedMergeEnv2794(t)
	db := database.GetDB()
	authority := []services.UserOrgRelation{{
		OrgID: env.tenantID, Role: services.IAMRoleStaff, FunctionalRoles: []string{"merchant_staff"},
	}}

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, authority))
	replayErr := migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, authority)
	require.NoError(t, replayErr, "REPLAY_NO_ERROR: replaying the merge must not fail")

	audits := mergeAudits2794(t)
	var membershipRows int64
	require.NoError(t, db.Model(&models.MerchantMember{}).
		Where("user_id IN ?", []string{env.x.ID, env.y.ID}).Count(&membershipRows).Error)

	replayOK := 0
	if replayErr == nil {
		replayOK = 1
	}

	assert.Len(t, audits, 1, "SEQ_AUDIT_ROWS")
	assert.EqualValues(t, 1, membershipRows, "SEQ_MEMBERSHIP_ROWS")
	assert.Equal(t, 1, replayOK, "REPLAY_NO_ERROR")

	t.Logf("SEQ_AUDIT_ROWS=%d", len(audits))
	t.Logf("SEQ_MEMBERSHIP_ROWS=%d", membershipRows)
	t.Logf("REPLAY_NO_ERROR=%d", replayOK)
}

func TestAccountMergeAuditIdempotentConcurrent_2794(t *testing.T) {
	env := seedMergeEnv2794(t)
	db := database.GetDB()
	authority := []services.UserOrgRelation{{
		OrgID: env.tenantID, Role: services.IAMRoleStaff, FunctionalRoles: []string{"merchant_staff"},
	}}

	// Two entry points, one merge: wechat-bind/merge (synchronous) and the
	// user.account_merged callback both call the same implementation.
	var wg sync.WaitGroup
	start := make(chan struct{})
	errs := make([]error, 2)
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			<-start
			errs[idx] = migrateMergedAccountLocal(db.Session(&gorm.Session{}), env.x.IAMSub, env.y.IAMSub, authority)
		}(i)
	}
	close(start)
	wg.Wait()

	callsOK := 0
	for _, err := range errs {
		if err == nil {
			callsOK++
		} else {
			t.Logf("concurrent call error: %v", err)
		}
	}

	audits := mergeAudits2794(t)
	var membershipRows int64
	require.NoError(t, db.Model(&models.MerchantMember{}).
		Where("user_id IN ?", []string{env.x.ID, env.y.ID}).Count(&membershipRows).Error)

	assert.Equal(t, 2, callsOK, "CONC_CALLS_OK")
	assert.Len(t, audits, 1, "CONC_AUDIT_ROWS")
	assert.EqualValues(t, 1, membershipRows, "CONC_MEMBERSHIP_ROWS")

	t.Logf("CONC_AUDIT_ROWS=%d", len(audits))
	t.Logf("CONC_MEMBERSHIP_ROWS=%d", membershipRows)
	t.Logf("CONC_CALLS_OK=%d", callsOK)
}
