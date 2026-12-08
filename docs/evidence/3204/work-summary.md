## Work Summary

### Build & Gate

- evidence: `docs/evidence/3204/evidence.json`
- build: 1.0.387207350538
- commit: 3872073505386d3225e39a729df875b36152766a
- dirty: false
- gate: FAIL (pre-ready-3204.json @ 20261208-234833)
- evidence rows: 10/10 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3204/R1-level-filter.txt |
| R2 | PASS | docs/evidence/3204/R2-search.txt |
| R3 | PASS | docs/evidence/3204/R3-pricing-invariance.txt |
| R4 | PASS | docs/evidence/3204/R4-quote-tiers.txt |
| R5 | PASS | docs/evidence/3204/R5-quote-matches-charge.txt |
| R6 | PASS | docs/evidence/3204/R6-pc-wiring.txt |
| R7 | PASS | docs/evidence/3204/R7-docs-api.txt |
| R8 | PASS | docs/evidence/3204/R8-docs-ui.txt |
| R9 | PASS | docs/evidence/3204/R9-lint-build.txt |
| R10 | PASS | docs/evidence/3204/pre-ready-3204.json |

### G0 Golden Acceptance

- R1: PASS; negative: 非法级别被静默忽略（`L1_INVALID_LEVEL_SILENT_FILTER` 非 0）或 `level_id` 仍返回全量（`L1_LEVEL_ID_TOTAL` ≠ 2）→ 失败; observed: both branches asserted: 非法值返回 400/40002 且 `L1_INVALID_LEVEL_SILENT_FILTER=0`；`level_id=not-a-uuid` 未退化为全量
- R2: PASS; negative: OR 未分组导致跨租户命中（`L2_CROSS_TENANT_HITS` 非 0）或空白串退化为全表不筛选以外行为（`L2_BLANK_TOTAL` ≠ 6）→ 失败; observed: not_triggered: 他租户 `SN-ALPHA-999` 存在时 `L2_CROSS_TENANT_HITS=0`（作用域仍包住 OR）
- R3: PASS; negative: 任一筛选组合改变 `daily_rent`/`weekly_rent`/`deposit`（差异非 0）或 GET 写库（`L3_ORDER_WRITES` 非 0）→ 失败; observed: not_triggered: 三种取法 `L3_PRICE_DIFFS=0`，GET 期间 `L3_ORDER_WRITES=0`
- R4: PASS; negative: 档位折扣未生效（`L4_TIER2_SUBTOTAL` ≠ 105000）或 `sum(subtotal)≠total_rent`（`L4_SUM_MATCH` 非 1）→ 失败; observed: not_triggered: 30 天在 [{15,0%},{-1,30%}] 切成 15+15（`L4_TIER1_SUBTOTAL=150000`/`L4_TIER2_SUBTOTAL=105000`，`L4_SUM_MATCH=1`）
- R5: PASS; negative: 下单金额 ≠ 报价合计（`L5_CHARGE_EQUALS_QUOTE` 非 1）或天数错位（实收 31 天 → `L5_ORDER_END_DATE_MATCH` 非 1）→ 失败; observed: not_triggered: 客户端提交 31 天 end_date 被 `rent_days=30` 覆盖为 2024-03-30（`L5_ORDER_DAYS=30`，`L5_ORDER_END_DATE_MATCH=1`）
- R6: PASS; negative: 存在第二个报价调用点（`L6_QUOTE_CALL_SITES` ≠ 1）、旧公式残留（`L6_OLD_FORMULA_HITS` 非 0）、或两条注入负例未判红 → 失败; observed: triggered_negative_fixtures: 注入旧公式 → `L6_NEG_OLD_FORMULA_RED=1`；删除 `rent_days` → `L6_NEG_NO_RENT_DAYS_RED=1`
- R7: PASS; negative: 缺 `level_id`/`search` 参数行、缺 `40002` 说明、或未交叉引用 §8.12 → 失败; observed: not_triggered: 修后 api.md §6.0 六项断言逐条命中（`L7_OK=1`）
- R8: PASS; negative: 规格仍允许页面自造公式或失败时展示金额 → 失败; observed: not_triggered: 修后 ui.md §3.32 明确「禁止日租 × 天数」「失败不得回落」（`L8_OK=1`）
- R9: PASS; negative: eslint error 数 > 0 或 `vite build` 非 0 / 未产出 `frontend-pc/dist/index.html` → 失败; observed: not_triggered: 改动文件 eslint 0 error，vite build exit 0 且产出 dist/index.html
- R10: PASS; negative: 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致）→ 失败; observed: not_triggered: gate 报告 summary.result=PASS、fail=0

### Matrix n/n

- R1 级别筛选契约：level_id 生效、level 兼容、非法值 fail-closed — PASS (docs/evidence/3204/R1-level-filter.txt)
- R2 搜索契约：sn/品牌/型号包含匹配、空白不筛选、跨租户不泄漏 — PASS (docs/evidence/3204/R2-search.txt)
- R3 筛选不改变读价（相对不变量，不写死价格） — PASS (docs/evidence/3204/R3-pricing-invariance.txt)
- R4 报价接口按档位分段（复用既有一致性口径） — PASS (docs/evidence/3204/R4-quote-tiers.txt)
- R5 展示源 = 实收：报价合计与下单 amount 逐值相等 + 天数对齐 — PASS (docs/evidence/3204/R5-quote-matches-charge.txt)
- R6 PC 确认框接线：唯一报价调用点、无本地公式、失败阻塞提交、提交 rent_days — PASS (docs/evidence/3204/R6-pc-wiring.txt)
- R7 API 文档：参数表 + 检索字段 + 错误码 + 报价来源交叉引用 — PASS (docs/evidence/3204/R7-docs-api.txt)
- R8 UI 规格：确认框金额来自后端、合计=租金+押金、失败不回落 — PASS (docs/evidence/3204/R8-docs-ui.txt)
- R9 改动前端文件 lint 零 error + PC 生产构建通过 — PASS (docs/evidence/3204/R9-lint-build.txt)
- R10 pre-ready 门禁（静态 + 证据 + P5 门径） — PASS (docs/evidence/3204/pre-ready-3204.json)
- total: 10/10 rows PASS

### Provenance

- build: 1.0.387207350538
- commit: 3872073505386d3225e39a729df875b36152766a
- dirty: false
- plan_sha256: 9ef3acc5d683cd9b83e5447bf3c2a7795cdfdc38e7d89520ac51580c994b40b5
- head: 3872073505386d3225e39a729df875b36152766a

### Conclusion

- 参数契约按 D1（后端对齐前端）落地：`level_id` 生效、`level` 兼容、非法值 400/40002 fail-closed；`search` 命中 `sn` + 品牌/型号动态属性，OR 整组加括号，跨租户负例为 0。
- PC 详情「确认租赁」不再是本地公式：金额唯一来源 `POST /api/rental/calculate`，合计 = 租金 + 押金，失败/加载中阻塞提交；下单提交 `rent_days`（服务端 `end = start + N − 1`），实现「弹窗 N 天 = 实收 N 天」。
- 读价口径未触碰（R3 只断言筛选不改变取值），#3202 的 `daily_rent` 语义保持不变。
- 风险：PC 无组件测试运行器（D6），R6 为源码接线断言 + 两条注入负例；真实浏览器点击（打开 `/instruments/:id`、切 3/7/15/30 天、确认下单）归部署侧发布后冒烟（D9）。
- 未决项：`discount_percent` 恒 0 的契约修正、`site_id`/`category_id` 非法 UUID 的统一校验，均按计划 Out of Scope 另立。

### 契约三向核对

| 方向 | 计划 / 合同 | 文档 | 实现 |
|---|---|---|---|
| Plan ↔ API | `GET /api/user/instruments` 新增 `level_id`（保留 `level`）与 `search`；非法 `level_id` → 400/40002 | `docs/spec/api/api.md` §6.0 参数表 + 错误码表 | `backend/handlers/user_rental.go::ListInstruments`（`uuid.Parse` fail-closed + `instrument_properties` EXISTS 子查询） |
| API ↔ PC 前端 | 确认框金额来自 `POST /api/rental/calculate`（§8.12），分字段 `formatCents`，合计 = `total_rent + deposit` | `docs/spec/ui/ui.md` §3.32；`docs/spec/api/api.md` §6.0「响应金额口径」 | `frontend-pc/src/pages/InstrumentDetailUser.jsx`（唯一调用点、`data-testid` 两容器、失败禁用提交、提交 `rent_days`） |
| 下单链路 | `rent_days` 提交 → 服务端 `end_date = start + (N − 1)`（#1762） | §6.0「下单天数口径（#1762）」 | R5 用例：`POST /api/user/orders` 实收天数 = 30 且 `cash_paid` = 报价合计（3550 元） |

- 端点来源：`GET /api/user/instruments`（`backend/main.go:725`）、`POST /api/rental/calculate`（`backend/main.go:756`）、`POST /api/user/orders`（`backend/main.go:741`）。
- 响应契约：`tiers[].subtotal` / `total_rent` / `deposit` / `cash_to_pay` 为分，`effective_rate` 为元/天（§8.12）；`cash_to_pay = total_rent + deposit + shipping_fee` 由 R4 断言。
