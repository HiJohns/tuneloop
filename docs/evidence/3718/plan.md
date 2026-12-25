## Accepted Plan (Rev 2)

Issue: #3718 — [Follow-up of #3677][Enhancement][PC] 维修服务详情初始报价缺少合计，加价后却有新总价，展示口径不统一
Checks-Index: v1

Tags: enhancement, code:js, ui, doc, size:S

## Rev 2 修订（plan_stale 处置 — #3727，Architect 2026-12-24）

Rev 1（baseline `3fb435d0e`）之后，`origin/develop` 已合并 #3727（merge `1cb59639d`、fix tip `6919e8e50`），同区域术语与地址展示发生变化；Rev 2 保持 #3718 口径目标不变，仅按下列差异对齐（baseline 更新为 `origin/develop` `e629fdafa`，`VERSION=1.0.145`）：

1. 物流费分项标签统一沿用 #3727 的 `物流费/上门费预估`（不再使用/恢复旧标签 `物流费预估`）；移动端/PC 详情、测试与文档同步均用新术语。
2. 新增四个合计标签 `报价合计（不含物流费）` / `报价合计（含物流费）` / `新总价（不含物流费）` / `加价后合计（含物流费）` 与 PC 列表列头 `报价合计（含物流费）` 保持不变；历史 `新修理费总价` / 拆分 `加价后工时费` / `加价后物料费` 保持。
3. PC `MerchantRepairList` 详情 Modal 保留 #3727 新增的 `上门/发回地址` 行（`service_address` 非空时渲染）与 `物流费/上门费预估` 标签；移动端保留 `上门/发回地址`、`物流费/上门费校正` 等 #3727 标签与地址展示。
4. R4 移动端定向回归清单补入 `scripts/page-smoke/repair-service-3727.test.jsx`；D7 补充 #3727 既有断言（`repair-service-3727.test.jsx:266` 拒绝旧 `物流费预估`、`verify-3727-pc.mjs:293` 同口径）不得翻转；本计划新增文本不含旧子串 `物流费预估`。
5. Files / Evidence Contract / 端点 / 后端范围不变。

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,size:S,code:js,ui,doc" --files "frontend-pc/src/utils/repairAccess.js,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,frontend-pc/tests/repairQuoteTotals-3718.test.mjs,frontend-mobile/src/utils/repairService.js,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-quote-total-3718.test.jsx,scripts/verify-3718-pc.mjs,scripts/verify-3718.sh,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/cases/repair-service.md,docs/evidence/3718/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `WARN:CHECK_UNKNOWN_TAG size:S` 登记于 Decision Lock D6（流程/宽泛标签）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、API 路径、前端诊断、呈现契约等由本文只读核对与 R1–R5 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`、`npm`、`vitest`、`make`、全量 pre-ready、未创建 worktree；渲染/构建证据由 `/work` 在 heavy 结点生成。

> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md` §3.25（维修服务页组）与 §3.29（PC 维修管理服务单列表/详情）、`docs/spec/api/api.md` §7.15.2c/§7.15.3、`docs/cases/repair-service.md` RS-12（维修单详情）与 RS-06/RS-08（加价/结算口径）、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`、`README.md`。现状：三份核心文档均未定义初始报价「不含物流费 / 含物流费」两个合计口径，也未定义加价后「新总价（不含物流费）/ 加价后合计（含物流费）」展示；`docs/spec/api/api.md` §7.15.2c 只列 `quote_total_cents` 字段未说明公式，§7.15.3 未说明客户端展示的派生合计。Issue 正文无 `## Core Update` / `## 核心修改`，按既有先例（#3673/#3677/#3724）以 `[Core Update Required]` 处理：先修订核心文档（`docs/spec/ui/ui.md`、`docs/spec/api/api.md`）与 `docs/cases/repair-service.md`，再实现代码；`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 无需新增条目（H5/weapp 共用同一 `RepairServiceDetail.jsx`，PC 与移动端是不同端但各自按本文统一口径展示，不构成可接受差异）；`README.md` / `docs/spec/features.md` 无相关冲突。

## 0. 现状与根因（只读核对，baseline `origin/develop` `e629fdafa`（含 #3727 merge `1cb59639d`）/ `VERSION=1.0.145`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | PC 服务单详情 Modal 只展示「报价修理费」「物流费/上门费预估」「加价后修理费」「到此为止修理费」（另有 #3727 的 `上门/发回地址` 行），缺「物料费」与初始报价合计；详情数据 `repair` 已返回 `quote_material_cents`、`adjust_labor_cents`、`adjust_material_cents`、`adjusted_quote_cents` | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:500-506`；`backend/handlers/repair_service.go:751-930`（`data["repair"] = rr`，模型 JSON 字段见 `backend/models/models.go:710-717`） | Issue 现象：16337E 初始只显示 ¥500.00 / ¥50.00，看不到 ¥1000.00 物料费与合计 |
| F2 | PC 服务单列表列头为「报价合计」，值为 `quote_total_cents = quote_repair_cents + quote_material_cents + quote_logistics_cents`（含物流费） | `backend/handlers/repair_service_admin_2129.go:132-145`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:424`；`frontend-pc/src/utils/repairAccess.js:150-166` | 与加价记录的「新总价」不含物流费直接并列时出现 1550 vs 1700 的口径混淆 |
| F3 | 移动端详情「费用明细」只逐项展示修理费/物料费/`物流费/上门费预估`，没有「报价合计」；加价后仅展示拆分字段或「加价后修理费」，不展示加价后整体合计 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:583-620,815-846` | H5/weapp 共用 `.jsx`；`quoteTotal` 仅用于支付按钮（`RepairServiceDetail.jsx:515,732-762`） |
| F4 | `adjusted_quote_cents` 语义随记录类型不同：拆分记录 = `adjust_labor_cents + adjust_material_cents`（已含新物料费）；历史/旧 payload = 旧「新修理费总价」，结算时仍需再加原 `quote_material_cents` | `backend/handlers/repair_service.go:166-197,122-145`；`docs/cases/repair-service.md:186-193`；`docs/spec/api/api.md:5278,5337` | 详情展示的「新总价（不含物流费）」必须按记录类型分别推导：拆分= `adjusted_quote_cents`；历史= `adjusted_quote_cents + quote_material_cents` |
| F5 | 加价补差口径本身已统一（拆分 = 新总价 −（原修理费 + 原物料费）；历史 = 新修理费总价 − 原修理费），本次不改计算，只统一展示口径 | `frontend-mobile/src/utils/repairService.js:1-24`；`backend/handlers/repair_service.go:118-145` | 不触碰加价、补差、结算、支付逻辑 |
| F6 | 既有测试未对初始报价合计/含物流费标签断言；`repair-service-adjust-split-3662.test.jsx` 断言拆分出现「新总价」、历史出现「新修理费总价」且不出现「加价后工时费/加价后物料费」；#3727 `repair-service-3727.test.jsx:266` 断言详情文本不含旧标签 `物流费预估`、`verify-3727-pc.mjs:293` 断言 PC Modal 含 `物流费/上门费预估` 且不含旧标签；PC 测试 `repairAccess-3656.test.mjs` 仅断言 `sumRepairServiceQuoteCents` 与源码接线 | `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx:153-190`；`frontend-mobile/scripts/page-smoke/repair-service-3727.test.jsx:266`；`scripts/verify-3727-pc.mjs:293`；`frontend-pc/tests/repairAccess-3656.test.mjs:180-190` | 新标签保留既有子串「新总价」「新修理费总价」，不与 #3727 断言冲突（新增文本不含 `物流费预估`），不改既有测试期望；新增 16337E 数值回归 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 初始报价同时展示 修理费 / 物料费 / 物流费/上门费预估 及明确的报价合计 | PC 详情 Modal 与移动端详情「费用明细」统一展示 3 个分项 + 两个合计行：`报价合计（不含物流费）` = `quote_repair_cents + quote_material_cents`（空值按 0），`报价合计（含物流费）` = 前者 + `quote_logistics_cents`（空值按 0）。16337E 数值：修理费 ¥500.00 / 物料费 ¥1000.00 / 物流费/上门费预估 ¥50.00 / 报价合计（不含物流费）¥1500.00 / 报价合计（含物流费）¥1550.00。PC 详情同时补上缺失的物料费行（保留 `上门/发回地址` 行） |
| 2. 加价后总价与初始报价使用同一术语和口径（明确是否含物流费，避免 1550 与 1700 混淆；若新总价不含物流费，同时列出含物流费合计） | 两端口统一加价展示：拆分记录保留 `加价后工时费` / `加价后物料费`，历史记录保留 `加价后修理费`；均追加 `新总价（不含物流费）`（拆分 = `adjusted_quote_cents`；历史 = `adjusted_quote_cents + quote_material_cents`）与 `加价后合计（含物流费）`（= 新总价（不含物流费）+ `quote_logistics_cents`）。16337E 拆分加价：加价后工时费 ¥600.00 / 加价后物料费 ¥1100.00 / 新总价（不含物流费）¥1700.00 / 加价后合计（含物流费）¥1750.00。移动端 `adjust_pending` 响应卡同步把拆分「新总价」改为「新总价（不含物流费）」并追加「加价后合计（含物流费）」（历史保留「新修理费总价」兼容标签，并追加含物流费合计） |
| 3. 同步检查 H5/weapp 详情的「费用明细」和 PC 列表 `quote_total_cents` 展示是否一致 | 移动端 H5/weapp 共用 `RepairServiceDetail.jsx` 与 PC 详情共用同一派生口径/标签；PC 列表列头由「报价合计」改为「报价合计（含物流费）」，值仍为 `quote_total_cents`（与后端公式一致），避免与「新总价（不含物流费）」混淆；PC 详情与移动端详情统一使用同一组标签字符串；不改后端字段与公式 |
| 4. 补回归：`16337E` 详情初始报价与加价后均能看到口径一致的总价 | PC 渲染脚本与移动端渲染测试均使用 `repair_code='16337E'` + 真实数值（50000/100000/5000 与拆分加价 60000/110000/170000），断言上述全部标签与金额、历史记录公式、物料费为空场景与可证伪负例；PC 纯函数测试覆盖拆分/历史/空值/负例 |

## Core Update（[Core Update Required]，先文档后代码）

1. `docs/spec/ui/ui.md` §3.25（移动端维修服务详情「费用明细」）与 §3.29（PC 维修管理服务单列表/详情）：
   - 新增 **#3718 报价合计口径**：初始报价统一展示 `修理费` / `物料费` / `物流费/上门费预估`（#3727 术语）/ `报价合计（不含物流费）` / `报价合计（含物流费）`；加价后统一展示 `新总价（不含物流费）` 与 `加价后合计（含物流费）`（拆分记录保留 `加价后工时费`/`加价后物料费`，历史记录保留 `加价后修理费`/`新修理费总价`）；PC 服务单列表列头改为 `报价合计（含物流费）`。物流费均按 `quote_logistics_cents` 预估口径，实际分段物流费另以物流费校正/结算展示。
   - 现状：§3.25 只写费用明细分项，§3.29 只写列「报价合计」；改为上述明确口径。
2. `docs/spec/api/api.md` §7.15.2c（`GET /api/admin/repair-services`）与 §7.15.3（`GET /api/user/repair-services/:id`）：
   - §7.15.2c 明确 `quote_total_cents = quote_repair_cents + quote_material_cents + quote_logistics_cents`（含 `quote_logistics_cents`（物流费/上门费预估），空值按 0；字段结构不变）。
   - §7.15.3 明确详情 `repair` 返回的 `quote_repair_cents` / `quote_material_cents` / `quote_logistics_cents` / `adjusted_quote_cents` / `adjust_labor_cents` / `adjust_material_cents` 如何派生展示口径：`报价合计（不含物流费） = quote_repair_cents + quote_material_cents`；`报价合计（含物流费） = 前者 + quote_logistics_cents`；拆分加价 `新总价（不含物流费）= adjusted_quote_cents`，历史加价 `新总价（不含物流费）= adjusted_quote_cents + quote_material_cents`；`加价后合计（含物流费）= 新总价（不含物流费）+ quote_logistics_cents`。后端字段/公式不变。
   - 现状：§7.15.2c 只列字段，§7.15.3 只定义加价字段语义；补齐展示派生口径。
3. `docs/cases/repair-service.md` RS-12（第 2 项费用明细）：
   - 把「费用明细：报价（修理费/物料费/物流费/上门费预估）」细化为：初始报价展示 3 分项 + `报价合计（不含物流费）` + `报价合计（含物流费）`；加价后展示 `新总价（不含物流费）` 与 `加价后合计（含物流费）`（拆分/历史公式同上；物流费按预估口径）。并在 RS-12 列表/PC 详情行说明 PC 列表列头 `报价合计（含物流费）` 与 PC 详情 Modal 同口径展示。
   - 现状：RS-12 只写分项与加价字段，无合计行。

## 1. 实现设计（实现前锁定）

### 1.1 统一术语与派生公式（Architect 锁定）

| 展示项 | 公式（分；null/非数字按 0） | 示例 16337E |
|---|---|---|
| 修理费 | `quote_repair_cents` | ¥500.00 |
| 物料费 | `quote_material_cents` | ¥1000.00 |
| 物流费/上门费预估 | `quote_logistics_cents` | ¥50.00 |
| 报价合计（不含物流费） | `quote_repair_cents + quote_material_cents` | ¥1500.00 |
| 报价合计（含物流费） | 报价合计（不含物流费）+ `quote_logistics_cents` | ¥1550.00 |
| 加价后工时费 / 加价后物料费（拆分加价 `adjust_labor_cents != null && adjust_material_cents != null`） | `adjust_labor_cents` / `adjust_material_cents` | ¥600.00 / ¥1100.00 |
| 加价后修理费（历史/旧 payload：两拆分为 null 且 `adjusted_quote_cents != null`） | `adjusted_quote_cents` | ¥600.00（示例历史夹具） |
| 新总价（不含物流费） | 拆分：`adjusted_quote_cents`；历史：`adjusted_quote_cents + quote_material_cents` | 拆分 ¥1700.00；历史 ¥1600.00（`adjusted_quote_cents=60000` + 原物料 `100000`） |
| 加价后合计（含物流费） | 新总价（不含物流费）+ `quote_logistics_cents` | 拆分 ¥1750.00；历史 ¥1650.00 |

- 无加价记录（`adjusted_quote_cents == null`）时不渲染任何加价后合计行。
- 前端仅展示派生，不改任何后端字段、补差公式、结算公式或支付金额。
- 所有金额格式化沿用既有 `formatCents` / `yuan`，不新增货币库。

### 1.2 PC 纯函数（`frontend-pc/src/utils/repairAccess.js`）

新增导出（与 `sumRepairServiceQuoteCents` 同文件、无 React/DOM 依赖）：

```js
export function repairQuoteTotals(rr) {
  const toCents = (v) => {
    const n = Number(v)
    return Number.isFinite(n) ? Math.trunc(n) : 0
  }
  const repairCents = toCents(rr?.quote_repair_cents)
  const materialCents = toCents(rr?.quote_material_cents)
  const logisticsCents = toCents(rr?.quote_logistics_cents)
  const quoteSubtotalCents = repairCents + materialCents
  const quoteTotalCents = quoteSubtotalCents + logisticsCents
  const hasAdjust = rr?.adjusted_quote_cents != null
  const splitAdjust = rr?.adjust_labor_cents != null && rr?.adjust_material_cents != null
  let adjustedSubtotalCents = null
  if (hasAdjust) {
    adjustedSubtotalCents = splitAdjust
      ? toCents(rr.adjusted_quote_cents)
      : toCents(rr.adjusted_quote_cents) + materialCents
  }
  const adjustedTotalCents = adjustedSubtotalCents == null ? null : adjustedSubtotalCents + logisticsCents
  return {
    repairCents, materialCents, logisticsCents,
    quoteSubtotalCents, quoteTotalCents,
    hasAdjust, splitAdjust, adjustedSubtotalCents, adjustedTotalCents,
  }
}
```

- `sumRepairServiceQuoteCents` 行为保持不变（既有测试断言不变）。

### 1.3 PC 列表与详情（`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`）

- 引入 `repairQuoteTotals`；列表列头：

```js
{ title: '报价合计（含物流费）', dataIndex: 'quote_total_cents', key: 'quote_total', render: (_, r) => yuan(quoteTotal(r)) },
```

- 详情 Modal 内 `const qt = repairQuoteTotals(rr)`，Descriptions 改为（顺序固定）：
  1. `修理费`：`yuan(qt.repairCents)`
  2. `物料费`：`yuan(qt.materialCents)`
  3. `物流费/上门费预估`：`yuan(qt.logisticsCents)`（沿用 #3727 术语；不得出现旧标签 `物流费预估`）
  4. `报价合计（不含物流费）`：`yuan(qt.quoteSubtotalCents)`
  5. `报价合计（含物流费）`：`yuan(qt.quoteTotalCents)`
  6. `qt.hasAdjust && qt.splitAdjust`：`加价后工时费`（`yuan(rr.adjust_labor_cents)`）与 `加价后物料费`（`yuan(rr.adjust_material_cents)`）；否则保留 `加价后修理费`（无加价显示 `-`）
  7. `qt.hasAdjust` 时追加 `新总价（不含物流费）`（`yuan(qt.adjustedSubtotalCents)`）与 `加价后合计（含物流费）`（`yuan(qt.adjustedTotalCents)`）
  8. 保留 `到此为止修理费`（`rr.incurred_repair_cents`）及其余既有字段/时间线/评价/支付汇总不变；**保留 #3727 的 `上门/发回地址` 条件行（`rr.service_address` 非空时渲染于 `描述` 之后）**。
- 删除旧标签 `报价修理费`（由 `修理费` 替代）；不在解析中新增原生 HTML/控件。

### 1.4 移动端纯函数（`frontend-mobile/src/utils/repairService.js`）

新增与 PC 同语义的 `repairQuoteTotals(rr)`（同一字段、同一 `.reduce`/`Number` 规则，返回相同键名），并保留 `adjustPendingDiff` / `adjustBaseCents` / `adjustAlreadyAccepted` 不变。

### 1.5 移动端详情（`frontend-mobile/src/pages/RepairServiceDetail.jsx`）

- 引入 `repairQuoteTotals`；将现有 `quoteTotal` 改为 `repairQuoteTotals(rr).quoteTotalCents`（支付按钮 `合计应付`/`去支付`/`接受报价并支付` 数值不变）。
- 「费用明细」卡片顺序固定为：
  - `修理费`、`物料费`（始终展示，空值 `¥0.00`）、`物流费/上门费预估`（沿用 #3727 术语）；
  - `报价合计（不含物流费）`、`报价合计（含物流费）`（加粗可选，仅文本/数值断言为准）；
  - 加价区域：`adjusted_quote_cents != null` 时，拆分记录展示 `加价后工时费` / `加价后物料费`，历史记录展示 `加价后修理费`；随后统一展示 `新总价（不含物流费）` 与 `加价后合计（含物流费）`；
  - 保留 `加价类型` / `加价说明` / 必选拒绝的 `已产生检测/前置工时费` / `物流费/上门费校正` / 支付汇总（`实付现金` / `优惠码抵扣` / `已付合计` / `已退款` / `待补缴`）等既有行，不改变其条件与数值；保留 #3727 的 `上门/发回地址` 展示与 `物流费/上门费（元）` 等寄回面板标签。
- `adjust_pending` 响应卡（约 `:815-858`）：
  - 拆分：`加价后工时费` / `加价后物料费` / `新总价（不含物流费）`（替换原 `新总价`，仍含子串「新总价」）/ `加价后合计（含物流费）`（新增）；
  - 历史：保留 `新修理费总价` 与 `加价后修理费`（不出现 `加价后工时费`/`加价后物料费`），并追加 `新总价（不含物流费）` 与 `加价后合计（含物流费）`；
  - 其余必选/可选拒绝提示、补差行、按钮文案与门控不变。
- 仅使用既有 Taro `View`/`Text` 组件，不新增原生 HTML 标签；H5/weapp 共用同一 `.jsx`。

### 1.6 测试与证据脚本

- 新增 `frontend-pc/tests/repairQuoteTotals-3718.test.mjs`（`node --test`，无 DOM）：
  - 初始（16337E）：`quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000` → `quoteSubtotalCents=150000`、`quoteTotalCents=155000`，`hasAdjust=false`，`adjustedSubtotalCents=null`、`adjustedTotalCents=null`；输出 `PC_HELPER_INITIAL_TOTAL=1`。
  - 拆分加价：+ `adjust_labor_cents=60000, adjust_material_cents=110000, adjusted_quote_cents=170000` → `quoteSubtotalCents=150000`、`quoteTotalCents=155000`、`adjustedSubtotalCents=170000`、`adjustedTotalCents=175000`、`splitAdjust=true`；输出 `PC_HELPER_SPLIT_ADJUST_TOTAL=1`。
  - 历史加价：`quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000, adjusted_quote_cents=60000` → `adjustedSubtotalCents=160000`、`adjustedTotalCents=165000`、`splitAdjust=false`；输出 `PC_HELPER_LEGACY_ADJUST_TOTAL=1`。
  - 空/缺失组件：`quote_repair_cents=50000, quote_material_cents=null, quote_logistics_cents=null` → `quoteSubtotalCents=50000`、`quoteTotalCents=50000`；输出 `PC_HELPER_NO_MATERIAL=1`。
  - 可证伪负例：naive 旧口径（历史记录直接 `adjusted_quote_cents` 当不含物流费总价 = 60000）与期望 `160000` 不同，断言该值不满足 `adjustedSubtotalCents` / `adjustedTotalCents`；输出 `NEGATIVE_NAIVE_LEGACY_REJECTED=1`；成功输出 `PC_HELPER_TEST_EXIT=0`（由 runner 捕获 exit code，测试自身输出布尔 token）。
- 新增 `frontend-mobile/scripts/page-smoke/repair-service-quote-total-3718.test.jsx`（vitest + jsdom + `@testing-library/react`，真实 `render(` + `waitFor` + `screen`，stub fetch，`makeToken()`）：
  - 用例 1（16337E 初始，`repair_code='16337E'`, `quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000`, `status='pending_payment'`）：断言 DOM 出现 `16337E`、`修理费`/`¥500.00`、`物料费`/`¥1000.00`、`物流费/上门费预估`/`¥50.00`、`报价合计（不含物流费）`/`¥1500.00`、`报价合计（含物流费）`/`¥1550.00`；输出 `DETAIL_INITIAL_BREAKDOWN=1`。
  - 用例 2（16337E 拆分加价：`adjust_labor_cents=60000, adjust_material_cents=110000, adjusted_quote_cents=170000`, `adjust_type='mandatory'`, `status='adjust_pending'`）：断言 `加价后工时费`/`¥600.00`、`加价后物料费`/`¥1100.00`、`新总价（不含物流费）`/`¥1700.00`、`加价后合计（含物流费）`/`¥1750.00`，且 `新总价（不含物流费）`/`加价后合计（含物流费）` 在「费用明细」与响应卡均可见（至少一处各存在，且费用明细内出现）；输出 `DETAIL_SPLIT_ADJUST_TOTAL=1`。
  - 用例 3（历史加价：`quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000, adjusted_quote_cents=60000, adjust_type='mandatory'`）：断言 `加价后修理费`/`¥600.00`、`新总价（不含物流费）`/`¥1600.00`、`加价后合计（含物流费）`/`¥1650.00`，且无 `加价后工时费`/`加价后物料费`；输出 `DETAIL_LEGACY_ADJUST_TOTAL=1`。
  - 用例 4（物料费为空）：`quote_repair_cents=50000, quote_material_cents=null, quote_logistics_cents=5000` → `物料费`/`¥0.00`、`报价合计（不含物流费）`/`¥500.00`、`报价合计（含物流费）`/`¥550.00`；输出 `DETAIL_NULL_MATERIAL_TOTAL=1`。
  - 可证伪负例：内联渲染旧版纯文本形态（仅 `修理费`/`物流费/上门费预估` 无 `报价合计（含物流费）` 行）断言其不满足新断言并输出 `NEGATIVE_OLD_MISSING_TOTAL_REJECTED=1`；真实用例断言失败即 vitest 非 0。
- 新增 `scripts/verify-3718-pc.mjs`（复用 `scripts/verify-3677-pc.mjs` 的 esbuild 打包 `MerchantRepairList.jsx` + headless Chromium 页面探针；Node 22；Chromium 缺失 exit 2 判 FAIL 不 SKIP）：
  - 商户管理员 localStorage 权限态；列表 stub（`GET /api/admin/repair-services`）返回 2 行（`id=row-16337e`, `repair_code='16337E'`, `quote_total_cents=155000`, `paid_cents=155000`, `created_at`/`updated_at`；`id=row-legacy` 用于历史夹具）与权限 stub（`GET /api/site-members/me`）返回 service Tab 权限；详情 stub（`id=row-16337e`）返回 `repair`（`16337E`, `service_address='北京市朝阳区 1 号'`, `quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000, adjust_labor_cents=60000, adjust_material_cents=110000, adjusted_quote_cents=170000, quote_status='accepted'`, `status='closed'`），`repair_code` 标题含 `16337E`；详情 stub（`id=row-legacy`）返回历史夹具（`quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000, adjusted_quote_cents=60000`, 无拆分字段）。
  - 断言列表表头包含精确文本 `报价合计（含物流费）` 且不含精确表头 `报价合计`；`row-16337e` 行含 `¥1550.00`；点击详情 → Modal 文本含 `上门/发回地址`+`北京市朝阳区 1 号`、`修理费`+`¥500.00`、`物料费`+`¥1000.00`、`物流费/上门费预估`+`¥50.00`、`报价合计（不含物流费）`+`¥1500.00`、`报价合计（含物流费）`+`¥1550.00`、`加价后工时费`+`¥600.00`、`加价后物料费`+`¥1100.00`、`新总价（不含物流费）`+`¥1700.00`、`加价后合计（含物流费）`+`¥1750.00`；输出 `PC_DETAIL_INITIAL_BREAKDOWN=1`、`PC_DETAIL_SPLIT_ADJUST_TOTAL=1`；关闭后打开 `row-legacy` 详情 → 含 `加价后修理费`+`¥600.00`、`新总价（不含物流费）`+`¥1600.00`、`加价后合计（含物流费）`+`¥1650.00`、`物料费`+`¥1000.00`；输出 `PC_DETAIL_LEGACY_ADJUST_TOTAL=1`；断言：Modal 含 `物流费/上门费预估` 且不含旧子串 `物流费预估`、无旧精确标签 `报价修理费`，列表无旧精确表头 `报价合计` → 正例均须为真；负例（旧标签/旧表头/旧子串任一出现）→ `NEGATIVE_BARE_TOTAL_LABEL=1`；运行期无 JS 错误 → `PC_RENDER_FATAL=0`；输出 `PC_RENDER_EXIT=0`（runner 捕获 exit code）。
  - 页面在读取 dom 时按 `rowByText` 点击「详情」；使用既有 `scripts/verify-3677-pc.mjs` 的 `installFetch`/`setTestStorage`/`wait` 模式，不引入新依赖。
- 新增 `scripts/verify-3718.sh`（结构复用 `scripts/verify-3677.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3718`；末行 `verify_lib_finish 3718`；`verify_lib_dirty` 排除 `docs/evidence/3718` 与 `tmp`；支持 `r1`..`r5`、`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3718/R*.txt`；基础设施缺失 exit 2 不得 PASS；Node 22 路径补全同 verify-3677.sh）：
  - `r1`：Node 22 `node scripts/verify-3718-pc.mjs` → 校验/转发 PC tokens 写 `docs/evidence/3718/R1-pc-list-detail-quote-render.txt`。
  - `r2`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-quote-total-3718.test.jsx` → 收集/校验 R2 tokens 写 `docs/evidence/3718/R2-mobile-detail-quote-render.txt`。
  - `r3`：`cd frontend-pc && node --test tests/repairQuoteTotals-3718.test.mjs` → 收集/校验 R3 tokens 写 `docs/evidence/3718/R3-pc-quote-helper.txt`。
  - `r4`：Node 22：移动端 `eslint --no-ignore -f json src/pages/RepairServiceDetail.jsx src/utils/repairService.js`（`no-undef` 计数必须 0）+ 定向 vitest 回归（新 3718 + `repair-service-detail-3657` + `repair-service-detail-3661` + `repair-service-adjust-3622` + `repair-service-adjust-split-3662` + `repair-service-adjust-baseline-3681` + `repair-service-complete-photo-3673` + `repair-service-paid-coupon-3677` + `repair-service-return-entry-3689` + `repair-service-3727`）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生 HTML 探针计数 0；PC：`node --test tests/repairQuoteTotals-3718.test.mjs tests/repairAccess-3656.test.mjs` + `eslint --no-ignore -f json src/pages/admin/repair/MerchantRepairList.jsx src/utils/repairAccess.js`（`no-undef` 0）+ fresh `npm run build` → 写 `docs/evidence/3718/R4-regression-builds.txt`。
  - `r5`：文档静态断言（`grep -q`/`! grep`）：`docs/spec/ui/ui.md` §3.25/§3.29 含 `报价合计（不含物流费）`/`报价合计（含物流费）`/`新总价（不含物流费）`/`加价后合计（含物流费）`/`报价合计（含物流费）`/`物流费/上门费预估`；`docs/cases/repair-service.md` RS-12 含相同口径与拆分/历史公式；`docs/spec/api/api.md` §7.15.2c 含 `quote_total_cents` 公式（`quote_repair_cents + quote_material_cents + quote_logistics_cents`）与 §7.15.3 派生口径 → 写 `docs/evidence/3718/R5-docs-sync.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3718/plan.md`（与本计划评论一致）、`docs/evidence/3718/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）与 `docs/evidence/3718/pre-ready-3718.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 列表列头与详情 Modal：初始 3 分项 + 双合计、拆分加价双合计、历史加价双合计、无加价不渲染加价行；真实 Chromium DOM 渲染 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/utils/repairAccess.js`、`scripts/verify-3718-pc.mjs` | `bash scripts/verify-3718.sh r1`（esbuild 打包真实 `MerchantRepairList.jsx` + headless Chromium 打开列表并点击详情 Modal） | 商户管理员权限态；列表行 `16337E`（quote_total=155000）与 legacy 行；详情 16337E 拆分夹具（repair=50000/material=100000/logistics=5000/adjust_labor=60000/adjust_material=110000/adjusted=170000/service_address=北京市朝阳区 1 号）与 legacy 夹具（adjusted=60000） | PC 浏览器（Chromium DOM 渲染） | 列表表头精确含 `报价合计（含物流费）`、行含 `¥1550.00`；16337E 详情含 `上门/发回地址` `北京市朝阳区 1 号`、`修理费` `¥500.00`、`物料费` `¥1000.00`、`物流费/上门费预估` `¥50.00`、`报价合计（不含物流费）` `¥1500.00`、`报价合计（含物流费）` `¥1550.00`、`加价后工时费` `¥600.00`、`加价后物料费` `¥1100.00`、`新总价（不含物流费）` `¥1700.00`、`加价后合计（含物流费）` `¥1750.00`；legacy 详情含 `加价后修理费` `¥600.00`、`新总价（不含物流费）` `¥1600.00`、`加价后合计（含物流费）` `¥1650.00`；无旧精确标签 `报价修理费`/`报价合计`；`PC_RENDER_EXIT=0` `PC_LIST_HEADER_QUOTE_TOTAL=1` `PC_LIST_QUOTE_TOTAL_VISIBLE=1` `PC_DETAIL_INITIAL_BREAKDOWN=1` `PC_DETAIL_SPLIT_ADJUST_TOTAL=1` `PC_DETAIL_LEGACY_ADJUST_TOTAL=1` `NEGATIVE_BARE_TOTAL_LABEL=1` `PC_RENDER_FATAL=0` | `bash scripts/verify-3718.sh r1` → `docs/evidence/3718/R1-pc-list-detail-quote-render.txt` |
| R2 移动端 H5/weapp 共用详情「费用明细」：初始双合计、拆分/历史加价双合计、物料费空值，真实 render 渲染 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/utils/repairService.js`、`frontend-mobile/scripts/page-smoke/repair-service-quote-total-3718.test.jsx` | `bash scripts/verify-3718.sh r2`（vitest jsdom 真实 `render(` + `waitFor` + `screen` 渲染 `RepairServiceDetail`，stub fetch） | 顾客 token；16337E 初始（pending_payment）/拆分加价（adjust_pending）/历史加价（adjust_pending）/物料费 null（pending_payment）4 组 fixture + 旧渲染负例 | 移动端 H5 + weapp 共享 `.jsx`（jsdom 渲染；同一组件供两端） | 初始：`16337E` + `修理费` `¥500.00` + `物料费` `¥1000.00` + `物流费/上门费预估` `¥50.00`（不含旧子串 `物流费预估`） + `报价合计（不含物流费）` `¥1500.00` + `报价合计（含物流费）` `¥1550.00`；拆分：`加价后工时费` `¥600.00` + `加价后物料费` `¥1100.00` + `新总价（不含物流费）` `¥1700.00` + `加价后合计（含物流费）` `¥1750.00`；历史：`加价后修理费` `¥600.00` + `新总价（不含物流费）` `¥1600.00` + `加价后合计（含物流费）` `¥1650.00` 且无 `加价后工时费`/`加价后物料费`；null 物料：`物料费` `¥0.00` + `报价合计（不含物流费）` `¥500.00` + `报价合计（含物流费）` `¥550.00`；旧渲染负例不满足新断言；`DETAIL_RENDER_TEST_EXIT=0` `DETAIL_INITIAL_BREAKDOWN=1` `DETAIL_SPLIT_ADJUST_TOTAL=1` `DETAIL_LEGACY_ADJUST_TOTAL=1` `DETAIL_NULL_MATERIAL_TOTAL=1` `NEGATIVE_OLD_MISSING_TOTAL_REJECTED=1` | `bash scripts/verify-3718.sh r2` → `docs/evidence/3718/R2-mobile-detail-quote-render.txt` |
| R3 PC 纯函数派生口径：初始/拆分/历史/空组件 + 可证伪负例（node --test，无 DOM） | `frontend-pc/src/utils/repairAccess.js`、`frontend-pc/tests/repairQuoteTotals-3718.test.mjs` | `bash scripts/verify-3718.sh r3`（`cd frontend-pc && node --test tests/repairQuoteTotals-3718.test.mjs`） | 初始 16337E 数值、拆分加价、历史加价、物料/物流 null、naive 历史负例 | PC Node 纯函数（node --test） | `PC_HELPER_TEST_EXIT=0` `PC_HELPER_INITIAL_TOTAL=1` `PC_HELPER_SPLIT_ADJUST_TOTAL=1` `PC_HELPER_LEGACY_ADJUST_TOTAL=1` `PC_HELPER_NO_MATERIAL=1` `NEGATIVE_NAIVE_LEGACY_REJECTED=1`；负例：历史直接假设 `adjusted_quote_cents` 已含物料费（60000）与期望 160000/165000 冲突即 FAIL | `bash scripts/verify-3718.sh r3` → `docs/evidence/3718/R3-pc-quote-helper.txt` |
| R4 回归与双端构建：移动端 ESLint（`no-undef=0`）+ 定向 vitest 回归（含 #3727 `repair-service-3727.test.jsx`）+ fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针；PC node 回归 + ESLint + fresh `build` | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/utils/repairService.js`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/utils/repairAccess.js`、`frontend-mobile/scripts/page-smoke/repair-service-quote-total-3718.test.jsx`、`frontend-pc/tests/repairQuoteTotals-3718.test.mjs` | `bash scripts/verify-3718.sh r4`（Node 22：移动端/PC eslint JSON 统计 `no-undef`；移动端定向 vitest；PC 定向 node --test；fresh `npm run build:h5`、`npm run build:weapp`、`npm run build`；wxml grep 计数） | fix commit 后干净工作树；Node 22；frontend-mobile/frontend-pc 依赖可用 | mobile H5 + weapp + PC 构建产物 | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0`；负例：任一非 0、`no-undef>0`、wxml 非 `base.wxml` 含原生 HTML 交互/媒体标签即 FAIL；禁止以全量 smoke 套件作为行级命令（全量回归归批次 gate） | `bash scripts/verify-3718.sh r4` → `docs/evidence/3718/R4-regression-builds.txt` |
| R5 核心文档同步（先文档后代码）：`docs/spec/ui/ui.md` §3.25/§3.29、`docs/spec/api/api.md` §7.15.2c/§7.15.3、`docs/cases/repair-service.md` RS-12 记录统一口径 | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/repair-service.md` | `bash scripts/verify-3718.sh r5`（`grep -q`/`! grep` 静态契约断言） | fix commit 后文档工作树 | 文档（仓库文本） | ui.md 含四个新 labels 与 PC 列表列头；repair-service.md RS-12 含初始/加价双合计与拆分/历史公式；api.md §7.15.2c 含 `quote_total_cents` 三项和，§7.15.3 含派生公式；`DOC_UI_QUOTE_TOTAL=1` `DOC_CASE_QUOTE_TOTAL=1` `DOC_API_QUOTE_TOTAL=1` `DOCS_CHECK_EXIT=0`；负例：任一文档缺任一 label/公式即 token 0 并 FAIL | `bash scripts/verify-3718.sh r5` → `docs/evidence/3718/R5-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | PC Chromium 真实渲染 `MerchantRepairList` 列表表头 + 详情 Modal DOM 断言 + 负例 |
| R2 | render | 移动端 vitest jsdom 真实 `render(` + `waitFor` + `screen` 断言费用明细 DOM + 负例 |
| R3 | command | PC 纯函数 node --test 断言派生值 + 负例 |
| R4 | command+render | 定向 vitest `render(` 回归 + 移动端/PC ESLint + 双端 fresh 构建 + wxml 原生 HTML 探针 |
| R5 | command | 文档静态契约断言（UI/API/案例同步） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 商户管理员权限态；列表行 `row-16337e`（`repair_code='16337E'`, `quote_total_cents=155000`, `paid_cents=155000`）与 `row-legacy`；详情 `row-16337e` repair 含 `service_address='北京市朝阳区 1 号'`, `quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000, adjust_labor_cents=60000, adjust_material_cents=110000, adjusted_quote_cents=170000`；详情 `row-legacy` 含 `quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000, adjusted_quote_cents=60000`（无拆分字段） | 真实 `MerchantRepairList`（esbuild 打包在 Chromium 中打开 `/repair/requests?tab=service` → 断言列表表头/行 → 点击 `16337E` 详情 Modal → 关闭再打开 legacy 详情）；runner `bash scripts/verify-3718.sh r1` | `docs/evidence/3718/R1-pc-list-detail-quote-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_RENDER_EXIT=0` `PC_LIST_HEADER_QUOTE_TOTAL=1` `PC_LIST_QUOTE_TOTAL_VISIBLE=1` `PC_DETAIL_INITIAL_BREAKDOWN=1` `PC_DETAIL_SPLIT_ADJUST_TOTAL=1` `PC_DETAIL_LEGACY_ADJUST_TOTAL=1` `NEGATIVE_BARE_TOTAL_LABEL=1` `PC_RENDER_FATAL=0`；label 精确匹配且金额精确（¥500.00/¥1000.00/¥50.00/¥1500.00/¥1550.00/¥600.00/¥1100.00/¥1700.00/¥1750.00/¥1600.00/¥1650.00）；Modal 含 `上门/发回地址`+`北京市朝阳区 1 号` 与 `物流费/上门费预估`，不含旧子串 `物流费预估` | 详情 Modal 仍缺 `物料费` 或 `报价合计（含物流费）` 行；仍显示旧标签 `报价修理费` 或列表旧精确表头 `报价合计`；丢失 #3727 的 `上门/发回地址` 行或 `物流费/上门费预估` 标签 / 重现旧标签 `物流费预估`；拆分/历史合计公式错（例如展示 1550 与 1700 无含物流费对照）；无加价行仍渲染加价后合计；Chromium 缺失当 SKIP；任意 token 不符 |
| R2 | 顾客 token；4 个 `RepairServiceDetail` detail fixture：初始 `repair_code='16337E'`（`quote_repair_cents=50000, quote_material_cents=100000, quote_logistics_cents=5000, status='pending_payment'`）、拆分加价（+`adjust_labor_cents=60000, adjust_material_cents=110000, adjusted_quote_cents=170000, adjust_type='mandatory', status='adjust_pending'`）、历史加价（`adjusted_quote_cents=60000, adjust_type='mandatory', status='adjust_pending'`）、物料费 null（`quote_repair_cents=50000, quote_material_cents=null, quote_logistics_cents=5000`）；旧渲染纯文本形态负例 | `render(` `RepairServiceDetail`（`MemoryRouter /repair-service-detail?order_id=...`）；runner `bash scripts/verify-3718.sh r2` | `docs/evidence/3718/R2-mobile-detail-quote-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_RENDER_TEST_EXIT=0` `DETAIL_INITIAL_BREAKDOWN=1` `DETAIL_SPLIT_ADJUST_TOTAL=1` `DETAIL_LEGACY_ADJUST_TOTAL=1` `DETAIL_NULL_MATERIAL_TOTAL=1` `NEGATIVE_OLD_MISSING_TOTAL_REJECTED=1`；DOM 含全部精确中文标签与金额（初始/拆分/历史/null 物料） | 初始仍只显示修理费与 `物流费/上门费预估` 且缺 `报价合计（含物流费）`；拆分出现 1550/1700 无对照或历史未加原物料费（显示 600 而非 1600）；物料费 null 时总计未按 0 计算；历史夹具误渲染 `加价后工时费`/`加价后物料费`；旧渲染负例放过；vitest 非 0 |
| R3 | `repairQuoteTotals` 输入：初始 16337E（50000/100000/5000）、拆分（+60000/110000/170000）、历史（50000/100000/5000/60000）、空组件（50000/null/null）、naive 历史负例 | `node --test tests/repairQuoteTotals-3718.test.mjs`（`frontend-pc`）；runner `bash scripts/verify-3718.sh r3` | `docs/evidence/3718/R3-pc-quote-helper.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_HELPER_TEST_EXIT=0` `PC_HELPER_INITIAL_TOTAL=1` `PC_HELPER_SPLIT_ADJUST_TOTAL=1` `PC_HELPER_LEGACY_ADJUST_TOTAL=1` `PC_HELPER_NO_MATERIAL=1` `NEGATIVE_NAIVE_LEGACY_REJECTED=1`；派生值为精确整数 150000/155000/170000/175000/160000/165000/50000 | 历史记录把 `adjusted_quote_cents` 直接当 `adjustedSubtotalCents`（60000≠160000）或未加 `quote_logistics_cents`（165000≠160000）；拆分/初始合计算错；null 组件未按 0 处理；`NEGATIVE_NAIVE_LEGACY_REJECTED` 为 0 或测试非 0 |
| R4 | fix commit 后干净工作树；Node 22；变更源文件（移动端 2 + PC 2）；定向回归含新 3718 与既有 3657/3661/3622/3662/3681/3673/3677/3689/3727 + `repairAccess-3656`；fresh `dist-h5`/`dist-weapp`/`frontend-pc/dist` | `bash scripts/verify-3718.sh r4`（Node 22 ESLint JSON + 定向 vitest `render(` + node --test + `npm run build:h5` + `npm run build:weapp` + `npm run build` + wxml 探针） | `docs/evidence/3718/R4-regression-builds.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 任一 ESLint/vitest/node test/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke`/全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 |
| R5 | fix commit 后文档文本；`docs/spec/ui/ui.md` §3.25/§3.29、`docs/spec/api/api.md` §7.15.2c/§7.15.3、`docs/cases/repair-service.md` RS-12 | `bash scripts/verify-3718.sh r5`（grep 静态契约断言） | `docs/evidence/3718/R5-docs-sync.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_QUOTE_TOTAL=1` `DOC_CASE_QUOTE_TOTAL=1` `DOC_API_QUOTE_TOTAL=1` `DOCS_CHECK_EXIT=0` | ui.md 缺 `报价合计（不含物流费）`/`报价合计（含物流费）`/`新总价（不含物流费）`/`加价后合计（含物流费）`/列表列头；repair-service.md 缺初始/加价双合计与拆分/历史公式；api.md §7.15.2c 缺 `quote_total_cents` 三项和或 §7.15.3 缺派生口径；任一 token 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3718`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 8 个 token；R2 6 个 token；R3 6 个 token；R4 9 个 token；R5 4 个 token）。
- ID set：R1 tokens = `PC_RENDER_EXIT`、`PC_LIST_HEADER_QUOTE_TOTAL`、`PC_LIST_QUOTE_TOTAL_VISIBLE`、`PC_DETAIL_INITIAL_BREAKDOWN`、`PC_DETAIL_SPLIT_ADJUST_TOTAL`、`PC_DETAIL_LEGACY_ADJUST_TOTAL`、`NEGATIVE_BARE_TOTAL_LABEL`、`PC_RENDER_FATAL`；R2 tokens = `DETAIL_RENDER_TEST_EXIT`、`DETAIL_INITIAL_BREAKDOWN`、`DETAIL_SPLIT_ADJUST_TOTAL`、`DETAIL_LEGACY_ADJUST_TOTAL`、`DETAIL_NULL_MATERIAL_TOTAL`、`NEGATIVE_OLD_MISSING_TOTAL_REJECTED`；R3 tokens = `PC_HELPER_TEST_EXIT`、`PC_HELPER_INITIAL_TOTAL`、`PC_HELPER_SPLIT_ADJUST_TOTAL`、`PC_HELPER_LEGACY_ADJUST_TOTAL`、`PC_HELPER_NO_MATERIAL`、`NEGATIVE_NAIVE_LEGACY_REJECTED`；R4 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`、`PC_ESLINT_EXIT`、`PC_ESLINT_UNDEF`、`PC_BUILD_EXIT`；R5 tokens = `DOC_UI_QUOTE_TOTAL`、`DOC_CASE_QUOTE_TOTAL`、`DOC_API_QUOTE_TOTAL`、`DOCS_CHECK_EXIT`。
- language：用户/接口中文文案逐字断言 `修理费`、`物料费`、`物流费/上门费预估`、`报价合计（不含物流费）`、`报价合计（含物流费）`、`加价后工时费`、`加价后物料费`、`加价后修理费`、`新总价（不含物流费）`、`加价后合计（含物流费）`、`新修理费总价`（历史兼容）、`报价合计（含物流费）`（PC 列表列头）；金额格式 `¥500.00`/`¥1000.00`/`¥50.00`/`¥1500.00`/`¥1550.00`/`¥600.00`/`¥1100.00`/`¥1700.00`/`¥1750.00`/`¥1600.00`/`¥1650.00`/`¥0.00`/`¥550.00`。
- derived values：`quoteSubtotalCents = quote_repair_cents + quote_material_cents`；`quoteTotalCents = quoteSubtotalCents + quote_logistics_cents`；拆分 `adjustedSubtotalCents = adjusted_quote_cents`、`adjustedTotalCents = adjustedSubtotalCents + quote_logistics_cents`；历史 `adjustedSubtotalCents = adjusted_quote_cents + quote_material_cents`、`adjustedTotalCents = adjustedSubtotalCents + quote_logistics_cents`；所有 `*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`PC_RENDER_FATAL=0`。
- title/section order：R2 费用明细行顺序 `修理费 → 物料费 → 物流费/上门费预估 → 报价合计（不含物流费） → 报价合计（含物流费） → [加价后工时费 → 加价后物料费 | 加价后修理费] → 新总价（不含物流费） → 加价后合计（含物流费）`；R1 Modal 同顺序（Modal 另保留 `描述` 后条件行 `上门/发回地址`）。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3718` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3718.sh r1` | `docs/evidence/3718/R1-pc-list-detail-quote-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_RENDER_EXIT=0` `PC_LIST_HEADER_QUOTE_TOTAL=1` `PC_LIST_QUOTE_TOTAL_VISIBLE=1` `PC_DETAIL_INITIAL_BREAKDOWN=1` `PC_DETAIL_SPLIT_ADJUST_TOTAL=1` `PC_DETAIL_LEGACY_ADJUST_TOTAL=1` `NEGATIVE_BARE_TOTAL_LABEL=1` `PC_RENDER_FATAL=0`；Chromium DOM 渲染精确标签/金额 | 同左 | 详情缺物料费或报价合计（含物流费）行；列表旧精确表头 `报价合计`；拆分/历史公式错；无加价行渲染加价合计；Chromium 缺失当 SKIP；任一 token 不符 | dev |
| R2 | `bash scripts/verify-3718.sh r2` | `docs/evidence/3718/R2-mobile-detail-quote-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_RENDER_TEST_EXIT=0` `DETAIL_INITIAL_BREAKDOWN=1` `DETAIL_SPLIT_ADJUST_TOTAL=1` `DETAIL_LEGACY_ADJUST_TOTAL=1` `DETAIL_NULL_MATERIAL_TOTAL=1` `NEGATIVE_OLD_MISSING_TOTAL_REJECTED=1`；jsdom `render(` DOM 精确标签/金额 | 同左 | 初始缺 `报价合计（含物流费）`；拆分/历史合计错（历史未加原物料费）；null 物料总计错；历史误渲染拆分行；旧渲染负例不红；vitest 非 0；任一 token 不符 | dev |
| R3 | `bash scripts/verify-3718.sh r3` | `docs/evidence/3718/R3-pc-quote-helper.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_HELPER_TEST_EXIT=0` `PC_HELPER_INITIAL_TOTAL=1` `PC_HELPER_SPLIT_ADJUST_TOTAL=1` `PC_HELPER_LEGACY_ADJUST_TOTAL=1` `PC_HELPER_NO_MATERIAL=1` `NEGATIVE_NAIVE_LEGACY_REJECTED=1` | 同左 | 历史直接当 adjusted_quote_cents 已含物料（60000≠160000）；未加物流费；拆分/初始值错；null 未按 0；负例不红或 node --test 非 0；任一 token 不符 | dev |
| R4 | `bash scripts/verify-3718.sh r4` | `docs/evidence/3718/R4-regression-builds.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 同左 | 任一 ESLint/vitest/node test/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 smoke 套件作为行级命令；任一 token 不符 | dev |
| R5 | `bash scripts/verify-3718.sh r5` | `docs/evidence/3718/R5-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_QUOTE_TOTAL=1` `DOC_CASE_QUOTE_TOTAL=1` `DOC_API_QUOTE_TOTAL=1` `DOCS_CHECK_EXIT=0` | 同左 | ui.md 缺四个新合计/标签或列表列头；repair-service.md 缺 RS-12 双合计与公式；api.md 缺 quote_total_cents 三项和或 §7.15.3 派生口径；任一 token 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3718/R1-pc-list-detail-quote-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3718/R2-mobile-detail-quote-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3718/R3-pc-quote-helper.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3718/R4-regression-builds.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3718/R5-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3718 正文（Owner 2026-12-24 预生产 1.0.145 复测 #3677，服务单 `16337E`：初始报价 ¥500.00 修理费 / ¥50.00 物流费/上门费预估 / 缺失 ¥1000.00 物料费与合计；时间线拆分加价新工时费 600.00 / 新物料费 1100.00 / 新总价 1700.00）；② 后端列表 `quote_total_cents` 计算 = `backend/handlers/repair_service_admin_2129.go:132-145`（repair + material + logistics）；③ 详情响应 `GET /api/user/repair-services/:id` = `backend/handlers/repair_service.go:751-930`（`data["repair"] = rr`，模型字段 `backend/models/models.go:710-717`）；④ 加价/结算拆分语义 = `backend/handlers/repair_service.go:118-197` 与 `docs/cases/repair-service.md:186-193`；⑤ PC 展示 = `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:414-425,500-506`、`frontend-pc/src/utils/repairAccess.js:150-166`；⑥ 移动端展示 = `frontend-mobile/src/pages/RepairServiceDetail.jsx:515-519,580-610,728-762,815-858`、`frontend-mobile/src/utils/repairService.js:1-24`；⑦ 文档 = `docs/spec/ui/ui.md:3644-3660,4450-4472`（#3727 后行号）、`docs/spec/api/api.md:5253-5262,5284-5294`（#3727 后行号）、`docs/cases/repair-service.md:186-215,260-275`（#3727 后行号）；⑧ 证据框架 = `scripts/verify-lib.sh` + `scripts/verify-3677.sh` / `scripts/verify-3677-pc.mjs` 模式；⑨ #3727 同区域既有改动 = merge `1cb59639d`（`frontend-mobile/src/pages/RepairServiceDetail.jsx` 术语/地址、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx` 术语/地址、三份文档与既有断言 `repair-service-3727.test.jsx:266` / `verify-3727-pc.mjs:293`）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-pc/src/utils/repairAccess.js frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-mobile/src/utils/repairService.js`；`git grep -n 'quote_repair_cents\|adjusted_quote_cents\|quote_total_cents' origin/develop -- frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-pc/src/utils/repairAccess.js frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-mobile/src/utils/repairService.js`；若同区域已被他人改动或与基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` §3.25/§3.29 缺初始/加价合计口径与 PC 列表列头说明（本单 R5 补）；`docs/spec/api/api.md` §7.15.2c 缺 `quote_total_cents` 公式、§7.15.3 缺客户端派生口径（本单 R5 补）；`docs/cases/repair-service.md` RS-12 缺合计行与公式（本单 R5 补）；`docs/spec/features.md`/`README.md` 无相关条目，无需改；`docs/cases/h5-weapp-differences.md` 无新增差异（同一 `.jsx` 供 H5/weapp）；`docs/topics/iam/iam.md` 为外部 symlink 不改。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/admin/repair-services` | `backend/main.go` 注册；`ListMerchantRepairServices` | PC 服务单列表；本单只改列头标签，`quote_total_cents` 口径不变 |
| `GET /api/user/repair-services/:id` | `backend/main.go` 注册；`RepairServiceHandler.Get` | PC/移动端服务单详情；本单只消费既有 `repair` 字段派生展示，不改响应 |

  `bash scripts/api-endpoint-check.sh --check` 预检已通过（`OK=2 UNKNOWN=0 TOTAL=2`）；落库后计划文本仍须 `UNKNOWN=0`。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`/`npm`/`vitest`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（`diag-feasibility` 无 console 诊断新增，`fn-contract-check` 无新增 async 调用，均无适用缺口）。工具盲区：jsdom 不执行真实微信原生渲染；R2 真实 `render(`/`waitFor`/`screen` 验证共享 JSX DOM 与数值，R4 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；R1 headless Chromium 渲染真实 PC 组件；真实预生产 preweb/真机复测归 accept 后人工验收清单（部署侧项，不在本单运行）。
- **数据初始化/执行顺序**：先更新核心文档（`docs/spec/ui/ui.md`、`docs/spec/api/api.md`）与 `docs/cases/repair-service.md` → 新增 PC `repairQuoteTotals` 与移动端 `repairQuoteTotals` → 改 PC `MerchantRepairList.jsx` 与移动端 `RepairServiceDetail.jsx` → 新增 PC node 测试、移动端 page-smoke 测试、PC Chromium 渲染脚本、`scripts/verify-3718.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3718.sh all` 生成 R1–R5 产物 → 生成 `docs/evidence/3718/plan.md` / `evidence.json` / `pre-ready-3718.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 统一术语与口径（target_semantics）：初始展示 `修理费`/`物料费`/`物流费/上门费预估`（沿用 #3727 术语）/`报价合计（不含物流费）`/`报价合计（含物流费）`；加价展示 `新总价（不含物流费）`/`加价后合计（含物流费）`（拆分保留 `加价后工时费`/`加价后物料费`；历史保留 `加价后修理费`/`新修理费总价`）；PC 列表列头 `报价合计（含物流费）`；物流费按 `quote_logistics_cents` 预估口径 | Architect（依据 Issue 期望 1/2/3 与 #3681/#3662 既有字段语义） | 已锁定：R1 8 tokens、R2 6 tokens、R3 6 tokens 全精确值；文档 R5 同字符串 | 若需改术语/增加其他合计 → 回 Architect 更新计划，不得在 /work 改期望值 |
| D2 `adjusted_quote_cents` 派生规则：拆分记录（`adjust_labor_cents`/`adjust_material_cents` 均非 null）`新总价（不含物流费）= adjusted_quote_cents`；历史记录 `= adjusted_quote_cents + quote_material_cents`；`加价后合计（含物流费）= 新总价（不含物流费）+ quote_logistics_cents`；后端字段、补差、结算、支付金额均不改 | Architect（依据 `backend/handlers/repair_service.go:118-197` 与 `docs/cases/repair-service.md:186-193`） | 已锁定：R3 纯函数精确值（160000/165000 vs 拆分 170000/175000）与负例 | 若发现后端结算语义需改 → 回 Architect 另立计划 |
| D3 展示范围：仅改 PC 列表列头、PC 详情 Modal、移动端详情「费用明细」与 `adjust_pending` 响应卡的加价合计；不修改 `TechRepairSections.jsx` / `MyRepairs.jsx` / Payment 页 / 后端 handler | Architect（依据 Issue 期望 3「H5/weapp 详情的费用明细和 PC 列表 quote_total_cents」） | 已锁定：Out of Scope 明列；R4 回归覆盖既有移动端详情/列表测试 | 若发现其他表面属用户面阻塞 → 按住 HOLD 升级 `plan_gap`，不静默扩张 |
| D4 前端派生唯一来源：PC 与移动端各自在同端 util（`repairAccess.js` / `repairService.js`）实现同名 `repairQuoteTotals(rr)`，公式/键名逐字一致；页面组件不再手写合计算术（`RepairServiceDetail.jsx` 的 `quoteTotal` 改调 helper）；`sumRepairServiceQuoteCents` 保持不变 | Architect（依据跨端目录不可直接共享、避免各页面重复派生） | 已锁定：R3 覆盖 PC helper；R2/R4 覆盖移动端 helper 与页面；R4 构建/回归 | 无 |
| D5 核心文档先行修订（`[Core Update Required]`）：`docs/spec/ui/ui.md` §3.25/§3.29、`docs/spec/api/api.md` §7.15.2c/§7.15.3、`docs/cases/repair-service.md` RS-12；先文档后代码 | Architect（依据 AGENTS `## Core Documents` 与 #3677/#3724 先例） | 已锁定：R5 4 个文档 token 全为 1 | 无 |
| D6 标签/检查模块与证据运行方式：`WARN:CHECK_UNKNOWN_TAG enhancement` / `size:S` 登记为流程/规模标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；R1–R5 各自单行命令 `bash scripts/verify-3718.sh rN`，重命令经 `heavy-run.sh --scope host` 持锁；Chromium 缺失 R1 判 FAIL 不得 SKIP；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |
| D7 既有断言无翻转：既有移动端拆分测试断言 `新总价` 子串与金额（新标签 `新总价（不含物流费）` 仍包含「新总价」）；历史测试断言 `新修理费总价`/`加价后修理费` 且无 `加价后工时费`/`加价后物料费`（本单保留历史标签、不渲染拆分行）；#3727 移动端断言（`repair-service-3727.test.jsx:266` 拒绝旧 `物流费预估`、保留 `物流费/上门费预估`/`上门/发回地址`）与 PC 断言（`verify-3727-pc.mjs:293` 同口径）保持；本单新增文本使用 `物流费/上门费预估`，不含旧子串 `物流费预估`；PC `repairAccess-3656.test.mjs` 对 `sumRepairServiceQuoteCents`/源码接线的断言不变 | Architect（依据 AGENTS「语义变更：必须翻转旧断言」与 #3727 代码核对后确认无冲突） | 已锁定：R4 定向回归包含上述所有既有测试（含 `repair-service-3727`）且 `MOBILE_REGRESSION_EXIT=0`；`verify-3718-pc.mjs` 断言不含旧标签 `物流费预估` | 若既有断言因实现失败 → 按实际语义判定：冲突则修订或 `plan_gap`，不得静默放宽 |

## Out of Scope

- 不改后端任何 handler、模型、迁移、字段名、接口响应结构、补差公式（`repairServicePaymentAmount` / `adjustPendingDiff`）、结算公式（`repairServiceActualCents` / `Dispatch`）与支付金额；`quote_total_cents` 计算公式保持不变。
- 不改 `TechRepairSections.jsx`（维修师工作台卡片金额）、`MyRepairs.jsx`（用户列表金额）、`Payment.jsx` / `pages-weapp/payment/Payment.jsx`、`RepairRequestDetail.jsx`（历史维修工单）的展示；不改 PC 其他页面、`RepairConfigPage.jsx`、通知中心。
- 不改 `docs/cases/h5-weapp-differences.md`（H5/weapp 共用同一 `.jsx`，无新增可接受差异）；不改 `docs/topics/iam/iam.md`（symlink）；不改 `docs/spec/features.md` / `README.md`（无相关章节）。
- 不修改 `backend/handlers/repair_service*_test.go` 等既有后端测试；不新增后端测试（本单无后端逻辑变更）。
- 不运行全量 `npm run smoke` / 全量后端测试作为行级证据（全量回归由批次 gate 承担）；不执行预生产部署、preweb/真机人工复测（accept 后人工验收清单另行）；不修改与 #3718 无关的既有页面/测试。

### Workload

- Size: S
- Basis: 前端 4 文件（PC util + PC 页面 + 移动端 util + 移动端页面）+ 2 个前端测试文件 + 1 个 PC 渲染脚本 + 1 个证据 runner（5 行合同）+ 5 个证据产物 + 3 份文档同步 + plan/evidence/pre-ready 文件；无后端变更、无迁移、无新增端点、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-pc/src/utils/repairAccess.js`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-pc/tests/repairQuoteTotals-3718.test.mjs`
- `frontend-mobile/src/utils/repairService.js`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-quote-total-3718.test.jsx`
- `scripts/verify-3718-pc.mjs`
- `scripts/verify-3718.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/repair-service.md`

证据产物：

- `docs/evidence/3718/plan.md`
- `docs/evidence/3718/R1-pc-list-detail-quote-render.txt`
- `docs/evidence/3718/R2-mobile-detail-quote-render.txt`
- `docs/evidence/3718/R3-pc-quote-helper.txt`
- `docs/evidence/3718/R4-regression-builds.txt`
- `docs/evidence/3718/R5-docs-sync.txt`
- `docs/evidence/3718/evidence.json`
- `docs/evidence/3718/pre-ready-3718.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*


