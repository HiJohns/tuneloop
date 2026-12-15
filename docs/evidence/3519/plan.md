## Accepted Plan (Rev 2)

Issue: #3519 — 【bug】顾客上传身份证，人脸核验后，后台审核页面及用户详细信息页面，身份信息均显示不全。
Checks-Index: v1

> **Rev 2（plan_gap 补充）**：按 Issue 评论 `## Investigation Packet — plan gap (#3519)` 将 3 个依赖「半采录空载荷 approve 200」旧语义的既有测试加入 `### Files`（`backend/handlers/identity_requeue_3166_test.go`、`backend/handlers/face_review_history_test.go`、`backend/handlers/face_review_name_check_3298_test.go`），并明确 R1 必须覆盖半采录空载荷 400、禁止保留运行时兼容绕过、按 AGENTS.md §语义变更翻转旧断言。语义仍为 D1 严格 5 项，不新增/放宽任何验收口径，合同 token 名称与行数保持不变。

Tags: bug, code:go, ui, doc, api-contract

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,backend,frontend,pc" --files "backend/handlers/face_review.go,backend/handlers/face_review_idcard_complete_3519_test.go,frontend-pc/src/pages/System/UserManagement.jsx,frontend-pc/src/utils/idCardInfo.js,frontend-pc/tests/idCardInfo-3519.test.mjs,scripts/verify-3519.sh,scripts/verify-3519.mjs,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/cases/id-photos.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> - `WARN:CHECK_UNKNOWN_TAG backend/frontend/pc`：本仓规范标签以 `Tags:` 行为准（`bug` / `code:go` / `ui` / `doc` / `api-contract`）。
> - `WARN:CHECK_CAP dropped=…`：被丢弃模块逐个内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED <module>`——
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改路由/表结构；`id_info_collected` 仅收紧语义，见 D1/D3/D5）；
>   `SKIP:CHECK_NOT_SELECTED enum-validation`（内联：无新枚举/DB 列）；
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：角色 × 状态控件对照见 §1.4；控件可见可点由 R3/R4 真实 DOM 渲染+交互承担）；
>   `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（内联：见 `## Core Update` 与 R5）；
>   `SKIP:CHECK_NOT_SELECTED design-doc-coverage`（内联：用户可见行为变化落在 `ui.md` / `api.md` / `cases/id-photos.md`，见 R5）；
>   `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：PC 无组件测试运行器，渲染证据走 esbuild + headless Chromium，见 R3/R4）；
>   `SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（内联：无 DDL/模型列变更，见 D5）；
>   `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：§1.4 控件 ↔ 操作对照，R3/R4 DOM 断言覆盖）；
>   `SKIP:CHECK_NOT_SELECTED silent-error-check` / `reachability` / `import-removal` / `external-api-check` / `fn-contract-check` / `i18n-scan` / `presentation-contract` / `e2e-replay-assertion` 系列（内联：无静默吞错改动、无新增路由/出站 API/文件移动/共享 section 契约；R1/R2 为真实 handler 入口 + 定向用例，新分支入口 `FaceReviewHandler.Review`/`Queue`/`History` 与 `UserManagementHandler.Get/UpdateIdCard` 均已有生产路由覆盖）。
> - 本轮未执行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据由 `/work` 在 heavy worker 生成。

## 0. 事实口径（只读核对，2026-12-15）

| # | 事实 | 位置 |
|---|------|------|
| F1 | 顾客自动核身前置接口 `POST /api/user/face-verify/token` 成功即落库 `users.real_name` + `users.id_card_no`，**不写** `id_card_expire` / `id_card_authority` / `id_card_address`；若用户自动核身失败/取消后改走人工采集，库里留下「仅姓名+证号」的半采录状态 | `backend/handlers/face_verify.go:63-79`；`docs/spec/api/api.md` §`/api/user/face-verify/token` |
| F2 | 人工审核把「已采录」判定为 `userHasCoreIDInfo` = 仅 `real_name` + `id_card_no` 非空（不管有效期/签发机关/住址） | `backend/handlers/face_review.go:65-70` |
| F3 | 队列 `id_info_collected` 由 F2 谓词决定；半采录用户在队列里被标成「实名已采录」，`faceReviewItem` 的 3 个证件字段为空字符串 | `backend/handlers/face_review.go:121-160`；`frontend-pc/src/pages/admin/face-review/index.jsx:143` |
| F4 | 人工审核 `approve` 在 `collected=true` 时只做姓名一致性确认，**不要求请求带 5 项、不写 5 项**；半采录用户通过后 3 个字段仍为空 | `backend/handlers/face_review.go:301-375`；`frontend-pc/src/utils/faceReviewCheck.js:70-137` |
| F5 | 审批快照 `audit_logs.details` 只写非空字段；半采录用户 `expire/authority/address` 为空 → 历史详情显示 `-`（用户截图复现） | `backend/handlers/face_review.go:404-451`；`frontend-pc/src/pages/admin/face-review/index.jsx:451-455` |
| F6 | 历史接口 `usersByID` 只查 `id, name, real_name`；快照缺字段时**不会**回退用户当前值（仅 `real_name` 在快照缺失时有回退） | `backend/handlers/face_review.go:631-735` |
| F7 | 用户详情 `idCardStatus` 先判 `face_verified` → `verified`；表单 `disabled={idCardStatusTag === 'verified'}`，因此「已核身但 3 项缺失」的用户在详情页**无法补录**，永久显示不全 | `frontend-pc/src/pages/System/UserManagement.jsx:31-38`、`:425`、`:557`、`:563-580` |
| F8 | 用户详情保存接口 `PUT /api/admin/user-management/:id/id-card` 已支持 5 个字段更新，且不要求先清空核身态；缺口在 UI 可编辑性判定 | `backend/handlers/user_management_idcard.go:27-88` |
| F9 | 队列 `faceReviewItem` 已有 `id_card_expire/authority/address` 字段；审核弹窗 `collected` 分支按 `record.id_info_collected` 走只读摘要，未采录分支要求 5 项输入 | `backend/handlers/face_review.go:38-55`；`frontend-pc/src/components/FaceReviewModals.jsx:109-199` |
| F10 | `docs/spec/ui/ui.md` §2.6.2c1 当前写「已采集 = `real_name` 非空 → 只读」；实际代码按 `face_verified` 只读，且未覆盖「已核身但字段缺项可补录」 | `docs/spec/ui/ui.md:1086-1096` |
| F11 | 本单不新增 DB 列/迁移：`users` 已有 5 个身份字段与证件照字段；无 schema 变更 | `backend/models/models.go:41-50`、`backend/database/migrations/20260827001_user_id_verification.up.sql`、`20260831001_add_id_card_verification_fields.up.sql` |
| F12 | 端点存在性（只读核对）：`POST /api/user/face-verify/token`、`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/history`、`GET /api/admin/user-management/:id`、`PUT /api/admin/user-management/:id/id-card` 均已在 `backend/main.go` 注册；本单**不改路由** | `backend/main.go:375-379`、`:496-507`、`:812-818` |
| F13 | PC 无 jsdom/@testing-library/vitest；既有真实 DOM 证据形态 = esbuild 打包真实组件 + headless Chromium（`scripts/verify-3492-ui.mjs` / `verify-3298.mjs` 可复用） | `frontend-pc/package.json`；`scripts/verify-3492-ui.mjs` |
| F14 | 现有 `face_review_1791_test.go` 的已采录 fixture 已含 5 项（`setupReviewUserCollected`），本单收紧谓词后既有断言保持通过；需新增半采录红绿用例 | `backend/handlers/face_review_1791_test.go:355-413` |
| F15 | 3 个既有测试依赖「半采录（仅姓名+证号）空载荷 approve 200」旧语义，移除兼容绕过后按 D1 将返回 400 而变红，必须按 AGENTS.md §语义变更翻转旧断言/夹具：`TestIdentityRequeueClosure3166`（`seedUser` 只写姓名+证号，`:367-376` 空载荷 approve）、`TestFaceReviewNameCheck_HistoryRejectCodeFilter_3298`（共享 `newFrhEnv` 的 `userR` 只写姓名+证号，`:305-308` 空载荷 approve） | `backend/handlers/identity_requeue_3166_test.go:56-78`、`:367-376`；`backend/handlers/face_review_history_test.go:58-65`；`backend/handlers/face_review_name_check_3298_test.go:305-308` |

## 1. 变更设计（实现前锁定）

### 1.1 唯一口径：完整实名信息 = 5 项全部非空

后端新增/收敛唯一判定（替换 `userHasCoreIDInfo` 的语义并改名，避免旧名误导）：

```go
// userHasCompleteIDInfo 判断用户 5 项实名信息是否完整：
// real_name / id_card_no / id_card_expire / id_card_authority / id_card_address
// 均非空（TrimSpace 后）。仅姓名+证号（如自动核身 token 预写）或任何缺项 = 未采录，
// 必须由员工在人工审核弹窗按证件照补齐 5 项。
func userHasCompleteIDInfo(u *models.User) bool { ... }
```

- `Queue`：`id_info_collected = userHasCompleteIDInfo(user)`；仅完整时返回姓名/掩码证号/有效期/签发机关/住址摘要，半采录返回 `id_info_collected=false`（前端进入 5 项录入分支，员工按证件照重新填写完整 5 项）。
- `Review`：`collected = targetUserFound && userHasCompleteIDInfo(&targetUser)`；`!collected` 时强制请求携带 5 项（既有 400 文案不变），并通过后将请求 5 项一并写入 `users`；`collected=true` 保持既有「只读摘要 + 不覆盖已存字段」语义（#1822 防覆盖不倒退）。
  - **禁止任何兼容绕过**：不得保留「`userHasCoreIDInfo`（仅姓名+证号）+ 空载荷 → 视为 collected」的旧兼容分支（Round 1 Bug 1）。半采录用户无论请求是空载荷还是缺 3 项的 2 字段载荷，均返回 400，保持 `face_verified=false` 与 batch `pending`，不得写审批快照。
- 快照：`!collected` 走请求值，`collected` 走库内完整 5 项 → 新审批快照必然含全 5 项（证件号仍仅掩码）。

### 1.2 历史详情补全：快照优先，缺字段回退用户当前值（只展示，不回写）

- `History` 的用户预查 `Select` 扩展为 `id, name, real_name, id_card_no, id_card_expire, id_card_authority, id_card_address`。
- 组装每行时：先套用 `audit_logs.details` 快照；随后对**快照缺失（空字符串）**的展示字段回退用户当前值：
  - `IDCardNoMasked` ← `maskIDCardNo(*u.IdCardNo)`（仍仅后四位）；
  - `IDCardExpire` / `IDCardAuthority` / `IDCardAddress` ← 用户当前列；
  - `RealName` 保留既有回退逻辑。
- 快照已有值**永远优先**（后续资料变更不覆盖历史已记录字段）；本回退只救旧审批缺键/缺字段，不回写 `audit_logs`。
- 当管理员在用户详情补齐 3 项后，旧审批历史详情即可补齐展示；用户仍未补录前仍显示 `-`（数据库确无该值，不伪造）。

### 1.3 PC 用户详情：已核身但未补全时允许补录证件元数据

新增纯函数模块 `frontend-pc/src/utils/idCardInfo.js`（唯一判定，页面与测试共用）：

```js
export const ID_CARD_FIELDS = ['real_name', 'id_card_no', 'id_card_expire', 'id_card_authority', 'id_card_address']
export function isIdCardComplete(user) { ... }            // 5 项 trim 后均非空
export function resolveIdCardEditState(user) {            // 返回 { complete, readOnly, lockIdentity, canSave, showIncompleteTag }
  // - face_verified && complete  -> readOnly=true, canSave=false
  // - face_verified && !complete -> readOnly=false, lockIdentity=true, canSave=true, showIncompleteTag=true
  // - !face_verified && has real_name -> readOnly=false, lockIdentity=false, canSave=true
  // - 其他（无 real_name 但有照片/无照片）-> 维持既有可编辑/空态分支
}
```

`UserManagement.jsx`：
- `idCardStatus` / 区块标签：`verified` 且 `!complete` 追加黄色 Tag「待补全」；`verified` 且 `complete` 保持「已核身」。
- 表单 `disabled` 改用 `editState.readOnly`；`真实姓名`/`身份证号` 两个 `Form.Item` 在 `editState.lockIdentity` 时单独 `disabled`（已核身身份不可改）；`有效期`/`签发机关`/`住址` 在 `verified && !complete` 时可编辑；「保存」按钮仅在 `canSave` 显示/可用（`data-testid="id-card-save"` 便于渲染证据）。
- 保存仍走既有 `PUT /api/admin/user-management/:id/id-card`，补齐后 `loadDetail` 刷新 → 标签变回「已核身」，表单只读；历史详情由 §1.2 回退展示补齐后的值。
- 不改后端 `UpdateIdCard` 的身份变更失效语义与通知（D2/Out of Scope）。

### 1.4 PC 审核弹窗与用户详情控件对照

| 角色 | 状态 | 位置 | 操作 | 控件（PC，可见可点） |
|------|------|------|------|----------------------|
| 平台员工 | 半采录（仅姓名+证号，缺 3 项） | `/face-review` 通过弹窗 | 按证件照补录 5 项并确认姓名一致后通过 | 5 个 `Input`（`#approve-real-name` 等）+ 确认 `Checkbox` + 「确认通过」（未勾选/缺项禁用） |
| 平台员工 | 完整 5 项已采录 | `/face-review` 通过弹窗 | 只读核对摘要 + 确认姓名一致后通过 | 只读摘要（姓名/掩码证号/有效期/签发机关/住址）+ 确认 `Checkbox` + 「确认通过」 |
| 平台员工 | 已核身但缺 3 项 | `/users` 用户详情 → 身份证信息 | 补录有效期/签发机关/住址并保存 | 3 个可编辑 `Input` + 「保存」按钮（`data-testid="id-card-save"`）；姓名/证号只读 |
| 平台员工 | 已核身且 5 项完整 | `/users` 用户详情 → 身份证信息 | 只读查看 | 5 项只读回显；无「保存」按钮 |
| 平台员工 | 审核历史 | `/face-review` → 审核历史 → 查看详情 | 查看完整快照/回退补全信息 | 详情弹窗显示姓名/掩码证号/有效期/签发机关/住址 |

### 1.5 测试与证据设计

- 新增 `backend/handlers/face_review_idcard_complete_3519_test.go`（真实 PG 测试库；复用同包 `faceReviewRouter`/`setupReviewUser*`）：
  - `TestFaceReview_3519_QueuePartialNotCollected`：仅 `real_name`+`id_card_no` 的用户出现在队列 → `id_info_collected=false`、无完整摘要；
  - `TestFaceReview_3519_PartialApproveRequiresFiveFields`：半采录 approve **同时覆盖两种缺项载荷**——（a）缺 `id_card_expire/authority/address` 的 2 字段载荷与（b）完全空载荷 `{"action":"approve","name_matches_id_card":true}`——均返回 400，且 `face_verified=false` / batch 保持 `pending`、不写审批快照；
  - `TestFaceReview_3519_PartialApproveWritesAllFiveAndSnapshot`：半采录 approve 带 5 项 + `name_matches_id_card:true` → `users` 5 项齐全 + `audit_logs.details` 快照含有效期/签发机关/住址且证件号仅掩码；
  - `TestFaceReview_3519_CompleteStillProtected`：完整 5 项用户按旧方式只读确认通过 → 5 项未被空值覆盖（#1822 语义保持）。
  - `TestFaceReviewHistory_3519_FallbackMissingSnapshotFields`：旧快照缺 3 项 + 用户当前已补齐 → history 返回补齐后的 3 项与掩码证号；
  - `TestFaceReviewHistory_3519_SnapshotWinsOverCurrent`：快照已有值且与用户当前值不同 → 返回快照值（不被当前值覆盖）。
- 既有半采录空载荷夹具/断言翻转（AGENTS.md §语义变更必须翻转旧断言；文件已列入 `### Files`，不得靠保留兼容绕过变绿）：
  - `backend/handlers/identity_requeue_3166_test.go`：`seedUser`（`:58-78`）的 `realInfo=true` 夹具与 `:367-376` 的 approve 改为完整 5 项（身份复审场景走 `collected=true` 只读通过），保持 `APPROVE_IDENTITY_RESTORES_VERIFIED` 断言；如需覆盖空载荷 400 另在 3519 测试文件断言。
  - `backend/handlers/face_review_history_test.go` + `backend/handlers/face_review_name_check_3298_test.go`：共享 `newFrhEnv` 的 `userR`（`:58-65`）补齐完整 5 项或 approve 请求携带 5 项，使 `#3298` 通过批次仍为 200；`TestFaceReviewNameCheck_HistoryRejectCodeFilter_3298` 的过滤断言不变。
  - Work Summary 必须列出上述语义翻转清单（旧期望 → 新期望 + 理由），且旧夹具不得保留「半采录 2 字段 + 空载荷 200」路径。
- 新增 `frontend-pc/tests/idCardInfo-3519.test.mjs`（`node --test`，6 个用例）：`isIdCardComplete` 全 5 项/空串/空白/缺任一；`resolveIdCardEditState` 四态（verified complete / verified partial / collected / provided）与负例断言（半采录绝不能判 complete；verified partial 绝不能 readOnly）。
- 新增 `scripts/verify-3519.mjs`（esbuild + headless Chromium，复用 `verify-3492-ui.mjs` 模式）：
  - `approve`：渲染真实 `FaceReviewApproveModal`；fixture A=半采录（`id_info_collected:false`）→ 5 个输入可见、未填写/未勾选时「确认通过」禁用、填写 5 项并勾选后提交载荷含 5 项且 `name_matches_id_card:true`；fixture B=完整已采录摘要含全部 5 项；植入副本（强制把 A 当 collected 只读）负例判红。
  - `userdetail`：用 fetch mock 渲染真实 `UserManagement` 页面并打开用户详情 → 展开「身份证信息」：fixture A=已核身缺 3 项 → 3 字段可编辑、姓名/证号 disabled、「待补全」Tag 可见、保存按钮可见，输入并点击保存 → 捕获 `PUT .../id-card` 请求体含新填 `id_card_expire/authority/address`；fixture B=已核身 5 项完整 → 表单只读、无保存按钮；植入副本（恢复 `disabled = verified` 全禁用）负例判红。
- 新增 `scripts/verify-3519.sh`：r1–r6 六模式，沿用 `verify-lib.sh` + `go-test-guard.sh` + `heavy-run.sh` 约定；go 用例只用 `-run` 定向选择器；Chromium 缺失 exit 2。

### 1.6 文档

- `docs/spec/api/api.md`：queue `id_info_collected` 定义为 5 项完整；approve 校验「5 项完整（库内或请求）」；history 快照缺字段回退 `users` 当前值（仅展示）。
- `docs/spec/ui/ui.md`：§2.6.2c 审核弹窗未采录/已采录口径（已采录 = 5 项完整；半采录走 5 项输入）；§2.6.2c1 用户详情表新增「已核身·待补全」可补录 3 项，完整才只读。
- `docs/cases/id-photos.md`：人工审核规则与详情规则同步「仅姓名+证号视为未采录，需员工按证件照补录 5 项；已核身缺字段可在用户详情补录有效期/签发机关/住址」。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 均在 `AGENTS.md` §Core Documents 清单内；`docs/cases/id-photos.md` 为实名认证用例权威。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | queue/approve 未明确 `id_info_collected` 是「仅姓名+证号」还是 5 项完整；history 快照缺字段无回退说明 | queue 段写明 `id_info_collected=true 当且仅当 5 项实名信息均非空，缺项按未采录处理`；approve 段写明 `未采录（含仅姓名+证号半采录）必填 5 项并落库`；history 段写明 `快照缺字段时回退 users 当前值（仅展示不回写）` | 语义收紧会影响前后端与既有调用方；不写清会出现「半采录还能 spec 通过」口径漂移 |
| `docs/spec/ui/ui.md` | §2.6.2c1 写「已采集 = `real_name` 非空 → 只读」，无「已核身待补全」态；§2.6.2c 未说明半采录弹窗分支 | 审核弹窗写明 `已采录 = 5 项完整（只读摘要）；半采录/未采录 = 5 项输入`；用户详情表改为 `已核身·待补全：可补录有效期/签发机关/住址（姓名/证号锁定）+ 保存`、`完整才只读`，新增「待补全」标签 | 用户截图中的两个页面都由该设计口径驱动，必须与实现一致 |
| `docs/cases/id-photos.md` | 人工审核规则只写「未采录必填 5 项」，未覆盖自动核身 token 预写姓名+证号留下的半采录；用户详情规则写 `real_name` 非空只读 | 人工审核规则补 `仅姓名+身份证号视为未采录，员工需按证件照补录完整 5 项`；用户详情规则补 `已核身缺字段可补录 3 项，补齐后历史快照展示回退补齐` | 用例是审核/详情验收来源，避免再次按半采录放行 |

> 与核心文档**无冲突**：既有「不展示身份证号明文」「顾客端不自行填写实名」「#1822 已完成用户不覆盖」口径保持不变；本单只是把「已采录」收紧为 5 项完整并开放已核身缺项的补录入口。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端审核完整性：半采录判未采录、approve 强制 5 项（2 字段缺项与空载荷均 400）并落库全 5 项+快照全 5 项；完整用户仍不覆盖；#3166/#3298 旧夹具按新语义翻转通过 | `backend/handlers/face_review.go`、`backend/handlers/face_review_idcard_complete_3519_test.go`、`backend/handlers/identity_requeue_3166_test.go`、`backend/handlers/face_review_history_test.go`、`backend/handlers/face_review_name_check_3298_test.go` | `GET /api/admin/face-review/queue` / `POST /api/admin/face-review/:batchId` → `bash scripts/verify-3519.sh r1` | 真实 PG 测试库；fixture=仅姓名+证号半采录 / 完整 5 项 / approve 缺 3 项（2 字段）/ approve 空载荷 / approve 带 5 项 | backend（Go 定向用例，真实 handler+DB） | `R1_QUEUE_PARTIAL_NOT_COLLECTED=1`、`R1_QUEUE_COMPLETE_COLLECTED=1`、`R1_APPROVE_PARTIAL_MISSING_FIELDS_400=1`、`R1_APPROVE_PARTIAL_WRITES_ALL5=1`、`R1_SNAPSHOT_HAS_ALL5=1`、`R1_COMPLETE_NO_OVERWRITE=1`、`R1_CASES_PASSED=4` | `bash scripts/verify-3519.sh r1 > docs/evidence/3519/R1-approve-complete.txt 2>&1` |
| R2 历史详情补全：快照缺 3 项回退用户当前值（掩码仍仅后四位），快照已有值优先 | `backend/handlers/face_review.go`、`backend/handlers/face_review_idcard_complete_3519_test.go` | `GET /api/admin/face-review/history` → `bash scripts/verify-3519.sh r2` | 真实 PG；fixture=旧快照缺 3 项但用户当前已补齐 / 快照与当前值不同 | backend（Go 定向用例，真实 handler+DB） | `R2_FALLBACK_EXPIRE=1`、`R2_FALLBACK_AUTHORITY=1`、`R2_FALLBACK_ADDRESS=1`、`R2_FALLBACK_MASKED=1`、`R2_SNAPSHOT_WINS=1`、`R2_CASES_PASSED=2` | `bash scripts/verify-3519.sh r2 > docs/evidence/3519/R2-history-fallback.txt 2>&1` |
| R3 PC 审核弹窗 DOM：半采录 fixture 显示 5 个输入，缺项/未勾选禁用通过，填全并勾选后载荷含 5 项；完整 fixture 只读摘要含全 5 项 | `frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`scripts/verify-3519.mjs` | 真实 DOM `render(` + 输入/点击 → `bash scripts/verify-3519.sh r3` | fixture A=半采录 `id_info_collected:false`；B=完整已采录；植入副本（A 强制只读） | PC（headless Chromium 真实 DOM，`evidence_type: render`） | `R3_PARTIAL_FIVE_INPUTS=1`、`R3_PARTIAL_SUBMIT_DISABLED=1`、`R3_PARTIAL_PAYLOAD_ALL5=1`、`R3_COMPLETE_SUMMARY_ALL5=1`、`R3_RENDER_ERRORS=0`、`R3_PLANT_FORCE_COLLECTED_RED=1` | `bash scripts/verify-3519.sh r3 > docs/evidence/3519/R3-approve-modal.txt 2>&1` |
| R4 PC 用户详情 DOM：已核身缺 3 项时可编辑 3 字段、姓名/证号锁定、显示「待补全」与保存，保存 PUT 带新填 3 项；完整已核身只读无保存 | `frontend-pc/src/pages/System/UserManagement.jsx`、`frontend-pc/src/utils/idCardInfo.js`、`scripts/verify-3519.mjs` | 真实 DOM `render(` + 点击详情/展开/输入/保存 → `bash scripts/verify-3519.sh r4` | fixture A=已核身缺 3 项；B=已核身 5 项完整；植入副本（恢复全禁用） | PC（headless Chromium 真实 DOM，`evidence_type: render`） | `R4_PARTIAL_FIELDS_EDITABLE=1`、`R4_PARTIAL_IDENTITY_LOCKED=1`、`R4_PARTIAL_SAVE_VISIBLE=1`、`R4_PARTIAL_TAG_SHOWN=1`、`R4_SAVE_PUT_HAS_METADATA=1`、`R4_COMPLETE_READONLY=1`、`R4_RENDER_ERRORS=0`、`R4_PLANT_OLD_READONLY_RED=1` | `bash scripts/verify-3519.sh r4 > docs/evidence/3519/R4-userdetail-edit.txt 2>&1` |
| R5 三份文档口径同步（api 完整谓词+历史回退、ui 待补全可补录、cases 半采录规则） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3519.sh r5` | 修后干净树（静态锚点计数） | 文档（仓库内 Markdown） | `R5_API_COMPLETE_SEMANTICS=1`、`R5_API_HISTORY_FALLBACK=1`、`R5_UI_USERDETAIL_EDITABLE=1`、`R5_UI_REVIEW_MODAL_COMPLETE=1`、`R5_CASES_PARTIAL_REENTRY=1` | `bash scripts/verify-3519.sh r5 > docs/evidence/3519/R5-docs.txt 2>&1` |
| R6 前端纯函数/接线/ESLint/构建（`evidence_type: static`，见 D6） | `frontend-pc/src/utils/idCardInfo.js`、`frontend-pc/src/pages/System/UserManagement.jsx`、`frontend-pc/tests/idCardInfo-3519.test.mjs` | `node --test` + `npx eslint` + `npm run build` → `bash scripts/verify-3519.sh r6` | Node 22；修后源码真身；6 个纯函数/接线用例（含负例） | PC（static 接线/单测/构建，见 D6） | `R6_NODE_TESTS_PASSED=6`、`R6_NEG_PARTIAL_NOT_COMPLETE=1`、`R6_NEG_VERIFIED_INCOMPLETE_NOT_READONLY=1`、`R6_SOURCE_HELPER_WIRED=1`、`R6_ESLINT_NO_UNDEF=0`、`R6_PC_BUILD_EXIT=0` | `bash scripts/verify-3519.sh r6 > docs/evidence/3519/R6-wiring.txt 2>&1` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `setupReviewUserPartial3519`（real_name+id_card_no 仅两项）与 `setupReviewUserComplete3519`（5 项齐全）+ pending batch；请求体四态：缺 3 项（2 字段载荷）/ 空载荷 `{"action":"approve","name_matches_id_card":true}` / 带 5 项+confirm / 完整用户只带 confirm；另含 #3166/#3298 翻转后的完整 5 项夹具 | `FaceReviewHandler.Queue` / `FaceReviewHandler.Review`（`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`），旧路径 `TestIdentityRequeueClosure3166` / `TestFaceReviewNameCheck_HistoryRejectCodeFilter_3298` | `docs/evidence/3519/R1-approve-complete.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 旧审批 audit_logs 快照缺 3 项 + 用户当前 5 项已补齐；另一条快照值与当前值不同 | `FaceReviewHandler.History`（`GET /api/admin/face-review/history`） | `docs/evidence/3519/R2-history-fallback.txt` |
| R3 | DOM A=`{kind:'registration', id_info_collected:false, id_photos:[front,back]}`；B=`{...collected:true, real_name:'王五', id_card_no_masked:'****1234', id_card_expire:'2036-03-03', id_card_authority:'北京市公安局', id_card_address:'北京市朝阳区XX路3号'}` + 植入副本 | `render(<FaceReviewApproveModal open record=… onSubmit=…>)`（真实组件，headless Chromium） | `docs/evidence/3519/R3-approve-modal.txt` |
| R4 | 页面 fetch mock：列表 1 用户 + 详情 A（`face_verified:true`, 仅 name+id）与 B（5 项齐全）；点击详情/展开/输入/保存；植入副本 | `render(<UserManagement/>)`（真实页面，MemoryRouter + fetch mock，headless Chromium） | `docs/evidence/3519/R4-userdetail-edit.txt` |
| R5 | 仓库内三份 Markdown 真身 | `bash scripts/verify-3519.sh r5`（`grep -c` 静态锚点，无网络/无 DB） | `docs/evidence/3519/R5-docs.txt` |
| R6 | 修后源码真身 + `frontend-pc/tests/idCardInfo-3519.test.mjs` 6 用例；Node 22；`npx eslint`；`npm run build` | `node --test frontend-pc/tests/idCardInfo-3519.test.mjs`、`cd frontend-pc && npx eslint src/utils/idCardInfo.js src/pages/System/UserManagement.jsx`、`cd frontend-pc && npm run build` | `docs/evidence/3519/R6-wiring.txt` |

### Assertions

- headers：六条产物首行严格为 `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- section order：R5 断言 `api.md` 的 queue/approve 语义位于对应接口段内、history 回退说明位于 history 段内；`ui.md` 的待补全行位于 §2.6.2c1 表内；`cases/id-photos.md` 半采录规则位于人工审核流程段内。
- row count：R1 恰 4 个顶层用例 `--- PASS`、R2 恰 2 个顶层用例 `--- PASS`（`gtg_verify_log` 计数，零匹配/全 skip 即 FAIL）；R6 恰 6 个 node test PASS；R3/R4/R5 为单脚本测量行。
- ID set：R1 `{R1_QUEUE_PARTIAL_NOT_COLLECTED, R1_QUEUE_COMPLETE_COLLECTED, R1_APPROVE_PARTIAL_MISSING_FIELDS_400, R1_APPROVE_PARTIAL_WRITES_ALL5, R1_SNAPSHOT_HAS_ALL5, R1_COMPLETE_NO_OVERWRITE, R1_CASES_PASSED}`；R2 `{R2_FALLBACK_EXPIRE, R2_FALLBACK_AUTHORITY, R2_FALLBACK_ADDRESS, R2_FALLBACK_MASKED, R2_SNAPSHOT_WINS, R2_CASES_PASSED}`；R3 `{R3_PARTIAL_FIVE_INPUTS, R3_PARTIAL_SUBMIT_DISABLED, R3_PARTIAL_PAYLOAD_ALL5, R3_COMPLETE_SUMMARY_ALL5, R3_RENDER_ERRORS, R3_PLANT_FORCE_COLLECTED_RED}`；R4 `{R4_PARTIAL_FIELDS_EDITABLE, R4_PARTIAL_IDENTITY_LOCKED, R4_PARTIAL_SAVE_VISIBLE, R4_PARTIAL_TAG_SHOWN, R4_SAVE_PUT_HAS_METADATA, R4_COMPLETE_READONLY, R4_RENDER_ERRORS, R4_PLANT_OLD_READONLY_RED}`；R5 `{R5_API_COMPLETE_SEMANTICS, R5_API_HISTORY_FALLBACK, R5_UI_USERDETAIL_EDITABLE, R5_UI_REVIEW_MODAL_COMPLETE, R5_CASES_PARTIAL_REENTRY}`；R6 `{R6_NODE_TESTS_PASSED, R6_NEG_PARTIAL_NOT_COMPLETE, R6_NEG_VERIFIED_INCOMPLETE_NOT_READONLY, R6_SOURCE_HELPER_WIRED, R6_ESLINT_NO_UNDEF, R6_PC_BUILD_EXIT}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R1_CASES_PASSED=4`、`R2_CASES_PASSED=2`、`R6_NODE_TESTS_PASSED=6`；`R3_RENDER_ERRORS=0`、`R4_RENDER_ERRORS=0`；`R6_ESLINT_NO_UNDEF=0`、`R6_PC_BUILD_EXIT=0`；其余 token=`1`。
- provenance：六条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R1 恢复旧 `userHasCoreIDInfo`（仅两项）→ `R1_QUEUE_PARTIAL_NOT_COLLECTED` 与 `R1_APPROVE_PARTIAL_MISSING_FIELDS_400` 变 0；保留/恢复「半采录 + 空载荷 → collected=true」兼容绕过 → `R1_APPROVE_PARTIAL_MISSING_FIELDS_400` 变 0（空载荷返回 200 且不落 400）；快照漏写 3 项 → `R1_SNAPSHOT_HAS_ALL5` 变 0；覆盖完整用户 → `R1_COMPLETE_NO_OVERWRITE` 变 0；R2 忽略快照缺失回退 → `R2_FALLBACK_EXPIRE` 变 0；R3 植入副本把半采录当 collected → `R3_PLANT_FORCE_COLLECTED_RED` 变 0；R4 植入副本恢复 `disabled=verified` → `R4_PLANT_OLD_READONLY_RED` 变 0；R5 删除任一文档锚点/改回旧口径 → 对应 token 变 0；R6 去掉完整性谓词或让半采录判 complete → `R6_NEG_PARTIAL_NOT_COMPLETE` 变 0。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| 审核历史详情有效期/签发机关/住址显示 `-`（截图） | 顾客先请求自动核身 token（落库姓名+证号）后转人工审核，员工通过时 3 项未采录 | `userHasCoreIDInfo` 仅认姓名+证号，半采录被判已采录，approve 跳过 5 项写入 | 既有已采录 fixture 含全 5 项，未覆盖半采录 | 队列标签「实名已采录」/ approve 载荷/快照 | 后端唯一谓词 `userHasCompleteIDInfo` + Review 必填 5 项 | R1 半采录 approve 缺 3 项 400 + 带 5 项写全 5 项与快照 | 谓词收敛为 5 项完整，新增半采录红绿用例 |
| 用户详情「身份证信息」3 项空白且保存按钮不可用 | 自动核身通过后 `face_verified=true`，但 token 只写 2 项 | 前端 `disabled={idCardStatusTag==='verified'}` 一刀切只读 | 无组件/DOM 级渲染断言，仅静态看代码 | 用户详情/其他表单禁用规则 | 前端 `resolveIdCardEditState`：已核身缺项开放 3 项补录 | R4 已核身缺 3 项可编辑可保存 + PUT 带新值 | 纯函数唯一判定 + 渲染证据覆盖四态 |
| 队列把半采录用户标成「实名已采录」 | 同上 | `Queue` 用 `userHasCoreIDInfo` 决定 `id_info_collected` | 只测了完整/空两种，无半采录 | 队列/弹窗摘要 | 后端 Queue 谓词同步 | R1 半采录 `id_info_collected=false` | 队列与 Review 共用同一谓词 |
| 审核通过后快照缺 3 个证件字段 | 半采录 `collected=true` 分支快照取库内空值 | `!collected` 分支才取请求 5 项 | 快照测试只断言 `real_name` 等已有键 | 审批快照/历史详情 | Review 半采录走 `!collected` 并写全 5 项 | R1 `R1_SNAPSHOT_HAS_ALL5=1` | 快照字段断言新增 expire/authority/address + 掩码边界 |
| 管理员在用户详情补录后，旧审批历史仍显示 `-` | 旧快照缺字段，History 不回退用户当前值 | `usersByID` 只查 `real_name`，其他字段无回退 | 历史回退只测 `real_name` | history 查询/详情展示 | History 快照缺失逐字段回退 users 当前值 | R2 回退 3 项 + 快照值优先 | 明示「快照优先、仅缺字段回退、不回写」并有双用例 |
| 半采录 approve 接受 `{action:'approve', name_matches_id_card:true}` | 只校验 `collected` 分支 5 项，误判半采录为完整 | 完成谓词过松；Round 1 又发现「半采录 + 空载荷」兼容绕过使空载荷仍 200 并写缺项快照 | 负例只有完全无实名用户；首版 R1 只测 2 字段缺项载荷、未测空载荷 | 其他需要「完整度」的校验 | 同 R1；移除全部兼容绕过，`userHasCompleteIDInfo` 为唯一门槛 | R1 2 字段缺项与空载荷均返回 400 且不改 `face_verified` / batch 保持 `pending` | `userHasCompleteIDInfo` 单一判定 + 空载荷负例断言 + 旧夹具按新语义翻转 |
| 前端仅凭构建通过/字符串存在宣告修复 | 只改后端或只看 summary 文案 | 当前 UI 控件禁用逻辑不在构建期可测 | 旧计划未对 `UserManagement` 做真实 DOM 渲染 | 其他详情弹窗是否可编辑 | R4 真实页面渲染 + 点击保存捕获 PUT | R4 DOM 断言可编辑/只读/保存载荷 | PC 证据脚本复用 `verify-3492-ui.mjs` 模式，必要时以 Owner 豁免覆盖 static 行 |
| 既有完整用户被半采录修复覆盖为空 | 误把 `collected` 全设为 false 或把只读用户当未采录 | 修复过度收紧导致覆盖已存 5 项 | 旧 #1822 防覆盖用例可能被忽略 | 完整用户 approve/编辑 | 保留 `collected=true` 只读保护，仅 `!collected` 写 5 项 | R1 `R1_COMPLETE_NO_OVERWRITE=1` | 新旧用例并列锁定；D1 写明只收紧「已采录」定义 |
| 半采录来源未在文档/用例标明，后续再次分叉 | 自动核身 token 只写 2 项、人工审核文档只写「未采录 5 项」 | 文档与用例缺少半采录形态 | 文档无静态锚点断言 | `api.md`/`ui.md`/`cases` | 三份文档同步半采录口径 | R5 五处锚点命中 | 文档先于代码同步（Core Update）+ 静态锚点行情 |

## Input Truth & Tool Preflight

- **Source of truth**：① 后端审核/历史以 `backend/handlers/face_review.go` 的 `Queue`/`Review`/`History` 为准；② 前端审核弹窗以 `frontend-pc/src/components/FaceReviewModals.jsx` + `frontend-pc/src/utils/faceReviewCheck.js` 为准；③ 用户详情以 `frontend-pc/src/pages/System/UserManagement.jsx` 为准；④ 自动核身落库字段以 `backend/handlers/face_verify.go` 为准；⑤ 文档真值 = `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/id-photos.md` 当前文本；⑥ 旧语义翻转范围 = `backend/handlers/identity_requeue_3166_test.go`、`backend/handlers/face_review_history_test.go`、`backend/handlers/face_review_name_check_3298_test.go`。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git grep -n 'userHasCoreIDInfo\|userHasCompleteIDInfo\|id_info_collected\|isIdCardComplete' origin/develop -- backend frontend-pc`；若同义实现已存在 → 停手按 `plan_gap` 回 Architect，不猜。同时核对 3 个既有测试夹具是否仍依赖半采录空载荷 200（F15），按 §1.5 翻转并记录在 Work Summary。
- **端点口径**：已只读核对 F12 六条端点均在 `backend/main.go` 注册；本单不改路由/HTTP 方法，不新增端点。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3519/plan.md --checklist` 与 `--lint-plan`；`go test -run` 选择器在 heavy 上先 `-list` 确认非空（r1=4、r2=2 个顶层用例）；Chromium/esbuild 存在性由 `verify-3519.mjs` 的 `findChrome()` 判定，缺失 → `CHROMIUM_NOT_FOUND`（exit 2，**不得**当 PASS）。
- **输入损坏拒绝**：r1–r2 若被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红。
- **核心文档一致性**：命中 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` → 已在 `## Core Update` 登记；`docs/cases/id-photos.md` 非 Core Documents，但属实名认证用例权威，一并同步。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 在 heavy worker 生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 「已采录/完整实名」唯一判定 = 5 项（`real_name`/`id_card_no`/`id_card_expire`/`id_card_authority`/`id_card_address`）TrimSpace 后全部非空；仅姓名+证号 = 未采录，approve 必填 5 项并写入（不预填半采录摘要，避免泄露明文证号与半覆盖）；**空载荷与缺项载荷一律 400，禁止任何兼容绕过**（Round 1 Bug 1） | Architect（本单） | 截图与 F1–F7 证明半采录是根因；#1822 只要求「完整已存不覆盖」，不要求「半采录可跳过」 | 若 Owner 要求半采录仅补 3 项而非重填 5 项 → 另立需求（需队列返回可编辑字段与掩码/明文边界设计），本单按 5 项完整口径 |
| D2 已核身但缺项的用户详情只开放 3 个证件元数据字段（有效期/签发机关/住址）补录；`real_name`/`id_card_no` 锁定不可改；完整已核身保持只读；不改变 `face_verified` 状态与 `UpdateIdCard` 既有语义 | Architect（本单） | F7/F8：缺口只在 UI 禁用；锁定身份字段避免已验证身份被改写；补齐元数据不需要重做核身 | 若需已核身用户改姓名/证号 → 另立身份变更与核身失效 Issue，本单不扩面 |
| D3 历史详情「快照已有值优先；仅空字段回退 `users` 当前值（仅展示，不回写快照）」；证件号回退仍按 `maskIDCardNo` | Architect（本单） | 截图中的旧审批快照已缺字段；#2242 规定快照为审批时留存值，回退只补空白，不替换已记录值 | 若 Owner 要求历史严格不读当前值 → 保留 `-` 并通过用户详情补录；本单以「显示完整」优先且不篡改快照 |
| D4 不做 OCR 自动填充（`/api/user/idcard-ocr` 仍仅担保人流程使用），不自动从证件照提取 3 项；员工人工核对录入 | Architect（本单） | 本单根因是「半采录被当完整」与「已核身无法补录」；OCR 需要外部配置，不能作为可用性前提 | 若 Owner 要求自动识别 → 另立 Issue（需 OCR 配置/降级与准确率验收） |
| D5 无 DB schema 变更、无迁移、无模型列变更；不改 `backend/models/models.go` | Architect（本单） | 所需 5 列与 `face_capture_batches`/`audit_logs` 均已有；新增列会触发启动 schema 校验与迁移工件 | 需要新增字段时回 Architect 重写计划并走迁移流程 |
| D6 前端证据形态：R3/R4 = 真实 DOM（esbuild 打包真实组件/页面 + headless Chromium `render(`/点击/输入），R5/R6 = 文档静态锚点 + node --test + ESLint/构建，按 **Owner 豁免（UI static exemption）** 登记 | Architect（本单） | `frontend-pc` 无 jsdom/@testing-library/vitest（F13），既有 #3298/#3492 同形态；R3/R4 才是控件可见可点判据，R5/R6 不替代渲染 | 若审计要求 R6 也做 DOM → 需先为 PC 建组件测试基础设施（另立 Issue），不得把 static 断言写成 render 证据 |
| D7 全量回归归属：本单独立 Issue（无 `Parent:`），`go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例 | Architect（本单） | `pre-ready-check.sh` 的 P5 定义 | 合同行出现全量套件 → `E_SUBTASK_GATE` / `E_LOCAL_FULL_SUITE`，回 Architect 改合同 |
| D8 每条矩阵行至少一条负例断言；后端/前端均需有「旧行为不再发生」的负例（半采录不算完整、缺失字段 400、快照缺字段回退、旧只读禁用被负例检出） | Architect（本单） | #2339/#2435 长返工教训（只堆正向会让「根本没改」判绿） | 任一负例无法执行（缺夹具/缺注入点）→ 回 Architect 调整行，不得静默删除 |
| D9 既有 #3166/#3298 夹具/断言按新语义翻转（AGENTS.md §语义变更必须翻转旧断言）：身份复审场景 seed/请求补齐完整 5 项或显式断言新 400；不得保留半采录空载荷 200 兼容绕过；3 个既有测试文件纳入 `### Files` 并在 Work Summary 列出翻转清单 | Architect（本单） | Round 1 Bug 1 + Issue 评论 plan_gap：移除兼容绕过后两既有测试必红，且 Acceptance Freeze 不允许 `/fixreview` 自行扩 Files | 若旧测试依赖其他旧语义例外 → 回 Architect 补 plan delta；不得静默放宽 D1/R1 |

## Dependencies

无

## Out of Scope

- **不做 OCR 自动填充**（D4）：不修改 `/api/user/idcard-ocr` 或移动端上传流程。
- **不改顾客端移动端页面/文案**（`frontend-mobile`）：不改 `FaceVerify.jsx` / `EditProfile.jsx`，不改自动核身 token/result 行为（D1）；自动核身 token 预写 2 项的行为保留，缺口由审核/详情补救。
- **不改 `face_verified` 语义/不新增身份变更失效逻辑**：`UpdateIdCard` 对 `real_name`/`id_card_no` 的既有语义不改（D2）；顾客端重新提交资料的信息变更逻辑不改。
- **不新增/修改路由、不新增 DB 列/迁移、不改模型**（D5）。
- **不改第二证件复审批次**（`kind=second_doc`）行为与弹窗。
- **不修改/回写既有 `audit_logs` 快照或用户数据**：历史只做读取回退（D3）；不跑数据修复 SQL。
- **不改 `UserManagement` 之外的其他页面**（订单/发货/维修等）。
- **不引入前端组件测试基础设施**（vitest/jsdom）——那会扩大本单到工具链改造（D6）。
- **不跑全量 `go test ./...` 作为合同行**（D7）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3519.sh r1` | `docs/evidence/3519/R1-approve-complete.txt` | `R1_QUEUE_PARTIAL_NOT_COLLECTED=1`、`R1_QUEUE_COMPLETE_COLLECTED=1`、`R1_APPROVE_PARTIAL_MISSING_FIELDS_400=1`、`R1_APPROVE_PARTIAL_WRITES_ALL5=1`、`R1_SNAPSHOT_HAS_ALL5=1`、`R1_COMPLETE_NO_OVERWRITE=1`、`R1_CASES_PASSED=4` | 全 `1`，`R1_CASES_PASSED=4` | 恢复旧 `userHasCoreIDInfo`（仅两项）→ `R1_QUEUE_PARTIAL_NOT_COLLECTED` 与 `R1_APPROVE_PARTIAL_MISSING_FIELDS_400` 变 0；保留/恢复半采录空载荷兼容绕过 → `R1_APPROVE_PARTIAL_MISSING_FIELDS_400` 变 0；快照漏写 3 项 → `R1_SNAPSHOT_HAS_ALL5` 变 0；覆盖完整用户 → `R1_COMPLETE_NO_OVERWRITE` 变 0 | dev |
| R2 | `bash scripts/verify-3519.sh r2` | `docs/evidence/3519/R2-history-fallback.txt` | `R2_FALLBACK_EXPIRE=1`、`R2_FALLBACK_AUTHORITY=1`、`R2_FALLBACK_ADDRESS=1`、`R2_FALLBACK_MASKED=1`、`R2_SNAPSHOT_WINS=1`、`R2_CASES_PASSED=2` | 全 `1`，`R2_CASES_PASSED=2` | 不回退缺失快照字段 → `R2_FALLBACK_EXPIRE/AUTHORITY/ADDRESS` 变 0；用当前值覆盖快照已有值 → `R2_SNAPSHOT_WINS` 变 0；返回明文证号 → `R2_FALLBACK_MASKED` 变 0 | dev |
| R3 | `bash scripts/verify-3519.sh r3` | `docs/evidence/3519/R3-approve-modal.txt` | `R3_PARTIAL_FIVE_INPUTS=1`、`R3_PARTIAL_SUBMIT_DISABLED=1`、`R3_PARTIAL_PAYLOAD_ALL5=1`、`R3_COMPLETE_SUMMARY_ALL5=1`、`R3_RENDER_ERRORS=0`、`R3_PLANT_FORCE_COLLECTED_RED=1` | `R3_RENDER_ERRORS=0`、其余 `1` | 植入副本把半采录当 collected 只读 → `R3_PLANT_FORCE_COLLECTED_RED` 变 0；半采录缺 3 项仍可提交 → `R3_PARTIAL_SUBMIT_DISABLED` 变 0；载荷漏字段 → `R3_PARTIAL_PAYLOAD_ALL5` 变 0 | dev |
| R4 | `bash scripts/verify-3519.sh r4` | `docs/evidence/3519/R4-userdetail-edit.txt` | `R4_PARTIAL_FIELDS_EDITABLE=1`、`R4_PARTIAL_IDENTITY_LOCKED=1`、`R4_PARTIAL_SAVE_VISIBLE=1`、`R4_PARTIAL_TAG_SHOWN=1`、`R4_SAVE_PUT_HAS_METADATA=1`、`R4_COMPLETE_READONLY=1`、`R4_RENDER_ERRORS=0`、`R4_PLANT_OLD_READONLY_RED=1` | `R4_RENDER_ERRORS=0`、其余 `1` | 植入副本恢复 `disabled=verified` → `R4_PLANT_OLD_READONLY_RED` 变 0；保存 PUT 未带新填 3 项 → `R4_SAVE_PUT_HAS_METADATA` 变 0；完整已核身仍可编辑 → `R4_COMPLETE_READONLY` 变 0；姓名/证号未锁定 → `R4_PARTIAL_IDENTITY_LOCKED` 变 0 | dev |
| R5 | `bash scripts/verify-3519.sh r5` | `docs/evidence/3519/R5-docs.txt` | `R5_API_COMPLETE_SEMANTICS=1`、`R5_API_HISTORY_FALLBACK=1`、`R5_UI_USERDETAIL_EDITABLE=1`、`R5_UI_REVIEW_MODAL_COMPLETE=1`、`R5_CASES_PARTIAL_REENTRY=1` | 全 `1` | 删除任一文档锚点或写回旧口径（如「仅 real_name 非空即只读」）→ 对应 token 变 0 | dev |
| R6 | `bash scripts/verify-3519.sh r6` | `docs/evidence/3519/R6-wiring.txt` | `R6_NODE_TESTS_PASSED=6`、`R6_NEG_PARTIAL_NOT_COMPLETE=1`、`R6_NEG_VERIFIED_INCOMPLETE_NOT_READONLY=1`、`R6_SOURCE_HELPER_WIRED=1`、`R6_ESLINT_NO_UNDEF=0`、`R6_PC_BUILD_EXIT=0` | `R6_NODE_TESTS_PASSED=6`、`R6_ESLINT_NO_UNDEF=0`、`R6_PC_BUILD_EXIT=0`、其余 `1` | 去掉完整性谓词（任何对象判 complete）→ `R6_NEG_PARTIAL_NOT_COMPLETE` 变 0；verified partial 误判 readOnly → `R6_NEG_VERIFIED_INCOMPLETE_NOT_READONLY` 变 0；页面未用 helper → `R6_SOURCE_HELPER_WIRED` 变 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | Go 定向用例 + 真实 PG（`-run` 选择器） |
| R2 | backend | Go 定向用例 + 真实 PG（`-run` 选择器） |
| R3 | render | headless Chromium 真实 DOM `render(` + 输入/点击交互 |
| R4 | render | headless Chromium 真实页面 DOM `render(` + 点击/输入/保存交互 |
| R5 | static | 文档锚点静态计数 |
| R6 | static | node --test + ESLint + PC build（D6 = Owner 豁免 / UI static exemption；渲染证据由 R3/R4 承担） |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3519/R1-approve-complete.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3519/R2-history-fallback.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3519/R3-approve-modal.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3519/R4-userdetail-edit.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3519/R5-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3519/R6-wiring.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- `backend/handlers/face_review.go`（完整谓词 `userHasCompleteIDInfo` + Queue/Review/History 语义与回退）
- `backend/handlers/face_review_idcard_complete_3519_test.go`（新增：R1–R2 定向用例；R1 覆盖 2 字段缺项与空载荷均 400）
- `backend/handlers/identity_requeue_3166_test.go`（既有夹具/断言翻转：完整 5 项 seed/approve，保持 `APPROVE_IDENTITY_RESTORES_VERIFIED`）
- `backend/handlers/face_review_history_test.go`（既有共享夹具 `newFrhEnv` 的 `userR` 补齐完整 5 项，配合 #3298 通过场景）
- `backend/handlers/face_review_name_check_3298_test.go`（既有 #3298 通过批次语义保持，依赖完整 5 项夹具/请求）
- `frontend-pc/src/utils/idCardInfo.js`（新增：`isIdCardComplete` / `resolveIdCardEditState` 唯一判定）
- `frontend-pc/src/pages/System/UserManagement.jsx`（已核身缺项可补录 3 项 + 待补全标签 + 保存控件）
- `frontend-pc/src/components/FaceReviewModals.jsx`（回归覆盖：半采录走 5 项输入/完整走只读摘要；如需要可最小接线）
- `frontend-pc/src/utils/faceReviewCheck.js`（回归覆盖：未采录 5 项校验/载荷）
- `frontend-pc/tests/idCardInfo-3519.test.mjs`（新增：6 用例 + 负例）
- `scripts/verify-3519.mjs`（新增：esbuild + headless Chromium DOM 渲染/交互 + 植入副本负例）
- `scripts/verify-3519.sh`（新增：r1–r6 证据 runner，`verify-lib` + `go-test-guard`）
- `docs/spec/api/api.md`（完整谓词 + approve 5 项 + history 回退说明）
- `docs/spec/ui/ui.md`（审核弹窗口径 + 用户详情「已核身·待补全」/完整只读）
- `docs/cases/id-photos.md`（半采录规则 + 用户详情补录规则）
- `docs/evidence/3519/plan.md`（本计划）
- `docs/evidence/3519/R1-approve-complete.txt`
- `docs/evidence/3519/R2-history-fallback.txt`
- `docs/evidence/3519/R3-approve-modal.txt`
- `docs/evidence/3519/R4-userdetail-edit.txt`
- `docs/evidence/3519/R5-docs.txt`
- `docs/evidence/3519/R6-wiring.txt`
- `docs/evidence/3519/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3519/pre-ready-3519.json`（持久 gate 报告）

### Workload

- Size: M
- Basis: 后端 1 handler + 1 新增测试 + 3 个既有测试夹具按新语义翻转、PC 1 页面 + 1 新 util + 2 个回归文件 + 1 node 测试、证据脚本 2 个、文档 3 份；无路由/DDL/迁移；跨前后端但改动面收敛在实名审核与用户详情；Rev 2 仅追加 3 个测试文件到 Files 并加固 R1 空载荷断言，不新增合同行/token
- Confidence: high（根因链路 F1–F14 逐条可复现；无外部依赖/无迁移风险）

*Model: DeepSeek V4.1 Flash 1214*


