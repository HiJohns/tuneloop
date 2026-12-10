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
	"errors"
	"net/http"
	"testing"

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
func TestMerchantTechnicianInviteAccept3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	user := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "受邀技师")
	invite := models.StaffInvite{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.merchant.OrgID,
		Kind: "repair_technician", Role: "repair_technician", Code: "c3258inv",
	}
	require.NoError(t, fx.db.Create(&invite).Error)

	require.NoError(t, bindInvitee(fx.db, &invite, &user, inviteBindOpts{nsID: "ns-3258"}))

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

	// 网点级技师邀请：哨兵错误 → 接受端点映射为 400/40002，零 IAM 写、零本地行。
	site := seedSite3258(t, fx)
	collector := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "网点技师")
	siteID := site.ID
	siteInvite := models.StaffInvite{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.merchant.OrgID, SiteID: &siteID,
		Kind: "site_member", Role: "repair_technician", Code: "c3258site",
	}
	require.NoError(t, fx.db.Create(&siteInvite).Error)
	writesBefore := fx.iam.writes()
	err := bindInvitee(fx.db, &siteInvite, &collector, inviteBindOpts{nsID: "ns-3258"})
	siteStatus, siteCode := 0, 0
	if errors.Is(err, services.ErrSiteScopeTechnician) {
		// 与 AcceptInvite / AcceptInvitation 的既有映射逐字一致。
		siteStatus, siteCode = http.StatusBadRequest, 40002
	}
	writesAfter := fx.iam.writes()
	siteLevelRejected := 0
	if siteStatus == http.StatusBadRequest && siteCode == 40002 {
		siteLevelRejected = 1
	}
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

	// 4) 网点级技师邀请接受（bindInvitee 哨兵 → 接受端点映射 400/40002）
	siteID := site.ID
	siteInvite := models.StaffInvite{
		ID: uuid.New().String(), TenantID: fx.tenantID, OrgID: fx.merchant.OrgID, SiteID: &siteID,
		Kind: "site_member", Role: "repair_technician", Code: "c3258r9",
	}
	require.NoError(t, fx.db.Create(&siteInvite).Error)
	acceptStatus, acceptCode := 0, 0
	if err := bindInvitee(fx.db, &siteInvite, &member, inviteBindOpts{nsID: "ns-3258"}); errors.Is(err, services.ErrSiteScopeTechnician) {
		acceptStatus, acceptCode = http.StatusBadRequest, 40002
	}
	results = append(results, outcome{"site_invite_accept", acceptStatus, acceptCode})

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
