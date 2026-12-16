package handlers

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

// #3547: 实名审核驳回原因仅在 reject_code=other 时必填；标准 4 类 reason 选填，
// 且标准 4 类顾客可见文案不追加「（审核备注：…）」后缀，员工可选备注仅留审计快照。
//
// 本文件是 R1 的运行期证据来源（scripts/verify-3547.sh r1）：每个被测形态打印
// `R1_*=<0|1>` token（合同 token 的唯一源是 docs/evidence/3547/plan.md）。

func TestFaceReviewRejectReason_StandardNoReason_3547(t *testing.T) {
	userID, batchID, db := setupReviewUser(t)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reject_code": "name_mismatch",
	})
	t.Logf("R1_STD_EMPTY_REASON_200=%d", tokenBool(w.Code == http.StatusOK))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	want := "姓名与身份证不一致：请重新上传本人身份证照片；如证件信息有误，请联系平台客服更正姓名"

	var batch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
	require.Equal(t, "rejected", batch.Status)
	require.NotNil(t, batch.RejectReason)
	assert.Equal(t, want, *batch.RejectReason)
	t.Logf("R1_STD_TEXT_NO_NOTE=%d",
		tokenBool(*batch.RejectReason == want && !strings.Contains(*batch.RejectReason, "审核备注")))

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND type = ?", userID, "id_verify").First(&notif).Error)
	assert.Equal(t, "实名认证未通过，请重新采集", notif.Title)
	assert.Contains(t, notif.Content, want)
	assert.NotContains(t, notif.Content, "审核备注")
	t.Logf("R1_STD_NOTIFY_NO_NOTE=%d",
		tokenBool(strings.Contains(notif.Content, want) && !strings.Contains(notif.Content, "审核备注")))

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_reject", userID).First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	assert.Equal(t, "name_mismatch", snap["reject_code"])
	assert.Equal(t, want, snap["reject_reason"])
	_, hasNote := snap["reject_note"]
	assert.False(t, hasNote, "无备注时审计快照不写 reject_note 键")
	t.Logf("R1_STD_AUDIT_CODE=%d",
		tokenBool(snap["reject_code"] == "name_mismatch" && snap["reject_reason"] == want))

	// 纯空白 reason 同样接受（标准 4 类选填）。
	_, wsBatch, wsDB := setupReviewUser(t)
	wsRouter := faceReviewRouter(t, uuid.New().String())
	w2 := postReview(t, wsRouter, wsBatch, map[string]interface{}{
		"action": "reject", "reject_code": "id_expired", "reason": "   ",
	})
	require.Equal(t, http.StatusOK, w2.Code, w2.Body.String())
	var wsRow models.FaceCaptureBatch
	require.NoError(t, wsDB.Where("id = ?", wsBatch).First(&wsRow).Error)
	require.Equal(t, "rejected", wsRow.Status)
	require.NotNil(t, wsRow.RejectReason)
	assert.Equal(t, "身份证已过期：请更新身份证后重新上传证件照", *wsRow.RejectReason)
	assert.NotContains(t, *wsRow.RejectReason, "审核备注")
}

func TestFaceReviewRejectReason_StandardWithNote_3547(t *testing.T) {
	userID, batchID, db := setupReviewUser(t)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reject_code": "id_photo_unclear", "reason": "  证件模糊  ",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	want := "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片"

	var batch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
	require.Equal(t, "rejected", batch.Status)
	require.NotNil(t, batch.RejectReason)
	assert.Equal(t, want, *batch.RejectReason)
	assert.NotContains(t, *batch.RejectReason, "证件模糊")
	assert.NotContains(t, *batch.RejectReason, "审核备注")

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND type = ?", userID, "id_verify").First(&notif).Error)
	assert.Contains(t, notif.Content, want)
	assert.NotContains(t, notif.Content, "证件模糊")
	assert.NotContains(t, notif.Content, "审核备注")
	t.Logf("R1_STD_NOTE_NOT_VISIBLE=%d",
		tokenBool(!strings.Contains(*batch.RejectReason, "证件模糊") &&
			!strings.Contains(*batch.RejectReason, "审核备注") &&
			!strings.Contains(notif.Content, "证件模糊") &&
			!strings.Contains(notif.Content, "审核备注")))

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_reject", userID).First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	assert.Equal(t, "id_photo_unclear", snap["reject_code"])
	assert.Equal(t, want, snap["reject_reason"])
	assert.Equal(t, "证件模糊", snap["reject_note"])
	t.Logf("R1_STD_AUDIT_NOTE_KEPT=%d",
		tokenBool(snap["reject_code"] == "id_photo_unclear" &&
			snap["reject_reason"] == want &&
			snap["reject_note"] == "证件模糊"))
}

func TestFaceReviewRejectReason_OtherRequired_3547(t *testing.T) {
	userID, batchID, db := setupReviewUser(t)
	router := faceReviewRouter(t, uuid.New().String())

	// other 缺 reason → 400
	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reject_code": "other",
	})
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "reason is required for reject")
	t.Logf("R1_OTHER_EMPTY_REASON_400=%d",
		tokenBool(w.Code == http.StatusBadRequest && strings.Contains(w.Body.String(), "reason is required for reject")))

	// other 纯空白 reason → 400
	w = postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reject_code": "other", "reason": "   ",
	})
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "reason is required for reject")
	t.Logf("R1_OTHER_BLANK_REASON_400=%d",
		tokenBool(w.Code == http.StatusBadRequest && strings.Contains(w.Body.String(), "reason is required for reject")))

	var pending models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&pending).Error)
	var auditCount int64
	require.NoError(t, db.Model(&models.AuditLog{}).
		Where("action = ? AND resource_id = ?", "face_review_reject", userID).
		Count(&auditCount).Error)
	t.Logf("R1_OTHER_BATCH_PENDING_ON_400=%d",
		tokenBool(pending.Status == "pending" && auditCount == 0))
	require.Equal(t, "pending", pending.Status)
	require.EqualValues(t, 0, auditCount)

	// other 带 reason → 200，文案含标签+指引+审核备注
	w = postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reject_code": "other", "reason": "请补充材料",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	t.Logf("R1_OTHER_WITH_REASON_200=%d", tokenBool(w.Code == http.StatusOK))

	want := "其他（见审核备注）：请按审核备注补充材料后重新提交（审核备注：请补充材料）"
	var done models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&done).Error)
	require.Equal(t, "rejected", done.Status)
	require.NotNil(t, done.RejectReason)
	assert.Equal(t, want, *done.RejectReason)
	t.Logf("R1_OTHER_TEXT_WITH_NOTE=%d",
		tokenBool(*done.RejectReason == want && strings.Contains(*done.RejectReason, "（审核备注：请补充材料）")))

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND type = ?", userID, "id_verify").First(&notif).Error)
	assert.Equal(t, "您的人脸核身审核未通过，请重新采集。原因："+want, notif.Content)

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_reject", userID).First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	assert.Equal(t, "other", snap["reject_code"])
	assert.Equal(t, want, snap["reject_reason"])
	assert.Equal(t, "请补充材料", snap["reject_note"])
}

func TestFaceReviewRejectReason_Order_3547(t *testing.T) {
	_, batchID, _ := setupReviewUser(t)
	router := faceReviewRouter(t, uuid.New().String())

	// 缺 reject_code（无论有无 reason）→ 先报 code 缺失，而非 reason。
	w1 := postReview(t, router, batchID, map[string]interface{}{"action": "reject"})
	w2 := postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reason": "有原因但缺类型",
	})
	w3 := postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reject_code": "not_a_code", "reason": "非法码",
	})

	const codeMsg = "reject_code is required for reject"
	ok := w1.Code == http.StatusBadRequest && strings.Contains(w1.Body.String(), codeMsg) &&
		!strings.Contains(w1.Body.String(), "reason is required for reject") &&
		w2.Code == http.StatusBadRequest && strings.Contains(w2.Body.String(), codeMsg) &&
		!strings.Contains(w2.Body.String(), "reason is required for reject") &&
		w3.Code == http.StatusBadRequest && strings.Contains(w3.Body.String(), codeMsg)
	require.True(t, ok, "w1=%d:%s w2=%d:%s w3=%d:%s",
		w1.Code, w1.Body.String(), w2.Code, w2.Body.String(), w3.Code, w3.Body.String())
	t.Logf("R1_CODE_BEFORE_REASON=%d", tokenBool(ok))
}
