package database

// #3260 R5：sites.type 枚举归一迁移（20261209001_site_type_enum_3256）的演练。
//
// 证据行（Accepted Plan R5）：
//   - up：''/NULL/'直营店' → direct；'加盟店' → franchise；transit/direct/franchise 保留
//   - 未知值（partner）→ fail-fast，错误消息列出 id，且整批原子回滚（5 行未变）
//   - 幂等：二次 up 无变化；down：direct→直营店、franchise→加盟店、transit 不变
//   - 不新增 sites.type 上的 CHECK 约束（D-6）
//
// 隔离：所有 DDL 在一次性 scratch schema 内执行（不改共享库；#2360 先例）。
// 严格模式：SITE_TYPE_MIG_STRICT=1 时连不上库即 t.Fatalf（禁止 t.Skip 出绿证）。

import (
	"database/sql"
	"fmt"
	"os"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"
)

const siteTypeMigration3260 = "20261209001_site_type_enum_3256"

const siteTypeBaseDDL3260 = `
CREATE TABLE sites (
    id        TEXT PRIMARY KEY,
    tenant_id TEXT,
    name      TEXT,
    type      TEXT
);
`

func siteTypeMIGStrict3260() bool { return os.Getenv("SITE_TYPE_MIG_STRICT") == "1" }

func siteTypeMIGEnv3260(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func siteTypeMIGDSN3260(schema, dbName string) string {
	if dbName == "" {
		dbName = siteTypeMIGEnv3260("TUNELOOP_TEST_DB", "tuneloop_test_3260")
	}
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=disable default_query_exec_mode=simple_protocol",
		siteTypeMIGEnv3260("POSTGRES_HOST", "127.0.0.1"),
		siteTypeMIGEnv3260("POSTGRES_PORT", "15433"),
		siteTypeMIGEnv3260("POSTGRES_USER", "tuneloop_user"),
		os.Getenv("POSTGRES_PASSWORD"),
		dbName,
	)
	if schema != "" {
		dsn += " search_path=" + schema
	}
	return dsn
}

// siteTypeMIGOpenScratch3260 建独立 schema 并创建最小 sites 表。
func siteTypeMIGOpenScratch3260(t *testing.T) (*gorm.DB, string) {
	t.Helper()
	dbName := siteTypeMIGEnv3260("TUNELOOP_TEST_DB", "tuneloop_test_3260")

	admin, err := gorm.Open(gormPostgres.Open(siteTypeMIGDSN3260("", "postgres")), &gorm.Config{})
	if err != nil {
		if siteTypeMIGStrict3260() {
			t.Fatalf("test database unavailable: %v", err)
		}
		t.Skipf("test database not available: %v", err)
	}
	var exists int64
	require.NoError(t, admin.Raw(`SELECT COUNT(*) FROM pg_database WHERE datname = ?`, dbName).Scan(&exists).Error)
	if exists == 0 {
		require.NoError(t, admin.Exec(`CREATE DATABASE "`+strings.ReplaceAll(dbName, `"`, `""`)+`"`).Error)
	}

	// schema 必须建在目标库里（不是维护库 postgres），否则 search_path 指向不存在的 schema。
	target, err := gorm.Open(gormPostgres.Open(siteTypeMIGDSN3260("", dbName)), &gorm.Config{})
	require.NoError(t, err)
	schema := "site_type_3260_" + strings.ReplaceAll(uuid.NewString()[:8], "-", "")
	require.NoError(t, target.Exec("CREATE SCHEMA IF NOT EXISTS "+schema).Error)

	db, err := gorm.Open(gormPostgres.Open(siteTypeMIGDSN3260(schema, dbName)), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.Exec(siteTypeBaseDDL3260).Error)

	t.Cleanup(func() { _ = target.Exec("DROP SCHEMA IF EXISTS " + schema + " CASCADE").Error })
	return db, schema
}

func siteTypeMIGInsert3260(t *testing.T, db *gorm.DB, id, name string, typ *string) {
	t.Helper()
	require.NoError(t, db.Exec(
		`INSERT INTO sites (id, tenant_id, name, type) VALUES (?, ?, ?, ?)`,
		id, "tenant-3260", name, typ,
	).Error)
}

func siteTypeMIGType3260(t *testing.T, db *gorm.DB, id string) string {
	t.Helper()
	var typ sql.NullString
	require.NoError(t, db.Raw(`SELECT type FROM sites WHERE id = ?`, id).Row().Scan(&typ))
	if !typ.Valid {
		return "<null>"
	}
	return typ.String
}

func TestMigrationSiteTypeEnum_3260(t *testing.T) {
	db, _ := siteTypeMIGOpenScratch3260(t)
	up := readMigrationFile(t, siteTypeMigration3260, ".up.sql")
	down := readMigrationFile(t, siteTypeMigration3260, ".down.sql")

	empty := ""
	zhDirect := "直营店"
	zhFranchise := "加盟店"
	transit := "transit"
	direct := "direct"
	franchise := "franchise"

	siteTypeMIGInsert3260(t, db, "st-empty", "空串", &empty)
	siteTypeMIGInsert3260(t, db, "st-null", "NULL", nil)
	siteTypeMIGInsert3260(t, db, "st-zh-direct", "中文直营", &zhDirect)
	siteTypeMIGInsert3260(t, db, "st-zh-franchise", "中文加盟", &zhFranchise)
	siteTypeMIGInsert3260(t, db, "st-transit", "中转", &transit)
	siteTypeMIGInsert3260(t, db, "st-direct", "直营", &direct)
	siteTypeMIGInsert3260(t, db, "st-franchise", "加盟", &franchise)

	require.NoError(t, db.Exec(up).Error, "first up must succeed")

	normalizedEmpty := 0
	if siteTypeMIGType3260(t, db, "st-empty") == "direct" && siteTypeMIGType3260(t, db, "st-null") == "direct" {
		normalizedEmpty = 1
	}
	normalizedZhDirect := 0
	if siteTypeMIGType3260(t, db, "st-zh-direct") == "direct" {
		normalizedZhDirect = 1
	}
	normalizedZhFranchise := 0
	if siteTypeMIGType3260(t, db, "st-zh-franchise") == "franchise" {
		normalizedZhFranchise = 1
	}
	keptTransit := 0
	if siteTypeMIGType3260(t, db, "st-transit") == "transit" {
		keptTransit = 1
	}
	keptDirect := 0
	if siteTypeMIGType3260(t, db, "st-direct") == "direct" {
		keptDirect = 1
	}
	keptFranchise := 0
	if siteTypeMIGType3260(t, db, "st-franchise") == "franchise" {
		keptFranchise = 1
	}

	// 幂等：二次 up 后快照不变。
	var before, after string
	require.NoError(t, db.Raw(`SELECT string_agg(type, ',' ORDER BY id) FROM sites`).Scan(&before).Error)
	require.NoError(t, db.Exec(up).Error, "second up must succeed (idempotent)")
	require.NoError(t, db.Raw(`SELECT string_agg(type, ',' ORDER BY id) FROM sites`).Scan(&after).Error)
	idempotent := 0
	if before == after {
		idempotent = 1
	}

	// 无 CHECK 约束（D-6）。
	var checkCount int64
	require.NoError(t, db.Raw(`SELECT count(*) FROM pg_constraint c
        JOIN pg_class t ON t.oid = c.conrelid
        JOIN pg_namespace n ON n.oid = t.relnamespace
       WHERE n.nspname = current_schema() AND t.relname = 'sites' AND c.contype = 'c'`).Scan(&checkCount).Error)

	// down：direct→直营店、franchise→加盟店、transit 不变。
	require.NoError(t, db.Exec(down).Error, "down must succeed")
	downOK := 0
	if siteTypeMIGType3260(t, db, "st-direct") == "直营店" &&
		siteTypeMIGType3260(t, db, "st-franchise") == "加盟店" &&
		siteTypeMIGType3260(t, db, "st-transit") == "transit" {
		downOK = 1
	}

	// 未知值：另一 scratch schema，up 必须失败且整批原子回滚。
	dbUnknown, _ := siteTypeMIGOpenScratch3260(t)
	empty2 := ""
	zhDirect2 := "直营店"
	zhFranchise2 := "加盟店"
	partner := "partner"
	siteTypeMIGInsert3260(t, dbUnknown, "un-empty-1", "空串1", &empty2)
	siteTypeMIGInsert3260(t, dbUnknown, "un-empty-2", "空串2", &empty2)
	siteTypeMIGInsert3260(t, dbUnknown, "un-zh-direct-1", "中文直营1", &zhDirect2)
	siteTypeMIGInsert3260(t, dbUnknown, "un-zh-direct-2", "中文直营2", &zhDirect2)
	siteTypeMIGInsert3260(t, dbUnknown, "un-zh-franchise", "中文加盟", &zhFranchise2)
	siteTypeMIGInsert3260(t, dbUnknown, "un-partner", "合作店", &partner)

	unknownErr := dbUnknown.Exec(up).Error
	unknownFailed := 0
	unknownListedID := 0
	if unknownErr != nil {
		unknownFailed = 1
		if strings.Contains(unknownErr.Error(), "un-partner") {
			unknownListedID = 1
		}
	}
	var atomicRows int64
	require.NoError(t, dbUnknown.Raw(`SELECT count(*) FROM sites
        WHERE type IS NULL OR btrim(type) IN ('', '直营店', '加盟店')`).Scan(&atomicRows).Error)

	fmt.Printf("MIG_NORMALIZED_EMPTY=%d\n", normalizedEmpty)
	fmt.Printf("MIG_NORMALIZED_ZH_DIRECT=%d\n", normalizedZhDirect)
	fmt.Printf("MIG_NORMALIZED_ZH_FRANCHISE=%d\n", normalizedZhFranchise)
	fmt.Printf("MIG_KEPT_TRANSIT=%d\n", keptTransit)
	fmt.Printf("MIG_KEPT_DIRECT=%d\n", keptDirect)
	fmt.Printf("MIG_KEPT_FRANCHISE=%d\n", keptFranchise)
	fmt.Printf("MIG_IDEMPOTENT_OK=%d\n", idempotent)
	fmt.Printf("MIG_UNKNOWN_FAILED=%d\n", unknownFailed)
	fmt.Printf("MIG_UNKNOWN_LISTED_ID=%d\n", unknownListedID)
	fmt.Printf("MIG_UNKNOWN_ATOMIC_ROWS=%d\n", atomicRows)
	fmt.Printf("MIG_DOWN_OK=%d\n", downOK)
	fmt.Printf("MIG_NO_CHECK_CONSTRAINT=%d\n", checkCount)

	assert.Equal(t, int64(0), checkCount, "migration must not add CHECK constraints on sites.type")
}
