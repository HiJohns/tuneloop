package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

func TestListWarehouseOrdersOrderPrefix(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	seeds := []struct {
		id      string
		orderNo string
		status  string
	}{
		{"5b000000-0000-4000-8000-000000000001", "YL20261220-001", models.OrderStatusInLease},
		{"5b111111-1111-4111-8111-111111111111", "YL20261220-002", models.OrderStatusPaid},
		{"a5b22222-2222-4222-8222-222222222222", "YL20261220-003", models.OrderStatusPaid},
		{"99999999-9999-4999-8999-999999999999", "YL20261220-004", models.OrderStatusPaid},
	}
	for i, seed := range seeds {
		order := models.Order{
			ID: seed.id, TenantID: tenantID, UserID: uuid.New().String(),
			InstrumentID: uuid.New().String(), OrgID: tenantID,
			Status: seed.status, OrderNo: seed.orderNo,
		}
		testfixtures.SeedOrderParents(t, db, &order)
		require.NoError(t, db.Create(&order).Error)
		// Keep the keyword fixture deterministic (no accidental "5b" in generated SN).
		require.NoError(t, db.Model(&models.Instrument{}).
			Where("id = ?", order.InstrumentID).
			Update("sn", fmt.Sprintf("SN-3732-%d", i+1)).Error)
	}
	sameTime := time.Date(2026, 12, 20, 10, 0, 0, 0, time.UTC)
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
		ID      string `json:"id"`
		Status  string `json:"status"`
		OrderNo string `json:"order_no"`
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
	ids := func(resp listResponse) []string {
		out := make([]string, 0, len(resp.Data.List))
		for _, row := range resp.Data.List {
			out = append(out, row.ID)
		}
		return out
	}

	// Baseline: empty prefix returns the whole seeded set (4).
	all := doGet("")
	require.Equal(t, int64(4), all.Data.Total)
	require.Len(t, all.Data.List, 4)

	// Prefix matches head of orders.id only, not mid-string ("a5b..." excluded).
	prefix := doGet("?order_prefix=5b")
	require.Equal(t, int64(2), prefix.Data.Total)
	require.ElementsMatch(t, []string{
		"5b000000-0000-4000-8000-000000000001",
		"5b111111-1111-4111-8111-111111111111",
	}, ids(prefix))
	assert.NotContains(t, ids(prefix), "a5b22222-2222-4222-8222-222222222222")

	// Case-insensitive id prefix.
	upper := doGet("?order_prefix=5B")
	require.Equal(t, int64(2), upper.Data.Total)

	// Prefix matches order_no head (case-insensitive) and excludes mid-string.
	orderNo := doGet("?order_prefix=YL20261220-003")
	require.Equal(t, int64(1), orderNo.Data.Total)
	require.Equal(t, []string{"a5b22222-2222-4222-8222-222222222222"}, ids(orderNo))
	lowerOrderNo := doGet("?order_prefix=yl20261220-003")
	require.Equal(t, int64(1), lowerOrderNo.Data.Total)
	midOrderNo := doGet("?order_prefix=1120-003")
	require.Equal(t, int64(0), midOrderNo.Data.Total)

	// Wildcards/backslash are literals, never match-all.
	for _, q := range []string{"?order_prefix=%25", "?order_prefix=_", "?order_prefix=%5C"} {
		resp := doGet(q)
		assert.Equal(t, int64(0), resp.Data.Total, q)
	}

	// Pagination keeps the same total and never repeats ids.
	p1 := doGet("?order_prefix=5b&page=1&pageSize=1")
	require.Equal(t, int64(2), p1.Data.Total)
	require.Len(t, p1.Data.List, 1)
	p2 := doGet("?order_prefix=5b&page=2&pageSize=1")
	require.Equal(t, int64(2), p2.Data.Total)
	require.Len(t, p2.Data.List, 1)
	assert.NotEqual(t, p1.Data.List[0].ID, p2.Data.List[0].ID)

	// Prefix combines with status filter.
	combined := doGet("?status=in_lease&order_prefix=5b")
	require.Equal(t, int64(1), combined.Data.Total)
	require.Equal(t, []string{"5b000000-0000-4000-8000-000000000001"}, ids(combined))

	// Blank prefix is ignored (treated as no prefix).
	blank := doGet("?order_prefix=%20")
	assert.Equal(t, int64(4), blank.Data.Total)

	// Existing keyword semantics stay substring/multi-field (contrast with prefix).
	keyword := doGet("?keyword=5b")
	require.Equal(t, int64(3), keyword.Data.Total)
	assert.ElementsMatch(t, []string{
		"5b000000-0000-4000-8000-000000000001",
		"5b111111-1111-4111-8111-111111111111",
		"a5b22222-2222-4222-8222-222222222222",
	}, ids(keyword))
	keywordOrderNo := doGet("?keyword=YL20261220-003")
	require.Equal(t, int64(1), keywordOrderNo.Data.Total)
	require.Equal(t, []string{"a5b22222-2222-4222-8222-222222222222"}, ids(keywordOrderNo))
}
