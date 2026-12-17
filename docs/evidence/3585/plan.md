## Accepted Plan (Rev 1)

Issue: #3585 — 【bug】顾客申请差额押金，上传担保人身份证时，被关联成顾客身份证信息更新，顾客实名状态变成审核中了。
Checks-Index: v1
Tags: bug, code:js, ui, doc

> **Analyze 上下文（light 节点只读；未运行 go/npm/make/pre-ready，未创建 worktree）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui,doc" --files "frontend-mobile/src/pages/Checkout.jsx,frontend-mobile/src/pages-weapp/Checkout.jsx,frontend-mobile/scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx,frontend-mobile/scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx,scripts/verify-3585.sh,docs/spec/ui/ui.md,docs/spec/features.md,docs/cases/lease.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> - `WARN:CHECK_CAP dropped=core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,multi-node-collaboration.md`：未选中模块按「不打开未选中模块」执行内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED`（见 Out of Scope 末行）。
> - 本轮只读：`gh` / `git` / `rg` / `sed` / `bash scripts/api-endpoint-check.sh --extract`；未运行任何 `go` / `npm` / `make` / `pre-ready`，未修改业务代码。

---

### 0. 目标（一句话）

修复确认订单页「差额押金」担保人新增表单中，担保人身份证正面/反面照片被上传到当前顾客本人证件端点（`POST /api/user/id-photo`）的问题：担保人三张照片（身份证正面/反面/担保合同）统一走通用上传 `POST /api/upload`，不再写入/删除顾客本人证件照，也不再触发顾客实名状态变化（审核中/失效）；H5 与 weapp 两端一致。

---

### 1. 现状核对（Analyze 只读扫描 `origin/develop` @ `134ef4483`）

| # | 事实 | 位置 / 命令 | 结论 |
|---|------|-------------|------|
| 1 | H5 确认订单页担保人三槽复用 `IdPhotoUploader`：正面 `side="front"`、反面 `side="back"` **均未传 `uploadPath`**；第三槽（#3520）已传 `uploadPath="/upload"` | `frontend-mobile/src/pages/Checkout.jsx:619,623,627` | 正面/反面实际请求 `POST /api/user/id-photo`（`side=front` / `side=back`），写入的是当前登录顾客本人证件 |
| 2 | weapp 确认订单页为独立副本，存在完全相同的三槽配置（正面/反面未传 `uploadPath`，担保合同已传） | `frontend-mobile/src/pages-weapp/Checkout.jsx:668,672,676` | weapp 同缺陷，必须同步修复（双端对称） |
| 3 | `IdPhotoUploader` 默认 `uploadPath=''` → 上传 URL `${base}/user/id-photo`，删除调用 `DELETE /api/user/id-photo`；`uploadPath` 非空时上传 `${base}${uploadPath}`，`handleRemove` 仅清本地状态、不 DELETE | `frontend-mobile/src/components/IdPhotoUploader.jsx:111-130,200-213,280-302` | 现有 `uploadPath="/upload"` 机制已满足需求，**无需改共享组件默认行为**；只要给担保人正面/反面也传 `uploadPath="/upload"` |
| 4 | `POST /api/user/id-photo`（`UploadIDPhoto`）会把上传照片写入 `users.id_photo_front/back`；主证件变更时在同一事务内调用 `invalidatePrimaryIdentity`（清 `face_verified`、作废 pending 人脸批次、写审计、通知）并调用 `requeueIdentityReview` 建 `kind=identity` pending 批次 | `backend/handlers/user_onboarding.go:224-250`；`backend/handlers/identity_lifecycle.go:57-105`；`backend/handlers/identity_requeue.go:22-77` | 上传担保人证件 → 覆盖顾客本人证件照 + 建 pending 批次；后续 `GET /api/users/me` 的 `id_verify_status` 经 `deriveIdVerifyStatusAndReason` 派生为 `pending_review`（即前端「审核中」） | 
| 5 | 前端「审核中」来源：`deriveIdVerifyStatusAndReason` 在有身份证正反面且存在最新 pending 人脸批次（排除 `second_doc`）时返回 `pending_review`；已认证用户替换主证件会先被 `invalidatePrimaryIdentity` 清 `face_verified=false` | `backend/handlers/face_verify_status.go:35-80` | 与 Issue 现象完全吻合；不是单独的状态字段被误写，而是证件写错端点导致的连锁状态变化 |
| 6 | 上传后 OCR 自动填充依赖 `url` 形如 `/uploads/media/<key>`，OCR 端点按 `uploads/media/<key>` 读文件；`POST /api/upload` 返回 `data.url=/uploads/media/<webp filename>`，现有 `onFrontPhotoChange` 的 `url.replace(/^\/uploads\/media\//,'')` 仍可工作 | `frontend-mobile/src/pages/Checkout.jsx:302-320`；`frontend-mobile/src/pages-weapp/Checkout.jsx:492-510`；`backend/handlers/guarantor.go:161-166`；`backend/handlers/api.go:1280-1300` | 切换正面到 `/api/upload` 后 OCR 链路保持可用，无需改 OCR 端点 |
| 7 | 保存担保人 `POST /api/user/guarantors` 接收 `id_photo_front/id_photo_back/other_cert_photo` 字符串 URL 并写入 `guarantors` 表，不触碰 `users` 表 | `backend/handlers/guarantor.go:59-116`；`backend/models/guarantor.go` | 后端无需改动；只需前端把三槽都上传到 `/api/upload` 并原样提交 URL |
| 8 | 端点注册表核对：`POST /api/upload`、`POST /api/user/id-photo`、`DELETE /api/user/id-photo`、`POST /api/user/idcard-ocr`、`POST /api/user/guarantors` 均存在 | `bash scripts/api-endpoint-check.sh --extract` 输出逐条命中 | 不新增端点/业务码/DB 迁移 |
| 9 | 既有 #3520 page-smoke 测试仅断言第三槽合同上传命中 `/api/upload` 且不命中 `/api/user/id-photo (side=other)`；mock 对 `/user/id-photo` 仍返回成功，未断言正/反面端点，因此绿灯未暴露本 bug | `frontend-mobile/scripts/page-smoke/guarantee-contract-h5-3520.test.jsx:86-94,130-141`；`frontend-mobile/scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx:57-64,118-123` | 需新增缺陷定向 render 测试（断言三槽全部命中 `/api/upload`、`/api/user/id-photo` 命中数为 0、删除不触发 `DELETE /api/user/id-photo`），并作为红绿证据 |
| 10 | `BatchCheckout` 无担保人证件上传槽（且当前仅 `full/zero`，不提交 reduced）；其它 `IdPhotoUploader` 调用点（Register / ProfileComplete / EditProfile）是顾客本人证件上传，必须保持默认 `/api/user/id-photo` 不变 | `rg -n "IdPhotoUploader" frontend-mobile/src`；`frontend-mobile/src/pages/Checkout.jsx:900-1120`；`frontend-mobile/src/pages-weapp/Checkout.jsx:860-1200` | 改动范围仅两处 `SingleCheckout` 担保人正/反面槽；不得改 `IdPhotoUploader` 默认行为或其它调用点 |
| 11 | 文档现状：`ui.md`/`features.md`/`lease.md` 只写明「担保合同照片走 `POST /api/upload`，不修改用户本人第二证件」，未覆盖担保人正/反面槽也必须走 `/api/upload`（不致修改顾客主证件/实名状态） | `docs/spec/ui/ui.md:4479`；`docs/spec/features.md:35`；`docs/cases/lease.md:1049` | 需补齐文档口径，防止后续回退；属既有口径澄清，不与 Issue 目标冲突 |

---

### 2. 口径设计（实现前锁定）

#### D1 担保人三槽统一走通用上传

- H5 `frontend-mobile/src/pages/Checkout.jsx` 与 weapp `frontend-mobile/src/pages-weapp/Checkout.jsx` 的担保人新增表单：
  - 正面槽：`<IdPhotoUploader side="front" uploadPath="/upload" onChange={onFrontPhotoChange} />`
  - 反面槽：`<IdPhotoUploader side="back" uploadPath="/upload" onChange={setGPhotoBack} />`
  - 第三槽保持：`<IdPhotoUploader side="other" uploadPath="/upload" label={t("担保合同")} onChange={setGPhotoOther} />`
- 三槽上传均命中 `POST /api/upload`；**不得**再命中 `POST /api/user/id-photo`（含任何 `side`）；删除（✕）走 `IdPhotoUploader` 既有 `uploadPath` 分支，仅清本地状态并 `onChange('')`，**不得**发出 `DELETE /api/user/id-photo`。
- `IdPhotoUploader` 保持现状实现（`uploadPath` 已是现成能力），默认 `uploadPath=''` 行为逐字不变，保证 Register/ProfileComplete/EditProfile 的本人证件链路不受影响。
- 表单保存 body 不变：`id_photo_front: gPhotoFront`、`id_photo_back: gPhotoBack`、`other_cert_photo: gPhotoOther` → `POST /api/user/guarantors`。
- 正面 OCR 自动填充逻辑不变：`onFrontPhotoChange` 从 `/uploads/media/<key>` 取 key 调 `POST /api/user/idcard-ocr`；`POST /api/upload` 返回的 `data.url` 同形，链路继续生效（识别未配置/失败仍静默降级为手填，不阻断）。

#### D2 测试与红绿要求

- 新增 `frontend-mobile/scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx`（vitest + jsdom + `@testing-library/react` 真实 `render(`/`fireEvent`/`screen`/`waitFor`）：
  - 渲染 H5 `Checkout`（`/checkout?id=inst-1`，顾客 token + 现有 `installFetchMock` 的 `pricingV2`），打开「差额押金」→「+ 新增担保人」；
  - 依次选择正/反/合同三张文件（`input[type=file]` 共 3 个）；mock `fetch` 记录所有请求；
  - 断言：
    - 三槽上传均 `POST /api/upload` 且各出现 1 次（url 中 `/api/upload`，非 `/user/id-photo`）；
    - 对 `/user/id-photo` 的任何请求（POST/DELETE）计数为 0；
    - 正面上传成功后触发 `POST /api/user/idcard-ocr` 且 `storage_key` 等于返回 URL 去掉 `/uploads/media/` 前缀（证明 OCR 链路保持）；
    - 点某槽预览的 ✕ 并确认后，不产生 `DELETE /api/user/id-photo` 请求（`dialog.confirm` mock 返回 true）；
    - 填必填字段并保存：发给 `POST /api/user/guarantors` 的 body 中 `id_photo_front` / `id_photo_back` / `other_cert_photo` 分别等于 `/api/upload` mock 返回的三条 URL（按槽位顺序，防“三槽全传但字段错位”）；
    - 输出合同 tokens（见 R1）。
  - 红绿：修复前（无 `uploadPath`）正/反面上传命中 `/api/user/id-photo` → `R1_FRONT_UPLOAD_TO_API_UPLOAD=0`、`R1_BACK_UPLOAD_TO_API_UPLOAD=0`、`R1_USER_ID_PHOTO_HITS=2`；修复后全绿。
- 新增 `frontend-mobile/scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx`：
  - 按既有 weapp page-smoke 模式（`window.__wxjs_environment='miniprogram'` + `vi.resetModules()`，渲染 `pages-weapp/Checkout`，复用 `customerToken`/`installFetchMock`，spy `dialog`、`Taro.chooseImage` 依次返回 3 个临时文件路径）打开「差额押金（减免）」→「+ 新增担保人」；
  - 点击三槽上传框（「正面」/「反面」/「担保合同」文本）依次选图，断言与 R1 相同口径（三槽全走 `/api/upload`、`/api/user/id-photo` 计数 0、删除槽不发出 `DELETE /api/user/id-photo`、保存 body 三 URL 对齐、正面 OCR key 对应上传 URL），输出合同 tokens（见 R2）。
- 两文件均不修改既有 #3520 测试断言；既有测试继续回归通过即可。

#### D3 查询与删除链路的副作用确认

- 本单不修改后端；`POST /api/user/id-photo` 行为（含 #3161 失效与 #3166 回流）继续用于顾客本人证件更新，属正确行为。
- 存量已被错误上传污染的账号：不自动改库（红线禁止 AI 自行修改 DB，且缺少可靠溯源字段区分“本人上传”与“担保人上传”）；用户可在「编辑资料」重新上传本人身份证照（既有 `POST /api/user/id-photo` 链路）恢复。此属人工/用户自助处置说明，不作为代码交付项，也不写成已完成的数据修复。

#### D4 文档同步范围

- `docs/spec/ui/ui.md` §8.1：把担保人材料口径扩展为「三槽（身份证正/反/担保合同）均经 `POST /api/upload` 通用上传，不写入/不重置顾客本人身份证/第二证件与实名审核状态；删除仅清本地状态、不调用 `DELETE /api/user/id-photo`」。
- `docs/spec/features.md` §3 确认页担保人材料：补充「担保人身份证正/反面与担保合同照片均走通用上传 `POST /api/upload`，不修改顾客本人证件与实名状态」。
- `docs/cases/lease.md` 差额押金确认订单流程：补充「三张担保人照片均经 `POST /api/upload` 上传，不写入/不失效顾客本人证件与实名状态」。
- 端到端实现差异无新增（H5/weapp 同语义），不修改 `docs/cases/h5-weapp-differences.md`。

---

### 3. Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §8.1（4479 行附近） | 仅声明担保合同照片走 `POST /api/upload`，未覆盖担保人身份证正/反面 | 担保人三槽（身份证正面/反面/担保合同）均经 `POST /api/upload` 通用上传；不得调用 `POST /api/user/id-photo` 或 `DELETE /api/user/id-photo`；不写入/不重置顾客本人证件照、第二证件与实名审核状态；删除仅清本地状态 | 核心 UI 口径是控件与上传行为验收依据；不补齐会让同类缺陷再次回归 |
| `docs/spec/features.md` §3（35 行附近） | 仅写「合同照片走通用上传 `POST /api/upload`，不修改用户本人第二证件」 | 补充担保人身份证正/反面同样走 `POST /api/upload`，不修改顾客本人证件与实名审核状态 | 功能需求文档需记录担保人材料上传契约，避免被理解为仅合同照片受约束 |
| `docs/cases/lease.md` 押金三态流程（1049 行附近） | 仅写「合同照片走通用上传接口 `POST /api/upload`，不写入用户本人第二证件」 | 改为担保人三张照片（身份证正反面及担保合同）均走 `POST /api/upload`，不写入/不失效顾客本人证件与实名状态 | 用例文档是客服/验收口径；缺“正反面也走通用上传”会导致复测遗漏本 bug 场景 |

---

### 4. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客在差额押金担保人表单上传担保人身份证正面后，顾客本人 `users.id_photo_front` 被写成担保人的照片 | H5/weapp 确认订单页「+ 新增担保人」→ 点击「正面」上传 | 正面上传槽未传 `uploadPath="/upload"`，`IdPhotoUploader` 默认把请求发往 `POST /api/user/id-photo` 且带 `side=front` | #3520 测试只断言第三槽合同命中 `/api/upload`，mock 对 `/user/id-photo` 也返回成功，未断言正/反面请求目标 | H5 `Checkout.jsx:619`、weapp `Checkout.jsx:668`；其它 `IdPhotoUploader` 调用点（EditProfile/Register）应继续走用户本人端点 | 前端页面传参（`uploadPath="/upload"`） | 修前测试断言正面上传命中 `/api/upload` → FAIL（`R1/R2_FRONT_UPLOAD_TO_API_UPLOAD=0`）；修后 PASS | R1/R2 render 断言三槽全走 `/api/upload`；R3 源码静态守护 |
| 上传担保人身份证反面后，顾客本人 `users.id_photo_back` 被覆盖 | 同上 → 点击「反面」上传 | 反面上传槽未传 `uploadPath="/upload"`，默认发 `POST /api/user/id-photo`（`side=back`） | 同上；无对反面槽上传 URL 的断言 | 同 H5/weapp 反面槽（`Checkout.jsx:623` / `pages-weapp/Checkout.jsx:672`） | 前端页面传参（`uploadPath="/upload"`） | 修前 `R1/R2_BACK_UPLOAD_TO_API_UPLOAD=0` 且 `USER_ID_PHOTO_HITS=1`；修后 PASS | 同 R1/R2 三槽断言 + R3 静态守护 |
| 顾客实名状态变成「审核中」（`id_verify_status=pending_review`）或已认证状态被清空失效 | 担保人证件上传写入 `users.id_photo_front/back` 后，`UploadIDPhoto` 事务触发 `invalidatePrimaryIdentity` + `requeueIdentityReview` 建 pending 批次 | 错误端点副作用：后端把请求当作顾客本人证件更新（#3161/#3166 设计本就如此） | 既有测试只用 `/user/id-photo` 覆盖本人证件链路，没有断言“担保人上传不得命中该端点” | `/api/user/id-photo` 的所有鉴权入口（POST/DELETE）；`PUT /api/users/me` 等本人证件入口保持正确行为 | 前端改用通用上传，彻底绕开本人证件写入/失效/回流链路 | 修前 `R1/R2_USER_ID_PHOTO_HITS` 非 0；修后 `=0` | R1/R2 断言 `/api/user/id-photo` 命中 0 + R3 源码守护 |
| 顾客点击担保人照片预览的 ✕ 时，若未传 `uploadPath` 会调用 `DELETE /api/user/id-photo`，误删顾客本人证件照并触发失效 | 已上传担保人正面/反面后点击 ✕ 并确认 | `IdPhotoUploader.handleRemove` 在 `uploadPath` 为空时走默认 DELETE 用户证件分支 | #3520 只验证了合同槽（有 `uploadPath`）删除仅清本地；未覆盖正/反面槽 | H5/weapp 担保人正/反面槽；`EditProfile`/`Register` 的本人证件删除仍应调用 `DELETE /api/user/id-photo`（默认行为不得改） | 前端给正/反面槽传 `uploadPath="/upload"`，复用组件既有的本地清理分支 | 修前点击 ✕ 产生 `DELETE /api/user/id-photo`；修后 `R1/R2_NO_DELETE_USER_ID_PHOTO=1` 且删除请求计数 0 | R1/R2 删除路径断言 + R4 既有 `id-photo-flow-3160` 回归 |
| 担保人照片改走 `/api/upload` 后，正面 OCR 自动填充失效（`storage_key` 解析不到） | 上传正面后 `onFrontPhotoChange` 调 `POST /api/user/idcard-ocr` | 若 `/api/upload` 返回的 `data.url` 形态与 `/uploads/media/<key>` 不一致或未保存 | 既有 #3520 测试 OCR mock 直接返回 `available:false`，未断言 `storage_key` 来源 | `onFrontPhotoChange`（H5/weapp）、`OCRIDCard` 本地路径解析（`uploads/media/<key>`） | 无需改代码：`/api/upload` 返回同形 `data.url`；用测试锁定 `storage_key` 与上传 URL 匹配 | 修前正面走 `/user/id-photo` mock 返回不同 URL，`R1/R2_OCR_FRONT_KEY` 暴露；修后 `=1` | R1/R2 断言 OCR 请求 `storage_key` 等于正面上传 URL 去前缀 |
| 担保人表单保存时三个 URL 字段错位（例如反面 URL 写进了 `id_photo_front`） | 三槽上传成功后点击保存 | 槽位 `onChange` 绑定错误或状态未随上传更新 | 既有测试只用合同槽验证 `other_cert_photo`；未验证正/反面 body 字段 | H5 `Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 的 `handleSaveGuarantor` | 前端验收测试锁定三槽 URL 与 body 字段一一对应 | `R1/R2_SAVE_BODY_PHOTOS=0` 会判红；修后 `=1` | R1/R2 三槽 mock 返回不同 URL 并断言 body 三字段精确匹配 |
| 修复 H5 时漏改 weapp（或反之），单端仍污染顾客证件 | 仅修改一个 Checkout 文件 | H5 与 weapp 为两份独立实现（`pages/Checkout.jsx` 与 `pages-weapp/Checkout.jsx`） | 既有 #3520 两文件分别测试，但都未断言正/反面槽；只修一端时另一端仍可能绿 | 双端确认订单页担保人表单；两文件结构对称 | 双端同时改并各自有独立 render 测试行 | 只修 H5 时 `R2_FRONT/BACK_UPLOAD_TO_API_UPLOAD=0` 判红；双端修后均 PASS | R1/R2 双端独立证据 + R3 双端源码断言 |
| 修改共享 `IdPhotoUploader` 默认行为导致注册/编辑资料/第二证件上传回归 | 误把默认 `uploadPath` 改成 `/upload` 或删除分支改坏 | 共享组件被 Register / ProfileComplete / EditProfile 复用，默认 `/user/id-photo` 语义必须保留 | 只跑新测试无法发现本人证件链路回归 | `Register.jsx`、`ProfileComplete.jsx`、`EditProfile.jsx`、`IdPhotoUploader.jsx` 默认分支 | 不改共享组件，仅在两个 Checkout 调用点传 `uploadPath="/upload"` | R4 既有 `id-photo-flow-3160.test.jsx` 及 #3520 两测试回归必须通过 | R4 固定回归集合 + Decision Lock D1 禁止改默认行为 |
| #3520 已修复的担保合同槽在本次改动中回退为默认端点 | 重构担保人表单时误删第三槽 `uploadPath="/upload"` | 第三槽已用 `uploadPath`，但若正/反面改动被复制粘贴覆盖 | 若只新增测试不断言合同槽，可能漏检合同槽回归 | 担保合同槽（H5/weapp） | 保留第三槽 `uploadPath="/upload"` 并在 R1/R2 同时断言三槽 | `R1/R2_CONTRACT_UPLOAD_TO_API_UPLOAD=0` 会判红 | R1/R2 三槽断言 + R4 既有 `guarantee-contract-*-3520` 回归 |
| 修复后真实页面仍显示「审核中」/仍发旧端点 | 预生产/线上运行的是未重新构建上传的旧前端包，或 H5/weapp 发布遗漏一端 | 本地修复未进入目标环境构建产物 | 本地 jsdom/构建证据不覆盖线上发布包版本 | 预生产 H5 / weapp 构建与上传链路 | 本地代码修复；目标环境复验归部署/验收侧 | R4 fresh `build:h5`/`build:weapp` 成功；目标环境复验在验收阶段执行 | 发布后按验收清单核对两端静态产物版本与流程；不得以本地证据替代线上回执 |

---

### 5. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 确认订单页担保人正/反/合同三槽上传与保存（真实 `render(`/`fireEvent`/`screen`） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx` | `bash scripts/verify-3585.sh r1`（vitest jsdom 真实 `render(`/`fireEvent`/`screen`） | 顾客 token + `pricingV2`（`deposit=10000`,`deposit_reduced=3000`）；打开「差额押金」→「+ 新增担保人」；依次上传正面/反面/担保合同；删除正面预览后重新上传；填必填项保存 | H5（jsdom render） | 三槽上传均 `POST /api/upload`；`POST /api/user/id-photo` 与 `DELETE /api/user/id-photo` 命中数=0；正面 OCR 请求 `storage_key` 对应正面上传 URL；保存 body 中 `id_photo_front`/`id_photo_back`/`other_cert_photo` 三 URL 一一对应 | `bash scripts/verify-3585.sh r1` → `docs/evidence/3585/R1-h5-guarantor-upload.txt` |
| R2 weapp 确认订单页担保人正/反/合同三槽上传与保存（真实 `render(`/`fireEvent`/`screen`） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx` | `bash scripts/verify-3585.sh r2`（vitest jsdom 真实 `render(`/`fireEvent`/`screen`，weapp 分支） | `window.__wxjs_environment='miniprogram'` + `vi.resetModules()`；顾客 token + `pricingV2`；点「差额押金（减免）」→「+ 新增担保人」；`Taro.chooseImage` 依次返回正面/反面/合同 3 个临时路径；删除并重传；保存 | weapp 渲染分支（jsdom render） | 同 R1：三槽全走 `POST /api/upload`；`/api/user/id-photo` 任何请求=0；删除仅清本地不 DELETE；OCR `storage_key` 对应上传 URL；保存 body 三字段 URL 一一对应 | `bash scripts/verify-3585.sh r2` → `docs/evidence/3585/R2-weapp-guarantor-upload.txt` |
| R3 文档口径同步与双端源码静态守护（静态，含负例） | `docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/lease.md`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx` | `bash scripts/verify-3585.sh r3` | 修后源码与文档；负例：临时副本删除关键句/去掉一处 `uploadPath` 后检测器必须判红 | 文档/源码静态检查（Linux host） | 三份文档均含「担保人三槽（含身份证正/反）走 `POST /api/upload`」且明确不写/不删顾客本人证件与实名状态；两个 Checkout 的担保人正/反/合同三槽均含 `uploadPath="/upload"`；负例检测器命中（判红） | `bash scripts/verify-3585.sh r3` → `docs/evidence/3585/R3-docs-source-guard.txt` |
| R4 回归测试 + ESLint + fresh 双端构建与 weapp wxml 原生标签探针 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx` | `bash scripts/verify-3585.sh r4` | fix commit 后干净工作树、Node 22、`frontend-mobile/node_modules` 可用；跑改动文件 ESLint + 新测试与既有 `id-photo-flow-3160`/`guarantee-contract-*-3520` 测试 + `npm run build:h5` + `npm run build:weapp` + wxml 探针 | H5/weapp 构建与既有上传链路回归 | ESLint `no-undef=0`；5 个 vitest 文件 exit 0（本人证件链路默认行为未回归）；H5/weapp 构建 exit 0；weapp 产物 wxml（除 `base.wxml`）原生 HTML 交互/媒体标签命中 0 | `bash scripts/verify-3585.sh r4` → `docs/evidence/3585/R4-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest + jsdom 真实 `render(`/`fireEvent`/`screen` 渲染 H5 Checkout，断言三槽上传端点、删除、OCR key 与保存 body |
| R2 | render | vitest + jsdom 真实 `render(`/`fireEvent`/`screen` 渲染 weapp 分支 Checkout，断言同口径 |
| R3 | static | 文档关键词 + 双端源码静态守护 + 负例（不替代 R1/R2 的 render 行为证据；Decision Lock D7 声明 Owner 豁免） |
| R4 | static | 定向 vitest 回归 + ESLint + fresh 双端构建 + weapp wxml 探针（非 UI 交互行为行，行为由 R1/R2 覆盖；Decision Lock D7 声明 Owner 豁免） |

---

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | H5 jsdom：顾客 token + `fixtures.pricingV2`；`fetch` mock 拦截 `/public/instruments`、`/user/guarantors`、`/user/deposit-waiver/eligibility`、`/users/me`，并记录 `/api/upload`、`/user/id-photo`、`/user/idcard-ocr` 请求；`dialog.alert`/`dialog.confirm` spy、`window.confirm` 不依赖；三张文件 `front.jpg`/`back.jpg`/`contract.jpg` | H5 `/checkout?id=inst-1` → 点「差额押金」→「+ 新增担保人」→ 依次上传三槽 → 删除正面后重传 → 填姓名/电话/身份证号 → 点「保存」 | `docs/evidence/3585/R1-h5-guarantor-upload.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_RENDER=1` `R1_FRONT_UPLOAD_TO_API_UPLOAD=1` `R1_BACK_UPLOAD_TO_API_UPLOAD=1` `R1_CONTRACT_UPLOAD_TO_API_UPLOAD=1` `R1_USER_ID_PHOTO_HITS=0` `R1_NO_DELETE_USER_ID_PHOTO=1` `R1_OCR_FRONT_KEY=1` `R1_SAVE_BODY_PHOTOS=1` `R1_OK=1` | 正/反面仍走 `/api/user/id-photo` → `R1_FRONT_UPLOAD_TO_API_UPLOAD=0` 或 `R1_BACK_UPLOAD_TO_API_UPLOAD=0` 且 `R1_USER_ID_PHOTO_HITS>0`；删除槽发出 `DELETE /api/user/id-photo` → `R1_NO_DELETE_USER_ID_PHOTO=0`；OCR 未用上传 URL key → `R1_OCR_FRONT_KEY=0`；保存 body 字段错位 → `R1_SAVE_BODY_PHOTOS=0` |
| R2 | weapp jsdom：`window.__wxjs_environment='miniprogram'` + `vi.resetModules()`；顾客 token + `fixtures.pricingV2`；spy `Taro.chooseImage` 依次返回 3 个临时文件路径、`dialog.alert`/`dialog.confirm`；`fetch` mock 记录三端点请求 | weapp `pages-weapp/Checkout` → 点「差额押金（减免）」→「+ 新增担保人」→ 点击「正面」/「反面」/「担保合同」依次上传 → 删除正面后重传 → 填必填项保存 | `docs/evidence/3585/R2-weapp-guarantor-upload.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_RENDER=1` `R2_FRONT_UPLOAD_TO_API_UPLOAD=1` `R2_BACK_UPLOAD_TO_API_UPLOAD=1` `R2_CONTRACT_UPLOAD_TO_API_UPLOAD=1` `R2_USER_ID_PHOTO_HITS=0` `R2_NO_DELETE_USER_ID_PHOTO=1` `R2_OCR_FRONT_KEY=1` `R2_SAVE_BODY_PHOTOS=1` `R2_OK=1` | 任一端点仍命中 `/api/user/id-photo` → `R2_USER_ID_PHOTO_HITS>0` 且对应槽 token=0；weapp 删除调用 DELETE → `R2_NO_DELETE_USER_ID_PHOTO=0`；保存 body 字段错位 → `R2_SAVE_BODY_PHOTOS=0` |
| R3 | 修后 `docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/lease.md`、两个 Checkout 源文件；负例：`tmp/` 下的临时副本分别删除文档关键句与去掉一个 `uploadPath="/upload"` | `bash scripts/verify-3585.sh r3`（文档/源码 grep + 负例判定） | `docs/evidence/3585/R3-docs-source-guard.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_UI_DOC_ALL_SLOTS_UPLOAD=1` `R3_UI_DOC_NO_USER_ID_PHOTO=1` `R3_FEATURES_DOC_ALL_SLOTS_UPLOAD=1` `R3_CASES_DOC_ALL_SLOTS_UPLOAD=1` `R3_SRC_CHECKOUT_H5_GUARANTOR_SLOTS=1` `R3_SRC_CHECKOUT_WEAPP_GUARANTOR_SLOTS=1` `R3_NEG_DETECTOR=1` `R3_OK=1` | 文档缺「三槽均走 `/api/upload`/不写顾客证件」口径 → 对应文档 token=0；任一 Checkout 担保人槽缺少 `uploadPath="/upload"` → 对应 SRC token=0；负例副本仍被检测为通过 → `R3_NEG_DETECTOR=0` |
| R4 | fix commit 后干净工作树、Node 22、`frontend-mobile` 依赖；变更源文件 ESLint；5 个 vitest 文件（新 H5/weapp 测试 + `id-photo-flow-3160.test.jsx` + `guarantee-contract-h5-3520.test.jsx` + `guarantee-contract-weapp-3520.test.jsx`）；fresh `npm run build:h5` 与 `npm run build:weapp`；weapp wxml 原生标签探针 | `bash scripts/verify-3585.sh r4`（Node 22 ESLint + 定向 vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3585/R4-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_ESLINT_NOUNDEF=0` `R4_VITEST_EXIT=0` `R4_H5_BUILD_EXIT=0` `R4_WEAPP_BUILD_EXIT=0` `R4_WEAPP_RAW_HTML_COUNT=0` `R4_OK=1` | ESLint `no-undef` > 0 → `R4_ESLINT_NOUNDEF` 非 0；任一 vitest 失败 → `R4_VITEST_EXIT` 非 0；H5/weapp 构建失败 → 对应 BUILD_EXIT 非 0；weapp `dist-weapp/**/*.wxml`（除 `base.wxml`）含原生 HTML 交互/媒体标签 → `R4_WEAPP_RAW_HTML_COUNT>0` |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- title/section order：Verification Matrix → Evidence Types → G0 Golden Acceptance → Artifact Provenance → Evidence Contract → Input Truth & Tool Preflight → Decision Lock → Out of Scope → Files → Workload。
- row count：矩阵 4 行、合同 4 行（ID 恰为 `R1`..`R4`，1:1）。
- derived values：R1/R2 的布尔 token 全为 1（除显式期望 0 的 `R1_USER_ID_PHOTO_HITS=0`、`R2_USER_ID_PHOTO_HITS=0`）；R3 的文档/源码/负例 token 全为 1；R4 的 `ESLINT_NOUNDEF=0`、`VITEST_EXIT=0`、`H5_BUILD_EXIT=0`、`WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`OK=1`。
- provenance：`commit` = 本单 fix commit；`dirty=false`（产物先写 `tmp/` 再 `cp` 到 `docs/evidence/3585/`；verify 脚本对 `docs/evidence/3585` 的重新生成不计 dirty）。
- negative：基线代码（无 `uploadPath`）上 R1/R2 必须判红（front/back token=0 且 `USER_ID_PHOTO_HITS` 非 0）；R3 去掉任一关键句或 `uploadPath` 的副本必须判红（`R3_NEG_DETECTOR=1` 的含义是“检测器确实能识别负例”，负例本身不得被当成通过）。
- 禁止出现：产物内 `RESULT: FAIL`、`MISMATCH`、`ERROR`（runner 自检异常必须使对应行 FAIL）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3585/R1-h5-guarantor-upload.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3585/R2-weapp-guarantor-upload.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3585/R3-docs-source-guard.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3585/R4-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3585.sh r1` | `docs/evidence/3585/R1-h5-guarantor-upload.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + `@testing-library` render/fireEvent/screen 断言全绿 | `R1_RENDER=1` `R1_FRONT_UPLOAD_TO_API_UPLOAD=1` `R1_BACK_UPLOAD_TO_API_UPLOAD=1` `R1_CONTRACT_UPLOAD_TO_API_UPLOAD=1` `R1_USER_ID_PHOTO_HITS=0` `R1_NO_DELETE_USER_ID_PHOTO=1` `R1_OCR_FRONT_KEY=1` `R1_SAVE_BODY_PHOTOS=1` `R1_OK=1` | 正/反面上传仍命中 `/api/user/id-photo` → 对应槽 token 取 0 且 `R1_USER_ID_PHOTO_HITS` 非 0；删除槽发出 `DELETE /api/user/id-photo` → `R1_NO_DELETE_USER_ID_PHOTO=0`；OCR 未用上传 URL key → `R1_OCR_FRONT_KEY=0`；保存 body 字段错位 → `R1_SAVE_BODY_PHOTOS=0` | dev |
| R2 | `bash scripts/verify-3585.sh r2` | `docs/evidence/3585/R2-weapp-guarantor-upload.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + `@testing-library` render/fireEvent/screen 断言全绿（weapp 分支） | `R2_RENDER=1` `R2_FRONT_UPLOAD_TO_API_UPLOAD=1` `R2_BACK_UPLOAD_TO_API_UPLOAD=1` `R2_CONTRACT_UPLOAD_TO_API_UPLOAD=1` `R2_USER_ID_PHOTO_HITS=0` `R2_NO_DELETE_USER_ID_PHOTO=1` `R2_OCR_FRONT_KEY=1` `R2_SAVE_BODY_PHOTOS=1` `R2_OK=1` | 任一担保人槽仍命中 `/api/user/id-photo` → 对应槽 token 取 0 且 `R2_USER_ID_PHOTO_HITS` 非 0；weapp 删除调用 `DELETE /api/user/id-photo` → `R2_NO_DELETE_USER_ID_PHOTO=0`；保存 body 字段错位 → `R2_SAVE_BODY_PHOTOS=0` | dev |
| R3 | `bash scripts/verify-3585.sh r3` | `docs/evidence/3585/R3-docs-source-guard.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + 文档/源码静态断言 + 负例判定 | `R3_UI_DOC_ALL_SLOTS_UPLOAD=1` `R3_UI_DOC_NO_USER_ID_PHOTO=1` `R3_FEATURES_DOC_ALL_SLOTS_UPLOAD=1` `R3_CASES_DOC_ALL_SLOTS_UPLOAD=1` `R3_SRC_CHECKOUT_H5_GUARANTOR_SLOTS=1` `R3_SRC_CHECKOUT_WEAPP_GUARANTOR_SLOTS=1` `R3_NEG_DETECTOR=1` `R3_OK=1` | 文档缺少三槽均走 `/api/upload` 或不写顾客证件的口径 → 对应 DOC token 取 0；任一 Checkout 担保人槽未含 `uploadPath="/upload"` → 对应 SRC token 取 0；负例副本未被检测器判红 → `R3_NEG_DETECTOR=0` | dev |
| R4 | `bash scripts/verify-3585.sh r4` | `docs/evidence/3585/R4-regression-build.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + Node 22 ESLint + 定向 vitest + fresh 双端构建 + wxml 探针 | `R4_ESLINT_NOUNDEF=0` `R4_VITEST_EXIT=0` `R4_H5_BUILD_EXIT=0` `R4_WEAPP_BUILD_EXIT=0` `R4_WEAPP_RAW_HTML_COUNT=0` `R4_OK=1` | ESLint `no-undef` > 0 → `R4_ESLINT_NOUNDEF` 非 0；任一 vitest 失败 → `R4_VITEST_EXIT` 非 0；H5/weapp 构建失败 → 对应 BUILD_EXIT 非 0；weapp wxml 含原生 HTML 标签 → `R4_WEAPP_RAW_HTML_COUNT>0`；执行全量 `npm run smoke` 或全量 go suite → P20 `E_LOCAL_FULL_SUITE` | dev |

### Input Truth & Tool Preflight

- Source of truth：Issue #3585 正文 + `origin/develop` 源码（`134ef4483`）；`backend/handlers/user_onboarding.go` 的本人证件写入/失效/回流链路为目标缺陷的副作用事实，本单不改后端。
- 差异核对（只读，analyze 已执行）：
  - `rg -n "IdPhotoUploader" frontend-mobile/src` → 仅 `Register.jsx`/`ProfileComplete.jsx`/`EditProfile.jsx`（本人证件，必须保持默认端点）与 `Checkout.jsx` / `pages-weapp/Checkout.jsx`（担保人三槽，本单修复范围）。
  - `sed -n '615,630p' frontend-mobile/src/pages/Checkout.jsx` 与 `sed -n '664,678p' frontend-mobile/src/pages-weapp/Checkout.jsx` → 正面/反面缺少 `uploadPath="/upload"`，合同槽已有。
  - `bash scripts/api-endpoint-check.sh --extract` → `POST /api/upload`、`POST /api/user/id-photo`、`DELETE /api/user/id-photo`、`POST /api/user/idcard-ocr`、`POST /api/user/guarantors` 均在注册表；本单不新增端点/业务码/迁移。
  - `sed -n '224,250p' backend/handlers/user_onboarding.go`、`sed -n '22,77p' backend/handlers/identity_requeue.go`、`sed -n '57,105p' backend/handlers/identity_lifecycle.go` → 解释「上传担保人证件 → 顾客实名变审核中/已认证失效」的因果链。
  - `rg -n "uploadPath" frontend-mobile/src` → 仅 #3520 第三槽合同使用；`IdPhotoUploader` 已有通用分支与本地删除分支，可直接复用。
- 工具前置：Node 22（Taro v4 不支持 Node 24）；`frontend-mobile/node_modules` 已安装；vitest 配置别名 `@tarojs/components`/`@tarojs/taro` 指向 shim/stub；重命令经 `scripts/heavy-run.sh --scope host` 单条持锁执行；缺失依赖时 runner 输出 `MISSING_INFRA` 并 exit 2（不得判 PASS）。
- 工具盲区：① jsdom 不证明真机渲染；weapp 真机与预生产/线上复验属验收/部署侧人工回执（Decision Lock D6）；② `window.open`/`Taro.chooseImage` 在测试中为 spy，不证真实相册权限与下载域名白名单；③ 本单全为前端改动，R4 仅跑定向 vitest + ESLint + 构建，不含全量 `go test ./...` 或 `npm run smoke`（避免 P20 `E_LOCAL_FULL_SUITE`）；④ 存量被污染账号的数据回溯不在自动化断言内（无可靠溯源字段）。
- 损坏输入/失败出口：上传响应非 200/非 20000 → `IdPhotoUploader` 既有中文错误提示（不静默）；OCR 失败仍降级手填；三槽缺失必填校验保持既有中文提示（正面/反面/担保合同）。

### Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 仅给两个 Checkout 的担保人正面/反面槽追加 `uploadPath="/upload"`；不改 `IdPhotoUploader` 默认行为 | Architect | 现状事实 1-3；组件已支持 | 若误改共享组件默认行为 → R4 既有 `id-photo-flow-3160` 回归判红，必须回滚 |
| D2 三槽统一走 `POST /api/upload`，不得再命中 `POST /api/user/id-photo` 或 `DELETE /api/user/id-photo`；保存 body 字段名保持 `id_photo_front`/`id_photo_back`/`other_cert_photo` | Architect | Issue 现象 + 后端接口契约事实 4/7 | 若产品要求新增字段名或改后端 → 另立后端 Issue（本单不扩面） |
| D3 OCR 链路复用 `/api/upload` 返回的 `data.url`，不修改 `onFrontPhotoChange`/`OCRIDCard` 的既有 URL→key 规则；R1/R2 锁定 key 正确性 | Architect | 事实 6 | 若 OCR 实际联调失败 → 另立 Issue，不在本单改 OCR 契约 |
| D4 测试口径：R1/R2 以「三槽全 `/api/upload` + `/user/id-photo` 命中 0 + 删除不 DELETE + OCR key + 保存 body 字段」为准；修复前必须能判红（红绿可证） | Architect | 事实 9 的测试盲区 | 若新测试在修复前仍全绿 → 视为测试无效，不得 accept |
| D5 后端/DB/迁移零改动；存量污染账号不自动改库，由用户通过既有「编辑资料」重传本人证件恢复，并在报告中注明属人工处置而非代码修复 | Architect | 红线：AI 不得自行修改数据库；无可靠溯源字段 | 若 Owner 要求批量修复数据 → 需另行授权与独立 Issue/SOP |
| D6 部署/真机复验（预生产 H5/weapp 包版本、真机拍照上传链路）属验收侧人工回执，本单只提供本地 render + 构建 + 静态证据 | Architect | 本地 jsdom 不替代真机/线上；证据边界显式声明 | 不得把 R4 构建成功写成“线上已验证” |
| D7 R3/R4 的 `evidence_type: static` 属非 UI 交互行为行（文档/源码守护/ESLint/回归/构建/探针）；真实 UI 行为由 R1/R2 render 覆盖。Owner 豁免静态证据行 | Architect | 遵循 verification-matrix §2.1/§2.2 与既有 static 豁免先例 | 若评审拒绝豁免 → 回 Architect 将静态检查并入 render 行（不删断言） |
| D8 检查模块口径：selector 返回 baseline + `frontend-diag`/`diag-feasibility`，未选中模块执行内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED` | Architect | 已锁定 | 无阻塞 |
| D9 口径权威：本单为缺陷修复，采用 `target_semantics`（担保人证件不得写入/失效顾客本人证件与实名状态）；现状代码行为仅作缺陷事实，不作为目标口径 | Architect | Issue 正文现象描述 | 不得以现状行为否定修复目标 |

### Out of Scope

- 后端 `POST /api/user/id-photo` / `DELETE /api/user/id-photo` / `POST /api/user/guarantors` / `POST /api/upload` / `POST /api/user/idcard-ocr` 的行为、模型、迁移、权限改动（全部保持现状；本单仅前端更换上传端点）。
- 存量已被污染的 `users.id_photo_front/back` 与 `face_capture_batches` 记录的自动回填或批量修复（无可靠溯源字段且禁止 AI 自行改库；用户可在「编辑资料」重传本人证件恢复，属人工/自助处置说明）。
- `IdPhotoUploader` 默认行为改造及其它调用点（Register / ProfileComplete / EditProfile 的顾客本人证件上传/删除链路）重构。
- `BatchCheckout` 批量结算的担保人表单（当前无证件上传槽、不支持 reduced 档）。
- OCR 服务商配置、真机相册/相机权限、weapp 下载域名白名单等平台/部署侧配置。
- 新增跨端实现差异条目（`docs/cases/h5-weapp-differences.md`）：本单 H5/weapp 均为同一上传端点修复，无可接受功能差异变化。
- `SKIP:CHECK_NOT_SELECTED`：`core-doc-check`（内联：3 份核心/用例文档已逐条列于 Core Update 与事实 11）、`core-update-audit`（内联：Core Update 表列明目标/内容/原因）、`frontend-ui-interaction-check`（内联：R1/R2 真实 `render(`/`fireEvent`/`screen` 覆盖两端控件与上传路径，R4 覆盖 weapp wxml 无原生标签）、`render-smoke-check`（内联：R1/R2 即 jsdom render 冒烟）、`i18n-scan`（内联：本单不新增用户可见文案 key）、`api-path-check`（内联：已用 `scripts/api-endpoint-check.sh --extract` 核对全部端点）、其余未选中模块按最小内联步骤跳过。

### Files（变更文件清单）

实现（移动端）：

- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx`
- `frontend-mobile/scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx`

文档：

- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/cases/lease.md`

脚本与证据：

- `scripts/verify-3585.sh`
- `docs/evidence/3585/plan.md`
- `docs/evidence/3585/R1-h5-guarantor-upload.txt`
- `docs/evidence/3585/R2-weapp-guarantor-upload.txt`
- `docs/evidence/3585/R3-docs-source-guard.txt`
- `docs/evidence/3585/R4-regression-build.txt`
- `docs/evidence/3585/evidence.json`
- `docs/evidence/3585/pre-ready-3585.json`

## Replay Availability

- 全部证据仓库内可复跑：R1/R2 为 `frontend-mobile/scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx` / `guarantor-id-upload-weapp-3585.test.jsx` 的 vitest jsdom 真实 `render(`/`fireEvent`/`screen` 断言（mock fetch/Taro，无网络/真实账号/后端依赖）；R3 为文档与源码静态守护 + 负例判定；R4 为 Node 22 定向 vitest + ESLint + fresh `build:h5`/`build:weapp` + weapp wxml 原生标签探针。不引用 session/`.rpt`/`.dat`，无需 Seafile，不触碰开发/预生产数据库。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`diag-feasibility.md`）。

### Workload

- Size: S
- Basis: 2 个前端页面文件各补 2 个 `uploadPath` 属性 + 2 个新 page-smoke render 测试 + 1 个 verify runner + 3 份文档口径澄清 + 4 条合同行；无后端/无迁移/无新端点/无新依赖
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*

