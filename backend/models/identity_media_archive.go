package models

import "time"

// IdentityMediaArchive (#3827, 2027-01-03 retention policy): restricted
// archive ledger for identity photographs (id card front/back and second
// document) after invalidation/account cancellation. Retained for 3 years,
// then physically deleted/anonymised by the scheduled cleanup task.
type IdentityMediaArchive struct {
	ID             string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID         string     `gorm:"type:uuid;not null;index:idx_identity_media_archive_user" json:"user_id"`
	StorageKey     string     `gorm:"type:varchar(500);not null;index:idx_identity_media_archive_storage_key" json:"storage_key"`
	SourceType     string     `gorm:"type:varchar(30);not null;default:'id_photo'" json:"source_type"`
	Side           string     `gorm:"type:varchar(10)" json:"side"`
	SourceID       string     `gorm:"type:varchar(100)" json:"source_id"`
	FileType       string     `gorm:"type:varchar(10)" json:"file_type"`
	SizeBytes      int64      `gorm:"type:bigint" json:"size_bytes"`
	SHA256         string     `gorm:"type:varchar(64)" json:"sha256"`
	KeyRef         string     `gorm:"type:varchar(32);not null" json:"key_ref"`
	Reason         string     `gorm:"type:varchar(64);not null" json:"reason"`
	IdempotencyKey string     `gorm:"type:varchar(160);not null;uniqueIndex:uq_identity_media_archive_idem" json:"idempotency_key"`
	ArchivedAt     time.Time  `json:"archived_at"`
	ExpiresAt      time.Time  `gorm:"index:idx_identity_media_archive_expiry" json:"expires_at"`
	Status         string     `gorm:"type:varchar(20);not null;default:'archived'" json:"status"`
	Attempts       int        `gorm:"not null;default:0" json:"attempts"`
	LastError      string     `gorm:"type:text" json:"last_error"`
	PurgedAt       *time.Time `json:"purged_at,omitempty"`
	CreatedAt      time.Time  `json:"created_at"`
	UpdatedAt      time.Time  `json:"updated_at"`
}
