## Work Summary

### Build & Gate

- evidence: `docs/evidence/3105/evidence.json`
- build: 1.0.4875a5fa192b
- commit: 4875a5fa192bd19e7ba9b39d5519427059b8dfea
- dirty: false
- gate: not recorded (docs/evidence/3105/pre-ready-3105.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3105/R1-h5-checkout.txt |
| R2 | PASS | docs/evidence/3105/R2-weapp-checkout.txt |
| R3 | PASS | docs/evidence/3105/R3-order-detail.txt |
| R4 | PASS | docs/evidence/3105/R4-doc-lint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 组件仍对 pending_review 早退 → H5_PENDING_BAR 变 0；缺按钮 → H5_PENDING_ACTION 变 0；跳错路径 → H5_PENDING_NAV 变 0；pending 混入「去核身」→ H5_PENDING_GOVERIFY_ABSENT 变 0；verified 也渲染 → H5_VERIFIED_BAR 变 1；rejected 样式/文案被改坏 → H5_REJECTED_BAR 变 0；自证用例失去判别力 → H5_PREFIX_RED 变 0；渲染抛错 → H5_RENDER_ERRORS 大于 0; observed: 红绿实证（真实执行，同一 runner）：把 4 个实现文件与 `docs/spec/ui/ui.md` 还原为修前形态（`git checkout HEAD^ -- <files>`，组件仍 `if (status === 'verified' || status === 'pending_review') return null`）后重跑 `bash scripts/verify-3105.sh r1`，同一 artifact 通道实测变为 `H5_PENDING_BAR=0`、`H5_PENDING_TEXT=0`、`H5_PENDING_ACTION=0`、`H5_PENDING_NAV=0`、`H5_PENDING_GOVERIFY_ABSENT=0`、`VITEST_EXIT=1`（该文件 6/10 用例失败），同时保留的语义守卫仍为 `H5_VERIFIED_BAR=0`、`H5_REJECTED_BAR=1`、`H5_PREFIX_RED=1`——说明断言不是恒真。还原修复版后 10/10 全绿、9 个 token 回到期望值。红产物与日志留在 tmp/red-3105-r1.log（本地复核物，不作证据提交）。
- R2: PASS; negative: 只改 H5 未改 weapp → WEAPP_SINGLE_BAR 或 WEAPP_BATCH_BAR 变 0；weapp 用短路径 → WEAPP_PENDING_NAV 变 0；缺按钮 → WEAPP_PENDING_ACTION 变 0；uploaded 文案被换成 pending 文案 → WEAPP_UPLOADED_BAR 变 0；自证用例失去判别力 → WEAPP_PREFIX_RED 变 0；渲染抛错 → WEAPP_RENDER_ERRORS 大于 0; observed: 红绿实证（真实执行）：修前 weapp 结算页完全无条，同一 runner 在修前树上得到 `WEAPP_SINGLE_BAR=0`、`WEAPP_BATCH_BAR=0`、`WEAPP_PENDING_TEXT=0`、`WEAPP_PENDING_ACTION=0`、`WEAPP_PENDING_NAV=0`、`WEAPP_UPLOADED_BAR=0`、`VITEST_EXIT=1`（`WEAPP_PREFIX_RED=1` 保持 1，证明判定函数没有恒绿）；还原修复版后 9 个 token 全部回到期望值。红产物留在 tmp/red-3105-r2.log（本地复核物，不作证据提交）。
- R3: PASS; negative: 订单详情误用 checkout 形态 → ORDER_NO_LONG_TEXT 变 0 或 ORDER_ACTION_ABSENT 变 0；漏改 weapp 副本 → ORDER_WEAPP_BAR 变 0；放宽已发货门控 → ORDER_SHIPPED_BAR 变 1；短文案被替换 → ORDER_SHORT_TEXT 变 0；渲染抛错 → ORDER_RENDER_ERRORS 大于 0; observed: 红绿实证（真实执行）：修前订单详情被组件短路，同一 runner 得到 `ORDER_H5_BAR=0`、`ORDER_WEAPP_BAR=0`、`ORDER_SHORT_TEXT=0`、`ORDER_NO_LONG_TEXT=0`、`ORDER_ACTION_ABSENT=0`、`VITEST_EXIT=1`（`ORDER_SHIPPED_BAR=0` 始终为 0，说明该负例在修前修后都没有变化，不能单独证明修复）；还原修复版后 8 个 token 全部回到期望值。红产物留在 tmp/red-3105-r3.log（本地复核物，不作证据提交）。
- R4: PASS; negative: 文档未写 checkout 长文案行 → DOC_CHECKOUT_PENDING_ROW 变 0；缺「查看审核状态」→ DOC_PENDING_ACTION 变 0；order 行缺短文案或 — → DOC_ORDER_PENDING_ROW 变 0；三态文案未记录 → DOC_THREE_STATES 变 0；未标注两端范围 → DOC_BOTH_PLATFORMS 变 0；源码文案与文档不一致 → SRC_PENDING_TEXT_MATCH 变 0；仍保留 pending 早退 → SRC_PENDING_NOT_NULL 变 0；ESLint 报 no-undef → LINT_NO_UNDEF 大于 0; observed: 红绿实证（真实执行）：修前文档仍写单一旧句「请先完成实名核身，以免影响发货」、组件仍对 `pending_review` 早退，同一 runner 得到 `DOC_THREE_STATES=0`、`DOC_BOTH_PLATFORMS=0`、`DOC_OLD_SENTENCE_REMOVED=0`、`SRC_PENDING_TEXT_MATCH=0`、`SRC_PENDING_NOT_NULL=0`、`SURFACE_ORDER=0`（`DOC_CHECKOUT_PENDING_ROW` / `DOC_PENDING_ACTION` / `DOC_ORDER_PENDING_ROW` 在修前本就为 1——这两行规格已存在，本单只是把实现补齐，故不能靠它们单独证明修复）。还原修复版后 9 个 token 全部回到期望值。红产物留在 tmp/red-3105-r4.log（本地复核物，不作证据提交）。

### Matrix n/n

- R1 H5 结算页 pending_review 提示条：长文案 + 「查看审核状态」可点并跳 /profile/edit；不出现「去核身」；verified 零条；rejected 仍为既有红条（#2837 回归） — PASS (docs/evidence/3105/R1-h5-checkout.txt)
- R2 weapp 结算页两形态（单品 + 批量）pending_review 提示条：同一文案 + 「查看审核状态」→ Taro.navigateTo('/pages-weapp/profile/edit/index')；uploaded 仍走既有文案 — PASS (docs/evidence/3105/R2-weapp-checkout.txt)
- R3 订单详情两端 pending_review：仅短文案「实名认证审核中」，无「查看审核状态」、无 checkout 长文案；已发货状态零条 — PASS (docs/evidence/3105/R3-order-detail.txt)
- R4 文档口径与源码文案一致（静态结构断言）+ 变更文件 lint：ui.md §2.6.2b 记录 checkout 长文案/「查看审核状态」、order 短文案/—、三态 as-built 文案与两端范围；组件源码含同一组字符串且不再对 pending_review 早退 — PASS (docs/evidence/3105/R4-doc-lint.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.4875a5fa192b
- commit: 4875a5fa192bd19e7ba9b39d5519427059b8dfea
- dirty: false
- plan_sha256: b9d6e4587c35df80361ac7ea69613e9648a0015f80206e1213fab14f0e7b2f1b
- head: 4875a5fa192bd19e7ba9b39d5519427059b8dfea

### Conclusion

- 结论：`pending_review` 不再被 `VerifyWarningBar` 短路——H5 `/checkout`（单件 + 批量）、weapp 结算页（单件 + 批量）显示「实名认证审核中，请等待审核通过后再下单」+「查看审核状态」（H5 → `/profile/edit`，weapp → Taro.navigateTo('/pages-weapp/profile/edit/index')）；订单详情两端按 ui.md §2.6.2b 只显示短文案「实名认证审核中」且无按钮（Decision Lock D2）。
- 边界保持不变：`none/uploaded/rejected` 的 #2040 文案与「去核身」零改动（`H5_REJECTED_BAR=1` 守卫）；`verified` 仍零条；订单详情 `paid|pending_shipment` 门控未放宽（`ORDER_SHIPPED_BAR=0`）。
- 文档与实现同批收口：`docs/spec/ui/ui.md` §2.6.2b 拆出 `none/uploaded/rejected` 三行 as-built 文案并标注两端共用组件，消除「规格 1 句 vs 实现 3 句」漂移（`DOC_THREE_STATES=1`、`DOC_BOTH_PLATFORMS=1`）。
- 风险 / 未决项：R1–R3 是 jsdom 渲染级证据，**不含微信真机观感**（真机像素由 Owner 在预体验版回评，属 Out of Scope）；无后端/API/DB/migration 改动；全量 `npm run smoke` / `go test ./...` 按 D6 交给 Gate-Board #2450 波次。

*Model: DeepSeek V4.1 Flash 1017*
