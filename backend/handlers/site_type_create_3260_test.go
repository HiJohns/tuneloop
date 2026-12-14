package handlers

// #3260 R1：POST /api/merchant/sites 的 sites.type 枚举白名单与直营建店口径。
//
// 证据行（Accepted Plan R1）：
//   - 缺省 / 空串 → 落库 direct，IAM CreateOrganization 命中 1 次
//   - direct + owner_user_id → 400/40002「直营店不允许指定负责人」，IAM 0 次、本地 0 行
//   - franchise（带/不带 owner）→ 400/40002「加盟店建店暂未开放…」，IAM 0 次
//   - transit / partner / 合作店 / 直营店 / 未知 → 400/40002「不支持的网点类型」，IAM 0 次
//
// 所有拒绝都必须发生在 IAM CreateOrganization 之前（#2455/#2581 口径不倒退）。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

const siteTypeUserTok3260 = "user-token-3260"

// fakeIAMCreate3260 只覆盖 CreateSite 实际用到的 IAM 端点，并统计
// POST /organizations 次数（= 拒绝路径是否真的在 IAM 之前返回）。
type fakeIAMCreate3260 struct {
	srv         *httptest.Server
	mu          sync.Mutex
	createCalls int
}

func newFakeIAMCreate3260(t *testing.T) *fakeIAMCreate3260 {
	t.Helper()
	f := &fakeIAMCreate3260{}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/auth/token"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "svc-token-3260", "expires_in": 3600, "token_type": "Bearer",
			})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			f.mu.Lock()
			f.createCalls++
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"org_id": uuid.NewString(), "admin_id": uuid.Nil.String(),
			})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "role-templates"):
			_ = json.NewEncoder(w).Encode([]map[string]interface{}{
				{"id": "tpl-site-admin", "code": "site_admin"},
			})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-3260"})
		default:
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
		}
	}))
	t.Cleanup(f.srv.Close)
	services.SetIAMInternalURLForTesting(f.srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return f
}

func (f *fakeIAMCreate3260) creates() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.createCalls
}

func postCreateSite3260(t *testing.T, merchantOrg, tenantID, body string) (int, map[string]interface{}) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.TestActor{
			TenantID: tenantID, OrgID: merchantOrg, UserID: uuid.NewString(), Role: "OWNER",
		}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/api/merchant/sites", NewSiteHandler().CreateSite)

	req := httptest.NewRequest(http.MethodPost, "/api/merchant/sites", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+siteTypeUserTok3260)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

func siteRowsForTenant3260(t *testing.T, tenantOrg string) []models.Site {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	var rows []models.Site
	require.NoError(t, db.Where("tenant_id = ?", tenantOrg).Find(&rows).Error)
	return rows
}

func respMessage3260(t *testing.T, resp map[string]interface{}) string {
	t.Helper()
	msg, _ := resp["message"].(string)
	return msg
}

func respCode3260(t *testing.T, resp map[string]interface{}) int {
	t.Helper()
	code, ok := resp["code"].(float64)
	require.True(t, ok, "response code must be numeric: %v", resp)
	return int(code)
}

func TestSiteTypeCreate_3260(t *testing.T) {
	testfixtures.SetupTestDB(t)
	merchantOrg, tenantID := seedMerchantForSiteCreate2479(t)
	iam := newFakeIAMCreate3260(t)

	// --- 缺省 type：默认 direct，且 IAM 建组织发生 1 次 ---
	code, resp := postCreateSite3260(t, merchantOrg, tenantID, `{"name":"直营缺省3260"}`)
	require.Equal(t, http.StatusCreated, code, "%v", resp)
	rows := siteRowsForTenant3260(t, merchantOrg)
	require.Len(t, rows, 1)
	defaultTypeOK := 0
	if rows[0].Type == services.SiteTypeDirect {
		defaultTypeOK = 1
	}
	createCalls := iam.creates()
	defaultIAMOK := 0
	if createCalls == 1 {
		defaultIAMOK = 1
	}

	// --- 空串 type：等价缺省 → direct ---
	code, resp = postCreateSite3260(t, merchantOrg, tenantID, `{"name":"直营空串3260","type":""}`)
	require.Equal(t, http.StatusCreated, code, "%v", resp)
	rows = siteRowsForTenant3260(t, merchantOrg)
	require.Len(t, rows, 2)
	for _, r := range rows {
		require.Equal(t, services.SiteTypeDirect, r.Type, "empty/absent type must normalize to direct: %+v", r)
	}
	if iam.creates() == 2 {
		defaultTypeOK = 1
	}

	// --- direct + owner_user_id：400/40002，IAM 0 次、本地 0 新增行 ---
	before := len(siteRowsForTenant3260(t, merchantOrg))
	createBefore := iam.creates()
	code, resp = postCreateSite3260(t, merchantOrg, tenantID,
		`{"name":"直营带负责人3260","type":"direct","owner_user_id":"`+uuid.NewString()+`"}`)
	ownerStatus := code
	ownerCode := respCode3260(t, resp)
	ownerMsgOK := 0
	if respMessage3260(t, resp) == services.MsgSiteTypeDirectWithOwner {
		ownerMsgOK = 1
	}
	ownerIAM := iam.creates() - createBefore
	ownerRows := len(siteRowsForTenant3260(t, merchantOrg)) - before

	// --- franchise（带/不带 owner）：400，IAM 0 次 ---
	franchiseStatus := 0
	franchiseCreateBefore := iam.creates()
	for _, body := range []string{
		`{"name":"加盟无主3260","type":"franchise"}`,
		`{"name":"加盟带主3260","type":"franchise","owner_user_id":"` + uuid.NewString() + `"}`,
	} {
		c, r := postCreateSite3260(t, merchantOrg, tenantID, body)
		require.Equal(t, http.StatusBadRequest, c, "%v", r)
		require.Equal(t, 40002, respCode3260(t, r), "%v", r)
		require.Equal(t, services.MsgSiteTypeFranchiseClosed, respMessage3260(t, r))
		franchiseStatus = c
	}
	franchiseIAM := iam.creates() - franchiseCreateBefore

	// --- 其余取值：5 种非法值全部 400，IAM 0 次 ---
	unsupportedCases := 0
	unsupportedCreateBefore := iam.creates()
	for i, typ := range []string{"transit", "partner", "合作店", "直营店", "store"} {
		body := fmt.Sprintf(`{"name":"非法类型%d-3260","type":"%s"}`, i, typ)
		c, r := postCreateSite3260(t, merchantOrg, tenantID, body)
		require.Equal(t, http.StatusBadRequest, c, "%v", r)
		require.Equal(t, 40002, respCode3260(t, r), "%v", r)
		require.Equal(t, services.MsgSiteTypeUnsupported, respMessage3260(t, r))
		unsupportedCases++
	}
	unsupportedIAM := iam.creates() - unsupportedCreateBefore

	fmt.Printf("CREATE_DEFAULT_TYPE_DIRECT=%d\n", defaultTypeOK)
	fmt.Printf("CREATE_DEFAULT_IAM_ORGS=%d\n", defaultIAMOK)
	fmt.Printf("CREATE_OWNER_REJECT_STATUS=%d\n", ownerStatus)
	fmt.Printf("CREATE_OWNER_REJECT_CODE=%d\n", ownerCode)
	fmt.Printf("CREATE_OWNER_REJECT_MSG_OK=%d\n", ownerMsgOK)
	fmt.Printf("CREATE_OWNER_REJECT_IAM=%d\n", ownerIAM)
	fmt.Printf("CREATE_OWNER_REJECT_ROWS=%d\n", ownerRows)
	fmt.Printf("CREATE_FRANCHISE_REJECT_STATUS=%d\n", franchiseStatus)
	fmt.Printf("CREATE_FRANCHISE_REJECT_IAM=%d\n", franchiseIAM)
	fmt.Printf("CREATE_UNSUPPORTED_REJECT_CASES=%d\n", unsupportedCases)
	fmt.Printf("CREATE_UNSUPPORTED_REJECT_IAM=%d\n", unsupportedIAM)
}
