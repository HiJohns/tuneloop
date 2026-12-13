## Work Summary

### Build & Gate

- evidence: `docs/evidence/3433/evidence.json`
- build: 1.0.d67b45331950
- commit: d67b45331950e58762e2f2fc1714f647f7798cf9
- dirty: false
- gate: not recorded (docs/evidence/3433/pre-ready-3433.json absent)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3433/R1-script-static.txt |
| R2 | PASS | docs/evidence/3433/R2-rerun-3359-r1.txt |
| R3 | PASS | docs/evidence/3433/R3-rerun-3359-r2-weapp.txt |
| R4 | PASS | docs/evidence/3433/R4-rerun-3359-r3-docs.txt |
| R5 | PASS | docs/evidence/3433/R5-rerun-3359-r4-cart.txt |
| R6 | PASS | docs/evidence/3433/R6-negative-legacy.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 把 pin 改回 git log -1 --format=%H -- "$CART_SRC" → V3359_HIST_DERIVE=1、V3359_FIX_PIN=0、STATIC_VIOLATIONS 大于 0；把 r3 改回 has '26×28' → V3359_LEGACY_SPEC_ANCHOR=1 且 STATIC_VIOLATIONS 大于 0；删掉一个 want 行 → V3359_WANT_COUNT 不等于 30；pin 指向非 3359 提交 → V3359_FIX_SUBJECT_3359=0; observed: 三种回归变体实测均判红（每种跑完立即从 tmp/ 备份恢复脚本，恢复后 git status 干净）：把 FIX_COMMIT 行改回历史反推 → STATIC_VIOLATIONS=1、V3359_HIST_DERIVE=1、RESULT: FAIL；把 r3 改回 has '26×28' → STATIC_VIOLATIONS=2、V3359_LEGACY_SPEC_ANCHOR=1、V3359_SPEC_ANCHOR_ALIGNED=0、RESULT: FAIL；删掉 want UI_CART_PARITY 行 → V3359_WANT_COUNT=29、STATIC_VIOLATIONS=1、RESULT: FAIL。
- R2: PASS; negative: 内层 3359 r1 失败 → R3359_R1_EXIT 非 0 且 R3359_VITEST_EXIT 非 0；步进器回到首行 → R3359_CART_DAYS_BELOW_COVER 变 0；× 放回封面下 → R3359_CART_REMOVE_TOP_RIGHT 变 0；尺寸不是 32 → R3359_CART_REMOVE_HIT_32 失配; observed: FIX_COMMIT=85b29616（#3373，subject 不含 (#3359)）实测：内层 3359 r1 在 pin 校验处 exit 2 → FAIL:R3359_R1_EXIT expected=0 actual=2，R3359_CART_DAYS_BELOW_COVER / R3359_CART_REMOVE_TOP_RIGHT / R3359_CART_REMOVE_HIT_32 全变 0，RESULT: FAIL。产品侧旧布局负例由内层夹具自证：R1 产物 transcript 含 CART_OLD_LAYOUT_RED=1。
- R3: PASS; negative: 内层取历史反推的 fix commit（85b29616）→ R3359_PRE_FIX_HAS_REMOVE_ANCHOR 变 1 且 R3359_R2_EXIT 非 0；build:weapp 失败 → R3359_WEAPP_BUILD_EXIT 非 0；锚点未进产物 → R3359_PRODUCT_REMOVE_ANCHOR 变 0；产物出现原生交互标签 → R3359_NATIVE_HTML_TAGS 大于 0; observed: 同一漂移提交实测：FAIL:R3359_R2_EXIT expected=0 actual=2（pin subject 校验 exit 2，未跑到 weapp 重建），R3359_PRODUCT_REMOVE_ANCHOR 变 0，RESULT: FAIL。
- R4: PASS; negative: r3 仍断言 26×28（当前规格已无此文字）→ R3359_DOCS_EXIT 非 0 且 R3359_R3_EXIT 非 0；规格删掉「封面图正下方」→ R3359_UI_CART_DAYS_UNDER_COVER 变 0；删掉确认文案声明 → R3359_UI_CART_DELETE_BEHAVIOR_KEPT 变 0; observed: 把 r3 的 has '22×28' 改回 has '26×28'（当前 docs/spec/ui/ui.md 已无该文字）实测：内层 FAIL:doc missing: 26×28、FAIL:DOCS_EXIT expected=0 actual=1，外层 FAIL:R3359_R3_EXIT expected=0 actual=1 且 R3359_DOCS_EXIT 变 0，RESULT: FAIL；恢复脚本后同一行转 PASS。
- R5: PASS; negative: 内层取历史反推的 fix commit → R3359_CART_UNCHANGED_FILES 变 7 且 R3359_R4_EXIT 非 0；任一 cart 用例失败 → R3359_CART_REGRESSION_EXIT 非 0；删掉某个用例文件 → R3359_CART_REGRESSION_FILES 小于 7; observed: 同一漂移提交实测：FAIL:R3359_R4_EXIT expected=0 actual=2，R3359_CART_UNCHANGED_FILES 与 R3359_CART_REGRESSION_FILES 变 0，RESULT: FAIL。历史切片下 7/6 这对算术红值由 R6 固定：LEGACY_UNCHANGED_FILES=7、LEGACY_R4_RED=1。
- R6: PASS; negative: 负例写成 pinned 的复制（不做 legacy 切片）→ LEGACY_FIX_COMMIT_DIFFERS=0、LEGACY_R2_RED=0、LEGACY_R4_RED=0；静态守卫退化为恒绿（不判 HIST_DERIVE）→ LEGACY_GUARD_RED=0；把 FIX_COMMIT_PIN 改成 legacy 结果 → PINNED_PRE_FIX_ANCHOR 变 1、PINNED_UNCHANGED_FILES 变 7; observed: R6 本身即红绿对照：pinned 切片 PINNED_PRE_FIX_ANCHOR=0、PINNED_UNCHANGED_FILES=6 为绿；legacy 切片 LEGACY_PRE_FIX_ANCHOR=1、LEGACY_UNCHANGED_FILES=7 使 3359 的 want PRE_FIX_HAS_REMOVE_ANCHOR 0 与 want CART_UNCHANGED_FILES 6 必红（LEGACY_R2_RED=1 / LEGACY_R4_RED=1）。把 pin 段 awk 改回历史反推副本后，同一 static_scan 报 2 条 VIOLATION（HIST_DERIVE + FIX_PIN_MISSING）→ LEGACY_GUARD_RED=1，守卫可证伪。

### Matrix n/n

- R1 静态形状守卫：3359 的 fix commit 为显式 pin、脚本内无历史反推、r3 已对齐 22×28 且不再含 26×28、want 调用数仍 30（token 集合未增减）、bash -n 通过 — PASS (docs/evidence/3433/R1-script-static.txt)
- R2 复跑 3359 r1（jsdom 真实 render( + fireEvent）：渲染证据不因 pin 改动而漂移 — PASS (docs/evidence/3433/R2-rerun-3359-r1.txt)
- R3 复跑 3359 r2（weapp 产物探针）：删除 dist-weapp 后重建，修前形态断言（PRE_FIX_HAS_REMOVE_ANCHOR）由 1 转 0 — PASS (docs/evidence/3433/R3-rerun-3359-r2-weapp.txt)
- R4 复跑 3359 r3（规格口径）：26×28 换成当前 22×28 后文档口径断言全绿 — PASS (docs/evidence/3433/R4-rerun-3359-r3-docs.txt)
- R5 复跑 3359 r4（7 个 cart 冒烟回归）：CART_UNCHANGED_FILES 由 7 转 6，回归用例仍全绿 — PASS (docs/evidence/3433/R5-rerun-3359-r4-cart.txt)
- R6 负例（红绿对照）：pinned 切片两条历史断言为绿；历史反推切片同一对断言必红；把 pin 改回反推写法后静态守卫必报违规 — PASS (docs/evidence/3433/R6-negative-legacy.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.d67b45331950
- commit: d67b45331950e58762e2f2fc1714f647f7798cf9
- dirty: false
- plan_sha256: 075c086d869c9318b75ab4281dd8854a25868ea2375c64169af0106b088f13ad
- head: d67b45331950e58762e2f2fc1714f647f7798cf9

### Conclusion

- 结论：3359 的 fix commit 改为显式 pin（`FIX_COMMIT_PIN` + subject 含 `(#3359)` 校验），r3 的规格锚点对齐当前 `22×28`；六行证据在基线 `d67b453` 上全 PASS，两个历史切片写法（`git log -1` 反推、`26×28`）均实测判红。
- 风险：#3431（`heavy()` 把产品目录当锁目录）尚未合入，复跑会在 `frontend-mobile/` 生成 host.* 与 events.jsonl 锁残留；本单收口前已清理、未入库，该缺陷属 #3431 范围，本单不重复修。
- 未决：若日后有提交同时改 `frontend-mobile/src/pages/Cart.jsx` 与恰好 1 个 cart 冒烟用例，R6 的 `LEGACY_UNCHANGED_FILES` 会退化为 6、`LEGACY_R4_RED` 变 0（fail-loud），届时按 `plan_gap` 回 Architect 重设负例。
- 说明：计划 Input Truth 第 4 条的字面 `grep -cF 'has 26×28'` 因引号写法实测为 0；按语义核对为 `grep -cF "has '26×28'"`=1 且 `grep -cF '26×28' docs/spec/ui/ui.md`=0（缺陷成立），runner 按 `has '26×28'` 判据实现。
- checks_applied（prompts/checks 下的检查模块）：light-heavy / verification-matrix / plan-completeness / frontend-diag / contract-check；`WARN:CHECK_UNKNOWN_TAG status:wip` 与 `size:M` 为流程标签、不映射检查模块，`WARN:CHECK_CAP` 丢弃项本单不读取。

*Model: DeepSeek V4.1 Flash 1017*
