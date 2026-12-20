package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	neturl "net/url"
	"os"
	"reflect"
	"sort"
	"strconv"
	"strings"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

type IAMProxyHandler struct {
	baseURL string
}

func NewIAMProxyHandler() *IAMProxyHandler {
	return &IAMProxyHandler{
		baseURL: services.GetIAMInternalURL(),
	}
}

// #2971: IAM 账户操作面（改号/改密、跨租户检索）的业务角色 + 权限位判据。
//
// 背景：#2934/#2958 只收口了「创建」面，同一 authRequired 组内仍有三处缺口：
//   - PUT  /api/iam/users/:id      改 name/email/phone/password（服务端 IAM 凭据，IAM 侧看不到调用方身份）
//   - GET  /api/iam/users/search   跨租户枚举 PII（原实现 database.GetDB() 无 ctx、无租户过滤）
//   - GET  /api/iam/users/lookup   无门控 + identifier 未转义
//
// 判据（与 #2934/#2958 同源：网点管理员不得直接操作用户账户，只能申请）：
//   - 写面：系统级角色（system_admin / platform_staff，#1964 口径）豁免；site_admin 一律拒；
//     其余角色按 user:update(bit18) fail-closed（位图缺失 = 拒绝，不沿用 sys_perm==0 直通）。
//   - 读面：仅 merchant_admin + 系统级角色；其余一律拒。
const iamAccountOpDenialMessage = "仅商户管理员可操作用户账户，请提交申请"

// respondIAMAccountOpDenied 输出 403 / 40301 + 固定中文（单一文案 owner）。
func respondIAMAccountOpDenied(c *gin.Context) {
	c.JSON(http.StatusForbidden, gin.H{
		"code":    40301,
		"message": iamAccountOpDenialMessage,
		"data":    gin.H{"need_apply": true},
	})
}

// isIAMSystemLevelRole：系统级角色按 #1964 口径放行（permissions.go isSystemLevelRole，
// iam.go GetVisibleOrgIDs 对二者返回 nil = 全量可见）。
func isIAMSystemLevelRole(ctx context.Context) bool {
	switch middleware.GetBusinessRole(ctx) {
	case middleware.BusinessRoleSystemAdmin, middleware.BusinessRolePlatformStaff:
		return true
	}
	return false
}

// iamUpdateUserDenied：写面判据。
func iamUpdateUserDenied(ctx context.Context) bool {
	if isIAMSystemLevelRole(ctx) {
		return false
	}
	if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleSiteAdmin {
		return true
	}
	return middleware.GetSysPerm(ctx)&(1<<middleware.SysPermUserUpdate) == 0
}

// iamAccountReadDenied：读面判据（search / lookup）。
func iamAccountReadDenied(ctx context.Context) bool {
	if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleMerchantAdmin {
		return false
	}
	return !isIAMSystemLevelRole(ctx)
}

// GET /api/iam/users/lookup?identifier=xxx - Query user by phone or email
func (h *IAMProxyHandler) LookupUser(c *gin.Context) {
	identifier := c.Query("identifier")
	if identifier == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "identifier is required",
		})
		return
	}

	// #2971: 读面门控——必须在任何 IAM 调用之前（参数校验 40002 优先于此，保持既有契约）。
	if iamAccountReadDenied(c.Request.Context()) {
		respondIAMAccountOpDenied(c)
		return
	}

	// Forward request to IAM
	// #2971: identifier 必须转义，否则含 & 的值会被截断成另一个查询参数。
	url := fmt.Sprintf("%s/api/v1/users/lookup?email=%s", h.baseURL, neturl.QueryEscape(identifier))
	req, err := http.NewRequest("GET", url, nil)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to create request: " + err.Error(),
		})
		return
	}

	// Add authentication header if available
	if token, err := c.Cookie("token"); err == nil {
		req.Header.Set("Authorization", "Bearer "+token)
	}

	client := &http.Client{}
	resp, err := client.Do(req)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to call IAM: " + err.Error(),
		})
		return
	}
	defer resp.Body.Close()

	// Read response body
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to read response: " + err.Error(),
		})
		return
	}

	// Wrap IAM response with unified format
	var response map[string]interface{}
	if err := json.Unmarshal(body, &response); err != nil {
		// If IAM returns non-JSON error, wrap it
		c.JSON(http.StatusOK, gin.H{
			"code":    50000,
			"message": string(body),
		})
		return
	}

	// Map IAM status codes to our code format
	var code int
	switch resp.StatusCode {
	case http.StatusOK:
		code = 20000
	case http.StatusNotFound:
		code = 40400
	case http.StatusBadRequest:
		code = 40000
	default:
		code = 50000
	}

	// Preserve IAM response in data if it was successful
	if code == 20000 {
		c.JSON(http.StatusOK, gin.H{
			"code": code,
			"data": response,
		})
	} else {
		// For errors, wrap IAM message
		message := "user not found"
		if msg, ok := response["message"].(string); ok && msg != "" {
			message = msg
		}
		c.JSON(http.StatusOK, gin.H{
			"code":    code,
			"message": message,
		})
	}
}

// GET /api/iam/users/search?q=xxx&limit=10&merchant_id=xxx - Fuzzy search users
func (h *IAMProxyHandler) SearchUsers(c *gin.Context) {
	q := c.Query("q")
	if q == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "q (search query) is required",
		})
		return
	}

	// Get limit parameter with default 10
	limitStr := c.DefaultQuery("limit", "10")
	limit := 10
	if l, err := strconv.Atoi(limitStr); err == nil && l > 0 && l <= 50 {
		limit = l
	}

	// Get tenant ID from context
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{
			"code":    40100,
			"message": "tenant not authenticated",
		})
		return
	}

	// #2971: 读面门控（仅 merchant_admin + 系统级角色可检索；认证层 401 先于角色层 403）。
	if iamAccountReadDenied(ctx) {
		respondIAMAccountOpDenied(c)
		return
	}

	merchantID := c.Query("merchant_id")

	// Perform fuzzy search in local users table.
	// #2971: 原实现 database.GetDB() 无 ctx、无租户过滤 → 任意登录员工可跨租户枚举 PII。
	// 这里跳过单列自动注入（ExplicitTenantScopeOnly），改为显式范围过滤（见下）。
	db := database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx))
	var users []models.User

	// Build fuzzy search query
	query := db.Where("deleted_at IS NULL")

	// #2971: 范围隔离——GetVisibleOrgIDs 对 system_admin/platform_staff 返回 nil（全量），
	// 其余角色返回 oid + 后代。users.tenant_id 是商户归属的稳定列（#2249 存在 nil UUID 存量行），
	// 因此同时按 tenant_id 与 org_id 双列过滤。
	if visibleOrgs, err := middleware.GetVisibleOrgIDs(ctx); err == nil && visibleOrgs != nil {
		query = query.Where("(tenant_id IN ? OR org_id IN ?)", visibleOrgs, visibleOrgs)
	}

	// Search in name, email, and phone fields
	searchPattern := "%" + q + "%"
	query = query.Where("name ILIKE ? OR email ILIKE ? OR phone ILIKE ?",
		searchPattern, searchPattern, searchPattern)

	// Limit results
	query = query.Limit(limit)

	// Execute query
	if err := query.Find(&users).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to search users: " + err.Error(),
		})
		return
	}

	// Build response
	var result []gin.H
	for _, user := range users {
		// Determine which field matched
		matchedField := ""
		if user.Name != "" && containsIgnoreCase(user.Name, q) {
			matchedField = "name"
		} else if user.Email != "" && containsIgnoreCase(user.Email, q) {
			matchedField = "email"
		} else if user.Phone != "" && containsIgnoreCase(user.Phone, q) {
			matchedField = "phone"
		}

		// Check if user is associated with merchant
		associated := false
		if merchantID != "" {
			var count int64
			db.Model(&models.SiteMember{}).
				Where("tenant_id = ? AND user_id = ? AND site_id IN (SELECT id FROM sites WHERE org_id = ?)",
					tenantID, user.ID, merchantID).
				Count(&count)
			associated = count > 0
		}

		result = append(result, gin.H{
			"id":            user.ID,
			"name":          user.Name,
			"email":         user.Email,
			"phone":         user.Phone,
			"matched_field": matchedField,
			"associated":    associated,
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"users": result,
		},
	})
}

// Helper function for case-insensitive substring check
func containsIgnoreCase(s, substr string) bool {
	return len(s) >= len(substr) &&
		(s == substr ||
			len(s) > len(substr) &&
				(containsIgnoreCaseHelper(s, substr) || containsIgnoreCaseHelper(reverse(s), reverse(substr))))
}

func containsIgnoreCaseHelper(s, substr string) bool {
	if len(substr) == 0 {
		return true
	}
	if len(s) < len(substr) {
		return false
	}
	// Simple case-insensitive check for ASCII
	for i := 0; i <= len(s)-len(substr); i++ {
		match := true
		for j := 0; j < len(substr); j++ {
			if toLower(s[i+j]) != toLower(substr[j]) {
				match = false
				break
			}
		}
		if match {
			return true
		}
	}
	return false
}

func toLower(b byte) byte {
	if b >= 'A' && b <= 'Z' {
		return b + 32
	}
	return b
}

func reverse(s string) string {
	runes := []rune(s)
	for i, j := 0, len(runes)-1; i < j; i, j = i+1, j-1 {
		runes[i], runes[j] = runes[j], runes[i]
	}
	return string(runes)
}

// #2958: POST /api/iam/users 是平台级「建号」端点（直接创建 IAM 账号 + 本地用户），
// 且当前前端无调用方。它的收口不沿用 RequireSysPerm 的 sys_perm==0 legacy 直通：
// 位图缺失时 fail-closed。业务角色判据与 #2934 同源（网点管理员只能申请加入）。
func iamCreateUserDenied(ctx context.Context) bool {
	if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleSiteAdmin {
		return true
	}
	return middleware.GetSysPerm(ctx)&(1<<middleware.SysPermUserCreate) == 0
}

// POST /api/iam/users - Create IAM user (JIT provisioning)
func (h *IAMProxyHandler) CreateUser(c *gin.Context) {
	var req struct {
		Email          string `json:"email"`
		Phone          string `json:"phone"`
		Name           string `json:"name" binding:"required"`
		Username       string `json:"username"`
		Password       string `json:"password"`
		Role           string `json:"role"`
		SkipActivation bool   `json:"skip_activation"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// Validate that at least email or phone is provided
	if req.Email == "" && req.Phone == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "email or phone is required",
		})
		return
	}

	// Get tenant ID from context (used for uniqueness check scope only)
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{
			"code":    40100,
			"message": "tenant not authenticated",
		})
		return
	}

	// #2958: 业务角色 + user:create 严格判定（fail-closed），必须早于任何 IAM 调用 /
	// 本地写入：一旦先建号再拒绝，就会留下 active 孤儿并占用手机号/邮箱。
	if iamCreateUserDenied(ctx) {
		respondSiteAdminDirectCreateDenied(c)
		return
	}

	// Check uniqueness: name, email, or phone
	db := database.GetDB().WithContext(ctx)
	var conflicts []gin.H
	seen := make(map[string]*models.User)      // userID -> user
	matchedFields := make(map[string][]string) // userID -> matched_fields

	addConflict := func(user *models.User, field string) {
		if _, exists := seen[user.ID]; !exists {
			seen[user.ID] = user
		}
		matchedFields[user.ID] = append(matchedFields[user.ID], field)
	}

	// Check name uniqueness
	if req.Name != "" {
		var existingUser models.User
		if err := db.Where("tenant_id = ? AND name = ? AND deleted_at IS NULL", tenantID, req.Name).First(&existingUser).Error; err == nil {
			addConflict(&existingUser, "name")
		}
	}

	// Check email uniqueness
	if req.Email != "" {
		var existingUser models.User
		if err := db.Where("tenant_id = ? AND email = ? AND deleted_at IS NULL", tenantID, req.Email).First(&existingUser).Error; err == nil {
			addConflict(&existingUser, "email")
		}
	}

	// Check phone uniqueness
	if req.Phone != "" {
		var existingUser models.User
		if err := db.Where("tenant_id = ? AND phone = ? AND deleted_at IS NULL", tenantID, req.Phone).First(&existingUser).Error; err == nil {
			addConflict(&existingUser, "phone")
		}
	}

	for userID, user := range seen {
		conflicts = append(conflicts, gin.H{
			"id":             userID,
			"name":           user.Name,
			"email":          user.Email,
			"phone":          user.Phone,
			"matched_fields": matchedFields[userID],
		})
	}

	// Return conflicts if any
	if len(conflicts) > 0 {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40900,
			"message": "user with same name, email, or phone already exists",
			"data": gin.H{
				"conflicts": conflicts,
			},
		})
		return
	}

	// Prepare request payload
	var initialPassword string
	callbackURL := os.Getenv("EXTERNAL_WEB_URL")
	if callbackURL == "" {
		callbackURL = fmt.Sprintf("http://%s", c.Request.Host)
	}
	reason := "您已被设为管理员"
	payload := map[string]interface{}{
		"email":    req.Email,
		"phone":    req.Phone,
		"name":     req.Name,
		"username": req.Username,
		"reason":   reason,
	}

	if req.SkipActivation {
		pwd := generatePassword()
		payload["password"] = pwd
		payload["skip_activation"] = true
		payload["send_notification_email"] = true
		payload["notification_lang"] = middleware.GetCulture(c)
		initialPassword = pwd
	} else {
		payload["callback_url"] = callbackURL
		payload["status"] = "pending"
	}

	if req.Password != "" {
		payload["password"] = req.Password
	}
	if req.Role != "" {
		payload["role"] = req.Role
	}

	jsonPayload, err := json.Marshal(payload)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to marshal payload: " + err.Error(),
		})
		return
	}

	// Forward to IAM
	url := fmt.Sprintf("%s/api/v1/users", h.baseURL)
	iamReq, err := http.NewRequest("POST", url, bytes.NewBuffer(jsonPayload))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to create request: " + err.Error(),
		})
		return
	}

	// Set headers
	iamReq.Header.Set("Content-Type", "application/json")
	if token, err := c.Cookie("token"); err == nil {
		iamReq.Header.Set("Authorization", "Bearer "+token)
	}

	client := &http.Client{}
	resp, err := client.Do(iamReq)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to call IAM: " + err.Error(),
		})
		return
	}
	defer resp.Body.Close()

	// Read response
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to read response: " + err.Error(),
		})
		return
	}

	// Try to parse IAM response to determine format
	var iamResponse map[string]interface{}
	if err := json.Unmarshal(body, &iamResponse); err != nil {
		// If can't parse, forward as-is
		c.Data(resp.StatusCode, resp.Header.Get("Content-Type"), body)
		return
	}

	// Check if IAM returned our expected format
	if _, exists := iamResponse["code"]; exists {
		// Already in our format, forward as-is
		c.Data(resp.StatusCode, resp.Header.Get("Content-Type"), body)
		return
	}

	// Check if IAM returned {status: "pending", user_id: "..."} format (or active for skip_activation)
	if status, hasStatus := iamResponse["status"]; hasStatus {
		if status == "pending" || status == "success" || status == "active" {
			if userID, hasUserID := iamResponse["user_id"]; hasUserID {
				iamUserID, ok := userID.(string)
				if !ok || iamUserID == "" {
					log.Printf("[IAM] IAM response has invalid or empty user_id field")
					c.JSON(http.StatusInternalServerError, gin.H{
						"code":    50000,
						"message": "IAM returned invalid user_id",
					})
					return
				}

				// Create local user record after IAM user creation
				localStatus := "pending"
				if req.SkipActivation {
					localStatus = "active"
				}
				localUserID, err := createLocalUserWithStatus(c, iamUserID, &req, localStatus)
				if err != nil {
					log.Printf("[IAM] Failed to create local user for IAM ID %s: %v", iamUserID, err)
					localUserID = iamUserID
				}

				respData := gin.H{
					"id":     localUserID,
					"iam_id": iamUserID,
					"status": localStatus,
				}
				if initialPassword != "" {
					respData["initial_password"] = initialPassword
				}

				c.JSON(http.StatusOK, gin.H{
					"code":    20000,
					"message": "success",
					"data":    respData,
				})
				return
			}
		}
	}

	// Unknown IAM format, forward response as-is
	c.Data(resp.StatusCode, resp.Header.Get("Content-Type"), body)
}

// createLocalUserWithStatus creates a local user record after IAM user creation.
func createLocalUserWithStatus(c *gin.Context, iamUserID string, req *struct {
	Email          string `json:"email"`
	Phone          string `json:"phone"`
	Name           string `json:"name" binding:"required"`
	Username       string `json:"username"`
	Password       string `json:"password"`
	Role           string `json:"role"`
	SkipActivation bool   `json:"skip_activation"`
}, status string) (string, error) {
	nilUUID := "00000000-0000-0000-0000-000000000000"
	localUserID := uuid.New().String()

	user := models.User{
		ID:          localUserID,
		IAMSub:      iamUserID,
		TenantID:    nilUUID,
		OrgID:       nilUUID,
		Name:        req.Name,
		Phone:       req.Phone,
		Email:       req.Email,
		CreditScore: 600,
		IsShadow:    true,
		Status:      status,
	}

	db := database.GetDB().WithContext(c.Request.Context())
	if err := db.Create(&user).Error; err != nil {
		return "", fmt.Errorf("failed to create local user: %w", err)
	}

	log.Printf("[IAM] Successfully created local user %s for IAM ID %s", localUserID, iamUserID)
	return localUserID, nil
}

// createLocalUser creates a local user record with "pending" status (backward compat).
func createLocalUser(c *gin.Context, iamUserID string, req *struct {
	Email          string `json:"email"`
	Phone          string `json:"phone"`
	Name           string `json:"name" binding:"required"`
	Username       string `json:"username"`
	Password       string `json:"password"`
	Role           string `json:"role"`
	SkipActivation bool   `json:"skip_activation"`
}) (string, error) {
	return createLocalUserWithStatus(c, iamUserID, req, "pending")
}

// UpdateIAMUser PUT /api/iam/users/:id - Update user via IAM
func (h *IAMProxyHandler) UpdateIAMUser(c *gin.Context) {
	userID := c.Param("id")
	if userID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "user id is required",
		})
		return
	}

	var req struct {
		Name     string `json:"name"`
		Email    string `json:"email"`
		Phone    string `json:"phone"`
		Password string `json:"password"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	ctx := c.Request.Context()

	// #2971: 顺序 = body 校验(40002) → tenant(401) → 角色位图(403) → IAM 调用。
	// 空 tid 若先过角色层会落到 system_admin 分支被豁免（fail-open）。
	if middleware.GetTenantID(ctx) == "" {
		c.JSON(http.StatusUnauthorized, gin.H{
			"code":    40100,
			"message": "tenant not authenticated",
		})
		return
	}
	if iamUpdateUserDenied(ctx) {
		respondIAMAccountOpDenied(c)
		return
	}

	callbackURL := os.Getenv("EXTERNAL_WEB_URL")
	if callbackURL == "" {
		callbackURL = fmt.Sprintf("http://%s", c.Request.Host)
	}

	iamClient := services.NewIAMClient()
	iamReq := &services.UpdateUserRequest{
		Name:        req.Name,
		Email:       req.Email,
		Phone:       req.Phone,
		Password:    req.Password,
		CallbackURL: callbackURL,
		OperatorID:  middleware.GetUserID(ctx),
	}

	if err := iamClient.UpdateUser(userID, iamReq); err != nil {
		log.Printf("[UpdateIAMUser] IAM UpdateUser failed for %s: %v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to update user in IAM: " + err.Error(),
		})
		return
	}

	db := database.GetDB().WithContext(ctx)
	localUpdates := map[string]interface{}{}
	if req.Name != "" {
		localUpdates["name"] = req.Name
	}
	if req.Phone != "" {
		localUpdates["phone"] = req.Phone
	}
	if len(localUpdates) > 0 {
		// #2249（S1）：users.tenant_id 是本地缓存，不可用于过滤（iam_sub 全局唯一）。
		// 原实现带 tenant_id 过滤时，零租户行在员工上下文下静默 0 行更新。
		res := db.Model(&models.User{}).Where("iam_sub = ?", userID).Updates(localUpdates)
		if res.Error != nil {
			log.Printf("[UpdateIAMUser] local cache update failed for iam_sub=%s: %v", userID, res.Error)
		} else if res.RowsAffected == 0 {
			log.Printf("[UpdateIAMUser] local cache update affected 0 rows for iam_sub=%s (row missing or unchanged)", userID)
		}
	}

	emailChanged := req.Email != ""
	responseData := gin.H{
		"id":     userID,
		"status": "success",
	}
	if emailChanged {
		responseData["email_confirmation"] = "pending"
		responseData["message"] = "Email change requires confirmation. IAM will send a confirmation email."
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data":    responseData,
	})
}

// InviteUserToMerchant POST /api/iam/users/:user_id/invite - Invite user to join merchant
func (h *IAMProxyHandler) InviteUserToMerchant(c *gin.Context) {
	userID := c.Param("user_id")
	merchantID := c.Query("merchant_id")

	if userID == "" || merchantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "user_id and merchant_id are required",
		})
		return
	}

	// In production: Call IAM API to associate user with organization
	// For now: return success response
	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "Invitation sent successfully",
		"data": gin.H{
			"user_id":     userID,
			"merchant_id": merchantID,
			"status":      "pending_invitation",
		},
	})
}

// GET /api/iam/organizations
func (h *IAMProxyHandler) ListOrganizations(c *gin.Context) {
	client := services.NewIAMClient()
	// Make sure user is authenticated
	userToken := services.ExtractUserToken(c)
	if userToken == "" {
		c.JSON(http.StatusUnauthorized, gin.H{
			"code":    40100,
			"message": "authentication required",
		})
		return
	}

	orgs, err := client.ListOrganizationsWithToken(userToken)
	if err != nil {
		log.Printf("[IAMProxy] ListOrganizations failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to fetch organizations: " + err.Error(),
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"data":    gin.H{"list": orgs},
		"message": "success",
	})
}

// POST /api/iam/organizations/sync
func (h *IAMProxyHandler) SyncOrganizations(c *gin.Context) {
	client := services.NewIAMClient()
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	operatorID := middleware.GetUserID(ctx)
	userToken := services.ExtractUserToken(c)

	// #2686 D3：管理员凭据由权威业务角色判定（middleware.GetBusinessRole），
	// 不得再用「租户 == 组织」的结构特征推断管理员——商户直属员工（IAM 关系
	// 角色 STAFF/WORKER）的 users.org_id 就是商户根组织，该特征对他们恒成立，
	// 于是本 handler 成了直属员工可触发的越权面（写 sites）。
	// 路由层 RequireSysPerm(organization:create) 保持不变（权限位 + 业务角色双门控）。
	if middleware.GetBusinessRole(ctx) != middleware.BusinessRoleMerchantAdmin {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40300,
			"message": "insufficient permissions",
		})
		return
	}

	// Log sync operation for audit
	log.Printf("[IAMProxy] SyncOrganizations triggered by operator: %s, tenant: %s", operatorID, tenantID)

	// Fetch organizations from IAM
	orgs, err := client.ListOrganizationsWithToken(userToken)
	if err != nil {
		log.Printf("[IAMProxy] SyncOrganizations: failed to list from IAM: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to fetch organizations from IAM: " + err.Error(),
		})
		return
	}

	db := database.GetDB().WithContext(ctx)
	var synced, skipped, conflicts int
	var details []gin.H

	// Map: IAM org_id -> local site_id (used for parent resolution)
	orgToSite := make(map[string]string)

	// Pass 1: Upsert each organization into sites table (without parent_id)
	userOrgID := middleware.GetOrgID(ctx)
	for _, org := range orgs {
		// Skip the merchant org itself (it's not a site)
		if org.ID == userOrgID {
			skipped++
			details = append(details, gin.H{"id": org.ID, "name": org.Name, "parent_id": org.ParentID, "kind": "merchant", "result": "skipped"})
			continue
		}
		// Only sync orgs under the current user's merchant org
		if org.ParentID == nil || *org.ParentID != userOrgID {
			skipped++
			details = append(details, gin.H{"id": org.ID, "name": org.Name, "parent_id": org.ParentID, "kind": "unknown", "result": "skipped"})
			continue
		}
		// Check if site already exists by org_id
		var existingSite models.Site
		err := db.Where("org_id = ?", org.ID).First(&existingSite).Error

		if err == gorm.ErrRecordNotFound {
			// Create new site
			site := models.Site{
				ID:       uuid.New().String(),
				Name:     org.Name,
				OrgID:    org.ID,
				TenantID: userOrgID,
				Type:     services.SiteTypeDirect, // #3260：IAM 同步新建站点必须是显式枚举（旧实现落空串）
				Status:   "active",
			}
			if err := db.Create(&site).Error; err != nil {
				log.Printf("[IAMProxy] SyncOrganizations: failed to create site %s: %v", org.Name, err)
				conflicts++
				continue
			}
			orgToSite[org.ID] = site.ID
			synced++
			details = append(details, gin.H{"id": org.ID, "name": org.Name, "parent_id": org.ParentID, "kind": "site", "result": "added"})
		} else if err == nil {
			// Site exists - update if different (IAM wins on conflict)
			needsUpdate := false
			if existingSite.Name != org.Name {
				needsUpdate = true
			}
			if existingSite.TenantID != userOrgID {
				needsUpdate = true
			}
			if needsUpdate {
				updates := map[string]interface{}{}
				if existingSite.Name != org.Name {
					updates["name"] = org.Name
				}
				if existingSite.TenantID != userOrgID {
					updates["tenant_id"] = userOrgID
				}
				if err := db.Model(&existingSite).Updates(updates).Error; err != nil {
					log.Printf("[IAMProxy] SyncOrganizations: failed to update site %s: %v", org.Name, err)
					conflicts++
					continue
				}
				synced++
				details = append(details, gin.H{"id": org.ID, "name": org.Name, "parent_id": org.ParentID, "kind": "site", "result": "updated"})
			} else {
				skipped++
				details = append(details, gin.H{"id": org.ID, "name": org.Name, "parent_id": org.ParentID, "kind": "site", "result": "existing"})
			}
		} else {
			log.Printf("[IAMProxy] SyncOrganizations: error checking existing site: %v", err)
			conflicts++
			details = append(details, gin.H{"id": org.ID, "name": org.Name, "parent_id": org.ParentID, "kind": "site", "result": "error"})
		}
	}

	// Pass 2: Resolve parent_id for all orgs that have one
	for _, org := range orgs {
		if org.ParentID == nil || *org.ParentID == "" {
			continue
		}

		// Find local site_id for the parent org
		parentSiteID, ok := orgToSite[*org.ParentID]
		if !ok {
			// Parent not in this sync batch, try DB lookup
			var parentSite models.Site
			if err := db.Where("org_id = ?", *org.ParentID).First(&parentSite).Error; err == nil {
				parentSiteID = parentSite.ID
			} else {
				log.Printf("[IAMProxy] SyncOrganizations: parent org %s not found for site %s", *org.ParentID, org.Name)
				continue
			}
		}

		parentUUID, err := uuid.Parse(parentSiteID)
		if err != nil {
			log.Printf("[IAMProxy] SyncOrganizations: invalid parent site ID %s: %v", parentSiteID, err)
			continue
		}

		if err := db.Model(&models.Site{}).Where("org_id = ?", org.ID).Update("parent_id", parentUUID).Error; err != nil {
			log.Printf("[IAMProxy] SyncOrganizations: failed to update parent_id for site %s: %v", org.Name, err)
		}
	}

	// Cleanup: mark stale local sites as deleted and remove duplicates
	var iamOrgIDs []string
	for _, org := range orgs {
		if org.ID != userOrgID && org.ParentID != nil && *org.ParentID == userOrgID {
			iamOrgIDs = append(iamOrgIDs, org.ID)
		}
	}
	query := db.Model(&models.Site{}).Where("tenant_id = ? AND status = 'active'", tenantID)
	if len(iamOrgIDs) > 0 {
		query = query.Where("org_id NOT IN ?", iamOrgIDs)
	}
	staleResult := query.Update("status", "inactive")
	if staleResult.RowsAffected > 0 {
		log.Printf("[IAMProxy] SyncOrganizations: marked %d stale sites as inactive", staleResult.RowsAffected)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "sync completed",
		"data": gin.H{
			"synced":    synced,
			"skipped":   skipped,
			"conflicts": conflicts,
			"details":   details,
		},
	})
}

// orgMeta (#2767 D2) is the per-organization datum the sync scope needs: the
// BFS depth inside the caller's hierarchy and the derived role level.
type orgMeta struct {
	parentID string
	depth    int
	level    string
}

// buildOrgClosure (#2767 D2) returns the caller org plus ALL of its descendants
// (breadth-first), together with each org's depth and role level.
//
// Only taking direct children (the pre-#2767 behaviour) missed site-level users:
// a site org is a grandchild of the merchant org, so those users matched nothing
// and fell back to the caller org — which is how merchant users ended up owned by
// the platform org. An empty/unavailable organization list degrades to
// {caller org} explicitly (no panic, no silent "everything is in scope").
func buildOrgClosure(orgs []services.Organization, callerOrg string) (map[string]bool, map[string]orgMeta) {
	meta := make(map[string]orgMeta, len(orgs))
	children := make(map[string][]string, len(orgs))
	for _, org := range orgs {
		parent := ""
		if org.ParentID != nil {
			parent = *org.ParentID
		}
		meta[org.ID] = orgMeta{parentID: parent, level: services.NormalizeOrgLevel(org.Type)}
		if parent != "" {
			children[parent] = append(children[parent], org.ID)
		}
	}

	inScope := make(map[string]bool, len(orgs))
	if callerOrg == "" {
		return inScope, meta
	}
	inScope[callerOrg] = true
	queue := []string{callerOrg}
	for len(queue) > 0 {
		current := queue[0]
		queue = queue[1:]
		depth := meta[current].depth
		ids := children[current]
		sort.Strings(ids) // deterministic traversal
		for _, id := range ids {
			if inScope[id] {
				continue
			}
			m := meta[id]
			m.depth = depth + 1
			meta[id] = m
			inScope[id] = true
			queue = append(queue, id)
		}
	}
	return inScope, meta
}

// deepestActiveOrg (#2767 D2) picks the most specific ACTIVE relation inside the
// caller's scope. Ties are broken by org id so the归属 never depends on the order
// IAM happens to return relations in (the old code took the first match).
func deepestActiveOrg(rels []services.OrgRelation, inScope map[string]bool, meta map[string]orgMeta) (string, string, bool) {
	bestID := ""
	bestRole := ""
	bestDepth := -1
	for _, rel := range rels {
		if !rel.IsActive || !inScope[rel.ID] {
			continue
		}
		depth := meta[rel.ID].depth
		if depth > bestDepth || (depth == bestDepth && rel.ID < bestID) {
			bestID = rel.ID
			bestRole = rel.Role
			bestDepth = depth
		}
	}
	if bestDepth < 0 {
		return "", "", false
	}
	return bestID, bestRole, true
}

// tenantIDForOrg (#2767 D1) maps an IAM organization to the local tenant: a site
// org resolves through its sites row (sites.org_id → sites.tenant_id, the #2508
// semantics); any other org (merchant root, platform org) is its own tenant.
//
// The caller's tenant is deliberately NOT consulted — deriving it from the caller
// is exactly the defect this Issue fixes.
func tenantIDForOrg(db *gorm.DB, orgID string) string {
	if orgID == "" {
		return ""
	}
	var tenantID string
	if err := db.Model(&models.Site{}).
		Where("org_id = ?", orgID).
		Order("created_at ASC").
		Limit(1).
		Select("tenant_id").
		Scan(&tenantID).Error; err != nil || tenantID == "" {
		return orgID
	}
	return tenantID
}

// findLocalUserForSync locates the local `users` row that mirrors an IAM account
// during a sync (#3168 B3).
//
// Only *live* rows are eligible: `deleted_at IS NULL` is applied outside the OR
// group so a soft-deleted row (a self-cancelled customer) can never be revived by
// rewriting its `iam_sub`; the explicit parentheses keep OR precedence from
// re-introducing it. A miss returns gorm.ErrRecordNotFound, which the caller
// already treats as "create the shadow row".
func findLocalUserForSync(db *gorm.DB, iamSub, email string) (*models.User, error) {
	var user models.User
	if err := db.Where("deleted_at IS NULL").
		Where(db.Where("iam_sub = ?", iamSub).Or("email = ?", email)).
		First(&user).Error; err != nil {
		return nil, err
	}
	return &user, nil
}

// POST /api/iam/users/sync
func (h *IAMProxyHandler) SyncUsers(c *gin.Context) {
	client := services.NewIAMClient()
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userToken := services.ExtractUserToken(c)

	log.Printf("[IAMProxy] SyncUsers: tenantID=%s", tenantID)

	role := middleware.GetRole(ctx)
	if role != "ADMIN" && role != "OWNER" {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40300,
			"message": "insufficient permissions",
		})
		return
	}

	users, err := client.ListUsersWithToken(userToken)
	if err != nil {
		log.Printf("[IAMProxy] SyncUsers: failed to list from IAM: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to fetch users from IAM: " + err.Error(),
		})
		return
	}

	log.Printf("[IAMProxy] SyncUsers: got %d users from IAM", len(users))

	db := database.GetDB().WithContext(ctx)
	var synced, skipped, conflicts int
	var details []gin.H

	// #2767 D2：作用域闭包 = 调用者 org 的**全部后代**（BFS），而不是只取直接子组织。
	// 只取直接子组织会漏掉网点级用户（网站 org 是商户 org 的孙子层），
	// 让他们匹配失败后回退到调用者 org —— 正是本单「商户用户被写进平台组织」的成因之一。
	userOrgID := middleware.GetOrgID(ctx)
	var iamOrgs []services.Organization
	if orgs, err := client.ListOrganizationsWithToken(userToken); err == nil {
		iamOrgs = orgs
	} else {
		// 显式降级：拿不到组织列表时闭包退化为 {caller org}，不静默当成「无父级」。
		log.Printf("[IAMProxy] SyncUsers: failed to list organizations, scope falls back to caller org %s: %v", userOrgID, err)
	}
	validOrgIDs, orgMetaByID := buildOrgClosure(iamOrgs, userOrgID)
	// #2626 D1/D4：派生需要组织级别，而 user_org_relations 只带关系角色 —— 组织类型
	// 从组织列表取（同一批次已拉取，无额外请求）。
	orgLevels := make(map[string]string, len(orgMetaByID))
	for orgID, orgMeta := range orgMetaByID {
		orgLevels[orgID] = orgMeta.level
	}

	// Upsert each user
	for _, user := range users {
		// #2114：跳过 IAM 侧非 active 用户（已标记删除/停用）——不复活已删除账户。
		if user.Status != "" && user.Status != "active" {
			skipped++
			details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": user.OrgID, "result": "skipped_inactive"})
			continue
		}
		// Determine the user's归属 org from its own IAM relations: the DEEPEST
		// active relation inside the caller's scope wins (#2767 D2), with org id
		// as the tie-breaker so the result never depends on IAM response order.
		matchedOrgID, matchedRole, matched := deepestActiveOrg(user.Organizations, validOrgIDs, orgMetaByID)
		if !matched {
			skipped++
			details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": user.OrgID, "result": "skipped"})
			continue
		}

		// #2767 D1/D3：本地 tenant 由用户自己的组织派生（网点 → sites.tenant_id，
		// 否则组织自身），**永不**取自调用者。派生租户与调用者租户不同 → 整行只读跳过，
		// 一条列都不写（含 name/phone/role/status），平台身份同步不会再改写商户用户。
		derivedTenant := tenantIDForOrg(db, matchedOrgID)
		if derivedTenant != tenantID {
			skipped++
			details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": matchedOrgID, "result": "skipped_out_of_tenant"})
			continue
		}
		// #3168：本地行匹配只认存活行（软删行不得被同步「复活」——注销后同邮箱的
		// 活跃账户必须自建新行，而不是改写已注销行的 iam_sub）。
		foundUser, err := findLocalUserForSync(db, user.ID, user.Email)
		existingUser := models.User{}
		if err == nil {
			existingUser = *foundUser
		}

		// #2626 D1/D2：本地 role/roles 是 IAM 的派生镜像 —— 由关系角色 + 组织级别
		// 经 DeriveRoles 统一派生。此前这里直接写 matchedRole（IAM 组织角色
		// ADMIN/STAFF），会把派生主角色覆写成 IAM 词汇，正是本单要消除的三套口径。
		mirror := services.DeriveRoles(orgLevels[matchedOrgID], matchedRole, nil)
		// #2647 R9/D4：IAM 用户列表接口当前**不返回** functional_roles（跨仓补齐另立），
		// 因此这里的 mirror.All 只由关系角色派生。用它覆盖已有多值镜像会把
		// repair_technician / 多角色身份降级成单一 site_member —— 所以「未知不改」：
		// 既有镜像非空时保留，并由它派生主角色；只有镜像为空才按关系角色回填。
		if err == nil && len(existingUser.Roles) > 0 {
			mirror = services.DeriveRoles(orgLevels[matchedOrgID], matchedRole, existingUser.Roles)
		}

		// #3168 (审计 Bug 5): 用 errors.Is 而非哨兵恒等——helper 一旦包一层
		// fmt.Errorf，`err == gorm.ErrRecordNotFound` 会静默落到「更新既有用户」分支。
		if errors.Is(err, gorm.ErrRecordNotFound) {
			// Create new shadow user
			newUser := models.User{
				ID:       uuid.New().String(),
				IAMSub:   user.ID,
				Name:     user.Name,
				Email:    user.Email,
				Phone:    user.Phone,
				TenantID: derivedTenant,
				OrgID:    matchedOrgID,
				Role:     mirror.Primary,
				Roles:    mirror.All,
				IsShadow: true,
				Status:   user.Status,
			}
			if err := db.Create(&newUser).Error; err != nil {
				log.Printf("[IAMProxy] SyncUsers: failed to create user %s: %v", user.Name, err)
				conflicts++
				details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": matchedOrgID, "result": "error"})
			} else {
				synced++
				ensureSiteMember(db, newUser.ID, matchedOrgID, matchedRole, derivedTenant)
				details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": matchedOrgID, "result": "added"})
			}
		} else if err == nil {
			// User exists - update if different (IAM wins)
			needsUpdate := false
			updates := map[string]interface{}{}

			if existingUser.Name != user.Name {
				updates["name"] = user.Name
				needsUpdate = true
			}
			if existingUser.Email != user.Email {
				updates["email"] = user.Email
				needsUpdate = true
			}
			if existingUser.Phone != user.Phone {
				updates["phone"] = user.Phone
				needsUpdate = true
			}
			if existingUser.Role != mirror.Primary {
				updates["role"] = mirror.Primary
				needsUpdate = true
			}
			if !reflect.DeepEqual(existingUser.Roles, mirror.All) {
				// #2647 R9：取不到 functional_roles 时不得用关系角色覆盖非空镜像。
				// 既有镜像为空 → 按关系角色回填（首次同步）；非空 → 保持（未知不改）。
				if len(existingUser.Roles) == 0 {
					// #2647 R7：map Update 绕过 serializer → users.roles 显式 ?::jsonb。
					if err := setUserRolesMirror(updates, mirror.All); err != nil {
						log.Printf("[IAMProxy] SyncUsers: failed to encode roles for user %s: %v", user.Name, err)
						conflicts++
						details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": matchedOrgID, "result": "error"})
						continue
					}
					needsUpdate = true
				}
			}
			if existingUser.Status != user.Status {
				updates["status"] = user.Status
				needsUpdate = true
			}
			if matchedOrgID != "" && existingUser.OrgID != matchedOrgID {
				updates["org_id"] = matchedOrgID
				needsUpdate = true
			}
			// #2767 D1：写入派生租户（用户自身组织推导），绝不写调用者 tenant。
			if existingUser.TenantID != derivedTenant {
				updates["tenant_id"] = derivedTenant
				needsUpdate = true
			}

			if needsUpdate {
				if err := db.Model(&existingUser).Updates(updates).Error; err != nil {
					log.Printf("[IAMProxy] SyncUsers: failed to update user %s: %v", user.Name, err)
					conflicts++
					details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": matchedOrgID, "result": "error"})
				} else {
					synced++
					ensureSiteMember(db, existingUser.ID, matchedOrgID, matchedRole, derivedTenant)
					details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": matchedOrgID, "result": "updated"})
				}
			} else {
				skipped++
				if ensureSiteMember(db, existingUser.ID, matchedOrgID, matchedRole, derivedTenant) {
					synced++
					skipped--
				}
				details = append(details, gin.H{"id": user.ID, "name": user.Name, "email": user.Email, "org_id": matchedOrgID, "result": "existing"})
			}
		} else {
			log.Printf("[IAMProxy] SyncUsers: error checking existing user: %v", err)
			conflicts++
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "sync completed",
		"data": gin.H{
			"synced":    synced,
			"skipped":   skipped,
			"conflicts": conflicts,
			"details":   details,
		},
	})
}

// mapIAMRoleToSiteRole translates IAM user roles to local site_members roles.
func mapIAMRoleToSiteRole(iamRole string) string {
	switch iamRole {
	case "OWNER":
		return "merchant_admin"
	case "ADMIN":
		return "site_admin"
	case "STAFF":
		return "site_member"
	case "repair_technician":
		return "repair_technician"
	default:
		return "site_member"
	}
}

func equalStringSlice3656(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

// ensureSiteMember creates a site_members record linking a user to a site.
func ensureSiteMember(db *gorm.DB, userID string, iamOrgID string, iamRole string, tenantID string) bool {
	if iamOrgID == "" || tenantID == "" {
		return false
	}
	var site models.Site
	if err := db.Where("org_id = ? AND status = 'active'", iamOrgID).First(&site).Error; err != nil {
		return false
	}
	var existing models.SiteMember
	foundExisting := false
	if err := db.Model(&models.SiteMember{}).Where("user_id = ? AND site_id = ?", userID, site.ID).First(&existing).Error; err == nil && existing.ID != "" {
		foundExisting = true
	}
	siteRole := mapIAMRoleToSiteRole(iamRole)
	if strings.EqualFold(strings.TrimSpace(siteRole), "repair_technician") {
		siteRole = "site_member"
	}
	if foundExisting {
		existingRole := existing.Role
		existingRoles := existing.EffectiveRoles()
		// #3656 Rev3：网点成员只允许网点身份角色；保留多角色（site_admin/site_member），
		// 但显式剥离 repair_technician（网点 org 不得绑定维修师能力）。
		merged := mergeSiteMemberRoles(existingRoles, existingRole, siteRole)
		filtered := make([]string, 0, len(merged))
		for _, r := range merged {
			if strings.EqualFold(strings.TrimSpace(r), "repair_technician") {
				continue
			}
			filtered = appendUniqueStrings(filtered, strings.TrimSpace(r))
		}
		desiredRole := existingRole
		if existingRole != siteRole {
			desiredRole = siteRole
		}
		if strings.EqualFold(strings.TrimSpace(desiredRole), "repair_technician") {
			desiredRole = "site_member"
		}
		if len(filtered) == 0 {
			filtered = []string{desiredRole}
		}
		if existingRole == desiredRole && equalStringSlice3656(existingRoles, filtered) {
			return false
		}
		// #2475：roles 是 jsonb，map Update 不走 serializer；序列化失败时
		// 跳过 roles 修正但仍更新主列 role（D2），只记录日志，不让整批同步失败。
		updates := map[string]interface{}{"role": desiredRole}
		if rolesExpr, rolesErr := siteMemberRolesExpr(filtered); rolesErr != nil {
			log.Printf("[IAMProxy] SyncUsers: failed to encode site_members roles for user %s site %s: %v", userID, site.ID, rolesErr)
		} else {
			updates["roles"] = rolesExpr
		}
		if err := db.Model(&models.SiteMember{}).Where("user_id = ? AND site_id = ?", userID, site.ID).
			Updates(updates).Error; err != nil {
			log.Printf("[IAMProxy] SyncUsers: failed to correct site_member role for user %s site %s: %v", userID, site.ID, err)
			return false
		}
		log.Printf("[IAMProxy] SyncUsers: corrected site_member role for user %s site %s: %s -> %s (roles=%v)", userID, site.ID, existingRole, desiredRole, filtered)
		return true
	}
	siteMember := models.SiteMember{
		ID:        uuid.New().String(),
		TenantID:  tenantID,
		SiteID:    site.ID,
		UserID:    userID,
		Role:      siteRole,
		Roles:     []string{siteRole}, // #2034
		Status:    "active",
		CreatedAt: time.Now(),
		UpdatedAt: time.Now(),
	}
	if err := db.Create(&siteMember).Error; err != nil {
		log.Printf("[IAMProxy] SyncUsers: failed to create site_member for user %s: %v", userID, err)
		return false
	}
	return true
}
