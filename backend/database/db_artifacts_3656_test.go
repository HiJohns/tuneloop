package database

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// #3656 Rev3：repair_requests.created_by 可空列迁移工件登记完整性。
func TestRepair3656_ArtifactRegistered(t *testing.T) {
	found := false
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261220001 && a.Table == "repair_requests" && a.Column == "created_by" {
			found = true
		}
	}
	require.True(t, found, "migration artifact 20261220001 repair_requests.created_by must be registered")
	fmt.Printf("B3656_CREATED_BY_ARTIFACT=%d\n", 1)
}

func TestRepair3656_ArtifactDetectsMissing(t *testing.T) {
	db, _ := openScratch2360(t)
	require.NoError(t, db.Exec(
		`CREATE TABLE IF NOT EXISTS repair_requests (id bigint, created_by varchar(255))`,
	).Error)

	var arts []migrationArtifact
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261220001 && a.Table == "repair_requests" {
			arts = append(arts, a)
		}
	}
	require.Len(t, arts, 1, "expected exactly 1 registered artifact for 20261220001 repair_requests")
	require.Equal(t, "created_by", arts[0].Column)
	require.NoError(t, verifyArtifacts(db, 20261220001, arts), "positive: created_by exists in scratch schema")

	bad := append(append([]migrationArtifact{}, arts...), migrationArtifact{
		Version: 20261220001,
		Table:   "repair_requests",
		Column:  "created_by_missing_3656",
		Desc:    "synthetic missing column negative case",
	})
	err := verifyArtifacts(db, 20261220001, bad)
	require.Error(t, err, "negative: synthetic missing column must be detected by verifyArtifacts")
	require.Contains(t, err.Error(), "created_by_missing_3656")
}

func TestRepair3656_MigrationFilesPaired(t *testing.T) {
	dir := "migrations"
	base := "20261220001_repair_request_created_by"
	upPath := filepath.Join(dir, base+".up.sql")
	downPath := filepath.Join(dir, base+".down.sql")
	up, err := os.ReadFile(upPath)
	if err != nil {
		t.Fatalf("missing migration file %s: %v", upPath, err)
	}
	down, err := os.ReadFile(downPath)
	if err != nil {
		t.Fatalf("missing migration file %s: %v", downPath, err)
	}
	upLower := strings.ToLower(string(up))
	downLower := strings.ToLower(string(down))
	if !strings.Contains(upLower, "add column if not exists created_by") {
		t.Fatalf("%s must add column created_by", upPath)
	}
	if !strings.Contains(upLower, "idx_repair_requests_created_by") {
		t.Fatalf("%s must create created_by index", upPath)
	}
	if !strings.Contains(downLower, "drop column if exists created_by") {
		t.Fatalf("%s must drop column created_by", downPath)
	}
}
