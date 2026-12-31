package handlers

import (
	"fmt"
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

// #3545: 第二证件复审通知不得复用人脸核身文案；registration 通知保持逐字不变。

func strPtr3545(s string) *string { return &s }

func boolToken3545(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

// seedFaceReviewNotify3545User 创建带证件照的目标用户（可带第二证件照与类型）。
func seedFaceReviewNotify3545User(t *testing.T, db *gorm.DB, withOther, faceVerified bool, otherType string) models.User {
	t.Helper()
	user := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "notify3545-" + uuid.NewString()[:8], Status: "active",
		Name:         "通知测试用户",
		IdPhotoFront: strPtr3545("/uploads/media/front.jpg"),
		IdPhotoBack:  strPtr3545("/uploads/media/back.jpg"),
		FaceVerified: faceVerified,
	}
	if withOther {
		user.IdPhotoOther = strPtr3545("/uploads/media/other.jpg")
	}
	if otherType != "" {
		user.IdPhotoOtherType = strPtr3545(otherType)
	}
	require.NoError(t, db.Create(&user).Error)
	return user
}

// seedFaceReviewNotify3545Batch 创建指定 kind 的 pending 复审批次。
func seedFaceReviewNotify3545Batch(t *testing.T, db *gorm.DB, userID, kind string, submittedAt time.Time) models.FaceCaptureBatch {
	t.Helper()
	batch := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: kind, Status: "pending",
		SubmittedAt: submittedAt, CreatedAt: submittedAt,
	}
	require.NoError(t, db.Create(&batch).Error)
	return batch
}

// notificationsFor3545 取该用户全部通知；断言恰好一条 id_verify 通知。
func notificationsFor3545(t *testing.T, db *gorm.DB, userID string) models.Notification {
	t.Helper()
	var notifs []models.Notification
	require.NoError(t, db.Where("user_id = ?", userID).Find(&notifs).Error)
	require.Len(t, notifs, 1, "审核结果应恰好产生一条通知")
	require.Equal(t, "id_verify", notifs[0].Type)
	return notifs[0]
}

func TestFaceReviewNotify3545_SecondDoc_Reject(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user := seedFaceReviewNotify3545User(t, db, true, true, "student")
	secondDoc := seedFaceReviewNotify3545Batch(t, db, user.ID, "second_doc", time.Now().Add(-time.Minute))
	registration := seedFaceReviewNotify3545Batch(t, db, user.ID, "registration", time.Now())
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, secondDoc.ID, map[string]interface{}{
		"action": "reject", "reason": "测试驳回", "reject_code": "other",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var secondDocAfter models.FaceCaptureBatch
	require.NoError(t, db.First(&secondDocAfter, "id = ?", secondDoc.ID).Error)
	require.Equal(t, "rejected", secondDocAfter.Status)
	require.NotNil(t, secondDocAfter.RejectReason)
	require.Contains(t, *secondDocAfter.RejectReason, "其他（见审核备注）")
	require.Contains(t, *secondDocAfter.RejectReason, "请按审核备注补充材料后重新提交")
	require.Contains(t, *secondDocAfter.RejectReason, "测试驳回")

	var registrationAfter models.FaceCaptureBatch
	require.NoError(t, db.First(&registrationAfter, "id = ?", registration.ID).Error)
	regPendingKept := registrationAfter.Status == "pending"

	var userAfter models.User
	require.NoError(t, db.First(&userAfter, "id = ?", user.ID).Error)
	require.True(t, userAfter.FaceVerified, "second_doc 驳回不得修改已通过的第一证件状态")

	notif := notificationsFor3545(t, db, user.ID)
	wantTitle := "您的学生证审核未通过，请重新提交"
	wantContent := "您的学生证审核未通过，请重新提交。原因：" + *secondDocAfter.RejectReason

	titleOK := notif.Title == wantTitle
	contentOK := notif.Content == wantContent
	noFaceCopy := notif.Title != "实名认证未通过，请重新采集" &&
		!strings.Contains(notif.Content, "人脸核身") &&
		!strings.Contains(notif.Content, "实名认证未通过") &&
		!strings.Contains(notif.Content, "实名认证已完成")
	ntypeOK := notif.Type == "id_verify"

	fmt.Printf("N3545_SD_REJECT_TITLE=%d\n", boolToken3545(titleOK))
	fmt.Printf("N3545_SD_REJECT_CONTENT=%d\n", boolToken3545(contentOK))
	fmt.Printf("N3545_SD_REJECT_NO_FACE_COPY=%d\n", boolToken3545(noFaceCopy))
	fmt.Printf("N3545_SD_REJECT_NTYPE=%d\n", boolToken3545(ntypeOK))
	fmt.Printf("N3545_SD_REJECT_REG_PENDING_KEPT=%d\n", boolToken3545(regPendingKept))

	require.Equal(t, wantTitle, notif.Title)
	require.Equal(t, wantContent, notif.Content)
	require.NotContains(t, notif.Title, "第二证件")
	require.NotContains(t, notif.Content, "第二证件")
	require.NotContains(t, notif.Title, "实名认证未通过，请重新采集")
	require.NotContains(t, notif.Content, "人脸核身")
	require.NotContains(t, notif.Content, "实名认证未通过")
	require.NotContains(t, notif.Content, "实名认证已完成")
	require.True(t, regPendingKept, "驳回 second_doc 不得影响同用户 registration pending 批次")
}

func TestFaceReviewNotify3545_SecondDoc_Approve(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user := seedFaceReviewNotify3545User(t, db, true, true, "teacher")
	secondDoc := seedFaceReviewNotify3545Batch(t, db, user.ID, "second_doc", time.Now())
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, secondDoc.ID, map[string]interface{}{"action": "approve"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var userAfter models.User
	require.NoError(t, db.First(&userAfter, "id = ?", user.ID).Error)
	require.True(t, userAfter.IdPhotoOtherVerified)
	require.True(t, userAfter.FaceVerified, "second_doc 通过不得修改已通过的第一证件状态")

	notif := notificationsFor3545(t, db, user.ID)
	wantTitle := "您的教职工证认证已通过"
	wantContent := "您的教职工证已审核通过"
	titleOK := notif.Title == wantTitle
	contentOK := notif.Content == wantContent
	noFaceCopy := !strings.Contains(notif.Title, "实名认证已通过") &&
		!strings.Contains(notif.Content, "人脸核身") &&
		!strings.Contains(notif.Content, "实名认证已通过") &&
		!strings.Contains(notif.Content, "实名认证已完成")
	ntypeOK := notif.Type == "id_verify"
	faceUnchanged := userAfter.FaceVerified

	fmt.Printf("N3545_SD_APPROVE_TITLE=%d\n", boolToken3545(titleOK))
	fmt.Printf("N3545_SD_APPROVE_CONTENT=%d\n", boolToken3545(contentOK))
	fmt.Printf("N3545_SD_APPROVE_NO_FACE_COPY=%d\n", boolToken3545(noFaceCopy))
	fmt.Printf("N3545_SD_APPROVE_NTYPE=%d\n", boolToken3545(ntypeOK))
	fmt.Printf("N3545_SD_APPROVE_FACE_UNCHANGED=%d\n", boolToken3545(faceUnchanged))

	require.Equal(t, wantTitle, notif.Title)
	require.Equal(t, wantContent, notif.Content)
	require.NotContains(t, notif.Title, "第二证件")
	require.NotContains(t, notif.Content, "第二证件")
	require.NotContains(t, notif.Title, "实名认证已通过")
	require.NotContains(t, notif.Content, "人脸核身")
	require.NotContains(t, notif.Content, "实名认证已通过")
	require.NotContains(t, notif.Content, "实名认证已完成")
	require.True(t, faceUnchanged)
}

func TestFaceReviewNotify3545_Registration_Approve(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user := seedFaceReviewNotify3545User(t, db, false, false, "")
	registration := seedFaceReviewNotify3545Batch(t, db, user.ID, "registration", time.Now())
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, registration.ID, map[string]interface{}{
		"action": "approve", "real_name": "张三", "id_card_no": "110101199001011234",
		"id_card_expire": "2035-12-31", "id_card_authority": "北京市公安局",
		"id_card_address": "北京市东城区XX街道1号", "name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	notif := notificationsFor3545(t, db, user.ID)
	titleOK := notif.Title == "实名认证已通过"
	contentOK := notif.Content == "您的人脸核身已审核通过，实名认证已完成"
	ntypeOK := notif.Type == "id_verify"

	fmt.Printf("N3545_REG_APPROVE_TITLE=%d\n", boolToken3545(titleOK))
	fmt.Printf("N3545_REG_APPROVE_CONTENT=%d\n", boolToken3545(contentOK))
	fmt.Printf("N3545_REG_NTYPE=%d\n", boolToken3545(ntypeOK))

	require.Equal(t, "实名认证已通过", notif.Title)
	require.Equal(t, "您的人脸核身已审核通过，实名认证已完成", notif.Content)
}

func TestFaceReviewNotify3545_Registration_Reject(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user := seedFaceReviewNotify3545User(t, db, false, false, "")
	registration := seedFaceReviewNotify3545Batch(t, db, user.ID, "registration", time.Now())
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, registration.ID, map[string]interface{}{
		"action": "reject", "reason": "证件模糊", "reject_code": "id_photo_unclear",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	wantRejectText := rejectReasonText("id_photo_unclear", "证件模糊")
	notif := notificationsFor3545(t, db, user.ID)
	titleOK := notif.Title == "实名认证未通过，请重新采集"
	contentOK := notif.Content == "您的人脸核身审核未通过，请重新采集。原因："+wantRejectText
	ntypeOK := notif.Type == "id_verify"

	fmt.Printf("N3545_REG_REJECT_TITLE=%d\n", boolToken3545(titleOK))
	fmt.Printf("N3545_REG_REJECT_CONTENT=%d\n", boolToken3545(contentOK))
	fmt.Printf("N3545_REG_NTYPE=%d\n", boolToken3545(ntypeOK))

	require.Equal(t, "实名认证未通过，请重新采集", notif.Title)
	require.Equal(t, "您的人脸核身审核未通过，请重新采集。原因："+wantRejectText, notif.Content)
}
