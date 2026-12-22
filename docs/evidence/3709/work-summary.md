## Work Summary

### Build & Gate

- evidence: `docs/evidence/3709/evidence.json`
- build: 1.0.cbfb781fe330
- commit: cbfb781fe330d1a31b0822edb907ee3283b9616a
- dirty: false
- gate: PASS (pre-ready-3709.json @ 20261222-161554)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3709/R1-accounts.txt |
| R2 | PASS | docs/evidence/3709/R2-damage-unified.txt |
| R3 | PASS | docs/evidence/3709/R3-payment-notify.txt |
| R4 | PASS | docs/evidence/3709/R4-regression.txt |
| R5 | PASS | docs/evidence/3709/R5-docs.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 乐币/现金混算 → 点数/面值/净额 token 偏离；subtotal 漏损坏 → `R1_PAYABLE_SUBTOTAL` 非 300；net_block 用 total_refund 判方向 → `R1_DIR_IS_SHORTFALL=0`；fee_detail 与 calculate 不一致 → `R1_FEE_CALC_MATCH=0`；组合缺项 → `R1_COMBO_CASES` 非 7; observed: 已执行负例检测：截图订单/7 组组合断言乐币点与面值、现金已收/应退/应补缴与 net_cash 方向；payable_block.subtotal 含 damage_fee（300=100+100+100）；fee_detail 与 calculate 账户对象逐字段一致；方向不以 total_refund 判定。
- R2: PASS; negative: 面板/支付/通知沿用混合公式 → shortfall/refund/amount 非期望值或出现旧“应退 ¥7/应退款 ¥9”；收据混加合计 → `R2_RECEIPT_NO_MIX=0`；收据应付未含损坏 → `R2_RECEIPT_PAYABLE` 非 300；ResolveAppeal 用押金差 → `R2_APPEAL_NO_DEPOSIT_DIFF=0`; observed: 已执行负例检测：面板/支付计算/AgreeDamage 通知金额=现金补缴 200 分、乐币退还 9 点且无旧“应退 ¥7/应退款 ¥9”文案；收据无混合“实际退款合计/其中赠点抵扣/现金应付”行且应付合计=300 分；ResolveAppeal 通知无押金差/“将退还差额/需支付差额”文案。
- R3: PASS; negative: 补缴详情混入乐币/金额错 → `R3_SF_DETAILS_OK=0` 或 `R3_SF_CALC_AMOUNT` 非 200；未发/重复发补缴成功通知 → `R3_SF_SUCCESS_SENT=0`/`R3_SF_SUCCESS_ONCE=0`；补缴通知引用退款 → `R3_SF_NO_REFUND_PROGRESS=0`；出现“仅” → `R3_NOTIFY_NO_JIN=0`；取消/退款未分列 → `R3_CANCEL_SPLIT_OK=0`/`R3_REFUND_SPLIT_OK=0`; observed: 已执行负例检测：补缴详情金额=200 且 paid_total 仅现金实收、points_consumed=1/points_refund=9；补缴通知不含“退款”；applySideEffects 首次恰 1 条“补缴成功”且重放不新增；退款/取消详情现金与乐币分列；所有通知无“仅”字。 新增 RowsAffected 门控断言：删除通知后重放已关闭补缴记录不重新创建（ASSERT shortfall_success_rows_affected_gate=1）。
- R4: PASS; negative: Go 编译/定向测试失败（含 `TestDamagePanel_DisputeIsolation_3291` 旧断言 50000/20000、`TestRefundPath2_AcceptThenStaffRefund` 因 `scan_time=time.Now()` 时间漂移逾期进入补缴） → `R4_BUILD_EXIT`/`R4_TARGETED_OK`/`R4_TEST_EXIT` 非期望值；旧断言未翻转（含 `settlement_dispute_3291_test.go` 未翻到 40000/10000、`refund_flow_test.go` 未固定 `refundFlowScanTime`/`2026-07-30T12:00:00Z` 或仍含 `"scan_time": time.Now().UTC()`） → `R4_LEGACY_ASSERTIONS_UPDATED=0` 或测试失败; observed: 已执行负例检测：Go build 与定向回归（含翻转后的旧断言：unsettled net_block=none、收据乐币/现金分列、净额/毛额分列、3602/1746/1858/2453 用例、#3291 面板 40000/10000）全部 exit 0；refund_flow_test.go 固定 refundFlowScanTime=2026-07-30T12:00:00Z（无时间漂移、逾期=0），接受定损走 deposit_refunding → 员工退款 → completed；R4 静态门锁定 refundFlowScanTime/日期锚点并禁止 scan_time time.Now().UTC() 回潮。
- R5: PASS; negative: 任一文档未同步/缺锚点或 `settlement-accounting-rules.md` 仍写“面板预览沿用 #3291 D-9 不扣逾期” → `R5_DOC_PANEL=0` 或对应 token 为 0；端点未注册 → `R5_ENDPOINTS_OK=0`; observed: 已执行负例检测：api.md 分账户 details/ref.damage/净额方向（旧 total_refund 方向表述已移除）、ui.md 定损通知/收据/补缴页契约、cases.md 截图订单期望数字与组合规则、spec 分账户契约与 deprecated 说明、accounting/cases/spec 面板 supersede 记录均命中；端点 extract 含 orders/:id 与 settlements/:id/calculate。

### Matrix n/n

- R1 分账户字段与截图/组合 fixture：乐币点+面值、现金已收/退/补/net_cash 方向、应付合计含损坏行，GET /api/orders/:id 与 GET /api/user/settlements/:id/calculate 一致 — PASS (docs/evidence/3709/R1-accounts.txt)
- R2 定损/通知/接受/申诉统一分账户：面板/通知详情/pay calculate/prepay 金额=现金补缴 200、乐币退 9 点；收据无混合合计；ResolveAppeal 不按押金差公式 — PASS (docs/evidence/3709/R2-damage-unified.txt)
- R3 补缴/退款/取消支付确认页分账户 + 补缴通知只写补缴义务 + 补缴成功独立幂等通知 — PASS (docs/evidence/3709/R3-payment-notify.txt)
- R4 旧断言翻转后回归 + Go 编译/定向测试通过（含既有结算/定损/收据/补缴/#3291 面板/订单详情/退款流程回归用例） — PASS (docs/evidence/3709/R4-regression.txt)
- R5 5 份文档口径同步（账户字段、net_block 方向、应付损坏行、通知/收据规则、面板 supersede）与端点注册表静态核对 — PASS (docs/evidence/3709/R5-docs.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.cbfb781fe330
- commit: cbfb781fe330d1a31b0822edb907ee3283b9616a
- dirty: false
- plan_sha256: a3f09055be07f968750841b86253e595c0c9d89ff6296ce3ac97d06007621a7b
- head: cbfb781fe330d1a31b0822edb907ee3283b9616a

### 契约三向核对

- Plan/API：Accepted Plan 锁定分账户字段 points_account / cash_account / payable_account、payable_block.damage_fee、net_block 执行口径；已同步 docs/spec/api/api.md §fee_detail 与 §8.13 归还结算说明。
- Handler：computeSettlement/ComputeRefundSpec 为唯一计算源；computeDamageBreakdown、buildDamagePanelData、GetNotificationDetail、AgreeDamage、ResolveAppeal、loadDamagePayment、loadShortfallPayment、loadRefundPayment、loadCancelledOrderRefund、收据/补缴文本/action_data 与补缴成功通知全部消费分账户字段，未写第二套混合公式。
- 文档/通知：docs/spec/ui/ui.md 同步 fee_detail 分账户展示口径；docs/cases/cases.md、docs/cases/settlement-refund-spec-v2.md 与 docs/cases/settlement-accounting-rules.md 同步收据/通知/补缴成功/面板口径 supersede 规则；所有新通知/收据文本无“仅”字、无混合退款合计。
- 核对结果：Plan / API / UI / cases / spec / handler / test 口径一致，由 R1（字段与 7 组合）、R2（定损/申诉/收据）、R3（补缴/退款/取消与幂等通知）、R4（回归，含 #3291 面板翻转与 refund_flow 固定 scan_time）、R5（5 份文档与端点注册表）覆盖。

### Conclusion

- 结论：结算统一由 computeSettlement/ComputeRefundSpec 分账户结果驱动；fee_detail 与 calculate 输出 points_account/cash_account/payable_account、payable_block.damage_fee 与执行口径 net_block，定损/申诉/收据/补缴/通知/支付确认页全部改为分账户。
- Rev 3：按 Accepted Plan Rev 3 D12 将 `refund_flow_test.go` 的 scan_time 固定为 `refundFlowScanTime = 2026-07-30T12:00:00Z`（合同覆盖期内，逾期=0），保留 #1607「接受定损 → deposit_refunding → 员工退款 → completed」意图；R4 静态门锁定该锚点并禁止 `"scan_time": time.Now().UTC()` 回潮。
- checks_applied: light-heavy.md / verification-matrix.md / plan-completeness.md / enum-validation.md；SKIP:NOT_APPLICABLE import-removal（无删除/合并/import 移除）；selector WARN:CHECK_CAP 见计划。
- 风险：按计划 Out of Scope / #2651，本轮使用 no-full-gate（全量 gate 跳过，由批次 gate 承担；no-full-gate 原因：计划 D8/Out of Scope 明确本单不跑全量 go test ./...）；巡检遗留/未列入本单的旧测试口径由批次 gate 基线差分复核。
- 未决项：无（状态机、待补缴门禁与前端页面改版属后续单）。

*Model: DeepSeek V4.1 Flash 1214*
