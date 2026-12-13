## Accepted Plan (Rev 2)

Issue: #3320 — [Data Repair] 回填两阶段注册会话 form_data.address 到 user_addresses（#3313 遗留）
Checks-Index: v1

## Rev 2 变更记录（相对 Rev 1）

来源：#3320 `plan_gap` Investigation Packet（2026-12-11，comment #2）。只改计划文本，不改实现与证据语义。

1. **`## Verification Matrix` 行键加 `R1 `…`R8 ` 前缀**（行序与各列内容不变）。
   `scripts/matrix_parser.sh --mode rows` 以**首列**为行键，`scripts/render-report.sh` 的 `normalize_row_id`
   取首列第一个 token 匹配 `docs/evidence/3320/evidence.json` 的 `rows[].id`；首列无 `R` 前缀时
   Work Summary 每行渲染成 `— MISSING`，pre-ready P2 判红（`row has no status cell`）。
   前缀集合恰好为 `{R1..R8}`、与 `### Evidence Contract` 行 ID 一一对应且唯一，禁止重复或调序。
2. **「三环境只读盘点」输入真值表按 R7/R8 实测校正**：prerelease「已有地址」4→5、「local_user 悬空」6→5；
   production「已有地址」2→1、「local_user 悬空」0→1。原因：raw SQL 的「含地址字段」计数包含用户解析不到的会话，
   工具 bucket 把它们记入 `SKIPPED_NO_LOCAL_USER`，两列口径不同。分类结论不变（候选数、零写入、D5 不建影子行），
   R7/R8 合同断言只含 `ENV` / `DB_WRITES` / `RAW_PHONE_LEAK` / `ZERO_CANDIDATES`，不依赖这两列。
3. 其余章节（Decision Lock / G0 / Evidence Contract / Files / Out of Scope / Workload）不变；证据产物无需重做。

计划 hash 变化后的实施侧动作（`/work` 续跑，仍按原 `### Evidence Contract` 命令执行）：

- 刷新计划快照：`scripts/plan-source.sh --issue 3320 --fresh` 报 `REFRESH:` 时按其提示重写 `docs/evidence/3320/plan.md`；
- 仅重写 `docs/evidence/3320/evidence.json` 的 `plan_sha256`（= 新 `plan.md` 的 `sha256sum`），其余字段不动；
- 重跑 `pre-ready-check.sh --dry-run` 全绿后，按原 gate 命令生成 `docs/evidence/3320/pre-ready-3320.json`；
  一次性 PG fixture 与 8 份 `R*.txt` 证据不重跑（其 provenance 只含 `build/commit/dirty`）。

## 背景与现状（只读实测，2026-12-11）

两阶段注册（微信小程序主路径）把表单存进 `registration_sessions.form_data`，支付回调在
`completeRegistrationFromSession`（`backend/handlers/registration_helpers.go:284`）建户并迁移照片/第二证件，
但**没有消费 `form_data.address`** → 修复前完成注册的用户 `user_addresses` 为空，确认订单页地址为空。
运行时根因修复与 api.md 口径由 #3313 负责（`docs/evidence/3313/plan.md` D1–D6）；本单只做**存量盘点 + 一次性回填工具**。

### 三环境只读盘点（本计划输入真值）

| 环境 | 连接（项目口径） | completed 会话 | 含地址字段 | 可回填候选（用户有 0 条地址） | 已有地址（跳过） | local_user 悬空（无法定位用户） |
|------|------------------|---------------:|------------:|------------------------------:|-----------------:|--------------------------------:|
| dev | 本机 `jobmaster-postgres` / `tuneloop_debug`（PG 15.17） | 0 | 0 | 0 | 0 | 0 |
| prerelease | `ssh cadenza` + docker psql / `tuneloop_pre_snapshot`（PG 16.14，**非** `tuneloop_pre`） | 21 | 11 | 1 | 5 | 5 |
| production | `ssh cadenza` + docker psql / `tuneloop`（PG 16.14） | 8 | 2 | 0 | 1 | 1 |

盘点 SQL（可复现；只读）：

```sql
SELECT count(*) FROM registration_sessions WHERE status='completed';
SELECT count(*) FROM registration_sessions s
 WHERE s.status='completed'
   AND coalesce(s.form_data->'address'->>'province','')<>''
   AND coalesce(s.form_data->'address'->>'city','')<>''
   AND coalesce(s.form_data->'address'->>'detail','')<>'';
-- 候选 = 地址完整 + 用户可解析 + 该用户 user_addresses 行数 0
SELECT s.id, s.local_user_id, s.iam_user_id,
       (u1.id IS NOT NULL) AS local_user_exists,
       (u2.id IS NOT NULL) AS iam_user_exists,
       (SELECT count(*) FROM user_addresses a WHERE a.user_id = coalesce(u1.id,u2.id)) AS addr_rows
  FROM registration_sessions s
  LEFT JOIN users u1 ON u1.id = s.local_user_id
  LEFT JOIN users u2 ON u1.id IS NULL AND u2.iam_sub = s.iam_user_id::text
 WHERE s.status='completed'
   AND coalesce(s.form_data->'address'->>'province','')<>''
   AND coalesce(s.form_data->'address'->>'city','')<>''
   AND coalesce(s.form_data->'address'->>'detail','')<>'';
```

关键观察（写入 Decision Lock）：

- prerelease 的 5 条「有地址但 local_user_id / iam_user_id 都指向不存在的 users 行」集中在同一地址
  （detail=卫津路 6 号，姓名 林维训，5 个不同手机号），形态像压测/造数残留；**不自动建 users 影子行**。
- production 另有 1 条同形态悬空会话（detail=大红门），同样只报告、不建影子行。
- prerelease 的 5 条已有地址行、production 的 1 条已有地址行都被「已有地址 → 跳过」正确覆盖（回填不得改写用户自建地址）。
- production 当前可回填候选为 0 → 生产无需写入，只需零候选回执（R8 `ZERO_CANDIDATES=1`）。

### 现状事实（代码/Schema 核对）

| # | 事实 | 证据 |
|---|------|------|
| 1 | `user_addresses` 列：`id/user_id/recipient_name/phone/province/city/district/detail/postal_code/is_default/created_at/updated_at`；`id` 默认 `gen_random_uuid()`，`is_default` 默认 false，无唯一索引 | `backend/models/models.go:1264-1277`；`information_schema.columns` 实测 |
| 2 | `users` 解析键：`id`（`registration_sessions.local_user_id`）、`iam_sub`（`iam_user_id`）、回退展示字段 `name`/`phone`/`tenant_id` | `backend/models/models.go`；`backend/middleware/iam.go:555-597` |
| 3 | 必填口径唯一权威：`addressRequiredFields` = recipient_name/phone/province/city/detail（**district 可空**） | `backend/handlers/user_address.go:84-105` |
| 4 | 去重键唯一权威：`user_id + recipient_name + phone + detail` | `backend/handlers/user_address.go:174-179` |
| 5 | `is_default` 语义：首条地址为默认；已有地址不覆盖 | `backend/handlers/user_address.go:196-230`；#3313 D4 |
| 6 | `audit_logs` 列含 `tenant_id/user_id/action/resource_type/resource_id/details(jsonb)` | `backend/models/audit_log.go:5-23`；三环境 `information_schema` 实测 |
| 7 | 三环境 PG 均支持 `DISTINCT ON`、jsonb `->>`、`gen_random_uuid()`、`SET default_transaction_read_only` | PG 15.17（dev）/ 16.14（pre/prod）实测 |

## 变更设计（实现前锁定）

### D1 工具形态：psql 脚本（默认只读），不做 Go 二进制

`scripts/backfill-registration-address.sh`：

```
bash scripts/backfill-registration-address.sh [--inventory|--apply|--sql inventory|--sql apply|--rollback-sql BATCH_ID]
    [--env dev|prerelease|production] [--assert-zero] [--confirm-candidates N] [--allow-production]
    [--dsn URL] [--psql-cmd CMD] [--limit N] [--json]
```

- 默认 `--inventory`：只读（连接后 `SET default_transaction_read_only = on`），输出 `DB_WRITES=0`。
- `--apply`：单事务写入（Owner 授权 + 确认行数双闸门，见 D4）。
- `--sql inventory` / `--sql apply`：只打印 SQL（供 `psql -f -` 在任意主机执行，不需要部署二进制；脚本不落地明文凭据）。
- `--rollback-sql BATCH_ID`：打印按审计反查的 `DELETE FROM user_addresses ...`（回滚可复核）。
- 首行 provenance（`# build=1.0.<short> # commit=<sha> # dirty=<bool>`），末行 `RESULT: PASS`；token 见合同。

### D2 候选判定（与运行时口径同源，不新增第二套业务定义）

1. 只取 `registration_sessions.status='completed'`（其余计入 `NOT_COMPLETED`）。
2. 地址必填 = `province` / `city` / `detail` 去空白后非空（`district`、`postal_code` 可空）；缺任一 → `SKIPPED_INCOMPLETE_ADDRESS`。
3. `recipient_name = btrim(form_data->>'name')`，空则回退 `users.name`；`phone = btrim(form_data->>'phone')`，空则回退 `users.phone`；回退后仍空 → `SKIPPED_INCOMPLETE_CONTACT`。
4. 用户解析：`users.id = local_user_id`，否则 `users.iam_sub = iam_user_id`；均未命中 → `SKIPPED_NO_LOCAL_USER`（**不建 users 行**，见 D5/D9）。
5. 该用户 `user_addresses` 行数 ≥ 1 → `SKIPPED_HAS_ADDRESS`（不改写既有行、不改 `is_default`）。
6. 每用户只取**最新一条**会话（`completed_at DESC NULLS LAST, id DESC`），其余计入 `COLLAPSED`；因此同一用户不会产生两行地址。

### D3 幂等与默认标记

- 插入前再做一次 `NOT EXISTS (user_id, recipient_name, phone, detail)`（与 `CreateAddress` 40900 谓词一致）；
  不满足即跳过 → 重跑新增 0 行。
- `is_default = true` 当且仅当该用户此前 0 条地址（候选定义已保证），不修改既有行。

### D4 写入闸门（双闸门 + production 额外开关）

`--apply` 必须同时满足：

1. `OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1`（Owner 明确授权标记，缺失 → exit 3 + `GATE_UNAUTHORIZED_APPLY=1`）；
2. `--confirm-candidates N` 与同一连接内实测的候选用户数**严格相等**（不等 → exit 3 + `GATE_CONFIRM_MISMATCH=1`）；
3. `--env production` 还需要 `--allow-production`（否则 exit 3 + `GATE_PRODUCTION_REQUIRES_ALLOW=1`）。

任一不满足：`DB_WRITES=0`、库不变（不得静默跳过，也不得部分写入）。

### D5 事务、审计与回滚

单事务：`INSERT ... RETURNING id` → 同一事务内为每个成功插入写
`audit_logs(action='registration_address_backfill', resource_type='user_address', resource_id=<address id>, details={"batch_id","session_id","source":"registration_session_backfill"})`。
apply 输出 `BATCH_ID=<uuid>`；`--rollback-sql <uuid>` 反查审计删除对应行。SQL 任一步失败 → 整体 `ROLLBACK`、exit 4，禁止半写。

### D6 失败与自检语义

- 盘点模式：任何写语句进入只读事务即被 PG 拒绝 → 自检 `READONLY_SQL=1`（`--sql inventory` 同时断言输出不含 `INSERT INTO`）。
- 脱敏自检：样本 phone 仅前 3 位 + `****`，name 首字 + `**`；产物中不得出现 11 位连续数字 → `RAW_PHONE_LEAK` 必须为 0。
- 连接/参数缺失 → exit 2 并打印 `MISSING_ENV=<NAME>`；库不可达 → exit 2（禁止伪造空盘点）。

### D7 三环境解析（项目口径，非本机路径）

| `--env` | 解析 | 库 |
|---------|------|----|
| `dev` | 本机 libpq（`PGHOST/PGPORT/PGUSER/PGPASSWORD/PGDATABASE`，缺省读 `backend/.env` 的 `POSTGRES_USER/POSTGRES_PASSWORD/TUNELOOP_DB`） | `tuneloop_debug` |
| `prerelease` | `ssh ${OPENCODE_OPS_SSH_HOST:-cadenza}` + `docker exec -i $(docker ps -qf name=tuneloop-postgres) psql -U tuneloop_user` | `tuneloop_pre_snapshot` |
| `production` | 同上 | `tuneloop` |

容器名运行时发现，不写死容器 ID；ssh 目标可用 `OPENCODE_OPS_SSH_HOST` 覆盖。

### D8 真实环境写入不在本单执行

红线：AI 不得对 dev/预生产/生产库执行 `--apply`（对齐 #2624 D7）。本单证据全部在**一次性 PG**
（`127.0.0.1:15433`，#2341 口径）产生；预生产/生产回填 = `[Ops-Followup of #3320]`（Owner 授权 + 运维执行 + before/after 回执）。
预生产/生产**只读盘点**在本单执行并留证据（R6–R8）。

### D9 悬空用户会话（`SKIPPED_NO_LOCAL_USER`）不自动修

不创建 `users` 影子行（会影响登录/权限/统计链路），只报告数量 + 抽样。Owner 若需要，另立 Issue（`Out of Scope`）。

### D10 口径唯一权威

`target_semantics`（唯一权威）= `backend/handlers/user_address.go`（必填集 / 去重键 / `is_default`），
#3313 D2–D4 只是同一权威的运行时落地。R5 parity 行同时解析 Go 源码与脚本 `--sql apply`，任一侧漂移 → token 变 0 → FAIL（触发计划修订，不改运行时）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 只读盘点分类与样本脱敏 | `scripts/backfill-registration-address.sh`、`scripts/tests/test_backfill_registration_address_3320.sh` | `--inventory`（一次性 PG fixture） | 9 类 session fixture：2 候选、1 重复用户、1 已有地址、1 无地址、1 地址不全、1 联系方式不全、1 悬空用户、1 未支付 | PostgreSQL 15（一次性 15433） | 候选 4 会话/3 用户、塌缩 1、各跳过类各 1、`DB_WRITES=0`、无明文手机号、样本 3 条 | R1 |
| R2 回填落库字段 / 回退 / 默认标记 / 审计 | `scripts/backfill-registration-address.sh` | `--apply`（一次性 PG） | 3 候选用户（其中 1 个 `${form.name}/phone` 为空走 users 回退）+ 1 个已有地址用户 | PostgreSQL 15 | 新增 3 行且字段与 form_data/回退一致、`is_default` 全 true、既有行不变、审计 3 行、`DB_WRITES=3` | R2 |
| R3 幂等重跑 | `scripts/backfill-registration-address.sh` | `--apply` 第二次（R2 之后同库） | 库内已有 4 行地址（3 回填 + 1 既有） | PostgreSQL 15 | 新增 0 行、总行数 4、默认 3、审计仍 3、`DB_WRITES=0` | R3 |
| R4 写入闸门与只读 SQL 形状 | `scripts/backfill-registration-address.sh`、`scripts/tests/test_backfill_registration_address_3320.sh` | 未授权 / confirm 不符 / production 未 `--allow-production` / `--assert-zero` 非零 / `--sql inventory` / `--rollback-sql` | fixture 库 | PostgreSQL 15 | 四类闸门全部 exit 3 且 `DB_WRITES=0`；只读 SQL 含 `default_transaction_read_only` 且无 `INSERT`；回滚 SQL 可生成 | R4 |
| R5 与 Go 权威口径一致 + 运维 runbook | `scripts/backfill-registration-address.sh`、`scripts/verify-3320.sh`、`docs/ops/registration-address-backfill.md` | 静态解析 + 文档 token | repo 静态 | repo | 必填集/去重键/`is_default` 规则与 `user_address.go` 一致；runbook 6 个操作标记齐全 | R5 |
| R6 dev 只读盘点回执 | `scripts/backfill-registration-address.sh` | `--inventory --env dev` | 真实 dev 库 | dev（PG 15） | `DB_WRITES=0`、`ENV=dev`、无明文手机号 | R6 |
| R7 预生产只读盘点回执 | `scripts/backfill-registration-address.sh` | `--inventory --env prerelease` | 真实预生产快照库 | prerelease（PG 16） | `DB_WRITES=0`、`ENV=prerelease`、无明文手机号 | R7 |
| R8 生产只读盘点 + 零候选断言 | `scripts/backfill-registration-address.sh` | `--inventory --assert-zero --env production` | 真实生产库 | production（PG 16） | `DB_WRITES=0`、`ZERO_CANDIDATES=1`、`ENV=production`、无明文手机号 | R8 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 盘点分类 | 一次性 PG：users u1..u6 + sessions sA/sB/sC1/sC2/sD/sE/sF/sG/sH（见 Files 中测试脚本 seed） | `--inventory`（默认只读） | `docs/evidence/3320/R1-inventory.txt` |
| R2 回填落库 | R1 fixture + `OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1 --confirm-candidates 3` | `--apply` | `docs/evidence/3320/R2-apply.txt` |
| R3 幂等重跑 | R2 完成后的同库快照 | `--apply --confirm-candidates 0` | `docs/evidence/3320/R3-idempotent.txt` |
| R4 闸门 | R1 fixture（未授权 / confirm=2 / production 无 allow / `--assert-zero`） | `--apply` / `--sql` / `--rollback-sql` | `docs/evidence/3320/R4-gates.txt` |
| R5 口径 parity + runbook | `backend/handlers/user_address.go`、`docs/ops/registration-address-backfill.md`、`--sql apply` 输出 | `verify-3320.sh r5` | `docs/evidence/3320/R5-parity-doc.txt` |
| R6 dev 盘点 | dev `tuneloop_debug` | `--inventory --env dev` | `docs/evidence/3320/R6-inventory-dev.txt` |
| R7 预生产盘点 | 预生产 `tuneloop_pre_snapshot` | `--inventory --env prerelease` | `docs/evidence/3320/R7-inventory-prerelease.txt` |
| R8 生产盘点 | 生产 `tuneloop` | `--inventory --assert-zero --env production` | `docs/evidence/3320/R8-inventory-production.txt` |

### Assertions

- headers: 每份产物首行 `# build=1.0.<short12> # commit=<40位> # dirty=<false>`；末行 `RESULT: PASS`（R1–R5 由 `verify_lib_finish` 输出）。
- token 精确值：见 `### Evidence Contract` 的「期望值」列（逐字）。
- 行数断言：R1 `INV_CANDIDATE_SESSIONS=4`、`INV_CANDIDATE_USERS=3`；R2 `APPLY_INSERTED=3`；R3 `RERUN_TOTAL_ADDR_ROWS=4`。
- 语言/文案：产物为英文 token + 中文样本摘要；样本 phone 形如 `139****`，name 形如 `张**`。
- 派生值：`COLLAPSED = (可回填会话数) - (可回填用户数)`；`APPLY_DEFAULT_TRUE = APPLY_INSERTED`（全部用户此前 0 行）。
- provenance：commit 必须等于本轮 fix commit；`dirty=false`（证据在 commit 之后生成）。
- negative：产物不得出现 11 位连续数字（`RAW_PHONE_LEAK=0`）；`--sql inventory` 不得出现 `INSERT INTO`；未授权 apply 不得产生任何 `DB_WRITES>0`；生产盘点不得出现任何写语句。

## Input Truth & Tool Preflight

- **Source of truth**：`information_schema`（三环境实测列表见「现状事实」）+ `backend/models/models.go`（表结构）+ `backend/handlers/user_address.go`（必填/去重/默认标记）+ `docs/evidence/3313/plan.md` D1–D6（运行时语义）。
- **差异核对**：`registration_sessions` 的 `local_user_id` 可悬空（prerelease 6 条）→ 必须显式分类，不得当成 0 行地址用户静默修；`iam_user_id` 类型为 uuid，比较需 `::text` 对 `users.iam_sub`。
- **损坏输入拒绝**：`form_data` 非 JSON 对象、`address` 非对象、字段非字符串 → 视为空（与 #3313 D2 一致），落 `SKIPPED_INCOMPLETE_*`，不得崩库；`--confirm-candidates` 为负/非数字 → exit 2。
- **工具预检**：`psql`（dev 本机 15.17；pre/prod 容器内 16.14）已实测可连；`docker ps -qf name=tuneloop-postgres` 在 cadenza 返回容器 ID（实测）；一次性 PG 测试固定 `127.0.0.1:15433`（`scripts/lib-2341-env.sh`）。
- **盲区**：`--env` 解析依赖 ssh/docker 可达（不可达 → exit 2 HOLD，不伪造 0）；容器名变化由运行时发现覆盖；样本只取前 `--limit`（默认 3），不用于统计（统计由全量 COUNT 得到）。

## Decision Lock

| # | 决策 | 口径 / 责任人 | 未锁定时的处理 |
|---|------|---------------|----------------|
| D1 | 工具形态 = psql 脚本（默认只读 + 双闸门 apply），不新增 Go 二进制/部署依赖 | architect 锁定 | — |
| D2 | 必填/去重/默认标记口径 = `backend/handlers/user_address.go`（`district` 可空） | architect 锁定（R5 parity 守护） | 漂移 → R5 FAIL，回 Architect 修订 |
| D3 | 每用户只回填 1 行（最新会话），已有地址用户一律跳过且不改写 | architect 锁定 | — |
| D4 | 写入需 `OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1` + `--confirm-candidates` 严格相等；production 另需 `--allow-production` | architect 锁定 | 缺失 → exit 3，库不变 |
| D5 | 悬空用户会话（`SKIPPED_NO_LOCAL_USER`）不建 `users` 行、不回填 | Owner（产品/身份决策）；**未锁定 → 只报告，不阻塞本单**（Out of Scope 另立） | 需要修复时另立 Issue |
| D6 | 真实环境 `--apply` 不在本单执行（红线 + Owner 授权 + 运维回执） | Owner（授权）+ ops（执行）；`[Ops-Followup of #3320]` 跟踪 | 未授权 → 仅交付脚本 + 盘点；回填留 follow-up |
| D7 | 三环境只读盘点在本单执行并留证；不可达即 HOLD（exit 2），不得输出伪造 0 | dev/ops | 不可达 → 基础设施阻断，不改状态 |
| D8 | 脱敏：phone 前 3 位 + `****`；name 首字 + `**`；产物零 11 位数字 | architect 锁定 | 泄漏 → `RAW_PHONE_LEAK=1` → FAIL |
| D9 | checks selector 未识别 tag（`data-repair`/`scripts`/`postgres`/`ops`）→ 按本计划内联规则执行，不打开未选模块（`SKIP:CHECK_NOT_SELECTED`） | architect 锁定 | — |
| D10 | 语义权威标记 = `target_semantics`（`user_address.go`），不涉及历史基线迁移 | architect 锁定 | — |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3320/R1-inventory.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3320/R2-apply.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3320/R3-idempotent.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3320/R4-gates.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3320/R5-parity-doc.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3320/R6-inventory-dev.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3320/R7-inventory-prerelease.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3320/R8-inventory-production.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

每份产物末行为 `RESULT: PASS`（R1–R5 由 `verify_lib_finish` 对账后输出；R6–R8 由脚本在盘点成功后输出）。
首行由 `verify_lib_provenance` / 脚本 provenance 生成，`build`/`commit`/`dirty` 与 `docs/evidence/3320/evidence.json` 一致。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Out of Scope

- **预生产 / 生产库的实际回填执行**（`--apply`）：红线禁止 AI 写入；由 Owner 授权后运维执行，`[Ops-Followup of #3320]` 跟踪（before/after 回执 + `GET /api/user/addresses` 抽查）。
- **为 `SKIPPED_NO_LOCAL_USER` 会话创建 `users` 影子行**：身份/权限决策，需要时另立 Issue。
- **地址层级错位修正**（如 `city=徐汇区`、`district` 为空）：不在本单范围，回填按原值落库。
- **修改运行时注册路径 / api.md 语义**：属 #3313（`completeRegistrationFromSession` 内落库）。
- **表结构 / 索引 / 迁移变更**：零 migration，零 schema 变更。
- **H5 / weapp 前端改动**：本单仅数据修复，不产生跨端行为差异（#3313 已登记 A25）。
- **全量 `go test ./...` / `npm run build` / `build:weapp` 作为合同行**：无 Go/前端实现改动；本单合同全部是 shell + 一次性 PG。
- **dev/预生产/生产之外的第四套环境**：不新增环境解析分支。

## Dependencies

无。上游语义（历史遗留的运行时修复）见 `docs/evidence/3313/plan.md`，本单不修改运行时路径、不与其并发改同一文件；
口径以 `backend/handlers/user_address.go` 为唯一权威，由 R5 parity 行守护，不构成代码依赖。

### Workload

- Size: M
- Basis: 4 个新增文件（1 个 psql 工具脚本 / 1 个一次性 PG 测试 / 1 个 evidence runner / 1 个 ops runbook）+ 8 行证据产物 + plan/evidence.json/pre-ready 报告；零 Go 代码、零 migration、零部署；3 次只读环境盘点 + 1 次一次性 PG 全链路。
- Confidence: high

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3320.sh r1 > docs/evidence/3320/R1-inventory.txt` | `docs/evidence/3320/R1-inventory.txt` | exit 0 且 token 全为期望值 | INV_CANDIDATE_SESSIONS=4 INV_CANDIDATE_USERS=3 INV_COLLAPSED=1 INV_SKIPPED_HAS_ADDRESS=1 INV_SKIPPED_NO_ADDRESS=1 INV_SKIPPED_INCOMPLETE_ADDRESS=1 INV_SKIPPED_INCOMPLETE_CONTACT=1 INV_SKIPPED_NO_LOCAL_USER=1 INV_NOT_COMPLETED=1 INV_DB_WRITES=0 INV_RAW_PHONE_LEAK=0 INV_SAMPLE_ROWS=3 | 把已有地址用户计入候选、把悬空用户当候选、样本输出完整手机号 → 对应 token 变为 0 或 1 等非期望值 | dev |
| R2 | `bash scripts/verify-3320.sh r2 > docs/evidence/3320/R2-apply.txt` | `docs/evidence/3320/R2-apply.txt` | exit 0 且 token 全为期望值 | APPLY_INSERTED=3 APPLY_DEFAULT_TRUE=3 APPLY_FIELDS_MATCH=3 APPLY_EXISTING_UNCHANGED=1 APPLY_AUDIT_ROWS=3 APPLY_BATCH_ID_PRESENT=1 APPLY_DB_WRITES=3 | `is_default` 恒 false → APPLY_DEFAULT_TRUE=0；未按会话最新一条收敛 → APPLY_INSERTED 变 4；不写审计 → APPLY_AUDIT_ROWS=0 | dev |
| R3 | `bash scripts/verify-3320.sh r3 > docs/evidence/3320/R3-idempotent.txt` | `docs/evidence/3320/R3-idempotent.txt` | exit 0 且 token 全为期望值 | RERUN_INSERTED=0 RERUN_TOTAL_ADDR_ROWS=4 RERUN_DEFAULT_COUNT=3 RERUN_AUDIT_ROWS=3 RERUN_DB_WRITES=0 | 去掉去重 `NOT EXISTS` → RERUN_INSERTED=3；重跑改写既有行 → RERUN_TOTAL_ADDR_ROWS 变 7 | dev |
| R4 | `bash scripts/verify-3320.sh r4 > docs/evidence/3320/R4-gates.txt` | `docs/evidence/3320/R4-gates.txt` | exit 0 且 token 全为期望值 | GATE_UNAUTHORIZED_APPLY=1 GATE_CONFIRM_MISMATCH=1 GATE_PRODUCTION_REQUIRES_ALLOW=1 GATE_ASSERT_ZERO_FAILS=1 READONLY_SQL=1 SQL_HAS_ROLLBACK=1 GATE_DB_WRITES=0 | 闸门缺失 → 未授权仍写入（GATE_DB_WRITES>0）；只读 SQL 含 `INSERT INTO` → READONLY_SQL=0 | dev |
| R5 | `bash scripts/verify-3320.sh r5 > docs/evidence/3320/R5-parity-doc.txt` | `docs/evidence/3320/R5-parity-doc.txt` | exit 0 且 token 全为期望值 | PARITY_REQUIRED_SET=1 PARITY_DEDUPE_KEY=1 PARITY_DEFAULT_RULE=1 OPS_DOC_TOKENS=6 | 脚本必填集含 `district` 或缺 `province` → PARITY_REQUIRED_SET=0；去重键少 `phone` → PARITY_DEDUPE_KEY=0；runbook 缺 Owner 授权/回滚/三环境命令 → OPS_DOC_TOKENS 小于 6 | dev |
| R6 | `bash scripts/backfill-registration-address.sh --inventory --env dev > docs/evidence/3320/R6-inventory-dev.txt` | `docs/evidence/3320/R6-inventory-dev.txt` | exit 0 且 token 全为期望值 | ENV=dev DB_WRITES=0 RAW_PHONE_LEAK=0 | 盘点路径有写语句 → DB_WRITES>0；样本未脱敏 → RAW_PHONE_LEAK=1 | ops |
| R7 | `bash scripts/backfill-registration-address.sh --inventory --env prerelease > docs/evidence/3320/R7-inventory-prerelease.txt` | `docs/evidence/3320/R7-inventory-prerelease.txt` | exit 0 且 token 全为期望值 | ENV=prerelease DB_WRITES=0 RAW_PHONE_LEAK=0 | 连到 `tuneloop_pre`（废弃库）→ ENV 正确但计数与 `tuneloop_pre_snapshot` 不一致；写入 → DB_WRITES>0 | ops |
| R8 | `bash scripts/backfill-registration-address.sh --inventory --assert-zero --env production > docs/evidence/3320/R8-inventory-production.txt` | `docs/evidence/3320/R8-inventory-production.txt` | exit 0 且 token 全为期望值 | ENV=production DB_WRITES=0 ZERO_CANDIDATES=1 RAW_PHONE_LEAK=0 | 生产出现可回填候选（数据变化）→ `--assert-zero` exit 3、ZERO_CANDIDATES=0；写入 → DB_WRITES>0 | ops |

证据生成顺序：`r1 → r2 → r3 → r4 → r5` 后生成 R6/R7/R8；随后按同一顺序再跑一遍（首轮兄弟产物未落盘时 `verify_lib_finish` 对账 FAIL 属预期，次轮全绿）。

### Files（变更文件清单）

- `scripts/backfill-registration-address.sh`
- `scripts/tests/test_backfill_registration_address_3320.sh`
- `scripts/verify-3320.sh`
- `docs/ops/registration-address-backfill.md`
- `docs/evidence/3320/plan.md`
- `docs/evidence/3320/evidence.json`
- `docs/evidence/3320/pre-ready-3320.json`
- `docs/evidence/3320/R1-inventory.txt`
- `docs/evidence/3320/R2-apply.txt`
- `docs/evidence/3320/R3-idempotent.txt`
- `docs/evidence/3320/R4-gates.txt`
- `docs/evidence/3320/R5-parity-doc.txt`
- `docs/evidence/3320/R6-inventory-dev.txt`
- `docs/evidence/3320/R7-inventory-prerelease.txt`
- `docs/evidence/3320/R8-inventory-production.txt`

*Model: DeepSeek V4.1 Flash 1017*


