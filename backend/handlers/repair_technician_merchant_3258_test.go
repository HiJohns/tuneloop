package handlers

// #3258 R8：去网点化技师（商户级能力）在维修请求域的判定入口清点。
//
// 断言（计划 Evidence Contract）：
//   - 完成 / 重新报价 / 查看 / 待接单列表 对商户级技师全部可达；
//   - 跨商户网点仍被拒（不得因 fn 技师放大范围）；
//   - 无 site_members 行时重新报价的 `site_id` 归属**工单网点**。
//
// 夹具说明：跨商户负例把工单 `tenant_id` 留在本商户（可见），只把 `site_id`
// 指向他商户网点 —— 这样才会真正走到「站点级判定」而不是被更早的 tenant 过滤
// 直接 404；R8 要验的正是该判定（merchantTechnicianCoversSite 要求网点同属 JWT 商户）。
//
// token 行格式：`#3258 NAME=<int>`（由 scripts/verify-3258.sh r8 提取）。

import (
	"encoding/json"
	"net/http"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func uuidPtr3258(v string) *uuid.UUID {
	id, err := uuid.Parse(v)
	if err != nil {
		panic(err)
	}
	return &id
}

func strPtr3258(v string) *string { return &v }

func seedRepairRequest3258(t *testing.T, db *gorm.DB, tenantID, siteID, status string) models.RepairRequest {
	t.Helper()
	req := models.RepairRequest{
		ID:               uuid.New().String(),
		TenantID:         tenantID,
		SiteID:           siteID,
		UserID:           uuid.New().String(),
		UserInstrumentID: uuid.New().String(), // uuid 列不接受空串（seed 必须给值）
		Status:           status,
		Type:             "service",
		Description:      "r8",
		MerchantType:     "full",
	}
	require.NoError(t, db.Create(&req).Error)
	return req
}

// TestMerchantTechnicianPredicateEntries3258 覆盖 R8。
func TestMerchantTechnicianPredicateEntries3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	site := seedSite3258(t, fx)

	// 他商户网点（负例用）。
	foreignTenant := uuid.New().String()
	foreignOrg := uuid.New().String()
	testfixtures.SeedTenantFK(t, fx.db, foreignTenant, foreignOrg)
	foreignSite := models.Site{
		ID: uuid.New().String(), TenantID: foreignTenant, OrgID: foreignOrg,
		Name: "F3258-" + foreignTenant[:8],
	}
	require.NoError(t, fx.db.Create(&foreignSite).Error)

	// 商户级技师：登录身份 STAFF + fn repair_technician + oid==tid==商户根。
	tech := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "商户级技师")
	techClaims := func() (tenantID, orgID, role, userID string, funcRoles []string) {
		return fx.tenantID, fx.tenantID, "STAFF", tech.IAMSub, []string{"repair_technician"}
	}

	// 1) 完成维修（repairing → return_pending）。
	reqComplete := seedRepairRequest3258(t, fx.db, fx.tenantID, site.ID, models.RepairReqStatusRepairing)
	tid, oid, role, uid, fr := techClaims()
	c1, w1 := newCtx3258(t, http.MethodPost, "/api/repair-requests/"+reqComplete.ID+"/complete", "", tid, oid, role, uid, fr)
	c1.Params = gin.Params{{Key: "id", Value: reqComplete.ID}}
	(&RepairRequestHandler{}).CompleteRepairRequest(c1)

	// 2) 重新报价（无 site_members 行 → 报价归属工单网点）。
	reqRequote := seedRepairRequest3258(t, fx.db, fx.tenantID, site.ID, models.RepairReqStatusRepairing)
	c2, w2 := newCtx3258(t, http.MethodPost, "/api/repair-requests/"+reqRequote.ID+"/requote",
		`{"material_fee":10,"service_fee":20,"logistics_fee":0,"duration":"1d","comment":"r8"}`,
		tid, oid, role, uid, fr)
	c2.Params = gin.Params{{Key: "id", Value: reqRequote.ID}}
	(&RepairRequestHandler{}).Requote(c2)

	quoteSiteAttributed := 0
	var quote models.RepairQuote
	if err := fx.db.Where("repair_request_id = ? AND is_renegotiation = ?", reqRequote.ID, true).
		First(&quote).Error; err == nil && quote.SiteID == site.ID {
		quoteSiteAttributed = 1
	}

	// 3) 查看维修请求。
	c3, w3 := newCtx3258(t, http.MethodGet, "/api/repair-requests/"+reqComplete.ID, "", tid, oid, role, uid, fr)
	c3.Params = gin.Params{{Key: "id", Value: reqComplete.ID}}
	(&RepairRequestHandler{}).Get(c3)
	viewVisible := 0
	if w3.Code == http.StatusOK {
		viewVisible = 1
	}

	// 4) 待接单列表：本商户网点的 repair_pending 乐器可见。
	inst := models.Instrument{
		ID: uuid.New().String(), TenantID: fx.tenantID,
		CurrentSiteID: uuidPtr3258(site.ID), RepairStatus: "repair_pending",
		SN: "SN3258-" + site.ID[:8],
	}
	require.NoError(t, fx.db.Create(&inst).Error)
	c4, w4 := newCtx3258(t, http.MethodGet, "/api/repair/pending", "", tid, oid, role, uid, fr)
	(&RepairHandler{}).ListPendingRepairs(c4)
	pendingHasSite := 0
	if w4.Code == http.StatusOK {
		var payload struct {
			Data struct {
				List []struct {
					ID string `json:"id"`
				} `json:"list"`
			} `json:"data"`
		}
		if err := json.Unmarshal(w4.Body.Bytes(), &payload); err == nil {
			for _, row := range payload.Data.List {
				if row.ID == inst.ID {
					pendingHasSite = 1
				}
			}
		}
	}

	// 4b) 仪器维修接手（D-7 / E5）：本商户网点的 repair_pending 乐器可被商户级技师接管；
	// 网点属他商户时拒绝（#1882 R4 的站点级判定不得被 fn 技师放大）。
	// audit Round 2 N3：计划称 E5「不改，R8 回归」，但旧 R8 产物无 takeover 断言，
	// 本用例内补齐（不新增矩阵/合同行）。放在待接单断言之后 —— 接手会把
	// repair_status 改成 repair_in_progress，不能影响 pendingHasSite。
	cTakeover, wTakeover := newCtx3258(t, http.MethodPost, "/api/repair/"+inst.ID+"/takeover", "", tid, oid, role, uid, fr)
	cTakeover.Params = gin.Params{{Key: "id", Value: inst.ID}}
	(&RepairHandler{}).TakeoverRepair(cTakeover)

	instCross := models.Instrument{
		ID: uuid.New().String(), TenantID: fx.tenantID,
		CurrentSiteID: uuidPtr3258(foreignSite.ID), RepairStatus: "repair_pending",
		SN: "SN3258X-" + foreignSite.ID[:8],
	}
	require.NoError(t, fx.db.Create(&instCross).Error)
	cTakeoverCross, wTakeoverCross := newCtx3258(t, http.MethodPost, "/api/repair/"+instCross.ID+"/takeover", "", tid, oid, role, uid, fr)
	cTakeoverCross.Params = gin.Params{{Key: "id", Value: instCross.ID}}
	(&RepairHandler{}).TakeoverRepair(cTakeoverCross)

	// 5) 跨商户负例：工单在本商户 tenant 下可见，但网点属他商户 → 站点级判定必须拒绝。
	reqCross := seedRepairRequest3258(t, fx.db, fx.tenantID, foreignSite.ID, models.RepairReqStatusRepairing)
	c5, w5 := newCtx3258(t, http.MethodPost, "/api/repair-requests/"+reqCross.ID+"/complete", "", tid, oid, role, uid, fr)
	c5.Params = gin.Params{{Key: "id", Value: reqCross.ID}}
	(&RepairRequestHandler{}).CompleteRepairRequest(c5)

	reqCrossRequote := seedRepairRequest3258(t, fx.db, fx.tenantID, foreignSite.ID, models.RepairReqStatusRepairing)
	c6, w6 := newCtx3258(t, http.MethodPost, "/api/repair-requests/"+reqCrossRequote.ID+"/requote",
		`{"material_fee":10,"service_fee":20,"logistics_fee":0,"duration":"1d","comment":"r8-cross"}`,
		tid, oid, role, uid, fr)
	c6.Params = gin.Params{{Key: "id", Value: reqCrossRequote.ID}}
	(&RepairRequestHandler{}).Requote(c6)

	t.Logf("#3258 REQ_COMPLETE_MERCHANT_TECH_STATUS=%d", w1.Code)
	t.Logf("#3258 REQ_REQUOTE_MERCHANT_TECH_STATUS=%d", w2.Code)
	t.Logf("#3258 REQ_VIEW_MERCHANT_TECH=%d", viewVisible)
	t.Logf("#3258 REQ_PENDING_LIST_HAS_SITE=%d", pendingHasSite)
	t.Logf("#3258 REQ_CROSS_MERCHANT_COMPLETE_STATUS=%d", w5.Code)
	t.Logf("#3258 REQ_CROSS_MERCHANT_REQUOTE_STATUS=%d", w6.Code)
	t.Logf("#3258 REQ_REQUOTE_SITE_ATTRIBUTED=%d", quoteSiteAttributed)

	assert.Equal(t, http.StatusOK, w1.Code, "complete body=%s", w1.Body.String())
	assert.Equal(t, http.StatusOK, w2.Code, "requote body=%s", w2.Body.String())
	assert.Equal(t, 1, viewVisible)
	assert.Equal(t, 1, pendingHasSite)
	assert.Equal(t, http.StatusForbidden, w5.Code, "cross complete body=%s", w5.Body.String())
	assert.Equal(t, http.StatusForbidden, w6.Code, "cross requote body=%s", w6.Body.String())
	assert.Equal(t, 1, quoteSiteAttributed)
	// audit Round 2 N3：E5 仪器接手必须有运行断言（本商户 200 / 他商户 403）。
	assert.Equal(t, http.StatusOK, wTakeover.Code, "takeover body=%s", wTakeover.Body.String())
	assert.Equal(t, http.StatusForbidden, wTakeoverCross.Code, "cross takeover body=%s", wTakeoverCross.Body.String())
}
