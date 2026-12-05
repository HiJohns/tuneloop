# Work Summary — #3092（P2-B4 顾客可见英文 message：public 家族残留）

## Plan source（plan-freshness）

| 项 | 值 |
|---|---|
| Accepted Plan 评论 id | IC_kwDORm6ATM8AAAABuwa5Bg |
| 评论 createdAt / updatedAt | 2026-12-05T05:36:10Z / 无编辑（updatedAt 为 null） |
| docs/evidence/3092/plan.md sha256 | 44e499a6778f84a9df7ce652b6d9d9cfe44683f30ef187db61e4b78cc4ab115a |
| plan-source.sh --issue 3092 --fresh | PLAN_SOURCE: FRESH sha=44e499a6… |
| fix commit | 3ad3e2a61e526ec7352031289802500a49a9996d（分支 issue-3092） |
| evidence commit | 3f4e057d3e16337a7ee23ac6736e3ffd6b6868f0 |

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
| R5 冻结清单文档口径 + api.md 平价未回归 + verify-2827 时间耦合事实登记 | PASS | docs/evidence/3092/R5-doc-consistency.txt | SCOPE_DOC_FROZEN_ROWS=15、SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15、SCOPE_DOC_B4_SECTION=1、SCOPE_DOC_SITE_NOTE=1、SCOPE_DOC_TECH_NOTE=1；API_DOC_VIOLATIONS=0、DOC_PARITY_EXIT=0；FROZEN_UNIQUE_AT_PARENT=231、FROZEN_OCC_AT_PARENT=327、FROZEN_UNIQUE_AT_HEAD=226、FROZEN_OCC_AT_HEAD=319 |

## Evidence Contract（5/5 行 pass=true）

docs/evidence/3092/evidence.json：schema_version=1、issue=3092、dirty=false、
build=1.0.3ad3e2a61e52、commit=3ad3e2a61e526ec7352031289802500a49a9996d。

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
- 无 migration、无 DB 结构变更、无前端改动、无跨仓依赖。

## Gate（本单）

- Gate Scope: local；Gate-Board: #2450（全量 go test 由波次承担；本单只跑定向用例 + 编译冒烟）。
- gate 报告写到 docs/evidence/3092/ 下的 pre-ready 报告文件，摘要由 gate-summary 输出到 Issue 评论。

*Model: DeepSeek V4.1 Flash 1017*
