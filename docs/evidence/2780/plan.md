## Accepted Plan — #2780 gate-wave 红项归因：`backend/service` 的 `TestParseHeaderRow` 是 #2579 遗留的过期断言（改测试，不改产品代码）

### 0. 结论与范围

**归因（已逐行核对）**

- 失败用例：`backend/service/instrument_test.go:288 TestParseHeaderRow` 的 `english_headers` / `chinese_headers` / `mixed_headers` 三个子用例（与 Issue 的 tests 列表逐字一致）。
- 直接原因：该表仍期望 `brand` 被映射（`want` 含 `"brand": 0`），而 `backend/service/instrument.go:25-35` 的 `headerMap` 已在 **#2579（`34aba1b37`，2026-11-26）** 移除 `brand`/`model`/`monthly_rate`/`stock`（#2579 D10：导出字段白名单 = `headerMap` 键，无数据源字段不得以「200 + 空列」掩盖）。
- 因此 `parseHeaderRow` 对 `"brand"` 返回空映射项 → `len(got)=1 != len(want)=2` → 三个子用例失败；`unknown_headers` 仍通过（所以只有 3 个 subtest 上榜）。
- **不是环境失败**：本包无 DB/外部依赖（`backend/service` 仅 `instrument_test.go`，用例都是纯函数）；Issue 里贴的日志尾巴是同一波次 `backend/services` 包的 DB 报错（交叉污染），与本包失败无因果关系。
- **不是产品缺陷**：`headerMap` 的收敛是 #2579 的既定契约；需要修的是**过期断言**。

**本单范围**：把 `TestParseHeaderRow` 对齐现行 `headerMap`，并补一条「已移除字段不得被重新接受」的守卫子用例（避免 #2579 的收敛再次被静默回滚）。**不改产品代码、不改 `headerMap`、不改其它包**。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 现行白名单 | `headerMap`（`backend/service/instrument.go:25-35`）= `sn/识别码`、`category_name/分类名称`、`level/级别`、`daily_rate/日租金`、`deposit/押金`、`overdue_daily_fee/逾期租金`、`status/状态`、`description/描述`、`images/图片URL` |
| 已移除字段 | `brand`、`model`、`monthly_rate`、`stock`（#2579 D10；`grep -n '"brand"' backend/service/instrument.go` 仅剩注释行 `:289`） |
| 失败断言 | `instrument_test.go:298-320`：三组 `headerRow` 都带 `brand`，`want` 含 `"brand": 0` |
| 同文件其它用例 | `TestParseFloat` 中对 `monthly_rate` 的使用只是 `parseFloat` 的 `field` 形参（错误信息标签），**不涉及白名单**，不需改 |
| 包依赖 | `backend/service` 无 `TestMain`、无 DB/Gin 依赖 → `go test ./service` 秒级、可安全在 gate 里跑 |
| 上游契约 | #2579 的导出白名单测试在 `backend/service/instrument.go` 的 `ExportFieldNames`/`IsExportField`；本单**不触碰** |
| 损坏输入拒绝 | 若有人把 `brand` 重新加回 `headerMap`，R2 的守卫子用例必须判红（本次新增） |
| 交叉污染说明 | Issue 的 `log tail` 属于 `backend/services`（#2781，环境失败，已单独结案）；本单证据只跑 `./service`，避免再次串包 |

### 2. 语义变更：被翻转的既有断言

| 位置 | 旧期望 | 新期望 | 理由 |
|------|--------|--------|------|
| `TestParseHeaderRow/english_headers` | `headerRow=["brand","category_name"]` → `{brand:0, category_name:1}` | `["sn","category_name"]` → `{sn:0, category_name:1}`（仍覆盖「英文表头 + 列序」） | `brand` 已不在白名单；用 `sn` 保持「两列/索引」断言强度 |
| `TestParseHeaderRow/chinese_headers` | `["品牌","分类名称"]` → `{brand:0, category_name:1}` | `["识别码","分类名称"]` → `{sn:0, category_name:1}` | 同上（中文表头路径） |
| `TestParseHeaderRow/mixed_headers` | `["brand","分类名称"]` → `{brand:0, category_name:1}` | `["sn","分类名称"]` → `{sn:0, category_name:1}` | 同上（混排路径） |
| `TestParseHeaderRow/unknown_headers` | `["unknown1","unknown2"]` → `{}` | **保持不动** | 未知表头忽略语义不变 |
| 新增子用例 `legacy_fields_ignored` | —（不存在） | `["brand","model","monthly_rate","stock","category_name"]` → `{category_name:4}`（`len=1`） | 守卫 #2579 D10：已移除字段不得被重新映射（重新加回会立刻判红） |

**合计翻转：3 个子用例的 fixture/期望；新增 1 个守卫子用例**；产品代码零改动。

## Core Update

无（`docs/spec/api/api.md` / `docs/spec/ui/ui.md` 等核心文档均不涉及；本单只对齐既有测试与既有 `headerMap` 契约）。

## 3. 实现要点（逐项，含验证方式）

### 3.1 `backend/service/instrument_test.go`

`TestParseHeaderRow`（`:288` 起）：

```go
tests := []struct{ name string; headerRow []string; want map[string]int }{
    {"english headers", []string{"sn", "category_name"}, map[string]int{"sn": 0, "category_name": 1}},
    {"chinese headers", []string{"识别码", "分类名称"}, map[string]int{"sn": 0, "category_name": 1}},
    {"mixed headers", []string{"sn", "分类名称"}, map[string]int{"sn": 0, "category_name": 1}},
    {"unknown headers", []string{"unknown1", "unknown2"}, map[string]int{}},
    {"legacy fields ignored", []string{"brand", "model", "monthly_rate", "stock", "category_name"}, map[string]int{"category_name": 4}},
}
```

- 断言保持原有的「长度 + 逐键索引」双重校验（禁止只断言长度，否则索引错位会漏检）。
- 新增子用例必须显式断言 `len(got)==1` 且 `got["category_name"]==4`（同时证明「未知列被跳过、已知列仍按原索引」）。

### 3.2 证据执行器 `scripts/verify-2780.sh`

- `r1`：红绿——`git worktree add --detach tmp/wt-2780-red <FIX>^`（throwaway，结束 remove+prune）跑 `go test ./service -run '^TestParseHeaderRow$'` → 必须 FAIL（红）；HEAD 跑同命令 → PASS（绿）。
- `r2`：守卫子用例（`-run '^TestParseHeaderRow$/^legacy_fields_ignored$'`）+ `gofmt -l`。
- `r3`：`go build ./...` + 编译冒烟 `go test ./... -run '^$'`。
- 重命令经 `scripts/heavy-run.sh`（#2651）；产物只打印 token 与 `--- PASS/FAIL` 行（P20）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `TestParseHeaderRow` 红绿（修前 FAIL / 修后 PASS） | `backend/service/instrument_test.go` | `bash scripts/verify-2780.sh r1` | 修前 worktree（`<fix>^`）vs 修后 HEAD | 后端 | `RED_EXIT!=0`（`RED_FAIL=1`）、`RED_FAILED_SUBTESTS=3`、`GREEN_EXIT=0`、`GREEN_PASS=1` | R1 |
| R2 已移除字段守卫（brand/model/monthly_rate/stock 不得被映射） | `backend/service/instrument_test.go` | `bash scripts/verify-2780.sh r2` | 修后 HEAD；`-run '^TestParseHeaderRow$/^legacy_fields_ignored$'` | 后端 | `LEGACY_IGNORED=1`、`LEGACY_COUNT=1`、`LEGACY_INDEX=4`、`GOFMT_DIFF=0` | R2 |
| R3 编译 / 编译冒烟 | `backend/service/instrument_test.go` | `bash scripts/verify-2780.sh r3` | 修后工作树（重命令经 `scripts/heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `<fix>^` 的 `backend/service/instrument_test.go`（仍含 brand 期望）；HEAD 修后版本 | `go test ./service -run '^TestParseHeaderRow$'`（`verify-2780.sh r1`） | `docs/evidence/2780/R1-redgreen.txt` | 首行 provenance + `RED_TREE=<fix>^`；RED 段 `--- FAIL` 且 `RED_FAILED_SUBTESTS=3`（english/chinese/mixed）；GREEN 段 `ok tuneloop-backend/service` 且 `GREEN_PASS=1`；末行 `# RESULT=PASS` | 修前也 PASS（说明红样本取错）、修后仍 FAIL、红样本子用例数不为 3 → FAIL |
| R2 | `headerRow=["brand","model","monthly_rate","stock","category_name"]` | `go test ./service -run '^TestParseHeaderRow$/^legacy_fields_ignored$'` | `docs/evidence/2780/R2-legacy-guard.txt` | `LEGACY_IGNORED=1`（`len(got)==1`）、`LEGACY_COUNT=1`、`LEGACY_INDEX=4`、`GOFMT_DIFF=0`（`instrument_test.go`） | 把 `brand` 加回 `headerMap` 后本用例仍 PASS（守卫失效）、只断言长度不看索引（索引错位漏检）→ FAIL |
| R3 | 修后工作树 | `bash scripts/verify-2780.sh r3` | `docs/evidence/2780/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 编译失败 / 冒烟非 0 → FAIL |

### Assertions（G0 通用口径）

- **headers**：3 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位> # dirty=false`；`commit` = 本单 `fix(issue-2780)` 提交；`evidence.json` 三者一致（P14）。
- **title/section order**：R1 段序 `RED` → `GREEN` → token 块；R2 为单段 token 块。
- **row count**：R1 的 RED 段 `--- FAIL` 行数 = 3（三个子用例）。
- **ID set**：RED 段失败的子用例名集合恰为 `english_headers`/`chinese_headers`/`mixed_headers`。
- **language**：token 名全大写英文；断言值只允许 `0/1/<整数>`。
- **derived values**：`LEGACY_INDEX` 取实测索引（4），不由断言文本推断。
- **negative**：见 G0 各行 negative 列。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 全量套件长期红（自 2026-11-26） | #2579 移除 `brand` 等死字段 | 测试未随白名单收敛 | 该测试不在任何 issue 的定向 gate 内 | `backend/service` 包内其它白名单断言 | 测试 | R1 红绿 | R2 守卫子用例 |
| 波次把测试过期当产品缺陷 | 波次首次跑到该包 | triage 未区分「测试过期」与「产品缺陷」 | 无 | 其它 `from:gate` 单 | 归因（本单） | 归因证据写入 R1 | 结论写入 Close 评论 |
| Issue 日志尾巴串包（贴了 `services` 的 DB 日志） | 波次日志切片 | 日志归属按包切分失败 | 无 | 同一波次多包失败 | 工作流仓库（HiJohns/opencode#298 附带记录） | 不适用 | 本单证据只跑 `./service` |
| 已移除字段被重新加回 | 未来改动 `headerMap` | 无反向守卫 | 无 | `ExportFieldNames`/`IsExportField` | 测试 | `LEGACY_IGNORED=1` | R2 |
| 只断言长度导致索引错位漏检 | 简化断言 | 断言强度不足 | 无 | `parseHeaderRow` 全部子用例 | 测试 | 长度+索引双断言 | R2 |
| 修前红样本取错（拿到已修版本） | 用 HEAD 当 red | worktree 基线错误 | 无 | red-green 类证据 | 执行器 | `RED_TREE=<fix>^` 断言 | R1 |
| 包级 DB 依赖误判 | 看到 DB 日志就归 env | 未核对包内测试依赖 | 无 | `backend/service` vs `backend/services` | 归因 | 本单只跑 `./service`（无 DB） | §1 记录 |
| 修复越界改产品代码 | 为过测试回加 `brand` | 改错层 | 无 | `headerMap` | 决策锁定 | D1 锁定「只改测试」 | Decision Lock |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 只改**测试**，不改 `headerMap`、不回加 `brand`/`model`/`monthly_rate`/`stock` | Architect | 本计划接受即锁定 | 回加字段会推翻 #2579 D10（导出白名单=有数据源字段），并让「200+空列」缺陷复活 |
| D2 用 `sn` 替换 `brand` 保持「两列 + 索引」断言强度；不得退化为只断长度 | Architect | 本计划接受即锁定 | 只断长度会漏掉索引错位（`parseRow` 依赖索引取值） |
| D3 新增 `legacy_fields_ignored` 守卫子用例（已移除字段不得被映射） | Architect | 本计划接受即锁定 | 无守卫时任何人都能悄悄回加字段而测试全绿 |
| D4 本单**不**处理 `backend/service` 之外的波次失败（`backend/services` 的 DB 环境失败已在 #2781 结案） | Architect | 本计划接受即锁定 | 混入 env 修复会让「测试过期」与「环境配置」两个验收面互相阻塞 |
| D5 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单跑定向用例 + 编译冒烟 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若看板关闭/换波，`/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2780 --summary-file tmp/pre-ready-2780-summary.md --changed-files tmp/pre-ready-2780-changed.txt --evidence-file docs/evidence/2780/evidence.json --report docs/evidence/2780/pre-ready-2780.json`
- 行级验证：`bash scripts/verify-2780.sh r1 r2 r3`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担（本单只改一个测试文件）。
- 部署侧：无（测试代码，不影响运行期）。

## Out of Scope

- `backend/services` 的 DB 环境失败（#2781，已作为环境问题结案；分诊与波次环境归 HiJohns/opencode#298）。
- 波次日志「包名/日志尾巴串包」问题：记录在 HiJohns/opencode#298 的处理范围内，本单不改 gate-wave。
- `backend/service` 其它测试是否也随 #2579 过期：本单已 `grep` 核对（只有 `TestParseHeaderRow` 断言了已移除字段；`TestParseFloat` 的 `monthly_rate` 仅为形参标签）→ 不扩面。
- `ExportFieldNames` / `IsExportField` 的既有测试与 `headerMap` 内容本身：不动（#2579 契约）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2780.sh r1` | `docs/evidence/2780/R1-redgreen.txt` | exit 0 且含 `RED_TREE=`（=`<fix>^` 全 sha）、`RED_FAIL=1`、`RED_FAILED_SUBTESTS=3`、`GREEN_PASS=1`、`GREEN_EXIT=0`、`R1_OK=1` | PASS（6 项 token 全为期望值） | 红样本不 FAIL、红样本子用例数≠3、修后仍 FAIL → FAIL | dev |
| R2 | `bash scripts/verify-2780.sh r2` | `docs/evidence/2780/R2-legacy-guard.txt` | exit 0 且含 `LEGACY_IGNORED=1`、`LEGACY_COUNT=1`、`LEGACY_INDEX=4`、`GOFMT_DIFF=0`、`R2_OK=1` | PASS（5 项 token 全为期望值） | `brand` 回加后仍 PASS（守卫失效）、索引不为 4（跳过逻辑错）、gofmt 差异 → FAIL | dev |
| R3 | `bash scripts/verify-2780.sh r3` | `docs/evidence/2780/R3-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`R3_OK=1` | PASS（3 项 token 全为期望值） | 编译失败 / 编译冒烟非 0 → FAIL | dev |

### Files（变更文件清单）

- `backend/service/instrument_test.go`
- `backend/service/instrument.go`（只读：白名单来源）
- `scripts/verify-2780.sh`
- `docs/evidence/2780/plan.md`
- `docs/evidence/2780/R1-redgreen.txt`
- `docs/evidence/2780/R2-legacy-guard.txt`
- `docs/evidence/2780/R3-build.txt`
- `docs/evidence/2780/evidence.json`
- `docs/evidence/2780/pre-ready-2780.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 定向单测红绿（worktree 基线 vs HEAD） |
| R2 | runtime | 守卫子用例 + gofmt |
| R3 | runtime | `go build` / 编译冒烟 |

### Workload

- Size: S
- Basis: 1 个测试文件（3 个子用例 fixture + 1 个新增子用例）+ 1 个证据执行器 + 3 份证据产物 + evidence.json；零产品代码、零 migration、零文档、无跨单依赖
- Confidence: high（失败子用例集合与 Issue 逐字一致；白名单来源与 #2579 提交已核实；本包无 DB 依赖）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2780/R1-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2780/R2-legacy-guard.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2780/R3-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

