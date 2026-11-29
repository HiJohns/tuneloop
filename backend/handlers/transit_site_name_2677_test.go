package handlers

// #2677（Follow-up of #2674）：为 `UpdateAdminTransitSite` 新增的三条分支补定向用例——
//   ① 平台锚点守卫（org_id == tenant_id）→ 400/40002，IAM 调用 0 次（#2674 D4 第三项）；
//   ② 用户令牌 403 且 actor 持 organization_update 位 → 服务凭据重试一次（D3 / #2457 D3）；
//   ③ IAM 已改名、本地写失败 → 500/50000「…请重试」，本地不落笔（D7 第二半）。
//
// 生产代码（backend/handlers/transit_site_admin.go）一行不改（D1）；若用例暴露实现缺陷，
// 按 D2 走 escalation_router 另立修复单，不在本单就地改 handler。
//
// 与 R1–R6 同口径：每条用例把 `TOKEN=VALUE` 打到 stdout **行首**（fmt.Printf），
// 供 scripts/verify-2677.sh r10 用 `grep -qxF` 精确整行断言。

import (
	"errors"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// seedTransitNameAnchor2677 建一个**平台锚点**中转网点：org_id == tenant_id
// （#2547 之前遗留的历史行；改它的名等于改平台根组织名）。
func seedTransitNameAnchor2677(t *testing.T, tenantID, name string) models.Site {
	t.Helper()
	site := models.Site{
		ID:       uuid.New().String(),
		TenantID: tenantID,
		OrgID:    tenantID,
		Name:     name,
		Address:  "上海市徐汇区xx路2号",
		Phone:    "021-22223333",
		Type:     transitSiteType,
		Status:   "active",
	}
	require.NoError(t, database.GetDB().Create(&site).Error)
	return site
}

// failUpdateOnSites2677 用 GORM 回调给 `sites` 表的 UPDATE 注入确定性失败
// （在 gorm:update 之前触发、`t.Cleanup` 移除；同 #2592 的仓内先例）。
// 只覆盖 handler 的失败分支与文案——真实 PostgreSQL 错误码/事务回滚形态不在本单范围
// （见计划「工具盲区」）。
func failUpdateOnSites2677(t *testing.T, message string) {
	t.Helper()
	db := database.GetDB()
	table := db.NamingStrategy.TableName("Site")
	cbName := "test:inject_" + table + "_update_failure_2677_" + uuid.NewString()[:8]
	require.NoError(t, db.Callback().Update().Before("gorm:update").Register(cbName, func(tx *gorm.DB) {
		if tx.Statement != nil && tx.Statement.Table == table {
			_ = tx.AddError(errors.New(message))
		}
	}))
	t.Cleanup(func() { _ = db.Callback().Update().Remove(cbName) })
}

// R10(a)：平台锚点守卫——含「现值 + 尾空格」的空白绕过变体，均在 IAM 调用之前拒绝。
func TestUpdateTransitName2677_AnchorGuard(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2677aa0c0001")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "ok"}
	installTransitNameIAM2674(t, rec)
	// 守卫位置在 IAM 之前，与 sysperm 无关；用既有 router（sysperm=0）即可。
	router := transitNameRouter2674()

	site := seedTransitNameAnchor2677(t, tenantID, "平台锚点中转站")
	require.Equal(t, site.TenantID, site.OrgID, "夹具前提：锚点网点 org_id == tenant_id")

	// (a) 直接改名 → 400/40002，IAM PUT 0 次。
	status, resp := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+site.ID, tenantID,
		map[string]interface{}{"name": "锚点改名尝试"})
	require.Equal(t, http.StatusBadRequest, status, "锚点改名必须被拒绝: %v", resp)
	require.Equal(t, 40002, codeOf2674(resp))
	anchorCalls := len(rec.renameCalls())

	// (b) 空白绕过：现值 + 尾空格（rawChanged=true、nameChanged=false）也必须先过守卫。
	bypassStatus, bypassResp := doTransitNameJSON2674(t, router, http.MethodPut,
		"/api/admin/transit-sites/"+site.ID, tenantID,
		map[string]interface{}{"name": "平台锚点中转站 "})
	require.Equal(t, http.StatusBadRequest, bypassStatus, "空白绕过必须仍被锚点守卫拦住: %v", bypassResp)
	require.Equal(t, 40002, codeOf2674(bypassResp))
	bypassCalls := len(rec.renameCalls()) - anchorCalls

	var after models.Site
	require.NoError(t, db.Where("id = ?", site.ID).First(&after).Error)

	fmt.Printf("ANCHOR_HTTP=%d\n", status)
	fmt.Printf("ANCHOR_CODE=%d\n", codeOf2674(resp))
	fmt.Printf("ANCHOR_IAM_PUT_CALLS=%d\n", anchorCalls)
	fmt.Printf("ANCHOR_LOCAL_UNCHANGED=%d\n", bit2674(after.Name == "平台锚点中转站"))
	fmt.Printf("ANCHOR_BYPASS_HTTP=%d\n", bypassStatus)
	fmt.Printf("ANCHOR_BYPASS_IAM_PUT_CALLS=%d\n", bypassCalls)

	require.Zero(t, anchorCalls, "锚点守卫必须在 IAM 调用之前")
	require.Zero(t, bypassCalls, "空白绕过不得调用 IAM")
	require.Equal(t, "平台锚点中转站", after.Name, "锚点网点名不得被任何路径改写")
}

// R10(b)：用户令牌被 IAM 403 拒绝，但 actor 已持 organization_update 位
// → 用服务凭据重试**一次**，两次都写同一归一化名，最终 200。
func TestUpdateTransitName2677_ForbiddenEscalatesToServiceCredentials(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2677aa0c0002")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{
		primaryID:       uuid.New().String(),
		renameMode:      "ok",
		userTokenStatus: http.StatusForbidden, // 只拒调用者令牌；服务凭据仍 200
	}
	installTransitNameIAM2674(t, rec)
	router := transitNameRouterPerm2674(1 << middleware.SysPermOrganizationUpdate)

	site := seedTransitNameSite2674(t, tenantID, "降级前站名")
	status, resp := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+site.ID, tenantID,
		map[string]interface{}{"name": " 降级后\u3000站名 "})
	require.Equal(t, http.StatusOK, status, "持 organization_update 位必须降级成功: %v", resp)

	calls := rec.renameCalls()
	require.Len(t, calls, 2, "403 后必须用服务凭据重试恰好一次")
	require.Contains(t, calls[0].User, transitNameUserToken2674, "首次必须是调用者令牌")
	require.Equal(t, site.OrgID, calls[0].Org, "两次都必须指向站点自己的组织")
	require.Equal(t, site.OrgID, calls[1].Org)

	svcCredential := strings.Contains(calls[1].User, "mock-client-token")
	var updated models.Site
	require.NoError(t, db.Where("id = ?", site.ID).First(&updated).Error)

	fmt.Printf("ESCALATED_HTTP=%d\n", status)
	fmt.Printf("ESCALATED_IAM_PUT_CALLS=%d\n", len(calls))
	fmt.Printf("ESCALATED_SERVICE_CREDENTIAL=%d\n", bit2674(svcCredential))
	fmt.Printf("ESCALATED_NAMES_EQUAL=%d\n", bit2674(calls[0].Name == updated.Name && calls[1].Name == updated.Name))

	require.True(t, svcCredential, "第二次必须使用服务凭据（Authorization=%q）", calls[1].User)
	require.Equal(t, "降级后 站名", updated.Name, "本地名必须是归一化串")
	require.Equal(t, "降级后 站名", calls[0].Name)
	require.Equal(t, "降级后 站名", calls[1].Name)
}

// R10(c)：IAM 已改名、本地 `sites` UPDATE 失败 → 500/50000 且文案含「请重试」，
// 本地名保持旧值（IAM 与本地真值分裂的唯一可观测出口）。
func TestUpdateTransitName2677_LocalWriteFailureAfterIAMRename(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2677aa0c0003")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "ok"}
	installTransitNameIAM2674(t, rec)
	router := transitNameRouter2674()

	site := seedTransitNameSite2674(t, tenantID, "本地失败前站名")
	failUpdateOnSites2677(t, "sentinel2677: injected sites update failure")

	status, resp := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+site.ID, tenantID,
		map[string]interface{}{"name": "本地失败后站名"})
	msg, _ := resp["message"].(string)
	msgRetry := strings.Contains(msg, "请重试")

	calls := rec.renameCalls()
	var after models.Site
	require.NoError(t, db.Where("id = ?", site.ID).First(&after).Error)

	fmt.Printf("LOCALFAIL_HTTP=%d\n", status)
	fmt.Printf("LOCALFAIL_CODE=%d\n", codeOf2674(resp))
	fmt.Printf("LOCALFAIL_MSG_RETRY=%d\n", bit2674(msgRetry))
	fmt.Printf("LOCALFAIL_IAM_RENAMED=%d\n", bit2674(len(calls) == 1 && calls[0].Name == "本地失败后站名"))
	fmt.Printf("LOCALFAIL_LOCAL_UNCHANGED=%d\n", bit2674(after.Name == "本地失败前站名"))

	require.Equal(t, http.StatusInternalServerError, status, "本地写失败必须 500: %v", resp)
	require.Equal(t, 50000, codeOf2674(resp))
	require.True(t, msgRetry, "错误文案必须告知可重试（实际=%q）", msg)
	require.Len(t, calls, 1, "改名成功路径只调 IAM 一次")
	require.Equal(t, "本地失败后站名", calls[0].Name, "IAM 侧已改名（真值分裂已发生）")
	require.Equal(t, "本地失败前站名", after.Name, "本地写失败不得留下半截名字")
}
