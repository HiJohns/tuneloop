package handlers

// #3178: PUT /api/admin/users/:id/permissions must address IAM with the member's
// IAM subject (users.iam_sub) and the member's own (login) organization.
//
// The handler used to pass the path parameter straight through as the IAM
// subject. Self-registered / historical / pending accounts have
// users.id != users.iam_sub, so beaconiam answered `404 user or organization not
// found` and the merchant administrator could never grant data permissions.
// Fixing only the subject is not enough: the only role able to call this endpoint
// is merchant_admin, whose JWT org is the merchant root, while a member logs in
// under its site org. Writing the bitmap on the caller's org either 404s or lands
// on a `role=member` shadow relation, which the login-time calculator ignores
// (silently ineffective).
//
// Assertions are made against a fake IAM that records the *subject and the
// organization carried in the request path*
// (/api/v1/organizations/{org}/users/{subject}/customer-permissions). Existing
// permission-management tests only cover binding-message errors (#2604) and
// SetUserRole (#2461/#2816) — none of them reaches the IAM call of
// SetUserPermissions, which is exactly why this defect could pass them.

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// permCodes3178 are the two permission codes granted in every case: bit 1
// (instrument:read) and bit 7 (order:read).
func permCodes3178() []string { return []string{"instrument:read", "order:read"} }

// permAdminBits3178 is the administrator's own bitmap — it must contain every
// granted bit, otherwise the handler rejects the grant with 40300 before IAM.
func permAdminBits3178() int64 {
	registry := services.NewPermissionRegistry()
	var bits int64
	for _, code := range permCodes3178() {
		bits |= 1 << registry.GetCusPermBit(code)
	}
	return bits
}

// permCall3178 is one recorded IAM customer-permission write.
type permCall3178 struct {
	Method  string
	OrgID   string
	Subject string
}

// permIAM3178 records customer-permission writes and can inject a failure.
type permIAM3178 struct {
	mu            sync.Mutex
	calls         []permCall3178
	cusPermStatus int // 0 == 200
}

// parseCustomerPermPath3178 splits
// /api/v1/organizations/{org}/users/{subject}/customer-permissions.
func parseCustomerPermPath3178(path string) (orgID, subject string, ok bool) {
	parts := strings.Split(strings.Trim(path, "/"), "/")
	if len(parts) != 7 {
		return "", "", false
	}
	if parts[0] != "api" || parts[1] != "v1" || parts[2] != "organizations" || parts[4] != "users" {
		return "", "", false
	}
	if parts[6] != "customer-permissions" {
		return "", "", false
	}
	return parts[3], parts[5], true
}

func newPermIAM3178(t *testing.T) *permIAM3178 {
	t.Helper()
	m := &permIAM3178{}

	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "svc-token-3178", "expires_in": 3600})
	})
	mux.HandleFunc("/api/v1/perm-version/increment", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		orgID, subject, ok := parseCustomerPermPath3178(r.URL.Path)
		if !ok {
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}

		m.mu.Lock()
		m.calls = append(m.calls, permCall3178{Method: r.Method, OrgID: orgID, Subject: subject})
		status := m.cusPermStatus
		m.mu.Unlock()

		if status == 0 {
			status = http.StatusOK
		}
		if status != http.StatusOK {
			w.WriteHeader(status)
			writeJSON(w, map[string]string{"error": "user-org relation not found"})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000, "data": map[string]interface{}{}})
	})

	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	return m
}

func (m *permIAM3178) setCusPermStatus(code int) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.cusPermStatus = code
}

func (m *permIAM3178) snapshot() []permCall3178 {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]permCall3178, len(m.calls))
	copy(out, m.calls)
	return out
}

// countSubject counts customer-permission writes addressed to a subject.
func (m *permIAM3178) countSubject(subject string) int {
	n := 0
	for _, c := range m.snapshot() {
		if c.Subject == subject {
			n++
		}
	}
	return n
}

// countOrg counts customer-permission writes addressed to an organization.
func (m *permIAM3178) countOrg(orgID string) int {
	n := 0
	for _, c := range m.snapshot() {
		if c.OrgID == orgID {
			n++
		}
	}
	return n
}

func (m *permIAM3178) total() int { return len(m.snapshot()) }

// permFixture3178 seeds one tenant + site (site.OrgID is the member's login org).
type permFixture3178 struct {
	db       *gorm.DB
	tenantID string
	siteID   string
	siteOrg  string
}

func setupPerm3178(t *testing.T) *permFixture3178 {
	t.Helper()
	gin.SetMode(gin.TestMode)

	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)
	testutil.SetDB(t, db)

	// site_members.cus_perm_codes comes from migration 041; it is not part of the
	// SiteMember model, so the AutoMigrate-derived test schema does not create it.
	// Add it locally (idempotent) so the handler's local cache write is exercised.
	require.NoError(t, db.Exec(
		`ALTER TABLE site_members ADD COLUMN IF NOT EXISTS cus_perm_codes TEXT[] DEFAULT '{}'`).Error)

	f := &permFixture3178{
		db:       db,
		tenantID: uuid.NewString(),
		siteID:   uuid.NewString(),
		siteOrg:  uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, f.tenantID)
	require.NoError(t, db.Create(&models.Site{
		ID: f.siteID, TenantID: f.tenantID, OrgID: f.siteOrg,
		Name: "S3178", Type: "direct", Status: "active",
	}).Error)
	return f
}

func (f *permFixture3178) seedUser(t *testing.T, id, iamSub, orgID string) {
	t.Helper()
	require.NoError(t, f.db.Create(&models.User{
		ID:       id,
		IAMSub:   iamSub,
		TenantID: f.tenantID,
		OrgID:    orgID,
		Username: "u3178-" + uuid.NewString()[:8],
		Name:     "Member 3178",
		Email:    "u3178-" + uuid.NewString()[:8] + "@example.com",
		Role:     "site_member",
		Status:   "active",
	}).Error)
}

func (f *permFixture3178) seedMember(t *testing.T, memberUserID string) {
	t.Helper()
	require.NoError(t, f.db.Create(&models.SiteMember{
		ID:       uuid.NewString(),
		TenantID: f.tenantID,
		SiteID:   f.siteID,
		UserID:   memberUserID,
		Role:     "site_member",
		Roles:    []string{"site_member"},
		Status:   "active",
	}).Error)
}

// seedOtherTenantMember3178 seeds a second merchant tenant with its own site,
// organization and active member. The R1 negative case addresses this member
// from the first tenant's administrator: the org must never be derived from it
// (cross-tenant customer-permission write, audit Bug 1).
func (f *permFixture3178) seedOtherTenantMember3178(t *testing.T) (orgID, localID, iamSub string) {
	t.Helper()
	otherTenantID := uuid.NewString()
	otherSiteID := uuid.NewString()
	orgID = uuid.NewString()
	localID = uuid.NewString()
	iamSub = testfixtures.UniqueIAMSub("p3178x")

	testfixtures.SeedTenantFK(t, f.db, otherTenantID)
	require.NoError(t, f.db.Create(&models.Site{
		ID: otherSiteID, TenantID: otherTenantID, OrgID: orgID,
		Name: "S3178other", Type: "direct", Status: "active",
	}).Error)
	require.NoError(t, f.db.Create(&models.User{
		ID:       localID,
		IAMSub:   iamSub,
		TenantID: otherTenantID,
		OrgID:    orgID,
		Username: "o3178-" + uuid.NewString()[:8],
		Name:     "Other Tenant 3178",
		Email:    "o3178-" + uuid.NewString()[:8] + "@example.com",
		Role:     "site_member",
		Status:   "active",
	}).Error)
	require.NoError(t, f.db.Create(&models.SiteMember{
		ID:       uuid.NewString(),
		TenantID: otherTenantID,
		SiteID:   otherSiteID,
		UserID:   localID,
		Role:     "site_member",
		Roles:    []string{"site_member"},
		Status:   "active",
	}).Error)
	return orgID, localID, iamSub
}

// seedSoftDeletedUser3178 seeds a principal row that satisfies the
// site_members.user_id foreign key while staying invisible to lookups that filter
// `deleted_at IS NULL`. Its iam_sub is left empty so the shared resolver
// (resolveIAMSub matches by users.id without a deleted_at filter) falls back to the
// given value instead of adopting a placeholder subject.
func (f *permFixture3178) seedSoftDeletedUser3178(t *testing.T, id string) {
	t.Helper()
	now := time.Now()
	require.NoError(t, f.db.Create(&models.User{
		ID:        id,
		IAMSub:    "",
		TenantID:  f.tenantID,
		OrgID:     f.siteOrg,
		Username:  "del3178-" + uuid.NewString()[:8],
		Name:      "Deleted 3178",
		Email:     "del3178-" + uuid.NewString()[:8] + "@example.com",
		Role:      "site_member",
		Status:    "deleted",
		DeletedAt: &now,
	}).Error)
}

// localCodes returns the locally cached permission codes for the membership row.
func (f *permFixture3178) localCodes(t *testing.T, memberUserID string) []string {
	t.Helper()
	var raw sql.NullString
	require.NoError(t, f.db.Raw(
		`SELECT cus_perm_codes::text FROM site_members WHERE user_id = ? AND site_id = ?`,
		memberUserID, f.siteID).Scan(&raw).Error)
	if !raw.Valid || raw.String == "" {
		return nil
	}
	return parsePQArray(raw.String)
}

// newPermRouter3178 wires the production handler behind the post-auth middleware
// context: tenant, caller org (merchant root) and caller cus_perm bitmap.
func newPermRouter3178(t *testing.T, db *gorm.DB, tenantID, callerOrg string, callerCusPerm int64) *gin.Engine {
	t.Helper()
	h := NewPermissionManageHandler(db, services.NewIAMClient(), services.NewPermissionRegistry())
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, callerOrg)
		ctx = context.WithValue(ctx, middleware.ContextKeyCusPerm, callerCusPerm)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.NewString())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.PUT("/api/admin/users/:id/permissions", h.SetUserPermissions)
	return r
}

func putPerm3178(t *testing.T, r *gin.Engine, pathID string) *httptest.ResponseRecorder {
	t.Helper()
	body, err := json.Marshal(map[string]interface{}{"cus_perm_codes": permCodes3178()})
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/api/admin/users/"+pathID+"/permissions", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

type permResp3178 struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func decodePerm3178(t *testing.T, w *httptest.ResponseRecorder) permResp3178 {
	t.Helper()
	var resp permResp3178
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return resp
}

// R1: local id != iam_sub — the bitmap write must address iam_sub in the
// member's own organization, and the local cache must still be updated by local id.
func TestSetUserPermissions3178IAMSubjectAndOrg(t *testing.T) {
	f := setupPerm3178(t)
	iam := newPermIAM3178(t)

	localID := uuid.NewString()
	iamSub := testfixtures.UniqueIAMSub("p3178")
	require.NotEqual(t, localID, iamSub, "fixture: local id must differ from iam_sub")
	f.seedUser(t, localID, iamSub, f.siteOrg)
	f.seedMember(t, localID)

	// The caller is a merchant administrator: org = merchant root, != member site org.
	callerOrg := uuid.NewString()
	require.NotEqual(t, callerOrg, f.siteOrg)
	r := newPermRouter3178(t, f.db, f.tenantID, callerOrg, permAdminBits3178())

	w := putPerm3178(t, r, localID)
	resp := decodePerm3178(t, w)

	codes := f.localCodes(t, localID)
	localUpdated := 0
	if len(codes) == len(permCodes3178()) {
		localUpdated = 1
		for _, want := range permCodes3178() {
			found := false
			for _, got := range codes {
				if got == want {
					found = true
					break
				}
			}
			if !found {
				localUpdated = 0
			}
		}
	}

	ok := 1
	if !assert.Equal(t, http.StatusOK, w.Code, w.Body.String()) {
		ok = 0
	}
	if !assert.Equal(t, 20000, resp.Code) {
		ok = 0
	}
	if !assert.Equal(t, 1, iam.countSubject(iamSub), "IAM subject must be users.iam_sub") {
		ok = 0
	}
	if !assert.Equal(t, 0, iam.countSubject(localID), "IAM subject must never be the local users.id") {
		ok = 0
	}
	if !assert.Equal(t, 1, iam.countOrg(f.siteOrg), "IAM org must be the member's organization") {
		ok = 0
	}
	if !assert.Equal(t, 0, iam.countOrg(callerOrg), "IAM org must never be the caller's org") {
		ok = 0
	}
	if !assert.Equal(t, 1, localUpdated, "local site_members.cus_perm_codes must be updated") {
		ok = 0
	}

	// 审计 Bug 1 负例（同一用例内，不改合同 token、不新增矩阵行）：路径参数指向
	// **他租户**的 users 行时，不得用他租户成员的组织覆盖 IAM 写目标。组织必须仍是
	// 调用者 org（修前行为），由 IAM 对「本租户 org + 未知主体」报 404 → 500/50000。
	// 修前红：org 命中他租户组织（跨租户客户权限写）。
	// 合同 token 取自本负例之前的计数（负例会向调用者 org 追加一次请求）。
	subIAMSubHits := iam.countSubject(iamSub)
	subLocalHits := iam.countSubject(localID)
	orgUserHits := iam.countOrg(f.siteOrg)
	orgAdminHits := iam.countOrg(callerOrg)

	otherOrg, otherLocalID, _ := f.seedOtherTenantMember3178(t)
	iam.setCusPermStatus(http.StatusNotFound)
	crossW := putPerm3178(t, r, otherLocalID)
	crossResp := decodePerm3178(t, crossW)

	crossTenantOK := 1
	if !assert.Equal(t, http.StatusInternalServerError, crossW.Code, crossW.Body.String()) {
		crossTenantOK = 0
	}
	if !assert.Equal(t, 50000, crossResp.Code) {
		crossTenantOK = 0
	}
	if !assert.Equal(t, 1, iam.countOrg(callerOrg), "cross-tenant path id must keep the caller org") {
		crossTenantOK = 0
	}
	if !assert.Equal(t, 0, iam.countOrg(otherOrg), "org must never be derived from another tenant's member") {
		crossTenantOK = 0
	}
	if crossTenantOK == 0 {
		ok = 0
	}

	fmt.Printf("R1_STATUS=%d\n", w.Code)
	fmt.Printf("R1_CODE=%d\n", resp.Code)
	fmt.Printf("R1_SUBJECT_IS_IAMSUB=%d\n", subIAMSubHits)
	fmt.Printf("R1_SUBJECT_IS_LOCAL=%d\n", subLocalHits)
	fmt.Printf("R1_ORG_IS_USER=%d\n", orgUserHits)
	fmt.Printf("R1_ORG_IS_ADMIN=%d\n", orgAdminHits)
	fmt.Printf("R1_LOCAL_UPDATED=%d\n", localUpdated)
	fmt.Printf("R1_CROSS_TENANT_OK=%d\n", crossTenantOK)
	fmt.Printf("R1_OK=%d\n", ok)
}

// R2: IAM rejects the write — the error must be surfaced as 500/50000 with the
// IAM text, and the local cache must stay untouched (IAM-first, no dirty cache).
func TestSetUserPermissions3178IAMFailureKeepsLocal(t *testing.T) {
	f := setupPerm3178(t)
	iam := newPermIAM3178(t)
	iam.setCusPermStatus(http.StatusNotFound)

	localID := uuid.NewString()
	iamSub := testfixtures.UniqueIAMSub("p3178f")
	require.NotEqual(t, localID, iamSub)
	f.seedUser(t, localID, iamSub, f.siteOrg)
	f.seedMember(t, localID)

	r := newPermRouter3178(t, f.db, f.tenantID, uuid.NewString(), permAdminBits3178())
	w := putPerm3178(t, r, localID)
	resp := decodePerm3178(t, w)

	localUnchanged := 0
	if len(f.localCodes(t, localID)) == 0 {
		localUnchanged = 1
	}

	ok := 1
	if !assert.Equal(t, http.StatusInternalServerError, w.Code, w.Body.String()) {
		ok = 0
	}
	if !assert.Equal(t, 50000, resp.Code) {
		ok = 0
	}
	if !assert.Contains(t, resp.Message, "user-org relation not found", "IAM error text must be surfaced") {
		ok = 0
	}
	if !assert.Equal(t, 1, iam.countSubject(iamSub)) {
		ok = 0
	}
	if !assert.Equal(t, 1, localUnchanged, "local cus_perm_codes must not be written on IAM failure") {
		ok = 0
	}

	fmt.Printf("R2_STATUS=%d\n", w.Code)
	fmt.Printf("R2_CODE=%d\n", resp.Code)
	fmt.Printf("R2_SUBJECT_IS_IAMSUB=%d\n", iam.countSubject(iamSub))
	fmt.Printf("R2_LOCAL_UNCHANGED=%d\n", localUnchanged)
	fmt.Printf("R2_OK=%d\n", ok)
}

// R3: regression — accounts where users.id == users.iam_sub and whose org is
// resolvable keep working exactly as before.
func TestSetUserPermissions3178EqualIDOrgRegression(t *testing.T) {
	f := setupPerm3178(t)
	iam := newPermIAM3178(t)

	sameID := uuid.NewString()
	f.seedUser(t, sameID, sameID, f.siteOrg)
	f.seedMember(t, sameID)

	callerOrg := f.siteOrg // equal-id accounts keep their (resolvable) org either way
	r := newPermRouter3178(t, f.db, f.tenantID, callerOrg, permAdminBits3178())

	w := putPerm3178(t, r, sameID)
	resp := decodePerm3178(t, w)

	ok := 1
	if !assert.Equal(t, http.StatusOK, w.Code, w.Body.String()) {
		ok = 0
	}
	if !assert.Equal(t, 20000, resp.Code) {
		ok = 0
	}
	if !assert.Equal(t, 1, iam.countSubject(sameID), "equal-id account keeps its subject") {
		ok = 0
	}
	if !assert.Equal(t, 1, iam.countOrg(callerOrg), "equal-id account keeps its org") {
		ok = 0
	}

	fmt.Printf("R3_STATUS=%d\n", w.Code)
	fmt.Printf("R3_CODE=%d\n", resp.Code)
	fmt.Printf("R3_SUBJECT_IS_EXPECTED=%d\n", iam.countSubject(sameID))
	fmt.Printf("R3_ORG_IS_EXPECTED=%d\n", iam.countOrg(callerOrg))
	fmt.Printf("R3_OK=%d\n", ok)
}

// R4: legacy shape — the path parameter already is an iam_sub and no users row
// has that id; the subject must be used verbatim and the org derived from the
// row matched by iam_sub.
func TestSetUserPermissions3178LegacyIAMSubPath(t *testing.T) {
	f := setupPerm3178(t)
	iam := newPermIAM3178(t)

	otherLocalID := uuid.NewString()
	// Real iam_sub values are beaconiam user UUIDs; site_members.user_id is a uuid
	// column, so the legacy shape must use a UUID too.
	iamSub := uuid.NewString()
	require.NotEqual(t, otherLocalID, iamSub)
	f.seedUser(t, otherLocalID, iamSub, f.siteOrg)
	// Historical data shape: site_members.user_id carries the iam_sub, not users.id.
	// The foreign key requires *a* principal row with that uuid, so seed one that is
	// soft-deleted — no live users row has ID == iamSub, and only the iam_sub reverse
	// lookup (D5) can locate the target.
	f.seedSoftDeletedUser3178(t, iamSub)
	f.seedMember(t, iamSub)

	callerOrg := uuid.NewString()
	require.NotEqual(t, callerOrg, f.siteOrg)
	r := newPermRouter3178(t, f.db, f.tenantID, callerOrg, permAdminBits3178())

	w := putPerm3178(t, r, iamSub)
	resp := decodePerm3178(t, w)

	// Capture the contract values before the second (audit Risk 1) scenario, which
	// also writes to the same site org; the R4 tokens must stay 1/1/200.
	status := w.Code
	subjectHits := iam.countSubject(iamSub)
	orgHits := iam.countOrg(f.siteOrg)

	ok := 1
	if !assert.Equal(t, http.StatusOK, w.Code, w.Body.String()) {
		ok = 0
	}
	if !assert.Equal(t, 20000, resp.Code) {
		ok = 0
	}
	if !assert.Equal(t, 1, subjectHits, "legacy iam_sub path is the IAM subject as-is") {
		ok = 0
	}
	if !assert.Equal(t, 0, iam.countSubject(otherLocalID), "must not rewrite the subject to a local id") {
		ok = 0
	}
	if !assert.Equal(t, 1, orgHits, "org must be derived from the row matched by iam_sub") {
		ok = 0
	}
	if !assert.Equal(t, 0, iam.countOrg(callerOrg)) {
		ok = 0
	}

	// 审计 Risk 1（同一用例内）：历史形态 + users.org_id 缺失（nil UUID）时，
	// effectiveOrgID 的 membership 回退按 users.id 查不到 iam_sub 键的成员行；
	// 必须用路径参数（= iam_sub）补一次派生，否则会假阴性报 40002 账号归属缺失。
	// 重新初始化夹具（truncate）以免与上一个占位行的空 iam_sub 触发唯一约束。
	f2 := setupPerm3178(t)
	nilOrgLocalID := uuid.NewString()
	nilOrgSub := uuid.NewString()
	f2.seedUser(t, nilOrgLocalID, nilOrgSub, nilUUIDLiteral)
	f2.seedSoftDeletedUser3178(t, nilOrgSub)
	f2.seedMember(t, nilOrgSub)

	callerOrg2 := uuid.NewString()
	require.NotEqual(t, callerOrg2, f2.siteOrg)
	r2 := newPermRouter3178(t, f2.db, f2.tenantID, callerOrg2, permAdminBits3178())
	w2 := putPerm3178(t, r2, nilOrgSub)
	resp2 := decodePerm3178(t, w2)

	legacyNilOrgOK := 1
	if !assert.Equal(t, http.StatusOK, w2.Code, w2.Body.String()) {
		legacyNilOrgOK = 0
	}
	if !assert.Equal(t, 20000, resp2.Code) {
		legacyNilOrgOK = 0
	}
	if !assert.Equal(t, 1, iam.countSubject(nilOrgSub), "legacy iam_sub subject must be used as-is") {
		legacyNilOrgOK = 0
	}
	if !assert.Equal(t, 1, iam.countOrg(f2.siteOrg), "org must be derived from the iam_sub membership row") {
		legacyNilOrgOK = 0
	}
	if !assert.Equal(t, 0, iam.countOrg(callerOrg2), "org must not fall back to the caller's org") {
		legacyNilOrgOK = 0
	}
	if legacyNilOrgOK == 0 {
		ok = 0
	}

	fmt.Printf("R4_STATUS=%d\n", status)
	fmt.Printf("R4_SUBJECT_IS_INPUT=%d\n", subjectHits)
	fmt.Printf("R4_ORG_IS_USER=%d\n", orgHits)
	fmt.Printf("R4_LEGACY_NIL_ORG_OK=%d\n", legacyNilOrgOK)
	fmt.Printf("R4_OK=%d\n", ok)
}
