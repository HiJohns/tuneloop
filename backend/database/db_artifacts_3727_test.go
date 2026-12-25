package database

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// #3727：repair_requests.service_address 迁移工件登记完整性。
func TestRepair3727_ArtifactRegistered(t *testing.T) {
	found := false
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261224001 && a.Table == "repair_requests" && a.Column == "service_address" {
			found = true
		}
	}
	require.True(t, found, "migration artifact 20261224001 repair_requests.service_address must be registered")
	fmt.Printf("T3727_MIGRATION_ARTIFACT=%d\n", 1)
}

func TestRepair3727_ArtifactDetectsMissing(t *testing.T) {
	db, _ := openScratch2360(t)
	require.NoError(t, db.Exec(
		`CREATE TABLE IF NOT EXISTS repair_requests (id bigint, service_address varchar(500))`,
	).Error)

	var arts []migrationArtifact
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261224001 && a.Table == "repair_requests" {
			arts = append(arts, a)
		}
	}
	require.Len(t, arts, 1, "expected exactly 1 registered artifact for 20261224001 repair_requests")
	require.Equal(t, "service_address", arts[0].Column)
	require.NoError(t, verifyArtifacts(db, 20261224001, arts), "positive: service_address exists in scratch schema")

	bad := append(append([]migrationArtifact{}, arts...), migrationArtifact{
		Version: 20261224001,
		Table:   "repair_requests",
		Column:  "service_address_missing_3727",
		Desc:    "synthetic missing column negative case",
	})
	err := verifyArtifacts(db, 20261224001, bad)
	require.Error(t, err, "negative: synthetic missing column must be detected by verifyArtifacts")
	require.Contains(t, err.Error(), "service_address_missing_3727")
	fmt.Printf("T3727_MIGRATION_MISSING_DETECTED=%d\n", 1)
}

func TestRepair3727_MigrationFilesPaired(t *testing.T) {
	dir := "migrations"
	base := "20261224001_repair_request_service_address_3727"
	upPath := filepath.Join(dir, base+".up.sql")
	downPath := filepath.Join(dir, base+".down.sql")
	up, err := os.ReadFile(upPath)
	require.NoError(t, err, "missing migration file %s", upPath)
	down, err := os.ReadFile(downPath)
	require.NoError(t, err, "missing migration file %s", downPath)
	upLower := strings.ToLower(string(up))
	downLower := strings.ToLower(string(down))
	require.Contains(t, upLower, "add column if not exists service_address")
	require.Contains(t, downLower, "drop column if exists service_address")
	fmt.Printf("T3727_MIGRATION_FILES_PAIRED=%d\n", 1)
}
