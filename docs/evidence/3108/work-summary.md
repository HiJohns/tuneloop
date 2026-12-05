## Work Summary

### Build & Gate

- evidence: `docs/evidence/3108/evidence.json`
- build: 1.0.362989f1402e
- commit: 362989f1402e29346b4a8180dd4436a4520e846e
- dirty: false
- gate: PASS (pre-ready-3108.json @ 20261205-135900)
- evidence rows: 5/5 PASS

### Round 2（Round 1 审计整改）

| 审计项 | 判定 | 矩阵行 | 修复 / 证据 |
|--------|------|--------|-------------|
| Bug 1（阻断）结算快照未过滤「已租出」条目（`Cart.jsx:326` 用未过滤的 `[...selected]`）→ H5 结算页与下单 body 会带上已租出乐器 | 实现缺陷（违反 D2「快照 = 勾选意图」与 Out of Scope「#1659 语义不回退」） | R1 | 改为 `buildCheckoutSnapshot(cartItems, selItems.map(getItemId))`；`cart_sig` 仍按全量购物车计算（过期口径不变）。新增 C7：「1 件 available + 1 件已租出 + useDidShow 重选两者」→ 写入的 `selected_ids` 恰 `['inst-1']`、两端结算页只渲染 `SN-SMOKE-1` 且无 `SN-SMOKE-9`/`¥608.00`。证据：`docs/evidence/3108/R1-render-selection.txt`（`RENTED_SELECTED_IDS=1`、`RENTED_SN_ABSENT=1`，附加可视行，非合同 token） |
| Finding 2（Low）R5 的 `.mjs` 未参与项目 lint，且「只 lint 部分文件」负例不可证伪 | 不阻断（无观察到错误） | R5 | 不改验收口径（未擅自扩面改 `frontend-mobile/eslint.config.mjs`）；已在 R5 的 `negative_result` 与下方「Conclusion / 未决」显式登记，扩面需另立 Issue |
| Finding 3（Low）C6「自证伪」是同义反复 | 不阻断 | R1 | 保留 C6（合同 token `LEGACY_NAIVE_ROWS=2` 不变），但 C7 现在提供了真正的页面级负例（写入侧 + 两端渲染），且 Red 实证显示 C7 在缺陷版必红 |

红绿（真实执行）：把 `Cart.jsx` 写回未过滤的 `[...selected]` 后，C7 FAIL —`AssertionError: expected [ …(2) ] to have a length of 1 but got 2`（`Tests 1 failed | 6 passed`）；改回过滤版后 `Tests 7 passed (7)`。红日志留 `tmp/red-3108-r1-r2.log`（本地复核物，不作证据提交）。

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3108/R1-render-selection.txt |
| R2 | PASS | docs/evidence/3108/R2-weapp-artifact.txt |
| R3 | PASS | docs/evidence/3108/R3-docs.txt |
| R4 | PASS | docs/evidence/3108/R4-cart-checkout-regression.txt |
| R5 | PASS | docs/evidence/3108/R5-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 回退到修前 weapp 取数（整购物车）→ WEAPP_ROWS 变 2 且 EXCLUDED_SN_ABSENT 变 0、TOTAL_SELECTED_ONLY 变 0；H5 不回填当前购物车行 → 改快照内 rent_qty 后金额不随之变化，TOTAL_SELECTED_ONLY 变 0；把过期快照当有效 → STALE_FALLBACK_ROWS 变 1；把无快照当空车 → NO_SNAPSHOT_ROWS 变 0；resolveCheckoutItems 退化为「恒返回全量」→ WEAPP_ROWS 变 2 且 LEGACY_NAIVE_ROWS 与 WEAPP_ROWS 相等（自证伪失效）；快照写入未过滤已租出条目 → C7 FAIL（RENTED_SELECTED_IDS=2、RENTED_SN_ABSENT=0）；vitest 失败 → VITEST_EXIT 非 0; observed: 红绿实证（真实执行）：把 3 个触点回退到 fix^ 形态（git checkout HEAD^ -- frontend-mobile/src/pages/{Cart,Checkout}.jsx frontend-mobile/src/pages-weapp/Checkout.jsx，即 weapp 读整购物车、Cart 只写 {items}）后重跑 bash scripts/verify-3108.sh r1，实测变为 SNAPSHOT_ITEMS=0、WEAPP_ROWS=0、EXCLUDED_SN_ABSENT=0、TOTAL_SELECTED_ONLY=0、STALE_FALLBACK_ROWS=0、VITEST_EXIT=1（Tests 3 failed | 3 passed）；Round 1 审计 Bug 1 的红绿：把 Cart.jsx 写回未过滤的 [...selected] 后 C7 FAIL（selected_ids 长度 2），修复版 7/7 通过。
- R2: PASS; negative: build:weapp 失败 → WEAPP_BUILD_EXIT 非 0；resolver 未进产物（例如 import 被裁）→ PRODUCT_RESOLVER 变 0；探针退化为单关键字整文件 grep（恒真）→ PROBE_SELFTEST 变 0；新增原生交互/媒体标签 → NATIVE_HTML_TAGS 大于 0；新增禁区类（space-y-* / w-1/2 / text-[..] / hover: / bg-zinc-50/80）→ FORBIDDEN_CLASS_ADDED 大于 0; observed: 探针自证伪在本 artifact 内实测：同一 signature_window 对「只有 cart_sig」「只有 selected_ids」「两者相距 > 2×240 字符」三个负样本全部不命中，仅对同窗口共现的正样本命中（PROBE_SELFTEST=1），因此 PRODUCT_RESOLVER=1 不是单关键字整文件 grep 的恒真结果；resolver 若被裁掉（import 丢失或被平台分支排除）则产物内不再有 selected_ids + cart_sig 同窗口共现 → PRODUCT_RESOLVER 变 0。（本行未在红树上重建产物：npm run build:weapp 属重命令，红样本由同一探针的自证伪与 R1 的红树共同覆盖。）
- R3: PASS; negative: docs/spec/ui/ui.md §2.7 未写结算取数契约 → UI_SELECTION_SPEC 变 0；docs/cases/cart.md 未写「批量结算取数」节 → CASE_SELECTION_SPEC 变 0；docs/cases/cases.md 两处未补「结算页只包含勾选项」→ DOCS_CASE_CATALOG 变 0; observed: 红绿实证（真实执行）：把 docs/spec/ui/ui.md §2.7 的「结算页只包含勾选项」改写为其它措辞后重跑 bash scripts/verify-3108.sh r3，实测 UI_SELECTION_SPEC=0、DOCS_EXIT=1（其余 5 个标记仍在，证明该判据针对的是这一条口径而不是整节存在性）；还原后回到 6/6、DOCS_EXIT=0。
- R4: PASS; negative: 任一用例失败 → CART_CHECKOUT_REGRESSION_EXIT 非 0；改动这 9 个既有用例之一以适配本单 → CART_CHECKOUT_REGRESSION_UNCHANGED 变 0（验收规则不得随实现一起改）；删掉某个用例文件 → CART_CHECKOUT_REGRESSION_FILES 小于 9; observed: CART_CHECKOUT_REGRESSION_EXIT 直接取 vitest 退出码（任一用例失败即非 0）；CART_CHECKOUT_REGRESSION_UNCHANGED 由 git diff --name-only <fix>^ <fix> 与 9 个文件逐一比对；本 artifact 实测 CART_CHECKOUT_REGRESSION_UNCHANGED=1 且本轮 fix commit 的改动集合仅有 3 个文件（src/pages/Cart.jsx / scripts/page-smoke/checkout-selection-3108.test.jsx / scripts/verify-3108.sh），不含这 9 个既有用例。
- R5: PASS; negative: 漏 import resolveCheckoutItems / CHECKOUT_SNAPSHOT_KEY → LINT_NO_UNDEF 大于 0 且 ESLINT_EXIT 非 0；只 lint 部分文件 → 产物缺少文件路径行（按文件计数断言）; observed: 红绿实证（真实执行）：在 frontend-mobile/src/pages/Cart.jsx 末尾注入未定义标识符后重跑 bash scripts/verify-3108.sh r5，实测 ESLINT_EXIT=1、LINT_NO_UNDEF=1；还原后回到 ESLINT_EXIT=0、LINT_NO_UNDEF=0。登记（不隐藏，Round 1 Finding 2）：项目 frontend-mobile/eslint.config.mjs 的 files 配置（**/*.{js,jsx}）不含 mjs 后缀，因此 .mjs 模块的 no-undef 不由本行覆盖，且「只 lint 部分文件」负例不会被证伪；不阻断（模块零依赖、7 个用例 import 后运行通过），扩面需另立 Issue。

### Matrix n/n

- R1 勾选→结算契约（写入 / weapp 渲染 / H5 渲染 / 过期负例 / 无快照兼容 / 修前规则自证伪 / 已租出排除；jsdom 真实 render( + fireEvent） — PASS (docs/evidence/3108/R1-render-selection.txt)
- R2 weapp 构建产物：唯一判定进了产物、原生标签 0、新增禁区类 0 — PASS (docs/evidence/3108/R2-weapp-artifact.txt)
- R3 规格口径：结算页只含勾选项 + 快照语义（selected_ids / cart_sig / 过期回退 / 成功后清理）+ 无快照兼容 — PASS (docs/evidence/3108/R3-docs.txt)
- R4 既有 cart/checkout 渲染用例回归（9 个文件全绿且未被本单改动） — PASS (docs/evidence/3108/R4-cart-checkout-regression.txt)
- R5 变更文件 ESLint 无 no-undef — PASS (docs/evidence/3108/R5-eslint.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.362989f1402e
- commit: 362989f1402e29346b4a8180dd4436a4520e846e
- dirty: false
- plan_sha256: fc4c3f16405661fc0f17619c622ef6d95e332d50066b359a55e6a591dba6541f
- head: 362989f1402e29346b4a8180dd4436a4520e846e

### Conclusion

- 结论：weapp 取数分叉已消除 —— 两端 BatchCheckout 都只取勾选项，判定唯一源为 frontend-mobile/src/utils/checkoutSelection.mjs（勾选意图 + 全量指纹，过期整体退回全量，无快照退回全量）；Round 1 审计 Bug 1（快照未过滤已租出条目）已修复并补 C7 页面级负例；R1–R5 全 PASS，evidence.json 5/5 PASS。
- 风险：R2 证明的是「唯一判定真的进了 weapp 产物」（cart_sig + selected_ids 同窗口共现）；真机行为仍需 Owner 在预生产体验版复核「勾选 1 件 → 结算页 1 件」「含已租出件时结算页不含它」，本单机器无法产生真机证据（按计划 Out of Scope，PASS 时走 ops-followup）。
- 未决：项目 frontend-mobile/eslint.config.mjs 的 files 只覆盖 js/jsx，mjs 模块的 no-undef 不在 R5 覆盖范围（Round 1 Finding 2，Low）；扩面需另立 Issue，本单未擅自扩面。
- 未决：C6 自证伪是同义反复（Round 1 Finding 3，Low）；本轮补入的 C7 是页面级（写入 + 两端渲染）负例，C6 保留以维持合同 token `LEGACY_NAIVE_ROWS=2` 不变。
- checks：WARN:CHECK_UNKNOWN_TAG scope:mobile；WARN:CHECK_CAP dropped=fn-contract-check/api-path-check/frontend-ui-interaction-check/i18n-scan/presentation-contract/render-smoke-check/rich-content-check/ux-walkthrough；SKIP:CHECK_NOT_SELECTED 不适用说明 —— selector 返回的 frontend-diag / diag-feasibility 已读取，但本单无 Console 报错、不新增诊断日志，按计划 §1 登记为不适用。
