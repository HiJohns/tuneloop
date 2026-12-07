package handlers

import (
	"fmt"
	"net/http"
	"os"
	"strconv"
	"strings"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// Deposit-free eligibility rules (#1867, revised by #3162):
//   - verified real-name identity (face_verified)
//   - second certificate photo approved by staff (id_photo_other_verified);
//     the certificate type no longer matters (student/teacher retired)
//   - internal credit score >= DEPOSIT_WAIVER_MIN_CREDIT (default 600)
//
// The recommendation letter is retired (#3162) and is no longer a condition.
//
// External credit-score providers are out of scope (docs/spec/features.md keeps
// the credit model as simulated/internal until an integration is agreed).

const defaultDepositWaiverMinCredit = 600

// depositWaiverMinCredit reads the configurable credit-score threshold.
func depositWaiverMinCredit() int {
	if v := os.Getenv("DEPOSIT_WAIVER_MIN_CREDIT"); v != "" {
		if n, err := strconv.Atoi(strings.TrimSpace(v)); err == nil && n >= 0 {
			return n
		}
	}
	return defaultDepositWaiverMinCredit
}

// DepositWaiverEligibility describes whether a user may apply for a
// deposit-free order, with machine-readable reasons for the frontend.
type DepositWaiverEligibility struct {
	Eligible             bool     `json:"eligible"`
	Reasons              []string `json:"reasons"`
	IdentityType         *string  `json:"identity_type"`
	FaceVerified         bool     `json:"face_verified"`
	IdPhotoOtherVerified bool     `json:"id_photo_other_verified"`
	CreditScore          int      `json:"credit_score"`
	MinCreditScore       int      `json:"min_credit_score"`
}

// EvaluateDepositWaiverEligibility loads the user row and evaluates the
// #1867 rules. Returns the eligibility descriptor; the user row must exist
// (callers ensure the local user beforehand).
func EvaluateDepositWaiverEligibility(db *gorm.DB, userID string) DepositWaiverEligibility {
	minCredit := depositWaiverMinCredit()
	result := DepositWaiverEligibility{
		Eligible:       true,
		Reasons:        []string{},
		MinCreditScore: minCredit,
	}

	var user models.User
	if err := db.Select("face_verified, id_photo_other_type, id_photo_other_verified, credit_score").
		First(&user, "id = ?", userID).Error; err != nil {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "user_not_found")
		return result
	}

	result.FaceVerified = user.FaceVerified
	result.IdentityType = user.IdPhotoOtherType
	result.IdPhotoOtherVerified = user.IdPhotoOtherVerified
	result.CreditScore = user.CreditScore

	if !user.FaceVerified {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "face_not_verified")
	}
	// #3162: 第二证件不再区分类型 —— 只需证件已通过审核，不再要求 student/teacher。
	// #1925: 第二证件必须通过员工审核（自报类型本身从不构成资格）。
	if !user.IdPhotoOtherVerified {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "second_doc_not_verified")
	}
	if user.CreditScore < minCredit {
		result.Eligible = false
		result.Reasons = append(result.Reasons, "credit_below_threshold")
	}
	return result
}

// checkDepositWaiverEligibility is the order-creation gate: returns the
// business code 40301 + message when the user does not qualify (#1867).
// Callers respond with HTTP 403 and body code 40301.
func checkDepositWaiverEligibility(db *gorm.DB, userID string) (int, string) {
	e := EvaluateDepositWaiverEligibility(db, userID)
	if e.Eligible {
		return 0, ""
	}
	if len(e.Reasons) == 1 && e.Reasons[0] == "user_not_found" {
		return 40301, "免押资格校验失败：未找到您的用户资料，请先完善账户信息"
	}
	return 40301, fmt.Sprintf(
		"免押租赁需完成实名认证与第二证件认证，且信用分不低于 %d",
		e.MinCreditScore)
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
			Eligible:       false,
			Reasons:        []string{"profile_not_ready"},
			MinCreditScore: depositWaiverMinCredit(),
		}})
		return
	}
	result := EvaluateDepositWaiverEligibility(db, user.ID)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": result})
}
