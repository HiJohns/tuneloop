package services

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

type IAMClient struct {
	baseURL      string
	clientID     string
	clientSecret string
	namespace    string
	httpClient   *http.Client
	tokenCache   *clientTokenCache
	authCache    *userAuthCache
}

type clientTokenCache struct {
	mu          sync.RWMutex
	accessToken string
	expiresAt   time.Time
}

func (c *clientTokenCache) reset() {
	c.mu.Lock()
	c.accessToken = ""
	c.expiresAt = time.Time{}
	c.mu.Unlock()
}

// ErrUserNotFound (#1735): returned when IAM reports the subject does not
// exist (HTTP 404). Use errors.Is to distinguish a deleted account from a
// transient IAM failure — deleted accounts must get an explicit 401, while
// transient failures fail open.
var ErrUserNotFound = errors.New("user not found")

// ErrIAMUserExists（#2243）：IAM CreateUser 返回 409（手机号/邮箱/用户名已注册）。
// 调用方应映射为业务冲突（409 + 明确文案），不得统一 500。
var ErrIAMUserExists = errors.New("iam user already exists")

// ErrIAMInvalidRequest（#2243）：IAM CreateUser 返回 4xx（非 409）——请求参数/业务校验
// 失败。调用方应保留 IAM 原始 message 并映射为 HTTP 400（不再统一 500）。
var ErrIAMInvalidRequest = errors.New("iam request rejected")

// ErrIAMOrgNameConflict（#2457）：IAM UpdateOrganization 返回 409（同命名空间组织名冲突）。
// 调用方应映射为业务冲突（409 + 可读文案），不得统一 500/502。
var ErrIAMOrgNameConflict = errors.New("iam organization name conflict")

// ErrIAMForbidden（#2457）：IAM 返回 401/403（调用者权限不足）。
// UpdateSite 据此决定是否用服务凭据重试一次（Decision Lock D3）。
var ErrIAMForbidden = errors.New("iam forbidden")

// ErrIAMOrgNotFound（#2457）：IAM 返回 404（组织已不存在 / org_id 失效）。
var ErrIAMOrgNotFound = errors.New("iam organization not found")

// ErrOrganizationNameConflict（#2552）：CreateOrganization 返回 409（同命名空间组织名冲突）。
//
// 与 UpdateOrganization 的 ErrIAMOrgNameConflict 是**同一个错误值**——两者语义完全相同
// （组织名冲突 → 409/40900），共用一份避免调用方出现两套 errors.Is 分支。
// handlers 用 errors.Is 映射，禁止字符串匹配。
var ErrOrganizationNameConflict = ErrIAMOrgNameConflict

// IAMClientHTTPError（#2598）：IAMClient 非 2xx 响应的类型化出口。
//
// 动机：`CreateOrganization` 旧实现把 400/403/404 等**持久**失败与网络/5xx
// **瞬时**失败都压成普通 error，调用方只能一律 502/50200 +「请稍后再试」，
// 于是「必须改配置」被表达成「可以重试」（#2598 项 1）。
// 带上 Status 后，services.ClassifyIAMFailure 可用 errors.As 分流，禁止字符串匹配。
//
// Error() 文本与改造前三串**逐字一致**，历史日志/断言口径不变：
//   - Status == 403 → "permission denied: <body>"
//   - 其余          → "<Op> returned status <n>: <body>"
type IAMClientHTTPError struct {
	Op     string
	Status int
	Body   string
}

func (e *IAMClientHTTPError) Error() string {
	if e == nil {
		return "<nil>"
	}
	if e.Status == http.StatusForbidden {
		return "permission denied: " + e.Body
	}
	return fmt.Sprintf("%s returned status %d: %s", e.Op, e.Status, e.Body)
}

// Unwrap 让 401/403 同时可被既有哨兵判定命中（#2602 的 ErrIAMForbidden 口径），
// 从而使 #2598 的 ClassifyIAMFailure（按上游状态分类为 config）与旧调用方的
// `errors.Is(err, ErrIAMForbidden) → 403/40300` 两条路径同时成立。
func (e *IAMClientHTTPError) Unwrap() error {
	if e != nil && (e.Status == http.StatusForbidden || e.Status == http.StatusUnauthorized) {
		return ErrIAMForbidden
	}
	return nil
}

// IsEndpointMissing reports whether the upstream answered 404 because the route
// is not deployed on that build (transport-level 404), as opposed to a business
// 404 such as "organization not found" (#2707). It delegates to the single
// envelope predicate so the criterion is never duplicated.
func (e *IAMClientHTTPError) IsEndpointMissing() bool {
	if e == nil {
		return false
	}
	return IAMEndpointMissing(e.Status, []byte(e.Body))
}

// userAuthState (#1735): IAM-authoritative subject validity snapshot used by
// the auth middleware (token_version + account status).
type userAuthState struct {
	TokenVersion int64
	Status       string
}

type userAuthCacheEntry struct {
	state     userAuthState
	expiresAt time.Time
}

// userAuthCache: short-TTL process-local cache so the per-request subject
// check does not call IAM every time. TTL bounds revocation propagation
// delay (a bump takes effect on resource servers within ~30s).
type userAuthCache struct {
	mu      sync.RWMutex
	entries map[string]userAuthCacheEntry
}

const userAuthStateTTL = 30 * time.Second

func (c *userAuthCache) get(userID string) (userAuthState, bool) {
	c.mu.RLock()
	entry, ok := c.entries[userID]
	c.mu.RUnlock()
	if !ok || time.Now().After(entry.expiresAt) {
		return userAuthState{}, false
	}
	return entry.state, true
}

func (c *userAuthCache) set(userID string, state userAuthState) {
	c.mu.Lock()
	if c.entries == nil {
		c.entries = make(map[string]userAuthCacheEntry)
	}
	c.entries[userID] = userAuthCacheEntry{state: state, expiresAt: time.Now().Add(userAuthStateTTL)}
	c.mu.Unlock()
}

func NewIAMClient() *IAMClient {
	// Backend API call identity: IAM_NAMESPACE + IAM_SECRET
	clientID := os.Getenv("IAM_NAMESPACE")
	clientSecret := os.Getenv("IAM_SECRET")

	// Fallback to legacy env vars for backward compatibility
	if clientID == "" {
		clientID = os.Getenv("IAM_PC_CLIENT_ID")
		if clientID == "" {
			clientID = os.Getenv("IAM_CLIENT_ID")
		}
	}
	if clientSecret == "" {
		clientSecret = os.Getenv("IAM_PC_CLIENT_SECRET")
		if clientSecret == "" {
			clientSecret = os.Getenv("IAM_CLIENT_SECRET")
		}
	}

	namespace := clientID
	if namespace == "" {
		namespace = "tuneloop"
	}

	baseURL := GetIAMInternalURL()
	log.Printf("[IAMClient] NewIAMClient: baseURL=%s, clientID=%s, namespace=%s", baseURL, clientID, namespace)

	return &IAMClient{
		baseURL:      baseURL,
		clientID:     clientID,
		clientSecret: clientSecret,
		namespace:    namespace,
		httpClient:   &http.Client{Timeout: 15 * time.Second},
		tokenCache:   &clientTokenCache{},
		authCache:    &userAuthCache{entries: make(map[string]userAuthCacheEntry)},
	}
}

// NewIAMClientWithCredentials creates an IAM client using specific OAuth credentials.
// Used for activating tenant-specific identities like the app's UUID client_id.
func NewIAMClientWithCredentials(clientID, clientSecret string) *IAMClient {
	return &IAMClient{
		baseURL:      GetIAMInternalURL(),
		clientID:     clientID,
		clientSecret: clientSecret,
		namespace:    os.Getenv("IAM_NAMESPACE"),
		httpClient:   &http.Client{Timeout: 15 * time.Second},
		tokenCache:   &clientTokenCache{},
		authCache:    &userAuthCache{entries: make(map[string]userAuthCacheEntry)},
	}
}

func (c *IAMClient) GetClientToken() (string, error) {
	c.tokenCache.mu.RLock()
	if c.tokenCache.accessToken != "" && time.Now().Before(c.tokenCache.expiresAt.Add(-30*time.Second)) {
		token := c.tokenCache.accessToken
		c.tokenCache.mu.RUnlock()
		return token, nil
	}
	c.tokenCache.mu.RUnlock()

	c.tokenCache.mu.Lock()
	defer c.tokenCache.mu.Unlock()

	if c.tokenCache.accessToken != "" && time.Now().Before(c.tokenCache.expiresAt.Add(-30*time.Second)) {
		return c.tokenCache.accessToken, nil
	}

	reqBody := map[string]string{
		"grant_type":    "client_credentials",
		"client_id":     c.clientID,
		"client_secret": c.clientSecret,
	}
	body, _ := json.Marshal(reqBody)

	resp, err := c.httpClient.Post(
		fmt.Sprintf("%s/api/v1/auth/token", c.baseURL),
		"application/json",
		bytes.NewReader(body),
	)
	if err != nil {
		return "", fmt.Errorf("failed to request client token: %w", err)
	}
	defer resp.Body.Close()

	respBody, err := io.ReadAll(resp.Body)
	if err != nil {
		return "", fmt.Errorf("failed to read token response: %w", err)
	}

	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("token endpoint returned status %d: %s", resp.StatusCode, string(respBody))
	}

	var tokenResp struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
		TokenType   string `json:"token_type"`
	}
	if err := json.Unmarshal(respBody, &tokenResp); err != nil {
		return "", fmt.Errorf("failed to parse token response: %w", err)
	}

	if tokenResp.AccessToken == "" {
		return "", fmt.Errorf("GetClientToken: IAM response missing access_token")
	}

	expiresIn := tokenResp.ExpiresIn
	if expiresIn <= 0 {
		expiresIn = 3600
	}

	c.tokenCache.accessToken = tokenResp.AccessToken
	c.tokenCache.expiresAt = time.Now().Add(time.Duration(expiresIn) * time.Second)

	log.Printf("[IAMClient] Obtained client credentials token, expires in %ds", expiresIn)
	return tokenResp.AccessToken, nil
}

func (c *IAMClient) doRequest(method, path string, payload interface{}) ([]byte, int, error) {
	token, err := c.GetClientToken()
	if err != nil {
		return nil, 0, fmt.Errorf("failed to get client token: %w", err)
	}
	body, status, err := c.doRequestWithToken(method, path, token, payload)
	if status == http.StatusUnauthorized {
		log.Printf("[IAMClient] API call returned 401, clearing token cache and retrying once")
		c.tokenCache.reset()
		token, err = c.GetClientToken()
		if err != nil {
			return nil, 0, fmt.Errorf("failed to re-acquire client token after 401: %w", err)
		}
		return c.doRequestWithToken(method, path, token, payload)
	}
	return body, status, err
}

func (c *IAMClient) doRequestWithToken(method, path, token string, payload interface{}) ([]byte, int, error) {
	var bodyReader io.Reader
	if payload != nil {
		body, err := json.Marshal(payload)
		if err != nil {
			return nil, 0, fmt.Errorf("failed to marshal request body: %w", err)
		}
		bodyReader = bytes.NewReader(body)
	}

	req, err := http.NewRequest(method, fmt.Sprintf("%s%s", c.baseURL, path), bodyReader)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to create request: %w", err)
	}
	req.Header.Set("Authorization", fmt.Sprintf("Bearer %s", token))
	req.Header.Set("Content-Type", "application/json")

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, 0, fmt.Errorf("request failed: %w", err)
	}
	defer resp.Body.Close()

	respBody, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, resp.StatusCode, fmt.Errorf("failed to read response: %w", err)
	}

	return respBody, resp.StatusCode, nil
}

type CreateOrganizationRequest struct {
	Name             string             `json:"name"`
	Type             string             `json:"type,omitempty"` // #2552: 组织类型（中转网点 = "branch"，见 beaconiam#509）
	ParentID         string             `json:"parent_id,omitempty"`
	NamespaceID      string             `json:"namespace_id,omitempty"`
	Address          string             `json:"address,omitempty"`
	ContactPhone     string             `json:"contact_phone,omitempty"`
	AdminInfo        *OrganizationAdmin `json:"admin_info,omitempty"`
	CallbackURL      string             `json:"callback_url,omitempty"`
	OperatorID       string             `json:"operator_id,omitempty"`
	SkipActivation   bool               `json:"skip_activation,omitempty"`
	NotificationLang string             `json:"notification_lang,omitempty"`
}

type OrganizationAdmin struct {
	Name     string `json:"name"`
	Username string `json:"username"`
	Email    string `json:"email"`
	Phone    string `json:"phone"`
}

type CreateOrganizationResponse struct {
	OrgID           string `json:"org_id"`
	AdminID         string `json:"admin_id"`
	InitialPassword string `json:"initial_password,omitempty"`
}

func (c *IAMClient) CreateOrganization(req *CreateOrganizationRequest) (*CreateOrganizationResponse, error) {
	nsID, err := c.getNamespaceID()
	if err != nil {
		return nil, fmt.Errorf("CreateOrganization: failed to resolve namespace: %w", err)
	}
	path := fmt.Sprintf("/api/v1/namespaces/%s/organizations", nsID)
	respBody, statusCode, err := c.doRequest("POST", path, req)
	if err != nil {
		return nil, fmt.Errorf("CreateOrganization request failed: %w", err)
	}

	if statusCode == http.StatusConflict {
		// #2552: 哨兵错误，调用方用 errors.Is 映射为 409/40900（禁止字符串匹配）。
		return nil, fmt.Errorf("%w: %s", ErrOrganizationNameConflict, string(respBody))
	}
	if statusCode == http.StatusForbidden {
		// #2598：类型化错误（Error() 仍产出 "permission denied: <body>"）。
		return nil, &IAMClientHTTPError{Op: "CreateOrganization", Status: statusCode, Body: string(respBody)}
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		// #2598：类型化错误（Error() 仍产出 "CreateOrganization returned status <n>: <body>"）。
		return nil, &IAMClientHTTPError{Op: "CreateOrganization", Status: statusCode, Body: string(respBody)}
	}

	var parsed CreateOrganizationResponse
	// Try flat format first (IAM returns {org_id, admin_id, ...})
	if err := json.Unmarshal(respBody, &parsed); err != nil || parsed.OrgID == "" {
		// Fallback to wrapped format {data: {org_id, admin_id, ...}}
		var result struct {
			Data CreateOrganizationResponse `json:"data"`
		}
		if err2 := json.Unmarshal(respBody, &result); err2 == nil {
			parsed = result.Data
		}
	}
	if parsed.OrgID == "" {
		return nil, fmt.Errorf("CreateOrganization response missing org_id")
	}
	log.Printf("[IAMClient] Created organization: org_id=%s, admin_id=%s", parsed.OrgID, parsed.AdminID)
	return &parsed, nil
}

func (c *IAMClient) CreateOrganizationWithToken(token string, req *CreateOrganizationRequest) (*CreateOrganizationResponse, error) {
	nsID, err := c.getNamespaceID()
	if err != nil {
		return nil, fmt.Errorf("CreateOrganizationWithToken: failed to resolve namespace: %w", err)
	}
	path := fmt.Sprintf("/api/v1/namespaces/%s/organizations", nsID)
	respBody, statusCode, err := c.doRequestWithToken("POST", path, token, req)
	if err != nil {
		return nil, fmt.Errorf("CreateOrganization request failed: %w", err)
	}

	if statusCode == http.StatusConflict {
		// #2552: 哨兵错误，调用方用 errors.Is 映射为 409/40900（禁止字符串匹配）。
		return nil, fmt.Errorf("%w: %s", ErrOrganizationNameConflict, string(respBody))
	}
	if statusCode == http.StatusForbidden {
		// #2598：类型化错误（Error() 仍产出 "permission denied: <body>"）。
		return nil, &IAMClientHTTPError{Op: "CreateOrganization", Status: statusCode, Body: string(respBody)}
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		// #2598：类型化错误（Error() 仍产出 "CreateOrganization returned status <n>: <body>"）。
		return nil, &IAMClientHTTPError{Op: "CreateOrganization", Status: statusCode, Body: string(respBody)}
	}

	var parsed CreateOrganizationResponse
	// Try flat format first (IAM returns {org_id, admin_id, ...})
	if err := json.Unmarshal(respBody, &parsed); err != nil || parsed.OrgID == "" {
		// Fallback to wrapped format {data: {org_id, admin_id, ...}}
		var result struct {
			Data CreateOrganizationResponse `json:"data"`
		}
		if err2 := json.Unmarshal(respBody, &result); err2 == nil {
			parsed = result.Data
		}
	}
	if parsed.OrgID == "" {
		return nil, fmt.Errorf("CreateOrganization response missing org_id")
	}
	log.Printf("[IAMClient] Created organization with user token: org_id=%s, admin_id=%s", parsed.OrgID, parsed.AdminID)
	return &parsed, nil
}

// DeleteOrganization deactivates an organization in IAM using service
// credentials. Deletion is authoritative in IAM: the local mirror (sites.status)
// must only be written after this call succeeds (#2743 D5).
func (c *IAMClient) DeleteOrganization(orgID string) error {
	if err := c.deleteOrganization("", orgID); err != nil {
		return err
	}
	log.Printf("[IAMClient] Deleted organization: org_id=%s", orgID)
	return nil
}

type Organization struct {
	ID          string  `json:"id"`
	Name        string  `json:"name"`
	Type        string  `json:"type"` // #2552: 组织类型（branch 等，beaconiam#509）
	ParentID    *string `json:"parent_id"`
	NamespaceID string  `json:"namespace_id"`
	IsPrimary   bool    `json:"is_primary"`
	IsActive    bool    `json:"is_active"`
	Status      string  `json:"status"`
	Description string  `json:"description"`
	CreatedAt   string  `json:"created_at"`
	UpdatedAt   string  `json:"updated_at"`
}

// OrgRelation represents a user's membership in an organization.
type OrgRelation struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Role     string `json:"role"`
	IsActive bool   `json:"is_active"`
}

// User represents an IAM user
type User struct {
	ID               string        `json:"id"`
	Name             string        `json:"name"`
	Username         string        `json:"username"`
	Email            string        `json:"email"`
	Phone            string        `json:"phone"`
	Status           string        `json:"status"`
	OrgID            string        `json:"org_id"`
	Role             string        `json:"role"`
	TokenVersion     int64         `json:"token_version"` // #1735: bumped on password change / deactivate — JWTs with iat before this are revoked
	EmailSentAt      *time.Time    `json:"email_sent_at,omitempty"`
	EmailConfirmedAt *time.Time    `json:"email_confirmed_at,omitempty"`
	CreatedAt        *time.Time    `json:"created_at,omitempty"` // #2369：孤儿年龄判定（IAM models.User.created_at）
	Organizations    []OrgRelation `json:"organizations,omitempty"`
}

func (c *IAMClient) GetNamespaceID() (string, error) {
	return c.getNamespaceID()
}

// getNamespaceID resolves namespace ID from name/client_id
func (c *IAMClient) getNamespaceID() (string, error) {
	path := fmt.Sprintf("/api/v1/namespaces/%s", c.namespace)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return "", fmt.Errorf("getNamespaceID request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return "", fmt.Errorf("getNamespaceID returned status %d: %s", statusCode, string(respBody))
	}
	var ns struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(respBody, &ns); err != nil {
		return "", fmt.Errorf("failed to parse namespace response: %w", err)
	}
	if ns.ID == "" {
		return "", fmt.Errorf("getNamespaceID: IAM response missing namespace id")
	}
	return ns.ID, nil
}

// iamOrgListPageSize 是 /api/v1/organizations 的单页大小；分页上限防止 IAM
// 忽略 page 参数时无限循环（100 页 = 10 万组织，远超单 namespace 规模）。
const (
	iamOrgListPageSize = 1000
	iamOrgListMaxPages = 100
)

// listOrganizations 分页读取同 namespace 的组织列表（#2459 审计：单页 page_size=1000
// 且不翻页会在组织数 >1000 时漏组织，使唯一性预检不完整）。
// token 为空 → 服务凭据（namespace 级可见性）；非空 → 调用者令牌（受 IAM
// visibility scope 裁剪，只用于本就需要按调用者视角展示的场景）。
func (c *IAMClient) listOrganizations(token string) ([]Organization, error) {
	nsID, err := c.getNamespaceID()
	if err != nil {
		return nil, fmt.Errorf("listOrganizations: failed to resolve namespace: %w", err)
	}

	all := make([]Organization, 0, iamOrgListPageSize)
	for page := 1; page <= iamOrgListMaxPages; page++ {
		path := fmt.Sprintf("/api/v1/organizations?namespace_id=%s&page=%d&page_size=%d",
			nsID, page, iamOrgListPageSize)

		var (
			respBody   []byte
			statusCode int
			reqErr     error
		)
		if token == "" {
			respBody, statusCode, reqErr = c.doRequest("GET", path, nil)
		} else {
			respBody, statusCode, reqErr = c.doRequestWithToken("GET", path, token, nil)
		}
		if reqErr != nil {
			return nil, fmt.Errorf("listOrganizations request failed: %w", reqErr)
		}
		if statusCode != http.StatusOK {
			return nil, fmt.Errorf("listOrganizations returned status %d: %s", statusCode, string(respBody))
		}

		var result struct {
			Organizations []Organization `json:"organizations"`
			Total         int64          `json:"total"`
			Page          int            `json:"page"`
			PageSize      int            `json:"page_size"`
		}
		if err := json.Unmarshal(respBody, &result); err != nil {
			return nil, fmt.Errorf("failed to parse listOrganizations response: %w", err)
		}

		all = append(all, result.Organizations...)
		// 短页或已达 total → 结束；否则继续翻页。
		if len(result.Organizations) < iamOrgListPageSize || int64(len(all)) >= result.Total {
			return all, nil
		}
	}
	return all, nil
}

// ListOrganizations gets all organizations under the configured namespace
// using service credentials (namespace-wide visibility).
func (c *IAMClient) ListOrganizations() ([]Organization, error) {
	return c.listOrganizations("")
}

// ListOrganizationsWithToken lists organizations as seen by the end-user token
// (IAM visibility scope applies). Use it only where the caller's own view is
// required; namespace-wide checks must use ListOrganizations.

// PrimaryOrgConfigError 表示命名空间主组织不满足「恰好 1 个」的**持久配置不变量**
// 违反（#2597）。它与传输层错误（`list organizations: %w`）互斥：配置类重试永不
// 成功，调用方必须用 `errors.As` 分流到「需平台管理员修数据」的专用错误码，而不是
// 压平成「请稍后再试」。
//
// 判定只用 `errors.As`，禁止字符串匹配；`Error()` 文本与 #2552 三串逐字一致
// （零语义漂移，历史日志/断言口径不变）。
type PrimaryOrgConfigError struct {
	Detail string   // none | multiple | empty_id
	Count  int      // 命中的 is_primary 组织数（0 / >1 / 1 但 id 为空）
	OrgIDs []string // 命中的组织 id，仅用于服务端日志
}

// Error 保持 #2552 三串原文（调用方不得依赖文本分流，只用于日志可读性）。
func (e *PrimaryOrgConfigError) Error() string {
	if e == nil {
		return "ResolveNamespacePrimaryOrg: primary organization config error"
	}
	switch e.Detail {
	case "none":
		return "ResolveNamespacePrimaryOrg: namespace has no primary organization"
	case "multiple":
		return fmt.Sprintf("ResolveNamespacePrimaryOrg: namespace has %d primary organizations (expected exactly 1)", e.Count)
	default:
		return "ResolveNamespacePrimaryOrg: primary organization has empty id"
	}
}

// ResolveNamespacePrimaryOrg 解析命名空间的「主组织」（`is_primary=true`），
// 用作中转网点 branch 子组织的父组织（#2552 / beaconiam#509）。
//
// 判定：`ListOrganizations()` 中 `IsPrimary` **恰好 1 个** 才算成功；
// 0 个或多个 → `*PrimaryOrgConfigError`（持久配置类，#2597）。
// 不猜、不回落租户（回落会把父组织指到错误层级，且失败原因被掩盖）。
// 列表不可用/解析失败 → 普通 error（瞬时类，调用方可提示「稍后再试」）。
func ResolveNamespacePrimaryOrg(client *IAMClient) (string, error) {
	if client == nil {
		return "", fmt.Errorf("ResolveNamespacePrimaryOrg: nil IAM client")
	}
	orgs, err := client.ListOrganizations()
	if err != nil {
		return "", fmt.Errorf("ResolveNamespacePrimaryOrg: list organizations: %w", err)
	}
	primaries := make([]Organization, 0, 1)
	for _, org := range orgs {
		if org.IsPrimary {
			primaries = append(primaries, org)
		}
	}
	switch len(primaries) {
	case 1:
		id := strings.TrimSpace(primaries[0].ID)
		if id == "" {
			return "", &PrimaryOrgConfigError{Detail: "empty_id", Count: 1, OrgIDs: []string{primaries[0].ID}}
		}
		return id, nil
	case 0:
		return "", &PrimaryOrgConfigError{Detail: "none", Count: 0, OrgIDs: []string{}}
	default:
		ids := make([]string, 0, len(primaries))
		for _, org := range primaries {
			ids = append(ids, org.ID)
		}
		return "", &PrimaryOrgConfigError{Detail: "multiple", Count: len(primaries), OrgIDs: ids}
	}
}
func (c *IAMClient) ListOrganizationsWithToken(token string) ([]Organization, error) {
	return c.listOrganizations(token)
}

// GetOrganization fetches a single organization by ID from IAM.
func (c *IAMClient) GetOrganization(orgID string) (*Organization, error) {
	path := fmt.Sprintf("/api/v1/organizations/%s", orgID)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return nil, fmt.Errorf("GetOrganization request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return nil, fmt.Errorf("GetOrganization returned status %d: %s", statusCode, string(respBody))
	}
	var org Organization
	if err := json.Unmarshal(respBody, &org); err != nil {
		return nil, fmt.Errorf("failed to parse GetOrganization response: %w", err)
	}
	if org.ID == "" {
		return nil, fmt.Errorf("GetOrganization: IAM response missing org id")
	}
	return &org, nil
}

// UpdateOrganizationName renames an organization in IAM, which is the source of
// truth for organization names (#2457). Local mirrors (sites.name) must only be
// written after this call succeeds.
//
// Uses the client-credentials (service) token. Prefer UpdateOrganizationNameWithToken
// when the caller has an end-user token, so IAM can attribute the change to the user.
func (c *IAMClient) UpdateOrganizationName(orgID, name string) (*Organization, error) {
	return c.updateOrganizationName("", orgID, name)
}

// UpdateOrganizationNameWithToken renames an organization on behalf of an
// end-user (their bearer token), which lets IAM enforce the user's own
// organization permission (#2457 D3). A 403 is reported as ErrIAMForbidden so the
// caller can decide whether to escalate to service credentials.
func (c *IAMClient) UpdateOrganizationNameWithToken(userToken, orgID, name string) (*Organization, error) {
	if strings.TrimSpace(userToken) == "" {
		return nil, fmt.Errorf("%w: user token is required", ErrIAMInvalidRequest)
	}
	return c.updateOrganizationName(strings.TrimSpace(userToken), orgID, name)
}

// updateOrganizationName 是两条公开入口的共享实现：token 为空时用服务凭据，
// 非空时用调用者令牌。状态码映射为可判别错误（403/401 → ErrIAMForbidden、
// 404 → ErrIAMOrgNotFound、409 → ErrIAMOrgNameConflict、其它 → 原始错误）。
func (c *IAMClient) updateOrganizationName(token, orgID, name string) (*Organization, error) {
	orgID = strings.TrimSpace(orgID)
	if orgID == "" {
		return nil, fmt.Errorf("%w: organization id is required", ErrIAMInvalidRequest)
	}
	name = strings.TrimSpace(name)
	if name == "" {
		// IAM UpdateOrg overwrites name whenever the field is present; reject
		// empty names here because IAM does not validate them.
		return nil, fmt.Errorf("%w: organization name is required", ErrIAMInvalidRequest)
	}

	path := fmt.Sprintf("/api/v1/organizations/%s", orgID)
	payload := map[string]string{"name": name}
	var respBody []byte
	var statusCode int
	var err error
	if token == "" {
		respBody, statusCode, err = c.doRequest("PUT", path, payload)
	} else {
		respBody, statusCode, err = c.doRequestWithToken("PUT", path, token, payload)
	}
	if err != nil {
		return nil, fmt.Errorf("UpdateOrganizationName request failed: %w", err)
	}
	switch statusCode {
	case http.StatusOK:
	case http.StatusUnauthorized, http.StatusForbidden:
		return nil, fmt.Errorf("%w: %s", ErrIAMForbidden, string(respBody))
	case http.StatusNotFound:
		// #2707：传输层 404（上游版本未部署该路由）与业务 404（组织不存在）
		// 必须可判别。端点缺失回带 body 的类型化错误（handler 分流为 500/50015），
		// 业务 404 保持既有 ErrIAMOrgNotFound 哨兵（调用方 errors.Is 语义不变）。
		if IAMEndpointMissing(statusCode, respBody) {
			return nil, &IAMClientHTTPError{Op: "UpdateOrganizationName", Status: statusCode, Body: string(respBody)}
		}
		return nil, fmt.Errorf("%w: %s", ErrIAMOrgNotFound, string(respBody))
	case http.StatusConflict:
		return nil, fmt.Errorf("%w: %s", ErrIAMOrgNameConflict, string(respBody))
	default:
		return nil, fmt.Errorf("UpdateOrganizationName returned status %d: %s", statusCode, string(respBody))
	}

	var org Organization
	if err := json.Unmarshal(respBody, &org); err != nil {
		return nil, fmt.Errorf("failed to parse UpdateOrganizationName response: %w", err)
	}
	if org.ID == "" {
		return nil, fmt.Errorf("UpdateOrganizationName: IAM response missing org id")
	}
	if org.Name == "" {
		org.Name = name
	}
	return &org, nil
}

// UsernameConflictError indicates the requested username belongs to a
// different account (its email/phone do not match the request).
type UsernameConflictError struct {
	UserID   string
	Username string
	Name     string
	Email    string
	Phone    string
}

func (e *UsernameConflictError) Error() string {
	return fmt.Sprintf("username %q is already in use by a different account (%s): use a different username", e.Username, e.Email)
}

type CreateUserRequest struct {
	Username              string  `json:"username"`
	Nickname              *string `json:"nickname,omitempty"`
	Name                  string  `json:"name"`
	Email                 string  `json:"email"`
	Phone                 string  `json:"phone"`
	Password              string  `json:"password,omitempty"`
	SkipActivation        bool    `json:"skip_activation"`
	Status                string  `json:"status,omitempty"` // explicit status (e.g. "init" reservation, #1682)
	SendNotificationEmail bool    `json:"send_notification_email,omitempty"`
	NotificationLang      string  `json:"notification_lang,omitempty"`
	ForcePasswordChange   bool    `json:"force_password_change,omitempty"`
	CallbackURL           string  `json:"callback_url,omitempty"`
	Reason                string  `json:"reason,omitempty"`
	OperatorID            string  `json:"operator_id,omitempty"`
	WxOpenid              *string `json:"wx_openid,omitempty"`
}

type CreateUserResponse struct {
	UserID          string `json:"user_id"`
	Status          string `json:"status"`
	InitialPassword string `json:"initial_password,omitempty"`
}

// ExistingUserInfo holds data returned when creating a user that already exists.
type ExistingUserInfo struct {
	ID            string   `json:"id"`
	Name          string   `json:"name"`
	Email         string   `json:"email"`
	Phone         string   `json:"phone"`
	MatchedFields []string `json:"matched_fields"`
}

// CreateUserResult holds the outcome of a create-or-get user attempt.
type CreateUserResult struct {
	UserID        string             `json:"user_id,omitempty"`
	Status        string             `json:"status,omitempty"`
	Conflict      bool               `json:"conflict"`
	ExistingUsers []ExistingUserInfo `json:"existing_users,omitempty"`
}

// isReusableIAMUserStatus reports whether an IAM account may be returned as the
// existing account of a create-or-get (#3168 B4). `inactive` (IAM DeleteUser with
// mark_deleted) and `deleted` (self-cancel terminal state) are tombstones: the
// identity must be re-created, not reused — matching the local conflict scan in
// handlers/user_staff.go, which already skips both.
func isReusableIAMUserStatus(status string) bool {
	switch strings.ToLower(strings.TrimSpace(status)) {
	case "inactive", "deleted":
		return false
	default:
		return true
	}
}

// scanUserConflicts matches a CreateUserRequest against the full IAM account
// list. It is shared by the pre-create conflict check and the post-409 re-parse
// so the two paths can never drift (#3136 D5).
//
// Returns exactly one of:
//   - (result, nil)  — no conflict (result is nil) or the request collides with
//     an account that owns the same email/phone (reuse it),
//   - (nil, err)     — the login name belongs to a *different* account.
func scanUserConflicts(allUsers []User, req *CreateUserRequest) (*CreateUserResult, *UsernameConflictError) {
	if len(allUsers) == 0 {
		return nil, nil
	}

	var conflicts []ExistingUserInfo
	emailToUser := make(map[string]*User)
	phoneToUser := make(map[string]*User)
	for i := range allUsers {
		u := &allUsers[i]
		// #3168 B4: cancelled / deactivated accounts are tombstones, never a
		// reusable identity. Returning them made "re-register after self-cancel"
		// resolve to the dead account (same口径 as user_staff.go's conflict scan).
		if !isReusableIAMUserStatus(u.Status) {
			continue
		}
		if u.Email != "" {
			emailToUser[u.Email] = u
		}
		if u.Phone != "" {
			phoneToUser[u.Phone] = u
		}
	}

	matchedFields := make(map[string][]string)
	addConflict := func(u *User, field string) {
		if _, exists := matchedFields[u.ID]; !exists {
			matchedFields[u.ID] = []string{field}
			conflicts = append(conflicts, ExistingUserInfo{
				ID:    u.ID,
				Name:  u.Name,
				Email: u.Email,
				Phone: u.Phone,
			})
		} else {
			matchedFields[u.ID] = append(matchedFields[u.ID], field)
		}
	}

	if req.Email != "" {
		if u, ok := emailToUser[req.Email]; ok {
			addConflict(u, "email")
		}
	}
	if req.Phone != "" {
		if u, ok := phoneToUser[req.Phone]; ok {
			addConflict(u, "phone")
		}
	}
	if req.Username != "" {
		for i := range allUsers {
			u := &allUsers[i]
			if !isReusableIAMUserStatus(u.Status) {
				continue
			}
			if u.Username == req.Username {
				addConflict(u, "username")
				break
			}
		}
	}

	for i := range conflicts {
		conflicts[i].MatchedFields = matchedFields[conflicts[i].ID]
	}

	if len(conflicts) == 0 {
		return nil, nil
	}

	existing := conflicts[0]
	// A conflict matched only by username (email/phone differ from the request)
	// refers to a different account. Silently reusing it would discard the
	// requested email/phone, so reject with a clear error.
	matchedByEmail := existing.Email != "" && existing.Email == req.Email
	matchedByPhone := req.Phone != "" && existing.Phone != "" && existing.Phone == req.Phone
	if !matchedByEmail && !matchedByPhone {
		return nil, &UsernameConflictError{
			UserID:   existing.ID,
			Username: req.Username,
			Name:     existing.Name,
			Email:    existing.Email,
			Phone:    existing.Phone,
		}
	}
	return &CreateUserResult{
		UserID:        existing.ID,
		Conflict:      true,
		ExistingUsers: conflicts,
	}, nil
}

// CreateOrGetUser creates a user or returns existing user info on conflict.
func (c *IAMClient) CreateOrGetUser(token string, req *CreateUserRequest) (*CreateUserResult, error) {
	// #3136: the conflict pre-check must read the WHOLE account list. IAM's list
	// endpoint defaults to page_size=20, so the previous single-page read missed
	// every account created after the 20th → the request fell through to POST →
	// IAM answered an opaque 409 ("username already exists") that the caller
	// could only turn into a bind_errors entry.
	allUsers, err := c.ListAllUsers()
	if err != nil {
		log.Printf("[IAMClient] CreateOrGetUser: ListAllUsers failed, falling back to create: %v", err)
	} else {
		result, conflictErr := scanUserConflicts(allUsers, req)
		if conflictErr != nil {
			log.Printf("[IAMClient] CreateOrGetUser: user %s matched only by username %q with different email/phone, rejecting", conflictErr.UserID, req.Username)
			return nil, conflictErr
		}
		if result != nil {
			log.Printf("[IAMClient] CreateOrGetUser: conflicts found, returning existing user %s", result.UserID)
			return result, nil
		}
	}

	respBody, statusCode, err := c.doRequestWithToken("POST", "/api/v1/users", token, req)
	if err != nil {
		return nil, fmt.Errorf("CreateUser request failed: %w", err)
	}

	if statusCode == http.StatusConflict {
		var existing ExistingUserInfo
		if err := json.Unmarshal(respBody, &existing); err == nil && existing.ID != "" {
			return &CreateUserResult{
				UserID:        existing.ID,
				Conflict:      true,
				ExistingUsers: []ExistingUserInfo{existing},
			}, nil
		}
		// #3136: the 409 body carries no account id → re-scan the full list so an
		// account outside the first page still resolves to a typed conflict
		// instead of an opaque error string.
		if rescan, rescanErr := c.ListAllUsers(); rescanErr == nil {
			result, conflictErr := scanUserConflicts(rescan, req)
			if conflictErr != nil {
				return nil, conflictErr
			}
			if result != nil {
				return result, nil
			}
		} else {
			log.Printf("[IAMClient] CreateOrGetUser: ListAllUsers re-scan after 409 failed: %v", rescanErr)
		}
		return nil, &UsernameConflictError{
			Username: req.Username,
			Email:    req.Email,
			Phone:    req.Phone,
		}
	}

	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return nil, fmt.Errorf("CreateUser returned status %d: %s", statusCode, string(respBody))
	}

	var result CreateUserResult
	if err := json.Unmarshal(respBody, &result); err != nil {
		var wrapped struct {
			Data CreateUserResult `json:"data"`
		}
		if err2 := json.Unmarshal(respBody, &wrapped); err2 == nil {
			result = wrapped.Data
		} else {
			return nil, fmt.Errorf("failed to parse CreateUser response: %w", err)
		}
	}

	log.Printf("[IAMClient] Created user via CreateOrGetUser: user_id=%s", result.UserID)
	if result.UserID == "" {
		return nil, fmt.Errorf("CreateOrGetUser: IAM response missing user_id")
	}
	return &result, nil
}

// ListUsers gets all users from IAM
func (c *IAMClient) ListUsers() ([]User, error) {
	log.Printf("[IAMClient] ListUsers: baseURL=%s, namespace=%s, clientID=%s", c.baseURL, c.namespace, c.clientID)

	respBody, statusCode, err := c.doRequest("GET", "/api/v1/users", nil)
	if err != nil {
		log.Printf("[IAMClient] ListUsers: doRequest error: %v", err)
		return nil, fmt.Errorf("ListUsers request failed: %w", err)
	}

	log.Printf("[IAMClient] ListUsers: statusCode=%d, responseLen=%d", statusCode, len(respBody))

	if statusCode != http.StatusOK {
		log.Printf("[IAMClient] ListUsers: non-200 response: %s", string(respBody))
		return nil, fmt.Errorf("ListUsers returned status %d: %s", statusCode, string(respBody))
	}

	var result struct {
		Users []User `json:"users"`
		Data  []User `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		log.Printf("[IAMClient] ListUsers: unmarshal error: %v, response: %s", err, string(respBody))
		return nil, fmt.Errorf("failed to parse ListUsers response: %w", err)
	}

	log.Printf("[IAMClient] ListUsers: parsed result - users count=%d, data count=%d", len(result.Users), len(result.Data))

	if len(result.Users) > 0 {
		log.Printf("[IAMClient] ListUsers: returning %d users from 'users' field", len(result.Users))
		return result.Users, nil
	}
	log.Printf("[IAMClient] ListUsers: returning %d users from 'data' field", len(result.Data))
	return result.Data, nil
}

// IAMUserPageSize is the page size requested by ListAllUsers. IAM's own default
// is 20, which is why single-page reads silently miss later accounts (#3136).
const IAMUserPageSize = 100

// iamUserMaxPages bounds ListAllUsers so a misbehaving upstream cannot spin
// forever. 100 pages × 100 rows = 10 000 accounts.
const iamUserMaxPages = 100

// parseUserListResponse accepts every shape the IAM list endpoint (and the test
// mocks) return: `{"users": [...]}`, `{"data": [...]}` and a bare `[...]`.
// It also surfaces the server-declared page_size when present so pagination can
// honour the server's own limit instead of guessing.
//
// #3136 R1 audit Bug 2: a well-formed JSON *object* that carries neither key
// (e.g. `{"items": [...]}`, `{"list": [...]}`) used to unmarshal "successfully"
// into an empty struct and was reported as an empty page — i.e. a corrupted
// envelope was silently treated as "no conflicts". A missing key is now an
// error so CreateOrGetUser logs its explicit WARN and keeps the typed-conflict
// path; an empty array (`[]`) still means "no users on this page".
func parseUserListResponse(respBody []byte) ([]User, int, error) {
	var envelope struct {
		Users    json.RawMessage `json:"users"`
		Data     json.RawMessage `json:"data"`
		PageSize int             `json:"page_size"`
	}
	if err := json.Unmarshal(respBody, &envelope); err == nil {
		if envelope.Users == nil && envelope.Data == nil {
			return nil, 0, fmt.Errorf("user list response has neither 'users' nor 'data' key: %s", string(respBody))
		}
		users, err := decodeUserListSlot(envelope.Users, "users", respBody)
		if err != nil {
			return nil, 0, err
		}
		data, err := decodeUserListSlot(envelope.Data, "data", respBody)
		if err != nil {
			return nil, 0, err
		}
		if len(users) > 0 {
			return users, envelope.PageSize, nil
		}
		return data, envelope.PageSize, nil
	}
	var bare []User
	if err := json.Unmarshal(respBody, &bare); err == nil {
		return bare, 0, nil
	}
	return nil, 0, fmt.Errorf("failed to parse user list response: %s", string(respBody))
}

// decodeUserListSlot decodes one envelope slot of a user-list response. An
// absent key or JSON null means "this envelope shape is not in use"; a JSON
// value that is neither null nor a user array is a malformed response.
func decodeUserListSlot(raw json.RawMessage, key string, respBody []byte) ([]User, error) {
	if len(raw) == 0 || string(raw) == "null" {
		return nil, nil
	}
	var users []User
	if err := json.Unmarshal(raw, &users); err != nil {
		return nil, fmt.Errorf("failed to parse %q in user list response: %w (body: %s)", key, err, string(respBody))
	}
	return users, nil
}

// ListAllUsers pages through GET /api/v1/users until a short page is returned.
//
// #3136: conflict detection must see the whole account list; a single-page read
// is the root cause of "retry returns 201 but no member was added".
func (c *IAMClient) ListAllUsers() ([]User, error) {
	all := make([]User, 0, IAMUserPageSize)
	for page := 1; page <= iamUserMaxPages; page++ {
		path := fmt.Sprintf("/api/v1/users?page_size=%d&page=%d", IAMUserPageSize, page)
		respBody, statusCode, err := c.doRequest("GET", path, nil)
		if err != nil {
			return nil, fmt.Errorf("ListAllUsers page %d request failed: %w", page, err)
		}
		if statusCode != http.StatusOK {
			return nil, &IAMClientHTTPError{Op: "ListAllUsers", Status: statusCode, Body: string(respBody)}
		}
		users, serverPageSize, err := parseUserListResponse(respBody)
		if err != nil {
			return nil, err
		}
		all = append(all, users...)

		// Stop on a short page. The server's page_size wins when it is smaller
		// than the requested one (D5).
		pageLimit := IAMUserPageSize
		if serverPageSize > 0 && serverPageSize < pageLimit {
			pageLimit = serverPageSize
		}
		if len(users) < pageLimit {
			return all, nil
		}
	}
	log.Printf("[IAMClient] ListAllUsers: reached page cap (%d), returning %d users", iamUserMaxPages, len(all))
	return all, nil
}

func (c *IAMClient) ListUsersWithToken(token string) ([]User, error) {
	respBody, statusCode, err := c.doRequestWithToken("GET", "/api/v1/users?include_orgs=true", token, nil)
	if err != nil {
		log.Printf("[IAMClient] ListUsersWithToken: doRequest error: %v", err)
		return nil, fmt.Errorf("ListUsersWithToken request failed: %w", err)
	}

	if statusCode != http.StatusOK {
		log.Printf("[IAMClient] ListUsersWithToken: non-200 response: %s", string(respBody))
		return nil, fmt.Errorf("ListUsersWithToken returned status %d: %s", statusCode, string(respBody))
	}

	var result struct {
		Users []User `json:"users"`
		Data  []User `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		log.Printf("[IAMClient] ListUsersWithToken: unmarshal error: %v, response: %s", err, string(respBody))
		return nil, fmt.Errorf("failed to parse ListUsersWithToken response: %w", err)
	}

	if len(result.Users) > 0 {
		return result.Users, nil
	}
	return result.Data, nil
}

// PurgeUserWithToken physically deletes an IAM user using the caller's user token
// (#2369). IAM only allows namespace admins (or self) to purge; the service-auth
// PurgeUser cannot satisfy that rule, so admin-initiated cleanup must carry the
// operator token.
func (c *IAMClient) PurgeUserWithToken(token, userID string) error {
	if token == "" {
		return fmt.Errorf("PurgeUserWithToken: empty user token")
	}
	if userID == "" {
		return fmt.Errorf("PurgeUserWithToken: empty user id")
	}
	respBody, statusCode, err := c.doRequestWithToken("DELETE", "/api/v1/users/"+userID+"/purge", token, nil)
	if err != nil {
		return fmt.Errorf("PurgeUserWithToken request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		// #2839 D2：非 200 必须返回**类型化**上游错误，调用方（台账 purge）才能区分
		// 「IAM 明确回答账号不存在（业务 404）」与「路由缺失（transport 404）」「403/5xx」。
		// D7：对外文案保持改造前逐字一致（`PurgeUserWithToken returned status <n>: <body>`），
		// 因此用 purgeUserHTTPError 包一层——共享类型的 Error() 对 403 输出
		// `permission denied: <body>`（#2598 口径），直接复用会改变本调用方的对外文案。
		return &purgeUserHTTPError{inner: &IAMClientHTTPError{
			Op:     "PurgeUserWithToken",
			Status: statusCode,
			Body:   string(respBody),
		}}
	}
	return nil
}

// purgeUserHTTPError 是 PurgeUserWithToken 非 200 的对外错误形态（#2839 D7）：
// Error() 保持改造前的 `PurgeUserWithToken returned status <n>: <body>` 文案，
// 同时通过 Unwrap 暴露 *IAMClientHTTPError，使 errors.As / errors.Is 判定不变
// （403 → ErrIAMForbidden、ClassifyIAMFailure 的上游状态提取）。
type purgeUserHTTPError struct {
	inner *IAMClientHTTPError
}

func (e *purgeUserHTTPError) Error() string {
	if e == nil || e.inner == nil {
		return "<nil>"
	}
	return fmt.Sprintf("%s returned status %d: %s", e.inner.Op, e.inner.Status, e.inner.Body)
}

func (e *purgeUserHTTPError) Unwrap() error {
	if e == nil {
		return nil
	}
	return e.inner
}

// ListPendingUsersWithToken lists IAM users with status=pending using the caller's
// user token, explicitly paginating (#2369 D6).
//
// IAM's GET /api/v1/users defaults to page=1&page_size=20; relying on the default
// silently misses orphans beyond the first 20 rows. We request page_size=100 and
// keep requesting pages until a short page is returned.
func (c *IAMClient) ListPendingUsersWithToken(token string) ([]User, error) {
	if token == "" {
		return nil, fmt.Errorf("ListPendingUsersWithToken: empty user token")
	}
	const pageSize = 100
	const maxPages = 100 // hard cap: 10k pending users, prevents unbounded loops

	var all []User
	for page := 1; page <= maxPages; page++ {
		path := fmt.Sprintf("/api/v1/users?status=pending&include_orgs=true&page_size=%d&page=%d", pageSize, page)
		respBody, statusCode, err := c.doRequestWithToken("GET", path, token, nil)
		if err != nil {
			return nil, fmt.Errorf("ListPendingUsersWithToken request failed (page %d): %w", page, err)
		}
		if statusCode != http.StatusOK {
			// #2733：必须带类型上抛，否则 ClassifyIAMFailure 只能按 transient(0)
			// 分类，上游 401/403/其它 4xx 会被宣传成「请稍后重试」。
			return nil, fmt.Errorf("ListPendingUsersWithToken returned status %d (page %d): %w", statusCode, page,
				&IAMClientHTTPError{Op: "ListPendingUsersWithToken", Status: statusCode, Body: string(respBody)})
		}

		var result struct {
			Users    []User `json:"users"`
			Data     []User `json:"data"`
			PageSize int    `json:"page_size"`
		}
		if err := json.Unmarshal(respBody, &result); err != nil {
			return nil, fmt.Errorf("failed to parse ListPendingUsersWithToken response (page %d): %w", page, err)
		}
		pageUsers := result.Users
		if len(pageUsers) == 0 {
			pageUsers = result.Data
		}
		all = append(all, pageUsers...)

		// IAM may cap page_size lower than requested（如上限 20）。判定「不足一页」时
		// 必须以服务端实际返回的 page_size 为准，否则会提前停止并漏检后续页。
		effectivePageSize := pageSize
		if result.PageSize > 0 && result.PageSize < pageSize {
			effectivePageSize = result.PageSize
		}
		if len(pageUsers) < effectivePageSize {
			break
		}
	}
	return all, nil
}

// OrphanCandidateResult is the normalised payload of the dedicated IAM orphan
// endpoint (#2470 / beaconiam#502).
//
// Unsupported is true when the running IAM build has no orphan endpoint
// (404/405, or 400 `invalid user id` when `/users/:id` shadows the route) or
// violates the response contract; the scoped pending list is then used and the
// panel must label itself as "capability unavailable" instead of silently
// pretending the scan was exhaustive (D2/D3, #2733).
type OrphanCandidateResult struct {
	Users          []User
	Total          int
	ScannedPending int
	Unsupported    bool
}

// orphanEndpointUnsupported is the single "this IAM build does not expose
// GET /api/v1/users/orphans" predicate (#2470 D2, #2733). Call sites must not
// duplicate the condition:
//   - 404 / 405 → the route is simply absent;
//   - 400 + `{"error":"invalid user id"}` → the route is shadowed by
//     GET /users/:id, i.e. `orphans` was parsed as a user id (see
//     IAMEndpointShadowed).
func orphanEndpointUnsupported(status int, body []byte) bool {
	if status == http.StatusNotFound || status == http.StatusMethodNotAllowed {
		return true
	}
	return IAMEndpointShadowed(status, body)
}

// ListOrphanCandidatesWithToken lists pending IAM users WITHOUT the active
// organisation-relation filter applied by GET /users?status=pending.
//
// The IAM side filters non-global admins by active org relations
// (beaconiam internal/handler/user_handler.go:128-134), so "bind failed" orphans
// (no relation at all) are invisible to the scoped endpoint. The dedicated
// endpoint returns them; older IAM builds fall back to the scoped list (#2470 D2).
func (c *IAMClient) ListOrphanCandidatesWithToken(token string, minAgeMinute int) (*OrphanCandidateResult, error) {
	if token == "" {
		return nil, fmt.Errorf("ListOrphanCandidatesWithToken: empty user token")
	}
	const pageSize = 100
	const maxPages = 100 // hard cap: 10k candidates, prevents unbounded loops

	var all []User
	total := 0
	scanned := 0
	for page := 1; page <= maxPages; page++ {
		path := fmt.Sprintf("/api/v1/users/orphans?min_age_minute=%d&page_size=%d&page=%d", minAgeMinute, pageSize, page)
		respBody, statusCode, err := c.doRequestWithToken("GET", path, token, nil)
		if err != nil {
			return nil, fmt.Errorf("ListOrphanCandidatesWithToken request failed (page %d): %w", page, err)
		}
		if orphanEndpointUnsupported(statusCode, respBody) {
			log.Printf("[IAMOrphan] orphan endpoint unsupported (status=%d), fallback to scoped pending list", statusCode)
			return c.fallbackOrphanCandidatesWithToken(token)
		}
		if statusCode != http.StatusOK {
			// #2733：同上——非 200 必须带类型上抛（handler 的持久配置分支与
			// 50015 出口依赖 errors.As 拿到 *IAMClientHTTPError）。
			return nil, fmt.Errorf("ListOrphanCandidatesWithToken returned status %d (page %d): %w", statusCode, page,
				&IAMClientHTTPError{Op: "ListOrphanCandidatesWithToken", Status: statusCode, Body: string(respBody)})
		}

		// Users is a pointer so a missing "users" field (protocol error) can be
		// distinguished from a legitimately empty list (#2470 Input Truth).
		var result struct {
			Users          *[]User `json:"users"`
			Data           *[]User `json:"data"`
			Total          int     `json:"total"`
			ScannedPending int     `json:"scanned_pending"`
			PageSize       int     `json:"page_size"`
		}
		if err := json.Unmarshal(respBody, &result); err != nil {
			return nil, fmt.Errorf("failed to parse ListOrphanCandidatesWithToken response (page %d): %w", page, err)
		}
		pageUsers := result.Users
		if pageUsers == nil {
			pageUsers = result.Data
		}
		if pageUsers == nil {
			log.Printf("[IAMOrphan] orphan endpoint returned no users field (page %d), fallback to scoped pending list", page)
			return c.fallbackOrphanCandidatesWithToken(token)
		}
		all = append(all, *pageUsers...)
		total = result.Total
		scanned = result.ScannedPending

		effectivePageSize := pageSize
		if result.PageSize > 0 && result.PageSize < pageSize {
			effectivePageSize = result.PageSize
		}
		if len(*pageUsers) < effectivePageSize {
			break
		}
	}
	if total <= 0 {
		total = len(all)
	}
	if scanned <= 0 {
		// Older IAM builds may omit scanned_pending; never under-report the scan.
		scanned = len(all)
	}
	return &OrphanCandidateResult{Users: all, Total: total, ScannedPending: scanned}, nil
}

// fallbackOrphanCandidatesWithToken degrades to the relation-filtered pending
// list so a tuneloop-first / IAM-later rollout keeps working (#2470 D2).
func (c *IAMClient) fallbackOrphanCandidatesWithToken(token string) (*OrphanCandidateResult, error) {
	log.Printf("[IAMOrphan] orphan endpoint unsupported, fallback to scoped pending list")
	pending, err := c.ListPendingUsersWithToken(token)
	if err != nil {
		return nil, fmt.Errorf("fallback to scoped pending list failed: %w", err)
	}
	return &OrphanCandidateResult{
		Users:          pending,
		Total:          len(pending),
		ScannedPending: len(pending),
		Unsupported:    true,
	}, nil
}

// GetUser retrieves a single user from IAM by ID using service auth
func (c *IAMClient) GetUser(userID string) (*User, error) {
	path := fmt.Sprintf("/api/v1/users/%s", userID)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return nil, fmt.Errorf("GetUser request failed: %w", err)
	}
	if statusCode == http.StatusNotFound {
		// #1735: distinguish a deleted subject from transient failures so the
		// auth middleware can return an explicit account_not_found 401.
		return nil, fmt.Errorf("GetUser returned status %d: %w", statusCode, ErrUserNotFound)
	}
	if statusCode != http.StatusOK {
		return nil, fmt.Errorf("GetUser returned status %d: %s", statusCode, string(respBody))
	}
	var result struct {
		User *User `json:"user"`
		Data *User `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return nil, fmt.Errorf("failed to parse GetUser response: %w", err)
	}
	if result.User != nil && result.User.ID != "" {
		return result.User, nil
	}
	if result.Data != nil && result.Data.ID != "" {
		return result.Data, nil
	}
	return nil, fmt.Errorf("GetUser: user %s not found in response", userID)
}

// IsUserPending (#2815 D1) reports whether the IAM subject is still a pending
// (unactivated) account. beaconiam only creates the org relation for activatable
// users: a pending account's bind is enqueued (`queued`) and any org-scoped role
// write answers 404 (#2788 / #2815). Callers that want to defer work must treat
// only an explicit `status == "pending"` as pending; errors are returned so the
// caller can decide (this client never silently degrades to a boolean).
func (c *IAMClient) IsUserPending(userID string) (bool, error) {
	user, err := c.GetUser(userID)
	if err != nil {
		return false, fmt.Errorf("IsUserPending: %w", err)
	}
	return strings.EqualFold(strings.TrimSpace(user.Status), "pending"), nil
}

// GetUserOrgIDs (#2114) returns the IAM-authoritative ACTIVE organization ids
// of a user. beaconiam's GET /users/:id already filters is_active=true, so the
// returned list only contains active relations ("是否 B 成员" 判定的权威来源）。
// Response shapes tolerated: {organizations:[...]}, {user:{organizations}}, {data:{organizations}}.
func (c *IAMClient) GetUserOrgIDs(userID string) ([]string, error) {
	path := fmt.Sprintf("/api/v1/users/%s", userID)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return nil, fmt.Errorf("GetUserOrgIDs request failed: %w", err)
	}
	if statusCode == http.StatusNotFound {
		return nil, fmt.Errorf("GetUserOrgIDs returned status %d: %w", statusCode, ErrUserNotFound)
	}
	if statusCode != http.StatusOK {
		return nil, fmt.Errorf("GetUserOrgIDs returned status %d: %s", statusCode, string(respBody))
	}
	type orgItem struct {
		ID       string `json:"id"`
		IsActive *bool  `json:"is_active"`
	}
	var result struct {
		Organizations []orgItem `json:"organizations"`
		User          struct {
			Organizations []orgItem `json:"organizations"`
		} `json:"user"`
		Data struct {
			Organizations []orgItem `json:"organizations"`
		} `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return nil, fmt.Errorf("failed to parse GetUserOrgIDs response: %w", err)
	}
	orgs := result.Organizations
	if len(orgs) == 0 {
		orgs = result.User.Organizations
	}
	if len(orgs) == 0 {
		orgs = result.Data.Organizations
	}
	ids := make([]string, 0, len(orgs))
	for _, o := range orgs {
		if o.IsActive != nil && !*o.IsActive {
			continue
		}
		if o.ID != "" {
			ids = append(ids, o.ID)
		}
	}
	return ids, nil
}

// UserOrgRelation is one element of the IAM detail endpoint's organizations[]
// array (#2794). IAM is the single authority for a user's org identity; the
// local cache must follow it instead of deriving a stronger role on its own.
type UserOrgRelation struct {
	// OrgID is the IAM organization the relation points at.
	OrgID string
	// Role is the relation role as IAM reports it (OWNER/ADMIN/STAFF/member…),
	// kept verbatim — classification is the caller's single predicate.
	Role string
	// FunctionalRoles are the relation's functional role codes, also verbatim.
	FunctionalRoles []string
}

// GetUserRelations (#2794) returns the ACTIVE org relations of a user together
// with the relation role and functional role codes.
//
// Endpoint is the same one GetUser / GetUserOrgIDs use; the response body is
// shared but the helpers stay independent (GetUser's User struct must not grow
// this field — payment/mail callers depend on its current shape).
//
// Tolerated response shapes: {organizations:[…]}, {user:{organizations}},
// {data:{organizations}}. `functional_roles` arrives as JSON **text** from
// beaconiam (COALESCE(functional_roles::text,”)), but a native array is
// accepted too; an empty string means "no functional roles", not an error.
//
// A failed read is always an error, never an empty slice: empty means "IAM
// grants nothing", so degrading a 5xx/parse failure to [] would silently turn
// an authorized merge into "no grant" and decide the merge with wrong data.
func (c *IAMClient) GetUserRelations(userID string) ([]UserOrgRelation, error) {
	path := fmt.Sprintf("/api/v1/users/%s", userID)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return nil, fmt.Errorf("GetUserRelations request failed: %w", err)
	}
	if statusCode == http.StatusNotFound {
		return nil, fmt.Errorf("GetUserRelations returned status %d: %w", statusCode, ErrUserNotFound)
	}
	if statusCode != http.StatusOK {
		return nil, fmt.Errorf("GetUserRelations returned status %d: %s", statusCode, string(respBody))
	}

	type relationItem struct {
		ID              string          `json:"id"`
		Role            string          `json:"role"`
		FunctionalRoles json.RawMessage `json:"functional_roles"`
		IsActive        *bool           `json:"is_active"`
	}
	var result struct {
		Organizations []relationItem `json:"organizations"`
		User          struct {
			Organizations []relationItem `json:"organizations"`
		} `json:"user"`
		Data struct {
			Organizations []relationItem `json:"organizations"`
		} `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return nil, fmt.Errorf("failed to parse GetUserRelations response: %w", err)
	}
	orgs := result.Organizations
	if len(orgs) == 0 {
		orgs = result.User.Organizations
	}
	if len(orgs) == 0 {
		orgs = result.Data.Organizations
	}

	relations := make([]UserOrgRelation, 0, len(orgs))
	for _, o := range orgs {
		// The endpoint already filters is_active=true; keep the guard so a
		// relaxed upstream cannot resurrect a retired relation.
		if o.IsActive != nil && !*o.IsActive {
			continue
		}
		if strings.TrimSpace(o.ID) == "" {
			continue
		}
		roles, err := parseIAMFunctionalRoles(o.FunctionalRoles)
		if err != nil {
			return nil, fmt.Errorf("GetUserRelations: org %s functional_roles: %w", o.ID, err)
		}
		relations = append(relations, UserOrgRelation{
			OrgID:           o.ID,
			Role:            o.Role,
			FunctionalRoles: roles,
		})
	}
	return relations, nil
}

// parseIAMFunctionalRoles accepts the three shapes beaconiam has emitted for
// `functional_roles` (#2794): JSON text (`"[\"merchant_staff\"]"`), a native
// array, and empty/null (→ empty slice, never an error).
func parseIAMFunctionalRoles(raw json.RawMessage) ([]string, error) {
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" || trimmed == "null" {
		return []string{}, nil
	}
	if strings.HasPrefix(trimmed, `"`) {
		var text string
		if err := json.Unmarshal(raw, &text); err != nil {
			return nil, fmt.Errorf("decode functional_roles text: %w", err)
		}
		text = strings.TrimSpace(text)
		if text == "" {
			return []string{}, nil
		}
		var roles []string
		if err := json.Unmarshal([]byte(text), &roles); err != nil {
			return nil, fmt.Errorf("decode functional_roles JSON text %q: %w", text, err)
		}
		return roles, nil
	}
	var roles []string
	if err := json.Unmarshal(raw, &roles); err != nil {
		return nil, fmt.Errorf("decode functional_roles array: %w", err)
	}
	return roles, nil
}

// GetUserAuthState (#1735) returns the IAM-authoritative subject validity
// (token_version + status) for userID, backed by a short-TTL process-local
// cache. Errors are returned unwrapped so callers can use errors.Is against
// ErrUserNotFound; negative results are not cached.
func (c *IAMClient) GetUserAuthState(userID string) (int64, string, error) {
	if state, ok := c.authCache.get(userID); ok {
		return state.TokenVersion, state.Status, nil
	}
	u, err := c.GetUser(userID)
	if err != nil {
		return 0, "", err
	}
	state := userAuthState{TokenVersion: u.TokenVersion, Status: u.Status}
	c.authCache.set(userID, state)
	return state.TokenVersion, state.Status, nil
}

// GetUserEmailStatus fetches email confirmation timestamps from IAM
// Handles flat user response format: {"id": "...", "email": "...", ...}
func (c *IAMClient) GetUserEmailStatus(userID string) (*time.Time, *time.Time, error) {
	path := fmt.Sprintf("/api/v1/users/%s", userID)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return nil, nil, fmt.Errorf("GetUserEmailStatus request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return nil, nil, fmt.Errorf("GetUserEmailStatus returned status %d: %s", statusCode, string(respBody))
	}

	// Try flat user response first
	var flatUser struct {
		EmailSentAt      *time.Time `json:"email_sent_at,omitempty"`
		EmailConfirmedAt *time.Time `json:"email_confirmed_at,omitempty"`
	}
	if err := json.Unmarshal(respBody, &flatUser); err == nil {
		return flatUser.EmailSentAt, flatUser.EmailConfirmedAt, nil
	}

	// Fallback: try nested formats
	var nested struct {
		User *struct {
			EmailSentAt      *time.Time `json:"email_sent_at,omitempty"`
			EmailConfirmedAt *time.Time `json:"email_confirmed_at,omitempty"`
		} `json:"user"`
		Data *struct {
			EmailSentAt      *time.Time `json:"email_sent_at,omitempty"`
			EmailConfirmedAt *time.Time `json:"email_confirmed_at,omitempty"`
		} `json:"data"`
	}
	if err := json.Unmarshal(respBody, &nested); err == nil {
		if nested.User != nil {
			return nested.User.EmailSentAt, nested.User.EmailConfirmedAt, nil
		}
		if nested.Data != nil {
			return nested.Data.EmailSentAt, nested.Data.EmailConfirmedAt, nil
		}
	}

	return nil, nil, fmt.Errorf("GetUserEmailStatus: email fields not found in response")
}

// ResendEmailConfirmation requests IAM to resend the email confirmation email
func (c *IAMClient) ResendEmailConfirmation(userID string) error {
	req := map[string]interface{}{
		"user_ids": []string{userID},
	}
	respBody, statusCode, err := c.doRequest("POST", "/api/v1/users/resend-confirmation", req)
	if err != nil {
		return fmt.Errorf("ResendEmailConfirmation request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("ResendEmailConfirmation returned status %d: %s", statusCode, string(respBody))
	}
	return nil
}

func (c *IAMClient) CreateUser(req *CreateUserRequest) (*CreateUserResponse, error) {
	respBody, statusCode, err := c.doRequest("POST", "/api/v1/users", req)
	if err != nil {
		return nil, fmt.Errorf("CreateUser request failed: %w", err)
	}

	if statusCode == http.StatusConflict {
		return nil, fmt.Errorf("%w: %s", ErrIAMUserExists, string(respBody))
	}
	if statusCode >= http.StatusBadRequest && statusCode < http.StatusInternalServerError {
		return nil, fmt.Errorf("%w: %s", ErrIAMInvalidRequest, string(respBody))
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return nil, fmt.Errorf("CreateUser returned status %d: %s", statusCode, string(respBody))
	}

	var result struct {
		Data CreateUserResponse `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil || result.Data.UserID == "" {
		var direct CreateUserResponse
		if err2 := json.Unmarshal(respBody, &direct); err2 == nil {
			if direct.UserID != "" {
				return &direct, nil
			}
		}
		return nil, fmt.Errorf("failed to parse CreateUser response: %w", err)
	}

	log.Printf("[IAMClient] Created user: user_id=%s, status=%s", result.Data.UserID, result.Data.Status)
	return &result.Data, nil
}

// PurgeUser physically deletes an IAM user (and wx bindings / org relations).
// Used for registration-flow rollback when wx-bind fails after CreateUser —
// soft deactivation does not release username/email/phone uniqueness (#1644).
func (c *IAMClient) PurgeUser(userID string) error {
	respBody, statusCode, err := c.doRequest("DELETE", "/api/v1/users/"+userID+"/purge", nil)
	if err != nil {
		return fmt.Errorf("PurgeUser request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("PurgeUser returned status %d: %s", statusCode, string(respBody))
	}
	return nil
}

func (c *IAMClient) CreateUserWithToken(token string, req *CreateUserRequest) (*CreateUserResponse, error) {
	respBody, statusCode, err := c.doRequestWithToken("POST", "/api/v1/users", token, req)
	if err != nil {
		return nil, fmt.Errorf("CreateUser request failed: %w", err)
	}

	if statusCode == http.StatusConflict {
		return nil, fmt.Errorf("%w: %s", ErrIAMUserExists, string(respBody))
	}
	if statusCode >= http.StatusBadRequest && statusCode < http.StatusInternalServerError {
		return nil, fmt.Errorf("%w: %s", ErrIAMInvalidRequest, string(respBody))
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return nil, fmt.Errorf("CreateUser returned status %d: %s", statusCode, string(respBody))
	}

	var result struct {
		Data CreateUserResponse `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil || result.Data.UserID == "" {
		var direct CreateUserResponse
		if err2 := json.Unmarshal(respBody, &direct); err2 == nil {
			if direct.UserID != "" {
				return &direct, nil
			}
		}
		return nil, fmt.Errorf("failed to parse CreateUser response: %w", err)
	}

	log.Printf("[IAMClient] Created user with user token: user_id=%s, status=%s", result.Data.UserID, result.Data.Status)
	return &result.Data, nil
}

// ResolveUserOpenid 按用户解析其绑定的微信 openid（#2016 S1）。
// 权威源为 beaconiam `wx_user_bindings`（替代已废弃的单值缓存列 users.wx_openid）。
// identifier = beaconiam 用户 id（即 IAM sub）或 username/phone；未绑定返回 ("", nil)。
func (c *IAMClient) ResolveUserOpenid(identifier string) (string, error) {
	path := fmt.Sprintf("/api/v1/internal/users/%s/wx-openid", strings.TrimSpace(identifier))
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return "", fmt.Errorf("ResolveUserOpenid request failed: %w", err)
	}
	if statusCode == http.StatusNotFound {
		return "", nil // 该用户无微信绑定
	}
	if statusCode != http.StatusOK {
		return "", fmt.Errorf("ResolveUserOpenid returned status %d: %s", statusCode, string(respBody))
	}
	var result struct {
		Openid string `json:"openid"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return "", fmt.Errorf("failed to parse ResolveUserOpenid response: %w", err)
	}
	return result.Openid, nil
}

// GrantCustomerRole 授予顾客身份（#2031 A，B1：role-based，无组织创建）。
func (c *IAMClient) GrantCustomerRole(userID string) error {
	path := fmt.Sprintf("/api/v1/users/%s/customer-role", strings.TrimSpace(userID))
	respBody, statusCode, err := c.doRequest("POST", path, map[string]string{})
	if err != nil {
		return fmt.Errorf("GrantCustomerRole request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("GrantCustomerRole returned status %d: %s", statusCode, string(respBody))
	}
	return nil
}

type UpdateUserRequest struct {
	Nickname    *string `json:"nickname,omitempty"`
	Username    *string `json:"username,omitempty"`
	Name        string  `json:"name,omitempty"`
	Email       string  `json:"email,omitempty"`
	Phone       string  `json:"phone,omitempty"`
	Password    string  `json:"password,omitempty"`
	Status      string  `json:"status,omitempty"` // e.g. init → active after payment (#1682)
	CallbackURL string  `json:"callback_url,omitempty"`
	OperatorID  string  `json:"operator_id,omitempty"`
	WxOpenid    *string `json:"wx_openid,omitempty"`
}

// rejectDirectWxOpenidUpdate（#2410 D5）：非空 wx_openid 不得经 UpdateUser 写入。
// IAM UpdateUser 的 wx_openid 分支是 #483 的多绑定 upsert，会绕过 #2228 needs_merge；
// 空值解绑保留。绑定/换绑必须走 IAMService.WxBind（/api/v1/auth/wx-bind）。
func rejectDirectWxOpenidUpdate(req *UpdateUserRequest) error {
	if req != nil && req.WxOpenid != nil && strings.TrimSpace(*req.WxOpenid) != "" {
		return errors.New("direct wx_openid update is forbidden: use WxBind (/api/v1/auth/wx-bind) so needs_merge is enforced")
	}
	return nil
}

func (c *IAMClient) UpdateUser(userID string, req *UpdateUserRequest) error {
	if err := rejectDirectWxOpenidUpdate(req); err != nil {
		return err
	}
	path := fmt.Sprintf("/api/v1/users/%s", userID)
	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("UpdateUser request failed: %w", err)
	}

	if statusCode == http.StatusForbidden {
		// #2601：类型化（Status 供 services.ClassifyIAMFailure 用），Error() 文本
		// 与改造前逐字一致（"permission denied: <body>"）。
		return &IAMClientHTTPError{Op: "UpdateUser", Status: statusCode, Body: string(respBody)}
	}
	if statusCode == http.StatusNotFound {
		// #2601：旧文本 "user not found: <id>" 无法被 errors.As 取状态（Unbind 会退化
		// 成瞬时类）。改为类型化；Error() 形如 "UpdateUser returned status 404: <body>"，
		// 仅影响日志与 ASCII message（前端走码表），无测试/文档依赖旧串。
		return &IAMClientHTTPError{Op: "UpdateUser", Status: statusCode, Body: string(respBody)}
	}
	if statusCode != http.StatusOK {
		// #2601：类型化；Error() 与旧串 "UpdateUser returned status <n>: <body>" 逐字一致。
		return &IAMClientHTTPError{Op: "UpdateUser", Status: statusCode, Body: string(respBody)}
	}

	log.Printf("[IAMClient] Updated user: user_id=%s", userID)
	return nil
}

func (c *IAMClient) UpdateUserPassword(userID, newPassword string) error {
	return c.UpdateUser(userID, &UpdateUserRequest{
		Password: newPassword,
	})
}

type BindUserRequest struct {
	Action     string `json:"action"`
	Role       string `json:"role,omitempty"`
	OperatorID string `json:"operator_id,omitempty"`
}

func (c *IAMClient) BindUserToOrganization(userID, orgID, role, operatorID string) error {
	// #3257 D3：写入口 fail-closed —— 非法关系角色在 doRequest 之前拒绝（零 HTTP、零写入）。
	resolvedRole, roleErr := ResolveIAMRelationRole(role)
	if roleErr != nil {
		return fmt.Errorf("BindUser invalid relation role: %w", roleErr)
	}
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/bind", orgID, userID)
	req := &BindUserRequest{
		Action:     "bind",
		Role:       resolvedRole,
		OperatorID: operatorID,
	}
	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("BindUser request failed: %w", err)
	}

	if statusCode == http.StatusBadRequest {
		return fmt.Errorf("bad request (sole admin cannot be demoted): %s", string(respBody))
	}
	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user or organization not found: user=%s org=%s", userID, orgID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("BindUser returned status %d: %s", statusCode, string(respBody))
	}

	log.Printf("[IAMClient] Bound user %s to org %s with role %s", userID, orgID, role)

	// Increment perm_version to notify clients of permission change
	c.IncrementPermVersion()

	return nil
}

// CheckMembership calls BindUser and returns whether the user is already bound to the org.
// Returns (isBound, error). When isBound=true, the user is already an active member.
// When false, a new bind task was queued (user not yet in org).
func (c *IAMClient) CheckMembership(userID, orgID string) (bool, error) {
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/bind", orgID, userID)
	req := &BindUserRequest{
		Action: "bind",
		Role:   "OWNER",
	}
	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return false, fmt.Errorf("CheckMembership request failed: %w", err)
	}

	if statusCode != http.StatusOK {
		return false, fmt.Errorf("CheckMembership returned status %d: %s", statusCode, string(respBody))
	}

	if strings.Contains(string(respBody), "bound") {
		log.Printf("[IAMClient] User %s is already bound to org %s", userID, orgID)
		return true, nil
	}

	log.Printf("[IAMClient] User %s not yet bound to org %s (task queued)", userID, orgID)
	return false, nil
}

// BindUserToOrganizationWithToken binds a user to an organization with the
// caller's own token. It keeps the historical signature for its callers; the
// queued/pending information is exposed by the *Detailed variant (#2788 D2).
func (c *IAMClient) BindUserToOrganizationWithToken(token, userID, orgID, role, operatorID string) error {
	_, err := c.BindUserToOrganizationWithTokenDetailed(token, userID, orgID, role, operatorID)
	return err
}

// BindUserToOrganizationWithTokenDetailed is BindUserToOrganizationWithToken
// plus the IAM truth "the binding was only queued".
//
// beaconiam does not create the organization relation for a user whose status is
// still `pending` (invite flow): it enqueues the bind in `user_task_queues` and
// answers 200 with a body containing `queued`
// (`~/beaconiam/internal/handler/org_handler.go:1103-1126`). Callers must not
// treat that as an active relationship — a role-template assignment for such a
// user is answered with 404 `user not found in organization` (#2788 symptom ②).
func (c *IAMClient) BindUserToOrganizationWithTokenDetailed(token, userID, orgID, role, operatorID string) (bool, error) {
	// #3257 D3：同 BindUserToOrganization，写入口 fail-closed（零 HTTP、零写入）。
	resolvedRole, roleErr := ResolveIAMRelationRole(role)
	if roleErr != nil {
		return false, fmt.Errorf("BindUser invalid relation role: %w", roleErr)
	}
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/bind", orgID, userID)
	req := &BindUserRequest{
		Action:     "bind",
		Role:       resolvedRole,
		OperatorID: operatorID,
	}
	respBody, statusCode, err := c.doRequestWithToken("PUT", path, token, req)
	if err != nil {
		return false, fmt.Errorf("BindUser request failed: %w", err)
	}

	if statusCode == http.StatusBadRequest {
		return false, fmt.Errorf("bad request (sole admin cannot be demoted): %s", string(respBody))
	}
	if statusCode == http.StatusForbidden {
		return false, fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return false, fmt.Errorf("user or organization not found: user=%s org=%s", userID, orgID)
	}
	if statusCode != http.StatusOK {
		return false, fmt.Errorf("BindUser returned status %d: %s", statusCode, string(respBody))
	}

	// #2788 D2: `queued` = pending user, relation NOT created yet.
	queued := strings.Contains(strings.ToLower(string(respBody)), "queued")
	if queued {
		log.Printf("[IAMClient] Bind user %s to org %s queued (pending activation)", userID, orgID)
		return true, nil
	}

	log.Printf("[IAMClient] Bound user %s to org %s with role %s (user token)", userID, orgID, role)

	// Increment perm_version to notify clients of permission change
	c.IncrementPermVersion()

	return false, nil
}

func (c *IAMClient) UnbindUserFromOrganization(userID, orgID, operatorID string) error {
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/bind", orgID, userID)
	req := &BindUserRequest{
		Action:     "unbind",
		OperatorID: operatorID,
	}
	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("UnbindUser request failed: %w", err)
	}

	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user or organization not found: user=%s org=%s", userID, orgID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("UnbindUser returned status %d: %s", statusCode, string(respBody))
	}

	log.Printf("[IAMClient] Unbound user %s from org %s", userID, orgID)

	// Increment perm_version to notify clients of permission change
	c.IncrementPermVersion()

	return nil
}

// UpdateUserRoleRequest is the JSON body contract for the IAM org-role endpoint.
// #2461: beaconiam (a7e2845) binds the role from the JSON body on PUT; Echo's
// default binder does not read the query string for PUT, so the previous
// `?role=` form always produced 400 "role is required".
type UpdateUserRoleRequest struct {
	Role string `json:"role"`
}

func (c *IAMClient) UpdateUserRoleInOrg(orgID, userID, role string) error {
	// #3257 D3：写入口 fail-closed（零 HTTP、零写入）。
	resolvedRole, roleErr := ResolveIAMRelationRole(role)
	if roleErr != nil {
		return fmt.Errorf("UpdateUserRole invalid relation role: %w", roleErr)
	}
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/role", orgID, userID)
	req := &UpdateUserRoleRequest{Role: resolvedRole}
	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("UpdateUserRole request failed: %w", err)
	}

	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user or organization not found: user=%s org=%s", userID, orgID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("UpdateUserRole returned status %d: %s", statusCode, string(respBody))
	}

	log.Printf("[IAMClient] Updated user %s role to %s in org %s", userID, role, orgID)

	// Increment perm_version to notify clients of permission change
	c.IncrementPermVersion()

	return nil
}

func (c *IAMClient) DeleteUser(iamUserID string) error {
	path := fmt.Sprintf("/api/v1/users/%s", iamUserID)
	respBody, statusCode, err := c.doRequest("DELETE", path, nil)
	if err != nil {
		return fmt.Errorf("DeleteUser request failed: %w", err)
	}

	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user not found: %s", iamUserID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("DeleteUser returned status %d: %s", statusCode, string(respBody))
	}

	log.Printf("[IAMClient] Deleted user: user_id=%s", iamUserID)
	return nil
}

type ResetPasswordResult struct {
	Sent    int `json:"sent"`
	Skipped int `json:"skipped"`
}

func (c *IAMClient) ResetPasswordWithToken(userToken string, userIDs []string, redirectURL string, culture string) (*ResetPasswordResult, error) {
	req := map[string]interface{}{
		"user_ids":     userIDs,
		"redirect_url": redirectURL,
		"culture":      culture,
	}
	respBody, statusCode, err := c.doRequestWithToken("POST", "/api/v1/users/reset-password", userToken, req)
	if err != nil {
		return nil, fmt.Errorf("ResetPassword request failed: %w", err)
	}

	if statusCode == http.StatusForbidden {
		return nil, fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode != http.StatusOK {
		return nil, fmt.Errorf("ResetPassword returned status %d: %s", statusCode, string(respBody))
	}

	var result struct {
		Data ResetPasswordResult `json:"data"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		var direct ResetPasswordResult
		if err2 := json.Unmarshal(respBody, &direct); err2 == nil {
			return &direct, nil
		}
		return nil, fmt.Errorf("failed to parse ResetPassword response: %w", err)
	}

	return &result.Data, nil
}

func (c *IAMClient) RequestPasswordReset(userID string) error {
	req := map[string]interface{}{
		"user_ids": []string{userID},
	}
	respBody, statusCode, err := c.doRequest("POST", "/api/v1/users/reset-password", req)
	if err != nil {
		return fmt.Errorf("RequestPasswordReset failed: %w", err)
	}
	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("RequestPasswordReset returned status %d: %s", statusCode, string(respBody))
	}
	return nil
}

// --- WithToken variants (for user identity scoping) ---

// DeleteOrganizationWithToken deactivates an organization on behalf of an
// end-user (their bearer token), so IAM can attribute the change and enforce the
// caller's own organization permission. A 401/403 is reported as ErrIAMForbidden
// so the caller can escalate to service credentials (#2743 D2).
func (c *IAMClient) DeleteOrganizationWithToken(token, orgID string) error {
	token = strings.TrimSpace(token)
	if token == "" {
		return fmt.Errorf("%w: user token is required", ErrIAMInvalidRequest)
	}
	if err := c.deleteOrganization(token, orgID); err != nil {
		return err
	}
	log.Printf("[IAMClient] Deleted organization with user token: org_id=%s", orgID)
	return nil
}

// deleteOrganization is the single implementation behind both public entry
// points: an empty token means service credentials, a non-empty token means the
// caller's bearer token.
//
// #2743: the upstream contract is `DELETE /api/v1/organizations/{org_id}`
// (beaconiam `cmd/api/main.go`), which is a soft deactivation (`is_active=false`).
// The previously used `DELETE /api/v1/namespaces/{ns}/organizations/{org}` route
// does not exist upstream and failed with a permanent 404, so the namespace
// round-trip is dropped entirely.
//
// Status mapping mirrors updateOrganizationName so callers can branch on
// `errors.Is` instead of matching strings:
//
//	200/204          → nil
//	401/403          → ErrIAMForbidden        (caller may escalate to service creds)
//	404 endpoint     → *IAMClientHTTPError    (upstream route missing → 500/50015)
//	404 business     → ErrIAMOrgNotFound      (already gone → idempotent)
//	other            → *IAMClientHTTPError    (ClassifyIAMFailure: 5xx→502, 4xx→500)
func (c *IAMClient) deleteOrganization(token, orgID string) error {
	orgID = strings.TrimSpace(orgID)
	if orgID == "" {
		return fmt.Errorf("%w: organization id is required", ErrIAMInvalidRequest)
	}

	path := fmt.Sprintf("/api/v1/organizations/%s", orgID)
	var (
		respBody   []byte
		statusCode int
		err        error
	)
	if token == "" {
		respBody, statusCode, err = c.doRequest("DELETE", path, nil)
	} else {
		respBody, statusCode, err = c.doRequestWithToken("DELETE", path, token, nil)
	}
	if err != nil {
		return fmt.Errorf("DeleteOrganization request failed: %w", err)
	}

	switch statusCode {
	case http.StatusOK, http.StatusNoContent:
		return nil
	case http.StatusUnauthorized, http.StatusForbidden:
		return fmt.Errorf("%w: %s", ErrIAMForbidden, string(respBody))
	case http.StatusNotFound:
		// #2707 口径：传输层 404（上游未部署该路由）与业务 404（组织不存在）
		// 必须可判别；判据只来自 services.IAMEndpointMissing。
		if IAMEndpointMissing(statusCode, respBody) {
			return &IAMClientHTTPError{Op: "DeleteOrganization", Status: statusCode, Body: string(respBody)}
		}
		return fmt.Errorf("%w: %s", ErrIAMOrgNotFound, string(respBody))
	default:
		return &IAMClientHTTPError{Op: "DeleteOrganization", Status: statusCode, Body: string(respBody)}
	}
}

func (c *IAMClient) UpdateUserWithToken(token, userID string, req *UpdateUserRequest) error {
	if err := rejectDirectWxOpenidUpdate(req); err != nil {
		return err
	}
	path := fmt.Sprintf("/api/v1/users/%s", userID)
	respBody, statusCode, err := c.doRequestWithToken("PUT", path, token, req)
	if err != nil {
		return fmt.Errorf("UpdateUserWithToken request failed: %w", err)
	}
	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user not found: %s", userID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("UpdateUserWithToken returned status %d: %s", statusCode, string(respBody))
	}
	log.Printf("[IAMClient] Updated user with user token: user_id=%s", userID)
	return nil
}

func (c *IAMClient) UnbindUserFromOrganizationWithToken(token, userID, orgID, operatorID string) error {
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/bind", orgID, userID)
	req := &BindUserRequest{
		Action:     "unbind",
		OperatorID: operatorID,
	}
	respBody, statusCode, err := c.doRequestWithToken("PUT", path, token, req)
	if err != nil {
		return fmt.Errorf("UnbindUserWithToken request failed: %w", err)
	}
	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user or organization not found: user=%s org=%s", userID, orgID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("UnbindUserWithToken returned status %d: %s", statusCode, string(respBody))
	}
	log.Printf("[IAMClient] Unbound user with user token: user=%s org=%s", userID, orgID)
	c.IncrementPermVersion()
	return nil
}

func (c *IAMClient) UpdateUserRoleInOrgWithToken(token, orgID, userID, role string) error {
	// #3257 D3：写入口 fail-closed（零 HTTP、零写入）。
	resolvedRole, roleErr := ResolveIAMRelationRole(role)
	if roleErr != nil {
		return fmt.Errorf("UpdateUserRole invalid relation role: %w", roleErr)
	}
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/role", orgID, userID)
	req := &UpdateUserRoleRequest{Role: resolvedRole}
	respBody, statusCode, err := c.doRequestWithToken("PUT", path, token, req)
	if err != nil {
		return fmt.Errorf("UpdateUserRoleWithToken request failed: %w", err)
	}
	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user or organization not found: user=%s org=%s", userID, orgID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("UpdateUserRoleWithToken returned status %d: %s", statusCode, string(respBody))
	}
	log.Printf("[IAMClient] Updated user role with user token: user=%s role=%s org=%s", userID, role, orgID)
	c.IncrementPermVersion()
	return nil
}

// IAMTransferOwnershipError carries a non-2xx transfer-ownership response so
// callers can map IAM status codes precisely (403/404/409/400/5xx) instead of
// swallowing the failure (#2546 D5). Body keeps the raw upstream bytes so the
// endpoint-missing predicate can inspect the response envelope (#2706).
type IAMTransferOwnershipError struct {
	StatusCode int
	Message    string
	Body       []byte
}

func (e *IAMTransferOwnershipError) Error() string {
	if e.Message != "" {
		return fmt.Sprintf("transfer ownership failed (status %d): %s", e.StatusCode, e.Message)
	}
	return fmt.Sprintf("transfer ownership failed (status %d)", e.StatusCode)
}

// IsEndpointMissing reports whether the upstream IAM build does not expose the
// transfer-ownership route at all (#2706). Delegates to the single envelope
// predicate in iam_failure.go so the criterion is not duplicated.
func (e *IAMTransferOwnershipError) IsEndpointMissing() bool {
	if e == nil {
		return false
	}
	return IAMEndpointMissing(e.StatusCode, e.Body)
}

// TransferOwnershipWithToken moves the single OWNER relation of an IAM
// organization to targetUserID (beaconiam#508: POST
// /api/v1/organizations/:id/transfer-ownership).
//
// IAM performs the transfer in one transaction (previous OWNER -> ADMIN, target
// -> OWNER, audit log) and bumps perm_version itself, so the caller must not call
// IncrementPermVersion() again (#2546 D6).
func (c *IAMClient) TransferOwnershipWithToken(token, orgID, targetUserID string) error {
	path := fmt.Sprintf("/api/v1/organizations/%s/transfer-ownership", orgID)
	respBody, statusCode, err := c.doRequestWithToken("POST", path, token, map[string]string{"user_id": targetUserID})
	if err != nil {
		return fmt.Errorf("TransferOwnership request failed: %w", err)
	}
	if statusCode == http.StatusOK {
		log.Printf("[IAMClient] Transferred org %s ownership to user %s (user token)", orgID, targetUserID)
		return nil
	}
	return &IAMTransferOwnershipError{StatusCode: statusCode, Message: iamErrorMessage(respBody), Body: respBody}
}

// iamErrorMessage extracts beaconiam's `{"error": "..."}` (or `message`) payload
// so handlers can surface the upstream reason verbatim.
func iamErrorMessage(body []byte) string {
	var payload struct {
		Error   string `json:"error"`
		Message string `json:"message"`
	}
	if err := json.Unmarshal(body, &payload); err == nil {
		if payload.Error != "" {
			return payload.Error
		}
		if payload.Message != "" {
			return payload.Message
		}
	}
	text := strings.TrimSpace(string(body))
	if len(text) > 300 {
		text = text[:300]
	}
	return text
}

func (c *IAMClient) DeleteUserWithToken(token, iamUserID string) error {
	path := fmt.Sprintf("/api/v1/users/%s", iamUserID)
	respBody, statusCode, err := c.doRequestWithToken("DELETE", path, token, nil)
	if err != nil {
		return fmt.Errorf("DeleteUserWithToken request failed: %w", err)
	}
	if statusCode == http.StatusForbidden {
		return fmt.Errorf("permission denied: %s", string(respBody))
	}
	if statusCode == http.StatusNotFound {
		return fmt.Errorf("user not found: %s", iamUserID)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("DeleteUserWithToken returned status %d: %s", statusCode, string(respBody))
	}
	log.Printf("[IAMClient] Deleted user with user token: user_id=%s", iamUserID)
	return nil
}

func ExtractUserToken(c *gin.Context) string {
	if token, err := c.Cookie("token"); err == nil && token != "" {
		return token
	}
	authHeader := c.GetHeader("Authorization")
	if strings.HasPrefix(authHeader, "Bearer ") {
		return strings.TrimPrefix(authHeader, "Bearer ")
	}
	return ""
}

// PermissionDef represents a customer permission.
type PermissionDef struct {
	Code        string `json:"code"`
	Name        string `json:"name"`
	Description string `json:"description,omitempty"`
	BitCode     int    `json:"-"`
}

// PermissionMapping represents a registered customer permission with bit code.
type PermissionMapping struct {
	Code     string `json:"code"`
	BitCode  int    `json:"bit_code"`
	Name     string `json:"name"`
	IsActive bool   `json:"is_active"`
}

type setPermissionCodesReq struct {
	PermissionCodes []string `json:"permission_codes,omitempty"`
	RawBits         bool     `json:"raw_bits,omitempty"`
	CusPerm         int64    `json:"cus_perm,omitempty"`
	CusPermExt      []byte   `json:"cus_perm_ext,omitempty"`
}

// SetUserCustomerPermissions sets the cus_perm bitmap for a user in an organization.
// Sends raw bit values — no code→bit mapping needed (beaconiam #293 Phase 1).
func (c *IAMClient) SetUserCustomerPermissions(orgID, userID string, cusPerm int64, cusPermExt []byte) error {
	req := setPermissionCodesReq{RawBits: true, CusPerm: cusPerm, CusPermExt: cusPermExt}
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/customer-permissions", orgID, userID)

	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("SetUserCustomerPermissions request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("SetUserCustomerPermissions returned status %d: %s", statusCode, string(respBody))
	}

	// Increment perm_version to notify clients of permission change
	c.IncrementPermVersion()

	return nil
}

// GetUserCustomerPermissions retrieves a user's customer permissions in an org.
func (c *IAMClient) GetUserCustomerPermissions(orgID, userID string) (map[string]interface{}, int64, error) {
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/customer-permissions", orgID, userID)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return nil, 0, fmt.Errorf("GetUserCustomerPermissions request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return nil, 0, fmt.Errorf("GetUserCustomerPermissions returned status %d: %s", statusCode, string(respBody))
	}

	var result struct {
		CusPerm    int64  `json:"cus_perm"`
		CusPermExt string `json:"cus_perm_ext"`
		OrgID      string `json:"org_id"`
		UserID     string `json:"user_id"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return nil, 0, fmt.Errorf("failed to parse response: %w", err)
	}

	resp := map[string]interface{}{
		"cus_perm": result.CusPerm,
		"org_id":   result.OrgID,
		"user_id":  result.UserID,
	}
	return resp, result.CusPerm, nil
}

// SetUserCustomerPermissionsCodes sets the cus_perm via permission codes (backward compatibility).
// Used before beaconiam #293 Phase 1 raw_bits support is deployed.
func (c *IAMClient) SetUserCustomerPermissionsCodes(orgID, userID string, permCodes []string) error {
	req := setPermissionCodesReq{PermissionCodes: permCodes}
	path := fmt.Sprintf("/api/v1/organizations/%s/users/%s/customer-permissions", orgID, userID)

	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("SetUserCustomerPermissions request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("SetUserCustomerPermissions returned status %d: %s", statusCode, string(respBody))
	}

	c.IncrementPermVersion()
	return nil
}

// GetNamespace returns the configured namespace name.
func (c *IAMClient) GetNamespace() string {
	return c.namespace
}

// IncrementPermVersion increments the global permission version in IAM.
func (c *IAMClient) IncrementPermVersion() error {
	path := "/api/v1/perm-version/increment"
	respBody, statusCode, err := c.doRequest("POST", path, nil)
	if err != nil {
		return fmt.Errorf("IncrementPermVersion request failed: %w", err)
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return fmt.Errorf("IncrementPermVersion returned status %d: %s", statusCode, string(respBody))
	}
	log.Printf("[IAMClient] Incremented perm_version")
	return nil
}

// SyncRoleTemplateSysPerm syncs the sys_perm for a role template in IAM.
func (c *IAMClient) SyncRoleTemplateSysPerm(namespaceID, roleCode string, sysPermBits []int) error {
	roleTemplates, err := c.ListRoleTemplates(namespaceID)
	if err != nil {
		return fmt.Errorf("SyncRoleTemplateSysPerm: failed to list role templates: %w", err)
	}

	var targetID string
	for _, rt := range roleTemplates {
		if rt.Code == roleCode {
			targetID = rt.ID
			break
		}
	}
	if targetID == "" {
		return fmt.Errorf("SyncRoleTemplateSysPerm: role template not found for code %s", roleCode)
	}

	sysPerm := int64(0)
	for _, b := range sysPermBits {
		if b >= 0 && b < 64 {
			sysPerm |= 1 << b
		}
	}

	path := fmt.Sprintf("/api/v1/namespaces/%s/role-templates/%s", namespaceID, targetID)
	req := map[string]interface{}{
		"sys_perm": sysPerm,
	}
	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("SyncRoleTemplateSysPerm request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("SyncRoleTemplateSysPerm returned status %d: %s", statusCode, string(respBody))
	}

	log.Printf("[IAMClient] Synced sys_perm for role %s: bits=%v → %d", roleCode, sysPermBits, sysPerm)
	return nil
}

// ListRoleTemplates returns the role templates for a namespace.
func (c *IAMClient) ListRoleTemplates(namespaceID string) ([]struct {
	ID   string `json:"id"`
	Code string `json:"code"`
}, error) {
	path := fmt.Sprintf("/api/v1/namespaces/%s/role-templates", namespaceID)
	respBody, statusCode, err := c.doRequest("GET", path, nil)
	if err != nil {
		return nil, fmt.Errorf("ListRoleTemplates request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return nil, fmt.Errorf("ListRoleTemplates returned status %d: %s", statusCode, string(respBody))
	}

	var result []struct {
		ID   string `json:"id"`
		Code string `json:"code"`
	}
	// Try wrapped format first, then plain array
	var wrapped struct {
		Templates []struct {
			ID   string `json:"id"`
			Code string `json:"code"`
		} `json:"role_templates"`
	}
	if err := json.Unmarshal(respBody, &wrapped); err == nil && len(wrapped.Templates) > 0 {
		return wrapped.Templates, nil
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return nil, fmt.Errorf("failed to parse ListRoleTemplates response: %w", err)
	}
	return result, nil
}

// SyncRoleTemplateCusPerm syncs the cus_perm bitmap for a role template in IAM.
func (c *IAMClient) SyncRoleTemplateCusPerm(namespaceID, roleCode string, cusPerm int64, cusPermExt []byte) error {
	roleTemplates, err := c.ListRoleTemplates(namespaceID)
	if err != nil {
		return fmt.Errorf("SyncRoleTemplateCusPerm: failed to list role templates: %w", err)
	}

	var targetID string
	for _, rt := range roleTemplates {
		if rt.Code == roleCode {
			targetID = rt.ID
			break
		}
	}
	if targetID == "" {
		return fmt.Errorf("SyncRoleTemplateCusPerm: role template not found for code %s", roleCode)
	}

	path := fmt.Sprintf("/api/v1/namespaces/%s/role-templates/%s", namespaceID, targetID)
	req := map[string]interface{}{
		"cus_perm":     cusPerm,
		"cus_perm_ext": cusPermExt,
	}
	respBody, statusCode, err := c.doRequest("PUT", path, req)
	if err != nil {
		return fmt.Errorf("SyncRoleTemplateCusPerm request failed: %w", err)
	}
	if statusCode != http.StatusOK {
		return fmt.Errorf("SyncRoleTemplateCusPerm returned status %d: %s", statusCode, string(respBody))
	}

	log.Printf("[IAMClient] Synced cus_perm for role %s", roleCode)
	return nil
}

// CreateRoleTemplate creates a new custom role template in IAM.
// IAM defaults sys_perm=0 for custom roles created via this endpoint.
// Returns the created template ID.
func (c *IAMClient) CreateRoleTemplate(namespaceID, code, name string, cusPerm int64, cusPermExt []byte) (string, error) {
	path := fmt.Sprintf("/api/v1/namespaces/%s/role-templates", namespaceID)
	req := map[string]interface{}{
		"code":         code,
		"name":         name,
		"sys_perm":     0,
		"cus_perm":     cusPerm,
		"cus_perm_ext": cusPermExt,
	}
	respBody, statusCode, err := c.doRequest("POST", path, req)
	if err != nil {
		return "", fmt.Errorf("CreateRoleTemplate request failed: %w", err)
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return "", fmt.Errorf("CreateRoleTemplate returned status %d: %s", statusCode, string(respBody))
	}

	var result struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return "", fmt.Errorf("CreateRoleTemplate: failed to parse response: %w", err)
	}
	if result.ID == "" {
		return "", fmt.Errorf("CreateRoleTemplate: IAM response missing template id")
	}

	log.Printf("[IAMClient] Created role template: code=%s id=%s", code, result.ID)
	return result.ID, nil
}

// AssignRoleTemplateToUser assigns a functional role template to a user in IAM.
func (c *IAMClient) AssignRoleTemplateToUser(userID, templateID string) error {
	path := fmt.Sprintf("/api/v1/users/%s/roles", userID)
	req := map[string]string{"role_template_id": templateID}
	respBody, statusCode, err := c.doRequest("POST", path, req)
	if err != nil {
		return fmt.Errorf("AssignRoleTemplateToUser request failed: %w", err)
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return fmt.Errorf("AssignRoleTemplateToUser returned status %d: %s", statusCode, string(respBody))
	}
	log.Printf("[IAMClient] Assigned role template %s to user %s", templateID, userID)
	return nil
}

// AssignRoleTemplateToUserWithToken assigns a functional role template using the caller's token.
func (c *IAMClient) AssignRoleTemplateToUserWithToken(token, userID, orgID, roleCode string) error {
	path := fmt.Sprintf("/api/v1/users/%s/roles", userID)
	req := map[string]interface{}{"role_ids": []string{roleCode}, "org_id": orgID}
	respBody, statusCode, err := c.doRequestWithToken("POST", path, token, req)
	if err != nil {
		return fmt.Errorf("AssignRoleTemplateToUserWithToken request failed: %w", err)
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return fmt.Errorf("AssignRoleTemplateToUserWithToken returned status %d: %s", statusCode, string(respBody))
	}
	log.Printf("[IAMClient] Assigned role template %s to user %s (via user token)", roleCode, userID)
	return nil
}

// NamespaceAppResponse represents a registered OAuth app returned by IAM.
type NamespaceAppResponse struct {
	AppID        string   `json:"app_id"`
	AppType      string   `json:"app_type"`
	ClientID     string   `json:"client_id"`
	ClientSecret string   `json:"client_secret"`
	RedirectURIs []string `json:"redirect_uris"`
	IsActive     bool     `json:"is_active"`
}

// RegisterNamespaceApp creates or returns an existing OAuth app for a namespace.
// Uses X-Namespace-Secret (from IAM_SECRET env) for authentication, not OAuth token.
func (c *IAMClient) RegisterNamespaceApp(namespaceID, appType, redirectURIs string) (*NamespaceAppResponse, error) {
	nsSecret := os.Getenv("IAM_SECRET")
	if nsSecret == "" {
		return nil, fmt.Errorf("RegisterNamespaceApp: IAM_SECRET not set")
	}

	path := fmt.Sprintf("/api/v1/namespaces/%s/apps", namespaceID)
	body, err := json.Marshal(map[string]interface{}{
		"type":          appType,
		"redirect_uris": []string{redirectURIs},
	})
	if err != nil {
		return nil, fmt.Errorf("RegisterNamespaceApp: failed to marshal body: %w", err)
	}

	req, err := http.NewRequest("POST", fmt.Sprintf("%s%s", c.baseURL, path), bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("RegisterNamespaceApp: failed to create request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Namespace-Secret", nsSecret)

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("RegisterNamespaceApp request failed: %w", err)
	}
	defer resp.Body.Close()

	respBody, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, fmt.Errorf("RegisterNamespaceApp: failed to read response: %w", err)
	}

	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusCreated {
		return nil, fmt.Errorf("RegisterNamespaceApp returned status %d: %s", resp.StatusCode, string(respBody))
	}

	var appResp NamespaceAppResponse
	if err := json.Unmarshal(respBody, &appResp); err != nil {
		return nil, fmt.Errorf("RegisterNamespaceApp: failed to parse response: %w", err)
	}
	if appResp.AppID == "" {
		return nil, fmt.Errorf("RegisterNamespaceApp: IAM response missing app_id")
	}
	return &appResp, nil
}

// CreateAdminUser creates an admin user for a namespace (cold start).
// Uses X-Namespace-Secret (from IAM_SECRET env) for authentication, not OAuth token.
// IAM generates a random password and sends it via email.
// Idempotent: if the email already exists, returns the existing user ID.
func (c *IAMClient) CreateAdminUser(namespaceID, email, name string) (string, error) {
	nsSecret := os.Getenv("IAM_SECRET")
	if nsSecret == "" {
		return "", fmt.Errorf("CreateAdminUser: IAM_SECRET not set")
	}

	path := fmt.Sprintf("/api/v1/namespaces/%s/admin", namespaceID)
	body, err := json.Marshal(map[string]string{
		"email": email,
		"name":  name,
	})
	if err != nil {
		return "", fmt.Errorf("CreateAdminUser: failed to marshal body: %w", err)
	}

	req, err := http.NewRequest("POST", fmt.Sprintf("%s%s", c.baseURL, path), bytes.NewReader(body))
	if err != nil {
		return "", fmt.Errorf("CreateAdminUser: failed to create request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Namespace-Secret", nsSecret)

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return "", fmt.Errorf("CreateAdminUser request failed: %w", err)
	}
	defer resp.Body.Close()

	respBody, err := io.ReadAll(resp.Body)
	if err != nil {
		return "", fmt.Errorf("CreateAdminUser: failed to read response: %w", err)
	}

	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusCreated {
		return "", fmt.Errorf("CreateAdminUser returned status %d: %s", resp.StatusCode, string(respBody))
	}

	// Extract user ID from nested response: {"user": {"id": "..."}, ...}
	var result struct {
		User struct {
			ID string `json:"id"`
		} `json:"user"`
	}
	if err := json.Unmarshal(respBody, &result); err != nil {
		return "", fmt.Errorf("CreateAdminUser: failed to parse response: %w", err)
	}
	if result.User.ID == "" {
		return "", fmt.Errorf("CreateAdminUser: IAM response missing user id")
	}
	return result.User.ID, nil
}

// ExchangeCode exchanges an OAuth authorization code for a token using explicit app credentials.
// Used by the callback handler instead of namespace credentials.
func ExchangeCode(clientID, clientSecret, code, redirectURI string) (*TokenResponse, error) {
	iamURL := GetIAMInternalURL()
	payload := map[string]string{
		"grant_type":    "authorization_code",
		"code":          code,
		"client_id":     clientID,
		"client_secret": clientSecret,
	}
	if redirectURI != "" {
		payload["redirect_uri"] = redirectURI
	}

	body, err := json.Marshal(payload)
	if err != nil {
		return nil, fmt.Errorf("ExchangeCode: marshal failed: %w", err)
	}

	resp, err := http.Post(
		fmt.Sprintf("%s/api/v1/auth/token", iamURL),
		"application/json",
		bytes.NewReader(body),
	)
	if err != nil {
		return nil, fmt.Errorf("ExchangeCode: request failed: %w", err)
	}
	defer resp.Body.Close()

	respBody, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, fmt.Errorf("ExchangeCode: read failed: %w", err)
	}

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("ExchangeCode returned status %d: %s", resp.StatusCode, string(respBody))
	}

	var tokenResp TokenResponse
	if err := json.Unmarshal(respBody, &tokenResp); err != nil {
		return nil, fmt.Errorf("ExchangeCode: parse failed: %w", err)
	}
	if tokenResp.AccessToken == "" {
		return nil, fmt.Errorf("ExchangeCode: IAM response missing access_token")
	}
	return &tokenResp, nil
}

type AppRegistration struct {
	AppType       string   `json:"type"`
	RedirectURIs  []string `json:"redirect_uris"`
	IsDefault     bool     `json:"is_default,omitempty"`
	AllowRegister bool     `json:"allow_register,omitempty"`
	// RegistrationRedirectURL points the IAM login page's "register" link to
	// tuneloop's own registration page (H5 /register) (#1597/#482).
	RegistrationRedirectURL string `json:"registration_redirect_url,omitempty"`
}

type ActivateNamespaceResponse struct {
	NamespaceID string                 `json:"namespace_id"`
	Status      string                 `json:"status"`
	OrgID       string                 `json:"org_id"`
	Apps        []NamespaceAppResponse `json:"apps"`
}

// ActivateNamespace activates a namespace and creates OAuth apps + same-name org.
// Uses X-Namespace-Secret auth. Requires beaconiam #169 + #177.
func (c *IAMClient) ActivateNamespace(namespaceID string, apps []AppRegistration, allowRegister bool, callbackURL string, wxAppid, wxSecret string) (*ActivateNamespaceResponse, error) {
	nsSecret := os.Getenv("IAM_SECRET")
	if nsSecret == "" {
		return nil, fmt.Errorf("ActivateNamespace: IAM_SECRET not set")
	}

	reqBody := map[string]interface{}{"apps": apps}
	if allowRegister {
		reqBody["allow_register"] = true
	}
	if callbackURL != "" {
		reqBody["callback_url"] = callbackURL
	}
	if wxAppid != "" {
		reqBody["wx_appid"] = wxAppid
	}
	if wxSecret != "" {
		reqBody["wx_secret"] = wxSecret
	}
	body, err := json.Marshal(reqBody)
	if err != nil {
		return nil, fmt.Errorf("ActivateNamespace: marshal failed: %w", err)
	}

	req, err := http.NewRequest("POST", fmt.Sprintf("%s/api/v1/namespaces/%s/activate", c.baseURL, namespaceID), bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("ActivateNamespace: create request failed: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Namespace-Secret", nsSecret)

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("ActivateNamespace: request failed: %w", err)
	}
	defer resp.Body.Close()

	respBody, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, fmt.Errorf("ActivateNamespace: read failed: %w", err)
	}
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusCreated {
		return nil, fmt.Errorf("ActivateNamespace returned status %d: %s", resp.StatusCode, string(respBody))
	}

	var actResp ActivateNamespaceResponse
	if err := json.Unmarshal(respBody, &actResp); err != nil {
		return nil, fmt.Errorf("ActivateNamespace: parse failed: %w", err)
	}
	if actResp.NamespaceID == "" {
		return nil, fmt.Errorf("ActivateNamespace: IAM response missing namespace_id")
	}
	return &actResp, nil
}

// BindUserToOrg binds a user to an organization using client credentials (not namespace secret).
func (c *IAMClient) BindUserToOrg(orgID, userID string) error {
	respBody, statusCode, err := c.doRequest("PUT",
		fmt.Sprintf("/api/v1/organizations/%s/users/%s/bind", orgID, userID),
		map[string]string{"action": "bind", "role": "OWNER"})
	if err != nil {
		return err
	}
	if statusCode != http.StatusOK && statusCode != http.StatusCreated {
		return fmt.Errorf("BindUserToOrg returned status %d: %s", statusCode, string(respBody))
	}
	return nil
}
