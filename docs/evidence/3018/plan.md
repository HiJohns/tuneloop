## Accepted Plan — #3018 `ui.md` 示例代码路径注释收敛（真实路径 or 显式示意）+ 机器判据（Rev 1）

**Tags**: doc, meta

> **Architect 裁定摘要（`origin/develop` @ `2e87bbf77`）**
>
> 1. **实测确认**：`docs/spec/ui/ui.md` 共 **11** 个 fence 首行带路径 token —— 2 个真实（§3.4/§3.5 的
>    `frontend-pc/src/App.jsx` + `frontend-pc/src/config/menuPermissions.js`，由 #3001 修好），
>    **9 个指向不存在的文件**（Issue 报的 7 个 `//` + §4.2/§4.3 各 1 个 `<!-- … .wxml -->`，Issue 正文未统计后两个）。
> 2. **判定分三类**：§3.3 = **as-built 口径错位**（真实页面 `frontend-pc/src/pages/Dashboard.jsx` 存在）；
>    §3.7 = **已废弃**（`/admin/assets/:id/trail` 未注册，能力由乐器详情页 `ActivityLogTab` 日志视图取代，
>    同文件已写明「不再有流转轨迹」）；§3.6/§3.8/§3.9/§4.2/§4.3 = **未实现的设计稿**。
> 3. **收敛方式**：§3.3 改真实路径（并标注「示意片段，非逐行 as-built」）；其余 8 个 fence 加机器可识别的
>    `doc-example: illustrative` 标记 + 原因 + 需求来源。**不**删除示例、**不**新建任何页面/组件目录。
> 4. **判据前移**：新增 `scripts/check-doc-paths-3018.sh`（r1–r3）把「fence 首行路径必须存在，
>    或该 fence 被显式标记为示意」变成机器判据；修前（fix 父提交）采样必须 **红（9 条未解析）**，
>    修后必须 **绿（0 条未解析）**。#3001 的 runner 与证据**不改**（D2）。
> 5. **不改覆盖度声明**：`ui.md:5` / `ui.md:3785` 的「15/16」是 `features.md` 16 行口径，
>    与本单的 UI 原子组件清单不同轴（D6）；`features.md` 的「流转轨迹」bullet 描述的**能力**
>    已由 `ActivityLogTab` 交付，属真实能力，不改（D7）。

### 0. 现状判定（逐条实测）

> **行号口径**：下表行号由 `git show origin/develop:docs/spec/ui/ui.md | awk 'NR==…'` 取得。
> Issue #3018 正文给的 `1849 / 2116 / 2259 / 2363 / 2482 / 3606 / 3715` 与实文件存在 **−4 偏移**
> （同一 `git show` 管道的行号统计差异）。因此本计划**以小节锚为准**，不把行号写进断言。

| # | 小节锚 | 当前 fence 首行 | 该路径在 `origin/develop` | 判定 |
|---|--------|-----------------|---------------------------|------|
| 1 | §3.3（awk NR 1853） | `// pages/Dashboard/index.tsx` | MISS；真实页面 `frontend-pc/src/pages/Dashboard.jsx` **存在** | **as-built 错位** → 改真实路径 + 「示意片段」注 |
| 2 | §3.6（NR 2120） | `// pages/PricingMatrix/index.tsx` | MISS；仓库无此类名（`git grep PricingMatrix` = 0）；`/admin/pricing-matrix` 未注册 | **未实现** → 示意标记（需求来源 `features.md` §三.2「定价矩阵」；现状 `/pricing/config` 仅配置表单） |
| 3 | §3.7（NR 2263） | `// pages/AssetTrail/index.tsx` | MISS；`/admin/assets/:id/trail` 未注册；`ui.md` 同文件写明「不再有流转轨迹」，能力由 `frontend-pc/src/pages/admin/instrument/Detail.jsx` 的 `ActivityLogTab` 取代 | **已废弃** → 示意标记 + 取代说明 |
| 4 | §3.8（NR 2367） | `// pages/AssetsMap/index.tsx` | MISS；`/admin/assets/map` 未注册；无 features 行 | **未实现** → 示意标记（未立项） |
| 5 | §3.9（NR 2486） | `// components/ShadowUserBadge/index.tsx` | MISS；`is_shadow` 仅后端字段，前端无该组件 | **未实现** → 示意标记（未立项） |
| 6 | §4.2（NR 3591） | `<!-- components/AssetCard/index.wxml -->` | MISS；无 `is_display` 之外的卡片组件目录 | **未实现** → 示意标记（未立项） |
| 7 | §4.2（NR 3610） | `// components/AssetCard/index.tsx` | MISS | **未实现** → 示意标记（未立项） |
| 8 | §4.3（NR 3696） | `<!-- components/OwnershipProgressBar/index.wxml -->` | MISS | **未实现** → 示意标记（未立项） |
| 9 | §4.3（NR 3719） | `// components/OwnershipProgressBar/index.tsx` | MISS | **未实现** → 示意标记（未立项） |
| 10 | §3.4（NR 1950）/ §3.5（NR 2041） | `// 菜单 owner：frontend-pc/src/App.jsx … menuPermissions.js` | 两条路径**均存在** | 真实 → **不动**（#3001 已收敛） |
| 11 | §4.1（NR 3577–3583） | 6 行原子组件表（`AssetCard` / `OwnershipProgressBar` / `ShadowUserBadge` / `PricingMatrixGrid` / `AssetTimeline` / `AssetsMap`） | 6 个组件**均未实现**且表内无「未实现」标注 | 同一类「文档说得到、代码找不到」→ 表下加 1 行设计稿说明 |
| 12 | 文档头（NR 5）/ §7 覆盖度（NR 3785） | 「已实现 15/16；未实现 1 项：白标化」 | 口径 = `features.md` 16 行 | **不改**（不同轴，D6） |

- 生成口径（可复现）：`git show origin/develop:docs/spec/ui/ui.md | awk '/^```/{inf=!inf; first=1; next} inf&&first{first=0; if ($0 ~ /\.(jsx|tsx|wxml)/) printf "%d: %s\n", NR, $0}'`
  → 11 行，其中 2 行是 §3.4/§3.5 的 owner 注释（存在），其余 9 行缺失。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. 文档 = `docs/spec/ui/ui.md`（`origin/develop` @ `2e87bbf77`）；本单只改该文件的三处面（§3.3 / 6 个未实现小节 / §4.1 说明）+ 文档头 1 行规则；
  2. 代码真伪 = `git ls-tree -r --name-only <ref>` 与 `git cat-file -e <ref>:<path>`（**不用**工作树 `ls`，避免未跟踪文件造成假绿）；
  3. 能力归属 = `docs/spec/features.md` §三.2 / §三.5 + `frontend-pc/src/App.jsx` 的路由注册表（`/admin/pricing-matrix`、`/admin/assets/:id/trail`、`/admin/assets/map` 均**未注册**）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL` 回 Architect，不自行扩围）：
  1. `git show HEAD:docs/spec/ui/ui.md | awk …`（同 §0 口径）→ **11** 行；其中 §3.4/§3.5 的 2 行路径存在；
  2. 9 条缺失路径逐条 `git cat-file -e HEAD:<path>` 全部 **MISS**；`frontend-pc/src/pages/Dashboard.jsx` **存在**；
  3. `git grep -n "PricingMatrix\|AssetTrail\|AssetsMap\|ShadowUserBadge\|OwnershipProgressBar" -- frontend-pc/src frontend-mobile/src` = **0**（确认仍无实现，未被他人补齐）；
  4. `ls scripts/check-doc-paths-3018.sh` = 不存在（新脚本名未被占用）；`scripts/check-doc-paths-3001.sh` 存在且**不在本单改动面**。
- **损坏输入拒绝规则**：
  1. 若某 fence 首行同时含「真实路径」与「示意标记」→ 按**示意**处理并额外要求 `未实现`/`已废弃` 与 `需求来源：`（避免「标了示意就不校验」的绕过，D1）；
  2. 若 `git show HEAD:docs/spec/ui/ui.md` 失败或 awk 解析出的 fence 数 **< 9** → 解析护栏判红（`UI_FENCE_PARSE_SUSPECT`；防「把 fence 改成散文后 0 未解析」假绿，D9）；
  3. 若 fix 父提交采样不是 **9** 条未解析 → 说明基线已变（有人先修了）→ 回 Architect 复核红样锚，**不得**改期望值迁就（`pre-ready.md` §6 Plan-Deviation Guard）。
- **工具盲区（显式登记）**：
  1. 扫描器只认 **fence 首行**（与 Issue 判据一致）；fence 内部后续注释里的路径不在本单判据内（登记为已知边界，第三处需要时再抽象，D2）；
  2. 只认 `jsx/tsx/js/ts/mjs/wxml/html` 扩展名 token；无扩展名的 `src/foo` 目录 token 不计入（避免误判）；
  3. 静态断言不能证明「读者体验」；真实可用性由评审按 §0 的 12 行逐条核对（D10，沿用 #3001 D5 豁免口径）。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| C1 | `docs/spec/ui/ui.md` §3.3 | fence 首行 `// pages/Dashboard/index.tsx` → `// frontend-pc/src/pages/Dashboard.jsx（示意片段：stats 为示例值，非逐行 as-built）`；示例代码正文**不改** |
| C2 | `docs/spec/ui/ui.md` §3.6 / §3.8 / §3.9 / §4.2（×2）/ §4.3（×2） | 8 个 fence 首行改为 `doc-example: illustrative` 标记行（`//` 注释或 `<!-- -->` 包裹），逐条写「未实现」+ 需求来源（`features.md` 小节或「未立项」）；示例正文**不改** |
| C3 | `docs/spec/ui/ui.md` §3.7 | 同 C2，但语义为「**已废弃**：路由未注册，能力由乐器详情页 `ActivityLogTab` 日志视图取代（见 §3.13）」 |
| C4 | `docs/spec/ui/ui.md` §4.1 | 组件表下新增 1 行 `> 上表 6 个原子组件为 v2.0 设计稿清单，当前仓库均未实现（§4.2 / §4.3 的示例已标注「示意」）。` |
| C5 | `docs/spec/ui/ui.md` 文档头（§0「覆盖度」块之后） | 新增 1 行编写规则：`> fence 示例代码首行若写文件路径，必须指向仓库中真实存在的文件；未实现的示例必须标注 doc-example: illustrative 并写明原因与需求来源（scripts/check-doc-paths-3018.sh 校验）。` |
| C6 | `scripts/check-doc-paths-3018.sh`（新增） | 证据 runner：`r1` HEAD 全量 fence 清点 + 语义落点；`r2` 红绿对照（fix 父提交 vs HEAD，同一扫描器）；`r3` 范围守卫（无产品代码 / 无幽灵目录 / 未改 #3001 面）。首行 provenance、末行 `# RESULT=PASS/FAIL`、dirty 判 FAIL；`path_exists` 用 `git ls-tree` + `git cat-file -e` |
| C7 | `docs/evidence/3018/` 下的 R1/R2/R3 文本产物 + `pre-ready-3018.json` + `evidence.json` + `plan.md` + `work-summary.md` + `changed-files.txt` |

### 3. 语义变更：保持 / 翻转

| # | 既有断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | §3.4/§3.5 菜单 owner 路径注释（#3001 R2） | 真实且被 `check-doc-paths-3001.sh r2` 校验 | **保持**（本单不触碰这两处，C1–C5 均不涉及） | §0 #10；D2 |
| F2 | `README.md` 结构树判据（#3001 R1） | 全绿 | **保持**（本单不改 README，也不改该 runner） | D2 |
| F3 | `ui.md` 9 处 fence 首行「伪路径」 | 无任何校验（读者视为实现坐标） | **翻转**：§3.3 → 真实路径；其余 8 处 → 显式示意（带原因 + 需求来源） | Issue `proposed_acceptance` 1–2 |
| F4 | §4.1 原子组件表「6 个组件」的隐含已实现语义 | 表内无未实现标注 | **翻转**：加 1 行设计稿说明（不逐行改表） | §0 #11 |
| F5 | 「文档能否被机器校验」这一层 | 无 fence 判据 | **新增**：`check-doc-paths-3018.sh` r1–r3 纳入证据链 | Issue `proposed_acceptance` 3 |

> 注：F1/F2 为**保持**项（不得因本单而回归）；F3/F4 是同一文档的语义修正（不涉产品行为）；F5 为新增判据。
> 本单**不翻转任何代码侧断言**（纯文档）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 fence 清点与语义落点：11 个 fence 首行（3 真实 + 8 示意），§3.3 指向真实 Dashboard、§3.7 写明废弃与取代、§4.1 有设计稿说明、文档头有规则行、无未解析项 | `docs/spec/ui/ui.md`、`scripts/check-doc-paths-3018.sh` | `bash scripts/check-doc-paths-3018.sh r1` | 修后 HEAD（Node 无关，纯 git 判据） | 仓库文档 | `UI_FENCE_TOTAL=11`、`UI_FENCE_PARSE_SUSPECT=0`、`UI_FENCE_REAL_PATHS=3`、`UI_FENCE_ILLUSTRATIVE=8`、`UI_FENCE_UNRESOLVED=0`、`UI_ILLUSTRATIVE_UNREASONED=0`、`UI_303_ASBUILT_PATH=1`、`UI_MARKED_SECTIONS=6`、`UI_37_SUPERSEDED=1`、`UI_41_DESIGN_ONLY_NOTE=1`、`UI_RULE_DOCUMENTED=1`、`R1_OK=1` | R1 |
| R2 红绿对照：同一扫描器对 fix 父提交判红（9 条未解析、0 示意），对 HEAD 判绿（0 未解析） | `scripts/check-doc-paths-3018.sh`、fix 父提交快照 | `bash scripts/check-doc-paths-3018.sh r2` | `BASE_REF=<fix 父提交>` 与 HEAD | 仓库文档 | `R2_BASE_KIND=parent`、`R2_BASE_FENCE_UNRESOLVED=9`、`R2_BASE_ILLUSTRATIVE=0`、`R2_HEAD_FENCE_UNRESOLVED=0`、`R2_RED_GREEN=1`、`R2_OK=1` | R2 |
| R3 范围守卫：改动面仅 `ui.md` + 新脚本 + `docs/evidence/3018/`；产品代码 0；6 个幽灵目录仍不存在；未改 #3001 runner/证据 | `docs/spec/ui/ui.md`、`scripts/check-doc-paths-3018.sh`、`docs/evidence/3018/R1-ui-fences.txt`、`docs/evidence/3018/R2-baseline-red.txt`、`docs/evidence/3018/R3-scope-guard.txt` | `bash scripts/check-doc-paths-3018.sh r3` | 修后 HEAD（`FIX_SHA` … `HEAD` diff） | 仓库 | `SCOPE_PRODUCT_CODE=0`、`SCOPE_FORBIDDEN_FILES=0`、`SCOPE_3001_UNTOUCHED=1`、`UI_PHANTOM_DIRS=0`、`R3_OK=1` | R3 |
| R4 pre-ready 门禁（静态 + 证据 + 门禁） | `docs/evidence/3018/pre-ready-3018.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3018 --summary-file docs/evidence/3018/work-summary.md --changed-files docs/evidence/3018/changed-files.txt --evidence-file docs/evidence/3018/evidence.json --report docs/evidence/3018/pre-ready-3018.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3018` | 仓库 + 门禁 | `summary.result=PASS`、`fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/check-doc-paths-3018.sh r1` | `docs/evidence/3018/R1-ui-fences.txt` | exit 0；产物首行 provenance；含 `UI_FENCE_TOTAL=11`、`UI_FENCE_PARSE_SUSPECT=0`、`UI_FENCE_REAL_PATHS=3`、`UI_FENCE_ILLUSTRATIVE=8`、`UI_FENCE_UNRESOLVED=0`、`UI_ILLUSTRATIVE_UNREASONED=0`、`UI_303_ASBUILT_PATH=1`、`UI_MARKED_SECTIONS=6`、`UI_37_SUPERSEDED=1`、`UI_41_DESIGN_ONLY_NOTE=1`、`UI_RULE_DOCUMENTED=1`、`R1_OK=1`；末行 `# RESULT=PASS` | 12 个 token 全为期望值 | 任一 fence 仍指不存在的路径且无示意标记（`UI_FENCE_UNRESOLVED>0`）、示意标记缺「未实现/已废弃」或缺「需求来源：」（`UI_ILLUSTRATIVE_UNREASONED>0`）、§3.3 仍写 `pages/Dashboard/index.tsx`（`UI_303_ASBUILT_PATH` 判红）、§3.7 未写取代关系（`UI_37_SUPERSEDED` 判红）、§4.1 无说明（`UI_41_DESIGN_ONLY_NOTE` 判红）、fence 解析数 < 9（解析护栏判红）→ 失败 | dev |
| R2 | `bash scripts/check-doc-paths-3018.sh r2` | `docs/evidence/3018/R2-baseline-red.txt` | exit 0；含 `R2_BASE_KIND=parent`、`R2_BASE_FENCE_UNRESOLVED=9`、`R2_BASE_ILLUSTRATIVE=0`、`R2_HEAD_FENCE_UNRESOLVED=0`、`R2_RED_GREEN=1`、`R2_OK=1`；末行 `# RESULT=PASS` | 6 个 token 全为期望值 | 修前采样不是 9（说明扫描器漏解析或基线已变）、修后仍 >0、或红样取自工作树而非 `git show <fix 父提交>` → 失败 | dev |
| R3 | `bash scripts/check-doc-paths-3018.sh r3` | `docs/evidence/3018/R3-scope-guard.txt` | exit 0；含 `SCOPE_PRODUCT_CODE=0`、`SCOPE_FORBIDDEN_FILES=0`、`SCOPE_3001_UNTOUCHED=1`、`UI_PHANTOM_DIRS=0`、`R3_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | diff 触及 `frontend-pc/**` / `frontend-mobile/**` / `backend/**`（`SCOPE_PRODUCT_CODE>0`）、新增 6 个幽灵目录之一（`UI_PHANTOM_DIRS>0`）、改动 `scripts/check-doc-paths-3001.sh` 或 `docs/evidence/3001/**`（`SCOPE_3001_UNTOUCHED` 判红）→ 失败 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3018 --summary-file docs/evidence/3018/work-summary.md --changed-files docs/evidence/3018/changed-files.txt --evidence-file docs/evidence/3018/evidence.json --report docs/evidence/3018/pre-ready-3018.json` | `docs/evidence/3018/pre-ready-3018.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行 / P13 未 push / P14 provenance 失配 / P5 `E_GATE_SCOPE_UNBOUND`）→ 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 修后 HEAD 的 `docs/spec/ui/ui.md`：11 个 fence 首行（3 真实路径 + 8 个 `doc-example: illustrative`），§4.1 说明行、文档头规则行各 1 行 | 读者打开 `docs/spec/ui/ui.md` 对应小节；扫描器入口 `scripts/check-doc-paths-3018.sh r1` | `docs/evidence/3018/R1-ui-fences.txt`（文本，逐行 `FENCE=<NR> <KIND> <RESULT>` + 汇总 token） |
| R2 | `git show <fix 父提交>:docs/spec/ui/ui.md`（修前）与 `git show HEAD:docs/spec/ui/ui.md`（修后） | 同一扫描器两次采样（`r2`） | `docs/evidence/3018/R2-baseline-red.txt` |
| R3 | 修后 HEAD 相对 fix 提交的 `git diff --name-only`；6 个幽灵路径 `git ls-tree` 查询 | `r3` | `docs/evidence/3018/R3-scope-guard.txt` |
| R4 | 修后 HEAD（干净树、已 push `origin/issue-3018`） | `pre-ready-check.sh` | `docs/evidence/3018/pre-ready-3018.json`（gate JSON） |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；产物必须在 fix commit **之后**生成。
- **自检结论**：每份文本产物末行必须为 `# RESULT=PASS`，且 `<RN>_OK=1` 存在。
- **R1**：`UI_FENCE_TOTAL=11`（逐条列出 `FENCE=` 明细行，可用于人工复核）；`UI_FENCE_REAL_PATHS=3`（§3.3 + §3.4/§3.5 两条 owner 注释）；`UI_FENCE_ILLUSTRATIVE=8`；`UI_FENCE_UNRESOLVED=0`；`UI_ILLUSTRATIVE_UNREASONED=0`（每个示意标记行必须同时含 `未实现` 或 `已废弃` **且** 含 `需求来源：`）；`UI_303_ASBUILT_PATH=1`（§3.3 首行含 `frontend-pc/src/pages/Dashboard.jsx` 且该路径存在）；`UI_MARKED_SECTIONS=6`（§3.6/§3.7/§3.8/§3.9/§4.2/§4.3 首个 fence 均带标记）；`UI_37_SUPERSEDED=1`（§3.7 标记行含 `ActivityLogTab`）；`UI_41_DESIGN_ONLY_NOTE=1`；`UI_RULE_DOCUMENTED=1`。
- **R2**：`R2_BASE_KIND=parent`（红样来自 fix 父提交，不是工作树、不是复制进仓库的副本）；`R2_BASE_FENCE_UNRESOLVED=9`；`R2_BASE_ILLUSTRATIVE=0`；`R2_HEAD_FENCE_UNRESOLVED=0`；`R2_RED_GREEN=1`。**负例**：把 §3.6 的标记改回 `// pages/PricingMatrix/index.tsx` → R1/R2 同时变红（证明断言可证伪，D9）。
- **R3**：`SCOPE_PRODUCT_CODE=0`（diff 不含 `frontend-pc/`、`frontend-mobile/`、`backend/`）；`SCOPE_FORBIDDEN_FILES=0`（doc 面只允许 `docs/spec/ui/ui.md`）；`SCOPE_3001_UNTOUCHED=1`；`UI_PHANTOM_DIRS=0`（`pages/PricingMatrix`、`pages/AssetTrail`、`pages/AssetsMap`、`components/ShadowUserBadge`、`components/AssetCard`、`components/OwnershipProgressBar` 均仍不存在）。
- **R4**：`jq -r .summary.result` = `PASS` 且 `.summary.fail` = `0`。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 go 测试行 → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3018/R1-ui-fences.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3018/R2-baseline-red.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3018/R3-scope-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3018/pre-ready-3018.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3018/evidence.json`：`schema_version=1`、`issue=3018`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且带 `exit=0`、`pass=true`、`negative_result`。
- 自由产物（非合同产物）：`docs/evidence/3018/plan.md`、`docs/evidence/3018/work-summary.md`、`docs/evidence/3018/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 文档 fence 首行 → 路径存在性/示意标记静态断言（`UI static exemption`，D10） |
| R2 | static | 修前红样 + 修后绿样（同一扫描器、红样取自 fix 父提交） |
| R3 | static | 改动面与幽灵目录静态断言 |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 判据 = 「fence 首行若写文件路径，必须存在于 fix commit 树；否则必须显式标注 `doc-example: illustrative` + 原因（`未实现`/`已废弃`）+ `需求来源：`」；由 `scripts/check-doc-paths-3018.sh` 唯一实现。**不接受**人工目视结论；**不接受**「只加示意标记不写原因」的绕过 | 本计划锁定；Issue `proposed_acceptance` 3 |
| D2 | **不改** `scripts/check-doc-paths-3001.sh` 与 `docs/evidence/3001/**`（#3001 已关闭，其 runner/证据是冻结产物）；本单新增独立 runner。两者共用的 `path_exists`（3 行 git plumbing）属必要重复，**不**抽公共框架（Rule of Three：第三处需要时再抽象） | Acceptance Freeze（`instructions.md` §7.2a）；#3001 D1 |
| D3 | §3.3 fence 首行改为真实路径 `frontend-pc/src/pages/Dashboard.jsx`，并注明「示意片段：stats 为示例值，非逐行 as-built」。示例代码正文**不改**（本单不承诺逐行对齐，避免把文档编辑扩大为"重写示例"） | §0 #1；Issue `proposed_acceptance` 1 |
| D4 | §3.6/§3.8/§3.9/§4.2（2 个 fence）/§4.3（2 个 fence）共 8 个 fence 标记为 `doc-example: illustrative` + 「未实现」+ 需求来源（`features.md` 小节或「未立项」）。**不删除**示例、**不新建**任何页面/组件目录 | §0 #2/#4–#9；Issue `proposed_acceptance` 2 |
| D5 | §3.7 判定为**已废弃**（不是「待实现」）：`/admin/assets/:id/trail` 未注册；能力由 `frontend-pc/src/pages/admin/instrument/Detail.jsx` 的 `ActivityLogTab` 日志视图取代（`ui.md` §3.13 与「不再有流转轨迹」表述一致）。标记行必须含 `ActivityLogTab` | §0 #3；`git grep ActivityLogTab` 命中 `frontend-pc/src/pages/admin/instrument/Detail.jsx` |
| D6 | **不改** `ui.md:5` / `ui.md:3785` 的「已实现 15/16；未实现 1 项：白标化」：其口径是 `features.md` 的 16 个功能行，与本单的「原子组件清单 / UI 设计小节」不同轴；直接改会制造新的口径矛盾 | §0 #12 |
| D7 | **不改** `docs/spec/features.md`：其「流转轨迹：查看单台资产从入库到转售的全路径轨迹」描述的是**能力**，该能力已由日志视图交付，属真实能力；本单只收敛 UI 设计小节与 fence 坐标 | D5；`features.md` §三.5 |
| D8 | **不恢复/新建** 6 个未实现组件/页面目录，**不新增产品代码**（含 `frontend-pc`/`frontend-mobile`/`backend`）；本单是文档 + 只读判据 | Issue `proposed_acceptance` 4；R3 |
| D9 | 红样锚 = fix 提交的**父提交**（`git show <parent>:docs/spec/ui/ui.md`），不把旧文档复制进仓库、不取工作树；`UI_FENCE_TOTAL ≥ 9` 为解析成功护栏（防「fence 改散文 → 0 未解析」假绿）。修前 `UNRESOLVED` 必须恰为 9，否则 `PRECONDITION_FAIL` 回 Architect（禁止改期望值迁就基线） | #3001 D6/D7 同口径 |
| D10 | 本单为纯文档任务：R1–R3 断言为 `evidence_type: static`，**UI static exemption（Owner 豁免）**沿用 #3001 D5 / #2674 D9 / #2703 D6 / #2733 D6；真实读者可用性由评审按 §0 的 12 行逐条核对 | Architect / Owner |
| D11 | `historical_baseline` = 修前 11 个 fence 中 9 条路径不存在（父提交采样，0 示意标记）；`target_semantics` = 3 条真实路径 + 8 条显式示意（含原因与需求来源），未解析 0 | 本计划锁定 |

### 10. Out of Scope

- 不改任何产品代码（`frontend-pc/**`、`frontend-mobile/**`、`backend/**`）。
- 不新建/恢复 `frontend-pc/src/pages/PricingMatrix`、`pages/AssetTrail`、`pages/AssetsMap`、`components/ShadowUserBadge`、`components/AssetCard`、`components/OwnershipProgressBar`。
- 不改 #3001 的 runner `scripts/check-doc-paths-3001.sh` 与其证据 `docs/evidence/3001/**`。
- 不改 `docs/spec/features.md`（D7）、不改 `ui.md` 的 §1.1 / §2.x / §3.0–§3.2 / §3.4–§3.5 / §3.10–§3.24 / §5–§7 正文（除 §4.1 说明行与文档头规则行）。
- 不改 `README.md`、`docs/archive/**`、历史报告与生成型清单（`docs/en/*_report.md`、`docs/ops/i18n-inventory.md`）。
- 不做通用文档解析框架重构（D2）；不改 `docs/spec/ui/ui.md` 的示例代码正文（D3）。
- 不跑全量 `npm run build` / `go test`（纯文档 + 只读 git 判据）。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 读者照 §3.3 找 `pages/Dashboard/index.tsx` 落空（页面其实存在） | 阅读 Dashboard 小节 | 示例首行是历史路径，页面迁移后未同步 | 无 fence 路径判据 | 其余 8 个 fence | 文档层 | 父提交 `UNRESOLVED=9` → HEAD `0` | R1 `UI_303_ASBUILT_PATH` |
| 读者以为定价矩阵/资产地图/流转轨迹/资产卡等已实现 | 阅读 §3.6–§3.9 / §4.2–§4.3 | 设计稿与 as-built 混排，无「未实现」标注 | 同上 | §4.1 原子组件表 | 文档层 | 示意标记 0 → 8 | R1 `UI_MARKED_SECTIONS` + `UI_ILLUSTRATIVE_UNREASONED=0` |
| 「已废弃」被当成「待实现」，重复排期 | 阅读 §3.7 | 流转轨迹已被日志视图取代但文档未写 | 无取代关系断言 | 其它被取代小节 | 文档层 | 标记行含 `ActivityLogTab` | R1 `UI_37_SUPERSEDED`（D5） |
| 用「示意」标记绕过校验（标记了但不说为什么） | 想快速转绿 | 标记无原因/来源要求 | 无标记内容断言 | 任何新加示例 | 判据层 | `UI_ILLUSTRATIVE_UNREASONED>0` 判红 | D1 + R1 断言 |
| 把 fence 改成散文后「0 未解析」假绿 | 图省事删掉示例 | 无解析下限护栏 | 无下限 | 任何扫描器 | 判据层 | `UI_FENCE_TOTAL=11` + `PARSE_SUSPECT` 护栏 | D9 |
| 顺手补齐 6 个页面「让文档变真」 | 看到 404 路径就动手实现 | 把「文档修正」误当「功能实现」 | 无范围守卫 | §3.6–§3.9 | 范围层 | Out of Scope + R3 `UI_PHANTOM_DIRS=0` | D8 |
| 顺手改 `features.md` 覆盖度「15/16」 | 觉得口径不一致 | 两个不同轴的口径混用 | 无口径权威标注 | `ui.md:5` / `:3785` | 范围层 | D6/D7 显式锁定 | Decision Lock |
| 为证明红样把旧文档复制进仓库 | 想留下「修前状态」 | 用文件副本代替 `git show` | 无红样来源断言 | 其它红绿证据 | 判据层 | `R2_BASE_KIND=parent` | D9 |

### 12. Files（变更文件清单）

- `docs/spec/ui/ui.md`
- `scripts/check-doc-paths-3018.sh`
- `docs/evidence/3018/R1-ui-fences.txt`
- `docs/evidence/3018/R2-baseline-red.txt`
- `docs/evidence/3018/R3-scope-guard.txt`
- `docs/evidence/3018/pre-ready-3018.json`
- `docs/evidence/3018/evidence.json`
- `docs/evidence/3018/plan.md`
- `docs/evidence/3018/work-summary.md`
- `docs/evidence/3018/changed-files.txt`

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §3.3 | fence 首行为 `// pages/Dashboard/index.tsx`（不存在） | 改为 `// frontend-pc/src/pages/Dashboard.jsx（示意片段：stats 为示例值，非逐行 as-built）` | 页面真实存在，读者需要正确坐标；示例代码本身保持示例定位（D3） |
| `docs/spec/ui/ui.md` §3.6 / §3.7 / §3.8 / §3.9 / §4.2（×2）/ §4.3（×2） | 8 个 fence 首行为不存在的 `pages/*`/`components/*` 路径 | 首行改为 `doc-example: illustrative` + 「未实现」或「已废弃」+ `需求来源：`（`features.md` 小节或「未立项」）；§3.7 额外写明 `ActivityLogTab` 取代关系 | 消除「文档说得到、代码找不到」（#2956/#3001 同判据）；把「未实现/已废弃」变成显式语义而不是隐含 |
| `docs/spec/ui/ui.md` §4.1 | 原子组件表列 6 个组件，无未实现标注 | 表下新增 1 行：6 个原子组件为 v2.0 设计稿清单，当前仓库均未实现 | 表格同样构成「文件/组件坐标」的暗示，需与 §4.2/§4.3 的示意标记一致 |
| `docs/spec/ui/ui.md` 文档头 | 无 fence 编写规则 | 新增 1 行规则：fence 首行路径必须真实存在，未实现必须标注 `doc-example: illustrative` + 原因 + 需求来源 | 让规则对后续作者可见，而不是只存在于脚本里（防止下一次回归） |

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 本单为**纯文档 + 只读判据**：不跑 `npm run build` / `build:weapp` / `go test`，全量回归由批次波次（#2450，`type:batch`）承担。
> 若 #2450 在 `/work` 前关闭 → 显式记录理由或改跑全量 gate，不静默跳过。

### Workload

- Size: M
- Basis: 2 个实现面文件（`docs/spec/ui/ui.md` 的 9 个 fence + 2 处说明行；新增 `scripts/check-doc-paths-3018.sh` r1–r3）+ 4 条证据行（R1–R3 + pre-ready）；无产品代码、无 migration、无 API/DB 契约变更、无外部依赖
- Confidence: high（修前 9 条缺失与 2 条真实路径已逐条静态核对；红绿用同一扫描器对 fix 父提交与 HEAD 采样）

*Model: DeepSeek V4.1 Flash 1017*

