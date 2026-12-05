## Work Summary — #3042（Rev 2，`TestFieldLabel3030` 夹具改生产形状）

### 修改内容

1. **B1 夹具形状**：`bind3030TypeErr` 由 `map[string]int` 目标改为 reflect.StructOf
   单字段探针（字段名 Probe、类型 string、struct tag 为 json:"<field>"），与 gin
   `ShouldBindJSON` 解到 handler 结构体的形状一致；返回 `(error, UnmarshalTypeError.Field)`。
   map 目标是否填 `Field` 随工具链变化（≤1.25 空、≥1.27 已填），不能作为夹具依据。
2. **B2 夹具自证**：每行断言 `Field == row.field`，累计 `FIELD_MATCH`；不等于 72 →
   t.Fatalf。夹具形状被改坏时立刻可发现。
3. **B3 空 Field 负例（工具链无关）**：显式构造
   `&json.UnmarshalTypeError{Value:"string", Type: reflect.TypeOf(0), Field: ""}`，
   断言 `Message(fieldless) == FallbackMessage`，记 `MAP_SHAPED_FALLBACK=1`；锁定 `render`
   的空 `Field` 兜底分支，不依赖标准库对 map 目标的行为。
4. **B4 注释纠正**：`bind3030TypeErr` 头注写明「结构体字段才稳定有 `Field`；map 目标随工具链变化」。
5. **B5 证据生成器**：新增 `scripts/verify-3042.sh`（r1–r4），每个模式显式
   GOTOOLCHAIN=go1.25.0（fail-closed，`go version` 不符即 `INFRA:TOOLCHAIN_UNAVAILABLE` exit 2）。
6. **未改产品代码**：`backend/bindmsg/bindmsg.go` 称呼表与 `render` 分支逐字不变，
   `backend/handlers/**` 零改动（D2/D3）。

### 涉及文件

- `backend/bindmsg/bindmsg_3030_test.go`（夹具 + FIELD_MATCH + 空 Field 负例）
- `scripts/verify-3042.sh`（新增，r1–r4）
- `docs/evidence/3042/plan.md`、`docs/evidence/3042/evidence.json`、
  `docs/evidence/3042/R1-type-face.txt`、`docs/evidence/3042/R2-red-green.txt`、
  `docs/evidence/3042/R3-package-regression.txt`、`docs/evidence/3042/R4-legacy-contract.txt`、
  `docs/evidence/3042/work-summary.md`、docs/evidence/3042/changed-files.txt、
  docs/evidence/3042/pre-ready-3042.json

### Commit

- fix：`2ca8b4c8b` fix(issue-3042): bindmsg 类型错误面夹具改生产形状（结构体探针 + FIELD_MATCH 自证）
- Remote：origin/issue-3042；fix=2ca8b4c8b pushed=yes；evidence=554db8e6c pushed=yes（报告提交在 gate PASS 后追加）

### 验证层级

- 定向（本单全部本地验证，Gate Scope: local / Gate-Board #2450）：
  `GOTOOLCHAIN=go1.25.0 go test ./bindmsg -run '^TestFieldLabel3030$' -count=1 -v`（r1）、
  `-run '^Test' -count=1 -v`（r3，19 用例）、波次 commit `c1082193f` 上的红绿隔离（r2）、
  #3030 R1 生成器在 tmp 隔离目录重跑（r4）。全部经 heavy-run.sh 持 host 锁。
- 全量：由 Gate-Board #2450 波次承担（本单不本地跑全量）。

### 红绿实证（同码换夹具，R2）

- 红（波次 commit `c1082193f` 提交态旧夹具 + GOTOOLCHAIN=go1.25.0）：
  `OLD_FIXTURE_EXIT=1`、`OLD_TYPE_MSGS=0`、`OLD_FALLBACK_ROWS=72`（逐行
  `type message = "参数不合法，请检查后重试"`）。
- 绿（同一棵树只替换 `backend/bindmsg/bindmsg_3030_test.go`）：
  `NEW_FIXTURE_EXIT=0`、`NEW_TYPE_MSGS=72`、`NEW_FIELD_MATCH=72`、`ONLY_TEST_FILE_CHANGED=1`。
- 工具链对照（Rev 1 升级依据）：同一旧夹具在 go1.27.4 上直接绿（`Field` 已被填充），
  因此平台必须钉定 go1.25.0。

### Accepted Plan 对照（Rev 2，6/6）

1. B1 夹具结构体化 — 完成 ✅
2. B2 `FIELD_MATCH` 自证 — 完成 ✅
3. B3 空 Field 负例（显式构造）— 完成 ✅
4. B4 注释纠正 — 完成 ✅
5. B5 证据执行器 r1–r4 + toolchain fail-closed — 完成 ✅
6. B6 证据与总结（plan/evidence/R1–R4/summary/changed-files/pre-ready）— 完成 ✅

### 矩阵 n/n

- B1+B2+B3 类型错误面夹具结构体化并自证 — PASS（docs/evidence/3042/R1-type-face.txt）
- B1 同码换夹具：波次 commit 上旧夹具红 / 新夹具绿 — PASS（docs/evidence/3042/R2-red-green.txt）
- B1+B2 包级不回归 — PASS（docs/evidence/3042/R3-package-regression.txt）
- #3030 R1 契约在修后重新可复现（台账不写） — PASS（docs/evidence/3042/R4-legacy-contract.txt）

### Evidence Contract（4/4）

| 行 | 结果 | 产物 | 关键 token |
|---|---|---|---|
| R1 | PASS | docs/evidence/3042/R1-type-face.txt | TEST_EXIT=0、LABELS_3030=72、TYPE_MSGS=72、FIELD_MATCH=72、DUAL_SPELLING_OK=72、LABEL_ASCII_LEAK=0、MAP_SHAPED_FALLBACK=1、UNKNOWN_FALLBACK=1、# bindmsg TESTS_PASSED=1 |
| R2 | PASS | docs/evidence/3042/R2-red-green.txt | WAVE_COMMIT=c1082193、OLD_FIXTURE_EXIT=1、OLD_TYPE_MSGS=0、OLD_FALLBACK_ROWS=72、NEW_FIXTURE_EXIT=0、NEW_TYPE_MSGS=72、NEW_FIELD_MATCH=72、ONLY_TEST_FILE_CHANGED=1 |
| R3 | PASS | docs/evidence/3042/R3-package-regression.txt | PKG_TESTS_EXECUTED=19、PKG_TESTS_PASSED=19、PKG_TESTS_FAILED=0 |
| R4 | PASS | docs/evidence/3042/R4-legacy-contract.txt | LEGACY_R1_RC=0、LEGACY_TYPE_MSGS=72、LEGACY_LABELS_3030=72、LEGACY_ARTIFACT_UNTOUCHED=1 |

每份产物首行 provenance：`# build=1.0.2ca8b4c8b # commit=2ca8b4c8bf30a9af6ef544162f830af05cef7b35 # dirty=false`，
第二行 `GENERATED_AT_HEAD=<sha>`，第三行 `# toolchain=go1.25.0`。
账本：`docs/evidence/3042/evidence.json`（4 行全部 pass=true，plan_sha256=405128a0…）。

### G0 Golden Acceptance

| 矩阵行 | fixture | entry | artifact | assertions |
|---|---|---|---|---|
| R1 | 72 行夹具 + 每行结构体探针 + 错误类型载荷 | bash scripts/verify-3042.sh r1 | docs/evidence/3042/R1-type-face.txt | 8 token + 守卫 TESTS_PASSED=1 + TEST_EXIT=0 |
| R2 | 波次 commit 提交态旧夹具 / 新夹具（仅差一个文件） | bash scripts/verify-3042.sh r2 | docs/evidence/3042/R2-red-green.txt | 8 token（红 3 + 绿 3 + 隔离 2） |
| R3 | bindmsg 全包 19 用例 | bash scripts/verify-3042.sh r3 | docs/evidence/3042/R3-package-regression.txt | 3 token |
| R4 | #3030 R1 生成器 + tmp 隔离目录 | bash scripts/verify-3042.sh r4 | docs/evidence/3042/R4-legacy-contract.txt | 4 token |

### 依赖 / 验收规则

- 依赖：无（计划已声明）。本单未修改任何验收工具或验收规则：
  既有的 `scripts/verify-3030.sh` / `scripts/go-test-guard.sh` 逐字未改（R4 的
  `LEGACY_ARTIFACT_UNTOUCHED=1` 同时证明 `docs/evidence/3030` 台账未被动过）。
- Gate Scope: local + Gate-Board #2450（OPEN，`type:batch`），本单不本地跑全量。

### 人工/部署侧

- 无。本单只改测试夹具与证据脚本，无 migration、无 API/DB、无 UI。

### Pre-ready gate

```bash
pre-ready-check.sh 3042 \
  --summary-file docs/evidence/3042/work-summary.md \
  --changed-files docs/evidence/3042/changed-files.txt \
  --evidence-file docs/evidence/3042/evidence.json \
  --fix-commit 2ca8b4c8bf30a9af6ef544162f830af05cef7b35 \
  --affected-cmd "cd backend && GOTOOLCHAIN=go1.25.0 go test ./bindmsg -run '^TestFieldLabel3030$' -count=1" \
  --gate-adapter go --gate-lock-scope host \
  --report docs/evidence/3042/pre-ready-3042.json
```

- 结果：RESULT: PASS（P1/P2/P3/P4/P5/P6/P11/P12/P13/P14/P17/P18/P19/P20 全 PASS；
  P7/P8/P9/P10/P15/P16 N/A）。P5 由 Gate-Board #2450（OPEN，type:batch）承担，本单不本地跑全量。
- 报告：docs/evidence/3042/pre-ready-3042.json（plan_sha256=405128a0…）



*Model: DeepSeek V4.1 Flash 1017*
