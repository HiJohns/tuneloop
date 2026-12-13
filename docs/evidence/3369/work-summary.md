## Work Summary

### Build & Gate

- evidence: `docs/evidence/3369/evidence.json`
- build: 1.0.fd442c42aa0e
- commit: fd442c42aa0e379b9e33fcde08bdfbd539faf077
- dirty: false
- gate: PASS (pre-ready-3369.json @ 20261214-053317)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3369/R1-h5-scroll.txt |
| R2 | PASS | docs/evidence/3369/R2-weapp-parity.txt |
| R3 | PASS | docs/evidence/3369/R3-lint-regression.txt |
| R4 | PASS | docs/evidence/3369/R4-docs.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 滚动容器缺 overflowY → H5_SCROLL_OVERFLOW_AUTO 变 0；缺 minHeight: 0 → H5_SCROLL_MIN_HEIGHT_0 与 H5_NO_MIN_HEIGHT_RED 变 0；样式写错层 → H5_DETAIL_IN_SCROLL / H5_POSTAL_IN_SCROLL 变 0；底栏移进滚动容器 → H5_BAR_OUTSIDE_SCROLL 变 0；删 pb-36 类名 → H5_PADDING_CLASS_PB36 变 0；留白不测量（写死 144）→ H5_PAD_WIRED_156 失配；绕过 computeBarClearance 用 Math.min → H5_PAD_NO_SHRINK 变 0；改名/删字段 → 对应 H5_FIELD_* 变 0；受控值不更新 → H5_DETAIL_EDITABLE / H5_POSTAL_EDITABLE 变 0；守卫恒真 → H5_NO_OVERFLOW_RED / H5_NO_MIN_HEIGHT_RED 变 0；字段守卫恒真 → H5_FIELD_GUARD_RED 变 0；vitest 失败 → VITEST_EXIT 非 0; observed: 实测红（fix commit 前、未改产品代码运行同一用例，日志 tmp/red-green-3369.log）：Tests 5 failed | 2 passed，H5_SCROLL_PRESENT=0、H5_PADDING_FLOOR_144=0、H5_PAD_WIRED_156 缺席、H5_PAD_NO_SHRINK 缺席、H5_BAR_OUTSIDE_SCROLL=0、H5_SCROLL_OVERFLOW_AUTO / H5_SCROLL_FLEX_BASIS_0 / H5_SCROLL_MIN_HEIGHT_0 / H5_PADDING_CLASS_PB36 / H5_ROOT_BOUNDED 缺席；常驻守卫 H5_NO_OVERFLOW_RED / H5_NO_MIN_HEIGHT_RED / H5_FIELD_GUARD_RED / H5_PAD_NO_SHRINK 证明断言可证伪
- R2: PASS; negative: weapp 副本渲染失败 → WEAPP_RENDER_EXIT 非 0；spacer 被删或不在末尾 → WEAPP_BATCH_SPACER 变 0；底栏被移进滚动容器 → WEAPP_BAR_OUTSIDE_SCROLL 变 0；字段缺失/改名 → 对应 WEAPP_FIELD_* 变 0；未选市就渲染「区」picker → WEAPP_DISTRICT_ABSENT_BEFORE_CITY 变 0；本单 diff 触碰 pages-weapp/Checkout.jsx → WEAPP_COPY_UNTOUCHED 变 0; observed: weapp 副本零改动由 git diff 证明（WEAPP_COPY_UNTOUCHED=1）；触线即变 0——本单实现只在 H5 副本；spacer 删掉或挪到末尾之前 → WEAPP_BATCH_SPACER 变 0；底栏移进滚动容器 → WEAPP_BAR_OUTSIDE_SCROLL 变 0；未选市就渲染「区」picker → WEAPP_DISTRICT_ABSENT_BEFORE_CITY 变 0；渲染失败 → WEAPP_RENDER_EXIT 非 0
- R3: PASS; negative: eslint 报 no-undef → ESLINT_NOUNDEF 大于 0；任一既有用例失败 → CHECKOUT_REGRESSION_EXIT 非 0；为「适配本单」改了既有用例 → CHECKOUT_REGRESSION_UNCHANGED 变 0；删用例文件 → CHECKOUT_REGRESSION_FILES 小于 7; observed: ESLINT_NOUNDEF=0（引入未定义标识符即 >0）；CHECKOUT_REGRESSION_FILES=7（删用例文件即 <7）；CHECKOUT_REGRESSION_EXIT=0（任一既有用例红即非 0）；CHECKOUT_REGRESSION_UNCHANGED=1（为「适配本单」改既有断言即变 0）
- R4: PASS; negative: ui.md 无 H5 锚点 → DOC_UI_H5_SCROLL_SPEC 变 0；未写平台成因（taro-shim / div / scrollY）→ DOC_UI_SCROLL_REASON 变 0；未写 H5 载体（容器 paddingBottom 与 weapp spacer 的差异）→ DOC_UI_H5_CARRIER 变 0；未写 H5 测量机制（offsetHeight / ResizeObserver）→ DOC_UI_H5_MEASURE 变 0；留白口径未指向 computeBarClearance 唯一判定 → DOC_UI_PAD_AUTHORITY 变 0；A28 未含 #3369 或未含 overflowY → DOC_H5WEAPP_A28_H5 变 0；A27（#3377）行被覆盖/删除 → DOC_H5WEAPP_A27_UNCHANGED 变 0；文档声称动了 weapp 副本而 diff 未改（或反之）→ DOC_WEAPP_COPY_UNTOUCHED 变 0; observed: DOC_UI_H5_SCROLL_SPEC=1（缺 H5 锚点即 0）；DOC_UI_SCROLL_REASON=1（缺 taro-shim/div/scrollY 即 0）；DOC_UI_H5_CARRIER=1（缺 paddingBottom/spacer 载体即 0）；DOC_UI_H5_MEASURE=1（缺 offsetHeight/ResizeObserver 即 0）；DOC_UI_PAD_AUTHORITY=1（未指向 computeBarClearance 唯一判定即 0）；DOC_H5WEAPP_A28_H5=1；DOC_H5WEAPP_A27_UNCHANGED=1（覆盖 A27 即 0）；开工基线第 9 条实测修前 ui.md 对「H5 批量结算滚动容器」0 命中

### Matrix n/n

- R1 H5 批量结算滚动容器契约 + 新地址表单逐字段可达可输入 + 留白测量接线 + 三条自证伪负例（jsdom 真实 render( + fireEvent + screen + DOM） — PASS (docs/evidence/3369/R1-h5-scroll.txt)
- R2 weapp 副本同交互等价（批量 spacer 在场且在滚动内容末尾、底栏在容器外、逐字段在场、未选市无「区」picker）+ 该副本零改动 — PASS (docs/evidence/3369/R2-weapp-parity.txt)
- R3 源码 ESLint（no-undef 0）+ 7 个既有/同域 checkout 渲染用例回归全绿且文件未被改动（jsdom render(） — PASS (docs/evidence/3369/R3-lint-regression.txt)
- R4 规格口径：ui.md §2.22 H5 滚动容器条款 + H5 测量分支 + A28 扩写 + A27 未被覆盖 + weapp 副本零改动（evidence_type: static） — PASS (docs/evidence/3369/R4-docs.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.fd442c42aa0e
- commit: fd442c42aa0e379b9e33fcde08bdfbd539faf077
- dirty: false
- plan_sha256: a7ccef0561aafa155b2fe7017bf5fecf9bfdc5408d30d667d5459aece928b6b1
- head: c4d92c54eeefaf343175d53f24731e3ffc5c5625

### Conclusion

- 结论：H5 批量结算滚动容器已按 B1 补 `flex:1 1 0%` + `minHeight:0` + `overflowY:auto`，底部留白改为 DOM 实测（`offsetHeight` + `ResizeObserver`）后交 `computeBarClearance` 产出并写入容器 `paddingBottom`；「详细地址 / 邮编」现为滚动容器后代且可输入（R1），weapp 副本未改动且交互等价（R2）。
- 实现注记：`useBatchBarClearance` 比计划 B3 的示例多一个 `ready` 参数（`cartItems.length > 0`）——批量页在购物车加载完成前先渲染空态、底栏尚未挂载，若只依赖 `[fallback]`，布局效应会在 `ref` 为 null 时跑完且不再重跑（与 weapp `useBottomBarClearance(selector, fallback, ready)` 同口径）；算术仍只由 `computeBarClearance` 产出，无第二份实现。
- 风险：jsdom 不做布局，R1 证明的是「可滚动所需的显式契约 + 留白接线 + 可输入行为」，像素级观感（320/375 真机或浏览器能滚到并输入）按计划 D9 走验收人力回执。
- 未决项：无；其余 H5 页面的同类容器归 Follow-up #3370，单件结算按算术核对无需动态化（D4）。

*Model: DeepSeek V4.1 Flash 1017*
