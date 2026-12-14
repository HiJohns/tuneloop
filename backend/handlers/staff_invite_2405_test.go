package handlers

// #2405：邀请接受按 kind 落本地行（merchant_staff/repair_technician）且幂等。

import (
	"errors"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func setupInvite2405(t *testing.T) (db *gorm.DB, tenantID, orgID string, merchant models.Merchant, invites []models.StaffInvite) {
	t.Helper()
	db = testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID = uuid.New().String()
	orgID = uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID, orgID)
	merchant = models.Merchant{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, AdminUID: uuid.New().String(), Name: "M2405-" + orgID[:8], Status: "active"}
	require.NoError(t, db.Create(&merchant).Error)

	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2405", "expires_in": 7200})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, []interface{}{})
	})
	// #3258：技师邀请接受走「服务身份写功能角色」（POST /api/v1/users/{id}/roles）。
	// 旧实现用 role_template_id 契约（该端点不存在），此处补上真实的角色端点。
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	return db, tenantID, orgID, merchant, nil
}

func inviteUser2405(t *testing.T, db *gorm.DB, tenantID, orgID string) *models.User {
	t.Helper()
	u := &models.User{ID: uuid.New().String(), IAMSub: uuid.New().String(), TenantID: orgID, OrgID: orgID, Username: "u2405_" + uuid.New().String()[:8], Name: "受邀", Status: "active"}
	require.NoError(t, db.Create(u).Error)
	return u
}

func TestAcceptInviteMerchantStaff_2405(t *testing.T) {
	db, tenantID, orgID, merchant, _ := setupInvite2405(t)
	u := inviteUser2405(t, db, tenantID, orgID)
	invite := models.StaffInvite{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, Kind: "merchant_staff", Role: "merchant_staff", Code: "c2405a"}
	require.NoError(t, db.Create(&invite).Error)

	require.NoError(t, bindInvitee(db, &invite, u, inviteBindOpts{}))
	var mm models.MerchantMember
	require.NoError(t, db.Where("user_id = ?", u.ID).First(&mm).Error)
	assert.Equal(t, merchant.ID, mm.MerchantID)
	assert.Equal(t, "merchant_staff", mm.Role)
	assert.Equal(t, "active", mm.Status)
}

func TestAcceptInviteTechnician_2405(t *testing.T) {
	db, tenantID, orgID, _, _ := setupInvite2405(t)
	u := inviteUser2405(t, db, tenantID, orgID)
	invite := models.StaffInvite{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, Kind: "repair_technician", Role: "repair_technician", Code: "c2405b"}
	require.NoError(t, db.Create(&invite).Error)

	require.NoError(t, bindInvitee(db, &invite, u, inviteBindOpts{}))
	// #3258 D-3：技师**不写** merchant_members（技师不必然是员工）。
	var mm int64
	require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", u.ID).Count(&mm).Error)
	assert.EqualValues(t, 0, mm, "技师邀请不得落员工行（docs/spec/permissions.md:254）")
	var tp models.TechnicianProfile
	require.NoError(t, db.Where("user_id = ?", u.ID).First(&tp).Error)
	assert.Equal(t, "active", tp.Status)
	assert.Equal(t, orgID, tp.TenantID)
}

func TestAcceptInviteIdempotent_2405(t *testing.T) {
	db, tenantID, orgID, _, _ := setupInvite2405(t)
	u := inviteUser2405(t, db, tenantID, orgID)
	invite := models.StaffInvite{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, Kind: "repair_technician", Role: "repair_technician", Code: "c2405c"}
	require.NoError(t, db.Create(&invite).Error)

	require.NoError(t, bindInvitee(db, &invite, u, inviteBindOpts{}))
	require.NoError(t, bindInvitee(db, &invite, u, inviteBindOpts{}))

	var mmCount, tpCount int64
	require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", u.ID).Count(&mmCount).Error)
	require.NoError(t, db.Model(&models.TechnicianProfile{}).Where("user_id = ?", u.ID).Count(&tpCount).Error)
	// #3258：目标态不存在员工行，幂等由 technician_profiles 承担。
	assert.EqualValues(t, 0, mmCount)
	assert.EqualValues(t, 1, tpCount)
}

func TestAcceptInviteSiteRegression_2405(t *testing.T) {
	db, tenantID, orgID, _, _ := setupInvite2405(t)
	site := models.Site{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, Name: "S2405"}
	require.NoError(t, db.Create(&site).Error)
	u := inviteUser2405(t, db, tenantID, orgID)
	siteID := site.ID
	invite := models.StaffInvite{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, SiteID: &siteID, Kind: "site_member", Role: "site_member", Code: "c2405d"}
	require.NoError(t, db.Create(&invite).Error)

	require.NoError(t, bindInvitee(db, &invite, u, inviteBindOpts{}))
	var sm models.SiteMember
	require.NoError(t, db.Where("user_id = ? AND site_id = ?", u.ID, site.ID).First(&sm).Error)
	assert.Equal(t, "site_member", sm.Role)
}

// TestAcceptInviteCrossMerchant_2405 #3233 F1（语义翻转）：旧期望「跨商户受邀
// 新增第二个商户的成员行」与新口径（一个账号不得跨商户持 active 身份）相反。
// 现期望：`bindInvitee` 返回 `ErrCrossMerchantIdentity`，商户 B 的行不变、商户 A
// 的行 **0**、IAM bind **0**（守卫早于任何 IAM 调用）。
func TestAcceptInviteCrossMerchant_2405(t *testing.T) {
	db, tenantID, orgID, _, _ := setupInvite2405(t)
	u := inviteUser2405(t, db, tenantID, orgID)

	// 用户已是商户 B 的成员（不同 tenant/merchant）
	tenantB := uuid.New().String()
	orgB := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantB, orgB)
	merchantB := models.Merchant{ID: uuid.New().String(), TenantID: tenantB, OrgID: orgB, AdminUID: uuid.New().String(), Name: "B2405", Status: "active"}
	require.NoError(t, db.Create(&merchantB).Error)
	require.NoError(t, db.Create(&models.MerchantMember{ID: uuid.New().String(), TenantID: orgB, MerchantID: merchantB.ID, UserID: u.ID, Role: "site_member", Status: "active"}).Error)

	stub := newIAM3139(t, allBindsOK3139)
	invite := models.StaffInvite{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, Kind: "merchant_staff", Role: "merchant_staff", Code: "c2405e"}
	require.NoError(t, db.Create(&invite).Error)
	err := bindInvitee(db, &invite, u, inviteBindOpts{})

	var rows []models.MerchantMember
	require.NoError(t, db.Where("user_id = ?", u.ID).Find(&rows).Error)
	var merchantARows int64
	require.NoError(t, db.Model(&models.MerchantMember{}).
		Where("user_id = ? AND merchant_id = ?", u.ID, inviteMerchantID(t, db, orgID)).Count(&merchantARows).Error)

	require.Error(t, err, "跨商户受邀必须被拒绝")
	assert.True(t, errors.Is(err, ErrCrossMerchantIdentity), "必须是跨商户哨兵错误，实际=%v", err)
	assert.Len(t, rows, 1, "不得新增商户 A 的成员行（商户 B 的行保持）")
	assert.Equal(t, merchantB.ID, rows[0].MerchantID, "保留的必须是商户 B 的行")
	assert.EqualValues(t, 0, merchantARows, "商户 A 的行必须为 0")
	assert.Equal(t, 0, stub.bindCount(), "守卫必须早于任何 IAM bind")
}

// TestAcceptInviteCrossTenantTechnician_2405 #3233 F2（语义翻转）：旧期望「跨商户
// 技师邀请新增第二个商户的 technician_profiles 行」与新口径相反。现期望：返回
// `ErrCrossMerchantIdentity`、`technician_profiles` 增量 **0**、IAM bind **0**。
func TestAcceptInviteCrossTenantTechnician_2405(t *testing.T) {
	db, tenantID, orgID, _, _ := setupInvite2405(t)
	u := inviteUser2405(t, db, tenantID, orgID)

	tenantB := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantB)
	require.NoError(t, db.Create(&models.TechnicianProfile{ID: uuid.New().String(), UserID: u.ID, TenantID: tenantB, Status: "active"}).Error)

	stub := newIAM3139(t, allBindsOK3139)
	invite := models.StaffInvite{ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, Kind: "repair_technician", Role: "repair_technician", Code: "c2405f"}
	require.NoError(t, db.Create(&invite).Error)
	err := bindInvitee(db, &invite, u, inviteBindOpts{})

	var profiles []models.TechnicianProfile
	require.NoError(t, db.Where("user_id = ?", u.ID).Find(&profiles).Error)

	require.Error(t, err, "跨商户技师邀请必须被拒绝")
	assert.True(t, errors.Is(err, ErrCrossMerchantIdentity), "必须是跨商户哨兵错误，实际=%v", err)
	assert.Len(t, profiles, 1, "不得新增商户 A 的技师档案")
	assert.Equal(t, tenantB, profiles[0].TenantID, "保留的必须是商户 B 的档案")
	// #3258：跨租户技师邀请同样不得落员工行。
	var mmCount int64
	require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", u.ID).Count(&mmCount).Error)
	assert.EqualValues(t, 0, mmCount)
	assert.Equal(t, 0, stub.bindCount(), "守卫必须早于任何 IAM bind")
}

func inviteMerchantID(t *testing.T, db *gorm.DB, orgID string) string {
	t.Helper()
	var m models.Merchant
	require.NoError(t, db.Where("org_id = ?", orgID).First(&m).Error)
	return m.ID
}
