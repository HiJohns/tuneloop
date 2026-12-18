package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

func log3617Token(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("%s=%d", name, v)
}

func contains3617(list []string, want string) bool {
	for _, item := range list {
		if item == want {
			return true
		}
	}
	return false
}

// TestDamagePhotos3617_CustomerPanelScopedToOrder verifies #3617:
// ① InspectReturn binds the uploaded receiving photos to the order
// (object_type='order' + object_id=order.ID);
// ② the customer damage panel only shows this order's uploaded photos,
// excluding other orders' linked photos and unrelated historical photos;
// ③ legacy unlinked photos fall back only inside the report timestamp window,
// and a missing report never leaks instrument history.
func TestDamagePhotos3617_CustomerPanelScopedToOrder(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID := uuid.NewString()
	orgID := uuid.NewString()
	userID := uuid.NewString()
	staffID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedSiteFK(t, db, orgID, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)

	now := time.Now()
	instrument := models.Instrument{
		ID:            uuid.NewString(),
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-3617-A-" + uuid.NewString()[:8],
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	start := "2026-08-01"
	end := "2099-08-30"
	orderID := uuid.NewString()
	order := models.Order{
		ID:           orderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrument.ID,
		Status:       models.OrderStatusReturning,
		StartDate:    &start,
		EndDate:      &end,
		LeaseTerm:    30,
		Deposit:      models.FromYuan(500),
		CashPaid:     models.FromYuan(500),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	handler := NewWarehouseHandler()
	inspectRouter := gin.New()
	inspectRouter.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, staffID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	inspectRouter.PUT("/api/warehouse/orders/:id/return-inspect", handler.InspectReturn)

	body, _ := json.Marshal(map[string]interface{}{
		"instrument_sn": instrument.SN,
		"scan_time":     now.Format(time.RFC3339),
		"notes":         "3617 damaged case",
		"damage_amount": 200,
		"photos": []string{
			"/uploads/media/3617-new-a.webp",
			"/uploads/media/3617-new-b.webp",
		},
	})
	req := httptest.NewRequest(http.MethodPut, "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	inspectRouter.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)

	var report models.DamageReport
	require.NoError(t, db.Where("lease_id = ?", orderID).Order("created_at asc").First(&report).Error)

	var linked []models.InstrumentMedia
	require.NoError(t, db.Where("object_type = ? AND object_id = ? AND batch_type = ?", "order", orderID, "receiving").
		Order("sort_order asc, created_at asc").Find(&linked).Error)
	orderLinkOK := len(linked) == 2
	if orderLinkOK {
		for _, m := range linked {
			if m.ObjectType != "order" || m.ObjectID == nil || *m.ObjectID != orderID ||
				m.BatchType != "receiving" || m.IsDisplay {
				orderLinkOK = false
			}
		}
	}

	// Other order on the same instrument with its own linked receiving photo.
	otherOrderID := uuid.NewString()
	otherOrder := models.Order{
		ID:           otherOrderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrument.ID,
		Level:        "entry",
		LeaseTerm:    30,
		Status:       models.OrderStatusCompleted,
	}
	testfixtures.SeedOrderParents(t, db, &otherOrder)
	require.NoError(t, db.Create(&otherOrder).Error)
	require.NoError(t, db.Create(&models.InstrumentMedia{
		ID:           uuid.NewString(),
		TenantID:     tenantID,
		OrgID:        orgID,
		InstrumentID: &instrument.ID,
		ObjectType:   "order",
		ObjectID:     stringPtr(otherOrderID),
		BatchID:      uuid.NewString(),
		BatchType:    "receiving",
		FileName:     "other.jpg",
		FileType:     "image",
		StorageKey:   "/uploads/media/3617-other.webp",
		IsDisplay:    false,
		SortOrder:    0,
		CreatedAt:    report.CreatedAt,
	}).Error)
	// Unrelated historical receiving photo from 24h earlier (legacy, unlinked).
	require.NoError(t, db.Create(&models.InstrumentMedia{
		ID:           uuid.NewString(),
		TenantID:     tenantID,
		OrgID:        orgID,
		InstrumentID: &instrument.ID,
		BatchID:      uuid.NewString(),
		BatchType:    "receiving",
		FileName:     "old.jpg",
		FileType:     "image",
		StorageKey:   "/uploads/media/3617-old.webp",
		IsDisplay:    false,
		SortOrder:    0,
		CreatedAt:    report.CreatedAt.Add(-24 * time.Hour),
	}).Error)

	orderRouter := setupTestRouter(t, tenantID, userID)
	orderRouter.GET("/orders/:id", GetOrder)
	orderReq := httptest.NewRequest(http.MethodGet, "/orders/"+orderID, nil)
	orderW := httptest.NewRecorder()
	orderRouter.ServeHTTP(orderW, orderReq)
	require.Equal(t, http.StatusOK, orderW.Code)
	var orderResp struct {
		Data struct {
			Damage struct {
				Photos []string `json:"photos"`
			} `json:"damage"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(orderW.Body.Bytes(), &orderResp))
	photos := orderResp.Data.Damage.Photos

	currentOnly := len(photos) == 2 &&
		photos[0] == "/uploads/media/3617-new-a.webp" &&
		photos[1] == "/uploads/media/3617-new-b.webp"
	historyExcluded := !contains3617(photos, "/uploads/media/3617-old.webp")
	otherOrderExcluded := !contains3617(photos, "/uploads/media/3617-other.webp")

	// Legacy fallback sub-case: unlinked photos around the report timestamp.
	legacyInstrument := models.Instrument{
		ID:            uuid.NewString(),
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-3617-L-" + uuid.NewString()[:8],
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		StockStatus:   "available",
	}
	require.NoError(t, db.Create(&legacyInstrument).Error)
	legacyOrderID := uuid.NewString()
	legacyOrder := models.Order{
		ID:           legacyOrderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: legacyInstrument.ID,
		Status:       models.OrderStatusPendingDamageResponse,
		StartDate:    &start,
		EndDate:      &end,
		LeaseTerm:    30,
	}
	require.NoError(t, db.Create(&legacyOrder).Error)
	reportTime := now.Add(-2 * time.Hour)
	legacyReport := models.DamageReport{
		ID:                uuid.NewString(),
		TenantID:          tenantID,
		OrgID:             orgID,
		LeaseID:           legacyOrder.ID,
		InstrumentID:      legacyInstrument.ID,
		UserID:            userID,
		DamageAmount:      models.ToCentsPtr(float64Ptr(200)),
		DamageDescription: "legacy damage",
		Status:            "pending",
		CreatedAt:         reportTime,
		UpdatedAt:         reportTime,
	}
	require.NoError(t, db.Create(&legacyReport).Error)
	require.NoError(t, db.Create(&models.InstrumentMedia{
		ID:           uuid.NewString(),
		TenantID:     tenantID,
		OrgID:        orgID,
		InstrumentID: &legacyInstrument.ID,
		BatchID:      uuid.NewString(),
		BatchType:    "receiving",
		FileName:     "legacy-near.jpg",
		FileType:     "image",
		StorageKey:   "/uploads/media/3617-legacy-near.webp",
		IsDisplay:    false,
		SortOrder:    0,
		CreatedAt:    reportTime.Add(time.Second),
	}).Error)
	require.NoError(t, db.Create(&models.InstrumentMedia{
		ID:           uuid.NewString(),
		TenantID:     tenantID,
		OrgID:        orgID,
		InstrumentID: &legacyInstrument.ID,
		BatchID:      uuid.NewString(),
		BatchType:    "receiving",
		FileName:     "legacy-old.jpg",
		FileType:     "image",
		StorageKey:   "/uploads/media/3617-legacy-old.webp",
		IsDisplay:    false,
		SortOrder:    0,
		CreatedAt:    reportTime.Add(-24 * time.Hour),
	}).Error)

	legacyData, err := buildDamagePanelData(db, &legacyOrder, &legacyReport, nil, nil)
	if err != nil {
		t.Fatalf("buildDamagePanelData: %v", err)
	}
	legacyPhotos, _ := legacyData["photos"].([]string)
	legacyWindowOK := len(legacyPhotos) == 1 && legacyPhotos[0] == "/uploads/media/3617-legacy-near.webp"
	nilReportData, err := buildDamagePanelData(db, &legacyOrder, nil, nil, nil)
	if err != nil {
		t.Fatalf("buildDamagePanelData: %v", err)
	}
	nilReportPhotos, _ := nilReportData["photos"].([]string)
	legacyWindowOK = legacyWindowOK && len(nilReportPhotos) == 0

	log3617Token(t, "D3617_ORDER_LINK_OK", orderLinkOK)
	log3617Token(t, "D3617_CURRENT_ONLY", currentOnly)
	log3617Token(t, "D3617_HISTORY_EXCLUDED", historyExcluded)
	log3617Token(t, "D3617_OTHER_ORDER_EXCLUDED", otherOrderExcluded)
	log3617Token(t, "D3617_LEGACY_WINDOW_OK", legacyWindowOK)

	require.True(t, orderLinkOK, "InspectReturn must bind receiving photos to object_type='order' + object_id")
	require.True(t, currentOnly, "damage.photos must be exactly this order's uploaded photos, got %v", photos)
	require.True(t, historyExcluded, "historical unlinked receiving photo must not leak")
	require.True(t, otherOrderExcluded, "other order's linked receiving photo must not leak")
	require.True(t, legacyWindowOK, "legacy fallback must be limited to the report window and nil report must be empty")
}

// TestDamagePhotos3617_ActivityLogPerOrder verifies #3617:
// employee activity log shows the order's photos for returning/receiving
// transitions, isolates linked media per order, keeps depositor close events
// free of receiving media, falls back only ±1h for legacy rows, and never
// double-prefixes /uploads/media/ URLs.
func TestDamagePhotos3617_ActivityLogPerOrder(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)

	instrument := models.Instrument{
		ID:          uuid.NewString(),
		TenantID:    tenantID,
		OrgID:       &orgID,
		SN:          "SN-3617-ACT-" + uuid.NewString()[:8],
		StockStatus: "available",
	}
	require.NoError(t, db.Create(&instrument).Error)

	mkOrder := func(status, startDate string) models.Order {
		o := models.Order{
			ID:           uuid.NewString(),
			TenantID:     tenantID,
			OrgID:        orgID,
			UserID:       userID,
			InstrumentID: instrument.ID,
			Level:        "entry",
			LeaseTerm:    30,
			Status:       status,
			StartDate:    &startDate,
		}
		testfixtures.SeedOrderParents(t, db, &o)
		require.NoError(t, db.Create(&o).Error)
		return o
	}
	addHistory := func(orderID, from, to string, changedAt time.Time) {
		require.NoError(t, db.Create(&models.OrderStatusHistory{
			ID:         uuid.NewString(),
			TenantID:   tenantID,
			OrderID:    orderID,
			StatusFrom: from,
			StatusTo:   to,
			ChangedAt:  changedAt,
		}).Error)
	}
	addMedia := func(orderID *string, batchType, key string, sortOrder int, createdAt time.Time) {
		media := models.InstrumentMedia{
			ID:           uuid.NewString(),
			TenantID:     tenantID,
			OrgID:        orgID,
			InstrumentID: &instrument.ID,
			BatchID:      uuid.NewString(),
			BatchType:    batchType,
			FileName:     key,
			FileType:     "image",
			StorageKey:   key,
			IsDisplay:    false,
			SortOrder:    sortOrder,
			CreatedAt:    createdAt,
		}
		if orderID != nil {
			media.ObjectType = "order"
			media.ObjectID = orderID
		}
		require.NoError(t, db.Create(&media).Error)
	}

	now := time.Now()
	orderA := mkOrder(models.OrderStatusCompleted, "2026-01-01")
	orderB := mkOrder(models.OrderStatusCompleted, "2026-02-01")
	orderC := mkOrder(models.OrderStatusPendingDamageResponse, "2026-03-01")
	orderD := mkOrder(models.OrderStatusCompleted, "2026-04-01")

	tA1 := now.Add(-10 * time.Hour)
	tA2 := now.Add(-9 * time.Hour)
	tA3 := now.Add(-8 * time.Hour)
	tB := now.Add(-6 * time.Hour)
	tC := now.Add(-3 * time.Hour)

	addHistory(orderA.ID, "in_lease", "returning", tA1)
	addHistory(orderA.ID, "returning", "pending_damage_response", tA2)
	addHistory(orderA.ID, "deposit_refunding", "completed", tA3)
	addMedia(&orderA.ID, "returning", "/uploads/media/3617-ret-a.webp", 0, tA1)
	addMedia(&orderA.ID, "receiving", "/uploads/media/3617-recv-a.webp", 0, tA2)
	addMedia(&orderA.ID, "receiving", "/uploads/media/3617-recv-a2.webp", 1, tA2.Add(time.Second))

	addHistory(orderB.ID, "returning", "completed", tB)
	addMedia(&orderB.ID, "receiving", "/uploads/media/3617-recv-b.webp", 0, tB)

	addHistory(orderC.ID, "returning", "pending_damage_response", tC)
	addMedia(nil, "receiving", "/uploads/media/3617-legacy-near.webp", 0, tC.Add(30*time.Second))
	addMedia(nil, "receiving", "/uploads/media/3617-legacy-old.webp", 0, tC.Add(-24*time.Hour))

	// Cross-order negative: linked receiving photo on a different order.
	addMedia(&orderD.ID, "receiving", "/uploads/media/3617-other-order.webp", 0, tA2)

	actor := testutil.TestActor{TenantID: tenantID, OrgID: orgID, UserID: userID, Role: "OWNER"}
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.GET("/instruments/:id/activity-log", GetInstrumentActivityLog)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/instruments/"+instrument.ID+"/activity-log", nil))
	require.Equal(t, http.StatusOK, w.Code)

	type mediaResp struct {
		URL       string `json:"url"`
		BatchType string `json:"batch_type"`
		FileType  string `json:"file_type"`
	}
	type eventResp struct {
		StatusKey string      `json:"status_key"`
		Media     []mediaResp `json:"media"`
	}
	var resp struct {
		Data struct {
			Sessions []struct {
				OrderID string      `json:"order_id"`
				Events  []eventResp `json:"events"`
			} `json:"sessions"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))

	mediaFor := func(orderID, statusKey string) []mediaResp {
		for _, s := range resp.Data.Sessions {
			if s.OrderID != orderID {
				continue
			}
			for _, e := range s.Events {
				if e.StatusKey == statusKey {
					return e.Media
				}
			}
		}
		// fall back by normalized spacing of status key
		for _, s := range resp.Data.Sessions {
			if s.OrderID != orderID {
				continue
			}
			for _, e := range s.Events {
				if e.StatusKey == statusKey {
					return e.Media
				}
			}
		}
		return nil
	}
	urlsOf := func(items []mediaResp) []string {
		out := make([]string, 0, len(items))
		for _, it := range items {
			out = append(out, it.URL)
		}
		return out
	}

	aRet := urlsOf(mediaFor(orderA.ID, "in_lease → returning"))
	aInspect := urlsOf(mediaFor(orderA.ID, "returning → pending_damage_response"))
	aClose := urlsOf(mediaFor(orderA.ID, "deposit_refunding → completed"))
	bClose := urlsOf(mediaFor(orderB.ID, "returning → completed"))
	cInspect := urlsOf(mediaFor(orderC.ID, "returning → pending_damage_response"))

	returnPhotos := len(aRet) == 1 && aRet[0] == "/uploads/media/3617-ret-a.webp"
	inspectPhotos := len(aInspect) == 2 &&
		contains3617(aInspect, "/uploads/media/3617-recv-a.webp") &&
		contains3617(aInspect, "/uploads/media/3617-recv-a2.webp")
	goodInspectPhotos := len(bClose) == 1 && bClose[0] == "/uploads/media/3617-recv-b.webp"
	closureNoReceiving := len(aClose) == 0
	legacyFallbackOK := len(cInspect) == 1 && cInspect[0] == "/uploads/media/3617-legacy-near.webp"

	crossExcluded := true
	for _, s := range resp.Data.Sessions {
		if s.OrderID != orderA.ID {
			continue
		}
		for _, e := range s.Events {
			for _, u := range urlsOf(e.Media) {
				if contains3617([]string{u}, "/uploads/media/3617-other-order.webp") ||
					contains3617([]string{u}, "/uploads/media/3617-recv-b.webp") ||
					contains3617([]string{u}, "/uploads/media/3617-legacy-old.webp") ||
					contains3617([]string{u}, "/uploads/media//uploads/media/3617-other-order.webp") {
					crossExcluded = false
				}
			}
		}
	}
	urlNormalized := true
	for _, s := range resp.Data.Sessions {
		for _, e := range s.Events {
			for _, u := range urlsOf(e.Media) {
				if u != "/uploads/media/3617-ret-a.webp" &&
					u != "/uploads/media/3617-recv-a.webp" &&
					u != "/uploads/media/3617-recv-a2.webp" &&
					u != "/uploads/media/3617-recv-b.webp" &&
					u != "/uploads/media/3617-legacy-near.webp" {
					urlNormalized = false
				}
			}
		}
	}

	log3617Token(t, "A3617_RETURN_PHOTOS", returnPhotos)
	log3617Token(t, "A3617_INSPECT_PHOTOS", inspectPhotos)
	log3617Token(t, "A3617_GOOD_INSPECT_PHOTOS", goodInspectPhotos)
	log3617Token(t, "A3617_CROSS_ORDER_EXCLUDED", crossExcluded)
	log3617Token(t, "A3617_CLOSURE_NO_RECEIVING", closureNoReceiving)
	log3617Token(t, "A3617_LEGACY_FALLBACK_OK", legacyFallbackOK)
	log3617Token(t, "A3617_URL_NORMALIZED", urlNormalized)

	require.True(t, returnPhotos, "return event must show its returning photo, got %v", aRet)
	require.True(t, inspectPhotos, "damage inspect event must show exactly this order's receiving photos, got %v", aInspect)
	require.True(t, goodInspectPhotos, "good inspect event must show its receiving photo, got %v", bClose)
	require.True(t, crossExcluded, "other order / historic media must not appear on order A events")
	require.True(t, closureNoReceiving, "deposit_refunding → completed must not attach receiving media, got %v", aClose)
	require.True(t, legacyFallbackOK, "legacy ±1h fallback must show near photo only, got %v", cInspect)
	require.True(t, urlNormalized, "activity media URLs must have a single /uploads/media/ prefix")
}
