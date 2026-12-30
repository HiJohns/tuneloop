package services

import (
	"log"
	"time"
	"tuneloop-backend/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// #3824: notification creation requires an explicit audience. customer notices
// belong to the personal (no-org) context; staff notices must carry the target
// login organization so the current-org bell never mixes in customer notices.
func NotifyCustomer(db *gorm.DB, tenantID, userID, ntype, title, content, refID, refType string, action ...string) {
	notifyForAudience(db, models.NotificationAudienceCustomer, tenantID, "", userID, ntype, title, content, refID, refType, action...)
}

// NotifyStaff creates a work notification addressed to a user's org context.
// A missing org_id is rejected explicitly (staff rows without an org would be
// invisible in every current-org view, so creating them would silently drop).
func NotifyStaff(db *gorm.DB, tenantID, orgID, userID, ntype, title, content, refID, refType string, action ...string) {
	if orgID == "" {
		log.Printf("[NotifyStaff] missing org_id; skip notification for user %s (type=%s, ref=%s)", userID, ntype, refID)
		return
	}
	notifyForAudience(db, models.NotificationAudienceStaff, tenantID, orgID, userID, ntype, title, content, refID, refType, action...)
}

func notifyForAudience(db *gorm.DB, audience, tenantID, orgID, userID, ntype, title, content, refID, refType string, action ...string) {
	actionType := "info"
	if len(action) > 0 && action[0] != "" {
		actionType = action[0]
	}
	notif := models.Notification{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrgID:      orgID,
		Audience:   audience,
		UserID:     userID,
		Type:       ntype,
		Title:      title,
		Content:    content,
		RefID:      refID,
		RefType:    refType,
		ActionType: actionType,
		Status:     "unread",
		CreatedAt:  time.Now(),
	}
	if err := notifyCreate(db, &notif); err != nil {
		log.Printf("[Notify] Failed to create %s notification for user %s: %v", audience, userID, err)
		return
	}
	log.Printf("[Notify] WeChat stub: would send template message to user %s (type=%s, ref=%s)", userID, ntype, refID)
}

// notifyCreate inserts a notification, omitting org_id when empty
// (notifications.org_id is a uuid column — empty string raises SQLSTATE
// 22P02; NULL is the correct value for customer notifications).
func notifyCreate(db *gorm.DB, notif *models.Notification) error {
	if notif.OrgID == "" {
		return db.Omit("org_id").Create(notif).Error
	}
	return db.Create(notif).Error
}

func resolveSiteOrgID(db *gorm.DB, siteID string) string {
	if siteID == "" {
		return ""
	}
	var site struct {
		OrgID string
	}
	if err := db.Table("sites").Select("org_id").Where("id = ?", siteID).First(&site).Error; err != nil {
		log.Printf("[Notify] Failed to resolve org_id for site %s: %v", siteID, err)
		return ""
	}
	return site.OrgID
}

// NotifyUsersBySite sends a notification to all site_members with the given roles at a site.
func NotifyUsersBySite(db *gorm.DB, tenantID, siteID, ntype, title, content, refID, refType string, roles []string) {
	var members []struct {
		UserID string
	}
	if err := db.Table("site_members").
		Select("user_id").
		Where("site_id = ? AND role IN ?", siteID, roles).
		Find(&members).Error; err != nil {
		log.Printf("[NotifyUsersBySite] Failed to query site_members for site %s: %v", siteID, err)
		return
	}
	orgID := resolveSiteOrgID(db, siteID)
	if orgID == "" {
		log.Printf("[NotifyUsersBySite] site %s has no org_id; skip staff notifications", siteID)
		return
	}
	for _, m := range members {
		NotifyStaff(db, tenantID, orgID, m.UserID, ntype, title, content, refID, refType)
	}
}

// NotifyUsersBySiteWithAction sends notifications to site members with
// ActionType and ActionData support (for action buttons on MessageDetail).
func NotifyUsersBySiteWithAction(db *gorm.DB, tenantID, siteID, ntype, title, content, refID, refType string, roles []string, actionType string, actionData *string) {
	var members []struct {
		UserID string
	}
	if err := db.Table("site_members").
		Select("user_id").
		Where("site_id = ? AND role IN ?", siteID, roles).
		Find(&members).Error; err != nil {
		log.Printf("[NotifyUsersBySiteWithAction] Failed to query site_members for site %s: %v", siteID, err)
		return
	}
	orgID := resolveSiteOrgID(db, siteID)
	if orgID == "" {
		log.Printf("[NotifyUsersBySiteWithAction] site %s has no org_id; skip staff notifications", siteID)
		return
	}
	for _, m := range members {
		notif := models.Notification{
			ID:         uuid.New().String(),
			TenantID:   tenantID,
			OrgID:      orgID,
			Audience:   models.NotificationAudienceStaff,
			UserID:     m.UserID,
			Type:       ntype,
			Title:      title,
			Content:    content,
			RefID:      refID,
			RefType:    refType,
			ActionType: actionType,
			ActionData: actionData,
			Status:     "unread",
			CreatedAt:  time.Now(),
		}
		if err := notifyCreate(db, &notif); err != nil {
			log.Printf("[NotifyUsersBySiteWithAction] Failed to create notification for user %s: %v", m.UserID, err)
		}
	}
}

// NotifyTechniciansOfSite sends a notification to all repair_technicians at a site.
func NotifyTechniciansOfSite(db *gorm.DB, tenantID, siteID, ntype, title, content, refID, refType string) {
	NotifyUsersBySite(db, tenantID, siteID, ntype, title, content, refID, refType, []string{"repair_technician"})
}

// NotifyMerchantAdmins sends a notification to all merchant admin users within a tenant.
// Optional variadic args (mirroring NotifyCustomer): actionType string, actionData *string.
func NotifyMerchantAdmins(db *gorm.DB, tenantID, ntype, title, content, refID, refType string, action ...interface{}) {
	var admins []struct {
		ID    string
		OrgID string
	}
	if err := db.Table("users").
		Select("id, org_id").
		Where("tenant_id = ? AND role IN ?", tenantID, []string{"OWNER", "ADMIN"}).
		Find(&admins).Error; err != nil {
		log.Printf("[NotifyMerchantAdmins] Failed to query admins for tenant %s: %v", tenantID, err)
		return
	}
	actionType := "info"
	var actionData *string
	if len(action) > 0 {
		if v, ok := action[0].(string); ok && v != "" {
			actionType = v
		}
	}
	if len(action) > 1 {
		if v, ok := action[1].(*string); ok {
			actionData = v
		}
	}
	for _, a := range admins {
		orgID := a.OrgID
		if orgID == "" {
			orgID = tenantID
		}
		if orgID == "" {
			log.Printf("[NotifyMerchantAdmins] admin %s has no org_id/tenant_id; skip", a.ID)
			continue
		}
		notif := models.Notification{
			ID:         uuid.New().String(),
			TenantID:   tenantID,
			OrgID:      orgID,
			Audience:   models.NotificationAudienceStaff,
			UserID:     a.ID,
			Type:       ntype,
			Title:      title,
			Content:    content,
			RefID:      refID,
			RefType:    refType,
			ActionType: actionType,
			ActionData: actionData,
			Status:     "unread",
			CreatedAt:  time.Now(),
		}
		if err := notifyCreate(db, &notif); err != nil {
			log.Printf("[NotifyMerchantAdmins] Failed to create notification for user %s: %v", a.ID, err)
		}
	}
}
