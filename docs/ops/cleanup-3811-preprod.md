# #3811 预生产清理 Runbook：QA-3052-1206 误挂 linwx1978@163.com

> 目标：在 Owner 明确书面授权后，清理预生产两条精确误写记录（本地
> `tuneloop_pre_snapshot.merchant_members` 与 IAM `beaconiam_pre_snapshot.user_org_relations`）。
> 不在本 runbook 中的任何其他行均不得改动。

## 0. 红线与授权门

- **AI 流水线与 `/work`、`/review` 阶段禁止执行任何写库操作**；未获得 Owner 明确授权前只允许运行只读审计。
- **授权门**：执行任何 `DELETE` / `UPDATE` 前，必须先取得 Owner 在 Issue #3811 的明确书面授权评论；
  执行前在操作终端显式设置 `OWNER_APPROVED_CLEANUP_3811=1` 作为确认标记。
- `OWNER_APPROVED_CLEANUP_3811=1` 只是执行侧确认标记，不能替代 Issue #3811 中的 Owner 授权评论。
- 缺授权时只允许执行只读审计：

```bash
bash scripts/audit-cleanup-3811.sh --live
```

## 1. 固定口径（唯一权威）

| 对象 | 值 |
|------|----|
| 本地库 | `tuneloop_pre_snapshot`（用户 `tuneloop_user`，**不是**废弃库 `tuneloop_pre`） |
| IAM 库 | `beaconiam_pre_snapshot`（用户 `beaconiam_user`，**不是** `beaconiam_pre`） |
| 目标商户 | `03bbbf3f-1670-4a27-9952-434e67337d69`（tenant_id / org_id `435f0c60-25d5-4428-af43-af97c5b15c13`） |
| 目标账号 | 本地 `users.id=3332ac1f-0f8d-4a38-87f3-7ae695833010`，`iam_sub=22bfb6d9-9365-46bd-9660-c036f229ce0e`，email `linwx1978@163.com` |
| 误写本地行 | `merchant_members.id=874c1c6a-238f-426e-96ac-ce62a47b7a00`，`role=merchant_admin`，`status=active` |
| 误写 IAM 行 | `user_org_relations.id=49b75fed-0484-421a-845e-52ae5185a798`，`role=ADMIN`，`is_active=true` |
| 不得影响 | `linwx1978@163.com` 在卡丹萨的其他 5 条 `user_org_relations` 与本地 `users` 行保持完整 |

执行清理前先保存只读快照（见 §2），清理后按 §4 核对并贴回执（见 §7）。

## 2. 清理前只读快照（SELECT / 备份）

所有查询都是只读 SELECT，建议先设置只读会话：

```sql
SET default_transaction_read_only = on;
```

本地库（`tuneloop_pre_snapshot`，`tuneloop_user`）：

```sql
SELECT * FROM merchant_members
WHERE id = '874c1c6a-238f-426e-96ac-ce62a47b7a00';

SELECT * FROM users
WHERE id = '3332ac1f-0f8d-4a38-87f3-7ae695833010';

SELECT id, merchant_id, tenant_id, user_id, role, status
FROM merchant_members
WHERE merchant_id = '03bbbf3f-1670-4a27-9952-434e67337d69'
  AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e';
```

IAM 库（`beaconiam_pre_snapshot`，`beaconiam_user`）：

```sql
SELECT * FROM user_org_relations
WHERE id = '49b75fed-0484-421a-845e-52ae5185a798';

SELECT * FROM user_org_relations
WHERE user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e';
```

同时用 `\copy` 或 SELECT 输出备份原始行（本地目标 `merchant_members` 行、本地 `users` 行、
IAM 目标 `user_org_relations` 行、该 `user_id` 全部关系行），保留完整列值供 §5 回滚使用。

示例执行入口（经 `ssh ${OPENCODE_OPS_SSH_HOST:-cadenza}`）：

```bash
C="$(ssh cadenza "docker ps -qf name=tuneloop-postgres | head -1")"
ssh cadenza "docker exec $C psql -U tuneloop_user -d tuneloop_pre_snapshot -c \"SELECT * FROM merchant_members WHERE id = '874c1c6a-238f-426e-96ac-ce62a47b7a00';\""
ssh cadenza "docker exec $C psql -U beaconiam_user -d beaconiam_pre_snapshot -c \"SELECT * FROM user_org_relations WHERE id = '49b75fed-0484-421a-845e-52ae5185a798';\""
```

## 3. 事务内精确删除（仅 Owner 明确授权后执行）

> 执行前确认 `OWNER_APPROVED_CLEANUP_3811=1` 已设置，且授权评论已引用。

### 3.1 本地 `tuneloop_pre_snapshot`（`tuneloop_user`）

```sql
BEGIN;
SELECT COUNT(*) FROM merchant_members
WHERE id = '874c1c6a-238f-426e-96ac-ce62a47b7a00'
  AND merchant_id = '03bbbf3f-1670-4a27-9952-434e67337d69'
  AND tenant_id = '435f0c60-25d5-4428-af43-af97c5b15c13'
  AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e'
  AND role = 'merchant_admin'
  AND status = 'active';
DELETE FROM merchant_members WHERE id = '874c1c6a-238f-426e-96ac-ce62a47b7a00' AND merchant_id = '03bbbf3f-1670-4a27-9952-434e67337d69' AND tenant_id = '435f0c60-25d5-4428-af43-af97c5b15c13' AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e' AND role = 'merchant_admin' AND status = 'active';
COMMIT;
```

复核 `SELECT COUNT(*)` 必须为 `1`，`DELETE` 影响行数必须为 `1`（`DELETE 1`）；否则立即 `ROLLBACK;`。
不允许省略 `id` 或扩大谓词。

### 3.2 IAM `beaconiam_pre_snapshot`（`beaconiam_user`）

```sql
BEGIN;
SELECT COUNT(*) FROM user_org_relations
WHERE id = '49b75fed-0484-421a-845e-52ae5185a798'
  AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e'
  AND org_id = '435f0c60-25d5-4428-af43-af97c5b15c13'
  AND lower(role) = 'admin'
  AND is_active = true;
DELETE FROM user_org_relations WHERE id = '49b75fed-0484-421a-845e-52ae5185a798' AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e' AND org_id = '435f0c60-25d5-4428-af43-af97c5b15c13' AND lower(role) = 'admin' AND is_active = true;
COMMIT;
```

复核 `SELECT COUNT(*)` 必须为 `1`，`DELETE` 影响行数必须为 `1`（`DELETE 1`）；否则立即 `ROLLBACK;`。
不允许改动其他 `user_org_relations`、`merchant_members` 或 `users` 行。

## 4. 清理后核对 SQL

本地库（`tuneloop_pre_snapshot`）：

```sql
SELECT COUNT(*) FROM merchant_members
WHERE id = '874c1c6a-238f-426e-96ac-ce62a47b7a00';

SELECT COUNT(*) FROM merchant_members
WHERE merchant_id = '03bbbf3f-1670-4a27-9952-434e67337d69'
  AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e';

SELECT id, iam_sub, email, status FROM users
WHERE id = '3332ac1f-0f8d-4a38-87f3-7ae695833010';
```

IAM 库（`beaconiam_pre_snapshot`）：

```sql
SELECT COUNT(*) FROM user_org_relations
WHERE id = '49b75fed-0484-421a-845e-52ae5185a798';

SELECT COUNT(*) FROM user_org_relations
WHERE org_id = '435f0c60-25d5-4428-af43-af97c5b15c13'
  AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e';

SELECT id, user_id, org_id, role, functional_roles, is_active
FROM user_org_relations
WHERE user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e'
ORDER BY created_at;
```

期望：本地目标 id 行与 QA-3052-1206 + `linwx1978@163.com` 的 `merchant_members` 残余行均为 0；
IAM 目标 id 行与目标组织关系均为 0；本地 `users` 行仍完整存在且 `iam_sub` 匹配；
该账号其他 5 条 `user_org_relations` 数量与内容保持不变。

清理后运行机器复核：

```bash
bash scripts/audit-cleanup-3811.sh --live --expect-clean
```

## 5. 回滚 SQL（仅按清理前完整行备份恢复）

回滚只能按 §2 备份的原始行值逐列恢复，不得重建额外关系或改动其他行：

```sql
-- 本地库：按备份原值恢复（占位值必须替换为 §2 SELECT * 的完整原始值）
INSERT INTO merchant_members (id, merchant_id, tenant_id, user_id, role, status, cus_perm_codes, created_at, updated_at)
VALUES ('874c1c6a-238f-426e-96ac-ce62a47b7a00', '03bbbf3f-1670-4a27-9952-434e67337d69', '435f0c60-25d5-4428-af43-af97c5b15c13', '22bfb6d9-9365-46bd-9660-c036f229ce0e', 'merchant_admin', 'active', '{}', '<from-backup>', '<from-backup>');

-- IAM 库：按备份原值恢复（占位值必须替换为 §2 SELECT * 的完整原始值）
INSERT INTO user_org_relations (id, user_id, org_id, role, functional_roles, is_active, created_at, updated_at)
VALUES ('49b75fed-0484-421a-845e-52ae5185a798', '22bfb6d9-9365-46bd-9660-c036f229ce0e', '435f0c60-25d5-4428-af43-af97c5b15c13', 'ADMIN', '[]'::jsonb, true, '<from-backup>', '<from-backup>');
```

回滚后重新运行只读审计确认恢复状态。

## 6. UI 核对（人工步骤）

由系统管理员或商户管理员登录预生产 PC 界面，打开商户 **QA-3052-1206** 的成员/管理员列表，
确认列表中不再出现 `linwx1978@163.com`；同时确认卡丹萨侧账号原有关系不受影响。
UI 核对结果需写入回执，不得用静态断言替代。

## 7. 回执要求

清理完成后在 Issue #3811 评论贴出：

1. **授权引用**：Owner 明确授权的评论链接/引用（须早于执行时间）；
2. **执行时间与命令**：执行时间、所用终端命令（隐藏密码/token）；
3. **前后 SELECT 结果**：清理前快照与清理后核对 SQL 的实际输出；
4. **影响行数**：两条记录各影响 1 行，总计 2 行；
5. **清理后核对结果**：机器复核 `bash scripts/audit-cleanup-3811.sh --live --expect-clean`
   输出（`AUDIT_EXTRA_QA_ROWS=0`、`AUDIT_DB_WRITES=0`、`RESULT: PASS`）、其余 5 条关系未变、
   本地 `users` 行未改，以及 §6 UI 核对结果。
