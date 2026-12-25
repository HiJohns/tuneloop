## Accepted Plan (Rev 3)

Issue: #3727 — [Task] Unify repair service logistics fee terms and address
Checks-Index: v1

Tags: code:go, code:js, api-contract, doc, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,code:js,api-contract,doc,ui" --files "backend/models/models.go,backend/handlers/repair_service.go,backend/handlers/payment_calculate.go,frontend-mobile/src/components/AddressSelector.jsx,frontend-mobile/src/utils/addressFlow.mjs,frontend-mobile/src/pages/RepairServiceCreate.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/src/components/RepairServiceQuoteForm.jsx,frontend-mobile/src/pages/Checkout.jsx,frontend-mobile/src/pages-weapp/Checkout.jsx,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/api-path-check.md` / `prompts/checks/contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG` 无；`WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,frontend-diag.md,db-migration-check.md` 未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、迁移、i18n、前端可达性由本文只读核对与 R1–R7 证据覆盖）。
> **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `go build`、`go test`、`npm`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> **端点写法**：本单不新增/不修改任何 API 路由；涉及既有端点 `POST /api/user/repair-services`、`GET /api/user/repair-services/:id`、`GET /api/repair-services`、`POST /api/repair-services/:id/quote`、`POST /api/repair-services/:id/legs`、`POST /api/repair-services/:id/dispatch`、`POST /api/pay/calculate`、`GET /api/admin/repair-services`、`GET /api/user/addresses`、`POST /api/user/addresses` 均已在 `backend/main.go` 与 `bash scripts/api-endpoint-check.sh --extract` 确认注册。
> **本版范围（Rev 3，按 Owner + Ken 2026-12-25 口径调整 + Plan Gap 修正）**：PR #3734 已合入 `origin/develop`（merge `1cb59639d`，fix `423c18bf0`；baseline `e1ea7ec38`，`VERSION=1.0.130`），需求 1（物流费/上门费术语统一）、需求 2（送修方式说明与高亮）、需求 4（金额 0/空值容错）**保留不回撤**，只作回归守卫；本版**仅重构地址部分**：`service_address`（选填自由文本）→ `return_address`（必选返程地址快照）+ 抽取共享地址选择组件并迁移租赁 Checkout（H5/weapp Single/Batch）复用。
> **Rev 3 变更（响应 /work Plan Gap 2026-12-25T00:18:16Z）**：`POST /api/user/repair-services` 改为必填 `return_address` 后，8 个既有后端测试文件的创建夹具必须补齐（否则全量/定向回归新增失败）。本版把 `backend/handlers/repair_service_test.go`、`repair_service_2248_test.go`、`repair_service_adjust_3622_test.go`、`repair_service_adjust_split_3662_test.go`、`repair_service_quote_flow_2293_test.go`、`repair_service_receive_2116_test.go`、`repair_service_tenant_2134_test.go`、`repair_visibility_3656_test.go` 纳入 `### Files`/R1 范围并补最小 `return_address` 夹具与 handler 定向回归 token `R1_GO_HANDLER_REGRESSION_EXIT=0`；同时补 `repair-service-filepicker-3723.test.jsx`（创建提交需先选返程地址）与 `scripts/verify-3718-pc.mjs`（`service_address`/`上门/发回地址` 夹具同步）纳入范围与回归，避免既有 smoke 被必填/改名破坏。

## 0. 现状核对（只读，baseline `origin/develop` `e1ea7ec38`，PR #3734 已合入）

| # | 事实 | 位置（origin/develop，可复现） | 说明 |
|---|------|--------------------------------|------|
| F1 | 需求 1/2/4 已实现且在 `origin/develop` 上 | `423c18bf0` / `1cb59639d`；`backend/handlers/payment_calculate.go:231,234,264`；`backend/handlers/repair_service.go:1201,2086,2098,2099`；`frontend-mobile/src/components/RepairServiceQuoteForm.jsx:32,65`；`frontend-mobile/src/pages/RepairServiceDetail.jsx:152,584,636,1054`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:501` | 本版不改写这些新术语/金额宽容逻辑；R2/R3/R5 作为回归证据保留。 |
| F2 | 地址现状仍为可选的 `service_address` 自由文本输入 | `frontend-mobile/src/pages/RepairServiceCreate.jsx:83,146,287-292`；`frontend-mobile/src/pages/RepairServiceDetail.jsx:550-555,1082-1087`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:502-504`；`backend/models/models.go` 的 `RepairRequest.ServiceAddress`；`backend/handlers/repair_service.go:569,593,619` | 需替换为必填 `return_address` 快照 + 共享组件；后端 Create 改为校验必填/≤500。 |
| F3 | 迁移 `20261224001` 建了 `repair_requests.service_address` 并登记工件 | `backend/database/migrations/20261224001_repair_request_service_address_3727.{up,down}.sql`；`backend/database/db.go` `defaultMigrationArtifacts` 末条 | 保留 001 历史文件；新增 `20261224002_rename_service_address_to_return_address`（up/down 成对）；`defaultMigrationArtifacts` 断言更新为 `20261224002 repair_requests.return_address`（**不得保留** `20261224001 service_address` 断言，否则迁移后 `verifyArtifacts` 必报缺列）。 |
| F4 | 租赁 Checkout H5/weapp Single/Batch 各自内联重复地址列表/新建表单 | `frontend-mobile/src/pages/Checkout.jsx:93-124,385-445,764-849,914-932,1113-1170,1324-1398`；`frontend-mobile/src/pages-weapp/Checkout.jsx:123,315-395,742-836,877-878,1044-1122,1276-1353`；`frontend-mobile/src/components/AddressManager.jsx`（地址表单口径）；`frontend-mobile/src/utils/addressFlow.mjs`（`addressValidationMessage` / `saveCheckoutAddress`） | 抽取 `frontend-mobile/src/components/AddressSelector.jsx`（内联摘要 + 地址弹窗 + 新建表单），Checkout 两文件四处实例改用共享组件；新增 `formatAddressSnapshot` helper 统一 `orders.delivery_address` 与 `repair_requests.return_address` 格式。 |
| F5 | 详情各处尚无 `return_address`；`done_repair` 面板仍用 `detail.customer` | `frontend-mobile/src/pages/RepairServiceDetail.jsx:550,1082-1087`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:502`；`frontend-mobile/src/components/TechRepairSections.jsx:277-306`（待报价卡片） | 详情统一展示 `返程地址`（`return_address → detail.customer.address → 未填写`）；发回面板收件信息用快照；维修师工作台报价卡展示 `返程地址`（列表接口已序列化 `return_address`）。 |
| F6 | i18n inventory 硬编码行号断言 | `scripts/i18n-inventory-build.mjs:38-59`（RepairServiceCreate 263/267；Checkout.jsx 1287/1369；pages-weapp/Checkout.jsx 615/749/1276/1320）；`scripts/i18n-inventory-verify.mjs:56-67` | `RepairServiceCreate` 263/267 保持不变；Checkout 双文件因抽取地址组件会移位/消失（`+ 使用新地址` 迁入共享组件），必须同步更新两个脚本的行号/文本登记并重建 `docs/ops/i18n-inventory.*`。 |
| F7 | 既有地址测试依赖旧内联表单/单选列表 | `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`、`checkout-duplicate-address-2979.test.jsx`、`checkout-bottom-bar-3371.test.jsx`、`checkout-h5-scroll-3369.test.jsx`、`checkout-region-3558.test.jsx`；`repair-service-3727.test.jsx` | 这些测试的旧 DOM/旧文案断言随需求变更翻转，必须在计划中逐条列明（见 §7）。 |
| F8 | 通用地址保存 helper 已含 #2774/#2979 分流 | `frontend-mobile/src/utils/addressFlow.mjs:49-117`；`addressFlow.test.mjs` | `saveCheckoutAddress` 成功时需返回后端地址对象（`data`），供共享组件自动选中/回填；`formatAddressSnapshot` 供 Checkout 与 RepairServiceCreate 共用。 |
| F9 | 8 个既有后端测试文件的创建请求均不带 `return_address`（`POST /api/user/repair-services`） | `backend/handlers/repair_service_test.go`（行 220/279/326/362/393/431/500/537/564/620/669/671/696/785/818/866/936/974/1022）；`repair_service_2248_test.go:107`；`repair_service_adjust_3622_test.go:34`；`repair_service_adjust_split_3662_test.go:34`；`repair_service_quote_flow_2293_test.go:24`；`repair_service_receive_2116_test.go:197/216/302/325/342`；`repair_service_tenant_2134_test.go:143`；`repair_visibility_3656_test.go:818` | 必填化后这些创建必返回 40002「请选择返程地址」，导致全量/定向回归失败；Rev 3 必须为上述创建夹具补 `return_address`（合法快照字符串）并在 R1 增加 handler 回归命令与 token。 |
| F10 | 两个既有前端/PC 验证文件依赖旧语义 | `frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx:120-135`（创建提交未选地址）；`scripts/verify-3718-pc.mjs:163,357`（夹具 `service_address`、断言 `上门/发回地址`） | 必填 `return_address` 后 3723 创建提交需先选地址；#3718 PC 夹具/期望需同步为 `return_address`/`返程地址`，两者纳入 Files 与回归。 |

## [Core Update Required] Core Update（先文档后代码）

Issue 正文未包含 `## Core Update` / `## 核心修改`，但明确要求同步核心文档；按 `AGENTS.md` `## Core Documents` 与既有先例（#3673/#3679/#3724）以 `[Core Update Required]` 处理，以下文档先行更新：

1. `docs/spec/api/api.md`
   - §7.15.1 创建维修服务单：请求新增**必填** `return_address`（string，地址快照；trim 后空/缺失/纯空白返回 `40002`「请选择返程地址」；>500 字符返回 `40002`「返程地址过长（≤500）」；落 `repair_requests.return_address`）。移除旧 `service_address` 可选描述；快照格式 = 收件人 + 手机号 + 省市区 + 详细地址 + 可选邮编（与 `orders.delivery_address` 同一 helper）。
   - §7.15.3 详情：`repair.return_address` 返回创建时保存的快照（历史老单可能为空串 `""`；快照不随地址簿修改/删除变化）；`customer.address` 仍为默认地址供历史 fallback。
   - §7.15 其它金额/术语段落（Quote/Dispatch/AddLeg/支付/时间线/通知）保持 Rev 1 已合入口径：`quote_logistics_cents` / `logistics_fee_cents` 接受省略、`null`、空串、`0` 并归 `0`，负数/非法返回对应 40002；`物流费/上门费*` 术语与补缴通知文案不变。
   - §7.7 地址相关（`GET /api/user/addresses`、`POST /api/user/addresses`）：补充前端共享选择器消费契约（返回地址对象 `code:20000`/HTTP 201；重复 40900 + `data.address_id`；40002 不静默）。
2. `docs/spec/ui/ui.md` §3.25（及租赁结算页对应小节）
   - 创建页（RS-01）：保留 `乐器送修方式*` 两段说明与仅 `到付` / `用户承担` 的 `#C21838` 高亮；把旧的可选输入 `上门/发回地址（选填）` 替换为共享地址选择器内联态：标题 `返程地址 *`；未选显示 `选择返程地址`（`NOTICE_BASE.color = #C21838`）与提示 `用于维修完成后的寄回`；已选仅显示当前地址摘要（收件人 + 手机号 + 完整省市区详址）+ `修改`；提交未选弹 `请选择返程地址` 并阻止创建；弹窗内列表滚动、自动选中当前/默认高亮、确认禁用/回填、取消保留、`+ 新增地址` 表单、创建成功自动选中回填、重复 40900 自动选中既有并提示、40002/网络错误保留表单并提示、加载失败显示错误/重试不静默当无地址；weapp 仅 Taro 组件（`View`/`Text`/`Button`/`Input`/`Picker`/`ScrollView`），禁止原生 HTML 交互标签。
   - 详情页（RS-12）：基础信息卡展示 `返程地址`（`return_address` 优先，历史老单 fallback `detail.customer.address`，仍无显示 `未填写`），顾客与员工/维修师同一 `.jsx`；员工 `done_repair` 发回面板收件信息改用 `return_address` 快照（历史 fallback `detail.customer.address`）；维修师工作台待报价卡片/详情展示 `返程地址`；PC `MerchantRepairList` 服务单详情 Modal 用 `返程地址` 替换 `上门/发回地址`，同 fallback/`未填写`；强制/分段/寄递/术语标签保持（`分段物流费登记`/`分段物流费（实填）`/`第 N 段物流费`/`物流公司` 等不变）。
   - 租赁结算页：说明 Checkout（H5/weapp Single/Batch）统一使用共享 `AddressSelector`（内联当前地址摘要 + `修改`，弹窗负责选择/新增）；默认地址自动选中、无地址时显示 `选择收货地址`；`orders.delivery_address` 快照格式不变。
3. `docs/cases/repair-service.md` RS-01 / RS-12（及涉及费用文案的 RS-02/RS-03 口径）
   - RS-01：送修方式说明（精确文案 + 高亮）保留；下单必须通过共享地址选择器选择 `返程地址`，提交 `POST /api/user/repair-services {description, photos[], video?, technician_id, return_address}`（必填快照）；未选阻止创建；删除旧 `service_address` 可选输入描述。
   - RS-12：费用明细术语表保留；基础信息卡与 `done_repair` 发回面板展示 `返程地址` 及历史 fallback/`未填写`；PC 服务单详情同步；范围排除租赁费用语义、旧 v3、分段物流费、寄递标签与共享 `"物流费"` key 保持。
4. `docs/spec/database/database.md` §2.32 `repair_requests` 表
   - 字段行由 `service_address` 替换为 `return_address | varchar(500) | NOT NULL, DEFAULT '' | #3727: 返程地址快照（创建必填；历史老单为空）`；补充迁移说明：保留 `20261224001` 历史文件，新增 `20261224002` 将旧列重命名为 `return_address`（up/down 成对，兼容已应用旧迁移的开发库）。
5. `docs/ops/i18n-inventory.csv` / `docs/ops/i18n-inventory.md`
   - 由 `node scripts/i18n-inventory-build.mjs` 重建（不手改）；同步更新 `scripts/i18n-inventory-build.mjs` / `scripts/i18n-inventory-verify.mjs` 对 Checkout 双文件移位后的行号/文本登记；保持 `RepairServiceCreate.jsx` 行号断言 263/267 不变；`node scripts/i18n-inventory-build.mjs --self-test` 与 `node scripts/i18n-inventory-verify.mjs` 通过。

## 1. 需求 1/2/4：保留基线（回归守卫，不重写实现）

- 术语统一（需求 1）：`frontend-mobile/src/components/RepairServiceQuoteForm.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`backend/handlers/payment_calculate.go`、`backend/handlers/repair_service.go` 现有 `物流费/上门费*` 文案与测试保持；本版不改写这些文案，仅 R2/R3/R5 重新跑回归证据。
- 送修方式说明与高亮（需求 2）：`RepairServiceCreate.jsx` 两段说明与 `到付` / `用户承担` 的 `NOTICE_BASE.color` 高亮保持原样；新增/替换的地址区块在说明之后，不改变文案与高亮结构；`RepairServiceCreate.jsx` 第 263/267 行原文不变（见 §2 行号保护）。
- 金额 0/空值容错（需求 4）：`parseFlexibleCents` 及 Quote/Dispatch/AddLegFee 归一 0/拒绝负数逻辑保持；本版不修改金额解析，R2 重新验证（含 AddLegFee 既有错误文案与 `第 N 段物流费` 不变）。
- 不改变：租赁业务线费用（`orders.shipping_fee`、OrderDetail/Payment rent/damage/payment_shortfall 文案）、旧 v3 维修工单链路（`repair_requests.type <> 'service'`、`RepairRequestDetail.jsx`、`RepairQuote.jsx`、`RepairConfigPage.jsx`、`repair_quotes.logistics_fee`/`transit_logistics_fee`）、分段物流费数据/接口/文案（`repair_logistics_fees`、`POST /api/repair-services/:id/legs` 业务语义、`分段物流费登记`/`分段物流费（实填）`/`第 N 段物流费`/AddLegFee 既有错误文案 `上门费金额不正确`/`当前状态不允许收取上门费`/`添加上门费失败`）、寄递提示标签（`物流公司`/`物流单号`/`物流信息`/`物流单信息栏`/`寄出物流`/`发回物流`）、共享字典 `zh-CN.json` 的 `"物流费"` key。

## 2. 需求 2 行号保护（`frontend-mobile/src/pages/RepairServiceCreate.jsx`）

`scripts/i18n-inventory-build.mjs` 的 `NAME_ERROR_REPAIRS` 硬编码 `RepairServiceCreate.jsx` wcLine 263（`＋ 录制/选择试奏视频（≤60s）`）与 267（`＋ 选择试奏视频`）。实现时保持 L263/L267 逐字不变：

- 在 L4 同一行 Taro 组件 import 移除不再使用的 `Input`（保持 1 行）；在原 L8/L9（import/空行）放入 `import AddressSelector from '../components/AddressSelector'`、`import { formatAddressSnapshot } from '../utils/addressFlow.mjs'` 与既有 `NOTICE_BASE` import（不新增净行数）；
- 组件内原 L83 `const [serviceAddress, setServiceAddress] = useState('')` 原地替换为 `const [returnAddress, setReturnAddress] = useState(null)`（同 1 行）；
- 原 L146 payload 行原地替换 `technician_id: selectedId, return_address: formatAddressSnapshot(returnAddress || {})`（同 1 行；提交前 `if (!returnAddress) { dialog.alert('请选择返程地址'); return }` 放在 `submit` 前部已有函数体内，不跨过 L146 之前的行）；
- 原 L274 之后的送修说明块保留，删除旧 `上门/发回地址（选填）` / `<Input>` 区块并替换为 `<AddressSelector mode="return" required value={returnAddress} onChange={setReturnAddress} />`（位于 L267 之后，不影响 263/267）；
- 验收：`sed -n '263p;267p'` 逐字匹配原两行；`node scripts/i18n-inventory-build.mjs --self-test` 与 `node scripts/i18n-inventory-verify.mjs` 通过。

## 3. 需求 3.1：共享地址选择组件 `frontend-mobile/src/components/AddressSelector.jsx`

新增 `frontend-mobile/src/components/AddressSelector.jsx`（跨端共享；H5/weapp 同一业务文件），由 `RepairServiceCreate.jsx` 与 Checkout H5/weapp Single/Batch 共用，避免复制地址列表/新建表单：

- **Props/接口约定**：`value`（当前已选地址对象或 `null`）、`onChange(address|null)`、`mode: 'checkout' | 'return'`（`return` 显示必填标题 `返程地址 *`、提示 `用于维修完成后的寄回`、选择链接 `选择返程地址`；`checkout` 标题由父容器保留 `收货地址`，链接 `选择收货地址`）、`autoSelectDefault`（Checkout=true，返回页=false）、`required`。
- **内联态（表单中只占一块）**：
  - 未选择：`return` 模式显示 `返程地址 *` 标题、`选择返程地址` 链接/按钮（颜色 `NOTICE_BASE.color` = `#C21838`，复用 `frontend-mobile/src/utils/noticeStyles.mjs`）与提示 `用于维修完成后的寄回`；`checkout` 模式显示 `选择收货地址`（沿用既有品牌色 `#915F38`）；提交时未选由父层/组件提示 `请选择返程地址`（return）或 `请选择收货地址`（checkout）并阻止创建。
  - 已选择：仅显示当前地址摘要（收件人 + 手机号 + 完整省市区详址，过长可截断/换行）+ `修改` 按钮；不再在表单里铺整个地址列表或新建表单。
  - 点击 `选择返程地址` / `修改`（或 `选择收货地址`）打开地址弹窗。
- **地址弹窗**：
  - 打开时调用 `addressesApi.list()`；列表在弹窗内部滚动（使用 `ScrollView scrollY`/固定 `maxHeight` + `overflowY:auto`，列表长不撑高页面）；加载中显示 loading；加载失败显示错误文案 + `重试` 按钮，**不得静默当无地址**。
  - 列表项展示收件人、手机号、完整地址、`默认` 标签；自动高亮当前已选地址（无当前选择时默认高亮 `is_default` 地址，用户点 `确认` 才回填）；无地址时进入新建地址表单。
  - 底部固定 `取消` / `确认`（未选地址/加载中/保存中时 `确认` 禁用）；确认后关闭弹窗并 `onChange(选中地址)` 回填内联摘要；`取消` 保留原选择不变并关闭。
  - 可 `+ 新增地址`：字段与校验复用现有地址口径（收件人、手机号、省/市/区、详细地址、邮编选填；`frontend-mobile/src/utils/addressFlow.mjs` 的 `addressValidationMessage` / `saveCheckoutAddress`；邮编 6 位数字校验）；weapp 用 Taro `Picker`/`Input`，H5 兼容（沿用 `AddressManager.jsx` 的 `env.isMiniProgram` 分支与 `regions.json` 级联/直辖市两级逻辑/三列两列 grid）；禁止 weapp 可达原生 HTML 交互标签。
  - 保存成功（后端 `201` / `code 20000` 返回地址对象，经 `saveCheckoutAddress` 归一）自动选中并回填内联摘要（关闭弹窗）；重复地址 `40900` + `data.address_id` 按 `#2979` 提示 `该地址已存在，已为您选中` 后自动选中既有地址并回填（可顺带刷新列表）；`40002`/网络错误保留新建表单并提示（`dialog.alert` 需 `await`），不得静默或自动提交；创建后刷新地址列表（或插入返回对象）保持列表最新。
- **共享 helper（`frontend-mobile/src/utils/addressFlow.mjs`）**：
  - 新增 `export function formatAddressSnapshot(address)`：与租赁 `orders.delivery_address` 现有拼接逐字一致：`${recipient_name} ${phone} ${province}${city}${district} ${detail}${postal_code ? ' ' + postal_code : ''}`（缺失字段空串，不抛错）；Checkout 与 RepairServiceCreate 均使用它生成快照。
  - `saveCheckoutAddress({ address, createAddress })` 成功返回值新增 `address`（优先 `resp?.data` 地址对象，兼容 `resp?.address`、`resp?.id` 或回退 `{...address}`），保持既有 `blocked/duplicate/addressId/message/created` 字段语义（既有 `addressFlow.test.mjs` 断言不翻转），供组件自动选中/回填。

## 4. 需求 3.2：`return_address` 字段 / 迁移 / API

- **模型** `backend/models/models.go` `RepairRequest`：`ServiceAddress` 改为 `ReturnAddress string \`gorm:"type:varchar(500);not null;default:''" json:"return_address"\``；迁移注释：返程地址快照（创建必填；历史老单为空）。
- **迁移** 保留 `backend/database/migrations/20261224001_repair_request_service_address_3727.{up,down}.sql` 原文不动；新增成对：
  - `backend/database/migrations/20261224002_rename_service_address_to_return_address.up.sql`：`ALTER TABLE repair_requests RENAME COLUMN service_address TO return_address;`
  - `backend/database/migrations/20261224002_rename_service_address_to_return_address.down.sql`：`ALTER TABLE repair_requests RENAME COLUMN return_address TO service_address;`
  - 兼容两条路径：新库依次执行 001 建 `service_address` → 002 改名 `return_address`；已应用 001 的开发库执行 002 直接改名（两条路径终态一致、无 `service_address` 残留）。
- **迁移工件** `backend/database/db.go` `defaultMigrationArtifacts`：把 `{20261224001, "repair_requests", "service_address", ...}` 替换为 `{20261224002, "repair_requests", "return_address", "维修服务返程地址列（#3727）"}`（不得保留 001 列断言，否则迁移后 `verifyArtifacts` 会因 `service_address` 不存在而 FATAL；`modelsToValidate` 已有 `RepairRequest`，不新增表）。
- **创建 API** `POST /api/user/repair-services`（`repair_service.go` `Create`）：body 字段改 `ReturnAddress string \`json:"return_address"\``；`trimmed := strings.TrimSpace(body.ReturnAddress)`；`trimmed == ""` → `40002`「请选择返程地址」；`utf8.RuneCountInString(trimmed) > 500` → `40002`「返程地址过长（≤500）」；写入 `rr.ReturnAddress = trimmed`。
- **详情 API** `GET /api/user/repair-services/:id`：`data["repair"] = rr` 自动返回 `return_address`（列表 `ListMine`/`ListTasks` 也已序列化）；`customer`（name/phone/address 默认地址）保持供历史老单 fallback；快照为字符串持久化，创建后地址簿修改/删除不影响历史维修单。
- **前端创建页** `RepairServiceCreate.jsx`：用共享 `AddressSelector`（`mode="return"`，`required`，无 `autoSelectDefault`）替换旧输入；提交前未选 → `dialog.alert('请选择返程地址')` 并 `return`；payload 带 `return_address: formatAddressSnapshot(returnAddress)`（必填，trim 后快照；不再有 `service_address` key）。
- **前端 helper** 快照格式统一由 `formatAddressSnapshot` 生成（与 Checkout `delivery_address` 同模板）。

## 5. 需求 3.3：详情/工作台/PC 展示与检查

- **共享详情** `frontend-mobile/src/pages/RepairServiceDetail.jsx`（顾客/员工/维修师同一 `.jsx`）：
  - 计算 `returnAddress = String(rr.return_address || '').trim() || detail.customer?.address || '未填写'`；基础信息卡始终渲染 `返程地址` 标签与值（删除旧 `上门/发回地址` 条件块/`service_address` 引用）。
  - 员工 `done_repair` 发回面板「收件信息」改显示 `return_address` 快照（`rr.return_address || detail.customer?.address || '未填写'`），收件人姓名/手机号展示保持；历史老单 fallback `detail.customer.address`。
- **维修师工作台** `frontend-mobile/src/components/TechRepairSections.jsx`：待报价卡片（`renderQuoteCard` 展开报价面板内）展示 `返程地址：{rr.return_address || '未填写'}`（列表接口已返回 `return_address`；合法空值显示 `未填写`）；详情跳转的 `RepairServiceDetail` 已覆盖详情页展示；不新增顾客手机号展示（#3728 负责）。
- **PC** `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`：详情 Modal `Descriptions` 用 `返程地址` 行替换旧 `上门/发回地址` 条件行，值 `rr.return_address || detail.customer?.address || '未填写'`；其余标签（`物流费/上门费预估`、`分段物流费（实填）` 等）与视觉保持。
- **文案统一**：全部使用 `返程地址`（不再出现 `上门/发回地址` / `service_address` 用户可见文案或字段引用；后端旧字段名删除）。

## 6. 租赁 Checkout 迁移（H5/weapp Single/Batch）

- `frontend-mobile/src/pages/Checkout.jsx`（`SingleCheckout` + `BatchCheckout`）与 `frontend-mobile/src/pages-weapp/Checkout.jsx`（`SingleCheckout` + `BatchCheckout`）四处地址区块改用 `<AddressSelector mode="checkout" autoSelectDefault value={selectedAddress} onChange={setSelectedAddress} />`：
  - 移除内联地址列表 radio/map、内联新建表单与 `useNewAddress`/`newAddress`/`saveAddress`/`selectedAddressId` 状态及重复的 `selectExistingAddress`/`handleSaveAddress` 逻辑；父页面保留 `收货地址` 卡片标题；不再保留「设置为我的收货地址」复选框（共享弹窗新建即保存，语义翻转见 §7）。
  - 挂载时由共享组件 `autoSelectDefault` 拉取 `addressesApi.list()`，存在 `is_default` 地址时自动选中；选择已有/修改通过弹窗确认后回填内联摘要。
  - 提交前校验：未选地址 → `dialog.alert(t("请选择收货地址"))` 并阻止提交；已选则 `deliveryAddress = formatAddressSnapshot(selectedAddress)`，保持 `body.delivery_address` 字段与现有格式（收件人 + 手机号 + 省市区 + 详细地址 + 可邮编）；单件/批量结算行为不变。
  - 两文件删除不再使用的 `addressesApi`/`regions`/`addressValidationMessage`/`saveCheckoutAddress` import（避免 lint 噪声），但共享组件复用 `addressFlow.mjs` 与 `regions.json`。
- 回归范围：默认地址自动选中、选择已有、新建/校验/成功自动选中、重复 40900 自动选中既有+提示、取消保留、必填拦截、`orders.delivery_address` 格式、Home H5/weapp Single/Batch 四实例结算提交。

## 7. 既有断言翻转清单（强制，语义变更）

| 文件 | 旧断言/行为 | 新期望 | 理由（Issue 口径） |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx` | 场景 1：`addresses=[]` 直接内联表单；不勾 `设置为我的收货地址` → 不 `POST /api/user/addresses` 仍下单 | 内联先显示 `选择收货地址`；弹窗新增地址必保存（无勾选框）；保存成功自动选中回填后才能下单，`POST /api/user/addresses` = 1 且 `orders.delivery_address` 为快照 | 共享地址选择器弹窗负责新增并保存；Checkout 不再内联表单/不再有未保存地址直接下单 |
| 同上 | 场景 2：40002 在结算页内联提交 → alert + 不下单 | 40002 在弹窗新增表单保存时 alert、保留表单不选中；关闭/取消后结算页未选地址提交提示 `请选择收货地址`、不下单 | 表单迁移至弹窗；40002 不静默保留表单 |
| 同上 | 场景 4：保存网络错误 → alert await 后继续建单 | alert await 后保留弹窗表单、不选中、不建单；手动取消后未选地址提交被 `请选择收货地址` 拦截 | 共享组件要求网络错误保留表单并提示，未选中不能下单 |
| 同上 / `checkout-duplicate-address-2979.test.jsx` | 409/40900 → 提示后自动选中既有地址；DOM 以 `input[type=radio]`、`+ 使用新地址` 判定 | 409/40900 → alert `该地址已存在，已为您选中` await 后自动选中/回填内联摘要（显示 `修改`，无 radio 列表、无 `+ 使用新地址`），不建单、结算按钮恢复 | UI 改为内联摘要 + 弹窗；#2979 防重单语义保留 |
| `checkout-bottom-bar-3371.test.jsx` / `checkout-h5-scroll-3369.test.jsx` / `checkout-region-3558.test.jsx` | 直接在页面点击 `+ 使用新地址` 露出内联表单/省市区/滚动容器 | 先点击 `选择收货地址`（或 `修改`）打开弹窗 → 点击 `+ 新增地址` 显示字段；字段/省市区级联/直辖市两级/滚动可达断言在弹窗滚动容器内执行；弹窗保存后回填 | 共享组件弹窗承载选择/新增；保留 #3371/#3369/#3558 的滚动可达与省市区级联守卫（映射到弹窗容器） |
| `frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx` | 旧输入 `上门/发回地址（选填）`、payload `service_address`、详情 `上门/发回地址` 空值隐藏 | 新内联标题 `返程地址 *`/`选择返程地址`/`用于维修完成后的寄回`；未选提交 alert `请选择返程地址` 阻止 POST；选择后 payload 含 `return_address`（无 `service_address`）；详情 `返程地址` 有值/fallback/`未填写`；员工 done_repair 面板用快照；工作台报价卡 `返程地址`；i18n keys 更新 | 需求 3 口径调整：必填快照 + 共享选择器 |
| `scripts/verify-3727-pc.mjs` | 旧 `service_address` 场景、`T3727_PC_ADDRESS_EMPTY_ABSENT`（空值不渲染行） | 新 `return_address`/fallback/`未填写` 三场景；`T3727_PC_RETURN_ADDRESS_*` + `T3727_PC_OLD_ADDRESS_LABEL_ABSENT`；旧 token 移除 | 详情始终显示 `返程地址`，历史 fallback/未填写 |
| `scripts/i18n-inventory-build.mjs` / `scripts/i18n-inventory-verify.mjs` | Checkout 双文件 `+ 使用新地址` / `+ 新增担保人` / TERNARY 盲区行号登记 | 移除已迁出 Checkout 的 `+ 使用新地址` 条目（改为 `AddressSelector.jsx` 中实际 `+ 新增地址` 条目，如触发）；更新 Checkout 双文件剩余条目行号；重建 inventory | Checkout 地址块抽取后行号移位/文本迁入共享组件；RepairServiceCreate 263/267 保持 |
| `backend/handlers/repair_service_3727_test.go` / `backend/database/db_artifacts_3727_test.go` | 断言 `service_address` 可选/首次建列工件 20261224001 | 断言 `return_address` 必填、trim/落库/GET/快照不变；20261224002 工件与 up/down、旧迁移兼容；**不再**断言 20261224001 `service_address` 工件 | 字段重命名与必填、现有 API 契约 |
| 8 个既有后端测试文件（见 §8.1 / F9） | 创建维修服务单 body 仅 `{description, technician_id}`（无地址） | 创建夹具补合法 `return_address`（如 `"张三 13800000000 北京市东城区 某路1号"`），不改变各测试原有业务断言；R1 定向 handler 回归通过 | 创建 API 必填化后的夹具适配（Plan Gap 要求） |
| `frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx` | 创建页未选地址直接提交并断言 POST payload 无地址 | fetch 桩提供一条地址，先 `选择返程地址`→选中→`确认` 再提交；payload 断言含 `return_address` 快照；文件选择/视频 tokens 保留 | 创建提交必填返程地址 |
| `scripts/verify-3718-pc.mjs` | 夹具 `service_address`、断言 `上门/发回地址` | 夹具改 `return_address`、断言 `返程地址`；其余 #3718 报价合计断言不变 | PC 字段/标签统一后保持 #3718 回归绿色 |

## 8. 后端测试（`backend/handlers/repair_service_3727_test.go`、`backend/database/db_artifacts_3727_test.go`）

### 8.1 既有后端测试创建夹具适配（Rev 3 / Plan Gap）

以下 8 个文件仅在既有创建维修服务单请求体补 `return_address`（合法快照字符串，其余断言/业务语义不变），全部纳入 `### Files` 与 R1 定向回归：

- `backend/handlers/repair_service_test.go`：所有 `svcPost(... "/user/repair-services", gin.H{...})` / `map[string]interface{}` 创建夹具（含 `TestRepairService_CreateVideo2060` 成功用例）补 `"return_address": "张三 13800000000 北京市东城区 某路1号"`；负例仍断言 40002。
- `backend/handlers/repair_service_2248_test.go:107`：`payload` map 补 `"return_address"`。
- `backend/handlers/repair_service_adjust_3622_test.go:34`：`svcPost` 创建 body 补 `"return_address"`。
- `backend/handlers/repair_service_adjust_split_3662_test.go:34`：`svcPost` 创建 body 补 `"return_address"`。
- `backend/handlers/repair_service_quote_flow_2293_test.go:24`：`svcPost` 创建 body 补 `"return_address"`。
- `backend/handlers/repair_service_receive_2116_test.go:197/216/302/325/342`：5 处 `svcPost` 创建 body 补 `"return_address"`。
- `backend/handlers/repair_service_tenant_2134_test.go:143`：`svcPost` 创建 body 补 `"return_address"`。
- `backend/handlers/repair_visibility_3656_test.go:818`：`createBody` JSON 串补 `"return_address"` 字段。
- `backend/handlers/repair_service_3727_test.go`：`createOrder` 帮助函数同样补 `"return_address"`，避免 R2 测试因必填失败。
- 不改：`backend/handlers/bind_migration_2881_test.go`（语法错误先于业务校验，预计不受影响）、`backend/handlers/bindmsg/bindmsg_3030_test.go`（共享/分段字段标签不变）。

- **`TestRepairServiceReturnAddress3727`**（复用 `testfixtures.SetupTestDB(t)` 与同包 `setupRepairServiceFixture`，不新增直连/DDL/TRUNCATE）：
  - 创建带首尾空白 `return_address` → 200，DB `repair_requests.return_address` 为 trim 值；GET `/api/user/repair-services/:id` `repair.return_address` 返回该值；token `T3727_RETURN_ADDR_CREATED=1`、`T3727_RETURN_ADDR_GET_RETURNS=1`。
  - 缺省/空串/纯空白 `return_address` → 40002 且 message=`请选择返程地址`、不创建行；token `T3727_RETURN_ADDR_REQUIRED_REJECTED=1`。
  - 501 字符 → 40002 且 message=`返程地址过长（≤500）`；token `T3727_RETURN_ADDR_TOO_LONG_REJECTED=1`。
  - 快照不可变：创建后修改/删除 `user_addresses` 默认地址，GET 的 `repair.return_address` 仍为原快照（同时 `customer.address` 可变化）；token `T3727_RETURN_ADDR_SNAPSHOT_IMMUTABLE=1`。
  - 权限/隔离回归（现有 `GET` 逻辑不破坏）在测试中保持。
- **`TestRepairServiceTermsAndAmounts3727`**：保持既有术语/金额/AddLeg 负例测试与 token 不变（R2）。
- **`db_artifacts_3727_test.go`**：
  - 登记：`defaultMigrationArtifacts` 恰有 `20261224002 → repair_requests.return_address`，且不存在 `20261224001 → repair_requests.service_address` 的活跃断言；token `T3727_MIGRATION_ARTIFACT=1`。
  - scratch schema（`openScratch2360`）：`verifyArtifacts` 正例对含 `return_address` 的表通过；追加合成缺失列负例报错且 error 含列名；token `T3727_MIGRATION_MISSING_DETECTED=1`。
  - 迁移文件成对：20261224001 up/down 仍存在且内容保留（历史不删）；20261224002 up/down 存在且分别含 `rename column service_address to return_address` / `rename column return_address to service_address`；token `T3727_MIGRATION_RENAME_PAIRED=1`。
  - 兼容路径：scratch 表先建 `service_address`（模拟已应用 001 的库）执行 20261224002 up SQL → 表列变为 `return_address`、`service_address` 不存在；执行 down SQL → 还原；token `T3727_MIGRATION_APPLIED_OLD_COMPAT=1`（只读迁移文件、不新写 DDL 夹具；使用 scratch DB 执行 SQL 文件内容）。

## 9. 前端测试与证据 runner

- **新增 `frontend-mobile/src/components/AddressSelector.jsx`**（见 §3）；更新 `frontend-mobile/src/utils/addressFlow.mjs` + `addressFlow.test.mjs` 增加 `formatAddressSnapshot` 与 `saveCheckoutAddress` 返回 `address` 的断言（保留既有 40002/409/网络用例断言）。
- **新增 `frontend-mobile/scripts/page-smoke/address-selector-3727.test.jsx`**（vitest + jsdom `render`/`fireEvent`/`waitFor` + mock fetch）：
  - 内联未选：`返程地址 *`、`选择返程地址`、`用于维修完成后的寄回`、`NOTICE_BASE.color` (`C21838`) 颜色归一断言、无原生 HTML 控件（源码/渲染负例）。
  - 弹窗：打开调 `GET /api/user/addresses`；列表项字段/默认标签；长列表容器 `overflowY:auto` 或固定 `maxHeight`（内部滚动）；加载失败显示错误 + 重试并能重试成功；无地址直接进入新建表单。
  - 选择：自动高亮当前已选；无当前选择高亮默认但确认前不 `onChange`；未选时确认禁用；选择后确认回填；取消保留原值。
  - 新增：必填校验 `addressValidationMessage` 提示且不 POST；保存成功（HTTP 201/code 20000 返回对象）自动选中回填；重复 409/40900 + `data.address_id` alert 后自动选中既有并回填；40002 与网络错误保留表单并 alert（await 生效，不选中）；POST 后列表刷新。
  - 双端兼容断言：weapp 路径只用 Taro 组件（`env.isMiniProgram` 分支、无裸 `<div>/<input>/<select>` 在 weapp 可达分支；与 `AddressManager` 同构）。
- **更新 `frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx`**：
  - 创建页：说明文案/高亮保持；`AddressSelector` 内联未选必填拦截（未选提交 alert `请选择返程地址`、无 POST）；打开弹窗选地址确认 → 提交 payload `return_address` 精确快照（如 `张三 13800000000 北京市东城区 某路1号`）、无 `service_address` key、无旧输入/旧文案；263/267 行断言保留。
  - 详情页：新术语保留；`return_address` 有值显示 `返程地址`；空值 fallback `detail.customer.address`；两者皆空显示 `未填写`；旧 `上门/发回地址`/`service_address` 不出现；分段标签保留；员工 `done_repair` 面板收件地址显示 `return_address`（fixture 与 customer.address 不同值区分）及历史 fallback。
  - 工作台（`TechRepairSections` render）：待报价卡片展开报价面板显示 `返程地址` 与值，空值 `未填写`。
  - 报价表单空值/负数与支付页 label 回归断言保持；i18n 断言：`zh-CN.json` 含全部新 key（`返程地址 *`、`选择返程地址`、`用于维修完成后的寄回`、`修改`、`返程地址`、`请选择返程地址`、`未填写`、`取消`、`确认`、`+ 新增地址`、`地址加载失败，请重试`、`重试` 等）且 `"物流费"` 仍为 `"物流费"`，旧地址 key 不再被引用。
- **更新 Checkout 既有测试**：`checkout-address-save-2774.test.jsx`、`checkout-duplicate-address-2979.test.jsx`、`checkout-bottom-bar-3371.test.jsx`、`checkout-h5-scroll-3369.test.jsx`、`checkout-region-3558.test.jsx`（见 §7 翻转表）；新增/扩展 `address-selector-3727.test.jsx` 中 Checkout H5/weapp Single/Batch 四个实例断言：默认地址自动选中并显示摘要、修改弹窗选择已有、新建地址回填、重复 409 提示自动选中、取消保留、未选提交 `请选择收货地址` 阻止、`orders.delivery_address` 精确格式（单件与批量分别断言）、结算提交成功。
- **更新 `frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx`**：创建页用例的 fetch 桩返回一条地址（`GET /api/user/addresses`），提交前 `选择返程地址`→选中→`确认`；保留原照片/视频点击与载荷 token，并在提交载荷断言包含 `return_address` 快照（详见 §7）。
- **新增 `scripts/verify-3727-pc.mjs` 更新**（esbuild + headless Chromium；Chromium 缺失 exit 2 FAIL）：fixture 三场景：A `return_address='北京市朝阳区 1 号'` + customer.address 不同 → 显示 `返程地址` + 快照；B `return_address=''` + customer.address='默认地址' → 显示 fallback；C 两者皆空 → 显示 `未填写`；断言 `物流费/上门费预估` 保留、无旧 `上门/发回地址`、`分段物流费（实填）`/`分段物流费登记`/`第 1 段物流费 50.00 元` 不变、无 JS 错误。
- **更新 `scripts/verify-3727.sh`**（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3727`，末行 `verify_lib_finish 3727`；`r1|r2|r3|r4|r5|r6|r7|all`；重命令经 `heavy-run.sh --scope host`；Go/Node22/deps 环境复用既有 `go_env`/`node22_env`/`ensure_frontend_deps`）：
  - `r1`：`cd backend && heavy go build ./...` + `heavy go test ./handlers -run '^TestRepairServiceReturnAddress3727$' -count=1 -v` + `heavy go test ./database -run '^TestRepair3727_' -count=1 -v` + 受影响既有创建测试定向回归 `heavy go test ./handlers -run '^(TestRepairService|TestCreateRepairService|TestRepair3656|TestReceive2116|TestStart2116|TestComplete2116|TestAdjust2116|TestListTasks2116|TestDispatch2122|TestSelectTechnician2122|TestListTasks2122|TestGet2125|TestListTasks2128|TestListMerchantRepairServices)' -count=1`（覆盖 F9 8 个文件）；写 `docs/evidence/3727/R1-backend-address-migration.txt`，断言 emit `R1_GO_HANDLER_REGRESSION_EXIT=0`。
  - `r2`：`cd backend && heavy go test ./handlers -run '^TestRepairServiceTermsAndAmounts3727$' -count=1 -v`；写 `docs/evidence/3727/R2-backend-terms-amounts.txt`。
  - `r3`：Node 22 `heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-3727.test.jsx scripts/page-smoke/shortfall-payment-param-3399.test.jsx` + `heavy node scripts/i18n-inventory-build.mjs --self-test` + `heavy node scripts/i18n-inventory-verify.mjs` + `sed -n '263p;267p'` 行断言；写 `docs/evidence/3727/R3-mobile-render-i18n.txt`。
  - `r4`：Node 22 ESLint（修改的 mobile 源文件/测试：`AddressSelector.jsx`、`addressFlow.mjs`、`RepairServiceCreate.jsx`、`RepairServiceDetail.jsx`、`TechRepairSections.jsx`、`Checkout.jsx`、`pages-weapp/Checkout.jsx`、`repair-service-3727.test.jsx`、`address-selector-3727.test.jsx`、`repair-service-filepicker-3723.test.jsx`、更新后的 checkout 测试，no-undef=0）+ 维修服务 smoke 回归（3657、3661、3677、3680、3689、3697、3721、3723、3727、3399；其中 3723 已按 §7 补选地址步骤）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生标签探针（排除 `base.wxml`）；写 `docs/evidence/3727/R4-mobile-build-weapp.txt`。
  - `r5`：Node 运行 `heavy node scripts/verify-3727-pc.mjs` + `heavy node scripts/verify-3718-pc.mjs`（夹具/期望同步后回归）+ PC ESLint（`MerchantRepairList.jsx` no-undef=0）+ fresh `npm run build`（frontend-pc）；写 `docs/evidence/3727/R5-pc-render-build.txt`，断言 emit `R5_PC_3718_REGRESSION_EXIT=0`。
  - `r6`：文档静态断言（`grep -F`：api/ui/cases/database 含 `return_address` / `请选择返程地址` / `返程地址 *` / `用于维修完成后的寄回` / `返程地址` / 共享选择器说明 / `| return_address | varchar(500) | NOT NULL, DEFAULT '' | #3727`；旧 `上门/发回地址`/`service_address` 不再作为契约出现）+ 范围守恒断言（`zh-CN.json` `"物流费": "物流费"`、分段物流/寄递标签/AddLegFee 错误文案仍在；基于 `git merge-base origin/develop HEAD` 的变更文件集合不包含 `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/RepairRequestDetail.jsx`、`frontend-mobile/src/pages/RepairQuote.jsx`、`frontend-pc/src/pages/admin/repair/RepairConfigPage.jsx`；Checkout 双文件允许并必须出现）；写 `docs/evidence/3727/R6-docs-scope-static.txt`。
  - `r7`：Node 22 `node --test src/utils/addressFlow.test.mjs`（frontend-mobile 目录）+ `heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/address-selector-3727.test.jsx scripts/page-smoke/checkout-address-save-2774.test.jsx scripts/page-smoke/checkout-duplicate-address-2979.test.jsx scripts/page-smoke/checkout-bottom-bar-3371.test.jsx scripts/page-smoke/checkout-h5-scroll-3369.test.jsx scripts/page-smoke/checkout-region-3558.test.jsx`；写 `docs/evidence/3727/R7-address-selector-checkout.txt`。
  - `/work` 在 fix commit 后生成 `docs/evidence/3727/plan.md`（与本评论逐字一致）、`evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit`=最新 fix commit，`build` 含短码，`checks_applied` 含 5 个已选模块）、`pre-ready-3727.json`（`pre-ready-check.sh` P12/P21 等通过）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `return_address` 模型/rename 迁移/创建必填/详情返回 + 8 个既有后端创建测试适配定向回归 | `backend/models/models.go`、`backend/handlers/repair_service.go`、`backend/database/db.go`、`backend/database/migrations/20261224002_rename_service_address_to_return_address.up.sql`、`backend/database/migrations/20261224002_rename_service_address_to_return_address.down.sql`、`backend/handlers/repair_service_3727_test.go`、`backend/database/db_artifacts_3727_test.go`、`backend/handlers/repair_service_test.go`、`backend/handlers/repair_service_2248_test.go`、`backend/handlers/repair_service_adjust_3622_test.go`、`backend/handlers/repair_service_adjust_split_3662_test.go`、`backend/handlers/repair_service_quote_flow_2293_test.go`、`backend/handlers/repair_service_receive_2116_test.go`、`backend/handlers/repair_service_tenant_2134_test.go`、`backend/handlers/repair_visibility_3656_test.go` | `bash scripts/verify-3727.sh r1`（真实 `POST /api/user/repair-services` + `GET /api/user/repair-services/:id` handler + 迁移工件/文件测试 + 受影响 handler 定向 `go test -run` 回归） | 创建带首尾空白地址 / 缺省 / 空串 / 纯空白 / 501 字符；创建后改地址簿；scratch 老库含 `service_address` 执行 002 up/down；scratch 缺失 `return_address` 负例；8 个既有测试文件的创建夹具补地址后回归 | backend（Go handler + PG 测试库） | 空白 trim 后落 `return_address` 并由详情 `repair.return_address` 返回；缺失/空白 40002「请选择返程地址」；>500 40002「返程地址过长（≤500）」；快照不受地址簿修改影响；20261224002 工件登记+负例可检测；up/down 成对且兼容旧库；受影响既有 handler 测试回归 exit 0 | `bash scripts/verify-3727.sh r1` → `docs/evidence/3727/R1-backend-address-migration.txt` |
| R2 服务线术语统一 + 金额 0/空宽容解析 + 负数拒绝 + AddLeg 不变（回归） | `backend/handlers/repair_service.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/repair_service_3727_test.go` | `bash scripts/verify-3727.sh r2`（真实 Quote/Dispatch/AddLegFee handler + `loadRepairServicePayment`） | Quote/Dispatch/AddLegFee 各 `0`/省略/`null`/`""` 与负数；Dispatch 触发补缴通知；结算后支付明细 | backend（Go handler + PG 测试库） | 报价时间线 `物流费/上门费预估`；补缴通知 label/title/content 新术语；预付/补缴支付 label 新术语；空值归 0 成功；负数对应 40002 文案；AddLegFee 既有错误文案与 `第 N 段物流费` 保留 | `bash scripts/verify-3727.sh r2` → `docs/evidence/3727/R2-backend-terms-amounts.txt` |
| R3 移动端创建页说明/高亮保持 + 共享选择器必填/快照 + 详情/工作台/报价/支付渲染 + i18n/263-267 行 | `frontend-mobile/src/pages/RepairServiceCreate.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/components/AddressSelector.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/i18n/locales/zh-CN.json`、`frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx` | `bash scripts/verify-3727.sh r3`（vitest jsdom render 生产组件 + i18n inventory 自检/校验 + 行号断言） | 创建页未选地址提交/选地址提交；详情有 `return_address`/空+fallback/皆空；员工 done_repair 面板；工作台待报价卡片；报价空/0/负数；支付补缴/预付明细 | mobile H5 共享组件（jsdom render） | 说明文案与高亮保持；`返程地址 *`/`选择返程地址`/`用于维修完成后的寄回`/摘要+`修改`；未选 alert `请选择返程地址` 且无 POST；payload `return_address` 快照无 `service_address`；详情/工作台/面板 `返程地址` 与 fallback/`未填写`；新术语正确旧术语不出现；i18n key 齐全且 inventory verify/self-test 通过；263/267 行原文不变 | `bash scripts/verify-3727.sh r3` → `docs/evidence/3727/R3-mobile-render-i18n.txt` |
| R4 移动端 lint/维修服务回归/build:h5/build:weapp/wxml 探针（含 3723 创建选地址回归） | `frontend-mobile/src/components/AddressSelector.jsx`、`frontend-mobile/src/utils/addressFlow.mjs`、`frontend-mobile/src/pages/RepairServiceCreate.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx`、相关 page-smoke 测试 | `bash scripts/verify-3727.sh r4`（ESLint + vitest render 回归 + fresh build:h5 + fresh build:weapp + wxml 探针） | fix commit 后干净 worktree；Node 22；3723 创建提交已先选地址 | mobile H5 + weapp 构建产物 | ESLint exit 0 且 no-undef=0；既有维修服务 smoke 回归 exit 0；build:h5/build:weapp 均 exit 0；dist-weapp wxml 原生 HTML 标签计数 0 | `bash scripts/verify-3727.sh r4` → `docs/evidence/3727/R4-mobile-build-weapp.txt` |
| R5 PC 服务单详情 `返程地址`/fallback/`未填写` 真实 DOM 渲染 + lint/build + #3718 PC 回归 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3727-pc.mjs`、`scripts/verify-3718-pc.mjs` | `bash scripts/verify-3727.sh r5`（esbuild + headless Chromium DOM render + `verify-3718-pc.mjs` 回归 + ESLint + fresh PC build） | fixture 服务单 A 有 `return_address`/B 空+customer.address/C 皆空；#3718 夹具改 `return_address`/`返程地址` | PC（headless Chromium DOM） | 详情显示 `返程地址` + 快照/fallback/`未填写`；`物流费/上门费预估` 保留；旧 `上门/发回地址` 不出现；分段标签不变；无 JS 错误；ESLint no-undef=0；PC build exit 0；#3718 PC 回归 exit 0 | `bash scripts/verify-3727.sh r5` → `docs/evidence/3727/R5-pc-render-build.txt` |
| R6 核心/案例/数据库文档同步 + 范围守恒静态断言 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md`、`docs/spec/database/database.md`、`scripts/i18n-inventory-build.mjs`、`scripts/i18n-inventory-verify.mjs`、`docs/ops/i18n-inventory.csv`、`docs/ops/i18n-inventory.md` | `bash scripts/verify-3727.sh r6`（`grep -F` 静态规则断言 + 变更文件范围守恒断言） | 修后树 | docs / 静态断言 | api.md 含 `return_address`/必填 40002/宽容金额/新术语；ui.md 含创建页说明/共享选择器/详情展示/Checkout 共用；cases RS-01/RS-12 含新字段与 fallback；database.md 含 `return_address` 列与迁移说明；排除文件未被修改且共享 `"物流费"` key/分段/寄递标签/AddLegFee 文案原样 | `bash scripts/verify-3727.sh r6` → `docs/evidence/3727/R6-docs-scope-static.txt` |
| R7 共享地址选择器 + Checkout H5/weapp Single/Batch 渲染与回归 | `frontend-mobile/src/components/AddressSelector.jsx`、`frontend-mobile/src/utils/addressFlow.mjs`、`frontend-mobile/src/utils/addressFlow.test.mjs`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/address-selector-3727.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-bottom-bar-3371.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx` | `bash scripts/verify-3727.sh r7`（node --test helper + vitest jsdom render 组件/四实例） | 内联未选/已选；弹窗加载/失败重试/长列表/默认高亮/确认禁用/回填/取消；新增校验/成功/重复 409/40002/网络错误；Checkout H5/weapp Single/Batch 默认选中/修改/新建/重复/取消/必填/提交快照 | mobile H5 共享组件 + weapp 渲染路径（jsdom + 源码分支断言） | 内联仅摘要+修改，未选显示选择链接；弹窗内部滚动、自动选中当前/默认高亮、确认回填、取消保留；新增成功自动选中、重复自动选中+提示、错误保留表单+提示；列表失败可重试；weapp 无原生 HTML 控件；Checkout 四实例 `orders.delivery_address` 格式一致且回归通过；既有检查翻转后语义符合 §7 | `bash scripts/verify-3727.sh r7` → `docs/evidence/3727/R7-address-selector-checkout.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | handler+PG+migration-test | 真实 Gin handler + testfixtures PG + rename 迁移工件/文件/旧库兼容测试 + 8 个既有创建测试夹具的 handler 定向回归 |
| R2 | handler+PG | 真实 Quote/Dispatch/AddLegFee/支付明细 handler + PG（回归） |
| R3 | render | vitest jsdom 真实 render 共享组件 + i18n 脚本自检/校验 + 源码行号断言 |
| R4 | build | ESLint + vitest 维修服务回归 + fresh build:h5/build:weapp + wxml 探针 |
| R5 | render | esbuild + headless Chromium 真实 DOM 渲染 PC Modal + ESLint + build |
| R6 | static | 四篇文档与 i18n inventory 静态断言 + 范围守恒 |
| R7 | render | vitest jsdom 真实 render AddressSelector + Checkout 四实例 + node --test helper |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | PG `setupRepairServiceFixture`：顾客/维修师/商户；POST body 含 `return_address` 变体（首尾空白、缺省、空串、纯空白、501 字符）；创建后改 `user_addresses`；scratch 表含 `service_address` 执行 002 up/down；scratch 表含/缺 `return_address`；F9 8 个既有创建测试夹具补合法 `return_address` | `bash scripts/verify-3727.sh r1`（`POST /api/user/repair-services` + `GET /api/user/repair-services/:id` + migration tests + 受影响 handler 定向 `go test -run` 回归） | `docs/evidence/3727/R1-backend-address-migration.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_RETURN_ADDR_CREATED=1` `T3727_RETURN_ADDR_REQUIRED_REJECTED=1` `T3727_RETURN_ADDR_TOO_LONG_REJECTED=1` `T3727_RETURN_ADDR_GET_RETURNS=1` `T3727_RETURN_ADDR_SNAPSHOT_IMMUTABLE=1` `T3727_MIGRATION_ARTIFACT=1` `T3727_MIGRATION_MISSING_DETECTED=1` `T3727_MIGRATION_RENAME_PAIRED=1` `T3727_MIGRATION_APPLIED_OLD_COMPAT=1` `R1_GO_BUILD_EXIT=0` `R1_GO_ADDRESS_TEST_EXIT=0` `R1_GO_MIGRATION_TEST_EXIT=0` `R1_GO_HANDLER_REGRESSION_EXIT=0` | 未 trim 落库；缺省/空白被接受；>500 未拒绝；详情不返回 `return_address`；快照随地址簿变化；仍断言 001 `service_address` 工件导致迁移后失败；缺列负例漏检；002 up/down 缺失或方向错误；旧库改名失败；8 个既有创建测试任一仍缺 `return_address` 导致回归失败；编译/测试非 0 |
| R2 | PG 服务单生命周期 fixture：报价→接受→支付→寄出→收货→完成→发回；金额变体（0、缺省、null、""、-1）；补缴场景 actual > prepaid；mock 支付记录 | `bash scripts/verify-3727.sh r2`（真实 Quote/Dispatch/AddLegFee/`loadRepairServicePayment`） | `docs/evidence/3727/R2-backend-terms-amounts.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_QUOTE_TIMELINE_TERM=1` `T3727_PAYMENT_PREPAY_TERM=1` `T3727_PAYMENT_SHORTFALL_TERM=1` `T3727_SHORTFALL_NOTIFY_TERM=1` `T3727_ADDLEG_MESSAGES_UNCHANGED=1` `T3727_QUOTE_ZERO_EMPTY_ACCEPTED=1` `T3727_QUOTE_NEGATIVE_REJECTED=1` `T3727_DISPATCH_ZERO_EMPTY_ACCEPTED=1` `T3727_DISPATCH_NEGATIVE_REJECTED=1` `T3727_ADDLEG_ZERO_EMPTY_ACCEPTED=1` `T3727_ADDLEG_NEGATIVE_REJECTED=1` `R2_GO_TEST_EXIT=0` | 任一新术语回退旧文案；空值/null/"" 绑定失败；负数未拒绝或错误码/文案不符；AddLegFee 既有错误文案或 `第 N 段物流费` 被改；测试非 0 |
| R3 | vitest jsdom：Create/Detail/QuoteForm/Payment/TechRepairSections mock fetch；未选/已选地址；`return_address` 有值/空+fallback/皆空；`zh-CN.json` 真身；`RepairServiceCreate.jsx` 第 263/267 行 | `bash scripts/verify-3727.sh r3`（vitest render + i18n inventory build/verify + 行号断言） | `docs/evidence/3727/R3-mobile-render-i18n.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_MOBILE_RENDER_OK=1` `T3727_CREATE_NOTICE_TEXT=1` `T3727_CREATE_HIGHLIGHT_COLOR=1` `T3727_CREATE_HIGHLIGHT_ONLY=1` `T3727_CREATE_RETURN_ADDRESS_INLINE=1` `T3727_CREATE_RETURN_ADDRESS_REQUIRED=1` `T3727_CREATE_RETURN_ADDRESS_PAYLOAD=1` `T3727_DETAIL_TERMS_UPDATED=1` `T3727_DETAIL_OLD_TERMS_ABSENT=1` `T3727_DETAIL_RETURN_ADDRESS_DISPLAY=1` `T3727_DETAIL_RETURN_ADDRESS_FALLBACK=1` `T3727_DETAIL_RETURN_ADDRESS_UNFILLED=1` `T3727_DETAIL_RETURN_ADDRESS_OLD_ABSENT=1` `T3727_STAFF_DISPATCH_RETURN_ADDRESS=1` `T3727_TECH_WORKBENCH_RETURN_ADDRESS=1` `T3727_QUOTE_TERMS_UPDATED=1` `T3727_QUOTE_EMPTY_ZERO=1` `T3727_QUOTE_NEGATIVE_ALERT=1` `T3727_PAYMENT_LABEL_RENDER=1` `T3727_I18N_KEYS_PRESENT=1` `T3727_I18N_INVENTORY_VERIFY=1` `T3727_CREATE_LINES_263_267=1` `R3_VITEST_EXIT=0` `R3_I18N_SELF_TEST_EXIT=0` | 高亮颜色非 `#C21838` 或整段；出现旧 `上门/发回地址`/`service_address`；未选仍发 POST；payload 无 `return_address` 或非快照格式；详情不 fallback/不显示未填写；面板用 customer.address 而非快照；i18n key 缺失/旧 key 残留/inventory verify 失败；263/267 行偏移；vitest 非 0 |
| R4 | fix commit 后干净 worktree；Node 22；mobile 依赖；维修服务/支付 smoke 测试集合（含 3723 先选地址再提交）；fresh dist-h5/dist-weapp | `bash scripts/verify-3727.sh r4`（ESLint + vitest 回归 + build:h5 + build:weapp + wxml 探针） | `docs/evidence/3727/R4-mobile-build-weapp.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_WEAPP_RENDER_PROBE=1` `T3727_MOBILE_ESLINT_UNDEF=0` `R4_MOBILE_ESLINT_EXIT=0` `R4_MOBILE_REGRESSION_EXIT=0` `R4_BUILD_H5_EXIT=0` `R4_BUILD_WEAPP_EXIT=0` `T3727_WEAPP_RAW_HTML_COUNT=0` `R4_CMD_EXIT=0` | ESLint no-undef>0 或失败；维修服务 smoke 回归失败（含 3723 未适配必填地址）；build:h5/weapp 失败；dist-weapp wxml 出现原生 HTML 交互/媒体标签（base.wxml 外） |
| R5 | esbuild + headless Chromium：PC `MerchantRepairList` 详情 Modal，fixture 服务单 A `return_address='北京市朝阳区 1 号'` + customer.address 不同、B `return_address=''` + customer.address='默认地址'、C 两者空；权限/接口 mock；`verify-3718-pc.mjs` 夹具 `return_address`/期望 `返程地址` | `bash scripts/verify-3727.sh r5`（`node scripts/verify-3727-pc.mjs` + `node scripts/verify-3718-pc.mjs` + ESLint + fresh PC build） | `docs/evidence/3727/R5-pc-render-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_PC_DOM_RENDER=1` `T3727_PC_LABEL_RENDER=1` `T3727_PC_RETURN_ADDRESS_RENDER=1` `T3727_PC_RETURN_ADDRESS_FALLBACK=1` `T3727_PC_RETURN_ADDRESS_UNFILLED=1` `T3727_PC_OLD_ADDRESS_LABEL_ABSENT=1` `T3727_PC_SEGMENT_LABEL_UNCHANGED=1` `T3727_PC_NO_JS_ERRORS=1` `R5_PC_ESLINT_UNDEF=0` `R5_PC_ESLINT_EXIT=0` `R5_PC_BUILD_EXIT=0` `R5_PC_3718_REGRESSION_EXIT=0` `R5_CMD_EXIT=0` | 详情仍显示 `上门/发回地址`/`service_address`；有快照不显示；空快照不 fallback/不显示 `未填写`；分段标签被改；JS 错误；ESLint/build/#3718 回归失败；Chromium 缺失按 exit 2 FAIL |
| R6 | 修后树 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/repair-service.md` / `docs/spec/database/database.md` / `scripts/i18n-inventory-build.mjs` / `scripts/i18n-inventory-verify.mjs` / `docs/ops/i18n-inventory.csv` / `docs/ops/i18n-inventory.md`；`git merge-base origin/develop HEAD` 变更文件集合 | `bash scripts/verify-3727.sh r6`（`grep -F` + 范围守恒静态断言） | `docs/evidence/3727/R6-docs-scope-static.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOC3727_API_RETURN_FIELD=1` `DOC3727_API_AMOUNT_TOLERANCE=1` `DOC3727_API_LABEL_TERMS=1` `DOC3727_UI_CREATE_NOTICE=1` `DOC3727_UI_RETURN_ADDRESS=1` `DOC3727_UI_CHECKOUT_SELECTOR=1` `DOC3727_CASE_RS01=1` `DOC3727_CASE_RS12=1` `DOC3727_DB_COLUMN=1` `T3727_SCOPE_UNCHANGED=1` `R6_CMD_EXIT=0` | 任一文档缺 `return_address`/必填/fallback/选择器说明/列定义；旧 `上门/发回地址`/`service_address` 仍在契约文档；`zh-CN.json` `"物流费"` 被改；分段物流/寄递标签/AddLegFee 错误文案被改；变更文件包含排除范围（OrderDetail/Payment/pages-weapp/payment/RepairRequestDetail/RepairQuote/RepairConfigPage）；Checkout 文件未迁移 |
| R7 | vitest jsdom：AddressSelector 各状态 mock fetch（列表空/长/失败、默认地址、新增成功 201/20000、409 重复、40002、网络错误）；Checkout H5/weapp Single/Batch mock 地址/订单接口；`addressFlow.test.mjs` | `bash scripts/verify-3727.sh r7`（node --test + vitest render 组件/四实例） | `docs/evidence/3727/R7-address-selector-checkout.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_ADDRESS_FLOW_HELPER=1` `T3727_SELECTOR_RENDER_OK=1` `T3727_SELECTOR_INLINE_UNSELECTED=1` `T3727_SELECTOR_INLINE_SELECTED=1` `T3727_SELECTOR_MODAL_LIST=1` `T3727_SELECTOR_INTERNAL_SCROLL=1` `T3727_SELECTOR_DEFAULT_HIGHLIGHT=1` `T3727_SELECTOR_CONFIRM_DISABLED=1` `T3727_SELECTOR_CONFIRM_BACKFILL=1` `T3727_SELECTOR_CANCEL_KEEPS=1` `T3727_SELECTOR_ADD_VALIDATE=1` `T3727_SELECTOR_CREATE_AUTOSELECT=1` `T3727_SELECTOR_DUPLICATE_AUTOSELECT=1` `T3727_SELECTOR_ERROR_KEEPS_FORM=1` `T3727_SELECTOR_LIST_RETRY=1` `T3727_SELECTOR_NO_RAW_HTML=1` `T3727_CHECKOUT_DEFAULT_SELECTED=1` `T3727_CHECKOUT_SINGLE_ADDRESS=1` `T3727_CHECKOUT_BATCH_ADDRESS=1` `T3727_CHECKOUT_WEAPP_SINGLE=1` `T3727_CHECKOUT_WEAPP_BATCH=1` `T3727_CHECKOUT_DELIVERY_FORMAT=1` `T3727_CHECKOUT_REGRESSION_FIXED=1` `R7_NODE_TEST_EXIT=0` `R7_VITEST_EXIT=0` | 内联铺开整个列表或仍显示旧 radio 表单；弹窗列表不滚动/撑高页面；未选可确认；取消改值；默认高亮提前回填；新增不校验；成功不自动选中；重复不提示/不选中；错误静默或清空表单；加载失败当无地址；weapp 渲染裸原生 HTML 控件；`delivery_address` 格式变化或缺失；Checkout 单件/批量任一实例未迁移；测试非 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3727`；dirty 统计排除 `docs/evidence/3727` 与 `tmp`）。
- row count：每条产物恰好 1 个 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论。
- ID set：R1–R7 token 见合同与 G0；名称逐字一致，禁止增删/改名。
- language：用户可见文案逐字中文：保留 `物流费/上门费预估`、`物流费/上门费校正`、`物流费/上门费补缴`、`物流费/上门费（元）`、`请填写正确的物流费/上门费预估`、`请填写正确的物流费/上门费`、`乐器送修方式*`、两段说明全文、`维修单需补缴物流费/上门费`、`实际物流费/上门费超出已付`、`报价金额不正确`、`物流费/上门费金额不正确`、`上门费金额不正确`、`当前状态不允许收取上门费`、`添加上门费失败`；新增 `返程地址 *`、`选择返程地址`、`用于维修完成后的寄回`、`修改`、`返程地址`、`请选择返程地址`、`未填写`、`取消`、`确认`、`+ 新增地址`、`地址加载失败，请重试`、`重试`、`请选择收货地址`、`选择收货地址`、`返程地址过长（≤500）`；排除项仍为原词（`物流费` 共享 key、`分段物流费登记`、`分段物流费（实填）`、`第 N 段物流费`、`物流公司`/`物流单号`/`物流信息`/`物流单信息栏`/`寄出物流`/`发回物流`）。
- title/section order：创建页依次为「试奏视频块 → 乐器送修方式* 标题 → 自行送修段 → 预约上门段 → 返程地址 * 内联态（选择链接+提示 / 摘要+修改） → 提交维修服务单按钮」；高亮仅 `到付`/`用户承担` 两个叶子（颜色 `C21838`）；地址弹窗内列表在滚动容器、底部取消/确认固定。
- derived values：高亮颜色归一后 `C21838`；快照 `formatAddressSnapshot` 输出与旧 `delivery_address` 模板逐字一致（含空格/邮编拼接）；`return_address` trim；空值金额统一 `0`；成功/拒绝 HTTP/code：200/20000、201/20000 与 400/40002/409/40900；token 布尔 1/0；`*_EXIT=0`、`*_UNDEF=0`、`T3727_WEAPP_RAW_HTML_COUNT=0`。
- provenance：全部产物在 fix commit 之后、干净工作树生成（`dirty=false`）；`evidence.json` 的 `commit` 等于最新 fix commit，`build` 含 commit 短码；`checks_applied` 含 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`contract-check.md`；`docs/evidence/3727/plan.md` 与 Accepted Plan 评论一致。
- negative：见 G0 各行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3727.sh r1` | `docs/evidence/3727/R1-backend-address-migration.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_RETURN_ADDR_CREATED=1` `T3727_RETURN_ADDR_REQUIRED_REJECTED=1` `T3727_RETURN_ADDR_TOO_LONG_REJECTED=1` `T3727_RETURN_ADDR_GET_RETURNS=1` `T3727_RETURN_ADDR_SNAPSHOT_IMMUTABLE=1` `T3727_MIGRATION_ARTIFACT=1` `T3727_MIGRATION_MISSING_DETECTED=1` `T3727_MIGRATION_RENAME_PAIRED=1` `T3727_MIGRATION_APPLIED_OLD_COMPAT=1` `R1_GO_BUILD_EXIT=0` `R1_GO_ADDRESS_TEST_EXIT=0` `R1_GO_MIGRATION_TEST_EXIT=0` `R1_GO_HANDLER_REGRESSION_EXIT=0` | 同左 | 未 trim 落库；缺省/空白被接受；>500 未拒绝；详情缺 `return_address`；快照随地址簿变动；仍保留 001 `service_address` 工件；缺列负例漏检；rename up/down 缺失或不兼容旧库；8 个既有创建测试任一未补 `return_address` 导致回归失败；编译/测试非 0 → 对应 token 反向即 FAIL | dev |
| R2 | `bash scripts/verify-3727.sh r2` | `docs/evidence/3727/R2-backend-terms-amounts.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_QUOTE_TIMELINE_TERM=1` `T3727_PAYMENT_PREPAY_TERM=1` `T3727_PAYMENT_SHORTFALL_TERM=1` `T3727_SHORTFALL_NOTIFY_TERM=1` `T3727_ADDLEG_MESSAGES_UNCHANGED=1` `T3727_QUOTE_ZERO_EMPTY_ACCEPTED=1` `T3727_QUOTE_NEGATIVE_REJECTED=1` `T3727_DISPATCH_ZERO_EMPTY_ACCEPTED=1` `T3727_DISPATCH_NEGATIVE_REJECTED=1` `T3727_ADDLEG_ZERO_EMPTY_ACCEPTED=1` `T3727_ADDLEG_NEGATIVE_REJECTED=1` `R2_GO_TEST_EXIT=0` | 同左 | 旧术语残留；空值/null/"" 绑定失败；负数未拒绝或错误文案不符；AddLegFee 既有错误文案或 `第 N 段物流费` 被改；测试非 0 → 对应 token 反向即 FAIL | dev |
| R3 | `bash scripts/verify-3727.sh r3` | `docs/evidence/3727/R3-mobile-render-i18n.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_MOBILE_RENDER_OK=1` `T3727_CREATE_NOTICE_TEXT=1` `T3727_CREATE_HIGHLIGHT_COLOR=1` `T3727_CREATE_HIGHLIGHT_ONLY=1` `T3727_CREATE_RETURN_ADDRESS_INLINE=1` `T3727_CREATE_RETURN_ADDRESS_REQUIRED=1` `T3727_CREATE_RETURN_ADDRESS_PAYLOAD=1` `T3727_DETAIL_TERMS_UPDATED=1` `T3727_DETAIL_OLD_TERMS_ABSENT=1` `T3727_DETAIL_RETURN_ADDRESS_DISPLAY=1` `T3727_DETAIL_RETURN_ADDRESS_FALLBACK=1` `T3727_DETAIL_RETURN_ADDRESS_UNFILLED=1` `T3727_DETAIL_RETURN_ADDRESS_OLD_ABSENT=1` `T3727_STAFF_DISPATCH_RETURN_ADDRESS=1` `T3727_TECH_WORKBENCH_RETURN_ADDRESS=1` `T3727_QUOTE_TERMS_UPDATED=1` `T3727_QUOTE_EMPTY_ZERO=1` `T3727_QUOTE_NEGATIVE_ALERT=1` `T3727_PAYMENT_LABEL_RENDER=1` `T3727_I18N_KEYS_PRESENT=1` `T3727_I18N_INVENTORY_VERIFY=1` `T3727_CREATE_LINES_263_267=1` `R3_VITEST_EXIT=0` `R3_I18N_SELF_TEST_EXIT=0` | 同左 | 文案/高亮/地址必填/快照 payload/详情 fallback/面板快照/已选省略/旧术语/i18n/行号任一不满足；vitest 或 i18n 校验非 0 → 对应 token 反向即 FAIL | dev |
| R4 | `bash scripts/verify-3727.sh r4` | `docs/evidence/3727/R4-mobile-build-weapp.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_WEAPP_RENDER_PROBE=1` `T3727_MOBILE_ESLINT_UNDEF=0` `R4_MOBILE_ESLINT_EXIT=0` `R4_MOBILE_REGRESSION_EXIT=0` `R4_BUILD_H5_EXIT=0` `R4_BUILD_WEAPP_EXIT=0` `T3727_WEAPP_RAW_HTML_COUNT=0` `R4_CMD_EXIT=0` | 同左 | ESLint no-undef>0 或失败；维修服务 smoke 回归失败；build:h5/weapp 失败；wxml 原生 HTML 标签计数 >0 → 对应 token 反向即 FAIL | dev |
| R5 | `bash scripts/verify-3727.sh r5` | `docs/evidence/3727/R5-pc-render-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_PC_DOM_RENDER=1` `T3727_PC_LABEL_RENDER=1` `T3727_PC_RETURN_ADDRESS_RENDER=1` `T3727_PC_RETURN_ADDRESS_FALLBACK=1` `T3727_PC_RETURN_ADDRESS_UNFILLED=1` `T3727_PC_OLD_ADDRESS_LABEL_ABSENT=1` `T3727_PC_SEGMENT_LABEL_UNCHANGED=1` `T3727_PC_NO_JS_ERRORS=1` `R5_PC_ESLINT_UNDEF=0` `R5_PC_ESLINT_EXIT=0` `R5_PC_BUILD_EXIT=0` `R5_PC_3718_REGRESSION_EXIT=0` `R5_CMD_EXIT=0` | 同左 | 详情标签/快照显示/fallback/未填写/旧标签隐藏/分段标签/无 JS 错误/ESLint/build/#3718 回归任一失败；Chromium 缺失 → 对应 token 反向即 FAIL | dev |
| R6 | `bash scripts/verify-3727.sh r6` | `docs/evidence/3727/R6-docs-scope-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC3727_API_RETURN_FIELD=1` `DOC3727_API_AMOUNT_TOLERANCE=1` `DOC3727_API_LABEL_TERMS=1` `DOC3727_UI_CREATE_NOTICE=1` `DOC3727_UI_RETURN_ADDRESS=1` `DOC3727_UI_CHECKOUT_SELECTOR=1` `DOC3727_CASE_RS01=1` `DOC3727_CASE_RS12=1` `DOC3727_DB_COLUMN=1` `T3727_SCOPE_UNCHANGED=1` `R6_CMD_EXIT=0` | 同左 | 任一文档缺新字段/必填/fallback/共享选择器说明/列定义；旧 `上门/发回地址`/`service_address` 残留；排除文件被改；共享 `"物流费"` key/分段/寄递/AddLegFee 文案被改；Checkout 双文件未迁移 → 对应 token 反向即 FAIL | dev |
| R7 | `bash scripts/verify-3727.sh r7` | `docs/evidence/3727/R7-address-selector-checkout.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_ADDRESS_FLOW_HELPER=1` `T3727_SELECTOR_RENDER_OK=1` `T3727_SELECTOR_INLINE_UNSELECTED=1` `T3727_SELECTOR_INLINE_SELECTED=1` `T3727_SELECTOR_MODAL_LIST=1` `T3727_SELECTOR_INTERNAL_SCROLL=1` `T3727_SELECTOR_DEFAULT_HIGHLIGHT=1` `T3727_SELECTOR_CONFIRM_DISABLED=1` `T3727_SELECTOR_CONFIRM_BACKFILL=1` `T3727_SELECTOR_CANCEL_KEEPS=1` `T3727_SELECTOR_ADD_VALIDATE=1` `T3727_SELECTOR_CREATE_AUTOSELECT=1` `T3727_SELECTOR_DUPLICATE_AUTOSELECT=1` `T3727_SELECTOR_ERROR_KEEPS_FORM=1` `T3727_SELECTOR_LIST_RETRY=1` `T3727_SELECTOR_NO_RAW_HTML=1` `T3727_CHECKOUT_DEFAULT_SELECTED=1` `T3727_CHECKOUT_SINGLE_ADDRESS=1` `T3727_CHECKOUT_BATCH_ADDRESS=1` `T3727_CHECKOUT_WEAPP_SINGLE=1` `T3727_CHECKOUT_WEAPP_BATCH=1` `T3727_CHECKOUT_DELIVERY_FORMAT=1` `T3727_CHECKOUT_REGRESSION_FIXED=1` `R7_NODE_TEST_EXIT=0` `R7_VITEST_EXIT=0` | 同左 | 共享选择器任一状态（内联/弹窗/滚动/默认高亮/确认禁用/回填/取消/校验/新增/重复/错误/重试/无原生 HTML）或 Checkout 四实例（默认/单件/批量/weapp/格式/回归翻转）失败；node/vitest 非 0 → 对应 token 反向即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3727/R1-backend-address-migration.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R2-backend-terms-amounts.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R3-mobile-render-i18n.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R4-mobile-build-weapp.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R5-pc-render-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R6-docs-scope-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R7-address-selector-checkout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3727 正文（含 2026-12-25 调整需求 3：`return_address` 必填快照、共享地址选择组件、详情各处可见/fallback、Checkout 迁移）与 Owner 评论 #5 口径调整；①b `/work` Plan Gap 评论（2026-12-25T00:18:16Z：8 个既有后端测试文件创建夹具必须补 `return_address` 并纳入 Files，见 §8.1）；② 已合入基线 `origin/develop` `e1ea7ec38`（PR #3734 merge `1cb59639d`，fix `423c18bf0`：需求 1/2/4 现状与证据 `docs/evidence/3727/*`）；③ 后端现状 `backend/models/models.go`（`RepairRequest.ServiceAddress`）、`backend/handlers/repair_service.go:560-640,684-870`、`backend/database/db.go:419-530`、`backend/database/migrations/20261224001_*`；④ 前端现状 `frontend-mobile/src/pages/RepairServiceCreate.jsx`、`RepairServiceDetail.jsx`、`components/TechRepairSections.jsx`、`pages/Checkout.jsx`、`pages-weapp/Checkout.jsx`、`components/AddressManager.jsx`、`utils/addressFlow.mjs`、`utils/addressFlow.test.mjs`、`pages/Checkout` 既有测试、`i18n/locales/zh-CN.json`、`scripts/i18n-inventory-build.mjs` / `verify.mjs`；⑤ PC 现状 `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:390-525`；⑥ 文档真值 `docs/spec/api/api.md` §7.15/§7.7、`docs/spec/ui/ui.md` §3.25 与结算页、`docs/cases/repair-service.md` RS-01/RS-12、`docs/spec/database/database.md:935-978`；⑦ 证据框架 `scripts/verify-lib.sh`、`scripts/verify-3723.sh`、`scripts/verify-3656.sh`、`scripts/verify-3680-pc.mjs`、`scripts/verify-3727.sh`、`scripts/verify-3727-pc.mjs`。
- **差异核对（开工即做）**：`git fetch origin --prune`；确认工作树基于 `origin/develop`（含 `1cb59639d`）；`git log --oneline -1 origin/develop` / `git merge-base --is-ancestor 1cb59639d origin/develop`；核对 `docs/evidence/3727/plan.md` 与 Accepted Plan 评论一致（`scripts/plan-source.sh --issue 3727 --fresh`）；若行号/结构与 F1–F8 不符 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。`rg -n "service_address|上门/发回地址|+ 使用新地址|返程地址" -- backend frontend-mobile/src frontend-pc/src scripts docs/spec docs/cases` 复核调用点。
- **Fixture → 状态 → 期望值推演**：R1 创建 body `{"description":"x","technician_id":fx.techID,"return_address":"  <快照>  "}` → DB `ReturnAddress`=trim 快照，GET `repair.return_address` 同值；缺省/`""`/`"   "` → 40002 `请选择返程地址` 且无行；501 字符 → 40002 `返程地址过长（≤500）`；改地址簿后 GET 仍原快照；scratch `service_address` 表执行 002 up → `return_address` 存在/旧列不存在，down 反向；scratch 缺 `return_address` → `verifyArtifacts` error；F9 8 个既有测试文件创建请求补 `return_address` 后定向 handler 回归 exit 0。R3 创建页未选提交 alert 且无 POST；选择地址确认后 payload `return_address` 精确快照；详情 `return_address` 优先 → `customer.address` → `未填写`；员工 done_repair 面板快照优先。R7 弹窗列表项选择/确认回填/取消保留/默认仅高亮/新增成功选中/重复 409 选中/40002 与网络错误保留表单；Checkout 提交 `delivery_address` 精确格式。R4 含 3723 创建页先选地址再提交。R5 PC 三场景 + #3718 PC 回归。R6 文档规则与范围断言。
- **损坏输入拒绝规则**：`return_address` 缺失/空白/超 500 返回 40002 且不落库；金额字段非整数/非空字符串/非法对象在对应 handler 返回各自 40002 业务文案（不静默归 0）；新建地址表单本地校验缺失字段/邮编格式不 POST，后端 40002 文案透传；重复地址 40900 结构化取 `data.address_id`/`data.address`（缺失 id fail-closed 保留表单提示，不自动选中不建单）；迁移 down 仅反向改名不触碰其它列。
- **工具盲区与替代**：selector 被 cap 丢弃模块（`db-migration-check`/`i18n-scan`/`render-smoke-check` 等）按 `SKIP:CHECK_NOT_SELECTED` 内联最小步骤执行（迁移由 `db_artifacts_3727_test.go` 覆盖、i18n 由 `i18n-inventory-build/verify` 覆盖、渲染由 vitest/Chromium 覆盖）；`i18n-inventory-build.mjs` 的 `NAME_ERROR_REPAIRS` 行号 263/267 必须原样保留并由 R3 断言；Checkout 双文件登记随抽取更新并由 R3 self-test 校验；wxml 原生标签探针仅覆盖编译产物静态标签，真实交互由 R3/R7 vitest render 与 R4 构建双覆盖；共享组件 weapp 分支通过 `env.isMiniProgram` 条件与源码断言 + wxml 探针双重验证。
- **测试夹具契约**：更新 `backend/handlers/repair_service_3727_test.go` 复用 `testfixtures.SetupTestDB(t)` + 同包 `setupRepairServiceFixture`；更新 `backend/database/db_artifacts_3727_test.go` 复用 `openScratch2360`，不新增 `gorm.Open`/`sql.Open`/局部 DDL(TRUNCATE)（迁移兼容测试在 scratch DB 上执行既有迁移 SQL 文件内容，如需建测试表用 scratch 既有 DDL 辅助）；`bash scripts/check-test-fixtures.sh` 应 `VIOLATIONS=0`（由 `/work` pre-ready 复核）。
- **端点表与契约三向核对**：本单不新增/不修改路由；既有端点 `POST /api/user/repair-services`、`GET /api/user/repair-services/:id`、`GET /api/repair-services`、`POST /api/repair-services/:id/quote`、`POST /api/repair-services/:id/legs`、`POST /api/repair-services/:id/dispatch`、`POST /api/pay/calculate`、`GET /api/admin/repair-services`、`GET /api/user/addresses`、`POST /api/user/addresses` 已在 `backend/main.go` 注册（`bash scripts/api-endpoint-check.sh --extract` 可复现）；`/work` Work Summary 必须包含 `### 契约三向核对`（docs/spec/api/api.md ↔ handler ↔ 前端组件/i18n）。
- **执行顺序**：先改 4 篇文档 + i18n 脚本 → 后端模型/迁移 002/db.go/handler/测试（含 §8.1 8 个既有测试文件补 `return_address`）→ 共享 `addressFlow.mjs` 与 `AddressSelector.jsx` → Create/Detail/TechRepairSections/Checkout H5/weapp/Payment 回归确认 → PC MerchantRepairList → 更新/新增前端测试并翻转旧断言（含 3723）→ 更新 `scripts/verify-3727-pc.mjs`、`scripts/verify-3718-pc.mjs` 与 `scripts/verify-3727.sh`（含 r7 与 r1 handler 回归）→ 重建 `docs/ops/i18n-inventory.csv/.md` → fix commit 后干净 worktree 运行 `bash scripts/verify-3727.sh all` 生成 R1–R7 产物 → 生成 `docs/evidence/3727/plan.md` / `evidence.json` / `pre-ready-3727.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 术语范围与映射：服务线统一为 `物流费/上门费*`（含时间线/通知/支付/PC 服务单详情）；分段物流费、寄递标签、租赁费用文案、旧 v3、共享 `zh-CN.json` `"物流费"` key 与 AddLegFee 错误文案一律不变（保留基线） | Architect（依据 Issue 范围与排除清单） | 已锁定：R2/R6 `T3727_ADDLEG_MESSAGES_UNCHANGED=1`、`T3727_SCOPE_UNCHANGED=1`、`T3727_PC_SEGMENT_LABEL_UNCHANGED=1` | 阻塞实现；越界修改即 FAIL |
| D2 `return_address` 结构：`VARCHAR(500) NOT NULL DEFAULT ''`；模型 JSON `return_address` 创建必填快照；Create trim 空/缺失 → 40002「请选择返程地址」，>500 → 40002「返程地址过长（≤500）」；保留 20261224001 迁移历史，新增 20261224002 rename up/down；`defaultMigrationArtifacts` 以 `20261224002 repair_requests.return_address` 替换旧 001 `service_address` 断言；8 个既有后端测试文件的创建夹具必须同步补 `return_address` 并纳入 R1 定向回归（Plan Gap） | Architect（依据 Issue 调整需求 3、#1986 迁移纪律与 Owner 评论 #5、2026-12-25 Plan Gap） | 已锁定：R1 13 token（含旧库兼容、迁移负例与 handler 回归） | 阻塞实现；缺迁移工件/旧断言残留导致迁移后启动失败/未 trim/必填缺失/既有测试夹具未补导致回归失败即 FAIL |
| D3 创建页说明文案与高亮：标题/两段正文精确按 Issue；仅 `到付`、`用户承担` 用 `NOTICE_BASE.color`（`#C21838`）嵌套 Taro `Text` 高亮；正文辅助样式；H5/weapp 共用 `.jsx` 且只用 Taro 组件；263/267 行号不变；新增文案全部 `t()` 且 zh-CN key 齐全 | Architect（依据 Issue 需求 2 与 i18n 策略） | 已锁定：R3 24 token + R4 wxml 探针 | 阻塞实现；颜色错误/整段高亮/行号漂移/原生标签均 FAIL |
| D4 地址展示（Rev 2 翻转）：每处详情统一展示 `返程地址`，值顺序 `rr.return_address → detail.customer.address → 未填写`（不再空值隐藏行）；顾客/员工/维修师共享详情、员工 `done_repair` 发回面板收件信息、维修师工作台待报价卡片/详情、PC `MerchantRepairList` 服务单详情 Modal 同步；文案统一 `返程地址`，旧 `上门/发回地址`/`service_address` 清除 | Architect（依据 Issue 调整需求 3.3 与 Owner 评论 #5） | 已锁定：R3 `T3727_DETAIL_RETURN_ADDRESS_*=1`、`T3727_STAFF_DISPATCH_RETURN_ADDRESS=1`、`T3727_TECH_WORKBENCH_RETURN_ADDRESS=1`、R5 `T3727_PC_RETURN_ADDRESS_*=1`、`T3727_PC_OLD_ADDRESS_LABEL_ABSENT=1` | 阻塞实现；任一承载处缺失/fallback 顺序错/旧文案残留即 FAIL |
| D5 金额接口宽容解析（保留）：服务流 logistics/上门费字段接受省略/`null`/`""`/`0` 并归一 0；负数/非法类型返回业务 40002（Quote「报价金额不正确」、Dispatch「物流费/上门费金额不正确」、AddLegFee 既有「上门费金额不正确」）；前端空/空白输入统一发 0 | Architect（依据 Issue 需求 4 与既有错误文案约束） | 已锁定：R2 12 token | 阻塞实现；绑定失败/负数放行/文案变化均 FAIL |
| D6 文档 Core Update 先行：`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md`、`docs/spec/database/database.md` 先改后改代码；i18n inventory 由脚本重建并同步 Checkout 行号登记；不引入 `send_mode`/送修方式选择器/自动上门费判定 | Architect（依据 AGENTS `## Core Documents` 与 Issue） | 已锁定：R6 11 token | 阻塞实现；文档缺项/旧字段残留或引入未要求业务字段即 FAIL |
| D7 共享地址选择器单一 owner：`frontend-mobile/src/components/AddressSelector.jsx` 为 RepairServiceCreate 与 Checkout H5/weapp Single/Batch 唯一地址选择/新建实现；`addressFlow.mjs` 为快照格式/校验/保存分流唯一出口；不得复制列表/表单/快照拼接；weapp 仅 Taro 组件（`View`/`Text`/`Button`/`Input`/`Picker`/`ScrollView`）；弹窗列表内部滚动、默认仅高亮、确认回填、取消保留、新增成功自动选中、重复 409 自动选中、40002/网络错误保留表单提示、加载失败错误+重试 | Architect（依据 Issue 需求 3.1 与仓库跨端复用原则） | 已锁定：R7 25 token + R4 wxml 探针 | 阻塞实现；Checkout 任一实例仍内联旧表单/复制实现/weapp 裸原生标签/跳过错误提示即 FAIL |
| D8 既有断言翻转：Checkout 地址测试改为弹窗流程（移除「不勾保存直接下单」「网络错误后继续下单」旧语义，409 语义保留但 DOM 改为摘要）；`repair-service-3727.test.jsx`/PC verify/i18n 行号登记/后端地址测试随 `return_address` 更新；`addressFlow.test.mjs` 既有 40002/409/网络 helper 语义保留 | Architect（语义变更必须翻转旧断言，见 §7） | 已锁定：R1/R3/R5/R7 合同 token；`T3727_CHECKOUT_REGRESSION_FIXED=1` | 阻塞实现；旧断言未翻转或新语义未覆盖即 FAIL |
| D9 证据与测试边界：R1/R2 后端 handler+PG 定向测试（含 8 个既有创建测试夹具的 handler 定向 `go test -run` 回归）与迁移工件测试；R3 vitest render + i18n 校验；R4 ESLint+维修服务回归（含 3723 选地址适配）+build:h5/weapp+wxml 探针；R5 headless Chromium DOM + #3718 PC 回归 + ESLint + build；R6 文档/范围静态；R7 node test helper + vitest 组件/Checkout 四实例；不跑全量测试套件（由批次 gate 承担） | Architect | 已锁定：Evidence Contract R1–R7 | 行命令漂移或替代证据即 FAIL |
| D10 测试夹具契约：更新 Go 测试仅经 `testfixtures.SetupTestDB`/`setupRepairServiceFixture`、`openScratch2360`；不新增直连/DDL/TRUNCATE | Architect | 已锁定：`check-test-fixtures.sh` PASS | 新增违规即 FAIL |
| D11 大小与检查索引：Workload Size=L（>5 文件 + 迁移/API/DB + 7 证据行）；selector 被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；`checks_applied` 含 5 个已选模块 | Architect | 已锁定 | `accept` 按 `size:L` 记录 |

## Out of Scope

- 不改租赁业务线费用逻辑/文案（`orders.shipping_fee`、OrderDetail/Payment 的 rent/damage/payment_shortfall 分支及文案）；不改旧 v3 维修工单链路（`repair_requests.type <> 'service'`，含 `''`/`warranty`，`RepairRequestDetail.jsx`、`RepairQuote.jsx`、`Payment.jsx` 的 `repair`/`requote` 分支、PC `RepairConfigPage.jsx`、`repair_quotes.logistics_fee`/`transit_logistics_fee`）。**例外（本版在范围内）**：Checkout H5/weapp Single/Batch 的地址选择/新建区块迁移为共享组件，仅改变地址选择 UI/校验路径，不改变租赁订单金额/结算/费用语义。
- 不改分段物流费相关数据/接口/文案（`repair_logistics_fees` 表、`POST /api/repair-services/:id/legs` 业务语义、时间线 `第 N 段物流费`、`分段物流费登记`、PC `分段物流费（实填）`、AddLegFee 既有错误文案）。
- 不改寄递提示标签（`物流公司`/`物流单号`/`物流信息`/`物流单信息栏`/`寄出物流`/`发回物流`）；不改共享字典 `zh-CN.json` 的 `"物流费"` key；不改 `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 源码（仅消费后端 label，由回归/构建覆盖）。
- 不引入送修方式选择器、`send_mode` 等业务字段，不实现上门费自动判定/距离计算；不新增/修改 API 路由；不在 #3727 实现维修师侧顾客手机号展示/权限扩展（由 #3728 承担；本单仅提供 `return_address` 字段与展示）。
- 不修改 `backend/database/migrations/20261224001_*` 历史文件内容（仅新增 002 并保留 001）；不跑全量后端/前端测试套件作为行级证据（由批次 gate 承担）；不执行预生产发布/清理/数据修复（部署侧/人工验收另立）。

## Dependencies

none

### Workload

- Size: L
- Basis: 约 46 个文件（后端模型/handler/迁移 002/db.go/2 个 3727 测试 + 8 个既有后端创建测试夹具适配 + 共享 AddressSelector + addressFlow + Create/Detail/TechRepairSections/Checkout 两文件 + i18n + PC 1 个源文件 + 7 个前端测试文件（含 3723）+ 2 个 i18n 脚本 + 证据脚本/验证器（含 verify-3718-pc）+ 4 篇文档 + inventory 产物）；1 个 rename 迁移 + API 字段语义变更 + 7 条证据合同行；无外部依赖
- Confidence: medium

### Files（变更文件清单）

实现与测试：

- `backend/models/models.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/payment_calculate.go`
- `backend/database/db.go`
- `backend/database/migrations/20261224002_rename_service_address_to_return_address.up.sql`
- `backend/database/migrations/20261224002_rename_service_address_to_return_address.down.sql`
- `backend/database/db_artifacts_3727_test.go`
- `backend/handlers/repair_service_3727_test.go`
- `backend/handlers/repair_service_test.go`
- `backend/handlers/repair_service_2248_test.go`
- `backend/handlers/repair_service_adjust_3622_test.go`
- `backend/handlers/repair_service_adjust_split_3662_test.go`
- `backend/handlers/repair_service_quote_flow_2293_test.go`
- `backend/handlers/repair_service_receive_2116_test.go`
- `backend/handlers/repair_service_tenant_2134_test.go`
- `backend/handlers/repair_visibility_3656_test.go`
- `frontend-mobile/src/components/AddressSelector.jsx`
- `frontend-mobile/src/utils/addressFlow.mjs`
- `frontend-mobile/src/utils/addressFlow.test.mjs`
- `frontend-mobile/src/pages/RepairServiceCreate.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/i18n/locales/zh-CN.json`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx`
- `frontend-mobile/scripts/page-smoke/address-selector-3727.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-bottom-bar-3371.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx`
- `scripts/verify-3727.sh`
- `scripts/verify-3727-pc.mjs`
- `scripts/verify-3718-pc.mjs`
- `scripts/i18n-inventory-build.mjs`
- `scripts/i18n-inventory-verify.mjs`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`
- `docs/spec/database/database.md`
- `docs/ops/i18n-inventory.csv`
- `docs/ops/i18n-inventory.md`

证据产物：

- `docs/evidence/3727/plan.md`
- `docs/evidence/3727/R1-backend-address-migration.txt`
- `docs/evidence/3727/R2-backend-terms-amounts.txt`
- `docs/evidence/3727/R3-mobile-render-i18n.txt`
- `docs/evidence/3727/R4-mobile-build-weapp.txt`
- `docs/evidence/3727/R5-pc-render-build.txt`
- `docs/evidence/3727/R6-docs-scope-static.txt`
- `docs/evidence/3727/R7-address-selector-checkout.txt`
- `docs/evidence/3727/evidence.json`
- `docs/evidence/3727/pre-ready-3727.json`

*Model: DeepSeek V4.1 Flash 1214*


