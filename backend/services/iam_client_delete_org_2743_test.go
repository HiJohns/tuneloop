package services

// #2743 R1：删除组织（停用）的路径契约与可判别错误。
//
// 缺陷版实测（预生产 1.0.108）：tuneloop 调
//   `DELETE /api/v1/namespaces/{ns}/organizations/{org}`
// 而 beaconiam 只注册 `DELETE /api/v1/organizations/{id}` → 恒 404，且调用方只打日志。
// 本用例逐字断言请求路径，并把响应形状映射成可判别错误：
//
//  200/204             → nil
//  403                 → ErrIAMForbidden（供 handler 升级服务凭据）
//  404 `{"error":…}`   → ErrIAMOrgNotFound（业务 404 = 组织已不存在，幂等）
//  404 `{"message":…}` → *IAMClientHTTPError 且 IsEndpointMissing()=true（上游未部署该路由）
//  500                 → *IAMClientHTTPError（ClassifyIAMFailure → transient/502）
//
// 机器判定 token：PATH_SERVICE_OK / PATH_USER_OK / NAMESPACED_DELETE_PATH /
// FORBIDDEN_SENTINEL / BIZ404_SENTINEL / SVC404_ENDPOINT_MISSING / SVC500_TYPED /
// R1_CASES / R1_FAIL / R1_OK。

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/stretchr/testify/require"
)

const (
	deleteOrg2743ID       = "0f6f0d0e-0000-4000-8000-000000002743"
	deleteOrg2743UserTok  = "user-token-2743"
	deleteOrg2743SvcTok   = "svc-token-2743"
	deleteOrg2743WantPath = "/api/v1/organizations/" + deleteOrg2743ID
)

// deleteOrgFake2743 is a fake IAM that records every request it sees and answers
// DELETE /api/v1/organizations/:id with the configured status/body.
type deleteOrgFake2743 struct {
	mu       sync.Mutex
	status   int
	body     string
	paths    []string
	auths    []string
	methods  []string
	recorder int
}

func newDeleteOrgFake2743(t *testing.T, status int, body string) *deleteOrgFake2743 {
	t.Helper()
	f := &deleteOrgFake2743{status: status, body: body}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/v1/auth/token" {
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": deleteOrg2743SvcTok, "expires_in": 3600, "token_type": "Bearer",
			})
			return
		}
		f.mu.Lock()
		f.paths = append(f.paths, r.URL.Path)
		f.auths = append(f.auths, r.Header.Get("Authorization"))
		f.methods = append(f.methods, r.Method)
		f.recorder++
		status, body := f.status, f.body
		f.mu.Unlock()

		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		if body != "" {
			_, _ = w.Write([]byte(body))
		}
	}))
	t.Cleanup(srv.Close)
	SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })
	return f
}

func (f *deleteOrgFake2743) snapshot() ([]string, []string, []string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	paths := append([]string(nil), f.paths...)
	auths := append([]string(nil), f.auths...)
	methods := append([]string(nil), f.methods...)
	return paths, auths, methods
}

// namespacedDeletePath2743 counts recorded DELETEs whose path still uses the
// (non-existent upstream) namespaced route.
func namespacedDeletePath2743(paths []string) int {
	n := 0
	for _, p := range paths {
		if strings.Contains(p, "/namespaces/") {
			n++
		}
	}
	return n
}

func TestDeleteOrganizationContract_2743(t *testing.T) {
	type tc struct {
		name          string
		status        int
		body          string
		useUserToken  bool
		wantForbidden bool
		wantOrgGone   bool
		wantTyped     bool
		wantEndpoint  bool
		wantStatus    int
	}

	cases := []tc{
		{
			// 0：两路（服务凭据 + 用户令牌）都必须命中新路径。
			name:   "200_service_then_user_token_path",
			status: http.StatusOK,
			body:   `{"id":"` + deleteOrg2743ID + `","is_active":false}`,
		},
		{
			name:          "403_forbidden_sentinel",
			status:        http.StatusForbidden,
			body:          `{"error":"permission denied"}`,
			useUserToken:  true,
			wantForbidden: true,
		},
		{
			name:         "404_business_org_not_found",
			status:       http.StatusNotFound,
			body:         `{"error":"organization not found"}`,
			useUserToken: true,
			wantOrgGone:  true,
		},
		{
			name:         "404_transport_endpoint_missing",
			status:       http.StatusNotFound,
			body:         `{"message":"Not Found"}`,
			wantTyped:    true,
			wantEndpoint: true,
			wantStatus:   http.StatusNotFound,
		},
		{
			name:       "500_typed_transient",
			status:     http.StatusInternalServerError,
			body:       `{"error":"boom"}`,
			wantTyped:  true,
			wantStatus: http.StatusInternalServerError,
		},
	}

	fails := 0
	pathServiceOK, pathUserOK := 0, 0
	namespacedTotal := 0
	observed := make(map[string][4]int, len(cases))

	for _, caseTC := range cases {
		t.Run(caseTC.name, func(t *testing.T) {
			fake := newDeleteOrgFake2743(t, caseTC.status, caseTC.body)
			client := NewIAMClientWithCredentials("tuneloop", "secret")

			var err error
			if caseTC.useUserToken {
				err = client.DeleteOrganizationWithToken(deleteOrg2743UserTok, deleteOrg2743ID)
			} else {
				err = client.DeleteOrganization(deleteOrg2743ID)
			}

			paths, auths, methods := fake.snapshot()
			namespaced := namespacedDeletePath2743(paths)
			namespacedTotal += namespaced

			for _, p := range paths {
				require.Equal(t, deleteOrg2743WantPath, p,
					"请求路径必须逐字为 %s（上游唯一注册的删除路由）", deleteOrg2743WantPath)
			}
			for _, m := range methods {
				require.Equal(t, http.MethodDelete, m, "必须用 DELETE")
			}

			switch caseTC.name {
			case "200_service_then_user_token_path":
				// 同一 fake 上再跑一次用户令牌路径，逐字断言两路一致。
				require.NoError(t, err, "服务凭据 200 必须返回 nil")
				require.Equal(t, 1, len(paths), "服务凭据只发一次 DELETE（不再先查 namespace）")
				require.Equal(t, "Bearer "+deleteOrg2743SvcTok, auths[0], "无令牌时必须用服务凭据")

				userFake := newDeleteOrgFake2743(t, http.StatusOK, caseTC.body)
				userClient := NewIAMClientWithCredentials("tuneloop", "secret")
				require.NoError(t, userClient.DeleteOrganizationWithToken(deleteOrg2743UserTok, deleteOrg2743ID))
				userPaths, userAuths, userMethods := userFake.snapshot()
				require.Equal(t, []string{deleteOrg2743WantPath}, userPaths, "用户令牌路径必须逐字一致")
				require.Equal(t, []string{http.MethodDelete}, userMethods)
				require.Equal(t, "Bearer "+deleteOrg2743UserTok, userAuths[0], "有令牌时必须透传用户令牌")
				namespacedTotal += namespacedDeletePath2743(userPaths)

				pathServiceOK = 1
				pathUserOK = 1
				observed[caseTC.name] = [4]int{1, 1, 0, 0}
				return
			}

			require.Error(t, err, "%s 必须显式失败（不得返回 nil 伪成功）", caseTC.name)

			var httpErr *IAMClientHTTPError
			typed := errors.As(err, &httpErr)
			endpoint := typed && httpErr.IsEndpointMissing()
			forbidden := errors.Is(err, ErrIAMForbidden)
			orgGone := errors.Is(err, ErrIAMOrgNotFound)

			flags := [4]int{boolInt2743(typed), boolInt2743(endpoint), boolInt2743(forbidden), boolInt2743(orgGone)}
			observed[caseTC.name] = flags
			t.Logf("R1_CASE=%s typed=%d endpoint_missing=%d forbidden=%d org_not_found=%d",
				caseTC.name, flags[0], flags[1], flags[2], flags[3])

			if typed != caseTC.wantTyped || endpoint != caseTC.wantEndpoint ||
				forbidden != caseTC.wantForbidden || orgGone != caseTC.wantOrgGone {
				fails++
				t.Errorf("%s: typed=%d endpoint=%d forbidden=%d org_not_found=%d (want %d/%d/%d/%d) err=%v",
					caseTC.name, flags[0], flags[1], flags[2], flags[3],
					boolInt2743(caseTC.wantTyped), boolInt2743(caseTC.wantEndpoint),
					boolInt2743(caseTC.wantForbidden), boolInt2743(caseTC.wantOrgGone), err)
			}
			if typed {
				require.Equal(t, caseTC.wantStatus, httpErr.Status, "类型化错误必须携带上游状态")
				require.Equal(t, "DeleteOrganization", httpErr.Op, "Op 用于日志/排查")
			}
		})
	}

	forbiddenCase := observed["403_forbidden_sentinel"]
	biz404Case := observed["404_business_org_not_found"]
	transport404Case := observed["404_transport_endpoint_missing"]
	transientCase := observed["500_typed_transient"]

	t.Logf("PATH_SERVICE_OK=%d", pathServiceOK)
	t.Logf("PATH_USER_OK=%d", pathUserOK)
	t.Logf("NAMESPACED_DELETE_PATH=%d", namespacedTotal)
	t.Logf("FORBIDDEN_SENTINEL=%d", forbiddenCase[2])
	t.Logf("BIZ404_SENTINEL=%d", biz404Case[3])
	t.Logf("SVC404_ENDPOINT_MISSING=%d", transport404Case[1])
	t.Logf("SVC500_TYPED=%d", transientCase[0])
	t.Logf("R1_CASES=%d", len(cases))
	t.Logf("R1_FAIL=%d", fails)

	require.Equal(t, 1, pathServiceOK, "PATH_SERVICE_OK：服务凭据路径契约")
	require.Equal(t, 1, pathUserOK, "PATH_USER_OK：用户令牌路径契约")
	require.Equal(t, 0, namespacedTotal, "NAMESPACED_DELETE_PATH：不得再出现 namespaces/ 删除路径")
	require.Equal(t, 1, forbiddenCase[2], "FORBIDDEN_SENTINEL：403 必须映射 ErrIAMForbidden")
	require.Equal(t, 1, biz404Case[3], "BIZ404_SENTINEL：业务 404 必须映射 ErrIAMOrgNotFound")
	require.Equal(t, 1, transport404Case[1], "SVC404_ENDPOINT_MISSING：传输层 404 必须可判别")
	require.Equal(t, 1, transientCase[0], "SVC500_TYPED：500 必须类型化")
	require.Zero(t, fails, "R1_FAIL 必须为 0")
	t.Logf("R1_OK=1")
}

// 空 orgID 必须在拼路径之前被拒绝（不产生任何 IAM 请求）。
func TestDeleteOrganizationEmptyID_2743(t *testing.T) {
	fake := newDeleteOrgFake2743(t, http.StatusOK, "")
	client := NewIAMClientWithCredentials("tuneloop", "secret")

	err := client.DeleteOrganization("   ")
	require.Error(t, err, "空 orgID 必须显式失败")
	require.True(t, errors.Is(err, ErrIAMInvalidRequest), "空 orgID 必须是 ErrIAMInvalidRequest: %v", err)

	paths, _, _ := fake.snapshot()
	require.Empty(t, paths, "空 orgID 不得发出任何 IAM 请求")
}

func boolInt2743(b bool) int {
	if b {
		return 1
	}
	return 0
}
