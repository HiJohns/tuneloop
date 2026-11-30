package handlers

// #2707：网点改名（PUT /api/sites 生产入口）遇 IAM 端点缺失 → 500/50015 固定文案，
// 业务 404（组织不存在）仍 404/40400。
//
// R2（矩阵）：两轮 fake IAM 404
//   - 非业务信封 `{"message":"Not Found"}`（上游未部署该路由）→ 500 / 50015 / 固定文案，
//     响应不含上游串或「组织不存在」，sites.name 不被写入；
//   - 业务信封 `{"error":"organization not found"}` → 404 / 40400 /「IAM 组织不存在（org_id 失效）」。

import (
	"net/http"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

const (
	siteRenameEndpointMissingBody2707 = `{"message":"Not Found"}`
	siteRenameBusinessBody2707        = `{"error":"organization not found"}`
)

// TestSiteRenameEndpointMissing_2707 asserts the transport-level 404 split on the
// real UpdateSite entry point (R2).
func TestSiteRenameEndpointMissing_2707(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	iam := newFakeIAMSite2455(t)

	merchant := seedMerchant2455(t, db, "cadenza-2707")
	target := seedSiteNamed2455(t, db, merchant.OrgID, "中关村店")
	r := siteNameRouter2455()

	// 轮 1：传输层 404（端点缺失）。
	iam.setRename404(siteRenameEndpointMissingBody2707, false)
	code, resp := putSite2455(t, r, merchant.OrgID, target.ID, `{"name":"中关村店-新"}`)

	require.Equal(t, http.StatusInternalServerError, code, "%v", resp)
	require.EqualValues(t, 50015, resp["code"], "%v", resp)
	msg, _ := resp["message"].(string)
	require.Equal(t, iamConfigErrorMessage, msg, "端点缺失必须回固定文案")

	rawResp := msg
	upstreamLeak := 0
	if strings.Contains(rawResp, "Not Found") || strings.Contains(rawResp, "organization not found") ||
		strings.Contains(rawResp, "IAM 组织不存在") {
		upstreamLeak = 1
	}
	require.Zero(t, upstreamLeak, "响应不得透传上游串或「组织不存在」")

	var after models.Site
	require.NoError(t, db.Where("id = ?", target.ID).First(&after).Error)
	require.Equal(t, "中关村店", after.Name, "IAM 失败不得落本地改名")

	_, renameCalls := iam.counts()
	require.Equal(t, 1, renameCalls, "IAM_TRANSFER/RENAME_CALLS=1（不重试、不吞错）")

	emHTTP, emCode, emCanonical, emNameUnchanged := code, codeOf2707(resp), 0, 0
	if msg == iamConfigErrorMessage {
		emCanonical = 1
	}
	if after.Name == "中关村店" {
		emNameUnchanged = 1
	}
	t.Logf("RENAME_EM_HTTP=%d", emHTTP)
	t.Logf("RENAME_EM_CODE=%d", emCode)
	t.Logf("RENAME_EM_MSG_CANONICAL=%d", emCanonical)
	t.Logf("RENAME_EM_UPSTREAM_LEAK=%d", upstreamLeak)
	t.Logf("RENAME_EM_LOCAL_NAME_UNCHANGED=%d", emNameUnchanged)
	t.Logf("RENAME_EM_IAM_CALLS=%d", renameCalls)

	// 轮 2：业务 404（组织确实不存在）必须保持 404/40400。
	iam.setRename404(siteRenameBusinessBody2707, false)
	code, resp = putSite2455(t, r, merchant.OrgID, target.ID, `{"name":"中关村店-新"}`)
	require.Equal(t, http.StatusNotFound, code, "%v", resp)
	require.EqualValues(t, 40400, resp["code"], "%v", resp)
	bizMsg, _ := resp["message"].(string)
	bizOrgNotFound := 0
	if strings.Contains(bizMsg, "IAM 组织不存在") {
		bizOrgNotFound = 1
	}
	require.Equal(t, 1, bizOrgNotFound, "业务 404 必须保持「组织不存在」语义: %q", bizMsg)

	t.Logf("RENAME_BIZ_HTTP=%d", code)
	t.Logf("RENAME_BIZ_CODE=%d", codeOf2707(resp))
	t.Logf("RENAME_BIZ_MSG_ORG_NOT_FOUND=%d", bizOrgNotFound)

	if t.Failed() {
		return
	}
	t.Logf("R2_OK=1")
}

// codeOf2707 reads the numeric `code` field of a decoded JSON response.
func codeOf2707(resp map[string]interface{}) int {
	if raw, ok := resp["code"].(float64); ok {
		return int(raw)
	}
	return 0
}
