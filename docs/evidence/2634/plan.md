## Accepted Plan — #2634 [Gap] PC 库管工作台「扫码验收」弹窗：补入口 + 可录入/可产出结果的控件（零新依赖，复用既有验收动作）｜Rev.3（两条失败文案分支写死 + R3 token 22 项 + 注入负例固化 + #2609「已合入」为机器可判定前置）

> **Rev.3 说明（采纳 Round 2 审计的 root_cause: plan_gap + Investigation Packet 的 plan_delta，并对其第 3 条做 +1 项细化）**：
> ① 前置改为**机器可判定**：`#2609` 必须**已合入** `origin/develop`（`git merge-base --is-ancestor origin/issue-2609 origin/develop` = 0；`status:done` ≠ 已合入）。Rev.3 发布时实测 = **1（未合入）** → `/work` 必须 **HOLD**，不得以本地常量兜底绕过。
> ② 变更点 4 把两条失败分支**逐字写死**：`catch` → `userFacingErrorMessage(error, '查询订单失败')`；响应 `code !== 20000` → **同一解析出口** `resolveErrorMessage({ code, message }, '查询订单失败')`（**不得**直出 `resp.message`）。
> ③ R3 token 集 18 → **22 项**：新增 `ERROR_HELPER_USED=1`、`ERROR_RESOLVER_USED=1`、`ERROR_CONST_FALLBACK=0`、`ERROR_ASCII_LEAK=0`。
> ④ R3 增加**注入负例固化**：把两条分支分别改坏一次，门禁必须判 FAIL（`R3_INJECT_CONST_FALLBACK=FAIL`、`R3_INJECT_ASCII_LEAK=FAIL`），随后还原。
> ⑤ Work Summary 的验证层级陈述改为「独立 Issue（body 无 `Parent: #N` 行）；P5 N/A 因仓根无 `go.mod`/`package.json`，前端构建由 R4 承担」，并附前置核对命令与结果。

> **为什么 R3 是 22 项而不是审计建议的 21 项**（第 ④ 条之外的唯一偏离，显式登记）：审计建议的 `ERROR_HELPER_USED` 定义为「同一 helper 在 catch 与 `code!==20000` 两处调用」，这要求给 `frontend-pc/src/services/apiError.js` 增加「响应对象重载」。本计划**不改 #2609 的 foundation**（其单一 owner + `frontend-pc/tests/userFacingErrorMessage.test.mjs` 已有 14 项运行时语义断言，下游单扩展 foundation 属依赖顺序风险），改用 foundation 已合入的**同一 L1–L5 解析出口** `resolveErrorMessage` 处理结果分支，并把两条分支拆成两个独立 token —— 任何一个分支被改坏都能单独判红，不会被合并的复合 token 掩盖。故 22 项。

Tags: bug, code:frontend

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | PC 库管工作台 `/warehouse` 的「扫码验收」弹窗**没有任何入口**：`handleOpenScanner` 只有定义、**0 处调用**（全仓 grep），工具栏也没有扫码按钮 | `frontend-pc/src/pages/WarehouseManagement.jsx:72`（定义）；`grep -rn 'handleOpenScanner' frontend-pc/src` → 1 命中 |
| 2 | 该页 `QrScanner` 的 import 已被注释，但 `handleOpenScanner` 内仍 `new QrScanner(...)` → 一旦被调用即 `ReferenceError`（基线即坏） | 同文件 `:6`（注释 import）、`:80`（`new QrScanner`）；`frontend-pc/package.json` 无 `qr-scanner` 依赖 |
| 3 | 弹窗体内只有 `<video>` 相机预览 + `{scannedData && …}` 展示块，**没有可录入、可产出结果的控件** | 同文件 `:435-470`（Modal 体）；`scannedData` 仅由已死的 `handleScanResult` 赋值 |
| 4 | 列表关键字搜索框是**列表筛选**（`Input.Search` → `setKeyword`），不是扫描结果录入 | 同文件 `:357`；`fetchOrders` 用 `keyword` 参数 |
| 5 | 列表已有两条**验收动作**且已接后端：`shipped` → `handleConfirmDelivery`（`PUT /api/warehouse/orders/:id/delivery`）；`returning` → `handleInspectReturn`（`PUT /api/warehouse/orders/:id/return-inspect`） | `WarehouseManagement.jsx:150-175`；`backend/main.go:743`、`:818` |
| 6 | 列表 API 支持按 **订单号 / 乐器 SN / 客户姓名 / 电话** 的关键字检索（`ILIKE`），响应含 `order_no`、`instrument_sn`、`status`、`user_name`、`total` | `backend/main.go:741`；`backend/handlers/warehouse.go:74-110`、`:117-160` |
| 7 | 用户可见失败文案的唯一解析出口 = `resolveErrorMessage`（L1 `ERROR_MESSAGE_MAP` → L2 中文透传 → L3 code 家族 → L5 fallback；ASCII 机器串不外溢，`api.md` §1.3）；`userFacingErrorMessage`（#2609）是其在「传输层 ApiError」上的薄封装，**当前 `origin/develop` 尚未包含** | `frontend-pc/src/services/errorMessages.js:111-140`；`git show origin/develop:frontend-pc/src/services/apiError.js \| grep -c userFacingErrorMessage` → **0**；`git show origin/issue-2609:frontend-pc/src/services/apiError.js` → `:66 export function userFacingErrorMessage` |
| 8 | PC 端**无** `@testing-library` / `jsdom` / 组件测试基建 → 组件级点击断言不可做；确定性逻辑必须抽纯函数用 `node --test` 覆盖 | `frontend-pc/package.json` devDependencies；既有 `frontend-pc/tests/*.test.mjs` 模式 |
| 9 | `docs/spec/ui/ui.md` §3.12 只定义**移动端** `/staff/orders` 扫码；PC `/warehouse` 仅有路由表一行，无扫码验收规格 | `docs/spec/ui/ui.md:2709`、`:3806` |
| 10 | **Round 2 交付态仍不合规**：查询失败两处均为本地常量 / 机器码直出；`userFacingErrorMessage` 在页面 **0 引用**；R3 合同 18 项无任何一项覆盖该要求 | `git show origin/issue-2634:frontend-pc/src/pages/WarehouseManagement.jsx` → `:144 message.error(resp.message \|\| '查询订单失败')`、`:158 message.error('查询订单失败')`；`grep -c userFacingErrorMessage` → 0 |
| 11 | **#2609 未合入**（`status:done` 但分支未进 develop）：Round 2 审计的依赖顺序失败项成立 | `git merge-base --is-ancestor origin/issue-2609 origin/develop` → **rc=1**；`gh issue view 2609 --json state,labels` → `CLOSED status:done` |

**结论**：缺陷面（入口缺失 + 控件缺失 + 死调用）已在 Round 2 修好并通过审计；**Res.3 只收敛「失败文案出口」与其验收断言**，其余 R1/R2/R4 与既有 token 一律不得回退。

### 角色 × 状态沙盘（前端流程可达性，强制）

| 步骤 | 内容 |
|---|---|
| 1 谁能进 | 侧边「交易管理 → 库管工作台」（`/warehouse`），权限 `cusPermCodes: ['instrument:read','instrument:update']`（网点员工 / 商户管理员）；无权限由 `ProtectedRoute` 拦截（不变） |
| 2 看到什么 | 工具栏「扫码验收」按钮 → 弹窗：相机预览（可用时）/ 不可用提示 / 固定提示「暂不支持自动识别，请手动输入订单号或乐器序列号」/ 录入框 / 「查询并定位」/ 候选列表（多条时，>5 条附「匹配到 N 条，仅列出前 5 条」）/ 订单摘要（订单号、状态、乐器+SN、客户） |
| 3 能做什么 | ① 手动录入订单号或 SN → 查询定位；② `shipped` 订单 → 「确认收货」；③ `returning` 订单 → 「通过」/「拒绝」；④ 其它状态 → 仅「查看详情」；⑤ 关闭弹窗（停止相机轨道）；⑥ 查询失败时看到**中文可读**文案（不出现 ASCII 机器串） |
| 4 哪个控件完成 | ① `Input`（绑定 `scanCode`）+ `Button`「查询并定位」；② Button → 复用 `handleConfirmDelivery(id, instrument_sn)`；③ Button → 复用 `handleInspectReturn(id, true/false, instrument_sn)`；④ Button → 复用 `handleViewDetails(order)`；⑤ Modal `onCancel` + footer「关闭」→ `handleCloseScan()`；⑥ `message.error` 由 `handleScanQuery` 的两条失败分支产生（Rev.3 变更点 4） |
| 5 目标端可见可点吗 | PC（Web DOM）—— 控件为 antd `Button`/`Input`/`Select`，构建后进 `frontend-pc/dist` 产物；真实点击链路由 `[Ops-Followup of #2634]` 在预生产回评（D7：`evidence_type: static` + Owner 豁免，PC 无组件测试基建） |

### 变更点

1. **新增入口按钮**：工具栏 `Space` 内加 `<Button icon={<QrcodeOutlined />} onClick={handleOpenScanner}>扫码验收</Button>`（已完成，不得回退）。
2. **删除死代码**：移除注释掉的 `QrScanner` import 行、`new QrScanner(...)`、`handleScanResult`、`scannerRef`、`scannedData`；`streamRef` 保存 `MediaStream`，`handleCloseScan` 与卸载时 `getTracks().forEach(t => t.stop())`（已完成，不得回退）。
3. **相机降级**：不支持 `getUserMedia` → `scanCameraError='当前浏览器不支持相机预览，请手动输入'`；reject → `'相机不可用（无权限或被占用），请手动输入'`；**任何相机失败都不得阻断录入/查询**（已完成，不得回退）。
4. **【Rev.3 重写】录入 + 查询定位 + 失败文案两分支（唯一出口）**：`scanCode` state + `Input`（`onPressEnter` 与「查询并定位」按钮同入口 `handleScanQuery`）；查询走既有 `GET /warehouse/orders?keyword=<code>&page=1&pageSize=20`（不新增端点）。失败文案**逐字**落法：
   - **导入**：`import { userFacingErrorMessage } from '../services/apiError'` 与 `import { resolveErrorMessage } from '../services/errorMessages'`（后者 develop 已存在；前者由 #2609 提供，故 #2609 必须先合入）。
   - **分支 A（响应 `code !== 20000`）**：`message.error(resolveErrorMessage({ code: resp.code, message: resp.message }, '查询订单失败'))` —— **禁止** `message.error(resp.message || …)` 直出机器码。
   - **分支 B（`catch (error)`）**：`message.error(userFacingErrorMessage(error, '查询订单失败'))` —— 传输层 `ApiError.message`（已被 `resolveErrorMessage` 中文化）透传，浏览器 `TypeError`（`Failed to fetch` 等 ASCII）回落中文兜底；**禁止**裸常量 `message.error('查询订单失败')`。
   - 两条分支都**先**清空旧候选（`scanKind='none'` / `scanCandidates=[]` / `scanTotal=0` / `scanSelectedId=''`），再出文案。
5. **纯函数匹配（确定性逻辑抽取点，已完成）**：`frontend-pc/src/utils/scanResolve.js` 导出 `resolveScanCandidates(orders, rawCode)` → `{ kind: 'exact'|'fuzzy'|'none', list, total }`：`code = String(rawCode ?? '').trim()`；空串 → `none`；`orders` 非数组 → `[]`；`exact` = `order_no` 或 `instrument_sn` 忽略大小写全等；否则 `fuzzy` = 忽略大小写包含；`list` 取前 5（按 `updated_at` 倒序），`total` = **截断前**命中数。
6. **结果面板与动作复用（已完成）**：多条 → `Select` 候选（`order_no · instrument_sn · 状态中文`）；`fuzzy` → `Alert`「未精确匹配，以下为相近订单，请确认」；`none` → 持久 `Alert`「未找到匹配订单，请确认订单号或乐器序列号」；`total > 5` → `Alert`「匹配到 N 条，仅列出前 5 条」；`shipped` → 「确认收货」；`returning` → 「通过」/「拒绝」；其它状态 → 提示 +「查看详情」；三个动作 **`await` 成功后才** `handleCloseScan()`。
7. **`handleInspectReturn` 兼容扩展（已完成）**：签名 `(orderId, passed, instrumentSn)`，内部 `const sn = (instrumentSn || '').trim() || prompt('请输入乐器序列号:')`；列表行调用点不传第三参（行为不变）；SN 为空时弹窗动作按钮 `disabled` + Tooltip。
8. **证据脚本 `scripts/verify-2634.sh`（`r1`–`r4`）**：沿用双锚点（`PRE_REF` = 最早 `fix(issue-2634)` 的父提交；`FIX_REF` = 最新 `fix(issue-2634)`）+ provenance 首行 + `heavy-run.sh` 取锁。
9. **零新依赖 / 零新 API / 不改后端 / 不改 `frontend-pc/src/services/apiError.js`**（见 D12）。
10. **【Rev.3 新增】R3 失败文案断言 + 注入负例**：`scripts/verify-2634.sh r3` 增加
    - `ERROR_HELPER_USED=1`：页面含 `import { userFacingErrorMessage } from '../services/apiError'` **且** 含 `userFacingErrorMessage(error, '查询订单失败')`；
    - `ERROR_RESOLVER_USED=1`：页面含 `import { resolveErrorMessage } from '../services/errorMessages'` **且** 含 `resolveErrorMessage({ code: resp.code, message: resp.message }, '查询订单失败')`；
    - `ERROR_CONST_FALLBACK`：`grep -cE "message\.error\('查询订单失败'\)"` 的计数，期望 **0**；
    - `ERROR_ASCII_LEAK`：`grep -cE "message\.error\(\s*resp\??\.message"` 的计数，期望 **0**；
    - **注入负例（对 `tmp/` 副本操作，绝不改工作树文件）**：副本 1 把分支 B 改回裸常量 → 重算 `ERROR_CONST_FALLBACK` 必须 ≥1，记 `R3_INJECT_CONST_FALLBACK=FAIL`；副本 2 把分支 A 改回 `message.error(resp.message || '查询订单失败')` → 重算 `ERROR_ASCII_LEAK` 必须 ≥1，记 `R3_INJECT_ASCII_LEAK=FAIL`（`FAIL` 语义 = 门禁在缺陷输入下正确判红）。
11. **【Rev.3 新增】Work Summary 口径（强制）**：`### 验证层级` 必须写「独立 Issue（body 无 `Parent: #N` 行）；P5 N/A 因仓根无 `go.mod`/`package.json`，前端构建由 R4 承担」；`### 依赖前置核对` 必须记录 `git merge-base --is-ancestor origin/issue-2609 origin/develop` 的 rc 与 `git show origin/develop:frontend-pc/src/services/apiError.js | grep -c userFacingErrorMessage` 的计数（合入后应为 1）。

### 既有断言影响（0 翻转）

| 检查 | 结果 | 依据 |
|---|---|---|
| 断言该页扫码弹窗行为的测试 | **0 处**（无组件测试基建） | 事实 8；`grep -rn "扫码验收\|handleOpenScanner" frontend-pc/tests` → 无命中 |
| 列表行「确认收货」（`handleConfirmDelivery`）调用点 | **不变**（签名未变） | 变更点 6/7 |
| 列表行「通过/拒绝」（`handleInspectReturn`）调用点 | **行为不变**（仍走 `prompt`，仅新增可选第三参） | 变更点 7 |
| 关键字筛选 `Input.Search` | **不变**（弹窗录入是独立控件） | 事实 4 |
| `frontend-pc/tests/userFacingErrorMessage.test.mjs`（#2609） | **不改、不翻**（本单不改 helper） | D12 |
| R1（修前快照）6 项 / R2（纯函数）11 项 / R4（构建 6 项） | **token 集与本轮期望值均不变**（防止回退） | Verification Matrix |

### Files（变更文件清单）

- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `frontend-pc/src/utils/scanResolve.js`
- `frontend-pc/tests/scanResolve.test.mjs`
- `scripts/verify-2634.sh`
- `docs/evidence/2634/plan.md`
- `docs/evidence/2634/R1-prefix-defect.txt`
- `docs/evidence/2634/R2-resolve-unit.txt`
- `docs/evidence/2634/R3-wiring.txt`
- `docs/evidence/2634/R4-build-lint.txt`
- `docs/evidence/2634/evidence.json`
- `docs/evidence/2634/pre-ready-2634.json`

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 缺陷实证（修前快照） | `frontend-pc/src/pages/WarehouseManagement.jsx` | `bash scripts/verify-2634.sh r1` | 修前 `PRE_REF` | PC（静态） | `PRE_OPEN_SCANNER_CALLERS=0`、`PRE_SCAN_ENTRY_BUTTON=0`、`PRE_SCAN_INPUT_BOUND=0`、`PRE_QR_IMPORT_COMMENTED=1`、`PRE_QR_NEW_CALLS=1`、`PRE_MANUAL_HINT=0` | R1 |
| R2 纯函数匹配行为 | `frontend-pc/src/utils/scanResolve.js` | `bash scripts/verify-2634.sh r2` | `node --test`（无 DB/DOM） | PC（纯逻辑） | `SCAN_RESOLVE_CASES=10`、`EXACT_ORDER_NO=1`、`EXACT_SN=1`、`CASE_INSENSITIVE=1`、`FUZZY_FALLBACK=1`、`EMPTY_CODE_NONE=1`、`NO_MATCH_NONE=1`、`CANDIDATE_CAP_5=1`、`TOTAL_BEFORE_CAP=1`、`NULL_LIST_GUARD=1`、`EXIT=0` | R2 |
| R3 弹窗接线 + 失败文案出口（22 项） | `frontend-pc/src/pages/WarehouseManagement.jsx` | `bash scripts/verify-2634.sh r3` | 修后工作树 | PC（静态） | `ENTRY_BUTTON=1`、`OPEN_SCANNER_CALLERS=1`、`SCAN_INPUT_BOUND=1`、`SCAN_SUBMIT=1`、`SCAN_API_KEYWORD=1`、`ACTION_REUSE_DELIVERY=1`、`ACTION_REUSE_INSPECT=1`、`CAMERA_GUARD=1`、`STREAM_CLEANUP=1`、`HELPER_USED=1`、`MANUAL_HINT=1`、`QR_DEAD_CALL=0`、`QR_IMPORT_COMMENTED=0`、`LEGACY_SCAN_STATE=0`、`CAP_HINT=1`、`CAP_HINT_DEAD=0`、`ACTION_AWAIT_SUCCESS=1`、`SCAN_STATE_RESET=1`、`ERROR_HELPER_USED=1`、`ERROR_RESOLVER_USED=1`、`ERROR_CONST_FALLBACK=0`、`ERROR_ASCII_LEAK=0` | R3 |
| R3 注入负例固化（门禁必须判红） | `scripts/verify-2634.sh` | `bash scripts/verify-2634.sh r3` | `tmp/` 注入副本 | PC（静态） | `R3_INJECT_CONST_FALLBACK=FAIL`、`R3_INJECT_ASCII_LEAK=FAIL` | R3 |
| R4 构建 + ESLint + 产物入口探针 | `frontend-pc/src/pages/WarehouseManagement.jsx` | `bash scripts/verify-2634.sh r4` | 修后工作树（依赖已装） | PC 构建产物 | `PC_BUILD=0`、`LINT_EXIT=0`、`BUNDLE_ENTRY=1`、`BUNDLE_QUERY=1`、`BUNDLE_HINT=1`、`BUILD_LINT_OK=1` | R4 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 修前 `PRE_REF`（最早 `fix(issue-2634)` 的父提交 = `ad6e1a507`）的 `WarehouseManagement.jsx` | `bash scripts/verify-2634.sh r1` | `docs/evidence/2634/R1-prefix-defect.txt` | `PRE_OPEN_SCANNER_CALLERS=0`、`PRE_SCAN_ENTRY_BUTTON=0`、`PRE_SCAN_INPUT_BOUND=0`、`PRE_QR_IMPORT_COMMENTED=1`、`PRE_QR_NEW_CALLS=1`、`PRE_MANUAL_HINT=0` | 修前快照里已存在入口/录入控件（`PRE_REF` 取错，基线不可信）→ FAIL |
| R2 | 10 个固定 fixture 订单（精确 `order_no` / 精确 `instrument_sn` / 大小写混合 / 模糊兜底 / 空串 / 无匹配 / >5 条候选 / 截断前 `total` / `null` 列表 / 缺字段） | `bash scripts/verify-2634.sh r2` | `docs/evidence/2634/R2-resolve-unit.txt` | `SCAN_RESOLVE_CASES=10`、`EXACT_ORDER_NO=1`、`EXACT_SN=1`、`CASE_INSENSITIVE=1`、`FUZZY_FALLBACK=1`、`EMPTY_CODE_NONE=1`、`NO_MATCH_NONE=1`、`CANDIDATE_CAP_5=1`、`TOTAL_BEFORE_CAP=1`、`NULL_LIST_GUARD=1`、`EXIT=0` | 精确匹配退回模糊、SN 不可匹配、空串变成全量、候选超过 5 条、`total` 不反映截断前条数、`null` 列表抛错 → 任一即 FAIL |
| R3 | 修后工作树（`WarehouseManagement.jsx` + `scanResolve.js`） | `bash scripts/verify-2634.sh r3` | `docs/evidence/2634/R3-wiring.txt` | 22 项 token：`ENTRY_BUTTON=1`、`OPEN_SCANNER_CALLERS=1`、`SCAN_INPUT_BOUND=1`、`SCAN_SUBMIT=1`、`SCAN_API_KEYWORD=1`、`ACTION_REUSE_DELIVERY=1`、`ACTION_REUSE_INSPECT=1`、`CAMERA_GUARD=1`、`STREAM_CLEANUP=1`、`HELPER_USED=1`（语义 = 纯函数匹配器被调用）、`MANUAL_HINT=1`、`QR_DEAD_CALL=0`、`QR_IMPORT_COMMENTED=0`、`LEGACY_SCAN_STATE=0`、`CAP_HINT=1`、`CAP_HINT_DEAD=0`、`ACTION_AWAIT_SUCCESS=1`、`SCAN_STATE_RESET=1`、`ERROR_HELPER_USED=1`、`ERROR_RESOLVER_USED=1`、`ERROR_CONST_FALLBACK=0`、`ERROR_ASCII_LEAK=0` | 无入口/无录入控件/动作另写一套/相机失败阻断/死码残留/超上限提示不可达/动作未 await 即关窗/二次打开残留旧结果/裸常量兜底/`resp.message` 外溢 → 任一即 FAIL |
| R3-INJECT | 由 R3 生成的两份 `tmp/` 注入副本（分支 B 改回裸常量；分支 A 改回 `message.error(resp.message || …)`） | `bash scripts/verify-2634.sh r3` | `docs/evidence/2634/R3-wiring.txt` | `R3_INJECT_CONST_FALLBACK=FAIL`、`R3_INJECT_ASCII_LEAK=FAIL`（`FAIL` = 缺陷输入下门禁判红） | 注入后计数仍为 0（说明断言无效，token 是假绿）→ FAIL |
| R4 | 修后工作树（`frontend-pc` 依赖已装） | `bash scripts/verify-2634.sh r4` | `docs/evidence/2634/R4-build-lint.txt` | `PC_BUILD=0`、`LINT_EXIT=0`、`BUNDLE_ENTRY=1`、`BUNDLE_QUERY=1`、`BUNDLE_HINT=1`、`BUILD_LINT_OK=1` | 构建失败、ESLint 非 0（`no-undef`/`no-unused-vars` 错误）、产物里找不到「扫码验收」/「查询并定位」/「暂不支持自动识别」→ 任一即 FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2634.sh r1 > docs/evidence/2634/R1-prefix-defect.txt` | `docs/evidence/2634/R1-prefix-defect.txt` | exit 0 且含 `PRE_OPEN_SCANNER_CALLERS=0` `PRE_SCAN_ENTRY_BUTTON=0` `PRE_SCAN_INPUT_BOUND=0` `PRE_QR_IMPORT_COMMENTED=1` `PRE_QR_NEW_CALLS=1` `PRE_MANUAL_HINT=0` | PASS（6 项 token 全为期望值） | 修前快照已含入口/录入控件（`PRE_REF` 取错）→ FAIL | dev |
| R2 | `bash scripts/verify-2634.sh r2 > docs/evidence/2634/R2-resolve-unit.txt` | `docs/evidence/2634/R2-resolve-unit.txt` | exit 0 且含 `SCAN_RESOLVE_CASES=10` `EXACT_ORDER_NO=1` `EXACT_SN=1` `CASE_INSENSITIVE=1` `FUZZY_FALLBACK=1` `EMPTY_CODE_NONE=1` `NO_MATCH_NONE=1` `CANDIDATE_CAP_5=1` `TOTAL_BEFORE_CAP=1` `NULL_LIST_GUARD=1` `EXIT=0` | PASS（11 项 token 全为期望值） | 精确退化模糊、SN 不可匹配、空串全量、候选 >5、`total` 不反映截断前条数、`null` 抛错 → FAIL | dev |
| R3 | `bash scripts/verify-2634.sh r3 > docs/evidence/2634/R3-wiring.txt` | `docs/evidence/2634/R3-wiring.txt` | exit 0 且含 `ENTRY_BUTTON=1` `OPEN_SCANNER_CALLERS=1` `SCAN_INPUT_BOUND=1` `SCAN_SUBMIT=1` `SCAN_API_KEYWORD=1` `ACTION_REUSE_DELIVERY=1` `ACTION_REUSE_INSPECT=1` `CAMERA_GUARD=1` `STREAM_CLEANUP=1` `HELPER_USED=1` `MANUAL_HINT=1` `QR_DEAD_CALL=0` `QR_IMPORT_COMMENTED=0` `LEGACY_SCAN_STATE=0` `CAP_HINT=1` `CAP_HINT_DEAD=0` `ACTION_AWAIT_SUCCESS=1` `SCAN_STATE_RESET=1` `ERROR_HELPER_USED=1` `ERROR_RESOLVER_USED=1` `ERROR_CONST_FALLBACK=0` `ERROR_ASCII_LEAK=0` `R3_INJECT_CONST_FALLBACK=FAIL` `R3_INJECT_ASCII_LEAK=FAIL` | PASS（24 项 token 全为期望值） | 无入口、无录入、动作不复用、相机失败阻断、死码残留、`CAP_HINT_DEAD` 残留、未 await、状态未重置、裸常量兜底、`resp.message` 外溢、注入负例未被判红 → FAIL | dev |
| R4 | `bash scripts/verify-2634.sh r4 > docs/evidence/2634/R4-build-lint.txt` | `docs/evidence/2634/R4-build-lint.txt` | exit 0 且含 `PC_BUILD=0` `LINT_EXIT=0` `BUNDLE_ENTRY=1` `BUNDLE_QUERY=1` `BUNDLE_HINT=1` `BUILD_LINT_OK=1` | PASS（6 项 token 全为期望值） | 构建失败 / ESLint 非 0 / 产物缺入口文案 → FAIL | dev |

### Artifact Provenance

- 生成器 `scripts/verify-2634.sh`（`r1`–`r4`）：provenance 首行、`heavy-run.sh` 取锁（`npm run build` 属重命令）。
- **两个锚点分离**（同 #2612 Rev.3 口径）：
  - `PRE_REF` = **最早** `fix(issue-2634)` 提交的父提交（= 本单分支修前基线；脚本口径 `git rev-parse "$(git log --format=%H --grep='^fix(issue-2634)' | tail -1)^"`，可用同名环境变量覆盖）；
  - `FIX_REF` = **最新** `fix(issue-2634)` 提交（provenance 的 `# commit=`）。
  - 每个 artifact 首行：`# build=1.0.<fix短码> # commit=<FIX_REF 40 位> # dirty=false`，次行 `# tree=<HEAD sha>`，第三行 `# pre_ref=<PRE_REF sha>`。
- R1 是**修前**快照，必须在 fix commit **之后**用 `git show <PRE_REF>:<path>` 读取（不得读工作树，也不得读 `FIX_REF^`）。
- 逐条清单（全部位于 `docs/evidence/2634/`）：
  - `docs/evidence/2634/R1-prefix-defect.txt`
  - `docs/evidence/2634/R2-resolve-unit.txt`
  - `docs/evidence/2634/R3-wiring.txt`
  - `docs/evidence/2634/R4-build-lint.txt`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2634 --summary-file tmp/pre-ready-2634-summary.md --changed-files tmp/pre-ready-2634-changed.txt --evidence-file docs/evidence/2634/evidence.json --report docs/evidence/2634/pre-ready-2634.json`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 页面现状 = `frontend-pc/src/pages/WarehouseManagement.jsx`（`PRE_REF` 快照 + 修后工作树）；
  - 列表/动作 API = `backend/main.go:741/743/818` + `backend/handlers/warehouse.go:74-175`（**不新增端点、不改后端**）；
  - 文案出口 = `frontend-pc/src/services/errorMessages.js` 的 `resolveErrorMessage`（已合入）+ `frontend-pc/src/services/apiError.js` 的 `userFacingErrorMessage`（#2609）；契约 = `docs/spec/api/api.md` §1.3；
  - 路由/权限 = `frontend-pc/src/App.jsx:753`（`/warehouse`，`instrument:read` + `instrument:update`）。
- **实施前差异核对（先跑，命令与结果逐条入 Work Summary）**：
  - **D11 硬前置（Rev.3 新增）**：`git fetch origin --prune` → `git merge-base --is-ancestor origin/issue-2609 origin/develop; echo $?` 必须为 **0**；且 `git show origin/develop:frontend-pc/src/services/apiError.js | grep -c 'export function userFacingErrorMessage'` 必须为 **1**。**任一不满足 → `/work` 立即 HOLD（`deps: #2609`，reason 写明「done ≠ 已合入」），禁止本地常量兜底、禁止自行合并他人 Issue 分支。**
  - `grep -rn 'handleOpenScanner\|new QrScanner\|scannedData' frontend-pc/src/pages/WarehouseManagement.jsx` → 修前必须能复现事实 1–3；
  - `grep -n 'qr-scanner' frontend-pc/package.json` → 无命中（零依赖前提）；
  - `git merge-base --is-ancestor origin/develop HEAD` 为 0（基座含 #2612 同文件改动，D1）。
- **损坏输入拒绝规则**：
  - 空串 / 纯空白录入 → 不查询、不弹「未找到」，直接提示「请输入订单号或乐器序列号」；
  - `orders` 为 `null`/非数组 → 视为空列表，不得抛 `TypeError`；
  - 候选 > 5 → 只展示前 5 条并提示「匹配到 N 条，仅列出前 5 条」；
  - 动作按钮在 `instrument_sn` 缺失时**必须 disabled**（禁止用空 SN 调后端）；
  - 失败文案：ASCII 机器串 / 异常对象（`Failed to fetch`、`resp.message` 英文码）**一律不得外溢**，只出中文（D12）。
- **工具盲区（Work Summary 必须记录）**：
  - PC 无组件测试基建（事实 8）→ 点击链路只由静态接线断言 + 构建产物探针覆盖；真实浏览器点击/相机权限由 `[Ops-Followup of #2634]` 在预生产回评；
  - 静态断言只能证明「代码存在且形态符合」，不能证明视觉排版；
  - `resolveErrorMessage` 的层序（L1/L2/L3/L5）由 `frontend-pc/tests/errorMessages.test.mjs` 与 `errorMessages-5xx-2497.test.mjs` 覆盖（既有，不重复造）；
  - 逐行中文措辞由评审 rubric 判定（动词 + 宾语，与所在操作一致）。
- **契约影响**：零契约变更（复用既有 `GET /warehouse/orders`、`PUT /warehouse/orders/:id/delivery`、`PUT /warehouse/orders/:id/return-inspect`）→ Work Summary 需 `### 契约三向核对`（pre-ready P7）。
- **依赖顺序核对（Rev.3 新增，禁止静默降级）**：`#2609` 是 `userFacingErrorMessage` 的 foundation；未合入前**不得**在页面内复制其语义（const 兜底 / 内联 `Error` 包装都被禁止）。`resolveErrorMessage` 属已合入 foundation，可直接消费。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | **依赖 #2612**：同文件改动已在基座 | 已满足（`status:done` 且已合入 develop） |
| D2 | **零新依赖**：不引入 `qr-scanner`；自动识别另立评估 Issue | 本计划锁定 |
| D3 | **提交语义 = 定位 + 复用列表动作**（不自动验收） | 本计划锁定 |
| D4 | 匹配口径 = 精确（`order_no`/`instrument_sn`，忽略大小写）→ 模糊包含兜底 → 无匹配；候选上限 5；`total` = 截断前条数 | 本计划锁定 |
| D5 | 不改后端、不新增 API 端点、不改 `docs/spec/api/api.md` | 本计划锁定 |
| D6 | 相机不可用 → 不得阻断录入与验收动作 | 本计划锁定 |
| D7 | UI 证据 = 源码结构断言 + 构建产物探针；真实浏览器点击/相机权限由 Ops 在预生产回评（**Owner 豁免**，`evidence_type: static`） | Architect |
| D8 | `PRE_REF` / `FIX_REF` 分离 | 本计划锁定 |
| D9 | 重命令经 `heavy-run.sh`；`npx eslint` 只覆盖本单改动文件 | 本计划锁定 |
| D10 | `docs/spec/ui/ui.md` 未定义 PC 库管工作台扫码验收 → 本单不改核心文档（Case C），规格补齐另议 | Architect |
| D11 | **#2609 必须已合入 `origin/develop`**（机器判定：`git merge-base --is-ancestor origin/issue-2609 origin/develop` = 0）。未合入 → `/work` HOLD；合入动作归 Owner/ops（`scripts/merge-issue.sh 2609 --base develop`），**不属于 Developer 权限**；`status:done` 不等于已合入 | Architect（Rev.3 新增；Round 2 审计 Bug 1 根因封锁） |
| D12 | **失败文案两分支分流**：`catch` → `userFacingErrorMessage`（ApiError 透传 / ASCII 回落兜底）；响应 `code!==20000` → `resolveErrorMessage({code,message}, fallback)`（同一 L1–L5 出口）。**不修改 `frontend-pc/src/services/apiError.js`**（不新增响应对象重载）：理由 = 该文件是 #2609 单一 owner 且有 14 项运行时语义断言，下游扩 foundation 属依赖顺序风险；两分支各自独立 token（22 项）保证不可互相掩盖 | Architect（Rev.3 新增；审计二选一的第三解，显式说明偏离） |
| D13 | **注入负例固化**：R3 必须在两份 `tmp/` 副本上分别注入「裸常量兜底」与「`resp.message` 外溢」，各判红一次（`R3_INJECT_*=FAIL`），随后不触碰工作树 | Architect（Rev.3 新增；Round 2 审计 Bug 2 要求） |
| D14 | Work Summary 验证层级口径见变更点 11；不得再出现「待 #2609 合入后替换」这类未完成表述 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 修前缺陷实证（无入口 / 无录入 / 死调用）；Owner 豁免见 D7 |
| R2 | unit | 纯函数 `resolveScanCandidates`（`node --test`，10 fixture） |
| R3 | static | 修后接线结构断言（入口/录入/动作复用/相机降级/死码清零/失败文案两分支 + 注入负例）；Owner 豁免见 D7 |
| R4 | build | `npm run build` + `npx eslint` + 产物文案探针 |

### Out of Scope

- **引入 `qr-scanner`（方案 A，自动识别二维码）**：需先评估打包体积/许可证/CSP/离线可用性 → 另立评估 Issue（本单不引入依赖）。
- 后端任何改动（含给扫码新增端点/字段）。
- `frontend-mobile`（H5 / weapp）的扫码流程（已由 `platform.scanQRCode()` 覆盖，见 `docs/spec/ui/ui.md` §3.12）。
- 把列表关键字筛选框改成扫码录入（保持现有筛选语义不变）。
- `docs/spec/ui/ui.md` 补 PC 库管工作台扫码验收规格（D10；本单不改核心文档）。
- 为 PC 引入 `@testing-library` / jsdom 组件测试基建（另立 Issue，本单用纯函数 + 静态断言）。
- **修改 `frontend-pc/src/services/apiError.js`（给 `userFacingErrorMessage` 加响应对象重载）**：D12 明确不做。
- 本页其它既有失败文案分支的收口（`handleTakePhoto` / `handleDamageAssessment` / `handleUpdateShipping` / `handleViewDetails`）：Round 2 审计 O1/O2 已登记为观察项，另立单承接，不在本单扩张。
- 真实浏览器点击/相机权限/离线表现复验 → `[Ops-Followup of #2634]`（closing 时建，`waitForConfirm`，无 `status:*`）。

### Dependencies

- #2609
- #2612

### Workload

- Size: M
- Basis: 1 个页面文件的失败文案两分支改造 + 1 个证据脚本的 4 项新 token 与 2 项注入负例 + R3/R4 重生成 + 1 条 gate；零后端、零新依赖、零新 API、零契约变更、零 foundation 改动
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 库管工作台「扫码验收」弹窗曾既无入口也无录入控件；Round 2 之后残留症状是「查询失败只给通用中文兜底 / 非 20000 分支把英文机器码弹给用户」 | 事实 1/3/10 |
| 2 | 触发条件（trigger） | 员工按订单号/SN 验收（`shipped` 确认收货、`returning` 通过/拒绝）；查询遇到 4xx/5xx 或业务非 20000（如 40002 核身拒绝）时 | 事实 5/10 |
| 3 | 根因（root cause） | ① 功能只做了一半（入口/控件/死调用）；② Round 2 进一步暴露「计划引用了未合入的 foundation（#2609）→ developer 以本地常量替代」，且合同 token 未覆盖文案出口 | 事实 10/11 |
| 4 | 测试盲点（test blind spot） | PC 无组件测试基建；合同 token 名（`HELPER_USED`）与实际判定能力（纯函数匹配器）不一致，制造假绿 | 事实 8/10；R3 合同 18 项 |
| 5 | 同类扫描（same-class paths） | 全仓 `handleOpenScanner` 仅本页 1 处；本页其它 catch 分支（拍照/定损/发货/详情）同类问题已登记 O1/O2 → 另立单 | Out of Scope |
| 6 | 修复层（fix layer） | 入口层 + 弹窗控件层 + 失败文案出口层；匹配逻辑抽纯函数；动作复用既有 handler/API；文案复用 foundation 解析器 | 变更点 1–11 |
| 7 | 红绿实证（red-green） | 修前：`PRE_OPEN_SCANNER_CALLERS=0` / `PRE_SCAN_INPUT_BOUND=0` / `PRE_QR_NEW_CALLS=1`；Round 2 红：`ERROR_CONST_FALLBACK=1`（裸常量）、`ERROR_ASCII_LEAK=1`（`resp.message` 外溢）、`ERROR_HELPER_USED=0`；修后：0/0/1 + 22 项全绿 + 注入负例均判红 | R1/R3（含 R3_INJECT） |
| 8 | 防复发（prevention） | ① 入口/控件由静态接线断言 + 产物探针双钉；② 死码断言为 0；③ 匹配逻辑纯函数化；④ **文案出口由 3 个独立 token（helper 使用 / 常量兜底 / ASCII 外溢）钉住 + 注入负例证明断言有效**；⑤ foundation 前置机器可判定（D11） | R2–R4、D11–D13 |
| 9 | 影响面（blast radius） | 仅该页扫码弹窗 + `handleInspectReturn` 新增可选第三参（列表行行为不变）+ 页面新增两条 import；不改 `apiError.js`、不动列表筛选/发货/定损/导出 | 既有断言影响表、D12 |
| 10 | 未修边界（deferred） | 自动二维码识别（`qr-scanner`）、组件测试基建、ui.md 规格、本页其它失败文案分支 → 另立；真实点击/相机 → `[Ops-Followup of #2634]` | Out of Scope |

*Model: DeepSeek V4.1 Flash 1017*

