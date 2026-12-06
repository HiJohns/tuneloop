package handlers

// #2849 R8：邀请接受侧不再落地网点级技师。
//
// 三条接受路径（accept-invite / invitations/:id/accept / IAM user.activated）对
// 「网点级技师邀请」统一 400 + 40002：邀请保持 pending、不写 site_members、不调用 IAM；
// 商户级技师邀请（site_id IS NULL）仍正常绑定并产生 technician_profiles；
// 依赖故障仍 500（#2228 重试语义不回归）；混合批次里合法的 site_member 邀请照常接受。
//
// 机器可判定 token（scripts/verify-2849.sh r8 逐行过滤成 artifact）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

type inviteMock2849 struct {
	orgBinds   int32
	userWrites int32
	failUsers  int32 // 1 = 用户端点返回 500（模拟 IAM 依赖故障）
}

func newInviteMock2849(t *testing.T) *inviteMock2849 {
	t.Helper()
	m := &inviteMock2849{}
	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "tok-2849", "expires_in": 7200, "token_type": "Bearer"})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost {
			atomic.AddInt32(&m.orgBinds, 1)
		}
		writeJSON(w, map[string]interface{}{"code": 20000, "data": map[string]interface{}{}})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		if atomic.LoadInt32(&m.failUsers) == 1 && r.Method == http.MethodPost {
			w.WriteHeader(http.StatusInternalServerError)
			writeJSON(w, map[string]interface{}{"error": "iam unavailable"})
			return
		}
		if r.Method == http.MethodPost {
			atomic.AddInt32(&m.userWrites, 1)
		}
		writeJSON(w, map[string]interface{}{"code": 20000, "data": map[string]interface{}{"status": "active"}})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if contains2849(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{
				{"id": "tmpl-2849-site-member", "code": "site_member"},
				{"id": "tmpl-2849-site-admin", "code": "site_admin"},
				{"id": "tmpl-2849-tech", "code": "repair_technician"},
			})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "ns-2849"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	return m
}

func contains2849(s, sub string) bool {
	return strings.Contains(s, sub)
}

type inviteFixture2849 struct {
	db       *gorm.DB
	tenantID string
	orgID    string
	siteID   string
	userID   string // 本地 users.id
	iamSub   string
}

func setupInviteFixture2849(t *testing.T) *inviteFixture2849 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	f := &inviteFixture2849{db: db, tenantID: uuid.NewString(), orgID: uuid.NewString()}
	testfixtures.SeedTenantFK(t, db, f.tenantID)
	f.iamSub = uuid.NewString()
	f.userID = uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: f.userID, IAMSub: f.iamSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "invitee2849" + uuid.NewString()[:6], Name: "受邀人", Phone: "13800002849",
		Email: "invitee2849@example.com", Status: "active",
	}).Error)
	f.siteID = uuid.NewString()
	testfixtures.SeedSiteFK(t, db, f.siteID, f.tenantID)
	// 商户级邀请接受路径会按 invite.OrgID 解析 merchants（ensureMerchantInviteRows）。
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), TenantID: f.tenantID, OrgID: f.orgID,
		AdminUID: uuid.NewString(), Name: "卡丹萨", Status: "active",
	}).Error)
	return f
}

// createInvite 直落 pending 邀请；identifier 必填且同 (tenant,site) 内唯一
// （uniq_staff_invites_pending_2114 覆盖 COALESCE(invitee_user_id, invitee_identifier)）。
func (f *inviteFixture2849) createInvite(t *testing.T, role, identifier string, siteLevel bool) models.StaffInvite {
	t.Helper()
	kind := "site_member"
	if !siteLevel && role == "repair_technician" {
		kind = "repair_technician"
	}
	inv := models.StaffInvite{
		ID: uuid.NewString(), TenantID: f.tenantID, OrgID: f.orgID, Kind: kind,
		Role: role, Code: uuid.NewString()[:16], Status: "pending",
		ExpiresAt: time.Now().Add(time.Hour), InviteeIdentifier: identifier,
	}
	if siteLevel {
		siteID := f.siteID
		inv.SiteID = &siteID
	}
	require.NoError(t, f.db.Create(&inv).Error)
	return inv
}

func inviteRouter2849(f *inviteFixture2849) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.iamSub, Role: "USER"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/user/accept-invite", AcceptInvite)
	r.POST("/user/invitations/:id/accept", AcceptInvitation)
	return r
}

func postJSON2849(r *gin.Engine, path string, body interface{}) *httptest.ResponseRecorder {
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func TestTechnicianInviteAcceptance2849(t *testing.T) {
	f := setupInviteFixture2849(t)
	db := f.db
	mock := newInviteMock2849(t)
	r := inviteRouter2849(f)
	mismatch := 0
	record := func(name string, ok bool) {
		tok2849(name, ok)
		if !ok {
			mismatch++
		}
	}

	// --- R8-1 accept-invite：网点级技师邀请 → 400 + 40002 ---
	inv1 := f.createInvite(t, "repair_technician", "13800002849", true)
	w := postJSON2849(r, "/user/accept-invite", map[string]interface{}{"code": inv1.Code})
	record("ACCEPT_INVITE_CODE_TECH_DENY", w.Code == http.StatusBadRequest && codeOf2849(w) == 40002)

	var stored1 models.StaffInvite
	require.NoError(t, db.Where("id = ?", inv1.ID).First(&stored1).Error)
	record("ACCEPT_TECH_INVITE_PENDING", stored1.Status == "pending")

	var n1 int64
	require.NoError(t, db.Model(&models.SiteMember{}).
		Where("site_id = ? AND user_id = ?", f.siteID, f.userID).Count(&n1).Error)
	record("ACCEPT_TECH_NO_SITE_MEMBER", n1 == 0)
	record("ACCEPT_TECH_NO_IAM_BIND", atomic.LoadInt32(&mock.orgBinds) == 0)

	// --- R8-2 invitations/:id/accept：同一拒绝语义 ---
	inv2 := f.createInvite(t, "repair_technician", "invitee2849@example.com", true)
	w = postJSON2849(r, "/user/invitations/"+inv2.ID+"/accept", nil)
	record("ACCEPT_INVITATION_CODE_TECH_DENY", w.Code == http.StatusBadRequest && codeOf2849(w) == 40002)
	var stored2 models.StaffInvite
	require.NoError(t, db.Where("id = ?", inv2.ID).First(&stored2).Error)
	require.Equal(t, "pending", stored2.Status)
	require.EqualValues(t, 0, atomic.LoadInt32(&mock.orgBinds), "拒绝路径不得调用 IAM bind")

	// --- R8-3 商户级技师邀请：仍正常接受（不误拒） ---
	invMerchant := f.createInvite(t, "repair_technician", "merchant-tech2849@example.com", false)
	w = postJSON2849(r, "/user/accept-invite", map[string]interface{}{"code": invMerchant.Code})
	merchantOK := w.Code == http.StatusOK && codeOf2849(w) == 20000
	var profileCount int64
	require.NoError(t, db.Model(&models.TechnicianProfile{}).Where("user_id = ?", f.userID).Count(&profileCount).Error)
	record("ACCEPT_MERCHANT_TECH_ALLOW", merchantOK && profileCount == 1)

	fmt.Printf("R8_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("R8 mismatch=%d", mismatch)
	}
}

// TestTechnicianInviteCallbackMixed2849：
//   - 混合批次：网点级技师邀请 + 网点级 site_member 邀请，回调 400（命中技师）但 site_member 仍被绑定；
//   - 依赖故障（角色模板端点 500）仍 500 —— #2228 重试语义不回归。
func TestTechnicianInviteCallbackMixed2849(t *testing.T) {
	gin.SetMode(gin.TestMode)
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()
	require.NoError(t, testfixtures.AutoMigrateMissingTables(db, []interface{}{
		&models.StaffInvite{}, &models.User{}, &models.SiteMember{}, &models.Site{},
	}))
	require.NoError(t, os.Setenv("IAM_CALLBACK_SECRET", "secret-2849-mixed"))
	defer os.Unsetenv("IAM_CALLBACK_SECRET")

	mock := newInviteMock2849(t)

	tenantID := uuid.NewString()
	orgID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	sub := uuid.NewString()
	localID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: sub, TenantID: tenantID, OrgID: orgID,
		Username: "mixed2849", Name: "混合受邀人", Phone: "13800002949",
		Email: "mixed2849@example.com", Status: "active",
	}).Error)
	siteID := uuid.NewString()
	testfixtures.SeedSiteFK(t, db, siteID, tenantID)

	// 同一 (tenant,site) 的 pending 邀请受唯一索引约束：分别用手机号 / 邮箱两个标识。
	techInv := models.StaffInvite{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID, SiteID: &siteID,
		Role: "repair_technician", Code: uuid.NewString()[:16], Status: "pending",
		ExpiresAt: time.Now().Add(time.Hour), InviteeIdentifier: "13800002949",
	}
	memberInv := models.StaffInvite{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID, SiteID: &siteID,
		Role: "site_member", Code: uuid.NewString()[:16], Status: "pending",
		ExpiresAt: time.Now().Add(time.Hour), InviteeIdentifier: "mixed2849@example.com",
	}
	require.NoError(t, db.Create(&techInv).Error)
	require.NoError(t, db.Create(&memberInv).Error)

	code, body := postIAMCallbackEventID2228(t, "secret-2849-mixed", uuid.New().String(), map[string]interface{}{
		"action":  "user.activated",
		"payload": map[string]interface{}{"user_id": sub},
	})
	tok2849("ACCEPT_IAM_CALLBACK_TECH_DENY", code == http.StatusBadRequest && contains2849(body, `"code":40002`))

	var storedTech, storedMember models.StaffInvite
	require.NoError(t, db.Where("id = ?", techInv.ID).First(&storedTech).Error)
	require.NoError(t, db.Where("id = ?", memberInv.ID).First(&storedMember).Error)
	require.Equal(t, "pending", storedTech.Status, "技师邀请保持 pending")
	require.Equal(t, "accepted", storedMember.Status, "混合批次里的 site_member 邀请必须仍被接受")
	tok2849("ACCEPT_MIXED_BOUND", storedMember.Status == "accepted")

	var n int64
	require.NoError(t, db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", siteID, localID).Count(&n).Error)
	require.EqualValues(t, 1, n, "混合批次只应写入 site_member 一行")

	// --- 依赖故障（角色模板端点 500）→ 回调仍 500（#2228 重试语义） ---
	sub2 := uuid.NewString()
	local2 := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: local2, IAMSub: sub2, TenantID: tenantID, OrgID: orgID,
		Username: "fault2849", Name: "故障受邀人", Phone: "13800002950", Status: "active",
	}).Error)
	inv2 := models.StaffInvite{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID, SiteID: &siteID,
		Role: "site_member", Code: uuid.NewString()[:16], Status: "pending",
		ExpiresAt: time.Now().Add(time.Hour), InviteeIdentifier: "13800002950",
	}
	require.NoError(t, db.Create(&inv2).Error)
	atomic.StoreInt32(&mock.failUsers, 1)
	code2, _ := postIAMCallbackEventID2228(t, "secret-2849-mixed", uuid.New().String(), map[string]interface{}{
		"action":  "user.activated",
		"payload": map[string]interface{}{"user_id": sub2},
	})
	tok2849("ACCEPT_CALLBACK_FAULT_KEEPS_500", code2 == http.StatusInternalServerError)
	atomic.StoreInt32(&mock.failUsers, 0)
}
