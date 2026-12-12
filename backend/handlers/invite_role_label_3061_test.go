package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strconv"
	"strings"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #3061: 邀请角色标签单一出口（inviteRoleLabel 按 kind+role 归一）。
//
// 缺陷形态：`roleLabel` 以 role 值为键，而 InviteToMerchant 写入 role="member"
// （kind="merchant_member"）→ 键缺失后行内兜底 `label = inv.Role` → 用户可见英文
// `member`。平台邀请（kind="platform_staff"，role 被结构性复用为 site_member）则被
// 错标为「网点员工」。
//
// 本文件是 R1 的唯一断言源：所有 token 通过 t.Logf 以 `I3061_TOKEN NAME=value`
// 机器行输出，由 scripts/verify-3061.sh 解析。

// inviteRawCode3061 匹配「纯 ASCII 业务码」——用户可见标签禁止命中。
var inviteRawCode3061 = regexp.MustCompile(`^[a-z][a-z0-9_]*$`)

// inviteNotifRawCode3061 匹配通知正文里残留的角色业务码。
var inviteNotifRawCode3061 = regexp.MustCompile(`\b(site_member|site_admin|merchant_member|merchant_staff|platform_staff|repair_technician|member)\b`)

// i3061Emit 输出一条机器可解析的 token 行。
func i3061Emit(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("I3061_TOKEN %s=%d", name, value)
}

// TestInviteRoleLabel3061 表驱动覆盖 4 个 writer 的全部 kind×role 组合
// （InviteToMerchant / InvitePlatformStaff / ApplySiteMembership / SendStaffInvite）
// 以及空值与未知码兜底。
func TestInviteRoleLabel3061(t *testing.T) {
	cases := []struct {
		kind string
		role string
		want string
		why  string
	}{
		{"merchant_member", "member", "商户成员", "InviteToMerchant 默认邀请（#3061 原始缺陷）"},
		{"merchant_member", "merchant_member", "商户成员", "历史 kind 值直接作为 role"},
		{"merchant_staff", "merchant_staff", "商户员工", "InviteToMerchant 直属员工分支"},
		{"repair_technician", "repair_technician", "维修师傅", "InviteToMerchant 维修师分支"},
		{"platform_staff", "site_member", "平台员工", "InvitePlatformStaff：kind 优先于被复用的结构 role（D2）"},
		{"site_member", "site_member", "网点员工", "ApplySiteMembership / SendStaffInvite 默认"},
		{"site_member", "site_admin", "网点管理员", "ApplySiteMembership 申请网点管理员"},
		{"site_member", "", "网点员工", "role 为空时按 kind 兜底"},
		{"", "site_member", "网点员工", "SendStaffInvite 不写 kind，只有 role"},
		{"", "site_admin", "网点管理员", "SendStaffInvite 指定网点管理员"},
		{"merchant_member", "  member  ", "商户成员", "kind/role 归一（去空白）后仍命中"},
		{"platform_staff", "", "平台员工", "kind 优先且 role 为空"},
		{"", "", "成员", "未知 kind + 未知 role → 中文兜底（禁止空串）"},
		{"totally_unknown", "also_unknown", "成员", "未知码不得回显原值"},
	}

	mismatch := 0
	rawLeak := 0
	for i, tc := range cases {
		got := inviteRoleLabel(tc.kind, tc.role)
		ok := 1
		if got != tc.want {
			ok = 0
			mismatch++
			t.Errorf("case %d (%q,%q): got %q want %q (%s)", i+1, tc.kind, tc.role, got, tc.want, tc.why)
		}
		if inviteRawCode3061.MatchString(got) {
			rawLeak++
			t.Errorf("case %d (%q,%q): label %q leaks a raw business code", i+1, tc.kind, tc.role, got)
		}
		if got == "" {
			t.Errorf("case %d (%q,%q): label is empty (frontend would fall back to invite.role)", i+1, tc.kind, tc.role)
		}
		t.Logf("I3061_TOKEN LABEL_CASE_%s=%d", strconv.Itoa(i+1), ok)
	}

	i3061Emit(t, "LABEL_CASES", len(cases))
	i3061Emit(t, "LABEL_MISMATCH", mismatch)
	i3061Emit(t, "RAW_CODE_LEAK", rawLeak)
	i3061Emit(t, "GO_TEST_DONE", 1)
}

// TestListMyPendingInvitations3061 生产入口断言：
// GET /api/user/invitations/pending 下发的 role_label 必须是中文用户名词。
func TestListMyPendingInvitations3061(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	mySub := uuid.New().String()
	myLocal := uuid.New().String()
	otherLocal := uuid.New().String()
	// 随机标识：共享测试库跨运行不清空，固定值会与历次运行的 identifier 邀请冲突。
	myPhone := "138" + uuid.New().String()[:8]
	myEmail := uuid.New().String()[:8] + "@example.com"

	require.NoError(t, db.Create(&models.User{
		ID: myLocal, IAMSub: mySub, Phone: myPhone, Email: myEmail,
		TenantID: uuid.New().String(), OrgID: uuid.New().String(), Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: otherLocal, IAMSub: uuid.New().String(),
		Phone: "139" + uuid.New().String()[:8], Email: uuid.New().String()[:8] + "@example.com",
		TenantID: uuid.New().String(), OrgID: uuid.New().String(), Status: "active",
	}).Error)

	// 商户 + 网点：网点级条目要解析商户名（site.tenant_id = merchants.org_id）。
	merchantOrg := uuid.New().String()
	merchantID := uuid.New().String()
	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, TenantID: uuid.New().String(), OrgID: merchantOrg,
		Name: "卡丹萨", Code: uuid.New().String()[:12],
		Address: "x", ContactName: "c", ContactPhone: "13800000000",
		Status: "active", AdminUID: uuid.New().String(),
	}).Error)
	siteID := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: merchantOrg, OrgID: uuid.New().String(),
		Name: "西铁营店", Type: "normal", Status: "active",
	}).Error)

	mkVisible := func(kind, role string, site *string, orgID string) models.StaffInvite {
		inv := models.StaffInvite{
			ID: uuid.New().String(), TenantID: uuid.New().String(), OrgID: orgID,
			SiteID: site, Kind: kind, Role: role, Code: uuid.New().String()[:16],
			Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
			InviteeUserID: &myLocal,
		}
		require.NoError(t, db.Create(&inv).Error)
		return inv
	}

	// 5 条可见邀请：覆盖 4 个 writer 的代表组合（#3061 缺陷行置首）。
	invMerchant := mkVisible("merchant_member", "member", nil, merchantOrg)
	invStaff := mkVisible("merchant_staff", "merchant_staff", nil, merchantOrg)
	invRepair := mkVisible("repair_technician", "repair_technician", nil, merchantOrg)
	invPlatform := mkVisible("platform_staff", "site_member", nil, merchantOrg)
	invSite := mkVisible("site_member", "site_member", &siteID, merchantOrg)

	// 2 条不可见：他人 / 已过期。
	other := models.StaffInvite{
		ID: uuid.New().String(), TenantID: uuid.New().String(), OrgID: merchantOrg,
		Kind: "merchant_member", Role: "member", Code: uuid.New().String()[:16],
		Status: "pending", ExpiresAt: time.Now().Add(time.Hour), InviteeUserID: &otherLocal,
	}
	require.NoError(t, db.Create(&other).Error)
	expired := models.StaffInvite{
		ID: uuid.New().String(), TenantID: uuid.New().String(), OrgID: merchantOrg,
		Kind: "merchant_member", Role: "member", Code: uuid.New().String()[:16],
		Status: "pending", ExpiresAt: time.Now().Add(-time.Hour), InviteeUserID: &myLocal,
	}
	require.NoError(t, db.Create(&expired).Error)

	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, mySub)
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.GET("/api/user/invitations/pending", ListMyPendingInvitations)

	req := httptest.NewRequest("GET", "/api/user/invitations/pending", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)

	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)

	// #3087：同商户 5 条可见邀请合并后只展示 4 条岗位条目——商户级 `merchant_member`
	// 作为从属关系被抑制（Owner D1/D2），其 id 仍下发在网点条目的 `group_invite_ids`。
	want := map[string]string{
		invStaff.ID:    "商户员工",
		invRepair.ID:   "维修师傅",
		invPlatform.ID: "平台员工",
		invSite.ID:     "网点员工",
	}

	labelsOK := 1
	rawLeak := 0
	seen := 0
	ids := map[string]bool{}
	groupIDs := map[string]bool{}
	siteRow := map[string]interface{}(nil)
	for _, it := range resp.Data.List {
		id, _ := it["id"].(string)
		label, _ := it["role_label"].(string)
		role, _ := it["role"].(string)
		ids[id] = true
		if invIDs, ok := it["group_invite_ids"].([]interface{}); ok {
			for _, gid := range invIDs {
				if s, ok := gid.(string); ok {
					groupIDs[s] = true
				}
			}
		}
		if id == invSite.ID {
			siteRow = it
		}

		expected, tracked := want[id]
		if !tracked {
			t.Errorf("unexpected invite row %s (only the 4 merged entries may be returned)", id)
			labelsOK = 0
			continue
		}
		seen++
		if label != expected {
			labelsOK = 0
			t.Errorf("invite %s (role=%q): role_label=%q want %q", id, role, label, expected)
		}
		if inviteRawCode3061.MatchString(label) {
			rawLeak++
			t.Errorf("invite %s: role_label %q is a raw business code", id, label)
		}
		if label == role {
			rawLeak++
			t.Errorf("invite %s: role_label equals role (%q) — the #3061 defect", id, role)
		}
		assert.NotContains(t, it, "code", "邀请码不得下发")
	}
	// #3087 F1：行数取实际下发条目数（未合并时必须是 5，才能判红）。
	pendingRows := len(resp.Data.List)
	if seen != len(want) {
		labelsOK = 0
		t.Errorf("visible invite rows: got %d want %d", seen, len(want))
	}

	suppressed := 0
	if !ids[invMerchant.ID] && groupIDs[invMerchant.ID] {
		suppressed = 1
	}
	if suppressed != 1 {
		t.Errorf("merchant_member invite %s must be suppressed from list[].id but kept in group_invite_ids (ids=%v group=%v)",
			invMerchant.ID, ids, groupIDs)
	}
	merchantIDSet := 0
	if siteRow != nil {
		if got, _ := siteRow["merchant_id"].(string); got == merchantID {
			merchantIDSet = 1
		} else {
			t.Errorf("site invite merchant_id=%q want %q", got, merchantID)
		}
	} else {
		t.Errorf("site invite %s missing from list", invSite.ID)
	}

	i3061Emit(t, "PENDING_ROWS", pendingRows)
	i3061Emit(t, "PENDING_LABELS_OK", labelsOK)
	i3061Emit(t, "PENDING_RAW_LEAK", rawLeak)
	i3061Emit(t, "PENDING_MERCHANT_MEMBER_SUPPRESSED", suppressed)
	i3061Emit(t, "PENDING_MERCHANT_ID_SET", merchantIDSet)
	i3061Emit(t, "GO_TEST_DONE", 1)
}

// TestInviteNotificationLabels3061 两处用户可见通知文案的同类缺陷收口：
//   - POST /api/sites/:id/members/apply → invite_application 正文「（角色：…）」
//   - POST /api/sites/:id/invites/send  → staff_invite 正文「（角色：…）」
func TestInviteNotificationLabels3061(t *testing.T) {
	// #3356 / D4：直发邀请（`POST /api/sites/:id/invites/send`）只允许**商户管理员**
	// （`#2934`：tid == oid 且 OWNER/ADMIN）；默认 actor 是 site_admin 口径 → 403。
	// 这里显式构造 merchant-admin，与 #2949 的 2879 夹具同构；site_admin 门控本身
	// 不弱化，由 `TestBindMigration2879_SiteAdminDoor` 反向守卫（403/40301）。
	r, tid, siteID, _ := setupMemberInvite2114With(t, func(tid, _, adminID string) testutil.TestActor {
		return testutil.TestActor{TenantID: tid, OrgID: tid, UserID: adminID, Role: "OWNER"}
	})
	db := database.GetDB()
	r.POST("/api/sites/:id/invites/send", SendStaffInvite)

	postJSON := func(path, body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest("POST", path, bytes.NewBufferString(body))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}

	var latestNotification = func(notifType, userID string) models.Notification {
		var n models.Notification
		require.NoError(t, db.Where("tenant_id = ? AND type = ? AND user_id = ?", tid, notifType, userID).
			Order("created_at DESC").First(&n).Error)
		return n
	}

	// ── 申请通知（发给商户管理员）────────────────────────────────────────────
	applyIdentifier := uuid.New().String()[:8] + "@apply.example.com"
	applyBody := `{"identifier":"` + applyIdentifier + `","role":"site_member","note":"申请加入"}`
	w := postJSON("/api/sites/"+siteID+"/members/apply", applyBody)
	require.Equal(t, http.StatusCreated, w.Code, "apply body: %s", w.Body.String())

	var admin models.User
	require.NoError(t, db.Where("tenant_id = ? AND role = ?", tid, "OWNER").First(&admin).Error)
	applyNotif := latestNotification("invite_application", admin.ID)
	applyOK := 1
	if !strings.Contains(applyNotif.Content, "网点员工") {
		applyOK = 0
		t.Errorf("invite_application content missing 中文标签: %q", applyNotif.Content)
	}
	if inviteNotifRawCode3061.MatchString(applyNotif.Content) {
		applyOK = 0
		t.Errorf("invite_application content leaks a raw role code: %q", applyNotif.Content)
	}

	// ── 发送邀请通知（发给被邀请人）──────────────────────────────────────────
	inviteeID := uuid.New().String()
	inviteePhone := "137" + uuid.New().String()[:8]
	require.NoError(t, db.Create(&models.User{
		ID: inviteeID, IAMSub: uuid.New().String(), Phone: inviteePhone,
		Email:    uuid.New().String()[:8] + "@invitee.example.com",
		TenantID: tid, OrgID: uuid.New().String(), Status: "active",
	}).Error)

	sendBody := `{"identifier":"` + inviteePhone + `","role":"site_member"}`
	w = postJSON("/api/sites/"+siteID+"/invites/send", sendBody)
	require.Equal(t, http.StatusCreated, w.Code, "send body: %s", w.Body.String())

	sendNotif := latestNotification("staff_invite", inviteeID)
	sendOK := 1
	if !strings.Contains(sendNotif.Content, "网点员工") {
		sendOK = 0
		t.Errorf("staff_invite content missing 中文标签: %q", sendNotif.Content)
	}
	if inviteNotifRawCode3061.MatchString(sendNotif.Content) {
		sendOK = 0
		t.Errorf("staff_invite content leaks a raw role code: %q", sendNotif.Content)
	}

	i3061Emit(t, "NOTIF_APPLY_OK", applyOK)
	i3061Emit(t, "NOTIF_SEND_OK", sendOK)
	i3061Emit(t, "GO_TEST_DONE", 1)
}
