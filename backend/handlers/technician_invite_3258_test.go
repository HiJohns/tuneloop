package handlers

// #3258 R4 / R9：商户级技师邀请接受（能力写入 + 本地行）与网点级技师写入拒绝回归。
//
// 断言（计划 Evidence Contract）：
//   R4  商户级 kind=repair_technician 邀请接受后：关系绑定 = STAFF@商户 org、
//       功能角色 repair_technician 写 1 次；**不写** site_members / merchant_members；
//       technician_profiles(active) 恰 1 行；网点级技师邀请仍 400/40002 且零 IAM 写。
//   R9  5 条网点域入口携带 repair_technician 全部 400 + 40002，IAM 写调用 0，
//       site_members / technician_profiles 新增 0（生产代码零改动，仅回归）。
//
// token 行格式：`#3258 NAME=<int>`（由 scripts/verify-3258.sh r4/r9 提取）。

import (
	"net/http"
	"testing"
	"time"

	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func seedSite3258(t *testing.T, fx *techFixture3258) models.Site {
	t.Helper()
	site := models.Site{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.tenantID,
		Name: "S3258-" + fx.tenantID[:8],
	}
	require.NoError(t, fx.db.Create(&site).Error)
	return site
}

func countRows3258(db *gorm.DB, model interface{}, where string, args ...interface{}) int64 {
	var n int64
	db.Session(&gorm.Session{NewDB: true}).Model(model).Where(where, args...).Count(&n)
	return n
}

// TestMerchantTechnicianInviteAccept3258 覆盖 R4。
//
// audit R1 M1：用例必须走**真实接受端点**（`POST /api/user/accept-invite` /
// `POST /api/user/invitations/:id/accept`），而不是直接调 `bindInvitee` ——
// 否则 400/40002 与「邀请保持 pending」都是测试自己赋的值，端点语义未被验收。
func TestMerchantTechnicianInviteAccept3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	user := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "受邀技师")
	invite := models.StaffInvite{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.merchant.OrgID,
		Kind: "repair_technician", Role: "repair_technician", Code: "c3258inv",
		Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
	}
	require.NoError(t, fx.db.Create(&invite).Error)

	// 端点 1：POST /api/user/accept-invite（邀请码接受）。JWT sub = 受邀人 IAM id。
	acceptCtx, acceptW := newCtx3258(t, http.MethodPost, "/api/user/accept-invite",
		`{"code":"`+invite.Code+`"}`,
		fx.tenantID, fx.tenantID, "STAFF", user.IAMSub, []string{"repair_technician"})
	AcceptInvite(acceptCtx)
	require.Equal(t, http.StatusOK, acceptW.Code, "body=%s", acceptW.Body.String())
	require.Equal(t, 20000, responseCode3258(t, acceptW))

	assignCalls, _ := fx.iam.counts()
	fx.iam.mu.Lock()
	bindRole, bindOrg, bindUser := fx.iam.bindRole, fx.iam.bindOrg, fx.iam.bindUser
	fx.iam.mu.Unlock()

	bindRoleIsStaff := 0
	if bindRole == "STAFF" {
		bindRoleIsStaff = 1
	}
	bindOrgIsMerchant := 0
	if bindOrg == fx.merchant.OrgID && bindUser == user.IAMSub {
		bindOrgIsMerchant = 1
	}
	fnCodeOK := 0
	if fx.iam.has(user.IAMSub, services.RoleRepairTechnician) {
		fnCodeOK = 1
	}
	siteMembers := countRows3258(fx.db, &models.SiteMember{}, "user_id = ?", user.ID)
	merchantMembers := countRows3258(fx.db, &models.MerchantMember{}, "user_id = ?", user.ID)
	techProfiles := countRows3258(fx.db, &models.TechnicianProfile{}, "user_id = ?", user.ID)
	techActive := countRows3258(fx.db, &models.TechnicianProfile{}, "user_id = ? AND status = ?", user.ID, "active")
	var acceptedInvite models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", invite.ID).First(&acceptedInvite).Error)
	require.Equal(t, "accepted", acceptedInvite.Status, "接受成功后邀请必须落 accepted")

	// 失败路径（audit R1 Bug 1）：fn 写入失败 → 端点 500、**零本地档案**、邀请仍 pending。
	// 走端点 2（POST /api/user/invitations/:id/accept）覆盖另一条接受链路。
	failUser := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "受邀技师-失败")
	failInvite := models.StaffInvite{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.merchant.OrgID,
		Kind: "repair_technician", Role: "repair_technician", Code: "c3258fail",
		Status: "pending", ExpiresAt: time.Now().Add(time.Hour), InviteeUserID: &failUser.ID,
	}
	require.NoError(t, fx.db.Create(&failInvite).Error)
	fx.iam.mu.Lock()
	fx.iam.failAssign = true
	fx.iam.mu.Unlock()
	failCtx, failW := newCtx3258(t, http.MethodPost, "/api/user/invitations/"+failInvite.ID+"/accept", "",
		fx.tenantID, fx.tenantID, "STAFF", failUser.IAMSub, nil)
	failCtx.Params = gin.Params{{Key: "id", Value: failInvite.ID}}
	AcceptInvitation(failCtx)
	fx.iam.mu.Lock()
	fx.iam.failAssign = false
	fx.iam.mu.Unlock()
	require.Equal(t, http.StatusInternalServerError, failW.Code, "fn 写入失败必须 500，body=%s", failW.Body.String())
	require.EqualValues(t, 0, countRows3258(fx.db, &models.TechnicianProfile{}, "user_id = ?", failUser.ID),
		"fn 写入失败不得留下 technician_profiles 半态（D-4：先 IAM、后本地）")
	require.EqualValues(t, 0, countRows3258(fx.db, &models.MerchantMember{}, "user_id = ?", failUser.ID))
	require.EqualValues(t, 0, countRows3258(fx.db, &models.SiteMember{}, "user_id = ?", failUser.ID))
	var stillPending models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", failInvite.ID).First(&stillPending).Error)
	require.Equal(t, "pending", stillPending.Status, "失败后邀请必须保持 pending 以便重试")

	// 网点级技师邀请（真实端点）：哨兵错误 → 400/40002，零 IAM 写、零本地行、邀请仍 pending。
	site := seedSite3258(t, fx)
	collector := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "网点技师")
	siteID := site.ID
	siteInvite := models.StaffInvite{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.merchant.OrgID, SiteID: &siteID,
		Kind: "site_member", Role: "repair_technician", Code: "c3258site",
		Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
	}
	require.NoError(t, fx.db.Create(&siteInvite).Error)
	writesBefore := fx.iam.writes()
	siteCtx, siteW := newCtx3258(t, http.MethodPost, "/api/user/accept-invite",
		`{"code":"`+siteInvite.Code+`"}`,
		fx.tenantID, fx.tenantID, "STAFF", collector.IAMSub, nil)
	AcceptInvite(siteCtx)
	writesAfter := fx.iam.writes()
	siteLevelRejected := 0
	if siteW.Code == http.StatusBadRequest && responseCode3258(t, siteW) == 40002 {
		siteLevelRejected = 1
	}
	var siteStillPending models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", siteInvite.ID).First(&siteStillPending).Error)
	require.Equal(t, "pending", siteStillPending.Status)
	siteLocalRows := countRows3258(fx.db, &models.SiteMember{}, "user_id = ?", collector.ID)
	siteTechRows := countRows3258(fx.db, &models.TechnicianProfile{}, "user_id = ?", collector.ID)

	t.Logf("#3258 INVITE_BIND_ROLE_IS_STAFF=%d", bindRoleIsStaff)
	t.Logf("#3258 INVITE_BIND_ORG_IS_MERCHANT=%d", bindOrgIsMerchant)
	t.Logf("#3258 INVITE_FN_CALLS=%d", assignCalls)
	t.Logf("#3258 INVITE_FN_CODE_OK=%d", fnCodeOK)
	t.Logf("#3258 INVITE_SITE_MEMBERS=%d", siteMembers)
	t.Logf("#3258 INVITE_MERCHANT_MEMBERS=%d", merchantMembers)
	t.Logf("#3258 INVITE_TECH_PROFILE_ACTIVE=%d", techActive)
	t.Logf("#3258 INVITE_TECH_PROFILE_ROWS=%d", techProfiles)
	t.Logf("#3258 INVITE_SITE_LEVEL_REJECTED=%d", siteLevelRejected)
	t.Logf("#3258 INVITE_SITE_LEVEL_IAM_CALLS=%d", writesAfter-writesBefore)

	assert.Equal(t, 1, bindRoleIsStaff)
	assert.Equal(t, 1, bindOrgIsMerchant)
	assert.Equal(t, 1, assignCalls)
	assert.Equal(t, 1, fnCodeOK)
	assert.EqualValues(t, 0, siteMembers)
	assert.EqualValues(t, 0, merchantMembers)
	assert.EqualValues(t, 1, techActive)
	assert.EqualValues(t, 1, techProfiles)
	assert.Equal(t, 1, siteLevelRejected)
	assert.Equal(t, 0, writesAfter-writesBefore)
	assert.EqualValues(t, 0, siteLocalRows)
	assert.EqualValues(t, 0, siteTechRows)
}

// TestSiteLevelTechnicianWriteRejected3258 覆盖 R9（5 条网点域入口回归）。
func TestSiteLevelTechnicianWriteRejected3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	site := seedSite3258(t, fx)
	member := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "网点成员")

	type outcome struct {
		name   string
		status int
		code   int
	}
	results := make([]outcome, 0, 5)
	writesBefore := fx.iam.writes()

	// 1) POST /api/sites/:id/members（AddMember）
	c1, w1 := newCtx3258(t, http.MethodPost, "/api/sites/"+site.ID+"/members",
		`{"user_id":"`+member.ID+`","role":"repair_technician"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	c1.Params = gin.Params{{Key: "id", Value: site.ID}}
	(&SiteMemberHandler{}).AddMember(c1)
	results = append(results, outcome{"site_members_add", w1.Code, responseCode3258(t, w1)})

	// 2) PUT /api/sites/:id/members/:uid（UpdateMemberRole）
	c2, w2 := newCtx3258(t, http.MethodPut, "/api/sites/"+site.ID+"/members/"+member.ID,
		`{"role":"repair_technician"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	c2.Params = gin.Params{{Key: "id", Value: site.ID}, {Key: "uid", Value: member.ID}}
	(&SiteMemberHandler{}).UpdateMemberRole(c2)
	results = append(results, outcome{"site_member_role", w2.Code, responseCode3258(t, w2)})

	// 3) POST /api/sites/:id/invites/send（SendStaffInvite）
	c3, w3 := newCtx3258(t, http.MethodPost, "/api/sites/"+site.ID+"/invites/send",
		`{"identifier":"tech3258@example.test","role":"repair_technician"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	c3.Params = gin.Params{{Key: "id", Value: site.ID}}
	SendStaffInvite(c3)
	results = append(results, outcome{"site_invite_send", w3.Code, responseCode3258(t, w3)})

	// 4) 网点级技师邀请接受（真实端点 POST /api/user/accept-invite → 哨兵→ 400/40002）
	siteID := site.ID
	siteInvite := models.StaffInvite{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.merchant.OrgID, SiteID: &siteID,
		Kind: "site_member", Role: "repair_technician", Code: "c3258r9",
		Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
	}
	require.NoError(t, fx.db.Create(&siteInvite).Error)
	c4, w4 := newCtx3258(t, http.MethodPost, "/api/user/accept-invite",
		`{"code":"`+siteInvite.Code+`"}`,
		fx.tenantID, fx.tenantID, "STAFF", member.IAMSub, nil)
	AcceptInvite(c4)
	results = append(results, outcome{"site_invite_accept", w4.Code, responseCode3258(t, w4)})
	var siteInviteAfter models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", siteInvite.ID).First(&siteInviteAfter).Error)
	require.Equal(t, "pending", siteInviteAfter.Status, "网点级技师邀请被拒后必须保持 pending")

	// 5) POST /api/users（user_type=site_staff + role=repair_technician）
	c5, w5 := newCtx3258(t, http.MethodPost, "/api/users",
		`{"username":"u3258r9","name":"网点技师","user_type":"site_staff","site_id":"`+site.ID+`","role":"repair_technician"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	(&UserStaffHandler{}).CreateUser(c5)
	results = append(results, outcome{"site_staff_create", w5.Code, responseCode3258(t, w5)})

	writesAfter := fx.iam.writes()

	rejected := 0
	for _, r := range results {
		if r.status == http.StatusBadRequest && r.code == 40002 {
			rejected++
		} else {
			t.Logf("#3258 detail case=%s status=%d code=%d", r.name, r.status, r.code)
		}
	}
	localRows := countRows3258(fx.db, &models.SiteMember{}, "user_id = ?", member.ID) +
		countRows3258(fx.db, &models.TechnicianProfile{}, "user_id = ?", member.ID)

	t.Logf("#3258 SITE_TECH_CASES=%d", len(results))
	t.Logf("#3258 SITE_TECH_REJECTED_40002=%d", rejected)
	t.Logf("#3258 SITE_TECH_IAM_CALLS=%d", writesAfter-writesBefore)
	t.Logf("#3258 SITE_TECH_LOCAL_ROWS=%d", localRows)

	assert.Equal(t, 5, len(results))
	assert.Equal(t, 5, rejected)
	assert.Equal(t, 0, writesAfter-writesBefore)
	assert.EqualValues(t, 0, localRows)
}
