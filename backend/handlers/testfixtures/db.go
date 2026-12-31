package testfixtures

import (
	"fmt"
	"os"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"gorm.io/gorm"
	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/stretchr/testify/require"
)

// All business tables used by integration tests. Kept in one place so
// every flow test gets the same isolated schema (Phase 1a, #1583).
// Order matters: referenced tables (level/category/site) must be created
// before referencing tables (instrument) so GORM can build FKs.
var allTables = []interface{}{
	&models.InstrumentLevel{},
	&models.Category{},
	&models.Site{},
	&models.Tenant{},
	&models.Banner{},
	&models.MallImage{},
	&models.InvoiceApplication{},
	&models.MaintenanceWorker{},
	&models.SiteMember{},
	&models.SiteMemberTransferRequest{}, // #3623: 网点成员转出申请
	&models.MerchantMember{},            // #2064: 账户管理 personnel_type 员工判定依赖
	&models.StaffInvite{},    // #2114: 邀请与成员管理测试
	&models.Instrument{},
	&models.Order{},
	&models.OrderTermVersion{},
	&models.ReferralCommission{},
	&models.PaymentSession{},
	&models.SessionOrderLink{},
	&models.Notification{},
	&models.UserAddress{},
	&models.Merchant{},
	&models.ElectronicContract{},
	&models.OrderLog{},
	&models.OrderStatusHistory{},
	&models.AuditLog{},

	&models.Settlement{},
	&models.SettlementCalculation{},
	&models.OrderRefundRecord{},
	&models.OrderPaymentRecord{},
	&models.PointsTransaction{},
	&models.User{},
	&models.Guarantor{},
	&models.OrderGuarantor{},
	&models.PointBatch{},            // #1947 Sub-D: 乐币批次
	&models.PointBatchConsumption{}, // #1947 Sub-D: 批次扣减留痕
	&models.FaceCaptureBatch{},      // #1789 T1: 核身批次表
	&models.ForwardingSession{},     // #1934: 受控中转转发会话
	&models.TransitShippingFee{},    // #1934: 中转物流费分段
	&models.MediaAsset{},            // #1790 T2: 媒体资产注册表（face_capture GC 豁免）
	&models.DamageReport{},
	&models.MembershipGiftRatio{},
	&models.GiftPolicy{},
	&models.PricingTemplate{},
	&models.MerchantPricingConfig{},
	&models.PointsPolicy{},
	&models.MerchantSettlementConfig{},
	&models.SettlementReceiverAuth{}, // #3817: personal receiver QR auth sessions
	&models.SystemSetting{},
	&models.PromoPlan{},
	&models.Referral{},
	&models.MembershipLevel{},
	&models.MembershipLevelBenefit{}, // #1830: 会员权益行
	&models.DiscountPolicy{},
	&models.DiscountCode{},
	&models.DiscountCodeUsage{},
	&models.ConfirmationSession{},
	&models.InstrumentPromoOverride{}, // #1863: rent_to_own tests
	&models.RepairRecord{},            // #1866 T3: ListRecords queries repair_records
	&models.RepairRequest{},           // #1881: v3 staff/tech authorization tests
	&models.RepairLogisticsFee{},      // #1942: 维修服务分段物流费
	&models.RepairReview{},            // #1942: 维修服务评价
	&models.InstrumentLossRecord{},    // #1948: 乐器丢失台账
	&models.TechnicianProfile{},       // #1974 T1: 师傅档案
	&models.UserInstrument{},          // #1880: create ownership tests
	&models.RepairRequestRecord{},     // #1881: createRepairRecord writes
	&models.RepairQuote{},             // #1881: quote visibility tests
	&models.RepairTransitOrder{},      // #1881: transit process/relay tests
	&models.TransitRoute{},            // #1881: transit fan-out query
	&models.InstrumentMedia{},         // #1889: InspectReturn writes return photos
	&models.MaintenanceTicket{},       // #1886: legacy table retained (AutoMigrate kept; business refs removed)
	&models.PendingOrder{},            // #2041/#2255: 待提交订单缓存表（归属测试）
	&models.Appeal{},                  // #2260: 申诉归属写入测试
	&models.Coupon{},                  // #1901: test-coupon points basis (OREZ/ENO)
	&models.RegistrationSession{},     // #1902: registration session flow tests
	&models.Property{},                // #1902: instrument property flow tests
	&models.PropertyOption{},          // #1902: instrument property flow tests
	&models.InstrumentProperty{},      // #1902: instrument property flow tests
	&models.TenantUserProfile{},       // #3299: 组织昵称（租户级用户资料）
	&models.AgreementTemplate{},       // #3428: 担保协议模板（平台级，无外键）
	&models.OrderAgreement{},          // #3428: 订单担保协议（order_id 唯一）
	&models.AgreementReviewLog{},      // #3428: 协议上传/审核留痕（append-only）
}

var (
	sharedTestDB   *gorm.DB
	sharedTestOnce sync.Once
	sharedTestErr  error
)

// GetTestDB returns the process-wide singleton test DB pool (#2284).
func GetTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	sharedTestOnce.Do(func() {
		config := database.LoadConfig()
		sharedTestDB, sharedTestErr = database.InitDB(config)
		if sharedTestErr == nil && sharedTestDB != nil {
			if sqlDB, err := sharedTestDB.DB(); err == nil {
				sqlDB.SetMaxOpenConns(8)
				sqlDB.SetMaxIdleConns(4)
			}
			// #2443 Rev.5：严格 schema 下 users.membership_level_id 有 FK，旧夹具常只写
			// intPtr(1)/&level2 而不建行。统一在 User 创建前惰性 seed（单一口径，仅测试库）。
			if err := sharedTestDB.Callback().Create().Before("gorm:create").
				Register("testfixtures:ensure_membership_level", ensureUserMembershipLevel); err != nil {
				sharedTestErr = err
			}
		}
	})
	if sharedTestErr != nil || sharedTestDB == nil {
		if os.Getenv("TUNELOOP_TEST_ALLOW_SKIP") == "1" {
			t.Skipf("test database not available: %v", sharedTestErr)
			return nil
		}
		t.Fatalf("test database unavailable: %v", sharedTestErr)
		return nil
	}
	// #2288: 每个用例一个独立的 *gorm.DB 实例（共享同一 sql.DB 池），
	// 避免 Session/回调配置在用例间互相污染。
	instance := sharedTestDB.Session(&gorm.Session{})
	database.SetDB(instance)
	return instance
}

// ReconnectTestDB rebuilds the process-wide test pool. A test that recreates the
// run database from the template (e.g. the #3339 DDL-fallback guard) must call
// this afterwards: DROP DATABASE ... WITH (FORCE) kills the pooled connections
// and the next query would fail with SQLSTATE 57P01.
func ReconnectTestDB() error {
	if sharedTestDB != nil {
		if sqlDB, err := sharedTestDB.DB(); err == nil {
			_ = sqlDB.Close()
		}
	}
	config := database.LoadConfig()
	db, err := database.InitDB(config)
	if err != nil {
		return fmt.Errorf("reconnect test db: %w", err)
	}
	if sqlDB, err := db.DB(); err == nil {
		sqlDB.SetMaxOpenConns(8)
		sqlDB.SetMaxIdleConns(4)
	}
	if err := db.Callback().Create().Before("gorm:create").
		Register("testfixtures:ensure_membership_level", ensureUserMembershipLevel); err != nil {
		return fmt.Errorf("reconnect test db callback: %w", err)
	}
	sharedTestDB = db
	sharedTestErr = nil
	// database.GetDB() may still hold the closed instance; publish a usable one.
	database.SetDB(db.Session(&gorm.Session{}))
	return nil
}

// ---------------------------------------------------------------------------
// #3339: per-test reset hot path.
//
// SetupTestDB used to probe every model with Migrator().HasTable (~90 models x 2
// round trips: CurrentDatabase + information_schema count) and ResetTestDB probed
// every public table with `SELECT 1 FROM "<t>" LIMIT 1` (~90 round trips, ~654
// call sites). Both are now single statements that return the same table sets.
// Reset semantics are unchanged: TRUNCATE ... RESTART IDENTITY CASCADE, same
// lock_timeout, same leaked-connection retry, same seed.
// ---------------------------------------------------------------------------

var (
	resetPerfMu       sync.RWMutex
	resetPerfObserver func(phase string, d time.Duration)
)

// SetPerfPhaseObserver installs a per-phase timing hook used by the #3339
// profiling fixture. Pass nil to disable. Only tests set this; it is a
// measurement hook, not a behaviour switch.
func SetPerfPhaseObserver(fn func(phase string, d time.Duration)) {
	resetPerfMu.Lock()
	resetPerfObserver = fn
	resetPerfMu.Unlock()
}

func observeResetPhase(phase string, start time.Time) {
	resetPerfMu.RLock()
	observer := resetPerfObserver
	resetPerfMu.RUnlock()
	if observer != nil {
		observer(phase, time.Since(start))
	}
}

var (
	expectedTablesOnce sync.Once
	expectedTables     []string
	expectedTablesErr  error
)

// expectedTableNames resolves allTables to physical table names. GORM parses the
// naming strategy in memory, so this needs neither a connection nor a query.
func expectedTableNames(db *gorm.DB) ([]string, error) {
	expectedTablesOnce.Do(func() {
		seen := make(map[string]struct{}, len(allTables))
		names := make([]string, 0, len(allTables))
		for _, model := range allTables {
			stmt := &gorm.Statement{DB: db}
			if err := stmt.Parse(model); err != nil {
				expectedTablesErr = fmt.Errorf("resolve table for %T: %w", model, err)
				break
			}
			if stmt.Schema == nil || stmt.Schema.Table == "" {
				expectedTablesErr = fmt.Errorf("resolve table for %T: empty schema", model)
				break
			}
			if _, dup := seen[stmt.Schema.Table]; dup {
				continue
			}
			seen[stmt.Schema.Table] = struct{}{}
			names = append(names, stmt.Schema.Table)
		}
		if expectedTablesErr != nil {
			// Fail-closed (DDL fallback every reset) is correct but slow: never
			// let a broken model list go unreported.
			fmt.Fprintf(os.Stderr, "testfixtures: expected table resolution failed: %v\n", expectedTablesErr)
			return
		}
		expectedTables = names
	})
	return expectedTables, expectedTablesErr
}

// allExpectedTablesExist reports whether every model table exists in the current
// search_path. Any failure (parse error, query error, short result) reports
// "not complete" so the caller keeps the fail-closed DDL fallback.
func allExpectedTablesExist(db *gorm.DB) bool {
	names, err := expectedTableNames(db)
	if err != nil || len(names) == 0 {
		return false
	}
	placeholders := make([]string, len(names))
	args := make([]interface{}, len(names))
	for i, name := range names {
		placeholders[i] = "?"
		args[i] = name
	}
	var found []string
	query := `SELECT DISTINCT table_name FROM information_schema.tables
		WHERE table_schema = ANY (current_schemas(false))
		  AND table_name IN (` + strings.Join(placeholders, ", ") + `)`
	if err := db.Raw(query, args...).Scan(&found).Error; err != nil {
		return false
	}
	return len(found) >= len(names)
}

// nonEmptyTables returns the subset of tables that currently hold at least one
// row, using a single statement instead of one SELECT per table (#3339).
func nonEmptyTables(db *gorm.DB, tables []string) ([]string, error) {
	if len(tables) == 0 {
		return nil, nil
	}
	var b strings.Builder
	for i, table := range tables {
		if i > 0 {
			b.WriteString(" UNION ALL ")
		}
		b.WriteString("SELECT '")
		b.WriteString(strings.ReplaceAll(table, "'", "''"))
		b.WriteString("' AS t WHERE EXISTS (SELECT 1 FROM \"")
		b.WriteString(strings.ReplaceAll(table, `"`, `""`))
		b.WriteString("\" LIMIT 1)")
	}
	var nonEmpty []string
	query := `SELECT t FROM (` + b.String() + `) s`
	if err := db.Raw(query).Scan(&nonEmpty).Error; err != nil {
		return nil, err
	}
	return nonEmpty, nil
}

func SetupTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	totalStart := time.Now()
	db := GetTestDB(t)
	if db == nil {
		return nil
	}

	// #2288: 上一个用例若泄漏未关闭的事务，DDL（DROP/CREATE INDEX）会无限等待。
	// 测试串行执行，因此 idle-in-transaction 必为已结束用例的残留 → 终止连接释放锁。
	// #2336: aborted transactions report state='idle in transaction (aborted)';
	// an exact match left them holding locks and made the next TRUNCATE hang.
	db.Exec(`SELECT pg_terminate_backend(pid) FROM pg_stat_activity
		WHERE datname = current_database() AND state LIKE 'idle in transaction%'
		  AND pid <> pg_backend_pid()`)

	// #2288: 表已存在时用 TRUNCATE 代替 DROP/CREATE（快 10x+，避免全量超过 10m）。
	// #3339: 逐表 HasTable（每表 2 次往返）合并为一次 information_schema 查询；
	// 查询失败或表集合不完整一律走原 DDL 兜底（fail-closed）。
	probeStart := time.Now()
	allExist := allExpectedTablesExist(db)
	observeResetPhase("schema_probe", probeStart)
	if allExist {
		ResetTestDB(t)
		observeResetPhase("total", totalStart)
		return db
	}

	// #1721: DropTable 按序删除会被外键阻止（残留导致 CreateTable 报 already
	// exists）——用 CASCADE 原生清理全部业务表。
	var tables []string
	db.Raw(`SELECT tablename FROM pg_tables WHERE schemaname = 'public'`).Scan(&tables)
	for _, tb := range tables {
		if err := db.Exec(`DROP TABLE IF EXISTS "` + tb + `" CASCADE`).Error; err != nil {
			t.Logf("warning: drop table %s: %v", tb, err)
		}
	}
	for _, table := range allTables {
		require.NoError(t, db.Migrator().CreateTable(table))
	}
	// #2262: invoice link table (created by SQL migration, no GORM model).
	require.NoError(t, db.Exec(`CREATE TABLE IF NOT EXISTS invoice_application_orders (
		application_id uuid NOT NULL,
		order_id uuid NOT NULL,
		UNIQUE (application_id, order_id)
	)`).Error)
	// iam_sub has -:migration tag and is excluded from CreateTable.
	if !db.Migrator().HasColumn(&models.User{}, "iam_sub") {
		require.NoError(t, db.Exec(`ALTER TABLE users ADD COLUMN iam_sub varchar(255)`).Error)
	}
	observeResetPhase("total", totalStart)
	return db
}

// NewTenantIDs returns a unique tenant/org/user triple per call so
// parallel tests never collide on the shared test DB. seed must be a
// 12-char hex string (e.g. "a1b2c3d4e5f6"); the trailing digit selects
// tenant/org/user variants.
func NewTenantIDs(seed string) (tenantID, orgID, userID string) {
	base := "00000000-0000-4000-8000-" + seed
	return base[:35] + "1", base[:35] + "2", base[:35] + "3"
}

// ResetTestDB 清空全部 public 表并重置自增（#2271）。要求表已由 SetupTestDB 创建。
func ResetTestDB(t *testing.T) {
	t.Helper()
	db := database.GetDB()
	var tables []string
	if err := db.Raw(`SELECT tablename FROM pg_tables WHERE schemaname = 'public'`).Scan(&tables).Error; err != nil {
		t.Fatalf("reset test db: list tables: %v", err)
	}
	if len(tables) == 0 {
		return
	}
	// #2336: truncating all ~85 tables costs ~1s per call (and there are ~765
	// tests). Most tables are empty in any given test, so only truncate those
	// that actually contain rows. CASCADE still covers FK-referencing tables.
	// #3339: the per-table `SELECT 1 ... LIMIT 1` probe (~85 round trips) is one
	// statement now. A failing probe is conservative: every table is truncated,
	// which is exactly the old behaviour (a failing probe kept the table).
	probeStart := time.Now()
	nonEmpty, probeErr := nonEmptyTables(db, tables)
	if probeErr != nil {
		t.Logf("reset test db: empty-table probe failed (%v); truncating all %d tables", probeErr, len(tables))
		nonEmpty = tables
	}
	quoted := make([]string, 0, len(nonEmpty))
	for _, tb := range nonEmpty {
		quoted = append(quoted, `"`+tb+`"`)
	}
	observeResetPhase("empty_probe", probeStart)
	if len(quoted) == 0 {
		seedStart := time.Now()
		SeedTemplateBaseline(db)
		observeResetPhase("seed", seedStart)
		return
	}
	truncateSQL := `TRUNCATE TABLE ` + strings.Join(quoted, ", ") + ` RESTART IDENTITY CASCADE`
	truncate := func() error {
		// #2336: lock_timeout must be set on the SAME session as TRUNCATE
		// (database/sql does not pin a connection across Exec calls).
		tx := db.Begin()
		if tx.Error != nil {
			return tx.Error
		}
		if err := tx.Exec(`SET LOCAL lock_timeout = '20s'`).Error; err != nil {
			tx.Rollback()
			return err
		}
		if err := tx.Exec(truncateSQL).Error; err != nil {
			tx.Rollback()
			return err
		}
		return tx.Commit().Error
	}
	// A leaked connection (active or idle-in-transaction) can hold locks that
	// make TRUNCATE wait forever. Fail fast, report the blockers, terminate the
	// leaked backends (tests are serial) and retry once.
	truncateStart := time.Now()
	err := truncate()
	if err != nil {
		var blockers []struct {
			PID   int
			State string
			Query string
		}
		db.Raw(`SELECT pid, state, left(query, 120) AS query FROM pg_stat_activity
			WHERE datname = current_database() AND pid <> pg_backend_pid()`).Scan(&blockers)
		t.Logf("reset test db: truncate blocked (%v); backends=%+v", err, blockers)
		db.Exec(`SELECT pg_terminate_backend(pid) FROM pg_stat_activity
			WHERE datname = current_database() AND pid <> pg_backend_pid()`)
		if retryErr := truncate(); retryErr != nil {
			t.Fatalf("reset test db: truncate after terminating leaked backends: %v (first: %v)", retryErr, err)
		}
	}
	observeResetPhase("truncate", truncateStart)
	seedStart := time.Now()
	SeedTemplateBaseline(db)
	observeResetPhase("seed", seedStart)
}

// ensureUserMembershipLevel 在插入 users 前确保 membership_levels 行存在（幂等）。
// 仅注册在测试库连接上；生产不受影响。
func ensureUserMembershipLevel(db *gorm.DB) {
	if db.Statement == nil || db.Statement.Schema == nil || db.Statement.Schema.Table != "users" {
		return
	}
	rv := reflect.Indirect(reflect.ValueOf(db.Statement.Dest))
	ensure := func(v reflect.Value) {
		if v.Kind() != reflect.Struct {
			return
		}
		f := v.FieldByName("MembershipLevelID")
		if !f.IsValid() || f.Kind() != reflect.Ptr || f.IsNil() {
			return
		}
		id := int(f.Elem().Int())
		if id <= 0 {
			return
		}
		db.Exec(`INSERT INTO membership_levels (id, name, min_amount) VALUES (?, ?, 0)
			ON CONFLICT (id) DO NOTHING`, id, "test-level")
	}
	switch rv.Kind() {
	case reflect.Struct:
		ensure(rv)
	case reflect.Slice:
		for i := 0; i < rv.Len(); i++ {
			ensure(rv.Index(i))
		}
	}
}
