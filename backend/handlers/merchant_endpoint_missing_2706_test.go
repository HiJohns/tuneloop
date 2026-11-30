package handlers

// #2706：转让所有权把 IAM 的**传输层 404**（上游未部署该路由）分流为持久配置类
// （`500 / 50015` + 固定文案），同时保留**业务 404**（`404 / 40400` + 上游原因）。
//
// R2（矩阵）：fake IAM 以三种「非业务信封」404 形状响应（Echo JSON `{"message":"Not Found"}`、
// 明文 `404 page not found`、空 body）→ 三者均 500/50015、文案固定、不透传上游串、
// 不含「请稍后再试」、本地 admin_uid 与成员角色不变、IAM 只被调用一次、诊断日志含
// `endpoint missing`。
// R3（矩阵）：fake IAM 回结构化业务 404 → 仍 `404 / 40400`，上游原因保留（回归护栏）。

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

// transferEndpointMissingShape2706 is one transport-level 404 envelope shape.
type transferEndpointMissingShape2706 struct {
	name   string
	raw    string
	asText bool
}

func transferEndpointMissingShapes2706() []transferEndpointMissingShape2706 {
	return []transferEndpointMissingShape2706{
		// echo DefaultHTTPErrorHandler（labstack/echo v4.15.1）对未注册路由的响应。
		{name: "json", raw: `{"message":"Not Found"}`, asText: false},
		// 反代/明文兜底（net/http 默认 404 handler）。
		{name: "text", raw: "404 page not found\n", asText: true},
		// 中间件吞掉 body 后只回状态码。
		{name: "empty", raw: "", asText: true},
	}
}

// TestTransferOwnershipEndpointMissing_2706 asserts the transport-level 404
// split (R2). Every shape must produce the canonical persistent-config triple.
func TestTransferOwnershipEndpointMissing_2706(t *testing.T) {
	shapes := transferEndpointMissingShapes2706()

	canonical := 0
	leaks := 0
	retryHints := 0
	localUnchanged := true
	callsOK := true
	logSeen := 0
	observed := make(map[string][2]int, len(shapes))

	for _, shape := range shapes {
		t.Run(shape.name, func(t *testing.T) {
			f := seedOwnershipFixture2546(t)
			mock := &ownershipIAMMock2546{
				transferStatus:      http.StatusNotFound,
				transferErrorRaw:    shape.raw,
				transferErrorAsText: shape.asText,
			}
			setupOwnershipIAMMock2546(t, mock)

			logs := captureLog2592(t)
			r := ownershipRouter2546(t, f.orgID, f.orgID)
			w := doOwnershipRequest2546(t, r, http.MethodPost, "/merchants/"+f.merchantID+"/transfer-ownership",
				`{"user_id":"`+f.staffID+`"}`)

			body := w.Body.String()
			require.Equal(t, http.StatusInternalServerError, w.Code, "%s 形状必须 500：%s", shape.name, body)
			var resp ownershipResponse2546
			require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), body)
			assert.Equal(t, 50015, resp.Code, "%s 形状必须是持久配置码", shape.name)
			if resp.Message == iamConfigErrorMessage {
				canonical++
			}
			if strings.Contains(body, "Not Found") || strings.Contains(body, "page not found") {
				leaks++
			}
			if strings.Contains(body, "请稍后再试") {
				retryHints++
			}

			var merchant models.Merchant
			require.NoError(t, database.GetDB().Where("id = ?", f.merchantID).First(&merchant).Error)
			if merchant.AdminUID != f.ownerID {
				localUnchanged = false
			}
			assert.Equal(t, f.ownerID, merchant.AdminUID, "LOCAL_OWNER_UNCHANGED（端点缺失不得改本地）")

			var targetRow models.MerchantMember
			require.NoError(t, database.GetDB().
				Where("merchant_id = ? AND user_id = ?", f.merchantID, f.staffID).First(&targetRow).Error)
			if targetRow.Role != "merchant_staff" {
				localUnchanged = false
			}
			assert.Equal(t, "merchant_staff", targetRow.Role, "TARGET_ROLE_UNCHANGED")

			mock.mu.Lock()
			calls := mock.transferCalls
			mock.mu.Unlock()
			if calls != 1 {
				callsOK = false
			}
			assert.Equal(t, 1, calls, "IAM_TRANSFER_CALLS=1（不重试、不吞错）")

			if strings.Contains(logs.String(), "endpoint missing") {
				logSeen++
			}
			assert.Contains(t, logs.String(), "endpoint missing", "诊断日志必须含 endpoint missing")

			observed[shape.name] = [2]int{w.Code, resp.Code}
			t.Logf("EM_%s_HTTP=%d EM_%s_CODE=%d", strings.ToUpper(shape.name), w.Code, strings.ToUpper(shape.name), resp.Code)
		})
	}

	for _, shape := range shapes {
		got, ok := observed[shape.name]
		if !ok {
			got = [2]int{0, 0}
		}
		t.Logf("EM_%s_HTTP=%d", strings.ToUpper(shape.name), got[0])
		t.Logf("EM_%s_CODE=%d", strings.ToUpper(shape.name), got[1])
	}
	t.Logf("EM_MSG_CANONICAL=%d", canonical)
	t.Logf("EM_UPSTREAM_LEAK=%d", leaks)
	t.Logf("EM_RETRY_HINT=%d", retryHints)

	localFlag := 0
	if localUnchanged {
		localFlag = 1
	}
	callsFlag := 0
	if callsOK {
		callsFlag = 1
	}
	logFlag := 0
	if logSeen == len(shapes) {
		logFlag = 1
	}
	t.Logf("EM_LOCAL_UNCHANGED=%d", localFlag)
	t.Logf("EM_IAM_TRANSFER_CALLS=%d", callsFlag)
	t.Logf("EM_LOG_ENDPOINT_MISSING=%d", logFlag)

	require.Equal(t, len(shapes), canonical, "三种形状都必须回固定文案")
	require.Zero(t, leaks, "响应不得透传上游串")
	require.Zero(t, retryHints, "持久配置类不得提示稍后再试")
	require.True(t, localUnchanged, "端点缺失时本地指针/角色不得变化")
	require.True(t, callsOK, "每种形状只允许调用 IAM 一次")
	require.Equal(t, len(shapes), logSeen, "每种形状都必须留一行 endpoint missing 诊断日志")

	if t.Failed() {
		return
	}
	t.Logf("R2_OK=1")
}

// TestTransferOwnershipBusiness404Preserved_2706 is the regression guard (R3):
// beaconiam's structured business 404 must keep 404/40400 and its upstream
// reason — the split must not become a blanket rewrite of every IAM 404.
func TestTransferOwnershipBusiness404Preserved_2706(t *testing.T) {
	const reason = "target user is not an active member of this organization"

	f := seedOwnershipFixture2546(t)
	mock := &ownershipIAMMock2546{
		transferStatus:   http.StatusNotFound,
		transferErrorRaw: `{"error":"` + reason + `"}`,
	}
	setupOwnershipIAMMock2546(t, mock)

	r := ownershipRouter2546(t, f.orgID, f.orgID)
	w := doOwnershipRequest2546(t, r, http.MethodPost, "/merchants/"+f.merchantID+"/transfer-ownership",
		`{"user_id":"`+f.staffID+`"}`)

	body := w.Body.String()
	require.Equal(t, http.StatusNotFound, w.Code, "业务 404 必须保持 404：%s", body)
	var resp ownershipResponse2546
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), body)
	assert.Equal(t, 40400, resp.Code, "业务 404 必须保持 40400")
	assert.Contains(t, resp.Message, reason, "业务原因必须保留（不得一刀切吞掉可行动语义）")

	var merchant models.Merchant
	require.NoError(t, database.GetDB().Where("id = ?", f.merchantID).First(&merchant).Error)
	assert.Equal(t, f.ownerID, merchant.AdminUID, "LOCAL_OWNER_UNCHANGED")

	upstreamKept := 0
	if strings.Contains(resp.Message, reason) {
		upstreamKept = 1
	}

	t.Logf("STRUCTURED_404_HTTP=%d", w.Code)
	t.Logf("STRUCTURED_404_CODE=%d", resp.Code)
	t.Logf("STRUCTURED_404_UPSTREAM_KEPT=%d", upstreamKept)
	if w.Code != http.StatusNotFound || resp.Code != 40400 || upstreamKept != 1 {
		t.Fatalf("业务 404 分流错误：status=%d code=%d", w.Code, resp.Code)
	}
	t.Logf("R3_OK=1")
}
