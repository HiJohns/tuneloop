## Work Summary

### Build & Gate

- evidence: `docs/evidence/3710/evidence.json`
- build: 1.0.67c80a24c0fc
- commit: 67c80a24c0fc1250d3eda5cf589863c75f0e2eaf
- dirty: false
- gate: PASS (pre-ready-3710.json @ 20261223-122527; P5 full gate HEAD failures subset of origin/develop)
- evidence rows: 9/9 PASS

### Selector / Checks

- selector 命令：`bash scripts/select-checks.sh --tags "code:go,code:js,doc,ui,api-contract,status:todo" --files "<planned files>" --list`
- 选中模块：light-heavy.md / verification-matrix.md / plan-completeness.md / api-path-check.md / contract-check.md
- `WARN:CHECK_UNKNOWN_TAG status:todo`（流程标签，计划 Decision Lock D12 已登记）
- `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,frontend-diag.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`
- `SKIP:CHECK_NOT_SELECTED external-api-check.md`
- `SKIP:CHECK_NOT_SELECTED enum-validation.md`
- `SKIP:CHECK_NOT_SELECTED import-removal.md`
- `SKIP:CHECK_NOT_SELECTED reachability.md`
- `SKIP:CHECK_NOT_SELECTED silent-error-check.md`
- `SKIP:CHECK_NOT_SELECTED test-and-audit-card.md`
- `SKIP:CHECK_NOT_SELECTED diag-feasibility.md`
- `SKIP:CHECK_NOT_SELECTED fn-contract-check.md`
- `SKIP:CHECK_NOT_SELECTED core-doc-check.md`
- `SKIP:CHECK_NOT_SELECTED core-update-audit.md`
- `SKIP:CHECK_NOT_SELECTED design-doc-coverage.md`
- `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check.md`
- `SKIP:CHECK_NOT_SELECTED i18n-scan.md`
- `SKIP:CHECK_NOT_SELECTED presentation-contract.md`
- `SKIP:CHECK_NOT_SELECTED render-smoke-check.md`
- `SKIP:CHECK_NOT_SELECTED rich-content-check.md`
- `SKIP:CHECK_NOT_SELECTED ux-walkthrough.md`
- `SKIP:CHECK_NOT_SELECTED frontend-diag.md`
- `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion.md`
- `SKIP:CHECK_NOT_SELECTED replay-equivalence.md`
- `SKIP:CHECK_NOT_SELECTED db-migration-check.md`
- `SKIP:CHECK_NOT_SELECTED migration-audit.md`
- `SKIP:CHECK_NOT_SELECTED evidence-provenance.md`
- `SKIP:CHECK_NOT_SELECTED multi-node-collaboration.md`
- checks_applied: light-heavy.md / verification-matrix.md / plan-completeness.md / api-path-check.md / contract-check.md
- 端点静态核对：`bash scripts/api-endpoint-check.sh --check docs/evidence/3710/plan.md` → `OK=44 UNKNOWN=0 TOTAL=44`；`plan-lint` PASS（token conflict 警告为负例 token 0/1 文本引用）。

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3710/R1-finalize-shortfall.txt |
| R2 | PASS | docs/evidence/3710/R2-refund-lifecycle.txt |
| R3 | PASS | docs/evidence/3710/R3-obligation-gates.txt |
| R4 | PASS | docs/evidence/3710/R4-stock-decoupling.txt |
| R5 | PASS | docs/evidence/3710/R5-points-failclosed.txt |
| R6 | PASS | docs/evidence/3710/R6-notifications.txt |
| R7 | PASS | docs/evidence/3710/R7-mobile-settlement-ui.txt |
| R8 | PASS | docs/evidence/3710/R8-docs-sync.txt |
| R9 | PASS | docs/evidence/3710/R9-regression-build.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 定稿不建 settlement/shortfall；重复创建；完成后隐藏 payable_shortfall；#1838 残留未关闭/仍暴露；observed: AgreeDamage/ResolveAppeal/InspectReturn(good) 定稿即落最终 settlement 与唯一 pending payment_shortfall；重复 agree 幂等；完成后 GetOrder 仍返回 payable_shortfall；历史残留 pending 行被 reaper 关闭不暴露。
- R2: PASS; negative: 退款发起即 completed/deposit_refunded=true；回调不完成；失败不可重试；仅乐币不等恢复即完成/需现金回调；observed: 现金退款提交后 refunding/deposit_refunding/deposit_refunded=false；REFUND.SUCCESS 回调置 completed/订单 completed/deposit_refunded=true 且通知幂等；API 失败置 failed 并可重试；仅乐币恢复成功直接 completed；shortfall/refund pending、loss diff>0 pending、terminate 均不提前置 deposit_refunded。
- R3: PASS; negative: 纳入 damage/loss/repair/renewal/unpaid；漏 expired；按 record.user_id 过滤；查询错误放行/写库；注销/新租/批量未 40922；续租被拦/不清逾期；observed: 义务仅含 payment_shortfall + overdue_order 且按 orders.user_id 关联（record.user_id 混存仍命中）；排除 damage/loss/repair/renewal/unpaid；查询失败 fail-closed；账号注销 40922、新租/批量 409/40922 结构化 items 且零写入；续租返回提示不阻断且续租后清逾期。
- R4: PASS; negative: 任一财务路径改写 stock_status；定损接受/申诉写 available；scheduler 提前 completed/deposit_refunded/stock/通知；observed: available/rented/maintenance/reserved 四态下 ConfirmSettlement/StaffRefundOrder/补缴回调/退款回调/AgreeDamage/ResolveAppeal 前后 stock_status 不变；scheduler 不写 status/deposit_refunded/stock/通知。
- R5: PASS; negative: 恢复额不足/错误只 log 继续；失败后残留 settlement/refund/shortfall/取消状态；observed: 乐币恢复不足/缺失时 ConfirmSettlement/executeRefund/CancelOrderByCustomer 返回显式错误并回滚，无 settlement/退款/短补缴/订单状态/库存半成功。
- R6: PASS; negative: 标题仍混用；账户行错误/出现「仅」；补缴通知引用退款进度；补缴成功依赖退款；退款通知缺失/覆盖；observed: 结算/退款通知标题统一「结算通知」且仅列实际退乐币/退现金/补现金、无「仅」；补缴通知标题「订单需补缴」仅围绕义务；补缴成功独立幂等；退款成功/失败事件独立。
- R7: PASS; negative: 仍显示押金退款中/押金退还中；refunding/failed 文案缺失；员工退款本地强制 completed/旧 toast；completed 隐藏去补缴；overdue_order 标签缺失；PC 标签未改；observed: H5/weapp 真实 render 显示「结算处理中」「退款处理中」「退款失败」；员工提交退款 toast「退款已提交，处理中」且保持结算处理中/按钮处理中，回调后完成；completed+pending shortfall 仍展示需补缴与去补缴；续租提示非阻断；注销 overdue_order 显示「逾期未还/已逾期」；PC/后端标签静态断言通过。
- R8: PASS; negative: 任一文档缺统一义务/40922/回调状态/结算处理中/通知/库存/乐币口径；observed: 8 份文档 grep 断言统一义务/40922/REFUND.SUCCESS/refunding/deposit_refunded/结算处理中/退款处理中/退款失败/去补缴/逾期未还/已逾期/库存解耦/乐币 fail-closed/通知规则均命中。
- R9: PASS; negative: 任一 build/回归/lint 非 0；no-undef>0；dist-weapp 非 base.wxml 含原生 HTML 标签；全量后端套件作为行级命令；observed: go build ./...、定向回归 go test、Node22 ESLint（0 errors）、H5/weapp fresh build 与 wxml 原生 HTML 探针计数 0 全部通过。

### Matrix 9/9

- R1 定稿即落最终结算快照与 pending 补缴；完成后仍可见可付；历史残留 reaper — PASS (docs/evidence/3710/R1-finalize-shortfall.txt)
- R2 现金退款回调生命周期、失败重试、仅乐币完成、deposit_refunded 守卫 — PASS (docs/evidence/3710/R2-refund-lifecycle.txt)
- R3 统一义务谓词/全平台门禁/续租提示/逾期清除 — PASS (docs/evidence/3710/R3-obligation-gates.txt)
- R4 财务/结算路径与 stock_status 解耦（含 scheduler/damage 路径） — PASS (docs/evidence/3710/R4-stock-decoupling.txt)
- R5 乐币恢复 fail-closed 与取消订单事务回滚 — PASS (docs/evidence/3710/R5-points-failclosed.txt)
- R6 通知标题/账户分列/补缴与退款通知独立 — PASS (docs/evidence/3710/R6-notifications.txt)
- R7 前端标签/退款状态/员工退款交互/完成后补缴/续租提示/注销标签（H5+weapp+PC） — PASS (docs/evidence/3710/R7-mobile-settlement-ui.txt)
- R8 核心/案例/规格文档同步 — PASS (docs/evidence/3710/R8-docs-sync.txt)
- R9 回归、编译与双端构建 — PASS (docs/evidence/3710/R9-regression-build.txt)
- total: 9/9 rows PASS

### Provenance

- build: 1.0.67c80a24c0fc
- commit: 67c80a24c0fc1250d3eda5cf589863c75f0e2eaf
- dirty: false
- plan_sha256: dc905bd9ce84480c4af114fe03be21bd226f5d8b9edf31b3b3ac44b2db29f8b4
- head: b4714513d961f4d5bd892b5139058ce6ca30304a

### 契约三向核对

- Plan/API：`docs/spec/api/api.md` 同步统一义务（`payment_shortfall` + `overdue_order`）、账号注销 40922、新租/批量 409/40922 `pending_obligations`、`GET /api/orders/:id` 完成后 `payable_shortfall`、`refund_status` 枚举与 `deposit_refunded` 时机、AgreeDamage/ResolveAppeal/InspectReturn 定稿即结算/补缴、REFUND.SUCCESS 回调、续租 calculate 提示。
- Handler：`backend/handlers/settlement_lifecycle.go` 统一 `finalizeSettlementTx`/`initiateSettlementCashRefundTx`/`settleShortfallPaymentTx`/`restoreGiftPointsFailClosedTx`；`backend/services/settlement_obligations.go` 统一义务谓词/reaper；AgreeDamage/ResolveAppeal/InspectReturn/ConfirmSettlement/StaffRefundOrder/回调/scheduler 全部接线且不写库存。
- 文档/通知/前端：ui.md/features.md/cases.md/settlement-accounting-rules.md/settlement-refund-spec-v2.md/lease.md/instrument-loss.md 同步新口径；H5/weapp/PC 标签、退款状态、员工退款交互、完成后补缴、续租提示、注销标签更新；通知标题「结算通知」/账户分列/补缴独立/无「仅」。
- 核对结果：Plan / API / UI / cases / spec / handler / test 口径一致，由 R1–R9 覆盖。

### Changed Files Note

- 计划外必要文件（`--allow-file`）：`backend/handlers/repair_1866_test.go`、`backend/handlers/settlement_accounts_3709_test.go`、`backend/handlers/settlement_spec_preview_2424_test.go`（被翻转旧语义断言/fixture 遗漏的必要同步，否则新语义下全量 gate 新增红）、`backend/handlers/repair_request_auth_1881_test.go`（消除多站点同 org 夹具 First() 任意站点导致的既有 flaky）、`frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`（清理用户面禁用文案「押金已退还」）、`docs/evidence/3710/work-summary.md`、`docs/evidence/3710/changed-files.txt`（证据元数据）。
- 其余改动均在 Accepted Plan Files 清单内。

### Conclusion

- 结论：结算定稿、退款回调生命周期、统一义务门禁、库存解耦、乐币 fail-closed、通知独立与前端状态展示均按 Accepted Plan Rev 1 落地；9 条证据全 PASS。
- 风险/限制：行级证据使用定向 Go/vitest 测试与双端构建，不包含真实微信退款网络调用；全量后端套件由 pre-ready P5 baseline 差分承担（HEAD 失败集 ⊆ origin/develop 基线）。
- 未决项：无。

*Model: DeepSeek V4.1 Flash 1214*
