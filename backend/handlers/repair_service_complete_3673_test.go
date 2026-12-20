package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #3673：维修服务完成修理必须拍照留痕（≥1、≤9），照片写入 repair_completed
// 时间线并与状态更新同事务；无照片/空/超限返回 40002 且状态不变；历史无照片可读。

func emit3673(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("%s=%d", name, v)
}

func setup3673RepairingOrder(t *testing.T, f svcFixture) models.RepairRequest {
	t.Helper()
	id, _, _ := setup3622RepairingOrder(t, f, 20000, 5000, "3673 完成拍照")
	var rr models.RepairRequest
	require.NoError(t, f.db.Where("id = ?", id).First(&rr).Error)
	return rr
}

func svcGet3673(t *testing.T, f svcFixture, actor testutil.TestActor, path string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	w := httptest.NewRecorder()
	f.router.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func TestComplete3673_RequiresPhotos(t *testing.T) {
	f := setupRepairServiceFixture(t)
	rr := setup3673RepairingOrder(t, f)
	staff := testutil.MakeSiteMember(f.tenantID, f.siteID, f.techID)

	codeOf := func(resp map[string]interface{}) float64 {
		c, _ := resp["code"].(float64)
		return c
	}
	msgOf := func(resp map[string]interface{}) string {
		m, _ := resp["message"].(string)
		return m
	}

	t.Run("no_body", func(t *testing.T) {
		status, resp := svcPost(t, f, staff, "/repair-services/"+rr.ID+"/complete", nil)
		ok := status == http.StatusBadRequest && codeOf(resp) == 40002 &&
			strings.Contains(msgOf(resp), "请先拍照留档")
		emit3673(t, "COMPLETE_NO_BODY_REJECTED", ok)
		assert.True(t, ok, "status=%d resp=%v", status, resp)
	})

	t.Run("empty_photos", func(t *testing.T) {
		status, resp := svcPost(t, f, staff, "/repair-services/"+rr.ID+"/complete", gin.H{"photos": []string{}})
		ok := status == http.StatusBadRequest && codeOf(resp) == 40002 &&
			strings.Contains(msgOf(resp), "请先拍照留档")
		emit3673(t, "COMPLETE_EMPTY_PHOTOS_REJECTED", ok)
		assert.True(t, ok, "status=%d resp=%v", status, resp)
	})

	t.Run("too_many_photos", func(t *testing.T) {
		photos := make([]string, 10)
		for i := range photos {
			photos[i] = "p.jpg"
		}
		status, resp := svcPost(t, f, staff, "/repair-services/"+rr.ID+"/complete", gin.H{"photos": photos})
		ok := status == http.StatusBadRequest && codeOf(resp) == 40002 &&
			strings.Contains(msgOf(resp), "维修照片最多 9 张")
		emit3673(t, "COMPLETE_TOO_MANY_PHOTOS_REJECTED", ok)
		assert.True(t, ok, "status=%d resp=%v", status, resp)
	})

	var got models.RepairRequest
	require.NoError(t, f.db.Where("id = ?", rr.ID).First(&got).Error)
	var completed int64
	require.NoError(t, f.db.Model(&models.RepairRequestRecord{}).
		Where("repair_request_id = ? AND record_type = ?", rr.ID, "repair_completed").
		Count(&completed).Error)
	unchanged := got.Status == models.RepairReqStatusRepairing && completed == 0
	emit3673(t, "COMPLETE_STATUS_UNCHANGED_ON_REJECT", unchanged)
	assert.True(t, unchanged, "status=%s completed_records=%d", got.Status, completed)
}

func TestComplete3673_PersistsPhotosAndLegacyReadable(t *testing.T) {
	f := setupRepairServiceFixture(t)
	customer := testutil.MakeCustomer("", f.customerSub)
	staff := testutil.MakeSiteMember(f.tenantID, f.siteID, f.techID)
	rr := setup3673RepairingOrder(t, f)

	status, resp := svcPost(t, f, staff, "/repair-services/"+rr.ID+"/complete",
		gin.H{"photos": []string{"done_a.jpg", "done_b.jpg"}})
	require.Equal(t, http.StatusOK, status, resp)
	require.Equal(t, float64(20000), resp["code"], resp)
	require.Equal(t, models.RepairReqStatusDoneRepair, svcData(t, resp)["status"])

	var got models.RepairRequest
	require.NoError(t, f.db.Where("id = ?", rr.ID).First(&got).Error)
	assert.Equal(t, models.RepairReqStatusDoneRepair, got.Status)

	var rec models.RepairRequestRecord
	require.NoError(t, f.db.Where("repair_request_id = ? AND record_type = ?", rr.ID, "repair_completed").
		Order("created_at DESC").First(&rec).Error)
	var persisted []string
	require.NoError(t, json.Unmarshal([]byte(rec.Photos), &persisted))
	persistedOK := assert.ObjectsAreEqual([]string{"done_a.jpg", "done_b.jpg"}, persisted)
	emit3673(t, "COMPLETE_TIMELINE_PHOTOS_PERSISTED", persistedOK)
	assert.True(t, persistedOK, "persisted=%v raw=%s", persisted, rec.Photos)

	getStatus, getResp := svcGet3673(t, f, customer, "/user/repair-services/"+rr.ID)
	require.Equal(t, http.StatusOK, getStatus, getResp)
	require.Equal(t, float64(20000), getResp["code"], getResp)
	d := svcData(t, getResp)
	timeline, _ := d["timeline"].([]interface{})
	getPhotosOK := false
	for _, item := range timeline {
		m, _ := item.(map[string]interface{})
		if m["record_type"] != "repair_completed" {
			continue
		}
		raw, _ := m["photos"].(string)
		var photos []string
		if json.Unmarshal([]byte(raw), &photos) == nil &&
			assert.ObjectsAreEqual([]string{"done_a.jpg", "done_b.jpg"}, photos) {
			getPhotosOK = true
		}
	}
	emit3673(t, "COMPLETE_GET_TIMELINE_PHOTOS", getPhotosOK)
	assert.True(t, getPhotosOK, "timeline=%v", timeline)

	// 历史无照片记录（photos='[]'）保持可读：直接构造一条 repairing 单及其历史时间线。
	legacy := setup3673RepairingOrder(t, f)
	require.NoError(t, f.db.Create(&models.RepairRequestRecord{
		ID:              uuid.NewString(),
		RepairRequestID: legacy.ID,
		WorkerID:        f.techID,
		RecordType:      "repair_completed",
		Comment:         "师傅完成修理",
		Photos:          "[]",
	}).Error)
	legacyStatus, legacyResp := svcGet3673(t, f, customer, "/user/repair-services/"+legacy.ID)
	legacyOK := legacyStatus == http.StatusOK && legacyResp["code"] == float64(20000)
	if legacyOK {
		ld := svcData(t, legacyResp)
		lt, _ := ld["timeline"].([]interface{})
		found := false
		for _, item := range lt {
			m, _ := item.(map[string]interface{})
			if m["record_type"] != "repair_completed" {
				continue
			}
			raw, _ := m["photos"].(string)
			var photos []string
			if raw == "" {
				raw = "[]"
			}
			if json.Unmarshal([]byte(raw), &photos) == nil && len(photos) == 0 {
				found = true
			}
		}
		legacyOK = found
	}
	emit3673(t, "COMPLETE_LEGACY_NO_PHOTO_READABLE", legacyOK)
	assert.True(t, legacyOK, "legacy status=%d resp=%v", legacyStatus, legacyResp)
}

func TestComplete3673_ExistingGuardsPreserved(t *testing.T) {
	f := setupRepairServiceFixture(t)
	staff := testutil.MakeSiteMember(f.tenantID, f.siteID, f.techID)

	shipping := setup2116ShippingOrder(t, f, models.RepairReqStatusShipping)
	status, resp := svcPost(t, f, staff, "/repair-services/"+shipping.ID+"/complete", nil)
	assert.Equal(t, http.StatusConflict, status, resp)
	assert.Equal(t, float64(40900), resp["code"], "非 repairing 状态先于照片校验返回 40900")

	repairing := setup3673RepairingOrder(t, f)
	otherStaff := testutil.TestActor{
		TenantID: f.otherTenantID, OrgID: f.otherSiteID, UserID: f.otherStaffSub, Role: "site_member",
	}
	status, resp = svcPost(t, f, otherStaff, "/repair-services/"+repairing.ID+"/complete", nil)
	assert.Equal(t, http.StatusNotFound, status, resp)
	assert.Equal(t, float64(40400), resp["code"], "跨商户隔离先于照片校验返回 404")
}
