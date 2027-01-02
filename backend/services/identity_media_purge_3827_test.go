package services

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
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

func openPurge3827DB(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{Logger: logger.Default.LogMode(logger.Silent)})
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	stmts := []string{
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
		`CREATE TABLE identity_media_purge_tasks (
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
	}
	for _, stmt := range stmts {
		if err := db.Exec(stmt).Error; err != nil {
			t.Fatalf("create schema: %v", err)
		}
	}
	database.SetDB(db)
	return db
}

type fakePurgeStorage3827 struct {
	deleteErr  error
	deleted    []string
	statExists bool
	statCalled bool
}

func (f *fakePurgeStorage3827) Upload(context.Context, string, io.Reader, string) error { return nil }
func (f *fakePurgeStorage3827) GetURL(context.Context, string) (string, error)          { return "", nil }
func (f *fakePurgeStorage3827) Delete(_ context.Context, key string) error {
	f.deleted = append(f.deleted, key)
	return f.deleteErr
}
func (f *fakePurgeStorage3827) DeletePrefix(context.Context, string) error { return nil }
func (f *fakePurgeStorage3827) Copy(context.Context, string, string) error { return nil }
func (f *fakePurgeStorage3827) Rename(context.Context, string, string) error {
	return nil
}
func (f *fakePurgeStorage3827) Stat(context.Context, string) (int64, bool, error) {
	f.statCalled = true
	return 10, f.statExists, nil
}
func (f *fakePurgeStorage3827) List(context.Context, string) ([]MediaObject, error) {
	return nil, nil
}
func (f *fakePurgeStorage3827) Read(context.Context, string) ([]byte, error) { return nil, nil }

func TestIdentityMediaPurge3827SuccessIdempotent(t *testing.T) {
	db := openPurge3827DB(t)
	userID := "00000000-0000-4000-8000-000000003827"
	photoKey := "face_captures/" + userID + "/batch/photo.jpg"
	selfieKey := "face_captures/" + userID + "/batch/selfie.jpg"
	base := filepath.Join(".", "uploads", "media")
	files := []string{
		filepath.Join(base, filepath.FromSlash(photoKey)),
		filepath.Join(base, filepath.FromSlash(selfieKey)),
	}
	for _, f := range files {
		if err := os.MkdirAll(filepath.Dir(f), 0o755); err != nil {
			t.Fatalf("mkdir: %v", err)
		}
		if err := os.WriteFile(f, []byte("data"), 0o644); err != nil {
			t.Fatalf("write file: %v", err)
		}
	}
	t.Cleanup(func() {
		for _, f := range files {
			_ = os.Remove(f)
		}
	})

	now := time.Now()
	if err := db.Create(&models.MediaAsset{
		ID: "11111111-0000-4000-8000-000000003827", StorageKey: photoKey,
		SourceType: SourceTypeFaceCapture, SourceID: "batch", IsReferenced: true, RefCount: 1,
		FileSize: 4, FileType: "image", CreatedAt: now, LastReferencedAt: now,
	}).Error; err != nil {
		t.Fatalf("seed asset: %v", err)
	}
	payload, _ := json.Marshal([]IdentityMediaPurgeItem{
		{Key: photoKey, SourceType: SourceTypeFaceCapture, SourceID: "batch", FileType: "image", SizeBytes: 4, SHA256: "unavailable", KeyRef: IdentityMediaPurgeKeyRef(photoKey)},
		{Key: selfieKey, SourceType: SourceTypeFaceCapture, SourceID: "batch", FileType: "image", SizeBytes: 4, SHA256: "unavailable", KeyRef: IdentityMediaPurgeKeyRef(selfieKey)},
	})
	task := models.IdentityMediaPurgeTask{
		ID: "22222222-0000-4000-8000-000000003827", IdempotencyKey: "batch:3827",
		UserID: userID, BatchID: "33333333-0000-4000-8000-000000003827", Kind: "registration",
		Payload: string(payload), Status: IdentityMediaPurgeStatusPending, CreatedAt: now, UpdatedAt: now,
	}
	if err := db.Create(&task).Error; err != nil {
		t.Fatalf("seed task: %v", err)
	}

	if err := PurgeIdentityMediaByTask(task.ID); err != nil {
		t.Fatalf("purge failed: %v", err)
	}
	if err := PurgeIdentityMediaByTask(task.ID); err != nil {
		t.Fatalf("idempotent purge failed: %v", err)
	}
	var stored models.IdentityMediaPurgeTask
	if err := db.Where("id = ?", task.ID).First(&stored).Error; err != nil {
		t.Fatalf("reload task: %v", err)
	}
	var remaining int64
	db.Model(&models.MediaAsset{}).Where("storage_key = ?", photoKey).Count(&remaining)
	filesGone := true
	for _, f := range files {
		if _, err := os.Stat(f); !os.IsNotExist(err) {
			filesGone = false
		}
	}
	payloadClean := !strings.Contains(stored.Payload, photoKey) &&
		!strings.Contains(stored.Payload, selfieKey) &&
		strings.Contains(stored.Payload, IdentityMediaPurgeKeyRef(photoKey))
	if stored.Status != IdentityMediaPurgeStatusDone || stored.CompletedAt == nil ||
		remaining != 0 || !filesGone || !payloadClean {
		t.Fatalf("unexpected purge result: status=%s completed=%v remaining=%d filesGone=%v payload=%s",
			stored.Status, stored.CompletedAt, remaining, filesGone, stored.Payload)
	}
	fmt.Println("#3827 R3_SERVICE_SUCCESS_IDEMPOTENT=1")
}

func TestIdentityMediaPurge3827RetryExhaustedAlert(t *testing.T) {
	db := openPurge3827DB(t)
	userID := "00000000-0000-4000-8000-000000003828"
	photoKey := "face_captures/" + userID + "/batch/fail.jpg"
	now := time.Now()
	payload, _ := json.Marshal([]IdentityMediaPurgeItem{
		{Key: photoKey, SourceType: SourceTypeFaceCapture, SourceID: "batch", FileType: "image", SizeBytes: 4, SHA256: "unavailable", KeyRef: IdentityMediaPurgeKeyRef(photoKey)},
	})
	task := models.IdentityMediaPurgeTask{
		ID: "22222222-0000-4000-8000-000000003828", IdempotencyKey: "batch:3828",
		UserID: userID, BatchID: "33333333-0000-4000-8000-000000003828", Kind: "registration",
		Payload: string(payload), Status: IdentityMediaPurgeStatusPending, CreatedAt: now, UpdatedAt: now,
	}
	if err := db.Create(&task).Error; err != nil {
		t.Fatalf("seed task: %v", err)
	}
	storage := &fakePurgeStorage3827{deleteErr: errors.New("disk full for " + photoKey)}

	for i := 1; i <= IdentityMediaPurgeMaxAttempts; i++ {
		err := purgeIdentityMediaByTask(db, storage, task.ID)
		if err == nil {
			t.Fatalf("attempt %d must fail", i)
		}
		var current models.IdentityMediaPurgeTask
		if err := db.Where("id = ?", task.ID).First(&current).Error; err != nil {
			t.Fatalf("reload task: %v", err)
		}
		if i < IdentityMediaPurgeMaxAttempts && current.Status != IdentityMediaPurgeStatusPending {
			t.Fatalf("attempt %d must remain pending, got %s", i, current.Status)
		}
	}

	var stored models.IdentityMediaPurgeTask
	if err := db.Where("id = ?", task.ID).First(&stored).Error; err != nil {
		t.Fatalf("reload task: %v", err)
	}
	var audit models.AuditLog
	if err := db.Where("action = ? AND resource_id = ?", AuditActionIdentityMediaPurgeFailed, userID).
		First(&audit).Error; err != nil {
		t.Fatalf("expected exhaustion audit log: %v", err)
	}
	details := ""
	if audit.Details != nil {
		details = *audit.Details
	}
	alertOK := stored.Status == IdentityMediaPurgeStatusFailed &&
		stored.Attempts == IdentityMediaPurgeMaxAttempts &&
		stored.LastError != "" && !strings.Contains(stored.LastError, photoKey) &&
		strings.Contains(details, task.ID) &&
		strings.Contains(details, IdentityMediaPurgeKeyRef(photoKey)) &&
		!strings.Contains(details, photoKey)
	v := 0
	if alertOK {
		v = 1
	}
	t.Logf("#3827 R3_RETRY_EXHAUST_ALERT=%d", v)
	if !alertOK {
		t.Fatalf("exhaustion alert missing: task=%+v auditDetails=%s", stored, details)
	}
}

func TestIdentityMediaPurge3827DualStorageDeletesLocalColdBackup(t *testing.T) {
	db := openPurge3827DB(t)
	userID := "00000000-0000-4000-8000-000000003829"
	photoKey := "face_captures/" + userID + "/batch/dual.jpg"
	now := time.Now()
	payload, _ := json.Marshal([]IdentityMediaPurgeItem{
		{Key: photoKey, SourceType: SourceTypeFaceCapture, SourceID: "batch", FileType: "image", SizeBytes: 4, SHA256: "unavailable", KeyRef: IdentityMediaPurgeKeyRef(photoKey)},
	})
	task := models.IdentityMediaPurgeTask{
		ID: "22222222-0000-4000-8000-000000003829", IdempotencyKey: "batch:3829",
		UserID: userID, BatchID: "33333333-0000-4000-8000-000000003829", Kind: "registration",
		Payload: string(payload), Status: IdentityMediaPurgeStatusPending, CreatedAt: now, UpdatedAt: now,
	}
	if err := db.Create(&task).Error; err != nil {
		t.Fatalf("seed task: %v", err)
	}
	// Primary (OSS) reports the object missing while the local cold backup still
	// holds it; purge must not skip the local copy based on primary Stat.
	primary := &fakePurgeStorage3827{statExists: false}
	local := &fakePurgeStorage3827{statExists: true}
	dual := NewDualStorage(primary, local)

	if err := purgeIdentityMediaByTask(db, dual, task.ID); err != nil {
		t.Fatalf("dual purge failed: %v", err)
	}
	contains := func(slice []string, want string) bool {
		for _, s := range slice {
			if s == want {
				return true
			}
		}
		return false
	}
	bothDeleted := contains(primary.deleted, photoKey) && contains(local.deleted, photoKey)
	var stored models.IdentityMediaPurgeTask
	if err := db.Where("id = ?", task.ID).First(&stored).Error; err != nil {
		t.Fatalf("reload task: %v", err)
	}
	if !bothDeleted || stored.Status != IdentityMediaPurgeStatusDone {
		t.Fatalf("dual purge must delete both backends: primary=%v local=%v status=%s",
			primary.deleted, local.deleted, stored.Status)
	}
	t.Logf("#3827 R3_DUAL_STORAGE_LOCAL_PURGED=1")
}
