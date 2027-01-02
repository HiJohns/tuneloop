package services

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

func openArchive3827DB(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{Logger: logger.Default.LogMode(logger.Silent)})
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	stmts := []string{
		`CREATE TABLE identity_media_archives (
			id TEXT PRIMARY KEY,
			user_id TEXT NOT NULL,
			storage_key TEXT NOT NULL,
			source_type TEXT NOT NULL DEFAULT 'id_photo',
			side TEXT,
			source_id TEXT,
			file_type TEXT,
			size_bytes INTEGER NOT NULL DEFAULT 0,
			sha256 TEXT NOT NULL DEFAULT 'unavailable',
			key_ref TEXT NOT NULL,
			reason TEXT NOT NULL,
			idempotency_key TEXT NOT NULL UNIQUE,
			archived_at DATETIME NOT NULL,
			expires_at DATETIME NOT NULL,
			status TEXT NOT NULL DEFAULT 'archived',
			attempts INTEGER NOT NULL DEFAULT 0,
			last_error TEXT,
			purged_at DATETIME,
			created_at DATETIME,
			updated_at DATETIME
		)`,
		`CREATE TABLE media_assets (
			id TEXT PRIMARY KEY,
			storage_key TEXT NOT NULL UNIQUE,
			source_type TEXT NOT NULL,
			source_id TEXT,
			is_referenced NUMERIC NOT NULL DEFAULT 1,
			ref_count INTEGER NOT NULL DEFAULT 1,
			file_size INTEGER,
			file_type TEXT,
			content_sha256 TEXT,
			created_at DATETIME,
			last_referenced_at DATETIME
		)`,
		`CREATE TABLE audit_logs (
			id TEXT PRIMARY KEY,
			tenant_id TEXT NOT NULL,
			org_id TEXT,
			user_id TEXT NOT NULL,
			actor_name TEXT,
			actor_role TEXT,
			action TEXT NOT NULL,
			resource_type TEXT NOT NULL,
			resource_id TEXT,
			status_code INTEGER,
			status TEXT,
			error_message TEXT,
			details TEXT,
			request_body TEXT,
			ip_address TEXT,
			user_agent TEXT,
			created_at DATETIME
		)`,
		`CREATE TABLE users (
			id TEXT PRIMARY KEY,
			tenant_id TEXT,
			id_photo_front TEXT,
			id_photo_back TEXT,
			id_photo_other TEXT
		)`,
		`CREATE TABLE instrument_media (
			id TEXT PRIMARY KEY,
			tenant_id TEXT NOT NULL,
			org_id TEXT,
			instrument_id TEXT,
			batch_id TEXT NOT NULL,
			batch_type TEXT,
			file_name TEXT,
			file_type TEXT,
			file_size INTEGER,
			storage_key TEXT NOT NULL,
			is_display NUMERIC,
			sort_order INTEGER,
			created_at DATETIME
		)`,
		`CREATE TABLE system_settings (
			id TEXT PRIMARY KEY,
			tenant_id TEXT,
			setting_key TEXT,
			setting_value TEXT,
			updated_at DATETIME,
			updated_by TEXT
		)`,
	}
	for _, stmt := range stmts {
		if err := db.Exec(stmt).Error; err != nil {
			t.Fatalf("create schema: %v", err)
		}
	}
	database.SetDB(db)
	return db
}

func bool3827(v bool) int {
	if v {
		return 1
	}
	return 0
}

func TestIdentityMediaArchive3827HelperIdempotentAndExpiryPurge(t *testing.T) {
	db := openArchive3827DB(t)
	userID := "00000000-0000-4000-8000-000000008327"
	now := time.Now().UTC().Truncate(time.Second)

	// Helper: metadata from media_assets, 3-year expiry, idempotent replay.
	key := "id_photos/3827_archive_helper.jpg"
	if err := db.Exec(`INSERT INTO media_assets
		(id, storage_key, source_type, source_id, is_referenced, ref_count, file_size, file_type, content_sha256, created_at, last_referenced_at)
		VALUES (?, ?, ?, ?, 1, 1, 123, 'image', 'sha-helper', ?, ?)`,
		"asset-helper-3827", key, SourceTypeIDPhoto, userID, now, now).Error; err != nil {
		t.Fatalf("seed asset: %v", err)
	}
	var rec1, rec2 *models.IdentityMediaArchive
	err := db.Transaction(func(tx *gorm.DB) error {
		var err error
		rec1, err = ArchiveIdentityPhotoTx(tx, userID, "front", key, "review_rejected", now)
		if err != nil {
			return err
		}
		rec2, err = ArchiveIdentityPhotoTx(tx, userID, "front", key, "review_rejected", now.Add(time.Hour))
		return err
	})
	if err != nil {
		t.Fatalf("archive helper: %v", err)
	}
	if rec1 == nil || rec2 == nil || rec1.ID != rec2.ID ||
		!rec1.ExpiresAt.Equal(rec1.ArchivedAt.AddDate(3, 0, 0)) ||
		archiveSHA3827(rec1) != "sha-helper" || rec1.SizeBytes != 123 {
		t.Fatalf("archive helper mismatch: rec1=%+v rec2=%+v", rec1, rec2)
	}
	var asset models.MediaAsset
	if err := db.Where("storage_key = ?", key).First(&asset).Error; err != nil || asset.IsReferenced {
		t.Fatalf("archived asset must stay and be unreferenced: err=%v is_referenced=%v", err, asset.IsReferenced)
	}
	// Missing media_assets metadata still archives with unavailable sha/0 size.
	var missing *models.IdentityMediaArchive
	if err := db.Transaction(func(tx *gorm.DB) error {
		var err error
		missing, err = ArchiveIdentityPhotoTx(tx, userID, "back", "id_photos/3827_missing_meta.jpg", "identity_info_changed", now)
		return err
	}); err != nil {
		t.Fatalf("archive missing metadata: %v", err)
	}
	if missing == nil || missing.SHA256 != "unavailable" || missing.SizeBytes != 0 {
		t.Fatalf("missing metadata fallback wrong: %+v", missing)
	}

	// Expired + unexpired archive rows for purge pass.
	expKey := "id_photos/3827_expired.jpg"
	futureKey := "id_photos/3827_future.jpg"
	if err := db.Create(&models.MediaAsset{
		ID: "asset-exp-3827", StorageKey: expKey, SourceType: SourceTypeIDPhoto, SourceID: userID,
		IsReferenced: false, RefCount: 1, FileSize: 4, FileType: "image", CreatedAt: now, LastReferencedAt: now,
	}).Error; err != nil {
		t.Fatalf("seed expired asset: %v", err)
	}
	expRec := models.IdentityMediaArchive{
		ID: "arch-exp-3827", UserID: userID, StorageKey: expKey, SourceType: SourceTypeIDPhoto,
		Side: "front", FileType: "image", SizeBytes: 4, SHA256: "sha-exp",
		KeyRef: IdentityMediaPurgeKeyRef(expKey), Reason: "review_rejected",
		IdempotencyKey: "archive:exp:3827", ArchivedAt: now.AddDate(-3, 0, -1),
		ExpiresAt: now.Add(-time.Hour), Status: IdentityMediaArchiveStatusArchived,
		CreatedAt: now, UpdatedAt: now,
	}
	futureRec := models.IdentityMediaArchive{
		ID: "arch-future-3827", UserID: userID, StorageKey: futureKey, SourceType: SourceTypeIDPhoto,
		Side: "back", FileType: "image", SizeBytes: 4, SHA256: "sha-future",
		KeyRef: IdentityMediaPurgeKeyRef(futureKey), Reason: "review_rejected",
		IdempotencyKey: "archive:future:3827", ArchivedAt: now,
		ExpiresAt: now.AddDate(3, 0, 0), Status: IdentityMediaArchiveStatusArchived,
		CreatedAt: now, UpdatedAt: now,
	}
	if err := db.Create(&expRec).Error; err != nil {
		t.Fatalf("seed expired rec: %v", err)
	}
	if err := db.Create(&futureRec).Error; err != nil {
		t.Fatalf("seed future rec: %v", err)
	}
	storage := &fakePurgeStorage3827{}
	if err := purgeExpiredIdentityMediaArchives(db, storage, now); err != nil {
		t.Fatalf("expiry purge: %v", err)
	}
	var afterExp, afterFuture models.IdentityMediaArchive
	if err := db.Where("id = ?", expRec.ID).First(&afterExp).Error; err != nil {
		t.Fatalf("reload expired rec: %v", err)
	}
	if err := db.Where("id = ?", futureRec.ID).First(&afterFuture).Error; err != nil {
		t.Fatalf("reload future rec: %v", err)
	}
	var audit models.AuditLog
	auditErr := db.Where("action = ? AND resource_id = ?", AuditActionIdentityMediaArchivePurged, userID).First(&audit).Error
	auditDetails := ""
	if audit.Details != nil {
		auditDetails = *audit.Details
	}
	deletedContains := false
	for _, k := range storage.deleted {
		if k == expKey {
			deletedContains = true
		}
	}
	expiryOK := afterExp.Status == IdentityMediaArchiveStatusPurged &&
		afterExp.StorageKey == "" && afterExp.PurgedAt != nil &&
		auditErr == nil && strings.Contains(auditDetails, expRec.KeyRef) &&
		!strings.Contains(auditDetails, expKey) &&
		deletedContains &&
		afterFuture.Status == IdentityMediaArchiveStatusArchived &&
		afterFuture.StorageKey == futureKey
	var residualAssets int64
	db.Model(&models.MediaAsset{}).Where("storage_key = ?", expKey).Count(&residualAssets)
	expiryOK = expiryOK && residualAssets == 0
	t.Logf("#3827 R3_ARCHIVE_EXPIRY_PURGED=%d", bool3827(expiryOK))
	if !expiryOK {
		t.Fatalf("expiry purge mismatch: exp=%+v future=%+v auditErr=%v audit=%s deleted=%v assets=%d",
			afterExp, afterFuture, auditErr, auditDetails, storage.deleted, residualAssets)
	}

	// Failure retry exhaustion: attempts increment, status failed + audit + key_ref only.
	failKey := "id_photos/3827_archive_fail.jpg"
	failRec := models.IdentityMediaArchive{
		ID: "arch-fail-3827", UserID: userID, StorageKey: failKey, SourceType: SourceTypeIDPhoto,
		Side: "other", FileType: "image", SizeBytes: 4, SHA256: "unavailable",
		KeyRef: IdentityMediaPurgeKeyRef(failKey), Reason: "account_cancelled",
		IdempotencyKey: "archive:fail:3827", ArchivedAt: now.AddDate(-3, 0, -1),
		ExpiresAt: now.Add(-time.Hour), Status: IdentityMediaArchiveStatusArchived,
		CreatedAt: now, UpdatedAt: now,
	}
	if err := db.Create(&failRec).Error; err != nil {
		t.Fatalf("seed fail rec: %v", err)
	}
	failStorage := &fakePurgeStorage3827{deleteErr: errors.New("disk full for " + failKey)}
	for i := 1; i <= IdentityMediaArchiveMaxAttempts; i++ {
		_ = purgeExpiredIdentityMediaArchives(db, failStorage, now)
		var current models.IdentityMediaArchive
		if err := db.Where("id = ?", failRec.ID).First(&current).Error; err != nil {
			t.Fatalf("reload fail rec: %v", err)
		}
		if i < IdentityMediaArchiveMaxAttempts {
			if current.Status != IdentityMediaArchiveStatusArchived || current.Attempts != i {
				t.Fatalf("attempt %d: status=%s attempts=%d", i, current.Status, current.Attempts)
			}
		}
	}
	var storedFail models.IdentityMediaArchive
	if err := db.Where("id = ?", failRec.ID).First(&storedFail).Error; err != nil {
		t.Fatalf("reload exhausted rec: %v", err)
	}
	var failAudit models.AuditLog
	failAuditErr := db.Where("action = ? AND resource_id = ?", AuditActionIdentityMediaArchiveFailed, userID).First(&failAudit).Error
	failAuditDetails := ""
	if failAudit.Details != nil {
		failAuditDetails = *failAudit.Details
	}
	failOK := storedFail.Status == IdentityMediaArchiveStatusFailed &&
		storedFail.Attempts == IdentityMediaArchiveMaxAttempts &&
		storedFail.LastError != "" && !strings.Contains(storedFail.LastError, failKey) &&
		failAuditErr == nil && strings.Contains(failAuditDetails, failRec.KeyRef) &&
		!strings.Contains(failAuditDetails, failKey)
	retryVal := 0
	if failOK {
		retryVal = 1
	}
	t.Logf("#3827 R3_ARCHIVE_RETRY_EXHAUST_ALERT=%d", retryVal)
	if !failOK {
		t.Fatalf("exhaustion alert missing: rec=%+v auditErr=%v audit=%s", storedFail, failAuditErr, failAuditDetails)
	}
}

func strPtrSvc3827(s string) *string { return &s }

func archiveSHA3827(a *models.IdentityMediaArchive) string {
	if a == nil || strings.TrimSpace(a.SHA256) == "" {
		return "unavailable"
	}
	return a.SHA256
}

func TestIdentityMediaArchive3827GCOrphansBounds(t *testing.T) {
	db := openArchive3827DB(t)
	base := filepath.Join(".", "uploads", "media")
	old := time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC)
	now := time.Now().UTC()

	type mediaSeed struct {
		id, key, srcType string
		ref              int
	}
	seeds := []mediaSeed{
		{"gc3827-archived", "id_photos/3827_gc_archived.jpg", SourceTypeIDPhoto, 0},
		{"gc3827-current", "id_photos/3827_gc_current.jpg", SourceTypeIDPhoto, 0},
		{"gc3827-other-user", "id_photos/3827_gc_other_user.jpg", SourceTypeIDPhoto, 0},
		{"gc3827-unreviewed", "face_captures/3827-gc-unreviewed/selfie.jpg", SourceTypeFaceCapture, 0},
		{"gc3827-content", "content_image/3827_gc_business.webp", SourceTypeContentImage, 1},
		{"gc3827-avatar", "avatar/3827_gc_business.png", SourceTypeAvatar, 1},
		{"gc3827-inst", "instrument_media/3827_gc_business.jpg", SourceTypeInstrumentMedia, 1},
	}
	for _, s := range seeds {
		full := filepath.Join(base, filepath.FromSlash(s.key))
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatalf("mkdir: %v", err)
		}
		if err := os.WriteFile(full, []byte("x"), 0o644); err != nil {
			t.Fatalf("write: %v", err)
		}
		if err := db.Exec(`INSERT INTO media_assets
			(id, storage_key, source_type, source_id, is_referenced, ref_count, file_size, file_type, created_at, last_referenced_at)
			VALUES (?, ?, ?, 'src-3827', ?, 1, 1, 'image', ?, ?)`,
			s.id, s.key, s.srcType, s.ref, old, old).Error; err != nil {
			t.Fatalf("seed media asset: %v", err)
		}
	}
	t.Cleanup(func() {
		for _, s := range seeds {
			_ = os.Remove(filepath.Join(base, filepath.FromSlash(s.key)))
		}
		_ = os.Remove(filepath.Join(base, "face_captures", "3827-gc-unreviewed"))
		_ = os.Remove(filepath.Join(base, "face_captures"))
		_ = os.Remove(filepath.Join(base, "id_photos"))
		_ = os.Remove(filepath.Join(base, "content_image"))
		_ = os.Remove(filepath.Join(base, "avatar"))
		_ = os.Remove(filepath.Join(base, "instrument_media"))
	})

	userID := "00000000-0000-4000-8000-000000008399"
	otherUserID := "00000000-0000-4000-8000-000000008400"
	if err := db.Exec(`INSERT INTO users (id, tenant_id, id_photo_front) VALUES (?, ?, ?)`,
		userID, "00000000-0000-4000-8000-000000000001", "id_photos/3827_gc_current.jpg").Error; err != nil {
		t.Fatalf("seed user: %v", err)
	}
	if err := db.Exec(`INSERT INTO users (id, tenant_id, id_photo_front) VALUES (?, ?, ?)`,
		otherUserID, "00000000-0000-4000-8000-000000000002", "id_photos/3827_gc_other_user.jpg").Error; err != nil {
		t.Fatalf("seed other user: %v", err)
	}
	if err := db.Create(&models.IdentityMediaArchive{
		ID: "arch-gc-3827", UserID: userID, StorageKey: "id_photos/3827_gc_archived.jpg",
		SourceType: SourceTypeIDPhoto, Side: "front", FileType: "image", SizeBytes: 1,
		SHA256: "unavailable", KeyRef: IdentityMediaPurgeKeyRef("id_photos/3827_gc_archived.jpg"),
		Reason: "review_rejected", IdempotencyKey: "archive:gc:3827",
		ArchivedAt: now, ExpiresAt: now.AddDate(3, 0, 0),
		Status: IdentityMediaArchiveStatusArchived, CreatedAt: now, UpdatedAt: now,
	}).Error; err != nil {
		t.Fatalf("seed archive: %v", err)
	}

	svc := &MediaCleanupService{db: db}
	if _, err := svc.GCOrphans(false); err != nil {
		t.Fatalf("GCOrphans: %v", err)
	}

	exists := func(key, id string) bool {
		if _, err := os.Stat(filepath.Join(base, filepath.FromSlash(key))); err != nil {
			return false
		}
		var n int64
		db.Model(&models.MediaAsset{}).Where("id = ?", id).Count(&n)
		return n == 1
	}
	archivedKeep := exists("id_photos/3827_gc_archived.jpg", "gc3827-archived")
	currentKeep := exists("id_photos/3827_gc_current.jpg", "gc3827-current")
	otherKeep := exists("id_photos/3827_gc_other_user.jpg", "gc3827-other-user")
	unreviewedKeep := exists("face_captures/3827-gc-unreviewed/selfie.jpg", "gc3827-unreviewed")
	businessIntact := exists("content_image/3827_gc_business.webp", "gc3827-content") &&
		exists("avatar/3827_gc_business.png", "gc3827-avatar") &&
		exists("instrument_media/3827_gc_business.jpg", "gc3827-inst")

	t.Logf("#3827 R3_GC_ARCHIVE_KEEP=%d", bool3827(archivedKeep && currentKeep && otherKeep))
	t.Logf("#3827 R3_GC_UNREVIEWED_KEEP=%d", bool3827(unreviewedKeep))
	t.Logf("#3827 R3_GC_BUSINESS_INTACT=%d", bool3827(businessIntact))
	if !archivedKeep || !currentKeep || !otherKeep {
		t.Fatalf("GC deleted protected ID photos: archived=%v current=%v other=%v", archivedKeep, currentKeep, otherKeep)
	}
	if !unreviewedKeep {
		t.Fatalf("GC deleted unreviewed face capture")
	}
	if !businessIntact {
		t.Fatalf("GC deleted business assets")
	}
}

func TestIdentityMediaArchive3827PurgeRejectsIDPhotoPayload(t *testing.T) {
	db := openArchive3827DB(t)
	// identity_media_purge_tasks is created by migration in production; recreate minimal here.
	if err := db.Exec(`CREATE TABLE identity_media_purge_tasks (
		id TEXT PRIMARY KEY,
		idempotency_key TEXT NOT NULL UNIQUE,
		user_id TEXT NOT NULL,
		batch_id TEXT,
		kind TEXT,
		purge_prefix TEXT,
		payload TEXT NOT NULL DEFAULT '[]',
		status TEXT NOT NULL DEFAULT 'pending',
		attempts INTEGER NOT NULL DEFAULT 0,
		last_error TEXT,
		created_at DATETIME,
		updated_at DATETIME,
		completed_at DATETIME
	)`).Error; err != nil {
		t.Fatalf("create purge table: %v", err)
	}
	userID := "00000000-0000-4000-8000-000000008327"
	idKey := "id_photos/3827_never_delete.jpg"
	payload, _ := json.Marshal([]IdentityMediaPurgeItem{
		{Key: idKey, SourceType: SourceTypeIDPhoto, SourceID: userID, FileType: "image", SizeBytes: 4, SHA256: "unavailable", KeyRef: IdentityMediaPurgeKeyRef(idKey)},
	})
	now := time.Now()
	task := models.IdentityMediaPurgeTask{
		ID: "task-bad-3827", IdempotencyKey: "batch:bad-3827", UserID: userID,
		Kind: "registration", Payload: string(payload), Status: IdentityMediaPurgeStatusPending,
		CreatedAt: now, UpdatedAt: now,
	}
	if err := db.Create(&task).Error; err != nil {
		t.Fatalf("seed task: %v", err)
	}
	storage := &fakePurgeStorage3827{}
	err := purgeIdentityMediaByTask(db, storage, task.ID)
	if err == nil {
		t.Fatalf("id_photo payload must be rejected")
	}
	if len(storage.deleted) != 0 {
		t.Fatalf("id_photo must never be deleted: %v", storage.deleted)
	}
	var stored models.IdentityMediaPurgeTask
	if err := db.Where("id = ?", task.ID).First(&stored).Error; err != nil {
		t.Fatalf("reload task: %v", err)
	}
	if stored.Status != IdentityMediaPurgeStatusPending {
		t.Fatalf("rejected task must stay pending, got %s", stored.Status)
	}
	fmt.Println("#3827 R3_PURGE_REJECTS_ID_PHOTO=1")
}
