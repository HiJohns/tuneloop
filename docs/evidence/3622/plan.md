## Accepted Plan (Rev 1)

Issue: #3622 — [Enhancement][维修服务] 增项/加价区分必选加价与可选增项：必填已产生工时费、拒绝分支按类型流转
Checks-Index: v1

Tags: enhancement, code:go, code:js, doc, db-migration

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:L,backend,frontend" --files "backend/handlers/repair_service.go,backend/models/models.go,backend/bindmsg/bindmsg.go,backend/database/db.go,backend/database/migrations/20261218001_repair_service_adjust_type_3622.up.sql,backend/handlers/repair_service_adjust_3622_test.go,frontend-mobile/src/components/RepairServiceAdjustForm.jsx,frontend-mobile/src/components/TechRepairSections.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx,docs/cases/repair-service.md,docs/spec/api/api.md,docs/spec/ui/ui.md,scripts/verify-3622.sh,docs/evidence/3622/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:L` / `backend` / `frontend` 为宽泛/流程/规模标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check --extract` / `plan-lint`），未运行 `go build/test`、`npm`、`make`、全量 pre-ready、未创建 worktree、未连库；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/cases/repair-service.md`、`docs/spec/api/api.md` §7.15、`docs/spec/ui/ui.md` §3.25。现状文档仍写「加价仅双字段、拒绝统一 done_repair、incurred 对所有加价必填」且 api.md §7.15.10 使用旧 respond 占位路径，与本单定稿规则冲突；故标记 `[Core Update Required]`，先按 `## Core Update` 修订三份文档，再改代码与测试。

## 0. 现状与真值核对（只读，baseline `origin/develop`）

| # | 事实 | 位置（可复现） |
|---|------|----------------|
| F1 | `Adjust` 请求体仅有 `new_quote_cents` + `incurred_cents`（后者 `binding:"required"`，对所有加价强制必填）；无 `adjust_type` / `adjust_note` 字段与校验 | `backend/handlers/repair_service.go:1412-1494`；`backend/models/models.go:711-712` |
| F2 | `Adjust` 仅允许 `repairing` 发起，`repairing → adjust_pending`；`AdjustDecline` 无条件置 `done_repair`，无按类型分支 | `backend/handlers/repair_service.go:1445-1493`、`1528-1559` |
| F3 | `repairServiceRepairOnly` 在 `quote_status == "declined"` 时优先返回 `incurred_repair_cents`，否则优先返回 `adjusted_quote_cents`；若新增可选拒绝继续维修，可选拒绝会被误按 `adjusted_quote_cents` 或 `incurred_repair_cents` 结算 | `backend/handlers/repair_service.go:95-113` |
| F4 | 加价补差 `repairServicePaymentAmount` 固定为 `adjusted_quote_cents − quote_repair_cents`，回调 `applySideEffects` 在 `adjust_pending` 时置 `status=repairing, quote_status=accepted`（两类同意共用该路径，无需改回调） | `backend/handlers/repair_service.go:60-82`；`backend/handlers/wechatpay_callback.go:357-373` |
| F5 | `Dispatch` 结算 `actual = repairServiceRepairOnly(rr) + 料钱 + Σ各段实填物流费（含本次末段 `logistics_fee_cents`）`，`prepaid = 已支付 payment 记录合计`，`prepaid > actual` 发起微信退款（失败不闭单可重试），`actual > prepaid` 生成 `pending` 补缴记录；首段/末段物流费与已产生工时费在同一 `dispatch` 中一并结清 | `backend/handlers/repair_service.go:1598-1760` |
| F6 | `GET /api/user/repair-services/:id` 与 `GET /api/user/repair-services` / `GET /api/repair-services`（ListMine / ListTasks）直接序列化 `models.RepairRequest`，新增模型 JSON 字段会自动出现在详情与列表；`ListMerchantRepairServices`（PC 后台）为自定义摘要列，不在本单双端范围 | `backend/handlers/repair_service.go:555-803,1904-1995`；`backend/handlers/repair_service_admin_2129.go:150-190` |
| F7 | 当前迁移最新版本 `20261217001`；`defaultMigrationArtifacts` 已登记 `repair_requests` 的 `quote_material_cents` / `quote_decline_reason` / `quote_decline_note` / `receive_photos` / `received_by` / `received_at`；新增列必须同步 migration up/down + `defaultMigrationArtifacts`（否则 #1986 启动校验缺失 FATAL） | `backend/database/migrations/`；`backend/database/db.go:443-456`；`backend/database/db.go:418-460` |
| F8 | 绑定失败统一走 `bindmsg` 中文文案；现有 `bind_labels_3028_test.go` 把 `incurred_cents` 作为 required 绑定点（`INCURRED_CENTS_REQUIRED`），`bind_migration_2881_test.go` 的 Adjust 业务分支发送无 type/note 的负数金额体；`bindmsg.bindFieldLabels` 尚无 `adjust_type` / `adjust_note` 中文称呼 | `backend/handlers/bind_labels_3028_test.go:94-99,129-134`；`backend/handlers/bind_migration_2881_test.go:228,355`；`backend/bindmsg/bindmsg.go:266+` |
| F9 | 移动端加价发起有两处：`RepairServiceDetail.jsx`（技师/员工 `showAdj` 面板）与 `TechRepairSections.jsx`（工作台 `renderWorkCard`）；后者 `expanded === id:adjust` 从未被 `toggle(id,'adjust')` 置位，面板实际不可达。两处均无类型单选、说明输入、必选工时费条件校验 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:207-235,935-951`；`frontend-mobile/src/components/TechRepairSections.jsx:74,150-168,353-380` |
| F10 | 移动端用户加价响应卡只有「新修理费总价 / 到此为止修理费 / 继续修理并补差价 / 不继续，安排发回」；无类型、说明、必选已产生工时费展示与按类型后果/按钮文案；详情费用明细仅在 `quote_status==='declined'` 展示 incurred | `frontend-mobile/src/pages/RepairServiceDetail.jsx:39-44,561-572,715-737,401-435` |
| F11 | 现有 `/adjust` 测试调用均未传 `adjust_type` / `adjust_note`（`repair_service_test.go:283,327,550,1021`；`repair_service_receive_2116_test.go:199`），新必填契约会使这些测试返回 40002，必须同批更新（见「被翻转的既有断言」） | 上述测试行；`backend/handlers/repair_service_test.go` |
| F12 | 文档旧口径：RS-06「新总价+到此为止二者同填、拒绝即停修」、RS-08 修理费基准仅三支路、RS-11 状态机第 9 行只有 `done_repair`、RS-12 无类型/说明、api.md §7.15.9 只写双字段、§7.15.10 使用旧 respond 占位路径且只写 continue/cancel、ui.md §3.25 写统一加价表单 | `docs/cases/repair-service.md:145-167,205-246,284-285`；`docs/spec/api/api.md:5152-5166`；`docs/spec/ui/ui.md:3594-3610` |

## 1. 实现设计（实现前锁定）

### 1.1 数据模型与迁移（先建列再改 handler）

- `backend/models/models.go` 的 `RepairRequest` 新增：
  - `AdjustType string `gorm:"type:varchar(20)" json:"adjust_type"`` — 枚举 `mandatory`（必选加价）/ `optional`（可选增项），历史行为空串（兼容旧逻辑）。
  - `AdjustNote string `gorm:"type:text" json:"adjust_note"`` — 发起加价时的费用依据/说明。
  - 常量：`RepairAdjustTypeMandatory = "mandatory"`、`RepairAdjustTypeOptional = "optional"`（模型层唯一枚举源）。
- 新迁移 `backend/database/migrations/20261218001_repair_service_adjust_type_3622.up.sql`：
  - `ALTER TABLE repair_requests ADD COLUMN IF NOT EXISTS adjust_type varchar(20);`
  - `ALTER TABLE repair_requests ADD COLUMN IF NOT EXISTS adjust_note text;`
  - down 对称 `DROP COLUMN IF EXISTS`（先 adjust_note 后 adjust_type）。
- `backend/database/db.go` 的 `defaultMigrationArtifacts` 登记两条 `{20261218001, "repair_requests", "adjust_type", "维修服务加价类型列（#3622）"}` 与 `{20261218001, "repair_requests", "adjust_note", "维修服务加价说明列（#3622）"}`。
- 新数据库纯数据测试 `backend/database/db_artifacts_3622_test.go`：断言两条工件登记存在、版本正确、不含合成列负例、迁移 up/down 文件成对存在。

### 1.2 后端加价契约（`backend/handlers/repair_service.go`）

- `Adjust` 请求体改为：
  ```go
  NewQuoteCents int64  `json:"new_quote_cents" binding:"required"`
  IncurredCents *int64 `json:"incurred_cents"`
  AdjustType    string `json:"adjust_type" binding:"required"`
  AdjustNote    string `json:"adjust_note" binding:"required"`
  ```
  （`adjust_type` / `adjust_note` 缺失/类型错误由既有 `bindmsg.Message` 渲染中文；依赖 `bindmsg.bindFieldLabels` 新增 `adjust_type → 加价类型`、`adjust_note → 加价说明`。）
- 业务校验（保持现有错误码 40002 + 中文可行动文案；顺序先保留原有金额负数检查，再类型/说明校验，保证既有负数金额断言仍命中原文案）：
  1. `NewQuoteCents < 0` 或 `IncurredCents != nil && *IncurredCents < 0` → `新报价与实际发生费用不能为空`（沿用）；
  2. `AdjustType` 必须 ∈ `{mandatory, optional}`，否则 `请选择加价类型（必选加价或可选增项）`；
  3. `AdjustNote` `strings.TrimSpace` 后非空且 ≤200 rune，否则 `请填写加价说明` / `加价说明最多 200 字`；
  4. 必选（`mandatory`）：`IncurredCents` 必须非 nil 且 **> 0**（不允全额退款）、且 `*IncurredCents <= NewQuoteCents`，否则 `必选加价必须填写已产生检测/前置工时费` / `已产生工时费不能为负` / `已产生工时费不能超过新报价`；
  5. 可选（`optional`）：`IncurredCents` 必须为 nil 或 0（`*IncurredCents != 0` → `可选增项无需填写已产生工时费`），不使用该字段；
  6. 状态守卫保持仅 `repairing` 可发起（40900 原 message 不变），`QuoteRepairCents == nil` 仍 40900。
- `Adjust` 落库更新 map 增加 `adjust_type`、`adjust_note`；必选写入 `incurred_repair_cents = *IncurredCents`；可选显式写 `incurred_repair_cents = nil`（清掉历史值）。时间线 `adjust_requested` 注释包含类型、新总价/已产生工时费（必选）与说明：
  - 必选：`发起必选加价：新总价 X 元，已产生检测/前置工时费 Y 元，说明：<note>`
  - 可选：`发起可选增项：新总价 X 元，说明：<note>`
- 通知顾客保持 title `维修单有新的加价申请` 与 `action_type=repair_svc_adjust`（避免翻转既有通知断言），content 改为包含类型、说明与拒绝后果：
  - 必选：`维修单（code）有新的必选加价申请：<note>。同意需补差价，拒绝将终止维修并按已产生检测/前置工时费结算退款。`
  - 可选：`维修单（code）有新的可选增项申请：<note>。同意需补差价，拒绝仍按原报价继续基础维修。`
- `Adjust` 响应 `data` 增加 `adjust_type`、`adjust_note`、`incurred_cents`（可选为 0/nil），`payable_cents` 仍为 `max(0, new_quote − quote_repair)`。
- `AdjustAccept` 保持既有行为（仅校验本人 + `adjust_pending`，置 `quote_status=accepted`，返回 `payable_cents` 差价），两类通用；补时间线注释带类型（`同意必选加价` / `同意可选增项`）。
- `AdjustDecline` 按 `rr.AdjustType` 分流：
  - `optional`：`quote_status=declined`、`status=repairing`（继续按原报价维修），时间线 `adjust_declined` 注释 `用户拒绝可选增项，继续按原报价维修`，响应 `{id, status:"repairing", action:"continue"}`；
  - `mandatory`（及历史空类型兼容）：`quote_status=declined`、`status=done_repair`（终止维修待发回），时间线 `adjust_declined` 注释 `用户拒绝必选加价，停止修理并按已产生工时费结算`，响应 `{id, status:"done_repair", action:"stopped"}`；
  - 状态必须仍为 `adjust_pending`，否则 40900 原 message。
- `repairServiceRepairOnly` 唯一结算判定（保持 `repairServicePaymentAmount`/`repairServiceActualCents`/`Dispatch`/`Complete` 现有签名）：
  1. `QuoteStatus == "declined"` 且 `AdjustType == optional` → `QuoteRepairCents`（原报价修理费；不得用 `adjusted_quote_cents`/`incurred_repair_cents`）；
  2. `QuoteStatus == "declined"` 且（`AdjustType == mandatory` 或空串历史行）且 `IncurredRepairCents != nil` → `IncurredRepairCents`；
  3. 其他（含 `adjust_type` 为 accepted 后 `quote_status=accepted`）且 `AdjustedQuoteCents != nil` → `AdjustedQuoteCents`；
  4. 否则 `QuoteRepairCents`（最后兜底 0）。
  - 旧逻辑（`QuoteStatus == "declined"` 直接优先 incurred）仅作为兼容分支保留给历史空类型行；可选拒绝路径绝不落入该分支。
- `Dispatch` 无需改公式：必选拒绝时 `repairOnly=incurred`，`actual = incurred + 料钱 + Σ各段实填物流费（含本次回程段）`，`prepaid − actual` 退款（若回程物流费使 actual > prepaid 则生成 pending 补缴），退款金额因必选 incurred > 0 不可能是全额退款。`Complete` 在可选拒绝后仍可执行（状态 `repairing`）→ `done_repair`，随后正常 `Dispatch` 按原报价结算。
- 详情/列表响应：`models.RepairRequest` 新字段自动出现在 `GET /api/user/repair-services/:id`（`repair.adjust_type` / `repair.adjust_note` / `repair.incurred_repair_cents` / `repair.adjusted_quote_cents` / `repair.quote_status`）、`GET /api/user/repair-services` 与 `GET /api/repair-services`（ListTasks/ListMine 均 marshal 模型），不改端点头字段名；PC 后台摘要列表不改（Out of Scope）。

### 1.3 后端测试

- 新 `backend/handlers/repair_service_adjust_3622_test.go`（复用 `setupRepairServiceFixture` / `svcPost` / `svcPay` / `svcReceive2116`；禁止自建连接/DDL/TRUNCATE）：
  - `TestRepairService3622_AdjustValidation`：走到 `repairing` 后逐项断言 40002 且状态未变/未写库：缺 `adjust_type`、缺 `adjust_note`、非法 `adjust_type`、必选缺 `incurred_cents`、必选 `incurred_cents=0`、必选 `incurred_cents>new_quote`、可选带 `incurred_cents>0`、说明超 200 字；同时输出 token `ADJ_TYPE_REQUIRED=1`、`ADJ_NOTE_REQUIRED=1`、`ADJ_MANDATORY_INCURRED_REQUIRED=1`、`ADJ_OPTIONAL_INCURRED_REJECTED=1`。
  - `TestRepairService3622_OptionalAcceptAndDecline`：
    - 可选接受：发起 `{new_quote_cents:30000, adjust_type:"optional", adjust_note:"更换琴桥"}`（省略 incurred）→ 20000、`payable_cents=10000`、DB `status=adjust_pending, adjust_type=optional, adjust_note=更换琴桥, incurred_repair_cents NULL, adjusted_quote_cents=30000`；`GET /api/user/repair-services/:id` 断言响应 `repair.adjust_type=optional`、`repair.adjust_note` 存在；用户 accept → `payable_cents=10000`；`svcPay(10000)` 回调后 `status=repairing, quote_status=accepted`；complete + dispatch(4000) 断言 `actual_cents=34000`（30000 新总价 + 4000）与 `prepaid=35000`、refund=1000 → `ADJ_OPTIONAL_ACCEPT_OK=1`、`ADJ_RESPONSE_FIELDS_OK=1`。
    - 可选拒绝：另建单 quote 20000 + logi 5000 + material 0，预付 25000，收货后发起 optional 30000；decline → 响应 `data.status=repairing, action=continue`，DB `status=repairing, quote_status=declined`，时间线 `adjust_declined` 注释含「可选增项」；随后 `POST /api/repair-services/:id/complete` 20000 → done_repair；`dispatch {tracking_number:"SF", logistics_fee_cents:4000}` → 20000、`actual_cents=24000`（原报价 20000 + 回程物流 4000，不含 30000 加价/5000 incurred）、`prepaid=25000`、`refund_cents=1000`、无 pending 补缴 → `ADJ_OPTIONAL_DECLINE_REPAIRING=1`、`ADJ_OPTIONAL_DECLINE_ORIGINAL_BASE=1`。
  - `TestRepairService3622_MandatoryAcceptAndDecline`：
    - 必选接受：payload `{new_quote_cents:30000, adjust_type:"mandatory", adjust_note:"主板损坏", incurred_cents:5000}` → payable 10000；accept + pay → repairing；complete + dispatch(4000) → `actual=34000`、`prepaid=35000`、refund=1000 → `ADJ_MANDATORY_ACCEPT_OK=1`。
    - 必选拒绝：同 quote 20000 + logi 5000 预付 25000，必选 30000 / incurred 5000；decline → `data.status=done_repair, action=stopped`，DB `status=done_repair, quote_status=declined`；dispatch(4000) → `actual=9000`（incurred 5000 + 回程物流 4000）、`prepaid=25000`、`refund_cents=16000`（扣除已产生工时费，不是全额 25000），DB `status=closed`、无 pending shortfall；通知记录 content 含「必选加价」、说明与「终止维修/已产生」 → `ADJ_MANDATORY_DECLINE_DONE_REPAIR=1`、`ADJ_MANDATORY_DECLINE_PARTIAL_REFUND=1`、`ADJ_TIMELINE_NOTIFY_OK=1`。
    - 必选拒绝补缴：另建单 quote 1000 + logi 0 预付 1000，必选 2000 / incurred 500；decline 后 dispatch `logistics_fee_cents:800` → `actual=1300`、`prepaid=1000`，生成 `order_type=repair, status=pending, method=shortfall` 记录 300、`status=closed` → `ADJ_MANDATORY_DECLINE_SHORTFALL_OK=1`。
  - `TestRepairService3622_LegacyAndNegative`：纯函数夹具断言 `repairServiceRepairOnly`：optional declined → 20000（原报价）、mandatory declined → 5000（incurred）、legacy declined + 空 adjust_type → 5000（兼容旧行为）、accepted adjust → 30000、无加价 → 原报价；并内联 `naiveRepairOnly`（复刻旧 `declined → incurred / adjusted` 逻辑）对 optional declined 返回 30000（错误值）证明负例可判红 → `ADJ_LEGACY_DECLINE_COMPAT=1`、`ADJ_NEGATIVE_RED=1`。
- 更新既有测试（见「被翻转的既有断言」）：`repair_service_test.go` 4 处 `/adjust` body 补 `adjust_type/adjust_note`（必选 + incurred 保持原断言）；`repair_service_receive_2116_test.go` shipping 守卫补合法 type/note 以继续命中 40900；`bind_labels_3028_test.go` 与 `bind_migration_2881_test.go` 按新绑定契约调整；`bindmsg.bindFieldLabels` 增两条中文称呼。

### 1.4 前端（H5 + weapp 共用 `.jsx`，单一实现）

- 新共享组件 `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`（供详情页与工作台共同使用，类似 `RepairServiceQuoteForm`；仅 Taro `View/Text/Input/Textarea/Button`，无原生 HTML；`lineHeight` 仅字符串/倍数）：
  - props：`serviceId`, `onSubmitted`, `onCancel`。
  - 表单字段：类型单选（`mandatory` 必选加价 / `optional` 可选增项，初始空必须选择，点击选择样式同现有单选）；`adjust_note` 说明（必填 Textarea/Input，maxlength 200）；新修理费总价（元）；仅选择 `mandatory` 时显示「已产生检测/前置工时费（元，必填；用户拒绝时从退款扣除）」并校验 >0 且 ≤ 新总价；选择 `optional` 时显示提示「用户不接受时仍按原报价继续基础维修」，不显示/不提交非零工时费。
  - 提交校验：类型必选、说明非空、新总价 >0、必选工时费 >0 且 ≤ 新总价；失败 `dialog.alert` 中文可行动文案且不发请求。
  - 提交 `POST /api/repair-services/:id/adjust` body `{new_quote_cents, adjust_type, adjust_note, incurred_cents?}`（可选时 `incurred_cents` 省略或 0）；成功 `dialog.alert` 显示「加价申请已提交，用户确认后补差价 ¥X」（可选可提示「用户不接受仍可按原报价继续维修」），调用 `onSubmitted`；失败 `resolveErrorMessage` 透出后端 message（不静默吞错）；处理中按钮文案「处理中...」且禁用防重。
- `TechRepairSections.jsx`：
  - 修复工作台「发起加价」面板不可达：`renderRow` 支持次要按钮（或在 repairing 卡片内提供「发起加价 / 收起」切换）调用 `toggle(rr.id, 'adjust')`，使 repairing 状态可展开加价表单；`adjust_pending` 卡片提示按类型显示（如 `加价待用户确认（必选加价）` / `加价待用户确认（可选增项）`）。
  - 移除旧 `newQuoteYuan/incurredYuan/submitAdjust` 重复实现与旧 textarea，改用 `RepairServiceAdjustForm`；提交成功后关闭面板并刷新列表。
  - `svcAmount` 维持现状不扩张（不改变既有金额展示口径）。
- `RepairServiceDetail.jsx`：
  - 技师/员工 `repairing` 面板的旧加价输入替换为 `RepairServiceAdjustForm`（`onSubmitted=loadDetail`，收起面板）；`adjust_pending` 状态下保留只读展示。
  - 用户加价响应卡按 `rr.adjust_type` 展示：
    - 类型标签：`必选加价` / `可选增项`（未知回退 `加价`）；
    - 加价说明 `rr.adjust_note`；
    - 必选时展示「已产生检测/前置工时费」金额与说明「拒绝将终止维修，发回结算时扣除已产生工时费并退还剩余款项」；可选时展示「拒绝不会终止维修，维修师将继续按原报价完成基础维修」；
    - 接受按钮两类通用 `继续修理并补差价 ¥X`；
    - 拒绝按钮文案/提示按类型：可选 `不继续增项，继续原报价维修`，成功 alert `已拒绝可选增项，维修师将继续按原报价完成基础维修`；必选 `拒绝加价，终止维修并安排发回`，成功 alert `已拒绝必选加价，维修将终止并安排发回，结算时扣除已产生工时费`。
  - 费用明细中当 `rr.adjust_type` 存在时展示「加价类型」与「加价说明」；`rr.incurred_repair_cents != null && rr.quote_status === 'declined'` 仅必选/历史展示，标签按类型区分（必选：已产生检测/前置工时费（停修结算按此扣除）；可选拒绝不展示该行）。
  - 时间线 `timelineLabels` 保持既有 record_type 映射；`adjust_declined` 注释已含类型/后果，直接展示。
- 跨端硬规则：H5 与 weapp 共用同一 `.jsx`（无 weapp 副本/新路由）；仅 Taro 组件；`grep` 产物 wxml 原生 HTML 探针由 R4 验证；不修改既有 `RepairServiceQuoteForm.jsx`（初报阶段不在范围）。

### 1.5 文档（先文档后代码，`[Core Update Required]`）

见 `## Core Update`；三份文档按定稿规则同步，文档断言由 R6 验证。

### 1.6 测试与证据

- 前端渲染测试 `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`（vitest + jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `waitFor`；stub `dialog.alert`、自定义 `globalThis.fetch` 捕获 `/adjust`、`/adjust/accept`、`/adjust/decline` 请求；不修改既有 `payment-repair-success-3405.test.jsx`）：
  - `TECH` describe：渲染共享 `RepairServiceAdjustForm`（或 `TechRepairSections` repairing 卡片展开后）：
    - 初始可见类型单选「必选加价」「可选增项」与说明输入，token `TECH_FORM_TYPE_NOTE_VISIBLE=1`；
    - 选择可选 → 不显示「已产生检测/前置工时费」输入（`TECH_OPTIONAL_HIDES_INCURRED=1`）；填写新总价/说明提交 → 捕获 POST `/api/repair-services/<id>/adjust` body 解析后 `adjust_type==='optional'`、`adjust_note` 正确、`new_quote_cents` 正确、`incurred_cents` 缺失或 0（`TECH_OPTIONAL_PAYLOAD_OK=1`）；
    - 选择必选 → 显示工时费输入，填 0 直接提交被阻塞（alerts 且无请求，`TECH_MANDATORY_REQUIRES_INCURRED=1`）；填工时费 5000 + 新总价 30000 + 说明提交 → body `adjust_type==='mandatory'`、`incurred_cents===5000`、`adjust_note` 非空（`TECH_MANDATORY_PAYLOAD_OK=1`）；
    - `TechRepairSections` 渲染一张 `repairing` 单：点击「发起加价」出现表单（`WORKBENCH_ADJUST_PANEL_REACHABLE=1`）；渲染一张 `adjust_pending` 单断言提示含「必选加价」或「可选增项」（`WORKBENCH_PENDING_HINT_TYPE=1`）。
  - `USER` describe：渲染 `RepairServiceDetail`（MemoryRouter `/repair-service-detail?order_id=...`，员工/顾客 token 按需切换）：
    - 夹具 optional `adjust_pending`：`adjust_type="optional", adjust_note="更换琴桥"`；DOM 显示「可选增项」「更换琴桥」与继续基础维修说明（`USER_OPTIONAL_CARD_TYPE_NOTE=1`）；拒绝按钮文案为「不继续增项，继续原报价维修」（`USER_OPTIONAL_DECLINE_LABEL=1`）；点击拒绝后 fetch 命中 `/adjust/decline`，成功 alert 含「继续按原报价」，重新拉取详情状态 `repairing`（`USER_OPTIONAL_DECLINE_REPAIRING=1`）；
    - 夹具 mandatory `adjust_pending`：`adjust_type="mandatory", adjust_note="主板损坏", incurred_repair_cents=5000`；DOM 显示「必选加价」「主板损坏」「已产生检测/前置工时费」与 `¥50.00`（`USER_MANDATORY_CARD_INCURRED=1`）；拒绝按钮文案为「拒绝加价，终止维修并安排发回」（`USER_MANDATORY_DECLINE_LABEL=1`）；点击拒绝后 fetch 命中 `/adjust/decline`，成功 alert 含「扣除已产生工时费」，详情状态 `done_repair`（`USER_MANDATORY_DECLINE_DONE_REPAIR=1`）。
  - 可证伪负例（同文件内联）：`NaiveLegacyAdjustForm`（只提交旧双字段 `{new_quote_cents, incurred_cents}`）提交后断言其 body 缺 `adjust_type` → `ADJ_NEGATIVE_RED=1`（证明 payload 类型断言可判红）。
  - 所有 token 通过 `process.stdout.write` 输出。
- 证据 runner `scripts/verify-3622.sh`（`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3622`，末行 `verify_lib_finish 3622`；支持 `r1`..`r6` / `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物只写 `docs/evidence/3622/R*.txt`；基础设施/依赖缺失 exit 2 不得 PASS）：
  - `r1`：`cd backend && go test ./handlers -run '^TestRepairService3622_' -count=1 -v`；提取/校验 token 并写 R1 产物；
  - `r2`：`cd backend && go test ./database -run '^TestMigrationArtifacts3622' -count=1 -v` + 静态校验 up/down 成对及列关键字；写 R2 产物；
  - `r3`：Node 22 `npx vitest run --config vitest.config.js scripts/page-smoke/repair-service-adjust-3622.test.jsx`；提取 token 并校验写 R3 产物；
  - `r4`：Node 22 变更源文件 `npx eslint src/components/RepairServiceAdjustForm.jsx src/components/TechRepairSections.jsx src/pages/RepairServiceDetail.jsx`（统计 `no-undef`）；定向 vitest（新测试 + `payment-repair-success-3405.test.jsx`）；fresh `npm run build:h5`、`npm run build:weapp`；wxml 原生 HTML 探针（`<(div|span|img|button|input|textarea|p|select|a)\b` 排除 base.wxml 计数 0）；写 R4 产物；
  - `r5`：`cd backend && go build ./...`；`cd backend && go test ./handlers -run '^(TestRepairService_|TestRepairService3622|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_)' -count=1`；`cd backend && go test ./bindmsg -run '^(TestBindErrorMessage2603|TestFieldLabel3028|TestBindMessageScoped2608|TestFieldLabelCoverageForMigrationFamily)$' -count=1`；写 R5 产物；
  - `r6`：静态检查三份文档关键新口径与旧 respond 路径已消失；写 R6 产物。
  - `docs/evidence/3622/evidence.json` 与 `docs/evidence/3622/pre-ready-3622.json` 在 fix commit 后由 `/work` 生成并提交。

## 被翻转的既有断言

- `backend/handlers/bind_labels_3028_test.go`：旧 `INCURRED_CENTS_REQUIRED`（`body {"new_quote_cents":100}` 期望 `参数不合法：已发生金额不能为空`）翻转——`incurred_cents` 不再是 binding required（仅必选由业务校验 >0）；替换为 `ADJUST_TYPE_REQUIRED`（field `AdjustType`，suffix `不能为空`，body `{"new_quote_cents":100}`）并新增 `ADJUST_NOTE_REQUIRED`（field `AdjustNote`，suffix `不能为空`，body `{"new_quote_cents":100,"adjust_type":"mandatory"}`）；required case 计数 12→13、总计数 23→24，注释同步。`INCURRED_CENTS_TYPE` 保留（`incurred_cents:"x"` 仍触发 `encoding/json` 类型错误）。
- `backend/handlers/bind_migration_2881_test.go` 的 `REPAIR_ADJUST` 业务分支 body `{"new_quote_cents":-1,"incurred_cents":-1}` 补 `"adjust_type":"mandatory","adjust_note":"x"`（保持原期望 40002 + `新报价与实际发生费用不能为空`；binding `{}` 行仍先报 `NewQuoteCents` 不能为空，不改）。
- `backend/handlers/repair_service_test.go` 的 4 处 `/repair-services/:id/adjust` 调用（`TestRepairService_AdjustAcceptPaysDifference`、`TestRepairService_AdjustDeclineSettlement`、`TestRepairService_Timeline`、`TestRepairService_Notifications_2090`）补 `adjust_type:"mandatory"` + `adjust_note`（各用例语义与既有断言保持不变；`AdjustDeclineSettlement` 仍是拒绝必选 → incurred 结算 160 元）。
- `backend/handlers/repair_service_receive_2116_test.go` `TestAdjust2116_RejectedWhileShipping` 的 adjust body 补合法 `adjust_type/adjust_note`，保持期望 40900（收货前不可加价）。
- `backend/bindmsg/bindmsg.go` 新增 `adjust_type`/`adjust_note` 全局中文称呼（`加价类型`/`加价说明`）；既有 11 行 `TestFieldLabel3028`/`bind3028Rows` 保持不变（`incurred_cents` 标签仍被类型错误路径使用）。
- 文档化契约翻转（Core Update）：`docs/cases/repair-service.md` RS-06/RS-08/RS-11/RS-12 与 RS-API 表的旧「单一加价/拒绝即停修/双字段」口径 → 两类加价、按类型拒绝流转、必选工时费扣减；`docs/spec/api/api.md` §7.15.9 新请求字段/校验、§7.15.10 旧 respond 占位路径改为真实 accept/decline 端点并按类型说明响应状态；`docs/spec/ui/ui.md` §3.25 旧统一加价表单/「不继续安排发回」→ 类型/说明/必选工时费与按类型按钮文案。语义权威标记：`target_semantics`（本计划与 Issue 定稿规则为目标口径；旧文档行为 `historical_baseline` 仅作对照）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/repair-service.md` RS-06 / RS-08 / RS-11 / RS-12 / RS-API 表（L145-167,205-246,284-285） | 加价仅「新总价+到此为止」双字段且 incurred 对两类必填；拒绝一律停修；结算仅三支路；详情无类型/说明 | RS-06 改为两类加价：`mandatory` 必选加价（必填 `incurred_cents` >0 且 ≤ 新总价，拒绝→停修+部分退款扣除已产生工时费）、`optional` 可选增项（不填 incurred，拒绝→继续 `repairing` 按原报价完成）；请求/响应字段 `{new_quote_cents, adjust_type, adjust_note, incurred_cents?}` 与必选/可选校验；RS-08 增可选拒绝按原报价、必选拒绝按 incurred（并在 `dispatch` 与回程实填物流费一并多退少补）；RS-11 第 7 行改双类型守卫、第 9 行拆 9a 可选拒绝→`repairing`、9b 必选拒绝→`done_repair`；RS-12 费用明细/详情补类型、说明、必选已产生工时费与调整状态；RS-API 表更新 adjust 字段与响应 | 用例权威文档必须与新状态机/结算口径一致 |
| `docs/spec/api/api.md` §7.15.9 / §7.15.10 / §7.15.3 / §7.15.13a（L5120-5185） | §7.15.9 仅写新修理费+到此为止；§7.15.10 使用旧 respond 占位路径且只有 continue/cancel；未记录新增响应字段与校验错误 | §7.15.9 补 `adjust_type`（`mandatory`/`optional` 必填）、`adjust_note`（必填 ≤200 字）、`incurred_cents`（必选必填且 >0 ≤ 新总价；可选须省略或 0）、错误码 40002 场景与时间线/通知含类型说明；§7.15.10 改为真实 `POST /api/user/repair-services/:id/adjust/accept`（两类通用补差价→回调 `repairing` + 新总价结算）与 `POST /api/user/repair-services/:id/adjust/decline`（可选→`repairing` 原报价继续；必选→`done_repair` incurred 结算）；§7.15.3 补详情返回 `adjust_type/adjust_note/incurred_repair_cents/adjusted_quote_cents/quote_status`；§7.15.13a 保持加价补差明细口径 | API 契约是前后端唯一合同，必须与真实路由及实现一致（旧 respond 路径为文档漂移，`target_semantics` 修正） |
| `docs/spec/ui/ui.md` §3.25 维修服务页组（L3594-3610） | 只写统一加价（新总价+到此为止），无类型/说明/必选校验；用户拒绝文案固定「停止」；未写工作台 adjust 入口 | 补：维修师发起加价表单含类型单选「必选加价/可选增项」、说明必填、必选时显示并校验「已产生检测/前置工时费」、可选时提示不接受仍继续基础维修；用户响应卡展示类型/说明/金额/必选工时费，按钮与提示按类型区分（可选拒绝→「不继续增项，继续原报价维修」；必选拒绝→「拒绝加价，终止维修并安排发回」并在结算扣除已产生工时费）；工作台 `adjust_pending` 提示类型、`repairing` 卡片可展开「发起加价」共享表单；详情费用明细展示类型/说明 | UI 规格与共享组件实现、双端行为一致 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端加价契约与双分支：类型/说明/必选工时费校验；可选接受/拒绝继续原报价；必选接受/拒绝停修部分退款与回程物流费结清；响应字段、时间线、通知、历史兼容 | `backend/handlers/repair_service.go`、`backend/models/models.go`、`backend/bindmsg/bindmsg.go`、`backend/handlers/repair_service_adjust_3622_test.go`、`backend/handlers/repair_service_test.go`、`backend/handlers/repair_service_receive_2116_test.go`、`backend/handlers/bind_labels_3028_test.go`、`backend/handlers/bind_migration_2881_test.go` | `bash scripts/verify-3622.sh r1`（`go test ./handlers -run '^TestRepairService3622_' -count=1 -v` 经真实路由与 testfixtures DB） | repair 中发起 adjust：缺类型/缺说明/必选缺工时费/可选带工时费；可选接受+补差、可选拒绝后 complete+dispatch；必选接受+补差、必选拒绝+dispatch（含回程费/补缴场景） | backend（Go handler + 测试 DB） | 校验失败 40002 且状态不变；可选接受 payable=10000、回调 repairing、结算基准新总价 30000；可选拒绝状态 repairing、complete 后可 dispatch，actual=24000/prepaid=25000/refund=1000；必选接受结算 34000/35000/refund=1000；必选拒绝状态 done_repair，dispatch actual=9000/prepaid=25000/refund=16000（非全额）；必选拒绝高物流费场景 actual=1300/prepaid=1000 生成 `pending` shortfall 300；detail 响应含 adjust_type/adjust_note；时间线/通知含类型说明与后果；legacy 空类型 declined 仍按 incurred 结算；Naive 负例可判红 | `bash scripts/verify-3622.sh r1` → `docs/evidence/3622/R1-backend-adjust.txt` |
| R2 迁移 up/down 与启动 schema 工件登记（新增 `adjust_type`/`adjust_note` 列） | `backend/database/migrations/20261218001_repair_service_adjust_type_3622.up.sql`、`backend/database/migrations/20261218001_repair_service_adjust_type_3622.down.sql`、`backend/database/db.go`、`backend/database/db_artifacts_3622_test.go`、`backend/models/models.go` | `bash scripts/verify-3622.sh r2`（`go test ./database -run '^TestMigrationArtifacts3622' -count=1 -v` + 迁移文件静态检查） | fix commit 后干净工作树；迁移版本 20261217001 之后 | backend DB/migration | up 含 `ADD COLUMN IF NOT EXISTS adjust_type` 与 `adjust_note`；down 对称 drop；`defaultMigrationArtifacts` 含版本 20261218001 两列；新测试断言登记存在/负例合成列不存在；模型编译含 json 字段 | `bash scripts/verify-3622.sh r2` → `docs/evidence/3622/R2-migration-schema.txt` |
| R3 移动端 H5+weapp 共享加价 UI：维修师表单类型/说明/必选工时费校验与请求 payload；工作台 adjust 入口可达与类型提示；用户响应卡类型/说明/后果/按钮文案与拒绝流转；可证伪负例 | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx` | `bash scripts/verify-3622.sh r3`（vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `@testing-library/react`：共享表单/工作台卡片与 `RepairServiceDetail` 详情页） | 维修师 repairing 发起可选/必选；用户端 optional/mandatory `adjust_pending` 响应；工作台 repairing/adjust_pending 卡片 | mobile H5 + weapp 共享 JSX（jsdom 渲染） | 类型单选与说明可见；可选隐藏工时费且 POST body `adjust_type=optional`/说明/新总价正确；必选显示工时费且 0 被阻塞、合法提交含 `adjust_type=mandatory`+`incurred_cents=5000`；工作台 repairing 卡片点击「发起加价」出现表单，adjust_pending 提示含类型；用户可选卡显示「可选增项」/说明与继续基础维修提示、拒绝按钮「不继续增项，继续原报价维修」、点击后请求 decline 且状态 repairing；用户必选卡显示「必选加价」/说明/「已产生检测/前置工时费」¥50.00、拒绝按钮「拒绝加价，终止维修并安排发回」、点击后状态 done_repair；Naive 旧表单缺 adjust_type 负例红 | `bash scripts/verify-3622.sh r3` → `docs/evidence/3622/R3-mobile-adjust-render.txt` |
| R4 移动端回归与构建：变更源文件 ESLint（no-undef=0）+ 定向 render 回归（新测试与既有维修支付成功测试）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`、`scripts/verify-3622.sh` | `bash scripts/verify-3622.sh r4`（Node 22：`npx eslint` 变更文件 + vitest `render(` 定向回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | mobile H5 + weapp 构建 | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_VITEST_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`；负例：任一失败/ESLint no-undef>0/wxml 命中 `<div>/<img>/<button>/<input>` 等原生 HTML 交互媒体标签即 FAIL | `bash scripts/verify-3622.sh r4` → `docs/evidence/3622/R4-mobile-build-regression.txt` |
| R5 后端编译与既有回归：`go build ./...` + 维修服务既有 handler 定向回归 + bindmsg 定向回归（不跑全量套件） | `backend/handlers/repair_service.go`、`backend/models/models.go`、`backend/bindmsg/bindmsg.go`、`backend/handlers/bind_labels_3028_test.go`、`backend/handlers/bind_migration_2881_test.go`、`backend/handlers/repair_service_test.go`、`backend/handlers/repair_service_receive_2116_test.go`、`backend/handlers/repair_service_adjust_3622_test.go`、`backend/database/db.go`、`backend/database/db_artifacts_3622_test.go`、`scripts/verify-3622.sh` | `bash scripts/verify-3622.sh r5`（`cd backend && go build ./...`；`go test ./handlers -run '^(TestRepairService_|TestRepairService3622|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_)'`；`go test ./bindmsg -run '^(TestBindErrorMessage2603|TestFieldLabel3028|TestBindMessageScoped2608|TestFieldLabelCoverageForMigrationFamily)$'`） | fix commit 后干净工作树；backend 测试库可用 | backend 编译 + 既有回归 | `GO_BUILD_EXIT=0`、`GO_HANDLER_REGRESSION_EXIT=0`、`GO_BINDMSG_REGRESSION_EXIT=0`；既有维修服务/收货/绑定测试全部通过（含更新后的 Adjust 调用与 bindmsg 标签）；负例：任一编译或回归失败即 FAIL（全量 gate 由批次承担，不在本单运行） | `bash scripts/verify-3622.sh r5` → `docs/evidence/3622/R5-backend-build-regression.txt` |
| R6 核心文档同步（用例/接口/UI）静态口径断言与旧 respond 路径清理 | `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3622.sh` | `bash scripts/verify-3622.sh r6`（`grep -Fq` / 计数静态断言，无网络无 DB） | fix commit 后工作树 | docs（Markdown 静态断言） | cases 含「必选加价」「可选增项」「已产生检测/前置工时费」「可选拒绝继续」与原报价/incured 结算分支/状态机 9a/9b；api.md 含 `adjust_type`、`adjust_note`、`incurred_cents` 校验、真实 accept/decline 端点说明；ui.md 含类型单选、说明、必选工时费、两类拒绝按钮文案、工作台 adjust 入口；旧 `respond` 占位路径计数 0；缺失任一即对应 token 0 | `bash scripts/verify-3622.sh r6` → `docs/evidence/3622/R6-docs-contract.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向 handler 测试（真实路由 + testfixtures DB 成功/失败/结算/通知/兼容夹具） |
| R2 | command | Go 数据库纯数据测试 + 迁移文件静态检查 |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `@testing-library/react` 断言共享表单/工作台/详情用户卡 + 可证伪负例 |
| R4 | render+command | 定向 vitest `render(` 回归 + ESLint + H5/weapp fresh 构建 + wxml 原生 HTML 探针 |
| R5 | command | Go build + 定向 handler/bindmsg 回归 |
| R6 | static | 三份核心文档关键口径与旧路径清理静态断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 顾客 + 技师 + 商户 fixture（既有 `setupRepairServiceFixture`）；报价 20000 + 物流 5000 预付 25000；加价夹具新总价 30000 / incurred 5000 / note；回程物流费 4000 与高物流 800 场景；Naive 旧结算负例 | `POST /api/repair-services/:id/adjust`、`POST /api/user/repair-services/:id/adjust/accept`、`POST /api/user/repair-services/:id/adjust/decline`、`POST /api/repair-services/:id/complete`、`POST /api/repair-services/:id/dispatch`、`GET /api/user/repair-services/:id`（runner `bash scripts/verify-3622.sh r1`） | `docs/evidence/3622/R1-backend-adjust.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`ADJ_GO_TEST_EXIT=0` `ADJ_TYPE_REQUIRED=1` `ADJ_NOTE_REQUIRED=1` `ADJ_MANDATORY_INCURRED_REQUIRED=1` `ADJ_OPTIONAL_INCURRED_REJECTED=1` `ADJ_OPTIONAL_ACCEPT_OK=1` `ADJ_OPTIONAL_DECLINE_REPAIRING=1` `ADJ_OPTIONAL_DECLINE_ORIGINAL_BASE=1` `ADJ_MANDATORY_ACCEPT_OK=1` `ADJ_MANDATORY_DECLINE_DONE_REPAIR=1` `ADJ_MANDATORY_DECLINE_PARTIAL_REFUND=1` `ADJ_MANDATORY_DECLINE_SHORTFALL_OK=1` `ADJ_RESPONSE_FIELDS_OK=1` `ADJ_TIMELINE_NOTIFY_OK=1` `ADJ_LEGACY_DECLINE_COMPAT=1` `ADJ_NEGATIVE_RED=1` | 缺 adjust_type/note 仍 200；必选缺 incurred 仍 200；可选拒绝仍置 done_repair 或结算用 30000/5000 而非原报价 24000；必选拒绝按全额退款或扣除错误；响应缺 adjust_type/adjust_note；Naive 负例未得到错误值；任一 token 不符 |
| R2 | 新迁移版本 20261218001；up/down 文件；`defaultMigrationArtifacts`；模型字段；合成列 `adjust_type_bogus` 负例 | `bash scripts/verify-3622.sh r2`（`go test ./database -run '^TestMigrationArtifacts3622' -count=1 -v` + 文件/列静态断言） | `docs/evidence/3622/R2-migration-schema.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MIG_UP_ADJUST_TYPE=1` `MIG_UP_ADJUST_NOTE=1` `MIG_DOWN_DROPS=1` `MIG_FILES_PAIRED=1` `MIG_ARTIFACT_FIELDS=1` `MIG_ARTIFACT_VERSION=1` `MIG_DB_TEST_EXIT=0` `MIG_NEGATIVE_RED=1` | up 缺列或 down 未 drop；工件版本/表/列缺失；模型缺字段；合成列被误登记；任一 token 不符 |
| R3 | 共享调整表单 + 工作台 repairing/adjust_pending 卡片 + 用户详情 optional/mandatory adjust_pending 夹具（note/金额/工时费 5000）；fetch 捕获 `/adjust`、`/adjust/accept`、`/adjust/decline`；Naive 旧双字段表单负例 | `render(` 共享 `RepairServiceAdjustForm`、`TechRepairSections`、`RepairServiceDetail`（MemoryRouter `/repair-service-detail?order_id=...`），`fireEvent` + `@testing-library/react`（runner `bash scripts/verify-3622.sh r3`） | `docs/evidence/3622/R3-mobile-adjust-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`TECH_FORM_TYPE_NOTE_VISIBLE=1` `TECH_OPTIONAL_HIDES_INCURRED=1` `TECH_OPTIONAL_PAYLOAD_OK=1` `TECH_MANDATORY_REQUIRES_INCURRED=1` `TECH_MANDATORY_PAYLOAD_OK=1` `USER_OPTIONAL_CARD_TYPE_NOTE=1` `USER_OPTIONAL_DECLINE_LABEL=1` `USER_OPTIONAL_DECLINE_REPAIRING=1` `USER_MANDATORY_CARD_INCURRED=1` `USER_MANDATORY_DECLINE_LABEL=1` `USER_MANDATORY_DECLINE_DONE_REPAIR=1` `WORKBENCH_ADJUST_PANEL_REACHABLE=1` `WORKBENCH_PENDING_HINT_TYPE=1` `ADJ_NEGATIVE_RED=1` `ADJ_VITEST_EXIT=0` | 可选仍显示/提交非零工时费；必选 0 工时可提交；POST body 缺 adjust_type/adjust_note 或工时费错；工作台「发起加价」不可达；用户卡无类型/说明/工时费或按钮文案未按类型；拒绝后状态仍 done_repair/未刷新；负例不红；未使用 render/fireEvent 断言或 vitest 失败 |
| R4 | fix commit 后干净工作树；Node 22；变更 3 个源文件；新渲染测试 + 既有维修支付测试；fresh dist-h5/dist-weapp | `bash scripts/verify-3622.sh r4`（Node 22 ESLint + vitest `render(` 回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3622/R4-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/vitest/构建非 0；ESLint no-undef>0；dist-weapp 非 base.wxml 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；跑全量 `npm run smoke`/`go test ./...` 作为行级命令（由批次 gate 承担） |
| R5 | fix commit 后干净工作树；`backend/go.mod`；backend 测试库；维修服务/收货/bindmsg 定向用例 | `bash scripts/verify-3622.sh r5`（`cd backend && go build ./...` + 定向 `go test -run` handlers/bindmsg） | `docs/evidence/3622/R5-backend-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GO_BUILD_EXIT=0` `GO_HANDLER_REGRESSION_EXIT=0` `GO_BINDMSG_REGRESSION_EXIT=0` | 编译失败或任一既有定向回归失败；跑全量 `go test ./...` 作为行级命令 |
| R6 | 更新后的 `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`；旧 respond 占位字符串负例 | `bash scripts/verify-3622.sh r6`（`grep -Fq` 计数静态断言） | `docs/evidence/3622/R6-docs-contract.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_CASES_TYPES=1` `DOC_CASES_SETTLEMENT=1` `DOC_CASES_STATE_MACHINE=1` `DOC_API_ADJUST_FIELDS=1` `DOC_API_ACCEPT_DECLINE=1` `DOC_UI_TECH_FORM=1` `DOC_UI_USER_RESPONSE=1` `DOC_UI_WORKBENCH=1` `DOC_OLD_TEXT_ABSENT=1` `DOC_STATIC_EXIT=0` | 文档缺任一新口径；api.md 仍残留旧 respond 占位路径；cases 仍写拒绝一律停修或必选不填工时费；ui.md 仍写统一加价表单；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3622`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 16 tokens（`ADJ_GO_TEST_EXIT`、`ADJ_TYPE_REQUIRED`、`ADJ_NOTE_REQUIRED`、`ADJ_MANDATORY_INCURRED_REQUIRED`、`ADJ_OPTIONAL_INCURRED_REJECTED`、`ADJ_OPTIONAL_ACCEPT_OK`、`ADJ_OPTIONAL_DECLINE_REPAIRING`、`ADJ_OPTIONAL_DECLINE_ORIGINAL_BASE`、`ADJ_MANDATORY_ACCEPT_OK`、`ADJ_MANDATORY_DECLINE_DONE_REPAIR`、`ADJ_MANDATORY_DECLINE_PARTIAL_REFUND`、`ADJ_MANDATORY_DECLINE_SHORTFALL_OK`、`ADJ_RESPONSE_FIELDS_OK`、`ADJ_TIMELINE_NOTIFY_OK`、`ADJ_LEGACY_DECLINE_COMPAT`、`ADJ_NEGATIVE_RED`）；R2 8 tokens；R3 15 tokens；R4 6 tokens；R5 3 tokens；R6 10 tokens。
- language：用户文案中文逐字断言「必选加价」「可选增项」「已产生检测/前置工时费」「不继续增项，继续原报价维修」「拒绝加价，终止维修并安排发回」；请求体键名逐字 `adjust_type` / `adjust_note` / `incurred_cents` / `new_quote_cents`；结算/响应字段逐字 `adjust_type` / `adjust_note` / `actual_cents` / `refund_cents`。
- derived values：金额单位分（`30000`/`24000`/`9000`/`16000`/`1300`/`1000`/`5000`）；布尔 token 为 1/0；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 断言 DB 状态（repairing/done_repair/closed）；R3 断言「可选增项/必选加价」类型标签与按钮文案顺序；R6 断言三份文档关键小节口径。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3622.sh r1` | `docs/evidence/3622/R1-backend-adjust.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ADJ_GO_TEST_EXIT=0` `ADJ_TYPE_REQUIRED=1` `ADJ_NOTE_REQUIRED=1` `ADJ_MANDATORY_INCURRED_REQUIRED=1` `ADJ_OPTIONAL_INCURRED_REJECTED=1` `ADJ_OPTIONAL_ACCEPT_OK=1` `ADJ_OPTIONAL_DECLINE_REPAIRING=1` `ADJ_OPTIONAL_DECLINE_ORIGINAL_BASE=1` `ADJ_MANDATORY_ACCEPT_OK=1` `ADJ_MANDATORY_DECLINE_DONE_REPAIR=1` `ADJ_MANDATORY_DECLINE_PARTIAL_REFUND=1` `ADJ_MANDATORY_DECLINE_SHORTFALL_OK=1` `ADJ_RESPONSE_FIELDS_OK=1` `ADJ_TIMELINE_NOTIFY_OK=1` `ADJ_LEGACY_DECLINE_COMPAT=1` `ADJ_NEGATIVE_RED=1` | 同左 | 缺类型/说明/必选工时费仍成功；可选拒绝仍停修或按加价/工时费结算；必选拒绝按全额退款或结算基准错；响应缺字段；legacy 兼容失败；Naive 负例不红；Go 测试非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3622.sh r2` | `docs/evidence/3622/R2-migration-schema.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MIG_UP_ADJUST_TYPE=1` `MIG_UP_ADJUST_NOTE=1` `MIG_DOWN_DROPS=1` `MIG_FILES_PAIRED=1` `MIG_ARTIFACT_FIELDS=1` `MIG_ARTIFACT_VERSION=1` `MIG_DB_TEST_EXIT=0` `MIG_NEGATIVE_RED=1` | 同左 | up 缺列或 down 未 drop；工件版本/表/列未登记或误登记合成列；数据库测试非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3622.sh r3` | `docs/evidence/3622/R3-mobile-adjust-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`TECH_FORM_TYPE_NOTE_VISIBLE=1` `TECH_OPTIONAL_HIDES_INCURRED=1` `TECH_OPTIONAL_PAYLOAD_OK=1` `TECH_MANDATORY_REQUIRES_INCURRED=1` `TECH_MANDATORY_PAYLOAD_OK=1` `USER_OPTIONAL_CARD_TYPE_NOTE=1` `USER_OPTIONAL_DECLINE_LABEL=1` `USER_OPTIONAL_DECLINE_REPAIRING=1` `USER_MANDATORY_CARD_INCURRED=1` `USER_MANDATORY_DECLINE_LABEL=1` `USER_MANDATORY_DECLINE_DONE_REPAIR=1` `WORKBENCH_ADJUST_PANEL_REACHABLE=1` `WORKBENCH_PENDING_HINT_TYPE=1` `ADJ_NEGATIVE_RED=1` `ADJ_VITEST_EXIT=0` | 同左 | 可选显示/提交工时费；必选 0 工时可提交；payload 缺类型/说明或值错；工作台 adjust 不可达；用户卡缺类型/说明/工时费或按钮文案错；拒绝后状态错；Naive 负例不红；vitest 非 0 → 对应 token 反向 | dev |
| R4 | `bash scripts/verify-3622.sh r4` | `docs/evidence/3622/R4-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/vitest/构建非 0；ESLint no-undef>0；dist-weapp 含原生 HTML 交互/媒体标签；跑全量套件 → 不允许（由批次 gate 承担） | dev |
| R5 | `bash scripts/verify-3622.sh r5` | `docs/evidence/3622/R5-backend-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GO_BUILD_EXIT=0` `GO_HANDLER_REGRESSION_EXIT=0` `GO_BINDMSG_REGRESSION_EXIT=0` | 同左 | 编译失败或既有 handler/bindmsg 定向回归失败；跑全量套件 → 不允许（由批次 gate 承担） | dev |
| R6 | `bash scripts/verify-3622.sh r6` | `docs/evidence/3622/R6-docs-contract.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_CASES_TYPES=1` `DOC_CASES_SETTLEMENT=1` `DOC_CASES_STATE_MACHINE=1` `DOC_API_ADJUST_FIELDS=1` `DOC_API_ACCEPT_DECLINE=1` `DOC_UI_TECH_FORM=1` `DOC_UI_USER_RESPONSE=1` `DOC_UI_WORKBENCH=1` `DOC_OLD_TEXT_ABSENT=1` `DOC_STATIC_EXIT=0` | 同左 | 任一份文档缺新口径；api.md 仍残留旧 respond 占位路径；cases 仍写拒绝一律停修或必选不填工时费；ui.md 仍写统一加价表单 → 对应 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3622/R1-backend-adjust.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3622/R2-migration-schema.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3622/R3-mobile-adjust-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3622/R4-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3622/R5-backend-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3622/R6-docs-contract.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 模型/接口 = `backend/models/models.go`（`RepairRequest`）与 `backend/handlers/repair_service.go`（Adjust/AdjustAccept/AdjustDecline/Complete/Dispatch + 结算 helper）；② 支付回调 = `backend/handlers/wechatpay_callback.go`（`applySideEffects` adjust_pending → repairing，无需改动）；③ DB 迁移/启动校验 = `backend/database/migrations/` 与 `backend/database/db.go`（`defaultMigrationArtifacts`）；④ 路由注册 = `backend/main.go`（见下表，`api-endpoint-check.sh --extract` 可复现）；⑤ 绑定文案 = `backend/bindmsg/bindmsg.go`（`bindFieldLabels`）与 `bindmsg.Message`；⑥ 移动端共享源 = `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`；⑦ 文档权威 = `docs/cases/repair-service.md` RS-06/RS-08/RS-11/RS-12、`docs/spec/api/api.md` §7.15、`docs/spec/ui/ui.md` §3.25；⑧ 既有测试契约 = `backend/handlers/repair_service_test.go`、`repair_service_receive_2116_test.go`、`bind_labels_3028_test.go`、`bind_migration_2881_test.go`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'adjust_type\|adjust_note\|RepairAdjustType' origin/develop -- backend frontend-mobile docs`（应 0 命中，确认无人先落地）；`git log -1 -- backend/handlers/repair_service.go backend/models/models.go backend/database/db.go frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-mobile/src/components/TechRepairSections.jsx docs/cases/repair-service.md docs/spec/api/api.md docs/spec/ui/ui.md`；若同区域已被他人改动，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/api/api.md` §7.15.10 的 `respond` 占位路径与 `backend/main.go` 真实注册的 `accept`/`decline` 两条路由不一致，本单 Core Update 修正为真实路径并拆分两类流转；`docs/cases/repair-service.md` RS-06/RS-08/RS-11/RS-12 与 `docs/spec/ui/ui.md` §3.25 的单一加价/拒绝即停修口径与 Issue 定稿规则冲突，按 `target_semantics` 更新。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/repair-services/:id/adjust` | `backend/main.go:691`；`repairServiceHandler.Adjust` | 发起加价（新增类型/说明/必选工时费校验与持久化） |
| `POST /api/user/repair-services/:id/adjust/accept` | `backend/main.go:852`；`repairServiceHandler.AdjustAccept` | 用户同意加价（两类通用补差价） |
| `POST /api/user/repair-services/:id/adjust/decline` | `backend/main.go:853`；`repairServiceHandler.AdjustDecline` | 用户拒绝加价（可选→repairing；必选→done_repair） |
| `GET /api/user/repair-services/:id` | `backend/main.go:847`；`repairServiceHandler.Get` | 详情返回类型/说明/incurred/调整状态 |
| `GET /api/user/repair-services` | `backend/main.go:846`；`repairServiceHandler.ListMine` | 列表（模型序列化自动含新字段） |
| `GET /api/repair-services` | `backend/main.go:700`；`repairServiceHandler.ListTasks` | 技师/员工列表（模型序列化自动含新字段） |
| `POST /api/repair-services/:id/complete` | `backend/main.go:694`；`repairServiceHandler.Complete` | 可选拒绝继续维修后完工 |
| `POST /api/repair-services/:id/dispatch` | `backend/main.go:695`；`repairServiceHandler.Dispatch` | 发回结算：必选拒绝按 incurred 扣减并与回程物流费一并结清 |
| `POST /api/pay/prepay` | `backend/main.go`；`wechatpay_prepay.go` 对 `adjust_pending` 服务端重算补差 | 两类同意后补差价支付 |
| `POST /api/pay/calculate` | `backend/main.go`；`payment_calculate.go` `repair_service` 明细 | 支付明细查询（加价补差项） |

  `bash scripts/api-endpoint-check.sh --extract` 输出上述路由的完整 `METHOD /api/...` 规范路径（统一 `:id`）；本计划与 Issue body 的端点引用均可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 go/npm/make/vitest/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。`api-endpoint-check.sh --check` 将在计划与 Issue body 上核对端点；`api-endpoint-check.sh --extract` 用于核对本表。工具盲区：jsdom 渲染不执行真实微信原生渲染/真机相机/微信支付渠道，R3 用 `render(`/`fireEvent` 验证共享 JSX 交互与请求 payload，R4 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实 `wechatpay.GetClient().Refund` 在测试中通过无 `OutTradeNo` 的支付记录走 `status=refunded` 本地路径（既有 fixture 模式）验证结算/退款记录，不触达微信渠道（部署侧/真机验证归 accept 后人工清单）；`go test` 使用 `testfixtures.SetupTestDB`（真实测试库隔离，不连生产/预生产）。
- **数据初始化/执行顺序**：先 Core Update 三份文档 → 后端新增模型字段 + migration up/down + `db.go` 工件登记 + db 纯数据测试 → 改 `repair_service.go` Adjust/AdjustDecline/RepairRepairOnly + `bindmsg` 标签 → 更新既有测试并新增 `repair_service_adjust_3622_test.go` → 前端新增 `RepairServiceAdjustForm.jsx` 并接入 `TechRepairSections.jsx` / `RepairServiceDetail.jsx` → 新增 page-smoke 渲染测试 → 新增 `scripts/verify-3622.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3622.sh all` 生成 R1–R6 产物 → 生成 `docs/evidence/3622/evidence.json` 与 `docs/evidence/3622/pre-ready-3622.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 字段契约：`repair_requests.adjust_type varchar(20)`（`mandatory`/`optional`，历史空串）、`adjust_note text`；`Adjust` 请求 `adjust_type`/`adjust_note` binding required，`incurred_cents` 改为 `*int64` 可选；必选 incurred > 0 且 ≤ `new_quote_cents`，可选 incurred 必须省略或 0；note trim 后 1-200 rune；migration 版本 `20261218001`，登记两条 `defaultMigrationArtifacts` | Architect（本计划锁定，依据 Issue 定稿规则与 #1986 迁移纪律） | 已锁定：R1 校验/R2 迁移工件测试断言；`bindmsg` 全局称呼补 `加价类型`/`加价说明` | 无 |
| D2 状态与结算：可选拒绝 → `status=repairing, quote_status=declined`，后续 complete→done_repair 后 dispatch 结算基准=原 `quote_repair_cents`（不得用 adjusted/incurred）；必选拒绝 → `status=done_repair, quote_status=declined`，结算基准=`incurred_repair_cents`（>0 保证非全额退款），dispatch 与本次回程实填物流费一并多退少补；两类接受 → accept 返回差价，支付回调 `adjust_pending→repairing, quote_status=accepted`，结算基准=`adjusted_quote_cents` | Architect（依据 Issue「拒绝分支按类型流转」与既有支付回调/结算机制） | 已锁定：R1 三个结算场景（可选拒绝 24000/25000/refund 1000、必选拒绝 9000/25000/refund 16000、必选拒绝高物流 1300/1000/shortfall 300、两类接受 34000/35000/refund 1000）；`repairServicePaymentAmount` 差价公式不改；`Complete`/`Dispatch` 守卫不改 | 无 |
| D3 历史兼容：`quote_status=declined` 且 `adjust_type` 为空（历史行）保持按 `incurred_repair_cents`（非 nil 时）结算；`quote_status` 非 declined 且 `adjusted_quote_cents` 非 nil 仍按新总价；未加价按原报价；`TestRepairService_AmountsUnit` 既有夹具不改且保持绿 | Architect（依据存量数据兼容与既有测试回归） | 已锁定：R1 `ADJ_LEGACY_DECLINE_COMPAT=1` + R5 既有 `TestRepairService_AmountsUnit` 回归 | 无 |
| D4 时间线与通知：`adjust_requested` / `adjust_declined` / `adjust_accepted` 的 comment 必须含类型中文（必选加价/可选增项）、说明、金额/已发生工时费与拒绝后果；通知 title 保持 `维修单有新的加价申请`、action_type 保持 `repair_svc_adjust`，content 含类型/说明/拒绝后果 | Architect（依据 Issue「加价记录/时间线需体现类型与说明，通知用户时明确展示类型与拒绝后果」与 #2090 既有断言） | 已锁定：R1 `ADJ_TIMELINE_NOTIFY_OK=1`；既有 title 断言不翻转 | 无 |
| D5 前端共享实现与可达性：新增 `RepairServiceAdjustForm.jsx` 为两入口单一加价表单；`TechRepairSections` 修复 repairing 卡片「发起加价/收起」入口（此前 `expanded===id:adjust` 不可达）并展示 adjust_pending 类型提示；`RepairServiceDetail` 用户响应卡按类型展示类型/说明/金额/必选工时费/后果与按钮文案；不新增路由/页面；不修改 `RepairServiceQuoteForm.jsx`；仅用 Taro 组件、H5+weapp 共用同一 `.jsx` | Architect（依据 #1989/跨端硬规则与前端流程可达性审计） | 已锁定：R3 `render(` + `fireEvent` 断言覆盖两入口与两类型；R4 ESLint/双构建/wxml 探针 | 无 |
| D6 既有断言翻转清单：`bind_labels_3028_test.go`（INCURRED_CENTS_REQUIRED→ADJUST_TYPE_REQUIRED+ADJUST_NOTE_REQUIRED，计数 12/23→13/24）、`bind_migration_2881_test.go`（Adjust 业务分支 body 补 type/note）、`repair_service_test.go` 4 处 Adjust body 补 type/note、`repair_service_receive_2116_test.go` shipping 守卫 body 补 type/note、三份文档旧口径与旧 respond 占位路径；其余既有断言保持不改 | Architect（依据语义变更必须翻转旧断言规则） | 已锁定：R5 定向回归覆盖上述测试全部通过；R6 文档旧口径缺席断言 | 若回归失败先核对是否本单引入，不修改既有非相关断言 |
| D7 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:L` / `backend` / `frontend` 为宽泛/流程/规模标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；已选并读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag`；语义权威标记 `target_semantics`（Issue 定稿规则为目标口径，旧文档为 `historical_baseline`）；analyze 阶段 light 边界（无 go/npm/make/全量 pre-ready/worktree） | Architect | 已登记；无未知业务标签 | 无 |
| D8 范围：不改 PC 后台 `ListMerchantRepairServices` 摘要字段、不改初报阶段三项费用/初付流程、不改 v3 租赁乐器维修、不改 `Dispatch` 失败不闭单/补缴重试机制（仅结算基准按类型）、不新增端点/页面/路由、不新增英文文档（仓库无 repair-service 对应英文文件）、不引入新 H5↔weapp 差异 | Architect（依据 Issue 不在范围与仓库现状） | 已锁定：Out of Scope 逐项列出；R6 不要求英文文档 | 无 |

## Out of Scope

- 不修改初报阶段三项费用（修理费/料钱/物流预估）及 `RepairServiceQuoteForm.jsx`、报价接受/拒绝流程（`Cancel`/`DeclineQuote`）。
- 不改 v3 租赁乐器维修（`repair.md` / `type<>'service'`）的加价/结算链路。
- 不改 `Dispatch` 的退款失败不闭单可重试、发回后补缴（`shortfall`）支付及 `PendingShortfall` 机制，仅按本单要求调整 `repairServiceRepairOnly` 的结算基准。
- 不修改 PC 后台 `ListMerchantRepairServices` 的自定义摘要列（`adjust_type` 等已通过移动端详情/任务列表模型序列化返回；如 PC 需展示另立 Follow-up）。
- 不新增/修改路由端点、不新增移动端页面或路由/薄壳/`app.config.ts` 注册；不修改 PC 前端。
- 不新增英文版 repair-service 文档（仓库当前无 `docs/en` 对应文件）；不修改 `docs/cases/h5-weapp-differences.md`（共享同一 `.jsx`，无新增跨端可接受差异）。
- 不运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready 作为行级证据（全量回归由批次 gate 承担）；不执行预生产/真机发布或微信支付真实退款（部署侧人工验收另走 accept 后清单）。
- 不修改既有无关联测试（`TestRepairService_AmountsUnit` 保持通过；除「被翻转的既有断言」列出的测试外不改其他断言）。

### Workload

- Size: L
- Basis: 后端 3 文件（handler/model/bindmsg）+ 1 migration 对 + db.go 工件登记 + 2 个新测试文件 + 4 个既有测试适配；前端 1 新共享组件 + 2 页面改造 + 1 渲染测试；3 份核心文档；1 个证据 runner；6 行证据合同（含 Go/DB/移动端 render/双构建/回归/文档静态）
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/models/models.go`
- `backend/bindmsg/bindmsg.go`
- `backend/handlers/repair_service.go`
- `backend/database/db.go`
- `backend/database/migrations/20261218001_repair_service_adjust_type_3622.up.sql`
- `backend/database/migrations/20261218001_repair_service_adjust_type_3622.down.sql`
- `backend/database/db_artifacts_3622_test.go`
- `backend/handlers/repair_service_adjust_3622_test.go`
- `backend/handlers/repair_service_test.go`
- `backend/handlers/repair_service_receive_2116_test.go`
- `backend/handlers/bind_labels_3028_test.go`
- `backend/handlers/bind_migration_2881_test.go`
- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`
- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`
- `scripts/verify-3622.sh`

文档：

- `docs/cases/repair-service.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

证据产物：

- `docs/evidence/3622/plan.md`
- `docs/evidence/3622/R1-backend-adjust.txt`
- `docs/evidence/3622/R2-migration-schema.txt`
- `docs/evidence/3622/R3-mobile-adjust-render.txt`
- `docs/evidence/3622/R4-mobile-build-regression.txt`
- `docs/evidence/3622/R5-backend-build-regression.txt`
- `docs/evidence/3622/R6-docs-contract.txt`
- `docs/evidence/3622/evidence.json`
- `docs/evidence/3622/pre-ready-3622.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

