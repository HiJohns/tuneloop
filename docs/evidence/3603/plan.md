## Accepted Plan (Rev 1)

Issue: #3603 — [UX][PC] 实名审核队列合并「认证对象」与「第二证件类型」为一列：身份证显示「身份证」，第二证件显示所选证件类型（学生证/工作证/…）
Checks-Index: v1

Tags: code:js, doc, frontend-ux

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,size:S,status:accepted" --files "frontend-pc/src/pages/admin/face-review/index.jsx,frontend-pc/src/utils/faceReviewCheck.js,docs/spec/ui/ui.md,docs/cases/id-photos.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `size:S` / `status:accepted`（流程/规模标签，非任务特征，登记于 Decision Lock D-8）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与文档阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；DOM 渲染、构建与回归证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：Issue 正文含 `## 核心修改`（已由 Owner 2026-12-18 裁定放行）。本单同步核心文档 `docs/spec/ui/ui.md` 与用例文档 `docs/cases/id-photos.md`；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `b36f823d4891`）

| # | 事实 | 位置 / 依据 |
|---|---|---|
| 1 | PC 审核队列当前有独立「认证对象」列（`second_doc` →「第二证件」，其余 →「身份证」）与紧随其后的独立「第二证件类型」列（`queue-second-doc-type`，文案「第二证件类型：{中文}」，空值「未指定（历史数据）」，其他 kind 显示 `-`） | `frontend-pc/src/pages/admin/face-review/index.jsx:136-159` |
| 2 | 队列首列取值用 `faceReviewKindLabel(record.kind) === '第二证件复审' ? '第二证件' : '身份证'`；`faceReviewKindLabel(` 在 `index.jsx` 中共 2 处接线（队列列 1 处 + 历史列「批次」1 处），被 `verify-3166.sh r5` / `verify-3548.sh r4` / `verify-3560.sh r4` 断言计数=2 | `frontend-pc/src/pages/admin/face-review/index.jsx:141-142,281`；`scripts/verify-3166.sh:263-293`；`scripts/verify-3548.sh:302-304`；`scripts/verify-3560.sh:331-333` |
| 3 | `secondDocTypeLabel(value)` 已提供纯函数映射：`student/teacher/work/other` → 学生证/教职工证/工作证/其他，空值 →「未指定（历史数据）」，未知历史值回退原串；其空值文案用于弹窗/历史详情，不适用于合并后队列行（队列空类型需明确兼容文案如 `第二证件（未指定类型）`） | `frontend-pc/src/utils/faceReviewCheck.js:29-43` |
| 4 | 通过/驳回弹窗与历史详情仍展示证件类型（`second-doc-history-type` / `second-doc-type-unset` / `history-second-doc-type` / `history-second-doc-type-unset`），本单不应破坏 | `frontend-pc/src/components/FaceReviewModals.jsx:290-308,370-385`；`frontend-pc/src/pages/admin/face-review/index.jsx:480-489` |
| 5 | 既有 DOM harness 直接依赖旧列结构：`verify-3562.mjs` 读取 `queue-second-doc-type` 并断言 `第二证件类型` 前缀与 registration 行 `-`；`verify-3560.mjs` 断言第二证件行首列 =「第二证件」；`verify-3548.mjs` 断言第二证件行首列 =「第二证件」；`verify-3518.mjs` 仅用 `queue-review-target` 选行与姓名定位，不依赖首列文本 | `scripts/verify-3562.mjs:214-235`；`scripts/verify-3560.mjs:238-250`；`scripts/verify-3548.mjs:214-222`；`scripts/verify-3518.mjs:131-133` |
| 6 | 核心文档现状仍写独立「第二证件类型」列与其他 kind 显示 `-`：`docs/spec/ui/ui.md` L1081（#3560 认证对象=第二证件）、L1092（独立第二证件类型列）、L1958（registration 类型列显示 `-`）、L1959/L1964/L1965/L1967；`docs/cases/id-photos.md` L186/L193/L493/L501/L516/L522 同口径 | `docs/spec/ui/ui.md:1081,1092,1958-1967`；`docs/cases/id-photos.md:186,193,493,501,516,522` |
| 7 | 本单不改后端/API/DB：队列接口已返回 `kind` 与 `id_photo_other_type`（#3562 已实现），前端仅重排展示列；既有端点 `GET /api/admin/face-review/queue`、`GET /api/admin/face-review/history` 无契约变化 | `frontend-pc/src/pages/admin/face-review/index.jsx:58-64`；`backend/main.go` 既有路由注册；`docs/spec/api/api.md` 无需修改 |

## 变更设计

### D1 纯函数层：合并列取值唯一来源（`frontend-pc/src/utils/faceReviewCheck.js`）

- 新增导出常量 `SECOND_DOC_UNSET_TARGET_LABEL = '第二证件（未指定类型）'`。
- 新增导出纯函数 `secondDocTargetLabel(value)`：
  - `value` trim 后非空 → 复用 `secondDocTypeLabel(value)`（`student/teacher/work/other` → 学生证/教职工证/工作证/其他，未知历史值回退原串）；
  - 空值 / 仅空白 / null / undefined → 返回 `SECOND_DOC_UNSET_TARGET_LABEL`（`第二证件（未指定类型）`，不空白、不误导为「身份证」）。
- 保持既有 `secondDocTypeLabel(value)`、`SECOND_DOC_TYPE_LABELS`、通过/驳回门控与载荷函数不变（弹窗/历史空值继续显示「未指定（历史数据）」）。

### D2 PC 审核队列合并为单一最左「认证对象」列（`frontend-pc/src/pages/admin/face-review/index.jsx`）

- 删除独立「第二证件类型」列（`key: 'second_doc_type'` 与 `data-testid="queue-second-doc-type"` 整块移除），不再渲染 `第二证件类型：` 前缀，非身份证行不再出现无意义 `-` 类型列。
- 合并后的最左列为唯一「认证对象」列（纯文本，不使用 Tag），仍以 `<Text data-testid="queue-review-target">` 渲染：
  - `second_doc`（沿用 `faceReviewKindLabel(record.kind) === '第二证件复审'` 判定，保持 `faceReviewKindLabel(` 接线计数=2 兼容 #3166/#3548/#3560 既有回归）→ `secondDocTargetLabel(record.id_photo_other_type)`：
    - 有类型：`学生证` / `教职工证` / `工作证` / `其他`（未知历史值原串）；
    - 历史空类型：`第二证件（未指定类型）`。
  - 其他（`registration` / `identity` / 空或未知）→ `身份证`。
- 队列其余列（用户 / 证件照片 / 自拍照 / 自拍视频 / 提交时间 / 操作）与行级素材/自拍「不适用」/操作按钮逻辑不变。
- 不改 `FaceReviewModals.jsx` 的通过/驳回弹窗类型只读行（`second-doc-history-type` / `second-doc-type-unset`）与历史详情类型展示（`history-second-doc-type` / `history-second-doc-type-unset`），确保合并列不丢信息。
- 不新增/修改任何 API 调用与载荷。

### D3 既有测试/断言更新（`scripts/verify-3562.mjs`、`scripts/verify-3562.sh`、`scripts/verify-3560.mjs`、`scripts/verify-3548.mjs`）

- `scripts/verify-3562.mjs`（R4 真实 DOM harness）：
  - 队列断言改为读取合并后的 `[data-testid="queue-review-target"]`：`rowA`（`second_doc` + `student`）首列含「学生证」且队列区域无 `第二证件类型：` 前缀、无 `queue-second-doc-type` 元素、表头无独立「第二证件类型」列；`rowB`（`second_doc` 空类型）首列含「第二证件（未指定类型）」；`rowC`（`registration`）首列 =「身份证」；保留既有 token 名/期望值（`R4_QUEUE_TYPE_SHOWN=1`、`R4_QUEUE_UNSET_SHOWN=1`、`R4_REG_QUEUE_TYPE_DASH=1`，其中后者语义更新为「无独立类型列且身份证行首列为身份证」，不因改名破坏 #3562 合同 token 集合）；
  - 弹窗/历史断言保持不变（`second-doc-history-type`、`second-doc-type-unset`、`second-doc-history` 等继续=1）。
- `scripts/verify-3562.sh` r5 静态文档契约：`ui_review` 与 `cases_ok` 中的 `queue-second-doc-type` 旧列关键词替换为 `queue-review-target`（并保留 `second-doc-history-type`/`second-doc-type-unset`/`未指定（历史数据）`/`第二证件类型：{中文}（用户提交，只读）` 校验），token 名与期望值不变。
- `scripts/verify-3560.mjs`：第二证件 fixture 增加 `id_photo_other_type: 'student'`，断言第二证件行首列 =「学生证」（不再断言裸「第二证件」）；其余列/弹窗断言不变。
- `scripts/verify-3548.mjs`：第二证件 fixture 增加 `id_photo_other_type: 'teacher'`，断言第二证件行首列 =「教职工证」；其余断言不变。
- `scripts/verify-3518.mjs` 无需修改（仅用 `queue-review-target` 选行与姓名定位，弹窗断言不变）。
- `scripts/verify-3166.sh` / `scripts/verify-3548.sh` / `scripts/verify-3560.sh` 的 `faceReviewKindLabel(` 接线计数=2 保持（D2 保留该判定调用）。

### D4 新增证据 runner / DOM harness / 单测 / 红绿实证

- 新增 `frontend-pc/tests/faceReviewTarget-3603.test.mjs`（`node --test` 纯函数单测）：覆盖 `secondDocTargetLabel` 的 `student/teacher/work/other` → 四中文标签、空/null/仅空白 → `第二证件（未指定类型）`、未知历史值 → 原串；`secondDocTypeLabel('')` 仍为「未指定（历史数据）」；断言空类型队列文案不含「身份证」。
- 新增 `scripts/verify-3603.sh`（`r1|r2|r3`，`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3603`，末行 `verify_lib_finish 3603`；重命令经 `heavy-run.sh --scope host`；产物仅写 `docs/evidence/3603/R*.txt`；Node 22 探测沿用 `pick_node22` 模式）：
  - `r1`：Node 22 运行 `node scripts/verify-3603.mjs`（esbuild 打包真实 `FaceReviewPage` + `MemoryRouter` + fetch stub + headless Chromium 真实 DOM）；采集并断言 `R1_*` token；Chromium 缺失 exit 2 不降级 PASS。
  - `r2`：静态断言 `docs/spec/ui/ui.md`、`docs/cases/id-photos.md` 已按 #3603 新口径收敛（合并列、历史兼容文案、弹窗/历史保留类型展示），且旧的独立列现行描述已移除。
  - `r3`：Node 22 运行新单测 + 既有 `faceReviewKind.test.mjs` / `faceReviewCheck-3298.test.mjs`；ESLint（`index.jsx`、`faceReviewCheck.js`，`no-undef=0` 且 exit 0）；PC `vite build`；再运行更新后的旧 DOM harness（`node scripts/verify-3562.mjs`、`node scripts/verify-3548.mjs page`、`node scripts/verify-3560.mjs page`）断言均 exit 0。
- 新增 `scripts/verify-3603.mjs` 真实 DOM fixture（一次渲染 7 行队列 + 2 条历史）：
  - queue fixtures：`registration`、`identity`（应均显示「身份证」）；`second_doc` + `id_photo_other_type` 分别为 `student`/`teacher`/`work`/`other`（应分别显示 学生证/教职工证/工作证/其他）；空字符串的历史 `second_doc`（应显示 `第二证件（未指定类型）`）。
  - history fixtures：`second_doc` 快照 `second_doc_type: 'student'` 与空值各一条。
  - 断言：表头严格为 `['认证对象','用户','证件照片','自拍照','自拍视频','提交时间','操作']`（无「第二证件类型」列）；所有行首格纯文本且无 `.ant-tag`；队列 table 内无 `第二证件类型：` 前缀且无 `queue-second-doc-type` 元素；空类型第二证件行不为空、不为 `-`、不为 `身份证`；点击 student 第二证件「通过」弹窗 `second-doc-history-type` 含「第二证件类型：学生证」与「只读」，点击「驳回」同；切换「审核历史」打开详情断言 `history-second-doc-type` 含「学生证」、空值详情 `history-second-doc-type-unset` 含「未指定（历史数据）」；`R1_RENDER_ERRORS=0`。
- **红绿实证（随 /work 交付）**：在临时 worktree 将 `frontend-pc/src/pages/admin/face-review/index.jsx` 与 `frontend-pc/src/utils/faceReviewCheck.js` 还原为 baseline（保留新 harness），运行 `node scripts/verify-3603.mjs` 期望 FAIL（`R1_COLUMNS_OK=0`、`R1_UNSET_TARGET_OK=0`、`R1_TYPE_TARGETS_OK=0`、`R1_NO_TYPE_PREFIX_OK=0`），输出存 `docs/evidence/3603/R1-red-defect.txt`；fix commit 上复跑 PASS。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md`（§2.6.2c `:1081-1092`、§2.21.2 `:1958-1967`） | §2.6.2c 写 #3560「认证对象」`second_doc`→「第二证件」，并在 L1092 写独立「第二证件类型」列（`queue-second-doc-type`，其他 kind 显示 `-`）；§2.21.2 写 registration 的第二证件类型列显示 `-`、second_doc 有独立类型列 | §2.6.2c 将「认证对象」列口径更新为 #3603 合并列（仍是唯一最左纯文本列 `data-testid="queue-review-target"`）：`registration`/`identity`/空或未知 →「身份证」；`second_doc` → 用户所选类型（学生证/教职工证/工作证/其他，历史未知值原串）；历史未指定类型 →「第二证件（未指定类型）」（不再显示裸「第二证件」/空白/误显身份证）；明确不再有独立「第二证件类型」列及 `第二证件类型：` 前缀，不再注册 `queue-second-doc-type`；保留弹窗/历史只读类型展示（`second-doc-history-type`/`second-doc-type-unset`，空值「未指定（历史数据）」）；§2.21.2 同步 registration/second_doc 合并列展示并保留 #3548 词表与 #3560 空素材清理条款 | Owner 2026-12-18 复测反馈：独立「第二证件类型」列语义不对（身份证行无意义/冲突），两列合并为最左「认证对象」列；核心文档按新口径收敛 |
| `docs/cases/id-photos.md`（`:186-193`、`:493-501`、`:516`、`:522` 等） | 审核队列 displays 含独立「第二证件类型」；展示口径写「PC 审核队列『第二证件类型』列」；`第二证件类型列（#3562）` 专节写独立列与其他 kind 显示 `-`；#3560 小节写 `second_doc` →「第二证件」 | seq 12 displays 改为「认证对象（含第二证件类型）」等合并列表述；展示/展示状态表更新为「PC 队列合并列：身份证 / 所选类型 / 历史未指定类型显示 `第二证件（未指定类型）`；弹窗与历史详情仍显示类型（空值『未指定（历史数据）』）」；`第二证件类型列（#3562）` 改写为「认证对象合并列（#3560/#3603）」：单一最左纯文本列、无独立类型列/前缀、`data-testid="queue-review-target"`、历史空值兼容文案；#3560 小节同步 `second_doc` 行取值；保留弹窗/历史/快照/类型必选与介绍信退役口径 | 用例文档与核心 UI 文档保持一致，覆盖 Owner 反馈路径与负例（不得显身份证/空白） |

## 被翻转的既有断言

| 文件:位置 | 旧断言 | 新期望 | 理由 |
|---|---|---|---|
| `scripts/verify-3562.mjs:214-235` | 第二证件行有 `queue-second-doc-type` 且文案含「第二证件类型：学生证」；空类型含「未指定（历史数据）」；表头存在「第二证件类型」且 registration 行该列为 `-` | 读取合并列 `queue-review-target`：学生证行含「学生证」且无 `第二证件类型：` 前缀/无 `queue-second-doc-type`/表头无独立类型列；空类型行含「第二证件（未指定类型）」；registration 行首列为「身份证」；token 名/期望值不变，弹窗/历史断言不变 | #3603 要求合并为单一「认证对象」列并移除独立列/前缀；旧 #3562 队列列断言与 Owner 新口径冲突 |
| `scripts/verify-3562.sh:261-264` | `ui_review` / `cases_ok` grep 要求文档含 `queue-second-doc-type` | 改为要求含 `queue-review-target`（并保留弹窗/历史 testid 与「未指定（历史数据）」等），token 名/期望值不变 | 文档按 #3603 移除独立列，旧 testid 不再是现行契约；同步更新测试断言 |
| `scripts/verify-3560.mjs:41-54,238-250` | second_doc fixture 无类型，断言首列文本 =「第二证件」 | fixture 增 `id_photo_other_type: 'student'`，断言首列 =「学生证」；其余断言不变 | #3603 起 `second_doc` 首列显示所选类型，不再显示裸「第二证件」 |
| `scripts/verify-3548.mjs:44-57,214-222` | second_doc fixture 无类型，断言首列文本 =「第二证件」 | fixture 增 `id_photo_other_type: 'teacher'`，断言首列 =「教职工证」；其余断言不变 | 同上；其余弹窗/分组断言保持不变 |
| `scripts/verify-3166.sh:263,292`、`scripts/verify-3548.sh:302-304`、`scripts/verify-3560.sh:331-333` | 断言 `index.jsx` 中 `faceReviewKindLabel(` 接线计数=2 | 保持 =2（D2 合并列继续用该判定区分 second_doc，不翻转） | 避免无关旧回归；合并列仍复用唯一 kind 词表判定 |

不翻转的断言：`scripts/verify-3518.mjs` 的行选择器与弹窗素材断言保持；`frontend-pc/tests/faceReviewKind.test.mjs` 与 `faceReviewCheck-3298.test.mjs` 保持；`FaceReviewModals.jsx` 的弹窗类型展示断言保持；`scripts/verify-3560.sh` / `verify-3548.sh` 的文档静态断言（`「第二证件」` 词组、#3548 词表）通过文档保留相应表述继续满足。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 审核队列合并「认证对象」与「第二证件类型」为单一最左纯文本列：身份证行显示「身份证」，第二证件行显示所选类型（学生证/教职工证/工作证/其他），历史空类型显示「第二证件（未指定类型）」，无独立类型列/前缀，弹窗与历史仍展示类型（真实 DOM render） | `frontend-pc/src/utils/faceReviewCheck.js`、`frontend-pc/src/pages/admin/face-review/index.jsx`、`scripts/verify-3603.mjs`、`scripts/verify-3603.sh` | `bash scripts/verify-3603.sh r1`（esbuild 打包真实 `FaceReviewPage` + `MemoryRouter` + fetch stub + headless Chromium 真实 DOM） | 队列含 registration、identity、second_doc（student/teacher/work/other/空类型）行；点击通过/驳回弹窗与审核历史详情 | PC Chromium 真实 DOM（`/face-review`） | 表头严格 7 列无「第二证件类型」；身份证行首列 `身份证`；second_doc 四类型分别显示 学生证/教职工证/工作证/其他；空类型行显示 `第二证件（未指定类型）`（非空/非 `-`/非身份证）；队列无 `第二证件类型：` 前缀且无 `queue-second-doc-type`；通过/驳回弹窗 `second-doc-history-type` 含学生证+只读、空值 `second-doc-type-unset` 含未指定；历史详情 `history-second-doc-type`/`history-second-doc-type-unset` 仍展示；`R1_RENDER_ERRORS=0` | `bash scripts/verify-3603.sh r1` → `docs/evidence/3603/R1-pc-merged-target.txt` |
| R2 核心/用例文档同步合并列口径并移除独立列现行描述（保留弹窗/历史类型说明） | `docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`scripts/verify-3603.sh` | `bash scripts/verify-3603.sh r2` | fix commit 后干净工作树 | docs（Markdown 静态断言） | ui.md 含合并列（单一最左 `queue-review-target`、学生证/教职工证/工作证/其他、`第二证件（未指定类型）`、无独立列/前缀）与弹窗/历史 testid 条款；cases 含同口径并保留「未指定（历史数据）」弹窗/历史说明；两份文档不再把独立「第二证件类型」列或 registration 显示 `-` 作为现行队列规范 | `bash scripts/verify-3603.sh r2` → `docs/evidence/3603/R2-docs.txt` |
| R3 回归：新纯函数单测 + 既有 node 纯函数测试 + ESLint no-undef + PC build + 更新后的旧 DOM harness（#3562/#3548/#3560）全部通过 | `frontend-pc/tests/faceReviewTarget-3603.test.mjs`、`frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`scripts/verify-3562.mjs`、`scripts/verify-3548.mjs`、`scripts/verify-3560.mjs`、`scripts/verify-3603.sh` | `bash scripts/verify-3603.sh r3`（Node 22 `node --test` + ESLint + `vite build` + `node scripts/verify-3562.mjs` + `node scripts/verify-3548.mjs page` + `node scripts/verify-3560.mjs page`） | fix commit 后干净工作树；Node 22；PC 依赖可用 | PC + Node 22 / Chromium | 单测与既有 `faceReviewKind`/`faceReviewCheck-3298` exit 0；ESLint `no-undef=0` 且 exit 0；`vite build` exit 0；三个旧 DOM harness exit 0（`HARNESS_ASSERT_OK=1`） | `bash scripts/verify-3603.sh r3` → `docs/evidence/3603/R3-regression-build.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | esbuild 打包真实 `FaceReviewPage` + `MemoryRouter`；fetch stub 返回队列 7 行：`registration`、`identity`、`second_doc` + `id_photo_other_type` 分别为 `student`/`teacher`/`work`/`other`/空串；历史 2 行（快照 `second_doc_type=student` 与空值）；点击通过/驳回与历史详情读取真实 DOM | `bash scripts/verify-3603.sh r1`（`node scripts/verify-3603.mjs` → headless Chromium 真实 DOM render） | `docs/evidence/3603/R1-pc-merged-target.txt`（文本：provenance + token + `RESULT: PASS`） | `R1_COLUMNS_OK=1` `R1_ID_TARGET_OK=1` `R1_TYPE_TARGETS_OK=1` `R1_UNSET_TARGET_OK=1` `R1_NO_TYPE_PREFIX_OK=1` `R1_MODAL_TYPE_OK=1` `R1_HISTORY_TYPE_OK=1` `R1_RENDER_ERRORS=0` `R1_NODE_EXIT=0`；末行 `RESULT: PASS` | 保留独立「第二证件类型」列/表头 → `R1_COLUMNS_OK=0`；身份证行显示非「身份证」→ `R1_ID_TARGET_OK=0`；任一 second_doc 类型未显示对应中文 → `R1_TYPE_TARGETS_OK=0`；空类型显示「身份证」/空白/`-` → `R1_UNSET_TARGET_OK=0`；出现 `第二证件类型：` 前缀或 `queue-second-doc-type` → `R1_NO_TYPE_PREFIX_OK=0`；弹窗/历史丢类型 → `R1_MODAL_TYPE_OK=0`/`R1_HISTORY_TYPE_OK=0`；渲染错误 → `R1_RENDER_ERRORS>0` |
| R2 | 仓库内 `docs/spec/ui/ui.md` + `docs/cases/id-photos.md` 真身；脚本 grep 断言 | `bash scripts/verify-3603.sh r2` | `docs/evidence/3603/R2-docs.txt` | `R2_UI_MERGED=1` `R2_CASES_MERGED=1` `R2_OLD_COLUMN_ABSENT=1` `R2_MODAL_DOC_KEPT=1`；末行 `RESULT: PASS` | 删 ui.md 合并列/历史文案 → `R2_UI_MERGED=0`；删 cases 新口径 → `R2_CASES_MERGED=0`；任一份保留独立列现行描述（`新增「第二证件类型」列` / `第二证件类型列显示 \`-\``）→ `R2_OLD_COLUMN_ABSENT=0`；删弹窗/历史类型 testid 文档 → `R2_MODAL_DOC_KEPT=0` |
| R3 | fix commit 后干净工作树；Node 22；新单测与既有 node 测试；ESLint 变更文件；PC vite build；更新后的 `verify-3562.mjs` / `verify-3548.mjs page` / `verify-3560.mjs page` | `bash scripts/verify-3603.sh r3` | `docs/evidence/3603/R3-regression-build.txt` | `R3_NODE_UNIT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_ESLINT_EXIT=0` `R3_PC_BUILD_EXIT=0` `R3_LEGACY_3562_EXIT=0` `R3_LEGACY_3548_EXIT=0` `R3_LEGACY_3560_EXIT=0`；末行 `RESULT: PASS` | 任一 node 单测失败 → 对应 `*_EXIT` 非 0；注入未定义变量 → `R3_ESLINT_UNDEF>0`；ESLint/Vite build 失败 → 对应 `*_EXIT` 非 0；旧 harness 未更新或断言失败 → 对应 `R3_LEGACY_*_EXIT` 非 0 |

### Assertions

- **provenance**：每份合同产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3603`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3603` 调 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **用户面语义**：队列最左列头逐字「认证对象」；身份证行首格纯文本 `身份证`；第二证件行首格逐字等于所选类型中文（`学生证`/`教职工证`/`工作证`/`其他`）或历史兼容 `第二证件（未指定类型）`；队列行内不出现 `第二证件类型：` 前缀；弹窗/历史仍出现「第二证件类型：学生证」/「未指定（历史数据）」。
- **目标端范围**：仅 PC `frontend-pc` 与文档/测试脚本；不改 `frontend-mobile`/weapp，无 weapp 原生 HTML 探针行。
- **红绿实证**：`docs/evidence/3603/R1-red-defect.txt`（baseline 页面 + 新 harness FAIL）必须随 fix commit 提交；fix 版本 R1 PASS；只有绿产物不得 ready。
- **negative（全局）**：本单无 Go 改动、不跑全量 `go test ./...` / 全量 `npm` 套件；前端仅定向 node 测试 + 单次 PC build + 4 个 DOM harness（新 1 + 旧 3），均不触发 P20 `E_LOCAL_FULL_SUITE`。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | esbuild 打包真实 `FaceReviewPage` + headless Chromium 真实 DOM render，断言队列列/行文本与弹窗/历史类型展示 |
| R2 | static | 两份文档 Markdown grep 断言（合并列新口径 + 独立列旧现行描述移除 + 弹窗/历史保留） |
| R3 | build | Node 22 纯函数单测 + ESLint no-undef/exit + PC vite build + 更新后的旧 DOM harness 回归 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3603.sh r1` | `docs/evidence/3603/R1-pc-merged-target.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_COLUMNS_OK=1` `R1_ID_TARGET_OK=1` `R1_TYPE_TARGETS_OK=1` `R1_UNSET_TARGET_OK=1` `R1_NO_TYPE_PREFIX_OK=1` `R1_MODAL_TYPE_OK=1` `R1_HISTORY_TYPE_OK=1` `R1_RENDER_ERRORS=0` `R1_NODE_EXIT=0`（esbuild + Chromium 真实 DOM render） | 9 个 token 取上述值 | 保留独立第二证件类型列 → `R1_COLUMNS_OK=0`；身份证行非身份证 → `R1_ID_TARGET_OK=0`；第二证件类型映射错 → `R1_TYPE_TARGETS_OK=0`；空类型显示身份证/空白/`-` → `R1_UNSET_TARGET_OK=0`；出现 `第二证件类型：` 前缀/旧 testid → `R1_NO_TYPE_PREFIX_OK=0`；弹窗/历史丢类型 → `R1_MODAL_TYPE_OK=0`/`R1_HISTORY_TYPE_OK=0`；渲染报错 → `R1_RENDER_ERRORS>0`；node 失败 → `R1_NODE_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3603.sh r2` | `docs/evidence/3603/R2-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_UI_MERGED=1` `R2_CASES_MERGED=1` `R2_OLD_COLUMN_ABSENT=1` `R2_MODAL_DOC_KEPT=1` | 4 个 token 取上述值 | ui.md/cases 缺合并列或历史兼容文案 → 对应 MERGED=0；保留独立列现行描述 → `R2_OLD_COLUMN_ABSENT=0`；删弹窗/历史类型说明 → `R2_MODAL_DOC_KEPT=0` | dev |
| R3 | `bash scripts/verify-3603.sh r3` | `docs/evidence/3603/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_NODE_UNIT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_ESLINT_EXIT=0` `R3_PC_BUILD_EXIT=0` `R3_LEGACY_3562_EXIT=0` `R3_LEGACY_3548_EXIT=0` `R3_LEGACY_3560_EXIT=0` | 7 个 token 取上述值 | 单测失败 → 对应 `*_EXIT` 非 0；未定义变量 → `R3_ESLINT_UNDEF>0`；ESLint/build 失败 → 对应 `*_EXIT` 非 0；旧 DOM harness 回归失败 → 对应 `R3_LEGACY_*_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3603/R1-pc-merged-target.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3603/R2-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3603/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3603/pre-ready-3603.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 队列列实现现状 | `frontend-pc/src/pages/admin/face-review/index.jsx:136-159` | 源码阅读：确认两列结构、`queue-review-target` 与 `queue-second-doc-type` 位置、`faceReviewKindLabel(` 接线 2 处 |
| 类型映射纯函数 | `frontend-pc/src/utils/faceReviewCheck.js:29-43` | 源码阅读：`SECOND_DOC_TYPE_LABELS` 四键与 `secondDocTypeLabel` 空值「未指定（历史数据）」 |
| 弹窗/历史类型展示 | `frontend-pc/src/components/FaceReviewModals.jsx:290-308,370-385`；`frontend-pc/src/pages/admin/face-review/index.jsx:480-489` | 源码阅读：确认合并队列列不影响弹窗/历史类型信息 |
| 既有测试面 | `scripts/verify-3562.mjs:1-260`、`scripts/verify-3562.sh:250-285`、`scripts/verify-3560.mjs:1-260`、`scripts/verify-3548.mjs:1-240`、`scripts/verify-3518.mjs:120-140`、`frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`frontend-pc/tests/faceReviewKind.test.mjs` | 读取并确认被翻转/保持断言清单（见 `## 被翻转的既有断言`） |
| 核心/用例文档权威 | `docs/spec/ui/ui.md:1081,1092,1958-1967`；`docs/cases/id-photos.md:186,193,493,501,516,522` | 读取并定位需改写的独立列/旧取值条款 |
| 端点权威 | `backend/main.go`（既有 `GET /api/admin/face-review/queue`、`GET /api/admin/face-review/history`） | 本单不改后端/API；前端继续消费既有响应字段 `kind` / `id_photo_other_type` / `second_doc_type`，无新端点、无参数/响应契约变化 |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/verify-3562.sh`、`scripts/verify-3560.sh`、`scripts/contract-tokens.sh` | 复用 `verify_lib_provenance` / `verify_lib_finish` / `verify_lib_emit`；新 runner 必须 `source scripts/verify-lib.sh` 并 `verify_lib_finish 3603`；Chromium 缺失 exit 2 不降级 |

**差异核对与损坏输入拒绝**

- 开工先 `git fetch origin --prune`；确认 `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、两份文档与旧 harness 相对 `origin/develop` 无他人同改；若相同修复已落地 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。
- 空值处理：`record` 为空/null 或非 `second_doc` →「身份证」；`id_photo_other_type` 为 null/undefined/空串/仅空白 → `第二证件（未指定类型）`；未知历史非空值回退原串（不丢值）；`secondDocTypeLabel('')` 仍返回「未指定（历史数据）」供弹窗/历史使用。
- 历史兼容：已认证/历史无类型第二证件行不得显示「身份证」、空白或 `-`；弹窗/历史详情继续显示类型或「未指定（历史数据）」，不阻塞通过。
- 工具预检：写 runner 前 `bash scripts/contract-tokens.sh --plan docs/evidence/3603/plan.md --checklist`；`bash -n scripts/verify-3603.sh`、`node --check scripts/verify-3603.mjs`；Chromium 缺失时 harness exit 2 + `CHROMIUM_NOT_FOUND`，不得当 PASS；PC esbuild/Vite 需 `frontend-pc/node_modules`（缺失时按既有做法从主树软链）。
- **静态扫描盲区与内联步骤**：
  - `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：PC 页面既有中文文案约定；仅新增「第二证件（未指定类型）」固定中文兼容文案，无多语言分支/机器名）。
  - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：PC 审核页入口 `/face-review` 由 `App.jsx` `ProtectedRoute` + `SysPermUserUpdate` 门控；角色=平台员工/系统管理员；操作=通过/驳回既有按钮；合并列与文案由 R1 真实 DOM 渲染并点击弹窗/历史验证；PC 非 weapp 无原生 HTML 探针行）。
  - `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：角色=平台审核员；入口=`/face-review` 待审核 Tab；状态=同用户 registration/identity/second_doc（含历史空类型）待审行；操作=通过/驳回；控件=行内按钮 + 弹窗；R1 验证可见文本与弹窗/历史类型展示；Verdict：REACHABLE）。
  - `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：无 `frontend-mobile` 改动；PC 以 R1/R3 Chromium DOM render 为 UI 证据）。
  - `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（内联：Issue 已含 Owner 放行的 `## 核心修改`，计划已列 `## Core Update` 并覆盖 ui.md/id-photos.md）。
  - `SKIP:CHECK_NOT_SELECTED contract-check`（内联：无 API/模型结构变更；`kind`/`id_photo_other_type` 既有字段形状不变，仅展示文案/列合并）。
  - `frontend-diag`（选中）：无 JS runtime error 报告，属 UI 展示收敛；按直接改造路径处理，不新增诊断日志。
  - `api-path-check`（选中）：无前端 API 调用改动/新端点；`frontend-pc/src/pages/admin/face-review/index.jsx` 既有 `faceReviewApi.queue/history/review` 调用与参数不变。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 合并为单一最左「认证对象」纯文本列，移除独立「第二证件类型」列与 `第二证件类型：` 前缀；使用 `data-testid="queue-review-target"` 承载合并值，移除 `queue-second-doc-type` | Architect（本单） | Issue 验收第 1、2、4 条明确：表头仅保留一个最左列「认证对象」、不再显示独立列与前缀、更新 `queue-second-doc-type` 断言/测试；Owner 已放行核心修改 | 若要求保留独立列或兼容旧 testid 节点 → 与 Owner 合并要求冲突，需 Owner 新口径再改计划 |
| D-2 行值映射：`second_doc` → 所选类型（学生证/教职工证/工作证/其他；未知历史值原串）；历史空类型 → 逐字 `第二证件（未指定类型）`；`registration`/`identity`/空/未知 →「身份证」 | Architect（本单） | Issue 验收第 2、3 条：身份证显示「身份证」、第二证件按所选类型显示、历史空类型明确兼容文案（例如 `第二证件（未指定类型）`）且不得空白或误导为身份证 | 若要求历史空类型用其他固定文案 → 需 Owner 明确并同步改 D1/R1/R2/docs 断言，回 Architect |
| D-3 弹窗/历史详情保持既有类型展示与空值文案「未指定（历史数据）」，不改 `FaceReviewModals.jsx` 与历史详情逻辑 | Architect（本单） | Issue 验收第 4 条：检查弹窗/审核历史仍能展示证件类型（不因合并列丢信息）；#3518/#3562 弹窗断言保持 | 若需统一历史空值文案为「第二证件（未指定类型）」→ 与既有 #3562 断言/快照口径冲突，需另立或 Owner 授权后改计划 |
| D-4 既有 harness 同步更新但保持 #3560/#3548/#3166 接线计数=2 与 #3562 token 名/期望值集合 | Architect（本单） | R1/R3 覆盖新行为与旧 harness 回归；D2 保留 `faceReviewKindLabel(record.kind) === '第二证件复审'` 判定；`verify-3562.mjs` 旧 token 名仅更新语义不改名，避免破坏历史合同 | 若旧 harness 更新后发现其它未列断言冲突 → 走 `root_cause: plan_gap` 回 Architect 补计划，不自行改旧合同 token 期望 |
| D-5 只改 PC 前端/文档/测试，不改后端、API、DB、移动端；无迁移/端点新增 | Architect（本单） | 后端队列字段已由 #3562 提供；本单仅展示列合并与文案；`## Out of Scope` 明确排除后端/移动端 | 若发现后端缺字段/需新端点 → 回 Architect 另立，不在本单扩面 |
| D-6 全量 gate 归属 | Architect（本单） | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 node 单测/ESLint/PC build/DOM harness | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-7 未知标签与选择器说明 | Architect（本单） | `WARN:CHECK_UNKNOWN_TAG enhancement/size:S/status:accepted` 为流程/规模标签非任务特征；实际任务特征 `code:js/doc/frontend-ux`，已选 5 模块（baseline 3 + api-path-check + frontend-diag） | 不阻塞；后续新增标签按 selector 重选模块 |
| D-8 文档口径同步 | Architect（本单） | `[Core Update Required]`：`docs/spec/ui/ui.md` 与 `docs/cases/id-photos.md` 按 Owner 合并列口径更新，并保留弹窗/历史类型展示及 #3548/#3560 既有词表条款 | 文档冲突未更新 → 不得 accept；如发现其它文档（api/spec/features）仍写独立列 → 评估是否阻塞，阻塞则回 Architect 纳入计划 |

## Out of Scope

- 不改后端 `backend/` 任何代码/测试：队列接口字段（`kind`/`id_photo_other_type`）与审核快照/历史接口已满足展示需求；无新增端点、参数、模型、migration。
- 不改 `frontend-mobile/` / H5 / weapp 页面与第二证件类型选择器（#3562 已完成并保持）。
- 不改 `frontend-pc/src/components/FaceReviewModals.jsx` 通过/驳回弹窗内容与类型只读行（`second-doc-history-type`/`second-doc-type-unset`），不改历史详情弹窗字段逻辑；不新增审核员类型选择控件。
- 不改队列其它列（用户/证件照片/自拍照/自拍视频/提交时间/操作）、行级空素材过滤（#3560 保持）、审核提交载荷与通知逻辑。
- 不改 `docs/spec/api/api.md`、`docs/spec/features.md`（无 API/功能字段变化；如 reviewer 认为需补注记，按 Follow-up 处理，不静默扩面）。
- 不运行全量 `go test ./...` / 全量前端套件；全量回归由 Gate-Board #2450 批次 gate 承担。
- 不含预生产部署/真机/浏览器人工复测（部署侧验收按 ops-followup 流程另行处理）。

## Dependencies

- none（无前置 Issue；不拆分：纯函数、页面列合并、文档与测试断言围绕同一展示口径，拆开会产生中间态/旧断言不一致）。

## Replay Availability

- 本单证据全部仓库内可复跑：R1 为 esbuild 打包真实 PC 页面 + headless Chromium 的真实 DOM 渲染（fixture 内联于 `scripts/verify-3603.mjs`，fetch stub 确定性可读）；R2 为文档静态 grep；R3 为 Node 22 纯函数单测 + ESLint + PC vite build + 更新后的 #3562/#3548/#3560 DOM harness 回归；红绿实证为同一 R1 harness 在 baseline 页面上的失败输出与 fix 版本通过输出。不需要 session / `.rpt` / `.dat` 回放，不依赖真机或外部服务；产物均为文本（每文件 < 1 MiB），无需 Seafile。
- 复跑命令：`for r in r1 r2 r3; do bash scripts/verify-3603.sh $r; done`（首遍若 evidence 产物尚未落盘由 `verify_lib_finish` 对账时报 MISS，落盘后复跑通过）。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 node 单测 + ESLint + PC build + 4 个 DOM harness（新 R1 + 旧 #3562/#3548/#3560）；全量套件由 Gate-Board #2450 波次承担。

### Workload

- Size: S
- Basis: 2 个前端源文件（`face-review/index.jsx` 列合并、`faceReviewCheck.js` 纯函数）+ 2 份文档（ui.md、id-photos.md）+ 1 个新 node 单测 + 4 个既有/新增证据脚本（verify-3603.sh/.mjs 新增；verify-3562/3560/3548 harness 适配）+ 3 条合同行（1 render + 1 static + 1 build/回归）；无后端/迁移/端点/依赖变更
- Confidence: high

### Files（变更文件清单）

实现与文档：

- `frontend-pc/src/utils/faceReviewCheck.js`
- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`

测试与证据脚本：

- `frontend-pc/tests/faceReviewTarget-3603.test.mjs`
- `scripts/verify-3603.sh`
- `scripts/verify-3603.mjs`
- `scripts/verify-3562.mjs`
- `scripts/verify-3562.sh`
- `scripts/verify-3560.mjs`
- `scripts/verify-3548.mjs`

证据产物与簿记：

- `docs/evidence/3603/plan.md`
- `docs/evidence/3603/R1-pc-merged-target.txt`
- `docs/evidence/3603/R1-red-defect.txt`
- `docs/evidence/3603/R2-docs.txt`
- `docs/evidence/3603/R3-regression-build.txt`
- `docs/evidence/3603/evidence.json`
- `docs/evidence/3603/pre-ready-3603.json`

*Model: DeepSeek V4.1 Flash 1214*

