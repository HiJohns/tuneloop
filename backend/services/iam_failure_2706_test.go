package services

// #2706：IAM 上游「端点缺失」判据。只读响应信封结构，不匹配任何业务文案。
//
// R1（矩阵）：10 组 (status, body) 覆盖三种传输层形状（Echo JSON / 明文 mux /
// 空 body）、HTML / null，以及两类负例（业务 `{"error":…}`、非 404）。
// 判据的唯一消费者是 `(*IAMTransferOwnershipError).IsEndpointMissing()`（D3：
// 不给 `IAMClientHTTPError` 加未使用方法）。

import (
	"net/http"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestIAMEndpointMissing_2706(t *testing.T) {
	cases := []struct {
		name   string
		status int
		body   string
		want   bool
	}{
		// 传输层形状（上游未部署该路由）：判端点缺失。
		{name: "echo_json", status: http.StatusNotFound, body: `{"message":"Not Found"}`, want: true},
		{name: "mux_text", status: http.StatusNotFound, body: "404 page not found\n", want: true},
		{name: "empty", status: http.StatusNotFound, body: "", want: true},
		{name: "html", status: http.StatusNotFound, body: "<html><title>404 Not Found</title></html>", want: true},
		{name: "null", status: http.StatusNotFound, body: "null", want: true},
		{name: "empty_error", status: http.StatusNotFound, body: `{"error":""}`, want: true},
		// 业务形状（beaconiam 的 404 一律 `{"error":…}`）：不得误判为端点缺失。
		{
			name:   "business_error",
			status: http.StatusNotFound,
			body:   `{"error":"target user is not an active member of this organization"}`,
			want:   false,
		},
		{
			name:   "mixed_error_message",
			status: http.StatusNotFound,
			body:   `{"error":"organization not found","message":"Not Found"}`,
			want:   false,
		},
		// 非 404：判据显式限定 404，避免扩大（405 等见 Out of Scope）。
		{name: "status_400", status: http.StatusBadRequest, body: `{"message":"Not Found"}`, want: false},
		{name: "status_200", status: http.StatusOK, body: `{}`, want: false},
	}

	fails := 0
	for _, tc := range cases {
		got := IAMEndpointMissing(tc.status, []byte(tc.body))
		wantFlag, gotFlag := 0, 0
		if tc.want {
			wantFlag = 1
		}
		if got {
			gotFlag = 1
		}
		t.Logf("MISSING_CASE=%s want=%d got=%d", tc.name, wantFlag, gotFlag)
		t.Logf("MISSING_%s=%d", tc.name, gotFlag)
		if got != tc.want {
			fails++
			t.Errorf("case %s: status=%d body=%q want=%d got=%d", tc.name, tc.status, tc.body, wantFlag, gotFlag)
		}
	}

	t.Logf("MISSING_CASES=%d", len(cases))
	t.Logf("MISSING_FAIL=%d", fails)

	// 类型化错误必须委托同一判据（D3：唯一实现在 services 层）。
	transportErr := &IAMTransferOwnershipError{StatusCode: http.StatusNotFound, Message: "Not Found", Body: []byte(`{"message":"Not Found"}`)}
	require.True(t, transportErr.IsEndpointMissing(), "传输层 404 必须判端点缺失")
	businessErr := &IAMTransferOwnershipError{
		StatusCode: http.StatusNotFound,
		Message:    "target user is not an active member of this organization",
		Body:       []byte(`{"error":"target user is not an active member of this organization"}`),
	}
	require.False(t, businessErr.IsEndpointMissing(), "业务 404 不得判端点缺失")
	require.False(t, (*IAMTransferOwnershipError)(nil).IsEndpointMissing(), "nil 安全")

	if fails != 0 {
		t.Fatalf("MISSING_FAIL=%d（判据与期望不符）", fails)
	}
	t.Logf("R1_OK=1")
}
