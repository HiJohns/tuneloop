package database

// #3308（Phase 1B）：Release Data Migration 账本三表
// （data_migration_definitions / data_migration_runs / data_migration_batches）
// 的 DDL、FK/CHECK 约束、定义不可变性、启动校验登记与设计文档一致性。
//
// 隔离：所有 DDL 在一次性 scratch schema 内执行（不改共享库的 public schema；
// 复用 #2360 / #3260 先例：一次性测试库 + 随机 schema + simple_protocol，
// 因为一份迁移文件含多条语句与 `$$` 函数体）。
//
// 严格模式：DM3308_STRICT=1 时连不上库即 t.Fatalf（禁止 t.Skip 出绿证）。
// 每个用例把契约 token 打到 stdout（`DM3308_*=<n>`），由 scripts/verify-3308.sh
// 用 verify_lib_emit 转写；token 名/期望值的唯一源仍是计划 `## Evidence Contract`。

import (
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"
	"gorm.io/gorm/schema"

	"tuneloop-backend/models"
)

// dm3308Migration 是版本号顺延后的实际迁移名（Decision Lock D8：20261211001 已被
// #3328 占用，取下一个空号 20261211002）。
const dm3308Migration = "20261211002_data_migration_ledger_3308"

// dm3308ArtifactVersion 与迁移文件名前缀一致；工件断言按此版本登记。
const dm3308ArtifactVersion = 20261211002

// dm3308DesignDoc 是 DDL 的权威设计文档（R5 三方一致性）。
const dm3308DesignDoc = "docs/ops/release-data-migration.md"

var dm3308Tables = []string{
	"data_migration_definitions",
	"data_migration_runs",
	"data_migration_batches",
}

// dm3308DriftProbe 是 R4 的合成负例模型：与真实 definitions 表同名但多一列，
// 用于证明 validateModelColumns 能检出列漂移（不是恒真断言）。
type dm3308DriftProbe struct {
	Name          string `gorm:"column:name"`
	DriftProbeCol string `gorm:"column:dm3308_drift_probe_col"`
}

func (dm3308DriftProbe) TableName() string { return "data_migration_definitions" }

func dm3308Strict() bool { return os.Getenv("DM3308_STRICT") == "1" }

func dm3308Env(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func dm3308TestDBName() string { return dm3308Env("TUNELOOP_TEST_DB", "tuneloop_test_3308") }

func dm3308DSN(schemaName, dbName string) string {
	if dbName == "" {
		dbName = dm3308TestDBName()
	}
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=disable default_query_exec_mode=simple_protocol",
		dm3308Env("POSTGRES_HOST", "127.0.0.1"),
		dm3308Env("POSTGRES_PORT", "15433"),
		dm3308Env("POSTGRES_USER", "tuneloop_user"),
		os.Getenv("POSTGRES_PASSWORD"),
		dbName,
	)
	if schemaName != "" {
		dsn += " search_path=" + schemaName
	}
	return dsn
}

// dm3308OpenScratch 建一次性测试库（缺失时）+ 随机 schema，返回指向该 schema 的句柄。
func dm3308OpenScratch(t *testing.T) (*gorm.DB, string) {
	t.Helper()
	dbName := dm3308TestDBName()

	admin, err := gorm.Open(gormPostgres.Open(dm3308DSN("", "postgres")), &gorm.Config{})
	if err != nil {
		if dm3308Strict() {
			t.Fatalf("test database unavailable (DM3308_STRICT=1): %v", err)
		}
		t.Skipf("test database not available: %v", err)
	}
	var exists int64
	if err := admin.Raw(`SELECT COUNT(*) FROM pg_database WHERE datname = ?`, dbName).Scan(&exists).Error; err != nil {
		if dm3308Strict() {
			t.Fatalf("cannot inspect pg_database (DM3308_STRICT=1): %v", err)
		}
		t.Skipf("cannot inspect pg_database: %v", err)
	}
	if exists == 0 {
		require.NoError(t, admin.Exec(`CREATE DATABASE "`+strings.ReplaceAll(dbName, `"`, `""`)+`"`).Error,
			"create test database %s", dbName)
	}

	// schema 必须建在目标库里（不是维护库 postgres），否则 search_path 指向不存在的 schema。
	target, err := gorm.Open(gormPostgres.Open(dm3308DSN("", dbName)), &gorm.Config{})
	if err != nil {
		if dm3308Strict() {
			t.Fatalf("test database %s unavailable (DM3308_STRICT=1): %v", dbName, err)
		}
		t.Skipf("test database %s not available: %v", dbName, err)
	}
	schemaName := "dm3308_" + strings.ReplaceAll(uuid.NewString()[:8], "-", "")
	require.NoError(t, target.Exec("CREATE SCHEMA IF NOT EXISTS "+schemaName).Error)

	db, err := gorm.Open(gormPostgres.Open(dm3308DSN(schemaName, dbName)), &gorm.Config{})
	require.NoError(t, err)

	t.Cleanup(func() { _ = target.Exec("DROP SCHEMA IF EXISTS " + schemaName + " CASCADE").Error })
	return db, schemaName
}

func dm3308Emit(name string, value int) { fmt.Printf("%s=%d\n", name, value) }

func dm3308Flag(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func dm3308TableExists(t *testing.T, db *gorm.DB, schemaName, table string) bool {
	t.Helper()
	var n int64
	require.NoError(t, db.Raw(`SELECT COUNT(*) FROM information_schema.tables
        WHERE table_schema = ? AND table_name = ?`, schemaName, table).Scan(&n).Error)
	return n > 0
}

func dm3308FunctionExists(t *testing.T, db *gorm.DB, schemaName, fn string) bool {
	t.Helper()
	var n int64
	require.NoError(t, db.Raw(`SELECT COUNT(*) FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = ? AND p.proname = ?`, schemaName, fn).Scan(&n).Error)
	return n > 0
}

func dm3308TriggerExists(t *testing.T, db *gorm.DB, schemaName, table, trigger string) bool {
	t.Helper()
	var n int64
	require.NoError(t, db.Raw(`SELECT COUNT(*) FROM pg_trigger tg
        JOIN pg_class c ON c.oid = tg.tgrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
       WHERE n.nspname = ? AND c.relname = ? AND tg.tgname = ? AND NOT tg.tgisinternal`,
		schemaName, table, trigger).Scan(&n).Error)
	return n > 0
}

// dm3308SchemaSnapshot 汇总本 schema 的列/约束/触发器，用于判定「二次 up 无变化」。
func dm3308SchemaSnapshot(t *testing.T, db *gorm.DB, schemaName string) string {
	t.Helper()
	var cols, constraints, triggers string
	require.NoError(t, db.Raw(`SELECT COALESCE(string_agg(table_name || '.' || column_name || ':' || data_type, ',' ORDER BY table_name, column_name), '')
        FROM information_schema.columns WHERE table_schema = ?`, schemaName).Scan(&cols).Error)
	require.NoError(t, db.Raw(`SELECT COALESCE(string_agg(conname, ',' ORDER BY conname), '')
        FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace WHERE n.nspname = ?`, schemaName).Scan(&constraints).Error)
	require.NoError(t, db.Raw(`SELECT COALESCE(string_agg(tg.tgname, ',' ORDER BY tg.tgname), '')
        FROM pg_trigger tg
        JOIN pg_class c ON c.oid = tg.tgrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
       WHERE n.nspname = ? AND NOT tg.tgisinternal`, schemaName).Scan(&triggers).Error)
	return cols + "|" + constraints + "|" + triggers
}

// dm3308HasSQLState 判定错误是否携带指定 Postgres SQLSTATE
// （23503 = foreign_key_violation，23514 = check_violation）。
func dm3308HasSQLState(err error, state string) bool {
	return err != nil && strings.Contains(err.Error(), state)
}

// ---------------------------------------------------------------------------
// R1 — 三表 DDL 落地 + up/down 可重复执行
// ---------------------------------------------------------------------------

func TestDataMigrationLedgerDDL_3308(t *testing.T) {
	db, schemaName := dm3308OpenScratch(t)
	up := readMigrationFile(t, dm3308Migration, ".up.sql")
	down := readMigrationFile(t, dm3308Migration, ".down.sql")

	require.NoError(t, db.Exec(up).Error, "first up must succeed")

	defs := dm3308Flag(dm3308TableExists(t, db, schemaName, "data_migration_definitions"))
	runs := dm3308Flag(dm3308TableExists(t, db, schemaName, "data_migration_runs"))
	batches := dm3308Flag(dm3308TableExists(t, db, schemaName, "data_migration_batches"))
	trigger := dm3308Flag(dm3308TriggerExists(t, db, schemaName, "data_migration_definitions", "trg_dm_definitions_immutable_3308"))
	dm3308Emit("DM3308_TABLE_DEFINITIONS", defs)
	dm3308Emit("DM3308_TABLE_RUNS", runs)
	dm3308Emit("DM3308_TABLE_BATCHES", batches)
	dm3308Emit("DM3308_TRIGGER_PRESENT", trigger)

	// 幂等：二次 up 成功且 schema 快照不变。
	before := dm3308SchemaSnapshot(t, db, schemaName)
	secondUpErr := db.Exec(up).Error
	after := dm3308SchemaSnapshot(t, db, schemaName)
	idempotent := dm3308Flag(secondUpErr == nil && before == after)
	dm3308Emit("DM3308_UP_IDEMPOTENT", idempotent)

	// down：三表 + 触发器函数消失，且可重复执行。
	// 先记录观测再断言（含 down 自身失败：FK 未级联时 DROP runs 会报 depends on）。
	downErr := db.Exec(down).Error
	remaining := 0
	for _, table := range dm3308Tables {
		if dm3308TableExists(t, db, schemaName, table) {
			remaining++
		}
	}
	if dm3308FunctionExists(t, db, schemaName, "dm_definitions_immutable_3308") {
		remaining++
	}
	dropped := dm3308Flag(downErr == nil && remaining == 0)
	dm3308Emit("DM3308_DOWN_DROPPED", dropped)
	require.NoError(t, downErr, "down must succeed")

	require.NoError(t, db.Exec(down).Error, "down must be repeatable (idempotent)")

	// down → up 重建成功（触发器随之恢复）。
	rebuildErr := db.Exec(up).Error
	rebuildOK := rebuildErr == nil
	for _, table := range dm3308Tables {
		if !dm3308TableExists(t, db, schemaName, table) {
			rebuildOK = false
		}
	}
	if !dm3308TriggerExists(t, db, schemaName, "data_migration_definitions", "trg_dm_definitions_immutable_3308") {
		rebuildOK = false
	}
	dm3308Emit("DM3308_UP_AFTER_DOWN", dm3308Flag(rebuildOK))

	assert.Equal(t, 1, defs, "data_migration_definitions must exist after up")
	assert.Equal(t, 1, runs, "data_migration_runs must exist after up")
	assert.Equal(t, 1, batches, "data_migration_batches must exist after up")
	assert.Equal(t, 1, trigger, "immutability trigger must exist after up")
	assert.Equal(t, 1, idempotent, "second up must be a no-op (%v)", secondUpErr)
	assert.Equal(t, 1, dropped, "down must drop all three tables and the trigger function")
	require.NoError(t, rebuildErr, "up after down must succeed")
	assert.Equal(t, 1, dm3308Flag(rebuildOK), "up after down must recreate tables + trigger")
}

// ---------------------------------------------------------------------------
// R2 — FK / CHECK 生效（5 条违例 + 1 条合法行）
// ---------------------------------------------------------------------------

func TestDataMigrationLedgerConstraints_3308(t *testing.T) {
	db, _ := dm3308OpenScratch(t)
	require.NoError(t, db.Exec(readMigrationFile(t, dm3308Migration, ".up.sql")).Error)

	const fixtureName = "dm3308_fixture"
	require.NoError(t, db.Exec(
		`INSERT INTO data_migration_definitions (name, data_version, checksum) VALUES (?, ?, ?)`,
		fixtureName, 1, "sha256:fixture").Error)

	// 1) run 的 name 未登记 → FK 23503
	errUnknownName := db.Exec(`INSERT INTO data_migration_runs
        (execution_id, name, data_version, checksum, status, verification_status, started_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)`,
		uuid.NewString(), "dm3308_unknown_definition", 1, "sha256:x", "pending", "pending", time.Now()).Error
	fkRunUnknown := dm3308Flag(dm3308HasSQLState(errUnknownName, "23503"))
	dm3308Emit("DM3308_FK_RUN_UNKNOWN_NAME_BLOCKED", fkRunUnknown)

	// 2) 合法 run（后续 batch/delete 用例的锚点）
	executionID := uuid.NewString()
	validErr := db.Exec(`INSERT INTO data_migration_runs
        (execution_id, name, data_version, checksum, status, verification_status, started_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)`,
		executionID, fixtureName, 1, "sha256:fixture", "applied", "pending", time.Now()).Error
	dm3308Emit("DM3308_VALID_RUN_INSERTED", dm3308Flag(validErr == nil))

	// 3) batch 的 execution_id 不存在 → FK 23503
	errUnknownRun := db.Exec(`INSERT INTO data_migration_batches (execution_id, batch_no, status)
        VALUES (?, ?, ?)`, uuid.NewString(), 1, "running").Error
	fkBatchUnknown := dm3308Flag(dm3308HasSQLState(errUnknownRun, "23503"))
	dm3308Emit("DM3308_FK_BATCH_UNKNOWN_RUN_BLOCKED", fkBatchUnknown)
	require.NoError(t, db.Exec(`INSERT INTO data_migration_batches (execution_id, batch_no, status)
        VALUES (?, ?, ?)`, executionID, 1, "running").Error, "valid batch must be insertable")

	// 4) status 值域外 → CHECK 23514
	errBadStatus := db.Exec(`INSERT INTO data_migration_runs
        (execution_id, name, data_version, checksum, status, verification_status, started_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)`,
		uuid.NewString(), fixtureName, 1, "sha256:fixture", "verified", "pending", time.Now()).Error
	checkStatus := dm3308Flag(dm3308HasSQLState(errBadStatus, "23514"))
	dm3308Emit("DM3308_CHECK_RUN_STATUS_BLOCKED", checkStatus)

	// 5) verification_status 值域外 → CHECK 23514
	errBadVerification := db.Exec(`INSERT INTO data_migration_runs
        (execution_id, name, data_version, checksum, status, verification_status, started_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)`,
		uuid.NewString(), fixtureName, 1, "sha256:fixture", "applied", "verified", time.Now()).Error
	checkVerification := dm3308Flag(dm3308HasSQLState(errBadVerification, "23514"))
	dm3308Emit("DM3308_CHECK_VERIFICATION_STATUS_BLOCKED", checkVerification)

	// 6) 仍被 run 引用的 definition 不可删除 → FK 23503
	errDelete := db.Exec(`DELETE FROM data_migration_definitions WHERE name = ?`, fixtureName).Error
	fkDelete := dm3308Flag(dm3308HasSQLState(errDelete, "23503"))
	dm3308Emit("DM3308_FK_DEFINITION_DELETE_BLOCKED", fkDelete)

	assert.Equal(t, 1, fkRunUnknown, "run with unregistered name must be rejected (23503): %v", errUnknownName)
	require.NoError(t, validErr, "valid run row must be insertable")
	assert.Equal(t, 1, fkBatchUnknown, "batch with unknown execution_id must be rejected (23503): %v", errUnknownRun)
	assert.Equal(t, 1, checkStatus, "status outside the frozen domain must be rejected (23514): %v", errBadStatus)
	assert.Equal(t, 1, checkVerification, "verification_status outside the frozen domain must be rejected (23514): %v", errBadVerification)
	assert.Equal(t, 1, fkDelete, "definition referenced by a run must not be deletable (23503): %v", errDelete)
}

// ---------------------------------------------------------------------------
// R3 — 定义不可变 + 历史执行记录保留
// ---------------------------------------------------------------------------

func TestDataMigrationLedgerImmutability_3308(t *testing.T) {
	db, _ := dm3308OpenScratch(t)
	require.NoError(t, db.Exec(readMigrationFile(t, dm3308Migration, ".up.sql")).Error)

	const fixtureName = "dm3308_fixture"
	artifactPath := "scripts/data-migrations/dm3308_fixture.sql"
	artifactSHA := "sha256:aaaaaaaaaaaaaaaa"
	require.NoError(t, db.Exec(`INSERT INTO data_migration_definitions
        (name, data_version, checksum, artifact_path, artifact_sha256)
        VALUES (?, ?, ?, ?, ?)`, fixtureName, 7, "sha256:fixture", artifactPath, artifactSHA).Error)

	executionID := uuid.NewString()
	require.NoError(t, db.Exec(`INSERT INTO data_migration_runs
        (execution_id, name, data_version, checksum, status, verification_status, started_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)`,
		executionID, fixtureName, 7, "sha256:fixture", "applied", "pending", time.Now()).Error)

	errChecksum := db.Exec(`UPDATE data_migration_definitions SET checksum = ? WHERE name = ?`,
		"sha256:changed", fixtureName).Error
	errArtifact := db.Exec(`UPDATE data_migration_definitions SET artifact_sha256 = ? WHERE name = ?`,
		"sha256:bbbbbbbbbbbbbbbb", fixtureName).Error
	errVersion := db.Exec(`UPDATE data_migration_definitions SET data_version = ? WHERE name = ?`,
		8, fixtureName).Error

	checksumBlocked := dm3308Flag(dm3308HasSQLState(errChecksum, "23514"))
	artifactBlocked := dm3308Flag(dm3308HasSQLState(errArtifact, "23514"))
	versionBlocked := dm3308Flag(dm3308HasSQLState(errVersion, "23514"))
	errcode := dm3308Flag(checksumBlocked == 1 && artifactBlocked == 1 && versionBlocked == 1)
	dm3308Emit("DM3308_UPDATE_CHECKSUM_BLOCKED", checksumBlocked)
	dm3308Emit("DM3308_UPDATE_ARTIFACT_SHA_BLOCKED", artifactBlocked)
	dm3308Emit("DM3308_UPDATE_DATA_VERSION_BLOCKED", versionBlocked)
	dm3308Emit("DM3308_IMMUTABLE_ERRCODE_23514", errcode)

	// 完全等值 UPDATE 放行（幂等重放脚本路径）。
	noopErr := db.Exec(`UPDATE data_migration_definitions SET checksum = checksum WHERE name = ?`, fixtureName).Error
	noopAllowed := dm3308Flag(noopErr == nil)
	dm3308Emit("DM3308_NOOP_UPDATE_ALLOWED", noopAllowed)

	// 历史保留：失败尝试后 runs 行数与定义值均不变。
	var runCount int64
	require.NoError(t, db.Raw(`SELECT COUNT(*) FROM data_migration_runs WHERE name = ?`, fixtureName).Scan(&runCount).Error)
	var runStatus, runChecksum string
	require.NoError(t, db.Raw(`SELECT status, checksum FROM data_migration_runs WHERE execution_id = ?`,
		executionID).Row().Scan(&runStatus, &runChecksum))
	var defChecksum, defArtifact string
	var defVersion int64
	require.NoError(t, db.Raw(`SELECT checksum, artifact_sha256, data_version FROM data_migration_definitions WHERE name = ?`,
		fixtureName).Row().Scan(&defChecksum, &defArtifact, &defVersion))
	historyPreserved := dm3308Flag(runCount == 1 && runStatus == "applied" &&
		runChecksum == "sha256:fixture" && defChecksum == "sha256:fixture" &&
		defArtifact == artifactSHA && defVersion == 7)
	dm3308Emit("DM3308_HISTORY_RUNS_PRESERVED", historyPreserved)

	assert.Equal(t, 1, checksumBlocked, "checksum update must be rejected with 23514: %v", errChecksum)
	assert.Equal(t, 1, artifactBlocked, "artifact_sha256 update must be rejected with 23514: %v", errArtifact)
	assert.Equal(t, 1, versionBlocked, "data_version update must be rejected with 23514: %v", errVersion)
	assert.Equal(t, 1, errcode, "all three blocked updates must raise SQLSTATE 23514")
	assert.Equal(t, 1, noopAllowed, "no-op update (identical row) must be allowed: %v", noopErr)
	assert.Equal(t, 1, historyPreserved, "failed update attempts must not alter runs/definitions")
}

// ---------------------------------------------------------------------------
// R4 — 工件/模型登记 + 列校验（含两条合成负例）
// ---------------------------------------------------------------------------

func TestDataMigrationLedgerRegistration_3308(t *testing.T) {
	db, _ := dm3308OpenScratch(t)
	require.NoError(t, db.Exec(readMigrationFile(t, dm3308Migration, ".up.sql")).Error)

	artifacts := 0
	for _, table := range dm3308Tables {
		if MigrationArtifactRegisteredForTest(dm3308ArtifactVersion, table, "") {
			artifacts++
		}
	}
	dm3308Emit("DM3308_ARTIFACTS_REGISTERED", artifacts)

	registered := map[string]bool{}
	for _, m := range ModelsToValidateForTest() {
		switch m.(type) {
		case *models.DataMigrationDefinition:
			registered["data_migration_definitions"] = true
		case *models.DataMigrationRun:
			registered["data_migration_runs"] = true
		case *models.DataMigrationBatch:
			registered["data_migration_batches"] = true
		}
	}
	dm3308Emit("DM3308_MODELS_REGISTERED", len(registered))

	columnMatches := 0
	for _, m := range []interface{}{
		&models.DataMigrationDefinition{},
		&models.DataMigrationRun{},
		&models.DataMigrationBatch{},
	} {
		if err := validateModelColumns(db, m); err != nil {
			t.Logf("validateModelColumns failed for %T: %v", m, err)
			continue
		}
		columnMatches++
	}
	dm3308Emit("DM3308_MODEL_COLUMNS_MATCH", columnMatches)

	// 负例 1：合成列未登记 → 必须是 false（证明登记查询不是恒真）。
	artifactNegative := dm3308Flag(!MigrationArtifactRegisteredForTest(dm3308ArtifactVersion,
		"data_migration_definitions", "dm3308_drift_probe_col"))
	dm3308Emit("DM3308_ARTIFACT_NEGATIVE_DETECTED", artifactNegative)

	// 负例 2：同名表但多一列的合成模型 → validateModelColumns 必须报缺列。
	driftErr := validateModelColumns(db, &dm3308DriftProbe{})
	modelDrift := dm3308Flag(driftErr != nil && strings.Contains(driftErr.Error(), "dm3308_drift_probe_col"))
	dm3308Emit("DM3308_MODEL_DRIFT_DETECTED", modelDrift)

	assert.Equal(t, 3, artifacts, "three ledger tables must be registered in defaultMigrationArtifacts")
	assert.Equal(t, 3, len(registered), "three ledger models must be registered in modelsToValidate")
	assert.Equal(t, 3, columnMatches, "validateModelColumns must pass for all three ledger models")
	assert.Equal(t, 1, artifactNegative, "synthetic unregistered column must be reported as not registered")
	assert.Equal(t, 1, modelDrift, "synthetic model drift must be detected: %v", driftErr)
}

// ---------------------------------------------------------------------------
// R5 — 设计文档 DDL ↔ 迁移 ↔ 模型 三方一致（含漂移负例）
// ---------------------------------------------------------------------------

// dm3308CreateTableRe 抓取 `CREATE TABLE [IF NOT EXISTS] <name> ( ... );` 的表体。
var dm3308CreateTableRe = regexp.MustCompile(`(?is)CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*\((.*?)\)\s*;`)

func dm3308ParseCreateTables(sqlText string) map[string]map[string]bool {
	out := map[string]map[string]bool{}
	for _, m := range dm3308CreateTableRe.FindAllStringSubmatch(sqlText, -1) {
		table := strings.ToLower(m[1])
		if out[table] == nil {
			out[table] = map[string]bool{}
		}
		for _, raw := range strings.Split(m[2], "\n") {
			line := strings.TrimSpace(raw)
			if line == "" || strings.HasPrefix(line, "--") {
				continue
			}
			upper := strings.ToUpper(line)
			// 只跳过表级约束行，不能误伤同名前缀的列（如 checksum 以 CHECK 开头）。
			if strings.HasPrefix(upper, "CONSTRAINT ") ||
				strings.HasPrefix(upper, "CONSTRAINT\t") ||
				strings.HasPrefix(upper, "PRIMARY KEY") ||
				strings.HasPrefix(upper, "FOREIGN KEY") ||
				strings.HasPrefix(upper, "UNIQUE ") ||
				strings.HasPrefix(upper, "CHECK (") ||
				strings.HasPrefix(upper, "CHECK(") {
				continue
			}
			fields := strings.Fields(line)
			if len(fields) == 0 {
				continue
			}
			out[table][strings.ToLower(strings.Trim(fields[0], `,"`))] = true
		}
	}
	return out
}

func dm3308ModelColumns(model interface{}) map[string]bool {
	typ := reflect.TypeOf(model)
	if typ.Kind() == reflect.Ptr {
		typ = typ.Elem()
	}
	naming := schema.NamingStrategy{}
	cols := map[string]bool{}
	for i := 0; i < typ.NumField(); i++ {
		field := typ.Field(i)
		if !field.IsExported() {
			continue
		}
		tag := field.Tag.Get("gorm")
		if tag == "-" {
			continue
		}
		name := ""
		for _, part := range strings.Split(tag, ";") {
			part = strings.TrimSpace(part)
			if strings.HasPrefix(part, "column:") {
				name = strings.TrimPrefix(part, "column:")
				break
			}
		}
		if name == "" {
			name = naming.ColumnName("", field.Name)
		}
		cols[name] = true
	}
	return cols
}

// dm3308ColumnDiff 返回两个列集合的对称差大小（缺表一侧为 nil → 另一侧全部计入）。
func dm3308ColumnDiff(left, right map[string]bool) int {
	diff := 0
	for column := range left {
		if !right[column] {
			diff++
		}
	}
	for column := range right {
		if !left[column] {
			diff++
		}
	}
	return diff
}

// dm3308DiffDetail 给出对称差的列名（诊断输出，便于定位漂移在哪一侧）。
func dm3308DiffDetail(left, right map[string]bool) string {
	missing, extra := []string{}, []string{}
	for column := range right {
		if !left[column] {
			missing = append(missing, column)
		}
	}
	for column := range left {
		if !right[column] {
			extra = append(extra, column)
		}
	}
	sort.Strings(missing)
	sort.Strings(extra)
	return fmt.Sprintf("missing_in_left=%v extra_in_left=%v", missing, extra)
}

func dm3308ExtractSection(text, startMarker, endMarker string) string {
	start := strings.Index(text, startMarker)
	if start < 0 {
		return ""
	}
	rest := text[start:]
	end := strings.Index(rest[len(startMarker):], endMarker)
	if end < 0 {
		return rest
	}
	return rest[:len(startMarker)+end]
}

// dm3308ExtractSQLFence 取第一个 ```sql 代码块的内容。
func dm3308ExtractSQLFence(text string) string {
	re := regexp.MustCompile("(?s)```sql\\s*\n(.*?)\n```")
	m := re.FindStringSubmatch(text)
	if m == nil {
		return ""
	}
	return m[1]
}

func dm3308ReadDesignDoc(t *testing.T) string {
	t.Helper()
	candidates := []string{}
	if custom := strings.TrimSpace(os.Getenv("DM3308_DESIGN_DOC")); custom != "" {
		candidates = append(candidates, custom)
	}
	candidates = append(candidates,
		dm3308DesignDoc,
		filepath.Join("..", "..", dm3308DesignDoc),
	)
	for _, path := range candidates {
		if b, err := os.ReadFile(path); err == nil {
			return string(b)
		}
	}
	t.Fatalf("design doc not found: %s (tried %v)", dm3308DesignDoc, candidates)
	return ""
}

func TestDataMigrationLedgerDocConsistency_3308(t *testing.T) {
	doc := dm3308ReadDesignDoc(t)
	section := dm3308ExtractSection(doc, "### 2.2", "### 2.3")
	require.NotEmpty(t, section, "design doc §2.2 section must exist")
	docSQL := dm3308ExtractSQLFence(section)
	require.NotEmpty(t, docSQL, "design doc §2.2 must contain a ```sql DDL block")

	migrationSQL := readMigrationFile(t, dm3308Migration, ".up.sql")
	docTables := dm3308ParseCreateTables(docSQL)
	migrationTables := dm3308ParseCreateTables(migrationSQL)

	docTableCount := 0
	docDiff := 0
	for _, table := range dm3308Tables {
		if len(docTables[table]) > 0 {
			docTableCount++
		}
		diff := dm3308ColumnDiff(docTables[table], migrationTables[table])
		if diff != 0 {
			t.Logf("doc/migration column drift on %s: %s", table, dm3308DiffDetail(docTables[table], migrationTables[table]))
		}
		docDiff += diff
	}
	dm3308Emit("DM3308_DOC_TABLES", docTableCount)
	dm3308Emit("DM3308_DOC_DDL_COLUMN_DIFF", docDiff)

	modelTables := map[string]map[string]bool{
		"data_migration_definitions": dm3308ModelColumns(&models.DataMigrationDefinition{}),
		"data_migration_runs":        dm3308ModelColumns(&models.DataMigrationRun{}),
		"data_migration_batches":     dm3308ModelColumns(&models.DataMigrationBatch{}),
	}
	modelDiff := 0
	for _, table := range dm3308Tables {
		diff := dm3308ColumnDiff(modelTables[table], migrationTables[table])
		if diff != 0 {
			t.Logf("model/migration column drift on %s: %s", table, dm3308DiffDetail(modelTables[table], migrationTables[table]))
		}
		modelDiff += diff
	}
	dm3308Emit("DM3308_MODEL_DDL_COLUMN_DIFF", modelDiff)

	triggerDocumented := dm3308Flag(strings.Contains(doc, "trg_dm_definitions_immutable_3308") &&
		strings.Contains(doc, "23514"))
	dm3308Emit("DM3308_DOC_TRIGGER_DOCUMENTED", triggerDocumented)

	// 负例：在文档 DDL 副本的 definitions 表里追加一列，比较器必须检出漂移。
	drifted := strings.Replace(docSQL, "artifact_sha256 VARCHAR(128),",
		"artifact_sha256 VARCHAR(128),\n    drift_probe_col TEXT,", 1)
	require.NotEqual(t, docSQL, drifted, "negative fixture must alter the doc DDL")
	driftTables := dm3308ParseCreateTables(drifted)
	driftDiff := 0
	for _, table := range dm3308Tables {
		driftDiff += dm3308ColumnDiff(driftTables[table], migrationTables[table])
	}
	docDrift := dm3308Flag(driftDiff > 0)
	dm3308Emit("DM3308_DOC_DRIFT_DETECTED", docDrift)

	assert.Equal(t, 3, docTableCount, "design doc §2.2 must define all three ledger tables")
	assert.Equal(t, 0, docDiff, "design doc §2.2 columns must equal the migration columns")
	assert.Equal(t, 0, modelDiff, "ledger model columns must equal the migration columns")
	assert.Equal(t, 1, triggerDocumented,
		"design doc must document the immutability trigger name and SQLSTATE 23514")
	assert.Equal(t, 1, docDrift, "column drift negative fixture must be detected")
}
