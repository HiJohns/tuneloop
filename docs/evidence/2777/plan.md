## Accepted Plan — #2777 api.md 端点补全（5 个家族 / 13 条）+ 覆盖率基线门（不得下降）

### 0. 结论与范围

父 Issue #2772 的「文档层」：让 api.md 对真实路由**可核对**，并给覆盖率设「不得下降」的机器门。**依赖 #2776**（端点存在性校验器，提供 `--check` / `--coverage --json`）。

**本单交付两块**

1. **api.md 现役端点补全（13 条 / 5 个家族）** —— 路径全部来自 `backend/main.go` 注册，字段全部来自 handler 的绑定结构体/返回体（不臆造）：

| 家族 | 端点 | 注册位置 | 字段来源 |
|------|------|----------|----------|
| 乐币规则（返点） | `GET /api/admin/gift-policies`、`PUT /api/admin/gift-policies` | `main.go:367-368` | `backend/handlers/gift_policies.go` |
| 折扣政策 | `POST /api/admin/discount-policies`、`GET /api/admin/discount-policies` | `main.go:371-372` | `backend/handlers/discount.go` |
| 折扣码 | `POST /api/admin/discount-codes`、`GET /api/admin/discount-codes`、`POST /api/discount-codes/apply` | `main.go:373-374`、`:811` | `backend/handlers/discount.go` |
| 预警设置 | `GET /api/warning-settings`、`PUT /api/warning-settings`、`POST /api/warning-settings/test-webhook` | `main.go:669-673` | `backend/handlers/warning.go` |
| 商户通知 Webhook | `GET /api/merchant/notification-webhook`、`PUT /api/merchant/notification-webhook`、`POST /api/merchant/notification-webhook/test` | `main.go:676-678` | `backend/handlers/webhook_config.go` |

2. **覆盖率基线门（两个口径，均「不得下降」）**
   - `apidoc` 口径（api.md ↔ `main.go`）：由 #2776 的 `scripts/api-endpoint-check.sh --coverage --json` 采集；
   - `cases` 口径（`docs/cases/*.md` ↔ `main.go`）：扩展 `scripts/api-coverage.sh`（`--json` / `--baseline` / `--update-baseline`），默认无参行为**保持不变**。
   - 基线落 `docs/spec/api/coverage-baseline.json`（apidoc，本单更新为补全后的更高值）与 `docs/spec/api/cases-coverage-baseline.json`（cases 首版）。

**明确不做**：不全量补 150+ 条缺失路由、不清理全部 90+ 条漂移条目（`Out of Scope` 登记后继）；不改 `backend/**`。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已实测，2026-12-02，基线 `develop` `95bd91ce6`） |
|----|--------------------------------------------------------|
| 注册路由（归一化去重） | `grep -oE '(GET|POST|PUT|DELETE|PATCH)\("[^"]+"' backend/main.go | sort -u` → **482** |
| api.md 端点条目 | ``` `(GET|POST|PUT|DELETE|PATCH) /api…` ``` → **366** 条 |
| 5 个家族现状 | api.md 对 `discount-policies` / `discount-codes` / `gift-policies` / `warning-settings` / `notification-webhook` **0 命中**；§12.6/§12.7 记录的是已下线路径（`/api/admin/rebate-config`、`/api/admin/promo-plans`、`/api/merchant/promo-plans` 等） |
| 口径所有权 | 路由权威 = `backend/main.go`；路径归一化 = #2776 的 `--extract`（本单只消费，不复制一份归一化逻辑） |
| `api-coverage.sh` 现状 | 无参数时**恒 exit 1**（未覆盖 > 0 即失败），且只比较 `docs/cases/*.md`、`is_exempt()` 硬编码豁免族（`/api/admin/*` 等）→ 无法直接当门；本单加 `--baseline` 才可用 |
| 字段真实性来源 | `discount.go:1-193`、`gift_policies.go:1-264`、`warning.go:1-183`、`webhook_config.go:1-142`；文档字段必须能在这些文件的 `json:"…"` 标签中找到 |
| 损坏输入拒绝 | 基线文件缺失/非 JSON/字段缺失 → 执行器 **exit 2**（不静默当 0）；`covered` 低于基线 → exit 1 |
| 跨单依赖 | #2776 必须先 `status:done`（本单 R1/R4 消费其脚本）；未完成时 `/work` 必须 HOLD（`**依赖**: #2776` 已写入 Issue body） |
| 重命令 | 无 Go/前端构建；本单为文档 + 两个 bash 脚本，`bash -n` 与夹具测试为秒级 |

### 2. 语义变更：被翻转的既有文档断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `docs/spec/api/api.md` §12.6「返点配置」 | 把 `/api/admin/rebate-config`、`/api/merchant/rebate-opt-in` 写成**可用**接口（仅顶部一行「已废弃」说明） | 三个路径删除（保留「已下线（#1899 方案 A）」纯文本），现役语义指向新增 §12.10「乐币规则」（`gift-policies`） | 路径已不存在，按单据操作必然 404（本单要解决的根因形态） |
| `docs/spec/api/api.md` §12.7「折扣政策管理」 | §12.7.1/§12.7.2 全是 `promo-plans`（系统级/商户级，已下线） | 改写为现役 `discount-policies` / `discount-codes`（含顾客侧 `discount-codes/apply`），字段来自 `discount.go` | 同名章节应描述现役模型；`promo-plans` 路径不再出现 |
| `docs/spec/api/api.md` 缺章节 | 无「预警设置」「商户通知 Webhook」「乐币规则」章节 | 新增 §12.10 / §12.11 / §12.12 | 这三个族有现役端点与真实调用方（PC 预警设置、商户通知配置） |
| `scripts/api-coverage.sh` 默认行为 | 无参数 → 有未覆盖即 exit 1 | **保持**（默认不变）；新增 `--baseline` 才启用「不得下降」语义 | 避免悄悄改掉既有 CI/人工用法 |

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §12.6/§12.7 | 记录已下线路径（`rebate-config` / `promo-plans`），与 `main.go` 不一致 | §12.6 下线路径改为纯文本锚点 + 指向 §12.10；§12.7 改写为 `discount-policies` / `discount-codes` 现役契约 | api.md 是核心文档，路径必须与注册表一致（#2772 根因） |
| `docs/spec/api/api.md` §12.10/§12.11/§12.12（新增） | 不存在 | 新增乐币规则 / 预警设置 / 商户通知 Webhook 三节，含方法、完整路径、权限码、请求字段、响应字段、错误码 | 5 个家族 0 命中是本 Issue 的直接证据 |
| `docs/spec/api/coverage-baseline.json` | 由 #2776 落地时采集（补全前） | 补全后上调 `apidoc.covered`；`captured_commit` 更新 | 「不得下降」需要以补全后状态为新基线 |
| `docs/spec/api/cases-coverage-baseline.json`（新增） | 不存在 | 记录 `cases` 口径基线（`covered/exempt/uncovered/total/pct`） | 为 `api-coverage.sh --baseline` 提供首个基线 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 api.md：现役端点补全

- **§12.6 返点配置**：删除 `/api/admin/rebate-config`、`/api/merchant/rebate-opt-in` 的「接口」行（保留 `已下线（#1899 方案 A，端点已移除）` 说明），文末指到 §12.10。
- **§12.7 折扣政策管理**（改写，保留章节号）：
  - `POST /api/admin/discount-policies`（创建）、`GET /api/admin/discount-policies`（列表）— 权限 `cus_perm rebate:manage`；
  - `POST /api/admin/discount-codes`（创建）、`GET /api/admin/discount-codes`（列表）— 权限 `cus_perm rebate:manage`；
  - `POST /api/discount-codes/apply`（顾客下单前试算）— 登录用户，请求 `{code, ...}`/响应 `{……}` 以 `discount.go` 为准。
- **§12.10 乐币规则**（新增）：`GET /api/admin/gift-policies`、`PUT /api/admin/gift-policies`，字段 `level_id/pay_ratio/referral_ratio/referral_reg_points/is_active` 及全局 `pay_ratio_max/point_batch_validity_months/point_expiry_reminder_days`（以 `gift_policies.go` 绑定结构体为准）。
- **§12.11 预警设置**（新增）：`GET/PUT /api/warning-settings`、`POST /api/warning-settings/test-webhook`，权限 `sys_perm tenant:view`，字段以 `warning.go` 为准。
- **§12.12 商户通知 Webhook**（新增）：`GET/PUT /api/merchant/notification-webhook`、`POST /api/merchant/notification-webhook/test`，字段以 `webhook_config.go` 为准。
- 交叉引用（正文里指向 §12.6/§12.7 的说明）同步校正。
- **验证**：R1（端点可被 `--check` 检出）、R2（字段与 handler 标签一致）、R5（章节/下线标记）。

### 3.2 `scripts/api-coverage.sh`：`--json` / `--baseline` / `--update-baseline`

```
bash scripts/api-coverage.sh                       # 现有行为，完全不变（有未覆盖 → exit 1）
bash scripts/api-coverage.sh --json                # 单行 JSON：{"routes":n,"covered":n,"exempt":n,"uncovered":n,"pct":n}
bash scripts/api-coverage.sh --baseline <file>     # covered/pct 不低于基线 → exit 0；低于 → exit 1（打印 BASELINE_DROP）
bash scripts/api-coverage.sh --update-baseline <file>  # 原子写基线（幂等；键序固定；含 captured_at/captured_commit）
```

- 基线文件缺失或 JSON 非法 → `exit 2` + `E_BASELINE_INVALID`（不静默当 0）。
- `--json` 与 `--verbose` 互斥（同时给 → exit 2）。
- **验证**：R3（夹具：持平/上升/下降/缺失基线/非法 JSON）。

### 3.3 基线文件

- `docs/spec/api/coverage-baseline.json`（由 #2776 创建，本单更新）：
  ```json
  { "apidoc": { "covered": 379, "missing": 103, "stale": 78, "total": 482 }, "captured_at": "<date>", "captured_commit": "<sha>" }
  ```
  > 数值以本单执行 `api-endpoint-check.sh --coverage --json` 的**实测**为准；计划只锁定不变式：`covered_after >= covered_before + 13`、`stale_after <= stale_before`、`total == 482`。
- `docs/spec/api/cases-coverage-baseline.json`（新增）：
  ```json
  { "cases": { "covered": 316, "exempt": 0, "uncovered": 166, "total": 482, "pct": 65 }, "captured_at": "<date>", "captured_commit": "<sha>" }
  ```
  > 同为示例形态；以 `api-coverage.sh --json` 实测值为准（`covered + uncovered = total`）。
- **验证**：R4。

### 3.4 局部测试

- `scripts/tests/test_api_coverage_baseline.sh`：用夹具 JSON + 伪造的 `docs/cases/*.md` 目录（通过 `--cases-dir` 注入或 `CASES_DIR` 环境变量）覆盖 5 种情形。
  - 需给 `api-coverage.sh` 增加 `--cases-dir <dir>`（默认为 `docs/cases`），仅用于夹具注入，不改变默认。
- **验证**：R3。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 13 条现役端点可被校验器检出 | `docs/spec/api/api.md` | `bash scripts/api-endpoint-check.sh --check docs/spec/api/api.md` | 补全后的 api.md（依赖 #2776 脚本） | 文档 ↔ `backend/main.go` | `UNKNOWN=0`；13 条 `METHOD /api/...` 全部 `OK`；`TOTAL=482`（注册表不变） | R1 |
| R2 文档字段与 handler 绑定结构体一致 | `backend/handlers/discount.go`、`backend/handlers/gift_policies.go`、`backend/handlers/warning.go`、`backend/handlers/webhook_config.go`、`docs/spec/api/api.md` | `bash scripts/verify-2777.sh r2` | 补全后的 §12.7/§12.10–12.12 | 文档 ↔ handler `json` 标签 | 13 条端点的文档字段名集合 ⊆ 对应 handler 文件的 `json:"…"` 标签集合（`FIELD_UNKNOWN=0`）；抽样 3 条反向核对（`docs` 少写关键字段 = 0） | R2 |
| R3 覆盖率基线门（不下降才放行） | `scripts/api-coverage.sh`、`scripts/tests/test_api_coverage_baseline.sh` | `bash scripts/verify-2777.sh r3` | 夹具：持平 / 上升 / 下降 / 基线缺失 / JSON 非法 | bash（无外部依赖） | `GATE_EQ_EXIT=0`、`GATE_UP_EXIT=0`、`GATE_DOWN_EXIT=1`、`GATE_MISSING_EXIT=2`、`GATE_INVALID_EXIT=2`、`DEFAULT_BEHAVIOR_UNCHANGED=1`、`TESTS_EXIT=0` | R3 |
| R4 基线落盘并生效 | `docs/spec/api/coverage-baseline.json`、`docs/spec/api/cases-coverage-baseline.json` | `bash scripts/verify-2777.sh r4` | 补全后的工作树 | bash | `APIDOC_COVERED_DELTA=13`（或更大）、`APIDOC_STALE_DELTA<=0`、`APIDOC_TOTAL=482`、`CASES_TOTAL=482`、`CASES_SUM_OK=1`、`GATE_PASS=1` | R4 |
| R5 章节结构与下线标记 | `docs/spec/api/api.md` | `bash scripts/verify-2777.sh r5` | 补全后的 api.md | 文档 | §12.10/§12.11/§12.12 标题存在（各 1 次）；§12.6 不再含 `rebate-config` 端点行；§12.7 不再含 `promo-plans` 端点行，且含 `discount-policies`/`discount-codes`；`OFFLINE_MARKER=1` | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 补全后的 `docs/spec/api/api.md` + `backend/main.go`（482 路由） | `scripts/api-endpoint-check.sh --check`（#2776 交付） | `docs/evidence/2777/R1-endpoint-check.txt` | 首行 provenance；`UNKNOWN=0`；逐条打印 13 条端点为 `OK: <METHOD> <path>`；`TOTAL=482` | 任一新增端点路径写错（父 Issue 偏差表形态，如 `/merchant/discount-policies`）→ `UNKNOWN>0` 且 exit 1 → FAIL |
| R2 | 13 条端点对应的 handler 源文件（4 个）+ 文档段落 | `bash scripts/verify-2777.sh r2`（静态字段名集合比对） | `docs/evidence/2777/R2-field-accuracy.txt` | `FIELD_UNKNOWN=0`；逐端点输出 `FIELDS_OK=<n>`；抽样反向核对 `MISSING_KEY_FIELD=0` | 文档写了 handler 中不存在的字段（如自造 `discount_rate`）→ `FIELD_UNKNOWN>0`；或漏写关键字段（如 `code`）→ `MISSING_KEY_FIELD>0` → FAIL |
| R3 | 夹具目录 `docs/evidence/2777/fixtures/cases-{same,up,down}` + 基线 JSON（`equal/up/down/missing/invalid`） | `bash scripts/verify-2777.sh r3` | `docs/evidence/2777/R3-gate.txt` | 5 个 `GATE_*_EXIT` token 全为期望值；`DEFAULT_BEHAVIOR_UNCHANGED=1`（无参数时仍 exit 1）；`TESTS_EXIT=0` | 下降仍 exit 0（`GATE_DOWN_EXIT` 不为 1）；缺失基线 exit 0（`GATE_MISSING_EXIT` 不为 2）；默认行为被改成 exit 0 → FAIL |
| R4 | 补全后工作树 + 两个基线文件 | `bash scripts/verify-2777.sh r4` | `docs/evidence/2777/R4-baseline.txt` | `bash scripts/api-endpoint-check.sh --coverage --json` 的 `covered` 相比基线 +13（或更大）、`stale` 不增、`total=482`；`bash scripts/api-coverage.sh --json` 的 `covered+uncovered=total`；`--baseline` 两个文件均 exit 0 | 基线未更新（`APIDOC_COVERED_DELTA` 小于 13）、`stale` 增加、`cases` 基线缺失 → FAIL |
| R5 | 补全后 api.md | `bash scripts/verify-2777.sh r5`（文档结构 token） | `docs/evidence/2777/R5-docs-structure.txt` | 三个新章节各出现 1 次；§12.6 无 `rebate-config` 端点行；§12.7 无 `promo-plans` 端点行且含两个现役族；`OFFLINE_MARKER=1` | 章节缺失/重复；旧路径仍在（读者按文档操作 404）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：5 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位> # dirty=false`；`commit` = 本单 `fix(issue-2777)` 提交；`evidence.json` 三者一致（P14）。
- **title/section order**：R1 先打印逐条 `OK:` 再 `UNKNOWN=`/`TOTAL=`；R2 按端点为段（13 段）；R5 按 §12.6 → §12.7 → §12.10 → §12.11 → §12.12 顺序断言。
- **row count**：R2 段数 = 13；R1 `OK:` 行数 = 13。
- **ID set**：R4 的 `covered` 差值与 R1 的逐条端点集合必须一致（13 条 = delta 下界）。
- **language**：token 名全大写英文；文档正文中文；路径一律 `METHOD /api/...`（不允许省略 `/api` 前缀）。
- **derived values**：`APIDOC_COVERED_DELTA` 由两次 `--coverage --json` 实测相减，不由断言文本推断。
- **negative**：见 G0 各行 negative 列。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 单据按 handler 名臆造路径 | 人工验收 | 文档缺现役端点 → 只能靠猜 | 无「文档端点存在性」检查 | 5 个家族全部 | 文档 + 校验器 | 补全前 `--check` 报 13 条 UNKNOWN；补全后 0 | R1 常驻 |
| 文档记已下线路径仍像可用 | 拷贝旧章节 | 下线只写一行说明、路径格式不变 | 无「已下线」结构断言 | `rebate-config` / `promo-plans` | 文档 | §12.6/§12.7 旧路径 `OFFLINE_MARKER=1` | R5 |
| 覆盖率默默下降 | 新端点上线但没补文档 | 无基线比较 | `api-coverage.sh` 只打印比例 | 全量路由 | 脚本 + 基线 | `GATE_DOWN_EXIT=1` | R3/R4 |
| 文档字段自造 | 凭猜测写 request/response | 无字段一致性检查 | 无 | 13 条端点 | 文档 | `FIELD_UNKNOWN=0` | R2 |
| `api-coverage.sh` 无法当门 | 未覆盖即 exit 1 | 缺基线语义 | 无 | 全量路由 | 脚本 | `DEFAULT_BEHAVIOR_UNCHANGED=1` + `--baseline` | R3 |
| 基线文件损坏被当 0 | 手改 JSON | 无输入校验 | 无 | 两条基线 | 脚本 | `GATE_INVALID_EXIT=2` | R3 |
| 子任务 B 越过 A 先跑 | 无依赖声明 | 计划/Issue 未写依赖 | 无 | #2776/#2777 | 流程 | `/work` 在 A 未 done 时 HOLD | `## Dependencies` + Issue body `**依赖**` |
| 补全只做 5 个家族，剩余 150+ 未补 | 范围收窄 | 全量补全属 L 级 | 无 | 其余路由 | 后继 Issue | 不适用（Out of Scope 明确） | 基线门防恶化 |
| 章节重编号破坏交叉引用 | 插入新章节 | 无引用检查 | 无 | 正文 §12.x 引用 | 文档 | `OFFLINE_MARKER`/`SECTION_EXISTS` 断言 | R5 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 本单只补父 Issue 点名的 5 个家族（13 条），其余缺失/漂移登记后继 Issue | Architect | 本计划接受即锁定 | 全量补全 = L 级且高风险漂移，须另立单 |
| D2 路径与归一化一律消费 #2776 的 `--extract`/`--check`，本单**不**自写第二套解析 | Architect | 本计划接受即锁定 | 两套解析会出现「检查器说对、文档说错」的分裂 |
| D3 `api-coverage.sh` 默认无参行为**保持不变**；门只在 `--baseline` 下生效 | Architect | 本计划接受即锁定 | 改默认语义会静默改变既有 CI/人工用法 |
| D4 已下线端点不在文档中保留「可复制路径」形态，改为纯文本 + 指向现役章节 | Architect | 本计划接受即锁定 | 保留路径形态会被单据直接抄走（本 Issue 根因） |
| D5 基线数值以实测为准，计划只锁不变式（`+13`、`stale` 不增、`total=482`） | Architect | 本计划接受即锁定 | 硬编码估算值会与执行器实测冲突 → plan/evidence 漂移 |
| D6 §12.10/§12.11/§12.12 追加而非重排既有章节号（避免破坏正文交叉引用） | Architect | 本计划接受即锁定 | 重排会波及正文数十处引用 |
| D7 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若看板关闭/换波，`/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2777 --summary-file tmp/pre-ready-2777-summary.md --changed-files tmp/pre-ready-2777-changed.txt --evidence-file docs/evidence/2777/evidence.json --report docs/evidence/2777/pre-ready-2777.json`
- 行级验证：`bash scripts/verify-2777.sh r1 r2 r3 r4 r5`。
- 后端全量 `go test ./...` 由 develop 波次看板 #2450 承担（本单零 Go 代码改动）。
- 部署侧：无（纯文档 + 脚本 + 基线）。

## Out of Scope

- 全量补齐其余缺失路由（本单只 13 条；以基线门防止继续恶化），以及清理其余漂移条目 → 后继 Issue（Owner/Architect 另立）。
- `prompts/checks/api-path-check.md`、`plan-lint`、`ops-followup` 的接入（工作流仓库 HiJohns/opencode#297）。
- `backend/**` 改动：本单只读核对 handler 字段。
- `docs/cases/*.md` 的内容补写（cases 口径只做基线门，不新增用例）。
- OpenAPI/机器可读 schema 生成（远期方向，另立）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2777.sh r1` | `docs/evidence/2777/R1-endpoint-check.txt` | exit 0 且含 `UNKNOWN=0`、`TOTAL=482`、`OK_COUNT=13`；逐条 13 个 `OK: <METHOD> <path>` | PASS（4 项 token + 13 条明细） | 任一新增路径写错（`/merchant/discount-policies` 形态）→ `UNKNOWN>0` → FAIL | dev |
| R2 | `bash scripts/verify-2777.sh r2` | `docs/evidence/2777/R2-field-accuracy.txt` | exit 0 且含 `FIELD_UNKNOWN=0`、`MISSING_KEY_FIELD=0`、`ENDPOINT_SEGMENTS=13` | PASS（3 项 token 全为期望值） | 自造字段或漏写关键字段 → FAIL | dev |
| R3 | `bash scripts/verify-2777.sh r3` | `docs/evidence/2777/R3-gate.txt` | exit 0 且含 `GATE_EQ_EXIT=0`、`GATE_UP_EXIT=0`、`GATE_DOWN_EXIT=1`、`GATE_MISSING_EXIT=2`、`GATE_INVALID_EXIT=2`、`DEFAULT_BEHAVIOR_UNCHANGED=1`、`TESTS_EXIT=0` | PASS（7 项 token 全为期望值） | 下降/缺失/非法未判红、默认行为被改 → FAIL | dev |
| R4 | `bash scripts/verify-2777.sh r4` | `docs/evidence/2777/R4-baseline.txt` | exit 0 且含 `APIDOC_COVERED_DELTA=13`（或更大）、`APIDOC_STALE_DELTA<=0`、`APIDOC_TOTAL=482`、`CASES_TOTAL=482`、`CASES_SUM_OK=1`、`GATE_PASS=1` | PASS（6 项 token 全为期望值） | 基线未更新、`stale` 增长、cases 基线缺失 → FAIL | dev |
| R5 | `bash scripts/verify-2777.sh r5` | `docs/evidence/2777/R5-docs-structure.txt` | exit 0 且含 `SEC_12_10=1`、`SEC_12_11=1`、`SEC_12_12=1`、`OFFLINE_MARKER=1`、`STALE_PATHS_REMOVED=1` | PASS（5 项 token 全为期望值） | 章节缺失/重复、旧路径仍以「接口」形态出现 → FAIL | dev |

### Files（变更文件清单）

- `docs/spec/api/api.md`
- `scripts/api-coverage.sh`
- `scripts/verify-2777.sh`
- `scripts/tests/test_api_coverage_baseline.sh`
- `docs/spec/api/coverage-baseline.json`
- `docs/spec/api/cases-coverage-baseline.json`
- `backend/handlers/discount.go`（只读核对字段）
- `backend/handlers/gift_policies.go`（只读核对字段）
- `backend/handlers/warning.go`（只读核对字段）
- `backend/handlers/webhook_config.go`（只读核对字段）
- `backend/main.go`（只读：路由权威来源）
- `docs/evidence/2777/plan.md`
- `docs/evidence/2777/R1-endpoint-check.txt`
- `docs/evidence/2777/R2-field-accuracy.txt`
- `docs/evidence/2777/R3-gate.txt`
- `docs/evidence/2777/R4-baseline.txt`
- `docs/evidence/2777/R5-docs-structure.txt`
- `docs/evidence/2777/evidence.json`
- `docs/evidence/2777/pre-ready-2777.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 校验器对 api.md 的可执行比对（exit code + 逐条明细） |
| R2 | static | 文档字段名集合 ⊆ handler `json` 标签集合（源码静态比对） |
| R3 | runtime | 基线门夹具（5 种输入 + 默认行为） |
| R4 | runtime | 两个基线文件与实测 `--coverage --json` / `--json` 比较 |
| R5 | static | 文档结构 token |

### Workload

- Size: M
- Basis: 1 份核心文档（13 条端点 + 3 个新章节 + 2 个章节改写）+ 1 个脚本扩展（`api-coverage.sh` 4 个开关）+ 1 个局部测试 + 2 个基线文件 + 5 份证据产物 + evidence.json；零 Go 代码、零 migration、跨单依赖 #2776
- Confidence: high（路由与 handler 字段均在仓库内可读；脚本扩展为纯 bash；唯一风险是文档字段粒度的取舍，已由 R2 的「⊆ handler 标签」口径收口）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2777/R1-endpoint-check.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2777/R2-field-accuracy.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2777/R3-gate.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2777/R4-baseline.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2777/R5-docs-structure.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- #2776

*Model: DeepSeek V4.1 Flash 1017*

