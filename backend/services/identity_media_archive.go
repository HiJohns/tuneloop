package services

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

const (
	IdentityMediaArchiveStatusArchived = "archived"
	IdentityMediaArchiveStatusPurged   = "purged"
	IdentityMediaArchiveStatusFailed   = "failed"
	IdentityMediaArchiveMaxAttempts    = 10
	IdentityMediaArchiveRetentionYears = 3

	AuditActionIdentityMediaArchivePurged = "identity_media_archive_purged"
	AuditActionIdentityMediaArchiveFailed = "identity_media_archive_purge_failed"
)

// IdentityMediaKeyVariants returns all accepted raw variants of a storage key
// (trimmed value, normalized key, and /uploads/media/ prefixed forms).
func IdentityMediaKeyVariants(raw string) []string {
	trimmed := strings.TrimSpace(raw)
	normalized := NormalizeIdentityMediaKey(trimmed)
	seen := map[string]bool{}
	var out []string
	for _, v := range []string{trimmed, normalized, "/uploads/media/" + normalized, "uploads/media/" + normalized} {
		if v == "" || seen[v] {
			continue
		}
		seen[v] = true
		out = append(out, v)
	}
	return out
}

// IdentityMediaArchiveSummary is the audit-safe archive summary (no raw key).
type IdentityMediaArchiveSummary struct {
	Side       string `json:"side"`
	SourceType string `json:"source_type"`
	FileType   string `json:"file_type"`
	SizeBytes  int64  `json:"size_bytes"`
	SHA256     string `json:"sha256"`
	KeyRef     string `json:"key_ref"`
	ExpiresAt  string `json:"expires_at"`
}

func IdentityMediaArchiveSummaryOf(a models.IdentityMediaArchive) IdentityMediaArchiveSummary {
	sha := strings.TrimSpace(a.SHA256)
	if sha == "" {
		sha = "unavailable"
	}
	return IdentityMediaArchiveSummary{
		Side:       a.Side,
		SourceType: a.SourceType,
		FileType:   a.FileType,
		SizeBytes:  a.SizeBytes,
		SHA256:     sha,
		KeyRef:     a.KeyRef,
		ExpiresAt:  a.ExpiresAt.UTC().Format(time.RFC3339),
	}
}

// ArchiveIdentityPhotoTx archives one current ID photo key into the restricted
// 3-year ledger inside the caller's transaction. It is idempotent per
// (user, key_ref, reason); an existing record is returned without changing
// archived_at/expires_at. Empty keys are a no-op. Storage objects and
// media_assets rows are retained (marked unreferenced + protected from GC).
func ArchiveIdentityPhotoTx(tx *gorm.DB, userID, side, storageKey, reason string, now time.Time) (*models.IdentityMediaArchive, error) {
	key := NormalizeIdentityMediaKey(storageKey)
	if strings.TrimSpace(userID) == "" || key == "" {
		return nil, nil
	}
	if now.IsZero() {
		now = time.Now()
	}
	fileType := "image"
	sizeBytes := int64(0)
	sha := "unavailable"
	sourceID := userID

	variants := IdentityMediaKeyVariants(storageKey)
	var asset models.MediaAsset
	if err := tx.Where("source_type = ? AND storage_key IN ?", SourceTypeIDPhoto, variants).
		Order("created_at ASC").First(&asset).Error; err == nil {
		if strings.TrimSpace(asset.FileType) != "" {
			fileType = strings.TrimSpace(asset.FileType)
		}
		if asset.FileSize > 0 {
			sizeBytes = asset.FileSize
		}
		if asset.ContentSHA256 != nil && strings.TrimSpace(*asset.ContentSHA256) != "" {
			sha = strings.TrimSpace(*asset.ContentSHA256)
		}
		if strings.TrimSpace(asset.SourceID) != "" {
			sourceID = strings.TrimSpace(asset.SourceID)
		}
	} else if err != gorm.ErrRecordNotFound {
		return nil, fmt.Errorf("load id_photo media asset metadata: %w", err)
	}

	keyRef := IdentityMediaPurgeKeyRef(key)
	idem := fmt.Sprintf("archive:%s:%s:%s", userID, keyRef, reason)
	if len(idem) > 160 {
		idem = idem[:160]
	}
	rec := models.IdentityMediaArchive{
		ID:             uuid.New().String(),
		UserID:         userID,
		StorageKey:     key,
		SourceType:     SourceTypeIDPhoto,
		Side:           side,
		SourceID:       sourceID,
		FileType:       fileType,
		SizeBytes:      sizeBytes,
		SHA256:         sha,
		KeyRef:         keyRef,
		Reason:         reason,
		IdempotencyKey: idem,
		ArchivedAt:     now,
		ExpiresAt:      now.AddDate(IdentityMediaArchiveRetentionYears, 0, 0),
		Status:         IdentityMediaArchiveStatusArchived,
		CreatedAt:      now,
		UpdatedAt:      now,
	}
	if err := tx.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "idempotency_key"}},
		DoNothing: true,
	}).Create(&rec).Error; err != nil {
		return nil, fmt.Errorf("create identity media archive: %w", err)
	}
	var stored models.IdentityMediaArchive
	if err := tx.Where("idempotency_key = ?", idem).First(&stored).Error; err != nil {
		return nil, fmt.Errorf("load identity media archive: %w", err)
	}
	// Keep the physical object and registry row, marked unreferenced + GC protected.
	if err := tx.Model(&models.MediaAsset{}).
		Where("source_type = ? AND storage_key IN ?", SourceTypeIDPhoto, variants).
		Updates(map[string]interface{}{
			"is_referenced":      false,
			"last_referenced_at": now,
		}).Error; err != nil {
		return nil, fmt.Errorf("mark archived id_photo unreferenced: %w", err)
	}
	return &stored, nil
}

// ArchiveUserIdentityPhotosTx archives the given sides of the user's current ID
// photos. Empty columns are skipped without error.
func ArchiveUserIdentityPhotosTx(tx *gorm.DB, userID string, sides []string, reason string, now time.Time) ([]*models.IdentityMediaArchive, error) {
	var u models.User
	if err := tx.Select("id_photo_front, id_photo_back, id_photo_other").
		Where("id = ?", userID).First(&u).Error; err != nil {
		return nil, fmt.Errorf("load user id photos for archive: %w", err)
	}
	keyFor := func(side string) string {
		var p *string
		switch side {
		case "front":
			p = u.IdPhotoFront
		case "back":
			p = u.IdPhotoBack
		case "other":
			p = u.IdPhotoOther
		}
		if p == nil {
			return ""
		}
		return strings.TrimSpace(*p)
	}
	var out []*models.IdentityMediaArchive
	for _, side := range sides {
		key := keyFor(side)
		if key == "" {
			continue
		}
		rec, err := ArchiveIdentityPhotoTx(tx, userID, side, key, reason, now)
		if err != nil {
			return nil, err
		}
		if rec != nil {
			out = append(out, rec)
		}
	}
	return out, nil
}

// ListArchivedIdentityKeys returns the protected storage key set for GC
// (both archived and failed-archive rows). Keys are normalized plus variants.
func ListArchivedIdentityKeys(db *gorm.DB) (map[string]bool, error) {
	out := map[string]bool{}
	if db == nil {
		db = database.GetDB()
	}
	var keys []string
	if err := db.Model(&models.IdentityMediaArchive{}).
		Where("status IN ? AND storage_key <> ''", []string{IdentityMediaArchiveStatusArchived, IdentityMediaArchiveStatusFailed}).
		Pluck("storage_key", &keys).Error; err != nil {
		return nil, fmt.Errorf("list archived identity keys: %w", err)
	}
	for _, k := range keys {
		for _, v := range IdentityMediaKeyVariants(k) {
			out[v] = true
		}
	}
	return out, nil
}

// PurgeExpiredIdentityMediaArchives deletes storage objects and registry rows
// for archive entries whose expires_at <= now, anonymises storage_key, and
// writes an audit record. Failures increment attempts and are logged; after
// MaxAttempts the record becomes failed with an audit + ERROR log.
func PurgeExpiredIdentityMediaArchives(now time.Time) error {
	return purgeExpiredIdentityMediaArchives(database.GetDB(), NewMediaStorage(), now)
}

func purgeExpiredIdentityMediaArchives(db *gorm.DB, storage MediaStorage, now time.Time) error {
	if db == nil {
		db = database.GetDB()
	}
	if now.IsZero() {
		now = time.Now()
	}
	var records []models.IdentityMediaArchive
	if err := db.Where("status IN ? AND expires_at <= ?",
		[]string{IdentityMediaArchiveStatusArchived, IdentityMediaArchiveStatusFailed}, now).
		Order("expires_at ASC").Find(&records).Error; err != nil {
		return fmt.Errorf("query expired identity media archives: %w", err)
	}
	ctx := context.Background()
	var firstErr error
	for _, rec := range records {
		key := NormalizeIdentityMediaKey(rec.StorageKey)
		var delErr error
		if key == "" {
			delErr = nil
		} else {
			delErr = storage.Delete(ctx, key)
		}
		if delErr != nil {
			attempts := rec.Attempts + 1
			lastErr := sanitizePurgeError(delErr, []IdentityMediaPurgeItem{{Key: rec.StorageKey, KeyRef: rec.KeyRef}}, "")
			updates := map[string]interface{}{
				"attempts":   attempts,
				"last_error": lastErr,
				"status":     IdentityMediaArchiveStatusArchived,
				"updated_at": now,
			}
			if attempts >= IdentityMediaArchiveMaxAttempts {
				updates["status"] = IdentityMediaArchiveStatusFailed
			}
			if err := db.Model(&models.IdentityMediaArchive{}).Where("id = ?", rec.ID).Updates(updates).Error; err != nil {
				log.Printf("ERROR:IDENTITY_ARCHIVE_PURGE_UPDATE_FAILED archive=%s error=%v", rec.ID, err)
				if firstErr == nil {
					firstErr = err
				}
				continue
			}
			log.Printf("ERROR:IDENTITY_ARCHIVE_PURGE_FAILED archive=%s user=%s key_ref=%s error=%s",
				rec.ID, rec.UserID, rec.KeyRef, lastErr)
			if firstErr == nil {
				firstErr = fmt.Errorf("archive %s purge failed: %s", rec.ID, lastErr)
			}
			if attempts >= IdentityMediaArchiveMaxAttempts {
				details, _ := json.Marshal(map[string]interface{}{
					"archive_id": rec.ID,
					"key_ref":    rec.KeyRef,
					"side":       rec.Side,
					"reason":     rec.Reason,
					"attempts":   attempts,
					"last_error": lastErr,
				})
				detailStr := string(details)
				if err := db.Create(&models.AuditLog{
					ID:           uuid.New().String(),
					TenantID:     uuid.Nil.String(),
					UserID:       rec.UserID,
					Action:       AuditActionIdentityMediaArchiveFailed,
					ResourceType: "user",
					ResourceID:   rec.UserID,
					Details:      &detailStr,
					CreatedAt:    now,
				}).Error; err != nil {
					log.Printf("ERROR:IDENTITY_ARCHIVE_PURGE_AUDIT_FAILED archive=%s error=%v", rec.ID, err)
					if firstErr == nil {
						firstErr = err
					}
				}
				log.Printf("ERROR:IDENTITY_ARCHIVE_PURGE_EXHAUSTED archive=%s user=%s key_ref=%s", rec.ID, rec.UserID, rec.KeyRef)
			}
			continue
		}

		if key != "" {
			variants := IdentityMediaKeyVariants(rec.StorageKey)
			if err := db.Where("source_type = ? AND storage_key IN ?", SourceTypeIDPhoto, variants).
				Delete(&models.MediaAsset{}).Error; err != nil {
				log.Printf("ERROR:IDENTITY_ARCHIVE_PURGE_ASSET_CLEANUP_FAILED archive=%s error=%v", rec.ID, err)
				if firstErr == nil {
					firstErr = err
				}
			}
		}
		if err := db.Model(&models.IdentityMediaArchive{}).Where("id = ?", rec.ID).Updates(map[string]interface{}{
			"storage_key": "",
			"status":      IdentityMediaArchiveStatusPurged,
			"purged_at":   now,
			"last_error":  "",
			"updated_at":  now,
		}).Error; err != nil {
			log.Printf("ERROR:IDENTITY_ARCHIVE_PURGE_UPDATE_FAILED archive=%s error=%v", rec.ID, err)
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		details, _ := json.Marshal(map[string]interface{}{
			"archive_id": rec.ID,
			"key_ref":    rec.KeyRef,
			"side":       rec.Side,
			"reason":     rec.Reason,
			"expires_at": rec.ExpiresAt.UTC().Format(time.RFC3339),
		})
		detailStr := string(details)
		if err := db.Create(&models.AuditLog{
			ID:           uuid.New().String(),
			TenantID:     uuid.Nil.String(),
			UserID:       rec.UserID,
			Action:       AuditActionIdentityMediaArchivePurged,
			ResourceType: "user",
			ResourceID:   rec.UserID,
			Details:      &detailStr,
			CreatedAt:    now,
		}).Error; err != nil {
			log.Printf("ERROR:IDENTITY_ARCHIVE_PURGE_AUDIT_FAILED archive=%s error=%v", rec.ID, err)
			if firstErr == nil {
				firstErr = err
			}
		}
	}
	return firstErr
}
