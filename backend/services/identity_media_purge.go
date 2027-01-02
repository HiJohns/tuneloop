package services

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

const (
	IdentityMediaPurgeStatusPending = "pending"
	IdentityMediaPurgeStatusDone    = "done"
	IdentityMediaPurgeStatusFailed  = "failed"
	IdentityMediaPurgeMaxAttempts   = 10

	AuditActionIdentityMediaPurgeFailed = "identity_media_purge_failed"
)

// IdentityMediaPurgeItem is one stored media entry scheduled for deletion.
// Raw Key/SourceID are retained only while the task is pending; on success the
// payload is rewritten with the summary fields only.
type IdentityMediaPurgeItem struct {
	Key        string `json:"key,omitempty"`
	SourceType string `json:"source_type"`
	SourceID   string `json:"source_id,omitempty"`
	FileType   string `json:"file_type"`
	SizeBytes  int64  `json:"size_bytes"`
	SHA256     string `json:"sha256"`
	KeyRef     string `json:"key_ref"`
}

// IdentityMediaPurgeSummary is the audit-safe media summary (no raw key/URL).
type IdentityMediaPurgeSummary struct {
	SourceType string `json:"source_type"`
	FileType   string `json:"file_type"`
	SizeBytes  int64  `json:"size_bytes"`
	SHA256     string `json:"sha256"`
	KeyRef     string `json:"key_ref"`
}

// NormalizeIdentityMediaKey strips legacy /uploads/media/ prefixes so deletion
// and key_ref hashing use one canonical form.
func NormalizeIdentityMediaKey(storageKey string) string {
	key := strings.TrimSpace(storageKey)
	for strings.HasPrefix(key, "/uploads/media/") {
		key = strings.TrimPrefix(key, "/uploads/media/")
	}
	for strings.HasPrefix(key, "uploads/media/") {
		key = strings.TrimPrefix(key, "uploads/media/")
	}
	return key
}

// IdentityMediaPurgeKeyRef returns sha256(normalized storage key) first 16 hex.
func IdentityMediaPurgeKeyRef(storageKey string) string {
	normalized := NormalizeIdentityMediaKey(storageKey)
	sum := sha256.Sum256([]byte(normalized))
	return hex.EncodeToString(sum[:])[:16]
}

// PurgeSummary builds the audit-safe summary for one purge item.
func (i IdentityMediaPurgeItem) PurgeSummary() IdentityMediaPurgeSummary {
	sha := strings.TrimSpace(i.SHA256)
	if sha == "" {
		sha = "unavailable"
	}
	ref := i.KeyRef
	if ref == "" {
		ref = IdentityMediaPurgeKeyRef(i.Key)
	}
	return IdentityMediaPurgeSummary{
		SourceType: i.SourceType,
		FileType:   i.FileType,
		SizeBytes:  i.SizeBytes,
		SHA256:     sha,
		KeyRef:     ref,
	}
}

func normalizePurgeItems(items []IdentityMediaPurgeItem) []IdentityMediaPurgeItem {
	out := make([]IdentityMediaPurgeItem, 0, len(items))
	for _, item := range items {
		key := NormalizeIdentityMediaKey(item.Key)
		if key == "" {
			continue
		}
		item.Key = key
		if item.KeyRef == "" {
			item.KeyRef = IdentityMediaPurgeKeyRef(key)
		}
		if strings.TrimSpace(item.SHA256) == "" {
			item.SHA256 = "unavailable"
		}
		if item.SourceType == "" {
			item.SourceType = SourceTypeIDPhoto
		}
		if item.FileType == "" {
			item.FileType = "image"
		}
		out = append(out, item)
	}
	return out
}

func sanitizePurgeError(err error, items []IdentityMediaPurgeItem, prefix string) string {
	if err == nil {
		return ""
	}
	msg := err.Error()
	for _, item := range items {
		key := NormalizeIdentityMediaKey(item.Key)
		if key == "" {
			continue
		}
		ref := item.KeyRef
		if ref == "" {
			ref = IdentityMediaPurgeKeyRef(key)
		}
		for _, variant := range []string{key, "/uploads/media/" + key, "uploads/media/" + key} {
			msg = strings.ReplaceAll(msg, variant, "key_ref:"+ref)
		}
	}
	if prefix != "" {
		msg = strings.ReplaceAll(msg, prefix, "face_captures/<user>/")
	}
	return msg
}

func deleteIdentityMediaKey(ctx context.Context, storage MediaStorage, key string) error {
	// #3827: Delete unconditionally — Stat only inspects the DualStorage primary
	// (OSS) and would skip the local cold backup when the primary object is
	// missing (e.g. OSS write fallback or historical gap). Local/OSS Delete are
	// idempotent for absent keys; DualStorage.Delete removes both backends.
	return storage.Delete(ctx, key)
}

// PurgeIdentityMediaByTask physically deletes the media referenced by a
// durable purge task. Failures are persisted (attempts/last_error) and logged;
// after MaxAttempts the task becomes failed and an audit record is written.
func PurgeIdentityMediaByTask(taskID string) error {
	return purgeIdentityMediaByTask(database.GetDB(), NewMediaStorage(), taskID)
}

func purgeIdentityMediaByTask(db *gorm.DB, storage MediaStorage, taskID string) error {
	var task models.IdentityMediaPurgeTask
	if err := db.Where("id = ?", taskID).First(&task).Error; err != nil {
		return fmt.Errorf("load identity media purge task %s: %w", taskID, err)
	}
	if task.Status == IdentityMediaPurgeStatusDone {
		return nil
	}
	if task.Status == IdentityMediaPurgeStatusFailed {
		return fmt.Errorf("identity media purge task %s already exhausted", taskID)
	}

	var items []IdentityMediaPurgeItem
	if strings.TrimSpace(task.Payload) != "" {
		if err := json.Unmarshal([]byte(task.Payload), &items); err != nil {
			return fmt.Errorf("parse identity media purge payload %s: %w", taskID, err)
		}
	}
	items = normalizePurgeItems(items)
	for _, item := range items {
		if item.SourceType != SourceTypeFaceCapture || !strings.HasPrefix(item.Key, "face_captures/") {
			log.Printf("ERROR:IDENTITY_MEDIA_PURGE_UNEXPECTED_SOURCE task=%s user=%s source_type=%s key_ref=%s",
				task.ID, task.UserID, item.SourceType, item.KeyRef)
			return fmt.Errorf("identity media purge task %s contains unexpected source (only face_capture keys under face_captures/ are allowed)", task.ID)
		}
	}

	ctx := context.Background()
	prefix := strings.TrimSpace(task.PurgePrefix)
	if prefix == "" && task.Kind != "second_doc" {
		prefix = "face_captures/" + task.UserID + "/"
	}
	if prefix != "" && !strings.HasPrefix(prefix, "face_captures/") {
		log.Printf("ERROR:IDENTITY_MEDIA_PURGE_UNEXPECTED_SOURCE task=%s user=%s prefix_ref=%s",
			task.ID, task.UserID, IdentityMediaPurgeKeyRef(prefix))
		return fmt.Errorf("identity media purge task %s has unexpected purge prefix", task.ID)
	}

	var firstErr error
	for _, item := range items {
		if err := deleteIdentityMediaKey(ctx, storage, item.Key); err != nil {
			if firstErr == nil {
				firstErr = err
			}
			log.Printf("ERROR:IDENTITY_MEDIA_PURGE_FAILED task=%s user=%s key_ref=%s error=%s",
				task.ID, task.UserID, item.KeyRef, sanitizePurgeError(err, items, prefix))
		}
	}
	if prefix != "" {
		if err := storage.DeletePrefix(ctx, prefix); err != nil {
			if firstErr == nil {
				firstErr = fmt.Errorf("delete prefix %s: %w", prefix, err)
			}
			log.Printf("ERROR:IDENTITY_MEDIA_PURGE_FAILED task=%s user=%s key_ref=%s error=%s",
				task.ID, task.UserID, IdentityMediaPurgeKeyRef(prefix), sanitizePurgeError(err, items, prefix))
		}
	}

	now := time.Now()
	if firstErr != nil {
		attempts := task.Attempts + 1
		lastErr := sanitizePurgeError(firstErr, items, prefix)
		updates := map[string]interface{}{
			"attempts":   attempts,
			"last_error": lastErr,
			"updated_at": now,
		}
		if attempts >= IdentityMediaPurgeMaxAttempts {
			updates["status"] = IdentityMediaPurgeStatusFailed
		} else {
			updates["status"] = IdentityMediaPurgeStatusPending
		}
		if err := db.Model(&models.IdentityMediaPurgeTask{}).Where("id = ?", task.ID).Updates(updates).Error; err != nil {
			return fmt.Errorf("update identity media purge task %s failure state: %w", task.ID, err)
		}
		if attempts >= IdentityMediaPurgeMaxAttempts {
			keyRefs := make([]string, 0, len(items))
			for _, item := range items {
				keyRefs = append(keyRefs, item.KeyRef)
			}
			details, _ := json.Marshal(map[string]interface{}{
				"task_id":    task.ID,
				"attempts":   attempts,
				"key_refs":   keyRefs,
				"last_error": lastErr,
			})
			detailsStr := string(details)
			if err := db.Create(&models.AuditLog{
				ID:           uuid.New().String(),
				TenantID:     uuid.Nil.String(),
				UserID:       task.UserID,
				Action:       AuditActionIdentityMediaPurgeFailed,
				ResourceType: "user",
				ResourceID:   task.UserID,
				Details:      &detailsStr,
				CreatedAt:    now,
			}).Error; err != nil {
				log.Printf("ERROR:IDENTITY_MEDIA_PURGE_AUDIT_FAILED task=%s error=%v", task.ID, err)
			}
			log.Printf("ERROR:IDENTITY_MEDIA_PURGE_EXHAUSTED task=%s", task.ID)
		}
		return fmt.Errorf("identity media purge task %s failed: %s", task.ID, lastErr)
	}

	// Remove any residual media_assets rows by exact key + source_type
	// (face_capture only; id_photo is archived, never purged here).
	for _, item := range items {
		if item.Key == "" || item.SourceType != SourceTypeFaceCapture {
			continue
		}
		variants := []string{item.Key, "/uploads/media/" + item.Key, "uploads/media/" + item.Key}
		if err := db.Where("source_type = ? AND storage_key IN ?", item.SourceType, variants).
			Delete(&models.MediaAsset{}).Error; err != nil {
			return fmt.Errorf("delete residual media asset %s: %w", item.KeyRef, err)
		}
	}

	sanitized := make([]IdentityMediaPurgeItem, 0, len(items))
	for _, item := range items {
		sanitized = append(sanitized, IdentityMediaPurgeItem{
			SourceType: item.SourceType,
			FileType:   item.FileType,
			SizeBytes:  item.SizeBytes,
			SHA256:     item.SHA256,
			KeyRef:     item.KeyRef,
		})
	}
	payload, err := json.Marshal(sanitized)
	if err != nil {
		return fmt.Errorf("marshal sanitized purge payload %s: %w", task.ID, err)
	}
	if err := db.Model(&models.IdentityMediaPurgeTask{}).Where("id = ?", task.ID).Updates(map[string]interface{}{
		"status":       IdentityMediaPurgeStatusDone,
		"completed_at": now,
		"updated_at":   now,
		"last_error":   "",
		"payload":      string(payload),
	}).Error; err != nil {
		return fmt.Errorf("complete identity media purge task %s: %w", task.ID, err)
	}
	return nil
}

// IdentityMediaPurgeScheduler retries pending purge tasks every 5 minutes.
type IdentityMediaPurgeScheduler struct {
	db       *gorm.DB
	ticker   *time.Ticker
	done     chan bool
	interval time.Duration
}

func NewIdentityMediaPurgeScheduler() *IdentityMediaPurgeScheduler {
	return &IdentityMediaPurgeScheduler{
		db:       database.GetDB(),
		done:     make(chan bool),
		interval: 5 * time.Minute,
	}
}

func (s *IdentityMediaPurgeScheduler) Start() {
	if s.interval <= 0 {
		s.interval = 5 * time.Minute
	}
	s.ticker = time.NewTicker(s.interval)
	go func() {
		if err := s.ScanOnce(); err != nil {
			log.Printf("[IdentityMediaPurgeScheduler] initial scan error: %v", err)
		}
		for {
			select {
			case <-s.ticker.C:
				if err := s.ScanOnce(); err != nil {
					log.Printf("[IdentityMediaPurgeScheduler] scan error: %v", err)
				}
			case <-s.done:
				s.ticker.Stop()
				return
			}
		}
	}()
	log.Println("[IdentityMediaPurgeScheduler] started - retries pending identity media purges every 5 minutes")
}

func (s *IdentityMediaPurgeScheduler) Stop() {
	s.done <- true
}

// ScanOnce processes all pending identity media purge tasks.
func (s *IdentityMediaPurgeScheduler) ScanOnce() error {
	db := s.db
	if db == nil {
		db = database.GetDB()
	}
	var ids []string
	if err := db.Model(&models.IdentityMediaPurgeTask{}).
		Where("status = ?", IdentityMediaPurgeStatusPending).
		Order("created_at ASC").Pluck("id", &ids).Error; err != nil {
		return fmt.Errorf("scan pending identity media purge tasks: %w", err)
	}
	var firstErr error
	for _, id := range ids {
		if err := PurgeIdentityMediaByTask(id); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	if err := PurgeExpiredIdentityMediaArchives(time.Now()); err != nil && firstErr == nil {
		firstErr = err
	}
	return firstErr
}
