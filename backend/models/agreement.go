package models

import "time"

// #3428：担保协议基座（模板 → 订单协议行 → 签署件 → 审核状态机）。
//
// 与 ElectronicContract（支付后生成的电子合同，contract_url/contract_number）
// **不是同一业务**：本组模型承载「模板版本 + 签署件 + 审核状态」，
// 迁移 20261213001_order_agreements 创建三张表。
//
// 新增模型必须同步登记：backend/database/db.go 的 modelsToValidate 与
// defaultMigrationArtifacts、backend/handlers/testfixtures/db.go 的 allTables，
// 否则预生产会因「版本已记录但工件缺失」FATAL（#1986 教训）。

// 协议状态机（唯一常量源；前后端与门禁共用同一语义）。
const (
	// AgreementStatusNotRequired 表示该订单没有适用的启用模板（派生值，不落库）。
	AgreementStatusNotRequired = "not_required"
	// AgreementStatusNotUploaded 表示需要协议但承租人尚未上传签署件。
	AgreementStatusNotUploaded = "not_uploaded"
	// AgreementStatusPendingReview 表示已上传签署件，等待员工审核。
	AgreementStatusPendingReview = "pending_review"
	// AgreementStatusApproved 表示审核通过（可支付 / 可发货）。
	AgreementStatusApproved = "approved"
	// AgreementStatusRejected 表示审核驳回（需按驳回原因重新上传）。
	AgreementStatusRejected = "rejected"
)

// 模板适用范围（scope_type 目前只有押金档位一种）。
const (
	AgreementScopeTypeDepositTier = "deposit_tier"
	// AgreementScopeValueAll 表示该模板适用于全部押金档位。
	AgreementScopeValueAll = "all"
)

// 审核动作（agreement_review_logs.action，append-only）。
const (
	AgreementActionUpload  = "upload"
	AgreementActionApprove = "approve"
	AgreementActionReject  = "reject"
)

// AgreementTemplate 协议模板：平台级（无 tenant 维度），同一适用范围
// (scope_type, scope_value) 同时只允许一个启用版本（DB 部分唯一索引兜底）。
type AgreementTemplate struct {
	ID         string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	ScopeType  string `gorm:"type:varchar(32);not null;default:'deposit_tier'" json:"scope_type"`
	ScopeValue string `gorm:"type:varchar(32);not null" json:"scope_value"` // full | reduced | zero | all
	Version    int    `gorm:"not null;default:1" json:"version"`
	Title      string `gorm:"type:varchar(200);not null;default:''" json:"title"`
	// 原模板文件（storage_key，模板管理属 #3427；本单只回元信息）
	StorageKey string `gorm:"type:varchar(500);not null" json:"storage_key"`
	FileName   string `gorm:"type:varchar(255);not null;default:''" json:"file_name"`
	FileSize   int64  `gorm:"type:bigint;not null;default:0" json:"file_size"`
	FileSHA256 string `gorm:"type:varchar(64);not null;default:''" json:"file_sha256"`
	// TokenSet 是上传时求得的占位符命中清单（jsonb 数组）。
	TokenSet   *string    `gorm:"type:jsonb" json:"token_set,omitempty"`
	IsEnabled  bool       `gorm:"not null;default:false" json:"is_enabled"`
	EnabledAt  *time.Time `gorm:"type:timestamptz" json:"enabled_at,omitempty"`
	DisabledAt *time.Time `gorm:"type:timestamptz" json:"disabled_at,omitempty"`
	CreatedBy  string     `gorm:"type:varchar(100);not null;default:''" json:"created_by"`
	CreatedAt  time.Time  `json:"created_at"`
	UpdatedAt  time.Time  `json:"updated_at"`
}

func (AgreementTemplate) TableName() string { return "agreement_templates" }

// OrderAgreement 每订单一行（order_id 唯一）：重复上传回到 pending_review，
// 不产生第二条待审记录（幂等底座）。
type OrderAgreement struct {
	ID              string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID         string `gorm:"type:uuid;not null;uniqueIndex:uq_order_agreements_order" json:"order_id"`
	TenantID        string `gorm:"type:uuid;index" json:"tenant_id"`
	TemplateID      string `gorm:"type:uuid;not null;index" json:"template_id"`
	TemplateVersion int    `gorm:"not null;default:1" json:"template_version"`
	// TemplateSnapshot 冻结模板快照（id/version/title/sha256，jsonb）。
	TemplateSnapshot *string `gorm:"type:jsonb" json:"template_snapshot,omitempty"`
	Status           string  `gorm:"type:varchar(24);not null;default:'not_uploaded'" json:"status"`

	InstanceStorageKey  string     `gorm:"type:varchar(500);not null;default:''" json:"instance_storage_key"`
	InstanceSHA256      string     `gorm:"type:varchar(64);not null;default:''" json:"instance_sha256"`
	InstanceGeneratedAt *time.Time `gorm:"type:timestamptz" json:"instance_generated_at,omitempty"`

	SignedStorageKey string     `gorm:"type:varchar(500);not null;default:''" json:"signed_storage_key"`
	SignedMIME       string     `gorm:"type:varchar(64);not null;default:''" json:"signed_mime"`
	SignedSize       int64      `gorm:"type:bigint;not null;default:0" json:"signed_size"`
	SignedSHA256     string     `gorm:"type:varchar(64);not null;default:''" json:"signed_sha256"`
	UploadedBy       string     `gorm:"type:varchar(100);not null;default:''" json:"uploaded_by"`
	UploadedAt       *time.Time `gorm:"type:timestamptz" json:"uploaded_at,omitempty"`
	UploadCount      int        `gorm:"not null;default:0" json:"upload_count"`

	ReviewerID   string     `gorm:"type:varchar(100);not null;default:''" json:"reviewer_id"`
	ReviewedAt   *time.Time `gorm:"type:timestamptz" json:"reviewed_at,omitempty"`
	RejectReason string     `gorm:"type:text;not null;default:''" json:"reject_reason"`

	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

func (OrderAgreement) TableName() string { return "order_agreements" }

// AgreementReviewLog 上传/审核留痕（append-only，不删行）。
//
// 重传会清空 order_agreements.reject_reason，但旧驳回原因永久保留在本表
// （D6：字段清空 + 日志归档两条同时满足）。
type AgreementReviewLog struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	AgreementID  string    `gorm:"type:uuid;not null;index:idx_agreement_review_logs_agreement" json:"agreement_id"`
	OrderID      string    `gorm:"type:uuid;not null;index" json:"order_id"`
	Action       string    `gorm:"type:varchar(24);not null" json:"action"` // upload | approve | reject
	ActorID      string    `gorm:"type:varchar(100);not null;default:''" json:"actor_id"`
	Reason       string    `gorm:"type:text;not null;default:''" json:"reason"`
	SignedSHA256 string    `gorm:"type:varchar(64);not null;default:''" json:"signed_sha256"`
	CreatedAt    time.Time `json:"created_at"`
}

func (AgreementReviewLog) TableName() string { return "agreement_review_logs" }
