## Accepted Plan (Rev 1)

Issue: #3007 — [Sub-task of #2978] 证件照/人脸素材上传链路：先 Probe 定位「无请求」真相，再补显式失败与落库断言
Checks-Index: v1
Tags: code:js, code:test, doc

### 0. 结论

Probe（2026-12-05，预生产只读）已排除 H1/H3：故障时段 `registration-sessions` / `id-photo` / `face-capture` 请求均为 0，`face_capture_batches` 0 行，无 `PUT /api/users/me`。剩余 H2（前端没发起上传）/ H4（`uploadFile` 失败未显式上抛）。

本计划不依赖继续区分 H2/H4：统一要求「选图后必须调用上传、失败必须显式中文提示、成功才回调 URL」；同时给 `EditProfile` 增加「已选图但未上传成功」的保存门禁，避免再出现「保存成功但 DB 无证件照」。

### 1. Decision Lock

| 决策项 | 结论 | 依据 | 未锁定处理 |
|---|---|---|---|
| D1 根因范围 | 按 H2/H4 合并修复：`chooseImage/chooseMedia` 空 catch、`uploadFile` 失败静默、父组件未感知上传失败 | Probe 证据 + `IdPhotoUploader.jsx`/`FaceCaptureUploader.jsx` 代码 | 若修复后仍无请求，转客户端 Probe |
| D2 成功语义 | 用户上传（非注册）成功后 `onChange(url)`；注册期 `uploadPending` 返回 URL/side；失败不得调用 `onChange` | 现有组件契约 | 已锁定 |
| D3 保存门禁 | `EditProfile` 在「用户已选图但上传未成功」时禁止提示「保存成功」，显示中文原因并允许重试 | 避免再次出现静默失败 | 已锁定 |
| D4 后端 | 不改后端接口/DB 结构；仅用现有 `POST /api/user/id-photo` 与 `POST /api/user/face-capture` 验证落库 | Probe 已证明后端无请求，问题在前端 | 已锁定 |
| D5 未知标签 | selector `WARN:CHECK_UNKNOWN_TAG needs-evidence/frontend`；本计划按 code:js/frontend 内联处理，不引入未选模块 | selector 输出 | 已记录 |

### 2. Input Truth & Tool Preflight

- **Source of truth**：`frontend-mobile/src/components/IdPhotoUploader.jsx`、`FaceCaptureUploader.jsx`、`pages-weapp/profile/edit/EditProfile.jsx`、`pages/FaceVerify.jsx`；Probe 证据见 #3007 评论（2026-12-05）。
- **Probe 结论**：0 上传请求 / 0 批次 / 无 PUT；`EditProfile` 的「保存成功」只覆盖了姓名/手机号。
- **工具**：`npx vitest`（frontend-mobile，jsdom）用于 render 级断言；`grep` 仅用于文档/静态断言，不替代 render。
- **盲区**：weapp `Taro.chooseImage/chooseMedia` 的 `fail` 回调无法在 jsdom 真机复现，测试必须 mock `Taro.chooseMedia` 并断言 `dialog.toast`；真实设备仍需一次抽检。
- **禁止**：用 `grep` 证明“上传成功”；用 build 通过替代 render；改后端接口。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 IdPhotoUploader 选图/上传/失败显式 | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | 编辑资料证件照窗口 | choose 成功→upload 调用；upload 失败→中文 toast 且不 onChange；choose 失败→中文 toast | weapp/H5 render | `UPLOAD_CALLED=1`、`ONCHANGE_ON_FAIL=0`、`CHOOSE_FAIL_TOAST=1` | R1 |
| R2 FaceCaptureUploader 选图失败显式 | `frontend-mobile/src/components/FaceCaptureUploader.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | 人脸采样自拍/视频 | chooseMedia 成功→预览；失败→中文 toast，不静默 | weapp render | `FACE_CHOOSE_TOAST=1`、`FACE_SILENT_CATCH=0` | R2 |
| R3 EditProfile 保存门禁 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | 编辑资料→保存 | 已选图未上传成功→阻断保存并提示；无待上传→正常保存 | weapp render | `SAVE_BLOCKED_ON_UPLOAD_FAIL=1`、`FALSE_SUCCESS_TOAST=0` | R3 |
| R4 文档：注册期 session 端点 / 失败口径 | `docs/cases/id-photos.md` | 静态文档 | 文档结构断言 | 文档 | `DOC_SESSION_ENDPOINT=1`、`DOC_UPLOAD_FAILURE=1` | R4 |

### 4. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | mock `Taro.chooseImage` 返回 tempFilePath；mock `uploadFile` 成功/失败两态；render `IdPhotoUploader` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx` | `docs/evidence/3007/R1-id-photo-upload.txt` |
| R2 | mock `Taro.chooseMedia` reject；render `FaceCaptureUploader` | 同上（`-t FaceCapture`） | `docs/evidence/3007/R2-face-capture.txt` |
| R3 | render `EditProfile`（mock 用户/上传失败）；点击保存 | 同上（`-t EditProfile`） | `docs/evidence/3007/R3-edit-save.txt` |
| R4 | fix commit 后 `docs/cases/id-photos.md` | `grep` 结构断言 | `docs/evidence/3007/R4-doc.txt` |

### 5. Assertions

- R1：`UPLOAD_CALLED=1`（choose 后调用 uploadFile）；`ONCHANGE_ON_FAIL=0`；`CHOOSE_FAIL_TOAST=1`（chooseImage reject 时 dialog.toast 被调用）。
- R2：`FACE_CHOOSE_TOAST=1`；`FACE_SILENT_CATCH=0`（源码无空 catch 分支未提示）。
- R3：`SAVE_BLOCKED_ON_UPLOAD_FAIL=1`；`FALSE_SUCCESS_TOAST=0`（不得出现「保存成功」）。
- R4：`DOC_SESSION_ENDPOINT=1`（含 registration-sessions 端点说明）；`DOC_UPLOAD_FAILURE=1`（含失败/重试口径）。
- **负例**：uploadFile reject 时仍调用 onChange → R1 FAIL；chooseImage reject 时无 toast → R1 FAIL；上传失败仍弹「保存成功」→ R3 FAIL；文档仍只写 `/user/id-photo` → R4 FAIL。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t IdPhotoUploader > ../docs/evidence/3007/R1-id-photo-upload.txt` | `docs/evidence/3007/R1-id-photo-upload.txt` | exit 0 且含 `UPLOAD_CALLED=1` `ONCHANGE_ON_FAIL=0` `CHOOSE_FAIL_TOAST=1` | PASS | choose 失败无 toast、失败仍 onChange → FAIL | dev |
| R2 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t FaceCapture > ../docs/evidence/3007/R2-face-capture.txt` | `docs/evidence/3007/R2-face-capture.txt` | exit 0 且含 `FACE_CHOOSE_TOAST=1` `FACE_SILENT_CATCH=0` | PASS | chooseMedia reject 静默 → FAIL | dev |
| R3 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t EditProfile > ../docs/evidence/3007/R3-edit-save.txt` | `docs/evidence/3007/R3-edit-save.txt` | exit 0 且含 `SAVE_BLOCKED_ON_UPLOAD_FAIL=1` `FALSE_SUCCESS_TOAST=0` | PASS | 上传失败仍提示保存成功 → FAIL | dev |
| R4 | `grep -c 'registration-sessions' docs/cases/id-photos.md > docs/evidence/3007/R4-doc.txt` | `docs/evidence/3007/R4-doc.txt` | 文件值 ≥1 且 fix commit 后生成 | PASS | 文档仍只写 user 端点 → FAIL | dev |

### 7. Artifact Provenance

- 生成器：`id-photo-upload-3007.test.jsx`（render 级 vitest）；R4 为 grep 静态断言。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$；每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`；证据在 fix commit 后生成。
- 产物：
  - `docs/evidence/3007/R1-id-photo-upload.txt`
  - `docs/evidence/3007/R2-face-capture.txt`
  - `docs/evidence/3007/R3-edit-save.txt`
  - `docs/evidence/3007/R4-doc.txt`
  - `docs/evidence/3007/pre-ready-3007.json`

### Files（变更文件清单）

- `frontend-mobile/src/components/IdPhotoUploader.jsx`
- `frontend-mobile/src/components/FaceCaptureUploader.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx`
- `docs/cases/id-photos.md`
- `docs/evidence/3007/R1-id-photo-upload.txt`
- `docs/evidence/3007/R2-face-capture.txt`
- `docs/evidence/3007/R3-edit-save.txt`
- `docs/evidence/3007/R4-doc.txt`
- `docs/evidence/3007/pre-ready-3007.json`

### 证据来源

- Probe 结果：#3007 评论（2026-12-05，预生产只读 journalctl + DB）。
- 代码事实：`frontend-mobile/src/components/IdPhotoUploader.jsx`、`FaceCaptureUploader.jsx`、`pages-weapp/profile/edit/EditProfile.jsx`。
- 无 `.rpt` / `.dat` / AI 审计报告引用；本计划不依赖离线 replay 包。

## Replay Availability

- 本计划不使用 session/.rpt/.dat 产物；render 测试使用内联 mock fixture（Taro.chooseImage/uploadFile），任何节点可离线重放。
- 真实设备抽检不在合同内，作为发布后人工观察项。

### Workload

- Size: S
- Basis: 3 个前端实现文件 + 1 个 render 测试 + 1 篇文档 + 4 条证据；无后端/迁移
- Confidence: high

### Out of Scope

- 不改后端上传接口/DB 结构；
- 不改注册期 session 转正语义（`registration_sessions` → `users` 回填）本身，只在文档写明；
- 不做真机摄像头/格式兼容性修复（若修复后仍无请求，另立 Probe/Bug）；
- 不改人脸识别页退出逻辑（#3006 已完成）。

### Dependencies

**依赖**: #3006

