## Accepted Plan (Rev 1)

Issue: #3566 — [Bug][UX] PC 库管工作台归还验收按钮用「通过/拒绝」，应与移动端统一为「无损坏/有损坏」
Checks-Index: v1

Tags: bug, code:js, frontend-ux, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,size:S" --files "frontend-pc/src/pages/WarehouseManagement.jsx,frontend-pc/src/components/OrderAcceptanceModal.jsx,frontend-pc/tests/warehouseTerminology-3566.test.mjs,scripts/verify-3566.mjs,scripts/verify-3566.sh,docs/spec/ui/ui.md,docs/cases/lease.md,docs/cases/cases.md,docs/evidence/3566/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> 说明：`frontend-diag` 由 `bug` 标签选中，但本单不是 JS 运行时错误/白屏（无 Console 报错请求，Issue 是固定文案术语不一致），只执行其最小步骤：确认无运行时报错，直接走既有组件渲染验证；`api-path-check` 只确认本轮不新增/不修改任何 API URL（仅保留既有 `/warehouse/orders`、`/upload`、`/warehouse/orders/:id/return-inspect` 调用，无双前缀/无新增端点）。`WARN:CHECK_UNKNOWN_TAG size:S` 属规模/流程标签（登记于 Decision Lock D-7）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤登记于 `## Input Truth & Tool Preflight`。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md` §3.12 PC 库管工作台术语与按钮规格，以及用例文档 `docs/cases/lease.md`、`docs/cases/cases.md` 的归还验收控件术语；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `5711ec142`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | PC 库管工作台 `returning` 行操作按钮当前文案为「通过」/「拒绝」，分别调用 `startInspect(record, 'pass')` / `startInspect(record, 'reject')` | `frontend-pc/src/pages/WarehouseManagement.jsx:510-526` |
| 2 | 同页「扫码验收」弹窗 `returning` 动作按钮同样为「通过」/「拒绝」，同样保留 SN Tooltip 与禁用逻辑 | `frontend-pc/src/pages/WarehouseManagement.jsx:744-766` |
| 3 | 归还验收弹窗当前两分支标题都为「归还验收」，提交按钮分别为「确认验收通过」与「提交定损」，文案未标明无损坏/有损坏分支；弹窗内部无「拒绝」字样 | `frontend-pc/src/components/OrderAcceptanceModal.jsx:18-24,120-130` |
| 4 | 提交成功提示当前为：验收通过（无短款分支 = `验收通过`；短款分支 = `验收通过，待顾客补缴 ¥…，补缴完成后订单自动完成`），有损坏 = `已提交定损，等待顾客确认`；移动端同业务无损坏成功提示为 `验收通过，结算退款已自动发起` / `已发起结算，待顾客补缴 ¥…，补缴完成后订单自动完成` | `frontend-pc/src/pages/WarehouseManagement.jsx:355-370`；`frontend-mobile/src/pages/ReceivingInterface.jsx:143-153` |
| 5 | 移动端归还验收使用「无损坏」/「有损坏」切换控件（`ReceivingInterface.jsx` 与 `StaffReceiveConfirm.jsx`），与 Issue 所述一致 | `frontend-mobile/src/pages/ReceivingInterface.jsx:258-271`；`frontend-mobile/src/pages/StaffReceiveConfirm.jsx:201-219` |
| 6 | 既有 PC 验收接线/校验测试（#3267）存在且必须保持通过：`warehouseAcceptance-3267.test.mjs` 覆盖 `validateAcceptance`/载荷构造；`warehouseAcceptanceWiring-3267.test.mjs` 覆盖两处 PUT 载荷含 `photos`、唯一上传入口、dead modal=0、generic fallback=0、prompt 数=2、modal 接线；不检查按钮文案 | `frontend-pc/tests/warehouseAcceptance-3267.test.mjs`；`frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs` |
| 7 | `docs/spec/ui/ui.md` §3.12 的 PC 库管工作台小节当前写「归还验收-拒绝」「按钮文案：确认收货 / 确认验收通过 / 提交定损」，未登记 `returning` 行/扫码按钮的「无损坏/有损坏」术语 | `docs/spec/ui/ui.md:3260-3270` |
| 8 | `docs/cases/lease.md` L-01 seq6 / L-04 seq1 的 PC 控制项仍写 `条件选择(good/damaged)` / `条件选择`（未统一为无损坏/有损坏）；`docs/cases/cases.md` 全链路未写 PC 库管工作台按钮术语 | `docs/cases/lease.md:263-280,456-468`；`docs/cases/cases.md:1719-1732` |
| 9 | 既有端点均已注册，本单不新增/不改路由/载荷：`GET /api/warehouse/orders`、`POST /api/upload`、`PUT /api/warehouse/orders/:id/return-inspect`、`PUT /api/warehouse/orders/:id/delivery` | `backend/main.go:726-731,748,811`；`bash scripts/api-endpoint-check.sh --extract` |
| 10 | 内部状态值 `pass` / `reject` 与 API `return-inspect` 载荷（`damage_amount=0` 表示无损坏、`>0` 表示有损坏）保持不变；本单只改用户可见文案与文档/测试 | `frontend-pc/src/utils/warehouseAcceptance.js:100-155`；`backend/handlers/warehouse.go`（`InspectReturn`） |

## 变更设计（实现前锁定）

### D1 PC 库管工作台归还验收按钮统一为「无损坏」/「有损坏」

- `frontend-pc/src/pages/WarehouseManagement.jsx` `returning` 行操作列：
  - 主按钮文案改为 `无损坏`（`type="primary"`，`onClick={() => startInspect(record, 'pass')}`）；
  - 危险按钮文案改为 `有损坏`（`danger`，`onClick={() => startInspect(record, 'reject')}`）；
  - 顺序、size、事件参数与内部 `decision` 值保持不变；不再出现单独作为动作文案的 `通过`/`拒绝`。
- 同页扫码验收弹窗 `scanOrder.status === 'returning'` 分支按钮同步改为 `无损坏` / `有损坏`（仍调用 `startInspect(scanOrder, 'pass', scanSn, true)` / `startInspect(scanOrder, 'reject', scanSn, true)`），保留「缺少乐器序列号，请在列表行补录后验收」Tooltip 与 `disabled={!hasSn}`。

### D2 验收弹窗标题与提交按钮按分支统一术语

- `frontend-pc/src/components/OrderAcceptanceModal.jsx` `MODE_COPY`：
  - `delivery`: `{ title: '确认收货', okText: '确认收货' }`（保持不变）；
  - `inspectPass`: `{ title: '归还验收（无损坏）', okText: '确认验收通过' }`；
  - `inspectReject`: `{ title: '归还验收（有损坏）', okText: '提交定损' }`。
- 弹窗标题渲染仍为 `${copy.title} · ${orderNo}`，因此实际显示 `归还验收（无损坏） · <订单号>` / `归还验收（有损坏） · <订单号>`；取消按钮 `取消`、照片必填、有损坏赔偿金额/损坏描述字段、按钮禁用条件与载荷构造逻辑均保持不变，不新增/删除字段。
- 弹窗/组件内不得出现「拒绝」作为动作文案；内部 `decision` prop 仍为 `pass`/`reject`。

### D3 提交成功提示统一为无损坏结算/有损坏定损口径

- `frontend-pc/src/pages/WarehouseManagement.jsx` `submitAcceptance` 成功分支：
  - `isDelivery` → `收货确认成功`（保持不变）；
  - `decision === 'pass'`：
    - 响应 `data.shortfall_amount > 0` → `已发起结算，待顾客补缴 ¥${formatCents(shortfall)}，补缴完成后订单自动完成`；
    - 否则 → `验收通过，结算退款已自动发起`；
  - `decision === 'reject'` → `已提交定损，等待顾客确认`（保持不变）。
- 失败 Alert/后端 message 透传、`uploadToApi` 唯一上传入口、`buildReturnInspectBody`/`buildDeliveryBody` 载荷、`closeScanOnSuccess` 关闭扫码弹窗逻辑均不变。

### D4 回归测试与证据

- 新增 `frontend-pc/tests/warehouseTerminology-3566.test.mjs`（`node --test` 静态回归守卫，含注入负例）：断言 `WarehouseManagement.jsx` 列表行/扫码弹窗 returning 分支包含 `无损坏`/`有损坏` 且不再包含 `通过`/`拒绝` 动作文案；断言 `OrderAcceptanceModal.jsx` 含 `归还验收（无损坏）`/`归还验收（有损坏）`、`确认验收通过`/`提交定损` 且无「拒绝」文案；对源码做旧文案（把 无损坏→通过、有损坏→拒绝、恢复通用标题）的注入副本时必须判红。既有 `warehouseAcceptance-3267.test.mjs` 与 `warehouseAcceptanceWiring-3267.test.mjs` 保持通过且不改语义。
- 新增 `scripts/verify-3566.mjs`（esbuild 打包真实 PC 组件 + headless Chromium 真实 render/DOM 交互，沿用 `scripts/verify-3267.mjs` 的 Chromium 查找与 fetch stub 模式）与 `scripts/verify-3566.sh`（`r1`–`r5`，source `scripts/verify-lib.sh`，首行 provenance，末行 `verify_lib_finish 3566` 对账；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`）：
  - `list-scan`：渲染真实 `WarehouseManagement`（mock `GET /api/warehouse/orders` 返回一条 `returning` 订单），断言列表行按钮显示 `无损坏`/`有损坏` 且无动作文案 `通过`/`拒绝`；点击「扫码验收」、输入订单号并查询后断言扫码弹窗 returning 动作按钮同为 `无损坏`/`有损坏` 且无旧文案；同时用旧标签夹具（通过/拒绝）验证同一 DOM 判据会判红；
  - `modal`：渲染真实 `OrderAcceptanceModal`（`mode='inspect'` 的 `pass`/`reject` 两支），断言标题含 `归还验收（无损坏）`/`归还验收（有损坏）`、主按钮 `确认验收通过`/`提交定损`、`reject` 显示赔偿金额/损坏描述而 `pass` 不显示、两分支均无「拒绝」文案；用旧通用标题夹具（无分支后缀）验证判据会判红；
  - `interact`：渲染真实 `WarehouseManagement`，stub `window.prompt` 返回 `SN123`，mock `/api/upload` 返回 `{code:20000,data:{url:'https://cdn/3566.webp'}}`，mock `return-inspect` 分别返回无短款/有短款成功；注入 1 张照片后点击 `无损坏` 提交，断言 PUT body `damage_amount=0`、`photos` 长度 1，且成功提示为 `验收通过，结算退款已自动发起`（有短款场景为 `已发起结算，待顾客补缴 ¥12.34，补缴完成后订单自动完成`）；点击 `有损坏` 输入金额 `500` 后提交，断言 body `damage_amount=500` 且成功提示 `已提交定损，等待顾客确认`；用旧成功文案（不含结算说明的 `验收通过`）验证提示判据会判红。
- 证据 runner 必须输出合同约定 token，且每行带一条可判红负例；`r5` 额外运行 PC `vite build`、改动 PC 文件定向 ESLint（`no-undef=0`）、`node --test` 定向测试（新静态测试 + #3267 两个测试）及 `cd backend && go build ./...` 编译冒烟。

### D5 文档同步

见 `## Core Update`：更新 `docs/spec/ui/ui.md`、`docs/cases/lease.md`、`docs/cases/cases.md`，统一写明 `returning` 行/扫码按钮为「无损坏」/「有损坏」、弹窗标题与提交按钮按分支区分、成功提示口径，并移除 PC 小节旧「归还验收-拒绝」表述。文档口径以本单 `target_semantics` 为准；旧「通过/拒绝」仅作为被替换的历史基线说明，不得作为现行按钮文案。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| PC 库管工作台 `returning` 行按钮显示「通过」/「拒绝」，与移动端「无损坏」/「有损坏」不一致 | 打开 `/warehouse` 列表存在 `returning` 状态订单 | #2634/#3267 保留旧 `pass/reject` 验收动作按钮文案，未按业务语义命名 | #3267 测试只断言照片/载荷/接线，未断言用户可见动作文案 | 列表行 actions、扫码验收弹窗 returning 分支 | PC 页面按钮文案 + 文案静态回归测试 | R1 真实 DOM 先红（旧文案命中）后绿（新文案无旧文案） | 新增 `warehouseTerminology-3566.test.mjs` 静态守卫 + R1 DOM 证据 |
| 扫码验收弹窗 returning 动作仍用「通过」/「拒绝」 | 扫码验收定位到 `returning` 订单 | 同一旧 `startInspect` 动作在两处入口共用旧标签，改一处漏另一处 | 既有测试未覆盖扫码弹窗按钮文案 | 扫码弹窗 returning 分支、列表行分支 | `WarehouseManagement.jsx` 两处文案 + R1 扫描两入口 | R1 同时断言 list 与 scan DOM，旧标签负例判红 | R1 双入口 fixture + 负例注入检查 |
| 归还验收弹窗标题两分支都写「归还验收」，用户无法确认当前选择 | 点击无损坏/有损坏打开 `OrderAcceptanceModal` | `MODE_COPY` 两分支 title 相同，未携带无损坏/有损坏语义 | #3267 R1 只断言错误 Alert/照片控件，未断言标题分支 | `inspectPass`/`inspectReject` 两个分支 | `OrderAcceptanceModal.jsx` copyFor/MODE_COPY | R2 旧通用标题夹具判红、新标题 DOM 判绿 | R2 DOM 标题断言 + 静态测试标题断言 |
| 无损坏成功后提示仅「验收通过」，未体现自动结算，和有损坏提示口径不成体系 | 归还验收无损坏且无短款提交成功 | 成功提示沿用旧简写，未对齐移动端 `验收通过，结算退款已自动发起` | #3267 R2 只断言请求次数/金额，未断言成功 toast 文案 | 无短款成功提示、短款成功提示、有损坏成功提示 | `WarehouseManagement.submitAcceptance` 成功分支 + R3 交互 | R3 旧提示负例判红、三种成功场景 DOM 判绿 | R3 真实提交交互断言三类成功文案 |
| 无损坏有短款时成功提示与无短款写法混杂，未统一「已发起结算」口径 | 归还验收无损坏但后端返回 `shortfall_amount > 0` | 旧实现把 `验收通过` 与补缴后缀拼接，语义与移动端不一致 | 无短款/有短款分支未被交互测试覆盖 | `submitAcceptance` pass 的 shortfall 分支 | 同一成功提示分支改为 `已发起结算，待顾客补缴…` | R3 shortfall fixture 断言新文案，旧文案判红 | R3 mock 两种 shortfall 返回 + token 断言 |
| 文档仍写「归还验收-拒绝」「条件选择(good/damaged)」，与 UI 术语漂移 | 阅读 `docs/spec/ui/ui.md` §3.12 或 `docs/cases/lease.md` | UI 文案变更未同步规格/用例文档 | 文档无术语一致性检查 | ui.md PC 小节、lease.md L-01/L-04、cases.md 全链路 | 三份文档同步 + R4 静态断言 | R4 旧术语存在时判红、新术语齐备判绿 | R4 文档 token + 静态负例检查 |
| 若把内部 `decision` 值 `pass`/`reject` 或 API 字段一并改动，会破坏 #3267 载荷/后端语义 | 仅替换用户文案时误改 `buildReturnInspectBody` 入参或 `damage_amount` 推导 | 文案与契约值混在一起，缺少边界说明 | 旧用例断言载荷字段，但缺少「文案改动不改变载荷」的交互校验 | `startInspect` 调用参数、`buildReturnInspectBody`、上传/请求链路 | D3 明确保留内部值；R3 断言 PUT body 仍为 `damage_amount=0/500` 与 photos | R3 通过交互断言 payload（0/500）与成功文案同时成立 | R3 token 锁定 payload + 既有 #3267 回归测试继续运行 |
| 只在单测/源码 grep 证明文案，未验证真实渲染，旧文案可残留或被 antd Modal 标题渲染覆盖 | 仅改源码但未渲染真实组件/页面 | 缺少用户面 DOM 证据 | 源码静态断言可能漏掉组件外/动态拼接文案 | 列表按钮、扫码按钮、Modal 标题/okText、toast | 真实 esbuild+Chromium DOM harness (`verify-3566.mjs`) | R1/R2/R3 Chromium 渲染在修前 fail、修后 pass | R1–R3 均走真实 DOM 证据，R5 保留静态负例兜底 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 列表行与扫码验收弹窗 returning 按钮统一为「无损坏」/「有损坏」，真实 DOM 渲染无旧文案 | `frontend-pc/src/pages/WarehouseManagement.jsx`、`scripts/verify-3566.mjs` | `bash scripts/verify-3566.sh r1`（esbuild 打包真实 `WarehouseManagement` + headless Chromium 真实 render/DOM；mock `GET /api/warehouse/orders` 返回 returning 订单并驱动扫码查询） | `returning` 订单在列表与扫码弹窗两个入口 | PC Chromium 真实 DOM | 列表行出现 `无损坏`/`有损坏` 按钮且不再出现动作文案 `通过`/`拒绝`；扫码验收弹窗 returning 动作同样为 `无损坏`/`有损坏` 且无旧文案；旧标签夹具被同一判据判红；`R1_RENDER_ERRORS=0` | `bash scripts/verify-3566.sh r1` → `docs/evidence/3566/R1-list-scan-labels.txt` |
| R2 归还验收弹窗标题/提交按钮按无损坏与有损坏分支统一，真实 DOM 渲染 | `frontend-pc/src/components/OrderAcceptanceModal.jsx`、`scripts/verify-3566.mjs` | `bash scripts/verify-3566.sh r2`（esbuild 打包真实 `OrderAcceptanceModal` + headless Chromium 真实 render/DOM，pass/reject 两分支） | `mode='inspect'` 且 `decision='pass'` / `decision='reject'` | PC Chromium 真实 DOM | `pass` 标题含 `归还验收（无损坏）`、主按钮 `确认验收通过`、不显示赔偿金额字段；`reject` 标题含 `归还验收（有损坏）`、主按钮 `提交定损`、显示赔偿金额/损坏描述；两分支均无「拒绝」文案；旧通用标题夹具判红；`R2_RENDER_ERRORS=0` | `bash scripts/verify-3566.sh r2` → `docs/evidence/3566/R2-modal-copy.txt` |
| R3 无损坏/有损坏提交成功提示统一（无短款、短款、有损坏），真实 DOM 交互且载荷语义不变 | `frontend-pc/src/pages/WarehouseManagement.jsx`、`frontend-pc/src/components/OrderAcceptanceModal.jsx`、`scripts/verify-3566.mjs` | `bash scripts/verify-3566.sh r3`（esbuild 打包真实 `WarehouseManagement` + headless Chromium 真实 render/DOM 点击与文件注入；mock upload/return-inspect） | 点击 `无损坏` 无短款、`无损坏` 有短款、`有损坏` 输入 500 三种提交 | PC Chromium 真实 DOM | `无损坏` PUT body `damage_amount=0`、`photos` 长度 1，成功提示 `验收通过，结算退款已自动发起`；有短款成功提示 `已发起结算，待顾客补缴 ¥12.34，补缴完成后订单自动完成`；`有损坏` body `damage_amount=500`，成功提示 `已提交定损，等待顾客确认`；旧无结算说明的成功文案被判红；`R3_RENDER_ERRORS=0` | `bash scripts/verify-3566.sh r3` → `docs/evidence/3566/R3-success-payload.txt` |
| R4 核心文档规格与用例术语同步，旧「归还验收-拒绝/条件选择」表述清除 | `docs/spec/ui/ui.md`、`docs/cases/lease.md`、`docs/cases/cases.md`、`scripts/verify-3566.sh` | `bash scripts/verify-3566.sh r4`（静态 grep/断言脚本检查文档真身与注入旧文案负例） | fix commit 后干净工作树 | docs（Markdown 静态断言） | `ui.md` 含 `无损坏`/`有损坏` 按钮、`归还验收（无损坏）`/`归还验收（有损坏）` 标题、`确认验收通过`/`提交定损`、三种成功提示口径，且不再含 `归还验收-拒绝`；`lease.md` 含 `无损坏/有损坏` 术语；`cases.md` 含 PC 库管工作台术语；旧文案夹具判红 | `bash scripts/verify-3566.sh r4` → `docs/evidence/3566/R4-docs-static.txt` |
| R5 构建/lint/回归验证：PC vite build、ESLint no-undef、定向 `node --test`、Go 编译冒烟，含注入负例 | `scripts/verify-3566.sh` | `bash scripts/verify-3566.sh r5`（PC `vite build` + 定向 ESLint + 定向 `node --test` + `cd backend && go build ./...`） | fix commit 后干净工作树（Node 22; Vite; Go; 定向测试） | PC build/lint + 后端编译冒烟 + 测试回归 | PC build exit 0；改动 PC 文件 ESLint `no-undef=0` 且 exit 0；定向 `node --test`（3 文件）exit 0；Go `go build ./...` exit 0；植入未定义标识符的 ESLint 负例被识别 | `bash scripts/verify-3566.sh r5` → `docs/evidence/3566/R5-build-lint-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | Chromium DOM 渲染真实 `WarehouseManagement`；fetch stub：`GET /api/warehouse/orders` 返回 1 条 `returning` 订单（`order_no=YL20261217-001`、`instrument_sn=SN123`）；点击「扫码验收」、输入订单号并触发查询；另有旧标签夹具（`通过`/`拒绝`）用于判据自证 | `bash scripts/verify-3566.sh r1`（`node scripts/verify-3566.mjs list-scan` → headless Chromium） | `docs/evidence/3566/R1-list-scan-labels.txt`（文本：provenance + token + RESULT） | `R1_CHROME_EXIT=0` `R1_RENDER_ERRORS=0` `R1_LIST_NODAMAGE=1` `R1_LIST_DAMAGE=1` `R1_LIST_OLD_PASS=0` `R1_LIST_OLD_REJECT=0` `R1_SCAN_NODAMAGE=1` `R1_SCAN_DAMAGE=1` `R1_SCAN_OLD_PASS=0` `R1_SCAN_OLD_REJECT=0` `R1_NEG_OLD_LABEL=1`；末行 `RESULT: PASS` | 列表或扫码仍显示动作文案 `通过`/`拒绝` → 对应 old/present token 不为期望值而判红；旧标签夹具未被判红 → `R1_NEG_OLD_LABEL` 变 0；渲染抛错 → `R1_RENDER_ERRORS` 非 0 |
| R2 | Chromium DOM 渲染真实 `OrderAcceptanceModal`：A `{open:true,mode:'inspect',decision:'pass',orderNo:'YL20261217-001',onSubmit}`；B `{open:true,mode:'inspect',decision:'reject',orderNo:'YL20261217-001',onSubmit}`；旧通用标题副本作为负例 | `bash scripts/verify-3566.sh r2`（`node scripts/verify-3566.mjs modal` → headless Chromium） | `docs/evidence/3566/R2-modal-copy.txt` | `R2_CHROME_EXIT=0` `R2_RENDER_ERRORS=0` `R2_PASS_TITLE=1` `R2_PASS_OKTEXT=1` `R2_PASS_NO_DAMAGE_FIELD=1` `R2_REJECT_TITLE=1` `R2_REJECT_OKTEXT=1` `R2_REJECT_DAMAGE_FIELD=1` `R2_OLD_REJECT_LABEL=0` `R2_NEG_GENERIC_TITLE=1`；末行 `RESULT: PASS` | 标题缺少 `（无损坏）`/`（有损坏）` → corresponding title token 0；主按钮文案缺失或仍为拒绝 → okText token 0 / old label 非 0；旧通用标题未被判红 → `R2_NEG_GENERIC_TITLE` 变 0；渲染抛错 → `R2_RENDER_ERRORS` 非 0 |
| R3 | Chromium DOM 渲染真实 `WarehouseManagement`；fetch stub：list 返回 returning 订单，upload 返回 `{code:20000,data:{url:'https://cdn/3566.webp'}}`，return-inspect 分别返回 `{code:20000,data:{shortfall_amount:0}}`、`{code:20000,data:{shortfall_amount:1234}}`（按分展示 ¥12.34 口径需核对 `formatCents` 输出，fixture 设计与 runner 一致）、有损坏返回 `{code:20000,data:{}}`；prompt stub 返回 `SN123`；注入 1 个 `File` | `bash scripts/verify-3566.sh r3`（`node scripts/verify-3566.mjs interact` → headless Chromium） | `docs/evidence/3566/R3-success-payload.txt` | `R3_CHROME_EXIT=0` `R3_RENDER_ERRORS=0` `R3_NODAMAGE_PAYLOAD_ZERO=1` `R3_DAMAGE_PAYLOAD_AMOUNT=1` `R3_NODAMAGE_SUCCESS_COPY=1` `R3_SHORTFALL_SUCCESS_COPY=1` `R3_DAMAGE_SUCCESS_COPY=1` `R3_NEG_OLD_SUCCESS=1`；末行 `RESULT: PASS` | `无损坏` body 的 `damage_amount` 非 0 或 photos 缺失 → `R3_NODAMAGE_PAYLOAD_ZERO` 变 0；有损坏金额非 500 → `R3_DAMAGE_PAYLOAD_AMOUNT` 变 0；成功文案仍为旧 `验收通过`/缺少结算或定损口径 → 对应 copy token 变 0；旧成功文案未被判红 → `R3_NEG_OLD_SUCCESS` 变 0 |
| R4 | 修后三份文档真身（`docs/spec/ui/ui.md` §3.12、`docs/cases/lease.md` L-01/L-04、`docs/cases/cases.md` 退定损链路）；注入旧文案样本（含 `归还验收-拒绝`）作负例 | `bash scripts/verify-3566.sh r4`（静态 grep/python 断言） | `docs/evidence/3566/R4-docs-static.txt` | `R4_UI_SPEC_TERMS=1` `R4_UI_SPEC_MODAL=1` `R4_UI_SPEC_SUCCESS=1` `R4_UI_SPEC_OLD_REMOVED=1` `R4_LEASE_CASE_TERMS=1` `R4_CASES_TERMS=1` `R4_NEG_OLD_TERM=1`；末行 `RESULT: PASS` | 任一文档缺少新术语 → 对应 token 变 0；`ui.md` 仍含 `归还验收-拒绝` → `R4_UI_SPEC_OLD_REMOVED` 变 0；旧文案注入样本未被判红 → `R4_NEG_OLD_TERM` 变 0 |
| R5 | fix commit 后干净工作树；Node 22、PC 依赖、Go 模块可用；定向测试三文件（`warehouseTerminology-3566.test.mjs`、`warehouseAcceptance-3267.test.mjs`、`warehouseAcceptanceWiring-3267.test.mjs`）；ESLint 植入文件 `frontend-pc/src/utils/__plant_3566.js`（运行后删除） | `bash scripts/verify-3566.sh r5` | `docs/evidence/3566/R5-build-lint-regression.txt` | `R5_PC_BUILD_EXIT=0` `R5_ESLINT_UNDEF=0` `R5_ESLINT_EXIT=0` `R5_NODE_TEST_EXIT=0` `R5_GO_BUILD_EXIT=0` `R5_PLANT_UNDEF=1`；末行 `RESULT: PASS` | build 失败 → `R5_PC_BUILD_EXIT` 非 0；改动 PC 文件出现未定义变量 → `R5_ESLINT_UNDEF` 非 0；定向测试失败 → `R5_NODE_TEST_EXIT` 非 0；Go 编译失败 → `R5_GO_BUILD_EXIT` 非 0；植入文件未触发 lint → `R5_PLANT_UNDEF` 变 0 |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3566.sh r1` | `docs/evidence/3566/R1-list-scan-labels.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_CHROME_EXIT=0` `R1_RENDER_ERRORS=0` `R1_LIST_NODAMAGE=1` `R1_LIST_DAMAGE=1` `R1_LIST_OLD_PASS=0` `R1_LIST_OLD_REJECT=0` `R1_SCAN_NODAMAGE=1` `R1_SCAN_DAMAGE=1` `R1_SCAN_OLD_PASS=0` `R1_SCAN_OLD_REJECT=0` `R1_NEG_OLD_LABEL=1` | 11 个 token 取上述值 | 列表或扫码仍出现动作文案 `通过`/`拒绝` → old/present token 不符判红；旧标签夹具未被判红 → `R1_NEG_OLD_LABEL` 变 0；渲染抛错 → `R1_RENDER_ERRORS` 非 0 | dev |
| R2 | `bash scripts/verify-3566.sh r2` | `docs/evidence/3566/R2-modal-copy.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_CHROME_EXIT=0` `R2_RENDER_ERRORS=0` `R2_PASS_TITLE=1` `R2_PASS_OKTEXT=1` `R2_PASS_NO_DAMAGE_FIELD=1` `R2_REJECT_TITLE=1` `R2_REJECT_OKTEXT=1` `R2_REJECT_DAMAGE_FIELD=1` `R2_OLD_REJECT_LABEL=0` `R2_NEG_GENERIC_TITLE=1` | 10 个 token 取上述值 | 标题缺分支后缀 → title token 变 0；提交按钮缺失/仍为拒绝 → okText token 变 0/old label 非 0；旧通用标题未判红 → `R2_NEG_GENERIC_TITLE` 变 0；渲染抛错 → `R2_RENDER_ERRORS` 非 0 | dev |
| R3 | `bash scripts/verify-3566.sh r3` | `docs/evidence/3566/R3-success-payload.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_CHROME_EXIT=0` `R3_RENDER_ERRORS=0` `R3_NODAMAGE_PAYLOAD_ZERO=1` `R3_DAMAGE_PAYLOAD_AMOUNT=1` `R3_NODAMAGE_SUCCESS_COPY=1` `R3_SHORTFALL_SUCCESS_COPY=1` `R3_DAMAGE_SUCCESS_COPY=1` `R3_NEG_OLD_SUCCESS=1` | 8 个 token 取上述值 | 无损坏 body `damage_amount` 非 0 或 photos 缺失 → payload token 变 0；成功文案未按无损坏结算/有损坏提交定损口径 → copy token 变 0；旧成功文案未判红 → `R3_NEG_OLD_SUCCESS` 变 0；渲染抛错 → `R3_RENDER_ERRORS` 非 0 | dev |
| R4 | `bash scripts/verify-3566.sh r4` | `docs/evidence/3566/R4-docs-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_UI_SPEC_TERMS=1` `R4_UI_SPEC_MODAL=1` `R4_UI_SPEC_SUCCESS=1` `R4_UI_SPEC_OLD_REMOVED=1` `R4_LEASE_CASE_TERMS=1` `R4_CASES_TERMS=1` `R4_NEG_OLD_TERM=1` | 7 个 token 取上述值 | 文档缺任一术语 → 对应 token 变 0；`ui.md` 仍含 `归还验收-拒绝` → `R4_UI_SPEC_OLD_REMOVED` 变 0；旧文案样本未判红 → `R4_NEG_OLD_TERM` 变 0 | dev |
| R5 | `bash scripts/verify-3566.sh r5` | `docs/evidence/3566/R5-build-lint-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_PC_BUILD_EXIT=0` `R5_ESLINT_UNDEF=0` `R5_ESLINT_EXIT=0` `R5_NODE_TEST_EXIT=0` `R5_GO_BUILD_EXIT=0` `R5_PLANT_UNDEF=1` | 6 个 token 取上述值 | build/eslint/test/go build 失败 → 对应 exit token 非 0；未定义变量未被 lint 检出 → `R5_ESLINT_UNDEF` 非 0；植入负例未报错 → `R5_PLANT_UNDEF` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3566/R1-list-scan-labels.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3566/R2-modal-copy.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3566/R3-success-payload.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3566/R4-docs-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3566/R5-build-lint-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3566/pre-ready-3566.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `5711ec142`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| 本单 Owner 反馈 | Issue #3566 正文（2026-12-17）：PC 库管工作台 returning 行「通过/拒绝」与移动端「无损坏/有损坏」不一致；要求按钮/弹窗/提交/成功提示统一并同步文档与回归测试 | `gh issue view 3566 --json title,body`；本计划 D1–D5 |
| 现有 UI 文案真值 | `frontend-pc/src/pages/WarehouseManagement.jsx:355-370,510-526,744-766`；`frontend-pc/src/components/OrderAcceptanceModal.jsx:18-24,120-130` | 见 `## 现状核对` 行 1–4 |
| 移动端业务术语真值 | `frontend-mobile/src/pages/ReceivingInterface.jsx:143-153,258-271`；`frontend-mobile/src/pages/StaffReceiveConfirm.jsx:201-219`（无损坏/有损坏；验收通过自动结算/已提交定损） | `sed` 读取源码行；本单不改移动端 |
| 既有回归测试契约 | `frontend-pc/tests/warehouseAcceptance-3267.test.mjs`（校验/载荷）；`frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`（照片接线/上传入口/旧死弹窗清零/prompt 数 2） | 本单新增静态术语测试，不改写 #3267 测试断言语义；R5 同时运行 |
| 端点权威 | `backend/main.go:726-731,748,811`；`bash scripts/api-endpoint-check.sh --extract` | 端点表见下；本单零新增/修改端点，仅改前端文案与文档 |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/verify-3267.sh`、`scripts/verify-3267.mjs` | 新 runner 必须 source verify-lib、首行 provenance、末行 `verify_lib_finish` 对账；重命令经 heavy-run；token 唯一源为本计划合同 |
| 渲染工具 | `frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js`；Chromium（沿用 `verify-3267.mjs` 的 `findChrome`） | 缺失 Chromium/Node22/依赖 → exit 2 基础设施错误，不得当 PASS |
| 文档权威 | `docs/spec/ui/ui.md` §3.12（PC 库管工作台）、`docs/cases/lease.md` L-01/L-04、`docs/cases/cases.md` 退定损链路 | 逐段更新并在 `## Core Update` 登记；旧「通过/拒绝」仅作为历史基线注记 |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/warehouse/orders` | `backend/main.go:726` | 列表/扫码验收读取（既有，fixture mock，不改请求） |
| `POST /api/upload` | `backend/main.go:748` | 收货/验收照片上传（既有，唯一入口 `uploadToApi`，不改） |
| `PUT /api/warehouse/orders/:id/return-inspect` | `backend/main.go:728` | 归还验收提交（既有，载荷构造器/字段语义不变，`damage_amount=0` 无损坏、`>0` 有损坏） |
| `PUT /api/warehouse/orders/:id/delivery` | `backend/main.go:811` | 确认收货提交（既有，本单不改其文案/载荷） |

`api-endpoint-check.sh --check` 对本计划全部端点必须 `UNKNOWN=0` 且 `TOTAL>0`；本单不新增任何端点。

**差异核对与损坏输入拒绝**

- 术语唯一真值：归还验收动作按钮 = `无损坏` / `有损坏`；弹窗标题 = `归还验收（无损坏）` / `归还验收（有损坏）`；弹窗主按钮 = `确认验收通过` / `提交定损`；成功提示 = 无短款 `验收通过，结算退款已自动发起`、有短款 `已发起结算，待顾客补缴 ¥…，补缴完成后订单自动完成`、有损坏 `已提交定损，等待顾客确认`。任一端出现动作文案 `通过`/`拒绝`（作为按钮或标题）→ 判红。
- 语义边界：内部 `decision` 值仍为 `pass`/`reject`；`buildReturnInspectBody` 的 `damage_amount` 推导（pass=0、reject>0）与照片必填规则、`uploadToApi` 唯一入口、`condition` 不进载荷等 #3267 契约保持不变；不得为了改文案修改后端或 API 字段。
- 文档断言宽松度：`docs/spec/ui/ui.md` 的 `归还验收-拒绝` 必须清除（改为 `归还验收-有损坏` 或等义标题）；`docs/cases/lease.md` 的 PC 控件需出现 `无损坏`/`有损坏`（允许 `无损坏/有损坏` 连写）；`cases.md` 需在退定损链路提到 PC 库管工作台两按钮。
- 证据命令任一失败、token 缺失/取值不符、provenance 缺失或自检 FAIL 输出 → `RESULT: FAIL`；Chromium/Node22/依赖缺失 → exit 2 基础设施错误，不得当 PASS。R4 的负例必须真正构造旧文案样本并验证判据判红，不得只做正向 grep。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读：未运行 go/npm/make/预构建、未运行全量 pre-ready、未创建 worktree；R1–R5 全部由 `/work` 在 heavy 结点生成。
- `frontend-pc` 无 jsdom/@testing-library/vitest（见 #3267 Decision Lock D7）；本站沿用既有 `scripts/verify-3267.mjs` 模式，使用 esbuild + headless Chromium 真实 render/DOM 验证用户可见文案与交互，源码结构断言只作为 R5 静态回归兜底，不代替 R1/R2/R3。
- 盲区：`verify-3566.mjs` 需为 `WarehouseManagement` 提供 `MemoryRouter`/fetch stub 与 `window.prompt` stub；antd `message.success` 渲染到 DOM 的时序用 `waitFor`/轮询等待，不可只读源码；`formatCents` 的分→元展示在 R3 fixture 中按实际函数口径生成（如 `1234` 分 → `¥12.34`），runner 断言与 fixture 必须自洽。`skip-if-missing` 不得用于 Chromium，缺失即 exit 2。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED frontend-diag`（非运行时崩溃类 bug；无 Console 报错；走真实 render/DOM）；`SKIP:CHECK_NOT_SELECTED core-doc-check`（核心文档实际已读并按 D5 同步，本计划已列 `## Core Update`）；`SKIP:CHECK_NOT_SELECTED core-update-audit`（R4 文档断言 + acceptance 审计核对 Core Update 落地）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（角色×状态：库管员在 `/warehouse` returning 列表行/扫码弹窗/Modal 两分支，R1–R3 真实 DOM 覆盖控件可见与标签）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（改动仅中文源串，无新 i18n key/外部 URL）；`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（状态流转 `returning → completed`（无损坏）/`pending_damage_response`（有损坏）不变，仅文案）；`SKIP:CHECK_NOT_SELECTED render-smoke-check`（沿用 #3267/#3566 Chromium 真实渲染，无 weapp 构建需求）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无 section/schema/export/locale 共享呈现契约扩展）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（无新 API 调用/错误处理路径）；`SKIP:CHECK_NOT_SELECTED reachability`（无新分支/新入口；按钮与 Modal 既有入口）；`SKIP:CHECK_NOT_SELECTED migration-audit` / `db-migration-check`（零模型/DDL/迁移）。
- 开工先 `git fetch origin --prune` 并确认 `WarehouseManagement.jsx` / `OrderAcceptanceModal.jsx` / 三份文档相对 `origin/develop` 未被他人同改；若已存在同等修复 → `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定时的处理 |
|---|------|--------|----------------------------|
| D1 | 归还验收动作按钮固定为 `无损坏` / `有损坏`，顺序保持「无损坏（pass）在前、有损坏（reject）在后」 | Owner #3566 + Architect | 已锁定（Issue 期望 1 + 移动端 `ReceivingInterface.jsx` / `StaffReceiveConfirm.jsx` 既有术语）；若要求改回「通过/拒绝」→ 回 Architect 修订 |
| D2 | 弹窗标题固定为 `归还验收（无损坏）` / `归还验收（有损坏）`，主按钮固定为 `确认验收通过` / `提交定损`；不新增/删除字段 | Architect | 已锁定（Issue 期望 2 统一弹窗/提交术语，且保留 #3267 照片必填/金额校验契约）；若要求标题不带分支后缀 → 需同步 R2 与文档后再改 |
| D3 | 成功提示固定：无短款 `验收通过，结算退款已自动发起`、有短款 `已发起结算，待顾客补缴 ¥…，补缴完成后订单自动完成`、有损坏 `已提交定损，等待顾客确认` | Architect | 已锁定（对齐移动端 `ReceivingInterface.jsx:143-153` 同业务口径与 Issue 期望 2）；不改响应字段/结算逻辑 |
| D4 | 内部 `decision` 值、API 载荷、`validateAcceptance` / `buildReturnInspectBody` / `uploadToApi` 链路零改动（仅文案与标题/成功文案改变） | Architect | 已锁定（`frontend-pc/src/utils/warehouseAcceptance.js` + #3267 契约）；R3 断言 payload 仍为 `damage_amount=0/500`；若需改 API → 另立 Issue |
| D5 | 文档同步范围 = `docs/spec/ui/ui.md` §3.12 PC 小节 + `docs/cases/lease.md` L-01/L-04 控件 + `docs/cases/cases.md` 退定损链路；不改 `docs/spec/api/api.md`（接口无变） | Architect | 已锁定；若审计要求 api.md 增补说明 → 回 Architect 补 Core Update（当前无接口变化） |
| D6 | R1–R3 使用真实 esbuild + headless Chromium DOM 证据（含旧文案负例判据），不以静态 grep 替代；R5 静态术语测试作为附加回归守卫 | Architect | 已锁定（#3267 D7 与 `verification-matrix.md` UI 行规则）；Chromium/依赖缺失 exit 2，不得写 PASS |
| D7 | selector 未知标签 `size:S`（以及 Issue 现有 `bug`/`status:todo` 中的工作流标签）不属任务特征；已选 5 个模块（baseline 3 + `frontend-diag` + `api-path-check`），其余按最小内联步骤登记 | Architect | 已锁定；若后续标签变化按 selector 重选并在 Work Summary 记录 |
| D8 | 语义权威：`target_semantics` = Issue #3566 新术语（无损坏/有损坏、验收通过/结算、提交定损）；`historical_baseline` = 旧 PC `通过/拒绝` 按钮与 `验收通过` 简写，仅作为被替换基线和负例说明，不作为现行口径 | Architect | 已锁定；矩阵/合同/文档出现旧基线仅限负例/历史说明，不得与目标口径混写为现行实现 |
| D9 | Core Update 登记：Issue 正文未含 `## Core Update`，但本单必须同步核心文档 `docs/spec/ui/ui.md`；按 #3267/#3238 先例在计划内登记 `[Core Update Required]` 与 `## Core Update`，文档先于代码更新 | Architect | 已锁定；若审计要求先由 Owner 补 Issue 正文 `## Core Update` 再 accept → 回 Architect/Owner 重跑，当前按既有先例执行 |
| D10 | 全量 gate 归属：`Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向测试/构建，不跑全量套件 | Architect | 已锁定；若 #2450 关闭 → 重新确认看板后再 accept |

## Out of Scope

- 移动端（`ReceivingInterface.jsx` / `StaffReceiveConfirm.jsx` / `ReceiveConfirm.jsx`）页面或文案改动：已使用无损坏/有损坏，保持现状。
- 后端 `InspectReturn` / `warehouse.go`、模型、迁移、API 字段与响应结构：零改动；不改变 `damage_amount` 推导、短款结算、退款/通知逻辑。
- 同页 `Damage Assessment Modal` 死代码（`handleDamageAssessment` / `damageModalVisible`）的删除或改造：本单不动；其既有「定损处理/提交定损」文案不在归还验收入口。
- `/warehouse` 页其它交互（导出、筛选、分页、详情弹窗、发货弹窗、扫码相机逻辑、`prompt()` 序列号采集改造）。
- PC 其它页面的「通过/拒绝」文案（如审核队列、申诉仲裁等其它业务语义）：不在本单统一范围。
- `docs/spec/api/api.md` 或接口契约变更（无接口变化）；预生产真机/真浏览器回评、部署侧操作（归验收阶段）。
- 验收工具/规则/共享脚本改动：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh`、`scripts/tests/**`。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §3.12 PC 库管工作台小节标题 `#3267`，写「归还验收-拒绝」「按钮文案：确认收货 / 确认验收通过 / 提交定损」，未登记 returning 行/扫码按钮术语 | 标题补 `#3566`；新增/更新 bullet：`returning` 行与扫码验收弹窗动作按钮为 `无损坏`/`有损坏`（不再用动作文案 `通过`/`拒绝`）；弹窗标题按分支为 `归还验收（无损坏）`/`归还验收（有损坏）`，主按钮 `确认验收通过`/`提交定损`；成功提示按无短款/有短款/有损坏三段口径；`归还验收-拒绝` 改为 `归还验收-有损坏`；按钮文案行补 `无损坏`/`有损坏` | 本单核心文档同步（Issue 期望 3） |
| `docs/cases/lease.md` | L-01 seq6 PC 控件写 `条件选择(good/damaged)`；L-04 seq1 PC 控件写 `条件选择` | 两处 PC 控件改为 `无损坏/有损坏`（保留原有扫码/拍照/金额/备注控件与 API 参数），并在注释说明 PC 库管工作台 returning 动作按钮为无损坏/有损坏 | 用例文档同步（Issue 期望 3） |
| `docs/cases/cases.md` | 「完整退货-定损-申诉-退款用例」路径总览只写员工接收与金额判断，未写 PC 库管工作台按钮术语 | 在该链路员工接收步骤补充：PC 库管工作台 `returning` 行与扫码验收弹窗提供「无损坏」/「有损坏」按钮（无损坏→验收通过/自动结算；有损坏→定损录入/提交定损），不再使用「通过/拒绝」 | 用例文档同步（Issue 期望 3） |

`AGENTS.md` 的 `## Core Documents` 已含 `docs/spec/ui/ui.md`；本单不改 `docs/spec/features.md` / `docs/spec/api/api.md` / `docs/spec/permissions.md` / IAM 文档。

## Dependencies

- none

说明：本单仅消费此前已落地的 PC 验收组件/校验/上传链路与移动端既有术语，无跨 Issue 依赖，也无下游阻塞。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 PC build/ESLint/node --test、真实 DOM harness、文档静态断言与 Go 编译冒烟；全量 `go test ./...` 等由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: S
- Basis: 2 个 PC 源文件小改（页面按钮文案 + 弹窗 copy）+ 1 个新静态测试 + 2 个证据脚本（`verify-3566.sh` + `verify-3566.mjs`）+ 3 份文档小改 + 5 条证据行；零后端/模型/迁移/新依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `frontend-pc/src/components/OrderAcceptanceModal.jsx`
- `frontend-pc/tests/warehouseTerminology-3566.test.mjs`
- `frontend-pc/tests/warehouseAcceptance-3267.test.mjs`（既有回归，保持通过、不改语义）
- `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`（既有回归，保持通过、不改语义）
- `scripts/verify-3566.sh`
- `scripts/verify-3566.mjs`
- `docs/spec/ui/ui.md`
- `docs/cases/lease.md`
- `docs/cases/cases.md`

证据与簿记：

- `docs/evidence/3566/plan.md`
- `docs/evidence/3566/R1-list-scan-labels.txt`
- `docs/evidence/3566/R2-modal-copy.txt`
- `docs/evidence/3566/R3-success-payload.txt`
- `docs/evidence/3566/R4-docs-static.txt`
- `docs/evidence/3566/R5-build-lint-regression.txt`
- `docs/evidence/3566/evidence.json`
- `docs/evidence/3566/pre-ready-3566.json`

## Replay Availability

- 全部证据仓库内可复跑：R1–R3 为 esbuild 打包真实 PC 组件/页面 + headless Chromium 真实 render/DOM 交互（mock fetch/prompt，不依赖预生产/真实账号/真实订单数据）；R4 为三份文档真身静态断言 + 注入旧文案负例；R5 为 PC build/定向 ESLint/定向 `node --test`/`go build ./...` 编译冒烟。不需要 session/`.rpt`/`.dat` 回放，不依赖真机或外部服务；执行者与审计员共用同一仓库/fixture；产物均为文本（每个 < 1 MiB），无需 Seafile。
- 复跑命令（两遍；首遍因其余产物尚未落盘可能 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4 r5; do bash scripts/verify-3566.sh $r; done; done`。
- heavy 命令（esbuild+Chromium、`node --test`、Vite build/ESLint、Go build）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`（host 锁只覆盖单条命令）；fixture 为临时测试库/内存 stub，不触碰任何开发/预生产数据库。
- 实施顺序：先按 `## Core Update` 更新三份文档 → 修改 `OrderAcceptanceModal.jsx` 与 `WarehouseManagement.jsx` 文案 → 新增 `warehouseTerminology-3566.test.mjs`（先红后绿）→ 新增 `verify-3566.mjs`/`verify-3566.sh` → fix commit 后生成 `docs/evidence/3566/*` 与 `evidence.json`（post-fix、工作树干净），再跑 `pre-ready-check.sh 3566 --summary-file ... --changed-files ... --evidence-file ... --report docs/evidence/3566/pre-ready-3566.json` 产出 gate 报告并复跑一轮证据行。

*Model: DeepSeek V4.1 Flash 1214*

