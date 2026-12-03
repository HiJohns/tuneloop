## Work Summary — #2955 接线品牌配置端点（`GetBrandConfig`）

### 修改内容

- `backend/main.go`：在 `publicGroup`（`NoCache()`）内注册 `GET /api/common/brand-config`（登录前主题资源、无敏感字段 → 公开只读，D2/D5）。
- `backend/handlers/brand.go`：保留内置缺省为数据源（D4），新增 `brandConfigResponse` 并经 `toBrandConfigResponse` 单点映射 → 响应 `data` **恰好 4 个文档字段**（不再泄漏 `id`）；空/未知 `client_id` 仍回落 `default`。
- `backend/main_2955_test.go`（新增）：用 `setupAPIRoutes` 构造**生产注册树** + 一次性 PG（测试自举建库），断言路由存在、HTTP 200、`code=20000`、4 键契约、回落规则与 `TuneLoop Pro`。
- `docs/spec/api/api.md` §3.1（Core Update）：标注公开只读、`client_id` 回落规则、`data` 仅 4 字段（不含 `id`）、当前值为内置缺省。
- `scripts/verify-2955.sh`（新增）：证据执行器 r1–r3（生产注册树契约、契约负例 + 红样、构建/vet/编译冒烟/端点闸）。

### Commit / Remote

- fix: `95740dba2`（`feat(issue-2955): wire GET /api/common/brand-config with the documented contract`）
- remote: `origin/issue-2955@95740dba25341359240707e3d539b91e90399741`; fix=95740dba pushed=yes
- evidence commit: 见本轮 `docs(evidence): issue-2955` 提交（已 push）
- plan_sha256: `61c153e8c06d484b2a6067d61f3c6374a8c782f2df7465a4770474fb9fa4501f`（Accepted Plan 评论 id `IC_kwDORm6ATM8AAAABt2cBEw`）

### 验证层级

- 本单（Gate Scope local）：`go build ./...` + `go vet ./handlers` + 编译冒烟 `go test ./... -run '^$'` + 定向用例（`go test . -run '^TestBrandConfig2955'`）全部 exit 0。
- 全量 `go test ./...` 由批次看板 #2450（Gate-Board）承担，本单未重复跑全量。

### 红绿实证（契约负例）

- 红样本：把 `backend/handlers/brand.go` 的响应改回直出结构体（`"data": config`，含 `id`）→ `TestBrandConfig2955_Contract` **FAIL**（`RED_TEST_EXIT=1`、`RED_ID_KEY_PRESENT=1`）；
- 恢复后同一用例 **PASS**（`ID_KEY_ABSENT=1`），脚本校验 `BRAND_GO_RESTORED=1` + `git diff` 无残留。

### Accepted Plan 对照（4/4）

1. C1 路由注册（公开组）→ 完成
2. C2 响应收敛为 4 字段 + 注释（公开只读/回落/DB 化另立）→ 完成
3. C3 生产注册树 + 契约测试（`backend/main_2955_test.go`）→ 完成
4. C4 文档 §3.1 契约口径 + C5 证据执行器 → 完成

### Verification Matrix（4/4）

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 生产注册树含品牌路由且可返回契约 | PASS | `docs/evidence/2955/R1-wiring-contract.txt` |
| R2 契约负例：未知 client 回落 + 无 id 泄漏 + 强度红样 | PASS | `docs/evidence/2955/R2-contract-negative.txt` |
| R3 构建 + 编译冒烟 + 端点登记入闸 | PASS | `docs/evidence/2955/R3-build-gate.txt` |
| R4 门禁 | PASS | `docs/evidence/2955/pre-ready-2955.json` |

### Evidence Contract（4/4 PASS）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | `docs/evidence/2955/R1-wiring-contract.txt`（`ROUTES_HAS_BRAND=1` / `HTTP_STATUS=200` / `CODE=20000` / `DATA_KEYS=4` / `DEFAULT_BRAND_NAME=TuneLoop`） |
| R2 | PASS | `docs/evidence/2955/R2-contract-negative.txt`（`UNKNOWN_FALLBACK=1` / `PRO_BRAND_NAME=TuneLoop Pro` / `ID_KEY_ABSENT=1` / `RED_ID_KEY_PRESENT=1` / `RED_TEST_EXIT=1`） |
| R3 | PASS | `docs/evidence/2955/R3-build-gate.txt`（`BUILD_EXIT=0` / `VET_EXIT=0` / `COMPILE_SMOKE_EXIT=0` / `ENDPOINT_OK=1` / `ENDPOINT_UNKNOWN=0` / `ENDPOINT_TOTAL=1`） |
| R4 | PASS | `docs/evidence/2955/pre-ready-2955.json` |

证据包：`docs/evidence/2955/evidence.json`（schema 1，`dirty=false`，每一合同行恰好一条 `pass=true`）。

### G0 Golden Acceptance

- R1：fixture = 一次性 PG（测试自举）+ 真实 `setupAPIRoutes`；artifact = `docs/evidence/2955/R1-wiring-contract.txt`；断言 = 路由表含 `GET /api/common/brand-config`、真实请求 200 / `code=20000` / 4 键 / `TuneLoop`；负例 = 只有 handler 无路由（404）或 DB 守卫 500。
- R2：fixture = 4 个 `client_id` 形态 + 红树；artifact = `docs/evidence/2955/R2-contract-negative.txt`；断言 = 未知回落、`TuneLoop Pro`、无 `id`、红树 FAIL；负例 = 红树仍绿（断言测不到东西）。
- R3：fixture = 修后工作树 + 仅含该端点的清单文件；artifact = `docs/evidence/2955/R3-build-gate.txt`；断言 = 构建/vet/冒烟全 0、`OK=1 UNKNOWN=0 TOTAL=1`；负例 = `ENDPOINT_TOTAL=0` 空转。

### 端到端 / 可达性说明

- 端点已在**生产注册树**（`setupAPIRoutes`）上可用，并被真实 HTTP 调用验证（非 test-only router）。
- 前端消费者 `frontend-pc/src/components/BrandProvider/index.tsx` 当前仍未挂载（计划 §0 #5），本单**不承诺用户可见变化**，UI 挂载/清理归 #2956（D6，Out of Scope）。

### 文档与端点闸

- `docs/spec/api/api.md` §3.1 与实现一致（公开只读、回落规则、4 字段无 `id`、内置缺省）。
- `bash scripts/api-endpoint-check.sh --check <仅含该端点的清单>` → `OK=1 UNKNOWN=0 TOTAL=1`（端点已登记进 registry）。
- `bash scripts/scan-bind-code.sh --report`：`BASELINE_MISS=0`、`UNRESOLVED=0`（本单未触碰手写绑定分支，指标不变）。

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| Plan/API ↔ docs | api.md §3.1 与计划 C4 逐条对应：公开只读、`client_id` 空/未知回落 `default`、`data` 仅 `primary_color`/`logo_url`/`brand_name`/`support_phone`、不返回 `id`、当前值为内置缺省 | 一致 |
| docs ↔ handler | `backend/handlers/brand.go` 的 `brandConfigResponse` json tag 与 api.md 的 4 个字段逐字一致（`toBrandConfigResponse` 单点映射）；端点路径 `/api/common/brand-config` 与 `backend/main.go` 注册一致 | 一致 |
| handler ↔ 消费方 | 历史前端调用（`frontend-pc/src/components/BrandProvider/index.tsx`）请求的路径与查询参数名（client_id）与本单注册完全一致（无需前端改动）；未知 client 不再 404/500 | 一致 |

### Pre-ready gate

本轮 pre-ready 门禁使用 `--fix-commit 95740dba2`（避免证据提交被当成 fix commit 而触发 P12/P13 错位）。

```
RESULT: PASS
```

P12 / P13 / P14 / P17 / P19 / P20 PASS，P5 为 sub-task（全量随看板 #2450），P4 为 WARN（定向用例已由 R1/R2 执行器跑过）。

*Model: DeepSeek V4.1 Flash 1017*
