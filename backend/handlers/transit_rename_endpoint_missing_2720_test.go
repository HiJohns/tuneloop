package handlers

// #2720：中转网点改名入口（`PUT /api/admin/transit-sites/:id`）的「上游端点缺失」夹具。
//
// 缺口：`#2707` 只覆盖了网点入口（`PUT /api/sites/:id`）。中转网点改名的 `50015 → HTTP 500`
// 依赖 `UpdateAdminTransitSite` 新增分支（`iamEndpointMissingFailure` 直接返回三元组），
// 但既有 `#2674/#2677` 夹具只有 ok / conflict / forbidden 三态，表达不了 404 的两种形状，
// 因此该分支没有任何失败测试。一旦上游协议或 helper 漂移，「版本旧」会静默回到 false-404。
//
// 本用例两轮 fake IAM 改名响应：
//   轮 1 端点缺失 404 `{"message":"Not Found"}` → HTTP 500 + 50015 + iamConfigErrorMessage，
//        且本地 sites.name 不变、IAM 改名恰好 1 次、诊断日志含 endpoint_missing=true；
//   轮 2 业务 404 `{"error":"organization not found"}` → HTTP 404 + 40400 + 「IAM 组织不存在」。
//
// Evidence rows: R2（`scripts/verify-2720.sh r2`）。

import (
	"fmt"
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func TestTransitRenameEndpointMissing_2720(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	logBuf := captureLog2592(t)

	tenantID, _, _ := testfixtures.NewTenantIDs("2720aa0c0001")
	testfixtures.SeedTenantFK(t, db, tenantID)

	type outcome struct {
		status   int
		code     int
		message  string
		local    string
		iamCalls int
		logDelta string
	}

	// 每个网点名在同一租户内唯一（uq_sites_tenant_name），两轮各用独立旧名/新名。
	round := func(t *testing.T, iamBody, oldName, newName string) outcome {
		t.Helper()
		rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "ok"}
		rec.setRename404(iamBody, false)
		installTransitNameIAM2674(t, rec)
		router := transitNameRouter2674()
		site := seedTransitNameSite2674(t, tenantID, oldName)

		logStart := len(logBuf.String())
		status, resp := doTransitNameJSON2674(t, router, http.MethodPut,
			"/api/admin/transit-sites/"+site.ID, tenantID, map[string]interface{}{"name": newName})
		var updated models.Site
		require.NoError(t, db.Where("id = ?", site.ID).First(&updated).Error)
		return outcome{
			status:   status,
			code:     codeOf2674(resp),
			message:  messageOf2720(resp),
			local:    updated.Name,
			iamCalls: len(rec.renameCalls()),
			logDelta: logBuf.String()[logStart:],
		}
	}

	// 轮 1：端点缺失（无业务信封）→ 500 / 50015。
	emOld := "旧站名-2720-em"
	em := round(t, `{"message":"Not Found"}`, emOld, "新站名-2720-em")
	require.Equal(t, http.StatusInternalServerError, em.status, "端点缺失必须 500: %s", em.message)
	require.Equal(t, 50015, em.code, "code 必须 50015")
	require.Equal(t, iamConfigErrorMessage, em.message, "文案必须与 iamConfigErrorMessage 逐字一致")
	require.Equal(t, emOld, em.local, "端点缺失时不得写本地名")
	require.Equal(t, 1, em.iamCalls, "每次请求 IAM 改名恰好 1 次")
	require.Contains(t, em.logDelta, "endpoint_missing=true", "诊断日志必须含 endpoint_missing=true")

	// 上游串不得透出。
	leak := 0
	for _, bad := range []string{"Not Found", "iam rejected", "404"} {
		if strings.Contains(em.message, bad) {
			leak++
		}
	}
	require.Zero(t, leak, "上游串不得出现在响应文案里: %q", em.message)

	// 轮 2：业务 404（带信封）→ 404 / 40400，保持「组织不存在」语义。
	bizOld := "旧站名-2720-biz"
	biz := round(t, `{"error":"organization not found"}`, bizOld, "新站名-2720-biz")
	require.Equal(t, http.StatusNotFound, biz.status, "业务 404 必须 404: %s", biz.message)
	require.Equal(t, 40400, biz.code, "业务 404 code 必须 40400")
	require.Contains(t, biz.message, "IAM 组织不存在", "业务 404 文案须点明组织不存在")
	require.Equal(t, bizOld, biz.local, "业务 404 时不得写本地名")

	fmt.Printf("TR_EM_HTTP=%d\n", em.status)
	fmt.Printf("TR_EM_CODE=%d\n", em.code)
	fmt.Printf("TR_EM_MSG_CANONICAL=%d\n", bit2720(em.message == iamConfigErrorMessage))
	fmt.Printf("TR_EM_UPSTREAM_LEAK=%d\n", leak)
	fmt.Printf("TR_EM_LOCAL_NAME_UNCHANGED=%d\n", bit2720(em.local == emOld))
	fmt.Printf("TR_EM_IAM_CALLS=%d\n", em.iamCalls)
	fmt.Printf("TR_EM_LOG_ENDPOINT_MISSING=%d\n", bit2720(strings.Contains(em.logDelta, "endpoint_missing=true")))
	fmt.Printf("TR_BIZ_HTTP=%d\n", biz.status)
	fmt.Printf("TR_BIZ_CODE=%d\n", biz.code)
	fmt.Printf("TR_BIZ_MSG_ORG_NOT_FOUND=%d\n", bit2720(strings.Contains(biz.message, "IAM 组织不存在")))
	fmt.Printf("R2_OK=1\n")
}
