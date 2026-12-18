## Accepted Plan (Rev 2)

Issue: #3582 — [Follow-up of #3578] 乐币抵扣口径收口：cap 基数券后租金与统一入口
Checks-Index: v1

Tags: code:go, code:js, doc, workflow

> **selector（唯一权威）**：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,code:js,doc,workflow" --files "backend/handlers/gift_pay_ratio.go,backend/handlers/gift_points_policy.go,backend/handlers/user_rental.go,backend/handlers/payment_calculate.go,backend/handlers/wechatpay_prepay.go,backend/handlers/gift_cap_3419_test.go,backend/handlers/gift_points_policy_3578_test.go,backend/handlers/gift_points_policy_3582_test.go,frontend-mobile/src/utils/giftPoints.mjs,frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages-weapp/payment/Payment.jsx,frontend-mobile/scripts/page-smoke/payment-gift-entry-3582.test.jsx,scripts/verify-3582.sh,scripts/verify-3578.sh,docs/spec/api/api.md,docs/evidence/3582/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> * `WARN:CHECK_UNKNOWN_TAG`：无。
> * `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,audit-report-template.md,delivery-self-proof.md,evidence-provenance.md,golden-acceptance.md,investigation-packet.md,multi-node-collaboration.md,plan-source.md,pre-ready.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`（逐项登记，不静默忽略）。
> * 未选中模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage`（本单同步修订核心文档 `docs/spec/api/api.md`，并复核 `docs/spec/features.md` 与权威文档 `docs/cases/membership.md` 已与冻结口径一致；见 `## Core Update`，文档断言由 R5 验证）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（不新增外部 API 错误处理；prepay 入口与 cap 校验在写库前显式 40002 返回）；`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（新增 handlers 定向测试、前端 render 测试与 R1–R7 证据）；`SKIP:CHECK_NOT_SELECTED reachability`（入口均经 httptest 真实 handler 路由断言；前端经真实组件 `render(` 断言）；`SKIP:CHECK_NOT_SELECTED evidence-provenance`（`verify-3582.sh` 使用 `scripts/verify-lib.sh` provenance）；`SKIP:CHECK_NOT_SELECTED golden-acceptance`（本计划给出 G0 表与负例）；`SKIP:CHECK_NOT_SELECTED multi-node-collaboration`（不新增锁逻辑；重命令经 `heavy-run.sh --scope host`）；`SKIP:CHECK_NOT_SELECTED frontend-diag`（前端改动为条件渲染，有 render 测试覆盖）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R4 用 vitest jsdom 真实 `render(` + DOM 验证 H5/weapp；未新增原生 HTML 控件）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（沿用既有中文标签「使用乐币」）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无新增 section/locale/export 体系）；`SKIP:CHECK_NOT_SELECTED render-smoke-check`（R4 已做 jsdom render，R7 做 H5/weapp 构建与 wxml 探针）；`SKIP:CHECK_NOT_SELECTED import-removal`（无整文件删除/模块移除）；`SKIP:CHECK_NOT_SELECTED api-path-check`（端点已由 `scripts/api-endpoint-check.sh --check docs/evidence/3582/plan.md` 校验）；`SKIP:CHECK_NOT_SELECTED contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence` / `db-migration-check` / `migration-audit`（无结构性契约/外部 API/数据回放/模型或 DDL 变更）。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / plan-lint / api-endpoint-check；未运行 `go build/test`、`npm`、`make`、全量 pre-ready、不创建 worktree、不连库。重命令与证据在 `/work` 由 heavy 结点生成。

## 前置状态（#3578 Rev 4 重置后，baseline `origin/develop` @ `6837bfdd7`）

- `#3578` 已按 Owner 2026-12-18 Rev 4 重置并合入（PR #3611，`status:done`），其交付为：文档 8 份口径收敛 + `backend/handlers/gift_points_policy.go` / `gift_points_policy_3578_test.go` + 三个现有入口的针对性运行时守卫。
- **旧 Rev 1 计划假设的 `docs/cases/gift-points-contract.md`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt` 已被 #3578 Rev 4 明确废弃，不存在于 `origin/develop`；本单不创建、不恢复、不引用它们，Issue 中「清除 allowlist 条目」在本基线下为 N/A（无条目可删）。**
- #3578 已完成的部分（本单不重复造轮子，只在其上补齐缺口）：
  - `giftPointsAllowedOrderType`（仅 `rent`/`renewal`）、`orderRentBaseCents`（`pricing_breakdown.total_amount`）、`resolvePrepayGiftBaseCents`（rent 取订单券后租金、renewal 取最新续期记录 `Amount`）；
  - `POST /api/rental/calculate` 基数已为仅租金 `totalRentCents`（不含押金/物流）；
  - `POST /api/pay/calculate` 非 rent/renewal 类型 `max_gift_amount=0`，rent/renewal 基数 `giftCapBaseCents` 已为券后租金；
  - `POST /api/pay/prepay` 已拒绝非 rent/renewal 带 `gift_used>0`（membership 文案「会员费不支持乐币抵扣」，其余「该支付类型不支持乐币抵扣」）、拒绝非整元/整点 `gift_used`（「乐币必须为整点数（100 分/点）」）、基数用 `resolvePrepayGiftBaseCents`；
  - `gift_cap_3397_test.go` 已断言报价 900 元 / 支付 90000 分（仅租金基数）；`docs/spec/api/api.md` / `features.md` / `membership.md` 中「本单实收/应付总额/当前级别 pay_ratio」旧串已清零。

## 现状核对（只读，baseline `origin/develop` @ `6837bfdd7`；行号开工后复核）

| # | 剩余缺口 | 证据（基线可复现位置） |
|---|----------|--------------------------|
| 1 | `POST /api/rental/calculate` 比例仍取实时浮点 `resolveGiftPayRatio`，cap 用 `math.Floor(float64(giftCapBaseCents) * ratio)` 再 `/100`，未使用整数比与唯一公式 `services.CalcPointsCap`；`pay_ratio=0` 时 OK，但 0.335 等十进制比例存在浮点尾差风险 | `backend/handlers/user_rental.go:1890-1907`（`resolveGiftPayRatio`、`math.Floor`） |
| 2 | `POST /api/pay/calculate` 比例取实时 `resolveGiftPayRatio`（`getWalletInfo`），未优先订单快照 `points_policy_snapshot`；cap 为 `max_gift_amount = floor(giftCapBaseCents × ratio × 100)/100` 分，未整点（如 6800 分×0.3=2040 分 = 20.4 点，违反「1 乐币=1 元、整点约束」）；`max_gift_ratio` 返回实时比例而非快照比例 | `backend/handlers/payment_calculate.go:109-114, 120-147, 168-190, 410-435` |
| 3 | `POST /api/pay/prepay` cap 块比例取实时 `resolveGiftPayRatio`，未使用订单快照；cap 用 `math.Floor(float64(rentBaseCents) * ratio)` 分（未走 `CalcPointsCap` 唯一整点公式）；快照有效但实时策略变化时会放行超额乐币 | `backend/handlers/wechatpay_prepay.go:388-416`（`:405` 基数、`:410-412` 实时比例与浮点上限） |
| 4 | legacy `POST /api/user/orders`（`CreateOrder`）比例解析顺序为「旧 `points_policies` 先于 `gift_policies`」且 `PayRatio > 0` 会跳过合法的 `pay_ratio=0`，与统一 resolver（`gift_policies → points_policies → 0.3`）冲突；`BatchCreateOrder` 快照仍写旧 `gift_policies` 格式（无 `ratio_num`/`ratio_den`） | `backend/handlers/user_rental.go:829-859`、`:945-962`、`:1485-1501`；`backend/handlers/gift_pay_ratio.go:23-34` |
| 5 | 前端支付页乐币入口未按业务类型限制：H5 条件仅排除 refund/appeal/优惠码/金额/上限（`pType !== 'appeal'`）；weapp 仅额外排除 `membership`；维修/定损/补缴/丢失类型在 `maxGift>0` 时仍会展示入口；prepay 请求体 `gift_used` 对所有非 membership 类型都会带 `giftUsed` | `frontend-mobile/src/pages/Payment.jsx:267, 463, 492`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:440, 662` |
| 6 | 文档仍残留「支付侧不取整元」旧口径与公式：`api.md` §8.11.1 写 `max_gift_amount = floor(券后租金 R_after_coupon 分 × max_gift_ratio × 100) / 100`；§8.11.2 prepay 未写「快照比例 + 整点上限」；§8.12 示例 `wallet.max_gift_amount=2040`、「支付侧不取整元/粒度不等式/禁止严格相等」。`features.md` 与 `membership.md` 已与冻结口径一致（整点 + 快照 + 券后租金），开工时复核无残留即可 | `docs/spec/api/api.md:5667, 5704, 6383, 6387-6392`；`git grep -n -E '支 付侧不取整元\|不取整元\|max_gift_amount=2040\|floor\\(amount × max_gift_ratio' -- docs`（基线 grep 仅 api.md 命中，features/membership 无） |
| 7 | 既有契约测试固化非整点旧语义：#3419 断言 `Q2_PAY_MAX_GIFT_CENTS=2040` / `Q2_STRICT_EQUAL=0` / `Q2_DIFF_CENTS=40`；#3578 的 `gift_points_policy_3578_test.go` 断言 rent 50 分基数下 `max_gift_amount=50`（整点后为 0 点），其 runner `scripts/verify-3578.sh` 同步断言 `GUARD_RENT_PAY_MAX_GIFT_CENTS=50`。`gift_cap_3397_test.go` 已由 #3578 改为整点（900/90000）无需翻转；#3521 / #2362 保持通过（夹具押金 0、gift_used 整数、仅 PointsPolicy 时快照 `source=points_policy`） | `backend/handlers/gift_cap_3419_test.go:203-292`；`backend/handlers/gift_points_policy_3578_test.go:211-250`；`scripts/verify-3578.sh:255-300`；`backend/handlers/gift_cap_3397_test.go:228-305`；`backend/handlers/payment_gift_3521_test.go`；`backend/handlers/user_rental_points_2362_test.go:170-235` |

## 变更设计（实现前锁定）

### D1 统一比例解析与快照工具（单一权威，供四入口复用）

- `backend/handlers/gift_pay_ratio.go`：
  - 新增 `giftRatioResolution` 结构（`Num, Den int64`、`Ratio float64`、`Source string`、`ScopeType string`、`ScopeID *string`、`OK bool`）与 `resolveGiftRatioWithSource(db, levelID, tenantID, orgID) giftRatioResolution`：
    - 优先级固定：`services.GetGiftPolicyByLevel(db, levelID)` 非 nil → 用 `pointsRatioFromDecimal(policy.PayRatio)` 得整数比，`source="gift_policy"`；**`pay_ratio=0` 合法为 `0/1`（禁止抵扣），不得跳过**；若该行比例超出 0~1 → `OK=false`（fail-closed）。
    - 否则 `queryApplicablePointsPolicies(db, tenantID, orgID)` 按既有 `policyPriority` 排序取首条（site > merchant > system）→ `pointsRatioFromDecimal(policies[0].MaxPayRatio)`，`source="points_policy"`，记录 `ScopeType`/`ScopeID`；解析失败 → `OK=false`。
    - 否则 `source="default"`、`3/10`、`Ratio=0.3`、`OK=true`。
  - `resolveGiftPayRatio` 保留签名并委托上述函数（`OK=false` 时返回 0），仅兼容既有调用；不得再手写第二份优先级。
- `backend/handlers/gift_points_policy.go`（在 #3578 既有 helper 基础上新增，保留 `giftPointsAllowedOrderType` / `orderRentBaseCents` / `resolvePrepayGiftBaseCents` 不动）：
  - `resolveOrderPointsRatio(db *gorm.DB, order models.Order) (num, den int64, ok bool)`：
    1. 先读 `order.PointsPolicySnapshot`：可解析 `ratio_num`/`ratio_den`（整数、`den > 0`、`0 <= num <= den`，含 `0/1`）→ 直接返回（快照优先、不可被实时策略覆盖）；
    2. 快照存在但仅有合法 `pay_ratio`（旧格式，0~1）→ 用 `pointsRatioFromDecimal` 归一化为整数比返回（仍属快照口径，不溯既往）；
    3. 快照缺失或坏字段（den<=0、num<0、num>den、非整数、非数字）→ 只读回退：按 `order.UserID` 查 `users.membership_level_id`，调 `resolveGiftRatioWithSource(db, levelIDOrZero(level), order.TenantID, order.OrgID)`；回退失败返回 `ok=false`；不回写旧快照。
  - `buildPointsPolicySnapshot(db *gorm.DB, levelID int, tenantID, orgID string) (string, bool)`：调 `resolveGiftRatioWithSource` 生成快照 JSON，字段固定为 `pay_ratio`、`ratio_num`、`ratio_den`、`source`；`source="points_policy"` 时附 `scope_type`/`scope_id`；`OK=false` 返回 `("", false)`。供 `CreateOrder` 与 `BatchCreateOrder` 共用（`source` 保持 `points_policy`/`gift_policy` 以兼容 #2362 断言）。
  - `resolvePrepayGiftBaseCents` 保持 #3578 语义（rent 取 `orderRentBaseCents`，renewal 取最新 `order_type='renewal' AND type='payment'` 记录 `Amount`），仅在 prepay 内补充读取同一订单行用于快照比例解析。
- cap 公式唯一出口仍是 `services.CalcPointsCap(rAfterCouponCents, ratioNum, ratioDen)`（返回整点）；禁止新增第二套 cap 公式。统一校验复用 `validatePointsUsage`（负数/非整点/cap 超限拒绝）。

### D2 `POST /api/rental/calculate`：整数比 + CalcPointsCap（整点）与余额夹取

- `backend/handlers/user_rental.go` `CalculateRental`：
  - 比例改用 `resolveGiftRatioWithSource(db, levelIDOrZero(localUser.MembershipLevelID), middleware.GetTenantID(ctx), middleware.GetOrgID(ctx))`；
  - 基数保持 `totalRentCents`（仅租金；不含 `depositCents`/物流；`cash_to_pay` 仍为 `totalRentCents + depositCents` 不变）；
  - `capPoints, err := services.CalcPointsCap(totalRentCents, res.Num, res.Den)`；`!res.OK || err != nil` → `capPoints = 0`；
  - 响应 `gift_points_max = min(balancePoints, capPoints)`（`balancePoints = floor(balanceCents/100)`；无 localUser 或余额读取失败时为 0/cap 夹取按现有语义）；删除 `math.Floor(float64(giftCapBaseCents) * ratio)` 浮点逻辑；响应保留 `total_rent`/`deposit`/`shipping_fee`/`cash_to_pay` 原口径。

### D3 `POST /api/pay/calculate`：快照比例 + 整点上限（仅 rent/renewal 非零）

- `backend/handlers/payment_calculate.go`：
  - `PaymentCalculateResponse` 增内部字段（`json:"-"`，不输出）：`giftRatioNum int64`、`giftRatioDen int64`、`giftRatioOK bool`（`giftCapBaseCents` 保住 #3578 语义）。
  - `loadRentPayment`：保持 `resp.Amount = rentAfterCoupon + Deposit + ShippingFee`、`giftCapBaseCents = orderRentBaseCents(order)`；并调 `resolveOrderPointsRatio(db, order)` 写 `giftRatioNum/Den/OK`；`pricing_breakdown` 缺失/无效时 `giftCapBaseCents=0`、`giftRatioOK=false`。
  - `loadRenewalPayment`：保持 `resp.Amount = record.Amount`（券后租金）；`giftCapBaseCents = record.Amount`；按 `order_id = id` 加载 `models.Order` 并调 `resolveOrderPointsRatio(db, order)` 写比例字段；订单缺失/比例无效 → `giftRatioOK=false`。
  - 其余 loader（repair/requote/damage/refund/deposit-refund/payment_shortfall 等）不设置 `giftCapBaseCents`/`giftRatioOK`（均 false）。
  - `CalculatePayment` 最终钱包赋值替换 `:109-114`：若 `resp.Wallet != nil`：默认 `MaxGiftAmount=0`、`MaxGiftRatio=0`；仅当 `giftPointsAllowedOrderType(req.Type) && resp.giftRatioOK && resp.giftCapBaseCents > 0 && resp.Amount > 0` 时调 `services.CalcPointsCap(resp.giftCapBaseCents, resp.giftRatioNum, resp.giftRatioDen)`，成功后 `MaxGiftAmount = float64(capPoints * 100)`（整点×100 分）、`MaxGiftRatio = float64(num)/float64(den)`；失败保持 0。非 rent/renewal 类型即使 `Amount>0` 也返回 0。
  - `getWalletInfo` 保留既有签名与内部计算（`gift_policy_test.go` 直接断言其返回值），仅在 `CalculatePayment` 中按快照覆写 rent/renewal 的钱包上限/比例。

### D4 `POST /api/pay/prepay`：快照比例 + 整点上限（入口类型/整点校验沿用 #3578）

- `backend/handlers/wechatpay_prepay.go`：
  - 入口校验保持 #3578 现状（负值 → 整点/整元 → 优惠码互斥 → 非 rent/renewal 拒绝），不改文案与顺序；
  - `if giftUsedCents > 0` 块保持校验顺序：`resolvePrepayGrossCents` 金额一致性 → 用户/余额（`乐币余额不足` 先于 cap）→ 基数 `resolvePrepayGiftBaseCents`；
  - 新增快照比例 cap：按 `effectiveOrderID` 加载 `models.Order`（缺失 → 40002 `乐币比例配置无效，暂不可使用乐币`），调 `resolveOrderPointsRatio(db, order)`；`!ok` → 40002 同上；`capPoints, err := services.CalcPointsCap(int64(rentBaseCents), num, den)`；`err != nil || giftUsedCents > models.Cents(capPoints*100)` → 40002 `乐币抵扣超出本单上限`；删除 `resolveGiftPayRatio` 与 `math.Floor(rentBaseCents * ratio)` 计算；
  - 通过后 `baseAmount = grossCents - giftUsedCents`、`record.GiftPointsUsed = giftUsedCents`（既有逻辑不变），合法 rent/renewal 纯乐币 0 元路径保持可用。

### D5 `POST /api/user/orders`（legacy）与 batch：统一 resolver 与快照

- `backend/handlers/user_rental.go` `CreateOrder`：
  - 删除 `:829-859` 手写「points_policies 先于 gift_policies 且 `PayRatio > 0` 跳过」解析；改用 `resolveGiftRatioWithSource(db, levelIDOrZero(userWallet.MembershipLevelID), effectiveTenantID, effectiveOrgID)`（优先级 `gift_policies → points_policies → 0.3`，`pay_ratio=0` 合法为 0/1）；
  - 乐币使用校验：若 `req.GiftPointsUsed > 0` 且 `!res.OK` → 40002 `该订单的乐币比例无法确定，暂不可使用乐币`；合法比例下 `validatePointsUsage(int64(rentAfterCouponCents), usedCents, res.Num, res.Den)`（基数仍为 `rentSubtotal` = `pricingBreakdown.TotalAmount`，优惠码已计入、不含押金/运费；负数/非整点/cap 超限沿用既有文案）；删除 `capRatioResolved`/`capPolicyRow`/`capPolicyPayRatio` 局部变量；
  - 快照改用 `buildPointsPolicySnapshot(db, levelIDOrZero(userWallet.MembershipLevelID), effectiveTenantID, effectiveOrgID)` 生成并写入 `order.PointsPolicySnapshot`（`res.OK` 为 false 且未用乐币时不写或保持现有风格，但不得造假比例；见损坏输入拒绝规则）；
  - `BatchCreateOrder` 快照 `:1485-1501` 改用同一 `buildPointsPolicySnapshot`（不再写旧 `source=gift_policies` 无整数比格式），不新增乐币入口，不改订单金额计算。
- 结果：`POST /api/user/orders` 的券后租金基数与整点校验叠加统一快照比例，后续 `pay/calculate` / `pay/prepay` 可只读该快照得到同一上限。

### D6 前端：仅 rent/renewal 展示乐币入口，双端共用类型判定

- 新增 `frontend-mobile/src/utils/giftPoints.mjs`：
  - `export const GIFT_POINTS_ALLOWED_TYPES = ['rent', 'renewal']`
  - `export function isGiftPointsAllowedType(type) { return type === 'rent' || type === 'renewal' }`
  - `export function shouldShowGiftEntry({ type, appliedCoupon, amountCents, maxGiftCents }) { return !appliedCoupon && isGiftPointsAllowedType(type) && Number(amountCents) > 0 && Number(maxGiftCents) > 0 }`
- `frontend-mobile/src/pages/Payment.jsx` 与 `frontend-mobile/src/pages-weapp/payment/Payment.jsx`：
  - 引入 `isGiftPointsAllowedType` / `shouldShowGiftEntry`；`const giftAllowed = isGiftPointsAllowedType(pType)`；
  - 乐币区块渲染条件分别替换 `:267`（H5 `!isRefund && !appliedCoupon && pType !== 'appeal' && data.amount > 0 && maxGift > 0`）与 `:662`（weapp 另含 `pType !== 'membership'`）为 `!isRefund && shouldShowGiftEntry({ type: pType, appliedCoupon, amountCents: data.amount, maxGiftCents: maxGift })`；
  - prepay 请求体 `gift_used` 改为 `appliedCoupon || !giftAllowed ? 0 : giftUsed`（H5 `:463`、`:492` 两处；weapp `:440` 一处，删除 `pType === 'membership' ? 0 :` 旧分支），确保 repair/repair_service/damage/payment_shortfall/loss/membership 永不提交非零乐币；
  - 沿用现有中文「使用乐币」标签与输入控件，不新增原生 HTML 标签；weapp 沿用 Taro `View/Text/Input`；不改优惠码、金额/退款展示与 provider 逻辑。

### D7 文档核心更新（Core Update）

- `docs/spec/api/api.md`：更新 §8.11.1 钱包说明（`max_gift_amount` = 整点 cap × 100 分；基数仅券后租金；比例优先 `points_policy_snapshot` 的 `ratio_num`/`ratio_den`，缺失回退统一 resolver）、§8.11.2 prepay（快照比例 + 整点 cap 说明，保留既有类型/整点拒绝与文案）、§8.12 示例与唯一算式（`capPoints = floor(R_after_coupon_cents × ratio_num / (100 × ratio_den))`；`gift_points_max = min(余额点数, capPoints)`；`wallet.max_gift_amount = capPoints × 100`；示例 `total_rent=6800, deposit=2000, cash_to_pay=8800, ratio=3/10 → cap=20 点, gift_points_max=20, max_gift_amount=2000`；删除「支付侧不取整元 / 粒度不等式 / 禁止严格相等」段与 2040 旧示例）。
- `docs/spec/features.md` 与 `docs/cases/membership.md`：基线核对已与冻结口径一致（仅 rent/renewal、券后租金、快照比例、整点、不取整元旧串为零）；开工时若 grep 发现任何残留冲突串则按同口径修订，否则不改内容（R5 断言两者保持对齐）。

### D8 被翻转的既有断言与测试设计

- 新增 `backend/handlers/gift_points_policy_3582_test.go`（`package handlers`，使用 `testfixtures.SetupTestDB` / `SeedTenantFK` / `SeedPricingTemplateFK` / `SeedOrderParents` / `SeedUserFK` / `SeedInstrumentFK` / `SetupWechatPayMock` / `seedPointsBatch` / `testutil.SetDB` / `testutil.MakeOrderingCustomer` / `MakeCustomer`；禁止裸连接/DDL/TRUNCATE；每个测试自建夹具）：
  - `TestGiftPointsCapBase3582`（R1）：
    1. 夹具乐器 100 元/天、押金 200 元；商户定价单档无折扣；订单 rent 30 天=300000 分、deposit 20000 分、shipping 5000 分、`pricing_breakdown={"total_amount":300000}`、快照 `{"ratio_num":3,"ratio_den":10,"pay_ratio":0.3,"source":"points_policy"}`、余额 500000 分（5000 点）、GiftPolicy level0=0.3；挂载 `POST /api/rental/calculate` 与 `POST /api/pay/calculate`；
    2. 报价（days=30）：断言 `total_rent=300000`、`deposit=20000`、`shipping_fee=5000`、`cash_to_pay=320000`、`gift_points_max=900`（非 960）；支付 calculate（type=rent）：断言 `amount=320000`、`wallet.max_gift_amount=90000`（900 点×100 分，非 96000）、`wallet.max_gift_ratio=0.3`；`gift_points_max*100 == max_gift_amount`；
    3. 整点抗回归：另建订单 rent 6800 分、deposit 0、快照 3/10；`POST /api/pay/calculate`（type=rent）断言 `wallet.max_gift_amount=2000`（20 点×100 分；旧非整点 2040 必须不出现），并断言不等于 2040；
    4. 输出 token：`QUOTE_CAP_YUAN=900`、`PAY_MAX_GIFT_CENTS=90000`、`QUOTE_PAY_UNIT_PARITY=1`、`QUOTE_DEPOSIT_INCLUDED=0`、`PAY_DEPOSIT_INCLUDED=0`、`SHIPPING_EXCLUDED=1`、`PAY_AMOUNT_CENTS=320000`、`WHOLE_POINT_CAP_CENTS=2000`、`NON_WHOLE_CAP_REJECTED=1`。
  - `TestGiftPointsPrepayPolicy3582`（R2）：
    1. 表驱动拒绝：对 `repair`/`damage`/`payment_shortfall`/`loss`/`membership` 请求 `POST /api/pay/prepay` `{order_id:<uuid>,order_type:<type>,amount:1,gift_used:1}`，断言 HTTP 400 + `code=40002` + 对应消息（membership=`会员费不支持乐币抵扣`，其余=`该支付类型不支持乐币抵扣`）+ `order_payment_records` 计数不增加；
    2. 非整点：订单 `total_amount=10000`、押金 0、快照 `ratio_num=1,ratio_den=1`，请求 `{order_type:"rent",order_id,amount:99.5,gift_used:0.5}` → 40002 `乐币必须为整点数（100 分/点）` 且无记录；
    3. 快照优先/超限：订单 `total_amount=300000`、押金 0、shipping 0、快照 3/10、余额 500000 分；随后创建/更新 GiftPolicy level0 `pay_ratio=0.9`（实时策略变高）；请求 `{order_type:"rent",order_id,amount:2099,gift_used:901}`（209900+90100=300000）→ 40002 `乐币抵扣超出本单上限`（快照 cap=900 点=90000 分；若误用实时 0.9 上限 2700 点会放行）且无记录；
    4. 整点上限：订单 `total_amount=6800`、快照 3/10；`gift_used=21`/`amount=47`（2100+4700=6800）超整点 cap 20 点=2000 分 → 40002 `乐币抵扣超出本单上限`；`gift_used=20`/`amount=48` 通过（或走 0 元路径同语义）；
    5. 合法路径：订单 `total_amount=10000`、押金 0、快照 1/1、余额 20000 分；rent 纯乐币 `{order_type:"rent",amount:0,gift_used:100}` → 20000 且 `OrderPaymentRecord.status=paid`/`method=points`/`GiftPointsUsed=10000`；renewal 场景（前置最新 `order_type=renewal,type=payment,status=pending,amount=10000,days=10` 记录）请求 `{order_type:"renewal",order_id,amount:0,gift_used:100}` → 20000 且 renewal 记录 `method=points`/`GiftPointsUsed=10000`；
    6. 输出 token：`PREPAY_REPAIR_REJECTED=1`、`PREPAY_DAMAGE_REJECTED=1`、`PREPAY_SHORTFALL_REJECTED=1`、`PREPAY_LOSS_REJECTED=1`、`PREPAY_MEMBERSHIP_REJECTED=1`、`PREPAY_NON_WHOLE_REJECTED=1`、`PREPAY_SNAPSHOT_RATIO_USED=1`、`PREPAY_OVER_CAP_REJECTED=1`、`PREPAY_WHOLE_POINT_CAP_REJECTED=1`、`PREPAY_RENT_ALLOWED=1`、`PREPAY_RENEWAL_ALLOWED=1`。
  - `TestGiftPointsLegacyOrder3582`（R3）：路由 `POST /api/user/orders` +（可选）`POST /api/pay/calculate` + `POST /api/pay/prepay`；夹具参考 #2362（乐器 100 元/天、押金 500 元、默认定价模板、`DiscountPolicy{RentDiscount:0.9}` + `DiscountCode`、`PointsPolicy(system, 0.3)`、余额）：
    1. 30 天订单 + 10% 优惠码 → `rentAfterCoupon=270000`，cap=810 点；`gift_points_used=850` 被拒（>810；旧券前 900/含押金 960 会放行）且不落 orders；`gift_points_used=810` 成功（`GiftPointsUsed=81000`、`Deposit=50000`、`CashPaid=239000`），快照 `ratio_num=3`/`ratio_den=10`/`source=points_policy`；
    2. 非整点 `gift_points_used=810.5` → 400 且不落 orders；
    3. 双策略优先级：同时存在 `GiftPolicy level0 pay_ratio=0.2` 与 `PointsPolicy(system,0.4)` 创建订单 → 快照取 GiftPolicy（`ratio_num=1,ratio_den=5,source=gift_policy`）；仅存在 `GiftPolicy pay_ratio=0` → 创建订单用乐币被拒（0 比例合法禁止，不回退默认 0.3）；
    4. 默认兜底：无任何策略与快照订单调 `buildPointsPolicySnapshot`（或直接建单）得到 `ratio_num=3,ratio_den=10,source=default`；调 `resolveOrderPointsRatio` 验证旧格式仅含 `pay_ratio=0.3` 的快照按 3/10 解析；
    5. 快照不可变：第 1 步订单的 GiftPolicy/PointsPolicy 改为 0.9 后，`POST /api/pay/calculate`（type=rent）得 `wallet.max_gift_amount=81000`（仍 3/10）；`POST /api/pay/prepay` `{order_type:"rent",order_id,amount:2300,gift_used:811}`（230000+81100=311100? 见下方夹具口径：按订单应付总额 = 租金 270000 + 押金 50000 = 320000 分=3200 元，gift 811 + amount 2389 = 3200）→ 40002 拒（若实时 0.9 会放行）；
    6. 输出 token：`ORDER_COUPON_AFTER_BASE=1`、`ORDER_DEPOSIT_EXCLUDED=1`、`ORDER_OVER_CAP_REJECTED=1`、`ORDER_NON_WHOLE_REJECTED=1`、`ORDER_SNAPSHOT_RATIO_NUM=3`、`ORDER_SNAPSHOT_RATIO_DEN=10`、`ORDER_GIFT_POLICY_PRIORITY=1`、`ORDER_SNAPSHOT_IMMUTABLE=1`。
    - 注：第 5 步的 prepay 金额以订单实际 `amount + deposit`（270000+50000=320000 分=3200 元）为准；gift 811 元=81100 分，amount=2389 元=238900 分 → 合计 320000；快照 3/10 的 cap=81000 分 < 81100。
- 既有测试语义翻转（见 `### 被翻转的既有断言`）：
  - `backend/handlers/gift_cap_3419_test.go`：翻转非整点旧预期为整点一致（详见下节）。
  - `backend/handlers/gift_points_policy_3578_test.go`：Q4 rent 50 分基数下 `max_gift_amount` 由 50 变为 0（整点 floor(50 分×1/100)=0 点），注释说明基数仅 50 分；prepay 押金排除用例保持（gift_used=1 元=100 分 > 整点 cap 0 必拒，旧含押金基数 1060 分会放行 100 分，红证仍成立）。
  - `scripts/verify-3578.sh` R2 期望 token `GUARD_RENT_PAY_MAX_GIFT_CENTS` 由 `50` 更新为 `0`（仅更新该 token 预期与日志说明，不改 #3578 的契约口径/其他 token）。
  - `backend/handlers/gift_cap_3397_test.go`：无翻转（#3578 已把旧 960/96000 改为 900/90000，本单验证其继续通过）；`payment_gift_3521_test.go`、`user_rental_points_2362_test.go` 保持通过。
- 新增前端渲染测试 `frontend-mobile/scripts/page-smoke/payment-gift-entry-3582.test.jsx`（vitest jsdom + `@testing-library/react` `render(`/`screen`/DOM；参考 `payment-gift-3521.test.jsx` 的 fetch/Taro stub；每题独立 render + cleanup）：
  - 桩 `/pay/calculate` 对所有类型返回 `amount=10000`、`wallet={promo_points:10000,max_gift_amount:10000,max_gift_ratio:1}`（故意给非零上限，证明前端按类型限制而不是依赖后端 0）；membership 用 `?type=membership&amount=10000` 本地渲染；rent 额外桩 `/credit-status` 返回 `requires_assessment:false,credit_state:"approved"`；
  - H5 依次渲染 `rent`、`renewal`、`repair`、`repair_service`、`damage`、`payment_shortfall`、`loss`、`membership`：rent/renewal DOM 出现「使用乐币」区块与数值输入框；其余类型不出现；`repair` 场景点支付按钮并断言 `/pay/prepay` 请求体 `gift_used===0`；
  - weapp 同类型矩阵（参考 `payment-return-notice-3084.test.jsx` 的 `pages-weapp/payment/Payment` 渲染与 Taro stub）：rent/renewal 出现「使用乐币」，其余不出现；
  - 输出 R4 token：`H5_RENT_GIFT_ENTRY=1`、`H5_RENEWAL_GIFT_ENTRY=1`、`H5_REPAIR_GIFT_ENTRY=0`、`H5_REPAIR_SERVICE_GIFT_ENTRY=0`、`H5_DAMAGE_GIFT_ENTRY=0`、`H5_PAYMENT_SHORTFALL_GIFT_ENTRY=0`、`H5_LOSS_GIFT_ENTRY=0`、`H5_MEMBERSHIP_GIFT_ENTRY=0`、`H5_DISALLOWED_GIFT_USED_ZERO=1`、`WEAPP_RENT_GIFT_ENTRY=1`、`WEAPP_RENEWAL_GIFT_ENTRY=1`、`WEAPP_REPAIR_GIFT_ENTRY=0`、`WEAPP_REPAIR_SERVICE_GIFT_ENTRY=0`、`WEAPP_DAMAGE_GIFT_ENTRY=0`、`WEAPP_PAYMENT_SHORTFALL_GIFT_ENTRY=0`、`WEAPP_LOSS_GIFT_ENTRY=0`、`WEAPP_MEMBERSHIP_GIFT_ENTRY=0`、`R4_VITEST_EXIT=0`。

### D9 证据 runner `scripts/verify-3582.sh`

- 新增标准 runner（`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3582`，末行 `verify_lib_finish 3582`，支持 `r1`–`r7`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；禁 `tmp/` 产物；产物在 fix commit 后干净工作树生成 `dirty=false`）：
  - `r1`：`cd backend && go test ./handlers -run '^TestGiftPointsCapBase3582$' -count=1 -v`，采集/断言 R1 token；产物 `docs/evidence/3582/R1-cap-base-parity.txt`。
  - `r2`：`cd backend && go test ./handlers -run '^TestGiftPointsPrepayPolicy3582$' -count=1 -v`，采集/断言 R2 token；产物 `docs/evidence/3582/R2-prepay-policy.txt`。
  - `r3`：`cd backend && go test ./handlers -run '^TestGiftPointsLegacyOrder3582$' -count=1 -v`，采集/断言 R3 token；产物 `docs/evidence/3582/R3-legacy-order-snapshot.txt`。
  - `r4`：Node 22 下 `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/payment-gift-entry-3582.test.jsx`，采集/断言 R4 token；产物 `docs/evidence/3582/R4-mobile-gift-entry.txt`。
  - `r5`：静态（不依赖已废弃的 guard/allowlist）：断言 `docs/spec/api/api.md` 含 `仅 rent/renewal 可使用乐币`、`points_policy_snapshot`、`ratio_num`、`ratio_den`、`整点`、`2000`（整点示例）且不含 `floor(amount × max_gift_ratio`、`本单实收（租金 + 押金`、`支 付侧不取整元`/`支付侧不取整元`、`max_gift_amount=2040`、`gift_points_max": 26`、`不取整元`；`docs/spec/features.md` 含 `券后租金`、`points_policy_snapshot`、`整点` 且不含 `floor(应付总额 × pay_ratio)`、`A1 = floor(R1 × 当前级别 pay_ratio)`；`docs/cases/membership.md` 含 `券后租金`、`points_policy_snapshot`、`整点` 且不含 `A0 ≤ floor(应付租金 × 当前级别 pay_ratio)`、`A1 = floor(R1 × pay_ratio)`；`frontend-mobile/src/utils/giftPoints.mjs` 存在且导出 `isGiftPointsAllowedType`/`shouldShowGiftEntry`；H5/weapp `Payment.jsx` 均 import 并使用共享 helper，且不含旧乐币区块条件 `pType !== 'appeal' && data.amount > 0 && maxGift > 0`（weapp 另不含 `pType !== 'membership' && data.amount > 0 && maxGift > 0`）；两个 prepay body 均不含 `appliedCoupon ? 0 : giftUsed`/`appliedCoupon ? 0 : (pType === 'membership' ? 0 : giftUsed)` 旧写法；`scripts/gift-points-guard.sh` / `scripts/gift-points-guard-allowlist.txt` / `docs/cases/gift-points-contract.md` 不存在（#3578 Rev4 已废弃且本单不创建）；输出 R5 token；产物 `docs/evidence/3582/R5-docs-static.txt`。
  - `r6`：重命令：`cd backend && go build ./...`；`cd backend && go test ./handlers -run '^(TestGiftPointsCapBase3582|TestGiftPointsPrepayPolicy3582|TestGiftPointsLegacyOrder3582|TestGiftPointsPolicyGuards3578|TestGiftCapQuoteMatchesPayment3397|TestGiftCapRatioResolution3397|TestGiftCapZeroRatio3397|TestGiftCapWholeYuanGranularity3419|TestPrepayGiftZeroCash_3521|TestGiftCallbackPersist_3521|TestPrepayGiftValidation_3521|TestWalletInfo_PromoPointsCents|TestGiftPolicyAffectsPaymentCalculate|TestPointsRatioSnapshot_2362|TestPointsCapParity_2362|TestOrderSnapshotRatio_2362|TestOrderRejectsBadPoints_2362|TestOrderAmountConsistency_2362)$' -count=1`；采集 R6 token；产物 `docs/evidence/3582/R6-build-regression.txt`。
  - `r7`：移动端：Node 22 变更文件 ESLint（`npx eslint src/utils/giftPoints.mjs src/pages/Payment.jsx src/pages-weapp/payment/Payment.jsx`，`no-undef` 计数 0）；定向 vitest（`payment-gift-entry-3582.test.jsx` + `payment-gift-3521.test.jsx` + `payment-membership-3400.test.jsx` + `payment-credit-hidden-3172.test.jsx`）；`npm run build:h5`；`npm run build:weapp` + wxml 原生 HTML 探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数 0）；采集 R7 token；产物 `docs/evidence/3582/R7-mobile-build-lint.txt`。
- 所有模式 token 由 runner 用 `verify_lib_emit NAME=VALUE` 输出，`verify_lib_finish 3582` 对账失败必 `RESULT: FAIL`；缺 node/go 等基础设施错误 exit 2，不得当 PASS；runner 输出不得出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 自检结论。

### 被翻转的既有断言

- `backend/handlers/gift_cap_3419_test.go`：
  - `Q2_PAY_MAX_GIFT_CENTS` 2040 → 2000（6800 分 × 3/10 整点 20 点 × 100 分）；`Q2_STRICT_EQUAL` 0 → 1（整点后两端逐值相等）；`Q2_DIFF_CENTS` 40 → 0；子例名/注释改为「整点一致」；`Q2_BALANCE_PAY_CENTS` 2040 → 2000；`Q2_BALANCE_QUOTE_YUAN=10`、`Q2_BALANCE_BOUND_HOLDS=0` 保持；新增负例 `Q2_NON_WHOLE_CENTS=2040` 且 `Q2_NON_WHOLE_INCLUDED=0`（旧非整点值不得出现）；`Q2_OLD_DEPOSIT_CAP_CENTS=2640` 负例保留。
  - 理由：`docs/cases/membership.md` M-03/M-06 与 `docs/cases/lease.md` L-06 规定「1 乐币 = 1 元、整点使用、上限 floor(R_after_coupon × ratio_snapshot)」；#3419 旧断言固化的是 #3578 已废止的「支付侧保留分」口径。
- `backend/handlers/gift_points_policy_3578_test.go`：
  - `GUARD_RENT_PAY_MAX_GIFT_CENTS` 50 → 0（rent 基数 50 分、ratio 1.0 → `CalcPointsCap` 整点 floor(50×1/100)=0 点）；注释由「rent-only base 50c」补充「整点后 0 点」；其余断言（非租类型拒绝、非整点拒绝、押金排除 prepay 拒绝、deposit-refund 0、helper）保持不变。
- `scripts/verify-3578.sh`：
  - R2 期望 token `GUARD_RENT_PAY_MAX_GIFT_CENTS` 由 `50` 更新为 `0`（仅该 token 的期望值与日志注释）；不改 #3578 其他 token、合同行或验收逻辑。
- `backend/handlers/gift_cap_3397_test.go`：无需改动（已断言 900/90000）；`backend/handlers/payment_gift_3521_test.go`、`backend/handlers/user_rental_points_2362_test.go` 保持通过。
- 文档旧句「支付侧不取整元 / max_gift_amount=2040 / floor(amount × max_gift_ratio)」属于待更新文档口径，由 R5 静态断言清除，不保留。

## Core Update

[Core Update Required] —— 本单按 #3578 冻结口径收口四个乐币入口的整点 cap、订单快照比例与前端入口，并同步修订与冻结口径冲突的核心文档 `docs/spec/api/api.md`；不改变冻结业务规则本身（以 #3578 冻结口径、`docs/cases/membership.md` M-03/M-06 与 `docs/cases/lease.md` L-06 为准）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §8.11.1 钱包说明 `max_gift_amount = floor(券后租金 R_after_coupon 分 × max_gift_ratio × 100) / 100` 未提快照与整点；§8.11.2 prepay 未写快照比例与整点 cap；§8.12 写 `wallet.max_gift_amount=2040`、「赠点上限 = min(用户乐币余额, floor(券后租金分 × pay_ratio))」及「支付侧不取整元/粒度不等式/禁止严格相等」旧段 | ① §8.11.1 wallet：`max_gift_amount` = 整点 cap × 100 分（整元整点），基数仅券后租金 `R_after_coupon`（rent 取订单 `pricing_breakdown.total_amount`；renewal 取续期券后金额），比例优先订单 `points_policy_snapshot` 的 `ratio_num`/`ratio_den`（旧快照仅 `pay_ratio` 时归一化为整数比；缺失/无效才按 `gift_policies → points_policies → 0.3` 回退）；非 `rent`/`renewal` `max_gift_amount=0`；保留 `仅 rent/renewal 可使用乐币` 字面；② §8.11.2 prepay：补充仅 rent/renewal 允许、其他类型带 `gift_used>0` 返回 40002（既有文案）、`gift_used` 整点/整数元、cap 为券后租金 × 快照比例整点（`CalcPointsCap`）、`amount + gift_used == 应付总额`；③ §8.12 更新示例/算式为整点：`total_rent=6800, deposit=2000, cash_to_pay=8800, pay_ratio=0.3 → cap=20 点, gift_points_max=20, max_gift_amount=2000`，删除含押金/本单实收/不取整元/粒度不等式旧段，改为 `capPoints = floor(R_after_coupon_cents × ratio_num / (100 × ratio_den))`、`gift_points_max = min(余额点数, capPoints)`、`wallet.max_gift_amount = capPoints × 100`；保留 `cash_to_pay = total_rent + deposit` 与 `shipping_fee` 仅披露说明 | 与 #3578 冻结口径第 1/2/3 条及 `membership.md`/`lease.md` 一致，消除「支付侧非整点/2040」冲突，防止旧口径回流 |
| `docs/spec/features.md` | 基线已含「仅 rent/renewal；券后租金；下单快照 `points_policy_snapshot`；1 乐币=1 元、整点使用；非 rent/renewal `max_gift_amount=0`」；无「应付总额 × pay_ratio/不取整元」旧串 | 基线核对通过则不改内容；若实施时 grep 仍发现冲突串，按同口径修订并以 R5 断言 | 与冻结口径一致（#3578 已收敛） |
| `docs/cases/membership.md` | 基线 M-03/M-06 已写 `A0 ≤ floor(券后租金 × ratio_snapshot)`、`A1 = floor(R1 × ratio_snapshot)`、整点；无「应付租金 × 当前级别 pay_ratio」旧串 | 基线核对通过则不改内容；若发现残留冲突串则按同口径修订并以 R5 断言 | 与冻结口径一致（#3578 已收敛） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 报价与支付页 cap 基数仅券后租金（排除押金/物流），且支付上限整点（900 点=90000 分；6800 分基数整点 2000 分非 2040） | `backend/handlers/gift_pay_ratio.go`、`backend/handlers/gift_points_policy.go`、`backend/handlers/user_rental.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/gift_points_policy_3582_test.go` | `bash scripts/verify-3582.sh r1`（内部 `cd backend && go test ./handlers -run '^TestGiftPointsCapBase3582$' -count=1 -v`；真实 `POST /api/rental/calculate` 与 `POST /api/pay/calculate`） | 租金 300000 分 + 押金 20000 分 + 物流 5000 分 + 快照 3/10 + 余额 5000 点；另 6800 分 rent 订单快照 3/10 | backend（Go handlers，testfixtures DB） | 报价 `gift_points_max=900`（非 960）；支付 `amount=320000`、`wallet.max_gift_amount=90000`（非 96000）、`gift_points_max*100 == max_gift_amount`；6800 分订单 `max_gift_amount=2000`（非 2040）；负例：押金/物流入基数或非整点 2040 命中即 FAIL | `docs/evidence/3582/R1-cap-base-parity.txt`（R1） |
| R2 prepay 仅 rent/renewal 允许乐币、拒绝非整点/超限、cap 用券后租金与订单快照比例整点 | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/gift_points_policy.go`、`backend/handlers/gift_points_policy_3582_test.go` | `bash scripts/verify-3582.sh r2`（内部 `cd backend && go test ./handlers -run '^TestGiftPointsPrepayPolicy3582$' -count=1 -v`；真实 `POST /api/pay/prepay`） | repair/damage/payment_shortfall/loss/membership 带 gift_used>0；非整点 0.5；快照 3/10 + 实时策略 0.9 下 gift=901；6800 分订单 gift=21 超整点 20；rent/renewal 整点纯乐币路径 | backend（Go handlers，testfixtures DB） | 五类非租类型均 400/40002 且不落支付记录；非整点 400/40002；快照 901 与整点超限 21 均 40002 拒绝；合法 rent/renewal 纯乐币 20000 且记录 paid/points/扣点；负例：任一非 rent/renewal 携带 gift>0 通过或无记录断言失败即 FAIL | `docs/evidence/3582/R2-prepay-policy.txt`（R2） |
| R3 legacy 下单券后租金基数、整点、统一快照比例（gift 优先、0 合法、默认 3/10、快照不可变） | `backend/handlers/user_rental.go`、`backend/handlers/gift_pay_ratio.go`、`backend/handlers/gift_points_policy.go`、`backend/handlers/gift_points_policy_3582_test.go` | `bash scripts/verify-3582.sh r3`（内部 `cd backend && go test ./handlers -run '^TestGiftPointsLegacyOrder3582$' -count=1 -v`；真实 `POST /api/user/orders` + `POST /api/pay/calculate` + `POST /api/pay/prepay`） | 30 天 100 元/天 300000 分 + 10% 优惠码 → 270000 分 + 押金 50000 分；PointsPolicy 0.3；gift 850/810/810.5；双策略 GiftPolicy 0.2 + PointsPolicy 0.4；GiftPolicy 0；无策略默认；下单后策略改 0.9 | backend（Go handlers，testfixtures DB） | 850 被拒（>810）且不落 orders；810 成功（`GiftPointsUsed=81000`、`Deposit=50000`、`CashPaid=239000`），快照 `ratio_num=3/ratio_den=10/source=points_policy`；810.5 拒；双策略取 GiftPolicy（1/5）；0 比例拒绝用点；默认快照 3/10；策略改 0.9 后 pay 仍 81000、prepay gift=811 拒绝；负例：旧券前/含押金基数放行 850 即 FAIL | `docs/evidence/3582/R3-legacy-order-snapshot.txt`（R3） |
| R4 前端支付页仅 rent/renewal 展示乐币入口，非允许类型不提交 gift_used（H5 + weapp） | `frontend-mobile/src/utils/giftPoints.mjs`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-gift-entry-3582.test.jsx` | `bash scripts/verify-3582.sh r4`（Node 22 `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/payment-gift-entry-3582.test.jsx`；jsdom 真实 `render(` + DOM 断言） | stub `/pay/calculate` 对所有类型 amount=10000 + wallet max_gift_amount=10000；membership 本地参数；repair 点击支付捕获 prepay body | 前端 H5 + weapp（vitest jsdom） | H5/weapp rent/renewal DOM 出现「使用乐币」及输入控件；repair/repair_service/damage/payment_shortfall/loss/membership 不出现；repair prepay body `gift_used===0`；负例：任一非租类型展示入口或 repair 提交非零乐币即 FAIL | `docs/evidence/3582/R4-mobile-gift-entry.txt`（R4） |
| R5 文档口径收敛（api.md 整点/快照/券后基数；features/membership 对齐）与前端共享 helper 静态结构断言 | `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/membership.md`、`frontend-mobile/src/utils/giftPoints.mjs`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx` | `bash scripts/verify-3582.sh r5`（docs/源码 grep/awk 静态断言；不依赖已废弃 guard/allowlist） | fix commit 后干净工作树 | 文档 + 前端源码静态 | api.md 含券后基数/快照比例/整点/2000 示例且旧非整点/2040/不取整元串为零；features/membership 含券后租金/快照/整点且旧冲突串为零；两 Payment 使用共享 helper 且旧入口条件/prepay 旧写法为零；三个已废弃 #3578 产物不存在；负例：任一断言缺失或旧串残留即 FAIL | `docs/evidence/3582/R5-docs-static.txt`（R5） |
| R6 后端编译与定向回归（含 #3419/#3578 翻转断言、#3397/#3521/#2362 兼容） | `backend/handlers/gift_pay_ratio.go`、`backend/handlers/gift_points_policy.go`、`backend/handlers/user_rental.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/wechatpay_prepay.go`、`backend/handlers/gift_cap_3419_test.go`、`backend/handlers/gift_points_policy_3578_test.go`、`backend/handlers/gift_points_policy_3582_test.go`、`scripts/verify-3578.sh` | `bash scripts/verify-3582.sh r6`（`cd backend && go build ./...` + `cd backend && go test ./handlers -run '^(...定向集合...)$' -count=1`） | fix commit 后干净工作树；backend 模块 | backend（Go） | `go build ./...` exit 0；定向 handlers 回归（新 R1–R3 测试 + #3578/#3397/#3419/#3521/#2362）全通过；负例：编译失败或任一测试非 0 即 FAIL | `docs/evidence/3582/R6-build-regression.txt`（R6） |
| R7 移动端 ESLint（no-undef=0）+ 定向 vitest 回归 + H5/weapp 构建 + wxml 原生 HTML 探针 | `frontend-mobile/src/utils/giftPoints.mjs`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-gift-entry-3582.test.jsx` | `bash scripts/verify-3582.sh r7`（Node 22 `npx eslint ...` + 定向 `npx vitest run` + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；移动依赖可用 | 移动端 H5 + weapp | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_VITEST_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`R7_EXIT=0`；负例：任一 exit 非 0、ESLint no-undef>0、wxml 命中原生 HTML 交互/媒体标签即 FAIL | `docs/evidence/3582/R7-mobile-build-lint.txt`（R7） |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向 handler 测试（真实路由 + testfixtures DB） |
| R2 | command | Go 定向 handler 测试（真实 prepay 路由：拒绝/整点/快照/合法纯乐币） |
| R3 | command | Go 定向 handler 测试（真实下单/支付路由：券后基数/快照优先级/不可变） |
| R4 | render | vitest jsdom 真实 `render(` + DOM 断言（H5 + weapp 两页） |
| R5 | static | 文档/源码静态结构断言；Owner 豁免 / UI static exemption（见 Decision Lock D-11） |
| R6 | command | `go build ./...` + 定向 Go 回归测试 |
| R7 | command | ESLint + 定向 vitest + H5/weapp 构建 + wxml 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 乐器 100 元/天、押金 200 元；订单 rent=300000c、deposit=20000c、shipping=5000c，`pricing_breakdown.total_amount=300000`，快照 `ratio_num=3,ratio_den=10`，余额 500000c，GiftPolicy 0.3；另 6800c rent 订单快照 3/10 | `bash scripts/verify-3582.sh r1`（内部 `go test ./handlers -run '^TestGiftPointsCapBase3582$'`，真实 `POST /api/rental/calculate` 与 `POST /api/pay/calculate`） | `docs/evidence/3582/R1-cap-base-parity.txt` |
| R2 | 五种非租类型带 gift_used=1；rent 订单 total_amount=10000/押金 0/快照 1/1；非整点 gift_used=0.5；快照 3/10 + 实时 GiftPolicy 0.9 下 gift_used=901；6800c 订单 gift_used=21 超整点 20；合法 rent 与 renewal 纯乐币 100 点（10000c） | `bash scripts/verify-3582.sh r2`（内部 `go test ./handlers -run '^TestGiftPointsPrepayPolicy3582$'`，真实 `POST /api/pay/prepay`） | `docs/evidence/3582/R2-prepay-policy.txt` |
| R3 | 30 天 100 元/天 300000c + 优惠码 10% → 270000c + 押金 50000c；PointsPolicy 0.3；gift 850/810/810.5；双策略 GiftPolicy 0.2 + PointsPolicy 0.4；GiftPolicy 0；无策略默认；下单后策略改 0.9 | `bash scripts/verify-3582.sh r3`（内部 `go test ./handlers -run '^TestGiftPointsLegacyOrder3582$'`，真实 `POST /api/user/orders` + `POST /api/pay/calculate` + `POST /api/pay/prepay`） | `docs/evidence/3582/R3-legacy-order-snapshot.txt` |
| R4 | H5/weapp Payment 真实组件渲染；stub `/pay/calculate` 对 rent/renewal/repair/repair_service/damage/payment_shortfall/loss 一律返回 amount=10000 + wallet max_gift_amount=10000；membership 本地参数 `?type=membership&amount=10000`；repair 点击支付捕获 prepay body | `bash scripts/verify-3582.sh r4`（Node 22 vitest jsdom `render(`） | `docs/evidence/3582/R4-mobile-gift-entry.txt` |
| R5 | 改后 api.md/features.md/membership.md/两 Payment 页面/giftPoints.mjs；校核 #3578 废弃三文件不存在 | `bash scripts/verify-3582.sh r5`（grep/awk 静态断言） | `docs/evidence/3582/R5-docs-static.txt` |
| R6 | fix commit 后干净工作树；backend 模块；定向测试集合（新 3 测试 + #3578/#3397/#3419/#3521/#2362 兼容测试） | `bash scripts/verify-3582.sh r6`（`cd backend && go build ./...` + `go test ./handlers -run ...`） | `docs/evidence/3582/R6-build-regression.txt` |
| R7 | fix commit 后干净工作树；Node 22；frontend-mobile 依赖；变更文件 ESLint + 定向 vitest（新测试 + 3 个既有支付测试）+ fresh dist-h5/dist-weapp + wxml 探针 | `bash scripts/verify-3582.sh r7`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml grep） | `docs/evidence/3582/R7-mobile-build-lint.txt` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance`；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；runner 自检结论行必须为 `RESULT: PASS`，输出不得出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论（自检结论断言：异常集合为空）。
- ID set：R1 `{QUOTE_CAP_YUAN, PAY_MAX_GIFT_CENTS, QUOTE_PAY_UNIT_PARITY, QUOTE_DEPOSIT_INCLUDED, PAY_DEPOSIT_INCLUDED, SHIPPING_EXCLUDED, PAY_AMOUNT_CENTS, WHOLE_POINT_CAP_CENTS, NON_WHOLE_CAP_REJECTED}`；R2 `{PREPAY_REPAIR_REJECTED, PREPAY_DAMAGE_REJECTED, PREPAY_SHORTFALL_REJECTED, PREPAY_LOSS_REJECTED, PREPAY_MEMBERSHIP_REJECTED, PREPAY_NON_WHOLE_REJECTED, PREPAY_SNAPSHOT_RATIO_USED, PREPAY_OVER_CAP_REJECTED, PREPAY_WHOLE_POINT_CAP_REJECTED, PREPAY_RENT_ALLOWED, PREPAY_RENEWAL_ALLOWED}`；R3 `{ORDER_COUPON_AFTER_BASE, ORDER_DEPOSIT_EXCLUDED, ORDER_OVER_CAP_REJECTED, ORDER_NON_WHOLE_REJECTED, ORDER_SNAPSHOT_RATIO_NUM, ORDER_SNAPSHOT_RATIO_DEN, ORDER_GIFT_POLICY_PRIORITY, ORDER_SNAPSHOT_IMMUTABLE}`；R4 `{H5_RENT_GIFT_ENTRY, H5_RENEWAL_GIFT_ENTRY, H5_REPAIR_GIFT_ENTRY, H5_REPAIR_SERVICE_GIFT_ENTRY, H5_DAMAGE_GIFT_ENTRY, H5_PAYMENT_SHORTFALL_GIFT_ENTRY, H5_LOSS_GIFT_ENTRY, H5_MEMBERSHIP_GIFT_ENTRY, H5_DISALLOWED_GIFT_USED_ZERO, WEAPP_RENT_GIFT_ENTRY, WEAPP_RENEWAL_GIFT_ENTRY, WEAPP_REPAIR_GIFT_ENTRY, WEAPP_REPAIR_SERVICE_GIFT_ENTRY, WEAPP_DAMAGE_GIFT_ENTRY, WEAPP_PAYMENT_SHORTFALL_GIFT_ENTRY, WEAPP_LOSS_GIFT_ENTRY, WEAPP_MEMBERSHIP_GIFT_ENTRY, R4_VITEST_EXIT}`；R5 `{DOC_API_RENT_ONLY_BASE, DOC_API_SNAPSHOT_RATIO, DOC_API_WHOLE_POINT, DOC_API_OLD_NON_WHOLE_REMOVED, DOC_FEATURES_ALIGNED, DOC_MEMBERSHIP_ALIGNED, SRC_SHARED_GIFT_HELPER_USED, SRC_H5_OLD_GIFT_CONDITION_REMOVED, SRC_WEAPP_OLD_GIFT_CONDITION_REMOVED, R5_STATIC_EXIT}`；R6 `{GO_BUILD_EXIT, BACKEND_TARGETED_REGRESSION_EXIT, R6_EXIT}`；R7 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_REGRESSION_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT, R7_EXIT}`。
- language：token 行由 Go 测试 stdout / vitest stdout / verify runner 输出 `NAME=<整数>`；`RESULT:` 行逐字一致。
- derived values：R1 `QUOTE_CAP_YUAN=900`、`PAY_MAX_GIFT_CENTS=90000`、`PAY_AMOUNT_CENTS=320000`、`WHOLE_POINT_CAP_CENTS=2000`、`NON_WHOLE_CAP_REJECTED=1`、其余 1/0 如上；R2 十一个 token 按 Contract 值；R3 `ORDER_SNAPSHOT_RATIO_NUM=3`、`ORDER_SNAPSHOT_RATIO_DEN=10`、其余=1；R4 rent/renewal 入口=1、六类非租入口=0、`H5_DISALLOWED_GIFT_USED_ZERO=1`、`R4_VITEST_EXIT=0`；R5 文档/源码 token=1、`R5_STATIC_EXIT=0`；R6 三个 exit=0；R7 五个 exit/计数=0 且 `MOBILE_ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- provenance：全部产物在 fix commit 之后的干净工作树生成（`dirty=false`；`docs/evidence/3582` 与 `tmp` 再生成不计）。
- negative：任一 cap 基数含押金/物流/其他费用 → R1/R3/R5 FAIL；任一非 rent/renewal 类型携带 `gift_used>0` 被接受或前端展示乐币入口 → R2/R4 FAIL；非整点被接受、比例未取订单快照或 `ratio_num/ratio_den` 异序/未保存 → R1/R2/R3 FAIL；文档旧冲突串残留或双端未用共享 helper → R5 FAIL；R6/R7 任一 exit 非 0、ESLint `no-undef>0`、weapp wxml 原生 HTML 交互标签命中 → FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3582.sh r1` | `docs/evidence/3582/R1-cap-base-parity.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`QUOTE_CAP_YUAN=900` `PAY_MAX_GIFT_CENTS=90000` `QUOTE_PAY_UNIT_PARITY=1` `QUOTE_DEPOSIT_INCLUDED=0` `PAY_DEPOSIT_INCLUDED=0` `SHIPPING_EXCLUDED=1` `PAY_AMOUNT_CENTS=320000` `WHOLE_POINT_CAP_CENTS=2000` `NON_WHOLE_CAP_REJECTED=1` | 同左 | 任一基数含押金/物流（960/96000）→ `*_DEPOSIT_INCLUDED=1` 或 `SHIPPING_EXCLUDED=0`；两端不一致 → `QUOTE_PAY_UNIT_PARITY=0`；仍出非整点 2040 → `WHOLE_POINT_CAP_CENTS=2040`/`NON_WHOLE_CAP_REJECTED=0`；金额或 cap 失配 → 对应值非期望；测试非 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3582.sh r2` | `docs/evidence/3582/R2-prepay-policy.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PREPAY_REPAIR_REJECTED=1` `PREPAY_DAMAGE_REJECTED=1` `PREPAY_SHORTFALL_REJECTED=1` `PREPAY_LOSS_REJECTED=1` `PREPAY_MEMBERSHIP_REJECTED=1` `PREPAY_NON_WHOLE_REJECTED=1` `PREPAY_SNAPSHOT_RATIO_USED=1` `PREPAY_OVER_CAP_REJECTED=1` `PREPAY_WHOLE_POINT_CAP_REJECTED=1` `PREPAY_RENT_ALLOWED=1` `PREPAY_RENEWAL_ALLOWED=1` | 同左 | 任一非租类型或非整点/超限请求被接受、或落支付记录 → 对应 token=0；快照被实时策略覆盖（gift 901 被接受）→ `PREPAY_SNAPSHOT_RATIO_USED=0`/`PREPAY_OVER_CAP_REJECTED=0`；整点上限被放宽（gift 21 被接受）→ `PREPAY_WHOLE_POINT_CAP_REJECTED=0`；合法纯乐币 rent/renewal 失败 → `*_ALLOWED=0` | dev |
| R3 | `bash scripts/verify-3582.sh r3` | `docs/evidence/3582/R3-legacy-order-snapshot.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ORDER_COUPON_AFTER_BASE=1` `ORDER_DEPOSIT_EXCLUDED=1` `ORDER_OVER_CAP_REJECTED=1` `ORDER_NON_WHOLE_REJECTED=1` `ORDER_SNAPSHOT_RATIO_NUM=3` `ORDER_SNAPSHOT_RATIO_DEN=10` `ORDER_GIFT_POLICY_PRIORITY=1` `ORDER_SNAPSHOT_IMMUTABLE=1` | 同左 | 旧券前/含押金基数放行 gift 850 → `ORDER_DEPOSIT_EXCLUDED=0`/`ORDER_OVER_CAP_REJECTED=0`；快照缺整数比/优先级错误/被实时策略覆盖 → 对应 token=0；非整点落单 → `ORDER_NON_WHOLE_REJECTED=0`；测试非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3582.sh r4` | `docs/evidence/3582/R4-mobile-gift-entry.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_RENT_GIFT_ENTRY=1` `H5_RENEWAL_GIFT_ENTRY=1` `H5_REPAIR_GIFT_ENTRY=0` `H5_REPAIR_SERVICE_GIFT_ENTRY=0` `H5_DAMAGE_GIFT_ENTRY=0` `H5_PAYMENT_SHORTFALL_GIFT_ENTRY=0` `H5_LOSS_GIFT_ENTRY=0` `H5_MEMBERSHIP_GIFT_ENTRY=0` `H5_DISALLOWED_GIFT_USED_ZERO=1` `WEAPP_RENT_GIFT_ENTRY=1` `WEAPP_RENEWAL_GIFT_ENTRY=1` `WEAPP_REPAIR_GIFT_ENTRY=0` `WEAPP_REPAIR_SERVICE_GIFT_ENTRY=0` `WEAPP_DAMAGE_GIFT_ENTRY=0` `WEAPP_PAYMENT_SHORTFALL_GIFT_ENTRY=0` `WEAPP_LOSS_GIFT_ENTRY=0` `WEAPP_MEMBERSHIP_GIFT_ENTRY=0` `R4_VITEST_EXIT=0` | 同左 | 任一端 rent/renewal 缺入口 → `*_RENT_GIFT_ENTRY=0`/`*_RENEWAL_GIFT_ENTRY=0`；任一非租类型仍展示「使用乐币」→ 对应 `*_GIFT_ENTRY=1`；repair prepay 提交非零 gift_used → `H5_DISALLOWED_GIFT_USED_ZERO=0`；vitest 非 0 → `R4_VITEST_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3582.sh r5` | `docs/evidence/3582/R5-docs-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_RENT_ONLY_BASE=1` `DOC_API_SNAPSHOT_RATIO=1` `DOC_API_WHOLE_POINT=1` `DOC_API_OLD_NON_WHOLE_REMOVED=1` `DOC_FEATURES_ALIGNED=1` `DOC_MEMBERSHIP_ALIGNED=1` `SRC_SHARED_GIFT_HELPER_USED=1` `SRC_H5_OLD_GIFT_CONDITION_REMOVED=1` `SRC_WEAPP_OLD_GIFT_CONDITION_REMOVED=1` `R5_STATIC_EXIT=0` | 同左 | 文档缺新口径或旧冲突串残留 → 对应 DOC_* token=0；双端 Payment 未用共享 helper 或旧条件/prepay 旧写法残留 → `SRC_*=0`；静态断言失败 → `R5_STATIC_EXIT` 非 0 | dev |
| R6 | `bash scripts/verify-3582.sh r6` | `docs/evidence/3582/R6-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GO_BUILD_EXIT=0` `BACKEND_TARGETED_REGRESSION_EXIT=0` `R6_EXIT=0` | 同左 | `go build ./...` 或任一定向测试（含 #3578/#3397/#3419 翻转断言、#3521/#2362 兼容）非 0 → 对应 token 非 0 | dev |
| R7 | `bash scripts/verify-3582.sh r7` | `docs/evidence/3582/R7-mobile-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `R7_EXIT=0` | 同左 | 任一构建/lint/vitest 非 0 → 对应 token 非 0；ESLint `no-undef>0` → `MOBILE_ESLINT_UNDEF>0`；weapp wxml 原生 HTML 交互/媒体标签命中 → `WEAPP_RAW_HTML_COUNT>0`；跑全量套件 → 不允许（由 Gate-Board #2450 承担） | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3582/R1-cap-base-parity.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3582/R2-prepay-policy.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3582/R3-legacy-order-snapshot.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3582/R4-mobile-gift-entry.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3582/R5-docs-static.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3582/R6-build-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3582/R7-mobile-build-lint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 本 Issue 正文范围与 `#3578` 正文冻结口径第 1/2/3 条（`gh issue view 3578 --json body`）；② 业务权威文档 `docs/cases/membership.md` M-03/M-06、`docs/cases/lease.md` L-06（第 342/795 行）、`docs/cases/settlement-refund-spec-v2.md` P1/P3/Q16；③ 只读源码事实（见 §现状核对，baseline `6837bfdd7`）；④ 既有测试 `gift_cap_3397_test.go`、`gift_cap_3419_test.go`、`gift_points_policy_3578_test.go`、`payment_gift_3521_test.go`、`user_rental_points_2362_test.go`；⑤ 无生产库/真实订单数据依赖。
- **差异核对（开工核对）**：`git grep -n -E 'resolveGiftPayRatio|giftCapBaseCents|MaxGiftAmount =|resolvePrepayGiftBaseCents|capPolicyRow.PayRatio' -- backend/handlers` 核对行号与旧模式；`git grep -n -E 'floor\\(amount × max_gift_ratio|不取整元|max_gift_amount=2040|gift_points_max": 26|本单实收' -- docs/spec/api/api.md docs/spec/features.md docs/cases/membership.md` 核对冲突行（基线只应命中 api.md 的 `:5667`/`:6383`/`:6387-6392` 类旧段）；`git grep -n -E 'pType !== .appeal.|gift_used: appliedCoupon' -- frontend-mobile/src/pages/Payment.jsx frontend-mobile/src/pages-weapp/payment/Payment.jsx` 核对前端旧条件/旧 prepay 写法。
- **损坏输入拒绝规则**：`points_policy_snapshot` 缺/坏 `ratio_num`/`ratio_den`（den≤0、num<0、num>den、非整数）→ 若快照另有合法 `pay_ratio`（0~1）则归一化；否则只读回退统一 resolver；回退也无效 → cap=0，且 prepay/CreateOrder 携带 `gift_used>0` 显式 40002，不得静默用默认 0.3 或实时策略覆盖有效快照；`pricing_breakdown.total_amount` 缺失/非数字/负值 → cap=0（prepay gift>0 由基数 helper 返回 `无法确定订单租金，暂不可使用乐币`）；`gift_used` 负数/非整点（`cents%100!=0`）→ 40002；非 rent/renewal 类型携带 gift>0 → 40002；`pay_ratio=0` 为合法 0/1 禁止抵扣，不得回退默认 0.3；前端共享 helper 任一输入非数/非允许类型 → 不展示/不提交。
- **工具预检**：`bash ~/.config/opencode/scripts/select-checks.sh ... --list` 输出 5 模块（已登记 cap 丢弃项）；实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3582/plan.md --checklist` 与 `--lint-plan`（heavy 侧 plan 刷新后）；`scripts/verify-3582.sh` 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3582` 收尾；`bash -n scripts/verify-3582.sh`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；端点检查 `bash scripts/api-endpoint-check.sh --check docs/evidence/3582/plan.md` 应 `UNKNOWN=0` 且 `TOTAL>0`；plan-lint 通过 `--issue 3582 --require-gate-artifact`。
- **端点表（Endpoint Table Rule，唯一权威：`backend/main.go`）**

| METHOD /api/path | 来源（`backend/main.go` 路由注册） | 本单角色 |
|---|---|---|
| `POST /api/rental/calculate` | `userOptionalAuth` 组注册（`handlers.CalculateRental`） | 报价侧 cap 基数仅券后租金、整数比整点 `CalcPointsCap`、余额夹取 |
| `POST /api/pay/calculate` | `userOptionalAuth` 组注册（`handlers.CalculatePayment`） | 仅 rent/renewal 返回可抵上限；券后基数 + 订单快照比例 + 整点上限；非租类型 `max_gift_amount=0`/比例 0 |
| `POST /api/pay/prepay` | `userOptionalAuth` 组注册（`handlers.PrepayOrder`） | 仅 rent/renewal 允许乐币；整点/类型校验沿用 #3578；cap 用券后基数 + 订单快照比例 + `CalcPointsCap` |
| `POST /api/user/orders` | `userOptionalAuth` 组注册（`handlers.CreateOrder`） | legacy 下单：券后租金基数 + 整点 + 统一 resolver 快照（gift 优先/0 合法/默认 0.3） |
| `POST /api/user/orders/batch` | `userOptionalAuth` 组注册（`handlers.BatchCreateOrder`） | 复用统一快照构建（仅快照整数比补齐，不新增乐币入口） |

- **静态扫描盲区**：R5 为源码/文档结构断言，不等价于运行时行为；运行时行为由 R1–R3 handler 测试 + R4 render 测试覆盖；前端真机布局由 R7 H5/weapp 构建 + wxml 原生 HTML 探针与后续真机流程兜底；R4 jsdom 只验证条件渲染/DOM 文本与 prepay body，不模拟微信支付弹窗。
- **核心文档一致性扫描**：已读 `AGENTS.md` `## Core Documents`；本单修订核心文档 `docs/spec/api/api.md`，复核核心文档 `docs/spec/features.md` 与权威文档 `docs/cases/membership.md`（见 `## Core Update`）；不改 `docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`、`docs/cases/h5-weapp-differences.md`（H5 与 weapp 共用 `giftPoints.mjs` 保持同语义，不引入新差异）；无 UI 样式禁区新增。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go 测试/构建、移动端 ESLint、vitest 定向回归、h5/weapp 构建与 wxml 探针；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: L
- Basis: 生产实现/测试文件 >5（`gift_pay_ratio.go`、`gift_points_policy.go`、`user_rental.go`、`payment_calculate.go`、`wechatpay_prepay.go`、新 handler 测试、`gift_cap_3419_test.go`、`gift_points_policy_3578_test.go`、`scripts/verify-3578.sh`、`giftPoints.mjs`、H5/weapp 两页、新 page-smoke 测试）+ 文档 3 个复核/1 个修订 + `verify-3582.sh` + 7 条 Evidence Contract 行（R1–R7）；无 migration/DDL、无新端点、无外部网络/生产库依赖；按 rubric「>5 文件或 >4 evidence rows」为 L。
- Confidence: high（#3578 Rev4 已合入并在基线核对剩余缺口；不依赖已废弃的 guard/allowlist）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D-1 #3578 重置后的范围重定 | Architect（本单 Rev 2） | #3578 已完成并合入；其废弃的 `docs/cases/gift-points-contract.md`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt` 不创建、不恢复、不引用；本单只做剩余缺口：#3419/#3578 测试整点翻转、`pay/calculate` 与 `prepay` 快照比例+整点 cap、`CreateOrder`/`BatchCreateOrder` 统一 resolver/快照、`rental/calculate` CalcPointsCap、前端入口收敛、api.md 旧口径收敛 | 若审计要求恢复旧 guard/allowlist → 拒绝（#3578 Rev4 已废弃）；若发现 #3578 已做部分与本计划冲突 → 按 `plan_stale` 回 Architect，不猜测 |
| D-2 口径权威（target_semantics） | Architect（引用 #3578 冻结口径） | **target_semantics**：cap 基数仅为券后租金 `R_after_coupon`（rent 取订单 `pricing_breakdown.total_amount` 或报价租金；renewal 取续期记录券后金额），排除押金/物流/维修/定损/补缴/丢失/罚金；比例取订单 `points_policy_snapshot` 的 `ratio_num`/`ratio_den`（旧快照仅 `pay_ratio` 时归一化；缺失时按 `gift_policies → points_policies → 0.3` 回退）；1 乐币=1 元、整点约束；仅 rent/renewal 允许；**historical_baseline**：旧「本单实收（租金+押金+物流）/应付总额/当前级别 pay_ratio/支付侧不取整元（2040）/非租类型展示乐币入口」仅作为缺陷现状与负例，不作现行行为 | 任一行混用旧口径以 target_semantics 为准；若要求恢复含押金/非整点 → 拒绝，以 #3578 冻结口径、Issue 正文与 `membership.md`/`lease.md` 为准 |
| D-3 比例解析优先级与快照 | Architect | 统一 resolver：`gift_policies`（按会员等级，缺行回落 level 0）→ legacy `points_policies`（site>merchant>system）→ 默认 0.3；`pay_ratio=0` 为合法 0/1 禁止抵扣，不回退；订单创建（单笔与批量）快照写 `ratio_num`/`ratio_den`/`pay_ratio`/`source`；`pay/calculate`/`pay/prepay` 优先订单快照（含旧快照 `pay_ratio`），缺失/无效快照才只读回退统一 resolver；不回写旧快照 | 若审计要求实时比例覆盖快照 → 拒绝（违反 lease.md L-06 与冻结口径第 2 条）；若需迁移旧快照 → 另立 Follow-up |
| D-4 cap 公式与入口 | Architect | 四入口统一 `services.CalcPointsCap` 整点公式；quote：`rentAfterCoupon=total_rent`（仅租金），`gift_points_max=min(balancePoints, capPoints)`；pay/calculate rent 基数 `pricing_breakdown.total_amount`、renewal 基数最新续期记录 `Amount`，`max_gift_amount=capPoints*100` 分、`max_gift_ratio=num/den`；prepay 基数同 rent/renewal 券后租金、cap `capPoints*100` 分；CreateOrder 基数 `pricingBreakdown.TotalAmount`（优惠码后）；仅 rent/renewal 返回非零上限 | 若要求 quote 引入优惠码入参或改动 `cash_to_pay` 金额口径 → 另立 Issue；本单保持既有响应金额字段不变，仅改 cap 基数/比例/整点 |
| D-5 prepay 校验顺序与文案 | Architect | 入口顺序沿用 #3578：负值 → 整点 → 优惠码互斥 → 非白名单类型（membership「会员费不支持乐币抵扣」，其余「该支付类型不支持乐币抵扣」）；后续：金额一致性 → 余额（`乐币余额不足` 先于 cap）→ 基数 → 快照比例/整点 cap（`乐币比例配置无效，暂不可使用乐币` 或 `乐币抵扣超出本单上限`）；保持 #3521 R3 断言文案与顺序；所有 40002 前不写记录 | 若审计要求改文案/顺序 → 以 #3521 既有断言与 Issue 为准拒绝；若新增业务类型 → 另立 Issue 更新白名单 |
| D-6 前端共享类型判定 | Architect | 新增 `frontend-mobile/src/utils/giftPoints.mjs` 为唯一判定 owner：`isGiftPointsAllowedType` 仅 `rent`/`renewal` 为 true；`shouldShowGiftEntry` 需 `!appliedCoupon && allowed && amount>0 && maxGift>0`；H5 与 weapp 复用；两页 prepay body `gift_used` 在非允许类型或使用优惠码时强制 0；不新增原生 HTML 控件 | 若审计要求仅后端拒绝而前端保留入口 → 仍以 Issue「前端支付页仅对 rent/renewal 展示乐币入口」为准，R4 需 render 证据；若产品要求扩类型 → 更新 #3578 冻结口径并另走 plan 变更 |
| D-7 文档更新范围 | Architect | 仅修订 `docs/spec/api/api.md` 的旧非整点/2040/公式段并补快照整点；`docs/spec/features.md`、`docs/cases/membership.md` 基线已一致（有残留才改）；不改 `docs/cases/lease.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`；旧冲突串清除由 R5 静态断言 | 若审计认为还需更新其他核心文档 → 回 Architect 补 Core Update；不得在实现中私改冻结规则 |
| D-8 被翻转断言授权 | Architect（本单） | `gift_cap_3419_test.go`（非整点→整点 2000/严格相等）、`gift_points_policy_3578_test.go`（50→0）、`scripts/verify-3578.sh` R2 token（50→0）按冻结口径翻转（见 `### 被翻转的既有断言`）；`gift_cap_3397_test.go`/`payment_gift_3521_test.go`/`user_rental_points_2362_test.go` 保持通过 | 若审计发现翻转遗漏或沿用旧期望 → 视为实现缺陷；不得保留与新语义冲突的断言 |
| D-9 测试夹具契约 | Architect | 新增 handler 测试使用 `testfixtures.SetupTestDB` 等共享夹具，不在测试内裸 `gorm.Open`/DDL/TRUNCATE（遵守 AGENTS.md 测试夹具契约）；prepay 合法纯乐币用 0 元路径避免外部 WeChat 调用；新增前端测试用 jsdom `render(`；全量 gate 由 #2450 承担 | 若测试违反夹具契约或引入真实外部调用 → R6 失败；若需 DB 结构缺失 → 扩展 `testfixtures` 而非局部 DDL |
| D-10 证据合同与 runner | Architect | 7 条合同行一一映射矩阵 R1–R7；产物仅 `docs/evidence/3582/R*.txt`，不落 `tmp/`；runner `source scripts/verify-lib.sh` 并 `verify_lib_finish 3582`；evidence.json 在 fix commit 后干净树生成并包含 `checks_applied` 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`enum-validation.md`、`import-removal.md`） | 缺行/缺负例/产物落 tmp/自检失败 → P12/P6 FAIL，不得 accept |
| D-11 R5 静态结构断言 Owner 豁免 | Architect + Owner 豁免（UI static exemption） | R5 仅做文档/源码模式静态断言（非 UI 交互行）；真实渲染证据由 R4 承担；R5 在 Evidence Types 标注 `static` | 若 R5 被用于声称 UI 交互已测 → E_UI_EVIDENCE 拒绝，必须移回 R4 render |
| D-12 selector 未知标签与模块上限 | Architect | 派生 tags `code:go,code:js,doc,workflow` 均为已知；`WARN:CHECK_CAP` 丢弃项与 `SKIP:CHECK_NOT_SELECTED` 已逐项登记；共读 5 个模块（baseline 3 + enum-validation + import-removal） | 不阻塞；若后续标签变化按 selector 重选并登记 |

## Out of Scope

- 不包含 #3583（结算 fail-closed 与 1.85 混账修复：`ComputeRefundSpec` / `SettlementCalculator` / `computeSettlement` / `user_settlement.go` / `damage_refund.go` 等）与 #3584（退款展示与收支记录分账：`refund_records` 拆分、`settlement.total_refund`、前端 OrderDetail 分列）的实现；两单由各自 Accepted Plan 承担。
- 不创建、不恢复、不修改已废弃的 `docs/cases/gift-points-contract.md`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt`（#3578 Rev4 明确丢弃）；不修改 #3578 除 `gift_points_policy_3578_test.go` 整点断言与 `verify-3578.sh` 对应 token 外的其他产物/口径。
- 不修改 `backend/services/settlement_calculator.go`（仅只读调用既有 `CalcPointsCap`）、`docs/cases/lease.md`（已与冻结口径一致）、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`、`docs/cases/h5-weapp-differences.md`。
- 不新增/修改数据库模型、迁移、DDL、DML；不改 `orders.points_policy_snapshot` 列类型（已是 JSONB）；不清理 `prepaid_points`/`prepaid_points_max` 废弃字段；不新增 API 端点。
- 不修改前端 PC 支付/订单页面（PC 无乐币抵扣入口）；不改订单/续期/维修/定损/补缴金额计算与微信支付 provider 逻辑（仅 cap 基数/比例/入口校验与 gift 入口展示）；不引入真实微信支付/网络调用。
- 不跑全量 `go test ./...` / `npm run smoke`（由 Gate-Board #2450 批次 gate 承担）；不执行预生产/生产部署、不执行真机微信支付验收。
- 不修改 host-local `~/.config/opencode/scripts/*`、selector cap 或 gate escape hatch；不修改共享校验器（plan-lint 等）。

## Replay Availability

- 全部证据仓库内可复跑：R1–R3 为 `backend/handlers/gift_points_policy_3582_test.go` / `gift_cap_3419_test.go` / `gift_points_policy_3578_test.go` 的 Go 定向 handler 测试（`testfixtures.SetupTestDB` + `httptest`，不依赖真实账号/外部网络；纯乐币 prepay 走 0 元路径）；R4 为 `frontend-mobile/scripts/page-smoke/payment-gift-entry-3582.test.jsx` 的 vitest jsdom 真实 `render(` 断言（fetch/Taro stub 内联夹具）；R5 为仓库内文档/源码静态断言；R6 为 `go build ./...` + 定向 Go 回归；R7 为 Node 22 ESLint + 定向 vitest + H5/weapp 构建与 wxml 探针。不引用 session/`.rpt`/`.dat`/aiaudit，无需 Seafile，不触碰开发/预生产数据库。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`enum-validation.md`、`import-removal.md`）。

### Files（变更文件清单）

实现与测试：

- `backend/handlers/gift_pay_ratio.go`
- `backend/handlers/gift_points_policy.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/gift_cap_3419_test.go`
- `backend/handlers/gift_points_policy_3578_test.go`
- `backend/handlers/gift_points_policy_3582_test.go`
- `frontend-mobile/src/utils/giftPoints.mjs`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/scripts/page-smoke/payment-gift-entry-3582.test.jsx`
- `scripts/verify-3582.sh`
- `scripts/verify-3578.sh`

文档：

- `docs/spec/api/api.md`
- `docs/spec/features.md`
- `docs/cases/membership.md`

证据产物：

- `docs/evidence/3582/plan.md`
- `docs/evidence/3582/R1-cap-base-parity.txt`
- `docs/evidence/3582/R2-prepay-policy.txt`
- `docs/evidence/3582/R3-legacy-order-snapshot.txt`
- `docs/evidence/3582/R4-mobile-gift-entry.txt`
- `docs/evidence/3582/R5-docs-static.txt`
- `docs/evidence/3582/R6-build-regression.txt`
- `docs/evidence/3582/R7-mobile-build-lint.txt`
- `docs/evidence/3582/evidence.json`
- `docs/evidence/3582/pre-ready-3582.json`

## 依赖

- #3578

*Model: DeepSeek V4.1 Flash 1214*

