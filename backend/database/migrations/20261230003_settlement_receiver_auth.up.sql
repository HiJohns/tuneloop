-- #3817: personal settlement receiver QR authorization session + masked identity columns.
CREATE TABLE IF NOT EXISTS settlement_receiver_auths (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id UUID NOT NULL,
    merchant_id UUID NOT NULL,
    token VARCHAR(64) NOT NULL UNIQUE,
    status VARCHAR(20) NOT NULL DEFAULT 'pending',
    receiver_name VARCHAR(64) NOT NULL DEFAULT '',
    receiver_openid VARCHAR(128) NOT NULL DEFAULT '',
    receiver_account_masked VARCHAR(64) NOT NULL DEFAULT '',
    expires_at TIMESTAMPTZ NOT NULL,
    authorized_at TIMESTAMPTZ,
    cancelled_at TIMESTAMPTZ,
    created_by VARCHAR(128) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_sra_tenant_status ON settlement_receiver_auths (tenant_id, status);
CREATE UNIQUE INDEX IF NOT EXISTS idx_sra_token ON settlement_receiver_auths (token);

ALTER TABLE merchant_settlement_configs ADD COLUMN IF NOT EXISTS receiver_name VARCHAR(64) NOT NULL DEFAULT '';
ALTER TABLE merchant_settlement_configs ADD COLUMN IF NOT EXISTS receiver_account_masked VARCHAR(64) NOT NULL DEFAULT '';
