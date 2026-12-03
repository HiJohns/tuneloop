# Work Summary — #2956 删除 PC 品牌化死代码（BrandProvider + 未路由的 pages/Login）+ 规格口径对齐

> **Round 1 审计返工（Bug 1）已并入**：docs/spec/ui/ui.md §6.1 原先仍把不存在的品牌实现写成「前端实现 / 小程序实现」，
> 与 §1.1 新增的「渲染层未接入」自相矛盾。本轮把 §6.1 改为真实口径，并在 `scripts/verify-2956.sh r4` 增加
> §6.1 真实态断言 + 父提交红样（DOC_S61_REAL_STATE=1 / RED_S61_FAKE_IMPL=1）。矩阵 R1–R4 不变（Acceptance Freeze）。

## 修改内容

- **删除死代码**（git rm）：frontend-pc/src/components/BrandProvider/index.tsx、frontend-pc/src/pages/Login/index.tsx。
  - 全仓引用清零（frontend-pc/src 内 BrandProvider / pages/Login 命中 0 行）；断链导入（pages/Login 的 '../components/BrandProvider' → src/pages/components 不存在）随消费页一起消失。
- **文档口径对齐**（docs/spec/ui/ui.md）：
  - §1.1 白标化：改为「后端 GET /api/common/brand-config 契约已就绪（api.md §3.1）/ PC 渲染层当前未接入 / 接入渲染需产品定义落点后另立 Issue」。
  - §3.2 登录页：整节替换为真实口径「PC 无本地 /login 路由，登录由 IAM OAuth 托管（buildIAMLoginURL / redirectToIAMLogin）」。
  - **§6.1 白标化技术要点（Round 1 审计 Bug 1）**：删除两段虚构实现（PC Hook 注入 --brand-primary、小程序 wx.request + 全局缓存），
    改为真实状态：后端 `GET /api/common/brand-config` 契约就绪（`docs/spec/api/api.md` §3.1）/ PC 与小程序的品牌渲染层均未接入 /
    接入前需先定义标识来源、注入范围与加载态；并写明「本节不得再给出已实现性质的代码示例」。
  - **同文件同口径的连带清理（3 处，计划 Core Update 未逐行列出，属删除的直接后果）**：组件清单删除 `BrandProvider` 行；覆盖率表把「白标化BrandProvider ✅✅ 100%」降级为「后端契约就绪、PC 渲染层未接入（未实现/规划中）」；目录结构删除 BrandProvider 目录项。若不清理，文档仍宣称一个已不存在的组件（正是本单要消除的「文档假绿」）。
- **证据执行器**：新增 scripts/verify-2956.sh（r1 死代码/零引用 + 父提交红样；r2 PC 生产构建；r3 ESLint no-undef；r4 文档口径 token）。

## 涉及文件

| 文件 | 类型 |
|---|---|
| frontend-pc/src/components/BrandProvider/index.tsx | 删除 |
| frontend-pc/src/pages/Login/index.tsx | 删除 |
| scripts/verify-2956.sh | 证据执行器 |
| docs/spec/ui/ui.md | 核心文档（§1.1 / §3.2 / §6.1 + 3 处连带清理） |
| docs/evidence/2956/* | 证据 |

- **Commit（fix，Round 1 返工）**：5676c120a
- **Commit（fix，首轮）**：697dfa979

## Remote

- `remote: origin/issue-2956; fix=5676c120a pushed=yes; evidence pushed=yes; gate=RESULT: PASS`

## 验证层级（#70 / #2651 / Gate Scope）

- **Gate Scope: local**，`Gate-Board: #2450`（OPEN + `type:batch`）。
- 本地执行：frontend-pc 的 `npm run build`（R2，经 heavy-run 锁）+ `npx eslint "src/**/*.{js,jsx}"`（R3）+ 源码树静态断言（R1/R4）。
- 后端全量 `go test ./...` 与本单无关（纯前端删除 + 文档），由批次看板 #2450 承担。

## 红绿实证（删除类：父提交红样证明断言不自证真）

- 绿（HEAD）：`GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`；§6.1 `DOC_S61_REAL_STATE=1`（无代码块、无 setProperty( 注入、含「未接入」）。
- 红（删除类基线 = 首个 fix 提交的父提交 `697dfa979^`）：`RED_FILES_PRESENT=2`、`RED_REF_HITS=4`（≥2 断言 `RED_REF_HITS_ATLEAST_2=1`）、`RED_BROKEN_IMPORT=1`。
- 红（文档类基线 = 返工提交父提交 `e11f0e9d7`）：§6.1 含 2 个代码块 + setProperty( 注入 → `RED_S61_FAKE_IMPL=1`（证明 §6.1 断言不自证真）。
- 说明：返工提交的父提交已删除死代码，故 R1 基线固定为 `FIRST_FIX_SHA^`（`scripts/verify-2956.sh` 内 `R1_BASE_REF`），避免删除类红样在返工后失效。

```
GREEN_FILES_PRESENT=0
GREEN_REF_HITS=0
GREEN_BROKEN_IMPORT=0
RED_FILES_PRESENT=2
RED_REF_HITS=4
RED_REF_HITS_ATLEAST_2=1
RED_BROKEN_IMPORT=1
DOC_S61_REAL_STATE=1
RED_S61_FAKE_IMPL=1
```

- 构建/静态证据：`BUILD_EXIT=0`、`DIST_INDEX=1`、`NOUNDEF_ERRORS=0`、`ESLINT_ERRORS_TOTAL=0`、`DOCS_EXIT=0`。

## Accepted Plan 对照

| 计划项 | 状态 |
|---|---|
| 3.1 删除两个死文件（git rm） | PASS |
| 3.2 文档 §1.1 / §3.2 改写 | PASS |
| 3.3 scripts/verify-2956.sh r1–r4 | PASS |
| §6.1 同口径收敛（Round 1 审计 Bug 1，观察到的错误；无需新增矩阵行/合同行） | PASS |

## Evidence Contract（R1–R4 全部 PASS）

| 行 | 命令 | 结果 | 产物 |
|---|---|---|---|
| R1 | `bash scripts/verify-2956.sh r1` | PASS | `docs/evidence/2956/R1-dead-code.txt` |
| R2 | `bash scripts/verify-2956.sh r2` | PASS | `docs/evidence/2956/R2-build.txt` |
| R3 | `bash scripts/verify-2956.sh r3` | PASS | `docs/evidence/2956/R3-eslint.txt` |
| R4 | `bash scripts/verify-2956.sh r4` | PASS | `docs/evidence/2956/R4-docs.txt` |

- `docs/evidence/2956/evidence.json`：schema v1，4 行各一条记录、pass=true、dirty=false、build=1.0.5676c120a、commit=5676c120a（4 份 artifact 首行逐字一致）、plan_sha256=d1092f6e（计划未变）。

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions（实测值） |
|---|---|---|---|---|
| R1 | 删除后的工作树 + 父提交 base=697dfa979^ | grep -rn / git ls-files / git show | `docs/evidence/2956/R1-dead-code.txt` | GREEN_FILES_PRESENT=0、GREEN_REF_HITS=0、GREEN_BROKEN_IMPORT=0、RED_FILES_PRESENT=2、RED_REF_HITS_ATLEAST_2=1、RED_BROKEN_IMPORT=1 |
| R2 | 修后干净工作树（frontend-pc 依赖已装） | npm run build（Vite） | `docs/evidence/2956/R2-build.txt` | BUILD_EXIT=0、DIST_INDEX=1 |
| R3 | 修后干净工作树，eslint 全量 src/**/*.{js,jsx} | npx eslint --format json | `docs/evidence/2956/R3-eslint.txt` | NOUNDEF_ERRORS=0、ESLINT_ERRORS_TOTAL=0 |
| R4 | 修后 ui.md §1.1 / §3.2 / §6.1 + 父提交 `e11f0e9d7` §6.1 红样 | bash scripts/verify-2956.sh r4 | `docs/evidence/2956/R4-docs.txt` | DOC_NO_BRANDPROVIDER_CLAIM=1、DOC_PC_LOGIN_IAM=1、DOC_BRAND_ENDPOINT_REF=1、DOC_S61_REAL_STATE=1、RED_S61_FAKE_IMPL=1、DOCS_EXIT=0 |

## 矩阵 n/n（4/4）

| 矩阵行 | 状态 | 证据 |
|---|---|---|
| R1 死代码删除（零引用 + 断链消失；父提交红样证明断言不自证真） | PASS | `docs/evidence/2956/R1-dead-code.txt` |
| R2 PC 生产构建 exit 0（删除后无 Module not found） | PASS | `docs/evidence/2956/R2-build.txt` |
| R3 ESLint no-undef 零错误（删除后无悬空引用） | PASS | `docs/evidence/2956/R3-eslint.txt` |
| R4 规格口径对齐（§1.1 白标化 + §3.2 登录页） | PASS | `docs/evidence/2956/R4-docs.txt` |

## 被翻转 / 保持的既有断言

- 无测试引用这两个文件（删除不翻转任何测试断言）；「旧行为不再发生」由 R1 的 GREEN_REF_HITS=0 + 父提交 RED_* 固定。
- 保持不变：后端 GET /api/common/brand-config 与 api.md §3.1；frontend-pc/tailwind.config.js 的 brand.* 令牌与 admin/instrument/Detail.jsx 的 text-brand-primary；docs/archive/reports/* 历史报告。

## 同类路径对称扫描

```
grep -rn "BrandProvider" frontend-pc/src        -> 0（删除后）
grep -rn "pages/Login" frontend-pc/src          -> 0
grep -rn "brand-primary\|--brand-logo-url" frontend-pc/src
  -> 仅 Tailwind token 用法（text-brand-primary），无 Provider 写入方
grep -rn "BrandProvider" docs/spec/ui/ui.md     -> 仅 §1.1 / §3.2 的「已删除」表述 + §6.1 已删除文件清单
grep -rn "useBrandConfig\|utils/brand.js\|getBrandConfig" docs --include='*.md' | grep -v '^docs/archive/' | grep -v '^docs/evidence/'
  -> docs/spec/ui/ui.md: 0 命中（§6.1 虚构实现已删除）；仅剩 docs/en/*_report.md 历史报告（见下行）
grep -rln "BrandProvider" docs/archive docs/en
  -> docs/archive/reports/pc_frontend_development_report.md、docs/archive/reports/frontend_api_investigation_report.md、
     docs/en/pc_frontend_development_report.md、docs/en/frontend_api_investigation_report.md（历史报告，计划 D4 / Out of Scope：不改）
```

## Dependency Order / 验收规则

- Dependencies：无。
- 未修改任何验收规则：仅给既有执行器 r4 **新增** §6.1 断言（不删改 R1–R4 既有 token），未改 eslint 配置、未改 heavy-run / pre-ready 规则、未改矩阵/合同行。
- 无 out-of-scope 用户可见缺陷被口头延期：品牌化渲染接入（DB 后端配置 + 主题落点）已在计划 Out of Scope 显式排除，属产品决策。

### 契约三向核对

| 面向 | 权威位置 | 本次改动 | 一致性 |
|---|---|---|---|
| Plan / 文档契约 | docs/spec/ui/ui.md §1.1 / §3.2 / §6.1（核心文档） | 白标化=后端就绪/渲染未接入（三处同口径）；登录=IAM OAuth 托管 | 与实现（删除）+ R4 token 一致 |
| 后端契约（不改） | backend/main.go 的 publicGroup GET /common/brand-config；docs/spec/api/api.md §3.1 | 未改 | 端点与字段未变，R4 断言保留 brand-config 指引 |
| 前端实现 | frontend-pc/src（删除两文件） | 零引用、构建通过 | R1（零引用）+ R2（BUILD_EXIT=0）+ R3（no-undef=0） |

## Round 1 审计项对照（fixreview）

| 审计项 | 矩阵行 | 修复后证据 | 判定 |
|---|---|---|---|
| Bug 1：§6.1 仍把不存在的品牌实现写成「前端实现 / 小程序实现」，与 §1.1「无 `--brand-primary` 写入方」自相矛盾（阻塞） | R4（同口径文档断言；冻结合同未新增行） | `docs/evidence/2956/R4-docs.txt`：`DOC_S61_REAL_STATE=1`（§6.1 无代码块 / 无 `setProperty(` 注入 / 含「未接入」）、`RED_S61_FAKE_IMPL=1`（父提交 `e11f0e9d7` §6.1 有 2 个代码块 + 注入） | FIXED |
| 复核项：重跑 `bash scripts/verify-2956.sh r4` → token 不变 | R4 | 见上（原 4 个 token 仍为 1/1/1/0） | PASS |
| 复核项：同类路径对称扫描补 useBrandConfig / utils/brand.js / --brand-primary 实测输出 | — | 见「同类路径对称扫描」：docs/spec/ui/ui.md 0 命中；仅历史报告（docs/archive、docs/en 下的历史报告，D4 不改）保留旧述 | PASS |
| 非阻塞观察 1：README 第 441 行的项目结构树仍列两个已删目录 | — | 既存文档债（同树其它条目亦不存在），`README.md` 不在 `### Files`，Acceptance Freeze 不扩写；建议 Owner 另立「README 结构树同步」单 | ACK（不在本单） |
| 非阻塞观察 2：GREEN_BROKEN_IMPORT 语义偏弱 | R1 | 断链实质由 `GREEN_FILES_PRESENT=0` + 红样 `RED_BROKEN_IMPORT=1`（消费页存在且导入目标目录缺失）承担；本轮未改断言定义（计划 G0 已冻结） | ACK（不在本单） |
| 非阻塞观察 3：`docs/evidence/2956/evidence.json` 的 environment 字段记录 worktree 路径与固定布局不一致 | — | 本轮 environment 仍记录实际使用路径 `/home/coder/worktrees/tuneloop/wt-2956`（provenance 以 commit 为准，`dirty=false`） | ACK（流程记录） |

### 根因分类（fixreview 必填）

- [ ] 计划 / [ ] 输入 / [ ] 工具 / [x] 执行
- 根因：文档同口径只改了被点名的 §1.1/§3.2 与 3 处连带处，漏掉同文件矛盾最直接的 §6.1（同类路径漏改，非计划缺口、非输入/工具问题）。
- 两轮升级：同一验收行（R4）本轮首次失败，未触发「连续两轮失败」；已收敛到唯一口径，无需 Architect 扩写计划。

## 部署侧（不阻塞 ready）

- 预生产 PC（preweb）确认登录仍走 IAM OAuth、后台页面无 --brand-primary 依赖报错；执行与回评归部署侧。

*Model: DeepSeek V4.1 Flash 1017*
