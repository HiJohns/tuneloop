## Accepted Plan (Rev 1)

Issue: #3426 — [Task] Wire relation-role patrol into reconcile cron before nightly run
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "scripts/reconcile-user-cache-cron.sh,scripts/tests/test_reconcile_user_cache_cron_3426.sh,docs/ops/user-cache-reconcile.md,docs/evidence/3426/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：`status:todo` 不在 `prompts/checks/index.tsv`，按 #3259/#3263 先例在 Decision Lock 显式登记（不静默忽略）。
> - `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`：被 selector 截断的模块本单不读取；其中 `silent-error-check` 的意图已内联到本计划 D3/D4（巡检失败必须显式，禁止按 0 放行），由 R3 负例固定。
> - `contract-check`：无 API / 模型 / 枚举 / 迁移变更，只改 shell 运行器 + 测试 + 运维文档，按内联最小步骤核对（Decision Lock D-7）。
> - `external-api-check`：不新增外部 API；运行器新增的调用是本仓脚本（`scripts/check-iam-relation-roles.sh`，只读，`DB_WRITES=0`），已有 `gh` 调用不变。
> - light 边界：只读 `gh issue view`、`git grep/show/log/status`、`grep/sed/jq`、`select-checks.sh`、`plan-lint.sh`、`contract-tokens.sh`；**未**跑 `go build/test`、**未**跑全量 pre-ready、**未**建 worktree、**未**修改代码。证据由 `/work` 在 heavy worker 生成。
> - 本单是 #3285 的实现子单（Issue body `Parent: #3285`）；子任务验证范围 = 定向行（R1–R6），父/批次全量 gate 归 #3285。

## 现状核对（只读）

基线 `origin/develop` = `6317abe27`（本地 HEAD 一致）。行号以该基线为准。

| 事实 | 位置 | 说明 |
|---|---|---|
| 运行器**未接线**任何关系角色巡检 | `scripts/reconcile-user-cache-cron.sh`（全文 470 行） | `git grep -n "check-iam-relation-roles" -- scripts/` 仅命中 `scripts/check-iam-relation-roles.sh` 自身与 `scripts/verify-3257.sh:268`（#3257 的证据脚本），**运行器 0 命中** |
| 巡检脚本契约（只读 + token + 退出码） | `scripts/check-iam-relation-roles.sh:16-30`（用法/token）、`:177-181`（token 打印）、`:205-215`（`--expect-none` 命中 → `EXPECT_NONE=violated` + `exit 1`）、`:91-135`（`exit 2` = 参数/env/连接失败；`exit 3` = fixture 损坏） | 运行器只能解析**已有** token，不得复制判定口径（口径 owner = #3257） |
| 运行器已有可复用基础设施 | `scripts/reconcile-user-cache-cron.sh:29`（`RECONCILE_BIN` 覆盖模式）、`:113`（`[ -f ]` → `MISSING_ENV=`）、`:136-150`（`marker_path` 的 `*)` 分支天然支持任意 kind）、`:167-177`（`find_issue_by_title`，失败返回 2）、`:222-249`（`emit_tokens`）、`:251-257`（`RAWS_OUT` + 调用对账） | 巡检必须在 `:256` 之前执行；告警去重复用 marker + 搜索双保险 |
| 夜报 token 集位置 | `scripts/reconcile-user-cache-cron.sh:360-377`（`TEXT_REPORT`） | 追加巡检 token 必须放在 `DB_WRITES` **之后**（#3263 的 `R1_BODY_ORDER_OK` 断言 `MEMBER_ONLY < PLATFORM_ADMIN < IAM_MISSING` 顺序） |
| 冻结夹具（不可改） | `scripts/tests/test_reconcile_user_cache_cron_2631.sh:24`（`BASE_REF=origin/issue-2625`）、`:403-440`（`HARNESS_DIFF_NON_DATE_LINES=0` + `HARNESS_ASSERT_PARITY`） | `test_reconcile_user_cache_cron_2625.sh` **逐字不可改**；改了 #2631 `regress` 行必红 |
| 既有夹具的运行环境 | `..._2625.sh:211-220`、`..._2631.sh:175`、`..._3263.sh`（`run_runner`）、`..._3254.sh:181-190` | 只导出 `BEACONIAM_DB_NAME` / `TUNELOOP_DB_NAME`，**不导出** `BEACONIAM_DB_HOST` / `BEACONIAM_DB_USER`；fake reconcile + fake gh + 沙箱 HOME。巡检若在此环境**无条件**执行 → 实测 `ERROR: missing env BEACONIAM_DB_HOST` + `exit 2`（本机复现：`BEACONIAM_DB_NAME=beaconiam_x bash scripts/check-iam-relation-roles.sh --expect-none` → `RC=2`），会把这 4 个既有夹具全部打红 |
| 对账工具的 IAM 连接前置 | `scripts/reconcile-user-cache.sh:264-269` | `HOST` 缺省 `127.0.0.1`、`PORT` 缺省 `5432`、`USER` 缺省 `beaconiam_user`，只硬要求 `BEACONIAM_DB_NAME`；**巡检脚本则硬要求 HOST/USER 显式**（`:104-116`）→ 两者前置口径不完全对称，这是 D-4 的直接原因 |
| 文档口径 | `docs/ops/user-cache-reconcile.md:146-160`（§3.3 巡检）、`:309-329`（§8.2 env 字段）、`:331-369`（§8.3 运行器分支表）、`:371-392`（§8.4 marker 列表）、`:227-230`（夜报 token 集） | 分支表必须新增巡检三态行；marker 列表必须新增 `.<date>.patrol-issue`；§8.2 需登记 `PATROL_BIN` |
| 上游要求 | #3285（Ops-Followup of #3257）验收口径；`docs/evidence/3257/plan.md:118`（R4 巡检 fixture 证据） | #3285 明确「宿主 cron/unit 在执行对账前先跑巡检；`ILLEGAL_RELATION_ROLES>0` / `TECH_MEMBER_RELATIONS>0` 时告警正文含对应 token」 |
| 可复用的离线 fixture 口径 | `docs/evidence/3257/fixture/iam.tsv`（非法 5 行）、`iam-clean.tsv`（0）、`iam-tech-member.tsv`（技师 member 1） | 本单**不**引用这些仓库证据文件做输入，改为在新夹具内联生成 TSV（自包含、不跨 Issue 耦合） |

## 变更设计（实现前锁定）

### D1 巡检调用点与可测注入（唯一默认路径）

- 在 `scripts/reconcile-user-cache-cron.sh` 增加 `PATROL_BIN="${PATROL_BIN:-$REPO/scripts/check-iam-relation-roles.sh}"`（与 `RECONCILE_BIN`/`GH_BIN` 同风格，`:29`），并在 `` `# ----------------------------------------------------------- reconcile` ``（`:251`）之前插入独立段落 `# ------------------- relation-role patrol (#3426)`。
- 调用形态固定为 `bash "$PATROL_BIN" --expect-none`（**只读**；永不传 `--apply`；不复制巡检判定逻辑）。stdout/stderr 各落临时文件，用 `sed -n 's/^NAME=//p'` 解析 `ILLEGAL_RELATION_ROLES` / `TECH_MEMBER_RELATIONS`。
- 注入点只有 `PATROL_BIN` 一个；**不**在运行器里新增 `--iam-fixture` 之类的旁路开关（避免生产误指 fixture 造成静默偏离真实库）。离线 fixture 由测试用 wrapper 注入 `PATROL_BIN` 实现（R1/R2）。
- 巡检在 `RAWS_OUT`/对账调用**之前**执行，顺序由测试的 order-log 固定（R1 `R1_ORDER=patrol,reconcile`）。

### D2 四态分类与 token（先分类，再决策）

| 巡检结果 | `PATROL` | `PATROL_RC` | `ILLEGAL_RELATION_ROLES` / `TECH_MEMBER_RELATIONS` | 后续 |
|---|---|---|---|---|
| rc=0 且两 token 均存在且为 0 | `OK` | `0` | `0` / `0` | 继续对账，无告警 |
| rc=1，或任一 token > 0 | `FAIL` | `1`（或实际值） | 实际取值（`5` / `1` 等） | 建/复用巡检告警单，**继续**对账 |
| rc=2 / 3（连接失败、fixture 损坏、参数错误） | `ERROR` | `2`/`3` | `unknown`（**绝不填 0**） | 建/复用巡检告警单，**不执行**对账，`exit 2` |
| rc∈{0,1} 但 token 缺失/非数字（版本漂移） | `ERROR` | 实际值 | `unknown` | 同上（fail-closed，禁止按 0 放行） |
| IAM 连接 env 未声明且 `PATROL_BIN` 未显式指定 | `SKIPPED` | `unknown` | `unknown` | 继续对账，无告警；`PATROL_SKIP_REASON=iam_env_missing` |

- `emit_tokens` 新增：`PATROL` / `PATROL_RC` / `PATROL_SKIP_REASON` / `ILLEGAL_RELATION_ROLES` / `TECH_MEMBER_RELATIONS` / `PATROL_ISSUE` / `PATROL_ISSUE_SOURCE` / `PATROL_ISSUE_CREATE_FAILED`。
- `TEXT_REPORT`（`:360`）在 `DB_WRITES` **之后**追加 `PATROL=` / `PATROL_RC=` / `ILLEGAL_RELATION_ROLES=` / `TECH_MEMBER_RELATIONS=` 四行 → 归档 `.txt` 与差异单正文自动携带（保持 #3263 的行序断言不变）。
- `PATROL=ERROR` 分支显式把 `DIFFS` 置 `unknown`（对账未跑，禁止打印 `DIFFS=0` 冒充「已对账且零差异」）。

### D3 巡检告警（`FAIL` / `ERROR` 唯一载体）

- 标题 `[Ops] IAM 关系角色巡检异常 <date>`，标签**仅** `waitForConfirm`（无 `status:*`，不进流水线）。
- 正文必须逐字含 `PATROL=FAIL|ERROR`、`PATROL_RC=<n>`、`ILLEGAL_RELATION_ROLES=<n|unknown>`、`TECH_MEMBER_RELATIONS=<n|unknown>`，附巡检原始输出前若干行（最多 20 行，stdout+stderr），并指向 `docs/ops/user-cache-reconcile.md` §3.3（口径 owner #3257）。
- 当日去重：marker `.<date>.patrol-issue`（`marker_path` 的 `*)` 分支）优先，`find_issue_by_title` 搜索兜底；**只在建单成功后写 marker**（与既有 `.issue` / `.failure-issue` 语义一致）。`PATROL_ISSUE_SOURCE=local-marker|search|create|none`。
- 告警送达失败**不得**静默：`PATROL_ISSUE_CREATE_FAILED=1` → 记 `FORCE_FAIL=1`，**继续**对账（归档不丢），由新增 `finish()` 统一把终态改成 `RESULT: FAIL` + `exit 2`。为此把既有 5 处 `emit_tokens PASS; exit 0` 收敛到 `finish()`（行为不变：`FORCE_FAIL=0` 时仍是 `PASS` + `exit 0`）。
- dry-run：巡检照跑（只读），`FAIL` 只打印 `DRY_RUN_ACTION=create-issue title=...`（零写入、零 gh 调用），`ERROR` 与现有失败分支一致 `exit 2` 且不写归档。

### D4 为什么 `FAIL` 继续对账、`ERROR` 不继续（决策）

| 方案 | 后果 | 结论 |
|---|---|---|
| `FAIL` 直接 `exit 2`，不跑对账 | 巡检是「写侧口径」告警，对账数据仍有效；中止会让当日归档缺失、次日「未下降」基准断档 | 不可用 |
| **`FAIL` 继续对账 + 单独告警单**（本计划） | 数据不丢，告警可追踪，退出码按告警是否送达 | 采用 |
| `ERROR` 继续对账 | 巡检 `exit 2` 的成因（`psql` 缺失 / IAM 连接失败 / 参数错误）同样会击穿 `scripts/reconcile-user-cache.sh:264-341` 的 `psql_select`（同一 `psql` + 同一 IAM env）→ 对账必然再失败，形成「巡检失败 + 对账失败」双告警，且无增量信息 | 不可用 |
| **`ERROR` 不跑对账 + 告警 + `exit 2`**（本计划） | 单一告警、单一失败态；systemd oneshot 显示 failed，运维从日志可见 | 采用 |

### D5 为什么需要 `SKIPPED`（既有夹具兼容 + 显式标记）

- `test_reconcile_user_cache_cron_2625.sh` **逐字冻结**（#2631 `regress` 的 `HARNESS_DIFF_NON_DATE_LINES=0`），其 `run_runner` 只导出 `BEACONIAM_DB_NAME`/`TUNELOOP_DB_NAME`（`:211-220`）。巡检在该环境实测 `exit 2`（见现状核对），若无条件执行并 fail-closed，会同时打红 2625 / 2631 / 3254 / 3263 四套既有夹具 —— 而这四套夹具的语义是「对账分支」，不是「巡检分支」。
- 因此运行器把「巡检的 IAM 连接前置是否被声明」作为**显式**分档：`BEACONIAM_DB_HOST` 与 `BEACONIAM_DB_USER` **都未声明** 且 `PATROL_BIN` 未被显式指定 → `PATROL=SKIPPED` + `PATROL_SKIP_REASON=iam_env_missing`。
- 这不是「静默按 0 处理」：`ILLEGAL_RELATION_ROLES` / `TECH_MEMBER_RELATIONS` 在该态恒为 `unknown`，并逐字出现在运行器输出与归档 `.txt`；且该窗口内对账自身会因同一 IAM env 缺失而失败（`reconcile-user-cache.sh:264-341`）→ 失败单仍是告警载体。
- 生产口径不变：#3285 的宿主 `reconcile.env` 按 §8.2 必须声明 `BEACONIAM_DB_HOST` / `BEACONIAM_DB_USER` → 走 `live` 巡检；§8.2 将补一句「这两项是巡检生效的前置，缺失时夜报显式 `PATROL=SKIPPED`」。

### D6 文档（`docs/ops/user-cache-reconcile.md`）

- §3.3（`:146` 段末）：补一句「例行运行器 `scripts/reconcile-user-cache-cron.sh` 在对账前先跑本巡检（`--expect-none`，只读），巡检告警单标题 `[Ops] IAM 关系角色巡检异常 <date>`（#3426）」。
- §8.2 表格：新增一行 `PATROL_BIN`（可选覆盖，缺省 `scripts/check-iam-relation-roles.sh`）+ 说明 HOST/USER 为巡检生效前置。
- §8.3 分支表：新增 4 行（`OK` / `FAIL` / `ERROR` / `SKIPPED`），逐行写 token 与退出码。
- §8.4 marker 列表：新增 `.<date>.patrol-issue`。
- `:227` 段：说明夜报 token 集新增 4 行巡检 token（`PATROL` / `PATROL_RC` / `ILLEGAL_RELATION_ROLES` / `TECH_MEMBER_RELATIONS`）。
- 不得删除 #3263 断言的既有字符串（`调度报表已并入`、`PLATFORM_ADMIN_MISSING`、`PLATFORM_ADMIN=unknown`、`沿用**同一个 token 集**`）。

### D7 不改的东西

- `scripts/check-iam-relation-roles.sh` 判定口径零改动（owner #3257）。
- `scripts/tests/test_reconcile_user_cache_cron_{2625,2631,3254,3263}.sh` 逐字不改。
- `scripts/install-user-cache-reconcile-timer.sh` 不改（`ExecStart` 已指向运行器，巡检由运行器内部完成）。

## 语义变更：被翻转的既有断言

- 本单**不翻转**任何既有断言：`..._2625.sh` / `..._2631.sh` / `..._3263.sh` / `..._3254.sh` 逐字不变，R5 行用「复跑绿 + `git diff` 为空」证明。
- 新增语义由新夹具的正负例固定：
  - 正向：巡检 clean → `PATROL=OK` + 两 token `0`，且顺序 `patrol → reconcile`（R1）；
  - 正向：巡检非法 → 告警正文含 `ILLEGAL_RELATION_ROLES=5` / `TECH_MEMBER_RELATIONS=1`，对账仍执行（R2）；
  - 负向：巡检 `exit 2` → 告警 + `exit 2` + **不**执行对账 + 不打印 `DIFFS=0` / `RESULT: PASS`（R3）；
  - 负向：env 未声明 → `PATROL=SKIPPED` 且 token 为 `unknown`（**不是** `0`），且零 gh 调用（R4）。
- 既有 `TEXT_REPORT` 行序断言（#3263 `R1_BODY_ORDER_OK`）保持不变：新 token 追加在 `DB_WRITES` 之后，不插入既有行之间。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 巡检 clean 且先于对账 | `scripts/reconcile-user-cache-cron.sh` | `bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r1`（wrapper → 真实巡检 + clean TSV；fake reconcile 零差异） | 巡检 OK + 零差异 | linux bash | `R1_RUNNER_EXIT=0`、`R1_ORDER=patrol,reconcile`、`R1_PATROL=OK`、`R1_ILLEGAL=0`、`R1_TECH=0`、`R1_PATROL_ARGS_EXPECT_NONE=1`、`R1_PATROL_ARGS_HAS_APPLY=0`、`R1_GH_CALLS=0`、归档 `.txt` 含 `PATROL=OK` | R1 |
| R2 非法行 → 告警含两 token 且对账继续 | `scripts/reconcile-user-cache-cron.sh` | `..._3426.sh r2`（wrapper → 真实巡检 + 脏 TSV：非法 5 行 + 技师 member 1 行；fake reconcile 零差异；同日跑两次） | 巡检 FAIL + 零差异 | linux bash | `R2_RUNNER_EXIT=0`、`R2_ORDER=patrol,reconcile`、`R2_PATROL=FAIL`、正文 `ILLEGAL_RELATION_ROLES=5` 与 `TECH_MEMBER_RELATIONS=1` 各恰一处、`R2_MARKER_WRITTEN=1`、第二次 `R2_SECOND_ISSUE_SOURCE=local-marker` 且 `R2_SECOND_CREATE=0`；子例：建单失败 → `PATROL_ISSUE_CREATE_FAILED=1` + `exit 2` 且归档已写；dry-run → 零写入零 gh 调用 | R2 |
| R3 连接失败显式告警且不执行对账 | `scripts/reconcile-user-cache-cron.sh` | `..._3426.sh r3`（fake 巡检 `exit 2`；另一子例 fake 巡检 rc=0 但缺 token） | 巡检 ERROR | linux bash | `R3_RUNNER_EXIT=2`、`R3_PATROL=ERROR`、`R3_RECONCILE_SKIPPED=1`（order-log 只有 patrol）、`R3_ILLEGAL=unknown`、告警正文含 `PATROL=ERROR` + `PATROL_RC=2` + 原始错误行、`R3_NO_PASS=0`、`R3_MISSING_TOKEN_EXIT=2` | R3 |
| R4 env 未声明 → 显式 SKIPPED（不是 0） | `scripts/reconcile-user-cache-cron.sh` | `..._3426.sh r4`（不注入 `PATROL_BIN`，`env -u BEACONIAM_DB_HOST -u BEACONIAM_DB_USER`；fake reconcile 零差异） | 巡检跳过 | linux bash | `R4_RUNNER_EXIT=0`、`R4_PATROL=SKIPPED`、`R4_SKIP_REASON=iam_env_missing`、`R4_ILLEGAL=unknown`、`R4_TECH=unknown`、`R4_ORDER=reconcile`、`R4_GH_CALLS=0` | R4 |
| R5 既有夹具无回归且冻结文件未改 | `scripts/tests/test_reconcile_user_cache_cron_3426.sh` | `..._3426.sh r5`（`git diff --quiet origin/issue-2625 -- ..._2625.sh`；复跑 2625 r1/r2、2631 h1、3263 r1） | 既有夹具复跑 | linux bash | `R5_HARNESS_2625_UNCHANGED=1`、`R5_2625_R1_EXIT=0`、`R5_2625_R2_EXIT=0`、`R5_2631_H1_EXIT=0`、`R5_3263_R1_EXIT=0` | R5 |
| R6 运维文档口径同步 | `docs/ops/user-cache-reconcile.md` | `..._3426.sh r6`（静态断言） | 静态文本 | 文档 | `R6_DOC_PATROL_WIRING=1`（§3.3/§8.3 提到先巡检）、`R6_DOC_BRANCH_ROWS=4`（OK/FAIL/ERROR/SKIPPED 四态齐）、`R6_DOC_TOKENS=1`（四 token + `PATROL_SKIP_REASON`）、`R6_DOC_MARKER=1`（`.patrol-issue`）、`R6_DOC_ENV_KNOB=1`（`PATROL_BIN`）、`R6_DOC_3263_STRINGS_KEPT=1` | R6 |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 沙箱 HOME + `XDG_STATE_HOME`；fake gh（list=`[]`、create=`777`）；fake reconcile（零差异 tokens）；wrapper 丢弃 runner 参数、改以真实 `scripts/check-iam-relation-roles.sh --iam-fixture tmp/clean.tsv --expect-none` 执行，并写 order-log；`BEACONIAM_DB_HOST=127.0.0.1`+`BEACONIAM_DB_USER=u`（preflight 通过） | `bash scripts/reconcile-user-cache-cron.sh --date 2027-05-01`（经 `r1` 调用） | `docs/evidence/3426/R1-patrol-clean.txt` | `R1_RUNNER_EXIT=0`、`R1_ORDER=patrol,reconcile`、`R1_PATROL=OK`、`R1_ILLEGAL=0`、`R1_TECH=0`、`R1_PATROL_ARGS_EXPECT_NONE=1`、`R1_PATROL_ARGS_HAS_APPLY=0`、`R1_ARCHIVE_PATROL_OK=1` | 把巡检调用删掉/挪到对账之后 → `R1_ORDER` 变 `reconcile` 或 `reconcile,patrol`，`R1_PATROL` 变 `unknown` | `# build=` / `# commit=` / `# dirty=` |
| G0-R2 | 同上；clean TSV 换成脏 TSV（3 列合法 + 5 行非法 role + 1 行 `member` + fn `repair_technician`） | 同上（`r2`，同日跑两次 + 建单失败子例 + dry-run 子例） | `docs/evidence/3426/R2-patrol-violation.txt` | `R2_PATROL=FAIL`、`R2_ILLEGAL=5`、`R2_TECH=1`、`R2_BODY_ILLEGAL=1`、`R2_BODY_TECH=1`、`R2_MARKER_WRITTEN=1`、`R2_SECOND_CREATE=0`、`R2_ALERT_FAIL_EXIT=2`、`R2_ALERT_FAIL_FLAG=1`、`R2_DRY_GH_CALLS=0` | 正文只写「巡检失败」不带 token → `R2_BODY_ILLEGAL`/`R2_BODY_TECH` 变 0；`FAIL` 时中止对账 → `R2_ORDER` 不含 `reconcile` | 同上 |
| G0-R3 | fake 巡检：`echo 'ERROR: iam connection or query failed' >&2; exit 2`；子例 fake 巡检 `exit 0` 但不打印 token | 同上（`r3`） | `docs/evidence/3426/R3-patrol-connect-fail.txt` | `R3_RUNNER_EXIT=2`、`R3_PATROL=ERROR`、`R3_RECONCILE_SKIPPED=1`、`R3_ILLEGAL=unknown`、`R3_BODY_HAS_ERROR=1`、`R3_BODY_HAS_RC=1`、`R3_NO_PASS=0`、`R3_MISSING_TOKEN_EXIT=2` | 把 `exit 2` 当 0 放行（继续对账且 `RESULT: PASS`）→ `R3_RUNNER_EXIT` 变 0、`R3_NO_PASS` 变 1 | 同上 |
| G0-R4 | 不设 `PATROL_BIN`；`env -u BEACONIAM_DB_HOST -u BEACONIAM_DB_USER`；其余同上 | 同上（`r4`） | `docs/evidence/3426/R4-patrol-skip.txt` | `R4_RUNNER_EXIT=0`、`R4_PATROL=SKIPPED`、`R4_SKIP_REASON=iam_env_missing`、`R4_ILLEGAL=unknown`、`R4_TECH=unknown`、`R4_ORDER=reconcile`、`R4_GH_CALLS=0` | 把跳过态写成 `ILLEGAL_RELATION_ROLES=0` → `R4_ILLEGAL` 变 0（冒充「巡检干净」） | 同上 |
| G0-R5 | 仓库内既有夹具（逐字不改）+ `origin/issue-2625` 基线 | `..._3426.sh r5` → 内部调用既有 4 套夹具 | `docs/evidence/3426/R5-regression.txt` | `R5_HARNESS_2625_UNCHANGED=1`、`R5_2625_R1_EXIT=0`、`R5_2625_R2_EXIT=0`、`R5_2631_H1_EXIT=0`、`R5_3263_R1_EXIT=0` | 顺手把 2625 夹具改顺（加 token/env）→ `R5_HARNESS_2625_UNCHANGED` 变 0（并触发 #2631 `regress` 红） | 同上 |
| G0-R6 | `docs/ops/user-cache-reconcile.md` | `..._3426.sh r6`（静态断言） | `docs/evidence/3426/R6-docs.txt` | `R6_DOC_PATROL_WIRING=1`、`R6_DOC_BRANCH_ROWS=4`、`R6_DOC_TOKENS=1`、`R6_DOC_MARKER=1`、`R6_DOC_ENV_KNOB=1`、`R6_DOC_3263_STRINGS_KEPT=1` | 文档只写「已接线」不写四态/ token → `R6_DOC_BRANCH_ROWS` 变 0 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r1 > docs/evidence/3426/R1-patrol-clean.txt 2>&1` | `docs/evidence/3426/R1-patrol-clean.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_RUNNER_EXIT=0`；`R1_ORDER=patrol,reconcile`；`R1_PATROL=OK`；`R1_ILLEGAL=0`；`R1_TECH=0`；`R1_PATROL_ARGS_EXPECT_NONE=1`；`R1_PATROL_ARGS_HAS_APPLY=0`；`R1_ARCHIVE_PATROL_OK=1` | 巡检 clean 时 `PATROL=OK` + 两 token 为 0，且调用顺序为巡检先于对账 | 删除巡检调用或后置 → `R1_ORDER` 不再等于 `patrol,reconcile` | dev |
| R2 | `bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r2 > docs/evidence/3426/R2-patrol-violation.txt 2>&1` | `docs/evidence/3426/R2-patrol-violation.txt` | exit 0；`R2_PATROL=FAIL`；`R2_ILLEGAL=5`；`R2_TECH=1`；`R2_BODY_ILLEGAL=1`；`R2_BODY_TECH=1`；`R2_MARKER_WRITTEN=1`；`R2_SECOND_CREATE=0`；`R2_SECOND_ISSUE_SOURCE=local-marker`；`R2_ALERT_FAIL_EXIT=2`；`R2_ALERT_FAIL_FLAG=1`；`R2_DRY_GH_CALLS=0` | 非法行时告警正文逐字含两个 token 的实际取值；对账继续；同日只建一单 | 正文不含 token → `R2_BODY_ILLEGAL` 或 `R2_BODY_TECH` 变 0；`FAIL` 中止对账 → order-log 缺 `reconcile` | dev |
| R3 | `bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r3 > docs/evidence/3426/R3-patrol-connect-fail.txt 2>&1` | `docs/evidence/3426/R3-patrol-connect-fail.txt` | exit 0（夹具内部断言 runner 退出码）；`R3_RUNNER_EXIT=2`；`R3_PATROL=ERROR`；`R3_RECONCILE_SKIPPED=1`；`R3_ILLEGAL=unknown`；`R3_BODY_HAS_ERROR=1`；`R3_BODY_HAS_RC=1`；`R3_NO_PASS=0`；`R3_MISSING_TOKEN_EXIT=2` | 巡检 `exit 2` 显式告警并非零退出；token 缺省记 `unknown`（`exit 2`） | 把 `exit 2` 当 0 → `R3_RUNNER_EXIT` 变 0；缺 token 放行 → `R3_MISSING_TOKEN_EXIT` 变 0 | dev |
| R4 | `bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r4 > docs/evidence/3426/R4-patrol-skip.txt 2>&1` | `docs/evidence/3426/R4-patrol-skip.txt` | exit 0；`R4_RUNNER_EXIT=0`；`R4_PATROL=SKIPPED`；`R4_SKIP_REASON=iam_env_missing`；`R4_ILLEGAL=unknown`；`R4_TECH=unknown`；`R4_ORDER=reconcile`；`R4_GH_CALLS=0` | 连接 env 未声明时显式跳过（token 为 `unknown`，不是 `0`）且不产生告警调用 | 跳过态写成 0 → `R4_ILLEGAL` 变 0；跳过态仍调 gh → `R4_GH_CALLS` 非 0 | dev |
| R5 | `bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r5 > docs/evidence/3426/R5-regression.txt 2>&1` | `docs/evidence/3426/R5-regression.txt` | exit 0；`R5_HARNESS_2625_UNCHANGED=1`；`R5_2625_R1_EXIT=0`；`R5_2625_R2_EXIT=0`；`R5_2631_H1_EXIT=0`；`R5_3263_R1_EXIT=0` | 冻结夹具逐字未改且既有 4 个分支复跑全绿 | 改动 2625 夹具 → `R5_HARNESS_2625_UNCHANGED` 变 0；运行器回归破坏既有分支 → 对应 `*_EXIT` 非 0 | dev |
| R6 | `bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r6 > docs/evidence/3426/R6-docs.txt 2>&1` | `docs/evidence/3426/R6-docs.txt` | exit 0；`R6_DOC_PATROL_WIRING=1`；`R6_DOC_BRANCH_ROWS=4`；`R6_DOC_TOKENS=1`；`R6_DOC_MARKER=1`；`R6_DOC_ENV_KNOB=1`；`R6_DOC_3263_STRINGS_KEPT=1` | 文档覆盖三态+跳过、四 token、marker、`PATROL_BIN`，且未删除 #3263 断言的既有字符串 | 分支表只写一行或漏 token → `R6_DOC_BRANCH_ROWS`/`R6_DOC_TOKENS` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3426/R1-patrol-clean.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3426/R2-patrol-violation.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3426/R3-patrol-connect-fail.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3426/R4-patrol-skip.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3426/R5-regression.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3426/R6-docs.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- R5 中既有夹具的输出由外层 harness 缩进转述，6 个产物首行仍由外层 harness 打印本单 fix commit（`evidence-artifacts.sh` 要求与 evidence.json 的 build/commit 一致）。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 巡检 token / 退出码契约 | `scripts/check-iam-relation-roles.sh:24-33`、`:177-181`、`:205-215` | `ILLEGAL_RELATION_ROLES` / `TECH_MEMBER_RELATIONS` 逐字 token；`--expect-none` 命中 → `exit 1`；连接/参数/fixture 失败 → `exit 2`/`3` |
| 运行器插入点与既有基础设施 | `scripts/reconcile-user-cache-cron.sh:29,113,136-150,167-177,222-257,360-377` | 见现状核对 |
| 冻结夹具与守卫 | `scripts/tests/test_reconcile_user_cache_cron_2631.sh:24,403-440` | `HARNESS_DIFF_NON_DATE_LINES=0`、`HARNESS_ASSERT_PARITY` |
| 既有夹具 env | `..._2625.sh:211-220`、`..._2631.sh:175`、`..._3254.sh:181-190` | 不导出 IAM HOST/USER |
| 上游验收口径 | #3285（Ops-Followup）、#3257 §3.3 迁移表 | 「对账前先跑巡检；token 进告警正文」 |
| 文档口径 | `docs/ops/user-cache-reconcile.md:146-160,227-230,309-329,331-369,371-392` | 待补四态行 / marker / token 说明 |

**差异核对与损坏输入拒绝**

- 巡检输出只按逐字 token 解析（`ILLEGAL_RELATION_ROLES=` / `TECH_MEMBER_RELATIONS=`），不解析人类可读句；token 缺失或非数字一律 `unknown` + `PATROL=ERROR`（fail-closed），**禁止**填 `0`。
- `PATROL=ERROR` 时 `DIFFS` 必须打印 `unknown`（对账未跑，禁止 `DIFFS=0`）。
- 新 token 追加在 `TEXT_REPORT` 的 `DB_WRITES` 之后，保持 #3263 既有行序断言。
- 新 token 名与既有 token 不冲突：`grep -n '^PATROL\|ILLEGAL_RELATION_ROLES\|TECH_MEMBER_RELATIONS' scripts/reconcile-user-cache-cron.sh` 变更前应 0 命中（实施时先核对再插入，避免覆盖同名变量）。
- 新夹具全离线：沙箱 `HOME` + `XDG_STATE_HOME` + fake `gh` + fake reconcile + 内联 TSV；不读真实库、不发真实 Issue。R4 用 `env -u` 显式剔除 IAM 连接变量，避免宿主 shell 残留导致假绿/假红。
- 巡检调用只读：静态断言 `R1_PATROL_ARGS_HAS_APPLY=0` 固定「运行器永不传 `--apply`」。

**工具预检（light 边界）**

- 只读工具：`gh issue view`、`git grep/show/log/status`、`grep`、`sed`、`awk`、`jq`、`select-checks.sh`、`plan-lint.sh`、`contract-tokens.sh`。
- 本机只读复现：`BEACONIAM_DB_NAME=beaconiam_x bash scripts/check-iam-relation-roles.sh --expect-none` → `ERROR: missing env BEACONIAM_DB_HOST` + `RC=2`（D5 的直接依据）。

## Decision Lock

| # | 决定 | 责任人 | 锁定条件 / 未锁定时的处理 |
|---|---|---|---|
| DL-1 | 巡检 `FAIL` 继续对账（数据不丢），`ERROR` 不继续（避免双告警） | architect | 已锁定（D4）；`/work` 若发现对账与巡检前置不一致 → `plan_gap` 回退，不自行改口径 |
| DL-2 | env 未声明时 `PATROL=SKIPPED`（显式，非 0） | architect | 已锁定（D5）；若审计认为应 fail-closed，需先解冻 #2631 守卫（验收工具规则变更，另立 Issue） |
| DL-3 | 巡检告警单标题/标签/去重 marker | architect | 已锁定（D3）：`[Ops] IAM 关系角色巡检异常 <date>` + 仅 `waitForConfirm` + `.<date>.patrol-issue` |
| DL-4 | `WARN:CHECK_UNKNOWN_TAG status:todo` | architect | 已登记（见计划头）；不改 selector |
| DL-5 | `WARN:CHECK_CAP` 被截断模块 | architect | 已登记；`silent-error-check` 的意图内联到 D3/D4 + R3 负例 |
| DL-6 | 宿主安装副本同步 / 真实定时器日志回执 | ops（#3285） | **未锁定**，不在本单范围（Out of Scope）；本单只交付仓库侧接线与离线证据 |
| DL-7 | contract-check 内联最小步骤 | architect | 无 API/模型/枚举/迁移变更；只核对「调用只读脚本 + token 解析 + 告警正文」 |

## Out of Scope

- 修改 `scripts/check-iam-relation-roles.sh` 的判定口径 / 4 值集合 / `TECH_MEMBER_RELATIONS` 定义（owner #3257）。
- 宿主安装副本（`/root/tuneloop-tools/scripts`）同步、`VERSION` 文件、真实定时器执行日志回执（归 #3285）。
- 存量 5 行非法关系角色的迁移与 `--apply` 写通道（#3257 / #2624，需 Owner 授权）。
- 修改 `scripts/tests/test_reconcile_user_cache_cron_{2625,2631,3254,3263}.sh`（冻结夹具；R5 证明未改）。
- 把巡检并入对账工具的 `REQUIRED_TOKENS` / `DIFFS` 求和（口径 owner #2623；本单只做调度层告警）。
- 英文文档镜像（`docs/en/ops/` 未镜像 `user-cache-reconcile.md`；本单沿用仓库现状）。

### Workload

- Size: M
- Basis: 3 个改动文件（运行器 + 新夹具 + 运维文档）+ 6 条证据行（含 4 个分支与 2 个负例子例）+ 1 个新告警通道（marker/去重）+ 无 migration、无外部依赖
- Confidence: high

### Files（变更文件清单）

- `scripts/reconcile-user-cache-cron.sh`
- `scripts/tests/test_reconcile_user_cache_cron_3426.sh`
- `docs/ops/user-cache-reconcile.md`
- `docs/evidence/3426/plan.md`
- `docs/evidence/3426/R1-patrol-clean.txt`
- `docs/evidence/3426/R2-patrol-violation.txt`
- `docs/evidence/3426/R3-patrol-connect-fail.txt`
- `docs/evidence/3426/R4-patrol-skip.txt`
- `docs/evidence/3426/R5-regression.txt`
- `docs/evidence/3426/R6-docs.txt`
- `docs/evidence/3426/evidence.json`
- `docs/evidence/3426/pre-ready-3426.json`

## 实施顺序（`/work` 照此执行）

1. 运行器：新增 `PATROL_BIN` 与巡检段（D1）；`emit_tokens` / `TEXT_REPORT` 扩 token（D2）；巡检告警 + `finish()`（D3）。
2. 新夹具 `scripts/tests/test_reconcile_user_cache_cron_3426.sh`（r1–r6），逐行复跑并生成 R1–R6 产物。
3. 文档 §3.3 / §8.2 / §8.3 / §8.4 / 夜报 token 段（D6）。
4. `bash -n scripts/reconcile-user-cache-cron.sh scripts/tests/test_reconcile_user_cache_cron_3426.sh` + R1–R6 全绿。
5. 写 `docs/evidence/3426/evidence.json` + 跑 `pre-ready-check.sh`（产物 `docs/evidence/3426/pre-ready-3426.json`）。

*Model: deepseek/deepseek-flash*

