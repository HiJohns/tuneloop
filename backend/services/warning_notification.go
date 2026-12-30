package services

import (
	"log"
	"time"
	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/google/uuid"
)

// SendWarningNotification dispatches notifications for a warning based on its
// level configuration. Returns whether the configured e-mail alert was sent,
// plus any configuration/SMTP error (#1898).
func SendWarningNotification(warning *models.Warning) (bool, error) {
	if warning == nil {
		return false, nil
	}
	level := warning.Level
	notifyRoles := getNotifyRoles(level)
	notifyMethods := getNotifyMethods(level)

	for _, role := range notifyRoles {
		for _, method := range notifyMethods {
			switch method {
			case "system_message":
				sendSystemMessage(warning, role)
			case "wechat":
				sendWechatAlert(warning, role)
			}
		}
	}

	// #1898: the e-mail alert goes to the configured recipients (arbitrary
	// addresses, not roles), at most once per cooldown window.
	sent, _, emailErr := sendWarningEmail(warning)
	// #1909: WeCom robot push (merchant robot first, platform robot fallback).
	// In-app notifications were already written above, so an absent/failing
	// webhook degrades to the built-in notification.
	webhookErr := sendWarningWebhook(warning)
	if emailErr != nil {
		return sent, emailErr
	}
	return sent, webhookErr
}

func getNotifyRoles(level string) []string {
	switch level {
	case models.WarningSeverityHigh:
		return []string{"merchant_admin", "site_admin"}
	case models.WarningSeverityMedium:
		return []string{"site_admin", "site_member"}
	default:
		return []string{"site_member"}
	}
}

func getNotifyMethods(level string) []string {
	switch level {
	case models.WarningSeverityHigh:
		return []string{"system_message", "wechat"}
	case models.WarningSeverityMedium:
		return []string{"system_message", "wechat"}
	default:
		return []string{"system_message"}
	}
}

func sendSystemMessage(warning *models.Warning, role string) {
	db := database.GetDB()
	var members []struct {
		UserID string
	}
	if err := db.Table("site_members").
		Select("user_id").
		Where("site_id = ? AND role = ?", warning.SiteID, role).
		Find(&members).Error; err != nil {
		log.Printf("[WarningNotify] Failed to query members for site %s: %v", warning.SiteID, err)
		return
	}
	// #3824: staff warning notices must target the site's org (fallback to the
	// warning merchant org) so the current-org bell can isolate them.
	orgID := ""
	if warning.SiteID != "" {
		var site struct {
			OrgID string
		}
		if err := db.Table("sites").Select("org_id").Where("id = ?", warning.SiteID).First(&site).Error; err != nil {
			log.Printf("[WarningNotify] Failed to resolve site org for %s: %v", warning.SiteID, err)
		} else {
			orgID = site.OrgID
		}
	}
	if orgID == "" {
		orgID = warning.MerchantID
	}
	if orgID == "" {
		log.Printf("[WarningNotify] missing org_id for warning %s; skip staff notifications", warning.ID)
		return
	}
	for _, m := range members {
		notif := models.Notification{
			ID:        uuid.New().String(),
			TenantID:  warning.MerchantID,
			OrgID:     orgID,
			Audience:  models.NotificationAudienceStaff,
			UserID:    m.UserID,
			Type:      "warning",
			Title:     warning.Reason,
			Content:   warning.Description,
			RefID:     warning.ID,
			RefType:   "warning",
			Status:    "unread",
			CreatedAt: time.Now(),
		}
		if err := db.Create(&notif).Error; err != nil {
			log.Printf("[WarningNotify] Failed to create notification for user %s: %v", m.UserID, err)
		}
	}
}

func sendWechatAlert(warning *models.Warning, role string) {
	log.Printf("[WarningNotify] WeChat alert to %s: warning %s (%s)", role, warning.ID, warning.Reason)
}

// InitWarningScheduler starts a background goroutine for recurring alert dispatch.
func InitWarningScheduler() {
	go func() {
		log.Println("[WarningScheduler] Started (interval: 10m, tick every 10min)")
		ticker := time.NewTicker(10 * time.Minute)
		defer ticker.Stop()

		for range ticker.C {
			resendUnresolved()
		}
	}()
}

func resendUnresolved() {
	db := database.GetDB()

	var warnings []models.Warning
	db.Where("status IN ?", []string{models.WarningStatusOpen, models.WarningStatusAcknowledged}).
		Find(&warnings)

	for _, w := range warnings {
		if _, err := SendWarningNotification(&w); err != nil {
			log.Printf("[WarningScheduler] notify failed warning=%s: %v", w.ID, err)
		}
	}
}
