-- #3299: 组织昵称（用户 × 租户）。工作场合展示 = 组织昵称 → 个人姓名（users.name）；
-- 顾客场合不读本表（个人昵称 users.nickname 优先）。商户设定，跨商户互不影响。
CREATE TABLE IF NOT EXISTS tenant_user_profiles (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id  UUID NOT NULL,
    user_id    UUID NOT NULL,
    nickname   VARCHAR(64) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_tenant_user_profiles_tenant_user
    ON tenant_user_profiles (tenant_id, user_id);

COMMENT ON TABLE tenant_user_profiles IS
    '#3299 组织昵称：商户为该用户设定的展示名（唯一键 tenant_id+user_id）';
COMMENT ON COLUMN tenant_user_profiles.nickname IS
    '组织昵称（≤64）；'' 空串 = 未设，展示时回退 users.name';
