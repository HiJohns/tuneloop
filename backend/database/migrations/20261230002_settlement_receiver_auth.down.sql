-- #3817: rollback personal settlement receiver QR authorization artifacts.
DROP INDEX IF EXISTS idx_sra_token;
DROP INDEX IF EXISTS idx_sra_tenant_status;
DROP TABLE IF EXISTS settlement_receiver_auths;

ALTER TABLE merchant_settlement_configs DROP COLUMN IF EXISTS receiver_account_masked;
ALTER TABLE merchant_settlement_configs DROP COLUMN IF EXISTS receiver_name;
