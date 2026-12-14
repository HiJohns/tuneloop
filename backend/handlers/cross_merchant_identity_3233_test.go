package handlers

// #3233 —— 跨商户身份禁止：写侧唯一谓词（R1）+ 5 条授予入口接线（R2–R6）。
//
// 每个观测值先用 `#3233 NAME=<int>` 输出（证据 runner 抓取），再做 require/assert：
// require 提前中止不得吞掉 token。行数/调用次数必须由测试**显式计算**
// （前后计数差、IAM stub 计数器），不得写死 0。
//
// fixture-guard:allow-conn —— badDB3233 故意打开一个不可达 DSN（不 ping、不建表、
// 不读写任何数据），唯一用途是证明谓词的查询失败**必须上抛**，不得当作「没有跨商户
// 身份」放行（R1 XC_QUERY_ERROR_RAISED）。业务数据一律经 testfixtures.GetTestDB。

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// tok3233 输出一行 runner 可 grep 的观测值。
func tok3233(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3233 %s=%d", name, value)
}

// countRows3233 统计满足条件的行数（表名由调用方给出，仅测试用）。
func countRows3233(t *testing.T, table, where string, args ...interface{}) int64 {
	t.Helper()
	var n int64
	db := testfixtures.GetTestDB(t)
	require.NoError(t, db.Table(table).Where(where, args...).Count(&n).Error)
	return n
}

// auditCount3233 统计跨商户拒绝审计行数（action + 被拒用户）。
func auditCount3233(t *testing.T, userID string) int64 {
	t.Helper()
	var n int64
	db := testfixtures.GetTestDB(t)
	require.NoError(t, db.Model(&models.AuditLog{}).
		Where("action = ? AND resource_id = ?", crossMerchantIdentityAuditAction, userID).
		Count(&n).Error)
	return n
}

// badDB3233 返回一个首查询必然失败的连接池（不 ping，Open 本身成功）。
func badDB3233(t *testing.T) *gorm.DB {
	t.Helper()
	bad, err := gorm.Open(gormPostgres.Open("host=127.0.0.1 port=1 user=broken dbname=broken sslmode=disable"),
		&gorm.Config{DisableAutomaticPing: true})
	require.NoError(t, err)
	sqlDB, err := bad.DB()
	require.NoError(t, err)
	t.Cleanup(func() { _ = sqlDB.Close() })
	return bad
}

// seedCrossMerchantFixture3233 建立「商户 A（读/授予目标）+ 商户 B（已有身份）」的双商户夹具。
// 返回商户 A 的 org（身份判定键）与商户行。
func seedCrossMerchantFixture3233(t *testing.T) (orgA, orgB string, merchantA models.Merchant, platform string) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	platform = uuid.NewString()
	orgA, orgB = uuid.NewString(), uuid.NewString()
	testfixtures.SeedTenantFK(t, db, platform, orgA, orgB)

	merchantA = models.Merchant{
		ID: uuid.NewString(), TenantID: platform, OrgID: orgA,
		Code: testfixtures.UniqueCode("MA3233"),
		Name: "商户A-3233", Status: "active", AdminUID: uuid.NewString(),
	}
	require.NoError(t, db.Create(&merchantA).Error)
	merchantB := models.Merchant{
		ID: uuid.NewString(), TenantID: platform, OrgID: orgB,
		Code: testfixtures.UniqueCode("MB3233"),
		Name: "商户B-3233", Status: "active", AdminUID: uuid.NewString(),
	}
	require.NoError(t, db.Create(&merchantB).Error)
	return orgA, orgB, merchantA, platform
}

// TestCrossMerchant3233Predicate covers R1: 三表 UNION 谓词（他商户 active 命中 /
// 同商户多路径不命中 / 非 active 不命中 / 查询失败上抛）。
func TestCrossMerchant3233Predicate(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	orgA, orgB, _, platform := seedCrossMerchantFixture3233(t)
	orgC := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, orgC)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), TenantID: platform, OrgID: orgC,
		Code: testfixtures.UniqueCode("MC3233"), Name: "商户C-3233", Status: "active",
		AdminUID: uuid.NewString(),
	}).Error)

	userID := uuid.NewString()
	testfixtures.SeedUserFK(t, db, userID, orgA, orgA)

	// 同商户（mA）三条身份路径：不得被算作跨商户。
	siteA := uuid.NewString()
	testfixtures.SeedSiteFK(t, db, siteA, orgA)
	require.NoError(t, db.Create(&models.SiteMember{ID: uuid.NewString(), TenantID: orgA, SiteID: siteA, UserID: userID, Role: "site_member", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{ID: uuid.NewString(), TenantID: orgA, MerchantID: uuid.NewString(), UserID: userID, Role: "merchant_staff", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{ID: uuid.NewString(), TenantID: orgA, UserID: userID, Status: "active"}).Error)

	// 他商户（mB）三条身份路径：命中（按**商户数**计，不是行数）。
	siteB := uuid.NewString()
	testfixtures.SeedSiteFK(t, db, siteB, orgB)
	require.NoError(t, db.Create(&models.SiteMember{ID: uuid.NewString(), TenantID: orgB, SiteID: siteB, UserID: userID, Role: "site_member", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{ID: uuid.NewString(), TenantID: orgB, MerchantID: uuid.NewString(), UserID: userID, Role: "site_member", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{ID: uuid.NewString(), TenantID: orgB, UserID: userID, Status: "active"}).Error)

	// 第三商户（mC）只有非 active 行：不得命中。
	siteC := uuid.NewString()
	testfixtures.SeedSiteFK(t, db, siteC, orgC)
	require.NoError(t, db.Create(&models.SiteMember{ID: uuid.NewString(), TenantID: orgC, SiteID: siteC, UserID: userID, Role: "site_member", Status: "inactive"}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{ID: uuid.NewString(), TenantID: orgC, MerchantID: uuid.NewString(), UserID: userID, Role: "site_member", Status: "inactive"}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{ID: uuid.NewString(), TenantID: orgC, UserID: userID, Status: "inactive"}).Error)

	hits, err := otherMerchantIdentities(db, []string{orgA}, userID)
	require.NoError(t, err, "谓词不得在正常 DB 上返回错误")

	merchantSet := map[string]bool{}
	sameMerchant, inactiveHits := 0, 0
	for _, h := range hits {
		merchantSet[h.MerchantOrg] = true
		if h.MerchantOrg == orgA {
			sameMerchant++
		}
		if h.MerchantOrg == orgC {
			inactiveHits++
		}
	}
	_, badErr := otherMerchantIdentities(badDB3233(t), []string{orgA}, userID)

	tok3233(t, "XC_OTHER_MERCHANT_HITS", len(merchantSet))
	tok3233(t, "XC_SAME_MERCHANT_HITS", sameMerchant)
	tok3233(t, "XC_INACTIVE_HITS", inactiveHits)
	queryErrorRaised := 0
	if badErr != nil {
		queryErrorRaised = 1
	}
	tok3233(t, "XC_QUERY_ERROR_RAISED", queryErrorRaised)

	assert.Equal(t, 1, len(merchantSet), "只有 mB 是他商户（按商户去重，actual=%v）", merchantSet)
	assert.Equal(t, 0, sameMerchant, "同商户的多条身份路径不得判为跨商户")
	assert.Equal(t, 0, inactiveHits, "非 active 身份不得命中")
	require.Error(t, badErr, "查询失败必须上抛，不得当作「没有跨商户身份」放行")
}

// TestCrossMerchant3233SiteMembers covers R2: POST /api/sites/:id/members 命中跨商户
// 账号 → 409/40904，零 site_members 写入、零 IAM bind、有审计。
func TestCrossMerchant3233SiteMembers(t *testing.T) {
	testfixtures.SetupTestDB(t)
	orgA, orgB, _, _ := seedCrossMerchantFixture3233(t)

	siteA := uuid.NewString()
	seedSite3139(t, siteA, orgA, uuid.NewString(), "normal")
	siteB := uuid.NewString()
	seedSite3139(t, siteB, orgB, uuid.NewString(), "normal")

	// users 单行缓存已被「商户 A」改写（真实数据形态），但其在商户 B 的成员行仍在。
	uid := uuid.NewString()
	seedUser3139(t, uid, orgA, orgA, "qa3233-site")
	testfixtures.SeedTenantFK(t, testfixtures.GetTestDB(t), orgB)
	require.NoError(t, testfixtures.GetTestDB(t).Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: orgB, SiteID: siteB, UserID: uid, Role: "site_member", Status: "active",
	}).Error)

	stub := newIAM3139(t, allBindsOK3139)
	actor := testutil.TestActor{TenantID: orgA, OrgID: orgA, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1, CusPerm: -1}

	before := countRows3233(t, "site_members", "site_id = ?", siteA)
	resp := postJSON3139(t, router3139(t, actor), "/sites/"+siteA+"/members",
		`{"user_ids":[{"user_id":"`+uid+`","role":"site_member"}]}`)
	after := countRows3233(t, "site_members", "site_id = ?", siteA)
	binds := stub.bindCount()
	audits := auditCount3233(t, uid)

	tok3233(t, "XC_SITE_STATUS", resp.status)
	tok3233(t, "XC_SITE_CODE", resp.code)
	tok3233(t, "XC_SITE_ROWS_ADDED", int(after-before))
	tok3233(t, "XC_SITE_IAM_BINDS", binds)
	tok3233(t, "XC_SITE_AUDIT", int(audits))

	require.Equal(t, http.StatusConflict, resp.status, resp.raw)
	assert.Equal(t, 40904, resp.code, resp.raw)
	assert.EqualValues(t, 0, after-before, "跨商户授予不得写入 site_members：%s", resp.raw)
	assert.Equal(t, 0, binds, "守卫必须早于任何 IAM bind：%s", resp.raw)
	assert.EqualValues(t, 1, audits, "命中必须写审计行")
}

// TestCrossMerchant3233MerchantMembers covers R3: POST /api/admin/merchants/:id/members
// 命中跨商户账号 → 409/40904，零 merchant_members 写入、零 IAM bind、有审计。
func TestCrossMerchant3233MerchantMembers(t *testing.T) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupTestDB(t)
	orgA, orgB, merchantA, platform := seedCrossMerchantFixture3233(t)

	uid := uuid.NewString()
	seedUser3139(t, uid, orgA, orgA, "qa3233-mm")
	merchantB := models.Merchant{}
	require.NoError(t, testfixtures.GetTestDB(t).Where("org_id = ? AND tenant_id = ?", orgB, platform).First(&merchantB).Error)
	require.NoError(t, testfixtures.GetTestDB(t).Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgB, MerchantID: merchantB.ID, UserID: uid, Role: "site_member", Status: "active",
	}).Error)

	stub := newIAM3139(t, allBindsOK3139)
	actor := testutil.TestActor{TenantID: orgA, OrgID: orgA, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1, CusPerm: -1}
	r := gin.New()
	r.Use(middleware.ExplicitTenantScope())
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/admin/merchants/:id/members", NewMerchantMemberHandler().AddMember)

	before := countRows3233(t, "merchant_members", "merchant_id = ?", merchantA.ID)
	resp := postJSON3139(t, r, "/admin/merchants/"+merchantA.ID+"/members",
		`{"user_id":"`+uid+`","role":"merchant_staff"}`)
	after := countRows3233(t, "merchant_members", "merchant_id = ?", merchantA.ID)
	binds := stub.bindCount()
	audits := auditCount3233(t, uid)

	tok3233(t, "XC_MM_STATUS", resp.status)
	tok3233(t, "XC_MM_ROWS_ADDED", int(after-before))
	tok3233(t, "XC_MM_IAM_BINDS", binds)
	tok3233(t, "XC_MM_AUDIT", int(audits))

	require.Equal(t, http.StatusConflict, resp.status, resp.raw)
	assert.EqualValues(t, 0, after-before, "跨商户授予不得写入 merchant_members：%s", resp.raw)
	assert.Equal(t, 0, binds, "守卫必须早于任何 IAM bind：%s", resp.raw)
	assert.EqualValues(t, 1, audits, "命中必须写审计行")
}

// TestCrossMerchant3233Invite covers R4: 邀请接受 → 409/40904（零写入、零 IAM），
// IAM 激活回调 → 200 + 永久拒绝（邀请保持 pending、零 IAM bind）。
func TestCrossMerchant3233Invite(t *testing.T) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupTestDB(t)
	orgA, orgB, _, _ := seedCrossMerchantFixture3233(t)

	uid := uuid.NewString()
	seedUser3139(t, uid, orgA, orgA, "qa3233-invite")
	require.NoError(t, testfixtures.GetTestDB(t).Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgB, MerchantID: uuid.NewString(), UserID: uid, Role: "site_member", Status: "active",
	}).Error)

	invite := models.StaffInvite{
		ID: uuid.NewString(), TenantID: orgA, OrgID: orgA, Kind: "merchant_staff",
		Role: "merchant_staff", Code: testfixtures.UniqueCode("C3233"),
		Status: "pending", ExpiresAt: time.Now().Add(time.Hour), InviteeUserID: &uid,
	}
	require.NoError(t, testfixtures.GetTestDB(t).Create(&invite).Error)

	stub := newIAM3139(t, allBindsOK3139)
	actor := testutil.TestActor{TenantID: orgA, OrgID: orgA, UserID: uid, Role: "STAFF"}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/user/accept-invite", AcceptInvite)
	r.POST("/iam/callback", HandleIAMCallback)

	beforeMM := countRows3233(t, "merchant_members", "user_id = ? AND tenant_id = ?", uid, orgA)
	accept := postJSON3139(t, r, "/user/accept-invite", `{"code":"`+invite.Code+`"}`)
	afterMM := countRows3233(t, "merchant_members", "user_id = ? AND tenant_id = ?", uid, orgA)
	inviteBinds := stub.bindCount()

	// IAM 激活回调（生产入口，含 HMAC 校验）。
	t.Setenv("IAM_CALLBACK_SECRET", "secret-3233")
	body := `{"action":"user.activated","timestamp":"` + time.Now().UTC().Format(time.RFC3339) + `","payload":{"user_id":"` + uid + `"}}`
	mac := hmac.New(sha256.New, []byte("secret-3233"))
	mac.Write([]byte(body))
	req := httptest.NewRequest(http.MethodPost, "/iam/callback", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-IAM-Signature", "sha256="+hex.EncodeToString(mac.Sum(nil)))
	req.Header.Set("X-IAM-Event-ID", uuid.NewString())
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	callback := decodeResp3139(w)

	var pending int64
	require.NoError(t, testfixtures.GetTestDB(t).Model(&models.StaffInvite{}).
		Where("id = ? AND status = ?", invite.ID, "pending").Count(&pending).Error)
	callbackBinds := stub.bindCount()

	tok3233(t, "XC_INVITE_STATUS", accept.status)
	tok3233(t, "XC_INVITE_ROWS_ADDED", int(afterMM-beforeMM))
	tok3233(t, "XC_INVITE_IAM_BINDS", inviteBinds)
	tok3233(t, "XC_CALLBACK_STATUS", callback.status)
	tok3233(t, "XC_CALLBACK_BINDS", callbackBinds)
	tok3233(t, "XC_CALLBACK_INVITE_PENDING", int(pending))

	require.Equal(t, http.StatusConflict, accept.status, accept.raw)
	assert.Equal(t, 40904, accept.code, accept.raw)
	assert.EqualValues(t, 0, afterMM-beforeMM, "跨商户邀请接受不得写入 merchant_members：%s", accept.raw)
	assert.Equal(t, 0, inviteBinds, "守卫必须早于任何 IAM bind：%s", accept.raw)
	require.Equal(t, http.StatusOK, callback.status, callback.raw)
	assert.Equal(t, 0, callbackBinds, "IAM 激活回调同样不得 bind")
	assert.EqualValues(t, 1, pending, "跨商户邀请必须保持 pending（永久拒绝，不重试）")
}

// TestCrossMerchant3233TechnicianProfile covers R5: POST /api/technician-profiles
// 命中跨商户账号 → 409/40904，零 technician_profiles 写入、有审计。
func TestCrossMerchant3233TechnicianProfile(t *testing.T) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupTestDB(t)
	orgA, orgB, _, _ := seedCrossMerchantFixture3233(t)

	uid := uuid.NewString()
	seedUser3139(t, uid, orgA, orgA, "qa3233-tech")
	require.NoError(t, testfixtures.GetTestDB(t).Create(&models.TechnicianProfile{
		ID: uuid.NewString(), TenantID: orgB, UserID: uid, Status: "active",
	}).Error)

	newIAM3139(t, allBindsOK3139)
	actor := testutil.TestActor{TenantID: orgA, OrgID: orgA, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1, CusPerm: -1}
	r := gin.New()
	r.Use(middleware.ExplicitTenantScope())
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/technician-profiles", NewTechnicianProfileHandler().Create)

	before := countRows3233(t, "technician_profiles", "user_id = ? AND tenant_id = ?", uid, orgA)
	resp := postJSON3139(t, r, "/technician-profiles", `{"user_id":"`+uid+`"}`)
	after := countRows3233(t, "technician_profiles", "user_id = ? AND tenant_id = ?", uid, orgA)
	audits := auditCount3233(t, uid)

	tok3233(t, "XC_TECH_STATUS", resp.status)
	tok3233(t, "XC_TECH_ROWS_ADDED", int(after-before))
	tok3233(t, "XC_TECH_AUDIT", int(audits))

	require.Equal(t, http.StatusConflict, resp.status, resp.raw)
	assert.EqualValues(t, 0, after-before, "跨商户账号不得落 technician_profiles：%s", resp.raw)
	assert.EqualValues(t, 1, audits, "命中必须写审计行")

	// 缓存未改写的形态（审计次要观察）：users 单行缓存仍在他商户（B），
	// technician_profiles 也在 B——跨商户谓词必须先于「user is not in this merchant」，
	// 仍返回 409/40904（不能错报 40003）。
	staleUID := uuid.NewString()
	seedUser3139(t, staleUID, orgB, orgB, "qa3233-tech-stale")
	require.NoError(t, testfixtures.GetTestDB(t).Create(&models.TechnicianProfile{
		ID: uuid.NewString(), TenantID: orgB, UserID: staleUID, Status: "active",
	}).Error)
	staleBefore := countRows3233(t, "technician_profiles", "user_id = ? AND tenant_id = ?", staleUID, orgA)
	staleResp := postJSON3139(t, r, "/technician-profiles", `{"user_id":"`+staleUID+`"}`)
	staleAfter := countRows3233(t, "technician_profiles", "user_id = ? AND tenant_id = ?", staleUID, orgA)
	staleAudits := auditCount3233(t, staleUID)

	tok3233(t, "XC_TECH_STALE_STATUS", staleResp.status)
	tok3233(t, "XC_TECH_STALE_CODE", staleResp.code)
	tok3233(t, "XC_TECH_STALE_ROWS_ADDED", int(staleAfter-staleBefore))
	tok3233(t, "XC_TECH_STALE_AUDIT", int(staleAudits))

	require.Equal(t, http.StatusConflict, staleResp.status, staleResp.raw)
	assert.Equal(t, 40904, staleResp.code, staleResp.raw)
	assert.EqualValues(t, 0, staleAfter-staleBefore, "缓存未改写时仍不得落 technician_profiles：%s", staleResp.raw)
	assert.EqualValues(t, 1, staleAudits, "命中必须写审计行")
}

// TestCrossMerchant3233Confirmation covers R6: 会话确认（site_staff 与 merchant_admin）
// 命中跨商户账号 → 409/40904，零身份写入、零 IAM bind。
func TestCrossMerchant3233Confirmation(t *testing.T) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupTestDB(t)
	orgA, orgB, merchantA, _ := seedCrossMerchantFixture3233(t)

	uid := uuid.NewString()
	seedUser3139(t, uid, orgA, orgA, "qa3233-confirm")
	siteA := uuid.NewString()
	seedSite3139(t, siteA, orgA, uuid.NewString(), "normal")
	require.NoError(t, testfixtures.GetTestDB(t).Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgB, MerchantID: uuid.NewString(), UserID: uid, Role: "merchant_staff", Status: "active",
	}).Error)

	stub := newIAM3139(t, allBindsOK3139)
	actor := testutil.TestActor{TenantID: orgA, OrgID: orgA, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1, CusPerm: -1}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	handler := NewConfirmationSessionHandler()
	r.POST("/confirmation-sessions/:id/confirm", handler.Confirm)

	mkSession := func(actionType, targetID, merchantID string) models.ConfirmationSession {
		s := models.ConfirmationSession{
			ID: uuid.NewString(), TenantID: orgA, OrgID: orgA, UserID: uid,
			ConfirmType: "email", ConfirmTarget: "qa3233@example.test",
			MerchantID: merchantID, ActionType: actionType, ActionTargetID: targetID,
			Status: "waiting", Token: "tok-" + uuid.NewString(),
			ExpiresAt: time.Now().Add(time.Hour),
		}
		require.NoError(t, testfixtures.GetTestDB(t).Create(&s).Error)
		return s
	}
	// action_target_id 是 uuid 列（空串会 SQLSTATE 22P02）：两条会话都给合法 uuid；
	// merchant_admin 分支不使用该字段，守卫在 switch 之前就已命中。
	siteSession := mkSession("site_staff", siteA, merchantA.ID)
	merchantSession := mkSession("merchant_admin", siteA, merchantA.ID)

	beforeSite := countRows3233(t, "site_members", "site_id = ? AND user_id = ?", siteA, uid)
	beforeMM := countRows3233(t, "merchant_members", "merchant_id = ? AND user_id = ?", merchantA.ID, uid)

	// Confirm 的 token 走 query（c.Query("token")，见 confirmation_session.go）。
	siteResp := postJSON3139(t, r, "/confirmation-sessions/"+siteSession.ID+"/confirm?token="+siteSession.Token, `{}`)
	merchantResp := postJSON3139(t, r, "/confirmation-sessions/"+merchantSession.ID+"/confirm?token="+merchantSession.Token, `{}`)

	afterSite := countRows3233(t, "site_members", "site_id = ? AND user_id = ?", siteA, uid)
	afterMM := countRows3233(t, "merchant_members", "merchant_id = ? AND user_id = ?", merchantA.ID, uid)
	binds := stub.bindCount()

	tok3233(t, "XC_CONFIRM_STATUS", siteResp.status)
	tok3233(t, "XC_CONFIRM_SITE_ROWS", int(afterSite-beforeSite))
	tok3233(t, "XC_CONFIRM_MM_ROWS", int(afterMM-beforeMM))
	tok3233(t, "XC_CONFIRM_IAM_BINDS", binds)

	require.Equal(t, http.StatusConflict, siteResp.status, siteResp.raw)
	assert.Equal(t, 40904, siteResp.code, siteResp.raw)
	require.Equal(t, http.StatusConflict, merchantResp.status, merchantResp.raw)
	assert.Equal(t, 40904, merchantResp.code, merchantResp.raw)
	assert.EqualValues(t, 0, afterSite-beforeSite, "会话确认不得写入 site_members")
	assert.EqualValues(t, 0, afterMM-beforeMM, "会话确认不得写入 merchant_members")
	assert.Equal(t, 0, binds, "守卫必须早于任何 IAM bind")
}
