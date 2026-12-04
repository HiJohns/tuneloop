# Work Summary — #3065

自动核身被微信平台拦截：失败原因不再伪装成「取消」，并给出人工通道兜底。

## 修改内容

1. **失败分类单一出口（B1）**：新增 `frontend-mobile/src/utils/eidJumpFailure.js` —— `classifyEidJumpFailure` / `eidJumpFailReason` / `EID_JUMP_TOAST`；分类顺序固定（空 errMsg → `failed`；平台标记 → `blocked`；含 `cancel` → `cancel`；其余 → `failed`），用户文案不含 `errMsg` 原文 / appid（D5）。
2. **页面失败分流 + 人工兜底（B2）**：`FaceVerify.jsx`
   - `cancelCallback(fail)` 按分类分流：取消仍提示「已取消核身」（逐字不变，D4）；平台限制 / 其他失败 → 失败卡片 + 「改走人工通道」；
   - 自动通道分支改为 `autoAvailable && !manualFallback`（默认仍仅自动通道，D3）；点击 CTA 后进入既有手动采集通道（相机 → `POST /api/user/face-capture`）；
   - 手动采集态补两条出口 `face-verify-exit-back` / `face-verify-exit-profile`（见「计划偏差说明」）；
   - `renderExitControls()` 在两个分支都保留（自动分支卡片插在它之前，不吞出口）。
3. **规格与用例（B3/B4）**：`docs/spec/ui/ui.md` §2.6.2a 追加「自动通道失败兜底（#3065）」段（失败分流 + 人工通道 + 两条出口 + 默认口径不变 + 逐字文案）；`docs/cases/id-photos.md` 自动核身段补「失败分支」。
4. **测试与证据 runner（B5）**：R1 表驱动 7 条 fixture；R2/R3 jsdom 真实 `render(` + `startEid` 桩接注入失败（正向 + 取消 + 未知失败反向）；`scripts/verify-3065.sh`（r1–r5，`source scripts/verify-lib.sh`，重命令经 `heavy-run.sh`）。

## 涉及文件

- `frontend-mobile/src/utils/eidJumpFailure.js`（新增）
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/scripts/page-smoke/eid-jump-failure-classify-3065.test.jsx`（新增）
- `frontend-mobile/scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx`（新增）
- `scripts/verify-3065.sh`（新增）
- `docs/spec/ui/ui.md`、`docs/cases/id-photos.md`
- `docs/evidence/3065/*`（plan.md 快照、R1–R5 产物、evidence.json、changed-files.txt、work-summary.md、pre-ready-3065.json、claim-base.json）

## Commit

- fix commit：`ff149a2e4c1d`（`fix(issue-3065): 自动核身跳转失败不再伪装成取消，并提供人工通道兜底`）
- runner 微调：`63cabbaa8448`（`chore(issue-3065): r4 产物探针在打印 wxml 后补换行`）
- evidence commit：见本评论发布时分支 HEAD（`docs(evidence): issue-3065 …`）

## 验证层级

- **本单定向**：`bash scripts/verify-3065.sh r1|r2|r3|r4|r5`（R1/R2/R3 = vitest 定向用例文件；R4 = 一次 `npm run build:weapp`；R5 = 文档断言）。
- **ESLint**：`npx eslint src/pages/FaceVerify.jsx src/utils/eidJumpFailure.js` → `0 errors`（46 warnings，全部为文件既有 `i18n/no-hardcoded-ui-string`，本次新增文本一律经 `t()`，warning 数较修改前 48 下降 2）。
- **未本地跑全量**：`npm run smoke` 与 `go test ./...` 按 Decision Lock D11 由 Gate-Board #2450 波次承担；本单无后端改动。

## Remote

- `origin/issue-3065` 已 push（fix + runner 微调 + evidence）；`git rev-parse origin/issue-3065` 见下方 Pre-ready 段（P13 校验）。

## 红绿实证

**R2/R3（jsdom render，真实执行）**：把 `frontend-mobile/src/pages/FaceVerify.jsx` 临时还原为修前版本（base `ab12be525`）后重跑同一用例文件：

```
× R2 平台拦截后出现失败卡片 + 人工通道兜底 > blocked → …
  → expected false to be true  （页面停在自动表单，无失败卡片/无人工通道锚点）
× R3 … > unknown fail → 通用失败提示 + CTA 出现（不是「取消」）
FY_CANCEL_TOAST=1 / FY_CANCEL_NO_CARD=1 / FY_CANCEL_NO_CTA=1   （取消态仍通过 = 断言不是恒真）
Tests  2 failed | 1 passed (3)
```

修复版：`FY_BLOCKED_CARD=1 FY_BLOCKED_REASON=1 FY_MANUAL_CTA=1 FY_MANUAL_CHANNEL=1 FY_AUTO_FORM_HIDDEN=1 FY_EXIT_KEPT=1 FY_CANCEL_TOAST=1 FY_CANCEL_NO_CARD=1 FY_CANCEL_NO_CTA=1 FY_UNKNOWN_TOAST=1 FY_UNKNOWN_CTA=1`，`Tests 9 passed`。

**R1（分类断言鉴别力，真实执行）**：两次缺陷注入后重跑 `verify-3065.sh r1` 均为 `CLASSIFY_BLOCKED_OK=0`——①`BLOCKED_MARKERS = []`（平台限制一律当失败）；②分类顺序颠倒（cancel 判定提前，触发同现顺序断言失败 `Tests 1 failed | 5 passed`）；还原后 7 token 全绿。

## Accepted Plan 对照（13/13）

| # | 计划项 | 状态 |
|---|---|---|
| §0-1/§3 B2-2 | `cancelCallback` 读 fail 对象并分流 | ✅ |
| §0-2/§3 B2-3 | 失败卡片 +「改走人工通道」→ 手动采集（默认仍仅自动） | ✅ |
| §0-4/§3 B1 | 新增纯函数单一出口（不内联第二份关键词表、不改 SDK） | ✅ |
| §0-8/§3 B3 | `docs/spec/ui/ui.md` §2.6.2a Core Update | ✅ |
| §0-9/§3 B4 | `docs/cases/id-photos.md` 失败分支 | ✅ |
| §0-10/§3 B2-5 | `renderExitControls()` 保留（自动分支） | ✅ |
| §3 B5-1 | R1 表驱动 7 条 fixture | ✅ |
| §3 B5-2 | R2/R3 jsdom `render(` 正负向 | ✅ |
| §3 B5-3 | `scripts/verify-3065.sh` r1–r5（source verify-lib / heavy-run） | ✅ |
| §2 F1 | 失败文案三分类（取消逐字不变） | ✅ |
| §2 F2/F3 | 失败后才出现人工通道，默认仅自动 | ✅ |
| §2 F4/F5/F6/F7/F8 | 成功链路 / 出口 / SDK / 人工通道接口 / provider 口径零改动 | ✅ |
| §10 D10/D11 | 后端与接口零变更；行级只跑定向 + 一次 build:weapp | ✅ |

## Evidence Contract（5/5 PASS）

| 行 | 产物 | 结果 |
|---|---|---|
| R1 | `docs/evidence/3065/R1-classify.txt` | `RESULT: PASS`（CLASSIFY_CASES=7 / CANCEL=1 / BLOCKED=1 / FAILED=1 / EMPTY=1 / RAW_LEAK=0 / VITEST_EXIT=0） |
| R2 | `docs/evidence/3065/R2-render-blocked.txt` | `RESULT: PASS`（BLOCKED_CARD=1 / BLOCKED_REASON=1 / MANUAL_CTA=1 / MANUAL_CHANNEL=1 / AUTO_FORM_HIDDEN=1 / EXIT_KEPT=1 / VITEST_EXIT=0） |
| R3 | `docs/evidence/3065/R3-render-cancel.txt` | `RESULT: PASS`（CANCEL_TOAST=1 / CANCEL_NO_CARD=1 / CANCEL_NO_CTA=1 / UNKNOWN_TOAST=1 / UNKNOWN_CTA=1 / VITEST_EXIT=0） |
| R4 | `docs/evidence/3065/R4-weapp-artifact.txt` | `RESULT: PASS`（BUILD_WEAPP_EXIT=0 / WXML_RAW_HTML=0 / WXML_CTA=1 / WXML_BLOCKED=1） |
| R5 | `docs/evidence/3065/R5-docs.txt` | `RESULT: PASS`（UI_AUTO_DEFAULT=1 / UI_FALLBACK=1 / UI_COPY=1 / CASES_FALLBACK=1） |

`docs/evidence/3065/evidence.json`：schema v1、`dirty=false`、`commit=ff149a2e4c1d…`、每行恰好一条记录且 `pass=true`、产物均存在。

## G0 Golden Acceptance

| 矩阵行 | artifact | assertions（可重放） | negative |
|---|---|---|---|
| R1 | `R1-classify.txt` | 7 条 fixture 逐条分类相等；三条文案不含 `wx0`/`navigateToMiniProgram`；同现串 → blocked | markers 清空 / 顺序颠倒 → `CLASSIFY_BLOCKED_OK=0` |
| R2 | `R2-render-blocked.txt` | 卡片 + 中文原因 + CTA 文案逐字；CTA → 手动通道出现、自动表单消失；两条出口各 1 | 修前实现 → CARD/CHANNEL/HIDDEN 均取不到 1 |
| R3 | `R3-render-cancel.txt` | 取消 → toast「已取消核身」且无卡片/无 CTA/停在自动表单；未知 → 通用提示 + CTA | 修前实现 → `FY_UNKNOWN_CTA=0` |
| R4 | `R4-weapp-artifact.txt` | 构建 exit 0；页面 wxml 原生标签行 0；解码产物含 CTA/限制文案 | 查询串换成不存在的文案 → 计数 0（探针非恒真） |
| R5 | `R5-docs.txt` | 规格仍写默认「仅显示自动核身」+ 兜底段 3 标记 + 文案逐字一致；用例含失败分支 | 基线文档 → FALLBACK/CASES_FALLBACK=0 |

## 矩阵 n/n（5/5 PASS，无 RISK）

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 失败分类与文案唯一出口 | PASS | `docs/evidence/3065/R1-classify.txt` |
| R2 平台拦截后人工兜底可达 | PASS | `docs/evidence/3065/R2-render-blocked.txt` |
| R3 取消 vs 未知失败不混淆 | PASS | `docs/evidence/3065/R3-render-cancel.txt` |
| R4 weapp 产物含新控件文案、无原生标签 | PASS | `docs/evidence/3065/R4-weapp-artifact.txt` |
| R5 规格/用例口径同步 | PASS | `docs/evidence/3065/R5-docs.txt` |

## 证据真实性 / 持久化

- 产物首行 provenance：`# build=1.0.ff149a2e4c1d # commit=ff149a2e4c1da40314d2a084fe194c41dc1a2d82 # dirty=false`（`dirty` 为 `false`，生成于 fix commit 之后）。
- 末行 `RESULT: PASS` 由 `verify_lib_finish` → `scripts/contract-tokens.sh --verify` 对账（`VERIFY_HIT=28 / MISS=0 / MISMATCH=0`）。
- 不同矩阵行不复用同一份证据；`tmp/` 仅存放运行期日志。

## 测试保真

- R2/R3 断言的是**用户可见中文文案 + 可点击控件**（不是 `data-testid` 本身），并显式验证「取消态无卡片/无 CTA」与「未知失败有 CTA」，二者互为反例；
- 页面请求链路未被 mock 掉：只桩接平台原语 `Taro.request`（保留 `apiFetch → platform.request → Taro.request`）与 `mp_ecard_sdk/main.startEid`（jsdom 无真实 wx，登记于计划 §1 工具盲区），`dialog.toast` 经 `Taro.showToast` 观测（weapp 默认走原生，`preferAppDialog()` 为 false）；
- `console.log` 仅用于失败原文留痕（D5），未进入用户可见文案。

## 计划偏差说明（需审计知悉）

计划 §3 B2-5 假定手动采集分支「已保留 `renderExitControls()`」，但 base 上该分支**并不渲染** `renderExitControls()`（#3006 只覆盖 loading/verified/无证件照/pending_review/能力加载/自动核身/桌面微信 7 个静态态，相机采集态使用顶部逃生入口 + 错误态「返回」）。为满足冻结的 R2 断言（`face-verify-exit-back` 与 `face-verify-exit-profile` 均在）与 `docs/spec/ui/ui.md` §2.6.2a-1「任何状态必须有可见出口」，在手动采集态顶部逃生行补了同名锚点的「返回」+「暂不实名认证？前往退出登录」文本（沿用该行既有样式与既有 `goBack` / `goToProfile` 处理器），**未改动** `renderExitControls()` 本身、相机舞台、`isDesktopWeapp` 分支与任何业务逻辑。未新增矩阵行/合同行/Files。

## 人工 / 部署侧（不在本单收口条件，D7/D9）

- 小程序后台核对调用方 `wxcb44a1be70e356ed` 认证/备案/违规记录与接口权限；确认目标 e证通小程序 `wx0e2cb0b052a91c92` 可用（腾讯云确认）；体验版真机复验跳转是否解除拦截。
- 以上由收口时 `scripts/ops-followup.sh` 建 `[Ops-Followup of #3065]`（标签 `waitForConfirm`，无 `status:*`）承接，不写入合同行；本单收口 = 失败可解释 + 人工通道可达（R1–R5）。

## Dependency Order / 验收规则

- `### Dependencies` = none；未修改任何验收工具或规则（新增的是本单 runner，`verify-lib.sh` / `contract-tokens.sh` 零改动）；无 out-of-scope 用户可见缺陷延期。

## Pre-ready gate

- 待填（运行后回填 `RESULT: PASS` 行与报告路径）。

*Model: DeepSeek V4.1 Flash 1017*
