## Accepted Plan (Rev 2)

Issue: #3263 — [Follow-up] 调度报表未并入 PLATFORM_ADMIN token
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,followup:acceptance" --files "scripts/reconcile-user-cache-cron.sh,scripts/tests/test_reconcile_user_cache_cron_3263.sh,docs/ops/user-cache-reconcile.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` 与 `WARN:CHECK_UNKNOWN_TAG followup:acceptance`：两者都不在 `prompts/checks/index.tsv`，按 #3259 先例在此显式登记（不静默忽略）。
> - `contract-check`：本单无 API / 模型 / 枚举 / 迁移变更，只改运行器报表口径与文档，按内联最小步骤核对（见 Decision Lock D-6）。
> - `external-api-check`：本单不新增任何外部 API / DB 调用；运行器仍只调用 `gh`（已有）与只读对账脚本。
> - light 边界：只读 `gh issue view` / `git show|log|status` / `grep` / `sed` / `jq`；未跑测试、未跑全量 pre-ready、未创建 worktree。证据由 `/work` 在 heavy worker 生成。

## Rev 2 变更（相对 Rev 1）

- **唯一变更**：`## Verification Matrix` 的「变更点」列首 token 由 `D1` / `D2` / `D3` / `D5` / 无编号 改为与 `### Evidence Contract` 行 ID 一致的 `R1`…`R7`；行文描述逐字保留。
- **原因（plan gap，Issue 评论 #2）**：`matrix_parser.sh --mode rows` 以首列首个 token 作为 row key，`render-report.sh:129-148` 用它到 `evidence.json` 的 `rows[].id` 查状态；Rev 1 的 `D1`/`D2`/… 查不到 → Work Summary 的 `### Matrix n/n` 一律渲染为 `MISSING`，`pre-ready-check.sh` **P2** 判 `row has no status cell`。
- Rev 1 中 `D1` 出现两次（报表可见行 + 零差异夜报行），本次分别为 `R1` / `R4`，首列键不再重复。
- 除首列键名外，Verification Matrix 行文、G0、Evidence Contract、Files、实现口径**逐字不变**；`evidence.json` 的 `rows[].id` 本就是 `R1`…`R7`，证据产物无需重做。

## 现状核对（只读）

基线：`origin/develop` = `375a481a8`（与本地 HEAD 一致）。行号均以该基线为准。

| 事实 | 位置 | 说明 |
|---|---|---|
| 运行器必需 token 集不含 `PLATFORM_ADMIN` | `scripts/reconcile-user-cache-cron.sh:309-314` | `REQUIRED_TOKENS` 只有 11 个旧 token，缺失即 `handle_failure "missing token <t>"`；该集合是 fail-closed 闸门 |
| 夜报文本集不含 `PLATFORM_ADMIN` | `scripts/reconcile-user-cache-cron.sh:323-330` | `TEXT_REPORT` 逐行打印 17 个 token，缺 `PLATFORM_ADMIN` → 归档 `.txt` 与差异单正文都看不到该计数 |
| 工具侧恒产出该 token | `scripts/reconcile-user-cache.sh:866-873`（`TOKEN_ORDER` 含 `PLATFORM_ADMIN`）、`:880-891`（`token_value` 缺省 `0`） | 工具输出本身没有缺口（#3259 R1 已证 `PLATFORM_ADMIN=1`） |
| 文档已登记该缺口 | `docs/ops/user-cache-reconcile.md:102-104` | 「`PLATFORM_ADMIN` 目前只出现在工具输出…调度报表（`REQUIRED_TOKENS` / 告警正文）尚未并入该 token…（跟进项另立 Issue）」= 本单 |
| 文档 §5 输出契约 | `docs/ops/user-cache-reconcile.md:150`、`:160` | 文本输出「逐字锁定」样例已含 `PLATFORM_ADMIN=<n>`；未说明夜报是否沿用同一 token 集 |
| #2625 夹具的 fake 工具 | `scripts/tests/test_reconcile_user_cache_cron_2625.sh:196-206` | fake reconcile 的 `zero_tokens` / `diff_tokens` **不含** `PLATFORM_ADMIN` |
| #2631 夹具的 fake 工具 | `scripts/tests/test_reconcile_user_cache_cron_2631.sh:150-151` | 同上，不含 `PLATFORM_ADMIN` |
| #2631 regress 守卫（关键约束） | `scripts/tests/test_reconcile_user_cache_cron_2631.sh:24`（`BASE_REF=origin/issue-2625`）、`:413-440` | 对 `origin/issue-2625` 版本的 2625 夹具做 diff，**非日期/注释行必须为 0**（`HARNESS_DIFF_NON_DATE_LINES=0`）→ 任何对 `..._2625.sh` 的功能性改动都会让该守卫变红 |
| #2631 守卫已验收为证据 | `docs/evidence/2631/R6-regression-2625.txt`、`docs/evidence/2631/plan.md:165` | R6 合同行冻结了 `HARNESS_DIFF_NON_DATE_LINES=0`；#2631 自己改 2625 夹具时也只做「日期隔离」（提交 `b8dbb13e5`）以守住该断言 |

**结论**：字面「把 `PLATFORM_ADMIN` 加入 `REQUIRED_TOKENS` 并硬失败」会直接让 `test_reconcile_user_cache_cron_2625.sh` 的 `r2`/`r3` 与 #2631 的 `regress` 行变红；而修改 `..._2625.sh` 夹具又违反 #2631 冻结守卫。因此本单采用 **「并入必需集 + 缺失显式降级（unknown，不冒充 0）」**，并把「升级为硬失败」列为 Out of Scope（需先调整 #2631 守卫基线，属验收工具规则变更，另立 Issue）。

## 变更设计（实现前锁定）

### D1 报表 token 集并入 `PLATFORM_ADMIN`（位置固定）

- `TEXT_REPORT` 的 token 列表在 `MEMBER_ONLY` 之后、`IAM_MISSING` 之前插入 `PLATFORM_ADMIN`（与工具 `TOKEN_ORDER`（`reconcile-user-cache.sh:866-873`）及文档 §5 样例顺序逐字一致）。
- 零差异夜报归档（`.txt`）与有差异单正文引用**同一个** `TEXT_REPORT`，因此一处修改同时覆盖两条路径；归档 `.json` 是工具原始 JSON，本来就含该 token。
- `DIFFS` 求和恒等式**不变**：`PLATFORM_ADMIN` 是只计数类别，不进入六类差异（文档 `:160` 已锁定）。

### D2 缺失时显式降级（不冒充 0、不静默）

- `REQUIRED_TOKENS` 追加 `PLATFORM_ADMIN`（字面满足跟进项要求的 token 集包含关系）。
- 取值：`jq -r '.tokens.PLATFORM_ADMIN // "unknown"'`；空串同样落 `unknown`。
- 缺失（旧工具，未同步 `/root/tuneloop-tools/scripts`）时：`PLATFORM_ADMIN_MISSING=1`，报表行 `PLATFORM_ADMIN=unknown`，差异单正文追加一行升级提示（说明需与运行器同批覆盖 `scripts/`）。
- `emit_tokens` 新增 `PLATFORM_ADMIN=<值>` 与 `PLATFORM_ADMIN_MISSING=<0|1>`，供证据与夜间日志观测。
- 不写 `0`：`0` 会被读成「已排除的平台管理员=0」，与「工具没给」混淆。

### D3 其余必需 token 仍 fail-closed（本单不放宽闸门）

- 缺失分支只对 `PLATFORM_ADMIN` 生效；`MEMBER_ONLY` / `ROLE_MISMATCH` 等既有 token 缺失仍走 `handle_failure "reconcile output missing token <t>"` → `RESULT: FAIL` + 建失败单 + `exit 2`。
- 负例夹具（`r3`）固定该行为，防止「并入新 token」时误把整条闸门改成 permissive。

### D4 为什么不硬失败（决策与约束证据）

| 方案 | 后果 | 结论 |
|---|---|---|
| 硬失败 + 改 `test_reconcile_user_cache_cron_2625.sh` 夹具（加 token） | 2625 `r2`/`r3` 恢复绿，但 #2631 `regress` 的 `HARNESS_DIFF_NON_DATE_LINES=0` 变红（冻结证据失效） | 不可用 |
| 硬失败 + 同时改 #2631 守卫（只比较断言行） | 属**验收工具规则变更**，与「Acceptance-rule independence」（同单不得为适配实现改验收规则）冲突 | 不可用（另立 Issue） |
| **并入必需集 + 缺失降级为 `unknown` 且显式告警**（本计划） | 夜报可见真实计数；旧工具不会伪造 `0`，也不会静默 | 采用 |

### D5 文档

- `docs/ops/user-cache-reconcile.md:102-104`：把「尚未并入该 token」改为「调度报表已并入（#3263）」+ 降级语义（`unknown` / `PLATFORM_ADMIN_MISSING`）+ 「其余 token 缺失仍失败」。
- `docs/ops/user-cache-reconcile.md` §5（`:160` 段后）：补一句说明夜报归档与差异单正文沿用同一 token 集，因此同样含 `PLATFORM_ADMIN`。

### D6 工具与其它脚本零改动

- `scripts/reconcile-user-cache.sh` 不改（已恒输出该 token）；`REQUIRED_TOKENS` 是运行器侧的契约，不复制工具判定逻辑。
- 不新增后端代码、枚举、迁移；`#2624`（修复流程）与 `apply` 路径不受影响。

## 语义变更：被翻转的既有断言

- 本单**不翻转**任何既有断言，也不修改既有夹具：`test_reconcile_user_cache_cron_2625.sh` 与 `test_reconcile_user_cache_cron_2631.sh` 保持逐字不变（R6/R7 行用「回归通过」证明），因此 #2631 `R6` 的 `HARNESS_ASSERT_PARITY=1` 与 `HARNESS_DIFF_NON_DATE_LINES=0` 继续成立。
- 新增语义只有两条，均由新夹具正负例固定：
  - 正向：工具给出 `PLATFORM_ADMIN=1` → 报表（归档 / 差异单正文）出现同一数值 `1`（R1、R4）。
  - 负向：工具没有该 token → 记 `unknown` 且 `PLATFORM_ADMIN_MISSING=1`，**不得**出现 `PLATFORM_ADMIN=0`（R2）；其余 token 缺失仍 `exit 2`（R3）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 报表可见 `PLATFORM_ADMIN` | `scripts/reconcile-user-cache-cron.sh` | `scripts/tests/test_reconcile_user_cache_cron_3263.sh r1`（fake 工具 `PLATFORM_ADMIN=1` + 1 条 `TENANT_MISMATCH`） | 有差异实跑 | linux bash | 差异单正文与归档 `.txt` 各恰一处 `PLATFORM_ADMIN=1`；位于 `MEMBER_ONLY` 之后、`IAM_MISSING` 之前；`PLATFORM_ADMIN_MISSING=0`；退出码 0 | R1 |
| R2 旧工具缺失显式降级 | `scripts/reconcile-user-cache-cron.sh` | `..._3263.sh r2`（fake 工具无 `PLATFORM_ADMIN` 键 + 1 条差异） | 有差异实跑 | linux bash | 退出码 0（不硬失败）；报表行 `PLATFORM_ADMIN=unknown`；`PLATFORM_ADMIN_MISSING=1`；正文含升级提示；正文**不含** `PLATFORM_ADMIN=0` | R2 |
| R3 其余 token 仍 fail-closed | `scripts/reconcile-user-cache-cron.sh` | `..._3263.sh r3`（fake 工具缺 `MEMBER_ONLY`） | 有差异实跑 | linux bash | 退出码 2；输出含 `missing token MEMBER_ONLY`；建 `[Ops] 用户缓存对账失败` 单；**未**建差异单 | R3 |
| R4 零差异夜报归档含该计数 | `scripts/reconcile-user-cache-cron.sh` | `..._3263.sh r4`（fake 工具零差异 + `PLATFORM_ADMIN=2`） | 无差异实跑 | linux bash | 退出码 0；`GH_CALLS=0`；归档 `.txt` 含 `PLATFORM_ADMIN=2`；归档 `.json` 的 `tokens.PLATFORM_ADMIN=2` | R4 |
| R5 文档口径同步 | `docs/ops/user-cache-reconcile.md` | `..._3263.sh r5`（静态断言） | 静态文本 | 文档 | 含「调度报表已并入」与 `PLATFORM_ADMIN_MISSING`/`unknown`；旧「尚未并入该 token」表述 0 处；§5 说明夜报沿用同一 token 集 | R5 |
| R6 无回归（#2625 运行器） | `scripts/tests/test_reconcile_user_cache_cron_3263.sh` | `..._3263.sh r6`（内部调用既有 #2625 夹具 r2，既有文件不改） | 有差异实跑 | linux bash | 既有 #2625 `r2` 仍 `TEST_EXIT=0` 且 `RESULT: PASS`（夹具未改、断言未放宽） | R6 |
| R7 无回归（#2631 升级去重） | `scripts/tests/test_reconcile_user_cache_cron_3263.sh` | `..._3263.sh r7`（内部调用既有 #2631 夹具 h1，既有文件不改） | 同日两次有差异实跑 | linux bash | 既有 #2631 `h1` 仍 `TEST_EXIT=0`；`H1_RUN1_ESCALATED=1`、`H1_RUN2_ESCALATE_COMMENTS=0` | R7 |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 沙箱 HOME + `XDG_STATE_HOME`；fake `gh`（list=`[]`、create=`777`）；fake 工具 `PLATFORM_ADMIN=1`、`TENANT_MISMATCH=1` + 1 行明细 | `bash scripts/reconcile-user-cache-cron.sh --date 2027-04-01`…（经 `r1` 调用） | `docs/evidence/3263/R1-report-token.txt` | `R1_RUNNER_EXIT=0`、`R1_ALERT_BODY_ADMIN=1`、`R1_ARCHIVE_ADMIN=1`、`R1_ADMIN_MISSING=0`、`R1_BODY_ORDER_OK=1` | 报表 token 集不插入 `PLATFORM_ADMIN` → `R1_ALERT_BODY_ADMIN` 与 `R1_ARCHIVE_ADMIN` 变 0 | `# build=` / `# commit=` / `# dirty=` |
| G0-R2 | 同上，fake 工具 token JSON **无** `PLATFORM_ADMIN` 键 | 同上（`r2`） | `docs/evidence/3263/R2-legacy-degrade.txt` | `R2_RUNNER_EXIT=0`、`R2_VALUE_UNKNOWN=1`、`R2_BODY_UNKNOWN=1`、`R2_MISSING_FLAG=1`、`R2_NOT_ZERO=1` | 缺 token 时硬失败 → `R2_RUNNER_EXIT` 取 2；填充默认 `0` → `R2_NOT_ZERO` 变 0 | 同上 |
| G0-R3 | 同上，fake 工具缺 `MEMBER_ONLY`（保留 `PLATFORM_ADMIN`） | 同上（`r3`） | `docs/evidence/3263/R3-required-token-control.txt` | `R3_RUNNER_EXIT=2`、`R3_REASON_MEMBER_ONLY=1`、`R3_FAILURE_ISSUE=1`、`R3_DIFF_ISSUE_CREATED=0` | 把整条闸门改成 permissive（缺失不失败）→ `R3_RUNNER_EXIT` 变 0 且 `R3_FAILURE_ISSUE` 变 0 | 同上 |
| G0-R4 | 同上，fake 工具零差异且 `PLATFORM_ADMIN=2` | 同上（`r4`） | `docs/evidence/3263/R4-zero-diff-report.txt` | `R4_RUNNER_EXIT=0`、`R4_GH_CALLS=0`、`R4_ARCHIVE_ADMIN=2`、`R4_ARCHIVE_JSON_ADMIN=2` | 只在差异路径插入该行 → `R4_ARCHIVE_ADMIN` 变 0（夜报无该计数） | 同上 |
| G0-R5 | 仓库内文档 `docs/ops/user-cache-reconcile.md` | `r5`（静态断言） | `docs/evidence/3263/R5-docs.txt` | `R5_DOC_CRON_TOKEN=1`、`R5_DOC_STALE_GAP_GONE=1`、`R5_DOC_DEGRADE=1` | 文档保留「尚未并入该 token」→ `R5_DOC_STALE_GAP_GONE` 变 0 | 同上 |
| G0-R6 | 既有 #2625 夹具（逐字未改） | `r6` → `scripts/tests/test_reconcile_user_cache_cron_2625.sh r2` | `docs/evidence/3263/R6-regress-2625.txt` | `R6_2625_R2_EXIT=0`、`R6_2625_RESULT_PASS=1` | 改坏 2625 夹具或其断言 → `R6_2625_R2_EXIT` 非 0 | 同上 |
| G0-R7 | 既有 #2631 夹具（逐字未改） | `r7` → `scripts/tests/test_reconcile_user_cache_cron_2631.sh h1` | `docs/evidence/3263/R7-regress-2631.txt` | `R7_2631_H1_EXIT=0`、`R7_2631_RUN1_ESCALATED=1`、`R7_2631_RUN2_COMMENTS=0` | 运行器改动破坏同日去重 → `R7_2631_RUN2_COMMENTS` 变 1 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r1 > docs/evidence/3263/R1-report-token.txt 2>&1` | `docs/evidence/3263/R1-report-token.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PLATFORM_ADMIN=1`；`R1_RUNNER_EXIT=0`；`R1_ALERT_BODY_ADMIN=1`；`R1_ARCHIVE_ADMIN=1`；`R1_ADMIN_MISSING=0`；`R1_BODY_ORDER_OK=1` | 报表与差异单正文各恰一处该计数（值 1），且行序在 `MEMBER_ONLY` 之后、`IAM_MISSING` 之前 | 报表 token 集不插入 `PLATFORM_ADMIN` → 正文与归档计数变 0 | dev |
| R2 | `bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r2 > docs/evidence/3263/R2-legacy-degrade.txt 2>&1` | `docs/evidence/3263/R2-legacy-degrade.txt` | exit 0；`PLATFORM_ADMIN_MISSING=1`；`R2_RUNNER_EXIT=0`；`R2_VALUE_UNKNOWN=1`；`R2_BODY_UNKNOWN=1`；`R2_MISSING_FLAG=1`；`R2_NOT_ZERO=1` | 缺 token 时不失败，报表行取值 unknown（非数字），并显式标记缺失 | 缺 token 时硬失败 → 退出码变 2；未知填成零值 → `R2_NOT_ZERO` 取 0 | dev |
| R3 | `bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r3 > docs/evidence/3263/R3-required-token-control.txt 2>&1` | `docs/evidence/3263/R3-required-token-control.txt` | 退出码 2；输出含 `missing token MEMBER_ONLY`；`R3_RUNNER_EXIT=2`；`R3_REASON_MEMBER_ONLY=1`；`R3_FAILURE_ISSUE=1`；`R3_DIFF_ISSUE_CREATED=0` | 缺既有必需 token 仍 fail-closed：建失败单、不建差异单、退出码 2 | 闸门改成 permissive → 退出码取 0 且不再建失败单 | dev |
| R4 | `bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r4 > docs/evidence/3263/R4-zero-diff-report.txt 2>&1` | `docs/evidence/3263/R4-zero-diff-report.txt` | exit 0；`PLATFORM_ADMIN=2`；`R4_RUNNER_EXIT=0`；`R4_GH_CALLS=0`；`R4_ARCHIVE_ADMIN=2`；`R4_ARCHIVE_JSON_ADMIN=2` | 零差异夜报归档文本与 JSON 都带该计数（值 2），且零 GH 调用 | 只在差异路径插入该行 → 归档文本计数变 0（夜报无该数） | dev |
| R5 | `bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r5 > docs/evidence/3263/R5-docs.txt 2>&1` | `docs/evidence/3263/R5-docs.txt` | `R5_DOC_CRON_TOKEN=1`；`R5_DOC_STALE_GAP_GONE=1`；`R5_DOC_DEGRADE=1` | 文档含「调度报表已并入」与降级 token 说明；旧「尚未并入该 token」表述 0 处 | 文档保留旧缺口表述 → `R5_DOC_STALE_GAP_GONE` 取 0 | dev |
| R6 | `bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r6 > docs/evidence/3263/R6-regress-2625.txt 2>&1` | `docs/evidence/3263/R6-regress-2625.txt` | 既有 #2625 夹具 r2 复跑绿（夹具逐字未改）；`R6_2625_R2_EXIT=0`；`R6_2625_RESULT_PASS=1` | 既有 2625 差异分支夹具全绿，断言未放宽 | 改坏 2625 夹具或其断言 → 复跑退出码非 0 | dev |
| R7 | `bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r7 > docs/evidence/3263/R7-regress-2631.txt 2>&1` | `docs/evidence/3263/R7-regress-2631.txt` | 既有 #2631 夹具 h1 复跑绿（同日去重仍成立）；`R7_2631_H1_EXIT=0`；`R7_2631_RUN1_ESCALATED=1`；`R7_2631_RUN2_COMMENTS=0` | 首次升级 1 条、同日重跑 0 条评论 | 破坏同日去重 → `R7_2631_RUN2_COMMENTS` 取 1 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3263/R1-report-token.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3263/R2-legacy-degrade.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3263/R3-required-token-control.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3263/R4-zero-diff-report.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3263/R5-docs.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3263/R6-regress-2625.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3263/R7-regress-2631.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- R6/R7 的 provenance 由外层 harness（`test_reconcile_user_cache_cron_3263.sh`）打印，被调用的既有 harness 输出缩进转述，因此 7 个产物首行都指向本单 fix commit（`evidence-artifacts.sh` 要求与 evidence.json 的 build/commit 一致）。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 运行器报表口径 | `scripts/reconcile-user-cache-cron.sh:309-330` | 见现状核对 |
| 工具 token 全集与顺序 | `scripts/reconcile-user-cache.sh:866-891` | `PLATFORM_ADMIN` 在 `TOKEN_ORDER` 内、`token_value` 缺省 `0` |
| 文档 §3.2 / §5 | `docs/ops/user-cache-reconcile.md:89-104`、`:132-165` | 缺口文字与输出样例 |
| 既有夹具 | `scripts/tests/test_reconcile_user_cache_cron_2625.sh:196-206`、`..._2631.sh:150-151` | fake 工具 token JSON（均无 `PLATFORM_ADMIN`） |
| #2631 冻结守卫 | `scripts/tests/test_reconcile_user_cache_cron_2631.sh:24`、`:413-440`；`docs/evidence/2631/plan.md:165` | `HARNESS_DIFF_NON_DATE_LINES=0` 与 `HARNESS_ASSERT_PARITY=1` |
| 上游结论 | #3259（`status:done`）与 `docs/evidence/3259/R1-platform.txt` | 工具侧 `PLATFORM_ADMIN=1` 已证 |

**差异核对与损坏输入拒绝**

- 报表 token 顺序必须与工具 `TOKEN_ORDER` 一致：`MEMBER_ONLY` → `PLATFORM_ADMIN` → `IAM_MISSING`；顺序反了由 `R1_BODY_ORDER_OK` 判红（不靠人工读）。
- `PLATFORM_ADMIN` 缺失/空串一律落 `unknown`（`jq // "unknown"` + 空串兜底）；**禁止**写 `0`。
- 降级只对 `PLATFORM_ADMIN` 生效；其余 token 缺失仍 `handle_failure`，由 `r3` 固定。
- `DIFFS` 求和公式不动（`PLATFORM_ADMIN` 不计入差异）；改公式会让 `r1` 的差异单变成「无差异归档」而判红。
- 新 harness 全部离线：沙箱 `HOME` + `XDG_STATE_HOME` + fake `gh`；不读真实库、不发真实 Issue；`r6`/`r7` 只调用仓库内既有离线 harness。
- 既有夹具**逐字不改**（`git status` 中不得出现 `..._2625.sh` / `..._2631.sh`），否则 #2631 `R6` 冻结断言失效。

**工具预检（light 边界）**

- 只读工具：`gh issue view`、`git show/log/status`、`grep`、`sed`、`jq`、`select-checks.sh`、`plan-lint.sh`、`contract-tokens.sh`。
- 无 AST/扫描器产物需求（shell + 文档），未执行 `psql`、未跑 `go`/`npm`、未创建 worktree。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 报表 token 集 | `TEXT_REPORT` 在 `MEMBER_ONLY` 之后插入 `PLATFORM_ADMIN`，与工具 `TOKEN_ORDER` 逐字同序 | architect | 本计划 accept | 顺序漂移 → `R1_BODY_ORDER_OK=0` 判红 |
| D-2 缺失语义 | 缺失/空 → `unknown` + `PLATFORM_ADMIN_MISSING=1` + 正文升级提示；**不冒充 0、不静默** | architect | 本计划 accept | 写 `0` → `R2_NOT_ZERO=0` 判红 |
| D-3 闸门范围 | 降级只对 `PLATFORM_ADMIN` 生效；其余必需 token 缺失仍 `exit 2` + 失败单 | architect | 本计划 accept | 放宽为 permissive → `R3_*` 判红 |
| D-4 既有夹具不动 | `test_reconcile_user_cache_cron_2625.sh` / `..._2631.sh` 逐字不变；#2631 `R6`（`HARNESS_DIFF_NON_DATE_LINES=0`、`HARNESS_ASSERT_PARITY=1`）继续成立 | architect | 本计划 accept（依据 `docs/evidence/2631/plan.md:165`） | 改动夹具 → #2631 R6 失效，本单不得 ready |
| D-5 硬失败升级 | 「缺失即失败」不在本单；需先调整 #2631 regress 守卫基线（验收工具规则变更），另立 Issue | architect | 本计划 accept（Out of Scope 已登记） | 本单直接改守卫 → 违反 Acceptance-rule independence |
| D-6 无契约/迁移变更 | 不改 API / 模型 / 枚举 / 迁移 / 后端代码；不改对账工具本身 | architect | 已核对 `git show origin/develop:...` 只读 | 若实现需要改工具 → 本计划失效，回 Architect |

## Out of Scope

- 把 `PLATFORM_ADMIN` 缺失从「显式降级」升级为「缺失即失败」——需先调整 #2631 regress 守卫（比较断言行而非全文件），属验收工具规则变更，另立 Issue。
- 修改 `scripts/reconcile-user-cache.sh`（工具侧判定/输出已满足；本单只消费）。
- `scripts/tests/test_reconcile_user_cache_cron_2625.sh`、`..._2631.sh` 的任何改动（含夹具补 token）。
- 升级评论（`ESCALATE_REASON`）正文并入 `PLATFORM_ADMIN`：该评论只承载六类可报告差异的升降比较，只计数类别不参与。
- 目标机 `/root/tuneloop-tools/scripts/` 的实际覆盖与首夜验证（部署侧，#2630 跟踪）。
- `#2624` 修复流程与 `--apply` 路径。

## Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 运行器修复 | `scripts/reconcile-user-cache-cron.sh` |
| 新增测试 | `scripts/tests/test_reconcile_user_cache_cron_3263.sh` |
| 文档 | `docs/ops/user-cache-reconcile.md` |
| 计划 | `docs/evidence/3263/plan.md` |
| 证据 | `docs/evidence/3263/R1-report-token.txt` |
| 证据 | `docs/evidence/3263/R2-legacy-degrade.txt` |
| 证据 | `docs/evidence/3263/R3-required-token-control.txt` |
| 证据 | `docs/evidence/3263/R4-zero-diff-report.txt` |
| 证据 | `docs/evidence/3263/R5-docs.txt` |
| 证据 | `docs/evidence/3263/R6-regress-2625.txt` |
| 证据 | `docs/evidence/3263/R7-regress-2631.txt` |
| 证据元数据 | `docs/evidence/3263/evidence.json` |
| gate 报告 | `docs/evidence/3263/pre-ready-3263.json` |

### Workload

- Size: S
- Basis: 1 个 shell 运行器（3 处：`REQUIRED_TOKENS` / `TEXT_REPORT` / 正文提示与 `emit_tokens`）+ 1 个离线 harness（7 行）+ 1 个文档（2 段）+ 7 行证据；无迁移、无外部依赖
- Confidence: high

## Dependencies

- #3259

## 前置与部署约束

- 前置 #3259（`status:done`）：`PLATFORM_ADMIN` 已由 `scripts/reconcile-user-cache.sh` 产出，本单只消费，不依赖其未合入改动。
- 约束：#2631 的冻结守卫（`docs/evidence/2631/plan.md` R6）决定本单不得改既有夹具；如需硬失败，另立 Issue。
- 部署侧：#2630（宿主落位）——覆盖 `/root/tuneloop-tools/scripts/` 时运行器与工具必须同批升级。

## Rev 2 落地步骤（/work 起点）

计划修订后仅需机械刷新，不需重做实现与证据：

1. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3263 --fresh` → `E_PLAN_STALE` 属预期，按 `REFRESH:` 提示把最新 Accepted Plan 评论逐字落到 `docs/evidence/3263/plan.md`。
2. 同步 `docs/evidence/3263/evidence.json` 的 `plan_sha256` 为新 `plan.md` 的 sha256（`pre-ready` P12 会比对；`rows` / `build` / `commit` 保持不变，fix commit 仍是 `f73dbcbef`）。
3. 用 `render-report.sh` 重新生成 Work Summary（`### Matrix n/n` 行键随 Rev 2 变为 `R1`…`R7`）。
4. 重跑 gate 产出 `docs/evidence/3263/pre-ready-3263.json`，`RESULT: PASS` 后统一提交 `plan.md` + `evidence.json` + gate 报告，再进 `status:ready`。
5. r1–r7 的断言与红证明（负例）已随 `3d2e1b983` 入库，本轮不需要重跑；若 gate 要求复跑，命令与期望值以 `### Evidence Contract` 为准。

*Model: deepseek/deepseek-flash*


