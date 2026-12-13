## Accepted Plan (Rev 1)

Issue: #3267 — fix(pc): 库管工作台「确认收货」「归还验收」未传 photos，后端 required → 400（核心流程中断）
Checks-Index: v1
Tags: bug, frontend

[Core Update Required]

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,frontend" --files "frontend-pc/src/pages/WarehouseManagement.jsx,frontend-pc/src/components/OrderAcceptanceModal.jsx,frontend-pc/src/utils/warehouseAcceptance.js,frontend-pc/tests/warehouseAcceptance-3267.test.mjs,frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs,scripts/verify-3267.mjs,scripts/verify-3267.sh,docs/spec/api/api.md,docs/spec/ui/ui.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG frontend`：两个标签不在 `prompts/checks/index.tsv`，按 **D10** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=…`（含 `contract-check` / `core-doc-check` / `reachability` / `silent-error-check` / `frontend-ui-interaction-check` / `evidence-provenance` / `e2e-replay-assertion` / `presentation-contract` / `i18n-scan` / `ux-walkthrough` 等）：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` 与 `.rpt` 改动；两处请求体只读核对见 F1/F2/F5/F6，端点存在性由 `api-path-check` + `api-endpoint-check.sh` 覆盖）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **Core Update** 与 D8）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：本单不新增后端分支/新函数；唯一新前端入口 = 两个动作按钮 → `openAcceptance`，六个调用点见 F7，由 R2 真实 DOM 点击与 R3 接线断言双向命中）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：失败文案必须回传后端 `message`，R2/R3 均有「通用串清零」断言，见 D6）、
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：PC 只改一个页面的提交链；控件可见可点由 R1/R2 的真实 DOM 渲染+点击承担，**不**用源码 grep 代替）、
>   `SKIP:CHECK_NOT_SELECTED evidence-provenance`（内联：`## Artifact Provenance` + runner `verify_lib_provenance` / `verify_lib_finish`）。
> - `N/A:FRONTEND_DIAG`：selector 返回了 `frontend-diag`，但 Issue 无 `Console` / `TypeError` / `ReferenceError` / 页面白屏等运行期报错；根因已由 Issue 与 F1–F6 定位为「请求体缺 `photos` → 后端 400」，按该模块的「Direct-fix shortcut」直接出计划，不做诊断日志迭代。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `awk` / `ls` 与 `scripts/api-endpoint-check.sh --check`、`contract-tokens.sh --lint-plan`、`plan-lint.sh`；**未**运行 `go build/test`、`npm build/test`、`make`、全量 pre-ready，未创建 worktree。

## 现状核对（只读，可复现）

| # | 事实 | 位置 |
|---|------|------|
| F1 | `PUT /api/warehouse/orders/:id/delivery` 的绑定结构体只有两个字段，`photos` 为 `binding:"required"`（#1720 收货必须上传照片） | `backend/handlers/warehouse.go:319-325` |
| F2 | `PUT /api/warehouse/orders/:id/return-inspect` 同样 `photos` `binding:"required"`；`condition` 已改为可选（由 `damage_amount` 推导） | `backend/handlers/warehouse.go:514-527`、`:534-548` |
| F3 | `required` 对 slice 的语义是「非 nil」：**字段缺省** → nil → 400；**空数组 `[]`** → 非 nil → 通过。故后端只拦「没传」，不拦「没照片」 | go-playground/validator `hasValue`（slice 分支 `!IsNil()`）；F1/F2 标签 |
| F4 | 400 响应体为 `{"code":40002,"message":"参数不合法：照片不能为空"}`（`required` 模板 + 字段称呼 `photos`→「照片」） | `backend/bindmsg/bindmsg.go:123`、`:311`、`backend/handlers/warehouse.go:326-329` |
| F5 | PC「确认收货」发 `delivered_at` / `instrument_sn` / `scan_time`，**无 `photos`** → 命中 F3 → 400；`catch` 只弹通用「确认失败」，后端中文 message 被丢弃 | `frontend-pc/src/pages/WarehouseManagement.jsx:289-303` |
| F6 | PC「通过/拒绝」发 `instrument_sn` / `scan_time` / `condition`，**无 `photos`** → 400；`catch` 只弹「操作失败」 | `frontend-pc/src/pages/WarehouseManagement.jsx:305-322` |
| F7 | 两个动作共 **6 个调用点**：列表行「确认收货」`:446-450`、「通过」`:460`、「拒绝」`:467`；扫码弹窗「确认收货」`:679`、「通过」`:695`、「拒绝」`:707`。全部经 F5/F6 两个 handler | `frontend-pc/src/pages/WarehouseManagement.jsx` |
| F8 | 同页「拍照上传」弹窗**不可达**：`photoModalVisible` 只在 `:78` 初始化、`:750`/`:752` 置 `false`，无任何 `setPhotoModalVisible(true)`；`handleTakePhoto`（`:212-230`）用 `getUserMedia`+`ImageCapture` 生成 `URL.createObjectURL` 的 **blob URL**，既不上传服务端、也不绑定订单/动作，`photos` 状态（`:243`）从未被消费 | 同上 `:78`、`:212-230`、`:243`、`:446-454`、`:746-783` |
| F9 | PC 上传唯一入口是 `uploadToApi(file)`（#2181：走 `api.uploadFile` + 鉴权滑窗/401 重放），返回 `{url, fileKey}`；后端契约 `{code:20000,data:{url,file_key}}` | `frontend-pc/src/utils/upload.js:89-96`、`:40-56` |
| F10 | 路由归属：`POST /api/upload` 在 `userOptionalAuth`（`main.go:738`）；`PUT …/delivery` 在 `userOptionalAuth`（`:795`，顾客/员工共用）；`PUT …/return-inspect` 在 `authRequired`（`:718`） | `backend/main.go` |
| F11 | PC 传输层：404/409 **返回对象**（不抛），其余非 2xx 抛 `ApiError`（message 已中文化）；`userFacingErrorMessage` 只在 `ApiError` 时透传 | `frontend-pc/src/services/apiError.js:24-56`、`:57-72` |
| F12 | 移动端已按 #1720 正确实现：收货先逐张 `upload` 再传 `photos`；验收同理；无照片时提交按钮文案变「请先拍照存档」且不可点 | `frontend-mobile/src/pages/ReceiveConfirm.jsx:86-95`、`:238`；`frontend-mobile/src/pages/StaffReceiveConfirm.jsx:70-90`、`:222`；`frontend-mobile/src/pages/ReceivingInterface.jsx:120-140` |
| F13 | **同路径第二处缺陷**：后端 `condition` 由 `damage_amount` 推导，`damage_amount=0` 时强制 `good`。PC「拒绝」只传 `condition:'damaged'` 且金额缺省 0 → 被改写为 `good` → 订单 `completed` + 自动退款 + 乐器回 `available`（「拒绝」静默变「通过」） | `backend/handlers/warehouse.go:534-548`、`:640-670`、`:735-760` |
| F14 | #1720 已 CLOSED（Owner 口径）：收货 / 归还 / 验收三项必须上传图片 | `gh issue view 1720` |
| F15 | `docs/spec/api/api.md` §6.15「确认收货」请求体**只写 `delivered_at`**，漏记 `photos`（与 F1 不一致）；§6.16「归还验收」已把 `photos` 标为必填 | `docs/spec/api/api.md:4039-4047`、`:4053-4108` |
| F16 | PC 无 vitest / jsdom / @testing-library（`package.json` 只有 `dev/build/preview/lint`）；既有前端单测形态为 `node --test frontend-pc/tests/*.test.mjs`，UI 真实 DOM 证据走 esbuild 打包 + headless Chromium（`--dump-dom` + `--virtual-time-budget`） | `frontend-pc/package.json:6-11`；`scripts/verify-3266.mjs:1-20` |
| F17 | ESLint 口径：`no-undef: error`、`no-unused-vars: off`；ignores 含 `**/*.test.js(x)`（`.mjs` 测试文件不在 lint 范围） | `frontend-pc/eslint.config.mjs:6-25` |
| F18 | 同页已有 #3266 的组件化先例（`ShippingModal` + `shippingForm` 纯函数 + `R3` 接线断言 + `R1/R2` 真实 DOM），本单沿用同一形态；同页保留的 2 处序列号 `prompt()`（`:307`、`:446`）本单**不新增、不删除** | `frontend-pc/src/components/ShippingModal.jsx`、`scripts/verify-3266.mjs` |
| F19 | `photos` 落库形态：两个 handler 把传入字符串直接写 `instrument_media.storage_key`（batch_type `delivery` / `receiving`），与移动端一致 → PC 传 `/api/upload` 返回的 `data.url` 即对齐 | `backend/handlers/warehouse.go:466-482`、`:617-635` |

## 变更设计（实现前锁定）

### D0 问题与目标

PC 库管工作台的两个核心动作（确认收货 / 归还验收）在**同一根因**下完全不可用：请求体缺 `photos` → `400`；且失败文案被折叠成「确认失败」「操作失败」，用户无从判断。附带两处同路径缺陷必须同批收敛（否则「拒绝」即使 200 也会静默变「通过」，见 F13；「拍照」能力是死代码，见 F8）。

目标：PC 端「确认收货 / 验收通过 / 验收拒绝」三条路径满足 #1720 口径（≥1 张照片经 `POST /api/upload` 上传后随请求体提交），失败时把后端中文 `message` 展示给用户，并把拒绝路径的赔偿金额补齐使 `condition='damaged'` 真实落库。

### D1 口径裁定：采用 Issue 选项 A（PC 补齐照片链路），不改后端校验

| 选项 | 裁定 |
|------|------|
| A 补齐 PC 照片链路 | **采纳**。与 #1720（已 CLOSED 的 Owner 口径，F14）和移动端既有实现（F12）一致，不需要新的产品决策 |
| B 放宽后端（photos 可空） | **不采纳**：与 #1720 冲突。若 Owner 要求改口径，属政策变更，另立 Issue（本单不扩张） |
| C 前端传 `photos: []` 绕过 binding | **禁止**：Issue 明确不可取；F3 说明它技术可行，正因如此必须写成负例断言（R3 必须能判红） |

### D2 后端零改动（不改 handler、不加 `min=1`、不动模型）

- 两处 handler 与 `instrument_media` 写入逻辑保持原样（F1/F2/F19）。
- **不**把 `binding:"required"` 升级为 `required,min=1`：顾客端（H5/小程序）确认收货允许 0 照片提交（`photos: []` 非 nil 可通过，F3），收紧会打断顾客收货主流程。是否在服务端强制「至少 1 张」属独立政策口径，登记在 Out of Scope。
- 因此本单矩阵无 Go 行、无 migration 行。

### D3 新增纯函数模块 `frontend-pc/src/utils/warehouseAcceptance.js`（校验与载荷唯一判定）

```js
export const ACCEPTANCE_PHOTO_MIN = 1;
export const ACCEPTANCE_PHOTO_MAX = 10;   // 对齐 docs/spec/ui/ui.md 移动端「最多 10 张」

// 统一清洗上传结果：去空白、去空值、保序去重
export function collectPhotoUrls(urls) { ... }            // -> string[]

// 表单判定（不含 IO）：
//   mode: 'delivery' | 'inspect'
//   decision: 'pass' | 'reject'（delivery 忽略）
// -> { ok, errors: { photos?, damage_amount? }, disabledReason }
export function validateAcceptance({ mode, decision, photoCount, damageAmountYuan }) { ... }

// 载荷唯一出口（字段名逐字对齐 api.md §6.15 / §6.16）
export function buildDeliveryBody({ deliveredAtIso, photoUrls }) { ... }        // { delivered_at, photos }
export function buildReturnInspectBody({ instrumentSn, scanTimeIso, decision,
  photoUrls, damageAmountYuan, notes }) { ... }                                 // { instrument_sn, scan_time, photos, damage_amount, notes }
```

判定表（逐条实现，全部纯函数可测）：

| 场景 | 规则 | 失败文案 / disabledReason |
|------|------|---------------------------|
| 照片数量 | `collectPhotoUrls(...).length >= 1`（`ACCEPTANCE_PHOTO_MIN`） | `请先至少上传 1 张照片` |
| 照片数量上限 | `<= 10`（`ACCEPTANCE_PHOTO_MAX`）；超限由组件阻止继续添加 | `最多上传 10 张照片` |
| 归还验收-通过 | 无需金额 | — |
| 归还验收-拒绝 | `damage_amount` 必须是有限数且 `> 0`（F13：0 会被后端改写成 `good`） | `请填写赔偿金额` |
| 归还验收-拒绝 金额精度 | 允许两位小数（`Math.abs(v*100 - Math.round(v*100)) < 1e-9`），超出 → 拒绝 | `赔偿金额最多两位小数` |
| 收货 | 只校验照片；`instrument_sn` 不进入 delivery 载荷（后端该端点无此字段，F1） | — |
| `condition` | **不**进入任何载荷（F2：由 `damage_amount` 推导，api.md §6.16 亦标注「无需前端显式传递」） | — |

### D4 新增组件 `frontend-pc/src/components/OrderAcceptanceModal.jsx`

- props：`open`、`mode`（`'delivery'` / `'inspect'`）、`decision`（`'pass'` / `'reject'`）、`orderNo`、`submitting`、`errorMessage`、`onSubmit(files, damageAmountYuan)`、`onCancel()`。
- 结构：`Modal`（`title` = `确认收货 · <订单号>` / `归还验收 · <订单号>`，`maskClosable=false`，`confirmLoading=submitting`，`okText` 见下表，`cancelText='取消'`）
  - 说明行：`必填，至少 1 张`（对齐 `docs/spec/ui/ui.md` 移动端「拍照存档（强制）」文案）。
  - 照片采集：**原生** `<input type="file" accept="image/*" multiple data-testid="acceptance-photo-input">`（隐藏，用 antd `Button icon={<CameraOutlined />}` 触发）——PC 端浏览器原生选择器在桌面可拍照/选文件，且不引入 `ImageCapture`（非标准，Safari/Firefox 缺失）与 `getUserMedia` 权限分支；删除 F8 死代码。
  - 已选列表：逐张缩略图（`URL.createObjectURL` 预览，移除/关闭时 `revokeObjectURL`）+ 「移除」按钮 + `已选 N 张`。
  - 拒绝分支额外字段：`赔偿金额`（`Input`，`prefix='¥'`，`inputMode='decimal'`）+ `损坏描述`（`Input.TextArea`，可选，落到 `notes`）。
  - 错误：`Alert type="error" data-testid="acceptance-error"`，仅 `errorMessage` 非空时渲染，内容 = 后端中文 `message`（不得替换为通用串）。
- 提交按钮文案（AGENTS.md「提交按钮文本规范」：动词+宾语、进行中统一「处理中...」、disabled 必须说明前置条件）：

| mode / decision | okText | submitting 文案 | 无照片时 |
|---|---|---|---|
| delivery | `确认收货` | `处理中...` | 按钮 disabled + 提示 `请先至少上传 1 张照片` |
| inspect / pass | `确认验收通过` | `处理中...` | 同上 |
| inspect / reject | `提交定损` | `处理中...` | 同上；有照片但金额非法 → disabled + `请填写赔偿金额` |

- `onOk`：`validateAcceptance(...)` → 不 ok 时**不调用** `onSubmit`（0 请求）并在表单下展示就地错误；ok → `onSubmit(files, damageAmountYuan)`。
- 关闭/`afterClose`：清空文件、金额、描述并 `onCancel()`（**不发请求**）。

### D5 页面接线 `frontend-pc/src/pages/WarehouseManagement.jsx`

- 新增状态：`acceptance`（`{ order, mode, decision, instrumentSn, closeScanOnSuccess }`）、`acceptanceError`、`acceptanceSubmitting`；新增 `openAcceptance(payload)` / `closeAcceptance()` / `submitAcceptance(files, damageAmountYuan)`。
- 六个调用点（F7）统一改为打开弹窗，不再直接发请求；扫码弹窗的三个调用点保留「成功后关闭扫码弹窗」语义（用 `closeScanOnSuccess` 传给弹窗，成功回调里执行）。
- 上传与提交（唯一路径）：

```js
const submitAcceptance = async (files, damageAmountYuan) => {
  setAcceptanceSubmitting(true); setAcceptanceError('');
  try {
    const urls = [];
    for (const file of files) urls.push((await uploadToApi(file)).url);   // F9
    const photoUrls = collectPhotoUrls(urls);
    const body = acceptance.mode === 'delivery'
      ? buildDeliveryBody({ deliveredAtIso: new Date().toISOString(), photoUrls })
      : buildReturnInspectBody({ instrumentSn: acceptance.instrumentSn, scanTimeIso: new Date().toISOString(),
          decision: acceptance.decision, photoUrls, damageAmountYuan, notes: acceptance.notes });
    const path = acceptance.mode === 'delivery' ? 'delivery' : 'return-inspect';
    const resp = await api.put(`/warehouse/orders/${acceptance.order.id}/${path}`, body);
    if (!resp || resp.code !== 20000) {                                  // F11：404/409 返回对象，不能当成功
      setAcceptanceError(resolveErrorMessage({ code: resp && resp.code, message: resp && resp.message }, '操作失败，请重试'));
      return false;                                                      // 弹窗保持打开
    }
    // 成功文案：delivery→「收货确认成功」；inspect+pass→「验收通过」；inspect+reject→「已提交定损，等待顾客确认」
    // inspect+pass 且 data.shortfall_amount > 0 → 追加「待顾客补缴 ¥x.xx，补缴完成后订单自动完成」（formatCents）
    setAcceptanceError('');   // 关闭弹窗前清空错误，避免下次打开残留
    closeAcceptance();        // 见 D5 状态：清空 acceptance + acceptanceError
    fetchOrders();
    if (acceptance.closeScanOnSuccess) handleCloseScan();
    return true;
  } catch (error) {
    setAcceptanceError(userFacingErrorMessage(error, '操作失败，请重试'));  // 4xx/5xx 中文 message 留在弹窗内
    return false;
  } finally { setAcceptanceSubmitting(false); }
};
```

- 上传失败（任一张）→ 不发送 PUT，错误写入 `acceptanceError`（避免「部分上传 + 业务请求已发出」的中间态）。
- 删除死代码：`photoModalVisible` / `setPhotoModalVisible` / `handleTakePhoto` / `photos` 状态及 `:746-783` 的「拍照上传」弹窗，由 `OrderAcceptanceModal` 取代（F8）。
- 序列号收集保持原状（`prompt` 两处不新增不删除，F18）。

### D6 失败文案唯一出口（禁止静默/通用串）

- 两个 handler 内**禁止**出现 `message.error('确认失败')` / `message.error('操作失败')` 兜底（F5/F6）；统一 `resolveErrorMessage`（业务码返回对象）与 `userFacingErrorMessage`（`ApiError` 透传中文）→ 弹窗内 `Alert`。
- 校验前置失败（无照片 / 金额非法）在弹窗就地提示，不发请求。

### D7 「拒绝」必须携带 `damage_amount > 0`（同路径第二缺陷）

- F13 已证明：只传 `condition:'damaged'` + 金额 0 → 后端改写为 `good` → 订单 `completed`、自动退款、乐器回 `available`。因此：
  - 前端在拒绝分支把「赔偿金额」作为**必填**（`> 0`），并随载荷提交 `damage_amount`（元）；
  - 不再发送 `condition`（F2/api.md §6.16：由金额推导，显式传反而制造两套口径）；
  - R1/R2/R3 各有一条针对该判据的正向 + 负向断言（见 G0 Assertions）。

### D8 核心文档同步（`[Core Update Required]`）

见 `## Core Update`：`docs/spec/api/api.md` §6.15 补 `photos`；`docs/spec/ui/ui.md` 增「PC 库管工作台 收货/验收拍照存档」段落（先文档、后代码）。

### D9 证据形态（PC 无 vitest/jsdom 的既定做法，沿用 #3266）

- **真实 DOM（R1/R2）**：`scripts/verify-3267.mjs` 用 esbuild 打包真实 `OrderAcceptanceModal`（含 antd），在 headless Chromium（`--dump-dom` + `--virtual-time-budget`）中渲染并驱动：`<input type=file>` 注入 `DataTransfer` 文件、点击提交/取消、读取可见文案与 disabled 属性。断言对象是**渲染出来的 DOM**，不是源码字符串。
- **源码接线（R3，static）**：`frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs` 用 `node --test` 断言页面接线形态（两处 PUT 经 builder 且含 photos、死代码清零、通用串清零、prompt 数不变），并配两条**注入负例**证明判据可假；`origin/main` 前缀锚点证明修前无 photos。该 static 定位仅用于**接线**，UI 行为由 R1/R2 承担，不替代。
- **构建/lint（R4）**：`cd frontend-pc && npm run build` + `npx eslint` 三个改动源文件 + 一条 `no-undef` 负例注入。
- runner：`scripts/verify-3267.sh` 首行 `verify_lib_provenance 3267`、末行 `verify_lib_finish 3267`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只包单条命令）。
- Chromium 缺失 → runner exit 2（基础设施错误），**不得**当 PASS。

### D10 Issue 正文端点写法规范化（已执行，元数据）

Issue 正文的实测日志行把端点写成「方法 + 带截断 UUID 的路径」（形如 `/api/warehouse/orders/53a11d5a-.../delivery`），会让 `scripts/api-endpoint-check.sh --check` 与 `plan-lint` 把该日志引用当作未知端点（`UNKNOWN_ENDPOINT`）。这是日志引用写法问题，不是真实缺路由。已最小化改写为注册形态 `PUT /api/warehouse/orders/:id/delivery`（语义不变），使 `E_ENDPOINT_UNKNOWN` 只对真实缺失端点报警。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | PC `/warehouse` 点「确认收货」→ 提示「确认失败」，订单仍停在「运输中」；「通过/拒绝」同样失败；「拒绝」即使修好照片也会被后端改写为「通过」并自动退款 |
| trigger | 库管工作台列表行或「扫码验收」弹窗对 `shipped` / `returning` 订单执行确认收货 / 归还验收 |
| root cause | PC 前端两处 PUT 未携带 `photos`（后端自 #1720 起 `binding:"required"`，缺字段=nil→400）；且拍照能力是死代码（弹窗从未打开、只生成 blob URL 未上传）；失败文案被折叠成通用串 |
| test blind spot | `frontend-pc` 无 UI 测试运行时；页面级提交链零用例；「`npm run build` 通过」被当成验收完成，请求体字段缺失不进任何断言 |
| same-class paths | `handleInspectReturn` 的「拒绝」金额缺省（F13）；同页两处序列号 `prompt()`（确认时静默取消）；扫码弹窗三个按钮复用同一 handler（任一修复即全覆盖） |
| fix layer | 前端展示/交互层（PC 组件 + 纯函数载荷）；后端 handler / 模型 / 迁移零改动（D2） |
| red-green | 红：`origin/main` 上两处 PUT 均无 `photos`（R3 前缀锚点），弹窗不存在、拍照弹窗不可达；绿：R1 渲染出照片控件与禁用提示、R2 无照片 0 提交 / 有照片 1 提交 / 拒绝缺金额禁用 / 拒绝带金额提交 500 元 |
| prevention | R1/R2 真实 DOM 证据 + R3 接线断言含两条注入负例 + R4 构建/lint 门；D7 把「拒绝」的金额必填写成可判定断言；Core Update 让 api.md 与实现同批对齐 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 验收弹窗真实 DOM 渲染：标题含订单号、照片控件与「必填，至少 1 张」提示、无照片时提交按钮 disabled、错误 Alert 逐字显示后端文案且无通用兜底串 | `frontend-pc/src/components/OrderAcceptanceModal.jsx`、`scripts/verify-3267.mjs` | `bash scripts/verify-3267.sh r1`（esbuild 打包真实组件 + headless Chromium `--dump-dom` 真实 DOM 渲染） | 修后工作树；夹具：A=delivery 无照片；B=inspect/reject 无照片；C=inspect/pass 带 `errorMessage='参数不合法：照片不能为空'` | PC（Chromium 真实 DOM） | A/B 标题含「确认收货」「归还验收」与订单号；`[data-testid=acceptance-photo-input]` 恰好 1 个；「必填，至少 1 张」可见；无照片时 `okButton.disabled === true` 且页面含「请先至少上传 1 张照片」；C 的 `[data-testid=acceptance-error]` 文本 === `参数不合法：照片不能为空`；全文不含「确认失败」「操作失败」 | `docs/evidence/3267/R1-dom-render.txt` |
| R2 弹窗交互：无照片 0 次提交；选 1 张后提交 1 次且文件数=1；拒绝无金额 disabled、填 500 后提交 1 次且金额=500；取消不提交 | `frontend-pc/src/components/OrderAcceptanceModal.jsx`、`frontend-pc/src/utils/warehouseAcceptance.js`、`scripts/verify-3267.mjs` | `bash scripts/verify-3267.sh r2`（同一 Chromium harness：DataTransfer 注入文件 + 点击 ok/cancel） | 修后工作树；`onSubmit`/`onCancel` 计数桩；步骤：无照片点提交 → 选 1 张点提交 → 切 reject 无金额点提交 → 填 500 点提交 → 取消 | PC（Chromium 真实 DOM） | `onSubmit` 计数：无照片 0、有照片 1（`files.length===1`、`damageAmountYuan===0`）、拒绝缺金额 1（不变）、拒绝带金额 2（增量 1 且 `500`）；`onCancel` 后提交计数不增；渲染期无 JS 异常；负例副本（删除 disabled 门）使无照片提交计数变 1 | `docs/evidence/3267/R2-dom-interaction.txt` |
| R3 页面接线与同类扫描（源码结构断言）：两处 PUT 均经 `buildDeliveryBody`/`buildReturnInspectBody` 且载荷含 `photos`；上传走 `uploadToApi`；死亡拍照弹窗与通用兜底串清零；序列号 `prompt` 数不变；`origin/main` 前缀证明修前两处 PUT 无 photos | `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`、`frontend-pc/src/pages/WarehouseManagement.jsx` | `bash scripts/verify-3267.sh r3`（`node --test` 源码接线断言 + `origin/main` 前缀锚点 + 两条注入负例） | 修后工作树 + 前缀锚点 `origin/main:frontend-pc/src/pages/WarehouseManagement.jsx` | PC（static 接线，UI 行为由 R1/R2 承担） | `R3_PHOTOS_WIRED=2`、`R3_UPLOAD_ENTRY=1`、`R3_DEAD_MODAL=0`、`R3_GENERIC_FALLBACK=0`、`R3_PROMPT_TOTAL=2`、`R3_PREFIX_PHOTOS=0`、`R3_NEG_PHOTOS=1`、`R3_NEG_FALLBACK=1` | `docs/evidence/3267/R3-wiring.txt` |
| R4 PC 构建与 ESLint：`vite build` 通过；三个改动源文件零 `no-undef`；lint 判据可假（注入未定义标识符的临时未跟踪文件必然报错） | `frontend-pc`（构建 + 静态检查，运行时证据见 R1/R2） | `bash scripts/verify-3267.sh r4`（`cd frontend-pc` 后 `npm run build` + `npx eslint` 三文件 + 负例文件） | 修后工作树；Node 22 | PC（构建 + 静态检查） | `R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_ESLINT_FILES=3`、`R4_PLANT_UNDEF=1` | `docs/evidence/3267/R4-build-lint.txt` |

## Input Truth & Tool Preflight

| 项 | 内容 |
|----|------|
| Source of truth（请求契约） | `backend/main.go:718`、`:795` + `backend/handlers/warehouse.go:319-325`、`:514-527`；`docs/spec/api/api.md` §6.15/§6.16 同批对齐（D8）。端点存在性以 `bash scripts/api-endpoint-check.sh --check` 复核（期望 `UNKNOWN=0`、`TOTAL>0`） |
| Source of truth（上传契约） | `backend/main.go:738` → `backend/handlers/api.go:1092-1260`（`{code:20000,data:{url,file_key}}`；图片转 webp）；PC 唯一入口 `frontend-pc/src/utils/upload.js:89-96` |
| Source of truth（错误文案） | `backend/bindmsg/bindmsg.go:123`、`:311`；PC 文案出口 `frontend-pc/src/services/errorMessages.js`（`resolveErrorMessage`）与 `frontend-pc/src/services/apiError.js:57-72`（`userFacingErrorMessage`） |
| Source of truth（条件推导） | `backend/handlers/warehouse.go:534-548`（`damage_amount>0 → damaged`，否则 `good`）；`docs/spec/api/api.md` §6.16 字段表 |
| 差异核对 | F1–F6 与 Issue 描述一致（缺 `photos` → 400）；Issue 未覆盖的第二缺陷 F13 与文档缺口 F15 已写入本计划（D7/D8）；Issue 正文端点写法已按 D10 规范化 |
| 损坏输入拒绝规则 | 无照片 → 拒绝且 0 请求；拒绝分支金额非正数 / 非数字 / 超两位小数 → 拒绝且 0 请求；单次超过 10 张 → 阻止继续添加 |
| 工具 dry-run / 盲区 | (1) esbuild 打包 antd 体积大，`--virtual-time-budget` 需 ≥20000ms，打包失败必须 FAIL 不得 SKIP；(2) Chromium 缺失 → runner exit 2（基础设施错误）；(3) `<input type=file>` 注入依赖 `DataTransfer`（Chromium 支持；若上游改控件形态则 harness 需同步，属已知盲区）；(4) R3 只证明源码形态，不证明运行时行为 → 运行时由 R1/R2 覆盖；(5) `origin/main` 前缀锚点依赖该分支上文件内容，若上游重写该页需同步锚点字符串 |

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 采用 Issue 选项 A（PC 补齐照片链路），不改后端口径；B 属政策变更另立，C 禁止 | Architect | 已锁定（#1720 CLOSED + 移动端已实现，F12/F14）；Owner 若选 B → 另立 Issue 并回 Architect |
| D2 | 后端 handler / 模型 / 迁移零改动；**不**把 `photos` 升级为 `min=1` | Architect | 已锁定（F3：`min=1` 会打断顾客端 0 照片收货）；服务端强制「至少 1 张」见 Out of Scope |
| D3 | `condition` 不进入 PC 载荷，改由 `damage_amount` 推导；拒绝分支金额必填 `> 0` | Architect | 已锁定（F2/F13）；否则「拒绝」被后端改写为 `good`（订单完成 + 退款） |
| D4 | 照片采集用原生 `input[type=file]` + antd `Button` 触发，删除 `getUserMedia`/`ImageCapture` 死代码 | Architect | 已锁定（F8；`ImageCapture` 非标准且桌面常无摄像头）；若 Owner 要求保留实时拍摄 → 另立 Issue |
| D5 | 上传唯一入口 `uploadToApi`（#2181），不得直连 `api.uploadFile` 或 antd `Upload action` | Architect | 已锁定（F9） |
| D6 | 失败文案唯一出口 `resolveErrorMessage` / `userFacingErrorMessage`；通用串「确认失败」「操作失败」清零 | Architect | 已锁定（F5/F6/F11）；R2/R3 各有断言 |
| D7 | R3 采用源码结构断言（static）**仅限接线**；UI 行为必须由 R1/R2 真实 DOM 承担，static 不得替代 | Architect | 已锁定（F16）；若审计要求接线也用 DOM，则需为页面引入组件测试档，另立 Issue |
| D8 | `docs/spec/api/api.md` §6.15 与 `docs/spec/ui/ui.md` 为本单核心文档改动，计划内登记 `[Core Update Required]`（Issue 正文无该章节） | Architect | 已锁定；与 #3238/#3270 已 accept 计划同口径。若审计坚持 Issue 正文必须先有 `## Core Update` → 回 Owner 补正文后重跑 `/analyze` |
| D9 | Issue 正文端点写法规范化（日志行 → `:id`）由 Architect 执行，不改任何语义 | Architect | 已锁定（D10）；否则 `E_ENDPOINT_UNKNOWN` 误报 |
| D10 | 未知检查标签 `status:todo` / `frontend` 按 selector 输出执行并在此登记 | Architect | 已锁定（本轮登记） |

## Out of Scope

- **后端强制「至少 1 张照片」**（`photos` 加 `min=1` 或 handler 内 `len(photos)==0 → 400`）：会打断顾客端（H5/小程序）0 照片确认收货的既有流程；如需强制，先由 Owner 定政策，另立 Issue。
- **顾客端（H5/小程序）0 照片提交的收敛**：`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:203-212` 允许空照片数组通过（F3）；与上一条同一政策口径，本单不动。
- **移动端三处收货/验收实现**（`ReceiveConfirm.jsx` / `StaffReceiveConfirm.jsx` / `ReceivingInterface.jsx`）：已符合 #1720（F12），零改动。
- **后端 `return-inspect` 的逾期费 / 追加物流费 / 补缴结算语义**：PC 不采集这两项（未传即服务端自动计算），本单不扩张。
- **同页两处序列号 `prompt()` 改造为对话框**：与 #3266 的 Out of Scope 一致，本单不新增、不删除（F18）。
- **`/warehouse` 页面的其它交互（导出、筛选、分页、详情弹窗）**：零改动。
- **预生产真机/真浏览器人工复验**（需商户管理员账号 + 真实 `shipped`/`returning` 订单 + 相机/文件选择）：归 `/review` 的部署侧待办，不在本计划证据行内。
- **验收工具/规则零改动**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh`、`scripts/tests/**`。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 真实 `OrderAcceptanceModal`；夹具 A `{mode:'delivery', orderNo:'YL20261208-001', photoCount:0}`；B `{mode:'inspect', decision:'reject', orderNo:'YL20261208-002'}`；C `{mode:'inspect', decision:'pass', errorMessage:'参数不合法：照片不能为空'}` | `node scripts/verify-3267.mjs render`（esbuild 打包 → Chromium `--dump-dom`） | `docs/evidence/3267/R1-dom-render.txt` |
| R2 | 同一组件；`onSubmit`/`onCancel` 计数桩；步骤：无照片提交 → 注入 1 个 `File` 提交 → reject 无金额提交 → 金额 500 提交 → 取消；另跑植入副本（删除 disabled 门） | `node scripts/verify-3267.mjs interact` | `docs/evidence/3267/R2-dom-interaction.txt` |
| R3 | 修后 `WarehouseManagement.jsx` 源码；前缀锚点 `origin/main` 同文件；注入负例 2 个（去掉 `photos` 载荷、恢复通用兜底串） | `node --test frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs` | `docs/evidence/3267/R3-wiring.txt` |
| R4 | 修后 fix commit 工作树；`frontend-pc/src/utils/__plant_3267.js`（含未定义标识符，运行后删除） | `cd frontend-pc && npm run build` + `npx eslint <3 files>` | `docs/evidence/3267/R4-build-lint.txt` |

### Assertions

- **R1**：`R1_CHROME_EXIT=0`、`R1_TITLE=1`（A/B 标题含「确认收货」「归还验收」与各自订单号）、`R1_PHOTO_INPUT=1`、`R1_PHOTO_HINT=1`（「必填，至少 1 张」）、`R1_SUBMIT_DISABLED=1`（无照片时 okButton `disabled`）、`R1_DISABLED_REASON=1`（「请先至少上传 1 张照片」）、`R1_ERROR_ALERT=1`（C 的 `[data-testid=acceptance-error]` 文本逐字等于后端文案）、`R1_GENERIC_FALLBACK=0`、`R1_PLANT_ALERT=1`（删掉 Alert 节点的副本使 `R1_ERROR_ALERT` 判红）。
  - 用户面语义：断言对象是渲染出来的 DOM 控件与文案（运营看到的词），不是源码变量名。
- **R2**：`R2_RENDER_ERRORS=0`、`R2_NOPHOTO_CALLS=0`、`R2_NOPHOTO_DISABLED=1`、`R2_WITH_PHOTO_CALLS=1`、`R2_WITH_PHOTO_FILES=1`、`R2_DELIVERY_AMOUNT=0`、`R2_REJECT_NOAMT_DISABLED=1`、`R2_REJECT_WITH_AMOUNT_CALLS=2`、`R2_REJECT_AMOUNT=500`、`R2_CANCEL_CALLS=0`、`R2_PLANT_GATE=1`（删除 disabled 门的副本使 `R2_NOPHOTO_CALLS` 变 1）。
  - 用户面语义：`R2_REJECT_AMOUNT=500` 证明拒绝分支把员工填的赔偿金额原样交给上层（对应 F13 的 `damage_amount`），不是 0。
- **R3**：`R3_PHOTOS_WIRED=2`、`R3_UPLOAD_ENTRY=1`、`R3_DEAD_MODAL=0`、`R3_GENERIC_FALLBACK=0`、`R3_PROMPT_TOTAL=2`、`R3_PREFIX_PHOTOS=0`、`R3_NEG_PHOTOS=1`、`R3_NEG_FALLBACK=1`。
  - 用户面语义：`R3_PREFIX_PHOTOS=0` 是「修前两处 PUT 都没有 photos」的前缀事实（红），`R3_PHOTOS_WIRED=2` 是「修后两处都有」的绿。
- **R4**：`R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_ESLINT_FILES=3`、`R4_PLANT_UNDEF=1`。

### 负例（必须失败的反例）

| 行 | 反例 | 期望的判红 |
|----|------|-----------|
| R1 | 删除 `Alert data-testid="acceptance-error"` 节点（植入副本） | `R1_ERROR_ALERT` 变 `0` 且 `R1_PLANT_ALERT` 变 `0`，runner FAIL |
| R1 | 把「必填，至少 1 张」说明与 disabled 逻辑一起删掉（植入副本） | `R1_PHOTO_HINT`/`R1_SUBMIT_DISABLED` 变 `0` |
| R2 | 删除 `onOk` 里的 `if (!result.ok) return`（植入副本） | 无照片提交计数变 `1`，`R2_PLANT_GATE` 变 `0` |
| R2 | 拒绝分支允许 0 金额提交（植入副本） | `R2_REJECT_NOAMT_DISABLED` 变 `0` |
| R3 | 把 `photos` 从 delivery 载荷去掉（回归 F5） | `R3_PHOTOS_WIRED` 变 `1` 且 `R3_NEG_PHOTOS` 变 `1` |
| R3 | 恢复 `message.error('确认失败')` 兜底 | `R3_GENERIC_FALLBACK` 变 `1` 且 `R3_NEG_FALLBACK` 变 `1` |
| R4 | 三个改动文件中任一引入未定义标识符 | `R4_ESLINT_UNDEF` 非 `0`；负例文件未报错则 `R4_PLANT_UNDEF` 变 `0` |

### Workload

- Size: M
- Basis: 3 个前端源文件（1 新增组件、1 新增纯函数、1 页改接）+ 2 个 `node --test` 用例文件 + 2 个证据脚本 + 2 个核心文档小改 + 4 条证据行；零 migration、零后端、零新依赖
- Confidence: high

## Dependencies

- 前置：无。收货/验收必须上传照片的口径已在本仓库落地（后端校验已就位，见 F1/F2/F14），本单只消费既有契约，无跨 Issue 依赖。
- 下游：若 Owner 决定在服务端强制「至少 1 张」（Out of Scope 第一条），需另立 Issue 并同步顾客端。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3267.sh r1` | `docs/evidence/3267/R1-dom-render.txt` | `R1_CHROME_EXIT=0`、`R1_TITLE=1`、`R1_PHOTO_INPUT=1`、`R1_PHOTO_HINT=1`、`R1_SUBMIT_DISABLED=1`、`R1_DISABLED_REASON=1`、`R1_ERROR_ALERT=1`、`R1_GENERIC_FALLBACK=0`、`R1_PLANT_ALERT=1` | `R1_SUBMIT_DISABLED=1`、`R1_ERROR_ALERT=1`、`R1_GENERIC_FALLBACK=0` | 删除错误 Alert 节点 → `R1_ERROR_ALERT` 取 0 判红；删除「必填，至少 1 张」与 disabled 门 → `R1_SUBMIT_DISABLED` 取 0 判红 | dev |
| R2 | `bash scripts/verify-3267.sh r2` | `docs/evidence/3267/R2-dom-interaction.txt` | `R2_RENDER_ERRORS=0`、`R2_NOPHOTO_CALLS=0`、`R2_NOPHOTO_DISABLED=1`、`R2_WITH_PHOTO_CALLS=1`、`R2_WITH_PHOTO_FILES=1`、`R2_DELIVERY_AMOUNT=0`、`R2_REJECT_NOAMT_DISABLED=1`、`R2_REJECT_WITH_AMOUNT_CALLS=2`、`R2_REJECT_AMOUNT=500`、`R2_CANCEL_CALLS=0`、`R2_PLANT_GATE=1` | `R2_NOPHOTO_CALLS=0`、`R2_REJECT_AMOUNT=500`、`R2_PLANT_GATE=1` | 删除 disabled 门 → 无照片提交计数变 1 判红；拒绝分支允许 0 金额 → `R2_REJECT_NOAMT_DISABLED` 取 0 判红 | dev |
| R3 | `bash scripts/verify-3267.sh r3` | `docs/evidence/3267/R3-wiring.txt` | `R3_PHOTOS_WIRED=2`、`R3_UPLOAD_ENTRY=1`、`R3_DEAD_MODAL=0`、`R3_GENERIC_FALLBACK=0`、`R3_PROMPT_TOTAL=2`、`R3_PREFIX_PHOTOS=0`、`R3_NEG_PHOTOS=1`、`R3_NEG_FALLBACK=1` | `R3_PHOTOS_WIRED=2`、`R3_GENERIC_FALLBACK=0`、`R3_PREFIX_PHOTOS=0` | 去掉 delivery 载荷的 photos → `R3_PHOTOS_WIRED` 取 1 判红；恢复通用兜底串 → `R3_GENERIC_FALLBACK` 取 1 判红 | dev |
| R4 | `bash scripts/verify-3267.sh r4` | `docs/evidence/3267/R4-build-lint.txt` | `R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_ESLINT_FILES=3`、`R4_PLANT_UNDEF=1` | `R4_BUILD_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_PLANT_UNDEF=1` | 三文件任一未定义标识符 → `R4_ESLINT_UNDEF` 非 0 判红；负例文件未报错 → `R4_PLANT_UNDEF` 取 0 判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3267/R1-dom-render.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3267/R2-dom-interaction.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3267/R3-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3267/R4-build-lint.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Core Update

| 文档 | 章节 | 改法 |
|------|------|------|
| `docs/spec/api/api.md` | §6.15 确认收货（请求体 + 字段表） | 请求体补 `"photos": ["https://…/a.webp"]`；新增字段表两行：`delivered_at`（ISO8601，必填，起租点）、`photos`（string[]，**必填**，收货照片 URL 列表，来源 `POST /api/upload`；缺省 → 400 `参数不合法：照片不能为空`）；说明段补「PC 库管工作台与移动端一致，先上传后打包」 |
| `docs/spec/api/api.md` | §6.16 归还验收 字段表尾注 | 补一句「`photos` 缺失 → 400；`condition` 不再接受前端显式传递，由 `damage_amount` 推导（拒绝必须 `damage_amount > 0`，否则按 `good` 完成订单）」 |
| `docs/spec/ui/ui.md` | §3.12 库管工作台 新增「PC 库管工作台（`/warehouse`）收货 / 验收拍照存档」小节 | 写明：照片必填 ≥1、最多 10 张、未选照片时提交按钮禁用并显示「请先至少上传 1 张照片」；提交时先 `POST /api/upload` 再 `PUT …/delivery` 或 `PUT …/return-inspect`；拒绝分支必须填赔偿金额（`damage_amount`），否则无法提交 |

`AGENTS.md` 的 `## Core Documents` 已含 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md`；本单不改 `docs/spec/features.md` / `docs/spec/permissions.md` / IAM 文档。

## 语义变更：被翻转的既有断言

**无既有自动化断言被翻转**：本单零 `go test` 改动、零既有前端用例覆盖该页（F16）。新增断言均为红→绿：

```bash
grep -rn "photos" frontend-pc/tests   # 修复前零命中（本单新增用例）
grep -rn "确认失败\|操作失败" frontend-pc/src/pages/WarehouseManagement.jsx   # 修复前 2 处（F5/F6），修复后 0
```

唯一「口径翻转」是**文档口径**：`docs/spec/api/api.md` §6.15 原写请求体只有 `delivered_at`（F15），与后端实现（F1）相反；按 D8 以**实现（#1720）为目标口径**同批更新文档，不涉及任何测试断言。

### Files（变更文件清单）

- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `frontend-pc/src/components/OrderAcceptanceModal.jsx`
- `frontend-pc/src/utils/warehouseAcceptance.js`
- `frontend-pc/tests/warehouseAcceptance-3267.test.mjs`
- `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`
- `scripts/verify-3267.mjs`
- `scripts/verify-3267.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/3267/R1-dom-render.txt`
- `docs/evidence/3267/R2-dom-interaction.txt`
- `docs/evidence/3267/R3-wiring.txt`
- `docs/evidence/3267/R4-build-lint.txt`
- `docs/evidence/3267/evidence.json`
- `docs/evidence/3267/pre-ready-3267.json`
- `docs/evidence/3267/plan.md`

## 实施顺序（供 /work）

1. `docs/spec/api/api.md` §6.15/§6.16 + `docs/spec/ui/ui.md` §3.12（D8：先文档、后代码）。
2. `frontend-pc/src/utils/warehouseAcceptance.js` + `frontend-pc/tests/warehouseAcceptance-3267.test.mjs`（先红后绿：无照片 / 空串 / 零金额 / 负金额 / 非数字 / 三位小数 / 超 10 张 / 载荷字段逐字断言）。
3. `frontend-pc/src/components/OrderAcceptanceModal.jsx`（D4）。
4. `frontend-pc/src/pages/WarehouseManagement.jsx` 接线（D5/D6/D7）：六个调用点 + 删除死代码拍照弹窗。
5. `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`（R3 判据 + 两条注入负例 + `origin/main` 前缀锚点）。
6. `scripts/verify-3267.mjs` + `scripts/verify-3267.sh`（r1–r4；首行 `verify_lib_provenance 3267`、末行 `verify_lib_finish 3267`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`）。
7. 生成 `docs/evidence/3267/*` 与 `evidence.json`（post-fix、工作树干净），再跑 `pre-ready-check.sh 3267` 产出 `docs/evidence/3267/pre-ready-3267.json`。

*Model: DeepSeek V4.1 Flash 1017*

