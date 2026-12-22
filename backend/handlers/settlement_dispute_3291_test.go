package handlers

// #3291：生产结算路径的定损争议隔离（P6/§8）——handler 级验收用例。
//
// 夹具形状见 docs/evidence/3291/plan.md §1.8（T24 生产化）：
//
//	order: damage_appealing，同日归还（actualDays=1），deposit=50000 分，
//	       cash_paid=60000 分，shipping=0，coupon=0
//	paid : 1 条 order_type=rent,type=payment,status=paid,amount=60000
//	damage_report: damage_amount=30000，overdue_fee=10000，status=appealed
//	appeal: category=damage, object_type=damage_report, status=pending
//
// 每个用例把可判定的 `TOKEN=VALUE` 打到 stdout 行首，供 scripts/verify-3291.sh
// 采集（沿用 transit_site_name_2674_test.go 风格）。

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

type disputeFixture3291 struct {
	TenantID string
	OrgID    string
	UserID   string
	InstID   string
	OrderID  string
	Order    models.Order
	ReportID string
	AppealID string
}

// seedDispute3291 构造 §1.8 夹具；withAppeal=false 时删掉申诉行（R5 负例）。
func seedDispute3291(t *testing.T, db *gorm.DB, orderStatus string, withAppeal bool) disputeFixture3291 {
	t.Helper()

	tenantID := uuid.New().String()
	orgID := tenantID
	userID := uuid.New().String()
	instID := uuid.New().String()

	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedInstrumentFK(t, db, instID, tenantID, orgID)

	delivered := time.Date(2026, 12, 1, 10, 0, 0, 0, time.UTC)
	returned := time.Date(2026, 12, 1, 16, 0, 0, 0, time.UTC)
	startDate := "2026-12-01"
	endDate := "2026-12-01"
	order := models.Order{
		ID:           uuid.New().String(),
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instID,
		Status:       orderStatus,
		StartDate:    &startDate,
		EndDate:      &endDate,
		LeaseTerm:    1,
		DeliveredAt:  &delivered,
		ReturnedAt:   &returned,
		Deposit:      models.Cents(50000),
		CashPaid:     models.Cents(60000),
		ShippingFee:  0,
		PricingBreakdown: strRef3291(`{"base_daily_rent":10000,"rent_days":1,"deposit":50000,` +
			`"total_amount":60000,` +
			`"pricing_tiers":[{"days_max":30,"daily_rate":10000,"discount_percent":0}],` +
			`"tier_segments":[{"tier":1,"days":1,"rate":10000,"discount":1,"subtotal":10000}]}`),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	orderID := order.ID
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		TenantID:  tenantID,
		UserID:    userID,
		OrderID:   &orderID,
		OrderType: "rent",
		Type:      "payment",
		Status:    "paid",
		Amount:    models.Cents(60000),
		CreatedAt: delivered,
	}).Error)

	damageAmount := models.Cents(30000)
	report := models.DamageReport{
		ID:                uuid.New().String(),
		TenantID:          tenantID,
		OrgID:             orgID,
		LeaseID:           order.ID,
		InstrumentID:      instID,
		UserID:            userID,
		DamageAmount:      &damageAmount,
		DamageDescription: "琴面划痕",
		OverdueFee:        models.Cents(10000),
		Status:            "appealed",
	}
	require.NoError(t, db.Create(&report).Error)

	fx := disputeFixture3291{
		TenantID: tenantID, OrgID: orgID, UserID: userID, InstID: instID,
		OrderID: order.ID, Order: order, ReportID: report.ID,
	}

	if withAppeal {
		appeal := models.Appeal{
			ID:             uuid.New().String(),
			TenantID:       tenantID,
			OrgID:          orgID,
			SiteID:         uuid.Nil.String(),
			Category:       "damage",
			ObjectType:     "damage_report",
			ObjectID:       report.ID,
			AppellantID:    userID,
			DamageReportID: &report.ID,
			UserID:         &userID,
			Status:         "pending",
			SubmittedAt:    time.Now(),
		}
		require.NoError(t, db.Create(&appeal).Error)
		fx.AppealID = appeal.ID
	}
	return fx
}

func strRef3291(s string) *string { return &s }

func centsOf3291(v interface{}) int64 {
	switch n := v.(type) {
	case int64:
		return n
	case int:
		return int64(n)
	case float64:
		return int64(n)
	default:
		return -1
	}
}

// R2：申诉中只扣未争议部分（生产 computeSettlement 路径）。
func TestComputeSettlement_DisputeIsolation_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	fx := seedDispute3291(t, db, models.OrderStatusDamageAppealing, true)

	result, err := computeSettlement(fx.Order, db)
	if err != nil {
		t.Fatalf("computeSettlement: %v", err)
	}
	b := result.Breakdown

	damageFee := centsOf3291(b["damage_fee_cents"])
	disputed := centsOf3291(b["disputed_amount_cents"])
	undisputed := centsOf3291(b["undisputed_deductions_cents"])
	damageDeducted := centsOf3291(b["damage_deducted"])
	remaining := centsOf3291(b["remaining_deposit"])
	netCash := centsOf3291(b["net_cash"])
	holdFlag := 0
	if v, ok := b["settlement_hold"].(bool); ok && v {
		holdFlag = 1
	}
	statusPending := 0
	if s, _ := b["dispute_status"].(string); s == services.DisputeStatusPending {
		statusPending = 1
	}
	refPresent := 0
	if s, _ := b["dispute_reference_id"].(string); s != "" {
		refPresent = 1
	}

	fmt.Printf("PROD_DAMAGE_FEE=%d\n", damageFee)
	fmt.Printf("PROD_DISPUTED=%d\n", disputed)
	fmt.Printf("PROD_UNDISPUTED=%d\n", undisputed)
	fmt.Printf("PROD_DAMAGE_DEDUCTED=%d\n", damageDeducted)
	fmt.Printf("PROD_REMAINING_DEPOSIT=%d\n", remaining)
	fmt.Printf("PROD_NET_CASH=%d\n", netCash)
	fmt.Printf("PROD_HOLD_FLAG=%d\n", holdFlag)
	fmt.Printf("PROD_STATUS_PENDING=%d\n", statusPending)
	fmt.Printf("PROD_REF_PRESENT=%d\n", refPresent)

	require.EqualValues(t, 30000, damageFee, "damage_fee_cents = 定损全额")
	require.EqualValues(t, 30000, disputed, "disputed_amount_cents = 申诉金额")
	require.EqualValues(t, 10000, undisputed, "undisputed = 40000 - 30000")
	require.EqualValues(t, 0, damageDeducted, "damage_deducted = 定损实际扣款（30000 - 30000）")
	require.EqualValues(t, 40000, remaining, "remaining_deposit = 50000 - 10000")
	require.EqualValues(t, 40000, netCash)
	require.Equal(t, 1, holdFlag)
	require.Equal(t, 1, statusPending)
	require.Equal(t, 1, refPresent)
	require.EqualValues(t, 0, result.DamageDeducted)
	require.True(t, result.SettlementHold)
}

// R5：无申诉的 pending_damage_response 不放松扣款（#1852 B2 口径不变）。
func TestComputeSettlement_NoAppealFullDeduction_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	fx := seedDispute3291(t, db, models.OrderStatusPendingDamageResponse, false)

	result, err := computeSettlement(fx.Order, db)
	if err != nil {
		t.Fatalf("computeSettlement: %v", err)
	}
	b := result.Breakdown

	disputed := centsOf3291(b["disputed_amount_cents"])
	damageDeducted := centsOf3291(b["damage_deducted"])
	netCash := centsOf3291(b["net_cash"])

	fmt.Printf("NODISP_DISPUTED=%d\n", disputed)
	fmt.Printf("NODISP_DAMAGE_DEDUCTED=%d\n", damageDeducted)
	fmt.Printf("NODISP_NET_CASH=%d\n", netCash)

	require.EqualValues(t, 0, disputed, "无申诉 → 争议额 0")
	require.EqualValues(t, 30000, damageDeducted, "无申诉仍按全额扣款")
	require.EqualValues(t, 10000, netCash, "50000 - 10000(逾期) - 30000(定损)")
}

// R6：客户定损面板两态对照（appealing 有申诉 / pending 无申诉）。
func TestDamagePanel_DisputeIsolation_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	// 状态 A：申诉中（有 pending 申诉）。
	fxA := seedDispute3291(t, db, models.OrderStatusDamageAppealing, true)
	var reportA models.DamageReport
	require.NoError(t, db.Where("id = ?", fxA.ReportID).First(&reportA).Error)
	panelA, err := buildDamagePanelData(db, &fxA.Order, &reportA, nil, nil)
	if err != nil {
		t.Fatalf("buildDamagePanelData: %v", err)
	}

	// 状态 B：待回应（无申诉）。
	fxB := seedDispute3291(t, db, models.OrderStatusPendingDamageResponse, false)
	var reportB models.DamageReport
	require.NoError(t, db.Where("id = ?", fxB.ReportID).First(&reportB).Error)
	panelB, err := buildDamagePanelData(db, &fxB.Order, &reportB, nil, nil)
	if err != nil {
		t.Fatalf("buildDamagePanelData: %v", err)
	}

	refundA := centsOf3291(panelA["refund"])
	disputedA := centsOf3291(panelA["disputed_amount"])
	refundB := centsOf3291(panelB["refund"])
	disputedB := centsOf3291(panelB["disputed_amount"])
	holdA, _ := panelA["settlement_hold"].(bool)
	holdB, _ := panelB["settlement_hold"].(bool)

	fmt.Printf("PANEL_REFUND=%d\n", refundA)
	fmt.Printf("PANEL_DISPUTED=%d\n", disputedA)
	fmt.Printf("PANEL_PENDING_REFUND=%d\n", refundB)
	fmt.Printf("PANEL_PENDING_DISPUTED=%d\n", disputedB)
	fmt.Printf("PANEL_STATE_DIFF=%d\n", refundA-refundB)

	// 面板口径（#3709，supersede #3291 D-9 / #3602 D2 的“面板不扣逾期”旧口径）：
	// 面板与结算同源，refund 取统一账户 net_cash 执行口径（含逾期/物流/未争议损坏）。
	// 申诉期 net_cash = 60000 − (10000 租金 + 10000 逾期 + 0 未争议定损) = 40000；
	// 待回应期 net_cash = 60000 − (10000 + 10000 + 30000) = 10000。差额恰为争议金额 30000。
	require.EqualValues(t, 40000, refundA, "申诉期退款预览（统一账户 net_cash 含逾期）")
	require.EqualValues(t, 30000, disputedA)
	require.EqualValues(t, 10000, refundB, "待回应期退款预览（全额定损 + 逾期）")
	require.EqualValues(t, 0, disputedB)
	require.EqualValues(t, 30000, refundA-refundB, "两态差额 = 争议金额")

	// #3291 R2 审计 Bug 1（B4 同类函数残留）：面板 settlement_hold 必须由争议
	// 状态推导，与争议金额是否为 0 无关——否则同一响应体里 dispute_status=pending
	// 却 settlement_hold=false，而执行侧 holdForDispute 返回 409。
	require.True(t, holdA, "申诉期 settlement_hold 必须为 true（由争议状态推导）")
	require.False(t, holdB, "待回应期（无申诉）settlement_hold 必须为 false")

	// 争议金额为 0 的边界：damage_amount=NULL 但申诉未裁决 → 仍须挂起。
	require.NoError(t, db.Exec(`UPDATE damage_reports SET damage_amount = NULL WHERE id = ?`, fxA.ReportID).Error)
	var reportANull models.DamageReport
	require.NoError(t, db.Where("id = ?", fxA.ReportID).First(&reportANull).Error)
	panelANull, err := buildDamagePanelData(db, &fxA.Order, &reportANull, nil, nil)
	if err != nil {
		t.Fatalf("buildDamagePanelData: %v", err)
	}
	require.EqualValues(t, 0, centsOf3291(panelANull["disputed_amount"]), "NULL 定损 → 争议金额 0")
	holdANull, _ := panelANull["settlement_hold"].(bool)
	require.True(t, holdANull, "争议金额 0 但申诉未裁决 → settlement_hold 仍为 true")
	require.Equal(t, services.DisputeStatusPending, panelANull["dispute_status"],
		"申诉未裁决 → 对外争议状态 pending（与 computeSettlement 同口径）")

	// 断言可观测性（R2 审计要求「R6 产物可 grep 到该断言」，不新增合同 token）：
	// 用 ASSERT 行把三条断言的观测值落进 R6 artifact。布尔值不是 `NAME=<int>`，
	// 不参与合同 token 对账。
	fmt.Printf("ASSERT settlement_hold appealing=%v pending=%v null_damage=%v\n", holdA, holdB, holdANull)
}

// R3：争议未裁决时执行侧拒绝资金动作（executeRefund / ConfirmSettlement）。
func TestExecuteRefund_DisputePendingBlocked_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	fx := seedDispute3291(t, db, models.OrderStatusDamageAppealing, true)

	blocked := 0
	if _, err := executeRefund(db, fx.Order); err != nil {
		if errors.Is(err, ErrSettlementDisputePending) {
			blocked = 1
		}
	}

	var settlementRows, refundRows int64
	require.NoError(t, db.Model(&models.Settlement{}).Where("order_id = ?", fx.OrderID).Count(&settlementRows).Error)
	require.NoError(t, db.Model(&models.OrderRefundRecord{}).Where("order_id = ?", fx.OrderID).Count(&refundRows).Error)

	// ConfirmSettlement：同一夹具（damage_appealing + pending 申诉）→ 409/40900。
	router := gin.New()
	gin.SetMode(gin.TestMode)
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, fx.TenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, fx.OrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, fx.UserID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/user/settlements/:id", (&UserSettlementHandler{}).ConfirmSettlement)

	req := httptest.NewRequest("POST", "/api/user/settlements/"+fx.OrderID, bytes.NewBufferString(`{}`))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)

	// 控制组：同一状态但**删掉申诉行** → guard 不得遮蔽状态白名单（仍 400/40002）。
	fxC := seedDispute3291(t, db, models.OrderStatusDamageAppealing, false)
	reqC := httptest.NewRequest("POST", "/api/user/settlements/"+fxC.OrderID, bytes.NewBufferString(`{}`))
	reqC.Header.Set("Content-Type", "application/json")
	// 控制组换了 user_id，需要重建中间件上下文（EnsureLocalUser 按 user 查订单）。
	routerC := gin.New()
	routerC.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, fxC.TenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, fxC.OrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, fxC.UserID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	routerC.POST("/api/user/settlements/:id", (&UserSettlementHandler{}).ConfirmSettlement)
	wC := httptest.NewRecorder()
	routerC.ServeHTTP(wC, reqC)

	var respC struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	_ = json.Unmarshal(wC.Body.Bytes(), &respC)

	fmt.Printf("GUARD_REFUND_BLOCKED=%d\n", blocked)
	fmt.Printf("GUARD_SETTLEMENT_ROWS=%d\n", settlementRows)
	fmt.Printf("GUARD_REFUND_RECORDS=%d\n", refundRows)
	fmt.Printf("GUARD_CONFIRM_HTTP=%d\n", w.Code)
	fmt.Printf("GUARD_CONFIRM_CODE=%d\n", resp.Code)
	fmt.Printf("GUARD_WHITELIST_HTTP=%d\n", wC.Code)
	fmt.Printf("GUARD_WHITELIST_CODE=%d\n", respC.Code)

	require.Equal(t, 1, blocked, "executeRefund 必须返回 ErrSettlementDisputePending")
	require.EqualValues(t, 0, settlementRows, "争议期不得落 settlement 行")
	require.EqualValues(t, 0, refundRows, "争议期不得写退款流水")
	require.Equal(t, http.StatusConflict, w.Code, "ConfirmSettlement 必须 409")
	require.Equal(t, 40900, resp.Code)
	require.Equal(t, http.StatusBadRequest, wC.Code, "无申诉时白名单未被 guard 遮蔽（仍 400）")
	require.Equal(t, 40002, respC.Code)
}

// R4：申诉结案后一次性结算（补结算语义）。
func TestAppealResolved_SupplementarySettlement_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	fx := seedDispute3291(t, db, models.OrderStatusDamageAppealing, true)

	// 真实 ResolveAppeal(no_damage)：appeal→resolved、damage_report→cancelled、order→deposit_refunding。
	router := gin.New()
	gin.SetMode(gin.TestMode)
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, fx.TenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, fx.OrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/merchant/appeals/:id/resolve", NewAppealHandler().ResolveAppeal)

	body, _ := json.Marshal(map[string]interface{}{"decision": "no_damage", "comment": "无损坏"})
	req := httptest.NewRequest("PUT", "/api/merchant/appeals/"+fx.AppealID+"/resolve", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "resolve appeal: %s", w.Body.String())

	var resolved models.Order
	require.NoError(t, db.Where("id = ?", fx.OrderID).First(&resolved).Error)
	statusRefunding := 0
	if resolved.Status == models.OrderStatusDepositRefunding {
		statusRefunding = 1
	}

	refunded, err := executeRefund(db, resolved)
	require.NoError(t, err, "结案后应可结算")
	require.NotNil(t, refunded)

	dispute, derr := loadOrderDispute(db, fx.OrderID)
	require.NoError(t, derr)
	disputedAfter := dispute.DisputedCents

	var settlementRows int64
	require.NoError(t, db.Model(&models.Settlement{}).Where("order_id = ?", fx.OrderID).Count(&settlementRows).Error)

	fmt.Printf("SUPP_ORDER_STATUS_REFUNDING=%d\n", statusRefunding)
	fmt.Printf("SUPP_DISPUTED_AFTER=%d\n", disputedAfter)
	fmt.Printf("SUPP_SETTLEMENT_ROWS=%d\n", settlementRows)
	fmt.Printf("SUPP_NET_CASH=%d\n", int64(refunded.NetCash*100))
	fmt.Printf("SUPP_CASH_REFUNDABLE_CENTS=%d\n", int64(refunded.CashRefundable*100))

	require.Equal(t, 1, statusRefunding, "结案后订单进入 deposit_refunding")
	require.EqualValues(t, 0, disputedAfter, "结案后无待裁决争议")
	require.EqualValues(t, 1, settlementRows, "恰好 1 行 settlement")
	require.InDelta(t, 40000, int64(refunded.NetCash*100), 1)
}

// seedDispute3291AppealStatus 在 §1.8 夹具基础上改写申诉状态。
// 用于覆盖「未裁决状态不止 pending/appealing」的回归面（B1）。
func seedDispute3291AppealStatus(t *testing.T, db *gorm.DB, orderStatus, appealStatus string) disputeFixture3291 {
	t.Helper()
	fx := seedDispute3291(t, db, orderStatus, true)
	require.NoError(t, db.Model(&models.Appeal{}).Where("id = ?", fx.AppealID).
		Update("status", appealStatus).Error)
	return fx
}

// B1（R1 审计）：reviewing / forwarded / open 等未裁决状态必须与 pending 同口径挂起。
//
// 旧实现白名单 IN ('pending','appealing') 会把这些状态当成「无争议」，导致申诉期
// 全额预扣静默复发（disputed=0 / damage_deducted=30000 / hold=false）。
func TestComputeSettlement_UnadjudicatedStatuses_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	for _, status := range []string{"reviewing", "forwarded", "open", "appealing"} {
		status := status
		t.Run(status, func(t *testing.T) {
			fx := seedDispute3291AppealStatus(t, db, models.OrderStatusDamageAppealing, status)
			result, err := computeSettlement(fx.Order, db)
			if err != nil {
				t.Fatalf("computeSettlement: %v", err)
			}
			b := result.Breakdown

			require.EqualValues(t, 30000, centsOf3291(b["disputed_amount_cents"]),
				"%s 申诉仍须隔离 30000（B1 fail-open 回归）", status)
			require.EqualValues(t, 0, centsOf3291(b["damage_deducted"]),
				"%s 申诉期不得全额预扣", status)
			require.Equal(t, services.DisputeStatusPending, b["dispute_status"],
				"对外争议状态统一为 pending（api.md §8.13）")
			hold, _ := b["settlement_hold"].(bool)
			require.True(t, hold, "%s 申诉必须挂起结算", status)
			require.True(t, result.SettlementHold)

			// 执行侧与预览同口径：holdForDispute / executeRefund 都必须拒绝。
			require.ErrorIs(t, holdForDispute(db, fx.OrderID), ErrSettlementDisputePending,
				"%s 申诉执行侧必须拒绝", status)
			_, err = executeRefund(db, fx.Order)
			require.ErrorIs(t, err, ErrSettlementDisputePending,
				"%s 申诉不得执行退款", status)
		})
	}

	// B2（R2 审计 Low）：fail-closed 谓词的两个缝隙。
	//   * appeals.status 可空（migration 未加 NOT NULL）：status IS NULL 时
	//     `NOT IN ('resolved','closed')` 结果为 NULL（非 TRUE）→ 旧查询漏掉该行；
	//   * 空串 status 会被 `NOT IN` 命中，但旧 disputeStatusOf("") 归一化为
	//     「无争议」→ 命中行被当成可结算。
	// 修法：SQL 显式 `status IS NULL OR status NOT IN ?`，且「行存在即未裁决」。
	for _, tc := range []struct{ name, sql string }{
		{"null_status", `UPDATE appeals SET status = NULL WHERE id = ?`},
		{"empty_status", `UPDATE appeals SET status = '' WHERE id = ?`},
	} {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			fx := seedDispute3291(t, db, models.OrderStatusDamageAppealing, true)
			require.NoError(t, db.Exec(tc.sql, fx.AppealID).Error)

			result, err := computeSettlement(fx.Order, db)
			if err != nil {
				t.Fatalf("computeSettlement: %v", err)
			}
			b := result.Breakdown

			require.EqualValues(t, 30000, centsOf3291(b["disputed_amount_cents"]),
				"%s 申诉仍须隔离 30000（fail-closed 边界）", tc.name)
			require.EqualValues(t, 0, centsOf3291(b["damage_deducted"]),
				"%s 申诉期不得全额预扣", tc.name)
			require.Equal(t, services.DisputeStatusPending, b["dispute_status"],
				"%s 行存在即未裁决 → 对外状态 pending", tc.name)
			hold, _ := b["settlement_hold"].(bool)
			require.True(t, hold, "%s 申诉必须挂起结算", tc.name)
			require.True(t, result.SettlementHold)

			require.ErrorIs(t, holdForDispute(db, fx.OrderID), ErrSettlementDisputePending,
				"%s 申诉执行侧必须拒绝", tc.name)
		})
	}
}

// B4（R1 审计）：damage_amount 为 NULL 时争议金额为 0，但申诉未裁决仍须挂起。
//
// 旧实现 settlementHold := disputedYuan > 0 会在此边界给出 hold=false，而执行侧
// holdForDispute 仍返回 409 —— 预览与执行口径冲突。
func TestComputeSettlement_NullDamageAmountHold_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	fx := seedDispute3291(t, db, models.OrderStatusDamageAppealing, true)
	require.NoError(t, db.Exec(`UPDATE damage_reports SET damage_amount = NULL WHERE id = ?`, fx.ReportID).Error)

	result, err := computeSettlement(fx.Order, db)
	if err != nil {
		t.Fatalf("computeSettlement: %v", err)
	}
	b := result.Breakdown

	require.EqualValues(t, 0, centsOf3291(b["disputed_amount_cents"]), "NULL 定损 → 争议金额 0")
	require.Equal(t, services.DisputeStatusPending, b["dispute_status"], "申诉状态仍为待裁决")
	hold, _ := b["settlement_hold"].(bool)
	require.True(t, hold, "争议未裁决 → settlement_hold 必须为 true（B4）")
	require.True(t, result.SettlementHold)
	require.Equal(t, "dispute_pending", b["settlement_hold_reason"])

	// 预览与执行同口径：执行侧同样拒绝。
	require.ErrorIs(t, holdForDispute(db, fx.OrderID), ErrSettlementDisputePending)
}

// B1 负例控制：终态申诉（resolved/closed）不得再触发挂起。
//
// 把「未裁决集合」写成 NOT IN (resolved, closed) 后，必须确认终态不会被误判。
func TestComputeSettlement_ResolvedAppealNoHold_3291(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	for _, status := range []string{"resolved", "closed"} {
		status := status
		t.Run(status, func(t *testing.T) {
			fx := seedDispute3291AppealStatus(t, db, models.OrderStatusDamageAppealing, status)
			result, err := computeSettlement(fx.Order, db)
			if err != nil {
				t.Fatalf("computeSettlement: %v", err)
			}
			b := result.Breakdown

			require.EqualValues(t, 0, centsOf3291(b["disputed_amount_cents"]), "%s 终态无争议", status)
			hold, _ := b["settlement_hold"].(bool)
			require.False(t, hold, "%s 终态不得挂起", status)
			require.False(t, result.SettlementHold)
			require.NoError(t, holdForDispute(db, fx.OrderID), "%s 终态执行侧放行", status)
		})
	}
}
