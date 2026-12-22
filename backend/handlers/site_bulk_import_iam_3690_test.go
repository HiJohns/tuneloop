package handlers

// #3690：批量导入网点 IAM-first（商户锚 + 用户 token/operator + IAM 返回 org_id +
// IAM 失败行级拒绝 + 本地失败补偿 + dry-run 无副作用）。

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type fakeOrgReq3690 struct {
	Name        string
	ParentID    string
	OperatorID  string
	NamespaceID string
	Address     string
	CallbackURL string
	Auth        string
}

type fakeIAMImport3690 struct {
	srv              *httptest.Server
	mu               sync.Mutex
	expectedToken    string
	expectedOperator string
	rootOrg          string
	alive            map[string]bool
	orgIDByName      map[string]string
	reqs             []fakeOrgReq3690
	createAttempts   int
	failByName       map[string]int
	deleteCalls      int
	deletePaths      []string
	deleteAuths      []string
	deleteFailStatus int
}

func newFakeIAMImport3690(t *testing.T, rootOrg, expectedToken, expectedOperator string) *fakeIAMImport3690 {
	t.Helper()
	f := &fakeIAMImport3690{
		expectedToken:    expectedToken,
		expectedOperator: expectedOperator,
		rootOrg:          rootOrg,
		alive:            map[string]bool{},
		orgIDByName:      map[string]string{},
		failByName:       map[string]int{},
	}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/auth/token"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "svc-token-3690", "expires_in": 3600, "token_type": "Bearer",
			})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			var body struct {
				Name        string `json:"name"`
				ParentID    string `json:"parent_id"`
				OperatorID  string `json:"operator_id"`
				NamespaceID string `json:"namespace_id"`
				Address     string `json:"address"`
				CallbackURL string `json:"callback_url"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			auth := r.Header.Get("Authorization")
			f.mu.Lock()
			f.createAttempts++
			f.reqs = append(f.reqs, fakeOrgReq3690{
				Name: body.Name, ParentID: body.ParentID, OperatorID: body.OperatorID,
				NamespaceID: body.NamespaceID, Address: body.Address, CallbackURL: body.CallbackURL, Auth: auth,
			})
			parentAlive := body.ParentID != "" && (body.ParentID == f.rootOrg || f.alive[body.ParentID])
			failStatus := f.failByName[body.Name]
			expToken, expOperator := f.expectedToken, f.expectedOperator
			f.mu.Unlock()
			if !parentAlive {
				w.WriteHeader(http.StatusBadRequest)
				_ = json.NewEncoder(w).Encode(map[string]interface{}{
					"error": "organization kind tenant requires exactly one owner; provide admin_info.username and admin_info.email",
				})
				return
			}
			if auth != "Bearer "+expToken || body.OperatorID != expOperator {
				w.WriteHeader(http.StatusForbidden)
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"error": "access denied"})
				return
			}
			if failStatus != 0 {
				w.WriteHeader(failStatus)
				bodyErr := "bad request"
				if failStatus == http.StatusForbidden {
					bodyErr = "access denied"
				} else if failStatus == http.StatusConflict {
					bodyErr = "organization name already exists"
				}
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"error": bodyErr})
				return
			}
			id := uuid.NewString()
			f.mu.Lock()
			f.alive[id] = true
			f.orgIDByName[body.Name] = id
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"org_id": id})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-3690"})
		case r.Method == http.MethodDelete && strings.Contains(r.URL.Path, "/organizations/"):
			orgID := r.URL.Path[strings.LastIndex(r.URL.Path, "/")+1:]
			auth := r.Header.Get("Authorization")
			f.mu.Lock()
			f.deleteCalls++
			f.deletePaths = append(f.deletePaths, r.URL.Path)
			f.deleteAuths = append(f.deleteAuths, auth)
			failStatus := f.deleteFailStatus
			f.mu.Unlock()
			if failStatus != 0 {
				w.WriteHeader(failStatus)
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"error": "internal error"})
				return
			}
			f.mu.Lock()
			_, existed := f.alive[orgID]
			if existed {
				delete(f.alive, orgID)
			}
			f.mu.Unlock()
			if !existed {
				w.WriteHeader(http.StatusNotFound)
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"error": "organization not found"})
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
		default:
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
		}
	}))
	t.Cleanup(f.srv.Close)
	services.SetIAMInternalURLForTesting(f.srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return f
}

func (f *fakeIAMImport3690) setFail(name string, status int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.failByName[name] = status
}

func (f *fakeIAMImport3690) setDeleteFail(status int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.deleteFailStatus = status
}

func (f *fakeIAMImport3690) orgIDFor(name string) string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.orgIDByName[name]
}

func (f *fakeIAMImport3690) aliveCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.alive)
}

func (f *fakeIAMImport3690) snapshot() (attempts int, reqs []fakeOrgReq3690, deleteCalls int, deletePaths, deleteAuths []string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.createAttempts, append([]fakeOrgReq3690(nil), f.reqs...),
		f.deleteCalls, append([]string(nil), f.deletePaths...), append([]string(nil), f.deleteAuths...)
}

func seedBulkImportMerchant3690(t *testing.T, db *gorm.DB) (sharedTenant, merchantOrg string) {
	t.Helper()
	sharedTenant = uuid.NewString()
	merchantOrg = uuid.NewString()
	testfixtures.SeedTenantFK(t, db, sharedTenant, merchantOrg)
	merchant := models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("M3690"),
		TenantID: sharedTenant, OrgID: merchantOrg, Name: "商户3690",
		Address: "北京市海淀区", ContactName: "商户联系人", ContactPhone: "13800000000",
		Status: "active", AdminUID: uuid.NewString(),
	}
	require.NoError(t, db.Create(&merchant).Error)
	return sharedTenant, merchantOrg
}

func newBulkImportRouter3690(sharedTenant, merchantOrg, operatorID, userToken string, h *BulkImportHandler) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	actor := testutil.TestActor{
		TenantID: sharedTenant, OrgID: merchantOrg, UserID: operatorID, Role: "OWNER",
	}
	r.Use(func(c *gin.Context) {
		ctx := context.WithValue(actor.InjectContext(c.Request.Context()), middleware.ContextKeyNamespaceID, "ns-3690")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.POST("/api/admin/bulk-import/organizations", h.ImportOrganizations)
	return r
}

type bulkImportResp3690 struct {
	Code    int                       `json:"code"`
	Message string                    `json:"message"`
	Data    services.BulkImportResult `json:"data"`
}

func postBulkImport3690(t *testing.T, r *gin.Engine, userToken, csvText string, dryRun bool) (int, bulkImportResp3690) {
	t.Helper()
	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	fw, err := mw.CreateFormFile("file", "sites.csv")
	require.NoError(t, err)
	_, err = fw.Write([]byte(csvText))
	require.NoError(t, err)
	require.NoError(t, mw.Close())

	url := "/api/admin/bulk-import/organizations"
	if dryRun {
		url += "?dry_run=true"
	}
	req := httptest.NewRequest(http.MethodPost, url, &buf)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	req.Header.Set("Authorization", "Bearer "+userToken)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp bulkImportResp3690
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

func emit3690(name string, v int) {
	fmt.Printf("%s=%d\n", name, v)
}

func detailByKey3690(res *services.BulkImportResult) map[string]services.BulkImportDetail {
	out := map[string]services.BulkImportDetail{}
	for _, d := range res.Details {
		out[d.Key] = d
	}
	return out
}

func installSiteCreateFailure3690(t *testing.T, db *gorm.DB, targetName string) *int32 {
	t.Helper()
	var hits int32
	cbName := "fail_sites_create_3690_" + uuid.NewString()[:8]
	require.NoError(t, db.Callback().Create().Before("gorm:create").Register(cbName, func(tx *gorm.DB) {
		table := tx.Statement.Table
		if tx.Statement.Schema != nil && tx.Statement.Schema.Table != "" {
			table = tx.Statement.Schema.Table
		}
		if table != "sites" {
			return
		}
		site, ok := tx.Statement.Dest.(*models.Site)
		if !ok || site.Name != targetName {
			return
		}
		atomic.AddInt32(&hits, 1)
		_ = tx.AddError(errors.New("injected local site create failure 3690"))
	}))
	t.Cleanup(func() {
		_ = db.Callback().Create().Remove(cbName)
		require.EqualValues(t, 1, atomic.LoadInt32(&hits), "fixture: sites Create failure callback must hit exactly once")
	})
	return &hits
}

func TestBulkImportOrgs_IAMFirst_3690(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3690")
	t.Setenv("EXTERNAL_WEB_URL", "https://example.test")

	sharedTenant, merchantOrg := seedBulkImportMerchant3690(t, db)
	const operatorID = "operator-3690"
	const userToken = "user-token-3690"
	fakeIAM := newFakeIAMImport3690(t, merchantOrg, userToken, operatorID)
	iam := services.NewIAMClient()
	r := newBulkImportRouter3690(sharedTenant, merchantOrg, operatorID, userToken, NewBulkImportHandler(iam, nil))

	suffix := uuid.NewString()[:8]
	topName := "顶层网点-3690-" + suffix
	childName := "子网点-3690-" + suffix
	csvText := "name,type,parent_name,address,phone\n" +
		topName + ",direct,-,北京市海淀区1号,010-10000001\n" +
		childName + ",direct," + topName + ",北京市海淀区2号,010-10000002\n"

	dryCode, dryResp := postBulkImport3690(t, r, userToken, csvText, true)
	dryAttempts, _, _, _, _ := fakeIAM.snapshot()
	var dryDBRows int64
	require.NoError(t, db.Model(&models.Site{}).Where("tenant_id = ?", merchantOrg).Count(&dryDBRows).Error)
	dryActions := map[string]string{}
	for _, d := range dryResp.Data.Details {
		dryActions[d.Key] = d.Action
	}

	realCode, realResp := postBulkImport3690(t, r, userToken, csvText, false)
	_, reqs, _, _, _ := fakeIAM.snapshot()

	var topSite, childSite models.Site
	topErr := db.Where("tenant_id = ? AND name = ?", merchantOrg, topName).First(&topSite).Error
	childErr := db.Where("tenant_id = ? AND name = ?", merchantOrg, childName).First(&childSite).Error
	var realDBRows int64
	require.NoError(t, db.Model(&models.Site{}).Where("tenant_id = ?", merchantOrg).Count(&realDBRows).Error)

	orgIDsFromIAM := 0
	tenantAnchorOK := 1
	if topErr == nil && topSite.OrgID == fakeIAM.orgIDFor(topName) && fakeIAM.orgIDFor(topName) != "" {
		orgIDsFromIAM++
	}
	if childErr == nil && childSite.OrgID == fakeIAM.orgIDFor(childName) && fakeIAM.orgIDFor(childName) != "" {
		orgIDsFromIAM++
	}
	if topErr != nil || topSite.TenantID != merchantOrg {
		tenantAnchorOK = 0
	}
	if childErr != nil || childSite.TenantID != merchantOrg {
		tenantAnchorOK = 0
	}

	reqByName := map[string]fakeOrgReq3690{}
	for _, req := range reqs {
		reqByName[req.Name] = req
	}
	topReq, topReqOK := reqByName[topName]
	childReq, childReqOK := reqByName[childName]
	topParentOK := 1
	if !topReqOK || topReq.ParentID != merchantOrg || topErr != nil || topSite.ParentID != nil {
		topParentOK = 0
	}
	childParentOK := 1
	if !childReqOK || childErr != nil || childSite.ParentID == nil || childSite.ParentID.String() != topSite.ID ||
		topErr != nil || childReq.ParentID != topSite.OrgID {
		childParentOK = 0
	}
	userTokenOK := 1
	operatorOK := 1
	if len(reqs) != 2 {
		userTokenOK = 0
		operatorOK = 0
	}
	for _, req := range reqs {
		if req.Auth != "Bearer "+userToken {
			userTokenOK = 0
		}
		if req.OperatorID != operatorID {
			operatorOK = 0
		}
	}
	matches := 1
	if len(dryActions) != len(realResp.Data.Details) {
		matches = 0
	}
	for _, d := range realResp.Data.Details {
		if dryActions[d.Key] != d.Action {
			matches = 0
		}
	}
	dryCreateCalls := dryAttempts

	emit3690("BULK_IAM_HTTP", realCode)
	emit3690("BULK_IAM_DRYRUN_HTTP", dryCode)
	emit3690("BULK_IAM_DRYRUN_CREATED", dryResp.Data.Summary.Created)
	emit3690("BULK_IAM_DRYRUN_FAILED", dryResp.Data.Summary.Failed)
	emit3690("BULK_IAM_DRYRUN_DB_ROWS", int(dryDBRows))
	emit3690("BULK_IAM_DRYRUN_CREATE_CALLS", dryCreateCalls)
	emit3690("BULK_IAM_DRYRUN_MATCHES_RUN", matches)
	emit3690("BULK_IAM_CREATED", realResp.Data.Summary.Created)
	emit3690("BULK_IAM_FAILED", realResp.Data.Summary.Failed)
	emit3690("BULK_IAM_DB_ROWS", int(realDBRows))
	emit3690("BULK_IAM_ORG_ID_FROM_IAM", orgIDsFromIAM)
	emit3690("BULK_IAM_TOP_PARENT_ANCHOR_OK", topParentOK)
	emit3690("BULK_IAM_CHILD_PARENT_ORG_OK", childParentOK)
	emit3690("BULK_IAM_USER_TOKEN_OK", userTokenOK)
	emit3690("BULK_IAM_OPERATOR_ID_OK", operatorOK)
	emit3690("BULK_IAM_SITE_TENANT_ANCHOR_OK", tenantAnchorOK)

	require.Equal(t, http.StatusOK, dryCode, "%+v", dryResp)
	require.Equal(t, http.StatusOK, realCode, "%+v", realResp)
	require.Equal(t, 20000, realResp.Code)
	require.Equal(t, 2, realResp.Data.Summary.Created)
	require.Equal(t, 0, realResp.Data.Summary.Failed)
	require.EqualValues(t, 2, realDBRows)
	require.Equal(t, 2, orgIDsFromIAM)
	require.Equal(t, 1, topParentOK)
	require.Equal(t, 1, childParentOK)
	require.Equal(t, 1, userTokenOK)
	require.Equal(t, 1, operatorOK)
	require.Equal(t, 1, tenantAnchorOK)
}

func TestBulkImportOrgs_IAMFailure_3690(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3690")

	sharedTenant, merchantOrg := seedBulkImportMerchant3690(t, db)
	const operatorID = "operator-3690"
	const userToken = "user-token-3690"
	fakeIAM := newFakeIAMImport3690(t, merchantOrg, userToken, operatorID)
	iam := services.NewIAMClient()
	r := newBulkImportRouter3690(sharedTenant, merchantOrg, operatorID, userToken, NewBulkImportHandler(iam, nil))

	suffix := uuid.NewString()[:8]
	fail400 := "fail-400-" + suffix
	fail403 := "fail-403-" + suffix
	fail409 := "fail-409-" + suffix
	okRow := "ok-row-" + suffix
	fakeIAM.setFail(fail400, http.StatusBadRequest)
	fakeIAM.setFail(fail403, http.StatusForbidden)
	fakeIAM.setFail(fail409, http.StatusConflict)
	csvText := "name,type,parent_name,address,phone\n" +
		fail400 + ",direct,-,北京市海淀区1号,010-1\n" +
		fail403 + ",direct,-,北京市海淀区2号,010-2\n" +
		fail409 + ",direct,-,北京市海淀区3号,010-3\n" +
		okRow + ",direct,-,北京市海淀区4号,010-4\n"

	code, resp := postBulkImport3690(t, r, userToken, csvText, false)
	attempts, _, _, _, _ := fakeIAM.snapshot()
	details := detailByKey3690(&resp.Data)

	var dbRows int64
	require.NoError(t, db.Model(&models.Site{}).Where("tenant_id = ?", merchantOrg).Count(&dbRows).Error)
	var rejectedDBRows int64
	require.NoError(t, db.Model(&models.Site{}).
		Where("tenant_id = ? AND name IN ?", merchantOrg, []string{fail400, fail403, fail409}).
		Count(&rejectedDBRows).Error)

	actionOK := 1
	reasonNonEmpty := 1
	for _, name := range []string{fail400, fail403, fail409} {
		d, ok := details[name]
		if !ok || d.Action != "failed" {
			actionOK = 0
		}
		if !ok || strings.TrimSpace(d.Reason) == "" {
			reasonNonEmpty = 0
		}
	}
	if d, ok := details[okRow]; !ok || d.Action != "created" {
		actionOK = 0
	}
	if d, ok := details[fail409]; ok && !strings.Contains(d.Reason, "该商户下已存在同名网点") {
		reasonNonEmpty = 0
	}
	if d, ok := details[fail403]; ok && !strings.Contains(d.Reason, "权限不足：当前账号无权在该商户下创建网点") {
		reasonNonEmpty = 0
	}

	var okSite models.Site
	okErr := db.Where("tenant_id = ? AND name = ?", merchantOrg, okRow).First(&okSite).Error
	okOrgIDFromIAM := 0
	if okErr == nil && okSite.OrgID == fakeIAM.orgIDFor(okRow) && fakeIAM.orgIDFor(okRow) != "" {
		okOrgIDFromIAM = 1
	}

	emit3690("BULK_IAMFAIL_HTTP", code)
	emit3690("BULK_IAMFAIL_TOTAL", resp.Data.Summary.Total)
	emit3690("BULK_IAMFAIL_CREATED", resp.Data.Summary.Created)
	emit3690("BULK_IAMFAIL_FAILED", resp.Data.Summary.Failed)
	emit3690("BULK_IAMFAIL_DB_ROWS", int(dbRows))
	emit3690("BULK_IAMFAIL_REJECTED_DB_ROWS", int(rejectedDBRows))
	emit3690("BULK_IAMFAIL_DETAIL_ACTION_OK", actionOK)
	emit3690("BULK_IAMFAIL_REASON_NONEMPTY", reasonNonEmpty)
	emit3690("BULK_IAMFAIL_CREATE_ATTEMPTS", attempts)
	emit3690("BULK_IAMFAIL_OK_ORG_ID_FROM_IAM", okOrgIDFromIAM)

	require.Equal(t, http.StatusOK, code, "%+v", resp)
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, 4, resp.Data.Summary.Total)
	require.Equal(t, 1, resp.Data.Summary.Created)
	require.Equal(t, 3, resp.Data.Summary.Failed)
	require.EqualValues(t, 1, dbRows)
	require.EqualValues(t, 0, rejectedDBRows)
	require.Equal(t, 1, actionOK)
	require.Equal(t, 1, reasonNonEmpty)
	require.Equal(t, 4, attempts)
	require.Equal(t, 1, okOrgIDFromIAM)
}

func TestBulkImportOrgs_LocalFailureCompensation_3690(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3690")

	sharedTenant, merchantOrg := seedBulkImportMerchant3690(t, db)
	const operatorID = "operator-3690"
	const userToken = "user-token-3690"
	suffix := uuid.NewString()[:8]

	t.Run("compensation succeeds", func(t *testing.T) {
		fakeIAM := newFakeIAMImport3690(t, merchantOrg, userToken, operatorID)
		iam := services.NewIAMClient()
		r := newBulkImportRouter3690(sharedTenant, merchantOrg, operatorID, userToken, NewBulkImportHandler(iam, nil))
		name := "comp-ok-" + suffix
		_ = installSiteCreateFailure3690(t, db, name)
		csvText := "name,type,parent_name,address,phone\n" + name + ",direct,-,北京市海淀区1号,010-1\n"

		var logBuf strings.Builder
		origOut := log.Writer()
		log.SetOutput(&logBuf)
		code, resp := postBulkImport3690(t, r, userToken, csvText, false)
		log.SetOutput(origOut)

		_, _, deleteCalls, deletePaths, deleteAuths := fakeIAM.snapshot()
		var dbRows int64
		require.NoError(t, db.Model(&models.Site{}).Where("tenant_id = ? AND name = ?", merchantOrg, name).Count(&dbRows).Error)
		createdOrgID := fakeIAM.orgIDFor(name)
		deletePathOK := 0
		if deleteCalls == 1 && len(deletePaths) == 1 && len(deleteAuths) == 1 &&
			deletePaths[0] == "/api/v1/organizations/"+createdOrgID &&
			deleteAuths[0] == "Bearer "+userToken {
			deletePathOK = 1
		}
		remoteOrgs := fakeIAM.aliveCount()
		noCritical := 1
		if strings.Contains(logBuf.String(), "CRITICAL: orphan org compensation failed") {
			noCritical = 0
		}

		emit3690("BULK_COMP_OK_HTTP", code)
		emit3690("BULK_COMP_OK_CREATED", resp.Data.Summary.Created)
		emit3690("BULK_COMP_OK_FAILED", resp.Data.Summary.Failed)
		emit3690("BULK_COMP_OK_DB_ROWS", int(dbRows))
		emit3690("BULK_COMP_OK_DELETE_CALLS", deleteCalls)
		emit3690("BULK_COMP_OK_DELETE_PATH_OK", deletePathOK)
		emit3690("BULK_COMP_OK_REMOTE_ORGS", remoteOrgs)

		require.Equal(t, http.StatusOK, code, "%+v", resp)
		require.Equal(t, 0, resp.Data.Summary.Created)
		require.Equal(t, 1, resp.Data.Summary.Failed)
		require.EqualValues(t, 0, dbRows)
		require.Equal(t, 1, deleteCalls)
		require.Equal(t, 1, deletePathOK)
		require.Equal(t, 0, remoteOrgs)
		require.Equal(t, 1, noCritical)
	})

	t.Run("compensation failure is logged and recorded", func(t *testing.T) {
		fakeIAM := newFakeIAMImport3690(t, merchantOrg, userToken, operatorID)
		fakeIAM.setDeleteFail(http.StatusInternalServerError)
		iam := services.NewIAMClient()
		r := newBulkImportRouter3690(sharedTenant, merchantOrg, operatorID, userToken, NewBulkImportHandler(iam, nil))
		name := "comp-err-" + suffix
		_ = installSiteCreateFailure3690(t, db, name)
		csvText := "name,type,parent_name,address,phone\n" + name + ",direct,-,北京市海淀区2号,010-2\n"

		var logBuf strings.Builder
		origOut := log.Writer()
		log.SetOutput(&logBuf)
		code, resp := postBulkImport3690(t, r, userToken, csvText, false)
		log.SetOutput(origOut)

		_, _, deleteCalls, _, _ := fakeIAM.snapshot()
		detail := detailByKey3690(&resp.Data)[name]
		rowFailed := 0
		if code == http.StatusOK && resp.Data.Summary.Created == 0 && resp.Data.Summary.Failed == 1 && detail.Action == "failed" {
			rowFailed = 1
		}
		reasonRecorded := 0
		if strings.Contains(detail.Reason, "补偿失败") {
			reasonRecorded = 1
		}
		logged := 0
		if strings.Contains(logBuf.String(), "CRITICAL: orphan org compensation failed") {
			logged = 1
		}
		remoteOrgs := fakeIAM.aliveCount()

		emit3690("BULK_COMP_ERR_LOGGED", logged)
		emit3690("BULK_COMP_ERR_ROW_FAILED", rowFailed)
		emit3690("BULK_COMP_ERR_REMOTE_ORGS", remoteOrgs)
		emit3690("BULK_COMP_ERR_REASON_RECORDED", reasonRecorded)

		require.Equal(t, http.StatusOK, code, "%+v", resp)
		require.Equal(t, 1, rowFailed)
		require.Equal(t, 1, logged)
		require.Equal(t, 1, reasonRecorded)
		require.Equal(t, 1, remoteOrgs)
		require.Equal(t, 1, deleteCalls)
	})
}
