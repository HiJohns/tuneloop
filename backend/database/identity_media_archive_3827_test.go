package database

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"tuneloop-backend/models"
)

func TestIdentityMediaArchive3827MigrationAndRegistration(t *testing.T) {
	dir := "migrations"
	base := "20270103001_identity_media_archive_3827"
	up, upErr := os.ReadFile(filepath.Join(dir, base+".up.sql"))
	down, downErr := os.ReadFile(filepath.Join(dir, base+".down.sql"))
	upLower := strings.ToLower(string(up))
	downLower := strings.ToLower(string(down))
	migrationOK := upErr == nil && downErr == nil &&
		strings.Contains(upLower, "create table if not exists identity_media_archives") &&
		strings.Contains(upLower, "user_id") &&
		strings.Contains(upLower, "storage_key") &&
		strings.Contains(upLower, "key_ref") &&
		strings.Contains(upLower, "idempotency_key") &&
		strings.Contains(upLower, "archived_at") &&
		strings.Contains(upLower, "expires_at") &&
		strings.Contains(upLower, "status") &&
		strings.Contains(upLower, "attempts") &&
		strings.Contains(upLower, "last_error") &&
		strings.Contains(upLower, "purged_at") &&
		strings.Contains(upLower, "uq_identity_media_archive_idem") &&
		strings.Contains(upLower, "idx_identity_media_archive_status_expires") &&
		strings.Contains(upLower, "alter table identity_media_purge_tasks add column if not exists purge_prefix") &&
		strings.Contains(downLower, "drop column if exists purge_prefix") &&
		strings.Contains(downLower, "drop table if exists identity_media_archives")

	// Version must be strictly greater than the previous maximum (20270102001).
	entries, _ := os.ReadDir(dir)
	maxVersion := ""
	for _, e := range entries {
		name := e.Name()
		if len(name) >= 11 && strings.HasSuffix(name, ".up.sql") {
			v := name[:11]
			if v > maxVersion {
				maxVersion = v
			}
		}
	}
	versionOK := strings.HasPrefix(maxVersion, "20270103001") && base > "20270102001"

	tableArtifact := MigrationArtifactRegisteredForTest(20270103001, "identity_media_archives", "")
	columnArtifact := MigrationArtifactRegisteredForTest(20270103001, "identity_media_purge_tasks", "purge_prefix")
	modelRegistered := false
	for _, m := range ModelsToValidateForTest() {
		if _, ok := m.(*models.IdentityMediaArchive); ok {
			modelRegistered = true
		}
	}
	purgeModel := false
	for _, m := range ModelsToValidateForTest() {
		if _, ok := m.(*models.IdentityMediaPurgeTask); ok {
			purgeModel = true
		}
	}
	registered := tableArtifact && columnArtifact && modelRegistered && purgeModel

	migVal := 0
	if migrationOK && versionOK {
		migVal = 1
	}
	regVal := 0
	if registered {
		regVal = 1
	}
	t.Logf("#3827 R3_MIGRATION_OK=%d", migVal)
	t.Logf("#3827 R3_SCHEMA_VALIDATE_REGISTERED=%d", regVal)
	if migVal != 1 {
		t.Fatalf("migration 20270103001 invalid: up=%v down=%v versionOK=%v max=%s", upErr, downErr, versionOK, maxVersion)
	}
	if regVal != 1 {
		t.Fatalf("schema registration missing: table=%v column=%v model=%v purgeModel=%v",
			tableArtifact, columnArtifact, modelRegistered, purgeModel)
	}
}
