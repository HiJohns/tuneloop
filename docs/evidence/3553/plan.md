## Accepted Plan (Rev 1)

Issue: #3553 — [Task] Clean up legacy #3162 documentation and stale copy
Checks-Index: v1

Tags: doc, ui

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "doc,ui" --files "docs/cases/cases.md,docs/cases/lease.md,frontend-mobile/src/pages/FaceVerify.jsx,frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/src/components/IdPhotoUploader.jsx,frontend-pc/src/pages/System/UserManagement.jsx" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `core-doc-check` / `core-update-audit`。
> `WARN:CHECK_CAP dropped=design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,frontend-diag.md,diag-feasibility.md,fn-contract-check.md`（未选中模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED i18n-scan` 本单新增用户可见文案仍为中文、与既有页面同源，且同步重新生成 i18n inventory；`SKIP:CHECK_NOT_SELECTED render-smoke-check` 旧文案改动由 R3 的真实 `render(` 测试覆盖并跑 `npm run smoke` + `build:weapp`；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` 不新增控件/路由，只改文案与注释；`SKIP:CHECK_NOT_SELECTED presentation-contract` 无 section/label/export 共享契约变更；`SKIP:CHECK_NOT_SELECTED api-path-check` 不改 API 调用；其余被 cap 丢弃模块均不适用本单）
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / selector / 只读扫描；未跑 go/npm/make 构建、未跑全量 pre-ready、未创建 worktree。R1–R7 行为证据由 `/work` 在 heavy 结点生成。

## 现状核对（只读，HEAD=origin/develop 8ceb79046）

| # | 事实 | 位置（可复现） | 说明 |
|---|---|---|---|
| 1 | `docs/cases/cases.md` 的「小程序两阶段会员注册」仍写 pre-#1924/#3162 口径：学生证豁免、4 行证件组合表、证件类型随表单/resume、`reg_student_exempt`、强制 `face-verify`、FaceVerify「学生证即可」、无身份证号学生开放问题、证件类型 Picker | `docs/cases/cases.md:1577-1615`（Issue 记为 1583-1614，文件当前行号以本节为准） | 与 `docs/spec/features.md:18`、`docs/spec/ui/ui.md` §2.6.1（`:826-846`）、`docs/cases/id-photos.md` 的 #3162/#1924/#3006/#2311 现行口径冲突 |
| 2 | 现行权威口径：身份证正/反面必填并上传（#1924 取消学生证豁免）；第二证件照 `side=other` 选填、无类型选择、无介绍信、`second_doc_type`/`intro_letter_url` 接受并忽略且不落库（#3162）；支付完成回首页/个人中心并提示「可稍后完成实名认证」（#3006）；第二证件独立 `kind=second_doc` pending 批次，approve 只写 `id_photo_other_verified=true`、不影响 `face_verified`（#2311/#3162）；历史 `rec_student_exempt` 不再使用 | `docs/spec/features.md:18`；`docs/spec/ui/ui.md:826-846`；`docs/cases/id-photos.md:275-282,470-480`；`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:150-162,225-245` | 文档应只引用既有权威口径，不另造第二套 |
| 3 | FaceVerify 无证件照状态条仍显示「⚠️ 请先上传身份证或学生证照片」和「人脸识别前需先上传身份证件照（学生可上传学生证）。」 | `frontend-mobile/src/pages/FaceVerify.jsx:853-865` | 用户可见文案与 #3162/#1924 冲突；同页其他状态（unknown/rejected/pending）已在 #3160/#3486 收口 |
| 4 | `docs/cases/lease.md` 两处差额档仍要求推荐信：`L336`「仍需 #1867 资格 + 2 位担保人 + 推荐信」；`L1075`「仍要求资格/担保人/推荐信」 | `docs/cases/lease.md:336,1075` | 与 #3161/#3162 现行口径（实名 + 第二证件已审核 + ≥2 担保人 + 支付差额；推荐信彻底退役）冲突；`L1096-1097` 是已退役历史兼容说明，保留 |
| 5 | ProfileComplete 残留未使用 `ID_TYPE_OPTIONS`、`otherPicked` 状态（仅 onSelect/onClear 写入、无读取）与「学生证豁免」旧注释；EditProfile 残留未使用 `ID_TYPE_OPTIONS`；IdPhotoUploader 注释仍写「先选类型；student 必传介绍信」「学生证豁免 otherPicked」 | `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:37-43,154,351,374`；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:16`；`frontend-mobile/src/components/IdPhotoUploader.jsx:160-162,302-303` | 代码已不渲染类型选择；清理死常量/死状态/旧注释，不改变运行时行为 |
| 6 | PC 用户管理历史介绍信展示 label 仍写「介绍信（学生作为第二证件需上传）」 | `frontend-pc/src/pages/System/UserManagement.jsx:530-532` | 与 #3162 介绍信退役口径冲突；改为中性只读文案「历史介绍信（只读）」 |
| 7 | `docs/ops/i18n-inventory.csv` / `.md` 为生成物且自 2026-11-13 起已滞后于源码（当前源码 `--report` 产出 3374 条，旧清单行号/条目漂移）；正常重建保留 17 条 manual 行，`--parity --check-supplemental --check-md` 可通过 | `docs/ops/i18n-inventory.csv:1-3`；`docs/ops/i18n-inventory.md:3-4`；`scripts/i18n-inventory-build.mjs:447-456` | 本单改用户可见文案后按 Issue 要求刷新生成物，只提交脚本产出的两份文件，不手改 |

## 变更设计

### D1 `docs/cases/cases.md` — 重写「小程序两阶段会员注册」小节

将 `docs/cases/cases.md:1577-1615` 整节按现行口径重写（保留标题 `### 场景：小程序两阶段会员注册（#1663/#1845）` 或加注 `#3162` 均可；保留后续场景边界不触碰其他小节）：

- **提交前校验**：必填姓名、手机号、协议同意（#1923）；**身份证正面/反面均必填并上传**（#1924 取消旧豁免，不做年龄判定）；**第二证件照（`side=other`）选填**，只上传证件照，**无类型选择、无介绍信**（#3162）；校验失败 toast「请先上传身份证正反面照片」阻断，不发请求。删除 4 行证件组合表/「可跳过」/「学生证豁免」/「证件类型」文案，改为两槽位说明（front/back 必填；other 选填）。
- **提交流程**：`POST /api/auth/registration-sessions` 表单只含姓名/昵称/手机/邮箱/地址等，**不含证件类型/介绍信**；明确「旧客户端传入 `second_doc_type` / `intro_letter_url` 接受并忽略、不落库」；`uploadPending(session_id)` 串行上传规则（空槽 skip 不计失败、resume 已传侧跳过、失败弹窗精确到侧面 + 继续支付/重试）保留；删除 `reg_student_exempt` 分支；提交后 `redirectTo /payment?type=membership&session_id=...&amount=...` 保留。
- **resume**：GET session 回填姓名/昵称/手机/邮箱/地址 + 已上传证件侧（`id_photos` map，前端只认 front/back/other），**不回填证件类型**；必填校验按「已传侧 ∪ 本轮新选图」计算，不重复上传旧照片。
- **支付与入会**：支付成功 → toast「支付成功，注册处理中」→ 轮询 status ≤20 次 × 1s → completed 后自动登录；落地顺序为 `post_auth_redirect` 回跳原页，否则 `switchTab` 个人中心/回首页并提示「可稍后完成实名认证」（#3006，**不强制进入 `face-verify`**）；删除「学生证豁免 → redirectTo /pages-weapp/face-verify/index」与 `reg_student_exempt` 相关分支；保留 #1845 35s 保险丝兜底、#2105 视频失败口径。
- **人脸核身**：FaceVerify 基于已上传证件照状态进入采集（身份证正/反面是实名前置；第二证件照不参与人脸核身/`face_verified`），提交流程仍为 `face-capture` → 员工 `face_review` approve → `face_verified=true`；**删除**「任一存在即放行采样（学生证即可）」与「无身份证号学生…学生证无身份证号，批准路径待产品确认口径」开放问题（#1924/#3162 下不再有该分支）。
- **第二证件独立复审**：注册完成时若存在第二证件照，服务端**幂等创建 `kind=second_doc`、`status=pending` 批次**；approve 只写 `id_photo_other_verified=true`，**不影响 `face_verified`**（#2311/#3162）；保留「继续支付」与会员费 99 元规则。
- **关键规则**：证件照片三槽为身份证正面/反面（约 48% 宽，必填）+ 第二证件照（选填；标题「第二证件照（可选）」；无类型选择、无介绍信）；删除「学生证、教职工等其他证件」区与「证件类型 Picker = 学生证/教职工证/教师证/工作证/其他」旧句。

### D2 `docs/cases/lease.md` — 差额档资格去掉推荐信

- `L336` 改为：「`instruments.deposit_reduced` 非空即已配置，`0` 为**显式零差额档**（差额档资格：实名 + 第二证件已审核 + ≥2 担保人 + 支付差额，#3161；推荐信已退役）；`NULL` 才是未配置；」
- `L1075` 改为：「- 乐器未配置 `deposit_reduced`（或差额 ≥ 全额）→ 不提供差额选项（仅全额/零押金）；`deposit_reduced=0` 属于**已配置的零差额档**，仍要求差额档资格（实名 + 第二证件已审核 + ≥2 担保人 + 支付差额，#3161）。」
- 保留 `L1096-1097` 的旧 internal 历史兼容说明不动；不新增第二套资格定义，口径引用 #3161 / `docs/spec/features.md:35-36` / `docs/spec/api/api.md:3603`。

### D3 `frontend-mobile/src/pages/FaceVerify.jsx` — 核身页旧文案

`idPhotoState === 'no'` 状态条改为：

- 标题：`⚠️ 请先上传身份证正反面照片`
- 正文：`人脸识别前需先上传身份证正反面照片。`
- 保留「去上传身份证 ›」入口与 `data-testid="face-verify-status-bar"`；不修改其它状态文案、API 调用或门控逻辑；核对 `zh-CN.json` 无旧 key（本页两行是裸 JSX 文案，不新增 `t()`）。

### D4 轻量残留清理（注释/死常量/历史只读 label）

- `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`：
  - 删除未使用 `const [otherPicked, setOtherPicked]` 与 `ID_TYPE_OPTIONS` 常量；
  - `IdPhotoUploader`（other 槽）移除仅写 `setOtherPicked` 的 `onSelect` / `onClear` 回调（如保留则需有真实消费者，本单删除）；删除 `useState` 若无其他用途不要误删其他 state；
  - 更新 `L154` 注释为「#1924/#3162: 身份证正反面必填；第二证件可选，只需上传证件照，无类型/介绍信」；更新 `L351` 注释为「#1924/#3162: 身份证正反面必填；第二证件照（可选）」，不再提学生证。
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`：删除未使用 `const ID_TYPE_OPTIONS`。
- `frontend-mobile/src/components/IdPhotoUploader.jsx`：清理 `handleSelect` 的 `#2057` 旧注释（改为「保留 `beforeUpload` 前置钩子；证件类型/介绍信已退役」）与 `handleDelete` 的 `#1845` 旧注释（改为「删图后同步撤销 onSelect 记录的父组件状态」），不改行为。
- `frontend-pc/src/pages/System/UserManagement.jsx:531`：label 改为 `历史介绍信（只读）`，仍仅在 `detail?.intro_letter_url` 有历史值时只读展示，不改展示条件/接口。
- **扫描范围说明**：`frontend-mobile/src/pages/OrderDetail.jsx` / `frontend-pc/src/pages/OrderDetail.jsx` / `OrderPayment.jsx` 的历史推荐信展示、`frontend-mobile/src/i18n/locales/zh-CN.json` 的旧 key、`frontend-mobile/src/services/errorMessageResolution.test.mjs` 的 40912 历史消息样本均不在本单范围（见 Out of Scope），不顺手改。

### D5 `docs/ops/i18n-inventory.{csv,md}` — 按流程重建

- 修改完成且 `zh-CN.json` 不受影响后运行 `node scripts/i18n-inventory-build.mjs`（Node 22；不带 `--notes`，保留现有 17 条 manual 行）；提交脚本产出的 `docs/ops/i18n-inventory.csv` 与 `docs/ops/i18n-inventory.md`（**禁止手改**）。
- 校验：`node scripts/i18n-inventory-verify.mjs --parity --check-md docs/ops/i18n-inventory.md --check-supplemental`。重建后 FaceVerify 新文案入清单、旧 FaceVerify/UserManagement 旧文案与已退役 #3162 残留条目不再出现；diff 为机械行号/条目漂移（可接受，生成物）。

### D6 测试与证据 runner

- 新增 `frontend-mobile/scripts/page-smoke/legacy-copy-3553.test.jsx`（vitest page-smoke，沿用 `face-verify-ux-3486.test.jsx` 的平台/fetch stub 模式）：
  - 分别以 H5（`miniProgram=false`）与 weapp（`miniProgram=true`）渲染 `FaceVerify`，`/users/me` 返回 `id_verify_status:'none'`、`id_photo_front:''`、`id_photo_back:''`、`id_photo_other:''`；
  - 等待 `face-verify-status-bar` 渲染后断言标题含「⚠️ 请先上传身份证正反面照片」、正文含「人脸识别前需先上传身份证正反面照片。」、整页不出现「学生证」、无 render fatal；输出合同 token。
- 新增 `scripts/verify-3553.mjs`（PC DOM 渲染，沿用 `verify-3162-pc.mjs` 的 esbuild + headless Chromium + `services/api` stub 方案）：
  - 渲染真实 `frontend-pc/src/pages/System/UserManagement.jsx` + `MemoryRouter`；stub 列出一个顾客行 `{id:'u-legacy-3553', username:'legacy3553', phone:'13800000000', personnel_type:'customer', status:'active'}`；detail 返回 `{id:'u-legacy-3553', username:'legacy3553', personnel_type:'customer', intro_letter_url:'/uploads/media/legacy_intro.jpg', id_photo_front:'', id_photo_back:'', id_photo_other:'', id_photo_other_type:'student', id_verify_status:'none'}`；`faceReviewApi.userBatches` 返回 `{list:[], total:0}`；
  - 驱动脚本点击「详情」按钮并等待详情请求完成，读取整页 DOM 文本；断言含「历史介绍信（只读）」、不含「介绍信（学生作为第二证件需上传）」、无 render fatal；输出合同 token。Chromium 缺失 exit 2（基础设施错误，不得当 PASS）。
- 新增 `scripts/verify-3553.sh`（支持 `r1..r7`；`source scripts/verify-lib.sh` + `verify_lib_provenance 3553` + `verify_lib_finish 3553`；`verify_lib_dirty` 排除 `docs/evidence/3553` 与 `tmp`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁）：
  - `r1`：提取 `docs/cases/cases.md` 的「小程序两阶段会员注册」小节（awk 从 `^### 场景：小程序两阶段会员注册` 到下一 `^### ` 或 `^---` 结束），断言必需口径存在 + 旧词（`学生证豁免`、`reg_student_exempt`、`证件类型 Picker`、`学生证即可`、`强制人脸识别引导`、`证件类型随表单`、`学生证`）命中 0；同时验证小节非空（行数 > 0 且含 `身份证`、`second_doc`）。负例校验器用 synthetic 旧文本夹具必须检出旧词（runner 内自检，不写盘或写入 `tmp/`）。
  - `r2`：对 `docs/cases/lease.md` 提取 `L336`/`L1075` 对应行（按关键词 `deposit_reduced` 在「关键规则」与三场景附近定位，不依赖固定绝对行号），断言两处含「差额档资格」/「实名」/「第二证件已审核」/「担保人」，且两行不出现「推荐信」；断言历史小节仍含「不再要求」与「仅保留给历史订单」。负例夹具把推荐信塞回其中一行必须判 FAIL。
  - `r3`：Node 22 + vitest 运行 `frontend-mobile/scripts/page-smoke/legacy-copy-3553.test.jsx`（经 heavy-run）；采集 token 断言两个平台都通过；测试本身用 `render(` + `waitFor`。
  - `r4`：静态断言 ProfileComplete 无 `ID_TYPE_OPTIONS`/`otherPicked`/`setOtherPicked`/`学生证`；EditProfile 无 `ID_TYPE_OPTIONS`；IdPhotoUploader 无 `先选类型`/`student 必传介绍信`/`学生证豁免`/`otherPicked`；并运行 `node scripts/verify-3553.mjs`（PC DOM render）断言历史介绍信只读 label 与旧 label 缺失、render fatal=0。
  - `r5`：Node 22 运行 `node scripts/i18n-inventory-build.mjs`（幂等重建）与 `node scripts/i18n-inventory-verify.mjs --parity --check-md docs/ops/i18n-inventory.md --check-supplemental`；断言 build/verify exit 0、PARITY diff=0、SUPPLEMENTAL lost=0、CSV 不含旧 FaceVerify/UserManagement 文案；运行既有 `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`（vitest 单文件）exit 0；对 5 个改动前端源文件运行 ESLint JSON，`no-undef` 计数 0 且 exit 0。
  - `r6`：Node 22 在 `frontend-mobile` 运行 `npm run smoke`（`render`/page-smoke 全量套件），exit 0。
  - `r7`：Node 22 在 `frontend-mobile` 运行 `npm run build:weapp`，并对 `dist-weapp/**/*.wxml`（排除 `base.wxml`）探针原生 HTML 交互/媒体标签命中 0；exit 0。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 小程序两阶段会员注册用例改为 #3162/#1924/#3006 现行口径 | `docs/cases/cases.md` | `bash scripts/verify-3553.sh r1` | fix commit 后干净工作树 | docs（Markdown 静态断言） | 小节含身份证正/反面必填、第二证件选填无类型/无介绍信、旧客户端字段接受并忽略、支付后回首页/个人中心可稍后实名、第二证件独立 second_doc 批次只写 id_photo_other_verified；旧「学生证豁免/reg_student_exempt/证件类型 Picker/学生证即可/强制人脸识别引导」全部 0 命中 | `docs/evidence/3553/R1-cases-doc.txt` |
| R2 押金差额档去掉推荐信，保留历史 internal 兼容说明 | `docs/cases/lease.md` | `bash scripts/verify-3553.sh r2` | fix commit 后干净工作树 | docs（Markdown 静态断言） | 两处零差额档行均写「实名 + 第二证件已审核 + ≥2 担保人 + 支付差额」且无「推荐信」；L1096-1097 历史说明仍在 | `docs/evidence/3553/R2-lease-doc.txt` |
| R3 FaceVerify 无证件照状态条改用身份证正反面文案（H5 + weapp 真实 render） | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/legacy-copy-3553.test.jsx` | `bash scripts/verify-3553.sh r3`（vitest + `@testing-library/react` render + waitFor） | `/users/me` 返回三槽证件照均为空、`id_verify_status:'none'`；H5 与 weapp 两种 env | H5 + weapp（jsdom 真实 render） | 两平台状态条均显示「⚠️ 请先上传身份证正反面照片」与「人脸识别前需先上传身份证正反面照片。」；页面不出现「学生证」；render fatal=0 | `docs/evidence/3553/R3-faceverify-copy.txt` |
| R4 轻量残留清理（死常量/死状态/旧注释）+ PC 历史介绍信只读 label render | `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-pc/src/pages/System/UserManagement.jsx` | `bash scripts/verify-3553.sh r4`（静态 grep + esbuild/Chromium DOM render） | 源码无死常量/死状态/旧注释；PC 详情返回历史 `intro_letter_url` 时点击「详情」打开详情 Modal | frontend-mobile + PC（Chromium 真实 DOM render） | 三个移动端源码不再含 `ID_TYPE_OPTIONS`/`otherPicked`/旧学生证注释；PC 详情 DOM 渲染「历史介绍信（只读）」且旧 label 0 命中；PC render fatal=0 | `docs/evidence/3553/R4-legacy-residuals.txt` |
| R5 i18n inventory 重建校验 + 既有 #3162 render 回归 + 改动文件 ESLint | `docs/ops/i18n-inventory.csv`、`docs/ops/i18n-inventory.md`、`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`、`frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-pc/src/pages/System/UserManagement.jsx` | `bash scripts/verify-3553.sh r5`（Node 22 build + verify + vitest render 回归 + ESLint JSON） | fix commit 后干净工作树（生成物已提交；重复 build 幂等） | docs 生成物 + frontend-mobile / frontend-pc | inventory build/verify exit 0、PARITY diff=0、SUPPLEMENTAL lost=0、旧 FaceVerify/UserManagement 文案不在 CSV；既有 second-doc #3162 render 测试 exit 0；ESLint no-undef=0 且 exit 0 | `docs/evidence/3553/R5-inventory-regression.txt` |
| R6 移动端 page-smoke 全量套件（含新 render 测试） | `scripts/verify-3553.sh` | `bash scripts/verify-3553.sh r6`（`cd frontend-mobile && npm run smoke`） | fix commit 后干净工作树，Node 22 | frontend-mobile（vitest render smoke） | `npm run smoke` exit 0（已包含 `render(` 级页面冒烟） | `docs/evidence/3553/R6-mobile-smoke.txt` |
| R7 weapp 构建通过且无原生 HTML 交互/媒体标签探针命中 | `scripts/verify-3553.sh` | `bash scripts/verify-3553.sh r7`（`cd frontend-mobile && npm run build:weapp` + wxml 探针） | fix commit 后干净工作树，Node 22 | weapp（Taro build + 产物探针） | `build:weapp` exit 0；`dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 标签命中 0（render 产物可达） | `docs/evidence/3553/R7-weapp-build.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 仓库真实 `docs/cases/cases.md` 的小程序两阶段会员注册小节；synthetic 旧口径文本夹具（内含学生证豁免/reg_student_exempt）验证检测器 | `bash scripts/verify-3553.sh r1` | `docs/evidence/3553/R1-cases-doc.txt` | `R1_SECTION_PRESENT=1` `R1_ID_PHOTO_REQUIRED=1` `R1_SECOND_DOC_OPTIONAL_NO_TYPE=1` `R1_OLD_CLIENT_FIELDS_IGNORED=1` `R1_NO_FORCE_FACE_VERIFY=1` `R1_SECOND_DOC_BATCH_NOTE=1` `R1_STUDENT_TERMS_ABSENT=1`；首行 provenance、末行 `RESULT: PASS` | 任一必需口径缺失 → 对应 token 0；小节残留「学生证豁免/reg_student_exempt/学生证」→ `R1_STUDENT_TERMS_ABSENT=0`；synthetic 旧文本夹具未被检出 → runner 失败 |
| R2 | 仓库真实 `docs/cases/lease.md`；synthetic 把「推荐信」放回零差额档行的负例夹具 | `bash scripts/verify-3553.sh r2` | `docs/evidence/3553/R2-lease-doc.txt` | `R2_ZERO_TIER_L336_OK=1` `R2_ZERO_TIER_L1075_OK=1` `R2_RECOMMEND_LETTER_ABSENT_IN_TIER=1` `R2_HISTORY_NOTE_KEPT=1`；末行 `RESULT: PASS` | 零差额档行仍含「推荐信」→ `R2_RECOMMEND_LETTER_ABSENT_IN_TIER=0`；缺「实名/第二证件已审核/担保人」任一 → 对应 `R2_ZERO_TIER_*_OK=0`；删掉历史说明 → `R2_HISTORY_NOTE_KEPT=0` |
| R3 | FaceVerify + `/users/me` stub（front/back/other 均空、id_verify_status=none）+ platform env 切换 H5/weapp；`render(` + `waitFor` | `bash scripts/verify-3553.sh r3`（vitest `from '@testing-library/react'`） | `docs/evidence/3553/R3-faceverify-copy.txt` | `R3_FACEVERIFY_H5_COPY_OK=1` `R3_FACEVERIFY_WEAPP_COPY_OK=1` `R3_FACEVERIFY_STUDENT_ABSENT=1` `R3_FACEVERIFY_RENDER_FATAL=0`；末行 `RESULT: PASS` | 回退旧文案「⚠️ 请先上传身份证或学生证照片」→ H5/weapp `*_COPY_OK=0` 且 `R3_FACEVERIFY_STUDENT_ABSENT=0`；页面 render 抛错 → `R3_FACEVERIFY_RENDER_FATAL>0` |
| R4 | 三个移动端源文件真实路径；PC UserManagement + api stub（列表 1 行顾客、detail 带历史 `intro_letter_url`）点击详情；esbuild + headless Chromium DOM | `bash scripts/verify-3553.sh r4`（真实 DOM render + 源码静态断言） | `docs/evidence/3553/R4-legacy-residuals.txt` | `R4_PROFILE_COMPLETE_RESIDUAL_ABSENT=1` `R4_EDIT_PROFILE_RESIDUAL_ABSENT=1` `R4_UPLOADER_COMMENT_RESIDUAL_ABSENT=1` `R4_PC_INTRO_READONLY_LABEL=1` `R4_PC_INTRO_OLD_LABEL_ABSENT=1` `R4_PC_RENDER_FATAL=0`；末行 `RESULT: PASS` | 任一死常量/旧注释残留 → 对应 `*_ABSENT=0`；PC label 未改 → `R4_PC_INTRO_READONLY_LABEL=0`/`R4_PC_INTRO_OLD_LABEL_ABSENT=0`；渲染异常 → `R4_PC_RENDER_FATAL>0` |
| R5 | fix commit 后干净工作树；生成器重建 inventory（保留 17 manual 行）；既有 second-doc-retired-3162 render 夹具；5 个改动前端文件 ESLint JSON | `bash scripts/verify-3553.sh r5`（Node 22 build/verify/vitest/ESLint） | `docs/evidence/3553/R5-inventory-regression.txt` | `R5_I18N_BUILD_EXIT=0` `R5_I18N_VERIFY_EXIT=0` `R5_I18N_PARITY_DIFF=0` `R5_I18N_SUPPLEMENTAL_LOST=0` `R5_I18N_STALE_COPY_ABSENT=1` `R5_LEGACY_PAGE_TEST_EXIT=0` `R5_ESLINT_EXIT=0` `R5_ESLINT_NO_UNDEF=0`；末行 `RESULT: PASS` | inventory 未刷新/parity 非 0/丢 manual 行/旧文案仍在 → 对应 token 非期望；既有 #3162 render 回归失败 → `R5_LEGACY_PAGE_TEST_EXIT!=0`；注入未定义变量 → `R5_ESLINT_NO_UNDEF>0` |
| R6 | fix commit 后干净工作树；Node 22；`frontend-mobile` 全量 vitest page-smoke（`npm run smoke`） | `bash scripts/verify-3553.sh r6` | `docs/evidence/3553/R6-mobile-smoke.txt` | `R6_MOBILE_SMOKE_EXIT=0`；末行 `RESULT: PASS`（render 套件全绿） | 任一 page-smoke 用例失败 → `R6_MOBILE_SMOKE_EXIT!=0` |
| R7 | fix commit 后干净工作树；Node 22；`frontend-mobile` Taro weapp build 产物 `dist-weapp/**/*.wxml` | `bash scripts/verify-3553.sh r7` | `docs/evidence/3553/R7-weapp-build.txt` | `R7_WEAPP_BUILD_EXIT=0` `R7_WEAPP_NATIVE_HTML_TAGS=0`；末行 `RESULT: PASS` | 构建失败 → `R7_WEAPP_BUILD_EXIT!=0`；产物 wxml 含原生 `div/span/img/button/input/textarea/p/select/a`（排除 base.wxml）→ `R7_WEAPP_NATIVE_HTML_TAGS>0` |

### Assertions

- headers：每份产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3553` 生成）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；runner 自检输出不得出现 `FAIL`、`ERROR`、`MISMATCH`、`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 `{R1_SECTION_PRESENT,R1_ID_PHOTO_REQUIRED,R1_SECOND_DOC_OPTIONAL_NO_TYPE,R1_OLD_CLIENT_FIELDS_IGNORED,R1_NO_FORCE_FACE_VERIFY,R1_SECOND_DOC_BATCH_NOTE,R1_STUDENT_TERMS_ABSENT}`；R2 `{R2_ZERO_TIER_L336_OK,R2_ZERO_TIER_L1075_OK,R2_RECOMMEND_LETTER_ABSENT_IN_TIER,R2_HISTORY_NOTE_KEPT}`；R3 `{R3_FACEVERIFY_H5_COPY_OK,R3_FACEVERIFY_WEAPP_COPY_OK,R3_FACEVERIFY_STUDENT_ABSENT,R3_FACEVERIFY_RENDER_FATAL}`；R4 `{R4_PROFILE_COMPLETE_RESIDUAL_ABSENT,R4_EDIT_PROFILE_RESIDUAL_ABSENT,R4_UPLOADER_COMMENT_RESIDUAL_ABSENT,R4_PC_INTRO_READONLY_LABEL,R4_PC_INTRO_OLD_LABEL_ABSENT,R4_PC_RENDER_FATAL}`；R5 `{R5_I18N_BUILD_EXIT,R5_I18N_VERIFY_EXIT,R5_I18N_PARITY_DIFF,R5_I18N_SUPPLEMENTAL_LOST,R5_I18N_STALE_COPY_ABSENT,R5_LEGACY_PAGE_TEST_EXIT,R5_ESLINT_EXIT,R5_ESLINT_NO_UNDEF}`；R6 `{R6_MOBILE_SMOKE_EXIT}`；R7 `{R7_WEAPP_BUILD_EXIT,R7_WEAPP_NATIVE_HTML_TAGS}`；不得出现计划外合同 token。
- language：用户可见文案逐字断言中文「⚠️ 请先上传身份证正反面照片」「人脸识别前需先上传身份证正反面照片。」「历史介绍信（只读）」；旧「学生证」「介绍信（学生作为第二证件需上传）」零命中。
- derived values：R1 全部 token=1；R2 全部 token=1；R3 前三个=1、fatal=0；R4 前五个=1、fatal=0；R5 `*_EXIT=0`、`PARITY_DIFF=0`、`SUPPLEMENTAL_LOST=0`、`*_ABSENT=1`、`NO_UNDEF=0`；R6 exit=0；R7 两个=0 除 build=0。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 仅在 tracked 产品/文档变更时判真；排除 `docs/evidence/3553` 与 `tmp`）；生成物重建须幂等（已提交后重跑无 diff）。
- negative：R1/R2 synthetic 旧文本必须被检测器判 FAIL（fixture 负例自检）；R3/R4 旧文案出现即对应 `ABSENT=0`；R5 parity/supplemental/ESLint 任一非 0 即 FAIL；R6 任一 smoke 用例失败即 exit 非 0；R7 原生 HTML 标签命中 >0 即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3553.sh r1` | `docs/evidence/3553/R1-cases-doc.txt` | `R1_SECTION_PRESENT=1` `R1_ID_PHOTO_REQUIRED=1` `R1_SECOND_DOC_OPTIONAL_NO_TYPE=1` `R1_OLD_CLIENT_FIELDS_IGNORED=1` `R1_NO_FORCE_FACE_VERIFY=1` `R1_SECOND_DOC_BATCH_NOTE=1` `R1_STUDENT_TERMS_ABSENT=1` | 同左 | 任一必需口径缺失或小节残留学生证豁免/`reg_student_exempt`/学生证即可/证件类型 Picker → 对应 token 为 0 或 synthetic 旧文本未被检出即 FAIL | dev |
| R2 | `bash scripts/verify-3553.sh r2` | `docs/evidence/3553/R2-lease-doc.txt` | `R2_ZERO_TIER_L336_OK=1` `R2_ZERO_TIER_L1075_OK=1` `R2_RECOMMEND_LETTER_ABSENT_IN_TIER=1` `R2_HISTORY_NOTE_KEPT=1` | 同左 | 零差额档行仍要求推荐信或缺少实名/第二证件已审核/担保人 → 对应 token 为 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3553.sh r3` | `docs/evidence/3553/R3-faceverify-copy.txt` | `R3_FACEVERIFY_H5_COPY_OK=1` `R3_FACEVERIFY_WEAPP_COPY_OK=1` `R3_FACEVERIFY_STUDENT_ABSENT=1` `R3_FACEVERIFY_RENDER_FATAL=0` | 同左 | 回退旧文案或页面出现「学生证」→ `*_COPY_OK=0`/`STUDENT_ABSENT=0`；render 抛错 → `RENDER_FATAL>0` 即 FAIL | dev |
| R4 | `bash scripts/verify-3553.sh r4` | `docs/evidence/3553/R4-legacy-residuals.txt` | `R4_PROFILE_COMPLETE_RESIDUAL_ABSENT=1` `R4_EDIT_PROFILE_RESIDUAL_ABSENT=1` `R4_UPLOADER_COMMENT_RESIDUAL_ABSENT=1` `R4_PC_INTRO_READONLY_LABEL=1` `R4_PC_INTRO_OLD_LABEL_ABSENT=1` `R4_PC_RENDER_FATAL=0` | 同左 | 死常量/死状态/旧注释或旧 PC label 残留 → 对应 `ABSENT=0`；PC DOM render 失败 → `RENDER_FATAL>0` 即 FAIL | dev |
| R5 | `bash scripts/verify-3553.sh r5` | `docs/evidence/3553/R5-inventory-regression.txt` | `R5_I18N_BUILD_EXIT=0` `R5_I18N_VERIFY_EXIT=0` `R5_I18N_PARITY_DIFF=0` `R5_I18N_SUPPLEMENTAL_LOST=0` `R5_I18N_STALE_COPY_ABSENT=1` `R5_LEGACY_PAGE_TEST_EXIT=0` `R5_ESLINT_EXIT=0` `R5_ESLINT_NO_UNDEF=0` | 同左 | inventory verify/parity/supplemental 非 0 或旧文案仍在或既有 #3162 render 回归失败或 ESLint no-undef 非 0 → 对应 token 非期望即 FAIL | dev |
| R6 | `bash scripts/verify-3553.sh r6` | `docs/evidence/3553/R6-mobile-smoke.txt` | `R6_MOBILE_SMOKE_EXIT=0` | 同左 | `npm run smoke`（render 套件）任一用例失败 → `R6_MOBILE_SMOKE_EXIT` 非 0 即 FAIL | dev |
| R7 | `bash scripts/verify-3553.sh r7` | `docs/evidence/3553/R7-weapp-build.txt` | `R7_WEAPP_BUILD_EXIT=0` `R7_WEAPP_NATIVE_HTML_TAGS=0` | 同左 | `build:weapp` 非 0 或产物 wxml 命中原生 HTML 交互/媒体标签 → 对应 token 非 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3553/R1-cases-doc.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3553/R2-lease-doc.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3553/R3-faceverify-copy.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3553/R4-legacy-residuals.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3553/R5-inventory-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3553/R6-mobile-smoke.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3553/R7-weapp-build.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3553/pre-ready-3553.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：① `.git` HEAD = `origin/develop` @ `8ceb79046`（本轮只读 `git fetch origin --prune` 后核对）；② 现行产品口径 = `docs/spec/features.md:18,35-36,316-319`、`docs/spec/ui/ui.md:826-846`、`docs/cases/id-photos.md:275-282,470-480,510-535`、#3162/#1924/#3006/#2311/#3161 决策；③ 源码现状 = `git grep -n` 定位的上述 7 处残留（第 1 节表）；④ i18n 生成器 = `scripts/i18n-inventory-build.mjs`（保留 manual 行）+ `scripts/i18n-inventory-verify.mjs`。
- **差异核对（开工即做）**：`git fetch origin --prune` 后逐文件核对 `git show origin/develop:<path>`；若 HEAD 已包含等价修复或关键旧文案已消失，停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。重建 inventory 前确认现有 `docs/ops/i18n-inventory.csv` 中 `source=manual` 行数为 17 且 `verify --supplemental` 在重建后 lost=0；若生成器行为变化导致丢 manual 行，停止并回 Architect，不手改生成物。
- **损坏输入拒绝规则**：文档静态断言不得用 `grep -c` 返回 0/1 时把空节误判通过（必须先断言小节提取非空、行数 ≥ 最小阈值）；synthetic 负例夹具必须被检出，否则 runner 自身判 FAIL；渲染测试中 Chromium 缺失 → exit 2 基础设施错误，不得当 PASS；ESLint JSON 解析失败 → `NO_UNDEF=999` 判 FAIL；inventory 校验 `RESULT: FAIL` 或 parity 输出缺失 → 判 FAIL；所有命令 exit 非 0 不得吞掉。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3553/plan.md --lint-plan` 与 `--checklist`；`bash ~/.config/opencode/scripts/plan-lint.sh --issue 3553 --require-gate-artifact docs/evidence/3553/plan.md`（accept 时会再跑）。Node 22 路径在 runner 内自动探测（`~/.nvm/versions/node/v22.*/bin`）；`frontend-mobile/node_modules` 缺失时 `ensure_frontend_deps` 复用主工作树；`scripts/verify-3553.sh` 必须 `source scripts/verify-lib.sh` 并用 `verify_lib_finish 3553` 收尾；重命令（vitest、npm smoke/build:weapp、esbuild+Chromium）经 `heavy-run.sh --scope host` 单条持锁。
- **静态扫描盲区**：`grep` 只能证源码注释/常量/文案文本，不代替 R3/R4 的真实 render；`i18n-extract` 的 AST 盲区（三元字面量）由生成器既有 manual/三元行兜底，本单不新增抽取器逻辑；`docs/cases/cases.md` 提取按小节标题而非固定行号（文件行号随编辑漂移）；`docs/cases/lease.md` 两处行号按内容锚定（`deposit_reduced` + `显式零差额档`）而非绝对行号。
- **核心文档一致性扫描**：按 `AGENTS.md ## Core Documents` 核对 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md` 等——本单不改变 #3162/#1924/#3161/#3006 语义，仅清理过时用例/文案使其回归既有核心文档口径，不修改任何核心文档，无冲突、无需 `## Core Update`；`docs/cases/cases.md` 与 `docs/cases/lease.md` 为非核心用例文档，`docs/ops/i18n-inventory.*` 为生成型清单。
- **检查模块执行**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `core-doc-check` / `core-update-audit`；未选中模块已按头部 `SKIP:CHECK_NOT_SELECTED` 记录；无 `WARN:CHECK_UNKNOWN_TAG`（传入 tags 均为已注册 `doc,ui`）。
- **light/heavy 说明**：`/analyze` 未执行 go test/build、npm、make、pre-ready 或 worktree；R1–R7 在 `/work` 由 heavy 结点执行（重命令经 `heavy-run.sh --scope host`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 文档语义权威为 `target_semantics`：#3162/#1924/#3006/#2311/#3161 现行口径；历史旧口径只做清理，不得写回文档为现行规则 | Architect（本单） | `docs/spec/features.md` / `docs/spec/ui/ui.md` §2.6.1 / `docs/cases/id-photos.md` 与 `docs/spec/api/api.md:3603,5680-5684` 已定义；Issue 明确「不改变 #3162 现行语义」 | 若发现文档与核心 spec 有未覆盖的新冲突 → 回 Architect 补 `## Core Update`，未锁定前不得实现 |
| D-2 `docs/ops/i18n-inventory.{csv,md}` 在本单按 Issue 要求重建并提交生成物（接受基线滞后导致的机械 diff） | Architect（本单） | 生成器正常重建保留 17 条 manual 行，`--parity --check-supplemental --check-md` 通过；只改生成物不手改 | 若审计要求 inventory 另立机械波次 → 由 Architect 改计划；本单 Out of Scope 已说明不手改 |
| D-3 `IdPhotoUploader.jsx` 旧注释随同清理（Issue 第 4 节允许同轮扫描残留，注释与 #3162 冲突，不改运行时行为） | Architect（本单） | 仅注释改动，R5 ESLint + R6 smoke 保证无行为回归 | 若审计认为超出范围 → 记录保留原因，不在本单改业务逻辑 |
| D-4 不翻转既有断言：`second-doc-retired-3162.test.jsx` / `verify-3162*` 既有断言保持通过（仅可能新增 R3/R4 测试与 PC 3553 DOM 脚本） | Architect（本单） | 既有测试期望未被本单文案/常量清理破坏；R5/R6 实测 exit 0 | 若既有测试因清理失败且断言与新口径冲突 → 按 `plan_gap` 回 Architect，禁止静默改断言 |
| D-5 只清理本单列举及同源 #3162 残留；历史订单推荐信展示、locale 旧 key、errorMessage 测试历史消息样本等不顺手改 | Architect（本单） | Issue「不处理前端/移动端其他 unrelated 旧文案」；历史展示为兼容语义 | 若审计要求扩大范围 → 另立 Follow-up，不静默扩张 |
| D-6 验证用真实 render/DOM 与生成器校验，不用纯 grep 代替 UI 文案证据 | Architect（本单） | R3 用 `render(` + `@testing-library/react`；R4 PC 用 esbuild + headless Chromium 真实 DOM；Chromium 缺失 exit 2 不当 PASS | 若环境缺 Chromium → `/work` 记基础设施阻塞（exit 2），不得降级为 static PASS |

## Out of Scope

- 不改 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md` 等核心文档的 #3162/#1924/#3161 现行语义（仅引用既有口径）。
- 不改后端审核/注册/押金/人脸核身逻辑与数据库结构、API 契约；不恢复第二证件类型选择、介绍信、推荐信、学生证豁免。
- 不处理 #3518 的产品口径裁定（维持 `needs-owner`）。
- 不手改 `docs/ops/i18n-inventory.{csv,md}`（只由 `scripts/i18n-inventory-build.mjs` 生成）；不改历史 `docs/evidence/**` 快照（包括 #3160/#3162/#3548 等历史 plan/evidence）。
- 不改 `docs/cases/lease.md:1096-1097` 的历史 internal 兼容说明；不改历史订单/旧客户端兼容语义（含 `recommendation_letter` 历史只读展示、OrderDetail/OrderPayment 的旧推荐信字段展示）。
- 不改 `frontend-mobile/src/i18n/locales/zh-CN.json` 的既有旧 key、`errorMessageResolution.test.mjs` 的 40912 历史消息样本、`scripts/verify-3162*.sh|mjs` 既有验证器。
- 不做预发布部署/真实微信环境验证（本地 render + build + 文档静态证据覆盖本单）。

### Files（变更文件清单）

实现与文档：

- `docs/cases/cases.md`
- `docs/cases/lease.md`
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/src/components/IdPhotoUploader.jsx`
- `frontend-pc/src/pages/System/UserManagement.jsx`
- `docs/ops/i18n-inventory.csv`
- `docs/ops/i18n-inventory.md`

测试与证据脚本：

- `frontend-mobile/scripts/page-smoke/legacy-copy-3553.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`（既有回归，不修改断言，仅 R5 复跑）
- `scripts/verify-3553.sh`
- `scripts/verify-3553.mjs`

证据产物：

- `docs/evidence/3553/plan.md`
- `docs/evidence/3553/R1-cases-doc.txt`
- `docs/evidence/3553/R2-lease-doc.txt`
- `docs/evidence/3553/R3-faceverify-copy.txt`
- `docs/evidence/3553/R4-legacy-residuals.txt`
- `docs/evidence/3553/R5-inventory-regression.txt`
- `docs/evidence/3553/R6-mobile-smoke.txt`
- `docs/evidence/3553/R7-weapp-build.txt`
- `docs/evidence/3553/evidence.json`
- `docs/evidence/3553/pre-ready-3553.json`

### Workload

- Size: M
- Basis: 7 个文档/前端文件（2 份用例文档 + 5 个前端源码仅文案/注释/死常量清理）+ 2 份生成型清单重建 + 1 个新 vitest render 测试 + 1 个 PC DOM 验证脚本 + 1 个 7 行证据 runner；无后端逻辑、无 migration、无外部依赖；风险集中在 UI 文案真实 render 与生成物幂等。
- Confidence: high

## Dependencies

Dependencies: none

## 被翻转的既有断言

无既有断言翻转。`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx` 的类型选择/介绍信/保存字段/前置提示断言保持原样并由 R5 复跑；`scripts/verify-3162-pc.mjs` 与 `scripts/verify-3162.sh` 不改动；新增的 R3/R4 仅新增现行文案与旧文案缺失断言，`i18n-inventory` 为脚本重建。FaceVerify 旧文案本身无既有测试断言它必须存在。

*Model: deepseek/deepseek-flash*

