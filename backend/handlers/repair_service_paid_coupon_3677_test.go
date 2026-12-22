package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #3677：维修服务单列表/详情支付汇总统一计入优惠码抵扣。
// fixture 覆盖：全额 waived、部分优惠、补缴已支付（含 closed 旧 pending）、
// 待补缴（pending shortfall）、未支付；列表与详情同源同值。

func emit3677(t *testing.T, name string, v int64) {
	t.Helper()
	t.Logf("%s=%d", name, v)
}

func setup3677Service(t *testing.T, f svcFixture, code string, quoteCents int64, status string) models.RepairRequest {
	t.Helper()
	q := models.Cents(quoteCents)
	rr := models.RepairRequest{
		ID:               uuid.NewString(),
		TenantID:         f.tenantID,
		UserID:           f.customerSub,
		Type:             "service",
		Status:           status,
		TechnicianID:     &f.techID,
		RepairCode:       &code,
		QuoteRepairCents: &q,
		UserInstrumentID: uuid.NewString(),
		Description:      "3677 " + code,
		Photos:           "[]",
		ReceivePhotos:    "[]",
	}
	require.NoError(t, f.db.Omit("site_id").Create(&rr).Error)
	return rr
}

func insert3677Payment(t *testing.T, f svcFixture, orderID, status, method string, amount, coupon int64) {
	t.Helper()
	methodVal := method
	tradeNo := "p377" + uuid.NewString()[:20]
	rec := models.OrderPaymentRecord{
		ID:             uuid.NewString(),
		TenantID:       f.tenantID,
		OrgID:          &f.orgID,
		UserID:         f.customerSub,
		OrderID:        &orderID,
		OrderType:      "repair",
		Type:           "payment",
		Status:         status,
		Method:         &methodVal,
		Amount:         models.Cents(amount),
		CouponDiscount: models.Cents(coupon),
		OutTradeNo:     &tradeNo,
	}
	require.NoError(t, f.db.Create(&rec).Error)
}

func TestRepairPaidCoupon3677ListAndDetail(t *testing.T) {
	f := setupRepairServiceFixture(t)
	merchant := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: uuid.NewString(), Role: "STAFF"}
	customer := testutil.MakeCustomer("", f.customerSub)

	f.router.GET("/api/admin/repair-services", ListMerchantRepairServices)
	f.router.GET("/api/user/repair-services/:id", NewRepairServiceHandler().Get)

	// S377A：全额优惠（waived），amount=0 / coupon=155000 / status=paid。
	waived := setup3677Service(t, f, "S377A", 155000, models.RepairReqStatusClosed)
	insert3677Payment(t, f, waived.ID, "paid", "waived", 0, 155000)

	// S377B：部分优惠，现金 19200 + 抵扣 800 = 20000。
	partial := setup3677Service(t, f, "S377B", 20000, models.RepairReqStatusClosed)
	insert3677Payment(t, f, partial.ID, "paid", "jsapi", 19200, 800)

	// S377C： waived 2 分 + 补缴 closed 旧 pending 4999 + 补缴新 paid 4999。
	supplement := setup3677Service(t, f, "S377C", 2, models.RepairReqStatusClosed)
	insert3677Payment(t, f, supplement.ID, "paid", "waived", 0, 2)
	insert3677Payment(t, f, supplement.ID, "closed", "shortfall", 4999, 0)
	insert3677Payment(t, f, supplement.ID, "paid", "jsapi", 4999, 0)

	// S377D：已付 waived 全额 + 待补缴 pending shortfall 30000。
	pendingShortfall := setup3677Service(t, f, "S377D", 155000, models.RepairReqStatusClosed)
	insert3677Payment(t, f, pendingShortfall.ID, "paid", "waived", 0, 155000)
	insert3677Payment(t, f, pendingShortfall.ID, "pending", "shortfall", 30000, 0)

	// S377E：未支付（pending payment 20000）。
	unpaid := setup3677Service(t, f, "S377E", 20000, "pending_payment")
	insert3677Payment(t, f, unpaid.ID, "pending", "jsapi", 20000, 0)

	// 列表
	listReq := httptest.NewRequest(http.MethodGet, "/api/admin/repair-services?scope=all&page=1&page_size=50", nil)
	listW := httptest.NewRecorder()
	f.router.ServeHTTP(listW, listReq.WithContext(merchant.InjectContext(listReq.Context())))
	require.Equal(t, http.StatusOK, listW.Code, listW.Body.String())
	var listResp struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(listW.Body.Bytes(), &listResp))
	require.Equal(t, 20000, listResp.Code)
	rowsByCode := map[string]map[string]interface{}{}
	for _, row := range listResp.Data.List {
		code, _ := row["repair_code"].(string)
		rowsByCode[code] = row
	}
	num := func(row map[string]interface{}, key string) int64 {
		v, _ := row[key].(float64)
		return int64(v)
	}
	rowOf := func(code string) map[string]interface{} {
		row, ok := rowsByCode[code]
		require.True(t, ok, "missing list row %s", code)
		return row
	}

	// 详情
	type detailPayments struct {
		MadeCents             int64 `json:"made_cents"`
		CashPaidCents         int64 `json:"cash_paid_cents"`
		CouponDiscountCents   int64 `json:"coupon_discount_cents"`
		PendingShortfallCents int64 `json:"pending_shortfall_cents"`
		RefundCents           int64 `json:"refund_cents"`
	}
	detailOf := func(rr models.RepairRequest) detailPayments {
		req := httptest.NewRequest(http.MethodGet, "/api/user/repair-services/"+rr.ID, nil)
		w := httptest.NewRecorder()
		f.router.ServeHTTP(w, req.WithContext(customer.InjectContext(req.Context())))
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Code int `json:"code"`
			Data struct {
				Payments detailPayments `json:"payments"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp.Data.Payments
	}

	// 全额 waived
	rA := rowOf("S377A")
	dA := detailOf(waived)
	assert.Equal(t, int64(155000), num(rA, "paid_cents"))
	assert.Equal(t, int64(0), num(rA, "cash_paid_cents"))
	assert.Equal(t, int64(155000), num(rA, "coupon_discount_cents"))
	assert.Equal(t, int64(0), num(rA, "shortfall_cents"))
	assert.Equal(t, int64(155000), dA.MadeCents)
	assert.Equal(t, int64(0), dA.CashPaidCents)
	assert.Equal(t, int64(155000), dA.CouponDiscountCents)
	assert.Equal(t, int64(0), dA.PendingShortfallCents)
	emit3677(t, "WAIVED_FULL_PAID", num(rA, "paid_cents"))
	emit3677(t, "WAIVED_FULL_CASH", num(rA, "cash_paid_cents"))
	emit3677(t, "WAIVED_FULL_COUPON", num(rA, "coupon_discount_cents"))
	emit3677(t, "WAIVED_FULL_DETAIL_MADE", dA.MadeCents)

	// 部分优惠
	rB := rowOf("S377B")
	dB := detailOf(partial)
	assert.Equal(t, int64(20000), num(rB, "paid_cents"))
	assert.Equal(t, int64(19200), num(rB, "cash_paid_cents"))
	assert.Equal(t, int64(800), num(rB, "coupon_discount_cents"))
	assert.Equal(t, int64(20000), dB.MadeCents)
	assert.Equal(t, int64(19200), dB.CashPaidCents)
	assert.Equal(t, int64(800), dB.CouponDiscountCents)
	emit3677(t, "PARTIAL_PAID", num(rB, "paid_cents"))
	emit3677(t, "PARTIAL_CASH", num(rB, "cash_paid_cents"))
	emit3677(t, "PARTIAL_COUPON", num(rB, "coupon_discount_cents"))
	emit3677(t, "PARTIAL_DETAIL_MADE", dB.MadeCents)

	// 补缴已支付（closed 旧 pending 不计入）
	rC := rowOf("S377C")
	dC := detailOf(supplement)
	assert.Equal(t, int64(5001), num(rC, "paid_cents"))
	assert.Equal(t, int64(4999), num(rC, "cash_paid_cents"))
	assert.Equal(t, int64(2), num(rC, "coupon_discount_cents"))
	assert.Equal(t, int64(0), num(rC, "shortfall_cents"))
	assert.Equal(t, int64(5001), dC.MadeCents)
	assert.Equal(t, int64(4999), dC.CashPaidCents)
	assert.Equal(t, int64(2), dC.CouponDiscountCents)
	assert.Equal(t, int64(0), dC.PendingShortfallCents)
	emit3677(t, "SUPPLEMENT_PAID", num(rC, "paid_cents"))
	emit3677(t, "SUPPLEMENT_CASH", num(rC, "cash_paid_cents"))
	emit3677(t, "SUPPLEMENT_COUPON", num(rC, "coupon_discount_cents"))
	emit3677(t, "SUPPLEMENT_DETAIL_MADE", dC.MadeCents)

	// 待补缴：列表与详情同源同值
	rD := rowOf("S377D")
	dD := detailOf(pendingShortfall)
	assert.Equal(t, int64(155000), num(rD, "paid_cents"))
	assert.Equal(t, int64(30000), num(rD, "shortfall_cents"))
	assert.Equal(t, int64(155000), dD.MadeCents)
	assert.Equal(t, int64(30000), dD.PendingShortfallCents)
	shortfallEqual := int64(0)
	if num(rD, "shortfall_cents") == dD.PendingShortfallCents {
		shortfallEqual = 1
	}
	emit3677(t, "PENDING_SHORTFALL_LIST", num(rD, "shortfall_cents"))
	emit3677(t, "PENDING_SHORTFALL_DETAIL", dD.PendingShortfallCents)
	emit3677(t, "LIST_DETAIL_SHORTFALL_EQUAL", shortfallEqual)

	// 未支付
	rE := rowOf("S377E")
	dE := detailOf(unpaid)
	assert.Equal(t, int64(0), num(rE, "paid_cents"))
	assert.Equal(t, int64(0), num(rE, "cash_paid_cents"))
	assert.Equal(t, int64(0), num(rE, "coupon_discount_cents"))
	assert.Equal(t, int64(0), num(rE, "shortfall_cents"))
	assert.Equal(t, int64(0), dE.MadeCents)
	assert.Equal(t, int64(0), dE.CashPaidCents)
	assert.Equal(t, int64(0), dE.CouponDiscountCents)
	assert.Equal(t, int64(0), dE.PendingShortfallCents)
	emit3677(t, "UNPAID_PAID", num(rE, "paid_cents"))

	// 负例：若仍仅 SUM(amount)（即 cash_paid_cents），waived/partial/supplement 的
	// paid_cents 均不等于期望值；细节 made_cents 同样会缺失优惠部分。
	amountOnlyRejected := int64(0)
	if num(rA, "cash_paid_cents") != int64(155000) &&
		num(rB, "cash_paid_cents") != int64(20000) &&
		num(rC, "cash_paid_cents") != int64(5001) &&
		dA.CashPaidCents != int64(155000) &&
		dB.CashPaidCents != int64(20000) &&
		dC.CashPaidCents != int64(5001) {
		amountOnlyRejected = 1
	}
	emit3677(t, "NEGATIVE_AMOUNT_ONLY_REJECTED", amountOnlyRejected)
	assert.Equal(t, int64(1), amountOnlyRejected)

	// 派生一致性：paid = cash + coupon（列表与详情各单）。
	for _, code := range []string{"S377A", "S377B", "S377C", "S377D", "S377E"} {
		row := rowOf(code)
		assert.Equal(t, num(row, "paid_cents"), num(row, "cash_paid_cents")+num(row, "coupon_discount_cents"), code)
	}
	assert.Equal(t, dA.MadeCents, dA.CashPaidCents+dA.CouponDiscountCents)
	assert.Equal(t, dB.MadeCents, dB.CashPaidCents+dB.CouponDiscountCents)
	assert.Equal(t, dC.MadeCents, dC.CashPaidCents+dC.CouponDiscountCents)
	assert.Equal(t, dD.MadeCents, dD.CashPaidCents+dD.CouponDiscountCents)
}

// 零值/负例：empty orderIDs 不发起聚合；未命中订单为零值；仅 SUM(amount)
// 在优惠抵扣场景下不得等于 paid（负例语义）。
func TestRepairPaidCoupon3677ZeroAndNegative(t *testing.T) {
	f := setupRepairServiceFixture(t)

	empty, err := loadRepairPaymentTotals(f.db, nil)
	require.NoError(t, err)
	assert.Empty(t, empty)

	rr := setup3677Service(t, f, "S377Z", 10000, models.RepairReqStatusClosed)
	insert3677Payment(t, f, rr.ID, "paid", "waived", 0, 10000)
	insert3677Payment(t, f, rr.ID, "pending", "shortfall", 2500, 0)

	missingID := uuid.NewString()
	totals, err := loadRepairPaymentTotals(f.db, []string{rr.ID, missingID})
	require.NoError(t, err)
	got := totals[rr.ID]
	assert.Equal(t, int64(10000), got.PaidCents)
	assert.Equal(t, int64(0), got.CashPaidCents)
	assert.Equal(t, int64(10000), got.CouponDiscountCents)
	assert.Equal(t, int64(2500), got.ShortfallCents)
	assert.NotEqual(t, got.PaidCents, got.CashPaidCents, "amount-only aggregation must not equal paid when coupon used")
	assert.Equal(t, repairPaymentTotals{}, totals[missingID])
}
