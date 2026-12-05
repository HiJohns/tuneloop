## Accepted Plan (Rev 1)

Issue: #3111 — [Follow-up] R5「5 个变更文件的 ESLint」实际只覆盖 4 个

Checks-Index: v1

> 来源：#3108 验收缺口（`docs/evidence/3108/R5-eslint.txt` 中 `src/utils/checkoutSelection.mjs` 没有任何 lint 结果行）。
> [Core Update Required]：`AGENTS.md` 的强制验证表把 ESLint 命令写成 `src/**/*.{js,jsx}`，与配置扩面后的口径不一致，需同单同步（见 `## Core Update`）。

## 背景与缺口（本轮实测，可复现）

1. `frontend-mobile/eslint.config.mjs:73` 的 `files: ["**/*.{js,jsx}"]` 不含 `mjs`。`frontend-mobile` 下受版本管理的 `.mjs` 共 **37** 个（4 个根配置 `eslint.config.mjs` / `postcss.config.mjs` / `tailwind.config.mjs` / `vite.config.mjs`，`src/**` 29，`scripts/page-smoke` 1，`tests/` 3），全部不在任何规则的适用范围。
2. flat config 下「未被 `files` 匹配」**不等于**「报 ignored」：ESLint 仍把该文件当输入、以 0 条规则“lint”，产物里 0 条消息、exit 0，`--format json` 里也照样有这条记录（`msgs=0`）。
   实测：`eslint --format json src/utils/checkoutSelection.mjs` → 1 条记录、`messages` 长度 0。
   **推论：单看「产物里出现了文件路径」不能证明规则生效**，必须用「金丝雀未定义标识符是否被抓到」作为判定。
   实测对照：`printf 'const a = totallyUndefinedIdent;\n' | eslint --stdin --stdin-filename src/utils/probe.mjs` → exit 0、无输出；同一内容换成 `--stdin-filename src/utils/probe.jsx` → `no-undef` 1 条、exit 1。
3. `scripts/verify-3108.sh` 的 `LINT_FILE=` 是**无条件 `printf`**：无论 ESLint 是否真的按规则跑了该文件，产物都会打印 5 行路径 → #3108 计划中「只 lint 部分文件 → 产物缺少文件路径行」这条负例**不可能变红**。
4. 扩面会暴露既有缺陷：把 `mjs` 加入 `files` 后 `eslint .`（= `npm run lint`）由 exit 0 变成 exit 1，唯一 error 文件是 `frontend-mobile/postcss.config.mjs`（4 条 `no-useless-escape`，第 15 行 `/\\([\[\]\(\)\.])/g`）。不修它，扩面会直接把全仓 lint 门禁打红。

## 变更点（实现步骤）

### 1. `.mjs` 进入 ESLint 规则集

`frontend-mobile/eslint.config.mjs:73`：

```
-    files: ["**/*.{js,jsx}"],
+    files: ["**/*.{js,jsx,mjs}"],
```

- **不修改** `ignores`：本轮实测 `tests/**/*.test.mjs` 全部显式 `import test from 'node:test'` / `import assert from 'node:assert/strict'`，加入 `files` 后 lint 干净（`eslint .` 只在 `postcss.config.mjs` 报错），无需新增 `**/*.test.mjs` ignore；`.test.js` / `.test.jsx` 的既有 ignore 约定不动（Decision Lock D1）。
- 验证：R1（金丝雀红灯/绿灯 + 全包 `eslint .` 0 error + 37 个 `.mjs` 在规则集内）。

### 2. 修 `postcss.config.mjs` 的 4 条 `no-useless-escape`

`frontend-mobile/postcss.config.mjs:15`：

```
-    rule.selector = rule.selector.replace(/\\([\[\]\(\)\.])/g, '$1')
+    rule.selector = rule.selector.replace(/\\([[\]().])/g, '$1')
```

- 语义：字符类内部只有 `\]` 需要转义（不转义会提前闭合字符类）；`\[` `\(` `\)` `\.` 在字符类内与未转义字面量完全等价。两条正则都把「反斜杠 + `[`/`]`/`(`/`)`/`.`」解成该字符本身。
- 不改 `wxsCompat` 的其他行为（`\!` 剥离、含 `[` 的整条规则删除、`decl.important` 复位）。
- 验证：R2（该文件 0 error；修前同文件 4 error 作为红灯对照；20 条 selector 语料的 old/new 输出逐条相等；突变模式能被检出）。

### 3. `scripts/verify-3108.sh` 的 r5：把「无条件打印」换成「按实际 lint 结果断言」

改 `r5)` 分支（约 409–471 行）：

1. 保留声明的期望清单，但**改名标明语义**：`printf 'LINT_EXPECTED=%s\n' "${LINT_FILES[@]}"`（不再叫 `LINT_FILE`，避免与「实际结果」混淆）。
2. 同一批 `LINT_FILES` 追加一次 `eslint --format json`（`$WORK/eslint.json`），用 JSON 的条目集合推导**实际覆盖**：
   - `printf 'LINT_COVERED=%s\n'` 逐个打印实际出现在 JSON 结果中的文件（路径按 `/src/...`、`/scripts/...` 后缀归一）。
   - `verify_lib_emit LINT_FILES_EXPECTED=<n>` / `LINT_FILES_COVERED=<n>` / `LINT_FILES_MISSING=<n>`（`MISSING = EXPECTED - COVERED`）。
3. 新增覆盖金丝雀（这是「规则是否真的对该扩展名生效」的唯一可判定信号）：

   ```
   printf 'export const __canary3108 = __canary3108UndefinedIdent;\n' |
     eslint --stdin --stdin-filename src/utils/canary-3108.mjs --format json
   ```

   统计 `ruleId == "no-undef"` 的条数 → `verify_lib_emit MJS_CANARY_NO_UNDEF=<0|1>`。
4. 硬判定（放在 `verify_lib_finish` 之前）：`LINT_FILES_MISSING != 0` 或 `MJS_CANARY_NO_UNDEF != 1` 时打印 `COVERAGE_ASSERT: FAIL`，调用 `verify_lib_result FAIL` 并 `exit 1`；否则打印 `COVERAGE_ASSERT: PASS`。
5. **保留**既有合同 token `ESLINT_EXIT`、`LINT_NO_UNDEF`（#3108 合同冻结，取值口径不变）。
6. 在脚本头部注释里把「负例」改成可执行的表述：删掉任一文件的覆盖行 / 把 `mjs` 从 `files` 移除，都必须让 `COVERAGE_ASSERT: FAIL`。

- 验证：R3（重生 `docs/evidence/3108/R5-eslint.txt`，`EXPECTED=COVERED=5`、`MISSING=0`、金丝雀=1；并做一次「删掉一条结果 → 缺失=1」的模拟证明可变红）。

### 4. 新增 `scripts/verify-3111.sh`

- 必须 `source scripts/verify-lib.sh`（`scripts/tests/test_verify_runners_use_lib.sh` 会把未 source 的新 runner 判红）、首行 `verify_lib_provenance 3111`、末行 `verify_lib_finish 3111`；不得进入 `scripts/tests/verify-runners-allowlist.txt`。
- 模式：`r1` / `r2` / `r3` / `r4`，各自写自己的产物；重命令（eslint）经 `heavy-run.sh`（host 锁只覆盖单条命令），Node 22 通过 `~/.nvm/versions/node/v22.*/bin` 注入（与 `verify-3108.sh` 一致）。
- `r1`：`docs/evidence/3111/R1-eslint-mjs.txt`
  - `CONFIG_FILES_INCLUDE_MJS`：解析 `frontend-mobile/eslint.config.mjs` 的 `files` 行含 `mjs`。
  - `MJS_CANARY_NO_UNDEF`：修后配置下 `.mjs` 金丝雀 `no-undef` 条数（必须 1）。
  - `MJS_BLINDSPOT_NO_UNDEF`：把当前配置复制一份、`sed` 去掉 `mjs` 后跑同一金丝雀（必须 0，证明断言能区分盲区）。
  - `JSX_CANARY_NO_UNDEF`：`.jsx` 金丝雀（必须 1，证明探针本身有效）。
  - `PKG_LINT_EXIT` / `PKG_LINT_ERRORS`：`eslint .`（= `npm run lint` 的等价命令）exit 与 `severity==2` 总条数。
  - `PKG_LINT_MJS_FILES`：`eslint .` 结果中出现、且以 `.mjs` 结尾的文件数（必须 37）。
- `r2`：`docs/evidence/3111/R2-postcss-regex.txt`
  - `POSTCSS_LINT_ERRORS`：修后 `eslint postcss.config.mjs` 的 error 数（0）。
  - `POSTCSS_PREFIX_LINT_ERRORS`：修前内容经 `--stdin` lint 的 error 数（4，红灯对照，证明检测器有效）。修前版本用**自洽的 ref 解析**取，避免依赖 `origin/develop` 是否已合并：
    `BASE_REF="$(git rev-parse "$(git log --format=%H -1 -- frontend-mobile/postcss.config.mjs)^")"`，再 `git show "$BASE_REF:frontend-mobile/postcss.config.mjs"`。
  - `POSTCSS_REGEX_CORPUS` / `POSTCSS_REGEX_MISMATCH`：从旧/新源码各抓两条 `replace(/.../g, ...)`，对 20 条 selector 语料（含 `.\!w-full`、`.w-1\/2`、`.p-\[3px\]`、`.bg-\[\#FDFBF7\]`、`.a\[b\]\(c\)\.d\!` 等）逐步应用后逐条比较，输出不一致条数（0）。
  - `POSTCSS_REGEX_DETECTOR_MISMATCH`：把新模式的 `\]` 转义去掉当突变体，同一语料的不一致条数（非 0，证明等价检查能失败）。
- `r3`：`docs/evidence/3111/R3-verify3108-coverage.txt`
  - 先执行 `bash scripts/verify-3108.sh r5 > docs/evidence/3108/R5-eslint.txt`（重生 #3108 的 R5 产物），取其 exit 与产物中的 `LINT_FILES_EXPECTED` / `LINT_FILES_COVERED` / `LINT_FILES_MISSING` / `MJS_CANARY_NO_UNDEF` / `LINT_NO_UNDEF`，以 `V3108_` 前缀重新 emit（`V3108_R5_EXIT` 等）。
  - `COVERAGE_DROP_DETECTED`：对同一批文件的 `--format json` 结果 `jq 'del(.[0])'` 后用同一判定逻辑求缺失数，>0 即 `1`（证明「少一个文件」在修后会被判红）。
- `r4`：`docs/evidence/3111/R4-docs.txt`
  - `AGENTS_LINT_CMD_MJS`：`AGENTS.md` 强制验证表出现 `npx eslint "src/**/*.{js,jsx,mjs}"`。
  - `AGENTS_STALE_JSJSX_ONLY`：`AGENTS.md` 里残留「只含 js,jsx」的 ESLint 命令条数（0）。

**产物落盘约定（r1–r4 统一）**：每个模式自己 tee 到对应 `docs/evidence/3111/...txt`（首行 `verify_lib_provenance`、末行 `verify_lib_finish` 的 `RESULT:` 行必须落进同一文件），不依赖调用方手工重定向；执行证据前先 `bash scripts/plan-source.sh --issue 3111 --fresh` 落 `docs/evidence/3111/plan.md`（`verify_lib_finish` 对账需要它）。临时配置副本（金丝雀盲区对照）只能建在 `frontend-mobile/` 内并用 `trap` 删除，金丝雀本身一律用 `--stdin`，禁止在工作树里留下新的 `.mjs` 文件（否则 `PKG_LINT_MJS_FILES` 会漂）。

### 5. `AGENTS.md` 验证表口径同步（Core Update）

- `AGENTS.md:2081`（强制验证表 JS/JSX 行）命令列：`npx eslint "src/**/*.{js,jsx}"` → `npx eslint "src/**/*.{js,jsx,mjs}"`。
- `AGENTS.md:2096`（验证原则第一条）：`**JS 修改**` → `**JS/MJS 修改**（含 `frontend-mobile/src/**/*.mjs`，配置见 `frontend-mobile/eslint.config.mjs` 的 `files`）`，`no-undef` 仍为 0 的判定不变。
- 只改「命令覆盖范围」，**不放宽**任何规则（`no-undef` 仍为 error 且必须 0）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `AGENTS.md:2081` | 强制验证表命令 `npx eslint "src/**/*.{js,jsx}"` | 改为 `npx eslint "src/**/*.{js,jsx,mjs}"` | 配置扩面后文档口径必须与真实门禁一致，否则实现者按文档跑的命令仍漏掉 `.mjs`（正是本单缺陷） |
| `AGENTS.md:2096` | 「**JS 修改**：必须针对修改涉及的文件执行 ESLint…」 | 标题改为「**JS/MJS 修改**」，补一句 `.mjs` 由 `frontend-mobile/eslint.config.mjs` 的 `files` 覆盖 | 同上；判定（`no-undef` 必须 0）不变 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|------|------|----------|
| lint 规则集 | `frontend-mobile/eslint.config.mjs`（flat config，`files` 第 73 行） | `grep -n 'files:'` 唯一命中第 73 行 |
| lint 入口 | `frontend-mobile/package.json` 的 `lint: eslint .` | `eslint .` 当前 exit 0、0 个 error 文件 |
| ESLint 版本 | `frontend-mobile/node_modules/.bin/eslint --version` | `v8.57.1`（flat config 生效：i18n 自定义规则可触发） |
| Node | `~/.nvm/versions/node/v22.22.3/bin/node` | `v22.22.3`（Taro v4 要求 v22） |
| `.mjs` 清单 | `git ls-files 'frontend-mobile/*.mjs' 'frontend-mobile/**/*.mjs'` | 37 个 |
| 红灯对照 | 修前 `postcss.config.mjs:15` | `eslint` 报 4 条 `no-useless-escape`（列 48/52/54/56） |

**差异核对与损坏输入拒绝**

- 修前/修后对同一金丝雀（`.mjs` 未定义标识符）的输出必须不同（0 → 1）；若修后仍为 0，则该行判红，不以「产物里有路径行」放过。
- `--format json` 出现某文件但 `messages` 为空，**不能**当作「规则已生效」；判定只看金丝雀 `no-undef` 条数与 `.mjs` 文件是否真的被规则命中。
- 若 `eslint .` 出现非 `postcss.config.mjs` 的 error 文件（扩面暴露的新缺陷），先按 `escalation_router.sh --cause plan_gap` 回 Architect 补计划，**不得**用 ignore/关闭规则掩盖。

**Tool preflight（盲区）**

- 盲区 1：flat config 的 `files` 匹配是「静默的」——不匹配不报错，因此静态读配置（grep）只能证明「配置写了 mjs」，不能证明「ESLint 真的对它跑规则」；用金丝雀补齐。
- 盲区 2：`--stdin --stdin-filename <path>` 是唯一不改工作树即可对「指定路径 + 指定内容」跑规则的方法；它同时证明「该扩展名被规则覆盖」与「未定义标识符会被抓」。
- 盲区 3：`wxsCompat` 的正则等价性无法用 lint 证明，只能用「同一语料 old/new 输出逐条相等」+「突变体能被检出」双向夹逼。
- 盲区 4：`.ts/.tsx`（`frontend-mobile` 内 108 个 `.tsx` / 84 个 `.ts`）仍不在 lint 范围内（需要 `@typescript-eslint/parser` 与独立基线），本单不扩（Out of Scope）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `.mjs` 进入 ESLint 规则集 | `frontend-mobile/eslint.config.mjs`、`frontend-mobile/postcss.config.mjs` | `bash scripts/verify-3111.sh r1` | 修后干净工作树 + Node 22 + 已安装 `frontend-mobile/node_modules` | H5 + weapp 共用源码 | `.mjs` 金丝雀 `no-undef`=1，盲区配置=0，`.jsx` 金丝雀=1；全包 `eslint .` exit 0 且 error=0；结果集中 `.mjs` 文件=37 | R1（`docs/evidence/3111/R1-eslint-mjs.txt`） |
| R2 `postcss.config.mjs` 无谓转义修复语义等价 | `frontend-mobile/postcss.config.mjs` | `bash scripts/verify-3111.sh r2` | 修后 | weapp 构建的 postcss `wxsCompat` 插件 | 该文件 error=0（修前同文件=4，红灯对照）；20 条 selector 语料 old/new 输出不一致=0；突变体不一致>0 | R2（`docs/evidence/3111/R2-postcss-regex.txt`） |
| R3 `verify-3108.sh` 的覆盖断言可判红 | `scripts/verify-3108.sh` | `bash scripts/verify-3111.sh r3` | 修后（含重生 `docs/evidence/3108/R5-eslint.txt`） | 证据 runner（CI/审计侧） | `LINT_FILES_EXPECTED=5`、`LINT_FILES_COVERED=5`、`LINT_FILES_MISSING=0`、`MJS_CANARY_NO_UNDEF=1`、`LINT_NO_UNDEF=0`；删掉一条结果后缺失数=1 | R3（`docs/evidence/3111/R3-verify3108-coverage.txt`） |
| R4 强制验证表口径同步 | `AGENTS.md` | `bash scripts/verify-3111.sh r4` | 修后 | 项目文档 | 验证表 ESLint 命令含 `mjs`=1；残留「只含 js,jsx」命令=0 | R4（`docs/evidence/3111/R4-docs.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 金丝雀内容 `export const __c = <未定义标识符>;`，文件名 `src/utils/canary-3111.mjs` / `.jsx`；另加「去掉 mjs 的配置副本」 | `frontend-mobile/node_modules/.bin/eslint`（`files` 来自 `eslint.config.mjs`）+ `eslint .` | `docs/evidence/3111/R1-eslint-mjs.txt`（文本，逐行 token） |
| R2 | 修前 `postcss.config.mjs:15`（`git show <base>:...`）+ 20 条 Tailwind 转义 selector 语料 | `eslint --stdin --stdin-filename postcss.config.mjs` + 等价性比较脚本 | `docs/evidence/3111/R2-postcss-regex.txt` |
| R3 | #3108 的 5 个变更文件；同一批文件的 `--format json` 结果再 `jq 'del(.[0])'` | `bash scripts/verify-3108.sh r5` | `docs/evidence/3111/R3-verify3108-coverage.txt` + `docs/evidence/3108/R5-eslint.txt` |
| R4 | `AGENTS.md` 第 2081 / 2096 行 | `grep -n` 强制验证表 | `docs/evidence/3111/R4-docs.txt` |

### Assertions

- headers: 每个产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- row count: R1 = 7 个合同 token；R2 = 5；R3 = 7；R4 = 2（逐行 `NAME=VALUE`，值取合同「期望值」列）。
- ID set: `CONFIG_FILES_INCLUDE_MJS`、`MJS_CANARY_NO_UNDEF`、`MJS_BLINDSPOT_NO_UNDEF`、`JSX_CANARY_NO_UNDEF`、`PKG_LINT_EXIT`、`PKG_LINT_ERRORS`、`PKG_LINT_MJS_FILES`、`POSTCSS_LINT_ERRORS`、`POSTCSS_PREFIX_LINT_ERRORS`、`POSTCSS_REGEX_CORPUS`、`POSTCSS_REGEX_MISMATCH`、`POSTCSS_REGEX_DETECTOR_MISMATCH`、`V3108_R5_EXIT`、`V3108_LINT_FILES_EXPECTED`、`V3108_LINT_FILES_COVERED`、`V3108_LINT_FILES_MISSING`、`V3108_MJS_CANARY_NO_UNDEF`、`V3108_LINT_NO_UNDEF`、`COVERAGE_DROP_DETECTED`、`AGENTS_LINT_CMD_MJS`、`AGENTS_STALE_JSJSX_ONLY`。
- language: 产物内除既有中文规则描述外不新增中文断言文本；token 名全大写英文。
- derived values: `LINT_FILES_MISSING = EXPECTED - COVERED`；`PKG_LINT_ERRORS = sum(severity==2)`；`POSTCSS_REGEX_MISMATCH` 逐条比较结果。
- provenance: `# commit=` 必须是本单 fix commit（`FIX_REF` 默认取 `fix(issue-3111)` 提交），且 `dirty=false`。
- negative（必须出现的「不该发生」证据）：
  - `MJS_BLINDSPOT_NO_UNDEF=0`（配置去掉 `mjs` 后金丝雀抓不到）——证明 `MJS_CANARY_NO_UNDEF=1` 不是恒真。
  - `POSTCSS_PREFIX_LINT_ERRORS=4`——证明 `POSTCSS_LINT_ERRORS=0` 不是恒真。
  - `POSTCSS_REGEX_DETECTOR_MISMATCH>0` 与 `COVERAGE_DROP_DETECTED=1`——证明等价性/覆盖判定能判红。
  - `AGENTS_STALE_JSJSX_ONLY=0`——回归「不得残留旧命令口径」。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3111.sh r1` | `docs/evidence/3111/R1-eslint-mjs.txt` | exit 0 + token 值相等（`verify_lib_finish` 对账） | `CONFIG_FILES_INCLUDE_MJS=1`、`MJS_CANARY_NO_UNDEF=1`、`MJS_BLINDSPOT_NO_UNDEF=0`、`JSX_CANARY_NO_UNDEF=1`、`PKG_LINT_EXIT=0`、`PKG_LINT_ERRORS=0`、`PKG_LINT_MJS_FILES=37` | 把 `mjs` 从 `files` 移除 → `MJS_CANARY_NO_UNDEF=0` 且 `PKG_LINT_MJS_FILES=0` → 本行 FAIL | dev |
| R2 | `bash scripts/verify-3111.sh r2` | `docs/evidence/3111/R2-postcss-regex.txt` | exit 0 + token 值相等 | `POSTCSS_LINT_ERRORS=0`、`POSTCSS_PREFIX_LINT_ERRORS=4`、`POSTCSS_REGEX_CORPUS=20`、`POSTCSS_REGEX_MISMATCH=0`、`POSTCSS_REGEX_DETECTOR_MISMATCH=10` | 去掉新模式里的 `\]` 转义（突变体）→ 语料不一致条数非 0 → 等价性判定必须判红 | dev |
| R3 | `bash scripts/verify-3111.sh r3` | `docs/evidence/3111/R3-verify3108-coverage.txt` | exit 0 + token 值相等 | `V3108_R5_EXIT=0`、`V3108_LINT_FILES_EXPECTED=5`、`V3108_LINT_FILES_COVERED=5`、`V3108_LINT_FILES_MISSING=0`、`V3108_MJS_CANARY_NO_UNDEF=1`、`V3108_LINT_NO_UNDEF=0`、`COVERAGE_DROP_DETECTED=1` | 对结果集 `jq 'del(.[0])'` 后缺失数必须为 1（`COVERAGE_DROP_DETECTED=1`）；若缺失数仍为 0 说明断言恒真 → 本行 FAIL | dev |
| R4 | `bash scripts/verify-3111.sh r4` | `docs/evidence/3111/R4-docs.txt` | exit 0 + token 值相等 | `AGENTS_LINT_CMD_MJS=1`、`AGENTS_STALE_JSJSX_ONLY=0` | 命令列回退为 `{js,jsx}` → `AGENTS_LINT_CMD_MJS=0` 且 `AGENTS_STALE_JSJSX_ONLY=1` → 本行 FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | ESLint 静态断言（配置覆盖 + 金丝雀），无 UI 行为 |
| R2 | static | 正则等价性静态断言 + lint 计数，无 UI 行为 |
| R3 | static | 证据 runner 自检（token + 覆盖计数），无 UI 行为 |
| R4 | static | 文档命令口径 grep 断言，无 UI 行为 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 `.test.mjs` 不加入 `ignores` | Architect | 本轮实测 15 个 `*.test.mjs` 均显式 `import test from 'node:test'`，扩面后 lint 干净；`.test.js`/`.test.jsx` 的既有 ignore 约定不动 | 已锁定（无需 Owner）；若执行期发现某个 `*.test.mjs` 出现 `no-undef`，先按 plan_gap 回 Architect，不得直接加 ignore |
| D2 `postcss.config.mjs` 转义修复纳入本单 | Architect | 不修则扩面后 `npm run lint` 直接红（4 条 `no-useless-escape`），属扩面的必要条件而非范围蔓延；等价性由 R2 语料夹逼 | 已锁定 |
| D3 `AGENTS.md` 命令口径同步 | Architect | 只扩「命令覆盖范围」，不放宽判定（`no-undef` 仍必须 0）；且该文档条目正是本单缺陷的上游口径 | 已锁定 |
| D4 行级证据形态 | Architect | R1–R4 均为 `static`（ESLint/正则/文档断言），无 UI 控件改动 | Owner 豁免 / UI static exemption：本单不触碰页面、控件或渲染路径，故不适用 `render(` 形状要求 |
| D5 selector 扫描器告警登记 | Architect | `select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG followup:acceptance`、`WARN:CHECK_UNKNOWN_TAG code:frontend`、`WARN:CHECK_UNKNOWN_TAG meta:tooling`，以及 `WARN:CHECK_CAP dropped=...` | 已登记，不静默忽略；未选中的模块按 `SKIP:CHECK_NOT_SELECTED` 处理 |
| D6 覆盖判定的唯一信号 | Architect | 金丝雀 `no-undef` 条数（规则是否真的对 `.mjs` 生效），而不是「产物里的路径行」或「JSON 里出现该文件」 | 已锁定；R1/R3 的负例即围绕该信号构造 |

## Out of Scope

- `.ts` / `.tsx` / `.cjs` 的 lint 覆盖：`frontend-mobile` 内有 108 个 `.tsx`、84 个 `.ts`，需要 `@typescript-eslint/parser` + 独立告警基线，属另一类配置扩面，本单不做。
- `frontend-pc/eslint.config.mjs` 的同类扩面（该包 38 个 `.mjs`，37 个在 `tests/`）：需要独立基线评估，本单不做；本单只处理 #3108 暴露的 `frontend-mobile` 缺口。
- 不重新生成 #3108 的 R1–R4 产物，也不改动 #3108 的冻结合同（只重生受影响的 `R5-eslint.txt`）。
- 不放宽任何 lint 规则（不关 `no-undef`、不加 ignore 平息扩面暴露的缺陷）。
- 不修改 `.test.js` / `.test.jsx` 的既有 ignore 约定。

## Dependencies

无

### Workload

- Size: M
- Basis: 5 个实现/文档文件（`eslint.config.mjs`、`postcss.config.mjs`、`verify-3108.sh`、`verify-3111.sh`、`AGENTS.md`）+ 4 行证据合同 + 1 份 #3108 证据重生；无 migration、无外部依赖、无 E2E
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/eslint.config.mjs`
- `frontend-mobile/postcss.config.mjs`
- `scripts/verify-3108.sh`
- `scripts/verify-3111.sh`
- `AGENTS.md`
- `docs/evidence/3108/R5-eslint.txt`
- `docs/evidence/3111/plan.md`
- `docs/evidence/3111/R1-eslint-mjs.txt`
- `docs/evidence/3111/R2-postcss-regex.txt`
- `docs/evidence/3111/R3-verify3108-coverage.txt`
- `docs/evidence/3111/R4-docs.txt`
- `docs/evidence/3111/evidence.json`
- `docs/evidence/3111/pre-ready-3111.json`

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3111/R1-eslint-mjs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3111/R2-postcss-regex.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3111/R3-verify3108-coverage.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3111/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1017*

