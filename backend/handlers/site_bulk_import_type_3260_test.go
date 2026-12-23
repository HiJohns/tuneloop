package handlers

// #3260 R3：批量导入的 sites.type 归一 + 行级拒绝 + 禁止降级 + 模板样例。
//
// 证据行（Accepted Plan R3）：
//   - 直营店 / direct / 空 → 该行成功，库中 type=direct（3 行）
//   - 加盟店 / 合作店 / partner / transit → 该行 failed，库中 0 行（4 行）
//   - 存量 franchise 网点被 direct 行命中 → failed（不降级）
//   - 模板样例只示范直营店（direct），不再示范加盟店

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

type fakeOrgCreate3260 struct {
	Name        string
	ParentID    string
	OperatorID  string
	NamespaceID string
	CallbackURL string
	Auth        string
}

type fakeIAMImport3260 struct {
	srv         *httptest.Server
	mu          sync.Mutex
	hits        int
	anchorOrg   string
	orgIDByName map[string]string
	reqs        []fakeOrgCreate3260
}

func newFakeIAMImport3260(t *testing.T, anchorOrg string) *fakeIAMImport3260 {
	t.Helper()
	f := &fakeIAMImport3260{anchorOrg: anchorOrg, orgIDByName: map[string]string{}}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/auth/token"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "svc-token-3260", "expires_in": 3600, "token_type": "Bearer",
			})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			var body struct {
				Name        string `json:"name"`
				ParentID    string `json:"parent_id"`
				OperatorID  string `json:"operator_id"`
				NamespaceID string `json:"namespace_id"`
				CallbackURL string `json:"callback_url"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			auth := r.Header.Get("Authorization")
			f.mu.Lock()
			f.hits++
			f.reqs = append(f.reqs, fakeOrgCreate3260{
				Name: body.Name, ParentID: body.ParentID, OperatorID: body.OperatorID,
				NamespaceID: body.NamespaceID, CallbackURL: body.CallbackURL, Auth: auth,
			})
			anchor := f.anchorOrg
			f.mu.Unlock()
			if strings.TrimSpace(body.ParentID) == "" || body.ParentID != anchor {
				w.WriteHeader(http.StatusBadRequest)
				_ = json.NewEncoder(w).Encode(map[string]interface{}{
					"error": "organization kind tenant requires exactly one owner; provide admin_info.username and admin_info.email",
				})
				return
			}
			if auth != "Bearer user-token-3260" || body.OperatorID != "operator-3260" {
				w.WriteHeader(http.StatusForbidden)
				_ = json.NewEncoder(w).Encode(map[string]interface{}{"error": "access denied"})
				return
			}
			f.mu.Lock()
			id, ok := f.orgIDByName[body.Name]
			if !ok {
				id = uuid.NewString()
				f.orgIDByName[body.Name] = id
			}
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"org_id": id})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-3260"})
		default:
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
		}
	}))
	t.Cleanup(f.srv.Close)
	services.SetIAMInternalURLForTesting(f.srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return f
}

func (f *fakeIAMImport3260) orgIDFor(name string) string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.orgIDByName[name]
}

func (f *fakeIAMImport3260) requestSnapshot() (hits int, reqs []fakeOrgCreate3260) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.hits, append([]fakeOrgCreate3260(nil), f.reqs...)
}

const importCSV3260 = `name,type,parent_name,address,phone
导入直营店-3260,直营店,-,北京市海淀区1号,010-10000001
导入direct-3260,direct,-,北京市海淀区2号,010-10000002
导入空类型-3260,,-,北京市海淀区3号,010-10000003
导入加盟店-3260,加盟店,-,北京市海淀区4号,010-10000004
导入合作店-3260,合作店,-,北京市海淀区5号,010-10000005
导入partner-3260,partner,-,北京市海淀区6号,010-10000006
导入transit-3260,transit,-,北京市海淀区7号,010-10000007
存量加盟-3260,direct,-,北京市海淀区8号,010-10000008
`

func TestSiteTypeBulkImport_3260(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3260")

	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	fakeIAM := newFakeIAMImport3260(t, tenantID)

	// 存量 franchise 网点：导入 direct 行不得把它降级。
	require.NoError(t, db.Create(&models.Site{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: uuid.NewString(),
		Name: "存量加盟-3260", Type: services.SiteTypeFranchise, Status: "active",
	}).Error)

	iam := services.NewIAMClient()

	// #3260 D-15 / R3：dry-run 与实跑必须给出同一个行级结论。同一份 CSV 先预览再实跑，
	// 类型降级判定是单一判定点（位于 `if dryRun` 之前），预览也报 failed。
	dryResult, err := services.ImportOrganizationsCSV(
		context.Background(), strings.NewReader(importCSV3260), tenantID, iam, true, false, "zh-CN",
		services.OrgImportIAMOptions{AnchorOrgID: tenantID, UserToken: "user-token-3260", OperatorID: "operator-3260", NamespaceID: "test-ns"},
	)
	require.NoError(t, err)
	require.NotNil(t, dryResult)
	dryActions := map[string]string{}
	for _, d := range dryResult.Details {
		dryActions[d.Key] = d.Action
	}
	dryRunDowngradeFailed := 0
	if d, ok := dryActions["存量加盟-3260"]; ok && d == "failed" {
		for _, det := range dryResult.Details {
			if det.Key == "存量加盟-3260" && det.Reason == services.MsgSiteTypeImmutable {
				dryRunDowngradeFailed = 1
			}
		}
	}
	var dryRunSiteCount int64
	require.NoError(t, db.Model(&models.Site{}).Where("tenant_id = ?", tenantID).Count(&dryRunSiteCount).Error)
	require.EqualValues(t, 1, dryRunSiteCount, "dry-run 不得写库（只有种子里的存量加盟网点）")

	dryHits, _ := fakeIAM.requestSnapshot()
	result, err := services.ImportOrganizationsCSV(
		context.Background(), strings.NewReader(importCSV3260), tenantID, iam, false, false, "zh-CN",
		services.OrgImportIAMOptions{AnchorOrgID: tenantID, UserToken: "user-token-3260", OperatorID: "operator-3260", NamespaceID: "test-ns"},
	)
	require.NoError(t, err)
	require.NotNil(t, result)

	dryRunMatchesRun := 1
	if len(dryActions) != len(result.Details) {
		dryRunMatchesRun = 0
	}
	for _, d := range result.Details {
		if dryActions[d.Key] != d.Action {
			dryRunMatchesRun = 0
		}
	}

	detailByKey := map[string]services.BulkImportDetail{}
	for _, d := range result.Details {
		detailByKey[d.Key] = d
	}

	acceptedNames := []string{"导入直营店-3260", "导入direct-3260", "导入空类型-3260"}
	acceptedRows := 0
	acceptedDirect := 0
	for _, name := range acceptedNames {
		var site models.Site
		if err := db.Where("tenant_id = ? AND name = ?", tenantID, name).First(&site).Error; err == nil {
			acceptedRows++
			if site.Type == services.SiteTypeDirect {
				acceptedDirect++
			}
		}
	}

	rejectCases := map[string]string{
		"导入加盟店-3260":     services.MsgSiteTypeFranchiseClosed,
		"导入合作店-3260":     services.MsgSiteTypeUnsupported,
		"导入partner-3260": services.MsgSiteTypeUnsupported,
		"导入transit-3260": services.MsgSiteTypeUnsupported,
	}
	rejectRows := 0
	rejectDBRows := 0
	rejectReasonOK := 1
	for name, wantReason := range rejectCases {
		detail, ok := detailByKey[name]
		if ok && detail.Action == "failed" {
			rejectRows++
		} else {
			rejectReasonOK = 0
		}
		if detail.Reason != wantReason {
			rejectReasonOK = 0
		}
		var count int64
		require.NoError(t, db.Model(&models.Site{}).Where("tenant_id = ? AND name = ?", tenantID, name).Count(&count).Error)
		rejectDBRows += int(count)
	}

	// 存量 franchise 行：failed + 理由 = 该网点类型不支持变更，库中仍为 franchise。
	noDowngrade := 0
	if detail, ok := detailByKey["存量加盟-3260"]; ok && detail.Action == "failed" && detail.Reason == services.MsgSiteTypeImmutable {
		var site models.Site
		if err := db.Where("tenant_id = ? AND name = ?", tenantID, "存量加盟-3260").First(&site).Error; err == nil &&
			site.Type == services.SiteTypeFranchise {
			noDowngrade = 1
		}
	}

	// 模板：只示范直营店，不再出现加盟店。
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/api/admin/bulk-import/template/organizations", NewBulkImportHandler(iam, nil).DownloadOrganizationTemplate)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/admin/bulk-import/template/organizations", nil))
	templateBody := rec.Body.String()
	templateDirectOnly := 0
	if strings.Contains(templateBody, "直营店") && !strings.Contains(templateBody, "加盟店") {
		templateDirectOnly = 1
	}

	acceptedOrgIDsFromIAM := 0
	for _, name := range acceptedNames {
		var site models.Site
		if err := db.Where("tenant_id = ? AND name = ?", tenantID, name).First(&site).Error; err == nil {
			if want := fakeIAM.orgIDFor(name); want != "" && site.OrgID == want {
				acceptedOrgIDsFromIAM++
			}
		}
	}
	_, reqs := fakeIAM.requestSnapshot()
	parentAnchorOK := 1
	if len(reqs) != len(acceptedNames) {
		parentAnchorOK = 0
	}
	for _, req := range reqs {
		if req.ParentID != tenantID {
			parentAnchorOK = 0
		}
	}
	dryRunIamCalls := dryHits

	fmt.Printf("IMPORT_ACCEPT_ROWS=%d\n", acceptedRows)
	fmt.Printf("IMPORT_ACCEPT_TYPES_DIRECT=%d\n", acceptedDirect)
	fmt.Printf("IMPORT_REJECT_ROWS=%d\n", rejectRows)
	fmt.Printf("IMPORT_REJECT_DB_ROWS=%d\n", rejectDBRows)
	fmt.Printf("IMPORT_REJECT_REASON_OK=%d\n", rejectReasonOK)
	fmt.Printf("IMPORT_NO_DOWNGRADE_FAILED=%d\n", noDowngrade)
	fmt.Printf("IMPORT_DRYRUN_DOWNGRADE_FAILED=%d\n", dryRunDowngradeFailed)
	fmt.Printf("IMPORT_DRYRUN_MATCHES_RUN=%d\n", dryRunMatchesRun)
	fmt.Printf("TEMPLATE_TYPE_DIRECT_ONLY=%d\n", templateDirectOnly)
	fmt.Printf("IMPORT_DRYRUN_IAM_CALLS=%d\n", dryRunIamCalls)
	fmt.Printf("IMPORT_ACCEPT_ORG_IDS_FROM_IAM=%d\n", acceptedOrgIDsFromIAM)
	fmt.Printf("IMPORT_ACCEPT_PARENT_ANCHOR_OK=%d\n", parentAnchorOK)
}
