package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #3622：维修服务加价区分必选加价（mandatory）与可选增项（optional）。

func emit3622(name string, v bool) {
	if v {
		fmt.Printf("%s=1\n", name)
	} else {
		fmt.Printf("%s=0\n", name)
	}
}

// setup3622RepairingOrder 建单 → 选师 → 报价 20000 + 物流 5000 → 支付 25000 → 寄出 → 收货（repairing）。
func setup3622RepairingOrder(t *testing.T, f svcFixture, quoteRepair, quoteLogistics int64, desc string) (string, testutil.TestActor, testutil.TestActor) {
	t.Helper()
	customer := testutil.MakeCustomer("", f.customerSub)
	staff := testutil.MakeSiteMember(f.tenantID, f.siteID, f.techID)
	_, resp := svcPost(t, f, customer, "/user/repair-services", gin.H{"description": desc, "technician_id": f.techID})
	require.Equal(t, float64(20000), resp["code"], resp)
	id := svcData(t, resp)["id"].(string)
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/select-technician", gin.H{"technician_id": f.techID})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/quote", gin.H{
		"quote_repair_cents": quoteRepair, "quote_logistics_cents": quoteLogistics,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/accept", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	svcPay(t, f, id, quoteRepair+quoteLogistics)
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/ship", gin.H{"tracking_number": "SF3622"})
	require.Equal(t, float64(20000), resp["code"], resp)
	svcReceive2116(t, f, id)
	return id, customer, staff
}

func TestRepairService3622_AdjustValidation(t *testing.T) {
	f := setupRepairServiceFixture(t)
	id, _, staff := setup3622RepairingOrder(t, f, 20000, 5000, "校验")

	postAdjust := func(body gin.H) map[string]interface{} {
		_, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", body)
		return resp
	}
	assertUnchanged := func(label string) {
		var rr models.RepairRequest
		require.NoError(t, f.db.First(&rr, "id = ?", id).Error)
		assert.Equal(t, models.RepairReqStatusRepairing, rr.Status, label+": status must stay repairing")
		assert.Equal(t, "", rr.AdjustType, label+": adjust_type must not persist")
		assert.Nil(t, rr.AdjustedQuoteCents, label+": adjusted_quote_cents must not persist")
	}

	// 1. 缺 adjust_type
	resp := postAdjust(gin.H{"new_quote_cents": 30000, "incurred_cents": 5000, "adjust_note": "主板损坏"})
	typeOK := resp["code"] == float64(40002) && strings.Contains(fmt.Sprint(resp["message"]), "加价类型")
	if !typeOK {
		t.Errorf("missing adjust_type should return 40002 with 加价类型: %v", resp)
	}
	assertUnchanged("missing type")
	emit3622("ADJ_TYPE_REQUIRED", typeOK)

	// 2. 缺 adjust_note
	resp = postAdjust(gin.H{"new_quote_cents": 30000, "incurred_cents": 5000, "adjust_type": "mandatory"})
	noteOK := resp["code"] == float64(40002) && strings.Contains(fmt.Sprint(resp["message"]), "加价说明")
	if !noteOK {
		t.Errorf("missing adjust_note should return 40002 with 加价说明: %v", resp)
	}
	assertUnchanged("missing note")
	emit3622("ADJ_NOTE_REQUIRED", noteOK)

	// 3. 非法类型
	resp = postAdjust(gin.H{"new_quote_cents": 30000, "incurred_cents": 5000, "adjust_type": "bogus", "adjust_note": "x"})
	validTypeOK := resp["code"] == float64(40002)
	if !validTypeOK {
		t.Errorf("invalid adjust_type should return 40002: %v", resp)
	}
	assertUnchanged("invalid type")

	// 4. 说明超 200 字
	resp = postAdjust(gin.H{"new_quote_cents": 30000, "incurred_cents": 5000, "adjust_type": "mandatory", "adjust_note": strings.Repeat("长", 201)})
	noteLenOK := resp["code"] == float64(40002) && strings.Contains(fmt.Sprint(resp["message"]), "200")
	if !noteLenOK {
		t.Errorf("overlong note should return 40002: %v", resp)
	}
	assertUnchanged("overlong note")

	// 5. 必选缺 incurred / 0 / 超过新报价
	resp = postAdjust(gin.H{"new_quote_cents": 30000, "adjust_type": "mandatory", "adjust_note": "主板损坏"})
	mandatoryOK := resp["code"] == float64(40002) && strings.Contains(fmt.Sprint(resp["message"]), "必选加价必须填写已产生检测/前置工时费")
	if !mandatoryOK {
		t.Errorf("mandatory without incurred should return 40002: %v", resp)
	}
	resp = postAdjust(gin.H{"new_quote_cents": 30000, "incurred_cents": 0, "adjust_type": "mandatory", "adjust_note": "主板损坏"})
	mandatoryOK = mandatoryOK && resp["code"] == float64(40002) && strings.Contains(fmt.Sprint(resp["message"]), "必选加价必须填写已产生检测/前置工时费")
	resp = postAdjust(gin.H{"new_quote_cents": 30000, "incurred_cents": 40000, "adjust_type": "mandatory", "adjust_note": "主板损坏"})
	mandatoryOK = mandatoryOK && resp["code"] == float64(40002) && strings.Contains(fmt.Sprint(resp["message"]), "已产生工时费不能超过新报价")
	if !mandatoryOK {
		t.Errorf("mandatory incurred validation failed: %v", resp)
	}
	assertUnchanged("mandatory validation")
	emit3622("ADJ_MANDATORY_INCURRED_REQUIRED", mandatoryOK)

	// 6. 可选带非零 incurred
	resp = postAdjust(gin.H{"new_quote_cents": 30000, "incurred_cents": 5000, "adjust_type": "optional", "adjust_note": "更换琴桥"})
	optionalOK := resp["code"] == float64(40002) && strings.Contains(fmt.Sprint(resp["message"]), "可选增项无需填写已产生工时费")
	if !optionalOK {
		t.Errorf("optional with incurred should return 40002: %v", resp)
	}
	assertUnchanged("optional incurred")
	emit3622("ADJ_OPTIONAL_INCURRED_REJECTED", optionalOK)
}

func TestRepairService3622_OptionalAcceptAndDecline(t *testing.T) {
	f := setupRepairServiceFixture(t)

	// --- 可选接受：补差 10000 → 回调 repairing → 结算按新总价 30000 ---
	id, customer, staff := setup3622RepairingOrder(t, f, 20000, 5000, "可选接受")
	_, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 30000, "adjust_type": "optional", "adjust_note": "更换琴桥",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	d := svcData(t, resp)
	assert.Equal(t, float64(10000), d["payable_cents"], "应付为差价 10000")
	assert.Equal(t, "optional", d["adjust_type"])
	assert.Equal(t, "更换琴桥", d["adjust_note"])

	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	assert.Equal(t, models.RepairReqStatusAdjustPending, stored.Status)
	assert.Equal(t, "optional", stored.AdjustType)
	assert.Equal(t, "更换琴桥", stored.AdjustNote)
	assert.Nil(t, stored.IncurredRepairCents, "可选增项不写 incurred")
	require.NotNil(t, stored.AdjustedQuoteCents)
	assert.Equal(t, models.Cents(30000), *stored.AdjustedQuoteCents)

	// 详情响应字段
	getResp := func(actor testutil.TestActor, repairID string) map[string]interface{} {
		req := httptest.NewRequest(http.MethodGet, "/user/repair-services/"+repairID, nil)
		w := httptest.NewRecorder()
		f.router.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
		var out map[string]interface{}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &out))
		return out
	}
	detail := getResp(customer, id)
	repairMap, _ := svcData(t, detail)["repair"].(map[string]interface{})
	responseFieldsOK := repairMap != nil && repairMap["adjust_type"] == "optional" && repairMap["adjust_note"] == "更换琴桥"
	if !responseFieldsOK {
		t.Errorf("detail response must include adjust_type/adjust_note: %v", detail)
	}
	emit3622("ADJ_RESPONSE_FIELDS_OK", responseFieldsOK)

	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/adjust/accept", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	assert.Equal(t, float64(10000), svcData(t, resp)["payable_cents"])
	svcPay(t, f, id, 10000)
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	assert.Equal(t, models.RepairReqStatusRepairing, stored.Status)
	assert.Equal(t, "accepted", stored.QuoteStatus)

	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/complete", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/dispatch", gin.H{
		"tracking_number": "SF-OPT-A", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd := svcData(t, resp)
	optionalAcceptOK := sd["actual_cents"] == float64(34000) && sd["prepaid_cents"] == float64(35000) && sd["refund_cents"] == float64(1000)
	if !optionalAcceptOK {
		t.Errorf("optional accept settlement wrong: %v", sd)
	}
	emit3622("ADJ_OPTIONAL_ACCEPT_OK", optionalAcceptOK)

	// --- 可选拒绝：继续 repairing → complete → dispatch 按原报价 20000 ---
	id2, customer2, staff2 := setup3622RepairingOrder(t, f, 20000, 5000, "可选拒绝")
	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/adjust", gin.H{
		"new_quote_cents": 30000, "adjust_type": "optional", "adjust_note": "更换琴桥",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, customer2, "/user/repair-services/"+id2+"/adjust/decline", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	dd := svcData(t, resp)
	stored = models.RepairRequest{}
	require.NoError(t, f.db.First(&stored, "id = ?", id2).Error)
	declineOK := dd["status"] == "repairing" && dd["action"] == "continue" &&
		stored.Status == models.RepairReqStatusRepairing && stored.QuoteStatus == "declined"
	var timelineRec models.RepairRequestRecord
	require.NoError(t, f.db.Where("repair_request_id = ? AND record_type = ?", id2, "adjust_declined").
		Order("created_at DESC").First(&timelineRec).Error)
	declineOK = declineOK && strings.Contains(timelineRec.Comment, "可选增项")
	if !declineOK {
		t.Errorf("optional decline should stay repairing with action=continue: data=%v db=%s/%s comment=%s",
			dd, stored.Status, stored.QuoteStatus, timelineRec.Comment)
	}
	emit3622("ADJ_OPTIONAL_DECLINE_REPAIRING", declineOK)

	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/complete", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	stored = models.RepairRequest{}
	require.NoError(t, f.db.First(&stored, "id = ?", id2).Error)
	assert.Equal(t, models.RepairReqStatusDoneRepair, stored.Status, "可选拒绝后可正常完工")
	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/dispatch", gin.H{
		"tracking_number": "SF-OPT-D", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd = svcData(t, resp)
	optionalBaseOK := sd["actual_cents"] == float64(24000) && sd["prepaid_cents"] == float64(25000) &&
		sd["refund_cents"] == float64(1000) && sd["shortfall_cents"] == nil
	var pending int64
	f.db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", id2, "repair", "pending").Count(&pending)
	optionalBaseOK = optionalBaseOK && pending == 0
	stored = models.RepairRequest{}
	require.NoError(t, f.db.First(&stored, "id = ?", id2).Error)
	assert.Equal(t, models.RepairReqStatusClosed, stored.Status)
	if !optionalBaseOK {
		t.Errorf("optional decline settlement must use original quote 20000: %v pending=%d", sd, pending)
	}
	emit3622("ADJ_OPTIONAL_DECLINE_ORIGINAL_BASE", optionalBaseOK)
}

func TestRepairService3622_MandatoryAcceptAndDecline(t *testing.T) {
	f := setupRepairServiceFixture(t)

	// --- 必选接受 ---
	id, customer, staff := setup3622RepairingOrder(t, f, 20000, 5000, "必选接受")
	_, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 30000, "incurred_cents": 5000,
		"adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	assert.Equal(t, float64(10000), svcData(t, resp)["payable_cents"])
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/adjust/accept", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	svcPay(t, f, id, 10000)
	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	assert.Equal(t, models.RepairReqStatusRepairing, stored.Status)
	assert.Equal(t, "accepted", stored.QuoteStatus)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/complete", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/dispatch", gin.H{
		"tracking_number": "SF-MAN-A", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd := svcData(t, resp)
	mandatoryAcceptOK := sd["actual_cents"] == float64(34000) && sd["prepaid_cents"] == float64(35000) && sd["refund_cents"] == float64(1000)
	if !mandatoryAcceptOK {
		t.Errorf("mandatory accept settlement wrong: %v", sd)
	}
	emit3622("ADJ_MANDATORY_ACCEPT_OK", mandatoryAcceptOK)

	// --- 必选拒绝：done_repair + 部分退款（扣除 incurred + 回程物流） ---
	id2, customer2, staff2 := setup3622RepairingOrder(t, f, 20000, 5000, "必选拒绝")
	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/adjust", gin.H{
		"new_quote_cents": 30000, "incurred_cents": 5000,
		"adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, customer2, "/user/repair-services/"+id2+"/adjust/decline", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	dd := svcData(t, resp)
	stored = models.RepairRequest{}
	require.NoError(t, f.db.First(&stored, "id = ?", id2).Error)
	declineSTOK := dd["status"] == "done_repair" && dd["action"] == "stopped" &&
		stored.Status == models.RepairReqStatusDoneRepair && stored.QuoteStatus == "declined"
	if !declineSTOK {
		t.Errorf("mandatory decline must stop repair: data=%v db=%s/%s", dd, stored.Status, stored.QuoteStatus)
	}
	emit3622("ADJ_MANDATORY_DECLINE_DONE_REPAIR", declineSTOK)

	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/dispatch", gin.H{
		"tracking_number": "SF-MAN-D", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd = svcData(t, resp)
	partialOK := sd["actual_cents"] == float64(9000) && sd["prepaid_cents"] == float64(25000) &&
		sd["refund_cents"] == float64(16000) && sd["shortfall_cents"] == nil
	var pending int64
	f.db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", id2, "repair", "pending").Count(&pending)
	partialOK = partialOK && pending == 0
	stored = models.RepairRequest{}
	require.NoError(t, f.db.First(&stored, "id = ?", id2).Error)
	partialOK = partialOK && stored.Status == models.RepairReqStatusClosed
	if !partialOK {
		t.Errorf("mandatory decline settlement must deduct incurred (actual 9000/refund 16000): %v pending=%d status=%s", sd, pending, stored.Status)
	}
	emit3622("ADJ_MANDATORY_DECLINE_PARTIAL_REFUND", partialOK)

	// 时间线与通知
	var reqRec models.RepairRequestRecord
	require.NoError(t, f.db.Where("repair_request_id = ? AND record_type = ?", id2, "adjust_requested").
		Order("created_at DESC").First(&reqRec).Error)
	var decRec models.RepairRequestRecord
	require.NoError(t, f.db.Where("repair_request_id = ? AND record_type = ?", id2, "adjust_declined").
		Order("created_at DESC").First(&decRec).Error)
	var notif models.Notification
	require.NoError(t, f.db.Where("ref_id = ? AND action_type = ?", id2, "repair_svc_adjust").First(&notif).Error)
	timelineNotifyOK := strings.Contains(reqRec.Comment, "必选加价") &&
		strings.Contains(reqRec.Comment, "已产生检测/前置工时费") &&
		strings.Contains(reqRec.Comment, "主板损坏") &&
		strings.Contains(decRec.Comment, "必选加价") &&
		notif.Title == "维修单有新的加价申请" &&
		strings.Contains(notif.Content, "必选加价") &&
		strings.Contains(notif.Content, "主板损坏") &&
		strings.Contains(notif.Content, "终止维修")
	if !timelineNotifyOK {
		t.Errorf("timeline/notify missing type/note/consequence: req=%q dec=%q notif=%q/%q",
			reqRec.Comment, decRec.Comment, notif.Title, notif.Content)
	}
	emit3622("ADJ_TIMELINE_NOTIFY_OK", timelineNotifyOK)

	// --- 必选拒绝高物流费场景：actual > prepaid → pending 补缴 300 ---
	id3, customer3, staff3 := setup3622RepairingOrder(t, f, 1000, 0, "必选拒绝补缴")
	_, resp = svcPost(t, f, staff3, "/repair-services/"+id3+"/adjust", gin.H{
		"new_quote_cents": 2000, "incurred_cents": 500,
		"adjust_type": "mandatory", "adjust_note": "必须更换零件",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, customer3, "/user/repair-services/"+id3+"/adjust/decline", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff3, "/repair-services/"+id3+"/dispatch", gin.H{
		"tracking_number": "SF-MAN-S", "logistics_fee_cents": 800,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd = svcData(t, resp)
	shortfallOK := sd["actual_cents"] == float64(1300) && sd["prepaid_cents"] == float64(1000) && sd["shortfall_cents"] == float64(300)
	var rec models.OrderPaymentRecord
	require.NoError(t, f.db.Where("order_id = ? AND order_type = ? AND status = ?", id3, "repair", "pending").
		First(&rec).Error)
	shortfallOK = shortfallOK && rec.Amount == models.Cents(300) && rec.Method != nil && *rec.Method == "shortfall"
	stored = models.RepairRequest{}
	require.NoError(t, f.db.First(&stored, "id = ?", id3).Error)
	shortfallOK = shortfallOK && stored.Status == models.RepairReqStatusClosed
	if !shortfallOK {
		t.Errorf("mandatory decline shortfall wrong: %v amount=%d", sd, rec.Amount)
	}
	emit3622("ADJ_MANDATORY_DECLINE_SHORTFALL_OK", shortfallOK)
}

func TestRepairService3622_LegacyAndNegative(t *testing.T) {
	quote := models.FromYuan(200)
	adjusted := models.FromYuan(300)
	incurred := models.FromYuan(50)

	optionalDeclined := &models.RepairRequest{
		QuoteStatus:         "declined",
		AdjustType:          models.RepairAdjustTypeOptional,
		QuoteRepairCents:    &quote,
		AdjustedQuoteCents:  &adjusted,
		IncurredRepairCents: nil,
	}
	mandatoryDeclined := &models.RepairRequest{
		QuoteStatus:         "declined",
		AdjustType:          models.RepairAdjustTypeMandatory,
		QuoteRepairCents:    &quote,
		AdjustedQuoteCents:  &adjusted,
		IncurredRepairCents: &incurred,
	}
	legacyDeclined := &models.RepairRequest{
		QuoteStatus:         "declined",
		AdjustType:          "",
		QuoteRepairCents:    &quote,
		AdjustedQuoteCents:  &adjusted,
		IncurredRepairCents: &incurred,
	}
	acceptedAdjust := &models.RepairRequest{
		QuoteStatus:         "accepted",
		AdjustType:          models.RepairAdjustTypeMandatory,
		QuoteRepairCents:    &quote,
		AdjustedQuoteCents:  &adjusted,
		IncurredRepairCents: &incurred,
	}
	noAdjust := &models.RepairRequest{
		QuoteRepairCents: &quote,
	}

	legacyOK := repairServiceRepairOnly(optionalDeclined) == models.Cents(20000) &&
		repairServiceRepairOnly(mandatoryDeclined) == models.Cents(5000) &&
		repairServiceRepairOnly(legacyDeclined) == models.Cents(5000) &&
		repairServiceRepairOnly(acceptedAdjust) == models.Cents(30000) &&
		repairServiceRepairOnly(noAdjust) == models.Cents(20000)
	if !legacyOK {
		t.Errorf("repairServiceRepairOnly legacy/four-branch mismatch: optDeclined=%d mandatory=%d legacy=%d accepted=%d none=%d",
			repairServiceRepairOnly(optionalDeclined), repairServiceRepairOnly(mandatoryDeclined),
			repairServiceRepairOnly(legacyDeclined), repairServiceRepairOnly(acceptedAdjust),
			repairServiceRepairOnly(noAdjust))
	}
	emit3622("ADJ_LEGACY_DECLINE_COMPAT", legacyOK)

	// 可证伪负例：复刻旧逻辑（declined → incurred，否则 adjusted）会把 optional declined 误算为 30000。
	naiveRepairOnly := func(rr *models.RepairRequest) models.Cents {
		if rr.QuoteStatus == "declined" && rr.IncurredRepairCents != nil {
			return *rr.IncurredRepairCents
		}
		if rr.AdjustedQuoteCents != nil {
			return *rr.AdjustedQuoteCents
		}
		if rr.QuoteRepairCents != nil {
			return *rr.QuoteRepairCents
		}
		return 0
	}
	naive := naiveRepairOnly(optionalDeclined)
	redOK := naive == models.Cents(30000) && naive != repairServiceRepairOnly(optionalDeclined)
	if !redOK {
		t.Errorf("negative red proof failed: naive=%d real=%d", naive, repairServiceRepairOnly(optionalDeclined))
	}
	emit3622("ADJ_NEGATIVE_RED", redOK)
}
