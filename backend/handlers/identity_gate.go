package handlers

import (
	"net/http"

	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// BIZNeedIdentity is returned when an order is blocked by a missing identity
// prerequisite (#2037/#2040): ID photo missing and/or real name not verified.
const BIZNeedIdentity = 40310

// BIZNeedSecondDoc is returned when a reduced-deposit order is blocked because
// the second certificate has not been approved (#3161). Only the reduced tier
// uses this code; the zero tier keeps #3171's 40301 waiver gate.
const BIZNeedSecondDoc = 40313

const secondDocGateMessage = "差额押金需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核"

// checkSecondDocVerified reports whether the user's second certificate has
// been approved by staff. Read failures fail closed.
func checkSecondDocVerified(db *gorm.DB, userID string) bool {
	var u models.User
	if err := db.Select("id_photo_other_verified").First(&u, "id = ?", userID).Error; err != nil {
		return false
	}
	return u.IdPhotoOtherVerified
}

// requireSecondDocVerified writes the 40313 response and returns false when
// the second certificate is not approved; returns true otherwise.
func requireSecondDocVerified(c *gin.Context, db *gorm.DB, userID string) bool {
	if checkSecondDocVerified(db, userID) {
		return true
	}
	c.JSON(http.StatusForbidden, gin.H{
		"code":    BIZNeedSecondDoc,
		"message": secondDocGateMessage,
		"data":    gin.H{"reasons": []string{"second_doc_not_verified"}},
	})
	return false
}

// CheckIdentityForOrder returns (0, "", nil) when the user may place an order.
// Otherwise it returns the business code, a user-facing message and the
// machine-readable reasons (no_id_photo / not_verified) so the checkout can
// guide precisely.
func CheckIdentityForOrder(db *gorm.DB, userID string) (int, string, []string) {
	var u models.User
	if err := db.Select("face_verified, id_photo_front, id_photo_back").
		First(&u, "id = ?", userID).Error; err != nil {
		return BIZNeedIdentity, "请先完成实名认证", []string{"not_verified"}
	}
	var reasons []string
	// #3827: 已认证用户审核完成后证件照已被清理，不得再要求照片存在。
	if !u.FaceVerified {
		if u.IdPhotoFront == nil || *u.IdPhotoFront == "" || u.IdPhotoBack == nil || *u.IdPhotoBack == "" {
			reasons = append(reasons, "no_id_photo")
		}
		reasons = append(reasons, "not_verified")
	}
	if len(reasons) == 0 {
		return 0, "", nil
	}
	msg := "请先上传身份证照片并完成实名认证（平台审核通过后）再下单"
	if len(reasons) == 1 && reasons[0] == "no_id_photo" {
		msg = "请先上传身份证正反面照片"
	}
	// #2202: pending_review 期间（已提交自拍+视频待审核）提示审核中
	if len(reasons) == 1 && reasons[0] == "not_verified" && hasPendingFaceBatch(db, userID) {
		msg = "实名认证审核中，请等待审核通过后再下单"
	}
	return BIZNeedIdentity, msg, reasons
}

// hasPendingFaceBatch checks if user has a pending eligible face-capture batch (#2202).
// #3314/#3836: 只看有效**人脸**批次的 pending——second_doc 第二证件复审与
// legacy identity 批次待审不代表实名核身审核中，也不得计入「实名认证审核中」文案判定。
func hasPendingFaceBatch(db *gorm.DB, userID string) bool {
	var count int64
	applyFaceBatchEligibility(db.Model(&models.FaceCaptureBatch{})).
		Where("user_id = ? AND status = ?", userID, "pending").
		Count(&count)
	return count > 0
}

// requireIdentityForOrder writes the 40310 response and returns false when the
// user is blocked; returns true when the order may proceed.
func requireIdentityForOrder(c *gin.Context, db *gorm.DB, userID string) bool {
	bizCode, msg, reasons := CheckIdentityForOrder(db, userID)
	if bizCode == 0 {
		return true
	}
	c.JSON(http.StatusForbidden, gin.H{
		"code":    bizCode,
		"message": msg,
		"data":    gin.H{"reasons": reasons},
	})
	return false
}
