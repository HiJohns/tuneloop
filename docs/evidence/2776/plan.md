## Accepted Plan — #2776 端点存在性校验器（`main.go` 权威）+ AGENTS 计划层端点表规则（父 #2772 / 子 A）

### 0. 结论与范围

父 Issue #2772 的根因是「端点的唯一权威（`backend/main.go` 注册）没有可执行检查」：计划与单据按 handler 名臆造路径（偏差表 14 条，实测全部不存在）。本单交付**唯一校验器 + 计划层规则 + 现状基线快照**，供子 B（api.md 补全/阈值）与工作流仓库（HiJohns/opencode#297）消费。

**交付物**

1. `scripts/api-endpoint-check.sh`（4 个模式，全部只读）
   - `--extract`：从 `backend/main.go` 提取归一化注册表 `METHOD /api/path`（去重排序 + `TOTAL=<n>`）；
   - `--check <file>`：从任意 Markdown/文本中抽取端点引用（反引号 `` `METHOD /api/...` `` 与表格单元格裸写），逐条比对注册表；未知端点 → `UNKNOWN_ENDPOINT: <METHOD> <path> (line <n>)` + **exit 1**；
   - `--coverage [--doc <file>] [--json]`：apidoc 口径覆盖（`covered/missing/stale/total/pct`），**只报告不判定**（阈值属子 B）；
   - `--main-go <path>` / `--doc <path>`：夹具注入（测试用，默认指向真实仓库文件）。
2. `scripts/tests/test_api_endpoint_check.sh`：bash 夹具矩阵（方法不匹配、路径不存在、参数占位归一、`/api/users` vs `/api/users/me` 精确、query 剔除、fenced/表格两种抽取、`--coverage` 计数与 JSON 可解析、负例必判红）。
3. `AGENTS.md` 新增「计划 / 单据的端点表」规则：端点必须写 `METHOD /api/...`，来源附 `bash scripts/api-endpoint-check.sh --extract`；禁止按 handler 名臆造（附本次 14 条偏差示例）。
4. `docs/spec/api/coverage-baseline.json`：本单落地时用 `--coverage --json` 采集的**现状快照**（`apidoc` + `captured_at` + `captured_commit`），子 B 在此基础上升高。

**明确不做**：不改 `docs/spec/api/api.md`（子 B）、不改 `plan-lint`/`ops-followup`（外部 HiJohns/opencode#297）、不设覆盖率阈值判定（子 B）、不修 482 条路由中的任何一条。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 注册表权威 | 路由在 `backend/main.go` 以 `GET/POST/PUT/DELETE/PATCH("...")` 注册，分组前缀 `/api`（见既有 `scripts/api-coverage.sh` 的 `extract_routes()` 同一口径） |
| 注册数量 | `grep -oE '(GET\|POST\|PUT\|DELETE\|PATCH)\("[^"]+"' backend/main.go \| sort -u` → **482** 条 |
| 参数占位形态 | 路由内为 `:id` / `:uid` / `*storage_key`；文档里常见 `{id}` / `<id>` / `:id` → 必须统一归一为 `:id`，否则同一端点被判「未知」 |
| 偏差基线 | 父 Issue 偏差表 14 条（`/merchant/discount-policies`、`/merchant/users/:id/points`、`/addresses`、`/leases` …）**逐条实测均不在注册表**（`grep -E "^METHOD /api<path>$"` 全 miss）→ 可作负例夹具 |
| 抽取风险（误报） | 裸写路径抽取可能把「说明性旧路径」当端点 → `--check` 只用于**要求表/计划**；文档漂移由 `--coverage` 的 `stale` 计数报告（§D3） |
| 输入损坏拒绝 | `--main-go` 文件不存在/0 路由 → **exit 2**（`E_MAIN_GO_INVALID`）；`--check` 目标文件不存在 → exit 2；`--coverage --doc` 缺失 → exit 2 |
| 工具依赖 | `bash` + `awk/sed/grep` + `jq`（仓库已有脚本使用 jq；`shellcheck` **未安装**，本单只用 `bash -n`） |
| 子单接口 | 子 B（#2777）消费 `--check` 与 `--coverage --json`；本单**冻结**这两个输出契约（见 §3.1） |
| 重命令 | 单测与全仓扫描均为秒级 bash；无 Go/前端构建 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `AGENTS.md`（无对应规则） | 只说「前端 API 调用需核对后端端点」，对**计划/单据**无要求 | 新增硬规则：计划/单据端点必须 `METHOD /api/...`，附 `--extract` 来源；handler 名不得直接翻译成路径 | 本 Issue 根因：计划层没有可核对来源 |
| `scripts/api-coverage.sh` | 唯一的路由提取实现（内联 `grep/sed`） | **保持不动**（本单不重构它；子 B 扩展其开关） | 避免本单与子 B 交叉改同一文件 |
| 既有 14 条偏差路径（父 Issue 表） | 无自动检出 | `--check` 逐条判 `UNKNOWN` + exit 1 | 负例必须可机器证明 |

**合计翻转既有测试断言：0 处**（新增能力；不触碰既有脚本行为）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `AGENTS.md`（父级通用规则，non-core 段「Repo-Local Verification Gotchas」之后新增小节「Endpoint Table Rule（计划 / 单据）」） | 无该规则 | 新增：① 计划与跟踪单中出现的每个端点必须写 `METHOD /api/...`；② 来源必须附 `bash scripts/api-endpoint-check.sh --extract \| tail -1`（`TOTAL=<n>`）与 `--check` 结果；③ 禁止按 handler 名臆造（附本次 14 条偏差）；④ `/work` 交付说明须贴 `--check` 的 `UNKNOWN=0` | tuneloop 的 AGENTS.md 是项目宪法，规则必须可被评审直接引用 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 `scripts/api-endpoint-check.sh`（新增，接口冻结）

```
bash scripts/api-endpoint-check.sh --extract [--main-go <path>]
  → 每行 "METHOD /api/path"（排序去重）；末行 "TOTAL=<n>"

bash scripts/api-endpoint-check.sh --check <file> [--main-go <path>] [--quiet]
  → 命中："OK: METHOD /api/path"
    miss："UNKNOWN_ENDPOINT: METHOD /api/path (line N)"
    末行："OK=<n> UNKNOWN=<m> TOTAL=<n>"
  → exit 0（无 unknown）/ 1（有 unknown）/ 2（参数或输入不可用）

bash scripts/api-endpoint-check.sh --coverage [--doc <path>] [--main-go <path>] [--json]
  → 文本："COVERED=<n> MISSING=<n> STALE=<n> TOTAL=<n> PCT=<x>"
  → JSON：{"covered":n,"missing":n,"stale":n,"total":n,"pct":x}
  → 恒 exit 0（报告模式）；输入不可用 → 2
```

- **归一化**（唯一实现，脚本内 `normalize_path`）：去 query；`{x}`/`<x>`/`:x`/`*x` → `:id`；确保 `/api` 前缀（main.go 为分组相对路径）。
- **抽取规则**：反引号内 `METHOD /api/...`；表格单元格中 `METHOD /api/...`（`|` 分隔）；忽略 `~~`/`已下线`/`已废弃` 行尾标记的引用？**不忽略**（D3：离线端点不应以可复制路径出现；需要豁免时由调用方删除该行）。
- **验证**：R1（extract）、R2（check 矩阵）、R3（coverage）、R4（14 条偏差负例）。

### 3.2 `scripts/tests/test_api_endpoint_check.sh`（新增）

夹具目录 `scripts/tests/fixtures/api-endpoint-check/`：
- `main.go.fixture`（含 GET/POST/PUT/DELETE + `:id` + `*storage_key` + 前缀分组陷阱，如 `GET("/users")` 与 `GET("/users/me")`）；
- `doc-good.md`、`doc-method-mismatch.md`、`doc-unknown.md`、`doc-query.md`、`doc-brace-param.md`。
- 断言：extract 数量与内容；check 的 exit code 与逐条输出；`/api/users` 不会被 `/api/users/me` 误放行；`?x=1` 剔除；`{id}` 归一；`--coverage --json` 可 `jq` 解析且 `covered+missing=total`。
- 负例：`doc-unknown.md` 必须 exit 1（若实现漏检 → 测试失败）。
- **验证**：R2/R3 的 `TESTS_EXIT=0`。

### 3.3 `AGENTS.md` 规则

在「Repo-Local Verification Gotchas」之后新增小节（中文，附命令与 14 条偏差示例），并在「前后端集成审核清单」里加一行交叉引用。

- **验证**：R5（静态 token：小节标题、命令、偏差示例计数）。

### 3.4 基线快照

`docs/spec/api/coverage-baseline.json`：

```json
{ "apidoc": { "covered": 0, "missing": 0, "stale": 0, "total": 0, "pct": 0 }, "captured_at": "<date>", "captured_commit": "<sha>" }
```

> 数值由本单执行 `--coverage --json` **实测**写入（计划不锁定具体数，只锁定 `total=482`、`covered+missing=total`、`stale>0`（现状存在漂移））；子 B 补全后上调。

- **验证**：R3 的 `BASELINE_WRITTEN=1` + `jq` 可解析 + `total=482`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 注册表提取与归一化 | `scripts/api-endpoint-check.sh` | `bash scripts/api-endpoint-check.sh --extract` | 真实 `backend/main.go` | bash | 末行 `TOTAL=482`；行格式 `METHOD /api/path`；`:id` 归一（`*storage_key` → `:id`）；无 `/api/api` 双前缀 | R1 |
| R2 `--check` 判定矩阵（正/负） | `scripts/api-endpoint-check.sh`、`scripts/tests/test_api_endpoint_check.sh` | `bash scripts/verify-2776.sh r2` | 夹具 5 份文档 + 真实 14 条偏差 | bash | `GOOD_EXIT=0`、`METHOD_MISMATCH_EXIT=1`、`UNKNOWN_EXIT=1`、`QUERY_STRIPPED=1`、`BRACE_PARAM_NORMALIZED=1`、`USERS_ME_EXACT=1`、`TESTS_EXIT=0` | R2 |
| R3 `--coverage` 口径与基线快照 | `scripts/api-endpoint-check.sh`、`docs/spec/api/coverage-baseline.json` | `bash scripts/verify-2776.sh r3` | 真实 `api.md` + `main.go` | bash | `COVERED_GT_0=1`、`SUM_OK=1`（`covered+missing=total=482`）、`STALE_GT_0=1`、`JSON_PARSE_OK=1`、`BASELINE_WRITTEN=1` | R3 |
| R4 父 Issue 偏差表 14 条全部判红 | `scripts/verify-2776.sh`（内嵌夹具） | `bash scripts/verify-2776.sh r4` | 14 条错误路径（父 Issue 表） | bash | `DEVIATION_ROWS=14`、`DEVIATION_UNKNOWN=14`、`DEVIATION_EXIT=1` | R4 |
| R5 AGENTS 计划层规则 | `AGENTS.md` | `bash scripts/verify-2776.sh r5` | 修后 AGENTS.md | 文档 | `RULE_SECTION=1`、`RULE_EXTRACT_CMD=1`、`RULE_FORBID_GUESS=1`、`DEVIATION_SAMPLES=14`、`BASH_SYNTAX_OK=1` | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `backend/main.go`（482 注册） | `scripts/api-endpoint-check.sh --extract` | `docs/evidence/2776/R1-extract.txt` | 首行 provenance；末行 `TOTAL=482`；行数-1 = 482；每行匹配 `^[A-Z]+ /api/`；`/api/v1/...` 等 IAM 代理路由正常保留；无 `//` 双斜杠 | 计数与 `grep -oE '(GET\|POST\|PUT\|DELETE\|PATCH)\("[^"]+"' backend/main.go \| sort -u \| wc -l` 不一致；归一把 `:uid` 弄丢（出现 `/:uid`）→ FAIL |
| R2 | 夹具：`main.go.fixture`（含 `GET /users`、`GET /users/me`、`PUT /instruments/:id/media/:id`、`DELETE /instruments/media/key/*storage_key`）+ 5 份文档夹具 | `--check`（生产入口） | `docs/evidence/2776/R2-check.txt` | 5 组 token 全为期望值；逐条 `OK:`/`UNKNOWN_ENDPOINT:` 明细；`TESTS_EXIT=0` | 方法不匹配仍 exit 0（`METHOD_MISMATCH_EXIT` 不为 1）；`/api/users` 被 `/api/users/me` 放行（`USERS_ME_EXACT` 不为 1）；`?page=1` 未剔除 → FAIL |
| R3 | 真实 `docs/spec/api/api.md`（366 条文档端点）+ `backend/main.go` | `--coverage --json` | `docs/evidence/2776/R3-coverage.txt` | `jq` 可解析；`covered+missing=total=482`；`stale>0`（现状存在漂移）；基线文件写入且 `total=482` | JSON 不可解析；`covered+missing≠total`；`stale=0`（说明抽取失效，文档确有 14+ 条已下线路径）→ FAIL |
| R4 | 父 Issue「附：本次实测的路径偏差基线」14 条 | `bash scripts/verify-2776.sh r4` | `docs/evidence/2776/R4-deviation.txt` | `DEVIATION_ROWS=14`、`DEVIATION_UNKNOWN=14`、`DEVIATION_EXIT=1`；逐条打印 `UNKNOWN_ENDPOINT` | 任一条被放行（`DEVIATION_UNKNOWN<14`）或 exit 0 → FAIL |
| R5 | 修后 `AGENTS.md` | `bash scripts/verify-2776.sh r5` | `docs/evidence/2776/R5-rule.txt` | 4 个规则 token + `BASH_SYNTAX_OK=1`（`bash -n scripts/api-endpoint-check.sh`） | 规则缺失/未写提取命令/未写禁止臆造/偏差示例不足 14 → FAIL |

### Assertions（G0 通用口径）

- **headers**：5 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位> # dirty=false`；`commit` = 本单 `fix(issue-2776)` 提交；`evidence.json` 三者一致（P14）。
- **title/section order**：R4 先打印 14 条 `UNKNOWN_ENDPOINT` 再打印汇总 token；R2 段序 `GOOD/METHOD_MISMATCH/UNKNOWN/QUERY/BRACE/USERS_ME`。
- **row count**：R1 端点行数 = 482；R4 明细行数 = 14。
- **ID set**：R3 `stale` 必须 `> 0`（当前文档确有已下线路径，见 §12.6/§12.7）；若为 0 说明抽取 bug。
- **language**：token 名全大写英文；端点行一律 `METHOD /api/...`。
- **derived values**：`covered/missing/stale` 由集合差计算，不由断言文本推断。
- **negative**：见 G0 各行 negative 列。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 计划里编造端点路径 | 人工分析 | 没有可执行的存在性检查 | 无 | 全部新计划 | 工具 | 偏差 14/14 判红 | R4 常驻 |
| handler 名直接翻译成路径 | 照抄函数名 | 计划层无来源要求 | 无 | 全部单据 | 文档规则 | R5 `RULE_FORBID_GUESS=1` | AGENTS 规则 |
| 参数占位写法不同被判未知 | `{id}` / `<id>` / `:id` / `*key` | 未归一 | 无 | 全部带参端点 | 工具 | `BRACE_PARAM_NORMALIZED=1` | R2 |
| 前缀相同端点互相放行 | `/users` vs `/users/me` | 用子串匹配 | 无 | 全部嵌套路由 | 工具 | `USERS_ME_EXACT=1` | R2 |
| query 干扰匹配 | `/orders?page=1` | 未剔除 | 无 | 全部列表端点 | 工具 | `QUERY_STRIPPED=1` | R2 |
| 文档漂移无人知 | 端点下线/新增 | 无覆盖率口径 | 无 | api.md 全量 | 工具 | `STALE_GT_0=1` | R3 + 子 B 阈值 |
| 提取口径两套 | 另写一个 grep | 无唯一实现 | 无 | `api-coverage.sh` | 工具 | `TOTAL=482` 与既有脚本一致 | D2 锁定唯一实现 |
| 脚本参数错静默成功 | 传错 `--main-go` | 缺少输入校验 | 无 | 全部模式 | 工具 | exit 2 | R2/§1 |
| 抽取把说明文字当端点 | 文档里叙述旧路径 | 裸写抽取边界 | 无 | api.md | 工具 | `stale` 计数可见（非静默） | R3 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 路由权威 = `backend/main.go`；本单**不**解析 router 包装（`r.Group` 前缀固定 `/api`，与既有 `api-coverage.sh` 同口径） | Architect | 本计划接受即锁定 | 若引入动态前缀解析，需同步改 `api-coverage.sh`（越出本单） |
| D2 归一化与抽取**唯一实现**在 `scripts/api-endpoint-check.sh`；子 B 与工作流仓库只消费，不得复制 | Architect | 本计划接受即锁定 | 多套实现会出现「检查器说对/文档说错」分裂 |
| D3 `--check` **不**自动豁免「已下线/已废弃」标记：文档不应保留可复制路径（子 B 负责清理）；需要说明历史路径时用纯文本并放在 `--check` 目标文件之外 | Architect | 本计划接受即锁定 | 若自动豁免，孤儿路径可永久留在文档里（正是本 Issue 要消灭的形态） |
| D4 `--coverage` 只报告不判定；阈值与基线比较归子 B（#2777） | Architect | 本计划接受即锁定 | 本单加阈值会与子 B 的基线更新顺序冲突 |
| D5 基线快照数值以实测为准（计划只锁不变式），`captured_commit` 必须是本单 fix 提交 | Architect | 本计划接受即锁定 | 硬编码估算会与实测漂移 |
| D6 不改 `scripts/api-coverage.sh`（子 B 扩展）与 `docs/spec/api/api.md`（子 B 补全） | Architect | 本计划接受即锁定 | 交叉改同一文件会让两个子单冲突 |
| D7 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单无 Go/前端代码，基线由看板兜底 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若看板关闭/换波，`/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2776 --summary-file tmp/pre-ready-2776-summary.md --changed-files tmp/pre-ready-2776-changed.txt --evidence-file docs/evidence/2776/evidence.json --report docs/evidence/2776/pre-ready-2776.json`
- 行级验证：`bash scripts/verify-2776.sh r1 r2 r3 r4 r5`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担（本单零 Go 代码改动，只读 `main.go`）。
- 部署侧：无。

## Out of Scope

- `docs/spec/api/api.md` 补全与覆盖率阈值（子 B #2777）。
- `plan-lint` / `ops-followup` 接入与 `prompts/checks/api-path-check.md` 口径（工作流仓库 HiJohns/opencode#297）。
- 重构 `scripts/api-coverage.sh` 的路由提取实现（D6）。
- 全量清理 14 条偏差之外的其它漂移条目（父 Issue 验收后另立）。
- OpenAPI/机器可读 schema 生成。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2776.sh r1` | `docs/evidence/2776/R1-extract.txt` | exit 0 且含 `TOTAL=482`、`ENDPOINT_LINES=482`、`FORBIDDEN_PREFIX=0`（无 `/api/api`）、`PARAM_STAR_NORMALIZED=1` | PASS（4 项 token 全为期望值） | 计数与 `main.go` 不一致、出现双前缀/未归一参数 → FAIL | dev |
| R2 | `bash scripts/verify-2776.sh r2` | `docs/evidence/2776/R2-check.txt` | exit 0 且含 `GOOD_EXIT=0`、`METHOD_MISMATCH_EXIT=1`、`UNKNOWN_EXIT=1`、`QUERY_STRIPPED=1`、`BRACE_PARAM_NORMALIZED=1`、`USERS_ME_EXACT=1`、`TESTS_EXIT=0` | PASS（7 项 token 全为期望值） | 方法不匹配放行、前缀混淆、query 未剔除 → FAIL | dev |
| R3 | `bash scripts/verify-2776.sh r3` | `docs/evidence/2776/R3-coverage.txt` | exit 0 且含 `JSON_PARSE_OK=1`、`SUM_OK=1`、`TOTAL=482`、`COVERED_GT_0=1`、`STALE_GT_0=1`、`BASELINE_WRITTEN=1`、`BASELINE_TOTAL=482` | PASS（7 项 token 全为期望值） | JSON 不可解析、`covered+missing≠total`、`stale=0`（抽取失效）→ FAIL | dev |
| R4 | `bash scripts/verify-2776.sh r4` | `docs/evidence/2776/R4-deviation.txt` | exit 0（脚本自身成功）且含 `DEVIATION_ROWS=14`、`DEVIATION_UNKNOWN=14`、`DEVIATION_EXIT=1` | PASS（3 项 token 全为期望值） | 任一条偏差未被判红、或整体 exit 0 → FAIL | dev |
| R5 | `bash scripts/verify-2776.sh r5` | `docs/evidence/2776/R5-rule.txt` | exit 0 且含 `RULE_SECTION=1`、`RULE_EXTRACT_CMD=1`、`RULE_FORBID_GUESS=1`、`DEVIATION_SAMPLES=14`、`BASH_SYNTAX_OK=1` | PASS（5 项 token 全为期望值） | 规则缺失/示例不足/脚本语法错 → FAIL | dev |

> 说明：R4 的 `DEVIATION_EXIT=1` 是**被检查对象**的退出码（负例正确判红），`verify-2776.sh r4` 自身仍 exit 0。

### Files（变更文件清单）

- `scripts/api-endpoint-check.sh`
- `scripts/tests/test_api_endpoint_check.sh`
- `scripts/tests/fixtures/api-endpoint-check/main.go.fixture`
- `scripts/tests/fixtures/api-endpoint-check/doc-good.md`
- `scripts/tests/fixtures/api-endpoint-check/doc-method-mismatch.md`
- `scripts/tests/fixtures/api-endpoint-check/doc-unknown.md`
- `scripts/tests/fixtures/api-endpoint-check/doc-query.md`
- `scripts/tests/fixtures/api-endpoint-check/doc-brace-param.md`
- `scripts/verify-2776.sh`
- `AGENTS.md`
- `docs/spec/api/coverage-baseline.json`
- `backend/main.go`（只读：路由权威来源）
- `docs/evidence/2776/plan.md`
- `docs/evidence/2776/R1-extract.txt`
- `docs/evidence/2776/R2-check.txt`
- `docs/evidence/2776/R3-coverage.txt`
- `docs/evidence/2776/R4-deviation.txt`
- `docs/evidence/2776/R5-rule.txt`
- `docs/evidence/2776/evidence.json`
- `docs/evidence/2776/pre-ready-2776.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 真实 `main.go` 提取（计数与格式） |
| R2 | runtime | bash 夹具矩阵（exit code + 逐条明细） |
| R3 | runtime | 真实文档覆盖统计 + 基线写入（jq 解析） |
| R4 | runtime | 父 Issue 14 条偏差负例（判红） |
| R5 | static | AGENTS 规则 token + `bash -n` |

### Workload

- Size: M
- Basis: 1 个新脚本（4 模式）+ 1 个测试脚本 + 5 份夹具 + 1 个证据执行器 + AGENTS.md 规则 + 1 个基线快照 + 5 份证据产物 + evidence.json；零 Go/前端代码、零 migration
- Confidence: high（路由与文档均在仓库内可读；14 条偏差已逐条实测不存在；脚本为纯 bash）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2776/R1-extract.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2776/R2-check.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2776/R3-coverage.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2776/R4-deviation.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2776/R5-rule.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

