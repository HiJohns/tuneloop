package services

// #2707：UpdateOrganizationName 的 404 必须可判别 ——
// 传输层 404（上游版本未部署该路由）→ 带 body 的 *IAMClientHTTPError（handler 分流 500/50015）；
// 业务 404（`{"error":…}` 信封，组织不存在）→ 既有哨兵 ErrIAMOrgNotFound（errors.Is 语义不变）。
//
// R1（矩阵）：两轮 404 形状逐条断言，并证明端点缺失不会触发 ErrIAMOrgNotFound。

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/require"
)

const updateOrgNotFound2707ID = "76d46658-0000-0000-0000-000000000007"

// newUpdateOrgFake2707 starts a fake IAM that answers PUT /organizations/:id with
// the given 404 body, and 200 for the client-credentials token exchange.
func newUpdateOrgFake2707(t *testing.T, body string) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/v1/auth/token" {
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "svc-token-2707", "expires_in": 3600, "token_type": "Bearer",
			})
			return
		}
		w.WriteHeader(http.StatusNotFound)
		_, _ = w.Write([]byte(body))
	}))
	t.Cleanup(srv.Close)
	SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })
}

func TestUpdateOrgEndpointMissing_2707(t *testing.T) {
	type expected struct {
		name            string
		body            string
		wantTyped       bool
		wantEndpoint    bool
		wantOrgNotFound bool
	}

	cases := []expected{
		{
			name:         "transport_echo_json",
			body:         `{"message":"Not Found"}`,
			wantTyped:    true,
			wantEndpoint: true,
		},
		{
			name:            "business_error",
			body:            `{"error":"organization not found"}`,
			wantOrgNotFound: true,
		},
	}

	fails := 0
	observed := make(map[string][3]int, len(cases))
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			newUpdateOrgFake2707(t, tc.body)

			client := NewIAMClientWithCredentials("tuneloop", "secret")
			_, err := client.UpdateOrganizationName(updateOrgNotFound2707ID, "海淀店")
			require.Error(t, err, "404 必须显式失败（不得返回 nil 或伪成功）")

			var httpErr *IAMClientHTTPError
			typed := errors.As(err, &httpErr)
			endpoint := typed && httpErr.IsEndpointMissing()
			orgNotFound := errors.Is(err, ErrIAMOrgNotFound)

			typedFlag, endpointFlag, notFoundFlag := 0, 0, 0
			if typed {
				typedFlag = 1
			}
			if endpoint {
				endpointFlag = 1
			}
			if orgNotFound {
				notFoundFlag = 1
			}
			observed[tc.name] = [3]int{typedFlag, endpointFlag, notFoundFlag}
			t.Logf("UPD404_CASE=%s typed=%d endpoint_missing=%d org_not_found=%d",
				tc.name, typedFlag, endpointFlag, notFoundFlag)

			if typed != tc.wantTyped || endpoint != tc.wantEndpoint || orgNotFound != tc.wantOrgNotFound {
				fails++
				t.Errorf("%s: typed=%d endpoint=%d org_not_found=%d want typed=%d endpoint=%d org_not_found=%d err=%v",
					tc.name, typedFlag, endpointFlag, notFoundFlag,
					boolInt2707(tc.wantTyped), boolInt2707(tc.wantEndpoint), boolInt2707(tc.wantOrgNotFound), err)
			}
			if typed {
				require.Equal(t, http.StatusNotFound, httpErr.Status, "类型化错误必须携带上游 404 状态")
				require.Equal(t, "UpdateOrganizationName", httpErr.Op, "Op 用于日志/排查")
				require.Equal(t, tc.body, httpErr.Body, "必须保留原始 body（判据输入）")
			}
		})
	}

	// 逐 case 汇总 token（R1 的机器判定口径，取值来自实测而非期望）。
	transport := observed["transport_echo_json"]
	business := observed["business_error"]
	t.Logf("UPD404_TYPED=%d", transport[0])
	t.Logf("UPD404_ENDPOINT_MISSING=%d", transport[1])
	t.Logf("UPD404_ORG_NOT_FOUND=%d", transport[2])
	t.Logf("BIZ404_ORG_NOT_FOUND=%d", business[2])
	t.Logf("BIZ404_TYPED=%d", business[0])
	t.Logf("UPD404_CASES=%d", len(cases))
	t.Logf("UPD404_FAIL=%d", fails)

	if fails != 0 {
		t.Fatalf("UPD404_FAIL=%d（404 二分与期望不符）", fails)
	}
	t.Logf("R1_OK=1")
}

func boolInt2707(v bool) int {
	if v {
		return 1
	}
	return 0
}
