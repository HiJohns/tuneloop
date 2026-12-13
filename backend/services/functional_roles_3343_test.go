package services

// #3343：逐码回收客户端 `removeFunctionalRole` 的 404 幂等谓词回归。
//
// beaconiam `RemoveRole` 有两种 404，都表示「该 org 上不存在这个能力」：
//   - `role not assigned to user`      —— 关系在、能力本来就没分配；
//   - `user not found in organization` —— 该 org 无 active 关系（已解绑/已停用）。
// 两者按成功处理；其它 404 与 403 必须仍返回 error（放宽不得过头）。
//
// 复用 #3258 的 fake IAM（`fakeRoleIAM3258` 的 `deleteStatus` / `deleteBody` 可注入任意
// DELETE 响应），不复制实现。
//
// token 行格式：`#3343 NAME=<int>`（由 scripts/verify-3343.sh r3 提取）；取值全部来自
// 用例实际观测（err 是否为 nil），不手写。

import (
	"net/http"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestFunctionalRoleRemoveIdempotent3343(t *testing.T) {
	const (
		userID = "user-3343"
		orgID  = "org-3343"
	)

	cases := []struct {
		name      string
		status    int
		body      string
		expectErr bool
	}{
		{
			name: "relation_missing", status: http.StatusNotFound,
			body:      `{"code":40404,"message":"user not found in organization"}`,
			expectErr: false,
		},
		{
			// 回归 #3258 既有语义，确保本单没有把老分支改坏。
			name: "role_not_assigned", status: http.StatusNotFound,
			body:      `{"code":40404,"message":"role not assigned to user"}`,
			expectErr: false,
		},
		{
			// 负例：其它 404（端点写错 / 网关 404 页）不得被当成功。
			name: "unknown_404", status: http.StatusNotFound,
			body:      `{"error":"not found"}`,
			expectErr: true,
		},
		{
			name: "forbidden", status: http.StatusForbidden,
			body:      `{"code":40300,"message":"forbidden"}`,
			expectErr: true,
		},
	}

	// 观测值：1 = 该变体达到期望（幂等成功 / 按错误处理），0 = 未达到。
	observed := make(map[string]int, len(cases))
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			f := newFakeRoleIAM3258(t)
			// 只影响 DELETE；GET（HasFunctionalRole）走默认 200。
			f.deleteStatus = tc.status
			f.deleteBody = tc.body

			err := RemoveFunctionalRole(userID, orgID, RoleRepairTechnician)
			if tc.expectErr {
				require.Error(t, err, "%s: %d %s 必须返回错误（fail-closed）", tc.name, tc.status, tc.body)
				observed[tc.name] = 1
				return
			}
			require.NoError(t, err, "%s: %d %s 必须视为回收完成", tc.name, tc.status, tc.body)

			// 通道与路径不变：DELETE /api/v1/users/{id}/roles/{code}?org_id=…
			calls := f.snapshot()
			require.NotEmpty(t, calls)
			last := calls[len(calls)-1]
			assert.Equal(t, http.MethodDelete, last.Method)
			assert.Equal(t, "/api/v1/users/"+userID+"/roles/"+RoleRepairTechnician, last.Path)
			assert.Contains(t, last.Query, "org_id="+orgID)
			observed[tc.name] = 1
		})
	}

	relationMissingOK := observed["relation_missing"]
	roleNotAssignedOK := observed["role_not_assigned"]
	unknown404Err := observed["unknown_404"]
	forbiddenErr := observed["forbidden"]

	t.Logf("#3343 SVC_RELATION_MISSING_OK=%d", relationMissingOK)
	t.Logf("#3343 SVC_ROLE_NOT_ASSIGNED_OK=%d", roleNotAssignedOK)
	t.Logf("#3343 SVC_UNKNOWN_404_ERR=%d", unknown404Err)
	t.Logf("#3343 SVC_FORBIDDEN_ERR=%d", forbiddenErr)

	assert.Equal(t, 1, relationMissingOK, "404 关系缺失必须幂等成功")
	assert.Equal(t, 1, roleNotAssignedOK, "404 能力未分配必须幂等成功（#3258 回归）")
	assert.Equal(t, 1, unknown404Err, "其它 404 必须返回错误（放宽不得过头）")
	assert.Equal(t, 1, forbiddenErr, "403 必须返回错误（fail-closed）")
}
