## Accepted Plan (Rev 1)

Issue: #3486 — [Follow-up][UX] 实名认证：未上传身份证仍显示核身面板，待审核被误报为审核未通过
Checks-Index: v1

Tags: code:go, code:js, doc

> 来源：Issue 正文（4 条现象 + 4 条验收 + 不回退约束）+ 本轮只读代码核对（`git grep` / `git show` / 只读 `SELECT`）+ `scripts/select-checks.sh` 选中模块（`light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`；`WARN:CHECK_CAP dropped=...` 为选择器 cap 截断，非错误）。
> `[Core Update Required]`：本单需同步 `docs/spec/ui/ui.md`（编辑资料页实名区块状态化口径、核身页取数失败文案/分行）与 `docs/spec/api/api.md`（`GET /api/users/me` 新增派生字段 `id_verify_reject_reason`），均属 `AGENTS.md` `## Core Documents` 定义的核心文档；详见 `## Core Update`。
> 未选中的检查模块按 `SKIP:CHECK_NOT_SELECTED <module>` 处理，以内联最小步骤承担（见 `## Input Truth & Tool Preflight` 末段），不额外打开未选中模块。
> **light 边界**：本轮 `/analyze` 仅使用只读命令（`gh` / `git show|log|grep` / `grep` / `sed` / 只读 SQL `SELECT`）；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree。行为与渲染证据（R1–R8）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，`origin/develop` 当前代码）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| Issue 回测环境缺少 #3314 | Issue 正文环境 `v1.0.d3ad16a9c`；`git merge-base --is-ancestor 02a73c69b d3ad16a9c` 为假 | #3314（`02a73c69b`，`d3ad16a9c` 之后合入 develop）已让五态派生排除 `kind=second_doc`；回测构建未含该修复，故该账号较旧的 `second_doc rejected` 批次被派生成 `rejected`，页面显示红色「审核未通过」 |
| 当前 develop 五态派生已排除 `second_doc` | `backend/handlers/face_verify_status.go:15-18`、`:49-75` | 本单保留该语义并补回归断言（R1/R2）；不得回退 |
| `GET /api/users/me` 只返回 `id_verify_status`，**不返回驳回原因** | `backend/handlers/user_staff.go:1979`（仅 `deriveIdVerifyStatus`）；`docs/spec/ui/ui.md` §2.6.2a 已要求 rejected 展示「驳回原因」 | 拒绝原因只在 `GET /api/user/face-capture/status` 的 `latest_batch.reject_reason` 中；EditProfile/FaceVerify 均不消费该接口，导致 rejected 态无法显示原因 |
| 五态派生函数只有状态、没有原因 | `backend/handlers/face_verify_status.go:38-75` | 单次查询 `models.FaceCaptureBatch` 后丢弃 `RejectReason`；需要同一查询返回 `(status, rejectReason)` 避免两处查询口径分叉 |
| EditProfile 缺正反面仍渲染实名面板 + 自指按钮 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:293-338`（`none` 分支 `:313-319` 的 `onClick={goIdPhotoSection}`） | 当前 `idVerifyStatus === 'none'` 分支渲染「请先上传身份证照片」+ 全宽按钮「去上传身份证 👉」，点击仅滚到**本页**证件照区（`:49-55`）——正是 Issue 现象 2 的自指按钮 |
| EditProfile 上传证件照后不刷新 `idVerifyStatus` | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:64-110`（`fetchUser` 仅挂载 + `useDidShow` 触发）、`:277-284`（`onChange` 只设 URL 状态） | 同页上传成功后仍停留在挂载时的旧状态（`none`/旧 `rejected`），直到离开再返回；导致「正反面上传后再出现核身入口」不成立、且看到过期的错误态 |
| FaceVerify 取数失败文案与排版 | `frontend-mobile/src/pages/FaceVerify.jsx:103-105`（toast）、`:569-584`（状态条「加载失败，请重试」+ `marginTop: 8` 重试 View） | 需求明确「加载失败，请稍后重试」+ 文案与重试入口分行；当前标题/正文/重试挤在同一状态条内（#3314 补了 `display:'block'`，但未改文案、重试入口仍紧贴） |
| FaceVerify rejected 只有通用红字、无原因/无重试引导 | `frontend-mobile/src/pages/FaceVerify.jsx:605-611` | `status === 'rejected'` 仅渲染「审核未通过，请重新发起人脸识别。」；无 `reject_reason` 展示；pending 文案 `:597-604` 为「实名认证审核中」 |
| EditProfile 状态分支文案/颜色混淆 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:305-339` | `pending_review` 标题用红色 `#dc2626`；`uploaded` 标题也红色；rejected 无驳回原因；与「待审核/审核中 vs 员工已审核拒绝」需明确区分不符 |
| 前后端共用同一 .jsx | `frontend-mobile/src/pages/profile/edit/index.tsx:1`、`frontend-mobile/src/pages-weapp/face-verify/index.tsx:1` | EditProfile / FaceVerify 的 H5 与 weapp 共享同一实现，一处修改两端生效；测试需覆盖双端 |
| 既有断言需翻转 | `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx:511`、`:514`、`:559`、`:562` | 现有 #3160 用例断言旧文案「加载失败，请重试」；本单改为「加载失败，请稍后重试」，必须同批翻转并保留红绿（见 `## 被翻转的既有断言`） |
| `docs/spec/ui/ui.md` 的 rejected 口径已要求「驳回原因」 | `docs/spec/ui/ui.md:936` | 文档已有目标口径，实现缺失；本单落地并同步文案 |
| 测试禁止全量 | `AGENTS.md` 强制验证清单（#2651） | 单 Issue 只跑定向 Go 测试 + `go build ./...` + 定向 vitest/ESLint；全量由批次 gate 承担（R8 不含全量 `go test ./...`） |

## 1. 实现设计

### 1.1 后端：状态 + 驳回原因同源派生（`backend/handlers/face_verify_status.go`）

新增单一内部函数（唯一出口，禁止调用方各自查批次）：

```go
// deriveIdVerifyStatusAndReason returns the five-state status and, only when
// status == rejected, the customer-visible reject reason of the latest face batch.
// second_doc batches never contribute (same predicate as #3314).
func deriveIdVerifyStatusAndReason(db *gorm.DB, user *models.User) (status string, rejectReason string)
```

- 保持现有优先级与容错语义完全不变：`user == nil` → `none`；三张照片全空 → `none`；`face_verified` → `verified`；最新**人脸**批次（`faceBatchKindPredicate` 排除 `second_doc`）：`pending` → `pending_review` / `rejected` → `rejected` + `strings.TrimSpace(*batch.RejectReason)`（`nil`/空 → 空串）/ 无批次或查询失败（log）→ `uploaded`；`approved` 且 `face_verified=false` → `uploaded`。
- 既有 `deriveIdVerifyStatus(db, user)` 保留签名，内部调用 `deriveIdVerifyStatusAndReason` 取 status（所有既有调用点不变）。
- 不新增 migration、不改 `face_capture_batches` 结构、不改 `second_doc` 排除谓词。

### 1.2 后端：`GET /api/users/me` 暴露 `id_verify_reject_reason`（`backend/handlers/user_staff.go`）

- `GetCurrentUser`（`:1960-1981`）改为调用 `status, rejectReason := deriveIdVerifyStatusAndReason(db, &user)`，结果 `id_verify_status` 保持原值，并新增 `"id_verify_reject_reason": rejectReason`（非 rejected 时恒为 `""`，避免旧 reject_reason 泄漏）。
- 影子账号兜底分支（`:1879-1930` 无本地 users 行）不新增该字段（前端以空串兜底），不改变既有行为。
- 字段属于向后兼容新增；不改变 `id_verify_status` 五态派生、不改变其它接口（订单/发货/审核队列不动）。

### 1.3 前端：`frontend-mobile/src/pages/FaceVerify.jsx`

1. **取数失败文案与分行**：
   - toast 与状态条标题统一改为「加载失败，请稍后重试」（替换旧「加载失败，请重试」；`ui.md` 与 #3160 测试同步）。
   - 状态条内：标题一个块；说明「暂时无法获取实名与证件照状态，请检查网络后重试。」一个块；重试入口作为**独立行**（独立 `<View>`，`marginTop: 12`、`display: 'block'`、`paddingTop/paddingBottom: 4`，内部 `<Text>` 仍 `display: 'block'`），与上方文案明确分行（R3 以 DOM 结构 + 样式断言：重试节点是独立行、与标题不在同一文本节点、`marginTop >= 12`）。
2. **状态与驳回原因**：
   - `fetchStatus` 新增 `rejectReason` state（`const [rejectReason, setRejectReason] = useState('')`）：成功响应写入 `r.data.id_verify_reject_reason || ''`；失败态清空；`finishSubmit` / 提交成功时清空。
   - `pending_review` 状态条改为：标题「⏳ 实名认证待审核」（`#b45309` 粗体，非红）、正文「已提交人脸采样，平台员工审核中，审核通过后即完成实名认证（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）。」；**不**显示「审核未通过」/「重新发起」/相机采集入口（保持现有 weapp 静态卡片短路与 H5 隐藏上传入口）。
   - `rejected` 状态条改为：标题「⚠️ 审核未通过」（`#dc2626`）+ 驳回原因行（`rejectReason` 非空时「驳回原因：<rejectReason>」，空时回落「请重新发起人脸识别。」）+ 重新发起提示行「请重新采集人脸信息后再次提交」。weapp 仍走相机采集（已有快门是重新发起控件）、H5 仍渲染 `FaceCaptureUploader`（提交按钮为「发起人脸识别」）；**不**把 rejected 纳入静态只读短路。
   - `uploaded` 状态保持现有行为（weapp 相机 / H5 `FaceCaptureUploader`，`renderStatusBar` 返回 null）以保留 #3314 R6 断言；页面不出现「审核未通过」「重新发起」（R4 负例）。
   - 每个分支的 `<Text>` 保持 `display: 'block'`（#3314 契约不回归）。

### 1.4 前端：`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`

1. **状态与驳回原因 state**：新增 `const [idVerifyRejectReason, setIdVerifyRejectReason] = useState('')`；`fetchUser` 成功时 `setIdVerifyRejectReason(result.data.id_verify_reject_reason || '')`。
2. **缺正反面 → 置灰核身面板（不显示自指按钮）**：
   - 派生 `const hasIdCardPair = Boolean(idPhotoFront && idPhotoBack)`。
   - 实名认证区块：`faceVerified` 时保持绿色已认证卡片不变（#3071 四行契约不动）；否则 `!hasIdCardPair` 时渲染**置灰占位卡**（`data-testid="edit-identity-panel-disabled"`，灰色文字「上传身份证正反面后开启实名认证」），**不渲染**任何可点击 CTA、**删除**自指按钮「去上传身份证 👉」；`goIdPhotoSection` 函数保留给 `?section=id-photo` 自动滚动（`useEffect` 使用），不再绑定按钮。
   - `hasIdCardPair` 为真后渲染状态化面板：`pending_review` / `rejected` / 其余（`uploaded`）。
3. **状态分支文案（与待审核/拒绝明确区分）**：
   - `pending_review`：标题「⏳ 实名认证待审核」（琥珀色 `#b45309`，粗体，**不再用红色**），正文「已提交人脸采样，平台员工审核中，审核通过后即完成实名认证（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）。」；无任何「发起/重新发起人脸识别」CTA。
   - `rejected`：红色标题「⚠️ 审核未通过」，`idVerifyRejectReason` 非空时显示「驳回原因：<idVerifyRejectReason>」，空时回落「请重新发起人脸识别」；保留「发起人脸识别 👉」CTA（重新发起入口）。
   - 其余（`uploaded` / 首帧空值）：标题「身份证照片已上传」（琥珀色 `#b45309`，非红），正文「待完成人脸识别」，CTA「发起人脸识别 👉」；不出现「审核未通过」「重新发起」。
4. **上传后即时刷新状态**：front/back 的 `IdPhotoUploader.onChange` 包装为 `handlePhotoChange(side, url)`：更新对应 URL state 后调用 `fetchUser()`（服务端已持久化，回填权威 `id_verify_status` + `id_verify_reject_reason`）。删除照片（`url === ''`）同样触发 `fetchUser()` 并因 `hasIdCardPair=false` 回到置灰占位；不影响既有删除确认/失败保护（#3160 R4–R6 保持）。

### 1.5 测试与证据 runner

- 新增 Go 测试 `backend/handlers/face_verify_reject_reason_3486_test.go`：
  - `TestDeriveIdVerifyStatusAndReason_3486`（R1）：① 人脸 `rejected` + reason → `rejected` + 原样原因；② 仅 `second_doc rejected` → `uploaded` + 空原因（#3314 回归）；③ 人脸 `pending` → `pending_review` + 空原因；④ 旧 `rejected` + 新 `pending` → `pending_review` + 空原因（最新批次胜出）；⑤ `face_verified=true` + 旧 rejected → `verified` + 空原因。打印 token `D1_REJECTED_REASON` / `D2_SECOND_DOC_EXCLUDED` / `D3_PENDING_NO_REASON` / `D4_LATEST_WINS` / `D5_VERIFIED_NO_REASON`。
  - `TestGetCurrentUser_IdVerifyRejectReason_3486`（R2）：走 gin 路由 `GET /api/users/me`（复用 `current_user_site_2449_test.go` 的 `testutil.TestActor` 注入方式 + `testfixtures.SetupTestDB`）：① rejected 批次用户 → `id_verify_status=rejected` 且 `id_verify_reject_reason=原因`；② 仅 `second_doc rejected` → `uploaded` 且 `id_verify_reject_reason=""`；③ pending → `pending_review` 且空原因。打印 token `U1_REJECTED_STATUS` / `U2_REJECT_REASON_PRESENT` / `U3_SECOND_DOC_NO_REASON` / `U4_PENDING_NO_REASON`。
- 新增 page-smoke `frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx`（`@testing-library/react` 真 `render(` + `fireEvent` + `waitFor`）：
  - R3：FaceVerify 取数失败（weapp + H5）→ 新文案出现、旧文案不出现、重试入口为独立行（与标题不同文本节点且 `marginTop >= 12`）、点击重试恢复（H5 恢复采集入口 / weapp 重试后离开失败条）。打印 `LF1_NEW_COPY` / `LF2_OLD_COPY_ABSENT` / `LF3_RETRY_SEPARATE` / `LF4_RETRY_RECOVERS`。
  - R4：FaceVerify 状态渲染（weapp + H5）：`rejected` + `id_verify_reject_reason='身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片'` → 状态条含「审核未通过」与「驳回原因：…」，且存在重新发起控件（weapp 快门「拍照」/ H5「发起人脸识别」按钮）；`pending_review` → 含「待审核」与「审核中」，不含「审核未通过」「重新发起」，无快门/无上传控件；`uploaded`（证件照齐）→ 不含「审核未通过」「重新发起」。打印 `FS1_REJECTED_REASON` / `FS2_REJECTED_ENTRY` / `FS3_PENDING_COPY` / `FS4_PENDING_NO_REJECT` / `FS5_UPLOADED_NO_REJECT`。
  - R5：EditProfile（mock `IdPhotoUploader` 为可触发 `onChange` 的桩，mock `/users/me` 可返回不同状态）：
    - 缺正反面（`id_photo_front` 仅一侧/全空）→ 出现置灰占位 `edit-identity-panel-disabled`，无「去上传身份证」、无「发起人脸识别」可点控件；
    - 上传正面后仍缺反面 → 仍置灰；再上传反面 → 触发第二次 `GET /api/users/me` 并转为「已上传身份证照片 / 待完成人脸识别」+「发起人脸识别」CTA（验证上传后刷新与入口出现）；
    - `rejected` + reason → 显示「审核未通过」+「驳回原因：…」+「发起人脸识别」CTA；
    - `pending_review` → 显示「待审核」「审核中」，无「审核未通过」、无「发起/重新发起人脸识别」按钮，标题色非 `#dc2626`。
    打印 `EP1_MISSING_NO_CTA` / `EP2_NO_SELF_UPLOAD_BTN` / `EP3_CTA_AFTER_PAIR` / `EP4_UPLOAD_REFRESH` / `EP5_REJECT_REASON` / `EP6_PENDING_DISTINCT`。
- 翻转既有用例 `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx`（见 `## 被翻转的既有断言` F1）：仅改 R7/R8 的旧文案 expect 为「加载失败，请稍后重试」，并补充 emit `WEAPP_OLD_MSG_ABSENT` / `H5_OLD_MSG_ABSENT`；其余用例与断言不动。
- 新增证据 runner `scripts/verify-3486.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3486`；末行 `verify_lib_finish 3486`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；`FIX_REF` 在 fix 提交后 pin 为不可变 commit）：
  - r1/r2：`cd backend && go test ./handlers -run 'TestDeriveIdVerifyStatusAndReason_3486' -count=1` / `-run 'TestGetCurrentUser_IdVerifyRejectReason_3486' -count=1`，从 stdout 提取 token。
  - r3/r4/r5：`vitest run --config vitest.config.js scripts/page-smoke/face-verify-ux-3486.test.jsx -t "<filter>"`，提取 token。
  - r6：文档静态断言（`grep -Fq` 检查 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/cases/id-photos.md` 的新口径；`DOC_UI_3160_COMPAT` 同时检查 ui.md 仍保留 #3160 旧文案追溯行以维持 #3160 r10）。
  - r7：`vitest run --config vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx`（整文件，验证翻转后 R7/R8 与 R1–R6/R12 不回退），校验 `WEAPP_FAIL_MSG_PRESENT=1`、`WEAPP_OLD_MSG_ABSENT=1`、`H5_FAIL_MSG_PRESENT=1`、`H5_OLD_MSG_ABSENT=1` 并据 exit code 输出 `F3_SUITE_PASS`。
  - r8：`cd backend && go build ./...` + 变更前端文件定向 ESLint（`no-undef` 计数归零）。

## 被翻转的既有断言（语义变更，强制）

| # | 文件:行 | 旧期望（修前口径） | 新期望（修后口径，本单执行） | 理由 | 红绿实证 |
|---|---------|--------------------|------------------------------|------|----------|
| F1 | `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx:511`、`:514`、`:559`、`:562` | 断言文案包含「加载失败，请重试」 | 断言文案包含「加载失败，请稍后重试」；同时断言旧串「加载失败，请重试」不再出现，并 emit `WEAPP_OLD_MSG_ABSENT` / `H5_OLD_MSG_ABSENT`（原有 token 名不变） | Issue #3486 验收 4 明确要求断网文案改为「加载失败，请稍后重试」；旧断言编码的是被替换的旧文案，保留它会让整个 `npm run smoke` 在产品正确时失败 | 修前源码（`FaceVerify.jsx` 输出「加载失败，请重试」）在下方断言下必红：`toContain('加载失败，请稍后重试')` FAIL；修后 PASS（R7 复核） |

**不改变的既有断言（显式声明「保持」）**

- `id-photo-flow-3160.test.jsx` 其余用例与断言（R1–R6、R12、`UPLOAD_*` / `DEFER_*` / `GATE_*` / `CONFIRM_*` / `FAIL_DELETE_*` / `OK_DELETE_*`）全部不动；R7/R8 的 `WEAPP_FAIL_MSG_PRESENT` / `H5_FAIL_MSG_PRESENT` / `WEAPP_RETRY_ENTRY` / `WEAPP_EXIT_CONTROLS` / `WEAPP_CAMERA_RENDERED` 等 token 名与值不变。
- `frontend-mobile/scripts/page-smoke/face-verify-status-3314.test.jsx`：R5 状态条 `<Text>` block 契约、R6 `uploaded` 无状态条 + 含快门、`pending_review` 有状态条且无快门——本单不改 `uploaded` 渲染结构，保持原样通过。
- `frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx`：7 个静态状态双出口断言保持；pending 静态卡片仍存在两个出口（仅文案/颜色调整，natives 不变）。
- `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`：已认证绿卡四行块级契约保持（`faceVerified` 分支不动）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.6.2 编辑资料页「实名认证区块」 | 仅写「已认证 / 未认证」两态，且「未认证」写「不显示发起人脸认证」，与现实现及 #3486 五态 UX 不一致 | 改为按 `id_verify_status` + `id_photo_front/back` 的状态表：① 正反面任一缺失且未认证 → 置灰占位「上传身份证正反面后开启实名认证」，无自指「去上传身份证」按钮；② 正反面齐 → `uploaded`（「身份证照片已上传 / 待完成人脸识别」+ CTA「发起人脸识别」）、`pending_review`（琥珀色「实名认证待审核」+ 审核中说明，无 CTA）、`rejected`（红色「审核未通过」+「驳回原因：<id_verify_reject_reason>」+ CTA「发起人脸识别」）；③ 上传/删除正反面成功后页面即时刷新状态；④ 已认证绿卡保留（#3071） | 把本单验收 2/3 写成可判定 UI 契约，消除文档与实现漂移 |
| `docs/spec/ui/ui.md` §2.6.2a「核身页出口」状态加载失败行 | 文案为「加载失败，请重试」+ 重试入口 | 文案改为「加载失败，请稍后重试」并规定「文案与重试入口分行」；同一行保留「（#3160 原文案「加载失败，请重试」）」，确保 #3160 文档断言仍可核对历史口径 | 验收 4 的文案与排版要求；避免破坏既有 #3160 r10 文档断言 |
| `docs/spec/api/api.md` §2.4.1 `GET /api/users/me` | 未登记 `id_verify_status` / `id_verify_reject_reason` 派生字段 | 新增字段说明：响应含 `id_verify_status`（五态，`deriveIdVerifyStatusAndReason`）与 `id_verify_reject_reason`（仅 `id_verify_status=rejected` 时为最新**人脸**批次的 `reject_reason` 去除首尾空白，否则空串；`second_doc` 批次不参与） | Core 文档：新增对外响应字段必须有唯一权威口径，防止前后端两套推导 |
| `docs/cases/id-photos.md` 五态状态机表 + 编辑资料页实名提示 + 上传/删除口径 | rejected 行仅写通用提示，无原因字段；`none` 行写「跳转证件照上传区」；未写断网文案与上传后刷新 | 同步四行状态展示口径（`none`/缺正反面置灰无自指按钮、`uploaded` 非红待完成人脸 + CTA、`pending_review` 琥珀待审核/审核中无 CTA、`rejected` 显示驳回原因 + CTA）；补充「正反面上传/删除成功后同页刷新 `/users/me` 状态」与「核身页取数失败「加载失败，请稍后重试」+ 重试入口分行」 | 用例文档与 UI/API 文档同批一致，供审计逐条对照 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端状态+驳回原因同源派生（排除 second_doc） | `backend/handlers/face_verify_status.go`、`backend/handlers/face_verify_reject_reason_3486_test.go` | `bash scripts/verify-3486.sh r1` | ① 人脸 rejected+reason ② 仅 second_doc rejected ③ 人脸 pending ④ 旧 rejected+新 pending ⑤ verified+旧 rejected | backend / Go（PG 测试库） | ① rejected+原样原因 ② uploaded+空 ③ pending_review+空 ④ pending_review+空 ⑤ verified+空；`D1_REJECTED_REASON=1` `D2_SECOND_DOC_EXCLUDED=1` `D3_PENDING_NO_REASON=1` `D4_LATEST_WINS=1` `D5_VERIFIED_NO_REASON=1` | `bash scripts/verify-3486.sh r1` → `docs/evidence/3486/R1-backend-reason.txt` |
| R2 `GET /api/users/me` 返回 `id_verify_reject_reason`（仅 rejected） | `backend/handlers/user_staff.go`、`backend/handlers/face_verify_reject_reason_3486_test.go` | `GET /api/users/me` / `bash scripts/verify-3486.sh r2` | ① rejected 批次 ② 仅 second_doc rejected ③ 人脸 pending | backend / Go gin 路由（PG 测试库） | ① `id_verify_status=rejected` 且原因等于批次 `reject_reason` ② `uploaded` 且空串 ③ `pending_review` 且空串；`U1_REJECTED_STATUS=1` `U2_REJECT_REASON_PRESENT=1` `U3_SECOND_DOC_NO_REASON=1` `U4_PENDING_NO_REASON=1` | `bash scripts/verify-3486.sh r2` → `docs/evidence/3486/R2-users-me-endpoint.txt` |
| R3 FaceVerify 断网文案「加载失败，请稍后重试」+ 文案与重试入口分行 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx` | `bash scripts/verify-3486.sh r3` | `/users/me` 失败（weapp + H5）；点击重试恢复 | mobile / jsdom `render(` + `fireEvent` | 新文案出现、旧文案「加载失败，请重试」不出现、重试入口为独立行（不同文本节点且 `marginTop >= 12`）、点击后恢复；`LF1_NEW_COPY=1` `LF2_OLD_COPY_ABSENT=1` `LF3_RETRY_SEPARATE=1` `LF4_RETRY_RECOVERS=1` | `bash scripts/verify-3486.sh r3` → `docs/evidence/3486/R3-offline-copy-layout.txt` |
| R4 FaceVerify 待审核/已拒绝/已上传状态展示与入口 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx` | `bash scripts/verify-3486.sh r4` | ① rejected + `id_verify_reject_reason` ② pending_review ③ uploaded（证件照齐） | mobile / jsdom `render(`（weapp + H5） | ① 含「审核未通过」+「驳回原因：…」+ 重新发起控件（weapp 快门/H5 发起按钮） ② 含「待审核」「审核中」且无「审核未通过」「重新发起」、无采集控件 ③ 无「审核未通过」「重新发起」；`FS1_REJECTED_REASON=1` `FS2_REJECTED_ENTRY=1` `FS3_PENDING_COPY=1` `FS4_PENDING_NO_REJECT=1` `FS5_UPLOADED_NO_REJECT=1` | `bash scripts/verify-3486.sh r4` → `docs/evidence/3486/R4-faceverify-states.txt` |
| R5 EditProfile 缺正反面置灰无自指按钮 + 上传后刷新 + 状态区分 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx` | `bash scripts/verify-3486.sh r5` | ① 缺正反面 ② 上传另一侧后 ③ rejected+reason ④ pending_review | mobile / jsdom `render(` + `fireEvent` | ① 置灰占位、无「去上传身份证」、无可点 CTA ② 上传两侧后重新 GET `/api/users/me` 并出现「发起人脸识别」CTA ③ 显示「审核未通过」+「驳回原因：…」+ CTA ④ 显示「待审核」「审核中」、非红色标题、无「审核未通过」/无重发 CTA；`EP1_MISSING_NO_CTA=1` `EP2_NO_SELF_UPLOAD_BTN=1` `EP3_CTA_AFTER_PAIR=1` `EP4_UPLOAD_REFRESH=1` `EP5_REJECT_REASON=1` `EP6_PENDING_DISTINCT=1` | `bash scripts/verify-3486.sh r5` → `docs/evidence/3486/R5-editprofile-panel.txt` |
| R6 核心文档与用例文档口径同步 | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3486.sh r6` | 仓库工作树（fix commit 后） | docs（Markdown 静态断言） | ui.md 含置灰面板/待审核/驳回原因/新断网文案且保留 #3160 旧文案追溯；api.md 含 `id_verify_reject_reason` 与 second_doc 排除；id-photos.md 同步；`DOC_UI_3486=1` `DOC_API_3486=1` `DOC_CASES_3486=1` `DOC_UI_3160_COMPAT=1` | `bash scripts/verify-3486.sh r6` → `docs/evidence/3486/R6-docs.txt` |
| R7 翻转既有断言 + #3160 核身页用例回归 | `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx` | `bash scripts/verify-3486.sh r7` | 整文件定向 vitest（R1–R8、R12） | mobile / jsdom `render(` | 新文案断言通过、旧文案不再出现、整文件通过；`F1_NEW_MSG_PRESENT=1` `F2_OLD_MSG_ABSENT=1` `F3_SUITE_PASS=1` | `bash scripts/verify-3486.sh r7` → `docs/evidence/3486/R7-flip-3160.txt` |
| R8 后端编译 + 前端变更文件 ESLint | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3486.sh r8` | fix commit 后干净工作树 | backend / Go + mobile / ESLint | `cd backend && go build ./...` exit 0；变更文件 ESLint `no-undef` 计数 0；`GO_BUILD_EXIT=0` `ESLINT_UNDEF=0` `ESLINT_EXIT=0` | `bash scripts/verify-3486.sh r8` → `docs/evidence/3486/R8-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 5 个独立用户：人脸 rejected（RejectReason 非空）、仅 second_doc rejected、人脸 pending、旧 rejected+新 pending、face_verified+旧 rejected；照片 front/back 均非空 | `bash scripts/verify-3486.sh r1`（`go test ./handlers -run 'TestDeriveIdVerifyStatusAndReason_3486' -count=1`） | `docs/evidence/3486/R1-backend-reason.txt`（文本：provenance + token + RESULT） |
| R2 | 3 个用户走 gin `GET /api/users/me`：rejected+reason、仅 second_doc rejected、pending | `bash scripts/verify-3486.sh r2`（`go test ./handlers -run 'TestGetCurrentUser_IdVerifyRejectReason_3486' -count=1`） | `docs/evidence/3486/R2-users-me-endpoint.txt` |
| R3 | `vi.mock` 平台层 + `/users/me` 返回 500 + `/config`；weapp 与 H5 各渲染 `FaceVerify`；H5 第二次 `/users/me` 成功 | `bash scripts/verify-3486.sh r3`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3486/R3-offline-copy-layout.txt` |
| R4 | `/users/me` 打桩：rejected+`id_verify_reject_reason`、pending_review（照片齐）、uploaded（照片齐）；weapp 与 H5 各渲染 | `bash scripts/verify-3486.sh r4`（vitest jsdom `render(`） | `docs/evidence/3486/R4-faceverify-states.txt` |
| R5 | `/users/me` 打桩：缺正反面 / 上传后状态推进 / rejected+reason / pending_review；`IdPhotoUploader` 桩触发 `onChange` | `bash scripts/verify-3486.sh r5`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3486/R5-editprofile-panel.txt` |
| R6 | 仓库内 3 份真身文档 | `bash scripts/verify-3486.sh r6`（`grep` 命中计数，无网络无 DB） | `docs/evidence/3486/R6-docs.txt` |
| R7 | 既有 `id-photo-flow-3160.test.jsx` 全文件夹具（含翻转后的 R7/R8 断网断言） | `bash scripts/verify-3486.sh r7`（vitest jsdom `render(`） | `docs/evidence/3486/R7-flip-3160.txt` |
| R8 | 仓库工作树（fix commit 后、dirty=false） | `bash scripts/verify-3486.sh r8` | `docs/evidence/3486/R8-build-lint.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3486`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在产物内恰好出现 1 次。
- ID set：R1 `{D1_REJECTED_REASON, D2_SECOND_DOC_EXCLUDED, D3_PENDING_NO_REASON, D4_LATEST_WINS, D5_VERIFIED_NO_REASON}`；R2 `{U1_REJECTED_STATUS, U2_REJECT_REASON_PRESENT, U3_SECOND_DOC_NO_REASON, U4_PENDING_NO_REASON}`；R3 `{LF1_NEW_COPY, LF2_OLD_COPY_ABSENT, LF3_RETRY_SEPARATE, LF4_RETRY_RECOVERS}`；R4 `{FS1_REJECTED_REASON, FS2_REJECTED_ENTRY, FS3_PENDING_COPY, FS4_PENDING_NO_REJECT, FS5_UPLOADED_NO_REJECT}`；R5 `{EP1_MISSING_NO_CTA, EP2_NO_SELF_UPLOAD_BTN, EP3_CTA_AFTER_PAIR, EP4_UPLOAD_REFRESH, EP5_REJECT_REASON, EP6_PENDING_DISTINCT}`；R6 `{DOC_UI_3486, DOC_API_3486, DOC_CASES_3486, DOC_UI_3160_COMPAT}`；R7 `{F1_NEW_MSG_PRESENT, F2_OLD_MSG_ABSENT, F3_SUITE_PASS}`；R8 `{GO_BUILD_EXIT, ESLINT_UNDEF, ESLINT_EXIT}`；不得出现计划外 token。
- language：中文用户文案逐字断言（`加载失败，请稍后重试`、`待审核`、`审核中`、`审核未通过`、`驳回原因：`、`去上传身份证` 等）；token 行由 `verify_lib_emit` 输出 `NAME=<整数>`。
- derived values：`D*` / `U*` / `LF*` / `FS*` / `EP*` / `DOC_*` / `F*` 为布尔标志（1 = 命中期望）；`GO_BUILD_EXIT=0`、`ESLINT_UNDEF=0`、`ESLINT_EXIT=0`。
- title/section order：R5 pending 分支断言标题文本不含「审核未通过」且样式 color 非 `#dc2626`；R4/R5 rejected 分支断言「审核未通过」与「驳回原因：」同时存在。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：R1 任一 `D*` 为 0 即 FAIL；R2 `U3`/`U4` 为 0（非 rejected 泄漏原因或 second_doc 泄漏原因）即 FAIL；R3 `LF2` 为 0（旧文案仍在）或 `LF3` 为 0（重试未分行）即 FAIL；R4 `FS4`/`FS5` 为 0（pending/uploaded 仍出现「审核未通过」或「重新发起」）或 `FS2` 为 0（拒绝态无重新发起控件）即 FAIL；R5 `EP2` 为 0（自指按钮仍在）或 `EP4` 为 0（上传后未刷新）或 `EP6` 为 0（pending 与 rejected 未区分）即 FAIL；R6 任一 `DOC_*` 为 0 即 FAIL；R7 `F2` 为 0（旧文案仍在）或退出码非 0 即 FAIL；R8 `GO_BUILD_EXIT`/`ESLINT_UNDEF`/`ESLINT_EXIT` 非 0 即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3486.sh r1` | `docs/evidence/3486/R1-backend-reason.txt` | `D1_REJECTED_REASON=1` `D2_SECOND_DOC_EXCLUDED=1` `D3_PENDING_NO_REASON=1` `D4_LATEST_WINS=1` `D5_VERIFIED_NO_REASON=1` | 同左 | 任一为 0（原因丢失、second_doc 参与派生、pending/verified 泄漏原因、旧 rejected 盖过新 pending）即 FAIL | dev |
| R2 | `bash scripts/verify-3486.sh r2` | `docs/evidence/3486/R2-users-me-endpoint.txt` | `U1_REJECTED_STATUS=1` `U2_REJECT_REASON_PRESENT=1` `U3_SECOND_DOC_NO_REASON=1` `U4_PENDING_NO_REASON=1` | 同左 | `U2` 为 0（接口未返回原因）或 `U3`/`U4` 为 0（非 rejected 仍泄漏 reason）即 FAIL | dev |
| R3 | `bash scripts/verify-3486.sh r3` | `docs/evidence/3486/R3-offline-copy-layout.txt` | `LF1_NEW_COPY=1` `LF2_OLD_COPY_ABSENT=1` `LF3_RETRY_SEPARATE=1` `LF4_RETRY_RECOVERS=1` | 同左 | `LF1` 为 0（无新文案）或 `LF2` 为 0（旧文案仍在）或 `LF3` 为 0（重试与文案同行）或 `LF4` 为 0（重试无效）即 FAIL | dev |
| R4 | `bash scripts/verify-3486.sh r4` | `docs/evidence/3486/R4-faceverify-states.txt` | `FS1_REJECTED_REASON=1` `FS2_REJECTED_ENTRY=1` `FS3_PENDING_COPY=1` `FS4_PENDING_NO_REJECT=1` `FS5_UPLOADED_NO_REJECT=1` | 同左 | `FS1` 为 0（拒绝原因未展示）或 `FS2` 为 0（拒绝态无重试控件）或 `FS4`/`FS5` 为 0（pending/uploaded 误显审核未通过或重新发起）即 FAIL | dev |
| R5 | `bash scripts/verify-3486.sh r5` | `docs/evidence/3486/R5-editprofile-panel.txt` | `EP1_MISSING_NO_CTA=1` `EP2_NO_SELF_UPLOAD_BTN=1` `EP3_CTA_AFTER_PAIR=1` `EP4_UPLOAD_REFRESH=1` `EP5_REJECT_REASON=1` `EP6_PENDING_DISTINCT=1` | 同左 | `EP2` 为 0（缺正反面仍有自指去上传按钮）或 `EP4` 为 0（上传后未刷新状态）或 `EP6` 为 0（pending 与 rejected 未明确区分）即 FAIL | dev |
| R6 | `bash scripts/verify-3486.sh r6` | `docs/evidence/3486/R6-docs.txt` | `DOC_UI_3486=1` `DOC_API_3486=1` `DOC_CASES_3486=1` `DOC_UI_3160_COMPAT=1` | 同左 | 任一为 0（Core Update / 用例文档未同步，或 #3160 旧文案追溯丢失）即 FAIL | dev |
| R7 | `bash scripts/verify-3486.sh r7` | `docs/evidence/3486/R7-flip-3160.txt` | `F1_NEW_MSG_PRESENT=1` `F2_OLD_MSG_ABSENT=1` `F3_SUITE_PASS=1` | 同左 | `F1` 为 0（新文案断言失败）或 `F2` 为 0（旧文案仍存在）或 `F3` 为 0（既有 #3160 用例回退）即 FAIL | dev |
| R8 | `bash scripts/verify-3486.sh r8` | `docs/evidence/3486/R8-build-lint.txt` | `GO_BUILD_EXIT=0` `ESLINT_UNDEF=0` `ESLINT_EXIT=0` | 同左 | `GO_BUILD_EXIT` 非 0（后端编译失败）或 `ESLINT_UNDEF` 非 0 或 `ESLINT_EXIT` 非 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/3486/R1-backend-reason.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3486/R2-users-me-endpoint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3486/R3-offline-copy-layout.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3486/R4-faceverify-states.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3486/R5-editprofile-panel.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3486/R6-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3486/R7-flip-3160.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3486/R8-build-lint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

实现与测试：

- `backend/handlers/face_verify_status.go`（新增 `deriveIdVerifyStatusAndReason`，`deriveIdVerifyStatus` 委托同源实现）
- `backend/handlers/user_staff.go`（`GetCurrentUser` 新增 `id_verify_reject_reason` 响应字段）
- `backend/handlers/face_verify_reject_reason_3486_test.go`（新增：R1/R2 定向用例 + token 输出）
- `frontend-mobile/src/pages/FaceVerify.jsx`（断网文案/分行 + 驳回原因 + pending/rejected 状态条 + rejectReason state）
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`（缺正反面置灰无自指按钮 + 上传后刷新状态 + 状态分支文案/颜色/原因）
- `frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx`（新增：R3/R4/R5 真 render + fireEvent 用例 + token 输出）
- `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx`（翻转 F1 断网文案断言 + 旧文案缺失 token）
- `scripts/verify-3486.sh`（新增证据 runner，`source scripts/verify-lib.sh`，r1–r8）

文档：

- `docs/spec/ui/ui.md`（Core Update：§2.6.2 实名认证区块、§2.6.2a 取数失败文案/分行）
- `docs/spec/api/api.md`（Core Update：§2.4.1 `GET /api/users/me` 新增字段口径）
- `docs/cases/id-photos.md`（五态展示口径、上传后刷新、断网文案）

证据产物：

- `docs/evidence/3486/plan.md`
- `docs/evidence/3486/R1-backend-reason.txt`
- `docs/evidence/3486/R2-users-me-endpoint.txt`
- `docs/evidence/3486/R3-offline-copy-layout.txt`
- `docs/evidence/3486/R4-faceverify-states.txt`
- `docs/evidence/3486/R5-editprofile-panel.txt`
- `docs/evidence/3486/R6-docs.txt`
- `docs/evidence/3486/R7-flip-3160.txt`
- `docs/evidence/3486/R8-build-lint.txt`
- `docs/evidence/3486/evidence.json`
- `docs/evidence/3486/pre-ready-3486.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 五态与批次 kind 口径 = `docs/cases/id-photos.md:344-361` + `docs/spec/api/api.md:5781-5806`（#3314：仅人脸批次参与，`second_doc` 排除，`target_semantics`）；② 拒因来源 = `face_capture_batches.reject_reason`（员工拒绝写入 `rejectReasonText`，`backend/handlers/face_review.go:541-552`；身份变更/注销内置中文原因）；③ 状态/拒因新派生 = `backend/handlers/face_verify_status.go` 唯一实现，UI 只消费 `/users/me` 的 `id_verify_status` + `id_verify_reject_reason`（禁止前端自行推导状态/原因）；④ UI 文案权威 = `docs/spec/ui/ui.md` §2.6.2 / §2.6.2a + Issue #3486 验收四条；⑤ 既有 #3160 回归面 = `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx` 与 `scripts/verify-3160.sh` r7/r8/r10。
- **差异核对（开工即做）**：`git fetch origin --prune` 后检查 `git grep -n 'id_verify_reject_reason' origin/develop -- backend frontend-mobile` 与 `git log -1 -- frontend-mobile/src/pages/FaceVerify.jsx frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`；若他人已落地同字段/同改法，停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。
- **语义翻转清单（#语义变更强制）**：F1 = `id-photo-flow-3160.test.jsx` 两处旧文案断言（见 `## 被翻转的既有断言`）；无其它旧断言依赖旧文案/旧面板行为（已 grep `frontend-mobile/scripts/page-smoke` 与 `scripts/verify-*.sh`：`加载失败，请重试` 仅命中该用例与 `verify-3160.sh r10` 文档检查；`去上传身份证`/`尚未完成实名认证`/`审核未通过` 未命中 page-smoke 断言）。`verify-3160.sh` 本身**不修改**；r10 的旧文案 grep 由 ui.md 保留追溯行满足（R6 `DOC_UI_3160_COMPAT` 锁定）。
- **损坏/缺失输入拒绝规则**：`/users/me` 响应缺 `id_verify_reject_reason` → 前端按空串处理并回落通用提示，不 crash、不显示 `undefined`；`id_verify_status` 缺失/未知 → 前端沿用既有「非 verified/pending/rejected 即 uploaded 分支」但不显示拒绝文案；后端批次查询失败 → 保持 `log.Printf` + `uploaded` 容错（不得因新增原因查询改成 panic 或静默 `verified`）。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3486/plan.md --checklist` 与 `--lint-plan`；`cd backend && go test ./handlers -list '3486'` 必须非空（零匹配判红，不得 skip）；`frontend-mobile/node_modules/.bin/vitest` 缺失时 runner 显式 `exit 1`，不得静默跳过 R3–R5/R7；`api-endpoint-check.sh --extract` 已确认 `GET /api/users/me` 在注册表中（本单不新增端点路径，仅新增响应字段）。
- **静态扫描盲区**：`grep -rn 'id_verify_status' backend/handlers --include='*.go'` 展示全部派生调用点；本单只让 `GetCurrentUser` 消费新原因字段，其它调用点（订单/发货/审核队列/员工列表）继续只取状态（签名不变）。若实现时发现其它页面已消费 `reject_reason` 或新增同类面板 → 回 Architect 补行，不私自扩大。
- **核心文档一致性**：`docs/spec/ui/ui.md` 与 `docs/spec/api/api.md` 属核心文档；现有条文已要求 rejected 展示驳回原因（`ui.md:936`），本单是补实现 + 把新文案/字段写死为契约，不是与核心文档冲突。`docs/cases/id-photos.md` 同批同步。
- **检查模块执行**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`；`SKIP:CHECK_NOT_SELECTED api-path-check`（内联：未新增/修改 API 调用前缀，`/users/me` 仍为 `apiFetch(`${baseUrl}/users/me`)` 单前缀，R2 走 gin 路由验证）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：派生查询失败保持 log + 显式 `uploaded` 降级，R1 覆盖）；`SKIP:CHECK_NOT_SELECTED reachability`（内联：`GetCurrentUser` 为生产路由 `GET /api/users/me` 唯一消费点，`FaceVerify.jsx:88-109` 与 `EditProfile.jsx:64-92` 真实调用，R4/R5 渲染可达）；`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`## Core Update` + R6）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：R3–R5 用 `render(` + `fireEvent` 真渲染；weapp 可达路径只使用 Taro `<View>/<Text>/<Input>/<Button>` 与既有组件，未新增原生 HTML 交互/媒体标签）；`SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无模型/DDL/迁移变更，仅读取既有 `reject_reason` 列）。
- **enum-validation**：本单新增的枚举/literal 仅 `id_verify_reject_reason`（响应字段名）、`edit-identity-panel-disabled` / `face-verify-retry` / `face-verify-status-bar`（`data-testid`）与既有五态字符串（`rejected`/`pending_review`/`uploaded`/`verified`/`none`），均来自既有状态机定义，无越界。
- **import-removal**：`EditProfile.jsx` 仅移除自指按钮的 `onClick={goIdPhotoSection}`（函数仍被 `sectionParam` 副作用使用，不能删）；不删除任何 import；`FaceVerify.jsx` 仅新增 state，不删 import。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 五态语义权威 = `target_semantics`（既有 #3314）：仅最新**人脸**批次派生；`second_doc` 批次只影响 `id_photo_other_verified` | Architect（本单） | Issue #3314 已合入 develop（`02a73c69b`）+ `docs/cases/id-photos.md:361` + `docs/spec/api/api.md:5803`；回测构建 `d3ad16a9c` 早于该修复 | 若 Owner 改判 second_doc 也应阻断实名 → 另立产品口径 Issue；本单不动派生谓词 |
| D-2 拒绝原因通过 `GET /api/users/me` 的 `id_verify_reject_reason` 下发（非前端另调 `/user/face-capture/status`） | Architect（本单） | 两页已共用 `/users/me`（少一次请求、离线兜底简单）；字段由 `deriveIdVerifyStatusAndReason` 与状态**同源同查询**派生，仅 rejected 非空；兼容新增字段，旧客户端忽略 | 若审计要求只用既有 `/user/face-capture/status` 而不扩展 `/users/me` → 回 `plan_gap` 重出前端两请求方案（R1/R2 会改） |
| D-3 状态文案映射（与五态一一对应，不混用「待审核」与「已上传未采集」） | Architect（本单） | 五态定义见 `docs/cases/id-photos.md:344-361`；Issue 验收 2「刚提交照片显示待审核/审核中」对应**已提交人脸采样 → `pending_review`**；刚上传身份证照片（未提交人脸）为 `uploaded`，显示中性「已上传身份证照片 / 待完成人脸识别」+「发起人脸识别」CTA（不得显示「审核未通过」或「重新发起」） | 若 Owner 要求 `uploaded` 也显示「待审核/审核中」→ 与五态语义冲突（后端无待审批次、40310 文案区分 uploaded/pending_review），需另立产品 Issue 并同步 api/cases |
| D-4 缺正反面采用**置灰占位**（非整块隐藏） | Architect（本单） | Issue 验收 1 明确「隐藏或置灰」二选一；置灰保留版式稳定、提示下一步，同时无任何可点击 CTA、无自指按钮；`hasIdCardPair` 由本地已上传 URL 判定（不依赖可能过期的 `id_verify_status`） | 若审计要求隐藏整块 → 仅改渲染分支，合同 token `EP1`/`EP2` 语义不变 |
| D-5 旧文案兼容：`verify-3160.sh` 与 #3160 证据不改，只翻转 page-smoke 旧断言 + ui.md 保留旧文案追溯 | Architect（本单） | 旧 runner 属已冻结验收工具，本单不触碰 Acceptance-Rule；`verify-3160.sh r10` 仅 grep 文档字符串，保留追溯行即可继续通过；page-smoke 属活测试必须翻转 | 若审计要求改写 #3160 runner → 拒绝（Acceptance-Rule Integrity）；由 ui.md 追溯行满足 |
| D-6 真机/预生产观感由 Ops 侧回评，不纳入本单合同行 | Architect（本单） | 与 #3160 同口径：jsdom 真实渲染验证文案/控件/分支，weapp 真机由后续人工复核（当前没有独立 Follow-up 单，不新建 bare `waitForConfirm` Issue；关闭时按 ops-followup 流程处理） | 若 Owner 要求真机截图入本单 → 需另立 Ops-Followup 并在验收阶段处理，本单合同不变 |

## Out of Scope

- **`VerifyWarningBar.jsx`（结算/订单详情警告条）**：仍按 #3105/#2040 文案与 `surface` 契约运行，本单不改其文案/颜色/跳转。
- **`Profile.jsx` / 个人中心徽标与「证件照管理」入口**：不改。
- **`FaceCaptureUploader.jsx` 上传/视频/选择失败逻辑与文案**：不改；仅 H5 核身页沿用其提交按钮（「发起人脸识别」）作为 rejected 重发入口。
- **人脸采集上传链路（`POST /api/user/face-capture`）、E证通自动核身、员工审核队列（`/admin/face-review`）**：不改。
- **`GET /api/user/face-capture/status` 响应结构**：不改（已含 `latest_batch.reject_reason`）。
- **第二证件类型/介绍信/认证态链路**：不改（#3162 已退役）。
- **`second_doc` 批次历史数据清理/审核处置**：不写库（AI 红线），由审核侧按既有后台流程处理。
- **全量 `go test ./...` / `npm run build:weapp` / 真机截图**：按 #2651 与 light 边界交批次 gate / Ops 回评，本单不做。

### Workload

- Size: M
- Basis: 2 个后端源文件（状态派生函数 + `/users/me` 响应字段）+ 1 个后端测试文件 + 2 个前端页面（共用 .jsx）+ 1 个新 page-smoke 用例 + 1 个既有用例翻转 + 1 个证据 runner + 3 份文档；8 条合同行；无 migration、无新增依赖、无路由变更；后端按同源派生补原因字段 + 前端状态化渲染与上传后刷新
- Confidence: high

## Dependencies

无前置 Issue（`## Dependencies`：无）。不拆分：四项现象同属实名认证状态面板/核身页（`EditProfile` + `FaceVerify`）同一状态机展示契约，且离不开展示所需的 `id_verify_reject_reason` 同源派生；拆开会产生「后端字段未落、拒绝态仍无原因」或「面板仍自指/文案仍旧」的不可独立验收中间态。

### 证据来源

- Issue #3486 正文（4 条现象 + 4 条验收 + 回测账号/版本）；来源 #3196 人工回测（功能 PASS）与 #3314 既有五态/kind 修复。
- 代码实测：`backend/handlers/face_verify_status.go:15-128`、`backend/handlers/user_staff.go:1879-1981`、`backend/handlers/face_capture.go:200-241`、`backend/handlers/face_review.go:541-552`、`frontend-mobile/src/pages/FaceVerify.jsx:88-115`、`:555-613`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:47-112`、`:270-342`、`frontend-mobile/src/components/IdPhotoUploader.jsx:100-143`、`frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx:490-590`。
- 文档：`docs/spec/ui/ui.md` §2.6.2 / §2.6.2a（`:846-990`）、`docs/spec/api/api.md:5781-5806`、`docs/cases/id-photos.md:286-361`。
- 只读预生产核对（分析阶段观察，非本单合同依赖）：账号 `436591912` 的 `face_capture_batches` 存在较旧 `kind=second_doc,status=rejected`；回测构建 `d3ad16a9c` 早于 #3314，故被旧派生逻辑误报 `rejected`。

## Replay Availability

- 本单证据为**仓库内可复跑的 Go 定向测试 + vitest/jsdom 渲染用例 + 文档静态断言**，无需 session / `.rpt` / `.dat` 回放：执行者与审计员共用同一仓库与同一仓内测试库配置（`testfixtures.SetupTestDB` 临时 PG 库），产物以文本形式入库（每文件 < 1 MiB），无需 Seafile。
- 复跑命令（**两遍**，首遍因其余产物尚未落盘会 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4 r5 r6 r7 r8; do bash scripts/verify-3486.sh $r; done; done`。
- 数据库为一次性测试库（`testfixtures.SetupTestDB` 自动清理），不保留数据、不影响开发/预生产库；前端用例为 jsdom（无真机依赖）。

*Model: deepseek/deepseek-flash*

