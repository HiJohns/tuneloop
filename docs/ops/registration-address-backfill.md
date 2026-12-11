# 两阶段注册收货地址存量回填 Runbook（#3320）

> 工具：`scripts/backfill-registration-address.sh`
> 来源：#3313（运行时修复：两阶段注册在支付回调建户时把 `registration_sessions.form_data.address`
> 写入 `user_addresses`）；本 runbook 只覆盖**修复前已完成注册**用户的一次性回填。
> 口径权威：`backend/handlers/user_address.go`（必填集 / 去重键 / `is_default` 语义），
> 由 `scripts/verify-3320.sh r5` 做脚本 ↔ Go 源码 parity 守护。

## 事实与边界

| 项 | 口径 |
|----|------|
| 数据来源 | `registration_sessions.form_data`（`name` / `phone` / `address.{province,city,district,detail,postal_code}`） |
| 落库目标 | `user_addresses`（`user_id` 由 `local_user_id` → `users.id`，回退 `iam_user_id` → `users.iam_sub`） |
| 必填 | `recipient_name` / `phone` / `province` / `city` / `detail`（`district`、`postal_code` 可空） |
| 去重键 | `user_id + recipient_name + phone + detail`（与 `CreateAddress` 40900 谓词一致） |
| 每用户行数 | 只取**最新一条** completed 会话；已有地址的用户整户跳过，不改写既有行 |
| `is_default` | 仅当该用户此前 0 条地址时为 `true`；从不修改既有行 |
| 悬空用户 | `local_user_id` / `iam_user_id` 都定位不到 `users` 行 → 只报告 `SKIPPED_NO_LOCAL_USER`，**不建影子用户** |

工具默认 `--inventory`，连接后立即 `SET default_transaction_read_only = on`，任何写语句都会被
PostgreSQL 拒绝（`READONLY_SQL` 自证 + 一次性库负例：写入被拒绝）。

## 1. Owner 授权

`--apply` 是双闸门写入，必须先拿到 Owner 的书面授权（Issue 评论），并以环境变量 + 确认行数表达：

```bash
export OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1   # Owner 明确授权
# --confirm-candidates N 必须等于同一连接内实测的候选用户数 INV_CANDIDATE_USERS
```

生产额外要求 `--allow-production`。三闸门任一不满足：`exit 3`、`DB_WRITES=0`、库不变：

| 缺失项 | 输出 token | 退出码 |
|--------|-----------|--------|
| `OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL` | `GATE_UNAUTHORIZED_APPLY=1` | 3 |
| `--confirm-candidates` 与实测候选数不等 | `GATE_CONFIRM_MISMATCH=1` | 3 |
| `--env production` 未加 `--allow-production` | `GATE_PRODUCTION_REQUIRES_ALLOW=1` | 3 |
| `--inventory --assert-zero` 但仍有候选 | `GATE_ASSERT_ZERO_FAILS=1` / `ZERO_CANDIDATES=0` | 3 |

## 2. 三环境只读盘点

盘点只读，可随时重复执行；样本自动脱敏（姓名首字 + `**`，手机前 3 位 + `****`）。

```bash
# dev（本机 libpq，缺省读 backend/.env 的 POSTGRES_USER / POSTGRES_PASSWORD / TUNELOOP_DB）
bash scripts/backfill-registration-address.sh --inventory --env dev

# 预生产（快照库 tuneloop_pre_snapshot，经 ssh + docker exec）
bash scripts/backfill-registration-address.sh --inventory --env prerelease

# 生产（库 tuneloop；--assert-zero 表示「应为 0 候选」的断言，非 0 即 exit 3）
bash scripts/backfill-registration-address.sh --inventory --assert-zero --env production
```

`dev` 默认走本机 libpq（`PG*` 环境变量优先，其次 `backend/.env`）。若当前主机上没有 dev 数据库
（例如 heavy 构建机，dev 栈跑在另一台机器上），用 `--psql-cmd` 或等价的
`BACKFILL_PSQL_CMD` 指定传输层，环境标签仍然是 `dev`：

```bash
bash scripts/backfill-registration-address.sh --inventory --env dev \
  --psql-cmd 'ssh <dev-host> docker exec -i jobmaster-postgres psql -U tuneloop_user -d tuneloop_debug'
```

远端解析：`OPENCODE_OPS_SSH_HOST`（缺省 `cadenza`）+ 运行时发现
`docker ps -qf name=tuneloop-postgres`；未指定 `--dsn` / `--psql-cmd` 时按环境自动选择
（`dev` = 本机 libpq；`prerelease` / `production` = ssh + 容器内 psql）。

盘点输出（token，机器可判定）：

```
ENV=<dev|prerelease|production>
INV_CANDIDATE_SESSIONS=…   INV_CANDIDATE_USERS=…   INV_COLLAPSED=…
INV_SKIPPED_HAS_ADDRESS=…  INV_SKIPPED_NO_ADDRESS=… INV_SKIPPED_INCOMPLETE_ADDRESS=…
INV_SKIPPED_INCOMPLETE_CONTACT=… INV_SKIPPED_NO_LOCAL_USER=… INV_NOT_COMPLETED=…
INV_SAMPLE_ROWS=…  (SAMPLE:<session_id>:<姓名首字>**:<139****>:<省/市/详情>)
DB_WRITES=0   RAW_PHONE_LEAK=0   READONLY_SQL=1
```

`RAW_PHONE_LEAK` 只扫描 `SAMPLE:` 行（provenance 行的 40 位 commit sha 可能天然含 11 位数字）。

## 3. 预生产验证

回填**必须先预生产**、后生产（`docs/release-checklist.md` + AGENTS「红线禁令」）：

```bash
# 1) 记录回填前计数（候选用户数 = INV_CANDIDATE_USERS）
bash scripts/backfill-registration-address.sh --inventory --env prerelease | tee tmp/pre-backfill-prerelease.txt

# 2) 预生产执行（Owner 授权 + N 取自上一步）
OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1 \
  bash scripts/backfill-registration-address.sh --apply --env prerelease --confirm-candidates <N> \
  | tee tmp/apply-prerelease.txt      # 记录 BATCH_ID / INSERTED / DB_WRITES

# 3) 回填后复核：候选应为 0，重复执行新增 0 行
bash scripts/backfill-registration-address.sh --inventory --env prerelease
# 4) 抽查 GET /api/user/addresses：被回填用户至少 1 条，且 is_default=true
```

预生产与生产是两套独立库（预生产 = `tuneloop_pre_snapshot`，**不是** `tuneloop_pre`），
不要用预生产的 token / 计数推断生产；生产盘点必须在生产库重新执行一次。

## 4. 回填执行

单个事务完成「插入 + 审计」；任一步失败整体回滚（`exit 4`），不会半写。

```bash
OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1 \
  bash scripts/backfill-registration-address.sh --apply --env production \
    --confirm-candidates <实测候选数> --allow-production | tee tmp/apply-production.txt
```

输出：`BATCH_ID=<uuid>`（审计批次标识）、`CANDIDATES`、`INSERTED`、`DB_WRITES`。
审计行写在 `audit_logs`：`action='registration_address_backfill'`、
`resource_type='user_address'`、`resource_id=<address id>`、
`details={"batch_id","session_id","source":"registration_session_backfill"}`。

需要在无法直连的主机上执行时，用 `--sql apply` 打印 SQL 再由 DBA 执行：

```bash
psql "$DSN" -v batch_id="$(uuidgen)" -v ON_ERROR_STOP=1 -f <(bash scripts/backfill-registration-address.sh --sql apply)
```

## 5. 回滚

回滚按审计批次反查，只删除该批次插入的地址行，不触碰用户自建地址：

```bash
bash scripts/backfill-registration-address.sh --rollback-sql <BATCH_ID> > tmp/rollback-<BATCH_ID>.sql
# 审阅后执行：BEGIN; ... COMMIT;（先看行数再提交）
psql "$DSN" -v ON_ERROR_STOP=1 -f tmp/rollback-<BATCH_ID>.sql
```

回滚后再次盘点：`INV_CANDIDATE_USERS` 应恢复到回填前数值；审计行随批次一并删除，
因此同一 `BATCH_ID` 回滚不可重复执行两次（第二次影响 0 行）。

## 6. 验收回执

落库回执（贴入 `[Ops-Followup of #3320]`）：

| 项 | 期望 |
|----|------|
| 回填前 `INV_CANDIDATE_USERS`（盘点） | N |
| `--apply` 输出 `INSERTED` / `DB_WRITES` | = N |
| 回填后 `INV_CANDIDATE_USERS` | 0 |
| 幂等重跑 `INSERTED` | 0 |
| 审计行数（`BATCH_ID`） | = N |
| `GET /api/user/addresses` 抽查 | 至少 1 条且 `is_default=true`（此前无地址的用户） |
| 回滚 SQL | `--rollback-sql <BATCH_ID>` 可生成且行数 = N |

本单（#3320）自身只交付工具 + 一次性库证据 + 三环境只读盘点；真实环境的 `--apply`
由 Owner 授权后运维执行，AI 不写入任何真实库。
