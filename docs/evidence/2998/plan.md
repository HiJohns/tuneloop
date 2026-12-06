## Accepted Plan — #2998 PC 顾客域下单身份门控可达性：员工在 PC 乐器详情拿不到 40312 可行动文案（Rev 1）

Tags: bug, code:frontend, code:test, doc

> **Architect 裁定摘要（develop @ `558f6d718`）**
>
> 1. **缺陷确认（静态可证）**：`frontend-pc/src/pages/InstrumentDetailUser.jsx:53` 是 PC 端**唯一**的
>    `POST /api/user/orders` 调用点（`frontend-pc/src/services/api.js:454` 的 `ordersApi.create` 无调用方；
>    `frontend-pc/src/pages/InstrumentListUser.jsx:196` 的「立即租赁」只 `navigate` 到本页，不下单）。
>    #2964 的门控（`backend/handlers/user_rental.go:397`、`:1012`）对员工身份返回 `403 + 40312`，而本页
>    `catch`（`:58-61`）只弹固定串「创建订单失败」，丢弃 `ApiError.message`——`frontend-pc/src/services/errorMessages.js:31`
>    已登记的 `40312: 员工账户不支持下单，请切换到顾客身份后使用` 在 PC 侧**没有任何可达出口**。
> 2. **两端不一致**：移动端已按同一判据在顾客域页面阻断（`Cart.jsx:352-378`、`Checkout.jsx:1318-1321`、
>    `Payment.jsx:42-44`，判据 `frontend-mobile/src/utils/role.js:10-17`）；PC 侧既无身份前置（能把员工挡在
>    下单动作之前），也无错误透传（连事后解释都没有）。本单补齐这两处，使「PC 与移动端对同一拒绝形态同口径」。
> 3. **判据唯一权威**：前端身份判据 = 后端 `middleware.IsStaffContext`（`backend/middleware/iam.go:682-688`：
>    `role` 非空且非 `USER`/`GUEST`，或 `oid`/`tid` 非空）。**不得**用 `user_business_role`（#2686 的
>    业务角色是另一条口径，且缓存缺失时回落 `site_member`，会把顾客误判为员工）。
> 4. **修复分层**：① 新增 PC 侧 `isStaffRole` 纯函数（与 mobile/后端同口径）；② 详情页员工身份 → 禁用
>    「立即租赁」+ 展示 `ERROR_CODE_MAP[40312]` 文案 + `handleRent` 前置守卫（不发 `POST`）；③ `catch` 改用
>    `userFacingErrorMessage(error, '创建订单失败')` 透传后端文案（兜底串保留给断网等非 `ApiError`）；
>    ④ `docs/spec/ui/ui.md` 补该页门控口径（[Core Update Required]）。
> 5. **`frontend-pc` 无渲染测试运行器**（`package.json` 只有 `dev`/`build`/`lint`；`ImportResultModal.test.jsx`
>    是无 runner 的历史孤儿）→ UI 行采用 `evidence_type: static` + **UI static exemption（Owner 豁免）**，
>    沿用 #2674 D9 / #2703 D6 / #2733 D6 先例；真实浏览器复验归部署侧。

### 0. 现状判定（逐条，代码为据）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-pc/src/pages/InstrumentDetailUser.jsx:53` | `api.post('/user/orders', orderData)` —— PC 唯一单件下单调用点 | 需加身份前置 + 透传 |
| 2 | 同文件 `:58-61` | `catch` 内 `console.error` + `message.error('创建订单失败')`（固定串） | **缺陷本体**：丢弃 `ApiError.message` |
| 3 | 同文件 `:195-205` | 「立即租赁」按钮 `disabled={instrument.stock_status !== 'available'}`（无身份条件） | 员工可点开确认弹窗并触发 403 |
| 4 | 同文件 `:212-218` | 「确认租赁」Modal `onOk={handleRent}` | 需 `handleRent` 前置守卫兜住任何入口 |
| 5 | `frontend-pc/src/services/apiError.js:60-72` | `resolveHttpFailure` 对 403 抛 `name='ApiError'`、带 `code`；`userFacingErrorMessage` 只透传 `ApiError.message` | 透传能力已具备（#2609），本页未使用 |
| 6 | `frontend-pc/src/services/errorMessages.js:31` | `40312: '员工账户不支持下单，请切换到顾客身份后使用'` | 文案唯一 owner（PC） |
| 7 | `frontend-mobile/src/services/errorMessages.js:30` | 同一 `40312` 文案逐字一致 | 跨端防漂移（#2597 口径） |
| 8 | `frontend-pc/src/services/api.js:7` | `function getToken()`（含过期清理 + sessionStorage + cookie 兜底），**未导出** | 需 `export`（1 词改动），避免在页面重复实现取 token |
| 9 | `frontend-pc/src/utils/` | 无 `role.js`；`utils/businessRole.js` 是**业务角色**口径（#2686），不是身份门控口径 | 新增 `utils/role.js`（不修改 businessRole） |
| 10 | `backend/middleware/iam.go:682-688` | `IsStaffContext` = 非空 role 且非 `USER`/`GUEST`，或 `oid`/`tid` 非空 | 后端权威判据（前端必须镜像） |
| 11 | `frontend-mobile/src/utils/role.js:10-17` | `isStaffRole(token)` 按同一三条件 | 前端既有镜像（PC 参照） |
| 12 | `frontend-pc/src/pages/InstrumentListUser.jsx:77-84` | 「立即租赁」= `navigate('/instruments/:id')`，不下单 | 列表页非下单动作，不在本单改（见 Out of Scope） |
| 13 | `frontend-pc/src/services/api.js:449-454` | `ordersApi.create = (data) => api.post('/user/orders', data)`，全仓无调用方 | 保留不动（见 Out of Scope） |
| 14 | `frontend-pc/package.json` | 仅 `dev`/`build`/`lint`；PC 测试以 `node --test frontend-pc/tests/*.test.mjs` 运行（纯函数/源码接线） | 本单证据形态据此确定（D6） |
| 15 | `docs/evidence/2964/R5-server-gate.txt`（已合入 develop） | `STAFF_SINGLE_HTTP=403`、`STAFF_SINGLE_CODE=40312` | 后端门控已生效（本单不重复验证后端） |

**结论**：本单不是「重做门控」，而是 **PC 侧把既有门控接上用户**：身份前置（禁用 + 提示）+ 错误透传（`40312` 文案可达），并补一条 UI 规格口径。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. 身份判据 = `backend/middleware/iam.go::IsStaffContext`（`:682-688`）+ `frontend-mobile/src/utils/role.js::isStaffRole`（`:10-17`）；
  2. 文案 = `frontend-pc/src/services/errorMessages.js::ERROR_CODE_MAP[40312]`（唯一 owner，禁止页面另写字符串）；
  3. 透传出口 = `frontend-pc/src/services/apiError.js::userFacingErrorMessage`（#2609）；
  4. 传输层契约 = `frontend-pc/src/services/apiError.js::resolveHttpFailure`（403 → `kind:'throw'` + `ApiError`，#2563）；
  5. 后端门控与错误码 = `backend/handlers/user_rental.go:397`、`:1012`（`40312`）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**：
  1. `grep -c "userFacingErrorMessage" frontend-pc/src/pages/InstrumentDetailUser.jsx` = **0**；
  2. `grep -c "isStaffRole\|staffBlocked" frontend-pc/src/pages/InstrumentDetailUser.jsx` = **0**；
  3. `ls frontend-pc/src/utils/role.js` **不存在**；
  4. `grep -n "export function getToken" frontend-pc/src/services/api.js` **无命中**（仍是 `function getToken`）；
  5. `grep -rn "user/orders" frontend-pc/src` 仅 2 处（`InstrumentDetailUser.jsx:53`、`services/api.js:454`）。
- **损坏输入拒绝规则**：
  1. 若实现「禁用按钮」时把顾客也一起挡住（例如误用 `user_business_role` 或把 `GUEST` 当员工）→ 不得以改断言收场，按 `root_cause: plan_gap` 回 Architect；
  2. 若 `40312` 在传输层不再抛 `ApiError`（`resolveHttpFailure` 契约变化）→ 停手回 Architect（属另一处契约变更）；
  3. 若 PC 出现第二个 `POST /api/user/orders` 调用点（基线复核第 5 条不成立）→ 回 Architect 扩面，不得只改一处。
- **工具盲区（显式登记）**：
  1. `frontend-pc` 无 jsdom / `@testing-library` / vitest → 本单 UI 行只能给**源码接线断言 + 纯函数单测 + 生产构建**（`evidence_type: static` + D6 Owner 豁免）；
  2. `node --test` 为轻命令；`npm run build`（vite）为重命令，必须经 `~/.config/opencode/scripts/heavy-run.sh`；
  3. 真实浏览器点击（员工/顾客两种身份）归部署侧复验（D9），不写成合同行；
  4. `atob` 由 Node 22 内置（`utils/role.js` 的 JWT 解析可在 `node --test` 直接覆盖），不需要 jsdom。

### 2. 变更点（逐文件）

**B1. 新增 `frontend-pc/src/utils/role.js`（PC 侧身份判据唯一 owner）**

```js
// #2998：PC 端「员工身份」唯一判据。镜像后端 middleware.IsStaffContext
// （backend/middleware/iam.go:682-688）与 mobile src/utils/role.js::isStaffRole：
// staff = oid/tid 非空 OR role 非空且非 USER/GUEST。
// 不读 user_business_role（#2686 的业务角色是另一条口径）。
export function parseJwtPayload(token) {
  if (typeof token !== 'string' || token.split('.').length < 2) return null
  try { return JSON.parse(atob(token.split('.')[1])) } catch { return null }
}

export function isStaffRole(token) {
  const claims = parseJwtPayload(token)
  if (!claims) return false
  const hasOrg = !!(claims.oid && claims.oid !== '')
  const hasTenant = !!(claims.tid && claims.tid !== '')
  const hasStaffRole = !!claims.role && claims.role !== 'USER' && claims.role !== 'GUEST'
  return hasOrg || hasTenant || hasStaffRole
}
```

- 纯函数、无 `localStorage` 依赖（便于 `node --test`）；token 由调用方注入（getToken 失效/过期语义不进本模块）。

**B2. `frontend-pc/src/services/api.js:7`**：`function getToken()` → `export function getToken()`。其余零改动。

**B3. `frontend-pc/src/pages/InstrumentDetailUser.jsx`**

- import 追加：`Alert`（antd 同一行）、`getToken`（`../services/api`）、`ERROR_CODE_MAP`（`../services/errorMessages`）、`userFacingErrorMessage`（`../services/apiError`）、`isStaffRole`（`../utils/role`）；
- 组件内：`const staffBlocked = isStaffRole(getToken())`、`const staffBlockedHint = ERROR_CODE_MAP[40312]`；
- `handleRent` 首行守卫（在构造 `orderData` 与 `api.post` 之前）：

```js
if (staffBlocked) { message.warning(staffBlockedHint); return }
```

- `catch` 改为透传：`message.error(userFacingErrorMessage(error, '创建订单失败'))`（兜底串仅用于非 `ApiError`，如 `Failed to fetch`）；
- 按钮：`disabled={instrument.stock_status !== 'available' || staffBlocked}`；
- 按钮下方新增提示（员工可见，顾客不渲染）：

```jsx
{staffBlocked && (
  <Alert data-testid="staff-order-blocked-hint" type="warning" showIcon message={staffBlockedHint} />
)}
```

- **不改**按钮文案「立即租赁 / 暂不可租」三种既有形态以外的语义、不改 Modal 结构、不改 `fetchInstrumentDetail`。

**B4. 新增 PC 测试（3 个文件，`node --test`）**

1. `frontend-pc/tests/staffRole-2998.test.mjs` —— `isStaffRole` 真值表（打印 `R1_*` token）：
   - `R1_STAFF_OID`：`{role:'USER', oid:'org-1'}` → true（遗留「USER + oid」仍算员工，与后端一致）；
   - `R1_STAFF_TID`：`{role:'USER', tid:'t-1'}` → true；
   - `R1_STAFF_ROLE`：`{role:'STAFF'}` → true；`R1_STAFF_OWNER`：`{role:'OWNER'}` → true；
   - `R1_CUSTOMER_USER`：`{role:'USER'}` → false；`R1_NO_ROLE_NO_ORG`：`{sub:'u1'}` → false；`R1_GUEST`：`{role:'GUEST'}` → false；
   - `R1_MALFORMED`：`'not-a-jwt'`、`'a.b.c'`（非 JSON base64）→ false；`R1_NULL_TOKEN`：`null`/`undefined`/`''` → false。
2. `frontend-pc/tests/staffOrderGateWiring-2998.test.mjs` —— 页面源码接线守卫 + 两条注入负例（打印 `R2_*` token）：
   - 正例（真实文件）：含 `isStaffRole(getToken())`、`ERROR_CODE_MAP[40312]`、`disabled={instrument.stock_status !== 'available' || staffBlocked}`、`data-testid="staff-order-blocked-hint"`、`if (staffBlocked)` 出现在 `api.post('/user/orders'` **之前**、`userFacingErrorMessage(error, '创建订单失败')`、且**不含** `message.error('创建订单失败')`；
   - 负例 1（`R2_NAIVE_PREFIX_RED`）：注入「只有 `message.error('创建订单失败')`、无 `staffBlocked`」的修前片段 → 同一断言函数必须判红；
   - 负例 2（`R2_HINT_REMOVED_RED`）：注入「有守卫但删掉提示元素」的片段 → 必须判红（防止只挡住不解释）；
   - 基线锚点：`git show <BASE_REF>:frontend-pc/src/pages/InstrumentDetailUser.jsx` 中 `staffBlocked` 与 `userFacingErrorMessage` 命中数均为 0。
3. `frontend-pc/tests/staffOrderMessage-2998.test.mjs` —— `40312` 文案可达性 + 跨端一致性（打印 `R3_*` token）：
   - `resolveHttpFailure(403, {code: 40312, message: ''})` → `kind:'throw'`、`error.name==='ApiError'`、`error.code===40312`；
   - `userFacingErrorMessage(error, '创建订单失败')` === `ERROR_CODE_MAP[40312]`（≠ 兜底串）；
   - 中文 message 形态 `{code:40312, message:'员工账户不支持下单，请切换到顾客身份后使用'}` 经 L2 透传后同一结果（ASCII 不外溢：`R3_ASCII_NOT_LEAKED`）；
   - 跨端：从 `frontend-mobile/src/services/errorMessages.js` 源文件静态抽取 `40312:` 字面量，与 PC `ERROR_CODE_MAP[40312]` 逐字相等（复用 #2597 的抽取口径，mobile 模块因 `../i18n` 依赖不直接 import）。

**B5. 新增 `scripts/verify-2998.sh`（`r1`–`r5`）**

- 结构沿用 `scripts/verify-2980.sh`：首行 provenance `# build=1.0.<fix 短码> # commit=<40 sha> # dirty=false`、`FIX_REF` 锚定（默认 `git log --grep="^fix(issue-2998)"`）、Node 22 探测（`nvm use 22`，缺失记 `RISK:no-node-v22` 并 exit 2）、重命令（`npm run build`）经 `heavy-run.sh`、`tmp/` 不作证据；
- `r1` → `docs/evidence/2998/R1-staff-role.txt`（`node --test frontend-pc/tests/staffRole-2998.test.mjs` + token 断言）；
- `r2` → `docs/evidence/2998/R2-wiring.txt`（`node --test frontend-pc/tests/staffOrderGateWiring-2998.test.mjs` + `BASE_REF` 修前锚点）；
- `r3` → `docs/evidence/2998/R3-message.txt`（`node --test frontend-pc/tests/staffOrderMessage-2998.test.mjs`）；
- `r4` → `docs/evidence/2998/R4-docs.txt`（`docs/spec/ui/ui.md` 三段口径断言）；
- `r5` → `docs/evidence/2998/R5-lint-build.txt`（`npx eslint` 三个改动文件 + `npm run build`（`frontend-pc`），两段断言同产物）；
- 每个子命令末行 `# RESULT=PASS` 并含 `<RN>_OK=1`；任一断言失败 → `# RESULT=FAIL` 且 exit 1。

**B6. `docs/spec/ui/ui.md`（[Core Update Required]）**

- 在「附录 A: 页面路由清单」之后的 PC 章节区（`### 3.29` 与 `## 八、` 之间）新增 `### 3.30 PC 顾客域下单身份门控（#2964 / #2998）`：写明 `/instruments/:id`（`InstrumentDetailUser.jsx`）的「立即租赁」属顾客域，员工身份（JWT `oid`/`tid` 非空或 `role` 非 `USER`/`GUEST`，口径同后端 `middleware.IsStaffContext`）→ 按钮禁用 + 展示 `ERROR_CODE_MAP[40312]` 文案 + 不发起 `POST /api/user/orders`；`POST` 的 `403/40312` 文案必须经 `userFacingErrorMessage` 透传，禁止回落固定串「创建订单失败」。

### 3. 语义变更：保持 / 翻转

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 员工点击「立即租赁」→ 打开确认弹窗 → 提交 → 403 + 固定串「创建订单失败」 | 现状（缺陷） | **翻转**为：员工按钮禁用 + 直接可见 `40312` 文案 + `handleRent` 守卫不发 `POST` | 本单目标；`user_rental.go:397` |
| F2 | 顾客（`role=USER`、无 `oid`/`tid`）正常下单 | 现状正常 | **保持**（真值表 `R1_CUSTOMER_USER=0` 保证不误伤） | #2964 门控语义 |
| F3 | 传输层 403 → `ApiError`（`code/status/data`） | #2563 契约 | **保持**（本单只消费，不修改 `apiError.js`） | #2563 冻结契约 |
| F4 | 断网等非 `ApiError` → 中文兜底 | #2609 契约 | **保持**（兜底串仍为「创建订单失败」） | #2609 |
| F5 | `ERROR_CODE_MAP[40312]` 文案（PC/mobile 各一处） | 两端逐字一致 | **保持**并新增跨端相等断言（防漂移） | #2597 |
| F6 | `ordersApi.create`（无调用方）与列表页「立即租赁」（仅导航） | 现状 | **保持不动**（见 Out of Scope） | 入口可达性已由详情页承担 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 身份判据真值表：员工（oid/tid/非 USER 角色，含遗留 USER+oid）为真，顾客/访客/损坏 token 为假 | `frontend-pc/src/utils/role.js`、`frontend-pc/tests/staffRole-2998.test.mjs` | `bash scripts/verify-2998.sh r1` | 修后工作树（Node 22，纯函数，注入 JWT） | PC（Node 纯函数） | `R1_TEST_EXIT=0`、`R1_STAFF_OID=1`、`R1_STAFF_TID=1`、`R1_STAFF_ROLE=1`、`R1_STAFF_OWNER=1`、`R1_CUSTOMER_USER=0`、`R1_NO_ROLE_NO_ORG=0`、`R1_GUEST=0`、`R1_MALFORMED=0`、`R1_NULL_TOKEN=0`、`R1_OK=1` | R1 |
| R2 页面接线：员工身份禁用「立即租赁」并显示 40312 文案，`handleRent` 守卫先于 `POST`；`catch` 改用透传；修前片段与「删提示」片段均判红 | `frontend-pc/src/pages/InstrumentDetailUser.jsx`、`frontend-pc/src/services/api.js`、`frontend-pc/tests/staffOrderGateWiring-2998.test.mjs` | `bash scripts/verify-2998.sh r2` | 修后 HEAD 对比 `BASE_REF`（修前无 `staffBlocked`/`userFacingErrorMessage`）；注入两条朴素片段 | PC（源码接线断言） | `R2_TEST_EXIT=0`、`R2_BASE_LACKS_STAFF_GATE=1`、`R2_BASE_LACKS_RESOLVER=1`、`R2_IMPORT_ROLE_UTIL=1`、`R2_TOKEN_SOURCE=1`、`R2_HINT_SOURCE_CODE_MAP=1`、`R2_BUTTON_DISABLED_BY_STAFF=1`、`R2_HINT_ELEMENT=1`、`R2_HANDLER_GUARD_BEFORE_POST=1`、`R2_CATCH_USES_RESOLVER=1`、`R2_BARE_GENERIC_GONE=1`、`R2_NAIVE_PREFIX_RED=1`、`R2_HINT_REMOVED_RED=1`、`R2_OK=1` | R2 |
| R3 40312 文案可达：403 → `ApiError(code=40312)` → `userFacingErrorMessage` 返回员工可行动文案；PC/mobile 字面量逐字一致 | `frontend-pc/tests/staffOrderMessage-2998.test.mjs`（消费既有 `ERROR_CODE_MAP` 与 `userFacingErrorMessage`，二者本单不改） | `bash scripts/verify-2998.sh r3` | `resolveHttpFailure(403, {code:40312})`；中文 message 形态；mobile 源文件静态抽取 | PC + mobile（Node 纯函数） | `R3_TEST_EXIT=0`、`R3_403_IS_APIERROR=1`、`R3_MESSAGE_EQUALS_CODE_MAP=1`、`R3_MESSAGE_NOT_GENERIC=1`、`R3_PC_MOBILE_PARITY=1`、`R3_ASCII_NOT_LEAKED=1`、`R3_OK=1` | R3 |
| R4 UI 规格口径：PC `/instruments/:id` 的门控与文案出口写入规格，且不再允许固定串兜底 | `docs/spec/ui/ui.md` | `bash scripts/verify-2998.sh r4` | 修后文档 | 文档 | `R4_DOC_EXIT=0`、`R4_UI_SPEC_STAFF_GATE=1`、`R4_UI_SPEC_HINT_CODE=1`、`R4_UI_SPEC_NO_BARE_GENERIC=1`、`R4_OK=1` | R4 |
| R5 改动文件 lint 零 error + PC 生产构建通过 | `frontend-pc/src/utils/role.js`、`frontend-pc/src/services/api.js`、`frontend-pc/src/pages/InstrumentDetailUser.jsx` | `bash scripts/verify-2998.sh r5` | 修后工作树（Node 22，`frontend-pc` 依赖已安装） | PC（构建） | `R5_ESLINT_ERRORS=0`、`R5_BUILD_EXIT=0`、`R5_BUILD_INDEX=1`、`R5_OK=1` | R5 |
| R6 pre-ready 门禁（静态 + 证据 + P5 批次绑定） | `docs/evidence/2998/pre-ready-2998.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2998 --summary-file docs/evidence/2998/work-summary.md --changed-files docs/evidence/2998/changed-files.txt --evidence-file docs/evidence/2998/evidence.json --report docs/evidence/2998/pre-ready-2998.json` | 修后 HEAD 干净树 + 已 push `origin/issue-2998` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R6 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2998.sh r1` | `docs/evidence/2998/R1-staff-role.txt` | exit 0；首行 provenance；含 `R1_TEST_EXIT=0`、`R1_STAFF_OID=1`、`R1_STAFF_TID=1`、`R1_STAFF_ROLE=1`、`R1_STAFF_OWNER=1`、`R1_CUSTOMER_USER=0`、`R1_NO_ROLE_NO_ORG=0`、`R1_GUEST=0`、`R1_MALFORMED=0`、`R1_NULL_TOKEN=0`、`R1_OK=1`；末行 `# RESULT=PASS` | 11 个 token 全为期望值 | 顾客 token 判成员工（`R1_CUSTOMER_USER` 非 0）或损坏 token 抛异常/判真（`R1_MALFORMED` 非 0、`R1_NULL_TOKEN` 非 0）→ 失败 | dev |
| R2 | `bash scripts/verify-2998.sh r2` | `docs/evidence/2998/R2-wiring.txt` | exit 0；含 `R2_TEST_EXIT=0`、`R2_BASE_LACKS_STAFF_GATE=1`、`R2_BASE_LACKS_RESOLVER=1`、`R2_IMPORT_ROLE_UTIL=1`、`R2_TOKEN_SOURCE=1`、`R2_HINT_SOURCE_CODE_MAP=1`、`R2_BUTTON_DISABLED_BY_STAFF=1`、`R2_HINT_ELEMENT=1`、`R2_HANDLER_GUARD_BEFORE_POST=1`、`R2_CATCH_USES_RESOLVER=1`、`R2_BARE_GENERIC_GONE=1`、`R2_NAIVE_PREFIX_RED=1`、`R2_HINT_REMOVED_RED=1`、`R2_OK=1`；末行 `# RESULT=PASS` | 14 个 token 全为期望值 | 任一接线缺失（守卫在 `POST` 之后、提示未渲染、`catch` 仍固定串）或两条注入片段未判红 → 失败 | dev |
| R3 | `bash scripts/verify-2998.sh r3` | `docs/evidence/2998/R3-message.txt` | exit 0；含 `R3_TEST_EXIT=0`、`R3_403_IS_APIERROR=1`、`R3_MESSAGE_EQUALS_CODE_MAP=1`、`R3_MESSAGE_NOT_GENERIC=1`、`R3_PC_MOBILE_PARITY=1`、`R3_ASCII_NOT_LEAKED=1`、`R3_OK=1`；末行 `# RESULT=PASS` | 7 个 token 全为期望值 | 403 不再抛 `ApiError`、文案回落「创建订单失败」、PC 与 mobile 字面量漂移、文案含 ASCII 技术串 → 失败 | dev |
| R4 | `bash scripts/verify-2998.sh r4` | `docs/evidence/2998/R4-docs.txt` | exit 0；含 `R4_DOC_EXIT=0`、`R4_UI_SPEC_STAFF_GATE=1`、`R4_UI_SPEC_HINT_CODE=1`、`R4_UI_SPEC_NO_BARE_GENERIC=1`、`R4_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 规格未写门控、未写 `ERROR_CODE_MAP[40312]` 出口、仍允许固定串兜底 → 失败 | dev |
| R5 | `bash scripts/verify-2998.sh r5` | `docs/evidence/2998/R5-lint-build.txt` | exit 0；含 `R5_ESLINT_ERRORS=0`、`R5_BUILD_EXIT=0`、`R5_BUILD_INDEX=1`、`R5_OK=1`；末行 `# RESULT=PASS` | 4 个 token 全为期望值 | eslint 出现 error（大于 0）或 `vite build` 非 0 / 未产出 `dist/index.html` → 失败 | dev |
| R6 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2998 --summary-file docs/evidence/2998/work-summary.md --changed-files docs/evidence/2998/changed-files.txt --evidence-file docs/evidence/2998/evidence.json --report docs/evidence/2998/pre-ready-2998.json` | `docs/evidence/2998/pre-ready-2998.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行或 command/assert 漂移、P13 未 push、P14 provenance 失配、P5 `E_GATE_SCOPE_UNBOUND`）→ 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 10 组 JWT claims：`{role:'USER',oid:'org-1'}`、`{role:'USER',tid:'t-1'}`、`{role:'STAFF'}`、`{role:'OWNER'}`、`{role:'USER'}`、`{sub:'u1'}`、`{role:'GUEST'}`、`'not-a-jwt'`、`'a.b.c'`、`null` | `node --test frontend-pc/tests/staffRole-2998.test.mjs`（包装于 `scripts/verify-2998.sh r1`） | `docs/evidence/2998/R1-staff-role.txt` |
| R2 | 修后 `InstrumentDetailUser.jsx` + 两条注入片段（修前固定串版；删提示元素版）+ `BASE_REF` 基线文件 | `node --test frontend-pc/tests/staffOrderGateWiring-2998.test.mjs`（包装于 `scripts/verify-2998.sh r2`） | `docs/evidence/2998/R2-wiring.txt` |
| R3 | `resolveHttpFailure(403, {code:40312, message:''})` 与中文 message 形态；mobile `errorMessages.js` 源文件 `40312` 字面量 | `node --test frontend-pc/tests/staffOrderMessage-2998.test.mjs`（包装于 `scripts/verify-2998.sh r3`） | `docs/evidence/2998/R3-message.txt` |
| R4 | 修后 `docs/spec/ui/ui.md` 新增 `### 3.30` 小节 | `bash scripts/verify-2998.sh r4` | `docs/evidence/2998/R4-docs.txt` |
| R5 | 修后三个改动文件 + `frontend-pc` 生产构建配置 | `npx eslint`（3 文件）+ `npm run build`（`frontend-pc`，经 `heavy-run.sh`） | `docs/evidence/2998/R5-lint-build.txt` |
| R6 | 修后 HEAD（干净树、已 push `origin/issue-2998`） | `pre-ready-check.sh` | `docs/evidence/2998/pre-ready-2998.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=<含 fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；证据必须在 fix commit **之后**生成。
- **自检结论**：每份文本产物末行 `# RESULT=PASS`，且 `<RN>_OK=1` 存在。
- **R1**：员工三条件与遗留 `USER+oid` 均判真，顾客/访客/损坏/null 均判假（负例：把任何 token 都判真或把顾客判真 → 失败）。
- **R2**：`BASE_REF` 上 `staffBlocked` 与 `userFacingErrorMessage` 命中数为 0（真实修前红），修后 13 项接线断言为真；两条注入片段必须判红（防恒真守卫）。
- **R3**：`40312` 文案经 `userFacingErrorMessage` 输出且 ≠ 兜底串；PC/mobile 字面量逐字相等（负例：把文案写死第二份或改一处 → 漂移失败）。
- **R4**：规格三段口径齐全（门控条件、文案出口、禁用固定串）。
- **R5**：eslint error 计数为 0；`vite build` exit 0 且产出 `frontend-pc/dist/index.html`。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2998/R1-staff-role.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2998/R2-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2998/R3-message.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2998/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2998/R5-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2998/pre-ready-2998.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/2998/evidence.json`：`schema_version=1`、`issue=2998`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且每行带 `exit=0`、`pass=true`、`negative_result` 与实际运行说明。
- 自由产物（非合同产物）：`docs/evidence/2998/plan.md`、`docs/evidence/2998/work-summary.md`、`docs/evidence/2998/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | unit | `node --test` 纯函数真值表（JWT claims 注入，无 DOM） |
| R2 | static | 页面源码接线断言 + 两条注入负例 + `BASE_REF` 修前锚点（UI static exemption，Owner 豁免见 D6） |
| R3 | unit | 传输层 `ApiError` 链路 + `userFacingErrorMessage` + 跨端字面量抽取（无 DOM） |
| R4 | doc | `docs/spec/ui/ui.md` 口径断言 |
| R5 | build | `npx eslint` + `vite build`（`frontend-pc`） |
| R6 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 身份判据唯一 owner = 新增 `frontend-pc/src/utils/role.js::isStaffRole`，镜像后端 `IsStaffContext`（`role` 非空且非 `USER`/`GUEST`，或 `oid`/`tid` 非空）；**禁止**用 `user_business_role`（#2686 业务角色口径，缓存缺失回落 `site_member` 会误判顾客） | 本计划锁定 |
| D2 | 员工阻断形态 = **禁用按钮 + 可见提示**（不是静默隐藏、不是仅事后报错）；提示文案唯一来源 `ERROR_CODE_MAP[40312]`，页面不得另写字面量 | 本计划锁定（Issue `proposed_acceptance` 要求「文案可见」） |
| D3 | `handleRent` 前置守卫必须**先于** `api.post('/user/orders')`：即使按钮被绕过（Modal/keyboard/未来入口），员工也不会发请求 | 本计划锁定（双保险） |
| D4 | `catch` 改走 `userFacingErrorMessage(error, '创建订单失败')`：`ApiError` 透传中文，非 `ApiError`（断网/跨域）回落到既有固定串——**不吞错、不外溢 ASCII** | #2609 / #2563 契约 |
| D5 | fail-open 边界：`getToken()` 返回空（过期/登出中）时 `isStaffRole` 判假 → 按钮可用，最终由后端门控 + 传输层错误兜底；**不**用「无 token 即员工」的 fail-closed（会把顾客挡在正常下单之外） | 本计划锁定（后端为权威） |
| D6 | **UI static exemption（Owner 豁免）**：R2 为 UI 行但 `frontend-pc` 无 jsdom/`@testing-library`/vitest（`package.json` 仅 dev/build/lint），故采用源码接线断言 + 注入负例 + `BASE_REF` 修前锚点；沿用 #2674 D9 / #2703 D6 / #2733 D6。若审计要求渲染级证据 → 另立 PC 测试基建 Issue（Out of Scope） | Architect / Owner |
| D7 | 不改传输层与文案所有权：`apiError.js`（#2563）、`errorMessages.js`、mobile `errorMessages.js` 一概不动；本单只消费 | 本计划锁定 |
| D8 | 列表页 `InstrumentListUser.jsx` 的「立即租赁」仅 `navigate`（不下单）→ 不改造；`ordersApi.create`（无调用方）不删除（避免无关 API 面变更） | 本计划锁定 |
| D9 | 真实浏览器复验（员工身份：按钮禁用 + 提示可见 + 无 `POST /api/user/orders`；顾客身份：正常建单）归部署侧 `[Ops-Followup of #2998]`（`waitForConfirm`，无 `status:*`），**不作为合同行**，收口时按需创建 | Architect / ops |
| D10 | 全量回归不在本单行级执行（#2651）：`Gate Scope: local` + 批次看板 #2450；行级只跑三个定向 `node --test` 文件 + 改动文件 eslint + PC 生产构建 | 本计划锁定 |
| D11 | `historical_baseline` = 修前 `catch` 固定串「创建订单失败」且无身份前置；`target_semantics` = 员工禁用 + `40312` 文案可达 + 不发起 `POST` | 本计划锁定 |

### 10. Out of Scope

- 不改后端门控（`backend/middleware/iam.go`、`backend/handlers/user_rental.go`）与任何 Go 代码：门控已正确，问题在 PC 侧可达性。
- 不改 `frontend-pc/src/services/apiError.js`（#2563 契约）与两端 `errorMessages.js` 的文案所有权。
- 不改 `frontend-pc/src/utils/businessRole.js`（#2686 业务角色口径）。
- 不改列表页 `frontend-pc/src/pages/InstrumentListUser.jsx`（按钮仅导航，无下单动作）。
- 不删除 `frontend-pc/src/services/api.js` 中无调用方的 `ordersApi.create`。
- 不引入 PC 渲染测试基建（jsdom / `@testing-library` / vitest）——如需，另立前端测试栈 Issue。
- 不改移动端（`frontend-mobile/**`）：其顾客域门控已由 #2962 / #2964 覆盖。
- 不跑全量 `npm run build`（H5/weapp）与后端全量 `go test`（批次波次承担）。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 员工在 PC 乐器详情点「立即租赁」→ 弹「创建订单失败」，看不出原因 | 员工身份（JWT `oid`/`tid` 或非 USER 角色）调用 `POST /api/user/orders` | 页面 `catch` 用固定串覆盖 `ApiError.message`（`:58-61`）；页面无身份前置 | PC 无渲染测试运行器，页面错误出口只被人工目视检查；无「注册了文案码但无出口」的守卫 | 其它 PC 顾客域页面（本单确认仅此一处 `POST /api/user/orders`） | 页面层（身份前置 + 错误出口） | 修前：`BASE_REF` 中 `staffBlocked`/`userFacingErrorMessage` 命中 0（R2）；修后：R2 13 项接线断言 + R3 文案可达 | R3 的 PC/mobile 字面量相等断言 + R2 的「禁用固定串」负例 |
| 用户看到 403 但界面无自解释文案（跨端不一致） | 同上 | PC 缺移动端既有的身份门控（`Cart.jsx`/`Checkout.jsx`/`Payment.jsx`） | 无「同一错误码在两端都有出口」的机器断言 | 移动端支付/结算页（已覆盖） | 页面层 | R3 `R3_PC_MOBILE_PARITY=1` | 新增 `40312` 双端字面量断言（后续新增码照此补齐） |
| 「按钮被绕过仍下单」的隐性回归 | Modal `onOk` 或未来新增入口 | 只在渲染层禁用，缺 handler 守卫 | 无 handler 顺序断言 | `handleRent` 两处入口（按钮 + Modal） | 页面层 | R2 `R2_HANDLER_GUARD_BEFORE_POST=1` | 断言守卫索引先于 `api.post` 索引 |
| 误伤顾客（把顾客也挡住） | 判据误用 `business_role` / 把 `GUEST` 当员工 | 身份口径混淆（业务角色 vs 身份门控） | 判据无真值表 | 移动端 `isStaffRole`（已有） | 判据层 | R1 `R1_CUSTOMER_USER=0`、`R1_GUEST=0` | 判据单点 owner + 10 组真值表 |
| 「静默吞错」复发 | 新增 catch 分支 | 习惯用固定串提示 | 无透传断言 | 其它 PC 页面 catch | 页面层 | R2 `R2_CATCH_USES_RESOLVER=1` + R3 文案断言 | 规格写入「禁止固定串兜底」（R4） |
| 规格缺页导致同类缺陷在新页面复发 | 后续新增 PC 顾客域页面（结算/支付） | `ui.md` 只有路由行，无该页门控与文案出口口径 | 无规格断言（文档漂移无人发现） | PC 顾客域全部页面 | 文档层 | R4 三段口径断言 | 规格成文（`### 3.30`）+ 评审按规格核对 |
| 身份判据读到过期 token 时的行为不确定 | `getToken()` 清理过期 token 返回空 | 判据 fail-open（无 token 判顾客），后端仍权威拒绝 | 无「过期/缺失 token」断言 | 全部身份门控调用点 | 判据层（调用方语义） | R1 `R1_NULL_TOKEN=0`（不抛异常、不误判员工） | D5 显式锁定 fail-open 边界 + 后端门控兜底 |
| 清理时顺手删除无调用方 API 定义（范围蔓延） | 评审建议「无用代码删除」 | 与缺陷无关的 API 面变更 | 无范围守卫 | `frontend-pc/src/services/api.js:449-454` | 范围层 | 本单不改 `ordersApi.create` | Out of Scope 显式列出 + R2 只断言身份/透传接线 |

### 12. Files（变更文件清单）

- `frontend-pc/src/utils/role.js`（新增：PC 身份判据唯一 owner）
- `frontend-pc/src/services/api.js`（导出 `getToken`）
- `frontend-pc/src/pages/InstrumentDetailUser.jsx`（身份前置 + 提示 + handler 守卫 + 错误透传）
- `frontend-pc/tests/staffRole-2998.test.mjs`（新增：判据真值表）
- `frontend-pc/tests/staffOrderGateWiring-2998.test.mjs`（新增：接线守卫 + 两条注入负例）
- `frontend-pc/tests/staffOrderMessage-2998.test.mjs`（新增：40312 可达 + 跨端一致）
- `docs/spec/ui/ui.md`（`### 3.30 PC 顾客域下单身份门控`）
- `scripts/verify-2998.sh`（r1–r5 证据生成器）
- `docs/evidence/2998/R1-staff-role.txt`
- `docs/evidence/2998/R2-wiring.txt`
- `docs/evidence/2998/R3-message.txt`
- `docs/evidence/2998/R4-docs.txt`
- `docs/evidence/2998/R5-lint-build.txt`
- `docs/evidence/2998/pre-ready-2998.json`
- `docs/evidence/2998/evidence.json`
- `docs/evidence/2998/plan.md`
- `docs/evidence/2998/work-summary.md`
- `docs/evidence/2998/changed-files.txt`

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | 附录 A 只登记 PC 路由 `/instruments/:id`「需要登录」；PC 顾客域下单的身份门控与 `40312` 文案出口未成文（移动端门控已在 `:1138` 写明） | 新增 `### 3.30 PC 顾客域下单身份门控（#2964 / #2998）`：① 员工判据 = JWT `oid`/`tid` 非空或 `role` 非 `USER`/`GUEST`（同 `middleware.IsStaffContext`）；② 员工 → 禁用「立即租赁」+ 展示 `ERROR_CODE_MAP[40312]` + 不发起 `POST /api/user/orders`；③ 403/40312 文案必须经 `userFacingErrorMessage` 透传，禁止回落「创建订单失败」 | 规格缺该页门控口径 → 同一拒绝形态在 PC 侧既无前置也无文案；成文后新增代码有据可审 |

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Workload

- Size: S
- Basis: 3 个产品文件（1 新增判据 + 1 词导出 + 1 页接线）+ 3 个 `node --test` 测试文件 + 1 份 UI 规格小节 + 1 个证据脚本 + 6 条证据行；无 migration、无 DB/API 契约变更、无跨仓依赖
- Confidence: high（根因静态可证；修前/修后可用同一组定向命令与 `BASE_REF` 锚点对照）

*Model: DeepSeek V4.1 Flash 1017*

