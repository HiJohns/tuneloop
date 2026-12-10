package testutil

// #3245: 测试协议档位（simple protocol vs extended query protocol）。
//
// 缺陷形态：`backend/handlers/main_test.go` 的 `TestMain` 全局设置
// `TUNELOOP_DB_SIMPLE_PROTOCOL=1`，所有测试都走 pgx **simple protocol**——
// 绑定参数按文本内联发送，PostgreSQL 不做参数类型推断。于是 `CASE ... THEN ? /
// ELSE ?` 这类**无类型上下文的值槽**在测试中永远不会报错，直到预生产/生产
// （extended protocol，`default_query_exec_mode=cache_statement`）把值槽推断成
// `text`、绑定 int 时编码失败（#3244 实例：
// `unable to encode 0 into text format for text (OID 25)`）。
//
// 本文件提供独立的扩展协议连接，让 SQL 密集用例可以自证档位差异；用法与边界见
// `docs/ops/test-protocol.md`。

import (
	"fmt"
	"strings"
	"testing"

	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/database"
)

// ExtendedQueryExecMode 是生产默认的 pgx 查询模式（= extended query protocol：
// Parse/Bind 两次往返，参数按服务端推断出的 OID 编码）。
//
// 注意：pgx v5 **没有** `extended` 这个字面值。`default_query_exec_mode` 只接受
// `cache_statement` / `cache_describe` / `describe_exec` / `exec` / `simple_protocol`
// （见 github.com/jackc/pgx/v5@v5.6.0/conn.go 的 `default:` 分支），写入其它值会在
// 连接阶段直接失败。生产侧（`backend/database/db.go`）使用同一取值。
const ExtendedQueryExecMode = "cache_statement"

// ExtendedDSN 从测试进程已注入的连接参数（`database.LoadConfig()` 读的是
// `TestMain` 指向的隔离测试库）组装一条**扩展协议** DSN。
//
// 关键点：
//   - 不读取、也不修改 `TUNELOOP_DB_SIMPLE_PROTOCOL`（全局池必须保持 simple 档）；
//   - 显式写入 `default_query_exec_mode=cache_statement`，并自证 DSN 不含
//     `simple_protocol`；
//   - DSN 不合规时 `t.Fatalf`，禁止降级（`t.Skip` 会让档位静默失效）。
func ExtendedDSN(t *testing.T) string {
	t.Helper()
	cfg := database.LoadConfig()
	if strings.TrimSpace(cfg.DBName) == "" {
		t.Fatalf("扩展协议 DSN 缺少 dbname（database.LoadConfig 未读到隔离测试库）")
	}
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=%s default_query_exec_mode=%s",
		cfg.Host, cfg.Port, cfg.User, cfg.Password, cfg.DBName, cfg.SSLMode, ExtendedQueryExecMode)
	if !strings.Contains(dsn, "default_query_exec_mode="+ExtendedQueryExecMode) {
		t.Fatalf("扩展协议 DSN 未包含 default_query_exec_mode=%s: %s", ExtendedQueryExecMode, dsn)
	}
	if strings.Contains(dsn, "simple_protocol") {
		t.Fatalf("扩展协议 DSN 继承到了 simple_protocol（TestMain 的全局档位）: %s", dsn)
	}
	return dsn
}

// OpenExtendedDB 打开一条独立的扩展协议连接池，并在用例结束时关闭。
//
// 调用方负责把连接换入需要的位置（如 `SetDB(t, db)`），不修改全局单例的默认值。
// 连接失败一律 `t.Fatalf`：档位不可用必须显式失败，不得静默跳过。
func OpenExtendedDB(t *testing.T) *gorm.DB {
	t.Helper()
	dsn := ExtendedDSN(t)
	db, err := gorm.Open(gormPostgres.Open(dsn), &gorm.Config{})
	if err != nil {
		t.Fatalf("扩展协议连接失败（default_query_exec_mode=%s）: %v", ExtendedQueryExecMode, err)
	}
	sqlDB, err := db.DB()
	if err != nil {
		t.Fatalf("扩展协议连接池不可用: %v", err)
	}
	sqlDB.SetMaxOpenConns(2)
	sqlDB.SetMaxIdleConns(1)
	t.Cleanup(func() { _ = sqlDB.Close() })
	return db
}
