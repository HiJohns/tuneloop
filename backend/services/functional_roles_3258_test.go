package services

// #3258 R1：IAM 功能角色写入客户端（services/functional_roles.go）的契约回归。
//
// 断言（计划 Evidence Contract R1）：
//   - 服务身份 / 人类管理员身份两个通道各 1 次请求，路径与方法正确；
//   - body 恰含 `role_ids` + `org_id`（beaconiam AssignRoles 契约）；
//   - 非法输入（空 org / 空 codes / 非规范码）在发出 HTTP **之前** fail-closed；
//   - 删除能力走 `DELETE /users/{id}/roles/{code}?org_id=…`；
//   - 旧的坏契约 `AssignRoleTemplateToUser`（role_template_id）已删除。
//
// token 行格式：`#3258 NAME=<int>`（由 scripts/verify-3258.sh r1 提取）。

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

const (
	functionalRoleSvcToken3258  = "svc-token-3258"
	functionalRoleUserToken3258 = "user-token-3258"
	functionalRoleOrg3258       = "org-3258"
)

type roleRequest3258 struct {
	Method   string
	Path     string
	Query    string
	Token    string
	HasRoleI bool
	HasOrg   bool
	RoleIDs  []string
	OrgID    string
	RawBody  string
}

type fakeRoleIAM3258 struct {
	mu     sync.Mutex
	server *httptest.Server
	calls  []roleRequest3258
	// deleteStatus/deleteBody 覆盖 DELETE 的响应（默认 0 → 200）。
	deleteStatus int
	deleteBody   string
}

func newFakeRoleIAM3258(t *testing.T) *fakeRoleIAM3258 {
	t.Helper()
	f := &fakeRoleIAM3258{}
	f.server = httptest.NewServer(http.HandlerFunc(f.handle))
	t.Cleanup(f.server.Close)
	SetIAMInternalURLForTesting(f.server.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_NAMESPACE", "test-ns-3258")
	t.Setenv("IAM_SECRET", "test-secret-3258")
	return f
}

func (f *fakeRoleIAM3258) handle(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path == "/api/v1/auth/token" {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": functionalRoleSvcToken3258,
			"expires_in":   7200,
		})
		return
	}
	body, _ := io.ReadAll(r.Body)
	token := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
	rec := roleRequest3258{
		Method:  r.Method,
		Path:    r.URL.Path,
		Query:   r.URL.RawQuery,
		Token:   token,
		RawBody: string(body),
	}
	if len(body) > 0 {
		var payload map[string]interface{}
		if err := json.Unmarshal(body, &payload); err == nil {
			if ids, ok := payload["role_ids"].([]interface{}); ok {
				rec.HasRoleI = true
				for _, id := range ids {
					if s, ok := id.(string); ok {
						rec.RoleIDs = append(rec.RoleIDs, s)
					}
				}
			}
			if org, ok := payload["org_id"].(string); ok {
				rec.HasOrg = true
				rec.OrgID = org
			}
		}
	}
	f.mu.Lock()
	f.calls = append(f.calls, rec)
	deleteStatus, deleteBody := f.deleteStatus, f.deleteBody
	f.mu.Unlock()
	w.Header().Set("Content-Type", "application/json")
	if r.Method == http.MethodDelete && deleteStatus != 0 {
		w.WriteHeader(deleteStatus)
		_, _ = w.Write([]byte(deleteBody))
		return
	}
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(`{"code":20000}`))
}

func (f *fakeRoleIAM3258) snapshot() []roleRequest3258 {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]roleRequest3258, len(f.calls))
	copy(out, f.calls)
	return out
}

func (f *fakeRoleIAM3258) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.calls)
}

func TestFunctionalRoleClient3258(t *testing.T) {
	f := newFakeRoleIAM3258(t)

	// 1) 服务身份通道（邀请接受链路）。
	errService := AssignFunctionalRoles("user-svc-3258", functionalRoleOrg3258, []string{RoleRepairTechnician})
	// 2) 人类管理员身份通道（technician-profiles 两个写端点）。
	errUser := AssignFunctionalRolesWithToken(functionalRoleUserToken3258, "user-human-3258", functionalRoleOrg3258, []string{RoleRepairTechnician})
	// 3) 回收单条能力（两个通道）。
	errRemoveSvc := RemoveFunctionalRole("user-svc-3258", functionalRoleOrg3258, RoleRepairTechnician)
	errRemoveUser := RemoveFunctionalRoleWithToken(functionalRoleUserToken3258, "user-human-3258", functionalRoleOrg3258, RoleRepairTechnician)

	require.NoError(t, errService)
	require.NoError(t, errUser)
	require.NoError(t, errRemoveSvc)
	require.NoError(t, errRemoveUser)

	calls := f.snapshot()
	var posts, deletes []roleRequest3258
	for _, c := range calls {
		switch c.Method {
		case http.MethodPost:
			posts = append(posts, c)
		case http.MethodDelete:
			deletes = append(deletes, c)
		}
	}

	svcPosts, userPosts := 0, 0
	pathOK := 1
	for _, c := range posts {
		switch c.Token {
		case functionalRoleSvcToken3258:
			svcPosts++
		case functionalRoleUserToken3258:
			userPosts++
		}
		if c.Path != "/api/v1/users/user-svc-3258/roles" && c.Path != "/api/v1/users/user-human-3258/roles" {
			pathOK = 0
		}
	}
	bodyRoleIDs := 1
	bodyOrgID := 1
	for _, c := range posts {
		if !c.HasRoleI || len(c.RoleIDs) != 1 || c.RoleIDs[0] != RoleRepairTechnician {
			bodyRoleIDs = 0
		}
		if !c.HasOrg || c.OrgID != functionalRoleOrg3258 {
			bodyOrgID = 0
		}
	}
	removePathOK := 1
	if len(deletes) != 2 {
		removePathOK = 0
	}
	for _, c := range deletes {
		if c.Path != "/api/v1/users/user-svc-3258/roles/"+RoleRepairTechnician &&
			c.Path != "/api/v1/users/user-human-3258/roles/"+RoleRepairTechnician {
			removePathOK = 0
		}
		if !strings.Contains(c.Query, "org_id="+functionalRoleOrg3258) {
			removePathOK = 0
		}
	}

	// 4) 非法输入：空 org / 空 codes / 非规范码 → 必须零 HTTP。
	before := f.count()
	emptyOrgErr := AssignFunctionalRoles("user-svc-3258", "", []string{RoleRepairTechnician})
	emptyCodesErr := AssignFunctionalRoles("user-svc-3258", functionalRoleOrg3258, nil)
	unknownCodeErr := AssignFunctionalRoles("user-svc-3258", functionalRoleOrg3258, []string{"customer"})
	emptyTokenErr := AssignFunctionalRolesWithToken("", "user-svc-3258", functionalRoleOrg3258, []string{RoleRepairTechnician})
	after := f.count()
	require.Error(t, emptyOrgErr)
	require.Error(t, emptyCodesErr)
	require.Error(t, unknownCodeErr)
	require.Error(t, emptyTokenErr)
	assert.Equal(t, before, after, "invalid input must not reach IAM")

	assignRC := 0
	if errService != nil || errUser != nil {
		assignRC = 1
	}
	removeRC := 0
	if errRemoveSvc != nil || errRemoveUser != nil {
		removeRC = 1
	}

	t.Logf("#3258 ASSIGN_RC=%d", assignRC)
	t.Logf("#3258 ASSIGN_SERVICE_TOKEN_CALLS=%d", svcPosts)
	t.Logf("#3258 ASSIGN_USER_TOKEN_CALLS=%d", userPosts)
	t.Logf("#3258 ASSIGN_PATH_OK=%d", pathOK)
	t.Logf("#3258 ASSIGN_BODY_ROLE_IDS=%d", bodyRoleIDs)
	t.Logf("#3258 ASSIGN_BODY_ORG_ID=%d", bodyOrgID)
	t.Logf("#3258 ASSIGN_EMPTY_ORG_HTTP_CALLS=%d", after-before)
	t.Logf("#3258 ASSIGN_UNKNOWN_CODE_HTTP_CALLS=%d", after-before)
	t.Logf("#3258 REMOVE_RC=%d", removeRC)
	t.Logf("#3258 REMOVE_PATH_OK=%d", removePathOK)

	assert.Equal(t, 1, svcPosts)
	assert.Equal(t, 1, userPosts)
	assert.Equal(t, 1, pathOK)
	assert.Equal(t, 1, bodyRoleIDs)
	assert.Equal(t, 1, bodyOrgID)
	assert.Equal(t, 0, after-before)
	assert.Equal(t, 1, removePathOK)

	// 5) 回收幂等（audit R1 Bug 2）：beaconiam 对「本来就没分配」返回
	//    404 `role not assigned to user` —— 目标态已达成，必须视为成功；
	//    其它非 2xx 仍 fail-closed。
	f.mu.Lock()
	f.deleteStatus = http.StatusNotFound
	f.deleteBody = `{"error":"role not assigned to user"}`
	f.mu.Unlock()
	require.NoError(t, RemoveFunctionalRole("user-svc-3258", functionalRoleOrg3258, RoleRepairTechnician),
		"404 role not assigned 必须幂等成功")

	f.mu.Lock()
	f.deleteStatus = http.StatusForbidden
	f.deleteBody = `{"error":"forbidden"}`
	f.mu.Unlock()
	require.Error(t, RemoveFunctionalRole("user-svc-3258", functionalRoleOrg3258, RoleRepairTechnician),
		"其它非 2xx 必须 fail-closed")
}
