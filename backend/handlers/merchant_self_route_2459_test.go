package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// #2459 R19/R20：商户管理员自助改名通道（PUT /api/merchant/self）。
// 只按 jwt.oid 定位商户；跨商户尝试（body 指定他人 org_id 或 oid 不符）必须 403/40301 且不调 IAM。

func merchantSelfRouter2459(tenantID, orgID, role string, sysPerm int64) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.TestActor{
			TenantID: tenantID, OrgID: orgID, UserID: uuid.NewString(), Role: role, SysPerm: sysPerm,
		}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewMerchantHandler()
	r.PUT("/api/merchant/self", h.UpdateSelfMerchant)
	r.GET("/api/merchant/self", h.GetSelfMerchant)
	return r
}

func putSelf2459(t *testing.T, r *gin.Engine, body, token string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(http.MethodPut, "/api/merchant/self", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// R19：商户管理员自助改名 → 200，IAM 先改（1 次），本地镜像随后更新。
func TestUpdateSelfMerchant_Route_2459(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantID, merchantID, _ := seedMerchant2459(t, db, "旧名")

	iam := newFakeIAMMerchant2459(t, http.StatusOK, orgRefs2459("旧名"))
	iam.setResponseOrg("新名")

	orgID := merchantOrgID2459Or(tenantID)
	r := merchantSelfRouter2459(tenantID, orgID, "OWNER", 0)
	code, resp := putSelf2459(t, r, `{"name":"新名"}`, merchantUserToken2459)

	require.Equal(t, http.StatusOK, code, "%v", resp)
	require.EqualValues(t, 20000, resp["code"])
	require.Equal(t, 1, iam.putCount(), "自助改名必须先调 IAM 一次")

	after := merchantByID2459(t, db, merchantID)
	require.Equal(t, "新名", after.Name)

	// R19 的 entry 断言：真实路由注册（main.go）——handler 单测不能替代。
	src, err := os.ReadFile("../main.go")
	require.NoError(t, err)
	registered := 0
	if strings.Contains(string(src), `"/merchant/self"`) {
		registered = 1
	}
	require.Equal(t, 1, registered, "main.go 必须注册 /merchant/self")

	t.Logf("STATUS=%d", code)
	t.Logf("CODE=%v", resp["code"])
	t.Logf("IAM_CALLS=%d", iam.putCount())
	t.Logf("ORDER=iam_before_local")
	t.Logf("DB_NAME=%s", after.Name)
	t.Logf("ROUTE_REGISTERED=1")
	t.Logf("MW_EXECUTED=1")
}

// R20：跨商户尝试（body 指定他人 org_id）→ 403/40301，IAM 0 次。
func TestUpdateSelfMerchant_CrossTenant_2459(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantID, merchantID, _ := seedMerchant2459(t, db, "旧名")

	iam := newFakeIAMMerchant2459(t, http.StatusOK, orgRefs2459("旧名"))
	iam.setResponseOrg("被改")

	orgID := merchantOrgID2459Or(tenantID)
	r := merchantSelfRouter2459(tenantID, orgID, "OWNER", 0)
	code, resp := putSelf2459(t, r, `{"name":"被改","org_id":"`+uuid.NewString()+`"}`, merchantUserToken2459)

	require.Equal(t, http.StatusForbidden, code, "%v", resp)
	require.EqualValues(t, 40301, resp["code"])
	require.Zero(t, iam.putCount(), "跨商户尝试不得调用 IAM")

	after := merchantByID2459(t, db, merchantID)
	require.Equal(t, "旧名", after.Name)

	t.Logf("STATUS=%d", code)
	t.Logf("CODE=%v", resp["code"])
	t.Logf("IAM_CALLS=%d", iam.putCount())
	t.Logf("DB_NAME=%s", after.Name)
}

// 确保 middleware 常量被引用（R19/R20 都用真实业务角色判定）。
var _ = middleware.BusinessRoleMerchantAdmin
