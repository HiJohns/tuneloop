package handlers

// #3568: inventory monitoring access boundary (backend handlers).
//
// Verifies with a real test DB that:
//   - list/detail price fields are omitted for site_member even with a stale
//     instrument:delete cus_perm bit, and present for managers;
//   - non-manager price writes are rejected 403/40300 without touching the DB;
//   - non-manager profile edits still succeed and preserve existing prices;
//   - export price columns are trimmed by business role;
//   - manager writes persist price fields.
//
// Contract tokens are printed as KEY=VALUE lines for scripts/verify-3568.sh.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"github.com/xuri/excelize/v2"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func boolInt3568(b bool) int {
	if b {
		return 1
	}
	return 0
}

func token3568(name string, v int) {
	fmt.Printf("%s=%d\n", name, v)
}

type inventoryFixture3568 struct {
	tenantID       string
	siteOrg        string
	categoryID     string
	levelID        string
	siteInstID     string
	merchantInstID string
	siteSN         string
	merchantSN     string
}

func seedInventory3568(t *testing.T) inventoryFixture3568 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}
	testutil.SetDB(t, db)

	fx := inventoryFixture3568{
		tenantID:   uuid.NewString(),
		siteOrg:    uuid.NewString(),
		categoryID: uuid.NewString(),
		siteSN:     "SN3568-SITE",
		merchantSN: "SN3568-MERCHANT",
	}
	testfixtures.SeedTenantFK(t, db, fx.tenantID)

	require.NoError(t, db.Create(&models.Category{
		ID: fx.categoryID, TenantID: fx.tenantID, Name: "Piano3568", Level: 1, Visible: true, Sort: 1,
	}).Error)

	level := models.InstrumentLevel{ID: uuid.New(), Caption: "L3568", Code: "l3568"}
	require.NoError(t, db.Create(&level).Error)
	fx.levelID = level.ID.String()

	now := time.Now()
	mk := func(sn, orgID string) string {
		id := uuid.NewString()
		org := orgID
		cat := fx.categoryID
		rate := models.Cents(1000)
		total := models.Cents(100000)
		deposit := models.Cents(50000)
		require.NoError(t, db.Create(&models.Instrument{
			ID:             id,
			TenantID:       fx.tenantID,
			OrgID:          &org,
			CategoryID:     &cat,
			CategoryName:   "Piano3568",
			SN:             sn,
			StockStatus:    models.StockStatusAvailable,
			Images:         "[]",
			Specifications: `[{"stock":2}]`,
			Pricing:        `{"daily_rent":10,"overdue_daily_fee":5,"deposit":500}`,
			BaseDailyRate:  &rate,
			TotalPrice:     &total,
			Deposit:        &deposit,
			CreatedAt:      now,
			UpdatedAt:      now,
		}).Error)
		return id
	}
	fx.siteInstID = mk(fx.siteSN, fx.siteOrg)
	fx.merchantInstID = mk(fx.merchantSN, fx.tenantID)
	return fx
}

func actorRouter3568(actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Set("tenant_id", actor.TenantID)
		c.Set("user_id", actor.UserID)
		c.Set("org_id", actor.OrgID)
		c.Next()
	})
	register(r)
	return r
}

func listRows3568(t *testing.T, actor testutil.TestActor) map[string]map[string]interface{} {
	t.Helper()
	r := actorRouter3568(actor, func(r *gin.Engine) {
		r.GET("/instruments", GetInstruments)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/instruments?pageSize=100", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	rows := map[string]map[string]interface{}{}
	for _, row := range resp.Data.List {
		if sn, ok := row["sn"].(string); ok {
			rows[sn] = row
		}
	}
	return rows
}

func detailData3568(t *testing.T, actor testutil.TestActor, id string) (int, map[string]interface{}) {
	t.Helper()
	r := actorRouter3568(actor, func(r *gin.Engine) {
		r.GET("/instruments/:id", GetInstrumentByID)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/instruments/"+id, nil))
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp.Data
}

func exportHeaders3568(t *testing.T, actor testutil.TestActor) []string {
	t.Helper()
	r := actorRouter3568(actor, func(r *gin.Engine) {
		r.GET("/instruments/export", ExportInstruments)
	})
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/instruments/export?fields=sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status", nil)
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	f, err := excelize.OpenReader(bytes.NewReader(w.Body.Bytes()))
	require.NoError(t, err)
	defer func() { _ = f.Close() }()
	sheet := f.GetSheetName(f.GetActiveSheetIndex())
	matrix, err := f.GetRows(sheet)
	require.NoError(t, err)
	require.NotEmpty(t, matrix)
	return matrix[0]
}

func containsHeader3568(headers []string, want string) bool {
	for _, h := range headers {
		if h == want {
			return true
		}
	}
	return false
}

// TestInventoryAccess3568 covers list/detail/export/write authorization.
func TestInventoryAccess3568(t *testing.T) {
	prevRegistry := middleware.PermissionRegistry
	middleware.PermissionRegistry = services.NewPermissionRegistry()
	defer func() { middleware.PermissionRegistry = prevRegistry }()
	deleteBit := middleware.PermissionRegistry.GetCusPermBit("instrument:delete")
	require.GreaterOrEqual(t, deleteBit, 0)
	staleDeleteMask := int64(1) << deleteBit

	fx := seedInventory3568(t)

	// Staff carries the old instrument:delete bit on purpose (stale relation/token).
	staff := testutil.MakeSiteMember(fx.tenantID, fx.siteOrg, uuid.NewString())
	staff.CusPerm = staleDeleteMask
	siteAdmin := testutil.MakeSiteAdmin(fx.tenantID, fx.siteOrg, uuid.NewString())
	merchantAdmin := testutil.TestActor{
		TenantID: fx.tenantID,
		OrgID:    fx.tenantID,
		UserID:   uuid.NewString(),
		Role:     "OWNER",
	}

	priceListKeys := []string{"base_daily_rate", "pricing", "resolved_daily_rate", "deposit", "deposit_reduced", "overdue_daily_fee"}

	// ---- R2 list: staff omits six price keys; managers include them.
	staffRows := listRows3568(t, staff)
	staffRow := staffRows[fx.siteSN]
	require.NotNil(t, staffRow, "staff should see the site instrument (non-price data)")
	staffPriceAbsent := true
	for _, key := range priceListKeys {
		if _, exists := staffRow[key]; exists {
			staffPriceAbsent = false
		}
	}
	staffNonPricePresent := false
	if staffRow != nil {
		_, hasSN := staffRow["sn"]
		_, hasCategory := staffRow["category_name"]
		_, hasStatus := staffRow["status"]
		_, hasStock := staffRow["stock"]
		staffNonPricePresent = hasSN && hasCategory && hasStatus && hasStock
	}
	specsJSON, _ := json.Marshal(staffRow["specifications"])
	specsNoPriceLeak := !strings.Contains(string(specsJSON), "daily_rent") && !strings.Contains(string(specsJSON), "overdue_daily_fee")

	siteAdminRows := listRows3568(t, siteAdmin)
	siteAdminRow := siteAdminRows[fx.siteSN]
	require.NotNil(t, siteAdminRow)
	adminListPresent := true
	for _, key := range priceListKeys {
		if _, exists := siteAdminRow[key]; !exists {
			adminListPresent = false
		}
	}
	merchantAdminRows := listRows3568(t, merchantAdmin)
	merchantRow := merchantAdminRows[fx.merchantSN]
	require.NotNil(t, merchantRow)
	merchantListPresent := true
	for _, key := range priceListKeys {
		if _, exists := merchantRow[key]; !exists {
			merchantListPresent = false
		}
	}
	adminListPresent = adminListPresent && merchantListPresent

	token3568("STAFF_LIST_PRICE_FIELDS_ABSENT", boolInt3568(staffPriceAbsent && specsNoPriceLeak))
	token3568("STAFF_LIST_NONPRICE_FIELDS_PRESENT", boolInt3568(staffNonPricePresent))
	token3568("ADMIN_LIST_PRICE_FIELDS_PRESENT", boolInt3568(adminListPresent))
	require.True(t, staffPriceAbsent && specsNoPriceLeak, "staff list must not leak price fields (incl via specs)")
	require.True(t, staffNonPricePresent, "staff list must keep non-price fields")
	require.True(t, adminListPresent, "managers must still see list price fields")

	// ---- R2 detail: staff omits base_daily_rate/total_price/pricing; managers keep them.
	staffDetailCode, staffDetail := detailData3568(t, staff, fx.siteInstID)
	require.Equal(t, http.StatusOK, staffDetailCode)
	staffDetailAbsent := true
	for _, key := range []string{"base_daily_rate", "total_price", "pricing"} {
		if _, exists := staffDetail[key]; exists {
			staffDetailAbsent = false
		}
	}
	adminDetailCode, adminDetail := detailData3568(t, siteAdmin, fx.siteInstID)
	require.Equal(t, http.StatusOK, adminDetailCode)
	adminDetailPresent := true
	for _, key := range []string{"base_daily_rate", "total_price", "pricing"} {
		if _, exists := adminDetail[key]; !exists {
			adminDetailPresent = false
		}
	}
	token3568("STAFF_DETAIL_PRICE_FIELDS_ABSENT", boolInt3568(staffDetailAbsent))
	token3568("ADMIN_DETAIL_PRICE_FIELDS_PRESENT", boolInt3568(adminDetailPresent))
	require.True(t, staffDetailAbsent)
	require.True(t, adminDetailPresent)

	// ---- R2 write: staff with any price field gets 403/40300 and zero writes.
	db := testfixtures.GetTestDB(t)
	var before models.Instrument
	require.NoError(t, db.First(&before, "id = ?", fx.siteInstID).Error)

	staffRouter := actorRouter3568(staff, func(r *gin.Engine) {
		r.POST("/instruments", CreateInstrument)
		r.PUT("/instruments/:id", UpdateInstrument)
	})
	var staffCreateBefore int64
	db.Model(&models.Instrument{}).Where("sn = ?", "SN3568-STAFF-PRICE").Count(&staffCreateBefore)

	createPriceBody := `{"level_id":"` + fx.levelID + `","category_id":"` + fx.categoryID + `","sn":"SN3568-STAFF-PRICE","base_daily_rate":123}`
	wCreatePrice := httptest.NewRecorder()
	staffRouter.ServeHTTP(wCreatePrice, httptest.NewRequest(http.MethodPost, "/instruments", strings.NewReader(createPriceBody)))
	var createPriceResp struct {
		Code int `json:"code"`
	}
	_ = json.Unmarshal(wCreatePrice.Body.Bytes(), &createPriceResp)

	putPriceBody := `{"pricing":{"daily_rent":999},"deposit":999}`
	wPutPrice := httptest.NewRecorder()
	staffRouter.ServeHTTP(wPutPrice, httptest.NewRequest(http.MethodPut, "/instruments/"+fx.siteInstID, strings.NewReader(putPriceBody)))
	var putPriceResp struct {
		Code int `json:"code"`
	}
	_ = json.Unmarshal(wPutPrice.Body.Bytes(), &putPriceResp)

	var afterRejected models.Instrument
	require.NoError(t, db.First(&afterRejected, "id = ?", fx.siteInstID).Error)
	var staffCreatesAfter int64
	db.Model(&models.Instrument{}).Where("sn = ?", "SN3568-STAFF-PRICE").Count(&staffCreatesAfter)
	staffPriceRejected := wCreatePrice.Code == http.StatusForbidden &&
		wPutPrice.Code == http.StatusForbidden &&
		createPriceResp.Code == 40300 && putPriceResp.Code == 40300 &&
		staffCreatesAfter == staffCreateBefore &&
		afterRejected.Pricing == before.Pricing &&
		afterRejected.BaseDailyRate != nil && before.BaseDailyRate != nil &&
		*afterRejected.BaseDailyRate == *before.BaseDailyRate &&
		afterRejected.Deposit != nil && before.Deposit != nil &&
		*afterRejected.Deposit == *before.Deposit
	token3568("STAFF_PRICE_WRITE_REJECTED", boolInt3568(staffPriceRejected))
	require.True(t, staffPriceRejected, "staff price write must be rejected with 40300 and zero DB change")

	// Staff profile edit without price fields succeeds and preserves existing prices.
	wEdit := httptest.NewRecorder()
	staffRouter.ServeHTTP(wEdit, httptest.NewRequest(http.MethodPut, "/instruments/"+fx.siteInstID, strings.NewReader(`{"description":"staff-profile-edit-3568"}`)))
	require.Equal(t, http.StatusOK, wEdit.Code, wEdit.Body.String())
	var afterProfileEdit models.Instrument
	require.NoError(t, db.First(&afterProfileEdit, "id = ?", fx.siteInstID).Error)
	require.Equal(t, "staff-profile-edit-3568", afterProfileEdit.Description)
	require.Equal(t, before.Pricing, afterProfileEdit.Pricing)
	require.NotNil(t, afterProfileEdit.BaseDailyRate)
	require.NotNil(t, before.BaseDailyRate)
	require.Equal(t, *before.BaseDailyRate, *afterProfileEdit.BaseDailyRate)

	// Staff create without price fields is allowed (201) and stores no price.
	wCreatePlain := httptest.NewRecorder()
	plainBody := `{"level_id":"` + fx.levelID + `","category_id":"` + fx.categoryID + `","sn":"SN3568-STAFF-PLAIN"}`
	staffRouter.ServeHTTP(wCreatePlain, httptest.NewRequest(http.MethodPost, "/instruments", strings.NewReader(plainBody)))
	require.Equal(t, http.StatusCreated, wCreatePlain.Code, wCreatePlain.Body.String())
	var plain models.Instrument
	require.NoError(t, db.Where("sn = ?", "SN3568-STAFF-PLAIN").First(&plain).Error)
	require.True(t, plain.BaseDailyRate == nil && plain.TotalPrice == nil && plain.DepositReduced == nil && (plain.Deposit == nil || *plain.Deposit == 0) && plain.Pricing == "{}", "staff create without price must not store price fields")

	// Manager write with price fields is allowed (200) and persists.
	adminRouter := actorRouter3568(siteAdmin, func(r *gin.Engine) {
		r.PUT("/instruments/:id", UpdateInstrument)
	})
	wAdminWrite := httptest.NewRecorder()
	adminBody := `{"base_daily_rate":20,"total_price":200,"deposit":50}`
	adminRouter.ServeHTTP(wAdminWrite, httptest.NewRequest(http.MethodPut, "/instruments/"+fx.siteInstID, strings.NewReader(adminBody)))
	require.Equal(t, http.StatusOK, wAdminWrite.Code, wAdminWrite.Body.String())
	var afterAdmin models.Instrument
	require.NoError(t, db.First(&afterAdmin, "id = ?", fx.siteInstID).Error)
	adminWriteAllowed := afterAdmin.BaseDailyRate != nil && *afterAdmin.BaseDailyRate == models.Cents(2000) &&
		afterAdmin.TotalPrice != nil && *afterAdmin.TotalPrice == models.Cents(20000) &&
		afterAdmin.Deposit != nil && *afterAdmin.Deposit == models.Cents(5000)
	token3568("ADMIN_PRICE_WRITE_ALLOWED", boolInt3568(adminWriteAllowed))
	require.True(t, adminWriteAllowed, "manager price write must persist")

	// ---- R2 export: staff (stale delete bit) trims price columns; admin keeps them.
	priceHeaders := []string{"日租金", "押金", "逾期租金"}
	hasAnyPrice := func(headers []string) bool {
		for _, h := range priceHeaders {
			if containsHeader3568(headers, h) {
				return true
			}
		}
		return false
	}
	staffHeaders := exportHeaders3568(t, staff)
	adminHeaders := exportHeaders3568(t, siteAdmin)
	staffTrimmed := !hasAnyPrice(staffHeaders)
	adminKept := hasAnyPrice(adminHeaders)
	token3568("STAFF_EXPORT_PRICE_TRIMMED", boolInt3568(staffTrimmed))
	token3568("ADMIN_EXPORT_PRICE_KEPT", boolInt3568(adminKept))
	require.True(t, staffTrimmed, "staff export must trim price columns (headers=%v)", staffHeaders)
	require.True(t, adminKept, "manager export must keep price columns (headers=%v)", adminHeaders)

	// Old delete bit is inert: the same staff identity with/without the bit gets
	// identical authorization outcomes.
	staffWithoutBit := testutil.MakeSiteMember(fx.tenantID, fx.siteOrg, uuid.NewString())
	staffWithoutBit.CusPerm = 0
	withoutBitRows := listRows3568(t, staffWithoutBit)
	withoutBitRow := withoutBitRows[fx.siteSN]
	withoutBitAbsent := withoutBitRow != nil
	for _, key := range priceListKeys {
		if _, exists := withoutBitRow[key]; exists {
			withoutBitAbsent = false
		}
	}
	staleBitInert := staffPriceAbsent && staffDetailAbsent && staffTrimmed && staffPriceRejected && withoutBitAbsent
	token3568("STAFF_STALE_DELETE_BIT_INERT", boolInt3568(staleBitInert))
	require.True(t, staleBitInert)
}
