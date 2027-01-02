package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

// #3604: second_doc 复审批次驳回文案使用第二证件语义（不得出现身份证/人脸口径），
// registration/identity 保持既有身份证/人脸口径不变，wire reject_code 五值不变。
//
// 本文件是 R1/R2 的运行期证据来源（scripts/verify-3604.sh r1|r2）：每个被测形态
// 打印 `S3604_*=<0|1>` token（合同 token 的唯一源是 docs/evidence/3604/plan.md）。

func strPtr3604(s string) *string { return &s }

func boolToken3604(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

// faceReviewRouter3604 注册 POST 审核 + GET 历史（与生产路由同路径，供历史一致性断言）。
func faceReviewRouter3604(t *testing.T, operatorID string) *gin.Engine {
	t.Helper()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, operatorID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := &FaceReviewHandler{}
	router.POST("/admin/face-review/:batchId/open", h.OpenSession)
	router.POST("/admin/face-review/:batchId", h.Review)
	router.GET("/admin/face-review/history", h.History)
	return router
}

func seedFaceReview3604User(t *testing.T, db *gorm.DB, withOther bool) models.User {
	t.Helper()
	user := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "seconddoc3604-" + uuid.NewString()[:8], Status: "active",
		Name:         "第二证件测试用户",
		IdPhotoFront: strPtr3604("/uploads/media/front.jpg"),
		IdPhotoBack:  strPtr3604("/uploads/media/back.jpg"),
		FaceVerified: true,
	}
	if withOther {
		user.IdPhotoOther = strPtr3604("/uploads/media/other.jpg")
		user.IdPhotoOtherType = strPtr3604("work")
	}
	require.NoError(t, db.Create(&user).Error)
	return user
}

func seedFaceReview3604Batch(t *testing.T, db *gorm.DB, userID, kind string, submittedAt time.Time) models.FaceCaptureBatch {
	t.Helper()
	batch := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: kind, Status: "pending",
		SubmittedAt: submittedAt, CreatedAt: submittedAt,
	}
	require.NoError(t, db.Create(&batch).Error)
	return batch
}

func notificationsFor3604(t *testing.T, db *gorm.DB, userID string) models.Notification {
	t.Helper()
	var notifs []models.Notification
	require.NoError(t, db.Where("user_id = ?", userID).Find(&notifs).Error)
	require.Len(t, notifs, 1, "审核结果应恰好产生一条通知")
	require.Equal(t, "id_verify", notifs[0].Type)
	return notifs[0]
}

func auditSnapshotFor3604(t *testing.T, db *gorm.DB, action, userID string) map[string]interface{} {
	t.Helper()
	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", action, userID).First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	return snap
}

type historyResp3604 struct {
	Code int `json:"code"`
	Data struct {
		List []struct {
			BatchID      string `json:"batch_id"`
			Kind         string `json:"kind"`
			Result       string `json:"result"`
			RejectReason string `json:"reject_reason"`
			RejectCode   string `json:"reject_code"`
		} `json:"list"`
		Total int `json:"total"`
	} `json:"data"`
}

func TestFaceReviewSecondDoc3604_RejectSemantics(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	suspendPendingUniqueIndex3876(t, db)
	user := seedFaceReview3604User(t, db, true)
	secondDoc := seedFaceReview3604Batch(t, db, user.ID, "second_doc", time.Now().Add(-time.Minute))
	registration := seedFaceReview3604Batch(t, db, user.ID, "registration", time.Now())
	router := faceReviewRouter3604(t, uuid.New().String())

	wantText := "工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片"
	w := postReview(t, router, secondDoc.ID, map[string]interface{}{
		"action": "reject", "reject_code": "id_photo_unclear", "reason": "证件模糊",
	})

	var batchAfter models.FaceCaptureBatch
	require.NoError(t, db.First(&batchAfter, "id = ?", secondDoc.ID).Error)
	rejectStatusOK := w.Code == http.StatusOK && batchAfter.Status == "rejected"
	t.Logf("S3604_SD_REJECT_STATUS=%d", boolToken3604(rejectStatusOK))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, "rejected", batchAfter.Status)
	require.NotNil(t, batchAfter.RejectReason)

	batchTextOK := *batchAfter.RejectReason == wantText
	noIDCardCopy := !strings.Contains(*batchAfter.RejectReason, "身份证") &&
		!strings.Contains(*batchAfter.RejectReason, "人脸") &&
		!strings.Contains(*batchAfter.RejectReason, "实名认证")
	t.Logf("S3604_SD_BATCH_TEXT_SECOND_DOC=%d", boolToken3604(batchTextOK))
	t.Logf("S3604_SD_NO_ID_CARD_COPY=%d", boolToken3604(noIDCardCopy))
	assert.Equal(t, wantText, *batchAfter.RejectReason)
	assert.NotContains(t, *batchAfter.RejectReason, "身份证")
	assert.NotContains(t, *batchAfter.RejectReason, "第二证件")
	assert.NotContains(t, *batchAfter.RejectReason, "审核备注")
	assert.NotContains(t, *batchAfter.RejectReason, "证件模糊")

	notif := notificationsFor3604(t, db, user.ID)
	wantTitle := "您的工作证审核未通过，请重新提交"
	wantContent := "您的工作证审核未通过，请重新提交。原因：" + wantText
	notifyMatches := notif.Title == wantTitle && notif.Content == wantContent
	notifyNoFace := !strings.Contains(notif.Title, "身份证") &&
		!strings.Contains(notif.Content, "身份证") &&
		!strings.Contains(notif.Content, "人脸核身") &&
		!strings.Contains(notif.Content, "实名认证")
	t.Logf("S3604_SD_NOTIFY_MATCHES=%d", boolToken3604(notifyMatches))
	t.Logf("S3604_SD_NOTIFY_NO_FACE_COPY=%d", boolToken3604(notifyNoFace))
	assert.Equal(t, wantTitle, notif.Title)
	assert.Equal(t, wantContent, notif.Content)
	assert.NotContains(t, notif.Content, "身份证")
	assert.NotContains(t, notif.Title, "第二证件")
	assert.NotContains(t, notif.Content, "第二证件")
	assert.NotContains(t, notif.Content, "人脸核身")
	assert.NotContains(t, notif.Content, "实名认证")

	snap := auditSnapshotFor3604(t, db, "face_review_reject", user.ID)
	snapshotMatches := snap["kind"] == "second_doc" &&
		snap["reject_code"] == "id_photo_unclear" &&
		snap["reject_reason"] == wantText &&
		snap["reject_note"] == "证件模糊" &&
		snap["reject_reason"] == *batchAfter.RejectReason
	t.Logf("S3604_SD_SNAPSHOT_MATCHES=%d", boolToken3604(snapshotMatches))
	assert.Equal(t, "second_doc", snap["kind"])
	assert.Equal(t, "id_photo_unclear", snap["reject_code"])
	assert.Equal(t, wantText, snap["reject_reason"])
	assert.Equal(t, "证件模糊", snap["reject_note"])

	histReq := httptest.NewRequest("GET", "/admin/face-review/history?reject_code=id_photo_unclear", nil)
	histW := httptest.NewRecorder()
	router.ServeHTTP(histW, histReq)
	require.Equal(t, http.StatusOK, histW.Code, histW.Body.String())
	var hist historyResp3604
	require.NoError(t, json.Unmarshal(histW.Body.Bytes(), &hist))
	historyMatches := false
	for _, item := range hist.Data.List {
		if item.BatchID == secondDoc.ID &&
			item.Kind == "second_doc" &&
			item.RejectCode == "id_photo_unclear" &&
			item.RejectReason == wantText &&
			item.Result == "reject" {
			historyMatches = true
		}
	}
	t.Logf("S3604_SD_HISTORY_MATCHES=%d", boolToken3604(historyMatches))
	assert.True(t, historyMatches, "历史接口应返回同一第二证件文案/reject_code/kind")

	var registrationAfter models.FaceCaptureBatch
	require.NoError(t, db.First(&registrationAfter, "id = ?", registration.ID).Error)
	assert.Equal(t, "pending", registrationAfter.Status, "second_doc 驳回不得影响同用户 registration pending")
	require.True(t, rejectStatusOK, "second_doc reject 请求必须 200 且批次 rejected")
	require.True(t, batchTextOK)
	require.True(t, noIDCardCopy)
	require.True(t, notifyMatches)
	require.True(t, notifyNoFace)
	require.True(t, snapshotMatches)
	require.True(t, historyMatches)
}

func TestFaceReviewSecondDoc3604_AllWireCodes(t *testing.T) {
	wireCodes := []string{"name_mismatch", "id_photo_unclear", "selfie_mismatch", "id_expired", "other"}
	wireUnchanged := true
	for _, code := range wireCodes {
		if !validRejectCode(code) {
			wireUnchanged = false
		}
	}
	t.Logf("S3604_WIRE_CODES_UNCHANGED=%d", boolToken3604(wireUnchanged))
	require.True(t, wireUnchanged, "validRejectCode 必须继续接受全部 5 个既有 wire 值")

	allOK := true
	for _, code := range wireCodes {
		text := rejectReasonTextForKind("second_doc", "work", code, "内部备注")
		hasSecondDocSemantic := strings.Contains(text, "工作证") || strings.Contains(text, "其他")
		forbidden := strings.Contains(text, "身份证") ||
			strings.Contains(text, "人脸") ||
			strings.Contains(text, "实名认证")
		if !hasSecondDocSemantic || forbidden {
			allOK = false
		}
		if code != "other" && (strings.Contains(text, "内部备注") || strings.Contains(text, "审核备注")) {
			allOK = false
		}
	}
	exactUnclear := rejectReasonTextForKind("second_doc", "work", "id_photo_unclear", "内部备注") ==
		"工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片"
	exactOther := rejectReasonTextForKind("second_doc", "work", "other", "内部备注") ==
		"其他（见审核备注）：请按审核备注补充材料后重新提交（审核备注：内部备注）"
	t.Logf("S3604_SD_ALL_CODES_NO_ID_CARD=%d", boolToken3604(allOK))
	require.True(t, allOK, "second_doc 全部 wire 码文案必须是第二证件语义且无身份证/人脸/实名认证")
	require.True(t, exactUnclear)
	require.True(t, exactOther)
}

func TestFaceReviewSecondDoc3604_RegistrationRegression(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	suspendPendingUniqueIndex3876(t, db)
	user := seedFaceReview3604User(t, db, false)
	registration := seedFaceReview3604Batch(t, db, user.ID, "registration", time.Now())
	router := faceReviewRouter3604(t, uuid.New().String())

	wantText := "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片"
	w := postReview(t, router, registration.ID, map[string]interface{}{
		"action": "reject", "reject_code": "id_photo_unclear", "reason": "证件模糊",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var batchAfter models.FaceCaptureBatch
	require.NoError(t, db.First(&batchAfter, "id = ?", registration.ID).Error)
	require.Equal(t, "rejected", batchAfter.Status)
	require.NotNil(t, batchAfter.RejectReason)
	batchUnchanged := *batchAfter.RejectReason == wantText
	t.Logf("S3604_REG_BATCH_TEXT_UNCHANGED=%d", boolToken3604(batchUnchanged))
	assert.Equal(t, wantText, *batchAfter.RejectReason)

	notif := notificationsFor3604(t, db, user.ID)
	wantTitle := "实名认证未通过，请重新采集"
	wantContent := "您的人脸核身审核未通过，请重新采集。原因：" + wantText
	notifyUnchanged := notif.Title == wantTitle && notif.Content == wantContent
	t.Logf("S3604_REG_NOTIFY_UNCHANGED=%d", boolToken3604(notifyUnchanged))
	assert.Equal(t, wantTitle, notif.Title)
	assert.Equal(t, wantContent, notif.Content)

	snap := auditSnapshotFor3604(t, db, "face_review_reject", user.ID)
	snapshotUnchanged := snap["reject_reason"] == wantText && snap["kind"] == "registration"
	t.Logf("S3604_REG_SNAPSHOT_UNCHANGED=%d", boolToken3604(snapshotUnchanged))
	assert.Equal(t, wantText, snap["reject_reason"])
	assert.Equal(t, "registration", snap["kind"])

	identityUnchanged := rejectReasonTextForKind("identity", "", "id_photo_unclear", "") == wantText
	t.Logf("S3604_IDENTITY_TEXT_UNCHANGED=%d", boolToken3604(identityUnchanged))
	require.True(t, identityUnchanged, "identity 批次文案必须逐字保持旧口径")
	require.True(t, batchUnchanged)
	require.True(t, notifyUnchanged)
	require.True(t, snapshotUnchanged)
}
