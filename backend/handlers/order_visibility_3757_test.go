package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// #3757: merchant-direct staff (business_role=site_member, oid == tid == merchant
// root) must see the same orders in list and detail (merchant subtree = tenant),
// while site-level staff (oid != tid) stay isolated to their own org and empty
// oid stays fail-closed. Lists (GET /api/warehouse/orders) and detail/logs/
// agreement/merchant-list share applyOrderVisibilityScope.

type orderVisibility3757Env struct {
	tenantID      string
	siteOrgA      string
	siteOrgB      string
	otherTenantID string
	orderA        string
	orderB        string
	otherTenant   string
}

func doOrderVisibility3757(t *testing.T, router *gin.Engine, actor testutil.TestActor, method, path string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

func listIDs3757(t *testing.T, resp map[string]interface{}) []string {
	t.Helper()
	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "data object missing: %v", resp)
	rawList, ok := data["list"].([]interface{})
	require.True(t, ok, "list missing: %v", resp)
	ids := make([]string, 0, len(rawList))
	for _, item := range rawList {
		row, ok := item.(map[string]interface{})
		require.True(t, ok, "row shape unexpected: %v", item)
		id, _ := row["id"].(string)
		ids = append(ids, id)
	}
	return ids
}

func boolToken3757(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func strPtrOrderVisibility3757(s string) *string { return &s }

func setupOrderVisibility3757(t *testing.T) (*gin.Engine, orderVisibility3757Env) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	env := orderVisibility3757Env{
		tenantID:      uuid.NewString(),
		siteOrgA:      uuid.NewString(),
		siteOrgB:      uuid.NewString(),
		otherTenantID: uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, env.tenantID, env.otherTenantID)
	testfixtures.SeedSiteFK(t, db, uuid.NewString(), env.tenantID)
	testfixtures.SeedSiteFK(t, db, uuid.NewString(), env.otherTenantID)

	owner := models.User{
		ID: uuid.NewString(), IAMSub: "iam-sub-3757-owner", TenantID: env.tenantID, OrgID: env.siteOrgA,
		Username: "owner3757", Name: "顾客3757", Status: "active",
	}
	require.NoError(t, db.Create(&owner).Error)
	otherOwner := models.User{
		ID: uuid.NewString(), IAMSub: "iam-sub-3757-other-owner", TenantID: env.otherTenantID, OrgID: env.otherTenantID,
		Username: "otherowner3757", Name: "其他商户顾客3757", Status: "active",
	}
	require.NoError(t, db.Create(&otherOwner).Error)

	instA := models.Instrument{ID: uuid.NewString(), TenantID: env.tenantID, OrgID: &env.siteOrgA, SN: "SN-3757-A", StockStatus: "rented"}
	instB := models.Instrument{ID: uuid.NewString(), TenantID: env.tenantID, OrgID: &env.siteOrgB, SN: "SN-3757-B", StockStatus: "rented"}
	instOther := models.Instrument{ID: uuid.NewString(), TenantID: env.otherTenantID, OrgID: &env.otherTenantID, SN: "SN-3757-OTHER", StockStatus: "rented"}
	require.NoError(t, db.Create(&instA).Error)
	require.NoError(t, db.Create(&instB).Error)
	require.NoError(t, db.Create(&instOther).Error)

	start := "2026-12-01"
	end := "2026-12-31"
	invoiceAt := time.Now()
	mkOrder := func(tenantID, orgID, userID, instID, no string) string {
		id := uuid.NewString()
		order := models.Order{
			ID: id, TenantID: tenantID, OrgID: orgID, UserID: userID, InstrumentID: instID,
			Level: "standard", LeaseTerm: 1, MonthlyRent: models.FromYuan(100), Deposit: models.FromYuan(500),
			// Fail-closed settlement fixture: held deposit must be backed by cash paid.
			CashPaid: models.FromYuan(500),
			Status:   models.OrderStatusReserved, OrderNo: no, StartDate: &start, EndDate: &end,
			DepositCreditPath: models.DepositCreditPathPayscore,
			CreditState:       "approved",
			InvoiceApplied:    true,
			InvoiceAppliedAt:  &invoiceAt,
			PricingBreakdown:  strPtrOrderVisibility3757(`{"base_daily_rent":100,"rent_days":30,"tiers":[{"days_max":30,"discount_percent":0,"daily_rate":100}],"total_amount":3000}`),
		}
		testfixtures.SeedOrderParents(t, db, &order)
		require.NoError(t, db.Create(&order).Error)
		return id
	}
	env.orderA = mkOrder(env.tenantID, env.siteOrgA, owner.ID, instA.ID, "YL37570001")
	env.orderB = mkOrder(env.tenantID, env.siteOrgB, owner.ID, instB.ID, "YL37570002")
	env.otherTenant = mkOrder(env.otherTenantID, env.otherTenantID, otherOwner.ID, instOther.ID, "YL37570003")

	router := gin.New()
	router.GET("/api/warehouse/orders", NewWarehouseHandler().ListOrders)
	router.GET("/api/orders/:id", GetOrder)
	router.GET("/api/orders/:id/logs", GetOrderLogs)
	router.GET("/api/orders/:id/agreement", GetOrderAgreement)
	router.GET("/api/merchant/orders", ListMerchantOrders)
	return router, env
}

// TestOrderVisibility3757MerchantRoot covers R1: merchant-root staff sees both
// site orders in list, detail, logs, agreement and merchant list, and never the
// other tenant's order.
func TestOrderVisibility3757MerchantRoot(t *testing.T) {
	router, env := setupOrderVisibility3757(t)

	merchantRootStaff := testutil.TestActor{
		TenantID: env.tenantID, OrgID: env.tenantID,
		UserID: "iam-sub-3757-merchant", Role: "STAFF",
	}

	listCode, listResp := doOrderVisibility3757(t, router, merchantRootStaff, http.MethodGet, "/api/warehouse/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, listCode, "warehouse list: %v", listResp)
	listIDs := listIDs3757(t, listResp)
	hasA, hasB, hasOther := false, false, false
	for _, id := range listIDs {
		switch id {
		case env.orderA:
			hasA = true
		case env.orderB:
			hasB = true
		case env.otherTenant:
			hasOther = true
		}
	}
	listCount := len(listIDs)
	bothSites := hasA && hasB && !hasOther

	detailACode, detailAResp := doOrderVisibility3757(t, router, merchantRootStaff, http.MethodGet, "/api/orders/"+env.orderA)
	detailBCode, detailBResp := doOrderVisibility3757(t, router, merchantRootStaff, http.MethodGet, "/api/orders/"+env.orderB)
	otherDetailCode, _ := doOrderVisibility3757(t, router, merchantRootStaff, http.MethodGet, "/api/orders/"+env.otherTenant)
	logsCode, logsResp := doOrderVisibility3757(t, router, merchantRootStaff, http.MethodGet, "/api/orders/"+env.orderA+"/logs?page=1&pageSize=100")
	agreementCode, agreementResp := doOrderVisibility3757(t, router, merchantRootStaff, http.MethodGet, "/api/orders/"+env.orderA+"/agreement")
	merchantCode, merchantResp := doOrderVisibility3757(t, router, merchantRootStaff, http.MethodGet, "/api/merchant/orders?page=1&pageSize=20")
	merchantIDs := listIDs3757(t, merchantResp)
	merchantHasA, merchantHasB := false, false
	for _, id := range merchantIDs {
		if id == env.orderA {
			merchantHasA = true
		}
		if id == env.orderB {
			merchantHasB = true
		}
	}
	otherHidden := !hasOther && otherDetailCode == http.StatusNotFound

	t.Logf("MERCHANT_ROOT_LIST_COUNT=%d", listCount)
	t.Logf("MERCHANT_ROOT_LIST_HAS_BOTH_SITES=%d", boolToken3757(bothSites))
	t.Logf("MERCHANT_ROOT_DETAIL_A_OK=%d", boolToken3757(detailACode == http.StatusOK))
	t.Logf("MERCHANT_ROOT_DETAIL_B_OK=%d", boolToken3757(detailBCode == http.StatusOK))
	t.Logf("MERCHANT_ROOT_LOGS_OK=%d", boolToken3757(logsCode == http.StatusOK))
	t.Logf("MERCHANT_ROOT_AGREEMENT_OK=%d", boolToken3757(agreementCode == http.StatusOK))
	t.Logf("MERCHANT_ROOT_MERCHANT_LIST_COUNT=%d", len(merchantIDs))
	t.Logf("MERCHANT_ROOT_OTHER_TENANT_HIDDEN=%d", boolToken3757(otherHidden))

	require.True(t, bothSites, "warehouse list must contain orderA and orderB only: ids=%v", listIDs)
	require.Equal(t, http.StatusOK, detailACode, "detail A: %v", detailAResp)
	require.Equal(t, http.StatusOK, detailBCode, "detail B: %v", detailBResp)
	require.Equal(t, http.StatusOK, logsCode, "logs A: %v", logsResp)
	require.Equal(t, http.StatusOK, agreementCode, "agreement A: %v", agreementResp)
	require.Equal(t, http.StatusOK, merchantCode, "merchant list: %v", merchantResp)
	require.True(t, merchantHasA && merchantHasB, "merchant list must contain both orders: ids=%v", merchantIDs)
	require.True(t, otherHidden, "other tenant order must be hidden from list and detail (detail code=%d)", otherDetailCode)
}

// TestOrderVisibility3757SiteIsolationNegative covers R2: site-level staff stay
// scoped to their own org, empty oid fails closed, cross-tenant is 404, and
// merchant_admin keeps tenant-wide visibility.
func TestOrderVisibility3757SiteIsolationNegative(t *testing.T) {
	router, env := setupOrderVisibility3757(t)

	siteStaffA := testutil.TestActor{
		TenantID: env.tenantID, OrgID: env.siteOrgA,
		UserID: "iam-sub-3757-siteA", Role: "STAFF",
	}
	siteListCode, siteListResp := doOrderVisibility3757(t, router, siteStaffA, http.MethodGet, "/api/warehouse/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, siteListCode, "site list: %v", siteListResp)
	siteIDs := listIDs3757(t, siteListResp)
	siteHasOwn, siteHasOther := false, false
	for _, id := range siteIDs {
		if id == env.orderA {
			siteHasOwn = true
		}
		if id == env.orderB || id == env.otherTenant {
			siteHasOther = true
		}
	}
	siteDetailOwnCode, siteDetailOwnResp := doOrderVisibility3757(t, router, siteStaffA, http.MethodGet, "/api/orders/"+env.orderA)
	siteDetailCrossCode, _ := doOrderVisibility3757(t, router, siteStaffA, http.MethodGet, "/api/orders/"+env.orderB)
	siteLogsCrossCode, _ := doOrderVisibility3757(t, router, siteStaffA, http.MethodGet, "/api/orders/"+env.orderB+"/logs")
	siteAgreementCrossCode, _ := doOrderVisibility3757(t, router, siteStaffA, http.MethodGet, "/api/orders/"+env.orderB+"/agreement")

	emptyOrgStaff := testutil.TestActor{
		TenantID: env.tenantID, OrgID: "",
		UserID: "iam-sub-3757-siteA", Role: "STAFF",
	}
	emptyListCode, emptyListResp := doOrderVisibility3757(t, router, emptyOrgStaff, http.MethodGet, "/api/warehouse/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, emptyListCode, "empty org list: %v", emptyListResp)
	emptyListCount := len(listIDs3757(t, emptyListResp))
	emptyDetailCode, _ := doOrderVisibility3757(t, router, emptyOrgStaff, http.MethodGet, "/api/orders/"+env.orderA)

	otherTenantStaff := testutil.TestActor{
		TenantID: env.otherTenantID, OrgID: env.otherTenantID,
		UserID: "iam-sub-3757-other", Role: "STAFF",
	}
	crossTenantDetailCode, _ := doOrderVisibility3757(t, router, otherTenantStaff, http.MethodGet, "/api/orders/"+env.orderA)

	merchantAdmin := testutil.TestActor{
		TenantID: env.tenantID, OrgID: env.tenantID,
		UserID: "iam-sub-3757-admin", Role: "OWNER",
	}
	adminListCode, adminListResp := doOrderVisibility3757(t, router, merchantAdmin, http.MethodGet, "/api/warehouse/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, adminListCode, "admin list: %v", adminListResp)
	adminIDs := listIDs3757(t, adminListResp)
	adminHasA, adminHasB := false, false
	for _, id := range adminIDs {
		if id == env.orderA {
			adminHasA = true
		}
		if id == env.orderB {
			adminHasB = true
		}
	}
	adminDetailCode, adminDetailResp := doOrderVisibility3757(t, router, merchantAdmin, http.MethodGet, "/api/orders/"+env.orderB)

	siteListHidesOther := !siteHasOther
	siteDetailOwn := siteDetailOwnCode == http.StatusOK
	siteDetailCross := siteDetailCrossCode == http.StatusNotFound
	siteLogsCross := siteLogsCrossCode == http.StatusNotFound
	siteAgreementCross := siteAgreementCrossCode == http.StatusNotFound
	emptyDetail404 := emptyDetailCode == http.StatusNotFound
	crossTenant404 := crossTenantDetailCode == http.StatusNotFound
	merchantAdminUnchanged := adminHasA && adminHasB && adminDetailCode == http.StatusOK

	t.Logf("SITE_LIST_HAS_OWN_SITE=%d", boolToken3757(siteHasOwn))
	t.Logf("SITE_LIST_HIDES_OTHER_SITE=%d", boolToken3757(siteListHidesOther))
	t.Logf("SITE_DETAIL_OWN_OK=%d", boolToken3757(siteDetailOwn))
	t.Logf("SITE_DETAIL_CROSS_404=%d", boolToken3757(siteDetailCross))
	t.Logf("SITE_LOGS_CROSS_404=%d", boolToken3757(siteLogsCross))
	t.Logf("SITE_AGREEMENT_CROSS_404=%d", boolToken3757(siteAgreementCross))
	t.Logf("EMPTY_ORG_LIST_COUNT=%d", emptyListCount)
	t.Logf("EMPTY_ORG_DETAIL_404=%d", boolToken3757(emptyDetail404))
	t.Logf("CROSS_TENANT_DETAIL_404=%d", boolToken3757(crossTenant404))
	t.Logf("MERCHANT_ADMIN_UNCHANGED=%d", boolToken3757(merchantAdminUnchanged))

	require.True(t, siteHasOwn, "site list must contain its own order: ids=%v", siteIDs)
	require.True(t, siteListHidesOther, "site list must hide other sites: ids=%v", siteIDs)
	require.True(t, siteDetailOwn, "site detail own: %v", siteDetailOwnResp)
	require.True(t, siteDetailCross, "site detail cross must be 404")
	require.True(t, siteLogsCross, "site logs cross must be 404")
	require.True(t, siteAgreementCross, "site agreement cross must be 404")
	require.Equal(t, 0, emptyListCount, "empty org list must be fail-closed")
	require.True(t, emptyDetail404, "empty org detail must be 404")
	require.True(t, crossTenant404, "cross-tenant detail must be 404")
	require.True(t, merchantAdminUnchanged, "merchant_admin must stay tenant-wide (detail=%d)", adminDetailCode)
	require.NotEmpty(t, adminDetailResp)
}
