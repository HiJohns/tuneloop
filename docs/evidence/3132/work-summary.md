# Work Summary — #3132（P2-B5 顾客可见英文 message：申诉/人脸/所有权/续租残留）

## 0. 计划来源与证据锚点

| 项 | 值 |
|----|----|
| Accepted Plan | 评论 `IC_kwDORm6ATM8AAAABvI0i4A`（`## Accepted Plan (Rev 1)`） |
| plan.md | `docs/evidence/3132/plan.md`（与最新 Accepted Plan 评论字节一致） |
| plan_sha256 | `66b7cd68ed74962ab36be3ee626400ef6ba58fa303c70ea2936503dd036c9784` |
| fix commit | `49d3c26ba3256dbe10e25b9f70e90909053edf29`（`fix(issue-3132)`） |
| base（修前） | `e31b533b7`（`origin/develop`，首个 fix 提交的父提交） |
| 分支 | `issue-3132` |

## 1. 变更清单（逐条对照 Accepted Plan）

| 变更点 | 计划要求 | 实施 | 结果 |
|--------|----------|------|------|
| B1 8 处 message 中文化 | §0.B S1–S8 | 4 个 handler 共 8 行 `"message"` 字面量替换 | ✅ 8/8 |
| B2 `renewal.go:361` 补日志 | 5xx 固定中文 + `log.Printf` | 新增 `log.Printf("[ConfirmRenewal] create payment record failed: %v", err)` | ✅ |
| B3 基线 scoped 编辑 | 删 3 行 + 改 1 行计数 | 删 `face_capture.go` / `ownership.go` / `renewal.go` 三行；`appeal.go` 的 `order not found` 3 → 1 | ✅ |
| B4 证据执行器 | `scripts/verify-3132.sh` r1–r4，`source scripts/verify-lib.sh`、首行 provenance、末行 `verify_lib_finish` 对账 | 已实现；**未**加入 `verify-runners-allowlist.txt` | ✅ |
| B5 证据落盘 | `docs/evidence/3132/*` | R1–R4 + `evidence.json` + `work-summary.md` + `changed-files.txt` + `plan.md` + `pre-ready-3132.json` | ✅ |

站点对照（旧 → 新，新文案逐字等于两端 `ERROR_MESSAGE_MAP` 的 L1 中文值）：

| # | 文件:行（修后） | 函数 | 旧 | 新 |
|---|---|---|---|---|
| S1 | `backend/handlers/appeal.go:494` | `SubmitAppeal` | `order not found` | `未找到订单` |
| S2 | `backend/handlers/appeal.go:639` | `AgreeDamage` | `order not found` | `未找到订单` |
| S3 | `backend/handlers/face_capture.go:83` | `SubmitFaceCapture` | `user not found` | `未找到用户` |
| S4 | `backend/handlers/face_capture.go:207` | `GetFaceCaptureStatus` | `user not found` | `未找到用户` |
| S5 | `backend/handlers/ownership.go:22` | `GetOwnershipInfo` | `order id is required` | `缺少订单信息` |
| S6 | `backend/handlers/ownership.go:47` | `DownloadOwnershipCertificate` | `order id is required` | `缺少订单信息` |
| S7 | `backend/handlers/ownership.go:97` | `TriggerOwnershipTransfer` | `order id is required` | `缺少订单信息` |
| S8 | `backend/handlers/renewal.go:361` | `ConfirmRenewal` | `failed to create payment record` | `支付创建失败，请重试` |

## 2. 红绿实证

| 站点 | 红（修前） | 绿（修后） |
|------|-----------|-----------|
| S1–S8 | 8 个站点函数体内旧 ASCII 串各 1 处（`BEFORE_ASCII_OCC=9`，含冻结的 `ResolveAppeal` 1 处） | 旧串各 0 处、目标中文各 1 处（`P2_SITES_ASCII=0`、`P2_SITES_CJK=8`、`AFTER_ASCII_OCC=1`） |
| 冻结站点 | — | `appeal.go:245`（`ResolveAppeal`，staff 分支）仍为 `order not found` → `OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII=1` |
| 全仓闸 | 基线 `BASELINE_ROWS=705`、全绿 | 基线 `702` 行、`NEW=0` / `REMOVED=0` / `NEW_ASCII=0` / `NEW_EXPR=0` / `PARSE_ERROR=0` |

红侧由 R1 的 `site-scan.py` 直接读 `BASE_REF`（`e31b533b7`）树得到，不是事后推断；绿侧读工作树同名文件。

## 3. Accepted Plan 对照（逐条）

- §0.B 8 个站点：8/8 已改，函数归属由 `site-scan.py` 按 `^func` 边界逐站点断言。
- D1（只改 8 站点、`ResolveAppeal` 与 L1 键不动）：`OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII=1`；`L1_KEYS_PC=4`、`L1_KEYS_MOBILE=4`。
- D2（ownership 3 端点不迁组、不改鉴权）：`backend/main.go` 零改动（R3 `PRODUCT_FILES_CHANGED=4` 只含 4 个 handler）。
- D3（只改 message + 1 行日志）：`MESSAGE_LINES_CHANGED=16`（8 删 + 8 增）、`NON_MESSAGE_LINES_CHANGED=1`、`LOG_PRINTF_ADDED=1`。
- D4（`renewal.go:403` 不动）：diff 中无该行。
- D5（基线 scoped）：`BASELINE_ADDED_KEYS=0`、`BASELINE_REMOVED_KEYS=3`、`BASELINE_MODIFIED_ROWS=1`、`BASELINE_UNRELATED_ROWS_CHANGED=0`。
- D6（不改 `verify-2827.sh`）：未触及。
- D7（行级不全量）：R2 只跑受影响用例族 + `go test ./... -run '^$'` 编译冒烟；全量归 #2450 波次。
- D8（验收工具零改动）：`scripts/scan-ascii-messages.sh`、两端 `errorMessages.js`、`errorMessageResolution.mjs` 均未改动（`FRONTEND_FILES_CHANGED=0`）。

## 4. 测试保真（含回调/中间件/作用域影响面）

- 受影响用例族选择器 `^(TestAgreeDamage|TestSubmitAppeal|TestFaceCapture|TestRenewal|TestApplyRenewalSideEffects)`：`TARGET_TESTS_EXPECTED=28`（`-list` 独立复算）/ `TARGET_TESTS_PASSED=28` / `TARGET_FAILS=0` / `TARGET_SKIPS=0`。
- 真实一次性测试库（`TUNELOOP_TEST_DB=tuneloop_test_3132`，模板克隆 + 迁移链重放 + 金额列 fail-fast）：DB 不可达时 `go test` 直接非 0，**不 skip**。
- 断言保真：`TEST_OLD_STRING_ASSERTIONS=0` —— 全仓 `*_test.go` 中「同一行同时含本单 8 个 handler 名与 4 个旧串」的行数为 0，即**没有测试断言本单 8 个站点的输出**（与计划裁定 7 的 `FLIPPED_ASSERTIONS=0` 一致；`bind_migration_2881_test.go:461` 的 `eofMessage: "order not found"` 属 `StaffCancelOrder`，K1 保持）。

## 5. 端到端验收（用户可见语义）

- 新文案与两端 L1 值逐字相等：`L1_VALUES_MATCH_LITERALS=4`（`order not found`→`未找到订单`、`user not found`→`未找到用户`、`order id is required`→`缺少订单信息`、`failed to create payment record`→`支付创建失败，请重试`）。
- 语义后果：这 4 个站点由「英文走 L1 映射翻译」变为「直接返回中文」，按 `frontend-mobile/src/services/errorMessageResolution.mjs` 的层序（L2 `human_message` 直通）顾客可见文本**零变化**；`FRONTEND_FILES_CHANGED=0` 证明前端映射键未被删改。
- 5xx 形态：`支付创建失败，请重试` 不含 `INTERNAL_DIAGNOSTIC_MARKERS`、非「中文前缀 + 冒号 + ASCII」形态 → 不被诊断拦截；原始错误改由 `log.Printf` 落日志（`api.md` §1.3 口径）。

## 6. Verification Matrix 逐行结果

| 行 | 期望 | 实测（artifact） | 状态 |
|----|------|------------------|------|
| R1 | 8 站点中文化 + 冻结站点保持 + 全仓扫描无新增 | `docs/evidence/3132/R1-scan.txt`：11 token 全部命中 | ✅ PASS |
| R2 | 定向回归 28 例 + 编译冒烟 + 无旧串断言 | `docs/evidence/3132/R2-tests.txt`：7 token 全部命中 | ✅ PASS |
| R3 | 构建 + 产品 diff 纪律 | `docs/evidence/3132/R3-build.txt`：5 token 全部命中 | ✅ PASS |
| R4 | 基线 scoped + L1 不动点 + 前端零改动 | `docs/evidence/3132/R4-baseline.txt`：9 token 全部命中 | ✅ PASS |

## 7. Evidence Contract

| 行 | 命令 | 产物 | 结果 |
|----|------|------|------|
| R1 | `bash scripts/verify-3132.sh r1` | `docs/evidence/3132/R1-scan.txt` | `RESULT: PASS`（11/11 token） |
| R2 | `bash scripts/verify-3132.sh r2` | `docs/evidence/3132/R2-tests.txt` | `RESULT: PASS`（7/7 token） |
| R3 | `bash scripts/verify-3132.sh r3` | `docs/evidence/3132/R3-build.txt` | `RESULT: PASS`（5/5 token） |
| R4 | `bash scripts/verify-3132.sh r4` | `docs/evidence/3132/R4-baseline.txt` | `RESULT: PASS`（9/9 token） |

四份产物首行均为 `# build=1.0.49d3c26ba325 # commit=49d3c26ba3256dbe10e25b9f70e90909053edf29 # dirty=false`，末行 `RESULT: PASS`；`verify_lib_finish 3132` 输出 `VERIFY_HIT=32 VERIFY_MISS=0 VERIFY_MISMATCH=0 VERIFY: PASS`。

## 8. 验证层级（#70 / #2651）

- 本单为**子任务**（`Parent: #2778`）：行级只跑受影响包（`backend/handlers`）的定向用例族 + `go build ./...` + 全包编译冒烟 `go test ./... -run '^$'`。
- 全量 `go test ./...` 由 Gate-Board #2450 波次承担（Plan `### Gate Scope`：`Gate Scope: local`、`Gate-Board: #2450`）。
- 未改前端 → 无 ESLint / weapp 产物探针义务；前端文件零改动由 R4 断言。

## 9. 检查模块选择（checks index）

`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:S" --files "backend/handlers/appeal.go,backend/handlers/face_capture.go,backend/handlers/ownership.go,backend/handlers/renewal.go,docs/ops/ascii-message-baseline.txt" --list` 返回：

- `prompts/checks/light-heavy.md`、`prompts/checks/verification-matrix.md`、`prompts/checks/plan-completeness.md`、`prompts/checks/enum-validation.md`、`prompts/checks/db-migration-check.md`
- `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`（状态/体量标签非任务特征标签，未映射 checks 模块 → 按内联最小步骤执行）
- `SKIP:CHECK_NOT_APPLICABLE enum-validation.md`（不改枚举）、`SKIP:CHECK_NOT_APPLICABLE db-migration-check.md`（不改模型、无 migration）
- 无 `WARN:CHECK_CAP`（5 个模块未超 cap）

## 10. 同类路径对称扫描

`grep -n '"message": "order not found"\|"message": "user not found"\|"message": "order id is required"\|"message": "failed to create payment record"' backend/handlers/*.go`：

- 本单 4 个文件内**仅剩** `appeal.go:245`（`ResolveAppeal`，staff 分支，正文明确冻结）→ 符合 D1。
- 其余命中（`order.go`、`warehouse.go`、`user_staff.go`、`wechat_bind.go`、`user_management*.go`、`user_onboarding.go`、`referral.go`、`order_terminate.go`、`repair_request.go`、`wechatpay_prepay.go`、`confirmation_session.go`、`face_review.go`、`financial_ledger_admin.go`、`instrument_media.go`、`technician_profile.go`、`user_settlement.go:1826`）均为**批外/冻结清单**文件，本单不改（§0.B 已声明不在范围），未新增/减少其基线键（`BASELINE_UNRELATED_ROWS_CHANGED=0`）。

## 11. 部署侧事项

无。本单只改后端文案字面量 + 1 行日志 + 基线 + 仓库内证据，不触碰预生产/生产数据、不改路由、不改 DB/API 契约、不改前端。

## 12. Pre-ready Gate

- 报告：`docs/evidence/3132/pre-ready-3132.json`
- 命令：`~/.config/opencode/scripts/pre-ready-check.sh 3132 --summary-file docs/evidence/3132/work-summary.md --changed-files docs/evidence/3132/changed-files.txt --evidence-file docs/evidence/3132/evidence.json --report docs/evidence/3132/pre-ready-3132.json`
- 结果见下方追加行（`RESULT: PASS` 才置 `status:ready`）。

*Model: DeepSeek V4.1 Flash 1017*
