## Accepted Plan (Rev 4)

Issue: #3578 — [Task] Establish gift-point policy guard and contract baseline
Checks-Index: v1

Tags: code:go, doc, workflow

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,doc,workflow" --files "backend/handlers/gift_points_policy.go,backend/handlers/user_rental.go,backend/handlers/payment_calculate.go,backend/handlers/wechatpay_prepay.go,backend/handlers/gift_cap_3397_test.go,backend/handlers/gift_cap_3419_test.go,backend/handlers/gift_points_policy_3578_test.go,backend/services/gift_point_policy_3578_test.go,scripts/verify-3578.sh,docs/cases/membership.md,docs/cases/lease.md,docs/cases/settlement-refund-spec-v2.md,docs/cases/settlement-accounting-rules.md,docs/cases/cases.md,docs/spec/features.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/evidence/3578/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> * `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,audit-report-template.md,delivery-self-proof.md,evidence-provenance.md,golden-acceptance.md,investigation-packet.md,multi-node-collaboration.md,plan-source.md,pre-ready.md,scan-scope.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md`（逐项登记，不静默忽略）。
> * `WARN:CHECK_UNKNOWN_TAG`：无。
> * 未选中模块按内联最小步骤承担并登记：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage`（本计划修改核心文档 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/ui/ui.md`，见 `## Core Update`；文档新旧口径由 R1 静态检查覆盖）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（不新增外部 API 调用；prepay 拒绝在校验阶段显式 40002 返回，不写库）；`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（新增定向 handler 测试与纯函数测试 + R1–R4 证据）；`SKIP:CHECK_NOT_SELECTED reachability`（三处 handler 改动均为现有注册路由 `POST /api/rental/calculate`、`POST /api/pay/calculate`、`POST /api/pay/prepay`，R2/R4 走真实路由/定向回归）；`SKIP:CHECK_NOT_SELECTED evidence-provenance`（`scripts/verify-3578.sh` 使用 `scripts/verify-lib.sh` provenance 与对账）；`SKIP:CHECK_NOT_SELECTED golden-acceptance`（本计划仍给出 G0 表与负例）；`SKIP:CHECK_NOT_SELECTED multi-node-collaboration`（不新增锁逻辑，重命令经 heavy 结点）；`SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（无模型/DDL/迁移变更）；`SKIP:CHECK_NOT_SELECTED contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence`（无结构性契约/外部 API/数据回放变更）。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / selector / plan-lint；未运行 `go build/test`、`npm`、`make`、全量 pre-ready、不创建 worktree、不连库。重命令与证据在 `/work` 由 heavy 结点生成。

---

### Rev 4 重置声明（Owner 2026-12-18 重新定性）

Issue #3578 最新 Owner 指示（评论 `2026-12-18T06:11:47Z`）已废弃 Rev 1–3 的通用 AST/JS 静态分析器、47 个 mutation 变体与 allowlist 体系。本计划是**最小重置版**：

- **丢弃旧实现**：不要求、不保留、不恢复 `backend/tools/giftguard/**`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt`、`scripts/tests/test_gift_point_policy_guard.sh`、`docs/cases/gift-points-contract.md`、旧 `docs/evidence/3578/*` 等 Rev3 产物；不再做任意结构变体/静态 AST 证明。
- **开工基线**：`/work` 必须从当前 `origin/develop` 重新建立 `issue-3578` 分支（旧 `origin/issue-3578` 的 Rev3 提交不进入本单 diff）；本计划只要求下列最小文档收敛 + 简单针对性运行时守卫/测试 + 标准证据 runner。
- **范围收敛**：本单交付（1）支付与结算退还文档全局口径收敛；（2）四个现有入口的简单针对性守卫（仅 `rent`/`renewal` 可用乐币、基数仅租金不含押金/物流、非整元拒绝、非租金类型 `max_gift_amount=0`）；（3）正常返还/提前返还的纯函数口径测试；（4）4 行持久证据。结算 fail-closed、退款展示/账本分账、快照比例/前端入口全面统一等后续项在 #3578 收口后由 Owner/Architect 重新评估（对应 #3582/#3583/#3584/#3581），本单不实现、不建立巨型前置。

### 0. 现状核对（只读，baseline `origin/develop` @ `0ef04d942`）

| # | 事实 | 可复现位置 |
|---|------|------------|
| 1 | 报价上限基数为 `totalRentCents + depositCents`（含押金），违反「仅租金」 | `backend/handlers/user_rental.go:1899`（`giftCapBaseCents := totalRentCents + depositCents`） |
| 2 | 支付计算对所有类型按 `resp.Amount` 计算 `wallet.max_gift_amount`（rent 含押金/物流；repair/damage/payment_shortfall/loss/deposit-refund 也可得非零上限） | `backend/handlers/payment_calculate.go:105-107`（`math.Floor(resp.Amount*...`）；`:153-185`（`rentOrderPayableCents` / `loadRentPayment`）；`:407-430`（`loadRenewalPayment`） |
| 3 | prepay 乐币入口只拒绝 `membership`，未拒绝 `repair`/`damage`/`payment_shortfall`/`loss`；未校验整元/整点；cap 基数为 `grossCents`（含押金/物流） | `backend/handlers/wechatpay_prepay.go:73`（`validTypes`）；`:80-91`（仅 membership 拒绝）；`:373-401`（`resolvePrepayGrossCents` 与 `maxGift := floor(grossCents * ratio)`） |
| 4 | legacy `POST /api/user/orders` 已用券后租金 `rentAfterCouponCents` + 整点校验（`validatePointsUsage`），本单只回归不改语义 | `backend/handlers/user_rental.go:101-123`、`:862-894` |
| 5 | 既有 #3397/#3419 契约测试固化「本单实收=租金+押金」旧基数（`Q1_QUOTE_CAP_YUAN=960` 等），需随守卫口径翻转期望值 | `backend/handlers/gift_cap_3397_test.go:208-360`；`backend/handlers/gift_cap_3419_test.go:208-286` |
| 6 | 文档冲突共 18 处（`当前级别 pay_ratio`、`本单实收`、`应付总额 × pay_ratio`、`仅 type=rent/repair/requote/damage`、`赠点退回`、`cap_rate` 等）分布在 8 份文档；同时缺少「正常返还只退押金、不涉及退乐币」明确语句 | `git grep -n -F -e '本单实收' -e '当前级别 pay_ratio' -e '赠点退回' -e '仅 type=rent/repair/requote/damage' -e 'cap_rate' -- docs/cases docs/spec`；`docs/cases/membership.md:51-55,80-84`；`docs/cases/lease.md:340-341,403-404,682,765,879-893`；`docs/cases/settlement-refund-spec-v2.md:16,60-63,77-78`；`docs/cases/settlement-accounting-rules.md:108-144`；`docs/spec/features.md:42,196-211,260`；`docs/spec/api/api.md:3971,5638,5671-5675,6358-6368`；`docs/cases/cases.md:652-653,741-767,1806-1843` |
| 7 | 结算纯函数 `services.ComputeRefundSpec` 已实现上限差额法与守恒：正常返还（实际=合同租期）`p_refund=0` 只退押金；提前归还按 `R_after_coupon_actual` 重算退超额；无需改业务代码即可作为口径守卫 | `backend/services/settlement_refund_spec.go:89-184`；`backend/services/settlement_calculator.go:424`；`backend/services/settlement_refund_spec_test.go:15-152` |
| 8 | 乐币预支付合法路径已由 #3521 覆盖（rent/renewal 整点纯乐币/部分乐币/回调）；相关测试夹具押金=0，本单租金-only 基数变更应保持其通过 | `backend/handlers/payment_gift_3521_test.go:210-480` |

---

### 1. 变更设计（实现前锁定）

#### D1 文档全局口径收敛（8 份文档，支付 + 结算退还）

统一写入**同一业务口径**（各文档用本地章节措辞，但必须含固定可检查语句）：

- 公共政策块（8 份文档均须包含以下字面语句）：
  - `仅 rent/renewal 可使用乐币`
  - `正常返还只退押金`
  - `押金不含乐币`
  - `不涉及退乐币`
- 业务规则：
  1. 使用范围：仅 `rent`（初次付款）与 `renewal`（续期/续租）可用乐币；押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止。
  2. 基数/单位：抵扣基数为**券后租金 `R_after_coupon`**（`rent` 取券后租金；`renewal` 取续期租金）；比例取下单快照 `points_policy_snapshot`；1 乐币 = 1 元，整点/整数元使用；上限 `cap = floor(R_after_coupon × ratio_snapshot)`；押金/物流/其他费用不进基数。
  3. 退还：提前归还重算租赁时可退超额乐币（`cap_actual = floor(R_after_coupon_actual × ratio_snapshot)`，`p_refund = p_used − min(p_used, cap_actual)`）；**正常返还只退押金**（押金不含乐币，正常返还退还场景不涉及退乐币，`gift_points_refunded = 0`）；取消订单全额退还实际使用乐币是独立合法路径（不套用提前归还差额法）。
  4. 展示/账本口径：`settlement.cash_refundable` = 实际现金净退款；`gift_points_refunded` = 乐币退还面值；`refund_records` 中 `method=wechat_pay` 仅包含实际微信现金退款，不得混入乐币退还；前端必须分列现金退款/乐币退还/退款合计，禁止把两者混加为「退款·微信」。
- 逐文档动作（禁止残留旧口径串）：
  - `docs/cases/membership.md`：重写 M-03（范围、券后/快照基数、整点、禁止项）、M-06（提前归还上限差额法 + 正常返还只退押金/不涉及退乐币 + 取消独立路径）。
  - `docs/cases/lease.md`：L-01/L-06 关键规则补公共政策块；L-02/L-06 公式统一 `R_after_coupon_actual` + `ratio_snapshot` 并声明正常返还只退押金；L-04C 补缴支付改为仅优惠码（去掉「支持赠点/优惠码」）；L-05 displays 改为 `乐币可用上限=floor(券后租金×快照比例)`；L-04 seq8/L-06 通知/展示仅在提前归还退点时出现。
  - `docs/cases/settlement-refund-spec-v2.md`：§0/§1/§10/§14 增加范围/正常返还只退押金/提前归还/取消独立路径/展示分账口径，补正常返还 p_refund=0 用例说明；P1/P3/P4 同步券后租金+快照+整点。
  - `docs/cases/settlement-accounting-rules.md`：§2/§10.1/§10.2/§10.4 补范围、正常返还只退押金、提前归还、展示分账口径；Q11/Q16 与快照/券后一致。
  - `docs/spec/features.md`：§3 退款顺序、§5.2 `pay_ratio`/退款规则、§6.2 订单完成结算改为正常/提前区分 + `R_after_coupon_actual × ratio_snapshot`。
  - `docs/spec/api/api.md`：§6.5 `settlement`/`refund_records` 示例与注释改为现金/乐币分账（`method=wechat_pay` 仅现金、乐币单列 `method=gift_points`，`total_refund` 语义固定）；§8.11.1 `wallet.max_gift_amount` 基数改为仅 `rent`/`renewal` 的券后租金，非 `rent`/`renewal` 类型 `max_gift_amount = 0`；§8.11.2 prepay 说明仅 `rent`/`renewal` 可带 `gift_used>0`、其他类型返回 40002、整点/整元、`amount + gift_used == 应付总额`；§8.12 唯一算式/示例/两端口径改为租金基数（例：`total_rent=6800`、`deposit=2000`、`shipping_fee=5000`、`pay_ratio=0.3` → `gift_points_max=20`、`max_gift_amount=2040` 分），删除所有「本单实收」基数表述并保留 `cash_to_pay = total_rent + deposit` 的金额不变量。
  - `docs/cases/cases.md`：支付页/退款/差额结算旧段统一为新口径（去掉「仅 type=rent/repair/requote/damage」、`当前级别 pay_ratio`、`赠点退回`、应付金额基数等旧句）。
  - `docs/spec/ui/ui.md`：归还结算页赠点调整口径改为提前归还券后租金×快照（正常返还只退押金）；支付确认页赠点来源改为 `points_policy_snapshot`，删除 `cap_rate` 旧字段口径。
- 本单只做文档口径收敛；实现层剩余缺口（快照比例统一、legacy batch 快照、前端按类型入口、结算 fail-closed、退款记录分账）保留给后续单重评估，不在本单假装已修。

#### D2 简单针对性运行时守卫（4 个现有入口，不新增通用框架）

新增 `backend/handlers/gift_points_policy.go`（仅 3 个小 helper，不做 AST/文本扫描）：

```go
func giftPointsAllowedOrderType(orderType string) bool {
    return orderType == "rent" || orderType == "renewal"
}

// orderRentBaseCents 返回订单 pricing_breakdown.total_amount（租金部分，不含押金/物流费）。
func orderRentBaseCents(order models.Order) (models.Cents, bool)

// resolvePrepayGiftBaseCents 取 prepay 可用乐币的租金基数：
// rent → orderRentBaseCents(order)；renewal → 最近一条 renewal payment 记录 Amount；
// 缺失/非法返回明确错误消息（不落支付记录）。
func resolvePrepayGiftBaseCents(db *gorm.DB, orderType, orderID string) (models.Cents, string)
```

- `backend/handlers/user_rental.go`（`CalculateRental`，`POST /api/rental/calculate`）：
  - `giftCapBaseCents` 由 `totalRentCents + depositCents` 改为 `totalRentCents`（租金，不含押金/物流）；保留余额夹取与 `floor(cents/100)` 返回元；`cash_to_pay` 仍为 `totalRentCents + depositCents` 不变。
- `backend/handlers/payment_calculate.go`（`CalculatePayment`，`POST /api/pay/calculate`）：
  - `PaymentCalculateResponse` 增加内部字段 `giftCapBaseCents int64`（`json:"-"`）；`loadRentPayment` 通过 `orderRentBaseCents` 设置租金基数（缺失则 0）；`loadRenewalPayment` 以 `record.Amount` 设置基数；其余 loader 保持 0。
  - 计算 `Wallet.MaxGiftAmount`：先置 0；仅当 `giftPointsAllowedOrderType(req.Type) && resp.giftCapBaseCents > 0 && resp.Amount > 0` 时按 `floor(float64(resp.giftCapBaseCents) * MaxGiftRatio * 100) / 100` 计算（即仅 rent/renewal，基数为租金不含押金/物流）；repair/damage/payment_shortfall/loss/deposit-refund/refund 等一律 `max_gift_amount=0`（前端已有 `maxGift > 0` 条件，因此双端支付页乐币入口自然隐藏，无需改前端）。
  - `rentOrderPayableCents` 可复用 `orderRentBaseCents` 组合 `rent + deposit + shipping`（保持支付金额口径不变）。
- `backend/handlers/wechatpay_prepay.go`（`PrepayOrder`，`POST /api/pay/prepay`）：
  - 入口校验（在任何 DB 写入/外部调用前）：
    1. `req.GiftUsed < 0` 保持 40002 `乐币抵扣金额不合法`；
    2. `req.GiftUsed` 非整数元或 `giftUsedCents%100 != 0` → 40002 `乐币必须为整点数（100 分/点）`；
    3. 保持优惠码互斥 `优惠码与乐币不可同时使用`；
    4. `req.GiftUsed > 0 && !giftPointsAllowedOrderType(req.OrderType)` → `membership` 返回 40002 `会员费不支持乐币抵扣`，其余（`repair`/`repair_service`/`damage`/`payment_shortfall`/`loss` 等）返回 40002 `该支付类型不支持乐币抵扣`。
  - `if giftUsedCents > 0` 块：保留 `resolvePrepayGrossCents` 的金额一致性校验（`amount + gift_used == 应付总额`）；余额检查（`乐币余额不足`）后，`maxGift` 的基数改为 `resolvePrepayGiftBaseCents(db, req.OrderType, effectiveOrderID)` 返回的**租金基数**（不再用含押金/物流的 `grossCents`）；`giftUsedCents > maxGift` 返回 40002 `乐币抵扣超出本单上限`；比例仍沿用现有 `resolveGiftPayRatio`（快照比例统一留后续单）。
- legacy `POST /api/user/orders` 不改代码（`validatePointsUsage` 已用 `rentAfterCouponCents` 整点/上限校验，R4 定向回归锁定）。
- 不修改结算失败路径、退款记录/展示实现、前端文件、数据库模型/迁移；不新增静态守卫/allowlist。

#### D3 测试与既有断言翻转

- 新增 `backend/handlers/gift_points_policy_3578_test.go`（`package handlers`，使用 `testfixtures.SetupTestDB` / `SeedTenantFK` / `SeedUserFK` / `SeedInstrumentFK` / `SeedOrderParents` / `seedPointsBatch` / `testutil.SetDB` / `testutil.MakeOrderingCustomer` / `testfixtures.SetupWechatPayMock`；禁止裸 `gorm.Open`/`sql.Open`/局部 DDL/TRUNCATE；函数名 `TestGiftPointsPolicyGuards3578`，stdout 以 `t.Logf("NAME=VALUE")` 输出 R2 tokens）：
  1. 表驱动 `POST /api/pay/prepay`：`repair`/`damage`/`payment_shortfall`/`loss`/`membership` 携带 `gift_used=1` → 400/40002 对应消息，`order_payment_records` 计数不增；
  2. 非整元/非整点：rent `gift_used=0.5` → 400/40002 `乐币必须为整点数（100 分/点）`，无记录；
  3. 押金/物流不进 prepay 基数：夹具 rent 订单 `pricing_breakdown.total_amount=50`（租 5 分）、`deposit=1000` 分、`shipping_fee=10` 分、`gift_policies pay_ratio=1.0`、余额充足；prepay `{order_type:"rent", amount:9.60, gift_used:1}`（合计 1060 分 = 应付总额；旧含押金基数 1060 分本应放行）→ 400/40002 `乐币抵扣超出本单上限`（租金基数 50 分上限 50 分 < 100 分），无记录；
  4. `POST /api/pay/calculate` 同夹具：`type=rent` → `wallet.max_gift_amount=50`（仅租金 50 分；旧含押金 1060 分必须不出现）；`type=deposit-refund` → `wallet.max_gift_amount=0`；
  5. `giftPointsAllowedOrderType` 直接断言：`rent`/`renewal` true，`repair`/`repair_service`/`damage`/`payment_shortfall`/`loss`/`membership`/`refund` false。
- 新增 `backend/services/gift_point_policy_3578_test.go`（`package services_test`，纯函数无 DB；函数名 `TestGiftPointRefundPolicy3578`，stdout 输出 R3 tokens）：
  1. 截图单参数：租金 5 分、押金 100 分、物流 10 分、乐币 1 点（100 分）、`ratio=1/1` → `CalcPointsCap(5,1,1)=0`、1 点超过 cap 被拒绝；
  2. 正常返还夹具：30 天租金 300000 分、无券、`ratio=3/10`、`p_used=900`、租金现金实收 210000 分、押金 50000 分、`cash_paid=260000`、`other_fee=0` → `ComputeRefundSpec`：`p_refund=0`、`cash_refundable=50000`（全部为押金）、`deposit_refund=50000`、`rent_refund=0`、`net_cash=50000`、`conservation_ok=true`；
  3. 提前归还夹具：28 天 `R_after_coupon=280000`、同比例/已用点/实收/押金 → `cap=840`、`p_refund=60`、`rent_refund=14000`、`deposit_refund=50000`、`cash_refundable=64000`、`net_cash=64000`、`conservation_ok=true`。
- **被翻转的既有断言（语义变更：基数从「本单实收=租金+押金」→「仅租金」）**：
  - `backend/handlers/gift_cap_3397_test.go`：`Q1_QUOTE_CAP_YUAN` 960→900、`Q1_PAY_MAX_GIFT_CENTS` 96000→90000；`Q2_LEGACY_QUOTE_YUAN` 1280→1200、`Q2_LEGACY_PAY_CENTS` 128000→120000；`Q2_DEFAULT_QUOTE_YUAN` 960→900、`Q2_DEFAULT_PAY_CENTS` 96000→90000；保留 `Q1_OLD_BASE_CAP_YUAN=975`/`Q1_SHIPPING_INCLUDED=0`，新增押金入基数负例 `Q1_OLD_DEPOSIT_CAP_YUAN=960`/`Q1_DEPOSIT_INCLUDED=0`；注释由「本单实收=租金+押金」改为「券后租金（仅租金，不含押金/物流）」。
  - `backend/handlers/gift_cap_3419_test.go`：`Q2_QUOTE_CAP_YUAN` 26→20、`Q2_PAY_MAX_GIFT_CENTS` 2640→2040、`Q2_QUOTE_TIMES100_CENTS` 2600→2000、`Q2_STRICT_EQUAL=0` 保持、`Q2_GRANULAR_EQUAL=1` 保持、`Q2_DIFF_CENTS=40` 保持；子例 B `Q2_BALANCE_PAY_CENTS` 2640→2040、`Q2_BALANCE_QUOTE_YUAN=10`/`Q2_BALANCE_BOUND_HOLDS=0` 保持；新增 `Q2_OLD_DEPOSIT_CAP_CENTS=2640`/`Q2_DEPOSIT_INCLUDED=0`；注释同步租金基数。
  - `payment_gift_3521_test.go`、`user_rental_points_2362_test.go`、`promo_points_1757_test.go` 夹具押金=0 或走 legacy 校验，期望不变，纳入 R4 回归。

#### D4 证据 runner `scripts/verify-3578.sh`

- 新增 `scripts/verify-3578.sh`（`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3578`，末行 `verify_lib_finish 3578`；支持 `r1|r2|r3|r4|all`；重命令经 `heavy-run.sh --scope host` 单条持锁；仅写 `docs/evidence/3578/R*.txt`；不跑全量 suite；`verify_lib_dirty` 排除 `docs/evidence/3578` 与 `tmp`）。
- `r1`：纯静态文档收敛检查（不依赖 Go）：逐一检查 8 份文档公共政策字面语句（`仅 rent/renewal 可使用乐币`、`正常返还只退押金`、`押金不含乐币`、`不涉及退乐币`）与各文档特性标记；扫描禁止旧口径串集合（`本单实收`、`当前级别 pay_ratio`、`floor(应付总额 × pay_ratio)`、`floor(应付租金 × 当前级别 pay_ratio)`、`floor(应付总额 × 用户当前级别 pay_ratio)`、`floor(应付×**用户当前级别 pay_ratio**)`、`floor(应付总额×级别pay_ratio)`、`floor(应付金额 × max_gift_ratio)`、`A1 = floor(R1 × pay_ratio)`、`A1 = floor(R1 × 当前级别 pay_ratio)`、`A1 = floor(应付租金 × 当前级别 pay_ratio)`、`乐币可用上限=floor(应付总额×级别pay_ratio)`、`支持赠点/优惠码`、`仅 type=rent/repair/requote/damage`、`退款合计 = cash_refundable + prepaid_refunded + gift_points_refunded`、`points_policy.cap_rate`、`floor(实际租金 × cap_rate / 100)`、`赠点退回`）计数；输出 R1 tokens。token ↔ 检查锚点：`DOC_FILES_CHECKED=8`（8 文件全部可读）；`DOC_COMMON_POLICY_ALL=1`（8 文件均含 4 条公共语句）；`DOC_MEMBERSHIP_POLICY=1`（membership 含 `payment_shortfall`、`overdue_penalty`）；`DOC_LEASE_POLICY=1`（lease 含 `R_after_coupon_actual`）；`DOC_SETTLEMENT_SPEC_POLICY=1`（spec 含 `method=wechat_pay`、`现金退款`、`乐币退还`）；`DOC_ACCOUNTING_POLICY=1`（accounting 含 `method=wechat_pay`、`现金退款`）；`DOC_FEATURES_POLICY=1`（features 含 `券后租金`、`points_policy_snapshot`、`整点`）；`DOC_API_POLICY=1`（api 含 `method=wechat_pay`、`券后租金`、`整点`、`max_gift_amount = 0`）；`DOC_CASES_POLICY=1`（cases 含 `券后租金`）；`DOC_UI_POLICY=1`（ui 含 `券后租金`、`下单快照`）；`DOC_FORBIDDEN_CONFLICTS=0`（上述禁串总命中数 0）；`R1_OK=1`（全部满足）。任何旧串残留或公共块缺失 → 对应 token 0/非 0、`R1_OK` 归零、runner exit 1。
- `r2`：`cd backend && heavy go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1 -v`；提取/断言 R2 tokens；`GUARD_HANDLERS_EXIT=0`；产物 `docs/evidence/3578/R2-handler-guards.txt`。
- `r3`：`cd backend && heavy go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1 -v`；提取/断言 R3 tokens；产物 `docs/evidence/3578/R3-settlement-policy.txt`。
- `r4`：`cd backend && heavy go build ./...` + 定向回归：
  - handlers：`go test ./handlers -run '^(TestGiftPointsPolicyGuards3578|TestGiftCapQuoteMatchesPayment3397|TestGiftCapRatioResolution3397|TestGiftCapZeroRatio3397|TestGiftCapWholeYuanGranularity3419|TestPrepayGiftZeroCash_3521|TestGiftCallbackPersist_3521|TestPrepayGiftValidation_3521|TestWalletInfo_PromoPointsCents|TestOrderSnapshotRatio_2362|TestOrderRejectsBadPoints_2362|TestOrderAmountConsistency_2362)$' -count=1`
  - services：`go test ./services -run '^(TestGiftPointRefundPolicy3578|TestComputeRefundSpecT23_2423|TestComputeRefundSpecFixture2339_2423|TestComputeRefundSpecConservation_2423)$' -count=1`
  - 输出 `GO_BUILD_EXIT` / `HANDLERS_REGRESSION_EXIT` / `SERVICES_REGRESSION_EXIT` / `R4_OK`；任一非 0 则 `R4_OK` 归零且 exit 1；产物 `docs/evidence/3578/R4-build-regression.txt`。
- 所有 token 由 runner 用 `verify_lib_emit NAME=VALUE` 输出，`verify_lib_finish 3578` 对账失败必 `RESULT: FAIL`；基础设施缺失（go/heavy-run/docs 缺失）exit 2，不得当 PASS；输出不得出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 自检结论。

---

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 8 份支付/结算文档口径收敛（仅 rent/renewal、券后租金+快照、正常返还只退押金/不涉及退乐币、展示分账） | `docs/cases/membership.md`、`docs/cases/lease.md`、`docs/cases/settlement-refund-spec-v2.md`、`docs/cases/settlement-accounting-rules.md`、`docs/cases/cases.md`、`docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3578.sh` | `bash scripts/verify-3578.sh r1`（静态扫描 8 文档公共政策块 + 旧口径禁串） | fix commit 后干净工作树；8 份文档完成收敛 | docs（静态检查） | `DOC_FILES_CHECKED=8` `DOC_COMMON_POLICY_ALL=1` `DOC_MEMBERSHIP_POLICY=1` `DOC_LEASE_POLICY=1` `DOC_SETTLEMENT_SPEC_POLICY=1` `DOC_ACCOUNTING_POLICY=1` `DOC_FEATURES_POLICY=1` `DOC_API_POLICY=1` `DOC_CASES_POLICY=1` `DOC_UI_POLICY=1` `DOC_FORBIDDEN_CONFLICTS=0` `R1_OK=1`；负例：任一旧串残留（本单实收/当前级别 pay_ratio/赠点退回/cap_rate 等）→ `DOC_FORBIDDEN_CONFLICTS` 非 0、exit 1 | `docs/evidence/3578/R1-doc-convergence.txt` |
| R2 简单运行时守卫：prepay 拒绝非 rent/renewal 与非法整点、cap 仅租金剔除押金/物流；pay/calculate 非 rent/renewal `max_gift_amount=0` 且 rent 基数仅租金 | `backend/handlers/gift_points_policy.go`、`backend/handlers/wechatpay_prepay.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/gift_points_policy_3578_test.go`、`scripts/verify-3578.sh` | `bash scripts/verify-3578.sh r2`（内部 `cd backend && go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1 -v`；真实 `POST /api/pay/prepay` 与 `POST /api/pay/calculate` 路由） | repair/damage/payment_shortfall/loss/membership 带 `gift_used=1`；rent `gift_used=0.5`；rent 订单 rent=50c+deposit=1000c+shipping=10c 请求 `gift_used=1`；deposit-refund 计算 | backend（Go handlers，testfixtures DB） | `GUARD_REPAIR_REJECTED=1` `GUARD_DAMAGE_REJECTED=1` `GUARD_PAYMENT_SHORTFALL_REJECTED=1` `GUARD_LOSS_REJECTED=1` `GUARD_MEMBERSHIP_REJECTED=1` `GUARD_NON_WHOLE_POINT_REJECTED=1` `GUARD_PREPAY_DEPOSIT_EXCLUDED=1` `GUARD_RENT_PAY_MAX_GIFT_CENTS=50` `GUARD_DEPOSIT_REFUND_MAX_GIFT_CENTS=0` `GUARD_HELPER_RENT_RENEWAL_ONLY=1` `GUARD_HANDLERS_EXIT=0` `R2_OK=1`；负例：任一非租类型被放行/押金计入租金上限/非整点通过 → 对应 token 归零、go test 非 0 | `docs/evidence/3578/R2-handler-guards.txt` |
| R3 结算退还纯函数口径：截图单租金 cap=0 拒绝 1 点；正常返还只退押金（p_refund=0）；提前归还可退超额（cap=840/p_refund=60） | `backend/services/gift_point_policy_3578_test.go`、`scripts/verify-3578.sh` | `bash scripts/verify-3578.sh r3`（内部 `cd backend && go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1 -v`；调用 `services.CalcPointsCap` 与 `services.ComputeRefundSpec`） | 截图单参数（rent 5c+deposit 100c+shipping 10c+gift 1pt+ratio 1/1）；正常 30 天 300000c、ratio 3/10、p_used=900、rent_cash=210000、deposit=50000、cash_paid=260000；提前 28 天 R=280000 | backend（Go services 纯函数） | `SETTLE_SCREENSHOT_CAP_POINTS=0` `SETTLE_SCREENSHOT_GIFT_REJECTED=1` `SETTLE_NORMAL_P_REFUND_POINTS=0` `SETTLE_NORMAL_CASH_REFUNDABLE_CENTS=50000` `SETTLE_NORMAL_DEPOSIT_REFUND_CENTS=50000` `SETTLE_NORMAL_CONSERVATION_OK=1` `SETTLE_EARLY_CAP_POINTS=840` `SETTLE_EARLY_P_REFUND_POINTS=60` `SETTLE_EARLY_NET_CASH_CENTS=64000` `SETTLE_EARLY_CONSERVATION_OK=1` `SETTLE_SERVICES_EXIT=0` `R3_OK=1`；负例：正常返还产生退点/押金进入乐币基数/提前返还 cap 或退点偏离 → 对应 token 偏离或 go test 非 0 | `docs/evidence/3578/R3-settlement-policy.txt` |
| R4 Go 编译 + 乐币既有契约回归（翻转后的 #3397/#3419、#3521、#2362、#1757 与 services 既有纯函数） | `backend/handlers/gift_cap_3397_test.go`、`backend/handlers/gift_cap_3419_test.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/wechatpay_prepay.go`、`backend/handlers/user_rental.go`、`scripts/verify-3578.sh` | `bash scripts/verify-3578.sh r4`（`cd backend && go build ./...` + 定向 `go test ./handlers -run ...` + 定向 `go test ./services -run ...`） | fix commit 后干净工作树；flip 后期望与兼容夹具 | backend（Go build + 定向测试） | `GO_BUILD_EXIT=0` `HANDLERS_REGRESSION_EXIT=0` `SERVICES_REGRESSION_EXIT=0` `R4_OK=1`；负例：编译失败或任一既有/翻转断言非 0 → 对应 exit token 非 0、`R4_OK` 归零、exit 1 | `docs/evidence/3578/R4-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 文档跨文件口径扫描（旧串禁入 + 公共政策块 + 各文档特性标记）；见 Decision Lock D4 |
| R2 | command | Go 定向 handler 测试（真实 `POST /api/pay/prepay` 与 `POST /api/pay/calculate` 路由，testfixtures DB） |
| R3 | command | Go 定向纯函数测试（`services.CalcPointsCap` / `services.ComputeRefundSpec`，无 DB） |
| R4 | command | `go build ./...` + 定向 Go 回归测试（不含全量 suite） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 8 份目标文档在 fix commit 后的内容；负例为注入任一禁止旧串或删除公共政策句的临时副本（检测函数必须判红） | `bash scripts/verify-3578.sh r1`（文档静态扫描） | `docs/evidence/3578/R1-doc-convergence.txt`（文本） |
| R2 | testfixtures DB：tenant/org/user/instrument/order（rent=50 分、deposit=1000 分、shipping=10 分、pricing_breakdown total_amount=50、ratio=1.0、乐币余额充足）；非租类型列表；`gift_used=0.5`；`deposit-refund` 查询；helper 断言组合 | `bash scripts/verify-3578.sh r2`（内部真实 `POST /api/pay/prepay` 与 `POST /api/pay/calculate`） | `docs/evidence/3578/R2-handler-guards.txt`（go test -v stdout + tokens） |
| R3 | 截图单（5/100/10 分、1 点、ratio 1/1）；正常返还（30 天 300000 分、3/10、900 点、rent_cash 210000、deposit 50000、cash_paid 260000）；提前归还（28 天 280000 分、同其余参数） | `bash scripts/verify-3578.sh r3`（内部 `services.CalcPointsCap` / `services.ComputeRefundSpec`） | `docs/evidence/3578/R3-settlement-policy.txt`（go test -v stdout + tokens） |
| R4 | fix commit 后干净工作树、`backend/go.mod`；翻转后的 #3397/#3419 与 #3521/#2362/#1757 + services 既有定向测试集合 | `bash scripts/verify-3578.sh r4`（`go build ./...` + 定向 `go test -run`） | `docs/evidence/3578/R4-build-regression.txt`（文本 + tokens） |

### Assertions

- headers：每份产物首行严格匹配 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance`；`contract-tokens.sh --verify` 对账）。
- title/section order：Verification Matrix → Evidence Types → G0 Golden Acceptance → Artifact Provenance → Evidence Contract → Input Truth & Tool Preflight → Decision Lock → Out of Scope → Core Update → Files → Workload。
- row count：矩阵 4 行、合同 4 行（ID 恰为 `R1`..`R4`，1:1）；每份产物恰好 1 条 `RESULT: PASS` 尾行且无自检失败结论（自检结论断言 == PASS）。
- language：token 行 `NAME=整数` 单一语言（英文 token），文档正文中文；`RESULT:`/`VERIFY:` 逐字一致。
- derived values：R1 8 文件公共块=1、禁串计数=0；R2 10 类守卫 token 如上、`GUARD_RENT_PAY_MAX_GIFT_CENTS=50`、`GUARD_DEPOSIT_REFUND_MAX_GIFT_CENTS=0`；R3 `SETTLE_EARLY_CAP_POINTS=840`、`SETTLE_EARLY_P_REFUND_POINTS=60`、`SETTLE_NORMAL_P_REFUND_POINTS=0`、`SETTLE_NORMAL_CASH_REFUNDABLE_CENTS=50000`；R4 三个 exit=0。
- provenance：全部产物在 fix commit 之后干净工作树生成（`dirty=false`）；`docs/evidence/3578` 与 `tmp` 重生成不计 dirty。
- negative：任一旧口径串残留/公共块缺失 → R1 FAIL；任一非 rent/renewal 类型携带 gift_used>0 被接受、押金计入租金基数、非整点被接受、deposit-refund 返回非零 max_gift_amount → R2 FAIL；正常返还退点或提前返还公式偏离 → R3 FAIL；build 或定向回归非 0 → R4 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3578/R1-doc-convergence.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3578/R2-handler-guards.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3578/R3-settlement-policy.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3578/R4-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3578.sh r1` | `docs/evidence/3578/R1-doc-convergence.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；`DOC_FILES_CHECKED=8` `DOC_COMMON_POLICY_ALL=1` `DOC_MEMBERSHIP_POLICY=1` `DOC_LEASE_POLICY=1` `DOC_SETTLEMENT_SPEC_POLICY=1` `DOC_ACCOUNTING_POLICY=1` `DOC_FEATURES_POLICY=1` `DOC_API_POLICY=1` `DOC_CASES_POLICY=1` `DOC_UI_POLICY=1` `DOC_FORBIDDEN_CONFLICTS=0` `R1_OK=1` | 12 个 token 取上述值 | 任一禁止旧串残留（本单实收/当前级别 pay_ratio/赠点退回/cap_rate 等）→ `DOC_FORBIDDEN_CONFLICTS` 非 0；任一文档缺公共政策句 → `DOC_COMMON_POLICY_ALL` 或对应文件标记归零；任一命中 → `R1_OK` 归零且 exit 1 | dev |
| R2 | `bash scripts/verify-3578.sh r2` | `docs/evidence/3578/R2-handler-guards.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；`GUARD_REPAIR_REJECTED=1` `GUARD_DAMAGE_REJECTED=1` `GUARD_PAYMENT_SHORTFALL_REJECTED=1` `GUARD_LOSS_REJECTED=1` `GUARD_MEMBERSHIP_REJECTED=1` `GUARD_NON_WHOLE_POINT_REJECTED=1` `GUARD_PREPAY_DEPOSIT_EXCLUDED=1` `GUARD_RENT_PAY_MAX_GIFT_CENTS=50` `GUARD_DEPOSIT_REFUND_MAX_GIFT_CENTS=0` `GUARD_HELPER_RENT_RENEWAL_ONLY=1` `GUARD_HANDLERS_EXIT=0` `R2_OK=1` | 12 个 token 取上述值 | 任一非 rent/renewal 类型带 gift_used>0 未 40002/仍落记录 → 对应 token=0；押金/物流计入 prepay cap 放行 → `GUARD_PREPAY_DEPOSIT_EXCLUDED` 归零；非整点通过 → `GUARD_NON_WHOLE_POINT_REJECTED` 归零；deposit-refund 上限非 0 → `GUARD_DEPOSIT_REFUND_MAX_GIFT_CENTS` 非 0；测试非 0 → `GUARD_HANDLERS_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3578.sh r3` | `docs/evidence/3578/R3-settlement-policy.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；`SETTLE_SCREENSHOT_CAP_POINTS=0` `SETTLE_SCREENSHOT_GIFT_REJECTED=1` `SETTLE_NORMAL_P_REFUND_POINTS=0` `SETTLE_NORMAL_CASH_REFUNDABLE_CENTS=50000` `SETTLE_NORMAL_DEPOSIT_REFUND_CENTS=50000` `SETTLE_NORMAL_CONSERVATION_OK=1` `SETTLE_EARLY_CAP_POINTS=840` `SETTLE_EARLY_P_REFUND_POINTS=60` `SETTLE_EARLY_NET_CASH_CENTS=64000` `SETTLE_EARLY_CONSERVATION_OK=1` `SETTLE_SERVICES_EXIT=0` `R3_OK=1` | 12 个 token 取上述值 | 正常返还退点非 0 → `SETTLE_NORMAL_P_REFUND_POINTS` 非 0；押金进入乐币基数导致截图单 cap>0 → `SETTLE_SCREENSHOT_CAP_POINTS` 非 0 或 `SETTLE_SCREENSHOT_GIFT_REJECTED` 归零；提前返还 cap/退点/净现金偏离 → 对应 token 不匹配；测试非 0 → `SETTLE_SERVICES_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3578.sh r4` | `docs/evidence/3578/R4-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`verify_lib_finish` 对账；`GO_BUILD_EXIT=0` `HANDLERS_REGRESSION_EXIT=0` `SERVICES_REGRESSION_EXIT=0` `R4_OK=1` | 4 个 token 取上述值 | `go build ./...` 失败 → `GO_BUILD_EXIT` 非 0；翻转后的 #3397/#3419 或 #3521/#2362/#1757 回归失败 → `HANDLERS_REGRESSION_EXIT` 非 0；services 既有纯函数回归失败 → `SERVICES_REGRESSION_EXIT` 非 0；任一非 0 → `R4_OK` 归零且 exit 1 | dev |

### Input Truth & Tool Preflight

- Source of truth：Issue #3578 正文 + 最新 Owner 重新定性评论（`2026-12-18T06:11:47Z`）+ 当前 `origin/develop`（`0ef04d942`）源码/文档事实表 §0。
- 差异核对（只读，analyze 已执行）：
  - `git grep -n` 确认旧口径 18 处（`本单实收`、`当前级别 pay_ratio`、`赠点退回`、`仅 type=rent/...`、`cap_rate` 等）全部位于本计划 8 份目标文档；无其他目标文档外的核心文档冲突。
  - 端点核对：`POST /api/rental/calculate`（`backend/main.go:771`）、`POST /api/pay/calculate`（`:807`）、`POST /api/pay/prepay`（`:804`）、`POST /api/user/orders`（`:756`）、`POST /api/orders/:id/cancel-by-user`（`:785`）、`POST /api/warehouse/orders/:id/staff-cancel`（`:733`）均在路由注册表；计划中引用的端点全部合法。
  - 核心文档一致性：本计划修改 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/ui/ui.md`，已按 `## Core Update` 登记；Owner 重新定性评论即本次核心文档口径变更的业务依据。
  - 旧 Rev3 产物不在 `origin/develop`；`/work` 重置分支后不得恢复 `backend/tools/giftguard/**`、`scripts/gift-points-guard*`、allowlist、旧 `docs/cases/gift-points-contract.md` 与旧 `docs/evidence/3578/*`。
- 工具前置：Go 模块目录 `backend`（`backend/go.mod`）；测试夹具 `backend/handlers/testfixtures.SetupTestDB` / `SeedTenantFK` / `SeedUserFK` / `SeedInstrumentFK` / `SeedOrderParents` / `SetupWechatPayMock`、`testutil.SetDB` / `MakeOrderingCustomer`；新测试不得裸连接/DDL/TRUNCATE（`scripts/check-test-fixtures.sh` 契约）；重命令经 `heavy-run.sh --scope host`；行级不跑全量 `go test ./...`（由父/批次 gate 承担）；缺 Go/依赖 → runner exit 2，不判 PASS。
- 工具盲区：本计划刻意不引入 AST/JS token 静态分析器或 mutation 自检（Owner 明确禁止）；运行时守卫仅覆盖 `rent`/`renewal` 与现有支付入口，不覆盖前端渲染/快照比例/结算 fail-closed/退款展示（后续单重评估）；文档一致性用固定公共块+禁串静态检查，避免可被任意措辞绕过的宽泛谓词。
- 损坏输入/失败出口：`gift_used<0` → 40002 `乐币抵扣金额不合法`；非整元/非整点 → 40002 `乐币必须为整点数（100 分/点）`；非 rent/renewal 携带 `gift_used>0` → 40002（membership 专用文案/其他类型通用文案）且不落 `order_payment_records`；rent/renewal 无法确定租金基数 → 40002 `无法确定订单租金，暂不可使用乐币` 且不落记录；超租金上限 → 40002 `乐币抵扣超出本单上限`；文档旧串残留/公共块缺失 → R1 exit 1。

### Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 废弃 Rev3 通用 AST/47 变体/allowlist；分支从当前 `origin/develop` 重建，不恢复 `backend/tools/giftguard/**` / `scripts/gift-points-guard*` / 旧 contract 文档/旧 evidence | Architect（Owner 2026-12-18 重新定性） | Owner 评论 `2026-12-18T06:11:47Z`；被 Reset 声明列出 | 若 `work` 发现旧分支产物出现在 diff → 视为执行偏差，回退到 `origin/develop` 重建后继续，不基于旧产物增量修补 |
| D2 文档口径为单一权威：`target_semantics` 采用 Owner 重新定性（仅 rent/renewal、券后租金+快照、正常返还只退押金/不涉及退乐币、展示分账）；8 份文档同步收敛 | Architect | Owner 重新定性 + docs 事实 §0 第 6 行；R1 静态检查固定公共块与禁串 | 若发现某文档存在额外旧口径且未列入禁串 → 补入 R1 禁串与 D1 收敛清单后重跑；禁止保留旧口径与新增注释并存 |
| D3 运行时守卫只做 3 个现有后端入口的简单 guard：`POST /api/rental/calculate` 租金基数、`POST /api/pay/calculate` 非 rent/renewal 归零+租金基数、`POST /api/pay/prepay` 类型/整点/租金 cap；不改快照比例/前端/结算 fail-closed/退款记录 | Architect | Owner「简单针对性守卫」；`target_semantics` 锁定的现行输入；§0 事实 1-3/7 | 若审计要求补快照比例/前端/结算修复 → 作为后续单重新评估（不扩本单）；若发现新增入口可绕过 → 先回 Architect 更新本计划与 R2 合同 |
| D4 Evidence Contract 4 行（R1–R4）一一映射矩阵；产物仅 `docs/evidence/3578/R*.txt`；R1 static 由 Decision Lock 记录（无 UI 行）；runner 必须 `source scripts/verify-lib.sh` 并 `verify_lib_finish 3578`；`evidence.json` 在 fix commit 后干净树生成并写入实际读取的 5 模块 `checks_applied`（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`enum-validation.md`、`import-removal.md`） | Architect | verification-matrix §2.1/§2.3 + #3046；selector 输出 5 模块 | 缺行/缺负例/产物落 tmp/token 对账失败 → P12/P6 FAIL，不得 accept；static UI 豁免未涉及 UI 渲染行 |
| D5 新测试只使用 `testfixtures.*`（SetupTestDB/Seed*）与纯函数 services 测试；不跑全量 suite；只跑 R4 定向回归 | Architect | 测试夹具契约与轻/重边界 | 若新测试裸连/DDL/TRUNCATE → `check-test-fixtures.sh` 违规且审计 REJECT；若全量失败无法归因 → 交父/批次 gate，不在本单加全量行 |
| D6 后续 #3582/#3583/#3584/#3581 在 #3578 收口后重新评估；本单不实现其剩余项，也不为其预建 allowlist/巨型守卫前置 | Architect | Owner 重新定性评论；related issue 现状（#3579/#3580 已关闭，#3581/#3582/#3583/#3584 均 holdon 且旧计划引用已废弃的 #3578 guard/allowlist） | 若后续单开工核对发现引用旧 `docs/cases/gift-points-contract.md`/`scripts/gift-points-guard*` → 按 `plan_stale` 回 Architect 重写后续计划，不猜测、不在本单补旧产物 |

### Out of Scope

- 通用静态分析器 / AST/JS 词法引擎 / 47 mutation 变体 / allowlist ratchet / `backend/tools/giftguard/**` / `scripts/gift-points-guard*`（Owner 明确禁止；不属于本单）。
- 结算 fail-closed、`ComputeRefundSpec` 错误返回部分结果、1.85 混账、结算落库失败处理（后续单重新评估）。
- 退款展示/收支记录分账实现（`backend/handlers/order.go` `refund_records` 拆分、H5/weapp OrderDetail 分列与标签映射）；本单只收敛文档契约。
- 优惠券后/下单快照比例在各入口的完整统一、legacy 批次快照格式、前端支付页按类型入口组件改造（本单后端 `max_gift_amount=0` 已使现有前端入口自然隐藏；进一步统一后续重评估）。
- `prepaid_points`/`prepaid_points_max` 废弃字段清理、历史数据修复/回填/DB 迁移、预生产数据操作。
- 本计划 8 份文档之外的历史 evidence/test-case 文档（`docs/evidence/**` 旧产物、`docs/test-cases/**`）不重写。
- 部署/小程序上传/真机验证（本单只提供后端定向测试与文档静态证据）。

## Core Update

[Core Update Required] —— Owner 2026-12-18 重新定性授权乐币口径全局收敛；本计划修改下列核心/权威文档，先文档后代码，不改变本单锁定之外的业务行为。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §6.5 `refund_records` 注释为三项混合合计；§8.11.1 wallet 基数=本单实收（租金+押金+物流）；§8.11.2 prepay 未限制非 rent/renewal；§8.12 赠点上限以本单实收为基数、示例 26/2640 | ① §6.5 改为 `settlement.cash_refundable`=实际现金净退款、`gift_points_refunded`、`total_refund` 语义；`refund_records` 分项行（`wechat_pay` 仅现金、乐币 `gift_points` 单列，零分项省略）并把混合合计注释移除；② §8.11.1 改为仅 `rent`/`renewal` 的券后租金基数（不含押金/物流/其他费用），非 rent/renewal `max_gift_amount=0`；③ §8.11.2 写明仅 rent/renewal 可 `gift_used>0`、其他类型 40002、整点/整元、cap 租金基数；④ §8.12 改租金基数唯一算式、示例 `gift_points_max=20`/`max_gift_amount=2040`、保留 `cash_to_pay=total_rent+deposit` 金额不变量；清除全部「本单实收」旧基数表述 | Owner 重新定性要求文档全局收敛（支付、结算退还），消除旧基数/混合展示口径回流 |
| `docs/spec/features.md` | §3 退款顺序仅写赠点超 cap 退回；§5.2 `pay_ratio` 写 `floor(应付总额 × pay_ratio)`、退款写 `A1 = floor(R1 × 当前级别 pay_ratio)`；§6.2 结算写当前级别重算 | §3 区分正常返还只退押金（不涉及退乐币）与提前归还退超额；§5.2 改为仅 rent/renewal、券后租金×下单快照 `points_policy_snapshot`、整点、禁止非租金项；退款规则改 `R_after_coupon_actual × ratio_snapshot` 并补正常返还只退押金；§6.2 同步快照/正常与提前区分 | 与 `docs/cases/lease.md` L-06、`docs/cases/membership.md` M-03 及 Owner 口径一致 |
| `docs/spec/ui/ui.md` | 归还结算页赠点调整按 `floor(实际租金 × cap_rate / 100)`；支付确认页按 `points_policy.cap_rate` 自动计算 | 归还结算页改为提前归还按券后租金×下单快照重算超额退点、正常返还只退押金不涉及退乐币；支付页赠点来源改为 `points_policy_snapshot`，删除 `cap_rate` 旧字段口径 | UI 规格与支付/结算退还权威口径一致，避免旧 `cap_rate` 字段回流 |
| `docs/cases/membership.md` | M-03 抵扣范围仅列押金/物流/维修，上限写应付租金×当前级别 pay_ratio；M-06 只写差额公式无正常返还声明 | M-03 补全禁止项（含 payment_shortfall/damage/loss/membership/overdue_penalty）、仅 rent/renewal、券后租金+快照+整点；M-06 明确提前归还上限差额法与正常返还只退押金/不涉及退乐币、取消全额退点独立路径 | 会员与乐币权威手册对齐 Owner 口径 |
| `docs/cases/lease.md` | L-02/L-06 公式用 `R_actual`；L-04C 写「支持赠点/优惠码」；L-05 displays 写应付总额×级别 pay_ratio；L-06 缺少正常返还声明 | 补公共政策块；公式统一 `R_after_coupon_actual`+`ratio_snapshot`；L-04C 改仅优惠码；L-05 displays 改券后租金×快照；明确正常返还只退押金、提前归还可退超额 | 租赁用例权威与支付/退还口径一致 |
| `docs/cases/settlement-refund-spec-v2.md` | 已有券后/快照/上限差额公式，但无正常返还只退押金/展示分账口径 | §0/§1/§10/§14 补使用范围、正常返还只退押金/不涉及退乐币、提前归还、取消独立路径、`method=wechat_pay` 仅现金与前后端分列口径，补正常返还 `p_refund=0` 用例说明 | 结算退还规范与 Owner 新口径及 §0 场景一致 |
| `docs/cases/settlement-accounting-rules.md` | §10.1 P3 仅写乐币只抵租金且有上限；无正常返还/展示分账声明 | §10.1/§10.2/§10.4 补仅 rent/renewal、禁止非租金项、正常返还只退押金/不涉及退乐币、提前归还差额法、`cash_refundable`/`gift_points_refunded`/`refund_records` 分账语义 | 记账裁定与结算退还及 API 展示口径一致 |
| `docs/cases/cases.md` | 旧段含「仅 type=rent/repair/requote/damage」、`当前级别 pay_ratio`、`赠点退回`、应付金额基数与旧退款差额公式 | 支付页乐币入口改仅 rent/renewal + 券后租金/快照、押金退款/退款展示去掉赠点退回混写、退款差额段改为提前归还上限差额法 + 正常返还只退押金 + 展示分账，删除全部旧公式串 | 清除历史用例重复文档中的旧口径，避免再次被引用漂移 |

### Files（变更文件清单）

实现与文档：

- `backend/handlers/gift_points_policy.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/gift_cap_3397_test.go`
- `backend/handlers/gift_cap_3419_test.go`
- `backend/handlers/gift_points_policy_3578_test.go`
- `backend/services/gift_point_policy_3578_test.go`
- `scripts/verify-3578.sh`
- `docs/cases/membership.md`
- `docs/cases/lease.md`
- `docs/cases/settlement-refund-spec-v2.md`
- `docs/cases/settlement-accounting-rules.md`
- `docs/cases/cases.md`
- `docs/spec/features.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

证据：

- `docs/evidence/3578/plan.md`
- `docs/evidence/3578/R1-doc-convergence.txt`
- `docs/evidence/3578/R2-handler-guards.txt`
- `docs/evidence/3578/R3-settlement-policy.txt`
- `docs/evidence/3578/R4-build-regression.txt`
- `docs/evidence/3578/evidence.json`
- `docs/evidence/3578/pre-ready-3578.json`

### Workload

- Size: M
- Basis: 最小重置版：8 份文档口径收敛 + 3 个现有 handler 入口简单守卫 + 2 个定向 Go 测试文件 + 1 个非静态分析 verify runner + 4 条 Evidence Contract 行（R1–R4）；无 DB 模型/DDL/迁移、无新端点、无通用静态分析器；按重置目标收敛为 M（旧 Rev3 的 L 级 AST/47 变体/allowlist 已废弃）
- Confidence: high

