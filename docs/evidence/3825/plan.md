## Accepted Plan (Rev 5)

Issue: #3825 — [Requirement][Review] 第二证件审核前置门禁：身份证未审核/未通过/未提交时禁止审核第二证件；小程序提示先实名；通过后与身份证正面比对
Checks-Index: v1
Tags: enhancement, code:go, code:js, code:cross-platform, doc, api-contract

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,code:go,code:js,code:cross-platform,doc,api-contract" --files "docs/cases/id-photos.md,docs/spec/api/api.md,docs/spec/ui/ui.md,backend/handlers/face_review.go,frontend-pc/src/pages/admin/face-review/index.jsx,frontend-pc/src/components/FaceReviewModals.jsx,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,backend/handlers/face_review_second_doc_type_3828_test.go" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement` 与 `WARN:CHECK_UNKNOWN_TAG code:cross-platform`（非 checks 模块；登记于 Decision Lock D9，不静默忽略）。
> * `WARN:CHECK_CAP` 未选模块不打开；本单内联最小覆盖：后端门禁/队列字段由 R1 真实 handler 用例承担；PC 队列行与弹窗由 R2 真实 Chromium DOM 承担；移动端提示由 R3 `render(`/`fireEvent` 组件烟雾承担；文档同步由 R4 静态审计承担；lint/build/weapp 标签探针由 R5 承担。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / selector / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `eslint` / `vite build` / 全量 pre-ready，未创建 worktree；运行期与构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`；本单以 Issue #3825 正文与关联 #3604/#3823/#3517/#3562/#3604 的既有实现为准。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md`（审核队列新增 `first_doc_approved` / `id_front_photo` 字段；`POST /api/admin/face-review/:batchId` 的第二证件前置门禁 409/40902）、`docs/spec/ui/ui.md`（PC 队列等待态无审核按钮 + 弹窗与身份证正面对比；移动端提示先提交身份证照并完成实名认证），并按 Owner 强制先更新 `docs/cases/id-photos.md`；详见 `## Core Update`。

## 0.1 Rev 2 修订（Plan Gap 回补，2026-12-30）

> 来源：Issue 评论 #2 `## Plan Gap Escalation (#3825)`（`root_cause: plan_gap`）。本 revision 只修补计划缺口，不扩大/缩小实现范围，也不弱化既有验收目标。

- **G1（pre-ready P16 `E_UI_RENDER` 静态豁免）**：R5 行组件列含 `FaceReviewModals.jsx`（命中 UI/Modal 规则），而 R5 证据类型为 `static`（ESLint / PC Vite 构建 / H5 与 weapp 构建 + wxml 原生 HTML 产物探针）。为 R5 记录 **Owner 豁免（UI static exemption）**：R5 无业务 UI 行为声称，UI 可观察行为已由 R2（真实 Chromium DOM）与 R3（`render(`/`fireEvent`）承担；见 Decision Lock D11。
- **G2（基线漂移测试纳入本单）**：`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59`（#3765）对 AccountSelect 的期望标题仍为 `选择账户`，而 `origin/develop` 的 `frontend-mobile/src/pages/AccountSelect.jsx:127` 已是 `选择登录点`（#3792 未同步该测试），导致全量 `npm run smoke` 978 passed / 1 failed。处置：**将该测试纳入本单 Files 与旧断言翻转清单**，仅把期望标题翻转为 `选择登录点`（不修改 AccountSelect 生产代码）；同时移除 `scripts/verify-3825.sh` r3 中 `baseline-known-failure` 放行逻辑，使 `R3_SMOKE_EXIT` 只反映全量 `vitest run` 的真实退出码（0 failed 才为 0）。见 D12、D8、R3（Rev 5 G11 追加授权同文件 `back.path='/profile'` 与 `extraRoutes` 使用 `page.back.path || '/'` 的配套期望，见 D12）。
- **G3（P7 Work Summary 契约三向核对）**：`/work` 的 Work Summary 必须包含 `### 契约三向核对` 小节（Plan/API ↔ docs ↔ handler/frontend），避免 P7 FAIL；pre-ready `--affected-cmd` 运行 Go 定向测试时须带既有测试库环境变量（避免 P4 因缺 env 失败）。见 D13。

## 0.2 Rev 3 修订（Plan Gap 回补，2026-12-30）

> 来源：Issue 评论 #4 `## Plan Gap Escalation (#3825)`（`root_cause: plan_gap`）。本 revision 只修补计划缺口，不扩大/缩小实现范围，也不弱化既有验收目标。

- **G4（并发合入的既有回归夹具纳入本单）**：`backend/handlers/face_review_second_doc_type_3828_test.go` 由并发合并 #3828（`f6699bbda`，2026-12-30 06:02）引入，晚于本单计划 baseline `bcec60e3f`（04:36），故 Rev 1/Rev 2 的 D8 清单与 Files 未包含它。其 `seedFaceReview3828User` 固定 `FaceVerified: false`（正反面已存在），`TestFaceReviewSecondDocType3828_NotifyMatrix` 的 6 个子用例直接调用 `second_doc` approve/reject 期望 HTTP 200；新门禁下全部返回 409/40902（`请先完成身份证照审核后再审核第二证件`）。处置：将该文件纳入 `### Files` 与 D8 旧断言/夹具翻转清单——仅把 `seedFaceReview3828User` 的夹具调整为第一证件已通过（`FaceVerified: true`；正反面已存在），继续验证 #3828 的类型通知/驳回原因文案断言（标题/正文/原因/负例断言逐字不变），不改业务提示文案、不改生产代码。
- **R1 回归纳入 #3828**：`scripts/verify-3825.sh` r1 的回归 `-run` 正则新增 `TestFaceReviewSecondDocType3828_`，并新增合同 token `R1_REGRESSION_3828=1`（回归 exit 0 且日志含 `--- PASS: TestFaceReviewSecondDocType3828_NotifyMatrix`）；负例：夹具未翻转时 6 子用例 409 FAIL → token=0 且 `R1_REGRESSION_FACE_REVIEW_EXIT` 非 0。见 R1（矩阵/G0/Assertions/Evidence Contract）。
- **证据重生成**：新 fix commit 后按 Rev 3 计划重跑 R1–R5、刷新 `docs/evidence/3825/plan.md`（与 Accepted Plan 评论逐字一致）、`evidence.json` 与 `pre-ready-3825.json`（新 plan hash + 新 provenance）；若分支尚未合入 `origin/develop`，实施前先合并（含 #3828 测试文件）再调整其夹具。

## 0.3 Rev 4 修订（Plan Gap 回补，2026-12-30）

> 来源：Issue 评论 #9 `## Plan Gap Escalation (#3825)`（`root_cause: plan_gap`）。本 revision 只修补计划缺口，不扩大/缩小实现范围，也不弱化既有验收目标；保留 Rev 3 的 #3828 夹具翻转与 `R1_REGRESSION_3828` 契约不变。

- **G5（PC 交互口径对齐合并后 #3826）**：并发合入的 #3826（`e54385417`，2026-12-30 10:19 UTC）已把 PC 审核队列行内操作改为唯一「开始审核」按钮（`data-testid="queue-start-review"`）并合并通过/拒绝到 `FaceReviewReviewModal`（框内「拒绝」`review-reject` 叠出 `FaceReviewRejectModal`，框内「通过」`approve-submit` 直接提交）。Rev 3 的 D4/R2 仍写「等待行隐藏行内通过/驳回按钮」「打开通过/驳回弹窗」，与合并后 UI 冲突。Rev 4 锁定合并后口径：
  - `second_doc && first_doc_approved===false` 行 **不渲染「开始审核」按钮**，仅渲染 `<Text data-testid="second-doc-waiting-first-doc">等待身份证照审核结果</Text>`；
  - `first_doc_approved=true`（及非 `second_doc`/缺字段旧 mock）行渲染唯一「开始审核」按钮，点击打开 `FaceReviewReviewModal`（框内「拒绝」「通过」两个按钮，保留 #3826 全部门控/载荷/双层弹窗/取消返回/关闭刷新行为）；
  - `second_doc` 的审核框（`FaceReviewReviewModal`）与叠出的驳回框（`FaceReviewRejectModal`）**均渲染 `SecondDocCompare`**（`data-testid="second-doc-compare"`：左 `身份证正面` 用 `record.id_front_photo`，缺失显示「未返回身份证正面照片」占位；右 `第二证件照` 沿用 `record.id_photos`；不展示身份证反面/其他资料），保留既有 `data-testid`（`review-modal`/`approve-modal`/`reject-modal`/`id-photo-compare`/`second-doc-face-capture`/`second-doc-history-type` 等）。
- **G6（R2 脚本与回归改为合并后入口）**：`scripts/verify-3825-pc.mjs` 改走「等待行无按钮 → 满足行点「开始审核」→ 审核框（通过/拒绝按钮）→ 点拒绝叠出驳回框」；`scripts/verify-3825.sh r2` 的既有 PC 回归由冻结的 `scripts/verify-3603.mjs`/`verify-3604.mjs` 改为 #3826 现行 node 回归：
  `cd frontend-pc && node --test tests/faceReviewStart-3826.test.mjs tests/faceReviewKind.test.mjs tests/faceReviewCheck-3298.test.mjs tests/faceReviewCheck-3547.test.mjs tests/faceReviewSecondDoc-3604.test.mjs tests/faceReviewTarget-3603.test.mjs tests/faceReviewWiring-3298.test.mjs`
  并输出契约 token `R2_REGRESSION_3826_FILES=7`、`R2_REGRESSION_3826_EXIT=0`；历史 `scripts/verify-3603.mjs`/`verify-3604.mjs` 与 `docs/evidence/<历史单>/**` 保持 #3826 计划的冻结语义（不修改、不重跑）。
- **G7（6 个合并冲突文件 union 口径）**：实施前先 `git merge origin/develop`（含 #3826 `e54385417`、#3823 `0bb8c7a92`、#3828 `f6699bbda`），6 个内容冲突文件按 D14 union 合并（两单能力同时保留、互不覆盖）；回归证据由 R2（#3826 node 7 文件 + 合并后 DOM harness）、R3（#3823/#3518/#3562 移动端既有测试 + 全量 smoke）、R1（#3828 夹具翻转后 6 子用例）承担。
- **G8（契约 token 调整）**：R2 行 token 由 `R2_WAITING_NO_ACTIONS`/`R2_VERIFIED_ACTIONS_VISIBLE`/`R2_REGRESSION_3603_EXIT`/`R2_REGRESSION_3604_EXIT` 更新为 `R2_WAITING_NO_START_BUTTON`/`R2_VERIFIED_START_BUTTON`/`R2_START_OPENS_REVIEW_MODAL`/`R2_REVIEW_MODAL_DECISION_BUTTONS`/`R2_REGRESSION_3826_FILES=7`/`R2_REGRESSION_3826_EXIT=0`；R1/R3/R4/R5 既有 token 名称与期望值保持不变。
- **证据重生成**：新 fix commit 后按 Rev 4 计划重跑 R1–R5、刷新 `docs/evidence/3825/plan.md`（与 Accepted Plan 评论逐字一致）、`evidence.json` 与 `pre-ready-3825.json`（新 plan hash + 新 provenance）。

## 0.4 Rev 5 修订（Plan Gap 回补，2026-12-30）

> 来源：Issue 评论 #11 `## Plan Gap Escalation (#3825)`（`root_cause: plan_gap`）。本 revision 只修补 Rev 4 合并实施中发现的 3 处既有测试/Files 缺口，不改变产品语义、不扩大/缩小实现范围，也不弱化既有验收目标；Rev 4 的 G5–G8 与 R1–R5 契约 token 名称/期望值保持不变，仅把必需改动的既有测试纳入 Files/D8 并明确夹具与 helper 翻转口径。

- **G9（#3828 基线漂移的 PC node 测试 helper 纳入本单）**：`frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`（Rev 4 R2 要求 `#3826 现行 node 回归 7 文件` 全绿，但该文件在 `origin/develop@48b61b944` 上第 19 项已失败）：`#3828 (f6699bbda)` 已把 `backend/handlers/face_review.go` 的 `secondDocRejectCodeText(label, code)` 改为动态表达式返回（`label + "..."`），而测试 helper `backendSecondDocCopy` 的正则只匹配字面量 `return "a", "b"`，导致 `backendMap` 只剩 `other`、`labelsSame=false`。处置：将该测试文件加入 `### Files` 与 D8（第 7 项），**仅**更新其 Go 源码解析 helper——把 `return <expr>, <expr>` 以 `label='第二证件'` 求值展开为 `[label, guidance]`，继续与前端 `SECOND_DOC_REJECT_CODE_LABELS` 逐字比对；不改任何业务断言、不改前端词表、不改 `#3828` 生产代码。负例：helper 未适配时第 19 项 FAIL → `R2_REGRESSION_3826_EXIT` 非 0。
- **G10（#3823 既有移动端测试夹具纳入本单）**：`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`（Rev 4 D5 规定 `pending && !firstDocApproved` 展示「等待身份证照审核结果」替代「第二证件照审核中」）：H5/weapp 两个「驳回态旧缩略图隐藏…重提后显示新缩略图」用例（约第 224 行与第 425 行）使用默认夹具 `id_verify_status: 'uploaded'`、`face_verified: false`，重提后 mock 状态转 `pending` 并断言正文含「第二证件照审核中」，故两用例失败（`H5_3823_RESUBMIT_NEW_PHOTO=0` / `WEAPP_3823_RESUBMIT_NEW_PHOTO=0`）。处置：将该测试文件加入 `### Files` 与 D8（第 8 项），**仅**在这两个驳回重提用例的 `meData` 夹具补 `face_verified: true, id_verify_status: 'verified'`，使第一证件已通过后继续验证 #3823 的驳回重提/新缩略图/「第二证件照审核中」断言（全部断言逐字不变）；其余用例保持不变。负例：夹具未适配时两用例在 `pending` 下仍断言「第二证件照审核中」→ `R3_EXISTING_SECOND_DOC_TESTS_EXIT` 非 0 且全量 smoke 失败。
- **G11（#3765 基线漂移测试的返回路由配套期望授权）**：`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx` 已在 Files，但 Rev 4 D8/G2/F8/D12 仅授权第 59 行标题翻转为「选择登录点」。`AccountSelect` 在 `#3792` 后为 `H5PageHeader onBack={() => navigate('/profile')}`，因此仅改标题仍会在点击返回时落到未注册的 `/profile`、无法命中 `HOME_STUB_3765`。处置：在 D8/D12/F8 明确授权同文件第 59 行 `back` 登记 `path: '/profile'`，且第 103 行 `extraRoutes` 使用 `page.back.path || '/'`；不修改 `AccountSelect.jsx` 生产代码，其余页面标题/返回断言不变。负例：未补 `path` 时点击返回不命中 stub → #3765 测试失败 → `R3_SMOKE_EXIT` 非 0。
- **实测基线（`issue-3825` 合并 `origin/develop@48b61b944` 后，Rev 4 结果）**：R1 全部 token=1（含 `R1_REGRESSION_3828=1`）；R2 DOM harness token 全 1、7 文件 node 回归仅 `tests/faceReviewSecondDoc-3604.test.mjs` 第 19 项失败（G9）；R3 新用例全 PASS、全量 `npm run smoke` 210 files/1015 tests 仅 `second-doc-interaction-3823.test.jsx` H5/weapp 两个驳回重提用例失败（G10），其余 209 files/1013 tests PASS（含 #3765 18 tests PASS，工作树已含 G11 配套改动）；R4 10 token 全 1；R5 PC/mobile ESLint 0 error、PC build/H5 build/weapp build 成功、wxml 探针为空。当前分支已推送 `0cd12065b`（merge `96c848868` + Rev4 UI/docs/runner 对齐），补齐 G9/G10 两处测试文件即可重生成证据并进入 pre-ready。
- **证据重生成**：新 fix commit 后按 Rev 5 计划重跑 R1–R5、刷新 `docs/evidence/3825/plan.md`（与 Accepted Plan 评论逐字一致）、`evidence.json` 与 `pre-ready-3825.json`（新 plan hash + 新 provenance）。

## 0. 现状核对（只读，baseline `origin/develop` @ `48b61b944`，含 #3826 `e54385417` / #3823 `0bb8c7a92` / #3828 `f6699bbda`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | `Queue` 对 `kind=second_doc` 仅返回第二证件照 `id_photos`、`face_verified` 等字段；未返回「身份证照已审核通过」的明确判定，也未返回身份证正面 URL 供比对 | `backend/handlers/face_review.go:230-335`；`faceReviewItem` 定义 `:112-136` | 队列无法区分等待态；弹窗无法展示身份证正面 |
| F2 | `Review` 对 `kind=second_doc` 的 approve/reject 未校验用户第一证件是否通过（`targetUser` 未取 `id_photo_front/back`，未判 `face_verified`/`deriveIdVerifyStatus`），只要待审批次存在即可审核 | `backend/handlers/face_review.go:440-530` | 服务端可越序审核第二证件，需兜底门禁 |
| F3 | 第一证件「审核通过」的唯一派生口径已是 `deriveIdVerifyStatus(...) == "verified"`（正反面齐全 + `face_verified=true`；`none`/`uploaded`/`pending_review`/`rejected` 均非通过） | `backend/handlers/face_verify_status.go:43-100` | 门禁必须复用该单一判定，不另写布尔拼装 |
| F4 | PC 审核队列「操作」列（#3826 合并后）对每行无条件渲染行内唯一「开始审核」按钮（`data-testid="queue-start-review"`），点击打开 `FaceReviewReviewModal`（框内「拒绝」`review-reject` 叠出 `FaceReviewRejectModal`、「通过」`approve-submit`）；`FaceReviewReviewModal` 的 `second_doc` 分支仅展示第二证件照（`IDPhotoCompare variant="second_doc"`），`FaceReviewRejectModal` 无证件照比对区 | `frontend-pc/src/pages/admin/face-review/index.jsx:211-223,411-427`；`frontend-pc/src/components/FaceReviewModals.jsx:89-121,169-335,337-430` | 等待态仍出现「开始审核」入口；审核框/驳回框均无身份证正面可比对 |
| F5 | 移动端 `EditProfile`（H5/weapp 共用）读取 `/users/me` 的 `id_verify_status` 与 `id_photo_other_*`，但第二证件区只有「审核中/已认证/驳回重提」状态与 `#2039` 正反面已上传提示，没有「身份证未审核通过 → 请先提交身份证照并完成实名认证」提示，也没有 pending 等待文案 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:140-200,474-545` | 小程序缺少先实名引导 |
| F6 | 现有 `second_doc` 审核成功用例的夹具多为 `face_verified=false`（或与第一证件状态无关），并断言 `face_verified` 仍为 false/不变；新增门禁后这些用例需要把夹具置于第一证件已通过态（正反面 + `face_verified=true`）并翻转「仍为 true（不被第二证件审核改动）」断言 | `backend/handlers/face_review_notify_3545_test.go:66-150`；`backend/handlers/second_doc_3518_test.go:45-160`；`backend/handlers/second_doc_type_3562_test.go:350-445`；`backend/handlers/face_review_second_doc_3604_test.go:52-130` | 属语义变更，需在计划内显式登记并更新夹具/断言 |
| F7 | 关联流程已稳定：#2039 只要求身份证正反面已上传才可上传第二证件；#3518 第二证件驳回重提不重做人脸；#3562 类型由用户提交；#3604 驳回文案按 kind 分流；注册核身通过时 `ensureSecondDocBatch` 补建 `second_doc` 批次 | `backend/handlers/user_onboarding.go:113-127`；`backend/handlers/registration_helpers.go:150-170`；`backend/handlers/face_review.go:550-565` | 本单不破坏上述行为；仅增加审核前置门禁/等待态/比对素材/引导文案 |
| F8 | 基线既有失败：`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59` AccountSelect 期望标题仍为 `选择账户`，而 `origin/develop` 的 `frontend-mobile/src/pages/AccountSelect.jsx:127` 已是 `选择登录点`（#3792 未同步测试）；同页 `onBack={() => navigate('/profile')}` 要求测试第 59 行 `back` 登记 `path: '/profile'` 且第 103 行 `extraRoutes` 使用 `page.back.path || '/'`，否则返回点击无法命中 `HOME_STUB_3765` | `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59,103`；`frontend-mobile/src/pages/AccountSelect.jsx:127` | 与本单无关的基线漂移；本单纳入 Files 翻转旧断言（标题 + 返回 path + extraRoutes）以恢复全量 smoke 0 failed（D12） |
| F9 | 并发合入的既有回归测试 `backend/handlers/face_review_second_doc_type_3828_test.go`（#3828，`f6699bbda`，晚于 baseline `bcec60e3f`）中 `seedFaceReview3828User` 固定 `FaceVerified: false`，`TestFaceReviewSecondDocType3828_NotifyMatrix` 6 个子用例直接调用 `second_doc` approve/reject 期望 200；新门禁下返回 409/40902 | `backend/handlers/face_review_second_doc_type_3828_test.go:36-65,142-205` | 既有回归与新门禁语义冲突；本单纳入 Files/D8，仅将夹具调整为第一证件已通过（`FaceVerified: true`）后继续覆盖 #3828 类型通知文案断言（D8/R1） |
| F10 | #3826（`e54385417`）已合并：队列行内仅「开始审核」；`FaceReviewReviewModal`（导出，标题 `faceReviewReviewTitle`，框内 `review-reject`/`approve-submit`）与 `FaceReviewRejectModal` 叠层；#3826 计划 D8 冻结历史 `scripts/verify-3298/3518/3519/3548/3560/3562/3603.mjs` 不修改/不重跑，其现行回归入口为 `frontend-pc/tests/faceReviewStart-3826.test.mjs` 等 7 个 node 测试（`scripts/verify-3826.sh r1`） | `frontend-pc/src/pages/admin/face-review/index.jsx:211-223,411-427`；`frontend-pc/src/components/FaceReviewModals.jsx:130-335,337-430`；`docs/evidence/3826/plan.md:217,265-267`；`frontend-pc/tests/faceReviewStart-3826.test.mjs` | Rev 3 D4/R2 口径（行内通过/驳回按钮、`verify-3603/3604` 回归）已过期；Rev 4 改为合并后 UI（D4/D14）与 #3826 node 回归（R2） |
| F11 | #3823（`0bb8c7a92`，合并 `3ace2cd09`）已改共享 `EditProfile.jsx`：新增 `otherRejected`（驳回态隐藏旧缩略图、`key` 重挂、`initialUrl=''`、`label='重新上传第二证件'`）、`holdUpload={!secondDocType}`（#3823 选图/类型解耦）、`markPhotoSaved`、`second-doc-rejected-expired` 文案与类型保留；与 #3825 的 `firstDocApproved` 引导/等待文案在第二证件区重叠 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:229-235,377-385,508-545`；`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx` | 属合并冲突点；D14 规定 union 合并：保留 #3823 全部驳回重提/类型解耦行为，叠加 #3825 引导与 pending 等待文案；#3823 既有测试纳入 R3 回归（两个驳回重提用例夹具按 D8 第 8 项补第一证件已通过态） |
| F12 | #3828（`f6699bbda`）把 `secondDocRejectCodeText(label, code)` 改为动态 `label + "..."` 返回；`frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs` 的 `backendSecondDocCopy` 正则仅匹配字面量 `return "a", "b"`，导致 `backendMap` 只剩 `other`、第 19 项在 `origin/develop` 基线失败 | `backend/handlers/face_review.go:814-827`；`frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`（`backendSecondDocCopy`） | #3828 基线漂移；本单纳入 Files/D8（第 7 项）仅适配 Go 源码解析 helper 求值 `label + "..."`，业务断言/词表/生产代码不变（D15） |
| F13 | `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx` 两个驳回重提用例（约第 224/425 行）默认夹具 `id_verify_status: 'uploaded'`、`face_verified: false`，重提后 mock 转 `pending` 并断言「第二证件照审核中」；新语义下未通过第一证件时 pending 展示「等待身份证照审核结果」 | `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx:61-62,273,464` | 既有测试夹具与新等待文案语义冲突；本单纳入 Files/D8（第 8 项）仅在这两个用例 `meData` 补 `face_verified: true, id_verify_status: 'verified'`，断言逐字不变（D16） |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 验收建议 | 具体处置步骤 |
|---|---|
| 身份证照尚未审核时：第二证件不能先审核；第二证件照行不要出现操作按钮，显示「等待身份证照审核结果」 | 后端 `Review` 对 `second_doc` 在 approve/reject 前统一门禁（D2）；`Queue` 输出 `first_doc_approved`（D1/D3）；PC 队列操作列（#3826 合并后）当 `kind==='second_doc' && first_doc_approved===false` 时不渲染「开始审核」按钮、仅渲染 `等待身份证照审核结果`（D4/R2） |
| 身份证照未提交或未通过（含 pending/驳回）时：第二证件无审核按钮；小程序提示用户先提交身份证照并完成实名认证 | 门禁覆盖 `none`/`uploaded`/`pending_review`/`rejected` 全部非 `verified` 状态（D1/D2/R1）；移动端 `EditProfile` 在 `id_verify_status !== 'verified'` 时展示固定中文引导提示 `请先提交身份证照并完成实名认证`，pending 第二证件同时显示 `等待身份证照审核结果`（D5/R3） |
| 身份证照审核通过后才出现第二证件审核按钮；审核比对时第二证件应与身份证照正面比对（不是反面/其他） | `first_doc_approved=true` 时 PC 行渲染唯一「开始审核」按钮（打开 `FaceReviewReviewModal`，框内通过/拒绝）；`Queue` 为 `second_doc` 条目返回 `id_front_photo`（仅 `id_photo_front` 解析 URL，不含反面/其他）；审核框与叠出的驳回框均展示 `SecondDocCompare`「身份证正面 + 第二证件照」对照（D3/D4/R1/R2） |
| 明确队列状态/后端门禁（不能仅前端隐藏按钮）；PC 队列、审核接口、移动端提示语与状态一致；补权限/状态测试 | 后端门禁为权威（409/40902，零写入/零审计/零通知）；队列状态字段与移动端 `/users/me` 的 `id_verify_status` 同源；R1 覆盖 5 种第一证件状态 × approve/reject 与队列字段，R2/R3 覆盖 PC/移动端可观察行为 |
| 文档先行：先更新 cases，按需同步 api/ui，写明前置条件、PC 文案、小程序提示、身份证正面比对口径、存量 pending 处理规则 | `## Core Update` 列三份文档的逐项修改；D6 要求实现前先落文档；R4 静态断言文档具备全部口径（含 #3826 合并后的「开始审核 → 审核框/拒绝框」交互） |
| 回归既有 #3517/#3562/#3604/#3823/#3826 流程 | R1 运行既有 face-review/second_doc 定向回归；R5 lint/build/weapp 探针；R2 运行 #3826 现行 node 回归 7 文件 + 合并后 DOM harness 回归；R3 运行 #3518/#3562/#3823 既有移动端测试回归，确保新增字段与等待分支不破坏既有队列/类型/驳回文案与交互 |

## 变更设计（实现前锁定）

### D1 第一证件通过判定（单一权威）

- 复用 `deriveIdVerifyStatus(db, &user) == IdVerifyStatusVerified`（等价于 `id_photo_front` 与 `id_photo_back` 均非空且 `face_verified=true`）。
- 不新增第二套 `face_verified && front/back` 手写判定；`Queue` 与 `Review` 均调用该派生函数（或复用其已查出的用户字段传入同一判定逻辑）。`id_verify_status` 取值 `none`/`uploaded`/`pending_review`/`rejected` 一律视为未通过。
- 现有 pending `second_doc` 批次不自动 rejected、不删除、不隐藏：保留在队列中显示等待态，第一证件后续通过后同一行自动变为可审核（D7）。

### D2 后端审核门禁（`backend/handlers/face_review.go`）

- `Review` 找到 pending 批次并加载目标用户后，**在任何 approve/reject 写入、审计、通知、通知快照之前**，若 `batch.Kind == "second_doc"` 且第一证件非 `verified`：
  - 返回 HTTP `409` + `{"code":40902,"message":"请先完成身份证照审核后再审核第二证件","data":{"reasons":["first_doc_not_approved"]}}`；
  - approve 与 reject 都拒绝（越序审核整体不可绕过）；批次保持 `pending`，用户字段不变，不写 `audit_logs`、不产生通知；
  - 仅当 `batch.Kind == "second_doc"`；`registration`/`identity`/缺省 kind 行为不变（仍由既有校验处理）。
- `targetUser` 查询补齐 `id_photo_front, id_photo_back`（当前 `Select` 未取），以便调用 `deriveIdVerifyStatus`。目标用户不存在时按既有行为（`second_doc` approve 仍返回 `user has no second document to review` / 门禁视为未通过）。
- 通过门禁后的既有 approve/reject 逻辑（#3604 文案、#3562 忽略请求类型、#3545 通知、快照、`ensureSecondDocBatch`）逐字保持不变。
- 错误码复用既有 `40902`（与第二证件上传前置 `no_id_photo` 同族，均表示第二证件前置未满足），不新增业务码；`docs/spec/api/api.md` 明确该响应结构与状态。

### D3 审核队列响应扩展（`backend/handlers/face_review.go`）

- `faceReviewItem` 新增：
  - `FirstDocApproved bool \`json:"first_doc_approved"\``：仅对 `kind=second_doc` 有业务意义，其余 kind 也输出布尔值（`deriveIdVerifyStatus==verified`）；始终序列化（`false` 不省略），供 PC 与测试机器判定。
  - `IDFrontPhoto string \`json:"id_front_photo,omitempty"\``：仅 `kind=second_doc` 且 `id_photo_front` 非空时，经 `resolveSelfieURL` 返回可访问 URL；不返回反面（`id_photo_back`）或第二证件照以外资料；`id_photos` 既有按 kind 分组语义不变（`second_doc` 仍仅第二证件照）。
- 队列过滤/分页/计数与 `faceReviewValidMaterialWhere` 不变（等待态行仍可见，直到第一证件通过后出现按钮）。

### D4 PC 审核队列与弹窗（`frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`，叠加在 #3826 合并后 UI 上）

- 队列「操作」列（#3826 合并后为唯一「开始审核」`data-testid="queue-start-review"`，点击 `setApproving(record)` 打开 `FaceReviewReviewModal`）：
  - 当 `record.kind === 'second_doc' && record.first_doc_approved === false` → **不渲染「开始审核」按钮**，仅渲染 `<Text data-testid="second-doc-waiting-first-doc">等待身份证照审核结果</Text>`；
  - 其他情况（含 `first_doc_approved=true`、非 `second_doc`、以及旧 mock 缺字段，严格 `=== false` 兼容既有夹具）渲染既有唯一「开始审核」按钮与行为不变。
- 保留 #3826 全部交互：`FaceReviewReviewModal`（`data-testid="review-modal"`/`approve-modal`，标题 `faceReviewReviewTitle(record)`，框内「拒绝」`data-testid="review-reject"` 与「通过」`data-testid="approve-submit"`，通过门控 `disabled={!gate.ok}` / `canSubmitApprove` / `buildApprovePayload` 不变）；点「拒绝」叠出 `FaceReviewRejectModal`（取消仅关驳回框、审核框保留；驳回成功关闭两层并刷新队列）；`second_doc` 无姓名确认/无类型选择。
- `SecondDocCompare`（`data-testid="second-doc-compare"`）在 `kind=second_doc` 时由**审核框与叠出的驳回框两处均渲染**：
  - 左：`身份证正面`（`record.id_front_photo`，`Image` 可放大；缺失显示「未返回身份证正面照片」占位且不崩溃）；
  - 右：`第二证件照`（沿用 `record.id_photos` 第二证件照渲染与标签）；
  - 明确不展示身份证反面、不展示其他资料（`id_front_photo` 只是 `id_photo_front`）；保留既有审核对话框内的 `IDPhotoCompare` 第二证件照、第二证件类型只读行（`second-doc-history-type`/`second-doc-type-unset`）、历史介绍信只读、最近核身自拍区块（`second-doc-face-capture`）与所有既有 `data-testid`。
- 不修改 `faceReviewCheck.js` / `faceReviewKind.js` 既有校验、标题/载荷语义；不新增类型选择控件。

### D5 移动端编辑资料引导（`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`，H5/weapp 共用）

- 派生 `firstDocApproved`：优先 `idVerifyStatus === 'verified'`；若服务端未返回 `id_verify_status`（旧 mock/兼容），回退 `faceVerified && Boolean(idPhotoFront && idPhotoBack)`。
- 第二证件区（第二证件类型/上传组件附近）当 `!firstDocApproved` 时展示固定中文引导（`data-testid="second-doc-first-id-hint"`）：
  `请先提交身份证照并完成实名认证`
  ——覆盖第一证件未提交/已上传未提交自拍/待审核/已驳回全部状态，提示用户先完成身份证照与实名认证。
- 第二证件状态区（与 #3823 合并后 union，见 D14）：
  - `idPhotoOtherStatus === 'pending' && !firstDocApproved` → 展示 `等待身份证照审核结果`（`data-testid="second-doc-waiting-first-doc"`），替代该场景的「第二证件照审核中」；
  - `idPhotoOtherStatus === 'pending' && firstDocApproved` 保持既有「第二证件照审核中」；
  - 既有 approved/rejected 面板、`second-doc-resubmit`、`#3823` 的 `otherRejected` 隐藏旧缩略图/`key` 重挂/`initialUrl=''`/`label`、`holdUpload={!secondDocType}`、类型 Picker、`gateSecondDoc`（#2039 正反面；#3823 类型解耦保留）不改；本单不新增/不删除上传入口（审核入口仅 PC，服务端门禁权威）。
- 仅修改共享 `.jsx` 一处，H5 与 weapp 自动同文案；不引入原生 HTML 交互/媒体标签，不新增 Tailwind 硬/软禁区类，不修改 `docs/cases/h5-weapp-differences.md`（两端同源无差异）。

### D6 文档先行（`## Core Update`）

实现前先更新 `docs/cases/id-photos.md`，并按需同步 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md`（具体见 `## Core Update`），随后再改代码。

### D7 存量 pending 处理规则

- 已存在 `second_doc` pending 而第一证件未提交/未通过（`none`/`uploaded`/`pending_review`/`rejected`）：
  - 不迁移数据、不自动驳回、不隐藏队列行；
  - PC 队列该行无审核按钮并显示「等待身份证照审核结果」；服务端 approve/reject 均返回 409/40902；
  - 移动端展示先实名引导，第二证件状态仍为 pending（等待）；
  - 第一证件经人工审核通过或自动核身通过（`face_verified=true` 且正反面齐全）后，同一 pending 行自动恢复可审核，无需重新提交第二证件。
- 第一证件后续被替换/删除触发既有失效逻辑（`face_verified=false`）时，待审第二证件行再次进入等待态（由同一派生判定自动覆盖，不加迁移）。

### D8 既有测试断言翻转与夹具更新（强制登记）

- 翻转/更新（原因均为「第二证件审核新增第一证件通过前置」）：
  1. `backend/handlers/face_review_notify_3545_test.go`：`TestFaceReviewNotify3545_SecondDoc_Reject` / `_Approve` 将第二证件用户夹具改为第一证件已通过（正反面 + `face_verified=true`）；原 `require.False(userAfter.FaceVerified)` / `faceUnchanged := !userAfter.FaceVerified` 翻转为「`face_verified` 保持 true（第二证件审核不改动第一证件状态）」；通知标题/正文/type 断言不变。
  2. `backend/handlers/second_doc_3518_test.go`：`TestFaceReviewSecondDoc3518` 中执行 second_doc approve/reject 的用户夹具补正反面 + `face_verified=true`（或等效状态），原「`!updated.FaceVerified` / `faceVerifiedUnchanged := !user.After.FaceVerified`」翻转为「保持 true」；队列 `id_photos` 分组断言不变；新增队列 `first_doc_approved=true` 与 `id_front_photo` 断言。纯队列无审核的 user2 保持未通过态并断言 `first_doc_approved=false`。
  3. `backend/handlers/second_doc_type_3562_test.go`：审核相关夹具用户补正反面 + `face_verified=true`，`snapshotOK := u.IdPhotoOtherVerified && !u.FaceVerified` 翻转为 `&& u.FaceVerified`（说明 second_doc 审核不修改已通过的第一证件状态）；历史空类型用户同样补齐第一证件通过态以继续覆盖「approve 不被类型阻塞」；队列类型只读断言不变。
  4. `backend/handlers/face_review_second_doc_3604_test.go`：`seedFaceReview3604User(..., withOther)` 夹具调整为第一证件已通过（`FaceVerified: true` + 正反面）后继续验证 second_doc 驳回文案/通知/快照/历史；`registration` 回归用例保持原语义（不再选其中未通过 second_doc 的既有断言）。
  5. `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（#3765 基线漂移，非本单行为变更）：第 59 行 `{ name: 'AccountSelect', ..., title: '选择账户', ... }` 的期望值翻转为 `title: '选择登录点'`，对齐 `frontend-mobile/src/pages/AccountSelect.jsx:127`（#3792 `H5PageHeader title="选择登录点"`）；同时在该行 `back` 登记 `path: '/profile'`（对齐 `AccountSelect` 的 `onBack={() => navigate('/profile')}`），且第 103 行 `extraRoutes` 使用 `page.back.path || '/'`（使点击返回命中 `HOME_STUB_3765`）；其余页面标题/返回断言不变；禁止修改 AccountSelect 生产实现（该文件不在本单 Files）；同时 `scripts/verify-3825.sh` r3 删除 `baseline-known-failure` 放行分支，全量 `npm run smoke` 必须真实 0 failed。
  6. `backend/handlers/face_review_second_doc_type_3828_test.go`（#3828 并发合入，`f6699bbda`；非本单行为变更）：`seedFaceReview3828User` 夹具由 `FaceVerified: false` 调整为 `FaceVerified: true`（`IdPhotoFront`/`IdPhotoBack` 已存在 → `deriveIdVerifyStatus == verified`），使 `TestFaceReviewSecondDocType3828_NotifyMatrix` 6 个子用例（student-approve / teacher-approve / work-reject / other-approve / empty-fallback-approve / unknown-fallback-reject）继续返回 HTTP 200 并验证 `second_doc` 类型通知标题/正文/驳回原因/负例断言（逐字不变）；不修改该文件任何期望文案/断言逻辑，不修改 #3828 生产实现。
  7. `frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`（#3828 基线漂移，`f6699bbda`；非本单行为变更）：**仅**更新其 Go 源码解析 helper `backendSecondDocCopy`，使其把后端 `secondDocRejectCodeText(label, code)` 的动态返回 `return <expr>, <expr>` 以 `label='第二证件'` 求值展开为 `[label, guidance]`（覆盖 `label + "..."` 拼接表达式），继续与前端 `SECOND_DOC_REJECT_CODE_LABELS` 逐字比对；不改任何业务断言、不改前端词表、不改 `#3828` 生产代码。
  8. `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`（#3823 既有测试，`0bb8c7a92`；非本单行为变更）：**仅**在 H5 与 weapp 两个「驳回态旧缩略图隐藏…重提后显示新缩略图」用例（约第 224/425 行）的 `meData` 夹具补 `face_verified: true, id_verify_status: 'verified'`，使第一证件已通过后继续验证 #3823 的驳回重提/新缩略图/「第二证件照审核中」断言（全部断言逐字不变）；其余用例与断言保持不变。
- 不需翻转、必须继续通过：`face_second_doc_1924_test.go`、`second_doc_retire_3162_test.go`、`intro_letter_2057_test.go`、`face_review_name_check_3298_test.go`（已用 `faceVerified=true` 夹具）；`face_review_empty_3560_test.go`、`face_review_kind_3548_test.go`（仅队列/素材）；#3826 现行 node 回归 7 文件（除第 7 项已登记的 helper 适配外其余断言不变：`frontend-pc/tests/faceReviewStart-3826.test.mjs`、`faceReviewKind.test.mjs`、`faceReviewCheck-3298.test.mjs`、`faceReviewCheck-3547.test.mjs`、`faceReviewSecondDoc-3604.test.mjs`、`faceReviewTarget-3603.test.mjs`、`faceReviewWiring-3298.test.mjs`）；#3823 移动端既有测试 `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`（除第 8 项两个用例夹具外其余断言不变）与 #3518/#3562 第二证件测试。历史 `scripts/verify-3298/3518/3519/3548/3560/3562/3603.mjs` 与 `verify-3604.mjs` 按 #3826 D8 冻结不修改、不重跑（mock 缺 `first_doc_approved` 时前端代码按严格 `=== false` 兼容，但历史证据不代表合并后交互）。
- 新增正向/负向用例写入 `backend/handlers/second_doc_first_doc_gate_3825_test.go`（R1 证据源）。

### D14 并发合入（#3826 / #3823）6 个合并冲突文件 union 合并口径

实施前在 `issue-3825` worktree 执行 `git fetch origin --prune` 并 `git merge --no-edit origin/develop`（当前含 #3826 `e54385417`、#3823 `0bb8c7a92`、#3828 `f6699bbda`）；冲突按下列 union 口径解决，禁止用「ours」整体覆盖导致任一单能力回退：

| 冲突文件 | #3826 / #3823 既有能力（必须保留） | #3825 新增（必须叠加） | union 口径与回归证据 |
|---|---|---|---|
| `docs/cases/id-photos.md` | #3826 P-04 seq 12「行内唯一开始审核 + 审核对话框通过/拒绝 + 驳回框」与 `## 实名审核队列审核交互（#3826）` 章节；#3823 第二证件选图/类型解耦与驳回态文案（seq 4/相关 rule） | 第一证件前置、等待行无开始审核+「等待身份证照审核结果」、审核框/驳回框身份证正面对比、移动端引导、存量 pending 规则 | 两份内容并存：更新 seq 12 controls 为「等待行无开始审核 / 满足行开始审核→审核框（通过/拒绝）→驳回框」；保留 #3826 章节并追加 #3825 前置门禁小节；保留 #3823 条款。证据：R4 |
| `docs/spec/api/api.md` | #3828 类型通知/驳回语义、#3823 类型保留/解耦/删除规则、既有队列/审核接口口径 | `first_doc_approved`、`id_front_photo`、`40902`/`first_doc_not_approved` 门禁、存量 pending 不迁移 | 只增不改既有段落：队列字段表增两字段，审核端点增门禁说明；保留 #3828/#3823 原文。证据：R4 |
| `docs/spec/ui/ui.md` | #3826 §2.6.2c 行内唯一「开始审核」、审核对话框通过/拒绝、拒绝叠驳回框、取消返回；#3823 编辑资料第二证件选图/类型解耦与驳回态说明（§2.21.2 等） | PC 等待行无「开始审核」+等待文案；审核框与驳回框 `SecondDocCompare` 身份证正面对比；移动端引导与等待文案；存量 pending 等待态 | 合并为同一流程描述：开始审核→审核框→（拒绝→驳回框）；等待行例外不渲染开始审核；把 #3826 §2.6.2c「前置门禁按配套需求单」更新为 #3825 已实现口径；保留 #3823 交互段落。证据：R4 |
| `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | #3823 `otherRejected`（驳回态隐藏旧缩略图、`key` 重挂、`initialUrl=''`、`label='重新上传第二证件'`）、`holdUpload={!secondDocType}`、`markPhotoSaved`、`second-doc-rejected-expired`、类型保留、`#3823` 类型/选图解耦 | `firstDocApproved` 派生（`idVerifyStatus==='verified'`，缺省回退 `faceVerified && idPhotoFront && idPhotoBack`）；`!firstDocApproved` 时 `second-doc-first-id-hint`「请先提交身份证照并完成实名认证」；pending 且未通过显示 `second-doc-waiting-first-doc`「等待身份证照审核结果」 | 两个派生并存（`otherRejected`/`firstDocApproved`）；`IdPhotoUploader` props 保持 #3823；仅状态区新增提示/替换 pending 文案；不改变 `gateSecondDoc` 与 `second-doc-resubmit`。证据：R3（含 #3823/#3518/#3562 既有测试 + 全量 smoke） |
| `frontend-pc/src/components/FaceReviewModals.jsx` | #3826 `FaceReviewReviewModal`（导出、`onReject`、`review-modal`/`approve-modal`、`faceReviewReviewTitle`、`review-reject`/`approve-submit`、门控/载荷/双层关闭）；既有 `IDPhotoCompare`、`SecondDocFaceCapture`、类型只读、介绍信、`FaceReviewRejectModal` | `SecondDocCompare`（`second-doc-compare`：身份证正面 `id_front_photo` + 第二证件照，不展示反面/其他；缺失占位）；在 `FaceReviewReviewModal` 的 `second_doc` 分支与 `FaceReviewRejectModal` 的 `second_doc` 分支两处渲染 | 以 #3826 组件结构为基座（不得退回旧 `FaceReviewApproveModal`），仅新增 `SecondDocCompare` 并挂入两处；保留全部既有 testid/文案/载荷。证据：R2（DOM 审核框+驳回框 compare + #3826 node 回归 7 文件） |
| `frontend-pc/src/pages/admin/face-review/index.jsx` | #3826 操作列唯一「开始审核」按钮、`FaceReviewReviewModal` 接线（`onReject={() => setReviewing(approving)}`）、`handleApprove`/`handleReject` 关闭两层与刷新、`handleReject` 成功同时 `setApproving(null)`、`FaceReviewRejectModal` 取消只关 `reviewing` | 操作列条件：`record.kind === 'second_doc' && record.first_doc_approved === false` 时不渲染「开始审核」按钮，仅渲染 `second-doc-waiting-first-doc` 等待文案 | 操作列 `render` 内先判等待态返回等待文案，否则保持 #3826 唯一「开始审核」按钮；页面其余 #3826 接线逐字保留；不得恢复行内「通过」「驳回」按钮。证据：R2（DOM 等待行无按钮/满足行开始审核→审核框→驳回框 + #3826 node 回归） |

## Core Update

[Core Update Required] —— 按 Owner「文档先行」要求，先更新以下文档再实现代码。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/id-photos.md` | #3826 合并后 seq 4/12 已含「行内唯一开始审核 + 审核对话框通过/拒绝 + 驳回框」及 #3823 类型解耦/驳回重提；但未写第一证件审核通过是第二证件审核前置，也未写等待态（无「开始审核」）/移动端引导/身份证正面对比/存量 pending 规则 | ① 在 P-04 seq 12（PC 审核队列）rule 与相关 seq 补充（与 #3826 并存）：第一证件审核通过（`id_verify_status=verified`，正反面齐全 + `face_verified=true`）是第二证件审核的前置；未通过（未提交/已上传/待审/驳回）时 PC 第二证件行不渲染「开始审核」按钮、显示「等待身份证照审核结果」，通过/驳回接口返回 409/40902；通过后第二证件行出现「开始审核」入口→审核对话框（通过/拒绝）与叠出驳回对话框，两框均与身份证正面比对（`id_front_photo`，只与正面比对，不比对反面/其他资料）；② 在移动端编辑资料第二证件相关 rule 补充（保留 #3823 类型解耦/驳回重提）：第一证件未通过时展示「请先提交身份证照并完成实名认证」，第二证件 pending 且第一证件未通过时显示「等待身份证照审核结果」；③ 明确存量 pending 第二证件处理规则（保留、不自动驳回、等待可审核、第一证件通过后自动恢复）；④ 同步验收建议中的 PC/小程序/服务端三条验收面 | Owner 强制要求 cases 文档先行并作为用例契约；否则实现与验收无权威口径 |
| `docs/spec/api/api.md` | `GET /api/admin/face-review/queue` 条目字段表未含 `first_doc_approved` / `id_front_photo`；`POST /api/admin/face-review/:batchId` 未写 second_doc 第一证件前置门禁；保留 #3828 类型文案/#3823 类型保留与解耦语义原文 | ① 队列条目补充 `first_doc_approved`（bool，按 `deriveIdVerifyStatus==verified` 派生，second_doc 等待态判定用）与 `id_front_photo`（string，仅 second_doc 且 `id_photo_front` 非空时返回解析 URL，供与身份证正面比对；`id_photos` 分组语义不变）；② `POST /api/admin/face-review/:batchId` 补充：`kind=second_doc` 的 approve/reject 在第一证件非 verified 时返回 HTTP 409 + `code=40902` + `message=请先完成身份证照审核后再审核第二证件` + `data.reasons=["first_doc_not_approved"]`，零写入/零审计/零通知；第一证件通过后既有审核语义（#3562/#3604/#3545/#3828）不变；③ 写明存量 pending 不自动驳回、不迁移，第一证件通过后自动可审；不改 #3823 类型/删除/上传条款 | API 契约是前后端唯一权威；服务端门禁与队列字段需可复现文档 |
| `docs/spec/ui/ui.md` | #3826 合并后 §2.6.2c 已为「行内唯一开始审核→审核对话框（拒绝/通过）→拒绝叠驳回框」；#3823 已写编辑资料类型解耦；但未写等待态无「开始审核」、审核框/驳回框身份证正面对比、移动端先实名引导文案 | ① PC 审核队列操作列（保留 #3826 开始审核流程）：`second_doc && first_doc_approved===false` 不渲染「开始审核」按钮，仅显示 `等待身份证照审核结果`；`first_doc_approved=true` 才出现「开始审核」并打开审核对话框；② 审核对话框与叠出的驳回对话框 `second_doc` 均增加 `SecondDocCompare`「身份证正面 + 第二证件照」比对区与标签（只展示正面，缺失占位「未返回身份证正面照片」），保留既有类型只读/最近核身素材/所有既有 testid；③ 移动端编辑资料（H5/weapp 共用）第二证件区：`id_verify_status !== 'verified'` 显示引导「请先提交身份证照并完成实名认证」，pending 且未通过显示「等待身份证照审核结果」；既有驳回重提/类型 Picker/#2039 正反面前置/#3823 选图解耦不变；④ 记录存量 pending 等待态口径，并把 §2.6.2c 的「前置门禁按配套需求单」更新为 #3825 已实现 | UI 可观察行为必须与后端状态机一致，避免仅前端隐藏按钮或文案漂移 |

## 既有旧断言翻转清单（强制）

- 见 D8：仅翻转/更新 `face_review_notify_3545_test.go`、`second_doc_3518_test.go`、`second_doc_type_3562_test.go` 中「第二证件审核可发生在第一证件未通过时 / 审核后 `face_verified` 仍为 false」的断言与夹具、`face_review_second_doc_3604_test.go` 的夹具第一证件通过态以及 `face_review_second_doc_type_3828_test.go` 的夹具第一证件通过态（`FaceVerified: false` → `true`）；另翻转 `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59` 的基线漂移期望（`选择账户` → `选择登录点`，并补 `back.path='/profile'` 与第 103 行 `page.back.path || '/'`，#3792，D12）、适配 `frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs` 的 Go 源码解析 helper（D8 第 7 项）以及 `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx` 两个驳回重提用例的第一证件已通过夹具（D8 第 8 项）。其余 `second_doc`/face-review 既有测试断言保持通过。
- 生产行为变更登记（非测试断言）：

| 行为 | 修改前 | 修改后 | 依据 |
|---|---|---|---|
| `POST /api/admin/face-review/:batchId` 审核 `second_doc` | 只要待审批次存在，approve/reject 均可执行 | 第一证件非 `verified` 时 approve/reject 均 409/40902，零副作用；通过后行为不变 | Owner #3825 规则 1/2/3 + 服务端兜底 |
| `GET /api/admin/face-review/queue` 条目 | 无第一证件通过标记/身份证正面 URL | 新增 `first_doc_approved` 与 `id_front_photo`（second_doc 用）；既有字段/分组不变 | 队列等待态与审核比对权威数据 |
| PC 队列第二证件行操作列（合并 #3826 后） | 行内始终渲染唯一「开始审核」（点击打开审核对话框） | 第一证件未通过时不渲染「开始审核」，仅显示「等待身份证照审核结果」；通过后恢复唯一「开始审核」→审核对话框（拒绝/通过）→拒绝叠驳回框 | Owner 规则 1/2 + #3826 |
| PC 第二证件审核对话框与驳回对话框 | 审核对话框仅第二证件照；驳回对话框无证件照比对区 | 审核对话框与叠出的驳回对话框均渲染 `SecondDocCompare`：身份证正面 + 第二证件照比对区（不展示反面/其他，缺失占位） | Owner 规则 3 + #3826 |
| 移动端编辑资料第二证件区 | 仅审核中/已认证/驳回态 | 第一证件未通过时显示「请先提交身份证照并完成实名认证」；pending 等待文案 | Owner 规则 2 |
| 存量 pending `second_doc` + 第一证件未通过 | 队列可直接审核 | 保留 pending/可见但禁审；第一证件通过后自动恢复可审 | Owner 文档先行要求 |

## Input Truth & Tool Preflight

- **Source of truth（代码为据）**：
  1. 第一证件状态唯一派生 = `backend/handlers/face_verify_status.go:43-100`（`deriveIdVerifyStatus` / `deriveIdVerifyStatusAndReason`：`hasIdCardPair` + `face_verified` + 最新人脸批次；排除 `second_doc`）；
  2. 队列与审核 = `backend/handlers/face_review.go:112-136,197-335,419-620`；批量/自动补建 = `backend/handlers/registration_helpers.go:150-170`、`backend/handlers/face_review.go:550-565`；
  3. 上传前置（不变）= `backend/handlers/user_onboarding.go:113-127`（#2039 `side=other` 需正反面，40902 `no_id_photo`）；
  4. PC 队列/弹窗（合并 #3826 后）= `frontend-pc/src/pages/admin/face-review/index.jsx:100-223,411-430`（操作列唯一「开始审核」`queue-start-review`；`FaceReviewReviewModal` 接线）、`frontend-pc/src/components/FaceReviewModals.jsx:1-430`（`FaceReviewReviewModal` 标题 `faceReviewReviewTitle`、`review-reject`/`approve-submit`；`FaceReviewRejectModal` 叠层）、`frontend-pc/src/utils/faceReviewCheck.js`、`frontend-pc/src/utils/faceReviewKind.js`；
  5. 移动端编辑资料（合并 #3823 后）= `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:140-200,229-235,377-385,508-545`（`otherRejected`/`holdUpload`/`markPhotoSaved`）；页面 H5 薄壳引用同一 `.jsx`（既有 `frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx` / `second-doc-resubmit-3518.test.jsx` / `second-doc-interaction-3823.test.jsx` 可证）；
  6. 证据 runner 范本 = `scripts/verify-3826.sh`（provenance/重命令持锁/Chromium 缺失 exit 2）、`scripts/verify-lib.sh` / `scripts/contract-tokens.sh`；PC 现行回归入口 = `frontend-pc/tests/faceReviewStart-3826.test.mjs` 等 7 个 node 测试（`scripts/verify-3826.sh r1`）；历史 `scripts/verify-3603.mjs`/`verify-3604.mjs` 按 #3826 D8 冻结不重跑。
- **差异/基线核对（只读，baseline `origin/develop` @ `48b61b944`，含 #3826 `e54385417` / #3823 `0bb8c7a92` / #3828 `f6699bbda`）**：
  - `rg -n "first_doc_approved|id_front_photo|等待身份证照审核结果|请先提交身份证照并完成实名认证" backend frontend-pc/src frontend-mobile/src docs/spec docs/cases`：当前无命中 → 全部为新增；
  - `rg -n "second_doc" backend/handlers/face_review.go`：审核入口对第二证件无第一证件前置判定；`Queue` `id_photos` 已按 kind 分组（#3548）→ 保留分组并新增独立 `id_front_photo` 字段；
  - `rg -n "face_verified|FaceVerified" backend/handlers/*second_doc*_test.go backend/handlers/face_review_*test.go`：登记 D8 需补第一证件通过态的夹具文件；
  - `git log origin/develop --oneline -1 -- backend/handlers/face_review_second_doc_type_3828_test.go` → `f6699bbda`（#3828 已合入）；`rg -n "FaceVerified" backend/handlers/face_review_second_doc_type_3828_test.go` → `FaceVerified: false`（D8 第 6 项需调整的夹具）；
  - `git show --stat e54385417` → #3826 改 PC 两文件 + docs 并新增 `frontend-pc/tests/faceReviewStart-3826.test.mjs`、`scripts/verify-3826-ui.mjs`；`docs/evidence/3826/plan.md:217` 冻结 `verify-3298/3518/3519/3548/3560/3562/3603.mjs` 不修改/不重跑；`rg -n "开始审核|queue-start-review" frontend-pc/src/pages/admin/face-review/index.jsx` → 操作列唯一按钮；
  - `git show --stat 0bb8c7a92` → #3823 改 `EditProfile.jsx`/`IdPhotoUploader.jsx` 并新增 `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`；`rg -n "otherRejected" frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` → 驳回态隐藏旧缩略图/重提 CTA；`rg -n "id_verify_status|face_verified|第二证件照审核中" frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx` → 默认夹具 `uploaded/false` 与两处 pending 断言（D8 第 8 项）；`rg -n "func secondDocRejectCodeText" -A14 backend/handlers/face_review.go` → 动态 `label + "..."` 返回（`faceReviewSecondDoc-3604.test.mjs` helper 仅匹配字面量，D8 第 7 项）；`sed -n '45,115p' frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx` → AccountSelect 行 `back` 缺 `path: '/profile'`，`extraRoutes` 固定 `'/'`（D12）；
  - `bash scripts/api-endpoint-check.sh --check` 仅用于既有端点引用核对：本单不新增路由/端点，`GET /api/admin/face-review/queue` 与 `POST /api/admin/face-review/:batchId` 均在 `backend/main.go` registry；
  - selector 输出已读取 5 个模块；`frontend-mobile` 页面 smoke 使用 Vitest jsdom（非真机）；weapp 产物探针由 R5 承担。
- **损坏输入/状态拒绝规则**：
  1. `second_doc` 审核时第一证件为 `none` / `uploaded` / `pending_review` / `rejected`（含无 front/back、face_verified=false、最新人脸批次 pending/rejected）→ approve 与 reject 均必须 409/40902、批次仍 pending、无审计/无通知/用户态不变 → R1 判红；
  2. 第一证件 verified 后同一 pending `second_doc` 的 approve/reject 仍按既有语义成功（类型/文案/快照/通知不变）→ R1；
  3. 队列缺失/错误计算 `first_doc_approved`（非 verified 返回 true，或 verified 返回 false）或 `id_front_photo` 返回反面/其他 → R1 判红；
  4. PC 等待行仍渲染「开始审核」按钮、或缺少「等待身份证照审核结果」文案 → R2 判红；满足行无「开始审核」或点击后未打开 `FaceReviewReviewModal`（框内无「拒绝」「通过」）→ R2 判红；审核框或叠出的驳回框未展示身份证正面或错把反面/第二证件当正面对比 → R2 判红；恢复行内「通过」「驳回」按钮（#3826 回归）→ R2 判红；
  5. 移动端第一证件未通过时缺少「请先提交身份证照并完成实名认证」提示，或 pending 场景缺少「等待身份证照审核结果」→ R3 判红；
  6. 文档三份缺少任一前置/文案/比对/存量口径 → R4 判红；
  7. 任一新代码引入原生 HTML 交互/媒体标签（weapp 可达路径）或 lint/build 失败 → R5 判红。
- **Contract A/B/C/S 核对**：
  - Contract C（前端提交 ≡ 后端入口）：无请求体字段变更；`POST /api/admin/face-review/:batchId` 请求结构保持不变；PC 仅按队列响应字段渲染。
  - Contract B（响应 ≡ 消费方）：`Queue` 新增 `first_doc_approved` / `id_front_photo` 与 PC 页面读取字段逐字对齐；`id_photos` 既有分组字段与弹窗消费不变；`/users/me` 既有 `id_verify_status`/`face_verified`/`id_photo_other_*` 字段消费不变。
  - Contract A（写 ≡ 读）：审核门禁只读第一证件派生状态，不写新字段；不新增迁移/模型/表列；`second_doc` 状态读写仍走既有 `face_capture_batches` 与 `users.id_photo_other_verified`。
  - Contract S（结构兼容）：仅 API 响应新增布尔/字符串字段（向后兼容，旧客户端忽略）；无 DB 结构变化；存量 pending 行不加迁移，按运行时派生自动进入/退出等待态。
- **工具盲区与 preflight**：
  1. 静态 `grep` 不能替代真实 DOM 渲染：PC 由 R2 headless Chromium 真实点击（等待行/开始审核→审核框→拒绝→驳回框）+ #3826 现行 node 回归 7 文件断言，移动端由 R3 Vitest `render(`/`fireEvent` 真实渲染+全量 `npm run smoke`；
  2. weapp 产物探针由 R5 `npm run build:weapp` + `dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 标签扫描承担；不代替真机验收（真机/部署回执属验收阶段人工侧，Out of Scope）；
  3. `go test`/Chromium/ESLint/`vite build`/`build:weapp` 为重命令，`/work` 经 `heavy-run.sh --scope host` 单条持锁；本轮 `/analyze` 未执行；
  4. Node 22 / Chromium / PG 测试库缺失 → exit 2 基础设施失败，不得降级 PASS；
  5. 证据首行 provenance（`dirty=false`）由 `verify_lib_provenance 3825` 生成，末行 `RESULT: PASS` 由 `verify_lib_finish 3825 --dir docs/evidence/3825` 按合同对账生成；fix commit 后于干净工作树运行。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端第一证件前置门禁 + 队列状态/正面对比字段 + 既有 face-review 回归（Go 定向真实 handler 用例） | `backend/handlers/face_review.go`、`backend/handlers/second_doc_first_doc_gate_3825_test.go`、`backend/handlers/face_review_notify_3545_test.go`、`backend/handlers/second_doc_3518_test.go`、`backend/handlers/second_doc_type_3562_test.go`、`backend/handlers/face_review_second_doc_3604_test.go`、`backend/handlers/face_review_second_doc_type_3828_test.go` | `bash scripts/verify-3825.sh r1`（`GET /api/admin/face-review/queue` + `POST /api/admin/face-review/:batchId` 真实 gin handler + `testfixtures.SetupTestDB`） | 第一证件 none/uploaded/pending_review/rejected/verified × second_doc approve/reject；队列字段；通过后既有 approve/reject 回归 | Go（真实 handler + 测试库） | 队列对 4 种未通过态 `first_doc_approved=false`、verified 为 true；`second_doc` 返回 `id_front_photo` 为正面解析 URL（不含反面）；未通过态 approve/reject 均 409 + code 40902 + reasons `first_doc_not_approved`，批次保持 pending、零审计、零通知；verified 后既有 approve/reject 成功且既有类型/文案/快照/通知回归通过；`R1_GO_BUILD_EXIT=0`、`R1_GO_TEST_EXIT=0`、`R1_TESTS_RAN=1`、`R1_QUEUE_FALSE_NONE=1`、`R1_QUEUE_FALSE_UPLOADED=1`、`R1_QUEUE_FALSE_PENDING=1`、`R1_QUEUE_FALSE_REJECTED=1`、`R1_QUEUE_TRUE_VERIFIED=1`、`R1_QUEUE_FRONT_PHOTO_OK=1`、`R1_REVIEW_APPROVE_BLOCKED_409=1`、`R1_REVIEW_REJECT_BLOCKED_409=1`、`R1_BLOCK_CODE_40902=1`、`R1_BLOCK_BATCH_PENDING=1`、`R1_BLOCK_NO_SIDE_EFFECT=1`、`R1_VERIFIED_APPROVE_OK=1`、`R1_VERIFIED_REJECT_OK=1`、`R1_REGRESSION_FACE_REVIEW_EXIT=0`、`R1_REGRESSION_3828=1` | `bash scripts/verify-3825.sh r1` → `docs/evidence/3825/R1-backend-gate.txt` |
| R2 PC 实名审核队列等待态真实 DOM（合并后「开始审核→审核框→驳回框」）+ 审核框/驳回框身份证正面对比 + #3826 现行 node 回归 | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`、`scripts/verify-3825-pc.mjs`、`scripts/verify-3825.sh` | `bash scripts/verify-3825.sh r2`（esbuild 打包真实 FaceReviewPage/Modals → headless Chromium 真实 DOM + mock API；并运行 `cd frontend-pc && node --test tests/faceReviewStart-3826.test.mjs tests/faceReviewKind.test.mjs tests/faceReviewCheck-3298.test.mjs tests/faceReviewCheck-3547.test.mjs tests/faceReviewSecondDoc-3604.test.mjs tests/faceReviewTarget-3603.test.mjs tests/faceReviewWiring-3298.test.mjs`） | second_doc `first_doc_approved=false` 行；`first_doc_approved=true` 行；满足行点「开始审核」→审核对话框（拒绝/通过）→点拒绝叠出驳回框；#3826 7 文件回归 | PC（真实 DOM + node 回归） | 等待行操作列无「开始审核」按钮（无任何行内操作按钮）且显示「等待身份证照审核结果」；满足行有唯一「开始审核」按钮，点击打开审核框（框内「拒绝」「通过」）；审核框与叠出的驳回框均显示「身份证正面」+「第二证件照」比对（含正面 img/占位、不出现反面标签/资料）；#3826 node 回归 7 文件全绿且 exit 0（其中 `faceReviewSecondDoc-3604.test.mjs` 的 Go 源码解析 helper 已适配动态 `label + "..."` 求值，词表逐字比对不变）；无 JS 错误；`R2_PC_DOM_EXIT=0`、`R2_WAITING_NO_START_BUTTON=1`、`R2_WAITING_COPY=1`、`R2_VERIFIED_START_BUTTON=1`、`R2_START_OPENS_REVIEW_MODAL=1`、`R2_REVIEW_MODAL_DECISION_BUTTONS=1`、`R2_APPROVE_COMPARE_FRONT=1`、`R2_REJECT_COMPARE_FRONT=1`、`R2_COMPARE_NO_BACK_OR_OTHER=1`、`R2_REGRESSION_3826_FILES=7`、`R2_REGRESSION_3826_EXIT=0`、`R2_NO_JS_ERRORS=1` | `bash scripts/verify-3825.sh r2` → `docs/evidence/3825/R2-pc-dom.txt` |
| R3 移动端编辑资料第一证件未通过引导/等待文案 + 既有第二证件状态回归（含 #3823/#3518/#3562，`render(`/`fireEvent` + 全量 smoke） | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-first-doc-gate-3825.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx` | `bash scripts/verify-3825.sh r3`（Vitest jsdom + `@testing-library/react` `render(`/`fireEvent`/`screen`；H5 与 weapp mock 状态各跑；既有 `second-doc-interaction-3823.test.jsx`/`second-doc-type-3562.test.jsx`/`second-doc-resubmit-3518.test.jsx`；全量 `npm run smoke`） | `id_verify_status` = none/uploaded/pending_review/rejected/verified；`id_photo_other_status` = pending/rejected/approved；H5/weapp 共享组件；#3823 驳回重提/类型解耦保留（其中两个驳回重提用例按 D8 第 8 项补第一证件已通过夹具）；基线 #3765 AccountSelect 标题 + 返回 path/extraRoutes 期望更新 | 移动端（H5 + weapp jsdom 渲染） | 未通过态显示「请先提交身份证照并完成实名认证」；pending + 未通过显示「等待身份证照审核结果」；verified 隐藏引导且显示既有「第二证件照审核中/已认证/驳回重提」；既有 #3518/#3562/#3823 第二证件测试通过（#3823 驳回态隐藏旧缩略图/类型保留等不回归，两个驳回重提用例在 verified 夹具下继续断言「第二证件照审核中」）；全量 `npm run smoke` 真实 0 failed（含 #3765 标题与返回 path 期望更新，不使用 baseline-known-failure 放行）；`R3_TARGET_TEST_EXIT=0`、`R3_SMOKE_EXIT=0`、`R3_GUIDANCE_NONE=1`、`R3_GUIDANCE_UPLOADED=1`、`R3_GUIDANCE_PENDING=1`、`R3_GUIDANCE_REJECTED=1`、`R3_WAITING_COPY=1`、`R3_GUIDANCE_HIDDEN_VERIFIED=1`、`R3_EXISTING_SECOND_DOC_TESTS_EXIT=0`、`R3_NO_JS_ERRORS=1` | `bash scripts/verify-3825.sh r3` → `docs/evidence/3825/R3-mobile-render.txt` |
| R4 文档先行同步（cases / api / ui 与 #3826/#3823 合并口径一致，evidence_type: static） | `docs/cases/id-photos.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3825.sh r4`（只读文档静态审计） | 修后工作树 | 文档（静态） | cases 含第一证件前置/PC 等待行无「开始审核」+等待文案/移动端引导/审核框与驳回框身份证正面对比/存量 pending 规则，并保留 #3826「开始审核→审核对话框→驳回对话框」与 #3823 条款；api 含队列 `first_doc_approved`/`id_front_photo` 与审核 409/40902 门禁并保留 #3828/#3823 语义；ui 含 PC 等待行无「开始审核」/审核框与驳回框比对/移动端引导与等待文案，并保留 #3826 流程与 #3823 交互；`R4_DOC_AUDIT_EXIT=0`、`R4_CASES_PREREQ=1`、`R4_CASES_PC_WAIT_COPY=1`、`R4_CASES_MOBILE_GUIDANCE=1`、`R4_CASES_COMPARE_FRONT=1`、`R4_CASES_LEGACY_PENDING=1`、`R4_API_QUEUE_FIELDS=1`、`R4_API_REVIEW_GATE_409=1`、`R4_UI_QUEUE_WAIT=1`、`R4_UI_POPUP_COMPARE_FRONT=1`、`R4_UI_MOBILE_GUIDANCE=1` | `bash scripts/verify-3825.sh r4` → `docs/evidence/3825/R4-docs.txt` |
| R5 PC/移动端 ESLint + 构建 + weapp 原生 HTML 标签探针（evidence_type: static） | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3825.sh r5`（Node 22 ESLint + PC `vite build` + mobile `npm run build` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树 | PC + H5 + weapp（lint/build/产物探针） | PC ESLint errorCount=0 且 exit 0、`vite build` exit 0 且 `dist/index.html` 存在；mobile 修改文件 ESLint 0 error；`npm run build`（H5）与 `npm run build:weapp` exit 0；weapp wxml（排除 `base.wxml`）无原生 HTML 交互/媒体标签；`R5_PC_ESLINT_EXIT=0`、`R5_PC_ESLINT_ERRORS=0`、`R5_PC_BUILD_EXIT=0`、`R5_PC_BUILD_INDEX=1`、`R5_MOBILE_ESLINT_EXIT=0`、`R5_MOBILE_H5_BUILD_EXIT=0`、`R5_WEAPP_BUILD_EXIT=0`、`R5_WEAPP_NO_RAW_HTML=1` | `bash scripts/verify-3825.sh r5` → `docs/evidence/3825/R5-build-lint.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go 定向真实 handler/测试库用例（`-run` 定向 + 既有 face-review/second_doc 回归；不全量） |
| R2 | e2e | headless Chromium 真实 DOM 渲染/点击/弹窗（合并后开始审核→审核框→驳回框）+ #3826 现行 node 回归 7 文件 |
| R3 | render | Vitest jsdom + `@testing-library/react` `render(`/`fireEvent`/`screen` 真实渲染 + 全量 `npm run smoke` |
| R4 | static | 只读文档静态断言（cases/api/ui 口径） |
| R5 | static | ESLint + PC/H5/weapp 构建 + wxml 原生标签探针（无业务 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 测试 DB 建用户：第一证件状态分别造 `none`（无照片）/`uploaded`（有照片无 face_verified 无批次）/`pending_review`（有 pending 人脸批次）/`rejected`（有 rejected 人脸批次）/`verified`（正反面+face_verified=true）；每用户带 `id_photo_other` 与 pending `second_doc` 批次；另建 operator；对每种状态发 approve 与 reject 请求；另含既有 #3828 `TestFaceReviewSecondDocType3828_NotifyMatrix` 夹具（`seedFaceReview3828User` 调整为第一证件已通过：正反面 + `FaceVerified: true`）验证类型通知文案 | `bash scripts/verify-3825.sh r1`（真实 `FaceReviewHandler.Queue` + `FaceReviewHandler.Review` + gin 路由 + `testfixtures.SetupTestDB`） | `docs/evidence/3825/R1-backend-gate.txt`（文本：provenance + token + RESULT） |
| R2 | 真实 FaceReviewPage + FaceReviewModals esbuild bundle（合并 #3826 后）；mock 队列含 `second_doc first_doc_approved=false` 与 `=true` 两行（含 `id_front_photo`、`id_photos`）及非 second_doc 行；mock 历史/审核 API；Chromium：等待行断言无「开始审核」+等待文案，满足行点「开始审核」打开 `FaceReviewReviewModal`（框内「拒绝」「通过」），点「拒绝」叠出 `FaceReviewRejectModal` 并断言两框均渲染 `SecondDocCompare`；另跑 #3826 现行 node 回归 7 文件 | `bash scripts/verify-3825.sh r2`（headless Chromium `--dump-dom` 真实 DOM 交互 + `cd frontend-pc && node --test ...` 7 文件回归） | `docs/evidence/3825/R2-pc-dom.txt`（文本） |
| R3 | 真实 `EditProfile.jsx` 经 `render(` 渲染；mock `/users/me` 的 `id_verify_status` × `id_photo_other_status` 矩阵；H5/weapp 环境状态各跑；`fireEvent` 触发既有重提/保存流；基线 #3765 测试期望标题翻转为 `选择登录点` 后全量 smoke 运行 | `bash scripts/verify-3825.sh r3`（Vitest jsdom + 全量 `npm run smoke`，无 baseline 放行） | `docs/evidence/3825/R3-mobile-render.txt`（文本） |
| R4 | 修后 `docs/cases/id-photos.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3825.sh r4`（只读静态审计） | `docs/evidence/3825/R4-docs.txt`（文本） |
| R5 | 修后 PC/移动端源文件 + 可用 `node_modules` + Node 22 | `bash scripts/verify-3825.sh r5`（ESLint + PC/H5/weapp 构建 + wxml 探针，经 heavy-run） | `docs/evidence/3825/R5-build-lint.txt`（文本） |

### Assertions

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3825`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3825 --dir docs/evidence/3825` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **R1**：队列对 none/uploaded/pending_review/rejected 四种状态 `first_doc_approved=false`、verified 为 true；second_doc 行 `id_photos` 仍只含第二证件照且 `id_front_photo` 为 front URL（测试断言不等于 back/other URL）；未通过态 approve 与 reject 均 HTTP 409 + body `code=40902` + `data.reasons` 含 `first_doc_not_approved`，批次仍 pending，audit_logs/notifications 无新增，用户 `id_photo_other_verified`/`face_verified` 不变；verified 后既有 approve/reject 成功，既有 face-review/second_doc 定向回归 exit 0（回归 `-run` 含 `TestFaceReviewSecondDocType3828_`，其中 `TestFaceReviewSecondDocType3828_NotifyMatrix` 6 子用例在夹具第一证件已通过后通过，`R1_REGRESSION_3828=1`）。
- **R2**：真实 DOM 中 `first_doc_approved=false` 的 `second_doc` 行无「开始审核」按钮（操作列无任何按钮）且出现文本「等待身份证照审核结果」；`first_doc_approved=true` 行有唯一「开始审核」按钮，点击打开 `FaceReviewReviewModal` 且框内可见「拒绝」「通过」；审核框与叠出的驳回框均出现 `身份证正面` 标签与正面图/占位、`第二证件照` 标签，且不出现 `证件照反面` 或把反面作为比对；#3826 现行 node 回归 7 文件全绿且 exit 0（`R2_REGRESSION_3826_FILES=7`、`R2_REGRESSION_3826_EXIT=0`；其中 `faceReviewSecondDoc-3604.test.mjs` 的 `backendSecondDocCopy` 对动态 `label + "..."` 求值展开为 `[第二证件, guidance]` 后与前端词表逐字一致）。
- **R3**：`render(` 渲染后 `id_verify_status` 为 none/uploaded/pending_review/rejected 时均可见「请先提交身份证照并完成实名认证」；`id_photo_other_status=pending` 且未通过时可见「等待身份证照审核结果」；verified 时引导文本不可见且 pending 显示「第二证件照审核中」；H5 与 weapp mock 状态下文案一致；既有 #3518/#3562/#3823 第二证件测试通过（含 #3823 驳回重提/类型解耦；两个驳回重提用例在 D8 第 8 项 verified 夹具下继续断言「第二证件照审核中」且断言逐字不变）；全量 `npm run smoke` 真实 exit 0 且 0 failed（含 #3765 AccountSelect 标题期望 `选择登录点` 及返回 path/extraRoutes 配套；`verify-3825.sh` r3 不得再使用 baseline-known-failure 放行）。
- **R4**：`docs/cases/id-photos.md` 含第一证件前置、PC 等待行无「开始审核」+「等待身份证照审核结果」、小程序「请先提交身份证照并完成实名认证」、审核框与驳回框身份证正面对比、存量 pending 规则关键词，并保留 #3826 开始审核流程与 #3823 条款；`docs/spec/api/api.md` 含 `first_doc_approved`、`id_front_photo`、`40902`、`first_doc_not_approved` 并保留 #3828/#3823 语义；`docs/spec/ui/ui.md` 含等待态无「开始审核」、审核框/驳回框身份证正面对比、移动端引导与等待文案，并保留 #3826 流程。
- **R5**：PC ESLint `errorCount=0` 且 exit 0；`vite build` exit 0 且 `frontend-pc/dist/index.html` 存在；mobile 修改文件 ESLint 0 error；`npm run build` 与 `npm run build:weapp` exit 0；`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 输出为空（脚本记录 `R5_WEAPP_NO_RAW_HTML=1`）。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → pre-ready P20 判红（本单不跑全量套件）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3825.sh r1` | `docs/evidence/3825/R1-backend-gate.txt` | exit 0；首行 provenance；`R1_GO_BUILD_EXIT=0` `R1_GO_TEST_EXIT=0` `R1_TESTS_RAN=1` `R1_QUEUE_FALSE_NONE=1` `R1_QUEUE_FALSE_UPLOADED=1` `R1_QUEUE_FALSE_PENDING=1` `R1_QUEUE_FALSE_REJECTED=1` `R1_QUEUE_TRUE_VERIFIED=1` `R1_QUEUE_FRONT_PHOTO_OK=1` `R1_REVIEW_APPROVE_BLOCKED_409=1` `R1_REVIEW_REJECT_BLOCKED_409=1` `R1_BLOCK_CODE_40902=1` `R1_BLOCK_BATCH_PENDING=1` `R1_BLOCK_NO_SIDE_EFFECT=1` `R1_VERIFIED_APPROVE_OK=1` `R1_VERIFIED_REJECT_OK=1` `R1_REGRESSION_FACE_REVIEW_EXIT=0` `R1_REGRESSION_3828=1`；末行 `RESULT: PASS` | 19 个 token 取断言列值 | 未通过态 approve/reject 仍 200 或批次被改 → 对应 BLOCKED token 为 0；错误码非 40902 → `R1_BLOCK_CODE_40902=0`；失败路径写审计/通知或改用户态 → `R1_BLOCK_NO_SIDE_EFFECT=0`；队列对未通过态返回 true 或 verified 返回 false → 对应 QUEUE token 为 0；`id_front_photo` 缺失或等于反面/其他 → `R1_QUEUE_FRONT_PHOTO_OK=0`；既有回归坏 → `R1_REGRESSION_FACE_REVIEW_EXIT` 非 0；#3828 夹具未翻转（仍 `face_verified=false`）→ `TestFaceReviewSecondDocType3828_NotifyMatrix` 6 子用例 409 FAIL，`R1_REGRESSION_3828=0` 且 `R1_REGRESSION_FACE_REVIEW_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3825.sh r2` | `docs/evidence/3825/R2-pc-dom.txt` | exit 0；首行 provenance；`R2_PC_DOM_EXIT=0` `R2_WAITING_NO_START_BUTTON=1` `R2_WAITING_COPY=1` `R2_VERIFIED_START_BUTTON=1` `R2_START_OPENS_REVIEW_MODAL=1` `R2_REVIEW_MODAL_DECISION_BUTTONS=1` `R2_APPROVE_COMPARE_FRONT=1` `R2_REJECT_COMPARE_FRONT=1` `R2_COMPARE_NO_BACK_OR_OTHER=1` `R2_REGRESSION_3826_FILES=7` `R2_REGRESSION_3826_EXIT=0` `R2_NO_JS_ERRORS=1`；末行 `RESULT: PASS` | 12 个 token 取断言列值（文件数=7） | 等待行仍渲染「开始审核」按钮 → `R2_WAITING_NO_START_BUTTON=0`；缺等待文案 → `R2_WAITING_COPY=0`；满足行无「开始审核」→ `R2_VERIFIED_START_BUTTON=0`；点击未打开审核框或框内缺拒绝/通过 → `R2_START_OPENS_REVIEW_MODAL=0` 或 `R2_REVIEW_MODAL_DECISION_BUTTONS=0`；审核框/驳回框缺身份证正面或错展反面/其他 → 对应 COMPARE token 为 0；#3826 node 回归任一失败或退出非 0 → `R2_REGRESSION_3826_FILES` 小于 7 或 `R2_REGRESSION_3826_EXIT` 非 0（含 `faceReviewSecondDoc-3604.test.mjs` helper 未适配动态 `label + "..."` → 第 19 项 FAIL → exit 非 0）；JS 错误 → `R2_NO_JS_ERRORS=0` | dev |
| R3 | `bash scripts/verify-3825.sh r3` | `docs/evidence/3825/R3-mobile-render.txt` | exit 0；首行 provenance；`R3_TARGET_TEST_EXIT=0` `R3_SMOKE_EXIT=0` `R3_GUIDANCE_NONE=1` `R3_GUIDANCE_UPLOADED=1` `R3_GUIDANCE_PENDING=1` `R3_GUIDANCE_REJECTED=1` `R3_WAITING_COPY=1` `R3_GUIDANCE_HIDDEN_VERIFIED=1` `R3_EXISTING_SECOND_DOC_TESTS_EXIT=0` `R3_NO_JS_ERRORS=1`；末行 `RESULT: PASS` | 10 个 token 取断言列值 | 任一未通过态缺引导 → 对应 GUIDANCE token 为 0；pending 缺等待文案 → `R3_WAITING_COPY=0`；verified 仍显示引导 → `R3_GUIDANCE_HIDDEN_VERIFIED=0`；既有测试/smoke 坏 → 对应 `*_EXIT` 非 0（含 #3823 两个驳回重提用例夹具未补 `verified` → 仍断言「第二证件照审核中」而失败）；全量 smoke 出现任何失败（含 #3765 标题/返回 path 未对齐）→ `R3_SMOKE_EXIT` 非 0（禁止 baseline-known-failure 放行）；渲染崩溃/JS 错误 → `R3_NO_JS_ERRORS=0` | dev |
| R4 | `bash scripts/verify-3825.sh r4` | `docs/evidence/3825/R4-docs.txt` | exit 0；首行 provenance；`R4_DOC_AUDIT_EXIT=0` `R4_CASES_PREREQ=1` `R4_CASES_PC_WAIT_COPY=1` `R4_CASES_MOBILE_GUIDANCE=1` `R4_CASES_COMPARE_FRONT=1` `R4_CASES_LEGACY_PENDING=1` `R4_API_QUEUE_FIELDS=1` `R4_API_REVIEW_GATE_409=1` `R4_UI_QUEUE_WAIT=1` `R4_UI_POPUP_COMPARE_FRONT=1` `R4_UI_MOBILE_GUIDANCE=1`；末行 `RESULT: PASS` | 11 个 token 取断言列值 | 任一文档缺对应口径 → 对应 token 0；审计脚本异常 → `R4_DOC_AUDIT_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3825.sh r5` | `docs/evidence/3825/R5-build-lint.txt` | exit 0；首行 provenance；`R5_PC_ESLINT_EXIT=0` `R5_PC_ESLINT_ERRORS=0` `R5_PC_BUILD_EXIT=0` `R5_PC_BUILD_INDEX=1` `R5_MOBILE_ESLINT_EXIT=0` `R5_MOBILE_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_NO_RAW_HTML=1`；末行 `RESULT: PASS` | 8 个 token 取断言列值 | PC ESLint 有 error/非 0 → 对应 token 失配；PC/H5/weapp 构建失败 → 对应 `*_BUILD_EXIT` 非 0 或 `R5_PC_BUILD_INDEX=0`；wxml 含原生 HTML 标签 → `R5_WEAPP_NO_RAW_HTML=0`；mobile ESLint 非 0 → `R5_MOBILE_ESLINT_EXIT` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3825/R1-backend-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3825/R2-pc-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3825/R3-mobile-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3825/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3825/R5-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | 第一证件「审核通过」唯一判定 = `deriveIdVerifyStatus == verified`（正反面齐全 + `face_verified=true`）；`none`/`uploaded`/`pending_review`/`rejected` 均非通过；Queue 与 Review 复用同一派生 | Architect 已锁定 |
| D2 | `second_doc` 的 approve/reject 在第一证件非 verified 时统一返回 HTTP 409 + `code=40902` + `message=请先完成身份证照审核后再审核第二证件` + `data.reasons=[first_doc_not_approved]`，零写入/零审计/零通知；仅 second_doc 受限；通过后既有逻辑不变 | Architect 已锁定 |
| D3 | 队列新增 `first_doc_approved`（始终序列化布尔）与 `id_front_photo`（仅 second_doc 且 front 非空时解析 URL）；`id_photos` 既有分组不变；不新增反面/其他素材字段 | Architect 已锁定 |
| D4 | PC（合并 #3826 后）等待行严格按 `kind==='second_doc' && first_doc_approved===false` 不渲染「开始审核」按钮并显示「等待身份证照审核结果」；满足行保持唯一「开始审核」→`FaceReviewReviewModal`（拒绝/通过）→拒绝叠驳回框；`second_doc` 审核框与叠出的驳回框均渲染 `SecondDocCompare`「身份证正面 + 第二证件照」比对，缺失正面占位；不展示反面/其他 | Architect 已锁定 |
| D5 | 移动端共享 `EditProfile.jsx`（H5/weapp 同源，合并 #3823 后 union）在 `id_verify_status !== verified` 显示「请先提交身份证照并完成实名认证」，pending 且未通过显示「等待身份证照审核结果」；保留 #2039/#3518/#3562/#3823 上传/重提/类型解耦门禁与 `otherRejected` 行为 | Architect 已锁定 |
| D6 | 文档先行：先更新 `docs/cases/id-photos.md`，同步 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`，再改代码 | Architect 已锁定 |
| D7 | 存量 pending `second_doc` 且第一证件未通过：不迁移、不自动驳回、不隐藏；PC 无按钮显示等待文案、服务端禁审；第一证件通过后同一 pending 行自动恢复可审；第一证件后续失效时自动回到等待态 | Architect 已锁定 |
| D8 | 既有测试断言翻转仅限 D8 登记的夹具/断言（后端第一证件已通过态与 `face_verified` 保持 true，含并发合入的 `face_review_second_doc_type_3828_test.go` `seedFaceReview3828User` `FaceVerified: false` → `true`；`h5-page-header-pages-3765.test.jsx:59` 基线漂移期望 `选择账户` → `选择登录点` 且 `back.path='/profile'`、第 103 行 `page.back.path || '/'`；`frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs` 仅适配 Go 源码解析 helper 求值动态 `label + "..."`；`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx` 仅两个驳回重提用例 `meData` 补 `face_verified: true, id_verify_status: 'verified'`）；其余既有断言/#3826 现行 node 回归 7 文件/#3823 既有测试其余断言保持通过；不修改 `faceReviewCheck.js`/`faceReviewKind.js` 既有校验与文案词表，不修改 AccountSelect 生产代码；历史 `scripts/verify-3298/3518/3519/3548/3560/3562/3603.mjs` 与 `verify-3604.mjs` 按 #3826 D8 冻结不修改/不重跑 | Architect 已锁定 |
| D9 | `enhancement` / `code:cross-platform` 为未知 checks 标签，内联覆盖对应检查面（不打开未选模块） | Architect 已锁定 |
| D10 | 单一权威：`target_semantics`（本单目标口径：第二证件审核必须晚于第一证件 verified）；既有 #2039/#3518/#3562/#3604 行为为兼容保持项；不混用 historical_baseline 作为目标 | Architect 已锁定 |
| D11 | Owner 豁免（UI static exemption）：R5 行组件列含 `FaceReviewModals.jsx` 被 pre-ready P16 识别为 UI 行，但 R5 仅覆盖 ESLint / PC Vite 构建 / H5 与 weapp 构建 / wxml 原生 HTML 产物探针，无业务 UI 行为声称；UI 可观察行为由 R2（真实 Chromium DOM）与 R3（`render(`/`fireEvent`）承担，R5 保留 `evidence_type: static` 并适用静态豁免 | Architect/Owner 已锁定 |
| D12 | 基线漂移测试 `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59`（#3765）期望 `选择账户` 与 #3792 后 `frontend-mobile/src/pages/AccountSelect.jsx:127` 实际标题 `选择登录点` 不一致：纳入本单 Files 与旧断言翻转，仅改测试期望为 `选择登录点`，并同文件第 59 行 `back` 登记 `path: '/profile'`、第 103 行 `extraRoutes` 使用 `page.back.path || '/'`（对齐 `AccountSelect` 的 `onBack={() => navigate('/profile')}`，不改生产代码）；`scripts/verify-3825.sh` r3 移除 `baseline-known-failure` 放行，`R3_SMOKE_EXIT` 只取全量 `vitest run` 真实退出码 | Architect 已锁定 |
| D13 | `/work` 的 Work Summary 必须含 `### 契约三向核对`（Plan/API ↔ docs ↔ handler/frontend）以通过 pre-ready P7；pre-ready `--affected-cmd` 跑 Go 定向测试时须带既有测试库环境变量（避免 P4 缺 env 失败） | Architect 已锁定 |
| D14 | 并发合入 `origin/develop`（含 #3826 `e54385417`、#3823 `0bb8c7a92`、#3828 `f6699bbda`）后 6 个冲突文件（`docs/cases/id-photos.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/pages/admin/face-review/index.jsx`）按变更设计 D14 union 表合并：同时保留 #3826 开始审核→审核框→驳回框与 #3823 类型解耦/驳回重提，叠加 #3825 等待态/正面对比/引导/门禁；禁止整文件 ours 覆盖；回归证据 = R2 #3826 node 7 文件+DOM、R3 #3823/#3518/#3562+全量 smoke、R1 #3828 夹具翻转 6 子用例 | Architect 已锁定 |
| D15 | `frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs` 的 `backendSecondDocCopy` helper 适配 #3828 后的动态 `secondDocRejectCodeText(label, code)`：对 `return <expr>, <expr>` 以 `label='第二证件'` 求值展开为 `[label, guidance]`，继续与前端 `SECOND_DOC_REJECT_CODE_LABELS` 逐字比对；禁止修改业务断言/前端词表/#3828 生产代码 | Architect 已锁定 |
| D16 | `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx` 仅 H5/weapp 两个驳回重提用例的 `meData` 补 `face_verified: true, id_verify_status: 'verified'`（断言逐字不变）；其余用例保持不变 | Architect 已锁定 |

## Out of Scope

- 不改第二证件上传前置（#2039 仅校验正反面已上传）、不改注册页/注册核身队列与补建批次逻辑、不新增/删除移动端上传或重提入口（#3823 交互保持）；不重做 #3517/#3562/#3604 既有能力；不重做 #3826 的「开始审核 → 审核对话框（拒绝/通过）→ 拒绝叠驳回框」交互（仅叠加 #3825 等待态与 `SecondDocCompare`）。
- 不新增数据库迁移/表/列/模型字段（`first_doc_approved` 运行时派生；`id_front_photo` 运行时解析 URL）；不自动驳回/迁移存量 pending `second_doc` 批次。
- 不新增业务错误码（复用 40902）、不新增/修改路由与权限中间件、不修改其他审核接口（history/user batches）响应结构。
- 不修改其他 PC/移动端页面；不修改 `docs/cases/h5-weapp-differences.md`（H5/weapp 同源同文案，无两端差异）；不做真机截图/生产部署回执（属验收阶段人工侧）。
- 不跑全量 `go test ./...` / 全量批次 gate（R1 定向 + 既有 face-review/second_doc 回归；R2 #3826 现行 node 7 文件回归 + 本单合并后 DOM harness；R3 全量移动端 smoke；R5 本单相关 ESLint/构建/weapp 探针；全量由父/批次 gate 承担）；不修改/不重跑冻结历史 `scripts/verify-3298/3518/3519/3548/3560/3562/3603.mjs` 与 `verify-3604.mjs` 及其历史 `docs/evidence/<历史单>/**`。

### Workload

- Size: M
- Basis: 后端 1 个实现文件 + 5 个既有测试文件夹具/断言更新（含并发合入 #3828 的 `face_review_second_doc_type_3828_test.go`）+ 1 个新测试文件；PC 2 个实现文件（在 #3826 合并后 UI 上叠加）+ 1 个 DOM harness 脚本（适配开始审核→审核框→驳回框）+ 1 个既有 node 测试 Go 源码解析 helper 适配（`faceReviewSecondDoc-3604.test.mjs`）；移动端 1 个共享实现文件（与 #3823 union 合并）+ 1 个组件测试 + 1 个既有 #3823 测试两用例夹具适配（`second-doc-interaction-3823.test.jsx`）+ 1 个基线漂移测试标题/返回 path 期望更新（#3765）；3 份文档（cases/api/ui，与 #3826/#3823 union 合并）；1 个证据 runner + 5 份持久产物 + evidence.json + pre-ready gate；无迁移/新表/新路由/新依赖。
- Confidence: high（所有入口、派生函数、现有测试夹具与 harness 均已在只读核对中定位；实现边界清晰；真机/部署回执不在本单）。

### Files（变更文件清单）

实现：

- `backend/handlers/face_review.go`
- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `frontend-pc/src/components/FaceReviewModals.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`

文档：

- `docs/cases/id-photos.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

测试：

- `backend/handlers/second_doc_first_doc_gate_3825_test.go`
- `backend/handlers/face_review_notify_3545_test.go`
- `backend/handlers/second_doc_3518_test.go`
- `backend/handlers/second_doc_type_3562_test.go`
- `backend/handlers/face_review_second_doc_3604_test.go`
- `backend/handlers/face_review_second_doc_type_3828_test.go`
- `frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`
- `frontend-mobile/scripts/page-smoke/second-doc-first-doc-gate-3825.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`
- `scripts/verify-3825-pc.mjs`
- `scripts/verify-3825.sh`

证据产物：

- `docs/evidence/3825/plan.md`
- `docs/evidence/3825/R1-backend-gate.txt`
- `docs/evidence/3825/R2-pc-dom.txt`
- `docs/evidence/3825/R3-mobile-render.txt`
- `docs/evidence/3825/R4-docs.txt`
- `docs/evidence/3825/R5-build-lint.txt`
- `docs/evidence/3825/evidence.json`
- `docs/evidence/3825/pre-ready-3825.json`

*Model: DeepSeek V4.1 Flash 1214*





