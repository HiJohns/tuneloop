-- #3623: 网点成员转出申请（独立于 staff_invites 的审批实体）。
CREATE TABLE IF NOT EXISTS site_member_transfer_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id UUID NOT NULL,
    merchant_id UUID NOT NULL,
    merchant_org_id UUID NOT NULL,
    site_id UUID NOT NULL,
    site_org_id UUID,
    user_id UUID NOT NULL,
    role VARCHAR(20),
    roles JSONB NOT NULL DEFAULT '[]'::jsonb,
    status VARCHAR(20) NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    requested_by UUID,
    requested_by_name VARCHAR(255),
    request_note TEXT,
    requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    decided_by UUID,
    decided_at TIMESTAMPTZ,
    decision_scope VARCHAR(20) CHECK (decision_scope IS NULL OR decision_scope IN ('site_only', 'merchant_dismiss')),
    identity_result VARCHAR(20) CHECK (identity_result IS NULL OR identity_result IN ('single', 'multi')),
    identity_snapshot JSONB NOT NULL DEFAULT '[]'::jsonb,
    unbind_scope JSONB NOT NULL DEFAULT '[]'::jsonb,
    reject_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_site_member_transfer_requests_tenant
    ON site_member_transfer_requests(tenant_id);
CREATE INDEX IF NOT EXISTS idx_site_member_transfer_requests_site_user
    ON site_member_transfer_requests(site_id, user_id);
CREATE INDEX IF NOT EXISTS idx_site_member_transfer_requests_merchant
    ON site_member_transfer_requests(merchant_org_id, merchant_id, status);
CREATE UNIQUE INDEX IF NOT EXISTS uniq_site_member_transfer_pending_3623
    ON site_member_transfer_requests(site_id, user_id)
    WHERE status = 'pending';

-- #3623 通知类型（member_transfer_application 等）超过历史 VARCHAR(20)。
ALTER TABLE notifications ALTER COLUMN type TYPE VARCHAR(64);
