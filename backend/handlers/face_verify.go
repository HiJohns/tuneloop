package handlers

import (
	"log"
	"net/http"
	"regexp"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services/tencentcloud"

	"github.com/gin-gonic/gin"
)

var idCardRegex = regexp.MustCompile(`^\d{17}[\dX]$`)

type FaceVerifyHandler struct {
	provider tencentcloud.FaceVerifyProvider
}

func NewFaceVerifyHandler(provider tencentcloud.FaceVerifyProvider) *FaceVerifyHandler {
	return &FaceVerifyHandler{provider: provider}
}

// faceVerifyTokenRequest is the request body for POST /user/face-verify/token.
type faceVerifyTokenRequest struct {
	Name     string `json:"name" binding:"required"`
	IdCardNo string `json:"id_card_no" binding:"required"`
}

// Token requests a face-verification BizToken from Tencent Cloud and
// persists the user's real name + ID card number.
// POST /api/user/face-verify/token (userOptionalAuth)
func (h *FaceVerifyHandler) Token(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}

	var req faceVerifyTokenRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err, bindmsg.ScopePerson)})
		return
	}
	if !idCardRegex.MatchString(req.IdCardNo) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "身份证号格式不正确，应为 18 位（末位可为 X）"})
		return
	}

	bizToken, err := h.provider.GetToken(req.Name, req.IdCardNo)
	if err != nil {
		if err == tencentcloud.ErrNotConfigured {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40012, "message": "人脸核身服务未配置"})
			return
		}
		log.Printf("[FaceVerify] GetToken failed for user %s: %v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50001, "message": "获取人脸核身凭证失败：" + err.Error()})
		return
	}

	// Persist real name and id_card_no to the user record.
	db := database.GetDB().WithContext(ctx)
	updates := map[string]interface{}{
		"real_name":  req.Name,
		"id_card_no": req.IdCardNo,
		"updated_at": time.Now(),
	}
	if err := db.Model(&models.User{}).Where("iam_sub = ?", userID).Updates(updates).Error; err != nil {
		log.Printf("[FaceVerify] persist user info failed for %s: %v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50002, "message": "保存用户信息失败"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data": gin.H{
			"biz_token": bizToken,
		},
	})
}

// faceVerifyResultRequest is the request body for POST /user/face-verify/result.
type faceVerifyResultRequest struct {
	BizToken string `json:"biz_token" binding:"required"`
}

// Result queries the face-verification result from Tencent Cloud and
// marks the user as verified on success.
// POST /api/user/face-verify/result (userOptionalAuth)
func (h *FaceVerifyHandler) Result(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}

	var req faceVerifyResultRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	passed, similarity, err := h.provider.GetResult(req.BizToken)
	if err != nil {
		if err == tencentcloud.ErrNotConfigured {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40012, "message": "人脸核身服务未配置"})
			return
		}
		log.Printf("[FaceVerify] GetResult failed for user %s: %v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50003, "message": "获取人脸核身结果失败：" + err.Error()})
		return
	}

	if passed {
		db := database.GetDB().WithContext(ctx)
		now := time.Now()
		if err := db.Model(&models.User{}).Where("iam_sub = ?", userID).Updates(map[string]interface{}{
			"face_verified":      true,
			"face_verified_at":   now,
			"face_verify_method": "tencent", // #1807 阶段1: 自动核身来源标记（eid/faceid 通用）
			"updated_at":         now,
		}).Error; err != nil {
			log.Printf("[FaceVerify] persist verification failed for %s: %v", userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50004, "message": "保存核身结果失败"})
			return
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data": gin.H{
			"passed":     passed,
			"similarity": similarity,
		},
	})
}
