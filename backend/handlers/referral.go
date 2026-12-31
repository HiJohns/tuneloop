package handlers

import (
	"encoding/base64"
	"log"
	"net/http"
	"os"
	"strings"

	"github.com/gin-gonic/gin"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

type ReferralHandler struct{}

func NewReferralHandler() *ReferralHandler {
	return &ReferralHandler{}
}

// GetPromoQR returns the current user's referral code and QR URLs.
func (h *ReferralHandler) GetPromoQR(c *gin.Context) {
	ctx := c.Request.Context()
	// #2620：身份自查询——users.tenant_id 是 IAM 关系缓存，可能不等于 JWT tid；
	// 查「我自己那行」不得套用自动租户 scope（#2078 同款口径）。
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))
	userID := middleware.GetUserID(ctx)

	var user models.User
	if err := db.Where("iam_sub = ?", userID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40004, "message": "user not found"})
		return
	}

	if user.RefCode == "" {
		user.RefCode = userID[:8]
		db.Model(&user).Update("ref_code", user.RefCode)
	}

	wxURL := os.Getenv("EXTERNAL_MOBILE_URL")
	if wxURL == "" {
		wxURL = "http://localhost:5553"
	}
	// #2203: 推广落地改首页（不再强制进注册页）——邀请码由落地页捕获存本地，注册时消费
	h5URL := wxURL + "/?ref=" + user.RefCode

	var wxacodeBase64 *string
	accessToken, tokenErr := services.GetWxAccessToken()
	if tokenErr == nil {
		scene := "ref=" + user.RefCode
		imgData, err := services.GetWxacodeUnlimited(accessToken, scene, "pages-weapp/home/index", services.GetWxEnvVersion())
		if err == nil {
			b64 := base64.StdEncoding.EncodeToString(imgData)
			wxacodeBase64 = &b64
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"ref_code":       user.RefCode,
			"h5_url":         h5URL,
			"wxacode_base64": wxacodeBase64,
		},
	})
}

// LandingPage redirects to the SPA with a ref code for H5 referral flows.
func (h *ReferralHandler) LandingPage(c *gin.Context) {
	ref := c.Query("ref")
	wxURL := os.Getenv("EXTERNAL_MOBILE_URL")
	if wxURL == "" {
		wxURL = "http://localhost:5553"
	}
	// #2203: 落首页（邀请码由首页捕获）；不再带 open=profile-complete
	redirect := wxURL + "/?ref=" + ref
	c.Redirect(http.StatusFound, redirect)
}

// ListReferrals returns the referral list for the current user.
func (h *ReferralHandler) ListReferrals(c *gin.Context) {
	ctx := c.Request.Context()
	// #2620：身份自查询——users.tenant_id 是 IAM 关系缓存，可能不等于 JWT tid；
	// 查「我自己那行」不得套用自动租户 scope（#2078 同款口径）。
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))
	userID := middleware.GetUserID(ctx)

	var user models.User
	if err := db.Where("iam_sub = ?", userID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40004, "message": "user not found"})
		return
	}

	var referrals []models.Referral
	db.Where("referrer_id = ?", user.ID).Order("created_at desc").Find(&referrals)

	// #3302：顾客场合被推荐人展示名经唯一解析器（个人昵称 → 个人姓名）；
	// 一次批量查用户 + 一次批量解析，禁止逐行查询（N+1），也不得回退个人姓名以外的自写链。
	refereeIDs := make([]string, 0, len(referrals))
	seenReferee := make(map[string]bool, len(referrals))
	for _, r := range referrals {
		if r.RefereeID != "" && !seenReferee[r.RefereeID] {
			seenReferee[r.RefereeID] = true
			refereeIDs = append(refereeIDs, r.RefereeID)
		}
	}
	refereeByID := make(map[string]models.User, len(refereeIDs))
	refereeList := make([]models.User, 0, len(refereeIDs))
	if len(refereeIDs) > 0 {
		var referees []models.User
		if err := db.Select("id, iam_sub, name, nickname, username, tenant_id, org_id").
			Where("id IN ?", refereeIDs).Find(&referees).Error; err != nil {
			log.Printf("[Referral] load referees failed (count=%d): %v", len(refereeIDs), err)
		} else {
			for _, referee := range referees {
				refereeByID[referee.ID] = referee
				refereeList = append(refereeList, referee)
			}
		}
	}
	refereeNames := loadDisplayNamesForRowTenants(ctx, db, middleware.GetTenantID(ctx), displayAudience(ctx), refereeList, nil)

	type ReferralInfo struct {
		RefCode   string `json:"ref_code"`
		Name      string `json:"name"`
		CreatedAt string `json:"created_at"`
	}
	var list []ReferralInfo
	for _, r := range referrals {
		referee, ok := refereeByID[r.RefereeID]
		if !ok {
			continue
		}
		name := strings.TrimSpace(refereeNames[referee.ID])
		if name == "" {
			name = strings.TrimSpace(referee.Name)
		}
		list = append(list, ReferralInfo{
			RefCode:   r.RefCode,
			Name:      name,
			CreatedAt: r.CreatedAt.Format("2006-01-02 15:04"),
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"total": len(list),
			"list":  list,
		},
	})
}
