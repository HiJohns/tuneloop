# Work Summary — #3065

自动核身被微信平台拦截：失败原因不再伪装成「取消」，并给出人工通道兜底。

## 修改内容

1. **失败分类单一出口（B1）**：新增 frontend-mobile/src/utils/eidJumpFailure.js —— `classifyEidJumpFailure` / `eidJumpFailReason` / `EID_JUMP_TOAST`；分类顺序固定（空 errMsg → failed；平台标记 → blocked；含 cancel → cancel；其余 → failed），用户文案不含 errMsg 原文 / appid（D5）。
2. **页面失败分流 + 人工兜底（B2）**（frontend-mobile/src/pages/FaceVerify.jsx）：
   - 核身跳转失败回调改为接收 fail 对象并按分类分流：取消仍提示「已取消核身」（逐字不变，D4）；平台限制 / 其他失败 → 失败卡片 + 「改走人工通道」；
   - 自动通道分支改为 autoAvailable 且未切换人工通道（默认仍仅自动通道，D3）；点击 CTA 后进入既有手动采集通道（相机 → POST /api/user/face-capture）；
   - 手动采集态补两条出口锚点 face-verify-exit-back / face-verify-exit-profile（见「计划偏差说明」）；
   - 统一出口组件在两个分支都保留（自动分支卡片插在它之前，不吞出口）。
3. **规格与用例（B3/B4）**：docs/spec/ui/ui.md 第 2.6.2a 节追加「自动通道失败兜底（#3065）」段（失败分流 + 人工通道 + 两条出口 + 默认口径不变 + 逐字文案）；docs/cases/id-photos.md 自动核身段补「失败分支」。
4. **测试与证据 runner（B5）**：R1 表驱动 7 条 fixture；R2/R3 jsdom 真实渲染用例 + startEid 桩接注入失败（正向 + 取消 + 未知失败反向）；scripts/verify-3065.sh（r1–r5，source 仓库内 scripts/verify-lib.sh，重命令经主机锁包装器）。

## 涉及文件

- frontend-mobile/src/utils/eidJumpFailure.js（新增）
- frontend-mobile/src/pages/FaceVerify.jsx
- frontend-mobile/scripts/page-smoke/eid-jump-failure-classify-3065.test.jsx（新增）
- frontend-mobile/scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx（新增）
- scripts/verify-3065.sh（新增）
- docs/spec/ui/ui.md、docs/cases/id-photos.md
- docs/evidence/3065/plan.md、docs/evidence/3065/R1-classify.txt、docs/evidence/3065/R2-render-blocked.txt、docs/evidence/3065/R3-render-cancel.txt、docs/evidence/3065/R4-weapp-artifact.txt、docs/evidence/3065/R5-docs.txt、docs/evidence/3065/evidence.json、docs/evidence/3065/changed-files.txt、docs/evidence/3065/work-summary.md

## Commit

- fix commit：ff149a2e4c1d（fix(issue-3065): 自动核身跳转失败不再伪装成取消，并提供人工通道兜底）
- runner 微调：63cabbaa8448（r4 产物探针打印 wxml 后补换行，保证 token 独占一行）
- evidence commit：见分支 HEAD 的 docs(evidence): issue-3065 证据与工作总结

## 验证层级

- **本单定向**：bash scripts/verify-3065.sh r1 / r2 / r3 / r4 / r5（R1/R2/R3 为 vitest 定向用例文件；R4 为一次 `npm run build:weapp`；R5 为文档断言）。
- **ESLint**：npx eslint 对 frontend-mobile/src/pages/FaceVerify.jsx 与 frontend-mobile/src/utils/eidJumpFailure.js → 0 errors / 46 warnings（全部为文件既有 i18n 文案风格提示，本次新增文本一律经 t()，warning 数由修改前 48 降到 46）。
- **未本地跑全量**：npm run smoke 与 go test ./... 按 Decision Lock D11 由 Gate-Board #2450 波次承担；本单无后端改动。

## Remote

- origin/issue-3065 已 push（fix + runner 微调 + evidence），P13 校验通过，remote-ref sha 记录于 tmp/pre-ready-3065.json。

## 红绿实证

**R2/R3（jsdom 真实渲染，真实执行）**：把 frontend-mobile/src/pages/FaceVerify.jsx 临时还原为修前版本（base ab12be525）后重跑同一用例文件：

```
× R2 平台拦截后出现失败卡片 + 人工通道兜底 > blocked → …
  → expected false to be true  （页面停在自动表单，无失败卡片/无人工通道锚点）
× R3 … > unknown fail → 通用失败提示 + CTA 出现（不是「取消」）
FY_CANCEL_TOAST=1 / FY_CANCEL_NO_CARD=1 / FY_CANCEL_NO_CTA=1   （取消态仍通过 = 断言不是恒真）
Tests  2 failed | 1 passed (3)
```

修复版：FY_BLOCKED_CARD=1 FY_BLOCKED_REASON=1 FY_MANUAL_CTA=1 FY_MANUAL_CHANNEL=1 FY_AUTO_FORM_HIDDEN=1 FY_EXIT_KEPT=1 FY_CANCEL_TOAST=1 FY_CANCEL_NO_CARD=1 FY_CANCEL_NO_CTA=1 FY_UNKNOWN_TOAST=1 FY_UNKNOWN_CTA=1，Tests 9 passed。

**R1（分类断言鉴别力，真实执行）**：两次缺陷注入后重跑 scripts/verify-3065.sh r1 均为 CLASSIFY_BLOCKED_OK=0 —— ①BLOCKED_MARKERS 清空（平台限制一律当失败）；②分类顺序颠倒（cancel 判定提前，触发同现顺序断言失败，Tests 1 failed | 5 passed）；还原后 7 个 token 全绿。

## Accepted Plan 对照（13/13）

| 计划项 | 状态 |
|---|---|
| 第 0 节第 1 条 / B2-2：跳转失败回调读 fail 对象并分流 | PASS |
| 第 0 节第 2 条 / B2-3：失败卡片 + 改走人工通道 → 手动采集（默认仍仅自动） | PASS |
| 第 0 节第 4 条 / B1：新增纯函数单一出口（不内联第二份关键词表、不改 SDK） | PASS |
| 第 0 节第 8 条 / B3：docs/spec/ui/ui.md 核心口径更新 | PASS |
| 第 0 节第 9 条 / B4：docs/cases/id-photos.md 失败分支 | PASS |
| 第 0 节第 10 条 / B2-5：统一出口组件保留（自动分支） | PASS |
| B5-1：R1 表驱动 7 条 fixture | PASS |
| B5-2：R2/R3 jsdom 真实渲染正负向 | PASS |
| B5-3：scripts/verify-3065.sh r1–r5（source verify-lib、重命令经主机锁） | PASS |
| F1：失败文案三分类（取消逐字不变） | PASS |
| F2/F3：失败后才出现人工通道，默认仅自动 | PASS |
| F4/F5/F6/F7/F8：成功链路 / 出口 / SDK / 人工通道接口 / provider 口径零改动 | PASS |
| D10/D11：后端与接口零变更；行级只跑定向 + 一次 weapp 构建 | PASS |

## Evidence Contract（5/5 PASS）

| 行 | 产物 | 结果 |
|---|---|---|
| R1 | docs/evidence/3065/R1-classify.txt | RESULT: PASS（CLASSIFY_CASES=7 / CANCEL=1 / BLOCKED=1 / FAILED=1 / EMPTY=1 / RAW_LEAK=0 / VITEST_EXIT=0） |
| R2 | docs/evidence/3065/R2-render-blocked.txt | RESULT: PASS（BLOCKED_CARD=1 / BLOCKED_REASON=1 / MANUAL_CTA=1 / MANUAL_CHANNEL=1 / AUTO_FORM_HIDDEN=1 / EXIT_KEPT=1 / VITEST_EXIT=0） |
| R3 | docs/evidence/3065/R3-render-cancel.txt | RESULT: PASS（CANCEL_TOAST=1 / CANCEL_NO_CARD=1 / CANCEL_NO_CTA=1 / UNKNOWN_TOAST=1 / UNKNOWN_CTA=1 / VITEST_EXIT=0） |
| R4 | docs/evidence/3065/R4-weapp-artifact.txt | RESULT: PASS（BUILD_WEAPP_EXIT=0 / WXML_RAW_HTML=0 / WXML_CTA=1 / WXML_BLOCKED=1） |
| R5 | docs/evidence/3065/R5-docs.txt | RESULT: PASS（UI_AUTO_DEFAULT=1 / UI_FALLBACK=1 / UI_COPY=1 / CASES_FALLBACK=1） |

docs/evidence/3065/evidence.json：schema v1、dirty=false、commit=ff149a2e4c1d…、每行恰好一条记录且 pass=true、产物均存在。

## G0 Golden Acceptance

| 矩阵行 | artifact | assertions（可重放） | negative |
|---|---|---|---|
| R1 | docs/evidence/3065/R1-classify.txt | 7 条 fixture 逐条分类相等；三条文案不含 wx0 / navigateToMiniProgram；平台串与取消串同现 → blocked | 标记表清空或顺序颠倒 → CLASSIFY_BLOCKED_OK=0 |
| R2 | docs/evidence/3065/R2-render-blocked.txt | 卡片 + 中文原因 + CTA 文案逐字；CTA → 手动通道出现、自动表单消失；两条出口各 1 | 修前实现 → CARD / CHANNEL / HIDDEN 均取不到 1 |
| R3 | docs/evidence/3065/R3-render-cancel.txt | 取消 → toast「已取消核身」且无卡片/无 CTA/停在自动表单；未知 → 通用提示 + CTA | 修前实现 → FY_UNKNOWN_CTA=0 |
| R4 | docs/evidence/3065/R4-weapp-artifact.txt | 构建 exit 0；页面 wxml 原生标签行 0；解码产物含 CTA 与限制文案 | 查询串换成不存在的文案 → 计数 0（探针非恒真） |
| R5 | docs/evidence/3065/R5-docs.txt | 规格仍写默认「仅显示自动核身」+ 兜底段 3 标记 + 文案逐字一致；用例含失败分支 | 基线文档 → FALLBACK / CASES_FALLBACK 均为 0 |

## 矩阵 n/n（5/5 PASS）

| 变更点 | 状态 | 证据（命令/日志/截图） |
|---|---|---|
| R1 失败分类表（cancel / blocked / failed）与用户文案映射的唯一出口 | PASS | docs/evidence/3065/R1-classify.txt |
| R2 平台拦截失败后出现可操作兜底入口，点击后进入人工采集通道且自动表单收起 | PASS | docs/evidence/3065/R2-render-blocked.txt |
| R3 用户取消与未知失败不得混为一谈（取消保留原文案；未知走通用提示并同样给出兜底） | PASS | docs/evidence/3065/R3-render-cancel.txt |
| R4 weapp 产物里该页节点存在且不含原生 HTML 标签（新控件在目标端真实渲染，不只是 jsdom） | PASS | docs/evidence/3065/R4-weapp-artifact.txt |
| R5 规格口径：默认仍仅自动通道；自动通道失败后的人工兜底与按钮文案写入规格与用例 | PASS | docs/evidence/3065/R5-docs.txt |

## claim 状态标记说明

- docs/evidence/3065/claim-base.json 由 claim-base 工具在认领时写入（认领基线 ab12be5），属机器生成的 claim 状态标记（同 tmp 语义），随 evidence 提交但**不计入** changed-files 的产品改动范围；P19 用它校验 base 祖先关系。

## 证据真实性 / 持久化

- 产物首行 provenance：# build=1.0.ff149a2e4c1d # commit=ff149a2e4c1da40314d2a084fe194c41dc1a2d82 # dirty=false（dirty 为 false，生成于 fix commit 之后）。
- 末行 RESULT: PASS 由证据库统一收尾函数调用 scripts/contract-tokens.sh --verify 对账（VERIFY_HIT=28 / MISS=0 / MISMATCH=0）。
- 不同矩阵行不复用同一份证据；tmp 目录仅存放运行期日志。

## 测试保真

- R2/R3 断言的是用户可见中文文案与可点击控件（不是 data-testid 本身），并显式验证「取消态无卡片/无 CTA」与「未知失败有 CTA」，二者互为反例；
- 页面请求链路未被整体 mock：只桩接平台原语 Taro.request（保留 apiFetch → platform.request → Taro.request）与 mp_ecard_sdk 的 startEid（jsdom 无真实 wx，登记于计划第 1 节工具盲区）；toast 经 Taro.showToast 观测（weapp 默认走原生，AppDialog 未挂载）；
- console.log 仅用于失败原文留痕（D5），未进入用户可见文案。

## 计划偏差说明（请审计知悉）

计划 B2-5 假定手动采集分支「已保留统一出口组件」，但 base 上该分支并不渲染它（#3006 只覆盖 loading / verified / 无证件照 / pending_review / 能力加载 / 自动核身 / 桌面微信 7 个静态态，相机采集态使用顶部逃生入口 + 错误态「返回」）。为满足冻结的 R2 断言（两个出口锚点均在）与 docs/spec/ui/ui.md 第 2.6.2a-1 节「任何状态必须有可见出口」，在手动采集态顶部逃生行补了同名锚点的「返回」与「暂不实名认证？前往退出登录」文本（沿用该行既有样式与既有 goBack / goToProfile 处理器），未改动统一出口组件本身、相机舞台、桌面微信分支与任何业务逻辑；未新增矩阵行 / 合同行 / Files。

## 人工 / 部署侧（不在本单收口条件，D7/D9）

- 小程序后台核对调用方 wxcb44a1be70e356ed 的认证/备案/违规记录与接口权限；确认目标 e证通小程序 wx0e2cb0b052a91c92 可用（腾讯云确认）；体验版真机复验跳转是否解除拦截。
- 以上由收口时 ops-followup 脚本建 [Ops-Followup of #3065] 跟踪单（标签 waitForConfirm，无 status 标签）承接，不写入合同行；本单收口 = 失败可解释 + 人工通道可达（R1–R5）。

## Dependency Order / 验收规则

- Dependencies 为 none；未修改任何验收工具或规则（新增的是本单 runner，共享的 verify-lib 与 contract-tokens 零改动）；无 out-of-scope 用户可见缺陷延期。

## Pre-ready gate

- 命令：pre-ready-check.sh 3065 --summary-file docs/evidence/3065/work-summary.md --changed-files docs/evidence/3065/changed-files.txt --evidence-file docs/evidence/3065/evidence.json --fix-commit ff149a2e4c1da40314d2a084fe194c41dc1a2d82 --report docs/evidence/3065/pre-ready-3065.json
- 结果：RESULT: PASS（P1–P20 全 PASS/N/A；P5 由 Gate-Board #2450 波次覆盖，local scope）
- 报告：docs/evidence/3065/pre-ready-3065.json（plan_sha256 = b494befcae02cebde37604e4b1a926d561d25a33c6134197f23a32bda095c539）
- Accepted Plan 评论 id 2026-12-04T20:05:33Z；gate 期间计划未变化（无 PLAN_CHANGED_DURING_GATE）。

*Model: DeepSeek V4.1 Flash 1017*
