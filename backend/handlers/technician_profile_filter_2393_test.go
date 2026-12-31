package handlers

// #2393：GET /api/technician-profiles 的可选 user_id 过滤（成员详情按 user_id 读取历史档案）。
// 覆盖：命中本人档案 / 无档案用户空列表（证明过滤生效）/ 跨租户隔离 / 非法 UUID 400。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestTechnicianProfileFilter2393(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	orgA, tenantA := uuid.NewString(), uuid.NewString()
	orgB, tenantB := uuid.NewString(), uuid.NewString()
	userWithProfile := uuid.NewString()
	userNoProfile := uuid.NewString()
	userOtherTenant := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, orgA, tenantA, orgB, tenantB)

	for _, m := range []models.Merchant{
		{ID: uuid.NewString(), TenantID: tenantA, OrgID: orgA, AdminUID: uuid.NewString(), Name: "M2393-A", Address: "x", ContactName: "c", ContactPhone: "1", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantB, OrgID: orgB, AdminUID: uuid.NewString(), Name: "M2393-B", Address: "x", ContactName: "c", ContactPhone: "1", Status: "active"},
	} {
		require.NoError(t, db.Create(&m).Error)
	}
	for _, u := range []struct{ id, tenant, org string }{
		{userWithProfile, orgA, orgA},
		{userNoProfile, orgA, orgA},
		{userOtherTenant, orgB, orgB},
	} {
		require.NoError(t, db.Create(&models.User{
			ID: u.id, IAMSub: u.id, TenantID: u.tenant, OrgID: u.org,
			Username: "u-" + u.id[:8], Name: "用户" + u.id[:4], Status: "active",
		}).Error)
	}
	require.NoError(t, db.Create(&models.TechnicianProfile{
		UserID: userWithProfile, TenantID: orgA, Bio: "钢琴维修 12 年", Experience: `[{"craft":"钢琴","years":12}]`, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{
		UserID: userOtherTenant, TenantID: orgB, Bio: "其他商户", Experience: `[]`, Status: "active",
	}).Error)

	h := NewTechnicianProfileHandler()
	r := gin.New()
	r.GET("/technician-profiles", h.List)
	actor := testutil.TestActor{TenantID: orgA, OrgID: orgA, UserID: uuid.NewString(), Role: "ADMIN"}

	call := func(userID string) (int, map[string]interface{}) {
		req := httptest.NewRequest(http.MethodGet, "/technician-profiles?user_id="+userID, nil)
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
		var resp map[string]interface{}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		return w.Code, resp
	}
	listOf := func(resp map[string]interface{}) []interface{} {
		data, _ := resp["data"].(map[string]interface{})
		if data == nil {
			return nil
		}
		list, _ := data["list"].([]interface{})
		return list
	}

	code, resp := call(userWithProfile)
	matches := 0
	if code == http.StatusOK {
		list := listOf(resp)
		if len(list) == 1 {
			if row, ok := list[0].(map[string]interface{}); ok && row["user_id"] == userWithProfile {
				matches = 1
			}
		}
	}

	codeNone, respNone := call(userNoProfile)
	emptyWhenNone := 0
	if codeNone == http.StatusOK && len(listOf(respNone)) == 0 {
		emptyWhenNone = 1
	}

	codeOther, respOther := call(userOtherTenant)
	isolatesTenant := 0
	if codeOther == http.StatusOK && len(listOf(respOther)) == 0 {
		isolatesTenant = 1
	}

	codeInvalid, respInvalid := call("not-a-uuid")
	invalid400 := 0
	if codeInvalid == http.StatusBadRequest {
		if v, ok := respInvalid["code"].(float64); ok && int(v) == 40002 {
			invalid400 = 1
		}
	}

	t.Logf("FILTER_MATCHES_OWNER=%d", matches)
	t.Logf("FILTER_EMPTY_WHEN_NONE=%d", emptyWhenNone)
	t.Logf("FILTER_ISOLATES_TENANT=%d", isolatesTenant)
	t.Logf("FILTER_INVALID_USER_ID_400=%d", invalid400)

	assert.Equal(t, 1, matches, "user_id 过滤应返回本人档案（resp=%v）", resp)
	assert.Equal(t, 1, emptyWhenNone, "无档案用户应返回空列表（resp=%v）", respNone)
	assert.Equal(t, 1, isolatesTenant, "跨租户 user_id 不应命中（resp=%v）", respOther)
	assert.Equal(t, 1, invalid400, "非法 UUID 应返回 400/40002（resp=%v）", respInvalid)
}
