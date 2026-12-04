## Work Summary — #3018 docs/spec/ui/ui.md 示例代码路径注释收敛（真实路径 or 显式示意）+ 机器判据

### 修改内容

| 文件 | 变更 |
|---|---|
| `docs/spec/ui/ui.md` | §3.3 fence 首行改为真实路径 `frontend-pc/src/pages/Dashboard.jsx`（并注明「示意片段：stats 为示例值，非逐行 as-built」）；§3.6 / §3.7 / §3.8 / §3.9 / §4.2（×2）/ §4.3（×2）共 8 个 fence 首行改为 `doc-example: illustrative` 标记，逐条写明原因（未实现／已废弃）与 `需求来源：`；§3.7 额外写明能力由 `frontend-pc/src/pages/admin/instrument/Detail.jsx` 的 `ActivityLogTab` 日志视图取代；§4.1 组件表下新增设计稿说明 1 行；文档头新增 fence 编写规则 1 行 |
| `scripts/check-doc-paths-3018.sh` | 新增只读判据：r1 fence 清点 + 语义落点；r2 同一扫描器对 fix 父提交判红 / 对 HEAD 判绿；r3 范围守卫（产品代码、越界文件、#3001 面、6 个幽灵目录） |

- fix commit: `44b94dd68`；evidence commit 见 `git log --grep docs(evidence): issue-3018`。
- fix commit（Round 1）: `44b94dd68`；fix commit（Round 2，§4.3 需求来源修正，改动 `docs/spec/ui/ui.md` 2 行）: 见 `git log --grep 'issue-3018' -- docs/spec/ui/ui.md` 的最新一条 `docs(issue-3018): correct §4.3 requirement source`。
- **Remote**：`remote: origin/issue-3018`；`fix=44b94dd68 pushed=yes`；`evidence=docs/evidence/3018 目录随 docs(evidence) commit 一并 push=yes`；Round 2 产物 provenance 指向 Round 2 fix commit。
- 验证层级：纯文档 + 只读脚本任务，无 Go / 前端构建面；行级只跑 checker r1/r2/r3 静态判据 + pre-ready 门禁。全量 gate 由 **Gate Scope: local** 交给批次日 #2450（OPEN + type:batch）承担。

### Round 2 返工（审计 Bug 1：§4.3 需求来源与 features.md 事实相反）

审计结论：`ui.md:3699` / `ui.md:3722` 写「需求来源：未立项（features.md 无对应功能行）」，而 `docs/spec/features.md:48-50`（§一 用户端 §5 个人中心）明确要求「租转售进度条」与「电子所有权转移证明」。修复：两行改为
`需求来源：features.md §一.5 个人中心「租约管理」租转售进度条（电子证书见同节「资产所有权」电子所有权转移证明）`；示例正文、示意标记、原因描述、6 个幽灵目录、`features.md`、`scripts/check-doc-paths-3001.sh`、`docs/evidence/3001/**` 一律未动（R3 守卫）。

**同类扫描：8 个 `doc-example: illustrative` 标记的「需求来源」逐条对 `features.md` 全文核对**（含 §一/§二/§四/§五；核对时刻 HEAD 的 `ui.md` 行号）：

| ui.md 行 | 小节 / fence | 声明的需求来源 | features.md 核对依据 | 结论 |
|---|---|---|---|---|
| 2121 | §3.6 PricingMatrix | features.md §三.2「定价矩阵」 | `features.md:116`（§三.2 全局计费规则）「配置不同级别乐器的租金系数、押金比例、续租折扣」 | ✅ 一致 |
| 2264 | §3.7 AssetTrail | features.md §三.5「流转轨迹」 | `features.md:132`（§三.5 资产全生命周期审计）「查看单台资产从入库到转售的全路径轨迹」 | ✅ 一致 |
| 2368 | §3.8 AssetsMap | 未立项 | `features.md` 全文 `地图` 命中 0；§二/§三 无地图类需求行 | ✅ 一致（确属未立项） |
| 2487 | §3.9 ShadowUserBadge | 未立项 | `features.md` 全文 `影子` 命中 0；`is_shadow` 仅为后端列，无对应需求行 | ✅ 一致（确属未立项） |
| 3594 | §4.2 AssetCard（html） | 未立项 | `features.md` 全文 `资产卡` 命中 0；`卡片` 仅 `:196`「全局参数…乐币规则页全局参数卡片」（PC 配置页，非资产卡） | ✅ 一致（确属未立项） |
| 3613 | §4.2 AssetCard（tsx） | 未立项 | 同上 | ✅ 一致（确属未立项） |
| 3699 | §4.3 OwnershipProgressBar（html） | **原写「未立项」→ 已修正** | `features.md:49`（§一.5 个人中心「租约管理」）「可视化展示当前租约、已租时长及**租转售进度条**」；`:50`（「资产所有权」）「租满 12 个月后，支持查看/下载“电子所有权转移证明”」；另 §一.2 `:28` 租转售、§二.1 `:79` 所有权监控、§四 `:157` 租转售状态机 | ❌→✅ 已改为 §一.5（需求存在，实现缺失） |
| 3722 | §4.3 OwnershipProgressBar（tsx） | **原写「未立项」→ 已修正** | 同上 | ❌→✅ 已改为 §一.5 |

> 结论：8 个标记中仅 §4.3 两处来源失真（已修），其余 6 处与 `features.md` 全文一致。机器判据 `UI_ILLUSTRATIVE_UNREASONED=0` 只能证明「写了来源」，不能证明「来源为真」，故本节以人工逐条核对补足（Gate 盲区说明）。

### 逐条落点（§0 的 12 项）

| # | 小节 | 收敛结果 |
|---|---|---|
| 1 | §3.3 Dashboard | 首行改真实路径 `frontend-pc/src/pages/Dashboard.jsx`（示例正文未改，D3） |
| 2 | §3.6 PricingMatrix | `doc-example: illustrative` + 未实现（`/admin/pricing-matrix` 未注册，现状为 `/pricing/config` 配置表单）+ 需求来源 features.md §三.2 全局计费规则「定价矩阵」 |
| 3 | §3.7 AssetTrail | `doc-example: illustrative` + 已废弃 + 能力由 `ActivityLogTab` 取代 + 需求来源 features.md §三.5 资产全生命周期审计「流转轨迹」 |
| 4 | §3.8 AssetsMap | `doc-example: illustrative` + 未实现（`/admin/assets/map` 未注册、无地图组件）+ 需求来源未立项 |
| 5 | §3.9 ShadowUserBadge | `doc-example: illustrative` + 未实现（前端无组件，is_shadow 仅后端字段）+ 需求来源未立项 |
| 6–7 | §4.2 AssetCard | 2 个 fence 均标记示意 + 未实现 + 未立项 |
| 8–9 | §4.3 OwnershipProgressBar | 2 个 fence 均标记示意 + 未实现（租转售进度条未实现）+ 需求来源 features.md §一.5 个人中心「租约管理」租转售进度条（电子证书见同节「资产所有权」电子所有权转移证明）（Round 2 由「未立项」修正） |
| 10 | §3.4 / §3.5 菜单 owner | **保持不动**（#3001 已收敛，F1） |
| 11 | §4.1 原子组件表 | 表下新增说明行（6 个原子组件为 v2.0 设计稿清单，当前仓库均未实现） |
| 12 | 文档头覆盖度 / 文档头规则 | 覆盖度声明**不改**（D6，口径属 features.md 16 行）；文档头新增 fence 编写规则 1 行 |

### 红绿实证

- R2 同一扫描器：fix 父提交 9a5b725bd（用 git show 读取，未复制进仓库）→ `R2_BASE_FENCE_UNRESOLVED=9`、`R2_BASE_ILLUSTRATIVE=0`；HEAD → `R2_HEAD_FENCE_UNRESOLVED=0`；`R2_RED_GREEN=1`。
- R1 负例（fixture 仅在本地临时目录，未入库）：§3.6 改回旧路径 → `UI_FENCE_UNRESOLVED=1`、`UI_FENCE_ILLUSTRATIVE=7`、`UI_MARKED_SECTIONS=5`、`R1_OK=0`；删 `需求来源：` → `UI_ILLUSTRATIVE_UNREASONED=6`、`R1_OK=0`；删光示意标记 → `UI_FENCE_TOTAL=3`、`UI_FENCE_PARSE_SUSPECT=1`、`R1_OK=0`；§3.7 去掉 ActivityLogTab → `UI_37_SUPERSEDED=0`、`R1_OK=0`。
- R3 负例：把范围放宽到 origin/develop~30 → `SCOPE_PRODUCT_CODE=80`、`SCOPE_FORBIDDEN_FILES=252`、`SCOPE_3001_UNTOUCHED=0`、`R3_OK=0`。
- R2 负例：`--base HEAD` → `R2_BASE_KIND=explicit`、`R2_RED_GREEN=0`、`R2_OK=0`。

### Accepted Plan 对照（逐条）

1. C1 §3.3 首行改真实路径 + 示意说明 → 完成（`UI_303_ASBUILT_PATH=1`）。
2. C2 8 个 fence 标记 `doc-example: illustrative` + 未实现 + 需求来源 → 完成（`UI_FENCE_ILLUSTRATIVE=8`、`UI_ILLUSTRATIVE_UNREASONED=0`）。
3. C3 §3.7 语义为已废弃 + ActivityLogTab 取代 → 完成（`UI_37_SUPERSEDED=1`）。
4. C4 §4.1 设计稿说明行 → 完成（`UI_41_DESIGN_ONLY_NOTE=1`）。
5. C5 文档头 fence 编写规则行 → 完成（`UI_RULE_DOCUMENTED=1`）。
6. C6 新增 `scripts/check-doc-paths-3018.sh`（r1/r2/r3，provenance + RESULT 行 + dirty 判 FAIL，path_exists 走 git plumbing）→ 完成。
7. C7 证据目录（3 份文本产物 + 门禁 JSON + `docs/evidence/3018/evidence.json` + `docs/evidence/3018/plan.md` + 本摘要 + `docs/evidence/3018/changed-files.txt`）→ 完成。

### Precondition 复核（计划 §1）

- `scripts/check-doc-paths-3018.sh` 不存在 → ✅（本单新增）。
- 修前采样：11 个 fence 首行带路径 token，其中 9 条指向不存在的路径、2 条真实（§3.4/§3.5）→ ✅ 与计划 §0 一致（`R2_BASE_FENCE_UNRESOLVED=9`）。

### Pre-ready gate

- 命令：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3018 --summary-file docs/evidence/3018/work-summary.md --changed-files docs/evidence/3018/changed-files.txt --evidence-file docs/evidence/3018/evidence.json --report docs/evidence/3018/pre-ready-3018.json`
- 结果：RESULT PASS（报告 `docs/evidence/3018/pre-ready-3018.json`，overall=PASS、0 FAIL；P12/P13/P14/P17 PASS；P5 = Gate Scope local → 批次日 #2450）。
- plan 快照 sha256 = 041c739c0df3a7faa41c4df60c35edc6a45399619f89e0c0423fe9dded5486c2（Accepted Plan Rev 1）。

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（`UI_FENCE_TOTAL=11`、`UI_FENCE_REAL_PATHS=3`、`UI_FENCE_ILLUSTRATIVE=8`、`UI_FENCE_UNRESOLVED=0`、`UI_ILLUSTRATIVE_UNREASONED=0`、`UI_303_ASBUILT_PATH=1`、`UI_MARKED_SECTIONS=6`、`UI_37_SUPERSEDED=1`、`UI_41_DESIGN_ONLY_NOTE=1`、`UI_RULE_DOCUMENTED=1`、`R1_OK=1`） | `docs/evidence/3018/R1-ui-fences.txt` |
| R2 | PASS（`R2_BASE_KIND=parent`、`R2_BASE_FENCE_UNRESOLVED=9`、`R2_BASE_ILLUSTRATIVE=0`、`R2_HEAD_FENCE_UNRESOLVED=0`、`R2_RED_GREEN=1`、`R2_OK=1`） | `docs/evidence/3018/R2-baseline-red.txt` |
| R3 | PASS（`SCOPE_PRODUCT_CODE=0`、`SCOPE_FORBIDDEN_FILES=0`、`SCOPE_3001_UNTOUCHED=1`、`UI_PHANTOM_DIRS=0`、`R3_OK=1`） | `docs/evidence/3018/R3-scope-guard.txt` |
| R4 | PASS（overall=PASS 即合同所述 summary.result、0 FAIL 即 summary.fail=0、P12/P13/P14/P17 PASS、P5 非 FAIL） | `docs/evidence/3018/pre-ready-3018.json` |

`docs/evidence/3018/evidence.json`：schema v1，4 行 pass=true，commit=44b94dd68eeedd348b2cb6199bfcbbfd2127bc83、dirty=false；每行的 command/assert/expected/negative 由构建脚本从 `docs/evidence/3018/plan.md` 合同表逐字提取。

### G0 Golden Acceptance

| R 行 | fixture | entry | artifact | assertions |
|---|---|---|---|---|
| R1 | 修后 HEAD 的 docs/spec/ui/ui.md：11 个 fence 首行（3 真实 + 8 示意）+ §4.1 说明 + 文档头规则 | `scripts/check-doc-paths-3018.sh r1` | `docs/evidence/3018/R1-ui-fences.txt` | 11 条 FENCE 明细；12 个 token 为期望值；负例 4 例判红 |
| R2 | `git show 9a5b725bd:docs/spec/ui/ui.md`（修前）与 `git show HEAD:docs/spec/ui/ui.md`（修后） | `scripts/check-doc-paths-3018.sh r2` | `docs/evidence/3018/R2-baseline-red.txt` | 6 个 token 为期望值；负例 --base HEAD 判红 |
| R3 | `git diff --name-only 9a5b725bd..HEAD` + 6 个幽灵目录 `git ls-tree` | `scripts/check-doc-paths-3018.sh r3` | `docs/evidence/3018/R3-scope-guard.txt` | 5 个 token 为期望值；负例放宽范围判红 |
| R4 | 已 push 的 fix commit + 干净证据树 | `scripts/check-doc-paths-3018.sh` 之外的门禁 | `docs/evidence/3018/pre-ready-3018.json` | overall=PASS、0 FAIL、P12/P13/P14/P17 PASS |

### 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 fence 清点与语义落点：11 个 fence 首行（3 真实 + 8 示意），§3.3 指向真实 Dashboard、§3.7 写明废弃与取代、§4.1 有设计稿说明、文档头有规则行、无未解析项 | PASS | `docs/evidence/3018/R1-ui-fences.txt` |
| R2 红绿对照：同一扫描器对 fix 父提交判红（9 条未解析、0 示意），对 HEAD 判绿（0 未解析） | PASS | `docs/evidence/3018/R2-baseline-red.txt` |
| R3 范围守卫：改动面仅 ui.md + 新脚本 + docs/evidence/3018/；产品代码 0；6 个幽灵目录仍不存在；未改 #3001 runner/证据 | PASS | `docs/evidence/3018/R3-scope-guard.txt` |
| R4 pre-ready 门禁（静态 + 证据 + 门禁） | PASS | `docs/evidence/3018/pre-ready-3018.json` |

### 证据真实性 / 持久化

- 三份文本产物首行均为 build=1.0.44b94dd68、commit=44b94dd68eeedd348b2cb6199bfcbbfd2127bc83、dirty=false，末行为 RESULT=PASS，且都在 fix commit 之后重新运行生成。
- 负例 fixture 只存在于本地临时目录（已被 gitignore 忽略），未入库，也未替代任何合同产物。
- 不同矩阵行使用不同产物；R4 报告由门禁自身产出（运行时整体豁免，提交后按普通 JSON 校验 provenance 的 build/commit/dirty）。

### 同类路径扫描（同根修复的全局扫描义务）

`git grep -n "check-doc-paths-3001"` / `git grep -n "pages/PricingMatrix\|pages/AssetTrail\|pages/AssetsMap\|components/ShadowUserBadge\|components/AssetCard\|components/OwnershipProgressBar"` 的结论：

- 两个 3018 语义相关的旧断言：`scripts/check-doc-paths-3001.sh` 只解析 §3.4/§3.5 两条 owner 注释，本单未触碰该两处 → **保持**（D2，`R3` 以 `SCOPE_3001_UNTOUCHED=1` 守卫）。
- `scripts/verify-2956.sh` 的 r4 解析 §7 覆盖率块（属于 #3021 面，本单未改 §7）→ 不受影响；§7 的格式变更已由 #3021 处理并登记。
- 6 个幽灵路径在仓库中仍不存在（`UI_PHANTOM_DIRS=0`），未新增任何产品代码。

### 人工 / 部署侧

- 无。本单为文档 + 只读判据，无部署、无数据变更、无真机验证面。

### 验收规则独立性

- 未修改任何验收工具或规则（pre-ready 脚本、plan lint、批次日脚本均未改动）；新增的 `scripts/check-doc-paths-3018.sh` 是本单交付物（判据本身），只读 docs/spec/ui/ui.md 与 git 树。

*Model: DeepSeek V4.1 Flash 1017*
