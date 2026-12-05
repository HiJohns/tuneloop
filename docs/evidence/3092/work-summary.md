# Work Summary — #3092（P2-B4 顾客可见英文 message：public 家族残留）

## Plan source（plan-freshness）

| 项 | 值 |
|---|---|
| Accepted Plan 评论 id | IC_kwDORm6ATM8AAAABuwa5Bg |
| 评论 createdAt / updatedAt | 2026-12-05T05:36:10Z / 无编辑（updatedAt 为 null） |
| docs/evidence/3092/plan.md sha256 | 44e499a6778f84a9df7ce652b6d9d9cfe44683f30ef187db61e4b78cc4ab115a |
| plan-source.sh --issue 3092 --fresh | PLAN_SOURCE: FRESH sha=44e499a6… |
| fix commit | 800371bbd82101868406369f65366ba72f2fb70d（分支 issue-3092；Round 2 修复提交） |
| 首个 fix commit（修前基点 BASE_REF^） | 3ad3e2a61e526ec7352031289802500a49a9996d → BASE_REF=9bc62c133b92c173f174f46f68b3fbe97fb9df90 |
| evidence commit | 见 Issue 评论（与本文件同批提交） |

## Checks applied（selector 是唯一权威）

按 select-checks.sh（tags: code:go,subtask,api-contract）实际读取 5 个模块：
light-heavy、verification-matrix、plan-completeness、api-path-check、contract-check
（模块文件位于配置仓库 ~/.config/opencode/prompts/checks/，不在本仓库内）。

两条必须登记的告警：

- WARN:CHECK_UNKNOWN_TAG subtask（非任务特征标签，选择器无对应模块）
- WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,db-migration-check.md

docs/evidence/3092/evidence.json 的 checks_applied 记录 baseline 三件 + api-path-check.md + contract-check.md。

## 变更点（B1–B7 逐项）

| 计划项 | 实现 | 位置 |
|---|---|---|
| B1 | GetPublicSetting 空 key 文案 → 缺少配置项标识 | backend/handlers/settings.go |
| B2 | GetNearbySites / GetSiteDetail 共 5 处中文化；两条 5xx 改固定中文 + log.Printf 记录原始错误 | backend/handlers/site.go |
| B3 | PublicList 1 处 + PublicGet 2 处中文化 | backend/handlers/technician_profile.go |
| B4 | 新增 8 子用例定向测试（真实测试库） | backend/handlers/public_msgs_3092_test.go |
| B5 | 基线 scoped 编辑：删 5 行 + 改 3 行计数（不做全仓刷新） | docs/ops/ascii-message-baseline.txt |
| B6 | 冻结清单 §2 追加口径注释 + 新增 §4 补充批次登记（§2 数字零改动） | docs/ops/ascii-message-scope.md |
| B7 | 证据 runner r1–r5（source scripts/verify-lib.sh、verify_lib_finish 收尾） | scripts/verify-3092.sh |

文案映射（9 处）：setting key is required → 缺少配置项标识；lat and lng are required → 缺少位置信息；
failed to query nearby sites → 获取附近网点失败（+日志）；site id is required → 缺少网点信息；
site not found → 未找到网点；failed to get site → 获取网点信息失败（+日志）；
failed to list technicians → 加载维修师傅列表失败；technician not found ×2 → 未找到维修师傅。

code / HTTP 状态 / 分支顺序 / 判定条件 / data / 路由注册零改动（Decision Lock D3）。

## Verification Matrix（逐行 n/n）

| 行 | 状态 | 证据（仓库可见） | 关键读数 |
|---|:--:|---|---|
| R1 顾客可达 9 站点 ASCII 归零、批外站点不变、闸门不新增 | PASS | docs/evidence/3092/R1-scan.txt | CUSTOMER_SITES_BEFORE=9 / CUSTOMER_SITES_AFTER=0；BEFORE_TOTAL_ASCII=51 → AFTER_TOTAL_ASCII=42；SETTINGS_ASCII_AFTER=3、SITE_ASCII_AFTER=17、TECH_ASCII_AFTER=22；OUT_OF_SCOPE_UNCHANGED=1；ASCII_NEW_KEY=0、EXPR_NEW_KEY=0、PARSE_ERROR_COUNT=0；SCAN_CHECK_EXIT=0、SELF_TEST_EXIT=0 |
| R2 定向运行时断言（8 子用例，含 2 个不可达分支行为断言 + 1 条 5xx 运行时） | PASS | docs/evidence/3092/R2-tests.txt | CASES_PASSED=8、CASES_FAILED=0、DB_UNAVAILABLE_SKIPS=0、GO_TEST_EXIT=0（8 条 `--- PASS: TestPublicMsgs3092/…`） |
| R3 构建与编译冒烟 | PASS | docs/evidence/3092/R3-build.txt | BUILD_EXIT=0、COMPILE_SMOKE_EXIT=0（go build ./... + go test ./... -run '^$'，重命令经 host 锁 wrapper） |
| R4 基线只删不增 + 2 个 L1 键保留 + 前端零改动 | PASS | docs/evidence/3092/R4-baseline-l1.txt | BASELINE_ADDED_ROWS=0、BASELINE_REMOVED_ROWS=5、BASELINE_COUNT_DECREMENTS=3、BASELINE_UNRELATED_ROWS_CHANGED=0；SETTINGS_KEY_COUNT=3、SITE_ID_COUNT=2、SITE_NOT_FOUND_COUNT=4；L1_KEYS_KEPT=2、L1_KEYS_ABSENT=6；FRONTEND_FILES_CHANGED=0 |
| R5 冻结清单文档口径 + api.md 平价未回归 + verify-2827 时间耦合事实登记 | PASS | docs/evidence/3092/R5-doc-consistency.txt | SCOPE_DOC_FROZEN_ROWS=15、SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15、SCOPE_DOC_B4_SECTION=1、SCOPE_DOC_SITE_NOTE=1、SCOPE_DOC_TECH_NOTE=1；API_DOC_VIOLATIONS=0、DOC_PARITY_EXIT=0；FROZEN_UNIQUE_AT_PARENT=231、FROZEN_OCC_AT_PARENT=327、FROZEN_UNIQUE_AT_HEAD=226、FROZEN_OCC_AT_HEAD=319；扩展断言 SCOPE_DOC_B4_TOTAL_UNIQUE=31、SCOPE_DOC_B4_TOTAL_OCC=42、SCOPE_DOC_B4_SCANNER_UNIQUE=31、SCOPE_DOC_B4_SCANNER_OCC=42、SCOPE_DOC_B4_MATCH=1 |

## Evidence Contract（5/5 行 pass=true）

docs/evidence/3092/evidence.json：schema_version=1、issue=3092、dirty=false、
build=1.0.800371bbd821、commit=800371bbd82101868406369f65366ba72f2fb70d。

对账命令（均已在本地执行通过）：

- scripts/contract-tokens.sh --plan docs/evidence/3092/plan.md --verify → VERIFY_HIT=41、MISS=0、MISMATCH=0、VERIFY: PASS
- scripts/contract-tokens.sh --plan docs/evidence/3092/plan.md --lint-plan → LINT: PASS
- 产物 provenance 校验（evidence-artifacts 工具，配置仓库）→ PASS: 5 artifacts

五份产物首行均为 build/commit/dirty=false，末行为 RESULT: PASS。

## 红绿实证（负例）

- R1：CUSTOMER_SITES_AFTER=0（修前 9）——漏改任一站点即大于 0；OUT_OF_SCOPE_UNCHANGED=1——顺手改
  admin/staff 分支会变 0；EXPR_NEW_KEY=0——把 5xx 译成「中文前缀 + 上游错误」即大于 0；ASCII_NEW_KEY=0
  ——把英文搬到 data/变量形态即大于 0。另自证「本计数器与权威扫描器同口径」：
  COUNTER_CONSISTENT_WITH_SCANNER=1（ASCII_SCAN_ROOT 前缀树上 CURRENT_TOTAL 修前 51 / 修后 42）。
- R2：8 例对 code + HTTP + 中文 message 三元组断言；case4 运行时覆盖 GetSiteDetail 的 5xx 分支
  （id=not-a-uuid → PG 22P02 → 500 + 获取网点信息失败，原始错误入日志）；case5/case7 以
  「状态不等于 200 且响应体不含该文案」反向证明空参数分支在顾客入口不可达。
- R4：只改代码不重写基线会令 BASELINE_REMOVED_ROWS 小于 5；全仓刷新会令
  BASELINE_UNRELATED_ROWS_CHANGED 大于 0（实测 0，确实未跑全仓刷新）。
- R5：SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15（§2 15 行数字一字未改）；FROZEN_UNIQUE_AT_HEAD=226 /
  FROZEN_OCC_AT_HEAD=319 固化「本批只减少本单 5 个唯一键 / 8 次出现」。

## Round 2 修复（/fixreview ← Round 1 审计 REJECTED）

审计项 → 修复 → 修复后证据：

| 审计项（Round 1） | 修复 | 修复后证据（可复跑） |
|---|---|---|
| **Bug 1** `docs/ops/ascii-message-scope.md` §4 计数错误（写 36 unique / 42 occ；`backend/handlers/site.go` 记 15、`backend/handlers/technician_profile.go` 记 20，都是修前 unique 残留），且与 R5 自身 `FROZEN_UNIQUE 231→226` 矛盾 | §4 改为权威读数：`backend/handlers/settings.go` 1/3、`backend/handlers/site.go` 12/17、`backend/handlers/technician_profile.go` 18/22 → **合计 31 unique / 42 occ**（修前 36/51），并补写「§2 冻结集合不含 `backend/handlers/settings.go`，故其差值为 5 unique / 8 occ」的口径区别 | `docs/evidence/3092/R5-doc-consistency.txt`：`SCOPE_DOC_B4_TOTAL_UNIQUE=31`、`SCOPE_DOC_B4_TOTAL_OCC=42`、`SCOPE_DOC_B4_SCANNER_UNIQUE=31`、`SCOPE_DOC_B4_SCANNER_OCC=42`、`SCOPE_DOC_B4_MATCH=1` |
| Bug 1 复发闸（审计要求「文档计数 == 权威扫描器」进入机器判定） | `verify-3092.sh r5` 新增断言：解析 §4 的合计与逐文件 `unique / occ`，与 `ASCII_SCAN_ROOT` 快照上的 `scan-ascii-messages.sh --report`（`CURRENT_ROWS` / `CURRENT_TOTAL`）+ 逐文件复算交叉核对；任一不等 → `SCOPE_DOC_B4_MATCH=0` 且该行 `RESULT: FAIL` | 红绿：把 §4 合计改回 36 → `SCOPE_DOC_B4_MATCH=0`、`RESULT: FAIL`、exit 1；改回 31 → `MATCH=1`、`RESULT: PASS` |
| **Bug 2** R2 产物缺 8 条 `--- PASS: TestPublicMsgs3092/case…`（展示 grep 只匹配行首，子用例行缩进被丢弃） | 过滤改为 `^[[:space:]]*(=== RUN|--- PASS|--- FAIL|--- SKIP)|^(ok|FAIL|PASS)` | `docs/evidence/3092/R2-tests.txt` 含 8 条 per-case `--- PASS:`（case1–case8），可与 `CASES_PASSED=8` 逐条对账（Round 1 产物实测 0 条） |
| 审计「`FIX_REF` 陷阱」：新增 `fix(issue-3092)` 提交后 `FIX_REF^` 变成已修复态，`BEFORE_TOTAL_ASCII` / `CUSTOMER_SITES_BEFORE` / 基线 diff 失真 | 新增 **BASE_REF** = 本单**首个** `fix(issue-3092)` 提交的父提交（现为 `9bc62c133`），r1/r4/r5 的「修前」快照与冻结集合 parent 读数一律用 BASE_REF；FIX_REF 仍指最新 fix 提交（provenance / P12 / P14） | 两个 fix 提交在场（`3ad3e2a61` → `800371bbd`）时 `BEFORE_TOTAL_ASCII=51`、`CUSTOMER_SITES_BEFORE=9`、`FROZEN_*_AT_PARENT=231/327` 均保持不变 |

**计划侧算术 slip 登记（计划已冻结，不回改）**：计划 §0.B 写的「修后 32 unique」是计划侧 off-by-one（36 − 5 = **31**）。
本轮不回改 Accepted Plan / `docs/evidence/3092/plan.md`（Acceptance Freeze），以权威扫描器读数 **31** 为准，并已写入 §4 与本表。

**证据 provenance 口径（沿用仓库既有 runner 约定，非本轮放宽）**：`dirty` 只统计被跟踪的**代码**改动，
排除本单证据目录与仓库 tmp 目录；否则「生成证据会重写已跟踪产物」使 `dirty=false` 永不成立
（与 `verify-2454` / `verify-2466` / `verify-2470` 等一致）。工作树整体洁净仍由 pre-ready **P5** 独立把关。

## Acceptance Gaps (split out)

- none


## 同类路径对称扫描（同根修复的全局扫描义务）

grep -rn --include='*.go' -F <旧串> backend/（排除测试文件）结果：

| 旧串 | 本单后残留发射方 | 判定 |
|---|---|---|
| setting key is required | backend/handlers/settings.go 的 GetSetting / UpsertGlobalSetting / UpsertSetting（admin/staff，3 occ） | Out of Scope（D2）；L1 键保留 |
| site id is required | backend/handlers/site.go 的 UpdateSite / DeleteSite（staff，2 occ） | 同上 |
| site not found | backend/handlers/site.go 的 UpdateSite 与 DeleteSite（staff，4 occ）、backend/handlers/user_staff.go（2 occ）；另有 backend/services/bulk_import_accounts.go 的 fmt.Sprintf（非 message 字段，不计入闸） | 同上；L1 键保留 |
| lat and lng are required / failed to query nearby sites / failed to get site / failed to list technicians / technician not found | 0 命中 | 已彻底移除，基线行同步删除 |

前端两端 ERROR_MESSAGE_MAP 零改动：setting key is required、site not found 仍在（R4 L1_KEYS_KEPT=2）；
其余 6 串从未登记映射键（R4 L1_KEYS_ABSENT=6），无键可删。

## 范围与边界

- 未改同文件 admin/staff 分支（负例：OUT_OF_SCOPE_UNCHANGED=1、SITE_ASCII_AFTER=17、TECH_ASCII_AFTER=22）。
- 未改 docs/spec/api/api.md（/api/common/* 不在平价闸前缀族；DOC_PARITY_EXIT=0、API_DOC_VIOLATIONS=0）。
- 未改验收工具（扫描器、基线语义、scripts/verify-2827.sh）；其时间耦合缺陷按计划留在 #3093，
  本单只把「修前已红」与「本批只减少 5 个键」钉成 R5 事实行。
- 本轮只改 `scripts/verify-3092.sh`（本单证据 runner）：BASE_REF 修前基点、R2 展示过滤、
  r5 文档计数 vs 扫描器扩展断言、scratch 落大磁盘。未改 `scripts/scan-ascii-messages.sh` 语义、
  基线语义、`scripts/verify-2827.sh`，也未改任何合同行的期望值（计划合同仍冻结）。
- 无 migration、无 DB 结构变更、无前端改动、无跨仓依赖。

## Gate（本单）

- Gate Scope: local；Gate-Board: #2450（全量 go test 由波次承担；本单只跑定向用例 + 编译冒烟）。
- Round 2 gate 命令（与 Round 1 同参数）：
  `pre-ready-check.sh 3092 --summary-file docs/evidence/3092/work-summary.md
  --changed-files docs/evidence/3092/changed-files.txt --evidence-file docs/evidence/3092/evidence.json
  --affected-cmd "cd backend && go test ./handlers -run TestPublicMsgs3092 -count=1"
  --report docs/evidence/3092/pre-ready-3092.json`
- 结果：RESULT: PASS（pass=13 warn=1 fail=0 na=7）；P12 / P13 / P14 / P17 / P19 / P20 / P21 全 PASS；
  残留 WARN 仅 P18（tooling_commit missing，legacy bundle，未写可选字段，与 Round 1 相同）。
  报告：docs/evidence/3092/pre-ready-3092.json。

## Round 3（fixreview）— 按 `origin/develop` 重新对齐

> 触发：Round 2 审计唯一阻塞 = `merge-issue.sh 3092 --base develop` 返回 `CONFLICT`（PR #3100
> `mergeStateStatus=DIRTY`），且计划要求「按 develop 重新对齐后重跑 R4」。

| 项 | 值 |
|---|---|
| trunk | `origin/develop` @ `88a77da8f01d12abd37978f9b3743969dc3a552c` |
| merge commit | `cc42711412321674e5ca93df655ed4c153e91fd8` |
| 新 fix 提交（基线重算） | `e531a05c5d72348ac9f78ffdb980c9274f8a2d1b`；r1 trunk 归因行提交 `213c6a25c2781aa9068eae3942596c2419e16a09` |
| 冲突文件 | 唯一 `docs/ops/ascii-message-baseline.txt`（`docs/ops/ascii-message-scope.md` 自动合并） |

### 冲突解法（基线，5 删 + 3 降）

以 `origin/develop` 版基线为底，仅应用本单 scoped 编辑，逐行核对
`git diff origin/develop -- docs/ops/ascii-message-baseline.txt`：新增行 **0**（仅 3 条计数改写的
`+` 行）、删除行 **8** = 5 条整行删除 + 3 条旧计数值；`BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=5`、
`BASELINE_COUNT_DECREMENTS=3`、`BASELINE_UNRELATED_ROWS_CHANGED=0`（R4 实测）。

R4 的「修前基线」改指 trunk 对齐基 `R4_BASE_REF = merge-base HEAD origin/develop`
（依据计划 `## Files` 注记「若并行合入需按 origin/develop 重新对齐后重跑 R4」）；`BASE_REF`
legacy 读数以 info 行并列记录（`3/95`，即含兄弟批次对基线的非本单改动）。合同 token 名与期望值未改。

### 本轮重跑读数

| 行 | 结果 | 关键读数 |
|---|---|---|
| R1 | **FAIL**（14 token 中 12 达期望） | `CUSTOMER_SITES_BEFORE=9→AFTER=0`、`BEFORE/AFTER_TOTAL_ASCII=51/42`、`SETTINGS/SITE/TECH=3/17/22`、`OUT_OF_SCOPE_UNCHANGED=1`、`EXPR_NEW_KEY=0`、`PARSE_ERROR_COUNT=0`、`SELF_TEST_EXIT=0`；**`ASCII_NEW_KEY=3`、`SCAN_CHECK_EXIT=1`**；artifact 已内置归因：`# NEW_ASCII_KEY …user_staff.go|…` 三条、`# TRUNK_REF=origin/develop TRUNK_NEW=3`、`# BRANCH_ONLY_NEW_ASCII=0`（本单引入的非 trunk 既有 NEW 键数） |
| R2 | PASS（4/4） | `CASES_PASSED=8`、`CASES_FAILED=0`、`DB_UNAVAILABLE_SKIPS=0`、`GO_TEST_EXIT=0` |
| R3 | PASS（2/2） | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`（handlers `TestMain` 需 `backend/.env`，worktree 内已软链到主工作树的同名文件） |
| R4 | PASS（10/10） | `BASELINE_ADDED_ROWS=0 / REMOVED_ROWS=5 / COUNT_DECREMENTS=3 / UNRELATED_ROWS_CHANGED=0`、`3/2/4`、`L1_KEYS_KEPT=2 / ABSENT=6`、`FRONTEND_FILES_CHANGED=0` |
| R5 | **FAIL**（11 token 中 9 达期望） | `SCOPE_DOC_FROZEN_ROWS=15`、`SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15`、`B4_SECTION/SITE_NOTE/TECH_NOTE=1`、`API_DOC_VIOLATIONS=0`、`DOC_PARITY_EXIT=0`、B4 计数 31/42 与扫描器一致；`FROZEN_UNIQUE_AT_PARENT=231`、`FROZEN_OCC_AT_PARENT=327`（与合同一致）；**`FROZEN_UNIQUE_AT_HEAD=222`、`FROZEN_OCC_AT_HEAD=314`**（合同 226/319） |

### 两项阻塞（均在本单权限之外，未自行消化）

1. **R1 `ASCII_NEW_KEY=3` / `SCAN_CHECK_EXIT=1` — trunk 既有红，非本单引入**
   `origin/develop` 干净导出树（`git archive origin/develop`）跑
   `bash scripts/scan-ascii-messages.sh --check` 同样得 `NEW=3 / NEW_ASCII=3 / exit 1`：
   `backend/handlers/user_staff.go` 的 `failed to derive target organization: `、
   `failed to resolve target organization domain`、`failed to resolve target organization domain: `
   三条纯 ASCII message 未进基线。引入方 = #2849（`4bf8ede2a` / `72cca8e61`，合入 develop
   2026-12-05T14:00Z，Issue 已 `status:done`）。本单 D4 明确禁止向基线新增行
   （R4 要求 `BASELINE_ADDED_ROWS=0`），且这 3 条不在本单 3 个产品文件内，故无法在本单内消化。
2. **R5 `FROZEN_*_AT_HEAD` — 合同值与本单无关的时间耦合**
   冻结集合（§2 的 15 个文件）在 trunk 上被兄弟批次合法收口：`origin/develop` 相对旧基点
   `9bc62c1` 已是 227 unique / 322 occ（`backend/handlers/api.go` 24/26→17/18、`backend/handlers/user_staff.go` 44/75→47/78 等），
   叠加本单自身的 −5 unique / −8 occ（231→226、327→319 即原合同口径）后为 222/314。
   即：**本单影响口径未变，仅 trunk 基线移动**。合同期望值 226/319 需 Architect 按对齐后读数
   修订（或按 #3093 方式把冻结重算 pin 到固定提交）。

### Gate（Round 3）

- 命令：`pre-ready-check.sh 3092 --summary-file docs/evidence/3092/work-summary.md
  --changed-files docs/evidence/3092/changed-files.txt --evidence-file docs/evidence/3092/evidence.json
  --affected-cmd "cd backend && go test ./handlers -run TestPublicMsgs3092 -count=1"
  --report docs/evidence/3092/pre-ready-3092.json`
- 结果：RESULT: FAIL；唯一 FAIL 项 P12（R1/R5 `pass=false`，即上面两项阻塞）；P1/P2/P3/P11/P14/P17/P19/P20/P21 PASS，
  P4/P6/P18 WARN，P5/P7/P8/P9/P10/P15/P16 N/A。P13 需先 push（本轮已 push）。

*Model: DeepSeek V4.1 Flash 1017*
