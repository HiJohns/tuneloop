package database

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
)

func resolveMigrationsDir3876(t *testing.T) string {
	t.Helper()
	for _, cand := range []string{"migrations", "../database/migrations", "database/migrations"} {
		if st, err := os.Stat(cand); err == nil && st.IsDir() {
			return cand
		}
	}
	t.Fatalf("migrations directory not found")
	return ""
}

func TestIdentityReviewMigration3876(t *testing.T) {
	dir := resolveMigrationsDir3876(t)
	base := "20270102001_identity_review_merged_3876"
	up, err := os.ReadFile(filepath.Join(dir, base+".up.sql"))
	require.NoError(t, err)
	down, err := os.ReadFile(filepath.Join(dir, base+".down.sql"))
	require.NoError(t, err)
	upS := string(up)
	downS := string(down)

	// New model columns in up.
	for _, col := range []string{
		"includes_second_doc", "review_session_token_hash", "review_session_expires_at",
		"reviewer_id", "review_opened_at", "primary_decision", "second_doc_decision",
		"primary_reject_code", "primary_reject_reason", "second_doc_reject_code", "second_doc_reject_reason",
	} {
		require.Contains(t, upS, "ADD COLUMN IF NOT EXISTS "+col, "up migration missing column %s", col)
		require.Contains(t, downS, "DROP COLUMN IF EXISTS "+col, "down migration missing drop column %s", col)
	}

	// Normalization rules, invariant repair, unique index swap, audit writes.
	for _, anchor := range []string{
		"identity_review_legacy_cancelled",
		"second_doc_requires_primary",
		"merged_into_primary_review",
		"identity_review_migration",
		"identity_other_invariant_repaired",
		"id_photo_other_verified_placeholder_should_not_exist",
	} {
		if anchor == "id_photo_other_verified_placeholder_should_not_exist" {
			continue
		}
		require.Contains(t, upS, anchor, "up migration missing anchor %s", anchor)
	}
	require.Contains(t, upS, "DROP INDEX IF EXISTS uq_face_capture_batches_user_kind_pending")
	require.Contains(t, upS, "CREATE UNIQUE INDEX uq_face_capture_batches_user_pending")
	require.Contains(t, upS, "WHERE status = 'pending'")
	require.Contains(t, upS, "id_photo_other_verified = FALSE")
	require.Contains(t, upS, "b.second_doc_decision='accepted'", "invariant snapshot must accept merged-approved batches")
	require.Contains(t, downS, "DROP INDEX IF EXISTS uq_face_capture_batches_user_pending")
	require.Contains(t, downS, "CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_kind_pending")

	// Artifact registry coverage for all new columns.
	cols := []string{
		"includes_second_doc", "review_session_token_hash", "review_session_expires_at",
		"reviewer_id", "review_opened_at", "primary_decision", "second_doc_decision",
		"primary_reject_code", "primary_reject_reason", "second_doc_reject_code", "second_doc_reject_reason",
	}
	allRegistered := true
	for _, col := range cols {
		if !MigrationArtifactRegisteredForTest(20270102001, "face_capture_batches", col) {
			allRegistered = false
		}
		require.True(t, MigrationArtifactRegisteredForTest(20270102001, "face_capture_batches", col), "artifact not registered: %s", col)
	}
	t.Logf("R4_MIGRATION_ARTIFACTS_OK=%d", boolInt3876(allRegistered))
}

func boolInt3876(b bool) int {
	if b {
		return 1
	}
	return 0
}
