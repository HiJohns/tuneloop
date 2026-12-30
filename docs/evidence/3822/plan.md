## Accepted Plan (Rev 1)

Issue: #3822 — [UX][PC] 待支付订单金额修改：金额输入框应改为数字输入并预填当前原值
Checks-Index: v1
Tags: enhancement, status:todo, size:S

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo" --files "frontend-pc/src/pages/OrderDetail.jsx,frontend-pc/src/utils/orderAmountEdit.js,frontend-pc/tests/orderAmountEdit-3822.test.mjs,scripts/verify-3822-ui.mjs,scripts/verify-3822.sh,docs/spec/ui/ui.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`（流程/性质标签，不是检查模块；登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP` 未选模块不打开；本单内联最小覆盖：`frontend-ui-interaction-check` / `render-smoke-check` 由 R1 真实 headless Chromium DOM（`InputNumber` 控件、预填、非法输入即时提示、提交载荷、刷新后重开）承担，不以构建/字符串代替；`contract-check` 由 D3 的 Contract C（前端提交字段 ≡ `PUT /api/orders/:id/amounts` 既有请求体）承担；`api-path-check` 确认不新增/不改端点；`core-doc-check` 由 D4/`## Core Update` 承担；其余未选模块不触发。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / selector / `plan-lint.sh`），未运行 `node` / `eslint` / `vite build` / `npm` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 中近期记录；本单以 Issue #3822 正文 + 关联 #3516/#3652 为准，无冲突结论。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md` §3.33.1「PC 订单详情『修改金额』」的编辑弹窗契约（`InputNumber` 数字输入、`min=0`/`precision=2`、预填原值、非法输入即时提示、「留空或不改=不修改」语义）；详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `177b0ae82`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | 金额弹窗 3 个金额控件均为普通文本 `Input`，无 `min`/`precision`/数字约束；可输入字母、汉字、负数；仅提交时用 `parseYuanToCents` 做正则校验（`^\d+(\.\d{1,2})?$`），非法时提交后才报错 | `frontend-pc/src/pages/OrderDetail.jsx:94-101,815-852` | 不满足「数字输入 + 即时约束/提示」 |
| F2 | 打开弹窗时 `editForm` 金额字段全部置空字符串 `''`，原值只放在 placeholder `修改前 ¥...`；用户无法在原值上直接修改 | `frontend-pc/src/pages/OrderDetail.jsx:183,267-269,828-849` | 不满足「预填当前原值」 |
| F3 | 提交体仅按「非空即发送」组装：`if (parsedRentCents !== null) body.monthly_rent_cents = ...`；后端接收指针字段（缺省=不改），至少一个金额字段出现，无字段则返回 40002「请至少填写一项要修改的金额」；出现但无任何变化返回「金额未发生变化」 | `frontend-pc/src/pages/OrderDetail.jsx:283-300`；`backend/handlers/order_amount_3516.go:44-49,106-107,244-271` | 预填后若仍按「非空即发送」会把未改字段一并发送，需改为仅发送实际变化字段 |
| F4 | 弹窗已有「修改前 ¥X → 修改后 ¥Y」与应付预览（总应付 = 租金 + 押金 + 物流费，不重算服务端 `fee_detail`） | `frontend-pc/src/pages/OrderDetail.jsx:254-265,832,841,850-854` | 保留语义与文案 |
| F5 | 表单成功/失败处理：成功 `message.success('修改金额成功')`、关闭弹窗、清空表单并递增 `refreshKey` 触发重新拉取详情与日志；失败展示后端文案并保留 `request_id` 供重试 | `frontend-pc/src/pages/OrderDetail.jsx:311-334` | 保持不变 |
| F6 | 既有 PC 测试为 `node --test` 纯函数/源码接线守卫（`frontend-pc` 无 jsdom/vitest）；真实 DOM 证据由 `scripts/verify-*-ui.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式承担 | `frontend-pc/tests/orderAmountEdit-3516.test.mjs:13-37`；`scripts/verify-3746-ui.mjs:1-40,654-700`；`scripts/verify-3781-ui.mjs` | R1 采用真实 headless Chromium DOM；R2 纯函数/接线 + 回归；R3 lint/build；R4 文档 |
| F7 | 现有核心 UI 规格 §3.33.1 仍写「3 个输入框（留空=不改）」；与本次「数字输入 + 预填原值」新契约冲突 | `docs/spec/ui/ui.md:4731-4737` | 需 Core Update 同步 |
| F8 | PC `formatCents`/`toYuan`（分↔元）集中在 `utils/money.js`，页面已使用 `formatCents`；后端 `updateOrderAmountsRequest` 字段名与类型固定为 `monthly_rent_cents`/`deposit_cents`/`shipping_fee_cents`（`*int64` 分） | `frontend-pc/src/utils/money.js:1-26`；`backend/handlers/order_amount_3516.go:44-50`；`docs/spec/api/api.md:4160-4163` | 复用既有单位转换与既有请求体，不改后端/API |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 租金/押金/物流费全部改为数字输入框（`InputNumber` 或等价）：最低 `0`、最多两位小数、禁止非数字/负数，非法输入即时约束/提示 | 页面 3 个金额控件改为 antd `InputNumber`（`min={0}`、`max={1000000000}`、`step={0.01}`、`precision={2}`、`role=spinbutton`）；新增纯函数 `amountInputTextError`/`validateAmountInput` 在 `onInput`/提交时校验，非法时即时显示中文错误「请输入不小于 0 的金额（最多两位小数）」并阻止提交（D1/D2/R1） |
| 打开弹窗预填当前原值（租金/押金/物流费），可直接在原值上修改 | `openEditModal` 用 `beforeRentCents`（`pricing_breakdown.total_amount ?? monthly_rent`）/`beforeDepositCents`（`deposit`）/`beforeShippingCents`（`shipping_fee`）经 `toYuan` 预填到 `editForm`；R1 断言弹窗打开后 3 个输入框值逐字为 `100.00`/`20.00`/`5.00`（D2/R1） |
| 保留「修改前 → 修改后」与应付预览 | 保留三行预览与总计预览文案/计算口径；非法输入时对应「修改后」显示 `—`，预览更新为 D1 解析结果；R1 断言改租金为 80 后显示 `修改前 ¥100.00 → 修改后 ¥80.00` 与应付预览 `¥105.00`（D2/R1） |
| 留空/不改保持既有「不修改」语义 | 提交仅携带「有效且相对原值发生变化」的金额字段：预填后未改动的字段不发、被清空的字段不发；全部未变化时沿用既有提示「请至少填写一项要修改的金额」并阻止提交；R1 分别断言「改租金只发 `monthly_rent_cents`」「清空租金+改押金只发 `deposit_cents`」「仅填原因不改金额被阻止」（D3/R1/R2） |
| 校验提示保持中文可读；保存后应付金额/日志明细（#3516）不回归 | 错误文案固定中文常量；`PUT /api/orders/:id/amounts` 路径/字段/成功判定/`request_id` 复用/成功后刷新逻辑不变；R1 断言 PUT 请求体与成功后重新 GET；R2 回归 #3516/#3515/#3746/#3759 既有测试（D3/R1/R2） |

## 变更设计（实现前锁定）

### D1 金额输入纯函数与校验单一来源：`frontend-pc/src/utils/orderAmountEdit.js`

新增无 React/antd 依赖的纯函数模块（可被 `node --test` 直接导入），导出：

- `AMOUNT_INPUT_INVALID_MESSAGE = '请输入不小于 0 的金额（最多两位小数）'`（唯一中文错误文案常量，页面不复制字面量）。
- `AMOUNT_INPUT_MAX_YUAN = 1000000000`（对应后端 `amountEditMaxCents = 100000000000` 分，`docs/spec/api/api.md:4163`）。
- `EMPTY_AMOUNT_FIELD_ERRORS = { rent: '', deposit: '', shipping: '' }`。
- `amountInputTextError(raw)`：用于 `InputNumber.onInput` 原始文本即时校验；空/空白返回 `''`；匹配 `/^\d+(\.\d*)?$/`（仅数字与最多一个小数点，允许输入过程中的 `12.`）且数值有限且 `<= AMOUNT_INPUT_MAX_YUAN` 返回 `''`；含字母/汉字/负号/正号/科学计数法/多个小数点/超上限返回 `AMOUNT_INPUT_INVALID_MESSAGE`。
- `validateAmountInput(value)`：用于受控值与提交解析；`null`/`undefined`/`''` → `{ cents: null, error: '' }`（留空=不修改）；字符串先去首尾空白，非空需匹配 `/^\d+(\.\d{1,2})?$/`；数字需为有限数、`>= 0`、`<= AMOUNT_INPUT_MAX_YUAN` 且最多两位小数（`Math.abs(v * 100 - Math.round(v * 100)) <= 1e-6`）；合法返回 `{ cents: Math.round(v * 100), error: '' }`，非法返回 `{ cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }`。
- `prefillAmountEditValues(beforeCents)`：输入 `{ rent, deposit, shipping }`（整数分），返回 `{ rent: Number(toYuan(rent).toFixed(2)), deposit: ..., shipping: ... }`（复用 `./money.js` 的 `toYuan`，不内联 `/100`）。
- `buildAmountEditForm(form, beforeCents)`：
  - 对 `rent`/`deposit`/`shipping` 调 `validateAmountInput`，填充 `fieldErrors`（`''` 或错误文案）与 `hasInvalid`；
  - `fields` 仅加入「有效且 `cents !== beforeCents[key]`」的字段，映射键固定为 `monthly_rent_cents`（rent）/`deposit_cents`（deposit）/`shipping_fee_cents`（shipping）；清空（`cents === null`）或等于原值不加入；
  - 返回 `{ fields, fieldErrors, hasInvalid, changedCount: Object.keys(fields).length }`。

### D2 PC 订单详情页金额弹窗：`frontend-pc/src/pages/OrderDetail.jsx`

- import：`InputNumber` 加入 antd import（`Input` 保留供 `Input.TextArea` 使用）；从 `../utils/orderAmountEdit` 导入 `AMOUNT_INPUT_INVALID_MESSAGE`、`AMOUNT_INPUT_MAX_YUAN`、`EMPTY_AMOUNT_FIELD_ERRORS`、`amountInputTextError`、`buildAmountEditForm`、`prefillAmountEditValues`、`validateAmountInput`；删除页面内旧 `parseYuanToCents`（避免重复解析口径与未使用函数）。
- state：`editForm` 金额字段初值改为 `null`（`{ rent: null, deposit: null, shipping: null, reasonCode: 'other', reasonText: '' }`）；新增 `editFieldErrors` state（初值 `EMPTY_AMOUNT_FIELD_ERRORS`）。
- `openEditModal`：`setEditForm({ ...prefillAmountEditValues({ rent: beforeRentCents, deposit: beforeDepositCents, shipping: beforeShippingCents }), reasonCode: 'other', reasonText: '' })`；`setEditFieldErrors(EMPTY_AMOUNT_FIELD_ERRORS)` 并保留 `request_id`/错误清空逻辑。成功提交后的重置同样清空金额为 `null` 与字段错误。
- 预览：用 `validateAmountInput(editForm.rent/deposit/shipping)` 解析；空值回退 before（显示「修改前 → 修改后」为同值），非法值对应「修改后」显示 `—` 且总计预览显示 `—`，合法值按解析分显示；合法时总计 = 三者之和（仅用接口原值与输入值，不重算 `fee_detail`）。保留文案 `修改前 ¥{formatCents(before)} → 修改后 ¥{...}` 与「应付预览」，并给三行预览与总计增加稳定 `data-testid`（`amount-edit-rent-preview` / `amount-edit-deposit-preview` / `amount-edit-shipping-preview` / `amount-edit-total-preview`）。
- 3 个控件（租金/押金/物流费）统一形态，保持既有 label 文案「租金（元，留空表示不修改）」/「押金（元，留空表示不修改）」/「物流费（元，留空表示不修改）」：
  - `<InputNumber min={0} max={AMOUNT_INPUT_MAX_YUAN} step={0.01} precision={2} style={{ width: '100%' }} placeholder="请输入金额" value={editForm.rent} data-testid="amount-edit-rent" onChange={(val) => setEditForm((f) => ({ ...f, rent: val === undefined ? null : val }))} onInput={(raw) => setEditFieldErrors((e) => ({ ...e, rent: amountInputTextError(raw) }))} onBlur={() => setEditFieldErrors((e) => ({ ...e, rent: '' }))} />`（押金/物流费同构，`deposit`/`shipping` 与对应 `data-testid`；`value={editForm.deposit}` / `value={editForm.shipping}` 逐字保留以兼容 #3516 测试）。
  - 控件下方渲染字段错误（`data-testid="amount-edit-rent-error"` 等，红色 `#ff4d4f`，文本为 `AMOUNT_INPUT_INVALID_MESSAGE`）。
  - `onBlur` 清字段错误：rc-input-number 失焦会把不可解析值还原为受控值/将越界值夹到 `min`；错误随后消失且提交值始终为合法数字或 `null`。
- 提交校验顺序（保持原有中文报错与 `message.error`）：
  1. `const resolved = buildAmountEditForm(editForm, { rent: beforeRentCents, deposit: beforeDepositCents, shipping: beforeShippingCents })`；
  2. 若 `Object.values(editFieldErrors).some(Boolean) || resolved.hasInvalid` → 报 `AMOUNT_INPUT_INVALID_MESSAGE` 并 return（不发送 PUT）；
  3. 构造 `body`（`reason_code`/`reason_text`/`request_id` 逻辑不变），`Object.assign(body, resolved.fields)`；
  4. 若 `resolved.changedCount === 0` → 报「请至少填写一项要修改的金额」并 return（保持既有文案）；
  5. 原因必填/长度校验、`api.put('/orders/' + order.id + '/amounts', body)`、成功/失败处理完全保持现状。
- 不改后端、路由、权限可见条件、日志渲染、`request_id` 幂等逻辑。

### D3 契约核对（Contract C / API）

- 提交字段与后端 `updateOrderAmountsRequest` / `docs/spec/api/api.md:4160-4163` 逐字一致：`monthly_rent_cents` / `deposit_cents` / `shipping_fee_cents`（整数分，均可缺省=不修改）、`reason_code`（5 枚举，空按 `other`）、`reason_text`（trim 必填 ≤200）、`request_id`（1..64）；仅发送实际变化字段不违反后端「至少一个金额字段出现」校验。
- 端点 `PUT /api/orders/:id/amounts` 已存在于 `backend/main.go`，本单不新增/不改端点，不修改 `docs/spec/api/api.md`。

### D4 文档 Core Update

- 修改 `docs/spec/ui/ui.md` §3.33.1「编辑弹窗」条目为 #3822 新契约（见 `## Core Update` 表）。
- 不修改 `docs/spec/api/api.md`（API 契约不变）；不修改 `docs/cases/h5-weapp-differences.md`（仅 PC 平台）。

### D5 测试与证据实现

1. `frontend-pc/tests/orderAmountEdit-3822.test.mjs`（`node --test`）：
   - 纯函数：`prefillAmountEditValues({rent:10000,deposit:2000,shipping:500})` === `{rent:100,deposit:20,shipping:5}`；`amountInputTextError` 对 `''`/`'12'`/`'12.3'`/`'12.34'`/`'12.'` 返回 `''`，对 `'abc'`/`'12元'`/`'-5'`/`'+5'`/`'1e3'`/`'1.2.3'` 返回 `AMOUNT_INPUT_INVALID_MESSAGE`；`validateAmountInput` 对 `null`/`''` → `cents:null,error:''`，`0`/`0.01`/`80`/`999.99` → 对应分，`-1`/`'abc'`/`'1.234'`/`1000000001` → error；`buildAmountEditForm`：预填未改 → `changedCount:0` 且 `fields` 无金额键；仅 rent 改 `80` → `fields` 恰为 `{monthly_rent_cents:8000}`；rent 清空 + deposit 改 `30` → `fields` 恰为 `{deposit_cents:3000}`；非法值 → `hasInvalid:true`。
   - 页面接线：`OrderDetail.jsx` 含 `InputNumber`、3 处 `min={0}`/`precision={2}`/`step={0.01}`、3 处 `value={editForm.rent|deposit|shipping}`、`prefillAmountEditValues` 于 `openEditModal`、`buildAmountEditForm` 于提交、`onInput={...amountInputTextError` 及字段错误节点；注入 4 个变异负例（把 `InputNumber` 换回 `Input` / 删除预填 / 提交不过滤未变化字段 / 删除即时错误节点）均判红。
   - 结果 tokens 逐字输出：`PC_UNIT_PREFILL=1`、`PC_UNIT_VALIDATE=1`、`PC_UNIT_BODY=1`、`PC_UNIT_WIRING=1`、`PC_UNIT_NEGATIVE_RED=1`。
2. `scripts/verify-3822-ui.mjs`（headless Chromium 真实 DOM，参考 `scripts/verify-3746-ui.mjs` / `scripts/verify-3781-ui.mjs`，Chromium 缺失打印 `CHROMIUM_NOT_FOUND` 并 exit 2，never SKIP）：
   - esbuild 打包真实 `OrderDetail.jsx` + `MemoryRouter`/`Route path="/orders/:id"`；mock fetch：订单详情（`/api/orders/:id`）返回当前内存订单、日志接口（`/api/orders/:id/logs`）、公共乐器接口（`/api/public/instruments/:id`）、担保协议接口（`/api/orders/:id/agreement`）、金额修改接口（`/api/orders/:id/amounts`）记录请求体并更新内存订单（若含 `monthly_rent_cents` 更新 `pricing_breakdown.total_amount`、`deposit_cents` 更新 `deposit`、`shipping_fee_cents` 更新 `shipping_fee`）返回 `{code:20000,data:{}}`；
   - localStorage：`permission_mapping={"order:amount_edit":32}`、`user_cus_perm=4294967296`、`user_sys_perm=0`、`user_info={}`、有效 token，使 `canEditOrderAmount()` 为真；
   - 订单 fixture：`status:'reserved'`、`pricing_breakdown:{total_amount:10000}`、`deposit:2000`、`shipping_fee:500`、最小合法 `fee_detail`/`settlement`；
   - 断言并输出 tokens：
     * 打开弹窗后 3 个金额输入均为数字输入（各字段容器内存在 `.ant-input-number` 与 `input[role="spinbutton"]`、`aria-valuemin="0"`、`step="0.01"`），`PC_AMOUNT_INPUTS_NUMERIC=1`；
     * 预填值逐字 `100.00`/`20.00`/`5.00`，预览逐字含 `修改前 ¥100.00 → 修改后 ¥100.00` 等，`PC_PREFILL_VALUES=1`；
     * 租金输入 `abc` 触发 input → 即时出现含 `请输入不小于 0 的金额（最多两位小数）` 的错误，`PC_REJECTS_NON_NUMERIC=1`；此时填原因后点击「提交修改」→ PUT 计数不变，`PC_INVALID_SUBMIT_BLOCKED=1`；
     * 租金输入 `-5` 触发 input → 即时错误可见，`PC_REJECTS_NEGATIVE=1`；随后恢复合法；
     * 租金输入 `80.999` 并失焦 → 输入值/「修改后」为 ≤2 位小数（`precision=2` 约束），`PC_TWO_DECIMALS=1`；再设为 `80`；
     * 预览行 `修改前 ¥100.00 → 修改后 ¥80.00` 且应付预览文本为 `¥105.00`，`PC_PREVIEW_AND_PAYABLE=1`；
     * 填原因并提交 → 捕获 PUT 请求体：`monthly_rent_cents===8000`、`deposit_cents===undefined`、`shipping_fee_cents===undefined`、`reason_text` 非空、`request_id` 非空，`PC_CHANGED_ONLY_PAYLOAD=1`；成功后弹窗关闭且订单详情重新请求次数增加，`PC_SAVE_SUCCESS_REFRESH=1`；
     * 再次打开弹窗 → 预填刷新为 `80.00`/`20.00`/`5.00`，`PC_PREFILL_REFRESHED=1`；
     * 仅填原因不改金额提交 → 无新 PUT 且页面/消息出现「请至少填写一项要修改的金额」，`PC_UNCHANGED_NO_MODIFY=1`；
     * 清空租金、押金改为 `30`、填新原因并提交 → PUT 请求体 `deposit_cents===3000`，且 `monthly_rent_cents`/`shipping_fee_cents` 均为 `undefined`（清空与未改项不发送），`PC_CLEAR_KEEPS_UNMODIFIED=1`；
     * 无 `error`/`unhandledrejection`，`PC_NO_JS_ERRORS=1`。
   - 以退出码 0 表示全部断言通过，否则 1。
3. `scripts/verify-3822.sh`（遵循 #3046）：
   - `source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3822`、末行 `verify_lib_finish 3822`；`verify_lib_dirty` 排除 `docs/evidence/3822` 与 `tmp`；支持 `r1|r2|r3|r4|all`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测缺失 exit 2；不跑全量 `npm run smoke`/全量 Go gate；
   - r1：`heavy node scripts/verify-3822-ui.mjs` → `docs/evidence/3822/R1-pc-amount-input-dom.txt`；
   - r2：`cd frontend-pc && heavy node --test tests/orderAmountEdit-3822.test.mjs`（新测试，读取 `VERIFY_TOKEN_FILE` 或日志 tokens）+ `cd frontend-pc && heavy node --test tests/orderAmountEdit-3516.test.mjs tests/orderDetail-3515.test.mjs tests/orderDetail-3759.test.mjs tests/settlementPresentation-3746.test.mjs`（既有回归）→ `docs/evidence/3822/R2-unit-regression.txt`；
   - r3：`cd frontend-pc && heavy node ./node_modules/.bin/eslint src/pages/OrderDetail.jsx src/utils/orderAmountEdit.js`（统计 `error` 数=0 与 `no-undef` 数=0，允许既有 warning）+ `cd frontend-pc && TMPDIR=... heavy npm run build`（`frontend-pc/dist/index.html` 存在）→ `docs/evidence/3822/R3-lint-build.txt`；
   - r4：静态检查 `docs/spec/ui/ui.md` 含 `#3822` / `InputNumber` / `预填当前订单原值` / `请输入不小于 0 的金额（最多两位小数）` / `视为「不修改」` / `仅携带实际发生变化的金额字段` → `docs/evidence/3822/R4-docs.txt`。
4. `/work` 在 fix commit 后于干净工作树运行 `bash scripts/verify-3822.sh all` 生成 R1–R4 产物、`docs/evidence/3822/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3822/pre-ready-3822.json`。

### 被翻转的既有断言（语义变更强制清单）

- **不翻转**既有断言：#3516 `orderAmountEdit-3516.test.mjs` 的 `reservedOnly` / `permCode` / `modalFields=3`（3 处 `value={editForm.rent|deposit|shipping}` 保留）/ `logDetailRender` / 负例保持成立；#3515 `orderDetail-3515.test.mjs`、#3759 `orderDetail-3759.test.mjs`、#3746 `settlementPresentation-3746.test.mjs` 保持兼容。旧行为断言（`Input` 类型、弹窗打开金额为空）在既有测试中不存在，仅本单新增预填/数字输入断言。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 金额弹窗数字输入、原值预填、非法输入即时提示、预览与仅变化字段提交（真实 DOM 渲染） | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/utils/orderAmountEdit.js`、`scripts/verify-3822-ui.mjs`、`scripts/verify-3822.sh` | `bash scripts/verify-3822.sh r1`（esbuild + headless Chromium 真实 DOM 渲染 `/orders/o-3822`，点击「修改金额」Modal） | 订单 `reserved`、权限位 `order:amount_edit`；原值租金 100.00/押金 20.00/物流费 5.00；输入 `abc`、`-5`、`80.999`、`80`；清空租金+押金改 30；未改金额仅填原因 | PC `/orders/:id` | 3 个控件为 `InputNumber`（`role=spinbutton`、`aria-valuemin=0`、`step=0.01`）且预填 `100.00`/`20.00`/`5.00`；非数字/负数即时显示中文错误并阻断提交；最多两位小数；改租金 80 后预览 `修改前 ¥100.00 → 修改后 ¥80.00`、应付 `¥105.00`，PUT 仅含 `monthly_rent_cents:8000`；成功后关闭并刷新，重开预填 `80.00`；未改金额被阻止；清空租金+改押金 30 只发 `deposit_cents:3000`；无 JS 错误；tokens `PC_AMOUNT_INPUTS_NUMERIC=1` `PC_PREFILL_VALUES=1` `PC_REJECTS_NON_NUMERIC=1` `PC_REJECTS_NEGATIVE=1` `PC_INVALID_SUBMIT_BLOCKED=1` `PC_TWO_DECIMALS=1` `PC_PREVIEW_AND_PAYABLE=1` `PC_CHANGED_ONLY_PAYLOAD=1` `PC_SAVE_SUCCESS_REFRESH=1` `PC_PREFILL_REFRESHED=1` `PC_UNCHANGED_NO_MODIFY=1` `PC_CLEAR_KEEPS_UNMODIFIED=1` `PC_NO_JS_ERRORS=1` `PC_UI_EXIT=0` | `bash scripts/verify-3822.sh r1` → `docs/evidence/3822/R1-pc-amount-input-dom.txt` |
| R2 金额校验纯函数、页面接线守卫、变异负例与既有回归 | `frontend-pc/src/utils/orderAmountEdit.js`、`frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/tests/orderAmountEdit-3822.test.mjs`、`frontend-pc/tests/orderAmountEdit-3516.test.mjs`、`frontend-pc/tests/orderDetail-3515.test.mjs`、`frontend-pc/tests/orderDetail-3759.test.mjs`、`frontend-pc/tests/settlementPresentation-3746.test.mjs`、`scripts/verify-3822.sh` | `bash scripts/verify-3822.sh r2`（PC `node --test` 定向新测试 + 既有回归） | fix commit 后干净工作树；纯函数边界与接线断言；4 个注入变异负例 | PC（Node 22） | `PC_UNIT_TEST_EXIT=0`、`PC_UNIT_PREFILL=1`、`PC_UNIT_VALIDATE=1`、`PC_UNIT_BODY=1`、`PC_UNIT_WIRING=1`、`PC_UNIT_NEGATIVE_RED=1`、`PC_REGRESSION_TESTS_EXIT=0`；既有 #3516/#3515/#3759/#3746 断言无翻转、无回归（源码结构断言 + 纯函数断言为静态证据，evidence_type: static） | `bash scripts/verify-3822.sh r2` → `docs/evidence/3822/R2-unit-regression.txt` |
| R3 PC ESLint 与 fresh 构建 | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/utils/orderAmountEdit.js`、`scripts/verify-3822.sh` | `bash scripts/verify-3822.sh r3`（Node 22 ESLint 改动源文件 + `npm run build`） | fix commit 后干净工作树；Node 22；`frontend-pc/node_modules` 可用 | PC 构建产物 | `R3_ESLINT_ERRORS=0` `R3_ESLINT_NOUNDEF=0` `R3_ESLINT_EXIT=0` `R3_BUILD_EXIT=0` `R3_BUILD_INDEX=1` `R3_LINT_BUILD_EXIT=0` | `bash scripts/verify-3822.sh r3` → `docs/evidence/3822/R3-lint-build.txt` |
| R4 核心 UI 规格同步（数字输入/预填/不修改语义） | `docs/spec/ui/ui.md`、`scripts/verify-3822.sh` | `bash scripts/verify-3822.sh r4`（静态文档断言） | fix commit 后干净工作树 | 文档 | `DOC_UI_NUMERIC_INPUT=1` `DOC_UI_PREFILL=1` `DOC_UI_INVALID_MESSAGE=1` `DOC_UI_UNCHANGED_SEMANTICS=1` `R4_DOC_AUDIT_EXIT=0` | `bash scripts/verify-3822.sh r4` → `docs/evidence/3822/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | esbuild + headless Chromium 真实 DOM 渲染（`render`/DOM 文本与控件属性断言，含负例） |
| R2 | static | `node --test` 纯函数/源码接线与语法树外的行为断言 + 既有回归退出码（不声称 UI 行为；UI 由 R1 真实 DOM 承担；Owner static exemption，见 Decision Lock D5） |
| R3 | static | Node 22 ESLint + fresh `vite build` 退出码（无 UI 行为声称；Owner static exemption，见 D5） |
| R4 | static | 核心文档契约 grep 审计 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `OrderDetail` 订单：`id='o-3822'`、`status='reserved'`、`pricing_breakdown.total_amount=10000`、`deposit=2000`、`shipping_fee=500`、最小合法 `fee_detail`/`settlement`；localStorage `permission_mapping={"order:amount_edit":32}`、`user_cus_perm=4294967296`；mock fetch 按 PUT 更新内存订单 | `bash scripts/verify-3822.sh r1`（esbuild + headless Chromium 真实 DOM 渲染 `OrderDetail`，点击「修改金额」，读取控件值/错误/预览与 PUT `CALLS`） | `docs/evidence/3822/R1-pc-amount-input-dom.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；14 个 token 取期望值：`PC_AMOUNT_INPUTS_NUMERIC=1` `PC_PREFILL_VALUES=1` `PC_REJECTS_NON_NUMERIC=1` `PC_REJECTS_NEGATIVE=1` `PC_INVALID_SUBMIT_BLOCKED=1` `PC_TWO_DECIMALS=1` `PC_PREVIEW_AND_PAYABLE=1` `PC_CHANGED_ONLY_PAYLOAD=1` `PC_SAVE_SUCCESS_REFRESH=1` `PC_PREFILL_REFRESHED=1` `PC_UNCHANGED_NO_MODIFY=1` `PC_CLEAR_KEEPS_UNMODIFIED=1` `PC_NO_JS_ERRORS=1` `PC_UI_EXIT=0` | 仍是普通文本 `Input`（无 `role=spinbutton`/`min=0`/`step=0.01`）→ `PC_AMOUNT_INPUTS_NUMERIC=0`；弹窗金额为空、仅 placeholder 展示原值 → `PC_PREFILL_VALUES=0`；输入 `abc`/`-5` 无错误提示或 PUT 仍发出 → `PC_REJECTS_NON_NUMERIC`/`PC_REJECTS_NEGATIVE`/`PC_INVALID_SUBMIT_BLOCKED=0`；未改字段被发送或清空字段被发送 → `PC_CHANGED_ONLY_PAYLOAD`/`PC_CLEAR_KEEPS_UNMODIFIED=0`；未改金额仍 PUT → `PC_UNCHANGED_NO_MODIFY=0`；页面 JS error → `PC_NO_JS_ERRORS=0` |
| R2 | fix commit 后干净工作树；新增纯函数/接线/变异测试 + 既有 #3516/#3515/#3759/#3746 测试文件 | `bash scripts/verify-3822.sh r2`（PC `node --test` 新测试 + 回归测试） | `docs/evidence/3822/R2-unit-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_UNIT_TEST_EXIT=0` `PC_UNIT_PREFILL=1` `PC_UNIT_VALIDATE=1` `PC_UNIT_BODY=1` `PC_UNIT_WIRING=1` `PC_UNIT_NEGATIVE_RED=1` `PC_REGRESSION_TESTS_EXIT=0` | 纯函数允许负数/字母/超两位小数 → `PC_UNIT_VALIDATE=0`；预填或仅变化字段逻辑缺失 → `PC_UNIT_PREFILL`/`PC_UNIT_BODY=0`；页面控回 `Input` 或删预填/过滤 → `PC_UNIT_WIRING`/`PC_UNIT_NEGATIVE_RED=0`；既有任一回归失败 → `PC_REGRESSION_TESTS_EXIT=1` |
| R3 | fix commit 后干净工作树；Node 22；`frontend-pc/node_modules`；改动源文件 | `bash scripts/verify-3822.sh r3`（ESLint + `npm run build`） | `docs/evidence/3822/R3-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_ERRORS=0` `R3_ESLINT_NOUNDEF=0` `R3_ESLINT_EXIT=0` `R3_BUILD_EXIT=0` `R3_BUILD_INDEX=1` `R3_LINT_BUILD_EXIT=0` | ESLint 有 error/no-undef → `R3_ESLINT_ERRORS`/`R3_ESLINT_NOUNDEF` >0；`npm run build` 非 0 或 `dist/index.html` 缺失 → `R3_BUILD_EXIT=1`/`R3_BUILD_INDEX=0` |
| R4 | fix commit 后干净工作树；`docs/spec/ui/ui.md` §3.33.1 | `bash scripts/verify-3822.sh r4`（grep 文档契约） | `docs/evidence/3822/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_NUMERIC_INPUT=1` `DOC_UI_PREFILL=1` `DOC_UI_INVALID_MESSAGE=1` `DOC_UI_UNCHANGED_SEMANTICS=1` `R4_DOC_AUDIT_EXIT=0` | ui.md 仍写普通输入框/留空=不改而无预填/无 `InputNumber` 文案 → 对应 `DOC_UI_*=0` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3822`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 14 token；R2 7 token；R3 6 token；R4 5 token（与 Evidence Contract 逐字一致）。
- title/section order：弹窗标题「修改金额」、字段标签「租金（元，留空表示不修改）」/「押金（元，留空表示不修改）」/「物流费（元，留空表示不修改）」、预览「修改前 ¥X → 修改后 ¥Y」、提交按钮「提交修改」保持既有中文文案。
- ID set negative：非法输入不得进入 PUT；未变化/清空字段不得进入 PUT；页面文本不得出现 `NaN`（非法输入时预览显示 `—`）。
- language：错误提示中文「请输入不小于 0 的金额（最多两位小数）」，无英文组件默认校验文案。
- derived values：金额元/分换算只经 `utils/money.js`（`toYuan`/`formatCents`）与 `utils/orderAmountEdit.js`（`validateAmountInput`/`buildAmountEditForm`）；应付预览仅用接口原值/输入值，不重算 `fee_detail`。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3822` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3822/R1-pc-amount-input-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3822/R2-unit-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3822/R3-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3822/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3822/pre-ready-3822.json` | `gate JSON（provenance.build / provenance.commit / provenance.dirty）` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3822.sh r1` | `docs/evidence/3822/R1-pc-amount-input-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_AMOUNT_INPUTS_NUMERIC=1` `PC_PREFILL_VALUES=1` `PC_REJECTS_NON_NUMERIC=1` `PC_REJECTS_NEGATIVE=1` `PC_INVALID_SUBMIT_BLOCKED=1` `PC_TWO_DECIMALS=1` `PC_PREVIEW_AND_PAYABLE=1` `PC_CHANGED_ONLY_PAYLOAD=1` `PC_SAVE_SUCCESS_REFRESH=1` `PC_PREFILL_REFRESHED=1` `PC_UNCHANGED_NO_MODIFY=1` `PC_CLEAR_KEEPS_UNMODIFIED=1` `PC_NO_JS_ERRORS=1` `PC_UI_EXIT=0` | 14 个 token 取断言列值 | 控件仍为文本输入或预填缺失；`abc`/`-5` 无即时错误或 PUT 仍发出；未改/清空字段进入 PUT；未改金额仍 PUT；页面 JS error；任一 token 反向 | dev |
| R2 | `bash scripts/verify-3822.sh r2` | `docs/evidence/3822/R2-unit-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；源码结构断言 + 纯函数断言（evidence_type: static）；`PC_UNIT_TEST_EXIT=0` `PC_UNIT_PREFILL=1` `PC_UNIT_VALIDATE=1` `PC_UNIT_BODY=1` `PC_UNIT_WIRING=1` `PC_UNIT_NEGATIVE_RED=1` `PC_REGRESSION_TESTS_EXIT=0` | 7 个 token 取断言列值 | 纯函数允许负数/字母/超两位小数；预填或仅变化字段逻辑缺失；页面回退 `Input` 或删即时校验；既有 #3516/#3515/#3759/#3746 回归失败；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3822.sh r3` | `docs/evidence/3822/R3-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_ERRORS=0` `R3_ESLINT_NOUNDEF=0` `R3_ESLINT_EXIT=0` `R3_BUILD_EXIT=0` `R3_BUILD_INDEX=1` `R3_LINT_BUILD_EXIT=0` | 6 个 token 取断言列值 | ESLint 有 error/no-undef；`npm run build` 非 0 或 `dist/index.html` 缺失；任一 token 反向 | dev |
| R4 | `bash scripts/verify-3822.sh r4` | `docs/evidence/3822/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_NUMERIC_INPUT=1` `DOC_UI_PREFILL=1` `DOC_UI_INVALID_MESSAGE=1` `DOC_UI_UNCHANGED_SEMANTICS=1` `R4_DOC_AUDIT_EXIT=0` | 5 个 token 取断言列值 | ui.md 缺 `#3822` 新契约（`InputNumber`/预填/中文错误/不修改语义）；任一 token 反向 | dev |

## Core Update

[Core Update Required] —— 同步核心文档 `docs/spec/ui/ui.md` §3.33.1「编辑弹窗」契约。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | §3.33.1 写「租金（元，2 位小数字符串 → 分，整数分校验）/ 押金（元）/ 物流费（元）3 个输入框（留空=不改）」 | 将「编辑弹窗」条目改为 `#3822` 契约：① 3 个金额输入均用 antd `InputNumber`（数字输入，`min=0`、`step=0.01`、`precision=2`，最多两位小数；不接受字母/汉字/负数，非法输入即时显示中文提示「请输入不小于 0 的金额（最多两位小数）」并阻止提交）；② 打开弹窗预填当前订单原值（租金取 `pricing_breakdown.total_amount ?? monthly_rent`、押金 `deposit`、物流费 `shipping_fee`，分→元）；③ 保留各字段「修改前 → 修改后」与应付预览（总应付=租金+押金+物流费，不重算服务端 `fee_detail`）；④ 留空或保持预填原值均视为「不修改」，提交仅携带实际发生变化的金额字段，全部未变化时提示「请至少填写一项要修改的金额」并阻止提交；原因分类/必填（≤200 字）/提交按钮「提交修改」/幂等与日志口径保持不变 | 核心 UI 规格必须与 PC 可观察行为一致，避免弹窗输入类型与预填语义再次漂移 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 金额弹窗现状 | `frontend-pc/src/pages/OrderDetail.jsx:183,254-334,815-875` | 读源码：3 个 `Input` 文本控件、空初始值、placeholder 展示原值、提交「非空即发送」 |
| 单位转换契约 | `frontend-pc/src/utils/money.js:1-26`（`toYuan` / `formatCents` / `yuanToCents`） | 读源码：元/分转换必须走该模块，页面已 import `formatCents` |
| 原值来源 | `frontend-pc/src/pages/OrderDetail.jsx:254-256`：租金=`pricing_breakdown.total_amount ?? monthly_rent`，押金=`deposit`，物流费=`shipping_fee` | 读源码；与 #3516 计划/后端 before 口径一致 |
| 后端请求契约 | `backend/handlers/order_amount_3516.go:44-50,106-107,244-271`；`docs/spec/api/api.md:4160-4163` | 读源码/规格：3 个 `*int64` 金额字段可选（缺省=不改），至少一项；无变化 40002；`0 ≤ v ≤ 100000000000` 分；`reason_text` 必填 ≤200；`request_id` 1..64 |
| 核心 UI 规格 | `docs/spec/ui/ui.md:4731-4737` | 读文档：当前「3 个输入框（留空=不改）」，需 Core Update |
| 既有测试与证据先例 | `frontend-pc/tests/orderAmountEdit-3516.test.mjs:13-37`；`scripts/verify-3746-ui.mjs`；`scripts/verify-3781-ui.mjs`；`scripts/verify-3781.sh` | 读源码：PC 无 jsdom；真实 DOM 用 esbuild + headless Chromium；runner 遵循 #3046（`verify_lib_*` + contract tokens 对账） |
| 权限位 | `frontend-pc/src/config/menuPermissions.js`（`ORDER_AMOUNT_EDIT_PERMISSION={cusPermCodes:['order:amount_edit']}`，`hasPermissionBit` 支持 bit≥31）；`frontend-pc/tests/orderAmountEdit-3516.test.mjs:40-46` | 读源码/测试：测试夹具需 `permission_mapping={"order:amount_edit":32}` 与 `user_cus_perm=4294967296` |

**差异核对与损坏输入拒绝**

- 预填后「不改」必须不发送金额字段：若 PUT 仍携带未变化/被清空字段 → R1 `PC_CHANGED_ONLY_PAYLOAD` / `PC_CLEAR_KEEPS_UNMODIFIED` 判红；
- 非法输入（字母/汉字/负数/超两位小数/超上限）必须即时提示并阻断 PUT：无提示或仍发出 → R1 `PC_REJECTS_NON_NUMERIC`/`PC_REJECTS_NEGATIVE`/`PC_INVALID_SUBMIT_BLOCKED` 判红；
- 控件若回退为普通文本 `Input` 或仅靠 placeholder 展示原值 → R1 `PC_AMOUNT_INPUTS_NUMERIC`/`PC_PREFILL_VALUES` 判红；
- 若改动后端字段名/新增端点/修改 `docs/spec/api/api.md` → 超出 Out of Scope，审计 REJECT；
- 若 Chromium 缺失导致 r1 exit 2 或脚本跳过 → 基础设施失败，不得降级 PASS。

**工具预检**

- analyze 只读（`gh`/`git`/`grep`/`sed`/`selector`/`plan-lint`），未运行 Node/vitest/eslint/build/全量 pre-ready，未创建 worktree；
- 盲区：headless Chromium DOM 验证控件属性/值/错误文本/预览/PUT 请求体/无 JS error，但不验证真实像素布局或人工点击手感；ESLint 忽略 `*.test.*`，测试由 `node --test` 执行；`frontend-pc` 无 jsdom/vitest，UI 行为证据由 R1 真实 DOM 承担；
- 执行顺序：先更新 `docs/spec/ui/ui.md`（Core Update）→ 新增 `frontend-pc/src/utils/orderAmountEdit.js` → 修改 `frontend-pc/src/pages/OrderDetail.jsx` → 新增 `frontend-pc/tests/orderAmountEdit-3822.test.mjs` → 新增 `scripts/verify-3822-ui.mjs` 与 `scripts/verify-3822.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3822.sh all` → 生成 `docs/evidence/3822/plan.md`/`evidence.json`/`pre-ready-3822.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 数字输入与校验语义：3 个金额控件使用 antd `InputNumber`（`min=0`、`max=1000000000`、`step=0.01`、`precision=2`）；非法字符/负数即时显示中文错误「请输入不小于 0 的金额（最多两位小数）」并阻止提交；错误文案与校验判定单一来源 `orderAmountEdit.js` | Architect（Issue 要求 + 后端 `0..1e11` 分契约） | 已锁定：D1/D2 纯函数 + R1/R2 断言 | 无 |
| D2 预填语义：打开弹窗预填当前原值（租金=`pricing_breakdown.total_amount ?? monthly_rent`、押金=`deposit`、物流费=`shipping_fee`，`toYuan` 转换）；修改后实时刷新「修改前 → 修改后」与应付预览；成功后重开预填最新订单原值 | Architect（Issue 要求 + F2/F4） | 已锁定：R1 `PC_PREFILL_VALUES` / `PC_PREVIEW_AND_PAYABLE` / `PC_PREFILL_REFRESHED` | 无 |
| D3 「不修改」语义：留空（清空）或保持预填原值均视为不修改；提交仅携带实际变化的金额字段（`monthly_rent_cents`/`deposit_cents`/`shipping_fee_cents`）；全部未变化时沿用既有「请至少填写一项要修改的金额」提示并阻止提交；API 端点/字段/成功判定/`request_id` 幂等不变 | Architect（Issue 要求 + 后端指针字段契约） | 已锁定：R1 `PC_CHANGED_ONLY_PAYLOAD` / `PC_CLEAR_KEEPS_UNMODIFIED` / `PC_UNCHANGED_NO_MODIFY`；R2 body 纯函数断言 | 无 |
| D4 Core 文档同步：`docs/spec/ui/ui.md` §3.33.1 更新为 #3822 新契约（`[Core Update Required]`）；不改 `docs/spec/api/api.md`（API 不变） | Architect（core-doc-check 只读核对） | 已锁定：R4 `DOC_UI_*` 断言 | 无 |
| D5 证据类型边界：PC 无 jsdom/vitest，R1 用真实 headless Chromium DOM 承担 UI 行为；R2/R3/R4 为 `node --test`、ESLint/build、文档/grep 静态证据，不声称 UI 行为，适用 Owner static exemption | Architect（沿用 #3516/#3746/#3781 先例） | 已锁定：Evidence Types 标注 + 本行记录豁免 | 无 |
| D6 未知标签登记：`WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` 为性质/流程标签；selector 返回 5 模块（baseline 3 + `api-path-check` + `contract-check`）；`checks_applied` 按此写入；未选模块不打开 | Architect | 已登记；无未知业务标签阻塞 | 无 |

## Out of Scope

- 不修改后端任何代码/字段/模型/路由/校验/错误码（`PUT /api/orders/:id/amounts` 与 `order_amount_3516.go` 保持不变）。
- 不修改移动端 `frontend-mobile/**`（H5/weapp）；不修改 `docs/cases/h5-weapp-differences.md`（仅 PC 平台管理端弹窗）。
- 不修改 `docs/spec/api/api.md`（API 契约不变）；不修改其他核心文档；不改数据库/迁移。
- 不修改 `OrderDetail.jsx` 中除「修改金额」弹窗及其纯函数校验外的其它区块（权限可见条件、日志明细、结算展示、agreement 等保持不变）；不修改 `frontend-pc/src/utils/money.js`。
- 不新增端点/依赖/测试框架；不运行全量 `npm run smoke` / 全量 Go gate / 全量 pre-ready（analyze 只读；行级证据只跑定向测试、ESLint、fresh 构建与 DOM 脚本）。

### Workload

- Size: S
- Basis: 3 个产品/文档文件（`OrderDetail.jsx`、新增 `orderAmountEdit.js`、`ui.md` 单条目）+ 1 个新测试文件 + 2 个证据脚本（`verify-3822-ui.mjs` / `verify-3822.sh`）+ 4 行证据产物 + 持久 gate；纯 PC 前端弹窗局部改动，无后端/迁移/新端点/外部依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-pc/src/pages/OrderDetail.jsx`
- `frontend-pc/src/utils/orderAmountEdit.js`

文档：

- `docs/spec/ui/ui.md`

测试与证据 runner：

- `frontend-pc/tests/orderAmountEdit-3822.test.mjs`
- `frontend-pc/tests/orderAmountEdit-3516.test.mjs`
- `frontend-pc/tests/orderDetail-3515.test.mjs`
- `frontend-pc/tests/orderDetail-3759.test.mjs`
- `frontend-pc/tests/settlementPresentation-3746.test.mjs`
- `scripts/verify-3822-ui.mjs`
- `scripts/verify-3822.sh`

证据产物：

- `docs/evidence/3822/plan.md`
- `docs/evidence/3822/R1-pc-amount-input-dom.txt`
- `docs/evidence/3822/R2-unit-regression.txt`
- `docs/evidence/3822/R3-lint-build.txt`
- `docs/evidence/3822/R4-docs.txt`
- `docs/evidence/3822/evidence.json`
- `docs/evidence/3822/pre-ready-3822.json`

*Model: DeepSeek V4.1 Flash 1214*

