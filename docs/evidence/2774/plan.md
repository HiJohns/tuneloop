## Accepted Plan — #2774 Checkout 便捷建档静默吞错：地址必填前置校验 + 保存失败按错误码分流（H5/weapp 双副本 + AddressManager）

### 0. 结论与范围

**缺陷（#2765 的 follow-up，代码已核对）**

`frontend-mobile` 下单页「使用新地址 + 勾选『设置为我的收货地址』」时，地址保存失败被静默吞掉：

| 位置 | 现状 |
|------|------|
| `frontend-mobile/src/pages/Checkout.jsx:363-368`（单件）/ `:998-1003`（批量） | `await addressesApi.create(newAddress)` 包在 `try/catch` 内，catch 只有 `console.error('save address failed', e)` → 用户勾了「保存地址」但**没有保存、也没有任何提示** |
| `frontend-mobile/src/pages-weapp/Checkout.jsx:301-307`（单件）/ `:977-983`（批量） | 同上（weapp 副本，**同一缺陷**） |
| `frontend-mobile/src/pages/Checkout.jsx:354-357` / `:990-993`（及 weapp `:275-278` / `:955-958`） | 提交前只校验 `recipient_name`；`phone`/`province`/`city`/`detail` 未校验 → 空省/市也能提交，随后被后端 #2765 的 `40002` 拒绝并吞掉 |
| `frontend-mobile/src/components/AddressManager.jsx:43-46` | 保存前只校验收货人/手机号（+ 邮编格式），未校验省/市/详细地址 → 直接吃后端 `40002` |

后端（#2765 已合并）对 `POST /api/user/addresses` 的必填集合是 **recipient_name / phone / province / city / detail**，`district` 有意排除（直辖市/特别行政区无区级，D2），空值返回 `400 / 40002` + `参数不合法：<字段>不能为空`；重复地址返回 `409 / 40900`。

**本单做法（一个共享纯模块 + 三处接线）**

1. 新增 `frontend-mobile/src/utils/addressFlow.mjs`（**唯一出口**）：
   - `addressValidationMessage(address)`：与后端 `addressRequiredFields` **同序同集合**（district 可选），返回 `''` 或 `请填写<字段>`；
   - `saveCheckoutAddress({ address, createAddress })`：调 `addressesApi.create`，**按错误码分流**——`40002` → `blocked=true`（地址不合法，必须先改）；其它（`40900` 重复 / 网络 / 5xx）→ `blocked=false`（提示但不阻断下单，避免「同一地址重复保存」把下单卡死）。
2. 下单页（H5 + weapp 共 4 个调用点）：提交前用 `addressValidationMessage` 拦不合规地址；保存失败时 `dialog.alert` 显示**用户可读中文**，`blocked` 时中止本次提交并恢复按钮（`setSubmitting(false)`）。
3. `AddressManager` 保存前复用同一校验（补省/市/详细地址）。
4. 文档：`docs/spec/ui/ui.md` §2.22（下单页双副本）与 §2.23.1（收货地址管理）补齐校验与失败分流口径。

**明确不做**：不改后端（`40002/40900` 契约已由 #2765 锁定）、不改 `Register`/`ProfileComplete`（#2765 D7 + 本 follow-up 未列入）、不做两副本合并重构（另立 Issue）、不改 `list/update/setDefault/delete` 的行为。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 后端必填契约 | `backend/handlers/user_address.go:80-118`：`addressRequiredFields` 顺序 = `recipient_name → phone → province → city → detail`，`district` 不在集合内；`addressValidationMessage` 只报第一个缺失字段 |
| 错误码 | `CreateAddress`：必填缺失 → `400 / 40002`；重复地址 → `409 / 40900`（`where user_id+recipient_name+phone+detail`） |
| 前端请求层 | `services/api.js:448-508`：非 2xx 抛 `Error`，`message` 已由 `resolveErrorMessage` 解析为中文，`code` 挂在 `err.code` 上（因此页面直接读 `e.code`/`e.message` 即可，无需二次解析） |
| 页面结构 | H5 `pages/Checkout.jsx`（`SingleCheckout` + `BatchCheckout`，原生 `input/select`）；weapp `pages-weapp/Checkout.jsx`（同名两组件，Taro `Input/Picker`，读 `e.detail.value`）；两副本**独立实现**（ui.md §2.22 明确「双副本同步」） |
| 地址表单可见条件 | `addresses.length === 0 || useNewAddress`（H5 `:707`、weapp `:1181`）→ smoke 夹具可用「地址列表为空」直接露出表单 |
| dialog 观测方式 | H5 未挂 `DialogHost` 时 `dialog.alert` → `window.alert`（`src/platform/browser.js:117-132`）→ 测试可用 `vi.spyOn(window, 'alert')` 断言文案 |
| 测试基建 | `frontend-mobile` 有 vitest + jsdom + `@testing-library/react`（`npm run smoke`，`vitest.config.js` include `scripts/page-smoke/**/*.test.jsx`）+ Node 内置测试运行器（`src/**/*.test.mjs`）；`taro-shim.js` 把 `Picker→select`、`Input→input` |
| 损坏输入拒绝 | weapp 副本的 `e.detail.value` 在 jsdom 下不可靠（React 合成事件不代理 `detail`）→ **不对 weapp 做输入交互断言**，只用「共享模块运行时用例 + 静态接线断言 + 全量 smoke 渲染」三层覆盖（D5） |
| 重命令 | `npm run smoke` / `npm run build:h5` / `npm run build:weapp` 经 `scripts/heavy-run.sh`（host 锁，#2651）；`node --test` / `npx eslint` 为轻命令；Node 必须 v22（Taro v4），PATH 前置 `$HOME/.nvm/versions/node/v22.22.3/bin` |
| 前置基线 | `/work` 开始先跑一次 `npm run smoke` 基线（经 heavy-run）；基线非 0 → 走 `root_cause: baseline_broken` 上报，**不得**把旧红当新绿 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `frontend-mobile/src/pages/Checkout.jsx:363-368` / `pages-weapp/Checkout.jsx:301-307`（及批量两处） | 保存地址失败 → `console.error` 后继续下单（静默） | 失败 → 中文提示；`40002` 中止提交，其它错误提示后继续 | 静默失败等于「保存地址」承诺未兑现（本 follow-up 的核心） |
| `checkout` 提交前校验（4 处 `recipient_name` only） | 只要求收货人 | 5 字段同后端契约（district 可选） | 前端先拦，避免必然失败的保存 |
| `AddressManager.jsx:43-46` | 只校验收货人/手机号 | 5 字段同口径（保留邮编 6 位格式校验） | 同源收口，避免两套必填规则 |
| 既有用例 `tests/dialog-copy-2416.test.mjs`、`scripts/page-smoke/*` | 不涉及地址保存失败分支 | 保持通过（新增用例独立文件） | 无既有断言需要翻转 |

**合计翻转：0 处既有测试断言**（缺陷行为本身无测试固化，属覆盖缺口）；新增 2 个测试文件。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.22「移动端下单/归还物流费提醒」（含 Checkout 双副本说明段） | 未覆盖「使用新地址 / 保存地址」的必填校验与保存失败处理（**空白**，不是相反口径） | 新增「收货地址提交与保存（#2774）」条目：① 提交前必填集合 `recipient_name/phone/province/city/detail`（`district` 可选，直辖市合法）；② 保存失败分流：`40002` → 中文提示 + 中止提交；其它（重复 `40900`/网络/5xx）→ 中文提示 + 继续下单；③ 两副本（`pages/Checkout.jsx` / `pages-weapp/Checkout.jsx`）同口径，判断逻辑唯一实现 `utils/addressFlow.mjs` | ui.md 是核心文档，用户可见交互口径变更必须同步 |
| `docs/spec/ui/ui.md` §2.23.1「个人资料 · 收货地址管理（#2022）」 | 只写「收货人、电话、省市区、详细地址、邮编（6 位校验）」字段清单，未写必填校验 | 补「保存前必填校验：收货人/手机号/省/市/详细地址（区可选），缺失即本地拦截并提示；校验实现复用 `utils/addressFlow.mjs`」 | 同源收口，避免 AddressManager 与 Checkout 两套规则 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 共享纯模块 `frontend-mobile/src/utils/addressFlow.mjs`（新增）

```js
// #2774：下单页/地址管理的地址必填与保存失败分流（唯一出口）。
// 必填集合与顺序 = 后端 #2765 addressRequiredFields（district 有意排除）。
export const ADDRESS_REQUIRED_FIELDS = [
  { key: 'recipient_name', label: '收货人' },
  { key: 'phone', label: '手机号' },
  { key: 'province', label: '省份' },
  { key: 'city', label: '城市' },
  { key: 'detail', label: '详细地址' },
]
export function firstBlankAddressField(address)         // '' | key（trim 后判定）
export function addressValidationMessage(address)       // '' | `请填写${label}`
export async function saveCheckoutAddress({ address, createAddress })
// → { blocked: boolean, message: string, created: boolean }
//   createAddress 抛错时：code === 40002 → blocked=true（其余 false）；
//   message = err.message（请求层已解析中文）|| '收货地址保存失败，请稍后重试'
```

- 不依赖平台层/React/i18n，可直接 `node --test`。
- **验证**：R1。

### 3.2 H5 `frontend-mobile/src/pages/Checkout.jsx`（单件 `:343-408`、批量 `:981-1040`）

1. 提交前校验（替换 `:354-357` / `:990-993` 的 `recipient_name` 单字段判断）：
   ```js
   if (useNewAddress) {
     const invalid = addressValidationMessage(newAddress)
     if (invalid) { dialog.alert(invalid); return }
   }
   ```
2. 保存分支（替换 `:363-368` / `:998-1003`）：
   ```js
   if (useNewAddress && saveAddress) {
     const saved = await saveCheckoutAddress({ address: newAddress, createAddress: addressesApi.create })
     if (saved.message) dialog.alert(saved.message)
     if (saved.blocked) { setSubmitting(false); return }   // 40002：先改地址，恢复按钮
   }
   ```
   - **陷阱**：该函数末尾才是 `setSubmitting(false)`，提前 `return` 必须先手动复位，否则按钮永久「处理中...」。
- **验证**：R2（真实渲染 + 交互）。

### 3.3 weapp `frontend-mobile/src/pages-weapp/Checkout.jsx`（单件 `:275-311`、批量 `:955-987`）

同一改法（该副本无 `getInputValue`，只读地址对象，不受影响）。**验证**：R3（静态接线）+ R4（全量 smoke 渲染不崩）。

### 3.4 `frontend-mobile/src/components/AddressManager.jsx`（`:43-46`）

```js
const invalid = addressValidationMessage(form)
if (invalid) { dialog.alert(invalid); return }
```
保留既有「邮编 6 位」格式校验（顺序：必填 → 邮编格式）。**验证**：R3（静态结构断言）。

### 3.5 测试与证据

- `frontend-mobile/src/utils/addressFlow.test.mjs`（`node --test`，打印大写 token）：R1。
- `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`（vitest + jsdom + `fireEvent`）：
  1. 地址列表为空 → 填收货人/手机号，省/市/详细地址留空 → 点「提交订单」→ `window.alert` 收到「请填写省份」，且**没有** `POST /user/orders`；
  2. 填全地址 + 勾「设置为我的收货地址」+ `POST /user/addresses` 返回 `40002` → 提示中文，且**没有** `POST /user/orders`，按钮回到可点（`提交订单` 文案回来）；
  3. 同上但返回 `409/40900`（重复地址）→ 提示中文，且**有** `POST /user/orders`（继续下单）；
  4. 取消勾选「设置为我的收货地址」→ **没有** `POST /user/addresses`，且**有** `POST /user/orders`。
- `scripts/verify-2774.sh`（模式 `r1|r2|r3|r4|r5|r6`）：产物落 `docs/evidence/2774/`，首行 provenance，末行 `# RESULT=PASS|FAIL`；只打印 `TOKEN=VALUE` 与 `--- PASS/FAIL`（P20）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 必填与失败分流语义（唯一出口） | `frontend-mobile/src/utils/addressFlow.mjs`、`frontend-mobile/src/utils/addressFlow.test.mjs` | `bash scripts/verify-2774.sh r1` | 9 组必填输入（含空白串 / 直辖市 district 空）+ 4 组保存结果（成功 / 40002 / 40900 / 网络错误） | H5 + weapp 共用纯模块（Node 运行时） | `VALID_MISSING_RECIPIENT=recipient_name`、`VALID_MISSING_PHONE=phone`、`VALID_MISSING_PROVINCE=province`、`VALID_MISSING_CITY=city`、`VALID_MISSING_DETAIL=detail`、`VALID_TRIM_WHITESPACE=1`、`VALID_DISTRICT_OPTIONAL=1`、`VALID_COMPLETE=1`、`SAVE_OK=1`、`SAVE_40002_BLOCK=1`、`SAVE_409_CONTINUE=1`、`SAVE_NETWORK_CONTINUE=1`、`SAVE_FALLBACK_MESSAGE=1`、`NODE_TEST_EXIT=0` | R1 |
| R2 H5 下单页真实渲染 + 交互（4 场景） | `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`、`frontend-mobile/src/pages/Checkout.jsx` | `bash scripts/verify-2774.sh r2` | jsdom + `fireEvent`：`/checkout?id=inst-1`，地址列表为空 → 新地址表单 | H5（真实渲染） | `H5_PREVALIDATE_MSG=请填写省份`、`H5_PREVALIDATE_NO_ORDER=1`、`H5_40002_ALERT_CJK=1`、`H5_40002_NO_ORDER=1`、`H5_409_ALERT_CJK=1`、`H5_409_CONTINUE_ORDER=1`、`H5_SAVE_UNCHECKED_NO_POST=1`、`H5_SUBMIT_RECOVERED=1`、`H5_CASES=4`、`SMOKE_TARGET_EXIT=0` | R2 |
| R3 weapp 副本 + AddressManager 接线（无吞错、单一实现） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/components/AddressManager.jsx` | `bash scripts/verify-2774.sh r3` | 修后源码只读扫描 | weapp 副本 + 地址管理组件（源码结构断言，`evidence_type: static`） | `H5_WIRING_IMPORT=1`、`WEAPP_WIRING_IMPORT=1`、`WEAPP_SITES=2`、`NO_SWALLOWED_SAVE=0`、`ADDR_MANAGER_VALIDATES=1`、`ADDR_MANAGER_DUP_RULES=0` | R3 |
| R4 全量页面渲染冒烟（H5 + weapp 所有关键页） | `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`（全量 smoke 套件入口由 `npm run smoke` 发现） | `bash scripts/verify-2774.sh r4` | `npm run smoke`（含新增用例），Node v22 | H5 + weapp | `SMOKE_FULL_EXIT=0`、`SMOKE_FAIL=0`；输出含 H5 `/checkout` 与 weapp `pages-weapp/checkout` 的 render 通过行（`✓ … renders without fatal errors`） | R4 |
| R5 静态检查与双端构建 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/components/AddressManager.jsx`、`frontend-mobile/src/utils/addressFlow.mjs` | `bash scripts/verify-2774.sh r5` | 修后工作树（重命令经 `scripts/heavy-run.sh`） | H5 + weapp 构建产物 | `ESLINT_EXIT=0`、`H5_BUILD_EXIT=0`、`WEAPP_BUILD_EXIT=0` | R5 |
| R6 核心文档口径 | `docs/spec/ui/ui.md` | `bash scripts/verify-2774.sh r6` | 修后文档 | 文档 | `UI_CHECKOUT_ADDR_SAVE=1`、`UI_ADDR_MANAGER_VALIDATION=1`、`UI_DUAL_COPY_NOTE=1`、`DOCS_EXIT=0` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 必填：`{recipient_name:'张三',phone:'13800000000',province:'北京市',city:'北京市',district:'',detail:'某路1号'}`（直辖市，district 空）；逐字段置空 / 置 `'   '`；保存：`createAddress` 抛 `{code:40002}` / `{code:40900}` / `TypeError` / 正常返回 | `addressValidationMessage` / `saveCheckoutAddress`（两副本共用） | `docs/evidence/2774/R1-address-flow.txt` | 首行 provenance；13 个 token 全为期望值；`VALID_DISTRICT_OPTIONAL=1` 的输入就是直辖市夹具；`SAVE_40002_BLOCK` 与 `SAVE_409_CONTINUE` 必须互斥成立 | `district` 被当成必填（`VALID_DISTRICT_OPTIONAL` 不成立）；40002 不阻断（`SAVE_40002_BLOCK` 不成立）；409 阻断下单（`SAVE_409_CONTINUE` 不成立）；空白串绕过（`VALID_TRIM_WHITESPACE` 不成立）→ FAIL |
| R2 | 路由 `/checkout?id=inst-1`；`GET /user/addresses` → `{list:[]}`；`POST /user/addresses` 按场景返回 20000/40002/409；记录所有 `fetch` 调用与 `window.alert` 文案 | H5 `SingleCheckout.handleSubmit`（真实点击「提交订单」） | `docs/evidence/2774/R2-h5-interaction.txt` | 4 场景 token 全为期望值；`H5_PREVALIDATE_MSG` 逐字为「请填写省份」；`POST /user/orders` 计数在场景 1/2 为 0、场景 3/4 为 1；场景 2 结束后按钮文案回到「提交订单」（`H5_SUBMIT_RECOVERED=1`） | 空省份仍发出下单请求；40002 后仍下单；409 阻断下单；取消勾选仍 POST 地址；提交后按钮卡在「处理中...」→ FAIL |
| R3 | 修后 `pages/Checkout.jsx`、`pages-weapp/Checkout.jsx`、`components/AddressManager.jsx` 源码 | `bash scripts/verify-2774.sh r3`（静态结构断言，`evidence_type: static`） | `docs/evidence/2774/R3-wiring.txt` | 两个 Checkout 副本各 2 处调用 `saveCheckoutAddress`（`WEAPP_SITES=2`）、`addressValidationMessage` 被 3 个文件 import；`NO_SWALLOWED_SAVE=0` 指「`console.error('save address failed'` 命中数 = 0」；AddressManager 使用共享校验且无第二套必填字面量 | 任一副本仍保留 `console.error('save address failed'`；AddressManager 自写一套必填判断；weapp 副本漏改 → FAIL |
| R4 | 全量 page-smoke 套件（既有 30+ 用例 + 本单新增 1 个文件） | `npm run smoke` | `docs/evidence/2774/R4-smoke-full.txt` | `SMOKE_FULL_EXIT=0`、`SMOKE_FAIL=0`；输出含 H5 `/checkout` 与 weapp `pages-weapp/checkout` 两条渲染通过行 | 任一页面渲染 TypeError/ReferenceError、或本单新用例失败 → FAIL |
| R5 | 修后干净工作树；Node v22；`frontend-mobile/node_modules` 就绪（缺失则 `npm ci`，经 heavy-run） | `bash scripts/verify-2774.sh r5` | `docs/evidence/2774/R5-build.txt` | `ESLINT_EXIT=0`（4 个改动文件）、`H5_BUILD_EXIT=0`（`npm run build:h5`）、`WEAPP_BUILD_EXIT=0`（`npm run build:weapp`） | ESLint 报 error、任一构建非 0 → FAIL |
| R6 | 修后文档 | `bash scripts/verify-2774.sh r6`（文档 token） | `docs/evidence/2774/R6-docs.txt` | `UI_CHECKOUT_ADDR_SAVE=1`（§2.22 含必填 + 40002/其它分流）、`UI_ADDR_MANAGER_VALIDATION=1`（§2.23.1 含必填校验）、`UI_DUAL_COPY_NOTE=1`（写明两副本同口径 + 唯一实现） | 文档仍无该行为描述、或只写一个副本 → FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位> # dirty=false`；`commit` = 本单 `fix(issue-2774)` 提交；`evidence.json` 三者逐字一致（P14）。
- **title/section order**：`R1` 段序 `VALID_*` → `SAVE_*` → `NODE_TEST_EXIT` → `R1_OK`；`R2` 段序 4 个场景块 → `SMOKE_TARGET_EXIT` → `R2_OK`。
- **row count**：`R2` 的 `H5_*` token 行数 = 10。
- **ID set**：`R2` 场景 2/3 的 alert 文案必须含 CJK 且非 `Request failed`（拒绝 ASCII 兜底）。
- **language**：token 名全大写英文；文案行必须含 CJK；禁止把 `console.error` 输出当作证据。
- **derived values**：`POST /user/orders` 计数来自测试内 fetch 记录，不由断言文本推断。
- **negative**：见 G0 各行 negative 列；每条以 token 形式固定。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 勾「保存地址」但地址没保存且无提示 | 新地址缺省/市 | 保存调用包在 try/catch，catch 只 `console.error` | 无「保存失败」用例 | weapp 副本同一段 | 页面接线（共享模块） | 修前 `NO_SWALLOWED_SAVE` 命中 4 处；修后 0 | R3 静态守卫常驻 |
| 空省份也能提交 → 必然 40002 | 只校验收货人 | 前端必填集合与后端不一致 | 无「缺字段提交」用例 | 批量/单件、H5/weapp | 共享必填谓词 | `H5_PREVALIDATE_NO_ORDER=1` | R1/R2 常驻 |
| 40002 被当成普通失败继续下单 | 后端拒绝 | 未按错误码分流 | 无 code 分流用例 | 两副本 | `saveCheckoutAddress` | `SAVE_40002_BLOCK=1` | R1/R2 |
| 重复地址（409）把下单卡死 | 用户重试同一地址 | 若一律阻断则过度 | 无 409 用例 | 两副本 | 分流为「提示但继续」 | `SAVE_409_CONTINUE=1` | R1/R2 |
| weapp 副本漏改 | 只改 H5 | 双副本独立实现 | 无 weapp 接线断言 | `pages-weapp/Checkout.jsx` | 静态接线断言 | `WEAPP_SITES=2` | R3 |
| 提交后按钮永久「处理中...」 | 提前 return 未复位 | `setSubmitting(false)` 在函数末尾 | 无按钮态断言 | 单件/批量 | 页面接线 | `H5_SUBMIT_RECOVERED=1` | R2 |
| AddressManager 与 Checkout 规则漂移 | 各写一套必填 | 无共享谓词 | 无跨组件一致性断言 | `AddressManager.jsx` | 共享模块 | `ADDR_MANAGER_DUP_RULES=0` | R3 |
| 直辖市被误判缺区 | 省/市有、district 空 | 若把 district 纳入必填 | 无直辖市夹具 | 全端地址表单 | 必填集合排除 district | `VALID_DISTRICT_OPTIONAL=1` | R1 |
| 网络失败也阻断下单 | 保存接口超时 | 若一律阻断 | 无网络错误用例 | 两副本 | 分流为「提示但继续」 | `SAVE_NETWORK_CONTINUE=1` | R1 |
| 地址列表为空时表单不出现（回归） | 新用户首次下单 | 表单条件依赖 `addresses.length===0` | smoke 夹具默认有地址 | 单件/批量 | 不动该条件（回归断言） | `SMOKE_FULL_EXIT=0` | R4 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 必填集合 = `recipient_name/phone/province/city/detail`（`district` 可选），与后端 `addressRequiredFields` 同序同集合 | Architect | 本计划接受即锁定 | 若把 `district` 纳入必填，直辖市/港澳台合法地址会被前端拦死 → R1 直辖市夹具判红，回 Architect |
| D2 保存失败**按错误码分流**：`40002` → 提示 + 中止提交；其它（`40900` 重复 / 网络 / 5xx）→ 提示 + 继续下单 | Architect | 本计划接受即锁定 | 一律阻断会让「重复地址」把下单永久卡死；一律继续则本缺陷未修 |
| D3 判断逻辑唯一实现 = `utils/addressFlow.mjs`；两副本与 AddressManager 只消费，禁止各写一套 | Architect | 本计划接受即锁定 | 三处各写一套 → R3 的 `ADDR_MANAGER_DUP_RULES` / 接线断言判红 |
| D4 不改后端、不改 `Register`/`ProfileComplete`、不合并两副本 | Architect | 本计划接受即锁定 | 后端契约已由 #2765 锁定；副本合并属重构，另立 Issue |
| D5 weapp 副本的证据形态 = 共享模块运行时用例（R1）+ 静态接线（R3）+ 全量 smoke 渲染（R4）—— **Owner 豁免（UI static exemption）**：jsdom 下 Taro `Picker/Input` 的 `e.detail.value` 无法由 React 合成事件注入，交互断言只在 H5 副本做 | Architect + Owner | 本计划接受即锁定 | 若要 weapp 交互级断言，需引入 Taro 真机/小程序自动化（超出本单基建） |
| D6 静默 `console.error` 一律不得作为错误处理的终点（本单 4 处清零），日志可保留在 `catch` 内但必须先给用户可读反馈 | Architect | 本计划接受即锁定 | 保留纯 `console.error` 分支 → R3 的 `NO_SWALLOWED_SAVE` 非 0 |
| D7 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单只跑定向 vitest + node --test + 全量 smoke + 双端构建 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若 #2450 关闭/换波，`/work` 必须重新绑定后再跑 gate |
| D8 不重生成 `docs/ops/i18n-inventory.*`：新文案走 `t()`（缺失回退原串），清单重生成属周期性机械任务 | Architect | 本计划接受即锁定 | 若审计要求清单同步，另立 mechanical 任务（不夹带进本单） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2774 --summary-file tmp/pre-ready-2774-summary.md --changed-files tmp/pre-ready-2774-changed.txt --evidence-file docs/evidence/2774/evidence.json --report docs/evidence/2774/pre-ready-2774.json`
- 行级验证：`bash scripts/verify-2774.sh r1 r2 r3 r4 r5 r6`。
- 全量后端 `go test ./...` 与全量前端构建由 develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）；本单前端双端构建仍在本地跑（R5）。
- 部署侧：合入后需在预生产用真机（H5 + 小程序）各走一次「新地址 + 勾保存 + 故意留空省份」与「新地址 + 重复地址」两条路径，回评 UI 提示与下单结果（AI 无真机/微信后台能力）。

## Out of Scope

- **两副本合并重构**（`pages/Checkout.jsx` 与 `pages-weapp/Checkout.jsx` 收敛为共享实现）：超出本缺陷，另立 Issue。
- `Register.jsx` / `ProfileComplete.jsx` 的地址字段校验与错误展示（#2765 D7 排除，本 follow-up 未列入）。
- 后端地址契约（必填集合、`40002/40900` 文案、`PUT` 全字段覆盖语义）：已由 #2765 锁定，不改。
- `AddressManager` 的 `list/setDefault/delete` 的 `catch {}` 静默（读/非关键操作）：本单只收口保存路径。
- `docs/ops/i18n-inventory.*` 重生成（D8）。
- 历史脏地址清理与数据库约束（DDL / 数据改写属红线，ops 另立）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2774.sh r1` | `docs/evidence/2774/R1-address-flow.txt` | exit 0 且含 `VALID_MISSING_RECIPIENT=recipient_name`、`VALID_MISSING_PHONE=phone`、`VALID_MISSING_PROVINCE=province`、`VALID_MISSING_CITY=city`、`VALID_MISSING_DETAIL=detail`、`VALID_TRIM_WHITESPACE=1`、`VALID_DISTRICT_OPTIONAL=1`、`VALID_COMPLETE=1`、`SAVE_OK=1`、`SAVE_40002_BLOCK=1`、`SAVE_409_CONTINUE=1`、`SAVE_NETWORK_CONTINUE=1`、`SAVE_FALLBACK_MESSAGE=1`、`NODE_TEST_EXIT=0`、`R1_OK=1` | PASS（15 项 token 全为期望值） | district 变必填、40002 不阻断、409 阻断、空白串绕过、缺 `err.message` 时不兜底 → FAIL | dev |
| R2 | `bash scripts/verify-2774.sh r2` | `docs/evidence/2774/R2-h5-interaction.txt` | exit 0 且含 `H5_PREVALIDATE_MSG=请填写省份`、`H5_PREVALIDATE_NO_ORDER=1`、`H5_40002_ALERT_CJK=1`、`H5_40002_NO_ORDER=1`、`H5_409_ALERT_CJK=1`、`H5_409_CONTINUE_ORDER=1`、`H5_SAVE_UNCHECKED_NO_POST=1`、`H5_SUBMIT_RECOVERED=1`、`H5_CASES=4`、`SMOKE_TARGET_EXIT=0`、`R2_OK=1` | PASS（11 项 token 全为期望值） | 空省份仍下单、40002 后仍下单、409 阻断下单、取消勾选仍 POST 地址、按钮卡在处理中 → FAIL | dev |
| R3 | `bash scripts/verify-2774.sh r3` | `docs/evidence/2774/R3-wiring.txt` | exit 0 且含 `H5_WIRING_IMPORT=1`、`WEAPP_WIRING_IMPORT=1`、`WEAPP_SITES=2`、`NO_SWALLOWED_SAVE=0`、`ADDR_MANAGER_VALIDATES=1`、`ADDR_MANAGER_DUP_RULES=0`、`R3_OK=1` | PASS（7 项 token 全为期望值；`NO_SWALLOWED_SAVE=0` 表示命中数 0） | 任一副本仍 `console.error('save address failed'`、weapp 漏改、AddressManager 自写必填 → FAIL | dev |
| R4 | `bash scripts/verify-2774.sh r4` | `docs/evidence/2774/R4-smoke-full.txt` | exit 0 且含 `SMOKE_FULL_EXIT=0`、`SMOKE_FAIL=0`、`R4_OK=1`；输出含 H5 `/checkout` 与 weapp `pages-weapp/checkout` 通过行 | PASS（3 项 token 全为期望值） | 任一页面渲染异常或新用例失败 → FAIL | dev |
| R5 | `bash scripts/verify-2774.sh r5` | `docs/evidence/2774/R5-build.txt` | exit 0 且含 `ESLINT_EXIT=0`、`H5_BUILD_EXIT=0`、`WEAPP_BUILD_EXIT=0`、`R5_OK=1` | PASS（4 项 token 全为期望值） | ESLint error、任一构建非 0 → FAIL | dev |
| R6 | `bash scripts/verify-2774.sh r6` | `docs/evidence/2774/R6-docs.txt` | exit 0 且含 `UI_CHECKOUT_ADDR_SAVE=1`、`UI_ADDR_MANAGER_VALIDATION=1`、`UI_DUAL_COPY_NOTE=1`、`DOCS_EXIT=0`、`R6_OK=1` | PASS（5 项 token 全为期望值） | 文档缺必填/分流口径、只写单副本 → FAIL | dev |

### Files（变更文件清单）

- `frontend-mobile/src/utils/addressFlow.mjs`
- `frontend-mobile/src/utils/addressFlow.test.mjs`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/components/AddressManager.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`
- `scripts/verify-2774.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/2774/plan.md`
- `docs/evidence/2774/R1-address-flow.txt`
- `docs/evidence/2774/R2-h5-interaction.txt`
- `docs/evidence/2774/R3-wiring.txt`
- `docs/evidence/2774/R4-smoke-full.txt`
- `docs/evidence/2774/R5-build.txt`
- `docs/evidence/2774/R6-docs.txt`
- `docs/evidence/2774/evidence.json`
- `docs/evidence/2774/pre-ready-2774.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。weapp 副本的交互级断言受 jsdom/Taro 事件形态限制，采用 `static` + Owner 豁免（Decision Lock D5）。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | `node --test` 纯模块（必填 + 失败分流） |
| R2 | runtime | vitest + jsdom 真实渲染与点击（H5 副本 4 场景） |
| R3 | static | weapp 副本 + AddressManager 源码结构断言（Owner 豁免见 D5） |
| R4 | runtime | 全量 page-smoke 渲染 |
| R5 | runtime | ESLint + `build:h5` + `build:weapp` |
| R6 | static | 文档口径 token |

### Workload

- Size: M
- Basis: 3 个源文件（H5 副本 2 处、weapp 副本 2 处、AddressManager 1 处）+ 1 个新共享模块 + 2 个新测试文件（node --test / vitest）+ 1 个证据执行器 + 1 份核心文档 + 6 份证据产物 + evidence.json；无后端、无 migration、无 API 契约变更
- Confidence: high（必填集合与错误码在后端代码里可逐行核对；测试基建 vitest+jsdom+testing-library 与 node --test 均为仓库既有）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2774/R1-address-flow.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2774/R2-h5-interaction.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2774/R3-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2774/R4-smoke-full.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2774/R5-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2774/R6-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

