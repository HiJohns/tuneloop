package database

// #3299: 组织昵称表（tenant_user_profiles）的迁移重放与登记断言。
//
// R3 只在一个**一次性 scratch schema** 内执行 DDL（不碰共享库 public），
// 复用同包的 p4DSN / p4Env / p4QuoteIdent（#2643）与 readMigrationFile（#2360）
// 口径。缺库是基础设施失败，必须判红，绝不 skip（缺库的绿等于没证据）。

import (
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"

	"github.com/golang-migrate/migrate/v4/source/iofs"
	"github.com/google/uuid"
	"github.com/lib/pq"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/models"
)

const (
	// Rev 3（plan_gap 收口）：迁移版本由 20261211001 改为 20261212001。
	// 20261211001 已被 #3328（face_capture_pending_per_kind）占用，同号会让
	// 生产启动在 migrate.NewWithDatabaseInstance 阶段直接 ErrDuplicateMigration。
	tenantUserProfilesMigrationVersion3299 uint = 20261212001
	tenantUserProfilesMigration3299             = "20261212001_tenant_user_profiles_3299"
	tenantUserProfilesTable3299                 = "tenant_user_profiles"
)

// ensureDatabase3299 在测试库缺失时创建它（与 handlers TestMain 同口径），
// 但连接不上维护库时直接 Fatal —— 不得 skip。
func ensureDatabase3299(t *testing.T) {
	t.Helper()
	name := p4BaseDBName()
	admin, err := gorm.Open(gormPostgres.Open(p4DSN("", "postgres")), &gorm.Config{})
	if err != nil {
		t.Fatalf("#3299 测试库不可用（不得跳过）：%v", err)
	}
	sqlDB, err := admin.DB()
	require.NoError(t, err)
	t.Cleanup(func() { _ = sqlDB.Close() })

	var exists int64
	require.NoError(t, admin.Raw(`SELECT COUNT(*) FROM pg_database WHERE datname = ?`, name).Scan(&exists).Error)
	if exists == 0 {
		require.NoError(t, admin.Exec(`CREATE DATABASE `+p4QuoteIdent(name)).Error,
			"create test database %s", name)
	}
}

// openScratchSchema3299 建立一次性 schema（用例结束 CASCADE 删除）。
func openScratchSchema3299(t *testing.T) (*gorm.DB, string) {
	t.Helper()
	schema := "tu3299_" + strings.ReplaceAll(uuid.New().String()[:8], "-", "")

	admin, err := gorm.Open(gormPostgres.Open(p4DSN("", "")), &gorm.Config{})
	if err != nil {
		t.Fatalf("#3299 scratch schema: 测试库不可用（不得跳过）：%v", err)
	}
	adminSQL, err := admin.DB()
	require.NoError(t, err)
	t.Cleanup(func() { _ = adminSQL.Close() })
	require.NoError(t, admin.Exec("CREATE SCHEMA IF NOT EXISTS "+p4QuoteIdent(schema)).Error)

	db, err := gorm.Open(gormPostgres.Open(p4DSN(schema, "")), &gorm.Config{})
	require.NoError(t, err)
	sqlDB, err := db.DB()
	require.NoError(t, err)

	t.Cleanup(func() {
		_ = admin.Exec("DROP SCHEMA IF EXISTS " + p4QuoteIdent(schema) + " CASCADE").Error
		_ = sqlDB.Close()
	})
	return db, schema
}

func TestTenantUserProfilesMigration3299(t *testing.T) {
	ensureDatabase3299(t)
	db, _ := openScratchSchema3299(t)

	up := readMigrationFile(t, tenantUserProfilesMigration3299, ".up.sql")
	down := readMigrationFile(t, tenantUserProfilesMigration3299, ".down.sql")

	require.NoError(t, db.Exec(up).Error, "migration up must apply on an empty schema")
	require.True(t, db.Migrator().HasTable(tenantUserProfilesTable3299))

	// Rev 2（plan_gap 收口）：列数期望 6，并逐字校验列名集合，
	// 删/加任一列（如丢 created_at）都会让本行判红。
	var colNames []string
	require.NoError(t, db.Raw(`SELECT column_name FROM information_schema.columns
		WHERE table_schema = current_schema() AND table_name = ?`, tenantUserProfilesTable3299).Scan(&colNames).Error)
	expectedCols := []string{"created_at", "id", "nickname", "tenant_id", "updated_at", "user_id"}
	actualCols := append([]string(nil), colNames...)
	sort.Strings(actualCols)
	require.Equal(t, expectedCols, actualCols,
		"tenant_user_profiles must expose exactly %d columns: %v", len(expectedCols), expectedCols)
	cols := int64(len(actualCols))
	require.EqualValues(t, 6, cols, "tenant_user_profiles must expose exactly 6 columns")
	t.Logf("R3_UP_COLUMNS=%d", cols)

	var indexes int64
	require.NoError(t, db.Raw(`SELECT COUNT(*) FROM pg_indexes
		WHERE schemaname = current_schema() AND tablename = ?
		  AND indexdef LIKE '%UNIQUE%' AND indexdef LIKE '%(tenant_id, user_id)%'`,
		tenantUserProfilesTable3299).Scan(&indexes).Error)
	require.EqualValues(t, 1, indexes, "unique index on (tenant_id, user_id) must exist")
	t.Logf("R3_UNIQUE_INDEX=%d", indexes)

	tenantID, userID := uuid.New().String(), uuid.New().String()
	require.NoError(t, db.Exec(`INSERT INTO tenant_user_profiles (tenant_id, user_id, nickname)
		VALUES (?, ?, ?)`, tenantID, userID, "组织A").Error)
	dupErr := db.Exec(`INSERT INTO tenant_user_profiles (tenant_id, user_id, nickname)
		VALUES (?, ?, ?)`, tenantID, userID, "组织B").Error
	require.Error(t, dupErr, "duplicate (tenant_id, user_id) must be rejected")
	require.Equal(t, "23505", sqlState3299(dupErr),
		"expected unique_violation (SQLSTATE 23505), got: %v", dupErr)
	t.Logf("R3_UNIQUE_ENFORCED=%d", 1)

	require.NoError(t, db.Exec(up).Error, "second up must be idempotent")
	t.Logf("R3_UP_TWICE_IDEMPOTENT=%d", 1)

	require.NoError(t, db.Exec(down).Error)
	require.False(t, db.Migrator().HasTable(tenantUserProfilesTable3299), "down must drop the table")
	t.Logf("R3_DOWN_DROPS=%d", 1)

	require.NoError(t, db.Exec(up).Error, "up after down must recreate the table")
	require.True(t, db.Migrator().HasTable(tenantUserProfilesTable3299))
	t.Logf("R3_UP_AFTER_DOWN=%d", 1)
}

func TestTenantUserProfilesRegistration3299(t *testing.T) {
	if MigrationArtifactRegisteredForTest(tenantUserProfilesMigrationVersion3299, tenantUserProfilesTable3299, "") {
		t.Logf("R3_ARTIFACT_REGISTERED=%d", 1)
	} else {
		t.Logf("R3_ARTIFACT_REGISTERED=%d", 0)
	}

	var modelRegistered bool
	for _, m := range ModelsToValidateForTest() {
		if _, ok := m.(*models.TenantUserProfile); ok {
			modelRegistered = true
			break
		}
	}
	if modelRegistered {
		t.Logf("R3_MODELS_VALIDATE_REGISTERED=%d", 1)
	} else {
		t.Logf("R3_MODELS_VALIDATE_REGISTERED=%d", 0)
	}

	// testfixtures 与 database 同包内测试会形成 import cycle（testfixtures → database），
	// 因此第三处登记用源码断言：必须落在 `var allTables = []interface{}{ ... }` 块内。
	if testfixturesAllTablesRegistered3299(t) {
		t.Logf("R3_TEST_TABLES_REGISTERED=%d", 1)
	} else {
		t.Logf("R3_TEST_TABLES_REGISTERED=%d", 0)
	}

	require.True(t, MigrationArtifactRegisteredForTest(tenantUserProfilesMigrationVersion3299, tenantUserProfilesTable3299, ""),
		"defaultMigrationArtifacts must register (20261212001, tenant_user_profiles)")
	require.True(t, modelRegistered, "modelsToValidate must include *models.TenantUserProfile")
	require.True(t, testfixturesAllTablesRegistered3299(t),
		"handlers/testfixtures allTables must register &models.TenantUserProfile{}")
}

// TestMigrationVersionsUnique3299（Rev 3）在**整目录**迁移文件上校验
// (version, direction) 唯一性，并走与生产同一条解析路径：
// `backend/database/db.go` 的 `migrate.NewWithDatabaseInstance("file://database/migrations", …)`
// → `source/file` 内部 `iofs.PartialDriver.Init` → `source.DefaultParse` +
// `source.Migrations.Append`（重复 Append 返回 false → `source.ErrDuplicateMigration`）。
//
// Rev 3 根因：本单 Rev 1/Rev 2 取了已被 #3328 占用的 20261211001，目录内同号，
// 生产启动直接失败。只看本单自己那条迁移文件对「同号」是盲的，所以这里打开真身目录。
//
// 无 DB 依赖：`go test ./database` 的包 cwd 是 `backend/database`，
// 因此 `os.DirFS(".")` + `migrations` 即真实迁移目录。
func TestMigrationVersionsUnique3299(t *testing.T) {
	drv, err := iofs.New(os.DirFS("."), "migrations")
	require.NoError(t, err,
		"migrations dir must parse without duplicate (version, direction); "+
			"source.ErrDuplicateMigration here means two files share one migration version")
	defer func() { _ = drv.Close() }()

	up, upID, err := drv.ReadUp(tenantUserProfilesMigrationVersion3299)
	require.NoError(t, err, "migration %d up must be readable", tenantUserProfilesMigrationVersion3299)
	require.NoError(t, up.Close())
	require.NotEmpty(t, upID, "up migration %d must have a source identifier", tenantUserProfilesMigrationVersion3299)

	down, downID, err := drv.ReadDown(tenantUserProfilesMigrationVersion3299)
	require.NoError(t, err, "migration %d down must be readable", tenantUserProfilesMigrationVersion3299)
	require.NoError(t, down.Close())
	require.NotEmpty(t, downID, "down migration %d must have a source identifier", tenantUserProfilesMigrationVersion3299)

	t.Logf("R3_VERSIONS_UNIQUE=%d", 1)
}

// sqlState3299 提取底层 SQLSTATE。gorm.io/driver/postgres v1.6 走 pgx/v5，
// 唯一冲突是 *pgconn.PgError，不会命中 *pq.Error；因此先试 lib/pq，
// 再从驱动错误文本兜底解析 `(SQLSTATE 23505)`——两条路径都只认显式 SQLSTATE，
// 任意其他错误（连接失败、语法错）一律返回 "" 并判红。
func sqlState3299(err error) string {
	if err == nil {
		return ""
	}
	var pqErr *pq.Error
	if errors.As(err, &pqErr) {
		return string(pqErr.Code)
	}
	if m := sqlStatePattern3299.FindStringSubmatch(err.Error()); len(m) == 2 {
		return m[1]
	}
	return ""
}

var sqlStatePattern3299 = regexp.MustCompile(`SQLSTATE ([0-9A-Z]{5})`)

// testfixturesAllTablesRegistered3299 在 allTables 声明块内查找本单模型登记。
func testfixturesAllTablesRegistered3299(t *testing.T) bool {
	t.Helper()
	candidates := []string{
		filepath.Join("..", "handlers", "testfixtures", "db.go"),
		filepath.Join("handlers", "testfixtures", "db.go"),
	}
	var body string
	for _, p := range candidates {
		if b, err := os.ReadFile(p); err == nil {
			body = string(b)
			break
		}
	}
	if body == "" {
		t.Logf("WARN: testfixtures/db.go not found, checked %v", candidates)
		return false
	}

	start := strings.Index(body, "var allTables = []interface{}{")
	if start < 0 {
		return false
	}
	rest := body[start:]
	end := strings.Index(rest, "\n}\n")
	if end < 0 {
		return false
	}
	return strings.Contains(rest[:end], "&models.TenantUserProfile{}")
}
