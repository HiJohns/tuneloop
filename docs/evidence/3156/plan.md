## Accepted Plan (Rev 1)

Issue: #3156 — [Bug] 存量合并账户 IAM 关系未回溯：linwx1978 缺 merchant_staff（#522 修复仅对新合并生效）
Checks-Index: v1

Tags: bug, code:go, code:test, code:doc

### 0. 范围裁定（Architect）

Issue 的建议修复二选一里，**一次性质回溯命令**（建议 1）与 **扩展 `migrateMergedAccountLocal` 覆盖 IAM**（建议 2）**不是同一层**：

| 层 | 事实 | 归属 |
|---|---|---|
| ① IAM 关系回溯（`user_org_relations.role` / `functional_roles`） | 只有 IAM 侧能写；IAM 的 relation `role` / `functional-roles` 写端点都要求调用者是该 org 的 OWNER/ADMIN 用户（`org_handler.go:1624-1631`），CLIENT 服务身份必然 403（beaconiam#526），tuneloop 无法补偿 | **beaconiam（IAM 引擎 owner）** |
| ② 本地缓存镜像重放（`users.roles` 仍缺 `merchant_staff`） | 现有 `migrateMergedAccountLocal` 只在合并当时写镜像，存量账号无任何重放入口；IAM 修好后本地仍分叉 | **本单（tuneloop）** |

**决定**：采纳 Issue 建议 1，把「一次性质回溯命令」落在 beaconiam —— 已另立 **HiJohns/beaconiam#529**
（`status:todo`，输入为台账对 `from_iam`/`to_iam`、复用 #522 的 `mergeHigherRole` / `mergeUnionRoles`、
`--dry-run` / `--apply`、幂等、预生产回执）。**本单只交付 tuneloop 侧**，与 #2794 的裁定一致
（IAM 根因下沉到 beaconiam，应用层不做角色补偿）：

1. **本地镜像重放入口**：`tuneloop --replay-account-merge --from-iam-sub X --to-iam-sub Y [--dry-run]`
   —— 以 IAM 权威重放一次合并同步（复用 `syncMergedAccountLocal` → `migrateMergedAccountLocal`），
   输出 before/after（IAM 权威逐 org + 本地 `users.role/roles/status`；staff 行归属）；
   `--dry-run` 单事务全回滚；语义无变化时 `apply` 也回滚（`APPLY2_CHANGED=0`、零写入、不写第二条 `ACCOUNT_MERGE`）。
2. **台账导出口径 + 运维手册**（`docs/ops/user-cache-reconcile.md` 新增章节）：只读 SQL 导出
   `audit_logs` 的 `ACCOUNT_MERGE` 对（`details.from_iam_sub` / `to_iam_sub`，缺 `from_iam_sub` 时用
   `from_local → users.iam_sub` 兜底），作为 beaconiam#529 的 `--pairs-file` 输入；固定执行顺序
   「beaconiam#529 dry-run → apply → 本单 replay dry-run → apply → 只读复验」。
3. **证据 runner**：`scripts/verify-3156.sh`（R1–R5），全部走生产入口函数与一次性测试库。

**不做**：beaconiam 代码（另立 #529）、任何 IAM DB 直写、预生产写操作（部署侧，见 Decision Lock D6）。

### 1. 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 本地合并同步的唯一实现是 `syncMergedAccountLocal`（读 IAM 权威）→ `migrateMergedAccountLocal`；后者在事务内迁移三张 staff 表、`reconcileUserCache`、写 `users.roles` 镜像、写一次 `ACCOUNT_MERGE`（状态 CAS） | `backend/handlers/account_merge.go:64`、`:96`、`:200-244` |
| 2 | 镜像内容 = `mergedRolesMirror(authority, migratedOrgs)`：authority 全量 `functional_roles` 并集 + 命中组织的最高关系角色 → `DeriveRoles` → `FilterKnownRoleCodes` | `backend/handlers/account_merge.go:429-459` |
| 3 | 重放（X 已 `obsolete`）时镜像**仍会重写**：CAS `status <> 'obsolete'` 只影响审计条数，不影响 `reconcileUserCache` / 镜像写入 | `backend/handlers/account_merge.go:198-244` |
| 4 | 三张 staff 表的迁移一律以 `iamGrantsOrgStaff` 为唯一谓词（`member` 不算授权，未知码不算） | `backend/handlers/account_merge.go:390-416` |
| 5 | 现状**没有**任何 CLI/端点能对「已完成的合并」重放一次：两个调用点是 wechat-bind 同步路径与 `user.account_merged` 回调 | `backend/handlers/wechat_bind.go:379`、`backend/handlers/iam_callback.go:219`、`grep -n "syncMergedAccountLocal" backend/handlers` |
| 6 | tuneloop 已有「一次性运维 flag + `Run*CLI(db, stdout) int`」范式（只读 dry-run 优先） | `backend/main.go:1023-1071`、`services.RunSiteNameDriftCLI` / `RunIAMOrphanOrgCLI` |
| 7 | IAM `functional-roles` / `role` 写端点要求调用者是 org 内 OWNER/ADMIN 用户（CLIENT 身份 403） | `~/beaconiam/internal/handler/org_handler.go:1624-1631`、`cmd/api/main.go:304-306`；beaconiam#526 |
| 8 | IAM 合并只把 X 置 `obsolete`、冲突关系 `is_active=false`，**不落 X→Y 映射**；启动迁移无法自动枚举合并对 → 回溯必须由台账驱动 | `~/beaconiam/internal/auth/handler.go`（`performWxMerge`，合并事务尾部）+ beaconiam#529 |
| 9 | 预生产实测（#2817）：Y 在 `cadenza` 仍 `member` / `null`，本地 `roles` 缺 `merchant_staff` | #3156 正文 / #2817 |

### 2. 变更点

**B1. `backend/handlers/account_merge_replay.go`（新增）：本地镜像重放（唯一实现 + dry-run）**

- 新增类型与函数（不改 `migrateMergedAccountLocal` 的语义与既有调用点）：

  ```go
  // MergeReplayUserState 是 users 行在重放前后的可读状态。
  type MergeReplayUserState struct {
      Found bool; ID, IAMSub, Role, Status, TenantID, OrgID string; Roles []string
  }
  // MergeReplayReport 是运维/证据可读的 before/after。
  type MergeReplayReport struct {
      DryRun bool; FromIAMSub, ToIAMSub string
      Authority []services.UserOrgRelation
      Before, After MergeReplayUserState
      StaffBefore, StaffAfter map[string]int // site_members/merchant_members/technician_profiles 行数
      Changed int; AuditRows int
  }
  func ReplayMergedAccountLocal(db *gorm.DB, authority []services.UserOrgRelation,
      fromIAMSub, toIAMSub string, dryRun bool) (*MergeReplayReport, error)
  func RunMergedAccountReplayCLI(db *gorm.DB, out io.Writer, dryRun bool, fromIAMSub, toIAMSub string) int
  ```

- 语义（逐条硬约束）：
  1. **一个事务 + 一个实现**：在 `db.Transaction` 内捕获 before → 调用既有 `migrateMergedAccountLocal(tx, …)` →
     重新读取 after（含 staff 行归属与 `ACCOUNT_MERGE` 条数）→ 若 `dryRun` **或** 语义无变化则
     返回哨兵错误让事务回滚。**禁止**另写一份迁移/镜像逻辑（防「测试绿、线上错」）。
  2. **语义比较口径**（决定 `Changed`/幂等）：`users.role`、`users.roles`（集合）、`users.status`、
     `tenant_id`、`org_id`，以及三张 staff 表的行数/归属；**不含** `updated_at`（否则第二次 apply 永远"有变化"）。
  3. **失败显式**：X 或 Y 的本地行不存在 → 返回 `E_REPLAY_NO_LOCAL_USER`（fail-closed，不猜、不建行）；
     `from == to` / 空 `iam_sub` → 参数错误；IAM 读取失败 → 上抛（**禁止**降级成空 authority，
     空集合会被判成「未授权」把数据判错，沿用 #2794 的口径）。
  4. **审计不重复**：复用既有状态 CAS（`status <> 'obsolete'`），重放不写第二条 `ACCOUNT_MERGE`；把条数写进报告。
  5. **CLI 输出**：逐行 `KEY=VALUE`（数值/`-`），含 `REPLAY_DRY_RUN`、`REPLAY_CHANGED`、
     `REPLAY_AUDIT_ROWS`、`REPLAY_AUTHORITY_ORGS`、`REPLAY_BEFORE_*` / `REPLAY_AFTER_*`；退出码 0/1。

**B2. `backend/main.go`：flag 接线（与既有一次性运维 flag 同形）**

```go
replayAccountMerge := flag.Bool("replay-account-merge", false,
    "Replay the local cache sync of a finished IAM account merge (X→Y), then exit")
fromIAMSub := flag.String("from-iam-sub", "", "merged-away (obsolete) IAM subject for --replay-account-merge")
toIAMSub   := flag.String("to-iam-sub", "", "surviving IAM subject for --replay-account-merge")
// …
if *replayAccountMerge {
    if rc := handlers.RunMergedAccountReplayCLI(db, os.Stdout, *dryRunFlag, *fromIAMSub, *toIAMSub); rc != 0 {
        os.Exit(rc)
    }
    return
}
```

- 复用既有全局 `--dry-run`（`:1020`）；不在 flag 解析处写业务逻辑。

**B3. `backend/handlers/account_merge_replay_test.go`（新增）：红绿与幂等夹具**

覆盖 R1–R4 的全部 token（见合同行），全部走 `ReplayMergedAccountLocal` / `RunMergedAccountReplayCLI`
（生产入口），不在测试里复制迁移逻辑；沿用 `testfixtures.SetupTestDB` 与 #2794 的 seed 形态。

**B4. `scripts/verify-3156.sh`（新增）：证据 runner**

- `source scripts/verify-lib.sh` + `scripts/go-test-guard.sh`；产物首行 `verify_lib_provenance 3156`，
  末行 `verify_lib_finish 3156`（#3046 口径：token 只来自计划合同，runner 不手抄）。
- 行级命令只跑定向测试：`cd backend && go test ./handlers -run '<case>' -count=1 -v`，
  重命令经 `heavy-run.sh`；编译冒烟 `go test ./handlers -run '^$' -count=1` + `go build ./...`。

**B5. `docs/ops/user-cache-reconcile.md`（追加章节）：台账导出 + 执行顺序手册**

- §「存量合并回溯」：只读 SQL（`action='ACCOUNT_MERGE'`、`details->>'from_iam_sub'`/`to_iam_sub`、
  `from_local → users.iam_sub` 兜底）、对 beaconiam#529 的 `--pairs-file` 输入格式、
  **固定顺序**（beaconiam dry-run → apply → 本单 replay dry-run → apply → 只读复验）、
  **禁止手改生产 DB / 禁止 tuneloop 直连 IAM DB 写入**。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 重放 dry-run：IAM 权威逐 org before + 本地 before/after 可见，**零落库** | `backend/handlers/account_merge_replay.go` | `ReplayMergedAccountLocal(..., dryRun=true)`（CLI `--replay-account-merge --dry-run` 的核心） | X 本地 `active/merchant_staff`，Y 本地 `USER/[]`，X 有一条 `merchant_members`；authority = cadenza `STAFF+[merchant_staff]` + 西铁营 `STAFF+[site_member,repair_technician,site_admin]` + tuneloop `member+[customer]` | 后端（一次性测试库） | dry-run 报告 before：Y `role=USER`、`roles=[]`；after：Y `role=merchant_staff`、`roles` 4 项且含 `merchant_staff`、X `obsolete`、staff 行迁到 Y；事务回滚后库内仍为 before（`DRYRUN_PERSISTED=0`） | `bash scripts/verify-3156.sh r1` → `docs/evidence/3156/R1-replay-dryrun.txt` |
| R2 apply 幂等：首次落库且审计只一条，第二次零写入 | `backend/handlers/account_merge_replay.go` | `ReplayMergedAccountLocal(..., dryRun=false)`（CLI apply 的核心） | 同 R1 夹具；连续两次 apply | 后端（一次性测试库） | 第一次 `APPLY1_CHANGED=1`、`users.role=merchant_staff`、`roles` 4 项、X `obsolete`、`merchant_members` 1 行且在 Y、`ACCOUNT_MERGE` 1 条；第二次 `APPLY2_CHANGED=0` 且 `users.updated_at` 不变（零写入）、审计仍 1 条 | `bash scripts/verify-3156.sh r2` → `docs/evidence/3156/R2-replay-apply-idempotent.txt` |
| R3 fail-closed：未授权不迁移、`member` 不算授权、畸形参数显式失败 | `backend/handlers/account_merge_replay.go` | 同 R1/R2（authority 空 / `member+[customer]` / `from==to` / 空 `iam_sub`） | authority 里没有该 tenant 的 staff 授权；或只给 `member+[customer]`；或参数畸形 | 后端（一次性测试库） | 未授权：staff 行留在 X（`NOGRANT_MM_ON_X=1`、`NOGRANT_MM_ON_Y=0`、skipped=1）、Y `roles` 不含 `merchant_staff`；`member` 不计授权；`from==to`、空 sub 均非零退出 | `bash scripts/verify-3156.sh r3` → `docs/evidence/3156/R3-fail-closed.txt` |
| R4 生产入口接线：CLI 读 IAM 权威、IAM 失败不降级、编译通过 | `backend/main.go`、`backend/handlers/account_merge_replay.go` | CLI `RunMergedAccountReplayCLI` + `services.NewIAMClient().GetUserRelations`（IAM 用户详情端点的 `organizations[]`） | fake IAM 正常返回 3 条关系 / 返回 500 / 返回 200 但零关系；`go build ./...` + 编译冒烟 | 后端（一次性测试库） | 正常：退出 0、`REPLAY_AUTHORITY_ORGS=3`、dry-run `DRYRUN_CHANGED=1`；500：退出 1 且 **零写入**（不把失败当「无关系」）；零关系：退出 0 但 staff 未迁移（skipped=1）；`go build ./...` 与编译冒烟 exit 0 | `bash scripts/verify-3156.sh r4` → `docs/evidence/3156/R4-cli-wiring.txt` |
| R5 运维手册：台账 SQL、固定执行顺序、禁写红线可核验 | `docs/ops/user-cache-reconcile.md` | 文档章节（`## 6. 存量合并回溯`） | 静态检查（章节存在、含关键命令与红线） | 文档 | 含 `audit_logs` + `ACCOUNT_MERGE` + `from_iam_sub`/`to_iam_sub` 导出 SQL；含「beaconiam 先 apply、本单再 replay」顺序；含「禁止手改生产 DB / 禁止直连 IAM DB 写入」；含 replay 命令示例 | `bash scripts/verify-3156.sh r5` → `docs/evidence/3156/R5-docs.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 一次性测试库：X `users{iam_sub:X, status:active, role:merchant_staff, roles:[merchant_staff], tenant_id:T, org_id:T}` + `merchant_members{user_id:X, tenant_id:T, role:merchant_staff, status:active}`；Y `users{iam_sub:Y, status:active, role:USER, roles:[]}`；authority 三条：`{org:T, role:STAFF, fn:[merchant_staff]}`、`{org:T2, role:STAFF, fn:[site_member,repair_technician,site_admin]}`、`{org:T3, role:member, fn:[customer]}` | `ReplayMergedAccountLocal(db, authority, X, Y, dryRun=true)`（CLI `--replay-account-merge --dry-run` 的同一函数） | `docs/evidence/3156/R1-replay-dryrun.txt` | 首行 provenance；`DRYRUN_AUTHORITY_ORGS=3`、`DRYRUN_BEFORE_ROLE_USER=1`、`DRYRUN_BEFORE_ROLES_COUNT=0`、`DRYRUN_CHANGED=1`、`DRYRUN_AFTER_ROLE_MERCHANT_STAFF=1`、`DRYRUN_AFTER_ROLES_COUNT=4`、`DRYRUN_AFTER_HAS_MERCHANT_STAFF=1`、`DRYRUN_AFTER_X_OBSOLETE=1`、`DRYRUN_PERSISTED=0`、`R1_OK=1`；末行 `RESULT: PASS` | dry-run 未回滚（库内 Y `roles` 已变）→ `DRYRUN_PERSISTED` 取 1、`R1_OK` 取 0；镜像漏 `merchant_staff`（仍只并 `site_member`/`repair_technician`/`site_admin`）→ `DRYRUN_AFTER_HAS_MERCHANT_STAFF` 取 0；`member` 关系被当授权 → `DRYRUN_AFTER_ROLES_COUNT` 取 5 |
| R2 | 同 R1 夹具，`dryRun=false` 连续两次；第一次后记录 `users.updated_at` 与 `audit_logs` 条数，第二次后再读 | `ReplayMergedAccountLocal(db, authority, X, Y, dryRun=false)` | `docs/evidence/3156/R2-replay-apply-idempotent.txt` | 首行 provenance；`APPLY1_CHANGED=1`、`APPLY1_AUDIT_ROWS=1`、`APPLY1_ROLE_MERCHANT_STAFF=1`、`APPLY1_ROLES_COUNT=4`、`APPLY1_X_OBSOLETE=1`、`APPLY1_MM_ON_Y=1`、`APPLY1_MM_ON_X=0`、`APPLY2_CHANGED=0`、`APPLY2_AUDIT_ROWS=1`、`APPLY2_UPDATED_AT_UNCHANGED=1`、`R2_OK=1`；末行 `RESULT: PASS` | 第二次仍写库 → `APPLY2_UPDATED_AT_UNCHANGED` 取 0（或 `APPLY2_CHANGED` 取 1）；重放写第二条审计 → `APPLY2_AUDIT_ROWS` 取 2；staff 行留在 X → `APPLY1_MM_ON_X` 取 1 |
| R3 | (a) 同 R1 夹具但 `authority=[]`；(b) `authority=[{org:T, role:member, fn:[customer]}]`；(c) `from==to`；(d) `from=""` | `ReplayMergedAccountLocal` / `RunMergedAccountReplayCLI` | `docs/evidence/3156/R3-fail-closed.txt` | 首行 provenance；`NOGRANT_MM_ON_X=1`、`NOGRANT_MM_ON_Y=0`、`NOGRANT_SKIPPED=1`、`NOGRANT_MERCHANT_STAFF=0`、`MEMBER_ONLY_GRANT=0`、`SELF_REPLAY_EXIT=1`、`EMPTY_SUB_EXIT=1`、`R3_OK=1`；末行 `RESULT: PASS` | `member` 被当授权（`MEMBER_ONLY_GRANT` 取 1、staff 行被迁走）→ `R3_OK` 取 0；空 authority 时把 staff 行迁走 → `NOGRANT_MM_ON_X` 取 0；`from==to` 仍执行 → `SELF_REPLAY_EXIT` 取 0 |
| R4 | fake IAM `httptest`：token 端点发 token；用户详情端点分别返回 3 条 `organizations[]`（`functional_roles` 为 JSON 文本）/ 500 / `organizations: []`；`services.SetIAMInternalURLForTesting` 注入 | `RunMergedAccountReplayCLI(db, stdout, dryRun=true, X, Y)` + `go build ./...` + 编译冒烟 | `docs/evidence/3156/R4-cli-wiring.txt` | 首行 provenance；`CLI_DRYRUN_EXIT=0`、`CLI_AUTHORITY_ORGS=3`、`CLI_DRYRUN_CHANGED=1`、`CLI_IAM500_EXIT=1`、`CLI_IAM500_WRITES=0`、`CLI_NOAUTH_SKIPPED=1`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`R4_OK=1`；末行 `RESULT: PASS` | IAM 500 被降级成空 authority 继续执行 → `CLI_IAM500_EXIT` 取 0 / `CLI_IAM500_WRITES` 取 1；`functional_roles` JSON 文本解析失败 → `CLI_AUTHORITY_ORGS` 取 0；flag 未接线（CLI 不读 IAM）→ `CLI_AUTHORITY_ORGS` 取 0 |
| R5 | `docs/ops/user-cache-reconcile.md` 追加 §6 | 文档静态核验 | `docs/evidence/3156/R5-docs.txt` | 首行 provenance；`DOC_LEDGER_SQL=1`、`DOC_ORDER_BEACONIAM_FIRST=1`、`DOC_PROD_WRITE_BAN=1`、`DOC_REPLAY_CMD=1`、`R5_OK=1`；末行 `RESULT: PASS` | 章节缺只读 SQL（`DOC_LEDGER_SQL` 取 0）、缺顺序（`DOC_ORDER_BEACONIAM_FIRST` 取 0）、缺禁写红线（`DOC_PROD_WRITE_BAN` 取 0）→ `R5_OK` 取 0 |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3156/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P12/P14）。
- **section order**：`provenance` → 定向测试摘要 → 合同 token 行（按 R 行顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **ID set**：`users.role/roles/status`、`merchant_members.user_id`、`audit_logs` 条数一律从一次性测试库直接读，不用 CLI 输出自证。
- **derived values**：`DRYRUN_PERSISTED` / `APPLY2_UPDATED_AT_UNCHANGED` 由「同一事务回滚后重读库」得出，不得由返回值推断。
- **negative**：见上表 negative 列（R1 三条、R2 三条、R3 三条、R4 三条、R5 一条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3156.sh r1` | `docs/evidence/3156/R1-replay-dryrun.txt` | exit 0；首行 provenance；含 `DRYRUN_AUTHORITY_ORGS=3`、`DRYRUN_BEFORE_ROLE_USER=1`、`DRYRUN_BEFORE_ROLES_COUNT=0`、`DRYRUN_CHANGED=1`、`DRYRUN_AFTER_ROLE_MERCHANT_STAFF=1`、`DRYRUN_AFTER_ROLES_COUNT=4`、`DRYRUN_AFTER_HAS_MERCHANT_STAFF=1`、`DRYRUN_AFTER_X_OBSOLETE=1`、`DRYRUN_PERSISTED=0`、`R1_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值且 `R1_OK` 为 1 | dry-run 落库 → `DRYRUN_PERSISTED` 取 1、`R1_OK` 取 0；镜像漏 `merchant_staff` → `DRYRUN_AFTER_HAS_MERCHANT_STAFF` 取 0；`member` 当授权 → `DRYRUN_AFTER_ROLES_COUNT` 取 5 | dev |
| R2 | `bash scripts/verify-3156.sh r2` | `docs/evidence/3156/R2-replay-apply-idempotent.txt` | exit 0；首行 provenance；含 `APPLY1_CHANGED=1`、`APPLY1_AUDIT_ROWS=1`、`APPLY1_ROLE_MERCHANT_STAFF=1`、`APPLY1_ROLES_COUNT=4`、`APPLY1_X_OBSOLETE=1`、`APPLY1_MM_ON_Y=1`、`APPLY1_MM_ON_X=0`、`APPLY2_CHANGED=0`、`APPLY2_AUDIT_ROWS=1`、`APPLY2_UPDATED_AT_UNCHANGED=1`、`R2_OK=1`；末行 `RESULT: PASS` | 11 个 token 全为期望值且 `R2_OK` 为 1 | 第二次仍写库 → `APPLY2_UPDATED_AT_UNCHANGED` 取 0；重放写第二条审计 → `APPLY2_AUDIT_ROWS` 取 2；staff 行未迁移 → `APPLY1_MM_ON_X` 取 1 | dev |
| R3 | `bash scripts/verify-3156.sh r3` | `docs/evidence/3156/R3-fail-closed.txt` | exit 0；首行 provenance；含 `NOGRANT_MM_ON_X=1`、`NOGRANT_MM_ON_Y=0`、`NOGRANT_SKIPPED=1`、`NOGRANT_MERCHANT_STAFF=0`、`MEMBER_ONLY_GRANT=0`、`SELF_REPLAY_EXIT=1`、`EMPTY_SUB_EXIT=1`、`R3_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值且 `R3_OK` 为 1 | `member` 当授权 → `MEMBER_ONLY_GRANT` 取 1；空 authority 仍迁移 → `NOGRANT_MM_ON_X` 取 0；`from==to` 被放行 → `SELF_REPLAY_EXIT` 取 0 | dev |
| R4 | `bash scripts/verify-3156.sh r4` | `docs/evidence/3156/R4-cli-wiring.txt` | exit 0；首行 provenance；含 `CLI_DRYRUN_EXIT=0`、`CLI_AUTHORITY_ORGS=3`、`CLI_DRYRUN_CHANGED=1`、`CLI_IAM500_EXIT=1`、`CLI_IAM500_WRITES=0`、`CLI_NOAUTH_SKIPPED=1`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`R4_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值且 `R4_OK` 为 1 | IAM 失败降级为空 authority → `CLI_IAM500_EXIT` 取 0 或 `CLI_IAM500_WRITES` 取 1；`functional_roles` JSON 文本解析失败 → `CLI_AUTHORITY_ORGS` 取 0；编译失败 → `BUILD_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3156.sh r5` | `docs/evidence/3156/R5-docs.txt` | exit 0；首行 provenance；含 `DOC_LEDGER_SQL=1`、`DOC_ORDER_BEACONIAM_FIRST=1`、`DOC_PROD_WRITE_BAN=1`、`DOC_REPLAY_CMD=1`、`R5_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值且 `R5_OK` 为 1 | 章节缺只读 SQL / 顺序 / 禁写红线 → 对应 token 取 0、`R5_OK` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 一次性测试库 + 生产入口 `ReplayMergedAccountLocal`（dry-run 回滚后重读库） |
| R2 | runtime | 同一夹具连续两次 apply；`updated_at` 与 `audit_logs` 条数为幂等断言源 |
| R3 | runtime | 空 authority / `member` 关系 / 畸形参数三种 fail-closed 路径 |
| R4 | runtime+build | CLI 入口 + fake IAM（JSON 文本 / 500 / 零关系）+ `go build ./...` + 编译冒烟 |
| R5 | static | 运维手册章节静态核验（grep 关键命令与红线） |

### Files（变更文件清单）

- `backend/main.go`
- `backend/handlers/account_merge_replay.go`
- `backend/handlers/account_merge_replay_test.go`
- `scripts/verify-3156.sh`
- `docs/ops/user-cache-reconcile.md`
- `docs/evidence/3156/plan.md`
- `docs/evidence/3156/R1-replay-dryrun.txt`
- `docs/evidence/3156/R2-replay-apply-idempotent.txt`
- `docs/evidence/3156/R3-fail-closed.txt`
- `docs/evidence/3156/R4-cli-wiring.txt`
- `docs/evidence/3156/R5-docs.txt`
- `docs/evidence/3156/evidence.json`
- `docs/evidence/3156/pre-ready-3156.json`

### Workload

- Size: M
- Basis: 5 个产品/测试/脚本/文档文件（1 个新实现 + 1 个 main 接线 + 1 个新测试 + 1 个新 runner + 1 个运维文档）+ 5 条证据行；无 migration、无 API 契约变更、无前端改动；跨仓部分（beaconiam#529）不计入本单工作量
- Confidence: high（重放复用既有 `migrateMergedAccountLocal` 与 #2794 夹具；IAM 写侧属另一仓，本单验收只覆盖本地镜像与 fail-closed）

## Input Truth & Tool Preflight

- **Source of truth**：IAM `user_org_relations`（权威）> 本地 `users`/staff 表（缓存）> 本单实现。
  判定口径**只有一份**：`iamGrantsOrgStaff` + `mergedRolesMirror`（`account_merge.go`），本单不新增第二套谓词；
  `users.role` 仍由 `reconcileUserCache` 从成员关系派生（#2747），`users.roles` 是 IAM 功能角色镜像（#2703）。
- **差异核对**：Issue 验收「本地 `users.role` / `roles` 与 IAM 一致」在字面上无法成立（`users.role` 是成员关系派生的
  功能角色，IAM 关系角色是另一根轴）→ 本单在 Decision Lock D5 固定可判定口径：
  `users.roles` = 重放后的镜像集合，且第二次重放 `APPLY2_CHANGED=0`；`users.role` = 成员关系派生值。
- **损坏输入拒绝规则**：`--from-iam-sub`/`--to-iam-sub` 为空、相等、本地行缺失 → 显式失败（不猜、不建行）；
  IAM 读取失败 → 显式失败（**不得**降级成空 authority）；`functional_roles` 的 JSON 文本/原生数组/空串三形态
  由既有 `GetUserRelations` 解析（#2794 R1 已覆盖）。
- **工具预检**：runner 只跑定向测试（`-run`）；`go build ./...` 与 `-run '^$'` 编译冒烟经 `heavy-run.sh`；
  盲区 = fake IAM 不模拟真实 IAM 的多命名空间行为，故 R4 只断言「读到几条关系 / 失败不降级」，
  真实预生产回执由部署侧跟踪单承担（Decision Lock D6）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 修复归属：IAM 权威写入归 beaconiam（HiJohns/beaconiam#529）；tuneloop 只做本地镜像重放 + 台账口径 + 手册 | Architect | 本计划接受即锁定 | 若改为 tuneloop 直写 IAM（DB 或端点补偿），会与 `AGENTS.md` 根因下沉、beaconiam#526（CLIENT 无写权）冲突，且出现第二份合并策略 → 拒收 |
| D2 采纳 Issue 建议 1（一次性 repair 命令）而非建议 2（扩展 `migrateMergedAccountLocal` 覆盖 IAM） | Architect（Owner 可改判） | 本计划接受即锁定 | 走建议 2 需在 tuneloop 内实现 IAM 写通路（新 IAM 端点 + CLIENT 授权），属架构变更 → 另立 Issue，不在本单追补 |
| D3 回溯输入 = 合并台账（`audit_logs` `action='ACCOUNT_MERGE'`），`from_iam_sub` 缺失时用 `from_local → users.iam_sub` 兜底，仍缺失则跳过并记 `SKIP:NO_FROM_SUB`，**禁止**推断/枚举猜测 | Architect | 本计划接受即锁定 | 若改为启动时自动枚举（无 X→Y 映射可用），会把无关账号的关系并到一起 → 越权风险，禁止 |
| D4 本地重放语义 = 复用 `migrateMergedAccountLocal`（不新增第二实现）；`--dry-run` 全回滚；语义无变化时 apply 也回滚（`APPLY2_CHANGED=0`、零写入）；审计沿用状态 CAS 单写者 | Architect | 本计划接受即锁定 | 若不回滚无变化 apply，`users.updated_at` 每次都被改写 → Issue 验收「重复执行无写入」永久不可达 |
| D5 「本地与 IAM 一致」的可判定口径（`target_semantics`）= ① `users.roles` 等于 `mergedRolesMirror(IAM authority)` 且含 IAM 授予的 `merchant_staff`；② 第二次重放 `APPLY2_CHANGED=0`；③ `users.role` 等于 `reconcileUserCache` 的成员派生值（不等于 IAM 关系角色）；历史描述「role 必须等于 IAM 关系角色」记作 `historical_baseline`，不作验收口径 | Architect | 本计划接受即锁定 | 若要求 `users.role` 直接等于 IAM 关系角色，会破坏 #2747 的四类成员派生规则 → 需产品决策，另立 Issue |
| D6 预生产 dry-run/apply 回执属**部署侧**：beaconiam#529 先上线并在预生产 apply，再执行本单 replay；写入需 Owner 授权，Agent 不执行生产/预生产写操作 | Architect + Owner | 本计划接受即锁定（回执在 done 时转 `waitForConfirm` 跟踪单） | 若把预生产写入塞进本单验收，`/work` 无生产权限 → 永久阻塞；若跳过回执直接 done，则 Issue 验收项无人承接 |
| D7 本单不改 `reconcileUserCache` / `resolveUserCache` / `IsDirectMerchantRole` 等既有派生与判定点（`users.role` 口径属 #2747） | Architect | 本计划接受即锁定 | 同批改派生口径会让 #2794/#2567 既有断言翻转，超出 5 文件上限 → 另立 |

## Out of Scope

- **beaconiam 侧实现**（`cmd/iam-repair-merged-accounts`、复用 #522 规则、IAM 审计、预生产 apply）→ 已另立 HiJohns/beaconiam#529。
- **IAM API 变更 / CLIENT 写 `functional_roles` 能力**（beaconiam#526）。
- **多组织上下文重算与「多角色主身份选择」**（#2626 / #2747 口径）。
- **其它合并残留**（如 #2794 提到的孤儿账号 `fe2c2249…`、重复审计行清理）—— 涉及数据清理，需 Owner 授权后另立。
- **前端 / PC / 小程序改动**：本单只有运维 CLI 与文档，无用户面。
- **预生产/生产的任何写操作**：由 Owner 授权的部署侧回执承担（D6）。

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3156 --summary-file tmp/pre-ready-3156-summary.md --changed-files tmp/pre-ready-3156-changed.txt --evidence-file docs/evidence/3156/evidence.json --report docs/evidence/3156/pre-ready-3156.json`
- 受影响命令（P4）：`bash scripts/verify-3156.sh r1`、`r2`、`r3`、`r4`、`r5`（本单五条合同行）。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| Y 登录后 JWT `fn_roles` 不含 `merchant_staff`，员工身份与本地分叉 | 账号合并在 #522 修复**之前**发生 | `performWxMerge` 只在合并事务内升级 Y，#522 之前的历史合并从未迁移角色 | #522 的用例只覆盖「新合并」；无「历史合并 + 回溯」用例 | 任何依赖 IAM 关系的消费方（JWT/权限） | IAM 引擎（beaconiam#529） | 修复前 `functional_roles=null`；apply 后 `STAFF+["merchant_staff"]` | 回溯由台账驱动 + 幂等；预生产回执必附 before/after |
| 本地 `users.roles` 永远缺 `merchant_staff` | 合并已完成，之后没有任何重放入口 | 镜像只在合并当时写一次；重放走不通（无 CLI/端点） | 既有 #2794 用例只测「合并当场」，无「事后重放」 | `user_cache` 镜像写点、运维回填脚本 | tuneloop handlers（本单） | 本单 R1 前 `roles` 0 项；R2 后 4 项且含 `merchant_staff` | 重放 CLI 常驻 + R2 幂等断言（第二次零写入） |
| 重放把「未授权」当授权，本地高于 IAM | authority 里只有 `member` / 空 | 若重放不复用 `iamGrantsOrgStaff`，会出现第二套判定 | 无「空 authority / member-only」重放用例 | #2794 的三张 staff 表门闩 | handler 谓词 | R3 修前会把行迁走；修后 `NOGRANT_MM_ON_X=1` | 复用唯一谓词 + 负例常驻 |
| 重放写第二条 `ACCOUNT_MERGE` 审计 | 同一对 (X,Y) 被重放两次 | 若重放绕过状态 CAS | 无重放审计计数断言 | #2794 B2.5 审计幂等 | handler 事务 | `APPLY2_AUDIT_ROWS=1` | 断言审计条数与 `updated_at` |
| dry-run 其实写库 | 事务内未回滚 | dry-run 若只「不打印」而不回滚 | 无「回滚后重读库」断言 | 其它 `--dry-run` 运维 flag | handler 事务 | `DRYRUN_PERSISTED=0` | 断言读库真值而非返回值 |
| IAM 5xx 被当「无关系」继续执行 | IAM 抖动 | 读权威失败若降级成空集合，会判成「未授权」并静默不改 | 无 IAM 失败重放用例 | #2794 R1 的解析容错 | services→handler 错误传播 | `CLI_IAM500_EXIT=1`、`CLI_IAM500_WRITES=0` | 失败显式 + 零写入断言 |
| 台账里 `from_iam_sub` 为空导致回溯漏对 | legacy 行 iam_sub 曾被回填 | 审计写的是**合并前**的 iam_sub，legacy 行为空 | 无「台账兜底」用例 | #2567 Rev.3 审计归属 | 运维手册 SQL | 手册用 `from_local → users.iam_sub` 兜底并记 `SKIP:NO_FROM_SUB` | 手册写明兜底与跳过语义 |
| 回溯顺序颠倒（先重放后修 IAM） | 执行者顺序错 | 本单 replay 以 IAM 为输入，IAM 未修时重放无变化（看似成功但没修） | 无「顺序」断言 | 其它跨仓修复（#2794 + beaconiam#522） | 运维手册 | 手册固定顺序，R5 断言 `DOC_ORDER_BEACONIAM_FIRST=1` | 章节内写死顺序 + 回执核对 |
| 有人手改生产 DB 修数据 | 想快速止血 | 无入口时最省事的是手改 | 无「禁写」断言 | 历史 #1986 停机（手改/误操作） | 运维手册/流程 | R5 断言 `DOC_PROD_WRITE_BAN=1` | 手册红线 + 禁止直连 IAM DB 写入 |
| 重放只修 IAM、不修本地（或反之） | 单侧修复 | 两侧归属不同 repo/命令，容易只做一半 | 验收只看一侧 | #2794 本地分叉 | 双命令 + 回执 | 手册要求两侧各出 before/after | 验收清单逐侧列 token |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3156/R1-replay-dryrun.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3156/R2-replay-apply-idempotent.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3156/R3-fail-closed.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3156/R4-cli-wiring.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3156/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |

- 每份产物首行由 `verify_lib_provenance 3156` 生成（`# build=1.0.<12 位短码> # commit=<40 位全码> # dirty=false`）。
- `docs/evidence/3156/evidence.json` 的 `build` 与首行 `# build=` 逐字一致；evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 产物末行统一 `RESULT: PASS`（`verify_lib_finish` 对账失败时自动写 `RESULT: FAIL` 并 exit 1）。

## 既有断言影响

- 不修改 `backend/handlers/account_merge.go` 及其既有用例（`account_merge_2794_test.go` / `_2567` / `bind_merge_2445`）的期望值；
  本单只在同一实现上增加「事后重放」入口。
- 不修改 `docs/ops/user-cache-reconcile.md` 既有章节的判定口径，只追加「存量合并回溯」章节。
- 不翻转任何既有断言；`users.role` 派生口径保持 #2747。

*Model: deepseek/deepseek-flash*

