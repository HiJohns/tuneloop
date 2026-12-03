package handlers

// #2958：`POST /api/iam/users` 权限收口回归用例。
//
// 语义（Accepted Plan #2958 Rev 1 / Decision Lock D1–D5）：
//   denied(ctx) = (GetBusinessRole(ctx) == site_admin) OR (GetSysPerm(ctx) & (1<<SysPermUserCreate) == 0)
//   命中 → 403 / 40301 / 固定中文「仅商户管理员可创建/邀请，请提交申请」/ data.need_apply=true，
//   且必须在任何 IAM 调用之前（fake IAM 的建号计数保持 0）。
//
// 为什么两条件都要：site_admin 持有 sys_perm bit17（只加 RequireSysPerm 放行它）；
// site_member 没有 sys_perm（RequireSysPerm 在 sys_perm==0 时 legacy 直通，放行它）。
// 本端点不沿用 legacy 直通：位图缺失一律 fail-closed。
//
// 输出 token（供 scripts/verify-2958.sh 断言，走 stdout，不用 t.Logf）：
//   TestIAMCreateUser2958_SiteAdminDenied:
//     CASE_SA_HTTP / CASE_SA_CODE / CASE_SA_CREATES / CASE_SA_NEED_APPLY
//   TestIAMCreateUser2958_RoleBitMatrix:
//     CASE_SA_BIT17_HTTP / CASE_SM_LEGACY_HTTP / CASE_SM_LEGACY_CREATES / CASE_SM_OTHERBIT_HTTP /
//     CASE_MA_HTTP / CASE_MA_CREATES / CASE_NSA_HTTP / CASE_NOTENANT_HTTP /
//     MATRIX_CASES / MATRIX_FAIL

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/middleware"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

const (
	// 生产 site_admin 位图（docs/spec/permissions.md:52：bit 15-17）。
	sysPermSiteAdmin2958 = int64(1<<15 | 1<<16 | 1<<17)
	// 仅 user:create（bit17）。
	sysPermUserCreateOnly2958 = int64(1 << 17)
)

type createUserResp2958 struct {
	HTTP      int
	Code      int
	Message   string
	NeedApply bool
}

// router2958 只挂生产同款路由：门控在 handler 内，不需要中间件。
func router2958(t *testing.T, actor testutil.TestActor) *gin.Engine {
	t.Helper()
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewIAMProxyHandler()
	r.POST("/api/iam/users", h.CreateUser)
	return r
}

func doCreate2958(t *testing.T, r *gin.Engine, name, email string) createUserResp2958 {
	t.Helper()
	payload := map[string]interface{}{
		"name":          name,
		"email":         email,
		"auto_generate": true,
	}
	raw, err := json.Marshal(payload)
	require.NoError(t, err)

	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/iam/users", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	r.ServeHTTP(w, req)

	var body map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &body)

	out := createUserResp2958{HTTP: w.Code, Message: ""}
	if v, ok := body["code"].(float64); ok {
		out.Code = int(v)
	}
	if v, ok := body["message"].(string); ok {
		out.Message = v
	}
	if data, ok := body["data"].(map[string]interface{}); ok {
		if v, ok := data["need_apply"].(bool); ok {
			out.NeedApply = v
		}
	}
	return out
}

func emit2958(token string) {
	fmt.Printf("%s\n", token)
}

// TestIAMCreateUser2958_SiteAdminDenied 是红绿靶：site_admin 持有 user:create 位
// 仍必须被拒，且不得发生任何 IAM 建号调用。
func TestIAMCreateUser2958_SiteAdminDenied(t *testing.T) {
	fx := setupScene2766(t)
	fx.iam.configure("", 0, 0)

	actor := testutil.TestActor{
		TenantID: fx.merchantOrg,
		OrgID:    fx.siteOrg,
		UserID:   fx.operatorID,
		Role:     "ADMIN",
		SysPerm:  sysPermSiteAdmin2958,
	}
	require.Equal(t, middleware.BusinessRoleSiteAdmin, middleware.GetBusinessRole(actor.InjectContext(t.Context())),
		"夹具必须是生产 site_admin 形态（tid != oid + ADMIN）")

	r := router2958(t, actor)
	resp := doCreate2958(t, r, "红绿样本2958", "redgreen_2958@example.com")
	creates := fx.iam.createCalls()

	require.Equal(t, http.StatusForbidden, resp.HTTP, "site_admin 必须 403")
	require.Equal(t, 40301, resp.Code, "错误码必须是 40301（角色禁止），不是 40303")
	require.Equal(t, siteAdminDirectCreateDenialMessage, resp.Message, "403 文案必须逐字固定")
	require.True(t, resp.NeedApply, "403 必须带 data.need_apply=true")
	require.Equal(t, 0, creates, "拒绝必须早于任何 IAM 建号调用")

	emit2958(fmt.Sprintf("CASE_SA_HTTP=%d", resp.HTTP))
	emit2958(fmt.Sprintf("CASE_SA_CODE=%d", resp.Code))
	emit2958(fmt.Sprintf("CASE_SA_CREATES=%d", creates))
	emit2958(fmt.Sprintf("CASE_SA_NEED_APPLY=%d", boolToken2958(resp.NeedApply)))
}

func boolToken2958(v bool) int {
	if v {
		return 1
	}
	return 0
}

// TestIAMCreateUser2958_RoleBitMatrix 覆盖角色 × 位图矩阵（含 legacy 直通面与两个不误伤正向）。
func TestIAMCreateUser2958_RoleBitMatrix(t *testing.T) {
	fx := setupScene2766(t)

	type matrixCase struct {
		name        string
		actor       testutil.TestActor
		wantHTTP    int
		wantCreates int
		tokens      []string // 依次取 [http, creates]
	}

	// site_member：STAFF + 无 sys_perm（bit 位图缺失 = legacy 直通面）
	siteMember := testutil.TestActor{
		TenantID: fx.merchantOrg, OrgID: fx.siteOrg, UserID: fx.operatorID, Role: "STAFF", SysPerm: 0,
	}
	// site_member 有其他位但缺 bit17
	siteMemberOtherBit := testutil.TestActor{
		TenantID: fx.merchantOrg, OrgID: fx.siteOrg, UserID: fx.operatorID, Role: "STAFF", SysPerm: 1 << 16,
	}
	// merchant_admin：tid == oid + ADMIN + 持 bit17
	merchantAdmin := testutil.TestActor{
		TenantID: fx.merchantOrg, OrgID: fx.merchantOrg, UserID: fx.operatorID, Role: "ADMIN", SysPerm: sysPermUserCreateOnly2958,
	}
	// system_admin：NAMESPACE_ADMIN + 持 bit17
	namespaceAdmin := testutil.TestActor{
		TenantID: fx.merchantOrg, OrgID: fx.merchantOrg, UserID: fx.operatorID, Role: "NAMESPACE_ADMIN", SysPerm: sysPermUserCreateOnly2958,
	}
	// 无 tenant：认证层必须仍在门控之前（401 语义保持）
	noTenant := testutil.TestActor{
		TenantID: "", OrgID: "", UserID: fx.operatorID, Role: "NAMESPACE_ADMIN", SysPerm: sysPermUserCreateOnly2958,
	}

	cases := []matrixCase{
		{
			name:        "site_admin_bit17",
			actor:       testutil.TestActor{TenantID: fx.merchantOrg, OrgID: fx.siteOrg, UserID: fx.operatorID, Role: "ADMIN", SysPerm: sysPermSiteAdmin2958},
			wantHTTP:    http.StatusForbidden,
			wantCreates: 0,
			tokens:      []string{"CASE_SA_BIT17_HTTP", "CASE_SA_BIT17_CREATES"},
		},
		{
			name:        "site_member_legacy_zero_perm",
			actor:       siteMember,
			wantHTTP:    http.StatusForbidden,
			wantCreates: 0,
			tokens:      []string{"CASE_SM_LEGACY_HTTP", "CASE_SM_LEGACY_CREATES"},
		},
		{
			name:        "site_member_other_bit",
			actor:       siteMemberOtherBit,
			wantHTTP:    http.StatusForbidden,
			wantCreates: 0,
			tokens:      []string{"CASE_SM_OTHERBIT_HTTP", "CASE_SM_OTHERBIT_CREATES"},
		},
		{
			name:        "merchant_admin_allowed",
			actor:       merchantAdmin,
			wantHTTP:    http.StatusOK,
			wantCreates: 1,
			tokens:      []string{"CASE_MA_HTTP", "CASE_MA_CREATES"},
		},
		{
			name:        "namespace_admin_allowed",
			actor:       namespaceAdmin,
			wantHTTP:    http.StatusOK,
			wantCreates: 1,
			tokens:      []string{"CASE_NSA_HTTP", "CASE_NSA_CREATES"},
		},
		{
			name:        "no_tenant_unauthorized",
			actor:       noTenant,
			wantHTTP:    http.StatusUnauthorized,
			wantCreates: 0,
			tokens:      []string{"CASE_NOTENANT_HTTP", "CASE_NOTENANT_CREATES"},
		},
	}

	failures := 0
	for i, tc := range cases {
		fx.iam.configure("", 0, 0)
		r := router2958(t, tc.actor)
		email := fmt.Sprintf("matrix_%d_%s@example.com", i, uuid.NewString()[:8])
		resp := doCreate2958(t, r, "矩阵样本2958-"+tc.name, email)
		creates := fx.iam.createCalls()

		if resp.HTTP != tc.wantHTTP || creates != tc.wantCreates {
			failures++
			t.Errorf("%s: http=%d want=%d creates=%d want=%d (message=%q)",
				tc.name, resp.HTTP, tc.wantHTTP, creates, tc.wantCreates, resp.Message)
		}
		emit2958(fmt.Sprintf("%s=%d", tc.tokens[0], resp.HTTP))
		emit2958(fmt.Sprintf("%s=%d", tc.tokens[1], creates))
	}

	emit2958(fmt.Sprintf("MATRIX_CASES=%d", len(cases)))
	emit2958(fmt.Sprintf("MATRIX_FAIL=%d", failures))
}
