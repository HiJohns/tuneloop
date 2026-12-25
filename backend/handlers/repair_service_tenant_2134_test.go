package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// svcDoScoped（#2134）：注入 database 租户键，生产等价地激活 GORM addTenantScope。
// 默认 svcPost 只注入 middleware 键，不触发自动租户范围
// （见 TestLocalUserIDBySub_ZeroTenantUnderStaffScope_2090 说明）。
func svcDoScoped(t *testing.T, f svcFixture, actor testutil.TestActor, method, path string, body interface{}) (int, map[string]interface{}) {
	t.Helper()
	var raw []byte
	if body != nil {
		var err error
		raw, err = json.Marshal(body)
		require.NoError(t, err)
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	ctx := actor.InjectContext(req.Context())
	ctx = database.SetTenantID(ctx, actor.TenantID) // 生产等价：激活自动租户范围
	ctx = database.SetOrgID(ctx, actor.OrgID)
	w := httptest.NewRecorder()
	f.router.ServeHTTP(w, req.WithContext(ctx))
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func svcListIDs2134(t *testing.T, resp map[string]interface{}) []string {
	t.Helper()
	ids := []string{}
	data, ok := resp["data"].(map[string]interface{})
	if !ok {
		return ids
	}
	list, ok := data["list"].([]interface{})
	if !ok {
		return ids
	}
	for _, it := range list {
		if m, ok := it.(map[string]interface{}); ok {
			if id, ok := m["id"].(string); ok {
				ids = append(ids, id)
			}
		}
	}
	return ids
}

// #2134：写入链把「叶组织 id」存进 tenant_id（商户 org），staff 上下文 tid=根租户
// → 自动租户范围过滤掉该行。修复后 staff 读按 {tid, oid} 显式过滤，详情/列表均可见。
func TestRepairService_LeafOrgTenantScope_2134(t *testing.T) {
	f := setupRepairServiceFixture(t)
	rr := models.RepairRequest{
		ID: uuid.NewString(), TenantID: f.orgID, UserID: f.customerID, Type: "service",
		Status: models.RepairReqStatusClosed, TechnicianID: &f.techID, SiteID: "",
		Description: "叶组织租户口径回归", Photos: "[]", ReceivePhotos: "[]",
	}
	require.NoError(t, f.db.Omit("site_id", "user_instrument_id").Create(&rr).Error)
	tech := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.techID, Role: "repair_technician"}

	// ① 详情：能读到 tenant_id=叶组织 的行（修复前：自动范围 tenant=根租户 → 404）
	code, resp := svcDoScoped(t, f, tech, http.MethodGet, "/user/repair-services/"+rr.ID, nil)
	require.Equal(t, http.StatusOK, code, resp)
	assert.Equal(t, float64(20000), resp["code"], resp)

	// ② scope=mine 列表：包含该行（修复前 0 条）
	_, lresp := svcDoScoped(t, f, tech, http.MethodGet, "/repair-services?scope=mine&status=closed", nil)
	assert.Contains(t, svcListIDs2134(t, lresp), rr.ID, "技师工作台 scope=mine 应可见叶组织行")

	// ③ 旧 scope=site → 400 40002；纯维修师 scope=all/unassigned → 403；商户员工 scope=all 可见该行
	codeSite, _ := svcDoScoped(t, f, tech, http.MethodGet, "/repair-services?scope=site&status=closed", nil)
	assert.Equal(t, http.StatusBadRequest, codeSite, "旧 scope=site 必须 400")
	codeAll, _ := svcDoScoped(t, f, tech, http.MethodGet, "/repair-services?scope=all&status=closed", nil)
	assert.Equal(t, http.StatusForbidden, codeAll, "纯维修师 scope=all 必须 403")
	codeUn, _ := svcDoScoped(t, f, tech, http.MethodGet, "/repair-services?scope=unassigned&status=closed", nil)
	assert.Equal(t, http.StatusForbidden, codeUn, "服务单无 unassigned 范围")
	staff := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: uuid.NewString(), Role: "STAFF", FunctionalRoles: []string{"merchant_staff"}}
	_, staffResp := svcDoScoped(t, f, staff, http.MethodGet, "/repair-services?scope=all&status=closed", nil)
	assert.Contains(t, svcListIDs2134(t, staffResp), rr.ID, "商户员工 scope=all 应可见该行")
}

// #2134 修订2（实测回归）：卡丹萨形态——staff 的 tid=oid=**叶组织**（顶级组织，
// ResolveRootOrg 返回自身），而服务单行落**商户父租户**（merchants.tenant_id）。
// 可见集合必须包含 merchants(org_id=oid).tenant_id，否则工作台恒 0。
func TestRepairService_MerchantParentTenantScope_2134(t *testing.T) {
	f := setupRepairServiceFixture(t)
	rr := models.RepairRequest{
		ID: uuid.NewString(), TenantID: f.tenantID, UserID: f.customerID, Type: "service",
		Status: models.RepairReqStatusClosed, TechnicianID: &f.techID, SiteID: "",
		Description: "商户父租户口径", Photos: "[]", ReceivePhotos: "[]",
	}
	require.NoError(t, f.db.Omit("site_id", "user_instrument_id").Create(&rr).Error)
	// 卡丹萨形态：tid=oid=叶组织（无根追溯），行落在 merchants(org_id=叶组织).tenant_id
	tech := testutil.TestActor{TenantID: f.orgID, OrgID: f.orgID, UserID: f.techID, Role: "repair_technician"}

	// ① 详情可见
	code, resp := svcDoScoped(t, f, tech, http.MethodGet, "/user/repair-services/"+rr.ID, nil)
	require.Equal(t, http.StatusOK, code, resp)
	assert.Equal(t, float64(20000), resp["code"], resp)

	// ② scope=mine 可见（修复前：IN(叶组织) 不含父租户 → 0）
	_, lresp := svcDoScoped(t, f, tech, http.MethodGet, "/repair-services?scope=mine&status=closed", nil)
	assert.Contains(t, svcListIDs2134(t, lresp), rr.ID, "staff(tid=oid=叶组织) 应可见本商户父租户行")
}

// #2134：隔离——同技师但属其它租户的行不得跨租户可见。
func TestRepairService_LeafOrgScope_Isolation_2134(t *testing.T) {
	f := setupRepairServiceFixture(t)
	other := models.RepairRequest{
		ID: uuid.NewString(), TenantID: f.otherTenantID, UserID: f.customerID, Type: "service",
		Status: models.RepairReqStatusClosed, TechnicianID: &f.techID,
		Description: "异租户", Photos: "[]", ReceivePhotos: "[]",
	}
	require.NoError(t, f.db.Omit("site_id", "user_instrument_id").Create(&other).Error)
	tech := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.techID, Role: "repair_technician"}

	_, resp := svcDoScoped(t, f, tech, http.MethodGet, "/repair-services?scope=mine&status=closed", nil)
	assert.NotContains(t, svcListIDs2134(t, resp), other.ID, "异租户行不得跨租户可见")
}

// #2134 P2：写入侧规范化——师傅档案 tenant_id=叶组织时，创建单应落根租户。
func TestRepairService_CreateNormalizesTenant_2134(t *testing.T) {
	f := setupRepairServiceFixture(t)
	require.NoError(t, f.db.Model(&models.TechnicianProfile{}).
		Where("user_id = ?", f.techID).Update("tenant_id", f.orgID).Error)
	customer := testutil.MakeCustomer("", f.customerSub)

	_, resp := svcPost(t, f, customer, "/user/repair-services",
		gin.H{"description": "规范化", "technician_id": f.techID, "return_address": "张三 13800000000 北京市东城区 某路1号"})
	require.Equal(t, float64(20000), resp["code"], resp)
	id := svcData(t, resp)["id"].(string)

	var got models.RepairRequest
	require.NoError(t, f.db.Where("id = ?", id).First(&got).Error)
	// #2338 D8（Architect 裁定 B）：写入锚 = 商户 org（#2248 权威），
	// 旧断言「规范化为根租户」已被 #2248 返工推翻。
	assert.Equal(t, f.orgID, got.TenantID, "写入应把叶组织规范化为商户 org（#2248）")
}
