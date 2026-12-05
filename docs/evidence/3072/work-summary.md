## Work Summary

### Build & Gate

- evidence: `docs/evidence/3072/evidence.json`
- build: 1.0.f82576ca8246
- commit: f82576ca82462e4eff7ff715b0d5a7841bd9a4d1
- dirty: false
- gate: not recorded (docs/evidence/3072/pre-ready-3072.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3072/R1-hint-helper.txt |
| R2 | PASS | docs/evidence/3072/R2-render-pending.txt |
| R3 | PASS | docs/evidence/3072/R3-render-settled.txt |
| R4 | PASS | docs/evidence/3072/R4-docs.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 判定退回「只看 payment_deadline」，approved 被判可显示时 `HINT_HIDE_OK` 变 0；漏掉 `requires_assessment=false` 分支时 `HINT_HIDE_OK` 变 0；fixture 被删/跳过时 `HINT_FIXTURES` 小于 10；`node --test` 失败时 `HINT_NODE_EXIT` 非 0; observed: 红绿实证（真实执行）：把 `shouldShowPaymentDeadlineHint` 临时改为修前条件 `Boolean(paymentDeadline)` 后重跑同一 runner → 表驱动用例失败（`# fail 1`），`HINT_HIDE_OK=0`、`HINT_OLD_CONDITION_RED=0`（approved fixture 被判为可显示）；还原修复版后两 token 回到 1。
- R2: PASS; negative: 把提示条整体删掉（pending 也不再提示）时 `HINT_PENDING_BANNER` 变 0；提示条改用原生 `div` 时 `HINT_PAGE_RAW_HTML_TAGS` 变 1；vitest 用例失败时 `HINT_RENDER_PENDING_EXIT` 非 0; observed: 红绿实证（真实执行）：把提示条整块从 `frontend-mobile/src/pages/CreditAssessment.jsx` 临时删除后重跑 pending 用例 → 页面无「超时订单将自动取消」，`HINT_PENDING_BANNER=0` / `HINT_PENDING_CANCEL_TEXT=0` 且用例失败（1 failed）；还原后两 token 为 1——证明 pending 正向断言有鉴别力（不是恒真）。
- R3: PASS; negative: 沿用修前条件 `credit?.payment_deadline &&` 时 approved 仍显示倒计时，`HINT_APPROVED_BANNER` 变 1；把「返回继续支付」一并隐藏时 `HINT_APPROVED_PAY_CTA` 变 0；rejected/expired 仍提示时对应 token 变 1；vitest 失败时 `HINT_RENDER_SETTLED_EXIT` 非 0; observed: 红绿实证（真实执行）：把同一页面条件临时还原为修前的 `{credit?.payment_deadline && (` 后重跑 settled 用例 → 4 个 settled 用例全部失败，`HINT_APPROVED_BANNER=1`、`HINT_APPROVED_CANCEL_TEXT=1`（即本单主缺陷可复现）；同一趟 pending 用例仍绿（`HINT_PENDING_BANNER=1`），证明红样例只针对已结算态；还原修复版后 approved/rejected/expired/no-assessment 四个 banner token 全为 0、`HINT_APPROVED_PAY_CTA=1`。
- R4: PASS; negative: `docs/spec/ui/ui.md` 未写可见性条件时 `DOC_UI_HINT_CONDITION` 变 0；`docs/spec/ui/ui.md` 未写终态禁止时 `DOC_UI_HINT_NEGATIVE` 变 0；`docs/cases/lease.md` 仍无条件要求显示截止时间时 `DOC_CASES_HINT_STATE` 变 0; observed: 红绿实证（真实执行 + 基线可复现）：本次实现中 `docs/spec/ui/ui.md` 条目最初为多行且标题被加粗号拆开，runner 实测 `DOC_UI_HINT_CONDITION=0`、`DOC_UI_HINT_NEGATIVE=0`（条件/负向口径未在同一行成立）→ 改写为单行条目后为 1；`git show origin/develop:docs/cases/lease.md` 中「不再显示该倒计时」与 `#3072` 命中数均为 0（基线口径无条件要求显示截止时间），故修前 `DOC_CASES_HINT_STATE` 为 0，修后为 1。

### Matrix n/n

- R1 支付截止提示可见性的唯一判定（10 条 fixture：3 显示 / 7 隐藏） — PASS (docs/evidence/3072/R1-hint-helper.txt)
- R2 pending 时截止提示仍显示（正向不回归），且提示条只用 Taro 组件（无原生 HTML 标签） — PASS (docs/evidence/3072/R2-render-pending.txt)
- R3 approved / rejected / expired / requires_assessment=false 一律不显示倒计时（Issue 负例），approved 仍保留「返回继续支付」出口 — PASS (docs/evidence/3072/R3-render-settled.txt)
- R4 规格与用例口径：提示仅在仍需评测时显示，终态不得出现倒计时 — PASS (docs/evidence/3072/R4-docs.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.f82576ca8246
- commit: f82576ca82462e4eff7ff715b0d5a7841bd9a4d1
- dirty: false
- plan_sha256: 815b9b93b5eba207903bffba9b76688563b1555c2ec7a8dfdec9d6932670dfee
- head: f82576ca82462e4eff7ff715b0d5a7841bd9a4d1

### Conclusion

- 结论：#3072 的修法是**单一判定**——可见性收敛为 `frontend-mobile/src/utils/creditFlow.mjs` 的 `shouldShowPaymentDeadlineHint`，页面只消费布尔值 `showDeadlineHint`，提示条 JSX 与文案逐字未改；`approved` / `rejected` / `expired` / `requires_assessment=false` 四种已结算态不再出现「超时订单将自动取消」，`approved` 仍保留「评测通过」状态行 +「返回继续支付」出口。
- 证据：R1 纯函数 10 fixture（3 显示 / 7 隐藏 + 未知状态 fail-closed）；R2/R3 jsdom 真实 `render(` 页面（pending 正向 + 四态负向，`payment_deadline` 均非空以保证鉴别力）；R4 规格/用例口径。红绿实证见 `### G0 Golden Acceptance` 的 observed 段（修前条件 → `HINT_APPROVED_BANNER=1` 且 4 个 settled 用例失败；删除提示条 → `HINT_PENDING_BANNER=0`；判定回退旧条件 → `HINT_HIDE_OK=0`）。
- 文档：`docs/spec/ui/ui.md` §8.3 新增「支付截止提示的可见性（#3072）」、`docs/cases/lease.md` 由「必须显示」翻转为「仍需评测时显示」（Core Update，与代码同一提交）。
- 风险 / 未决：`payment_deadline` 支付成功后不清空仍是后端既有语义（本单只改前端可见性，清空属数据语义变更，按计划 Out of Scope 另立 Issue）；weapp 产物构建与全量 `npm run smoke` / `go test ./...` 由 Gate-Board #2450 波次承担（Decision Lock D6）。
- checks（selector 输出登记）：`WARN:CHECK_UNKNOWN_TAG enhancement / code:frontend / code:cross-platform`（GitHub 默认分类标签，不映射检查模块）；`WARN:CHECK_CAP` 丢弃的可选模块：design-doc-coverage / api-path-check / contract-check / external-api-check / frontend-diag / import-removal / reachability / silent-error-check / test-and-audit-card / diag-feasibility / fn-contract-check / e2e-replay-assertion / replay-equivalence / migration-audit / frontend-ui-interaction-check / i18n-scan / presentation-contract / render-smoke-check / rich-content-check / ux-walkthrough / multi-node-collaboration；实际读取：light-heavy / verification-matrix / plan-completeness / core-doc-check / core-update-audit。
