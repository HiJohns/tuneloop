package services

// #2733 R1（客户端）：孤儿端点被 /users/:id 抢占（上游 400 invalid user id）时，
// 必须与 404/405 同义归入「端点不支持」→ 走既有 scoped pending 回退并置
// Unsupported=true，不得把「旧 IAM 没有该端点」升级成 502。
//
// 负例：同样 400 但 error 不是该机器码（真业务错误）必须继续返回 error，
// 禁止「任何 4xx 都静默回退」（D3 fail-closed）。
//
// 复用 #2470 的 mock 基座（同包），只替换上游状态码与 body。

import (
	"bytes"
	"errors"
	"log"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// orphanLeakSentinel2733Client 证明上游原文只进日志、不进用户可见文案。
const orphanLeakSentinel2733Client = "UPSTREAM_SECRET_BODY"

func TestListOrphanCandidatesShadowed_2733(t *testing.T) {
	var logBuf bytes.Buffer
	oldWriter := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(oldWriter) })

	rec := &orphanClientRecorder2470{}
	newOrphanClientMock2470(t, rec, http.StatusBadRequest, `{"error":"invalid user id"}`)

	client := NewIAMClient()
	result, err := client.ListOrphanCandidatesWithToken(orphanClientUserToken2470, 60)
	require.NoError(t, err, "400 抢占形态必须走回退，不得返回 error（否则 handler 必 502）")
	require.NotNil(t, result)

	paths, queries := rec.snapshot()
	require.Len(t, paths, 2, "400 invalid user id 后必须回退到旧 pending 列表")
	assert.Equal(t, "/api/v1/users/orphans", paths[0])
	assert.Equal(t, "/api/v1/users", paths[1])
	assert.Equal(t, "pending", queries[1].Get("status"))
	assert.True(t, result.Unsupported, "回退路径必须标记 Unsupported=true（面板据此提示能力缺失）")
	require.Len(t, result.Users, 1)
	assert.Equal(t, orphanClientUserID2470, result.Users[0].ID)
	assert.Contains(t, logBuf.String(), "unsupported", "回退必须日志可见（不静默）")
	assert.Contains(t, logBuf.String(), "status=400", "日志必须记录触发回退的上游状态")

	// 证据合同（R1）机器可判定键
	t.Logf("CLIENT_FALLBACK_UNSUPPORTED=1")
	t.Logf("CLIENT_FALLBACK_PATH_PENDING=1")
	t.Logf("CLIENT_NO_ERROR=1")
}

func TestListOrphanCandidatesShadowed_2733Business400(t *testing.T) {
	rec := &orphanClientRecorder2470{}
	newOrphanClientMock2470(t, rec, http.StatusBadRequest, `{"error":"invalid parameters"}`)

	client := NewIAMClient()
	result, err := client.ListOrphanCandidatesWithToken(orphanClientUserToken2470, 60)
	require.Error(t, err, "非机器码的 400 是真业务错误，必须继续报错")
	require.Nil(t, result)

	paths, _ := rec.snapshot()
	require.Len(t, paths, 1, "真业务错误不得回退（否则真故障被伪装成「IAM 版本旧」）")
	assert.Equal(t, "/api/v1/users/orphans", paths[0])

	t.Logf("CLIENT_OTHER_400_NO_FALLBACK=1")
}

func TestListOrphanCandidatesShadowed_2733EndpointPredicate(t *testing.T) {
	cases := []struct {
		name   string
		status int
		body   string
		want   bool
	}{
		{name: "404", status: http.StatusNotFound, body: `{"error":"not found"}`, want: true},
		{name: "405", status: http.StatusMethodNotAllowed, body: ``, want: true},
		{name: "shadowed_400", status: http.StatusBadRequest, body: `{"error":"invalid user id"}`, want: true},
		{name: "business_400", status: http.StatusBadRequest, body: `{"error":"invalid parameters"}`, want: false},
		{name: "500", status: http.StatusInternalServerError, body: `{"error":"invalid user id"}`, want: false},
	}

	fails := 0
	for _, tc := range cases {
		got := orphanEndpointUnsupported(tc.status, []byte(tc.body))
		gotFlag := 0
		if got {
			gotFlag = 1
		}
		t.Logf("UNSUPPORTED_%s=%d", tc.name, gotFlag)
		if got != tc.want {
			fails++
			t.Errorf("case %s: status=%d body=%q want=%v got=%v", tc.name, tc.status, tc.body, tc.want, got)
		}
	}
	if fails != 0 {
		t.Fatalf("UNSUPPORTED_FAIL=%d", fails)
	}
	t.Logf("UNSUPPORTED_CASES=%d", len(cases))
}

// newOrphanTypedErrorMock2733 构造「孤儿端点按 orphanStatus 响应、旧 pending 列表按
// pendingStatus 响应」的双状态 mock：用于证明两条非 200 出口都带类型上抛。
func newOrphanTypedErrorMock2733(t *testing.T, orphanStatus int, orphanBody string, pendingStatus int, pendingBody string) {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/users/orphans", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(orphanStatus)
		_, _ = w.Write([]byte(orphanBody))
	})
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(pendingStatus)
		_, _ = w.Write([]byte(pendingBody))
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })
}

// TestListOrphanCandidatesShadowed_2733TypedUpstreamError：孤儿端点的非 200（非抢占形态）
// 必须带 *IAMClientHTTPError 上抛，否则 ClassifyIAMFailure 只能按 transient(0) 分类，
// 上游 403（权限/模板缺失）会被 handler 宣传成「请稍后重试」。
func TestListOrphanCandidatesShadowed_2733TypedUpstreamError(t *testing.T) {
	newOrphanTypedErrorMock2733(t, http.StatusForbidden,
		`{"error":"permission denied","detail":"`+orphanLeakSentinel2733Client+`"}`,
		http.StatusOK, `{"users":[],"page_size":100}`)

	client := NewIAMClient()
	result, err := client.ListOrphanCandidatesWithToken(orphanClientUserToken2470, 60)
	require.Error(t, err, "403 不是抢占形态，必须继续报错（D3 fail-closed）")
	require.Nil(t, result)

	kind, upstream := ClassifyIAMFailure(err)
	require.Equal(t, IAMFailureConfig, kind, "403 必须分类为持久配置（不是 transient）")
	require.Equal(t, http.StatusForbidden, upstream, "上游状态必须可被 errors.As 取到")
	var httpErr *IAMClientHTTPError
	require.True(t, errors.As(err, &httpErr), "非 200 必须带类型上抛，否则分类器失效")
	require.Equal(t, "ListOrphanCandidatesWithToken", httpErr.Op)
	assert.Contains(t, err.Error(), orphanLeakSentinel2733Client, "上游原文必须保留在 error（仅用于日志）")

	t.Logf("CLIENT_TYPED_UPSTREAM_STATUS=403")
	t.Logf("CLIENT_TYPED_KIND=config")
}

// TestListOrphanCandidatesShadowed_2733FallbackTypedError：回退链上的
// ListPendingUsersWithToken 同样必须带类型上抛——它才是用户在「旧 IAM」下真正看到的
// 那条失败（`fallback to scoped pending list failed: %w` 必须透传类型）。
func TestListOrphanCandidatesShadowed_2733FallbackTypedError(t *testing.T) {
	newOrphanTypedErrorMock2733(t, http.StatusBadRequest, `{"error":"invalid user id"}`,
		http.StatusForbidden, `{"error":"permission denied","detail":"`+orphanLeakSentinel2733Client+`"}`)

	client := NewIAMClient()
	result, err := client.ListOrphanCandidatesWithToken(orphanClientUserToken2470, 60)
	require.Error(t, err, "回退目标失败时整体必须报错")
	require.Nil(t, result)

	kind, upstream := ClassifyIAMFailure(err)
	require.Equal(t, IAMFailureConfig, kind, "回退失败的 403 也必须分类为持久配置（%w 包装必须透明）")
	require.Equal(t, http.StatusForbidden, upstream)
	var httpErr *IAMClientHTTPError
	require.True(t, errors.As(err, &httpErr), "回退失败必须带类型上抛")
	require.Equal(t, "ListPendingUsersWithToken", httpErr.Op)

	t.Logf("CLIENT_FALLBACK_TYPED_UPSTREAM_STATUS=403")
}
