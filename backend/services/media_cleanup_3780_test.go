package services

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

func bit3780(v bool) int {
	if v {
		return 1
	}
	return 0
}

func openMedia3780DB(t *testing.T) *gorm.DB {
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
			created_at DATETIME,
			last_referenced_at DATETIME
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
		requireNoErr(t, db.Exec(stmt).Error)
	}
	database.SetDB(db)
	return db
}

func TestMediaRegistry3780_SaveRemovalMarksUnreferenced(t *testing.T) {
	db := openMedia3780DB(t)
	ctx := context.Background()
	reg := NewMediaRegistry()

	requireNoErr(t, reg.ReconcileHTMLRefs(ctx, "3780_handbook",
		`<p><img src="/uploads/media/3780_keep.webp"><img src="/uploads/media/3780_drop.webp"></p>`))
	requireNoErr(t, reg.ReconcileHTMLRefs(ctx, "3780_handbook",
		`<p><img src="/uploads/media/3780_keep.webp"></p>`))

	var keep, drop models.MediaAsset
	requireNoErr(t, db.Where("storage_key = ?", "3780_keep.webp").First(&keep).Error)
	requireNoErr(t, db.Where("storage_key = ?", "3780_drop.webp").First(&drop).Error)

	removedUnreferenced := keep.IsReferenced && !drop.IsReferenced
	fmt.Printf("GO3780_RECONCILE_REMOVED_UNREFERENCED=%d\n", bit3780(removedUnreferenced))
	if !removedUnreferenced {
		t.Errorf("reconcile removal: keep.is_referenced=%v drop.is_referenced=%v", keep.IsReferenced, drop.IsReferenced)
	}
}

func TestOrphanGC3780_ReconcileThenScheduledCleanup(t *testing.T) {
	db := openMedia3780DB(t)
	ctx := context.Background()
	reg := NewMediaRegistry()

	base := filepath.Join(".", "uploads", "media")
	requireNoErr(t, os.MkdirAll(base, 0o755))
	keys := []string{"3780_keep.webp", "3780_drop.webp", "3780_fresh.webp"}
	for _, k := range keys {
		requireNoErr(t, os.WriteFile(filepath.Join(base, k), []byte("x"), 0o644))
	}
	t.Cleanup(func() {
		for _, k := range keys {
			os.Remove(filepath.Join(base, k))
		}
		os.Remove(base)
		os.Remove(filepath.Join(".", "uploads"))
	})

	// Save HTML with keep + drop, then save without drop -> drop unreferenced.
	requireNoErr(t, reg.ReconcileHTMLRefs(ctx, "3780_handbook",
		`<p><img src="/uploads/media/3780_keep.webp"><img src="/uploads/media/3780_drop.webp"></p>`))
	requireNoErr(t, reg.ReconcileHTMLRefs(ctx, "3780_handbook",
		`<p><img src="/uploads/media/3780_keep.webp"></p>`))

	// Age the removed image beyond the grace period.
	old := time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC)
	requireNoErr(t, db.Model(&models.MediaAsset{}).
		Where("storage_key = ?", "3780_drop.webp").
		Update("last_referenced_at", old).Error)

	// Fresh unreferenced asset still inside the grace period.
	requireNoErr(t, reg.RegisterAsset(ctx, "3780_fresh.webp", SourceTypeContentImage, "3780_fresh_source", 0, "image"))
	requireNoErr(t, reg.MarkUnreferenced(ctx, "3780_fresh.webp"))

	s := &MediaCleanupService{db: db}
	err := s.runScheduledMaintenance()
	requireNoErr(t, err)

	_, dropStatErr := os.Stat(filepath.Join(base, "3780_drop.webp"))
	var dropRow models.MediaAsset
	dropRowErr := db.Where("storage_key = ?", "3780_drop.webp").First(&dropRow).Error
	deletedAfterGrace := os.IsNotExist(dropStatErr) && dropRowErr != nil

	_, keepStatErr := os.Stat(filepath.Join(base, "3780_keep.webp"))
	var keepRow models.MediaAsset
	keepRowErr := db.Where("storage_key = ?", "3780_keep.webp").First(&keepRow).Error
	referencedKept := keepStatErr == nil && keepRowErr == nil && keepRow.IsReferenced

	_, freshStatErr := os.Stat(filepath.Join(base, "3780_fresh.webp"))
	var freshRow models.MediaAsset
	freshRowErr := db.Where("storage_key = ?", "3780_fresh.webp").First(&freshRow).Error
	freshKept := freshStatErr == nil && freshRowErr == nil && !freshRow.IsReferenced

	fmt.Printf("GO3780_GC_DELETES_UNREFERENCED_AFTER_GRACE=%d\n", bit3780(deletedAfterGrace))
	fmt.Printf("GO3780_SCHEDULED_MAINTENANCE_RUNS_GC=%d\n", bit3780(err == nil && deletedAfterGrace))
	fmt.Printf("GO3780_NEGATIVE_REFERENCED_KEPT=%d\n", bit3780(referencedKept))
	fmt.Printf("GO3780_NEGATIVE_FRESH_UNREFERENCED_KEPT=%d\n", bit3780(freshKept))

	if !deletedAfterGrace {
		t.Errorf("drop after grace not deleted: statErr=%v rowErr=%v", dropStatErr, dropRowErr)
	}
	if !referencedKept {
		t.Errorf("referenced image must be kept: statErr=%v rowErr=%v", keepStatErr, keepRowErr)
	}
	if !freshKept {
		t.Errorf("fresh unreferenced image within grace must be kept: statErr=%v rowErr=%v", freshStatErr, freshRowErr)
	}
}

// TestMediaCleanup3780_IdentityPurgeBoundary (#3827 D4): GC must keep
// unreviewed face_captures (pending media stays exempt) and referenced business
// assets untouched; post-review purge is driven by identity_media_purge_tasks.
func TestMediaCleanup3780_IdentityPurgeBoundary(t *testing.T) {
	db := openMedia3780DB(t)
	base := filepath.Join(".", "uploads", "media")
	type seeded struct {
		key     string
		full    string
		rowID   string
		ref     int
		srcType string
	}
	items := []seeded{
		{"face_captures/3827-unreviewed/selfie.jpg", "", "gc3827-face", 0, SourceTypeFaceCapture},
		{"content_image/3827-business.webp", "", "gc3827-content", 1, SourceTypeContentImage},
		{"avatar/3827-business.png", "", "gc3827-avatar", 1, SourceTypeAvatar},
		{"instrument_media/3827-business.jpg", "", "gc3827-inst", 1, SourceTypeInstrumentMedia},
	}
	old := time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC)
	for i := range items {
		items[i].full = filepath.Join(base, filepath.FromSlash(items[i].key))
		requireNoErr(t, os.MkdirAll(filepath.Dir(items[i].full), 0o755))
		requireNoErr(t, os.WriteFile(items[i].full, []byte("x"), 0o644))
		requireNoErr(t, db.Exec(
			`INSERT INTO media_assets (id, storage_key, source_type, source_id, is_referenced, ref_count, file_size, file_type, created_at, last_referenced_at)
			 VALUES (?, ?, ?, ?, ?, 1, 1, 'image', ?, ?)`,
			items[i].rowID, items[i].key, items[i].srcType, "3827-src", items[i].ref, old, old).Error)
	}
	t.Cleanup(func() {
		for _, it := range items {
			_ = os.Remove(it.full)
		}
	})

	s := &MediaCleanupService{db: db}
	_, err := s.GCOrphans(false)
	requireNoErr(t, err)

	unreviewedKeep := false
	businessIntact := true
	for _, it := range items {
		_, statErr := os.Stat(it.full)
		var count int64
		requireNoErr(t, db.Model(&models.MediaAsset{}).Where("id = ?", it.rowID).Count(&count).Error)
		exists := statErr == nil && count == 1
		if it.srcType == SourceTypeFaceCapture {
			unreviewedKeep = exists
		} else if !exists {
			businessIntact = false
		}
	}
	u := 0
	if unreviewedKeep {
		u = 1
	}
	b := 0
	if businessIntact {
		b = 1
	}
	t.Logf("#3827 R3_GC_UNREVIEWED_KEEP=%d", u)
	t.Logf("#3827 R3_GC_BUSINESS_INTACT=%d", b)
	if !unreviewedKeep || !businessIntact {
		t.Fatalf("GC boundary failed: unreviewedKeep=%v businessIntact=%v", unreviewedKeep, businessIntact)
	}
}
