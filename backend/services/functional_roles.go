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
// handler 不得自拼 payload：所有写入口复用本文件的四个函数。
//
// fail-closed：orgID 为空、codes 为空、任一 code 不是规范功能角色码
// （KnownRoleCode）→ 返回错误且**零 HTTP**（不发请求）。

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

// removeFunctionalRole 是 DELETE /users/{id}/roles/{code}?org_id=… 的唯一构造点。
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
