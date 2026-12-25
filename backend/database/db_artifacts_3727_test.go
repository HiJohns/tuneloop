package database

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// #3727：repair_requests.return_address 迁移工件登记完整性 + rename 002 兼容路径。
func TestRepair3727_ArtifactRegistered(t *testing.T) {
	foundReturn := false
	legacyAssertion := false
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261224002 && a.Table == "repair_requests" && a.Column == "return_address" {
			foundReturn = true
		}
		if a.Version == 20261224001 && a.Table == "repair_requests" && a.Column == "service_address" {
			legacyAssertion = true
		}
	}
	require.True(t, foundReturn, "migration artifact 20261224002 repair_requests.return_address must be registered")
	require.False(t, legacyAssertion, "legacy 20261224001 repair_requests.service_address artifact must not stay active after rename")
	fmt.Printf("T3727_MIGRATION_ARTIFACT=%d\n", 1)
}

func TestRepair3727_ArtifactDetectsMissing(t *testing.T) {
	db, _ := openScratch2360(t)
	require.NoError(t, db.Exec(
		`CREATE TABLE IF NOT EXISTS repair_requests (id bigint, return_address varchar(500))`,
	).Error)

	var arts []migrationArtifact
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261224002 && a.Table == "repair_requests" {
			arts = append(arts, a)
		}
	}
	require.Len(t, arts, 1, "expected exactly 1 registered artifact for 20261224002 repair_requests")
	require.Equal(t, "return_address", arts[0].Column)
	require.NoError(t, verifyArtifacts(db, 20261224002, arts), "positive: return_address exists in scratch schema")

	bad := append(append([]migrationArtifact{}, arts...), migrationArtifact{
		Version: 20261224002,
		Table:   "repair_requests",
		Column:  "return_address_missing_3727",
		Desc:    "synthetic missing column negative case",
	})
	err := verifyArtifacts(db, 20261224002, bad)
	require.Error(t, err, "negative: synthetic missing column must be detected by verifyArtifacts")
	require.Contains(t, err.Error(), "return_address_missing_3727")
	fmt.Printf("T3727_MIGRATION_MISSING_DETECTED=%d\n", 1)
}

func readMigration3727(t *testing.T, base, suffix string) string {
	t.Helper()
	path := filepath.Join("migrations", base+suffix)
	b, err := os.ReadFile(path)
	require.NoError(t, err, "missing migration file %s", path)
	return string(b)
}

func TestRepair3727_MigrationRenamePaired(t *testing.T) {
	legacyUp := readMigration3727(t, "20261224001_repair_request_service_address_3727", ".up.sql")
	legacyDown := readMigration3727(t, "20261224001_repair_request_service_address_3727", ".down.sql")
	require.Contains(t, strings.ToLower(legacyUp), "add column if not exists service_address")
	require.Contains(t, strings.ToLower(legacyDown), "drop column if exists service_address")

	up := readMigration3727(t, "20261224002_rename_service_address_to_return_address", ".up.sql")
	down := readMigration3727(t, "20261224002_rename_service_address_to_return_address", ".down.sql")
	require.Contains(t, strings.ToLower(up), "rename column service_address to return_address")
	require.Contains(t, strings.ToLower(down), "rename column return_address to service_address")
	fmt.Printf("T3727_MIGRATION_RENAME_PAIRED=%d\n", 1)
}

func TestRepair3727_MigrationAppliedOldCompat(t *testing.T) {
	db, schema := openScratch2360(t)
	// 模拟已应用 001 的开发库：表上只有 service_address 列
	require.NoError(t, db.Exec(
		`CREATE TABLE IF NOT EXISTS repair_requests (id bigint, service_address varchar(500))`,
	).Error)

	colExists := func(col string) bool {
		var n int64
		require.NoError(t, db.Raw(
			`SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = ? AND table_name = 'repair_requests' AND column_name = ?`,
			schema, col,
		).Scan(&n).Error)
		return n > 0
	}
	require.True(t, colExists("service_address"))
	require.False(t, colExists("return_address"))

	up := readMigration3727(t, "20261224002_rename_service_address_to_return_address", ".up.sql")
	require.NoError(t, db.Exec(up).Error)
	require.True(t, colExists("return_address"), "up must rename to return_address")
	require.False(t, colExists("service_address"), "up must remove service_address")

	down := readMigration3727(t, "20261224002_rename_service_address_to_return_address", ".down.sql")
	require.NoError(t, db.Exec(down).Error)
	require.True(t, colExists("service_address"), "down must restore service_address")
	require.False(t, colExists("return_address"), "down must remove return_address")
	fmt.Printf("T3727_MIGRATION_APPLIED_OLD_COMPAT=%d\n", 1)
}
