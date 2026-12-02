package services

// #2733 R1：IAM「路由被路径参数抢占」判据。
//
// 形态：IAM 未部署 GET /api/v1/users/orphans 时，请求被 GET /users/:id 命中，
// `orphans` 不是 UUID → 400 {"error":"invalid user id"}（不是 404）。客户端此前
// 只把 404/405 当「端点不存在」，于是把「旧 IAM 没有该端点」误报成 502。
//
// 本单新增 IAMEndpointShadowed 作为唯一判据（与 IAMEndpointMissing 并列），
// 并 fail-closed：只认 status=400 + 机器码 invalid user id；其余 400（含空体 /
// HTML / null / 其它 error 文案）与 401/403/409/422 一律 false，避免把真实故障
// 静默降级成「IAM 版本旧」。

import (
	"net/http"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestIAMEndpointShadowed_2733(t *testing.T) {
	cases := []struct {
		name   string
		status int
		body   string
		want   bool
	}{
		// 命中：路由被 /users/:id 抢占的机器码形态。
		{name: "400", status: http.StatusBadRequest, body: `{"error":"invalid user id"}`, want: true},
		{name: "400_upper", status: http.StatusBadRequest, body: `{"error":"Invalid User ID"}`, want: true},
		{name: "400_sentence", status: http.StatusBadRequest, body: `{"error":"invalid user id: orphans"}`, want: true},
		// 负例：同样的 400 但 error 文案不是该机器码 → 真业务错误，必须继续报错。
		{name: "other_400", status: http.StatusBadRequest, body: `{"error":"invalid parameters"}`, want: false},
		{name: "empty_object", status: http.StatusBadRequest, body: `{}`, want: false},
		{name: "empty_body", status: http.StatusBadRequest, body: ``, want: false},
		{name: "html", status: http.StatusBadRequest, body: `<html><title>400 Bad Request</title></html>`, want: false},
		{name: "null", status: http.StatusBadRequest, body: `null`, want: false},
		// 负例：机器码出现但状态不是 400 → 不属于「路由抢占」形态。
		{name: "404", status: http.StatusNotFound, body: `{"error":"invalid user id"}`, want: false},
		{name: "405", status: http.StatusMethodNotAllowed, body: `{"error":"invalid user id"}`, want: false},
		{name: "200", status: http.StatusOK, body: `{"error":"invalid user id"}`, want: false},
		{name: "422", status: http.StatusUnprocessableEntity, body: `{"error":"invalid user id"}`, want: false},
	}

	fails := 0
	for _, tc := range cases {
		got := IAMEndpointShadowed(tc.status, []byte(tc.body))
		wantFlag, gotFlag := 0, 0
		if tc.want {
			wantFlag = 1
		}
		if got {
			gotFlag = 1
		}
		t.Logf("SHADOW_%s=%d", strings.ToUpper(tc.name), gotFlag)
		t.Logf("SHADOW_CASE=%s status=%d want=%d got=%d", tc.name, tc.status, wantFlag, gotFlag)
		if got != tc.want {
			fails++
			t.Errorf("case %s: status=%d body=%q want=%d got=%d", tc.name, tc.status, tc.body, wantFlag, gotFlag)
		}
	}
	t.Logf("SHADOW_CASES=%d", len(cases))
	t.Logf("SHADOW_FAIL=%d", fails)

	// D2：既有 404 判据语义不被本单扩宽（既有断言 status_400 → false 必须保持）。
	require.False(t, IAMEndpointMissing(http.StatusBadRequest, []byte(`{"error":"invalid user id"}`)),
		"IAMEndpointMissing 仍只认 404，不得被 #2733 扩宽")
	t.Logf("MISSING_400_STAYS_FALSE=1")

	if fails != 0 {
		t.Fatalf("SHADOW_FAIL=%d（判据与期望不符）", fails)
	}
	t.Logf("R1_2733_OK=1")
}
