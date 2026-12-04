## Accepted Plan — #2956 删除 PC 品牌化死代码（`BrandProvider` + 未路由的 `pages/Login`）+ 规格口径对齐（Rev 2：R4 升级为文档级 sweep 不变式）

**Tags**: code:frontend, dead-code, doc

> **Rev 2 触发**：Round 1 / Round 2 两轮审计均 REJECT，且两轮的失败点都在 R4 的**断言形态**（按小节枚举 token）——Round 1 抓到 §6.1（虚构实现代码块），Round 2 抓到 §五（覆盖率合计与「未实现（规划中）」行矛盾）。审计明确「不再接受单行补丁」，要求把 R4 升级为**文档级 sweep 不变式**。Owner 2026-12-04 裁定 **Option B：不拆分，重写 R4 为文档级 sweep**（否决「只补一行」与「拆分」）。
>
> **Rev 2 只改 R4**（矩阵 R4 行 / 合同 R4 行 / G0 R4 行 / Core Update 补两处文档点位 / Out of Scope 明确化）；**R1–R3 与 `### Files` 冻结不变**（`docs/spec/ui/ui.md`、`scripts/verify-2956.sh` 已在 Files 内）。

### 0. 结论与范围

**Follow-up 事实核对（逐条可复现）**：PC 品牌化在前端是**死链**，选 `proposed_acceptance` 的
**① 删除死代码 + 同步文档**：

| 事实 | 复现 |
|------|------|
| `BrandProvider` 从未被挂载 | `grep -rn "BrandProvider" frontend-pc/src` → 只有 `components/BrandProvider/index.tsx`（定义）与 `pages/Login/index.tsx:3`（`import { useBrand`），**无 mount 点** |
| `pages/Login/index.tsx` 未被路由 | `App.jsx` 的登录是 **IAM 托管**（`buildIAMLoginURL()` `:92` / `redirectToIAMLogin()` `:143`），无本地 Login 路由 |
| 导入路径已失效 | `pages/Login/index.tsx:3` 的 `'../components/BrandProvider'` 解析到 `src/pages/components`（不存在） |
| 后端侧无需改 | `GET /api/common/brand-config` 已在 `backend/main.go:290` 接线（#2955 收口）；本单**不动后端** |

**本单不做**：不实现品牌主题渲染（另立 Issue）；不改后端与 `api.md` §3.1；不动 `tailwind.config.js` 的 `brand.*` 令牌。

**Rev 2 的核心变化（R4）**：把「逐小节枚举 token」（§1.1 / §3.2 / §6.1 各一组）换成**三条全文不变式 + 两个真实红样**，
使「同文件同口径」的残余矛盾**在脚本里一次全扫出来**，而不是每轮由审计者读到哪一处才报哪一处：

| 不变式 | 覆盖的既有失败 | 基线实测 |
|--------|----------------|----------|
| `DOC_BRAND_CLAIM_HITS=0`（全文肯定式品牌实现声明） | Round 1 §6.1 虚构实现（散文层：`动态加载`/`实现`/`注入`/`✅ 100%`） | `697dfa979^` 实测 **4** 行 |
| `DOC_BRAND_CODE_FENCE_HITS=0`（代码围栏内的品牌实现代码） | Round 1 §6.1 / §3.2 的 `import`、`<BrandProvider config=`、`setProperty('--brand-primary'`、`getApp().globalData.brandConfig` | `697dfa979^` 实测 **5** 行 |
| `DOC_COVERAGE_TOTAL_CONSISTENT=1`（§五 表体 ↔ 合计 ↔ 文档头自洽） | Round 2 §五「1 行未实现 + 合计 100%」 | `442d9c5c0` 实测 **不一致** |

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，可在仓库内复现） |
|----|------------------|
| 死代码清单（唯一） | `frontend-pc/src/components/BrandProvider/index.tsx`、`frontend-pc/src/pages/Login/index.tsx`；全仓引用 = 二者互相引用，第三处为零 |
| 路由权威 | `frontend-pc/src/App.jsx`：`buildIAMLoginURL()` `:92`、`redirectToIAMLogin()` `:143`、会话超时重定向 `:609-615`；`main.jsx` 只挂 `App` |
| 文档权威 | `docs/spec/ui/ui.md`（核心文档）；本次 R4 覆盖 §1.1、§3.2、§五 覆盖率表、§6.1；无 `docs/en/ui/ui.md` 镜像（`ls docs/en/ui` → 不存在） |
| **实现态事实（Rev 2 新增，sweep 的判据基础）** | 分支 HEAD `442d9c5c0` 实测：全文品牌关键词命中 12 行，其中**肯定式实现声明 0 行**（全部带否定词）；代码围栏内品牌代码 0 行；§五 表体 16 行、`100%` 行 15、`未实现（规划中）` 行 1、合计行仍写 `100%`、文档头 `> 覆盖度: 100% features.md` |
| 基线（红样 1） | `697dfa979^`（首个 `fix(issue-2956)` 提交的父提交）：散文层肯定式声明 **4** 行（`:12` `根据 client_id 动态加载品牌配置`、`:1814` `**BrandProvider 实现**`、`:3600` `白标化主题注入`、`:3809` `白标化BrandProvider … ✅ ✅ 100%`）；代码围栏内 **5** 行（`:1779` `import { BrandProvider }`、`:1794` `<BrandProvider config=`、`:3823` `import { getBrandConfig }`、`:3842` `setProperty('--brand-primary'`、`:3868` `getApp().globalData.brandConfig =`） |
| 基线（红样 2） | `442d9c5c0`（Round 2 被拒的 HEAD）：§五 表体 1 行 `未实现（规划中）`，合计仍 `100%`、文档头仍 `100%` → 不变式必须为 **0**（不一致） |
| 损坏输入拒绝 | 删除后若仍有引用 → `npm run build` 非 0 → R2 FAIL；脚本任一 token 缺失 → `# RESULT=FAIL`；红样 ref 不可解析 → 输出 `=missing-ref`（≠ 期望值）并 FAIL，**不得跳过红样** |
| **sweep 的实现形式** | `scripts/verify-2956.sh r4` 用 `python3` 读工作树的 `docs/spec/ui/ui.md`（绿）与 `git show <ref>:docs/spec/ui/ui.md`（红），**不得**靠人工判读或「摘要是否诚实」；命中行号写 stderr（不写 artifact，保证 token 行数恒定） |
| 重命令 | `npm run build` 经 `scripts/heavy-run.sh`（host 锁，#2651）；`git show` / `python3` / `grep` 为秒级轻命令 |

**sweep 判据（脚本必须逐字实现，审计可复算）**

- 品牌关键词 `KW`：`BrandProvider`、`brand-config`、`白标`、`--brand-primary`、`--brand-logo-url`、`useBrandConfig`、`getBrandConfig`、`globalData.brandConfig`
- 肯定式实现标记 `AFF`：`✅`、`实现`、`注入`、`动态加载`、`setProperty`、`getApp().globalData`、`import `、`config=`、`已上线`、`已支持`、`写入方`
- 否定/删除豁免 `NEG`：`未接入`、`未实现`、`已删除`、`不存在`、`没有`、`规划中`、`另立 Issue`、`不读取`、`无任何`、`已移除`、`已下线`、`未提供`
- `DOC_BRAND_CLAIM_HITS`（散文层）= 未处于代码围栏内、含 `KW` **且** 含 `AFF` **且** 不含 `NEG` 的行数
- `DOC_BRAND_CODE_FENCE_HITS`（代码围栏层）= 处于 ```` ``` ```` 围栏内、含 `KW` 且不含 `NEG` 的行数（**不要求** `AFF`：虚构代码即使没有关键字眼也必须归零）
- 章节标题（如 `### 1.1 白标化适配`）、版本历史行（`| v2.0 | … 白标化 … |`）、后端契约陈述行（`后端契约已就绪` 不含 `AFF`）不计入——已用上述标记集在 `442d9c5c0` 实测验证（命中 0）
- `DOC_COVERAGE_*`：解析 §五 表体行（`|` 开头、非分隔行、非表头）与合计行 `**总体覆盖率…**`、文档头 `> 覆盖度…`

**Rev 2 对 Investigation Packet 的一处技术修正（需审计知情）**：packet 建议的 `DOC_CODEBLOCK_PATH_EXISTS` **不采用**，改为
`DOC_BRAND_CODE_FENCE_HITS`。理由（实测）：
① ui.md 的代码围栏内**没有任何** `frontend-pc/**` `frontend-mobile/**` `backend/**` 路径（实测 0 条）→ 该断言恒真、空转；
② 若放宽到全文路径存在性，会命中 **3 处与本单无关的既存文档漂移**（`docs/spec/ui/ui.md:2782` `StaffOrderDetail.jsx`、`:2971` `RebateConfigPage.jsx`、`:2993` `PromoPlanManagePage.jsx` 均已不存在），等于把无关文档债绑进本单（列入 Out of Scope）。
③ Round 1 的缺陷形态是「文档里写着不存在的品牌实现代码」，`DOC_BRAND_CODE_FENCE_HITS` 正对该形态且在基线实测 **5** 行命中（非空转）。

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧行为/断言 | 新行为/断言 | 理由 |
|------|-------------|-------------|------|
| 两个死代码文件（无测试引用） | 文件存在；`pages/Login` 内导入断链 | 两文件删除；全仓 `BrandProvider` / `pages/Login` 引用 = 0 | 无宿主路由 + 无 mount 点 + 数据访问形状错误 |
| `docs/spec/ui/ui.md` §1.1 / §3.2 / §6.1 | 曾宣称 BrandProvider 动态加载 / 虚构实现示例 | 已改为「后端契约已就绪 / 前端渲染层未接入 / 登录由 IAM OAuth 托管」（Round 0/1 返工已落地） | 规格必须描述真实能力 |
| `docs/spec/ui/ui.md:3757` §五 合计行 | `**总体覆盖率: 100%**`（表体已有 1 行 `未实现（规划中）`） | 写成 `已实现 15/16 项 …；未实现 1 项：白标化（…#2956）`，与表体自洽 | Round 2 Bug 1 |
| `docs/spec/ui/ui.md:5` 文档头 | `> 覆盖度: 100% features.md` | `> 覆盖度: 15/16 项（features.md）；未实现 1 项：白标化（…#2956）` | 同一「100% 覆盖」语义的第二处；不改会被下一轮按同一判据再抓（打地鼠） |
| R4 断言形态 | 逐小节枚举 4 个 token（`DOC_NO_BRANDPROVIDER_CLAIM` / `DOC_PC_LOGIN_IAM` / `DOC_BRAND_ENDPOINT_REF` / `DOC_S61_REAL_STATE`，含 2 个红样） | **10 个 sweep token**（全文散文层 / 围栏层 / §五 自洽 / 两个真实红样 / `DOCS_EXIT`） | 审计要求不变式化；Round 1 的 §6.1 覆盖由新围栏层断言承担（基线实测 5 行，含 §6.1 的 `:3823/:3842/:3868`），**覆盖不回退** |
| `frontend-pc/tailwind.config.js` 的 `brand.*` 令牌与 `admin/instrument/Detail.jsx` 的 `text-brand-primary` | 生效 | **保持不变** | 与 Provider 无关（Tailwind 静态令牌） |
| 后端 `GET /api/common/brand-config` | 不变 | **保持不变** | 本单不改后端 |

### 3. 实现要点（逐项，含验证方式）

#### 3.1（已完成，Rev 2 不再重复实现，仅需保持）删除死代码

`git rm` 两文件；`grep -rn "BrandProvider\|pages/Login" frontend-pc/src` → 0 行；`npm run build` exit 0。

#### 3.2 文档（`## Core Update`，Rev 2 新增 2 处点位）

- §1.1 / §3.2 / §6.1：保持 Round 1 返工后的真实口径（不动）。
- **§五 合计行（`:3757`）**：改为 `**总体覆盖率: 已实现 15/16 项（16 行表体）；未实现 1 项：白标化（后端 `brand-config` 契约已就绪，PC 渲染层未接入，#2956）**`
  —— 必须同时含 `15/16` 与 `未实现 1 项`，且**不得**含 `100%`。
- **文档头 `> 覆盖度`（`:5`）**：改为 `> 覆盖度: 15/16 项（features.md）；未实现 1 项：白标化（后端 `brand-config` 已就绪，渲染层未接入，#2956）`。

#### 3.3 证据执行器 `scripts/verify-2956.sh`（改 r4，其余模式不动）

r4 输出**固定 10 个 token（顺序固定）**：

| # | token | 期望 | 判据 |
|---|-------|------|------|
| 1 | `DOC_BRAND_CLAIM_HITS` | `0` | 散文层 sweep（§1） |
| 2 | `DOC_BRAND_CODE_FENCE_HITS` | `0` | 代码围栏层 sweep（§1） |
| 3 | `DOC_COVERAGE_ROWS` | `16` | §五 表体行数 |
| 4 | `DOC_COVERAGE_IMPL_ROWS` | `15` | 覆盖率为 `100%` 的行数 |
| 5 | `DOC_COVERAGE_UNIMPL_ROWS` | `1` | 覆盖率含 `未实现` 的行数 |
| 6 | `DOC_COVERAGE_TOTAL_CONSISTENT` | `1` | ① 合计行恰有 1 个 `N/M`；② `M` = 表体行数；③ `N` = `100%` 行数；④ `未实现行数` = `M - N`；⑤ 存在未实现行时合计行与文档头均不含 `100%` |
| 7 | `DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1` | `1` | 对 `697dfa979^` 跑同一散文层 sweep，命中 ≥1（实测 4） |
| 8 | `DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1` | `1` | 同上，围栏层（实测 5） |
| 9 | `DOC_COVERAGE_TOTAL_CONSISTENT_RED` | `0` | 对 `442d9c5c0` 跑同一自洽判据，必须为 0；ref 不可解析时输出 `missing-ref`（≠0）并 FAIL |
| 10 | `DOCS_EXIT` | `0` | 前 9 项全达期望时写 `0`，否则 `1` |

- 命名常量：`R4_RED1_REF=697dfa979^`（首 fix 提交之父，可用 `FIRST_FIX_SHA^` 复算）、`R4_RED2_REF=442d9c5c0`（Round 2 被拒 HEAD），均允许环境变量覆盖但**不得缺省跳过**。
- 删除 r4 内既有的 4 个 per-section token 及其 2 个红样（被 sweep 覆盖，见 §2）。
- artifact 行数恒定 10 token（另有 provenance 首行与 `# RESULT` 末行）；命中行号/差异原因只写 stderr。

#### 3.4 证据与计划同步

- 重跑 `bash scripts/verify-2956.sh r1` … `r4`，`docs/evidence/2956/R4-docs.txt` 重新生成。
- `docs/evidence/2956/evidence.json` 的 R4 行 `assert/actual` 补记 10 个 token（既有 R1–R3 行不动）。
- `docs/evidence/2956/plan.md` 按本 Rev 2 全文刷新（`plan-source.sh --issue 2956 --fresh` 的 `REFRESH:` 指引），使 P17 的四源一致。
- 提交约定：文档+脚本改动用 `fix(issue-2956): …`；证据另用 `docs(evidence): issue-2956 …`。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §1.1「白标化适配」 | 已由 Round 0 返工改为「后端契约已就绪 / PC 渲染层未接入 / 接入需另立 Issue」 | **保持**（R4 sweep 会守住，不得回退为肯定式声明） | 设计原则章节必须描述真实能力 |
| `docs/spec/ui/ui.md` §3.2「登录页」 | 已改为「PC 无本地 `/login` 路由，登录由 IAM OAuth 托管」 | **保持** | 文档不得描述不存在的页面 |
| `docs/spec/ui/ui.md` §6.1「Lin-IAM 白标化适配」 | 已删除两段虚构实现，改为真实口径 | **保持** | Round 1 Bug 1 的修复点 |
| `docs/spec/ui/ui.md:3757` §五 合计行 | `**总体覆盖率: 100%**`，而同表 `:3755` 为 `未实现（规划中）` | 改为 `已实现 15/16 项（16 行表体）；未实现 1 项：白标化（后端 brand-config 契约已就绪，PC 渲染层未接入，#2956）`；不得含 `100%` | Round 2 Bug 1：行内诚实、合计假绿 |
| `docs/spec/ui/ui.md:5` 文档头 | `> 覆盖度: 100% features.md` | 改为 `> 覆盖度: 15/16 项（features.md）；未实现 1 项：白标化（…#2956）` | 同一「100% 覆盖」语义的第二处，属 Round 2 判据的同类路径 |
| `docs/archive/reports/*.md`、`docs/en/pc_frontend_development_report.md`、`docs/en/frontend_api_investigation_report.md` | 仍描述旧实现 | **不改**（带日期的历史调查报告，`Issue: #70`） | 历史快照不可篡改；范围见 Out of Scope |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 死代码删除（零引用 + 断链消失；父提交红样证明断言不自证真） | `frontend-pc/src/pages/Login/index.tsx`、`frontend-pc/src/components/BrandProvider/index.tsx`、`scripts/verify-2956.sh` | `bash scripts/verify-2956.sh r1` | HEAD（已删除）vs `697dfa979^`（删除前） | PC（前端源码树） | `GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`、`RED_FILES_PRESENT=2`、`RED_REF_HITS_ATLEAST_2=1`、`RED_BROKEN_IMPORT=1` | R1 |
| R2 PC 生产构建 exit 0 | `frontend-pc/src/pages/Login/index.tsx`、`frontend-pc/src/components/BrandProvider/index.tsx` | `bash scripts/verify-2956.sh r2` | 修后干净工作树；重命令经 `heavy-run` | PC（Vite build） | `BUILD_EXIT=0`、`DIST_INDEX=1` | R2 |
| R3 ESLint `no-undef` 零错误 | `frontend-pc/src/pages/Login/index.tsx`、`frontend-pc/src/components/BrandProvider/index.tsx` | `bash scripts/verify-2956.sh r3` | `npx eslint "src/**/*.{js,jsx}" --format json` | PC | `NOUNDEF_ERRORS=0`、`ESLINT_ERRORS_TOTAL=<记录值>` | R3 |
| R4 规格口径（文档级 sweep：散文层 + 围栏层 + §五自洽 + 两个真实红样） | `docs/spec/ui/ui.md`、`scripts/verify-2956.sh` | `bash scripts/verify-2956.sh r4` | 绿=工作树（`442d9c5c0` + 本 Rev 2 修复）；红 1=`697dfa979^`；红 2=`442d9c5c0` | 文档 | `DOC_BRAND_CLAIM_HITS=0`、`DOC_BRAND_CODE_FENCE_HITS=0`、`DOC_COVERAGE_ROWS=16`、`DOC_COVERAGE_IMPL_ROWS=15`、`DOC_COVERAGE_UNIMPL_ROWS=1`、`DOC_COVERAGE_TOTAL_CONSISTENT=1`、`DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=1`、`DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=1`、`DOC_COVERAGE_TOTAL_CONSISTENT_RED=0`、`DOCS_EXIT=0` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 删除后的工作树（两文件已 `git rm`）+ `697dfa979^`（含两文件与断链 import） | `frontend-pc/src`（`grep -rn`、`git ls-files`、`git show`） | `docs/evidence/2956/R1-dead-code.txt` | **7 行 token**：`GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`、`RED_FILES_PRESENT=2`、`RED_REF_HITS`（整数）、`RED_REF_HITS_ATLEAST_2=1`、`RED_BROKEN_IMPORT=1`；末行 `# RESULT=PASS` | 删除后仍有引用（`GREEN_REF_HITS>0`）；文件仍在（`GREEN_FILES_PRESENT>0`）；父提交红样不成立（`RED_FILES_PRESENT!=2` / `RED_REF_HITS_ATLEAST_2=0`）→ FAIL |
| R2 | 修后干净工作树（`frontend-pc` 依赖已安装） | `frontend-pc`（Vite 生产构建） | `docs/evidence/2956/R2-build.txt` | **2 行 token**（失败时 +`BASE_BUILD_EXIT` = 3 行）：`BUILD_EXIT=0`、`DIST_INDEX=1` | 构建失败（悬空 import / 语法错误）；`DIST_INDEX=0`（构建空转）→ FAIL |
| R3 | 修后干净工作树；eslint 全量 `src/**/*.{js,jsx}` | `frontend-pc`（ESLint JSON） | `docs/evidence/2956/R3-eslint.txt` | **2 行 token**：`NOUNDEF_ERRORS=0`、`ESLINT_ERRORS_TOTAL`（整数，记录值） | `NOUNDEF_ERRORS>0` → FAIL |
| R4 | 绿：修后 `docs/spec/ui/ui.md`；红 1：`697dfa979^`；红 2：`442d9c5c0` | `bash scripts/verify-2956.sh r4` | `docs/evidence/2956/R4-docs.txt` | **10 行 token（顺序固定）**：`DOC_BRAND_CLAIM_HITS=0`、`DOC_BRAND_CODE_FENCE_HITS=0`、`DOC_COVERAGE_ROWS=16`、`DOC_COVERAGE_IMPL_ROWS=15`、`DOC_COVERAGE_UNIMPL_ROWS=1`、`DOC_COVERAGE_TOTAL_CONSISTENT=1`、`DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=1`、`DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=1`、`DOC_COVERAGE_TOTAL_CONSISTENT_RED=0`、`DOCS_EXIT=0` | 任一品牌肯定式声明残留（`DOC_BRAND_CLAIM_HITS>0`）；围栏内仍有虚构实现（`DOC_BRAND_CODE_FENCE_HITS>0`）；§五 合计与表体/文档头不自洽（`DOC_COVERAGE_TOTAL_CONSISTENT=0`）；红样不成立（`_RED_ATLEAST_1=0` 或 `DOC_COVERAGE_TOTAL_CONSISTENT_RED=1`）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：4 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2956)` 提交；`docs/evidence/2956/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **section order**：R1 段序固定 `GREEN_FILES_PRESENT` → `GREEN_REF_HITS` → `GREEN_BROKEN_IMPORT` → `RED_FILES_PRESENT` → `RED_REF_HITS` → `RED_REF_HITS_ATLEAST_2` → `RED_BROKEN_IMPORT`；R4 段序固定为上表 1→10。
- **row count**：R1 = 7；R2 = 2（失败时 3）；R3 = 2；R4 = 10（另有 provenance 首行与 `# RESULT` 末行）。**Rev 2 修正 Round 2 观察 3 的 G0 行数漂移**（原写 R1=6 / R4=4）。
- **language**：token 名全大写英文；值只允许 `0/1/整数/固定枚举`；计数类 token 必须同时给出布尔断言（`..._ATLEAST_1`），避免「计数变了就自动通过」。
- **derived values**：所有计数来自真实 `grep`/`python3` 扫描与 `git show`；`BUILD_EXIT` 来自 `npm run build` 退出码——不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，每条以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 选 Follow-up ①（删除死代码 + 文档同步），**不**在本单挂载 BrandProvider | Architect（依据 `#2955` D4；Owner 2026-12-04 选 B「不拆分」） | 本计划接受即锁定 | 挂载 = 把硬编码默认色当品牌能力上线；品牌化渲染另立 Issue |
| D2 同时删除 `pages/Login/index.tsx` | Architect | 本计划接受即锁定 | 只删 Provider 会留下引用不存在模块的页面 |
| D3 文档口径改写为「后端契约已就绪 / PC 渲染层未接入」 | Architect | 本计划接受即锁定 | 保留「已实现」表述会让下一轮审计再次按文找代码 |
| D4 历史快照不改：`docs/archive/reports/*` **及 `docs/en/` 同名带日期调查报告**（`pc_frontend_development_report.md` / `frontend_api_investigation_report.md`，`Issue: #70`） | Architect | 本计划接受即锁定（Rev 2 按 Round 2 观察 2 扩写豁免范围） | 改历史报告 = 篡改溯源 |
| D5 不动后端 `GET /api/common/brand-config` 与 `api.md` §3.1 | Architect | 本计划接受即锁定 | 该端点有测试且是公共契约 |
| D6 `ESLINT_ERRORS_TOTAL` 只记录、不设 0 门槛（`no-undef` 才是硬门槛） | Architect（`AGENTS.md` 强制验证清单） | 本计划接受即锁定 | 把全量 error 设 0 会被既存 lint 债阻塞 |
| D7 Gate Scope local，全量后端回归由批次看板 #2450 承担（已复核 OPEN + `type:batch`） | Architect + Owner | 本计划接受即锁定 | 看板关闭/换波时 `/work` 必须重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| **D8 R4 改为文档级 sweep 不变式，不再接受逐小节 token 补丁** | Architect（Owner 2026-12-04 选 B；Round 2 审计明确「不接受单行补丁」） | 本计划接受即锁定 | 若继续加小节 token：同类矛盾（§五、文档头、未来新增小节）会第 3 次触发同一判据并 auto-hold |
| **D9 红样取真实提交**：散文/围栏层红样 = `697dfa979^`（删除前基线）；§五 自洽红样 = `442d9c5c0`（Round 2 被拒 HEAD） | Architect | 本计划接受即锁定 | `697dfa979^` 的 §五 本身是**自洽**的（16 行皆 100%），不能当自洽不变式的红样；必须用引入矛盾的 `442d9c5c0` |
| **D10 文档头 `> 覆盖度` 纳入不变式** | Architect | 本计划接受即锁定 | 只改 `:3757` 会留下 `:5` 的第二个 100% 声明 → 下一轮按同一判据再拒 |
| **D11 `DOC_CODEBLOCK_PATH_EXISTS` 不采用，替换为 `DOC_BRAND_CODE_FENCE_HITS`** | Architect | 本计划接受即锁定 | 前者在 ui.md 空转（围栏内 0 条仓库路径）；放宽到全文会绑入 3 处无关既存漂移（`:2782/:2971/:2993`，见 Out of Scope） |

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
- `frontend-pc/tailwind.config.js` 的 `brand.*` 令牌与 `admin/instrument/Detail.jsx` 的 `text-brand-primary`：保留。
- **`README.md:441` 项目结构树**（仍列 `components/BrandProvider/`、`pages/Login/`）：既存文档债（同一棵树里 `pages/Dashboard`、`layouts/MainLayout`、`frontend-mobile/pages`、`app.js` 同样不存在），不在本单 Files 内；建议另立「README 结构树同步」单（Round 1/2 已两次记录）。
- **`docs/spec/ui/ui.md` 的 3 处既存路径漂移**（`:2782` `frontend-mobile/src/pages/StaffOrderDetail.jsx`、`:2971` `frontend-pc/src/pages/System/RebateConfigPage.jsx`、`:2993` `frontend-pc/src/pages/System/PromoPlanManagePage.jsx`，实测 3 个路径均不存在）：与本单品牌死代码无关的既存文档债，不纳入本单 sweep（D11）；建议另立「ui.md 组件路径漂移同步」单。
- `docs/archive/reports/*.md`、`docs/en/pc_frontend_development_report.md`、`docs/en/frontend_api_investigation_report.md`（带日期历史调查报告）：不改。
- 移动端 / weapp 品牌化；IAM（beaconiam）登录页品牌化：跨仓/无实现，不在本单。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2956.sh r1` | `docs/evidence/2956/R1-dead-code.txt` | exit 0 且含 `GREEN_FILES_PRESENT=0`、`GREEN_REF_HITS=0`、`GREEN_BROKEN_IMPORT=0`、`RED_FILES_PRESENT=2`、`RED_REF_HITS_ATLEAST_2=1`、`RED_BROKEN_IMPORT=1` | PASS（7 行 token 全为期望值） | 删除后仍有引用/文件仍在；父提交红样不成立 → FAIL | dev |
| R2 | `bash scripts/verify-2956.sh r2` | `docs/evidence/2956/R2-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`DIST_INDEX=1` | PASS（2 行 token 全为期望值） | `npm run build` 非 0（悬空 import）；`DIST_INDEX=0` → FAIL | dev |
| R3 | `bash scripts/verify-2956.sh r3` | `docs/evidence/2956/R3-eslint.txt` | exit 0 且含 `NOUNDEF_ERRORS=0`，并记录 `ESLINT_ERRORS_TOTAL` | PASS（`NOUNDEF_ERRORS=0`） | `NOUNDEF_ERRORS>0` → FAIL | dev |
| R4 | `bash scripts/verify-2956.sh r4` | `docs/evidence/2956/R4-docs.txt` | exit 0 且 10 行 token 顺序为 `DOC_BRAND_CLAIM_HITS=0`、`DOC_BRAND_CODE_FENCE_HITS=0`、`DOC_COVERAGE_ROWS=16`、`DOC_COVERAGE_IMPL_ROWS=15`、`DOC_COVERAGE_UNIMPL_ROWS=1`、`DOC_COVERAGE_TOTAL_CONSISTENT=1`、`DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=1`、`DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=1`、`DOC_COVERAGE_TOTAL_CONSISTENT_RED=0`、`DOCS_EXIT=0` | PASS（10 行 token 全为期望值） | 品牌肯定式声明残留/围栏虚构实现残留/§五 或文档头 100% 不自洽/红样不成立 → FAIL | dev |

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
| R1 | static | 源码树零引用 + 父提交红样（`git show`/`git grep`）对照 |
| R2 | runtime | `npm run build` 真实退出码 + 产物锚点 |
| R3 | static | ESLint JSON 报告的 `no-undef` 计数 |
| R4 | static | 文档级 sweep（散文层 / 围栏层 / §五 自洽）+ 两个真实提交红样 |

### Workload

- Size: M
- Basis: 4 个非证据文件（2 个删除 + 1 个执行器 + 1 份核心文档）+ 4 条证据行；无 migration/API/DB/跨仓依赖；Rev 2 只改 r4 断言形态与 2 处文档点位，不新增文件
- Confidence: high（删除对象零引用零测试；sweep 判据已在 `442d9c5c0` / `697dfa979^` 实测验证绿=0、红=4/5 与红=0）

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

