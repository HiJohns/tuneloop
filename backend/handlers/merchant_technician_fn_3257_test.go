package handlers

// #3257 R8（D-12）：迁移后形态的权限面回归 —— 关系角色 `STAFF` + fn 含
// `repair_technician` 的商户级技师，跨网点「接手 / 受理」必须仍放行；跨商户一律拒绝；
// 存量网点技师（`site_members` 行）行为不变。
//
// 复用 #2849 的注册表/夹具（`router2849` / `setupFixture2849` / `seedRepairCase2849`），
// 只把 JWT 换成目标态（role=STAFF + fn 技师）。若谓词仍按关系角色判定，本用例会全红
// （FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW=0）。
//
// 机器可判定 token（scripts/verify-3257.sh r8）：
//
//	FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW=1
//	FN_TECH_TAKEOVER_CROSS_MERCHANT_DENY=1
//	FN_TECH_ACCEPT_CROSS_MERCHANT_DENY=1
//	FN_TECH_LEGACY_SITE_ALLOW=1
//	FN_TECH_MISMATCH=0

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

func TestMerchantTechnicianFn3257(t *testing.T) {
	f := setupFixture2849(t)
	db := f.db

	techRouter := router2849(t, f.merchant, f.merchant, f.techSub, "STAFF", []string{"repair_technician"})
	legacyRouter := router2849(t, f.merchant, f.merchant, f.legacySub, "repair_technician", nil)

	mismatch := 0
	check := func(name string, w *httptest.ResponseRecorder, want int) {
		ok := w.Code == want
		v := 0
		if ok {
			v = 1
		}
		if !ok {
			mismatch++
			t.Errorf("%s: http=%d want=%d body=%s", name, w.Code, want, w.Body.String())
		}
		fmt.Printf("%s=%d\n", name, v)
	}

	// 1) 接管：同商户网点允许 / 他商户网点拒绝。
	_, instID := seedRepairCase2849(t, db, f, f.site)
	check("FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW",
		do2849(techRouter, http.MethodPost, "/repair/"+instID+"/takeover", nil), http.StatusOK)

	_, crossInst := seedRepairCase2849(t, db, f, f.otherSite)
	check("FN_TECH_TAKEOVER_CROSS_MERCHANT_DENY",
		do2849(techRouter, http.MethodPost, "/repair/"+crossInst+"/takeover", nil), http.StatusForbidden)

	// 2) 受理（AcceptRepair）：他商户网点拒绝。
	_, crossAcceptInst := seedRepairCase2849(t, db, f, f.otherSite)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", crossAcceptInst).
		Updates(map[string]interface{}{"repair_status": "repair_completed", "repair_worker_id": nil}).Error)
	check("FN_TECH_ACCEPT_CROSS_MERCHANT_DENY",
		do2849(techRouter, http.MethodPost, "/repair/"+crossAcceptInst+"/accept", nil), http.StatusForbidden)

	// 3) 存量网点技师：报价路径保持可用（不得回归）。
	legacyReq, _ := seedRepairCase2849(t, db, f, f.site)
	check("FN_TECH_LEGACY_SITE_ALLOW",
		do2849(legacyRouter, http.MethodPost, "/repair-requests/"+legacyReq+"/quotes", map[string]interface{}{
			"material_fee": 10, "service_fee": 20, "logistics_fee": 0, "duration": "1d", "comment": "ok",
		}), http.StatusOK)

	fmt.Printf("FN_TECH_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("post-migration technician permission mismatch=%d", mismatch)
	}
}
