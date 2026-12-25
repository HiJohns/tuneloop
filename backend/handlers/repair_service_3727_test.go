package handlers

// #3727：维修服务线术语统一 + return_address 必填快照 + 金额字段宽容解析。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func bit3727(b bool) int {
	if b {
		return 1
	}
	return 0
}

func svcGet3727(t *testing.T, f svcFixture, actor testutil.TestActor, path string) map[string]interface{} {
	t.Helper()
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	req = req.WithContext(actor.InjectContext(req.Context()))
	f.router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	return resp
}

func TestRepairServiceReturnAddress3727(t *testing.T) {
	f := setupRepairServiceFixture(t)
	customer := testutil.MakeCustomer("", f.customerSub)

	// 0) seed a default address book entry (local customer email row) so customer.address is populated
	defaultAddr := models.UserAddress{
		UserID:        f.customerID,
		RecipientName: "默认收件人",
		Phone:         "13900000000",
		Province:      "北京市",
		City:          "东城区",
		Detail:        "默认地址 1 号",
		IsDefault:     true,
	}
	require.NoError(t, f.db.Create(&defaultAddr).Error)

	// 1) 带首尾空白 return_address → trim 落库并由 GET 返回
	_, resp := svcPost(t, f, customer, "/user/repair-services", gin.H{
		"description": "返程地址 trim", "technician_id": f.techID,
		"return_address": "  张三 13800000000 北京市东城区 某路1号  ",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	id := svcData(t, resp)["id"].(string)
	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	trimOK := stored.ReturnAddress == "张三 13800000000 北京市东城区 某路1号"
	require.True(t, trimOK, "return_address must be trimmed, got %q", stored.ReturnAddress)
	detail := svcGet3727(t, f, customer, "/user/repair-services/"+id)
	rr, _ := svcData(t, detail)["repair"].(map[string]interface{})
	require.NotNil(t, rr, "detail.repair missing: %v", detail)
	getOK := rr["return_address"] == "张三 13800000000 北京市东城区 某路1号"
	require.True(t, getOK, "detail repair.return_address got %v", rr["return_address"])
	if _, legacy := rr["service_address"]; legacy {
		require.Failf(t, "legacy service_address key must not be returned", "%v", rr)
	}

	// 2) 缺省 / 空串 / 纯空白 → 40002「请选择返程地址」且不创建行
	var before int64
	require.NoError(t, f.db.Model(&models.RepairRequest{}).Where("type = ?", "service").Count(&before).Error)
	requiredOK := true
	for _, tc := range []struct {
		name string
		body gin.H
	}{
		{"omitted", gin.H{"description": "无地址", "technician_id": f.techID}},
		{"empty", gin.H{"description": "空地址", "technician_id": f.techID, "return_address": ""}},
		{"blank", gin.H{"description": "空白地址", "technician_id": f.techID, "return_address": "   "}},
	} {
		code, r := svcPost(t, f, customer, "/user/repair-services", tc.body)
		if code != http.StatusBadRequest || r["code"] != float64(40002) || fmt.Sprint(r["message"]) != "请选择返程地址" {
			requiredOK = false
			t.Logf("%s: code=%d resp=%v", tc.name, code, r)
		}
	}
	var after int64
	require.NoError(t, f.db.Model(&models.RepairRequest{}).Where("type = ?", "service").Count(&after).Error)
	if after != before {
		requiredOK = false
		t.Logf("rejected creates must not insert rows: before=%d after=%d", before, after)
	}
	require.True(t, requiredOK, "omitted/empty/blank return_address must be rejected with 40002 请选择返程地址 and not create rows")

	// 3) 501 字符 → 40002 文案
	longAddress := strings.Repeat("地", 501)
	code, longResp := svcPost(t, f, customer, "/user/repair-services", gin.H{
		"description": "超长地址", "technician_id": f.techID, "return_address": longAddress,
	})
	tooLongOK := code == http.StatusBadRequest && longResp["code"] == float64(40002) &&
		strings.Contains(fmt.Sprint(longResp["message"]), "返程地址过长（≤500）")
	require.True(t, tooLongOK, "501-char return_address must be rejected with 40002, got code=%d resp=%v", code, longResp)

	// 4) 快照不可变：修改/删除地址簿默认地址后，GET 的 repair.return_address 仍为原快照
	require.NoError(t, f.db.Model(&models.UserAddress{}).
		Where("id = ?", defaultAddr.ID).Updates(map[string]interface{}{"detail": "已修改地址 2 号"}).Error)
	detail2 := svcGet3727(t, f, customer, "/user/repair-services/"+id)
	data2 := svcData(t, detail2)
	rr2, _ := data2["repair"].(map[string]interface{})
	cust2, _ := data2["customer"].(map[string]interface{})
	require.NoError(t, f.db.Delete(&models.UserAddress{}, "id = ?", defaultAddr.ID).Error)
	detail3 := svcGet3727(t, f, customer, "/user/repair-services/"+id)
	data3 := svcData(t, detail3)
	rr3, _ := data3["repair"].(map[string]interface{})
	cust3, _ := data3["customer"].(map[string]interface{})
	snapshotOK := rr2 != nil && rr3 != nil && rr2["return_address"] == "张三 13800000000 北京市东城区 某路1号" &&
		rr3["return_address"] == "张三 13800000000 北京市东城区 某路1号" &&
		cust2 != nil && strings.Contains(fmt.Sprint(cust2["address"]), "已修改地址 2 号") &&
		cust3 != nil && fmt.Sprint(cust3["address"]) == ""
	require.True(t, snapshotOK, "return_address snapshot must not change when address book changes: cust2=%v cust3=%v rr2=%v rr3=%v", cust2, cust3, rr2, rr3)

	fmt.Printf("T3727_RETURN_ADDR_CREATED=%d\n", bit3727(trimOK))
	fmt.Printf("T3727_RETURN_ADDR_REQUIRED_REJECTED=%d\n", bit3727(requiredOK))
	fmt.Printf("T3727_RETURN_ADDR_TOO_LONG_REJECTED=%d\n", bit3727(tooLongOK))
	fmt.Printf("T3727_RETURN_ADDR_GET_RETURNS=%d\n", bit3727(getOK))
	fmt.Printf("T3727_RETURN_ADDR_SNAPSHOT_IMMUTABLE=%d\n", bit3727(snapshotOK))
}

func TestRepairServiceTermsAndAmounts3727(t *testing.T) {
	f := setupRepairServiceFixture(t)
	customer := testutil.MakeCustomer("", f.customerSub)
	staff := testutil.MakeSiteMember(f.tenantID, f.siteID, f.techID)

	createOrder := func(desc string) string {
		_, r := svcPost(t, f, customer, "/user/repair-services", gin.H{"description": desc, "technician_id": f.techID, "return_address": "张三 13800000000 北京市东城区 某路1号"})
		require.Equal(t, float64(20000), r["code"], r)
		return svcData(t, r)["id"].(string)
	}

	// ---- Quote variants: 0 / omitted / null / "" all → 0; negative rejected; timeline term
	quoteCases := []struct {
		name string
		body gin.H
	}{
		{"zero", gin.H{"quote_repair_cents": 10000, "quote_logistics_cents": 0}},
		{"omitted", gin.H{"quote_repair_cents": 10000}},
		{"null", gin.H{"quote_repair_cents": 10000, "quote_logistics_cents": nil}},
		{"empty", gin.H{"quote_repair_cents": 10000, "quote_logistics_cents": ""}},
	}
	quoteZeroOK := true
	quoteTimelineOK := true
	var quoteOrderID string
	for _, tc := range quoteCases {
		qid := createOrder("quote-" + tc.name)
		if tc.name == "zero" {
			quoteOrderID = qid
		}
		code, r := svcPost(t, f, staff, "/repair-services/"+qid+"/quote", tc.body)
		if code != http.StatusOK || r["code"] != float64(20000) {
			quoteZeroOK = false
			t.Logf("quote %s failed: code=%d resp=%v", tc.name, code, r)
			continue
		}
		var s models.RepairRequest
		require.NoError(t, f.db.First(&s, "id = ?", qid).Error)
		if s.QuoteLogisticsCents == nil || *s.QuoteLogisticsCents != 0 {
			quoteZeroOK = false
		}
		var rec models.RepairRequestRecord
		if err := f.db.Where("repair_request_id = ? AND record_type = ?", qid, "quoted").Order("created_at DESC").First(&rec).Error; err != nil {
			quoteTimelineOK = false
		} else if !strings.Contains(rec.Comment, "物流费/上门费预估") || strings.Contains(rec.Comment, "物流预估") {
			quoteTimelineOK = false
		}
	}
	require.True(t, quoteZeroOK, "Quote logistics 0/omitted/null/empty must be accepted and stored as 0")
	require.True(t, quoteTimelineOK, "quote timeline must use 物流费/上门费预估")

	negOrder := createOrder("quote-negative")
	negCode, negResp := svcPost(t, f, staff, "/repair-services/"+negOrder+"/quote", gin.H{
		"quote_repair_cents": 10000, "quote_logistics_cents": -1,
	})
	quoteNegOK := negCode == http.StatusBadRequest && negResp["code"] == float64(40002) &&
		negResp["message"] == "报价金额不正确"
	require.True(t, quoteNegOK, "negative quote logistics must return 40002 报价金额不正确, got %d %v", negCode, negResp)

	// ---- Prepare done_repair order helper for dispatch/addleg flows
	toPaid := func(desc string, logisticsCents int64, payCents int64) string {
		id := createOrder(desc)
		code, r := svcPost(t, f, staff, "/repair-services/"+id+"/quote", gin.H{
			"quote_repair_cents": 10000, "quote_logistics_cents": logisticsCents,
		})
		require.Equal(t, http.StatusOK, code, r)
		require.Equal(t, float64(20000), r["code"], r)
		_, r = svcPost(t, f, customer, "/user/repair-services/"+id+"/accept", nil)
		require.Equal(t, float64(20000), r["code"], r)
		svcPay(t, f, id, payCents)
		return id
	}
	toDone := func(id string) {
		_, r := svcPost(t, f, customer, "/user/repair-services/"+id+"/ship", gin.H{"tracking_number": "SF3727"})
		require.Equal(t, float64(20000), r["code"], r)
		svcReceive2116(t, f, id)
		_, r = svcCompleteWithPhotos(t, f, staff, id)
		require.Equal(t, float64(20000), r["code"], r)
	}

	// ---- Dispatch variants: 0 / omitted / null / "" all accepted and settle as 0
	dispatchCases := []struct {
		name string
		body gin.H
	}{
		{"zero", gin.H{"tracking_number": "SF-D0", "logistics_fee_cents": 0}},
		{"omitted", gin.H{"tracking_number": "SF-DO"}},
		{"null", gin.H{"tracking_number": "SF-DN", "logistics_fee_cents": nil}},
		{"empty", gin.H{"tracking_number": "SF-DE", "logistics_fee_cents": ""}},
	}
	dispatchZeroOK := true
	for _, tc := range dispatchCases {
		id := toPaid("dispatch-"+tc.name, 0, 10000)
		toDone(id)
		code, r := svcPost(t, f, staff, "/repair-services/"+id+"/dispatch", tc.body)
		if code != http.StatusOK || r["code"] != float64(20000) {
			dispatchZeroOK = false
			t.Logf("dispatch %s failed: code=%d resp=%v", tc.name, code, r)
			continue
		}
		var s models.RepairRequest
		require.NoError(t, f.db.First(&s, "id = ?", id).Error)
		if s.Status != models.RepairReqStatusClosed {
			dispatchZeroOK = false
		}
	}
	require.True(t, dispatchZeroOK, "Dispatch logistics 0/omitted/null/empty must be accepted and close order")

	negDispatchID := toPaid("dispatch-negative", 0, 10000)
	toDone(negDispatchID)
	dnCode, dnResp := svcPost(t, f, staff, "/repair-services/"+negDispatchID+"/dispatch", gin.H{
		"tracking_number": "SF-DNEG", "logistics_fee_cents": -1,
	})
	dispatchNegOK := dnCode == http.StatusBadRequest && dnResp["code"] == float64(40002) &&
		dnResp["message"] == "物流费/上门费金额不正确"
	require.True(t, dispatchNegOK, "negative dispatch fee must return 40002 物流费/上门费金额不正确, got %d %v", dnCode, dnResp)

	// ---- AddLegFee variants on paid order
	legCases := []struct {
		name string
		body gin.H
	}{
		{"zero", gin.H{"leg": 1, "logistics_fee_cents": 0}},
		{"omitted", gin.H{"leg": 1}},
		{"null", gin.H{"leg": 1, "logistics_fee_cents": nil}},
		{"empty", gin.H{"leg": 1, "logistics_fee_cents": ""}},
	}
	legZeroOK := true
	legTimelineOK := true
	for _, tc := range legCases {
		id := toPaid("leg-"+tc.name, 0, 10000)
		code, r := svcPost(t, f, staff, "/repair-services/"+id+"/legs", tc.body)
		if code != http.StatusOK || r["code"] != float64(20000) {
			legZeroOK = false
			t.Logf("legs %s failed: code=%d resp=%v", tc.name, code, r)
			continue
		}
		var fee models.RepairLogisticsFee
		require.NoError(t, f.db.Where("repair_id = ?", id).First(&fee).Error)
		if fee.AmountCents != 0 {
			legZeroOK = false
		}
		var rec models.RepairRequestRecord
		if err := f.db.Where("repair_request_id = ? AND record_type = ?", id, "leg_fee").First(&rec).Error; err != nil {
			legTimelineOK = false
		} else if !strings.Contains(rec.Comment, "第 1 段物流费") {
			legTimelineOK = false
		}
	}
	require.True(t, legZeroOK, "AddLegFee logistics 0/omitted/null/empty must be accepted as 0")
	require.True(t, legTimelineOK, "AddLegFee timeline must keep 第 N 段物流费")

	legNegID := toPaid("leg-negative", 0, 10000)
	lnCode, lnResp := svcPost(t, f, staff, "/repair-services/"+legNegID+"/legs", gin.H{"leg": 1, "logistics_fee_cents": -1})
	legNegOK := lnCode == http.StatusBadRequest && lnResp["code"] == float64(40002) &&
		lnResp["message"] == "上门费金额不正确"
	require.True(t, legNegOK, "negative leg fee must keep 上门费金额不正确, got %d %v", lnCode, lnResp)

	pendingID := createOrder("leg-status")
	lsCode, lsResp := svcPost(t, f, staff, "/repair-services/"+pendingID+"/legs", gin.H{"leg": 1, "logistics_fee_cents": 0})
	statusMsgOK := lsCode == http.StatusConflict && lsResp["code"] == float64(40900) &&
		lsResp["message"] == "当前状态不允许收取上门费"
	require.True(t, statusMsgOK, "legs on pending_quote must keep 当前状态不允许收取上门费, got %d %v", lsCode, lsResp)

	srcBytes, err := os.ReadFile("repair_service.go")
	require.NoError(t, err)
	addLegMessagesUnchanged := legNegOK && statusMsgOK && legTimelineOK &&
		strings.Contains(string(srcBytes), "添加上门费失败")

	// ---- Payment prepay label
	var prepayResp PaymentCalculateResponse
	prepayID := createOrder("prepay-label")
	_, r := svcPost(t, f, staff, "/repair-services/"+prepayID+"/quote", gin.H{
		"quote_repair_cents": 10000, "quote_logistics_cents": 1000,
	})
	require.Equal(t, float64(20000), r["code"], r)
	loadRepairServicePayment(f.db, f.customerSub, prepayID, &prepayResp)
	prepayOK := false
	if items, ok := prepayResp.Details["items"].([]map[string]interface{}); ok {
		for _, it := range items {
			if it["label"] == "物流费/上门费预估" {
				prepayOK = true
			}
		}
	}
	require.True(t, prepayOK, "prepay payment detail must contain label 物流费/上门费预估, got %v", prepayResp.Details)

	// ---- Shortfall notification + payment label (actual > prepaid)
	shortID := toPaid("shortfall", 1000, 11000)
	toDone(shortID)
	code, sr := svcPost(t, f, staff, "/repair-services/"+shortID+"/dispatch", gin.H{
		"tracking_number": "SF-SHORT", "logistics_fee_cents": 5000,
	})
	require.Equal(t, http.StatusOK, code, sr)
	require.Equal(t, float64(20000), sr["code"], sr)

	var notif models.Notification
	require.NoError(t, f.db.Where("ref_id = ? AND type = ?", shortID, "payment_shortfall").Order("created_at DESC").First(&notif).Error)
	notifyOK := notif.Title == "维修单需补缴物流费/上门费" &&
		strings.Contains(notif.Content, "实际物流费/上门费超出已付")
	if notif.ActionData != nil {
		var ad map[string]interface{}
		if err := json.Unmarshal([]byte(*notif.ActionData), &ad); err == nil {
			if ad["label"] != "物流费/上门费补缴" {
				notifyOK = false
			}
		} else {
			notifyOK = false
		}
	} else {
		notifyOK = false
	}
	require.True(t, notifyOK, "shortfall notification must use unified terms, got title=%q content=%q action=%v", notif.Title, notif.Content, notif.ActionData)

	var shortResp PaymentCalculateResponse
	loadRepairServicePayment(f.db, f.customerSub, shortID, &shortResp)
	shortOK := shortResp.Title == "物流费/上门费补缴"
	if items, ok := shortResp.Details["items"].([]map[string]interface{}); ok && len(items) > 0 {
		shortOK = shortOK && items[0]["label"] == "物流费/上门费补缴"
	} else {
		shortOK = false
	}
	require.True(t, shortOK, "shortfall payment detail must use 物流费/上门费补缴, got title=%q details=%v", shortResp.Title, shortResp.Details)

	_ = quoteOrderID

	fmt.Printf("T3727_QUOTE_TIMELINE_TERM=%d\n", bit3727(quoteTimelineOK))
	fmt.Printf("T3727_PAYMENT_PREPAY_TERM=%d\n", bit3727(prepayOK))
	fmt.Printf("T3727_PAYMENT_SHORTFALL_TERM=%d\n", bit3727(shortOK))
	fmt.Printf("T3727_SHORTFALL_NOTIFY_TERM=%d\n", bit3727(notifyOK))
	fmt.Printf("T3727_ADDLEG_MESSAGES_UNCHANGED=%d\n", bit3727(addLegMessagesUnchanged))
	fmt.Printf("T3727_QUOTE_ZERO_EMPTY_ACCEPTED=%d\n", bit3727(quoteZeroOK))
	fmt.Printf("T3727_QUOTE_NEGATIVE_REJECTED=%d\n", bit3727(quoteNegOK))
	fmt.Printf("T3727_DISPATCH_ZERO_EMPTY_ACCEPTED=%d\n", bit3727(dispatchZeroOK))
	fmt.Printf("T3727_DISPATCH_NEGATIVE_REJECTED=%d\n", bit3727(dispatchNegOK))
	fmt.Printf("T3727_ADDLEG_ZERO_EMPTY_ACCEPTED=%d\n", bit3727(legZeroOK))
	fmt.Printf("T3727_ADDLEG_NEGATIVE_REJECTED=%d\n", bit3727(legNegOK))

	assert.Equal(t, 1, bit3727(quoteZeroOK))
}
