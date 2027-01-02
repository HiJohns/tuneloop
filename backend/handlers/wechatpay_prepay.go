package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"net/http"
	"strings"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

type PrepayRequest struct {
	OrderID string `json:"order_id"` // required for rent/repair/damage; empty allowed for renewal/membership
	// #3880: 合单支付（rent-only，2–10 单）；与 OrderID 互斥，客户端 amount 被忽略。
	OrderIDs   []string `json:"order_ids,omitempty"`
	OrderType  string   `json:"order_type" binding:"required"` // rent | repair | damage | renewal | membership
	Amount     float64  `json:"amount"`                        // membership: client base fee ignored — server re-prices from system_settings (#3400) or session+coupon (#1682)
	OpenID     string   `json:"open_id,omitempty"`
	GiftUsed   float64  `json:"gift_used"`
	SessionID  string   `json:"session_id,omitempty"`  // membership: two-phase registration session (#1663)
	CouponCode string   `json:"coupon_code,omitempty"` // 通用优惠码（OREZ waive 全免 / ENO percent 1%，#1719）
	// #2352 Rev.2 D3: 支付页自选押金档位（rent 专用；确认页不再选择）。
	DepositTier  string   `json:"deposit_tier,omitempty"`
	GuarantorIDs []string `json:"guarantor_ids,omitempty"`
}

type PrepayResponse struct {
	Success bool        `json:"success"`
	Message string      `json:"message,omitempty"`
	Data    *PrepayData `json:"data,omitempty"`
}

type PrepayData struct {
	OutTradeNo string `json:"out_trade_no"`
	PrepayID   string `json:"prepay_id,omitempty"`
	CodeURL    string `json:"code_url,omitempty"`
	H5URL      string `json:"h5_url,omitempty"`
	AppID      string `json:"app_id,omitempty"`
	TimeStamp  string `json:"time_stamp,omitempty"`
	NonceStr   string `json:"nonce_str,omitempty"`
	Package    string `json:"package,omitempty"`
	SignType   string `json:"sign_type,omitempty"`
	PaySign    string `json:"pay_sign,omitempty"`
	// #3880 合单支付 additive 字段：out_trade_no 为 combine_out_trade_no。
	Combine   bool                    `json:"combine,omitempty"`
	SubOrders []PrepayCombineSubOrder `json:"sub_orders,omitempty"`
}

// PrepayCombineSubOrder 描述合单支付中的一笔子单（金额单位：分）。
type PrepayCombineSubOrder struct {
	OrderID    string `json:"order_id"`
	OutTradeNo string `json:"out_trade_no"`
	Amount     int64  `json:"amount"`
}

// createPendingDamageRecord closes any stale pending damage records for the
// order and inserts the new pending record inside one transaction. Locking the
// order row serializes concurrent prepay calls for the same order.
func createPendingDamageRecord(db *gorm.DB, record *models.OrderPaymentRecord, orderID string) error {
	return db.Transaction(func(tx *gorm.DB) error {
		var locked models.Order
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Select("id").Where("id = ?", orderID).First(&locked).Error; err != nil {
			return err
		}
		if err := closePendingDamagePaymentRecords(tx, orderID, ""); err != nil {
			return err
		}
		return tx.Create(record).Error
	})
}

func PrepayOrder(c *gin.Context) {
	var req PrepayRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	// #2096 修复（审计 P0）：标准支付页以 `type=repair_service` 跳转（与
	// /pay/calculate 的 type 同源），prepay 的规范 order_type 为 "repair"
	// （#1942 金额权威/状态门/侧效应均注册在 repair 分支）。入口统一规范化，
	// 覆盖 weapp/H5/未来入口，避免 invalid order_type 400 阻断支付主链路。
	if req.OrderType == "repair_service" {
		req.OrderType = "repair"
	}

	validTypes := map[string]bool{"rent": true, "repair": true, "damage": true, "renewal": true, "membership": true, "payment_shortfall": true, "loss": true}
	if !validTypes[req.OrderType] {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "支付业务类型无效，请返回上一页重新发起"})
		return
	}

	// #3880: 一键合并支付（additive order_ids）走独立分支，单笔 order_id 路径不变。
	if len(req.OrderIDs) > 0 {
		prepayCombineRent(c, &req)
		return
	}

	// #3521/#3578 乐币抵扣入口校验（prepay 侧统一判定，拒绝时不落支付记录）
	giftUsedCents := models.FromYuan(req.GiftUsed)
	if req.GiftUsed < 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币抵扣金额不合法"})
		return
	}
	if req.GiftUsed > 0 && (req.GiftUsed != math.Trunc(req.GiftUsed) || giftUsedCents%100 != 0) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币必须为整点数（100 分/点）"})
		return
	}
	if req.GiftUsed > 0 && req.CouponCode != "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "优惠码与乐币不可同时使用"})
		return
	}
	if req.GiftUsed > 0 && !giftPointsAllowedOrderType(req.OrderType) {
		if req.OrderType == "membership" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "会员费不支持乐币抵扣"})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该支付类型不支持乐币抵扣"})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)
	db := database.GetDB().WithContext(ctx)
	cfg := wechatpay.GetConfig()

	// For customer (USER) JWT, tenantID is empty — derive from the order
	if tenantID == "" && req.OrderID != "" {
		var order struct{ TenantID string }
		if err := db.Table("orders").Select("tenant_id").Where("id = ?", req.OrderID).Scan(&order).Error; err == nil && order.TenantID != "" {
			tenantID = order.TenantID
		} else {
			// #1942 维修服务单无 orders 行，租户从 repair_requests 推导
			var rr struct{ TenantID string }
			if err := db.Table("repair_requests").Select("tenant_id").Where("id = ?", req.OrderID).Scan(&rr).Error; err == nil {
				tenantID = rr.TenantID
			}
		}
	}

	// out_trade_no 列 varchar(32)；orderType 前缀可能超长（如
	// payment_shortfall=17）→ 前缀截断至 14，uuid8+unix 保证唯一（#1838）。
	orderTypePrefix := req.OrderType
	if len(orderTypePrefix) > 14 {
		orderTypePrefix = orderTypePrefix[:14]
	}
	outTradeNo := fmt.Sprintf("%s%s%d", orderTypePrefix, uuid.New().String()[:8], time.Now().Unix())

	// membership payments have no pre-existing order: OrderID
	// holds the local user id, resolved from the JWT (iam_sub).
	// Two-phase session flow (#1663): the user does NOT exist locally yet
	// (no-orphan principle) → OrderID stays nil (uuid column must be null).
	effectiveOrderID := req.OrderID
	if req.OrderType == "membership" && req.SessionID == "" && effectiveOrderID == "" {
		var localUser models.User
		if err := db.Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
			effectiveOrderID = localUser.ID
			// Customer JWT carries no tid; use the local cache's tenant
			// (zero UUID is valid and satisfies the not-null uuid column).
			if tenantID == "" {
				tenantID = localUser.TenantID
			}
		} else {
			effectiveOrderID = userID
		}
	}

	// #2110: 订单类支付必须携带 order_id——空 id 会跳过订单分支走通用流程，
	// 生成与订单脱钩的孤儿支付记录（且 0 元 waived 直接"成功"）。
	switch req.OrderType {
	case "rent", "repair", "damage", "payment_shortfall", "loss":
		if effectiveOrderID == "" {
			log.Printf("[PrepayOrder] missing order id: orderType=%s user=%s", req.OrderType, userID)
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "缺少业务单据标识，无法发起支付"})
			return
		}
	}

	// #2327 D5/D12: 租金支付前先过支付分闸门（PAYSCORE_ENFORCE=false 时放行）。
	// 放在创建支付记录/调用微信之前，避免"已建单但被闸门拒绝"的孤儿支付记录。
	if req.OrderType == "rent" && effectiveOrderID != "" {
		// #2352 Rev.2 D3: 记录用户在支付页选择的押金档位（full|reduced|zero）。
		if req.DepositTier != "" {
			var order models.Order
			if err := db.Select("id", "deposit_tier", "deposit_full", "deposit_reduced").
				Where("id = ?", effectiveOrderID).First(&order).Error; err == nil {
				// #3516 D-10: after a manual deposit amount edit the order clears
				// deposit_tier; a deposit_tier sent by the payment page must not
				// overwrite the staff-adjusted deposit.
				if order.DepositTier != "" {
					tier, dep, verr := resolvePaymentDepositTier(req.DepositTier, order.DepositFull, order.DepositReduced, req.GuarantorIDs)
					if verr != nil {
						c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": verr.Error()})
						return
					}
					if err := db.Model(&models.Order{}).Where("id = ?", order.ID).
						Updates(map[string]interface{}{"deposit_tier": tier, "deposit": dep}).Error; err != nil {
						c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新押金档位失败，请稍后重试"})
						return
					}
				}
			}
		}
		if err := creditGateError(db, effectiveOrderID); err != nil {
			failCreditGate(c, err)
			return
		}
	}

	// Last-resort: never persist an empty string into a uuid column
	if tenantID == "" {
		tenantID = "00000000-0000-0000-0000-000000000000"
	}
	// Session flow (#1663): the payer has no account yet (no-orphan
	// principle) — JWT user_id may be empty; store the zero UUID.
	if req.OrderType == "membership" && req.SessionID != "" && userID == "" {
		userID = "00000000-0000-0000-0000-000000000000"
	}

	record := models.OrderPaymentRecord{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		UserID:     userID,
		OrderType:  req.OrderType,
		OutTradeNo: &outTradeNo,
		Amount:     models.FromYuan(req.Amount),
		Type:       "payment",
		Status:     "pending",
		CreatedAt:  time.Now(),
		UpdatedAt:  time.Now(),
	}
	if effectiveOrderID != "" {
		record.OrderID = &effectiveOrderID
	}

	// Store gift points usage on the payment record for callback consumption
	if req.GiftUsed > 0 {
		raw := fmt.Sprintf(`{"gift_used":%d}`, int64(models.FromYuan(req.GiftUsed)))
		record.RawResponse = &raw
	}

	// Two-phase registration session flow (#1663): the membership fee is
	// priced server-side from the session + optional coupon — the client's
	// amount is ignored (计费以后端为准).
	sessionFlow := req.OrderType == "membership" && req.SessionID != ""

	// Anonymous guard (#1682 regression): every flow except the two-phase
	// membership session requires a logged-in user. An empty user_id would
	// violate the uuid column and (with the previously unchecked Create) the
	// payment record silently never persisted — the WeChat callback then can
	// never find the payment and orders stay stuck after a real charge.
	if !sessionFlow && userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}

	// #1752: duplicate-membership-payment guard — a logged-in (non-session)
	// membership prepay must be rejected when the user already paid or is
	// already activated. The check-create race is acceptable: WeChat
	// out_trade_no uniqueness is the backstop.
	if req.OrderType == "membership" && !sessionFlow {
		var paidCount int64
		if err := db.Model(&models.OrderPaymentRecord{}).
			Where("user_id = ? AND order_type = ? AND status = ?", userID, "membership", "paid").
			Count(&paidCount).Error; err == nil && paidCount > 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "会员已激活，无需重复支付"})
			return
		}
		var u models.User
		if err := db.Select("membership_level_id").Where("id = ?", userID).First(&u).Error; err == nil && u.MembershipLevelID != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "会员已激活，无需重复支付"})
			return
		}
	}

	var session models.RegistrationSession
	if sessionFlow {
		if err := db.Where("id = ? AND status = ?", req.SessionID, "pending").First(&session).Error; err != nil {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "registration session not found or not pending"})
			return
		}
		// #1688: the payment record's user_id must reference the reserved
		// local user (consumption records queryable after activation), not
		// the zero UUID.
		if session.LocalUserID != nil {
			record.UserID = *session.LocalUserID
		}
		// Dedicated column: the session link must survive the payment
		// callback, which overwrites RawResponse with the callback result
		// (#1664 audit: real-callback session_id was lost in RawResponse).
		record.SessionID = &req.SessionID
	}

	// 服务端定价（#1719 优惠码通用化）：金额基础值 = session 价（membership
	// 两阶段）或客户端金额（其余 order type）。优惠码对所有支付类型通用：
	// waive（OREZ）→ 0；percent（ENO）→ 按 value 比例。客户端金额不可信。
	// #1744 业务修正：优惠码适用【整单所有费用】（租金+押金+物流+逾期+定损），
	// 整单统一折扣——OREZ 全免（实付 0）、ENO 整单 × 比例。
	baseAmount := models.FromYuan(req.Amount)
	if sessionFlow {
		baseAmount = session.Amount
	} else if req.OrderType == "membership" {
		// #3400: 非 session 会费同样由服务端定价（system_settings.membership_fee，元→分），
		// 客户端金额仅用于页面展示/优惠码预览 —— URL 可改，金额不可信。
		baseAmount = models.FromYuan(getMembershipFee(db))
	}
	// #1942 维修服务单：金额由服务端按报价（或加价）重算，客户端金额不可信；
	// 且只允许在可支付状态发起（初付 pending_payment / 加价补差 adjust_pending /
	// 补缴支付 closed + pending 补缴记录）——防重复扣款（审计 F3，RS-API-7）。
	if req.OrderType == "repair" && effectiveOrderID != "" {
		var rr models.RepairRequest
		if err := db.Where("id = ?", effectiveOrderID).First(&rr).Error; err == nil && rr.Type == repairServiceTypeVal {
			switch rr.Status {
			case models.RepairReqStatusPendingPay, models.RepairReqStatusAdjustPending:
				amount, msg := repairServicePaymentAmount(&rr)
				if msg != "" {
					c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": msg})
					return
				}
				baseAmount = amount
			case models.RepairReqStatusClosed:
				// RS-API-7 补缴支付：金额 = pending 补缴记录额（服务端权威）
				var shortfallRec models.OrderPaymentRecord
				if err := db.Where("order_id = ? AND order_type = ? AND type = ? AND status = ? AND method = ?",
					rr.ID, "repair", "payment", "pending", "shortfall").
					Order("created_at DESC").First(&shortfallRec).Error; err != nil {
					c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "没有待支付的补缴金额"})
					return
				}
				baseAmount = shortfallRec.Amount
			default:
				c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "当前维修服务状态不支持支付"})
				return
			}
		}
	}
	// #3516 D-4/D-9: rent prepay is priced from the order's authoritative
	// payable (pricing_breakdown.total_amount + deposit + shipping_fee), never
	// the client-supplied amount. Runs after deposit-tier handling and before
	// coupon/gift calculations so edited orders can never be paid at the old
	// amount. Historic/test orders without PB keep the existing req.Amount path.
	if req.OrderType == "rent" && effectiveOrderID != "" {
		var order models.Order
		if err := db.Where("id = ?", effectiveOrderID).First(&order).Error; err == nil {
			if payable, ok := rentOrderPayableCents(order); ok {
				baseAmount = payable
			}
		}
	}
	// #3602 D4: damage prepay is priced from the single damage authority
	// (loadDamagePayment -> computeDamageBreakdown), never the client-supplied
	// amount. Zero payable damage is rejected before any record is created.
	if req.OrderType == "damage" && effectiveOrderID != "" {
		var calcResp PaymentCalculateResponse
		if err := loadDamagePayment(db, effectiveOrderID, &calcResp); err != nil {
			log.Printf("[PrepayOrder] load damage payment failed for %s: %v", effectiveOrderID, err)
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "无法计算定损应付金额，请稍后重试"})
			return
		}
		if calcResp.Amount <= 0 {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "没有待支付的定损金额"})
			return
		}
		baseAmount = models.Cents(math.Round(calcResp.Amount))
	}
	// #3516: coupon snapshot "original amount" must use the server-priced
	// pre-coupon base, never models.FromYuan(req.Amount).
	preCouponBaseAmount := baseAmount
	couponApplied := ""
	if req.CouponCode != "" {
		var coupon models.Coupon
		if err := db.Where("code = ? AND active = ?", strings.ToUpper(req.CouponCode), true).First(&coupon).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "优惠码无效"})
			return
		}
		pricing, err := resolveCouponPricing(coupon, baseAmount)
		if err != nil {
			if errors.Is(err, ErrCouponConfig) {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "优惠码配置异常，请联系客服"})
				return
			}
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "优惠码无效"})
			return
		}
		baseAmount = pricing.FinalCents
		couponApplied = coupon.Code
	}
	// #1948 乐器丢失补缴（LS-03/LS-06）：金额 = 该订单 pending 补缴记录合计（服务端权威）
	if req.OrderType == "loss" && effectiveOrderID != "" {
		var shortfallInt int64
		if err := db.Model(&models.OrderPaymentRecord{}).
			Where("order_id = ? AND order_type = ? AND type = ? AND status = ? AND method = ?",
				effectiveOrderID, "loss", "payment", "pending", "loss").
			Select("COALESCE(SUM(amount), 0)").Scan(&shortfallInt).Error; err != nil || shortfallInt <= 0 {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "没有待支付的赔偿补缴金额"})
			return
		}
		baseAmount = models.Cents(shortfallInt)
	}

	// #3521 乐币抵扣：服务端应付额校验 + 余额/比例上限校验，并以服务端应付额重算
	// 现金缺口（修复 repair/loss 服务端重算金额后未减乐币的问题）。
	if giftUsedCents > 0 {
		grossCents, msg := resolvePrepayGrossCents(db, userID, tenantID, req.OrderType, effectiveOrderID)
		if msg != "" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": msg})
			return
		}
		requestedAmountCents := models.FromYuan(req.Amount)
		if requestedAmountCents+giftUsedCents != grossCents || giftUsedCents > grossCents {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "支付金额与订单金额不一致，请返回支付页刷新后重试"})
			return
		}
		var localUser models.User
		if err := db.WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "用户信息不存在，请重新登录"})
			return
		}
		balance, err := services.GetUserPointsBalance(db, localUser.ID)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询乐币余额失败，请稍后重试"})
			return
		}
		if giftUsedCents > balance {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币余额不足"})
			return
		}
		rentBaseCents, baseMsg := resolvePrepayGiftBaseCents(db, req.OrderType, effectiveOrderID)
		if baseMsg != "" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": baseMsg})
			return
		}
		var giftOrder models.Order
		if err := db.Where("id = ?", effectiveOrderID).First(&giftOrder).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币比例配置无效，暂不可使用乐币"})
			return
		}
		ratioNum, ratioDen, ratioOK := resolveOrderPointsRatio(db, giftOrder)
		if !ratioOK {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币比例配置无效，暂不可使用乐币"})
			return
		}
		capPoints, capErr := services.CalcPointsCap(int64(rentBaseCents), ratioNum, ratioDen)
		if capErr != nil || giftUsedCents > models.Cents(capPoints*100) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币抵扣超出本单上限"})
			return
		}
		baseAmount = grossCents - giftUsedCents
		record.GiftPointsUsed = giftUsedCents
	}

	record.Amount = baseAmount // server-priced; never trust the client amount

	// #1744: 优惠码使用订单快照 — prepay 服务端重算后回写订单，
	// 优惠事实（码 + 折扣金额分）落库可审计/对账重现。
	// 仅非 session 流程（有 order_id）；幂等（重复 prepay 覆盖写同值）；
	// 失败仅 log 不阻断支付主流程（事后对账可发现）。
	// 折扣 = 整单原价 − 整单折后实付（含押金）。
	if couponApplied != "" && effectiveOrderID != "" {
		originalAmount := preCouponBaseAmount   // 优惠前（服务端定价口径，分）
		discount := originalAmount - baseAmount // OREZ 全免 → 原价；ENO → 原价−折后
		if discount < 0 {
			discount = 0
		}
		if err := db.Model(&models.Order{}).Where("id = ?", effectiveOrderID).
			Updates(map[string]interface{}{"coupon_code": couponApplied, "coupon_discount": int64(discount)}).Error; err != nil {
			log.Printf("[PrepayOrder] failed to write coupon snapshot for order %s: %v", effectiveOrderID, err)
		}
		// #1853: 逐笔折扣入库 — 值随 record 的 Create 一起持久化（此时 record
		// 尚未落库，先赋字段；session 流程另有 RawResponse 记录码，本字段同样生效）。
		cc := couponApplied
		record.CouponCode = &cc
		record.CouponDiscount = models.Cents(discount)
	}

	if sessionFlow {
		sessionRaw := map[string]interface{}{"session_id": req.SessionID, "original_amount": int64(session.Amount)}
		if couponApplied != "" {
			sessionRaw["coupon_code"] = couponApplied
		}
		if rawJSON, err := json.Marshal(sessionRaw); err == nil {
			if record.RawResponse != nil {
				var existing map[string]interface{}
				if json.Unmarshal([]byte(*record.RawResponse), &existing) == nil {
					for k, v := range sessionRaw {
						existing[k] = v
					}
					if merged, err := json.Marshal(existing); err == nil {
						mergedStr := string(merged)
						record.RawResponse = &mergedStr
					}
				}
			} else {
				rawStr := string(rawJSON)
				record.RawResponse = &rawStr
			}
		}
	}

	// 零金额校验（#1682 调整）：无优惠码且无乐币抵扣时金额必须为正；waive 优惠码
	// 或纯乐币（gift_used 覆盖整单）后为 0 合法（走下方 0 元记账分支）。
	if baseAmount < 0 || (baseAmount == 0 && couponApplied == "" && giftUsedCents <= 0) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "支付金额必须大于 0"})
		return
	}

	// #3521 audit: renewal days must be resolved before the zero-cash branch,
	// otherwise a pure gift-point renewal reaches applyRenewalSideEffects with
	// Days=nil and fails with "invalid renewal metadata".
	if req.OrderType == "renewal" && record.Days == nil {
		if req.OrderID != "" {
			var prev models.OrderPaymentRecord
			if err := db.Where("order_id = ? AND order_type = ? AND type = ? AND days IS NOT NULL",
				req.OrderID, "renewal", "payment").
				Order("created_at desc").First(&prev).Error; err == nil && prev.Days != nil {
				d := *prev.Days
				record.Days = &d
			}
		}
		if record.Days == nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "续期信息缺失，请返回续期页重新发起"})
			return
		}
	}

	// Full waiver (amount = 0): no WeChat payment is created; the record is
	// booked as paid and the callback-equivalent side effects run
	// (server-side account creation) — #1719 通用化：任意 order type 优惠后
	// 为 0 均走此路径（原仅 sessionFlow）。
	if baseAmount == 0 {
		record.Status = "paid"
		if giftUsedCents > 0 && couponApplied == "" {
			record.Method = strPtr("points")
		} else {
			record.Method = strPtr("waived")
		}
		now := time.Now()
		record.UpdatedAt = now

		tx := db.Begin()
		if err := tx.Create(&record).Error; err != nil {
			tx.Rollback()
			log.Printf("[PrepayOrder] failed to save waiver payment record: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create payment record"})
			return
		}
		if err := applySideEffects(tx, &record, now); err != nil {
			tx.Rollback()
			log.Printf("[PrepayOrder] waiver side effects failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "支付后续处理失败，请稍后重试"})
			return
		}
		tx.Commit()

		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": PrepayResponse{
				Success: true,
				Data: &PrepayData{
					OutTradeNo: outTradeNo,
				},
			},
		})
		return
	}

	client := wechatpay.GetClient()

	switch req.OrderType {
	case "rent", "repair", "damage", "payment_shortfall", "loss":
		// #3401: provider 由客户端能力决定（单一 owner payProviderFor）：
		//   - 非小程序（H5/PC 浏览器）→ Native 扫码，与 openid 无关，跳过 IAM 解析；
		//   - 小程序 → 按需回填 openid（body open_id → IAM），缺 openid 显式 40002。
		isMiniProgram := isMiniProgramClient(c)
		if isMiniProgram && req.OpenID == "" && userID != "" {
			// #1684/#2016 S2: openid 权威源 = beaconiam 绑定表；middleware.GetUserID
			// returns the IAM sub → 直接按 IAM sub 解析。
			if oid, rErr := services.NewIAMClient().ResolveUserOpenid(userID); rErr != nil {
				log.Printf("[PrepayOrder] resolve openid failed: user=%s err=%v", userID, rErr)
			} else if oid != "" {
				req.OpenID = oid
			}
		}
		provider := payProviderFor(isMiniProgram, req.OpenID)
		if provider == payProviderReject {
			// 小程序端没有 openid 时绝不静默降级 Native 扫码：weapp 无法展示
			// 二维码，用户只会「到达付款页却未扣款」（2026-09-06 预生产 incident）。
			log.Printf("[PrepayOrder] weapp prepay without openid refused: orderType=%s user=%s orderID=%q tenant=%s",
				req.OrderType, userID, effectiveOrderID, tenantID)
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "微信支付身份缺失，请退出后重新登录再试"})
			return
		}
		if provider == payProviderNative {
			log.Printf("[PrepayOrder] native QR (browser client): orderType=%s user=%s orderID=%q",
				req.OrderType, userID, effectiveOrderID)
			result, err := client.CreateNativeOrder(ctx, wechatpay.NativeParams{
				OutTradeNo:  outTradeNo,
				TotalAmount: int64(record.Amount),
				Description: fmt.Sprintf("乐器租赁订单"),
				NotifyURL:   cfg.NotifyURL,
			})
			if err != nil {
				record.Status = "failed"
				fr := err.Error()
				record.FailReason = &fr
				if err := db.Create(&record).Error; err != nil {
					log.Printf("[PrepayOrder] failed to save payment record: %v", err)
					c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
					return
				}
				log.Printf("[PrepayOrder] create native order failed: orderType=%s user=%s outTradeNo=%s err=%v",
					req.OrderType, userID, outTradeNo, err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建支付单失败，请稍后重试"})
				return
			}
			record.Method = strPtr("native")
			record.CodeURL = &result.CodeURL
			var saveErr error
			if req.OrderType == "damage" {
				saveErr = createPendingDamageRecord(db, &record, effectiveOrderID)
			} else {
				saveErr = db.Create(&record).Error
			}
			if saveErr != nil {
				log.Printf("[PrepayOrder] failed to save payment record: %v", saveErr)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
				return
			}
			c.JSON(http.StatusOK, gin.H{
				"code": 20000,
				"data": PrepayResponse{
					Success: true,
					Data: &PrepayData{
						OutTradeNo: outTradeNo,
						CodeURL:    result.CodeURL,
					},
				},
			})
			return
		}

		// JSAPI payment (mini-program)
		result, err := client.CreateJSAPIOrder(ctx, wechatpay.JSAPIParams{
			OutTradeNo:  outTradeNo,
			OpenID:      req.OpenID,
			TotalAmount: int64(record.Amount),
			Description: fmt.Sprintf("乐器租赁订单"),
			NotifyURL:   cfg.NotifyURL,
		})
		if err != nil {
			record.Status = "failed"
			fr := err.Error()
			record.FailReason = &fr
			if err := db.Create(&record).Error; err != nil {
				log.Printf("[PrepayOrder] failed to save payment record: %v", err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
				return
			}
			log.Printf("[PrepayOrder] create jsapi order failed: orderType=%s user=%s outTradeNo=%s err=%v",
				req.OrderType, userID, outTradeNo, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建支付单失败，请稍后重试"})
			return
		}
		record.Method = strPtr("jsapi")
		record.PrepayID = &result.PrepayID
		var saveErr error
		if req.OrderType == "damage" {
			saveErr = createPendingDamageRecord(db, &record, effectiveOrderID)
		} else {
			saveErr = db.Create(&record).Error
		}
		if saveErr != nil {
			log.Printf("[PrepayOrder] failed to save payment record: %v", saveErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": PrepayResponse{
				Success: true,
				Data: &PrepayData{
					OutTradeNo: outTradeNo,
					PrepayID:   result.PrepayID,
					AppID:      cfg.AppID,
					TimeStamp:  result.TimeStamp,
					NonceStr:   result.NonceStr,
					Package:    result.Package,
					SignType:   result.SignType,
					PaySign:    result.Sign,
				},
			},
		})

	case "renewal":
		// #3401: provider 由客户端能力决定（单一 owner payProviderFor）：
		// 浏览器恒 Native（与 openid 无关，跳过 IAM 解析）；小程序需 openid，
		// 缺 openid 显式 40002。
		isMiniProgram := isMiniProgramClient(c)
		if isMiniProgram && req.OpenID == "" && userID != "" {
			// #1719/#2016 S2: openid 权威源 = beaconiam 绑定表；middleware.GetUserID
			// returns the IAM sub → 直接按 IAM sub 解析。
			if oid, rErr := services.NewIAMClient().ResolveUserOpenid(userID); rErr != nil {
				log.Printf("[PrepayOrder] resolve openid failed: user=%s err=%v", userID, rErr)
			} else if oid != "" {
				req.OpenID = oid
			}
		}
		provider := payProviderFor(isMiniProgram, req.OpenID)
		if provider == payProviderReject {
			log.Printf("[PrepayOrder] renewal prepay without openid refused: user=%s", userID)
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "续期支付缺少微信身份，请重新进入后重试"})
			return
		}
		if provider == payProviderNative {
			log.Printf("[PrepayOrder] renewal native QR (browser client): user=%s", userID)
			result, err := client.CreateNativeOrder(ctx, wechatpay.NativeParams{
				OutTradeNo:  outTradeNo,
				TotalAmount: int64(record.Amount),
				Description: "租赁续期支付",
				NotifyURL:   cfg.NotifyURL,
			})
			if err != nil {
				record.Status = "failed"
				fr := err.Error()
				record.FailReason = &fr
				if err := db.Create(&record).Error; err != nil {
					log.Printf("[PrepayOrder] failed to save payment record: %v", err)
					c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
					return
				}
				log.Printf("[PrepayOrder] create renewal native order failed: user=%s outTradeNo=%s err=%v",
					userID, outTradeNo, err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建支付单失败，请稍后重试"})
				return
			}
			record.Method = strPtr("native")
			record.CodeURL = &result.CodeURL
			if err := db.Create(&record).Error; err != nil {
				log.Printf("[PrepayOrder] failed to save payment record: %v", err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
				return
			}
			c.JSON(http.StatusOK, gin.H{
				"code": 20000,
				"data": PrepayResponse{
					Success: true,
					Data: &PrepayData{
						OutTradeNo: outTradeNo,
						CodeURL:    result.CodeURL,
					},
				},
			})
			return
		}
		// Renewal Days were already resolved before the zero-cash branch (#3521).
		result, err := client.CreateJSAPIOrder(ctx, wechatpay.JSAPIParams{
			OutTradeNo:  outTradeNo,
			OpenID:      req.OpenID,
			TotalAmount: int64(record.Amount),
			Description: "租赁续期支付",
			NotifyURL:   cfg.NotifyURL,
		})
		if err != nil {
			record.Status = "failed"
			fr := err.Error()
			record.FailReason = &fr
			if err := db.Create(&record).Error; err != nil {
				log.Printf("[PrepayOrder] failed to save payment record: %v", err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
				return
			}
			log.Printf("[PrepayOrder] create renewal jsapi order failed: user=%s outTradeNo=%s err=%v",
				userID, outTradeNo, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建支付单失败，请稍后重试"})
			return
		}
		record.Method = strPtr("jsapi")
		record.PrepayID = &result.PrepayID
		if err := db.Create(&record).Error; err != nil {
			log.Printf("[PrepayOrder] failed to save payment record: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": PrepayResponse{
				Success: true,
				Data: &PrepayData{
					OutTradeNo: outTradeNo,
					PrepayID:   result.PrepayID,
					AppID:      cfg.AppID,
					TimeStamp:  result.TimeStamp,
					NonceStr:   result.NonceStr,
					Package:    result.Package,
					SignType:   result.SignType,
					PaySign:    result.Sign,
				},
			},
		})

	case "membership":
		// Membership registration fee — provider decided by payProviderFor (#3400/#3401):
		// 非小程序（浏览器/PC）→ Native 扫码（与 openid 无关）；小程序 → JSAPI，缺 openid → 显式拒绝。
		// openid 优先取两阶段 session 中已解析的微信身份（#1678）：weapp
		// 创建 session 时已通过 wx code/exchange_token 解析并存库，前端
		// 无需再调用 /api/wechat/openid。
		openid := req.OpenID
		if sessionFlow && openid == "" {
			openid = session.OpenID
		}
		isMiniProgram := isMiniProgramClient(c)
		provider := payProviderFor(isMiniProgram, openid)
		log.Printf("[PrepayOrder] provider=%s orderType=%s user=%s miniProgram=%v", provider, req.OrderType, userID, isMiniProgram)
		if provider == payProviderReject {
			// 小程序无 openid 时绝不静默降级 Native：weapp 无法展示二维码，
			// 用户只会「到达付款页却未扣款」（2026-09-06 预生产 incident 口径）。
			log.Printf("[PrepayOrder] membership prepay without openid refused: user=%s sessionFlow=%v", userID, sessionFlow)
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "membership payment requires open_id"})
			return
		}
		if provider == payProviderNative {
			// H5/PC 浏览器：Native 扫码（#3400/#3401，对齐 rent 家族 #1684/#2185）。
			log.Printf("[PrepayOrder] membership native QR (browser client): user=%s sessionFlow=%v", userID, sessionFlow)
			result, err := client.CreateNativeOrder(ctx, wechatpay.NativeParams{
				OutTradeNo:  outTradeNo,
				TotalAmount: int64(record.Amount),
				Description: "会员入会费",
				NotifyURL:   cfg.NotifyURL,
			})
			if err != nil {
				record.Status = "failed"
				fr := err.Error()
				record.FailReason = &fr
				if err := db.Create(&record).Error; err != nil {
					log.Printf("[PrepayOrder] failed to save payment record: %v", err)
					c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
					return
				}
				log.Printf("[PrepayOrder] create membership native order failed: user=%s sessionFlow=%v outTradeNo=%s err=%v",
					userID, sessionFlow, outTradeNo, err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建支付单失败，请稍后重试"})
				return
			}
			record.Method = strPtr("native")
			record.CodeURL = &result.CodeURL
			if err := db.Create(&record).Error; err != nil {
				log.Printf("[PrepayOrder] failed to save payment record: %v", err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
				return
			}
			c.JSON(http.StatusOK, gin.H{
				"code": 20000,
				"data": PrepayResponse{
					Success: true,
					Data: &PrepayData{
						OutTradeNo: outTradeNo,
						CodeURL:    result.CodeURL,
					},
				},
			})
			return
		}
		// 金额已由通用优惠码逻辑服务端重算（record.Amount，#1719）：sessionFlow
		// 用 session 价 + 优惠码，非 session 用服务端会费 + 优惠码（#3400）。
		amount := record.Amount
		result, err := client.CreateJSAPIOrder(ctx, wechatpay.JSAPIParams{
			OutTradeNo:  outTradeNo,
			OpenID:      openid,
			TotalAmount: int64(amount),
			Description: "会员入会费",
			NotifyURL:   cfg.NotifyURL,
		})
		if err != nil {
			record.Status = "failed"
			fr := err.Error()
			record.FailReason = &fr
			if err := db.Create(&record).Error; err != nil {
				log.Printf("[PrepayOrder] failed to save payment record: %v", err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
				return
			}
			log.Printf("[PrepayOrder] create membership jsapi order failed: user=%s sessionFlow=%v outTradeNo=%s err=%v",
				userID, sessionFlow, outTradeNo, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建支付单失败，请稍后重试"})
			return
		}
		record.Method = strPtr("jsapi")
		record.PrepayID = &result.PrepayID
		if err := db.Create(&record).Error; err != nil {
			log.Printf("[PrepayOrder] failed to save payment record: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save payment record"})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": PrepayResponse{
				Success: true,
				Data: &PrepayData{
					OutTradeNo: outTradeNo,
					PrepayID:   result.PrepayID,
					AppID:      cfg.AppID,
					TimeStamp:  result.TimeStamp,
					NonceStr:   result.NonceStr,
					Package:    result.Package,
					SignType:   result.SignType,
					PaySign:    result.Sign,
				},
			},
		})
	}
}

// resolvePrepayGrossCents 解析 prepay 场景下的服务端应付总额（分），复用
// /pay/calculate 的既有 loader，避免维护第二份金额口径（#3521）。
// 返回非空字符串表示无法计算应付额时的用户可见错误。
func resolvePrepayGrossCents(db *gorm.DB, userID, tenantID, orderType, orderID string) (models.Cents, string) {
	var resp PaymentCalculateResponse
	switch orderType {
	case "rent":
		loadRentPayment(db, userID, orderID, &resp)
	case "repair":
		var rr models.RepairRequest
		if err := db.Select("id", "type").Where("id = ?", orderID).First(&rr).Error; err == nil && rr.Type == repairServiceTypeVal {
			loadRepairServicePayment(db, userID, orderID, &resp)
		} else {
			loadRepairPayment(db, orderID, "repair", &resp)
		}
	case "damage":
		if err := loadDamagePayment(db, orderID, &resp); err != nil {
			return 0, "无法计算订单应付金额，请返回上一页重试"
		}
	case "renewal":
		loadRenewalPayment(db, orderID, &resp)
	case "payment_shortfall":
		if msg := loadShortfallPayment(db, orderID, &resp); msg != "" {
			return 0, msg
		}
	case "loss":
		var shortfallInt int64
		if err := db.Model(&models.OrderPaymentRecord{}).
			Where("order_id = ? AND order_type = ? AND type = ? AND status = ? AND method = ?",
				orderID, "loss", "payment", "pending", "loss").
			Select("COALESCE(SUM(amount), 0)").Scan(&shortfallInt).Error; err != nil {
			return 0, "无法计算订单应付金额，请返回上一页重试"
		}
		resp.Amount = float64(shortfallInt)
	default:
		return 0, "无法计算订单应付金额，请返回上一页重试"
	}
	grossCents := models.Cents(math.Round(resp.Amount))
	if grossCents <= 0 {
		return 0, "无法计算订单应付金额，请返回上一页重试"
	}
	return grossCents, ""
}

func strPtr(s string) *string { return &s }

// 支付 provider 判定取值（#3400/#3401）。payProviderFor 是 provider 选择的**单一 owner**：
// rent 家族、renewal、membership 全部复用同一判定。
const (
	payProviderJSAPI  = "jsapi"  // 小程序 + openid → 微信 JSAPI
	payProviderNative = "native" // 非小程序（H5/PC 浏览器）→ Native 扫码（code_url）
	payProviderReject = "reject" // 小程序 + 无 openid → 无法展示二维码，必须显式拒绝
)

// payProviderFor 决定本次 prepay 的支付 provider（#3401：按客户端能力，不按 openid）。
//
//   - 非小程序（H5/PC 浏览器）→ native，与 openid 是否存在无关（浏览器没有
//     requestPayment，无法完成 JSAPI 支付）；
//   - 小程序 + 无 openid → reject（weapp 无二维码可扫，静默降级会让用户
//     「到达付款页却未扣款」，见 2026-09-06 预生产 incident）；
//   - 小程序 + openid → jsapi。
func payProviderFor(isMiniProgram bool, openid string) string {
	if !isMiniProgram {
		return payProviderNative
	}
	if openid == "" {
		return payProviderReject
	}
	return payProviderJSAPI
}

// isMiniProgramClient reports whether the prepay request originates from the
// WeChat mini-program. Explicit X-Client-Platform wins over UA: the weapp client
// sends weapp/miniprogram, browser clients send h5/web/pc/browser. UA fallback
// (substring "miniProgram") catches legacy builds without the header; an explicit
// browser platform is never overridden by a misleading UA (e.g. web-view inside
// the mini-program).
func isMiniProgramClient(c *gin.Context) bool {
	switch strings.ToLower(strings.TrimSpace(c.GetHeader("X-Client-Platform"))) {
	case "weapp", "miniprogram", "mini-program":
		return true
	case "h5", "web", "pc", "browser":
		return false
	}
	return strings.Contains(c.GetHeader("User-Agent"), "miniProgram")
}

// QueryPayment handles POST /api/pay/query
func QueryPayment(c *gin.Context) {
	var req struct {
		OutTradeNo string `json:"out_trade_no" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var record models.OrderPaymentRecord
	combineOutTradeNo := ""
	if err := db.Where("out_trade_no = ?", req.OutTradeNo).First(&record).Error; err == nil {
		if record.CombineOutTradeNo != nil && *record.CombineOutTradeNo != "" {
			combineOutTradeNo = *record.CombineOutTradeNo
		}
	} else {
		var combineRec models.OrderPaymentRecord
		if err2 := db.Where("combine_out_trade_no = ?", req.OutTradeNo).First(&combineRec).Error; err2 != nil {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到支付记录，请重新发起支付"})
			return
		}
		combineOutTradeNo = req.OutTradeNo
	}

	client := wechatpay.GetClient()
	// #3880: 合单支付只能走合单查询接口（微信禁止对合单单号调单笔查单）。
	if combineOutTradeNo != "" {
		queryPaymentCombine(c, ctx, req.OutTradeNo, combineOutTradeNo, client)
		return
	}
	wxResult, err := client.QueryOrder(ctx, req.OutTradeNo)
	if err != nil {
		log.Printf("[QueryPayment] query wechat order failed: outTradeNo=%s err=%v", req.OutTradeNo, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询支付记录失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"out_trade_no":   req.OutTradeNo,
			"trade_state":    wxResult.TradeState,
			"transaction_id": wxResult.TransactionID,
			"paid":           wxResult.TradeState == "SUCCESS",
		},
	})
}
