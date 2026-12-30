## Accepted Plan (Rev 1)

Issue: #2705 — [Ops-Followup of #2700] 预生产断网复核：商户资料页（读取/保存）与商户管理提交提示为中文
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore,ops-followup" --files "scripts/verify-2705.sh,docs/ops/reverify-2705-pc-offline.md,docs/evidence/2705/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `core-doc-check` / `core-update-audit`（cap 后保留）。
> - selector 输出 `WARN:CHECK_UNKNOWN_TAG status:accepted` / `WARN:CHECK_UNKNOWN_TAG needMore` / `WARN:CHECK_UNKNOWN_TAG ops-followup`（状态/流水线标签，非 `prompts/checks/index.tsv` 的语义标签），已登记到 Decision Lock D7，不静默忽略。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `awk`；未运行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。运行期证据与 runbook 由 `/work` 生成。

## 背景与既有裁定（唯一口径）

- 来源：#2705 正文 + 评论 #1（2026-12-01 自动化 Playwright PASS，preweb version **1.0.108** / build **bdf6e0b8f**）+ 评论 #2（2026-12-11 运营人工回执）+ 评论 #4（Architect 裁定与拆单）+ #3318 / #3319（均已 `status:done`）+ #3331（已关闭，部署侧浏览器复验 PASS）。
- **第 2 项（断网整页 F5 出现浏览器离线页）**：已由评论 #4 裁定 **N/A（浏览器导航层离线，应用外行为）**；本单不再复验，不作为验收缺口（Decision Lock D1）。
- **第 6 项（首次提交报「操作失败」、二次提示「商户已存在」）**：已拆 #3318（服务端原子性，任何 4xx/5xx 不留 `merchants` 行）与 #3319（PC 创建失败先核对实际结果并给出持久提示 + 恢复入口），两单均已关闭。当前 `origin/develop` 上：
  - `frontend-pc/src/pages/merchant/MerchantProfile.jsx` 两处 catch 走 `userFacingErrorMessage(e, '读取商户资料失败')` / `userFacingErrorMessage(e, '保存失败')`；
  - `frontend-pc/src/pages/MerchantManagement.jsx` 提交失败经 `reportSubmitFailure` → `createFailureNotice` 生成页面级持久提示（`data-testid="merchant-create-outcome"`），按钮为 `查看该商户` / `刷新列表核对`；
  - `frontend-pc/src/utils/createOutcome.js` 常量文案为 `系统内已存在同名商户，请勿重复提交；点「查看该商户」确认`（`CREATED_NOTICE`）与 `提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交`（`UNKNOWN_NOTICE`）。
- **本单剩余工作**：在加载含 #2700 / #3318 / #3319 修复的预生产构建上，由部署侧（Owner/ops）完成一次**真实浏览器**复验（三条断网路径 + 第 6 项重试语义），并回执 PASS/FAIL。复验属人工/部署侧验收，**不作为矩阵 PASS**（Decision Lock D4）。
- **本计划交付物**：可持久化的部署侧复验 runbook（`docs/ops/reverify-2705-pc-offline.md`，描述步骤、期望文案、负例与回执字段）+ 静态契约证据（`scripts/verify-2705.sh` 复用既有 Node 单测与字面量断言，证明待验构建的代码契约未回归）。**零业务代码改动、零 API/DB 改动**。

## 现状核对（只读，origin/develop）

| 事实 | 位置（内容锚定） | 说明 |
|---|---|---|
| #2700 三处兜底已接线 | `frontend-pc/src/pages/merchant/MerchantProfile.jsx`（`userFacingErrorMessage(e, '读取商户资料失败')` / `'保存失败'`）、`frontend-pc/src/pages/MerchantManagement.jsx`（`userFacingErrorMessage(error, '操作失败')`） | `frontend-pc/tests/catchGuardWiring-2700.test.mjs` 断言 `WIRING_SITES=3` / `WIRING_RAW=0`；`docs/evidence/2700/R1..R4` 已存在 |
| #3319 创建失败结果核对已接线 | `frontend-pc/src/pages/MerchantManagement.jsx`（`reconcileCreatedMerchant` / `reportSubmitFailure` / `createFailureNotice`；`data-testid="merchant-create-outcome"`；按钮 `查看该商户` / `刷新列表核对`） | `frontend-pc/tests/createOutcome-3319.test.mjs`（9 例）与 `createOutcomeWiring-3319.test.mjs`（含旧形态判红负例 `WIRING_OLD_FORM_RED=1`） |
| 创建结果文案常量 | `frontend-pc/src/utils/createOutcome.js`（`CREATED_NOTICE` / `UNKNOWN_NOTICE`） | 中文文案逐字见上；`UNKNOWN_NOTICE` 覆盖原失败文案「操作失败」仅当「核对失败 且 原失败为传输层/5xx」 |
| #3318 服务端不变量 | `backend/handlers/merchant.go`（本地写事务 + 错误映射）、`docs/evidence/3318/R1..R5` | 任何 4xx/5xx ⇒ 无 `merchants` 行；重试可利用既有 IAM 同名 org 补偿成功（R3） |
| #3331 浏览器复验已 PASS | #3331 评论（2026-12-18 测试计划 #3597） | 已覆盖「在线失败已落库 → 已存在同名商户 + 查看该商户」「未送达且核对失败 → 提交结果未知 + 刷新列表核对」「重名 40002 → 同提示」；本单仍需按评论 #4 在预生产做最终部署侧复验并记录 version/build |
| 新文件均不存在 | `scripts/verify-2705.sh`、`docs/ops/reverify-2705-pc-offline.md`、`docs/evidence/2705/` | 本单新建 |

## 变更设计

### D1 复验 runbook（新增 `docs/ops/reverify-2705-pc-offline.md`）

必须为中文 Markdown，包含以下章节与逐字内容（R2 按 token 断言）：

1. **适用范围与历史裁定**：引用 #2700 / #2705 / #3318 / #3319 / #3331；写明第 2 项 = `N/A（浏览器导航层离线，应用外行为，comment #4 裁定）`，并写明第 6 项 = 本 runbook 的复验项。
2. **前置条件（重新部署 + 版本记录）**：
   - 目标环境：预生产 `https://preweb.cadenzayueqi.com`（或本地 `frontend-pc` 同版本构建）；
   - 构建必须包含 #2700（`f5d0098ae`）、#3319（`ddb927348`）、#3318（`576e320e2`）的修复；**若目标环境尚未部署含这些修复的版本，先由 ops 重新部署预生产**（本单不执行部署动作）；
   - 记录 `/api/config` 返回的 `version` 与 `build`，以及复验操作时间点，写入回执。
3. **三条断网路径（DevTools → Network → Offline，或物理断网；页面已加载后触发接口失败）**：
   - A1 `/merchant/profile`：断网后重新进入该路由（客户端导航触发 `GET /api/merchant/self`）→ 期望中文提示 `读取商户资料失败`；
   - A2 `/merchant/profile`：断网后修改商户名称并点「保存」→ 期望中文提示 `保存失败`，恢复网络刷新确认名称未被改动；
   - A3 `/merchants` 新建商户：断网后填写并提交 → 期望出现页面级持久提示 `data-testid="merchant-create-outcome"`，文案为 `提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交`，并带按钮 `刷新列表核对`；不得只弹 `操作失败` 而无恢复入口。
   - 负例（三条路径均不得出现）：`Failed to fetch`、`NetworkError when attempting to fetch resource.`、`Load failed`、`[object Object]`。
4. **第 6 项重试语义（恢复网络后）**：
   - B1「请求未送达/核对失败」：恢复网络 → 点 `刷新列表核对` → 确认列表无该商户 → 重新提交（或换名新建）成功；不得出现幽灵行或重复行。
   - B2「服务端已落库/同名命中/重试 40002」：当响应丢失但服务端已创建，或重试提交返回 `商户名已存在`（40002）时，页面必须给出 `系统内已存在同名商户，请勿重复提交；点「查看该商户」确认` 且带按钮 `查看该商户`；点击后列表第 1 页含该商户并可进入详情；若核对请求也失败（仍在断网），则落回 B1 的 `提交结果未知（请求中断）` 提示 + `刷新列表核对`。
   - 服务端不变量核对：任一次非 2xx 后，商户列表不得残留本次提交的行（#3318 保证）。
5. **回执要求**：回评 #2705 必须含：目标环境与 `/api/config` 的 `version`/`build`、操作时间（含时区）、账号身份、A1–A3 与 B1–B2 逐项实际文案（或截图）、负例检查结果、测试商户清理情况、总判定 `PASS` / `FAIL`；FAIL 时附「页面 + 操作 + 实际文案」并回链本 Issue。通过标准：A1–A3 与 B1–B2 全 PASS 且无 ASCII/对象串 → 评论 `PASS`，由 Owner 关闭本 Issue。
6. **清理**：测试过程中创建的商户（如 `2705-reverify-*`）必须在复验结束前清理并记录。

### D2 静态契约证据执行器（新增 `scripts/verify-2705.sh`）

- 用法：`bash scripts/verify-2705.sh <r1|r2> [r1 r2 ...]`；`set -uo pipefail`；`cd` 仓库根；`source scripts/verify-lib.sh`（**必须**：`verify_lib_emit` / `verify_lib_provenance` / `verify_lib_finish`；首行 provenance，末行 `RESULT: PASS|FAIL`，token 唯一源为本文 `## Evidence Contract`，禁止手抄常量）。
- Node 22 选择沿用 `scripts/verify-3319.sh` 的 `pick_node` 思路（`NODE_BIN` / `$HOME/.nvm/versions/node/v22.*/bin/node` / `command -v node`，非 v22 → exit 2 基础设施错误）；`node --test` 为重命令，经 `~/.config/opencode/scripts/heavy-run.sh --scope host --timeout 1800 -- ...`（不存在或 `VERIFY_2705_NO_LOCK=1` 时直跑），锁只覆盖命令本身。
- **r1（`docs/evidence/2705/R1-static-contract.txt`）**：
  1. 在 `frontend-pc` 下运行 `node --test tests/catchGuardWiring-2700.test.mjs tests/createOutcome-3319.test.mjs tests/createOutcomeWiring-3319.test.mjs`，记录退出码并解析输出 token（`WIRING_SITES` / `WIRING_RAW` / `UNIT_CREATED_NOTICE` / `UNIT_UNKNOWN_NOTICE` / `WIRING_OLD_FORM_RED` 等）；
  2. 字面量断言（`grep -Fq`）：
     - `frontend-pc/src/pages/merchant/MerchantProfile.jsx` 含 `userFacingErrorMessage(e, '读取商户资料失败')` → `STATIC_LOAD_FALLBACK=1`；
     - 同文件含 `userFacingErrorMessage(e, '保存失败')` → `STATIC_SAVE_FALLBACK=1`；
     - `frontend-pc/src/pages/MerchantManagement.jsx` 含 `userFacingErrorMessage(error, '操作失败')` → `STATIC_SUBMIT_FALLBACK=1`；
     - 同文件含 `data-testid="merchant-create-outcome"` 且按钮文案 `查看该商户`、`刷新列表核对` 均出现 → `STATIC_RECOVERY_ACTIONS=2`（每命中一个计 1）；
     - `frontend-pc/src/utils/createOutcome.js` 含 `CREATED_NOTICE` 字面量 `'系统内已存在同名商户，请勿重复提交；点「查看该商户」确认'` → `STATIC_CREATED_NOTICE=1`；含 `UNKNOWN_NOTICE` 字面量 `'提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交'` → `STATIC_UNKNOWN_NOTICE=1`；
  3. emit：`STATIC_NODE_EXIT=<0|1>`、`STATIC_CATCH_SITES=<WIRING_SITES>`、`STATIC_CATCH_RAW=<WIRING_RAW>`、`STATIC_OLD_FORM_RED=<WIRING_OLD_FORM_RED>` 及上述 6 个 token；
  4. 任一 node 用例失败或任一 token 与合同不符 → `verify_lib_finish` 对账失败并 `RESULT: FAIL`（exit 1）。
- **r2（`docs/evidence/2705/R2-runbook-contract.txt`）**：
  - 对 `docs/ops/reverify-2705-pc-offline.md` 做 `grep -Fq` 断言并 emit：
    - `RUNBOOK_EXISTS=1`（文件存在且非空）；
    - `RUNBOOK_REDEPLOY=1`（同时含 `preweb.cadenzayueqi.com`、`/api/config`、`version`、`build`、`重新部署`）；
    - `RUNBOOK_PATH_LOAD=1`（含 `/merchant/profile`、`读取商户资料失败`）；
    - `RUNBOOK_PATH_SAVE=1`（含 `保存失败`）；
    - `RUNBOOK_PATH_CREATE=1`（含 `merchant-create-outcome`、`提交结果未知（请求中断）`、`刷新列表核对`）；
    - `RUNBOOK_RETRY_UNSENT=1`（含 `未送达`、`恢复网络`、`刷新列表核对`、重试成功语义句）；
    - `RUNBOOK_RETRY_PERSISTED=1`（含 `系统内已存在同名商户`、`查看该商户`、`40002`）；
    - `RUNBOOK_ITEM2_NA=1`（含 `N/A`、`ERR_INTERNET_DISCONNECTED`）；
    - `RUNBOOK_NEGATIVES=1`（四个负例串全出现：`Failed to fetch`、`NetworkError when attempting to fetch resource.`、`Load failed`、`[object Object]`）；
    - `RUNBOOK_RECEIPT=1`（含 `version`、`build`、`操作时间`、`截图`、`PASS`、`FAIL`）；
    - `RUNBOOK_CLEANUP=1`（含测试商户清理句）。

### D3 实施顺序（供 /work）

1. 将本 Accepted Plan 评论逐字写入 `docs/evidence/2705/plan.md`（`plan-source.sh --fresh` 校验）。
2. 新增 `docs/ops/reverify-2705-pc-offline.md`（按 D1）。
3. 新增 `scripts/verify-2705.sh`（按 D2，`chmod +x`；source `verify-lib.sh`，不得加入 `scripts/tests/verify-runners-allowlist.txt`）。
4. 提交 `fix(issue-2705): add deployment-side reverify runbook and static contract evidence`（带 `Model:` 署名）。
5. 在干净树（fix commit 之后）运行 `bash scripts/verify-2705.sh r1`、`bash scripts/verify-2705.sh r2`（首遍生成产物、第二遍全绿）→ 写 `docs/evidence/2705/evidence.json`（schema v1，`dirty=false`，`commit` = fix commit，`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md` 及本计划实际读取模块）→ 提交 `docs(evidence): issue-2705 evidence bundle`。
6. 运行 `pre-ready-check.sh 2705 --summary-file docs/evidence/2705/work-summary.md --changed-files docs/evidence/2705/changed-files.txt --evidence-file docs/evidence/2705/evidence.json --report docs/evidence/2705/pre-ready-2705.json` 到 `RESULT: PASS` 后 `claim-release --to ready`。
   - 本单无业务代码、无 Go/前端构建改动；全量 gate 由 P5 按仓库根无 `go.mod`/`package.json` 记 `N/A`（若工具要求显式声明，在 Work Summary 写明 `无 go.mod/无 package.json，全量 gate 不适用`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 静态契约：#2700 三处断网中文兜底与 #3319 创建结果核对文案/接线未回归，既有负例判红 | `scripts/verify-2705.sh` | `bash scripts/verify-2705.sh r1` | 当前 `origin/develop` 干净树 | repo（Node 22 + 源码字面量断言） | exit 0；`STATIC_NODE_EXIT=0`、`STATIC_CATCH_SITES=3`、`STATIC_CATCH_RAW=0`、`STATIC_LOAD_FALLBACK=1`、`STATIC_SAVE_FALLBACK=1`、`STATIC_SUBMIT_FALLBACK=1`、`STATIC_CREATED_NOTICE=1`、`STATIC_UNKNOWN_NOTICE=1`、`STATIC_RECOVERY_ACTIONS=2`、`STATIC_OLD_FORM_RED=1` | `bash scripts/verify-2705.sh r1` → `docs/evidence/2705/R1-static-contract.txt` |
| R2 复验 runbook 契约：重新部署+版本记录、三条断网路径、第 6 项两条重试分支、第 2 项 N/A、负例串、回执与清理字段齐全 | `docs/ops/reverify-2705-pc-offline.md`、`scripts/verify-2705.sh` | `bash scripts/verify-2705.sh r2` | 新增 runbook 文本静态断言 | repo（runbook 文本契约） | exit 0；`RUNBOOK_EXISTS=1`、`RUNBOOK_REDEPLOY=1`、`RUNBOOK_PATH_LOAD=1`、`RUNBOOK_PATH_SAVE=1`、`RUNBOOK_PATH_CREATE=1`、`RUNBOOK_RETRY_UNSENT=1`、`RUNBOOK_RETRY_PERSISTED=1`、`RUNBOOK_ITEM2_NA=1`、`RUNBOOK_NEGATIVES=1`、`RUNBOOK_RECEIPT=1`、`RUNBOOK_CLEANUP=1` | `bash scripts/verify-2705.sh r2` → `docs/evidence/2705/R2-runbook-contract.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 当前 `origin/develop` 源码：`MerchantProfile.jsx`（2 处 catch 兜底）、`MerchantManagement.jsx`（提交失败核对 + 持久提示 + 两个恢复按钮）、`createOutcome.js`（两条中文常量）+ 三个既有 Node 单测文件 | `bash scripts/verify-2705.sh r1`（内部 `node --test` 三文件 + `grep -Fq` 字面量断言） | `docs/evidence/2705/R1-static-contract.txt` | 首行 provenance（commit=fix，`dirty=false`）；末行 `RESULT: PASS`；`STATIC_NODE_EXIT=0`；`STATIC_CATCH_SITES=3`；`STATIC_CATCH_RAW=0`；`STATIC_LOAD_FALLBACK=1`；`STATIC_SAVE_FALLBACK=1`；`STATIC_SUBMIT_FALLBACK=1`；`STATIC_CREATED_NOTICE=1`；`STATIC_UNKNOWN_NOTICE=1`；`STATIC_RECOVERY_ACTIONS=2`；`STATIC_OLD_FORM_RED=1` | 任一 catch 退回 `e?.message` → `STATIC_CATCH_RAW` 非 0 且 node 单测失败；改掉任一中文兜底或 `CREATED_NOTICE`/`UNKNOWN_NOTICE` 字面量 → 对应 token 变 0；删掉 `查看该商户`/`刷新列表核对` 任一按钮 → `STATIC_RECOVERY_ACTIONS` 变 1；移除 `createFailureNotice` 调用 → `STATIC_OLD_FORM_RED` 变 0（旧形态判红失效） |
| R2 | 新增 `docs/ops/reverify-2705-pc-offline.md` 全文（D1 要求的 6 个章节与逐字文案/负例/回执字段） | `bash scripts/verify-2705.sh r2`（`grep -Fq` 关键字断言 + token emit） | `docs/evidence/2705/R2-runbook-contract.txt` | 首行 provenance（commit=fix，`dirty=false`）；末行 `RESULT: PASS`；`RUNBOOK_EXISTS=1`；`RUNBOOK_REDEPLOY=1`；`RUNBOOK_PATH_LOAD=1`；`RUNBOOK_PATH_SAVE=1`；`RUNBOOK_PATH_CREATE=1`；`RUNBOOK_RETRY_UNSENT=1`；`RUNBOOK_RETRY_PERSISTED=1`；`RUNBOOK_ITEM2_NA=1`；`RUNBOOK_NEGATIVES=1`；`RUNBOOK_RECEIPT=1`；`RUNBOOK_CLEANUP=1` | 删掉重新部署/版本记录句 → `RUNBOOK_REDEPLOY` 变 0；删掉任一断网路径或期望文案 → 对应 PATH token 变 0；删掉 40002 或「查看该商户」→ `RUNBOOK_RETRY_PERSISTED` 变 0；删掉任一 ASCII 负例串 → `RUNBOOK_NEGATIVES` 变 0；删掉回执字段/清理句 → 对应 token 变 0 |

### Assertions（G0 通用口径）

- provenance：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 2705`）；`dirty=true` 无效，必须在 fix commit 后的干净树重跑。
- 对账：token 唯一源 = 本计划 `## Evidence Contract`；runner 末行由 `verify_lib_finish 2705` 调 `scripts/contract-tokens.sh --verify` 产出，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- 用户面语义：R1 逐字断言三条路径的中文兜底与两条结果提示文案（`读取商户资料失败` / `保存失败` / `操作失败` / `系统内已存在同名商户，请勿重复提交；点「查看该商户」确认` / `提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交`），不是 `className`/实现细节。
- negative（全局）：本单不跑 Go/前端全量套件；产物不得出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无非 `-run` 的 `go test` 行。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 既有 Node 单测 + 源码字面量断言（`frontend-pc` 无渲染测试运行器；Owner/Architect 豁免见 D5；真实断网交互归 D4 人工复验） |
| R2 | static | runbook 文本契约静态断言 |

## Input Truth & Tool Preflight

- **Source of truth**
  1. Issue #2705 正文 + 评论 #1/#2/#4（第 2 项 N/A 裁定、第 6 项拆单结论）；
  2. `origin/develop` 源码：`frontend-pc/src/pages/merchant/MerchantProfile.jsx`、`frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/createOutcome.js`（内容锚定见「现状核对」）；
  3. 既有守卫：`frontend-pc/tests/catchGuardWiring-2700.test.mjs`、`frontend-pc/tests/createOutcome-3319.test.mjs`、`frontend-pc/tests/createOutcomeWiring-3319.test.mjs`；
  4. 服务端不变量：#3318 的 `docs/evidence/3318/R1..R5`（任何 4xx/5xx 不留 `merchants` 行；重试复用同名 IAM org）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect / HOLD）**
  1. `grep -Fq "userFacingErrorMessage(e, '读取商户资料失败')" frontend-pc/src/pages/merchant/MerchantProfile.jsx` 成功；
  2. `grep -Fq "userFacingErrorMessage(error, '操作失败')" frontend-pc/src/pages/MerchantManagement.jsx` 成功；
  3. `grep -Fq '提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交' frontend-pc/src/utils/createOutcome.js` 成功；
  4. `test ! -f scripts/verify-2705.sh` 与 `test ! -f docs/ops/reverify-2705-pc-offline.md`（修前不存在）；
  5. 三个既有测试文件存在。
- **损坏输入拒绝规则（负例设计依据）**
  - 任一兜底调用退回 `e?.message`/`error?.message` → R1 的 node 单测与 `STATIC_CATCH_RAW` 必须判红；
  - 任一中文文案被改成英文/删除 → 对应 `STATIC_*` token 变 0，`verify_lib_finish` 失败；
  - runbook 缺少重部署句、断网路径、重试分支、ASCII 负例串、回执字段或清理句任一 → 对应 `RUNBOOK_*` token 变 0，R2 判红；
  - 产物 `dirty=true` 或 commit 不是本轮 fix commit → `contract-tokens.sh --verify` 拒绝。
- **工具盲区（登记，逐条给替代）**
  1. 静态单测/字面量断言**不能证明**真实浏览器断网行为与网络中断后的重试语义 → 由 `## 部署侧复验` 的人工/ops 清单在 acceptance 阶段覆盖（不写成矩阵 PASS）；
  2. 本机无预生产部署权限、无目标账号与真机/浏览器操作环境 → `/work` 与 `/review` 不执行浏览器复验；由 Owner/ops 执行并回评；
  3. `node --test` 需 Node 22（Taro 项目口径；本单仅 PC 测试，沿用 verify-3319 pick_node，非 v22 → exit 2）；
  4. selector `WARN:CHECK_UNKNOWN_TAG` 已登记 D7；`core-doc-check`/`core-update-audit` 已读：任务与 `docs/spec/api/api.md` §1.3（ASCII 机器串不外溢）及 #3319 已更新的 `docs/spec/ui/ui.md` 一致，无核心文档需修改；新增 `docs/ops/reverify-2705-pc-offline.md` 非核心文档。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 第 2 项（断网整页 F5 出现浏览器离线页）沿用 comment #4 裁定 **N/A（浏览器导航层离线，应用外行为）**，不再复验、不作为验收缺口 | Architect | 已锁定（comment #4） | 要求「离线可用应用外壳（Service Worker）」→ 另立新需求 Issue，不在本单夹带 |
| D2 第 6 项复验必须覆盖两条路径：①未送达/核对失败 → `提交结果未知（请求中断）…` + `刷新列表核对`；②已落库/同名命中（含重试 40002）→ `系统内已存在同名商户…` + `查看该商户` | Architect | 已锁定（#3319 文案常量 + #3331 复验口径） | 仅弹 `操作失败` 且无恢复入口 → 复验 FAIL |
| D3 复验以加载含 #2700/#3318/#3319 修复的构建为前提；回执必须记录 `/api/config` 的 `version`/`build` 与操作时间；未部署新构建先重新部署预生产，不视为代码缺陷 | ops / Owner | 目标环境部署后执行 | 产物陈旧 → 重新部署后再复验 |
| D4 本单不改业务代码；仅交付复验 runbook + 静态契约证据；真实浏览器断网/重试回执属部署侧人工验收（acceptance 阶段），不写成矩阵 PASS | Architect | 本计划接受即锁定 | 将人工回执写成矩阵 PASS 或把未完成写成部署侧 → REJECT |
| D5 静态契约采用既有 Node 单测 + 源码字面量断言（`frontend-pc` 无渲染测试运行器）；真实交互归 D4。**Owner/Architect 豁免**（沿用 #2674 D9 / #2703 D6 / #3319 D6） | Architect | 已锁定 | 用 build-only / 单测替代浏览器回执 → REJECT |
| D6 `scripts/verify-2705.sh` 必须 source `scripts/verify-lib.sh`（provenance + `verify_lib_finish` 对账）；不新增 `scripts/tests/verify-runners-allowlist.txt` 条目 | Architect | 已锁定（#3046） | 手写 token / 不对账 → REJECT |
| D7 selector 输出 `WARN:CHECK_UNKNOWN_TAG`（`status:accepted` / `needMore` / `ops-followup`）已登记，不静默忽略；被 cap 丢弃模块以 `SKIP:CHECK_NOT_SELECTED` 记录 | Architect | 已登记 | 静默忽略告警 → REJECT |

## Out of Scope

- 任何业务代码修改（`frontend-pc` / `backend` 源码）：#2700、#3318、#3319 的修复已合入并关闭，本单只复查。
- 第 2 项的离线应用外壳（Service Worker / 自定义离线页）：Architect 已裁定 N/A；若需要属新需求，另立 Issue。
- 部署动作本身（部署预生产）与真实浏览器/断网操作：由 ops/Owner 在 acceptance 阶段执行并回执，不在 `/work`、`/review` 内执行（本单无生产访问权限）。
- 全站断网文案复验：已由 #2652 覆盖；同页删除/分账失败分支由 #3330/#3331 覆盖。
- 生产/预生产数据库写入、迁移、API 契约变更、IAM 变更。
- 其它未列页面/角色/浏览器环境；发现新差异时先判断是否阻塞，阻塞项回 Architect。

## Dependencies

无

## Core Update

不涉及（无核心文档修改；详见 Input Truth 工具盲区第 4 条）。

### Files（变更文件清单）

- `docs/ops/reverify-2705-pc-offline.md`
- `scripts/verify-2705.sh`
- `docs/evidence/2705/plan.md`
- `docs/evidence/2705/R1-static-contract.txt`
- `docs/evidence/2705/R2-runbook-contract.txt`
- `docs/evidence/2705/evidence.json`
- `docs/evidence/2705/pre-ready-2705.json`

### Workload

- Size: M
- Basis: 2 个新增文件（runbook + 证据执行器）+ 2 条证据行；零业务代码/migration/API 改动；无外部依赖
- Confidence: high

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2705.sh r1` | `docs/evidence/2705/R1-static-contract.txt` | exit 0；`STATIC_NODE_EXIT=0`、`STATIC_CATCH_SITES=3`、`STATIC_CATCH_RAW=0`、`STATIC_LOAD_FALLBACK=1`、`STATIC_SAVE_FALLBACK=1`、`STATIC_SUBMIT_FALLBACK=1`、`STATIC_CREATED_NOTICE=1`、`STATIC_UNKNOWN_NOTICE=1`、`STATIC_RECOVERY_ACTIONS=2`、`STATIC_OLD_FORM_RED=1`；首行 provenance，末行 `RESULT: PASS` | 全部 token 等于列断言行；产物首行 `# build=1.0.<fix> # commit=<fix> # dirty=false` | 任一 catch 改回 `e?.message` → `STATIC_CATCH_RAW` 非 0 且 `STATIC_NODE_EXIT` 非 0；改掉中文兜底或 `CREATED_NOTICE`/`UNKNOWN_NOTICE` 字面量 → 对应 token 变 0；删掉 `查看该商户`/`刷新列表核对` → `STATIC_RECOVERY_ACTIONS` 变 1；移除 `createFailureNotice` 接线 → `STATIC_OLD_FORM_RED` 变 0 | dev |
| R2 | `bash scripts/verify-2705.sh r2` | `docs/evidence/2705/R2-runbook-contract.txt` | exit 0；`RUNBOOK_EXISTS=1`、`RUNBOOK_REDEPLOY=1`、`RUNBOOK_PATH_LOAD=1`、`RUNBOOK_PATH_SAVE=1`、`RUNBOOK_PATH_CREATE=1`、`RUNBOOK_RETRY_UNSENT=1`、`RUNBOOK_RETRY_PERSISTED=1`、`RUNBOOK_ITEM2_NA=1`、`RUNBOOK_NEGATIVES=1`、`RUNBOOK_RECEIPT=1`、`RUNBOOK_CLEANUP=1`；首行 provenance，末行 `RESULT: PASS` | 全部 token 等于列断言行；产物首行 `# build=1.0.<fix> # commit=<fix> # dirty=false` | runbook 删掉重新部署/版本记录 → `RUNBOOK_REDEPLOY` 变 0；删掉任一条断网路径/期望文案 → 对应 PATH token 变 0；删掉 40002 或 `查看该商户` → `RUNBOOK_RETRY_PERSISTED` 变 0；删掉任一 ASCII 负例串 → `RUNBOOK_NEGATIVES` 变 0；删掉回执/清理字段 → `RUNBOOK_RECEIPT`/`RUNBOOK_CLEANUP` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2705/R1-static-contract.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2705/R2-runbook-contract.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 部署侧复验（人工回执，不进矩阵行）

复验由 Owner/ops 在加载含 #2700/#3318/#3319 修复的预生产构建上执行（步骤与回执字段以 `docs/ops/reverify-2705-pc-offline.md` 为准）：

1. 重新部署/确认预生产已部署含修复版本；记录 `/api/config` 的 `version`/`build` 与操作时间（含时区）。
2. 三条断网路径（DevTools Offline / 物理断网，页面已加载后触发接口失败）：
   - A1 `/merchant/profile` 读取失败 → `读取商户资料失败`；
   - A2 `/merchant/profile` 保存失败 → `保存失败`（恢复网络后名称未改）；
   - A3 `/merchants` 新建提交 → 页面级持久提示 `提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交` + 按钮 `刷新列表核对`（不得只弹 `操作失败`）。
3. 第 6 项重试语义（恢复网络）：
   - B1 请求未送达/核对失败 → 点 `刷新列表核对` 确认无该商户 → 重试提交成功，无幽灵行/重复行；
   - B2 已落库/同名命中（含重试 40002）→ `系统内已存在同名商户，请勿重复提交；点「查看该商户」确认` + 按钮 `查看该商户` → 点击后列表第 1 页含该商户并进入详情；核对请求仍失败时落回 B1 提示。
4. 负例：全程不得出现 `Failed to fetch`、`NetworkError when attempting to fetch resource.`、`Load failed`、`[object Object]`。
5. 第 2 项（F5 整页刷新浏览器离线页）按 comment #4 记 `N/A（应用外行为）`，不测。
6. 清理测试商户；回评 #2705：环境 + `version`/`build` + 操作时间 + 账号 + 逐项实际文案/截图 + 负例结果 + 清理情况 + `PASS`/`FAIL`；FAIL 附「页面 + 操作 + 实际文案」并回链本 Issue。通过后由 Owner 关闭本 Issue。

*Model: DeepSeek V4.1 Flash 1214*

