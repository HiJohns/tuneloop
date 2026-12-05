## Accepted Plan (Rev 2)

Issue: #3007 — [Sub-task of #2978] 证件照/人脸素材上传链路：先 Probe 定位「无请求」真相，再补显式失败与落库断言
Checks-Index: v1
Tags: code:js, code:test, doc

### 0. 结论（Rev 2 只修订验收层，产品代码零改动）

Round 1 审计已核销产品实现：R1/R2/R3 的 render 级证据、代码可达性、端点口径、`### Files` 边界全部 PASS。REJECT 的 3 条全部落在**验收/证据层**：

| 审计项 | 缺陷 | Rev 2 处置 |
|---|---|---|
| Bug 1 | R4 合同断言是散文（`文件值 ≥1`），`contract-tokens.sh --lint-plan` → `NO_TOKENS:R4` / `--verify` exit 1；且该断言不可判别（修前 `grep -c registration-sessions` 同样 ≥1） | §6 R4 行改写为机器可判定 token `DOC_SESSION_ENDPOINT=1` / `DOC_UPLOAD_FAILURE=1`，命令把两 token 写入唯一产物 |
| Bug 2 | 本单是 `#2978` 最后一个子任务，却缺父/批次全量 gate 证据（pre-ready `P5/P15=N/A`） | 新增 `### Batch Gate Reference`（`docs/evidence/batch/2978/full-gate.txt`），P15 直接校验并让 P5 采信 |
| Bug 3 | Work Summary 声明跑过 ESLint，但无任何 artifact | 新增 R5（ESLint 定向、产物 `docs/evidence/3007/eslint-3007.txt`，token `ESLINT_EXIT` / `NO_UNDEF`） |

**禁止**在 Rev 2 之后用新提交冒充 fix commit：产品修复提交仍是 `db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1`，本轮之后的提交只能是证据/计划快照。

### 1. Decision Lock

| 决策项 | 结论 | 依据 | 未锁定处理 |
|---|---|---|---|
| D1 根因范围 | 按 H2/H4 合并修复：`chooseImage/chooseMedia` 失败显式提示、`uploadFile` 失败显式上抛、父组件感知上传失败 | Probe 证据 + `IdPhotoUploader.jsx`/`FaceCaptureUploader.jsx` | 若修复后仍无请求，转客户端 Probe |
| D2 成功语义 | 用户上传（非注册）成功后 `onChange(url)`；注册期 `uploadPending` 返回 URL/side；失败不得调用 `onChange` | 现有组件契约 | 已锁定 |
| D3 保存门禁 | `EditProfile` 在「用户已选图但上传未成功」时禁止提示「保存成功」，显示中文原因并允许重试 | 避免再次出现静默失败 | 已锁定 |
| D4 后端 | 不改后端接口/DB 结构；仅用现有上传端点验证落库 | Probe 已证明后端无请求，问题在前端 | 已锁定 |
| D5 未知标签 | selector `WARN:CHECK_UNKNOWN_TAG code:test` / `size:S`；本计划按 code:js/frontend 内联处理，不引入未选模块 | selector 输出 | 已记录 |
| D6 R4 断言口径 | R4 断言行只允许机器可判定 token：`DOC_SESSION_ENDPOINT` 是**守卫**（修前修后都为 1，保证端点口径不被删掉），`DOC_UPLOAD_FAILURE` 是**判别**（修前 0 → 修后 1）。两个 token 必须由同一条命令写入同一产物，禁止在 `evidence.json` 手打 | 审计 Bug 1；`scripts/contract-tokens.sh`（AGENTS.md §证据 runner 规则 1/6/7） | 若 `--verify` 仍 exit 1 → 回 Architect |
| D7 批次 gate 绑定 | `Batch Gate Reference.source_tree` = `051c2828701164559d7fb882492a33cf0cfa4e9b`（批次 gate 运行点，含 fix commit `db961f04b`）。pre-ready **必须**显式 `--fix-commit db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1`：证据提交不是 fix commit（`^fix(issue-3007)` 只匹配代码修复提交），不得让 P15 把后续证据提交当成 fix commit | 审计 Bug 2；`prompts/instructions.md` §7.2 Step 2.0（最后一个子任务的父/批次 gate） | `source_tree` 不可解析 → 回 Architect，不得改用分支名 |
| D8 ESLint 证据化 | R5 在 fix commit 的干净树上重跑 ESLint 并把 `ESLINT_EXIT` / `NO_UNDEF` 写进产物；`0 error` 由 eslint 退出码语义保证（有 error 即非 0） | 审计 Bug 3 | ESLint 环境不可用 → 报 `INFRA-BLOCKED`，不得跳过 |
| D9 P16 识别 + 静态行豁免 | 矩阵 R1–R3 行显式包含「控件」锚点并新增 `### Evidence Types`（R1–R3 `render`、R4 `static`、R5 `static`），使 pre-ready P16 真正计数（Rev 1 是 `N/A`）。R4/R5 为命令/文档结构断言而非 UI 渲染，**Owner 豁免**（UI static exemption）适用 | 审计附注（P16=N/A 盲区）；`prompts/checks/verification-matrix.md` §9.1 | P16 仍 `N/A` → 回 Architect |
| D10 证据生成点 | 所有 artifact 与 `evidence.json` 的 `build/commit/dirty` 统一为 `1.0.db961f04b` / `db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1` / `false`，在 fix commit 的干净树上生成（与本单既有 artifact 同法） | P12/P14 口径 | 不一致 → 重新生成，禁止只改 `evidence.json` |

### 2. Input Truth & Tool Preflight

- **Source of truth（代码）**：`frontend-mobile/src/components/IdPhotoUploader.jsx`、`FaceCaptureUploader.jsx`、`pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx`、`docs/cases/id-photos.md`（均已含 Rev 1 修复，**本 Rev 不再改动**）。
- **Source of truth（证据现状，`origin/issue-3007` head `dd602b770`）**：
  - `docs/evidence/3007/R1-id-photo-upload.txt` / `R2-face-capture.txt` / `R3-edit-save.txt`：render 级用例，token 与合同一致（审计已核销）。
  - `docs/evidence/3007/R4-doc.txt`：当前只有一行裸数字 `6`（**不合格**）→ 按 D6 重生成。
  - `docs/evidence/3007/eslint-3007.txt`：`0 errors, 49 warnings`，但无 `ESLINT_EXIT` / `NO_UNDEF` token，且 provenance commit 是证据提交（`051c28287`）而非 fix commit → 按 R5 重生成。
  - `docs/evidence/3007/build-3007.txt`：`H5_BUILD_EXIT=0` / `WEAPP_BUILD_EXIT=0` / `WXML_NATIVE_TAG_HITS=0`（weapp 原生标签探针为空）。
  - `docs/evidence/batch/2978/full-gate.txt`：`FULL_SUITE_EXIT=1 FAIL_COUNT=8 PANIC_COUNT=0 FULL_GATE_NEW_FAILURES=0 BASELINE_FAIL_COUNT=8 NEW_PANIC_COUNT=0`，`TIMEOUT=40m`，基线 `origin/develop`。
- **工具**：`npx vitest`（jsdom，render 级断言）、`npx eslint`（前端定向 lint）、`bash scripts/contract-tokens.sh`（合同 token 对账）、`bash scripts/plan-lint.sh`、`pre-ready-check.sh`（P12/P14/P15/P16/P17）。
- **复现命令（证据层自查，本地可离线复放）**：

```bash
bash scripts/contract-tokens.sh --plan docs/evidence/3007/plan.md --lint-plan
bash scripts/contract-tokens.sh --plan docs/evidence/3007/plan.md --verify
```

- **盲区**：weapp `Taro.chooseImage/chooseMedia` 的 `fail` 回调只能在 jsdom + weapp stub 下断言；真机抽检属部署侧人工项（Out of Scope）。
- **禁止**：用 `grep` 证明「上传成功」；用 build 通过替代 render；改后端接口；用 `evidence.json` 手打 token 冒充产物；把后续证据提交当 fix commit。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 证件照控件 选图/上传/失败显式 | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | 编辑资料证件照控件窗口 | choose 成功→upload 调用；upload 失败→中文提示且不 onChange；choose 失败→中文 toast | weapp/H5 render | `UPLOAD_CALLED=1`、`ONCHANGE_ON_FAIL=0`、`CHOOSE_FAIL_TOAST=1` | R1 |
| R2 人脸采集控件 选图失败显式 | `frontend-mobile/src/components/FaceCaptureUploader.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | 人脸采样控件（自拍/视频） | chooseMedia 成功→预览；失败→中文 toast，不静默 | weapp render | `FACE_CHOOSE_TOAST=1`、`FACE_SILENT_CATCH=0` | R2 |
| R3 编辑资料保存门禁控件 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | 编辑资料→保存控件 | 已选图未上传成功→阻断保存并提示；无待上传→正常保存 | weapp render | `SAVE_BLOCKED_ON_UPLOAD_FAIL=1`、`FALSE_SUCCESS_TOAST=0` | R3 |
| R4 文档：注册期 session 端点 / 失败口径 | `docs/cases/id-photos.md` | 静态文档 | 文档结构断言（token 化） | 文档 | `DOC_SESSION_ENDPOINT=1`、`DOC_UPLOAD_FAILURE=1` | R4 |
| R5 ESLint 定向零错误（补充证据） | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/components/FaceCaptureUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | 静态检查命令 | 定向 lint 扫描 | 命令行 | `ESLINT_EXIT=0`、`NO_UNDEF=0` | R5 |

### 4. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | mock `Taro.chooseImage` 返回 tempFilePath；mock 上传成功/失败两态；render `IdPhotoUploader` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t IdPhotoUploader` | `docs/evidence/3007/R1-id-photo-upload.txt` |
| R2 | mock `Taro.chooseMedia` reject（权限拒绝/cancel）；render `FaceCaptureUploader` | 同上（`-t FaceCapture`） | `docs/evidence/3007/R2-face-capture.txt` |
| R3 | render `EditProfile`（mock 用户/上传 500）；点击保存 | 同上（`-t EditProfile`） | `docs/evidence/3007/R3-edit-save.txt` |
| R4 | fix commit 后的 `docs/cases/id-photos.md` | 结构断言命令（§6 R4 行逐字执行） | `docs/evidence/3007/R4-doc.txt` |
| R5 | fix commit 后的 4 个前端文件（lint 输入） | `cd frontend-mobile && npx eslint ...`（§6 R5 行逐字执行） | `docs/evidence/3007/eslint-3007.txt` |

### 5. Assertions

- R1：`UPLOAD_CALLED=1`（choose 后调用上传）；`ONCHANGE_ON_FAIL=0`；`CHOOSE_FAIL_TOAST=1`。
- R2：`FACE_CHOOSE_TOAST=1`；`FACE_SILENT_CATCH=0`。
- R3：`SAVE_BLOCKED_ON_UPLOAD_FAIL=1`；`FALSE_SUCCESS_TOAST=0`。
- R4：`DOC_SESSION_ENDPOINT=1`（守卫 token：文档必须继续登记 `registration-sessions` 会话级端点）；`DOC_UPLOAD_FAILURE=1`（判别 token：文档必须含「上传失败与重试口径」小节）。两 token 由同一条命令的 `awk` 计数归一化产出，**不是** `evidence.json` 手打。
- R5：`ESLINT_EXIT=0`（eslint 有 error 即非 0）；`NO_UNDEF=0`（输出中 `no-undef` 命中数）。
- **负例**：
  - R1：uploadFile reject 时仍调用 onChange → `ONCHANGE_ON_FAIL=1` → FAIL；chooseImage reject 时无 toast → `CHOOSE_FAIL_TOAST=0` → FAIL；选图后不调用上传 → `UPLOAD_CALLED=0` → FAIL。
  - R2：chooseMedia reject 走空 catch 静默 → `FACE_SILENT_CATCH=1`、`FACE_CHOOSE_TOAST=0` → FAIL；选图成功但不设预览 → 预览断言缺失 → FAIL。
  - R3：上传失败仍提示「保存成功」→ `FALSE_SUCCESS_TOAST=1` → FAIL；失败态未阻断保存 → `SAVE_BLOCKED_ON_UPLOAD_FAIL=0` → FAIL。
  - R4：把「### 上传失败与重试口径（#3007）」小节删掉（= 修前文档）后同命令 → `DOC_UPLOAD_FAILURE=0` → FAIL；把会话端点段落删掉 → `DOC_SESSION_ENDPOINT=0` → FAIL。
  - R5：把 `IdPhotoUploader.jsx` 的 `dialog` 引入改回未定义标识符 → eslint `no-undef` 命中 → `NO_UNDEF` > 0 且 `ESLINT_EXIT` ≠ 0 → FAIL。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t IdPhotoUploader > ../docs/evidence/3007/R1-id-photo-upload.txt` | `docs/evidence/3007/R1-id-photo-upload.txt` | exit 0 且含 `UPLOAD_CALLED=1` `ONCHANGE_ON_FAIL=0` `CHOOSE_FAIL_TOAST=1` | PASS | choose 失败无 toast、失败仍 onChange → FAIL | dev |
| R2 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t FaceCapture > ../docs/evidence/3007/R2-face-capture.txt` | `docs/evidence/3007/R2-face-capture.txt` | exit 0 且含 `FACE_CHOOSE_TOAST=1` `FACE_SILENT_CATCH=0` | PASS | chooseMedia reject 静默 → FAIL | dev |
| R3 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t EditProfile > ../docs/evidence/3007/R3-edit-save.txt` | `docs/evidence/3007/R3-edit-save.txt` | exit 0 且含 `SAVE_BLOCKED_ON_UPLOAD_FAIL=1` `FALSE_SUCCESS_TOAST=0` | PASS | 上传失败仍提示保存成功 → FAIL | dev |
| R4 | `{ printf '# build=1.0.<fix8> # commit=<sha40> # dirty=false\n'; printf 'DOC_SESSION_ENDPOINT=%s\n' "$(awk '/registration-sessions/{n++} END{print (n>0?1:0)}' docs/cases/id-photos.md)"; printf 'DOC_UPLOAD_FAILURE=%s\n' "$(awk '/上传失败与重试口径/{n++} END{print (n>0?1:0)}' docs/cases/id-photos.md)"; } > docs/evidence/3007/R4-doc.txt` | `docs/evidence/3007/R4-doc.txt` | 首行 provenance 且含 `DOC_SESSION_ENDPOINT=1` `DOC_UPLOAD_FAILURE=1` | PASS | 修前文档同命令 → `DOC_UPLOAD_FAILURE=0` → FAIL | dev |
| R5 | `cd frontend-mobile && npx eslint src/components/IdPhotoUploader.jsx src/components/FaceCaptureUploader.jsx src/pages-weapp/profile/edit/EditProfile.jsx scripts/page-smoke/id-photo-upload-3007.test.jsx > ../tmp/eslint-3007.out 2>&1; rc=$?; { printf '# build=1.0.<fix8> # commit=<sha40> # dirty=false\n'; cat ../tmp/eslint-3007.out; printf 'ESLINT_EXIT=%s\n' "$rc"; printf 'NO_UNDEF=%s\n' "$(awk '/no-undef/{n++} END{print n+0}' ../tmp/eslint-3007.out)"; } > ../docs/evidence/3007/eslint-3007.txt` | `docs/evidence/3007/eslint-3007.txt` | 首行 provenance 且含 `ESLINT_EXIT=0` `NO_UNDEF=0` | PASS | 出现 no-undef / 任一 error → `NO_UNDEF` > 0 或 `ESLINT_EXIT` ≠ 0 → FAIL | dev |

> `<fix8>` / `<sha40>` 在执行时替换为 `db961f04b` / `db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1`（D10）。合同 token 的唯一源是本表：任何 runner / `evidence.json` 的 token 必须逐字来自此表（`bash scripts/contract-tokens.sh --plan docs/evidence/3007/plan.md --checklist`）。

### 7. Artifact Provenance

- 生成器：`id-photo-upload-3007.test.jsx`（render 级 vitest）、`npx eslint`（R5）、`awk` 结构断言（R4）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 每个文本 artifact 首行统一为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；`docs/evidence/3007/evidence.json` 的 `build` / `commit` / `dirty` 与所有 artifact 逐字一致（P14）。
- 逐份产物：
  - `docs/evidence/3007/R1-id-photo-upload.txt`
  - `docs/evidence/3007/R2-face-capture.txt`
  - `docs/evidence/3007/R3-edit-save.txt`
  - `docs/evidence/3007/R4-doc.txt`（Rev 2 重生成：provenance + 两 token）
  - `docs/evidence/3007/eslint-3007.txt`（Rev 2 重生成：provenance + `ESLINT_EXIT` / `NO_UNDEF`）
  - `docs/evidence/3007/pre-ready-3007.json`
  - `docs/evidence/3007/evidence.json`
- 补充证据（不新增合同行，变更范围外但需登记以便 P6）：`docs/evidence/3007/build-3007.txt`、`docs/evidence/batch/2978/full-gate.txt`。

### Batch Gate Reference

batch: 2978
source: docs/evidence/batch/2978/full-gate.txt
source_tree: 051c2828701164559d7fb882492a33cf0cfa4e9b
result: FULL_SUITE_EXIT=1 FAIL_COUNT=8 PANIC_COUNT=0 FULL_GATE_NEW_FAILURES=0 BASELINE_FAIL_COUNT=8 NEW_PANIC_COUNT=0
timeout: 40m
marker: BATCH_GATE_REF_OK
note: 基线差分模式（`BASELINE=origin/develop`，`BASELINE_FAIL_COUNT=8` 与 HEAD 的 8 条同集合，`FULL_GATE_NEW_FAILURES=0`）；`source_tree` 是批次 gate 运行点，含 fix commit `db961f04b`。前端全量证据（H5/weapp 构建 + 原生标签探针为空）见 `docs/evidence/3007/build-3007.txt`（`H5_BUILD_EXIT=0`、`WEAPP_BUILD_EXIT=0`、`WXML_NATIVE_TAG_HITS=0`）。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom + `render(` / `fireEvent` + dialog 提示断言 |
| R2 | render | vitest jsdom + `render(` / `fireEvent`（weapp 分支 chooseMedia reject） |
| R3 | render | `render(` EditProfile + `fireEvent` 保存门禁断言 |
| R4 | static | 文档结构断言（`awk` 计数写成 token），Owner 豁免见 D9 |
| R5 | static | ESLint 命令输出断言（非 UI 渲染），Owner 豁免见 D9 |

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
- `docs/evidence/3007/eslint-3007.txt`
- `docs/evidence/3007/build-3007.txt`
- `docs/evidence/batch/2978/full-gate.txt`
- `docs/evidence/3007/evidence.json`
- `docs/evidence/3007/pre-ready-3007.json`

### 证据来源

- Round 1 审计（#3007 评论 2026-12-05）与 Investigation Packet（`root_cause: plan_gap`）：本 Rev 的 3 处修订与 1 处门禁口径补强逐条对应其 Bug 1/2/3 与 P16 附注。
- Probe 结果：#3007 评论 2026-12-05（预生产只读 `journalctl` + DB；0 上传请求 / 0 批次 / 无 `PUT /api/users/me`）。
- 代码与证据事实：`origin/issue-3007`（head `dd602b770`）内的 5 个产品/测试/文档文件与 `docs/evidence/3007/`、`docs/evidence/batch/2978/`。
- 无 `.rpt` / `.dat` / AI 审计报告引用；本计划不依赖离线 replay 包。

## Replay Availability

- 本计划不使用 session/.rpt/.dat 产物；render 测试使用内联 mock fixture（Taro.chooseImage/chooseMedia/uploadFile），任何节点可离线复放 `npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx`。
- R4/R5 为纯本地命令（`awk` / `npx eslint`），产物与 token 可由任意节点逐字重跑；批次 gate 证据 `docs/evidence/batch/2978/full-gate.txt` 已在仓库内，可在目标节点读取复核。
- 真实设备抽检不在合同内，作为发布后人工观察项。

### Workload

- Size: S
- Basis: 0 个新增/修改前端实现文件（Rev 1 已实现）+ 0 个新增测试文件；本轮只重生成 2 份证据（R4/R5）+ 更新 evidence.json/plan 快照；无后端/迁移
- Confidence: high

### Out of Scope

- 不改任何产品代码（R1–R3 实现已通过审计）；本轮提交只能是证据/计划快照。
- 不改后端上传接口/DB 结构；不改注册期 session 转正语义（`registration_sessions` → `users` 回填）本身，只在文档写明。
- 不做真机摄像头/格式兼容性修复（若修复后仍无请求，另立 Probe/Bug）；真机上传抽检为部署侧人工项，PASS 轮由 `scripts/ops-followup.sh` 落 `waitForConfirm` 跟踪单。
- 不改人脸识别页退出逻辑（#3006 已完成）。

### Dependencies

**依赖**: #3006

*Model: DeepSeek V4.1 Flash 1017*

