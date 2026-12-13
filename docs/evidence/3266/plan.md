## Accepted Plan (Rev 1)

Issue: #3266 — fix(ui): 库管工作台「发货」改为单一表单对话框（当前连弹 3 个 prompt）
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,frontend" --files "frontend-pc/src/pages/WarehouseManagement.jsx,frontend-pc/src/components/ShippingModal.jsx,frontend-pc/src/utils/shippingForm.js,frontend-pc/tests/shippingForm-3266.test.mjs,frontend-pc/tests/shippingWiring-3266.test.mjs,scripts/verify-3266.mjs,scripts/verify-3266.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（3 个 baseline + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG frontend`：两个标签不在 `prompts/checks/index.tsv`，按 **D1** 登记，不静默忽略。
> - `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` 与 `.rpt` 改动，后端路由与请求体只读核对见「现状核对」F3–F6）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单只改 PC 一个对话框的收集方式，交互可达性由 R1 真实 DOM 渲染 + R2 真实 DOM 交互承担）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：见 **D5** 逐项核对，无冲突）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由 R2/R3 直接判定）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/label/locale/export 共享契约变更）、`SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：新增文案为 PC 中文界面既有语言，不引入多语言键）。
> - 本轮未执行 `npm run build` / `node --test` / `eslint` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读，可复现）

| # | 事实 | 位置 |
|---|------|------|
| F1 | 「发货」按钮的点击处理器**串行调用 3 次原生 `prompt()`**（单号 / 快递公司 / 物流费），仅当 `tracking && company` 成立才发请求；任一取消即静默中止 | `frontend-pc/src/pages/WarehouseManagement.jsx:400-410` |
| F2 | 物流费用 `Number(feeRaw)` 解析，`isNaN` 回落 0；空串、空白、负数、非数字均无提示（`Number('')===0`） | `WarehouseManagement.jsx:405-407` |
| F3 | 请求体契约：`tracking_number` / `company` / `shipped_at` 三者 `binding:"required"`，`shipping_fee` 可选（`float64`，单位元） | `backend/handlers/warehouse.go:168-180` |
| F4 | 路由注册为 `PUT /api/warehouse/orders/:id/shipping`（`authRequired` 组内），前端以 `api.put('/warehouse/orders/${orderId}/shipping')` 调用，`API_BASE_URL='/api'`，无双重前缀 | `backend/main.go:717`、`frontend-pc/src/services/api.js:5`、`:243-251` |
| F5 | 列宽上限：`orders.tracking_number` 与 `orders.courier_company` 均为 `varchar(100)`；超长会被 DB 拒绝（500），故前端需前置长度校验 | `backend/models/models.go:267-268` |
| F6 | 后端成功体 `{"code":20000,"message":"success","data":{...}}`；失败体 `{"code":40002/50000,"message":...}`（核身拒绝为 `user id verification required`） | `backend/handlers/warehouse.go:176-181`、`:189-197`、`:313-317` |
| F7 | PC 传输层：#2563 后 404/409 **返回对象**（不抛），其余非 2xx 抛 `ApiError`；`userFacingErrorMessage` 只在 `ApiError` 时透传中文，否则回落调用点兜底 | `frontend-pc/src/services/apiError.js:57-86`、`:93-99` |
| F8 | 核身拒绝文案已有唯一 owner：`ERROR_MESSAGE_MAP['user id verification required'] = '用户未完成实名核身，请联系平台运营完成审核'` | `frontend-pc/src/services/errorMessages.js:56` |
| F9 | 当前 `handleUpdateShipping` **不校验 `resp.code`**：404/409 返回对象时不抛错 → 会打印「物流信息已更新」并刷新（同一提交路径内的静默成功） | `WarehouseManagement.jsx:243-253` |
| F10 | `frontend-pc` **无 jsdom / @testing-library / vitest**（`package.json` 只有 `dev/build/preview/lint`）；既有单元测试为 `node --test frontend-pc/tests/*.test.mjs`，UI 真实 DOM 证据走 esbuild 打包 + headless Chromium `--dump-dom` | `frontend-pc/package.json:6-11`、`scripts/verify-2404.mjs:9-80` |
| F11 | 本机 Chromium 可用：`~/.cache/ms-playwright/chromium-1255/chrome-linux64/chrome`；esbuild 由 `frontend-pc/node_modules/vite/node_modules/esbuild` 提供 | 仓库内 `ls` 实测（`scripts/verify-2404.mjs` 的 `findChrome()` 已验证同一布局） |
| F12 | 同页仍有两处 `prompt()` 收集乐器序列号：`handleInspectReturn`（通过/拒绝）与「确认收货」行内点击 | `WarehouseManagement.jsx:271`、`:418-424`；Issue 正文「Out of scope」明确本单不改造 |
| F13 | ESLint 口径：`no-undef: error`；`**/*.test.js(x)` 在 ignores 内；新增源码文件必须零 `no-undef` | `frontend-pc/eslint.config.mjs:6-25` |
| F14 | `docs/spec/ui/ui.md` 的 PC 章节只在路由表登记「库管工作台 `/warehouse`」，未规定发货字段的收集方式（无与 prompt→对话框冲突的硬规则） | `docs/spec/ui/ui.md:3996` |

## 变更设计（实现前锁定）

### D0 问题与目标

「发货」从**串行 3 次原生 `prompt()`** 改为**一个 antd `Modal` + 表单**：三个字段同屏、可回看/修改、就地校验、失败信息留在对话框内、取消不发请求。改完「发货」路径零 `prompt()`。

### D1 后端与契约零改动

- 复用既有 `PUT /api/warehouse/orders/:id/shipping`（F4），请求体字段名/单位不变（F3）：`tracking_number`、`company`、`shipping_fee`（元）、`shipped_at`（ISO 串）。
- **不新增端点、不改 handler、不改模型**；后端校验（核身、`paid` 状态、`varchar(100)`）保持权威，前端只做 UX 前置校验。
- `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend`：两个标签不在检查索引内，本单按 selector 输出执行，未额外读取其它模块。

### D2 新增纯函数模块 `frontend-pc/src/utils/shippingForm.js`（校验/载荷唯一判定）

```js
export const SHIPPING_FIELD_MAX_LEN = 100;   // 对齐 orders.varchar(100)（F5）

// 返回 { ok: true, payload } 或 { ok: false, errors: { tracking_number?, company?, shipping_fee? } }
export function normalizeShippingForm(values, shippedAtIso) { ... }
```

判定（逐条实现，全部为纯函数，脱离 React/DB 可测）：

| 字段 | 规则 | 失败文案 |
|------|------|----------|
| `tracking_number` | `String(v ?? '').trim()` 后非空；长度 ≤ `SHIPPING_FIELD_MAX_LEN` | `请输入物流单号` / `物流单号不能超过 100 个字符` |
| `company` | 同上 | `请输入快递公司` / `快递公司不能超过 100 个字符` |
| `shipping_fee` | 空串 / `null` / `undefined` → `0`；否则 `Number(trim())` 必须有限、≥ 0、且为两位小数内可表示值（`Math.abs(v*100 - Math.round(v*100)) < 1e-9`） | `物流费必须是 0 或正数` / `物流费最多两位小数` |
| `shipped_at` | 直接使用入参 ISO 串（由调用方 `new Date().toISOString()` 提供） | — |

- 成功返回 `{ tracking_number, company, shipping_fee, shipped_at }`（trim 后值；`shipping_fee` 为 number，留空即 `0`）。
- 不在此模块做金额单位换算：后端按元接收（F3/F5），换算 `models.FromYuan` 在服务端。

### D3 新增组件 `frontend-pc/src/components/ShippingModal.jsx`

- props：`open`、`order`（含 `order_no`）、`submitting`、`errorMessage`、`onSubmit(payload)`、`onCancel()`。
- 结构：`Modal`（`title`=「发货 · <订单号>」，`okText`=「提交发货」, `cancelText`=「取消」, `confirmLoading`=`submitting`, `maskClosable=false`）→ `Form`（3 个 `Form.Item`：物流单号 `Input`、快递公司 `Input`、物流费 `Input`（`placeholder`=「无运费可留空」、`addonAfter`=「元」、`inputMode`=`decimal`））→ `Alert`（`type="error"`，仅 `errorMessage` 非空时渲染，`data-testid="shipping-error"`）。
- `onOk`：`normalizeShippingForm(form.getFieldsValue(), new Date().toISOString())`；
  - `ok=false` → `form.setFields([...])` 就地报错并 `return`（**不调用 `onSubmit`**，即 0 请求）；
  - `ok=true` → `onSubmit(payload)`。
- `onCancel` / `afterClose`：`form.resetFields()` + `onCancel()`（**不发请求**）。
- 对话框内不出现通用「操作失败」：错误文案完全由 `errorMessage`（父层透传的后端 `message`）决定。

### D4 页面接线 `frontend-pc/src/pages/WarehouseManagement.jsx`

- 删除发货分支里的 3 次 `prompt()`，改为 `onClick={() => openShipping(record)}`：
  ```js
  const openShipping = (record) => { setShipOrder(record); setShipError(''); setShipModalVisible(true); };
  ```
- `handleUpdateShipping(payload)` 改为接收**已校验的 payload**，返回 `true/false`：
  ```js
  const handleUpdateShipping = async (payload) => {
    setShippingSubmitting(true); setShipError('');
    try {
      const resp = await api.put(`/warehouse/orders/${shipOrder.id}/shipping`, payload);
      if (!resp || resp.code !== 20000) {            // F7/F9：404/409 返回对象，不能当成功
        setShipError(resolveErrorMessage({ code: resp?.code, message: resp?.message }, '发货失败，请重试'));
        return false;
      }
      message.success('发货成功');
      setShipModalVisible(false);
      fetchOrders();
      return true;
    } catch (error) {
      setShipError(userFacingErrorMessage(error, '发货失败，请重试'));   // 4xx/5xx 中文 message 留在对话框内
      return false;
    } finally { setShippingSubmitting(false); }
  };
  ```
- 失败时**不关闭**对话框（错误 `Alert` 置顶可见）；成功才关闭 + `fetchOrders()`（列表刷新，状态变「运输中」）。
- 渲染 `<ShippingModal ... />`（放在页面顶层 `Modal` 群附近），移除发货分支内的 `prompt` 调用链。
- 同页其它两处 `prompt()`（F12）**保留不动**（Issue 明确 Out of Scope），由 D6 的 allowlist 断言登记。

### D5 核心文档一致性（无冲突，零核心文档改动）

- `AGENTS.md ## Core Documents` 逐项核对：`docs/spec/ui/ui.md` 的 PC 章节只有路由表登记（F14），未规定发货字段收集方式；`docs/spec/api/api.md` 的该端点契约不变（零后端改动）；`docs/spec/features.md`、`docs/spec/permissions.md` 不涉及本交互；`docs/topics/iam/iam.md` 无关。
- 结论：**无 `[Core Update Required]`**。若 Owner 要求补 PC 库管工作台发货表单的 UI 规范，另立 Issue（本单不扩张）。

### D6 Issue 内两处口径冲突的锁定（Architect 裁定）

Issue「验收方向」写 `grep -n "prompt(" ... → 无输出`，「Out of scope」又明确保留同页两处序列号 `prompt()`（F12）——两者不可同时成立。裁定：

- **以 Out of scope 为准**（本单只改「发货」）：`R3_PROMPT_SHIP=0`（发货分支零 `prompt()`）+ `R3_PROMPT_TOTAL=2`（恰好是 `handleInspectReturn` 与「确认收货」两处，allowlist 精确登记）。
- 若 Owner 希望本页零 `prompt()`，需另立 Issue 把「确认收货」「通过/拒绝」也做成对话框（本单 Out of Scope，不在此扩张）。
- 该裁定不改变用户可见行为，只把验收口径写成可判定的两段式，避免「要么全删、要么无法验收」的死结。

### D7 证据形态（PC 无 vitest/jsdom 的既定做法）

- **真实 DOM 渲染/交互**：`scripts/verify-3266.mjs` 用 esbuild 打包真实的 `ShippingModal`（含 antd），在 headless Chromium 中渲染并驱动（`--virtual-time-budget`）：渲染断言（R1）+ 点击/输入断言（R2）。app 侧只读，输出写到 `tmp/`，断言结果写入 `docs/evidence/3266/R1-dom-render.txt`、`R2-dom-interaction.txt`。
- **源码结构断言（static，含 Architect 豁免）**：R3 的接线断言（取消不发请求、40002 文案回到对话框、成功才关闭+刷新、404/409 不当成功）与 prompt allowlist 用 `node --test` 对源码字符串求值；`frontend-pc` 无 DOM 测试运行时，故按 **Decision Lock 豁免**（static）登记，且必须带两条注入负例证明判据可假。真实 DOM 证据由 R1/R2 承担，静态断言不得替代它们。
- **构建/lint**：R4 = `npm run build` + `npx eslint`（三文件）+ 一条 lint 负例（`.test.jsx` 之外的临时未跟踪文件注入 `no-undef`）。
- runner 统一：`scripts/verify-3266.sh` 首行 provenance（`verify_lib_provenance 3266`）、末行 `verify_lib_finish 3266`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`。

### D8 既有断言/证据翻转

- 无 `go test` 断言涉及本改动，**零既有断言翻转**。
- 唯一需要「翻转」的是 Issue 原文的 `grep → 无输出` 验收口径（见 D6），改为 `R3_PROMPT_SHIP` + `R3_PROMPT_TOTAL` 两段式，并在本计划固定。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 「发货」连弹 3 个浏览器原生对话框；取消任一即静默中止；物流费空串被当成 0 且无提示；部分环境 `prompt()` 被禁用导致功能不可用 |
| trigger | PC `/warehouse` 列表行（`status=paid`）点「发货」 |
| root cause | 交互实现用 3 次串行 `prompt()` 承载多字段录入，把「取消」与「空值」都折叠成 null 分支，且无集中校验/错误回传通道 |
| test blind spot | `frontend-pc` 无 UI 测试运行时，`WarehouseManagement.jsx` 零渲染用例；`npm run build` 通过即被视为完成，交互缺陷不进任何断言 |
| same-class paths | 同页两处序列号 `prompt()`（`handleInspectReturn`、「确认收货」）、`handleConfirmDelivery` 的通用失败文案「确认失败」（同类静默，登记 Out of Scope 或由本单 404/409 口径间接覆盖发货路径） |
| fix layer | 前端展示/交互层（PC）；`PUT /api/warehouse/orders/:id/shipping` 与模型零改动 |
| red-green | 红：`origin/main` 上该分支 3 次 `prompt(`、无 `ShippingModal`（R3 前缀锚点）；空单号/空快递公司无任何就地校验；绿：R1 渲染出 3 字段单表单，R2 空提交 0 请求 + 2 条就地错误、留空费用提交 `shipping_fee=0` |
| prevention | R1/R2 真实 DOM 渲染+交互回归；R3 接线断言含两条注入负例；R4 构建与 lint 门；D6 把 Issue 内部矛盾的验收口径改成可判定两段式 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 单一表单对话框真实 DOM 渲染：标题含订单号、三个字段同屏、提交/取消按钮、费用留空提示、错误 Alert 可见且无通用「操作失败」 | `frontend-pc/src/components/ShippingModal.jsx`、`scripts/verify-3266.mjs` | `bash scripts/verify-3266.sh r1`（esbuild 打包真实组件 + headless Chromium `--dump-dom` 真实 DOM 渲染） | 修后工作树；夹具 A：`open=true`、`order.order_no=YL20261207-002`、`errorMessage=''`；夹具 B：同 A 但 `errorMessage='用户未完成实名核身，请联系平台运营完成审核'` | PC（Chromium 真实 DOM） | 标题含「发货」与订单号；`input` 数量 = 3；三个标签文案齐备；「提交发货」「取消」按钮各 1；「无运费可留空」提示可见；夹具 B 的 `[data-testid=shipping-error]` 文本 = 该中文 message，且全文不含「操作失败」 | `docs/evidence/3266/R1-dom-render.txt` |
| R2 对话框内交互语义：空单号/空快递公司就地失败且 0 次提交；去空白后有效输入 + 费用留空 → 恰好 1 次提交且 `shipping_fee=0`；取消不发请求 | `frontend-pc/src/components/ShippingModal.jsx`、`frontend-pc/src/utils/shippingForm.js`、`scripts/verify-3266.mjs` | `bash scripts/verify-3266.sh r2`（同一 Chromium harness：设置输入框值 + 点击提交/取消） | 修后工作树；夹具：`onSubmit` 计数桩 + 空表单 → 有效表单（`  341253123341234  ` / ` 顺丰 ` / 费用留空）→ 取消 | PC（Chromium 真实 DOM） | 空提交：`onSubmit` 调用 0 次、可见校验错误 2 条（物流单号、快递公司）；有效提交：1 次，payload 去空白且 `shipping_fee===0`、`shipped_at` 可解析；取消后 `onSubmit` 仍 1 次；页面无渲染期异常 | `docs/evidence/3266/R2-dom-interaction.txt` |
| R3 页面接线与同类扫描（源码结构断言）：发货分支零 `prompt()`、取消不发请求、失败文案回到对话框且保持打开、仅 `code===20000` 才成功关闭+刷新；同页另两处 prompt 精确 allowlist | `frontend-pc/tests/shippingWiring-3266.test.mjs`、`frontend-pc/src/pages/WarehouseManagement.jsx` | `bash scripts/verify-3266.sh r3`（`node --test` 源码接线断言 + `origin/main` 前缀锚点 + 两条注入负例） | 修后工作树 + 前缀锚点 `origin/main:frontend-pc/src/pages/WarehouseManagement.jsx` | PC（static，见 D7 Architect 豁免） | `R3_PROMPT_SHIP=0`、`R3_PROMPT_TOTAL=2`、`R3_WIRING_OK=1`、`R3_PREFIX_PROMPT=3`、`R3_PREFIX_MODAL=0`、注入负例可判红 `R3_NEG_PROMPT=1`、`R3_NEG_ERRPASS=1` | `docs/evidence/3266/R3-wiring.txt` |
| R4 PC 构建与 ESLint：`vite build` 通过；三个改动源文件零 `no-undef`；lint 判据可假（注入未定义标识符的临时未跟踪文件必然报错） | `frontend-pc`（构建与 static 检查，运行时渲染证据见 R1） | `bash scripts/verify-3266.sh r4`（`cd frontend-pc` 后 `npm run build` + `npx eslint` 三文件 + 负例文件） | 修后工作树；Node 22 | PC（构建 + 静态检查） | `R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_ESLINT_FILES=3`、`R4_PLANT_UNDEF=1` | `docs/evidence/3266/R4-build-lint.txt` |

## Input Truth & Tool Preflight

| 项 | 内容 |
|----|------|
| Source of truth（请求契约） | `backend/main.go:717` 路由注册 + `backend/handlers/warehouse.go:168-181` 绑定结构体；以 `bash scripts/api-endpoint-check.sh --check docs/evidence/3266/plan.md` 复核（期望 `UNKNOWN=0`、`TOTAL>0`） |
| Source of truth（字段长度） | `backend/models/models.go:267-268`：`tracking_number` / `courier_company` 均 `varchar(100)` |
| Source of truth（错误文案） | `frontend-pc/src/services/errorMessages.js:56`（核身文案唯一 owner）；禁止本单另写同义串 |
| Source of truth（传输层形态） | `frontend-pc/src/services/apiError.js:57-99`（404/409 返回对象，其余抛 `ApiError`） |
| 差异核对 | 现状 F1/F2/F9 与 Issue 描述一致；F9（404/409 当成功）为本单顺带修正的同路径缺陷，已写入 D4 与 R3 断言 |
| 损坏输入拒绝规则 | `shipping_fee` 非数字/负数/超过两位小数 → 就地拒绝且 0 请求；`tracking_number`/`company` 空白或超 100 字符 → 就地拒绝 |
| 工具 dry-run / 盲区 | (1) esbuild 打包 antd 体积大，`--virtual-time-budget` 需 ≥5000ms，打包失败必须 FAIL 不得 SKIP；(2) Chromium 缺失 → runner exit 2（基础设施错误），不得当 PASS；(3) antd 表单错误节点 class 依赖内部实现（`.ant-form-item-explain-error`），若上游改版则 runner 需同步，属已知盲区；(4) 静态接线断言只证明源码形态，不证明运行时行为 → 运行时由 R1/R2 覆盖；(5) `prompt()` allowlist 依赖行号/函数名，重构同页其它函数时需同步 R3 的锚点字符串 |

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 未知检查标签 `status:todo` / `frontend` 按 selector 输出执行并在此登记，不额外读取模块 | Architect | 已锁定（本轮登记） |
| D2 | 后端与请求契约零改动，复用 `PUT /api/warehouse/orders/:id/shipping` | Architect | 已锁定（Issue 未要求后端变更）；若后端需改 → 回 Architect 另立 |
| D3 | `shipping_fee` 单位=元（后端 `float64` + `models.FromYuan`），留空=0；前端不换算 | Architect | 已锁定（F3/F5） |
| D4 | 前端长度上限 100 为 UX 前置；后端 `varchar(100)` 仍为权威 | Architect | 已锁定（F5） |
| D5 | 无核心文档改动（`ui.md` PC 章节仅路由表登记，无冲突） | Architect | 已锁定（F14）；若 Owner 要求补 PC UI 规范 → 另立 Issue |
| D6 | Issue 内部矛盾（`grep prompt → 无输出` vs Out of scope 保留 2 处）以 Out of scope 为准，验收改为 `R3_PROMPT_SHIP=0` + `R3_PROMPT_TOTAL=2` | Architect | 已锁定；若 Owner 要求本页零 `prompt()` → 另立 Issue（Out of Scope 已声明） |
| D7 | R3 采用源码结构断言（static）并在本计划给予 Architect 豁免：`frontend-pc` 无 jsdom/@testing-library/vitest，运行时 DOM 证据由 R1/R2 承担，静态断言不得替代 | Architect（豁免） | 已锁定（F10/F11） |
| D8 | 404/409 返回对象不得当成功：`resp.code === 20000` 才走成功分支 | Architect | 已锁定（F7/F9）；属同一提交路径的静默成功修正 |
| D9 | 同页另两处序列号 `prompt()` 保留，登记 allowlist，不扩张 | Architect | 已锁定（F12 + Issue Out of scope） |

## Out of Scope

- 列表行「确认收货」与归还验收「通过/拒绝」的 `prompt()` 收集乐器序列号（F12）：Issue 正文明确 Out of Scope；如需收敛另立 Issue。
- 后端 `UpdateShipping` 的核身门禁、`paid` 前置、受控发货 `transit_fee` 语义：零改动，沿用现有实现。
- `handleConfirmDelivery` / `handleInspectReturn` 的通用失败文案（「确认失败」「操作失败」）不属本单（发货路径的同类别问题已由 D8 覆盖）。
- 预生产真机/真浏览器人工验收（需商户管理员账号与真实运单）：由 `/review` 的部署侧行处理，不在本计划证据行内。
- 小程序/H5 端发货界面（`frontend-mobile/src/pages/ShippingInterface.jsx`）：本单只改 PC `/warehouse`。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 真实 `ShippingModal` 组件；夹具 A `open=true, order={id:'o1', order_no:'YL20261207-002'}, errorMessage=''`；夹具 B 同 A 但 `errorMessage='用户未完成实名核身，请联系平台运营完成审核'` | `node scripts/verify-3266.mjs render`（esbuild 打包 → Chromium `--dump-dom`） | `docs/evidence/3266/R1-dom-render.txt` |
| R2 | 同一组件；`onSubmit`/`onCancel` 计数桩；步骤：空提交 → 填 `  341253123341234  ` / ` 顺丰 ` / 费用留空 → 提交 → 取消 | `node scripts/verify-3266.mjs interact` | `docs/evidence/3266/R2-dom-interaction.txt` |
| R3 | 修后 `WarehouseManagement.jsx` 源码；前缀锚点 `origin/main` 同文件；注入负例 2 个（发货分支重新插入 `prompt(`；catch 改为只弹通用串） | `node --test frontend-pc/tests/shippingWiring-3266.test.mjs` | `docs/evidence/3266/R3-wiring.txt` |
| R4 | 修后 fix commit 工作树；`frontend-pc/src/utils/__plant_3266.js`（含未定义标识符，运行后删除） | `cd frontend-pc && npm run build` + `npx eslint <3 files>` | `docs/evidence/3266/R4-build-lint.txt` |

### Assertions

- **R1**：`R1_CHROME_EXIT=0`、`R1_TITLE=1`（标题同时含「发货」与 `YL20261207-002`）、`R1_FIELDS=3`、`R1_LABELS=3`（物流单号/快递公司/物流费）、`R1_SUBMIT=1`（「提交发货」按钮文本精确 1 次）、`R1_CANCEL=1`、`R1_FEE_HINT=1`（「无运费可留空」）、`R1_ERROR_ALERT=1`（夹具 B 的 `[data-testid=shipping-error]` 文本等于该中文 message）、`R1_GENERIC_FALLBACK=0`（全文不含「操作失败」）。
  - 用户面语义：断言对象是**渲染出来的 DOM 控件与文案**，不是源码变量名；字段标签是运营在页面上看到的词。
- **R2**：`R2_RENDER_ERRORS=0`、`R2_EMPTY_ERRORS=2`（可见 `.ant-form-item-explain-error` 条数）、`R2_EMPTY_CALLS=0`、`R2_VALID_CALLS=1`、`R2_TRIM=1`（payload 单号/公司等于去空白值）、`R2_FEE_ZERO=1`（`payload.shipping_fee === 0`）、`R2_SHIPPED_AT=1`（`shipped_at` 可 `Date.parse`）、`R2_CANCEL_CALLS=0`（取消后提交计数不增）、`R2_PLANT_GATE=1`（植入“删掉校验门”的组件副本后同一判据能判红）。
- **R3**：`R3_PROMPT_SHIP=0`、`R3_PROMPT_TOTAL=2`、`R3_WIRING_OK=1`、`R3_PREFIX_PROMPT=3`、`R3_PREFIX_MODAL=0`、`R3_NEG_PROMPT=1`、`R3_NEG_ERRPASS=1`。
  - 用户面语义：`R3_PROMPT_TOTAL=2` 精确等于同页保留的两处序列号收集（`handleInspectReturn`、确认收货行），不是任意计数。
- **R4**：`R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_ESLINT_FILES=3`、`R4_PLANT_UNDEF=1`。

### 负例（必须失败的反例）

| 行 | 反例 | 期望的判红 |
|----|------|-----------|
| R1 | 把 `ShippingModal` 的 `Alert` 节点删除（植入副本） | `R1_ERROR_ALERT` 变 `0`，runner 必须 FAIL |
| R1 | 把三个字段合并回 `prompt`（前缀锚点 `origin/main`） | 组件无输入框 → `R1_FIELDS` 变 `0` |
| R2 | 删除 `onOk` 里的 `if (!result.ok) return`（植入副本） | 空提交时 `R2_EMPTY_CALLS` 变 `1`、`R2_EMPTY_ERRORS` 变 `0` |
| R2 | 让 `shipping_fee` 留空时透传 `NaN`/`undefined` | `R2_FEE_ZERO` 变 `0` |
| R3 | 发货分支重新插入 `prompt('请输入物流单号:')` | `R3_PROMPT_SHIP` 变 `1` 且 `R3_NEG_PROMPT` 变 `1` |
| R3 | catch 改为 `message.error('操作失败')` 且不回传 `errorMessage` | `R3_WIRING_OK` 变 `0` 且 `R3_NEG_ERRPASS` 变 `1` |
| R4 | 三文件中任一引入未定义标识符 | `R4_ESLINT_UNDEF` 非 `0`；负例文件未报错则 `R4_PLANT_UNDEF` 变 `0` |

### Workload

- Size: M
- Basis: 3 个前端源文件（1 新增页面组件、1 新增纯函数、1 页改接）+ 2 个 `node --test` 用例文件 + 2 个证据脚本 + 4 条证据行；零 migration、零后端、零外部依赖
- Confidence: high

## Dependencies

- 前置：无（本单不依赖其它未完成 Issue；受控发货物流费语义已由既有后端实现，本单只消费）。
- 下游：本单完成后，同页另两处序列号 prompt 收敛可作为独立 Issue（见 Out of Scope）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3266.sh r1` | `docs/evidence/3266/R1-dom-render.txt` | `R1_CHROME_EXIT=0`、`R1_TITLE=1`、`R1_FIELDS=3`、`R1_LABELS=3`、`R1_SUBMIT=1`、`R1_CANCEL=1`、`R1_FEE_HINT=1`、`R1_ERROR_ALERT=1`、`R1_GENERIC_FALLBACK=0` | `R1_FIELDS=3`、`R1_ERROR_ALERT=1`、`R1_GENERIC_FALLBACK=0` | 删除 Alert 节点 → 该行断言取 0 判红；回退 prompt 链 → 字段数为 0 判红 | dev |
| R2 | `bash scripts/verify-3266.sh r2` | `docs/evidence/3266/R2-dom-interaction.txt` | `R2_RENDER_ERRORS=0`、`R2_EMPTY_ERRORS=2`、`R2_EMPTY_CALLS=0`、`R2_VALID_CALLS=1`、`R2_TRIM=1`、`R2_FEE_ZERO=1`、`R2_SHIPPED_AT=1`、`R2_CANCEL_CALLS=0`、`R2_PLANT_GATE=1` | `R2_EMPTY_CALLS=0`、`R2_VALID_CALLS=1`、`R2_FEE_ZERO=1` | 删掉校验门 → 空提交调用数变 1 判红；费用留空传 NaN → 费用非 0 判红 | dev |
| R3 | `bash scripts/verify-3266.sh r3` | `docs/evidence/3266/R3-wiring.txt` | `R3_PROMPT_SHIP=0`、`R3_PROMPT_TOTAL=2`、`R3_WIRING_OK=1`、`R3_PREFIX_PROMPT=3`、`R3_PREFIX_MODAL=0`、`R3_NEG_PROMPT=1`、`R3_NEG_ERRPASS=1` | `R3_PROMPT_SHIP=0`、`R3_WIRING_OK=1`、`R3_NEG_PROMPT=1` | 发货分支重插 prompt → 发货分支 prompt 数变 1 判红；catch 只弹通用串 → 接线判定变 0 判红 | dev |
| R4 | `bash scripts/verify-3266.sh r4` | `docs/evidence/3266/R4-build-lint.txt` | `R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_ESLINT_FILES=3`、`R4_PLANT_UNDEF=1` | `R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0` | 三文件任一未定义标识符 → no-undef 计数非 0 判红；负例文件未报错 → 负例判定取 0 判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3266/R1-dom-render.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3266/R2-dom-interaction.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3266/R3-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3266/R4-build-lint.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 翻转的既有断言

无（零 `go test` / 零既有前端用例涉及本文件；唯一口径翻转为 Issue 原文 `grep prompt → 无输出`，已由 **D6** 改为 `R3_PROMPT_SHIP` + `R3_PROMPT_TOTAL` 两段式并在本计划固定）。

### Files（变更文件清单）

- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `frontend-pc/src/components/ShippingModal.jsx`
- `frontend-pc/src/utils/shippingForm.js`
- `frontend-pc/tests/shippingForm-3266.test.mjs`
- `frontend-pc/tests/shippingWiring-3266.test.mjs`
- `scripts/verify-3266.mjs`
- `scripts/verify-3266.sh`
- `docs/evidence/3266/R1-dom-render.txt`
- `docs/evidence/3266/R2-dom-interaction.txt`
- `docs/evidence/3266/R3-wiring.txt`
- `docs/evidence/3266/R4-build-lint.txt`
- `docs/evidence/3266/evidence.json`
- `docs/evidence/3266/pre-ready-3266.json`
- `docs/evidence/3266/plan.md`

## 实施顺序（供 /work）

1. `frontend-pc/src/utils/shippingForm.js` + `frontend-pc/tests/shippingForm-3266.test.mjs`（先红后绿：先写空串/NaN/负数/超长用例）。
2. `frontend-pc/src/components/ShippingModal.jsx`（D3）。
3. `frontend-pc/src/pages/WarehouseManagement.jsx` 接线（D4，删除发货分支 prompt）。
4. `frontend-pc/tests/shippingWiring-3266.test.mjs`（R3 判据 + 两条注入负例 + `origin/main` 前缀锚点）。
5. `scripts/verify-3266.mjs` + `scripts/verify-3266.sh`（r1–r4；首行 provenance、末行 `verify_lib_finish 3266`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`）。
6. 生成 `docs/evidence/3266/*` 与 `evidence.json`（post-fix、工作树干净），再跑 `pre-ready-check.sh 3266` 产出 `docs/evidence/3266/pre-ready-3266.json`。

*Model: deepseek/flash*

