package services

// #2839 R1：PurgeUserWithToken 非 200 必须返回**类型化**上游错误，
// 使台账 purge 能区分「业务 404（账号已不存在）」与「transport 404（路由缺失）」。
//
// 机器可判定 token（scripts/verify-2839.sh r1）：
//
//	CLIENT_STATUS=404
//	CLIENT_OP=PurgeUserWithToken
//	CLIENT_ENDPOINT_MISSING=0
//	CLIENT_PLAIN_404_ENDPOINT_MISSING=1

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestPurgeUserWithToken2839(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.HasSuffix(r.URL.Path, "/biz/purge"):
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusNotFound)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": "user not found"})
		case strings.HasSuffix(r.URL.Path, "/plain/purge"):
			// transport 404：空体 / 纯文本（路由缺失），不是业务错误体。
			w.WriteHeader(http.StatusNotFound)
			_, _ = w.Write([]byte("404 page not found"))
		case strings.HasSuffix(r.URL.Path, "/ok/purge"):
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(map[string]string{"status": "purged"})
		default:
			w.WriteHeader(http.StatusNotFound)
			_, _ = w.Write([]byte("404 page not found"))
		}
	}))
	defer srv.Close()
	SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })

	c := NewIAMClientWithCredentials("ns-2839", "secret-2839")

	// 200：无错误
	require.NoError(t, c.PurgeUserWithToken("token-2839", "ok"))

	// 业务 404 → 类型化错误 + Status=404 + 非 transport 404
	err := c.PurgeUserWithToken("token-2839", "biz")
	require.Error(t, err)
	var httpErr *IAMClientHTTPError
	require.True(t, errors.As(err, &httpErr), "must be typed IAMClientHTTPError, got %T: %v", err, err)
	require.Equal(t, http.StatusNotFound, httpErr.Status)
	require.Equal(t, "PurgeUserWithToken", httpErr.Op)
	require.False(t, IAMEndpointMissing(httpErr.Status, []byte(httpErr.Body)), "business 404 must not be endpoint-missing")
	require.Contains(t, err.Error(), fmt.Sprintf("PurgeUserWithToken returned status %d:", httpErr.Status), "error text must stay stable")

	// 纯文本 404 → 类型化错误 + 被判 transport 404（不收敛）
	err = c.PurgeUserWithToken("token-2839", "plain")
	require.Error(t, err)
	var plainErr *IAMClientHTTPError
	require.True(t, errors.As(err, &plainErr))
	require.Equal(t, http.StatusNotFound, plainErr.Status)
	require.True(t, IAMEndpointMissing(plainErr.Status, []byte(plainErr.Body)), "plain-text 404 must be endpoint-missing")

	fmt.Printf("CLIENT_STATUS=%d\n", httpErr.Status)
	fmt.Printf("CLIENT_OP=%s\n", httpErr.Op)
	fmt.Printf("CLIENT_ENDPOINT_MISSING=%d\n", boolToInt2839(IAMEndpointMissing(httpErr.Status, []byte(httpErr.Body))))
	fmt.Printf("CLIENT_PLAIN_404_ENDPOINT_MISSING=%d\n", boolToInt2839(IAMEndpointMissing(plainErr.Status, []byte(plainErr.Body))))
}

func boolToInt2839(b bool) int {
	if b {
		return 1
	}
	return 0
}
