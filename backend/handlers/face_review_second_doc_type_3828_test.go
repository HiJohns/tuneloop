package handlers

import (
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

// #3828: 第二证件审核通过/驳回通知与驳回原因按 users.id_photo_other_type
// 展示具体证件类型名（student→学生证 / teacher→教职工证 / work→工作证 /
// other→其他证件），空/未知历史类型回退「第二证件」且不得泄漏内部英文码。
//
// 本文件是 R1 的运行期证据来源（scripts/verify-3828.sh r1）：每个形态打印
// `T3828_*=<0|1>` token（合同 token 的唯一源是 docs/evidence/3828/plan.md）。

func strPtr3828(s string) *string { return &s }

func boolToken3828(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

func seedFaceReview3828User(t *testing.T, db *gorm.DB, otherType *string) models.User {
	t.Helper()
	user := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "seconddoc3828-" + uuid.NewString()[:8], Status: "active",
		Name:             "第二证件类型测试用户",
		IdPhotoFront:     strPtr3828("/uploads/media/front.jpg"),
		IdPhotoBack:      strPtr3828("/uploads/media/back.jpg"),
		IdPhotoOther:     strPtr3828("/uploads/media/other.jpg"),
		IdPhotoOtherType: otherType,
		FaceVerified:     false,
	}
	require.NoError(t, db.Create(&user).Error)
	return user
}

func seedFaceReview3828Batch(t *testing.T, db *gorm.DB, userID string, submittedAt time.Time) models.FaceCaptureBatch {
	t.Helper()
	batch := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: "second_doc", Status: "pending",
		SubmittedAt: submittedAt, CreatedAt: submittedAt,
	}
	require.NoError(t, db.Create(&batch).Error)
	return batch
}

func notificationsFor3828(t *testing.T, db *gorm.DB, userID string) models.Notification {
	t.Helper()
	var notifs []models.Notification
	require.NoError(t, db.Where("user_id = ?", userID).Find(&notifs).Error)
	require.Len(t, notifs, 1, "审核结果应恰好产生一条通知")
	require.Equal(t, "id_verify", notifs[0].Type)
	return notifs[0]
}

func rejectReasonFor3828(t *testing.T, db *gorm.DB, batchID string) string {
	t.Helper()
	var batch models.FaceCaptureBatch
	require.NoError(t, db.First(&batch, "id = ?", batchID).Error)
	require.Equal(t, "rejected", batch.Status)
	require.NotNil(t, batch.RejectReason)
	return *batch.RejectReason
}

func TestFaceReviewSecondDocType3828_LabelTable(t *testing.T) {
	cases := []struct {
		raw  string
		want string
		tok  string
	}{
		{"student", "学生证", "T3828_LABEL_STUDENT"},
		{"teacher", "教职工证", "T3828_LABEL_TEACHER"},
		{"work", "工作证", "T3828_LABEL_WORK"},
		{"other", "其他证件", "T3828_LABEL_OTHER"},
		{"", "第二证件", "T3828_LABEL_FALLBACK_EMPTY"},
		{"bogus", "第二证件", "T3828_LABEL_FALLBACK_UNKNOWN"},
		{"  student  ", "学生证", "T3828_LABEL_TRIM"},
	}
	for _, tc := range cases {
		got := secondDocTypeLabel(tc.raw)
		t.Logf("%s=%d", tc.tok, boolToken3828(got == tc.want))
		require.Equal(t, tc.want, got, "secondDocTypeLabel(%q)", tc.raw)
	}
}

func TestFaceReviewSecondDocType3828_NotifyMatrix(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	operatorID := uuid.New().String()

	type fixture struct {
		name        string
		otherType   *string
		action      string
		wantTitle   string
		wantContent string
		wantReason  string
		knownType   bool
		tok         string
	}
	fixtures := []fixture{
		{
			name: "student-approve", otherType: strPtr3828("student"), action: "approve",
			wantTitle: "您的学生证认证已通过", wantContent: "您的学生证已审核通过",
			knownType: true, tok: "T3828_NOTIFY_STUDENT",
		},
		{
			name: "teacher-approve", otherType: strPtr3828("teacher"), action: "approve",
			wantTitle: "您的教职工证认证已通过", wantContent: "您的教职工证已审核通过",
			knownType: true, tok: "T3828_NOTIFY_TEACHER",
		},
		{
			name: "work-reject", otherType: strPtr3828("work"), action: "reject",
			wantTitle:   "您的工作证审核未通过，请重新提交",
			wantContent: "您的工作证审核未通过，请重新提交。原因：工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片",
			wantReason:  "工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片",
			knownType:   true, tok: "T3828_NOTIFY_WORK_REJECT",
		},
		{
			name: "other-approve", otherType: strPtr3828("other"), action: "approve",
			wantTitle: "您的其他证件认证已通过", wantContent: "您的其他证件已审核通过",
			knownType: true, tok: "T3828_NOTIFY_OTHER",
		},
		{
			name: "empty-fallback-approve", otherType: nil, action: "approve",
			wantTitle: "您的第二证件认证已通过", wantContent: "您的第二证件已审核通过",
			tok: "T3828_NOTIFY_FALLBACK_EMPTY",
		},
		{
			name: "unknown-fallback-reject", otherType: strPtr3828("bogus"), action: "reject",
			wantTitle:   "您的第二证件审核未通过，请重新提交",
			wantContent: "您的第二证件审核未通过，请重新提交。原因：第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片",
			wantReason:  "第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片",
			tok:         "T3828_NOTIFY_FALLBACK_UNKNOWN",
		},
	}

	noGenericForKnown := true
	noInternalCode := true
	noFaceCopy := true

	for i, fx := range fixtures {
		t.Run(fx.name, func(t *testing.T) {
			user := seedFaceReview3828User(t, db, fx.otherType)
			batch := seedFaceReview3828Batch(t, db, user.ID, time.Now().Add(-time.Duration(len(fixtures)-i)*time.Minute))
			router := faceReviewRouter(t, operatorID)

			body := map[string]interface{}{"action": fx.action}
			if fx.action == "reject" {
				body["reject_code"] = "id_photo_unclear"
			}
			w := postReview(t, router, batch.ID, body)
			require.Equal(t, http.StatusOK, w.Code, w.Body.String())

			notif := notificationsFor3828(t, db, user.ID)
			titleOK := notif.Title == fx.wantTitle
			contentOK := notif.Content == fx.wantContent
			t.Logf("%s=%d", fx.tok, boolToken3828(titleOK && contentOK))
			require.Equal(t, fx.wantTitle, notif.Title, fx.name)
			require.Equal(t, fx.wantContent, notif.Content, fx.name)

			reason := ""
			if fx.action == "reject" {
				reason = rejectReasonFor3828(t, db, batch.ID)
				require.Equal(t, fx.wantReason, reason, fx.name)
			}

			if fx.knownType {
				if strings.Contains(notif.Title, "第二证件") || strings.Contains(notif.Content, "第二证件") ||
					strings.Contains(reason, "第二证件") {
					noGenericForKnown = false
				}
			}
			allText := notif.Title + "\n" + notif.Content + "\n" + reason
			for _, code := range []string{"bogus", "student", "teacher", "work", "other"} {
				if strings.Contains(allText, code) {
					noInternalCode = false
				}
			}
			if strings.Contains(allText, "人脸") || strings.Contains(allText, "实名认证") {
				noFaceCopy = false
			}
		})
	}

	t.Logf("T3828_NO_GENERIC_FOR_KNOWN=%d", boolToken3828(noGenericForKnown))
	t.Logf("T3828_NO_INTERNAL_CODE=%d", boolToken3828(noInternalCode))
	t.Logf("T3828_NO_FACE_COPY=%d", boolToken3828(noFaceCopy))
	require.True(t, noGenericForKnown, "known second_doc types must not fall back to generic 第二证件")
	require.True(t, noInternalCode, "notifications must not leak internal english type codes")
	require.True(t, noFaceCopy, "second_doc notifications must not claim face/real-name results")
}
