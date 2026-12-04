## Accepted Plan — #3059（Rev 2）`backend/handlers/public.go` 两处排序注释回到 #3056 D1/D2 口径（注释-only）

**Tags**: code:go, doc
**依赖**: 无

> **Rev 2 变更记录（回应 #3059 `## Escalation Packet`，`root_cause: plan_gap`）**
>
> 1. **采纳方案 A（改措辞，保留 `GOFMT_CLEAN=1`）**：B2 的「按 `''` 参与比较」→「按**空字符串**参与比较」。理由（本机实测，`go1.27.4`）：gofmt ≥1.19 的 doc comment 重排会把 ASCII 空串字面 `''` 无条件归一化为 `”`（U+201D），`gofmt -l` 非空 → 与 B3/R1/矩阵第二行的 `GOFMT_CLEAN=1` 互斥；而 `”` 正是本单 finding 点名的缺陷形态（`origin/develop:126` 末尾字节 `342 200 235`），方案 C（提交 `”`）会原样复现缺陷，故不采纳。
> 2. **顺带堵住新的漏断言**：原 12 token 全绿也不排除「新注释又写回弯引号」——`COMMENT_LINES_CHANGED=2`、`TOFIX_REFS=0`、`STABLEKEY_REFS=0` 都抓不到单独一个 `”`。Rev 2 增加 2 个 token（`CURLY_QUOTE_REFS`=0 / `BASE_CURLY_QUOTE_REFS`=1，同文件同一检测式自证），token 总数 **12 → 14**。
> 3. **其余不变**：B1 新行、B3 脚本骨架、`BASE` 语义（D7）、Out of Scope、Gate Scope（D6）与 Files 均维持 Rev 1；只有 B2 一行措辞、语义 rubric、token 集合与本变更记录发生变化。
> 4. **续做前置**：`/work` 起手先跑 `scripts/plan-source.sh --issue 3059 --fresh`，若报 `E_PLAN_STALE` 按 `REFRESH:` 把 `docs/evidence/3059/plan.md` 刷新到本 Rev 2 快照（工作树里的 plan.md 仍是 Rev 1）；B1 与 B3 已落地部分保留，只改 B2 一行并补 `CURLY_QUOTE_REFS`/`BASE_CURLY_QUOTE_REFS` 两个 token。

> **Architect 裁定摘要（只读核对 `origin/develop` @ `6ed541451`）**
>
> 1. **缺口成立，且是最后残留**：#3056 已随 PR #3060 合入 `origin/develop`（`6ed541451`）。`frontend-mobile/src/utils/pricing.js::roundYuanHalfUpTwo`（D1 十进制 half-up）、`frontend-mobile/src/utils/homeSort.js::stableTuple`（D2 `(sn, id)` 元组，`stableKey` 已删除）、`docs/spec/api/api.md` §5.1.1.1 都已是裁定口径；全仓仍写旧口径的只剩 `backend/handlers/public.go` 的两行注释。
> 2. **两处残留逐字**（`git show origin/develop:backend/handlers/public.go`）：
>    - `:101` `// 比较前统一 ROUND(x, 2)，对齐前端 Number(raw.toFixed(2))。` —— 把「双精度 `toFixed`」当成服务端 `ROUND` 的对齐依据。D1 已裁定该实现不可用：`1.005`/`2.675` 在双精度上落成 `1.00499…`/`2.67499…`，`toFixed` 给 `1.00`/`2.67`，PG `ROUND(numeric, 2)` 给 `1.01`/`2.68`（#2355 红线：显示价 ≠ 排序价）。
>    - `:126` `// sn 为 NULL 时按空串参与比较（对齐前端 stableKey 的 ”）。` —— 引用的 `stableKey` 是本单已删除的「`sn|id` 拼接键」；D2 的规范是 `(sn, id)` 两列元组（`SN-1`/`SN-10` 这类前缀关系上拼接序与元组序相反）。行末的 `”` 是历史 ASCII `''` 被 gofmt 归一化后的残留（Rev 2 §1 记录实测），新行**不得**再引入同类弯引号。
> 3. **为什么只改注释**：SQL 表达式 `ROUND(CASE WHEN COALESCE(...) ... END, 2)` 与 `ORDER BY ... COALESCE(sn, '') ASC, id ASC` **现状已符合 D1/D2**（#3056 Accepted Plan §0 第 3 行核对结论），代码零改动才是正确收口；本文件被 #3056 Accepted Plan 的 Out of Scope 排除，故按 Acceptance Freeze 另立本单（已由其审计 `### Deferred` 登记）。
> 4. **注释是维护者判断口径的第一入口**：留着旧依据，后续维护者会按 `toFixed` / 拼接键「回改」，正是 #3047 → #3056 返工的传播路径。因此本单验收必须机器可判定：旧标识符 **0 命中** + 新权威函数名 **1 命中** + 弯引号 **0 命中** + 非注释行 **逐字相同**。

### 0. 现状核对（`origin/develop` @ `6ed541451`，只读）

> **基线前提**：#3056 已合入 `origin/develop`（merge commit `6ed541451`）。B1/B2 引用的 `roundYuanHalfUpTwo`、`stableTuple` 与 `docs/spec/api/api.md` §5.1.1.1 均已在该 ref 上存在；若 `/work` 分支基线早于该 merge，必须先 `git merge origin/develop`（或 HOLD），否则注释会引用不存在的前端符号。

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `backend/handlers/public.go:101` | `// 比较前统一 ROUND(x, 2)，对齐前端 Number(raw.toFixed(2))。`（`toFixed` 当权威） | 单行改写为 D1 口径（B1） |
| 2 | `backend/handlers/public.go:126` | `// sn 为 NULL 时按空串参与比较（对齐前端 stableKey 的 ”）。`（引用已删除的拼接键，且引号是被 gofmt 归一化出来的弯引号 `”`） | 单行改写为 D2 口径（B2；措辞按 Rev 2 定稿，见 §1 引号禁令） |
| 3 | `backend/handlers/public.go:102-105`（`publicInstrumentDisplayPriceYuanSQL`） | `ROUND(..., 2)`，十进制 half-up，**已是 D1** | 不改（D1） |
| 4 | `backend/handlers/public.go:120-136`（`publicInstrumentPriceSortOrderSQL`） | `COALESCE(sn, '') ASC, id ASC` 元组，**已是 D2** | 不改（D1） |
| 5 | `docs/spec/api/api.md` §5.1.1.1 | 第 4 条已是「十进制 half-up（PG `ROUND(numeric, 2)`）＋ 前端 `roundYuanHalfUpTwo`」；稳定序已是「两列元组，禁止拼接」（该处的 `''` 位于 Markdown 正文，不受 gofmt 影响） | **不改**，作为本单口径源（D2） |
| 6 | `frontend-mobile/src/utils/pricing.js` / `homeSort.js` | `roundYuanHalfUpTwo` / `stableTuple` 已就位，`stableKey` 已不存在（JS 不受 gofmt 影响，`homeSort.js` 内的 `''` 注释保持原样） | 不改（D1） |
| 7 | `backend/testdata/public_instruments_price_sort.json` 的 `toFixed` 注释 | 作为「旧实现对照」说明（`1.005 → 1.01` vs `Number((1.005).toFixed(2)) = 1.00`），**是判别位证据**，不是权威依据 | 不改（D4） |

**邻居扫描（全仓 grep，`origin/develop`）**：`stableKey` 仅剩 `backend/handlers/public.go:126` 一处（`docs/evidence/3047|3056/*` 的历史台账属 `historical_baseline`，D5 不动）；`toFixed` 在 `backend/` 仅剩 `public.go:101`，其余命中都在 `public_instruments_price_sort.json` 的对照注释里（D4）。**本单只处理 `public.go` 这两行**，无第三个落点。

### 1. Input Truth & Tool Preflight

- **Source of truth（口径唯一权威，本单不新增口径）**：
  1. `docs/spec/api/api.md` §5.1.1.1 第 4 条（排序价 = 展示价 = 十进制 half-up 保留 2 位，PG `ROUND(numeric, 2)`；前端 `pricing.js::roundYuanHalfUpTwo`）与「稳定序」段（`sn ASC, id ASC` 两列元组，`sn` 为 NULL/空串按空字符串处理；禁止拼接）；
  2. 实现侧落点：`frontend-mobile/src/utils/pricing.js::roundYuanHalfUpTwo`、`frontend-mobile/src/utils/homeSort.js::stableTuple`（`sortHomeInstruments` 内部使用的稳定序元组助手，`grep -n 'function stableTuple'` 可核）；
  3. 服务端落点（已符合，不改）：`backend/handlers/public.go` 的 `publicInstrumentDisplayPriceYuanSQL` / `publicInstrumentPriceSortOrderSQL`。
- **修前基线**：`git show "$BASE:backend/handlers/public.go"`，其中 `BASE="$(git merge-base origin/develop HEAD)"`（D7）。基线在同一检测式下必须命中 `toFixed`×1、`stableKey`×1、弯引号×1、权威名×0——由 R1 的 `BASE_*` 四个 token 自证「断言能区分修前/修后」，不靠人眼。
- **doc comment 引号禁令（Rev 2 新增，`plan_gap` 裁定的直接产物）**：gofmt ≥1.19 会对紧邻声明的 doc comment 做重排，把 ASCII 空串字面 `''`（以及 `` `` ``）归一化为弯引号 `”`/`“`；在「单行替换 + `COMMENT_LINES_CHANGED=2` + `GOFMT_CLEAN=1`」三约束下，doc comment 内**无法**保留 ASCII `''`。实测（本机 `go1.27.4`）：

  | 输入（写进 `public.go:126` 位置） | `gofmt -l` | 归一化结果 |
  |---|---|---|
  | `… sn 为 NULL/空串时按 '' 参与比较 …`（Rev 1 措辞） | 命中（脏） | `… 按 ” 参与比较 …`（复现原缺陷引号） |
  | `… sn 为 NULL/空串时按空字符串参与比较 …`（Rev 2 措辞） | 空（干净） | 无变化 |

  复现命令（轻量、只读、单文件）：`git show origin/develop:backend/handlers/public.go > tmp/pub-3059-orig.go`，替换该行后 `gofmt -l tmp/pub-3059-orig.go`。`origin/develop:126` 末尾字节为 `342 200 235`（U+201D），证明历史 `''` 已被 gofmt 改写成 `”`。**因此 B2 定稿措辞不含任何 ASCII 引号**，并新增 `CURLY_QUOTE_REFS=0` 作为该缺陷形态的机器守卫。
- **损坏输入拒绝**：
  - `backend/handlers/public.go` 缺失 / `BASE` 解析失败 / `grep` 计数非整数 → 脚本 `exit 2`（基础设施错误，不得当通过）；
  - 注释改写同时动了非注释行 → `NONCOMMENT_IDENTICAL=0` 判红；
  - diff 中新注释不止 2 行（例如顺带改了相邻注释块，或 gofmt 插入了额外 `//` 行）→ `COMMENT_LINES_CHANGED≠2` 判红（防越界扩张）；
  - 新注释仍出现 `toFixed` / `stableKey` 字面 → `TOFIX_REFS`/`STABLEKEY_REFS` 判红（D3）；
  - 新注释出现弯引号 `“`/`”`（含回退成 `''` 再被 gofmt 归一化）→ `CURLY_QUOTE_REFS≠0` 判红；同时 `gofmt -l` 命中 → `GOFMT_CLEAN=0` 再判一次红。
- **工具盲区（必须显式声明）**：
  1. `grep` 只能证明「标识符/引号形态消失 + 权威名出现」，**不能证明语义正确**；语义由 G0 的 rubric（评审角色 = Auditor）+ 逐字对照 §5.1.1.1 判定，不假装由 token 覆盖；
  2. 注释对运行时零影响，因此不存在能证明「注释正确」的运行时证据；本单的运行时侧证据只有「代码未变 + 仍可编译」（`NONCOMMENT_IDENTICAL` + `BUILD_EXIT` + `HANDLERS_COMPILE_EXIT`）；
  3. `gofmt -l` 只做「改动没把文件搞成不可格式化」的兜底，不校验注释语义；
  4. 不跑依赖一次性 PostgreSQL 的 `TestPublicInstrumentsPriceSort3047`（D5）——排序契约的运行时证据由 #3056 的 R1 台账与批次 gate 承担，本单以「非注释行 sha256 相同」证明行为零变化。
- **隔离**：只读 `origin/develop` blob 与当前工作树；证据只写 `docs/evidence/3059/`；临时目录用 `tmp/`；重命令（`go build` / `go test`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条取锁。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `public.go:101` 的舍入口径主张 | 「`ROUND(x, 2)` 对齐前端 `Number(raw.toFixed(2))`」 | 「十进制 half-up 保留 2 位（PG `ROUND(numeric, 2)`），与 `pricing.js::roundYuanHalfUpTwo` 同口径；禁止双精度缩放/舍入」 | D1（`docs/spec/api/api.md` §5.1.1.1） |
| F2 | `public.go:126` 的稳定序主张 | 「对齐前端 `stableKey` 的 `''`」（拼接键 + 弯引号） | 「稳定序 = `(sn, id)` 两列元组，`sn` 为 NULL/空串时按空字符串处理，与 `homeSort.js::stableTuple` 一致；禁止拼接」 | D2（#3047 规范 + #3056） |
| F3 | SQL 表达式与排序表达式 | 现状 | **逐字不变**（`NONCOMMENT_IDENTICAL=1` 锁定） | 本单 D1 |
| F4 | 既有测试（`TestPublicInstrumentsPriceSort3047` 及 page-smoke `homeSort`） | 全绿 | **一条不改、期望值不变** | 本单 D5 |
| F5 | `docs/spec/api/api.md` §5.1.1.1 与前端 helper | 已是 D1/D2 口径 | **不改**（本单以之为权威源，避免口径漂移） | 本单 D2 |
| F6 | 改后 doc comment 的字符形态（Rev 2 新增） | Rev 1 期望「`''` 字面出现在注释里」 | **不再要求 ASCII 引号**：`sn` 为空串的语义用文字「空字符串」表达；全文弯引号 0 命中 + `gofmt -l` 为空 | D9（gofmt 归一化） |

### 3. 变更点（逐项，含验证方式）

- **B1 `backend/handlers/public.go:101` 单行替换**（只换这一行，保留其上下两行注释）
  新行：`// 展示价/排序价是同一个值：十进制 half-up 保留 2 位（PG ROUND(numeric, 2) 语义），与前端 pricing.js::roundYuanHalfUpTwo 同口径；禁止按双精度缩放/舍入（1.005 会得 1.00，与 PG 的 1.01 分叉）。`
  验证：R1（`TOFIX_REFS=0`、`HALFUP_AUTHORITY=1`、`BASE_TOFIX_REFS=1`）。
- **B2 `backend/handlers/public.go:126` 单行替换**（只换这一行，保留其上下两行注释；**Rev 2 定稿措辞，不含任何 ASCII 引号**）
  新行：`// 稳定序 = (sn, id) 两列元组：sn 为 NULL/空串时按空字符串参与比较（与前端 homeSort.js::stableTuple 一致）；禁止「sn+id」拼接比较（SN-1/SN-10 会反序）。`
  验证：R1（`STABLEKEY_REFS=0`、`TUPLE_AUTHORITY=1`、`CURLY_QUOTE_REFS=0`、`GOFMT_CLEAN=1`、`BASE_STABLEKEY_REFS=1`、`BASE_CURLY_QUOTE_REFS=1`）。
- **B3 `scripts/verify-3059.sh`（新增，单一入口 `all`）**
  - 按 #3046 约定：`. scripts/verify-lib.sh`；首行 `verify_lib_provenance 3059`；token 只经 `verify_lib_emit` 输出（`NAME=<整数>`）；末行 `verify_lib_finish 3059`（自动与合同对账 + `RESULT:` 行）。
  - `BASE="${BASE_REF:-$(git merge-base origin/develop HEAD)}"`；取不到 baseline → `exit 2`。
  - 静态段：`TOFIX_REFS`/`STABLEKEY_REFS`（工作树 `grep -cE`）；`CURLY_QUOTE_REFS`（工作树 `grep -cP '[\x{201C}\x{201D}]'`，含弯引号的**行数**，期望 0）；`HALFUP_AUTHORITY`（同一行同时出现 `roundYuanHalfUpTwo` 与 `ROUND(numeric, 2)`）；`TUPLE_AUTHORITY`（同一行同时出现 `(sn, id)` 与 `stableTuple`）；`BASE_*` 四个 token（`BASE_TOFIX_REFS`/`BASE_STABLEKEY_REFS`/`BASE_CURLY_QUOTE_REFS`/`BASE_AUTHORITY_HITS`）用 `git show "$BASE:backend/handlers/public.go"` 的**同一检测式**算出。
  - 结构性段：`NONCOMMENT_IDENTICAL`（`git show "$BASE:..."` 与工作树各自 `grep -vE '^[[:space:]]*//' | sha256sum` 相等）；`COMMENT_LINES_CHANGED`（`git diff -U0 "$BASE" -- backend/handlers/public.go` 中 `^\+[[:space:]]*//` 的行数）。
  - 编译段：`cd backend && go build ./...`（经 `heavy-run.sh`）→ `BUILD_EXIT`；`cd backend && go test ./handlers -run '^$' -count=1`（包编译冒烟，经 `heavy-run.sh`）→ `HANDLERS_COMPILE_EXIT`；`gofmt -l backend/handlers/public.go` 无输出 → `GOFMT_CLEAN`。
  - artifact 内每行 `go test` 必须自带 `-run`（P20 反向校验：产物里不许出现本地全量痕迹）。
  - 验证：R1（14 token 全为期望值 + `RESULT: PASS`）。
- **B4 证据与总结（`docs/evidence/3059/`）**：`plan.md`（本计划快照，Rev 2）、`R1-verification.txt`、`evidence.json`、`work-summary.md`、`changed-files.txt`、`pre-ready-3059.json`。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| B1+B2 两处注释回到 D1/D2 口径（旧标识符 0 命中、权威名 1 命中、弯引号 0 命中） | `backend/handlers/public.go` | `bash scripts/verify-3059.sh all`（静态段） | 修后 HEAD；`BASE=$(git merge-base origin/develop HEAD)` | linux + bash（静态核对） | `TOFIX_REFS=0`、`STABLEKEY_REFS=0`、`CURLY_QUOTE_REFS=0`、`HALFUP_AUTHORITY=1`、`TUPLE_AUTHORITY=1`、`COMMENT_LINES_CHANGED=2`；修前基线自证 `BASE_TOFIX_REFS=1`、`BASE_STABLEKEY_REFS=1`、`BASE_CURLY_QUOTE_REFS=1`、`BASE_AUTHORITY_HITS=0` | R1（`docs/evidence/3059/R1-verification.txt` 静态段） |
| B3 非注释行逐字不变 + 编译/包编译冒烟 + gofmt 干净（注释-only 的运行时侧证据） | `backend/handlers/public.go` | `bash scripts/verify-3059.sh all`（编译段，内部 `cd backend` 后跑构建与 `-run '^$'` 编译冒烟） | 修后 HEAD | linux + Go（toolchain 随 `backend/go.mod`） | `NONCOMMENT_IDENTICAL=1`、`BUILD_EXIT=0`、`HANDLERS_COMPILE_EXIT=0`、`GOFMT_CLEAN=1` | R1（`docs/evidence/3059/R1-verification.txt` 编译段） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3059.sh all > docs/evidence/3059/R1-verification.txt` | `docs/evidence/3059/R1-verification.txt` | exit 0；首行 provenance；静态段含 `TOFIX_REFS=0`、`STABLEKEY_REFS=0`、`CURLY_QUOTE_REFS=0`、`HALFUP_AUTHORITY=1`、`TUPLE_AUTHORITY=1`、`COMMENT_LINES_CHANGED=2`、`BASE_TOFIX_REFS=1`、`BASE_STABLEKEY_REFS=1`、`BASE_CURLY_QUOTE_REFS=1`、`BASE_AUTHORITY_HITS=0`；编译段含 `NONCOMMENT_IDENTICAL=1`、`BUILD_EXIT=0`、`HANDLERS_COMPILE_EXIT=0`、`GOFMT_CLEAN=1`；末行 `RESULT: PASS` | 14 token 全为期望值 | 未改注释（修前 blob）→ `TOFIX_REFS=1`/`STABLEKEY_REFS=1`/`CURLY_QUOTE_REFS=1`/`HALFUP_AUTHORITY=0`/`TUPLE_AUTHORITY=0` 判红；改写注释时顺带动了 SQL（如去掉 `ROUND`）→ `NONCOMMENT_IDENTICAL=0` 判红；新注释仍写 `toFixed`/`stableKey` 字面 → 对应 `*_REFS=1` 判红；新注释写回 ASCII `''`（gofmt 归一化为 `”`）→ `CURLY_QUOTE_REFS=1` 且 `GOFMT_CLEAN=0` 双红；顺带改相邻注释块 → `COMMENT_LINES_CHANGED≠2` 判红；代码被改坏 → `BUILD_EXIT≠0` | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 静态段（注释口径） | 工作树 `backend/handlers/public.go` 修后版 + `BASE` 上的修前 blob（`git show "$BASE:backend/handlers/public.go"`，同文件同一检测式） | `bash scripts/verify-3059.sh all` | `docs/evidence/3059/R1-verification.txt` | `TOFIX_REFS=0`、`STABLEKEY_REFS=0`、`CURLY_QUOTE_REFS=0`、`HALFUP_AUTHORITY=1`、`TUPLE_AUTHORITY=1`、`COMMENT_LINES_CHANGED=2`、`BASE_TOFIX_REFS=1`、`BASE_STABLEKEY_REFS=1`、`BASE_CURLY_QUOTE_REFS=1`、`BASE_AUTHORITY_HITS=0`、`RESULT: PASS` | 修前 blob 直接作为「未改」反例：`TOFIX_REFS=1` 且 `HALFUP_AUTHORITY=0`；把新注释写成「不得用 `toFixed`」→ `TOFIX_REFS=1` 判红；只改一处 → `COMMENT_LINES_CHANGED=1` 判红；新注释写回 ASCII `''` → `CURLY_QUOTE_REFS=1` + `GOFMT_CLEAN=0` 判红 |
| R1 编译段（零行为变化） | 同一对 blob 的「非注释行」集合（`grep -vE '^[[:space:]]*//'` + `sha256sum`） | `bash scripts/verify-3059.sh all` | `docs/evidence/3059/R1-verification.txt` | `NONCOMMENT_IDENTICAL=1`、`BUILD_EXIT=0`、`HANDLERS_COMPILE_EXIT=0`、`GOFMT_CLEAN=1`、`RESULT: PASS` | 顺手改 SQL（去掉 `ROUND`、把元组改回拼接）→ `NONCOMMENT_IDENTICAL=0`；删掉分号/引号 → `BUILD_EXIT≠0`；把 `handlers` 包改坏 → `HANDLERS_COMPILE_EXIT≠0`；注释写回 `''`（gofmt 归一化）→ `GOFMT_CLEAN=0` |

### Assertions（G0 通用口径）

- **headers**：artifact 首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance`），第二行起为 token 段。
- **section order**：provenance → 静态段 token → 编译段 token → `RESULT: PASS|FAIL`。
- **ID set**：恰好 14 个 token（`TOFIX_REFS`/`STABLEKEY_REFS`/`CURLY_QUOTE_REFS`/`HALFUP_AUTHORITY`/`TUPLE_AUTHORITY`/`COMMENT_LINES_CHANGED`/`BASE_TOFIX_REFS`/`BASE_STABLEKEY_REFS`/`BASE_CURLY_QUOTE_REFS`/`BASE_AUTHORITY_HITS`/`NONCOMMENT_IDENTICAL`/`BUILD_EXIT`/`HANDLERS_COMPILE_EXIT`/`GOFMT_CLEAN`），**不得增删**。
- **language**：token 名全大写英文；取值只允许整数。
- **derived values**：`COMMENT_LINES_CHANGED` 由 `git diff` 实测、`NONCOMMENT_IDENTICAL` 由两侧 `sha256sum` 比较、`CURLY_QUOTE_REFS`/`BASE_CURLY_QUOTE_REFS` 由同一 `grep -cP '[\x{201C}\x{201D}]'` 实测，均不手填。
- **semantic rubric（评审角色 = Auditor）**：B1 必须同时表达「十进制 half-up」「PG `ROUND(numeric, 2)`」「前端 `roundYuanHalfUpTwo` 同口径」「禁止双精度」四点；B2 必须同时表达「`(sn, id)` 两列元组」「`sn` 为 NULL/空串时按空字符串处理」「`stableTuple` 一致」「禁止拼接」四点。**可接受例**：「十进制 half-up 保留 2 位（PG `ROUND(numeric, 2)` 语义），与 `roundYuanHalfUpTwo` 同口径」/「sn 为 NULL/空串时按空字符串参与比较（与前端 homeSort.js::stableTuple 一致）」；**拒绝例**：「与前端保持一致」（无权威源、无口径）、「对齐前端 `toFixed`」（旧口径残留）、以及任何在注释里追求 ASCII `''` 的写法（gofmt 会归一化成 `”`，等于复现本单缺陷）。
- **negative**：见 G0 各行 negative 列；负例结果必须写进 `docs/evidence/3059/evidence.json` 的 `negative_result`。

## Artifact Provenance

- 每份 artifact 首行为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，由 `scripts/verify-3059.sh` 经 `verify_lib_provenance 3059` 计算（`FIX_REF` 可覆盖，且必须是 `HEAD` 祖先）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$ （例：`1.0.6ed54145`），并写 `commit` / `dirty:false` / `plan_sha256` / `tooling_commit`。
- artifact 清单（逐项必须出现在 `### Files`）：
  - `docs/evidence/3059/R1-verification.txt` — token：`TOFIX_REFS=0`、`STABLEKEY_REFS=0`、`CURLY_QUOTE_REFS=0`、`HALFUP_AUTHORITY=1`、`TUPLE_AUTHORITY=1`、`COMMENT_LINES_CHANGED=2`、`BASE_TOFIX_REFS=1`、`BASE_STABLEKEY_REFS=1`、`BASE_CURLY_QUOTE_REFS=1`、`BASE_AUTHORITY_HITS=0`、`NONCOMMENT_IDENTICAL=1`、`BUILD_EXIT=0`、`HANDLERS_COMPILE_EXIT=0`、`GOFMT_CLEAN=1`、`RESULT: PASS`

## Core Update

无。本单不触碰 `AGENTS.md` §Core Documents 的 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`：`docs/spec/api/api.md` §5.1.1.1 已是 D1/D2 权威口径（#3056 已改），本单只把 `backend/handlers/public.go` 的注释对齐到该口径，产品行为、API 契约、SQL 语义均零变化。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 范围锁定：只改 `backend/handlers/public.go` 的两行注释（`:101`、`:126`）+ 本单脚本/证据 | Architect | 本计划接受即锁定 | 改动非注释行（SQL/函数/签名）→ `NONCOMMENT_IDENTICAL=0` + P6 changed-files 越界 → 审计 REJECT |
| D2 口径权威 = `docs/spec/api/api.md` §5.1.1.1 + #3056 D1/D2；本单**不新增口径、不改文档** | Architect | 本计划接受即锁定 | 另起一套措辞/改 §5.1.1.1 → 口径双写 → REJECT（口径唯一权威） |
| D3 新注释**不得出现** `toFixed` / `stableKey` 字面（含「不得用 …」这类引用） | Architect | 本计划接受即锁定 | 出现即 `TOFIX_REFS`/`STABLEKEY_REFS` 判红——旧名留着会被后续维护者当权威回改 |
| D4 不修改 `backend/testdata/public_instruments_price_sort.json` 里作为「旧实现对照」的 `toFixed` 注释与 `sort_modes` | Architect | 本计划接受即锁定 | 改夹具注释/序列 → 共享夹具契约抖动（#3048 正在消费） → REJECT |
| D5 不跑依赖一次性 PostgreSQL 的 `TestPublicInstrumentsPriceSort3047`；以「非注释行逐字相同 + 编译/包编译冒烟」证明零行为变化 | Architect | 本计划接受即锁定 | 本地起 PG 跑 DB 用例 → 资源/时长成本与收益不符；且排序契约证据已由 #3056 R1 + 批次 gate 持有 |
| D6 门禁范围 = local（本单静态 + 编译级），全量 `go test ./...` 由 Gate-Board #2450 波次承担 | Architect | 本计划接受即锁定 | 本地跑全量 → P20 `E_LOCAL_FULL_SUITE` FAIL |
| D7 `BASE` 语义 = `git merge-base origin/develop HEAD`（可 `BASE_REF` 覆盖），不随分支推进漂移 | Architect | 本计划接受即锁定 | 直接把 `origin/develop` 硬编码为 base → 合并 develop 后基线漂移、`NONCOMMENT_IDENTICAL` 失真 |
| D8 不改 #3056 的 `docs/evidence/3056/*` 与 `docs/evidence/3047/*` 历史台账（`historical_baseline` 保留原样） | Architect | 本计划接受即锁定 | 改写他人台账 = 用证据迁就语义 → REJECT |
| D9 doc comment 内**不得出现 ASCII 引号字面**（`''` / `"` / 反引号成对引用）：gofmt ≥1.19 会把 `''` 归一化为 `”`。B2 用「空字符串」表达语义，`CURLY_QUOTE_REFS=0` + `GOFMT_CLEAN=1` 双断言守卫 | Architect | 本计划接受即锁定（Rev 2 裁定，采纳 Escalation Packet 方案 A） | 回退到 `''` 措辞 → `gofmt -l` 命中 → `GOFMT_CLEAN=0`；提交 gofmt 归一化后的 `”` → `CURLY_QUOTE_REFS=1` → 均判红（等价于复现本单缺陷） |
| D10 token 集合以本计划为准（14 个，Rev 2 由 12 扩至 14）；`scripts/verify-3059.sh` 与 `docs/evidence/3059/evidence.json` 必须由 `scripts/contract-tokens.sh --plan docs/evidence/3059/plan.md --checklist` 取 token，不得手写 | Architect | 本计划接受即锁定 | 手写 token 与合同漂移 → `MISS:`/`VALUE_MISMATCH:` 判红（`verify_lib_finish` 对账） |

## Out of Scope

- 不改 `backend/handlers/public.go` 的任何非注释行（`publicInstrumentDisplayPriceYuanSQL`、`publicInstrumentPriceClassSQL`、`publicInstrumentPriceSortOrderSQL`、`normalizePublicInstrumentSort`、handler 主体）。
- 不改 `docs/spec/api/api.md`（§5.1.1.1 已是权威口径）与其它核心文档；不改 `AGENTS.md`。
- 不改 `frontend-mobile/src/utils/{pricing.js,homeSort.js}` 与 `frontend-mobile/scripts/page-smoke/home-sort.test.jsx`（#3056 已收口；JS 注释不受 gofmt 约束，其 `''` 保持原样）。
- 不改 `backend/testdata/public_instruments_price_sort.json`（含其 `toFixed` 对照注释、`sort_modes`、`fixture_version`）。
- 不改 `backend/handlers/public_instruments_sort_3047_test.go` 及任何既有断言。
- 不改 #3056 / #3047 的 `docs/evidence/*` 历史台账。
- 不新增排序参数/端点，不做 API 契约变更；不引入新的「排序口径」文档段落。
- 不跑全量 `go test ./...` / 前端构建 / weapp 构建（Gate-Board #2450 波次）。

## Dependencies

无

### Files

- `backend/handlers/public.go`
- `scripts/verify-3059.sh`
- `docs/evidence/3059/plan.md`
- `docs/evidence/3059/R1-verification.txt`
- `docs/evidence/3059/evidence.json`
- `docs/evidence/3059/work-summary.md`
- `docs/evidence/3059/changed-files.txt`
- `docs/evidence/3059/pre-ready-3059.json`

### Workload

- Size: S
- Basis: 1 个产品文件（2 行注释，其中 B2 措辞按 Rev 2 定稿）+ 1 个证据脚本（单一入口，14 token）+ 1 条证据行 + 8 个文件（含计划/总结/gate 产物）；无 migration、无 API/DB 变更、无跨仓依赖
- Confidence: high

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3059.sh all`（分钟级：4 次 `grep`/`sha256sum` + `go build ./...` + `handlers` 包编译冒烟 + `gofmt -l`）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3059 --summary-file docs/evidence/3059/work-summary.md --changed-files docs/evidence/3059/changed-files.txt --evidence-file docs/evidence/3059/evidence.json --report docs/evidence/3059/pre-ready-3059.json`
- 全量：由 Gate-Board #2450 波次重跑 `go test ./...` 承担（本单不本地跑全量）。

*Model: DeepSeek V4.1 Flash 1017*

