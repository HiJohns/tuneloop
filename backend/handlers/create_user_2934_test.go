package handlers

// #2934 R1：网点管理员「直接创建员工」的红绿样本。
//
// 缺陷：路由 `RequireRole("ADMIN", ...)` 与 `sys_perm bit17` 对 site_admin 都放行，
// handler 内原先只做「可见组织范围」校验（#2766），不区分 business_role →
// site_admin 令牌可直接 `POST /users` 建号（绕过「申请加入 → 商户审批 → 邀请」链条）。
//
// 修后：角色守卫在 ShouldBindJSON / 任何 IAM 调用之前拦截 → 403 + 40301，且
// `POST /users` 一次都不会发到 IAM（不产生孤儿账号、不占用手机号/邮箱）。
//
// 本用例**不引用**守卫函数本身（只观察行为），因此可以在修前 worktree（`<fix>^`）
// 里编译并运行：修前打印 RED_*，修后打印 GREEN_*（verify-2934.sh r1 组装红绿证据）。
//
// 输出 token：
//   RED_FORBID_HTTP=200 RED_IAM_CREATE_CALLS=1 RED_ROLE_GUARD=0 RED_FAIL=1
//   GREEN_FORBID_HTTP=403 GREEN_FORBID_CODE=40301 GREEN_IAM_CREATE_CALLS=0
//   GREEN_ROLE_GUARD=1 GREEN_FAIL=0

import (
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// roleGuardMessage2934 与 ui.md §3.31 的 403 文案逐字一致。
const roleGuardMessage2934 = "仅商户管理员可创建/邀请，请提交申请"

// TestCreateUser2934_RoleGuardRedGreen 是 R1：修前 200 + 1 次 IAM 建号 → 修后 403 + 0 次。
func TestCreateUser2934_RoleGuardRedGreen(t *testing.T) {
	fx := setupScene2766(t)
	fx.iam.configure("", 0, 0)

	code, resp := doCreate2068(t, router2766(fx.siteAdmin2766()), map[string]interface{}{
		"name":          "红绿样本2934",
		"username":      "redgreen_2934",
		"user_type":     userTypeSiteStaff2766,
		"site_id":       fx.siteID,
		"auto_generate": true,
	})

	creates := fx.iam.createCalls()
	msg := fmt.Sprint(resp["message"])
	roleGuard := strings.Contains(msg, roleGuardMessage2934)
	respCode := responseCode2766(resp)

	if code == http.StatusForbidden && respCode == 40301 && creates == 0 && roleGuard {
		fmt.Printf("GREEN_FORBID_HTTP=%d\n", code)
		fmt.Printf("GREEN_FORBID_CODE=%d\n", respCode)
		fmt.Printf("GREEN_IAM_CREATE_CALLS=%d\n", creates)
		fmt.Printf("GREEN_ROLE_GUARD=1\n")
		fmt.Printf("GREEN_FAIL=0\n")
		require.True(t, cjk2766.MatchString(msg), "403 文案必须是中文可操作提示，实际=%q", msg)
		return
	}

	fmt.Printf("RED_FORBID_HTTP=%d\n", code)
	fmt.Printf("RED_IAM_CREATE_CALLS=%d\n", creates)
	fmt.Printf("RED_ROLE_GUARD=%d\n", boolToken2766(roleGuard))
	fmt.Printf("RED_FAIL=1\n")
	t.Fatalf("RED baseline：网点管理员仍可直建账号（http=%d code=%d creates=%d msg=%q）",
		code, respCode, creates, msg)
}
