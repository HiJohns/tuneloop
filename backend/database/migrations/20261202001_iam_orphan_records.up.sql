-- #2773: IAM 孤儿账号台账（Owner 决策 A）。
--
-- 绑定失败（bind_failed）或本地事务失败（local_tx_failed）时 PurgeUser 被 IAM 拒绝
-- （403 only namespace admin can purge users），留下 active + 已带组织关系 + 本地无
-- users 行的 IAM 账号。这类账号不满足 isEligibleOrphan 的 pending/org 空 判定，
-- 面板 IAM 扫描看不到；本表是唯一的产品内发现入口。
--
-- 写入 = user_staff.go 两处回滚失败分支（best effort，upsert by iam_user_id）；
-- purge 成功置 status='resolved'（不删行，留审计）。
CREATE TABLE IF NOT EXISTS iam_orphan_records (
    id            UUID PRIMARY KEY,
    iam_user_id   VARCHAR(255) NOT NULL,
    username      VARCHAR(255),
    email         VARCHAR(255),
    phone         VARCHAR(64),
    name          VARCHAR(255),
    reason        VARCHAR(64) NOT NULL,
    target_org_id VARCHAR(255),
    error_message TEXT,
    status        VARCHAR(32) NOT NULL DEFAULT 'open',
    created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    resolved_at   TIMESTAMPTZ,
    resolved_by   VARCHAR(255)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_iam_orphan_records_iam_user_id
    ON iam_orphan_records(iam_user_id);
CREATE INDEX IF NOT EXISTS idx_iam_orphan_records_status_created_at
    ON iam_orphan_records(status, created_at);

COMMENT ON TABLE iam_orphan_records IS
    '#2773 IAM 孤儿账号台账：CreateUser 回滚 purge 失败（bind_failed/local_tx_failed）的持久记录';
COMMENT ON COLUMN iam_orphan_records.status IS
    'open = 待清理；resolved = 已清理（resolved_at/resolved_by 留痕）';
