package handlers

// #2649 R12：`23505` 竞态（IAM 已建组织 → 本地 `uq_sites_tenant_name` 拒绝）后必须
// best-effort 补偿删除 IAM 组织（口径同 #2552 D5），不留孤儿组织；补偿失败只记
// `CRITICAL` 日志，不得把对外 409 退化成 500。
//
//   R12 正向 → HTTP=409 / CODE=40900 / IAM_CREATE_CALLS=1 / ORG_DELETE_CALLS=1 /
//              ORG_COUNT_UNCHANGED=1 / LOCAL_ROWS_ADDED=0
//   R12 负例 → NEG_HTTP=409（补偿失败不改对外语义）/ NEG_COMP_ERR_LOGGED=1 /
//              NEG_ORG_COUNT_UNCHANGED=0（best-effort 失败时孤儿保留，语义明确记录）

import (
	"log"
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func TestCreateSite_OrphanOrgCompensation_2649(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	// 竞态依赖真实唯一部分索引（测试库只由 AutoMigrate 建表，不含迁移原生索引）。
	applySiteNameIndex2455(t, db)

	// 正向：本地落库撞 23505 → 已建的 IAM 组织必须被补偿删除。
	t.Run("local insert conflict compensates the created IAM org", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		merchant := seedMerchant2455(t, db, "cadenza-r12")
		raceName := "竞态补偿-" + uuid.NewString()[:8]
		router := siteNameRouter2455()

		orgCountBefore := iam.orgCount()
		var hookErr error
		iam.setOnCreate(func() {
			// IAM 组织已建成、本地写入前，另一节点抢先插入同名网点。
			hookErr = db.Create(&models.Site{
				ID:       uuid.NewString(),
				TenantID: merchant.OrgID,
				OrgID:    uuid.NewString(),
				Name:     raceName,
				Status:   "active",
			}).Error
		})

		code, resp := postSite2455(t, router, merchant.TenantID, merchant.OrgID,
			`{"name":"`+raceName+`"}`)
		iam.setOnCreate(nil)

		require.NoError(t, hookErr, "fixture: 抢先插入的同名网点必须成功（制造 23505 竞态）")
		require.Equal(t, http.StatusConflict, code, "RACE_MAPPED：唯一冲突必须映射 409，实际 %d %v", code, resp)
		require.EqualValues(t, 40900, resp["code"])

		createCalls, _ := iam.counts()
		require.Equal(t, 1, createCalls, "IAM_CREATE_CALLS=1：组织由 IAM 先建")

		deleteCalls := iam.deleteStats()
		require.Equal(t, 1, deleteCalls, "ORG_DELETE_CALLS=1：本地落库失败必须尝试补偿删除 IAM 组织")

		orgCountUnchanged := boolToInt2649(iam.orgCount() == orgCountBefore)
		require.Equal(t, 1, orgCountUnchanged,
			"ORG_COUNT_UNCHANGED=1：补偿后 IAM 组织数必须回到创建前（before=%d after=%d）",
			orgCountBefore, iam.orgCount())

		var rows int64
		require.NoError(t, db.Model(&models.Site{}).
			Where("tenant_id = ? AND name = ?", merchant.OrgID, raceName).Count(&rows).Error)
		localRowsAdded := int(rows) - 1
		require.Equal(t, 0, localRowsAdded,
			"LOCAL_ROWS_ADDED=0：被拒绝的创建不得落本地行（只剩 fixture 抢先插入的一行）")

		t.Logf("HTTP=%d", code)
		t.Logf("CODE=%v", resp["code"])
		t.Logf("IAM_CREATE_CALLS=%d", createCalls)
		t.Logf("ORG_DELETE_CALLS=%d", deleteCalls)
		t.Logf("ORG_COUNT_UNCHANGED=%d", orgCountUnchanged)
		t.Logf("LOCAL_ROWS_ADDED=%d", localRowsAdded)
	})

	// 负例：补偿删除失败 → 只记 CRITICAL，对外仍是 409/40900；孤儿保留（语义明确记录）。
	t.Run("compensation failure is logged but never changes the response", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		iam.setDeleteFails(true)
		merchant := seedMerchant2455(t, db, "cadenza-r12-neg")
		raceName := "竞态补偿负例-" + uuid.NewString()[:8]
		router := siteNameRouter2455()

		var logBuf strings.Builder
		originalOut := log.Writer()
		log.SetOutput(&logBuf)
		defer log.SetOutput(originalOut)

		orgCountBefore := iam.orgCount()
		var hookErr error
		iam.setOnCreate(func() {
			hookErr = db.Create(&models.Site{
				ID:       uuid.NewString(),
				TenantID: merchant.OrgID,
				OrgID:    uuid.NewString(),
				Name:     raceName,
				Status:   "active",
			}).Error
		})

		code, resp := postSite2455(t, router, merchant.TenantID, merchant.OrgID,
			`{"name":"`+raceName+`"}`)
		iam.setOnCreate(nil)

		require.NoError(t, hookErr, "fixture: 抢先插入的同名网点必须成功（制造 23505 竞态）")
		require.Equal(t, http.StatusConflict, code,
			"NEG_HTTP=409：补偿失败不得把对外 409 退化为 500，实际 %d %v", code, resp)
		require.EqualValues(t, 40900, resp["code"])

		compErrLogged := boolToInt2649(strings.Contains(logBuf.String(),
			"CRITICAL: orphan org compensation failed"))
		require.Equal(t, 1, compErrLogged,
			"NEG_COMP_ERR_LOGGED=1：补偿失败必须以 CRITICAL 记录，日志=%q", logBuf.String())

		orgCountUnchanged := boolToInt2649(iam.orgCount() == orgCountBefore)
		require.Equal(t, 0, orgCountUnchanged,
			"NEG_ORG_COUNT_UNCHANGED=0：best-effort 失败时孤儿组织保留（不得伪称已补偿）")

		t.Logf("NEG_HTTP=%d", code)
		t.Logf("NEG_CODE=%v", resp["code"])
		t.Logf("NEG_COMP_ERR_LOGGED=%d", compErrLogged)
		t.Logf("NEG_ORG_COUNT_UNCHANGED=%d", orgCountUnchanged)
	})
}

func boolToInt2649(b bool) int {
	if b {
		return 1
	}
	return 0
}
