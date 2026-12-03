## Accepted Plan (Rev 1) — #2954 删除死 handler `GetSites`

> **Architect 裁定摘要**
>
> 1. **删除**。`GetSites`（`backend/handlers/api.go:1092-1094`）只有一行 `c.File("data/sites.json")`，而仓库根**没有** `data/` 目录（实测 `test -d data` → 不存在），即使接线也必然 404。
> 2. **不丢任何能力**。同名语义的真实路由已存在：`siteHandler.ListSites`（`backend/main.go:551`，路径 `/api/common/sites`），`docs/spec/api/api.md` §4.1 的网点列表契约由它承担，本单不动文档。
> 3. **零引用**：`grep -rn "GetSites"` 在 `backend` / `frontend-pc/src` / `frontend-mobile/src` 只有定义本身 1 处；`GetPublicSites` / `ListSites` / `GetSiteDetail` 是不同符号。
> 4. **不新增全仓「未接线 handler」闸门**（#2951 已裁定静态可判性不足），本单只做这一处删除。

### 0. 现状判定（实测，基线 `develop` @ `e040636f1`）

| # | 位置 | 现状 | 判定 |
|---|---|---|---|
| 1 | `backend/handlers/api.go:1092-1094` | `func GetSites(c *gin.Context) { c.File("data/sites.json") }`（3 行、无 DB、无绑定、无响应体） | 死 handler |
| 2 | 仓库根 `data/` | `test -d data` → 不存在；全仓 `sites.json` 仅命中该函数本体 | 依赖文件不存在 |
| 3 | 引用面 | `grep -rn "GetSites" backend frontend-pc/src frontend-mobile/src` → 仅 `api.go:1092` 定义 | 零调用方 |
| 4 | 真实路由 | `backend/main.go:551` `siteRequired.GET("/common/sites", siteHandler.ListSites)` | 能力已由 `ListSites` 提供 |
| 5 | 文档 | `docs/spec/api/api.md` §4.1「网点列表」描述入参 `city`/`status`，由 `ListSites` 实现 | **文档无需改动** |
| 6 | 手写绑定闸指标 | `bash scripts/scan-bind-code.sh --report`：`HANDWRITTEN_BIND_SITES=87`、`BASELINE_MISS=0`、`UNRESOLVED=0`（`GetSites` 无 `c.ShouldBind*`，删除不应改动任何指标） | 本单零影响，作回归断言 |
| 7 | 邻居状态 | 同族 `GetBrandConfig` → #2955（接线）；`BatchImportInstruments` → 父单 #2953 裁定「不动作」（受 #2771 契约测试驱动） | 本单只管 `GetSites` |

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 路由权威 = `backend/main.go` 的注册（本单**不改**）；
  2. 符号引用权威 = `grep -rn "GetSites"`（含 `GetPublicSites` 等相近名必须区分，按整词 + `handlers.` 前缀判定）；
  3. 手写绑定基线 = `docs/ops/bind-handwritten-baseline.txt`（本单不新增/删除锚点）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect）：
  1. `grep -c "func GetSites(" backend/handlers/api.go` = 1；
  2. `grep -rn "handlers.GetSites\b" backend` → 0；
  3. `bash scripts/scan-bind-code.sh --report` 的 `HANDWRITTEN_BIND_SITES=87`、`BASELINE_MISS=0`、`UNRESOLVED=0`；
  4. `cd backend && go build ./...` exit 0。
- **损坏输入拒绝**：若删除后出现引用（编译失败），说明它不是死代码 → 立刻停止、恢复并按 `plan_gap` 回 Architect；**不得**为了编译通过而加回占位实现。
- **工具盲区（显式登记）**
  1. 「零引用」由 grep 判定，**不含**反射/`map[string]gin.HandlerFunc` 动态注册——本仓库无此类注册方式（`grep -rn "gin.HandlerFunc{" backend` 仅测试夹具），已核对；
  2. `data/sites.json` 的缺失是仓库事实，但**运行期**外部挂载（如部署目录另放文件）无法静态排除；本单以「零引用 + 无 `data/` 目录」为准，并在 Work Summary 登记该假设。
- **重命令**：R2 需要 `go build` / 编译冒烟，只能由 heavy worker 执行；analyze 期未执行任何 Go 命令。

### 2. 变更点

| # | 文件 | 变更 |
|---|---|---|
| C1 | `backend/handlers/api.go` | 删除 `GetSites`（`:1092-1094`，含其后空行），其余内容不动 |
| C2 | `scripts/verify-2954.sh`（新增） | 证据执行器：`r1` 删除生效 + 检测器红样（fixture 含同形签名 → 检测计数必须为 1）；`r2` 构建/`go vet`/编译冒烟 + 手写绑定闸指标零变化 |

### 3. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `grep -c "func GetSites(" backend/handlers/api.go` | 1 | **翻转** → 0 | §0 #1 |
| F2 | `grep -rn "handlers.GetSites\b" backend` | 0 | **保持** 0（删除后仍 0；编译即证） | §0 #3 |
| F3 | 路由表 `/api/common/sites` → `siteHandler.ListSites` | 存在 | **保持**（本单不改 `main.go`） | §0 #4 |
| F4 | `docs/spec/api/api.md` §4.1 | 已文档化且与 `ListSites` 一致 | **保持** | §0 #5 |
| F5 | 手写绑定闸指标（`HANDWRITTEN_BIND_SITES` / `BASELINE_MISS` / `UNRESOLVED`） | 87 / 0 / 0 | **保持**（`GetSites` 无绑定站点） | §0 #6 |
| F6 | 同类 handler 处置 | `GetBrandConfig`→#2955、`BatchImportInstruments` 不动作 | **保持**（本单不扩面） | §0 #7 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 `GetSites` 已移除且无残留引用 | `backend/handlers/api.go` | `bash scripts/verify-2954.sh r1` | 修后工作树 + 红样 fixture（含同形签名） | Linux bash + grep | `GETSITES_DEFS=0`、`HANDLERS_GETSITES_REFS=0`、`API_GO_PRESENT=1`、`RED_DETECT_DEFS=1`、`RED_DETECT_REFS=1`；首行 provenance | `docs/evidence/2954/R1-dead-handler-removed.txt`（R1） |
| R2 构建 + 手写绑定闸零变化 | `backend/handlers/api.go`、`scripts/verify-2954.sh` | `bash scripts/verify-2954.sh r2` | 修后工作树 | Go + bash | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`HANDWRITTEN_BIND_SITES=87`、`BASELINE_MISS=0`、`UNRESOLVED=0`、`BASELINE_ROW_COUNT=87` | `docs/evidence/2954/R2-build-gate-unchanged.txt`（R2） |
| R3 门禁 | `docs/evidence/2954/pre-ready-2954.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2954 --summary-file docs/evidence/2954/work-summary.md --changed-files docs/evidence/2954/changed-files.txt --evidence-file docs/evidence/2954/evidence.json --report docs/evidence/2954/pre-ready-2954.json` | 修后 HEAD（干净树，已 push `origin/issue-2954`） | 仓库门禁 | `RESULT: PASS`、`fail=0`；P12/P13/P14 PASS；P5 = Gate Scope local → 看板 #2450 | `docs/evidence/2954/pre-ready-2954.json`（R3） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2954.sh r1 > docs/evidence/2954/R1-dead-handler-removed.txt 2>&1` | `docs/evidence/2954/R1-dead-handler-removed.txt` | 命令 exit 0；产物含 `GETSITES_DEFS=0`、`HANDLERS_GETSITES_REFS=0`、`API_GO_PRESENT=1`、`RED_DETECT_DEFS=1`、`RED_DETECT_REFS=1`；首行 provenance | 5 个 token 全部为期望值 | `GETSITES_DEFS=1`（没删干净）；`API_GO_PRESENT=0`（误删整个文件）；`RED_DETECT_*=0`（检测器空转、断言无意义） | dev |
| R2 | `bash scripts/verify-2954.sh r2 > docs/evidence/2954/R2-build-gate-unchanged.txt 2>&1` | `docs/evidence/2954/R2-build-gate-unchanged.txt` | 命令 exit 0；产物含 `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`HANDWRITTEN_BIND_SITES=87`、`BASELINE_MISS=0`、`UNRESOLVED=0`、`BASELINE_ROW_COUNT=87` | 7 个 token 全部为期望值 | 编译失败（说明仍有引用）；`BASELINE_MISS>0`（基线被误改）；指标与 87 不符（说明改动溢出到别的站点） | dev |
| R3 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2954 --summary-file docs/evidence/2954/work-summary.md --changed-files docs/evidence/2954/changed-files.txt --evidence-file docs/evidence/2954/evidence.json --report docs/evidence/2954/pre-ready-2954.json` | `docs/evidence/2954/pre-ready-2954.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 非 FAIL | 门禁 0 FAIL | 任一 P FAIL；P13 未 push；P14 provenance 失配；P5 `E_GATE_SCOPE_UNBOUND` | dev |

### 6. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 修后工作树 + `tmp/evidence-2954/red-symbol-fixture.go`（含 `func GetSites(c *gin.Context)` 与 `handlers.GetSites` 引用） | `bash scripts/verify-2954.sh r1` | `docs/evidence/2954/R1-dead-handler-removed.txt` | 5 token 相等；红样两计数均为 1 | 红样未命中（`RED_DETECT_*=0`）→ 断言空转，FAIL |
| R2 | 修后工作树 + 冻结基线（87 行） | `bash scripts/verify-2954.sh r2` | `docs/evidence/2954/R2-build-gate-unchanged.txt` | 7 token 相等；`--report` 指标与删除前逐字一致 | 指标漂移（说明改动溢出）或基线被改（`BASELINE_MISS>0`）→ FAIL |
| R3 | 修后 HEAD 干净树 + 已 push `origin/issue-2954` | `pre-ready-check.sh` | `docs/evidence/2954/pre-ready-2954.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 7. Artifact Provenance

- 文本产物首行统一 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；`docs/evidence/2954/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 合同产物（恰好 3 份）：`docs/evidence/2954/R1-dead-handler-removed.txt`、`docs/evidence/2954/R2-build-gate-unchanged.txt`、`docs/evidence/2954/pre-ready-2954.json`。
- 自由产物（非合同产物）：`docs/evidence/2954/evidence.json`、`docs/evidence/2954/plan.md`、`docs/evidence/2954/work-summary.md`、`docs/evidence/2954/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 静态符号扫描 + 检测器红样（无 UI、无运行时） |
| R2 | static | 构建 + 手写绑定闸指标零变化 |
| R3 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 | 未锁定时的处理 |
|---|---|---|---|
| D1 | 删除 `GetSites`（不接线、不改写为读 DB） | 依赖文件 `data/sites.json` 不存在；真实语义已由 `siteHandler.ListSites` 提供 | 已锁定 |
| D2 | 不改 `backend/main.go` 路由表、不改 `docs/spec/api/api.md` §4.1 | 网点列表契约不变（`ListSites` 承担） | 已锁定 |
| D3 | 不改 `docs/ops/bind-handwritten-baseline.txt` / `docs/ops/bind-exit-anchors.txt` | `GetSites` 无 `c.ShouldBind*` 站点、不在锚点集 | 已锁定；若指标漂移 → 有溢出改动，判 FAIL |
| D4 | 不新增全仓「未接线 handler」闸门 | #2951 D 已锁定（12 个候选里 7 个 helper、静态可判性不足）；同类决策单点进行 | 已锁定 |
| D5 | 不处理同族 `GetBrandConfig`（#2955）与 `BatchImportInstruments`（父单裁定不动作） | 范围外 | 已锁定 |
| D6 | `historical_baseline` = `GetSites` 仍在 `api.go`（3 行）；`target_semantics` = 已删除且零引用 | 本计划锁定两面口径 | 已锁定 |

### 10. Out of Scope

- **不接线** `GetSites`、**不补** `data/sites.json`。
- **不改** `backend/main.go`、`docs/spec/api/api.md`、`docs/ops/bind-handwritten-baseline.txt`、`docs/ops/bind-exit-anchors.txt`。
- **不处理** `GetBrandConfig`（#2955 已受理）与 `BatchImportInstruments`（父单 #2953 裁定不动作）。
- **不新增** 全仓未接线 handler 闸门（D4）。
- **不跑全量** `go test ./...`（Gate Scope local → 看板 #2450）。

### 11. 决策反思矩阵

| # | 维度 | 结论 |
|---|---|---|
| B1 | 遗留现象 | 未接线 handler `GetSites` 留在 `backend/handlers`，函数体读一个不存在的文件 |
| B2 | 直接原因 | 早期静态原型（`data/sites.json`）遗留，后续真实实现走 `ListSites` 但没删旧入口 |
| B3 | 根因 | 没有「路由是否注册」的持续对照（同 #2955 B3） |
| B4 | 为何没被发现 | 无调用方、无测试、无文档引用 → 任何闸门都不会扫到它 |
| B5 | 同类站点扫描 | 父单 #2953 已做；本单只处理 `GetSites` |
| B6 | 修复口径 | 纯删除 + 编译即证；依赖文件缺失作为「接线无意义」的证据 |
| B7 | 回归防线 | R1 检测器红样 + R2 指标零变化（防改溢出/基线误改） |
| B8 | 残留风险 | 运行期若有人强行在部署目录放 `data/sites.json` 也无法再被服务（该端点从未注册，无行为变化） |

### 12. Files（变更文件清单）

- `backend/handlers/api.go`
- `scripts/verify-2954.sh`
- `docs/evidence/2954/R1-dead-handler-removed.txt`
- `docs/evidence/2954/R2-build-gate-unchanged.txt`
- `docs/evidence/2954/pre-ready-2954.json`
- `docs/evidence/2954/evidence.json`
- `docs/evidence/2954/plan.md`
- `docs/evidence/2954/work-summary.md`
- `docs/evidence/2954/changed-files.txt`

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 行级证据由 `scripts/verify-2954.sh`（删除生效 + 红样 + 构建 + 闸门指标零变化）承担；批次全量随 #2450 波次执行。
> 若 #2450 在 `/work` 前关闭或换波，必须重新绑定看板后再跑门禁（P5 会以 `E_GATE_SCOPE_UNBOUND` 拦下）。

### Workload

- Size: M
- Basis: 2 个非证据文件（`api.go` 删 3 行 + 新证据执行器）+ 3 条证据行（R1–R3）；零 migration、零路由/契约变更、零前端
- Confidence: high（引用面已实测为零；删除后编译即证；闸门指标零变化可机械断言）

## Dependencies

- 无

### 13. 部署侧与后续

- 纯死代码删除，无部署侧回评需求，无运行期行为变化。
- 后续：`api-endpoint-check --coverage` 的 `missing=188` 与本单无关（`GetSites` 从未注册、未被文档声明为独立端点）。

*Model: DeepSeek V4.1 Flash 1017*

