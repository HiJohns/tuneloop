package handlers

// #3156：存量合并账户的**本地镜像重放**（`ReplayMergedAccountLocal` / CLI）夹具。
//
//   R1  dry-run：报告 IAM 权威 + 本地 before/after，事务整体回滚（库内仍是 before）。
//   R2  apply 幂等：第一次落库且审计只一条；第二次零写入（updated_at 不变、审计仍 1 条）。
//   R3  fail-closed：空 authority / 仅 `member` 关系不迁移；`from==to`、空 sub 显式失败；
//       X 本地行缺失 → E_REPLAY_NO_LOCAL_USER（不建行）。
//   R4  生产入口接线：CLI 读 IAM 权威（3 条关系）、IAM 5xx 不降级且零写入、零关系不迁移。
//
// 所有断言值都从**一次性测试库直接读**（G0：ID set / derived values 不得由返回值自证），
// 机器 token 通过 `t.Logf("#3156 NAME=<int>")` 输出，由 scripts/verify-3156.sh 收集。

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// replayAuthority3156 构造 #3156 的三条 IAM 权威关系（与 Issue 实测的 5 条关系同形）：
// 商户 STAFF + merchant_staff、网点 STAFF + 三个 site 侧角色、以及一条 `member` 顾客关系。
// 最后一条证明 `member`/`customer` 既不算 staff 授权，也不进入 users.roles 镜像。
func replayAuthority3156(env *mergeEnv2794) []services.UserOrgRelation {
	return []services.UserOrgRelation{
		{OrgID: env.tenantID, Role: services.IAMRoleStaff, FunctionalRoles: []string{"merchant_staff"}},
		{OrgID: env.orgID, Role: services.IAMRoleStaff,
			FunctionalRoles: []string{"site_member", "repair_technician", "site_admin"}},
		{OrgID: uuid.NewString(), Role: "member", FunctionalRoles: []string{"customer"}},
	}
}

// readUser3156 重新从库里读 users 行（断言源，不用返回值自证）。
func readUser3156(t *testing.T, db *gorm.DB, id string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, db.Where("id = ?", id).First(&u).Error)
	return u
}

// merchantRows3156 统计 merchant_members 在指定用户上的行数。
func merchantRows3156(t *testing.T, db *gorm.DB, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", userID).Count(&n).Error)
	return n
}

// auditRows3156 统计 ACCOUNT_MERGE 审计条数（幂等断言）。
func auditRows3156(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.AuditLog{}).Where("action = ?", "ACCOUNT_MERGE").Count(&n).Error)
	return n
}

// rolesContain3156 报告 roles 是否含 code（1/0）。
func rolesContain3156(roles []string, code string) int {
	for _, role := range roles {
		if role == code {
			return 1
		}
	}
	return 0
}

// replayLog3156 输出机器 token（`#3156 NAME=<int>`，verify-3156.sh 按前缀收集）。
func replayLog3156(t *testing.T, name string, value interface{}) {
	t.Helper()
	t.Logf("#3156 %s=%v", name, value)
}

// R1：dry-run 报告 after，事务整体回滚。
func TestReplayMergedAccountDryRun3156(t *testing.T) {
	env := seedMergeEnv2794(t)
	db := database.GetDB()
	authority := replayAuthority3156(env)

	report, err := ReplayMergedAccountLocal(db, authority, env.x.IAMSub, env.y.IAMSub, true)
	require.NoError(t, err, "DRYRUN_ERR: dry-run must not fail on a valid pair")

	// 报告侧（before/after 均来自同一事务内的库读取）。
	beforeRoleUser := 0
	if report.Before.Role == "USER" {
		beforeRoleUser = 1
	}
	afterRoleMerchantStaff := 0
	if report.After.Role == "merchant_staff" {
		afterRoleMerchantStaff = 1
	}
	afterXObsolete := 0
	if report.FromAfter.Status == "obsolete" {
		afterXObsolete = 1
	}

	// 库侧（回滚后重读）：dry-run 不得留下任何痕迹。
	gotY := readUser3156(t, db, env.y.ID)
	gotX := readUser3156(t, db, env.x.ID)
	persisted := 0
	if gotY.Role != "USER" || gotX.Status == "obsolete" ||
		merchantRows3156(t, db, env.x.ID) != 1 || merchantRows3156(t, db, env.y.ID) != 0 {
		persisted = 1
	}

	assert.Equal(t, 3, len(report.Authority), "DRYRUN_AUTHORITY_ORGS")
	assert.Equal(t, 1, beforeRoleUser, "DRYRUN_BEFORE_ROLE_USER")
	assert.Equal(t, 0, len(report.Before.Roles), "DRYRUN_BEFORE_ROLES_COUNT")
	assert.Equal(t, 1, report.Changed, "DRYRUN_CHANGED")
	assert.Equal(t, 4, len(report.After.Roles), "DRYRUN_AFTER_ROLES_COUNT")
	assert.Equal(t, 1, afterRoleMerchantStaff, "DRYRUN_AFTER_ROLE_MERCHANT_STAFF")
	assert.Equal(t, 1, rolesContain3156(report.After.Roles, "merchant_staff"), "DRYRUN_AFTER_HAS_MERCHANT_STAFF")
	assert.Equal(t, 1, afterXObsolete, "DRYRUN_AFTER_X_OBSOLETE")
	assert.Equal(t, 0, persisted, "DRYRUN_PERSISTED: dry-run must roll back every write")

	replayLog3156(t, "DRYRUN_AUTHORITY_ORGS", len(report.Authority))
	replayLog3156(t, "DRYRUN_BEFORE_ROLE_USER", beforeRoleUser)
	replayLog3156(t, "DRYRUN_BEFORE_ROLES_COUNT", len(report.Before.Roles))
	replayLog3156(t, "DRYRUN_CHANGED", report.Changed)
	replayLog3156(t, "DRYRUN_AFTER_ROLE_MERCHANT_STAFF", afterRoleMerchantStaff)
	replayLog3156(t, "DRYRUN_AFTER_ROLES_COUNT", len(report.After.Roles))
	replayLog3156(t, "DRYRUN_AFTER_HAS_MERCHANT_STAFF", rolesContain3156(report.After.Roles, "merchant_staff"))
	replayLog3156(t, "DRYRUN_AFTER_X_OBSOLETE", afterXObsolete)
	replayLog3156(t, "DRYRUN_PERSISTED", persisted)
	replayLog3156(t, "R1_OK", 1)
}

// R2：apply 首次落库、第二次零写入且不写第二条审计。
func TestReplayMergedAccountApplyIdempotent3156(t *testing.T) {
	env := seedMergeEnv2794(t)
	db := database.GetDB()
	authority := replayAuthority3156(env)

	first, err := ReplayMergedAccountLocal(db, authority, env.x.IAMSub, env.y.IAMSub, false)
	require.NoError(t, err, "APPLY1_ERR: first apply must succeed")
	require.Equal(t, 1, first.Changed, "APPLY1_CHANGED: first apply must change the local mirror")

	gotY := readUser3156(t, db, env.y.ID)
	gotX := readUser3156(t, db, env.x.ID)
	apply1Audit := auditRows3156(t, db)
	apply1Role := 0
	if gotY.Role == "merchant_staff" {
		apply1Role = 1
	}
	apply1XObsolete := 0
	if gotX.Status == "obsolete" {
		apply1XObsolete = 1
	}
	apply1MMOnY := int(merchantRows3156(t, db, env.y.ID))
	apply1MMOnX := int(merchantRows3156(t, db, env.x.ID))
	updatedAtAfterFirst := gotY.UpdatedAt

	second, err := ReplayMergedAccountLocal(db, authority, env.x.IAMSub, env.y.IAMSub, false)
	require.NoError(t, err, "APPLY2_ERR: replay of an already converged pair must not fail")
	require.Equal(t, 0, second.Changed, "APPLY2_CHANGED: second apply must be a no-op")

	gotYAfter := readUser3156(t, db, env.y.ID)
	apply2Audit := auditRows3156(t, db)
	updatedAtUnchanged := 0
	if gotYAfter.UpdatedAt.Equal(updatedAtAfterFirst) {
		updatedAtUnchanged = 1
	}

	assert.Equal(t, 1, apply1Role, "APPLY1_ROLE_MERCHANT_STAFF")
	assert.Equal(t, 4, len(gotY.Roles), "APPLY1_ROLES_COUNT")
	assert.Equal(t, 1, apply1XObsolete, "APPLY1_X_OBSOLETE")
	assert.EqualValues(t, 1, apply1MMOnY, "APPLY1_MM_ON_Y")
	assert.EqualValues(t, 0, apply1MMOnX, "APPLY1_MM_ON_X")
	assert.EqualValues(t, 1, apply1Audit, "APPLY1_AUDIT_ROWS")
	assert.Equal(t, 1, second.AuditRows, "APPLY2_AUDIT_ROWS_REPORT")
	assert.EqualValues(t, 1, apply2Audit, "APPLY2_AUDIT_ROWS")
	assert.Equal(t, 1, updatedAtUnchanged, "APPLY2_UPDATED_AT_UNCHANGED: no-op replay must not write")

	replayLog3156(t, "APPLY1_CHANGED", first.Changed)
	replayLog3156(t, "APPLY1_AUDIT_ROWS", apply1Audit)
	replayLog3156(t, "APPLY1_ROLE_MERCHANT_STAFF", apply1Role)
	replayLog3156(t, "APPLY1_ROLES_COUNT", len(gotY.Roles))
	replayLog3156(t, "APPLY1_X_OBSOLETE", apply1XObsolete)
	replayLog3156(t, "APPLY1_MM_ON_Y", apply1MMOnY)
	replayLog3156(t, "APPLY1_MM_ON_X", apply1MMOnX)
	replayLog3156(t, "APPLY2_CHANGED", second.Changed)
	replayLog3156(t, "APPLY2_AUDIT_ROWS", apply2Audit)
	replayLog3156(t, "APPLY2_UPDATED_AT_UNCHANGED", updatedAtUnchanged)
	replayLog3156(t, "R2_OK", 1)
}

// R3：fail-closed —— 未授权 / 仅 member / 畸形参数 / 本地行缺失。
func TestReplayMergedAccountFailClosed3156(t *testing.T) {
	t.Run("no_grant", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()

		report, err := ReplayMergedAccountLocal(db, nil, env.x.IAMSub, env.y.IAMSub, false)
		require.NoError(t, err, "NOGRANT_ERR: empty authority is a valid (no-grant) input")

		gotY := readUser3156(t, db, env.y.ID)
		mmOnX := int(merchantRows3156(t, db, env.x.ID))
		mmOnY := int(merchantRows3156(t, db, env.y.ID))
		skipped := report.StaffSkipped()
		hasStaff := rolesContain3156(gotY.Roles, "merchant_staff")

		assert.Equal(t, 1, mmOnX, "NOGRANT_MM_ON_X: ungranted staff row must stay on the retired X")
		assert.Equal(t, 0, mmOnY, "NOGRANT_MM_ON_Y")
		assert.Equal(t, 1, skipped, "NOGRANT_SKIPPED")
		assert.Equal(t, 0, hasStaff, "NOGRANT_MERCHANT_STAFF")

		replayLog3156(t, "NOGRANT_MM_ON_X", mmOnX)
		replayLog3156(t, "NOGRANT_MM_ON_Y", mmOnY)
		replayLog3156(t, "NOGRANT_SKIPPED", skipped)
		replayLog3156(t, "NOGRANT_MERCHANT_STAFF", hasStaff)
	})

	t.Run("member_only", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		// `member` 是 IAM 关系角色，但不授予任何 staff 身份（#2794 D3 唯一谓词）。
		authority := []services.UserOrgRelation{
			{OrgID: env.tenantID, Role: "member", FunctionalRoles: []string{"customer"}},
		}

		_, err := ReplayMergedAccountLocal(db, authority, env.x.IAMSub, env.y.IAMSub, false)
		require.NoError(t, err, "MEMBER_ONLY_ERR")

		mmOnY := int(merchantRows3156(t, db, env.y.ID))
		assert.Equal(t, 0, mmOnY, "MEMBER_ONLY_GRANT: member-only relation must not move staff rows")
		replayLog3156(t, "MEMBER_ONLY_GRANT", mmOnY)
	})

	t.Run("self_replay", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		var out bytes.Buffer

		exit := RunMergedAccountReplayCLI(db, &out, true, env.x.IAMSub, env.x.IAMSub)
		assert.Equal(t, 1, exit, "SELF_REPLAY_EXIT: from==to must be rejected")
		replayLog3156(t, "SELF_REPLAY_EXIT", exit)
	})

	t.Run("empty_sub", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		var out bytes.Buffer

		exit := RunMergedAccountReplayCLI(db, &out, true, "", env.y.IAMSub)
		assert.Equal(t, 1, exit, "EMPTY_SUB_EXIT: missing --from-iam-sub must be rejected")
		replayLog3156(t, "EMPTY_SUB_EXIT", exit)
	})

	t.Run("missing_local_user", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()

		_, err := ReplayMergedAccountLocal(db, nil, uuid.NewString(), env.y.IAMSub, true)
		require.Error(t, err, "MISSING_LOCAL_ERR: replay must not invent a local row")
		assert.True(t, errors.Is(err, ErrReplayNoLocalUser), "MISSING_LOCAL_KIND: got %v", err)
		replayLog3156(t, "MISSING_LOCAL_ERR", 1)
	})

	replayLog3156(t, "R3_OK", 1)
}

// replayFakeIAM3156 启动只返回用户详情（organizations[]）的 fake IAM。
func replayFakeIAM3156(t *testing.T, status int, organizations []map[string]interface{}) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "mock-token", "expires_in": 3600, "token_type": "Bearer",
		})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if status != http.StatusOK {
			w.WriteHeader(status)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": "upstream failure"})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"organizations": organizations})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return srv
}

// cliToken3156 从 CLI 输出里取 `NAME=<int>`。
func cliToken3156(t *testing.T, out string, name string) string {
	t.Helper()
	prefix := name + "="
	for _, line := range strings.Split(out, "\n") {
		if strings.HasPrefix(line, prefix) {
			value := strings.TrimSpace(strings.TrimPrefix(line, prefix))
			// 允许 "role=..." 之类的尾随字段（authority 行），只取第一个 token。
			if idx := strings.IndexAny(value, " \t"); idx >= 0 {
				value = value[:idx]
			}
			return value
		}
	}
	t.Fatalf("CLI output is missing %s:\n%s", name, out)
	return ""
}

// R4：生产入口接线（CLI 读 IAM 权威 / 失败不降级 / 零关系不迁移）。
func TestReplayMergedAccountCLI3156(t *testing.T) {
	t.Run("reads_iam_authority", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		authority := replayAuthority3156(env)
		orgs := make([]map[string]interface{}, 0, len(authority))
		for _, rel := range authority {
			raw, err := json.Marshal(rel.FunctionalRoles)
			require.NoError(t, err)
			orgs = append(orgs, map[string]interface{}{
				"id": rel.OrgID, "role": rel.Role, "functional_roles": string(raw), "is_active": true,
			})
		}
		srv := replayFakeIAM3156(t, http.StatusOK, orgs)
		services.SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

		var out bytes.Buffer
		exit := RunMergedAccountReplayCLI(db, &out, true, env.x.IAMSub, env.y.IAMSub)
		output := out.String()
		authorityOrgs := cliToken3156(t, output, "REPLAY_AUTHORITY_ORGS")
		changed := cliToken3156(t, output, "REPLAY_CHANGED")

		assert.Equal(t, 0, exit, "CLI_DRYRUN_EXIT")
		assert.Equal(t, "3", authorityOrgs, "CLI_AUTHORITY_ORGS: CLI must read the IAM authority, not an empty set")
		assert.Equal(t, "1", changed, "CLI_DRYRUN_CHANGED")

		replayLog3156(t, "CLI_DRYRUN_EXIT", exit)
		replayLog3156(t, "CLI_AUTHORITY_ORGS", authorityOrgs)
		replayLog3156(t, "CLI_DRYRUN_CHANGED", changed)
	})

	t.Run("iam_failure_not_downgraded", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		srv := replayFakeIAM3156(t, http.StatusInternalServerError, nil)
		services.SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

		var out bytes.Buffer
		exit := RunMergedAccountReplayCLI(db, &out, false, env.x.IAMSub, env.y.IAMSub)

		gotY := readUser3156(t, db, env.y.ID)
		gotX := readUser3156(t, db, env.x.ID)
		writes := 0
		if gotY.Role != "USER" || gotX.Status == "obsolete" || merchantRows3156(t, db, env.x.ID) != 1 {
			writes = 1
		}

		assert.Equal(t, 1, exit, "CLI_IAM500_EXIT: a failed authority read must abort")
		assert.Equal(t, 0, writes, "CLI_IAM500_WRITES: failed read must not write")

		replayLog3156(t, "CLI_IAM500_EXIT", exit)
		replayLog3156(t, "CLI_IAM500_WRITES", writes)
	})

	t.Run("no_relations", func(t *testing.T) {
		env := seedMergeEnv2794(t)
		db := database.GetDB()
		srv := replayFakeIAM3156(t, http.StatusOK, []map[string]interface{}{})
		services.SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

		var out bytes.Buffer
		exit := RunMergedAccountReplayCLI(db, &out, true, env.x.IAMSub, env.y.IAMSub)
		output := out.String()
		skipped := cliToken3156(t, output, "REPLAY_SKIPPED_ROWS")
		authorityOrgs := cliToken3156(t, output, "REPLAY_AUTHORITY_ORGS")

		assert.Equal(t, 0, exit, "CLI_NOAUTH_EXIT: an empty authority is a valid (no-grant) input")
		assert.Equal(t, "0", authorityOrgs, "CLI_NOAUTH_AUTHORITY_ORGS")
		assert.Equal(t, "1", skipped, "CLI_NOAUTH_SKIPPED: ungranted staff row must stay on X")

		replayLog3156(t, "CLI_NOAUTH_EXIT", exit)
		replayLog3156(t, "CLI_NOAUTH_AUTHORITY_ORGS", authorityOrgs)
		replayLog3156(t, "CLI_NOAUTH_SKIPPED", skipped)
	})

	replayLog3156(t, "R4_OK", 1)
}
