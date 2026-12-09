package handlers

// #3180：`performSiteTransfer` 仍优先用 `users.org_id` —— 归属缺失账号改网点绕过
// 40002 守卫 → 500 + CRITICAL 回滚失败。
//
// R1 归属缺失（缓存 org_id 非空 + 无任何成员关系 + 有 iam_sub）→ 400 40002，IAM 0 写、
//    本地不变、无 CRITICAL；
// R2 有成员关系且缓存漂移 → 调动成功且 IAM 组织取派生值（不是缓存值）；
// R3 商户直属员工（无 site_members、只有直属 merchant_members）→ 仍可设网点；
// R4 归属缺失但未激活（iam_sub 空）→ 纯本地迁移，IAM 0 调用；
// R5 归属判定单元语义（site / merchant 直属 / 影子行 / 仅缓存 / nil UUID）；
// R6 清空归属网点（同根因入口）：归属缺失 → 40002；有成员关系 → 用派生组织 unbind。

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

type attributionFixture3180 struct {
	tenantID string
	userID   string
	siteA    string
	siteB    string
	orgA     string
	orgB     string
	orgStale string
}

// seedAttributionFixture3180：tenant + 网点 A(orgA) / B(orgB) + 一个 users.org_id
// 指向 orgStale（真实 UUID，与 membership 不一致）的账号；成员行由各用例自行 seed。
func seedAttributionFixture3180(t *testing.T) attributionFixture3180 {
	t.Helper()
	_, _, tenantID, _ := setupUserStaffTest(t)
	db := database.GetDB()
	require.NoError(t, db.Create(&models.Tenant{ID: tenantID, Name: "T3180"}).Error)
	testfixtures.SeedTenantFK(t, db, tenantID)

	orgA := uuid.New().String()
	orgB := uuid.New().String()
	orgStale := uuid.New().String()
	siteA := uuid.New().String()
	siteB := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{ID: siteA, TenantID: tenantID, OrgID: orgA, Name: "网点A", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.Site{ID: siteB, TenantID: tenantID, OrgID: orgB, Name: "网点B", Status: "active"}).Error)

	userID := createTestUser(t, db, tenantID)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"org_id": orgStale, "role": "site_member"}).Error)

	return attributionFixture3180{
		tenantID: tenantID, userID: userID,
		siteA: siteA, siteB: siteB,
		orgA: orgA, orgB: orgB, orgStale: orgStale,
	}
}

func (fx attributionFixture3180) addSiteMembership(t *testing.T, siteID, role string) {
	t.Helper()
	require.NoError(t, database.GetDB().Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: fx.tenantID, SiteID: siteID, UserID: fx.userID,
		Role: role, Roles: []string{role}, Status: "active",
	}).Error)
}

func (fx attributionFixture3180) addMerchantMembership(t *testing.T, role string) {
	t.Helper()
	require.NoError(t, database.GetDB().Create(&models.MerchantMember{
		ID: uuid.New().String(), TenantID: fx.tenantID, MerchantID: uuid.New().String(),
		UserID: fx.userID, Role: role, Status: "active",
	}).Error)
}

func (f *fakeIAM2466) writeCalls() int {
	return f.count("bind") + f.count("unbind") + f.count("template")
}

// orgsFromIAMCalls 提取 bind/unbind 调用 URL 中的组织 ID（`/organizations/<org>/users/...`）。
func (f *fakeIAM2466) orgsFromIAMCalls(action string) []string {
	out := []string{}
	for _, c := range f.snapshot() {
		if !strings.HasSuffix(c.Path, "/bind") || !strings.Contains(c.Body, `"action":"`+action+`"`) {
			continue
		}
		parts := strings.Split(c.Path, "/")
		for i, p := range parts {
			if p == "organizations" && i+1 < len(parts) {
				out = append(out, parts[i+1])
				break
			}
		}
	}
	return out
}

type transferResponse3180 struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func decodeTransferResponse3180(t *testing.T, w *httptest.ResponseRecorder) transferResponse3180 {
	t.Helper()
	var resp transferResponse3180
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return resp
}

func clearSiteTransfer(t *testing.T, handler *UserStaffHandler, tenantID, userID string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.PUT("/api/users/:id", handler.UpdateUser)
	raw, _ := json.Marshal(map[string]interface{}{"site_id": uuid.Nil.String()})
	req := httptest.NewRequest("PUT", "/api/users/"+userID, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// R1：归属缺失（缓存 org_id 非空 + 无成员关系 + 有 iam_sub）→ 400 40002，IAM 0 写。
func TestSiteTransferAttribution3180R1(t *testing.T) {
	f := installFakeIAM2466(t)
	fx := seedAttributionFixture3180(t)
	db := database.GetDB()
	handler := &UserStaffHandler{}

	var logBuf bytes.Buffer
	prevOut := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(prevOut) })

	w := putSiteTransfer(t, handler, fx.tenantID, fx.userID, fx.siteB)
	resp := decodeTransferResponse3180(t, w)

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", fx.userID).Error)
	var memberCount int64
	require.NoError(t, db.Model(&models.SiteMember{}).Where("user_id = ?", fx.userID).Count(&memberCount).Error)

	httpCode := w.Code
	msgMatch := 0
	if strings.Contains(resp.Message, "账号归属缺失，请先补全成员关系") {
		msgMatch = 1
	}
	iamWrites := f.writeCalls()
	localUnchanged := 0
	if u.OrgID == fx.orgStale && memberCount == 0 {
		localUnchanged = 1
	}
	critical := 0
	if strings.Contains(logBuf.String(), "[CRITICAL]") {
		critical = 1
	}
	ok := 0
	if httpCode == http.StatusBadRequest && resp.Code == 40002 && msgMatch == 1 &&
		iamWrites == 0 && localUnchanged == 1 && critical == 0 {
		ok = 1
	}

	assert.Equal(t, http.StatusBadRequest, httpCode, w.Body.String())
	assert.Equal(t, 40002, resp.Code, w.Body.String())
	assert.Equal(t, 0, iamWrites, "IAM_WRITES must be 0")
	assert.Equal(t, 1, localUnchanged, "users.org_id / site_members must stay unchanged")
	assert.Equal(t, 0, critical, "no CRITICAL rollback log")

	fmt.Printf("#3180 R1_HTTP=%d R1_CODE=%d R1_MSG=%d R1_IAM_WRITES=%d R1_LOCAL_UNCHANGED=%d R1_CRITICAL=%d R1_OK=%d\n",
		httpCode, resp.Code, msgMatch, iamWrites, localUnchanged, critical, ok)
}

// R2：有成员关系且缓存漂移 → 调动成功，IAM 组织取派生值 orgA（不是 orgStale）。
func TestSiteTransferAttribution3180R2(t *testing.T) {
	f := installFakeIAM2466(t)
	fx := seedAttributionFixture3180(t)
	fx.addSiteMembership(t, fx.siteA, "site_member")
	db := database.GetDB()
	handler := &UserStaffHandler{}

	w := putSiteTransfer(t, handler, fx.tenantID, fx.userID, fx.siteB)
	resp := decodeTransferResponse3180(t, w)

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", fx.userID).Error)
	var row models.SiteMember
	require.NoError(t, db.Where("user_id = ?", fx.userID).First(&row).Error)

	unbindOrgs := f.orgsFromIAMCalls("unbind")
	bindOrgs := f.orgsFromIAMCalls("bind")

	httpCode := w.Code
	siteMoved := 0
	if row.SiteID == fx.siteB {
		siteMoved = 1
	}
	unbindMatch := 0
	for _, org := range unbindOrgs {
		if org == fx.orgA {
			unbindMatch = 1
		}
	}
	staleUnbind := 0
	for _, org := range unbindOrgs {
		if org == fx.orgStale {
			staleUnbind = 1
		}
	}
	bindMatch := 0
	for _, org := range bindOrgs {
		if org == fx.orgB {
			bindMatch = 1
		}
	}
	usersOrg := 0
	if u.OrgID == fx.orgB {
		usersOrg = 1
	}
	ok := 0
	if httpCode == http.StatusOK && resp.Code == 20000 && siteMoved == 1 &&
		unbindMatch == 1 && staleUnbind == 0 && bindMatch == 1 && usersOrg == 1 {
		ok = 1
	}

	assert.Equal(t, http.StatusOK, httpCode, w.Body.String())
	assert.Equal(t, 1, siteMoved, "primary membership must move to B")
	assert.Equal(t, 1, unbindMatch, "unbind must target the derived org A")
	assert.Equal(t, 0, staleUnbind, "cached users.org_id must never be sent to IAM")
	assert.Equal(t, 1, bindMatch, "bind must target org B")
	assert.Equal(t, 1, usersOrg, "users.org_id must be updated to org B")

	fmt.Printf("#3180 R2_HTTP=%d R2_SITE_MOVED=%d R2_UNBIND_ORG_MATCH=%d R2_UNBIND_STALE_ORG=%d R2_USERS_ORG=%d R2_OK=%d\n",
		httpCode, siteMoved, unbindMatch, staleUnbind, usersOrg, ok)
}

// R3：商户直属员工（无 site_members、只有直属 merchant_members）改网点仍成功。
func TestSiteTransferAttribution3180R3(t *testing.T) {
	f := installFakeIAM2466(t)
	fx := seedAttributionFixture3180(t)
	require.NoError(t, database.GetDB().Model(&models.User{}).Where("id = ?", fx.userID).
		Updates(map[string]interface{}{"org_id": fx.tenantID, "role": "merchant_staff"}).Error)
	fx.addMerchantMembership(t, "merchant_staff")
	db := database.GetDB()
	handler := &UserStaffHandler{}

	w := putSiteTransfer(t, handler, fx.tenantID, fx.userID, fx.siteB)
	resp := decodeTransferResponse3180(t, w)

	unbindOrgs := f.orgsFromIAMCalls("unbind")
	unbindMerchant := 0
	for _, org := range unbindOrgs {
		if org == fx.tenantID {
			unbindMerchant = 1
		}
	}
	var memberCount int64
	require.NoError(t, db.Model(&models.SiteMember{}).
		Where("user_id = ? AND site_id = ?", fx.userID, fx.siteB).Count(&memberCount).Error)
	siteRow := 0
	if memberCount == 1 {
		siteRow = 1
	}
	ok := 0
	if w.Code == http.StatusOK && unbindMerchant == 1 && siteRow == 1 {
		ok = 1
	}

	assert.Equal(t, http.StatusOK, w.Code, w.Body.String())
	assert.Equal(t, 20000, resp.Code, w.Body.String())
	assert.Equal(t, 1, unbindMerchant, "unbind must target the merchant org (= tenant)")
	assert.Equal(t, 1, siteRow, "target site membership row must be created")

	fmt.Printf("#3180 R3_HTTP=%d R3_UNBIND_ORG_MERCHANT=%d R3_SITE_ROW=%d R3_OK=%d\n",
		w.Code, unbindMerchant, siteRow, ok)
}

// R4：归属缺失但未激活（iam_sub 空）→ 纯本地迁移，IAM 0 调用。
func TestSiteTransferAttribution3180R4(t *testing.T) {
	f := installFakeIAM2466(t)
	fx := seedAttributionFixture3180(t)
	db := database.GetDB()
	// #3219：空 iam_sub 是全局唯一槽位，经 helper 先停放其余空 sub 行再取槽，
	// 用例结束自动归还（禁止直接 Updates({"iam_sub": ""})）。
	testfixtures.UseEmptyIAMSub(t, db, fx.userID)
	handler := &UserStaffHandler{}

	w := putSiteTransfer(t, handler, fx.tenantID, fx.userID, fx.siteB)
	resp := decodeTransferResponse3180(t, w)

	var memberCount int64
	require.NoError(t, db.Model(&models.SiteMember{}).
		Where("user_id = ? AND site_id = ?", fx.userID, fx.siteB).Count(&memberCount).Error)
	siteRow := 0
	if memberCount == 1 {
		siteRow = 1
	}
	var u models.User
	require.NoError(t, db.First(&u, "id = ?", fx.userID).Error)
	usersOrg := 0
	if u.OrgID == fx.orgB {
		usersOrg = 1
	}
	iamWrites := f.writeCalls()
	ok := 0
	if w.Code == http.StatusOK && iamWrites == 0 && siteRow == 1 && usersOrg == 1 {
		ok = 1
	}

	assert.Equal(t, http.StatusOK, w.Code, w.Body.String())
	assert.Equal(t, 20000, resp.Code, w.Body.String())
	assert.Equal(t, 0, iamWrites, "not-activated account must not trigger IAM calls")
	assert.Equal(t, 1, siteRow, "target site membership row must be created")
	assert.Equal(t, 1, usersOrg, "users.org_id must be updated to org B")

	fmt.Printf("#3180 R4_HTTP=%d R4_IAM_WRITES=%d R4_SITE_ROW=%d R4_USERS_ORG=%d R4_OK=%d\n",
		w.Code, iamWrites, siteRow, usersOrg, ok)
}

// R5：归属判定单元语义（site / merchant 直属 / 影子行 / 仅缓存 / nil UUID）。
func TestSiteTransferAttribution3180R5(t *testing.T) {
	db := database.GetDB()
	ctx := context.Background()

	// ① site_members 命中
	fxSite := seedAttributionFixture3180(t)
	fxSite.addSiteMembership(t, fxSite.siteA, "site_member")
	org, found, err := membershipAttributionOrg(db, ctx, fxSite.userID, fxSite.tenantID)
	require.NoError(t, err)
	siteOrg := 0
	if found && org == fxSite.orgA {
		siteOrg = 1
	}

	// ② merchant_members 直属角色命中 → tenant
	fxMerchant := seedAttributionFixture3180(t)
	fxMerchant.addMerchantMembership(t, "merchant_staff")
	org, found, err = membershipAttributionOrg(db, ctx, fxMerchant.userID, fxMerchant.tenantID)
	require.NoError(t, err)
	merchantOrg := 0
	if found && org == fxMerchant.tenantID {
		merchantOrg = 1
	}

	// ③ 只有影子行（site_member）→ 不算归属
	fxShadow := seedAttributionFixture3180(t)
	fxShadow.addMerchantMembership(t, "site_member")
	_, found, err = membershipAttributionOrg(db, ctx, fxShadow.userID, fxShadow.tenantID)
	require.NoError(t, err)
	shadowIgnored := 0
	if !found {
		shadowIgnored = 1
	}

	// ④ 仅 users.org_id（无任何成员关系）→ found=false，但 effectiveOrgID 回退
	fxCached := seedAttributionFixture3180(t)
	_, found, err = membershipAttributionOrg(db, ctx, fxCached.userID, fxCached.tenantID)
	require.NoError(t, err)
	missing := 0
	if !found {
		missing = 1
	}
	var cachedUser models.User
	require.NoError(t, db.First(&cachedUser, "id = ?", fxCached.userID).Error)
	effective, err := effectiveOrgID(db, ctx, &cachedUser)
	require.NoError(t, err)
	fallback := 0
	if effective == fxCached.orgStale {
		fallback = 1
	}

	// ⑤ nil UUID 归属 → effectiveOrgID 返回空串
	fxNil := seedAttributionFixture3180(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", fxNil.userID).
		Updates(map[string]interface{}{"org_id": nilUUIDLiteral}).Error)
	var nilUser models.User
	require.NoError(t, db.First(&nilUser, "id = ?", fxNil.userID).Error)
	effectiveNil, err := effectiveOrgID(db, ctx, &nilUser)
	require.NoError(t, err)
	membershipFirst := 0
	if effectiveNil == "" {
		membershipFirst = 1
	}

	// ⑥ 有成员关系时 effectiveOrgID 取成员派生值（缓存优先回归的红样本）
	var memberUser models.User
	require.NoError(t, db.First(&memberUser, "id = ?", fxSite.userID).Error)
	effectiveMember, err := effectiveOrgID(db, ctx, &memberUser)
	require.NoError(t, err)
	membershipWins := 0
	if effectiveMember == fxSite.orgA {
		membershipWins = 1
	}

	ok := 0
	if siteOrg == 1 && merchantOrg == 1 && shadowIgnored == 1 && missing == 1 &&
		fallback == 1 && membershipFirst == 1 && membershipWins == 1 {
		ok = 1
	}

	assert.Equal(t, 1, siteOrg, "site membership must win")
	assert.Equal(t, 1, merchantOrg, "direct merchant membership must be attributed to tenant")
	assert.Equal(t, 1, shadowIgnored, "shadow merchant rows must not count as attribution")
	assert.Equal(t, 1, missing, "no membership => found=false")
	assert.Equal(t, 1, fallback, "effectiveOrgID must fall back to users.org_id")
	assert.Equal(t, 1, membershipWins, "effectiveOrgID must prefer membership over cache")

	fmt.Printf("#3180 R5_SITE_ORG=%d R5_MERCHANT_ORG=%d R5_SHADOW_IGNORED=%d R5_MISSING=%d R5_EFFECTIVE_MEMBERSHIP_FIRST=%d R5_EFFECTIVE_FALLBACK=%d R5_OK=%d\n",
		siteOrg, merchantOrg, shadowIgnored, missing, membershipWins, fallback, ok)
}

// R6：清空归属网点——归属缺失拒绝；有成员关系用派生组织 unbind。
func TestSiteTransferAttribution3180R6(t *testing.T) {
	handler := &UserStaffHandler{}
	db := database.GetDB()

	// 子例 1：归属缺失 + iam_sub 非空 → 400 40002，IAM 0 写，users.org_id 不变
	fMissing := installFakeIAM2466(t)
	fxMissing := seedAttributionFixture3180(t)
	w1 := clearSiteTransfer(t, handler, fxMissing.tenantID, fxMissing.userID)
	resp1 := decodeTransferResponse3180(t, w1)
	var u1 models.User
	require.NoError(t, db.First(&u1, "id = ?", fxMissing.userID).Error)
	sub1IAMWrites := fMissing.writeCalls()
	sub1OrgUnchanged := 0
	if u1.OrgID == fxMissing.orgStale {
		sub1OrgUnchanged = 1
	}

	// 子例 2：有成员关系（orgA）+ 缓存漂移（orgStale）→ unbind 派生组织 orgA
	fDerived := installFakeIAM2466(t)
	fxDerived := seedAttributionFixture3180(t)
	fxDerived.addSiteMembership(t, fxDerived.siteA, "site_member")
	w2 := clearSiteTransfer(t, handler, fxDerived.tenantID, fxDerived.userID)
	resp2 := decodeTransferResponse3180(t, w2)
	unbindOrgs := fDerived.orgsFromIAMCalls("unbind")
	derivedUnbind := 0
	staleUnbind := 0
	for _, org := range unbindOrgs {
		if org == fxDerived.orgA {
			derivedUnbind = 1
		}
		if org == fxDerived.orgStale {
			staleUnbind = 1
		}
	}

	ok := 0
	if w1.Code == http.StatusBadRequest && resp1.Code == 40002 && sub1IAMWrites == 0 &&
		sub1OrgUnchanged == 1 && w2.Code == http.StatusOK && derivedUnbind == 1 && staleUnbind == 0 {
		ok = 1
	}

	assert.Equal(t, http.StatusBadRequest, w1.Code, w1.Body.String())
	assert.Equal(t, 40002, resp1.Code, w1.Body.String())
	assert.Equal(t, 0, sub1IAMWrites, "guard must reject before any IAM write")
	assert.Equal(t, 1, sub1OrgUnchanged, "users.org_id must stay unchanged when rejected")
	assert.Equal(t, http.StatusOK, w2.Code, w2.Body.String())
	assert.Equal(t, 20000, resp2.Code, w2.Body.String())
	assert.Equal(t, 1, derivedUnbind, "clear must unbind the derived org")
	assert.Equal(t, 0, staleUnbind, "clear must never unbind the cached org")

	fmt.Printf("#3180 R6_HTTP=%d R6_CODE=%d R6_IAM_WRITES=%d R6_DERIVED_UNBIND=%d R6_OK=%d\n",
		w1.Code, resp1.Code, sub1IAMWrites, derivedUnbind, ok)
}
