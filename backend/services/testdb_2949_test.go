package services

// #2949 F5: service-layer tests must bootstrap the database they use.
//
// Background: `services` has no TestMain, so its tests used to assume "somebody
// already created this database and its tables". In a full `go test ./...` run
// the handlers suite clones its run DB from the template and drops it at the end
// (#2341), so whichever service test runs afterwards dies on
// `database "..." does not exist` or `relation "merchants" does not exist` —
// a red that says nothing about production behaviour.
//
// This helper turns the precondition into an action: resolve the DB name from
// TUNELOOP_TEST_DB → TUNELOOP_DB → `tuneloop`, create it when missing (same
// CREATE DATABASE semantics as #2360 / #2361), then hand back a live *gorm.DB.
// It never skips: a missing maintenance connection is an infrastructure failure
// and is reported as one.

import (
	"database/sql"
	"fmt"
	"os"
	"strings"
	"sync"
	"testing"

	_ "github.com/lib/pq"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
)

// serviceTestDBSuffix2949 keeps the per-run DBs recognisable next to
// `tuneloop_test_template` / `<base>_p4drill` (#2643 / #2341).
const serviceTestDBPrefix2949 = "tuneloop_test_2949_"

type serviceDBState2949 struct {
	handle  *gorm.DB
	created int
	err     error
}

var (
	serviceDBMu2949  sync.Mutex
	serviceDBMap2949 = map[string]serviceDBState2949{}
)

// serviceDBQuoted2949 quotes an identifier for CREATE/DROP DATABASE. Database
// names come from env vars, so they must never be concatenated raw.
func serviceDBQuoted2949(name string) string {
	return `"` + strings.ReplaceAll(name, `"`, `""`) + `"`
}

// serviceTestDBName2949 resolves the database this run must use. TUNELOOP_TEST_DB
// wins over TUNELOOP_DB (the same precedence handlers/main_test.go applies), and
// the production default is never assumed silently: the fallback is the documented
// `tuneloop` name, which the gate env overrides.
func serviceTestDBName2949() string {
	if v := strings.TrimSpace(os.Getenv("TUNELOOP_TEST_DB")); v != "" {
		return v
	}
	if v := strings.TrimSpace(os.Getenv("TUNELOOP_DB")); v != "" {
		return v
	}
	return "tuneloop"
}

// serviceMaintenanceDSN2949 connects to the `postgres` maintenance database, the
// only place CREATE DATABASE / DROP DATABASE may be issued from.
func serviceMaintenanceDSN2949(cfg *database.Config) string {
	return fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=postgres sslmode=%s",
		cfg.Host, cfg.Port, cfg.User, cfg.Password, cfg.SSLMode)
}

func openMaintenance2949(cfg *database.Config) (*sql.DB, error) {
	conn, err := sql.Open("postgres", serviceMaintenanceDSN2949(cfg))
	if err != nil {
		return nil, fmt.Errorf("open maintenance database: %w", err)
	}
	if err := conn.Ping(); err != nil {
		conn.Close()
		return nil, fmt.Errorf("ping maintenance database: %w", err)
	}
	return conn, nil
}

// ensureDatabase2949 creates the target database when it is absent.
// Returns 1 when this call created it, 0 when it already existed.
func ensureDatabase2949(cfg *database.Config) (int, error) {
	conn, err := openMaintenance2949(cfg)
	if err != nil {
		return 0, err
	}
	defer conn.Close()

	var exists bool
	if err := conn.QueryRow("SELECT EXISTS(SELECT 1 FROM pg_database WHERE datname = $1)", cfg.DBName).
		Scan(&exists); err != nil {
		return 0, fmt.Errorf("check database %s: %w", cfg.DBName, err)
	}
	if exists {
		return 0, nil
	}
	if _, err := conn.Exec("CREATE DATABASE " + serviceDBQuoted2949(cfg.DBName)); err != nil {
		return 0, fmt.Errorf("create database %s: %w", cfg.DBName, err)
	}
	return 1, nil
}

// dropDatabase2949 is a best-effort cleanup used by scripts/verify-2949.sh.
// FORCE terminates leftover sessions of the scratch DB only.
func dropDatabase2949(cfg *database.Config) error {
	conn, err := openMaintenance2949(cfg)
	if err != nil {
		return err
	}
	defer conn.Close()
	_, err = conn.Exec("DROP DATABASE IF EXISTS " + serviceDBQuoted2949(cfg.DBName) + " WITH (FORCE)")
	return err
}

// ensureServiceTestDB2949 returns a live handle for the run database, creating
// the database when it is missing. Handles are memoised per database name so a
// package-wide suite opens one pool, not one per test.
func ensureServiceTestDB2949(t *testing.T) *gorm.DB {
	t.Helper()

	cfg := database.LoadConfig()
	cfg.DBName = serviceTestDBName2949()
	name := cfg.DBName

	serviceDBMu2949.Lock()
	state, ok := serviceDBMap2949[name]
	if !ok {
		state = serviceDBState2949{}
		state.created, state.err = ensureDatabase2949(cfg)
		if state.err == nil {
			state.handle, state.err = database.InitDB(cfg)
		}
		serviceDBMap2949[name] = state
	}
	serviceDBMu2949.Unlock()

	if state.err != nil {
		// Infrastructure failure, never a skip: a skipped red evidences nothing.
		t.Fatalf("服务层测试库不可用（#2949 F5：不得跳过）：%v", state.err)
	}

	t.Logf("SVC_DB=%s", name)
	t.Logf("SVC_DB_CREATED=%d", state.created)
	return state.handle
}

// TestServiceTestDB2949AdminHook is the scratch-database maintenance hook used by
// scripts/verify-2949.sh to build the hostile fixtures (a genuinely missing
// database, and an existing-but-tableless database) deterministically.
//
// It is inert unless VERIFY_2949_DB_ADMIN is `ensure` or `drop`; in the normal
// suite it records nothing and asserts nothing.
func TestServiceTestDB2949AdminHook(t *testing.T) {
	action := strings.TrimSpace(os.Getenv("VERIFY_2949_DB_ADMIN"))
	if action == "" {
		return
	}
	cfg := database.LoadConfig()
	if target := strings.TrimSpace(os.Getenv("VERIFY_2949_DB_TARGET")); target != "" {
		cfg.DBName = target
	} else {
		cfg.DBName = serviceTestDBName2949()
	}
	if !strings.HasPrefix(cfg.DBName, serviceTestDBPrefix2949) {
		t.Fatalf("拒绝操作非 #2949 脚手架库：%q（前缀必须为 %s）", cfg.DBName, serviceTestDBPrefix2949)
	}

	switch action {
	case "ensure":
		created, err := ensureDatabase2949(cfg)
		require.NoError(t, err)
		fmt.Printf("ADMIN_DB=%s\n", cfg.DBName)
		fmt.Printf("ADMIN_ENSURE_CREATED=%d\n", created)
	case "drop":
		if err := dropDatabase2949(cfg); err != nil {
			fmt.Printf("ADMIN_DROP=WARN:%v\n", err)
			return
		}
		fmt.Printf("ADMIN_DB=%s\n", cfg.DBName)
		fmt.Printf("ADMIN_DROP=OK\n")
	default:
		t.Fatalf("未知 VERIFY_2949_DB_ADMIN=%q（只接受 ensure|drop）", action)
	}
}
