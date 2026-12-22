package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

func TestListWarehouseOrders(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	order := models.Order{
		ID: uuid.New().String(), TenantID: tenantID, UserID: uuid.New().String(),
		InstrumentID: uuid.New().String(), OrgID: uuid.New().String(), Status: models.OrderStatusShipped,
	}
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	db.Create(&order)
	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/warehouse/orders", handler.ListOrders)

	req := httptest.NewRequest("GET", "/api/warehouse/orders", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var response struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	require.NoError(t, err)
	assert.Equal(t, 20000, response.Code)
	assert.Greater(t, len(response.Data.List), 0)
}

func TestListWarehouseOrdersStatusCSV(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	seeds := []struct {
		id     string
		status string
	}{
		{"00000000-0000-4000-8000-000000000001", models.OrderStatusPaid},
		{"00000000-0000-4000-8000-000000000002", models.OrderStatusPendingShipment},
		{"00000000-0000-4000-8000-000000000003", models.OrderStatusPaid},
		{"00000000-0000-4000-8000-000000000004", models.OrderStatusPendingShipment},
		{"00000000-0000-4000-8000-000000000005", models.OrderStatusDamageAppealing},
		{"00000000-0000-4000-8000-000000000006", models.OrderStatusCompleted},
		{"00000000-0000-4000-8000-000000000007", models.OrderStatusCancelled},
		{"00000000-0000-4000-8000-000000000008", models.OrderStatusCompleted},
		{"00000000-0000-4000-8000-000000000009", models.OrderStatusCancelled},
	}
	for _, seed := range seeds {
		order := models.Order{
			ID: seed.id, TenantID: tenantID, UserID: uuid.New().String(),
			InstrumentID: uuid.New().String(), OrgID: tenantID, Status: seed.status,
		}
		testfixtures.SeedOrderParents(t, db, &order)
		require.NoError(t, db.Create(&order).Error)
	}
	// Force identical updated_at so ordering must fall back to the id DESC tiebreaker.
	sameTime := time.Date(2026, 11, 1, 10, 0, 0, 0, time.UTC)
	require.NoError(t, db.Model(&models.Order{}).
		Where("tenant_id = ?", tenantID).
		UpdateColumn("updated_at", sameTime).Error)

	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/warehouse/orders", handler.ListOrders)

	type orderRow struct {
		ID     string `json:"id"`
		Status string `json:"status"`
	}
	type listResponse struct {
		Code int `json:"code"`
		Data struct {
			List     []orderRow `json:"list"`
			Total    int64      `json:"total"`
			Page     int        `json:"page"`
			PageSize int        `json:"pageSize"`
		} `json:"data"`
	}
	doGet := func(rawQuery string) listResponse {
		req := httptest.NewRequest("GET", "/api/warehouse/orders"+rawQuery, nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		assert.Equal(t, http.StatusOK, w.Code)
		var resp listResponse
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		assert.Equal(t, 20000, resp.Code)
		return resp
	}

	// Unfiltered total is the whole seeded set (9) so we can prove total is filtered below.
	all := doGet("")
	assert.Equal(t, int64(len(seeds)), all.Data.Total)

	// Multi-status filtering, page 1/page 2, same updated_at -> id DESC tiebreaker.
	page1 := doGet("?status=paid,pending_shipment&page=1&pageSize=1")
	require.Equal(t, int64(4), page1.Data.Total)
	require.Len(t, page1.Data.List, 1)
	assert.Equal(t, "00000000-0000-4000-8000-000000000004", page1.Data.List[0].ID)
	assert.Contains(t, []string{models.OrderStatusPaid, models.OrderStatusPendingShipment}, page1.Data.List[0].Status)

	page2 := doGet("?status=paid,pending_shipment&page=2&pageSize=1")
	require.Equal(t, int64(4), page2.Data.Total)
	require.Len(t, page2.Data.List, 1)
	assert.Equal(t, "00000000-0000-4000-8000-000000000003", page2.Data.List[0].ID)
	assert.NotEqual(t, page1.Data.List[0].ID, page2.Data.List[0].ID)
	assert.Greater(t, page1.Data.List[0].ID, page2.Data.List[0].ID)

	// Leading/trailing spaces and empty fragments are ignored.
	trimmed := doGet("?status=%20paid%20,pending_shipment,")
	require.Equal(t, int64(4), trimmed.Data.Total)
	require.Len(t, trimmed.Data.List, 4)
	for _, row := range trimmed.Data.List {
		assert.Contains(t, []string{models.OrderStatusPaid, models.OrderStatusPendingShipment}, row.Status)
	}

	// All-blank status fragments behave like no filter.
	blank := doGet("?status=%20,%20")
	assert.Equal(t, int64(len(seeds)), blank.Data.Total)

	// Single-value compatibility.
	paidOnly := doGet("?status=paid")
	require.Equal(t, int64(2), paidOnly.Data.Total)
	require.Len(t, paidOnly.Data.List, 2)
	for _, row := range paidOnly.Data.List {
		assert.Equal(t, models.OrderStatusPaid, row.Status)
	}

	// Negative case: completed,cancelled must not leak paid/pending_shipment rows.
	terminal := doGet("?status=completed,cancelled")
	require.Equal(t, int64(4), terminal.Data.Total)
	require.Len(t, terminal.Data.List, 4)
	for _, row := range terminal.Data.List {
		assert.Contains(t, []string{models.OrderStatusCompleted, models.OrderStatusCancelled}, row.Status)
		assert.NotEqual(t, models.OrderStatusPaid, row.Status)
		assert.NotEqual(t, models.OrderStatusPendingShipment, row.Status)
	}
}

func TestUpdateShipping(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	orderID := uuid.New().String()
	order := models.Order{
		ID: orderID, TenantID: tenantID, UserID: uuid.New().String(), OrgID: uuid.New().String(),
		Status: "paid", InstrumentID: uuid.New().String(),
	}
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	db.Create(&order)

	require.NoError(t, db.Model(&models.User{}).Where("id = ?", order.UserID).
		Updates(map[string]interface{}{"face_verified": true, "id_photo_front": "/uploads/id-front.jpg", "id_photo_back": "/uploads/id-back.jpg"}).Error)
	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/warehouse/orders/:id/shipping", handler.UpdateShipping)

	reqBody := map[string]interface{}{
		"tracking_number": "SF123456",
		"company":         "顺丰",
		"shipped_at":      time.Now(),
		"shipping_fee":    1.0, // #1754: 填 1 元 → 100 分
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/shipping", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var response struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	require.NoError(t, err)
	assert.Equal(t, 20000, response.Code)

	// #1754: 1 元 → shipping_fee = 100 分（非 1 分）。
	var after models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&after).Error)
	assert.Equal(t, models.Cents(100), after.ShippingFee, "shipping fee 1 元 → 100 分")

	db.Exec("DELETE FROM orders WHERE tenant_id = ?", tenantID)
	db.Exec("DELETE FROM order_status_history WHERE tenant_id = ?", tenantID)
}

// TestReportWechatShipping_OpenIDPriority verifies the #1731 authority order:
// record.OpenID (payer.openid persisted at callback) wins; users.wx_openid
// cache is only a fallback when record.OpenID is empty.
func TestReportWechatShipping_OpenIDPriority(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	// users / order_payment_records keep their real (migration-built) schema:
	// IAMSub is tagged `-:migration`, so GORM CreateTable would drop iam_sub.
	// Use the existing tables and clean up test rows per case.

	tenantID := uuid.New().String()

	cases := []struct {
		name           string
		recordOpenID   string
		bindingsOpenID string
		want           string
	}{
		// record.OpenID present → authoritative, bindings not consulted.
		{"record openid wins over bindings", "opjhZ3-record-openid", "opjhZ3-bindings-openid", "opjhZ3-record-openid"},
		// record.OpenID empty → resolve from beaconiam wx_user_bindings (#2016 S3).
		{"record empty resolves from bindings", "", "opjhZ3-bindings-openid", "opjhZ3-bindings-openid"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("WX_APPID", "wx_test_appid")
			t.Setenv("WX_SECRET", "wx_test_secret")
			orderID := uuid.New().String()
			userID := uuid.New().String()
			instrumentID := uuid.New().String()
			testfixtures.SeedInstrumentFK(t, db, instrumentID, tenantID, tenantID) // #2443: orders.instrument_id FK
			outTradeNo := "rent" + uuid.New().String()[:12]
			txID := "4500000337" + uuid.New().String()[:10]

			if err := db.Create(&models.User{
				ID: userID, TenantID: tenantID, OrgID: tenantID, IAMSub: userID,
			}).Error; err != nil {
				t.Fatalf("create user: %v", err)
			}
			if err := db.Create(&models.Order{
				ID: orderID, TenantID: tenantID, UserID: userID,
				InstrumentID: instrumentID, OrgID: tenantID, Status: models.OrderStatusShipped,
			}).Error; err != nil {
				t.Fatalf("create order: %v", err)
			}
			outTradeNoCopy := outTradeNo
			orderIDCopy := orderID
			if err := db.Create(&models.OrderPaymentRecord{
				OutTradeNo: &outTradeNoCopy, TransactionID: &txID,
				OrderID: &orderIDCopy, UserID: userID, TenantID: tenantID, Status: "paid",
				OpenID: tc.recordOpenID,
			}).Error; err != nil {
				t.Fatalf("create payment record: %v", err)
			}

			var gotOpenID string
			var mu sync.Mutex
			ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if strings.HasSuffix(r.URL.Path, "/cgi-bin/token") {
					w.Write([]byte(`{"access_token":"tok","expires_in":7200}`))
					return
				}
				var body struct {
					Payer struct {
						OpenID string `json:"openid"`
					} `json:"payer"`
				}
				_ = json.NewDecoder(r.Body).Decode(&body)
				mu.Lock()
				gotOpenID = body.Payer.OpenID
				mu.Unlock()
				w.Write([]byte(`{"errcode":0,"errmsg":"ok"}`))
			}))
			defer ts.Close()

			// #2016 S3: openid resolution goes to beaconiam wx_user_bindings.
			iamMux := http.NewServeMux()
			iamMux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "mock-token", "expires_in": 3600, "token_type": "Bearer"})
			})
			iamMux.HandleFunc("/api/v1/internal/users/", func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				_ = json.NewEncoder(w).Encode(map[string]string{"openid": tc.bindingsOpenID})
			})
			iamSrv := httptest.NewServer(iamMux)
			defer iamSrv.Close()
			services.SetIAMInternalURLForTesting(iamSrv.URL)
			t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

			services.SetWxAPIBaseURLForTesting(ts.URL)
			defer services.SetWxAPIBaseURLForTesting("https://api.weixin.qq.com")
			// #2336 D1: no 15s/1m/5m sleeps in tests.
			restoreBackoffs := services.SetShippingBackoffsForTesting([]time.Duration{0, 10 * time.Millisecond})
			defer restoreBackoffs()

			reportWechatShipping(db, models.Order{ID: orderID, UserID: userID}, "顺丰", "SF123456")

			deadline := time.Now().Add(3 * time.Second)
			for time.Now().Before(deadline) {
				mu.Lock()
				v := gotOpenID
				mu.Unlock()
				if v != "" {
					break
				}
				time.Sleep(20 * time.Millisecond)
			}
			mu.Lock()
			got := gotOpenID
			mu.Unlock()
			assert.Equal(t, tc.want, got, "upload_shipping_info payer.openid must resolve from %q", tc.want)

			db.Exec("DELETE FROM orders WHERE tenant_id = ?", tenantID)
			db.Exec("DELETE FROM order_payment_records WHERE tenant_id = ?", tenantID)
			db.Exec("DELETE FROM users WHERE tenant_id = ?", tenantID)
		})
	}
}

// #1780: ConfirmDelivery with non-UUID :id (e.g. literal "null") must return
// 40002 instead of 404 (which would come from PG SQLSTATE 22P02).
func TestConfirmDelivery_InvalidUUID(t *testing.T) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/warehouse/orders/:id/delivery", handler.ConfirmDelivery)

	for _, badID := range []string{"null", "undefined", "abc", ""} {
		t.Run("id="+badID, func(t *testing.T) {
			reqBody := map[string]interface{}{
				"delivered_at": time.Now(),
				"photos":       []string{"photo1.jpg"},
			}
			jsonBody, _ := json.Marshal(reqBody)
			url := "/api/warehouse/orders/" + badID + "/delivery"
			if badID == "" {
				url = "/api/warehouse/orders//delivery"
			}
			req := httptest.NewRequest("PUT", url, bytes.NewBuffer(jsonBody))
			req.Header.Set("Content-Type", "application/json")
			w := httptest.NewRecorder()
			router.ServeHTTP(w, req)

			assert.Equal(t, http.StatusBadRequest, w.Code, "non-UUID :id=%q must return 400", badID)
			var resp struct {
				Code    int    `json:"code"`
				Message string `json:"message"`
			}
			require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
			assert.Equal(t, 40002, resp.Code, "non-UUID :id=%q must return code 40002", badID)
		})
	}
}
