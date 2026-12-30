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
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// #3824: notification context isolation / all-messages / source labels /
// unread + mark-all predicate. R1 evidence tokens are printed for
// scripts/verify-3824.sh r1 (contract tokens live in docs/evidence/3824/plan.md).

func tok3824(name string, ok bool) {
	v := 0
	if ok {
		v = 1
	}
	fmt.Printf("%s=%d\n", name, v)
}

func newNotificationContextRouter3824() *gin.Engine {
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		user := c.GetHeader("X-Test-User")
		tenant := c.GetHeader("X-Test-Tenant")
		org := c.GetHeader("X-Test-Org")
		if user != "" {
			ctx = context.WithValue(ctx, middleware.ContextKeyUserID, user)
		}
		if tenant != "" {
			ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenant)
		}
		if org != "" {
			ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, org)
		}
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/notifications", GetNotifications)
	router.GET("/api/notifications/unread-count", GetUnreadCount)
	router.POST("/api/notifications/mark-all-read", MarkAllNotificationsRead)
	router.GET("/api/notifications/:id", GetNotificationDetail)
	router.POST("/api/notifications/:id/read", MarkNotificationRead)
	return router
}

type notificationItem3824 struct {
	ID          string `json:"id"`
	Title       string `json:"title"`
	Audience    string `json:"audience"`
	SourceGroup string `json:"source_group"`
	SourceType  string `json:"source_type"`
	SourceName  string `json:"source_name"`
	SourceID    string `json:"source_id"`
	Status      string `json:"status"`
}

func requestList3824(t *testing.T, router *gin.Engine, iamSub, tenant, org, query string) []notificationItem3824 {
	t.Helper()
	req := httptest.NewRequest("GET", "/api/notifications"+query, nil)
	req.Header.Set("X-Test-User", iamSub)
	req.Header.Set("X-Test-Tenant", tenant)
	if org != "" {
		req.Header.Set("X-Test-Org", org)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []notificationItem3824 `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp.Data.List
}

func requestUnread3824(t *testing.T, router *gin.Engine, iamSub, tenant, org, query string) int64 {
	t.Helper()
	req := httptest.NewRequest("GET", "/api/notifications/unread-count"+query, nil)
	req.Header.Set("X-Test-User", iamSub)
	req.Header.Set("X-Test-Tenant", tenant)
	if org != "" {
		req.Header.Set("X-Test-Org", org)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			Count int64 `json:"count"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp.Data.Count
}

func requestMarkAll3824(t *testing.T, router *gin.Engine, iamSub, tenant, org, query string) {
	t.Helper()
	req := httptest.NewRequest("POST", "/api/notifications/mark-all-read"+query, nil)
	req.Header.Set("X-Test-User", iamSub)
	req.Header.Set("X-Test-Tenant", tenant)
	if org != "" {
		req.Header.Set("X-Test-Org", org)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
}

func titles3824(items []notificationItem3824) map[string]notificationItem3824 {
	out := make(map[string]notificationItem3824, len(items))
	for _, item := range items {
		out[item.Title] = item
	}
	return out
}

func seedNotification3824User(t *testing.T, db *gorm.DB, iamSub, tenantID, orgID, role string) models.User {
	t.Helper()
	u := models.User{
		ID:       uuid.New().String(),
		IAMSub:   iamSub,
		TenantID: tenantID,
		OrgID:    orgID,
		Username: "notif3824-" + uuid.NewString()[:8],
		Name:     "通知上下文测试用户",
		Role:     role,
		Roles:    []string{role},
		Status:   "active",
	}
	require.NoError(t, db.Create(&u).Error)
	return u
}

func seedNotification3824(t *testing.T, db *gorm.DB, tenantID, orgID, userID, title, audience string, legacy bool) models.Notification {
	t.Helper()
	n := models.Notification{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrgID:      orgID,
		Audience:   audience,
		UserID:     userID,
		Type:       "order",
		Title:      title,
		Content:    "content-" + title,
		RefID:      uuid.New().String(),
		RefType:    "order",
		ActionType: "info",
		Status:     "unread",
		CreatedAt:  time.Now(),
		UpdatedAt:  time.Now(),
	}
	if legacy {
		require.NoError(t, db.Omit("audience").Create(&n).Error)
	} else {
		require.NoError(t, db.Create(&n).Error)
	}
	return n
}

func TestNotificationContext3824_IsolationAllAndSources(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	router := newNotificationContextRouter3824()

	tenantID := uuid.New().String()
	orgA := uuid.New().String()
	orgB := uuid.New().String()
	userSub := uuid.New().String()
	otherSub := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)

	user := seedNotification3824User(t, db, userSub, tenantID, orgA, "STAFF")
	other := seedNotification3824User(t, db, otherSub, tenantID, orgB, "STAFF")

	customer := seedNotification3824(t, db, tenantID, orgA, user.ID, "customer-c", models.NotificationAudienceCustomer, false)
	staffA := seedNotification3824(t, db, tenantID, orgA, user.ID, "staff-a", models.NotificationAudienceStaff, false)
	staffB := seedNotification3824(t, db, tenantID, orgB, user.ID, "staff-b", models.NotificationAudienceStaff, false)
	legacy := seedNotification3824(t, db, tenantID, orgA, user.ID, "legacy-l", "", true)
	otherNotif := seedNotification3824(t, db, tenantID, orgB, other.ID, "other-o", models.NotificationAudienceCustomer, false)

	require.NoError(t, db.Create(&models.Site{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: orgA, Name: "卡丹萨西铁营", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: orgB, Name: "卡丹萨",
		AdminUID: uuid.New().String(), Status: "active",
	}).Error)

	// Current context: customer (no org) sees only customer notices.
	customerList := requestList3824(t, router, userSub, tenantID, "", "")
	customerTitles := titles3824(customerList)
	tok3824("R1_CUSTOMER_CURRENT", len(customerList) == 1 && customerList[0].Title == "customer-c")

	// Current context: orgA sees only orgA staff notices.
	orgAList := requestList3824(t, router, userSub, tenantID, orgA, "")
	orgATitles := titles3824(orgAList)
	tok3824("R1_STAFF_A_CURRENT", len(orgAList) == 1 && orgAList[0].Title == "staff-a")

	// Current context: orgB sees only orgB staff notices.
	orgBList := requestList3824(t, router, userSub, tenantID, orgB, "")
	orgBTitles := titles3824(orgBList)
	tok3824("R1_STAFF_B_CURRENT", len(orgBList) == 1 && orgBList[0].Title == "staff-b")

	legacyHidden := true
	for _, list := range [][]notificationItem3824{customerList, orgAList, orgBList} {
		if _, ok := titles3824(list)["legacy-l"]; ok {
			legacyHidden = false
		}
	}
	tok3824("R1_LEGACY_HIDDEN_CURRENT", legacyHidden && legacy.ID != "")

	// scope=all returns every own row (including legacy) and never another user's.
	allList := requestList3824(t, router, userSub, tenantID, "", "?scope=all")
	allTitles := titles3824(allList)
	otherHidden := true
	if _, ok := allTitles["other-o"]; ok {
		otherHidden = false
	}
	if otherNotif.ID == "" {
		otherHidden = false
	}
	fmt.Printf("R1_ALL_SELF_COUNT=%d\n", len(allList))
	tok3824("R1_OTHER_USER_HIDDEN", otherHidden)

	// Source labels: customer / site / merchant / legacy.
	sourceOK := customerTitles["customer-c"].SourceGroup == "customer" &&
		customerTitles["customer-c"].SourceName == "顾客" &&
		orgATitles["staff-a"].SourceGroup == "org" &&
		orgATitles["staff-a"].SourceType == "site" &&
		orgATitles["staff-a"].SourceName == "卡丹萨西铁营" &&
		orgBTitles["staff-b"].SourceType == "merchant" &&
		orgBTitles["staff-b"].SourceName == "卡丹萨" &&
		allTitles["legacy-l"].Audience == "legacy" &&
		allTitles["legacy-l"].SourceGroup == "legacy" &&
		allTitles["legacy-l"].SourceName == "历史通知"
	tok3824("R1_SOURCE_LABELS", sourceOK)

	// Unread counts follow the same predicate as the list.
	unreadOK := requestUnread3824(t, router, userSub, tenantID, "", "") == 1 &&
		requestUnread3824(t, router, userSub, tenantID, orgA, "") == 1 &&
		requestUnread3824(t, router, userSub, tenantID, orgB, "") == 1 &&
		requestUnread3824(t, router, userSub, tenantID, "", "?scope=all") == 4 &&
		requestUnread3824(t, router, userSub, tenantID, "", "?scope=all&group=customer") == 1
	tok3824("R1_UNREAD_CURRENT", unreadOK)

	// Mark-all default on orgA only marks orgA staff rows.
	requestMarkAll3824(t, router, userSub, tenantID, orgA, "")
	isolated := reloadNotificationStatus(t, db, staffA.ID) == "read" &&
		reloadNotificationStatus(t, db, customer.ID) == "unread" &&
		reloadNotificationStatus(t, db, staffB.ID) == "unread" &&
		reloadNotificationStatus(t, db, legacy.ID) == "unread"
	tok3824("R1_MARK_ALL_A_ISOLATED", isolated)

	// Explicit scope=all marks all own unread rows; another user's row stays unread.
	requestMarkAll3824(t, router, userSub, tenantID, "", "?scope=all")
	explicitAll := reloadNotificationStatus(t, db, customer.ID) == "read" &&
		reloadNotificationStatus(t, db, staffB.ID) == "read" &&
		reloadNotificationStatus(t, db, legacy.ID) == "read" &&
		reloadNotificationStatus(t, db, otherNotif.ID) == "unread"
	tok3824("R1_MARK_ALL_ALL_EXPLICIT", explicitAll)

	// Group filter: legacy only.
	legacyList := requestList3824(t, router, userSub, tenantID, "", "?scope=all&group=legacy")
	groupLegacyOK := len(legacyList) == 1 && legacyList[0].Title == "legacy-l"
	tok3824("R1_GROUP_LEGACY", groupLegacyOK)

	// Invalid scope/group validation (400/40002).
	badReq := httptest.NewRequest("GET", "/api/notifications?scope=current&group=legacy", nil)
	badReq.Header.Set("X-Test-User", userSub)
	badReq.Header.Set("X-Test-Tenant", tenantID)
	badW := httptest.NewRecorder()
	router.ServeHTTP(badW, badReq)
	require.Equal(t, http.StatusBadRequest, badW.Code, badW.Body.String())

	require.True(t, len(customerList) == 1 && customerList[0].Title == "customer-c", "customer current context must only see customer notices")
	require.True(t, len(orgAList) == 1 && orgAList[0].Title == "staff-a", "orgA current context must only see orgA staff notices")
	require.True(t, len(orgBList) == 1 && orgBList[0].Title == "staff-b", "orgB current context must only see orgB staff notices")
	require.True(t, legacyHidden, "legacy row must not leak into any current context")
	require.Len(t, allList, 4, "scope=all must return all 4 own rows")
	require.True(t, otherHidden, "scope=all must not return another user's notification")
	require.True(t, sourceOK, "source labels must match customer/site/merchant/legacy")
	require.True(t, unreadOK, "unread counts must share the list predicate")
	require.True(t, isolated, "current-context mark-all must not touch other contexts")
	require.True(t, explicitAll, "scope=all mark-all is explicit and owner-scoped")
	require.True(t, groupLegacyOK, "group=legacy must return only legacy rows")
}

func TestNotificationAudienceCreate3824_CreateAudienceAndSecondDocHidden(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	router := newNotificationContextRouter3824()

	tenantID := uuid.New().String()
	orgA := uuid.New().String()
	orgB := uuid.New().String()
	userSub := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	user := seedNotification3824User(t, db, userSub, tenantID, orgA, "STAFF")

	// R2_CREATE_CUSTOMER
	services.NotifyCustomer(db, tenantID, user.ID, "order", "create-customer", "content", uuid.New().String(), "order")
	var customerNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND title = ?", user.ID, "create-customer").First(&customerNotif).Error)
	customerOK := customerNotif.Audience == models.NotificationAudienceCustomer
	tok3824("R2_CREATE_CUSTOMER", customerOK)

	// R2_CREATE_STAFF
	services.NotifyStaff(db, tenantID, orgA, user.ID, "repair", "create-staff", "content", uuid.New().String(), "repair")
	var staffNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND title = ?", user.ID, "create-staff").First(&staffNotif).Error)
	staffOK := staffNotif.Audience == models.NotificationAudienceStaff && staffNotif.OrgID == orgA
	tok3824("R2_CREATE_STAFF", staffOK)

	// R2_CREATE_SITE_BROADCAST (both WithAction and plain site broadcast)
	siteID := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgA, Name: "卡丹萨西铁营", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID, UserID: user.ID, Role: "site_admin", Status: "active",
	}).Error)
	actionData := `{"ok":true}`
	services.NotifyUsersBySiteWithAction(db, tenantID, siteID, "appeal", "site-broadcast", "content",
		uuid.New().String(), "appeal", []string{"site_admin"}, "info", &actionData)
	services.NotifyUsersBySite(db, tenantID, siteID, "warning", "site-broadcast-plain", "content",
		uuid.New().String(), "warning", []string{"site_admin"})
	var siteNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND title = ?", user.ID, "site-broadcast").First(&siteNotif).Error)
	var sitePlain models.Notification
	require.NoError(t, db.Where("user_id = ? AND title = ?", user.ID, "site-broadcast-plain").First(&sitePlain).Error)
	siteOK := siteNotif.Audience == models.NotificationAudienceStaff && siteNotif.OrgID == orgA &&
		sitePlain.Audience == models.NotificationAudienceStaff && sitePlain.OrgID == orgA
	tok3824("R2_CREATE_SITE_BROADCAST", siteOK)

	// R2_CREATE_MERCHANT_ADMIN
	admin := seedNotification3824User(t, db, uuid.New().String(), tenantID, orgB, "ADMIN")
	services.NotifyMerchantAdmins(db, tenantID, "invoice", "admin-notice", "content", uuid.New().String(), "invoice")
	var adminNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND title = ?", admin.ID, "admin-notice").First(&adminNotif).Error)
	adminOK := adminNotif.Audience == models.NotificationAudienceStaff && adminNotif.OrgID == orgB
	tok3824("R2_CREATE_MERCHANT_ADMIN", adminOK)

	// Report scenario: second_doc reject notification is customer-only and hidden from staff context.
	target := seedFaceReview3604User(t, db, true)
	batch := seedFaceReview3604Batch(t, db, target.ID, "second_doc", time.Now().Add(-time.Minute))
	reviewRouter := faceReviewRouter3604(t, uuid.New().String())
	w := postReview(t, reviewRouter, batch.ID, map[string]interface{}{
		"action": "reject", "reject_code": "id_photo_unclear", "reason": "证件模糊",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var secondDocNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND type = ?", target.ID, "id_verify").Order("created_at DESC").First(&secondDocNotif).Error)
	secondDocCustomer := secondDocNotif.Audience == models.NotificationAudienceCustomer
	tok3824("R2_SECOND_DOC_CUSTOMER", secondDocCustomer)

	// Same account queried under a staff/org context must not see the customer notice.
	staffHidden := true
	for _, list := range [][]notificationItem3824{
		requestList3824(t, router, target.IAMSub, target.TenantID, target.OrgID, ""),
		requestList3824(t, router, target.IAMSub, target.TenantID, target.OrgID, "?scope=current"),
	} {
		for _, item := range list {
			if item.ID == secondDocNotif.ID {
				staffHidden = false
			}
		}
	}
	allOwn := requestList3824(t, router, target.IAMSub, target.TenantID, target.OrgID, "?scope=all")
	allContains := false
	for _, item := range allOwn {
		if item.ID == secondDocNotif.ID {
			allContains = true
		}
	}
	if !allContains {
		staffHidden = false
	}
	tok3824("R2_SECOND_DOC_HIDDEN_FROM_STAFF", staffHidden)

	require.True(t, customerOK, "NotifyCustomer must set audience=customer")
	require.True(t, staffOK, "NotifyStaff must set audience=staff and target org")
	require.True(t, siteOK, "site broadcasts must set audience=staff and site org")
	require.True(t, adminOK, "merchant admin broadcasts must set audience=staff and admin org")
	require.True(t, secondDocCustomer, "second_doc reject notification must have audience=customer")
	require.True(t, staffHidden, "second_doc customer notification must be hidden from staff current and visible in scope=all")
}
