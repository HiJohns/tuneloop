## Work Summary — #2956 PC 品牌化死代码删除 + 规格口径对齐（Rev 2：R4 文档级 sweep）

### 修改内容

| 层 | 改动 | 文件 |
|---|---|---|
| 死代码删除 | `git rm` `BrandProvider`（从未挂载）与 `pages/Login`（未路由 + 导入路径失效 「../components/BrandProvider」） | frontend-pc/src/components/BrandProvider/index.tsx（已删除）、frontend-pc/src/pages/Login/index.tsx（已删除） |
| 文档（Round 0/1 已落地，本次保持） | §1.1 / §3.2 / §6.1 保持「后端契约已就绪 / PC 渲染层未接入 / 登录由 IAM OAuth 托管」的真实口径 | `docs/spec/ui/ui.md` |
| 文档（Rev 2 新增点位） | §五 合计行：`**总体覆盖率: 100%**` → `已实现 15/16 项（16 行表体）；未实现 1 项：白标化（…#2956）`（不含 `100%`） | docs/spec/ui/ui.md 的 §五 合计行（`:3757`） |
| 文档（Rev 2 新增点位） | 文档头：`> 覆盖度: 100% features.md` → `> 覆盖度: 15/16 项（features.md）；未实现 1 项：白标化（…#2956）` | docs/spec/ui/ui.md 的文档头（`:5`） |
| 证据执行器 | r4 由「逐小节枚举 4 token」改为**文档级 sweep**，固定输出 10 token（散文层 / 代码围栏层 / §五 自洽 / 两个真实红样 / `DOCS_EXIT`），命中行号只写 stderr | `scripts/verify-2956.sh` |

- fix commit: 9935d5d2eba313c80a4bd18b7a3529069542b391（首提交 697dfa979a7e52cca763350cec593f5752def4b2 = 删除死代码；上一轮返工 5676c120a）
- evidence commit: 见下方 Remote 行

### 验证层级

- 本单为独立 Issue（`Gate Scope: local` + `Gate-Board: #2450`，看板 OPEN 且 `type:batch`）：
  - R1 死代码零引用 + 父提交红样（`git show`/`git grep`）静态断言；
  - R2 `cd frontend-pc && npm run build`（Vite，经 heavy-run host 锁）exit 0 且 `frontend-pc/dist/index.html` 存在；
  - R3 `npx eslint "src/**/*.{js,jsx}" --format json` → `no-undef` = 0（`ESLINT_ERRORS_TOTAL` 仅记录，D6）；
  - R4 文档 sweep（python3 扫描工作树 + 两个提交快照）。
- 全量后端 `go test ./...` / 移动端构建不在本单：计划 `Gate Scope: local` 绑定批次看板 #2450（已复核 OPEN + `type:batch`），由批次波次承担。
- 无 UI 渲染面变更（纯删除 + 文档 + 证据脚本），无真机项。

### Remote

- remote: origin/issue-2956@da257c405149aee883f0cf02a1196095e44e0013; fix=9935d5d2eba313c80a4bd18b7a3529069542b391 pushed=yes; evidence=c4f8f2537 (bundle) + da257c405 (gate report) pushed=yes

### 红绿实证

- R1：绿 = HEAD 两文件不存在（`GREEN_FILES_PRESENT=0`）、`frontend-pc/src` 内 `BrandProvider`/`pages/Login` 引用 0 行（`GREEN_REF_HITS=0`）、断链目标目录不存在（`GREEN_BROKEN_IMPORT=0`）；红 = `697dfa979^`（删除前基线）两文件存在（`RED_FILES_PRESENT=2`）、引用 4 行（`RED_REF_HITS=4`，`RED_REF_HITS_ATLEAST_2=1`）、消费页断链（`RED_BROKEN_IMPORT=1`）——证明「0 命中」不是空转。
- R4（Rev 2 核心）：绿 = 散文层品牌肯定式声明 **0** 行、代码围栏层品牌实现 **0** 行、§五 表体 16 / 100% 行 15 / 未实现 1、合计与文档头 15/16 自洽（`DOC_COVERAGE_TOTAL_CONSISTENT=1`）；红样 1 = `697dfa979^` 散文层命中 **4** 行（`:12`/`:1814`/`:3600`/`:3809`，与计划实测一致）、围栏层命中 **16** 行（stderr 行号），两项 `_RED_ATLEAST_1=1`；红样 2 = `442d9c5c0`（Round 2 被拒 HEAD）合计仍 100% 而表体有 1 行未实现 → `DOC_COVERAGE_TOTAL_CONSISTENT_RED=0`。
- 负例可判红：删除后仍有引用/文件仍在、红样不成立、构建非 0、`no-undef>0`、散文层或围栏层残留品牌实现、§五/文档头与表体不自洽 → 对应 token 偏离期望即 FAIL。

### 契约三向核对

| 维度 | Plan（Rev 2 矩阵 / 合同 / Core Update） | 文档（`docs/spec/ui/ui.md`） | 实现（证据脚本） |
|---|---|---|---|
| 删代码范围 | 两个死文件（唯一清单） | 文档不再声称其实现 | `git rm` 两文件；R1 三重断言（文件/引用/断链） |
| 文档口径 | §1.1/§3.2/§6.1 保持真实态 + §五 合计 + 文档头 | 全部落地（合计与文档头写 15/16、不含 100%） | R4 sweep 三个不变式覆盖全部点位 |
| 断言形态 | D8：文档级 sweep，10 token 固定顺序 | — | `scripts/verify-2956.sh` r4 输出 10 token，红样 ref 可 env 覆盖但不缺省跳过 |
| 红样 | D9：红 1=`697dfa979^`、红 2=`442d9c5c0` | — | 脚本默认值逐字一致，`git show` 取快照 |
| 范围排除 | D4/D5/D11 + Out of Scope（历史报告、后端端点、既存路径漂移） | 未改动这些区域 | R4 sweep 不涉路径存在性（D11），未改后端 |

### Accepted Plan 对照（Rev 2 全部完成）

| 计划项 | 状态 |
|---|---|
| §3.1 删除死代码（保持） | 完成 |
| §3.2 文档 §1.1/§3.2/§6.1 保持 + §五 合计 + 文档头 | 完成 |
| §3.3 r4 改 10 token sweep（删除旧 4 token 及其红样） | 完成 |
| §3.4 重跑 r1–r4、更新 evidence.json R4 行、刷新 plan.md | 完成 |
| Decision Lock D1–D11 | 全部遵守 |

### Verification Matrix（4/4）

- R1 死代码删除（零引用 + 断链消失；父提交红样证明断言不自证真） → PASS → `docs/evidence/2956/R1-dead-code.txt`
- R2 PC 生产构建 exit 0 → PASS → `docs/evidence/2956/R2-build.txt`
- R3 ESLint no-undef 零错误 → PASS → `docs/evidence/2956/R3-eslint.txt`
- R4 规格口径（文档级 sweep：散文层 + 围栏层 + §五自洽 + 两个真实红样） → PASS → `docs/evidence/2956/R4-docs.txt`

### Evidence Contract

- R1 → PASS → `docs/evidence/2956/R1-dead-code.txt`
- R2 → PASS → `docs/evidence/2956/R2-build.txt`
- R3 → PASS → `docs/evidence/2956/R3-eslint.txt`
- R4 → PASS → `docs/evidence/2956/R4-docs.txt`
- evidence bundle: `docs/evidence/2956/evidence.json`（schema v1，dirty=false，commit=9935d5d2e…，plan_sha256=e9a0b26146ebb3a0897c9bc2d3b79252b1b30b6c70a40dcd21971ead4931a014，与 Accepted Plan Rev 2 的 Evidence Contract 逐字一致）

### G0 Golden Acceptance

| 行 | artifact | assertions（关键） |
|---|---|---|
| R1 | `docs/evidence/2956/R1-dead-code.txt` | 7 行 token：GREEN_FILES_PRESENT=0、GREEN_REF_HITS=0、GREEN_BROKEN_IMPORT=0、RED_FILES_PRESENT=2、RED_REF_HITS=4、RED_REF_HITS_ATLEAST_2=1、RED_BROKEN_IMPORT=1 |
| R2 | `docs/evidence/2956/R2-build.txt` | BUILD_EXIT=0、DIST_INDEX=1 |
| R3 | `docs/evidence/2956/R3-eslint.txt` | NOUNDEF_ERRORS=0、ESLINT_ERRORS_TOTAL=0 |
| R4 | `docs/evidence/2956/R4-docs.txt` | 10 行 token（顺序固定）：DOC_BRAND_CLAIM_HITS=0、DOC_BRAND_CODE_FENCE_HITS=0、DOC_COVERAGE_ROWS=16、DOC_COVERAGE_IMPL_ROWS=15、DOC_COVERAGE_UNIMPL_ROWS=1、DOC_COVERAGE_TOTAL_CONSISTENT=1、DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=1、DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=1、DOC_COVERAGE_TOTAL_CONSISTENT_RED=0、DOCS_EXIT=0 |

### Dependency Order / 验收规则

- `## Dependencies` = 无。本单未修改任何验收工具/规则（pre-ready-check、sessionaudit、scanner、golden checklist 均未改）；`scripts/verify-2956.sh` 是本单自己的产物执行器，按 Rev 2 计划 §3.3 重写 r4（计划批准的行为）。
- 无延期项；Out of Scope 已显式列出（历史报告、后端端点、README 结构树、ui.md 3 处既存路径漂移）。

### 人工/部署侧

- 部署侧（不阻塞本单 ready）：预生产 PC（preweb）确认登录仍走 IAM OAuth、后台页面无 `--brand-primary` 依赖报错；执行与回评归部署侧（Owner/ops）。

### Pre-ready gate

- 报告：docs/evidence/2956/pre-ready-2956.json
- `RESULT: PASS`（P1/P2/P3/P5/P6/P11/P12/P13/P14/P17/P18/P19/P20 全 PASS；P4 为 WARN（本单无单测面，运行时门禁由 R2 `npm run build` 承担）；P7/P8/P9/P10/P15/P16 为 N/A。P5 = `covered by gate wave board #2450 (local scope)`）

*Model: DeepSeek V4.1 Flash 1017*
