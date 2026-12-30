package handlers

import (
	"net/http"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// Deposit-free eligibility rules (#3171, Owner 2026-12-07):
//   - both sides of the national ID card uploaded (id_photo_front/back),
//   - real-name identity verified by face check (face_verified),
//   - the second certificate uploaded (id_photo_other) and approved by staff
//     (id_photo_other_verified).
//
// The internal credit score and the student/teacher identity type no longer
// take part in the decision (#3171 deleted both conditions); they stay in the
// response as read-only display values only. The recommendation letter is
// retired (#3162).
//
// External credit-score providers are out of scope (docs/spec/features.md keeps
// the credit model as simulated/internal until an integration is agreed).

// DepositWaiverEligibility describes whether a user may apply for a
// deposit-free order, with machine-readable reasons for the frontend.
type DepositWaiverEligibility struct {
	Eligible             bool     `json:"eligible"`
	Reasons              []string `json:"reasons"`
	IdCardReady          bool     `json:"id_card_ready"`
	IdentityType         *string  `json:"identity_type"`
	FaceVerified         bool     `json:"face_verified"`
	IdPhotoOtherVerified bool     `json:"id_photo_other_verified"`
}

// depositWaiverPhotoPresent treats a NULL and an empty string as "not uploaded":
// an empty string must never pass the gate.
func depositWaiverPhotoPresent(photo *string) bool {
	return photo != nil && *photo != ""
}

// EvaluateDepositWaiverEligibility loads the user row and evaluates the #3171
// rules. Returns the eligibility descriptor; the user row must exist (callers
// ensure the local user beforehand).
func EvaluateDepositWaiverEligibility(db *gorm.DB, userID string) DepositWaiverEligibility {
	result := DepositWaiverEligibility{
		Eligible: true,
		Reasons:  []string{},
	}

	var user models.User
	if err := db.Select("id_photo_front, id_photo_back, face_verified, id_photo_other, id_photo_other_verified, id_photo_other_type").
		First(&user, "id = ?", userID).Error; err != nil {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "user_not_found")
		return result
	}

	result.IdentityType = user.IdPhotoOtherType
	result.FaceVerified = user.FaceVerified
	result.IdPhotoOtherVerified = user.IdPhotoOtherVerified
	// #3171 D1: 身份证正反面齐全才算实名证件就绪（缺任一面只报一次原因）。
	// #3827: 已认证用户审核完成后正反面已清理，仍视为证件就绪。
	result.IdCardReady = user.FaceVerified ||
		(depositWaiverPhotoPresent(user.IdPhotoFront) && depositWaiverPhotoPresent(user.IdPhotoBack))

	if !result.IdCardReady {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "id_card_photos_missing")
	}
	if !user.FaceVerified {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "face_not_verified")
	}
	// #3171: 第二证件不再区分类型，但必须先上传且经员工审核。
	if !depositWaiverPhotoPresent(user.IdPhotoOther) {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "second_doc_missing")
	}
	if !user.IdPhotoOtherVerified {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "second_doc_not_verified")
	}
	return result
}

// depositWaiverEligibilityMessage picks the user-facing message for the first
// failing reason. The full reason list travels separately in data.reasons.
var depositWaiverEligibilityMessage = []struct {
	reason  string
	message string
}{
	{"user_not_found", "免押资格校验失败：未找到您的用户资料，请先完善账户信息"},
	{"id_card_photos_missing", "零押金租赁需先上传身份证正反面照片"},
	{"face_not_verified", "零押金租赁需先完成实名认证"},
	{"second_doc_missing", "零押金租赁需先上传第二证件照片"},
	{"second_doc_not_verified", "零押金租赁需先完成第二证件审核"},
}

// depositWaiverMessageFor returns the message of the highest-priority reason and
// whether a message was found.
func depositWaiverMessageFor(reasons []string) (string, bool) {
	for _, entry := range depositWaiverEligibilityMessage {
		for _, reason := range reasons {
			if reason == entry.reason {
				return entry.message, true
			}
		}
	}
	return "", false
}

// checkDepositWaiverEligibility is the order-creation gate: returns the
// business code 40301 + message + machine-readable reasons when the user does
// not qualify (#3171). Callers respond with HTTP 403 and body code 40301.
func checkDepositWaiverEligibility(db *gorm.DB, userID string) (int, string, []string) {
	e := EvaluateDepositWaiverEligibility(db, userID)
	if e.Eligible {
		return 0, "", nil
	}
	msg, ok := depositWaiverMessageFor(e.Reasons)
	if !ok {
		// Fail closed: an unmapped reason must never render an empty message.
		msg = "免押资格校验失败：请先完善证件与实名认证信息"
	}
	return 40301, msg, e.Reasons
}

// GetDepositWaiverEligibility exposes the eligibility state to the frontend
// so the checkout can gate the deposit-free toggle with concrete reasons.
// The JWT carries the IAM sub — resolve the local user row without writes.
func GetDepositWaiverEligibility(c *gin.Context) {
	ctx := c.Request.Context()
	iamSub := middleware.GetUserID(ctx)
	if iamSub == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40001, "message": "请先登录"})
		return
	}
	db := database.GetDB().WithContext(ctx)

	// #2621 身份查询：查「我自己那行」用身份句柄；EvaluateDepositWaiverEligibility 仍用 db。
	var user models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", iamSub).First(&user).Error; err != nil {
		// No local profile yet — the onboarding flow must complete first.
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": DepositWaiverEligibility{
			Eligible: false,
			Reasons:  []string{"profile_not_ready"},
		}})
		return
	}
	result := EvaluateDepositWaiverEligibility(db, user.ID)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": result})
}
