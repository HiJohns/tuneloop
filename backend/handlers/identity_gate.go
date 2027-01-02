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

// checkSecondDocVerified reports whether the user is in scenario 5 (primary
// verified + second certificate verified). Read failures fail closed.
func checkSecondDocVerified(db *gorm.DB, userID string) bool {
	var u models.User
	if err := db.Select("id, face_verified, id_photo_front, id_photo_back, id_photo_other, id_photo_other_type, id_photo_other_verified").First(&u, "id = ?", userID).Error; err != nil {
		return false
	}
	scenario, _, _ := deriveIdentityScenario(db, &u)
	return scenario == IdentityScenarioComplete
}

// secondDocGateMessageForScenario picks the scenario-specific user-facing copy.
// Pending/rejected copy must never say "未提供" (target semantics §1).
func secondDocGateMessageForScenario(db *gorm.DB, userID string) (string, []string) {
	var u models.User
	if err := db.Select("id, face_verified, id_photo_front, id_photo_back, id_photo_other, id_photo_other_type, id_photo_other_verified").
		First(&u, "id = ?", userID).Error; err != nil {
		return "请先完成实名认证", []string{"second_doc_not_verified"}
	}
	scenario, _, copyKey := deriveIdentityScenario(db, &u)
	if scenario == IdentityScenarioSecondDocPending {
		if copyKey == "second_doc_review_pending" {
			return "第二证件照审核中，请等待审核通过", []string{"second_doc_not_verified", "second_doc_pending"}
		}
		if copyKey == "second_doc_review_rejected" {
			return "第二证件审核未通过，请重新提交", []string{"second_doc_not_verified", "second_doc_rejected"}
		}
		return secondDocGateMessage, []string{"second_doc_not_verified"}
	}
	if scenario == IdentityScenarioSecondDocNone {
		return "请先上传第二证件照片并选择类型", []string{"second_doc_missing"}
	}
	return secondDocGateMessage, []string{"second_doc_not_verified"}
}

// requireSecondDocVerified writes the 40313 response and returns false unless
// the user is in scenario 5 (reduced-deposit second certificate gate).
func requireSecondDocVerified(c *gin.Context, db *gorm.DB, userID string) bool {
	if checkSecondDocVerified(db, userID) {
		return true
	}
	msg, reasons := secondDocGateMessageForScenario(db, userID)
	c.JSON(http.StatusForbidden, gin.H{
		"code":    BIZNeedSecondDoc,
		"message": msg,
		"data":    gin.H{"reasons": reasons},
	})
	return false
}

// CheckIdentityForOrder returns (0, "", nil) when the user may place an order.
// Scenarios 1/2 block all new rentals; scenarios 3/4/5 allow full-deposit
// orders (reduced/zero tiers additionally require scenario 5).
func CheckIdentityForOrder(db *gorm.DB, userID string) (int, string, []string) {
	var u models.User
	if err := db.Select("id, face_verified, id_photo_front, id_photo_back, id_photo_other, id_photo_other_type, id_photo_other_verified").
		First(&u, "id = ?", userID).Error; err != nil {
		return BIZNeedIdentity, "请先完成实名认证", []string{"not_verified"}
	}
	scenario, substate, _ := deriveIdentityScenario(db, &u)
	if scenario >= IdentityScenarioSecondDocNone {
		return 0, "", nil
	}
	var reasons []string
	if scenario == IdentityScenarioIncomplete {
		if !hasIdCardPair(&u) {
			reasons = append(reasons, "no_id_photo")
		}
		reasons = append(reasons, "not_verified")
		idStatus, _ := deriveIdVerifyStatusAndReason(db, &u)
		if idStatus == IdVerifyStatusRejected {
			reasons = append(reasons, "id_review_rejected")
		}
		msg := "请先上传身份证照片并完成实名认证（平台审核通过后）再下单"
		if len(reasons) == 1 && reasons[0] == "no_id_photo" {
			msg = "请先上传身份证正反面照片"
		}
		if idStatus == IdVerifyStatusRejected {
			msg = "实名认证未通过，请重新提交"
		}
		return BIZNeedIdentity, msg, reasons
	}
	reasons = append(reasons, "not_verified")
	switch substate {
	case IdentitySubstate2B:
		reasons = append(reasons, "id_review_pending")
		return BIZNeedIdentity, "实名认证审核中，请等待审核通过后再下单", reasons
	case IdentitySubstate2C:
		reasons = append(reasons, "id_review_rejected")
		return BIZNeedIdentity, "实名认证未通过，请重新提交", reasons
	default:
		return BIZNeedIdentity, "请先上传身份证照片并完成实名认证（平台审核通过后）再下单", reasons
	}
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
