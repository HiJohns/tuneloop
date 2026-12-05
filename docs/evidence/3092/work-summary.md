# Work Summary — #3092（P2-B4 顾客可见英文 message：public 家族残留）

## Plan source（plan-freshness）

| 项 | 值 |
|---|---|
| Accepted Plan 评论 id | `IC_kwDORm6ATM8AAAABuwa5Bg` |
| 评论 createdAt / updatedAt | `2026-12-05T05:36:10Z` / （无编辑，`updatedAt=null`） |
| `docs/evidence/3092/plan.md` sha256 | `44e499a6778f84a9df7ce652b6d9d9cfe44683f30ef187db61e4b78cc4ab115a` |
| `scripts/plan-source.sh --issue 3092 --fresh` | `PLAN_SOURCE: FRESH sha=44e499a6…` |
| fix commit | `3ad3e2a61e526ec7352031289802500a49a9996d`（分支 `issue-3092`） |

## Checks applied（selector 是唯一权威）

`bash scripts/select-checks.sh --tags "code:go,subtask,api-contract" --files "…" --list` 返回：

- `prompts/checks/light-heavy.md`
- `prompts/checks/verification-matrix.md`
- `prompts/checks/plan-completeness.md`
- `prompts/checks/api-path-check.md`
- `prompts/checks/contract-check.md`

并伴随两条必须登记的告警：

- `WARN:CHECK_UNKNOWN_TAG subtask`（非任务特征标签，选择器无对应模块）
- `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,db-migration-check.md`

`evidence.json` 的 `checks_applied` 记录 baseline 三件 + `api-path-check` + `contract-check`。

## 变更点（B1–B7 逐项）

| 计划项 | 实现 | 位置 |
|---|---|---|
| B1 | `GetPublicSetting` 空 key 文案 → `缺少配置项标识` | `backend/handlers/settings.go`（`GetPublicSetting` 内 1 处） |
| B2 | `GetNearbySites`/`GetSiteDetail` 共 5 处中文化；两条 5xx 改固定中文 + `log.Printf` | `backend/handlers/site.go` |
| B3 | `PublicList` 1 处 + `PublicGet` 2 处中文化 | `backend/handlers/technician_profile.go` |
| B4 | 新增 8 子用例定向测试（真实测试库） | `backend/handlers/public_msgs_3092_test.go` |
| B5 | 基线 scoped 编辑：删 5 行 + 改 3 行计数 | `docs/ops/ascii-message-baseline.txt` |
| B6 | §2 冻结口径注释 + §4 补充批次登记（§2 数字零改动） | `docs/ops/ascii-message-scope.md` |
| B7 | 证据 runner r1–r5（`source scripts/verify-lib.sh` / `verify_lib_finish` 收尾） | `scripts/verify-3092.sh` |

文案映射（9 处）：`setting key is required`→`缺少配置项标识`；`lat and lng are required`→`缺少位置信息`；
`failed to query nearby sites: `→`获取附近网点失败`(+log)；`site id is required`→`缺少网点信息`；
`site not found`→`未找到网点`；`failed to get site: `→`获取网点信息失败`(+log)；
`failed to list technicians`→`加载维修师傅列表失败`；`technician not found`×2→`未找到维修师傅`。

**`code` / HTTP 状态 / 分支顺序 / 判定条件 / `data` / 路由注册零改动**（Decision Lock D3）。

## Verification Matrix（逐行 n/n）

| 行 | 状态 | 证据（仓库可见） | 关键读数 |
|---|:--:|---|---|
| R1 顾客可达 9 站点 ASCII 归零、批外站点不变、闸门不新增 | **PASS** | `docs/evidence/3092/R1-scan.txt` | `CUSTOMER_SITES_BEFORE=9` / `CUSTOMER_SITES_AFTER=0`；`BEFORE_TOTAL_ASCII=51` → `AFTER_TOTAL_ASCII=42`；`SETTINGS_ASCII_AFTER=3` `SITE_ASCII_AFTER=17` `TECH_ASCII_AFTER=22`；`OUT_OF_SCOPE_UNCHANGED=1`；`ASCII_NEW_KEY=0` `EXPR_NEW_KEY=0` `PARSE_ERROR_COUNT=0`；`SCAN_CHECK_EXIT=0` `SELF_TEST_EXIT=0` |
| R2 定向运行时断言（8 子用例） | **PASS** | `docs/evidence/3092/R2-tests.txt` | `CASES_PASSED=8` `CASES_FAILED=0` `DB_UNAVAILABLE_SKIPS=0` `GO_TEST_EXIT=0`（8 条 `--- PASS: TestPublicMsgs3092/…`） |
| R3 构建与编译冒烟 | **PASS** | `docs/evidence/3092/R3-build.txt` | `BUILD_EXIT=0` `COMPILE_SMOKE_EXIT=0`（`go build ./...` + `go test ./... -run '^$'`，经 `heavy-run.sh`） |
| R4 基线只删不增 + 2 个 L1 键保留 + 前端零改动 | **PASS** | `docs/evidence/3092/R4-baseline-l1.txt` | `BASELINE_ADDED_ROWS=0` `BASELINE_REMOVED_ROWS=5` `BASELINE_COUNT_DECREMENTS=3` `BASELINE_UNRELATED_ROWS_CHANGED=0`；`…SETTINGS_KEY_COUNT=3` `…SITE_ID_COUNT=2` `…SITE_NOT_FOUND_COUNT=4`；`L1_KEYS_KEPT=2` `L1_KEYS_ABSENT=6` `FRONTEND_FILES_CHANGED=0` |
| R5 冻结清单文档口径 + api.md 平价未回归 | **PASS** | `docs/evidence/3092/R5-doc-consistency.txt` | `SCOPE_DOC_FROZEN_ROWS=15` `SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15` `SCOPE_DOC_B4_SECTION=1` `SCOPE_DOC_SITE_NOTE=1` `SCOPE_DOC_TECH_NOTE=1`；`API_DOC_VIOLATIONS=0` `DOC_PARITY_EXIT=0`；`FROZEN_UNIQUE_AT_PARENT=231` `FROZEN_OCC_AT_PARENT=327` `FROZEN_UNIQUE_AT_HEAD=226` `FROZEN_OCC_AT_HEAD=319` |

## Evidence Contract（5/5 行全部 pass=true）

`docs/evidence/3092/evidence.json`：`schema_version=1`、`issue=3092`、`dirty=false`、
`build=1.0.3ad3e2a61e52`、`commit=3ad3e2a61e526ec7352031289802500a49a9996d`；
`bash scripts/contract-tokens.sh --plan docs/evidence/3092/plan.md --verify` → `VERIFY_HIT=41 MISS=0 MISMATCH=0 VERIFY: PASS`；
`--lint-plan` → `LINT: PASS`；`evidence-artifacts.sh` → `PASS: 5 artifacts`。

产物首行 provenance 均为 `# build=1.0.3ad3e2a61e52 # commit=3ad3e2a61e5… # dirty=false`，末行 `RESULT: PASS`。

## 红绿实证（负例）

- **R1**：`CUSTOMER_SITES_AFTER=0`（修前 9）——漏改任一站点即 >0；`OUT_OF_SCOPE_UNCHANGED=1`——顺手改 staff
  分支会为 0；`EXPR_NEW_KEY=0`——把 5xx 译成「中文前缀 + `err.Error()`」即 >0；`ASCII_NEW_KEY=0`——把英文搬到
  `data`/变量形态即 >0。另自证「本计数器 ≡ 权威扫描器」：`COUNTER_CONSISTENT_WITH_SCANNER=1`
  （`ASCII_SCAN_ROOT` 前缀树上 `CURRENT_TOTAL` 修前 51 / 修后 42，与逐文件计数一致）。
- **R2**：8 个子用例对「code + HTTP + 中文 message」三元组断言；case4 运行时覆盖 `GetSiteDetail` 的 5xx
  分支（`not-a-uuid` → PG `22P02` → 500 + `获取网点信息失败`，日志记录原始错误）；case5/case7 用
  「状态 ≠ 200 且响应体不含该文案」反向证明空参数分支在顾客入口不可达。
- **R4**：只改代码不重写基线会令 `BASELINE_REMOVED_ROWS<5`；全仓 `--update-baseline` 会令
  `BASELINE_UNRELATED_ROWS_CHANGED>0`（实测 0，未跑全仓刷新）。
- **R5**：`SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15`（§2 15 行数字一字未改），`FROZEN_UNIQUE_AT_HEAD=226`
  与 `FROZEN_OCC_AT_HEAD=319` 固化「本批只减少本单 5 个唯一键 / 8 次出现」。

## 同类路径对称扫描（同根修复的全局扫描义务）

`grep -rn --include='*.go' -F <旧串> backend/`（排除 `*_test.go`）结果：

| 旧串 | 本单后残留发射方 | 判定 |
|---|---|---|
| `setting key is required` | `settings.go` 的 `GetSetting` / `UpsertGlobalSetting` / `UpsertSetting`（admin/staff，3 occ） | Out of Scope（D2）；L1 键保留 |
| `site id is required` | `site.go` 的 `UpdateSite` / `DeleteSite`（staff，2 occ） | 同上 |
| `site not found` | `site.go` 的 `UpdateSite`×2 / `DeleteSite`×2、`user_staff.go`×2（staff）；另有 `services/bulk_import_accounts.go` 的 `fmt.Sprintf`（非 `"message"`，不计入闸） | 同上；L1 键保留 |
| `lat and lng are required` / `failed to query nearby sites` / `failed to get site` / `failed to list technicians` / `technician not found` | **0 命中** | 已彻底移除，基线行同步删除 |

前端两端 `ERROR_MESSAGE_MAP` 零改动：`setting key is required`、`site not found` 仍在（R4 `L1_KEYS_KEPT=2`）；
其余 6 串从未登记映射键（`L1_KEYS_ABSENT=6`），无键可删。

## 范围与边界

- 未改同文件 admin/staff 分支（负例：`OUT_OF_SCOPE_UNCHANGED=1`、`SITE_ASCII_AFTER=17`、`TECH_ASCII_AFTER=22`）。
- 未改 `docs/spec/api/api.md`（`/api/common/*` 不在平价闸前缀族；`DOC_PARITY_EXIT=0`、`API_DOC_VIOLATIONS=0`）。
- 未改验收工具（`scan-ascii-messages.sh` / 基线语义 / `verify-2827.sh`）；`verify-2827.sh r5` 的时间耦合
  缺陷按计划留在 **#3093**，本单只把「修前已红」与「本批只减少 5 个键」钉成 R5 事实行。
- 无 migration、无 DB 结构变更、无前端改动、无跨仓依赖。

## Gate（本单）

- Gate Scope: `local`；Gate-Board: `#2450`（全量 `go test ./...` 由波次承担，本单只跑定向用例 + 编译冒烟）。
- gate 报告：`docs/evidence/3092/pre-ready-3092.json`（见 Issue 评论的 `gate-summary.sh` 摘要）。

*Model: DeepSeek V4.1 Flash 1017*
