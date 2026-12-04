## Accepted Plan — #3001 文档路径与真实树同步：README 结构树 + ui.md 菜单小节（Rev 1）

Tags: doc, doc-path-drift

> **Architect 裁定摘要（develop @ `1df1b9f7a`）**
>
> 1. **前提已成立**：#2956 已合入（PR #2999，develop `1df1b9f7a`）——`frontend-pc/src/components/BrandProvider/` 与
>    `frontend-pc/src/pages/Login/` 已删除，`docs/spec/ui/ui.md` §1.1 / §3.2 已改为真实口径。
>    但 `README.md` 的 `## 📁 项目结构` 树**不在** #2956 的 `### Files` 内，仍逐字列出已删除路径与多处
>    「文档说得到、代码找不到」的条目。
> 2. **本单判据 = 路径存在性**，不是人工目视：新增 `scripts/check-doc-paths-3001.sh` 把文档里的树/路径注释
>    解析成仓库相对路径，逐个用 `git ls-tree` 校验；修前对 `BASE_REF` 采样必须**红**（≥10 条缺失），修后必须**绿**
>    （`README_TREE_MISSING=0`、`UI_STALE_LAYOUT_PATHS=0`）。
> 3. **范围**（严格两处，与 #3001 登记一致）：① `README.md` 项目结构树；② `docs/spec/ui/ui.md` 的菜单结构小节
>    （§3.4 / §3.5 的 `// layouts/**/menu.tsx` 注释指向不存在的 `frontend-pc/src/layouts/`）。
>    历史报告（`docs/en/*_report.md`、`docs/ops/i18n-inventory.md`）与归档**不改**（见 Out of Scope）。
> 4. **不做**：不改任何产品代码；不恢复 `layouts/` 目录；不为「示意」保留不可校验的路径（要么写真实路径，要么显式标注
>    「示意，非逐文件清单」并由 checker 跳过该段）。
> 5. 本单无 UI 渲染面（纯文档）：所有行 `evidence_type: static`（**UI static exemption / Owner 豁免**，见 D5），
>    机器判据为 checker token，不依赖 grep 文案。

### 0. 现状判定（逐条，`origin/develop` 可复现）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `README.md:415` 起 `## 📁 项目结构` 唯一 fenced 树（约 46 行） | 树中路径未随仓库演进更新 | 本单主目标 |
| 2 | 该树 `frontend-pc/src/components/BrandProvider/` | 目录已被 #2956 删除（`git cat-file -e origin/develop:frontend-pc/src/components/BrandProvider` 失败） | 删条目 |
| 3 | 该树 `frontend-pc/src/pages/Login/` | 目录已被 #2956 删除 | 删条目 |
| 4 | 该树 `frontend-pc/src/pages/Dashboard/` | 实际是文件 `frontend-pc/src/pages/Dashboard.jsx`（无同名目录） | 改写为真实文件 |
| 5 | 该树 `frontend-pc/src/layouts/MainLayout/` | `frontend-pc/src/layouts` **整个目录不存在**；PC 布局在 `frontend-pc/src/App.jsx` | 删条目 |
| 6 | 该树 `frontend-mobile/pages`、`frontend-mobile/components` | 实际在 `frontend-mobile/src/pages`、`frontend-mobile/src/components` | 补 `src/` |
| 7 | 该树 `frontend-mobile/app.js` | 不存在；Taro 入口配置是 `frontend-mobile/src/app.config.ts` | 改写 |
| 8 | 该树 `backend/handlers/user.go` | 不存在（处理器按域拆分为 `user_rental.go` / `user_staff.go` 等） | 改为目录级条目或真实文件名 |
| 9 | 该树 `docs/features.md`、`docs/api.md`、`docs/ui.md`、`docs/iam.md` | 四者均不存在；真实路径为 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/topics/iam/iam.md` | 改写为真实路径 |
| 10 | 该树 `docs/prerelease-guide.md` | 不存在；发布核对清单现实体是 `docs/ops/release-checklist.md` | 改写 |
| 11 | `docs/spec/ui/ui.md:1944` | fence 首行注释 `// layouts/MerchantLayout/menu.tsx`，该路径不存在（无 `layouts/`） | 改为真实菜单 owner |
| 12 | `docs/spec/ui/ui.md:2033` | fence 首行注释 `// layouts/AdminLayout/menu.tsx`，同上 | 改为真实菜单 owner |
| 13 | 真实菜单 owner（核对用） | 菜单数组在 `frontend-pc/src/App.jsx`（`label:` / `key:` 配置，`App.jsx:374` 起）；权限判定在 `frontend-pc/src/config/menuPermissions.js` | 作为 §3.4 / §3.5 的新路径指引 |
| 14 | 仓库内是否有同类 checker | `git ls-tree -r --name-only origin/develop scripts | grep -c check-doc-paths` = 0 | 需新增（本单机器判据） |
| 15 | #2956 的冻结合同是否覆盖 README / 菜单小节 | `docs/evidence/2956/plan.md` 的 `### Files` 只有两个死代码文件 + `docs/spec/ui/ui.md` §1.1/§3.2 + `scripts/verify-2956.sh` | 不在其合同内 → 本单合法 |

**结论**：本单是把「文档→代码」的引用面收敛为**可机器校验**的状态：README 树每条路径必须存在；ui.md 菜单小节的
fence 路径注释必须指向真实文件。判据由 checker 承担，修前红 / 修后绿。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. 仓库真实布局 = `git ls-tree -r --name-only HEAD`（fix commit 树）；
  2. README 树结构 = `README.md` 中 `## 📁 项目结构` 之后**第一个** fenced block；
  3. ui.md 菜单小节 = `docs/spec/ui/ui.md` §3.4 / §3.5 下的 `tsx` fence（首行 `// <path>` 注释即声明来源文件）；
  4. 历史真值（红样）= `git show <BASE_REF>:README.md` / `git show <BASE_REF>:docs/spec/ui/ui.md`（`BASE_REF` 默认 `origin/develop`，可 `BASE_REF=<sha>` 覆盖）。
- **解析规则（checker 必须逐字实现，避免「看着像对」）**：
  1. README 树行格式 = `^((?:│   |    )*)(?:├── |└── )(.+)$`；前缀每 **4 字符**为一层（`│   ` 或 4 空格）；
  2. 第一行 `tuneloop/` 是根标记（无 glyph），必须逐字匹配 `^tuneloop/$`，不计入路径；
  3. 每条节点的路径 = 祖先栈（按层数）拼接 + 当前名；名字取 glyph 之后到 `#` 之前，`trim` 后去掉末尾 `/`；
  4. 跳过集合：名字为 `...`；或所在 fence 前一行是本规则登记的「示意」标记 `<!-- doc-tree: illustrative -->`；
  5. 存在性判定：`git ls-tree -r --name-only <ref> -- <path>` 非空（目录递归命中）→ 存在；否则 `git cat-file -e <ref>:<path>` → 存在；两者皆空 → 记缺失。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**：
  1. `git cat-file -e origin/develop:frontend-pc/src/components/BrandProvider` 必须**失败**（#2956 已合入）；
  2. `grep -c "BrandProvider" README.md` ≥ 1 且 `grep -c "layouts/MainLayout" README.md` = 1（目标仍在）；
  3. `grep -c "layouts/.*menu\.tsx" docs/spec/ui/ui.md` = 2；
  4. `ls scripts/check-doc-paths-3001.sh` 不存在。
- **损坏输入拒绝规则**：
  1. 若 README 树解析出的条目数 `< 20`（说明 fence 识别错、或树被改成散文）→ checker 输出 `README_TREE_PARSE_SUSPECT=1` 并 exit 1，**不得**以「0 缺失」通过；
  2. 若某条目在 `HEAD` 与 `BASE_REF` 都解析不出（既非文件也非目录）→ 记为缺失（不允许静默跳过）；
  3. 若把整段树改成「示意」标记以规避校验 → checker 必须输出 `README_ILLUSTRATIVE_ESCAPE=0`（本单**禁止**用示意标记，见 D2）。
- **工具盲区（登记）**：
  1. checker 只校验**被解析到的路径**，不校验散文里的路径（`docs/en/*_report.md` 等历史报告不在范围，见 Out of Scope）；
  2. 路径存在 ≠ 描述正确（例如条目存在但注释语义错）→ 注释语义由 Architect 在本计划 §2 逐条钉死，评审按表核对；
  3. 全量仓库 `git ls-tree` 每行代价可接受（单仓库 < 10k 文件），无需缓存。

### 2. 变更点（逐文件）

**B1. `README.md` —— `## 📁 项目结构` 树重写（唯一目标段）**

- 保留 ```` ``` ```` fenced 树形态与 ASCII 层级风格（读者可读性不变），但**每条路径必须是 fix commit 里真实存在的路径或真实目录**；
- 必须消除的条目（逐条对应 §0）：`components/BrandProvider/`、`pages/Login/`、`pages/Dashboard/`（目录形态）、`layouts/MainLayout/`、
  `frontend-mobile/{pages,components,app.js}`、`backend/handlers/user.go`、`docs/{features,api,ui,iam}.md`、`docs/prerelease-guide.md`；
- 允许的替换（均已核对存在）：`frontend-pc/src/pages/Dashboard.jsx`、`frontend-pc/src/main.jsx`、`frontend-pc/src/components/`（目录）、
  `frontend-mobile/src/app.config.ts`、`frontend-mobile/src/pages/`、`frontend-mobile/src/pages-weapp/`、`frontend-mobile/src/components/`、
  `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/topics/iam/iam.md`、`docs/ops/release-checklist.md`、
  `frontend-pc/src/services/api.js`、`frontend-pc/src/config/menuPermissions.js`；
- `backend/` 段：`handlers/` 若列举叶子文件则必须是真实文件名（`api.go`、`auth.go`、`brand.go` 存在；`user.go` 不存在，
  改为目录级 `handlers/  # HTTP 处理器（按域拆分）` 或列举真实文件），`services/`、`database/`、`models/` 保持目录级；
- **禁止**添加 `<!-- doc-tree: illustrative -->` 绕过校验（D2）。

**B2. `docs/spec/ui/ui.md` —— §3.4 / §3.5 菜单结构小节**

- §3.4：「// layouts/MerchantLayout/menu.tsx」→ 改为真实 owner 注释，形如
  `// 菜单配置：frontend-pc/src/App.jsx（菜单数组）+ frontend-pc/src/config/menuPermissions.js（权限判定）`；
- §3.5：「// layouts/AdminLayout/menu.tsx」→ 同上（同一 owner，两段共用）；
- 两个小节的标题下补一行「以下为菜单结构示意（条目与路由以 `frontend-pc/src/App.jsx` 为准）」，明确「结构示意 ≠ 逐文件清单」，
  但**路径注释本身必须是真实存在的文件**（checker 校验）。

**B3. 新增 `scripts/check-doc-paths-3001.sh`（`r1`–`r3`，机器判据 owner）**

- 结构沿用 `scripts/verify-2956.sh`：首行 provenance `# build=1.0.<fix 短码> # commit=<40 sha> # dirty=false`、`FIX_REF` 锚定
  （默认 `git log --grep="^fix(issue-3001)"`）、`BASE_REF` 可覆盖、`tmp/` 不作证据、末行 `# RESULT=PASS|FAIL`；
- `r1`（README 树）→ `docs/evidence/3001/R1-readme-paths.txt`：
  - 解析 HEAD 的 README 树 → `README_TREE_ENTRIES`、`README_TREE_MISSING`、`README_TREE_MISSING_PATHS`；
  - 断言 `README_TREE_MISSING=0`、`README_TREE_ENTRIES` 不小于 20、`README_NO_BRANDPROVIDER=1`（`grep -c BrandProvider` = 0）、
    `README_NO_STALE_LAYOUTS=1`（`grep -c "layouts/"` = 0）、`README_ILLUSTRATIVE_ESCAPE=0`；
- `r2`（ui.md 菜单小节）→ `docs/evidence/3001/R2-ui-menu-fences.txt`：
  - 从 §3.4 / §3.5 的 `tsx` fence 首行注释抽取路径 token（`` /([A-Za-z0-9_./-]+\.(jsx|tsx|js|ts|mjs))/ ``）→ `UI_FENCE_PATHS`、逐个 `git ls-tree` 校验 → `UI_MENU_FENCE_MISSING`；
  - 断言 `UI_MENU_FENCE_MISSING=0`、`UI_STALE_LAYOUT_PATHS=0`（`grep -c "layouts/.*menu\.tsx"` = 0）、
    `UI_FENCE_APP_REF=1`、`UI_FENCE_PERM_REF=1`；
- `r3`（修前红样）→ `docs/evidence/3001/R3-baseline-redgreen.txt`：
  - 用同一解析器处理 `git show <BASE_REF>:README.md` 与 `git show <BASE_REF>:docs/spec/ui/ui.md` →
    `BASE_README_MISSING`（期望 ≥ 10）、`BASE_UI_STALE`（期望 2）、`BASE_HAS_BRANDPROVIDER=1`；
  - 与 `r1`/`r2` 的修后值拼成 `REDGREEN_OK=1`（`BASE_README_MISSING` 必须大于 0 且 `POST_README_MISSING=0`，证明 checker 可证伪）。

**B4. 证据目录 `docs/evidence/3001/`**

- 合同产物：`R1-readme-paths.txt`、`R2-ui-menu-fences.txt`、`R3-baseline-redgreen.txt`、`pre-ready-3001.json`；
- 自由产物：`plan.md`（= 本 Accepted Plan 逐字）、`evidence.json`（P12 与合同逐字一致）、`work-summary.md`、`changed-files.txt`。

### 3. 语义变更：保持 / 翻转

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | README 树列出 `BrandProvider/`、`pages/Login/`、`layouts/MainLayout/` 等 | 路径不存在 | **翻转**为「树中每条路径必须存在」（checker 强制） | §0 第 2/3/5 条 |
| F2 | README 树 `docs/*.md` 五条目 | 路径不存在（真实在 `docs/spec/*`、`docs/topics/iam/iam.md`、`docs/ops/release-checklist.md`） | **翻转**为真实路径 | §0 第 9/10 条 |
| F3 | ui.md §3.4/§3.5 fence 首行 `// layouts/**/menu.tsx` | 路径不存在 | **翻转**为 `frontend-pc/src/App.jsx` + `config/menuPermissions.js` | §0 第 11/12/13 条 |
| F4 | #2956 对 ui.md §1.1/§3.2 的改写（BrandProvider 已删除口径） | 已合入 develop | **保持**（本单不重写该两节，只改 §3.4/§3.5） | §0 第 1 条 |
| F5 | 历史报告（`docs/en/pc_frontend_development_report.md`、`docs/en/frontend_api_investigation_report.md`、`docs/ops/i18n-inventory.md`）中的已删文件引用 | 仍存在 | **保持**（历史快照，不在本单范围；见 Out of Scope） | 报告日期/用途非现行规格 |
| F6 | 产品代码、`frontend-pc/src/layouts/` 目录、路由与菜单实现 | 现状 | **保持不动**（本单只改文档） | 本单为 doc-only |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 README 项目结构树：每条被列出的路径在 fix commit 树中存在，且不再出现已删除路径 | `README.md`、`scripts/check-doc-paths-3001.sh` | `bash scripts/check-doc-paths-3001.sh r1` | 修后工作树（HEAD = fix commit） | 仓库（文档） | `README_TREE_ENTRIES` 不小于 20、`README_TREE_MISSING=0`、`README_NO_BRANDPROVIDER=1`、`README_NO_STALE_LAYOUTS=1`、`README_ILLUSTRATIVE_ESCAPE=0`、`README_OK=1` | R1 |
| R2 ui.md §3.4 / §3.5 菜单结构小节的 fence 路径注释指向真实 owner（App.jsx + menuPermissions.js），不再出现 layouts 假路径 | `docs/spec/ui/ui.md`、`scripts/check-doc-paths-3001.sh` | `bash scripts/check-doc-paths-3001.sh r2` | 修后工作树 | 仓库（文档） | `UI_FENCE_PATHS` 不小于 2、`UI_MENU_FENCE_MISSING=0`、`UI_STALE_LAYOUT_PATHS=0`、`UI_FENCE_APP_REF=1`、`UI_FENCE_PERM_REF=1`、`UI_OK=1` | R2 |
| R3 修前红样（同一 checker 对 BASE_REF 文档判红），证明判据可证伪而非恒真 | `README.md`、`docs/spec/ui/ui.md`、`scripts/check-doc-paths-3001.sh` | `bash scripts/check-doc-paths-3001.sh r3` | `BASE_REF`（默认 `origin/develop`，含修前文档）对比 HEAD | 仓库（文档） | `BASE_README_MISSING` 不小于 10、`BASE_UI_STALE=2`、`BASE_HAS_BRANDPROVIDER=1`、`POST_README_MISSING=0`、`POST_UI_STALE=0`、`REDGREEN_OK=1` | R3 |
| R4 pre-ready 门禁（静态 + 证据完整性） | `docs/evidence/3001/pre-ready-3001.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3001 --summary-file docs/evidence/3001/work-summary.md --changed-files docs/evidence/3001/changed-files.txt --evidence-file docs/evidence/3001/evidence.json --report docs/evidence/3001/pre-ready-3001.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3001` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/check-doc-paths-3001.sh r1` | `docs/evidence/3001/R1-readme-paths.txt` | exit 0；首行 provenance；含 `README_TREE_MISSING=0`、`README_NO_BRANDPROVIDER=1`、`README_NO_STALE_LAYOUTS=1`、`README_ILLUSTRATIVE_ESCAPE=0`、`README_OK=1`；末行 `# RESULT=PASS` | 6 个 token 全为期望值，且 `README_TREE_ENTRIES` 不小于 20 | 树中任一路径缺失（`README_TREE_MISSING` 非 0）、仍含 BrandProvider 或 layouts 假路径、用示意标记绕过校验 → 失败 | dev |
| R2 | `bash scripts/check-doc-paths-3001.sh r2` | `docs/evidence/3001/R2-ui-menu-fences.txt` | exit 0；含 `UI_MENU_FENCE_MISSING=0`、`UI_STALE_LAYOUT_PATHS=0`、`UI_FENCE_APP_REF=1`、`UI_FENCE_PERM_REF=1`、`UI_OK=1`；末行 `# RESULT=PASS` | 6 个 token 全为期望值，且 `UI_FENCE_PATHS` 不小于 2 | fence 路径注释仍指向 `layouts/**/menu.tsx` 或指向其它不存在文件 → 失败 | dev |
| R3 | `bash scripts/check-doc-paths-3001.sh r3` | `docs/evidence/3001/R3-baseline-redgreen.txt` | exit 0；含 `BASE_README_MISSING` 不小于 10、`BASE_UI_STALE=2`、`BASE_HAS_BRANDPROVIDER=1`、`POST_README_MISSING=0`、`POST_UI_STALE=0`、`REDGREEN_OK=1`；末行 `# RESULT=PASS` | 6 项 token 全为期望值 | 修前文档被判绿（`BASE_README_MISSING=0`）或修后仍红（`POST_README_MISSING` 非 0）→ 失败（判据恒真或修复无效） | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3001 --summary-file docs/evidence/3001/work-summary.md --changed-files docs/evidence/3001/changed-files.txt --evidence-file docs/evidence/3001/evidence.json --report docs/evidence/3001/pre-ready-3001.json` | `docs/evidence/3001/pre-ready-3001.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS | gate 0 FAIL | 任一 P FAIL（P12 缺行或 command/assert 漂移、P13 未 push、P14 provenance 失配）→ 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 修后 `README.md` 的 `## 📁 项目结构` fence（真实布局树）+ `git ls-tree -r --name-only HEAD` | `bash scripts/check-doc-paths-3001.sh r1` | `docs/evidence/3001/R1-readme-paths.txt` |
| R2 | 修后 `docs/spec/ui/ui.md` §3.4 / §3.5 的 `tsx` fence 首行路径注释 | `bash scripts/check-doc-paths-3001.sh r2` | `docs/evidence/3001/R2-ui-menu-fences.txt` |
| R3 | `git show <BASE_REF>:README.md`、`git show <BASE_REF>:docs/spec/ui/ui.md`（修前文档）＋ 修后同一解析结果 | `bash scripts/check-doc-paths-3001.sh r3` | `docs/evidence/3001/R3-baseline-redgreen.txt` |
| R4 | 修后 HEAD（干净树、已 push `origin/issue-3001`） | `pre-ready-check.sh` | `docs/evidence/3001/pre-ready-3001.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=<含 fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；证据必须在 fix commit 之后生成。
- **自检结论**：每份文本产物末行 `# RESULT=PASS`，且 `<RN>_OK=1` 存在。
- **R1**：解析出的树条目 ≥ 20（防「fence 没解析到 → 0 缺失假绿」）；所有条目路径在 fix commit 树中存在；`BrandProvider`、`layouts/` 命中数为 0；未使用示意标记绕过。
- **R2**：两个小节的 fence 至少各声明一个真实路径；`layouts/**/menu.tsx` 命中数为 0；`App.jsx` 与 `menuPermissions.js` 均被引用且存在。
- **R3**：同一解析器对修前文档必须判红（`BASE_README_MISSING` ≥ 10、`BASE_UI_STALE=2`），对修后文档判绿（`POST_*` 全 0）——证明断言可证伪。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3001/R1-readme-paths.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3001/R2-ui-menu-fences.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3001/R3-baseline-redgreen.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3001/pre-ready-3001.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3001/evidence.json`：`schema_version=1`、`issue=3001`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且带 `exit=0`、`pass=true`、`negative_result`。
- 自由产物：`docs/evidence/3001/plan.md`、`docs/evidence/3001/work-summary.md`、`docs/evidence/3001/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 文档树 → 路径存在性静态断言（`UI static exemption`／Owner 豁免见 D5） |
| R2 | static | fence 路径注释存在性静态断言（同上） |
| R3 | static | 修前红样 + 修后绿样（同一解析器，可证伪） |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 判据 = 「文档里被列出的每条路径必须在 fix commit 树中存在」，由 `scripts/check-doc-paths-3001.sh` 唯一实现；不接受人工目视结论 | 本计划锁定 |
| D2 | **禁止**用 `<!-- doc-tree: illustrative -->` 示意标记绕过校验（README 树必须逐条真实）；示意标记只在未来其它文档需要时由 checker 支持，本单 README 不用 | #3001 `proposed_acceptance` 首选「同步真实布局」 |
| D3 | 范围严格两处：`README.md` 项目结构树 + `docs/spec/ui/ui.md` §3.4/§3.5；历史报告/归档/生成型清单不改 | Acceptance 边界；见 Out of Scope |
| D4 | 不恢复 `frontend-pc/src/layouts/`，不新增产品代码；菜单 owner 以 `frontend-pc/src/App.jsx` + `frontend-pc/src/config/menuPermissions.js` 为准 | §0 第 13 条 |
| D5 | 本单为纯文档任务：R1–R3 断言为静态（`evidence_type: static`），**UI static exemption（Owner 豁免）**沿用 #2674 D9 / #2703 D6 / #2733 D6；真实读者可用性由评审按 §2 逐条核对 | Architect / Owner |
| D6 | 修前红样锚定 `BASE_REF`（默认 `origin/develop`），不复制旧文档进仓库；红样数值只作对照，不参与修后判定 | 本计划锁定 |
| D7 | `README_TREE_ENTRIES ≥ 20` 作为「解析成功」护栏：防止把树改成散文后 0 缺失假绿 | 本计划锁定 |
| D8 | `historical_baseline` = 修前 README 树（≥10 条缺失）与 ui.md 两处 `layouts/**/menu.tsx`；`target_semantics` = 修后 0 缺失 + 两处真实 owner | 本计划锁定 |

### 10. Out of Scope

- 不改任何产品代码（`frontend-pc/**`、`frontend-mobile/**`、`backend/**`）——本单只同步文档。
- 不恢复或新建 `frontend-pc/src/layouts/`、`components/BrandProvider/`、`pages/Login/`。
- 不改 `docs/spec/ui/ui.md` §1.1 / §3.2（#2956 已定稿），也不回改 #2956 的任何产物。
- 不改历史报告与生成型清单：`docs/en/pc_frontend_development_report.md`、`docs/en/frontend_api_investigation_report.md`、`docs/ops/i18n-inventory.md`（含其 csv）——它们是带日期的历史快照/统计产物，重写会破坏「当时状态」的可追溯性；若需刷新，另立 Issue。
- 不改 `docs/archive/**`。
- 不新增通用文档解析框架：checker 只覆盖 README 树与 ui.md 菜单小节两处（Rule of Three：第三处出现时再抽象）。
- 不跑全量 `npm run build` / `go test`（纯文档，无代码面）。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 读者按 README 结构树找 `components/BrandProvider/` 找不到文件 | 打开 README「项目结构」 | 结构树是早期快照，从无校验机制 | 无「文档路径存在性」断言，评审只看是否「合理」 | README 其余 10+ 条目、ui.md 菜单小节 | 文档层 | 修前 `BASE_README_MISSING ≥ 10` → 修后 0 | checker 进证据链（R1/R3） |
| 读者按 ui.md §3.4/§3.5 注释找 `layouts/*/menu.tsx` 找不到 | 阅读菜单结构小节 | fence 首行注释是历史路径，目录已不存在 | 无 fence 路径校验 | 其它含 `// path` 的 fence | 文档层 | 修前 `BASE_UI_STALE=2` → 修后 0 | R2 断言 + 「路径注释必须真实」写进规格小节 |
| 「删了代码忘了删文档」复发（#2956 已删 BrandProvider） | 删除死代码的 Issue 只改源码与局部规格 | 文档路径无单一校验入口 | 删除类 Issue 的验收只看代码 grep | `docs/en/*`、`docs/ops/i18n-inventory.md`（本单不改，但同类） | 流程 + 文档层 | R3 红样证明这次确实红过 | 删除类 Issue 的验收要求跑 doc-path checker（评审清单） |
| 树被改成散文后「0 缺失」假绿 | 有人图省事删掉树 | checker 若无条目下限会通过 | 无下限护栏 | 任何「解析 0 条即通过」的脚本 | 判据层 | `README_TREE_ENTRIES ≥ 20` 硬断言 | D7 |
| 用「示意」标记绕过校验 | 想快速转绿 | 允许任意 fence 标记为示意 | 无「标记使用」审计 | 其它文档 | 判据层 | `README_ILLUSTRATIVE_ESCAPE=0` | D2 |
| 修复时顺带改了 §1.1/§3.2 与 #2956 冲突 | 顺手「统一文案」 | 范围蔓延 | 无范围守卫 | #2956 的冻结合同 | 范围层 | Out of Scope 显式排除 | 本单只改 §3.4/§3.5 |
| 历史报告被「顺手同步」导致丢失当时结论 | 全仓 grep 后批量替换 | 把历史快照当现行规格 | 无「历史文档」分类 | `docs/en/*_report.md`、`docs/archive/**` | 范围层 | Out of Scope + F5 | 报告类文档不参与路径校验 |
| 基线红样复制旧文档进仓库造成双份真值 | 为证明红样而 `cp` 旧 README | 用「文件副本」代替 `git show` | 无红样来源断言 | 其它红绿证据 | 判据层 | `BASE_REF` + `git show`（D6） | 证据只从 git 对象取修前状态 |

### 12. Files（变更文件清单）

- `README.md`（`## 📁 项目结构` 树逐条同步真实布局）
- `docs/spec/ui/ui.md`（§3.4 / §3.5 菜单结构小节的真实 owner 路径注释 + 示意说明）
- `scripts/check-doc-paths-3001.sh`（新增：r1/r2/r3 机器判据）
- `docs/evidence/3001/R1-readme-paths.txt`
- `docs/evidence/3001/R2-ui-menu-fences.txt`
- `docs/evidence/3001/R3-baseline-redgreen.txt`
- `docs/evidence/3001/pre-ready-3001.json`
- `docs/evidence/3001/evidence.json`
- `docs/evidence/3001/plan.md`
- `docs/evidence/3001/work-summary.md`
- `docs/evidence/3001/changed-files.txt`

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `README.md` | `## 📁 项目结构`（`:415` 起）树内含 `components/BrandProvider/`、`pages/Login/`、`pages/Dashboard/`、`layouts/MainLayout/`、`frontend-mobile/pages`、`frontend-mobile/app.js`、`backend/handlers/user.go`、`docs/{features,api,ui,iam}.md`、`docs/prerelease-guide.md` 等 13 处不存在路径 | 逐条替换为 fix commit 中真实存在的路径/目录（见 §2 B1 白名单），保持 fenced 树形态 | 读者按树找文件必然落空；且无任何校验机制 → 同源「文档层假绿」 |
| `docs/spec/ui/ui.md` | §3.4（`:1944`）与 §3.5（`:2033`）的 `tsx` fence 首行注释为 `// layouts/MerchantLayout/menu.tsx` / `// layouts/AdminLayout/menu.tsx`，`frontend-pc/src/layouts/` 不存在 | 注释改为真实 owner（`frontend-pc/src/App.jsx` 菜单数组 + `frontend-pc/src/config/menuPermissions.js` 权限判定），并在小节标题下注明「结构示意，条目以 App.jsx 为准」 | 菜单结构小节的唯一「文件坐标」是假路径，读者照此找不到实现 |

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Workload

- Size: S
- Basis: 2 个文档（README 树 + ui.md 两小节）+ 1 个校验脚本 + 3 条 checker 证据行 + 1 条门禁行；无产品代码、无 migration、无 API/DB 契约变更、无外部依赖
- Confidence: high（修前缺失集合已逐条静态核对；红绿用同一解析器对 `BASE_REF` 与 HEAD 采样）

*Model: DeepSeek V4.1 Flash 1017*

