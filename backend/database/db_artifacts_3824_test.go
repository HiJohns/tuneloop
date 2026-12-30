package database

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// #3824: notifications.audience migration artifact registration (R5).
func TestMigrationArtifacts3824Registered(t *testing.T) {
	want := false
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261230001 && a.Table == "notifications" && a.Column == "audience" {
			want = true
		}
	}
	if !want {
		t.Fatalf("migration artifact 20261230001 notifications.audience not registered")
	}
}

// Negative (falsifiable): scratch schema has the registered column; a synthetic
// missing column must be detected by verifyArtifacts.
func TestMigrationArtifacts3824DetectsMissing(t *testing.T) {
	db, _ := openScratch2360(t)
	require.NoError(t, db.Exec(
		`CREATE TABLE IF NOT EXISTS notifications (id bigint, audience varchar(16))`,
	).Error)

	var arts []migrationArtifact
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261230001 && a.Table == "notifications" {
			arts = append(arts, a)
		}
	}
	require.Len(t, arts, 1, "expected exactly 1 registered artifact for 20261230001 notifications")
	require.Equal(t, "audience", arts[0].Column,
		"registered column set must be exactly {audience}")

	require.NoError(t, verifyArtifacts(db, 20261230001, arts), "positive: registered artifacts must exist in scratch schema")

	bad := append(append([]migrationArtifact{}, arts...), migrationArtifact{
		Version: 20261230001,
		Table:   "notifications",
		Column:  "audience_missing_3824",
		Desc:    "synthetic missing column negative case",
	})
	err := verifyArtifacts(db, 20261230001, bad)
	require.Error(t, err, "negative: synthetic missing column must be detected by verifyArtifacts")
	require.Contains(t, err.Error(), "audience_missing_3824")
	fmt.Println("MIGRATION_3824_NEGATIVE_MISSING_DETECTED=1")
}

// Migration files must exist as an up/down pair with symmetric column keywords.
func TestMigrationFiles3824Paired(t *testing.T) {
	dir := "migrations"
	base := "20261230001_notification_audience_3824"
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
	if !strings.Contains(upLower, "add column if not exists audience") {
		t.Fatalf("%s must add column audience", upPath)
	}
	if !strings.Contains(downLower, "drop column if exists audience") {
		t.Fatalf("%s must drop column audience", downPath)
	}
}
