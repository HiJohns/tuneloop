package handlers

// #2733 R2：孤儿面板的「能力缺失」与「上游原文外溢」两条消费者契约。
//
// ① 上游 400 {"error":"invalid user id"}（IAM 未部署 /users/orphans，请求被
//    /users/:id 抢占）→ handler 必须返回 200 + fallback_unsupported=true +
//    endpoint=pending（列表来自 scoped pending），而不是 502。
// ② 上游 500（body 含哨兵串）→ 502/50200 固定中文，响应 message 不得回显上游
//    body（#2497/#2598 口径），上游细节只进日志。
// ③ Purge 的复核调用与 List 同病：同样不得把上游原文拼进 message。

import (
	"bytes"
	"log"
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// orphanLeakSentinel2733 只用于证明「上游原文不外溢到响应」；它必须出现在日志里。
const orphanLeakSentinel2733 = "UPSTREAM_SECRET_BODY"

// startOrphanMock2733 启动 IAM mock：孤儿端点返回指定 status/body，
// 同时提供旧 pending 列表（回退目标）。
func startOrphanMock2733(t *testing.T, orphanStatus int, orphanBody string, pending []map[string]interface{}) {
	t.Helper()
	startIAMMock2364(t, func(mux *http.ServeMux) {
		mux.HandleFunc("/api/v1/users/orphans", func(w http.ResponseWriter, r *http.Request) {
			assert.Equal(t, http.MethodGet, r.Method)
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(orphanStatus)
			_, _ = w.Write([]byte(orphanBody))
		})
		mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
			writeJSON2364(w, map[string]interface{}{"users": pending, "page_size": 100})
		})
	})
}

func newOrphanRouter2733(t *testing.T) *gin.Engine {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	return orphanPanelRouter2470(t, tenantID, uuid.New().String())
}

// TestIAMOrphan2733ShadowedFallback：400 invalid user id → 200 能力缺失降级。
func TestIAMOrphan2733ShadowedFallback(t *testing.T) {
	router := newOrphanRouter2733(t)

	visible := uuid.New().String()
	startOrphanMock2733(t, http.StatusBadRequest, `{"error":"invalid user id"}`,
		[]map[string]interface{}{orphanUserJSON2470(visible, "pending", "", 65)})

	code, resp := doList2470(t, router)
	require.Equal(t, http.StatusOK, code, "抢占形态必须降级为 200（不是 502）；resp=%v", resp)
	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)
	assert.Equal(t, true, data["fallback_unsupported"], "回退必须显式标记能力缺失，不得静默")
	assert.Equal(t, "pending", data["endpoint"])
	list := data["list"].([]interface{})
	require.Len(t, list, 1, "回退路径仍应返回 scoped pending 中的孤儿")
	assert.Equal(t, visible, list[0].(map[string]interface{})["id"])

	t.Logf("SHADOW_FALLBACK_HTTP=200")
	t.Logf("FALLBACK_FLAG=1")
	t.Logf("ENDPOINT_PENDING=1")
}

// TestIAMOrphan2733NoUpstreamLeak：上游 500 → 502 固定中文，原文只进日志。
func TestIAMOrphan2733NoUpstreamLeak(t *testing.T) {
	router := newOrphanRouter2733(t)

	var logBuf bytes.Buffer
	oldWriter := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(oldWriter) })

	startOrphanMock2733(t, http.StatusInternalServerError,
		`{"error":"`+orphanLeakSentinel2733+`"}`, nil)

	code, resp := doList2470(t, router)
	require.Equal(t, http.StatusBadGateway, code, "瞬时失败仍是 502；resp=%v", resp)
	assert.EqualValues(t, 50200, resp["code"])
	msg, _ := resp["message"].(string)
	assert.NotContains(t, msg, orphanLeakSentinel2733, "响应 message 不得回显上游 body")
	assert.Contains(t, msg, "身份服务暂时不可用", "50200 必须是固定中文文案")
	assert.Contains(t, logBuf.String(), orphanLeakSentinel2733, "上游细节必须保留在日志里")

	t.Logf("LIST_NO_UPSTREAM_LEAK=1")
	t.Logf("LIST_MESSAGE_CHINESE=1")
	t.Logf("LOG_HAS_UPSTREAM=1")
}

// TestIAMOrphan2733PurgeNoLeak：Purge 复核失败同样走固定中文出口。
func TestIAMOrphan2733PurgeNoLeak(t *testing.T) {
	router := newOrphanRouter2733(t)

	var logBuf bytes.Buffer
	oldWriter := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(oldWriter) })

	startOrphanMock2733(t, http.StatusInternalServerError,
		`{"error":"`+orphanLeakSentinel2733+`"}`, nil)

	code, resp := doPurge2470(t, router, []string{uuid.New().String()})
	require.Equal(t, http.StatusBadGateway, code, "Purge 复核的瞬时失败仍是 502；resp=%v", resp)
	assert.EqualValues(t, 50200, resp["code"])
	msg, _ := resp["message"].(string)
	assert.NotContains(t, msg, orphanLeakSentinel2733, "Purge 响应 message 不得回显上游 body")
	assert.Contains(t, msg, "身份服务暂时不可用", "Purge 也必须走同一固定中文文案")
	assert.Contains(t, logBuf.String(), orphanLeakSentinel2733, "上游细节必须保留在日志里")

	t.Logf("PURGE_NO_UPSTREAM_LEAK=1")
}

// TestIAMOrphan2733UserAction400Config：非抢占形态的上游 400（`invalid parameters`，
// 服务端代发请求的契约缺陷）必须走持久配置三元组 500/50015，而不是 502/50200
// 「请稍后重试」——面板每次重试都必然失败（D5 / #2598）。
func TestIAMOrphan2733UserAction400Config(t *testing.T) {
	router := newOrphanRouter2733(t)

	var logBuf bytes.Buffer
	oldWriter := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(oldWriter) })

	startOrphanMock2733(t, http.StatusBadRequest,
		`{"error":"invalid parameters","detail":"`+orphanLeakSentinel2733+`"}`, nil)

	code, resp := doList2470(t, router)
	require.Equal(t, http.StatusInternalServerError, code, "400 契约不符是持久配置，不得宣传成可重试；resp=%v", resp)
	assert.EqualValues(t, 50015, resp["code"])
	msg, _ := resp["message"].(string)
	assert.Equal(t, iamConfigErrorMessage, msg, "50015 必须使用统一固定中文")
	assert.NotContains(t, msg, orphanLeakSentinel2733, "响应 message 不得回显上游 body")
	assert.Contains(t, logBuf.String(), orphanLeakSentinel2733, "上游细节必须保留在日志里")

	t.Logf("LIST_400_CONFIG_HTTP=500")
	t.Logf("LIST_400_CONFIG_CODE=50015")
}

// TestIAMOrphan2733ForbiddenConfig：上游 403（命名空间/权限模板缺失）是持久配置失败，
// 必须 500/50015；伪装成 502「请稍后重试」会让系统管理员无限重试。
func TestIAMOrphan2733ForbiddenConfig(t *testing.T) {
	router := newOrphanRouter2733(t)

	var logBuf bytes.Buffer
	oldWriter := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(oldWriter) })

	startOrphanMock2733(t, http.StatusForbidden,
		`{"error":"permission denied","detail":"`+orphanLeakSentinel2733+`"}`, nil)

	code, resp := doList2470(t, router)
	require.Equal(t, http.StatusInternalServerError, code, "403 是持久配置失败；resp=%v", resp)
	assert.EqualValues(t, 50015, resp["code"])
	msg, _ := resp["message"].(string)
	assert.Equal(t, iamConfigErrorMessage, msg)
	assert.NotContains(t, msg, orphanLeakSentinel2733, "响应 message 不得回显上游 body")

	t.Logf("LIST_403_CONFIG_HTTP=500")
	t.Logf("LIST_403_CONFIG_CODE=50015")
	t.Logf("LIST_403_CONFIG_LOGGED=%d", sentinelInLog(logBuf.String()))
}

// TestIAMOrphan2733PurgeForbiddenConfig：Purge 复核与 List 同病同修——上游 403 时
// 也必须 500/50015 固定中文，不得回显上游原文。
func TestIAMOrphan2733PurgeForbiddenConfig(t *testing.T) {
	router := newOrphanRouter2733(t)

	var logBuf bytes.Buffer
	oldWriter := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(oldWriter) })

	startOrphanMock2733(t, http.StatusForbidden,
		`{"error":"permission denied","detail":"`+orphanLeakSentinel2733+`"}`, nil)

	code, resp := doPurge2470(t, router, []string{uuid.New().String()})
	require.Equal(t, http.StatusInternalServerError, code, "Purge 复核的持久配置失败同样是 500；resp=%v", resp)
	assert.EqualValues(t, 50015, resp["code"])
	msg, _ := resp["message"].(string)
	assert.Equal(t, iamConfigErrorMessage, msg)
	assert.NotContains(t, msg, orphanLeakSentinel2733, "Purge 响应 message 不得回显上游 body")

	t.Logf("PURGE_403_CONFIG_HTTP=500")
	t.Logf("PURGE_403_CONFIG_CODE=50015")
}

// sentinelInLog 把「日志是否保留上游原文」折成机器可判定 token（0/1）。
func sentinelInLog(logs string) int {
	if strings.Contains(logs, orphanLeakSentinel2733) {
		return 1
	}
	return 0
}
