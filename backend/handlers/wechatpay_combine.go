package handlers

import (
	"context"
	"fmt"
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"
)

// #3880: 一键合并支付（微信支付 APIv3 合单支付，普通商户 2–10 子单）。
//
// - H5 浏览器走合单 Native（code_url 二维码）；
// - 小程序走合单 JSAPI（prepay_id + Taro.requestPayment）；
// - 复用 POST /api/pay/prepay（additive order_ids），单笔 order_id 路径不变；
// - 每个子单独立落一条 order_payment_records，共享 combine_out_trade_no。

const (
	combineMinOrders = 2
	combineMaxOrders = 10
)

func combineSubOrdersForClient(combineOutTradeNo string, subs []combinePrepaySub) []wechatpay.CombineSubOrder {
	out := make([]wechatpay.CombineSubOrder, 0, len(subs))
	for _, sub := range subs {
		out = append(out, wechatpay.CombineSubOrder{
			Attach:      sub.OrderID,
			OutTradeNo:  sub.OutTradeNo,
			Description: "乐器租赁订单",
			TotalAmount: int64(sub.Amount),
		})
	}
	return out
}

type combinePrepaySub struct {
	OrderID    string
	TenantID   string
	OutTradeNo string
	Amount     models.Cents
}

const combineFallbackTenantID = "00000000-0000-0000-0000-000000000000"

func prepayCombineRent(c *gin.Context, req *PrepayRequest) {
	if req.OrderType != "rent" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "合并支付仅支持租赁订单"})
		return
	}
	if req.OrderID != "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "order_id 与 order_ids 不可同时使用"})
		return
	}
	if req.CouponCode != "" || req.GiftUsed != 0 || req.DepositTier != "" || len(req.GuarantorIDs) > 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "一键合并支付不支持优惠码、乐币、押金档位或担保人，请使用逐单支付"})
		return
	}

	// 去重（保持原始顺序）
	orderIDs := make([]string, 0, len(req.OrderIDs))
	seen := make(map[string]bool, len(req.OrderIDs))
	for _, raw := range req.OrderIDs {
		id := raw
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		orderIDs = append(orderIDs, id)
	}
	if len(orderIDs) < combineMinOrders {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "合并支付至少需要 2 笔订单"})
		return
	}
	if len(orderIDs) > combineMaxOrders {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "单次合并支付最多支持 10 笔订单，请逐单支付"})
		return
	}
	for _, id := range orderIDs {
		if _, err := uuid.Parse(id); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "订单不存在或无权支付"})
			return
		}
	}

	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	cfg := wechatpay.GetConfig()
	if cfg == nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "支付配置未初始化，请稍后重试"})
		return
	}

	// 归属判定：iam_sub → users.id，影子用户回退 user_id = iam_sub。
	ownerID := userID
	var localUser models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err == nil && localUser.ID != "" {
		ownerID = localUser.ID
	}

	var orders []models.Order
	if err := db.Where("id IN ?", orderIDs).Find(&orders).Error; err != nil {
		log.Printf("[prepayCombineRent] load orders failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "加载订单失败，请稍后重试"})
		return
	}
	byID := make(map[string]models.Order, len(orders))
	for _, o := range orders {
		byID[o.ID] = o
	}

	subs := make([]combinePrepaySub, 0, len(orderIDs))
	var total models.Cents
	for _, id := range orderIDs {
		o, ok := byID[id]
		if !ok {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "订单不存在或无权支付"})
			return
		}
		if o.UserID != ownerID && o.UserID != userID {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "订单不存在或无权支付"})
			return
		}
		if o.Status != models.OrderStatusReserved {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "订单状态不支持支付"})
			return
		}
		if err := creditGateError(db, id); err != nil {
			failCreditGate(c, err)
			return
		}
		payable, ok := rentOrderPayableCents(o)
		if !ok {
			payable = o.Deposit + o.ShippingFee
		}
		if payable <= 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "支付金额必须大于 0"})
			return
		}
		subTenantID := o.TenantID
		if subTenantID == "" {
			subTenantID = combineFallbackTenantID
		}
		subs = append(subs, combinePrepaySub{OrderID: o.ID, TenantID: subTenantID, Amount: payable})
		total += payable
	}

	client := wechatpay.GetClient()
	if client == nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "支付客户端未初始化，请稍后重试"})
		return
	}
	combineClient, ok := client.(wechatpay.CombineClient)
	if !ok {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "当前支付渠道不支持合并支付，请逐单支付"})
		return
	}

	isMiniProgram := isMiniProgramClient(c)
	openID := req.OpenID
	if isMiniProgram && openID == "" {
		if oid, rErr := services.NewIAMClient().ResolveUserOpenid(userID); rErr != nil {
			log.Printf("[prepayCombineRent] resolve openid failed: user=%s err=%v", userID, rErr)
		} else if oid != "" {
			openID = oid
		}
	}
	provider := payProviderFor(isMiniProgram, openID)
	if provider == payProviderReject {
		log.Printf("[prepayCombineRent] weapp combine prepay without openid refused: user=%s", userID)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "微信支付身份缺失，请退出后重新登录再试"})
		return
	}

	// 关闭该批订单既有 pending rent 记录（single 用 CloseOrder、combine 用 CloseCombineOrder），
	// 尽力关闭并把记录置 closed，避免重复待付/重复扣款。
	closePendingRentRecordsForCombine(db, client, cfg, orderIDs)

	combineOutTradeNo := fmt.Sprintf("cb%s%d", uuid.New().String()[:8], time.Now().Unix())
	nowUnix := time.Now().Unix()
	for i := range subs {
		subs[i].OutTradeNo = fmt.Sprintf("rent%s%d%02d", uuid.New().String()[:8], nowUnix, i)
	}
	subOrders := combineSubOrdersForClient(combineOutTradeNo, subs)

	method := "combine_native"
	var codeURL, prepayID string
	var jsapiResult *wechatpay.JSAPIResult
	var wxErr error
	switch provider {
	case payProviderNative:
		result, err := combineClient.CreateCombineNativeOrder(ctx, wechatpay.CombineNativeParams{
			CombineOutTradeNo: combineOutTradeNo,
			SubOrders:         subOrders,
			NotifyURL:         cfg.NotifyURL,
		})
		if err != nil {
			wxErr = err
		} else {
			codeURL = result.CodeURL
		}
	case payProviderJSAPI:
		method = "combine_jsapi"
		result, err := combineClient.CreateCombineJSAPIOrder(ctx, wechatpay.CombineJSAPIParams{
			CombineOutTradeNo: combineOutTradeNo,
			OpenID:            openID,
			SubOrders:         subOrders,
			NotifyURL:         cfg.NotifyURL,
		})
		if err != nil {
			wxErr = err
		} else {
			jsapiResult = result
			prepayID = result.PrepayID
		}
	}

	if wxErr != nil {
		failed := make([]models.OrderPaymentRecord, 0, len(subs))
		for _, sub := range subs {
			oid := sub.OrderID
			outNo := sub.OutTradeNo
			combineNo := combineOutTradeNo
			m := method
			reason := wxErr.Error()
			rec := models.OrderPaymentRecord{
				ID:                uuid.New().String(),
				TenantID:          sub.TenantID,
				UserID:            userID,
				OrderID:           &oid,
				OrderType:         "rent",
				OutTradeNo:        &outNo,
				CombineOutTradeNo: &combineNo,
				Amount:            sub.Amount,
				Type:              "payment",
				Status:            "failed",
				Method:            &m,
				FailReason:        &reason,
				CreatedAt:         time.Now(),
				UpdatedAt:         time.Now(),
			}
			failed = append(failed, rec)
		}
		if err := db.Create(&failed).Error; err != nil {
			log.Printf("[prepayCombineRent] failed to save failed records: %v", err)
		}
		log.Printf("[prepayCombineRent] create combine order failed: user=%s combineOutTradeNo=%s provider=%s err=%v",
			userID, combineOutTradeNo, provider, wxErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建合单支付失败，请稍后重试或逐单支付"})
		return
	}

	records := make([]models.OrderPaymentRecord, 0, len(subs))
	subResp := make([]PrepayCombineSubOrder, 0, len(subs))
	for _, sub := range subs {
		oid := sub.OrderID
		outNo := sub.OutTradeNo
		combineNo := combineOutTradeNo
		m := method
		rec := models.OrderPaymentRecord{
			ID:                uuid.New().String(),
			TenantID:          sub.TenantID,
			UserID:            userID,
			OrderID:           &oid,
			OrderType:         "rent",
			OutTradeNo:        &outNo,
			CombineOutTradeNo: &combineNo,
			Amount:            sub.Amount,
			Type:              "payment",
			Status:            "pending",
			Method:            &m,
			CreatedAt:         time.Now(),
			UpdatedAt:         time.Now(),
		}
		if provider == payProviderNative {
			cu := codeURL
			rec.CodeURL = &cu
		} else {
			pi := prepayID
			rec.PrepayID = &pi
		}
		records = append(records, rec)
		subResp = append(subResp, PrepayCombineSubOrder{
			OrderID:    sub.OrderID,
			OutTradeNo: sub.OutTradeNo,
			Amount:     int64(sub.Amount),
		})
	}
	if err := db.Transaction(func(tx *gorm.DB) error {
		return tx.Create(&records).Error
	}); err != nil {
		log.Printf("[prepayCombineRent] failed to save payment records: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "保存支付记录失败，请稍后重试"})
		return
	}
	log.Printf("[prepayCombineRent] combine prepay created: user=%s combineOutTradeNo=%s count=%d total=%d provider=%s",
		userID, combineOutTradeNo, len(records), int64(total), provider)

	data := &PrepayData{
		OutTradeNo: combineOutTradeNo,
		Combine:    true,
		SubOrders:  subResp,
	}
	if provider == payProviderNative {
		data.CodeURL = codeURL
	} else {
		data.PrepayID = jsapiResult.PrepayID
		data.AppID = cfg.AppID
		data.TimeStamp = jsapiResult.TimeStamp
		data.NonceStr = jsapiResult.NonceStr
		data.Package = jsapiResult.Package
		data.SignType = jsapiResult.SignType
		data.PaySign = jsapiResult.Sign
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": PrepayResponse{
			Success: true,
			Data:    data,
		},
	})
}

// closePendingRentRecordsForCombine closes pending rent payment records for the
// given orders (single via CloseOrder, combine group via CloseCombineOrder) and
// marks them closed. Best effort — failures are logged, not fatal.
func closePendingRentRecordsForCombine(db *gorm.DB, client wechatpay.Client, cfg *wechatpay.Config, orderIDs []string) {
	if len(orderIDs) == 0 {
		return
	}
	var recs []models.OrderPaymentRecord
	if err := db.Where("order_id IN ? AND order_type = ? AND status = ?", orderIDs, "rent", "pending").Find(&recs).Error; err != nil {
		log.Printf("[prepayCombineRent] load pending records failed: %v", err)
		return
	}
	if len(recs) == 0 {
		return
	}
	idsToClose := make([]string, 0, len(recs))
	combineNos := make(map[string]bool)
	for _, r := range recs {
		if r.CombineOutTradeNo != nil && *r.CombineOutTradeNo != "" {
			combineNos[*r.CombineOutTradeNo] = true
			continue
		}
		if r.OutTradeNo != nil && *r.OutTradeNo != "" {
			if err := client.CloseOrder(context.Background(), *r.OutTradeNo); err != nil {
				log.Printf("[prepayCombineRent] close old single order failed: %s: %v", *r.OutTradeNo, err)
			}
		}
		idsToClose = append(idsToClose, r.ID)
	}
	for combineNo := range combineNos {
		var group []models.OrderPaymentRecord
		if err := db.Where("combine_out_trade_no = ?", combineNo).Find(&group).Error; err != nil {
			log.Printf("[prepayCombineRent] load old combine group failed: %s: %v", combineNo, err)
			continue
		}
		if cc, ok := client.(wechatpay.CombineClient); ok {
			subOrders := make([]wechatpay.CombineCloseSubOrder, 0, len(group))
			for _, g := range group {
				if g.OutTradeNo != nil && *g.OutTradeNo != "" {
					subOrders = append(subOrders, wechatpay.CombineCloseSubOrder{MchID: cfg.MchID, OutTradeNo: *g.OutTradeNo})
				}
			}
			if len(subOrders) > 0 {
				if err := cc.CloseCombineOrder(context.Background(), wechatpay.CombineCloseParams{
					CombineOutTradeNo: combineNo,
					SubOrders:         subOrders,
				}); err != nil {
					log.Printf("[prepayCombineRent] close old combine order failed: %s: %v", combineNo, err)
				}
			}
		}
		for _, g := range group {
			if g.Status == "pending" {
				idsToClose = append(idsToClose, g.ID)
			}
		}
	}
	if len(idsToClose) > 0 {
		if err := db.Model(&models.OrderPaymentRecord{}).
			Where("id IN ? AND status = ?", idsToClose, "pending").
			Updates(map[string]interface{}{"status": "closed", "updated_at": time.Now()}).Error; err != nil {
			log.Printf("[prepayCombineRent] mark old pending records closed failed: %v", err)
		}
	}
}

// processCombinePaymentCallback handles combined-order payment notifications:
// every sub_order is validated/accounted via the shared single-record core; the
// callback only succeeds once no pending record remains in the group.
func processCombinePaymentCallback(c *gin.Context, result *wechatpay.CallbackResult) bool {
	if !result.Success {
		log.Printf("[processCombinePaymentCallback] payment not successful for combine=%s", result.CombineOutTradeNo)
		return false
	}
	if result.CombineOutTradeNo == "" {
		log.Printf("[processCombinePaymentCallback] missing combine_out_trade_no")
		return false
	}
	if len(result.SubOrders) == 0 {
		log.Printf("[processCombinePaymentCallback] no sub_orders for combine=%s", result.CombineOutTradeNo)
		return false
	}
	db := database.GetDB().WithContext(c.Request.Context())
	for _, sub := range result.SubOrders {
		if sub.OutTradeNo == "" {
			log.Printf("[processCombinePaymentCallback] sub order missing out_trade_no for combine=%s", result.CombineOutTradeNo)
			return false
		}
		if !processPaymentRecordCallback(db, sub.OutTradeNo, sub.TransactionID, sub.Amount, result.OpenID, result, result.CombineOutTradeNo) {
			log.Printf("[processCombinePaymentCallback] sub order failed: combine=%s out_trade_no=%s", result.CombineOutTradeNo, sub.OutTradeNo)
			return false
		}
	}
	var pending int64
	if err := db.Model(&models.OrderPaymentRecord{}).
		Where("combine_out_trade_no = ? AND status = ?", result.CombineOutTradeNo, "pending").
		Count(&pending).Error; err != nil {
		log.Printf("[processCombinePaymentCallback] count pending failed for combine=%s: %v", result.CombineOutTradeNo, err)
		return false
	}
	if pending > 0 {
		log.Printf("[processCombinePaymentCallback] combine=%s still has %d pending sub order(s)", result.CombineOutTradeNo, pending)
		return false
	}
	return true
}

// queryPaymentCombine handles POST /api/pay/query for a combined order number.
// It only calls the combine query API (never QueryOrder on a combine number).
func queryPaymentCombine(c *gin.Context, ctx context.Context, requestedOutTradeNo, combineOutTradeNo string, client wechatpay.Client) {
	cc, ok := client.(wechatpay.CombineClient)
	if !ok {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "当前支付渠道不支持合单查询，请稍后重试"})
		return
	}
	result, err := cc.QueryCombineOrder(ctx, combineOutTradeNo)
	if err != nil {
		log.Printf("[QueryPayment] query combine order failed: combineOutTradeNo=%s err=%v", combineOutTradeNo, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询支付记录失败，请稍后重试"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	var records []models.OrderPaymentRecord
	if err := db.Where("combine_out_trade_no = ?", combineOutTradeNo).Find(&records).Error; err != nil {
		log.Printf("[QueryPayment] load combine records failed: %s err=%v", combineOutTradeNo, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询支付记录失败，请稍后重试"})
		return
	}

	byNo := make(map[string]wechatpay.CombineSubOrderResult, len(result.SubOrders))
	for _, so := range result.SubOrders {
		byNo[so.OutTradeNo] = so
	}
	paid := false
	tradeState := "NOTPAY"
	transactionID := ""
	if len(result.SubOrders) == 0 && result.TradeState == "SUCCESS" {
		paid = true
		tradeState = "SUCCESS"
	} else if len(records) > 0 {
		paid = true
		for _, rec := range records {
			outNo := ""
			if rec.OutTradeNo != nil {
				outNo = *rec.OutTradeNo
			}
			so, found := byNo[outNo]
			if !found || so.TradeState != "SUCCESS" {
				paid = false
				if found && tradeState == "NOTPAY" {
					tradeState = so.TradeState
				}
				break
			}
		}
		if paid {
			tradeState = "SUCCESS"
		}
	}
	for _, so := range result.SubOrders {
		if so.TransactionID != "" {
			transactionID = so.TransactionID
			break
		}
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"out_trade_no":   requestedOutTradeNo,
			"trade_state":    tradeState,
			"transaction_id": transactionID,
			"paid":           paid,
		},
	})
}

// processPendingCombineRecord is the scheduler path for a pending record that
// belongs to a combined order: only the combine query/close APIs are used.
func processPendingCombineRecord(db *gorm.DB, rec *models.OrderPaymentRecord, client wechatpay.Client) {
	if rec.CombineOutTradeNo == nil || *rec.CombineOutTradeNo == "" {
		log.Printf("[PaymentScheduler] skip combine record %s: missing combine_out_trade_no", rec.ID)
		return
	}
	combineNo := *rec.CombineOutTradeNo
	cc, ok := client.(wechatpay.CombineClient)
	if !ok {
		log.Printf("[PaymentScheduler] client does not support combine query, skip %s", combineNo)
		return
	}
	result, err := cc.QueryCombineOrder(context.Background(), combineNo)
	if err != nil {
		log.Printf("[PaymentScheduler] query combine failed for %s: %v", combineNo, err)
		return
	}
	var matching *wechatpay.CombineSubOrderResult
	for i := range result.SubOrders {
		if rec.OutTradeNo != nil && result.SubOrders[i].OutTradeNo == *rec.OutTradeNo {
			matching = &result.SubOrders[i]
			break
		}
	}
	if matching != nil && matching.TradeState == "SUCCESS" {
		if rec.OutTradeNo != nil {
			if !processPaymentRecordCallback(db, *rec.OutTradeNo, matching.TransactionID, matching.Amount, "", result, combineNo) {
				log.Printf("[PaymentScheduler] combine paid record processing failed for %s", *rec.OutTradeNo)
				return
			}
			log.Printf("[PaymentScheduler] combine recovered + applied: combine_out_trade_no=%s out_trade_no=%s tx_id=%s",
				combineNo, *rec.OutTradeNo, matching.TransactionID)
		}
		return
	}

	// 未支付：仅对超时（>30 分钟）的合单调用合单关单，关闭同组 pending 记录并取消 reserved 订单。
	if !rec.CreatedAt.IsZero() && time.Since(rec.CreatedAt) <= 30*time.Minute {
		return
	}
	cfg := wechatpay.GetConfig()
	mchID := ""
	if cfg != nil {
		mchID = cfg.MchID
	}
	var group []models.OrderPaymentRecord
	if err := db.Where("combine_out_trade_no = ?", combineNo).Find(&group).Error; err != nil {
		log.Printf("[PaymentScheduler] load combine group failed for %s: %v", combineNo, err)
		group = []models.OrderPaymentRecord{*rec}
	}
	subOrders := make([]wechatpay.CombineCloseSubOrder, 0, len(group))
	for _, g := range group {
		if g.OutTradeNo != nil && *g.OutTradeNo != "" {
			subOrders = append(subOrders, wechatpay.CombineCloseSubOrder{MchID: mchID, OutTradeNo: *g.OutTradeNo})
		}
	}
	if len(subOrders) > 0 {
		if err := cc.CloseCombineOrder(context.Background(), wechatpay.CombineCloseParams{
			CombineOutTradeNo: combineNo,
			SubOrders:         subOrders,
		}); err != nil {
			log.Printf("[PaymentScheduler] close combine order failed for %s: %v", combineNo, err)
		}
	}
	now := time.Now()
	for _, g := range group {
		if g.Status != "pending" {
			continue
		}
		if err := db.Model(&models.OrderPaymentRecord{}).Where("id = ?", g.ID).
			Updates(map[string]interface{}{"status": "closed", "updated_at": now}).Error; err != nil {
			log.Printf("[PaymentScheduler] failed to close timed-out combine record %s: %v", g.ID, err)
		}
		if g.OrderType == "rent" && g.OrderID != nil {
			if err := db.Model(&models.Order{}).Where("id = ?", *g.OrderID).
				Where("status = ?", models.OrderStatusReserved).
				Update("status", models.OrderStatusCancelled).Error; err != nil {
				log.Printf("[PaymentScheduler] cancel timed-out combine order %s failed: %v", *g.OrderID, err)
			}
		}
	}
	log.Printf("[PaymentScheduler] closed timed-out combine payment: %s", combineNo)
}
