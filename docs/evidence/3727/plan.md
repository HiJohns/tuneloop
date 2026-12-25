## Accepted Plan (Rev 1)

Issue: #3727 — [Task] Unify repair service logistics fee terms and address
Checks-Index: v1

Tags: code:go, code:js, api-contract, doc, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,code:js,api-contract,doc,ui" --files "backend/models/models.go,backend/handlers/repair_service.go,backend/handlers/payment_calculate.go,frontend-mobile/src/pages/RepairServiceCreate.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/src/components/RepairServiceQuoteForm.jsx,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/api-path-check.md` / `prompts/checks/contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG` 无（tag 均为已知）；`WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,frontend-diag.md,db-migration-check.md` 未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、迁移、i18n、前端可达性、呈现契约由本文只读核对与 R1–R6 证据覆盖）。
> **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `go build`、`go test`、`npm`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> **端点写法**：本单不新增/不修改任何 API 路由；涉及既有端点 `POST /api/user/repair-services`、`GET /api/user/repair-services/:id`、`POST /api/repair-services/:id/quote`、`POST /api/repair-services/:id/legs`、`POST /api/repair-services/:id/dispatch`、`POST /api/pay/calculate`、`GET /api/admin/repair-services` 均已在 `backend/main.go` 与 `bash scripts/api-endpoint-check.sh --extract` 确认注册。

## 0. 现状核对（只读，baseline `origin/main` `14d0839fb`，`VERSION=1.0.130`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 服务流报价标签/校验仍为旧术语 | `frontend-mobile/src/components/RepairServiceQuoteForm.jsx:32,65`；`frontend-mobile/src/pages/RepairServiceDetail.jsx:152,584,636,1054`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:501` | 仅改顾客维修服务线（`repair_requests.type='service'`）与员工后台对应展示；分段物流费 `leg_fee`/`分段物流费（实填）`/`第 N 段物流费` 与 AddLegFee 错误文案保持 |
| F2 | 后端用户可见文案仍为旧术语 | `backend/handlers/repair_service.go:1201,2086,2098,2099`；`backend/handlers/payment_calculate.go:231,234,264` | 报价时间线 `物流预估`、补缴 `action_data.label`/通知标题/正文、支付页 `物流费补缴`/`物流费预估` 需同步；租赁/旧 v3 `repair`/`requote` 分支不动 |
| F3 | 创建页只有描述/照片/试奏视频，无送修方式说明与地址输入 | `frontend-mobile/src/pages/RepairServiceCreate.jsx:212-277` | 插入点在试奏视频块（`L247-272`）之后、提交按钮（`L274`）之前；无送修方式选择器 |
| F4 | `repair_requests` 无 `service_address` 列/模型字段/迁移工件 | `backend/models/models.go:686-724`；`backend/database/db.go:419-527`；`backend/database/migrations/`（最新 `20261222001`） | 新增 `service_address`（可空语义，空=默认物流送修），`GET /api/user/repair-services/:id` 已直接序列化 `models.RepairRequest`，模型加 JSON 字段即可随 `repair` 返回；详情页 PC 也走同一 GET（`MerchantRepairList.jsx:396`） |
| F5 | 金额字段当前强类型 `int64`，`null`/空串绑定失败；Quote/Dispatch 缺负数校验 | `backend/handlers/repair_service.go:1145-1155,1487,1910` | Quote 仅校验修理费/料钱 `<0`；Dispatch 无 `logistics_fee_cents <0` 校验；AddLegFee 已允许 0 并拒绝负数 |
| F6 | `RepairServiceCreate.jsx` 行号硬断言 263/267 | `scripts/i18n-inventory-build.mjs:42-43` | 新增 import/state/payload 必须保持第 263/267 行原文不变（用空行换位策略，详见 §2.1） |
| F7 | 既有测试写死旧标签 | `frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx:30,37`；`backend/handlers/bind_migration_2881_test.go`（AddLegFee/Quote 错误文案） | 服务流支付补缴标签随新文案更新并补负例；AddLegFee 现有错误文案与绑定断言保持不变 |

## [Core Update Required] Core Update（先文档后代码）

Issue 正文未包含 `## Core Update` / `## 核心修改`，但明确要求同步核心文档；按 `AGENTS.md` `## Core Documents` 与既有先例（#3673/#3679/#3724）以 `[Core Update Required]` 处理，以下文档先行更新：

1. `docs/spec/api/api.md`
   - §7.15.1 创建维修服务单：请求新增可选 `service_address`（string，trim 后 ≤500 字符，空白归一为空/未填；不填不传/空串按未填处理）；响应不变。
   - §7.15.3 详情：`repair.service_address` 返回进入字段（未填为空串 `""`）；说明空值=默认物流送修。
   - §7.15.5 报价：`quote_logistics_cents` 接受省略、`null`、空字符串 `""`、`0` 并归一为 `0`；负数或非法类型返回 `40002`「报价金额不正确」。修理费/料钱校验不变。
   - §7.15.8 分段物流费：`logistics_fee_cents` 接受省略、`null`、空字符串 `""`、`0` 并归一为 `0`；负数/非法返回既有 `40002`「上门费金额不正确」；既有 `当前状态不允许收取上门费` / `添加上门费失败` 不变。
   - §7.15.12 发回结算：`logistics_fee_cents` 接受省略、`null`、空字符串 `""`、`0` 并归一为 `0`；负数/非法返回 `40002`「物流费/上门费金额不正确」。
   - §7.15.13a 支付明细：`title`/`items[].label` 使用 `物流费/上门费补缴`（补缴）与 `物流费/上门费预估`（预付明细）；`GET /api/admin/repair-services` 服务单详情标签同步为 `物流费/上门费预估`。
   - §7.15 维修服务线文案：报价时间线 `物流费/上门费预估`、补缴通知标题 `维修单需补缴物流费/上门费` / 正文 `实际物流费/上门费超出已付` / 补缴 `action_data.label=物流费/上门费补缴`；租赁、旧 v3、分段物流费文案不变。
2. `docs/spec/ui/ui.md` §3.25
   - 创建页（RS-01）：试奏视频块之后、`提交维修服务单` 之前展示 `乐器送修方式*` 两段说明；仅 `到付` 与 `用户承担` 用 `#C21838` 高亮；下方新增 `上门/发回地址（选填）` 输入框（placeholder `请填写（上门或发回地址）`），可空。
   - 详情页（RS-12）：费用明细/寄回面板标签统一为 `物流费/上门费预估`、`物流费/上门费校正`、`物流费/上门费补缴`、`物流费/上门费（元）`；有 `service_address` 时展示 `上门/发回地址`。
   - 员工/维修师移动端详情与 PC `MerchantRepairList` 服务单详情同步标签与地址展示；分段物流费（`分段物流费登记` / `分段物流费（实填）` / `第 N 段物流费`）与寄递提示标签不变。
3. `docs/cases/repair-service.md` RS-01 / RS-12（及涉及费用文案的 RS-02/RS-03 口径）
   - RS-01：创建页新增送修方式说明（精确文案 + 高亮）与可选地址输入；调用 `POST /api/user/repair-services` 可携带 `service_address`。
   - RS-12：费用明细与地址展示使用统一术语；明确范围排除租赁/旧 v3/分段物流费/寄递标签。
4. `docs/spec/database/database.md` §2.32 `repair_requests` 表
   - 新增字段行：`service_address | varchar(500) | NOT NULL, DEFAULT '' | #3727: 上门/发回地址（选填；空=默认物流送修）`。
5. `docs/ops/i18n-inventory.csv` / `docs/ops/i18n-inventory.md`
   - 由 `node scripts/i18n-inventory-build.mjs` 重建（不手改），保持 `scripts/i18n-inventory-build.mjs` 的 `RepairServiceCreate.jsx` 行号断言 263/267 不变；`node scripts/i18n-inventory-verify.mjs` 通过。

## 1. 需求 1：服务线术语统一（精确映射与边界）

| 位置 | 旧文案 | 新文案 |
|------|--------|--------|
| `frontend-mobile/src/components/RepairServiceQuoteForm.jsx` | `物流费预估（元）` | `物流费/上门费预估（元）` |
| 同上 | `请填写正确的物流费预估` | `请填写正确的物流费/上门费预估` |
| `frontend-mobile/src/pages/RepairServiceDetail.jsx` | `物流费预估` | `物流费/上门费预估` |
| 同上 | `物流费校正` | `物流费/上门费校正` |
| 同上 | `物流费（元）`（实际/预估） | `物流费/上门费（元）`（实际/预估） |
| 同上 | `请填写正确的物流费` | `请填写正确的物流费/上门费` |
| `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx` | `物流费预估` | `物流费/上门费预估` |
| `backend/handlers/payment_calculate.go` | `物流费补缴`（title + item label） | `物流费/上门费补缴` |
| 同上 | `物流费预估`（item label） | `物流费/上门费预估` |
| `backend/handlers/repair_service.go` Quote 时间线 | `物流预估` | `物流费/上门费预估` |
| 同上 Dispatch 补缴 | `物流费补缴`（action_data.label） | `物流费/上门费补缴` |
| 同上 Dispatch 通知标题 | `维修单需补缴物流费` | `维修单需补缴物流费/上门费` |
| 同上 Dispatch 通知正文 | `实际物流费超出已付` | `实际物流费/上门费超出已付` |

- `frontend-mobile/src/components/TechRepairSections.jsx` 通过 `RepairServiceQuoteForm` 继承（不新增重复文案实现，不改该文件）。
- 支付页 `frontend-mobile/src/pages/Payment.jsx` 与 `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 的 `repair_service` 分支仅渲染后端返回的 `title`/`items[].label`，不改源码；由 R2 后端断言 + R3 H5 支付页渲染 + R4 weapp 构建/wxml 探针覆盖。
- 不改：`frontend-mobile/src/pages/RepairServiceDetail.jsx:39` 与 PC `MerchantRepairList.jsx:39` 的 `leg_fee: '分段物流费登记'`、PC `分段物流费（实填）`、后端 `AddLegFee` 错误文案（`上门费金额不正确` / `当前状态不允许收取上门费` / `添加上门费失败`）、时间线 `第 %d 段物流费`、寄递提示标签（`物流公司`/`物流单号`/`物流信息`/`寄出物流`/`发回物流` 等）、共享字典 `zh-CN.json` 的 `"物流费"` key、租赁 `orders.shipping_fee`/Checkout/OrderDetail/Payment 的 rent/damage/payment_shortfall 分支、旧 v3 维修工单链路、`repair_logistics_fees`/`POST /api/repair-services/:id/legs`。

## 2. 需求 2：下单页送修方式说明与高亮

### 2.1 插入与行号保护（`frontend-mobile/src/pages/RepairServiceCreate.jsx`）

- JSX 插入位置：现有试奏视频块 `</View>`（当前 L272）之后、`<Button ... onClick={submit}>`（当前 L274）之前。
- 结构（H5/weapp 共用同一 `.jsx`，只用 Taro `View`/`Text`/`Input`，禁止原生 HTML 标签）：
  1. 标题 `<Text>`：`t('乐器送修方式*')`，沿用页面标题样式（bold 13 / `#18181B`）。
  2. 第一段 `<Text>`（辅助文案样式 12 / `#71717A` / `lineHeight: '20px'`）：
     `t('自行送修：支持自送或快递寄送，维修完成并验收确认后，可前来自取或快递')` + `<Text style={{ color: NOTICE_BASE.color }}>{t('到付')}</Text>` + `t('寄回。')`。
  3. 第二段 `<Text>`（同样式）：
     `t('预约上门：支持预约维修师上门服务。根据上门地址所在地的距离，超距产生额外的维修师交通费及住宿费，由')` + `<Text style={{ color: NOTICE_BASE.color }}>{t('用户承担')}</Text>` + `t('。')`。
  4. 高亮仅局部：`到付` / `用户承担` 的嵌套 `<Text>` 颜色使用 `NOTICE_BASE.color`（导入 `frontend-mobile/src/utils/noticeStyles.mjs` 的 `NOTICE_BASE`，值 `#C21838`）；禁止 `#DC2626` / `#D97706`；其余正文保持常规辅助色。
- **行号 263/267 保护**：脚本 `scripts/i18n-inventory-build.mjs` 的 `NAME_ERROR_REPAIRS` 硬编码 `RepairServiceCreate.jsx` wcLine 263（`＋ 录制/选择试奏视频（≤60s）`）与 267（`＋ 选择试奏视频`）。实现时：
  - 在 L4 同一行 Taro 组件 import 增加 `Input`；用模块级空行（当前 L8）替换为 `import { NOTICE_BASE } from '../utils/noticeStyles.mjs'`；
  - 在组件内用现有空行（当前 L83）替换为 `const [serviceAddress, setServiceAddress] = useState('')`；提交 payload 在现有 `technician_id: selectedId,`（L146）同一行追加 `...(serviceAddress.trim() ? { service_address: serviceAddress.trim() } : {})`（不新增行）；
  - 输入框 `onInput` 内联 `e => setServiceAddress(getInputValue(e))`（Taro `Input`，`value={serviceAddress}`，placeholder `t('请填写（上门或发回地址）')`）。
  - 结果：所有编辑行均不超过 L267 的净行数，确保 `sed -n '263p;267p'` 逐字命中原有两行；`node scripts/i18n-inventory-build.mjs --self-test` 与 `node scripts/i18n-inventory-verify.mjs` 通过。

### 2.2 i18n

- 新增可见文案全部经 `t()`，在 `frontend-mobile/src/i18n/locales/zh-CN.json` 增加 key（源中文即 key）：`乐器送修方式*`、`自行送修：支持自送或快递寄送，维修完成并验收确认后，可前来自取或快递`、`到付`、`寄回。`、`预约上门：支持预约维修师上门服务。根据上门地址所在地的距离，超距产生额外的维修师交通费及住宿费，由`、`用户承担`、`。`、`上门/发回地址（选填）`、`请填写（上门或发回地址）`、`上门/发回地址`。
- 不改共享 key `"物流费"` 的值；`docs/ops/i18n-inventory.*` 由 `node scripts/i18n-inventory-build.mjs` 重建。

## 3. 需求 3：`service_address` 字段 / API / 迁移 / 展示

- **模型** `backend/models/models.go` `RepairRequest` 新增：`ServiceAddress string \`gorm:"type:varchar(500);not null;default:''" json:"service_address"\``；迁移注释：上门/发回地址（选填；空=默认物流送修）。
- **迁移** 新建成对文件：
  - `backend/database/migrations/20261224001_repair_request_service_address_3727.up.sql`：`ALTER TABLE repair_requests ADD COLUMN IF NOT EXISTS service_address VARCHAR(500) NOT NULL DEFAULT '';`
  - `backend/database/migrations/20261224001_repair_request_service_address_3727.down.sql`：`ALTER TABLE repair_requests DROP COLUMN IF EXISTS service_address;`
  - `backend/database/db.go` `defaultMigrationArtifacts` 追加 `{20261224001, "repair_requests", "service_address", "维修服务上门/发回地址列（#3727）"}`；不新增表，`modelsToValidate` 已有 `RepairRequest`。
- **创建 API** `POST /api/user/repair-services`（`repair_service.go` `Create`）：body 增加 `ServiceAddress string \`json:"service_address"\``；`trimmed := strings.TrimSpace(body.ServiceAddress)`；若 `utf8.RuneCountInString(trimmed) > 500` 返回 `40002`「上门/发回地址过长（≤500）」；写入 `rr.ServiceAddress = trimmed`（空串/空白=未填，落空串，不阻挡创建）。
- **详情 API** `GET /api/user/repair-services/:id`：因 `data["repair"] = rr` 自动返回 `service_address`（未填为空串）；不改变可见性/权限/其他字段。
- **前端创建页**：说明文本下方输入框（需求 2 §2.1 同一区块）：
  - 标题 `上门/发回地址（选填）`；placeholder `请填写（上门或发回地址）`；Taro `<Input>` 跨端，可空；不填/纯空白提交时不带 `service_address` 字段。
- **展示**：
  - `frontend-mobile/src/pages/RepairServiceDetail.jsx`（顾客与员工/维修师共用）：在顶部信息卡中，`rr.service_address` 非空时展示 `t('上门/发回地址')` + 地址值；为空不渲染该行。
  - `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx` 详情 Modal `Descriptions`：`rr.service_address` 非空时渲染 `<Descriptions.Item label="上门/发回地址" span={2}>{rr.service_address}</Descriptions.Item>`；为空不渲染。
- 不引入送修方式选择器/`send_mode` 等业务字段；不自动推断上门费。

## 4. 需求 4：金额字段接受 0/空值（归 0），负数拒绝

- 后端新增文件内 helper（`backend/handlers/repair_service.go`）：
  ```go
  // parseFlexibleCents accepts omitted/null/empty-string/0 as 0; integer JSON numbers otherwise.
  // Non-integer / non-empty-string forms return an error (mapped to the handler's 40002 message).
  func parseFlexibleCents(raw json.RawMessage) (int64, error)
  ```
  规则：`raw` 为空/`null`/`""`（trim 后空串）→ `0`；JSON 整数 → 该整数（含负数，交给业务校验）；其它形态 → error。
- **Quote** `POST /api/repair-services/:id/quote`：
  - `QuoteLogisticsCents` 字段改为 `json.RawMessage \`json:"quote_logistics_cents"\``，解析失败或 `<0` 返回 `40002`「报价金额不正确」（现有 repair/material 负数校验保持，错误文案不变）。
  - `0`/省略/`null`/`""` → 0 落库；`payable = repair + material + 0` 正常；时间线文案采用新术语。
- **Dispatch** `POST /api/repair-services/:id/dispatch`：
  - `LogisticsFeeCents` 字段改为 `json.RawMessage \`json:"logistics_fee_cents"\``；解析失败或 `<0` 返回 `40002`「物流费/上门费金额不正确」；`0`/省略/`null`/`""` → 0 参与结算（不阻止结算）。`tracking_number` 必填与 bindmsg 行为不变。
- **AddLegFee** `POST /api/repair-services/:id/legs`：
  - `LogisticsFeeCents` 字段改为 `json.RawMessage \`json:"logistics_fee_cents"\``；解析失败或 `<0` 或 `Leg < 1` 返回既有 `40002`「上门费金额不正确」；`0`/省略/`null`/`""` → 0 允许。
- **前端**：
  - `RepairServiceQuoteForm.jsx`：空/纯空白物流费输入统一发 `0`；负数/NaN 拦截并提示 `请填写正确的物流费/上门费预估`；其它校验不变。
  - `RepairServiceDetail.jsx` `doDispatch`：空/纯空白输入统一发 `0`；负数/NaN 拦截并提示 `请填写正确的物流费/上门费`；其它校验不变。
- **测试**（新增 `backend/handlers/repair_service_3727_test.go`）：
  - 地址：创建带首尾空白 `service_address` → DB 落 trim 值、GET `repair.service_address` 返回 trim 值；缺省/空串/纯空白 → 返回 `""`；501 字符 → 40002；`GET` 无权限/客人隔离回归不破坏。
  - 金额：Quote/Dispatch/AddLegFee 各自覆盖 `0`、省略、`null`、`""` 四种归 0 正例 + 负数拒绝负例（错误文案按上）；Quote/Dispatch 成功响应/DB 存储断言。
  - 术语：Quote 时间线 comment 含 `物流费/上门费预估` 且不含旧 `物流预估`；Dispatch 补缴通知 `ActionData` label=`物流费/上门费补缴`、标题=`维修单需补缴物流费/上门费`、正文含 `实际物流费/上门费超出已付`；`loadRepairServicePayment` 预付明细 label=`物流费/上门费预估`、补缴 title/label=`物流费/上门费补缴`；AddLegFee 错误文案与时间线 `第 N 段物流费` 原样保留（负例断言）。
  - 迁移：新增 `backend/database/db_artifacts_3727_test.go` 仿 `db_artifacts_3656_test.go`：`defaultMigrationArtifacts` 登记且恰好 1 条 `20261224001 repair_requests.service_address`；scratch schema `verifyArtifacts` 正例通过、合成缺失列负例报错；up/down 文件成对且含 `add column if not exists service_address` / `drop column if exists service_address`。

## 5. 前端测试与证据 runner

- 新增 `frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx`（vitest + @testing-library/react `render`，token 走 stdout）：
  - 创建页：标题/两段文案逐字存在；`到付` / `用户承担` 嵌套 span 颜色归一为 `C21838`，同段其余正文非该色；地址输入框标题/placeholder/可输入；填 `" 北京市朝阳区 1 号 "` 提交调用 `POST /api/user/repair-services` payload 含 `service_address: "北京市朝阳区 1 号"`；留空/纯空白 payload 无 `service_address` 键；负例：旧颜色 `#DC2626`/`#D97706`、原生 `<div>`/`<input>` 不出现。
  - 详情页：断言新术语标签（费用明细 `物流费/上门费预估`；legs 差额 `物流费/上门费校正`；staff `done_repair` 面板 `物流费/上门费（元）`）；旧术语（`物流费预估` 独立标签、`物流费校正`、`物流费（元）`）不出现；`service_address` 有值显示、空值不显示；分段 `分段物流费登记` 仍显示。
  - 报价表单：新标题/校验文案；空输入、`0` 提交 `quote_logistics_cents: 0`；负数触发 alert 且不发请求。
  - 支付页（H5 `Payment.jsx` `repair_service`）：mock `/pay/calculate` 返回 `title=物流费/上门费补缴` / items `物流费/上门费补缴` 与预收 `物流费/上门费预估`，断言渲染出新 label 且旧 `物流费补缴`/`物流费预估` 不出现。
  - i18n：断言 `zh-CN.json` 含全部新增 key 且 `"物流费"` 仍为 `"物流费"`；`sed -n '263p;267p'` 输出精确匹配原视频两行；`node scripts/i18n-inventory-build.mjs --self-test` 与 `node scripts/i18n-inventory-verify.mjs` 运行通过。
- 更新 `frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx`：`REPAIR_ITEM_LABEL` / 注释改为 `物流费/上门费补缴`，补断言旧 `物流费补缴` 文案不出现；租赁补缴断言不变。
- 新增 `scripts/verify-3727-pc.mjs`：仿 `scripts/3680-pc.mjs`（esbuild + headless Chromium，Chromium 缺失 exit 2 判 FAIL），真实渲染 PC `MerchantRepairList` 详情 Modal：fixture 服务单 `service_address` 有值/空值两场景，断言 `物流费/上门费预估` 标签、地址行有值显示/空值不显示、`分段物流费（实填）`/`分段物流费登记` 不变、无 JS 错误。
- 新增 `scripts/verify-3727.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3727`，末行 `verify_lib_finish 3727`；`r1|r2|r3|r4|r5|r6|all`；重命令经 `heavy-run.sh --scope host`；Node 22 环境复用 `verify-3723.sh` 的 `node22_env`/`ensure_frontend_deps`；Go 测试环境复用 `verify-3656.sh` 的 `go_env`）：
  - `r1`：`cd backend && heavy go build ./...` + `heavy go test ./handlers -run '^TestRepairServiceAddress3727$' -count=1 -v` + `heavy go test ./database -run '^TestRepair3727_' -count=1 -v`；写 `docs/evidence/3727/R1-backend-address-migration.txt`。
  - `r2`：`cd backend && heavy go test ./handlers -run '^TestRepairServiceTermsAndAmounts3727$' -count=1 -v`；写 `docs/evidence/3727/R2-backend-terms-amounts.txt`。
  - `r3`：Node 22 `heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-3727.test.jsx scripts/page-smoke/shortfall-payment-param-3399.test.jsx` + `heavy node scripts/i18n-inventory-build.mjs --self-test` + `heavy node scripts/i18n-inventory-verify.mjs` + `sed -n '263p;267p'` 行断言；写 `docs/evidence/3727/R3-mobile-render-i18n.txt`。
  - `r4`：Node 22 ESLint（修改的 mobile 源文件/测试，no-undef=0）+ 维修服务 smoke 回归（3657、3661、3677、3680、3689、3697、3721、3723、3727、3399）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生标签探针（排除 base.wxml）；写 `docs/evidence/3727/R4-mobile-build-weapp.txt`。
  - `r5`：Node 运行 `heavy node scripts/verify-3727-pc.mjs` + PC ESLint（`MerchantRepairList.jsx` no-undef=0）+ fresh `npm run build`（frontend-pc）；写 `docs/evidence/3727/R5-pc-render-build.txt`。
  - `r6`：文档静态断言（`grep -F`，覆盖 api/ui/cases/database）+ 范围守恒断言（`zh-CN.json` `"物流费": "物流费"`、分段物流/寄递标签/AddLegFee 错误文案仍在；基于 `git merge-base origin/main HEAD` 的变更文件集合不包含租赁/旧 v3/`RepairRequestDetail.jsx`/`RepairQuote.jsx`/`RepairConfigPage.jsx`/`pages-weapp/payment/Payment.jsx` 等排除文件）；写 `docs/evidence/3727/R6-docs-scope-static.txt`。
  - `/work` 在 fix commit 后生成 `docs/evidence/3727/plan.md`（与本评论逐字一致）、`evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit`=最新 fix commit，`build` 含短码，`checks_applied` 含 5 个已选模块）、`pre-ready-3727.json`（`pre-ready-check.sh` P12/P21 等通过）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `service_address` 模型/迁移/创建/详情 API | `backend/models/models.go`、`backend/handlers/repair_service.go`、`backend/database/db.go`、`backend/database/migrations/20261224001_repair_request_service_address_3727.up.sql`、`backend/database/migrations/20261224001_repair_request_service_address_3727.down.sql`、`backend/handlers/repair_service_3727_test.go`、`backend/database/db_artifacts_3727_test.go` | `bash scripts/verify-3727.sh r1`（真实 `POST /api/user/repair-services` + `GET /api/user/repair-services/:id` handler + 迁移工件测试） | 创建带首尾空白地址 / 缺省 / 空串 / 纯空白 / >500 字符；legacy 空列；scratch schema 缺失列 | backend（Go handler + PG 测试库） | 首尾空白 trim 后落库并由详情 `repair.service_address` 返回；缺省/空白返回 `""`；>500 返回 40002；迁移工件登记且负例可检测、up/down 成对 | `bash scripts/verify-3727.sh r1` → `docs/evidence/3727/R1-backend-address-migration.txt` |
| R2 服务线术语统一 + 金额 0/空宽容解析 + 负数拒绝 + AddLeg 不变 | `backend/handlers/repair_service.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/repair_service_3727_test.go` | `bash scripts/verify-3727.sh r2`（真实 Quote/Dispatch/AddLegFee handler + `loadRepairServicePayment`） | Quote/Dispatch/AddLegFee 各 `0`/省略/`null`/`""` 与负数；Dispatch 触发补缴通知；结算后支付明细 | backend（Go handler + PG 测试库） | 报价时间线 `物流费/上门费预估`；补缴通知 label/title/content 新术语；预付/补缴支付 label 新术语；空值归 0 成功；负数对应 40002 文案；AddLegFee 既有错误文案与 `第 N 段物流费` 保留 | `bash scripts/verify-3727.sh r2` → `docs/evidence/3727/R2-backend-terms-amounts.txt` |
| R3 移动端创建页说明/高亮/地址输入 + 详情/报价/支付术语渲染 + i18n 与 263/267 行号 | `frontend-mobile/src/pages/RepairServiceCreate.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/components/RepairServiceQuoteForm.jsx`、`frontend-mobile/src/i18n/locales/zh-CN.json`、`frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx`、`frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx` | `bash scripts/verify-3727.sh r3`（vitest jsdom render 生产组件 + i18n inventory 自检/校验 + 行号断言） | 创建页空/带地址/纯空白提交；详情有/无 `service_address`；报价空/0/负数；支付补缴/预付明细 | mobile H5 共享组件（jsdom render） | 两段文案逐字；仅 `到付`/`用户承担` 为 `#C21838`；地址输入 title/placeholder/payload/omit 正确；详情/报价/PC/H5 支付新术语正确且旧术语不出现；分段标签不变；i18n key 齐全且 inventory verify 通过；263/267 行原文不变 | `bash scripts/verify-3727.sh r3` → `docs/evidence/3727/R3-mobile-render-i18n.txt` |
| R4 移动端 lint/回归/build:h5/build:weapp/wxml 探针 | `frontend-mobile/src/pages/RepairServiceCreate.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/components/RepairServiceQuoteForm.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx` | `bash scripts/verify-3727.sh r4`（ESLint + vitest 回归 + fresh build:h5 + fresh build:weapp + wxml 探针） | fix commit 后干净 worktree；Node 22 | mobile H5 + weapp 构建产物 | ESLint exit 0 且 no-undef=0；既有维修服务 smoke 回归 exit 0；build:h5/build:weapp 均 exit 0；dist-weapp wxml 原生 HTML 标签计数 0 | `bash scripts/verify-3727.sh r4` → `docs/evidence/3727/R4-mobile-build-weapp.txt` |
| R5 PC 服务单详情标签/地址真实 DOM 渲染 + lint/build | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3727-pc.mjs` | `bash scripts/verify-3727.sh r5`（esbuild + headless Chromium DOM render + ESLint + fresh PC build） | fixture 服务单有/无 `service_address`；打开详情 Modal | PC（headless Chromium DOM） | 详情标签 `物流费/上门费预估` 渲染；地址行有值显示/空值不显示；`分段物流费（实填）`/`分段物流费登记` 不变；无 JS 错误；ESLint no-undef=0；PC build exit 0 | `bash scripts/verify-3727.sh r5` → `docs/evidence/3727/R5-pc-render-build.txt` |
| R6 核心/案例/数据库文档同步 + 范围守恒静态断言 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md`、`docs/spec/database/database.md`、`docs/ops/i18n-inventory.csv`、`docs/ops/i18n-inventory.md` | `bash scripts/verify-3727.sh r6`（`grep -F` 静态规则断言 + 变更文件范围守恒断言） | 修后树 | docs / 静态断言 | api.md 含 `service_address`/宽容金额/新术语；ui.md 含送修方式说明与地址输入；cases RS-01/RS-12 含新字段与术语；database.md 含 `service_address`；排除文件未被修改且共享 `"物流费"` key/分段/寄递标签/AddLegFee 文案原样 | `bash scripts/verify-3727.sh r6` → `docs/evidence/3727/R6-docs-scope-static.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | handler+PG+migration-test | 真实 Gin handler + testfixtures PG + 迁移工件/文件测试 |
| R2 | handler+PG | 真实 Quote/Dispatch/AddLegFee/支付明细 handler + PG |
| R3 | render | vitest jsdom 真实 render 共享组件 + i18n 脚本自检/校验 + 源码行号断言 |
| R4 | build | ESLint + vitest 回归 + fresh build:h5/build:weapp + wxml 探针 |
| R5 | render | esbuild + headless Chromium 真实 DOM 渲染 PC Modal + ESLint + build |
| R6 | static | 四篇文档与 i18n inventory 静态断言 + 范围守恒 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | PG `setupRepairServiceFixture`：顾客/维修师/商户；POST body 含 `service_address` 变体（带空白、缺省、空串、纯空白、501 字符）；数据库默认列值；scratch schema `repair_requests` 含/缺 `service_address` | `bash scripts/verify-3727.sh r1`（`POST /api/user/repair-services` + `GET /api/user/repair-services/:id` + migration tests） | `docs/evidence/3727/R1-backend-address-migration.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_ADDR_CREATE_TRIM=1` `T3727_ADDR_CREATE_EMPTY=1` `T3727_ADDR_CREATE_TOO_LONG_REJECTED=1` `T3727_ADDR_GET_RETURNS=1` `T3727_MIGRATION_ARTIFACT=1` `T3727_MIGRATION_MISSING_DETECTED=1` `T3727_MIGRATION_FILES_PAIRED=1` `R1_GO_BUILD_EXIT=0` `R1_GO_ADDRESS_TEST_EXIT=0` `R1_GO_MIGRATION_TEST_EXIT=0` | 未 trim 落库；缺省/空白返回非空；>500 未拒绝；迁移工件未登记；缺列负例未检测；up/down 缺失或不对称；编译/测试非 0 |
| R2 | PG 服务单生命周期 fixture：报价→接受→支付→寄出→收货→完成→发回；金额变体（0、缺省、null、""、-1）；补缴场景 actual > prepaid；mock 支付记录 | `bash scripts/verify-3727.sh r2`（真实 Quote/Dispatch/AddLegFee/`loadRepairServicePayment`） | `docs/evidence/3727/R2-backend-terms-amounts.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_QUOTE_TIMELINE_TERM=1` `T3727_PAYMENT_PREPAY_TERM=1` `T3727_PAYMENT_SHORTFALL_TERM=1` `T3727_SHORTFALL_NOTIFY_TERM=1` `T3727_ADDLEG_MESSAGES_UNCHANGED=1` `T3727_QUOTE_ZERO_EMPTY_ACCEPTED=1` `T3727_QUOTE_NEGATIVE_REJECTED=1` `T3727_DISPATCH_ZERO_EMPTY_ACCEPTED=1` `T3727_DISPATCH_NEGATIVE_REJECTED=1` `T3727_ADDLEG_ZERO_EMPTY_ACCEPTED=1` `T3727_ADDLEG_NEGATIVE_REJECTED=1` `R2_GO_TEST_EXIT=0` | 任一新术语仍为旧文案；空值/null/"" 绑定失败非 0；负数未拒绝或错误码/文案不符；AddLegFee 既有错误文案被改；时间线 `第 N 段物流费` 被改；测试非 0 |
| R3 | vitest jsdom：Create/Detail/QuoteForm/Payment mock fetch；地址含前后空白、空、纯空白；报价空/0/-1；Detail 带/不带 `service_address`；`zh-CN.json` 真身；`RepairServiceCreate.jsx` 第 263/267 行 | `bash scripts/verify-3727.sh r3`（vitest render + i18n inventory build/verify + 行号断言） | `docs/evidence/3727/R3-mobile-render-i18n.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_MOBILE_RENDER_OK=1` `T3727_CREATE_NOTICE_TEXT=1` `T3727_CREATE_HIGHLIGHT_COLOR=1` `T3727_CREATE_HIGHLIGHT_ONLY=1` `T3727_CREATE_ADDRESS_INPUT=1` `T3727_CREATE_ADDRESS_PAYLOAD=1` `T3727_CREATE_ADDRESS_EMPTY_OMIT=1` `T3727_DETAIL_TERMS_UPDATED=1` `T3727_DETAIL_OLD_TERMS_ABSENT=1` `T3727_DETAIL_ADDRESS_DISPLAY=1` `T3727_QUOTE_TERMS_UPDATED=1` `T3727_QUOTE_EMPTY_ZERO=1` `T3727_QUOTE_NEGATIVE_ALERT=1` `T3727_PAYMENT_LABEL_RENDER=1` `T3727_I18N_KEYS_PRESENT=1` `T3727_I18N_INVENTORY_VERIFY=1` `T3727_CREATE_LINES_263_267=1` `R3_VITEST_EXIT=0` `R3_I18N_SELF_TEST_EXIT=0` | 高亮颜色非 `#C21838` 或作用于整段；出现原生 HTML 控件；空地址仍带 `service_address`；详情/支付仍显示旧术语；报价空值未发 0；负数仍发请求；i18n key 缺失或 inventory verify 失败；263/267 行偏移；vitest 非 0 |
| R4 | fix commit 后干净 worktree；Node 22；mobile 依赖；既有维修服务/支付 smoke 测试集合；fresh dist-h5/dist-weapp | `bash scripts/verify-3727.sh r4`（ESLint + vitest 回归 + build:h5 + build:weapp + wxml 探针） | `docs/evidence/3727/R4-mobile-build-weapp.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_WEAPP_RENDER_PROBE=1` `T3727_MOBILE_ESLINT_UNDEF=0` `R4_MOBILE_ESLINT_EXIT=0` `R4_MOBILE_REGRESSION_EXIT=0` `R4_BUILD_H5_EXIT=0` `R4_BUILD_WEAPP_EXIT=0` `T3727_WEAPP_RAW_HTML_COUNT=0` `R4_CMD_EXIT=0` | ESLint no-undef>0 或 exit 非 0；既有 smoke 回归失败；build:h5 或 build:weapp 失败；dist-weapp wxml 出现原生 HTML 交互/媒体标签（base.wxml 外） |
| R5 | esbuild + headless Chromium：PC `MerchantRepairList` 详情 Modal，fixture 服务单 A `service_address="北京市朝阳区 1 号"`、B `service_address=""`；权限/接口 mock | `bash scripts/verify-3727.sh r5`（`node scripts/verify-3727-pc.mjs` + ESLint + fresh PC build） | `docs/evidence/3727/R5-pc-render-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3727_PC_DOM_RENDER=1` `T3727_PC_LABEL_RENDER=1` `T3727_PC_ADDRESS_RENDER=1` `T3727_PC_ADDRESS_EMPTY_ABSENT=1` `T3727_PC_SEGMENT_LABEL_UNCHANGED=1` `T3727_PC_NO_JS_ERRORS=1` `R5_PC_ESLINT_UNDEF=0` `R5_PC_ESLINT_EXIT=0` `R5_PC_BUILD_EXIT=0` `R5_CMD_EXIT=0` | 详情仍显示 `物流费预估`；有值不显示地址；空值显示空地址行/占位；分段标签被改；JS 错误；ESLint 或 build 失败；Chromium 缺失按 exit 2 FAIL |
| R6 | 修后树 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/repair-service.md` / `docs/spec/database/database.md` / i18n inventory 真身；`git merge-base origin/main HEAD` 变更文件集合 | `bash scripts/verify-3727.sh r6`（`grep -F` + 范围守恒静态断言） | `docs/evidence/3727/R6-docs-scope-static.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOC3727_API_CREATE_FIELD=1` `DOC3727_API_DETAIL_FIELD=1` `DOC3727_API_AMOUNT_TOLERANCE=1` `DOC3727_API_LABEL_TERMS=1` `DOC3727_UI_CREATE_NOTICE=1` `DOC3727_UI_ADDRESS_INPUT=1` `DOC3727_CASE_RS01=1` `DOC3727_CASE_RS12=1` `DOC3727_DB_COLUMN=1` `T3727_SCOPE_UNCHANGED=1` `R6_CMD_EXIT=0` | 任一文档缺新字段/术语/说明；数据库文档缺列；`zh-CN.json` `"物流费"` 被改；分段物流/寄递标签/AddLegFee 错误文案被改；变更文件包含排除范围（租赁/旧 v3/`pages-weapp/payment/Payment.jsx`/`RepairRequestDetail.jsx`/`RepairQuote.jsx`/`RepairConfigPage.jsx`） |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3727`；dirty 统计排除 `docs/evidence/3727` 与 `tmp`）。
- row count：每条产物恰好 1 个 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论。
- ID set：R1–R6 token 见合同与 G0；名称逐字一致，禁止增删/改名。
- language：用户可见文案逐字中文（`物流费/上门费预估`、`物流费/上门费校正`、`物流费/上门费补缴`、`物流费/上门费（元）`、`请填写正确的物流费/上门费预估`、`请填写正确的物流费/上门费`、`乐器送修方式*`、两段说明全文、`上门/发回地址（选填）`、`请填写（上门或发回地址）`、`上门/发回地址`、`维修单需补缴物流费/上门费`、`实际物流费/上门费超出已付`、`报价金额不正确`、`物流费/上门费金额不正确`、`上门/发回地址过长（≤500）`）；排除项仍为原词（`物流费` 共享 key、`分段物流费登记`、`分段物流费（实填）`、`第 N 段物流费`、`上门费金额不正确`、`当前状态不允许收取上门费`、`添加上门费失败`）。
- title/section order：创建页依次为「试奏视频块 → 乐器送修方式* 标题 → 自行送修段 → 预约上门段 → 上门/发回地址（选填）输入 → 提交维修服务单按钮」；高亮仅包含 `到付` / `用户承担` 两个叶子。
- derived values：高亮颜色归一后 `C21838`；地址 trim 结果；空值金额统一 `0`；成功/拒绝 HTTP/code：200/20000 与 400/40002；token 布尔 1/0；`*_EXIT=0`、`*_UNDEF=0`、`T3727_WEAPP_RAW_HTML_COUNT=0`。
- provenance：全部产物在 fix commit 之后、干净工作树生成（`dirty=false`）；`evidence.json` 的 `commit` 等于最新 fix commit，`build` 含 commit 短码；`checks_applied` 含 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`contract-check.md`；`docs/evidence/3727/plan.md` 与 Accepted Plan 评论一致。
- negative：见 G0 各行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3727.sh r1` | `docs/evidence/3727/R1-backend-address-migration.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_ADDR_CREATE_TRIM=1` `T3727_ADDR_CREATE_EMPTY=1` `T3727_ADDR_CREATE_TOO_LONG_REJECTED=1` `T3727_ADDR_GET_RETURNS=1` `T3727_MIGRATION_ARTIFACT=1` `T3727_MIGRATION_MISSING_DETECTED=1` `T3727_MIGRATION_FILES_PAIRED=1` `R1_GO_BUILD_EXIT=0` `R1_GO_ADDRESS_TEST_EXIT=0` `R1_GO_MIGRATION_TEST_EXIT=0` | 同左 | 未 trim 落库；缺省/空白返回非空；>500 未拒绝；迁移工件未登记；缺列负例漏检；迁移文件缺失/不对称；编译或定向测试非 0 → 对应 token 反向即 FAIL | dev |
| R2 | `bash scripts/verify-3727.sh r2` | `docs/evidence/3727/R2-backend-terms-amounts.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_QUOTE_TIMELINE_TERM=1` `T3727_PAYMENT_PREPAY_TERM=1` `T3727_PAYMENT_SHORTFALL_TERM=1` `T3727_SHORTFALL_NOTIFY_TERM=1` `T3727_ADDLEG_MESSAGES_UNCHANGED=1` `T3727_QUOTE_ZERO_EMPTY_ACCEPTED=1` `T3727_QUOTE_NEGATIVE_REJECTED=1` `T3727_DISPATCH_ZERO_EMPTY_ACCEPTED=1` `T3727_DISPATCH_NEGATIVE_REJECTED=1` `T3727_ADDLEG_ZERO_EMPTY_ACCEPTED=1` `T3727_ADDLEG_NEGATIVE_REJECTED=1` `R2_GO_TEST_EXIT=0` | 同左 | 旧术语残留；空值/null/"" 绑定失败；负数未拒绝或错误文案不符；AddLegFee 既有错误文案或 `第 N 段物流费` 被改；测试非 0 → 对应 token 反向即 FAIL | dev |
| R3 | `bash scripts/verify-3727.sh r3` | `docs/evidence/3727/R3-mobile-render-i18n.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_MOBILE_RENDER_OK=1` `T3727_CREATE_NOTICE_TEXT=1` `T3727_CREATE_HIGHLIGHT_COLOR=1` `T3727_CREATE_HIGHLIGHT_ONLY=1` `T3727_CREATE_ADDRESS_INPUT=1` `T3727_CREATE_ADDRESS_PAYLOAD=1` `T3727_CREATE_ADDRESS_EMPTY_OMIT=1` `T3727_DETAIL_TERMS_UPDATED=1` `T3727_DETAIL_OLD_TERMS_ABSENT=1` `T3727_DETAIL_ADDRESS_DISPLAY=1` `T3727_QUOTE_TERMS_UPDATED=1` `T3727_QUOTE_EMPTY_ZERO=1` `T3727_QUOTE_NEGATIVE_ALERT=1` `T3727_PAYMENT_LABEL_RENDER=1` `T3727_I18N_KEYS_PRESENT=1` `T3727_I18N_INVENTORY_VERIFY=1` `T3727_CREATE_LINES_263_267=1` `R3_VITEST_EXIT=0` `R3_I18N_SELF_TEST_EXIT=0` | 同左 | 文案/高亮/地址 payload/旧术语/报价空值/i18n/行号任一不满足；vitest 或 i18n 校验非 0 → 对应 token 反向即 FAIL | dev |
| R4 | `bash scripts/verify-3727.sh r4` | `docs/evidence/3727/R4-mobile-build-weapp.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_WEAPP_RENDER_PROBE=1` `T3727_MOBILE_ESLINT_UNDEF=0` `R4_MOBILE_ESLINT_EXIT=0` `R4_MOBILE_REGRESSION_EXIT=0` `R4_BUILD_H5_EXIT=0` `R4_BUILD_WEAPP_EXIT=0` `T3727_WEAPP_RAW_HTML_COUNT=0` `R4_CMD_EXIT=0` | 同左 | ESLint no-undef>0 或失败；smoke 回归失败；build:h5/weapp 失败；wxml 原生 HTML 标签计数 >0 → 对应 token 反向即 FAIL | dev |
| R5 | `bash scripts/verify-3727.sh r5` | `docs/evidence/3727/R5-pc-render-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3727_PC_DOM_RENDER=1` `T3727_PC_LABEL_RENDER=1` `T3727_PC_ADDRESS_RENDER=1` `T3727_PC_ADDRESS_EMPTY_ABSENT=1` `T3727_PC_SEGMENT_LABEL_UNCHANGED=1` `T3727_PC_NO_JS_ERRORS=1` `R5_PC_ESLINT_UNDEF=0` `R5_PC_ESLINT_EXIT=0` `R5_PC_BUILD_EXIT=0` `R5_CMD_EXIT=0` | 同左 | 详情标签/地址显示/空值隐藏/分段标签/无 JS 错误/ESLint/build 任一失败；Chromium 缺失 → 对应 token 反向即 FAIL | dev |
| R6 | `bash scripts/verify-3727.sh r6` | `docs/evidence/3727/R6-docs-scope-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC3727_API_CREATE_FIELD=1` `DOC3727_API_DETAIL_FIELD=1` `DOC3727_API_AMOUNT_TOLERANCE=1` `DOC3727_API_LABEL_TERMS=1` `DOC3727_UI_CREATE_NOTICE=1` `DOC3727_UI_ADDRESS_INPUT=1` `DOC3727_CASE_RS01=1` `DOC3727_CASE_RS12=1` `DOC3727_DB_COLUMN=1` `T3727_SCOPE_UNCHANGED=1` `R6_CMD_EXIT=0` | 同左 | 文档缺新字段/术语/说明/列；排除文件被改；共享 `"物流费"` key/分段/寄递/AddLegFee 文案被改 → 对应 token 反向即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3727/R1-backend-address-migration.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R2-backend-terms-amounts.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R3-mobile-render-i18n.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R4-mobile-build-weapp.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R5-pc-render-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3727/R6-docs-scope-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3727 正文（范围/术语映射/说明文案/高亮色 `#C21838`/字段命名/迁移/金额口径/验收要点）；② 后端现状 `backend/models/models.go:686-724`、`backend/handlers/repair_service.go:562-670,1144-1220,1484-1536,1906-2110`、`backend/handlers/payment_calculate.go:218-270`、`backend/database/db.go:419-527`；③ 前端现状 `frontend-mobile/src/pages/RepairServiceCreate.jsx:1-281`、`frontend-mobile/src/pages/RepairServiceDetail.jsx:39,148-158,238-246,584-640,1040-1060`、`frontend-mobile/src/components/RepairServiceQuoteForm.jsx:24-70`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:39,393-525`、`frontend-mobile/src/utils/noticeStyles.mjs`、`frontend-mobile/src/i18n/locales/zh-CN.json:169`、`scripts/i18n-inventory-build.mjs:42-43`；④ 文档真值 `docs/spec/api/api.md` §7.15、`docs/spec/ui/ui.md` §3.25、`docs/cases/repair-service.md` RS-01/RS-12、`docs/spec/database/database.md:935-978`；⑤ 证据框架 `scripts/verify-lib.sh`、`scripts/verify-3723.sh`、`scripts/verify-3656.sh`、`scripts/verify-3680-pc.mjs`；⑥ 迁移模板 `backend/database/db_artifacts_3656_test.go`、`backend/database/migrations/20261220001_repair_request_created_by.*.sql`。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对基线 `origin/main` `14d0839fb` 与 `VERSION=1.0.130`；若文件行号/结构与上述不符 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。`rg -n "物流费|service_address" -- backend/handlers/repair_service.go frontend-mobile/src/pages/RepairServiceCreate.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-mobile/src/components/RepairServiceQuoteForm.jsx frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx` 复核调用点。
- **Fixture → 状态 → 期望值推演**：R1 创建 body `{"description":"x","technician_id":fx.techID,"service_address":"  地址  "}` → DB `ServiceAddress="地址"`，GET `repair.service_address="地址"`；缺省/`""`/`"   "` → `""`；501 字符 → 40002；scratch 表缺列 → `verifyArtifacts` error。R2 Quote body `{"quote_repair_cents":10000,"quote_logistics_cents":""}`/`null`/省略/`0` → 200 且 DB `QuoteLogisticsCents=0`，`-1` → 40002「报价金额不正确」；Dispatch 同法相对 `logistics_fee_cents`（`-1` → 40002「物流费/上门费金额不正确」）；AddLegFee 同法相对 `logistics_fee_cents`（`-1` → 40002「上门费金额不正确」）；补缴 fixture actual>prepaid → 通知/支付标签逐字新术语。R3 创建页带地址 payload 含 trim 值，空/纯空白无 key；高亮仅目标词；详情/报价/支付新术语；263/267 行不变。R5 PC fixture 有/无地址两场景。R6 文档规则与范围断言。
- **损坏输入拒绝规则**：`service_address` 超 500 字符返回 40002；金额字段非整数/非空字符串/非法对象在对应 handler 返回各自 40002 业务文案（不静默归 0）；缺少 `tracking_number`/`leg` 仍按 bindmsg 返回既有 40002；迁移 down 仅删本列不触碰其它列。
- **工具盲区与替代**：selector 被 cap 丢弃模块（`db-migration-check`/`i18n-scan`/`render-smoke-check` 等）按 `SKIP:CHECK_NOT_SELECTED` 内联最小步骤执行（迁移由 `db_artifacts_3727_test.go` 覆盖、i18n 由 `i18n-inventory-build/verify` 覆盖、渲染由 vitest/Chromium 覆盖）；`i18n-inventory-build.mjs` 的 `NAME_ERROR_REPAIRS` 行号 263/267 必须原样保留并由 R3 断言；wxml 原生标签探针仅覆盖编译产物静态标签，真实交互由 R3 vitest render 与 R4 构建双覆盖。
- **测试夹具契约**：新增 `backend/handlers/repair_service_3727_test.go` 复用 `testfixtures.SetupTestDB(t)` + 同包 `setupRepairServiceFixture`；新增 `backend/database/db_artifacts_3727_test.go` 复用 `openScratch2360`，不新增 `gorm.Open`/`sql.Open`/局部 DDL(TRUNCATE)；`bash scripts/check-test-fixtures.sh` 应 `VIOLATIONS=0`（由 `/work` pre-ready 复核）。
- **端点表与契约三向核对**：本单不新增/不修改路由；既有端点 `POST /api/user/repair-services`、`GET /api/user/repair-services/:id`、`POST /api/repair-services/:id/quote`、`POST /api/repair-services/:id/legs`、`POST /api/repair-services/:id/dispatch`、`POST /api/pay/calculate`、`GET /api/admin/repair-services` 已在 `backend/main.go` 注册（`bash scripts/api-endpoint-check.sh --extract` 可复现）；`/work` Work Summary 必须包含 `### 契约三向核对`（docs/spec/api/api.md ↔ handler ↔ 前端组件/i18n）。
- **执行顺序**：先改 4 篇文档 + 迁移/模型/db.go → 改后端 handler（文案 + 地址 + 宽容金额）→ 新增后端测试 → 改移动端 Create/Detail/QuoteForm + zh-CN.json → 改 PC MerchantRepairList → 更新/新增前端测试 → 新增 `scripts/verify-3727-pc.mjs` 与 `scripts/verify-3727.sh` → 重建 `docs/ops/i18n-inventory.csv/.md` → fix commit 后干净 worktree 运行 `bash scripts/verify-3727.sh all` 生成 R1–R6 产物 → 生成 `docs/evidence/3727/plan.md` / `evidence.json` / `pre-ready-3727.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 术语范围与映射：服务线统一为 `物流费/上门费*`（含时间线/通知/支付/PC 服务单详情）；分段物流费、寄递标签、租赁、旧 v3、共享 `zh-CN.json` `"物流费"` key 与 AddLegFee 错误文案一律不变 | Architect（依据 Issue 范围与排除清单） | 已锁定：R2/R6 `T3727_ADDLEG_MESSAGES_UNCHANGED=1`、`T3727_SCOPE_UNCHANGED=1`、`T3727_PC_SEGMENT_LABEL_UNCHANGED=1` | 阻塞实现；越界修改即 FAIL |
| D2 `service_address` 结构：`VARCHAR(500) NOT NULL DEFAULT ''`（可空语义以空串表示，避免 legacy NULL 扫描问题）；模型 JSON `service_address` 始终返回（未填 `""`）；Create trim 空白→空串，>500 字符返回 40002「上门/发回地址过长（≤500）」；迁移 `20261224001` 登记 `defaultMigrationArtifacts` | Architect（依据 Issue 字段命名规律/可空语义与 #1986 迁移纪律） | 已锁定：R1 10 token（含迁移负例） | 阻塞实现；缺迁移工件或列定义不符即 FAIL |
| D3 创建页说明文案与高亮：标题/两段正文精确按 Issue；仅 `到付`、`用户承担` 用 `NOTICE_BASE.color`（`#C21838`）嵌套 Taro `Text` 高亮；正文辅助样式；H5/weapp 共用 `.jsx` 且只用 Taro 组件；263/267 行号不变；新增文案全部 `t()` 且 zh-CN key 齐全 | Architect（依据 Issue 需求 2 与 i18n 策略） | 已锁定：R3 19 token + R4 wxml 探针 | 阻塞实现；颜色错误/整段高亮/行号漂移/原生标签均 FAIL |
| D4 地址展示：移动端共享详情（顾客/员工/维修师同一 `.jsx`）与 PC 详情 Modal 在 `service_address` 非空时展示 `上门/发回地址`，空值不渲染该行 | Architect（依据 Issue 需求 3） | 已锁定：R3 `T3727_DETAIL_ADDRESS_DISPLAY=1`、R5 `T3727_PC_ADDRESS_RENDER=1`、`T3727_PC_ADDRESS_EMPTY_ABSENT=1` | 阻塞实现；空值仍渲染或 PC/移动缺一即 FAIL |
| D5 金额接口宽容解析：仅服务流 logistics/上门费字段（`quote_logistics_cents`、Dispatch `logistics_fee_cents`、AddLegFee `logistics_fee_cents`）接受省略/`null`/`""`/`0` 并归一 0；负数/非法类型返回业务 40002（Quote「报价金额不正确」、Dispatch「物流费/上门费金额不正确」、AddLegFee 既有「上门费金额不正确」）；前端空/空白输入统一发 0 | Architect（依据 Issue 需求 4 与既有错误文案约束） | 已锁定：R2 12 token | 阻塞实现；绑定失败/负数放行/文案变化均 FAIL |
| D6 文档 Core Update 先行：`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md`、`docs/spec/database/database.md` 先改后改代码；i18n inventory 由脚本重建；不新增 `send_mode`/选择器/自动上门费判定 | Architect（依据 AGENTS `## Core Documents` 与 Issue） | 已锁定：R6 11 token | 阻塞实现；文档缺项或引入未要求业务字段即 FAIL |
| D7 证据与测试边界：R1/R2 后端 handler+PG 定向测试与迁移工件测试；R3 vitest render + i18n 校验；R4 ESLint+回归+build:h5/weapp+wxml 探针；R5 headless Chromium DOM + ESLint + build；R6 文档/范围静态；不跑全量测试套件（由批次 gate 承担） | Architect | 已锁定：Evidence Contract R1–R6 | 行命令漂移或替代证据即 FAIL |
| D8 测试夹具契约：新增 Go 测试仅经 `testfixtures.SetupTestDB`/`setupRepairServiceFixture`、`openScratch2360`；不新增直连/DDL/TRUNCATE | Architect | 已锁定：`check-test-fixtures.sh` PASS | 新增违规即 FAIL |
| D9 大小与检查索引：Workload Size=L（>5 文件 + 迁移/API/DB + 6 证据行）；selector 被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；`checks_applied` 含 5 个已选模块 | Architect | 已锁定 | `accept` 按 `size:L` 记录 |

## Out of Scope

- 不改租赁业务线（`orders.shipping_fee`、Checkout/OrderDetail/Payment 的 rent/damage/payment_shortfall 分支及文案）；不改旧 v3 维修工单链路（`repair_requests.type <> 'service'`，含 `''`/`warranty`，`RepairRequestDetail.jsx`、`RepairQuote.jsx`、`Payment.jsx` 的 `repair`/`requote` 分支、PC `RepairConfigPage.jsx`、`repair_quotes.logistics_fee`/`transit_logistics_fee`）。
- 不改分段物流费相关数据/接口/文案（`repair_logistics_fees` 表、`POST /api/repair-services/:id/legs` 业务语义、时间线 `第 N 段物流费`、`分段物流费登记`、PC `分段物流费（实填）`、AddLegFee 既有错误文案），仅使 legs 的 `logistics_fee_cents` 接受 `null`/`""` 归 0（不改变业务语义/错误文案）。
- 不改寄递提示标签（`物流公司`/`物流单号`/`物流信息`/`物流单信息栏`/`寄出物流`/`发回物流`）；不改共享字典 `zh-CN.json` 的 `"物流费"` key；不改 `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 源码（仅消费后端 label，由回归/构建覆盖）。
- 不引入送修方式选择器、`send_mode` 等业务字段，不实现上门费自动判定/距离计算；不新增/修改 API 路由。
- 不跑全量后端/前端测试套件作为行级证据（由批次 gate 承担）；不执行预生产发布/清理/数据修复（部署侧/人工验收另立）。

## Dependencies

none

### Workload

- Size: L
- Basis: 约 25 个文件（后端模型/handler/迁移/测试 + 移动端 3 个源文件 + i18n + PC 1 个源文件 + 证据脚本/测试 + 4 篇文档 + inventory 产物）；1 个迁移/新列 + API 字段 + 6 条证据合同行；无外部依赖
- Confidence: medium

### Files（变更文件清单）

实现与测试：

- `backend/models/models.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/payment_calculate.go`
- `backend/database/db.go`
- `backend/database/migrations/20261224001_repair_request_service_address_3727.up.sql`
- `backend/database/migrations/20261224001_repair_request_service_address_3727.down.sql`
- `backend/database/db_artifacts_3727_test.go`
- `backend/handlers/repair_service_3727_test.go`
- `frontend-mobile/src/pages/RepairServiceCreate.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/src/components/RepairServiceQuoteForm.jsx`
- `frontend-mobile/src/i18n/locales/zh-CN.json`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx`
- `frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx`
- `scripts/verify-3727-pc.mjs`
- `scripts/verify-3727.sh`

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
- `docs/evidence/3727/evidence.json`
- `docs/evidence/3727/pre-ready-3727.json`

*Model: DeepSeek V4.1 Flash 1214*

