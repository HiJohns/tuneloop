package database

// #2643（P4-S2 批 1）：12 张零引用表 tenant_id → tenant_id_deprecated 改名的演练与启动校验。
//
// 证据行（Accepted Plan Rev.2）：
//   R2  up 迁移把 12 表 tenant_id 改名为 tenant_id_deprecated（幂等、保留行/DEFAULT/索引）
//   R3  down 回滚等价 + 二次 up
//   R4  模型 tag ↔ 实际列一致；工件登记 9 行（bak_* 不登记）；断言通道负例可触发
//   R5  租户作用域列名派生（field.DBName）：改名列上自动过滤仍生效，旧硬编码写法为红例
//
// 隔离：所有 DDL 在一次性 scratch schema 内执行（不改共享库 public；#2360 先例）。
// 严格模式：TENANT_ID_DRILL_STRICT=1 时连不上库即 t.Fatalf（禁止 t.Skip 出绿证）。
//
// D11（计划硬约束）：断言行/语句区间内不得出现字面量表名，否则测试夹具会被
// tenant-id-refscan.sh --table <T> --require-zero 计入 gate_refs（12/12 门禁失效）。
// 表名只出现在 p4Batch1DrillTables 切片；列名只出现在 p4ColLegacy/p4ColRenamed 常量。

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/models"
)

const p4Batch1Migration = "20261128002_tenant_id_p4_batch1"

// p4ColLegacy / p4ColRenamed 是改名前后列名；断言行只引用常量（D11）。
const (
	p4ColLegacy  = "tenant_id"
	p4ColRenamed = "tenant_id_deprecated"
)

// p4Batch1DrillTables 与迁移 ARRAY 逐表一致（inventory §4，12 行）。
var p4Batch1DrillTables = []string{
	"bak_2211_order_payment_records",
	"bak_2211_points_transactions",
	"bak_2211_users",
	"brand_configs",
	"instrument_photo_specs",
	"inventory_transfers",
	"maintenance_session_records",
	"maintenance_sessions",
	"maintenance_tickets",
	"maintenance_workers",
	"ownership_certificates",
	"site_images",
}

// p4BackupTables 是 3 张 pre-only 备份表（无模型、无工件登记，合成夹具）。
var p4BackupTables = []string{
	"bak_2211_order_payment_records",
	"bak_2211_points_transactions",
	"bak_2211_users",
}

// p4ZeroUUIDDefaultTables 是 4 张 tenant 列带 zero-uuid DEFAULT 的表（RENAME 必须保留）。
var p4ZeroUUIDDefaultTables = []string{
	"inventory_transfers",
	"maintenance_tickets",
	"ownership_certificates",
	"site_images",
}

// p4RenameModels 是 9 个带 TenantID 的模型（改名批；bak_* 无模型）。
var p4RenameModels = []interface{}{
	&models.BrandConfig{},
	&models.InstrumentPhotoSpec{},
	&models.InventoryTransfer{},
	&models.MaintenanceSessionRecord{},
	&models.MaintenanceSession{},
	&models.MaintenanceTicket{},
	&models.MaintenanceWorker{},
	&models.OwnershipCertificate{},
	&models.SiteImage{},
}

// p4DSN 与 #2360 同口径：DSN search_path 固定 scratch schema + simple protocol。
func p4Env(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func p4DSN(schema, dbName string) string {
	if dbName == "" {
		dbName = p4Env("TUNELOOP_TEST_DB", p4Env("TUNELOOP_DB", "tuneloop"))
	}
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=disable default_query_exec_mode=simple_protocol",
		p4Env("POSTGRES_HOST", "127.0.0.1"),
		p4Env("POSTGRES_PORT", "15433"),
		p4Env("POSTGRES_USER", "tuneloop_user"),
		os.Getenv("POSTGRES_PASSWORD"),
		dbName,
	)
	if schema != "" {
		dsn += " search_path=" + schema
	}
	return dsn
}

func p4Strict() bool { return os.Getenv("TENANT_ID_DRILL_STRICT") == "1" }

// p4DrillDBSuffix marks the reusable drill database (#2949 F6 / D5). It is a
// retained fixture like `tuneloop_test_template` (#2341), not a per-run DB.
const p4DrillDBSuffix = "_p4drill"

const (
	// p4DrillPrecreateTables is the exhaustive list of shapes pre-created before
	// replaying the chain (D5b). Printed as DRILL_PRECREATE_TABLES so a second
	// ordering defect cannot be added silently.
	p4DrillPrecreateTables = "appeals"
	// p4AppealsMigration creates the pre-created shape further down the chain
	// (#2342 ordering defect); its column list is the guard's source of truth.
	p4AppealsMigration = "20260706002_add_appeals_table.up.sql"
)

var (
	p4DrillOnce sync.Once
	p4DrillName string
	p4DrillErr  error

	// Guard results (Rev 2 / D5b): both must be zero/one, otherwise the drill
	// database is a half-chain impostor and every case below is meaningless.
	p4DrillSchemaVersionMatches  int
	p4DrillAppealsColumnsMissing int
	// p4DrillDirtyReset records whether a poisoned (dirty) drill database had to be
	// rebuilt — the drill DB is our own scratch fixture, so it must self-heal
	// instead of failing every later run with "Dirty database version ...".
	p4DrillDirtyReset int
)

// p4BaseDBName is the single source of the base database name (same precedence
// as p4DSN: TUNELOOP_TEST_DB → TUNELOOP_DB → tuneloop).
func p4BaseDBName() string {
	return p4Env("TUNELOOP_TEST_DB", p4Env("TUNELOOP_DB", "tuneloop"))
}

// p4DrillDBName resolves `<base>_p4drill` and is the ONLY place this name is
// built: lowercase [a-z0-9_], trimmed, truncated so the result stays within the
// 63-byte identifier limit.
func p4DrillDBName() string {
	base := strings.ToLower(p4BaseDBName())
	var b strings.Builder
	for _, r := range base {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9', r == '_':
			b.WriteRune(r)
		default:
			b.WriteByte('_')
		}
	}
	base = strings.Trim(b.String(), "_")
	if base == "" {
		base = "tuneloop"
	}
	if limit := 63 - len(p4DrillDBSuffix); len(base) > limit {
		base = base[:limit]
	}
	return base + p4DrillDBSuffix
}

func p4QuoteIdent(s string) string {
	return `"` + strings.ReplaceAll(s, `"`, `""`) + `"`
}

// p4ResolveMigrationsDir finds the production migration chain (the drill DB must
// be built by the same runner production uses, not by a copy of the ambient DB).
func p4ResolveMigrationsDir(t *testing.T) string {
	t.Helper()
	for _, candidate := range []string{"./migrations", "../database/migrations", "database/migrations"} {
		if st, err := os.Stat(candidate); err == nil && st.IsDir() {
			abs, err := filepath.Abs(candidate)
			require.NoError(t, err, "resolve migrations dir %s", candidate)
			return abs
		}
	}
	t.Fatalf("drill fixture: migrations dir not found (probed ./migrations, ../database/migrations, database/migrations)")
	return ""
}

// p4EnsureDrillDB builds (once per process) the drill database `<base>_p4drill`
// from the migration chain. This internalises the precondition #2643 documented
// in scripts/verify-2643.sh:73-80 — the drill template must be migration-built —
// instead of inheriting whatever shape the ambient database happens to have.
//
// The database is created when missing; the chain is replayed with
// database.RunMigrations (the production runner). The connection failure path
// keeps the strict contract: TENANT_ID_DRILL_STRICT=1 → Fatal, never skip.
func p4EnsureDrillDB(t *testing.T) *gorm.DB {
	t.Helper()
	p4DrillOnce.Do(func() {
		p4DrillName = p4DrillDBName()
		admin, err := gorm.Open(gormPostgres.Open(p4DSN("", "postgres")), &gorm.Config{})
		if err != nil {
			p4DrillErr = fmt.Errorf("drill database unavailable: %w", err)
			return
		}
		var exists bool
		if err := admin.Raw("SELECT EXISTS(SELECT 1 FROM pg_database WHERE datname = ?)", p4DrillName).
			Scan(&exists).Error; err != nil {
			p4DrillErr = fmt.Errorf("drill database unavailable: %w", err)
			return
		}
		if !exists {
			if err := admin.Exec("CREATE DATABASE " + p4QuoteIdent(p4DrillName)).Error; err != nil {
				p4DrillErr = fmt.Errorf("drill database unavailable: create %s: %w", p4DrillName, err)
				return
			}
		}
		if sqlDB, dbErr := admin.DB(); dbErr == nil {
			_ = sqlDB.Close()
		}

		drill, err := gorm.Open(gormPostgres.Open(p4DSN("", p4DrillName)), &gorm.Config{})
		if err != nil {
			p4DrillErr = fmt.Errorf("drill database unavailable: connect %s: %w", p4DrillName, err)
			return
		}
		migrationsDir := p4ResolveMigrationsDir(t)
		if err := os.Setenv("MIGRATION_PATH", migrationsDir); err != nil {
			p4DrillErr = fmt.Errorf("drill fixture: set MIGRATION_PATH: %w", err)
			return
		}
		// A previous aborted replay leaves `schema_migrations.dirty=1`, which makes
		// every later run fail on "Dirty database version ..." before any test runs.
		// The drill database is our own scratch fixture, so rebuild it instead of
		// inheriting the poison.
		reset, err := p4ResetDirtyDrill(drill)
		if err != nil {
			p4DrillErr = fmt.Errorf("drill fixture: %w", err)
			return
		}
		p4DrillDirtyReset = reset

		// #2342 documents that the historical chain references `appeals` before the
		// migration that creates it (20260630003 < 20260706002). Pre-seeding the
		// model shape keeps the rest of the chain replayable; the later CREATE is
		// already IF NOT EXISTS, so the two agree.
		if err := drill.AutoMigrate(&models.Appeal{}); err != nil {
			p4DrillErr = fmt.Errorf("drill fixture: pre-seed appeals: %w", err)
			return
		}
		if err := RunMigrations(drill); err != nil {
			// A replay failure is a fixture defect, never an environment skip.
			p4DrillErr = fmt.Errorf("DRILL_DB_BUILD=FAIL: replay migration chain into %s: %w", p4DrillName, err)
			return
		}
		// Guard 1 (D5b): the chain must be applied to its end. A truncated chain
		// would let the drill validate a shape production never reaches.
		maxDir, err := maxLocalMigrationVersion(migrationsDir)
		if err != nil {
			p4DrillErr = fmt.Errorf("drill fixture: %w", err)
			return
		}
		var maxApplied uint
		if err := drill.Raw(`SELECT COALESCE(MAX(version), 0) FROM schema_migrations`).
			Scan(&maxApplied).Error; err != nil {
			p4DrillErr = fmt.Errorf("drill fixture: read schema_migrations: %w", err)
			return
		}
		if maxDir == 0 || maxApplied != maxDir {
			p4DrillErr = fmt.Errorf(
				"drill fixture: schema_migrations max version %d does not match migration dir max %d (half-applied chain)",
				maxApplied, maxDir)
			return
		}
		p4DrillSchemaVersionMatches = 1

		// Guard 2 (D5b): the pre-created shape must not be narrower than the
		// migration that finally declares it — otherwise the pre-seed would hide a
		// missing column for the whole replay.
		declared, err := p4AppealsColumnsFromMigration(migrationsDir)
		if err != nil {
			p4DrillErr = fmt.Errorf("drill fixture: %w", err)
			return
		}
		missing, err := p4MissingColumns(drill, p4DrillPrecreateTables, declared)
		if err != nil {
			p4DrillErr = fmt.Errorf("drill fixture: inspect pre-created shape: %w", err)
			return
		}
		p4DrillAppealsColumnsMissing = missing
		if missing > 0 {
			p4DrillErr = fmt.Errorf(
				"drill fixture: pre-created %s shape is missing %d column(s) declared by %s",
				p4DrillPrecreateTables, missing, p4AppealsMigration)
			return
		}
		if sqlDB, dbErr := drill.DB(); dbErr == nil {
			_ = sqlDB.Close()
		}
	})

	if p4DrillErr != nil {
		if p4Strict() {
			t.Fatalf("%v (TENANT_ID_DRILL_STRICT=1)", p4DrillErr)
		}
		if strings.HasPrefix(p4DrillErr.Error(), "DRILL_DB_BUILD=FAIL") {
			t.Fatalf("%v", p4DrillErr)
		}
		t.Skipf("%v", p4DrillErr)
	}

	db, err := gorm.Open(gormPostgres.Open(p4DSN("", p4DrillName)), &gorm.Config{})
	if err != nil {
		if p4Strict() {
			t.Fatalf("drill database unavailable (TENANT_ID_DRILL_STRICT=1): %v", err)
		}
		t.Skipf("drill database unavailable: %v", err)
	}
	t.Logf("DRILL_DB=%s", p4DrillName)
	t.Logf("DRILL_DB_SUFFIX=%s", p4DrillDBSuffix)
	t.Logf("DRILL_MIGRATIONS_APPLIED=1")
	t.Logf("DRILL_PRECREATE_TABLES=%s", p4DrillPrecreateTables)
	t.Logf("DRILL_SCHEMA_VERSION_MATCHES_DIR=%d", p4DrillSchemaVersionMatches)
	t.Logf("DRILL_APPEALS_COLUMNS_MISSING=%d", p4DrillAppealsColumnsMissing)
	t.Logf("DRILL_DIRTY_RESET=%d", p4DrillDirtyReset)
	return db
}

// p4ResetDirtyDrill clears a drill database that a previous aborted replay left in
// the golang-migrate "dirty" state. It returns 1 when the public schema had to be
// rebuilt, 0 when the database was clean or brand new.
//
// This is not a "make the red green" shortcut: the drill database is created by
// this fixture (D9, retained scratch fixture), so a dirty flag can only come from
// one of our own interrupted replays. Guessing a version is explicitly avoided —
// the whole chain is replayed again below, and both guards still verify it.
func p4ResetDirtyDrill(db *gorm.DB) (int, error) {
	var version int64
	var dirty bool
	err := db.Raw(`SELECT version, dirty FROM schema_migrations LIMIT 1`).Row().Scan(&version, &dirty)
	if err != nil {
		// Fresh database (or a schema that never recorded a migration): nothing to
		// reset. Anything else must surface instead of being swallowed.
		if errors.Is(err, sql.ErrNoRows) || strings.Contains(err.Error(), "does not exist") {
			return 0, nil
		}
		return 0, fmt.Errorf("inspect drill migration state: %w", err)
	}
	if !dirty {
		return 0, nil
	}
	if err := db.Exec(`DROP SCHEMA IF EXISTS public CASCADE`).Error; err != nil {
		return 0, fmt.Errorf("drop dirty drill schema: %w", err)
	}
	if err := db.Exec(`CREATE SCHEMA public`).Error; err != nil {
		return 0, fmt.Errorf("recreate drill schema: %w", err)
	}
	return 1, nil
}

// p4AppealsColumnsFromMigration parses the column names declared by the
// pre-created table's CREATE TABLE migration, so the shape guard tracks the SQL
// source instead of a hand-copied list that can drift.
func p4AppealsColumnsFromMigration(migrationsDir string) ([]string, error) {
	raw, err := os.ReadFile(filepath.Join(migrationsDir, p4AppealsMigration))
	if err != nil {
		return nil, fmt.Errorf("read %s: %w", p4AppealsMigration, err)
	}
	colRe := regexp.MustCompile(`(?m)^\s{4}([a-z][a-z0-9_]*)\s+[A-Z]`)
	var cols []string
	for _, m := range colRe.FindAllStringSubmatch(string(raw), -1) {
		cols = append(cols, m[1])
	}
	if len(cols) == 0 {
		return nil, fmt.Errorf("%s declares no column lines", p4AppealsMigration)
	}
	return cols, nil
}

// p4MissingColumns counts how many of the declared columns the live table lacks.
func p4MissingColumns(db *gorm.DB, table string, declared []string) (int, error) {
	var have []string
	if err := db.Raw(`SELECT column_name FROM information_schema.columns
		WHERE table_schema = 'public' AND table_name = ?`, table).Scan(&have).Error; err != nil {
		return 0, err
	}
	present := make(map[string]struct{}, len(have))
	for _, c := range have {
		present[c] = struct{}{}
	}
	missing := 0
	for _, c := range declared {
		if _, ok := present[c]; !ok {
			missing++
		}
	}
	return missing, nil
}

// p4OpenScratch 建立一次性 schema；strict 模式下连接失败即 Fatal（禁止 skip 出绿证）。
func p4OpenScratch(t *testing.T) (*gorm.DB, string) {
	t.Helper()
	admin := p4EnsureDrillDB(t)
	schema := "p4b1_" + strings.ReplaceAll(uuid.New().String()[:8], "-", "")

	require.NoError(t, admin.Exec("CREATE SCHEMA IF NOT EXISTS "+schema).Error)

	db, err := gorm.Open(gormPostgres.Open(p4DSN(schema, p4DrillName)), &gorm.Config{})
	require.NoError(t, err)

	t.Cleanup(func() { _ = admin.Exec("DROP SCHEMA IF EXISTS " + schema + " CASCADE").Error })
	return db, schema
}

func p4ReadMigration(t *testing.T, suffix string) string {
	t.Helper()
	return readMigrationFile(t, p4Batch1Migration, suffix)
}

func p4ColumnExists(t *testing.T, db *gorm.DB, schema, table, column string) bool {
	t.Helper()
	var n int64
	require.NoError(t, db.Raw(`SELECT COUNT(*) FROM information_schema.columns
		WHERE table_schema = ? AND table_name = ? AND column_name = ?`, schema, table, column).Scan(&n).Error)
	return n > 0
}

func p4ColumnDefault(t *testing.T, db *gorm.DB, schema, table, column string) string {
	t.Helper()
	var def *string
	require.NoError(t, db.Raw(`SELECT column_default FROM information_schema.columns
		WHERE table_schema = ? AND table_name = ? AND column_name = ?`, schema, table, column).Scan(&def).Error)
	if def == nil {
		return ""
	}
	return *def
}

func p4IndexNames(t *testing.T, db *gorm.DB, schema, table string) []string {
	t.Helper()
	var names []string
	require.NoError(t, db.Raw(`SELECT indexname FROM pg_indexes
		WHERE schemaname = ? AND tablename = ? ORDER BY indexname`, schema, table).Scan(&names).Error)
	return names
}

func p4RowCount(t *testing.T, db *gorm.DB, schema, table string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Raw(fmt.Sprintf(`SELECT COUNT(*) FROM %s.%s`, schema, table)).Scan(&n).Error)
	return n
}

// p4DrillBackupDDL 是 bak_2211_* 的等价合成形态（pre-only，本机无真实表；1 行合成数据，不含 PII）。
const p4DrillBackupDDL = `
CREATE TABLE %s.%s (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    %s UUID,
    note VARCHAR(64)
);
CREATE INDEX %s ON %s.%s (%s);
INSERT INTO %s.%s (%s, note) VALUES ('11111111-1111-1111-1111-111111111111', 'fixture');
`

// p4SeedDrillFixture 构造 pre-migration 形态的 12 张表：
//   - 9 张 rename 表：CREATE TABLE <schema>.<t> (LIKE public.<t> INCLUDING ALL)
//     （复制真实列集/默认值/索引/约束）；public 已被本迁移改名时先反向归一（fixture 归一化）
//   - 3 张 bak_*：合成 DDL + 1 行
//
// 真实 public.<t> 缺失 → Fatal（禁止 skip 出绿证）。
func p4SeedDrillFixture(t *testing.T, db *gorm.DB, schema string) {
	t.Helper()

	for _, table := range p4Batch1DrillTables {
		isBackup := false
		for _, b := range p4BackupTables {
			if b == table {
				isBackup = true
				break
			}
		}
		if isBackup {
			idx := "idx_" + table + "_tenant"
			require.NoError(t, db.Exec(fmt.Sprintf(p4DrillBackupDDL,
				schema, table, p4ColLegacy,
				idx, schema, table, p4ColLegacy,
				schema, table, p4ColLegacy)).Error,
				"synthesize backup fixture for %s", table)
			continue
		}

		var source int64
		require.NoError(t, db.Raw(`SELECT COUNT(*) FROM information_schema.tables
			WHERE table_schema = 'public' AND table_name = ?`, table).Scan(&source).Error)
		if source == 0 {
			t.Fatalf("drill fixture missing public.%s — the test template must be built from the migration chain (TENANT_ID_DRILL_STRICT)", table)
		}
		require.NoError(t, db.Exec(fmt.Sprintf(`CREATE TABLE %s.%s (LIKE public.%s INCLUDING ALL)`,
			schema, table, table)).Error, "copy %s into scratch schema", table)

		// fixture 归一化：模板可能已应用本迁移（改名后形态）→ 还原为改名前的列名。
		hasLegacy := p4ColumnExists(t, db, schema, table, p4ColLegacy)
		hasRenamed := p4ColumnExists(t, db, schema, table, p4ColRenamed)
		if hasLegacy && hasRenamed {
			t.Fatalf("damaged fixture: %s has both columns in schema %s", table, schema)
		}
		if hasRenamed {
			require.NoError(t, db.Exec(fmt.Sprintf(`ALTER TABLE %s.%s RENAME COLUMN %s TO %s`,
				schema, table, p4ColRenamed, p4ColLegacy)).Error)
		}
		require.True(t, p4ColumnExists(t, db, schema, table, p4ColLegacy),
			"pre-migration fixture for %s must expose the legacy column", table)
	}

	t.Logf("DRILL_FIXTURE_TABLES=%d", len(p4Batch1DrillTables))

	// R5 需要真实行：brand_configs 两行（两个租户），用于作用域红绿。
	require.NoError(t, db.Exec(fmt.Sprintf(
		`INSERT INTO %s.brand_configs (client_id, %s) VALUES (?, ?), (?, ?)`,
		schema, p4ColLegacy), "p4b1-client-a", p4TenantA, "p4b1-client-b", p4TenantB).Error)
}

// p4TenantA / p4TenantB 是 R5 的两个租户。
const (
	p4TenantA = "aaaaaaaa-1111-1111-1111-111111111111"
	p4TenantB = "bbbbbbbb-2222-2222-2222-222222222222"
)

// TestTenantIDP4Batch1MigrationUp 覆盖 R2：up 后 12 表改名列、旧列归零、DEFAULT/索引保留、
// bak_* 行数与 4 张 zero-uuid DEFAULT 保留、二次 up 幂等。
func TestTenantIDP4Batch1MigrationUp(t *testing.T) {
	db, schema := p4OpenScratch(t)
	p4SeedDrillFixture(t, db, schema)

	up := p4ReadMigration(t, ".up.sql")
	require.NoError(t, db.Exec(up).Error, "up migration must succeed")

	renamed, oldLeft, bakRows, defaultsKept := 0, 0, 0, 0
	indexOK := 0
	for _, table := range p4Batch1DrillTables {
		if p4ColumnExists(t, db, schema, table, p4ColRenamed) {
			renamed++
		} else {
			t.Errorf("up must rename the tenant column on %s", table)
		}
		if p4ColumnExists(t, db, schema, table, p4ColLegacy) {
			oldLeft++
			t.Errorf("up must leave no legacy tenant column on %s", table)
		}
		if len(p4IndexNames(t, db, schema, table)) > 0 {
			indexOK++
		}
	}
	for _, table := range p4BackupTables {
		if p4RowCount(t, db, schema, table) == 1 {
			bakRows++
		}
	}
	for _, table := range p4ZeroUUIDDefaultTables {
		if strings.Contains(p4ColumnDefault(t, db, schema, table, p4ColRenamed), "00000000-0000-0000-0000-000000000000") {
			defaultsKept++
		} else {
			t.Errorf("%s must keep its zero-uuid DEFAULT after rename", table)
		}
	}

	// 幂等：第二次 up 全部 SKIP，不得报错。
	require.NoError(t, db.Exec(up).Error, "second up must be idempotent")
	reUprenamed := 0
	for _, table := range p4Batch1DrillTables {
		if p4ColumnExists(t, db, schema, table, p4ColRenamed) {
			reUprenamed++
		}
	}
	idempotent := 0
	if reUprenamed == len(p4Batch1DrillTables) {
		idempotent = 1
	}

	// 证据 token（R2；由 test 计算，不接受常量替代）。
	fmt.Printf("UP_RENAMED_TABLES=%d\n", renamed)
	fmt.Printf("UP_DEPRECATED_COLUMNS=%d\n", renamed)
	fmt.Printf("UP_OLD_COLUMNS=%d\n", oldLeft)
	fmt.Printf("UP_IDEMPOTENT=%d\n", idempotent)
	fmt.Printf("UP_BAK_ROWS_PRESERVED=%d\n", bakRows)
	fmt.Printf("UP_DEFAULT_PRESERVED=%d\n", defaultsKept)
	fmt.Printf("UP_INDEX_PRESERVED_TABLES=%d\n", indexOK)

	assert.Equal(t, len(p4Batch1DrillTables), renamed)
	assert.Equal(t, 0, oldLeft)
	assert.Equal(t, len(p4BackupTables), bakRows)
	assert.Equal(t, len(p4ZeroUUIDDefaultTables), defaultsKept)
	assert.Equal(t, len(p4Batch1DrillTables), indexOK)
	assert.Equal(t, 1, idempotent)
}

// TestTenantIDP4Batch1MigrationDown 覆盖 R3：down 还原 12 列、deprecated 归零、
// bak_* 行数不变、二次 up 通过（红绿可逆）。
func TestTenantIDP4Batch1MigrationDown(t *testing.T) {
	db, schema := p4OpenScratch(t)
	p4SeedDrillFixture(t, db, schema)

	up := p4ReadMigration(t, ".up.sql")
	down := p4ReadMigration(t, ".down.sql")

	require.NoError(t, db.Exec(up).Error, "up before down must succeed")
	require.NoError(t, db.Exec(down).Error, "down must succeed")

	restored, leftOver, bakRows := 0, 0, 0
	for _, table := range p4Batch1DrillTables {
		if p4ColumnExists(t, db, schema, table, p4ColLegacy) {
			restored++
		} else {
			t.Errorf("down must restore the legacy column on %s", table)
		}
		if p4ColumnExists(t, db, schema, table, p4ColRenamed) {
			leftOver++
			t.Errorf("down must leave no renamed column on %s", table)
		}
	}
	for _, table := range p4BackupTables {
		if p4RowCount(t, db, schema, table) == 1 {
			bakRows++
		}
	}

	require.NoError(t, db.Exec(up).Error, "second up after down must succeed")
	reUp := 0
	for _, table := range p4Batch1DrillTables {
		if p4ColumnExists(t, db, schema, table, p4ColRenamed) {
			reUp++
		}
	}
	reUpOK := 0
	if reUp == len(p4Batch1DrillTables) {
		reUpOK = 1
	}

	fmt.Printf("DOWN_RESTORED=%d\n", restored)
	fmt.Printf("DOWN_DEPRECATED_LEFT=%d\n", leftOver)
	fmt.Printf("DOWN_BAK_ROWS=%d\n", bakRows)
	fmt.Printf("REUP_OK=%d\n", reUpOK)

	assert.Equal(t, len(p4Batch1DrillTables), restored)
	assert.Equal(t, 0, leftOver)
	assert.Equal(t, len(p4BackupTables), bakRows)
	assert.Equal(t, 1, reUpOK)
}

// TestTenantIDP4Batch1DriftFailsFast 覆盖迁移的漂移分支：两列并存 → SCHEMA_DRIFT 异常，
// 不猜哪一列是权威（禁止静默通过）。
func TestTenantIDP4Batch1DriftFailsFast(t *testing.T) {
	db, schema := p4OpenScratch(t)
	p4SeedDrillFixture(t, db, schema)

	// 制造漂移：复制一份旧列形状后再加新列（两列并存）。
	require.NoError(t, db.Exec(fmt.Sprintf(`ALTER TABLE %s.brand_configs ADD COLUMN %s UUID`,
		schema, p4ColRenamed)).Error)

	err := db.Exec(p4ReadMigration(t, ".up.sql")).Error
	require.Error(t, err, "up must fail fast on schema drift")
	assert.Contains(t, err.Error(), "SCHEMA_DRIFT", "drift must be reported explicitly, not guessed")
}

// TestTenantIDP4Batch1StartupValidation 覆盖 R4：模型 tag ↔ 实际列、工件登记 9 行、
// bak_* 不登记、断言通道负例可触发。
func TestTenantIDP4Batch1StartupValidation(t *testing.T) {
	db, schema := p4OpenScratch(t)
	p4SeedDrillFixture(t, db, schema)
	require.NoError(t, db.Exec(p4ReadMigration(t, ".up.sql")).Error, "up before validation must succeed")

	// 1) 9 个模型的 gorm tag 必须指向改名列，且 gorm 解析出的有效列名与 scratch 实际列一致。
	tagRenamed := 0
	for _, m := range p4RenameModels {
		stmt := &gorm.Statement{DB: db}
		require.NoError(t, stmt.Parse(m), "parse %T", m)
		field := stmt.Schema.LookUpField("TenantID")
		require.NotNil(t, field, "%T must keep the TenantID field", m)
		assert.Equal(t, p4ColRenamed, field.DBName,
			"%T TenantID must resolve to the renamed column", m)
		assert.True(t, p4ColumnExists(t, db, schema, stmt.Schema.Table, field.DBName),
			"%T effective column %s must exist in the scratch schema", m, field.DBName)
		if field.DBName == p4ColRenamed {
			tagRenamed++
		}
	}
	assert.Equal(t, len(p4RenameModels), tagRenamed, "all 9 models must map TenantID to the renamed column")

	// 2) 启动列校验：9 个模型全部通过（表/列齐备）。
	validateOK := 0
	for _, m := range p4RenameModels {
		require.NoError(t, validateModelColumns(db, m), "validateModelColumns must pass for %T", m)
		validateOK++
	}
	assert.Equal(t, len(p4RenameModels), validateOK)

	// 3) 工件登记：9 行、全部本迁移版本 + 改名列；bak_* 不得登记（pre-only → dev/prod FATAL）。
	rows, backupRows := 0, 0
	var artifacts []migrationArtifact
	for _, a := range defaultMigrationArtifacts {
		if a.Version != 20261128002 {
			continue
		}
		artifacts = append(artifacts, a)
		rows++
		if a.Column != p4ColRenamed {
			t.Errorf("artifact %d %s must assert the renamed column, got %q", a.Version, a.Table, a.Column)
		}
		for _, b := range p4BackupTables {
			if a.Table == b {
				backupRows++
			}
		}
	}
	assert.Equal(t, len(p4Batch1DrillTables)-len(p4BackupTables), rows, "9 rename tables must be registered")
	assert.Equal(t, 0, backupRows, "bak_* must not be registered (pre-only)")
	require.NoError(t, verifyArtifacts(db, 20261128002, artifacts),
		"registered artifacts must match the scratch schema")

	// 4) 负例：把工件列名改成一个不存在的列，断言通道必须报错（否则工件断言等于没有）。
	negative := append([]migrationArtifact{}, artifacts...)
	negative[0].Column = p4ColLegacy + "_p4synthetic_missing"
	negErr := verifyArtifacts(db, 20261128002, negative)
	require.Error(t, negErr, "synthetic missing artifact must fail verification")
	negDetected := 0
	if negErr != nil {
		negDetected = 1
	}

	// 证据 token（R4；由 test 计算，不接受常量替代）。
	fmt.Printf("MODEL_TAG_DEPRECATED=%d\n", tagRenamed)
	fmt.Printf("MODEL_TAG_OLD=%d\n", len(p4RenameModels)-tagRenamed)
	fmt.Printf("EFFECTIVE_COLUMN_DEPRECATED=%d\n", tagRenamed)
	fmt.Printf("VALIDATE_MODELS_OK=%d\n", validateOK)
	fmt.Printf("ARTIFACT_ROWS=%d\n", rows)
	fmt.Printf("ARTIFACT_BAK_ROWS=%d\n", backupRows)
	fmt.Printf("VERIFY_ARTIFACTS_NEG=%d\n", negDetected)
}

// TestTenantIDP4Batch1TenantScope 覆盖 R5：改名列上自动租户作用域仍生效（列名派生自
// field.DBName）；同一连接上旧硬编码写法必须报 42703（红例）。
func TestTenantIDP4Batch1TenantScope(t *testing.T) {
	db, schema := p4OpenScratch(t)
	p4SeedDrillFixture(t, db, schema)
	require.NoError(t, db.Exec(p4ReadMigration(t, ".up.sql")).Error, "up before scope test must succeed")

	scoped, err := gorm.Open(gormPostgres.Open(p4DSN(schema, p4DrillName)), &gorm.Config{})
	require.NoError(t, err)
	registerTenantCallbacks(scoped)

	t1 := context.WithValue(context.Background(), TenantIDKey, p4TenantA)
	t2 := context.WithValue(context.Background(), TenantIDKey, p4TenantB)

	// 注入的列名必须是改名列（SQL 由真实查询构建器生成）。
	sql := scoped.WithContext(t1).ToSQL(func(tx *gorm.DB) *gorm.DB {
		var out []models.BrandConfig
		return tx.Find(&out)
	})
	assert.Contains(t, sql, p4ColRenamed, "auto tenant scope must filter on the renamed column")
	assert.NotContains(t, p4RenamedInsensitive(sql), p4ColLegacy,
		"auto tenant scope must not reference the legacy column")

	greenRows, filterRows := 0, 0
	for i, ctx := range []context.Context{t1, t2} {
		var rows int64
		require.NoError(t, scoped.WithContext(ctx).Model(&models.BrandConfig{}).Count(&rows).Error)
		if i == 0 {
			greenRows = int(rows)
		} else {
			filterRows = int(rows)
		}
	}
	// 无租户键的同一连接必须看到全部 2 行（作用域只在有 tenant 键时注入）。
	var all int64
	require.NoError(t, scoped.Model(&models.BrandConfig{}).Count(&all).Error)
	assert.EqualValues(t, 2, all, "unscoped query must see both fixture rows")
	assert.Equal(t, 1, greenRows, "tenant A scope must see exactly its own row")
	assert.Equal(t, 1, filterRows, "tenant B scope must see exactly its own row")

	// 红例：同一连接上的硬编码旧列名必须报 42703（undefined_column）。
	var legacyCount int64
	err = scoped.Where(p4ColLegacy+" = ?", p4TenantA).Model(&models.BrandConfig{}).Count(&legacyCount).Error
	require.Error(t, err, "legacy hardcoded column must fail after rename")
	assert.Contains(t, err.Error(), "42703",
		"legacy column must surface SQLSTATE 42703, got: %v", err)
	oldLiteralErr := 0
	if err != nil && strings.Contains(err.Error(), "42703") {
		oldLiteralErr = 42703
	}

	// 静态：硬编码列名与零调用辅助函数必须消失（gofmt 后仍可 grep）。
	hardcoded := p4CountInFiles(t, ".", "db.go", `Name: "`+p4ColLegacy+`"`)
	assert.Equal(t, 0, hardcoded, "db.go must not hardcode the tenant column name")
	helpers := p4CountInFiles(t, "..", "", "WithTenantScope") + p4CountInFiles(t, "..", "", "WithTenantContext")
	assert.Equal(t, 0, helpers, "zero-call helpers WithTenantScope/WithTenantContext must be removed")

	helperColumn := ""
	if strings.Contains(sql, p4ColRenamed) && !strings.Contains(p4RenamedInsensitive(sql), p4ColLegacy) {
		helperColumn = p4ColRenamed
	}

	// 证据 token（R5；由 test 计算，不接受常量替代）。
	fmt.Printf("SCOPE_HELPER_COLUMN=%s\n", helperColumn)
	fmt.Printf("SCOPE_GREEN_ROWS=%d\n", greenRows)
	fmt.Printf("SCOPE_FILTER_ROWS=%d\n", filterRows)
	fmt.Printf("SCOPE_OLD_LITERAL_ERR=%d\n", oldLiteralErr)
	fmt.Printf("DB_GO_HARDCODED_COLUMN=%d\n", hardcoded)
	fmt.Printf("ZERO_CALL_HELPERS=%d\n", helpers)
}

// p4RenamedInsensitive 在比较“是否仍引用旧列名”时先把改名列替换掉，
// 避免 tenant_id_deprecated 里包含 tenant_id 子串造成的假命中。
func p4RenamedInsensitive(sql string) string {
	return strings.ReplaceAll(sql, p4ColRenamed, "<renamed>")
}

// p4CountInFiles 统计 dir 下（递归、仅非测试 *.go，可选限定文件名）包含 needle 的行数。
// 测试文件被排除：断言行本身会写辅助函数/列名字面量，计入会让“已删除”断言恒假。
func p4CountInFiles(t *testing.T, dir, onlyFile, needle string) int {
	t.Helper()
	total := 0
	require.NoError(t, filepath.WalkDir(dir, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			if d.Name() == ".git" || d.Name() == "tmp" {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return nil
		}
		if onlyFile != "" && filepath.Base(path) != onlyFile {
			return nil
		}
		body, readErr := os.ReadFile(path)
		if readErr != nil {
			return readErr
		}
		for _, line := range strings.Split(string(body), "\n") {
			if strings.Contains(line, needle) {
				total++
			}
		}
		return nil
	}))
	return total
}
