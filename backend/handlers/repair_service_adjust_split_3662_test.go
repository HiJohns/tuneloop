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

// #3662：维修服务加价表单拆分「新工时费」与「新物料费」。

func emit3662(name string, v bool) {
	if v {
		fmt.Printf("%s=1\n", name)
	} else {
		fmt.Printf("%s=0\n", name)
	}
}

// setup3662RepairingOrder 建单 → 选师 → 报价（修理费+物料费+物流费）→ 支付 → 寄出 → 收货（repairing）。
func setup3662RepairingOrder(t *testing.T, f svcFixture, quoteRepair, quoteMaterial, quoteLogistics int64, desc string) (string, testutil.TestActor, testutil.TestActor) {
	t.Helper()
	customer := testutil.MakeCustomer("", f.customerSub)
	staff := testutil.MakeSiteMember(f.tenantID, f.siteID, f.techID)
	_, resp := svcPost(t, f, customer, "/user/repair-services", gin.H{"description": desc, "technician_id": f.techID})
	require.Equal(t, float64(20000), resp["code"], resp)
	id := svcData(t, resp)["id"].(string)
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/select-technician", gin.H{"technician_id": f.techID})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/quote", gin.H{
		"quote_repair_cents": quoteRepair, "quote_material_cents": quoteMaterial,
		"quote_logistics_cents": quoteLogistics,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/accept", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	svcPay(t, f, id, quoteRepair+quoteMaterial+quoteLogistics)
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/ship", gin.H{"tracking_number": "SF3662"})
	require.Equal(t, float64(20000), resp["code"], resp)
	svcReceive2116(t, f, id)
	return id, customer, staff
}

func get3662Detail(t *testing.T, f svcFixture, actor testutil.TestActor, repairID string) map[string]interface{} {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/user/repair-services/"+repairID, nil)
	w := httptest.NewRecorder()
	f.router.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
	var out map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &out))
	repairMap, _ := svcData(t, out)["repair"].(map[string]interface{})
	require.NotNil(t, repairMap, "detail response must include repair map: %v", out)
	return repairMap
}

func TestRepairService3662_SplitAdjustValidation(t *testing.T) {
	f := setupRepairServiceFixture(t)
	id, _, staff := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "拆分校验")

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
		assert.Nil(t, rr.AdjustLaborCents, label+": adjust_labor_cents must not persist")
		assert.Nil(t, rr.AdjustMaterialCents, label+": adjust_material_cents must not persist")
	}
	errMsg := func(resp map[string]interface{}) string { return fmt.Sprint(resp["message"]) }

	// 只传 adjust_labor_cents 缺 adjust_material_cents
	resp := postAdjust(gin.H{
		"new_quote_cents": 20000, "adjust_labor_cents": 10000,
		"incurred_cents": 1000, "adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	pairOK := resp["code"] == float64(40002) && strings.Contains(errMsg(resp), "请同时填写工时费与物料费")
	assertUnchanged("pair missing")
	emit3662("ADJ_SPLIT_PAIR_REQUIRED", pairOK)

	// 物料费负值
	resp = postAdjust(gin.H{
		"new_quote_cents": 10000, "adjust_labor_cents": 10000, "adjust_material_cents": -1,
		"incurred_cents": 1000, "adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	negOK := resp["code"] == float64(40002) && strings.Contains(errMsg(resp), "工时费与物料费不能为负")
	assertUnchanged("negative material")
	emit3662("ADJ_SPLIT_NEGATIVE_REJECTED", negOK)

	// 工时费 0
	resp = postAdjust(gin.H{
		"new_quote_cents": 10000, "adjust_labor_cents": 0, "adjust_material_cents": 10000,
		"incurred_cents": 1000, "adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	laborOK := resp["code"] == float64(40002) && strings.Contains(errMsg(resp), "请填写正确的工时费")
	assertUnchanged("labor zero")
	emit3662("ADJ_SPLIT_LABOR_REQUIRED", laborOK)

	// 新总价 ≠ 工时费 + 物料费
	resp = postAdjust(gin.H{
		"new_quote_cents": 20000, "adjust_labor_cents": 10000, "adjust_material_cents": 5000,
		"incurred_cents": 1000, "adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	sumOK := resp["code"] == float64(40002) && strings.Contains(errMsg(resp), "新总价与工时费、物料费之和不一致")
	assertUnchanged("sum mismatch")
	emit3662("ADJ_SPLIT_SUM_MISMATCH", sumOK)

	// 拆分 + 必选缺 incurred
	resp = postAdjust(gin.H{
		"new_quote_cents": 30000, "adjust_labor_cents": 20000, "adjust_material_cents": 10000,
		"adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	mandatoryOK := resp["code"] == float64(40002) && strings.Contains(errMsg(resp), "必选加价必须填写已产生检测/前置工时费")
	assertUnchanged("mandatory missing incurred")

	// 拆分 + 必选 incurred > 新总价
	resp = postAdjust(gin.H{
		"new_quote_cents": 30000, "adjust_labor_cents": 20000, "adjust_material_cents": 10000,
		"incurred_cents": 30001, "adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	mandatoryOK = mandatoryOK && resp["code"] == float64(40002) && strings.Contains(errMsg(resp), "已产生工时费不能超过新报价")
	assertUnchanged("mandatory incurred over total")

	// 拆分 + 可选带非零 incurred
	resp = postAdjust(gin.H{
		"new_quote_cents": 30000, "adjust_labor_cents": 20000, "adjust_material_cents": 10000,
		"incurred_cents": 1000, "adjust_type": "optional", "adjust_note": "更换琴桥",
	})
	mandatoryOK = mandatoryOK && resp["code"] == float64(40002) && strings.Contains(errMsg(resp), "可选增项无需填写已产生工时费")
	assertUnchanged("optional incurred")
	if !mandatoryOK {
		t.Errorf("split mandatory/optional incurred validation failed: %v", resp)
	}

	// 缺 adjust_type / 缺 adjust_note / 说明超 200 字
	resp = postAdjust(gin.H{
		"new_quote_cents": 30000, "adjust_labor_cents": 20000, "adjust_material_cents": 10000,
		"adjust_note": "主板损坏",
	})
	typeOK := resp["code"] == float64(40002)
	resp = postAdjust(gin.H{
		"new_quote_cents": 30000, "adjust_labor_cents": 20000, "adjust_material_cents": 10000,
		"adjust_type": "mandatory", "incurred_cents": 1000,
	})
	noteOK := resp["code"] == float64(40002)
	resp = postAdjust(gin.H{
		"new_quote_cents": 30000, "adjust_labor_cents": 20000, "adjust_material_cents": 10000,
		"adjust_type": "mandatory", "incurred_cents": 1000, "adjust_note": strings.Repeat("长", 201),
	})
	noteLenOK := resp["code"] == float64(40002)
	if !typeOK || !noteOK || !noteLenOK {
		t.Errorf("required/length validation failed: type=%v note=%v noteLen=%v", typeOK, noteOK, noteLenOK)
	}
	assertUnchanged("type/note checks")
}

func TestRepairService3662_SplitOptionalAcceptAndDecline(t *testing.T) {
	f := setupRepairServiceFixture(t)

	// --- 可选接受：补差 35000 − (20000 + 5000) = 10000；结算 35000 + 4000 = 39000 ---
	id, customer, staff := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "可选拆分接受")
	_, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"adjust_type": "optional", "adjust_note": "更换琴桥",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	d := svcData(t, resp)
	diffOK := d["payable_cents"] == float64(10000)
	emit3662("ADJ_SPLIT_DIFF_FROM_TOTAL", diffOK)

	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	assert.Equal(t, models.RepairReqStatusAdjustPending, stored.Status)
	assert.Equal(t, "optional", stored.AdjustType)
	assert.Nil(t, stored.IncurredRepairCents)
	require.NotNil(t, stored.AdjustLaborCents)
	require.NotNil(t, stored.AdjustMaterialCents)
	require.NotNil(t, stored.AdjustedQuoteCents)
	assert.Equal(t, models.Cents(25000), *stored.AdjustLaborCents)
	assert.Equal(t, models.Cents(10000), *stored.AdjustMaterialCents)
	assert.Equal(t, models.Cents(35000), *stored.AdjustedQuoteCents)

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
		"tracking_number": "SF-OPT-SPLIT-A", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd := svcData(t, resp)
	optionalAcceptOK := sd["actual_cents"] == float64(39000) && sd["prepaid_cents"] == float64(40000) && sd["refund_cents"] == float64(1000)
	if !optionalAcceptOK {
		t.Errorf("optional split accept settlement wrong: %v", sd)
	}
	if !(diffOK && optionalAcceptOK) {
		t.Errorf("optional split accept mismatch: diff=%v settlement=%v", diffOK, sd)
	}
	emit3662("ADJ_SPLIT_OPTIONAL_ACCEPT_SETTLE", optionalAcceptOK)

	// --- 可选拒绝：继续 repairing，结算按原报价 20000 + 原物料 5000 + 4000 = 29000 ---
	id2, customer2, staff2 := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "可选拆分拒绝")
	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"adjust_type": "optional", "adjust_note": "更换琴桥",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, customer2, "/user/repair-services/"+id2+"/adjust/decline", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	dd := svcData(t, resp)
	stored = models.RepairRequest{}
	require.NoError(t, f.db.First(&stored, "id = ?", id2).Error)
	declineOK := dd["status"] == "repairing" && dd["action"] == "continue" &&
		stored.Status == models.RepairReqStatusRepairing && stored.QuoteStatus == "declined"

	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/complete", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/dispatch", gin.H{
		"tracking_number": "SF-OPT-SPLIT-D", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd = svcData(t, resp)
	optionalDeclineOK := declineOK && sd["actual_cents"] == float64(29000) &&
		sd["prepaid_cents"] == float64(30000) && sd["refund_cents"] == float64(1000)
	if !optionalDeclineOK {
		t.Errorf("optional split decline settlement wrong: decline=%v data=%v", declineOK, sd)
	}
	emit3662("ADJ_SPLIT_OPTIONAL_DECLINE_ORIGINAL", optionalDeclineOK)
}

func TestRepairService3662_SplitMandatoryAcceptDeclineAndDisplay(t *testing.T) {
	f := setupRepairServiceFixture(t)

	// --- 必选接受：补差 10000，结算 35000 + 4000 = 39000 ---
	id, customer, staff := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "必选拆分接受")
	_, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"incurred_cents": 6000, "adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	assert.Equal(t, float64(10000), svcData(t, resp)["payable_cents"])
	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/adjust/accept", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	svcPay(t, f, id, 10000)

	// 详情字段
	repairMap := get3662Detail(t, f, customer, id)
	detailOK := repairMap["adjust_labor_cents"] == float64(25000) &&
		repairMap["adjust_material_cents"] == float64(10000) &&
		repairMap["adjusted_quote_cents"] == float64(35000)
	emit3662("ADJ_SPLIT_DETAIL_FIELDS", detailOK)

	// 时间线与通知
	var reqRec models.RepairRequestRecord
	require.NoError(t, f.db.Where("repair_request_id = ? AND record_type = ?", id, "adjust_requested").
		Order("created_at DESC").First(&reqRec).Error)
	var notif models.Notification
	require.NoError(t, f.db.Where("ref_id = ? AND action_type = ?", id, "repair_svc_adjust").First(&notif).Error)
	timelineNotifyOK := strings.Contains(reqRec.Comment, "工时费") &&
		strings.Contains(reqRec.Comment, "物料费") &&
		strings.Contains(reqRec.Comment, "新总价") &&
		strings.Contains(reqRec.Comment, "主板损坏") &&
		strings.Contains(notif.Content, "必选加价") &&
		strings.Contains(notif.Content, "工时费") &&
		strings.Contains(notif.Content, "物料费") &&
		strings.Contains(notif.Content, "新总价") &&
		strings.Contains(notif.Content, "主板损坏") &&
		strings.Contains(notif.Content, "终止维修") &&
		strings.Contains(notif.Content, "已产生")
	if !timelineNotifyOK {
		t.Errorf("split timeline/notify missing breakdown: req=%q notif=%q", reqRec.Comment, notif.Content)
	}
	emit3662("ADJ_SPLIT_TIMELINE_NOTIFY", timelineNotifyOK)

	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/complete", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/dispatch", gin.H{
		"tracking_number": "SF-MAN-SPLIT-A", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd := svcData(t, resp)
	mandatoryAcceptOK := sd["actual_cents"] == float64(39000) && sd["prepaid_cents"] == float64(40000) && sd["refund_cents"] == float64(1000)
	if !mandatoryAcceptOK {
		t.Errorf("mandatory split accept settlement wrong: %v", sd)
	}
	emit3662("ADJ_SPLIT_MANDATORY_ACCEPT_SETTLE", mandatoryAcceptOK)

	// --- 必选拒绝：incurred 6000 + 原物料 5000 + 回程 4000 = 15000；退款 15000 ---
	id2, customer2, staff2 := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "必选拆分拒绝")
	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"incurred_cents": 6000, "adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, customer2, "/user/repair-services/"+id2+"/adjust/decline", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	dd := svcData(t, resp)
	declineStopped := dd["status"] == "done_repair" && dd["action"] == "stopped"
	_, resp = svcPost(t, f, staff2, "/repair-services/"+id2+"/dispatch", gin.H{
		"tracking_number": "SF-MAN-SPLIT-D", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd = svcData(t, resp)
	mandatoryDeclineOK := declineStopped && sd["actual_cents"] == float64(15000) &&
		sd["prepaid_cents"] == float64(30000) && sd["refund_cents"] == float64(15000)
	if !mandatoryDeclineOK {
		t.Errorf("mandatory split decline settlement wrong: stopped=%v data=%v", declineStopped, sd)
	}
	emit3662("ADJ_SPLIT_MANDATORY_DECLINE_BASE", mandatoryDeclineOK)
}

func TestRepairService3662_LegacyCompatAndNegative(t *testing.T) {
	f := setupRepairServiceFixture(t)

	// --- 旧 payload（无拆分字段）：补差 30000−20000=10000；结算 30000+原物料5000+4000=39000 ---
	id, customer, staff := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "旧payload兼容")
	_, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 30000, "incurred_cents": 5000,
		"adjust_type": "mandatory", "adjust_note": "主板损坏",
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	payableOK := svcData(t, resp)["payable_cents"] == float64(10000)

	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	legacyShapeOK := stored.AdjustLaborCents == nil && stored.AdjustMaterialCents == nil &&
		stored.AdjustedQuoteCents != nil && *stored.AdjustedQuoteCents == models.Cents(30000)

	_, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/adjust/accept", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	svcPay(t, f, id, 10000)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/complete", nil)
	require.Equal(t, float64(20000), resp["code"], resp)
	_, resp = svcPost(t, f, staff, "/repair-services/"+id+"/dispatch", gin.H{
		"tracking_number": "SF-LEGACY-3662", "logistics_fee_cents": 4000,
	})
	require.Equal(t, float64(20000), resp["code"], resp)
	sd := svcData(t, resp)
	legacyOK := payableOK && legacyShapeOK && sd["actual_cents"] == float64(39000) &&
		sd["prepaid_cents"] == float64(40000) && sd["refund_cents"] == float64(1000)
	if !legacyOK {
		t.Errorf("legacy payload compat failed: payableOk=%v shape=%v data=%v", payableOK, legacyShapeOK, sd)
	}
	emit3662("LEGACY_QUOTE_MATERIAL_COMPAT", legacyOK)

	// 可证伪负例：忽略拆分总价、复用旧公式（adjusted 35000 + 原物料 5000 + legs 4000 = 44000）
	quoteRepair := models.Cents(20000)
	quoteMaterial := models.Cents(5000)
	labor := models.Cents(25000)
	material := models.Cents(10000)
	adjusted := models.Cents(35000)
	splitAccepted := &models.RepairRequest{
		QuoteStatus:         "accepted",
		QuoteRepairCents:    &quoteRepair,
		QuoteMaterialCents:  &quoteMaterial,
		AdjustedQuoteCents:  &adjusted,
		AdjustLaborCents:    &labor,
		AdjustMaterialCents: &material,
	}
	realActual := repairServiceActualCents(splitAccepted, 4000)
	naiveActual := repairServiceRepairOnly(splitAccepted) + repairServiceMaterialCents(splitAccepted) + 4000
	redOK := naiveActual == models.Cents(44000) && realActual == models.Cents(39000) && naiveActual != realActual
	if !redOK {
		t.Errorf("negative red proof failed: naive=%d real=%d", naiveActual, realActual)
	}
	emit3662("SPLIT_NEGATIVE_RED", redOK)
}
