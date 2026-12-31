package models

import "time"

// SettlementReceiverAuth stores a one-time QR-code authorization session used
// to bind a personal WeChat openid as a merchant settlement receiver (#3817).
// The raw openid is never exposed by API responses.
type SettlementReceiverAuth struct {
	ID                    string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID              string     `gorm:"type:uuid;not null;index" json:"tenant_id"`
	MerchantID            string     `gorm:"type:uuid;not null;index" json:"merchant_id"`
	Token                 string     `gorm:"type:varchar(64);not null;uniqueIndex" json:"-"`
	Status                string     `gorm:"type:varchar(20);not null;default:'pending'" json:"status"`
	ReceiverName          string     `gorm:"type:varchar(64);not null;default:''" json:"receiver_name"`
	ReceiverOpenID        string     `gorm:"column:receiver_openid;type:varchar(128);not null;default:''" json:"-"`
	ReceiverAccountMasked string     `gorm:"type:varchar(64);not null;default:''" json:"receiver_account_masked"`
	ExpiresAt             time.Time  `gorm:"type:timestamptz;not null" json:"expires_at"`
	AuthorizedAt          *time.Time `gorm:"type:timestamptz" json:"authorized_at,omitempty"`
	CancelledAt           *time.Time `gorm:"type:timestamptz" json:"cancelled_at,omitempty"`
	CreatedBy             string     `gorm:"type:varchar(128);not null;default:''" json:"created_by"`
	CreatedAt             time.Time  `json:"created_at"`
	UpdatedAt             time.Time  `json:"updated_at"`
}

// TableName pins the physical table name.
func (SettlementReceiverAuth) TableName() string {
	return "settlement_receiver_auths"
}
