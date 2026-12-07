## Accepted Plan (Rev 1)

Issue: #3162 — [Task] Retire second-document type and intro-letter requirements

Checks-Index: v1

> 来源：Issue 正文（背景 / 决策锁定 1–5 / 改动清单 / 验收 R1–R7）+ 本轮代码实测（行号见 `## 背景与缺口`）+ `scripts/select-checks.sh` 选中模块（`light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`frontend-diag`）+ Owner 2026-12-07 产品口径（第二证件不再区分类型、介绍信退役、推荐信退役）。
> [Core Update Required]：本单改变 `docs/spec/features.md`（免押资格）、`docs/spec/api/api.md`（上传 / 审核 / 用户资料 / 下单契约）、`docs/spec/ui/ui.md`（注册页 / 编辑资料 / 审核页）三份核心文档里已写成硬规则的旧口径，必须同单同步（见 `## Core Update`）。
> `WARN:CHECK_UNKNOWN_TAG status:todo`（选择器把状态标签当未知 tag 报告；未选中模块按 `SKIP:CHECK_NOT_SELECTED` 处理，不额外读取）。

## 背景与缺口（本轮实测，可复现）

1. 上传侧强制类型 + 介绍信：`POST /api/user/id-photo`（`backend/handlers/user_onboarding.go:129-152`）对 `side=other` 校验 `second_doc_type` 枚举，`student` 缺 `intro_letter_url` → `40902` + `data.reasons=["no_intro_letter"]`；同一套逻辑在注册会话端点 `POST /api/auth/registration-sessions/:id/id-photo`（`backend/handlers/registration_session.go:520-540`）与建会话 `POST /api/auth/registration-sessions`（`:143-146`）各有一份。
2. 写入侧（类型/介绍信落库）共 5 处：`user_onboarding.go:234-249`（上传分支）、`registration_session.go:580-598`（会话 form_data）、`registration_helpers.go:129-131`（新建用户）、`:259-261`（激活预留用户）、`:363-366`（注册完成照片转移）。
3. 审核侧强制类型：`backend/handlers/face_review.go:295-305`（`second_doc` approve 必填 `second_doc_type`）、`:318-328`（`student` 缺介绍信 → `40912`）、`:344-352`（写 `id_photo_other_type`）；PC 审核弹窗同一口径：`frontend-pc/src/pages/admin/face-review/index.jsx:122-135`（前置校验）、`:427-435`（禁用通过）、`:493-521`（类型 Select + 介绍信展示 + 缺介绍信告警）。
4. 免押资格硬编码「学生/教师」：`backend/handlers/deposit_waiver.go:78-84`（`identity_not_student_or_teacher`）、`:115-119`（文案「需完成学生/教师身份认证」）、前端副本 `frontend-mobile/src/utils/depositWaiver.js:24`（「免押金仅限学生／教职工申请」）。
5. 推荐信仍有活代码 + 仍是下单硬前置：`frontend-mobile/src/pages-weapp/Checkout.jsx:8,108-111,272-289,835-839,976-993`（两处组件各一份死 import / 死 state / 死 handler）、`frontend-mobile/src/utils/depositWaiver.js:65-114`（`waiverTemplateUrl` / `downloadLetterTemplate` / `uploadLetterPhoto`）、静态模板 `frontend-mobile/public/deposit-waiver-recommendation-template.pdf`；**下单内部差额路径把推荐信当硬前置**：`backend/handlers/user_rental.go:300-316`（`validateReducedDepositRequest` → `40002`「差额押金订单需要推荐信」），落库见 `:796` / `:1311`（`RecommendationLetter: recommendationLetter(...)`）。
6. 用户自助资料仍可写类型：`PUT /api/users/me`（`backend/handlers/user_staff.go:2187-2205` 枚举校验 / 40903 / 写入，`:2305-2307` 回显）。
7. 运营筛选口径失效：`GET /api/admin/user-management?second_doc_type=unset`（`backend/handlers/user_management.go:60-63`）+ PC 控件 `frontend-pc/src/pages/System/UserManagement.jsx:443-452`（「有照片·类型未定」）——类型退役后该筛选会把「所有有第二证件照的用户」都算成未定。
8. 前端三处入口 + 组件：`frontend-mobile/src/pages/Register.jsx:8,50-58,246-266,270-276`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:8,45-56,183-186,271-277,391-418`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:11,41-42,95-98,168-172,249-255,299-337`、`frontend-mobile/src/components/IntroLetterUploader.jsx`（整组件，仅上述三处页面入口引用 + 一处待删除的旧测试 mock）。
9. 既有断言钉死旧语义（必须翻转，清单见 `## 翻转的既有断言`）：`backend/handlers/intro_letter_2057_test.go`（6 例）、`deposit_waiver_1867_test.go`（`student/teacher` 必要条件）、`face_second_doc_1924_test.go`（必填类型）、`user_staff_type_2435_test.go`（PUT 写类型）、`user_management_2435_test.go`（unset 筛选）、`registration_session_test.go`（注册落类型）、`frontend-mobile/scripts/page-smoke/second-doc-type-fallback-2435.test.jsx`（四态类型渲染 + PUT 带类型）。

## 变更点（实现步骤）

### 1. 上传契约：`POST /api/user/id-photo`（`UploadIDPhoto`）

- 删除 `side=other` 的 `second_doc_type` 枚举校验与「`student` 缺介绍信 → `40902 no_intro_letter`」分支；`side` 白名单与「`side=other` 需先有身份证正反面」（`40902` + `reasons=["no_id_photo"]`）**保持不变且顺序不变**。
- 落库分支改为：只写 `id_photo_other_verified=false`；**不触碰** `id_photo_other_type` / `intro_letter_url`（历史值原样保留，对应 R6「既有值保持不变」）。
- 请求字段 `second_doc_type` / `intro_letter_url` 仍接受（旧客户端兼容）：**不校验、不落库、不报错**。
- `AdminUploadIDPhoto` 同口径复核（当前不写类型列，仅确认无新增写入）。

### 2. 注册会话：`POST /api/auth/registration-sessions` + `POST /api/auth/registration-sessions/:id/id-photo`

- `CreateRegistrationSession`：保留 `id_photo_other_type` JSON 绑定位（旧客户端仍会传），**忽略**其值——不再做枚举校验（`:143-146`），不再写入 `form.IdPhotoOtherType`。
- `UploadSessionIDPhoto`：删 `second_doc_type` 校验与 `no_intro_letter` 40902；`side=other` 不再写 `form.IdPhotoOtherType` / `form.IntroLetterURL`。
- `side=intro` 仍接受（旧客户端一致性）：文件照常落盘并登记 `media_registry`，但**不写** `form.IntroLetterURL`（旧客户端上传不报错、新数据不落介绍信；孤儿文件清理不属本单）。

### 3. 注册完成不再写类型/介绍信（`registration_helpers.go`）

- 删除 `:129-131`（新建用户 `IntroLetterURL`）、`:259-261`（激活预留用户 `intro_letter_url`）、`:363-366`（照片转移里的 `id_photo_other_type`）。
- 照片转移只写 `id_photo_front/back/other`；`ensureSecondDocBatch` 逻辑不变（第二证件仍需人工审核）。

### 4. 审核端：`POST /api/admin/face-review/:batchId`（`kind=second_doc`）

- 删除「`second_doc_type` 必填且需枚举合法」校验与「`student` 缺介绍信 → `40912`」分支。
- approve 只写 `id_photo_other_verified=true`（+ `updated_at`），**不写** `id_photo_other_type`；`kind=registration` 分支不变。
- 审核队列 / 详情 / 历史（`queue`、`UserBatches`、`History`）**保持读取** `id_photo_other_type`、`intro_letter_url` 作为历史只读证据，不改字段集（R3）。
- 请求里的 `second_doc_type` 接受并忽略（不进 audit 快照；历史快照字段保留可读）。

### 5. 免押资格（`deposit_waiver.go`）

- 删除「类型必须为 `student`/`teacher`」条件与 `identity_not_student_or_teacher` reason。
- 资格改为：`face_verified` + `id_photo_other_verified`（+ 现有信用分判定保持不变，信用分退役属 `#3161`，见 `## Out of Scope`）。
- 文案改为「免押租赁需完成实名认证与第二证件认证，且信用分不低于 %d」；前端 `REASON_COPY` 删除 `identity_not_student_or_teacher`。

### 6. 用户自助资料：`PUT /api/users/me`（`UpdateCurrentUser`）

- `id_photo_other_type` 接受并忽略：删枚举校验（`40002`）、删「已认证不可修改」（`40903`）、删 `localUpdates` 写入、删响应回显。

### 7. 推荐信退役（下单 + 前端残留）

- `backend/handlers/user_rental.go`：`validateReducedDepositRequest` 删除「推荐信为空 → `40002`」，保留内部资格校验 + 2 位担保人；`recommendationLetter()` 恒返回 `""`（请求字段接受并忽略，不再落库）。
- 历史订单 `orders.recommendation_letter` 与 `OrderDetail`/`OrderPayment` 的只读展示**保持不变**。
- 前端：删除 `frontend-mobile/src/pages-weapp/Checkout.jsx` 两处死 import / state / handler / `fetchWaiverEligibility(...).then(setWaiver)` 死调用；`frontend-mobile/src/utils/depositWaiver.js` 删除 `waiverTemplateUrl` / `downloadLetterTemplate` / `uploadLetterPhoto`（保留 `fetchWaiverEligibility` / `waiverReasonText` / `isVerifyGateReason` / `showWaiverIneligible`，后续资格提示仍要用）；删除 `frontend-mobile/public/deposit-waiver-recommendation-template.pdf`。

### 8. 前端三处入口（H5 + weapp）

- `pages/Register.jsx`、`pages-weapp/profile-complete/ProfileComplete.jsx`、`pages-weapp/profile/edit/EditProfile.jsx`：
  - 删除第二证件类型 Picker、`SECOND_DOC_OPTIONS`/`SECOND_DOC_LABELS`/`secondDocType` 状态、类型展示段（「第二证件类型：…」）、介绍信上传控件与 `IntroLetterUploader` import/ref、`intro_letter_url` 传参；
  - 上传调用不再带 `second_doc_type`/`intro_letter_url`（`uploadPending()` 无参）；
  - `EditProfile` 的 `gateSecondDoc` 只保留「身份证正反面未上传则不发请求」前置（与 `#3160` R2 同口径）；
  - 文案改为「第二证件照（可选）」+ 保留「请先上传身份证正反面，再上传第二证件」提示。
- 删除 `frontend-mobile/src/components/IntroLetterUploader.jsx`（除上述三处入口与待删除的旧测试 mock 外无引用）。
- `frontend-mobile/src/i18n/locales/zh-CN.json`：删除已无引用的 `（学生证/教职工证/工作证等；类型由平台审核时指定，可用于免押金等政策）` 键。

### 9. PC 审核端与用户管理

- `frontend-pc/src/pages/admin/face-review/index.jsx`：删除类型 Select、`secondDocType` state、`needsSecondType` 必填校验、`student` 缺介绍信禁用与告警、payload 的 `second_doc_type`；改为只读展示「历史第二证件类型：{中文}」（仅有历史值时显示）；历史介绍信图片仍只读展示。
- `frontend-pc/src/pages/System/UserManagement.jsx`：删除「第二证件：有照片·类型未定」筛选控件与 `secondDocType` state / 请求参数；`其他证件照片` 标签仅在历史类型有值时追加「（类型）」，否则只显示「其他证件照片」（不再出现「类型未定：待审核」）。
- `backend/handlers/user_management.go`：删除 `second_doc_type=unset` 查询分支（参数被忽略；列表/详情仍返回历史类型）。

### 10. 文档与词典同步

- `docs/spec/features.md`：§3（第二证件可选/独立复核）与 §九（内部免押 D1 保留条件）改为「类型不再区分、介绍信/推荐信退役」。
- `docs/spec/api/api.md`：`POST /api/user/id-photo`、`POST /api/auth/registration-sessions/:id/id-photo`、`POST /api/admin/face-review/:batchId`、`PUT /api/users/me`、`POST /api/user/orders`（+ `/batch`）、`GET /api/admin/user-management` 条目按新口径改写；删除 `no_intro_letter` / `40912` 契约。
- `docs/spec/ui/ui.md`：§注册页第二证件区、§编辑资料第二证件行、§2.22.2、§2.21.2（second_doc 复审）、§2.99 差额档资格。
- `docs/cases/id-photos.md`：seq 3/4 的 `controls` 去掉「证件类型选择」；`rule` 同步。
- `docs/cases/user-management.md`：`:35` 的类型/介绍信口径改为历史只读。
- `docs/topics/wechat/wechat-payscore-deposit-waiver.md`：`:135` 判定表去掉「学生 / 教师 + 推荐信」。

### 11. 证据脚本

- `backend/handlers/second_doc_retire_3162_test.go`（新增，R1–R4/R7 的 Go 集成用例，带负例）。
- `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`（新增，R5：`@testing-library` 真 `render(` 三处入口）。
- `scripts/verify-3162-pc.mjs`（新增，R6：esbuild 打包真实组件 + Chromium `--dump-dom` 断言 DOM）。
- `scripts/verify-3162.sh`（新增，r1–r8；`source scripts/verify-lib.sh`，首行 provenance、末行 `verify_lib_finish 3162`；重命令经 `scripts/heavy-run.sh`）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/features.md` :18 | 写「第二证件照可选……第二证件类型/认证态由独立复审处理」「补交重置认证态」 | 保留可选与独立复审，删除「类型」维度；注明类型/介绍信已退役、历史值只读 | 决策锁定 1/3：类型不再区分，文档不得再要求类型 |
| `docs/spec/features.md` :35、:315 | 差额档旧资格写「学生/教职工 + 内部信用分 + 推荐信」，:315 又写「既有学生/教师免押与推荐信流程保留」 | 改为「内部路径资格 = 实名 + 第二证件已审核 + 信用分（信用分退役另单）；推荐信退役」，删除学生/教师与推荐信 | 决策锁定 2/5 |
| `docs/spec/api/api.md` :605、:607 | 审核端 `student` 缺介绍信 → `40912 no_intro_letter`；second_doc approve 写类型 | 删除 40912/介绍信契约；approve 只写 `id_photo_other_verified`；类型为历史只读字段 | 决策锁定 3 |
| `docs/spec/api/api.md` :740 | `id_photo_other_type` 用户自报、认证后不可覆盖、非法枚举 `40002` | 标注「历史字段，仅只读返回；写入侧全部忽略」 | 决策锁定 1/3 |
| `docs/spec/api/api.md` :5118-5121、:5261 | `side=other` 必带 `second_doc_type`、`student` 缺介绍信 `40902` | 改为「两字段接受并忽略；无类型/介绍信要求；仍保留身份证正反面前置 `40902 no_id_photo`」 | 决策锁定 1/5 |
| `docs/spec/api/api.md` :3178、:3233 | 差额档要求「#1867 资格 + 2 担保人 + 推荐信」，缺推荐信 `40002` | 删除推荐信前置（含 `/batch`），保留资格 + 2 担保人 | 决策锁定 5 |
| `docs/spec/api/api.md` :5408、:5416、:5520-5521、:8806 | approve 示例带 `second_doc_type`；快照/详情含类型与介绍信；40912 占用说明 | 示例去类型（历史快照字段保留说明）；介绍信标注历史只读；40912 标注「已退役，不再返回」 | 决策锁定 3 |
| `docs/spec/ui/ui.md` :815-820、:838-848 | 编辑资料要求类型 Picker + 学生证必传介绍信 | 删除类型/介绍信行，改为「第二证件照（可选）」+ 身份证正反面前置 | 决策锁定 1 |
| `docs/spec/ui/ui.md` :1723-1729、:1736 | §2.22.2 注册页类型与介绍信；§2.21.2 second_doc 复审选类型 | §2.22.2 改为无类型/无介绍信；§2.21.2 改为「只读历史类型 + approve 仅置认证态」 | 决策锁定 1/3 |
| `docs/spec/ui/ui.md` :990、:1849 | 审批快照含第二证件类型；差额档资格含学生教师 + 推荐信 | 快照类型标注历史只读；差额档资格改为实名 + 第二证件已审核 + 2 担保人 | 决策锁定 2/3 |
| `docs/cases/id-photos.md` seq 3/4 | `controls` 含「证件类型选择」，`rule` 要求类型随 session 落地 | 删除类型控件与规则条目，保留照片上传与审核 | 决策锁定 1 |
| `docs/cases/user-management.md` :35、:85 | 「类型未定：待审核（用户可自报，审核员可修正）」+ 介绍信展示理由 | 改为历史只读（有值才展示），删除「用户可自报」 | 决策锁定 3 |
| `docs/topics/wechat/wechat-payscore-deposit-waiver.md` :135 | `deposit_waiver.go` 判定写「实名 + 学生/教师 + 信用分 + 担保人 + 推荐信」 | 去掉学生/教师与推荐信 | 决策锁定 2/5 |

## 翻转的既有断言（语义变更清单）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| `backend/handlers/intro_letter_2057_test.go:54-68` | `student` 无介绍信 → `40902` + `no_intro_letter` | 20000，且 `id_photo_other_type`/`intro_letter_url` 均 NULL | 决策锁定 1/5 |
| `backend/handlers/intro_letter_2057_test.go:70-88` | `student` + 介绍信 → 落 `id_photo_other_type=student` | 20000 但两列均 NULL（不写入） | 决策锁定 1 |
| `backend/handlers/intro_letter_2057_test.go:90-110` | `teacher` 传入介绍信被忽略/清空 | 任意值都被忽略；两列 NULL | 决策锁定 1 |
| `backend/handlers/intro_letter_2057_test.go:112-145` | 审核 `student` 缺介绍信 → `40912`；带介绍信 → 写类型 | approve 不再需要类型/介绍信，`verified=true` 且类型仍 NULL | 决策锁定 3 |
| `backend/handlers/intro_letter_2057_test.go:147-179` | `GET /api/users/me` 回显类型（本轮保留） | 保留（历史只读展示），file 保留该用例 | 决策锁定 3（historical_baseline 只读） |
| `backend/handlers/deposit_waiver_1867_test.go:116-123` | `work`/`nil` 类型 → `identity_not_student_or_teacher` | `work`/`nil` + 已认证 → 合格 | 决策锁定 2 |
| `backend/handlers/deposit_waiver_1867_test.go:165` | 端点 `reasons` 含 `identity_not_student_or_teacher` | `reasons` 不含该值 | 决策锁定 2 |
| `backend/handlers/face_second_doc_1924_test.go:57-79` | approve 必带 `second_doc_type` 且写类型 | approve 无需类型、不写类型（`verified=true`） | 决策锁定 3 |
| `backend/handlers/face_second_doc_1924_test.go:81-88` | 缺 `second_doc_type` → 40002 含 `second_doc_type` | 缺类型仍 20000 | 决策锁定 3 |
| `backend/handlers/user_staff_type_2435_test.go:17-53` | `PUT /api/users/me` 写类型、非法枚举 40002、已认证改类型 40903 | 全部接受并忽略（20000，列不变） | 决策锁定 1 |
| `backend/handlers/user_management_2435_test.go:19-62` | `?second_doc_type=unset` 只返回「有照片无类型」 | 参数无效果（返回全部匹配搜索/人员类型的行） | 决策锁定 6 |
| `backend/handlers/registration_session_test.go:631-683` | 注册完成写入用户自报类型 | 注册完成两列 NULL | 决策锁定 1 |
| `frontend-mobile/scripts/page-smoke/second-doc-type-fallback-2435.test.jsx`（整体删除） | 四态类型渲染 + PUT 带类型 | 能力已退役；新语义由 `second-doc-retired-3162.test.jsx` 承担 | 决策锁定 1 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|------|------|----------|
| 上传/审核/资料/下单路由 | `backend/main.go:256`、`:435`、`:550`、`:799`、`:811`、`:844-845`、`:859`、`:876` | 端点均存在；本单不新增端点、不改方法（`scripts/api-endpoint-check.sh --check` 可复现） |
| 列定义（保留、不迁移） | `backend/models/models.go:41-42`；`backend/database/db.go:442` 工件断言 | `id_photo_other_type` / `intro_letter_url` 列保留；**不写迁移**、不改 `defaultMigrationArtifacts` |
| 上传契约 | `backend/handlers/user_onboarding.go:129-250`；`registration_session.go:125-160,520-598` | 两处 `no_intro_letter` + 5 处类型/介绍信写入点已逐行定位 |
| 审核契约 | `backend/handlers/face_review.go:295-352,120-140,500-585` | approve 侧 3 处改动；队列/历史读取保持不变 |
| 免押资格 | `backend/handlers/deposit_waiver.go:44-120`；`user_rental.go:300-330,1860-1900` | 资格条件与文案位置；reduced 档另需 2 担保人（保持不变） |
| 推荐信活代码 | `user_rental.go:417,621,796,1034,1251,1311`；`frontend-mobile/src/pages-weapp/Checkout.jsx`（两处组件）；`utils/depositWaiver.js:65-114` | 死代码位置与「仍是硬前置」的位置分开记录 |
| 用户自助资料 | `backend/handlers/user_staff.go:2055,2166-2205,2305-2307` | 单一路径（`PUT /api/users/me`），无第二写入点 |
| 运营筛选 | `backend/handlers/user_management.go:60-63`；`frontend-pc/src/pages/System/UserManagement.jsx:443-452` | 前后端各一处；详情只读展示保留 |
| 前端渲染基线 | `frontend-mobile/vitest.config.js`（jsdom + `@testing-library/react`）、`scripts/page-smoke/harness.jsx` | 三处入口可 `render(`；weapp 独有页在 jsdom 下用同一 harness 已验证（`second-doc-type-fallback-2435`） |
| PC 渲染基线 | `scripts/verify-2404.mjs`（esbuild + `~/.cache/ms-playwright/chromium-1248`） | 本机 Chromium 可用；`frontend-pc` 无 vitest/jsdom，故 PC 走 esbuild + `--dump-dom` |
| 文档权威 | `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/cases/user-management.md`、`docs/topics/wechat/wechat-payscore-deposit-waiver.md` | 旧口径行号见 `## Core Update` |

**差异核对与损坏输入拒绝**

- 类型/介绍信列**只减不写**：任何入口收到 `second_doc_type` / `intro_letter_url` / `id_photo_other_type` 都必须「接受并忽略」，**不得** 400/409，否则已发布旧版小程序注册会被打断。
- 替换第二证件只重置 `id_photo_other_verified=false`，`id_photo_other_type` / `intro_letter_url` **原样保留**（历史只读，R6）；删除（`DELETE /api/user/id-photo`）路径的既有清空语义不变（本单不改，证件失效归 `#3161`）。不得只改类型而不重置认证态。
- `side=other` 的身份证正反面前置（`40902 no_id_photo`）**不得**被删除；R1/R2 的负例专门防止「顺手放宽」。
- 审核 approve 的 `verified=true` 与类型写入必须解耦；只置认证态、绝不回填类型（历史值只能由历史数据提供）。
- 订单内部差额路径删除推荐信前置后，2 位担保人校验**不得**同时被删（负例：无担保人仍 `40002`）。
- 证据产物只写 `docs/evidence/3162/`；`tmp/` 仅作运行期中转，不作证据。

**Tool preflight（盲区）**

- 盲区 1：`plan-lint` 只校验 token 文本，不校验业务语义；每条期望必须由 Go / render 用例承担。
- 盲区 2：`go test ./handlers` 需要环境提供的测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB`）；库不可达时直接非 0，禁 skip。
- 盲区 3：`frontend-pc` 无 vitest/jsdom，PC 只能用 esbuild + Chromium；Chromium 缺失时必须 FAIL（不得 SKIP 充 PASS）。
- 盲区 4：weapp 真机不可在 CI 渲染；R5 用共享 `.jsx` 的 jsdom 渲染覆盖控件可见性，真机观感由 `waitForConfirm` 跟进项承担（不写成「已验证」）。
- 盲区 5：`scripts/select-checks.sh` 报 `WARN:CHECK_UNKNOWN_TAG status:todo`，已记入头部；未选中模块按 `SKIP:CHECK_NOT_SELECTED` 处理。
- 盲区 6：合同 token 只接受整数；字符串期望（如「学生证」文案）由 runner 断言字面量后压缩为 `*_OK=1`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 上传契约退役（`POST /api/user/id-photo`）：不再要求类型/介绍信、不再写入、正反面前置保留 | `backend/handlers/user_onboarding.go`、`backend/handlers/second_doc_retire_3162_test.go` | `bash scripts/verify-3162.sh r1` | 修后 + 测试库；fixture：正反面已上传用户 / 未上传正反面用户 | Backend | 无类型上传 20000 且两列 NULL；`second_doc_type=student` 无介绍信 20000 且响应不含 `no_intro_letter`；非法枚举也被接受；正反面缺失仍 40902；替换第二证件后历史类型原样保留（仍可读） | R1（`docs/evidence/3162/R1-upload-contract.txt`） |
| R2 注册会话与注册完成不写类型/介绍信（`POST /api/auth/registration-sessions`、`POST /api/auth/registration-sessions/:id/id-photo`） | `backend/handlers/registration_session.go`、`backend/handlers/registration_helpers.go`、`backend/handlers/second_doc_retire_3162_test.go` | `bash scripts/verify-3162.sh r2` | 修后 + 测试库；fixture：新建会话 → 上传 other/intro → 回调完成注册 | Backend | 建会话带 `id_photo_other_type` 不报错且 form_data 类型为空；`side=other` 无类型 20000；`student` 无介绍信 20000；`side=intro` 仍 20000 但不落 `intro_letter_url`；注册完成用户两列 NULL、照片键写入 | R2（`docs/evidence/3162/R2-registration.txt`） |
| R3 审核端 approve 只置认证态、类型为历史只读（`POST /api/admin/face-review/:batchId`） | `backend/handlers/face_review.go`、`backend/handlers/second_doc_retire_3162_test.go` | `bash scripts/verify-3162.sh r3` | 修后 + 测试库；fixture：预置历史 `id_photo_other_type=student` 的两类批次（历史行 / 无类型行） | Backend | 无 `second_doc_type` 的 approve 20000、`verified=true`、类型不变；历史行类型仍可读；无 40912；注册批次行为不变 | R3（`docs/evidence/3162/R3-review.txt`） |
| R4 免押资格去掉「学生/教师」维度（`GET /api/user/deposit-waiver/eligibility`） | `backend/handlers/deposit_waiver.go`、`frontend-mobile/src/utils/depositWaiver.js`、`backend/handlers/second_doc_retire_3162_test.go` | `bash scripts/verify-3162.sh r4` | 修后 + 测试库；fixture：`work` / `nil` 类型 + 已认证 + 信用分 700；未实名 / 未认证第二证件 | Backend | `work`/`nil` 类型合格；`reasons` 不再含 `identity_not_student_or_teacher`；未实名或第二证件未认证仍不合格；端点 20000；文案不含「学生/教师」 | R4（`docs/evidence/3162/R4-deposit-waiver.txt`） |
| R5 三处入口无类型/介绍信控件、PUT 不带类型（真 `render(` 渲染） | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx` | `bash scripts/verify-3162.sh r5` | 修后 + `frontend-mobile` 依赖已装（Node 22） | H5 + weapp 共享 .jsx（jsdom `@testing-library` 渲染） | 三处入口渲染无类型选择控件、无介绍信上传控件、无「第二证件类型」文案、无渲染异常；`PUT /api/users/me` 请求体不含 `id_photo_other_type`；保留「请先上传身份证正反面」提示 | R5（`docs/evidence/3162/R5-mobile-render.txt`） |
| R6 PC 审核弹窗只读历史类型 + 用户管理去掉类型筛选（真实 DOM） | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/pages/System/UserManagement.jsx`、`scripts/verify-3162-pc.mjs` | `bash scripts/verify-3162.sh r6` | 修后 + Chromium 可用 | PC（浏览器 DOM） | 审核弹窗无类型 Select、无介绍信门禁告警，有历史值时渲染「历史第二证件类型：学生证」；approve payload 不含 `second_doc_type`；用户管理无「类型未定」筛选项 | R6（`docs/evidence/3162/R6-pc-dom.txt`） |
| R7 推荐信退役（下单不再要求/落库；前端死代码与模板删除） | `backend/handlers/user_rental.go`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/depositWaiver.js`、`frontend-mobile/src/components/IntroLetterUploader.jsx`、`frontend-mobile/public/deposit-waiver-recommendation-template.pdf`、`backend/handlers/second_doc_retire_3162_test.go` | `bash scripts/verify-3162.sh r7` | 修后 + 测试库 | Backend + H5/weapp 源码 | 内部差额档无推荐信仍下单 20000 且 `recommendation_letter` 为空；旧客户端传推荐信也被忽略；缺 2 位担保人仍 40002；`IntroLetterUploader.jsx` 与模板 PDF 不存在；`downloadLetterTemplate`/`uploadLetterPhoto` 引用 0 处；Checkout 无 letter 死 state | R7（`docs/evidence/3162/R7-letter-retire.txt`） |
| R8 文档与词典口径同步 | `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/cases/user-management.md`、`docs/topics/wechat/wechat-payscore-deposit-waiver.md`、`frontend-mobile/src/i18n/locales/zh-CN.json` | `bash scripts/verify-3162.sh r8` | 修后 | 文档/词典 | 六份文档均写入退役口径；旧串「`no_intro_letter` 必须上传介绍信」「学生/教师身份认证」「推荐信」为硬前置的表述 0 处；`zh-CN.json` 无残留类型文案键 | R8（`docs/evidence/3162/R8-docs-i18n.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 用户 A：正反面已上传、`id_photo_other_type='student'`（历史值）、`intro_letter_url='old/key'`；提交 `side=other` + 文件（无类型字段）/ 带 `second_doc_type=student` 无介绍信 / 带 `second_doc_type=bogus`；用户 B：正反面缺失 | `UploadIDPhoto`（`POST /api/user/id-photo`） | `docs/evidence/3162/R1-upload-contract.txt`（逐行 `NAME=VALUE`） |
| R2 | 新建会话（含 `id_photo_other_type=student`）→ `side=other`（无类型）/ `side=intro` → 支付回调完成注册（复用 `registration_session_test` 的回调夹具） | `CreateRegistrationSession` + `UploadSessionIDPhoto` + `completeRegistrationFromSession` | `docs/evidence/3162/R2-registration.txt` |
| R3 | 批次 a：`kind=second_doc` 用户已有第二证件、历史类型 `student`；批次 b：同 kind 无历史类型；approve body `{action:"approve"}`（无 `second_doc_type`）；注册批次 c 对照 | `Review`（`POST /api/admin/face-review/:batchId`） | `docs/evidence/3162/R3-review.txt` |
| R4 | 用户组合：`{face_verified:true, type:'work', verified:true, credit:700}`、`{type:nil, verified:true, credit:700}`、`{face_verified:false,...}`、`{verified:false,...}` | `EvaluateDepositWaiverEligibility` + `GET /api/user/deposit-waiver/eligibility` | `docs/evidence/3162/R4-deposit-waiver.txt` |
| R5 | `users/me` 响应三态：有第二证件+历史类型 / 有照片无类型 / 无第二证件；`Register` 与 `ProfileComplete` 用最小 props 渲染 | vitest + jsdom + `@testing-library/react`（`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`） | `docs/evidence/3162/R5-mobile-render.txt` |
| R6 | esbuild 打包 `ApproveModal`（传入 `kind=second_doc` + `id_photo_other_type=student` 与无类型两条记录）与 `UserManagement` 列表头；Chromium `--dump-dom` | `scripts/verify-3162-pc.mjs`（真实组件 DOM） | `docs/evidence/3162/R6-pc-dom.txt` |
| R7 | 内部信用路径：合格用户 + 2 位担保人 + `deposit_tier=reduced` + 无 `recommendation_letter`；再跑带 `recommendation_letter` 的旧客户端请求；负例：0 担保人 | `CreateOrder`（`POST /api/user/orders`） | `docs/evidence/3162/R7-letter-retire.txt` |
| R8 | 六份文档现行文本 + `zh-CN.json` 键集合 | `grep -n` 契约断言（`scripts/verify-3162.sh r8`） | `docs/evidence/3162/R8-docs-i18n.txt` |

### Assertions

- headers：每个产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- row count：R1=9 个整数 token；R2=9；R3=6；R4=7；R5=10；R6=6；R7=8；R8=8（逐行 `NAME=VALUE`，值取合同「期望值」列）。
- ID set：`UPLOAD_NO_TYPE_CODE`、`UPLOAD_NO_TYPE_DB_NULL`、`UPLOAD_STUDENT_NO_LETTER_CODE`、`UPLOAD_NO_INTRO_REASON`、`UPLOAD_BAD_TYPE_CODE`、`UPLOAD_LETTER_NOT_STORED`、`UPLOAD_FRONT_BACK_MISSING`、`UPLOAD_FRONT_BACK_OK`、`UPLOAD_HISTORY_TYPE_PRESERVED`；`SESSION_CREATE_IGNORES_TYPE`、`SESSION_OTHER_NO_TYPE_CODE`、`SESSION_STUDENT_NO_LETTER_CODE`、`SESSION_FORM_TYPE_EMPTY`、`SESSION_FORM_LETTER_EMPTY`、`SESSION_INTRO_SIDE_CODE`、`SESSION_INTRO_NOT_PERSISTED`、`REGISTER_DONE_TYPE_NULL`、`REGISTER_DONE_LETTER_NULL`；`REVIEW_APPROVE_NO_TYPE_CODE`、`REVIEW_VERIFIED_SET`、`REVIEW_TYPE_STAYS_NULL`、`REVIEW_LEGACY_TYPE_READ`、`REVIEW_NO_40912`、`REVIEW_REGISTRATION_UNCHANGED`；`WAIVER_WORK_TYPE_ELIGIBLE`、`WAIVER_NIL_TYPE_ELIGIBLE`、`WAIVER_STUDENT_REASON_COUNT`、`WAIVER_FACE_REQUIRED`、`WAIVER_SECOND_DOC_REQUIRED`、`WAIVER_ENDPOINT_CODE`、`WAIVER_MSG_NO_STUDENT_TEACHER`；`UI_EDIT_TYPE_CONTROL`、`UI_EDIT_INTRO_CONTROL`、`UI_EDIT_TYPE_TEXT`、`UI_EDIT_PUT_TYPE_FIELD`、`UI_EDIT_FRONTBACK_HINT`、`UI_REGISTER_TYPE_CONTROL`、`UI_REGISTER_INTRO_CONTROL`、`UI_PROFILE_TYPE_CONTROL`、`UI_PROFILE_INTRO_CONTROL`、`UI_RENDER_FATAL`；`PC_REVIEW_TYPE_SELECT`、`PC_REVIEW_HISTORY_TYPE_TEXT`、`PC_REVIEW_PAYLOAD_TYPE_FIELD`、`PC_REVIEW_INTRO_GATE`、`PC_USERS_FILTER_OPTION`、`PC_RENDER_FATAL`；`ORDER_REDUCED_NO_LETTER_CODE`、`ORDER_LETTER_NOT_STORED`、`ORDER_LETTER_FIELD_IGNORED`、`ORDER_GUARANTORS_REQUIRED`、`FE_INTRO_COMPONENT_ABSENT`、`FE_LETTER_EXPORT_HITS`、`FE_LETTER_DEAD_STATE`、`PDF_TEMPLATE_ABSENT`；`DOC_FEATURES_RETIRED`、`DOC_API_RETIRED`、`DOC_UI_RETIRED`、`DOC_CASES_IDPHOTOS`、`DOC_CASES_USERMGMT`、`DOC_PAYSCORE_ROW`、`DOC_OLD_HARD_REQUIREMENT`、`I18N_OBSOLETE_KEY`。
- language：`.go`/`.jsx` 注释与常量英文；用户可见文案中文（与既有页面一致）。
- derived values：`UPLOAD_NO_INTRO_REASON = 响应体出现 "no_intro_letter" 的次数`；`UI_EDIT_TYPE_CONTROL = 第二证件区 select/Picker 元素数`；`FE_LETTER_EXPORT_HITS = grep -c "downloadLetterTemplate\|uploadLetterPhoto" frontend-mobile/src 的命中数`；`PC_USERS_FILTER_OPTION = 「类型未定」筛选项出现次数`；`DOC_OLD_HARD_REQUIREMENT = 旧硬前置表述命中数`。
- provenance：`# commit=` 取本单 `fix(issue-3162)` 提交；`dirty=false`（未跟踪的 evidence 产物不计）。
- negative（必须出现的「不该发生」证据）：
  - `UPLOAD_NO_INTRO_REASON=0`——任何上传响应都不得再出现 `no_intro_letter`；
  - `UPLOAD_NO_TYPE_DB_NULL=1`、`UPLOAD_LETTER_NOT_STORED=1`、`UPLOAD_HISTORY_TYPE_PRESERVED=1`——不得因旧客户端传参而回填类型/介绍信，也不得清掉历史值；
  - `UPLOAD_FRONT_BACK_MISSING=40902`、`UPLOAD_FRONT_BACK_OK=1`——前置校验未被顺手放宽；
  - `SESSION_INTRO_NOT_PERSISTED=1`——`side=intro` 不得再写 `intro_letter_url`；
  - `REVIEW_NO_40912=0`、`REVIEW_TYPE_STAYS_NULL=1`、`REVIEW_LEGACY_TYPE_READ=1`——40912 不再出现、类型不回填、历史值仍可读（historical_baseline 只读）；
  - `WAIVER_STUDENT_REASON_COUNT=0`、`WAIVER_FACE_REQUIRED=1`、`WAIVER_SECOND_DOC_REQUIRED=1`——旧维度删除但实名/第二证件条件不得丢失；
  - `UI_EDIT_TYPE_CONTROL=0`、`UI_EDIT_INTRO_CONTROL=0`、`UI_EDIT_PUT_TYPE_FIELD=0`、`UI_RENDER_FATAL=0`——控件与请求字段都不再出现且渲染不崩；
  - `PC_REVIEW_TYPE_SELECT=0`、`PC_REVIEW_PAYLOAD_TYPE_FIELD=0`、`PC_REVIEW_INTRO_GATE=0`、`PC_USERS_FILTER_OPTION=0`——PC 侧门禁与筛选不得回归；
  - `ORDER_GUARANTORS_REQUIRED=40002`——删推荐信前置不得连带放宽担保人校验；
  - `FE_LETTER_EXPORT_HITS=0`、`FE_LETTER_DEAD_STATE=0`、`PDF_TEMPLATE_ABSENT=1`、`FE_INTRO_COMPONENT_ABSENT=1`——残留代码/模板不得保留；
  - `DOC_OLD_HARD_REQUIREMENT=0`、`I18N_OBSOLETE_KEY=0`——文档与词典不得残留旧硬口径。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3162.sh r1` | `docs/evidence/3162/R1-upload-contract.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `UPLOAD_NO_TYPE_CODE=20000`、`UPLOAD_NO_TYPE_DB_NULL=1`、`UPLOAD_STUDENT_NO_LETTER_CODE=20000`、`UPLOAD_NO_INTRO_REASON=0`、`UPLOAD_BAD_TYPE_CODE=20000`、`UPLOAD_LETTER_NOT_STORED=1`、`UPLOAD_FRONT_BACK_MISSING=40902`、`UPLOAD_FRONT_BACK_OK=1`、`UPLOAD_HISTORY_TYPE_PRESERVED=1` | 恢复「student 缺介绍信 → 40902」：`UPLOAD_NO_INTRO_REASON` 变 1 → 本行 FAIL；连带放宽正反面前置：`UPLOAD_FRONT_BACK_MISSING` 取 20000 而非 40902 → 本行 FAIL | dev |
| R2 | `bash scripts/verify-3162.sh r2` | `docs/evidence/3162/R2-registration.txt` | exit 0 + token 值相等 | `SESSION_CREATE_IGNORES_TYPE=20000`、`SESSION_OTHER_NO_TYPE_CODE=20000`、`SESSION_STUDENT_NO_LETTER_CODE=20000`、`SESSION_FORM_TYPE_EMPTY=1`、`SESSION_FORM_LETTER_EMPTY=1`、`SESSION_INTRO_SIDE_CODE=20000`、`SESSION_INTRO_NOT_PERSISTED=1`、`REGISTER_DONE_TYPE_NULL=1`、`REGISTER_DONE_LETTER_NULL=1` | 注册完成仍写自报类型：`REGISTER_DONE_TYPE_NULL` 变 0 → 本行 FAIL；`side=intro` 仍落键：`SESSION_INTRO_NOT_PERSISTED` 变 0 → 本行 FAIL | dev |
| R3 | `bash scripts/verify-3162.sh r3` | `docs/evidence/3162/R3-review.txt` | exit 0 + token 值相等 | `REVIEW_APPROVE_NO_TYPE_CODE=20000`、`REVIEW_VERIFIED_SET=1`、`REVIEW_TYPE_STAYS_NULL=1`、`REVIEW_LEGACY_TYPE_READ=1`、`REVIEW_NO_40912=0`、`REVIEW_REGISTRATION_UNCHANGED=1` | 恢复必填类型校验：无类型 approve 返回 40002 而非 20000 → 本行 FAIL；approve 回填类型：`REVIEW_TYPE_STAYS_NULL` 变 0 → 本行 FAIL | dev |
| R4 | `bash scripts/verify-3162.sh r4` | `docs/evidence/3162/R4-deposit-waiver.txt` | exit 0 + token 值相等 | `WAIVER_WORK_TYPE_ELIGIBLE=1`、`WAIVER_NIL_TYPE_ELIGIBLE=1`、`WAIVER_STUDENT_REASON_COUNT=0`、`WAIVER_FACE_REQUIRED=1`、`WAIVER_SECOND_DOC_REQUIRED=1`、`WAIVER_ENDPOINT_CODE=20000`、`WAIVER_MSG_NO_STUDENT_TEACHER=1` | 保留 `identity_not_student_or_teacher`：`WAIVER_STUDENT_REASON_COUNT` 变 1、`WAIVER_WORK_TYPE_ELIGIBLE` 变 0 → 本行 FAIL；顺手删掉实名/第二证件条件：对应 token 变 0 → 本行 FAIL | dev |
| R5 | `bash scripts/verify-3162.sh r5` | `docs/evidence/3162/R5-mobile-render.txt` | exit 0 + token 值相等（`vitest run` 的 `render(` 断言） | `UI_EDIT_TYPE_CONTROL=0`、`UI_EDIT_INTRO_CONTROL=0`、`UI_EDIT_TYPE_TEXT=0`、`UI_EDIT_PUT_TYPE_FIELD=0`、`UI_EDIT_FRONTBACK_HINT=1`、`UI_REGISTER_TYPE_CONTROL=0`、`UI_REGISTER_INTRO_CONTROL=0`、`UI_PROFILE_TYPE_CONTROL=0`、`UI_PROFILE_INTRO_CONTROL=0`、`UI_RENDER_FATAL=0` | 只删文案不删控件：`UI_EDIT_TYPE_CONTROL` 变 1 → 本行 FAIL；PUT 仍带类型：`UI_EDIT_PUT_TYPE_FIELD` 变 1 → 本行 FAIL | dev |
| R6 | `bash scripts/verify-3162.sh r6` | `docs/evidence/3162/R6-pc-dom.txt` | exit 0 + token 值相等（Chromium `--dump-dom`） | `PC_REVIEW_TYPE_SELECT=0`、`PC_REVIEW_HISTORY_TYPE_TEXT=1`、`PC_REVIEW_PAYLOAD_TYPE_FIELD=0`、`PC_REVIEW_INTRO_GATE=0`、`PC_USERS_FILTER_OPTION=0`、`PC_RENDER_FATAL=0` | 恢复类型 Select：`PC_REVIEW_TYPE_SELECT` 变 1 → 本行 FAIL；恢复「类型未定」筛选：`PC_USERS_FILTER_OPTION` 变 1 → 本行 FAIL | dev |
| R7 | `bash scripts/verify-3162.sh r7` | `docs/evidence/3162/R7-letter-retire.txt` | exit 0 + token 值相等 | `ORDER_REDUCED_NO_LETTER_CODE=20000`、`ORDER_LETTER_NOT_STORED=1`、`ORDER_LETTER_FIELD_IGNORED=20000`、`ORDER_GUARANTORS_REQUIRED=40002`、`FE_INTRO_COMPONENT_ABSENT=1`、`FE_LETTER_EXPORT_HITS=0`、`FE_LETTER_DEAD_STATE=0`、`PDF_TEMPLATE_ABSENT=1` | 保留推荐信前置：无推荐信下单返回 40002 → `ORDER_REDUCED_NO_LETTER_CODE` 变 40002 → 本行 FAIL；连带删除担保人校验：`ORDER_GUARANTORS_REQUIRED` 变 20000 → 本行 FAIL | dev |
| R8 | `bash scripts/verify-3162.sh r8` | `docs/evidence/3162/R8-docs-i18n.txt` | exit 0 + token 值相等 | `DOC_FEATURES_RETIRED=1`、`DOC_API_RETIRED=1`、`DOC_UI_RETIRED=1`、`DOC_CASES_IDPHOTOS=1`、`DOC_CASES_USERMGMT=1`、`DOC_PAYSCORE_ROW=1`、`DOC_OLD_HARD_REQUIREMENT=0`、`I18N_OBSOLETE_KEY=0` | 只改代码不改文档：任一 `DOC_*_RETIRED` 变 0 → 本行 FAIL；文档残留「学生证需介绍信」硬口径：`DOC_OLD_HARD_REQUIREMENT` 变 1 → 本行 FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | Go handler 集成用例（真实 gin 路由 + 测试库），含前后置与非法输入负例 |
| R2 | render | Go 集成用例（会话创建 → 会话上传 → 回调完成），含 form_data 落库断言 |
| R3 | render | Go 集成用例（approve 三态：历史类型行 / 无类型行 / 注册批次） |
| R4 | render | Go 单测 + 端点集成用例（资格矩阵） |
| R5 | render | vitest + jsdom + `@testing-library/react` 真 `render(` 三处入口 |
| R6 | render | esbuild 打包真实组件 + Chromium `--dump-dom` 断言 DOM |
| R7 | render | Go 集成用例（下单 reduced 档）+ 源码/文件存在性断言 |
| R8 | static | 文档契约与词典 grep 断言（无交互行为） |

## Artifact Provenance

- 产物清单（与 `### Evidence Contract` 一一对应，全部落在 `docs/evidence/3162/`）：
  - `docs/evidence/3162/R1-upload-contract.txt`
  - `docs/evidence/3162/R2-registration.txt`
  - `docs/evidence/3162/R3-review.txt`
  - `docs/evidence/3162/R4-deposit-waiver.txt`
  - `docs/evidence/3162/R5-mobile-render.txt`
  - `docs/evidence/3162/R6-pc-dom.txt`
  - `docs/evidence/3162/R7-letter-retire.txt`
  - `docs/evidence/3162/R8-docs-i18n.txt`
- 首行 provenance 由 `verify_lib_provenance 3162` 写入：`# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；`dirty=true` 的产物不得作为 PASS 依据（`verify_lib_finish` 判红）。
- 末行为 `RESULT: PASS` / `RESULT: FAIL`；token 与合同不一致必须 FAIL。
- `docs/evidence/3162/evidence.json` 的 `build` 字段 schema：evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 证据在 fix commit 之后生成；禁止改 `evidence.json` 的 `build`/`commit` 冒充新证据。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 类型退役语义 | Owner（2026-12-07 决策 1） | `id_photo_other_type` 不再由任何入口写入；**列与历史值保留**；提交/替换第二证件**不写**该列（历史值保留）；删除路径既有清空语义不变；所有入参接受并忽略 | 已锁定（historical_baseline 为历史数据只读；target_semantics 为「无类型」） |
| D2 介绍信退役 | Owner（决策 1）+ Architect | 上传 40902`no_intro_letter`、审核 40912、`IntroLetterUploader`、`side=intro` 落键全部删除；`side=intro` 旧客户端上传仍返回 20000 但不落键 | 已锁定 |
| D3 旧客户端兼容 | Architect | 旧版小程序仍会发 `second_doc_type` / `intro_letter_url` / `id_photo_other_type` / `recommendation_letter`：一律接受并忽略，**不得** 4xx | 已锁定（破坏旧版注册属红线） |
| D4 免押资格 | Owner（决策 2） | 去掉学生/教师维度：`face_verified` + `id_photo_other_verified`；reason 集合删除 `identity_not_student_or_teacher`；**信用分维度不在本单**（由 `#3161` 负责，见 Out of Scope） | 已锁定 |
| D5 审核端只读 | Owner（决策 3） | `kind=second_doc` approve 只写 `id_photo_other_verified=true`；类型/介绍信在队列、详情、历史中**只读**保留 | 已锁定 |
| D6 运营筛选退役 | Architect | 删除 `?second_doc_type=unset`（前端控件 + 后端分支）；参数被忽略，列表按其它条件返回 | 已锁定（类型退役后该口径无意义） |
| D7 推荐信退役 | Owner（决策 5） | 前端死代码 + 模板 PDF 删除；下单内部差额路径删除推荐信前置；`orders.recommendation_letter` 列与历史订单展示保留 | 已锁定（target_semantics；历史订单为 historical_baseline 只读） |
| D8 不写迁移、不动表结构 | Owner（决策 4） | 不新增 migration、不改 `defaultMigrationArtifacts`、不回填历史数据 | 已锁定 |
| D9 与同批 Issue 的文件边界 | Architect | 本单不修改：信用分判定（`#3161`）、档位门禁矩阵 / 证件失效逻辑（`#3161`）、`IdPhotoUploader` 上传错误解析与删除确认（`#3160`）；重叠文件的改动限于本单列出的 hunk | 若发现必须改对方范围 → `root_cause: plan_gap` 走 escalation，不自行扩张 |
| D10 i18n | Architect | 只删除因本单退役而无引用的键，不新增键、不改其它键 | 已锁定 |
| D11 语义权威标记 | Architect | 本单矩阵中「历史只读」= `historical_baseline`；「不再区分类型」= `target_semantics` | 已锁定 |
| D12 证据形态 | Architect | Go 用例走真实 gin 路由 + 测试库；H5/weapp 用 jsdom `render(`；PC 用 esbuild + Chromium `--dump-dom`；禁止 `grep` 源码代替渲染（除 R8 static 行） | 已锁定 |

## Out of Scope

- 信用分维度退役、零押/差额档门禁矩阵（含「0 押需第二证件已审核」）、证件变更作废实名/免押资格、系统消息模板：由 `#3161` 负责，本单排除；本单只保证「不再要求学生/教师」与「推荐信不再作为前置」。
- 上传错误可见性、删除二次确认、`/users/me` 失败态：由 `#3160` 负责，本单排除；本单只保留 `gateSecondDoc` 的正反面前置语义。
- 表结构与数据迁移（列删除/回填/清洗）、`bindmsg.go` 里的历史字段文案：排除，列与历史值原样保留。
- 审核端「删除第二证件自动 rejected」等既有批次流转：不改。
- 历史订单推荐信附件展示（H5/weapp `OrderDetail`、PC `OrderPayment`）：不改。
- `docs/ops/i18n-inventory.md` 属生成型巡检快照（由脚本产出），本单不手改。
- 真机（微信体验版）观感复核：不在本单证据内，落 `waitForConfirm` 跟进项（R5/R6 只证明 DOM 层控件可见可点）。

## 与同批 Issue 的文件级协调（无硬依赖，本单不 HOLD）

| 文件 | 本单改动 | `#3160` / `#3161` 的改动 | 协调规则 |
|------|----------|--------------------------|----------|
| `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | 删类型 Picker / 介绍信 / 类型展示段，`gateSecondDoc` 仅保留正反面前置 | `#3160` R2 在同函数加正反面前置 | 两者语义一致；后合并方保留「正反面前置」即可，不得恢复类型分支 |
| `backend/handlers/user_onboarding.go` | `side=other` 分支删类型/介绍信 | `#3161` 在 front/back 上传与删除路径置 `face_verified=false` | hunk 不重叠（front/back vs other）；合并时两边都保留 |
| `backend/handlers/deposit_waiver.go` | 删除学生/教师条件与文案 | `#3161` 信用分显式短路 | 只改各自 hunk；本单不触碰信用分判定 |
| `backend/handlers/user_rental.go` | 删推荐信前置 | `#3161` 档位门禁（zero/reduced 加第二证件校验） | 本单只改 `validateReducedDepositRequest` 的推荐信段 |
| `frontend-mobile/src/pages-weapp/Checkout.jsx` | 删推荐信死代码 + 死 `waiver` state | `#3161` 结算页按资格展示原因 | 本单只删死代码，不新增资格展示 |

### Workload

- Size: L
- Basis: 后端 8 个实现文件 + 2 个新增/6 个翻转测试 + 前端 7 个文件（含 1 删除）+ PC 2 个文件 + 6 份文档 + 1 个词典 + 3 个证据脚本；无迁移、无新端点；验收 8 行（Go 集成 5 行 / DOM 渲染 2 行 / 文档 1 行）。
- Confidence: medium（跨 H5+weapp+PC 三端渲染与既有断言翻转，合并窗口需与 `#3160`/`#3161` 对齐）。

### Files

- 实现（后端）：`backend/handlers/user_onboarding.go`、`backend/handlers/registration_session.go`、`backend/handlers/registration_helpers.go`、`backend/handlers/face_review.go`、`backend/handlers/deposit_waiver.go`、`backend/handlers/user_staff.go`、`backend/handlers/user_rental.go`、`backend/handlers/user_management.go`
- 实现（前端移动端）：`frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/depositWaiver.js`、`frontend-mobile/src/i18n/locales/zh-CN.json`
- 实现（前端 PC）：`frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/pages/System/UserManagement.jsx`
- 删除：`frontend-mobile/src/components/IntroLetterUploader.jsx`、`frontend-mobile/public/deposit-waiver-recommendation-template.pdf`、`frontend-mobile/scripts/page-smoke/second-doc-type-fallback-2435.test.jsx`
- 测试：`backend/handlers/second_doc_retire_3162_test.go`、`backend/handlers/intro_letter_2057_test.go`、`backend/handlers/deposit_waiver_1867_test.go`、`backend/handlers/face_second_doc_1924_test.go`、`backend/handlers/user_staff_type_2435_test.go`、`backend/handlers/user_management_2435_test.go`、`backend/handlers/registration_session_test.go`、`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`
- 证据脚本：`scripts/verify-3162.sh`、`scripts/verify-3162-pc.mjs`
- 文档：`docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/cases/user-management.md`、`docs/topics/wechat/wechat-payscore-deposit-waiver.md`
- 证据产物：`docs/evidence/3162/plan.md`、`docs/evidence/3162/R1-upload-contract.txt`、`docs/evidence/3162/R2-registration.txt`、`docs/evidence/3162/R3-review.txt`、`docs/evidence/3162/R4-deposit-waiver.txt`、`docs/evidence/3162/R5-mobile-render.txt`、`docs/evidence/3162/R6-pc-dom.txt`、`docs/evidence/3162/R7-letter-retire.txt`、`docs/evidence/3162/R8-docs-i18n.txt`、`docs/evidence/3162/evidence.json`、`docs/evidence/3162/pre-ready-3162.json`

*Model: DeepSeek V4.1 Flash 1017*

