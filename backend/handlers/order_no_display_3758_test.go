package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

type orderNoDisplay3758Env struct {
	tenantID string
	orgID    string
	staffSub string
	custSub  string
	ownerID  string
	bizOrder string
	legacyID string
	bizNo    string
	bizUUID  string
	legacyNo string
}

func doOrderNoDisplay3758(t *testing.T, router *gin.Engine, actor testutil.TestActor, path string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func setupOrderNoDisplay3758(t *testing.T) (*gin.Engine, orderNoDisplay3758Env) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	env := orderNoDisplay3758Env{
		tenantID: uuid.NewString(),
		orgID:    uuid.NewString(),
		staffSub: "iam-sub-3758-staff",
		custSub:  "iam-sub-3758-customer",
		bizNo:    "YL20261222-004",
		legacyNo: "",
	}
	testfixtures.SeedTenantFK(t, db, env.tenantID)
	testfixtures.SeedSiteFK(t, db, uuid.NewString(), env.tenantID)

	staff := models.User{
		ID: uuid.NewString(), IAMSub: env.staffSub, TenantID: env.tenantID, OrgID: env.orgID,
		Username: "staff3758", Name: "网点员工3758", Status: "active", Role: "site_member",
	}
	require.NoError(t, db.Create(&staff).Error)

	owner := models.User{
		ID: uuid.NewString(), IAMSub: env.custSub, TenantID: env.tenantID, OrgID: env.orgID,
		Username: "cust3758", Name: "顾客3758", Status: "active",
	}
	require.NoError(t, db.Create(&owner).Error)
	env.ownerID = owner.ID

	inst := models.Instrument{ID: uuid.NewString(), TenantID: env.tenantID, OrgID: &env.orgID, SN: "SN-3758-A", StockStatus: "rented"}
	require.NoError(t, db.Create(&inst).Error)

	start := "2026-12-01"
	end := "2026-12-31"
	mkOrder := func(no string) string {
		id := uuid.NewString()
		order := models.Order{
			ID: id, TenantID: env.tenantID, OrgID: env.orgID, UserID: owner.ID, InstrumentID: inst.ID,
			Level: "standard", LeaseTerm: 1, MonthlyRent: models.FromYuan(100), Deposit: models.FromYuan(500),
			CashPaid: models.FromYuan(500), Status: "reserved", OrderNo: no, StartDate: &start, EndDate: &end,
		}
		testfixtures.SeedOrderParents(t, db, &order)
		require.NoError(t, db.Create(&order).Error)
		return id
	}
	env.bizOrder = mkOrder(env.bizNo)
	env.bizUUID = env.bizOrder
	env.legacyID = mkOrder(env.legacyNo)

	router := gin.New()
	router.GET("/api/merchant/orders", ListMerchantOrders)
	router.GET("/api/orders/:id", GetOrder)
	return router, env
}

func TestOrderNoDisplay3758(t *testing.T) {
	router, env := setupOrderNoDisplay3758(t)

	staff := testutil.TestActor{TenantID: env.tenantID, OrgID: env.orgID, UserID: env.staffSub, Role: "STAFF"}
	customer := testutil.TestActor{Role: "USER", UserID: env.custSub}

	t.Run("ListMerchantOrders", func(t *testing.T) {
		code, resp := doOrderNoDisplay3758(t, router, staff, "/api/merchant/orders?page=1&pageSize=20")
		require.Equal(t, http.StatusOK, code, "%v", resp)
		require.Equal(t, float64(20000), resp["code"], "%v", resp)
		data, ok := resp["data"].(map[string]interface{})
		require.True(t, ok, "data object missing: %v", resp)
		items, ok := data["list"].([]interface{})
		require.True(t, ok, "list missing: %v", data)
		rows := map[string]map[string]interface{}{}
		for _, it := range items {
			row, ok := it.(map[string]interface{})
			require.True(t, ok, "invalid row: %v", it)
			if id, ok := row["id"].(string); ok {
				rows[id] = row
			}
		}
		bizRow, ok := rows[env.bizOrder]
		require.True(t, ok, "business order row missing: %v", rows)
		legacyRow, ok := rows[env.legacyID]
		require.True(t, ok, "legacy order row missing: %v", rows)

		bizNo, ok := bizRow["order_no"].(string)
		require.True(t, ok, "business row missing order_no key: %v", bizRow)
		require.Equal(t, env.bizNo, bizNo)
		require.NotEqual(t, env.bizOrder, bizNo, "business order_no must not be filled with UUID")

		legacyNo, ok := legacyRow["order_no"].(string)
		require.True(t, ok, "legacy row missing order_no key: %v", legacyRow)
		require.Equal(t, "", legacyNo, "legacy order_no must be empty")
		require.NotEqual(t, env.legacyID, legacyNo, "legacy order_no must not be filled with UUID")
	})

	t.Run("GetOrder", func(t *testing.T) {
		code, resp := doOrderNoDisplay3758(t, router, staff, "/api/orders/"+env.bizOrder)
		require.Equal(t, http.StatusOK, code, "%v", resp)
		data, ok := resp["data"].(map[string]interface{})
		require.True(t, ok, "business detail data missing: %v", resp)
		bizNo, ok := data["order_no"].(string)
		require.True(t, ok, "business detail missing order_no key: %v", data)
		require.Equal(t, env.bizNo, bizNo)
		require.NotEqual(t, env.bizOrder, bizNo)

		code, resp = doOrderNoDisplay3758(t, router, staff, "/api/orders/"+env.legacyID)
		require.Equal(t, http.StatusOK, code, "%v", resp)
		legacyData, ok := resp["data"].(map[string]interface{})
		require.True(t, ok, "legacy detail data missing: %v", resp)
		legacyNo, ok := legacyData["order_no"].(string)
		require.True(t, ok, "legacy detail missing order_no key: %v", legacyData)
		require.Equal(t, "", legacyNo)
		require.NotEqual(t, env.legacyID, legacyNo)

		code, resp = doOrderNoDisplay3758(t, router, customer, "/api/orders/"+env.bizOrder)
		require.Equal(t, http.StatusOK, code, "%v", resp)
		customerData, ok := resp["data"].(map[string]interface{})
		require.True(t, ok, "customer detail data missing: %v", resp)
		customerNo, ok := customerData["order_no"].(string)
		require.True(t, ok, "customer detail missing order_no key: %v", customerData)
		require.Equal(t, env.bizNo, customerNo)
	})
}
