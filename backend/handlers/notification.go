package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"strings"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

const (
	notificationScopeCurrent = "current"
	notificationScopeAll     = "all"

	notificationGroupAll      = "all"
	notificationGroupCustomer = "customer"
	notificationGroupOrg      = "org"
	notificationGroupLegacy   = "legacy"

	notificationAudienceLegacy = "legacy"
)

type notificationQueryParams struct {
	Scope string
	Group string
}

// parseNotificationQueryParams validates scope/group query parameters
// (#3824). Defaults: scope=current, group=all. group filters are only allowed
// when scope=all.
func parseNotificationQueryParams(c *gin.Context) (notificationQueryParams, bool) {
	scope := strings.TrimSpace(c.DefaultQuery("scope", notificationScopeCurrent))
	if scope == "" {
		scope = notificationScopeCurrent
	}
	group := strings.TrimSpace(c.DefaultQuery("group", notificationGroupAll))
	if group == "" {
		group = notificationGroupAll
	}
	if scope != notificationScopeCurrent && scope != notificationScopeAll {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "invalid scope"})
		return notificationQueryParams{}, false
	}
	switch group {
	case notificationGroupAll, notificationGroupCustomer, notificationGroupOrg, notificationGroupLegacy:
	default:
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "invalid group"})
		return notificationQueryParams{}, false
	}
	if scope == notificationScopeCurrent && group != notificationGroupAll {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "group is only supported with scope=all"})
		return notificationQueryParams{}, false
	}
	return notificationQueryParams{Scope: scope, Group: group}, true
}

// notificationQuery is the single predicate shared by list / unread-count /
// mark-all-read (#3824). The query always pins user_id to the local user and
// bypasses the automatic tenant scope (IdentityCtx) so scope=all can read the
// account's own rows across organizations / zero-tenant customer rows.
func notificationQuery(ctx context.Context, db *gorm.DB, userID, scope, group string) *gorm.DB {
	q := db.WithContext(database.IdentityCtx(ctx)).
		Model(&models.Notification{}).
		Where("notifications.user_id = ?", userID)
	if scope == notificationScopeAll {
		switch group {
		case notificationGroupCustomer:
			q = q.Where("notifications.audience = ?", models.NotificationAudienceCustomer)
		case notificationGroupOrg:
			q = q.Where("notifications.audience = ?", models.NotificationAudienceStaff)
		case notificationGroupLegacy:
			q = q.Where("(notifications.audience IS NULL OR notifications.audience = '')")
		}
		return q
	}
	orgID := middleware.GetOrgID(ctx)
	if orgID == "" {
		return q.Where("notifications.audience = ?", models.NotificationAudienceCustomer)
	}
	return q.Where("notifications.audience = ? AND notifications.org_id = ?", models.NotificationAudienceStaff, orgID)
}

// populateNotificationSources fills response-only audience/source fields
// (#3824). Site/merchant names are resolved in batch (no N+1) under
// IdentityCtx; a failed lookup fails the request instead of returning wrong
// source labels.
func populateNotificationSources(ctx context.Context, db *gorm.DB, notifications []models.Notification) error {
	orgIDs := make([]string, 0)
	seen := map[string]bool{}
	for i := range notifications {
		n := &notifications[i]
		if n.Audience == "" {
			n.Audience = notificationAudienceLegacy
		}
		switch n.Audience {
		case models.NotificationAudienceCustomer:
			n.SourceGroup = "customer"
			n.SourceType = "customer"
			n.SourceName = "顾客"
			n.SourceID = ""
		case models.NotificationAudienceStaff:
			n.SourceGroup = "org"
			n.SourceID = n.OrgID
			if n.OrgID != "" && !seen[n.OrgID] {
				seen[n.OrgID] = true
				orgIDs = append(orgIDs, n.OrgID)
			}
		default:
			n.Audience = notificationAudienceLegacy
			n.SourceGroup = "legacy"
			n.SourceType = "legacy"
			n.SourceName = "历史通知"
			n.SourceID = ""
		}
	}
	if len(orgIDs) == 0 {
		return nil
	}
	idb := db.WithContext(database.IdentityCtx(ctx))
	var sites []struct {
		OrgID string
		Name  string
	}
	if err := idb.Table("sites").Select("org_id, name").Where("org_id IN ?", orgIDs).Find(&sites).Error; err != nil {
		return fmt.Errorf("query site source names: %w", err)
	}
	siteNames := make(map[string]string, len(sites))
	for _, s := range sites {
		if s.OrgID != "" {
			siteNames[s.OrgID] = s.Name
		}
	}
	var merchants []struct {
		OrgID string
		Name  string
	}
	if err := idb.Table("merchants").Select("org_id, name").Where("org_id IN ?", orgIDs).Find(&merchants).Error; err != nil {
		return fmt.Errorf("query merchant source names: %w", err)
	}
	merchantNames := make(map[string]string, len(merchants))
	for _, m := range merchants {
		if m.OrgID != "" {
			merchantNames[m.OrgID] = m.Name
		}
	}
	for i := range notifications {
		n := &notifications[i]
		if n.Audience != models.NotificationAudienceStaff {
			continue
		}
		if name, ok := siteNames[n.OrgID]; ok && name != "" {
			n.SourceType = "site"
			n.SourceName = name
		} else if name, ok := merchantNames[n.OrgID]; ok && name != "" {
			n.SourceType = "merchant"
			n.SourceName = name
		} else {
			n.SourceType = "org"
			n.SourceName = "组织"
		}
	}
	return nil
}

func GetNotifications(c *gin.Context) {
	ctx := c.Request.Context()

	params, ok := parseNotificationQueryParams(c)
	if !ok {
		return
	}

	db := database.GetDB().WithContext(ctx)

	// #1742: notifications.user_id stores the LOCAL users.id; the JWT sub is
	// the IAM-side id. Resolve via read-only reverse lookup. No local record
	// → empty list (never a shadow-user write on a read path).
	userID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to resolve user",
		})
		return
	}

	notifications := []models.Notification{}
	if userID != "" {
		q := notificationQuery(ctx, db, userID, params.Scope, params.Group)
		if err := q.Order("created_at DESC").Find(&notifications).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "Failed to fetch notifications",
			})
			return
		}
		if err := populateNotificationSources(ctx, db, notifications); err != nil {
			log.Printf("[GetNotifications] Failed to populate sources: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "Failed to fetch notifications",
			})
			return
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list": notifications,
		},
	})
}

func GetUnreadCount(c *gin.Context) {
	ctx := c.Request.Context()

	params, ok := parseNotificationQueryParams(c)
	if !ok {
		return
	}

	db := database.GetDB().WithContext(ctx)

	// #1742: resolve local id (see GetNotifications).
	userID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to resolve user",
		})
		return
	}

	count := int64(0)
	if userID != "" {
		if err := notificationQuery(ctx, db, userID, params.Scope, params.Group).
			Where("notifications.status = ?", "unread").
			Count(&count).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "Failed to count unread notifications",
			})
			return
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"count": count,
		},
	})
}

func MarkAllNotificationsRead(c *gin.Context) {
	ctx := c.Request.Context()

	params, ok := parseNotificationQueryParams(c)
	if !ok {
		return
	}

	db := database.GetDB().WithContext(ctx)

	// #1742: resolve local id (see GetNotifications). No local record →
	// nothing to mark; respond idempotent success.
	userID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to resolve user",
		})
		return
	}

	if userID != "" {
		if err := notificationQuery(ctx, db, userID, params.Scope, params.Group).
			Where("notifications.status = ?", "unread").
			Update("status", "read").Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "Failed to mark all notifications as read",
			})
			return
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
	})
}

func GetNotificationDetail(c *gin.Context) {
	notificationID := c.Param("id")
	ctx := c.Request.Context()

	db := database.GetDB().WithContext(ctx)
	idb := database.GetDB().WithContext(database.IdentityCtx(ctx))

	// #1742: resolve local id (see GetNotifications).
	userID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to resolve user",
		})
		return
	}

	if userID == "" {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "notification not found"})
		return
	}

	// #3824: owner lookup uses IdentityCtx + explicit user_id (all-messages view
	// is cross-org/zero-tenant); never widens beyond the current user's rows.
	var notification models.Notification
	if err := idb.Where("id = ? AND user_id = ?", notificationID, userID).First(&notification).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "notification not found"})
		return
	}
	withSource := []models.Notification{notification}
	if err := populateNotificationSources(ctx, db, withSource); err != nil {
		log.Printf("[GetNotificationDetail] Failed to populate sources: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "Failed to load notification"})
		return
	}
	notification = withSource[0]

	ref := gin.H{"type": notification.RefType}

	switch notification.RefType {
	case "damage_report":
		var damageReport models.DamageReport
		if err := db.Where("id = ?", notification.RefID).First(&damageReport).Error; err == nil {
			ref["damage_report"] = damageReport

			var order models.Order
			if err := db.Where("id = ?", damageReport.LeaseID).First(&order).Error; err == nil {
				ref["order"] = order
				// #1858: 挂载与订单详情同源的 damage 预览（refund/shortfall/
				// actual_rent 等），使消息详情能正确展示结算方向与同意后分流，
				// 不再因缺数据而把退款单误导向付款页。
				var pbData interface{}
				if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
					var pb map[string]interface{}
					if err := json.Unmarshal([]byte(*order.PricingBreakdown), &pb); err == nil {
						pbData = pb
					}
				}
				settlementData := fetchSettlementData(db, order.ID)
				damageData, damageErr := buildDamagePanelData(db, &order, &damageReport, settlementData, pbData)
				if damageErr != nil {
					log.Printf("[GetNotificationDetail] build damage panel failed for order %s: %v", order.ID, damageErr)
					c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "定损结算计算失败，请稍后重试"})
					return
				}
				ref["damage"] = damageData
			}
		}
	case "appeal":
		var appeal models.Appeal
		if err := db.Where("id = ?", notification.RefID).First(&appeal).Error; err == nil {
			ref["appeal"] = appeal

			var damageReport models.DamageReport
			if err := db.Where("id = ?", appeal.DamageReportID).First(&damageReport).Error; err == nil {
				ref["damage_report"] = damageReport
			}
		}
	}

	if notification.ActionData != nil && *notification.ActionData != "" {
		var parsed map[string]interface{}
		if err := json.Unmarshal([]byte(*notification.ActionData), &parsed); err == nil {
			for k, v := range parsed {
				ref[k] = v
			}
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"notification": notification,
			"ref":          ref,
		},
	})
}

func MarkNotificationRead(c *gin.Context) {
	notificationID := c.Param("id")
	ctx := c.Request.Context()

	db := database.GetDB().WithContext(database.IdentityCtx(ctx))

	// #1742: resolve local id (see GetNotifications). No local record →
	// nothing to mark; respond idempotent success.
	userID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to resolve user",
		})
		return
	}

	if userID != "" {
		if err := db.Model(&models.Notification{}).Where("id = ? AND user_id = ?", notificationID, userID).Update("status", "read").Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "Failed to mark notification as read",
			})
			return
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
	})
}

func GetInstrumentPhotoSpecs(c *gin.Context) {
	categoryID := c.Param("category_id")

	db := database.GetDB()

	var spec models.InstrumentPhotoSpec
	if err := db.Where("category_id = ?", categoryID).First(&spec).Error; err != nil {
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"photo_requirements": []interface{}{},
			},
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"photo_requirements": spec.PhotoRequirements,
		},
	})
}
