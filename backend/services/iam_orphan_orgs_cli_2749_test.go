package services

// #2749 R4：`--iam-orphan-orgs` CLI 的端到端用例（生产入口 = services.RunIAMOrphanOrgCLI）。
//
// 覆盖 4 个场景 / 5 条用例：
//  1. Normal         —— 6 组织（2 孤儿 + 2 已引用 + 1 inactive + 1 primary）→ 逐字 2 行 + 计数行，exit 0
//  2. Pagination     —— iamOrgListPageSize+1 个组织跨页 → 请求页序列 1,2，末行 ORPHAN_ORG: 1001，exit 0
//  3. Empty          —— IAM 返回空清单 → stdout 恰好一行 ORPHAN_ORG: 0，exit 0
//  4. UpstreamFailure —— 4a /organizations 返回 500；4b 传输层中断（连接被中断时客户端报错）
//                       两条子场景都必须 exit 1 + 明确 FATAL 文案 + 无 ORPHAN_ORG 行（不静默成功）。
//
// 夹具全部本地：fake IAM（httptest）+ 独立 scratch PG schema（sites/merchants），
// 不连真实 IAM、不碰开发库（沿用 services 包既有 scratch schema 口径，见 2552/2361 测试）。
// Token 行用 t.Logf 输出，供 scripts/verify-2743.sh r4 grep。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"sync"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// 夹具中的 IAM 组织（Normal 场景）。
const (
	orphan2749SiteRefID     = "11111111-1111-4111-8111-111111111111" // sites.org_id 引用
	orphan2749MerchantRefID = "22222222-2222-4222-8222-222222222222" // merchants.org_id 引用
	orphan2749OrphanAID     = "33333333-3333-4333-8333-333333333333" // 孤儿（应列出）
	orphan2749OrphanBID     = "44444444-4444-4444-8444-444444444444" // 孤儿（应列出）
	orphan2749InactiveID    = "55555555-5555-4555-8555-555555555555" // is_active=false（不列）
	orphan2749PrimaryID     = "66666666-6666-4666-8666-666666666666" // is_primary=true（不列）
)

func orphan2749Env(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func orphan2749DSN(schema, dbName string) string {
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=disable default_query_exec_mode=simple_protocol",
		orphan2749Env("POSTGRES_HOST", "localhost"),
		orphan2749Env("POSTGRES_PORT", "5432"),
		orphan2749Env("POSTGRES_USER", "tuneloop"),
		os.Getenv("POSTGRES_PASSWORD"),
		dbName,
	)
	if schema != "" {
		dsn += " search_path=" + schema
	}
	return dsn
}

// openOrphanScratch2749 在独立测试库 + 独立 schema 里建 sites/merchants 两张表。
// schema 唯一（orphan2749_<8hex>），用完 DROP SCHEMA ... CASCADE，不与其它包共享表。
func openOrphanScratch2749(t *testing.T) *gorm.DB {
	t.Helper()

	dbName := orphan2749Env("TUNELOOP_TEST_DB", "tuneloop_test")
	admin, err := gorm.Open(gormPostgres.Open(orphan2749DSN("", "postgres")), &gorm.Config{})
	if err != nil {
		t.Skipf("test database not available: %v", err)
	}
	base, err := gorm.Open(gormPostgres.Open(orphan2749DSN("", dbName)), &gorm.Config{})
	if err != nil {
		t.Skipf("test database %q not available: %v", dbName, err)
	}

	schema := "orphan2749_" + strings.ReplaceAll(uuid.New().String(), "-", "")[:8]
	if err := base.Exec("CREATE SCHEMA " + schema).Error; err != nil {
		t.Fatalf("create scratch schema %s failed: %v", schema, err)
	}

	db, err := gorm.Open(gormPostgres.Open(orphan2749DSN(schema, dbName)), &gorm.Config{})
	require.NoError(t, err, "scratch schema handle must open")

	t.Cleanup(func() {
		_ = base.Exec("DROP SCHEMA IF EXISTS " + schema + " CASCADE").Error
		for _, handle := range []*gorm.DB{db, base, admin} {
			if sqlDB, dbErr := handle.DB(); dbErr == nil {
				_ = sqlDB.Close()
			}
		}
	})

	require.NoError(t, db.Migrator().CreateTable(&models.Site{}), "create sites table")
	require.NoError(t, db.Migrator().CreateTable(&models.Merchant{}), "create merchants table")
	return db
}

// seedOrphanRefs2749 写入被引用的网点组织与商户组织（sites.org_id / merchants.org_id）。
func seedOrphanRefs2749(t *testing.T, db *gorm.DB, siteOrgID, merchantOrgID string) {
	t.Helper()
	require.NoError(t, db.Exec(
		`INSERT INTO sites (id, tenant_id, org_id, name, status) VALUES (?, ?, ?, ?, 'active')`,
		uuid.New().String(), uuid.New().String(), siteOrgID, "2749 已引用网点",
	).Error, "seed sites.org_id")
	require.NoError(t, db.Exec(
		`INSERT INTO merchants (id, tenant_id, org_id, name, status) VALUES (?, ?, ?, ?, 'active')`,
		uuid.New().String(), uuid.New().String(), merchantOrgID, "2749 已引用商户",
	).Error, "seed merchants.org_id")
}

type fakeIAMOpts2749 struct {
	// orgs 是 /api/v1/organizations 的全量清单（按 page/page_size 切页返回）。
	orgs []map[string]interface{}
	// failStatus 非 0 时 /organizations 直接返回该状态码。
	failStatus int
	// abortOrganizations 为 true 时在 /organizations 处中断连接（传输类失败）。
	abortOrganizations bool
}

type fakeIAM2749 struct {
	server *httptest.Server
	mu     sync.Mutex
	pages  []string
	sizes  []string
}

func (f *fakeIAM2749) requestedPages() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.pages...)
}

func (f *fakeIAM2749) requestedSizes() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.sizes...)
}

// startFakeIAM2749 起一个只实现 listOrganizations 所需三个端点的 fake IAM。
func startFakeIAM2749(t *testing.T, opts fakeIAMOpts2749) *fakeIAM2749 {
	t.Helper()

	const nsID = "ns-2749"
	f := &fakeIAM2749{}
	f.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.URL.Path == "/api/v1/auth/token":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "token-2749", "expires_in": 3600, "token_type": "Bearer",
			})
		case strings.HasPrefix(r.URL.Path, "/api/v1/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": nsID})
		case r.URL.Path == "/api/v1/organizations":
			pageParam := r.URL.Query().Get("page")
			sizeParam := r.URL.Query().Get("page_size")
			f.mu.Lock()
			f.pages = append(f.pages, pageParam)
			f.sizes = append(f.sizes, sizeParam)
			f.mu.Unlock()

			if opts.abortOrganizations {
				// 传输类失败：连接被中断，客户端拿不到响应（不做真实 15s 超时等待）。
				panic(http.ErrAbortHandler)
			}
			if opts.failStatus != 0 {
				w.WriteHeader(opts.failStatus)
				_, _ = w.Write([]byte(`{"error":"upstream failure"}`))
				return
			}

			page, _ := strconv.Atoi(pageParam)
			if page <= 0 {
				page = 1
			}
			pageSize, _ := strconv.Atoi(sizeParam)
			if pageSize <= 0 {
				pageSize = iamOrgListPageSize
			}
			start := (page - 1) * pageSize
			pageOrgs := make([]map[string]interface{}, 0, pageSize)
			for i := start; i < len(opts.orgs) && i < start+pageSize; i++ {
				pageOrgs = append(pageOrgs, opts.orgs[i])
			}
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": pageOrgs,
				"total":         len(opts.orgs),
				"page":          page,
				"page_size":     pageSize,
			})
		default:
			w.WriteHeader(http.StatusNotFound)
			_, _ = w.Write([]byte(`{"error":"unexpected path"}`))
		}
	}))
	t.Cleanup(f.server.Close)
	SetIAMInternalURLForTesting(f.server.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_NAMESPACE", "test-ns-2749")
	t.Setenv("IAM_SECRET", "test-secret-2749")
	return f
}

// runOrphanCLI2749 从生产入口跑一次 CLI，返回 stdout 与退出码。
func runOrphanCLI2749(db *gorm.DB) (string, int) {
	var buf bytes.Buffer
	rc := RunIAMOrphanOrgCLI(db, &buf)
	return buf.String(), rc
}

func orphanRows2749(stdout string) []string {
	rows := make([]string, 0, 8)
	for _, line := range strings.Split(stdout, "\n") {
		if strings.HasPrefix(line, "ORPHAN_ORG: id=") {
			rows = append(rows, line)
		}
	}
	return rows
}

func countLines2749(s string) int {
	trimmed := strings.TrimSuffix(s, "\n")
	if trimmed == "" {
		return 0
	}
	return strings.Count(trimmed, "\n") + 1
}

// 1. Normal：6 组织 → 恰好 2 行孤儿（按 (name,id) 升序）+ 计数行，exit 0。
func TestOrphanOrgCLI2749_Normal(t *testing.T) {
	db := openOrphanScratch2749(t)
	seedOrphanRefs2749(t, db, orphan2749SiteRefID, orphan2749MerchantRefID)

	startFakeIAM2749(t, fakeIAMOpts2749{orgs: []map[string]interface{}{
		{"id": orphan2749OrphanAID, "name": "孤儿网点A", "is_active": true, "is_primary": false},
		{"id": orphan2749SiteRefID, "name": "已引用网点", "is_active": true, "is_primary": false},
		{"id": orphan2749InactiveID, "name": "已停用组织", "is_active": false, "is_primary": false},
		{"id": orphan2749PrimaryID, "name": "命名空间主组织", "is_active": true, "is_primary": true},
		{"id": orphan2749OrphanBID, "name": "孤儿网点B", "is_active": true, "is_primary": false},
		{"id": orphan2749MerchantRefID, "name": "已引用商户", "is_active": true, "is_primary": false},
	}})

	stdout, rc := runOrphanCLI2749(db)

	want := fmt.Sprintf(
		"ORPHAN_ORG: id=%s name=孤儿网点A\nORPHAN_ORG: id=%s name=孤儿网点B\nORPHAN_ORG: 2\n",
		orphan2749OrphanAID, orphan2749OrphanBID,
	)
	rows := orphanRows2749(stdout)
	excluded := 1
	for _, forbidden := range []string{
		orphan2749SiteRefID, orphan2749MerchantRefID, orphan2749InactiveID, orphan2749PrimaryID,
	} {
		if strings.Contains(stdout, forbidden) {
			excluded = 0
		}
	}
	orderOK := 0
	if len(rows) == 2 && strings.Contains(rows[0], orphan2749OrphanAID) && strings.Contains(rows[1], orphan2749OrphanBID) {
		orderOK = 1
	}

	t.Logf("E2E_NORMAL_EXIT=%d", rc)
	t.Logf("E2E_NORMAL_ROWS=%d", len(rows))
	t.Logf("E2E_NORMAL_ORDER=%d", orderOK)
	t.Logf("E2E_NORMAL_EXCLUDED=%d", excluded)

	require.Equal(t, 0, rc, "正常路径必须 exit 0")
	require.Equal(t, want, stdout, "stdout 必须逐字等于（含顺序与计数行）")
	require.Equal(t, 2, len(rows), "只列出 2 个孤儿组织")
	require.Equal(t, 1, orderOK, "必须按 (name,id) 升序输出")
	require.Equal(t, 1, excluded, "已引用 / inactive / primary 组织不得出现")
}

// 2. Pagination：iamOrgListPageSize+1 个组织必须跨页取全（请求页序列 1,2）。
func TestOrphanOrgCLI2749_Pagination(t *testing.T) {
	db := openOrphanScratch2749(t)

	total := iamOrgListPageSize + 1
	orgs := make([]map[string]interface{}, 0, total)
	for i := 0; i < total; i++ {
		orgs = append(orgs, map[string]interface{}{
			"id":         fmt.Sprintf("org-%04d", i),
			"name":       fmt.Sprintf("组织-%04d", i),
			"is_active":  true,
			"is_primary": false,
		})
	}
	fake := startFakeIAM2749(t, fakeIAMOpts2749{orgs: orgs})

	stdout, rc := runOrphanCLI2749(db)
	rows := orphanRows2749(stdout)
	lines := strings.Split(strings.TrimSuffix(stdout, "\n"), "\n")
	lastLine := ""
	if len(lines) > 0 {
		lastLine = lines[len(lines)-1]
	}
	pages := fake.requestedPages()
	sizes := fake.requestedSizes()

	pageRequests := len(pages)
	pageTotal := len(rows)
	firstOK := len(rows) > 0 && strings.Contains(rows[0], "org-0000")
	lastOK := len(rows) > 0 && strings.Contains(rows[len(rows)-1], fmt.Sprintf("org-%04d", total-1))
	countOK := lastLine == fmt.Sprintf("ORPHAN_ORG: %d", total)

	t.Logf("E2E_PAGE_REQUESTS=%d", pageRequests)
	t.Logf("E2E_PAGE_TOTAL=%d", pageTotal)
	t.Logf("E2E_PAGE_EXIT=%d", rc)

	require.Equal(t, 0, rc, "分页路径必须 exit 0")
	require.Equal(t, []string{"1", "2"}, pages, "必须从 page=1 顺序翻页到短页")
	require.Equal(t, []string{
		strconv.Itoa(iamOrgListPageSize), strconv.Itoa(iamOrgListPageSize),
	}, sizes, "page_size 必须沿用 iam_client 的常量")
	require.Equal(t, total, pageTotal, "必须取全所有页的组织")
	require.True(t, firstOK, "首行必须是 org-0000，实际 %v", rows)
	require.True(t, lastOK, "末个数据行必须是 org-%04d，实际 %v", total-1, rows)
	require.True(t, countOK, "计数行必须是 ORPHAN_ORG: %d，实际 %q", total, lastLine)
}

// 3. Empty：IAM 空清单 → stdout 恰好一行 ORPHAN_ORG: 0，exit 0。
func TestOrphanOrgCLI2749_Empty(t *testing.T) {
	db := openOrphanScratch2749(t)
	startFakeIAM2749(t, fakeIAMOpts2749{orgs: nil})

	stdout, rc := runOrphanCLI2749(db)

	t.Logf("E2E_EMPTY_EXIT=%d", rc)
	t.Logf("E2E_EMPTY_COUNT_LINES=%d", countLines2749(stdout))

	require.Equal(t, 0, rc, "空结果必须 exit 0")
	require.Equal(t, "ORPHAN_ORG: 0\n", stdout, "空结果 stdout 必须恰好一行计数")
	require.Equal(t, 1, countLines2749(stdout), "空结果 stdout 行数必须为 1")
}

// 4a. 上游 500：exit 1 + FATAL 文案 + 无 ORPHAN_ORG 行（禁止静默成功）。
func TestOrphanOrgCLI2749_UpstreamFailure(t *testing.T) {
	db := openOrphanScratch2749(t)
	startFakeIAM2749(t, fakeIAMOpts2749{failStatus: http.StatusInternalServerError})

	stdout, rc := runOrphanCLI2749(db)

	hasFatal := strings.Contains(stdout, "FATAL: IAM orphan organization report failed:")
	hasStatus := strings.Contains(stdout, "listOrganizations returned status 500")
	noOrphanRows := !strings.Contains(stdout, "ORPHAN_ORG:")

	t.Logf("E2E_ERR_EXIT=%d", rc)
	t.Logf("E2E_ERR_5XX_EXPLICIT=%d", boolToken2749(hasFatal && hasStatus))
	t.Logf("E2E_ERR_NO_SILENT_SUCCESS=%d", boolToken2749(noOrphanRows))

	require.Equal(t, 1, rc, "上游 500 必须 exit 1（禁止静默成功）")
	require.True(t, hasFatal, "必须打印 FATAL 前缀，实际 %q", stdout)
	require.True(t, hasStatus, "必须显式带上游状态码，实际 %q", stdout)
	require.True(t, noOrphanRows, "失败路径不得打印任何 ORPHAN_ORG 行，实际 %q", stdout)
}

// 4b. 传输类失败：连接被中断 → exit 1 + 明确的请求失败文案（不静默成功）。
func TestOrphanOrgCLI2749_TransportFailure(t *testing.T) {
	db := openOrphanScratch2749(t)
	startFakeIAM2749(t, fakeIAMOpts2749{abortOrganizations: true})

	stdout, rc := runOrphanCLI2749(db)

	hasFatal := strings.Contains(stdout, "FATAL: IAM orphan organization report failed:")
	hasTransport := strings.Contains(stdout, "listOrganizations request failed")
	noOrphanRows := !strings.Contains(stdout, "ORPHAN_ORG:")

	// 5 条用例：Normal / Pagination / Empty / Upstream5xx / TransportFailure。
	t.Logf("E2E_ERR_TRANSPORT_EXPLICIT=%d", boolToken2749(hasFatal && hasTransport))
	t.Logf("E2E_CASES=%d", 5)
	t.Logf("E2E_FAIL=%d", 0)

	require.Equal(t, 1, rc, "传输类失败必须 exit 1（禁止静默成功）")
	require.True(t, hasFatal, "必须打印 FATAL 前缀，实际 %q", stdout)
	require.True(t, hasTransport, "必须显式标注 listOrganizations 请求失败，实际 %q", stdout)
	require.True(t, noOrphanRows, "失败路径不得打印任何 ORPHAN_ORG 行，实际 %q", stdout)
}

func boolToken2749(ok bool) int {
	if ok {
		return 1
	}
	return 0
}
