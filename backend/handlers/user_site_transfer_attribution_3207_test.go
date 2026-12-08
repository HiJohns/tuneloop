package handlers

// #3207：`membershipAttributionOrg` 在多成员关系/跨租户场景下的组织取值。
//
// R9  多网点成员：同一用户在同一商户的两个网点都有 active 成员，且「网点创建更早」
//     与「成员行创建更早」指向不同网点 → 调动以**主行组织**为 unbind 目标
//     （两处排序口径统一，D2）。
// R10 跨商户成员：`merchant_members` 归属只取本租户组织（tenant 作用域，D1），
//     他商户行不派生、不参与 unbind。
// R11 归属判定单元语义：主行同序 / 跨租户站点成员忽略 / 商户作用域 /
//     跨商户行忽略 / 影子行忽略 / 空作用域 fail-closed / `effectiveOrgID` 回退。
//
// 夹具显式写 `CreatedAt`（不依赖插入顺序），因为两套排序都按时间比较。

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

type attributionFixture3207 struct {
	tenantID string
	userID   string
	siteA    string
	siteB    string
	siteC    string
	orgA     string
	orgB     string
	orgC     string
	orgStale string
}

// #3207 夹具时间戳：网点创建顺序 A < B < C，成员行创建顺序另由用例决定。
var (
	ts3207SiteA    = time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	ts3207SiteB    = time.Date(2026, 1, 2, 0, 0, 0, 0, time.UTC)
	ts3207SiteC    = time.Date(2026, 1, 3, 0, 0, 0, 0, time.UTC)
	ts3207RowEarly = time.Date(2026, 2, 1, 0, 0, 0, 0, time.UTC)
	ts3207RowLate  = time.Date(2026, 2, 2, 0, 0, 0, 0, time.UTC)
)

// seedAttribution3207：tenant T + 网点 A/B/C（各自独立 org，创建时间递增）+
// 一个 users.org_id 指向 orgStale 的账号；成员行由各用例自行 seed。
func seedAttribution3207(t *testing.T) attributionFixture3207 {
	t.Helper()
	_, _, tenantID, _ := setupUserStaffTest(t)
	db := database.GetDB()
	require.NoError(t, db.Create(&models.Tenant{ID: tenantID, Name: "T3207"}).Error)
	testfixtures.SeedTenantFK(t, db, tenantID)

	fx := attributionFixture3207{
		tenantID: tenantID,
		orgA:     uuid.New().String(),
		orgB:     uuid.New().String(),
		orgC:     uuid.New().String(),
		orgStale: uuid.New().String(),
		siteA:    uuid.New().String(),
		siteB:    uuid.New().String(),
		siteC:    uuid.New().String(),
	}
	require.NoError(t, db.Create(&models.Site{
		ID: fx.siteA, TenantID: tenantID, OrgID: fx.orgA, Name: "网点A", Status: "active", CreatedAt: ts3207SiteA,
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: fx.siteB, TenantID: tenantID, OrgID: fx.orgB, Name: "网点B", Status: "active", CreatedAt: ts3207SiteB,
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: fx.siteC, TenantID: tenantID, OrgID: fx.orgC, Name: "网点C", Status: "active", CreatedAt: ts3207SiteC,
	}).Error)

	fx.userID = createTestUser(t, db, tenantID)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", fx.userID).
		Updates(map[string]interface{}{"org_id": fx.orgStale, "role": "site_member"}).Error)
	return fx
}

// addSiteMembership3207 写入一条 active 网点成员行（可指定所属租户与创建时间）。
func addSiteMembership3207(t *testing.T, tenantID, userID, siteID, role string, createdAt time.Time) {
	t.Helper()
	require.NoError(t, database.GetDB().Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID, UserID: userID,
		Role: role, Roles: []string{role}, Status: "active", CreatedAt: createdAt,
	}).Error)
}

// addMerchantMembership3207 写入一条 active 商户成员行（tenant 即该商户组织）。
func addMerchantMembership3207(t *testing.T, tenantID, userID, role string, createdAt time.Time) {
	t.Helper()
	require.NoError(t, database.GetDB().Create(&models.MerchantMember{
		ID: uuid.New().String(), TenantID: tenantID, MerchantID: uuid.New().String(),
		UserID: userID, Role: role, Status: "active", CreatedAt: createdAt,
	}).Error)
}

// addForeignSite3207 在他商户 T2 下建一个网点（org 独立），返回 (siteID, tenantID)。
func addForeignSite3207(t *testing.T) (string, string) {
	t.Helper()
	db := database.GetDB()
	tenant2 := uuid.New().String()
	orgD := uuid.New().String()
	siteD := uuid.New().String()
	require.NoError(t, db.Create(&models.Tenant{ID: tenant2, Name: "T3207-other"}).Error)
	testfixtures.SeedTenantFK(t, db, tenant2)
	require.NoError(t, db.Create(&models.Site{
		ID: siteD, TenantID: tenant2, OrgID: orgD, Name: "他商户网点", Status: "active", CreatedAt: ts3207SiteA,
	}).Error)
	return siteD, tenant2
}

func decodeTransfer3207(t *testing.T, w *httptest.ResponseRecorder) transferResponse3180 {
	t.Helper()
	var resp transferResponse3180
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return resp
}

func containsOrg3207(orgs []string, want string) bool {
	for _, org := range orgs {
		if org == want {
			return true
		}
	}
	return false
}

// R9：多网点成员 + 两套排序分叉 → unbind 主行组织（网点创建更早的 A），不是成员行更早的 B。
func TestSiteTransferAttribution3207R9(t *testing.T) {
	f := installFakeIAM2466(t)
	fx := seedAttribution3207(t)
	db := database.GetDB()

	// 成员行：B 更早（2026-02-01）、A 更晚（2026-02-02）；网点创建顺序 A < B。
	addSiteMembership3207(t, fx.tenantID, fx.userID, fx.siteB, "site_member", ts3207RowEarly)
	addSiteMembership3207(t, fx.tenantID, fx.userID, fx.siteA, "site_member", ts3207RowLate)

	handler := &UserStaffHandler{}
	w := putSiteTransfer(t, handler, fx.tenantID, fx.userID, fx.siteC)
	resp := decodeTransfer3207(t, w)

	unbindOrgs := f.orgsFromIAMCalls("unbind")
	bindOrgs := f.orgsFromIAMCalls("bind")

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", fx.userID).Error)

	var rows []models.SiteMember
	require.NoError(t, db.Where("user_id = ?", fx.userID).Order("site_id ASC").Find(&rows).Error)
	primaryMoved := 0  // 原 A 行迁到 C
	secondaryKept := 0 // B 行原样保留
	rowCount := len(rows)
	for _, row := range rows {
		if row.SiteID == fx.siteC && row.TenantID == fx.tenantID {
			primaryMoved = 1
		}
		if row.SiteID == fx.siteB {
			secondaryKept = 1
		}
	}

	unbindPrimary := 0
	if containsOrg3207(unbindOrgs, fx.orgA) {
		unbindPrimary = 1
	}
	unbindOther := 0
	if containsOrg3207(unbindOrgs, fx.orgB) {
		unbindOther = 1
	}
	bindTarget := 0
	if containsOrg3207(bindOrgs, fx.orgC) {
		bindTarget = 1
	}
	usersOrg := 0
	if u.OrgID == fx.orgC {
		usersOrg = 1
	}

	ok := 0
	if w.Code == http.StatusOK && resp.Code == 20000 && unbindPrimary == 1 && unbindOther == 0 &&
		bindTarget == 1 && primaryMoved == 1 && secondaryKept == 1 && rowCount == 2 && usersOrg == 1 {
		ok = 1
	}

	assert.Equal(t, http.StatusOK, w.Code, w.Body.String())
	assert.Equal(t, 20000, resp.Code, w.Body.String())
	assert.Equal(t, 1, unbindPrimary, "unbind must target the primary row org (site A)")
	assert.Equal(t, 0, unbindOther, "unbind must never target the non-primary membership org (site B)")
	assert.Equal(t, 1, bindTarget, "bind must target the target site org (site C)")
	assert.Equal(t, 1, primaryMoved, "primary membership row must move to site C")
	assert.Equal(t, 1, secondaryKept, "secondary membership row at site B must be kept")
	assert.Equal(t, 2, rowCount, "both membership rows must still exist")
	assert.Equal(t, 1, usersOrg, "users.org_id must be updated to org C")

	fmt.Printf("#3207 R9_HTTP=%d R9_CODE=%d R9_UNBIND_PRIMARY_ORG=%d R9_UNBIND_OTHER_ORG=%d "+
		"R9_BIND_TARGET_ORG=%d R9_PRIMARY_ROW_MOVED=%d R9_SECONDARY_ROW_KEPT=%d R9_USERS_ORG=%d R9_OK=%d\n",
		w.Code, resp.Code, unbindPrimary, unbindOther, bindTarget, primaryMoved, secondaryKept, usersOrg, ok)
}

// R10：跨商户成员 —— 商户段归属只取本租户组织，他商户行不派生、不参与 unbind。
func TestSiteTransferAttribution3207R10(t *testing.T) {
	f := installFakeIAM2466(t)
	fx := seedAttribution3207(t)
	db := database.GetDB()

	tenant2 := uuid.New().String()
	require.NoError(t, db.Create(&models.Tenant{ID: tenant2, Name: "T3207-merchant2"}).Error)
	testfixtures.SeedTenantFK(t, db, tenant2)

	// 无 site_members；商户行：他商户 T2 更早（2026-02-01）、本商户 T 较晚（2026-02-02）。
	addMerchantMembership3207(t, tenant2, fx.userID, "merchant_staff", ts3207RowEarly)
	addMerchantMembership3207(t, fx.tenantID, fx.userID, "merchant_staff", ts3207RowLate)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", fx.userID).
		Updates(map[string]interface{}{"org_id": fx.tenantID, "role": "merchant_staff"}).Error)

	handler := &UserStaffHandler{}
	w := putSiteTransfer(t, handler, fx.tenantID, fx.userID, fx.siteC)
	resp := decodeTransfer3207(t, w)

	unbindOrgs := f.orgsFromIAMCalls("unbind")
	bindOrgs := f.orgsFromIAMCalls("bind")

	unbindScope := 0
	if containsOrg3207(unbindOrgs, fx.tenantID) {
		unbindScope = 1
	}
	unbindForeign := 0
	if containsOrg3207(unbindOrgs, tenant2) {
		unbindForeign = 1
	}
	bindTarget := 0
	if containsOrg3207(bindOrgs, fx.orgC) {
		bindTarget = 1
	}

	var memberCount int64
	require.NoError(t, db.Model(&models.SiteMember{}).
		Where("user_id = ? AND site_id = ?", fx.userID, fx.siteC).Count(&memberCount).Error)

	ok := 0
	if w.Code == http.StatusOK && resp.Code == 20000 && unbindScope == 1 && unbindForeign == 0 &&
		bindTarget == 1 && memberCount == 1 {
		ok = 1
	}

	assert.Equal(t, http.StatusOK, w.Code, w.Body.String())
	assert.Equal(t, 20000, resp.Code, w.Body.String())
	assert.Equal(t, 1, unbindScope, "unbind must target the request tenant (own merchant org)")
	assert.Equal(t, 0, unbindForeign, "foreign merchant membership must never be derived nor unbound")
	assert.Equal(t, 1, bindTarget, "bind must target the target site org")
	assert.Equal(t, int64(1), memberCount, "target site membership row must be created")

	fmt.Printf("#3207 R10_HTTP=%d R10_CODE=%d R10_UNBIND_SCOPE_ORG=%d R10_UNBIND_FOREIGN_ORG=%d "+
		"R10_BIND_TARGET_ORG=%d R10_OK=%d\n",
		w.Code, resp.Code, unbindScope, unbindForeign, bindTarget, ok)
}

// R11：归属判定单元语义（六夹具 + effectiveOrgID 回退）。
func TestSiteTransferAttribution3207R11(t *testing.T) {
	db := database.GetDB()
	ctx := context.Background()

	// ① 站点 A/B 顺序分叉：网点创建 A < B，成员行 B 更早 → 归属必须是 orgA（主行同序）。
	fxOrder := seedAttribution3207(t)
	addSiteMembership3207(t, fxOrder.tenantID, fxOrder.userID, fxOrder.siteB, "site_member", ts3207RowEarly)
	addSiteMembership3207(t, fxOrder.tenantID, fxOrder.userID, fxOrder.siteA, "site_member", ts3207RowLate)
	org, found, err := membershipAttributionOrg(db, ctx, fxOrder.userID, fxOrder.tenantID)
	require.NoError(t, err)
	sitePrimaryOrder := 0
	if found && org == fxOrder.orgA {
		sitePrimaryOrder = 1
	}

	// ② 只有他租户 T2 的站点成员行 → found=false（不跨租户派生）。
	fxForeignSite := seedAttribution3207(t)
	foreignSite, foreignTenant := addForeignSite3207(t)
	addSiteMembership3207(t, foreignTenant, fxForeignSite.userID, foreignSite, "site_member", ts3207RowEarly)
	_, found, err = membershipAttributionOrg(db, ctx, fxForeignSite.userID, fxForeignSite.tenantID)
	require.NoError(t, err)
	foreignSiteIgnored := 0
	if !found {
		foreignSiteIgnored = 1
	}

	// ③ 商户行：他商户 T2（更早）+ 本商户 T（较晚）→ 归属 = 本商户 org T。
	fxMerchant := seedAttribution3207(t)
	tenant2b := uuid.New().String()
	require.NoError(t, db.Create(&models.Tenant{ID: tenant2b, Name: "T3207-merchant3"}).Error)
	testfixtures.SeedTenantFK(t, db, tenant2b)
	addMerchantMembership3207(t, tenant2b, fxMerchant.userID, "merchant_staff", ts3207RowEarly)
	addMerchantMembership3207(t, fxMerchant.tenantID, fxMerchant.userID, "merchant_staff", ts3207RowLate)
	org, found, err = membershipAttributionOrg(db, ctx, fxMerchant.userID, fxMerchant.tenantID)
	require.NoError(t, err)
	merchantScope := 0
	if found && org == fxMerchant.tenantID {
		merchantScope = 1
	}

	// ④ 只有他租户 T2 的商户行 → found=false。
	fxForeignMerchant := seedAttribution3207(t)
	tenant2c := uuid.New().String()
	require.NoError(t, db.Create(&models.Tenant{ID: tenant2c, Name: "T3207-merchant4"}).Error)
	testfixtures.SeedTenantFK(t, db, tenant2c)
	addMerchantMembership3207(t, tenant2c, fxForeignMerchant.userID, "merchant_staff", ts3207RowEarly)
	_, found, err = membershipAttributionOrg(db, ctx, fxForeignMerchant.userID, fxForeignMerchant.tenantID)
	require.NoError(t, err)
	merchantForeignIgnored := 0
	if !found {
		merchantForeignIgnored = 1
	}

	// ⑤ 仅本租户影子行（role=site_member）→ 不算归属。
	fxShadow := seedAttribution3207(t)
	addMerchantMembership3207(t, fxShadow.tenantID, fxShadow.userID, "site_member", ts3207RowEarly)
	_, found, err = membershipAttributionOrg(db, ctx, fxShadow.userID, fxShadow.tenantID)
	require.NoError(t, err)
	shadowIgnored := 0
	if !found {
		shadowIgnored = 1
	}

	// ⑥ 作用域为空（用户确有本租户成员行）→ fail-closed，found=false。
	fxNoScope := seedAttribution3207(t)
	addSiteMembership3207(t, fxNoScope.tenantID, fxNoScope.userID, fxNoScope.siteA, "site_member", ts3207RowEarly)
	_, found, err = membershipAttributionOrg(db, ctx, fxNoScope.userID, "")
	require.NoError(t, err)
	scopeMissing := 0
	if !found {
		scopeMissing = 1
	}

	// ⑥' 无成员关系账号：effectiveOrgID 作用域取 user.TenantID，仍回退到 users.org_id。
	fxFallback := seedAttribution3207(t)
	var fallbackUser models.User
	require.NoError(t, db.First(&fallbackUser, "id = ?", fxFallback.userID).Error)
	effective, err := effectiveOrgID(db, ctx, &fallbackUser)
	require.NoError(t, err)
	effectiveFallback := 0
	if effective == fxFallback.orgStale {
		effectiveFallback = 1
	}

	// 污染防护：effectiveOrgID 不得把他商户组织当归属。
	fxLeak := seedAttribution3207(t)
	tenant2d := uuid.New().String()
	require.NoError(t, db.Create(&models.Tenant{ID: tenant2d, Name: "T3207-merchant5"}).Error)
	testfixtures.SeedTenantFK(t, db, tenant2d)
	addMerchantMembership3207(t, tenant2d, fxLeak.userID, "merchant_staff", ts3207RowEarly)
	var leakUser models.User
	require.NoError(t, db.First(&leakUser, "id = ?", fxLeak.userID).Error)
	leakEffective, err := effectiveOrgID(db, ctx, &leakUser)
	require.NoError(t, err)
	effectiveForeignLeak := 0
	if leakEffective != tenant2d {
		effectiveForeignLeak = 1
	}

	ok := 0
	if sitePrimaryOrder == 1 && foreignSiteIgnored == 1 && merchantScope == 1 &&
		merchantForeignIgnored == 1 && shadowIgnored == 1 && scopeMissing == 1 &&
		effectiveFallback == 1 && effectiveForeignLeak == 1 {
		ok = 1
	}

	assert.Equal(t, 1, sitePrimaryOrder, "site attribution must follow primary-row order (site A)")
	assert.Equal(t, 1, foreignSiteIgnored, "foreign-tenant site membership must not be attributed")
	assert.Equal(t, 1, merchantScope, "merchant attribution must stay inside the request tenant")
	assert.Equal(t, 1, merchantForeignIgnored, "foreign-tenant merchant membership must not be attributed")
	assert.Equal(t, 1, shadowIgnored, "shadow merchant roles must not count as attribution")
	assert.Equal(t, 1, scopeMissing, "missing scope must fail closed")
	assert.Equal(t, 1, effectiveFallback, "effectiveOrgID must fall back to users.org_id")
	assert.Equal(t, 1, effectiveForeignLeak, "effectiveOrgID must not return a foreign merchant org")

	fmt.Printf("#3207 R11_SITE_PRIMARY_ORDER=%d R11_FOREIGN_SITE_IGNORED=%d R11_MERCHANT_SCOPE=%d "+
		"R11_MERCHANT_FOREIGN_IGNORED=%d R11_SHADOW_IGNORED=%d R11_SCOPE_MISSING=%d "+
		"R11_EFFECTIVE_FALLBACK=%d R11_OK=%d\n",
		sitePrimaryOrder, foreignSiteIgnored, merchantScope, merchantForeignIgnored, shadowIgnored,
		scopeMissing, effectiveFallback, ok)
}
