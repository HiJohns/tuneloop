package database

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"tuneloop-backend/models"
)

func TestIdentityMediaPurge3827MigrationAndRegistration(t *testing.T) {
	migrationOK := false
	dir := "migrations"
	base := "20261230002_identity_media_purge_3827"
	up, upErr := os.ReadFile(filepath.Join(dir, base+".up.sql"))
	down, downErr := os.ReadFile(filepath.Join(dir, base+".down.sql"))
	if upErr == nil && downErr == nil {
		upLower := strings.ToLower(string(up))
		downLower := strings.ToLower(string(down))
		hasTable := strings.Contains(upLower, "create table if not exists identity_media_purge_tasks")
		hasColumn := strings.Contains(upLower, "add column if not exists content_sha256")
		downTable := strings.Contains(downLower, "drop table if exists identity_media_purge_tasks")
		downColumn := strings.Contains(downLower, "drop column if exists content_sha256")
		versionConflict := strings.HasPrefix(base, "20261230001")
		migrationOK = hasTable && hasColumn && downTable && downColumn && !versionConflict
	}

	tableArtifact := MigrationArtifactRegisteredForTest(20261230002, "identity_media_purge_tasks", "")
	columnArtifact := MigrationArtifactRegisteredForTest(20261230002, "media_assets", "content_sha256")
	purgePrefixArtifact := MigrationArtifactRegisteredForTest(20270103001, "identity_media_purge_tasks", "purge_prefix")
	modelRegistered := false
	for _, m := range ModelsToValidateForTest() {
		if _, ok := m.(*models.IdentityMediaPurgeTask); ok {
			modelRegistered = true
		}
	}
	// Negative: the #3824 version 20261230001 must not claim the new table.
	conflict := MigrationArtifactRegisteredForTest(20261230001, "identity_media_purge_tasks", "")
	registered := tableArtifact && columnArtifact && purgePrefixArtifact && modelRegistered && !conflict

	ok := 0
	if migrationOK {
		ok = 1
	}
	t.Logf("#3827 R3_MIGRATION_OK=%d", ok)
	reg := 0
	if registered {
		reg = 1
	}
	t.Logf("#3827 R3_SCHEMA_VALIDATE_REGISTERED=%d", reg)
	if !migrationOK {
		t.Fatalf("migration 20261230002 up/down pair invalid")
	}
	if !registered {
		t.Fatalf("schema validation registration missing: table=%v column=%v model=%v conflict=%v",
			tableArtifact, columnArtifact, modelRegistered, conflict)
	}
}
