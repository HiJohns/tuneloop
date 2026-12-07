package handlers

import (
	"context"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"
)

// PayscoreHandler 提供微信支付分（免押租借）的信用评测入口。
//
// 设计要点（#2327 Rev.2）：
//   - 外部资质是配置项：provider 默认是 mock，前端响应里带回 mock=true，便于测试态展示；
//   - 本层只做「取订单 → 算风险金额 → 建支付分单 → 落状态」，不承载业务规则；
//   - 支付闸门在 handlers/payscore_gate.go，由支付路径调用。
type PayscoreHandler struct {
	db       *gorm.DB
	provider wechatpay.PayscoreProvider
	cfg      *wechatpay.Config
}

func NewPayscoreHandler(db *gorm.DB, provider wechatpay.PayscoreProvider, cfg *wechatpay.Config) *PayscoreHandler {
	return &PayscoreHandler{db: db, provider: provider, cfg: cfg}
}

func centsValue(p *models.Cents) int64 {
	if p == nil {
		return 0
	}
	return int64(*p)
}

// serviceOrderNo 用订单 UUID 去掉连字符作为支付分 out_order_no（微信上限 32 字符）。
func serviceOrderNo(order *models.Order) string {
	return strings.ReplaceAll(order.ID, "-", "")
}

func (h *PayscoreHandler) creditPayload(order *models.Order) gin.H {
	payload := gin.H{
		"order_id":            order.ID,
		"deposit_tier":        order.DepositTier,
		"deposit_credit_path": order.DepositCreditPath,
		"credit_state":        order.CreditState,
		"risk_amount_cents":   order.CreditRiskAmountCents,
		"service_order_no":    order.CreditServiceOrderNo,
		"mock":                h.provider.IsMock(),
		"requires_assessment": services.RequiresCreditAssessment(order.DepositTier, order.DepositCreditPath, orderDepositCents(order), wechatpay.CreditAssessmentEnabled()),
		// #2327 D0: 前端 openBusinessView 需要的拉起凭证与过期时间。
		"credit_package": order.CreditPackage,
		// #2352 F1: 评测页需提示「订单已创建，请在截止前完成评测与支付」。
		"order_status": order.Status,
	}
	if order.PaymentDeadline != nil {
		payload["payment_deadline"] = order.PaymentDeadline.Format(time.RFC3339)
	} else {
		payload["payment_deadline"] = nil
	}
	if order.CreditPackageExpireAt != nil {
		payload["credit_package_expire_at"] = order.CreditPackageExpireAt.Format(time.RFC3339)
	} else {
		payload["credit_package_expire_at"] = nil
	}
	return payload
}

// CreateAssessment POST /orders/:id/credit-assessment
// 幂等：已 approved 直接返回现状；已 pending 复用同一 out_order_no（微信允许重复创建吗？不允许，
// 所以 pending 时返回现状，由前端轮询 status 或重新进入评测页）。
func (h *PayscoreHandler) CreateAssessment(c *gin.Context) {
	ctx := c.Request.Context()
	db := h.db.WithContext(ctx)
	localUserID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "未登录"})
		return
	}

	var order models.Order
	if err := db.Where("id = ?", c.Param("id")).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "订单不存在"})
		return
	}
	if order.UserID != localUserID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权操作该订单"})
		return
	}
	// #3170：评测停用时整条链路不参与（不建单、不调 provider、不写库）。
	// 短路点放在归属校验之后、档位谓词之前：三档（full/reduced/zero）返回同一口径，
	// 不因档位差异落到「该订单无需信用评估」；也不向他人订单泄漏状态。
	if !wechatpay.CreditAssessmentEnabled() {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "信用评测已停用"})
		return
	}
	if !services.RequiresCreditApprovalForOrder(order.DepositTier, order.DepositCreditPath, orderDepositCents(&order)) {
		// #2980：豁免由「信用路径 + 押金」共同决定（仅历史非 payscore 零押金单），
		// 不再是档位自身属性；文案不得把豁免说成「该档位无需评估」。
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该订单无需信用评估（历史零押金订单）"})
		return
	}
	switch order.CreditState {
	case services.CreditStateApproved:
		// 幂等：已通过不重复建单
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": h.creditPayload(&order)})
		return
	case services.CreditStatePending:
		// #2352 F3（2026-11-15 真机发现）：下单即落 pending，但服务单可能尚未创建
		// （credit_service_order_no 为空）。此时必须补建，否则页面误判「评测进行中」
		// 而永远轮询，评测标的金额一直是 0 → 前端显示「—」。
		if order.CreditServiceOrderNo != "" {
			// 幂等：同一 out_order_no 重复创建会被微信拒绝
			c.JSON(http.StatusOK, gin.H{"code": 20000, "data": h.creditPayload(&order)})
			return
		}
	}

	price := int64(0)
	if h.db != nil && order.InstrumentID != "" {
		var inst models.Instrument
		if err := h.db.WithContext(ctx).Where("id = ?", order.InstrumentID).First(&inst).Error; err == nil {
			price = centsValue(inst.TotalPrice)
		}
	}
	// #2352 Rev.2 D2: 评测标的 = 乐器原价（与押金档位/差额无关）。
	risk := creditRiskAmount(price, order.DepositFull)
	if risk <= 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "信用评估需要乐器价格"})
		return
	}

	outOrderNo := serviceOrderNo(&order)
	var appID, serviceID, notifyURL string
	if h.cfg != nil {
		appID = h.cfg.AppID
		serviceID = h.cfg.PayScoreServiceID
		notifyURL = h.cfg.NotifyURL
	}
	created, err := h.provider.CreateOrder(ctx, wechatpay.PayScoreCreateParams{
		ServiceID:  serviceID,
		OutOrderNo: outOrderNo,
		AppID:      appID,
		RiskFund:   wechatpay.PayScoreRiskFund{Name: wechatpay.RiskFundName, Amount: risk},
		NotifyURL:  notifyURL,
	})
	if err != nil {
		// 外部依赖失败必须透传，不得静默降级为“已通过”
		log.Printf("[Payscore] create payscore order failed: %v", err)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": "发起信用评估失败，请稍后再试"})
		return
	}

	// #2327 D0: package 是前端拉起微信支付分业务视图的唯一凭证。
	// 真实 provider 必须带回 package；缺失则拒绝（不得返回 200 让前端空拉起）。
	order.CreditPackage = created.Package
	if created.Package != "" {
		expireAt := time.Now().Add(wechatpay.PayScorePackageTTL())
		order.CreditPackageExpireAt = &expireAt
	} else if !h.provider.IsMock() {
		c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": "发起信用评估失败: 微信未返回 package"})
		return
	}

	order.CreditState = services.CreditStatePending
	order.CreditRiskAmountCents = risk
	order.CreditServiceOrderNo = outOrderNo
	if err := h.db.WithContext(ctx).Model(&models.Order{}).Where("id = ?", order.ID).Updates(map[string]interface{}{
		"credit_state":             order.CreditState,
		"credit_risk_amount_cents": order.CreditRiskAmountCents,
		"credit_service_order_no":  order.CreditServiceOrderNo,
		"credit_package":           order.CreditPackage,
		"credit_package_expire_at": order.CreditPackageExpireAt,
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "保存信用评估状态失败"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": h.creditPayload(&order)})
}

// GetCreditStatus GET /orders/:id/credit-status
func (h *PayscoreHandler) GetCreditStatus(c *gin.Context) {
	ctx := c.Request.Context()
	db := h.db.WithContext(ctx)
	localUserID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "未登录"})
		return
	}

	var order models.Order
	if err := db.Where("id = ?", c.Param("id")).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "订单不存在"})
		return
	}
	if order.UserID != localUserID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权查看该订单"})
		return
	}

	// #2327 D5: 前端轮询本接口时顺带向 provider 查询评估结果并落库，
	// 否则 credit_state 永远停在 pending，enforce 开启后无法支付。
	h.refreshCreditState(ctx, &order)

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": h.creditPayload(&order)})
}

// refreshCreditState 在 pending 态向 provider 查询并推进状态机（幂等）。
func (h *PayscoreHandler) refreshCreditState(ctx context.Context, order *models.Order) {
	if h == nil || h.provider == nil || h.db == nil {
		return
	}
	// #3170：评测停用时不向 provider 查询（GetCreditStatus 是唯一调用方，
	// 单点短路，禁止在调用点另写判断）。
	if !wechatpay.CreditAssessmentEnabled() {
		return
	}
	if order.CreditState != services.CreditStatePending || order.CreditServiceOrderNo == "" {
		return
	}
	serviceID := ""
	if h.cfg != nil {
		serviceID = h.cfg.PayScoreServiceID
	}
	remote, err := h.provider.QueryOrder(ctx, serviceID, order.CreditServiceOrderNo)
	if err != nil {
		// 外部查询失败不改状态（保持 pending，等待下次轮询/回调）。
		return
	}
	event := creditEventFromProviderState(remote.State)
	if event == "" {
		return
	}
	next, err := services.NextCreditState(order.CreditState, event)
	if err != nil {
		return
	}
	if next == order.CreditState {
		return
	}
	updates := map[string]interface{}{"credit_state": next}
	if services.IsCreditSettled(next) {
		updates["credit_assessed_at"] = time.Now()
	}
	if err := h.db.Model(&models.Order{}).Where("id = ?", order.ID).Updates(updates).Error; err != nil {
		return
	}
	order.CreditState = next
}

// creditEventFromProviderState 把 provider 状态映射为状态机事件。
// mock provider 直接返回 approved/rejected；真实微信返回 CREATED/DOING/DONE/CANCELED/EXPIRED。
func creditEventFromProviderState(state string) string {
	switch strings.ToLower(state) {
	case "doing", "approved", "done":
		return services.CreditEventApprove
	case "rejected":
		return services.CreditEventReject
	case "canceled", "cancelled", "expired":
		return services.CreditEventExpire
	default:
		return ""
	}
}

// creditRiskAmount 落实 #2352 Rev.2 D2：评测标的恒为乐器原价；
// 仅当原价缺失时退回押金快照（兼容历史数据）。
func creditRiskAmount(price int64, fullDeposit *models.Cents) int64 {
	if price > 0 {
		return price
	}
	if fullDeposit != nil {
		return int64(*fullDeposit)
	}
	return 0
}
