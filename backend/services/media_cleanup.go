package services

import (
	"context"
	"fmt"
	"log"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

type MediaCleanupService struct {
	db     *gorm.DB
	ticker *time.Ticker
	done   chan bool
}

func NewMediaCleanupService() *MediaCleanupService {
	return &MediaCleanupService{
		db:   database.GetDB(),
		done: make(chan bool),
	}
}

func (s *MediaCleanupService) Start() {
	s.ticker = time.NewTicker(24 * time.Hour)
	go func() {
		s.clean()
		for {
			select {
			case <-s.ticker.C:
				if err := s.runScheduledMaintenance(); err != nil {
					log.Printf("[MediaCleanupService] scheduled maintenance error: %v", err)
				}
			case <-s.done:
				s.ticker.Stop()
				return
			}
		}
	}()
	log.Println("[MediaCleanupService] started - runs daily (retention: 180 days default)")
}

// runScheduledMaintenance runs the daily retention cleanup and the orphan GC
// pass (#3780). Both phases always run; the first error is returned for logging.
func (s *MediaCleanupService) runScheduledMaintenance() error {
	var firstErr error
	if err := s.clean(); err != nil {
		firstErr = err
	}
	if _, err := s.GCOrphans(false); err != nil && firstErr == nil {
		firstErr = err
	}
	return firstErr
}

func (s *MediaCleanupService) Stop() {
	s.done <- true
}

func (s *MediaCleanupService) clean() error {
	retentionDays := 180
	var setting models.SystemSetting
	if err := s.db.Where("setting_key = ?", "media_retention_days").First(&setting).Error; err == nil {
		if days, err := strconv.Atoi(setting.SettingValue); err == nil && days > 0 {
			retentionDays = days
		}
	}
	if retentionDays < 1 {
		retentionDays = 180
	}

	cutoff := time.Now().AddDate(0, 0, -retentionDays)

	// Only delete process record types (not display)
	var expired []models.InstrumentMedia
	if err := s.db.Where("batch_type != ? AND created_at < ?", "display", cutoff).
		Find(&expired).Error; err != nil {
		return fmt.Errorf("failed to query expired media: %w", err)
	}

	if len(expired) == 0 {
		return nil
	}

	log.Printf("[MediaCleanupService] Deleting %d expired process records (older than %d days)", len(expired), retentionDays)

	storage := NewMediaStorage()
	ctx := context.Background()

	for _, m := range expired {
		// Delete the physical file plus derived variants.
		if err := storage.Delete(ctx, m.StorageKey); err != nil {
			log.Printf("[MediaCleanupService] delete file %s failed: %v", m.StorageKey, err)
		}
		base := strings.TrimSuffix(m.StorageKey, filepath.Ext(m.StorageKey))
		for _, suffix := range []string{"_display.webp", "_thumb.jpg"} {
			if err := storage.Delete(ctx, base+suffix); err != nil {
				log.Printf("[MediaCleanupService] delete derived %s failed: %v", base+suffix, err)
			}
		}
		// Mark the asset unreferenced in the registry (physical file already gone).
		if err := NewMediaRegistry().MarkUnreferenced(ctx, m.StorageKey); err != nil {
			log.Printf("[MediaCleanupService] mark %s unreferenced failed: %v", m.StorageKey, err)
		}
	}

	result := s.db.Where("batch_type != ? AND created_at < ?", "display", cutoff).
		Delete(&models.InstrumentMedia{})
	if result.Error != nil {
		return fmt.Errorf("failed to delete expired media: %w", result.Error)
	}

	log.Printf("[MediaCleanupService] Deleted %d records from DB and their physical files.", result.RowsAffected)

	return nil
}

// orphanGraceDays reads media_orphan_grace_days from system_settings (default 30).
func (s *MediaCleanupService) orphanGraceDays() int {
	grace := 30
	var setting models.SystemSetting
	if err := s.db.Where("setting_key = ?", "media_orphan_grace_days").First(&setting).Error; err == nil {
		if days, err := strconv.Atoi(setting.SettingValue); err == nil && days > 0 {
			grace = days
		}
	}
	if grace < 1 {
		grace = 30
	}
	return grace
}

// GCOrphans reconciles the media_assets registry against the uploads/media/
// directory and deletes unreferenced files after the grace period. When dryRun
// is true it only reports what would be deleted.
func (s *MediaCleanupService) GCOrphans(dryRun bool) (int, error) {
	grace := s.orphanGraceDays()
	cutoff := time.Now().AddDate(0, 0, -grace)
	storage := NewMediaStorage()
	ctx := context.Background()
	deleted := 0

	// 1. Registry-driven: unreferenced assets past the grace period.
	// #1790 T2 R2 H3: face_capture 素材（生物特征合规数据）豁免孤儿回收。
	// #3428: 担保协议材料（签署件/模板/实例）属合规留存，同样豁免。
	// #3827 (2027-01-03): archived id_photo (3-year retention) and current
	// users.id_photo_* columns are GC-protected.
	protectedKeys, err := s.identityProtectedKeySet()
	if err != nil {
		return deleted, err
	}
	exemptSources := append([]string{SourceTypeFaceCapture}, AgreementMediaSourceTypes...)
	var orphans []models.MediaAsset
	if err := s.db.Where("is_referenced = ? AND last_referenced_at < ? AND source_type NOT IN ?",
		false, cutoff, exemptSources).
		Find(&orphans).Error; err != nil {
		return deleted, fmt.Errorf("failed to query orphan assets: %w", err)
	}
	for _, o := range orphans {
		if protectedKeys[o.StorageKey] || protectedKeys[NormalizeIdentityMediaKey(o.StorageKey)] {
			continue
		}
		if dryRun {
			log.Printf("[MediaCleanupService] DRY RUN would delete orphan asset %s (source_type=%s source_id=%s)", o.StorageKey, o.SourceType, o.SourceID)
			deleted++
			continue
		}
		if err := storage.Delete(ctx, o.StorageKey); err != nil {
			log.Printf("[MediaCleanupService] delete orphan %s failed: %v", o.StorageKey, err)
			continue
		}
		if err := s.db.Delete(&o).Error; err != nil {
			log.Printf("[MediaCleanupService] delete orphan record %s failed: %v", o.StorageKey, err)
			continue
		}
		deleted++
	}

	// 2. Directory sweep: files on disk absent from media_assets (and not the
	// derived _display.webp / _thumb.jpg variants of a registered key).
	registered, err := s.registeredKeySet()
	if err != nil {
		return deleted, err
	}
	for k := range protectedKeys {
		registered[k] = true
	}
	for k := range registered {
		norm := NormalizeIdentityMediaKey(k)
		if protectedKeys[norm] || protectedKeys[k] {
			registered[norm] = true
		}
	}
	objs, err := storage.List(ctx, "")
	if err != nil {
		return deleted, err
	}
	for _, obj := range objs {
		f := obj.Key
		// #1790 T2 R2 H3: face_captures/ 目录（生物特征合规数据）即使注册
		// 异常也保留——跳过目录扫描，防止物理删除。
		if strings.HasPrefix(f, "face_captures/") {
			continue
		}
		// #3428: 担保协议签署件（私有前缀）同样豁免目录扫描。
		// #3427: 模板原件 / 订单实例 PDF 同样豁免。
		if strings.HasPrefix(f, AgreementSignedKeyPrefix) ||
			strings.HasPrefix(f, AgreementTemplateKeyPrefix) ||
			strings.HasPrefix(f, AgreementInstanceKeyPrefix) {
			continue
		}
		if registered[f] {
			continue
		}
		// Derived variants are cleaned up alongside their base key, not here.
		if s.isDerivedVariant(f, registered) {
			continue
		}
		if dryRun {
			log.Printf("[MediaCleanupService] DRY RUN would delete unregistered file %s", f)
			deleted++
			continue
		}
		if err := storage.Delete(ctx, f); err != nil {
			log.Printf("[MediaCleanupService] delete unregistered %s failed: %v", f, err)
			continue
		}
		deleted++
	}

	// 3. Batch-import session directories older than the grace period.
	if err := s.gcBatchPrefixes(storage, ctx, grace, dryRun); err != nil {
		return deleted, err
	}

	return deleted, nil
}

// identityProtectedKeySet returns normalized storage keys (plus variants) that
// must survive orphan GC: archived/failed id_photo archives and current
// users.id_photo_front/back/other references.
func (s *MediaCleanupService) identityProtectedKeySet() (map[string]bool, error) {
	out := map[string]bool{}
	if s.db.Migrator().HasTable(&models.IdentityMediaArchive{}) {
		archived, err := ListArchivedIdentityKeys(s.db)
		if err != nil {
			return nil, err
		}
		for k := range archived {
			out[k] = true
		}
	}
	if !s.db.Migrator().HasTable(&models.User{}) {
		return out, nil
	}
	var users []struct {
		IdPhotoFront *string
		IdPhotoBack  *string
		IdPhotoOther *string
	}
	if err := s.db.Model(&models.User{}).
		Select("id_photo_front, id_photo_back, id_photo_other").
		Where("id_photo_front IS NOT NULL OR id_photo_back IS NOT NULL OR id_photo_other IS NOT NULL").
		Find(&users).Error; err != nil {
		return nil, fmt.Errorf("failed to load current id_photo keys: %w", err)
	}
	for _, u := range users {
		for _, p := range []*string{u.IdPhotoFront, u.IdPhotoBack, u.IdPhotoOther} {
			if p == nil || strings.TrimSpace(*p) == "" {
				continue
			}
			for _, v := range IdentityMediaKeyVariants(*p) {
				out[v] = true
			}
		}
	}
	return out, nil
}

func (s *MediaCleanupService) registeredKeySet() (map[string]bool, error) {
	m := make(map[string]bool)

	// media_assets registry keys.
	var keys []string
	if err := s.db.Model(&models.MediaAsset{}).Pluck("storage_key", &keys).Error; err != nil {
		return nil, fmt.Errorf("failed to load registered keys: %w", err)
	}
	for _, k := range keys {
		m[k] = true
	}

	// instrument_media is the authoritative source for business media — its
	// storage keys must be protected from the directory sweep even when the
	// asset has not (yet) been mirrored into media_assets (e.g. files uploaded
	// before the registry existed).
	var mediaKeys []string
	if err := s.db.Model(&models.InstrumentMedia{}).Pluck("storage_key", &mediaKeys).Error; err != nil {
		return nil, fmt.Errorf("failed to load instrument_media keys: %w", err)
	}
	for _, k := range mediaKeys {
		m[k] = true
	}

	return m, nil
}

// isDerivedVariant reports whether key is "{base}_display.webp" or
// "{base}_thumb.jpg" of a registered base key (e.g. registered "a/b.webp"
// derives "a/b_display.webp" and "a/b_thumb.jpg").
func (s *MediaCleanupService) isDerivedVariant(key string, registered map[string]bool) bool {
	for regKey := range registered {
		base := strings.TrimSuffix(regKey, filepath.Ext(regKey))
		if key == base+"_display.webp" || key == base+"_thumb.jpg" {
			return true
		}
	}
	return false
}

// gcBatchPrefixes removes batch-import staging batch/{sessionID}/ whose newest
// object is older than grace days (backend-agnostic via List/DeletePrefix).
func (s *MediaCleanupService) gcBatchPrefixes(storage MediaStorage, ctx context.Context, grace int, dryRun bool) error {
	objs, err := storage.List(ctx, "batch/")
	if err != nil {
		return err
	}
	cutoff := time.Now().AddDate(0, 0, -grace)
	newest := map[string]time.Time{}
	for _, o := range objs {
		rest := strings.TrimPrefix(o.Key, "batch/")
		sid := rest
		if i := strings.Index(rest, "/"); i >= 0 {
			sid = rest[:i]
		}
		if sid == "" {
			continue
		}
		if t, ok := newest[sid]; !ok || o.LastModified.After(t) {
			newest[sid] = o.LastModified
		}
	}
	for sid, t := range newest {
		if t.After(cutoff) {
			continue
		}
		if dryRun {
			log.Printf("[MediaCleanupService] DRY RUN would delete batch staging batch/%s/", sid)
			continue
		}
		if err := storage.DeletePrefix(ctx, "batch/"+sid+"/"); err != nil {
			log.Printf("[MediaCleanupService] delete batch staging %s failed: %v", sid, err)
		}
	}
	return nil
}
