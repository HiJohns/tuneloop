package handlers

// #3168 — 顾客自助注销端点（S1 服务端）。
//
// 语义（Accepted Plan §3 / Decision Lock D1–D10）：
//   * 注销 = 立即生效、不可恢复；
//   * IAM 是账户权威：先置终态（`status='deleted'`）并解绑全部微信绑定，
//     再由 `DeleteUser` 补齐 relation 停用 / TokenVersion 自增 / 留痕；
//   * 本地 `users` 是其缓存镜像：软删（`deleted_at` + `status='deleted'`）；
//   * 核身批次复用既有 `rejected` 语义（`reject_reason='账号已注销'`），不新增枚举；
//   * 任一前置校验失败 → 零写入；IAM 终态失败 → 502 且本地零变更；
//     IAM 清理失败不得静默（审计 + `iam_cleanup="pending"`）。
//
// 执行顺序固定为：鉴权 → 员工守卫 → 请求体 → confirm_text → 载入本地行 →
// 进行中订单 → 未结清账单 → 二次确认 → IAM 终态 → 本地事务 → IAM 清理。

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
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
	// accountCancelConfirmText 是逐字确认文本（Decision Lock D8：请求体**不设**
	// `binding:"required"`，缺失由业务分支返回 40002 与契约中文文案，避免把
	// `confirm_text` 塞进 bindmsg 全局称呼表）。
	accountCancelConfirmText = "注销账号"
	// accountCancelRejectReason is stored on invalidated face-capture batches.
	accountCancelRejectReason = "账号已注销"
	// accountCancelIAMCleanupDone / Pending are the response values of
	// `data.iam_cleanup` (Decision Lock D7).
	accountCancelIAMCleanupDone    = "done"
	accountCancelIAMCleanupPending = "pending"

	// Audit actions. SELF_CANCEL is written inside the local transaction; the two
	// failure actions are written after it so they survive a rollback (#3168 D7).
	auditActionSelfCancel              = "SELF_CANCEL"
	auditActionSelfCancelCleanupFailed = "SELF_CANCEL_CLEANUP_FAILED"
	auditActionSelfCancelWriteFailed   = "SELF_CANCEL_LOCAL_WRITE_FAILED"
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

// accountCancelArrearsOrderTypes are the `order_type` values of
// `order_payment_records` that represent money the user still owes (40922).
var accountCancelArrearsOrderTypes = []string{"payment_shortfall", "renewal"}

// errAccountCancelBadPassword is the sentinel for "IAM rejected the password"
// (HTTP 401 on the password grant). Only that case maps to 409/40923; every
// other verification error is a transport failure and must never be treated as
// a pass.
var errAccountCancelBadPassword = errors.New("account cancel: iam rejected the password")

// AccountCancelIAM is the IAM dependency surface of the cancellation endpoint —
// exactly four calls, so tests can assert the call sequence (Decision Lock D3).
type AccountCancelIAM interface {
	ResolveUserOpenid(identifier string) (string, error)
	UpdateUser(userID string, req *services.UpdateUserRequest) error
	DeleteUser(userID string) error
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

func (defaultAccountCancelIAM) DeleteUser(userID string) error {
	return services.NewIAMClient().DeleteUser(userID)
}

// VerifyPassword performs the second factor: a password-grant login against IAM.
// Only a 401 (invalid credentials) becomes errAccountCancelBadPassword.
func (defaultAccountCancelIAM) VerifyPassword(identifier, password string) error {
	_, err := services.NewIAMService().IAMLogin(identifier, password)
	if err == nil {
		return nil
	}
	var loginErr *services.IAMLoginError
	if errors.As(err, &loginErr) && loginErr.Status == http.StatusUnauthorized {
		return errAccountCancelBadPassword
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
	// 4. Literal confirmation text.
	if strings.TrimSpace(req.ConfirmText) != accountCancelConfirmText {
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

	// 8. Second factor (D2): a WeChat binding is itself a credential; accounts
	// without one must prove knowledge of the password.
	openid, err := iam.ResolveUserOpenid(iamSub)
	if err != nil {
		// Transport failure must not be downgraded to "no binding" (that would
		// silently drop the password requirement).
		log.Printf("[AccountCancel] resolve wx binding failed iam_sub=%s: %v", iamSub, err)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
		return
	}
	password := strings.TrimSpace(req.Password)
	if password == "" && openid == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请输入登录密码以确认注销"})
		return
	}
	hasCredential := false
	if password != "" {
		if err := iam.VerifyPassword(accountCancelLoginIdentifier(user), password); err != nil {
			if errors.Is(err, errAccountCancelBadPassword) {
				c.JSON(http.StatusConflict, gin.H{"code": 40923, "message": "注销确认失败，请重新输入密码"})
				return
			}
			log.Printf("[AccountCancel] password verification unavailable iam_sub=%s: %v", iamSub, err)
			c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
			return
		}
		hasCredential = true
	}

	// 9. IAM terminal state: status=deleted + unbind every WeChat binding
	// (empty wx_openid is the documented unbind form). Failure here means the
	// account is untouched locally — the user can retry (502/50000).
	emptyOpenid := ""
	if err := iam.UpdateUser(iamSub, &services.UpdateUserRequest{
		Status:   "deleted",
		WxOpenid: &emptyOpenid,
	}); err != nil {
		log.Printf("[AccountCancel] IAM terminal update failed iam_sub=%s: %v", iamSub, err)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "注销失败，请稍后再试"})
		return
	}

	// 10. Local transaction: soft-delete + invalidate pending face batches + audit.
	faceBatchesRejected := 0
	cancelledAt := time.Now()
	details := map[string]interface{}{
		"reason":                 "self_service",
		"has_credential":         hasCredential,
		"wx_openid_sha256":       accountCancelOpenidDigest(openid),
		"active_orders_released": 0,
		"face_batches_rejected":  faceBatchesRejected,
		"iam_cleanup":            accountCancelIAMCleanupPending,
	}
	txErr := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&models.User{}).
			Where("id = ? AND deleted_at IS NULL", user.ID).
			Updates(map[string]interface{}{"deleted_at": cancelledAt, "status": "deleted"}).Error; err != nil {
			return err
		}
		res := tx.Model(&models.FaceCaptureBatch{}).
			Where("user_id = ? AND status = ?", user.ID, "pending").
			Updates(map[string]interface{}{"status": "rejected", "reject_reason": accountCancelRejectReason})
		if res.Error != nil {
			return res.Error
		}
		faceBatchesRejected = int(res.RowsAffected)
		// The in-transaction audit records the cancel itself; `iam_cleanup` is
		// still pending at this point — the cleanup outcome is either the
		// SELF_CANCEL_CLEANUP_FAILED row (failure) or the response field (success).
		details["face_batches_rejected"] = faceBatchesRejected
		writeAuditLog(tx, user.TenantID, user.ID, auditActionSelfCancel, "user", user.ID, details)
		return nil
	})
	if txErr != nil {
		// IAM is already terminal, so the account can no longer log in
		// (enforceSubjectValidity → 40106); the local write must not fail silently.
		log.Printf("[AccountCancel] local transaction failed iam_sub=%s: %v", iamSub, txErr)
		writeAuditLog(db, user.TenantID, user.ID, auditActionSelfCancelWriteFailed, "user", user.ID, map[string]interface{}{
			"reason": "self_service",
			"error":  txErr.Error(),
		})
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "注销未完成，请联系客服处理"})
		return
	}

	// 11. IAM cleanup (relations + token_version bump + trace). A failure here is
	// NOT silent: it is audited and surfaced as `iam_cleanup="pending"`, while the
	// cancellation itself stands because IAM already holds the terminal status.
	iamCleanup := accountCancelIAMCleanupDone
	if err := iam.DeleteUser(iamSub); err != nil {
		iamCleanup = accountCancelIAMCleanupPending
		log.Printf("[AccountCancel] IAM cleanup failed iam_sub=%s: %v", iamSub, err)
		writeAuditLog(db, user.TenantID, user.ID, auditActionSelfCancelCleanupFailed, "user", user.ID, map[string]interface{}{
			"iam_sub": iamSub,
			"error":   err.Error(),
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "注销成功",
		"data": gin.H{
			"user_id":               user.ID,
			"cancelled_at":          cancelledAt.Format(time.RFC3339),
			"wx_unbound":            openid != "",
			"face_batches_rejected": faceBatchesRejected,
			"iam_cleanup":           iamCleanup,
		},
	})
}

// loadAccountCancelUnsettledBills collects both 40922 sources: unpaid arrears in
// `order_payment_records` and pending settlement refunds.
func loadAccountCancelUnsettledBills(db *gorm.DB, localUserID string) ([]accountCancelBillItem, error) {
	items := make([]accountCancelBillItem, 0, 2)

	var arrears []models.OrderPaymentRecord
	if err := db.Where("user_id = ? AND status = ? AND order_type IN ?",
		localUserID, "pending", accountCancelArrearsOrderTypes).
		Order("created_at ASC").Find(&arrears).Error; err != nil {
		return nil, err
	}
	for _, rec := range arrears {
		orderID := ""
		if rec.OrderID != nil {
			orderID = *rec.OrderID
		}
		items = append(items, accountCancelBillItem{
			Type:    "payment_shortfall",
			OrderID: orderID,
			Amount:  int64(rec.Amount),
			Status:  rec.Status,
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
