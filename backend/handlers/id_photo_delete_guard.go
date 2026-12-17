package handlers

import (
	"log"
	"net/http"

	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// #3561: single source of truth for "unreturned rental" blocking ID photo
// deletion. Orders in these states still have an instrument in the customer's
// hands (in lease, expired/overdue, or return initiated but not yet accepted).
// States before handover (reserved/paid/pending_shipment/in_transit/shipped)
// and states after return acceptance (returned/completed/deposit_refunding/
// damage_appealing/pending_damage_response/transferred/cancelled) are excluded.
var unreturnedRentalOrderStatuses = []string{
	models.OrderStatusInLease,
	models.OrderStatusReturning,
	models.OrderStatusExpired,
}

const (
	unreturnedRentalCode          = 40900
	unreturnedRentalDeleteMessage = "您有乐器未归还，不允许删除"
)

// userHasUnreturnedRental reports whether the user has any order with an
// unreturned instrument. Errors are returned so callers can fail closed.
func userHasUnreturnedRental(db *gorm.DB, userID string) (bool, error) {
	var count int64
	if err := db.Model(&models.Order{}).
		Where("user_id = ? AND status IN ?", userID, unreturnedRentalOrderStatuses).
		Count(&count).Error; err != nil {
		return false, err
	}
	return count > 0, nil
}

// writeUnreturnedRentalBlocked writes the canonical 409/40900 rejection.
func writeUnreturnedRentalBlocked(c *gin.Context) {
	c.JSON(http.StatusConflict, gin.H{
		"code":    unreturnedRentalCode,
		"message": unreturnedRentalDeleteMessage,
	})
}

// guardUnreturnedRentalForDelete returns false after writing the response when
// the user still has an unreturned instrument (409) or the lookup fails (500).
// Callers must invoke it before any file/DB/audit/notification side effect.
func guardUnreturnedRentalForDelete(c *gin.Context, db *gorm.DB, userID string, logTag string) bool {
	hasRental, err := userHasUnreturnedRental(db, userID)
	if err != nil {
		log.Printf("[%s] check unreturned rental failed for %s: %v", logTag, userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询租赁状态失败，请稍后重试"})
		return false
	}
	if hasRental {
		writeUnreturnedRentalBlocked(c)
		return false
	}
	return true
}

// nextClearsExistingPhoto reports whether a PUT payload clears a photo that
// currently has a value (empty string while current is non-empty). Replacing
// with a new non-empty value or resubmitting the same value is not a clear.
func nextClearsExistingPhoto(current *string, next *string) bool {
	if next == nil {
		return false
	}
	cur := ""
	if current != nil {
		cur = *current
	}
	return normalizeMediaKey(cur) != "" && normalizeMediaKey(*next) == ""
}
