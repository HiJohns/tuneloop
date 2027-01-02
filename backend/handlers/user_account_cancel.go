package handlers

// #3168 — 顾客自助注销端点（S1 服务端，Accepted Plan Rev 2）。
//
// 语义（§3 / Decision Lock D1–D13）：
//   * 注销 = 立即生效、不可恢复；
//   * IAM 是账户权威：只写**一次** `PUT /api/v1/users/:id`，同时完成
//     终态（`status='deleted'`）+ 解绑全部微信绑定（空 `wx_openid`）+
//     `token_version` 自增（随机密码触发 `SetPassword` → `BumpTokenVersion`）；
//   * 不再调用 `DELETE /api/v1/users/:id`：该 handler（`DeactivateUser`）恒 403
//     （client token 无 functional roles）且会把终态覆盖回 `inactive + mark_deleted`
//     （可被 `reactivateMarkedDeletedUser` 复活），见计划 §1 第 4 行；
//   * 本地 `users` 是缓存镜像：软删（`deleted_at` + `status='deleted'`，
//     校验 `RowsAffected == 1`）；
//   * 核身批次复用既有 `rejected` 语义（`reject_reason='账号已注销'`），不新增枚举；
//   * 任一前置校验失败 → 零写入；IAM 拒绝终止（403/404）→ 409/40924；
//     其他 IAM 失败 → 502；本地提交失败 → 500 且不静默（事务外审计）。
//
// #3614 — 请求字段 `confirm_text` 与 `password` 均为**可选**（兼容旧客户端）：
// 空请求 `{}` 即可注销；`confirm_text` 非空时仍严格校验等于「注销账号」，
// `password` 非空时仍走 IAM 密码校验/频控/锁定；不再要求无微信绑定账户必填密码。
//
// 执行顺序固定为：鉴权 → 员工守卫 → 请求体 → 可选 confirm_text → 载入本地行 →
// 进行中订单 → 未结清账单 → 可选凭据频控（#3214）→ 可选密码二次确认 →
// 唯一一次 IAM 写 + 终态复核 → 本地事务。

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

const (
	// accountCancelConfirmText 是可选确认文本（#3614）：请求体**不设**
	// `binding:"required"`，缺省/空不阻断；仅当非空且不等于该文本时返回 40002
	// 与契约中文文案（避免把 `confirm_text` 塞进 bindmsg 全局称呼表）。
	accountCancelConfirmText = "注销账号"
	// accountCancelRejectReason is stored on invalidated face-capture batches.
	accountCancelRejectReason = "账号已注销"
	// accountCancelTerminalStatus is the IAM terminal status written by the single
	// PUT (Decision Lock D10: same spelling as the local `users.status`).
	accountCancelTerminalStatus = "deleted"

	// Audit actions. SELF_CANCEL is written inside the local transaction; the three
	// failure actions are written after it so they survive a rollback (#3168 D7).
	auditActionSelfCancel            = "SELF_CANCEL"
	auditActionSelfCancelIAMFailed   = "SELF_CANCEL_IAM_FAILED"
	auditActionSelfCancelForbidden   = "SELF_CANCEL_IAM_FORBIDDEN"
	auditActionSelfCancelWriteFailed = "SELF_CANCEL_LOCAL_WRITE_FAILED"
)

// accountCancelActiveOrderStatuses is the 40921 set — the 11 in-flight statuses
// of models.OrderStatus* (Decision Lock D5: `reserved` counts; the terminal
// completed/cancelled/expired/transferred do not block).
var accountCancelActiveOrderStatuses = []string{
	models.OrderStatusReserved,
	models.OrderStatusPaid,
	models.OrderStatusPendingShipment,
	models.OrderStatusInTransit,
	models.OrderStatusShipped,
	models.OrderStatusInLease,
	models.OrderStatusReturning,
	models.OrderStatusReturned,
	models.OrderStatusDepositRefunding,
	models.OrderStatusDamageAppealing,
	models.OrderStatusPendingDamageResponse,
}

// accountCancelArrearsOrderTypes is retained for legacy documentation only:
// the 40922 arrears source is now the unified pending-obligation service
// (#3710) and no longer hand-queries payment_shortfall/renewal.

// errAccountCancelBadPassword is the sentinel for "IAM rejected the password"
// (HTTP 401 on the password grant). Only that case maps to 409/40923; every
// other verification error is a transport failure and must never be treated as
// a pass.
var errAccountCancelBadPassword = errors.New("account cancel: iam rejected the password")

// accountCancelAccountLocked is the sentinel for "IAM reports the account is in
// its persistent lockout window" (HTTP 423 on the password grant, #3270). It
// carries the upstream remaining seconds so the caller can reuse the same 423
// contract as the login endpoint instead of collapsing it into a 40923
// "retry immediately" or a 502 transport failure.
type accountCancelAccountLocked struct{ RemainingSeconds int }

func (e *accountCancelAccountLocked) Error() string {
	return "account cancel: iam account locked"
}

// errAccountCancelNoLocalRows guards the local soft-delete against a silent
// no-op: `RowsAffected != 1` means the mirror row was concurrently changed or
// already gone, so the request must NOT answer 200 (#3168 Bug 3 / R11).
var errAccountCancelNoLocalRows = errors.New("account cancel: local user row not updated")

// AccountCancelIAM is the IAM dependency surface of the cancellation endpoint —
// exactly four calls. There is deliberately no DeleteUser: the terminal state is
// the single PUT, and a second IAM write would be able to overwrite it.
type AccountCancelIAM interface {
	ResolveUserOpenid(identifier string) (string, error)
	UpdateUser(userID string, req *services.UpdateUserRequest) error
	// GetUserStatus reads the authoritative status back after the write. It must
	// hit IAM directly (GetUser), never the process-local auth cache, which would
	// still report the pre-write `active`.
	GetUserStatus(userID string) (string, error)
	VerifyPassword(identifier, password string) error
}

// defaultAccountCancelIAM wires the interface to the real IAM client/service.
type defaultAccountCancelIAM struct{}

func (defaultAccountCancelIAM) ResolveUserOpenid(identifier string) (string, error) {
	return services.NewIAMClient().ResolveUserOpenid(identifier)
}

func (defaultAccountCancelIAM) UpdateUser(userID string, req *services.UpdateUserRequest) error {
	return services.NewIAMClient().UpdateUser(userID, req)
}

func (defaultAccountCancelIAM) GetUserStatus(userID string) (string, error) {
	user, err := services.NewIAMClient().GetUser(userID)
	if err != nil {
		return "", err
	}
	return user.Status, nil
}

// VerifyPassword performs the second factor: a password-grant login against IAM.
// Only a 401 (invalid credentials) becomes errAccountCancelBadPassword; a 423
// (IAM persistent lockout, #3270) becomes accountCancelAccountLocked carrying
// the upstream remaining seconds. Every other error stays a transport failure.
func (defaultAccountCancelIAM) VerifyPassword(identifier, password string) error {
	_, err := services.NewIAMService().IAMLogin(identifier, password)
	if err == nil {
		return nil
	}
	var loginErr *services.IAMLoginError
	if errors.As(err, &loginErr) {
		switch loginErr.Status {
		case http.StatusUnauthorized:
			return errAccountCancelBadPassword
		case http.StatusLocked:
			return &accountCancelAccountLocked{RemainingSeconds: loginErr.RemainingSeconds}
		}
	}
	return err
}

// AccountCancelHandler serves POST /api/user/account/cancel.
type AccountCancelHandler struct {
	iam AccountCancelIAM
}

// NewAccountCancelHandler returns the production handler (nil iam → real IAM).
func NewAccountCancelHandler() *AccountCancelHandler { return &AccountCancelHandler{} }

func (h *AccountCancelHandler) iamDeps() AccountCancelIAM {
	if h != nil && h.iam != nil {
		return h.iam
	}
	return defaultAccountCancelIAM{}
}

// accountCancelOrderRef is a 40921 list entry.
type accountCancelOrderRef struct {
	ID      string `json:"id"`
	OrderNo string `json:"order_no"`
	Status  string `json:"status"`
}

// accountCancelBillItem is a 40922 list entry.
//
// `type` is the fixed category consumed by the S2 frontend contract:
// "payment_shortfall" for arrears recorded in `order_payment_records`
// (covering both order_type values payment_shortfall / renewal) and
// "settlement_refund" for pending settlement refunds.
type accountCancelBillItem struct {
	Type    string `json:"type"`
	OrderID string `json:"order_id"`
	Amount  int64  `json:"amount"`
	Status  string `json:"status"`
}

type accountCancelRequest struct {
	ConfirmText string `json:"confirm_text"`
	Password    string `json:"password"`
}

// CancelAccount handles POST /api/user/account/cancel.
func (h *AccountCancelHandler) CancelAccount(c *gin.Context) {
	ctx := c.Request.Context()

	// 1. Authentication.
	iamSub := middleware.GetUserID(ctx)
	if iamSub == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}
	// 2. Staff guard (Decision Lock D4): staff accounts keep the existing
	// admin-driven deletion path; self-cancel would also drop their org
	// relations irreversibly.
	if middleware.IsStaffContext(ctx) {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40303,
			"message": "员工账户不支持自助注销，请联系管理员处理",
		})
		return
	}

	// 3. Request body (D8: parse failures go through bindmsg).
	var req accountCancelRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// 4. Optional confirmation text (#3614): clients may omit it ({}); if provided
	// non-empty it must still match exactly.
	if v := strings.TrimSpace(req.ConfirmText); v != "" && v != accountCancelConfirmText {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请输入「注销账号」以确认"})
		return
	}

	// 5. Load the local mirror row. IdentityCtx keeps the lookup immune to the
	// tenant scope (self-registered customers carry a zero UUID tenant).
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))
	var user models.User
	if err := db.Where("iam_sub = ? AND deleted_at IS NULL", iamSub).First(&user).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
			return
		}
		log.Printf("[AccountCancel] load local user failed iam_sub=%s: %v", iamSub, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
		return
	}

	// 6. Blocking in-flight orders (40921) — read-only, zero writes.
	var activeOrders []models.Order
	if err := db.Where("user_id = ? AND status IN ?", user.ID, accountCancelActiveOrderStatuses).
		Order("created_at ASC").Find(&activeOrders).Error; err != nil {
		log.Printf("[AccountCancel] active orders query failed user=%s: %v", user.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
		return
	}
	if len(activeOrders) > 0 {
		orders := make([]accountCancelOrderRef, 0, len(activeOrders))
		for _, o := range activeOrders {
			orders = append(orders, accountCancelOrderRef{ID: o.ID, OrderNo: o.OrderNo, Status: o.Status})
		}
		c.JSON(http.StatusConflict, gin.H{
			"code":    40921,
			"message": "存在进行中的订单，暂时无法注销",
			"data": gin.H{
				"reason": "active_orders",
				"count":  len(orders),
				"orders": orders,
			},
		})
		return
	}

	// 7. Blocking unsettled bills (40922) — read-only, zero writes.
	items, err := loadAccountCancelUnsettledBills(db, user.ID)
	if err != nil {
		log.Printf("[AccountCancel] unsettled bills query failed user=%s: %v", user.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
		return
	}
	if len(items) > 0 {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40922,
			"message": "存在未结清的账单，暂时无法注销",
			"data": gin.H{
				"reason": "unsettled_bills",
				"count":  len(items),
				"items":  items,
			},
		})
		return
	}

	iam := h.iamDeps()

	// 8. Credential-attempt throttle (#3214). The gate sits after the business
	// blockers (40921/40922 keep their priority, D9) and only when the request
	// actually carries a non-empty password (#3614: password is optional).
	password := strings.TrimSpace(req.Password)
	accountKey := passwordAttemptAccountKey(accountCancelLoginIdentifier(user))
	clientIP := c.ClientIP()
	if password != "" {
		if decision := authPasswordThrottle.check(accountKey, clientIP); !decision.Allowed {
			log.Printf("[AuthThrottle] account cancel blocked dimension=%s account=%s ip=%s retry_after=%s",
				decision.Dimension, authThrottleAccountLabel(accountKey), clientIP, decision.RetryAfter)
			writeAuthAttemptThrottleResponse(c, decision)
			return
		}
	}

	// 9. Resolve the wx binding (used for unbind response/audit; fail-closed on
	// transport errors, never downgraded to "no binding") and verify the optional
	// password when supplied (#3614: no password is required for any customer).
	openid, err := iam.ResolveUserOpenid(iamSub)
	if err != nil {
		log.Printf("[AccountCancel] resolve wx binding failed iam_sub=%s: %v", iamSub, err)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
		return
	}
	hasCredential := false
	if password != "" {
		if err := iam.VerifyPassword(accountCancelLoginIdentifier(user), password); err != nil {
			if errors.Is(err, errAccountCancelBadPassword) {
				// #3214 D5: only "IAM rejected the password" counts.
				authPasswordThrottle.recordFailure(accountKey, clientIP)
				c.JSON(http.StatusConflict, gin.H{"code": 40923, "message": "注销确认失败，请重新输入密码"})
				return
			}
			// #3270: IAM holds the account in its persistent lockout window. The
			// password was not compared, so this must not count as a local failure
			// and must not become a 502 transport error.
			var locked *accountCancelAccountLocked
			if errors.As(err, &locked) {
				log.Printf("[AccountCancel] IAM account locked iam_sub=%s remaining=%ds",
					iamSub, locked.RemainingSeconds)
				writeIAMAccountLockedResponse(c, locked.RemainingSeconds)
				return
			}
			log.Printf("[AccountCancel] password verification unavailable iam_sub=%s: %v", iamSub, err)
			c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
			return
		}
		hasCredential = true
		// #3214 D6: a verified password clears the account bucket.
		authPasswordThrottle.recordSuccess(accountKey)
	}

	// 10. The single IAM write (D3): terminal status + unbind + token revocation.
	//
	// The random password is only ever used for this one call — it is never
	// logged, never audited and never returned (D13). Its only purpose is to make
	// IAM run SetPassword + BumpTokenVersion, which revokes every existing access
	// and refresh token. It is generated before the write so a CSPRNG failure
	// aborts while the account is still untouched.
	revokePassword, err := accountCancelRandomPassword()
	if err != nil {
		log.Printf("[AccountCancel] csprng failure iam_sub=%s: %v", iamSub, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
		return
	}
	emptyOpenid := ""
	writeErr := iam.UpdateUser(iamSub, &services.UpdateUserRequest{
		Status:   accountCancelTerminalStatus,
		WxOpenid: &emptyOpenid,
		Password: revokePassword,
	})
	// Read the authoritative state back: the acceptance criterion is "IAM ends up
	// deleted", not "we called UpdateUser before something else".
	verifiedStatus, verifyErr := iam.GetUserStatus(iamSub)
	if !(verifyErr == nil && verifiedStatus == accountCancelTerminalStatus) {
		if isIAMTerminalForbidden(writeErr) {
			writeAuditLog(db, user.TenantID, user.ID, auditActionSelfCancelForbidden, "user", user.ID, map[string]interface{}{
				"reason":  "self_service",
				"iam_sub": iamSub,
				"error":   writeErr.Error(),
			})
			log.Printf("[AccountCancel] IAM refused terminal write iam_sub=%s: %v", iamSub, writeErr)
			c.JSON(http.StatusConflict, gin.H{
				"code":    40924,
				"message": "注销需要人工协助，请联系客服处理",
				"data": gin.H{
					"reason":  "iam_forbidden",
					"message": "注销需要人工协助，请联系客服处理",
				},
			})
			return
		}
		if writeErr != nil || verifyErr == nil {
			// Either IAM rejected the write or it reports a non-terminal status
			// afterwards. Both are "not terminated": fail closed with zero local
			// change so the user can retry.
			reason := "iam_not_terminal"
			if writeErr != nil {
				reason = "iam_write_failed"
			}
			details := map[string]interface{}{"reason": reason, "iam_sub": iamSub}
			if writeErr != nil {
				details["error"] = writeErr.Error()
			}
			if verifyErr != nil {
				details["verify_error"] = verifyErr.Error()
			} else {
				details["verified_status"] = verifiedStatus
			}
			writeAuditLog(db, user.TenantID, user.ID, auditActionSelfCancelIAMFailed, "user", user.ID, details)
			log.Printf("[AccountCancel] IAM terminal write failed iam_sub=%s reason=%s write_err=%v verify_err=%v status=%q",
				iamSub, reason, writeErr, verifyErr, verifiedStatus)
			c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
			return
		}
		// IAM accepted the write (2xx) but the read-back is unavailable. Trusting
		// the 2xx is deliberate: refusing here would leave the account terminated
		// in IAM while the local mirror stays live, and `enforceSubjectValidity`
		// would then block the retry (40106) — a hanging state the plan forbids.
		log.Printf("[AccountCancel] IAM write succeeded but status read-back unavailable iam_sub=%s: %v", iamSub, verifyErr)
	}

	// 11. Local transaction: soft-delete + invalidate pending face batches + audit.
	faceBatchesRejected := 0
	cancelledAt := time.Now()
	details := map[string]interface{}{
		"reason":                 "self_service",
		"has_credential":         hasCredential,
		"wx_openid_sha256":       accountCancelOpenidDigest(openid),
		"active_orders_released": 0,
		"face_batches_rejected":  faceBatchesRejected,
		"token_revoked":          true,
		"iam_final_status":       accountCancelTerminalStatus,
	}
	var cancelPurgeTask *models.IdentityMediaPurgeTask
	txErr := db.Transaction(func(tx *gorm.DB) error {
		// Archive all current ID photos for 3 years and clear current columns.
		for _, side := range []string{"front", "back", "other"} {
			var keyPtr *string
			switch side {
			case "front":
				keyPtr = user.IdPhotoFront
			case "back":
				keyPtr = user.IdPhotoBack
			case "other":
				keyPtr = user.IdPhotoOther
			}
			if keyPtr != nil && strings.TrimSpace(*keyPtr) != "" {
				if _, err := services.ArchiveIdentityPhotoTx(tx, user.ID, side, *keyPtr, "account_cancelled", cancelledAt); err != nil {
					return fmt.Errorf("archive cancelled %s photo: %w", side, err)
				}
			}
		}
		res := tx.Model(&models.User{}).
			Where("id = ? AND deleted_at IS NULL", user.ID).
			Updates(map[string]interface{}{
				"deleted_at":     cancelledAt,
				"status":         accountCancelTerminalStatus,
				"id_photo_front": "",
				"id_photo_back":  "",
				"id_photo_other": "",
			})
		if res.Error != nil {
			return res.Error
		}
		// RowsAffected == 0 means the row was concurrently soft-deleted or gone:
		// answering 200 would claim a change that never happened (R11).
		if res.RowsAffected != 1 {
			return errAccountCancelNoLocalRows
		}
		faceRes := tx.Model(&models.FaceCaptureBatch{}).
			Where("user_id = ? AND status = ?", user.ID, "pending").
			Updates(map[string]interface{}{"status": "rejected", "reject_reason": accountCancelRejectReason})
		if faceRes.Error != nil {
			return faceRes.Error
		}
		faceBatchesRejected = int(faceRes.RowsAffected)
		details["face_batches_rejected"] = faceBatchesRejected
		task, err := createFaceCapturePurgeTaskForUserTx(tx, user.ID, "", "account_cancel",
			"account_cancel:"+user.ID, cancelledAt)
		if err != nil {
			return fmt.Errorf("create face capture purge task: %w", err)
		}
		cancelPurgeTask = task
		writeAuditLog(tx, user.TenantID, user.ID, auditActionSelfCancel, "user", user.ID, details)
		return nil
	})
	if txErr != nil {
		// IAM is already terminal, so the account can no longer log in
		// (enforceSubjectValidity → 40106); the local write must not fail silently.
		log.Printf("[AccountCancel] local transaction failed iam_sub=%s: %v", iamSub, txErr)
		failDetails := map[string]interface{}{
			"reason":           "self_service",
			"iam_sub":          iamSub,
			"error":            txErr.Error(),
			"iam_final_status": accountCancelTerminalStatus,
		}
		writeAuditLog(db, user.TenantID, user.ID, auditActionSelfCancelWriteFailed, "user", user.ID, failDetails)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "注销未完成，请联系客服处理"})
		return
	}

	if cancelPurgeTask != nil {
		purgeIdentityMediaTasks([]string{cancelPurgeTask.ID})
	}
	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "注销成功",
		"data": gin.H{
			"user_id":               user.ID,
			"cancelled_at":          cancelledAt.Format(time.RFC3339),
			"wx_unbound":            openid != "",
			"face_batches_rejected": faceBatchesRejected,
			"token_revoked":         true,
		},
	})
}

// loadAccountCancelUnsettledBills collects the 40922 sources: unified pending
// obligations (payment_shortfall + overdue orders) and the retained pending
// settlement_refund guard. Any query failure is returned fail-closed.
func loadAccountCancelUnsettledBills(db *gorm.DB, localUserID string) ([]accountCancelBillItem, error) {
	items := make([]accountCancelBillItem, 0, 4)

	obligations, err := services.ListPendingObligations(db, localUserID, time.Now())
	if err != nil {
		return nil, err
	}
	for _, obl := range obligations {
		items = append(items, accountCancelBillItem{
			Type:    obl.Type,
			OrderID: obl.OrderID,
			Amount:  obl.Amount,
			Status:  obl.Status,
		})
	}

	var refunds []struct {
		OrderID        string
		CashRefundable int64
		RefundStatus   string
	}
	if err := db.Table("settlements").
		Select("settlements.order_id, settlements.cash_refundable, settlements.refund_status").
		Joins("JOIN orders ON orders.id = settlements.order_id").
		Where("orders.user_id = ? AND settlements.refund_status = ?", localUserID, "pending").
		Order("settlements.created_at ASC").Scan(&refunds).Error; err != nil {
		return nil, err
	}
	for _, ref := range refunds {
		items = append(items, accountCancelBillItem{
			Type:    "settlement_refund",
			OrderID: ref.OrderID,
			Amount:  ref.CashRefundable,
			Status:  ref.RefundStatus,
		})
	}

	return items, nil
}

// isIAMTerminalForbidden reports whether the IAM terminal write was rejected by
// authorization/scope (403) or because the subject is unknown (404). Such a
// rejection is not retryable: the account has no active org relation for the
// client token's namespace scope (`403 user not in scope`), which tuneloop
// cannot fix without granting a role just to delete it (Decision Lock D12).
func isIAMTerminalForbidden(err error) bool {
	if err == nil {
		return false
	}
	var httpErr *services.IAMClientHTTPError
	if !errors.As(err, &httpErr) {
		return false
	}
	return httpErr.Status == http.StatusForbidden || httpErr.Status == http.StatusNotFound
}

// accountCancelRandomPassword returns 32 CSPRNG bytes as hex. It is used only as
// the throw-away password of the terminal IAM write (D13) so that IAM bumps
// `token_version`; it is never logged, audited or returned.
func accountCancelRandomPassword() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}

// accountCancelLoginIdentifier picks the identifier for the password grant: IAM
// logins accept username / phone / email (never the local UUID).
func accountCancelLoginIdentifier(user models.User) string {
	for _, candidate := range []string{user.Username, user.Phone, user.Email} {
		if v := strings.TrimSpace(candidate); v != "" {
			return v
		}
	}
	return user.IAMSub
}

// accountCancelOpenidDigest returns the sha256 hex of the bound openid ("" when
// unbound) so the audit row never stores the raw identifier.
func accountCancelOpenidDigest(openid string) string {
	if openid == "" {
		return ""
	}
	sum := sha256.Sum256([]byte(openid))
	return hex.EncodeToString(sum[:])
}
