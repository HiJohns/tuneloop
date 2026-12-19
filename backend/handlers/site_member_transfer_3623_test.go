package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

type transferIAMEvent3623 struct {
	Type string
	Org  string
	Sub  string
	Code string
}

type transferIAMFake3623 struct {
	mu               sync.Mutex
	events           []transferIAMEvent3623
	unbindFailStatus int
	removeFailStatus int
}

func (f *transferIAMFake3623) snapshot() []transferIAMEvent3623 {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]transferIAMEvent3623(nil), f.events...)
}

func (f *transferIAMFake3623) setUnbindFail(status int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.unbindFailStatus = status
}

func newTransferIAMFake3623(t *testing.T) *transferIAMFake3623 {
	t.Helper()
	f := &transferIAMFake3623{}
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		path := r.URL.Path
		switch {
		case strings.HasSuffix(path, "/api/v1/auth/token"):
			writeJSON(w, map[string]interface{}{"access_token": "svc-token-3623", "expires_in": 3600})
			return
		case strings.HasPrefix(path, "/api/v1/organizations/") && strings.HasSuffix(path, "/bind"):
			parts := strings.Split(strings.Trim(path, "/"), "/")
			org, sub := "", ""
			if len(parts) >= 7 {
				org = parts[3]
				sub = parts[5]
			}
			f.mu.Lock()
			f.events = append(f.events, transferIAMEvent3623{Type: "unbind", Org: org, Sub: sub})
			status := f.unbindFailStatus
			f.mu.Unlock()
			if status == 0 {
				status = http.StatusOK
			}
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(status)
			if status == http.StatusOK {
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
			} else if status == http.StatusNotFound {
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 40404, "message": "user not found in organization"})
			} else {
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 50000, "message": "iam failure"})
			}
			return
		case strings.HasPrefix(path, "/api/v1/users/") && strings.Contains(path, "/roles/"):
			parts := strings.Split(strings.Trim(path, "/"), "/")
			sub, code := "", ""
			if len(parts) >= 6 {
				sub = parts[3]
				code = parts[5]
			}
			f.mu.Lock()
			f.events = append(f.events, transferIAMEvent3623{
				Type: "remove_role",
				Sub:  sub,
				Org:  r.URL.Query().Get("org_id"),
				Code: code,
			})
			status := f.removeFailStatus
			f.mu.Unlock()
			if status == 0 {
				status = http.StatusOK
			}
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(status)
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
			return
		case r.Method == http.MethodDelete && strings.HasPrefix(path, "/api/v1/users/"):
			f.mu.Lock()
			f.events = append(f.events, transferIAMEvent3623{Type: "delete_user", Sub: strings.TrimPrefix(path, "/api/v1/users/")})
			f.mu.Unlock()
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		default:
			writeJSON(w, map[string]interface{}{"code": 20000})
		}
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	return f
}

type transferWorld3623 struct {
	db             *gorm.DB
	merchantOrg    string
	merchantTenant string
	merchantID     string
	site1ID        string
	site1Org       string
	site2ID        string
	site2Org       string
	siteAdmin      models.User
	merchantAdmin  models.User
}

func seedTransferWorld3623(t *testing.T, db *gorm.DB) *transferWorld3623 {
	t.Helper()
	w := &transferWorld3623{
		db:             db,
		merchantOrg:    uuid.NewString(),
		merchantTenant: uuid.NewString(),
		merchantID:     uuid.NewString(),
		site1ID:        uuid.NewString(),
		site1Org:       uuid.NewString(),
		site2ID:        uuid.NewString(),
		site2Org:       uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, w.merchantOrg, w.merchantTenant, w.site1Org, w.site2Org)
	otherOwner := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: w.merchantID, TenantID: w.merchantTenant, OrgID: w.merchantOrg,
		Name: "M3623-" + w.merchantID[:8], Code: testfixtures.UniqueCode("m3623"),
		AdminUID: otherOwner, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: w.site1ID, TenantID: w.merchantOrg, OrgID: w.site1Org, Name: "S1-3623", Type: "store", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: w.site2ID, TenantID: w.merchantOrg, OrgID: w.site2Org, Name: "S2-3623", Type: "store", Status: "active",
	}).Error)

	seedUser := func(name, role string) models.User {
		u := models.User{
			ID: uuid.NewString(), IAMSub: uuid.NewString(),
			TenantID: w.merchantOrg, OrgID: w.merchantOrg,
			Username: "u3623_" + uuid.NewString()[:8], Name: name,
			Phone: "139" + uuid.NewString()[:8], Email: uuid.NewString()[:8] + "@example.test",
			Role: role, Status: "active",
		}
		require.NoError(t, db.Create(&u).Error)
		return u
	}
	w.siteAdmin = seedUser("网点管理员A", "site_admin")
	w.merchantAdmin = seedUser("商户管理员", "ADMIN")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", w.merchantAdmin.ID).
		Updates(map[string]interface{}{"role": "OWNER", "tenant_id": w.merchantOrg}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: w.merchantOrg, SiteID: w.site1ID, UserID: w.siteAdmin.ID,
		Role: "site_admin", Roles: []string{"site_admin"}, Status: "active",
	}).Error)
	return w
}

func (w *transferWorld3623) addTarget(t *testing.T, name string, sites ...string) models.User {
	t.Helper()
	u := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(),
		TenantID: w.merchantOrg, OrgID: w.merchantOrg,
		Username: "t3623_" + uuid.NewString()[:8], Name: name,
		Phone: "138" + uuid.NewString()[:8], Email: uuid.NewString()[:8] + "@example.test",
		Role: "site_member", Status: "active",
	}
	require.NoError(t, w.db.Create(&u).Error)
	for _, siteID := range sites {
		w.addMembership(t, u.ID, siteID)
	}
	return u
}

func (w *transferWorld3623) addMembership(t *testing.T, userID, siteID string) {
	t.Helper()
	require.NoError(t, w.db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: w.merchantOrg, SiteID: siteID, UserID: userID,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)
}

func (w *transferWorld3623) siteAdminActor() testutil.TestActor {
	return testutil.TestActor{
		TenantID: w.merchantOrg, OrgID: w.site1Org, UserID: w.siteAdmin.IAMSub, Role: "ADMIN",
		SysPerm: -1, CusPerm: -1,
	}
}

func (w *transferWorld3623) merchantAdminActor() testutil.TestActor {
	return testutil.TestActor{
		TenantID: w.merchantOrg, OrgID: w.merchantOrg, UserID: w.merchantAdmin.IAMSub, Role: "OWNER",
		SysPerm: -1, CusPerm: -1,
	}
}

func transferRouter3623(actor testutil.TestActor) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/sites/:id/members/:uid/transfer-requests", CreateSiteTransferRequest)
	r.DELETE("/sites/:id/members/:uid", (&SiteMemberHandler{}).RemoveMember)
	r.POST("/admin/member-transfer-requests/:id/approve", ApproveTransferRequest)
	r.POST("/admin/member-transfer-requests/:id/reject", RejectTransferRequest)
	r.DELETE("/admin/merchants/:id/members/:uid", (&MerchantMemberHandler{}).RemoveMember)
	return r
}

func transferDo3623(t *testing.T, r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	var reader *bytes.Reader
	if body == "" {
		reader = bytes.NewReader(nil)
	} else {
		reader = bytes.NewReader([]byte(body))
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer tok-3623")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

type transferResp3623 struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    struct {
		RequestID string `json:"request_id"`
		Status    string `json:"status"`
	} `json:"data"`
}

func decodeTransferResp3623(t *testing.T, w *httptest.ResponseRecorder) transferResp3623 {
	t.Helper()
	var resp transferResp3623
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return resp
}

func submitTransfer3623(t *testing.T, w *transferWorld3623, siteID, userID string) string {
	t.Helper()
	r := transferRouter3623(w.siteAdminActor())
	resp := transferDo3623(t, r, http.MethodPost, "/sites/"+siteID+"/members/"+userID+"/transfer-requests", "{}")
	require.Equal(t, http.StatusCreated, resp.Code, resp.Body.String())
	body := decodeTransferResp3623(t, resp)
	require.Equal(t, 20100, body.Code, resp.Body.String())
	require.NotEmpty(t, body.Data.RequestID)
	return body.Data.RequestID
}

func auditDetails3623(t *testing.T, db *gorm.DB, action, resourceID string) (models.AuditLog, map[string]interface{}) {
	t.Helper()
	var row models.AuditLog
	require.NoError(t, db.Session(&gorm.Session{NewDB: true}).
		Where("action = ? AND resource_id = ?", action, resourceID).
		Order("created_at DESC").First(&row).Error)
	details := map[string]interface{}{}
	if row.Details != nil {
		require.NoError(t, json.Unmarshal([]byte(*row.Details), &details))
	}
	return row, details
}

func toInt3623(v bool) int {
	if v {
		return 1
	}
	return 0
}

func toInt64Match3623(v bool) int {
	return toInt3623(v)
}

func TestSiteTransfer3623_RequestValidation(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	iam := newTransferIAMFake3623(t)
	w := seedTransferWorld3623(t, db)
	target := w.addTarget(t, "普通成员U", w.site1ID)

	rAdmin := transferRouter3623(w.siteAdminActor())
	resp := transferDo3623(t, rAdmin, http.MethodPost, "/sites/"+w.site1ID+"/members/"+target.ID+"/transfer-requests", "{}")
	createOK := resp.Code == http.StatusCreated
	respBody := decodeTransferResp3623(t, resp)
	createOK = createOK && respBody.Code == 20100 && respBody.Data.Status == "pending"

	var reqCount int64
	db.Model(&models.SiteMemberTransferRequest{}).Where("site_id = ? AND user_id = ?", w.site1ID, target.ID).Count(&reqCount)
	var memberCount, iamWritesBefore int64
	db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", w.site1ID, target.ID).Count(&memberCount)
	userAfter := models.User{}
	require.NoError(t, db.Where("id = ?", target.ID).First(&userAfter).Error)
	eventsAfterCreate := iam.snapshot()
	noSideEffect := reqCount == 1 && memberCount == 1 && userAfter.DeletedAt == nil && len(eventsAfterCreate) == 0
	auditRequested, _ := auditDetails3623(t, db, transferAuditRequested, respBody.Data.RequestID)
	auditOK := auditRequested.Action == transferAuditRequested
	var notifAdmin, notifTarget int64
	db.Model(&models.Notification{}).Where("type = ? AND user_id = ?", "member_transfer_application", w.merchantAdmin.ID).Count(&notifAdmin)
	db.Model(&models.Notification{}).Where("type = ? AND user_id = ?", "member_transfer_requested", target.ID).Count(&notifTarget)
	notifOK := notifAdmin >= 1 && notifTarget >= 1

	// duplicate
	respDup := transferDo3623(t, rAdmin, http.MethodPost, "/sites/"+w.site1ID+"/members/"+target.ID+"/transfer-requests", "{}")
	dupBody := decodeTransferResp3623(t, respDup)
	var reqCountAfterDup int64
	db.Model(&models.SiteMemberTransferRequest{}).Where("site_id = ? AND user_id = ?", w.site1ID, target.ID).Count(&reqCountAfterDup)
	dupOK := respDup.Code == http.StatusConflict && dupBody.Code == 40900 && reqCountAfterDup == 1

	// cross site: S1 admin submits for a member only in S2
	targetS2 := w.addTarget(t, "S2成员", w.site2ID)
	respCross := transferDo3623(t, rAdmin, http.MethodPost, "/sites/"+w.site2ID+"/members/"+targetS2.ID+"/transfer-requests", "{}")
	crossBody := decodeTransferResp3623(t, respCross)
	var crossCount int64
	db.Model(&models.SiteMemberTransferRequest{}).Where("site_id = ? AND user_id = ?", w.site2ID, targetS2.ID).Count(&crossCount)
	crossOK := respCross.Code == http.StatusForbidden && crossBody.Code == 40303 && crossCount == 0

	// non-member
	nonMember := w.addTarget(t, "非成员")
	respNon := transferDo3623(t, rAdmin, http.MethodPost, "/sites/"+w.site1ID+"/members/"+nonMember.ID+"/transfer-requests", "{}")
	nonBody := decodeTransferResp3623(t, respNon)
	var nonCount int64
	db.Model(&models.SiteMemberTransferRequest{}).Where("site_id = ? AND user_id = ?", w.site1ID, nonMember.ID).Count(&nonCount)
	nonMemberOK := respNon.Code == http.StatusNotFound && nonBody.Code == 40400 && nonCount == 0

	// merchant_admin cannot submit
	rMerchant := transferRouter3623(w.merchantAdminActor())
	respNonAdmin := transferDo3623(t, rMerchant, http.MethodPost, "/sites/"+w.site1ID+"/members/"+target.ID+"/transfer-requests", "{}")
	nonAdminBody := decodeTransferResp3623(t, respNonAdmin)
	var nonAdminCount int64
	db.Model(&models.SiteMemberTransferRequest{}).Where("site_id = ?", w.site1ID).Count(&nonAdminCount)
	nonAdminOK := respNonAdmin.Code == http.StatusForbidden && nonAdminBody.Code == 40301 && nonAdminCount == 1

	// site_admin direct DELETE blocked
	eventsBeforeDelete := len(iam.snapshot())
	respDel := transferDo3623(t, rAdmin, http.MethodDelete, "/sites/"+w.site1ID+"/members/"+target.ID, "")
	delBody := decodeTransferResp3623(t, respDel)
	var memberAfterDelete int64
	db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", w.site1ID, target.ID).Count(&memberAfterDelete)
	eventsAfterDelete := len(iam.snapshot())
	directBlocked := respDel.Code == http.StatusForbidden && delBody.Code == 40301 &&
		memberAfterDelete == 1 && eventsAfterDelete == eventsBeforeDelete
	_ = iamWritesBefore
	iamWritesBefore = 0

	t.Logf("T3623_CREATE_OK=%d", toInt3623(createOK))
	t.Logf("T3623_CREATE_NO_SIDE_EFFECT=%d", toInt3623(noSideEffect))
	t.Logf("T3623_CREATE_DUPLICATE_409=%d", toInt3623(dupOK))
	t.Logf("T3623_CREATE_CROSS_SITE_403=%d", toInt3623(crossOK))
	t.Logf("T3623_CREATE_NONMEMBER_404=%d", toInt3623(nonMemberOK))
	t.Logf("T3623_CREATE_NON_SITE_ADMIN_403=%d", toInt3623(nonAdminOK))
	t.Logf("T3623_DIRECT_REMOVE_BLOCKED=%d", toInt3623(directBlocked))

	assert.True(t, createOK, "create request failed: %s", resp.Body.String())
	assert.True(t, noSideEffect, "request submission must have no side effects")
	assert.True(t, auditOK, "SITE_MEMBER_TRANSFER_REQUESTED audit missing")
	assert.True(t, notifOK, "notifications missing admin=%d target=%d", notifAdmin, notifTarget)
	assert.True(t, dupOK, "duplicate request must 409/40900")
	assert.True(t, crossOK, "cross-site request must 403/40303")
	assert.True(t, nonMemberOK, "non-member request must 404/40400")
	assert.True(t, nonAdminOK, "merchant_admin submission must 403/40301")
	assert.True(t, directBlocked, "site_admin direct DELETE must 403/40301 with no side effects")
	_ = iamWritesBefore
}

func TestSiteTransfer3623_ApproveMultiAndReject(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	iam := newTransferIAMFake3623(t)
	w := seedTransferWorld3623(t, db)
	target := w.addTarget(t, "多身份U", w.site1ID, w.site2ID)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: w.merchantOrg, MerchantID: w.merchantID, UserID: target.ID,
		Role: "merchant_staff", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: target.ID, TenantID: w.merchantOrg, Status: "active",
	}).Error)

	reqID := submitTransfer3623(t, w, w.site1ID, target.ID)
	rMerchant := transferRouter3623(w.merchantAdminActor())
	resp := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+reqID+"/approve", "{}")
	respBody := decodeTransferResp3623(t, resp)
	events := iam.snapshot()

	unbindOrgs := []string{}
	unbindCount := 0
	removeRoleCount := 0
	badUnbind := false
	for _, ev := range events {
		if ev.Type == "unbind" {
			unbindCount++
			unbindOrgs = append(unbindOrgs, ev.Org)
			if ev.Org != w.site1Org || ev.Sub != target.IAMSub {
				badUnbind = true
			}
		}
		if ev.Type == "remove_role" {
			removeRoleCount++
		}
	}
	approveOK := resp.Code == http.StatusOK && respBody.Code == 20000

	var s1Rows, s2Rows, merchantRows, techActive int64
	db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", w.site1ID, target.ID).Count(&s1Rows)
	db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", w.site2ID, target.ID).Count(&s2Rows)
	db.Model(&models.MerchantMember{}).Where("merchant_id = ? AND user_id = ?", w.merchantID, target.ID).Count(&merchantRows)
	db.Model(&models.TechnicianProfile{}).Where("user_id = ? AND status = ?", target.ID, "active").Count(&techActive)
	onlySiteUnbound := unbindCount == 1 && !badUnbind && s1Rows == 0
	otherKept := s2Rows == 1 && merchantRows == 1 && techActive == 1
	noTechRevoke := removeRoleCount == 0

	var req models.SiteMemberTransferRequest
	require.NoError(t, db.Where("id = ?", reqID).First(&req).Error)
	reqApproved := req.Status == "approved" && ptrText3623(req.DecisionScope) == "site_only" && ptrText3623(req.IdentityResult) == "multi"
	_, details := auditDetails3623(t, db, transferAuditApproved, target.ID)
	unbindScope, _ := details["unbind_scope"].([]interface{})
	auditComplete := details["request_id"] == reqID &&
		details["operator_id"] != nil && details["operator_id"] != "" &&
		details["identity_result"] == "multi" && len(unbindScope) == 1 && unbindScope[0] == w.site1Org

	var notifApplicant, notifTarget int64
	db.Model(&models.Notification{}).Where("type = ? AND user_id = ?", "member_transfer_approved", w.siteAdmin.ID).Count(&notifApplicant)
	db.Model(&models.Notification{}).Where("type = ? AND user_id = ?", "member_transfer_approved", target.ID).Count(&notifTarget)
	notifyOK := notifApplicant >= 1 && notifTarget >= 1

	// Reject branch (independent target).
	rejTarget := w.addTarget(t, "拒绝目标", w.site1ID)
	rejReqID := submitTransfer3623(t, w, w.site1ID, rejTarget.ID)
	eventsBeforeReject := len(iam.snapshot())
	respRej := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+rejReqID+"/reject", `{"reason":"业务调整"}`)
	rejBody := decodeTransferResp3623(t, respRej)
	eventsAfterReject := len(iam.snapshot())
	var rejReq models.SiteMemberTransferRequest
	require.NoError(t, db.Where("id = ?", rejReqID).First(&rejReq).Error)
	var rejRows int64
	db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", w.site1ID, rejTarget.ID).Count(&rejRows)
	rejectNoSideEffect := respRej.Code == http.StatusOK && rejBody.Code == 20000 &&
		rejReq.Status == "rejected" && rejReq.RejectReason == "业务调整" &&
		eventsAfterReject == eventsBeforeReject && rejRows == 1
	_, rejDetails := auditDetails3623(t, db, transferAuditRejected, rejReqID)
	var rejNotifApplicant int64
	db.Model(&models.Notification{}).Where("type = ? AND user_id = ?", "member_transfer_rejected", w.siteAdmin.ID).Count(&rejNotifApplicant)
	rejectAuditNotify := rejDetails["request_id"] == rejReqID && rejNotifApplicant >= 1

	t.Logf("T3623_MULTI_APPROVE_OK=%d", toInt3623(approveOK && reqApproved))
	t.Logf("T3623_MULTI_ONLY_SITE_UNBOUND=%d", toInt3623(onlySiteUnbound))
	t.Logf("T3623_MULTI_OTHER_IDENTITIES_KEPT=%d", toInt3623(otherKept))
	t.Logf("T3623_MULTI_NO_TECH_REVOKE=%d", toInt3623(noTechRevoke))
	t.Logf("T3623_MULTI_AUDIT_COMPLETE=%d", toInt3623(auditComplete))
	t.Logf("T3623_MULTI_NOTIFY=%d", toInt3623(notifyOK))
	t.Logf("T3623_REJECT_NO_SIDE_EFFECT=%d", toInt3623(rejectNoSideEffect))
	t.Logf("T3623_REJECT_AUDIT_NOTIFY=%d", toInt3623(rejectAuditNotify))

	assert.True(t, approveOK, "approve response: %s", resp.Body.String())
	assert.True(t, reqApproved, "request state: %+v", req)
	assert.True(t, onlySiteUnbound, "unbind orgs=%v bad=%v s1=%d", unbindOrgs, badUnbind, s1Rows)
	assert.True(t, otherKept, "s2=%d merchant=%d tech=%d", s2Rows, merchantRows, techActive)
	assert.True(t, noTechRevoke, "multi approval must not revoke technician capability")
	assert.True(t, auditComplete, "audit details=%v", details)
	assert.True(t, notifyOK, "approval notifications applicant=%d target=%d", notifApplicant, notifTarget)
	assert.True(t, rejectNoSideEffect, "reject side effect: %s req=%+v", respRej.Body.String(), rejReq)
	assert.True(t, rejectAuditNotify, "reject audit/notify details=%v notif=%d", rejDetails, rejNotifApplicant)
}

func TestSiteTransfer3623_ApproveSingle(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	iam := newTransferIAMFake3623(t)
	w := seedTransferWorld3623(t, db)
	target := w.addTarget(t, "单身份U", w.site1ID)

	reqID := submitTransfer3623(t, w, w.site1ID, target.ID)
	rMerchant := transferRouter3623(w.merchantAdminActor())
	resp := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+reqID+"/approve", "{}")
	respBody := decodeTransferResp3623(t, resp)
	events := iam.snapshot()

	orgCount := map[string]int{}
	deleteUserCalls := 0
	for _, ev := range events {
		switch ev.Type {
		case "unbind":
			orgCount[ev.Org]++
		case "delete_user":
			deleteUserCalls++
		}
	}
	unbindScope := orgCount[w.merchantOrg] == 1 && orgCount[w.site1Org] == 1 && len(orgCount) == 2
	approveOK := resp.Code == http.StatusOK && respBody.Code == 20000

	var req models.SiteMemberTransferRequest
	require.NoError(t, db.Where("id = ?", reqID).First(&req).Error)
	requestApproved := req.Status == "approved" && ptrText3623(req.DecisionScope) == "merchant_dismiss" && ptrText3623(req.IdentityResult) == "single"

	var siteRows, merchantRows int64
	db.Model(&models.SiteMember{}).Where("user_id = ? AND tenant_id = ?", target.ID, w.merchantOrg).Count(&siteRows)
	db.Model(&models.MerchantMember{}).Where("user_id = ? AND tenant_id = ?", target.ID, w.merchantOrg).Count(&merchantRows)
	localCleaned := siteRows == 0 && merchantRows == 0

	var userAfter models.User
	require.NoError(t, db.Session(&gorm.Session{NewDB: true}).Where("id = ?", target.ID).First(&userAfter).Error)
	userPreserved := userAfter.DeletedAt == nil && userAfter.Status == "active" && userAfter.Role == "USER" && deleteUserCalls == 0

	auditRow, details := auditDetails3623(t, db, transferAuditOffboard, target.ID)
	scopeRaw, _ := details["unbind_scope"].([]interface{})
	scopeSet := map[string]bool{}
	for _, v := range scopeRaw {
		if s, ok := v.(string); ok {
			scopeSet[s] = true
		}
	}
	auditComplete := auditRow.Action == transferAuditOffboard &&
		details["source"] == "site_transfer_request" &&
		details["request_id"] == reqID &&
		details["operator_id"] != nil && details["operator_id"] != "" &&
		details["identity_result"] == "single" &&
		scopeSet[w.merchantOrg] && scopeSet[w.site1Org] &&
		details["local_removed"] != nil

	t.Logf("T3623_SINGLE_APPROVE_OK=%d", toInt3623(approveOK && requestApproved))
	t.Logf("T3623_SINGLE_UNBIND_SCOPE=%d", toInt3623(unbindScope))
	t.Logf("T3623_SINGLE_LOCAL_CLEANED=%d", toInt3623(localCleaned))
	t.Logf("T3623_SINGLE_USER_PRESERVED=%d", toInt3623(userPreserved))
	t.Logf("T3623_SINGLE_AUDIT_COMPLETE=%d", toInt3623(auditComplete))
	t.Logf("T3623_SINGLE_REQUEST_APPROVED=%d", toInt3623(requestApproved))

	assert.True(t, approveOK, "approve response: %s", resp.Body.String())
	assert.True(t, requestApproved, "request: %+v", req)
	assert.True(t, unbindScope, "org counts=%v", orgCount)
	assert.True(t, localCleaned, "site=%d merchant=%d", siteRows, merchantRows)
	assert.True(t, userPreserved, "user after=%+v deleteUser=%d", userAfter, deleteUserCalls)
	assert.True(t, auditComplete, "audit details=%v", details)
}

func TestSiteTransfer3623_ApprovalGuardsAndFailures(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	iam := newTransferIAMFake3623(t)
	w := seedTransferWorld3623(t, db)
	rAdmin := transferRouter3623(w.siteAdminActor())
	rMerchant := transferRouter3623(w.merchantAdminActor())

	// ① single -> add S2 before approval -> multi (only S1 unbound).
	t1 := w.addTarget(t, "先单后多", w.site1ID)
	req1 := submitTransfer3623(t, w, w.site1ID, t1.ID)
	w.addMembership(t, t1.ID, w.site2ID)
	eventsBefore1 := len(iam.snapshot())
	resp1 := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+req1+"/approve", "{}")
	events1 := iam.snapshot()[eventsBefore1:]
	s2Row := int64(0)
	db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", w.site2ID, t1.ID).Count(&s2Row)
	onlyS1 := len(events1) == 1 && events1[0].Type == "unbind" && events1[0].Org == w.site1Org && s2Row == 1
	reevalMulti := resp1.Code == http.StatusOK && onlyS1

	// ② multi -> delete S2 before approval -> single (merchant org + S1 unbound).
	t2 := w.addTarget(t, "先多后单", w.site1ID, w.site2ID)
	req2 := submitTransfer3623(t, w, w.site1ID, t2.ID)
	require.NoError(t, db.Where("site_id = ? AND user_id = ?", w.site2ID, t2.ID).Delete(&models.SiteMember{}).Error)
	eventsBefore2 := len(iam.snapshot())
	resp2 := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+req2+"/approve", "{}")
	events2 := iam.snapshot()[eventsBefore2:]
	orgs2 := map[string]int{}
	for _, ev := range events2 {
		if ev.Type == "unbind" {
			orgs2[ev.Org]++
		}
	}
	reevalSingle := resp2.Code == http.StatusOK && orgs2[w.merchantOrg] == 1 && orgs2[w.site1Org] == 1 && len(orgs2) == 2

	// ③ target removed from S1 before approval -> 409/40910, zero IAM, request stays pending.
	t3 := w.addTarget(t, "过期成员", w.site1ID)
	req3 := submitTransfer3623(t, w, w.site1ID, t3.ID)
	require.NoError(t, db.Where("site_id = ? AND user_id = ?", w.site1ID, t3.ID).Delete(&models.SiteMember{}).Error)
	eventsBefore3 := len(iam.snapshot())
	resp3 := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+req3+"/approve", "{}")
	body3 := decodeTransferResp3623(t, resp3)
	var req3Row models.SiteMemberTransferRequest
	require.NoError(t, db.Where("id = ?", req3).First(&req3Row).Error)
	staleOK := resp3.Code == http.StatusConflict && body3.Code == 40910 &&
		len(iam.snapshot()) == eventsBefore3 && req3Row.Status == "pending"

	// ④ self approval blocked.
	t4 := w.addTarget(t, "自批目标", w.site1ID)
	req4 := submitTransfer3623(t, w, w.site1ID, t4.ID)
	require.NoError(t, db.Model(&models.SiteMemberTransferRequest{}).Where("id = ?", req4).
		Update("requested_by", w.merchantAdmin.ID).Error)
	eventsBefore4 := len(iam.snapshot())
	resp4 := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+req4+"/approve", "{}")
	body4 := decodeTransferResp3623(t, resp4)
	var req4Row models.SiteMemberTransferRequest
	require.NoError(t, db.Where("id = ?", req4).First(&req4Row).Error)
	selfOK := resp4.Code == http.StatusForbidden && body4.Code == 40303 &&
		len(iam.snapshot()) == eventsBefore4 && req4Row.Status == "pending"

	// ⑤ cross-merchant approval blocked.
	merchantBOrg := uuid.NewString()
	merchantBTenant := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, merchantBOrg, merchantBTenant)
	merchantB := models.Merchant{
		ID: uuid.NewString(), TenantID: merchantBTenant, OrgID: merchantBOrg,
		Name: "MB3623", Code: testfixtures.UniqueCode("mb3623"), AdminUID: uuid.NewString(), Status: "active",
	}
	require.NoError(t, db.Create(&merchantB).Error)
	adminB := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(),
		TenantID: merchantBOrg, OrgID: merchantBOrg, Username: "ab3623_" + uuid.NewString()[:8],
		Name: "商户B管理员", Role: "OWNER", Status: "active",
	}
	require.NoError(t, db.Create(&adminB).Error)
	actorB := testutil.TestActor{TenantID: merchantBOrg, OrgID: merchantBOrg, UserID: adminB.IAMSub, Role: "OWNER", SysPerm: -1, CusPerm: -1}
	rB := transferRouter3623(actorB)
	eventsBefore5 := len(iam.snapshot())
	resp5 := transferDo3623(t, rB, http.MethodPost, "/admin/member-transfer-requests/"+req4+"/approve", "{}")
	body5 := decodeTransferResp3623(t, resp5)
	crossOK := resp5.Code == http.StatusForbidden && body5.Code == 40303 &&
		len(iam.snapshot()) == eventsBefore5 && len(iam.snapshot()) == eventsBefore5

	// ⑥ IAM unbind 500 -> explicit failure, no half-state; ⑦ then retry with 404 -> idempotent success.
	t6 := w.addTarget(t, "IAM失败目标", w.site1ID)
	req6 := submitTransfer3623(t, w, w.site1ID, t6.ID)
	iam.setUnbindFail(http.StatusInternalServerError)
	resp6 := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+req6+"/approve", "{}")
	body6 := decodeTransferResp3623(t, resp6)
	var req6Row models.SiteMemberTransferRequest
	require.NoError(t, db.Where("id = ?", req6).First(&req6Row).Error)
	var member6 int64
	db.Model(&models.SiteMember{}).Where("site_id = ? AND user_id = ?", w.site1ID, t6.ID).Count(&member6)
	var successAudit6 int64
	db.Model(&models.AuditLog{}).Where("action IN ? AND resource_id = ?",
		[]string{transferAuditApproved, transferAuditOffboard}, t6.ID).Count(&successAudit6)
	iamFail := resp6.Code == http.StatusBadGateway && body6.Code == 50000 &&
		strings.Contains(body6.Message, "解除成员关系失败")
	noHalfState := member6 == 1 && req6Row.Status == "pending" && successAudit6 == 0

	iam.setUnbindFail(http.StatusNotFound)
	resp7 := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+req6+"/approve", "{}")
	body7 := decodeTransferResp3623(t, resp7)
	var req6After models.SiteMemberTransferRequest
	require.NoError(t, db.Where("id = ?", req6).First(&req6After).Error)
	var member7, userExists7 int64
	db.Model(&models.SiteMember{}).Where("user_id = ? AND tenant_id = ?", t6.ID, w.merchantOrg).Count(&member7)
	db.Model(&models.User{}).Where("id = ?", t6.ID).Count(&userExists7)
	idempotentOK := resp7.Code == http.StatusOK && body7.Code == 20000 &&
		req6After.Status == "approved" && member7 == 0 && userExists7 == 1
	iam.setUnbindFail(0)

	t.Logf("T3623_REEVAL_TO_MULTI=%d", toInt3623(reevalMulti))
	t.Logf("T3623_REEVAL_TO_SINGLE=%d", toInt3623(reevalSingle))
	t.Logf("T3623_STALE_MEMBER_409=%d", toInt3623(staleOK))
	t.Logf("T3623_SELF_APPROVAL_403=%d", toInt3623(selfOK))
	t.Logf("T3623_CROSS_MERCHANT_403=%d", toInt3623(crossOK))
	t.Logf("T3623_IAM_FAIL_500=%d", toInt3623(iamFail))
	t.Logf("T3623_IAM_FAIL_NO_HALF_STATE=%d", toInt3623(noHalfState))
	t.Logf("T3623_UNBIND_404_IDEMPOTENT=%d", toInt3623(idempotentOK))

	assert.True(t, reevalMulti, "single->multi: %s events=%+v s2=%d", resp1.Body.String(), events1, s2Row)
	assert.True(t, reevalSingle, "multi->single: %s orgs=%v", resp2.Body.String(), orgs2)
	assert.True(t, staleOK, "stale member: %s req=%+v", resp3.Body.String(), req3Row)
	assert.True(t, selfOK, "self approval: %s req=%+v", resp4.Body.String(), req4Row)
	assert.True(t, crossOK, "cross merchant: %s", resp5.Body.String())
	assert.True(t, iamFail, "IAM 500 must map to 502/50000: %s status=%d", resp6.Body.String(), resp6.Code)
	assert.True(t, noHalfState, "IAM failure half-state member=%d req=%+v audit=%d", member6, req6Row, successAudit6)
	assert.True(t, idempotentOK, "404 idempotent retry: %s req=%+v member=%d user=%d", resp7.Body.String(), req6After, member7, userExists7)
	_ = rAdmin
}

func TestMerchantRemoveCascade3623(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	iam := newTransferIAMFake3623(t)
	w := seedTransferWorld3623(t, db)
	target := w.addTarget(t, "商户开除目标", w.site1ID, w.site2ID)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: w.merchantOrg, MerchantID: w.merchantID, UserID: target.ID,
		Role: "merchant_staff", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: target.ID, TenantID: w.merchantOrg, Status: "active",
	}).Error)

	rMerchant := transferRouter3623(w.merchantAdminActor())
	resp := transferDo3623(t, rMerchant, http.MethodDelete, "/admin/merchants/"+w.merchantID+"/members/"+target.ID, "")
	events := iam.snapshot()

	removeRoleIdx, firstUnbindIdx := -1, -1
	orgCount := map[string]int{}
	removeRoleOK := false
	for i, ev := range events {
		if ev.Type == "remove_role" {
			if removeRoleIdx < 0 {
				removeRoleIdx = i
			}
			if ev.Code == services.RoleRepairTechnician && ev.Org == w.merchantOrg && ev.Sub == target.IAMSub {
				removeRoleOK = true
			}
		}
		if ev.Type == "unbind" {
			if firstUnbindIdx < 0 {
				firstUnbindIdx = i
			}
			orgCount[ev.Org]++
		}
	}
	cascade := orgCount[w.merchantOrg] == 1 && orgCount[w.site1Org] == 1 && orgCount[w.site2Org] == 1 && len(orgCount) == 3
	techOK := removeRoleOK && removeRoleIdx >= 0 && firstUnbindIdx >= 0 && removeRoleIdx < firstUnbindIdx

	var siteRows, merchantRows, techActive int64
	db.Model(&models.SiteMember{}).Where("user_id = ? AND tenant_id = ?", target.ID, w.merchantOrg).Count(&siteRows)
	db.Model(&models.MerchantMember{}).Where("user_id = ? AND merchant_id = ?", target.ID, w.merchantID).Count(&merchantRows)
	db.Model(&models.TechnicianProfile{}).Where("user_id = ? AND tenant_id = ? AND status = ?", target.ID, w.merchantOrg, "active").Count(&techActive)
	localCleaned := siteRows == 0 && merchantRows == 0 && techActive == 0

	var userAfter models.User
	require.NoError(t, db.Session(&gorm.Session{NewDB: true}).Where("id = ?", target.ID).First(&userAfter).Error)
	userPreserved := userAfter.DeletedAt == nil && userAfter.Status == "active" && userAfter.Role == "USER"

	_, details := auditDetails3623(t, db, transferAuditOffboard, target.ID)
	scopeRaw, _ := details["unbind_scope"].([]interface{})
	scopeSet := map[string]bool{}
	for _, v := range scopeRaw {
		if s, ok := v.(string); ok {
			scopeSet[s] = true
		}
	}
	auditOK := details["source"] == "merchant_member_remove" &&
		scopeSet[w.merchantOrg] && scopeSet[w.site1Org] && scopeSet[w.site2Org]

	t.Logf("T3623_MERCHANT_REMOVE_CASCADE=%d", toInt3623(resp.Code == http.StatusOK && cascade && localCleaned))
	t.Logf("T3623_MERCHANT_REMOVE_TECH=%d", toInt3623(techOK))
	t.Logf("T3623_MERCHANT_REMOVE_USER_PRESERVED=%d", toInt3623(userPreserved))

	assert.Equal(t, http.StatusOK, resp.Code, resp.Body.String())
	assert.True(t, cascade, "unbind org counts=%v events=%+v", orgCount, events)
	assert.True(t, localCleaned, "site=%d merchant=%d tech=%d", siteRows, merchantRows, techActive)
	assert.True(t, techOK, "RemoveFunctionalRole must precede first unbind: %+v", events)
	assert.True(t, userPreserved, "users must stay active USER: %+v", userAfter)
	assert.True(t, auditOK, "OFFBOARD audit details=%v", details)
	_ = toInt64Match3623
}
