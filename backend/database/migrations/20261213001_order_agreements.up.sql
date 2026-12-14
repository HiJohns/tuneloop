-- #3428：担保协议基座（模板 → 订单协议行 → 签署件 → 审核状态机）。
--
-- 三张表：
--   agreement_templates     平台级模板（版本 / 适用范围 / 启用态）
--   order_agreements        每订单一行（order_id UNIQUE，重复上传不产生第二行）
--   agreement_review_logs   上传/审核留痕（append-only）
--
-- 关键约束：
--   * 同一 (scope_type, scope_value) 同时只允许一个 is_enabled 版本（部分唯一索引兜底）；
--   * order_agreements.order_id 唯一（幂等：重复上传回到 pending_review，不新增待审记录）。
CREATE TABLE IF NOT EXISTS agreement_templates (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    scope_type  VARCHAR(32) NOT NULL DEFAULT 'deposit_tier',
    scope_value VARCHAR(32) NOT NULL,
    version     INTEGER NOT NULL DEFAULT 1,
    title       VARCHAR(200) NOT NULL DEFAULT '',
    storage_key VARCHAR(500) NOT NULL,
    file_name   VARCHAR(255) NOT NULL DEFAULT '',
    file_size   BIGINT NOT NULL DEFAULT 0,
    file_sha256 VARCHAR(64) NOT NULL DEFAULT '',
    token_set   JSONB,
    is_enabled  BOOLEAN NOT NULL DEFAULT FALSE,
    enabled_at  TIMESTAMPTZ,
    disabled_at TIMESTAMPTZ,
    created_by  VARCHAR(100) NOT NULL DEFAULT '',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_agreement_templates_scope_version
    ON agreement_templates(scope_type, scope_value, version);

-- 同一适用范围只允许一个启用版本（DB 兜底，服务层 enable 是先停旧再启新）。
CREATE UNIQUE INDEX IF NOT EXISTS uq_agreement_templates_single_enabled
    ON agreement_templates(scope_type, scope_value)
    WHERE is_enabled;

CREATE INDEX IF NOT EXISTS idx_agreement_templates_scope
    ON agreement_templates(scope_type, scope_value, version DESC);

CREATE TABLE IF NOT EXISTS order_agreements (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id              UUID NOT NULL,
    tenant_id             UUID,
    template_id           UUID NOT NULL,
    template_version      INTEGER NOT NULL DEFAULT 1,
    template_snapshot     JSONB,
    status                VARCHAR(24) NOT NULL DEFAULT 'not_uploaded',
    instance_storage_key  VARCHAR(500) NOT NULL DEFAULT '',
    instance_sha256       VARCHAR(64) NOT NULL DEFAULT '',
    instance_generated_at TIMESTAMPTZ,
    signed_storage_key    VARCHAR(500) NOT NULL DEFAULT '',
    signed_mime           VARCHAR(64) NOT NULL DEFAULT '',
    signed_size           BIGINT NOT NULL DEFAULT 0,
    signed_sha256         VARCHAR(64) NOT NULL DEFAULT '',
    uploaded_by           VARCHAR(100) NOT NULL DEFAULT '',
    uploaded_at           TIMESTAMPTZ,
    upload_count          INTEGER NOT NULL DEFAULT 0,
    reviewer_id           VARCHAR(100) NOT NULL DEFAULT '',
    reviewed_at           TIMESTAMPTZ,
    reject_reason         TEXT NOT NULL DEFAULT '',
    created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 幂等：重复上传不产生第二条待审记录。
CREATE UNIQUE INDEX IF NOT EXISTS uq_order_agreements_order
    ON order_agreements(order_id);

CREATE INDEX IF NOT EXISTS idx_order_agreements_tenant_status
    ON order_agreements(tenant_id, status, updated_at DESC);

CREATE TABLE IF NOT EXISTS agreement_review_logs (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    agreement_id  UUID NOT NULL,
    order_id      UUID NOT NULL,
    action        VARCHAR(24) NOT NULL,
    actor_id      VARCHAR(100) NOT NULL DEFAULT '',
    reason        TEXT NOT NULL DEFAULT '',
    signed_sha256 VARCHAR(64) NOT NULL DEFAULT '',
    created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_agreement_review_logs_agreement
    ON agreement_review_logs(agreement_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_agreement_review_logs_order
    ON agreement_review_logs(order_id, created_at DESC);

COMMENT ON TABLE agreement_templates IS
    '#3428 担保协议模板（平台级，版本化；同一 scope 只允许一个启用版本）';
COMMENT ON TABLE order_agreements IS
    '#3428 订单担保协议（每订单一行：模板快照 / 签署件 / 审核状态机）';
COMMENT ON TABLE agreement_review_logs IS
    '#3428 协议上传与审核留痕（append-only，合规追溯）';
COMMENT ON COLUMN order_agreements.status IS
    'not_uploaded | pending_review | approved | rejected（not_required 为派生值不落库）';
COMMENT ON COLUMN order_agreements.signed_storage_key IS
    '#3428 签署件私有存储 key（不得经 /uploads 公开路径读取）';
