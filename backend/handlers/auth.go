package handlers

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

type AuthHandler struct {
	iamService *services.IAMService
	db         *gorm.DB
}

type TokenResponse struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int    `json:"expires_in"`
	TokenType    string `json:"token_type"`
}

func NewAuthHandler(db *gorm.DB) *AuthHandler {
	iamSvc := services.NewIAMService()
	return &AuthHandler{
		iamService: iamSvc,
		db:         db,
	}
}

func (h *AuthHandler) GetOIDCAuthorizationURL(c *gin.Context) {
	externalURL := services.GetIAMExternalURL()
	iamNs := os.Getenv("IAM_NAMESPACE")
	clientID := ""
	if iamNs != "" {
		clientID = iamNs + "_web"
	}
	if clientID == "" {
		clientID = os.Getenv("IAM_PC_CLIENT_ID")
	}
	if clientID == "" {
		clientID = os.Getenv("IAM_CLIENT_ID")
	}
	redirectURI := os.Getenv("EXTERNAL_WEB_URL")
	if redirectURI == "" {
		redirectURI = "http://localhost:5554"
	}
	redirectURI += "/callback"

	culture := middleware.GetCulture(c)
	authURL := externalURL + "/oauth/authorize?client_id=" + clientID + "&redirect_uri=" + redirectURI + "&response_type=code&culture=" + culture + "&noRegister=1"

	state := generateRandomState(32)
	c.SetCookie("oauth_state", state, 300, "/", "", false, false)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"authorization_url": authURL + "&state=" + state,
		},
	})
}

func generateRandomState(length int) string {
	const charset = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	bytes := make([]byte, length)
	if _, err := rand.Read(bytes); err != nil {
		return ""
	}
	for i := range bytes {
		bytes[i] = charset[int(bytes[i])%len(charset)]
	}
	return string(bytes)
}

func (h *AuthHandler) Callback(c *gin.Context) {
	code := c.Query("code")
	state := c.Query("state")

	var postBody struct {
		Code       string `json:"code"`
		State      string `json:"state"`
		ClientType string `json:"client_type"`
	}
	if c.Request.Method == "POST" {
		// #2881：无 body（io.EOF）保持既有语义——code/state/client_type 以 query 为准；
		// 坏 JSON / 类型错不再静默忽略，改为 400/40002 + bindmsg（D2/D3）。
		if err := c.ShouldBindJSON(&postBody); err != nil {
			if !errors.Is(err, io.EOF) {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
				return
			}
		} else {
			if code == "" {
				code = postBody.Code
			}
			if state == "" {
				state = postBody.State
			}
		}
	}

	if code == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少微信登录凭证，请重新授权",
		})
		return
	}

	// Note: State validation is currently disabled for cross-domain cookie compatibility.
	// The oauth_state cookie set by /api/auth/oidc/authorization-url is not reliably
	// sent by browsers when redirecting from IAM back to the callback.
	// TODO: Implement server-side state storage (e.g., Redis) for production.
	_ = state // Suppress unused variable warning

	c.SetCookie("oauth_state", "", -1, "/", "", false, false)

	redirectURI := os.Getenv("EXTERNAL_WEB_URL")
	if redirectURI == "" {
		redirectURI = "http://localhost:5554"
	}
	redirectURI += "/callback"

	clientType := c.Query("client_type")
	if clientType == "" {
		clientType = postBody.ClientType
	}
	if isMobileClientType(clientType) {
		if wxURI := os.Getenv("EXTERNAL_MOBILE_URL"); wxURI != "" {
			redirectURI = wxURI + "/callback"
		}
	}

	if referer := c.GetHeader("Referer"); os.Getenv("EXTERNAL_WEB_URL") != "" && referer != "" {
		if strings.Contains(referer, "wx.") || strings.Contains(referer, "wx-") {
			if wxURI := os.Getenv("EXTERNAL_MOBILE_URL"); wxURI != "" {
				redirectURI = wxURI + "/callback"
			}
		}
	}

	// Use app-specific credentials (not namespace) for code exchange
	iamNs := os.Getenv("IAM_NAMESPACE")
	appClientID := iamNs + "_web"
	appSecret := services.GetAppSecret(appClientID)
	if isMobileClientType(clientType) {
		appClientID = iamNs + "_wechat"
		appSecret = services.GetAppSecret(appClientID)
	}

	var tokenResp *services.TokenResponse
	var err error
	// Exchange code — must use app-level client_id to match OAuth authorize request
	// ExchangeCodeWithRedirect (namespace-level) uses wrong client_id, skip it entirely
	tokenResp, err = services.ExchangeCode(appClientID, appSecret, code, redirectURI)
	if err != nil {
		log.Printf("[Auth] Token exchange failed: client=%s redirectURI=%s error=%v", appClientID, redirectURI, err)
		if strings.Contains(err.Error(), "already used") {
			c.JSON(http.StatusOK, gin.H{
				"code":    20000,
				"message": "登录凭证已使用，请重新登录",
				"data":    gin.H{"relogin": true},
			})
			return
		}
		log.Printf("[Callback] failed to exchange code for token: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "微信登录凭证校验失败，请重新登录",
		})
		return
	}

	// Validate token and extract claims to get tenant_id
	claims, err := h.iamService.ValidateToken(tokenResp.AccessToken)
	if err != nil {
		// Still set token but with empty tenant_id - middleware can handle this
		c.Set("tenant_id", "")
	} else {
		// Set tenant_id in context from claims
		c.Set("tenant_id", claims.TenantID)

		// Sync IAM user to local users table (same pattern as WxLogin)
		var existing models.User
		if err := h.db.Where("iam_sub = ?", claims.UserID).First(&existing).Error; err != nil {
			tenantID := claims.TenantID
			if tenantID == "" {
				tenantID = "00000000-0000-0000-0000-000000000000"
			}
			orgID := claims.OrgID
			if orgID == "" {
				orgID = "00000000-0000-0000-0000-000000000000"
			}
			newUser := models.User{
				IAMSub:   claims.UserID,
				TenantID: tenantID,
				OrgID:    orgID,
				Name:     claims.Name,
				Role:     "USER",
				Status:   "active",
			}
			if createErr := h.db.Create(&newUser).Error; createErr != nil {
				log.Printf("[Auth] Failed to create local user for iam_sub %s: %v", claims.UserID, createErr)
			}
		}
	}

	// #2454 D3：PC 分支拒绝「空组织上下文」token。
	// 多组织账号在 IAM 未选择组织时会拿到 oid/tid 为空、无职能角色、零权限的
	// USER token；把它写进 cookie/localStorage 只会让首页渲染一半后 401 弹回登录。
	// 这里显式失败并给出可诊断文案（H5/小程序分支不受影响，见 D4）。
	isPCBranch := clientType != "wx" && clientType != "wechat" && clientType != "mobile"
	if err == nil && isPCBranch &&
		claims.TenantID == "" && claims.OrgID == "" &&
		len(claims.Roles) == 0 && claims.SysPerm == 0 && claims.CusPerm == 0 {
		log.Printf("[Auth] PC callback rejected empty org context: client=%s sub=%s", appClientID, claims.UserID)
		c.JSON(http.StatusBadGateway, gin.H{
			"code":    50202,
			"message": "登录上下文缺失（未选择组织），请重新登录",
		})
		return
	}

	// #2181: 统一设置/续期 PC 会话 cookie
	setAuthCookies(c, tokenResp)

	// #2456: PC 入口登记 idle 会话锚点；H5/小程序（client_type=wx 等）不登记，
	// 其令牌在 /auth/refresh 中不会命中 pc_sessions，保持既有续期语义（D5）。
	if !isMobileClientType(clientType) && claims != nil {
		h.registerPCSession(claims.UserID, tokenResp.RefreshToken)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": tokenResp,
	})
}

// isMobileClientType 报告回调/登录是否来自 H5（client_type=wx）或小程序通道。
// PC 与 H5 共用 /auth/callback，端判定必须以 client_type 为准（D2）。
func isMobileClientType(clientType string) bool {
	switch clientType {
	case "wx", "wechat", "mobile":
		return true
	default:
		return false
	}
}

// registerPCSession 登记/续期一条 PC 会话（#2456 D1）。
// refresh_token 或 iam_sub 缺失时跳过：没有会话键就无法在续期时执行 idle 校验，
// 不能写入半截记录。DB 失败仅告警，不阻断登录（登录凭证本身已由 IAM 判定）。
func (h *AuthHandler) registerPCSession(iamSub, refreshToken string) {
	if h.db == nil || iamSub == "" || refreshToken == "" {
		return
	}
	now := time.Now()
	refreshHash := services.HashRefreshToken(refreshToken)

	var existing models.PCSession
	err := h.db.Where("refresh_hash = ?", refreshHash).First(&existing).Error
	switch {
	case err == nil:
		if updateErr := h.db.Model(&models.PCSession{}).Where("id = ?", existing.ID).
			Updates(map[string]interface{}{
				"iam_sub":          iamSub,
				"last_activity_at": now,
				"revoked_at":       nil,
				"updated_at":       now,
			}).Error; updateErr != nil {
			log.Printf("[Auth] WARN: failed to touch pc_sessions id=%s: %v", existing.ID, updateErr)
		}
	case errors.Is(err, gorm.ErrRecordNotFound):
		row := models.PCSession{
			IAMSub:         iamSub,
			RefreshHash:    refreshHash,
			LastActivityAt: now,
		}
		if createErr := h.db.Create(&row).Error; createErr != nil {
			log.Printf("[Auth] WARN: failed to register pc session sub=%s: %v", iamSub, createErr)
		}
	default:
		log.Printf("[Auth] WARN: failed to look up pc session sub=%s: %v", iamSub, err)
	}
}

// findPCSession 按 refresh token 摘要查找 PC 会话；未命中返回 (nil, nil)，
// 调用方据此区分「非 PC 会话」（放行）与「读取失败」（报错）。
func (h *AuthHandler) findPCSession(refreshToken string) (*models.PCSession, error) {
	if h.db == nil || refreshToken == "" {
		return nil, nil
	}
	var row models.PCSession
	err := h.db.Where("refresh_hash = ?", services.HashRefreshToken(refreshToken)).First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &row, nil
}

// setAuthCookies 统一设置/续期 PC 会话 cookie（#2181）。
// 域按 Host 判定（cadenzayueqi.com / linxdeep.com 子域共享）；
// token maxAge = expires_in（<=0 回退 900s），refresh_token 30 天 httpOnly。
// 由 OAuth 回调、Token 刷新、账密登录共同调用，保证 cookie 生命周期与 token 同步。
func setAuthCookies(c *gin.Context, tokenResp *services.TokenResponse) {
	if tokenResp == nil || tokenResp.AccessToken == "" {
		return
	}
	c.SetSameSite(http.SameSiteLaxMode)

	cookieDomain := ""
	if c.Request.Host != "" {
		if strings.Contains(c.Request.Host, "cadenzayueqi.com") {
			cookieDomain = ".cadenzayueqi.com"
		} else if strings.Contains(c.Request.Host, "linxdeep.com") {
			cookieDomain = ".linxdeep.com"
		}
	}

	maxAge := tokenResp.ExpiresIn
	if maxAge <= 0 {
		maxAge = 900
	}
	c.SetCookie("token", tokenResp.AccessToken, maxAge, "/", cookieDomain, false, false)
	c.SetCookie("refresh_token", tokenResp.RefreshToken, 2592000, "/", cookieDomain, false, true)
}

// #3270: IAM is the authority for the cross-service account lockout. code
// 42300 is deliberately distinct from the two neighbouring "credential" codes:
//   - 42900 = this process counted too many failures (local cooldown);
//   - 40923 = password rejected, retry immediately;
//   - 42300 = IAM holds the account in a persistent lockout window, so the
//     caller must wait out the upstream window.
//
// Reusing 42900 would let a local cooldown shadow the authoritative seconds and
// reusing 40923 would tell the user to retry immediately (Decision Lock D1).
const codeIAMAccountLocked = 42300

// iamAccountLockedFallbackSeconds is the degraded Retry-After value used when
// the upstream `remaining_seconds` is missing/zero/negative. It is never a
// fabricated countdown: the message drops the number instead (D1).
const iamAccountLockedFallbackSeconds = 1

func iamAccountLockedMessage(remainingSeconds int) string {
	if remainingSeconds <= 0 {
		return "账号已锁定，请稍后重试"
	}
	return fmt.Sprintf("账号已锁定，请在 %d 秒后重试", remainingSeconds)
}

// writeIAMAccountLockedResponse is the single owner of the 423 contract shared
// by login and the account-cancel password confirmation. Both entry points must
// emit the exact same status/code/header/data shape so a client can render one
// lockout UI for either endpoint.
func writeIAMAccountLockedResponse(c *gin.Context, remainingSeconds int) {
	retryAfter := remainingSeconds
	if retryAfter <= 0 {
		retryAfter = iamAccountLockedFallbackSeconds
	}
	c.Header("Retry-After", strconv.Itoa(retryAfter))
	c.JSON(http.StatusLocked, gin.H{
		"code":    codeIAMAccountLocked,
		"message": iamAccountLockedMessage(remainingSeconds),
		"data": gin.H{
			"reason":              "account_locked",
			"retry_after_seconds": retryAfter,
		},
	})
}

func (h *AuthHandler) PostLogin(c *gin.Context) {
	var req struct {
		Identifier string `json:"identifier" binding:"required"`
		Password   string `json:"password" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// #3214: credential-attempt throttle (account + IP). The gate sits after body
	// parsing (so the 40002 binding contract is unchanged) and before IAM, so a
	// blocked attempt issues zero IAM calls.
	accountKey := passwordAttemptAccountKey(req.Identifier)
	clientIP := c.ClientIP()
	if decision := authPasswordThrottle.check(accountKey, clientIP); !decision.Allowed {
		log.Printf("[AuthThrottle] login blocked dimension=%s account=%s ip=%s retry_after=%s",
			decision.Dimension, authThrottleAccountLabel(accountKey), clientIP, decision.RetryAfter)
		writeAuthAttemptThrottleResponse(c, decision)
		return
	}

	tokenResp, err := h.iamService.IAMLogin(req.Identifier, req.Password)
	if err != nil {
		// #2080: distinguish credential/account failures from real parameter
		// errors — the old blanket 40001 rendered as 『请求参数有误』 and misled
		// users typing a case-mismatched or wrong password.
		var loginErr *services.IAMLoginError
		if errors.As(err, &loginErr) {
			log.Printf("[Login] IAM login failed identifier=%q status=%d code=%q", req.Identifier, loginErr.Status, loginErr.Code)
			switch loginErr.Status {
			case http.StatusUnauthorized:
				// #3214 D5: only "password rejected by IAM" counts; 403/410 and
				// transport failures never do.
				authPasswordThrottle.recordFailure(accountKey, clientIP)
				c.JSON(http.StatusUnauthorized, gin.H{"code": 40006, "message": "用户名或密码错误"})
			case http.StatusForbidden:
				c.JSON(http.StatusForbidden, gin.H{"code": 40007, "message": "账号未激活，请联系管理员"})
			case http.StatusGone:
				c.JSON(http.StatusGone, gin.H{"code": 40008, "message": "服务已停用，请联系管理员"})
			case http.StatusLocked:
				// #3270: IAM holds the authoritative lockout window. Not counted by
				// the local throttle: IAM did not compare the password, and a local
				// counter would surface its own cooldown instead of the upstream
				// seconds (Decision Lock D4).
				log.Printf("[Login] IAM account locked identifier=%q remaining=%ds",
					req.Identifier, loginErr.RemainingSeconds)
				writeIAMAccountLockedResponse(c, loginErr.RemainingSeconds)
			default:
				c.JSON(http.StatusBadGateway, gin.H{"code": 50001, "message": "登录服务暂不可用，请稍后重试"})
			}
			return
		}
		log.Printf("[Login] IAM login transport error identifier=%q err=%v", req.Identifier, err)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50001, "message": "登录服务暂不可用，请稍后重试"})
		return
	}

	// #3565: multi-context password login returns a selection response — never
	// set cookies or expose an access token before the user picks a context.
	if tokenResp.NeedsContextSelection {
		authPasswordThrottle.recordSuccess(accountKey)
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"needs_context_selection": true,
				"user_id":                 tokenResp.UserID,
				"contexts":                loginContextsPayload3565(h.db, tokenResp.UserID, tokenResp.Contexts),
				"exchange_token":          tokenResp.ExchangeToken,
			},
		})
		return
	}

	// #3601: guard against an IAM 200 response that carries neither a context
	// selection payload nor an access token (abnormal / version mismatch).
	// Never set cookies or return an empty-token success body.
	if tokenResp == nil || strings.TrimSpace(tokenResp.AccessToken) == "" {
		log.Printf("[Login] IAM returned empty access token without context selection identifier=%q", req.Identifier)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50001, "message": "登录服务暂不可用，请稍后重试"})
		return
	}

	// #2181: 账密登录同样设置会话 cookie（与 OAuth 回调一致）
	setAuthCookies(c, tokenResp)

	// #3214 D6: a successful login clears the account bucket (the IP bucket is
	// deliberately kept).
	authPasswordThrottle.recordSuccess(accountKey)

	// #2456 v2 D2: 账密登录**不是** PC 入口——`/auth/login` 的唯一调用方是小程序
	// （pages-weapp/login、account-select）。若在此登记 pc_sessions，小程序令牌会被
	// 静默套上 1h idle 策略（审计 Finding 1）。PC 会话只在 OAuth 回调登记。

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": tokenResp,
	})
}

func (h *AuthHandler) PostRegister(c *gin.Context) {
	var req struct {
		Nickname      string `json:"nickname" binding:"required"`
		Name          string `json:"name" binding:"required"`
		Phone         string `json:"phone" binding:"required"`
		Email         string `json:"email"`
		Password      string `json:"password"`
		WxCode        string `json:"wx_code"`
		ExchangeToken string `json:"exchange_token"`
		Ref           string `json:"ref"`
		AgreedTerms   bool   `json:"agreed_terms"` // #1923: 协议同意（必填）
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err, bindmsg.ScopePerson),
		})
		return
	}

	// #1923/#2285: 注册前必须勾选相关协议。
	if !req.AgreedTerms {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先阅读并同意相关协议"})
		return
	}
	log.Printf("[Consent] /auth/register: terms agreed (related_agreements)")

	// Username is derived from phone (#1638: registration no longer accepts
	// a username input; the legacy fallback is removed).
	userName := req.Phone
	if userName == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "请填写手机号",
		})
		return
	}

	// WeChat registration (#1571): no password required — identity comes from
	// the WeChat openid (bound via wx-bind afterwards). Generate a random
	// password only to satisfy IAM's non-empty password constraint; the user
	// never knows it and logs in via WeChat (Channel 3) instead.
	if req.Password == "" {
		req.Password = "wx_" + uuid.NewString()[:20]
	}

	// Create user in beaconiam via IAMClient (uses client credentials internally)
	iamClient := services.NewIAMClient()
	createReq := &services.CreateUserRequest{
		Username:       userName,
		Name:           req.Name,
		Phone:          req.Phone,
		Email:          req.Email,
		Password:       req.Password,
		SkipActivation: true,
	}
	if req.Nickname != "" {
		n := req.Nickname
		createReq.Nickname = &n
	}
	createResp, createErr := iamClient.CreateUser(createReq)
	if createErr != nil {
		// Map duplicate-key failures to a friendly 409 (never raw IAM text).
		if strings.Contains(createErr.Error(), "already exists") || strings.Contains(createErr.Error(), "conflict") {
			c.JSON(http.StatusConflict, gin.H{
				"code":    40900,
				"message": "该手机号或邮箱已注册，请直接登录",
			})
			return
		}
		log.Printf("[Register] CreateUser failed: %v", createErr)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "注册失败，请稍后重试",
		})
		return
	}

	// Bind the WeChat identity to the newly created IAM user. Prefer the
	// single-use exchange_token minted by wx-accounts (#1640/#1644): the raw
	// WeChat code is single-use and a pre-check via wx-accounts would consume
	// it (40163). wx_code is the fallback (H5 / expired token paths).
	// #1637 red-line fix: a WxBind failure MUST abort with the error surfaced
	// to the frontend — never log-and-continue (silent error swallowing).
	if req.ExchangeToken != "" || req.WxCode != "" {
		// #2016 S3: 绑定结果落 beaconiam wx_user_bindings（本地缓存列已废弃）
		_, bindErr := h.iamService.WxBind(req.ExchangeToken, req.WxCode, createResp.UserID)
		if bindErr != nil {
			log.Printf("[Register] WxBind failed for user %s: %v", createResp.UserID, bindErr)
			// Roll back the freshly created user so re-registration with the
			// same phone does not hit "already exists" (#1644).
			purgeErr := iamClient.PurgeUser(createResp.UserID)
			if purgeErr != nil {
				log.Printf("[Register] purge rollback failed for user %s: %v", createResp.UserID, purgeErr)
			}
			c.JSON(http.StatusConflict, gin.H{
				"code":    40900,
				"message": "微信绑定失败，请重试",
			})
			return
		}
	}

	// Login to get JWT via password grant
	tokenResp, loginErr := h.iamService.IAMLogin(userName, req.Password)
	if loginErr != nil {
		log.Printf("[PostRegister] IAM login after register failed: %v", loginErr.Error())
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "注册成功但自动登录失败，请手动登录",
		})
		return
	}
	// #3565: defensively resolve a multi-context response (normally a new user
	// has a single customer context). Never continue with an empty token.
	if tokenResp.NeedsContextSelection {
		selected, selErr := h.iamService.PasswordLoginSelect(tokenResp.ExchangeToken, "customer")
		if selErr != nil || selected == nil || selected.AccessToken == "" {
			log.Printf("[PostRegister] select customer context failed: %v", selErr)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "注册成功但自动登录失败，请手动登录",
			})
			return
		}
		tokenResp = selected
	}
	if tokenResp == nil || tokenResp.AccessToken == "" {
		log.Printf("[PostRegister] IAM login returned empty access token")
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "注册成功但自动登录失败，请手动登录",
		})
		return
	}

	// Sync to local users table
	claims, parseErr := h.iamService.ValidateToken(tokenResp.AccessToken)
	if parseErr == nil && claims.UserID != "" {
		var existing models.User
		if h.db.Where("iam_sub = ?", claims.UserID).First(&existing).Error != nil {
			tenantID := claims.TenantID
			if tenantID == "" {
				tenantID = "00000000-0000-0000-0000-000000000000"
			}
			orgID := claims.OrgID
			if orgID == "" {
				orgID = "00000000-0000-0000-0000-000000000000"
			}
			newUser := models.User{
				IAMSub:              claims.UserID,
				TenantID:            tenantID,
				OrgID:               orgID,
				Username:            userName,
				Name:                req.Name,
				Phone:               req.Phone,
				Email:               req.Email,
				Role:                "USER",
				Status:              "active",
				IsProfileCompleted:  true,
				OnboardingCompleted: true, // registration collects all onboarding fields (#1597)
			}
			if createErr := h.db.Create(&newUser).Error; createErr != nil {
				log.Printf("[Register] Failed to create local user for iam_sub %s: %v", claims.UserID, createErr)
			} else {
				refCode := newUser.ID[:8]
				h.db.Model(&newUser).Update("ref_code", refCode)
				// Membership registration gift points (#1533/#3402): single source helper.
				giftPoints := getMembershipGiftPoints(h.db)
				if giftPoints > 0 {
					giftPointsCents := models.FromYuan(giftPoints)
					// #1947 Sub-D / #1983: 建乐币批次（批次 SUM 为余额唯一真源，不再写 promo_points 快照）
					if _, berr := services.CreatePointsBatch(h.db, newUser.ID, services.PointBatchSourceSignup, "registration", giftPointsCents); berr != nil {
						log.Printf("[Register] create signup points batch failed: %v", berr)
					}
					h.db.Create(&models.PointsTransaction{
						ID:          uuid.New().String(),
						UserID:      newUser.ID,
						TenantID:    newUser.TenantID,
						Type:        "registration",
						Amount:      giftPointsCents,
						Description: "会员注册赠点",
						CreatedAt:   time.Now(),
					})
				}
				if req.Ref != "" && req.Ref != refCode {
					if referrer := findActiveReferrerByRefCode(h.db, req.Ref); referrer != nil {
						h.db.Create(&models.Referral{
							ReferrerID: referrer.ID,
							RefereeID:  newUser.ID,
							RefCode:    req.Ref,
							Status:     "registered",
						})
						// Referrer registration bonus (#1534): credit
						// gift_policies.referral_reg_points (#1945: 由
						// membership_gift_ratios 迁入) per the referrer's level.
						if policy := services.GetGiftPolicyByLevel(h.db, levelIDOrZero(referrer.MembershipLevelID)); policy != nil && policy.ReferralRegPoints > 0 {
							regCents := models.FromYuan(policy.ReferralRegPoints)
							// #1947 Sub-D / #1983: 建推荐奖励批次（批次 SUM 为余额唯一真源）
							if _, berr := services.CreatePointsBatch(h.db, referrer.ID, services.PointBatchSourceReferral, "referral_reg", regCents); berr != nil {
								log.Printf("[Register] create referral points batch failed: %v", berr)
							}
							h.db.Create(&models.PointsTransaction{
								ID:          uuid.New().String(),
								UserID:      referrer.ID,
								TenantID:    referrer.TenantID,
								Type:        "referral_reg",
								Amount:      regCents,
								Description: fmt.Sprintf("介绍新用户注册奖励 %s", newUser.Username),
								CreatedAt:   time.Now(),
							})
						}
					}
				}
			}
		}
	}

	membershipFee := 99.0
	var feeSetting models.SystemSetting
	if err := h.db.Where("setting_key = ?", "membership_fee").First(&feeSetting).Error; err == nil {
		if v, perr := strconv.ParseFloat(feeSetting.SettingValue, 64); perr == nil {
			membershipFee = v
		}
	}

	// #2181: 注册自动登录同样设置会话 cookie（与 OAuth 回调一致）
	setAuthCookies(c, tokenResp)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"access_token":   tokenResp.AccessToken,
			"token_type":     tokenResp.TokenType,
			"expires_in":     tokenResp.ExpiresIn,
			"refresh_token":  tokenResp.RefreshToken,
			"membership_fee": membershipFee, // registration fee (#1532)
		},
	})
}

func (h *AuthHandler) WxLogin(c *gin.Context) {
	var req struct {
		Code          string `json:"code" binding:"required"`
		EncryptedData string `json:"encrypted_data"`
		IV            string `json:"iv"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg（中文点名，不回传 Go/JSON 内部措辞）
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// Channel 1 (weapp one-click): has encryptedData + iv → decrypt phone → find/create USER
	if req.EncryptedData != "" && req.IV != "" {
		// user_id is unknown at this point (login not yet resolved); pass empty
		// so IAM resolves the session_key via the openid path (single-binding
		// compatible). Multi-account flows go through wx-accounts + select
		// (frontend #1639) instead.
		phoneResp, err := h.iamService.WxPhone(req.EncryptedData, req.IV, "")
		if err != nil {
			log.Printf("[WxLogin] wx-phone decrypt failed: %v", err.Error())
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "解密微信手机号失败，请重试",
			})
			return
		}

		phone, _ := phoneResp["purePhoneNumber"].(string)
		if phone == "" {
			phone, _ = phoneResp["phoneNumber"].(string)
		}

		if phone == "" {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "未能获取到手机号，请重新授权",
			})
			return
		}

		// Try IAM wx-login to get/authenticate existing user
		tokenResp, wxErr := h.iamService.WxLogin(req.Code)
		isNew := false

		if wxErr != nil {
			// IAM doesn't know this user yet — create locally
			user := models.User{
				Name:               "微信用户" + phone[len(phone)-4:],
				Phone:              phone,
				Role:               "USER",
				Status:             "active",
				IsProfileCompleted: false,
			}
			if err := h.db.Create(&user).Error; err != nil {
				log.Printf("[WxLogin] failed to create user: %v", err.Error())
				c.JSON(http.StatusInternalServerError, gin.H{
					"code":    50000,
					"message": "创建用户失败，请稍后重试",
				})
				return
			}

			// Issue local JWT for this new user
			guestToken, tokenErr := h.iamService.CreateGuestToken()
			if tokenErr != nil {
				log.Printf("[WxLogin] failed to issue token: %v", tokenErr.Error())
				c.JSON(http.StatusInternalServerError, gin.H{
					"code":    50000,
					"message": "签发登录凭证失败，请稍后重试",
				})
				return
			}
			isNew = true

			c.JSON(http.StatusOK, gin.H{
				"code": 20000,
				"data": gin.H{
					"token":      guestToken.AccessToken,
					"token_type": guestToken.TokenType,
					"expires_in": guestToken.ExpiresIn,
					"user": gin.H{
						"id":                   user.ID,
						"name":                 user.Name,
						"phone":                user.Phone,
						"role":                 "USER",
						"is_profile_completed": false,
					},
					"is_new": isNew,
				},
			})
			return
		}

		if tokenResp != nil && tokenResp.AccessToken != "" {
			claims, parseErr := h.iamService.ValidateToken(tokenResp.AccessToken)
			if parseErr == nil && claims.UserID != "" {
				var existingUser models.User
				if h.db.Where("iam_sub = ?", claims.UserID).First(&existingUser).Error != nil {
					log.Printf("[WxLogin] Channel 1: iam_sub=%s not found locally, returning binding error", claims.UserID)
					c.JSON(http.StatusConflict, gin.H{
						"code":    40900,
						"message": "微信账号绑定异常，请重新绑定。如已绑定请重新登录 Web 端账号后再次尝试。",
					})
					return
				}
				// Disabled users are blocked from login (#1545).
				if existingUser.Status == "disabled" {
					log.Printf("[WxLogin] Channel 1: user %s is disabled, blocking login", claims.UserID)
					c.JSON(http.StatusForbidden, gin.H{
						"code":    40300,
						"message": "该账户已被禁用，请联系平台管理员",
					})
					return
				}
			}
		}

		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"token":      tokenResp.AccessToken,
				"token_type": tokenResp.TokenType,
				"expires_in": tokenResp.ExpiresIn,
				"is_new":     isNew,
			},
		})
		return
	}

	// Channel 3 (silent guest): only code, no encryptedData → try IAM, fallback to GUEST
	tokenResp, err := h.iamService.WxLogin(req.Code)
	if err == nil && tokenResp != nil && tokenResp.AccessToken != "" {
		// IAM recognized this user — sync and return IAM token
		claims, parseErr := h.iamService.ValidateToken(tokenResp.AccessToken)
		if parseErr == nil && claims.UserID != "" {
			isNew := false
			var existingUser models.User
			if h.db.Where("iam_sub = ?", claims.UserID).First(&existingUser).Error != nil {
				// IAM has this user but the local cache is missing (e.g. a fresh
				// WeChat identity after an appid switch) — create the local cache
				// record and treat the login as a new user so the client can
				// proceed to the registration/profile-complete page.
				tenantID := claims.TenantID
				if tenantID == "" {
					tenantID = "00000000-0000-0000-0000-000000000000"
				}
				orgID := claims.OrgID
				if orgID == "" {
					orgID = "00000000-0000-0000-0000-000000000000"
				}
				localUser := models.User{
					IAMSub:   claims.UserID,
					TenantID: tenantID,
					OrgID:    orgID,
					Name:     claims.Name,
					Role:     "USER",
					Status:   "active",
					IsShadow: true,
				}
				if err := h.db.Create(&localUser).Error; err != nil {
					log.Printf("[WxLogin] Channel 3: failed to create local user %s: %v", claims.UserID, err)
					log.Printf("[WxLogin] failed to create user: %v", err.Error())
					c.JSON(http.StatusInternalServerError, gin.H{
						"code":    50000,
						"message": "创建用户失败，请稍后重试",
					})
					return
				}
				log.Printf("[WxLogin] Channel 3: created local cache for new IAM user %s", claims.UserID)
				isNew = true
			}
			c.JSON(http.StatusOK, gin.H{
				"code": 20000,
				"data": gin.H{
					"token":      tokenResp.AccessToken,
					"token_type": tokenResp.TokenType,
					"expires_in": tokenResp.ExpiresIn,
					"is_new":     isNew,
				},
			})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"token":      tokenResp.AccessToken,
				"token_type": tokenResp.TokenType,
				"expires_in": tokenResp.ExpiresIn,
				"is_new":     false,
			},
		})
		return
	}

	// IAM doesn't know this user → create GUEST locally
	guestToken, tokenErr := h.iamService.CreateGuestToken()
	if tokenErr != nil {
		log.Printf("[WxLogin] failed to issue guest token: %v", tokenErr.Error())
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "签发游客登录凭证失败，请稍后重试",
		})
		return
	}

	log.Printf("[WxLogin] Channel 3: IAM unknown user -> GUEST token issued (is_new=true, client should go to registration)")

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"token":      guestToken.AccessToken,
			"token_type": guestToken.TokenType,
			"expires_in": guestToken.ExpiresIn,
			"is_new":     true,
			"user": gin.H{
				"role": "GUEST",
			},
		},
	})
}

// WxAccounts returns all accounts bound to the WeChat openid (login routing 0/1/N).
func (h *AuthHandler) WxAccounts(c *gin.Context) {
	code := c.Query("code")
	if code == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少微信登录凭证，请重新授权",
		})
		return
	}

	result, err := h.iamService.WxAccounts(code)
	if err != nil {
		status, msg := wxAuthErrorMessage(err)
		c.JSON(status, gin.H{
			"code":    50000,
			"message": msg,
		})
		return
	}
	log.Printf("[WxAccounts] openid=%s accounts=%d", result.OpenID, len(result.Accounts))

	// #2027 S1 (B1): contexts + is_customer come from IAM (customer is a role on
	// the root-org member relation). Fall back to the org/tenant heuristic only
	// when IAM did not supply them (older IAM builds).
	// #3243 D1–D4：先把全部账户的登录点条目（含 legacy 账户级）合成一个集合，调用
	// 一次 finalizeWxIdentityResponse（响应级消歧 → 同账户同 org_id 合并 → 徽标 →
	// 每账户排序），再按账户回填 contexts / label / rank / role_badges。
	// 消歧按账户各算一次会让多账户响应出现重名 label（#2455 回归）。
	entities := make([]*wxAccountEntity2455, 0, len(result.Accounts))
	allEntries := make([]wxIdentityEntry, 0, len(result.Accounts))
	for idx, a := range result.Accounts {
		isCustomer := a.IsCustomer
		if len(a.Contexts) == 0 {
			isCustomer = a.OrgID == "" && a.TenantID == ""
		}
		entity := &wxAccountEntity2455{
			account: map[string]interface{}{
				"user_id":     a.UserID,
				"name":        a.Name,
				"nickname":    a.Nickname,
				"role":        a.Role,
				"org_id":      a.OrgID,
				"tenant_id":   a.TenantID,
				"is_customer": isCustomer,
				"contexts":    []map[string]interface{}{},
			},
			isCustomer: isCustomer,
			legacy:     len(a.Contexts) == 0,
		}
		if entity.legacy {
			// Legacy（无 contexts）分支：账号只有一个登录点，account 级 tenant 就是它的
			// tenant，作为 sites 行缺失时的兜底是安全的（多上下文分支必须传 ""，见 Bug 4）。
			merchantName, siteName := merchantAndSiteName2455(h.db, a.OrgID, a.TenantID)
			entry := wxIdentityEntry{
				Account:      idx,
				UserID:       a.UserID,
				Type:         "org",
				OrgID:        a.OrgID,
				MerchantName: merchantName,
				SiteName:     siteName,
				Role:         a.Role,
				RoleCodes:    normalizeWxIdentityRoleCodes(a.Role, nil),
				Legacy:       true,
				AccountName:  a.Name,
				AccountNick:  a.Nickname,
			}
			if isCustomer {
				// 只有 type=customer 才是「顾客」；legacy 员工（is_customer=false、
				// org_id 空）走上面的基名回退，**不再**被写成「顾客」（D2）。
				entry = wxIdentityEntry{
					Account: idx, UserID: a.UserID, Type: "customer",
					RoleCodes: normalizeWxIdentityRoleCodes(a.Role, nil),
					Legacy:    true,
				}
			} else {
				// Staff accounts: enrich with merchant/site display names so the
				// account list can show the merchant/site parts (docs/cases/account-select.md).
				entity.account["merchant_name"] = merchantName
				entity.account["site_name"] = siteName
			}
			entity.entries = []wxIdentityEntry{entry}
		} else {
			entity.entries = wxIdentityEntriesForAccount2455(h.db, idx, a)
		}
		allEntries = append(allEntries, entity.entries...)
		entities = append(entities, entity)
	}

	perAccount := make([][]wxIdentityEntry, len(entities))
	for _, e := range finalizeWxIdentityResponse(allEntries) {
		perAccount[e.Account] = append(perAccount[e.Account], e)
	}

	// 回填：`accounts[]` 保持 IAM 返回序（api.md 的排序契约作用于每个账户的
	// `contexts[]`）；每个账户的 contexts 按 D3（rank → label → user_id）排列。
	accounts := make([]map[string]interface{}, 0, len(entities))
	for idx, entity := range entities {
		if entity.legacy {
			// 单登录点账户：account 级 label / rank / role_badges 来自同一响应集合。
			if len(perAccount[idx]) > 0 {
				point := perAccount[idx][0]
				entity.account["label"] = point.Label
				entity.account["rank"] = wxIdentityRank(point.Type)
				entity.account["role_badges"] = point.RoleBadges
			}
		} else {
			entity.account["contexts"] = wxIdentityContextsJSON(perAccount[idx])
		}
		accounts = append(accounts, entity.account)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"openid":         result.OpenID,
			"accounts":       accounts,
			"exchange_token": result.ExchangeToken,
		},
	})
}

// merchantAndSiteName2455 resolves the display names used to disambiguate a
// staff identity: the merchant (tenant) name and the site name for one org.
// sites.name mirrors the IAM organization name (#2457) and merchants.name mirrors
// the merchant root organization name, so 「商户名 · 网点名」distinguishes two
// same-named sites that belong to different merchants (#2455 D4).
//
// fallbackTenantID is only for the legacy single-context path, where the
// account-level tenant really is that context's tenant. Multi-context callers
// must pass "" so a missing sites row degrades to the IAM org name instead of
// borrowing another context's merchant (#2455 Bug 4).
func merchantAndSiteName2455(db *gorm.DB, orgID, fallbackTenantID string) (merchantName, siteName string) {
	resolvedTenantID := fallbackTenantID
	if orgID != "" {
		var site struct {
			Name     string
			TenantID string
		}
		// sites.tenant_id is the authoritative merchant anchor (see CreateSite);
		// prefer it over the caller-supplied tenant id when the row exists.
		if err := db.Raw(
			"SELECT name, tenant_id FROM sites WHERE org_id = ? AND deleted_at IS NULL LIMIT 1", orgID,
		).Scan(&site).Error; err != nil {
			// Never swallow: a failed lookup silently degrades labels.
			log.Printf("[wxAuth] #2455 site lookup failed org_id=%s: %v", orgID, err)
		} else {
			siteName = site.Name
			if site.TenantID != "" {
				resolvedTenantID = site.TenantID
			}
		}
	}
	if resolvedTenantID != "" {
		if err := db.Raw("SELECT name FROM merchants WHERE tenant_id = ? LIMIT 1", resolvedTenantID).
			Scan(&merchantName).Error; err != nil {
			log.Printf("[wxAuth] #2455 merchant lookup failed tenant_id=%s: %v", resolvedTenantID, err)
		}
	}
	return merchantName, siteName
}

// #3243：旧的 wxIdentityLabel2455（「商户名 · 网点名」固定组合）已由
// wx_identity_display.go 的 wxIdentityLabelBase + disambiguateWxIdentityLabels
// 取代——label 组成只允许有一个 owner（基名 = IAM 组织名，冲突才升级）。

// wxAccountEntity2455 是 WxAccounts 组装响应时的中间形态：账户 JSON + 该账户的
// 登录点条目（legacy 单登录点也占一条，以便与 contexts 一起参与响应级消歧）。
type wxAccountEntity2455 struct {
	account    map[string]interface{}
	isCustomer bool
	legacy     bool
	entries    []wxIdentityEntry
}

// wxIdentityEntriesForAccount2455 attaches merchant/site display names and the
// D2 base label inputs to every login context of one account (#2455 R6, #3243 D2).
// IAM supplies org_id/org_name; the local mirror supplies the site + merchant
// names. Customer contexts keep the IAM label untouched.
//
// 消歧与排序**不在**这里做：作用域是整次响应（见 wx_identity_display.go 的
// finalizeWxIdentityResponse），按账户各算一次会让多账户页面出现重名。
func wxIdentityEntriesForAccount2455(db *gorm.DB, accountIdx int, a services.WxAccount) []wxIdentityEntry {
	if len(a.Contexts) == 0 {
		return nil
	}
	entries := make([]wxIdentityEntry, 0, len(a.Contexts))
	for _, ct := range a.Contexts {
		e := wxIdentityEntry{
			Account:         accountIdx,
			UserID:          a.UserID,
			Type:            ct.Type,
			OrgID:           ct.OrgID,
			OrgName:         ct.OrgName,
			Role:            ct.Role,
			FunctionalRoles: ct.FunctionalRoles,
			IAMLabel:        ct.Label,
			RoleCodes:       normalizeWxIdentityRoleCodes(ct.Role, ct.FunctionalRoles),
		}
		if ct.Type != "customer" && ct.OrgID != "" {
			// #2455 Bug 4 / D4：商户名只允许由**该 context 自身**（org → sites → tenant）解析。
			// account 级 a.TenantID 只属于其中一个 context；用它兜底会把**别的商户**名拼进
			// 本 context 的 label（甚至让两条 label 变成相同）。解析不到时保持空，
			// 由 wxIdentityLabelBase 回退该 context 自己的 IAM org_name（D2 规定的顺序）。
			e.MerchantName, e.SiteName = merchantAndSiteName2455(db, ct.OrgID, "")
		}
		entries = append(entries, e)
	}
	return entries
}

// wxIdentityContextsJSON 把（已消歧、已合并、已排序的）条目序列化为 contexts[]。
// org_name / merchant_name / site_name 始终保留，供排障与二级信息使用；
// rank / role_badges 是 D3/D4 下发给前端的机器可读展示契约。
func wxIdentityContextsJSON(entries []wxIdentityEntry) []map[string]interface{} {
	out := make([]map[string]interface{}, 0, len(entries))
	for _, e := range entries {
		item := map[string]interface{}{
			"type":             e.Type,
			"org_id":           e.OrgID,
			"org_name":         e.OrgName,
			"role":             e.Role,
			"functional_roles": e.FunctionalRoles,
			"label":            e.Label,
			"rank":             wxIdentityRank(e.Type),
			"role_badges":      e.RoleBadges,
		}
		if e.Type == "customer" || e.OrgID == "" {
			out = append(out, item)
			continue
		}
		item["merchant_name"] = e.MerchantName
		item["site_name"] = e.SiteName
		if e.OrgName == "" {
			// Keep org_name populated for the UI even on older IAM builds.
			item["org_name"] = e.SiteName
		}
		if label, _ := item["label"].(string); label == "" {
			item["label"] = e.OrgID
		}
		out = append(out, item)
	}
	return out
}

// wxAuthErrorMessage maps an IAM wx-auth API error to a user-friendly message.
// The raw error is always logged for diagnostics; the frontend only sees the
// mapped message (never internal IAM details).
func wxAuthErrorMessage(err error) (int, string) {
	var iamErr *services.IAMAPIError
	if errors.As(err, &iamErr) {
		switch iamErr.ErrorCode {
		case "account not active":
			return http.StatusForbidden, "账户已停用，请联系管理员"
		case "wx_user_not_found":
			return http.StatusNotFound, "该微信号尚未注册，请先注册"
		case "invalid wechat code":
			return http.StatusBadRequest, "微信登录凭证失效，请重试"
		}
		log.Printf("[wxAuth] IAM error mapped to generic: %v", err)
		return http.StatusInternalServerError, "微信登录失败，请稍后重试"
	}
	log.Printf("[wxAuth] non-IAM error: %v", err)
	return http.StatusInternalServerError, "微信登录失败，请稍后重试"
}

// WxLoginSelect signs in a chosen login identity (#2027 S1, B1).
// New callers pass `context` ("customer" or an org id); legacy callers pass
// `user_id` (multi-account selection). When the context is ambiguous the IAM
// responds with needs_context_selection, which is passed through to the client.
func (h *AuthHandler) WxLoginSelect(c *gin.Context) {
	var req struct {
		ExchangeToken string `json:"exchange_token" binding:"required"`
		UserID        string `json:"user_id"`
		Context       string `json:"context"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}
	if req.UserID == "" && req.Context == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少用户身份，请重新登录",
		})
		return
	}

	// Context-based selection (B1) takes precedence over legacy user_id.
	if req.Context != "" {
		outcome, err := h.iamService.WxLoginSelectContext(req.ExchangeToken, req.Context)
		if err != nil {
			status, code, msg := services.WxAuthError(err)
			c.JSON(status, gin.H{"code": code, "message": msg})
			return
		}
		if outcome.NeedsContextSelection {
			c.JSON(http.StatusOK, gin.H{
				"code": 20000,
				"data": gin.H{
					"needs_context_selection": true,
					"user_id":                 outcome.UserID,
					"contexts":                outcome.Contexts,
				},
			})
			return
		}
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": outcome})
		return
	}

	tokenResp, err := h.iamService.WxLoginSelect(req.ExchangeToken, req.UserID)
	if err != nil {
		status, code, msg := services.WxAuthError(err)
		c.JSON(status, gin.H{
			"code":    code,
			"message": msg,
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": tokenResp,
	})
}

func (h *AuthHandler) WxPhone(c *gin.Context) {
	var req struct {
		EncryptedData string `json:"encrypted_data" binding:"required"`
		IV            string `json:"iv" binding:"required"`
		UserID        string `json:"user_id"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	resp, err := h.iamService.WxPhone(req.EncryptedData, req.IV, req.UserID)
	if err != nil {
		log.Printf("[WxPhone] wx-phone failed: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "获取微信手机号失败，请重试",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": resp,
	})
}

func (h *AuthHandler) WxPhoneCode(c *gin.Context) {
	var req struct {
		Code string `json:"code" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	// Read WeChat credentials from env
	appID := os.Getenv("WX_APPID")
	appSecret := os.Getenv("WX_APPSECRET")
	if appID == "" || appSecret == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "服务端未配置微信登录参数，请联系管理员"})
		return
	}

	// Get WeChat access token
	tokenResp, err := http.Get(fmt.Sprintf("https://api.weixin.qq.com/cgi-bin/token?grant_type=client_credential&appid=%s&secret=%s", appID, appSecret))
	if err != nil {
		log.Printf("[WxPhoneCode] failed to get WeChat token: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "获取微信登录状态失败，请重试"})
		return
	}
	defer tokenResp.Body.Close()
	var tokenResult struct {
		AccessToken string `json:"access_token"`
		ErrCode     int    `json:"errcode"`
		ErrMsg      string `json:"errmsg"`
	}
	if err := json.NewDecoder(tokenResp.Body).Decode(&tokenResult); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解析微信登录状态失败，请重试"})
		return
	}
	if tokenResult.AccessToken == "" {
		log.Printf("[WxPhoneCode] WeChat token error: %v", tokenResult.ErrMsg)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "获取微信登录状态失败，请重试"})
		return
	}

	// Call getuserphonenumber API
	phoneReq := map[string]string{"code": req.Code}
	phoneBody, _ := json.Marshal(phoneReq)
	phoneResp, err := http.Post(
		fmt.Sprintf("https://api.weixin.qq.com/wxa/business/getuserphonenumber?access_token=%s", tokenResult.AccessToken),
		"application/json",
		bytes.NewBuffer(phoneBody),
	)
	if err != nil {
		log.Printf("[WxPhoneCode] failed to call WeChat phone API: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "调用微信手机号服务失败，请重试"})
		return
	}
	defer phoneResp.Body.Close()
	var phoneResult struct {
		ErrCode   int    `json:"errcode"`
		ErrMsg    string `json:"errmsg"`
		PhoneInfo struct {
			PhoneNumber     string `json:"phoneNumber"`
			PurePhoneNumber string `json:"purePhoneNumber"`
			CountryCode     string `json:"countryCode"`
		} `json:"phone_info"`
	}
	if err := json.NewDecoder(phoneResp.Body).Decode(&phoneResult); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解析微信手机号结果失败，请重试"})
		return
	}
	if phoneResult.ErrCode != 0 {
		log.Printf("[WxPhoneCode] WeChat phone error: %v", phoneResult.ErrMsg)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "获取微信手机号失败，请重试"})
		return
	}

	phone := phoneResult.PhoneInfo.PurePhoneNumber
	if phone == "" {
		phone = phoneResult.PhoneInfo.PhoneNumber
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"phone": phone},
	})
}

func (h *AuthHandler) Refresh(c *gin.Context) {
	var req struct {
		RefreshToken string `json:"refresh_token" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// #2456: PC 后台 idle timeout。仅当 refresh token 命中 pc_sessions 行时校验；
	// H5/小程序令牌没有本表行 → 完全保持既有续期语义（D5）。
	// 过期必须在调用 IAM 之前拒绝，避免为已静置超时的会话再签发 token。
	idleTimeout := services.PCSessionIdleTimeout()
	pcSession, sessionErr := h.findPCSession(req.RefreshToken)
	if sessionErr != nil {
		log.Printf("[Auth] failed to read pc session state: %v", sessionErr)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "读取登录会话失败，请重新登录",
		})
		return
	}
	if pcSession != nil && idleTimeout > 0 && time.Since(pcSession.LastActivityAt) > idleTimeout {
		c.JSON(http.StatusUnauthorized, gin.H{
			"code":    40110,
			"message": "登录已超时，请重新登录",
		})
		return
	}

	tokenResp, err := h.iamService.RefreshToken(req.RefreshToken)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "刷新登录凭证失败，请重新登录",
		})
		return
	}

	// #2456 v2 D3: 续期**不前移** last_activity_at——活动只由 POST /auth/pc-activity 记录。
	// 否则 PC 的 60s 后台轮询（通知中心滑窗续期）会把会话永久保活，idle 永不触发
	// （审计 Finding 2）。

	// #2181: 续期 cookie，使 cookie 生命周期与 token 同步
	setAuthCookies(c, tokenResp)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": tokenResp,
	})
}

// PCActivity 记录 PC 前台的用户交互活动（#2456 D3）。
// 活动信号只来自显式用户交互（前端 60s 节流上报）；后台轮询不计活动，
// 否则 60s 通知轮询会让 idle 永不触发。服务端再按 60s 节流一次，防止高频写入。
func (h *AuthHandler) PCActivity(c *gin.Context) {
	iamSub := middleware.GetUserID(c.Request.Context())
	if iamSub == "" {
		c.JSON(http.StatusUnauthorized, gin.H{
			"code":    40104,
			"message": "请先登录",
		})
		return
	}

	now := time.Now()
	result := h.db.Model(&models.PCSession{}).
		Where("iam_sub = ? AND last_activity_at <= ?", iamSub, now.Add(-services.PCActivityTouchThreshold)).
		Updates(map[string]interface{}{
			"last_activity_at": now,
			"updated_at":       now,
		})
	if result.Error != nil {
		log.Printf("[Auth] failed to record pc activity sub=%s: %v", iamSub, result.Error)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "记录登录活跃状态失败，请稍后重试",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"updated": result.RowsAffected},
	})
}
