## Accepted Plan — #2956 删除 PC 品牌化死代码（`BrandProvider` + 未路由的 `pages/Login`）+ 规格口径对齐 (Rev 1)

**Tags**: code:frontend, dead-code, doc

### 0. 结论与范围

**Follow-up 事实核对（逐条可复现，见 §1）**：PC 品牌化在前端是**死链**，选 `proposed_acceptance` 的
**① 删除死代码 + 同步文档**：

| 事实 | 复现 |
|------|------|
| `BrandProvider` 从未被挂载 | `grep -rn "BrandProvider" frontend-pc/src` → 只有 `components/BrandProvider/index.tsx`（定义）与 `pages/Login/index.tsx:3`（`import { useBrand }`），**无 mount 点** |
| `pages/Login/index.tsx` 未被路由 | `App.jsx` 的登录是 **IAM 托管**（`buildIAMLoginURL()` / `redirectToIAMLogin()`，`App.jsx:92,143`），`grep -n "Login" App.jsx` 无本地路由；全仓无 `pages/Login` 引用（除自身） |
| 导入路径已失效 | `pages/Login/index.tsx:3` `import { useBrand } from '../components/BrandProvider'` → 解析为 `src/pages/components/BrandProvider`（`ls frontend-pc/src/pages/components` → 不存在） |
| 组件本身的数据访问也是错的 | `components/BrandProvider/index.tsx:40-46`：`const data = await api.get(...)` 后读 `data.primary_color`；而 `api.get` 返回信封 `{code,data}`（`AGENTS.md` 维度 3）→ 即使挂载也会走 `|| '#6366F1'` 兜底 |
| 后端侧无需改 | `GET /api/common/brand-config` 已在 `backend/main.go:290` 接线并按 `docs/spec/api/api.md:1273` §3.1 暴露（#2955 收口）；本单**不动后端** |

**为什么选①（删除）而不是②（挂载 BrandProvider）**：

1. `#2955` Decision Lock D4 已明确：`brand_configs.tenant_id` 在 `#2643` 被改名为 `tenant_id_deprecated`，**跨租户品牌语义未定义**，DB 后端配置「另立 Issue」，当前实现只返回**硬编码默认表**（`brand.go:35-54`）。此刻挂载只会把常量默认色当「品牌能力」上线，**无用户可见价值**。
2. PC 的登录页由 IAM 托管，本地登录页**没有宿主路由**；挂载 Provider 需要先决定「挂在哪个壳、加载态是否阻塞首屏、`client_id` 从哪来」——这是**产品/设计决策**，仓库内无对应规格（`docs/spec/ui/ui.md:11-14` 只有一句口号）。
3. 组件的数据访问形状是错的（见上表第 4 行）；「挂载」实际等于「先修数据访问 + 新增主题落点 + 定义加载态」，属于**功能实现**，不是本 Follow-up 的死代码处置。
4. 删除后 `--brand-primary` / `text-brand-primary` 的既有用法**不受影响**：`frontend-pc/tailwind.config.js:9-14` 已定义 `brand.primary` 等颜色；`admin/instrument/Detail.jsx` 的 `text-brand-primary` 走 Tailwind token，与 Provider 无关。

**本单不做**：不改后端 / 不改 `api.md` §3.1 契约；不实现品牌主题渲染（DB 后端配置 + 渲染落点另立 Issue）；不动 `admin/instrument/Detail.jsx` 的 Tailwind token。

**为什么单 Issue、不拆分**：一处死链的三件套（两个文件 + 规格口径），见 `### Workload`（M）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，可在仓库内复现） |
|----|------------------|
| 死代码清单（唯一） | `frontend-pc/src/components/BrandProvider/index.tsx`（87 行）、`frontend-pc/src/pages/Login/index.tsx`（~90 行）；全仓引用 = 二者互相引用，第三处为零 |
| 路由权威 | `frontend-pc/src/App.jsx`：登录走 IAM（`buildIAMLoginURL` `:92`、`redirectToIAMLogin` `:143`、超时重定向 `:609-615`）；`main.jsx` 只挂 `App` |
| 后端契约 | `backend/main.go:290` `publicGroup.GET("/common/brand-config", handlers.GetBrandConfig)`；响应字段 `primary_color/logo_url/brand_name/support_phone`（`backend/handlers/brand.go:24-29`，`docs/spec/api/api.md:1273` §3.1） |
| Tailwind 令牌 | `frontend-pc/tailwind.config.js:9-14` `brand: { primary:'#108ee9', bg, text, unit }` → `text-brand-primary` 等类有效，删除 Provider 不影响 |
| 文档现状 | `docs/spec/ui/ui.md:11-14` §1.1 宣称「BrandProvider: 根据 `client_id` 动态加载品牌配置」「覆盖范围: 所有页面（小程序/PC）支持主题切换」；`docs/spec/ui/ui.md:1777-1836` §3.2「登录页 (`/login`)」整节是一份**不存在的页面**的组件结构与 BrandProvider 实现示例（无路由、无挂载） |
| 归档文档 | `docs/archive/reports/*.md` 提到 BrandProvider 属历史报告（`docs/archive/` 只读，不随实现变动）→ 本单**不改归档** |
| 构建/校验基线 | `npm run build`（Vite）与 `npx eslint "src/**/*.{js,jsx}"`；analyze 为轻节点不执行构建 → R2/R3 由 `/work` 在 heavy 侧执行；若 HEAD 构建失败，**必须**用父提交同命令判定是否既存（见 R2 负例），禁止静默放宽 |
| 损坏输入拒绝 | 删除后若仍有引用 → `npm run build` 直接 `Module not found`（构建非 0）→ 证据 FAIL，不会假绿；`verify-2956.sh` 任一 token 缺失 → `# RESULT=FAIL` |
| 重命令 | `npm run build` 经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep` / `git show` / `git ls-files` 为秒级轻命令 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧行为/断言 | 新行为/断言 | 理由 |
|------|-------------|-------------|------|
| `frontend-pc/src/pages/Login/index.tsx`、`frontend-pc/src/components/BrandProvider/index.tsx`（死代码，无测试引用） | 两文件存在；`pages/Login` 内 `../components/BrandProvider` 断链 | 两文件删除；全仓 `BrandProvider` / `pages/Login` 引用 = 0 | 无宿主路由 + 无 mount 点 + 数据访问形状错误（§0） |
| `docs/spec/ui/ui.md:11-14` §1.1 白标化适配 | 宣称 BrandProvider 动态加载、覆盖所有页面 | 改为「**后端**已提供 `GET /api/common/brand-config`（`api.md` §3.1）；**PC 渲染层未接入**；主题渲染接入需产品定义落点（另立 Issue）」 | 规格必须描述真实能力；把死代码写成设计原则会让每位读者误判已实现 |
| `docs/spec/ui/ui.md:1777-1836` §3.2 登录页 | 一段虚构的 `pages/Login/index.tsx` + `BrandProvider` 实现示例 | 改为真实口径：PC **无本地 `/login` 路由**，登录由 IAM OAuth 托管（`buildIAMLoginURL` / `redirectToIAMLogin`，`App.jsx:92,143`）；页面级登录 UI 不在本仓 | 同类「文档说得到、页面点不到」的返工来源（#2934 教训） |
| `frontend-pc/tailwind.config.js` 的 `brand.*` 令牌与 `admin/instrument/Detail.jsx` 的 `text-brand-primary` | 生效 | **保持不变** | 与 Provider 无关（Tailwind 静态令牌） |
| 后端 `GET /api/common/brand-config` 与其测试/文档 | 不变 | **保持不变** | 本单不改后端；该端点是公共契约，后续接入方可用 |

**结论**：本单**不翻转任何测试断言**（两文件无测试引用、无 mount 点）；「旧行为不再发生」由 R1 的
`GREEN_REF_HITS=0` + `RED_REF_HITS≥2`（父提交实测）固定，而不是靠「文件删了就算完」。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 删除（`git rm`）

- `frontend-pc/src/pages/Login/index.tsx`
- `frontend-pc/src/components/BrandProvider/index.tsx`

删除后必须保证：`grep -rn "BrandProvider\|pages/Login" frontend-pc/src` → **0 行**；`npm run build` exit 0。

#### 3.2 文档（见 `## Core Update`）

- `docs/spec/ui/ui.md` §1.1：改写白标化条目为「后端契约已就绪 / PC 渲染层未接入」。
- `docs/spec/ui/ui.md` §3.2：整节替换为「PC 登录 = IAM OAuth 托管」的真实口径，删除虚构组件树与 Provider 示例，保留对 `GET /api/common/brand-config`（`api.md` §3.1）的指引。

#### 3.3 证据执行器（新增 `scripts/verify-2956.sh`）

模式 `r1|r2|r3|r4`，产物落 `docs/evidence/2956/`；首行
`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=<true|false>`，末行 `# RESULT=PASS|FAIL`；`dirty=true` 判 FAIL；
只输出 `NAME=VALUE` token（构建/eslint 原始日志留 `TMPDIR`，退出清理）。

| 模式 | 内容 | token |
|------|------|-------|
| `r1` | 死代码消失 + 零引用 + 断链消失；**红样**取 `git show <base>:<path>`（`base = <first-fix-commit>^`）证明父提交确有 2 文件、≥2 处引用、且 `pages/components` 不存在（断链） | `GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`、`RED_FILES_PRESENT=2`、`RED_REF_HITS=2`（≥2 断言为 `RED_REF_HITS_ATLEAST_2=1`）、`RED_BROKEN_IMPORT=1` |
| `r2` | `cd frontend-pc && npm run build`（经 `heavy-run`）；若失败，追加父提交同命令的基线判定（`BASE_BUILD_EXIT`）并**整体 FAIL** | `BUILD_EXIT=0`、`DIST_INDEX=1`；分级：`BASE_BUILD_EXIT`（0/非 0，仅用于区分「本单引入」与「既存」，不改变 FAIL 判定） |
| `r3` | `npx eslint "src/**/*.{js,jsx}" --format json` → 统计 `no-undef` 数与总 error 数 | `NOUNDEF_ERRORS=0`、`ESLINT_ERRORS_TOTAL=<记录值>`（只记录，不设门槛：`AGENTS.md` 只要求 `no-undef` 为 0） |
| `r4` | 文档口径 token（`docs/spec/ui/ui.md` §1.1 与 §3.2） | `DOC_NO_BRANDPROVIDER_CLAIM=1`、`DOC_PC_LOGIN_IAM=1`、`DOC_BRAND_ENDPOINT_REF=1`、`DOCS_EXIT=0` |

- **提交约定**：删除 + 执行器提交以 `fix(issue-2956): …` 开头；证据另用 `docs(evidence): issue-2956 …` 提交（不带 `fix(issue-2956)` 前缀）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §1.1「白标化适配」（`:11-14`） | 「**BrandProvider**: 根据 `client_id` 动态加载品牌配置」「**动态变量**: `--brand-primary`, `--brand-logo-url`」「**覆盖范围**: 所有页面（小程序/PC）支持主题切换」——三项均与实现不符（组件已删除、变量无人写入、覆盖范围为 0） | 改写为：① 后端已提供公共品牌配置读取端点（`GET /api/common/brand-config`，契约见 `docs/spec/api/api.md` §3.1，字段 `primary_color/logo_url/brand_name/support_phone`）；② **PC 渲染层当前未接入**：不存在 `BrandProvider` 挂载点、无 `--brand-primary` 写入方；③ 接入渲染（主题色/Logo/名称落点、`client_id` 来源、加载态）需产品定义后另立 Issue | 设计原则章节必须描述真实能力；把死代码写成「已实现」是文档层假绿 |
| `docs/spec/ui/ui.md` §3.2「登录页 (`/login`)」（`:1777-1836`） | 整节虚构：`pages/Login/index.tsx` 组件结构 + `BrandProvider` 实现示例 + `<BrandProvider config={brandConfig}>` 用法 | 整节替换为真实口径：**PC 无本地 `/login` 路由**；登录统一由 IAM OAuth 托管（`frontend-pc/src/App.jsx`：`buildIAMLoginURL()` `:92`、`redirectToIAMLogin()` `:143`、会话超时重定向 `:609-615`），登录页 UI 由 IAM（beaconiam）提供；本仓不维护页面级登录组件；若未来需要品牌化登录入口，按 §1.1 的「另立 Issue」流程先定义落点 | 文档描述一个不存在且不可达的页面，会让评审/排障按虚构结构找代码 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 死代码删除（零引用 + 断链消失；父提交红样证明断言不自证真） | `frontend-pc/src/pages/Login/index.tsx`、`frontend-pc/src/components/BrandProvider/index.tsx`、`scripts/verify-2956.sh` | `bash scripts/verify-2956.sh r1` | HEAD（已删除）vs `base = <first-fix-commit>^`（删除前）；`grep` + `git ls-files` + `git show` | PC（前端源码树） | `GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`、`RED_FILES_PRESENT=2`、`RED_REF_HITS_ATLEAST_2=1`、`RED_BROKEN_IMPORT=1` | R1 |
| R2 PC 生产构建 exit 0（删除后无 `Module not found`） | `frontend-pc/src/pages/Login/index.tsx`、`frontend-pc/src/components/BrandProvider/index.tsx` | `bash scripts/verify-2956.sh r2` | 修后干净工作树；重命令经 `scripts/heavy-run.sh` | PC（Vite build） | `BUILD_EXIT=0`、`DIST_INDEX=1`；失败时附 `BASE_BUILD_EXIT` 分级 | R2 |
| R3 ESLint `no-undef` 零错误（删除后无悬空引用） | `frontend-pc/src/pages/Login/index.tsx`、`frontend-pc/src/components/BrandProvider/index.tsx` | `bash scripts/verify-2956.sh r3` | `npx eslint "src/**/*.{js,jsx}" --format json` | PC | `NOUNDEF_ERRORS=0`、`ESLINT_ERRORS_TOTAL=<记录值>` | R3 |
| R4 规格口径对齐（§1.1 白标化 + §3.2 登录页） | `docs/spec/ui/ui.md` | `bash scripts/verify-2956.sh r4` | 修后文档只读 token 断言 | 文档 | `DOC_NO_BRANDPROVIDER_CLAIM=1`、`DOC_PC_LOGIN_IAM=1`、`DOC_BRAND_ENDPOINT_REF=1`、`DOCS_EXIT=0` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 删除后的工作树（两文件已 `git rm`）+ 父提交 `base`（含两文件与断链 import） | 源码树 `frontend-pc/src`（`grep -rn "BrandProvider\|pages/Login"`、`git ls-files --error-unmatch`、`git show <base>:<path>`） | `docs/evidence/2956/R1-dead-code.txt` | 首行 provenance；`GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`、`RED_FILES_PRESENT=2`、`RED_REF_HITS_ATLEAST_2=1`、`RED_BROKEN_IMPORT=1`；末行 `# RESULT=PASS` | 删除后仍有引用（`GREEN_REF_HITS>0`）；文件仍在（`GREEN_FILES_PRESENT>0`）；父提交红样不成立（`RED_FILES_PRESENT!=2` / `RED_REF_HITS_ATLEAST_2=0`）→ FAIL |
| R2 | 修后干净工作树（`frontend-pc` 依赖已安装；`npm run build`） | `frontend-pc`（Vite 生产构建） | `docs/evidence/2956/R2-build.txt` | `BUILD_EXIT=0`、`DIST_INDEX=1`；若 `BUILD_EXIT!=0` 则 `BASE_BUILD_EXIT` 必须存在（判定既存/本单引入），且结论仍 FAIL | 构建失败（悬空 import / 语法错误）；`DIST_INDEX=0`（构建空转）→ FAIL |
| R3 | 修后干净工作树；eslint 全量 `src/**/*.{js,jsx}` | `frontend-pc`（ESLint JSON） | `docs/evidence/2956/R3-eslint.txt` | `NOUNDEF_ERRORS=0`；`ESLINT_ERRORS_TOTAL` 记录在案 | `NOUNDEF_ERRORS>0`（悬空引用/未定义符号）→ FAIL |
| R4 | 修后 `docs/spec/ui/ui.md` §1.1 与 §3.2 | `bash scripts/verify-2956.sh r4` | `docs/evidence/2956/R4-docs.txt` | `DOC_NO_BRANDPROVIDER_CLAIM=1`（§1.1 不再声称 BrandProvider 动态加载）、`DOC_PC_LOGIN_IAM=1`（§3.2 写明 IAM 托管登录）、`DOC_BRAND_ENDPOINT_REF=1`（§1.1 保留 `brand-config` 契约指引）、`DOCS_EXIT=0` | §1.1 仍写「BrandProvider 动态加载 / 覆盖所有页面」；§3.2 仍保留虚构组件树；§1.1 丢了 `brand-config` 指引 → FAIL |

### Assertions（G0 通用口径）

- **headers**：4 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单
  `fix(issue-2956)` 提交；`docs/evidence/2956/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **section order**：R1 段序固定 `GREEN_FILES_PRESENT` → `GREEN_REF_HITS` → `GREEN_BROKEN_IMPORT` → `RED_FILES_PRESENT` →
  `RED_REF_HITS_ATLEAST_2` → `RED_BROKEN_IMPORT`；R4 段序固定 `DOC_NO_BRANDPROVIDER_CLAIM` → `DOC_PC_LOGIN_IAM` → `DOC_BRAND_ENDPOINT_REF` → `DOCS_EXIT`。
- **row count**：R1 = 6 行 token；R2 = 2（失败时 3）；R3 = 2；R4 = 4。
- **language**：token 名全大写英文；值只允许 `0/1/整数/固定枚举`；`RED_REF_HITS` 允许为整数（实测值），但必须同时给出
  `RED_REF_HITS_ATLEAST_2=1` 的布尔断言，避免「引用数变了就自动通过」。
- **derived values**：`GREEN_REF_HITS` / `RED_REF_HITS` 来自真实 `grep -rn` 计数；`GREEN_BROKEN_IMPORT` 来自
  `test -d frontend-pc/src/pages/components`；`BUILD_EXIT` 来自 `npm run build` 退出码——不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，每条以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 选 Follow-up ①（删除死代码 + 文档同步），**不**在本单挂载 BrandProvider | Architect（依据 `#2955` D4：DB 后端品牌配置另立、跨租户语义未定义） | 本计划接受即锁定 | 现在挂载 = 把硬编码默认色当品牌能力上线，且需产品定义落点/加载态；若 Owner 要「PC 品牌化上线」，需另立 Issue（含 DB 后端配置 + 设计稿），本单删除不阻塞后续新增 |
| D2 同时删除 `pages/Login/index.tsx`（未路由 + 断链 import），而不是仅删 Provider | Architect | 本计划接受即锁定 | 只删 Provider 会留下「引用不存在模块」的页面，`npm run build` 一旦被任何入口引入即失败（当前仅因无人 import 而未爆） |
| D3 文档口径改写为「后端契约已就绪 / PC 渲染层未接入」 | Architect（`docs/spec/ui/ui.md` 为核心文档） | 本计划接受即锁定 | 保留原「已实现」表述会让下一轮审计再次按文找代码（本轮缺口正是这样隐身） |
| D4 `docs/archive/reports/*` 的历史报告不改 | Architect | 本计划接受即锁定 | `docs/archive/` 是历史快照，改它等于篡改历史记录；现状由 §1.1/§3.2 的描述承担 |
| D5 不动后端 `GET /api/common/brand-config` 与 `api.md` §3.1 | Architect | 本计划接受即锁定 | 该端点是公共契约且有测试；删除死码不影响它 |
| D6 `ESLINT_ERRORS_TOTAL` 只记录、不设 0 门槛（`no-undef` 才是硬门槛） | Architect（`AGENTS.md` 强制验证清单） | 本计划接受即锁定 | 把全量 error 设 0 会让本单被既存 lint 债阻塞（超出本单范围）；若出现 `no-undef` 则必须修（属本单引入） |
| D7 全量后端 `go test ./...` 与本单无关（纯前端删除 + 文档）：Gate Scope local；PC 构建/ESLint 在本单，全量后端回归由 develop 批次看板 #2450 承担 | Architect + Owner | Gate Scope 绑定 #2450（已核验：OPEN + `type:batch`） | 若 #2450 关闭/换波，`/work` 必须重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2956 --summary-file docs/evidence/2956/work-summary.md --changed-files docs/evidence/2956/changed-files.txt --evidence-file docs/evidence/2956/evidence.json --report docs/evidence/2956/pre-ready-2956.json`
- 行级验证：`bash scripts/verify-2956.sh r1` … `r4`（逐行 PASS/FAIL，产物落 `docs/evidence/2956/`）。
- 前端门禁：`cd frontend-pc && npm run build`（R2）+ `npx eslint "src/**/*.{js,jsx}"`（R3）在本单执行。
- 部署侧（不阻塞本单 ready）：预生产 PC（`preweb`）确认登录仍走 IAM OAuth、后台页面无 `--brand-primary` 依赖报错；执行与回评归部署侧。

## Out of Scope

- 品牌主题渲染接入（DB 后端 `brand_configs` 读取、跨租户语义、主题色/Logo/名称落点、`client_id` 来源、加载态）：需产品定义，另立 Issue（`#2955` D4 已把 DB 后端配置排除在 #2955 之外）。
- 后端 `backend/handlers/brand.go`、`backend/main.go:290`、`docs/spec/api/api.md:1273` §3.1：不改。
- `frontend-pc/tailwind.config.js` 的 `brand.*` 令牌与 `admin/instrument/Detail.jsx` 的 `text-brand-primary`：保留（与 Provider 无关）。
- `docs/archive/reports/*.md`（历史报告）：不改。
- 移动端 / weapp 的品牌化：本单不涉及（无相关实现）。
- IAM（beaconiam）登录页的品牌化：跨仓，不在本单。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2956.sh r1` | `docs/evidence/2956/R1-dead-code.txt` | exit 0 且含 `GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`、`RED_FILES_PRESENT=2`、`RED_REF_HITS_ATLEAST_2=1`、`RED_BROKEN_IMPORT=1` | PASS（6 项 token 全为期望值） | 删除后仍有引用/文件仍在；父提交红样不成立 → FAIL | dev |
| R2 | `bash scripts/verify-2956.sh r2` | `docs/evidence/2956/R2-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`DIST_INDEX=1` | PASS（2 项 token 全为期望值） | `npm run build` 非 0（悬空 import）；`DIST_INDEX=0` → FAIL（失败时必须附 `BASE_BUILD_EXIT` 分级） | dev |
| R3 | `bash scripts/verify-2956.sh r3` | `docs/evidence/2956/R3-eslint.txt` | exit 0 且含 `NOUNDEF_ERRORS=0`，并记录 `ESLINT_ERRORS_TOTAL` | PASS（`NOUNDEF_ERRORS=0`） | `NOUNDEF_ERRORS>0` → FAIL | dev |
| R4 | `bash scripts/verify-2956.sh r4` | `docs/evidence/2956/R4-docs.txt` | exit 0 且含 `DOC_NO_BRANDPROVIDER_CLAIM=1`、`DOC_PC_LOGIN_IAM=1`、`DOC_BRAND_ENDPOINT_REF=1`、`DOCS_EXIT=0` | PASS（4 项 token 全为期望值） | §1.1 仍宣称 BrandProvider / 覆盖所有页面；§3.2 仍保留虚构组件树 → FAIL | dev |

### Files（变更文件清单）

- `frontend-pc/src/pages/Login/index.tsx`（删除）
- `frontend-pc/src/components/BrandProvider/index.tsx`（删除）
- `scripts/verify-2956.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/2956/plan.md`
- `docs/evidence/2956/R1-dead-code.txt`
- `docs/evidence/2956/R2-build.txt`
- `docs/evidence/2956/R3-eslint.txt`
- `docs/evidence/2956/R4-docs.txt`
- `docs/evidence/2956/evidence.json`
- `docs/evidence/2956/changed-files.txt`
- `docs/evidence/2956/work-summary.md`
- `docs/evidence/2956/pre-ready-2956.json`

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 源码树零引用 + 父提交红样（`git show`）对照；删除类变更的确定性断言 |
| R2 | runtime | `npm run build` 真实退出码 + 产物锚点 |
| R3 | static | ESLint JSON 报告的 `no-undef` 计数 |
| R4 | static | 文档口径 token |

### Workload

- Size: M
- Basis: 4 个非证据文件（2 个删除 + 1 个执行器 + 1 份核心文档）、4 条证据行；无 migration/API/DB/跨仓依赖、无新功能
- Confidence: high（删除对象零引用零测试；构建/ESLint 是项目既有门禁；唯一不确定性是 PC 构建的既存 lint/build 债，已用 R2 的 `BASE_BUILD_EXIT` 分级与 D6 界定）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2956/R1-dead-code.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2956/R2-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2956/R3-eslint.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2956/R4-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

