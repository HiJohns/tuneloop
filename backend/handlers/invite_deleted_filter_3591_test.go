package handlers

// #3591: 邀请/查找用户按手机号或邮箱查询必须排除软删/注销行
// （deleted_at IS NULL AND status <> 'deleted'），并在多行时确定性取最新 active 账号。
// 本文件是 R1/R2 的唯一断言源：所有 token 通过 t.Logf 以 `NAME=value` 机器行输出，
// 由 scripts/verify-3591.sh 解析。

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func inviteDeletedFixtureUser3591(t *testing.T, db *gorm.DB, tid, org, phone, email, status string, deletedAt *time.Time, createdAt time.Time) models.User {
	t.Helper()
	if createdAt.IsZero() {
		createdAt = time.Now()
	}
	u := models.User{
		ID:        uuid.NewString(),
		IAMSub:    testfixtures.UniqueIAMSub("3591"),
		Username:  "u3591-" + uuid.NewString()[:8],
		Phone:     phone,
		Email:     email,
		TenantID:  tid,
		OrgID:     org,
		Status:    status,
		DeletedAt: deletedAt,
		CreatedAt: createdAt,
	}
	require.NoError(t, db.Create(&u).Error)
	return u
}

func inviteDeletedRandomPhone3591() string {
	return "135" + strings.ReplaceAll(uuid.NewString(), "-", "")[:8]
}

func inviteDeletedRandomEmail3591() string {
	return "u3591-" + uuid.NewString()[:8] + "@example.com"
}

// TestInviteDeletedFilter3591 covers R1: findUserByIdentifier live predicate,
// deleted+active same identifier, deterministic newest ordering, and the
// ApplySiteMembership / InviteToMerchant production entry points.
func TestInviteDeletedFilter3591(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tid := uuid.NewString()
	org := uuid.NewString()
	siteOrg := uuid.NewString()
	siteID := uuid.NewString()
	merchantID := uuid.NewString()
	adminID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tid)

	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, TenantID: tid, OrgID: org, AdminUID: adminID, Name: "商户3591", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tid, OrgID: siteOrg, Name: "网点3591", Type: "normal", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: adminID, IAMSub: adminID, TenantID: tid, OrgID: org, Role: "OWNER", Name: "管理员3591", Status: "active",
	}).Error)

	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.TestActor{TenantID: tid, OrgID: org, UserID: adminID, Role: "OWNER"}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/api/sites/:id/members/apply", ApplySiteMembership)
	r.POST("/api/admin/merchants/:id/invites", InviteToMerchant)

	now := time.Now()

	// 1) deleted-only phone / email → not found.
	deletedPhone := inviteDeletedRandomPhone3591()
	deletedEmail := inviteDeletedRandomEmail3591()
	inviteDeletedFixtureUser3591(t, db, tid, org, deletedPhone, inviteDeletedRandomEmail3591(), "deleted", &now, now.Add(-2*time.Hour))
	inviteDeletedFixtureUser3591(t, db, tid, org, inviteDeletedRandomPhone3591(), deletedEmail, "deleted", &now, now.Add(-2*time.Hour))

	phoneMiss := 0
	if findUserByIdentifier(db, deletedPhone) == nil {
		phoneMiss = 1
	}
	emailMiss := 0
	if findUserByIdentifier(db, deletedEmail) == nil {
		emailMiss = 1
	}
	t.Logf("R1_DELETED_PHONE_MISS=%d", phoneMiss)
	t.Logf("R1_DELETED_EMAIL_MISS=%d", emailMiss)
	if phoneMiss != 1 {
		t.Errorf("deleted-only phone should not resolve, got %+v", findUserByIdentifier(db, deletedPhone))
	}
	if emailMiss != 1 {
		t.Errorf("deleted-only email should not resolve")
	}

	// 2) deleted old + active new share the same identifier (phone and email branches).
	sharedPhone := inviteDeletedRandomPhone3591()
	inviteDeletedFixtureUser3591(t, db, tid, org, sharedPhone, inviteDeletedRandomEmail3591(), "deleted", &now, now.Add(-3*time.Hour))
	activePhoneUser := inviteDeletedFixtureUser3591(t, db, tid, org, sharedPhone, inviteDeletedRandomEmail3591(), "active", nil, now.Add(-1*time.Hour))
	activeWinsPhone := 0
	if got := findUserByIdentifier(db, sharedPhone); got != nil && got.ID == activePhoneUser.ID {
		activeWinsPhone = 1
	}
	t.Logf("R1_ACTIVE_WINS_PHONE=%d", activeWinsPhone)
	if activeWinsPhone != 1 {
		t.Errorf("shared phone should resolve active user %s", activePhoneUser.ID)
	}

	sharedEmail := inviteDeletedRandomEmail3591()
	inviteDeletedFixtureUser3591(t, db, tid, org, inviteDeletedRandomPhone3591(), sharedEmail, "deleted", &now, now.Add(-3*time.Hour))
	activeEmailUser := inviteDeletedFixtureUser3591(t, db, tid, org, inviteDeletedRandomPhone3591(), sharedEmail, "active", nil, now.Add(-1*time.Hour))
	activeWinsEmail := 0
	if got := findUserByIdentifier(db, sharedEmail); got != nil && got.ID == activeEmailUser.ID {
		activeWinsEmail = 1
	}
	t.Logf("R1_ACTIVE_WINS_EMAIL=%d", activeWinsEmail)
	if activeWinsEmail != 1 {
		t.Errorf("shared email should resolve active user %s", activeEmailUser.ID)
	}

	// 3) two active rows with same phone → deterministic newest (created_at DESC).
	dupPhone := inviteDeletedRandomPhone3591()
	inviteDeletedFixtureUser3591(t, db, tid, org, dupPhone, inviteDeletedRandomEmail3591(), "active", nil, now.Add(-2*time.Hour))
	newerActive := inviteDeletedFixtureUser3591(t, db, tid, org, dupPhone, inviteDeletedRandomEmail3591(), "active", nil, now.Add(-1*time.Hour))
	newestWins := 0
	if got := findUserByIdentifier(db, dupPhone); got != nil && got.ID == newerActive.ID {
		newestWins = 1
	}
	t.Logf("R1_NEWEST_ACTIVE_WINS=%d", newestWins)
	if newestWins != 1 {
		t.Errorf("duplicate active phone should resolve newest user %s", newerActive.ID)
	}

	// 4) ApplySiteMembership production entry point: invitee_user_id must be active.ID.
	applyPhone := inviteDeletedRandomPhone3591()
	inviteDeletedFixtureUser3591(t, db, tid, org, applyPhone, inviteDeletedRandomEmail3591(), "deleted", &now, now.Add(-3*time.Hour))
	applyActive := inviteDeletedFixtureUser3591(t, db, tid, org, applyPhone, inviteDeletedRandomEmail3591(), "active", nil, now.Add(-1*time.Hour))
	code, resp := doJSON(t, r, http.MethodPost, "/api/sites/"+siteID+"/members/apply",
		`{"identifier":"`+applyPhone+`","role":"site_member","note":"3591"}`)
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	var applyInv models.StaffInvite
	require.NoError(t, db.Where("tenant_id = ? AND site_id = ? AND invitee_identifier = ?", tid, siteID, applyPhone).
		Order("created_at DESC").First(&applyInv).Error)
	applyLinked := 0
	if applyInv.InviteeUserID != nil && *applyInv.InviteeUserID == applyActive.ID && applyInv.InviteeName == applyActive.Name {
		applyLinked = 1
	}
	t.Logf("R1_APPLY_LINK_ACTIVE=%d", applyLinked)
	if applyLinked != 1 {
		t.Errorf("apply invite invitee_user_id=%v name=%q want active %s/%q (deleted row must not be used)",
			applyInv.InviteeUserID, applyInv.InviteeName, applyActive.ID, applyActive.Name)
	}

	// 5) InviteToMerchant production entry point: invitee_user_id must be active.ID.
	merchantPhone := inviteDeletedRandomPhone3591()
	inviteDeletedFixtureUser3591(t, db, tid, org, merchantPhone, inviteDeletedRandomEmail3591(), "deleted", &now, now.Add(-3*time.Hour))
	merchantActive := inviteDeletedFixtureUser3591(t, db, tid, org, merchantPhone, inviteDeletedRandomEmail3591(), "active", nil, now.Add(-1*time.Hour))
	code, resp = doJSON(t, r, http.MethodPost, "/api/admin/merchants/"+merchantID+"/invites",
		`{"identifier":"`+merchantPhone+`","kind":"merchant_staff"}`)
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	var merchantInv models.StaffInvite
	require.NoError(t, db.Where("tenant_id = ? AND invitee_identifier = ?", tid, merchantPhone).
		Order("created_at DESC").First(&merchantInv).Error)
	merchantLinked := 0
	if merchantInv.InviteeUserID != nil && *merchantInv.InviteeUserID == merchantActive.ID && merchantInv.InviteeName == merchantActive.Name {
		merchantLinked = 1
	}
	t.Logf("R1_MERCHANT_INVITE_LINK_ACTIVE=%d", merchantLinked)
	if merchantLinked != 1 {
		t.Errorf("merchant invite invitee_user_id=%v name=%q want active %s/%q",
			merchantInv.InviteeUserID, merchantInv.InviteeName, merchantActive.ID, merchantActive.Name)
	}
}

// TestSendStaffInviteDeletedFilter3591 covers R2: POST /api/sites/:id/invites/send
// reuses the shared live-user helper and rejects deleted-only identifiers with 404/40404.
func TestSendStaffInviteDeletedFilter3591(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tid := uuid.NewString()
	siteOrg := uuid.NewString()
	siteID := uuid.NewString()
	adminID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tid)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tid, OrgID: siteOrg, Name: "网点3591R2", Type: "normal", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: adminID, IAMSub: adminID, TenantID: tid, OrgID: tid, Role: "OWNER", Name: "商户管理员3591", Status: "active",
	}).Error)

	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.TestActor{TenantID: tid, OrgID: tid, UserID: adminID, Role: "OWNER"}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/api/sites/:id/invites/send", SendStaffInvite)

	postSend := func(identifier string) (int, map[string]interface{}) {
		body, _ := json.Marshal(map[string]string{"identifier": identifier, "role": "site_member"})
		req := httptest.NewRequest(http.MethodPost, "/api/sites/"+siteID+"/invites/send", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		var resp map[string]interface{}
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
		return w.Code, resp
	}

	now := time.Now()

	// 1) deleted old + active new share phone → invite linked to active, notified active.
	sharedPhone := inviteDeletedRandomPhone3591()
	inviteDeletedFixtureUser3591(t, db, tid, siteOrg, sharedPhone, inviteDeletedRandomEmail3591(), "deleted", &now, now.Add(-3*time.Hour))
	activePhoneUser := inviteDeletedFixtureUser3591(t, db, tid, siteOrg, sharedPhone, inviteDeletedRandomEmail3591(), "active", nil, now.Add(-1*time.Hour))
	code, resp := postSend(sharedPhone)
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	phoneInvID := inviteIDFromResp3591(resp)
	require.NotEmpty(t, phoneInvID, "resp=%v", resp)
	var phoneInv models.StaffInvite
	require.NoError(t, db.Where("id = ?", phoneInvID).First(&phoneInv).Error)
	activeLinked := 0
	if phoneInv.InviteeUserID != nil && *phoneInv.InviteeUserID == activePhoneUser.ID {
		activeLinked = 1
	}
	t.Logf("R2_ACTIVE_INVITE_LINKED=%d", activeLinked)
	if activeLinked != 1 {
		t.Errorf("staff invite invitee_user_id=%v want active %s", phoneInv.InviteeUserID, activePhoneUser.ID)
	}
	var activeNotifCount int64
	require.NoError(t, db.Model(&models.Notification{}).
		Where("tenant_id = ? AND type = ? AND user_id = ? AND ref_id = ?", tid, "staff_invite", activePhoneUser.ID, phoneInv.ID).
		Count(&activeNotifCount).Error)
	notifyActive := 0
	if activeNotifCount > 0 {
		notifyActive = 1
	}
	t.Logf("R2_NOTIFY_ACTIVE=%d", notifyActive)
	if notifyActive != 1 {
		t.Errorf("staff invite notification should target active user %s (count=%d)", activePhoneUser.ID, activeNotifCount)
	}

	// 2) deleted old + active new share email → invite linked to active.
	sharedEmail := inviteDeletedRandomEmail3591()
	inviteDeletedFixtureUser3591(t, db, tid, siteOrg, inviteDeletedRandomPhone3591(), sharedEmail, "deleted", &now, now.Add(-3*time.Hour))
	activeEmailUser := inviteDeletedFixtureUser3591(t, db, tid, siteOrg, inviteDeletedRandomPhone3591(), sharedEmail, "active", nil, now.Add(-1*time.Hour))
	code, resp = postSend(sharedEmail)
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	emailInvID := inviteIDFromResp3591(resp)
	require.NotEmpty(t, emailInvID, "resp=%v", resp)
	var emailInv models.StaffInvite
	require.NoError(t, db.Where("id = ?", emailInvID).First(&emailInv).Error)
	emailLinked := 0
	if emailInv.InviteeUserID != nil && *emailInv.InviteeUserID == activeEmailUser.ID {
		emailLinked = 1
	}
	t.Logf("R2_EMAIL_ACTIVE_LINKED=%d", emailLinked)
	if emailLinked != 1 {
		t.Errorf("staff invite (email) invitee_user_id=%v want active %s", emailInv.InviteeUserID, activeEmailUser.ID)
	}

	// 3) deleted-only phone and email → 404 / code=40404 and no invite rows created.
	var invitesBefore int64
	require.NoError(t, db.Model(&models.StaffInvite{}).
		Where("tenant_id = ? AND site_id = ?", tid, siteID).Count(&invitesBefore).Error)

	onlyDeletedPhone := inviteDeletedRandomPhone3591()
	onlyDeletedEmail := inviteDeletedRandomEmail3591()
	inviteDeletedFixtureUser3591(t, db, tid, siteOrg, onlyDeletedPhone, inviteDeletedRandomEmail3591(), "deleted", &now, now.Add(-2*time.Hour))
	inviteDeletedFixtureUser3591(t, db, tid, siteOrg, inviteDeletedRandomPhone3591(), onlyDeletedEmail, "deleted", &now, now.Add(-2*time.Hour))

	codeP, respP := postSend(onlyDeletedPhone)
	codeE, respE := postSend(onlyDeletedEmail)
	only404 := 0
	if codeP == http.StatusNotFound && codeE == http.StatusNotFound &&
		respP["code"] == float64(40404) && respE["code"] == float64(40404) {
		only404 = 1
	}
	t.Logf("R2_DELETED_ONLY_404=%d", only404)
	if only404 != 1 {
		t.Errorf("deleted-only identifiers must return 404/40404, got phone=%d/%v email=%d/%v",
			codeP, respP["code"], codeE, respE["code"])
	}

	var invitesAfter int64
	require.NoError(t, db.Model(&models.StaffInvite{}).
		Where("tenant_id = ? AND site_id = ?", tid, siteID).Count(&invitesAfter).Error)
	noInvite := 0
	if invitesAfter == invitesBefore {
		noInvite = 1
	}
	t.Logf("R2_DELETED_ONLY_NO_INVITE=%d", noInvite)
	if noInvite != 1 {
		t.Errorf("deleted-only identifiers must not create staff_invites rows, before=%d after=%d", invitesBefore, invitesAfter)
	}
}

func inviteIDFromResp3591(resp map[string]interface{}) string {
	data, _ := resp["data"].(map[string]interface{})
	if data == nil {
		return ""
	}
	id, _ := data["invite_id"].(string)
	return id
}
