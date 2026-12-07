## Accepted Plan (Rev 1)

Issue: #3132 — [Sub-task of #2778] P2-B5 顾客可见英文 message：申诉/人脸/所有权/续租残留（4 unique / 8 occ）
Checks-Index: v1

> **Architect 裁定摘要（只读核对：`origin/develop` @ `e31b533b7`）**
>
> 1. **范围与正文逐条吻合，8 处站点实测成立**：`appeal.go` 2 处（`SubmitAppeal:497`、`AgreeDamage:642`）、`face_capture.go` 2 处（`SubmitFaceCapture:86`、`GetFaceCaptureStatus:210`）、`ownership.go` 3 处（`GetOwnershipInfo:22`、`DownloadOwnershipCertificate:47`、`TriggerOwnershipTransfer:97`）、`renewal.go` 1 处（`ConfirmRenewal:361`）。四文件 `"message"` 字面量实测计数 = 3 / 2 / 3 / 1（合计 9），减去 `appeal.go:245`（`ResolveAppeal`，staff 分支，冻结）即正文的 **8 处 / 4 unique**。
> 2. **正文路由表有 1 条路径不存在，必须按注册表更正**：正文把 `SubmitAppeal` 的路径记为 `/api/user/appeals`（**该路径未注册**），`scripts/api-endpoint-check.sh --check` 实测该路径判 `UNKNOWN_ENDPOINT`（8 条里 7 条命中、1 条未命中）；真实注册是 **`POST /api/appeals`**（`backend/main.go:899`，`userOptionalAuth` 组）。更正后 8 条端点 `OK=8 UNKNOWN=0 TOTAL=8`（见 §0.A）。本单**不改路由**，只更正单据口径。
> 3. **3 个 ownership 端点不在「顾客可选鉴权」组，这是既有归属事实、不改路由**：`GetOwnershipInfo` / `DownloadOwnershipCertificate` / `TriggerOwnershipTransfer` 注册在 `userRequired := authRequired.Group("")`（`main.go:619-623`），中间件为严格 `IAMInterceptor`（`main.go:301`），与 `face_capture` / `renewal` / `appeal` 的 `userOptionalAuth`（`main.go:779-782`）不同。本单**只中文化 message**（staff 与顾客同为中文使用者），**不迁组、不改鉴权**；可达性归属若需调整另立 Issue（Out of Scope）。
> 4. **L1 键处理：只改文案、不删键，新文案逐字等于 L1 中文值**：4 个键（`order not found` / `user not found` / `order id is required` / `failed to create payment record`）在两端 `ERROR_MESSAGE_MAP` 各出现 1 次（实测 pc=1 / mobile=1）。批外仍有发射方（`appeal.go:159` `GetAppeal`、`:231/:245` `ResolveAppeal`、`user_settlement.go:1826` `StaffRefundOrder`、`order_terminate.go`、`warehouse.go`、`user_staff.go` 等），**禁止删键**。新文案逐字等于 L1 中文（`未找到订单` / `未找到用户` / `缺少订单信息` / `支付创建失败，请重试`）→ 中文走 L2 `human_message` 直通，顾客可见文本**零变化**。
> 5. **`renewal.go:361` 是 5xx，必须「固定中文 + 日志」**：`code=50000` 且当前**未记录**原始错误；按 `docs/spec/api/api.md` §1.3「5xx 文案必须是固定字面量、禁止拼接 `err.Error()`，诊断只能进日志」→ 新增 1 行 `log.Printf("[ConfirmRenewal] create payment record failed: %v", err)`。因此产品 diff = 8 行 `message` + 1 行 `log.Printf`（正文验收 2 的「仅 8 行 message」按此口径理解为「message 行 8 行」；日志行由正文范围段明确要求，见 D3）。
> 6. **`renewal.go:403` 不动**：同为 `50000` 的 `创建支付记录失败，请稍后重试` 已是中文（不入 ASCII 基线），且改它会**改变**用户可见文案；本单以「零可见变化」为唯一裁据（D4）。两处措辞统一属风格问题，不在本单扩围。
> 7. **既有断言无需翻转**：全仓 `*_test.go` 对 4 个旧英文串的引用共 11 行，逐行归属后**无一断言本单 8 个站点的输出**（`bind_migration_2881_test.go:461` 属 `StaffCancelOrder`；`points_grant_test.go:107` 是表驱动用例名；`iam_proxy_test.go` / `iam_client*_test.go` / `iam_orphan_ledger_2839_test.go` 是 IAM 桩响应；`self_query_tenant_scope_2621_test.go:216` 是 `NotContains` 负向断言且打的是 `CalculatePayment`）→ **`FLIPPED_ASSERTIONS=0`**，R2 以 `TEST_OLD_STRING_ASSERTIONS=0` 反向钉死「没有测试断言这 8 个站点」。
> 8. **基线 scoped 编辑，不跑全仓 `--update-baseline`**：只删 3 行（`face_capture.go` 的 `user not found`、`ownership.go` 的 `order id is required`、`renewal.go` 的 `failed to create payment record`）+ 改 1 行计数（`appeal.go` 的 `order not found` 3 → 1）。实测当前基线 `BASELINE_ROWS=705`、`NEW=0`、`REMOVED=0`（全绿）。已核 `scripts/verify-2827.sh` 的 `EXEMPT_UNIQUE=9` / `EXEMPT_ROWS_PRESENT=9` 读的是 **`PREFIX_COMMIT^` 的修前树**与 `EXEMPT_MESSAGES` 名单（不读 live 基线计数），r5 的 `FROZEN_*` 钉在 #2827 fix commit → 本单 scoped 编辑**不使其转红**（D5）。

### 0. 现状判定（逐条，只读核对 `origin/develop` @ `e31b533b7`）

**A. 路由归属（唯一权威 = `backend/main.go` 注册行；`bash scripts/api-endpoint-check.sh --check` 实测 `OK=8 UNKNOWN=0 TOTAL=8`）**

| handler | 注册（方法 路径） | 组 / 中间件 | 正文口径 | 判定 |
|---|---|---|---|---|
| `SubmitAppeal`（`appeal.go:497`） | `POST /api/appeals`（`main.go:899`） | `userOptionalAuth`（`OptionalIAMInterceptor`，`main.go:779-782`） | 正文记为 `/api/user/appeals` → **该路径未注册**（`UNKNOWN_ENDPOINT`），已更正 | 本单改 |
| `AgreeDamage`（`appeal.go:642`） | `POST /api/appeals/:id/agree`（`main.go:900`） | `userOptionalAuth` | 与正文一致 | 本单改 |
| `SubmitFaceCapture`（`face_capture.go:86`） | `POST /api/user/face-capture`（`main.go:840`） | `userOptionalAuth` | 与正文一致 | 本单改 |
| `GetFaceCaptureStatus`（`face_capture.go:210`） | `GET /api/user/face-capture/status`（`main.go:841`） | `userOptionalAuth` | 与正文一致 | 本单改 |
| `GetOwnershipInfo`（`ownership.go:22`） | `GET /api/user/ownership/:id`（`main.go:621`） | `userRequired`（= `authRequired.Group("")`，严格 `IAMInterceptor`） | 正文列为顾客可达 → 实际为严格鉴权组 | 本单改（见 D2） |
| `DownloadOwnershipCertificate`（`ownership.go:47`） | `GET /api/user/ownership/:id/download`（`main.go:622`） | `userRequired` | 同上 | 本单改 |
| `TriggerOwnershipTransfer`（`ownership.go:97`） | `POST /api/orders/:id/transfer-ownership`（`main.go:623`） | `userRequired` | 同上 | 本单改 |
| `ConfirmRenewal`（`renewal.go:361`） | `POST /api/orders/:id/renewal/confirm`（`main.go:830`） | `userOptionalAuth` | 与正文一致 | 本单改 |
| `ResolveAppeal`（`appeal.go:245`） | `PUT /api/appeals/:id/resolve`（`main.go:762`） | `authRequired`（staff） | 正文列为「不在范围」 | **不动**（保持英文） |

**B. 8 个站点清单（旧 → 新，逐字）**

| # | 文件:行 | 函数 | 旧 ASCII | 新中文（= 两端 L1 值） |
|---|---|---|---|---|
| S1 | `backend/handlers/appeal.go:497` | `SubmitAppeal` | `order not found` | `未找到订单` |
| S2 | `backend/handlers/appeal.go:642` | `AgreeDamage` | `order not found` | `未找到订单` |
| S3 | `backend/handlers/face_capture.go:86` | `SubmitFaceCapture` | `user not found` | `未找到用户` |
| S4 | `backend/handlers/face_capture.go:210` | `GetFaceCaptureStatus` | `user not found` | `未找到用户` |
| S5 | `backend/handlers/ownership.go:22` | `GetOwnershipInfo` | `order id is required` | `缺少订单信息` |
| S6 | `backend/handlers/ownership.go:47` | `DownloadOwnershipCertificate` | `order id is required` | `缺少订单信息` |
| S7 | `backend/handlers/ownership.go:97` | `TriggerOwnershipTransfer` | `order id is required` | `缺少订单信息` |
| S8 | `backend/handlers/renewal.go:361` | `ConfirmRenewal` | `failed to create payment record` | `支付创建失败，请重试` |

**C. 修前 / 修后文件级计数（`"message": "<字面量>"` 精确匹配）**

| 文件 | 修前 ASCII occ（4 键合计） | 修后 ASCII occ | 说明 |
|---|---:|---:|---|
| `backend/handlers/appeal.go` | 3 | 1 | 仅剩 `ResolveAppeal:245`（冻结） |
| `backend/handlers/face_capture.go` | 2 | 0 | 两处均在范围内 |
| `backend/handlers/ownership.go` | 3 | 0 | 三处均在范围内 |
| `backend/handlers/renewal.go` | 1 | 0 | 唯一一处 |
| **合计** | **9** | **1** | 差值 8 = 本单站点数 |

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 路由唯一权威 | `backend/main.go`；`api := newAPIGroup(r)`（`:156`）、`authRequired`（`:300-304`）、`userRequired := authRequired.Group("")`（`:619`）、`userOptionalAuth := api.Group("")`（`:779-782`）逐行核对，见 §0.A |
| 端点真值核对 | `bash scripts/api-endpoint-check.sh --check tmp/endpoints-3132.txt` 入库原文含 `UNKNOWN_ENDPOINT` 与被测 8 条中 7 条命中的结论（exit 1）；把 `/api/user/appeals` 改为 `POST /api/appeals`、`/api/user/appeals/:id/agree` 改为 `POST /api/appeals/:id/agree` 后 8 条全部命中（exit 0） |
| 文案扫描唯一权威 | `scripts/scan-ascii-messages.sh`（`--report` / `--check` / `--update-baseline`），根 = `backend/handlers` + `backend/middleware`（排除 `*_test.go`）；本单实测 `CURRENT_TOTAL=967`、`CURRENT_ROWS=705`、`BASELINE_ROWS=705`、`NEW=0`、`REMOVED=0`、`EXPR_TOTAL=47`、`EXPR_BASELINE_ROWS=25`、`NEW_EXPR=0`、`NEW_ASCII=0`、`PARSE_ERROR=0`（基线全绿） |
| 差异核对（Input Truth vs 正文） | ① 正文的 `/api/user/appeals` 与 `/api/user/appeals/:id/agree` 两条路径均未注册 → 更正为 `POST /api/appeals` / `POST /api/appeals/:id/agree`（§0.A，不改代码）；② 正文「4 unique / 8 occ」与实测一致（9 occ − 1 冻结 = 8）；③ 正文 3 个 ownership 端点为严格鉴权组（§0.A）→ 只改文案（D2） |
| L1 映射真值 | `frontend-pc/src/services/errorMessages.js` 与 `frontend-mobile/src/services/errorMessages.js` 的 4 个键各 1 行，中文值逐字读取为 `未找到用户` / `未找到订单` / `缺少订单信息` / `支付创建失败，请重试`；本单不改映射表 |
| 5xx 形态真值 | `docs/spec/api/api.md` §1.3（5xx 文案口径 #2560）：固定字面量、禁止拼接 `err.Error()`、诊断进日志；`支付创建失败，请重试` 不含 `INTERNAL_DIAGNOSTIC_MARKERS` 任何标记、非「中文前缀 + 冒号 + ASCII 尾串」形态 → L2 `human_message` 原样透传（`frontend-mobile/src/services/errorMessageResolution.mjs:58-90`） |
| 断言基线 | 全仓 `*_test.go` 对 4 个旧串共 11 行引用，逐行归属后**无一行断言本单 8 个站点**（见裁定 7）；`ownership.go` 的 3 个 handler 无任何测试直接调用（`grep -rn 'GetOwnershipInfo\|DownloadOwnershipCertificate\|TriggerOwnershipTransfer' backend --include='*_test.go'` 空） |
| 不重跑的既有证据 | `scripts/verify-2827.sh` r4 的 `EXEMPT_UNIQUE` / `EXEMPT_ROWS_PRESENT` 读 `PREFIX_COMMIT^` 修前树与 `EXEMPT_MESSAGES` 名单（非 live 基线计数），r5 的 `FROZEN_*` 钉在 #2827 fix commit（#3093 已消除时间耦合）→ scoped 编辑不使其转红（D5） |
| 损坏输入拒绝 | ① 任一站点漏译 → `P2_SITES_ASCII` 大于 0；② 多改/少改站点 → `AFTER_ASCII_OCC` 不等于 1；③ 顺手改 `ResolveAppeal` → `OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII` 归零；④ 英文搬到 `data`/变量 → `SCAN_NEW_ASCII` 大于 0；⑤ 5xx 写成「中文 + `err.Error()`」→ `SCAN_NEW_EXPR` 大于 0；⑥ 全仓刷新基线 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0 |
| 工具盲区 | ① 扫描器只按文件+字面量计数，不做「函数 → 路由」归属 → §0.A 由人工逐行核对 `main.go`，R1 用「函数体内旧串消失 + 新串出现」逐站点判据补偿；② 扫描器不判定 `data` 载荷里的英文字符串 → R1 的 `AFTER_ASCII_OCC=1`（只统计 `"message": "<literal>"` 形态）不足以覆盖载荷搬运，故 R3 以 `NON_MESSAGE_LINES_CHANGED=1` 反向钉死「产品 diff 只有 8 行 message + 1 行日志」 |
| 轻/重边界 | analyze/review 只读（`gh` / `git` / `grep` / 扫描器 / `api-endpoint-check` / `plan-lint`）；`go build` / `go test` 属 work 阶段，经 `scripts/heavy-run.sh`（host 锁）执行 |
| checks 选择器输出 | `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:S" --files "backend/handlers/appeal.go,backend/handlers/face_capture.go,backend/handlers/ownership.go,backend/handlers/renewal.go,docs/ops/ascii-message-baseline.txt" --list` → `prompts/checks/light-heavy.md`、`prompts/checks/verification-matrix.md`、`prompts/checks/plan-completeness.md`、`prompts/checks/enum-validation.md`、`prompts/checks/db-migration-check.md`，并输出 `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S`（状态与体量标签非任务特征标签，已按内联最小步骤执行）；`enum-validation` / `db-migration-check` 经内联核对判定 `N/A`（本单不改枚举、不改模型、无 migration），记为 `SKIP:CHECK_NOT_APPLICABLE`；`evidence.json` 的 `checks_applied` 必须恰好记录 selector 返回的这 5 个模块 basename（P21 校验非空且含 baseline 三件） |

### 2. 语义变更：被翻转 / 保持的既有断言

**翻转（0 行）**

| # | 断言（文件:行 / 用例） | 旧 | 新 | 依据 |
|---|---|---|---|---|
| — | 无 | — | — | 见裁定 7：全仓 11 行旧串引用经逐行归属，无一断言本单 8 个站点；R2 以 `TEST_OLD_STRING_ASSERTIONS=0` 钉死 |

**保持（必须在 evidence 中反向证明未变）**

| # | 断言 | 保持值 | 理由 |
|---|---|---|---|
| K1 | `backend/handlers/bind_migration_2881_test.go:461`（`ORDER_STAFF_CANCEL`） | `eofMessage: "order not found"` | `StaffCancelOrder` 不在本单 8 站点，本单不改（D1） |
| K2 | 全部 `eofStatus` / `eofCode` 断言 | 原值 | 只改 `message` 字面量（D3） |
| K3 | 两端 `ERROR_MESSAGE_MAP` 的 4 个键及中文值 | 原值 | 键仍被批外 emitter 使用，删键会让那些端点英文外溢（D1） |
| K4 | `appeal.go:245`（`ResolveAppeal`）的 `order not found` | 英文 | staff 分支，正文「不在范围」（D1） |
| K5 | `docs/ops/ascii-message-baseline.txt` 中与本单 4 行无关的行 | 原值 | scoped 编辑（D5） |

### 3. 变更点（逐项，含验证方式）

- **B1 4 个 handler 的 8 处文案中文化**：按 §0.B 逐站点替换 `"message"` 字面量；`code` / HTTP 状态 / 分支顺序 / 判定条件 / `data` 字段 / 既有日志零改动。验证：R1（`P2_SITES_ASCII=0`、`P2_SITES_CJK=8`、`AFTER_ASCII_OCC=1`）、R3（`MESSAGE_LINES_CHANGED=16`、`PRODUCT_FILES_CHANGED=4`）。
- **B2 `renewal.go:361` 补日志（唯一非 message 变更）**：在 50000 响应前新增 `log.Printf("[ConfirmRenewal] create payment record failed: %v", err)`，保持 `err` 不进 `message`。验证：R3（`LOG_PRINTF_ADDED=1`、`NON_MESSAGE_LINES_CHANGED=1`）。
- **B3 基线 scoped 编辑**：删 3 行 + 改 1 行计数（§0.C），其余行零改动。验证：R4（`BASELINE_REMOVED_KEYS=3`、`BASELINE_MODIFIED_ROWS=1`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_APPEAL_ORDER_NOT_FOUND=1`）。
- **B4 证据执行器**：新增 `scripts/verify-3132.sh`（`r1`–`r4`），`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3132`、末行由 `verify_lib_finish 3132` 对账；重命令经 `scripts/heavy-run.sh`；**不加入** `scripts/tests/verify-runners-allowlist.txt`（只减不增）。验证：R1–R4 的 command 列。
- **B5 证据落盘**：`docs/evidence/3132/{R1-scan,R2-tests,R3-build,R4-baseline}.txt`、`evidence.json`、`work-summary.md`、`changed-files.txt`、`plan.md`、`pre-ready-3132.json`。验证：R1–R4 + P12 / P13。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 8 个站点中文化 + 冻结站点保持 + 全仓扫描无新增 | `backend/handlers/appeal.go`、`backend/handlers/face_capture.go`、`backend/handlers/ownership.go`、`backend/handlers/renewal.go`、`scripts/verify-3132.sh` | `bash scripts/verify-3132.sh r1` | 修后 HEAD（`origin/develop` 差分）+ 已提交基线 | 后端 | 8 个站点函数体内旧 ASCII 串 0 处、目标中文各 1 处（`P2_SITES_TOTAL=8` / `P2_SITES_CJK=8` / `P2_SITES_ASCII=0`）；四文件 ASCII occ 9 → 1（余 `ResolveAppeal`）；`ResolveAppeal` 仍为英文；全仓扫描 `NEW=0` / `NEW_ASCII=0` / `NEW_EXPR=0` / `PARSE_ERROR=0` | R1 |
| R2 定向回归 + 全包编译冒烟 + 「无旧串断言」反向钉死 | `backend/handlers/appeal.go`、`backend/handlers/face_capture.go`、`backend/handlers/ownership.go`、`backend/handlers/renewal.go`、`scripts/verify-3132.sh` | `bash scripts/verify-3132.sh r2` | 修后干净工作树 + 一次性测试库 | 后端（handlers） | 受影响用例族 28 例全部 PASS、0 FAIL、0 SKIP；全包编译冒烟退出 0；`TEST_OLD_STRING_ASSERTIONS=0`（无测试断言本单 8 站点） | R2 |
| R3 构建 + 产品 diff 纪律（只改 message + 1 行日志） | `backend/handlers/appeal.go`、`backend/handlers/face_capture.go`、`backend/handlers/ownership.go`、`backend/handlers/renewal.go`、`scripts/verify-3132.sh` | `bash scripts/verify-3132.sh r3` | 修后 fix commit 对 `origin/develop` 的产品文件 diff | 后端 | 构建退出 0；产品文件变更数 = 4；变更行 = 8 删 + 8 增（全部含 `"message":`）+ 1 行 `log.Printf`；非 message 变更行 = 1 | R3 |
| R4 基线 scoped 变更 + L1 不动点 + 前端零改动 | `docs/ops/ascii-message-baseline.txt`、`scripts/verify-3132.sh` | `bash scripts/verify-3132.sh r4` | 修后基线 vs 修前基线（`fix^`） | 仓库 | 基线新增键 0、删除键 3、修改计数 1 行（`appeal.go` 的 `order not found` 由 3 改为 1）、非本单行零改动；两端 L1 4 键仍在且中文值与新字面量逐字相等；前端文件零改动 | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修前树 = `git show <first-fix>^:backend/handlers/<4 文件>`；修后 = 工作树同名文件；§0.B 的 8 个 `(文件, 函数, 旧串, 新串)` 元组 | `bash scripts/verify-3132.sh r1` | `docs/evidence/3132/R1-scan.txt` | provenance 首行；`P2_SITES_TOTAL=8`、`P2_SITES_CJK=8`、`P2_SITES_ASCII=0`、`BEFORE_ASCII_OCC=9`、`AFTER_ASCII_OCC=1`、`OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII=1`、`SCAN_NEWKEYS=0`、`SCAN_NEW_ASCII=0`、`SCAN_NEW_EXPR=0`、`SCAN_PARSE_ERROR=0`、`SCAN_CHECK_EXIT=0`；末行 `RESULT: PASS` | 漏译任一站点 → `P2_SITES_ASCII` 大于 0 且 `P2_SITES_CJK` 小于 8；顺手改 `ResolveAppeal` → `OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII` 归零且 `AFTER_ASCII_OCC` 小于 1；把英文搬到 `data`/变量形态 → `SCAN_NEW_ASCII` 大于 0；5xx 写成「中文 + err.Error()」→ `SCAN_NEW_EXPR` 大于 0；未跑扫描 → `SCAN_CHECK_EXIT` 非 0 |
| R2 | 真实一次性测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB` 可覆盖；不可达硬失败，禁 skip）+ 用例族选择器 `TestAgreeDamage*` / `TestSubmitAppeal*` / `TestFaceCapture*` / `TestRenewal*` / `TestApplyRenewalSideEffects*` | `bash scripts/verify-3132.sh r2` | `docs/evidence/3132/R2-tests.txt` | provenance 首行；`TARGET_TESTS_EXPECTED=28`、`TARGET_TESTS_PASSED=28`、`TARGET_FAILS=0`、`TARGET_SKIPS=0`、`GO_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`TEST_OLD_STRING_ASSERTIONS=0`；末行 `RESULT: PASS` | 用例族零匹配（死选择器）→ `TARGET_TESTS_PASSED` 小于 28；DB 不可用而 skip → `TARGET_SKIPS` 大于 0；改动了 `code`/HTTP 导致既有用例红 → `TARGET_FAILS` 大于 0 且 `GO_TEST_EXIT` 非 0；新增/遗留旧串断言 → `TEST_OLD_STRING_ASSERTIONS` 大于 0；编译失败 → `COMPILE_SMOKE_EXIT` 非 0 |
| R3 | 本单 fix commit 对 `origin/develop` 的 `backend/handlers/` 产品 diff（`git diff -U0`） | `bash scripts/verify-3132.sh r3` | `docs/evidence/3132/R3-build.txt` | provenance 首行；`BUILD_EXIT=0`、`PRODUCT_FILES_CHANGED=4`、`MESSAGE_LINES_CHANGED=16`、`NON_MESSAGE_LINES_CHANGED=1`、`LOG_PRINTF_ADDED=1`；末行 `RESULT: PASS` | 改 `code`/HTTP/分支 → `NON_MESSAGE_LINES_CHANGED` 大于 1；多改一个产品文件 → `PRODUCT_FILES_CHANGED` 不等于 4；漏改站点 → `MESSAGE_LINES_CHANGED` 小于 16；只改文案不补日志 → `LOG_PRINTF_ADDED` 归零；编译失败 → `BUILD_EXIT` 非 0 |
| R4 | 修前基线 `git show <first-fix>^:docs/ops/ascii-message-baseline.txt` + 两端 `ERROR_MESSAGE_MAP` + `git diff --name-only -- frontend-pc frontend-mobile` | `bash scripts/verify-3132.sh r4` | `docs/evidence/3132/R4-baseline.txt` | provenance 首行；`BASELINE_ADDED_KEYS=0`、`BASELINE_REMOVED_KEYS=3`、`BASELINE_MODIFIED_ROWS=1`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_APPEAL_ORDER_NOT_FOUND=1`、`L1_KEYS_PC=4`、`L1_KEYS_MOBILE=4`、`L1_VALUES_MATCH_LITERALS=4`、`FRONTEND_FILES_CHANGED=0`；末行 `RESULT: PASS` | 全仓刷新基线（`--update-baseline`）→ `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0 或 `BASELINE_REMOVED_KEYS` 远大于 3；删 L1 键 → `L1_KEYS_PC` 小于 4；文案与 L1 值不一致（如写成「订单不存在」）→ `L1_VALUES_MATCH_LITERALS` 小于 4；顺手改前端 → `FRONTEND_FILES_CHANGED` 大于 0 |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance`）。
- **title/section order**：provenance → 本合同 token 行 → `RESULT: PASS|FAIL`（`verify_lib_finish` 对账）。
- **ID set**：R1 = 11 token；R2 = 7；R3 = 5；R4 = 9；不得增删。
- **language**：token 名全大写英文，取值为整数（`0`/`1`/计数）。
- **derived values**：`BEFORE_*` 由 `fix^` 单文件计数派生；`AFTER_*` 由同一文件在当前树上的 `"message": "<literal>"` 计数派生；`P2_SITES_*` 由「函数体（`awk` 从 `^func` 到下一个 `^func`）内含旧串 / 含新串」逐站点派生；`BASELINE_*` 由 `fix^` 基线与当前基线逐行比对派生；`TEST_OLD_STRING_ASSERTIONS` 由测试源「同文件行同时含 handler 名与旧串」派生；禁止手填。
- **negative**：见 G0 各行 negative 列；`negative_result` 必须写入 `docs/evidence/3132/evidence.json`。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3132.sh r1` | `docs/evidence/3132/R1-scan.txt` | exit 0；首行 provenance；含 `P2_SITES_TOTAL=8`、`P2_SITES_CJK=8`、`P2_SITES_ASCII=0`、`BEFORE_ASCII_OCC=9`、`AFTER_ASCII_OCC=1`、`OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII=1`、`SCAN_NEWKEYS=0`、`SCAN_NEW_ASCII=0`、`SCAN_NEW_EXPR=0`、`SCAN_PARSE_ERROR=0`、`SCAN_CHECK_EXIT=0`；末行 `RESULT: PASS` | PASS（11 token 全为期望值） | 漏译任一站点 → `P2_SITES_ASCII` 大于 0；改到冻结的 `ResolveAppeal` → `OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII` 归零；新增英文或表达式外溢 → `SCAN_NEW_ASCII` 或 `SCAN_NEW_EXPR` 大于 0 | dev |
| R2 | `bash scripts/verify-3132.sh r2` | `docs/evidence/3132/R2-tests.txt` | exit 0；首行 provenance；含 `TARGET_TESTS_EXPECTED=28`、`TARGET_TESTS_PASSED=28`、`TARGET_FAILS=0`、`TARGET_SKIPS=0`、`GO_TEST_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`TEST_OLD_STRING_ASSERTIONS=0`；末行 `RESULT: PASS` | PASS（7 token 全为期望值） | 选择器零匹配 → `TARGET_TESTS_PASSED` 小于 28；DB 不可用被 skip → `TARGET_SKIPS` 大于 0；改码导致用例红 → `TARGET_FAILS` 大于 0；遗留旧串断言 → `TEST_OLD_STRING_ASSERTIONS` 大于 0 | dev |
| R3 | `bash scripts/verify-3132.sh r3` | `docs/evidence/3132/R3-build.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`PRODUCT_FILES_CHANGED=4`、`MESSAGE_LINES_CHANGED=16`、`NON_MESSAGE_LINES_CHANGED=1`、`LOG_PRINTF_ADDED=1`；末行 `RESULT: PASS` | PASS（5 token 全为期望值） | 改 `code`/HTTP/分支 → `NON_MESSAGE_LINES_CHANGED` 大于 1；多改产品文件 → `PRODUCT_FILES_CHANGED` 不等于 4；漏改站点 → `MESSAGE_LINES_CHANGED` 小于 16；编译失败 → `BUILD_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3132.sh r4` | `docs/evidence/3132/R4-baseline.txt` | exit 0；首行 provenance；含 `BASELINE_ADDED_KEYS=0`、`BASELINE_REMOVED_KEYS=3`、`BASELINE_MODIFIED_ROWS=1`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_APPEAL_ORDER_NOT_FOUND=1`、`L1_KEYS_PC=4`、`L1_KEYS_MOBILE=4`、`L1_VALUES_MATCH_LITERALS=4`、`FRONTEND_FILES_CHANGED=0`；末行 `RESULT: PASS` | PASS（9 token 全为期望值） | 全仓刷新基线 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_PC` 小于 4；文案与 L1 值不一致 → `L1_VALUES_MATCH_LITERALS` 小于 4；顺手改前端 → `FRONTEND_FILES_CHANGED` 大于 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3132/R1-scan.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3132/R2-tests.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3132/R3-build.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3132/R4-baseline.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 范围 = 正文 8 个站点（§0.B）；`appeal.go:245`（`ResolveAppeal`，`authRequired` staff）与两端 `ERROR_MESSAGE_MAP` 一律不动 | Architect | 本计划接受即锁定 | 扩围到 `ResolveAppeal` 会让 `OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII` 归零、`AFTER_ASCII_OCC` 小于 1；删 L1 键会让 `appeal.go` / `user_settlement.go` / `warehouse.go` / `user_staff.go` 等批外 emitter 的英文重新外溢 |
| D2 3 个 ownership 端点虽在 `userRequired`（严格 `IAMInterceptor`）而非 `userOptionalAuth`，仍按 Owner 决策 C1 与父单 P2-4 批次归属中文化；**不迁组、不改鉴权、不改路由** | Architect | 本计划接受即锁定 | 迁组会引入鉴权语义变更（超出文案单范围、需独立 Issue 与 Owner 决策）；不迁组不影响本单验收（staff 与顾客同为中文使用者） |
| D3 只改 `"message"` 字面量：`code`、HTTP 状态、分支顺序、判定条件、`data` 字段零改动；唯一例外是 `renewal.go:361` 新增 1 行 `log.Printf`（正文范围段明确要求，`api.md` §1.3 5xx 口径） | Architect | 本计划接受即锁定 | 改码会让 R3 的 `NON_MESSAGE_LINES_CHANGED` 大于 1、`PRODUCT_FILES_CHANGED` 不等于 4，并让已有用例族（R2）与前端 `code_map` 漂移 |
| D4 `renewal.go:403` 的 `创建支付记录失败，请稍后重试` 不动：已是中文、不入 ASCII 基线，改它会**改变**用户可见文案；与 :361 的措辞统一属风格问题，不扩围 | Architect | 本计划接受即锁定 | 扩围会同时违反「顾客可见文本零变化」与正文验收 2 的变更面约束 |
| D5 基线按本单 4 行 scoped 编辑（删 3 + 改 1），不跑全仓 `--update-baseline` | Architect | 本计划接受即锁定 | 全仓刷新会删除大量历史 stale 键并令 `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；同族先例 #2797 / #3089 / #3090 / #3092 均为 scoped 编辑 |
| D6 `scripts/verify-2827.sh` 的 r4/r5 不在本单执行也不修改：其 `EXEMPT_*` 读修前树与名单、`FROZEN_*` 钉在 #2827 fix commit，本单 scoped 编辑不影响其判定（已静态核对，见 §1「不重跑」行） | Architect | 本计划接受即锁定 | 若审计要求重跑并转红，属验收工具时间耦合（#3093 同类），按 `acceptance_gap` 另立 Follow-up，不在本单改工具 |
| D7 全量回归不在本单行级执行（#2651）：行级只跑受影响用例族 + 全包编译冒烟，全量由 Gate-Board #2450 波次承担 | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D8 验收工具与语义零改动：不改 `scripts/scan-ascii-messages.sh`、不改基线语义、不改 `errorMessageResolution.mjs` 层序、不新增 i18n 键 | Architect | 本计划接受即锁定 | 同批改验收工具或层序会构成「改规则适配实现」，审计 REJECT |

## Out of Scope

- **`appeal.go:245`（`ResolveAppeal`）与 `:159`（`GetAppeal`）**：`authRequired` staff 分支，正文明确排除（D1）。
- **`renewal.go:403`**：已是中文且不在 ASCII 基线，改它会改变用户可见文案（D4）。
- **3 个 ownership 端点的路由/鉴权归属**：`userRequired`（严格 `IAMInterceptor`）与正文「顾客可直连」的表述差异已登记（§0.A、D2），调整需独立 Issue。
- **`docs/spec/api/api.md` §1.3 / `docs/ops/ascii-message-scope.md`**：零改动——前者已规定 5xx 与中文文案口径，后者 §1.1 的 `appeal.go` 11/19、`face_capture.go` 8/10、`ownership.go` 5/7、`renewal.go` 2/2 是 #2827 修前快照（历史值，不改）；本单属 P2-4 批次内文件，不构成 §2 冻结清单扩围。
- **前端 `ERROR_MESSAGE_MAP` / `resolveErrorMessage` / 层序**：零改动（D1/D8）。
- **全仓基线刷新**（`--update-baseline`）：不做（D5）。
- **全量回归与前端构建**：由 Gate-Board #2450 波次承担（D7）。

## Dependencies

无

## Core Update

无（本单是 `docs/spec/api/api.md` §1.3 用户可见文案口径的执行，不修改任何核心文档；`docs/ops/ascii-message-scope.md` 的 P2 全集与冻结清单保持不变）。

### Files

- `backend/handlers/appeal.go`
- `backend/handlers/face_capture.go`
- `backend/handlers/ownership.go`
- `backend/handlers/renewal.go`
- `docs/ops/ascii-message-baseline.txt`
- `scripts/verify-3132.sh`
- `docs/evidence/3132/plan.md`
- `docs/evidence/3132/R1-scan.txt`
- `docs/evidence/3132/R2-tests.txt`
- `docs/evidence/3132/R3-build.txt`
- `docs/evidence/3132/R4-baseline.txt`
- `docs/evidence/3132/evidence.json`
- `docs/evidence/3132/work-summary.md`
- `docs/evidence/3132/changed-files.txt`
- `docs/evidence/3132/pre-ready-3132.json`

### Workload

- Size: S
- Basis: 4 个产品文件（共 8 行 `message` + 1 行日志）+ 1 份基线（删 3 行、改 1 行）+ 1 个证据执行器 + 4 条证据行；无 migration、无 API 契约变更、无跨仓依赖、无前端改动
- Confidence: high（8 个站点逐行核对、4 键 L1 值逐字读取、基线 `.scoped` 变更面已静态核算、既有断言经全仓逐行归属确认 0 处需翻转）
- 备注：`select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S`（状态与体量标签非任务特征标签，未映射 checks 模块，已按内联最小步骤执行）；`enum-validation` / `db-migration-check` 判定 `N/A`（不改枚举、不改模型、无 migration）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3132.sh r1`、`r2`、`r3`、`r4`（各产出一份 artifact，并由 `verify_lib_finish 3132` 逐行对账）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3132 --summary-file docs/evidence/3132/work-summary.md --changed-files docs/evidence/3132/changed-files.txt --evidence-file docs/evidence/3132/evidence.json --report docs/evidence/3132/pre-ready-3132.json`
- 全量：`go test ./...` 由 Gate-Board #2450 波次承担（本单不改前端、不改 DB/API 契约）
- 部署侧：无（只改后端文案字面量 + 1 行日志、基线与仓库证据；不触碰预生产/生产数据）

*Model: DeepSeek V4.1 Flash 1017*

