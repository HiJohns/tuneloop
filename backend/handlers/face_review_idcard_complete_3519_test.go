package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"gorm.io/gorm"
)

// #3519: 人工审核完整实名口径（5 项全非空）与历史详情回退。
// R1/R2 运行期证据：每个断言输出 NAME=<int>，runner 只从日志计数取值。

func tokenBool3519(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func faceReviewRouter3519(t *testing.T, operatorID string) *gin.Engine {
	t.Helper()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, operatorID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := &FaceReviewHandler{}
	router.GET("/admin/face-review/queue", h.Queue)
	router.POST("/admin/face-review/:batchId", h.Review)
	router.GET("/admin/face-review/history", h.History)
	return router
}

func postReview3519(t *testing.T, router *gin.Engine, batchID string, payload map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	body, err := json.Marshal(payload)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/admin/face-review/"+batchID, bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func strPtr3519(s string) *string { return &s }

// seedReviewUser3519 creates a pending review user and batch. partial=true
// seeds only real_name + id_card_no; complete=true seeds all five ID fields.
func seedReviewUser3519(t *testing.T, db *gorm.DB, partial, complete bool) (string, string) {
	t.Helper()
	user := models.User{
		ID:           uuid.New().String(),
		IAMSub:       uuid.New().String(),
		TenantID:     uuid.New().String(),
		OrgID:        uuid.New().String(),
		Username:     "review3519-" + uuid.NewString()[:6],
		Status:       "active",
		Name:         "核身用户",
		IdPhotoFront: strPtr3519("/uploads/media/front.jpg"),
	}
	if partial {
		user.RealName = strPtr3519("半采录用户")
		user.IdCardNo = strPtr3519("110101199001011234")
	}
	if complete {
		user.RealName = strPtr3519("完整用户")
		user.IdCardNo = strPtr3519("110101199001011234")
		user.IdCardExpire = strPtr3519("2036-03-03")
		user.IdCardAuthority = strPtr3519("北京市公安局")
		user.IdCardAddress = strPtr3519("北京市朝阳区XX路3号")
	}
	require.NoError(t, db.Create(&user).Error)
	batch := models.FaceCaptureBatch{
		ID:          uuid.New().String(),
		UserID:      user.ID,
		Status:      "pending",
		SubmittedAt: time.Now(),
		CreatedAt:   time.Now(),
	}
	require.NoError(t, db.Create(&batch).Error)
	return user.ID, batch.ID
}

func setupReviewUserPartial3519(t *testing.T) (string, string, *gorm.DB) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	userID, batchID := seedReviewUser3519(t, db, true, false)
	return userID, batchID, db
}

func setupReviewUserComplete3519(t *testing.T) (string, string, *gorm.DB) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	userID, batchID := seedReviewUser3519(t, db, false, true)
	return userID, batchID, db
}

type queueResp3519 struct {
	Code int `json:"code"`
	Data struct {
		List []struct {
			BatchID         string `json:"batch_id"`
			IDInfoCollected bool   `json:"id_info_collected"`
			RealName        string `json:"real_name"`
			IDCardNoMasked  string `json:"id_card_no_masked"`
			IDCardExpire    string `json:"id_card_expire"`
			IDCardAuthority string `json:"id_card_authority"`
			IDCardAddress   string `json:"id_card_address"`
		} `json:"list"`
		Total int `json:"total"`
	} `json:"data"`
}

type historyResp3519 struct {
	Code int `json:"code"`
	Data struct {
		List []struct {
			BatchID         string `json:"batch_id"`
			RealName        string `json:"real_name"`
			IDCardNoMasked  string `json:"id_card_no_masked"`
			IDCardExpire    string `json:"id_card_expire"`
			IDCardAuthority string `json:"id_card_authority"`
			IDCardAddress   string `json:"id_card_address"`
		} `json:"list"`
		Total int `json:"total"`
	} `json:"data"`
}

func getQueue3519(t *testing.T, router *gin.Engine) queueResp3519 {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/admin/face-review/queue", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp queueResp3519
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp
}

func getHistory3519(t *testing.T, router *gin.Engine, userID string) historyResp3519 {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/admin/face-review/history?user_id="+userID, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp historyResp3519
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp
}

func TestFaceReview_3519_QueuePartialNotCollected(t *testing.T) {
	_, _, db := setupReviewUserPartial3519(t)
	_, batchID := seedReviewUser3519(t, db, true, false)
	// keep only the first fixture; both are partial and must be uncollected.
	_ = batchID
	router := faceReviewRouter3519(t, uuid.New().String())

	resp := getQueue3519(t, router)
	require.NotEmpty(t, resp.Data.List)
	allUncollected := true
	for _, item := range resp.Data.List {
		if item.IDInfoCollected || item.RealName != "" || item.IDCardNoMasked != "" ||
			item.IDCardExpire != "" || item.IDCardAuthority != "" || item.IDCardAddress != "" {
			allUncollected = false
		}
	}
	t.Logf("R1_QUEUE_PARTIAL_NOT_COLLECTED=%d", tokenBool3519(allUncollected))
	require.True(t, allUncollected, "partial (2-field) users must be id_info_collected=false with no summary")
}

func TestFaceReview_3519_PartialApproveRequiresFiveFields(t *testing.T) {
	userID, batchID, db := setupReviewUserPartial3519(t)
	router := faceReviewRouter3519(t, uuid.New().String())

	payloads := map[string]map[string]interface{}{
		"two_fields_missing_three": {
			"action":               "approve",
			"real_name":            "半采录用户",
			"id_card_no":           "110101199001011234",
			"name_matches_id_card": true,
		},
		"empty_id_payload": {
			"action":               "approve",
			"name_matches_id_card": true,
		},
	}
	missing := tokenBool3519(true)
	for label, payload := range payloads {
		w := postReview3519(t, router, batchID, payload)
		if w.Code != http.StatusBadRequest {
			missing = 0
		}
		require.Equal(t, http.StatusBadRequest, w.Code, "%s: %s", label, w.Body.String())
		require.Contains(t, w.Body.String(),
			"real_name, id_card_no, id_card_expire, id_card_authority and id_card_address are required", label)

		var updated models.User
		require.NoError(t, db.Where("id = ?", userID).First(&updated).Error)
		require.False(t, updated.FaceVerified, "%s: rejected incomplete approve must not set face_verified", label)
		var batch models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
		require.Equal(t, "pending", batch.Status, "%s: rejected approve must keep batch pending", label)
	}
	t.Logf("R1_APPROVE_PARTIAL_MISSING_FIELDS_400=%d", missing)
	require.Equal(t, 1, missing, "both partial-payload and empty-payload approve must return 400")

	var snapshots int64
	require.NoError(t, db.Model(&models.AuditLog{}).
		Where("action = ? AND resource_id = ?", "face_review_approve", userID).
		Count(&snapshots).Error)
	require.Zero(t, snapshots, "rejected approve must not write an approval snapshot")
}

func TestFaceReview_3519_PartialApproveWritesAllFiveAndSnapshot(t *testing.T) {
	userID, batchID, db := setupReviewUserPartial3519(t)
	router := faceReviewRouter3519(t, uuid.New().String())

	w := postReview3519(t, router, batchID, map[string]interface{}{
		"action":               "approve",
		"real_name":            "补齐用户",
		"id_card_no":           "110101199005051234",
		"id_card_expire":       "2037-05-05",
		"id_card_authority":    "上海市公安局",
		"id_card_address":      "上海市浦东新区YY路5号",
		"name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var updated models.User
	require.NoError(t, db.Where("id = ?", userID).First(&updated).Error)
	wroteAll := updated.FaceVerified &&
		updated.RealName != nil && *updated.RealName == "补齐用户" &&
		updated.IdCardNo != nil && *updated.IdCardNo == "110101199005051234" &&
		updated.IdCardExpire != nil && *updated.IdCardExpire == "2037-05-05" &&
		updated.IdCardAuthority != nil && *updated.IdCardAuthority == "上海市公安局" &&
		updated.IdCardAddress != nil && *updated.IdCardAddress == "上海市浦东新区YY路5号"
	t.Logf("R1_APPROVE_PARTIAL_WRITES_ALL5=%d", tokenBool3519(wroteAll))
	require.True(t, wroteAll, "half-collected approve must persist all five fields")

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", userID).
		First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	snapshotAll := snap["real_name"] == "补齐用户" &&
		snap["id_card_no_masked"] == "****1234" &&
		snap["id_card_expire"] == "2037-05-05" &&
		snap["id_card_authority"] == "上海市公安局" &&
		snap["id_card_address"] == "上海市浦东新区YY路5号"
	_, hasPlain := snap["id_card_no"]
	snapshotAll = snapshotAll && !hasPlain
	t.Logf("R1_SNAPSHOT_HAS_ALL5=%d", tokenBool3519(snapshotAll))
	require.True(t, snapshotAll, "approval snapshot must contain all five fields and only masked card number")
}

func TestFaceReview_3519_CompleteStillProtected(t *testing.T) {
	userID, batchID, db := setupReviewUserComplete3519(t)
	router := faceReviewRouter3519(t, uuid.New().String())

	queue := getQueue3519(t, router)
	require.Len(t, queue.Data.List, 1)
	item := queue.Data.List[0]
	queueComplete := item.IDInfoCollected &&
		item.RealName == "完整用户" &&
		item.IDCardNoMasked == "****1234" &&
		item.IDCardExpire == "2036-03-03" &&
		item.IDCardAuthority == "北京市公安局" &&
		item.IDCardAddress == "北京市朝阳区XX路3号"
	t.Logf("R1_QUEUE_COMPLETE_COLLECTED=%d", tokenBool3519(queueComplete))
	require.True(t, queueComplete)

	w := postReview3519(t, router, batchID, map[string]interface{}{
		"action":               "approve",
		"name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var updated models.User
	require.NoError(t, db.Where("id = ?", userID).First(&updated).Error)
	protected := updated.FaceVerified &&
		updated.RealName != nil && *updated.RealName == "完整用户" &&
		updated.IdCardNo != nil && *updated.IdCardNo == "110101199001011234" &&
		updated.IdCardExpire != nil && *updated.IdCardExpire == "2036-03-03" &&
		updated.IdCardAuthority != nil && *updated.IdCardAuthority == "北京市公安局" &&
		updated.IdCardAddress != nil && *updated.IdCardAddress == "北京市朝阳区XX路3号"
	t.Logf("R1_COMPLETE_NO_OVERWRITE=%d", tokenBool3519(protected))
	require.True(t, protected, "complete collected fields must not be overwritten by approve")
}

func seedHistoryBatch3519(t *testing.T, db *gorm.DB, user *models.User, snapshot map[string]interface{}) string {
	t.Helper()
	require.NoError(t, db.Create(user).Error)
	reviewedAt := time.Now()
	batch := models.FaceCaptureBatch{
		ID:          uuid.New().String(),
		UserID:      user.ID,
		Status:      "approved",
		SubmittedAt: reviewedAt.Add(-time.Minute),
		ReviewedAt:  &reviewedAt,
		CreatedAt:   reviewedAt.Add(-time.Minute),
	}
	require.NoError(t, db.Create(&batch).Error)
	snapshot["batch_id"] = batch.ID
	snapshot["kind"] = "registration"
	snapshot["method"] = "manual"
	snapshot["result"] = "approved"
	details, err := json.Marshal(snapshot)
	require.NoError(t, err)
	detailStr := string(details)
	require.NoError(t, db.Create(&models.AuditLog{
		ID:           uuid.New().String(),
		TenantID:     "00000000-0000-0000-0000-000000000000",
		UserID:       uuid.New().String(),
		Action:       "face_review_approve",
		ResourceType: "user",
		ResourceID:   user.ID,
		Details:      &detailStr,
		CreatedAt:    reviewedAt,
	}).Error)
	return batch.ID
}

func TestFaceReviewHistory_3519_FallbackMissingSnapshotFields(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user := &models.User{
		ID:              uuid.New().String(),
		IAMSub:          uuid.New().String(),
		TenantID:        uuid.New().String(),
		OrgID:           uuid.New().String(),
		Username:        "hist3519-" + uuid.NewString()[:6],
		Status:          "active",
		Name:            "历史用户",
		RealName:        strPtr3519("补齐姓名"),
		IdCardNo:        strPtr3519("110101199003031234"),
		IdCardExpire:    strPtr3519("2036-03-03"),
		IdCardAuthority: strPtr3519("北京市公安局"),
		IdCardAddress:   strPtr3519("北京市朝阳区XX路3号"),
	}
	// Old approval snapshot missing masked number + expire/authority/address.
	seedHistoryBatch3519(t, db, user, map[string]interface{}{"real_name": "补齐姓名"})
	router := faceReviewRouter3519(t, uuid.New().String())

	resp := getHistory3519(t, router, user.ID)
	require.Len(t, resp.Data.List, 1)
	item := resp.Data.List[0]
	t.Logf("R2_FALLBACK_EXPIRE=%d", tokenBool3519(item.IDCardExpire == "2036-03-03"))
	t.Logf("R2_FALLBACK_AUTHORITY=%d", tokenBool3519(item.IDCardAuthority == "北京市公安局"))
	t.Logf("R2_FALLBACK_ADDRESS=%d", tokenBool3519(item.IDCardAddress == "北京市朝阳区XX路3号"))
	t.Logf("R2_FALLBACK_MASKED=%d", tokenBool3519(item.IDCardNoMasked == "****1234"))
	require.Equal(t, "2036-03-03", item.IDCardExpire)
	require.Equal(t, "北京市公安局", item.IDCardAuthority)
	require.Equal(t, "北京市朝阳区XX路3号", item.IDCardAddress)
	require.Equal(t, "****1234", item.IDCardNoMasked)
	require.NotContains(t, item.IDCardNoMasked, "110101199003031234")
}

func TestFaceReviewHistory_3519_SnapshotWinsOverCurrent(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user := &models.User{
		ID:              uuid.New().String(),
		IAMSub:          uuid.New().String(),
		TenantID:        uuid.New().String(),
		OrgID:           uuid.New().String(),
		Username:        "hist-win-" + uuid.NewString()[:6],
		Status:          "active",
		Name:            "当前用户",
		RealName:        strPtr3519("当前姓名"),
		IdCardNo:        strPtr3519("110101199001011111"),
		IdCardExpire:    strPtr3519("2036-01-01"),
		IdCardAuthority: strPtr3519("当前签发机关"),
		IdCardAddress:   strPtr3519("当前住址"),
	}
	seedHistoryBatch3519(t, db, user, map[string]interface{}{
		"real_name":         "快照姓名",
		"id_card_no_masked": "****9999",
		"id_card_expire":    "2099-12-31",
		"id_card_authority": "快照签发机关",
		"id_card_address":   "快照住址",
	})
	router := faceReviewRouter3519(t, uuid.New().String())

	resp := getHistory3519(t, router, user.ID)
	require.Len(t, resp.Data.List, 1)
	item := resp.Data.List[0]
	wins := item.RealName == "快照姓名" &&
		item.IDCardNoMasked == "****9999" &&
		item.IDCardExpire == "2099-12-31" &&
		item.IDCardAuthority == "快照签发机关" &&
		item.IDCardAddress == "快照住址"
	t.Logf("R2_SNAPSHOT_WINS=%d", tokenBool3519(wins))
	require.True(t, wins, "existing snapshot values must win over current user values")
}
