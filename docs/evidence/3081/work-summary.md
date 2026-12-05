## Work Summary

### Build & Gate

- evidence: `docs/evidence/3081/evidence.json`
- build: 1.0.a23c3f954967
- commit: a23c3f954967640b5592c062a6dc5a733a4efdaa
- dirty: false
- gate: PASS (pre-ready-3081.json @ 20261205-040415；pass=14 warn=1 fail=0 na=6)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3081/R1-render-notice.txt |
| R2 | PASS | docs/evidence/3081/R2-weapp-artifact.txt |
| R3 | PASS | docs/evidence/3081/R3-docs.txt |
| R4 | PASS | docs/evidence/3081/R4-checkout-regression.txt |
| R5 | PASS | docs/evidence/3081/R5-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 回退到修前形态（12px / `#a1a1aa` / 1.625）→ `LEGAL_FONT_13`、`LEGAL_LINE_20`、`LEGAL_COLOR_BRAND` 失配且 `OLD_GRAY_SITES` 大于 0；物流费保留 `#ef4444` → `WARN_COLOR_BRAND` 失配且 `OLD_RED_SITES` 大于 0；把 weapp 外层 `marginBottom` 留着 → `LEGAL_GAP_ONCE` 变 0；只给协议提示改色、物流费不动 → `SHARED_BASE_SAME` 变 0；把对齐统一掉 → `LEGAL_ALIGN_CENTER` 或 `WARN_ALIGN_LEFT` 失配；判定函数不可证伪（修前形态也判绿）→ `NAIVE_SELFTEST_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0; observed: 红绿实证（真实执行）：把 `frontend-mobile/src/pages/Checkout.jsx` 与 `frontend-mobile/src/pages-weapp/Checkout.jsx` 临时还原为修前形态（`git show HEAD^:<file>`）后，同一 runner 产物变为 `LEGAL_SITES=0`、`WARN_SITES=0`、`LEGAL_FONT_13=0`、`LEGAL_LINE_20=0`、`LEGAL_COLOR_BRAND=0`、`LEGAL_ALIGN_CENTER=0`、`WARN_FONT_13=0`、`WARN_LINE_20=0`、`WARN_COLOR_BRAND=0`、`WARN_ALIGN_LEFT=0`、`BASE_WEIGHT_500=0`、`SHARED_BASE_SAME=0`、`LEGAL_GAP_ONCE=0`、`VITEST_EXIT=1`（只有 `NAIVE_SELFTEST_RED=1` 仍为 1，说明判定函数本身没有恒绿）；把该红产物喂给 `scripts/contract-tokens.sh --verify` 得 `VALUE_MISMATCH:R1:... 14 项` + `VERIFY: FAIL`（红产物与红判定日志留在 tmp/red-r1-artifact.txt / tmp/red-r1-verify.txt，属本地复核物，不作证据提交）。还原修复版后 17 个 token 全部回到期望值。
- R2: PASS; negative: build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；共享常量未进产物（例如被平台分支裁掉）→ `PRODUCT_NOTICE_BASE` 变 0；探针窗口不放宽（单关键字窗口也判绿）→ `PROBE_SELFTEST` 变 0；新增原生 `div`/`span` 等交互/媒体标签 → `NATIVE_HTML_TAGS` 大于 0；新增任意禁区类（`space-y-3` / `w-1/2` / `text-[13px]` / `hover:` / `bg-zinc-50/80` 等）→ `FORBIDDEN_CLASS_ADDED` 大于 0; observed: 红绿实证（真实执行）：用修前源码（`HEAD^` 版 `pages-weapp/Checkout.jsx` + `pages/Checkout.jsx`）重建 weapp 产物后跑同一探针，得到 `PRODUCT_NOTICE_BASE=0`（此时产物里仍有 4 个文件含 `#C21838`，但都不满足四项共现签名——证明探针不是单关键字 grep、#2735 的单关键字恒真问题没有被引入）；还原修复版重建后 `PRODUCT_NOTICE_BASE=1`。红产物日志留在 tmp/red-r2-probe.txt / tmp/red-r2-build.log（本地复核物，不作证据提交）。
- R3: PASS; negative: 未改协议提示口径（仍写 12px/`#a1a1aa`）→ `UI_NOTICE_SPEC` 变 0；未写「两处共用同一 base」→ `UI_NOTICE_SHARED` 变 0；仍保留「12px 常规字重…区分」→ `UI_NOTICE_OLD_SPLIT_REMOVED` 变 0; observed: 红绿实证（真实执行，同一 runner）：首次写入时把协议提示段与「样式」段分隔提取（只取到协议提示段），实测 `UI_NOTICE_SHARED=0` / `DOCS_EXIT=1`（对真实文档判红）；改为同时截取后续「**样式**」段后为 1。同理保留旧「12px 与 13px 区分」句子或「居中灰色纯文本」表述会让 `UI_NOTICE_OLD_SPLIT_REMOVED` 归 0（runner 显式检查这两个短语是否仍存在于文档全文）。**Round 1 Bug 1 新增负例（归还页口径）**：把 `docs/spec/ui/ui.md` 还原为修前形态（`git show d73bf241c:docs/spec/ui/ui.md`，即审计点名的「归还页 = 品牌红」形态）后同一 artifact 路径重跑 → `RETURN_PAGE_RED=0` / `RETURN_PAGE_BRAND=1` / `UI_NOTICE_RETURN_SEPARATED=0` / `DOCS_EXIT=1`、`RESULT: FAIL`、对账 `VALUE_MISMATCH:R3:DOCS_EXIT expected=0 actual=1`；换回主语分离的文档后 `RETURN_PAGE_RED=1` / `RETURN_PAGE_BRAND=0` / `UI_NOTICE_RETURN_SEPARATED=1` / `DOCS_EXIT=0` / `RESULT: PASS`（红产物留在 tmp/red-r3-return.txt，本地复核物不入库）。
- R4: PASS; negative: 任一用例失败 → `CHECKOUT_REGRESSION_EXIT` 非 0；改动这 5 个既有用例之一以适配本单 → `CHECKOUT_REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改）；删掉某个用例文件 → `CHECKOUT_REGRESSION_FILES` 小于 5; observed: 任一用例失败 → `CHECKOUT_REGRESSION_EXIT` 非 0（runner 直接透传 vitest 退出码并打印 tail）；改动这 5 个既有用例之一以适配本单 → `CHECKOUT_REGRESSION_UNCHANGED` 变 0（runner 用 fix commit 的改动集合逐文件 `grep -Fxq`）；删掉某个用例文件 → `CHECKOUT_REGRESSION_FILES` 小于 5。本单 fix commit 的改动集合里不含这 5 个文件（见 `git show --stat a23c3f954`；Round 1 的 `d73bf241c` 同样不含）。
- R5: PASS; negative: 引入未定义变量（如漏 import `NOTICE_LEGAL`）→ `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；只 lint 一个文件 → 产物缺少 4 个文件路径行（断言文件计数）; observed: 引入未定义变量（例如漏 `import { NOTICE_LEGAL }` 而在 JSX 里直接用）→ `no-undef` 为 error，`LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0（项目配置 `"no-undef": "error"`）；只 lint 一个文件 → 产物缺少 4 个 `LINT_FILE=` 路径行。

### Matrix n/n

- R1 提示样式契约（4 个协议站点 + 6 个物流费站点，jsdom 真实 render(，读渲染后内联 style） — PASS (docs/evidence/3081/R1-render-notice.txt)
- R2 weapp 构建产物：共享常量签名存活、原生标签 0、新增禁区类 0 — PASS (docs/evidence/3081/R2-weapp-artifact.txt)
- R3 规格口径：协议提示与物流费提示共用同一 base，仅对齐/外边距不同；旧「12px 与 13px 区分」口径消失（口径范围=下单页；归还页与本单无关，文档已按其实现写成 text-red-500/#ef4444） — PASS (docs/evidence/3081/R3-docs.txt)
- R4 既有 checkout 冒烟回归（5 个文件全绿且未被本单改动） — PASS (docs/evidence/3081/R4-checkout-regression.txt)
- R5 变更文件 ESLint 无 no-undef — PASS (docs/evidence/3081/R5-eslint.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.a23c3f954967
- commit: a23c3f954967640b5592c062a6dc5a733a4efdaa
- dirty: false
- plan_sha256: 3559c29a0e2096190541bef098550c1a08ff37aa192a7e93d941e8c4ccfaf35f
- head: a23c3f954967640b5592c062a6dc5a733a4efdaa
- head_note: Round 2 起 `head` 指向证据生成时真实存在的 commit（Round 1 的 `44bde098…` 是不存在的对象，见审计 Bug 3）
### Conclusion

- 协议提示与物流费提示改为共用 `frontend-mobile/src/utils/noticeStyles.mjs` 的同一 base（13px / 500 / `20px` / `#C21838`），仅保留「居中 vs 左对齐」「下 8px vs 上 8px」的语义差异；H5 物流费提示继承 16px 的漂移随之消除。
- weapp 协议提示的外边距归属收敛到 Text 自身（外层 View 只留左右 padding），避免 8+8=16px 与 H5 分叉。
- 风险：jsdom 不做布局，折行行数（尤其 320 宽下物流费提示 +1 行）与真机观感不在本单证据内；底栏留白 176px 已覆盖 +20px 增量（Decision Lock D7）。
- 未决项：无（全量 `go test ./...` / 全量 `npm run smoke` 由 Gate-Board #2450 承担）。
- Round 1 返工收口：Bug 1（`docs/spec/ui/ui.md` 把归还页写成品牌红）→ 主语分离 + R3 负例断言；Bug 2（同族 `#ef4444` 残留只在口头「另立 Issue」）→ 已建 Follow-up **#3084** 并在本单回链；Bug 3（`docs/evidence/3081/work-summary.md` 的 `head` 指向不存在 commit）→ 改为真实 fix commit。
