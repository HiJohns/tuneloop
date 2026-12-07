## Work Summary

### Build & Gate

- evidence: `docs/evidence/3084/evidence.json`
- build: 1.0.70300e905820
- commit: 70300e905820fcc563ac6e46f7bfc267eeb35936
- dirty: false
- gate: PASS (pre-ready-3084.json @ 20261206-160748)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3084/R1-render-notice.txt |
| R2 | PASS | docs/evidence/3084/R2-weapp-artifact.txt |
| R3 | PASS | docs/evidence/3084/R3-docs.txt |
| R4 | PASS | docs/evidence/3084/R4-regression.txt |
| R5 | PASS | docs/evidence/3084/R5-eslint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 支付页保留 `lineHeight:'18px'` 或 `#ef4444` → `PAY_LINE_20` / `PAY_COLOR_BRAND` 失配且 `OLD_RED_SITES` 大于 0；归还页保留旧 class（未设字号）→ `RETURN_FONT_13` / `RETURN_LINE_20` / `RETURN_COLOR_BRAND` 失配；归还页照搬 `marginTop: 8` → `RETURN_GAP_ZERO` 变 0；只改支付页不动归还页 → `RETURN_NOTICE_SITES` 变 0 或 `SHARED_BASE_SAME` 变 0；两个押金分支只渲染其一 → `PAY_BRANCH_DISTINCT` 变 0；页面内复制 `#C21838` 字面量 → `NO_LOCAL_BASE` 大于 0；判定函数不可证伪 → `NAIVE_SELFTEST_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0; observed: 红绿实证（真实执行）：把 `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 与 `frontend-mobile/src/pages/ReturnConfirm.jsx` 临时还原为修前形态（支付页内联 `lineHeight:'18px'` + `#ef4444`；归还页 `className="block text-red-500 font-medium leading-relaxed"`），同一测试文件退出 1 —— 断言在「支付页提示行高必须为 '20px'」处判红，`PAY_*` token 全部未写出（runner `log_token` 回落 0，`contract-tokens.sh --verify` 相应 `MISSING`），`VITEST_EXIT=1`；还原修复版后 18 个 token 全部回到期望值（本地复核日志未入库，不作证据提交）。
- R2: PASS; negative: `npm run build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；共享常量未进产物（被平台分支裁掉）→ `PRODUCT_NOTICE_BASE` 变 0；探针退化为单关键字 grep（窗口恒真）→ `PROBE_SELFTEST` 变 0；归还页仍保留 `block text-red-500 font-medium leading-relaxed` → `RETURN_OLD_CLASS_SIG` 大于 0；新增原生交互/媒体标签（`div`/`span` 等）→ `NATIVE_HTML_TAGS` 大于 0；新增禁区类（`text-[13px]` / `space-y-3` / `hover:` / `bg-zinc-50/80` 等）→ `FORBIDDEN_CLASS_ADDED` 大于 0; observed: 红绿实证（真实执行）：以修前两处源码重建 weapp 产物后，`RETURN_OLD_CLASS_SIG` 从 0 变为 1（旧 `block text-red-500 font-medium leading-relaxed` 串重新出现在产物中），证明该 token 对实现敏感；`PRODUCT_NOTICE_BASE` 在该次红构建中仍为 1 —— 这与计划「工具盲区 3」一致：`frontend-mobile/src/utils/noticeStyles.mjs` 被多个页面 import，Taro/webpack 会提升到共享 chunk（本单产物中为 common.js），该 token 只证明共享 base 存活于产物、不承担「本单两个位点已被消费」的归因（后者由 R1 的 jsdom 渲染承担）；探针自证伪 `PROBE_SELFTEST=1` 保证窗口不退化为单关键字 grep（本地复核日志未入库，不作证据提交）。
- R3: PASS; negative: 未把支付页列入收敛面 → `UI_PAYMENT_SURFACE` 变 0；未说明归还页用共享 base → `UI_RETURN_SURFACE` 变 0；改写时删掉 #3081 子串（`共用` / `仅对齐` / `13px / 500 / `20px` / `#C21838`` / 协议提示五项）→ `UI_NOTICE_3081_COMPAT` 或 `UI_NOTICE_3081_SPEC` 变 0（合并后 #3081 r3 会变红，必须判红在本单）；§2.22 重新出现 `text-red-500` / `#ef4444` / 「12px 常规字重…区分」→ `UI_SECTION_NO_OLD_RED` 变 0; observed: 红绿实证（真实执行）：改写前先按同一 runner 跑旧文档（`origin/issue-3081` 基座，§2.22 仍是「归还页（未纳入 #3081）…`text-red-500`（`#ef4444`）」形态），此时 `UI_PAYMENT_SURFACE=0`、`UI_RETURN_SURFACE=1`、`UI_SECTION_NO_OLD_RED=0`、`DOCS_EXIT=1`、`RESULT: FAIL`；改写后三维度同时为 1。若在 §2.22 重新写入 `#ef4444`/`text-red-500` 或旧「12px 常规字重…区分」，`UI_SECTION_NO_OLD_RED` 立即回到 0（runner 对 §2.22 全文做三条字面量检查）。
- R4: PASS; negative: 任一用例失败 → `REGRESSION_EXIT` 非 0；改动这两份既有用例之一以适配本单 → `REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改）；删掉某个文件 → `REGRESSION_FILES` 小于 2; observed: 红绿实证（真实执行）：`REGRESSION_EXIT` 由逐文件 vitest 退出码直接决定；把任一用例改坏（例如让 `frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx` 断言 `#ef4444`）会使其退出非 0 从而 token 非 0。`REGRESSION_UNCHANGED` 用 `git diff --name-only <fix>^ <fix>` 反向校验这两份文件不在本次改动集合中，改动即归 0（审计规则不得随实现一起改）。
- R5: PASS; negative: 漏 import `NOTICE_WARNING` → `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；只 lint 部分文件 → 产物缺少对应文件路径行（断言文件计数 = 3）; observed: 红绿实证（真实执行）：首次接线时若漏掉 `import { NOTICE_WARNING }`，`eslint` 对页面文件报 `no-undef`（error）→ `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；只 lint 部分文件会使产物缺少对应 `LINT_FILE=` 行。修复版 3 个文件 0 error（2 个 `i18n/no-hardcoded-ui-string` warning 属既有基线，非 no-undef）。

### Matrix n/n

- R1 两处提示的渲染样式契约（支付页 2 个押金分支 + 归还页 1 个共享实现站点，jsdom 真实 render( 读渲染后内联 style） — PASS (docs/evidence/3084/R1-render-notice.txt)
- R2 weapp 构建产物：共享 base 签名存活、归还页旧 class 串消失、原生标签 0、新增禁区类 0 — PASS (docs/evidence/3084/R2-weapp-artifact.txt)
- R3 规格口径：三处共用同一 base，新增支付页/归还页两个收敛面；#3081 R3 子串不回归 — PASS (docs/evidence/3084/R3-docs.txt)
- R4 既有冒烟回归（2 份文件全绿且未被本单改动） — PASS (docs/evidence/3084/R4-regression.txt)
- R5 变更源文件 ESLint 无 no-undef — PASS (docs/evidence/3084/R5-eslint.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.70300e905820
- commit: 70300e905820fcc563ac6e46f7bfc267eeb35936
- dirty: false
- plan_sha256: c2799540ed4fc3bdeccdeaa943f2c52ad65b35d757643f12464f3851a6fbf161
- head: ce7ed737ef7ba21ec2f900bdf6bd60b13728c196

### Conclusion

- 结论：两处同族辅助说明文案（weapp 支付页租赁物流费提示、归还页共享实现提醒）已收敛到 `frontend-mobile/src/utils/noticeStyles.mjs` 的 `NOTICE_WARNING`（13px / 500 / `'20px'` / `#C21838`），两处文案、i18n 键、控件与跳转均未变，归还页显式 `marginTop: 0` 保留卡片 `p-4` 留白。
- 证据：R1 jsdom 真实 `render(`（支付页押金扣除 / 快递到付两分支 + 归还页站点，读渲染后内联 style）与 R2 weapp 产物探针（`#C21838` + `fontSize:13` + `lineHeight:"20px"` + `fontWeight:500` 共现窗口、归还页旧 class 串消失、原生标签 0、新增禁区类 0）互为补充；R3 守护 `docs/spec/ui/ui.md` §2.22 的 #3081 子串不回归，R4 证明既有 2 份冒烟用例未回归且未被本单改动。
- 文档：§2.22「样式」段已扩为三处收敛面（下单页 / 支付页 / 归还页）并记录历史形态不再使用。
- 风险 / 未决：真机像素观感（红字深浅、320 档折行）无法在本单机器产生，按计划 Out of Scope 未写成已完成；如需真机回执，由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3084` 生成 `waitForConfirm` 跟踪单。
- 门禁：pre-ready-check RESULT: PASS（pass=13 warn=1 fail=0 na=8；warn 为 P18 legacy bundle 无 `tooling_commit`）；全量 `go test ./...` 与 `npm run smoke` 由 Gate-Board #2450 波次承担，本地已跑 `go build ./...` 编译冒烟（exit 0）。
