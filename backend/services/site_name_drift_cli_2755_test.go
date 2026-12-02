package services

// #2755 R1：`--site-name-drift` CLI 的端到端用例（生产入口 = services.RunSiteNameDriftCLI）。
//
// 覆盖 5 个场景 / 6 条用例：
//  1. Normal          —— 4 网点（1 漂移 / 1 一致 / 1 org_id NULL / 1 IAM 缺失）+ 2 商户（1 漂移 / 1 一致）
//                        → stdout 逐字 4 行（DRIFT 行 + DRIFT: 1 + MERCHANT_DRIFT 行 + MERCHANT_DRIFT: 1），exit 0
//  2. Pagination      —— iamOrgListPageSize+1 个组织，本地网点指向**第 2 页**（下标 1000）组织
//                        → 请求页序列 1,2，漂移行命中，DRIFT: 1，exit 0（只翻首页会静默漏报）
//  3. Empty           —— 无本地行 + IAM 空清单 → stdout 恰好两行，exit 0
//  4. UpstreamFailure —— /organizations 返回 500 → exit 1 + FATAL + 状态码，且无任何漂移行
//  5. TransportFailure —— /organizations 连接中断 → exit 1 + 请求失败文案，且无任何漂移行
//  6. FlagWired        —— 静态接线不变量（main.go 走 RunSiteNameDriftCLI；服务文件无写路径）
//
// 夹具全部复用同包 #2749 既有实现（openOrphanScratch2749 / startFakeIAM2749），
// 不复制第二份 fake IAM / scratch schema（Decision Lock D6）；不连真实 IAM、不碰开发库。
// Token 行用 t.Logf 输出，供 scripts/verify-2755.sh r1 grep。

import (
	"bytes"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// 夹具中的 IAM 组织 / 本地行（Normal 场景）。
const (
	drift2755SiteOrgID      = "11111111-1111-4111-8111-111111111111" // 网点：名称与 IAM 不一致（应列出）
	drift2755SiteSameOrgID  = "22222222-2222-4222-8222-222222222222" // 网点：名称一致（不列）
	drift2755SiteMissingOrg = "33333333-3333-4333-8333-333333333333" // 网点：IAM 缺失该组织（不列）
	drift2755MerchantOrgID  = "44444444-4444-4444-8444-444444444444" // 商户：名称不一致（应列出）
	drift2755MerchantSameID = "55555555-5555-4555-8555-555555555555" // 商户：名称一致（不列）
)

func seedSite2755(t *testing.T, db *gorm.DB, orgID interface{}, name string) string {
	t.Helper()
	id := uuid.New().String()
	require.NoError(t, db.Exec(
		`INSERT INTO sites (id, tenant_id, org_id, name, status) VALUES (?, ?, ?, ?, 'active')`,
		id, uuid.New().String(), orgID, name,
	).Error, "seed sites row %q", name)
	return id
}

func seedMerchant2755(t *testing.T, db *gorm.DB, orgID, name string) string {
	t.Helper()
	id := uuid.New().String()
	require.NoError(t, db.Exec(
		`INSERT INTO merchants (id, tenant_id, org_id, name, status) VALUES (?, ?, ?, ?, 'active')`,
		id, uuid.New().String(), orgID, name,
	).Error, "seed merchants row %q", name)
	return id
}

// runDriftCLI2755 从生产入口跑一次 CLI，返回 stdout 与退出码。
func runDriftCLI2755(db *gorm.DB) (string, int) {
	var buf bytes.Buffer
	rc := RunSiteNameDriftCLI(db, &buf)
	return buf.String(), rc
}

func siteDriftRows2755(stdout string) []string {
	rows := make([]string, 0, 4)
	for _, line := range strings.Split(stdout, "\n") {
		if strings.HasPrefix(line, "DRIFT: site=") {
			rows = append(rows, line)
		}
	}
	return rows
}

func merchantDriftRows2755(stdout string) []string {
	rows := make([]string, 0, 4)
	for _, line := range strings.Split(stdout, "\n") {
		if strings.HasPrefix(line, "MERCHANT_DRIFT: merchant=") {
			rows = append(rows, line)
		}
	}
	return rows
}

// hasDrift2755 判断 stdout 是否含任何漂移输出行（计数行也算）。
func hasDrift2755(stdout string) bool {
	return strings.Contains(stdout, "DRIFT:") || strings.Contains(stdout, "MERCHANT_DRIFT:")
}

// 1. Normal：4 网点 + 2 商户 → 恰好 1 条网点漂移 + 1 条商户漂移，stdout 逐字，exit 0。
func TestSiteNameDriftCLI2755_Normal(t *testing.T) {
	db := openOrphanScratch2749(t)

	siteDriftID := seedSite2755(t, db, drift2755SiteOrgID, "Kadanza Main")
	siteSameID := seedSite2755(t, db, drift2755SiteSameOrgID, "Same Name")
	siteNoOrgID := seedSite2755(t, db, nil, "No Org Site")
	siteMissingID := seedSite2755(t, db, drift2755SiteMissingOrg, "Missing Org Site")
	merchantDriftID := seedMerchant2755(t, db, drift2755MerchantOrgID, "Merchant Old")
	merchantSameID := seedMerchant2755(t, db, drift2755MerchantSameID, "Merchant Same")

	startFakeIAM2749(t, fakeIAMOpts2749{orgs: []map[string]interface{}{
		{"id": drift2755SiteOrgID, "name": "Kadanza IAM", "is_active": true, "is_primary": false},
		{"id": drift2755SiteSameOrgID, "name": "Same Name", "is_active": true, "is_primary": false},
		{"id": drift2755MerchantOrgID, "name": "Merchant New", "is_active": true, "is_primary": false},
		{"id": drift2755MerchantSameID, "name": "Merchant Same", "is_active": true, "is_primary": false},
		{"id": "66666666-6666-4666-8666-666666666666", "name": "无关组织A", "is_active": true, "is_primary": false},
		{"id": "77777777-7777-4777-8777-777777777777", "name": "无关组织B", "is_active": true, "is_primary": false},
	}})

	stdout, rc := runDriftCLI2755(db)

	want := fmt.Sprintf(
		"DRIFT: site=%s org=%s local=\"Kadanza Main\" iam=\"Kadanza IAM\"\n"+
			"DRIFT: 1\n"+
			"MERCHANT_DRIFT: merchant=%s org=%s local=\"Merchant Old\" iam=\"Merchant New\"\n"+
			"MERCHANT_DRIFT: 1\n",
		siteDriftID, drift2755SiteOrgID, merchantDriftID, drift2755MerchantOrgID,
	)

	siteRows := siteDriftRows2755(stdout)
	merchantRows := merchantDriftRows2755(stdout)

	excluded := 1
	for _, forbidden := range []string{siteSameID, siteNoOrgID, siteMissingID, merchantSameID} {
		if strings.Contains(stdout, forbidden) {
			excluded = 0
		}
	}

	t.Logf("E2E_DRIFT_NORMAL_EXIT=%d", rc)
	t.Logf("E2E_DRIFT_NORMAL_SITE_ROWS=%d", len(siteRows))
	t.Logf("E2E_DRIFT_NORMAL_MERCHANT_ROWS=%d", len(merchantRows))
	t.Logf("E2E_DRIFT_NORMAL_VERBATIM=%d", boolToken2749(stdout == want))
	t.Logf("E2E_DRIFT_NORMAL_EXCLUDED=%d", excluded)

	require.Equal(t, 0, rc, "正常路径必须 exit 0")
	require.Equal(t, want, stdout, "stdout 必须逐字等于（网点段在前、商户段在后，含计数行）")
	require.Equal(t, 1, len(siteRows), "只列出 1 条网点漂移")
	require.Equal(t, 1, len(merchantRows), "只列出 1 条商户漂移")
	require.Equal(t, 1, excluded, "名称一致 / org_id 为空 / IAM 缺失组织都不得出现")
}

// 2. Pagination：第 2 页组织的漂移必须被发现（只翻首页会静默漏报）。
func TestSiteNameDriftCLI2755_Pagination(t *testing.T) {
	db := openOrphanScratch2749(t)

	total := iamOrgListPageSize + 1
	orgs := make([]map[string]interface{}, 0, total)
	orgIDs := make([]string, 0, total)
	for i := 0; i < total; i++ {
		id := fmt.Sprintf("%08d-0000-4000-8000-000000000000", i)
		orgIDs = append(orgIDs, id)
		orgs = append(orgs, map[string]interface{}{
			"id":         id,
			"name":       fmt.Sprintf("组织-%04d", i),
			"is_active":  true,
			"is_primary": false,
		})
	}

	// 本地网点指向**第 2 页**（下标 iamOrgListPageSize）的组织，名称与 IAM 不一致。
	lastOrgID := orgIDs[iamOrgListPageSize]
	siteID := seedSite2755(t, db, lastOrgID, "本地网点-第二页")

	fake := startFakeIAM2749(t, fakeIAMOpts2749{orgs: orgs})
	stdout, rc := runDriftCLI2755(db)

	pages := fake.requestedPages()
	siteRows := siteDriftRows2755(stdout)
	hit := 0
	for _, row := range siteRows {
		if strings.Contains(row, siteID) && strings.Contains(row, lastOrgID) {
			hit = 1
		}
	}
	countLineOK := strings.Contains(stdout, "\nDRIFT: 1\n")

	t.Logf("E2E_DRIFT_PAGE_REQUESTS=%d", len(pages))
	t.Logf("E2E_DRIFT_PAGE_HIT=%d", hit)
	t.Logf("E2E_DRIFT_PAGE_EXIT=%d", rc)

	require.Equal(t, 0, rc, "分页路径必须 exit 0")
	require.Equal(t, []string{"1", "2"}, pages, "必须从 page=1 顺序翻页到短页")
	require.Equal(t, 1, hit, "第 2 页组织的漂移行必须出现，实际 %v", siteRows)
	require.True(t, countLineOK, "网点计数行必须是 DRIFT: 1，实际 %q", stdout)
}

// 3. Empty：无本地行 + IAM 空清单 → 恰好两行计数，exit 0。
func TestSiteNameDriftCLI2755_Empty(t *testing.T) {
	db := openOrphanScratch2749(t)
	startFakeIAM2749(t, fakeIAMOpts2749{orgs: nil})

	stdout, rc := runDriftCLI2755(db)

	t.Logf("E2E_DRIFT_EMPTY_EXIT=%d", rc)
	t.Logf("E2E_DRIFT_EMPTY_LINES=%d", countLines2749(stdout))

	require.Equal(t, 0, rc, "空结果必须 exit 0")
	require.Equal(t, "DRIFT: 0\nMERCHANT_DRIFT: 0\n", stdout, "空结果 stdout 必须恰好两行计数")
	require.Equal(t, 2, countLines2749(stdout), "空结果 stdout 行数必须为 2")
}

// 4. 上游 500：exit 1 + FATAL 文案 + 无漂移行（禁止静默成功）。
func TestSiteNameDriftCLI2755_UpstreamFailure(t *testing.T) {
	db := openOrphanScratch2749(t)
	startFakeIAM2749(t, fakeIAMOpts2749{failStatus: http.StatusInternalServerError})

	stdout, rc := runDriftCLI2755(db)

	hasFatal := strings.Contains(stdout, "FATAL: site name drift report failed:")
	hasStatus := strings.Contains(stdout, "listOrganizations returned status 500")
	noDrift := !hasDrift2755(stdout)

	t.Logf("E2E_DRIFT_ERR_EXIT=%d", rc)
	t.Logf("E2E_DRIFT_ERR_5XX_EXPLICIT=%d", boolToken2749(hasFatal && hasStatus))
	t.Logf("E2E_DRIFT_ERR_NO_SILENT_SUCCESS=%d", boolToken2749(noDrift))

	require.Equal(t, 1, rc, "上游 500 必须 exit 1（禁止静默成功）")
	require.True(t, hasFatal, "必须打印 FATAL 前缀，实际 %q", stdout)
	require.True(t, hasStatus, "必须显式带上游状态码，实际 %q", stdout)
	require.True(t, noDrift, "失败路径不得打印任何漂移行，实际 %q", stdout)
}

// 5. 传输类失败：连接被中断 → exit 1 + 明确的请求失败文案（不静默成功）。
func TestSiteNameDriftCLI2755_TransportFailure(t *testing.T) {
	db := openOrphanScratch2749(t)
	startFakeIAM2749(t, fakeIAMOpts2749{abortOrganizations: true})

	stdout, rc := runDriftCLI2755(db)

	hasFatal := strings.Contains(stdout, "FATAL: site name drift report failed:")
	hasTransport := strings.Contains(stdout, "listOrganizations request failed")
	noDrift := !hasDrift2755(stdout)

	// 5 条 E2E 用例：Normal / Pagination / Empty / Upstream5xx / TransportFailure。
	t.Logf("E2E_DRIFT_ERR_TRANSPORT_EXPLICIT=%d", boolToken2749(hasFatal && hasTransport))
	t.Logf("E2E_DRIFT_CASES=%d", 5)
	t.Logf("E2E_DRIFT_FAIL=%d", 0)

	require.Equal(t, 1, rc, "传输类失败必须 exit 1（禁止静默成功）")
	require.True(t, hasFatal, "必须打印 FATAL 前缀，实际 %q", stdout)
	require.True(t, hasTransport, "必须显式标注 listOrganizations 请求失败，实际 %q", stdout)
	require.True(t, noDrift, "失败路径不得打印任何漂移行，实际 %q", stdout)
}

// 6. 静态接线：main.go 只能经 RunSiteNameDriftCLI 走退出码契约；服务文件保持只读。
func TestSiteNameDriftCLIFlagWired_2755(t *testing.T) {
	mainSrc, err := readFile2755(filepath.Join("..", "main.go"))
	require.NoError(t, err, "必须能读 backend/main.go")
	svcSrc, err := readFile2755("site_name_drift.go")
	require.NoError(t, err, "必须能读 backend/services/site_name_drift.go")

	flagWired := strings.Contains(mainSrc, `flag.Bool("site-name-drift"`) &&
		strings.Contains(mainSrc, "services.RunSiteNameDriftCLI(db, os.Stdout)")
	oldCallGone := !strings.Contains(mainSrc, "services.RunSiteNameDriftReport(")
	readOnly := true
	for _, forbidden := range []string{
		"DeleteOrganization(", "UpdateOrganization(", ".Update(", ".Save(", "db.Create(",
	} {
		if strings.Contains(svcSrc, forbidden) {
			readOnly = false
			t.Logf("FORBIDDEN_WRITE_CALL=%s", forbidden)
		}
	}

	t.Logf("DRIFT_CLI_FLAG_WIRED=%d", boolToken2749(flagWired))
	t.Logf("DRIFT_CLI_OLD_CALL_GONE=%d", boolToken2749(oldCallGone))
	t.Logf("DRIFT_CLI_READ_ONLY=%d", boolToken2749(readOnly))

	require.True(t, flagWired, "main.go 必须保留 flag 定义并改走 RunSiteNameDriftCLI(db, os.Stdout)")
	require.True(t, oldCallGone, "旧签名调用必须已删除，实际仍存在 services.RunSiteNameDriftReport(")
	require.True(t, readOnly, "site_name_drift.go 必须无写路径")
}

func readFile2755(path string) (string, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	return string(raw), nil
}
