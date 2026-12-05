## Accepted Plan (Rev 2)

Issue: #3103 — [Sub-task of #2978] docs/cases/id-photos.md 门控口径同步「仅下单拦截」：清掉「未认证仍可提交订单 / 核身不设支付门槛」旧口径
Checks-Index: v1
Tags: doc
Parent: #2978

### 0. 结论（纯文档口径同步，零代码改动）

父单 #2978 的 Core Update（2026-12-04）把「强制实名」重新定义为**不能提交订单，不是不能浏览**。四个子任务 #3004 / #3005 / #3006 / #3007 已把该口径落到规格与代码（`40310` → 可关闭对话框 + 暂存订单）。唯一遗漏是 `docs/cases/id-photos.md`：它仍保留旧口径 4 处，且全文 `40310` 命中数为 **0**。

本单只做一件事：把这 4 处改写成已冻结的 as-built 口径，**不改任何产品代码、不改三份规格文档**。

Read-only 事实（analyze 阶段实测，命令可复放）：

| 事实 | 命令 | 结果 |
|---|---|---|
| 旧口径命中 | `grep -n -e 不阻断 -e 可提交订单 -e 不设支付门槛 docs/cases/id-photos.md` | 4 行（123 / 135 / 392 / 416） |
| `40310` 缺失 | `grep -c 40310 docs/cases/id-photos.md` | `0` |
| 规格已冻结 | `docs/spec/features.md:18`、`docs/spec/ui/ui.md` §2.6.2a-1 / §2.6.2b、`docs/spec/api/api.md:589-591` | 40310 + 可关闭对话框 + `pending_orders` 暂存 |
| 后端 as-built | `backend/handlers/identity_gate.go:58` `requireIdentityForOrder` | `40310` + `data.reasons ∈ {no_id_photo, not_verified}` |
| 前端 as-built | `frontend-mobile/src/pages/Checkout.jsx:451`、`frontend-mobile/src/pages-weapp/Checkout.jsx:394`、`frontend-mobile/src/utils/pendingOrderCache.js` | 结构化 40310 → 可关闭对话框 + 暂存 |

### 0.1 Rev 2 修订（plan_gap → 矩阵行首与合同行 ID 对齐）

> 来源：本 Issue 的 `## Plan Gap Escalation`（2026-12-05T09:54Z，`root_cause: plan_gap`）。

**现象**：Rev 1 的实现与证据全部达标（`contract-tokens.sh --verify` → `VERIFY: PASS`；P12 / P13 / P14 / P19 / P20 / P21 全 PASS），唯一失败项是 `pre-ready-check.sh` 的 **P2**：

```text
P2 FAIL Work Summary does not cover the matrix:; row has no status cell: C1+C2 seq: 8 门控规则改写（含五态）; row has no status cell: C3 消费点规则 1（下单拦截口径）; row has no status cell: C2+C3+C5 pending_review 可浏览不可下单 + 五态枚举; row has no status cell: 四份文档 40310 口径一致（features / ui / api / cases）; row has no status cell: C4 概览表 /checkout 行同步
```

**根因（计划层，非实现层）**：`scripts/render-report.sh` 渲染 `### Matrix n/n` 时，把矩阵每行**首列的第一个 token** 当作 `evidence.json` 的行 ID（`row_status()`）。Rev 1 首列是 `C1+C2 …` / `C3 …` / `C2+C3+C5 …` / `四份文档 …` / `C4 …`，与合同行 ID `R1`–`R5` 不同名 → 摘要渲染成 `<key> — MISSING` → P2 判红。这是矩阵命名与合同行 ID 的结构性错位，与文档改写质量、证据完整性无关。

**Rev 2 改动（仅计划层，零实现变更）**：

| 改动 | 前（Rev 1） | 后（Rev 2） |
|---|---|---|
| `### 4. Verification Matrix` 首列 | `C1+C2 …` / `C3 …` / `C2+C3+C5 …` / `四份文档 …` / `C4 …` | 以合同行 ID 开头：`R1 …` / `R2 …` / `R3 …` / `R4 …` / `R5 …`（原 `C` 编号保留在同格文本内，便于与 `### 1.` 精确改动对照） |
| 其余全部章节 | — | 逐字不变：`### 1.` 精确改动、`### 2.` Decision Lock、`### 3.` Input Truth、`### 5.` G0、`### 6.` Evidence Contract、`### 7.` Provenance、`### 8.` Files、`### 9.` Evidence Types、`### 10.` Out of Scope、`### Dependencies`、`### Workload` |

**已达成、Rev 2 无需重做的部分**（Developer 回执 + analyze 只读复核）：

| 项 | 证据 |
|---|---|
| 文档改写已落地 | fix commit `e5966f99c`（`docs/cases/id-photos.md` 4 行改为 as-built 口径），已在 `origin/issue-3103` |
| 证据已冻结 | `docs/evidence/3103/R1-legacy-zero.txt` … `R5-overview-row.txt` + `evidence.json`（5/5 `pass=true`，`commit=e5966f99c…`、`dirty=false`） |
| 红绿实证 | pre-fix（`HEAD~1` 同文件）→ R1=2 / R2=0 / R3=0,0 / R4=3 / R5=0；修后 → R1=0 / R2=1 / R3=1,1 / R4=4 / R5=1 |
| 合同对账 | `bash scripts/contract-tokens.sh --plan docs/evidence/3103/plan.md --verify` → `VERIFY_MISS=0` / `VERIFY: PASS` |
| 其余门禁 | P12 / P13 / P14 / P19 / P20 / P21 PASS；P5 = `N/A`（sub-task，全量 gate 归父/批次） |

**/work 恢复动作**：Rev 2 落地后只需按新矩阵重新渲染 Work Summary（`bash ~/.config/opencode/scripts/render-report.sh --kind work --issue 3103`）并复跑 `pre-ready-check.sh`；**不重做文档改写、不重生成证据**（artifact provenance 仍指向 `e5966f99c`，与 `evidence.json` 逐字一致）。

**P2 机械判定链（Rev 2 逐环可核）**：

1. `matrix_parser.sh --mode rows` 输出 5 行，首列首 token = `R1`…`R5`；
2. `render-report.sh` 以 `R1`…`R5` 调 `row_status()`，在 `evidence.json` 全部命中且 `pass=true` → 渲染 `- R1 … — PASS (docs/evidence/3103/R1-legacy-zero.txt)`；
3. `pre-ready-check.sh` P2 用**同一个** `matrix_parser` 取行键，在摘要中按整行键文本命中，去掉键后恰好剩一个 `PASS`（artifact 路径不含 `PASS` / `N/A` / `RISK`）→ P2 PASS。

### 1. 精确改动（逐处，替换文本即验收对象）

**C1** — `seq: 8` 的 `action`（当前 123 行）整行替换为：

```yaml
    action: 顾客下单确认页检查核身状态（警告/提示 + 跳转；页面不禁用提交按钮，提交由后端 40310 拦截）
```

**C2** — `seq: 8` 的 `rule`（当前 135 行）整行替换为（保持双引号包裹、内部不再含双引号）：

```yaml
    rule: "#3004/#3005/#3103：页面不禁用提交按钮（只给警告/提示），但未核身不能下单——提交后由后端 40310 need_identity 拦截（data.reasons ∈ {no_id_photo, not_verified}）；前端以可关闭对话框处理：先 POST /api/user/pending-orders 暂存本次表单，关闭后停留当前页、表单与暂存订单保留；pending_review 可浏览不可下单（下单/发货均须 verified）；状态五态：none / uploaded / rejected / pending_review / verified；#1807：跳转目标为编辑资料提交自拍，非人脸核身"
```

**C3** — `**消费点规则**` 第 1 项（当前 392 行）整行替换为：

```markdown
1. **订单确认页（/checkout）**：`none/uploaded/rejected` → 警告条 + 「去核身」跳转按钮；`pending_review` → 审核中提示按 `docs/spec/ui/ui.md` §2.6.2b 呈现（「实名认证审核中」）。**页面不禁用提交按钮**（≠ 下单可成功）：未核身时提交被**后端 `40310 need_identity`** 拦截（`data.reasons ∈ {no_id_photo, not_verified}`），前端以**可关闭对话框**处理（原因 + 「去实名认证」+ 先 `POST /api/user/pending-orders` 暂存本次表单），关闭后停留当前页、表单与**暂存订单**保留（`docs/spec/ui/ui.md` §2.6.2a-1「下单/支付拦截口径」、`docs/spec/api/api.md` 40310）。`pending_review` **可浏览不可下单**，下单/发货均须 `verified`
```

**C4** — 「全局审计：所有需修改的页面」表第 10 行（当前 416 行）整行替换为：

```markdown
| 10 | weapp+h5 | `/checkout` | customer | 核身警告/提示 + 跳转；提交由后端 40310 拦截（可关闭对话框 + 暂存订单） | **已实现**（#1787/#1807） |
```

**C5** — 状态枚举：`none / uploaded / rejected / pending_review / verified` 五态写入 C2 的 `rule`（原行只写 `none/uploaded/verified` 三态，缺 `rejected`/`pending_review`）。

写入约束：

- 不得在文件内再次出现 `未认证仍可提交订单`、`不设支付门槛`（连引用/反例说明也不要写进该文件）。
- 不得新增互相矛盾的表述；`不阻断提交` 只允许以「页面不禁用提交按钮（≠ 下单可成功）」形态出现，不得单独作为**业务规则**。
- 保持文件既有格式（YAML 列表 + Markdown 段落 + 表格），不新增小节标题。

### 2. Decision Lock

| 决策项 | 结论 | 依据 | 未锁定处理 |
|---|---|---|---|
| D1 口径权威 | `target_semantics`：以 `docs/spec/features.md:18` + `docs/spec/ui/ui.md` §2.6.2a-1/§2.6.2b + `docs/spec/api/api.md:589-591`（40310）为唯一权威；本文只做对齐，不保留任何 `historical_baseline` 表述 | 父单 Core Update（2026-12-04） | 若与规格冲突 → 回 Architect |
| D2 代码边界 | 零代码改动：`40310` 调用点、`VerifyWarningBar`、`pendingOrderCache`、后端 handler 全部不触碰 | #3004/#3005 已实现并审计通过 | 若实现与文档矛盾 → 单独建 Issue，不在本单改代码 |
| D3 `pending_review` UI 呈现 | 文档只引用 `ui.md` §2.6.2b 的规格呈现，不声明该提示条的实现状态；门控事实（可浏览不可下单）单独断言 | `VerifyWarningBar.jsx` 对 `pending_review` 返回 null（已知差异，属 UI 层，不在本单范围） | 若 Owner 要求文档写明实现态 → 回 Architect |
| D4 静态证据豁免 | R1–R5 为文档结构断言（`grep`/`awk` 文本断言），非 UI 渲染 → `evidence_type: static` + **Owner 豁免（UI static exemption）** | `verification-matrix.md` §9.1 | P16 仍判 UI 行 → 回 Architect |
| D5 H5/weapp 差异登记 | 本单不新增 H5 ↔ weapp 功能差异（两端早已同口径），故不触发 `docs/cases/h5-weapp-differences.md` 更新 | `AGENTS.md` §H5↔weapp 强制同步要求（仅「发现未覆盖差异」时更新） | 若发现新差异 → 先补差异文档再实现 |
| D6 selector 告警 | selector 返回 `WARN:CHECK_CAP dropped=design-doc-coverage.md`；未选中模块不读取，按 baseline 内联最小步骤执行 | `select-checks.sh --tags doc --files docs/cases/id-photos.md --list` | — |
| D7 父/批次 gate | 本单为纯文档子任务、零 go/npm 改动：P5/P15 为 N/A（sub-task）；父批次全量 gate 已由 #3007 轮次落盘（`docs/evidence/batch/2978/full-gate.txt`） | `verification-matrix.md` §9.2、`prompts/instructions.md` §7.2 Step 2.0 | 若 review 要求重跑全量 → 走 `## Verification Request`，不在本单加套件行 |

### 3. Input Truth & Tool Preflight

- **Source of truth（口径）**：`docs/spec/features.md:18`、`docs/spec/ui/ui.md` §2.6.2a-1（门控与拦截口径）/ §2.6.2b（警告条表）、`docs/spec/api/api.md:589-591`（40310 + `pending_orders`）。
- **Source of truth（实现）**：`backend/handlers/identity_gate.go`（`requireIdentityForOrder` → `40310` + `reasons`）、`frontend-mobile/src/pages/Checkout.jsx` / `pages-weapp/Checkout.jsx`（40310 → 可关闭对话框）、`frontend-mobile/src/utils/pendingOrderCache.js`（`POST /api/user/pending-orders` 暂存）。
- **差异核对（差异即本单要修的全部内容）**：
  - 123 行 `action`、135 行 `rule`、392 行消费点规则、416 行概览表 = 旧口径（「未认证仍可提交订单」「核身不设支付门槛」）；
  - 该文件 `40310` = 0 次，`可关闭对话框` = 0 次，`pending-orders` = 0 次；
  - `pending_review` 只出现在「无警告」表述中，缺「可浏览不可下单」；
  - 三份规格文档与后端实现互相一致（无冲突）→ 无需改规格。
- **损坏/冲突输入处理**：若实施时发现 `docs/spec/ui/ui.md` 与 `docs/spec/api/api.md` 对 40310 的描述不一致 → **停止**，不改本文件，回 Architect（禁止自行择一）。
- **工具预检**：`grep -c` / `awk` 文本断言（确定性、离线可复放）；`bash scripts/contract-tokens.sh --plan docs/evidence/3103/plan.md --lint-plan` 与 `--verify` 做 token 对账。
- **盲区**：静态断言只能证明「文档写的是这套口径」，不能证明运行时 40310 行为（后者已由 #3004/#3005 的 render 级证据覆盖，不在本单重复）。中文断言的字符归一化（全角/半角）不在工具覆盖范围 → 断言 token 只用 ASCII 值 + 固定中文锚点（如 `可浏览不可下单`），锚点写进 C2/C3 替换文本（逐字一致）。
- **禁止**：用「文件里出现了 40310」代替「40310 与可关闭对话框 + 暂存订单同段」；用 `git diff` 行数代替内容断言；把本单扩张成代码/规格修改。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 C1+C2 `seq: 8` 门控规则改写（含五态；旧口径短语清零） | `docs/cases/id-photos.md` | 静态结构断言（`grep -c` 文本计数，非 UI 渲染） | 文件全量扫描 | 文档 | 旧口径短语 `未认证仍可提交订单` / `不设支付门槛` 命中数为 `0` | R1 |
| R2 C3 消费点规则 1（下单拦截口径） | `docs/cases/id-photos.md` | 静态结构断言（`awk` 同行共现，非 UI 渲染） | 单行同时含 40310 / 可关闭对话框 / pending-orders | 文档 | `GATE_LINE_40310_JOINED=1` | R2 |
| R3 C2+C3+C5 `pending_review` 可浏览不可下单 + 五态枚举 | `docs/cases/id-photos.md` | 静态结构断言（`awk` 同行共现，非 UI 渲染） | `pending_review` 行 + 状态五态行 | 文档 | `PENDING_REVIEW_BROWSE_ONLY=1`、`STATE_FIVE=1` | R3 |
| R4 四份文档 40310 口径一致（features / ui / api / cases） | `docs/cases/id-photos.md` | 静态结构断言（`grep -q` 四文件计数，非 UI 渲染） | 四文件统一 | 文档 | `DOC_40310_FILES=4` | R4 |
| R5 C4 概览表 `/checkout` 行同步 | `docs/cases/id-photos.md` | 静态结构断言（`awk` 行匹配，非 UI 渲染） | 概览表 customer + `/checkout` 行 | 文档 | `OVERVIEW_CHECKOUT_GATED=1` | R5 |

### 5. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 改写后的 `docs/cases/id-photos.md`（fix commit 干净树） | `grep -c -e 未认证仍可提交订单 -e 核身不设支付门槛 docs/cases/id-photos.md` | `docs/evidence/3103/R1-legacy-zero.txt` |
| R2 | 同上，C3 已落地 | `awk '/40310/ && /可关闭对话框/ && /pending-orders/ {n++} END {...}' docs/cases/id-photos.md` | `docs/evidence/3103/R2-gate-40310.txt` |
| R3 | 同上，C2/C3 已落地 | `awk '/pending_review/ && /可浏览不可下单/ ...'` + `awk '/状态五态/ && ...'` | `docs/evidence/3103/R3-pending-review.txt` |
| R4 | 同上；三份规格文档为未改动的冻结版本 | `grep -q 40310` 四文件循环计数 | `docs/evidence/3103/R4-doc-consistency.txt` |
| R5 | 同上，C4 已落地 | `awk '/\/checkout/ && /customer/ && /40310/ && /暂存订单/ {n++} END {...}'` | `docs/evidence/3103/R5-overview-row.txt` |

#### Assertions

- headers / section order：`docs/cases/id-photos.md` 的既有小节与列表顺序不变（只替换 4 行 + 五态枚举），不得新增 `##`/`###` 标题。
- row count：`## Verification Matrix` = 5 行数据、`### Evidence Contract` = 5 行数据（1:1，不增不减）。
- ID set：`R1`–`R5` 各一次，禁止重复。
- matrix↔contract key：`## Verification Matrix` 的**首列首 token 必须等于合同行 ID**（`R1` … `R5`），且整格行键文本能在 `render-report.sh` 渲染的摘要中原样出现；改名 / 换序 / 只写 `C1+C2` 这类非合同 ID → 摘要渲染 `MISSING` → P2 FAIL（Rev 2 修正项，见 §0.1）。
- row mapping：矩阵第 1 行 ↔ 合同 `R1`，第 2 行 ↔ `R2`，依此类推；矩阵「证据」列与合同行 ID 必须同名（1:1，不交叉）。
- language：中文正文 + ASCII token；断言值只能是 `0`/`1`/`4`。
- derived values：`LEGACY_GATING_PHRASES=0`；`GATE_LINE_40310_JOINED=1`；`PENDING_REVIEW_BROWSE_ONLY=1`；`STATE_FIVE=1`；`DOC_40310_FILES=4`；`OVERVIEW_CHECKOUT_GATED=1`。
- provenance：五个 artifact 首行 `# build=1.0.<9hex> # commit=<40hex> # dirty=false`，与 `docs/evidence/3103/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致。
- negative（禁止出现）：
  - 文件内 `未认证仍可提交订单` / `核身不设支付门槛` 任一命中 → R1 FAIL；
  - `40310` 与其所在行的 `可关闭对话框` / `pending-orders` 分离（不同行）→ R2 FAIL；
  - `pending_review` 缺「可浏览不可下单」或五态枚举缺任一态 → R3 FAIL；
  - 四文档中任一丢失 `40310` → R4 FAIL（`DOC_40310_FILES<4`）；
  - 概览表 `/checkout` 行不含 `40310` 或 `暂存订单` → R5 FAIL。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `{ printf '# build=1.0.%s # commit=%s # dirty=false\n' "$(git rev-parse --short=9 HEAD)" "$(git rev-parse HEAD)"; printf 'LEGACY_GATING_PHRASES=%s\n' "$(grep -c -e '未认证仍可提交订单' -e '核身不设支付门槛' docs/cases/id-photos.md)"; } > docs/evidence/3103/R1-legacy-zero.txt` | `docs/evidence/3103/R1-legacy-zero.txt` | exit 0 且首行 provenance，含 `LEGACY_GATING_PHRASES=0` | PASS | 恢复旧 135 / 392 行文案后同命令 → `LEGACY_GATING_PHRASES` 为非 0 → FAIL | dev |
| R2 | `{ printf '# build=1.0.%s # commit=%s # dirty=false\n' "$(git rev-parse --short=9 HEAD)" "$(git rev-parse HEAD)"; awk '/40310/ && /可关闭对话框/ && /pending-orders/ {n++} END {printf "GATE_LINE_40310_JOINED=%s\n", (n ? 1 : 0)}' docs/cases/id-photos.md; } > docs/evidence/3103/R2-gate-40310.txt` | `docs/evidence/3103/R2-gate-40310.txt` | exit 0 且首行 provenance，含 `GATE_LINE_40310_JOINED=1` | PASS | 40310 与「可关闭对话框 / pending-orders」拆到不同行后同命令 → `0` → FAIL | dev |
| R3 | `{ printf '# build=1.0.%s # commit=%s # dirty=false\n' "$(git rev-parse --short=9 HEAD)" "$(git rev-parse HEAD)"; awk '/pending_review/ && /可浏览不可下单/ {n++} END {printf "PENDING_REVIEW_BROWSE_ONLY=%s\n", (n ? 1 : 0)}' docs/cases/id-photos.md; awk '/状态五态/ && /none/ && /uploaded/ && /rejected/ && /pending_review/ && /verified/ {n++} END {printf "STATE_FIVE=%s\n", (n ? 1 : 0)}' docs/cases/id-photos.md; } > docs/evidence/3103/R3-pending-review.txt` | `docs/evidence/3103/R3-pending-review.txt` | exit 0 且首行 provenance，含 `PENDING_REVIEW_BROWSE_ONLY=1` 与 `STATE_FIVE=1` | PASS | 删掉「可浏览不可下单」或五态枚举漏 `rejected` 后同命令 → 对应 token 为 `0` → FAIL | dev |
| R4 | `{ printf '# build=1.0.%s # commit=%s # dirty=false\n' "$(git rev-parse --short=9 HEAD)" "$(git rev-parse HEAD)"; n=0; for f in docs/spec/features.md docs/spec/ui/ui.md docs/spec/api/api.md docs/cases/id-photos.md; do grep -q 40310 "$f" && n=$((n+1)); done; printf 'DOC_40310_FILES=%s\n' "$n"; } > docs/evidence/3103/R4-doc-consistency.txt` | `docs/evidence/3103/R4-doc-consistency.txt` | exit 0 且首行 provenance，含 `DOC_40310_FILES=4` | PASS | 任一文档删除 40310 后同命令 → `3` → FAIL | dev |
| R5 | `{ printf '# build=1.0.%s # commit=%s # dirty=false\n' "$(git rev-parse --short=9 HEAD)" "$(git rev-parse HEAD)"; awk '/\/checkout/ && /customer/ && /40310/ && /暂存订单/ {n++} END {printf "OVERVIEW_CHECKOUT_GATED=%s\n", (n ? 1 : 0)}' docs/cases/id-photos.md; } > docs/evidence/3103/R5-overview-row.txt` | `docs/evidence/3103/R5-overview-row.txt` | exit 0 且首行 provenance，含 `OVERVIEW_CHECKOUT_GATED=1` | PASS | 概览表回退为「不阻断」旧行后同命令 → `0` → FAIL | dev |

> 合同 token 的唯一源是本表：任何 runner / `evidence.json` 的 token 必须逐字来自此表（`bash scripts/contract-tokens.sh --plan docs/evidence/3103/plan.md --checklist`）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3103/R1-legacy-zero.txt | `# build=1.0.<9hex> # commit=<40hex> # dirty=false` |
| docs/evidence/3103/R2-gate-40310.txt | `# build=1.0.<9hex> # commit=<40hex> # dirty=false` |
| docs/evidence/3103/R3-pending-review.txt | `# build=1.0.<9hex> # commit=<40hex> # dirty=false` |
| docs/evidence/3103/R4-doc-consistency.txt | `# build=1.0.<9hex> # commit=<40hex> # dirty=false` |
| docs/evidence/3103/R5-overview-row.txt | `# build=1.0.<9hex> # commit=<40hex> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 生成器：`grep` / `awk` 文本断言 + `git rev-parse`（provenance）。全部离线可复放，无 DB / 无 UI。
- 五个 artifact 必须在 fix commit 的干净树上生成；`docs/evidence/3103/evidence.json` 的 `build` / `commit` / `dirty` 与所有 artifact 首行逐字一致（P14）。
- `evidence.json` 的 `checks_applied` 必须包含 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md` 三个 baseline 模块（P21）。

### 8. Files（变更文件清单）

- `docs/cases/id-photos.md`
- `docs/evidence/3103/plan.md`
- `docs/evidence/3103/R1-legacy-zero.txt`
- `docs/evidence/3103/R2-gate-40310.txt`
- `docs/evidence/3103/R3-pending-review.txt`
- `docs/evidence/3103/R4-doc-consistency.txt`
- `docs/evidence/3103/R5-overview-row.txt`
- `docs/evidence/3103/evidence.json`
- `docs/evidence/3103/pre-ready-3103.json`

### 9. Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 文档结构断言（`grep -c` 计数写成 token），Owner 豁免见 D4 |
| R2 | static | 文档结构断言（`awk` 同行共现），Owner 豁免见 D4 |
| R3 | static | 文档结构断言（`awk` 同行共现 ×2），Owner 豁免见 D4 |
| R4 | static | 四文档 token 存在性计数，Owner 豁免见 D4 |
| R5 | static | 文档表格行匹配，Owner 豁免见 D4 |

### 10. Out of Scope

- 不改任何产品代码与测试（`backend/handlers/*`、`frontend-mobile/src/**`、`frontend-pc/src/**` 一律不触碰）。
- 不改三份规格文档（`docs/spec/features.md`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md`）——它们已是冻结口径，本单只对齐。
- 不修 `VerifyWarningBar` 对 `pending_review` 的渲染差异（UI 层，另立条件见 D3）。
- 不新增 H5 ↔ weapp 功能差异条目（D5）。
- 不改父单 #2978 的状态、holdon 块或子任务表。
- 不跑 `go build/test`、`npm build/test`、全量 pre-ready（P5/P15 为 sub-task N/A，见 D7）。

### Dependencies

- #3004
- #3005

### Workload

- Size: S
- Basis: 1 个文档文件（4 行替换 + 五态枚举）+ 5 行静态证据 + evidence/gate 产物；0 代码文件、0 测试文件、0 迁移、0 外部依赖
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017*


