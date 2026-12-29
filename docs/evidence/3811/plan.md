## Accepted Plan (Rev 2)

Issue: #3811 — [Data][Preprod] 清理 QA-3052-1206 误挂 linwx1978@163.com 的 merchant_members 与 IAM ADMIN 关系（需 Owner 授权）
Checks-Index: v1

Tags: bug, size:M, data-cleanup, ops

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,size:M" --files "scripts/audit-cleanup-3811.sh,docs/ops/cleanup-3811-preprod.md,scripts/verify-3811.sh" --list`
> 输出 `WARN:CHECK_UNKNOWN_TAG size:M`（非语义标签），实际读取：`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`contract-check.md`；未选模块不打开。
> Rev 2 修订：仅修复 plan_gap（R1 token 前缀冲突），`FIX_PRE_LOCAL` 重命名为 `FIX_PRE_LOCAL_TARGET`；无设计/范围变更。

## 背景与输入真值（只读证据来自 Issue 正文）

预生产验收期间（2026-12-29 23:10 CST），系统管理员在商户 **QA-3052-1206** 添加管理员时，受 #3808 等缺陷影响，误写入了两条跨商户关系。本单只做**这两条精确记录的清理准备（只读审计 + 授权门 runbook）**，不修改任何根因代码，也不由 AI 在自动化流水线中执行写库。

固定口径（唯一权威，来自 Issue 正文的只读实测）：

| 对象 | 字段 | 值 |
|------|------|----|
| 目标商户 | `merchant_id` / `org_id` | `03bbbf3f-1670-4a27-9952-434e67337d69` / `435f0c60-25d5-4428-af43-af97c5b15c13` |
| 目标账号 | 本地 `users.id` / `iam_sub` / email | `3332ac1f-0f8d-4a38-87f3-7ae695833010` / `22bfb6d9-9365-46bd-9660-c036f229ce0e` / `linwx1978@163.com` |
| 误写本地行 | `tuneloop_pre_snapshot.merchant_members` | id `874c1c6a-238f-426e-96ac-ce62a47b7a00`，merchant_id `03bbbf3f-…`，tenant_id `435f0c60-…`，user_id `22bfb6d9-…`（IAM sub），role `merchant_admin`，status `active`，created_at `2026-12-29 15:10:12 UTC` |
| 误写 IAM 行 | `beaconiam_pre_snapshot.user_org_relations` | id `49b75fed-0484-421a-845e-52ae5185a798`，user_id `22bfb6d9-…`，org_id `435f0c60-…`，role `ADMIN`，functional_roles 空，is_active=true，created_at `2026-12-29 15:10:12 UTC` |
| 不得影响 | 卡丹萨账号与关系 | 本地 `users.id=3332ac1f-…` 保持完整；IAM 该账号其余 5 条 `user_org_relations` 数量/内容不变 |

### 现状事实与安全边界

| # | 事实 | 证据 |
|---|------|------|
| 1 | 预生产数据库固定为 `tuneloop_pre_snapshot` + `beaconiam_pre_snapshot`（不是 `tuneloop_pre` / `beaconiam_pre`） | `AGENTS.md` 预生产快照库说明；Issue 正文 |
| 2 | 写操作必须 Owner 明确授权后执行；未授权保持只读 | Issue 正文「安全要求」；`AGENTS.md` 红线禁令 |
| 3 | AI 在自动化流水线中不执行预生产/生产数据写入（只读巡检与 runbook 可交付） | `AGENTS.md` 红线；`docs/ops/repair-3656-163-account-fix.md` 同口径；`docs/ops/registration-address-backfill.md` 双闸门 |
| 4 | 清理必须在事务内只按精确 id + 复合谓词删除 1 行；禁止宽条件或顺手修改其他关系 | Issue 正文「安全要求」 |
| 5 | 关联根因修复另见 #3808（后端 new_users 冲突绑定）、#3809（前端重复提交未阻断）、#3810（管理员创建权限倒置），本单不改代码 | Issue 正文「关联」 |

## 变更设计（实现前锁定）

### D1 只读审计脚本（fixture + live 双模式，默认绝不写库）

新增 `scripts/audit-cleanup-3811.sh`：

- `--fixture FILE`：离线读取管道分隔状态文件（`LOCAL|id|merchant_id|tenant_id|user_id|role|status`、`IAM|id|user_id|org_id|role|functional_roles|is_active`、`USER|id|iam_sub|email|status`），用于确定性验证判定逻辑；不连接数据库、不写任何文件以外状态。
- `--live`：经 `ssh ${OPENCODE_OPS_SSH_HOST:-cadenza}` 在运行中的 Postgres 容器内执行只读查询（`docker ps -qf name=tuneloop-postgres | head -1`，`psql -U tuneloop_user -d tuneloop_pre_snapshot` / `psql -U beaconiam_user -d beaconiam_pre_snapshot`），每条会话先 `SET default_transaction_read_only = on;`，只含 `SELECT`；输出行与 fixture 同构并解析。
- `--expect-clean`：断言清理后状态：两个目标 id 行均为 0，`merchant_members`/`user_org_relations` 中 QA-3052-1206 + `linwx1978` 的残余行均为 0，本地目标 `users` 行仍存在且 `iam_sub` 匹配；任一不满足 `RESULT: FAIL` 且 exit 1。
- 任意模式输出机器 token（供合同对账）：
  `AUDIT_MODE=fixture|live`、`AUDIT_TARGET_LOCAL_ROWS`、`AUDIT_TARGET_LOCAL_MATCH`、`AUDIT_TARGET_IAM_ROWS`、`AUDIT_TARGET_IAM_MATCH`、`AUDIT_LOCAL_QA_ROWS`、`AUDIT_IAM_QA_ROWS`、`AUDIT_EXTRA_QA_ROWS`、`AUDIT_LOCAL_USER_MATCH`、`AUDIT_IAM_OTHER_REL_ROWS`、`AUDIT_DB_WRITES=0`、`RESULT: PASS|FAIL`。
- 脚本静态保证：不包含任何写 SQL 关键字（无 DELETE/INSERT/UPDATE），live 查询字符串固定含只读会话设置；结构化异常（多余 QA 行、本地用户缺失、fixture 缺失）一律非 0，禁止静默 PASS。
- 参数错误/文件缺失 exit 2；不伪造 0。

### D2 清理 runbook（授权门 + 精确 SQL + 回执模板）

新增 `docs/ops/cleanup-3811-preprod.md`，必须包含：

1. **授权门**：任何写操作（DELETE/UPDATE）前必须先取得 Owner 在 Issue #3811 的明确书面授权评论；执行前设置 `OWNER_APPROVED_CLEANUP_3811=1` 作为显式确认标记（同 #3320 双闸门口径）；缺授权只允许执行只读审计，不得执行 DELETE。
2. **清理前只读快照**：本地 `merchant_members` 目标行选择全部列；本地 `users.id=3332ac1f-…` 行；IAM 目标 `user_org_relations.id=49b75fed-…` 行；IAM 该 `user_id` 全部关系（用于计数 5 条其他关系）；并以 `\copy` 或 SELECT 输出备份原始行。
3. **事务内精确删除**：
   - 本地（`tuneloop_pre_snapshot`，用户 `tuneloop_user`）：
     `BEGIN;` → 复核目标行存在且字段匹配（count=1，否则 `ROLLBACK;`）→
     `DELETE FROM merchant_members WHERE id = '874c1c6a-238f-426e-96ac-ce62a47b7a00' AND merchant_id = '03bbbf3f-1670-4a27-9952-434e67337d69' AND tenant_id = '435f0c60-25d5-4428-af43-af97c5b15c13' AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e' AND role = 'merchant_admin' AND status = 'active';`
     → 影响行数必须为 1（`DELETE 1`；否则 `ROLLBACK;`）→ `COMMIT;`。
   - IAM（`beaconiam_pre_snapshot`，用户 `beaconiam_user`）：
     `BEGIN;` → 复核目标行存在且字段匹配（count=1，否则 `ROLLBACK;`）→
     `DELETE FROM user_org_relations WHERE id = '49b75fed-0484-421a-845e-52ae5185a798' AND user_id = '22bfb6d9-9365-46bd-9660-c036f229ce0e' AND org_id = '435f0c60-25d5-4428-af43-af97c5b15c13' AND lower(role) = 'admin' AND is_active = true;`
     → 影响行数必须为 1（`DELETE 1`；否则 `ROLLBACK;`）→ `COMMIT;`。
   - 不允许省略 `id` 或扩大谓词；不允许改动其他 `user_org_relations` / `merchant_members` / `users` 行。
4. **清理后核对 SQL**：本地目标行不存在且不存在其他 QA-3052-1206 + `linwx1978` 的 `merchant_members` 行；IAM 目标 id 行不存在、该 `org_id` + `user_id` 关系为 0、其余 5 条 `user_org_relations` 数量与内容不变；本地 `users.id=3332ac1f-…` 行完整未改。
5. **回滚 SQL 说明**：依据清理前完整行备份给出 `INSERT INTO` 还原模板（两库各一条），并说明只能按备份原值恢复、不得重建额外关系。
6. **UI 核对**：系统管理员/商户管理员登录预生产 PC 界面确认 QA-3052-1206 成员列表无 `linwx1978@163.com`。
7. **回执要求**：在 Issue 评论贴出：授权引用（评论链接/引用）、执行时间与命令、前后 SELECT 结果、影响行数（两条各 1 且总计 2）、清理后核对结果（含 UI 核对与其余 5 条关系不变）。
8. **执行入口**：给出 `bash scripts/audit-cleanup-3811.sh --live --expect-clean` 作为清理后机器复核命令，以及清理前只读审计命令 `bash scripts/audit-cleanup-3811.sh --live`。

### D3 证据 runner

新增 `scripts/verify-3811.sh`：`r1`（fixture 正负例与只读保证）、`r2`（runbook 授权门/SQL 精确性/回执模板静态契约）、`r3`（预生产 live 只读审计）。source `scripts/verify-lib.sh`，首行 provenance、末行 `RESULT: PASS|FAIL`，token 由 `verify_lib_emit` 输出并与合同对账。

### D4 真实清理执行的边界（红线）

`/work` 与 `/review` 阶段**不得**执行两条 DELETE、不得在预生产库写入任何数据。真实清理只能在 Owner 明确授权后，由 Owner/Ops（或显式授权的操作流程）在验收阶段执行，并按 D2 回执；本单交付的代码与证据仅覆盖只读审计、runbook 契约与离线 fixture。验收阶段在 `/confirm` 前核对授权引用、前后 SELECT、影响行数与 UI 核对回执；未完成清理不得 `confirm pass`。

### D5 范围唯一权威

- 目标 id、库名、字段值唯一权威 = Issue 正文与 D1/D2 列表；脚本常量与 runbook 必须逐字一致（R2 静态断言，任一侧漂移 → R2 FAIL）。
- 清理范围唯一 = 两条精确 id；Out of Scope 中列出的根因修复与生产库不纳入。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 只读审计脚本 fixture 正负例与只读保证 | `scripts/audit-cleanup-3811.sh`、`scripts/verify-3811.sh` | `bash scripts/verify-3811.sh r1`（离线 fixture：预清理/已清理/多余行/缺本地用户） | fixture 文件，无真实 DB 写入 | bash（Linux） | 预清理：本地目标 1 匹配 1、IAM 目标 1 匹配 1、其他关系 5、本地用户 1，`--expect-clean` 必失败；已清理：目标 0、残余 0、`--expect-clean` 通过；多余 QA 行被检测为异常；缺本地用户失败；脚本含写 SQL 关键字为 0、`AUDIT_DB_WRITES=0` | R1 `docs/evidence/3811/R1-audit-fixture.txt` |
| R2 清理 runbook 授权门与精确 SQL 契约 | `docs/ops/cleanup-3811-preprod.md`、`scripts/verify-3811.sh` | `bash scripts/verify-3811.sh r2`（文档 token + DELETE guardrail） | 静态文档 + 脚本 | repo 文档 | 授权门、两个正确库名、两条精确 id DELETE（含全部复合谓词）、事务 BEGIN/COMMIT、影响行数=1、前后 SELECT、回滚、回执字段、UI 核对齐全；所有 DELETE 行均带目标 id，无宽删除 | R2 `docs/evidence/3811/R2-runbook-contract.txt` |
| R3 预生产只读审计（真实库） | `scripts/audit-cleanup-3811.sh` | `bash scripts/verify-3811.sh r3`（ssh cadenza 只读会话） | 预生产 `tuneloop_pre_snapshot` + `beaconiam_pre_snapshot` | prerelease | 只读会话 `SET default_transaction_read_only = on`、脚本写 SQL 关键字为 0、`AUDIT_DB_WRITES=0`、`AUDIT_EXTRA_QA_ROWS=0`、本地目标用户存在 1、审计 exit 0，输出前后可核对计数 | R3 `docs/evidence/3811/R3-precheck-live.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 只读审计 fixture | 预清理 fixture：LOCAL 目标行 1 + IAM 目标行 1 + 其他 IAM 关系 5 + USER 目标用户 1；已清理 fixture：目标 0 + 其他关系 5 + 用户 1；多余 QA fixture：额外 QA 行 1 且目标行 0；缺用户 fixture：USER 0 | `bash scripts/audit-cleanup-3811.sh --fixture FILE [--expect-clean]` 经 `bash scripts/verify-3811.sh r1` | `docs/evidence/3811/R1-audit-fixture.txt` |
| R2 runbook 契约 | `docs/ops/cleanup-3811-preprod.md` + 脚本常量 | `bash scripts/verify-3811.sh r2` | `docs/evidence/3811/R2-runbook-contract.txt` |
| R3 预生产只读审计 | 真实预生产快照库 | `bash scripts/audit-cleanup-3811.sh --live` 经 `bash scripts/verify-3811.sh r3` | `docs/evidence/3811/R3-precheck-live.txt` |

### Assertions

- headers: 每份产物首行 `# build=1.0.<short12> # commit=<40位> # dirty=false`；末行 `RESULT: PASS`。
- token 精确值：见 `### Evidence Contract` 的「期望值」列（逐字）。
- R1：`FIX_PRE_LOCAL_TARGET=1`、`FIX_PRE_IAM=1`、`FIX_PRE_OTHER_REL=5`、`FIX_PRE_LOCAL_USER=1`、`FIX_PRE_EXPECT_CLEAN_EXIT=1`（脏状态 `--expect-clean` 必须非 0）；`FIX_CLEAN_LOCAL=0`、`FIX_CLEAN_IAM=0`、`FIX_CLEAN_EXTRA=0`、`FIX_CLEAN_EXPECT_CLEAN_EXIT=0`；`FIX_EXTRA_DETECTED=1`、`FIX_MISSING_USER_FAIL=1`、`FIX_SCRIPT_WRITE_SQL=0`、`FIX_DB_WRITES=0`。
- R2：`DOC_AUTH_GATE=1`（含 `OWNER_APPROVED_CLEANUP_3811=1` 与 Owner 明确授权要求）、`DOC_LOCAL_DB=1`、`DOC_IAM_DB=1`、`DOC_LOCAL_SQL_PRECISE=1`、`DOC_IAM_SQL_PRECISE=1`、`DOC_LOCAL_TX=1`、`DOC_IAM_TX=1`、`DOC_PRE_POST_SELECT=1`、`DOC_ROLLBACK=1`、`DOC_RECEIPT=1`、`DOC_UI_CHECK=1`、`DOC_BROAD_DELETE=0`；负例：任一缺失 token 变 0，宽 DELETE 行使 `DOC_BROAD_DELETE>=1`。
- R3：`LIVE_MODE=1`、`LIVE_READONLY_SQL=1`、`LIVE_DB_WRITES=0`、`LIVE_EXTRA_QA_ROWS=0`、`LIVE_TARGET_LOCAL_USER=1`、`LIVE_AUDIT_EXIT=0`；负例：任何写 SQL 或非只读会话使 `LIVE_READONLY_SQL=0`/`LIVE_DB_WRITES>0`；ssh/psql 不可达时 `LIVE_AUDIT_EXIT!=0` 判红，不得伪造 0。
- provenance：commit 必须等于本轮 fix commit；`dirty=false`（产物在 commit 之后生成）。
- negative：产物不得出现真实密码/token；不得出现跨越目标 id 的 DELETE 语句；不得把 `tuneloop_pre` 当作预生产库名。

## Input Truth & Tool Preflight

- **Source of truth**：Issue #3811 正文的只读实测（商户/账号/两条目标 id 与字段）；`AGENTS.md` 预生产快照库名与数据库写入红线；`docs/ops/repair-3656-163-account-fix.md` 的 AI 不写预生产口径。
- **差异核对**：Issue 正文给出的本地 `users.id` 与 `merchant_members.user_id` 语义不同（后者写入 IAM sub）——脚本与 runbook 明确区分：本地 `users.id=3332ac1f-…`，`iam_sub=user_id=22bfb6d9-…`；不得互相替换。
- **损坏输入拒绝**：fixture 缺列/未知前缀/空文件 → exit 2；`--live` 依赖 ssh/容器/psql 不可达 → exit 2 并判红，禁止输出伪 0；`--expect-clean` 下任何目标行/残余行/缺用户 → exit 1。
- **工具预检**：只读查询仅用 `psql -X -q -A -t -F '|' -v ON_ERROR_STOP=1` + `SET default_transaction_read_only = on`；容器名运行时发现，不写死容器 ID；`OPENCODE_OPS_SSH_HOST` 可覆盖 ssh 目标。验证脚本用 bash + grep + fixture，不依赖 Go/Node/构建工具。
- **盲区**：离线 fixture 不能替代真实库只读实测（由 R3 真实只读审计覆盖）与 Owner 授权后的真实清理（由验收阶段人工回执覆盖）；UI 核对必须在验收阶段真实登录预生产完成，不能用静态断言替代。

## Decision Lock

| # | 决策 | 口径 / 责任人 | 未锁定时的处理 |
|---|------|---------------|----------------|
| D1 | 工具形态 = 只读审计脚本（fixture + live） + ops runbook + verify runner，不新增 Go 二进制/迁移 | architect 锁定 | — |
| D2 | 目标范围唯一 = 两条精确 id；禁止宽条件、禁止顺手修改其他关系/用户行 | architect 锁定（R2 静态断言） | 出现宽 DELETE → R2 FAIL |
| D3 | 写操作必须在 Owner 明确书面授权后执行（`OWNER_APPROVED_CLEANUP_3811=1` 仅为执行侧确认，不替代 Issue 授权评论） | Owner（授权）+ ops/执行人 | 未授权 → 仅只读审计，不得 DELETE |
| D4 | AI 流水线（work/review）不得执行预生产写操作；真实清理在验收阶段由 Owner/Ops 执行并回执 | architect 锁定（同 #3656/#3320 红线口径） | 在流水线写库 → 红线违规 |
| D5 | 预生产库名固定 `tuneloop_pre_snapshot` / `beaconiam_pre_snapshot` | architect 锁定 | 使用 `tuneloop_pre`/`beaconiam_pre` → R2/R3 FAIL |
| D6 | 根因修复不由本单承载（#3808 / #3809 / #3810 另行处理） | Owner / architect | 本单仅清理数据，不加代码修复 |
| D7 | selector 报告 `WARN:CHECK_UNKNOWN_TAG size:M`：按本计划内联规则执行，不打开未选模块（`SKIP:CHECK_NOT_SELECTED`） | architect 锁定 | — |
| D8 | 用户/权限数据以 IAM 与本地缓存关系核对；清理只删误写两条，不改本地 `users` 行 | architect 锁定 | 发现本地用户行也异常 → 停止并在 Issue 请求 Owner 裁定 |
| D9 | 语义权威 = Issue 正文的 `target_semantics`（精确目标记录），不涉及历史基线迁移 | architect 锁定 | — |

## Out of Scope

- **根因代码修复**：#3808（后端 AddMember 冲突绑定）、#3809（PC 重复提交阻断）、#3810（管理员创建权限口径）由各自 Issue 处理，本单不修改任何 Go/JS 代码。
- **AI 在流水线中执行真实 DELETE**：`/work`、`/review` 不写预生产库（红线）；真实清理只能在 Owner 明确授权后由 Owner/Ops 执行并贴回执，属于验收阶段人工动作。
- **生产库（production）**：本单只针对预生产 `tuneloop_pre_snapshot` + `beaconiam_pre_snapshot`，不连接生产库。
- **其他账号/商户/关系的清理**：不删除 `linwx1978` 在卡丹萨的 5 条其他 IAM 关系，不修改本地 `users.id=3332ac1f-…` 行，不修改其他 QA-3052-1206 成员行。
- **表结构/迁移/API/前端改动**：零 migration、零 API 契约变更、零 UI 代码改动；UI 核对仅为验收人工步骤。
- **宽条件批处理工具或通用清理框架**：本单只服务两条精确记录，不抽象通用清理脚本。
- **全量 `go test ./...` / `npm run build` / `build:weapp` 合同行**：无 Go/前端实现改动。

## Dependencies

无。

### Workload

- Size: M
- Basis: 3 个交付文件（只读审计脚本 / ops runbook / evidence runner）+ 3 行证据产物 + plan/evidence.json/pre-ready 报告；无 Go/前端代码、无 migration、无新 API；1 次真实库只读审计 + 离线 fixture。
- Confidence: high（判定逻辑与 SQL 形状可确定性验证；唯一外部动作真实 DELETE 在 Owner 授权后的验收人工阶段）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3811/R1-audit-fixture.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3811/R2-runbook-contract.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3811/R3-precheck-live.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3811.sh r1 > docs/evidence/3811/R1-audit-fixture.txt` | `docs/evidence/3811/R1-audit-fixture.txt` | exit 0 且契约 token 全部等于期望值 | FIX_PRE_LOCAL_TARGET=1 FIX_PRE_IAM=1 FIX_PRE_OTHER_REL=5 FIX_PRE_LOCAL_USER=1 FIX_PRE_EXPECT_CLEAN_EXIT=1 FIX_CLEAN_LOCAL=0 FIX_CLEAN_IAM=0 FIX_CLEAN_EXTRA=0 FIX_CLEAN_EXPECT_CLEAN_EXIT=0 FIX_EXTRA_DETECTED=1 FIX_MISSING_USER_FAIL=1 FIX_SCRIPT_WRITE_SQL=0 FIX_DB_WRITES=0 R1_CMD_EXIT=0 | 预清理 fixture 被 `--expect-clean` 放行 → FIX_PRE_EXPECT_CLEAN_EXIT=0；多余 QA 行未检测 → FIX_EXTRA_DETECTED=0；脚本含 DELETE/UPDATE/INSERT 关键字 → FIX_SCRIPT_WRITE_SQL>0；缺本地用户仍 PASS → FIX_MISSING_USER_FAIL=0 | dev |
| R2 | `bash scripts/verify-3811.sh r2 > docs/evidence/3811/R2-runbook-contract.txt` | `docs/evidence/3811/R2-runbook-contract.txt` | exit 0 且契约 token 全部等于期望值 | DOC_AUTH_GATE=1 DOC_LOCAL_DB=1 DOC_IAM_DB=1 DOC_LOCAL_SQL_PRECISE=1 DOC_IAM_SQL_PRECISE=1 DOC_LOCAL_TX=1 DOC_IAM_TX=1 DOC_PRE_POST_SELECT=1 DOC_ROLLBACK=1 DOC_RECEIPT=1 DOC_UI_CHECK=1 DOC_BROAD_DELETE=0 R2_CMD_EXIT=0 | runbook 缺授权门/OWNER_APPROVED 标记 → DOC_AUTH_GATE=0；DELETE 缺 id 或放宽谓词 → DOC_LOCAL_SQL_PRECISE/DOC_IAM_SQL_PRECISE=0；出现宽 DELETE 行 → DOC_BROAD_DELETE>=1；缺回执/UI 核对 → DOC_RECEIPT/DOC_UI_CHECK=0 | dev |
| R3 | `bash scripts/verify-3811.sh r3 > docs/evidence/3811/R3-precheck-live.txt` | `docs/evidence/3811/R3-precheck-live.txt` | exit 0 且契约 token 全部等于期望值 | LIVE_MODE=1 LIVE_READONLY_SQL=1 LIVE_DB_WRITES=0 LIVE_EXTRA_QA_ROWS=0 LIVE_TARGET_LOCAL_USER=1 LIVE_AUDIT_EXIT=0 R3_CMD_EXIT=0 | 使用非只读会话或脚本出现写 SQL → LIVE_READONLY_SQL=0；存在多余 QA 行或本地用户缺失 → LIVE_EXTRA_QA_ROWS>0 或 LIVE_TARGET_LOCAL_USER=0；ssh/psql 不可达伪造 0 → LIVE_AUDIT_EXIT!=0 | ops |

证据生成顺序：`r1 → r2 → r3`；随后按同一顺序再跑一遍（首轮兄弟产物未落盘时 `verify_lib_finish` 对账 FAIL 属预期，次轮全绿）。

### Files（变更文件清单）

- `scripts/audit-cleanup-3811.sh`
- `scripts/verify-3811.sh`
- `docs/ops/cleanup-3811-preprod.md`
- `docs/evidence/3811/plan.md`
- `docs/evidence/3811/evidence.json`
- `docs/evidence/3811/pre-ready-3811.json`
- `docs/evidence/3811/R1-audit-fixture.txt`
- `docs/evidence/3811/R2-runbook-contract.txt`
- `docs/evidence/3811/R3-precheck-live.txt`

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| 跨商户管理员误写入 QA-3052-1206 | 系统管理员在商户管理添加管理员，账号已存在 | AddMember new_users 对已存在 IAM 用户继续绑定，跨租户守卫失效且 user_id 写成 IAM sub | 无「已存在 IAM 用户跨商户添加」负例测试 | 商户成员新增/冲突绑定/邀请接受 | #3808 后端（另单） | #3808 回归测试；本单 R1/R3 只读审计识别目标记录 | #3808 守卫测试与跨租户负例 |
| IAM 多出 ADMIN 关系 | 同一次误操作 | 绑定顺序与权限校验缺失，IAM 写入未先校验本地归属 | 无 IAM 关系写入副作用断言 | AddMember/UpdateMemberRole/邀请绑定 | #3808 后端（另单） | 本单 R1/IAM 计数 + R3 只读审计 | #3808 IAM 一致性断言 |
| 前端重复提示后仍可提交 | 添加管理员检测到已注册账号 | 前端检测仅提示未阻断提交（#3809） | 无重复提交阻断测试 | 管理员创建/员工邀请表单 | #3809 前端（另单） | #3809 回归；本单不覆盖 UI 代码 | #3809 按钮禁用/校验回归 |
| 商户管理员权限口径倒置 | 商户管理员不能管理管理员，系统管理员反而可创建（#3810） | 权限判定与产品口径不一致 | 无角色×入口权限矩阵测试 | 商户管理员/系统管理员管理入口 | #3810（另单） | #3810 权限矩阵测试 | #3810 权限矩阵固化 |
| 宽条件清理误删同商户合法成员 | 清理时只用 merchant_id + user_id 而非精确 id | 清理脚本未限定唯一 id 与完整字段谓词 | 无「同商户+同用户其他行」负例 | 其他数据修复/批量清理脚本 | 本单 runbook + R2 静态断言 | R2 宽 DELETE 检查；R1 多余 QA 行检测 | 精确 id + 复合谓词 + 事务行数=1 |
| 误连废弃库 `tuneloop_pre` | 操作者手写库名 | 预生产快照库名与历史废弃库并存 | 无库名静态校验 | 所有预生产运维 SQL | 本单 runbook + R2/R3 | R2 `DOC_LOCAL_DB=1`/`DOC_IAM_DB=1`；R3 live 连接 `tuneloop_pre_snapshot` | 固定库名 + 只读审计连接断言 |
| 误删卡丹萨账号其他 5 条关系 | 用 user_id 宽删 IAM 关系 | 未限定关系 id 与 org_id + role | 无「其他关系数量保持不变」断言 | IAM 关系清理/账号停用 | 本单 runbook + R1 fixture | R1 `FIX_PRE_OTHER_REL=5`（清理前后其他关系计数保持 5）；R2 精确 id DELETE | 仅删目标 relation id + 其他关系计数核对 |
| 本地用户行被顺手修改或删除 | 清理时误改 `users` 卡丹萨行 | 把 IAM sub 与本地 users.id 混用 | 无本地用户完整性断言 | 账号清理/去重/合并 | 本单 runbook + R1/R3 | R1 `FIX_PRE_LOCAL_USER=1`/`FIX_MISSING_USER_FAIL=1`；R3 `LIVE_TARGET_LOCAL_USER=1` | 区分 local id 与 iam_sub，只读核对 users 行 |
| 未授权即写预生产库 | 操作者直接跑 DELETE | 授权门缺失或仅口头确认 | 无授权门负例 | 所有预生产/生产数据修复 | 本单 runbook + Decision Lock D3/D4 | R2 `DOC_AUTH_GATE=1`；无 `OWNER_APPROVED_CLEANUP_3811=1` 不得执行 | Owner 书面授权 + 显式确认标记 + 验收回执 |

*Model: DeepSeek V4.1 Flash 1214*


