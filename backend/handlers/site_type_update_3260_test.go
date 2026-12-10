package handlers

// #3260 R2：PUT /api/merchant/sites/:id 的 sites.type 语义。
//
// 证据行（Accepted Plan R2）：
//   - type 缺省 / 空串 → 不写 type 列，库中原值保留（旧实现会写空串）
//   - 显式 direct → 200
//   - partner / franchise / transit / 中文旧值 → 400/40002，库中值不变
//   - 存量 franchise / transit 显式改成 direct → 400/40002「该网点类型不支持变更」

import (
	"fmt"
	"net/http"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func seedSiteType3260(t *testing.T, tenantID, name, typ string) string {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	siteID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID:       siteID,
		TenantID: tenantID,
		OrgID:    uuid.NewString(),
		Name:     name,
		Type:     typ,
		Status:   "active",
	}).Error)
	return siteID
}

func siteTypeOf3260(t *testing.T, siteID string) string {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	var site models.Site
	require.NoError(t, db.Where("id = ?", siteID).First(&site).Error)
	return site.Type
}

func TestSiteTypeUpdate_3260(t *testing.T) {
	testfixtures.SetupTestDB(t)
	tenantID := uuid.NewString()

	// --- 缺省 type：库中原值（franchise）保留，不得被写成空串 ---
	franchiseOmitID := seedSiteType3260(t, tenantID, "加盟-缺省-3260", services.SiteTypeFranchise)
	r := siteUpdateRouter2457(tenantID, 0)
	code, resp := putSite2457(t, r, franchiseOmitID, `{"name":"加盟-缺省-3260","address":"A"}`, "")
	require.Equal(t, http.StatusOK, code, "%v", resp)
	omitKept := 0
	if siteTypeOf3260(t, franchiseOmitID) == services.SiteTypeFranchise {
		omitKept = 1
	}

	// --- 空串 type：等价缺省，原值保留 ---
	franchiseEmptyID := seedSiteType3260(t, tenantID, "加盟-空串-3260", services.SiteTypeFranchise)
	code, resp = putSite2457(t, r, franchiseEmptyID, `{"name":"加盟-空串-3260","type":""}`, "")
	require.Equal(t, http.StatusOK, code, "%v", resp)
	emptyKept := 0
	if siteTypeOf3260(t, franchiseEmptyID) == services.SiteTypeFranchise {
		emptyKept = 1
	}

	// --- 显式 direct（存量 direct）：200 ---
	directID := seedSiteType3260(t, tenantID, "直营-显式-3260", services.SiteTypeDirect)
	code, resp = putSite2457(t, r, directID, `{"name":"直营-显式-3260","type":"direct"}`, "")
	explicitStatus := code
	require.Equal(t, http.StatusOK, code, "%v", resp)

	// --- 非法取值：4 种，全部 400/40002，库中值保持 direct ---
	rejectCases := 0
	rejectStatus := 400
	rejectCode := 40002
	rejectRowsUnchanged := 1
	for i, typ := range []string{"partner", "franchise", "transit", "直营店"} {
		id := seedSiteType3260(t, tenantID, fmt.Sprintf("非法-%d-3260", i), services.SiteTypeDirect)
		body := fmt.Sprintf(`{"name":"非法-%d-3260","type":"%s"}`, i, typ)
		c, rp := putSite2457(t, r, id, body, "")
		if c != http.StatusBadRequest {
			rejectStatus = 0
		}
		if respCode3260(t, rp) != 40002 {
			rejectCode = 0
		}
		if siteTypeOf3260(t, id) != services.SiteTypeDirect {
			rejectRowsUnchanged = 0
		}
		require.Equal(t, http.StatusBadRequest, c, "type=%s resp=%v", typ, rp)
		rejectCases++
	}
	if rejectRowsUnchanged != 1 {
		rejectCode = 0
	}

	// --- 存量 franchise 降级为 direct：400，库中值不变 ---
	franchiseDowngradeID := seedSiteType3260(t, tenantID, "加盟-降级-3260", services.SiteTypeFranchise)
	code, resp = putSite2457(t, r, franchiseDowngradeID, `{"name":"加盟-降级-3260","type":"direct"}`, "")
	require.Equal(t, http.StatusBadRequest, code, "%v", resp)
	require.Equal(t, services.MsgSiteTypeImmutable, respMessage3260(t, resp))
	franchiseUnchanged := 0
	if siteTypeOf3260(t, franchiseDowngradeID) == services.SiteTypeFranchise {
		franchiseUnchanged = 1
	}

	// --- 存量 transit 降级为 direct：400 ---
	transitID := seedSiteType3260(t, tenantID, "中转-降级-3260", services.SiteTypeTransit)
	code, resp = putSite2457(t, r, transitID, `{"name":"中转-降级-3260","type":"direct"}`, "")
	transitDowngrade := code
	require.Equal(t, http.StatusBadRequest, code, "%v", resp)
	if siteTypeOf3260(t, transitID) != services.SiteTypeTransit {
		franchiseUnchanged = 0
	}

	fmt.Printf("UPDATE_OMIT_TYPE_KEPT=%d\n", omitKept)
	fmt.Printf("UPDATE_EMPTY_TYPE_KEPT=%d\n", emptyKept)
	fmt.Printf("UPDATE_EXPLICIT_DIRECT_STATUS=%d\n", explicitStatus)
	fmt.Printf("UPDATE_REJECT_CASES=%d\n", rejectCases)
	fmt.Printf("UPDATE_REJECT_STATUS=%d\n", rejectStatus)
	fmt.Printf("UPDATE_REJECT_CODE=%d\n", rejectCode)
	fmt.Printf("UPDATE_TRANSIT_NO_DOWNGRADE=%d\n", transitDowngrade)
	fmt.Printf("UPDATE_TYPE_UNCHANGED=%d\n", franchiseUnchanged)
}
