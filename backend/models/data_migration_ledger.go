package models

import "time"

// Release Data Migration 账本模型（#3308 / 设计 docs/ops/release-data-migration.md §2.2）。
//
// 三个模型只用于启动期 schema 校验（backend/database/db.go 的 modelsToValidate），
// 列集合必须与迁移 backend/database/migrations/20261211002_data_migration_ledger_3308
// 及设计文档 §2.2 逐字一致（R5 三方一致性断言）。
//
// 账本是平台级发布治理数据，无 tenant_id / org_id（Decision Lock D6）。

// DataMigrationDefinition 是迁移定义账本行。
//
// 同名定义不可变：注册后修改 checksum / artifact_* / data_version 会被 DB 触发器
// trg_dm_definitions_immutable_3308 拒绝（SQLSTATE 23514），修正只能新增定义名
// （Decision Lock D3）。是否「当前版本必需」由应用/YAML 的 Required Set 决定，
// 这里不保留 required 字段。
type DataMigrationDefinition struct {
	Name           string    `gorm:"column:name;type:varchar(200);primaryKey" json:"name"`
	DataVersion    int64     `gorm:"column:data_version;not null" json:"data_version"`
	Checksum       string    `gorm:"column:checksum;type:varchar(128);not null" json:"checksum"`
	DependsOn      string    `gorm:"column:depends_on;type:jsonb;not null" json:"depends_on"`
	ArtifactPath   *string   `gorm:"column:artifact_path;type:text" json:"artifact_path,omitempty"`
	ArtifactSHA256 *string   `gorm:"column:artifact_sha256;type:varchar(128)" json:"artifact_sha256,omitempty"`
	RegisteredAt   time.Time `gorm:"column:registered_at;not null" json:"registered_at"`
}

func (DataMigrationDefinition) TableName() string {
	return "data_migration_definitions"
}

// DataMigrationRun 是一次执行的账本行（不是定义）：name 不是主键，
// 每次失败/重试都保留历史（设计 §2.2）。
//
// 双状态（设计 §2.5）：status = 执行状态（pending/running/applied/failed），
// verification_status = 业务验证状态（pending/running/passed/failed），两者独立；
// 不因 verification failed 把 execution 改成 failed。
type DataMigrationRun struct {
	ExecutionID        string     `gorm:"column:execution_id;type:uuid;primaryKey" json:"execution_id"`
	Name               string     `gorm:"column:name;type:varchar(200);not null" json:"name"`
	DataVersion        int64      `gorm:"column:data_version;not null" json:"data_version"`
	Checksum           string     `gorm:"column:checksum;type:varchar(128);not null" json:"checksum"`
	Status             string     `gorm:"column:status;type:varchar(20);not null" json:"status"`
	VerificationStatus string     `gorm:"column:verification_status;type:varchar(20);not null" json:"verification_status"`
	StartedAt          time.Time  `gorm:"column:started_at;not null" json:"started_at"`
	CompletedAt        *time.Time `gorm:"column:completed_at" json:"completed_at,omitempty"`
	RowsScanned        *int64     `gorm:"column:rows_scanned" json:"rows_scanned,omitempty"`
	RowsAffected       *int64     `gorm:"column:rows_affected" json:"rows_affected,omitempty"`
	RowsSkipped        *int64     `gorm:"column:rows_skipped" json:"rows_skipped,omitempty"`
	ErrorMessage       *string    `gorm:"column:error_message;type:text" json:"error_message,omitempty"`
	ExecutorVersion    *string    `gorm:"column:executor_version;type:varchar(100)" json:"executor_version,omitempty"`
	GitCommit          *string    `gorm:"column:git_commit;type:varchar(64)" json:"git_commit,omitempty"`
	InitiatedBy        *string    `gorm:"column:initiated_by;type:varchar(200)" json:"initiated_by,omitempty"`
	CreatedAt          time.Time  `gorm:"column:created_at;not null" json:"created_at"`
}

func (DataMigrationRun) TableName() string {
	return "data_migration_runs"
}

// DataMigrationBatch 是 Phase 2 大批量步骤断点行；Phase 1 建表但不用。
// status 取值域由 Phase 2 批次执行器定义，本阶段不加 CHECK（Decision Lock D5）。
type DataMigrationBatch struct {
	ExecutionID      string     `gorm:"column:execution_id;type:uuid;primaryKey" json:"execution_id"`
	BatchNo          int32      `gorm:"column:batch_no;primaryKey" json:"batch_no"`
	LastProcessedKey *string    `gorm:"column:last_processed_key;type:text" json:"last_processed_key,omitempty"`
	RowsScanned      *int64     `gorm:"column:rows_scanned" json:"rows_scanned,omitempty"`
	RowsAffected     *int64     `gorm:"column:rows_affected" json:"rows_affected,omitempty"`
	Status           string     `gorm:"column:status;type:varchar(20);not null" json:"status"`
	StartedAt        *time.Time `gorm:"column:started_at" json:"started_at,omitempty"`
	CompletedAt      *time.Time `gorm:"column:completed_at" json:"completed_at,omitempty"`
}

func (DataMigrationBatch) TableName() string {
	return "data_migration_batches"
}
