## Accepted Plan (Rev 1)

Issue: #3677 — [Bug][PC] 维修管理服务单列表「已付」未计入优惠码抵扣：全额优惠已支付订单显示 ¥0.00
Checks-Index: v1

Tags: bug, code:go, code:js, frontend, ui, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,size:S,code:go,frontend,ui" --files "backend/handlers/repair_service_admin_2129.go,backend/handlers/repair_service.go,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> `WARN:CHECK_UNKNOWN_TAG size:S` / `frontend` 为流程/规模/宽泛标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、API 路径、迁移、前端诊断等由本文只读核对与 R1–R5 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`、`npm`、`vitest`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md` §7.15.2c/§7.15.3、`docs/spec/ui/ui.md` §3.25/§3.29、`docs/cases/repair-service.md`（RS-12/RS-API-5）、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`。现状冲突：`docs/spec/api/api.md` §7.15.2c/§7.15.3 未定义 `paid_cents`/`made_cents` 是否含优惠折扣，也未列出 `cash_paid_cents`/`coupon_discount_cents`；`docs/spec/ui/ui.md` §3.25/§3.29 未定义优惠抵扣时列表与详情的「已付」拆分展示；`docs/cases/repair-service.md` RS-12/RS-API-5 只写 `made_cents` 未含优惠口径。Issue 正文无 `## Core Update` / `## 核心修改`，按 `[Core Update Required]` 处理：先修订核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`）与 `docs/cases/repair-service.md`，再实现代码；`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 无需新增条目（H5/weapp 共用同一 `.jsx`，无新增可接受差异）；`README.md` 无相关描述；`docs/spec/features.md` 无相关章节。

## 0. 现状与根因（只读核对，baseline `origin/develop` `6bd782e168`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | PC 服务单列表聚合已付只做 `SUM(amount) WHERE status='paid'`，未计入 `coupon_discount`；优惠码全额抵扣（`method=waived, amount=0, coupon_discount=全额`）时 `paid_cents=0` | `backend/handlers/repair_service_admin_2129.go:100-128,153` | Issue 直接现象：16337E/8360B4/CF8295/4A4100 全额优惠已支付，列表「已付」显示 ¥0.00 |
| F2 | 详情接口 `payments.made_cents` 只累加 `r.Amount`（`status='paid'`），未包含 `r.CouponDiscount`；`pending_shortfall_cents` 只按循环内 `status=pending && method=shortfall` 累加 | `backend/handlers/repair_service.go:808-855` | 详情与列表口径同一缺陷；优惠码抵扣 `records[].coupon_discount_cents` 已返回（#2120）但汇总未用 |
| F3 | 列表行只返回 `quote_total_cents/paid_cents/shortfall_cents`，无现金/优惠拆分子字段；详情 `payments` 只有 `made_cents/pending_shortfall_cents/refund_cents/records[]` | `backend/handlers/repair_service_admin_2129.go:144-157`；`backend/handlers/repair_service.go:850-855`；`docs/spec/api/api.md:5156,5181-5186` | 前端无法在列表/详情区分「实付现金」与「优惠抵扣」 |
| F4 | PC 列表「已付」列直接 `yuan(paid_cents)`；PC 详情支付汇总只显示 `已付 ${yuan(payments.made_cents)}` | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:414,525-531` | 全额优惠时显示 ¥0.00，无法看出已结清及抵扣金额 |
| F5 | 移动端服务单详情已单独渲染 `优惠码抵扣 −¥X`（从 `records[].coupon_discount_cents` 汇总），但「已付合计」显示 `payments.made_cents`；若把 `made_cents` 改为现金+优惠则与负号行重复，需要拆成「实付现金 / 优惠码抵扣 / 已付合计」 additive 展示 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:619-649` | 统一后端口径后必须同步调整移动端详情展示 |
| F6 | 支付记录形态（以 Issue 表及生产数据为准）：全额优惠 `status=paid, method=waived, amount=0, coupon_discount=原价`；部分优惠 `amount=折后现金, coupon_discount=折扣`；补缴：dispatch 创建 `pending, method=shortfall, amount=差额`，补缴支付成功后该 pending 记录 `status=closed`，同时 prepay 新建一条 `status=paid, type=payment, order_type=repair, amount=差额` 记录 | `backend/handlers/repair_service.go:1951-1965`；`backend/handlers/wechatpay_prepay.go:302-311,511-545`；`backend/handlers/wechatpay_callback.go:372-381` | 补缴已支付必须计入 `amount+coupon_discount`（新 paid 记录），closed 的 pending 记录不计入已付但若补缴未付则 `shortfall_cents` 必须保留 pending 金额 |
| F7 | 结算（dispatch）现金口径与展示口径不同：`prepaid_cents = SUM(amount) paid`（现金），`actual = 实际应付 − SUM(coupon_discount) paid`；#2096 回归测试锁定该语义 | `backend/handlers/repair_service.go:1859-1873,1879-1925,1949-1989`；`backend/handlers/repair_service_test.go:804-851` | 本单不改变结算退款/补缴计算，仅修正展示/汇总口径；Decision Lock D3 明确锁定 |
| F8 | 既有测试：`TestRepairService_PaymentsSummary` 断言无优惠场景 `made_cents=1000`、`pending_shortfall_cents=12000`；列表测试 `TestListMerchantRepairServices2129` 不校验金额字段；无任何测试覆盖 waived/优惠码/补缴 paid 的列表/详情金额 | `backend/handlers/repair_service_test.go:607-654`；`backend/handlers/repair_service_receive_2116_test.go:442-485` | 新口径测试不翻转无优惠既有断言（`amount==amount+coupon`），新增 `repair_service_paid_coupon_3677_test.go` 覆盖全额/部分/补缴/未支付与待补缴 |
| F9 | 前端 H5/weapp 共用 `RepairServiceDetail.jsx`；PC 端已有 esbuild + headless Chromium 渲染证据脚本模式（`scripts/verify-3673-pc.mjs` / `verify-3656-ui.mjs`） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:619-649`；`scripts/verify-3673-pc.mjs:1-220`；`scripts/verify-3656-ui.mjs:1-120` | R2 用 vitest jsdom `render(` 驱动移动端详情；R3 用 Chromium 驱动 PC 列表与详情 Modal |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 全额优惠抵扣已支付订单不能显示「已付 ¥0.00」；方案 A/B 任选并统一列表与详情口径，至少能看出已结清及抵扣金额 | 采用 **方案 A + 显式拆分字段（同时满足 B 的区分展示）**：列表 `paid_cents` 与详情 `made_cents` 统一改为 `Σ(amount + coupon_discount) WHERE order_type='repair' AND type='payment' AND status='paid'`；两接口同时新增 `cash_paid_cents=Σ(amount)` 与 `coupon_discount_cents=Σ(coupon_discount)`。PC 列表「已付」显示合计（全额优惠 ¥1550.00 不再为 ¥0.00），`coupon_discount_cents>0` 时附行显示「优惠抵扣 ¥X」；PC 详情支付汇总显示 `已付 ¥X（实付现金 ¥Y ｜ 优惠抵扣 ¥Z）`；移动端详情显示「实付现金 / 优惠码抵扣 / 已付合计」三行（无优惠时保持仅「已付合计」）。列表与详情共用同一后端聚合 helper，杜绝口径分叉 |
| 2. 同步核对详情 `payments.made_cents`、`shortfall_cents`、结算展示与 PC 列表口径一致；补缴已支付部分正确计入 | 详情 `payments.made_cents` 与列表 `paid_cents` 同源（helper 输出）；详情 `pending_shortfall_cents` 与列表 `shortfall_cents` 同源（同为 `order_type='repair' AND type='payment' AND status='pending' AND method='shortfall'` 的 `SUM(amount)`，字段名保持既有，不重命名）；补缴已支付：新 `status='paid'` 记录（amount=差额）计入已付合计/现金，`closed` 的 pending 记录不计入；PC 详情 Modal 支付汇总与移动端详情支付汇总均改为同一展示口径；Dispatch 现金结算数学保持不变（D3） |
| 3. 补测试：waived/优惠码全额抵扣 paid、部分抵扣 paid、补缴 paid、未支付/待补缴订单的列表与详情断言 | 新增 `backend/handlers/repair_service_paid_coupon_3677_test.go`：构造 5 类服务单（全额 waived、部分优惠、补缴已支付、未支付、待补缴）并直接以真实列表/详情端点断言 `paid_cents/cash_paid_cents/coupon_discount_cents/shortfall_cents` 与 `made_cents/cash_paid_cents/coupon_discount_cents/pending_shortfall_cents` 及列表-详情 shortfall 相等；负例断言「仅 SUM(amount)」在 waived/部分优惠上不等于新口径；移动端新增 `repair-service-paid-coupon-3677.test.jsx` 渲染断言；PC 新增 `scripts/verify-3677-pc.mjs` Chromium DOM 断言列表+详情 |

## Core Update（[Core Update Required]，先文档后代码）

1. `docs/spec/api/api.md` §7.15.2c `GET /api/admin/repair-services`：
   - 返回行字段由 `{..., paid_cents, shortfall_cents, ...}` 更新为 `{..., paid_cents, cash_paid_cents, coupon_discount_cents, shortfall_cents, ...}`；
   - 定义统一聚合谓词：`paid_cents = Σ(amount + coupon_discount)`、`cash_paid_cents = Σ(amount)`、`coupon_discount_cents = Σ(coupon_discount)` 均取 `order_type='repair' AND type='payment' AND status='paid'`；`shortfall_cents = Σ(amount)` 取 `order_type='repair' AND type='payment' AND status='pending' AND method='shortfall'`；
   - 明确全额优惠 waived（amount=0, coupon_discount=原价）`paid_cents=原价`（非 0）、补缴已支付记录计入已付、未支付订单三者为 0。
2. `docs/spec/api/api.md` §7.15.3 维修服务单详情（`GET /api/user/repair-services/:id`）：
   - `payments` 明确为 `{made_cents, cash_paid_cents, coupon_discount_cents, pending_shortfall_cents, refund_cents, records[]}`；`made_cents` 与列表 `paid_cents` 同口径（现金+优惠抵扣，已付记录、含补缴已支付）；`cash_paid_cents`/`coupon_discount_cents` 拆分子项；`pending_shortfall_cents` 与列表 `shortfall_cents` 同源同值；`records[]` 仍逐笔返回 `amount_cents`/`coupon_discount_cents`/`status`/`method`；
   - 注明 `POST /api/repair-services/:id/dispatch` 的结算现金数学不变（`prepaid_cents` 仍为已付现金合计，`actual_cents` 仍扣减优惠抵扣），展示汇总与结算现金口径分离。
3. `docs/spec/ui/ui.md` §3.29 维修管理「维修工单 / 服务单」Tab：
   - 服务单列表「已付」列展示 `paid_cents` 合计；当 `coupon_discount_cents > 0` 时附行显示「优惠抵扣 ¥X」；详情 Modal「支付汇总」展示 `已付 ¥X`，优惠 >0 时附「（实付现金 ¥Y ｜ 优惠抵扣 ¥Z）」，并保留已退/待补缴；
   - §3.25 移动端维修服务详情「费用明细」：优惠 >0 时展示「实付现金 / 优惠码抵扣 / 已付合计」三行（`made_cents` 含优惠），无优惠时保留「已付合计」单行；同一 `.jsx` H5/weapp 共用。
4. `docs/cases/repair-service.md` RS-12 详情/PC 列表 + RS-API-5：
   - 费用明细「已付合计」= 实付现金 + 优惠码抵扣，全额优惠已支付不得显示 ¥0.00；PC 服务单列表「已付」同口径并展示优惠抵扣金额；PC 详情支付汇总与移动端详情一致；
   - RS-API-5 字段更新为 `payments{made_cents, cash_paid_cents, coupon_discount_cents, pending_shortfall_cents, refund_cents, records[]}`，并记录 PC 列表 `GET /api/admin/repair-services` 行的 `paid_cents/cash_paid_cents/coupon_discount_cents/shortfall_cents` 同源定义与补缴已支付计入规则。

## 被翻转的既有断言（语义变更）

| 文件:行（baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/repair_service_test.go:644` | `TestRepairService_PaymentsSummary` 无优惠单断言 `made_cents=1000` | 保持 `made_cents=1000`（coupon=0 时 cash+coupon == amount），另新增 `cash_paid_cents=1000`、`coupon_discount_cents=0` 断言 | 无优惠场景新口径与旧值一致，不翻转既有断言；仅增加新字段断言 |
| `backend/handlers/repair_service_test.go:645` | 补缴断言 `pending_shortfall_cents=12000` | 保持 `pending_shortfall_cents=12000`（同源助手），新增列表 `shortfall_cents=12000` 等价断言由 R1 覆盖 | shortfall 语义未变，仅统一聚合来源 |
| `backend/handlers/repair_service_admin_2129.go` 既有列表测试（`repair_service_receive_2116_test.go:442-485`、`repair_visibility_3656_test.go` 等） | 只校验字段子集，未断言 `paid_cents` 数值 | 保持既有断言通过；新增字段不改变原有字段名/类型；R1 定向回归验证 | 新增字段为向后兼容增量；无既有断言需翻转 |
| `frontend-mobile/src/pages/RepairServiceDetail.jsx:619-649` | 优惠 >0 时渲染 `优惠码抵扣 −¥X` + `已付合计 yuan(made_cents)`（旧 `made_cents` 仅现金） | 优惠 >0 时渲染 `实付现金 ¥cash` + `优惠码抵扣 ¥coupon` + `已付合计 yuan(made_cents)`（新 `made_cents` = 现金+优惠）；无优惠时保持仅 `已付合计` 行 | 新口径 `made_cents` 含优惠，若保留负号行会视觉重复扣减；既有无优惠页面测试（`repair-service-detail-3657/3661`、`adjust-3622`、`adjust-split-3662`、`complete-photo-3673`）仍应通过（其 fixtures `made_cents` 无 coupon） |
| `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:414,528` | 列表「已付」仅显示 `¥paid_cents`；详情只显示 `已付 ¥made_cents` | 列表优惠 >0 时附「优惠抵扣 ¥X」；详情优惠 >0 时显示 `已付 ¥made_cents（实付现金 ¥cash ｜ 优惠抵扣 ¥coupon）`；无优惠保持原样 | 新字段驱动展示；旧 fixtures（`verify-3656-ui.mjs`/`verify-3673-pc.mjs` 不提供新字段）保持 `¥paid_cents`/`已付 ¥made_cents` 不变，避免回归 |

## 1. 实现设计（实现前锁定）

### 1.1 后端统一聚合 helper（`backend/handlers/repair_service.go`）

新增共享定义（同包可见，列表与详情唯一口径）：

```go
type repairPaymentTotals struct {
    PaidCents           int64
    CashPaidCents       int64
    CouponDiscountCents int64
    ShortfallCents      int64
}

// loadRepairPaymentTotals 按 order_id 批量聚合维修服务支付口径（#3677）。
// paid = Σ(amount + coupon_discount) WHERE order_type='repair' AND type='payment' AND status='paid'
// shortfall = Σ(amount) WHERE order_type='repair' AND type='payment' AND status='pending' AND method='shortfall'
func loadRepairPaymentTotals(db *gorm.DB, orderIDs []string) (map[string]repairPaymentTotals, error)
```

- 空 `orderIDs` 返回空 map + nil error（不发起 SQL）。
- 已付聚合：单条 SQL `Select("order_id, COALESCE(SUM(amount),0) AS cash_paid, COALESCE(SUM(coupon_discount),0) AS coupon_discount").Where("order_id IN ? AND order_type = ? AND type = ? AND status = ?", orderIDs, "repair", "payment", "paid").Group("order_id").Scan(&rows)`，检查 `.Error` 返回错误（不静默吞错）；`PaidCents = CashPaidCents + CouponDiscountCents`（Go 侧求和，避免 SQL 重复表达式漂移）。
- 待补缴聚合：单条 SQL 同结构，WHERE `status='pending' AND method='shortfall'`，别名 `shortfall`，记入 `ShortfallCents`。
- 所有 order_id 即使无记录也会在调用侧以零值 map 默认取到 0。

### 1.2 列表接口（`backend/handlers/repair_service_admin_2129.go::ListMerchantRepairServices`）

- 删除现有 `paid`/`short` 两次查询与 `paidByOrder`/`shortfallByOrder` 两个 map（`:100-128`）。
- `orderIDs` 非空时调用 `totals, err := loadRepairPaymentTotals(db, orderIDs)`；`err != nil` 时 `log.Printf` + `c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})` 并 return（不返回半截全 0 列表）。
- 行响应新增字段并保持既有字段名：
  ```go
  "paid_cents":            totals[rr.ID].PaidCents,
  "cash_paid_cents":       totals[rr.ID].CashPaidCents,
  "coupon_discount_cents": totals[rr.ID].CouponDiscountCents,
  "shortfall_cents":       totals[rr.ID].ShortfallCents,
  ```
- 其余字段（quote_total_cents、授权、分页、排序、时间过滤）不变；新增所需 import 仅 `log`/`gorm` 视 helper 放置位置（不得删除既有 import）。

### 1.3 详情接口（`backend/handlers/repair_service.go::RepairServiceHandler.Get`）

- `recs` 查询保留（用于 `records[]` 明细，含 pending/closed/refund 展示）。
- 删除循环内的 `madeCents` / `pendingShortfall` 累加（`:822,831-836`）；保留 `items` 构造与 `payIDs`/refund 逻辑。
- 调用 `totals, err := loadRepairPaymentTotals(db, []string{rr.ID})`；错误时 `log.Printf` + `c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})` 并 return；取 `t := totals[rr.ID]`。
- `data["payments"]` 响应：
  ```go
  "made_cents":              t.PaidCents,
  "cash_paid_cents":         t.CashPaidCents,
  "coupon_discount_cents":   t.CouponDiscountCents,
  "pending_shortfall_cents": t.ShortfallCents,
  "refund_cents":            refundCents,
  "records":                 items,
  ```
- `records[]` 的 `amount_cents`/`coupon_discount_cents`/`status`/`method` 结构保持不变（#2120 契约）。
- `Dispatch`（`:1819-2035`）不修改：`prepaid_cents` 仍为已付现金（`SUM(amount)`），`actual_cents` 仍为 `repairServiceActualCents − SUM(coupon_discount)`，退款/补缴计算与 #2096 语义保持；本单仅展示汇总口径统一。

### 1.4 PC 维修管理（`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`）

- 文件内新增纯 helper：
  ```js
  function paymentBreakdown(payments) {
    const made = Number(payments?.made_cents || 0)
    const coupon = Number(payments?.coupon_discount_cents || 0)
    const cash = payments?.cash_paid_cents != null
      ? Number(payments.cash_paid_cents)
      : Math.max(0, made - coupon)
    return { made, coupon, cash }
  }
  ```
- 列表 `adminColumns` 的「已付」列改为 `render: (v, r) => (...)`：
  - 主值仍 `yuan(v)`；
  - `const coupon = Number(r.coupon_discount_cents || 0)`；当 `coupon > 0` 时在主值下方渲染小号灰字 `优惠抵扣 {yuan(coupon)}`（如 waived 行显示 `¥1550.00` + `优惠抵扣 ¥1550.00`；部分优惠 `¥200.00` + `优惠抵扣 ¥8.00`）；`coupon === 0` 时保持仅 `yuan(v)`（旧行/无优惠行不回归）。
  - `v` 为 `paid_cents` 合计（后端已含 coupon）；`shortfall_cents` 待补缴列保持 `v > 0 ? yuan(v) : '-'`。
- 详情 Modal 支付汇总 `payments` 分支：用 `paymentBreakdown(payments)`：
  - 基础 `已付 ${yuan(b.made)}`；
  - `b.coupon > 0` 时追加 `（实付现金 ${yuan(b.cash)} ｜ 优惠抵扣 ${yuan(b.coupon)}）`；
  - 保留 `已退` 与 `待补缴` 片段及顺序；
  - `b.coupon === 0` 时字符串与既有完全一致（`已付 ¥250.00`）。

### 1.5 移动端服务单详情（`frontend-mobile/src/pages/RepairServiceDetail.jsx`）

- `detail.payments` 汇总改为读取后端新字段（带兼容 fallback，保证既有 fixtures 不破）：
  ```js
  const p = detail.payments
  const couponTotal = p.coupon_discount_cents != null
    ? Number(p.coupon_discount_cents || 0)
    : (p.records || []).filter(r => r.status === 'paid')
        .reduce((acc, r) => acc + Number(r.coupon_discount_cents || 0), 0)
  const cashPaid = p.cash_paid_cents != null
    ? Number(p.cash_paid_cents || 0)
    : Math.max(0, Number(p.made_cents || 0) - (p.coupon_discount_cents != null ? couponTotal : 0))
  ```
- 渲染（`:619-649` 区域）：
  - `couponTotal > 0` 时依次三行：
    - `实付现金` + `{yuan(cashPaid)}`
    - `优惠码抵扣` + `{yuan(couponTotal)}`（绿色）
    - `已付合计`（加粗）+ `{yuan(p.made_cents)}`（`made_cents` 含优惠，全额 waived 显示 ¥1550.00）
  - `couponTotal === 0` 时只渲染既有 `已付合计` 单行 `{yuan(p.made_cents)}`（保持既有页面结构/测试）。
  - `已退款`（`p.refund_cents > 0`）与 `待补缴`（`p.pending_shortfall_cents > 0`）行保持；`records` 仍用于明细。
- 仅使用既有 Taro `View/Text` 组件，不新增原生 HTML 标签；不修改 `去补缴` 入口与员工/顾客门控。

### 1.6 测试与证据

- 新增 `backend/handlers/repair_service_paid_coupon_3677_test.go`：
  - 使用 `setupRepairServiceFixture(t)`（`testfixtures` 统一句柄，无自建连接/DDL/TRUNCATE）；注册 `f.router.GET("/admin/repair-services", ListMerchantRepairServices)`（路由已用同包 handler 即可，注意 `ListMerchantRepairServices` 不依赖额外中间件即可在 test router 工作，actor 构造 merchant 上下文 `testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: uuid.NewString(), Role: "STAFF"}`；详情用 `f.customerSub` customer actor）。
  - 构造 5 个 `repair_requests`（`Type:"service"`、独立 `RepairCode`、`QuoteRepairCents` 对应价格、`TenantID: f.tenantID`，`Omit("site_id")` 同既有测试）并插入 `OrderPaymentRecord`（`OrderType:"repair"`, `Type:"payment"`）：
    1. **waived_full**（维修编码 `S377A`，quote=155000）：1 条 `Status:"paid", Method:waived, Amount:0, CouponDiscount:155000`。列表断言 `paid_cents=155000`、`cash_paid_cents=0`、`coupon_discount_cents=155000`、`shortfall_cents=0`；详情断言 `made_cents=155000`、`cash_paid_cents=0`、`coupon_discount_cents=155000`、`pending_shortfall_cents=0`。
    2. **partial**（`S377B`，quote=20000）：1 条 `Status:"paid", Method:jsapi, Amount:19200, CouponDiscount:800`。列表 `paid_cents=20000`、`cash_paid_cents=19200`、`coupon_discount_cents=800`；详情 `made_cents=20000`、`cash_paid_cents=19200`、`coupon_discount_cents=800`。
    3. **supplement_paid**（`S377C`，quote=2）：1 条 waived `Amount:0, CouponDiscount:2, Status:paid, Method:waived` + 1 条 `Status:"closed", Method:shortfall, Amount:4999`（原 pending 补缴关闭）+ 1 条 `Status:"paid", Method:jsapi, Amount:4999, CouponDiscount:0`（补缴已支付）。列表 `paid_cents=5001`、`cash_paid_cents=4999`、`coupon_discount_cents=2`、`shortfall_cents=0`；详情 `made_cents=5001`、`cash_paid_cents=4999`、`coupon_discount_cents=2`、`pending_shortfall_cents=0`。
    4. **pending_shortfall**（`S377D`，quote=155000）：waived `Amount:0, CouponDiscount:155000, Status:paid` + `Status:"pending", Method:shortfall, Amount:30000`。列表 `paid_cents=155000`、`shortfall_cents=30000`；详情 `made_cents=155000`、`pending_shortfall_cents=30000`；断言列表 `shortfall_cents == detail.pending_shortfall_cents`。
    5. **unpaid**（`S377E`，quote=20000）：`Status:"pending", Method:jsapi, Amount:20000`（未支付 pending 记录）。列表 `paid_cents=0`、`cash_paid_cents=0`、`coupon_discount_cents=0`、`shortfall_cents=0`；详情 `made_cents=0`、`cash_paid_cents=0`、`coupon_discount_cents=0`、`pending_shortfall_cents=0`。
  - 测试通过真实 HTTP 路由调用 `GET /api/admin/repair-services?scope=all&page=1&page_size=50`（merchant actor）与 `GET /api/user/repair-services/:id`（customer actor），解析 JSON 按 `repair_code` 查找行；以 `t.Logf("TOKEN=%d", ...)` 输出全部 R1 tokens，并对每个值 `require`/`assert`（负例：同一断言集合下若仅 `SUM(amount)` 则 waived paid=0、partial paid=19200、supplement paid=4999 均不满足期望，故 `NEGATIVE_AMOUNT_ONLY_REJECTED=1` 仅在筛选条件含 `coupon_discount` 时成立；可另显式断言 `paid_cents != cash_paid_cents` 对 waived/partial 成立）。
  - 不改既有测试断言；`TestRepairService_PaymentsSummary`（无优惠）与 `TestRepairService_CouponDispatchDeduction_2096`（dispatch 现金口径）必须在 R1 回归中通过。
- 新增 `frontend-mobile/scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx`（vitest + jsdom + `@testing-library/react`，真实 `render(` + `waitFor` + `screen`，`process.stdout.write` 输出 token；stub `fetch` 返回 `buildDetail` fixture）：
  - 用例 1（waived full）：`payments={made_cents:155000, cash_paid_cents:0, coupon_discount_cents:155000, pending_shortfall_cents:0, refund_cents:0, records:[{status:'paid', amount_cents:0, coupon_discount_cents:155000}]}` → 断言 DOM 出现「实付现金」与 `¥0.00`、「优惠码抵扣」与 `¥1550.00`、「已付合计」与 `¥1550.00`；断言页面不存在「已付合计」紧邻 `¥0.00`（对比旧缺陷）；输出 `DETAIL_WAIVED_CASH_ROW=1`/`DETAIL_WAIVED_COUPON_ROW=1`/`DETAIL_WAIVED_TOTAL_ROW=1`/`NEGATIVE_WAIVED_NOT_ZERO=1`。
  - 用例 2（partial）：`made=20000, cash=19200, coupon=800` → 断言三行文案与数值；输出 `DETAIL_PARTIAL_ROWS=1`。
  - 用例 3（supplement paid）：`made=5001, cash=4999, coupon=2` → 断言 `已付合计 ¥50.01`、`实付现金 ¥49.99`、`优惠码抵扣 ¥0.02`；输出 `DETAIL_SUPPLEMENT_ROWS=1`。
  - 用例 4（pending shortfall）：`made=155000, cash=0, coupon=155000, pending_shortfall_cents=30000` → 断言「待补缴」「¥300.00」可见；输出 `DETAIL_PENDING_SHORTFALL_VISIBLE=1`。
  - 兼容用例（不破坏既有）：fixtures 只有 `made_cents:25000, pending_shortfall_cents:0, refund_cents:0, records:[]` → 渲染 `已付合计 ¥250.00` 且无 `实付现金`/`优惠码抵扣` 行（既有 3657/3661 测试语义不变）。
  - 可证伪负例：若实现回退为仅显示 `made_cents` 旧值（waived 场景 `made_cents=0`），用例 1 的 `¥1550.00`/`实付现金` 断言失败；测试内可内联 `NaiveOldPayments` 断言旧渲染不满足新断言并输出 `NEGATIVE_OLD_ZERO_RENDER_REJECTED=1`。
- 新增 `scripts/verify-3677-pc.mjs`（复用 `scripts/verify-3673-pc.mjs` 的 esbuild 打包 `MerchantRepairList.jsx` + headless Chromium `--dump-dom`/页面探针；Node 22；Chromium 缺失返回 exit 2 判 FAIL 不 SKIP）：
  - localStorage 商户管理员权限态；`window.fetch` stub `GET /api/admin/repair-services` 返回 5 行（与后端测试同数据：`S377A` paid=155000 cash=0 coupon=155000 shortfall=0；`S377B` paid=20000 cash=19200 coupon=800；`S377C` paid=5001 cash=4999 coupon=2；`S377D` paid=155000 cash=0 coupon=155000 shortfall=30000；`S377L` legacy paid=25000 不含 `cash_paid_cents`/`coupon_discount_cents`）；详情 stub `GET /api/user/repair-services/:id`（id=S377D）返回 `payments:{made_cents:155000, cash_paid_cents:0, coupon_discount_cents:155000, pending_shortfall_cents:30000, refund_cents:0, records:[...]}`；
  - 点击「服务单」Tab → 查各行文本：`S377A` 行含 `¥1550.00` 与 `优惠抵扣 ¥1550.00` 且不含旧缺陷 `已付 ¥0.00`；`S377B` 行含 `¥200.00` 与 `优惠抵扣 ¥8.00`；`S377C` 行含 `¥50.01` 与 `优惠抵扣 ¥0.02`；`S377D` 行含 `待补缴` 与 `¥300.00`；`S377L` 行含 `¥250.00` 且不含 `优惠抵扣`；
  - 点击 `S377D` 行「详情」→ Modal 支付汇总含 `已付 ¥1550.00`、`实付现金 ¥0.00`、`优惠抵扣 ¥1550.00`、`待补缴 ¥300.00`；输出 `PC_LIST_WAIVED_TOTAL_VISIBLE=1`、`PC_LIST_WAIVED_COUPON_VISIBLE=1`、`PC_LIST_PARTIAL_VISIBLE=1`、`PC_LIST_SUPPLEMENT_VISIBLE=1`、`PC_LIST_PENDING_SHORTFALL_VISIBLE=1`、`PC_DETAIL_SUMMARY_VISIBLE=1`、`PC_LEGACY_ROW_OK=1`、`PC_RENDER_FATAL=0`；失败任一断言 exit 1。
- 新增 `scripts/verify-3677.sh`（结构复用 `scripts/verify-3673.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3677`；末行 `verify_lib_finish 3677`；`verify_lib_dirty` 排除 `docs/evidence/3677` 与 `tmp`；支持 `r1`..`r5`、`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3677/R*.txt`；基础设施缺失 exit 2 不得 PASS；测试 PG 默认 `POSTGRES_HOST=127.0.0.1`/`POSTGRES_PORT=15433`/`POSTGRES_USER=tuneloop_user`/`POSTGRES_PASSWORD=trust`）：
  - `r1`：`cd backend && go build ./...`（token `BACKEND_BUILD_EXIT`）+ `go test ./handlers -run 'TestRepairPaidCoupon3677|TestListMerchantRepairServices2129|TestRepairService_PaymentsSummary|TestRepairService_CouponDispatchDeduction_2096|TestRepairService_ShortfallPrepay' -v -count=1` 收集/校验 R1 token 写 `docs/evidence/3677/R1-backend-paid-aggregation.txt`；负例：仅 SUM(amount) 回归时 token 反向即 FAIL。
  - `r2`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx` 收集/校验 R2 token 写 `docs/evidence/3677/R2-mobile-detail-payment-render.txt`。
  - `r3`：Node 22 `node scripts/verify-3677-pc.mjs` 收集/校验 R3 token + 输出 JSON 写 `docs/evidence/3677/R3-pc-list-detail-payment-render.txt`。
  - `r4`：Node 22：移动端 `eslint --no-ignore -f json src/pages/RepairServiceDetail.jsx`（`no-undef` 计数）、定向 vitest 回归（新 3677 + `repair-service-detail-3657` + `repair-service-detail-3661` + `repair-service-adjust-3622` + `repair-service-adjust-split-3662` + `repair-service-complete-photo-3673` + `repair-visibility-3656`）、fresh `npm run build:h5`、fresh `npm run build:weapp`、wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数必须 0；PC 端 `eslint --no-ignore -f json src/pages/admin/repair/MerchantRepairList.jsx`（`no-undef` 计数）+ fresh `npm run build`；写 `docs/evidence/3677/R4-regression-builds.txt`。
  - `r5`：文档静态断言（`grep -q`/`! grep`）：`docs/spec/api/api.md` §7.15.2c 含 `cash_paid_cents`/`coupon_discount_cents` 与 `paid_cents` 定义、§7.15.3 含 `made_cents`/`cash_paid_cents`/`coupon_discount_cents`/`pending_shortfall_cents` 与 `shortfall_cents` 同源；`docs/spec/ui/ui.md` §3.29/§3.25 含列表明细展示「优惠抵扣」「实付现金」；`docs/cases/repair-service.md` RS-12/RS-API-5 含优惠抵扣已付合计与补缴已支付口径；写 `docs/evidence/3677/R5-docs-sync.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3677/plan.md`（与本计划评论一致）、`docs/evidence/3677/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`）与 `docs/evidence/3677/pre-ready-3677.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端统一聚合：列表 `paid_cents`/详情 `made_cents` 计入 `coupon_discount`，新增 `cash_paid_cents`/`coupon_discount_cents`，列表 `shortfall_cents` 与详情 `pending_shortfall_cents` 同源；全额 waived、部分优惠、补缴已支付、未支付/待补缴全部符合期望；既有无优惠/结算现金语义回归通过 | `backend/handlers/repair_service_admin_2129.go`、`backend/handlers/repair_service.go`、`backend/handlers/repair_service_paid_coupon_3677_test.go` | `bash scripts/verify-3677.sh r1`（`cd backend && go build ./...` + handlers 定向 `-run` 测试） | 5 类服务单 fixture：`S377A` 全额 waived、`S377B` 部分优惠、`S377C` 补缴已支付、`S377D` 待补缴、`S377E` 未支付；merchant actor 查列表，customer actor 查详情 | Go 后端（PostgreSQL 测试库） | 列表/详情对应 token：`WAIVED_FULL_PAID=155000` `WAIVED_FULL_CASH=0` `WAIVED_FULL_COUPON=155000` `WAIVED_FULL_DETAIL_MADE=155000` `PARTIAL_PAID=20000` `PARTIAL_CASH=19200` `PARTIAL_COUPON=800` `PARTIAL_DETAIL_MADE=20000` `SUPPLEMENT_PAID=5001` `SUPPLEMENT_CASH=4999` `SUPPLEMENT_COUPON=2` `SUPPLEMENT_DETAIL_MADE=5001` `PENDING_SHORTFALL_LIST=30000` `PENDING_SHORTFALL_DETAIL=30000` `UNPAID_PAID=0` `LIST_DETAIL_SHORTFALL_EQUAL=1` `NEGATIVE_AMOUNT_ONLY_REJECTED=1`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` | `bash scripts/verify-3677.sh r1` → `docs/evidence/3677/R1-backend-paid-aggregation.txt` |
| R2 移动端详情 H5/weapp 共用：优惠 >0 时 `费用明细` 显示「实付现金 / 优惠码抵扣 / 已付合计」，全额 waived 的已付合计为 ¥1550.00 而非 ¥0.00；部分优惠/补缴已支付/待补缴正确；无优惠旧 fixture 仅显示已付合计 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx` | `bash scripts/verify-3677.sh r2`（vitest jsdom 真实 `render(` + `waitFor` + `screen` 渲染 `RepairServiceDetail`，stub fetch） | 4 个 coupon 场景 fixture（waived/partial/supplement/pending_shortfall）+ 1 个 legacy fixture；顾客/员工 token 取既有 `makeToken()` | 移动端 H5 + weapp 共享 `.jsx`（jsdom 渲染；同一组件供两端） | waived：DOM 含「实付现金」¥0.00、「优惠码抵扣」¥1550.00、「已付合计」¥1550.00 且无 `已付合计 ¥0.00`；partial：¥192.00/¥8.00/¥200.00；supplement：¥49.99/¥0.02/¥50.01；pending：含「待补缴」¥300.00；legacy：仅 `已付合计 ¥250.00` 无 `实付现金`/`优惠码抵扣`；`DETAIL_RENDER_TEST_EXIT=0` `DETAIL_WAIVED_CASH_ROW=1` `DETAIL_WAIVED_COUPON_ROW=1` `DETAIL_WAIVED_TOTAL_ROW=1` `DETAIL_PARTIAL_ROWS=1` `DETAIL_SUPPLEMENT_ROWS=1` `DETAIL_PENDING_SHORTFALL_VISIBLE=1` `NEGATIVE_WAIVED_NOT_ZERO=1` | `bash scripts/verify-3677.sh r2` → `docs/evidence/3677/R2-mobile-detail-payment-render.txt` |
| R3 PC 维修管理服务单列表「已付」显示含优惠合计并附「优惠抵扣 ¥X」（全额 waived 非 ¥0.00），详情 Modal 支付汇总区分实付现金/优惠抵扣并显示待补缴；旧无优惠行保持原样；真实 Chromium DOM 断言 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3677-pc.mjs` | `bash scripts/verify-3677.sh r3`（Node 22 esbuild 打包真实 `MerchantRepairList.jsx` + headless Chromium 打开列表与详情 Modal） | 商户管理员权限态；列表 5 行（S377A/S377B/S377C/S377D/S377L）；详情 S377D payments made=155000 cash=0 coupon=155000 pending_shortfall=30000 | PC 浏览器（Chromium DOM 渲染） | 列表 S377A 含 `¥1550.00`+`优惠抵扣 ¥1550.00` 且不含 `已付 ¥0.00`；S377B 含 `¥200.00`+`优惠抵扣 ¥8.00`；S377C 含 `¥50.01`+`优惠抵扣 ¥0.02`；S377D 含 `待补缴`+`¥300.00`；S377L 含 `¥250.00` 且无 `优惠抵扣`；详情 Modal 含 `已付 ¥1550.00`、`实付现金 ¥0.00`、`优惠抵扣 ¥1550.00`、`待补缴 ¥300.00`；`PC_RENDER_EXIT=0` `PC_LIST_WAIVED_TOTAL_VISIBLE=1` `PC_LIST_WAIVED_COUPON_VISIBLE=1` `PC_LIST_PARTIAL_VISIBLE=1` `PC_LIST_SUPPLEMENT_VISIBLE=1` `PC_LIST_PENDING_SHORTFALL_VISIBLE=1` `PC_DETAIL_SUMMARY_VISIBLE=1` `PC_LEGACY_ROW_OK=1` `PC_RENDER_FATAL=0` | `bash scripts/verify-3677.sh r3` → `docs/evidence/3677/R3-pc-list-detail-payment-render.txt` |
| R4 回归与双端构建：移动端 ESLint（变更源文件 `no-undef=0`）+ 定向 vitest 回归（新 3677 + 3657/3661/3622/3662/3673/3656）+ fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针；PC ESLint + fresh `build` | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx` | `bash scripts/verify-3677.sh r4`（Node 22：移动端/PC eslint JSON 统计 `no-undef`；移动端定向 vitest；`npm run build:h5`、`npm run build:weapp`、`npm run build`；wxml grep 计数） | fix commit 后干净工作树；Node 22；frontend-mobile/frontend-pc 依赖可用 | mobile H5 + weapp + PC 构建产物 | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0`；负例：任一非 0、`no-undef>0`、wxml 非 `base.wxml` 含原生 HTML 标签即 FAIL | `bash scripts/verify-3677.sh r4` → `docs/evidence/3677/R4-regression-builds.txt` |
| R5 核心文档同步（先文档后代码）：`docs/spec/api/api.md` §7.15.2c/§7.15.3 定义已付含优惠及新增字段/同源 shortfall/补缴已支付；`docs/spec/ui/ui.md` §3.29/§3.25 定义列表与详情优惠抵扣拆分展示；`docs/cases/repair-service.md` RS-12/RS-API-5 同步 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md` | `bash scripts/verify-3677.sh r5`（`grep -q`/`! grep` 静态契约断言） | fix commit 后文档工作树 | 文档（仓库文本） | api.md §7.15.2c 含 `paid_cents`/`cash_paid_cents`/`coupon_discount_cents`/`shortfall_cents` 与 `amount + coupon_discount` 口径；§7.15.3 含 `made_cents`/`cash_paid_cents`/`coupon_discount_cents`/`pending_shortfall_cents` 与结算现金口径说明；ui.md §3.29/§3.25 含「优惠抵扣」「实付现金」「已付合计」；repair-service.md RS-12/RS-API-5 含优惠抵扣/补缴已支付/列表详情同源；`DOCS_CHECK_EXIT=0` | `bash scripts/verify-3677.sh r5` → `docs/evidence/3677/R5-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | 后端 `go build ./...` + 定向 handler 测试真实 DB 查询/汇总断言 + 可证伪负例 |
| R2 | render | 移动端 vitest jsdom 真实 `render(` + `waitFor` + `screen` 断言支付汇总 DOM + 负例 |
| R3 | render | PC Chromium 真实渲染 `MerchantRepairList` 列表与详情 Modal DOM + 负例（Chromium 缺失判 FAIL） |
| R4 | command+render | 定向 vitest `render(` 回归 + 移动端/PC ESLint + 双端 fresh 构建 + wxml 原生 HTML 探针 |
| R5 | command | 文档静态契约断言（API/UI/案例同步） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 5 类 `repair_requests`（service）与 `OrderPaymentRecord`：`S377A` waived 全额 `amount=0 coupon=155000 status=paid method=waived`；`S377B` 部分 `amount=19200 coupon=800 status=paid`；`S377C` waived 2 分 + closed pending shortfall 4999 + paid 补缴 4999；`S377D` waived 155000 + pending shortfall 30000；`S377E` pending payment 20000；merchant/customer actor | `GET /api/admin/repair-services`（`ListMerchantRepairServices`）与 `GET /api/user/repair-services/:id`（`RepairServiceHandler.Get`）；runner `bash scripts/verify-3677.sh r1` | `docs/evidence/3677/R1-backend-paid-aggregation.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `WAIVED_FULL_PAID=155000` `WAIVED_FULL_CASH=0` `WAIVED_FULL_COUPON=155000` `WAIVED_FULL_DETAIL_MADE=155000` `PARTIAL_PAID=20000` `PARTIAL_CASH=19200` `PARTIAL_COUPON=800` `PARTIAL_DETAIL_MADE=20000` `SUPPLEMENT_PAID=5001` `SUPPLEMENT_CASH=4999` `SUPPLEMENT_COUPON=2` `SUPPLEMENT_DETAIL_MADE=5001` `PENDING_SHORTFALL_LIST=30000` `PENDING_SHORTFALL_DETAIL=30000` `UNPAID_PAID=0` `LIST_DETAIL_SHORTFALL_EQUAL=1` `NEGATIVE_AMOUNT_ONLY_REJECTED=1` | 仍只 `SUM(amount)`：waived `paid_cents=0`、partial `paid_cents=19200`、supplement `paid_cents=4999`、detail `made_cents=0`/`19200`/`4999`；列表 `shortfall_cents` 与详情 `pending_shortfall_cents` 不相等；补缴 paid 未计入；未支付/待补缴被误算；编译/测试非 0 |
| R2 | `RepairServiceDetail` 5 组 detail fixture（waived full/partial/supplement paid/pending shortfall/legacy 无 coupon）；顾客 token `makeToken()`；`window.fetch` stub 返回 detail；Naive 旧渲染负例 | `render(` `RepairServiceDetail`（`MemoryRouter /repair-service-detail?order_id=...`）；runner `bash scripts/verify-3677.sh r2` | `docs/evidence/3677/R2-mobile-detail-payment-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_RENDER_TEST_EXIT=0` `DETAIL_WAIVED_CASH_ROW=1` `DETAIL_WAIVED_COUPON_ROW=1` `DETAIL_WAIVED_TOTAL_ROW=1` `DETAIL_PARTIAL_ROWS=1` `DETAIL_SUPPLEMENT_ROWS=1` `DETAIL_PENDING_SHORTFALL_VISIBLE=1` `NEGATIVE_WAIVED_NOT_ZERO=1` | waived 仍只显示 `已付合计 ¥0.00`；缺「实付现金」或「优惠码抵扣」行；partial/supplement 金额错；pending shortfall 不显示；legacy fixture 多渲染实付现金行；Naive 旧渲染放过；vitest 非 0 |
| R3 | 商户管理员 localStorage 权限态；`GET /api/admin/repair-services` 5 行含新字段与 legacy 无新字段行；详情 `GET /api/user/repair-services/:id`（id=S377D）payments made=155000 cash=0 coupon=155000 pending=30000 | 真实 `MerchantRepairList`（esbuild 打包在 Chromium 中打开 `/repair/requests?tab=service` → 断言列表行 → 点 S377D「详情」Modal）；runner `bash scripts/verify-3677.sh r3` | `docs/evidence/3677/R3-pc-list-detail-payment-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_RENDER_EXIT=0` `PC_LIST_WAIVED_TOTAL_VISIBLE=1` `PC_LIST_WAIVED_COUPON_VISIBLE=1` `PC_LIST_PARTIAL_VISIBLE=1` `PC_LIST_SUPPLEMENT_VISIBLE=1` `PC_LIST_PENDING_SHORTFALL_VISIBLE=1` `PC_DETAIL_SUMMARY_VISIBLE=1` `PC_LEGACY_ROW_OK=1` `PC_RENDER_FATAL=0` | S377A 行仍显示 `¥0.00` 或不显示 `优惠抵扣 ¥1550.00`；partial/supplement 行金额或抵扣错；S377D 不显示待补缴；S377L legacy 行错误显示优惠抵扣或崩溃；详情 Modal 缺实付现金/优惠抵扣/已付合计/待补缴；Chromium 缺失当 SKIP；任一 token 不符 |
| R4 | fix commit 后干净工作树；Node 22；变更源文件（移动端 1 + PC 1）；定向回归 7 个移动端测试；fresh `dist-h5`/`dist-weapp`/`frontend-pc/dist` | `bash scripts/verify-3677.sh r4`（Node 22 ESLint JSON + 定向 vitest `render(` 回归 + `npm run build:h5` + `npm run build:weapp` + `npm run build` + wxml 探针） | `docs/evidence/3677/R4-regression-builds.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 任一 ESLint/vitest/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke`/全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 |
| R5 | fix commit 后文档文本；`docs/spec/api/api.md` §7.15.2c/§7.15.3、`docs/spec/ui/ui.md` §3.29/§3.25、`docs/cases/repair-service.md` RS-12/RS-API-5 | `bash scripts/verify-3677.sh r5`（grep 静态契约断言） | `docs/evidence/3677/R5-docs-sync.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_LIST_PAID_FIELDS=1` `DOC_API_DETAIL_PAYMENTS_FIELDS=1` `DOC_UI_PAID_BREAKDOWN=1` `DOC_CASE_RS12_COUPON=1` `DOCS_CHECK_EXIT=0` | api.md 缺 `cash_paid_cents`/`coupon_discount_cents` 或 `made_cents=cash+coupon` 口径；ui.md 缺优惠抵扣/实付现金展示；repair-service.md 缺 RS-12/RS-API-5 同源与补缴已支付说明；任一 token 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3677`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 19 个 token；R2 8 个 token；R3 9 个 token；R4 9 个 token；R5 5 个 token）。
- ID set：R1 tokens = `BACKEND_BUILD_EXIT`、`BACKEND_TESTS_EXIT`、`WAIVED_FULL_PAID`、`WAIVED_FULL_CASH`、`WAIVED_FULL_COUPON`、`WAIVED_FULL_DETAIL_MADE`、`PARTIAL_PAID`、`PARTIAL_CASH`、`PARTIAL_COUPON`、`PARTIAL_DETAIL_MADE`、`SUPPLEMENT_PAID`、`SUPPLEMENT_CASH`、`SUPPLEMENT_COUPON`、`SUPPLEMENT_DETAIL_MADE`、`PENDING_SHORTFALL_LIST`、`PENDING_SHORTFALL_DETAIL`、`UNPAID_PAID`、`LIST_DETAIL_SHORTFALL_EQUAL`、`NEGATIVE_AMOUNT_ONLY_REJECTED`；R2 tokens = `DETAIL_RENDER_TEST_EXIT`、`DETAIL_WAIVED_CASH_ROW`、`DETAIL_WAIVED_COUPON_ROW`、`DETAIL_WAIVED_TOTAL_ROW`、`DETAIL_PARTIAL_ROWS`、`DETAIL_SUPPLEMENT_ROWS`、`DETAIL_PENDING_SHORTFALL_VISIBLE`、`NEGATIVE_WAIVED_NOT_ZERO`；R3 tokens = `PC_RENDER_EXIT`、`PC_LIST_WAIVED_TOTAL_VISIBLE`、`PC_LIST_WAIVED_COUPON_VISIBLE`、`PC_LIST_PARTIAL_VISIBLE`、`PC_LIST_SUPPLEMENT_VISIBLE`、`PC_LIST_PENDING_SHORTFALL_VISIBLE`、`PC_DETAIL_SUMMARY_VISIBLE`、`PC_LEGACY_ROW_OK`、`PC_RENDER_FATAL`；R4 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`、`PC_ESLINT_EXIT`、`PC_ESLINT_UNDEF`、`PC_BUILD_EXIT`；R5 tokens = `DOC_API_LIST_PAID_FIELDS`、`DOC_API_DETAIL_PAYMENTS_FIELDS`、`DOC_UI_PAID_BREAKDOWN`、`DOC_CASE_RS12_COUPON`、`DOCS_CHECK_EXIT`。
- language：用户/接口中文文案逐字断言「已付」「待补缴」「实付现金」「优惠码抵扣」「已付合计」「优惠抵扣」「维修服务详情」；金额格式 `¥1550.00`/`¥0.00`/`¥200.00`/`¥8.00`/`¥50.01`/`¥49.99`/`¥0.02`/`¥300.00`/`¥250.00`。
- derived values：后端 `paid_cents == cash_paid_cents + coupon_discount_cents`；`made_cents == 列表 paid_cents`；`pending_shortfall_cents == 列表 shortfall_cents`；R1 token 数值精确等于 fixture 推演；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`PC_RENDER_FATAL=0`。
- title/section order：R2 移动端优惠场景行顺序 `实付现金 → 优惠码抵扣 → 已付合计`；R3 PC 详情汇总含 `已付` + `（实付现金 … ｜ 优惠抵扣 …）` + `待补缴`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3677` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3677.sh r1` | `docs/evidence/3677/R1-backend-paid-aggregation.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `WAIVED_FULL_PAID=155000` `WAIVED_FULL_CASH=0` `WAIVED_FULL_COUPON=155000` `WAIVED_FULL_DETAIL_MADE=155000` `PARTIAL_PAID=20000` `PARTIAL_CASH=19200` `PARTIAL_COUPON=800` `PARTIAL_DETAIL_MADE=20000` `SUPPLEMENT_PAID=5001` `SUPPLEMENT_CASH=4999` `SUPPLEMENT_COUPON=2` `SUPPLEMENT_DETAIL_MADE=5001` `PENDING_SHORTFALL_LIST=30000` `PENDING_SHORTFALL_DETAIL=30000` `UNPAID_PAID=0` `LIST_DETAIL_SHORTFALL_EQUAL=1` `NEGATIVE_AMOUNT_ONLY_REJECTED=1` | 同左 | 仅 SUM(amount) 回归：waived/partial/supplement paid 值与预期不符、detail made 缺口、列表/详情 shortfall 不相等、补缴已支付未计入、未支付/待补缴误算、编译/测试非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3677.sh r2` | `docs/evidence/3677/R2-mobile-detail-payment-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_RENDER_TEST_EXIT=0` `DETAIL_WAIVED_CASH_ROW=1` `DETAIL_WAIVED_COUPON_ROW=1` `DETAIL_WAIVED_TOTAL_ROW=1` `DETAIL_PARTIAL_ROWS=1` `DETAIL_SUPPLEMENT_ROWS=1` `DETAIL_PENDING_SHORTFALL_VISIBLE=1` `NEGATIVE_WAIVED_NOT_ZERO=1` | 同左 | waived 显示 `已付合计 ¥0.00` 或缺失实付现金/优惠码抵扣行；partial/supplement 金额错；pending shortfall 不显示；legacy fixture 多渲染实付现金行；Naive 旧渲染负例不红；vitest 非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3677.sh r3` | `docs/evidence/3677/R3-pc-list-detail-payment-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_RENDER_EXIT=0` `PC_LIST_WAIVED_TOTAL_VISIBLE=1` `PC_LIST_WAIVED_COUPON_VISIBLE=1` `PC_LIST_PARTIAL_VISIBLE=1` `PC_LIST_SUPPLEMENT_VISIBLE=1` `PC_LIST_PENDING_SHORTFALL_VISIBLE=1` `PC_DETAIL_SUMMARY_VISIBLE=1` `PC_LEGACY_ROW_OK=1` `PC_RENDER_FATAL=0` | 同左 | 列表全额 waived 行仍显示 `¥0.00` 或缺 `优惠抵扣 ¥1550.00`；partial/supplement 金额/抵扣错；S377D 不显示待补缴；legacy 行错误显示优惠抵扣或崩溃；详情 Modal 缺汇总字段；Chromium 缺失当 SKIP；任一 token 不符 | dev |
| R4 | `bash scripts/verify-3677.sh r4` | `docs/evidence/3677/R4-regression-builds.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 同左 | 任一 ESLint/vitest/构建非 0；`no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke`/全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 | dev |
| R5 | `bash scripts/verify-3677.sh r5` | `docs/evidence/3677/R5-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_LIST_PAID_FIELDS=1` `DOC_API_DETAIL_PAYMENTS_FIELDS=1` `DOC_UI_PAID_BREAKDOWN=1` `DOC_CASE_RS12_COUPON=1` `DOCS_CHECK_EXIT=0` | 同左 | api.md 缺新字段或 `amount + coupon_discount`/同源 shortfall 口径；ui.md 缺优惠抵扣与实付现金展示；repair-service.md 缺 RS-12/RS-API-5 优惠与补缴已支付说明；任一 token 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3677/R1-backend-paid-aggregation.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3677/R2-mobile-detail-payment-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3677/R3-pc-list-detail-payment-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3677/R4-regression-builds.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3677/R5-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| PC 服务单列表全额优惠已支付显示「已付 ¥0.00」 | 支付记录 `amount=0, coupon_discount=原价, status=paid, method=waived` | 列表聚合只做 `SUM(amount)` 未加 `coupon_discount` | 既有列表测试只校验姓名/权限/分页，未断言金额 | 详情 `payments.made_cents` 同样只累加 `Amount`；移动端与 PC 汇总消费该字段 | 后端共享聚合 helper（`repair_service.go`）+ 列表/详情 handler | R1 新增 waived/partial/supplement/unpaid/pending 断言；回退为 SUM(amount) 则 R1 token 反向 | 列表/详情共用 `loadRepairPaymentTotals`，新增支付汇总字段变更须改同一 helper 并补对应 token |
| 详情 `payments.made_cents` 全额优惠显示 0 | 详情聚合循环 `if r.Status=="paid" { madeCents += int64(r.Amount) }` | 未使用 `r.CouponDiscount`；`pending_shortfall` 与列表谓词分散 | 既有 `TestRepairService_PaymentsSummary` 无优惠 fixture | PC 列表 `paid_cents` 同源缺陷；补缴 paid 记录计入 | 后端 `Get` 改用共享 helper；前端展示读取拆分字段 | R1 断言 `WAIVED_FULL_DETAIL_MADE=155000`/`PARTIAL_DETAIL_MADE=20000`；R2 断言移动端 DOM | 汇总口径唯一来源 helper；API 文档明确公式与字段 |
| 列表「待补缴」与详情 `pending_shortfall_cents` 可能漂移 | 两处各自手写 pending/shortfall 查询与循环 | 查询谓词与 `type='payment'` 过滤分散 | 无跨接口一致性断言 | 列表 `shortfall_cents`/详情 `pending_shortfall_cents`/移动端待补缴卡 | 后端共享 helper 同时输出 `ShortfallCents` | R1 `PENDING_SHORTFALL_LIST=30000` 与 `PENDING_SHORTFALL_DETAIL=30000` 且 `LIST_DETAIL_SHORTFALL_EQUAL=1` | helper 为唯一谓词；新增字段需同时经 list/detail 测试 |
| 补缴已支付未计入已付合计 | dispatch 生成 pending shortfall，补缴回调关闭旧 pending 并新建 paid 记录 | 若汇总只看 `method=shortfall` 记录（已 closed）或只计初始 waived，将漏计补缴现金 | 既有补缴测试只测 prepay 金额，不测 list/detail 汇总 | `S377C` 补缴记录、`paid` 新记录 | 后端 helper 按 `status='paid'` 累加全部 payment 记录（含补缴 paid） | R1 `SUPPLEMENT_PAID=5001` `SUPPLEMENT_CASH=4999` `SUPPLEMENT_COUPON=2` `SUPPLEMENT_DETAIL_MADE=5001` | fixture 同时含 closed pending + paid 补缴，防止误把 closed 计入或漏计 paid |
| PC 列表仍显示旧值无法看出抵扣金额 | 后端 API 旧字段无 `coupon_discount_cents`，前端直接 `yuan(paid_cents)` | 前端未区分合计与优惠抵扣 | 既有 PC 渲染脚本仅用无优惠 fixture（paid=25000） | PC 详情、移动端详情汇总行 | 前端 PC/Mobile 展示读取新增拆分字段并兼容旧 fixture | R3 断言列表 S377A 行含 `¥1550.00`+`优惠抵扣 ¥1550.00` 且不含 `已付 ¥0.00`；R2 移动端三行 | G0 用含优惠 fixture 渲染真实组件；legacy fixture 另断言不回归 |
| 移动端详情若直接把 `made_cents` 改为现金+优惠会与 `优惠码抵扣 −¥X` 重复扣减 | 旧 UI 显示负号优惠行 + `made_cents` | 后端口径变更与前端展示口径未联动 | 既有移动端详情测试 fixture coupon=0 | PC 详情/列表展示 | 前端优惠 >0 时改为 additive 三行（实付现金 / 优惠码抵扣 / 已付合计） | R2 断言三行与金额，且无优惠 fixture 仍仅「已付合计」 | Decision Lock D2 锁定展示口径；R2 兼容用例守护旧页面 |
| 结算（dispatch）现金口径被误改导致退款/补缴回归 | 修改 `prepaid_cents`/`actual_cents` 使其含优惠 | 展示口径与现金结算口径混用 | 既有 #2096 测试只锁定 `actual_cents` 扣优惠 | dispatch 退款/补缴/`settleNote` | 不改 Dispatch；helper 仅用于列表/详情展示汇总 | R1 定向回归包含 `TestRepairService_CouponDispatchDeduction_2096` 且 `BACKEND_TESTS_EXIT=0` | Decision Lock D3 明确结算现金不变；Out of Scope 排除 Dispatch 修改 |
| 新口径未来被另一处手写查询绕过 | 新接口/新列表照抄 `SUM(amount)` | 缺少共享 helper | 无 helper 复用规则/负例 | 所有维修服务支付汇总读取点 | 后端将聚合抽为同包 helper 并在列表/详情复用 | R1 负例 tokens 证明 `paid != cash`；R4 编译/回归通过 | 计划/文档写明 helper 为唯一来源；审计检查新查询是否复用 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3677 正文与 Owner 2026-12-21 预生产数据表（16337E/8360B4/CF8295/FB5B31/4A4100；`order_payment_records` 形态 `status=paid, method=waived, amount=0, coupon_discount=全额`；FB5B31 后续补缴 4999 已支付）；② 后端列表实现 = `backend/handlers/repair_service_admin_2129.go:100-157`（当前 `SUM(amount)`）、路由 = `backend/main.go:494`（`GET /api/admin/repair-services`）；③ 详情实现 = `backend/handlers/repair_service.go:808-855`（`made_cents` 仅 `Amount`；`records[].coupon_discount_cents` 已有），路由 = `backend/main.go:856`（`GET /api/user/repair-services/:id`）；④ 结算现金语义 = `backend/handlers/repair_service.go:1859-1873`（`prepaid=SUM(amount)`、`actual=actual−Σcoupon`）与回归 `backend/handlers/repair_service_test.go:804-851`；⑤ 补缴记录形态 = `backend/handlers/repair_service.go:1949-1965`（pending method=shortfall）+ `backend/handlers/wechatpay_callback.go:372-381`（paid 回调关闭 pending）+ `backend/handlers/wechatpay_prepay.go:302-311,511-545`（新建 paid 补缴记录/waived）；⑥ 前端消费 = `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:414,525-531`、`frontend-mobile/src/pages/RepairServiceDetail.jsx:619-649`；⑦ 文档 = `docs/spec/api/api.md:5151-5186`、`docs/spec/ui/ui.md:3618-3640,4418-4439`、`docs/cases/repair-service.md:250-285`；⑧ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`，PC 渲染模式 = `scripts/verify-3673-pc.mjs`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- backend/handlers/repair_service_admin_2129.go backend/handlers/repair_service.go frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx`；`git grep -n 'paid_cents\|made_cents\|shortfall_cents\|coupon_discount' origin/develop -- backend/handlers/repair_service_admin_2129.go backend/handlers/repair_service.go frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx`；若同区域已被他人改动或与基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/api/api.md` §7.15.2c/§7.15.3 缺优惠口径与拆分字段（本单 R5 补）；`docs/spec/ui/ui.md` §3.29/§3.25 缺列表与详情优惠抵扣展示定义（本单补）；`docs/cases/repair-service.md` RS-12/RS-API-5 缺优惠抵扣已付合计与补缴已支付口径（本单补）；`docs/spec/features.md` 未覆盖该细节，无需改；`docs/cases/h5-weapp-differences.md` 无新增差异（同一 `.jsx` 供 H5/weapp）。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/admin/repair-services` | `backend/main.go:494`；`ListMerchantRepairServices` | PC 服务单列表；paid 聚合含优惠并返回拆分字段 |
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`RepairServiceHandler.Get` | 服务单详情；`payments.made_cents`/拆分字段/待补缴与列表同源 |
| `POST /api/pay/prepay` | `backend/main.go:813`；`PrepayOrder` | 参照：waived/补缴 paid 记录创建（本单不改，测试 fixture 对照记录形态） |
| `POST /api/repair-services/:id/dispatch` | `backend/main.go` 注册（`repairServiceHandler.Dispatch`） | 参照：#2096 结算现金口径回归（本单不改） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3677/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`/`npm`/`vitest`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行真实微信原生渲染；R2 真实 `render(`/`waitFor`/`screen` 验证共享 JSX DOM 与数值，R4 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；R3 headless Chromium 渲染真实 PC 组件；真实真机/H5 浏览器与预生产复测归 accept 后人工验收清单（部署侧项，不在本单运行）。
- **数据初始化/执行顺序**：先更新核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`）与 `docs/cases/repair-service.md` → 后端新增 `loadRepairPaymentTotals` helper 并改造 `ListMerchantRepairServices` / `RepairServiceHandler.Get` → 新增 `repair_service_paid_coupon_3677_test.go` → 改 PC `MerchantRepairList.jsx` 与移动端 `RepairServiceDetail.jsx` → 新增移动端 page-smoke 测试与 PC 渲染脚本 → `scripts/verify-3677.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3677.sh all` 生成 R1–R5 产物 → 生成 `docs/evidence/3677/plan.md` / `evidence.json` / `pre-ready-3677.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 已付口径采用方案 A + 显式拆分：`paid_cents`（列表）与 `made_cents`（详情）= `Σ(amount + coupon_discount)`（`status='paid'`），新增 `cash_paid_cents`/`coupon_discount_cents`；列表 `shortfall_cents` 与详情 `pending_shortfall_cents` 同源 `status='pending' AND method='shortfall'` 的 `SUM(amount)`；不重命名既有字段 | Architect（依据 Issue 期望 1/2、方案 A/B 合并需求与后向兼容） | 已锁定：R1 19 个 token 全精确值；R2/R3 展示断言 | 若需改字段名/公式 → 回 Architect 更新计划，不得在 /work 改期望值 |
| D2 前端展示口径：PC 列表「已付」显示合计，优惠 >0 附「优惠抵扣 ¥X」；PC 详情汇总 `已付 ¥X（实付现金 ¥Y ｜ 优惠抵扣 ¥Z）`；移动端详情优惠 >0 展示 additive 三行（实付现金/优惠码抵扣/已付合计），无优惠保留单行；旧无新字段 fixture 兼容 | Architect（依据 Issue 期望 1「至少能看出已结清及抵扣金额」与期望 2「结算展示与 PC 列表口径一致」） | 已锁定：R2 8 个 token、R3 9 个 token 全 1/0 期望值 | 无 |
| D3 结算现金口径不动：`Dispatch` 的 `prepaid_cents` 保持 `SUM(amount)` 已付现金、`actual_cents` 保持扣减 `coupon_discount`，退款/补缴计算与 #2096 语义不变；本单仅修改列表/详情展示汇总 | Architect（依据 #2096 回归测试与现金结算守恒） | 已锁定：R1 回归包含 `TestRepairService_CouponDispatchDeduction_2096` 且 `BACKEND_BUILD_EXIT=0`/`BACKEND_TESTS_EXIT=0` | 若发现结算需改 → 回 Architect 另立计划，不混入展示修复 |
| D4 后端统一聚合 helper `loadRepairPaymentTotals` 为列表/详情唯一口径来源，error 显式返回 50000（不静默吞错）；`records[]` 逐笔结构不变；无迁移/无新表/无新端点 | Architect（依据 AGENTS 红线与两次查询口径漂移根因） | 已锁定：R1 列表-详情 shortfall 相等及负例；R4 构建通过 | 无 |
| D5 核心文档先行修订（`[Core Update Required]`）：`docs/spec/api/api.md` §7.15.2c/§7.15.3、`docs/spec/ui/ui.md` §3.29/§3.25、`docs/cases/repair-service.md` RS-12/RS-API-5；先文档后代码 | Architect（依据 AGENTS `## Core Documents` 与 #3673 先例：Issue body 无 `## Core Update` 但按 `[Core Update Required]` 处理） | 已锁定：R5 5 个文档 token 全为 1 | 无 |
| D6 语义变更与既有断言：无优惠场景 `made_cents` 期望保持（cash==amount），新增字段断言由 R1 覆盖；如发现既有测试因新增字段/展示变更失败，仅修正与新契约冲突的旧断言并在 Work Summary 列出（不得放宽校验） | Architect（依据 AGENTS「语义变更：必须翻转旧断言」与上述「被翻转的既有断言」表） | 已锁定：R1/R4 定向回归与构建通过 | 出现计划未列翻转 → `root_cause: plan_gap` 升级 |
| D7 标签/检查模块与证据运行方式：`WARN:CHECK_UNKNOWN_TAG size:S`/`frontend` 登记为规模/宽泛标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；R1–R5 各自单行命令 `bash scripts/verify-3677.sh rN`，重命令经 `heavy-run.sh --scope host` 持锁；Chromium 缺失 R3 判 FAIL 不得 SKIP；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不修改 `Dispatch` 结算现金计算（`prepaid_cents`/`actual_cents`/退款/补缴/`settleNote`）与 `repair_service_test.go:804-851` 的 #2096 语义；不改 `repairServicePaymentAmount`、`repairServiceActualCents`。
- 不修改支付创建/回调/补缴链路（`wechatpay_prepay.go`、`wechatpay_callback.go`、`repair_service.go` 中 dispatch 创建 pending shortfall、补缴关闭逻辑）；不新增支付方式或改变 `OrderPaymentRecord` 模型/迁移。
- 不修改 `repair_requests` / `order_payment_records` 表结构、模型或迁移；无数据库迁移。
- 不新增/修改 API 路由或端点（仅扩展既有 `GET /api/admin/repair-services` 与 `GET /api/user/repair-services/:id` 响应字段）；不修改其他维修接口（quote/adjust/complete/dispatch/prepay）。
- 不修改移动端 `MyRepairs.jsx`（仅消费列表接口的 `pending_shortfall_cents`，本单列表仅增字段不改字段名）、`TechRepairSections.jsx`、`Payment.jsx`；不修改 PC 其他页面、`repairAccess.js`。
- 不改 `docs/cases/h5-weapp-differences.md`（H5/weapp 共用同一 `RepairServiceDetail.jsx`，无新增可接受差异）；不改 `docs/topics/iam/iam.md`（symlink）；不改 `docs/spec/features.md`（无相关章节）；不改 `README.md`。
- 不运行全量 `npm run smoke` / 全量后端测试作为行级证据（全量回归由批次 gate 承担）；不执行预生产部署、真机/H5 人工复测（accept 后人工验收清单另行）；不修改与 #3677 无关的既有页面/测试。

### Workload

- Size: S
- Basis: 后端 2 文件（共享聚合 helper + Get）+ 1 个新后端测试；PC 1 文件 + 1 个 Chromium 渲染脚本；移动端 1 文件 + 1 个 page-smoke 渲染测试；1 个证据 runner（5 行合同）+ 5 个证据产物 + 3 份文档同步 + plan/evidence/pre-ready 文件；无迁移、无新增端点、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/repair_service.go`
- `backend/handlers/repair_service_admin_2129.go`
- `backend/handlers/repair_service_paid_coupon_3677_test.go`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx`
- `scripts/verify-3677-pc.mjs`
- `scripts/verify-3677.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`

证据产物：

- `docs/evidence/3677/plan.md`
- `docs/evidence/3677/R1-backend-paid-aggregation.txt`
- `docs/evidence/3677/R2-mobile-detail-payment-render.txt`
- `docs/evidence/3677/R3-pc-list-detail-payment-render.txt`
- `docs/evidence/3677/R4-regression-builds.txt`
- `docs/evidence/3677/R5-docs-sync.txt`
- `docs/evidence/3677/evidence.json`
- `docs/evidence/3677/pre-ready-3677.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

