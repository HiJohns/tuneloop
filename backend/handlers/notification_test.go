package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

// #1742: notifications and damage-report queries key on the LOCAL users.id,
// while the JWT sub is the IAM-side id. These tests lock the mapping:
// write side resolves iam_sub → users.id, read side must see the rows.
func setupNotificationTest(t *testing.T) *gin.Engine {
	cleanup := setupMockIAMAndDB(t)
	t.Cleanup(cleanup)
	_ = database.GetDB() // 表由 setupMockIAMAndDB 负责（#2271）

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, notifyTenantUUID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, notifyJWTSub)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/notifications", GetNotifications)
	router.GET("/api/user/notifications/unread-count", GetUnreadCount)
	router.POST("/api/user/notifications/:id/read", MarkNotificationRead)
	router.POST("/api/user/notifications/read-all", MarkAllNotificationsRead)
	router.POST("/api/user/notifications/mark-all-read", MarkAllNotificationsRead)
	return router
}

// createNotifyUser inserts a local user whose iam_sub equals the JWT sub
// used by the router above; returns the local id to key business rows on.
func createNotifyUser(t *testing.T, iamSub string) string {
	t.Helper()
	db := database.GetDB()
	localID := uuid.New().String()
	require.NoError(t, db.Exec(`INSERT INTO users (id, iam_sub, tenant_id, org_id, name, email, phone, credit_score, is_shadow, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, 600, false, NOW(), NOW())`,
		localID, iamSub, notifyTenantUUID, notifyTenantUUID, "Notify User", "notify@example.com", "13700137000").Error)
	return localID
}

var (
	notifyJWTSub     = uuid.New().String()
	notifyTenantUUID = uuid.New().String()
)

func TestGetNotifications_MapsJWTSubToLocalID(t *testing.T) {
	router := setupNotificationTest(t)
	db := database.GetDB()

	localID := createNotifyUser(t, notifyJWTSub)
	require.NoError(t, db.Create(&models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
		Audience: models.NotificationAudienceCustomer,
		RefID:    uuid.New().String(), Title: "n1", Status: "unread",
	}).Error)
	require.NoError(t, db.Create(&models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: uuid.New().String(), Type: "order",
		Audience: models.NotificationAudienceCustomer,
		RefID:    uuid.New().String(), Title: "other-user", Status: "unread",
	}).Error)
	// #3824: pre-audience legacy row must not leak into the default
	// (current-context) list; it is only visible under scope=all.
	require.NoError(t, db.Create(&models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
		RefID: uuid.New().String(), Title: "legacy-row", Status: "unread",
	}).Error)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/user/notifications", nil))
	require.Equal(t, http.StatusOK, w.Code)

	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []struct {
				Title string `json:"title"`
			} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Len(t, resp.Data.List, 1, "only the local-user's current-context notification is visible")
	require.Equal(t, "n1", resp.Data.List[0].Title)

	wAll := httptest.NewRecorder()
	router.ServeHTTP(wAll, httptest.NewRequest("GET", "/api/user/notifications?scope=all", nil))
	require.Equal(t, http.StatusOK, wAll.Code)
	var allResp struct {
		Code int `json:"code"`
		Data struct {
			List []struct {
				Title    string `json:"title"`
				Audience string `json:"audience"`
			} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(wAll.Body.Bytes(), &allResp))
	require.Len(t, allResp.Data.List, 2, "scope=all returns own rows including legacy")
	titles := map[string]string{}
	for _, item := range allResp.Data.List {
		titles[item.Title] = item.Audience
	}
	require.Equal(t, "legacy", titles["legacy-row"])
}

func TestGetNotifications_NoLocalUser_ReturnsEmptyListNotError(t *testing.T) {
	router := setupNotificationTest(t)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/user/notifications", nil))
	require.Equal(t, http.StatusOK, w.Code)

	var resp struct {
		Code int             `json:"code"`
		Data json.RawMessage `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Contains(t, w.Body.String(), `"list":[]`, "list must serialize as [], never null")
}

func TestGetUnreadCount_MapsJWTSubToLocalID(t *testing.T) {
	router := setupNotificationTest(t)
	db := database.GetDB()

	localID := createNotifyUser(t, notifyJWTSub)
	for _, status := range []string{"unread", "unread", "read"} {
		require.NoError(t, db.Create(&models.Notification{
			TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
			Audience: models.NotificationAudienceCustomer,
			Title:    "c-" + status, RefID: uuid.New().String(), Status: status,
		}).Error)
	}
	// #3824: an unmarked legacy unread row must not be counted in the current context.
	require.NoError(t, db.Create(&models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
		Title: "legacy-unread", RefID: uuid.New().String(), Status: "unread",
	}).Error)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/user/notifications/unread-count", nil))
	require.Equal(t, http.StatusOK, w.Code)

	var resp struct {
		Code int `json:"code"`
		Data struct {
			Count int64 `json:"count"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, int64(2), resp.Data.Count)
}

func TestMarkAllNotificationsRead_NoLocalUser_IdempotentSuccess(t *testing.T) {
	router := setupNotificationTest(t)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/notifications/read-all", nil))
	require.Equal(t, http.StatusOK, w.Code)
	require.Contains(t, w.Body.String(), `"code":20000`)
}

func TestMarkNotificationRead_ScopedToLocalUser(t *testing.T) {
	router := setupNotificationTest(t)
	db := database.GetDB()

	localID := createNotifyUser(t, notifyJWTSub)
	notif := models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
		Audience: models.NotificationAudienceCustomer,
		RefID:    uuid.New().String(), Title: "mine", Status: "unread",
	}
	require.NoError(t, db.Create(&notif).Error)
	other := models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: uuid.New().String(), Type: "order",
		Audience: models.NotificationAudienceCustomer,
		RefID:    uuid.New().String(), Title: "theirs", Status: "unread",
	}
	require.NoError(t, db.Create(&other).Error)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/notifications/"+notif.ID+"/read", nil))
	require.Equal(t, http.StatusOK, w.Code)

	var after models.Notification
	require.NoError(t, db.Where("id = ?", notif.ID).First(&after).Error)
	require.Equal(t, "read", after.Status)

	w2 := httptest.NewRecorder()
	router.ServeHTTP(w2, httptest.NewRequest("POST", "/api/user/notifications/"+other.ID+"/read", nil))
	require.Equal(t, http.StatusOK, w2.Code, "marking another user's notification still returns success")

	var otherAfter models.Notification
	require.NoError(t, db.Where("id = ?", other.ID).First(&otherAfter).Error)
	require.Equal(t, "unread", otherAfter.Status, "must NOT mark another user's notification read")
}

func TestMarkAllNotificationsRead_CurrentContextOnly(t *testing.T) {
	router := setupNotificationTest(t)
	db := database.GetDB()

	localID := createNotifyUser(t, notifyJWTSub)
	customer := models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
		Audience: models.NotificationAudienceCustomer,
		RefID:    uuid.New().String(), Title: "customer-unread", Status: "unread",
	}
	legacy := models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
		RefID: uuid.New().String(), Title: "legacy-unread", Status: "unread",
	}
	staff := models.Notification{
		TenantID: notifyTenantUUID, OrgID: notifyTenantUUID, UserID: localID, Type: "order",
		Audience: models.NotificationAudienceStaff,
		RefID:    uuid.New().String(), Title: "staff-unread", Status: "unread",
	}
	require.NoError(t, db.Create(&customer).Error)
	require.NoError(t, db.Create(&legacy).Error)
	require.NoError(t, db.Create(&staff).Error)

	// Default (no params) only marks the current context (customer) rows.
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/notifications/mark-all-read", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, "read", reloadNotificationStatus(t, db, customer.ID))
	require.Equal(t, "unread", reloadNotificationStatus(t, db, legacy.ID), "legacy row must remain untouched")
	require.Equal(t, "unread", reloadNotificationStatus(t, db, staff.ID), "staff row must remain untouched")

	// Explicit scope=all marks every own unread row.
	wAll := httptest.NewRecorder()
	router.ServeHTTP(wAll, httptest.NewRequest("POST", "/api/user/notifications/mark-all-read?scope=all", nil))
	require.Equal(t, http.StatusOK, wAll.Code, wAll.Body.String())
	require.Equal(t, "read", reloadNotificationStatus(t, db, legacy.ID))
	require.Equal(t, "read", reloadNotificationStatus(t, db, staff.ID))
}

func reloadNotificationStatus(t *testing.T, db *gorm.DB, id string) string {
	t.Helper()
	var n models.Notification
	require.NoError(t, db.Where("id = ?", id).First(&n).Error)
	return n.Status
}

func TestLocalUserID_ReadOnlyNoShadowCreation(t *testing.T) {
	setupMockIAMAndDB(t)
	db := database.GetDB()

	iamSub := "sub-no-local-row"

	ctx := context.WithValue(context.Background(), middleware.ContextKeyUserID, iamSub)

	got, err := middleware.LocalUserID(ctx, db)
	require.NoError(t, err, "missing local user is a normal condition, not an error")
	require.Empty(t, got)

	var count int64
	db.Model(&models.User{}).Where("iam_sub = ?", iamSub).Count(&count)
	require.Zero(t, count, "LocalUserID must never create a shadow user row")
}
