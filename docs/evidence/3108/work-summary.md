## Work Summary

### Build & Gate

- evidence: `docs/evidence/3108/evidence.json`
- build: 1.0.d9a7d8e26a33
- commit: d9a7d8e26a33a2b88b3199e40bae076d72a1e077
- dirty: false
- gate: PASS (pre-ready-3108.json @ 20261205-134305)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3108/R1-render-selection.txt |
| R2 | PASS | docs/evidence/3108/R2-weapp-artifact.txt |
| R3 | PASS | docs/evidence/3108/R3-docs.txt |
| R4 | PASS | docs/evidence/3108/R4-cart-checkout-regression.txt |
| R5 | PASS | docs/evidence/3108/R5-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 回退到修前 weapp 取数（整购物车）→ WEAPP_ROWS 变 2 且 EXCLUDED_SN_ABSENT 变 0、TOTAL_SELECTED_ONLY 变 0；H5 不回填当前购物车行 → 改快照内 rent_qty 后金额不随之变化，TOTAL_SELECTED_ONLY 变 0；把过期快照当有效 → STALE_FALLBACK_ROWS 变 1；把无快照当空车 → NO_SNAPSHOT_ROWS 变 0；resolveCheckoutItems 退化为「恒返回全量」→ WEAPP_ROWS 变 2 且 LEGACY_NAIVE_ROWS 与 WEAPP_ROWS 相等（自证伪失效）；vitest 失败 → VITEST_EXIT 非 0; observed: 红绿实证（真实执行）：把 3 个触点回退到 fix^ 形态（git checkout HEAD^ -- frontend-mobile/src/pages/{Cart,Checkout}.jsx frontend-mobile/src/pages-weapp/Checkout.jsx，即 weapp 读整购物车、Cart 只写 {items}）后重跑 bash scripts/verify-3108.sh r1，实测变为 SNAPSHOT_ITEMS=0、WEAPP_ROWS=0、EXCLUDED_SN_ABSENT=0、TOTAL_SELECTED_ONLY=0、STALE_FALLBACK_ROWS=0、VITEST_EXIT=1（Tests 3 failed | 3 passed），说明这些断言不是恒真；还原修复版后 11 个 token 全部回到期望值、6/6 用例通过。红日志留 tmp/red-3108-r1.log（本地复核物，不作证据提交）。
- R2: PASS; negative: build:weapp 失败 → WEAPP_BUILD_EXIT 非 0；resolver 未进产物（例如 import 被裁）→ PRODUCT_RESOLVER 变 0；探针退化为单关键字整文件 grep（恒真）→ PROBE_SELFTEST 变 0；新增原生交互/媒体标签 → NATIVE_HTML_TAGS 大于 0；新增禁区类（space-y-* / w-1/2 / text-[..] / hover: / bg-zinc-50/80）→ FORBIDDEN_CLASS_ADDED 大于 0; observed: 探针自证伪在本 artifact 内实测：同一 signature_window 对「只有 cart_sig」「只有 selected_ids」「两者相距 > 2×240 字符」三个负样本全部不命中，仅对同窗口共现的正样本命中（PROBE_SELFTEST=1），因此 PRODUCT_RESOLVER=1 不是单关键字整文件 grep 的恒真结果；resolver 若被裁掉（import 丢失或被平台分支排除）则产物内不再有 selected_ids + cart_sig 同窗口共现 → PRODUCT_RESOLVER 变 0。（本行未在红树上重建产物：npm run build:weapp 属重命令，红样本由同一探针的自证伪与 R1 的红树共同覆盖。）
- R3: PASS; negative: docs/spec/ui/ui.md §2.7 未写结算取数契约 → UI_SELECTION_SPEC 变 0；docs/cases/cart.md 未写「批量结算取数」节 → CASE_SELECTION_SPEC 变 0；docs/cases/cases.md 两处未补「结算页只包含勾选项」→ DOCS_CASE_CATALOG 变 0; observed: 红绿实证（真实执行）：把 docs/spec/ui/ui.md §2.7 的「结算页只包含勾选项」改写为其它措辞后重跑 bash scripts/verify-3108.sh r3，实测 UI_SELECTION_SPEC=0、DOCS_EXIT=1（其余 5 个标记仍在，证明该判据针对的是这一条口径而不是整节存在性）；还原后回到 6/6、DOCS_EXIT=0。红日志留 tmp/red-3108-r3.log（本地复核物，不作证据提交）。
- R4: PASS; negative: 任一用例失败 → CART_CHECKOUT_REGRESSION_EXIT 非 0；改动这 9 个既有用例之一以适配本单 → CART_CHECKOUT_REGRESSION_UNCHANGED 变 0（验收规则不得随实现一起改）；删掉某个用例文件 → CART_CHECKOUT_REGRESSION_FILES 小于 9; observed: CART_CHECKOUT_REGRESSION_EXIT 直接取 vitest 退出码（任一用例失败即非 0）；CART_CHECKOUT_REGRESSION_UNCHANGED 由 git diff --name-only <fix>^ <fix> 与 9 个文件逐一比对，为适配实现而改动其中任一文件即变 0；删掉用例文件则 CART_CHECKOUT_REGRESSION_FILES 小于 9。本 artifact 实测 CART_CHECKOUT_REGRESSION_UNCHANGED=1 且改动集合确实不含这 9 个文件（git diff --name-only HEAD^ HEAD 仅有本单 9 个交付文件）。
- R5: PASS; negative: 漏 import resolveCheckoutItems / CHECKOUT_SNAPSHOT_KEY → LINT_NO_UNDEF 大于 0 且 ESLINT_EXIT 非 0；只 lint 部分文件 → 产物缺少文件路径行（按文件计数断言）; observed: 红绿实证（真实执行）：在 frontend-mobile/src/pages/Cart.jsx 末尾注入未定义标识符后重跑 bash scripts/verify-3108.sh r5，实测 ESLINT_EXIT=1、LINT_NO_UNDEF=1（报错行 'missingJsxSymbol' is not defined）；还原后回到 ESLINT_EXIT=0、LINT_NO_UNDEF=0。红日志留 tmp/red-3108-r5.log（本地复核物，不作证据提交）。登记（不隐藏）：项目 frontend-mobile/eslint.config.mjs 的 files 配置（**/*.{js,jsx}）不含 mjs 后缀，因此 .mjs 模块的 no-undef 不由本行覆盖（与仓库既有 utils 目录下 mjs 模块同待遇，扩面需另立 Issue）。

### Matrix n/n

- R1 勾选→结算契约（写入 / weapp 渲染 / H5 渲染 / 过期负例 / 无快照兼容 / 修前规则自证伪；jsdom 真实 render( + fireEvent） — PASS (docs/evidence/3108/R1-render-selection.txt)
- R2 weapp 构建产物：唯一判定进了产物、原生标签 0、新增禁区类 0 — PASS (docs/evidence/3108/R2-weapp-artifact.txt)
- R3 规格口径：结算页只含勾选项 + 快照语义（selected_ids / cart_sig / 过期回退 / 成功后清理）+ 无快照兼容 — PASS (docs/evidence/3108/R3-docs.txt)
- R4 既有 cart/checkout 渲染用例回归（9 个文件全绿且未被本单改动） — PASS (docs/evidence/3108/R4-cart-checkout-regression.txt)
- R5 变更文件 ESLint 无 no-undef — PASS (docs/evidence/3108/R5-eslint.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.d9a7d8e26a33
- commit: d9a7d8e26a33a2b88b3199e40bae076d72a1e077
- dirty: false
- plan_sha256: fc4c3f16405661fc0f17619c622ef6d95e332d50066b359a55e6a591dba6541f
- head: 2f1fba9d817521940362c22f9d8373d7d538784a

### Conclusion

- 结论：weapp 取数分叉已消除 —— 两端 BatchCheckout 都只取勾选项，判定唯一源为 frontend-mobile/src/utils/checkoutSelection.mjs（勾选意图 + 全量指纹，过期整体退回全量，无快照退回全量）；R1–R5 全 PASS，gate pass=15 warn=0 fail=0。
- 风险：R2 证明的是「唯一判定真的进了 weapp 产物」（cart_sig + selected_ids 同窗口共现）；真机行为仍需 Owner 在预生产体验版复核「勾选 1 件 → 结算页 1 件」，本单机器无法产生真机证据（按计划 Out of Scope，需要时走 ops-followup）。
- 未决：项目 frontend-mobile/eslint.config.mjs 的 files 只覆盖 js/jsx，mjs 模块的 no-undef 不在 R5 覆盖范围（与仓库既有 mjs 模块同待遇）；扩面需另立 Issue，本单未擅自扩面。
- checks：WARN:CHECK_UNKNOWN_TAG scope:mobile；WARN:CHECK_CAP dropped=fn-contract-check/api-path-check/frontend-ui-interaction-check/i18n-scan/presentation-contract/render-smoke-check/rich-content-check/ux-walkthrough；SKIP:CHECK_NOT_SELECTED 不适用说明 —— selector 返回的 frontend-diag / diag-feasibility 已读取，但本单无 Console 报错、不新增诊断日志，按计划 §1 登记为不适用。
