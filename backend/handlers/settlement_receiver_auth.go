package handlers

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"log"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	settlementReceiverTypePersonal  = "personal_openid"
	settlementReceiverAuthPage      = "pages-weapp/settlement-receiver-auth/index"
	settlementReceiverAuthPending   = "pending"
	settlementReceiverAuthOK        = "authorized"
	settlementReceiverAuthCancelled = "cancelled"
	settlementReceiverAuthExpired   = "expired"
)

// maskSettlementOpenid is the single masking implementation for personal
// settlement receiver openids (#3817). Raw openids are never returned by APIs.
func maskSettlementOpenid(openid string) string {
	runes := []rune(openid)
	n := len(runes)
	switch {
	case n == 0:
		return ""
	case n >= 10:
		return string(runes[:4]) + "****" + string(runes[n-4:])
	case n >= 5:
		return string(runes[:2]) + "***" + string(runes[n-2:])
	default:
		return "****"
	}
}

func newSettlementReceiverToken() (string, error) {
	buf := make([]byte, 12)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return "psr_" + hex.EncodeToString(buf), nil
}

func resolveSettlementMerchantForAuth(c *gin.Context) (models.Merchant, bool) {
	merchantID := c.Param("id")
	if merchantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "merchant id required"})
		return models.Merchant{}, false
	}
	db := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context()))
	var merchant models.Merchant
	if err := db.Where("id = ?", merchantID).First(&merchant).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "merchant not found"})
		return models.Merchant{}, false
	}
	if !settlementConfigAllowed(c, merchant) {
		return models.Merchant{}, false
	}
	if merchant.OrgID == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "merchant org anchor is missing"})
		return models.Merchant{}, false
	}
	return merchant, true
}

func expireSettlementReceiverAuth(db *gorm.DB, row *models.SettlementReceiverAuth, now time.Time) bool {
	if row == nil {
		return false
	}
	if (row.Status == settlementReceiverAuthPending || row.Status == settlementReceiverAuthOK) && !now.Before(row.ExpiresAt) {
		row.Status = settlementReceiverAuthExpired
		row.UpdatedAt = now
		_ = db.Model(&models.SettlementReceiverAuth{}).
			Where("id = ?", row.ID).
			Updates(map[string]interface{}{"status": settlementReceiverAuthExpired, "updated_at": now}).Error
		return true
	}
	return false
}

// CreateSettlementReceiverAuth creates a QR authorization session for a
// personal settlement receiver.
// POST /api/admin/merchant/:id/settlement/receiver-auth
func CreateSettlementReceiverAuth(c *gin.Context) {
	merchant, ok := resolveSettlementMerchantForAuth(c)
	if !ok {
		return
	}
	tenantID := merchant.OrgID
	now := time.Now()

	token, err := newSettlementReceiverToken()
	if err != nil {
		log.Printf("[SettlementReceiverAuth] token generation failed merchant=%s: %v", merchant.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "生成授权二维码失败，请稍后重试"})
		return
	}

	accessToken, err := services.GetWxAccessToken()
	if err != nil {
		log.Printf("[SettlementReceiverAuth] wechat access token failed merchant=%s: %v", merchant.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "生成授权二维码失败，请稍后重试"})
		return
	}
	wxacode, err := services.GetWxacodeUnlimited(accessToken, token, settlementReceiverAuthPage, services.GetWxEnvVersion())
	if err != nil || len(wxacode) == 0 {
		log.Printf("[SettlementReceiverAuth] wxacode generation failed merchant=%s: %v", merchant.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "生成授权二维码失败，请稍后重试"})
		return
	}

	row := models.SettlementReceiverAuth{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		MerchantID: merchant.ID,
		Token:      token,
		Status:     settlementReceiverAuthPending,
		ExpiresAt:  now.Add(5 * time.Minute),
		CreatedBy:  middleware.GetUserID(c.Request.Context()),
		CreatedAt:  now,
		UpdatedAt:  now,
	}

	db := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context()))
	tx := db.Begin()
	if tx.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "生成授权二维码失败，请稍后重试"})
		return
	}
	if err := tx.Model(&models.SettlementReceiverAuth{}).
		Where("tenant_id = ? AND status = ?", tenantID, settlementReceiverAuthPending).
		Updates(map[string]interface{}{
			"status":       settlementReceiverAuthCancelled,
			"cancelled_at": now,
			"updated_at":   now,
		}).Error; err != nil {
		tx.Rollback()
		log.Printf("[SettlementReceiverAuth] cancel previous pending failed merchant=%s: %v", merchant.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "生成授权二维码失败，请稍后重试"})
		return
	}
	if err := tx.Create(&row).Error; err != nil {
		tx.Rollback()
		log.Printf("[SettlementReceiverAuth] create session failed merchant=%s: %v", merchant.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "生成授权二维码失败，请稍后重试"})
		return
	}
	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "生成授权二维码失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"auth_id":                 row.ID,
			"status":                  row.Status,
			"wxacode_base64":          base64.StdEncoding.EncodeToString(wxacode),
			"expires_at":              row.ExpiresAt,
			"receiver_name":           "",
			"receiver_account_masked": "",
		},
	})
}

// GetSettlementReceiverAuth polls a QR authorization session status.
// GET /api/admin/merchant/:id/settlement/receiver-auth/:auth_id
func GetSettlementReceiverAuth(c *gin.Context) {
	merchant, ok := resolveSettlementMerchantForAuth(c)
	if !ok {
		return
	}
	authID := c.Param("auth_id")
	if authID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "auth id required"})
		return
	}
	now := time.Now()
	db := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context()))
	var row models.SettlementReceiverAuth
	if err := db.Where("id = ? AND tenant_id = ?", authID, merchant.OrgID).First(&row).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "授权会话不存在"})
		return
	}
	expireSettlementReceiverAuth(db, &row, now)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"auth_id":                 row.ID,
			"status":                  row.Status,
			"receiver_name":           row.ReceiverName,
			"receiver_account_masked": row.ReceiverAccountMasked,
			"expires_at":              row.ExpiresAt,
		},
	})
}

type confirmSettlementReceiverAuthRequest struct {
	WxCode       string `json:"wx_code"`
	ReceiverName string `json:"receiver_name"`
}

// ConfirmSettlementReceiverAuth exchanges the WeChat login code server-side
// and marks the QR session authorized. Any client-supplied openid is ignored.
// POST /api/public/settlement-receiver-auth/:token/confirm
func ConfirmSettlementReceiverAuth(c *gin.Context) {
	token := strings.TrimSpace(c.Param("token"))
	if token == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码无效或已过期，请重新生成"})
		return
	}

	var req confirmSettlementReceiverAuthRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	req.WxCode = strings.TrimSpace(req.WxCode)
	if req.WxCode == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "缺少微信授权码，请重新扫码"})
		return
	}

	db := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context()))
	var pre models.SettlementReceiverAuth
	if err := db.Where("token = ?", token).First(&pre).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码无效或已过期，请重新生成"})
		return
	}

	iamSvc := services.NewIAMService()
	accounts, err := iamSvc.WxAccounts(req.WxCode)
	if err != nil || accounts == nil || strings.TrimSpace(accounts.OpenID) == "" {
		log.Printf("[SettlementReceiverAuth] IAM wx-accounts exchange failed: %v", err)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": "微信授权失败，请稍后重试"})
		return
	}
	openid := strings.TrimSpace(accounts.OpenID)
	if openid == "" {
		c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": "微信授权失败，请稍后重试"})
		return
	}

	name := strings.TrimSpace(req.ReceiverName)
	if name == "" && len(accounts.Accounts) > 0 {
		if v := strings.TrimSpace(accounts.Accounts[0].Name); v != "" {
			name = v
		} else if v := strings.TrimSpace(accounts.Accounts[0].Nickname); v != "" {
			name = v
		}
	}
	if name == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写收款人姓名"})
		return
	}
	if utf8.RuneCountInString(name) > 50 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "收款人姓名不能超过 50 个字符"})
		return
	}

	now := time.Now()
	tx := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context())).Begin()
	if tx.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "确认授权失败，请稍后重试"})
		return
	}
	var row models.SettlementReceiverAuth
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("token = ?", token).First(&row).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码无效或已过期，请重新生成"})
		return
	}

	switch row.Status {
	case settlementReceiverAuthOK:
		if expireSettlementReceiverAuth(tx, &row, now) {
			if err := tx.Commit().Error; err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "确认授权失败，请稍后重试"})
				return
			}
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码已过期，请重新生成"})
			return
		}
		if row.ReceiverOpenID != openid {
			tx.Rollback()
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该二维码已被使用，请重新生成"})
			return
		}
		if err := tx.Commit().Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "确认授权失败，请稍后重试"})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"status":                  settlementReceiverAuthOK,
				"receiver_name":           row.ReceiverName,
				"receiver_account_masked": row.ReceiverAccountMasked,
			},
		})
		return
	case settlementReceiverAuthPending:
		if expireSettlementReceiverAuth(tx, &row, now) {
			if err := tx.Commit().Error; err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "确认授权失败，请稍后重试"})
				return
			}
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码已过期，请重新生成"})
			return
		}
		row.ReceiverOpenID = openid
		row.ReceiverName = name
		row.ReceiverAccountMasked = maskSettlementOpenid(openid)
		row.Status = settlementReceiverAuthOK
		row.AuthorizedAt = &now
		row.ExpiresAt = now.Add(30 * time.Minute)
		row.UpdatedAt = now
		if err := tx.Save(&row).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "确认授权失败，请稍后重试"})
			return
		}
		if err := tx.Commit().Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "确认授权失败，请稍后重试"})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"status":                  settlementReceiverAuthOK,
				"receiver_name":           row.ReceiverName,
				"receiver_account_masked": row.ReceiverAccountMasked,
			},
		})
		return
	case settlementReceiverAuthCancelled:
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权已取消，请重新生成二维码"})
		return
	case settlementReceiverAuthExpired:
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码已过期，请重新生成"})
		return
	default:
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码无效或已过期，请重新生成"})
		return
	}
}

// CancelSettlementReceiverAuth cancels a pending QR authorization session.
// POST /api/public/settlement-receiver-auth/:token/cancel
func CancelSettlementReceiverAuth(c *gin.Context) {
	token := strings.TrimSpace(c.Param("token"))
	if token == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码无效或已过期，请重新生成"})
		return
	}
	now := time.Now()
	tx := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context())).Begin()
	if tx.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消授权失败，请稍后重试"})
		return
	}
	var row models.SettlementReceiverAuth
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("token = ?", token).First(&row).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码无效或已过期，请重新生成"})
		return
	}

	switch row.Status {
	case settlementReceiverAuthCancelled:
		tx.Rollback()
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"status": settlementReceiverAuthCancelled}})
		return
	case settlementReceiverAuthOK:
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "已完成授权，无法取消"})
		return
	case settlementReceiverAuthExpired:
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码已过期，请重新生成"})
		return
	case settlementReceiverAuthPending:
		if expireSettlementReceiverAuth(tx, &row, now) {
			if err := tx.Commit().Error; err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消授权失败，请稍后重试"})
				return
			}
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码已过期，请重新生成"})
			return
		}
		row.Status = settlementReceiverAuthCancelled
		row.CancelledAt = &now
		row.UpdatedAt = now
		if err := tx.Save(&row).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消授权失败，请稍后重试"})
			return
		}
		if err := tx.Commit().Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消授权失败，请稍后重试"})
			return
		}
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"status": settlementReceiverAuthCancelled}})
		return
	default:
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权二维码无效或已过期，请重新生成"})
		return
	}
}
