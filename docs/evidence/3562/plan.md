## Accepted Plan (Rev 3)

Issue: #3562 — [Feature][UX] 恢复第二证件照类型选择：注册页与个人资料页一致必选，PC 实名审核页展示用户所选类型
Checks-Index: v1

Tags: code:go, code:js, frontend-ux, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:L,enhancement" --files "backend/handlers/user_onboarding.go,backend/handlers/registration_session.go,backend/handlers/registration_helpers.go,backend/handlers/user_staff.go,backend/handlers/face_review.go,backend/handlers/second_doc_type_3562_test.go,frontend-mobile/src/utils/secondDocType.js,frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx,frontend-mobile/src/pages/Register.jsx,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-pc/src/components/FaceReviewModals.jsx,frontend-pc/src/pages/admin/face-review/index.jsx,frontend-pc/src/utils/faceReviewCheck.js,scripts/verify-3562.sh,scripts/verify-3562.mjs,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/id-photos.md,docs/spec/features.md,docs/evidence/3562/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:L` / `enhancement` 为流程/规模标签，非任务特征（登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；渲染、构建与 Go 测试证据由 `/work` 在 heavy 结点生成。

> **Rev 2 修订（plan_gap 补丁，2026-12-17）**：仅补齐 Rev 1 遗漏的计划登记与既有夹具适配——把 `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx` 加入 `### Files`，并在该测试 weapp R1 用例点击第二证件上传槽前先选择合法类型（`edit-second-doc-type-picker` 选 `student`），使既有 #3531 用例在 D5 必选类型门禁下继续进入 uploading 态；其「uploading 期间 CTA 被 toast 阻断且无 Taro.navigateTo」断言不变。D1–D7/E1–R6 其余范围与证据 token 不变；不新增文件、不改产品行为。

> **Rev 3 修订（plan_gap 补丁，2026-12-17）**：仅补齐 Rev 2 遗漏的计划登记与既有 H5 注册页夹具适配——把 `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx` 与 `frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx` 加入 `### Files`，并在这两份既有测试中把全局 `<select>` 计数/下标定位改为仅定位省/市/区地址下拉（显式排除 D5 新增的第二证件类型 Picker，`taro-shim.js` 将其映射为 `<select>`），保留原省市区级联与地址保存/告警断言。D1–D7/E1–R6 产品行为、接口、文档口径与证据合同 token 不变；不新增产品代码路径。

> `[Core Update Required]`：本单按 Owner 2026-12-17 新要求翻转 #3162 的「无第二证件类型选择」口径，同步核心文档 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 与用例 `docs/cases/id-photos.md`、`docs/cases/cases.md`、`docs/cases/user-management.md`；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `1d2893cb5`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | #3162 已把第二证件类型退役：`POST /api/user/id-photo` 的 `side=other` 不解析、不校验、不落 `second_doc_type`；注册会话 `POST /api/auth/registration-sessions` / `POST /api/auth/registration-sessions/:id/id-photo` 不落 `id_photo_other_type`；注册完成不写 `users.id_photo_other_type`；`PUT /api/users/me` 接受并忽略 `id_photo_other_type` | `backend/handlers/user_onboarding.go:129-131,245-255`；`backend/handlers/registration_session.go:143-156,520-523,566-574`；`backend/handlers/registration_helpers.go:479-497`；`backend/handlers/user_staff.go:2304-2306` |
| 2 | 前端三处入口（weapp `ProfileComplete`、H5 `Register`、共享 `EditProfile`）当前均无类型 Picker、不提交 `second_doc_type` / `id_photo_other_type`；`IdPhotoUploader` 已支持 `extraFields` 与 `uploadPending(sid, overrideExtraFields)`，无需改上传组件 | `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:346-375`；`frontend-mobile/src/pages/Register.jsx:230-268`；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:392-426`；`frontend-mobile/src/components/IdPhotoUploader.jsx:127-139,236-246` |
| 3 | `GET /api/users/me` 仍返回 `id_photo_other_type`（历史值/当前值），`GET /api/admin/face-review/queue` 的 `faceReviewItem` 仍返回 `id_photo_other_type`（`OtherType`），`GET /api/admin/face-review/history` 返回快照 `second_doc_type`；PC 队列行当前不展示该字段，通过弹窗仅在历史值非空时显示「历史第二证件类型（只读）」，空值不渲染 | `backend/handlers/user_staff.go:1975-1998`；`backend/handlers/face_review.go:44-48,180-190`；`backend/handlers/face_review.go:697,782,866`；`frontend-pc/src/pages/admin/face-review/index.jsx:145-185`；`frontend-pc/src/components/FaceReviewModals.jsx:287-310` |
| 4 | 审核 approve（`kind=second_doc`）当前不要求请求体 `second_doc_type`，不写类型；审计快照明确**不写** `second_doc_type`（#3162/#3298/#3518 断言） | `backend/handlers/face_review.go:405-420,438-447,533-560`；`backend/handlers/face_review_name_check_3298_test.go:126-146`；`backend/handlers/second_doc_3518_test.go:186-187,236` |
| 5 | #3518 的驳回重提 / 审核弹窗素材 / 状态派生已合并且须保持：`POST /api/user/id-photo` `side=other` 重置 `id_photo_other_verified=false`、幂等创建 pending `second_doc`；弹窗展示姓名/第二证件照/最近核身照片视频；PC 队列按 `kind` 分组照片（#3548） | `backend/handlers/user_onboarding.go:245-285`；`backend/handlers/face_review.go:193-258`；`frontend-pc/src/components/FaceReviewModals.jsx:32-114,280-330`；`docs/evidence/3518/plan.md` |
| 6 | 删除第二证件（用户/管理员）已清空 `id_photo_other_type` / `id_photo_other_verified` / `intro_letter_url` 并拒绝 pending `second_doc`，符合类型恢复后的清理语义，无需改动 | `backend/handlers/user_onboarding.go:397-402,680-686` |
| 7 | 相关占位测试当前断言「无类型 / 忽略类型」：`second_doc_retire_3162_test.go` 全员、`intro_letter_2057_test.go`、`registration_session_test.go::TestRegistrationSecondDocType_Persisted`、`user_staff_type_2435_test.go`、`second_doc_3518_test.go` 快照断言、`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`、`second-doc-resubmit-3518.test.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`（weapp R1 走 empty other 上传槽但未选类型，D5 门禁下须先选类型）；另 `user_id_photos_test.go`、`face_capture_second_doc_3328_test.go` 上传 `side=other` 未带类型（新校验下会 400） | 上述测试文件（origin/develop）；语义翻转清单见 `## 被翻转的既有断言` |
| 8 | 端点均已注册，本单不新增/不改路由：`POST /api/user/id-photo`、`POST /api/auth/registration-sessions`、`POST /api/auth/registration-sessions/:id/id-photo`、`PUT /api/users/me`、`GET /api/users/me`、`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/history` | `backend/main.go:381-385,804,819`；`bash scripts/api-endpoint-check.sh --extract`；端点表见 Input Truth |
| 9 | 介绍信维持 #3162 退役：`intro_letter_url` 仍为历史只读列，`side=intro` 仍接受但不落库、`40912 no_intro_letter` 不恢复；本单只恢复**类型**选择 | Owner #3562 正文仅要求恢复第二证件类型选择；`backend/handlers/user_onboarding.go:129-131`；`backend/handlers/registration_session.go:520-523` |
| 10 | 历史无类型数据可读：旧数据 `id_photo_other_type` 可为 NULL/空；审核 approve 不得因缺类型被阻塞；无类型新提交必须被新校验拒绝（旧客户端不传类型按新校验 40002 处理） | Issue #3562 需求 1/2/4；现有判定见 `backend/handlers/face_review.go:405-413` |
| 11 | D5 在 H5 注册页恢复第二证件类型 Picker 后（`taro-shim.js:126` 将 `Picker` 映射为 `<select>`），既有 H5 注册页测试 `register-address-3313.test.jsx` 以全局 `document.querySelectorAll('select')` 断言数量=2，`register-region-3558.test.jsx` 以全局 `selects()` 下标/数量断言 2/3，均会因新增第二证件类型 `select` 失败；两文件未登记于 Rev 2 Files（plan_gap 2026-12-17） | `frontend-mobile/src/taro-shim.js:126`；`frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx:53-59`；`frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx:66,113-179,205-215` |

## 变更设计（实现前锁定）

### D1 统一第二证件类型枚举与校验（后端 `backend/handlers/face_review.go` 恢复共享 helper）

- 恢复 package-level `validSecondDocType(t string) bool`（`student | teacher | work | other`）与 `secondDocTypeRequiredMessage = "second_doc_type 必填且需为 student/teacher/work/other"`；所有入口复用同一 helper，禁止各写一份 `switch`。
- 历史文案映射（用户提交/展示）：`student`=学生证、`teacher`=教职工证、`work`=工作证、`other`=其他。`教师证` 不是独立 code（历史 `SECOND_DOC_OPTIONS` 仅 4 项）；历史库若存在非标准字符串，只读展示回退原文，新写入一律按非法枚举拒绝（`40002`）。
- 介绍信参数 `intro_letter_url` 在所有入口继续接受并忽略（不校验、不落库、不返回 `40902 no_intro_letter` / `40912`）；`side=intro` 注册会话上传继续接受并忽略。

### D2 用户上传 / 注册链路强制类型并持久化

- `POST /api/user/id-photo`（`backend/handlers/user_onboarding.go::UploadIDPhoto`）：
  - `side=other` 时读取 `second_doc_type = strings.TrimSpace(c.PostForm("second_doc_type"))`；为空或非法 → HTTP 400 + `code=40002`、`message=second_doc_type 必填且需为 student/teacher/work/other`，且在任何文件保存/DB 写入之前返回（零副作用）。
  - 校验通过后：写 `id_photo_other_type = secondDocType`，同次提交重置 `id_photo_other_verified=false`，幂等确保存在一条 pending `second_doc` 批次（既有逻辑）；替换第二证件时类型随本次提交同步更新，并重新进入 `second_doc` 复审。`intro_letter_url` 忽略不落库。
  - 保留 `side=other` 需先有身份证正反面的 `40902 no_id_photo` 前置；成功响应 `message` 改为「第二证件照已提交审核」（不再声称「类型将由平台审核时指定」）。
  - 旧客户端不传类型：按新校验拒绝 `40002`（负例）。
- `POST /api/auth/registration-sessions`（`backend/handlers/registration_session.go::CreateRegistrationSession`）：
  - 请求体 `id_photo_other_type` 非空时必须通过 `validSecondDocType`，否则 `40002`（消息同 D1）；若请求同时携带 `id_photos.other` 非空而 `id_photo_other_type` 为空 → `40002`（无类型不可提交）；校验通过后写入 `registerForm.IdPhotoOtherType`（`registration_sessions.form_data`）。
- `POST /api/auth/registration-sessions/:id/id-photo`（`UploadSessionIDPhoto`）：
  - `side=other` 时读取/校验表单字段 `second_doc_type`（必填合法枚举，否则 `40002`，先于文件保存校验）；写入 `form.IDPhotos["other"]` 且 `form.IdPhotoOtherType = secondDocType`；`side=intro` 继续接受但不写 `intro_letter_url`。
- 注册完成（`backend/handlers/registration_helpers.go::completeRegistrationFromSession`，覆盖预留用户与 legacy 两条路径）：
  - 当 `form.IDPhotos["other"]` 非空且 `form.IdPhotoOtherType` 合法时，在转移照片的同一 `photoUpdates` 里写 `users.id_photo_other_type`；注册完成不再写 `intro_letter_url`。
  - 存量已创建/已支付的历史会话若 `id_photos.other` 非空但类型缺失/非法（旧版本遗留）：不阻塞已支付建户，照片照常转移、类型保持 NULL（历史只读兼容）；新入口 D2 已阻止产生此类新数据。

### D3 `PUT /api/users/me` 与 `GET /api/users/me` 类型读写

- `PUT /api/users/me`（`backend/handlers/user_staff.go::UpdateCurrentUser`）恢复 #2435 校验语义：
  - `id_photo_other_type` 提供时 trim：非空且非 `student/teacher/work/other` → `40002`（`message=id_photo_other_type 需为 student/teacher/work/other`）；当前用户已有 `id_photo_other` 且提交值 trim 为空（试图清空已有第二证件类型）→ `40002`（无类型不可保存）；无照片时允许空值/未提交。
  - 若 `id_photo_other_verified=true` 且新值 != 当前值 → `40903`（`message=第二证件类型已认证，用户不可修改`），不改库；用户要更换类型必须替换第二证件照（D2 会重置认证态并重审）。
  - 未认证时类型实际变化 → 写 `users.id_photo_other_type`（归一化 trim），响应 `data.id_photo_other_type` 回显；其他字段/identity invalidation 语义不变（类型变化不触发证件照/实名失效、不动 `face_verified`）。
- `GET /api/users/me` 已返回 `id_photo_other_type` 原始当前值；测试锁定上传/注册/保存后读取到最新类型（空历史值返回 null/空，不报错）。

### D4 审核队列 / 弹窗 / 快照展示用户所选类型（PC 审核页）

- 后端 `backend/handlers/face_review.go`：
  - `GET /api/admin/face-review/queue` 继续对每条返回用户当前 `id_photo_other_type`（`second_doc` 条目即用户本次提交所选类型；历史为空返回空串）；`id_photos` 按 kind 分组、`latest_face_capture` 与 #3548/#3518 行为不变。
  - `POST /api/admin/face-review/:batchId`：`kind=second_doc` 的 approve/reject **不要求也不采用请求体 `second_doc_type`**（保留绑定以兼容旧客户端但忽略，不改用户类型）；只写 `id_photo_other_verified=true`/批次状态。`kind=second_doc` 的审计快照（approve 与 reject 均）在用户类型非空时写 `snapshot["second_doc_type"] = trimmed(targetUser.IdPhotoOtherType)`；历史用户类型为空时省略该键（不阻塞审核）；`second_doc_photo` / `latest_face_capture_*` 保持。
  - 审核历史 `GET /api/admin/face-review/history` 已有 `second_doc_type` 来自快照，保持不变；历史空值返回 `omitempty` 空串。
- PC `frontend-pc/src/components/FaceReviewModals.jsx`：
  - 通过弹窗与驳回弹窗的 `second_doc` 分支都展示类型行：类型非空 → `data-testid="second-doc-history-type"`，文案 `第二证件类型：{中文}（用户提交，只读）`；类型为空（历史数据）→ `data-testid="second-doc-type-unset"`，文案 `第二证件类型：未指定（历史数据）`。不新增类型选择控件、不改通过门控/载荷（仍无 `second_doc_type` / 无姓名确认）。
  - 保留 #3518 的用户姓名、第二证件照、历史介绍信（若历史值）、最近核身/注册核身批次自拍照片与视频区块（`second-doc-face-capture`）与 #3548 标题/照片标签。
- PC `frontend-pc/src/pages/admin/face-review/index.jsx`：
  - 队列在「审核类型」列后新增独立「第二证件类型」列：`kind==='second_doc'` 渲染 `data-testid="queue-second-doc-type"`（中文标签，空值显示 `未指定（历史数据）`）；其他 kind 显示 `-`。不改 `faceReviewKindLabel(` 既有 2 处接线（满足 #3166/#3548 回归）。
  - 历史详情弹窗把类型行改为对 `kind==='second_doc'` 或 `second_doc_type` 非空时展示「第二证件类型」：非空中文标签，空值 `未指定（历史数据）`；不隐藏空值历史记录。
- PC `frontend-pc/src/utils/faceReviewCheck.js`：新增纯函数 `secondDocTypeLabel(value)`（空 → `未指定（历史数据）`，已知 code → 中文，未知历史值 → 原串），`SECOND_DOC_TYPE_LABELS` 四键保持不变；通过门控/载荷（不含 `second_doc_type`、不要求类型选择）保持不变。

### D5 移动端三处入口一致必选类型（H5 + weapp 共享逻辑）

- 新增共享模块 `frontend-mobile/src/utils/secondDocType.js`：导出 `SECOND_DOC_TYPES = ['student','teacher','work','other']`、`SECOND_DOC_OPTIONS`（`student`=学生证、`teacher`=教职工证、`work`=工作证、`other`=其他）、`SECOND_DOC_LABELS`、`isValidSecondDocType`；三页复用，禁止各页复制列表。
- `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`（weapp 注册资料完善）：
  - 恢复 `secondDocType` state + `Picker`（选项来自共享模块，占位「请选择第二证件类型」）；resume `form_data.id_photo_other_type` 回填；若 `form_data.id_photos.other` 存在但类型为空保留空值并要求本次选择/校验。
  - 第二证件 `IdPhotoUploader` 设 `extraFields={{ second_doc_type: secondDocType }}`、`beforeUpload`：先判身份证正反面前置（提示「请先上传身份证正反面，再上传第二证件」），再判未选类型（提示「请先选择第二证件类型」）——不选类型不发请求。
  - 提交前门禁：当用户已选/已上传第二证件（`uploadedSides.other || idPhotoOtherRef.current?.hasFile()`）且 `secondDocType` 为空 → `dialog.toast('请先选择第二证件类型')` 并中止提交（无类型不可提交）；创建 session 的 body 在提交第二证件时携带 `id_photo_other_type: secondDocType`；`uploadPending(sid)` 对 `other` 槽传 `{ second_doc_type: secondDocType }`（通过 `extraFields`）；不提交 `intro_letter_url`。
- `frontend-mobile/src/pages/Register.jsx`（H5 注册）：
  - 恢复第二证件 `Picker`/选项（共享模块）+ `secondDocType` state（可保存在草稿可选项）；`IdPhotoUploader side="other"` 设 `extraFields={{ second_doc_type: secondDocType }}` 与 `beforeUpload`（类型必选 + 身份证正反面前置；未选类型不发请求/提示）。
  - `handleRegister` 在发 `POST /api/auth/register` 之前检查：若第二证件槽已选本地图（`idPhotoOtherRef.current?.hasFile()`）且未选类型 → `dialog.alert('请先选择第二证件类型')` 并中止（负例：零注册请求）；成功后 `uploadPending()` 对 other 槽带 `second_doc_type`（后端 `PUT` 兼容路径按 D2 校验落库）。
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`（共享 H5/weapp 个人资料）：
  - 恢复 `secondDocType` state，`GET /api/users/me` 的 `id_photo_other_type` 预填（`fetchUser` 与 `refreshIdVerifyState` 同步）；渲染类型 `Picker`（共享选项；已认证时仍允许选择以便随替换照片提交新类型，仅类型变化而不换照由后端 `40903` 拦截并透传文案）。
  - `gateSecondDoc`：保留身份证正反面前置，再要求 `secondDocType` 非空（提示「请先选择第二证件类型」）；`IdPhotoUploader side="other"` 设 `extraFields={{ second_doc_type: secondDocType }}`，驳回后「重新提交第二证件照」CTA（`chooseFile()`）同样经过 `beforeUpload` 门禁：必须先选类型才可选择/上传新照；上传成功后既有 `onChange` + `refreshIdVerifyState` 刷新类型/状态（转 pending、`face_verified` 绿卡保持、不跳人脸页）。
  - 保存门禁：若已有 `idPhotoOther`（或已选新照）且 `secondDocType` 为空 → toast「请先选择第二证件类型」并阻断 `PUT /api/users/me`；`PUT` body 在 `idPhotoOther && secondDocType` 时携带 `id_photo_other_type: secondDocType`；`idPhotoOther` 为空的空槽不强制选类型（第二证件仍为可选）。
  - 历史无类型照片展示：类型为空时 Picker 显示占位「请选择第二证件类型」并在旁提示「历史数据未指定类型，请选择」（可读、不报错；保存/替换前按上述门禁要求补选）。

### D6 文档口径翻转（Core Update）

见 `## Core Update`；文档统一写明取代 #3162 类型退役口径、类型枚举/中文标签、必选与负例、历史空类型只读兼容、审核快照记录类型、介绍信继续退役。

### D7 测试与证据 runner

- 新增 `backend/handlers/second_doc_type_3562_test.go`（`testfixtures.SetupTestDB(t)` / 既有 `setupIdPhotoTestDB` / `idPhotoRouter` / `faceReviewRouter`，禁止自建连接/DDL/TRUNCATE；`seed*/setup*` 命名 + `t.Cleanup`）：
  - `TestSecondDocType3562UploadAndRegistration`（R1）：`POST /api/user/id-photo` side=other 缺类型/非法类型 → 400/40002 零落库；合法 `student` → 落库 type+photo、`id_photo_other_verified=false`、pending `second_doc`=1、介绍信传了也不落库；替换为 `teacher` → 类型更新为 teacher、pending 保持 1；缺身份证正反面 → 40902；`POST /api/auth/registration-sessions` 非法类型/带 `id_photos.other` 无类型 → 40002，合法类型落 form_data；`POST /api/auth/registration-sessions/:id/id-photo` side=other 无类型 → 40002、带 `teacher` → 落 form_data；注册完成（`applySideEffects` legacy 路径）后 `users.id_photo_other_type=="student"`、照片转移、pending `second_doc`=1、`intro_letter_url==nil`；`side=intro` 仍 200 且不落介绍信。输出合同 token（如 `R1_MISSING_TYPE_REJECTED=1`、`R1_INVALID_TYPE_REJECTED=1`、`R1_UPLOAD_TYPE_PERSISTED=1`、`R1_REPLACE_TYPE_UPDATED=1`、`R1_SESSION_TYPE_PERSISTED=1`、`R1_REGISTER_DONE_TYPE_PERSISTED=1`、`R1_INTRO_LETTER_STILL_RETIRED=1`）。
  - `TestSecondDocType3562UsersMeAndReview`（R2）：上传 `student` 后 `GET /api/users/me` 返回 `id_photo_other_type=="student"`；`PUT /api/users/me` 合法更新 `work` 200 并落库/回显、非法 `bad`→40002、已有照片清空→40002、已认证改类型→40903 且原值不变；审核队列 `second_doc` 条目返回 `id_photo_other_type=="work"`；approve 不带请求类型 200、`id_photo_other_verified=true`、`face_verified` 不变、审计快照 `second_doc_type=="work"` 且 `second_doc_photo` 仍在；旧客户端请求传 `second_doc_type=student` 不覆盖用户类型；历史无类型用户在队列返回空类型、approve 仍 200 不被阻塞、快照不写 `second_doc_type`；`GET /api/admin/face-review/history` 返回快照类型。输出合同 token（`R2_USERS_ME_TYPE=1`、`R2_PUT_TYPE_VALID=1`、`R2_PUT_TYPE_INVALID_400=1`、`R2_PUT_CLEAR_BLOCKED=1`、`R2_PUT_VERIFIED_LOCKED=1`、`R2_QUEUE_TYPE_SHOWN=1`、`R2_SNAPSHOT_TYPE_RECORDED=1`、`R2_LEGACY_EMPTY_NOT_BLOCKED=1`、`R2_HISTORY_TYPE=1`）。
- 翻转/更新既有测试（详见 `## 被翻转的既有断言`）：`backend/handlers/second_doc_retire_3162_test.go`、`intro_letter_2057_test.go`、`registration_session_test.go`、`user_staff_type_2435_test.go`、`second_doc_3518_test.go`、`user_id_photos_test.go`、`face_capture_second_doc_3328_test.go`；前端 `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`、`second-doc-resubmit-3518.test.jsx`，并适配既有夹具 `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`（weapp R1 点击第二证件上传槽前先在 `edit-second-doc-type-picker` 选择 `student`，其余断言保持）；并适配既有 H5 注册页夹具 `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx` 与 `frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx`（改为只定位省/市/区地址下拉、排除第二证件类型 Picker，保留直辖市 2 个/普通省 3 个地址框、50/50 与 50/25/25 宽度、级联、切回直辖市重置及地址保存/告警断言不变）。
- 新增 `frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx`（vitest 真实 `render`/`fireEvent`，H5 + weapp `platformMock`）：三页呈现类型 Picker 四选项（学生证/教职工证/工作证/其他）；`EditProfile` 预填并保存 `id_photo_other_type`；负例：已有第二证件照片但类型为空时保存被 toast 阻断且零 PUT、上传/重提调用 `beforeUpload` 返回「请先选择第二证件类型」且零上传请求；`Register` 选图但未选类型点击注册 → alert 阻断且零 `/auth/register` 请求；选类型后 `uploadPending` 请求 formData 含 `second_doc_type`；`ProfileComplete` 同规则。
- 新增 `scripts/verify-3562.mjs`（沿用 `verify-3518.mjs`/`verify-3548.mjs` 的 esbuild + headless Chromium + `MemoryRouter` + fetch stub 模式）渲染真实 `FaceReviewPage`：
  - 队列 fixture 含 `second_doc` 类型 `student`、`second_doc` 类型为空（历史）、`registration` 行；断言队列行显示「第二证件类型：学生证」/「未指定（历史数据）」，registration 行显示 `-`；打开通过弹窗断言类型行与 `second-doc-history-type`/`second-doc-type-unset`，历史空类型记录通过按钮仍可用（不被阻塞）；驳回弹窗同样显示类型；历史详情弹窗展示 `second_doc_type` 或 `未指定（历史数据）`；无类型选择控件；`window.error`=0。输出合同 token（`R4_QUEUE_TYPE_SHOWN=1`、`R4_QUEUE_UNSET_SHOWN=1`、`R4_MODAL_TYPE_SHOWN=1`、`R4_MODAL_UNSET_SHOWN=1`、`R4_REJECT_MODAL_TYPE_SHOWN=1`、`R4_EMPTY_NOT_BLOCKED=1`、`R4_NO_TYPE_SELECT=1`、`R4_RENDER_ERRORS=0`）。
- 新增 `scripts/verify-3562.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3562`，末行 `verify_lib_finish 3562`，支持 `r1..r6`，产物只写 `docs/evidence/3562/R*.txt`；Go 测试经 `go-test-guard.sh` 防止零用例假绿并只跑 `-run` 定向用例；重命令经 `heavy-run.sh --scope host` 单条持锁；mobile 用 Node 22 + `vitest run --config vitest.config.js` 指定文件（不跑全量 `npm run smoke`）；PC 用 Node 22/Chromium（缺失 exit 2）；r5 文档静态断言；r6 构建/lint/回归（Go build、PC Vite build、PC/移动 ESLint `no-undef=0`、移动 `build:h5`/`build:weapp`、weapp wxml 原生 HTML 探针、既有定向测试）。

## Core Update

[Core Update Required] —— 以下文档属/关联 `AGENTS.md` 核心与用例文档，统一翻转 #3162 的类型退役口径为 #3562 恢复类型选择口径；介绍信退役、免押资格与五态不变。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | 5 处 #3162 口径：`POST /api/user/id-photo` 无类型要求且 `second_doc_type` 忽略；注册会话端点忽略类型且注册完成不写；`PUT /api/users/me` 忽略 `id_photo_other_type`；`GET /api/users/me` 字段注明无类型口径；审核队列/快照不写 `second_doc_type` | `POST /api/user/id-photo`：`side=other` 必填合法 `second_doc_type`（枚举 + 40002 负例），落 `users.id_photo_other_type`、重置认证态、重入 pending `second_doc`；注册会话创建/上传校验并写 `form_data.id_photo_other_type`，注册完成（预留+legacy）写用户列；`PUT /api/users/me` 恢复校验/持久化/40903 锁与响应字段；`GET /api/users/me` 返回当前类型；`GET /api/admin/face-review/queue` 条目 `id_photo_other_type` 说明为第二证件所选类型（历史空）；`POST /api/admin/face-review/:batchId` 快照记录 `second_doc_type`（来自用户当前值，历史空省略），approve 仍不要求请求类型；history 返回该字段；`intro_letter_url` 保持历史只读、`40912` 不恢复 | API 契约唯一权威，前后端与审核快照须一致 |
| `docs/spec/ui/ui.md` | §2.6.2 / §2.21.2 / §2.22.2 等 10+ 处写「无类型选择控件、无类型展示段」、审核弹窗仅历史值显示 | 编辑资料与注册页（H5 Register / weapp ProfileComplete）恢复第二证件类型 Picker（四选项），提交/上传/重提必须先选类型（无类型不可提交/上传/保存，含 toast 文案与 testid 约定）；历史空类型显示未指定并兼容；PC 审核队列新增「第二证件类型」列、通过/驳回弹窗与历史详情展示类型（空值「未指定（历史数据）」），不新增类型选择控件；保留 #3518 重提/素材与 #3548 类型区分/照片分组 | UI 契约可判定，避免回归无类型控件 |
| `docs/cases/id-photos.md` | seq 3/4 规则、上传规则、第二证件独立复审、第二证件类型章节、审核队列章节均写 #3162 退役/无类型 | 更新三处入口的 controls/displays/rule（类型选择必选、无类型负例、重提需选类型并更新、替换同步类型重审）；上传规则改「必须选择类型，缺失/非法 40002，旧客户端不传同样拒绝」；保留介绍信退役；审核步骤 approve 快照记录类型、历史空只读兼容；重写「第二证件类型」章节为现行恢复口径并保留 #3162 追溯注记；删除/翻转旧四态「已退役」表为现行展示；审核队列类型显示与历史未指定 | 用例覆盖 Owner 2026-12-17 复测路径与负例 |
| `docs/spec/features.md` | line 18 写「第二证件不再区分类型（#3162）」「无类型选择」 | 改为「提交/更换第二证件必须选择类型（student/teacher/work/other），注册页与编辑资料页一致，无类型不可提交；类型随第二证件持久化并写入审核快照；历史空类型只读兼容；PC 审核页展示所选类型；介绍信仍退役」；同步改写 #3518 段落中的「无类型选择」为「需选类型（重提时同样必选）」 | 核心功能摘要与 API/UI/用例同步 |
| `docs/cases/cases.md` | 小程序两阶段注册场景写无类型选择、旧客户端忽略类型、无类型字段 | 更新提交前校验、槽位表、提交流程 step 1（表单含 `id_photo_other_type`）、关键规则、第二证件复审 step 5（审核快照记录类型）；标注 #3162 口径被 #3562 取代 | 用例防止注册流程文档与实现冲突 |
| `docs/cases/user-management.md` | 写 #3162 类型仅历史只读、无类型未定筛选 | 改为「第二证件类型为现行字段，详情/列表有值只读展示中文标签；空值（历史数据）只读兼容显示未指定（历史数据）；不恢复类型编辑」 | 消除与恢复口径矛盾的旧文案 |

## 被翻转的既有断言

语义变更（#3162 类型退役 → #3562 类型必选/持久化/展示）必须同批翻转以下断言并补负例：

| 文件 / 用例 | 旧期望（#3162 基线） | 新期望（#3562 target_semantics） | 依据 |
|---|---|---|---|
| `backend/handlers/second_doc_retire_3162_test.go::TestSecondDocRetire3162Upload` | 无类型上传 20000 且列 NULL；bogus 20000；student 无介绍信 20000；历史类型保留不覆盖 | 无类型/bogus → 400/40002 零落库；student 合法且类型落库、介绍信仍忽略不落库；替换 teacher 后类型更新为 teacher | Issue 需求 1/4 |
| `backend/handlers/second_doc_retire_3162_test.go::TestSecondDocRetire3162RegistrationSession` | 建会话忽略类型；会话上传 `side=other` 无类型 20000；form type 空 | 建会话合法类型写 form_data（非法→40002）；会话上传 `side=other` 无类型→40002、带类型→200 且写 form_data；intro 仍不落 | Issue 需求 1/4 |
| `backend/handlers/second_doc_retire_3162_test.go::TestSecondDocRetire3162RegistrationDone` | 注册完成 `IdPhotoOtherType==nil` | 注册完成持久化 `student`；`IntroLetterURL` 仍 nil；照片/ pending 批次仍写入 | Issue 需求 1 |
| `backend/handlers/intro_letter_2057_test.go`（4 个用例） | student/teacher 类型均 nil；student 缺介绍信不 40902 | student 无介绍信仍不 40902，但类型落库（`student`/`teacher` 按入参）；介绍信仍不落库；审核请求不覆盖用户类型（fixture 空类型保持空） | Issue 需求 1/4 + 介绍信维持 #3162 |
| `backend/handlers/registration_session_test.go::TestRegistrationSecondDocType_Persisted` | 自报 `student` 注册完成不持久化 | 自报 `student` 注册完成持久化到 `users.id_photo_other_type` | Issue 需求 1 |
| `backend/handlers/user_staff_type_2435_test.go` | PUT 忽略类型（200 且 NULL）；bogus 200；已认证改类型 200 保持旧值 | PUT 合法类型 200 且落库/回显；bogus→40002；已认证改类型→40903 且保持旧值；有照片清空→40002 | Issue 需求 1 + #2435 校验恢复 |
| `backend/handlers/second_doc_3518_test.go` | 上传重提无类型 200；快照 `!hasSecondDocType` | 重提上传携带 `second_doc_type`（如 `student`）→ 200 且 pending/状态不变；用户有 `student` 类型时快照必须含 `second_doc_type=="student"`（`R1_SNAPSHOT_FACE_REFS` 仍为 1） | Issue 需求 1/2 |
| `backend/handlers/user_id_photos_test.go::TestUploadIDPhoto_SecondDocTriggersReview` | `uploadForm("other")` 无类型仍 200 / pending 幂等 | 上传 payload 带合法 `second_doc_type`（如 `student`），行为断言保持 200/重置/幂等 | Issue 需求 1/4 |
| `backend/handlers/face_capture_second_doc_3328_test.go::TestUploadSecondDocWhileFacePending3328` | `uploadForm("other")` 无类型仍 200 | 上传 payload 带合法 `second_doc_type`（如 `student`），R6 仍 200/1 pending/无 50004 | Issue 需求 1/4 |
| `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx` | 三页类型 option 数 0、`第二证件类型` 文案 0、PUT 不含 `id_photo_other_type` | 三页渲染类型 Picker 四选项（学生证/教职工证/工作证/其他）与第二证件类型文案；有类型 fixture 的 EditProfile PUT 携带 `id_photo_other_type:"student"`；介绍信控件仍 0 | Issue 需求 1/3 |
| `frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx` | 断言无类型选择控件；重提上传无 `second_doc_type` | 断言类型选择存在、fixture 预填/选择类型并断言重提上传请求 formData 含 `second_doc_type`（如 `student`）；驳回面板/原因/pending/face_verified 保持断言不变 | Issue 需求 1 |

| `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`（weapp R1） | 点击空白第二证件上传槽未选类型直接进入 uploading；断言 `edit-id-photo-uploading` 可见、CTA 点击 toast「证件照正在上传，请稍候」且无 `Taro.navigateTo` | 点击上传前先在 `edit-second-doc-type-picker` 选择 `student`（合法类型）再走同一上传槽；`edit-id-photo-uploading`/CTA 阻断 toast/无导航断言保持不变（H5 用例走 `front` 槽位不变） | Issue 需求 1 + D5 必选类型门禁（plan_gap 2026-12-17） |
| `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx` | 以全局 `document.querySelectorAll('select')` 计数/索引，假定 H5 注册页仅有省/市 2 个 `<select>` | 改为只定位省/市/区地址下拉（按地址下拉特征筛选或排除第二证件类型 Picker），保留直辖市地址 select=2、上海市→徐汇区与地址保存失败告警/成功无告警断言不变 | D5 Register 类型 Picker 恢复（plan_gap 2026-12-17） |
| `frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx` | `selects()` 取全局 `document.querySelectorAll('select')`，R1/R2/R3 断言直辖市 2 个、普通省 3 个及下标 0/1/2 | 改为只取省/市/区地址下拉（显式排除第二证件类型 Picker），保留 R1 两框/两列、R2 三框 50/25/25 与切直辖市重置、R3 district 归一与保存 body 断言不变 | D5 Register 类型 Picker 恢复（plan_gap 2026-12-17） |

**保持不变（明确不翻转）**：`backend/handlers/face_second_doc_1924_test.go` 与 `face_review_name_check_3298_test.go` 中「审核请求不要求 `second_doc_type`、请求携带时忽略、fixture 用户无类型时仍不写入」的断言保持（用户类型只由用户提交写入，审核员不改类型）；`scripts/verify-3518.mjs` 既有断言保持（新 UI 保留 `second-doc-history-type` 含「学生证」+「只读」；空类型用 `second-doc-type-unset` 且不含「历史第二证件类型」/「学生证」）；`face_review_kind_3548_test.go`、`user_id_photos_test.go::TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch`、#3517/#3486/#3314 五态与删除语义不变。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 强制类型校验与持久化：上传/注册会话/注册完成链（含负例与历史兼容） | `backend/handlers/user_onboarding.go`、`backend/handlers/registration_session.go`、`backend/handlers/registration_helpers.go`、`backend/handlers/face_review.go`、`backend/handlers/second_doc_type_3562_test.go` | `bash scripts/verify-3562.sh r1`（`TestSecondDocType3562UploadAndRegistration`，经 `POST /api/user/id-photo`、`POST /api/auth/registration-sessions`、`POST /api/auth/registration-sessions/:id/id-photo` handler 入口） | side=other 无类型/非法/合法 student/替换 teacher；注册创建/会话上传无类型/带类型；注册完成 legacy 路径；side=intro | linux Go handler + 真实 testfixtures PostgreSQL | 无类型与非法类型 400/40002 且零落库；合法类型写 `users.id_photo_other_type`（上传/注册完成）、重置 verified、pending second_doc=1；替换后类型更新为 teacher；缺身份证正反面仍 40902；介绍信仍忽略不落库 | `bash scripts/verify-3562.sh r1` → `docs/evidence/3562/R1-backend-type-persist.txt` |
| R2 `/api/users/me` 类型读取、`PUT /api/users/me` 校验/锁、审核队列与快照/历史类型 | `backend/handlers/user_staff.go`、`backend/handlers/face_review.go`、`backend/handlers/second_doc_type_3562_test.go` | `bash scripts/verify-3562.sh r2`（`TestSecondDocType3562UsersMeAndReview`，经 `GET /api/users/me`、`PUT /api/users/me`、`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/history`） | 上传后读 me；PUT 合法/非法/清空/已认证改类型；审核队列 second_doc（有类型与历史空类型）；approve 不带/带 second_doc_type | linux Go handler + 真实 testfixtures PostgreSQL | me 返回 student；PUT work 200 落库回显、bad 40002、清空 40002、已认证改类型 40903 不变；队列 second_doc 返回类型 work/空；approve 200 仅置 verified 不改 face_verified、快照记 work、请求类型不覆盖；历史空类型 approve 200 不阻塞且快照无类型键；history 返回类型 | `bash scripts/verify-3562.sh r2` → `docs/evidence/3562/R2-backend-review-type.txt` |
| R3 移动端 H5 + weapp 三入口类型 Picker 必选/预填/文件上传载荷/负例 | `frontend-mobile/src/utils/secondDocType.js`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx` | `bash scripts/verify-3562.sh r3`（vitest 真实 `render(`/`fireEvent`，覆盖 H5 与 weapp 平台分支） | EditProfile 有/无类型与驳回重提；Register 选图未选类型/选类型；ProfileComplete 同规则 | H5 + weapp（共享 .jsx，vitest jsdom 真实 render/fireEvent） | 三页渲染四类型选项与「第二证件类型」文案；EditProfile 预填/保存携带 `id_photo_other_type`；无类型保存/上传/注册均被阻断且零请求；选类型后上传 formData 含 `second_doc_type`；重提需类型且刷新 pending、保持 face_verified；无介绍信控件 | `bash scripts/verify-3562.sh r3` → `docs/evidence/3562/R3-mobile-type-ui.txt` |
| R4 PC 审核队列行/通过弹窗/驳回弹窗/历史详情展示所选类型与历史未指定兼容，不阻塞审核 | `frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`scripts/verify-3562.mjs` | `bash scripts/verify-3562.sh r4`（esbuild 打包真实 `FaceReviewPage` + headless Chromium + `MemoryRouter` + fetch stub，真实 DOM 点击） | fixture 含类型 student 的 second_doc、空类型历史 second_doc、registration 行；打开通过/驳回弹窗与历史详情 | PC Chromium 真实 render/DOM | 队列行显示「第二证件类型：学生证」/「未指定（历史数据）」、registration 显示 `-`；通过/驳回弹窗显示类型或未指定；空类型历史记录通过按钮可用不被阻塞；历史详情显示类型或未指定；无类型选择控件；`R4_RENDER_ERRORS=0` | `bash scripts/verify-3562.sh r4` → `docs/evidence/3562/R4-pc-review-type-ui.txt` |
| R5 文档口径同步（api/ui/features/id-photos/cases/user-management）且旧退役表述已翻转 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/id-photos.md`、`docs/cases/cases.md`、`docs/cases/user-management.md`、`scripts/verify-3562.sh` | `bash scripts/verify-3562.sh r5`（静态 grep 断言） | fix commit 后干净工作树 | docs（Markdown 静态断言） | 六份文档含 `student/teacher/work/other`、必选/无类型拒绝 `40002`、`second_doc_type` 快照、`未指定（历史数据）`、介绍信仍退役；`无类型选择`/`类型已退役` 等旧现行口径已从这些文档移除或仅保留为 #3162 追溯注记 | `bash scripts/verify-3562.sh r5` → `docs/evidence/3562/R5-docs.txt` |
| R6 构建/lint/回归与既有断言翻转验证（Go build、PC build+ESLint、移动 DOM 探针/ESLint/build:h5/build:weapp、定向既有测试） | `backend/handlers/face_review.go`、`backend/handlers/user_staff.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/registration_session.go`、`backend/handlers/registration_helpers.go`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`、`frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`、`frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx`、`scripts/verify-3562.sh` | `bash scripts/verify-3562.sh r6` | fix commit 后干净工作树（Node 22; Go; Vite; Taro weapp build） | backend + PC + H5/weapp 构建与回归 | `go build ./...` exit 0；PC `vite build` exit 0；PC/移动改动文件 ESLint `no-undef=0` 且 exit 0；移动 `build:h5`/`build:weapp` exit 0；weapp DOM 原生 HTML 探针命中 0；翻转后的 Go 定向测试集合 exit 0；既有移动端定向测试（含证件照流程与 H5 注册地址/省市区级联）exit 0 | `bash scripts/verify-3562.sh r6` → `docs/evidence/3562/R6-regression-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `setupIdPhotoTestDB` 用户 front/back 已传；multipart `side=other` 分别无 `second_doc_type`、`bogus`、`student`、`teacher`；注册会话/会话上传/`applySideEffects` legacy 完成夹具 | `bash scripts/verify-3562.sh r1`（Go handler 测试 `TestSecondDocType3562UploadAndRegistration`，经 `POST /api/user/id-photo`、`POST /api/auth/registration-sessions`、`POST /api/auth/registration-sessions/:id/id-photo`，真实 testfixtures PostgreSQL） | `docs/evidence/3562/R1-backend-type-persist.txt`（文本：provenance + token + RESULT） | `R1_MISSING_TYPE_REJECTED=1` `R1_INVALID_TYPE_REJECTED=1` `R1_UPLOAD_TYPE_PERSISTED=1` `R1_REPLACE_TYPE_UPDATED=1` `R1_FRONT_BACK_GATE_KEPT=1` `R1_SESSION_TYPE_PERSISTED=1` `R1_REGISTER_DONE_TYPE_PERSISTED=1` `R1_INTRO_LETTER_STILL_RETIRED=1` `R1_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 缺类型/非法类型仍 200 或落库 → `R1_MISSING_TYPE_REJECTED=0`/`R1_INVALID_TYPE_REJECTED=0`；合法上传不写 type 或 pending≠1 → `R1_UPLOAD_TYPE_PERSISTED=0`；替换后类型仍 student → `R1_REPLACE_TYPE_UPDATED=0`；注册完成不写类型 → `R1_REGISTER_DONE_TYPE_PERSISTED=0`；介绍信被落库或 40902 → `R1_INTRO_LETTER_STILL_RETIRED=0` |
| R2 | 上传 student 后 me；PUT work/bad/空/已认证 teacher；pending second_doc 用户类型 work 与历史空类型用户；approve 请求无类型与带 `second_doc_type=student` | `bash scripts/verify-3562.sh r2`（Go handler 测试 `TestSecondDocType3562UsersMeAndReview`，经 `GET /api/users/me`、`PUT /api/users/me`、`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/history`） | `docs/evidence/3562/R2-backend-review-type.txt` | `R2_USERS_ME_TYPE=1` `R2_PUT_TYPE_VALID=1` `R2_PUT_TYPE_INVALID_400=1` `R2_PUT_CLEAR_BLOCKED=1` `R2_PUT_VERIFIED_LOCKED=1` `R2_QUEUE_TYPE_SHOWN=1` `R2_SNAPSHOT_TYPE_RECORDED=1` `R2_LEGACY_EMPTY_NOT_BLOCKED=1` `R2_HISTORY_TYPE=1` `R2_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | me 不返回类型 → `R2_USERS_ME_TYPE=0`；PUT 不写/返回错码 → 对应 token 0；队列缺类型 → `R2_QUEUE_TYPE_SHOWN=0`；快照不记 type 或请求覆盖用户类型 → `R2_SNAPSHOT_TYPE_RECORDED=0`；历史空类型被 400 阻塞 → `R2_LEGACY_EMPTY_NOT_BLOCKED=0`；history 无类型 → `R2_HISTORY_TYPE=0` |
| R3 | vitest 真 render：EditProfile `/api/users/me` 返回 `id_photo_other_type` 有值/空值、status rejected/pending；Register/ProfileComplete 选图（uploader mock `hasFile`）+ 未选类型/选 `student` 后触发提交与上传 | `bash scripts/verify-3562.sh r3`（vitest 指定 3 个 page-smoke 文件，真实 `render`/`fireEvent`/`waitFor`） | `docs/evidence/3562/R3-mobile-type-ui.txt` | `R3_EDIT_TYPE_OPTIONS=4` `R3_EDIT_TYPE_PREFILLED=1` `R3_EDIT_PUT_TYPE_FIELD=1` `R3_EDIT_NO_TYPE_SAVE_BLOCKED=1` `R3_EDIT_NO_TYPE_UPLOAD_BLOCKED=1` `R3_REGISTER_TYPE_OPTIONS=4` `R3_REGISTER_NO_TYPE_BLOCKED=1` `R3_REGISTER_UPLOAD_HAS_TYPE=1` `R3_PROFILE_TYPE_OPTIONS=4` `R3_PROFILE_NO_TYPE_BLOCKED=1` `R3_RESUBMIT_HAS_TYPE=1` `R3_INTRO_CONTROL_ABSENT=1` `R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | 任一页缺类型选项 → 对应 OPTIONS≠4；无类型仍可保存/上传/注册或发请求 → `*_BLOCKED=0`；上传 formData 无 `second_doc_type` → `R3_REGISTER_UPLOAD_HAS_TYPE=0`/`R3_RESUBMIT_HAS_TYPE=0`；PUT 不含类型 → `R3_EDIT_PUT_TYPE_FIELD=0`；出现介绍信控件 → `R3_INTRO_CONTROL_ABSENT=0` |
| R4 | esbuild 真实 `FaceReviewPage` + `MemoryRouter` + fetch stub：queue fixtures 含 `second_doc`(student)、`second_doc`(空类型)、`registration`；history fixture 含 `second_doc` 有类型与空类型；点击行内通过/驳回/查看详情 | `bash scripts/verify-3562.sh r4`（`node scripts/verify-3562.mjs` → headless Chromium 渲染 `/face-review`） | `docs/evidence/3562/R4-pc-review-type-ui.txt` | `R4_QUEUE_TYPE_SHOWN=1` `R4_QUEUE_UNSET_SHOWN=1` `R4_REG_QUEUE_TYPE_DASH=1` `R4_MODAL_TYPE_SHOWN=1` `R4_MODAL_UNSET_SHOWN=1` `R4_REJECT_MODAL_TYPE_SHOWN=1` `R4_EMPTY_NOT_BLOCKED=1` `R4_HISTORY_TYPE_SHOWN=1` `R4_HISTORY_UNSET_SHOWN=1` `R4_NO_TYPE_SELECT=1` `R4_RENDER_ERRORS=0`；末行 `RESULT: PASS` | 队列/弹窗/历史不显示类型或未指定 → 对应 token 0；空类型历史 approve 按钮被禁用 → `R4_EMPTY_NOT_BLOCKED=0`；新增类型选择控件 → `R4_NO_TYPE_SELECT=0`；渲染抛错 → `R4_RENDER_ERRORS>0` |
| R5 | 修后六份文档真身；`scripts/verify-3562.sh r5` grep 断言 | `bash scripts/verify-3562.sh r5` | `docs/evidence/3562/R5-docs.txt` | `R5_API_TYPE_REQUIRED=1` `R5_API_SNAPSHOT_TYPE=1` `R5_UI_PICKER_REQUIRED=1` `R5_UI_REVIEW_TYPE=1` `R5_FEATURES_RESTORED=1` `R5_CASES_RESTORED=1` `R5_CASES_MD_RESTORED=1` `R5_USER_MANAGEMENT_RESTORED=1` `R5_INTRO_STILL_RETIRED=1` `R5_OLD_RETIRED_ABSENT=1`；末行 `RESULT: PASS` | 缺任一文档新条款 → 对应 token 0；出现现行「无类型选择/类型已退役」或要求恢复介绍信 → `R5_OLD_RETIRED_ABSENT=0`/`R5_INTRO_STILL_RETIRED=0`；api.md 缺 `second_doc_type` 快照或 `40002` 负例 → 对应 token 0 |
| R6 | fix commit 后干净工作树；Node 22、Go 模块、PC/移动依赖；定向回归集合（翻转后的 Go 测试 + 移动端 id-photo-flow-3160/id-photo-reset-3517/id-photo-face-cta-3531（已按 D5 先选 `student` 类型）/edit-profile-did-show-3530/register-address-3313/register-region-3558（后两者已按 Rev 3 排除第二证件类型 Picker 只定位地址下拉）） | `bash scripts/verify-3562.sh r6` | `docs/evidence/3562/R6-regression-build-lint.txt` | `R6_GO_BUILD_EXIT=0` `R6_PC_BUILD_EXIT=0` `R6_PC_ESLINT_UNDEF=0` `R6_PC_ESLINT_EXIT=0` `R6_MOBILE_ESLINT_UNDEF=0` `R6_MOBILE_ESLINT_EXIT=0` `R6_MOBILE_H5_BUILD_EXIT=0` `R6_MOBILE_WEAPP_BUILD_EXIT=0` `R6_WEAPP_RAW_HTML_COUNT=0` `R6_FLIPPED_GO_TESTS_EXIT=0` `R6_EXISTING_MOBILE_TESTS_EXIT=0`；末行 `RESULT: PASS` | 编译/构建失败 → 对应 `*_EXIT` 非 0；未定义变量 → `*_ESLINT_UNDEF>0`；weapp 产物含原生 HTML 交互标签 → `R6_WEAPP_RAW_HTML_COUNT>0`；翻转后旧断言未更新或新行为失败 → `R6_FLIPPED_GO_TESTS_EXIT` 非 0；既有移动定向测试失败 → `R6_EXISTING_MOBILE_TESTS_EXIT` 非 0 |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3562.sh r1` | `docs/evidence/3562/R1-backend-type-persist.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_MISSING_TYPE_REJECTED=1` `R1_INVALID_TYPE_REJECTED=1` `R1_UPLOAD_TYPE_PERSISTED=1` `R1_REPLACE_TYPE_UPDATED=1` `R1_FRONT_BACK_GATE_KEPT=1` `R1_SESSION_TYPE_PERSISTED=1` `R1_REGISTER_DONE_TYPE_PERSISTED=1` `R1_INTRO_LETTER_STILL_RETIRED=1` `R1_GO_TEST_EXIT=0` | 9 个 token 取上述值 | 缺类型/非法类型仍 200 或落库 → `R1_MISSING_TYPE_REJECTED=0`/`R1_INVALID_TYPE_REJECTED=0`；合法上传不写 type 或 pending≠1 → `R1_UPLOAD_TYPE_PERSISTED=0`；替换后类型仍 student → `R1_REPLACE_TYPE_UPDATED=0`；注册完成不写类型 → `R1_REGISTER_DONE_TYPE_PERSISTED=0`；介绍信被落库或 40902 → `R1_INTRO_LETTER_STILL_RETIRED=0` | dev |
| R2 | `bash scripts/verify-3562.sh r2` | `docs/evidence/3562/R2-backend-review-type.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_USERS_ME_TYPE=1` `R2_PUT_TYPE_VALID=1` `R2_PUT_TYPE_INVALID_400=1` `R2_PUT_CLEAR_BLOCKED=1` `R2_PUT_VERIFIED_LOCKED=1` `R2_QUEUE_TYPE_SHOWN=1` `R2_SNAPSHOT_TYPE_RECORDED=1` `R2_LEGACY_EMPTY_NOT_BLOCKED=1` `R2_HISTORY_TYPE=1` `R2_GO_TEST_EXIT=0` | 10 个 token 取上述值 | me 不返回类型 → `R2_USERS_ME_TYPE=0`；PUT 不写/错码 → 对应 token 0；队列缺类型 → `R2_QUEUE_TYPE_SHOWN=0`；快照不记 type 或请求覆盖用户类型 → `R2_SNAPSHOT_TYPE_RECORDED=0`；历史空类型被 400 阻塞 → `R2_LEGACY_EMPTY_NOT_BLOCKED=0`；history 无类型 → `R2_HISTORY_TYPE=0` | dev |
| R3 | `bash scripts/verify-3562.sh r3` | `docs/evidence/3562/R3-mobile-type-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_EDIT_TYPE_OPTIONS=4` `R3_EDIT_TYPE_PREFILLED=1` `R3_EDIT_PUT_TYPE_FIELD=1` `R3_EDIT_NO_TYPE_SAVE_BLOCKED=1` `R3_EDIT_NO_TYPE_UPLOAD_BLOCKED=1` `R3_REGISTER_TYPE_OPTIONS=4` `R3_REGISTER_NO_TYPE_BLOCKED=1` `R3_REGISTER_UPLOAD_HAS_TYPE=1` `R3_PROFILE_TYPE_OPTIONS=4` `R3_PROFILE_NO_TYPE_BLOCKED=1` `R3_RESUBMIT_HAS_TYPE=1` `R3_INTRO_CONTROL_ABSENT=1` `R3_VITEST_EXIT=0` | 13 个 token 取上述值 | 任一页缺类型选项 → OPTIONS≠4；无类型仍可保存/上传/注册或发请求 → `*_BLOCKED=0`；上传 formData 无 `second_doc_type` → `R3_REGISTER_UPLOAD_HAS_TYPE=0`/`R3_RESUBMIT_HAS_TYPE=0`；PUT 不含类型 → `R3_EDIT_PUT_TYPE_FIELD=0`；出现介绍信控件 → `R3_INTRO_CONTROL_ABSENT=0` | dev |
| R4 | `bash scripts/verify-3562.sh r4` | `docs/evidence/3562/R4-pc-review-type-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；真实 render/DOM 断言 `R4_QUEUE_TYPE_SHOWN=1` `R4_QUEUE_UNSET_SHOWN=1` `R4_REG_QUEUE_TYPE_DASH=1` `R4_MODAL_TYPE_SHOWN=1` `R4_MODAL_UNSET_SHOWN=1` `R4_REJECT_MODAL_TYPE_SHOWN=1` `R4_EMPTY_NOT_BLOCKED=1` `R4_HISTORY_TYPE_SHOWN=1` `R4_HISTORY_UNSET_SHOWN=1` `R4_NO_TYPE_SELECT=1` `R4_RENDER_ERRORS=0` | 11 个 token 取上述值 | 队列/弹窗/历史不显示类型或未指定 → 对应 token 0；空类型历史 approve 按钮被禁用 → `R4_EMPTY_NOT_BLOCKED=0`；新增类型选择控件 → `R4_NO_TYPE_SELECT=0`；渲染抛错 → `R4_RENDER_ERRORS>0` | dev |
| R5 | `bash scripts/verify-3562.sh r5` | `docs/evidence/3562/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_API_TYPE_REQUIRED=1` `R5_API_SNAPSHOT_TYPE=1` `R5_UI_PICKER_REQUIRED=1` `R5_UI_REVIEW_TYPE=1` `R5_FEATURES_RESTORED=1` `R5_CASES_RESTORED=1` `R5_CASES_MD_RESTORED=1` `R5_USER_MANAGEMENT_RESTORED=1` `R5_INTRO_STILL_RETIRED=1` `R5_OLD_RETIRED_ABSENT=1` | 10 个 token 取上述值 | 缺任一文档新条款 → 对应 token 0；出现现行「无类型选择/类型已退役」或要求恢复介绍信 → `R5_OLD_RETIRED_ABSENT=0`/`R5_INTRO_STILL_RETIRED=0`；api.md 缺 `second_doc_type` 快照或 `40002` 负例 → 对应 token 0 | dev |
| R6 | `bash scripts/verify-3562.sh r6` | `docs/evidence/3562/R6-regression-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_GO_BUILD_EXIT=0` `R6_PC_BUILD_EXIT=0` `R6_PC_ESLINT_UNDEF=0` `R6_PC_ESLINT_EXIT=0` `R6_MOBILE_ESLINT_UNDEF=0` `R6_MOBILE_ESLINT_EXIT=0` `R6_MOBILE_H5_BUILD_EXIT=0` `R6_MOBILE_WEAPP_BUILD_EXIT=0` `R6_WEAPP_RAW_HTML_COUNT=0` `R6_FLIPPED_GO_TESTS_EXIT=0` `R6_EXISTING_MOBILE_TESTS_EXIT=0` | 11 个 token 取上述值 | 编译/构建失败 → 对应 `*_EXIT` 非 0；未定义变量 → `*_ESLINT_UNDEF>0`；weapp 产物含原生 HTML 交互标签 → `R6_WEAPP_RAW_HTML_COUNT>0`；翻转后旧断言未更新或新行为失败 → `R6_FLIPPED_GO_TESTS_EXIT` 非 0；既有移动定向测试失败 → `R6_EXISTING_MOBILE_TESTS_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3562/R1-backend-type-persist.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3562/R2-backend-review-type.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3562/R3-mobile-type-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3562/R4-pc-review-type-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3562/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3562/R6-regression-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3562/pre-ready-3562.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `1d2893cb5`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| Owner 新要求 | Issue #3562 正文（2026-12-17）与 #3518 评论区同日反馈；修正 body 中缺失 `/api` 前缀的当前用户读取端点引用为 `GET /api/users/me` 以通过 Endpoint Table Rule | `gh issue view 3562`；`scripts/api-endpoint-check.sh --check` 复核 |
| 类型枚举/历史文案 | 历史 #2057/#2435 实现：`SECOND_DOC_OPTIONS` 四项 `student`=学生证、`teacher`=教职工证、`work`=工作证、`other`=其他；历史 DB 列 `users.id_photo_other_type VARCHAR(50)` | `git show ebe9850d1^:frontend-mobile/...`、`git show origin/develop:backend/database/migrations/20260830001_id_photo_other_type.up.sql`、`backend/models/models.go:41` |
| 当前无类型实现 | 后端 5 个 handler 与 PC/移动三页当前状态 | 见 `## 现状核对` 行 1–10 源码行号 |
| 计算/测试夹具 | `testfixtures.SetupTestDB(t)`、`setupIdPhotoTestDB`、`idPhotoRouter`、`faceReviewRouter`、`postReview`；`scripts/check-test-fixtures.sh` | 新增/修改 Go 测试必须走统一夹具，命名 `seed*/setup*` + `t.Cleanup`，禁止裸连接/DDL/TRUNCATE |
| 端点权威 | `backend/main.go:381-385,804,819`；`bash scripts/api-endpoint-check.sh --extract` | 端点表见下；本单只改既有响应/校验，不新增路由 |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/go-test-guard.sh`、`scripts/verify-3518.sh/.mjs`、`scripts/verify-3548.sh/.mjs`、`scripts/contract-tokens.sh` | 新 runner 必须 source verify-lib、首行 provenance、末行 finish 对账；重命令经 heavy-run；合同 token 由计划唯一声明 |
| 文档权威 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/id-photos.md`、`docs/cases/cases.md`、`docs/cases/user-management.md` 六份文档全文相关段落 | 逐段更新并在 `## Core Update` 登记；旧 #3162 现行口径全部翻转，仅保留明确追溯注记 |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/user/id-photo` | `backend/main.go:819` | 修改 `side=other` 校验/写类型/响应文案 |
| `POST /api/auth/registration-sessions` | `backend/main.go`（route registry） | 修改请求校验与 form_data 持久化类型 |
| `POST /api/auth/registration-sessions/:id/id-photo` | `backend/main.go`（route registry） | 修改 `side=other` 必填 `second_doc_type` 并写 form_data |
| `PUT /api/users/me` | `backend/main.go:804` 邻近路由 | 恢复 `id_photo_other_type` 校验/落库/40903 锁/回显 |
| `GET /api/users/me` | `backend/main.go:804` | 既有响应字段 `id_photo_other_type` 当前值锁定 |
| `GET /api/admin/face-review/queue` | `backend/main.go:381` | 既有响应字段 `id_photo_other_type` 供 PC 队列展示 |
| `POST /api/admin/face-review/:batchId` | `backend/main.go:383` | 审核快照新增记录用户 `second_doc_type`（请求仍忽略类型） |
| `GET /api/admin/face-review/history` | `backend/main.go:382` | 既有 `second_doc_type` 字段供历史详情展示 |

`api-endpoint-check.sh --check` 对本计划全部端点（含 body 已修正的 #3562）必须 `UNKNOWN=0` 且 `TOTAL>0`。

**差异核对与损坏输入拒绝**

- 枚举唯一真值：`student | teacher | work | other`；中文映射 `学生证 | 教职工证 | 工作证 | 其他`；`教师证` 不是 code（历史只读展示按原文 fallback）。任一端新增/改写枚举 → 判红。
- 无类型提交拒绝边界：新上传/会话上传/建会话带 `id_photos.other`/PUT 清空已有照片类型 → `40002`，零 DB 写入；历史存量空类型数据与旧会话建户回调必须可读且不被 400 阻塞（审核 approve 不因缺类型被阻塞）。
- 审核员不选类型：`POST /api/admin/face-review/:batchId` 请求体 `second_doc_type` 忽略，不改用户字段；用户所选类型是唯一权威；快照记录用户值。
- 结构兼容：`users.id_photo_other_type VARCHAR(50)` 既有列，无 DDL/迁移/回填；JSON 字段兼容（请求 `second_doc_type` / `id_photo_other_type` 按端点既有命名，响应 `id_photo_other_type`/`second_doc_type` 不新增破坏性形状）。
- 证据命令任一失败、token 缺失/取值不符、provenance 缺失/self-check FAIL 输出 → `RESULT: FAIL`；Go 零用例经 `go-test-guard.sh` 判红；Chromium/Node22/依赖缺失 → exit 2 基础设施错误，不得当 PASS。
- 开工先 `git fetch origin --prune` 并确认相关文件相对 `origin/develop` 未被他人同改；若已有同等修复 → `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 go/npm/make/全量 pre-ready、未创建 worktree；R1–R6 证据全部由 `/work` 在 heavy 结点生成。
- `scripts/verify-3562.sh` 的 r1/r2 为定向 Go handler 测试（`-run` 精确到本单新测试）；r3 为 vitest 真实 render/fireEvent 指定 3 个 page-smoke 文件；r4 为 esbuild+Chromium 真实页面 DOM；r5 为文档静态 grep；r6 为定向 build/lint/既有回归（不跑全量 `go test ./...`/`npm run smoke`/批次门禁，全量由 Gate-Board #2450 承担）。
- 写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3562/plan.md --checklist` / `--lint-plan`；`bash -n scripts/verify-3562.sh`、`node --check scripts/verify-3562.mjs` 预检。
- esbuild/browser 依赖沿用 `frontend-pc/node_modules`（worktree 缺失按既有做法从主树软链）；Chromium 缺失返回 `CHROMIUM_NOT_FOUND` exit 2；移动端 Node 22 + `frontend-mobile/node_modules` 缺失 exit 2。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED i18n-scan`（新增文案为中文源串，`t()` 缺省回退源串；无新机器名/外部 URL）；`SKIP:CHECK_NOT_SELECTED enum-validation`（D1 显式四值唯一 helper + 负例，矩阵 R1/R2 断言）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（新增校验均显式 40002/40903，不吞错）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R3/R4 真 render/DOM，weapp 无新原生 HTML 控件并经 R6 探针）；`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（角色×状态：注册顾客选类型→上传；编辑资料 History/驳回重提必选；审核员 PC 查看类型，空历史可读）；`SKIP:CHECK_NOT_SELECTED reachability`（入口均为既有 `/register`、`/profile-complete`、`/profile/edit`、`/face-review`，无新分支不可达）；`SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（无模型/DDL/迁移，仅复用既有 `id_photo_other_type` 列）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 枚举与文案 | Owner #3562 + Architect | 固定 `student | teacher | work | other`（学生证 / 教职工证 / 工作证 / 其他）；`教师证` 不单独建 code；历史未知值只读 fallback 原文，新写入非法 40002 | 若要求新增 code/教师证独立项 → 回 Architect 修订计划后再实现 |
| D-2 介绍信维持 #3162 退役 | Owner #3562 仅要求恢复类型 + Architect | `intro_letter_url` 仍接受并忽略、`side=intro` 仍接受不落库、`40912 no_intro_letter` 不恢复；不恢复 IntroLetterUploader | 若要求同时恢复介绍信 → 另立 Issue，不在本单实现 |
| D-3 类型权威 = 用户提交，审核员只读展示 | Owner #3562 需求 2 + Architect | `POST /api/user/id-photo`、注册会话/完成、`PUT /api/users/me` 写 `users.id_photo_other_type`；`POST /api/admin/face-review/:batchId` 不要求/不采用请求 `second_doc_type`，不改用户类型；快照记录当时用户类型 | 若要求审核员可修正类型 → 与「展示用户所选类型」口径冲突，需 Owner 先改口径 |
| D-4 历史空类型兼容 | Owner #3562 需求 2/4 + Architect | 旧数据/旧会话空类型只读可查：PC 显示 `未指定（历史数据）`、审核 approve 不阻塞；新入口无类型提交一律 40002（旧客户端同拒）；历史已支付会话建户不阻塞 | 若要求对历史空类型补齐/阻断审核 → 另立数据治理 Issue |
| D-5 替换/重提语义 | Architect | 替换第二证件（上传 `side=other` 带类型）同步写新类型 + 重置 `id_photo_other_verified=false` + 重新进入 pending `second_doc`（驳回重提同）；`PUT /api/users/me` 类型-only 更新在未认证时写类型，已认证改类型 40903（须换照片）；类型变化不触发实名/证件失效、不动 `face_verified`/五态 | 若要求类型-only 变更也强制重审或清认证 → 回 Architect 更新计划与测试 |
| D-6 审核快照字段 | Architect | `kind=second_doc` 的 approve/reject 快照在用户类型非空时写 `second_doc_type`（值与用户列一致）；空类型省略该键（历史兼容）；`second_doc_photo`/`latest_face_capture_*` 保持 #3518 | 若要求空类型写 `""` 或带请求值 → 需同步改前端口径与测试 |
| D-7 全量 gate 归属 | Architect | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向测试与构建，不跑全量套件 | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-8 UI 证据形态 | Architect | R3 用 vitest `render`/`fireEvent` 真实 DOM（含 H5/weapp 分支）；R4 用 esbuild+Chromium 真实页面 DOM；不降级为 grep/构建通过；Chromium/依赖缺失 exit 2 | 不能渲染的 UI 行不得写 PASS；需回 Architect 拆分或补环境 |
| D-9 selector 未知标签/模块上限 | Architect | `status:todo`/`size:L`/`enhancement` 为流程/规模标签，非任务特征；已选 5 个模块（baseline 3 + api-path-check + contract-check），其余按内联最小步骤登记 | 不阻塞；若后续改标签按 selector 重选 |
| D-10 语义权威 | Architect | **target_semantics**：Owner 2026-12-17 新要求（类型必选/持久化/展示/无类型拒绝）；**historical_baseline**：#3162 无类型/忽略类型仅作为被翻转的旧断言与历史空值兼容说明，不作为现行行为 | 任何行混用口径时以 target_semantics 为准；旧基线行为只允许出现在负例/历史兼容断言 |

| D-11 plan_gap Rev 2 补丁范围 | Architect | 只把 `id-photo-face-cta-3531.test.jsx` 加入 Files 并按其 weapp R1 用例先选类型后上传做最小夹具适配；不修改该测试的原断言语义、不新增产品代码路径、不改证据合同 token | 若实现发现其他未登记既有测试与 D5 门禁冲突 → 再提 plan_gap，不得自行扩面 |
| D-12 plan_gap Rev 3 补丁范围 | Architect | 只把 `register-address-3313.test.jsx` 与 `register-region-3558.test.jsx` 加入 Files，并把两文件全局 `select` 计数/下标定位改为只定位省/市/区地址下拉（排除第二证件类型 Picker）；不修改原省市区级联/地址保存断言语义、不新增产品代码路径、不改证据合同 token | 若实现发现其他未登记既有测试与 D5 门禁冲突 → 再提 plan_gap，不得自行扩面 |

## Out of Scope

- 恢复介绍信/推荐信上传、学生证必传介绍信或 `40912/40902 no_intro_letter` 门禁（D-2）；`IntroLetterUploader` 不恢复。
- 审核员选择/修正第二证件类型（PC 通过/驳回弹窗不新增类型选择控件/载荷字段）；用户管理页恢复类型编辑或「有照片·类型未定」筛选控件；审核队列新增类型筛选参数/控件（本单只做类型只读展示，审核员按展示核对）。
- 恢复免押资格的「学生/教师」维度（#3162/#3171 免押资格 = 实名 + 第二证件已审核 + 信用分，保持不变）；修改 `id_verify_status` 五态、`face_verified`、`second_doc` 独立复审与 #3518/#3548/#3545/#3314 既有语义/通知文案/照片分组/最近核身素材。
- 数据库 schema/迁移/模型变更、历史 `id_photo_other_type` 回填或清理（复用既有 VARCHAR(50) 列；删除第二证件清理行为不变）。
- Checkout/担保合同上传、`IdPhotoUploader` 通用能力重写（复用既有 `extraFields`/`uploadBefore`/`chooseFile`）。
- 全量 `go test ./...`、全量前端 `npm run smoke`、预生产部署/真机回评（由 Gate-Board #2450 与验收流程承担）。
- 文档历史迁移说明以外的大规模重写（仅同步本单相关口径）。

## Dependencies

- none（无前置 Issue；不拆分：后端校验/持久化、PC 展示与移动端三入口围绕同一「第二证件类型」合同，拆分会造成中间态字段/页面不一致）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go handler 测试（R1/R2）、真实 DOM 证据（R3/R4）、文档静态断言（R5）与定向构建/lint/回归（R6）；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: L
- Basis: 后端 5 个 handler 文件 + 1 个新 Go 测试 + 7 个既有 Go 测试翻转/夹具更新；移动端 1 个新共享 util + 3 个页面 + 6 个 page-smoke 测试（1 新 + 2 翻转 + 3 既有夹具适配 id-photo-face-cta-3531 / register-address-3313 / register-region-3558）；PC 3 个源文件 + 1 个测试更新；2 个证据脚本（bash runner + esbuild/Chromium harness）；6 份文档 + 6 条合同行；无 DB 迁移/新端点/新依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/user_onboarding.go`
- `backend/handlers/registration_session.go`
- `backend/handlers/registration_helpers.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/face_review.go`
- `backend/handlers/second_doc_type_3562_test.go`
- `backend/handlers/second_doc_retire_3162_test.go`
- `backend/handlers/intro_letter_2057_test.go`
- `backend/handlers/registration_session_test.go`
- `backend/handlers/user_staff_type_2435_test.go`
- `backend/handlers/second_doc_3518_test.go`
- `backend/handlers/user_id_photos_test.go`
- `backend/handlers/face_capture_second_doc_3328_test.go`
- `frontend-mobile/src/utils/secondDocType.js`
- `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`
- `frontend-mobile/src/pages/Register.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`
- `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`
- `frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx`
- `frontend-pc/src/utils/faceReviewCheck.js`
- `frontend-pc/src/components/FaceReviewModals.jsx`
- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `frontend-pc/tests/faceReviewCheck-3298.test.mjs`
- `scripts/verify-3562.sh`
- `scripts/verify-3562.mjs`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/cases/id-photos.md`
- `docs/cases/cases.md`
- `docs/cases/user-management.md`

证据与簿记：

- `docs/evidence/3562/plan.md`
- `docs/evidence/3562/R1-backend-type-persist.txt`
- `docs/evidence/3562/R2-backend-review-type.txt`
- `docs/evidence/3562/R3-mobile-type-ui.txt`
- `docs/evidence/3562/R4-pc-review-type-ui.txt`
- `docs/evidence/3562/R5-docs.txt`
- `docs/evidence/3562/R6-regression-build-lint.txt`
- `docs/evidence/3562/evidence.json`
- `docs/evidence/3562/pre-ready-3562.json`

## Replay Availability

- 全部证据仓库内可复跑：R1/R2 为 `backend/handlers/second_doc_type_3562_test.go` 的定向 Go handler 测试（`testfixtures.SetupTestDB`/既有 `setupIdPhotoTestDB`，不依赖预生产/真实业务数据）；R3 为 vitest 真实 render/fireEvent；R4 为 esbuild 打包真实 PC 页面/弹窗 + headless Chromium DOM；R5 为文档静态 grep；R6 为定向 build/lint/既有回归。不需要 session/`.rpt`/`.dat` 回放，不依赖真机或外部服务；执行者与审计员共用同一仓库/fixture；产物均为文本（每个 < 1 MiB），无需 Seafile。
- 复跑命令（**两遍**，首遍因其余产物尚未落盘可能 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4 r5 r6; do bash scripts/verify-3562.sh $r; done; done`。
- heavy 命令（Go test/build、esbuild+Chromium、vitest、ESLint、Vite/Taro build）经 `heavy-run.sh --scope host`（host 锁只覆盖单条命令）；fixture 为临时测试库 + 内联 fetch stub，不触碰任何开发/预生产数据库。

*Model: DeepSeek V4.1 Flash 1214*



