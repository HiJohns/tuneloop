package handlers

import (
	"fmt"
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
)

// #3720：维修服务加价支持修改物流费（adjust_logistics_cents）。

func emit3720(name string, v bool) {
	if v {
		fmt.Printf("%s=1\n", name)
	} else {
		fmt.Printf("%s=0\n", name)
	}
}

func TestRepairService3720_AdditionalLogisticsPersistAcceptAndSettle(t *testing.T) {
	f := setupRepairServiceFixture(t)
	id, customer, staff := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "加价物流费持久化")

	// 原全量合计 28000（初始已付 28000）；拆分 optional：工时 25000 + 物料 10000 + 物流 8000 → 全量 43000。
	httpCode, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"adjust_logistics_cents": 8000,
		"adjust_type":            "optional", "adjust_note": "调整物流费",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	d := svcData(t, resp)
	require.Equal(t, float64(15000), d["payable_cents"], d)
	require.Equal(t, float64(8000), d["adjust_logistics_cents"], d)
	require.Equal(t, float64(43000), d["new_total_cents"], d)

	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	require.NotNil(t, stored.AdjustLogisticsCents)
	require.Equal(t, models.Cents(8000), *stored.AdjustLogisticsCents)
	require.Equal(t, models.RepairReqStatusAdjustPending, stored.Status)
	require.NotNil(t, stored.AdjustedQuoteCents)
	require.Equal(t, models.Cents(35000), *stored.AdjustedQuoteCents)

	detail := get3662Detail(t, f, customer, id)
	detailOK := detail["adjust_logistics_cents"] == float64(8000) &&
		detail["adjusted_quote_cents"] == float64(35000)
	persistOK := detailOK &&
		d["payable_cents"] == float64(15000) &&
		d["new_total_cents"] == float64(43000) &&
		stored.AdjustLogisticsCents != nil && *stored.AdjustLogisticsCents == models.Cents(8000)
	emit3720("ADJ_LOGISTICS_PERSIST_PAYABLE", persistOK)
	require.True(t, persistOK, "detail=%v data=%v", detail, d)

	// 时间线与通知含「新物流费」/「物流费」与全量新总价 430.00。
	var reqRec models.RepairRequestRecord
	require.NoError(t, f.db.Where("repair_request_id = ? AND record_type = ?", id, "adjust_requested").
		Order("created_at DESC").First(&reqRec).Error)
	var notif models.Notification
	require.NoError(t, f.db.Where("ref_id = ? AND action_type = ?", id, "repair_svc_adjust").First(&notif).Error)
	timelineNotifyOK := strings.Contains(reqRec.Comment, "新物流费") &&
		strings.Contains(reqRec.Comment, "430.00") &&
		strings.Contains(notif.Content, "物流费") &&
		strings.Contains(notif.Content, "新总价") &&
		strings.Contains(notif.Content, "430.00")
	if !timelineNotifyOK {
		t.Errorf("timeline/notify missing logistics breakdown: req=%q notif=%q", reqRec.Comment, notif.Content)
	}
	emit3720("ADJ_LOGISTICS_TIMELINE_NOTIFY", timelineNotifyOK)

	// 接受 → 补差 15000 → 支付 → 完工 → 发回实填物流 8000 → actual=prepaid=43000 无退补。
	httpCode, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/adjust/accept", nil)
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(15000), svcData(t, resp)["payable_cents"])
	svcPay(t, f, id, 15000)
	httpCode, resp = svcCompleteWithPhotos(t, f, staff, id)
	require.Equal(t, http.StatusOK, httpCode, resp)
	httpCode, resp = svcPost(t, f, staff, "/repair-services/"+id+"/dispatch", gin.H{
		"tracking_number": "SF-3720-A", "logistics_fee_cents": 8000,
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	sd := svcData(t, resp)
	acceptOK := sd["actual_cents"] == float64(43000) &&
		sd["prepaid_cents"] == float64(43000) &&
		sd["refund_cents"] == nil && sd["shortfall_cents"] == nil
	if !acceptOK {
		t.Errorf("accept settlement mismatch: %v", sd)
	}
	emit3720("ADJ_LOGISTICS_ACCEPT_SETTLE_MATCH", acceptOK)
}

func TestRepairService3720_LogisticsOnlyDiffAndBounds(t *testing.T) {
	f := setupRepairServiceFixture(t)

	assertUnchanged := func(id, label string) {
		var rr models.RepairRequest
		require.NoError(t, f.db.First(&rr, "id = ?", id).Error)
		require.Equal(t, models.RepairReqStatusRepairing, rr.Status, label+": status must stay repairing")
		require.Equal(t, "", rr.AdjustType, label+": adjust_type must not persist")
		require.Nil(t, rr.AdjustedQuoteCents, label+": adjusted_quote_cents must not persist")
		require.Nil(t, rr.AdjustLogisticsCents, label+": adjust_logistics_cents must not persist")
	}

	// --- 仅调整物流费：20000/3000/9000，全量 32000 vs 原 28000 → payable 4000 ---
	idOnly, _, staffOnly := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "仅调整物流费")
	httpCode, resp := svcPost(t, f, staffOnly, "/repair-services/"+idOnly+"/adjust", gin.H{
		"new_quote_cents": 23000, "adjust_labor_cents": 20000, "adjust_material_cents": 3000,
		"adjust_logistics_cents": 9000,
		"adjust_type":            "optional", "adjust_note": "仅调整物流费",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", idOnly).Error)
	onlyOK := svcData(t, resp)["payable_cents"] == float64(4000) &&
		stored.AdjustLogisticsCents != nil && *stored.AdjustLogisticsCents == models.Cents(9000)
	if !onlyOK {
		t.Errorf("logistics-only diff mismatch: resp=%v stored=%+v", resp, stored)
	}
	emit3720("ADJ_LOGISTICS_ONLY_DIFF", onlyOK)

	// --- 低于全量基准：23000 + 2000 = 25000 < 28000 → 40002，DB 零写入 ---
	idLow, _, staffLow := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "物流低于基准")
	httpCode, resp = svcPost(t, f, staffLow, "/repair-services/"+idLow+"/adjust", gin.H{
		"new_quote_cents": 23000, "adjust_labor_cents": 20000, "adjust_material_cents": 3000,
		"adjust_logistics_cents": 2000,
		"adjust_type":            "optional", "adjust_note": "物流偏低",
	})
	lowOK := httpCode == http.StatusBadRequest && resp["code"] == float64(40002) &&
		strings.Contains(fmt.Sprint(resp["message"]), "新总价不能低于原报价合计（¥280.00）")
	assertUnchanged(idLow, "below full baseline")
	emit3720("ADJ_LOGISTICS_BELOW_BASELINE_REJECTED", lowOK)

	// 可证伪负例：只比修理费+物料费的 naive 校验会放过 25000（23000+3000 >= 20000+3000 为 true）。
	naiveCheckPasses := int64(23000) >= int64(20000+3000)
	emit3720("ADJ_LOGISTICS_NEGATIVE_RED", naiveCheckPasses && lowOK)
}

func TestRepairService3720_NegativeLogisticsAndEqualBaseline(t *testing.T) {
	f := setupRepairServiceFixture(t)

	assertUnchanged := func(id, label string) {
		var rr models.RepairRequest
		require.NoError(t, f.db.First(&rr, "id = ?", id).Error)
		require.Equal(t, models.RepairReqStatusRepairing, rr.Status, label+": status must stay repairing")
		require.Equal(t, "", rr.AdjustType, label+": adjust_type must not persist")
		require.Nil(t, rr.AdjustedQuoteCents, label+": adjusted_quote_cents must not persist")
		require.Nil(t, rr.AdjustLogisticsCents, label+": adjust_logistics_cents must not persist")
	}

	// --- 负物流费 → 40002「物流费不能为负」，DB 零写入 ---
	idNeg, _, staffNeg := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "负物流费")
	httpCode, resp := svcPost(t, f, staffNeg, "/repair-services/"+idNeg+"/adjust", gin.H{
		"new_quote_cents": 23000, "adjust_labor_cents": 20000, "adjust_material_cents": 3000,
		"adjust_logistics_cents": -1,
		"adjust_type":            "optional", "adjust_note": "负物流",
	})
	negOK := httpCode == http.StatusBadRequest && resp["code"] == float64(40002) &&
		strings.Contains(fmt.Sprint(resp["message"]), "物流费不能为负")
	assertUnchanged(idNeg, "negative logistics")
	emit3720("ADJ_LOGISTICS_NEGATIVE_VALUE_REJECTED", negOK)

	// --- 等于全量基准：23000 + 5000 = 28000 == 28000 → 允许，payable 0 ---
	idEq, _, staffEq := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "等于全量基准")
	httpCode, resp = svcPost(t, f, staffEq, "/repair-services/"+idEq+"/adjust", gin.H{
		"new_quote_cents": 23000, "adjust_labor_cents": 20000, "adjust_material_cents": 3000,
		"adjust_logistics_cents": 5000,
		"adjust_type":            "optional", "adjust_note": "等于基准",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", idEq).Error)
	eqOK := svcData(t, resp)["payable_cents"] == float64(0) &&
		stored.AdjustLogisticsCents != nil && *stored.AdjustLogisticsCents == models.Cents(5000)
	if !eqOK {
		t.Errorf("equal baseline should be allowed with payable 0: resp=%v stored=%+v", resp, stored)
	}
	emit3720("ADJ_LOGISTICS_EQUAL_BASELINE_ALLOWED", eqOK)
}

func TestRepairService3720_LegacyFallbackAndDeclineSettlement(t *testing.T) {
	f := setupRepairServiceFixture(t)

	// --- 拆分请求未传 adjust_logistics_cents → 落库 NULL，回落 quote_logistics_cents=5000 → payable 12000 ---
	idLegacy, _, staffLegacy := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "未传物流费回落")
	httpCode, resp := svcPost(t, f, staffLegacy, "/repair-services/"+idLegacy+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"adjust_type": "optional", "adjust_note": "未传物流字段",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", idLegacy).Error)
	legacyOK := svcData(t, resp)["payable_cents"] == float64(12000) &&
		stored.AdjustLogisticsCents == nil
	if !legacyOK {
		t.Errorf("legacy fallback mismatch: resp=%v adjust_logistics=%v", resp, stored.AdjustLogisticsCents)
	}
	emit3720("ADJ_LOGISTICS_LEGACY_FALLBACK", legacyOK)

	// --- 旧 payload（非拆分）显式传入 adjust_logistics_cents → 落库非 NULL、两拆分列 NULL；全量=22000+3000+9000=34000 → payable 6000 ---
	idExplicit, _, staffExplicit := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "旧 payload 显式物流")
	httpCode, resp = svcPost(t, f, staffExplicit, "/repair-services/"+idExplicit+"/adjust", gin.H{
		"new_quote_cents": 22000, "adjust_logistics_cents": 9000,
		"adjust_type": "optional", "adjust_note": "旧 payload 显式物流",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	var storedExplicit models.RepairRequest
	require.NoError(t, f.db.First(&storedExplicit, "id = ?", idExplicit).Error)
	explicitOK := svcData(t, resp)["payable_cents"] == float64(6000) &&
		storedExplicit.AdjustLogisticsCents != nil && *storedExplicit.AdjustLogisticsCents == models.Cents(9000) &&
		storedExplicit.AdjustLaborCents == nil && storedExplicit.AdjustMaterialCents == nil &&
		storedExplicit.AdjustedQuoteCents != nil && *storedExplicit.AdjustedQuoteCents == models.Cents(22000)
	if !explicitOK {
		t.Errorf("legacy explicit logistics mismatch: resp=%v stored=%+v", resp, storedExplicit)
	}
	emit3720("ADJ_LOGISTICS_LEGACY_EXPLICIT_PERSIST", explicitOK)

	// --- 可选拒绝（含新物流费 8000）：不收取调整后物流费；actual=20000+5000+4000=29000，prepaid=30000，refund=1000 ---
	idOpt, customerOpt, staffOpt := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "可选拒绝含物流费")
	httpCode, resp = svcPost(t, f, staffOpt, "/repair-services/"+idOpt+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"adjust_logistics_cents": 8000,
		"adjust_type":            "optional", "adjust_note": "可选调整物流",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(13000), svcData(t, resp)["payable_cents"])
	httpCode, resp = svcPost(t, f, customerOpt, "/user/repair-services/"+idOpt+"/adjust/decline", nil)
	require.Equal(t, http.StatusOK, httpCode, resp)
	dd := svcData(t, resp)
	require.Equal(t, "repairing", dd["status"])
	require.Equal(t, "continue", dd["action"])
	httpCode, resp = svcCompleteWithPhotos(t, f, staffOpt, idOpt)
	require.Equal(t, http.StatusOK, httpCode, resp)
	httpCode, resp = svcPost(t, f, staffOpt, "/repair-services/"+idOpt+"/dispatch", gin.H{
		"tracking_number": "SF-3720-OPT-D", "logistics_fee_cents": 4000,
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	sd := svcData(t, resp)
	optOK := sd["actual_cents"] == float64(29000) &&
		sd["prepaid_cents"] == float64(30000) &&
		sd["refund_cents"] == float64(1000)
	if !optOK {
		t.Errorf("optional decline settlement wrong: %v", sd)
	}
	emit3720("ADJ_LOGISTICS_OPTIONAL_DECLINE_SETTLE", optOK)

	// --- 必选拒绝（含新物流费 8000）：actual=6000+5000+4000=15000，prepaid=30000，refund=15000 ---
	idMan, customerMan, staffMan := setup3662RepairingOrder(t, f, 20000, 5000, 5000, "必选拒绝含物流费")
	httpCode, resp = svcPost(t, f, staffMan, "/repair-services/"+idMan+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"adjust_logistics_cents": 8000, "incurred_cents": 6000,
		"adjust_type": "mandatory", "adjust_note": "必选调整物流",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(13000), svcData(t, resp)["payable_cents"])
	httpCode, resp = svcPost(t, f, customerMan, "/user/repair-services/"+idMan+"/adjust/decline", nil)
	require.Equal(t, http.StatusOK, httpCode, resp)
	dd = svcData(t, resp)
	require.Equal(t, "done_repair", dd["status"])
	require.Equal(t, "stopped", dd["action"])
	httpCode, resp = svcPost(t, f, staffMan, "/repair-services/"+idMan+"/dispatch", gin.H{
		"tracking_number": "SF-3720-MAN-D", "logistics_fee_cents": 4000,
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	sd = svcData(t, resp)
	manOK := sd["actual_cents"] == float64(15000) &&
		sd["prepaid_cents"] == float64(30000) &&
		sd["refund_cents"] == float64(15000)
	if !manOK {
		t.Errorf("mandatory decline settlement wrong: %v", sd)
	}
	emit3720("ADJ_LOGISTICS_MANDATORY_DECLINE_SETTLE", manOK)
}
