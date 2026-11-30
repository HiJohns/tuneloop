package handlers

// #2720：商户改名两处生产入口的「上游端点缺失」夹具（跟随 #2707 的验收缺口修复）。
//
// 缺口：`#2707` 只给网点入口（`PUT /api/sites/:id`）建了生产入口夹具，商户两处入口
// （自助 `PUT /api/merchant/self`、平台 `PUT /api/merchants/:id`）的 `50015 → HTTP 500`
// 只靠调用方 `switch` 的 `default` 兜底，没有任何失败测试；一旦重构 switch 或状态映射，
// 同一类 false-404（把「上游版本旧」说成「组织不存在」）会静默回归。
//
// 本用例对两处入口各回放两轮 fake IAM body：
//   轮 1 端点缺失 404 `{"message":"Not Found"}`（无 `{"error":…}` 信封）
//        → HTTP 500 + code 50015 + iamConfigErrorMessage，且本地 merchants.name 不变；
//   轮 2 业务 404 `{"error":"organization not found"}`
//        → HTTP 404 + code 40400 + 中文「IAM 组织不存在」。
//
// Evidence rows: R1（`scripts/verify-2720.sh r1`）。每个断言用 fmt.Printf 输出
// `TOKEN=VALUE` 行，供脚本 grep（沿用 #2674/#2677 的 token 风格）。

import (
	"fmt"
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/testutil"
)

// merchantRenameOutcome2720 是一次改名请求的可断言结果。
type merchantRenameOutcome2720 struct {
	status   int
	code     int
	message  string
	local    string
	iamCalls int
	logDelta string
}

func bit2720(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func codeOf2720(body map[string]interface{}) int {
	if v, ok := body["code"].(float64); ok {
		return int(v)
	}
	return -1
}

func messageOf2720(body map[string]interface{}) string {
	if v, ok := body["message"].(string); ok {
		return v
	}
	return ""
}

// runMerchantRename2720 已内联在测试函数里（entry → 路由选择），此处不保留独立 helper。
func TestMerchantRenameEndpointMissing_2720(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	logBuf := captureLog2592(t)

	// round 跑一条入口的一轮，返回可断言结果。
	round := func(t *testing.T, entry string, iamBody string) merchantRenameOutcome2720 {
		t.Helper()
		tenantID, merchantID, _ := seedMerchant2459(t, db, "A")
		iam := newFakeIAMMerchant2459(t, http.StatusNotFound, orgRefs2459("A"))
		iam.setPutError(iamBody, false)

		logStart := len(logBuf.String())
		var (
			status int
			body   map[string]interface{}
		)
		switch entry {
		case "self":
			r := merchantSelfRouter2459(tenantID, tenantID, "OWNER", sysPermOrgView2459)
			status, body = putSelf2459(t, r, `{"name":"B"}`, merchantUserToken2459)
		case "platform":
			r := merchantRouter2459(tenantID, tenantID, "NAMESPACE_ADMIN", 1<<middleware.SysPermTenantUpdate)
			status, body = putMerchant2459(t, r, merchantID, `{"name":"B"}`, merchantUserToken2459)
		default:
			t.Fatalf("unknown entry: %s", entry)
		}
		after := merchantByID2459(t, db, merchantID)
		return merchantRenameOutcome2720{
			status:   status,
			code:     codeOf2720(body),
			message:  messageOf2720(body),
			local:    after.Name,
			iamCalls: iam.putCount(),
			logDelta: logBuf.String()[logStart:],
		}
	}

	// 轮 1：端点缺失（404 且无业务信封）——两处入口都必须 500 / 50015。
	selfEM := round(t, "self", `{"message":"Not Found"}`)
	platEM := round(t, "platform", `{"message":"Not Found"}`)

	require := func(cond bool, format string, args ...interface{}) {
		if !cond {
			t.Fatalf(format, args...)
		}
	}
	require(selfEM.status == http.StatusInternalServerError, "self 端点缺失必须 500，got=%d msg=%s", selfEM.status, selfEM.message)
	require(selfEM.code == 50015, "self code 必须 50015，got=%d", selfEM.code)
	require(selfEM.message == iamConfigErrorMessage, "self 文案必须与 iamConfigErrorMessage 逐字一致，got=%q", selfEM.message)
	require(selfEM.local == "A", "self 端点缺失时不得写本地名，got=%q", selfEM.local)
	require(selfEM.iamCalls == 1, "self 每次请求 IAM 改名恰好 1 次，got=%d", selfEM.iamCalls)
	require(strings.Contains(selfEM.logDelta, "endpoint_missing=true"), "self 诊断日志必须含 endpoint_missing=true")

	require(platEM.status == http.StatusInternalServerError, "平台端点缺失必须 500（switch default），got=%d msg=%s", platEM.status, platEM.message)
	require(platEM.code == 50015, "平台 code 必须 50015，got=%d", platEM.code)
	require(platEM.message == iamConfigErrorMessage, "平台文案必须与 iamConfigErrorMessage 逐字一致，got=%q", platEM.message)
	require(platEM.local == "A", "平台端点缺失时不得写本地名，got=%q", platEM.local)
	require(platEM.iamCalls == 1, "平台每次请求 IAM 改名恰好 1 次，got=%d", platEM.iamCalls)

	// 上游串与「组织不存在」不得透出（false-404 的核心回归面）。
	leak := 0
	for _, msg := range []string{selfEM.message, platEM.message} {
		for _, bad := range []string{"Not Found", "组织不存在", "iam rejected", "404"} {
			if strings.Contains(msg, bad) {
				leak++
			}
		}
	}

	// 轮 2：业务 404（带 `{"error":…}` 信封）——必须保持 404 / 40400 语义。
	selfBiz := round(t, "self", `{"error":"organization not found"}`)
	platBiz := round(t, "platform", `{"error":"organization not found"}`)
	require(selfBiz.status == http.StatusNotFound, "self 业务 404 必须 404，got=%d", selfBiz.status)
	require(selfBiz.code == 40400, "self 业务 404 code 必须 40400，got=%d", selfBiz.code)
	require(strings.Contains(selfBiz.message, "IAM 组织不存在"), "self 业务 404 文案须点明组织不存在，got=%q", selfBiz.message)
	require(selfBiz.local == "A", "self 业务 404 时不得写本地名，got=%q", selfBiz.local)
	require(platBiz.status == http.StatusNotFound, "平台业务 404 必须 404，got=%d", platBiz.status)
	require(platBiz.code == 40400, "平台业务 404 code 必须 40400，got=%d", platBiz.code)
	require(strings.Contains(platBiz.message, "IAM 组织不存在"), "平台业务 404 文案须点明组织不存在，got=%q", platBiz.message)
	require(platBiz.local == "A", "平台业务 404 时不得写本地名，got=%q", platBiz.local)

	fmt.Printf("ME_SELF_EM_HTTP=%d\n", selfEM.status)
	fmt.Printf("ME_SELF_EM_CODE=%d\n", selfEM.code)
	fmt.Printf("ME_SELF_EM_MSG_CANONICAL=%d\n", bit2720(selfEM.message == iamConfigErrorMessage))
	fmt.Printf("ME_SELF_EM_LOCAL_NAME_UNCHANGED=%d\n", bit2720(selfEM.local == "A"))
	fmt.Printf("ME_SELF_BIZ_HTTP=%d\n", selfBiz.status)
	fmt.Printf("ME_SELF_BIZ_CODE=%d\n", selfBiz.code)
	fmt.Printf("ME_PLAT_EM_HTTP=%d\n", platEM.status)
	fmt.Printf("ME_PLAT_EM_CODE=%d\n", platEM.code)
	fmt.Printf("ME_PLAT_BIZ_HTTP=%d\n", platBiz.status)
	fmt.Printf("ME_PLAT_BIZ_CODE=%d\n", platBiz.code)
	fmt.Printf("ME_EM_UPSTREAM_LEAK=%d\n", leak)
	fmt.Printf("ME_EM_IAM_CALLS=%d\n", selfEM.iamCalls)
	fmt.Printf("ME_EM_LOG_ENDPOINT_MISSING=%d\n", bit2720(strings.Contains(selfEM.logDelta, "endpoint_missing=true")))
	fmt.Printf("R1_OK=1\n")
}
