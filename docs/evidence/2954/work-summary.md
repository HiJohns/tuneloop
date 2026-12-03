# Work Summary — #2954 [Sub-task of #2953] 删除死 handler `GetSites`

## 修改内容

- **C1 `backend/handlers/api.go`**：删除 `GetSites`（原 `:1092-1094` 的 3 行 `c.File("data/sites.json")` 桩 + 其后空行），其余内容不动。
- **C2 `scripts/verify-2954.sh`（新增）**：证据执行器
  - `r1`：符号扫描（`^func GetSites\(` 定义数 / `handlers.GetSites\b` 引用数 / api.go 是否仍在）+ 红样 fixture（含同形签名与引用）自证检测器不空转；
  - `r2`：`go build ./...` / `go vet ./handlers` / 编译冒烟 `go test ./... -run '^$'` + `scripts/scan-bind-code.sh --report` 手写绑定闸指标零变化。
- **基线同步**：分支从 `origin/develop` 重新同步（`01f9dc5ee`，已含依赖 #2951 的 merge `f5700cff9`）后，手写绑定闸指标由 88 降为计划冻结值 **87**；未修改 `docs/ops/bind-handwritten-baseline.txt`（D3）。
- **执行器健壮性**：`scripts/verify-2954.sh` 的锁目录改为 `scripts/lock-dir.sh` 唯一解析（不再硬编码 `/tmp/opencode/locks`），并为编译冒烟补齐一次性 PG 环境（`127.0.0.1:15433`，`tuneloop_test_2954`，与 #2934/#2955/#2958 同口径）——否则 handlers 的 `TestMain` 会因无测试库直接 FATAL。

## 涉及文件

| 文件 | 类型 |
|---|---|
| backend/handlers/api.go | 删除死 handler |
| scripts/verify-2954.sh | 证据执行器 |
| docs/evidence/2954/* | 证据（plan / R1 / R2 / evidence.json / summary / changed-files / pre-ready） |

- **Commit（fix）**：5b00d16ab（其前置实现提交 153f3153c 为同一 Issue 的删除提交）
- **Commit（merge origin/develop）**：e70de04cb

## Remote

- `remote: origin/issue-2954; fix=5b00d16ab pushed=yes; evidence pushed=yes`

## 验证层级（#70 / #2651 / Gate Scope）

- **Gate Scope: local**，`Gate-Board: #2450`（`state=OPEN`，`type:batch`）。
- 本地执行：`go build ./...` + `go vet ./handlers` + 编译冒烟（`go test ./... -run '^$'`）+ 手写绑定闸指标；全量 `go test ./...` 由批次看板 #2450 承担（P5 采信）。

## 红绿实证（静态删除类，红样 = 检测器可证伪）

- 修前（基线）：`^func GetSites\(` 命中 1；本单删除后 → **0**；`handlers.GetSites\b` 引用 0 → 保持 0。
- 红样 fixture（含 `func GetSites(...)` 与 `handlers.GetSites` 引用）被同一检测器命中（`RED_DETECT_DEFS=1`、`RED_DETECT_REFS=1`）——证明「0 命中」不是空转结果。

```
GETSITES_DEFS=0
HANDLERS_GETSITES_REFS=0
API_GO_PRESENT=1
RED_DETECT_DEFS=1
RED_DETECT_REFS=1
```

## Accepted Plan 对照（2/2 变更点 + 3/3 证据行）

| 计划项 | 状态 |
|---|---|
| C1 删除 `GetSites`（api.go） | PASS |
| C2 新增 `scripts/verify-2954.sh`（r1 删除生效 + 红样；r2 构建 + 指标零变化） | PASS |

## Evidence Contract（R1–R3 全部 PASS）

| 行 | 命令 | 结果 | 产物 |
|---|---|---|---|
| R1 | `bash scripts/verify-2954.sh r1 > docs/evidence/2954/R1-dead-handler-removed.txt 2>&1` | PASS | `docs/evidence/2954/R1-dead-handler-removed.txt` |
| R2 | `bash scripts/verify-2954.sh r2 > docs/evidence/2954/R2-build-gate-unchanged.txt 2>&1` | PASS | `docs/evidence/2954/R2-build-gate-unchanged.txt` |
| R3 | `pre-ready-check.sh 2954 …` | PASS | `docs/evidence/2954/pre-ready-2954.json` |

- `docs/evidence/2954/evidence.json`：schema v1，3 行各一条记录、`pass=true`、`dirty=false`、`build=1.0.5b00d16ab`、`commit=5b00d16ab`、`plan_sha256=d17d9d61`。

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions（实测值） |
|---|---|---|---|---|
| R1 | 修后工作树 + 红样 fixture（同形签名 + `handlers.GetSites` 引用） | `bash scripts/verify-2954.sh r1` | `docs/evidence/2954/R1-dead-handler-removed.txt` | GETSITES_DEFS=0、HANDLERS_GETSITES_REFS=0、API_GO_PRESENT=1、RED_DETECT_DEFS=1、RED_DETECT_REFS=1 |
| R2 | 修后工作树 + 冻结基线（87 行） | `bash scripts/verify-2954.sh r2` | `docs/evidence/2954/R2-build-gate-unchanged.txt` | BUILD_EXIT=0、VET_EXIT=0、COMPILE_SMOKE_EXIT=0、HANDWRITTEN_BIND_SITES=87、BASELINE_MISS=0、UNRESOLVED=0、BASELINE_ROW_COUNT=87 |
| R3 | 修后 HEAD 干净树 + 已 push | `pre-ready-check.sh` | `docs/evidence/2954/pre-ready-2954.json` | summary.result=PASS、fail=0、P12/P13/P14 PASS、P5 非 FAIL |

## 矩阵 n/n（3/3）

| 矩阵行 | 状态 | 证据 |
|---|---|---|
| R1 `GetSites` 已移除且无残留引用 | PASS | `docs/evidence/2954/R1-dead-handler-removed.txt` |
| R2 构建 + 手写绑定闸零变化 | PASS | `docs/evidence/2954/R2-build-gate-unchanged.txt` |
| R3 门禁 | PASS | `docs/evidence/2954/pre-ready-2954.json` |

## 被翻转 / 保持的既有断言（F1–F6 执行结果）

| # | 断言 | 结果 |
|---|---|---|
| F1 | `grep -c "func GetSites(" backend/handlers/api.go`：1 → 0 | 翻转完成（GETSITES_DEFS=0） |
| F2 | `handlers.GetSites\b` 引用保持 0 | 保持（HANDLERS_GETSITES_REFS=0） |
| F3 | `/api/common/sites` → `siteHandler.ListSites` 保持 | 未改 `backend/main.go` |
| F4 | `docs/spec/api/api.md` §4.1 保持 | 未改文档 |
| F5 | 手写绑定闸指标 87 / 0 / 0 | 保持（HANDWRITTEN_BIND_SITES=87、BASELINE_MISS=0、UNRESOLVED=0、BASELINE_ROW_COUNT=87） |
| F6 | 同族 `GetBrandConfig`(#2955) / `BatchImportInstruments` 不动作 | 未扩面 |

## 同类路径对称扫描

```
grep -rn "func GetSites(" backend/handlers/api.go        -> 0（已删除）
grep -rn "handlers\.GetSites\b" backend                  -> 0（无残留引用）
grep -rn "GetSites" backend frontend-pc/src frontend-mobile/src
  -> 仅 GetPublicSites / ListSites 等不同符号（未受影响）
```

## Dependency Order / 验收规则

- `## Dependencies`：无（原依赖 #2951 已 `status:done` 并合入 develop `f5700cff9`；本分支已同步该基线）。
- 未修改任何验收工具/规则（未改 `scan-bind-code.sh`、未改基线/锚点、未改 pre-ready 规则）。
- 无 out-of-scope 用户可见缺陷被口头延期（同族 handler 已在 `## Out of Scope` 显式排除）。

## 部署侧

- 纯死代码删除，无运行期行为变化（该端点从未注册），无部署侧回评需求。

*Model: DeepSeek V4.1 Flash 1017*
