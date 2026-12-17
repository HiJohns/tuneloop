package handlers

import (
	"log"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/middleware"
	"tuneloop-backend/services"
)

// #3565: password login multi-context selection, context listing and
// logged-in context switching.
//
// All context enrichment (label disambiguation, ordering, role_badges, rank)
// goes through the single display authority: wxIdentityEntry +
// finalizeWxIdentityResponse + wxIdentityContextsJSON (#3243). No second
// label/sort implementation is allowed here.

// loginContextsPayload3565 converts IAM contexts into the #3243 display payload.
func loginContextsPayload3565(db *gorm.DB, userID string, contexts []services.WxContext) []map[string]interface{} {
	entries := make([]wxIdentityEntry, 0, len(contexts))
	for _, ct := range contexts {
		e := wxIdentityEntry{
			Account:         0,
			UserID:          userID,
			Type:            ct.Type,
			OrgID:           ct.OrgID,
			OrgName:         ct.OrgName,
			Role:            ct.Role,
			FunctionalRoles: ct.FunctionalRoles,
			IAMLabel:        ct.Label,
			RoleCodes:       normalizeWxIdentityRoleCodes(ct.Role, ct.FunctionalRoles),
		}
		if ct.Type != "customer" && ct.OrgID != "" {
			e.MerchantName, e.SiteName = merchantAndSiteName2455(db, ct.OrgID, "")
		}
		entries = append(entries, e)
	}
	return wxIdentityContextsJSON(finalizeWxIdentityResponse(entries))
}

func bearerTokenFromRequest3565(c *gin.Context) string {
	authHeader := c.GetHeader("Authorization")
	if strings.HasPrefix(authHeader, "Bearer ") {
		return strings.TrimPrefix(authHeader, "Bearer ")
	}
	if token, err := c.Cookie("token"); err == nil && token != "" {
		return token
	}
	return ""
}

// PostLoginSelect handles POST /api/auth/login-select. Two modes:
//   - exchange_token present: consume a single-use password exchange token and
//     complete the multi-context password login;
//   - otherwise: switch the logged-in account's current context via IAM
//     select-org using the caller's bearer token.
func (h *AuthHandler) PostLoginSelect(c *gin.Context) {
	var req struct {
		ExchangeToken string `json:"exchange_token"`
		Context       string `json:"context" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}
	context := strings.TrimSpace(req.Context)

	var (
		tokenResp *services.TokenResponse
		err       error
	)
	if strings.TrimSpace(req.ExchangeToken) != "" {
		tokenResp, err = h.iamService.PasswordLoginSelect(req.ExchangeToken, context)
	} else {
		if middleware.GetUserID(c.Request.Context()) == "" {
			c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
			return
		}
		bearer := bearerTokenFromRequest3565(c)
		if bearer == "" {
			c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
			return
		}
		tokenResp, err = h.iamService.SelectOrgContext(bearer, context)
	}
	if err != nil {
		status, code, msg := services.LoginContextError(err)
		log.Printf("[LoginSelect] IAM call failed context=%q: %v", context, err)
		c.JSON(status, gin.H{"code": code, "message": msg})
		return
	}
	if tokenResp == nil || tokenResp.AccessToken == "" {
		log.Printf("[LoginSelect] IAM returned empty access token context=%q", context)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50001, "message": "登录服务暂不可用，请稍后重试"})
		return
	}
	setAuthCookies(c, tokenResp)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": tokenResp})
}

// LoginContexts handles GET /api/auth/login-contexts and proxies the IAM
// login-contexts query for the currently authenticated account.
func (h *AuthHandler) LoginContexts(c *gin.Context) {
	if middleware.GetUserID(c.Request.Context()) == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}
	bearer := bearerTokenFromRequest3565(c)
	if bearer == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}
	outcome, err := h.iamService.LoginContexts(bearer)
	if err != nil {
		status, code, msg := services.LoginContextError(err)
		log.Printf("[LoginContexts] IAM call failed: %v", err)
		c.JSON(status, gin.H{"code": code, "message": msg})
		return
	}
	if outcome == nil {
		log.Printf("[LoginContexts] IAM returned nil outcome")
		c.JSON(http.StatusBadGateway, gin.H{"code": 50001, "message": "登录服务暂不可用，请稍后重试"})
		return
	}
	userID := outcome.UserID
	if userID == "" {
		userID = middleware.GetUserID(c.Request.Context())
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"user_id":  userID,
			"contexts": loginContextsPayload3565(h.db, userID, outcome.Contexts),
		},
	})
}
