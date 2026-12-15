package handlers

import (
	"bytes"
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

func seedOrder3522(t *testing.T, status string) (orderID, tenantID, orgID, userID string) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	tenantID, orgID, userID = uuid.New().String(), uuid.New().String(), uuid.New().String()
	orderID = uuid.New().String()
	order := models.Order{
		ID:           orderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: uuid.New().String(),
		Status:       status,
		LeaseTerm:    1,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	return orderID, tenantID, orgID, userID
}

func returnRequest3522(t *testing.T, actor testutil.TestActor, orderID string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/orders/:id/return", ReturnOrder)

	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/orders/"+orderID+"/return",
		bytes.NewReader([]byte(`{"courier_company":"SF","tracking_number":"SF3522"}`)))
	req.Header.Set("Content-Type", "application/json")
	r.ServeHTTP(w, req)
	return w
}

// TestReturnOrder_ExpiredToReturning verifies #3522: an expired order can still
// be returned and its history records the actual source status.
func TestReturnOrder_ExpiredToReturning(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	orderID, _, _, userID := seedOrder3522(t, models.OrderStatusExpired)

	w := returnRequest3522(t, testutil.MakeCustomer("", userID), orderID)
	t.Logf("RETURN_EXPIRED_HTTP=%d", w.Code)

	var resp struct {
		Code int `json:"code"`
		Data struct {
			NewStatus string `json:"new_status"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, models.OrderStatusReturning, resp.Data.NewStatus)

	var updated models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&updated).Error)
	statusReturning := 0
	if updated.Status == models.OrderStatusReturning {
		statusReturning = 1
	}
	t.Logf("RETURN_EXPIRED_STATUS_RETURNING=%d", statusReturning)
	require.Equal(t, models.OrderStatusReturning, updated.Status)

	var history models.OrderStatusHistory
	require.NoError(t, db.Where("order_id = ? AND status_to = ?", orderID, models.OrderStatusReturning).
		Order("changed_at DESC").First(&history).Error)
	historyFromExpired := 0
	if history.StatusFrom == models.OrderStatusExpired {
		historyFromExpired = 1
	}
	t.Logf("RETURN_HISTORY_FROM_EXPIRED=%d", historyFromExpired)
	require.Equal(t, models.OrderStatusExpired, history.StatusFrom)
}

// TestReturnOrder_CompletedRejected is the negative case: statuses other than
// in_lease/expired remain rejected without mutating the order.
func TestReturnOrder_CompletedRejected(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	orderID, _, _, userID := seedOrder3522(t, models.OrderStatusCompleted)

	w := returnRequest3522(t, testutil.MakeCustomer("", userID), orderID)

	var resp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())

	var updated models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&updated).Error)
	rejected := 0
	if w.Code == http.StatusBadRequest && resp.Code == 40002 && updated.Status == models.OrderStatusCompleted {
		rejected = 1
	}
	t.Logf("RETURN_COMPLETED_REJECTED=%d", rejected)
	require.Equal(t, http.StatusBadRequest, w.Code, "body=%s", w.Body.String())
	require.Equal(t, 40002, resp.Code)
	require.Equal(t, models.OrderStatusCompleted, updated.Status)
}
