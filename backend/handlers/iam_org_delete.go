package handlers

// #2743：删除网点绑定 IAM 组织的**唯一**入口。
//
// 背景：删除网点的 IAM 调用一直走 `DELETE /api/v1/namespaces/{ns}/organizations/{org}`
// ——beaconiam 没有这条路由，恒 404；而失败只 `log.Printf` 后继续返回 200，
// 于是每次删网点都在 IAM 留一个孤儿组织。
//
// 修好路径后还有一个坑：beaconiam 的 `DELETE /organizations/:id` 要求
// `PermissionOwner`，商户管理员令牌在 IAM 是 `ADMIN` → 403。所以「用户令牌 →
// 服务凭据」的升级逻辑必须**只有一份**（Decision Lock D2）：即便将来再出现第
// 三个调用点，也复用本函数，禁止各 handler 自己写一套升级判据。

import (
	"errors"
	"fmt"
	"log"
	"strings"

	"tuneloop-backend/middleware"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
)

// deleteIAMOrganization deactivates the IAM organization bound to a site.
//
// Behaviour:
//   - empty orgID                → *ErrIAMInvalidRequest (never build a path);
//   - no bearer token on the ctx → service credentials (internal callers/tests);
//   - bearer token present       → caller's token, so IAM can attribute the change;
//   - 401/403 + allowServiceFallback → retry once with service credentials and log
//     an audit line. Callers pass allowServiceFallback only when the local actor
//     already holds the organization-delete permission bit (D2/D4).
//
// Errors are returned unchanged so the caller maps them into the mirrored
// triple (status / business code / user message) via iamEndpointMissingFailure or
// respondIAMFailure. Never swallow an error here.
func deleteIAMOrganization(c *gin.Context, iamClient *services.IAMClient, orgID string, allowServiceFallback bool) error {
	orgID = strings.TrimSpace(orgID)
	if orgID == "" {
		return fmt.Errorf("%w: organization id is required", services.ErrIAMInvalidRequest)
	}
	if iamClient == nil {
		iamClient = services.NewIAMClient()
	}

	userToken := services.ExtractUserToken(c)
	if userToken == "" {
		return iamClient.DeleteOrganization(orgID)
	}

	err := iamClient.DeleteOrganizationWithToken(userToken, orgID)
	if err == nil || !allowServiceFallback || !errors.Is(err, services.ErrIAMForbidden) {
		return err
	}

	// D2: 用户令牌被 IAM 拒绝（商户管理员在 IAM 是 ADMIN < 删除所需的 OWNER），
	// 但本地已通过 organization_delete 位图 → 用服务凭据重试一次并留审计日志。
	log.Printf("[IAMOrgDelete] IAM organization delete escalated to service credentials user=%s org=%s",
		middleware.GetUserID(c.Request.Context()), orgID)
	return iamClient.DeleteOrganization(orgID)
}
