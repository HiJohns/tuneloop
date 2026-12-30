## Accepted Plan (Rev 1)

Issue: #3826 — [UX][PC] 实名核身审核队列改版：表格单一「开始审核」按钮，弹窗内通过/拒绝（拒绝再弹驳回框）
Checks-Index: v1
Tags: enhancement, frontend-pc, size:M

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,size:M,frontend-pc" --files "frontend-pc/src/pages/admin/face-review/index.jsx,frontend-pc/src/components/FaceReviewModals.jsx,frontend-pc/src/utils/faceReviewKind.js,frontend-pc/tests/faceReviewStart-3826.test.mjs,frontend-pc/tests/faceReviewKind.test.mjs,frontend-pc/tests/faceReviewWiring-3298.test.mjs,scripts/verify-3826-ui.mjs,scripts/verify-3826.sh,docs/cases/id-photos.md,docs/spec/ui/ui.md,docs/evidence/3826/plan.md,docs/evidence/3826/R1-frontend-unit.txt,docs/evidence/3826/R2-review-flow-dom.txt,docs/evidence/3826/R3-pc-build.txt,docs/evidence/3826/R4-docs.txt,docs/evidence/3826/evidence.json,docs/evidence/3826/pre-ready-3826.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG size:M`、`WARN:CHECK_UNKNOWN_TAG frontend-pc`（标签/工作量/项目标识，不是 checks 模块，登记于 Decision Lock D5，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：本单不新增/修改 API 端点、请求体、数据库模型或权限；无跨端；纯前端交互改版，角色×状态控件对照见 §1.4，真实 DOM 由 R2 覆盖，历史/权限/审计不改；`core-doc-check` / `core-update-audit` 已在下方 `[Core Update Required]` 内联核对。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `plan-lint.sh`；未运行 `node` / `npm` / `eslint` / `vite build` / `go build` / `go test`、全量 pre-ready，未创建 worktree；行级执行与真实 DOM 证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性**：`[Core Update Required]` — Owner 强制「文档先行」，本单先更新 `docs/cases/id-photos.md` 与核心文档 `docs/spec/ui/ui.md` §2.6.2c（审核队列章节），再改前端代码；`README.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md` 与本单交互改版无冲突且无契约变化，不改。

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.6.2c 写「操作：「通过」/「驳回」」「**通过操作**：弹出通过对话框」；行内两按钮、通过/驳回各弹一个框 | 改写为 #3826 流程：队列行内**仅一个「开始审核」按钮**（`data-testid="queue-start-review"`，无行内「通过」「驳回」）；点「开始审核」打开审核对话框（展示既有全部资料：证件照对照、自拍图/视频、未采录 5 项输入或已采录只读摘要、姓名一致确认勾选、`second_doc` 只读类型与最近核身素材）；审核对话框底部提供「拒绝」「通过」两个按钮——「通过」保留既有门控（注册核身姓名勾选默认未勾选且未勾选禁用、未采录 5 项必填、`second_doc` 无姓名确认）并直接提交通过；「拒绝」再弹出既有驳回对话框（驳回对话框叠在审核对话框之上，取消驳回回到审核对话框，确认驳回成功后关闭两层并刷新队列）；驳回类型/文案/历史/权限/审计/状态口径不变 | 用户可见审核交互改版必须有设计规格，否则审计无法判定按钮门控与弹层顺序 |
| `docs/cases/id-photos.md` | P-04 seq 12 的 `controls` 仍写行内「通过按钮」「驳回按钮」；无「开始审核」流程用例 | seq 12 更新 `controls` 为行内唯一「开始审核」+ 审核对话框「通过」「拒绝」+ 驳回弹窗；新增「## 实名审核队列审核交互（#3826）」章节，描述「开始审核 → 弹窗内通过/拒绝 → 拒绝弹驳回框」、取消驳回返回审核框、通过门控与 `second_doc` 规则保持、历史/权限/审计不变；保留 #1807/#3298/#3547/#3560/#3603/#3604 既有语义 | Owner 强制文档先行，用例须与实际控件一一对应 |

## 0. 现状核对（只读，baseline `origin/develop`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | PC 实名审核队列表格「操作」列渲染两个按钮：`通过`（`onClick={() => setApproving(record)}`）、`驳回`（`onClick={() => setReviewing(record)}`） | `frontend-pc/src/pages/admin/face-review/index.jsx:219-238` | 需收敛为行内单一「开始审核」按钮；点它打开审核对话框 |
| F2 | `FaceReviewApproveModal` 是当前唯一展示全部资料的审核对话框：标题 `faceReviewApproveTitle(record)`、`okText="确认通过"`、`onOk={handleOk}`、`onCancel={onCancel}`，内容包含证件照对照/自拍素材/未采录 5 项输入或已采录只读摘要/姓名一致确认勾选/`second_doc` 只读类型与最近核身素材 | `frontend-pc/src/components/FaceReviewModals.jsx:123-330`（title:181，okText:182） | 复用作审核对话框：标题改为中性审核标题，底部改为「拒绝」「通过」两个按钮，保留全部资料与通过门控 |
| F3 | `FaceReviewRejectModal` 已实现结构化驳回弹窗（5 类选项；`second_doc` 2 类；仅 `other` 必填原因；`okText="确认驳回"`） | `frontend-pc/src/components/FaceReviewModals.jsx:332-423` | 复用为第二层驳回对话框，不改其字段/文案/校验语义 |
| F4 | 页面状态：`approving`（当前通过/审核记录）与 `reviewing`（当前驳回记录）；`handleApprove` 成功后 `setApproving(null)` 并 `fetchQueue()`；`handleReject` 成功后 `setReviewing(null)` 并 `fetchQueue()` | `frontend-pc/src/pages/admin/face-review/index.jsx:25-30,95-130` | 需扩展 reject 成功同时关闭审核对话框（`setApproving(null)`），reject 取消只关闭驳回框（保留审核框） |
| F5 | 标题工具：`faceReviewApproveTitle` 返回「通过实名核身审核/通过身份证复审/通过第二证件复审」，`faceReviewRejectTitle` 返回「驳回…」 | `frontend-pc/src/utils/faceReviewKind.js:17-29` | 审核对话框标题改为中性「审核实名核身/审核身份证复审/审核第二证件复审」（新 `faceReviewReviewTitle`）；驳回标题不变 |
| F6 | 通过门控/载荷单一来源：`canSubmitApprove` / `buildApprovePayload`（注册核身必须勾选 `name_matches_id_card: true`，未采录补 5 项；`second_doc` 无确认无类型），驳回校验 `validateRejectForm` / `buildRejectPayload`（kind=second_doc 仅 2 项） | `frontend-pc/src/utils/faceReviewCheck.js`；`frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`faceReviewSecondDoc-3604.test.mjs`、`faceReviewCheck-3547.test.mjs` | 保持不变并回归；页面不内联 payload 字段 |
| F7 | 现有队列列表/审核历史/权限（`SysPermUserUpdate`）/状态文案/审计留痕均由既有后端与页面列定义承担，本单不改 | `frontend-pc/src/pages/admin/face-review/index.jsx`、`backend/handlers/face_review.go`、`backend/main.go:381-385` | 保持不变；无 API/DB/权限变化 |
| F8 | `frontend-pc/tests/faceReviewKind.test.mjs` 断言旧 `faceReviewApproveTitle`「通过…」；`frontend-pc/tests/faceReviewWiring-3298.test.mjs` 用正则要求页面引用 `<FaceReviewApproveModal` | `frontend-pc/tests/faceReviewKind.test.mjs:37-41`、`frontend-pc/tests/faceReviewWiring-3298.test.mjs:35` | 随语义更名同步翻转，见「既有旧断言翻转清单」 |

## 1. 目标交互（角色 × 状态 × 控件）

### 1.4 控件 ↔ 操作对照

| 角色 | 状态 | 可做操作 | 控件（真实可点） | 结果 |
|---|---|---|---|---|
| 平台员工/系统管理员（`SysPermUserUpdate`） | 有待审批次 | 发起审核 | 行内唯一按钮「开始审核」`data-testid="queue-start-review"` | 打开审核对话框（标题按 kind），展示全部审核资料 |
| 同上 | 审核对话框（注册核身已采录） | 直接通过 | 对话框「通过」`data-testid="approve-submit"`；未勾选「我已核对：身份证上的姓名与上方姓名一致」时禁用 | 勾选后点击 → `POST /api/admin/face-review/:id` `{action:'approve', name_matches_id_card:true}`，关闭对话框并刷新队列 |
| 同上 | 审核对话框（注册核身未采录） | 补录并直接通过 | 5 项输入 + 勾选框 +「通过」；5 项缺失/证号格式错/未勾选均禁用并提示 | 表单合法且勾选后点击 → 载荷含 5 项 + `name_matches_id_card:true` |
| 同上 | 审核对话框（`second_doc`） | 直接通过 | 「通过」无需姓名确认（既有规则），展示第二证件照/只读类型/最近核身素材 | 点击 → `{action:'approve'}`，关闭并刷新 |
| 同上 | 审核对话框 | 拒绝 | 对话框「拒绝」`data-testid="review-reject"` | 弹出既有驳回对话框（叠在审核框上方）；审核框保留在下方 |
| 同上 | 驳回对话框 | 取消 | 驳回弹窗「取消」 | 仅关闭驳回框，回到审核对话框 |
| 同上 | 驳回对话框 | 确认驳回 | 驳回类型选择（注册/身份证 5 类，`second_doc` 2 类）+ 原因（仅 `other` 必填）+「确认驳回」 | `{action:'reject', reject_code, reason}`，成功后关闭两层对话框并刷新队列 |
| 同上 | 审核历史/待审核列表/权限 | 查看/筛选/查看详情 | 既有控件 | 文案、列表、权限、审计留痕不变 |

## 2. 实施步骤

### D1 文档先行（必须先于代码修改）

1. 更新 `docs/spec/ui/ui.md` §2.6.2c（及 §2.21.2 若需引用同一交互口径）：
   - 明确行内唯一「开始审核」按钮、审核对话框双层交互与按钮门控；保留原有照片分组、认证对象列、通过确认、驳回类型/文案、历史详情、权限与隐私边界段落（仅改写与之冲突的「操作：「通过」/「驳回」」「弹出通过对话框」表述）。
   - 明确历史/权限/审计/状态文案不变；前置门禁与审核后媒体删除不在本页本单范围。
2. 更新 `docs/cases/id-photos.md`：
   - P-04 seq 12 的 `action` 行保持既有文案前缀（兼容历史锚点），更新 `controls` 为行内唯一「开始审核」、审核对话框「通过」/「拒绝」、驳回类型选择与确认驳回；`displays` 保持现有（如需补「审核对话框展示全部审核资料」）。
   - 新增 `## 实名审核队列审核交互（#3826）` 章节，写清：表格行内仅「开始审核」；点开审核对话框（展示全部资料）；框内「通过」直接通过（保留姓名一致勾选/未采录 5 项/`second_doc` 无确认/载荷校验）；框内「拒绝」再弹驳回对话框（取消返回审核对话框、确认驳回成功后关闭两层）；列表/历史/状态文案/权限/审计不变。
3. 文档完成后按 D2 改代码（同一 `/work` 提交内可保持「文档先改、再改代码」的编辑顺序）。

### D2 前端实现

- `frontend-pc/src/utils/faceReviewKind.js`：
  - 新增 `faceReviewReviewTitle(record)`：`identity` →「审核身份证复审」；`second_doc` →「审核第二证件复审」；其余（含 null/空/未知）→「审核实名核身」。
  - 移除/替换不再使用的 `faceReviewApproveTitle`（同步翻转既有测试）；`faceReviewRejectTitle` 保持「驳回…」不变。
- `frontend-pc/src/components/FaceReviewModals.jsx`：
  - 将 `FaceReviewApproveModal` 更名为/复用为 `FaceReviewReviewModal`（导出），props 增加 `onReject`；内部表单状态/门控/载荷生成/资料展示全部保持既有逻辑（引用 `canSubmitApprove` / `buildApprovePayload`，确认态只来自 Checkbox `onChange`）。
  - 根节点 `data-testid="review-modal"`；标题 `faceReviewReviewTitle(record)`；`Modal` 使用自定义 `footer`（或等价受控按钮）：
    - 「拒绝」按钮：`data-testid="review-reject"`，`onClick={onReject}`，`submitting` 时禁用；不触发通过/关闭审核框。
    - 「通过」按钮：`data-testid="approve-submit"`，文本「通过」，`loading={submitting}`，`disabled={!gate.ok}`，`onClick={handleOk}`；不保留旧文本「确认通过」。
  - Modal 的 X/ESC/遮罩关闭仍走 `onCancel` 关闭审核对话框；不得把 X 关闭误接到「拒绝」。
  - `FaceReviewRejectModal` 保持不变（标题/选项/校验/载荷/按钮文案不变）。
- `frontend-pc/src/pages/admin/face-review/index.jsx`：
  - 队列表格「操作」列仅渲染一个按钮「开始审核」（`data-testid="queue-start-review"`，`onClick={() => setApproving(record)}`）；删除行内「通过」「驳回」按钮及不再使用的图标 import。
  - 渲染 `<FaceReviewReviewModal open={!!approving} record={approving} submitting={submitting} onSubmit={handleApprove} onReject={() => setReviewing(approving)} onCancel={() => setApproving(null)} />`（或等价受控回调；审核框打开时点拒绝把当前 record 写入 `reviewing` 并保留 `approving`）。
  - `handleApprove`：成功后 `setApproving(null)`（并确保 `reviewing` 为空）并 `fetchQueue()`；载荷仍由 modal/ util 生成，页面不内联 `name_matches_id_card` 字面量。
  - `handleReject`：成功后同时 `setReviewing(null)` 与 `setApproving(null)` 并 `fetchQueue()`；失败保持驳回框与审核框状态可重试。
  - `<FaceReviewRejectModal ... onCancel={() => setReviewing(null)} />`：取消只关闭驳回框，审核框仍保留当前 record。
  - 不改权限、路由、列定义、历史 Tab、API 调用签名。
- `frontend-pc/tests/faceReviewKind.test.mjs`：按「既有旧断言翻转清单」更新标题断言。
- `frontend-pc/tests/faceReviewWiring-3298.test.mjs`：更新弹窗组件引用判据为 `<FaceReviewReviewModal`，保持「页面经 util 生成载荷、确认态只来自 Checkbox」断言不变。

### D3 测试与验证脚本

- 新增 `frontend-pc/tests/faceReviewStart-3826.test.mjs`（`node --test`，无 DOM；输出 `FR3826_*` token 供 R1 汇总）：
  - `faceReviewReviewTitle` 真值表：registration/identity/second_doc/null/空/未知；旧「通过…」文案不得作为审核框标题（`FR3826_TITLE_REGISTRATION=1`、`FR3826_TITLE_IDENTITY=1`、`FR3826_TITLE_SECOND_DOC=1`、`FR3826_TITLE_NULL_FALLBACK=1`）。
  - 源码接线断言：页面队列表格操作列只有一个「开始审核」按钮且不出现行内「通过」「驳回」按钮；审核对话框同时渲染「拒绝」「通过」且 `approve-submit` 仍绑定 `disabled={!gate.ok}`；页面 `onReject` 把当前 `approving` 传给 `setReviewing`；驳回取消只清 `reviewing`（`FR3826_WIRING_START_BUTTON=1`、`FR3826_WIRING_REVIEW_BUTTONS=1`、`FR3826_WIRING_REJECT_CALLBACK=1`、`FR3826_WIRING_CANCEL_KEEPS_REVIEW=1`）。
  - 注入负例（真实改变判据结果）：向页面源码注入旧的两个行内按钮 → 判据判红（`FR3826_NEG_ROW_TWO_BUTTONS_RED=1`）；向 modal 源码去掉 `onReject`/拒绝按钮 → 判据判红（`FR3826_NEG_REJECT_BUTTON_MISSING_RED=1`）。
  - 退出码与输出全绿才计 1；任何断言失败 node 退出非 0。
- 新增 `scripts/verify-3826-ui.mjs`（沿用 `verify-3548.mjs` 的 esbuild + headless Chromium `--dump-dom` 方案；Chromium 缺失 `CHROMIUM_NOT_FOUND` exit 2，不得 SKIP）：
  - 渲染真实 `FaceReviewPage` + `MemoryRouter`，stub `fetch`：GET `/api/admin/face-review/queue` 返回 4 条 pending（`registration` 未采录/已采录、`identity`、`second_doc`），POST `/api/admin/face-review/:id` 记录 `SUBMISSIONS` 并返回 `{code:20000, data:{}}`，统计 queue GET 次数；`GET .../history` 返回空列表。
  - 断言输出：
    - `FR3826_DOM_ROWS_RENDERED=4`；每行操作列仅一个「开始审核」按钮且无行内「通过」「驳回」按钮 → `FR3826_DOM_ROW_ONLY_START_REVIEW=1`；
    - 点 `registration` 行「开始审核」→ 审核框标题「审核实名核身」、2 张证件照、自拍素材、姓名勾选框默认未勾选、「通过」禁用、「拒绝」可见且无「确认通过」→ `FR3826_DOM_REVIEW_MODAL_TITLE_REG=1`、`FR3826_DOM_REVIEW_SHOWS_MATERIALS=1`、`FR3826_DOM_CHECKBOX_DEFAULT_UNCHECKED=1`、`FR3826_DOM_APPROVE_DISABLED_WITHOUT_CONFIRM=1`；
    - 对已采录行勾选勾选框 →「通过」可用，点击 → POST 载荷 `{action:'approve', name_matches_id_card:true}`，对话框关闭、队列刷新 → `FR3826_DOM_APPROVE_ENABLED_AFTER_CONFIRM=1`、`FR3826_DOM_APPROVE_PAYLOAD_OK=1`、`FR3826_DOM_MODALS_CLOSE_AFTER_ACTION=1`、`FR3826_DOM_QUEUE_REFRESHED=1`；
    - 对未采录行：打开审核框，仅勾选不填 5 项时「通过」仍禁用；填 5 项 + 勾选后点击 → 载荷含 `real_name`/`id_card_no`/`id_card_expire`/`id_card_authority`/`id_card_address` + `name_matches_id_card:true` → `FR3826_DOM_UNCOLLECTED_PAYLOAD_OK=1`；
    - 对 `identity` 行打开审核框 → 标题「审核身份证复审」，`FR3826_DOM_REVIEW_MODAL_TITLE_IDENTITY=1`；
    - 对 `second_doc` 行打开审核框 → 标题「审核第二证件复审」、无姓名勾选框、通过可用 → `FR3826_DOM_REVIEW_MODAL_TITLE_SECOND=1`、`FR3826_DOM_SECOND_DOC_NO_CONFIRM=1`；点「拒绝」→ 驳回框打开且审核框仍在 DOM（叠层）→ `FR3826_DOM_REJECT_OPENS_FROM_REVIEW=1`；展开驳回类型数=2（第二证件语义，无身份证文案）→ `FR3826_DOM_REJECT_OPTIONS_SECOND_DOC=2`；点取消 → 驳回框关闭、审核框仍在 → `FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW=1`；再次点拒绝、选 `id_photo_unclear`、点确认驳回 → POST `{action:'reject', reject_code:'id_photo_unclear', reason:''}`、两层关闭、队列刷新 → `FR3826_DOM_REJECT_PAYLOAD_OK=1`；
    - 对 `registration` 行点「拒绝」→ 展开选项数=5 → `FR3826_DOM_REJECT_OPTIONS_REG=5`，取消返回审核框；
    - `FR3826_DOM_NO_JS_ERRORS=1`（`ERRORS.length===0`）；
    - 植入副本负例：复制页面源码并改回旧「通过」「驳回」行内双按钮生成 `frontend-pc/src/pages/admin/__plant_3826_face_review.jsx`，同样渲染后同一判据识别到行内双按钮 → `FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED=1`（并清理植入文件）。
  - 脚本任一断言失败 exit 1；全部通过 exit 0；`VERIFY_OUT` 写测量 JSON。
- 新增 `scripts/verify-3826.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3826`；末行 `verify_lib_finish 3826`；支持 `r1|r2|r3|r4`；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22 探测；产物仅写 `docs/evidence/3826/R*.txt`）：
  - `r1`：`cd frontend-pc && heavy node --test tests/faceReviewStart-3826.test.mjs tests/faceReviewKind.test.mjs tests/faceReviewCheck-3298.test.mjs tests/faceReviewCheck-3547.test.mjs tests/faceReviewSecondDoc-3604.test.mjs tests/faceReviewTarget-3603.test.mjs tests/faceReviewWiring-3298.test.mjs`；采集 `FR3826_*` token；统计通过测试文件数 `FR3826_REGRESSION_FILES_PASSED=7`；输出 `R1_EXIT=0`。
  - `r2`：`heavy node scripts/verify-3826-ui.mjs flow`；采集全部 `FR3826_DOM_*` token；输出 `R2_EXIT=0`（Chromium 缺失 rc=2 → 该行 exit 2，不得判 PASS）。
  - `r3`：`cd frontend-pc && heavy node node_modules/eslint/bin/eslint.js src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx src/utils/faceReviewKind.js tests/faceReviewStart-3826.test.mjs --format json` 捕获 exit 与 `no-undef` 计数（期望 0）+ `heavy node node_modules/vite/bin/vite.js build` 期望 exit 0；输出 `FR3826_ESLINT_EXIT=0`、`FR3826_ESLINT_NO_UNDEF=0`、`FR3826_PC_BUILD_EXIT=0`、`R3_EXIT=0`。
  - `r4`：静态文档锚点检查 `docs/spec/ui/ui.md` 与 `docs/cases/id-photos.md` 包含 `#3826`、`开始审核`、审核对话框「拒绝」「通过」、驳回弹窗/历史权限不变锚点；输出 `FR3826_DOC_UI_FLOW=1`、`FR3826_DOC_CASES_FLOW=1`、`FR3826_DOC_SCOPE_KEPT=1`、`R4_EXIT=0`。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3826.sh r1 r2 r3 r4`，再生成 `docs/evidence/3826/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，`build` 含 short hash，`checks_applied` 含 5 个已读模块 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`contract-check.md`）与 `docs/evidence/3826/pre-ready-3826.json`（持久 gate 报告，禁止只放 tmp）。

## 既有旧断言翻转清单

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-pc/tests/faceReviewKind.test.mjs:37-41` | `faceReviewApproveTitle` →「通过实名核身审核/通过第二证件复审/通过身份证复审」（null/{} 同注册） | `faceReviewReviewTitle` →「审核实名核身/审核第二证件复审/审核身份证复审」（null/{} →「审核实名核身」） | 对话框由「通过弹窗」改为审核对话框（内部同时提供通过/拒绝），标题必须中性；旧函数随改名移除 |
| `frontend-pc/tests/faceReviewWiring-3298.test.mjs:35` | 页面引用 `<FaceReviewApproveModal` | 页面引用 `<FaceReviewReviewModal` | 组件更名反映审核对话框语义；页面经 util + 受控弹窗生成载荷、确认态唯一来源断言保持不变 |
| `frontend-pc/tests/faceReviewWiring-3298.test.mjs:14-37` | （保持）页面引用 util/弹窗与不内联载荷 | （保持）同一判据改指新组件名 | 仅组件名变化，非语义放宽 |

> 说明：`frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`faceReviewCheck-3547.test.mjs`、`faceReviewSecondDoc-3604.test.mjs`、`faceReviewTarget-3603.test.mjs` 的纯函数/码表/目标列断言保持不变并纳入 R1 回归。历史 `scripts/verify-3298/3518/3519/3548/3560/3562/3603.mjs` 与既有 `docs/evidence/<历史单>/**` 为冻结历史证据（对应旧交互版本的当时断言），本单不修改、不重跑；#3826 的新 DOM 证据由 R2 承担，且 R1 以当前 node 测试回归通过门控/驳回码表语义。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | `node --test` 纯函数标题真值表 + 源码接线/负例 + 既有 faceReview 单测回归（非真实渲染证据） |
| R2 | render | esbuild + headless Chromium 真实 DOM render：队列渲染/开始审核/审核框通过门控与载荷/拒绝双层弹窗/取消返回/第二证件选项/干净错误/负例 |
| R3 | static | ESLint（no-undef=0）+ fresh PC build（非真实渲染证据） |
| R4 | static | 文档锚点静态检查（`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 审核标题真值 + 单一「开始审核」接线 + 拒绝回调 + 既有 faceReview 单测回归（含注入负例） | `frontend-pc/src/utils/faceReviewKind.js`、`frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/tests/faceReviewStart-3826.test.mjs`、`frontend-pc/tests/faceReviewKind.test.mjs`、`frontend-pc/tests/faceReviewWiring-3298.test.mjs` | `bash scripts/verify-3826.sh r1` | Node 22 运行新测试与 6 个既有 faceReview 测试；注入旧双按钮/缺拒绝回调负例 | PC（Node 单测 + 源码接线断言） | `node --test` 全绿，7 个测试文件通过；标题映射/接线/负例 token 全为 1，旧「通过…」标题不再作为审核框标题 | `bash scripts/verify-3826.sh r1` → `docs/evidence/3826/R1-frontend-unit.txt` |
| R2 真实 DOM render：队列行内仅开始审核 → 审核对话框展示全部资料 → 勾选/5 项门控后「通过」直接提交载荷；点击「拒绝」叠出驳回对话框、取消返回审核框、确认驳回后关闭两层并刷新；second_doc 无确认；植入旧双按钮负例判红 | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`scripts/verify-3826-ui.mjs` | `bash scripts/verify-3826.sh r2` | 渲染真实 FaceReviewPage（4 条 pending：registration 未采录/已采录、identity、second_doc）；mock GET queue/POST review；点击行内「开始审核」/「通过」/「拒绝」/取消/选驳回码/确认驳回 | PC（esbuild + headless Chromium 真实 DOM render） | `FR3826_DOM_*` 断言全部为期望值（行内仅开始审核=1、审核框标题三 kind=1、资料展示=1、勾选默认未勾选=1、未勾选禁用=1、勾选后可用=1、通过载荷=1、未采录载荷=1、second_doc 无确认=1、拒绝叠层=1、取消返回=1、选项数 2/5、驳回载荷=1、关闭与刷新=1、无 JS error=1、旧双按钮负例检测=1） | `bash scripts/verify-3826.sh r2` → `docs/evidence/3826/R2-review-flow-dom.txt` |
| R3 PC 静态质量：改动 JS/JSX 与测试 ESLint no-undef=0、fresh PC build 通过 | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewKind.js`、`frontend-pc/tests/faceReviewStart-3826.test.mjs`、`scripts/verify-3826.sh` | `bash scripts/verify-3826.sh r3` | 对改动文件运行 ESLint；执行 vite build 验证 bundle | PC（heavy-run 持锁） | `FR3826_ESLINT_EXIT=0`、`FR3826_ESLINT_NO_UNDEF=0`、`FR3826_PC_BUILD_EXIT=0`、`R3_EXIT=0` | `bash scripts/verify-3826.sh r3` → `docs/evidence/3826/R3-pc-build.txt` |
| R4 文档先行锚点：ui.md / id-photos.md 描述「开始审核 → 审核对话框通过/拒绝 → 拒绝弹驳回框」并保留历史/权限/审计不变口径 | `docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`scripts/verify-3826.sh` | `bash scripts/verify-3826.sh r4` | 静态检查两份文档新流程锚点与既有历史/权限锚点 | 文档（静态 grep） | `FR3826_DOC_UI_FLOW=1`、`FR3826_DOC_CASES_FLOW=1`、`FR3826_DOC_SCOPE_KEPT=1`、`R4_EXIT=0` | `bash scripts/verify-3826.sh r4` → `docs/evidence/3826/R4-docs.txt` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3826.sh r1` | `docs/evidence/3826/R1-frontend-unit.txt` | `FR3826_TITLE_REGISTRATION=1` `FR3826_TITLE_IDENTITY=1` `FR3826_TITLE_SECOND_DOC=1` `FR3826_TITLE_NULL_FALLBACK=1` `FR3826_WIRING_START_BUTTON=1` `FR3826_WIRING_REVIEW_BUTTONS=1` `FR3826_WIRING_REJECT_CALLBACK=1` `FR3826_WIRING_CANCEL_KEEPS_REVIEW=1` `FR3826_NEG_ROW_TWO_BUTTONS_RED=1` `FR3826_NEG_REJECT_BUTTON_MISSING_RED=1` `FR3826_REGRESSION_FILES_PASSED=7` `R1_EXIT=0` | 同左（token 全为 1，文件数 7，exit 0） | 注入旧行内「通过」「驳回」双按钮副本 → `FR3826_NEG_ROW_TWO_BUTTONS_RED` 变 0；去掉拒绝回调/拒绝按钮副本 → `FR3826_NEG_REJECT_BUTTON_MISSING_RED` 变 0；任一既有 faceReview 测试失败或 node exit 非 0 → `FR3826_REGRESSION_FILES_PASSED` 小于 7 或 `R1_EXIT` 非 0 即 FAIL；自检 FAIL/ERROR/MISMATCH/ANOMALY → 对应 token 归零即 FAIL | dev |
| R2 | `bash scripts/verify-3826.sh r2` | `docs/evidence/3826/R2-review-flow-dom.txt` | `FR3826_DOM_ROWS_RENDERED=4` `FR3826_DOM_ROW_ONLY_START_REVIEW=1` `FR3826_DOM_REVIEW_MODAL_TITLE_REG=1` `FR3826_DOM_REVIEW_MODAL_TITLE_IDENTITY=1` `FR3826_DOM_REVIEW_MODAL_TITLE_SECOND=1` `FR3826_DOM_REVIEW_SHOWS_MATERIALS=1` `FR3826_DOM_CHECKBOX_DEFAULT_UNCHECKED=1` `FR3826_DOM_APPROVE_DISABLED_WITHOUT_CONFIRM=1` `FR3826_DOM_APPROVE_ENABLED_AFTER_CONFIRM=1` `FR3826_DOM_APPROVE_PAYLOAD_OK=1` `FR3826_DOM_UNCOLLECTED_PAYLOAD_OK=1` `FR3826_DOM_SECOND_DOC_NO_CONFIRM=1` `FR3826_DOM_REJECT_OPENS_FROM_REVIEW=1` `FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW=1` `FR3826_DOM_REJECT_OPTIONS_SECOND_DOC=2` `FR3826_DOM_REJECT_OPTIONS_REG=5` `FR3826_DOM_REJECT_PAYLOAD_OK=1` `FR3826_DOM_MODALS_CLOSE_AFTER_ACTION=1` `FR3826_DOM_QUEUE_REFRESHED=1` `FR3826_DOM_NO_JS_ERRORS=1` `FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED=1` `R2_EXIT=0` | 同左（行数=4、选项数 2/5，其余 token 为 1，exit 0） | 行内仍渲染通过/驳回双按钮 → `FR3826_DOM_ROW_ONLY_START_REVIEW` 变 0；未勾选时「通过」可提交或载荷缺 `name_matches_id_card` → 对应 APPROVE token 变 0；点拒绝未弹驳回框或取消误关审核框 → 对应 token 变 0；second_doc 出现 5 项或身份证文案替换项数 → `FR3826_DOM_REJECT_OPTIONS_SECOND_DOC` 非 2；植入旧双按钮副本未被识别 → `FR3826_DOM_NEG_OLD_ROW_BUTTONS_DETECTED` 变 0；JS error 或 Chromium 缺失 rc=2 → `FR3826_DOM_NO_JS_ERRORS` 非 1 或 `R2_EXIT` 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3826.sh r3` | `docs/evidence/3826/R3-pc-build.txt` | `FR3826_ESLINT_EXIT=0` `FR3826_ESLINT_NO_UNDEF=0` `FR3826_PC_BUILD_EXIT=0` `R3_EXIT=0` | 同左（exit 0，no-undef 0） | ESLint 退出非 0 或 no-undef 大于 0、vite build 退出非 0、自检异常 → 对应 token 非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3826.sh r4` | `docs/evidence/3826/R4-docs.txt` | `FR3826_DOC_UI_FLOW=1` `FR3826_DOC_CASES_FLOW=1` `FR3826_DOC_SCOPE_KEPT=1` `R4_EXIT=0` | 同左（token 全为 1，exit 0） | 删除任一文档新流程锚点（`#3826`、`开始审核`、审核对话框、拒绝、通过、驳回）→ 对应 token 变 0；删除历史/权限/审计不变锚点 → `FR3826_DOC_SCOPE_KEPT` 变 0；文档未更新 → `R4_EXIT` 非 0 即 FAIL | dev |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 审核标题与接线纯函数/静态断言 | 4 类 kind 真值表；注入旧双按钮页面副本与缺拒绝回调 modal 副本；既有 faceReview 测试 fixtures | `cd frontend-pc && node --test tests/faceReviewStart-3826.test.mjs tests/faceReviewKind.test.mjs tests/faceReviewCheck-3298.test.mjs tests/faceReviewCheck-3547.test.mjs tests/faceReviewSecondDoc-3604.test.mjs tests/faceReviewTarget-3603.test.mjs tests/faceReviewWiring-3298.test.mjs`（经 `bash scripts/verify-3826.sh r1`） | `docs/evidence/3826/R1-frontend-unit.txt` |
| R2 真实 DOM 审核队列交互 | 4 条 pending 夹具（registration 未采录/已采录、identity、second_doc）+ mock GET queue/POST review；操作路径：开始审核 → 勾选/填 5 项 → 通过；开始审核 → 拒绝 → 取消 → 拒绝 → 选驳回码 → 确认驳回；植入旧双按钮页面副本负例 | `node scripts/verify-3826-ui.mjs flow`（经 `bash scripts/verify-3826.sh r2`，headless Chromium 真实 DOM render） | `docs/evidence/3826/R2-review-flow-dom.txt` |
| R3 PC 静态质量 | 改动 JS/JSX/测试文件列表；frontend-pc module | `cd frontend-pc && node node_modules/eslint/bin/eslint.js ... && node node_modules/vite/bin/vite.js build`（经 `bash scripts/verify-3826.sh r3`） | `docs/evidence/3826/R3-pc-build.txt` |
| R4 文档先行交付 | `docs/spec/ui/ui.md` §2.6.2c、`docs/cases/id-photos.md` P-04 seq 12 + #3826 章节 | `bash scripts/verify-3826.sh r4`（静态锚点检查） | `docs/evidence/3826/R4-docs.txt` |

### Assertions

- headers: 每个 artifact 首行 `# build=1.0.<fix> # commit=<fix> # dirty=false`（provenance），末行 `RESULT: PASS`（verify_lib_finish 对账）；`evidence.json` `schema_version=1`、`dirty=false`、`commit`=最新 fix commit、`build` 含 short hash
- title/section order: 审核框标题按 kind 为「审核实名核身」「审核身份证复审」「审核第二证件复审」；驳回框标题保持「驳回实名核身审核」「驳回身份证复审」「驳回第二证件复审」；文档章节标题与锚点存在且先于代码修改
- row count: R1–R4 共 4 条 Evidence Contract 与 4 条矩阵/G0 行一一对应；每条矩阵行映射一个 R 行
- ID set: R1..R4 无重复；每行断言 token 与合同逐字一致（禁止增删/改名）；R1 回归文件数=7，R2 行数=4，选项数 second_doc=2、registration=5
- language: 面向员工文案保持中文「开始审核」「审核实名核身」「审核身份证复审」「审核第二证件复审」「通过」「拒绝」「确认驳回」；无新英文用户面文案；第二证件驳回选项保持第二证件语义（#3604）
- derived values: 行内操作列按钮数=1；审核框按钮={'拒绝','通过'}；通过与驳回载荷字段与既有 util 完全一致（`action`/`name_matches_id_card`/5 项/`reject_code`/`reason`）；队列 GET 在每次成功操作后调用次数+1
- provenance: 所有 artifact 在 fix commit 之后、干净 worktree 生成；R2 Chromium 退出码 0（Chromium 缺失 exit 2，不得 SKIP）；R1 为真实 node 断言；R4 文档锚点在 fix commit 后检查
- negative: R1 注入旧双按钮/缺拒绝回调判红；R2 植入旧行内双按钮页面副本被同一 DOM 判据识别（负例 token=1），且真实 DOM 门控未放松；R3 任一 ESLint/no-undef/build 失败即 FAIL；R4 删锚点即 token=0

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3826/R1-frontend-unit.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3826/R2-review-flow-dom.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3826/R3-pc-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3826/R4-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：
  1. 现有 PC 审核页：`frontend-pc/src/pages/admin/face-review/index.jsx`（行内操作列 `title: '操作'` :219-238；状态 :25-45；`handleApprove`/`handleReject` :95-130；弹窗接线 :416-430）；历史 Tab/列定义不动；
  2. 现有审核/驳回弹窗：`frontend-pc/src/components/FaceReviewModals.jsx`（`FaceReviewApproveModal` :123-330，标题 :181，`okText="确认通过"` :182，门控/载荷/资料区；`FaceReviewRejectModal` :332-423，`okText="确认驳回"` :364）；
  3. 纯函数与码表：`frontend-pc/src/utils/faceReviewCheck.js`（`canSubmitApprove`/`buildApprovePayload`/`validateRejectForm`/`buildRejectPayload`/`rejectCodeOptionsForKind`）、`frontend-pc/src/utils/faceReviewKind.js`（`faceReviewApproveTitle`/`faceReviewRejectTitle` :17-29）；
  4. 接口/权限现状：`backend/main.go:381-385` 注册 `GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:id`、`GET /api/admin/face-review/history`、`GET /api/admin/face-review/user/:id`（`SysPermUserUpdate`），本单不改；前端调用在 `frontend-pc/src/services/api.js:729-735`（`faceReviewApi.queue/history/review/userBatches`，axios `api` 已带 `/api` baseURL，无 double-prefix 变化）；
  5. 文档：`docs/spec/ui/ui.md:1108-1140`（§2.6.2c）与 `docs/cases/id-photos.md:178-186`（P-04 seq 12）、`503-524`（审核队列章节）；
  6. 既有测试与历史证据：`frontend-pc/tests/faceReviewKind.test.mjs`、`faceReviewWiring-3298.test.mjs`、`faceReviewCheck-3298.test.mjs`、`faceReviewCheck-3547.test.mjs`、`faceReviewSecondDoc-3604.test.mjs`、`faceReviewTarget-3603.test.mjs`；历史 `docs/evidence/3298` 等冻结不改。
- **差异/基线只读核对**：
  - `nl -ba frontend-pc/src/pages/admin/face-review/index.jsx` → 操作列两个 Button；`setReviewing(record)` 在行内；`handleReject` 成功仅 `setReviewing(null)`；
  - `nl -ba frontend-pc/src/components/FaceReviewModals.jsx` → 审核弹窗 `okText="确认通过"`，footer 为取消/确认通过；驳回弹窗 `okText="确认驳回"`；
  - `grep -n "faceReviewApproveTitle" frontend-pc/src frontend-pc/tests` → 仅 `faceReviewKind.js` 定义、`FaceReviewModals.jsx` 引用、`faceReviewKind.test.mjs` 断言；无其他消费者；
  - `grep -rn "确认通过\|行内.*通过\|row.*通过" frontend-pc/tests` → 当前 node 测试无行内按钮断言，历史 `scripts/verify-*.mjs` 冻结。
- **损坏输入/拒绝规则**：
  1. 若行内仍保留「通过」「驳回」两个按钮、或「开始审核」不打开审核对话框 → R1/R2 判红；
  2. 若审核对话框缺少「拒绝」或「通过」、或「通过」绕过 `canSubmitApprove`（未勾选/未填 5 项仍可提交）→ R1/R2 判红；
  3. 若点「拒绝」未弹出现有驳回弹窗、或取消驳回误关闭审核对话框、或驳回成功后审核框残留/队列未刷新 → R2 判红；
  4. 若 `second_doc` 出现姓名确认/类型选择/身份证驳回文案、或驳回选项数不是 2 → R1/R2 判红；
  5. 若修改 API 请求/响应字段、权限、历史列/详情、审计/状态文案，或改动 `backend/**` → 超范围判红；
  6. 若先改代码后改文档、或文档锚点缺失 → R4 判红；Chromium 缺失（exit 2）不得 SKIP 或当作 PASS。
- **工具盲区与 preflight**：
  1. `frontend-pc` 无 jsdom/vitest，纯函数/接线用 `node --test`，真实页面交互用 esbuild + headless Chromium `--dump-dom`（沿用 `scripts/verify-3548.mjs` 做法），Chromium 缺失 exit 2；
  2. `--dump-dom` 通过页面内驱动脚本模拟 antd 点击/输入/下拉（mousedown+click），所有断言只读真实 DOM 与 fetch stub 捕获的 POST 载荷，不用源码 grep 替代 R2；
  3. R2 fixture 需覆盖四种待审行与两套驳回选项数，且每次操作后等待 modal 动画/刷新（waitFor）；
  4. 本轮 `/analyze` 不执行任何构建/测试/Chromium；所有重命令由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 运行并写持久 artifact；
  5. 未选中模块按 `SKIP:CHECK_NOT_SELECTED` 记录；无新增 API 契约/DB 迁移/权限/跨端差异。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 队列行内操作收敛为单一「开始审核」按钮；点它打开既有审核对话框（展示全部资料），对话框内「拒绝」与「通过」两个按钮 | Architect（Owner 明确期望 #3826） | 已锁定：R1 `FR3826_WIRING_START_BUTTON=1`；R2 `FR3826_DOM_ROW_ONLY_START_REVIEW=1` 与三 kind 标题断言 | 阻塞实现；仍渲染行内通过/驳回或缺少开始审核入口即 FAIL |
| D2 「通过」保留既有全部门控/载荷：注册核身必须勾选姓名一致（默认未勾选、未勾选禁用）、未采录 5 项必填、`second_doc` 无确认/无类型；通过后关闭审核框并刷新队列 | Architect（依据 #3298/#3519/#3562/#3604） | 已锁定：R1 既有 faceReview 测试回归 + R2 勾选/5 项/通过载荷断言 | 阻塞实现；放松门控或载荷漂移即 FAIL |
| D3 「拒绝」从审核对话框叠出既有驳回对话框：取消只关驳回框并回到审核框，确认驳回成功后关闭两层并刷新队列；驳回选项/文案/历史/权限/审计/状态文案不变 | Architect（依据 #3547/#3604 与 Issue 第 5 条） | 已锁定：R2 `FR3826_DOM_REJECT_OPENS_FROM_REVIEW=1`、`FR3826_DOM_REJECT_CANCEL_RETURNS_TO_REVIEW=1`、选项数 2/5、驳回载荷断言；R1/R2 回归 | 阻塞实现；取消误关审核框或驳回语义变化即 FAIL |
| D4 文档先行：先更新 `docs/spec/ui/ui.md` §2.6.2c 与 `docs/cases/id-photos.md`（含 #3826 章节/seq 12），再改代码；两份文档必须与实际按钮/弹层/门控逐项一致 | Architect（Owner 强制「文档先行」） | 已锁定：`## Core Update` 表 + R4 `FR3826_DOC_UI_FLOW=1`/`FR3826_DOC_CASES_FLOW=1` | 阻塞实现；文档缺失或与实际交互不一致即 FAIL |
| D5 Selector 未知标签 `enhancement`/`size:M`/`frontend-pc` 为元数据标签而非 checks 模块；已登记 `WARN:CHECK_UNKNOWN_TAG`；未选中 dropped 模块按 `SKIP:CHECK_NOT_SELECTED` 内联最小步骤，不静默忽略 | Architect | 已锁定：计划头部逐项列出；本单无 API/DB/跨端变化 | 未知模块被遗漏则计划不完整，回 Architect |
| D6 范围边界：前置门禁（第一证件未通过时第二证件无审核入口）与审核后媒体删除按配套需求单实现，本单不写服务端过滤/隐藏或删除逻辑；不改后端/API/权限/历史/审计/状态文案/H5-weapp | Architect（依据 Issue 第 5 条与关联需求单） | 已锁定：`## Out of Scope` 明确列出；R3 build 与 R2 仅验证前端交互 | 扩面改后端/权限/历史或静默实现配套门禁即 FAIL |
| D7 证据分层与浏览器策略：R1 node 单测/接线（含注入负例，UI static exemption 由 Architect 豁免，真实渲染由 R2 承担）；R2 真实 DOM render（Chromium 缺失 exit 2 不得 SKIP）；R3 ESLint+build；R4 文档锚点；light analyze 不跑重命令 | Architect | 已锁定：Evidence Types 与合同命令；负例 token 必须为 1 | 缺行、用 build 替代 DOM 证据或 Chromium 缺失判 PASS 即 FAIL |
| D8 历史证据冻结：既有 `scripts/verify-3298/3518/3519/3548/3560/3562/3603.mjs` 与 `docs/evidence/<历史单>/**` 不修改、不重跑；当前 node 测试仅按「既有旧断言翻转清单」更新两处并全量回归其余 faceReview 断言 | Architect | 已锁定：翻转清单 + R1 回归文件数=7；新交互证据由 R2 承担 | 修改历史证据或用历史脚本失败判本单 FAIL 即回 Architect |

## Out of Scope

- 不实现第二证件前置门禁（第一证件未通过时第二证件无审核入口）：按配套需求单实现，本单不改 `GET /api/admin/face-review/queue` 过滤、不隐藏行、不改前端可见性逻辑。
- 不实现审核后媒体删除：按配套需求单处理，本单不删除/清理任何证件照/自拍/视频素材。
- 不修改 `backend/**`、API 路径/请求/响应字段、数据库模型/迁移、权限（`SysPermUserUpdate`）、审计留痕、审核历史列表/详情、顾客侧状态文案与通知。
- 不修改移动端 H5/weapp（`frontend-mobile/**`）及任何跨端页面；不修改其他 PC 页面/组件/样式。
- 不修改、不重跑历史 `scripts/verify-3298.mjs`、`verify-3518.mjs`、`verify-3519.mjs`、`verify-3548.mjs`、`verify-3560.mjs`、`verify-3562.mjs`、`verify-3603.mjs` 及冻结的 `docs/evidence/<历史单>/**`；历史交互证据保持当时版本语义。
- 不做生产/预生产部署、人工验收或真实账号操作；不引入新依赖或测试框架。

### Workload

- Size: M
- Basis: 前端实现 3 文件 + 文档 2 文件 + 新 Node 单测 1 文件 + 既有测试更新 2 文件 + 新 DOM 脚本/证据 runner 2 文件 + 4 条证据合同行；无 migration、无 API、无外部依赖；需真实 DOM 弹层交互验证
- Confidence: high

### Files（变更文件清单）

- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `frontend-pc/src/components/FaceReviewModals.jsx`
- `frontend-pc/src/utils/faceReviewKind.js`
- `frontend-pc/tests/faceReviewStart-3826.test.mjs`
- `frontend-pc/tests/faceReviewKind.test.mjs`
- `frontend-pc/tests/faceReviewWiring-3298.test.mjs`
- `scripts/verify-3826-ui.mjs`
- `scripts/verify-3826.sh`
- `docs/cases/id-photos.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/3826/plan.md`
- `docs/evidence/3826/R1-frontend-unit.txt`
- `docs/evidence/3826/R2-review-flow-dom.txt`
- `docs/evidence/3826/R3-pc-build.txt`
- `docs/evidence/3826/R4-docs.txt`
- `docs/evidence/3826/evidence.json`
- `docs/evidence/3826/pre-ready-3826.json`

*Model: DeepSeek V4.1 Flash 1214*

