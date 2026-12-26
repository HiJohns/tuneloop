package handlers

// #3728：维修师可见返程地址与顾客手机号（列表回填 customer_phone / 详情守卫 / 地址簿同源）。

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
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func bit3728(b bool) int {
	if b {
		return 1
	}
	return 0
}

func svcGet3728(t *testing.T, f svcFixture, actor testutil.TestActor, path string) (int, map[string]interface{}, string) {
	t.Helper()
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	req = req.WithContext(actor.InjectContext(req.Context()))
	f.router.ServeHTTP(w, req)
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp, w.Body.String()
}

func svcListRows3728(t *testing.T, f svcFixture, actor testutil.TestActor, path string) (int, []map[string]interface{}) {
	t.Helper()
	code, resp, raw := svcGet3728(t, f, actor, path)
	if code != http.StatusOK {
		return code, nil
	}
	data, _ := resp["data"].(map[string]interface{})
	rawList, _ := data["list"].([]interface{})
	rows := make([]map[string]interface{}, 0, len(rawList))
	for _, item := range rawList {
		if m, ok := item.(map[string]interface{}); ok {
			rows = append(rows, m)
		}
	}
	_ = raw
	return code, rows
}

func rowByID3728(rows []map[string]interface{}, id string) map[string]interface{} {
	for _, r := range rows {
		if r["id"] == id {
			return r
		}
	}
	return nil
}

func Test_ZZZZ_TestRepairService3728_TechnicianContactVisibility(t *testing.T) {
	f := setupRepairServiceFixture(t)
	customer := testutil.MakeCustomer("", f.customerSub)
	const (
		customerPhone   = "13900003728"
		addressSnapshot = "上海市徐汇区返程地址 3728"
	)

	// 顾客手机号（users.phone）
	require.NoError(t, f.db.Model(&models.User{}).
		Where("id = ?", f.customerID).Update("phone", customerPhone).Error)

	// 第二维修师（同商户）用于「服务单 B 指派他人」与「未指派维修师」负例
	otherTechID := uuid.New().String()
	require.NoError(t, f.db.Create(&models.User{
		ID: otherTechID, IAMSub: otherTechID, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "tech-" + otherTechID[:8], Name: "第二维修师", Status: "active",
	}).Error)
	require.NoError(t, f.db.Create(&models.TechnicianProfile{
		UserID: otherTechID, TenantID: f.tenantID,
		Photo: "p2.jpg", Bio: "钢琴调律", Experience: `[{"craft":"钢琴","years":5}]`, Status: "active",
	}).Error)
	require.NoError(t, f.db.Create(&models.SiteMember{
		TenantID: f.tenantID, SiteID: f.siteID, UserID: otherTechID, Role: "repair_technician", Status: "active",
	}).Error)

	// 服务单 A（指派给 f.techID）与 B（指派给 otherTechID）
	codeA, respA := svcPost(t, f, customer, "/user/repair-services", gin.H{
		"description": "服务单 A", "technician_id": f.techID, "return_address": addressSnapshot,
	})
	require.Equal(t, http.StatusOK, codeA, respA)
	require.Equal(t, float64(20000), respA["code"], respA)
	idA := svcData(t, respA)["id"].(string)
	require.NoError(t, f.db.Model(&models.RepairRequest{}).Where("id = ?", idA).
		Update("technician_id", f.techID).Error)

	codeB, respB := svcPost(t, f, customer, "/user/repair-services", gin.H{
		"description": "服务单 B", "technician_id": otherTechID, "return_address": "上海市浦东新区返程地址 3728B",
	})
	require.Equal(t, http.StatusOK, codeB, respB)
	require.Equal(t, float64(20000), respB["code"], respB)
	idB := svcData(t, respB)["id"].(string)
	require.NoError(t, f.db.Model(&models.RepairRequest{}).Where("id = ?", idB).
		Update("technician_id", otherTechID).Error)

	assignedTech := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.techID, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}
	merchantStaff := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.otherStaffSub, Role: "STAFF", FunctionalRoles: []string{"merchant_staff"}}
	unrelatedTech := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: otherTechID, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}

	// 1) 指派维修师详情：return_address + customer.phone
	code, resp, _ := svcGet3728(t, f, assignedTech, "/user/repair-services/"+idA)
	require.Equal(t, http.StatusOK, code, resp)
	data := svcData(t, resp)
	rr, _ := data["repair"].(map[string]interface{})
	cust, _ := data["customer"].(map[string]interface{})
	techDetailAddress := rr != nil && rr["return_address"] == addressSnapshot
	techDetailPhoneInitial := cust != nil && cust["phone"] == customerPhone
	require.True(t, techDetailAddress, "detail repair.return_address got %v", rr)
	require.True(t, techDetailPhoneInitial, "detail customer.phone got %v", cust)

	// 2) 同商户员工按既有守卫可见手机号
	code, resp, _ = svcGet3728(t, f, merchantStaff, "/user/repair-services/"+idA)
	require.Equal(t, http.StatusOK, code, resp)
	mcust, _ := svcData(t, resp)["customer"].(map[string]interface{})
	merchantStaffPhone := mcust != nil && mcust["phone"] == customerPhone

	// 3) 同商户未指派维修师：详情 403 且响应不含手机号
	code, _, rawDenied := svcGet3728(t, f, unrelatedTech, "/user/repair-services/"+idA)
	unrelatedDenied := code == http.StatusForbidden
	unrelatedNoPhone := !strings.Contains(rawDenied, customerPhone)

	// 4) 指派维修师 scope=mine 列表：仅本人单，行含 customer_phone / return_address
	code, rows := svcListRows3728(t, f, assignedTech, "/repair-services?scope=mine")
	require.Equal(t, http.StatusOK, code)
	rowA := rowByID3728(rows, idA)
	listMineAddress := rowA != nil && rowA["return_address"] == addressSnapshot
	listMinePhoneInitial := rowA != nil && rowA["customer_phone"] == customerPhone
	listMineScopeOnly := len(rows) == 1 && rowA != nil && rowByID3728(rows, idB) == nil

	// 5) 未指派维修师 scope=mine 列表不含 A
	code, otherRows := svcListRows3728(t, f, unrelatedTech, "/repair-services?scope=mine")
	require.Equal(t, http.StatusOK, code)
	unrelatedListAbsent := rowByID3728(otherRows, idA) == nil

	// 6) 地址簿同源复核：默认 UserAddress phone 非空时覆盖，详情与列表同值
	require.NoError(t, f.db.Create(&models.UserAddress{
		UserID: f.customerID, RecipientName: "顾客", Phone: "13900003999",
		Province: "上海市", City: "黄浦区", Detail: "地址簿 1 号", IsDefault: true,
	}).Error)
	code, resp, _ = svcGet3728(t, f, assignedTech, "/user/repair-services/"+idA)
	require.Equal(t, http.StatusOK, code, resp)
	cust2, _ := svcData(t, resp)["customer"].(map[string]interface{})
	techDetailPhoneAfter := cust2 != nil && cust2["phone"] == "13900003999"

	code, rows = svcListRows3728(t, f, assignedTech, "/repair-services?scope=mine")
	require.Equal(t, http.StatusOK, code)
	rowA2 := rowByID3728(rows, idA)
	listMinePhoneAfter := rowA2 != nil && rowA2["customer_phone"] == "13900003999"

	techDetailPhone := techDetailPhoneInitial && techDetailPhoneAfter
	listMinePhone := listMinePhoneInitial && listMinePhoneAfter

	fmt.Printf("TECH_DETAIL_ADDRESS=%d\n", bit3728(techDetailAddress))
	fmt.Printf("TECH_DETAIL_PHONE=%d\n", bit3728(techDetailPhone))
	fmt.Printf("MERCHANT_STAFF_DETAIL_PHONE=%d\n", bit3728(merchantStaffPhone))
	fmt.Printf("LIST_MINE_PHONE=%d\n", bit3728(listMinePhone))
	fmt.Printf("LIST_MINE_ADDRESS=%d\n", bit3728(listMineAddress))
	fmt.Printf("LIST_MINE_SCOPE_ONLY=%d\n", bit3728(listMineScopeOnly))
	fmt.Printf("NEGATIVE_UNRELATED_TECH_DENIED=%d\n", bit3728(unrelatedDenied))
	fmt.Printf("NEGATIVE_UNRELATED_TECH_NO_PHONE=%d\n", bit3728(unrelatedNoPhone))
	fmt.Printf("NEGATIVE_UNRELATED_LIST_ABSENT=%d\n", bit3728(unrelatedListAbsent))
}
