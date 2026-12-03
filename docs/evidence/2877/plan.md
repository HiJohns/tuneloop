## Accepted Plan — #2877 Rev.2 S1 闸门先行：口径裁定（VIOLATION 单一含义 + 88 锚点冻结基线 + 严格分支定位）

> Rev.2 起因：Developer 的 Escalation Packet（`root_cause: plan_gap`，C1–C4）指出 R2/R5 的 `VIOLATION` 语义与 §3.2/§3.4/§3.5 互斥，`UNRESOLVED` 判据与 R5 的 `UNRESOLVED=0` 互斥，`HANDWRITTEN_BIND_SITES` 的「终态 88」与「递减」互斥。本轮 Architect **重跑精确测量后重新裁定口径**，并更正了原计划/Issue 正文的启发式基线（原 40400 6 处 / 40404 1 处为**伪附**：`_ = c.ShouldBindJSON` 被错配到后续 `if err := db...` 分支）。

### 0. 本轮裁定（逐条回应 Escalation C1–C4）

| 编号 | 争议 | 裁定（本计划唯一口径） | 落地位置 |
|------|------|------------------------|----------|
| C1 | `VIOLATION` 到底是什么 | `VIOLATION` = `HANDWRITTEN_VIOLATION` = `HANDWRITTEN_MIXED` 加 `HANDWRITTEN_PURE` 加 `HANDWRITTEN_UNHANDLED`，**单一含义 = 手写未迁移站点数**（与 Issue 正文恒等式 `OK + ALLOWLISTED + VIOLATION = 88` 一致）；出口违规另设 `VIOLATION_EXIT`，两者互不复用，`--check` 对二者同时判红 | §3.3、R2、R5 |
| C2 | 分支体无 `code`（容忍型） | 不判 `UNRESOLVED`。新增第 4 类 `VIOLATION_UNHANDLED`：`_ = c.ShouldBindJSON`、裸调用、`err == nil` 才读 body、`err != nil` 分支内无响应。计入 `VIOLATION`（静默吞错必须修），`UNRESOLVED` 只保留给**解析失败** | §3.2、D4 |
| C3 | `HANDWRITTEN_BIND_SITES` 口径 | **冻结为基线锚点行数 88（不递减）**；`HANDWRITTEN_OK` 从 0 递增到 88。恒等式 `OK + ALLOWLISTED + MIXED + PURE + UNHANDLED = 88` | §3.3、D3 |
| C4 | `HANDWRITTEN_ALLOWLISTED` 命名与用途 | 命名统一为 `HANDWRITTEN_ALLOWLISTED`（消除 `ALLOWLISTED` 简写）；**保留 `BUSINESS_BRANCH_ALLOWLIST` 机制但 S1 条目为 0**（实测不存在「`err` 分支只做业务校验」的站点）；混合分支一律拆两支，业务支不再携带 `err`，因此不进入闸门视野 | §3.2、D2、F9 |

### 0.1 精确基线（`develop` @ `1163deae9`，只读实测，按 §3.1 严格定位）

| token | S1 期望值 | 说明 |
|-------|-----------|------|
| `TOTAL_BIND_SITES` | 181 | `backend/handlers/*.go`（排除 `_test.go`）中 `c.ShouldBind(JSON)?` 调用点数 |
| `BIND_SITES` | 93 | 走 `bindmsg.Message*` 出口的站点数（S1 时点；S2–S5 迁移后自然增长，不作为收敛目标） |
| `CODE_40002` | 92 | 出口中 `code=40002` |
| `VIOLATION_EXIT` | 1 | `INSTRUMENT_BATCH_IMPORT_445`：`bindmsg` + `code=40001`（归 #2878 修） |
| `HANDWRITTEN_BIND_SITES` | 88 | **冻结基线锚点行数** = `docs/ops/bind-handwritten-baseline.txt` 数据行数 |
| `HANDWRITTEN_OK` | 0 | 基线锚点中已走 `bindmsg` + `40002` + 纯 `err != nil` 条件（S2–S5 迁移后递增到 88） |
| `HANDWRITTEN_MIXED` | 23 | 条件为 `err != nil` 或业务条件（必须拆两支） |
| `HANDWRITTEN_PURE` | 57 | 纯 `err != nil`，响应但不走 `bindmsg`（或码不等于 40002） |
| `HANDWRITTEN_UNHANDLED` | 8 | 绑定错误被静默吞掉（6 处丢弃式调用 + 1 处 `err == nil` 才读 + 1 处失败即改默认值） |
| `HANDWRITTEN_ALLOWLISTED` | 0 | S1 不建豁免表（D2） |
| `HANDWRITTEN_VIOLATION` | 88 | `MIXED + PURE + UNHANDLED`（别名 `VIOLATION`，单一含义） |
| `VIOLATION` | 88 | 手写未迁移站点数；与 Issue 正文恒等式 `OK + ALLOWLISTED + VIOLATION = 88` 一致 |
| `UNRESOLVED` | 0 | 只统计解析失败（分支不闭合 / 多出口 / 无法归属） |
| `ANCHOR_COVERED` | 93 | `docs/ops/bind-exit-anchors.txt` 的 `file:func` 锚点在当前仓库全部命中 |
| `ANCHOR_MISS` | 0 | 冻结出口锚点消失数（回归） |
| `BASELINE_MISS` | 0 | 冻结手写基线锚点消失数（回归） |
| `HANDWRITTEN_NEW` | 0 | 不在基线内、非 `bindmsg` 的新增站点（新违规） |
| `SCAN_EXIT` | 1 | S1 落地时**预期红**（存量未迁移），红因只允许「真实违规」，不允许锚点漂移 |

> 与下游的一致性：`HANDWRITTEN_OK` 终态 = 88、`HANDWRITTEN_ALLOWLISTED` = 0，因此 #2882（S6）的 `HANDWRITTEN_OK + HANDWRITTEN_ALLOWLISTED = HANDWRITTEN_BIND_SITES(88)` 与 `HANDWRITTEN_OK=88` 同时成立；#2879/#2880/#2881 的 `SCOPE_ALLOWLISTED=0` 与 `UNRESOLVED=0` 也同时成立（这些单子负责把 `UNHANDLED` 8 处改成显式分支）。

## 1. Input Truth & Tool Preflight

- **Source of truth**：`backend/handlers/*.go` 的真实代码（**不是**本文档、不是 Issue 正文的数字、不是旧计划 §0）。判定口径 = `docs/spec/api/api.md` §1.3（`bindmsg` 出口一律 400 + 40002）加本计划 §3 判定表。
- **差异核对**：开工第一步必须跑 `bash scripts/scan-bind-code.sh --report`，把 `TOTAL_BIND_SITES` / `BIND_SITES` / `HANDWRITTEN_*` / `VIOLATION` 与 §0.1 逐项对齐；任一不一致 → 证据里登记差异原因（含逐条站点明细），不得静默沿用本文数字。若差异源于他人同时改 handler → 按实测重建基线，并在 Work Summary 说明。
- **损坏输入拒绝**：`backend/handlers` 不存在 → exit 2；`ShouldBind` 调用点无法定位所属分支（括号不闭合、同一站点出现多个 `err` 分支、condition 跨行无法解析）→ `UNRESOLVED` 并 exit 2，**不得**当作 0 或判绿。
- **工具盲区（必须同步写入脚本头注释与基线文件头）**：
  1. **伪附**：丢弃式调用（`_ = c.ShouldBindJSON`、裸调用）之后出现的 `if err := db...; err != nil { code 40400 }` **不是**绑定分支，禁止归属。今日实测正是这条导致原基线的「40400 共 6 处 / 40404 1 处」全部是伪附（`forwarding_session.go:166/207`、`member_invite_2114.go:329`、`order.go:770/952/1308`、`auth.go:100`）。
  2. 绑定被抽到 helper（如 `bindOrFail(c, &req)`）时，`err` 分支不在 handler 本体 → 该站点从基线消失 → `BASELINE_MISS` 判红，不猜、不自动迁移锚点。
  3. 闸门只看「是否走 `bindmsg` + 码是否 40002」；文案语义（字段称呼、scoped 同名异义）不在本单，`Message` 与 `MessageScoped` 都算合规。
  4. 只扫 `backend/handlers`（`BIND_SCAN_ROOT` 可覆盖）；`backend/internal`、`backend/services` 不在本闸范围。
  5. 多行 condition：mixed 判定必须基于 `{` 之前的**完整条件文本**（含换行），不得只看首行。
- **抽取方式**：python3 侧对每个 `ShouldBind` 调用点做括号配平定位分支体（不设固定字符窗口）；`--report` 与 `--check` 共用同一 `scan()`，保证「报告」「判红」同源。

## 2. 语义变更：被翻转 / 保持的既有断言

| # | 文件/断言 | 旧期望 | 新期望 | 理由 |
|---|-----------|--------|--------|------|
| F1 | `scripts/scan-bind-code.sh` 的 `CHECKLIST`（33 条行号锚点） | 行号失配 → `CHECKLIST_MISS` 判红（现 10/33 已漂移） | 行号清单删除；改为 `docs/ops/bind-exit-anchors.txt` 的 **93 条 `file:func` 锚点**（覆盖全部 `bindmsg` 出口，含原 33 条）；失配 → `ANCHOR_MISS` 判红 | 行号锚点在 S2–S5 每次迁移都会再漂，等于让闸门永久红（实测 `CHECKLIST_MISS_COUNT=10`） |
| F2 | `--self-test` token 集 | 只有 `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0` | 追加 `SELF_TEST_HANDWRITTEN_RED=1`、`SELF_TEST_MIXED_RED=1`、`SELF_TEST_UNHANDLED_RED=2`、`SELF_TEST_FALSE_ATTACH=0` | 闸门扩面必须有夹具级红绿实证；伪附是本轮实测缺陷，需回归夹具 |
| F3 | `--check` 红判据 | `CHECKLIST_MISS` 或 `CODE_OTHER`、`UNRESOLVED` 任一非零即红（含行号漂移） | 只允许四类红：`VIOLATION>0`、`UNRESOLVED>0`、`ANCHOR_MISS>0`、`BASELINE_MISS>0`；`HANDWRITTEN_NEW>0` 亦红。行号漂移不再参与判定 | 把「锚点漂移」与「真实违规」分开，否则绿灯含义不可判定（F3 旧口径与 F1 自相矛盾） |
| F4 | `BIND_SITES` 口径 | 只统计 `bindmsg` 出口（当前 93） | **保持不变**（93 为 S1 时点值；S2–S5 迁移后自然增长到 181），手写侧用独立 `HANDWRITTEN_*` 指标 | 避免下游 #2878–#2881 的递减基线失去参照（D4） |
| F5 | `instrument_batch_import.go:445` | 无（旧闸已判红，但语义是「出口码错」） | 固定为 `VIOLATION_EXIT=1` + `KNOWN_VIOLATION=INSTRUMENT_BATCH_IMPORT_445`，归属 **#2878** | S1 只做检测（D5） |
| F6 | `HANDWRITTEN_BIND_SITES` | 「未迁移站点实时数」，递减（原计划 §3.6 又要求「终态 88」） | **冻结为基线锚点行数 88**（不随迁移下降）；`HANDWRITTEN_OK` 从 0 递增到 88 | 解决 C3 的自相矛盾；与 #2882 的终态断言一致 |
| F7 | `VIOLATION` | 同一 token 在 R2 指「手写未迁移」、在 R5 指「出口违规」 | 单一含义 = 手写未迁移站点数（`HANDWRITTEN_VIOLATION`）；出口违规独立为 `VIOLATION_EXIT`；`--check` 对二者同时判红 | 解决 C1；与 Issue 正文恒等式 `OK + ALLOWLISTED + VIOLATION = 88` 对齐 |
| F8 | 「分支内无 `code`」 | 判 `UNRESOLVED` → exit 2 | 判 `VIOLATION_UNHANDLED`（计入 `VIOLATION`），`UNRESOLVED` 只留给解析失败 | 解决 C2；#2879/#2880/#2881 已把这 8 处列为迁移目标（不是永久豁免） |
| F9 | `BUSINESS_BRANCH_ALLOWLIST`（原 §3.4） | 由实现方按需登记业务分支豁免，规模待定 | **机制保留、条目冻结为 0**（实测不存在「`err` 分支只做业务校验」的站点）；mixed 一律拆两支，业务支不带 `err`（不进入闸门视野）；新增任意条目须 Architect 另立合同变更 | 解决 C4；非空豁免表会变成「洗白绑定失败」的入口（D2） |
| F10 | 存量分布数字 | Issue 正文 56/15/7/6/3/1、计划 §0 的 58/22 等启发式分布 | 以 §0.1 为准：`MIXED 23` / `PURE 57` / `UNHANDLED 8`（原文的 40400/40404 条目全为伪附） | 启发式窗口把 `db` 错误分支错配给丢弃式调用 |

> 说明（不改下游计划）：#2879/#2880/#2881 计划里「这 5/2 处 S1 会判 `UNRESOLVED`」的描述**被本裁定取代**——它们现在是 `HANDWRITTEN_UNHANDLED`（属于 `VIOLATION`）。三张单的断言 `UNRESOLVED=0`、`SCOPE_ALLOWLISTED=0` 仍然成立，无需改合同。

## 3. 判定口径（唯一权威，写进 `scripts/scan-bind-code.sh` 头注释）

### 3.1 分支定位（严格 locator，禁止伪附）

对每个 `c.ShouldBind(JSON)?(&x)` 站点，按下列顺序判定：

1. **内联式**：`if <err> := c.ShouldBind...; <err> != nil { ... }` → 分支体 = 该 `if` 的块。
2. **相邻式**：`<err> := c.ShouldBind...` 且**紧邻**（中间只允许空行/注释）`if <err> != nil { ... }` → 分支体 = 该块。
3. **丢弃式**：`_ = c.ShouldBind...` 或裸调用 `c.ShouldBind...` → 无分支 → `UNHANDLED`。
4. **反向式**：`if <err> := c.ShouldBind...; <err> == nil { ... }` → 无失败响应 → `UNHANDLED`。
5. 其它形态（helper 抽走、赋值与判断之间插入其它语句、条件无法闭合）→ `UNRESOLVED`（exit 2）。

**硬约束**：定位失败时**禁止**把后续任意 `if err != nil { ... }` 当成本站点的分支。此约束由 self-test 夹具 ⑥ 钉住。

### 3.2 分类表

| 分支形态 | 判定 | 计入 |
|----------|------|------|
| 走 `bindmsg.Message` 或 `MessageScoped`，`code=40002`，条件为纯 `err != nil` | `COMPLIANT_BINDMSG` | 不算违规 |
| 走 `bindmsg`，但 `code` 不是 40002 | `VIOLATION_EXIT` | `VIOLATION` |
| 未走 `bindmsg`，条件为纯 `err != nil`，分支有响应 | `VIOLATION_PURE` | `VIOLATION` |
| 条件同时含 `err != nil` 与业务字段判断 | `VIOLATION_MIXED` | `VIOLATION`（必须拆两支） |
| 绑定错误被丢弃 / 只在成功时读取 / 失败后继续执行不响应 | `VIOLATION_UNHANDLED` | `VIOLATION`（静默吞错） |
| 分支体无法定位或条件不闭合 | `UNRESOLVED` | exit 2 |

**迁移目标形态（S2–S5 共用）**：绑定失败 → `400` 加 `40002` 加 `bindmsg.Message(err)`（同名异义字段用 `MessageScoped`）；业务校验（拆分后的业务支）→ 保持修前 `code` 与 HTTP 状态，文案改中文可行动句、不点名 JSON 字段名；mixed 必须先拆两支；`UNHANDLED` 改为显式分支：`io.EOF`（未带 body）保持原默认语义，其它解析错误 `40002` 加 `bindmsg`。

### 3.3 指标与恒等式（`--report` 输出，机器可判定）

```
TOTAL_BIND_SITES=181 BIND_SITES=93 CODE_40002=92 CODE_OTHER=1
VIOLATION_EXIT=1 HANDWRITTEN_BIND_SITES=88 HANDWRITTEN_OK=0
HANDWRITTEN_MIXED=23 HANDWRITTEN_PURE=57 HANDWRITTEN_UNHANDLED=8 HANDWRITTEN_ALLOWLISTED=0
HANDWRITTEN_VIOLATION=88 VIOLATION=88 UNRESOLVED=0
ANCHOR_COVERED=93 ANCHOR_MISS=0 ANCHOR_NEW=0 BASELINE_MISS=0 HANDWRITTEN_NEW=0 ALLOWLIST_UNKNOWN=0
SCAN_EXIT=0|1|2
```

恒等式（脚本必须在自检里断言，违反 → exit 2）：

- `HANDWRITTEN_OK + HANDWRITTEN_ALLOWLISTED + HANDWRITTEN_MIXED + HANDWRITTEN_PURE + HANDWRITTEN_UNHANDLED == HANDWRITTEN_BIND_SITES`
- `VIOLATION == HANDWRITTEN_VIOLATION == HANDWRITTEN_MIXED + HANDWRITTEN_PURE + HANDWRITTEN_UNHANDLED`
- `HANDWRITTEN_OK + HANDWRITTEN_ALLOWLISTED + VIOLATION == HANDWRITTEN_BIND_SITES`
- 绿判据（S2–S5 终态）：`VIOLATION=0` 且 `VIOLATION_EXIT=0` 且 `UNRESOLVED=0` 且 `ANCHOR_MISS=0` 且 `BASELINE_MISS=0` 且 `HANDWRITTEN_NEW=0`
- `HANDWRITTEN_BIND_SITES == docs/ops/bind-handwritten-baseline.txt 的数据行数`
- `ANCHOR_COVERED == docs/ops/bind-exit-anchors.txt 的数据行数`

### 3.4 锚点与文件

- **锚点 = `file:func`**（`func` 取最近的前置 `func` 声明名）。已验证 181 个站点在该规则下**无重复**，因此锚点唯一；行号只作为 baseline 文件里的参考列，**不参与断言**。
- `docs/ops/bind-exit-anchors.txt`：93 行，`<file:func> 40002`，来自当前 `bindmsg` 出口；`ANCHOR_COVERED` 只验「存在」，码错误另计 `VIOLATION_EXIT`。
- `docs/ops/bind-handwritten-baseline.txt`：88 行，`<file:func>\t<class>\tcode=<n>\tline=<n>`（`class` 取 §3.2 的 `VIOLATION_*`），文件头写「冻结基线（#2877 S1）；终态 `HANDWRITTEN_OK=88`；S2–S5 只允许把 class 迁移为 `COMPLIANT_BINDMSG`，禁止改行集合」。
- **豁免表位置**：`BUSINESS_BRANCH_ALLOWLIST` 常量留在脚本内，S1 为**空集**（`HANDWRITTEN_ALLOWLISTED=0`）；条目必须是基线锚点（否则 `ALLOWLIST_UNKNOWN` 判红），且新增条目须 Architect 合同变更（D2）。

## 4. 实现要点（逐项，含验证方式）

- **B1 严格 locator**：实现 §3.1 五类定位；伪附路径必须显式判 `UNHANDLED`。验证：R1 夹具 ⑥（丢弃式调用后紧跟 `db` 40400 分支 → `VIOLATION_UNHANDLED`，不是 `PURE`）。
- **B2 分类与指标**：实现 §3.2/§3.3；恒等式在脚本内自检，违反 exit 2。验证：R1、R2。
- **B3 出口锚点文件化**：生成 `docs/ops/bind-exit-anchors.txt`（93 行），删除 `CHECKLIST` 常量；`ANCHOR_MISS`/`ANCHOR_NEW` 由文件与实测差集得出。验证：R3（漂移判红）、R4（真实仓库 `ANCHOR_COVERED=93`、`ANCHOR_MISS=0`）。
- **B4 baseline 落盘**：首次 `--report` 产出 `docs/ops/bind-handwritten-baseline.txt`（88 行，class 取自 §3.2；内容须与附录 A 的锚点集合逐行一致）。验证：R2（`BASELINE_DIFF=0` 加行数 88）。
- **B5 `--self-test` 扩面**：8 个夹具（①纯手写 40001 加 `err.Error()`；②`bindmsg` 加 40002 干净；③mixed 未拆；④`_ = c.ShouldBindJSON`；⑤`err == nil` 才读；⑥丢弃式调用加后续 `db` 40400 分支（伪附回归）；⑦`bindmsg` 加 `40001`（既有假出口）；⑧全干净夹具）。验证：R1。
- **B6 `--check` 语义**：只按 §3.3 的四类红判；S1 落地时 `SCAN_EXIT=1`（存量未迁移）为**预期**，并必须能证明判红来源是真实违规而非解析失败。验证：R5。
- **B7 证据执行器 `scripts/verify-2877.sh`**：`r1`..`r5` 子命令，每个只跑本行证据、断言 token、`exit 0/1`；首行 provenance（`# build=… # commit=… # dirty=false`），末行 `RESULT: PASS|FAIL`。验证：R1–R5 全部经该脚本产出。

## 5. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 闸门扩面的夹具级红绿（8 夹具，含伪附回归） | `scripts/scan-bind-code.sh`、`scripts/verify-2877.sh` | `bash scripts/verify-2877.sh r1` | 修后 HEAD 加 `tmp/` 夹具 | 仓库脚本（bash 加 python3） | `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELF_TEST_MIXED_RED=1`、`SELF_TEST_UNHANDLED_RED=2`、`SELF_TEST_FALSE_ATTACH=0`、`SELFTEST_EXIT=0` | R1 |
| R2 真实仓库基线：指标、恒等式与基线文件一致 | `scripts/scan-bind-code.sh`、`docs/ops/bind-handwritten-baseline.txt`、`scripts/verify-2877.sh` | `bash scripts/verify-2877.sh r2` | 修后 HEAD 加已提交 baseline | 仓库脚本 | `TOTAL_BIND_SITES=181`、`HANDWRITTEN_BIND_SITES=88`、`HANDWRITTEN_MIXED=23`、`HANDWRITTEN_PURE=57`、`HANDWRITTEN_UNHANDLED=8`、`HANDWRITTEN_OK=0`、`HANDWRITTEN_VIOLATION=88`、`VIOLATION=88`、`UNRESOLVED=0`、`BASELINE_DIFF=0`、`REPORT_EXIT=0` | R2 |
| R3 出口锚点漂移必须判红（负例） | `scripts/scan-bind-code.sh`、`docs/ops/bind-exit-anchors.txt`、`scripts/verify-2877.sh` | `bash scripts/verify-2877.sh r3` | 构造「锚点函数改名」夹具 | 仓库脚本 | `DRIFT_FIXTURE_ANCHOR_MISS=1`、`DRIFT_FIXTURE_EXIT=1`、`ANCHOR_DRIFT_DETECTED=1` | R3 |
| R4 基线锚点漂移必须判红（负例）加真实仓库零漂移 | `scripts/scan-bind-code.sh`、`docs/ops/bind-handwritten-baseline.txt`、`scripts/verify-2877.sh` | `bash scripts/verify-2877.sh r4` | 构造「基线函数改名」夹具，再跑修后 HEAD | 仓库脚本 | `BASELINE_DRIFT_FIXTURE_MISS=1`、`BASELINE_DRIFT_FIXTURE_EXIT=1`、`ANCHOR_COVERED=93`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`HANDWRITTEN_NEW=0` | R4 |
| R5 真实仓库 `--check` 的红必须是真实违规 | `scripts/scan-bind-code.sh`、`scripts/verify-2877.sh` | `bash scripts/verify-2877.sh r5` | 修后 HEAD | 仓库脚本 | `SCAN_EXIT=1`、`VIOLATION=88`、`VIOLATION_EXIT=1`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`KNOWN_VIOLATION=INSTRUMENT_BATCH_IMPORT_445` | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `tmp/` 下 8 个夹具包：①纯手写 40001 加 `err.Error()` ②`bindmsg` 加 40002 ③mixed 未拆 ④`_ =` 丢弃 ⑤`err == nil` 才读 ⑥丢弃式调用加后续 `db` 40400 分支 ⑦`bindmsg` 加 40001 ⑧全干净 | `bash scripts/verify-2877.sh r1` | `docs/evidence/2877/R1-self-test.txt` | provenance 首行；`SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELF_TEST_MIXED_RED=1`、`SELF_TEST_UNHANDLED_RED=2`、`SELF_TEST_FALSE_ATTACH=0`、`SELFTEST_EXIT=0`；末行 `RESULT: PASS` | 夹具 ① 判绿（`SELF_TEST_HANDWRITTEN_RED=0`）→ FAIL；夹具 ③ 判绿 → FAIL；夹具 ⑥ 被判成 `VIOLATION_PURE`（`SELF_TEST_FALSE_ATTACH>0`）→ FAIL |
| R2 | 修后 HEAD 的 `backend/handlers/*.go`（排除 `_test.go`）加已提交的 `docs/ops/bind-handwritten-baseline.txt`（88 行）与 `docs/ops/bind-exit-anchors.txt`（93 行） | `bash scripts/verify-2877.sh r2` | `docs/evidence/2877/R2-report.txt` | `TOTAL_BIND_SITES=181`、`HANDWRITTEN_BIND_SITES=88`、`HANDWRITTEN_MIXED=23`、`HANDWRITTEN_PURE=57`、`HANDWRITTEN_UNHANDLED=8`、`HANDWRITTEN_ALLOWLISTED=0`、`HANDWRITTEN_OK=0`、`HANDWRITTEN_VIOLATION=88`、`VIOLATION=88`、`UNRESOLVED=0`、`BASELINE_DIFF=0`、`REPORT_EXIT=0` | 恒等式不成立 → FAIL；baseline 行数不是 88 → FAIL；报告与 baseline 不一致 → FAIL |
| R3 | `docs/ops/bind-exit-anchors.txt` 的副本加一份把锚点函数改名的夹具 | `bash scripts/verify-2877.sh r3` | `docs/evidence/2877/R3-anchor-drift.txt` | `DRIFT_FIXTURE_ANCHOR_MISS=1`、`DRIFT_FIXTURE_EXIT=1`、`ANCHOR_DRIFT_DETECTED=1`；末行 `RESULT: PASS` | 锚点改名后仍判绿 → FAIL |
| R4 | `docs/ops/bind-handwritten-baseline.txt` 的副本加一份把基线函数改名的夹具；另跑修后 HEAD 取真实漂移 | `bash scripts/verify-2877.sh r4` | `docs/evidence/2877/R4-baseline-drift.txt` | `BASELINE_DRIFT_FIXTURE_MISS=1`、`BASELINE_DRIFT_FIXTURE_EXIT=1`、`ANCHOR_COVERED=93`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`HANDWRITTEN_NEW=0`；末行 `RESULT: PASS` | 基线改名后仍判绿 → FAIL；真实仓库出现漂移（`BASELINE_MISS>0` 或 `ANCHOR_MISS>0`）→ FAIL |
| R5 | 修后 HEAD 加已知违规站点 `INSTRUMENT_BATCH_IMPORT_445` 与 88 条基线违规 | `bash scripts/verify-2877.sh r5` | `docs/evidence/2877/R5-check-red.txt` | `SCAN_EXIT=1`、`VIOLATION=88`、`VIOLATION_EXIT=1`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`KNOWN_VIOLATION=INSTRUMENT_BATCH_IMPORT_445`；末行 `RESULT: PASS` | `UNRESOLVED>0`（解析失败当红线理由）→ FAIL；`VIOLATION=0`（本单未迁移任何 handler，若为 0 说明漏检）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2877)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；指标块在前、`*_EXIT` 在后。
- **ID set**：R3 的锚点行数等于 `docs/ops/bind-exit-anchors.txt` 的数据行数（93）；R2 的 `HANDWRITTEN_BIND_SITES` 等于 `docs/ops/bind-handwritten-baseline.txt` 的数据行数（88）。
- **language**：token 名全大写英文；值只允许整数或 `0|1` 或固定路径枚举。
- **derived values**：`HANDWRITTEN_*` 必须由扫描器真实判定得出，禁止写死；`BASELINE_DIFF` 由报告与文件逐行比较得出；`VIOLATION` 必须由分项求和得出。
- **negative**：见各行 negative 列，均以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或阻塞处理 |
|--------|--------|----------|--------------------------|
| D1 锚点由「行号」改为 `file:func`（已实测 181 站点零重名） | Architect | 本计划接受即锁定 | 行号在 S2–S5 每次迁移都会漂 → 闸门永久红，S1 无法给出可判定的绿 |
| D2 豁免机制保留但**条目冻结为 0**（`HANDWRITTEN_ALLOWLISTED=0`）；mixed 一律拆两支，业务支不带 `err` | Architect | 本计划接受即锁定 | 新增豁免等于把绑定失败洗成业务分支；确需豁免须另立合同变更（新 Issue） |
| D3 `HANDWRITTEN_BIND_SITES` 冻结为基线行数 88；`HANDWRITTEN_OK` 0 递增到 88 | Architect | 本计划接受即锁定 | 若改成实时递减，终态 88 与递减互斥（C3 原状），下游 #2882 无法断言 |
| D4 `VIOLATION` = 手写未迁移站点数（单一含义），`VIOLATION_EXIT` 单列；`UNRESOLVED` 只留给解析失败；丢弃式调用归 `VIOLATION_UNHANDLED` | Architect | 本计划接受即锁定 | 若容忍型判 `UNRESOLVED`，S1 的 `UNRESOLVED=0` 与 R5 互斥（C2 原状）；若判绿，静默吞错被永久洗白（红线） |
| D5 `instrument_batch_import.go:445` 归 #2878；S1 只登记 `VIOLATION_EXIT=1` | Architect | 本计划接受即锁定 | S1 顺手修会把 handler 改动混进闸门单，破坏「S1 只检测」边界 |
| D6 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local 加看板 #2450 | Architect 加 Owner | `#2450` 必须 OPEN 且含 `type:batch`（已核验 OPEN） | 看板关闭或换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D7 下游单的 `DELTA_HANDWRITTEN_OK` 之和按 **unique anchor** 计（文件重叠不重复计数） | Architect | 本计划接受即锁定 | #2878–#2881 的 DELTA 之和（20+15+21+33）大于 88，说明存在跨单重叠；按 unique anchor 计以避免把同一站点算两次 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2877 --summary-file tmp/pre-ready-2877-summary.md --changed-files tmp/pre-ready-2877-changed.txt --evidence-file docs/evidence/2877/evidence.json --report docs/evidence/2877/pre-ready-2877.json`
- 行级验证：`bash scripts/verify-2877.sh r1 r2 r3 r4 r5`
- 编译冒烟：`cd backend && go build ./...`（本单不改 Go 代码，仍执行以证明未破坏构建）
- 部署侧：无（只改仓库脚本与 ops 文档，不触碰预生产或生产）。

## Out of Scope

- **任何 `backend/handlers/*.go` 业务代码迁移**：归 #2878（instrument 与维修族）、#2879（身份账号族）、#2880（订单在途资产族）、#2881（重叠文件收口）。
- **`instrument_batch_import.go:445` 的 `40001` 改 `40002`**：归 #2878（D5）。
- **`docs/spec/api/api.md` 的例外段与 §5.5.1 标注**：归 #2882。
- **`backend/internal` 与 `backend/services` 的绑定分支**：本闸只扫 `backend/handlers`。
- **前端 `errorMessages.js` 与 `ERROR_CODE_MAP`**：不改。
- **`backend/bindmsg/bindmsg.go` 的字段称呼表**：唯一 owner，不改。
- **新增 CI 或 hook 挂载**：本单只交付脚本与基线，是否纳入 CI 由 Owner 另行决策。
- **业务分支豁免表条目**：本单冻结为空集（D2）；如需引入条目须另立 Issue。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2877.sh r1` | `docs/evidence/2877/R1-self-test.txt` | exit 0 且含 `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELF_TEST_MIXED_RED=1`、`SELF_TEST_UNHANDLED_RED=2`、`SELF_TEST_FALSE_ATTACH=0`、`SELFTEST_EXIT=0` | PASS（7 token） | 手写夹具判绿 / mixed 判绿 / 伪附被判成 PURE → FAIL | dev |
| R2 | `bash scripts/verify-2877.sh r2` | `docs/evidence/2877/R2-report.txt` | exit 0 且含 `TOTAL_BIND_SITES=181`、`HANDWRITTEN_BIND_SITES=88`、`HANDWRITTEN_MIXED=23`、`HANDWRITTEN_PURE=57`、`HANDWRITTEN_UNHANDLED=8`、`HANDWRITTEN_OK=0`、`HANDWRITTEN_VIOLATION=88`、`VIOLATION=88`、`UNRESOLVED=0`、`BASELINE_DIFF=0`、`REPORT_EXIT=0` | PASS（11 token） | 恒等式不成立 / baseline 行数不是 88 / 报告与文件不一致 → FAIL | dev |
| R3 | `bash scripts/verify-2877.sh r3` | `docs/evidence/2877/R3-anchor-drift.txt` | exit 0 且含 `DRIFT_FIXTURE_ANCHOR_MISS=1`、`DRIFT_FIXTURE_EXIT=1`、`ANCHOR_DRIFT_DETECTED=1` | PASS（3 token） | 锚点改名后仍判绿 → FAIL | dev |
| R4 | `bash scripts/verify-2877.sh r4` | `docs/evidence/2877/R4-baseline-drift.txt` | exit 0 且含 `BASELINE_DRIFT_FIXTURE_MISS=1`、`BASELINE_DRIFT_FIXTURE_EXIT=1`、`ANCHOR_COVERED=93`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`HANDWRITTEN_NEW=0` | PASS（6 token） | 基线改名后仍判绿 / 真实仓库出现漂移 → FAIL | dev |
| R5 | `bash scripts/verify-2877.sh r5` | `docs/evidence/2877/R5-check-red.txt` | exit 0 且含 `SCAN_EXIT=1`、`VIOLATION=88`、`VIOLATION_EXIT=1`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`KNOWN_VIOLATION=INSTRUMENT_BATCH_IMPORT_445` | PASS（7 token） | `UNRESOLVED>0` / `VIOLATION=0` → FAIL | dev |

### Files（变更文件清单）

- `scripts/scan-bind-code.sh`
- `scripts/verify-2877.sh`
- `docs/ops/bind-exit-anchors.txt`
- `docs/ops/bind-handwritten-baseline.txt`
- `docs/evidence/2877/plan.md`
- `docs/evidence/2877/R1-self-test.txt`
- `docs/evidence/2877/R2-report.txt`
- `docs/evidence/2877/R3-anchor-drift.txt`
- `docs/evidence/2877/R4-baseline-drift.txt`
- `docs/evidence/2877/R5-check-red.txt`
- `docs/evidence/2877/evidence.json`
- `docs/evidence/2877/pre-ready-2877.json`

### Workload

- Size: S
- Basis: 2 个脚本（闸门扩面与证据执行器）、2 份 ops 锚点与基线文件、5 份证据产物；无 Go 业务代码改动、无 migration、无 API 契约变更
- Confidence: high（§0.1 已在 `develop` @ `1163deae9` 用严格 locator 实测：181 站点、93 出口、88 手写锚点 = 23 mixed 加 57 pure 加 8 unhandled，锚点零重名）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2877/R1-self-test.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2877/R2-report.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2877/R3-anchor-drift.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2877/R4-baseline-drift.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2877/R5-check-red.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- #2769

说明：前置（`bindmsg` 40002 口径与 `scripts/scan-bind-code.sh`）已 `status:done` 并合入 `develop`。下游 S2–S5 与 S6 依赖本单交付的 `--report` 指标与 baseline 文件；本单不阻塞其启动。

## 附录 A：88 条冻结基线锚点（`docs/ops/bind-handwritten-baseline.txt` 内容来源）

格式：`<file:func>` 后接 class 与现码。class 是 S1 快照，S2–S5 迁移后只改 class（改为 `COMPLIANT_BINDMSG`），不改行集合。

```text
# VIOLATION_MIXED（23）
instrument_loss.go:Register
member_invite_2114.go:ApplySiteMembership
member_invite_2114.go:InviteToMerchant
member_invite_2114.go:InvitePlatformStaff
pending_order.go:CreatePendingOrder
repair.go:RejectRepair
repair.go:ReassignRepair
repair_config.go:SetRepairSetting
repair_request.go:UpdateTracking
repair_request.go:ReturnShipping
repair_service.go:Quote
repair_service.go:Receive
repair_service.go:AddLegFee
repair_service.go:Adjust
repair_service.go:Review
staff_invite.go:SendStaffInvite
technician_profile.go:SetStatus
transit_order.go:TransitOrderReceive
transit_order.go:TransitOrderRepack
user_rental.go:CalculateRental
user_staff.go:BatchDeleteUsers
user_staff.go:ResetPassword
warning.go:CreateWarning

# VIOLATION_PURE（57）
assessment.go:SubmitAssessment
audit_log.go:ExportAuditLogs
auth.go:WxLogin
auth.go:WxLoginSelect
auth.go:WxPhone
auth.go:WxPhoneCode
auth.go:Refresh
client_error.go:ClientError
confirmation_session.go:Reject
face_review.go:Review
forwarding_session.go:LastMileForwardingSession
instrument.go:CreateInstrument
instrument.go:UpdateInstrument
instrument.go:BatchUpdateInstrumentStatus
instrument.go:SortInstrument
instrument_loss.go:Restore
instrument_media.go:SetMediaDisplay
invoice.go:Submit
label.go:CreateLabel
label.go:MergeLabels
merchant_invoice.go:Reply
order.go:AdminUpdateOrder
outbound.go:ConfirmOutbound
public.go:SetHomeMenuConfig
quote.go:SubmitQuote
repair.go:AddRecord
repair_admin.go:CreateAppeal
repair_admin.go:ReviewAppeal
repair_admin.go:ForwardAppeal
repair_config.go:SetSiteShippingFee
repair_config.go:SetCheckFee
repair_request.go:AddRecord
repair_request.go:TransitProcess
repair_request.go:TransitRelay
repair_request.go:Requote
repair_service.go:Create
repair_service.go:SelectTechnician
repair_service.go:Reassign
repair_service.go:DeclineQuote
repair_service.go:Ship
repair_service.go:Dispatch
settings.go:UpsertGlobalSetting
settings.go:UpsertSetting
smtp_config.go:TestSMTPConfig
staff_invite.go:AcceptInvite
technician_profile.go:Create
technician_profile.go:Update
transit_route.go:CreateTransitRoute
transit_site_admin.go:CreateAdminTransitSite
transit_site_admin.go:UpdateAdminTransitSite
transit_site_admin.go:UpdateTransitSiteMemberRole
user.go:SyncUser
user_change_password.go:ChangePasswordSelf
user_rental.go:CreateOrder
user_rental.go:BatchCreateOrder
wechat_bind.go:ConfirmBind
wechat_bind.go:MergeBind

# VIOLATION_UNHANDLED（8）
auth.go:Callback
forwarding_session.go:ShipForwardingSession
forwarding_session.go:ReceiveForwardingSession
member_invite_2114.go:RejectInvite
order.go:PayOrder
order.go:ReturnOrder
order.go:StaffCancelOrder
user_settlement.go:ConfirmSettlement
```

> 行号不写进附录（易漂）；baseline 文件可保留 `line=<n>` 作为参考列，但不得作为断言依据。

## 附录 B：实测分布对照（供 S2–S5 核对范围）

| 分类 | 数量 | 归属 |
|------|------|------|
| `COMPLIANT_BINDMSG` | 92 | 已合规，不再迁移 |
| `VIOLATION_EXIT` | 1 | #2878（`INSTRUMENT_BATCH_IMPORT_445`） |
| `VIOLATION_MIXED` | 23 | 按文件归 #2878、#2879、#2880、#2881 |
| `VIOLATION_PURE` | 57 | 同上 |
| `VIOLATION_UNHANDLED` | 8 | #2880（forwarding 2）、#2879（member_invite 1）、#2881（order 3、auth 1、user_settlement 1） |

Model: DeepSeek V4.1 Flash 1017

