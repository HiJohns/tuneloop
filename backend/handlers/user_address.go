package handlers

import (
	"errors"
	"log"
	"net/http"
	"strings"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

type UserAddressHandler struct{}

func NewUserAddressHandler() *UserAddressHandler {
	return &UserAddressHandler{}
}

// resolveAddressUserID 解析并校验当前登录用户的本地 user_id（#1930）。
// 返回 (userID, httpStatus, message)：成功时 httpStatus=0；失败时调用方直接返回。
// 匿名（iam_sub 为空）→ 401；iam_sub 有值但无本地记录 → EnsureLocalUser 建/激 shadow user。
func resolveAddressUserID(c *gin.Context, db *gorm.DB) (string, int, string) {
	ctx := c.Request.Context()
	iamSub := middleware.GetUserID(ctx)
	if iamSub == "" {
		return "", http.StatusUnauthorized, "请先登录后再操作"
	}
	// #2621 身份查询：预检同样用身份句柄（域查询仍走 db）。
	var localUser models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", iamSub).First(&localUser).Error; err == nil {
		return localUser.ID, 0, ""
	}
	localID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		if strings.Contains(err.Error(), "no user ID") {
			return "", http.StatusUnauthorized, "请先登录后再操作"
		}
		// #2896: 上游英文原文只进日志，用户侧只给中文可行动文案（不静默吞错）。
		log.Printf("[user_address] EnsureLocalUser failed: %v", err)
		return "", http.StatusInternalServerError, "用户信息同步失败，请稍后重试"
	}
	return localID, 0, ""
}

// addressErrorCode maps a guard http status to the API error code.
func addressErrorCode(status int) int {
	if status == http.StatusUnauthorized {
		return 40001
	}
	return 50000
}

// addressGuard writes the error response itself when the guard fails.
func addressGuard(c *gin.Context, db *gorm.DB) (string, bool) {
	userID, status, msg := resolveAddressUserID(c, db)
	if status == 0 {
		return userID, true
	}
	c.JSON(status, gin.H{"code": addressErrorCode(status), "message": msg})
	return "", false
}

// addressWriteRequest is the shared payload of CreateAddress and UpdateAddress
// (api.md §8.10.2 / §8.10.3: 更新请求体同新增). Both write paths must run the
// same required-field predicate, so the body type is declared once (#2765).
type addressWriteRequest struct {
	RecipientName string `json:"recipient_name"`
	Phone         string `json:"phone"`
	Province      string `json:"province"`
	City          string `json:"city"`
	District      string `json:"district"`
	Detail        string `json:"detail"`
	PostalCode    string `json:"postal_code"`
	IsDefault     bool   `json:"is_default"`
}

// addressRequiredFields is the required set in message order (Decision Lock D1).
// `district` is intentionally absent: 直辖市/特别行政区 have no district level in
// the region data, so the field is legitimately empty (D2).
var addressRequiredFields = []struct {
	json string
	read func(addressWriteRequest) string
}{
	{"recipient_name", func(r addressWriteRequest) string { return r.RecipientName }},
	{"phone", func(r addressWriteRequest) string { return r.Phone }},
	{"province", func(r addressWriteRequest) string { return r.Province }},
	{"city", func(r addressWriteRequest) string { return r.City }},
	{"detail", func(r addressWriteRequest) string { return r.Detail }},
}

// firstBlankAddressField returns the JSON name of the first required field that
// is blank after trimming, or "" when every required field is present. The
// columns are NOT NULL with an empty-string default (migration 058), so only the
// application layer can reject empty values.
func firstBlankAddressField(req addressWriteRequest) string {
	for _, f := range addressRequiredFields {
		if strings.TrimSpace(f.read(req)) == "" {
			return f.json
		}
	}
	return ""
}

// addressValidationMessage renders the 40002 message through bindmsg (the single
// owner of field 称呼) and returns "" when the payload is acceptable. Only the
// first missing field is reported, so the order in addressRequiredFields is the
// reporting order (D1).
func addressValidationMessage(req addressWriteRequest) string {
	field := firstBlankAddressField(req)
	if field == "" {
		return ""
	}
	return "参数不合法：" + bindmsg.FieldLabel(field) + "不能为空"
}

// ListAddresses returns the current user's addresses, default first
func (h *UserAddressHandler) ListAddresses(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID, ok := addressGuard(c, db)
	if !ok {
		return
	}

	var addresses []models.UserAddress
	if err := db.Where("user_id = ?", userID).Order("is_default DESC, created_at DESC").Find(&addresses).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询收货地址失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list": addresses,
		},
	})
}

// CreateAddress creates a new address for the current user
func (h *UserAddressHandler) CreateAddress(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, ok := addressGuard(c, db)
	if !ok {
		return
	}

	var req addressWriteRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// Required-field check runs before the duplicate lookup and the transaction so
	// a rejected request writes nothing (no is_default reset side effect, D3).
	if msg := addressValidationMessage(req); msg != "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": msg})
		return
	}

	db = database.GetDB().WithContext(ctx)

	// #2979: the duplicate branch returns the existing row (`data.address_id` /
	// `data.address`) so the client can select it instead of retrying the create.
	// Without the structure the frontend could only match on the message text,
	// and would keep posting orders with an address that was never created.
	var existing models.UserAddress
	dupErr := db.Where("user_id = ? AND recipient_name = ? AND phone = ? AND detail = ?",
		userID, req.RecipientName, req.Phone, req.Detail).First(&existing).Error
	if dupErr == nil {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40900,
			"message": "该收货地址已存在",
			"data": gin.H{
				"address_id": existing.ID,
				"address":    existing,
			},
		})
		return
	}
	if !errors.Is(dupErr, gorm.ErrRecordNotFound) {
		// Never swallow the lookup failure: an empty 409 here would tell the user
		// "address exists" while the real cause is a DB error.
		log.Printf("[user_address] duplicate lookup failed: %v", dupErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询收货地址失败，请稍后重试"})
		return
	}

	tx := db.Begin()

	if req.IsDefault {
		if err := tx.Model(&models.UserAddress{}).Where("user_id = ?", userID).Update("is_default", false).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "重置默认地址失败，请稍后重试"})
			return
		}
	}

	addr := models.UserAddress{
		ID:            uuid.New().String(),
		UserID:        userID,
		RecipientName: req.RecipientName,
		Phone:         req.Phone,
		Province:      req.Province,
		City:          req.City,
		District:      req.District,
		Detail:        req.Detail,
		PostalCode:    req.PostalCode,
		IsDefault:     req.IsDefault,
		CreatedAt:     time.Now(),
		UpdatedAt:     time.Now(),
	}
	if err := tx.Create(&addr).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "新增收货地址失败，请稍后重试"})
		return
	}

	tx.Commit()

	c.JSON(http.StatusCreated, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data":    addr,
	})
}

// UpdateAddress updates an existing address
func (h *UserAddressHandler) UpdateAddress(c *gin.Context) {
	ctx := c.Request.Context()
	addrID := c.Param("id")

	db := database.GetDB().WithContext(ctx)
	userID, ok := addressGuard(c, db)
	if !ok {
		return
	}

	var req addressWriteRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// Same predicate as CreateAddress (#2765 D3): the update body is a full-field
	// overwrite, so an empty body would otherwise blank the five required columns.
	if msg := addressValidationMessage(req); msg != "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": msg})
		return
	}

	var addr models.UserAddress
	if err := db.Where("id = ? AND user_id = ?", addrID, userID).First(&addr).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "收货地址不存在或已删除"})
		return
	}

	tx := db.Begin()

	if req.IsDefault {
		if err := tx.Model(&models.UserAddress{}).Where("user_id = ? AND id != ?", userID, addrID).Update("is_default", false).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "重置默认地址失败，请稍后重试"})
			return
		}
	}

	updates := map[string]interface{}{
		"recipient_name": req.RecipientName,
		"phone":          req.Phone,
		"province":       req.Province,
		"city":           req.City,
		"district":       req.District,
		"detail":         req.Detail,
		"postal_code":    req.PostalCode,
		"is_default":     req.IsDefault,
		"updated_at":     time.Now(),
	}
	if err := tx.Model(&models.UserAddress{}).Where("id = ? AND user_id = ?", addrID, userID).Updates(updates).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "修改收货地址失败，请稍后重试"})
		return
	}

	tx.Commit()

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
	})
}

// SetDefaultAddress sets an address as default (clearing others)
func (h *UserAddressHandler) SetDefaultAddress(c *gin.Context) {
	ctx := c.Request.Context()
	addrID := c.Param("id")

	db := database.GetDB().WithContext(ctx)
	userID, ok := addressGuard(c, db)
	if !ok {
		return
	}

	var addr models.UserAddress
	if err := db.Where("id = ? AND user_id = ?", addrID, userID).First(&addr).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "收货地址不存在或已删除"})
		return
	}

	tx := db.Begin()

	if err := tx.Model(&models.UserAddress{}).Where("user_id = ?", userID).Update("is_default", false).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "重置默认地址失败，请稍后重试"})
		return
	}
	if err := tx.Model(&models.UserAddress{}).Where("id = ?", addrID).Update("is_default", true).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "设置默认地址失败，请稍后重试"})
		return
	}

	tx.Commit()

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
	})
}

// DeleteAddress deletes a user's address
func (h *UserAddressHandler) DeleteAddress(c *gin.Context) {
	ctx := c.Request.Context()
	addrID := c.Param("id")

	db := database.GetDB().WithContext(ctx)
	userID, ok := addressGuard(c, db)
	if !ok {
		return
	}

	result := db.Where("id = ? AND user_id = ?", addrID, userID).Delete(&models.UserAddress{})
	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "收货地址不存在或已删除"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
	})
}
