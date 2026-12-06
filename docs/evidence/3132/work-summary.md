# Work Summary — #3132（P2-B5 顾客可见英文 message：申诉/人脸/所有权/续租残留）

## 0. 计划来源与证据锚点

| 项 | 值 |
|----|----|
| Accepted Plan | 评论 IC_kwDORm6ATM8AAAABvI0i4A（`## Accepted Plan (Rev 1)`） |
| plan 快照 | docs/evidence/3132/plan.md（与最新 Accepted Plan 评论字节一致） |
| plan_sha256 | 66b7cd68ed74962ab36be3ee626400ef6ba58fa303c70ea2936503dd036c9784 |
| fix commit | 49d3c26ba3256dbe10e25b9f70e90909053edf29（`fix(issue-3132)`） |
| base（修前） | e31b533b7（origin/develop，首个 fix 提交的父提交） |
| 分支 | issue-3132 |

## 1. 变更清单（逐条对照 Accepted Plan）

| 变更点 | 计划要求 | 实施 | 结果 |
|--------|----------|------|------|
| B1 8 处 message 中文化 | 计划 §0.B 的 S1–S8 | 4 个 handler 共 8 行 message 字面量替换 | 8/8 |
| B2 续租 5xx 补日志 | 固定中文 + log 记录原始错误 | `backend/handlers/renewal.go` 新增 1 行 log.Printf | 完成 |
| B3 基线 scoped 编辑 | 删 3 行 + 改 1 行计数 | 删 face_capture / ownership / renewal 三行；appeal 的 order not found 计数 3 → 1 | 完成 |
| B4 证据执行器 | `scripts/verify-3132.sh` r1–r4，source verify-lib、首行 provenance、末行对账 | 已实现；未加入 runner allowlist（只减不增） | 完成 |
| B5 证据落盘 | docs/evidence/3132/ 全套 | R1–R4 + evidence.json + work-summary + changed-files + plan 快照 | 完成 |

站点对照（旧 → 新；新文案逐字等于两端 ERROR_MESSAGE_MAP 的 L1 中文值）：

| # | 文件（函数） | 旧 | 新 |
|---|---|---|---|
| S1 | `backend/handlers/appeal.go`（SubmitAppeal） | order not found | 未找到订单 |
| S2 | `backend/handlers/appeal.go`（AgreeDamage） | order not found | 未找到订单 |
| S3 | `backend/handlers/face_capture.go`（SubmitFaceCapture） | user not found | 未找到用户 |
| S4 | `backend/handlers/face_capture.go`（GetFaceCaptureStatus） | user not found | 未找到用户 |
| S5 | `backend/handlers/ownership.go`（GetOwnershipInfo） | order id is required | 缺少订单信息 |
| S6 | `backend/handlers/ownership.go`（DownloadOwnershipCertificate） | order id is required | 缺少订单信息 |
| S7 | `backend/handlers/ownership.go`（TriggerOwnershipTransfer） | order id is required | 缺少订单信息 |
| S8 | `backend/handlers/renewal.go`（ConfirmRenewal） | failed to create payment record | 支付创建失败，请重试 |

## 2. 红绿实证

| 站点 | 红（修前，BASE_REF e31b533b7） | 绿（修后工作树） |
|------|-----------|-----------|
| S1–S8 | 8 个站点函数体内旧 ASCII 串各 1 处；四文件「4 键」合计 BEFORE_ASCII_OCC=9（含冻结的 ResolveAppeal 1 处） | 旧串各 0 处、目标中文各 1 处：P2_SITES_ASCII=0、P2_SITES_CJK=8、AFTER_ASCII_OCC=1 |
| 冻结站点 | — | appeal.go 的 ResolveAppeal（staff 分支）仍为 order not found → OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII=1 |
| 全仓闸 | 基线 705 行、全绿 | 基线 702 行、NEW=0 / REMOVED=0 / NEW_ASCII=0 / NEW_EXPR=0 / PARSE_ERROR=0 |

红侧由 R1 直接读 BASE_REF 树派生，不是事后推断；绿侧读工作树同名文件。

## 3. Accepted Plan 对照（逐条）

- §0.B 8 个站点：8/8 已改，函数归属由 R1 按 func 边界逐站点断言。
- D1（只改 8 站点、ResolveAppeal 与 L1 键不动）：OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII=1；L1_KEYS_PC=4、L1_KEYS_MOBILE=4。
- D2（ownership 3 端点不迁组、不改鉴权）：`backend/main.go` 零改动；R3 的 PRODUCT_FILES_CHANGED=4 只含 4 个 handler。
- D3（只改 message + 1 行日志）：MESSAGE_LINES_CHANGED=16（8 删 + 8 增）、NON_MESSAGE_LINES_CHANGED=1、LOG_PRINTF_ADDED=1。
- D4（renewal.go 第 403 行不动）：diff 中无该行。
- D5（基线 scoped）：BASELINE_ADDED_KEYS=0、BASELINE_REMOVED_KEYS=3、BASELINE_MODIFIED_ROWS=1、BASELINE_UNRELATED_ROWS_CHANGED=0。
- D6（不改 verify-2827 脚本）：未触及。
- D7（行级不全量）：R2 只跑受影响用例族 + 全包编译冒烟；全量归 Gate-Board #2450 波次。
- D8（验收工具零改动）：`scripts/scan-ascii-messages.sh`、两端 `frontend-pc/src/services/errorMessages.js` 与 `frontend-mobile/src/services/errorMessages.js`、`frontend-mobile/src/services/errorMessageResolution.mjs` 均未改动（FRONTEND_FILES_CHANGED=0）。

## 4. 测试保真（含回调 / 中间件 / 作用域影响面）

- 受影响用例族选择器：`^(TestAgreeDamage|TestSubmitAppeal|TestFaceCapture|TestRenewal|TestApplyRenewalSideEffects)` → TARGET_TESTS_EXPECTED=28（由 go test -list 独立复算）、TARGET_TESTS_PASSED=28、TARGET_FAILS=0、TARGET_SKIPS=0。
- 真实一次性测试库（TUNELOOP_TEST_DB=tuneloop_test_3132，模板克隆 + 迁移链重放 + 金额列 fail-fast）：DB 不可达时 go test 直接非 0，不 skip。
- 断言保真：TEST_OLD_STRING_ASSERTIONS=0 —— 全仓测试源中「同一行同时含本单 8 个 handler 名与 4 个旧串」的行数为 0，即没有测试断言本单 8 个站点的输出（与计划裁定 7 的 FLIPPED_ASSERTIONS=0 一致）。`backend/handlers/bind_migration_2881_test.go` 的 eofMessage=order not found 属 StaffCancelOrder（K1 保持）。

## 5. 端到端验收（用户可见语义）

- 新文案与两端 L1 值逐字相等：L1_VALUES_MATCH_LITERALS=4（order not found→未找到订单、user not found→未找到用户、order id is required→缺少订单信息、failed to create payment record→支付创建失败，请重试）。
- 语义后果：这 4 个站点由「英文走 L1 映射翻译」变为「直接返回中文」，按 `frontend-mobile/src/services/errorMessageResolution.mjs` 的层序（L2 human_message 直通）顾客可见文本零变化；FRONTEND_FILES_CHANGED=0 证明前端映射键未被删改。
- 5xx 形态：支付创建失败，请重试 不含 INTERNAL_DIAGNOSTIC_MARKERS、非「中文前缀 + 冒号 + ASCII」形态 → 不被诊断拦截；原始错误改由 log.Printf 落日志（`docs/spec/api/api.md` §1.3 口径）。

## 6. Verification Matrix 逐行结果

| 变更点 | 实测证据 | 状态 |
|--------|----------|------|
| R1 8 个站点中文化 + 冻结站点保持 + 全仓扫描无新增 | `docs/evidence/3132/R1-scan.txt`：11 个合同 token 全部命中期望值 | PASS |
| R2 定向回归 + 全包编译冒烟 + 「无旧串断言」反向钉死 | `docs/evidence/3132/R2-tests.txt`：7 个合同 token 全部命中期望值 | PASS |
| R3 构建 + 产品 diff 纪律（只改 message + 1 行日志） | `docs/evidence/3132/R3-build.txt`：5 个合同 token 全部命中期望值 | PASS |
| R4 基线 scoped 变更 + L1 不动点 + 前端零改动 | `docs/evidence/3132/R4-baseline.txt`：9 个合同 token 全部命中期望值 | PASS |

## 7. Evidence Contract

| 行 | 命令 | 产物 | 结果 |
|----|------|------|------|
| R1 | bash scripts/verify-3132.sh r1 | `docs/evidence/3132/R1-scan.txt` | RESULT: PASS（11/11 token） |
| R2 | bash scripts/verify-3132.sh r2 | `docs/evidence/3132/R2-tests.txt` | RESULT: PASS（7/7 token） |
| R3 | bash scripts/verify-3132.sh r3 | `docs/evidence/3132/R3-build.txt` | RESULT: PASS（5/5 token） |
| R4 | bash scripts/verify-3132.sh r4 | `docs/evidence/3132/R4-baseline.txt` | RESULT: PASS（9/9 token） |

四份产物首行均为 provenance（build=1.0.49d3c26ba325、commit=49d3c26ba3256dbe10e25b9f70e90909053edf29、dirty=false），末行 RESULT: PASS；verify_lib_finish 3132 输出 VERIFY_HIT=32 / VERIFY_MISS=0 / VERIFY_MISMATCH=0 / VERIFY: PASS。

## 8. 验证层级（#70 / #2651）

- 本单为子任务（Parent: #2778）：行级只跑受影响包（backend/handlers）的定向用例族 + go build ./... + 全包编译冒烟（go test ./... -run 空选择器）。
- 全量 go test ./... 由 Gate-Board #2450 波次承担（计划 Gate Scope: local + Gate-Board: #2450）。
- 未改前端 → 无 ESLint / weapp 产物探针义务；前端文件零改动由 R4 断言。

## 9. 检查模块选择（checks index）

select-checks.sh（tags: status:todo,size:S；files 为 4 个 handler + 基线）返回 5 个模块：

- light-heavy、verification-matrix、plan-completeness、enum-validation、db-migration-check（均来自 prompts/checks，见 evidence.json 的 checks_applied）
- WARN:CHECK_UNKNOWN_TAG status:todo / WARN:CHECK_UNKNOWN_TAG size:S（状态与体量标签非任务特征标签，未映射模块 → 按内联最小步骤执行）
- SKIP:CHECK_NOT_APPLICABLE enum-validation（不改枚举）、SKIP:CHECK_NOT_APPLICABLE db-migration-check（不改模型、无 migration）
- 无 WARN:CHECK_CAP（5 个模块未超 cap）

## 10. 同类路径对称扫描

全仓 grep 四个旧串的 message 字面量命中：

- 本单 4 个目标文件内仅剩 appeal.go 的 ResolveAppeal 一处（staff 分支，正文明确冻结）→ 符合 D1。
- 其余命中位于 order / warehouse / user_staff / wechat_bind / user_management / user_onboarding / referral / order_terminate / repair_request / wechatpay_prepay / confirmation_session / face_review / financial_ledger_admin / instrument_media / technician_profile / user_settlement 等批外或冻结清单文件，本单不改（计划已声明不在范围），其基线键未新增或减少（BASELINE_UNRELATED_ROWS_CHANGED=0）。

## 11. 部署侧事项

无。本单只改后端文案字面量 + 1 行日志 + 基线 + 仓库内证据；不触碰预生产/生产数据，不改路由、不改 DB/API 契约、不改前端。

## 12. Pre-ready Gate

- 报告：docs/evidence/3132/pre-ready-3132.json
- 命令：pre-ready-check.sh 3132 --summary-file docs/evidence/3132/work-summary.md --changed-files docs/evidence/3132/changed-files.txt --evidence-file docs/evidence/3132/evidence.json --report docs/evidence/3132/pre-ready-3132.json
- 受影响命令（P4）：
  GOTMP="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp/gotmp"; mkdir -p "$GOTMP"; cd backend && TMPDIR="$GOTMP" go test ./handlers -run '^(TestAgreeDamage|TestSubmitAppeal|TestFaceCapture|TestRenewal|TestApplyRenewalSideEffects)' -count=1
- 测试库与临时目录由 gate 进程的环境提供（与 R2 同一口径）：POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER / POSTGRES_PASSWORD / TUNELOOP_TEST_DB / TMPDIR。不写死任何主机或端口；DB 不可达时 go test 直接非 0。
  （链接器单次需 >1GB 临时空间；容器内 /tmp 是 3.8G 的 tmpfs 且已用 78%，故 TMPDIR 指向仓库主工作树的 tmp/gotmp，不是代码问题）
- 结果见下方追加行（RESULT: PASS 才置 status:ready）。

*Model: DeepSeek V4.1 Flash 1017*

### Gate 结果（追加）

```text
RESULT: PASS
CHECK:P1 PASS plan has Verification Matrix / Input Truth & Tool Preflight / Decision Lock / Out of Scope
CHECK:P2 PASS Work Summary covers all 4 matrix rows with PASS/N/A
CHECK:P3 PASS all referenced evidence paths exist and are durable
CHECK:P4 PASS all 1 affected command(s) passed
CHECK:P6 PASS all changed files are declared in the plan
CHECK:P11 PASS isolated worktree
CHECK:P12 PASS Evidence Contract complete: 4 row(s) match the plan and have durable artifacts
CHECK:P13 PASS fix commit / evidence artifacts are on origin/issue-3132
CHECK:P14 PASS artifact provenance matches evidence (4 artifacts)
CHECK:P18 PASS tooling_commit matches the running scripts (0efb1daa4d7e8ba497d2eb6efdfa6c08bd94417f)
CHECK:P19 PASS claim base is an ancestor
CHECK:P20 PASS no local full-suite trace in the evidence artifacts
CHECK:P21 PASS checks_applied lists known modules including the required baseline
PLAN_SHA:66b7cd68ed74962ab36be3ee626400ef6ba58fa303c70ea2936503dd036c9784
SUMMARY: pass=14 warn=0 fail=0 na=7
```

完整明细：docs/evidence/3132/pre-ready-3132.json
