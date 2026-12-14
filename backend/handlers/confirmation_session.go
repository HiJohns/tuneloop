package handlers

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"net/http"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// ConfirmationSessionHandler handles confirmation session lifecycle
type ConfirmationSessionHandler struct {
	// Can hold dependencies like notification service
}

// NewConfirmationSessionHandler creates a new handler
func NewConfirmationSessionHandler() *ConfirmationSessionHandler {
	return &ConfirmationSessionHandler{}
}

// confirmableStatuses 是「可被翻转为 confirmed」的唯一白名单（#2576 D1）：
//   - waiting = 等待用户确认；
//   - failed  = IAM 已确认但动作执行失败，允许重试。
//
// rejected（用户显式否决）与 expired（IAM 24h 超时）永不进入集合。
var confirmableStatuses = map[string]bool{
	"waiting": true,
	"failed":  true,
}

// confirmableStatusOrder 固定白名单的 canonical 顺序（CAS 谓词取值顺序稳定）。
var confirmableStatusOrder = []string{"waiting", "failed"}

// ConfirmableStatuses 返回可确认状态切片（供条件更新谓词使用）。
// 调用点禁止重复书写状态字面量——判定与写入必须共用本白名单（#2576 D1/D2）。
func ConfirmableStatuses() []string {
	out := make([]string, 0, len(confirmableStatusOrder))
	for _, status := range confirmableStatusOrder {
		if confirmableStatuses[status] {
			out = append(out, status)
		}
	}
	return out
}

// CreateConfirmationSession POST /api/confirmation-sessions
func (h *ConfirmationSessionHandler) Create(c *gin.Context) {
	var req struct {
		UserID         string `json:"user_id" binding:"required"`
		ConfirmType    string `json:"confirm_type" binding:"required,oneof=email phone"`
		ConfirmTarget  string `json:"confirm_target" binding:"required"`
		MerchantID     string `json:"merchant_id"`
		ActionType     string `json:"action_type" binding:"required,oneof=merchant_admin site_manager site_staff"`
		ActionTargetID string `json:"action_target_id"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)

	if tenantID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "tenant not authenticated"})
		return
	}

	// Verify user exists
	db := database.GetDB().WithContext(ctx)
	var user models.User
	if err := db.Where("id = ? AND tenant_id = ? AND deleted_at IS NULL", req.UserID, tenantID).First(&user).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query user"})
		}
		return
	}

	// Generate unique token
	token, err := generateSecureToken(32)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to generate token"})
		return
	}

	// Calculate expiration (24 hours from now)
	expiresAt := time.Now().Add(24 * time.Hour)

	// Create confirmation session
	session := models.ConfirmationSession{
		ID:             uuid.New().String(),
		TenantID:       tenantID,
		OrgID:          orgID,
		UserID:         req.UserID,
		ConfirmType:    req.ConfirmType,
		ConfirmTarget:  req.ConfirmTarget,
		MerchantID:     req.MerchantID,
		ActionType:     req.ActionType,
		ActionTargetID: req.ActionTargetID,
		Status:         "waiting",
		Token:          token,
		ExpiresAt:      expiresAt,
	}

	if err := db.Create(&session).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create session"})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"code": 20100,
		"data": gin.H{
			"id":         session.ID,
			"user_id":    session.UserID,
			"status":     session.Status,
			"token":      session.Token,
			"expires_at": session.ExpiresAt,
		},
	})
}

// GetConfirmationSession GET /api/confirmation-sessions/:id
func (h *ConfirmationSessionHandler) Get(c *gin.Context) {
	id := c.Param("id")
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "session id is required"})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)
	var session models.ConfirmationSession
	if err := db.Where("id = ? AND tenant_id = ?", id, tenantID).First(&session).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "session not found"})
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query session"})
		}
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"id":               session.ID,
			"user_id":          session.UserID,
			"confirm_type":     session.ConfirmType,
			"confirm_target":   session.ConfirmTarget,
			"merchant_id":      session.MerchantID,
			"action_type":      session.ActionType,
			"action_target_id": session.ActionTargetID,
			"status":           session.Status,
			"message":          session.Message,
			"expires_at":       session.ExpiresAt,
			"confirmed_at":     session.ConfirmedAt,
			"created_at":       session.CreatedAt,
		},
	})
}

// ConfirmConfirmationSession POST /api/confirmation-sessions/:id/confirm
func (h *ConfirmationSessionHandler) Confirm(c *gin.Context) {
	id := c.Param("id")
	token := c.Query("token")

	if id == "" || token == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "session id and token are required"})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)
	var session models.ConfirmationSession

	// Find session with token
	if err := db.Where("id = ? AND tenant_id = ? AND token = ?", id, tenantID, token).First(&session).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "invalid session or token"})
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to verify session"})
		}
		return
	}

	// #2576 D2：状态转移判定压进写操作本身（条件更新 / CAS），禁止「读到什么就写什么」
	// 的整行 Save。只有白名单（waiting/failed）且未过期的会话能被翻转为 confirmed；
	// rejected / expired / 未知状态在 SQL 层就不可能命中，因此不会执行动作。
	now := time.Now()
	res := db.Model(&models.ConfirmationSession{}).
		Where("id = ? AND tenant_id = ? AND token = ? AND status IN ? AND expires_at > ?",
			id, tenantID, token, ConfirmableStatuses(), now).
		Updates(map[string]any{
			"status":       "confirmed",
			"confirmed_at": now,
			"updated_at":   now,
		})
	if res.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to confirm session"})
		return
	}

	if res.RowsAffected == 0 {
		// 未命中：只重读分类，不写状态、不执行动作（#2576 D3 判定顺序）。
		var current models.ConfirmationSession
		if err := db.Where("id = ? AND tenant_id = ? AND token = ?", id, tenantID, token).
			First(&current).Error; err != nil {
			if err == gorm.ErrRecordNotFound {
				c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "invalid session or token"})
			} else {
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to verify session"})
			}
			return
		}
		switch {
		case now.After(current.ExpiresAt):
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "confirmation link has expired"})
		case current.Status == "confirmed":
			c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "already confirmed"})
		case current.Status == "rejected":
			c.JSON(http.StatusConflict, gin.H{"code": 40901, "message": "session already rejected"})
		default:
			c.JSON(http.StatusConflict, gin.H{"code": 40901, "message": "session is not confirmable"})
		}
		return
	}

	// CAS 命中：状态已由 waiting/failed 转为 confirmed，执行一次动作。
	session.Status = "confirmed"
	session.ConfirmedAt = &now

	if err := h.executeAction(&session); err != nil {
		// #3233 W5：跨商户身份 = 409 + 40904，且**不写拒绝终态**：撤销上面 CAS
		// 写入的 confirmed，会话回到 waiting（便于改走正确商户）。
		if errors.Is(err, ErrCrossMerchantIdentity) {
			reset := db.Model(&models.ConfirmationSession{}).
				Where("id = ? AND status = ?", session.ID, "confirmed").
				Updates(map[string]any{"status": "waiting", "confirmed_at": nil, "updated_at": time.Now()})
			if reset.Error != nil {
				log.Printf("[Confirm] CRITICAL: failed to revert session %s to waiting after cross-merchant rejection: %v", session.ID, reset.Error)
			}
			c.JSON(http.StatusConflict, gin.H{"code": 40904, "message": CrossMerchantIdentityRejectMessage})
			return
		}
		// #2542: the session was already persisted as "confirmed" above; a failed
		// action must not leave that receipt behind.
		failSession(db, &session, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to execute action: " + err.Error()})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "successfully confirmed and action executed",
	})
}

// RejectConfirmationSession POST /api/confirmation-sessions/:id/reject
func (h *ConfirmationSessionHandler) Reject(c *gin.Context) {
	id := c.Param("id")

	var req struct {
		Token string `json:"token" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)

	// Verify session exists and matches token (404 only; the guard below decides
	// whether the write is allowed).
	var session models.ConfirmationSession
	if err := db.Where("id = ? AND tenant_id = ? AND token = ?", id, tenantID, req.Token).First(&session).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "invalid session or token"})
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to verify session"})
		}
		return
	}

	// #2575 D8: the only write point is a conditional UPDATE. It is the guard and
	// the write in one statement, so a concurrent Confirm cannot interleave with a
	// read-decide-write window (the old code could flip a confirmed session back
	// to rejected after the action had already run).
	now := time.Now()
	result := db.Model(&models.ConfirmationSession{}).
		Where("id = ? AND tenant_id = ? AND token = ? AND status = ? AND expires_at > ?",
			id, tenantID, req.Token, "waiting", now).
		Updates(map[string]interface{}{"status": "rejected"})
	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to reject session"})
		return
	}

	if result.RowsAffected == 1 {
		c.JSON(http.StatusOK, gin.H{
			"code":    20000,
			"message": "successfully rejected",
		})
		return
	}

	// RowsAffected == 0 means the guard rejected the write. Never write here:
	// re-read only to classify the response (expired → 40002, then status).
	var current models.ConfirmationSession
	if err := db.Where("id = ? AND tenant_id = ? AND token = ?", id, tenantID, req.Token).First(&current).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "invalid session or token"})
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to verify session"})
		}
		return
	}

	// D2: expiry is checked first so the response matches Confirm's semantics.
	if now.After(current.ExpiresAt) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "confirmation link has expired"})
		return
	}

	switch current.Status {
	case "rejected":
		c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "already rejected"})
	case "confirmed":
		c.JSON(http.StatusConflict, gin.H{"code": 40901, "message": "session already confirmed"})
	default:
		// failed / expired / unknown / empty: never rewrite (D4).
		c.JSON(http.StatusConflict, gin.H{"code": 40901, "message": "session is not rejectable"})
	}
}

// generateSecureToken generates a cryptographically secure random token of specified length
func generateSecureToken(length int) (string, error) {
	bytes := make([]byte, length)
	if _, err := rand.Read(bytes); err != nil {
		return "", err
	}
	return hex.EncodeToString(bytes), nil
}

// IAMConfirmationCallback GET /api/iam/confirmation-callback
func (h *ConfirmationSessionHandler) IAMConfirmationCallback(c *gin.Context) {
	sessionID := c.Query("session")
	result := c.Query("result")
	confirmType := c.Query("confirm_type")

	if sessionID == "" || result == "" {
		c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=missing_parameters")
		return
	}

	log.Printf("[IAMCallback] Received callback: session=%s, result=%s, confirm_type=%s", sessionID, result, confirmType)

	db := database.GetDB()

	var session models.ConfirmationSession
	if err := db.Where("iam_session_id = ? OR id = ?", sessionID, sessionID).First(&session).Error; err != nil {
		log.Printf("[IAMCallback] Session not found: %s", sessionID)
		c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=session_not_found")
		return
	}

	now := time.Now()

	switch result {
	case "accept":
		// #2576 D5：与 Confirm 共用同一白名单，但**不校验** expires_at（IAM 是确认事实
		// 权威）；同时保证「已 confirmed 的会话不重复执行动作」。
		res := db.Model(&models.ConfirmationSession{}).
			Where("id = ? AND status IN ?", session.ID, ConfirmableStatuses()).
			Updates(map[string]any{
				"status":       "confirmed",
				"confirmed_at": now,
				"message":      "Confirmed via IAM callback",
				"updated_at":   now,
			})
		if res.Error != nil {
			log.Printf("[IAMCallback] Failed to update session: %v", res.Error)
			c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=save_failed")
			return
		}

		if res.RowsAffected == 0 {
			// 未命中：只重读分类，绝不把 rejected/expired 翻回 confirmed，
			// 也不对已 confirmed 的会话重复执行动作。
			var current models.ConfirmationSession
			if err := db.Where("id = ?", session.ID).First(&current).Error; err != nil {
				log.Printf("[IAMCallback] Session re-read failed: %v", err)
				c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=session_not_found")
				return
			}
			if current.Status == "confirmed" {
				log.Printf("[IAMCallback] Session %s already confirmed; action not re-executed", sessionID)
				c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=already_confirmed")
				return
			}
			log.Printf("[IAMCallback] Session %s not confirmable (status=%s)", sessionID, current.Status)
			c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=not_confirmable")
			return
		}

		session.Status = "confirmed"
		session.ConfirmedAt = &now
		session.Message = "Confirmed via IAM callback"

		if err := h.executeAction(&session); err != nil {
			log.Printf("[IAMCallback] Failed to execute action: %v", err)
			// #2542: receipt must say failed, not error-with-message — the
			// /confirmation-result page renders the status=failed branch.
			failSession(db, &session, err)
			c.Redirect(http.StatusFound, "/confirmation-result?status=failed&action="+session.ActionType)
			return
		}

		log.Printf("[IAMCallback] Successfully confirmed session %s", sessionID)
		c.Redirect(http.StatusFound, "/confirmation-result?status=success&action="+session.ActionType)

	case "reject":
		// #2575 D5/D8: same conditional-update guard as Reject. `expires_at` is not
		// checked here (IAM is the authority on the confirmation fact and reject
		// executes no action), but a confirmed/failed session must never be flipped.
		upd := db.Model(&models.ConfirmationSession{}).
			Where("id = ? AND status = ?", session.ID, "waiting").
			Updates(map[string]interface{}{
				"status":  "rejected",
				"message": "Rejected by user via IAM callback",
			})
		if upd.Error != nil {
			log.Printf("[IAMCallback] Failed to reject session: %v", upd.Error)
			c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=save_failed")
			return
		}

		if upd.RowsAffected == 0 {
			// Classify without writing (D8); status may have moved in another path.
			var current models.ConfirmationSession
			if err := db.Where("id = ?", session.ID).First(&current).Error; err != nil {
				log.Printf("[IAMCallback] Failed to reload session: %v", err)
				c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=session_not_found")
				return
			}
			switch current.Status {
			case "rejected":
				log.Printf("[IAMCallback] Session %s already rejected (idempotent)", sessionID)
				c.Redirect(http.StatusFound, "/confirmation-result?status=rejected&action="+current.ActionType)
			case "confirmed":
				log.Printf("[IAMCallback] Session %s already confirmed; reject ignored", sessionID)
				c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=already_confirmed")
			default:
				log.Printf("[IAMCallback] Session %s is not rejectable (status=%s)", sessionID, current.Status)
				c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=not_rejectable")
			}
			return
		}

		log.Printf("[IAMCallback] Session %s rejected", sessionID)
		c.Redirect(http.StatusFound, "/confirmation-result?status=rejected&action="+session.ActionType)

	case "failed":
		session.Status = "failed"
		session.Message = "IAM confirmation failed"
		db.Save(&session)

		log.Printf("[IAMCallback] Session %s failed", sessionID)
		c.Redirect(http.StatusFound, "/confirmation-result?status=failed&action="+session.ActionType)

	default:
		log.Printf("[IAMCallback] Unknown result: %s", result)
		c.Redirect(http.StatusFound, "/confirmation-result?status=error&message=unknown_result")
	}
}

// failSession persists the terminal "failed" state after executeAction fails.
//
// #2542: Confirm / SMSCallback persist "confirmed" *before* running the action,
// so a failed IAM write used to leave a success receipt behind. Every caller
// keeps its own surface shape (JSON 500, redirect, SMS text) and only delegates
// the persisted outcome here — one implementation, no per-caller copies.
func failSession(db *gorm.DB, session *models.ConfirmationSession, actionErr error) {
	session.Status = "failed"
	if errors.Is(actionErr, ErrCrossMerchantIdentity) {
		// #3233 W5：跨商户拒绝在不可返回 409 的面（SMS / IAM 回调）保留既有失败
		// 回执，但 `session.message` 使用同一中文文案（不透出英文哨兵）。
		session.Message = CrossMerchantIdentityRejectMessage
	} else {
		session.Message = fmt.Sprintf("Action execution failed: %v", actionErr)
	}
	if err := db.Save(session).Error; err != nil {
		// Compensation must not be silently swallowed: keep the original action
		// error in the log so operators can reconcile the orphaned session.
		log.Printf("[Confirm] CRITICAL: failed to persist failure state for session %s: %v (action error: %v)",
			session.ID, err, actionErr)
	}
}

// executeAction executes the action after confirmation
func (h *ConfirmationSessionHandler) executeAction(session *models.ConfirmationSession) error {
	db := database.GetDB()

	// #3233 W5：跨商户身份禁止（唯一谓词）。必须在 switch 之前、user 状态写入
	// 之前统一判定一次：命中即返回哨兵错误，`site_members` / `merchant_members`
	// 与 IAM 全部零写入。目标商户 org = session.tenant_id（= 商户 org）。
	// 审计以 session.UserID 为 actor（本函数没有 gin 上下文）。
	if merchantOrg := session.TenantID; merchantOrg != "" {
		if err := crossMerchantIdentityError(db, []string{merchantOrg}, session.UserID, session.UserID, map[string]interface{}{
			"session_id":  session.ID,
			"action_type": session.ActionType,
		}); err != nil {
			return err
		}
	}

	var user models.User
	if err := db.Where("id = ?", session.UserID).First(&user).Error; err != nil {
		return fmt.Errorf("user not found")
	}

	if user.Status == "pending" {
		user.Status = "active"
		if err := db.Save(&user).Error; err != nil {
			return fmt.Errorf("failed to update user status")
		}
	}

	switch session.ActionType {
	case "merchant_admin":
		if session.MerchantID != "" {
			var merchant models.Merchant
			if err := db.Where("id = ?", session.MerchantID).First(&merchant).Error; err != nil {
				return fmt.Errorf("merchant not found: %s", session.MerchantID)
			}
			if merchant.OrgID != "" {
				iamClient := services.NewIAMClient()
				// #3176: IAM 主体 = users.iam_sub（本地 users.id 只用于本地写入）。
				// 自注册 / 历史 / pending 账号的 users.id != users.iam_sub，把本地 id 传给
				// beaconiam 会得到 404 user or organization not found（bind、权限位、回滚
				// unbind 全 404）。复用仓内唯一 resolver（resolveIAMSub），禁止第二处回退实现。
				iamSubject := resolveIAMSub(db, session.UserID)
				log.Printf("[Confirm] IAM subject resolved: local=%s iam=%s org=%s action=%s",
					session.UserID, iamSubject, merchant.OrgID, session.ActionType)
				// #2540 D4（Owner 2026-11-26 裁定）：新建商户的管理员是商户的 OWNER。
				// 旧写法字面量 "admin" 把创建者降为 ADMIN → 无法再用 POST /organizations
				// 创建网点（beaconiam 该路由要求 PermissionOwner）。唯一权威映射 = toIAMRole。
				if err := iamClient.BindUserToOrganization(iamSubject, merchant.OrgID, toIAMRole("merchant_admin"), ""); err != nil {
					return fmt.Errorf("IAM bind failed: %w", err)
				}
				if t, ok := services.AllRoleTemplates["merchant_admin"]; ok && len(t.CusPermCodes) > 0 {
					cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(t.CusPermCodes, middleware.PermissionRegistry.GetCusPermBit)
					if err := iamClient.SetUserCustomerPermissions(merchant.OrgID, iamSubject, cusPerm, cusPermExt); err != nil {
						// #2542: failing to write the customer-permission bitmap means the
						// admin has no usable permissions, so treat it exactly like a bind
						// failure — roll the binding back (no purge: this flow did not create
						// the principal) and propagate the error. Logging and continuing
						// would report success for a half-provisioned admin (AGENTS.md red
						// line: no silent error swallowing in API call chains).
						if unbindErr := iamClient.UnbindUserFromOrganization(iamSubject, merchant.OrgID, ""); unbindErr != nil {
							log.Printf("[Confirm] CRITICAL: rollback unbind failed local=%s iam=%s org=%s: %v (action error: %v)",
								session.UserID, iamSubject, merchant.OrgID, unbindErr, err)
							return fmt.Errorf("IAM set customer permissions failed: %w (rollback unbind also failed: %v)", err, unbindErr)
						}
						return fmt.Errorf("IAM set customer permissions failed: %w", err)
					}
				}
			}
		}
		return nil

	case "site_manager", "site_staff":
		role := "Manager"
		if session.ActionType == "site_staff" {
			role = "Staff"
		}

		siteMember := models.SiteMember{
			SiteID:    session.ActionTargetID,
			UserID:    session.UserID,
			Role:      role,
			Roles:     []string{role}, // #2034 多重角色（集）
			TenantID:  session.TenantID,
			CreatedAt: time.Now(),
		}

		result := db.Where("site_id = ? AND user_id = ?", session.ActionTargetID, session.UserID).FirstOrCreate(&siteMember)
		if result.Error != nil {
			return fmt.Errorf("failed to create site member: %w", result.Error)
		}
		return nil

	default:
		return fmt.Errorf("unsupported action type: %s", session.ActionType)
	}
}

// Callback for SMS confirmations
func (h *ConfirmationSessionHandler) SMSCallback(c *gin.Context) {
	token := c.Query("token")
	reply := c.Query("reply")

	if token == "" {
		c.String(http.StatusBadRequest, "token is required")
		return
	}

	// If reply is 'Y' or 'y', confirm the session
	if reply == "Y" || reply == "y" {
		db := database.GetDB()
		var session models.ConfirmationSession

		// Find session by token
		if err := db.Where("token = ? AND confirm_type = ? AND status = ?", token, "phone", "waiting").First(&session).Error; err != nil {
			c.String(http.StatusNotFound, "invalid token or session not found")
			return
		}

		// Mark as confirmed
		now := time.Now()
		session.Status = "confirmed"
		session.ConfirmedAt = &now

		if err := db.Save(&session).Error; err != nil {
			c.String(http.StatusInternalServerError, "failed to confirm session")
			return
		}

		// Execute action
		if err := h.executeAction(&session); err != nil {
			failSession(db, &session, err)
			c.String(http.StatusInternalServerError, "failed to execute action: "+err.Error())
			return
		}

		c.String(http.StatusOK, "Thank you! You have been successfully added to the organization.")
		return
	}

	c.String(http.StatusOK, "Invalid reply. Please reply with Y to confirm.")
}

func (h *ConfirmationSessionHandler) GetConfig() map[string]string {
	return map[string]string{
		"smtp_host":   services.GetSMTPHost(),
		"sms_gateway": services.GetSMSGateway(),
	}
}
