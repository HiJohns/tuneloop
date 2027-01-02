package database

import (
	"context"
	"fmt"
	"log"
	"os"
	"reflect"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"tuneloop-backend/models"

	"github.com/golang-migrate/migrate/v4"
	"github.com/golang-migrate/migrate/v4/database/postgres"
	_ "github.com/golang-migrate/migrate/v4/source/file"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"github.com/joho/godotenv"
)

type contextKey string

const (
	TenantIDKey contextKey = "tenant_id"
	OrgIDKey    contextKey = "org_id"
	UserIDKey   contextKey = "user_id"
	RoleKey     contextKey = "role"
	IsOwnerKey  contextKey = "is_owner"
	// #2261（P3 B3）：显式租户范围模式标记——设置后 addTenantScope 不再自动注入
	// tenant_id 过滤（调用方必须已显式按商户 org / membership 过滤）。
	// 逐域迁移：先为该域补显式过滤，再在请求上下文打此标记。
	ExplicitTenantScopeKey contextKey = "explicit_tenant_scope_only"
)

var dbInstance *gorm.DB

func init() {
	// 尝试多个可能的 .env 文件位置
	envPaths := []string{
		".env",       // 当前目录
		"../.env",    // 父目录（从 backend/ 运行时）
		"../../.env", // 更上级目录
	}

	for _, path := range envPaths {
		if err := godotenv.Load(path); err == nil {
			fmt.Printf("[DEBUG] Loaded .env from: %s\n", path)
			return
		}
	}

	// 如果都找不到，尝试默认位置（可能失败）
	godotenv.Load()
	fmt.Println("[WARNING] No .env file found in common paths")
}

type TenantScopedModel interface {
	SetTenantID(string)
	SetOrgID(string)
}

func registerTenantCallbacks(db *gorm.DB) {
	callback := db.Callback()

	callback.Create().Before("gorm:create").Register("tenant:before_create", setTenantIDFromContext)
	callback.Update().Before("gorm:update").Register("tenant:before_update", setTenantIDFromContext)
	callback.Query().Before("gorm:query").Register("tenant:before_query", addTenantScope)
	callback.Delete().Before("gorm:delete").Register("tenant:before_delete", addTenantScope)
}

func setTenantIDFromContext(db *gorm.DB) {
	if db.Statement.Error != nil || db.Statement.Context == nil {
		return
	}

	tenantID := GetTenantIDFromContext(db.Statement.Context)
	if tenantID == "" {
		return
	}

	if db.Statement.Schema != nil {
		if field := db.Statement.Schema.LookUpField("TenantID"); field != nil {
			if _, isZero := field.ValueOf(db.Statement.Context, db.Statement.ReflectValue); isZero {
				field.Set(db.Statement.Context, db.Statement.ReflectValue, tenantID)
			}
		}

		if field := db.Statement.Schema.LookUpField("OrgID"); field != nil {
			if orgID := GetOrgIDFromContext(db.Statement.Context); orgID != "" {
				if _, isZero := field.ValueOf(db.Statement.Context, db.Statement.ReflectValue); isZero {
					field.Set(db.Statement.Context, db.Statement.ReflectValue, orgID)
				}
			}
		}
	}
}

func addTenantScope(db *gorm.DB) {
	if db.Statement.Error != nil || db.Statement.Context == nil {
		return
	}
	// #2261（P3 B3）：显式模式——调用方已做商户 org/membership 过滤，跳过自动注入。
	if IsExplicitTenantScopeOnly(db.Statement.Context) {
		return
	}

	tenantID := GetTenantIDFromContext(db.Statement.Context)
	if tenantID == "" {
		return
	}

	if db.Statement.Schema != nil {
		if field := db.Statement.Schema.LookUpField("TenantID"); field != nil {
			// #2643（P4 批 1）：列名以 gorm tag 为唯一来源（field.DBName），
			// 不再硬编码列名——改名列（tenant_id → tenant_id_deprecated）
			// 后自动作用域必须继续命中新列，否则过滤静默失效（R5 红例）。
			db.Statement.AddClause(clause.Where{Exprs: []clause.Expression{
				clause.Eq{Column: clause.Column{Table: db.Statement.Table, Name: field.DBName}, Value: tenantID},
			}})
			observeAutoTenantScope(db.Statement.Table)
		}
	}
}

// #2261（P3 B3 观察期）：按表首次自动注入时记一条日志，用于枚举真实消费面。
// no-op 行为：仅日志，不改变任何查询语义。
var tenantScopeObservedTables sync.Map

func observeAutoTenantScope(table string) {
	if table == "" {
		return
	}
	if _, loaded := tenantScopeObservedTables.LoadOrStore(table, struct{}{}); !loaded {
		log.Printf("[TenantScope][observe] auto-scope injected for table=%s (add explicit scope, then set ExplicitTenantScopeOnly)", table)
	}
}

// ExplicitTenantScopeOnly marks ctx so addTenantScope skips the automatic
// tenant_id filter (#2261). Callers MUST already scope by merchant org /
// membership; otherwise isolation would be lost.
func ExplicitTenantScopeOnly(ctx context.Context) context.Context {
	return context.WithValue(ctx, ExplicitTenantScopeKey, true)
}

// IsExplicitTenantScopeOnly reports whether ctx opted out of auto tenant scope.
func IsExplicitTenantScopeOnly(ctx context.Context) bool {
	v, _ := ctx.Value(ExplicitTenantScopeKey).(bool)
	return v
}

type Config struct {
	Host     string
	Port     string
	User     string
	Password string
	DBName   string
	SSLMode  string
}

func LoadConfig() *Config {
	config := &Config{
		Host:     getEnv("POSTGRES_HOST", "localhost"),
		Port:     getEnv("POSTGRES_PORT", "5432"),
		User:     getEnv("POSTGRES_USER", "tuneloop"),
		Password: getEnv("POSTGRES_PASSWORD", ""),
		DBName:   getEnv("TUNELOOP_DB", "tuneloop"),
		SSLMode:  getEnv("DB_SSLMODE", "disable"),
	}

	log.Printf("[DB] Configuration loaded: host=%s port=%s user=%s dbname=%s sslmode=%s",
		config.Host, config.Port, config.User, config.DBName, config.SSLMode)

	return config
}

func getEnv(key, defaultValue string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return defaultValue
}

func InitDB(cfg *Config) (*gorm.DB, error) {
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=%s",
		cfg.Host, cfg.Port, cfg.User, cfg.Password, cfg.DBName, cfg.SSLMode)
	// #2288: 测试库共享连接池时，DDL 会使 pgx 缓存的 prepared statement 失效
	// （SQLSTATE 0A000: cached plan must not change result type）→ 测试进程显式关闭缓存。
	if os.Getenv("TUNELOOP_DB_SIMPLE_PROTOCOL") == "1" {
		dsn += " default_query_exec_mode=simple_protocol"
	}

	log.Printf("[DB] Connecting: host=%s port=%s user=%s dbname=%s",
		cfg.Host, cfg.Port, cfg.User, cfg.DBName)

	db, err := gorm.Open(gormPostgres.Open(dsn), &gorm.Config{})
	if err != nil {
		return nil, fmt.Errorf("failed to connect to database: %w", err)
	}

	log.Printf("[DB] Connected to database '%s'", cfg.DBName)

	registerTenantCallbacks(db)

	return db, nil
}

func SetTenantID(ctx context.Context, tenantID string) context.Context {
	return context.WithValue(ctx, TenantIDKey, tenantID)
}

// IdentityCtx returns a copy of ctx with an empty tenant claim so the tenant
// scoping callbacks (addTenantScope) skip the tenant_id filter.
//
// Use ONLY for identity-keyed self lookups (GET/PUT /users/me): the query is
// keyed by the globally-unique iam_sub from a validated JWT, while the local
// users row of a self-registered user carries tenant_id=zero-UUID. Under a
// staff-context JWT (tid=<org tenant>) the auto-scope would filter the row
// out — GET fell back to the minimal shape (『路人』) and PUT silently wrote
// 0 rows (#2077 Phase 2 / #2078).
func IdentityCtx(ctx context.Context) context.Context {
	return context.WithValue(ctx, TenantIDKey, "")
}

func SetOrgID(ctx context.Context, orgID string) context.Context {
	return context.WithValue(ctx, OrgIDKey, orgID)
}

func GetTenantIDFromContext(ctx context.Context) string {
	if tid, ok := ctx.Value(TenantIDKey).(string); ok {
		return tid
	}
	return ""
}

func GetOrgIDFromContext(ctx context.Context) string {
	if oid, ok := ctx.Value(OrgIDKey).(string); ok {
		return oid
	}
	return ""
}

func RunMigrations(db *gorm.DB) error {
	sqlDB, err := db.DB()
	if err != nil {
		return fmt.Errorf("failed to get sql.DB: %w", err)
	}

	driver, err := postgres.WithInstance(sqlDB, &postgres.Config{})
	if err != nil {
		return fmt.Errorf("failed to create postgres driver: %w", err)
	}

	migrationPath := os.Getenv("MIGRATION_PATH")
	if migrationPath == "" {
		migrationPath = "./database/migrations"
	}

	m, err := migrate.NewWithDatabaseInstance(
		"file://"+migrationPath,
		"postgres", driver)
	if err != nil {
		return fmt.Errorf("failed to create migrate instance: %w", err)
	}

	if err := m.Up(); err != nil && err != migrate.ErrNoChange {
		return fmt.Errorf("failed to run migrations: %w", err)
	}

	return nil
}

// RunMigrationsWithLogging runs database migrations with detailed logging
// migrationsDir is the on-disk migration source directory (relative to the
// service working directory).
const migrationsDir = "database/migrations"

// maxLocalMigrationVersion scans the migration directory and returns the
// highest numeric filename prefix. Supports legacy 3-digit names
// (031_add_photo_tables.up.sql) and timestamp names (20260914001_...).
// Empty directory or no match -> (0, nil).
func maxLocalMigrationVersion(dir string) (uint, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return 0, fmt.Errorf("read migrations dir %s: %w", dir, err)
	}
	var max uint
	re := regexp.MustCompile(`^([0-9]+)_`)
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		m := re.FindStringSubmatch(e.Name())
		if m == nil {
			continue
		}
		n, err := strconv.ParseUint(m[1], 10, 64)
		if err != nil {
			continue
		}
		if uint(n) > max {
			max = uint(n)
		}
	}
	return max, nil
}

// checkPackageFreshness aborts when the database schema version is ahead of
// the newest migration shipped in this package (#1913 停机根因 / #1929 防御)。
func checkPackageFreshness(dbVersion, localMax uint) error {
	if dbVersion > localMax {
		return fmt.Errorf("database schema is AHEAD of this build (db=%d, package max=%d) — this package is outdated; deploy a package containing migration %d or later", dbVersion, localMax, dbVersion)
	}
	return nil
}

func RunMigrationsWithLogging(db *gorm.DB) error {
	sqlDB, err := db.DB()
	if err != nil {
		return fmt.Errorf("failed to get sql.DB: %w", err)
	}

	driver, err := postgres.WithInstance(sqlDB, &postgres.Config{})
	if err != nil {
		return fmt.Errorf("failed to create postgres driver: %w", err)
	}

	currentVersion, dirty, err := driver.Version()
	if err != nil && err != migrate.ErrNilVersion {
		return fmt.Errorf("failed to get current version: %w", err)
	}

	fmt.Printf("Current database version: %d, Dirty: %v\n", currentVersion, dirty)

	// #1929: 包过期防御 —— DB schema 超前于本包迁移目录时，在 m.Up() 前显式报错
	// （避免 golang-migrate 抛出的晦涩错误，并明确告知"包过期"）。
	localMax, err := maxLocalMigrationVersion(migrationsDir)
	if err != nil {
		return fmt.Errorf("package freshness check failed: %w", err)
	}
	if err := checkPackageFreshness(uint(currentVersion), localMax); err != nil {
		return err
	}

	m, err := migrate.NewWithDatabaseInstance(
		"file://database/migrations",
		"postgres", driver)
	if err != nil {
		return fmt.Errorf("failed to create migrate instance: %w", err)
	}

	if dirty {
		fmt.Printf("Warning: Database is in dirty state at version %d. Attempting to fix...\n", currentVersion)
		// Force the version to clear the dirty flag - this assumes the migration
		// partially succeeded and we want to retry from this version
		if err := m.Force(int(currentVersion)); err != nil {
			return fmt.Errorf("failed to force version %d: %w", currentVersion, err)
		}
		fmt.Printf("✓ Cleared dirty flag for version %d\n", currentVersion)
	}

	versionBefore, _, _ := driver.Version()

	if err := m.Up(); err != nil {
		if err == migrate.ErrNoChange {
			fmt.Println("✓ No new migrations to apply. Database is up to date.")
			return nil
		}
		return fmt.Errorf("failed to run migrations: %w", err)
	}

	versionAfter, _, _ := driver.Version()

	if versionAfter > versionBefore {
		fmt.Printf("✓ Successfully applied migrations: %d → %d\n", versionBefore, versionAfter)
	}

	return nil
}

// BootstrapDatabase ensures database is ready with all migrations applied
func BootstrapDatabase(db *gorm.DB) error {
	fmt.Println("Bootstrapping database...")

	if err := RunMigrationsWithLogging(db); err != nil {
		return fmt.Errorf("database bootstrap failed: %w", err)
	}

	// 验证关键表结构
	if err := validateDatabaseSchema(db); err != nil {
		return fmt.Errorf("database schema validation failed: %w", err)
	}

	// #1986：迁移记录 ↔ 实表工件交叉校验（记录已应用但工件缺失 → fail-fast）。
	if err := verifyMigrationArtifacts(db); err != nil {
		return fmt.Errorf("migration artifact verification failed: %w", err)
	}
	fmt.Println("✓ Migration artifact verification passed")

	fmt.Println("✓ Database bootstrap completed successfully")
	return nil
}

// migrationArtifact 断言：当 schema_migrations 版本 ≥ Version 时，Table 必须存在
// （Column 非空时还要求该列存在）。用于捕获「迁移记录已应用但实表工件缺失」的快照
// 库不一致（#1986/#1913；如预生产 orders.order_no 曾缺失）。
type migrationArtifact struct {
	Version uint
	Table   string
	Column  string
	Desc    string
}

// defaultMigrationArtifacts 关键工件清单；新增迁移时必须同步登记（AGENTS.md 迁移纪律）。
var defaultMigrationArtifacts = []migrationArtifact{
	{20260917007, "orders", "order_no", "业务订单号列"},
	{20260917008, "technician_profiles", "", "维修师傅档案表"},
	{20260917009, "invoice_applications", "invoice_type", "发票类型列"},
	{20260917009, "invoice_applications", "title", "发票抬头列"},
	{20260917009, "invoice_applications", "tax_number", "税号列"},
	{20260917010, "point_batches", "", "乐币批次表"},
	{20260917010, "point_batch_consumptions", "", "批次扣减留痕表"},
	{20260917011, "gift_policies", "referral_ratio", "裂变比例列"},
	{20260917011, "gift_policies", "referral_reg_points", "邀请奖乐币列"},
	{20260921001, "orders", "delivery_address", "收货地址列（并入 orders，#2010 S1）"},
	{20260922001, "staff_invites", "", "员工邀请码表（#2031 邀请制自助加入）"},
	{20260922002, "site_members", "roles", "网点成员多重角色列（#2034）"},
	{20260923001, "pending_orders", "", "待提交订单缓存表（#2041）"},
	{20260924001, "staff_invites", "invitee_user_id", "邀请通知被邀请人列（#2052）"},
	{20261024001, "order_term_versions", "", "订单期限版本表（#2282 P4a）"},
	{20261025001, "order_refund_records", "order_id", "退款流水订单锚（#2278）"},
	{20261025002, "settlement_calculations", "ledger_version", "结算计算幂等键（#2282 P4b）"},
	{20261025003, "orders", "referral_level_id", "下单推荐人等级快照（#2282 P4c）"},
	{20261025003, "referral_commissions", "", "返点幂等台账（#2282 P4c）"},
	{20261105001, "order_payment_records", "side_effect_status", "支付 side effect 状态（#2308）"},
	{20261105001, "order_payment_records", "side_effect_error", "支付 side effect 错误（#2308）"},
	{20261105001, "order_payment_records", "side_effect_attempts", "支付 side effect 尝试次数（#2308）"},
	{20261215001, "order_payment_records", "gift_points_used", "支付记录乐币抵扣列（#3521）"},
	{20261217001, "order_logs", "detail", "订单日志结构化明细列（#3516）"},
	{20261218002, "site_member_transfer_requests", "", "网点成员转出申请表（#3623）"},
	{20261218002, "site_member_transfer_requests", "status", "转出申请状态列（#3623）"},
	{20261218002, "site_member_transfer_requests", "merchant_org_id", "转出申请商户组织锚列（#3623）"},
	{20260924002, "users", "intro_letter_url", "介绍信列（#2057 裁定3）"},
	{20260925001, "users", "bio", "全员富文本简介列（#2073）"},
	{20260927001, "repair_requests", "quote_material_cents", "维修报价料钱列（#2085）"},
	{20260928001, "repair_requests", "quote_decline_reason", "拒绝报价理由列（#2093）"},
	{20260928001, "repair_requests", "quote_decline_note", "拒绝报价备注列（#2093）"},
	{20261001001, "staff_invites", "kind", "邀请类型列（#2114）"},
	{20261001001, "staff_invites", "requested_by", "邀请申请发起人列（#2114）"},
	{20261001001, "staff_invites", "approved_by", "邀请申请审批人列（#2114）"},
	{20261001001, "staff_invites", "reject_reason", "拒绝原因列（#2114）"},
	{20261001001, "staff_invites", "invitee_identifier", "未注册被邀请人标识列（#2114）"},
	{20261002001, "repair_requests", "receive_photos", "收货拍照留档列（#2116）"},
	{20261002001, "repair_requests", "received_by", "收货人列（#2116）"},
	{20261002001, "repair_requests", "received_at", "收货时间列（#2116）"},
	{20261012001, "mall_images", "", "商城图片表（#2210）"},
	{20261108001, "instruments", "deposit_reduced", "差额押金列（#2321）"},
	{20261108001, "orders", "deposit_tier", "押金档位快照列（#2321）"},
	{20261112001, "orders", "credit_state", "支付分信用状态列（#2327 S2）"},
	{20261112001, "orders", "credit_risk_amount_cents", "支付分风险金额列（#2327 S2）"},
	{20261112001, "orders", "credit_service_order_no", "支付分服务订单号列（#2327 S2）"},
	{20261112001, "orders", "credit_assessed_at", "支付分评估时间列（#2327 S2）"},
	{20261112002, "orders", "credit_package", "支付分拉起凭证列（#2327 S3b）"},
	{20261112002, "orders", "credit_package_expire_at", "支付分凭证过期时间列（#2327 S3b）"},
	{20261112003, "orders", "deposit_credit_path", "下单信用路径列（#2327 S3b）"},
	{20261108001, "orders", "deposit_full", "全额押金快照列（#2321）"},
	{20261108001, "orders", "deposit_reduced", "差额押金快照列（#2321）"},
	// #2360（#2268）：结算版本化 + 支付分配账本 + 子动作账本。缺任一工件会因
	// schema_migrations 已记录但实列缺失而 FATAL（#1986 教训）。
	{20261116001, "settlement_calculations", "settlement_version", "结算版本列（#2360）"},
	{20261116001, "settlement_calculations", "status", "结算状态机列（#2360）"},
	{20261116001, "settlement_calculations", "algorithm_version", "算法版本列（#2360）"},
	{20261116001, "settlement_calculations", "ratio_num", "比例分子列（#2360）"},
	{20261116001, "settlement_calculations", "ratio_den", "比例分母列（#2360）"},
	{20261116001, "settlement_calculations", "ratio_source", "比例来源列（#2360）"},
	{20261116001, "settlement_calculations", "calculated_at", "计算时间列（#2360）"},
	{20261116001, "settlement_calculations", "accounts_json", "分账户明细列（#2360）"},
	{20261116001, "settlement_calculations", "rent_cash_paid_net_cents", "租金现金净实收列（#2360）"},
	{20261116001, "settlement_calculations", "deposit_cash_collected_net_cents", "押金累计净收款列（#2360）"},
	{20261116001, "settlement_calculations", "deposit_held_cents", "持有押金列（#2360）"},
	{20261116001, "settlement_calculations", "overdue_penalty_cents", "逾期罚金列（#2360）"},
	{20261116001, "settlement_calculations", "damage_fee_cents", "定损费列（#2360）"},
	{20261116001, "settlement_calculations", "logistics_fee_cents", "物流费列（#2360）"},
	{20261116001, "settlement_calculations", "damage_report_id", "定损凭证列（#2360）"},
	{20261116001, "settlement_calculations", "logistics_ref", "物流凭证列（#2360）"},
	{20261116001, "settlement_calculations", "pricing_policy_snapshot", "价格规则快照列（#2360）"},
	{20261116001, "settlement_calculations", "pricing_policy_version", "价格规则版本列（#2360）"},
	{20261116001, "settlement_calculations", "legacy_marker", "历史数据标记列（#2360）"},
	{20261116001, "order_payment_allocations", "", "支付分配账本表（#2360）"},
	{20261116001, "settlement_action_ledger", "", "结算子动作账本表（#2360）"},
	// #2361（#2268）：冲正/差额版本化，旧行 superseded、新行 supersedes 指向旧行。
	{20261117001, "settlement_calculations", "supersedes", "结算冲正来源列（#2361）"},
	// #2456：PC 后台 idle timeout 会话表（仅 PC 入口写入）。
	{20261123001, "pc_sessions", "", "PC 会话 idle 超时表（#2456）"},
	// #2626：users.roles = 派生自 IAM 的功能角色多值镜像（users.role 为派生主角色）。
	{20261128001, "users", "roles", "用户功能角色镜像列（#2626，派生自 IAM）"},
	// #3817：分账个人接收方扫码授权会话表 + 分账配置展示列。
	{20261230003, "settlement_receiver_auths", "", "分账接收方扫码授权会话表"},
	{20261230003, "merchant_settlement_configs", "receiver_name", "分账接收方名称列"},
	{20261230003, "merchant_settlement_configs", "receiver_account_masked", "分账接收方脱敏标识列"},
	// #2773：IAM 孤儿台账（CreateUser 回滚 purge 失败：bind_failed/local_tx_failed）。
	{20261202001, "iam_orphan_records", "", "IAM 孤儿台账表（#2773）"},
	// #3308：Release Data Migration 账本三表（Phase 1B，20261211002 migration）。
	// 版本 20261211001 已被 #3328 占用，本单按 Decision Lock D8 顺延到下一个空号。
	{20261211002, "data_migration_definitions", "", "数据迁移定义账本表（#3308）"},
	{20261211002, "data_migration_runs", "", "数据迁移执行账本表（#3308）"},
	{20261211002, "data_migration_batches", "", "数据迁移批次断点表（#3308）"},
	// #3299：组织昵称（用户 × 租户）表。
	// 版本按「创建日期 + 序号」取 20261212001：20261211001 已被 #3328 占用，
	// 且必须严格大于 origin/develop 最大版本，否则已跑过高版本的库会跳过本迁移。
	{20261212001, "tenant_user_profiles", "", "组织昵称表（#3299）"},
	// #3428：担保协议三表 + 状态/签署件列。登记缺失会让「schema_migrations 已记录
	// 但实表/列缺失」的快照库静默漂移（#1986 教训）。
	{20261213001, "agreement_templates", "", "担保协议模板表（#3428）"},
	{20261213001, "order_agreements", "", "订单担保协议表（#3428）"},
	{20261213001, "agreement_review_logs", "", "协议上传与审核留痕表（#3428）"},
	{20261213001, "order_agreements", "status", "协议审核状态列（#3428）"},
	{20261213001, "order_agreements", "signed_sha256", "签署件摘要列（#3428）"},
	// #3622：维修服务加价类型/说明列（缺登记会让快照库缺列却启动通过，见 #1986）。
	{20261218001, "repair_requests", "adjust_type", "维修服务加价类型列（#3622）"},
	{20261218001, "repair_requests", "adjust_note", "维修服务加价说明列（#3622）"},
	// #3662：维修服务加价拆分（新工时费/新物料费）。缺登记会让快照库缺列却启动通过（#1986）。
	{20261219001, "repair_requests", "adjust_labor_cents", "维修服务加价后新工时费列（#3662）"},
	{20261219001, "repair_requests", "adjust_material_cents", "维修服务加价后新物料费列（#3662）"},
	// #3656：维修工单创建人列（可空，历史不回填）。
	{20261220001, "repair_requests", "created_by", "维修工单创建人列（#3656）"},
	// #3727：维修服务返程地址列（保留 001 历史迁移，002 将 service_address 重命名为 return_address）。
	{20261224002, "repair_requests", "return_address", "维修服务返程地址列（#3727）"},
	// #3876：实名认证合并审核会话/Token CAS 列（缺登记会让快照库缺列却启动通过，见 #1986）。
	{20270102001, "face_capture_batches", "includes_second_doc", "合并审核含第二证件标记列（#3876）"},
	{20270102001, "face_capture_batches", "review_session_token_hash", "审核会话 Token 摘要列（#3876）"},
	{20270102001, "face_capture_batches", "review_session_expires_at", "审核会话 Token 过期列（#3876）"},
	{20270102001, "face_capture_batches", "reviewer_id", "审核会话审核员列（#3876）"},
	{20270102001, "face_capture_batches", "review_opened_at", "审核会话打开时间列（#3876）"},
	{20270102001, "face_capture_batches", "primary_decision", "身份证行级决策列（#3876）"},
	{20270102001, "face_capture_batches", "second_doc_decision", "第二证件行级决策列（#3876）"},
	{20270102001, "face_capture_batches", "primary_reject_code", "身份证拒绝码列（#3876）"},
	{20270102001, "face_capture_batches", "primary_reject_reason", "身份证拒绝理由列（#3876）"},
	{20270102001, "face_capture_batches", "second_doc_reject_code", "第二证件拒绝码列（#3876）"},
	{20270102001, "face_capture_batches", "second_doc_reject_reason", "第二证件拒绝理由列（#3876）"},
	// #3720：维修服务加价后新物流费列（缺登记会让快照库缺列却启动通过，见 #1986）。
	// 版本号在集成合并时由 20261224001 顺延为 20261225001（20261224001 已被 #3727 占用）。
	{20261225001, "repair_requests", "adjust_logistics_cents", "维修服务加价后新物流费列（#3720）"},
	// #3824：通知受众上下文列（缺登记会让快照库缺列却启动通过，见 #1986）。
	{20261230001, "notifications", "audience", "通知受众上下文列（#3824）"},
	// #3827：审核完成后身份媒体清理任务表 + media_assets.content_sha256。
	{20261230002, "identity_media_purge_tasks", "", "身份媒体清理任务表（#3827）"},
	{20261230002, "media_assets", "content_sha256", "媒体内容摘要列（#3827）"},
	// #3880：支付记录合单支付总单号列（缺登记会让快照库缺列却启动通过，见 #1986）。
	{20270102001, "order_payment_records", "combine_out_trade_no", "合单支付商户订单号列（#3880）"},
	// #3827 (2027-01-03 口径)：实名证件照 3 年受限归档台账 + 自拍清理前缀列。
	{20270103001, "identity_media_archives", "", "实名证件照归档台账（#3827 2027-01-03 口径）"},
	{20270103001, "identity_media_purge_tasks", "purge_prefix", "自拍清理前缀列（#3827）"},
}

// p4Batch1RenameTables 是 #2643（P4-S2 批 1）改名列的表清单，与迁移
// 20261128002 的 ARRAY 逐表一致（来源：docs/ops/tenant-id-p4-inventory.md §4）。
//
// bak_2211_* 不在此列：它们只存在于预生产，登记工件会让 dev/prod 在
// schema_migrations 版本 ≥ 20261128002 后因「表缺失」启动 FATAL（Decision Lock D4）。
var p4Batch1RenameTables = []string{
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

// p4Batch1Artifacts 由单一表名清单生成 9 条列断言（避免 9 份近似字面量各自漂移）：
// 表存在但 tenant_id_deprecated 缺失 = 快照/重放漂移 → 启动 FATAL（#1986 教训）。
func p4Batch1Artifacts() []migrationArtifact {
	arts := make([]migrationArtifact, 0, len(p4Batch1RenameTables))
	for _, table := range p4Batch1RenameTables {
		arts = append(arts, migrationArtifact{
			Version: 20261128002,
			Table:   table,
			Column:  "tenant_id_deprecated",
			Desc:    "tenant_id P4 批 1 改名（#2643）",
		})
	}
	return arts
}

func init() {
	defaultMigrationArtifacts = append(defaultMigrationArtifacts, p4Batch1Artifacts()...)
}

// verifyArtifacts 纯逻辑（便于单测）：对 version ≥ a.Version 的工件断言存在。
func verifyArtifacts(db *gorm.DB, version uint, arts []migrationArtifact) error {
	for _, a := range arts {
		if version < a.Version {
			continue
		}
		if a.Column != "" {
			var n int64
			if err := db.Raw(`SELECT COUNT(*) FROM information_schema.columns WHERE table_name = ? AND column_name = ?`, a.Table, a.Column).Scan(&n).Error; err != nil {
				return fmt.Errorf("check column %s.%s: %w", a.Table, a.Column, err)
			}
			if n == 0 {
				return fmt.Errorf("migration %d recorded applied but column %s.%s is missing (%s) — snapshot/schema drift, replay the migration artifacts", a.Version, a.Table, a.Column, a.Desc)
			}
			continue
		}
		var n int64
		if err := db.Raw(`SELECT COUNT(*) FROM information_schema.tables WHERE table_name = ?`, a.Table).Scan(&n).Error; err != nil {
			return fmt.Errorf("check table %s: %w", a.Table, err)
		}
		if n == 0 {
			return fmt.Errorf("migration %d recorded applied but table %s is missing (%s) — snapshot/schema drift, replay the migration artifacts", a.Version, a.Table, a.Desc)
		}
	}
	return nil
}

// verifyMigrationArtifacts 读取当前迁移版本并校验关键工件（版本不可读时不阻塞启动）。
func verifyMigrationArtifacts(db *gorm.DB) error {
	version, _, _, err := CheckMigrationsStatus(db)
	if err != nil {
		fmt.Printf("Warning: cannot read migration status for artifact check: %v\n", err)
		return nil
	}
	return verifyArtifacts(db, version, defaultMigrationArtifacts)
}

// modelTableName returns the table name for a given model struct.
// It uses GORM's naming strategy, except for models with a custom TableName() method.
func modelTableName(db *gorm.DB, instance interface{}) string {
	typ := reflect.TypeOf(instance)
	if typ.Kind() == reflect.Ptr {
		typ = typ.Elem()
	}

	switch typ.Name() {
	case "OrderStatusHistory":
		return "order_status_history"
	case "AuditLog":
		return "audit_logs"
	default:
		stmt := &gorm.Statement{DB: db}
		if err := stmt.Parse(instance); err == nil && stmt.Schema != nil {
			return stmt.Schema.Table
		}
		return db.NamingStrategy.TableName(typ.Name())
	}
}

// validateModelColumns checks that all columns defined in the gorm tags
// of a model struct exist in the database table.
func validateModelColumns(db *gorm.DB, instance interface{}) error {
	typ := reflect.TypeOf(instance)
	if typ.Kind() == reflect.Ptr {
		typ = typ.Elem()
	}

	tableName := modelTableName(db, instance)

	var tableExists int64
	if err := db.Raw(`SELECT COUNT(*) FROM information_schema.tables WHERE table_name = ?`, tableName).Scan(&tableExists).Error; err != nil {
		return fmt.Errorf("failed to check table %s: %w", tableName, err)
	}
	if tableExists == 0 {
		// #1716: a missing table for a persistence model is a hard failure —
		// the migration is missing (models without a table previously slipped
		// through silently; see merchant_members/damage_reports incidents).
		// Exempt known non-persisted/deprecated models so startup still works.
		switch tableName {
		case "confirmation_sessions", "labels":
			return nil // intentionally non-persisted
		}
		return fmt.Errorf("table %q for model %s is missing — a migration is required (models must have matching up/down SQL)", tableName, typ.Name())
	}

	var expectedCols []string
	for i := 0; i < typ.NumField(); i++ {
		field := typ.Field(i)
		if !field.IsExported() {
			continue
		}

		gormTag := field.Tag.Get("gorm")
		if gormTag == "-" || strings.Contains(gormTag, "-:migration") {
			continue
		}

		// Skip GORM relationship fields (pointer to another model struct, e.g. *InstrumentLevel)
		if field.Type.Kind() == reflect.Ptr && field.Type.Elem().Kind() == reflect.Struct && field.Type.Elem() != reflect.TypeOf(time.Time{}) {
			continue
		}

		columnName := db.NamingStrategy.ColumnName("", field.Name)
		if gormTag != "" {
			for _, part := range strings.Split(gormTag, ";") {
				part = strings.TrimSpace(part)
				if strings.HasPrefix(part, "column:") {
					columnName = strings.TrimPrefix(part, "column:")
					break
				}
			}
		}
		expectedCols = append(expectedCols, columnName)
	}

	if len(expectedCols) == 0 {
		return nil
	}

	var colCount int64
	if err := db.Raw(`SELECT COUNT(*) FROM information_schema.columns WHERE table_name = ? AND column_name IN (?)`, tableName, expectedCols).Scan(&colCount).Error; err != nil {
		return fmt.Errorf("failed to check columns for table %s: %w", tableName, err)
	}

	if colCount != int64(len(expectedCols)) {
		for _, col := range expectedCols {
			var exists int64
			db.Raw(`SELECT COUNT(*) FROM information_schema.columns WHERE table_name = ? AND column_name = ?`, tableName, col).Scan(&exists)
			if exists == 0 {
				return fmt.Errorf("schema validation failed: table %s missing column %s", tableName, col)
			}
		}
	}

	return nil
}

// modelsToValidate 是启动时 schema 校验的完整持久化模型清单（#1716）。
// 表缺失 = FATAL；新增模型必须加入本清单并同步 migration + defaultMigrationArtifacts。
var modelsToValidate = []interface{}{
	&models.User{},
	&models.FaceCaptureBatch{}, // #1789 T1: 核身批次表（20260829003 migration）
	&models.Category{},
	&models.Instrument{},
	&models.Referral{},
	&models.Notification{},
	&models.InstrumentPhotoSpec{},
	&models.Order{},
	&models.MerchantSettlementConfig{},
	&models.SettlementReceiverAuth{},
	&models.Settlement{},
	&models.SettlementCalculation{},
	&models.OrderTermVersion{},   // #2282 P4a
	&models.ReferralCommission{}, // #2282 P4c
	&models.OverdueCharge{},
	&models.OrderLog{},
	&models.PaymentSession{},
	&models.SessionOrderLink{},
	&models.OrderPaymentRecord{},
	&models.OrderRefundRecord{},
	&models.Site{},
	&models.MaintenanceTicket{},
	&models.BrandConfig{},
	&models.OwnershipCertificate{},
	&models.Technician{},
	&models.SiteImage{},
	&models.InventoryTransfer{},
	&models.Client{},
	&models.Lease{},
	&models.Deposit{},
	&models.UserInstrument{},
	&models.RepairRequest{},
	&models.RepairLogisticsFee{},   // #1942: 维修服务分段物流费
	&models.RepairReview{},         // #1942: 维修服务评价
	&models.InstrumentLossRecord{}, // #1948: 乐器丢失台账
	&models.TechnicianProfile{},    // #1974 T1: 师傅档案（直属商户）
	&models.RepairRequestRecord{},
	&models.PointsTransaction{},
	&models.Tenant{},
	&models.InstrumentLevel{},
	&models.Property{},
	&models.PropertyOption{},
	&models.InstrumentProperty{},
	&models.MaintenanceWorker{},
	&models.MaintenanceSession{},
	&models.MaintenanceSessionRecord{},
	&models.RepairRecord{},
	&models.ForwardingSession{},
	&models.TransitShippingFee{}, // #1934: 受控中转物流费分段
	&models.ElectronicContract{},
	&models.DamageReport{},
	&models.Appeal{},
	&models.OrderStatusHistory{},
	&models.AuditLog{},
	&models.InstrumentPhotoBatch{},
	&models.Merchant{},
	&models.SiteMember{},
	&models.SiteMemberTransferRequest{}, // #3623: 网点成员转出申请
	&models.StaffInvite{},
	&models.PendingOrder{},
	&models.MerchantMember{},
	&models.Role{},
	&models.InstrumentMedia{},
	&models.SystemSetting{},
	&models.MediaAsset{},
	&models.IdentityMediaPurgeTask{}, // #3827: 审核完成后身份媒体清理任务
	&models.IdentityMediaArchive{},   // #3827: 实名证件照 3 年受限归档台账
	&models.PricingTemplate{},
	&models.MerchantPricingConfig{},
	&models.UserAddress{},
	&models.TransitRoute{},
	&models.TransitOrder{},
	&models.RepairTransitOrder{},
	&models.Warning{},
	&models.Banner{},
	&models.MallImage{}, // #2210: 商城页图片表（20261012001 migration，平台级）
	&models.InvoiceApplication{},
	&models.MembershipLevelBenefit{},  // #1830: 会员权益行（20260907001 migration）
	&models.InstrumentPromoOverride{}, // #1863: 乐器促销覆盖（20260910001 migration）
	&models.ConfirmationSession{},
	&models.Label{},
	&models.PointBatch{},            // #1947 Sub-D: 乐币批次（20260917010 migration）
	&models.PointBatchConsumption{}, // #1947 Sub-D: 批次扣减留痕
	&models.GiftPolicy{},            // #1945 Sub-B: 乐币规则（20260917011 变更列）

	&models.OrderPaymentAllocation{}, // #2360: 支付分配账本
	&models.SettlementActionLedger{}, // #2360: 结算子动作账本

	&models.PCSession{},       // #2456: PC 后台 idle timeout 会话（20261123001 migration）
	&models.IAMOrphanRecord{}, // #2773: IAM 孤儿台账（20261202001 migration）

	&models.DataMigrationDefinition{}, // #3308: 数据迁移定义账本（20261211002 migration）
	&models.DataMigrationRun{},        // #3308: 执行账本（双状态模型）
	&models.DataMigrationBatch{},      // #3308: 批次断点（Phase 2 使用）
	&models.TenantUserProfile{},       // #3299: 组织昵称（20261212001 migration）

	&models.AgreementTemplate{},  // #3428: 担保协议模板（20261213001 migration）
	&models.OrderAgreement{},     // #3428: 订单担保协议（签署件 + 审核状态机）
	&models.AgreementReviewLog{}, // #3428: 上传/审核留痕（append-only）
}

// ModelsToValidateForTest 暴露启动校验清单（测试用，#2360 R4）。
func ModelsToValidateForTest() []interface{} { return modelsToValidate }

// MigrationArtifactRegisteredForTest 报告某迁移工件断言是否已登记（测试用，#2773 R1）。
//
// 迁移若增表/增列却未登记工件，预生产会在 schema_migrations 已记录但实表缺失时
// 静默漂移（#1986 教训）；本 accessor 让验收脚本能机器判定「登记存在」。
func MigrationArtifactRegisteredForTest(version uint, table, column string) bool {
	for _, a := range defaultMigrationArtifacts {
		if a.Version == version && a.Table == table && a.Column == column {
			return true
		}
	}
	return false
}

// validateDatabaseSchema checks that all model struct columns exist in the database.
func validateDatabaseSchema(db *gorm.DB) error {
	fmt.Println("Validating database schema...")

	// Full persistence-model list (#1716): every model with a table must be
	// validated. Table-missing models below are NOT failures — they are either
	// intentionally exempt (non-persisted / composite) or deprecated:
	//   ConfirmationSession, Label — no table ever created (non-persisted)
	for _, m := range modelsToValidate {
		if err := validateModelColumns(db, m); err != nil {
			return err
		}
	}

	// #1727: 金额列必须是 BIGINT（分）。DECIMAL/numeric 残留 = 迁移未执行 → FATAL。
	if err := validateMoneyColumnsBigInt(db); err != nil {
		return err
	}

	fmt.Println("✓ Database schema validation passed")
	return nil
}

// ValidateMoneyColumnsForTest 导出金额列 bigint 校验（测试用）。
func ValidateMoneyColumnsForTest(db *gorm.DB) error {
	return validateMoneyColumnsBigInt(db)
}

// moneyColumns 是 #1727 迁移的金额列清单（表名, 列名）。
// 校验通过 = 全部为 bigint；存在 numeric/decimal 类型 = 迁移缺失 → 拒绝启动。
var moneyColumns = [][2]string{
	{"appeals", "final_amount"},
	{"damage_reports", "damage_amount"},
	{"damage_reports", "deposit_deducted"},
	{"damage_reports", "overdue_fee"},
	{"deposits", "amount"},
	{"discount_policies", "max_amount"},
	{"instruments", "base_daily_rate"},
	{"instruments", "deposit"},
	{"instruments", "total_price"},
	{"leases", "deposit_amount"},
	{"leases", "monthly_rent"},
	{"maintenance_tickets", "estimated_cost"},
	{"membership_levels", "min_amount"},
	{"order_payment_records", "amount"},
	{"order_refund_records", "amount"},
	{"orders", "cash_paid"},
	{"orders", "deposit"},
	{"orders", "gift_points_used"},
	{"orders", "monthly_rent"},
	{"orders", "prepaid_points_used"},
	{"orders", "shipping_fee"},
	{"overdue_charges", "amount"},
	{"payment_sessions", "amount"},
	{"points_transactions", "amount"},
	{"points_transactions", "balance_after_prepaid"},
	{"registration_sessions", "amount"},
	{"repair_quotes", "logistics_fee"},
	{"repair_quotes", "material_fee"},
	{"repair_quotes", "service_fee"},
	{"repair_requests", "check_fee_snapshot"},
	{"repair_requests", "inspection_fee"},
	{"repair_requests", "paid_amount"},
	{"repair_requests", "quote_amount"},
	{"repair_requests", "shipping_fee"},
	{"repair_transit_orders", "transit_logistics_fee"},
	{"repair_transit_orders", "transit_service_fee"},
	{"settlements", "actual_rent_amount"},
	{"settlements", "cash_refundable"},
	{"settlements", "gift_points_refunded"},
	{"settlements", "original_rent_amount"},
	{"settlements", "overdue_charges_total"},
	{"settlements", "prepaid_refunded"},
	{"users", "prepaid_points"},
	{"users", "total_spending"},
}

// validateMoneyColumnsBigInt 校验金额列类型为 bigint（#1727 fail-fast）。
// 列缺失（表未建/迁移未跑）与列类型非 bigint 都视为失败。
func validateMoneyColumnsBigInt(db *gorm.DB) error {
	for _, mc := range moneyColumns {
		table, column := mc[0], mc[1]
		var cnt int64
		if err := db.Raw(`SELECT COUNT(*) FROM information_schema.columns
			WHERE table_name = ? AND column_name = ?`, table, column).Scan(&cnt).Error; err != nil {
			return fmt.Errorf("money column check %s.%s: %w", table, column, err)
		}
		if cnt == 0 {
			// 表不存在（旧库无此表）也属异常——迁移应已建表
			var tableCnt int64
			if err := db.Raw(`SELECT COUNT(*) FROM information_schema.tables WHERE table_name = ?`, table).Scan(&tableCnt).Error; err != nil {
				return fmt.Errorf("money column check table %s: %w", table, err)
			}
			if tableCnt > 0 {
				return fmt.Errorf("money column %s.%s missing — cents migration (20260820001) not applied", table, column)
			}
			continue // 表不存在则跳过（豁免废弃表）
		}
		var dataType string
		if err := db.Raw(`SELECT data_type FROM information_schema.columns
			WHERE table_name = ? AND column_name = ?`, table, column).Scan(&dataType).Error; err != nil {
			return fmt.Errorf("money column type check %s.%s: %w", table, column, err)
		}
		if dataType != "bigint" {
			return fmt.Errorf("money column %s.%s is %s, expected bigint (cents) — run migration 20260820001_cents_money_columns", table, column, dataType)
		}
	}
	return nil
}

// CheckMigrationsStatus returns the current migration status without applying
func CheckMigrationsStatus(db *gorm.DB) (currentVersion uint, dirty bool, pendingCount int, err error) {
	sqlDB, err := db.DB()
	if err != nil {
		return 0, false, 0, fmt.Errorf("failed to get sql.DB: %w", err)
	}

	driver, err := postgres.WithInstance(sqlDB, &postgres.Config{})
	if err != nil {
		return 0, false, 0, fmt.Errorf("failed to create postgres driver: %w", err)
	}

	versionInt, dirty, err := driver.Version()
	if err != nil && err != migrate.ErrNilVersion {
		return 0, false, 0, fmt.Errorf("failed to get version: %w", err)
	}
	currentVersion = uint(versionInt)

	_, err = migrate.NewWithDatabaseInstance(
		"file://database/migrations",
		"postgres", driver)
	if err != nil {
		return currentVersion, dirty, 0, fmt.Errorf("failed to create migrate instance: %w", err)
	}

	return currentVersion, dirty, pendingCount, nil
}

func SetDB(db *gorm.DB) {
	dbInstance = db
}

func GetDB() *gorm.DB {
	if dbInstance == nil {
		panic("database not initialized, call InitDB first")
	}
	return dbInstance
}

// GetDBOrNil 返回启动时安装的全局连接；未初始化时返回 nil（**不 panic**，#2680）。
//
// 供「必须把连接不可用转成可判定错误」的调用点使用（如请求期 handler 的取连接入口
// handlerDB）：这些位置若直接调 GetDB()，未初始化会变成 panic，无法返回 500 + 日志。
// 常规路径仍使用 GetDB()，本函数不改变其语义。
func GetDBOrNil() *gorm.DB {
	return dbInstance
}
