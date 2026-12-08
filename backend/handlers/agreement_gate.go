package handlers

import (
	"errors"
	"fmt"
	"net/http"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// BIZAgreementRequired 是「担保协议未通过审核」的业务码（#3164）。
//
// 与既有门禁并列：40310=下单身份（identity_gate.go）、40320=支付分档位
// （credit_gate.go）；40330 由本文件唯一持有，前端不得另写编号。
const BIZAgreementRequired = 40330

// agreementGateStatuses 是需要协议的状态集合（D3/D10：仅这三种状态要求协议，
// cancelled/expired/completed 等历史或终态订单恒不要求）。
var agreementGateStatuses = map[string]bool{
	models.OrderStatusReserved:        true,
	models.OrderStatusPaid:            true,
	models.OrderStatusPendingShipment: true,
}

// agreementNoTemplateMsg / agreementPendingMsg / agreementRejectedMsg 是唯一的
// 中文可行动文案 owner（前端只消费后端 message，禁止各写一套）。
const (
	agreementNoTemplateMsg = "该订单无需签署担保协议"
	agreementNotUploadMsg  = "请先签署担保协议：在订单详情下载协议，担保人签字后上传扫描件"
	agreementPendingMsg    = "担保协议审核中，审核通过后才能继续支付或发货"
	agreementRejectedMsg   = "担保协议审核未通过，请按驳回原因修改后重新上传"
	// agreementStateErrorMsg 是 DB 错误（fail-closed）时的落库/文案 owner：
	// 门禁查询失败**绝不放行**（禁止把 DB 错误折叠成「无模板」）。
	agreementStateErrorMsg = "协议状态校验失败，请稍后重试"
)

// AgreementRequirementFor 返回该订单当前适用的启用模板（ok=false = 无需协议）。
//
// 判定（D3/D4）：订单状态 ∈ {reserved, paid, pending_shipment}，且存在
// is_enabled 的 deposit_tier 模板，其 scope_value ∈ {order.deposit_tier, all}。
// 模板是平台级的（无 tenant 维度）。
//
// 错误语义（Rev 3 / Bug 4）：`gorm.ErrRecordNotFound` → (nil, false, nil)；
// 其它 DB 错误 → (nil, false, err)，由调用方 500 且**不写任何状态**（fail-closed）。
func AgreementRequirementFor(db *gorm.DB, order *models.Order) (*models.AgreementTemplate, bool, error) {
	if db == nil || order == nil || order.ID == "" {
		return nil, false, nil
	}
	if !agreementGateStatuses[order.Status] {
		return nil, false, nil
	}
	values := []string{models.AgreementScopeValueAll}
	if order.DepositTier != "" {
		values = append(values, order.DepositTier)
	}
	var template models.AgreementTemplate
	err := db.Where("scope_type = ? AND scope_value IN ? AND is_enabled = ?",
		models.AgreementScopeTypeDepositTier, values, true).
		Order("version DESC").
		First(&template).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, false, nil
		}
		return nil, false, fmt.Errorf("query enabled agreement template: %w", err)
	}
	return &template, true, nil
}

// AgreementStatusFor 返回订单的协议要求与当前状态（not_required 为派生值）。
//
// DB 错误必须经由 error 通道上报（fail-closed）：调用方不得把「查询失败」
// 当成「无需协议」而放行支付/发货。
func AgreementStatusFor(db *gorm.DB, order *models.Order) (required bool, status string, err error) {
	_, ok, reqErr := AgreementRequirementFor(db, order)
	if reqErr != nil {
		return false, "", reqErr
	}
	if !ok {
		return false, models.AgreementStatusNotRequired, nil
	}
	var agreement models.OrderAgreement
	if qErr := db.Where("order_id = ?", order.ID).First(&agreement).Error; qErr != nil {
		if errors.Is(qErr, gorm.ErrRecordNotFound) {
			return true, models.AgreementStatusNotUploaded, nil
		}
		return false, "", fmt.Errorf("query order agreement: %w", qErr)
	}
	if agreement.Status == "" {
		return true, models.AgreementStatusNotUploaded, nil
	}
	return true, agreement.Status, nil
}

// AgreementGateError 返回订单在支付/发货前必须满足的协议条件（bizCode=0 表示放行）。
//
// 唯一的门禁判定源：PayOrder / PrepayOrder / UpdateShipping 三处共用，
// 禁止各写一套（否则会出现「支付拦、预支付漏」的漂移）。
// 返回的 error 非 nil 表示判定本身失败（DB 错误）——调用方必须 500 且不放行。
func AgreementGateError(db *gorm.DB, orderID string) (bizCode int, msg string, data gin.H, err error) {
	if db == nil || orderID == "" {
		return 0, "", nil, nil
	}
	var order models.Order
	if qErr := db.Select("id", "status", "deposit_tier").
		Where("id = ?", orderID).First(&order).Error; qErr != nil {
		if errors.Is(qErr, gorm.ErrRecordNotFound) {
			// 订单不存在由调用方自己的校验负责（此处不越权改变 404 语义）。
			return 0, "", nil, nil
		}
		return 0, "", nil, fmt.Errorf("load order for agreement gate: %w", qErr)
	}
	_, status, statusErr := AgreementStatusFor(db, &order)
	if statusErr != nil {
		return 0, "", nil, statusErr
	}
	if status == models.AgreementStatusNotRequired || status == models.AgreementStatusApproved {
		return 0, "", nil, nil
	}
	return BIZAgreementRequired, agreementMessageFor(status), gin.H{
		"reason":           "agreement_not_approved",
		"agreement_status": status,
		"order_id":         order.ID,
		"scene":            "agreement_gate",
	}, nil
}

// agreementMessageFor 返回状态对应的固定中文文案。
func agreementMessageFor(status string) string {
	switch status {
	case models.AgreementStatusPendingReview:
		return agreementPendingMsg
	case models.AgreementStatusRejected:
		return agreementRejectedMsg
	case models.AgreementStatusNotUploaded:
		return agreementNotUploadMsg
	default:
		return agreementNotUploadMsg
	}
}

// failAgreementGate 写 403/40330 响应（三入口共用）。
func failAgreementGate(c *gin.Context, bizCode int, msg string, data gin.H) {
	c.JSON(http.StatusForbidden, gin.H{
		"code":    bizCode,
		"message": msg,
		"data":    data,
	})
}
