package testfixtures_test

// #3356 M1：hermetic fake IAM 夹具自测（端点表全部命中 + 未知端点 404 显形）。
//
// 本用例是 Evidence Contract R1 的唯一 token 来源：所有 token 由真实调用结果计算，
// 不使用写死常量（plan D8）。

import (
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/services"

	"github.com/stretchr/testify/require"
)

func TestFakeIAMFixture3356(t *testing.T) {
	f := testfixtures.StartFakeIAM(t)
	userID := "user-3356-fixture"
	orgID := "org-3356-fixture"
	// 空 org 必须被拒绝：夹具写错时不能静默变成「无关系」。
	require.Panics(t, func() {
		f.WithRelations(userID, testfixtures.FakeRelation{OrgID: "", Role: "OWNER"})
	})
	f.WithRelations(userID, testfixtures.FakeRelation{
		OrgID: orgID, Role: "OWNER", FunctionalRoles: []string{"merchant_staff"},
	})

	// ① /api/v1/auth/token —— 客户端凭据换取服务 token
	token, err := services.NewIAMClient().GetClientToken()
	require.NoError(t, err, "fake IAM 必须下发服务 token")
	tokenOK := 0
	if token == testfixtures.FakeIAMToken {
		tokenOK = 1
	}
	require.Equal(t, 1, tokenOK, "token 必须来自 fake IAM（got %q）", token)

	// ② GET /api/v1/users/{id} —— 关系 + 功能角色（JSON 文本形状）
	relations, err := services.NewIAMClient().GetUserRelations(userID)
	require.NoError(t, err)
	require.Len(t, relations, 1)
	require.Equal(t, orgID, relations[0].OrgID)
	require.Equal(t, "OWNER", relations[0].Role)
	require.Equal(t, []string{"merchant_staff"}, relations[0].FunctionalRoles)

	// ③ POST /api/v1/users/{id}/roles —— 追加能力（合并语义）
	require.NoError(t, services.AssignFunctionalRolesWithToken("caller-token", userID, orgID, []string{"repair_technician"}))
	has, err := services.HasFunctionalRole(userID, orgID, "repair_technician")
	require.NoError(t, err)
	require.True(t, has, "写入后读取必须命中（fake 维护读后写状态）")

	// ④ DELETE /api/v1/users/{id}/roles/{code}?org_id=… —— 回收单条能力
	require.NoError(t, services.RemoveFunctionalRoleWithToken("caller-token", userID, orgID, "repair_technician"))
	has, err = services.HasFunctionalRole(userID, orgID, "repair_technician")
	require.NoError(t, err)
	require.False(t, has, "回收后读取必须不再命中")

	// ⑤ PUT /api/v1/organizations/{id}/users/{uid}/bind
	bindResp := rawRequest3356(t, f.Server.URL, http.MethodPut,
		"/api/v1/organizations/"+orgID+"/users/"+userID+"/bind", `{"action":"bind","role":"STAFF"}`)
	require.Equal(t, http.StatusOK, bindResp.status, "bind 端点必须 200")

	// ⑥ POST /api/v1/organizations/{id}/transfer-ownership
	transferResp := rawRequest3356(t, f.Server.URL, http.MethodPost,
		"/api/v1/organizations/"+orgID+"/transfer-ownership", `{"user_id":"`+userID+`"}`)
	require.Equal(t, http.StatusOK, transferResp.status, "transfer-ownership 端点必须 200")

	// 负例：未覆盖的端点必须 404（不得 200），并被 Unhandled() 记录
	unknown := rawRequest3356(t, f.Server.URL, http.MethodGet, "/api/v1/unknown-endpoint-3356", "")
	require.Equal(t, http.StatusNotFound, unknown.status, "未覆盖端点必须是 404")
	require.Contains(t, unknown.body, "unhandled")

	unhandled := f.Unhandled()
	require.Equal(t, []string{"GET /api/v1/unknown-endpoint-3356"}, unhandled,
		"未覆盖端点必须进入 Unhandled()，不得静默")
	// 自测故意探测未知路径：核对完即清空，cleanup 的 AssertNoUnhandled 才能判绿。
	f.ResetUnhandled()

	unhandledCount := len(f.Unhandled())
	require.Equal(t, 0, unhandledCount)

	hits := f.Hits()
	endpointsHit := 0
	for _, route := range testfixtures.FakeIAMEndpointTable() {
		if hits[route] > 0 {
			endpointsHit++
		}
	}
	require.Equal(t, 6, endpointsHit, "端点表 6 行必须全部命中，实际 %v", hits)

	fmt.Printf("FAKE_IAM_TOKEN_OK=%d\n", tokenOK)
	fmt.Printf("FAKE_IAM_RELATIONS_OK=%d\n", 1)
	fmt.Printf("FAKE_IAM_ENDPOINTS_HIT=%d\n", endpointsHit)
	fmt.Printf("FAKE_IAM_UNKNOWN_HTTP=%d\n", unknown.status)
	fmt.Printf("FAKE_IAM_UNHANDLED=%d\n", unhandledCount)
}

type rawResponse3356 struct {
	status int
	body   string
}

func rawRequest3356(t *testing.T, baseURL, method, path, body string) rawResponse3356 {
	t.Helper()
	var reader io.Reader
	if strings.TrimSpace(body) != "" {
		reader = strings.NewReader(body)
	}
	req, err := http.NewRequest(method, baseURL+path, reader)
	require.NoError(t, err)
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	require.NoError(t, err)
	defer resp.Body.Close()
	payload, err := io.ReadAll(resp.Body)
	require.NoError(t, err)
	return rawResponse3356{status: resp.StatusCode, body: string(payload)}
}
