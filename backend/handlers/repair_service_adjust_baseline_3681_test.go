package handlers

import (
	"fmt"
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #3681：加价表单全量口径 + 新总价不低于当前有效基准 + 已接受加价后禁止再次 adjust。

func emit3681(name string, v bool) {
	if v {
		fmt.Printf("%s=1\n", name)
	} else {
		fmt.Printf("%s=0\n", name)
	}
}

func TestRepairService3681_LowerBoundValidation(t *testing.T) {
	f := setupRepairServiceFixture(t)
	id, _, staff := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "加价基准下限")

	// 初始报价已接受：quote_status=accepted 但 adjusted_quote_cents=NULL（不误封首轮加价）。
	initial := get3662Detail(t, f, testutil.MakeCustomer("", f.customerSub), id)
	initialAccepted := initial["quote_status"] == "accepted" && initial["adjusted_quote_cents"] == nil

	postAdjust := func(body gin.H) (int, map[string]interface{}) {
		return svcPost(t, f, staff, "/repair-services/"+id+"/adjust", body)
	}
	msgOf := func(resp map[string]interface{}) string { return fmt.Sprint(resp["message"]) }
	assertUnchanged := func(label string) {
		var rr models.RepairRequest
		require.NoError(t, f.db.First(&rr, "id = ?", id).Error)
		assert.Equal(t, models.RepairReqStatusRepairing, rr.Status, label+": status must stay repairing")
		assert.Equal(t, "", rr.AdjustType, label+": adjust_type must not persist")
		assert.Nil(t, rr.AdjustedQuoteCents, label+": adjusted_quote_cents must not persist")
		assert.Nil(t, rr.AdjustLaborCents, label+": adjust_labor_cents must not persist")
		assert.Nil(t, rr.AdjustMaterialCents, label+": adjust_material_cents must not persist")
	}

	// 拆分低于基准：15000 + 6000 = 21000 < 23000 → 40002 且 DB 零写入。
	httpCode, resp := postAdjust(gin.H{
		"new_quote_cents": 21000, "adjust_labor_cents": 15000, "adjust_material_cents": 6000,
		"adjust_type": "optional", "adjust_note": "低于基准",
	})
	belowOK := httpCode == http.StatusBadRequest && resp["code"] == float64(40002) &&
		strings.Contains(msgOf(resp), "新总价不能低于原报价合计（¥280.00）")
	assertUnchanged("split below baseline")
	emit3681("ADJ_BASELINE_BELOW_REJECTED", belowOK)

	// 可证伪负例：只比原修理费的 naive 校验会放过 21000，而真实 Adjust 已拒绝（两者不一致）。
	naiveOnlyCheckRepair := int64(21000) >= int64(20000)
	emit3681("ADJ_BASELINE_NEGATIVE_RED", naiveOnlyCheckRepair && belowOK)

	// 旧 payload 低于基准：19000 + 原物料 3000 = 22000 < 23000 → 40002 且 DB 零写入。
	httpCode, resp = postAdjust(gin.H{
		"new_quote_cents": 19000, "incurred_cents": 1000,
		"adjust_type": "mandatory", "adjust_note": "旧 payload 低于基准",
	})
	legacyOK := httpCode == http.StatusBadRequest && resp["code"] == float64(40002) &&
		strings.Contains(msgOf(resp), "新总价不能低于原报价合计（¥280.00）")
	assertUnchanged("legacy below baseline")
	emit3681("ADJ_LEGACY_BELOW_BASELINE_REJECTED", legacyOK)

	// 等于基准：20000 + 3000 = 23000 允许，payable=0。
	httpCode, resp = postAdjust(gin.H{
		"new_quote_cents": 23000, "adjust_labor_cents": 20000, "adjust_material_cents": 3000,
		"adjust_type": "optional", "adjust_note": "等于基准",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	d := svcData(t, resp)
	equalOK := d["payable_cents"] == float64(0) && d["status"] == models.RepairReqStatusAdjustPending
	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	equalOK = equalOK && stored.Status == models.RepairReqStatusAdjustPending
	emit3681("ADJ_BASELINE_EQUAL_ALLOWED", equalOK)
	emit3681("ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED", initialAccepted && equalOK)
}

func TestRepairService3681_ItemBelowBaseAllowedAndRetryAfterDecline(t *testing.T) {
	f := setupRepairServiceFixture(t)
	id, customer, staff := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "单项低于基准与拒绝重试")

	// 单项低于原报价但总价不低于：18000 + 6000 = 24000 ≥ 23000，payable=1000。
	httpCode, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 24000, "adjust_labor_cents": 18000, "adjust_material_cents": 6000,
		"adjust_type": "optional", "adjust_note": "内部结构调整",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	d := svcData(t, resp)
	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	itemOK := d["payable_cents"] == float64(1000) &&
		stored.Status == models.RepairReqStatusAdjustPending &&
		stored.AdjustLaborCents != nil && *stored.AdjustLaborCents == models.Cents(18000) &&
		stored.AdjustMaterialCents != nil && *stored.AdjustMaterialCents == models.Cents(6000)
	emit3681("ADJ_ITEM_BELOW_TOTAL_ALLOWED", itemOK)

	// 用户拒绝可选增项 → 回到 repairing，quote_status=declined，可再次发起加价。
	httpCode, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/adjust/decline", nil)
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	dd := svcData(t, resp)
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	declinedOK := dd["status"] == "repairing" && dd["action"] == "continue" &&
		stored.Status == models.RepairReqStatusRepairing && stored.QuoteStatus == "declined"

	// 再次发起：基准仍为原报价 23000；20000 + 4000 = 24000 ≥ 23000 允许。
	httpCode, resp = svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 24000, "adjust_labor_cents": 20000, "adjust_material_cents": 4000,
		"adjust_type": "optional", "adjust_note": "拒绝后重试",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	retryOK := declinedOK &&
		stored.Status == models.RepairReqStatusAdjustPending &&
		stored.QuoteStatus == "pending"
	emit3681("ADJ_RETRY_AFTER_OPTIONAL_DECLINE_ALLOWED", retryOK)
}

func TestRepairService3681_SecondAdjustAfterAcceptedRejected(t *testing.T) {
	f := setupRepairServiceFixture(t)
	id, customer, staff := setup3662RepairingOrder(t, f, 20000, 3000, 5000, "已接受加价后再次加价")

	// 首次 optional 拆分：25000 + 10000 = 35000，payable = 35000 − 23000 = 12000。
	httpCode, resp := svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 35000, "adjust_labor_cents": 25000, "adjust_material_cents": 10000,
		"adjust_type": "optional", "adjust_note": "首次加价",
	})
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	require.Equal(t, float64(12000), svcData(t, resp)["payable_cents"])

	httpCode, resp = svcPost(t, f, customer, "/user/repair-services/"+id+"/adjust/accept", nil)
	require.Equal(t, http.StatusOK, httpCode, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	require.Equal(t, float64(12000), svcData(t, resp)["payable_cents"])
	svcPay(t, f, id, 12000)

	var stored models.RepairRequest
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	require.Equal(t, models.RepairReqStatusRepairing, stored.Status)
	require.Equal(t, "accepted", stored.QuoteStatus)
	require.NotNil(t, stored.AdjustLaborCents)
	require.NotNil(t, stored.AdjustMaterialCents)
	require.NotNil(t, stored.AdjustedQuoteCents)
	require.Equal(t, models.Cents(25000), *stored.AdjustLaborCents)
	require.Equal(t, models.Cents(10000), *stored.AdjustMaterialCents)
	require.Equal(t, models.Cents(35000), *stored.AdjustedQuoteCents)

	// 再次 adjust → 409/40900，DB 保持首次 accepted 值不变。
	httpCode, resp = svcPost(t, f, staff, "/repair-services/"+id+"/adjust", gin.H{
		"new_quote_cents": 36000, "adjust_labor_cents": 26000, "adjust_material_cents": 10000,
		"adjust_type": "optional", "adjust_note": "第二次加价",
	})
	secondOK := httpCode == http.StatusConflict && resp["code"] == float64(40900) &&
		strings.Contains(fmt.Sprint(resp["message"]), "已接受过加价")
	require.NoError(t, f.db.First(&stored, "id = ?", id).Error)
	secondOK = secondOK &&
		stored.Status == models.RepairReqStatusRepairing &&
		stored.QuoteStatus == "accepted" &&
		stored.AdjustLaborCents != nil && *stored.AdjustLaborCents == models.Cents(25000) &&
		stored.AdjustMaterialCents != nil && *stored.AdjustMaterialCents == models.Cents(10000) &&
		stored.AdjustedQuoteCents != nil && *stored.AdjustedQuoteCents == models.Cents(35000)
	emit3681("ADJ_SECOND_AFTER_ACCEPT_REJECTED", secondOK)
}
