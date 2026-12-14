package services

// #3258 D-1：IAM 功能角色（functional role）写入的唯一实现点。
//
// 身份三层（docs/spec/permissions.md）：
//   - 登录身份 = IAM 关系角色（OWNER / ADMIN / STAFF / member）；
//   - 能力     = IAM 功能角色（merchant_staff / repair_technician / …）；
//   - 业务开关 = 本地 technician_profiles.status。
//
// 技师 = 商户根组织 STAFF + 功能角色 repair_technician（**不需要** merchant_staff）；
// 员工 = merchant_staff；两者可并存（beaconiam AssignRoles 是**合并**语义）。
//
// 契约（beaconiam internal/handler/permission_handler.go AssignRoles / RemoveRole）：
//
//	POST   /api/v1/users/{id}/roles            body {"role_ids":[…],"org_id":"…"}
//	DELETE /api/v1/users/{id}/roles/{code}?org_id=…
//
// handler 不得自拼 payload：所有写入口复用本文件的函数。
//
// fail-closed：orgID 为空、codes 为空、任一 code 不是规范功能角色码
// （KnownRoleCode）→ 返回错误且**零 HTTP**（不发请求）。
//
// 幂等：回收时 beaconiam 的 404 `role not assigned`（能力未分配）与
// `user not found in organization`（该 org 无 active 关系：已解绑/已停用）都视为成功
// （目标态已达成，见 isIdempotentRemoveMiss）；其它 404 与非 2xx 仍 fail-closed。
// 读取侧 `HasFunctionalRole` 提供「本次写入是否新增能力」的判定（失败补偿边界）。

import (
	"fmt"
	"net/http"
	"net/url"
	"strings"
)

// functionalRoleUserPath 是功能角色写入的 IAM 端点（不含 baseURL）。
func functionalRoleUserPath(userID string) string {
	return fmt.Sprintf("/api/v1/users/%s/roles", url.PathEscape(strings.TrimSpace(userID)))
}

// functionalRoleCodePath 是单条能力回收的 IAM 端点（org 走 query）。
func functionalRoleCodePath(userID, orgID, code string) string {
	return fmt.Sprintf("%s/%s?org_id=%s",
		functionalRoleUserPath(userID),
		url.PathEscape(strings.TrimSpace(code)),
		url.QueryEscape(strings.TrimSpace(orgID)),
	)
}

// validateFunctionalRoleWrite 在发出任何 HTTP 之前做输入校验（fail-closed）。
func validateFunctionalRoleWrite(userID, orgID string, codes []string) error {
	if strings.TrimSpace(userID) == "" {
		return fmt.Errorf("functional role write: user id is required")
	}
	if strings.TrimSpace(orgID) == "" {
		return fmt.Errorf("functional role write: org id is required")
	}
	if len(codes) == 0 {
		return fmt.Errorf("functional role write: at least one role code is required")
	}
	for _, raw := range codes {
		code := strings.TrimSpace(raw)
		if code == "" {
			return fmt.Errorf("functional role write: empty role code")
		}
		if !KnownRoleCode(code) {
			return fmt.Errorf("functional role write: %q is not a known functional role code", raw)
		}
	}
	return nil
}

// validateFunctionalRoleRemove 校验单条能力回收的输入。
func validateFunctionalRoleRemove(userID, orgID, code string) error {
	if strings.TrimSpace(code) == "" {
		return fmt.Errorf("functional role remove: role code is required")
	}
	return validateFunctionalRoleWrite(userID, orgID, []string{code})
}

// AssignFunctionalRoles 以**服务身份**（client_credentials）给用户追加功能角色。
//
// 用于没有管理员上下文的路径（邀请接受链路，受邀人本人 token 无 AssignRoles 权限）。
// beaconiam 的 AssignRoles 是合并语义：已存在的能力不会被覆盖。
func AssignFunctionalRoles(userID, orgID string, codes []string) error {
	if err := validateFunctionalRoleWrite(userID, orgID, codes); err != nil {
		return err
	}
	return NewIAMClient().assignFunctionalRoles("", userID, orgID, codes)
}

// AssignFunctionalRolesWithToken 以**调用者（人类管理员）token** 追加功能角色。
func AssignFunctionalRolesWithToken(token, userID, orgID string, codes []string) error {
	if err := validateFunctionalRoleWrite(userID, orgID, codes); err != nil {
		return err
	}
	if strings.TrimSpace(token) == "" {
		return fmt.Errorf("functional role write: caller token is required")
	}
	return NewIAMClient().assignFunctionalRoles(token, userID, orgID, codes)
}

// RemoveFunctionalRole 以**服务身份**回收单个功能角色（保留其它能力）。
func RemoveFunctionalRole(userID, orgID, code string) error {
	if err := validateFunctionalRoleRemove(userID, orgID, code); err != nil {
		return err
	}
	return NewIAMClient().removeFunctionalRole("", userID, orgID, code)
}

// RemoveFunctionalRoleWithToken 以**调用者（人类管理员）token** 回收单个功能角色。
func RemoveFunctionalRoleWithToken(token, userID, orgID, code string) error {
	if err := validateFunctionalRoleRemove(userID, orgID, code); err != nil {
		return err
	}
	if strings.TrimSpace(token) == "" {
		return fmt.Errorf("functional role remove: caller token is required")
	}
	return NewIAMClient().removeFunctionalRole(token, userID, orgID, code)
}

// FunctionalRolesOf 返回用户在 orgID 关系上的**功能角色集合**（服务身份只读）。
//
// 用途：写入/补偿的边界判定（#3258 audit R1 L1 / Bug 1）。调用方必须先知道
// 「目标能力此前是否已存在」，否则失败补偿会误删跨路径预置的能力。
// 关系不存在（用户不在该 org）→ 返回空集合，不是错误。
func FunctionalRolesOf(userID, orgID string) ([]string, error) {
	userID = strings.TrimSpace(userID)
	orgID = strings.TrimSpace(orgID)
	if userID == "" || orgID == "" {
		return nil, fmt.Errorf("functional role read: user id and org id are required")
	}
	relations, err := NewIAMClient().GetUserRelations(userID)
	if err != nil {
		return nil, fmt.Errorf("functional role read: %w", err)
	}
	for _, rel := range relations {
		if strings.TrimSpace(rel.OrgID) == orgID {
			return rel.FunctionalRoles, nil
		}
	}
	return nil, nil
}

// HasFunctionalRole 报告用户在 orgID 关系上是否已具备 code。
//
// 读失败返回 error（调用方 fail-closed：无法判定补偿边界时不得开始写入，
// 否则可能删掉用户本来就有的能力）。不存在的组织/关系视为「未具备」。
func HasFunctionalRole(userID, orgID, code string) (bool, error) {
	roles, err := FunctionalRolesOf(userID, orgID)
	if err != nil {
		return false, err
	}
	code = strings.TrimSpace(code)
	for _, r := range roles {
		if strings.EqualFold(strings.TrimSpace(r), code) {
			return true, nil
		}
	}
	return false, nil
}

// assignFunctionalRoles 是 POST /users/{id}/roles 的唯一请求构造点。
// token 为空 → 服务身份通道；否则用调用者身份通道。
func (c *IAMClient) assignFunctionalRoles(token, userID, orgID string, codes []string) error {
	path := functionalRoleUserPath(userID)
	req := map[string]interface{}{
		"role_ids": normalizeFunctionalRoleCodes(codes),
		"org_id":   strings.TrimSpace(orgID),
	}
	var (
		respBody   []byte
		statusCode int
		err        error
	)
	if token == "" {
		respBody, statusCode, err = c.doRequest(http.MethodPost, path, req)
	} else {
		respBody, statusCode, err = c.doRequestWithToken(http.MethodPost, path, token, req)
	}
	if err != nil {
		return fmt.Errorf("AssignFunctionalRoles request failed: %w", err)
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return fmt.Errorf("AssignFunctionalRoles returned status %d: %s", statusCode, string(respBody))
	}
	return nil
}

// isIdempotentRemoveMiss 判定逐码回收的 404 是否属于「目标态已达成」（#3343）。
//
// beaconiam `RemoveRole` 有两种 404，成因不同、语义相同——都表示「该 org 上不存在
// 这个能力」：
//   - `role not assigned to user`      —— 关系在、该能力本来就没分配；
//   - `user not found in organization` —— 该 org 无 active 关系（已解绑 / 已停用），
//     关系级 fn 自然也不存在。
//
// 回收语义是「确保能力不存在」，因此两者都按成功处理。其它 404（未知端点、网关
// 404 页）**不豁免**，仍走 fail-closed（把任意 404 当成功会掩盖端点写错/上游异常）。
func isIdempotentRemoveMiss(respBody []byte) bool {
	body := strings.ToLower(string(respBody))
	return strings.Contains(body, "role not assigned") ||
		strings.Contains(body, "user not found in organization")
}

// removeFunctionalRole 是 DELETE /users/{id}/roles/{code}?org_id=… 的唯一构造点。
// 幂等：beaconiam 对「本来就没有该能力」或「该 org 无 active 关系」返回 404，
// 与「已删除」等价，按成功处理（见 isIdempotentRemoveMiss 与 functions 头注释）。
func (c *IAMClient) removeFunctionalRole(token, userID, orgID, code string) error {
	path := functionalRoleCodePath(userID, orgID, code)
	var (
		respBody   []byte
		statusCode int
		err        error
	)
	if token == "" {
		respBody, statusCode, err = c.doRequest(http.MethodDelete, path, nil)
	} else {
		respBody, statusCode, err = c.doRequestWithToken(http.MethodDelete, path, token, nil)
	}
	if err != nil {
		return fmt.Errorf("RemoveFunctionalRole request failed: %w", err)
	}
	// beaconiam RemoveRole 在「该能力本来就没分配」（`role not assigned to user`）与
	// 「该 org 无 active 关系（已解绑/已停用）」（`user not found in organization`）时
	// 返回 404（permission_handler.go RemoveRole 的两条分支）。回收的语义是「确保能力
	// 不存在」，两种成因都意味目标态已达成，因此视为**成功**——否则停用操作不可幂等
	// （重复停用恒 500），存量纠偏 runbook 里「fn 已缺失 / IAM 关系已停用」的账号也
	// 永远停不掉（#3258 audit R1 Bug 2 / #3343）。
	// 其它 404 与所有非 2xx 仍 fail-closed。
	if statusCode == http.StatusNotFound && isIdempotentRemoveMiss(respBody) {
		return nil
	}
	if statusCode != http.StatusOK && statusCode != http.StatusNoContent {
		return fmt.Errorf("RemoveFunctionalRole returned status %d: %s", statusCode, string(respBody))
	}
	return nil
}

// normalizeFunctionalRoleCodes 返回 trim 后的保序去重集合（空输入已在上层拒绝）。
func normalizeFunctionalRoleCodes(codes []string) []string {
	out := make([]string, 0, len(codes))
	seen := make(map[string]struct{}, len(codes))
	for _, raw := range codes {
		code := strings.ToLower(strings.TrimSpace(raw))
		if code == "" {
			continue
		}
		if _, ok := seen[code]; ok {
			continue
		}
		seen[code] = struct{}{}
		out = append(out, code)
	}
	return out
}
