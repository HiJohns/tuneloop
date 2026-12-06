## Work Summary — #3071 [Bug] 实名认证绿卡文字未分行（weapp/H5 同一 jsx）

### 修改内容

1. **B1 产品修复（`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` 第 313-317 行）**：`face_verified=true` 绿卡四行各补显式 `display:'block'`；身份证行（原 315）补 `marginTop: 4`，四行行距统一（`marginTop` 对 inline 元素垂直方向本就无效）。文案、颜色、字号、条件渲染（`realName` / `idCardNo` / `faceVerifiedAt`）逐字/逐条件保持，警告态三分支与第二证件区块未改动。
2. **B2 新增渲染用例** `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`：jsdom 真实 `render(` + `@testing-library`，覆盖四行块级契约、顺序与文案、合并串负例、修前形态自证伪、`face_verified=false` 不渲染绿卡；env.isMiniProgram 真/假双形态各跑一轮。
3. **B3 新增证据 runner** `scripts/verify-3071.sh`（`r1`–`r4`），source `scripts/verify-lib.sh`（#3046），重命令经 `heavy-run.sh --scope host`。
4. **B4 核心文档（Core Update）** `docs/spec/ui/ui.md` §2.6.2 新增「已认证卡片分行（#3071）」：四行逐行分列、每行 `display:'block'`、`marginTop` 对 inline 无效、文案与顺序固定、禁止连写、与 `docs/cases/id-photos.md` 分行条款同源、H5 与 weapp 共用同一 jsx。

**Commit**：fix `ce8c7be5` / evidence `91c36eff`
**Remote**：`remote: origin/issue-3071@91c36effa1eb; fix=ce8c7be5135f pushed=yes; evidence=91c36effa1eb pushed=yes`

### 验证层级

- 定向（本单执行）：`vitest run --config vitest.config.js scripts/page-smoke/identity-card-lines-3071.test.jsx`（3 用例）+ `frontend-mobile/scripts/page-smoke/second-doc-type-fallback-2435.test.jsx`（7 用例）+ `npm run build:weapp`（R2 证据来源）+ ESLint（EditProfile.jsx / 新用例：**0 error**，40 warning 均为存量 `i18n/no-hardcoded-ui-string`）。
- 全量：`go test ./...`、全量 `npm run smoke` 由 Gate-Board #2450 承担（`Gate Scope: local`，本单无 Go 改动）；本单不重跑全量套件（#2651 吞吐规则）。

### Pre-ready gate

`pre-ready-check.sh 3071 --summary-file docs/evidence/3071/work-summary.md --changed-files docs/evidence/3071/changed-files.txt --evidence-file docs/evidence/3071/evidence.json --report docs/evidence/3071/pre-ready-3071.json` → **RESULT: PASS**（P2 矩阵 4/4、P3 证据路径持久、P12 Evidence Contract 4/4、P13 fix 与 evidence 均在 `origin/issue-3071`、P14 provenance 一致、P19 claim-base 祖先、P20 无全量套件痕迹；P4 仅 WARN 未传 `--affected-cmd`，定向测试已由 R1/R4 实际执行）。报告：`docs/evidence/3071/pre-ready-3071.json`。

### 红绿实证

本用例 R1-1 缺陷版 FAIL → 修复版 PASS：

- 缺陷版（`git checkout -- frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` 还原四个无 `display` 的 `<Text>`）：
  `× R1-1 … → 第 1 行必须显式块级（display:'block'）: expected '' to be 'block'`，
  `Tests 1 failed | 2 passed`，`IDENTITY_CARD_LINES_WEAPP=0`、`IDENTITY_CARD_LINES_H5=0`。
- 修复版（恢复 `ce8c7be5`）：`Tests 3 passed`，`IDENTITY_CARD_LINES_WEAPP=4`、`IDENTITY_CARD_LINES_H5=4`。
- R2 探针在同一函数下对修前编译片段返回 0（`PRODUCT_OLD_FORM_ABSENT=1`），对修复后产物返回 4（`PRODUCT_LINES_BLOCK=4`）。

### Accepted Plan 对照（4 变更点 / 4 证据行，4/4）

| 计划项 | 状态 |
|---|---|
| B1 绿卡四行块级化 + 身份证行 `marginTop` | 完成 |
| B2 新增 `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`（双形态/顺序文案/两条负例） | 完成 |
| B3 新增 `scripts/verify-3071.sh`（r1–r4，verify-lib 收尾） | 完成 |
| B4 `docs/spec/ui/ui.md` 新增分行条款（Core Update） | 完成 |

### Evidence Contract 逐行

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（5 token 全为期望值，`RESULT: PASS`） | `docs/evidence/3071/R1-render-lines.txt` |
| R2 | PASS（4 token 全为期望值，`RESULT: PASS`） | `docs/evidence/3071/R2-weapp-artifact.txt` |
| R3 | PASS（3 token 全为期望值，`RESULT: PASS`） | `docs/evidence/3071/R3-docs.txt` |
| R4 | PASS（3 token 全为期望值，`RESULT: PASS`） | `docs/evidence/3071/R4-editprofile-regression.txt` |

对账：`bash scripts/contract-tokens.sh --plan docs/evidence/3071/plan.md --verify` → `VERIFY_HIT=15 VERIFY_MISS=0 VERIFY_MISMATCH=0`，逐行记录见 `docs/evidence/3071/evidence.json`（`dirty=false`，`plan_sha256=be541669…`）。

### G0 Golden Acceptance

| 矩阵行 | artifact | assertions（可重放） |
|---|---|---|
| R1 | `docs/evidence/3071/R1-render-lines.txt` | 绿卡 4 行按序 = `✅ 已认证` / `姓名：林维训` / `身份证：350`+11×`*`+`3619` / 以 `认证时间：` 开头；每行 `style.display === 'block'`；无叶子文本单元同时含「姓名：」与「身份证：」；修前形态判红；`face_verified=false` 无绿卡；`IDENTITY_VITEST_EXIT=0` |
| R2 | `docs/evidence/3071/R2-weapp-artifact.txt` | `frontend-mobile/dist-weapp/pages-weapp/profile/edit/index.js` 解码后四个内容锚点窗口均含 `display:"block"`（4/4）；修前编译片段 0/4；该页 wxml 原生 HTML 标签 0 |
| R3 | `docs/evidence/3071/R3-docs.txt` | `docs/spec/ui/ui.md` 条款 4/4 标记（含「禁止」与连写反例）；`docs/cases/id-photos.md` 分行条款 2/2 |
| R4 | `docs/evidence/3071/R4-editprofile-regression.txt` | 既有 2435 用例 7/7 通过；`git diff --name-only <merge-base>..HEAD` 不含该用例文件 |

### 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 绿卡四行块级契约 + 顺序/文案 + 合并串负例 + 修前形态自证伪（jsdom 真实 render(） | PASS | `docs/evidence/3071/R1-render-lines.txt` |
| R2 weapp 构建产物探针：四个锚点窗口均含 display:"block"、旧形态 0/4 自证伪、原生 HTML 标签 0 | PASS | `docs/evidence/3071/R2-weapp-artifact.txt` |
| R3 规格口径：§2.6.2 新增分行条款；既有 cases 分行条款未被削弱 | PASS | `docs/evidence/3071/R3-docs.txt` |
| R4 既有同页渲染用例回归（文件未被本单改动） | PASS | `docs/evidence/3071/R4-editprofile-regression.txt` |

### Dependency Order / 验收规则

- `### Dependencies`：none（无前置层，无跨仓依赖）。
- 本单**未修改任何验收工具/规则**：`scripts/contract-tokens.sh`、`scripts/verify-lib.sh`、`scripts/tests/*`、`frontend-mobile/scripts/page-smoke/second-doc-type-fallback-2435.test.jsx` 均未改动（R4 的 `git diff` 比对可证）。
- 语义翻转：修前「四行均无 `display`（inline 拼接）」→ 修后「四行块级」；旧形态仅作为 R1/R2 负例自证伪（Decision Lock D10），无与新语义冲突的遗留断言（基线 grep `✅ 已认证` 于 `frontend-mobile/scripts/page-smoke` = 0 命中）。

### 证据真实性 / 持久化

- 四份产物均为 fix commit `ce8c7be5` 后、干净树（`dirty=false`）上重新构建/运行生成，首行 provenance 带 build=1.0.ce8c7be5135f；项目 tmp/ 目录仅作原始日志，关键 token 已内联在本 Summary 与产物中。
- 不同矩阵行不复用同一证据：R1 行为级 `render(`、R2 构建产物探针、R3 文档口径、R4 既有用例回归（Decision Lock D8 的 UI static exemption 仅适用于 R2/R3 的产物/文档断言）。
- 真机像素观感不在本单证据面（Decision Lock D9）：并入在跑的 weapp 真机核心测试计划 #3050。

### 人工 / 部署侧

- 无。本单不涉及部署、环境开关或生产侧操作；`make release` / `weapp-upload-*` 未执行（非本单范围）。

*Model: DeepSeek V4.1 Flash 1017*
