## Work Summary — #3001 文档路径与真实树同步（README 结构树 + ui.md 菜单小节）

### 修改内容

| 文件 | 变更 |
|---|---|
| `README.md` | `## 📁 项目结构` 树重写为真实布局：删除已删除的 BrandProvider 目录、Login 页目录、layouts 目录、frontend-mobile 顶层 pages/components/app.js、handlers 下的 user.go、docs 下的 features/api/ui/iam 四份旧路径与 prerelease-guide 条目；替换为真实文件/目录（Dashboard.jsx、main.jsx、app.config.ts、pages-weapp、docs/spec/features.md、docs/spec/api/api.md、docs/spec/ui/ui.md、docs/ops/release-checklist.md、services/api.js、config/menuPermissions.js 等），共 38 条节点 |
| `docs/spec/ui/ui.md` | §3.4 / §3.5 菜单小节：fence 首行假路径改真实 owner（`frontend-pc/src/App.jsx` 菜单数组 + `frontend-pc/src/config/menuPermissions.js` 权限判定），并各补一行「以下为菜单结构示意（条目与路由以 App.jsx 为准）」 |
| `scripts/check-doc-paths-3001.sh` | 新增机器判据：r1 README 树逐条路径存在性、r2 ui.md 菜单 fence 路径存在性、r3 BASE_REF 红样 + fix 树绿样 |

- fix commit: `9393d6a1a`（README + ui.md + checker）；evidence commit 见 git log `docs(evidence): issue-3001`。
- 红绿实证：R3 同一解析器对 BASE_REF（origin/develop 75471be28）判红（BASE_README_MISSING=14、BASE_UI_STALE=2、BASE_HAS_BRANDPROVIDER=1），对 fix 树判绿（POST_README_MISSING=0、POST_UI_STALE=0）→ REDGREEN_OK=1。
- 验证层级：纯文档任务，无 Go / 前端构建面；行级只跑 checker r1/r2/r3 静态判据（证据见下）。全量 gate 由 Gate-Board #2450 批次承担（Gate Scope: local）。

### Precondition 说明（计划 §1 基线复核）

- P1 `git cat-file -e origin/develop:frontend-pc/src/components/BrandProvider` 失败 → ✅（#2956 已合入）。
- P2 计划字面模式 `grep -c "layouts/MainLayout" README.md` = 1 实际为 0：该树把 components 拆成两行（layouts 一行、MainLayout 一行）；语义检查「MainLayout 条目仍在」= 1、`grep -c BrandProvider README.md` = 1 → 目标仍在，视为满足。
- P3 `grep -c` of layouts menu fence pattern in ui.md = 2 → ✅。
- P4 checker 脚本不存在 → ✅（本单新增）。

### Accepted Plan 对照（逐条）

1. B1 README 树重写（消除 §0 的 13 处不存在路径）→ 完成（38/38 路径存在，缺失 0）。
2. B2 ui.md §3.4/§3.5 真实 owner 注释 + 示意说明 → 完成（UI_STALE_LAYOUT_PATHS=0、UI_FENCE_APP_REF=1、UI_FENCE_PERM_REF=1）。
3. B3 `scripts/check-doc-paths-3001.sh`（r1/r2/r3，provenance + FIX_REF/BASE_REF + `# RESULT=PASS|FAIL`）→ 完成。
4. B4 证据目录（3 份文本产物 + 门禁 JSON + `docs/evidence/3001/evidence.json` + `docs/evidence/3001/plan.md` + 本摘要 + `docs/evidence/3001/changed-files.txt`）→ 完成。

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（README_TREE_ENTRIES=38、README_TREE_MISSING=0、README_NO_BRANDPROVIDER=1、README_NO_STALE_LAYOUTS=1、README_ILLUSTRATIVE_ESCAPE=0、README_OK=1） | `docs/evidence/3001/R1-readme-paths.txt` |
| R2 | PASS（UI_FENCE_PATHS=4、UI_MENU_FENCE_MISSING=0、UI_STALE_LAYOUT_PATHS=0、UI_FENCE_APP_REF=1、UI_FENCE_PERM_REF=1、UI_OK=1） | `docs/evidence/3001/R2-ui-menu-fences.txt` |
| R3 | PASS（BASE_README_MISSING=14、BASE_UI_STALE=2、BASE_HAS_BRANDPROVIDER=1、POST_README_MISSING=0、POST_UI_STALE=0、REDGREEN_OK=1） | `docs/evidence/3001/R3-baseline-redgreen.txt` |
| R4 | PASS（summary.result=PASS、summary.fail=0） | `docs/evidence/3001/pre-ready-3001.json` |

`docs/evidence/3001/evidence.json`：schema v1，每行 `pass=true`，provenance commit=9393d6a1af0f391656ec2d7f0df8e5bb47b6a7ac、dirty=false。

### 矩阵 n/n

| 变更点（矩阵行） | 状态 | 证据 |
|---|---|---|
| R1 README 项目结构树：每条被列出的路径在 fix commit 树中存在，且不再出现已删除路径 | PASS | `docs/evidence/3001/R1-readme-paths.txt` |
| R2 ui.md §3.4 / §3.5 菜单结构小节的 fence 路径注释指向真实 owner（App.jsx + menuPermissions.js），不再出现 layouts 假路径 | PASS | `docs/evidence/3001/R2-ui-menu-fences.txt` |
| R3 修前红样（同一 checker 对 BASE_REF 文档判红），证明判据可证伪而非恒真 | PASS | `docs/evidence/3001/R3-baseline-redgreen.txt` |
| R4 pre-ready 门禁（静态 + 证据完整性） | PASS | `docs/evidence/3001/pre-ready-3001.json` |

### Pre-ready gate

- 命令：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3001 --summary-file docs/evidence/3001/work-summary.md --changed-files docs/evidence/3001/changed-files.txt --evidence-file docs/evidence/3001/evidence.json --report docs/evidence/3001/pre-ready-3001.json`
- 结果：`RESULT: PASS`（报告：`docs/evidence/3001/pre-ready-3001.json`；P12/P13/P14/P15(N/A)/P17/P19/P20 全 PASS，P6 变更文件均在计划 Files 内，P5 由 Gate-Board #2450 批次承担）。

### 人工/部署侧

- 无部署侧待办（纯文档变更，无真机复验面）。

### 同类路径扫描

- README 内 layouts 相关条目命中 0；ui.md 内 layouts 菜单假路径命中 0；README 内 BrandProvider 命中 0。历史报告（docs/en 下两份 report、docs/ops/i18n-inventory）按 Out of Scope 不改。

*Model: DeepSeek V4.1 Flash 1017*
