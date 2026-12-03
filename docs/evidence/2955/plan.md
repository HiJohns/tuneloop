## Accepted Plan (Rev 1) — #2955 接线品牌配置端点（`GetBrandConfig`）

> **Architect 裁定摘要**
>
> 1. **方向 = 接线，不是删除**。`docs/spec/api/api.md` §3.1 与 `docs/spec/ui/ui.md:12` 都声明了「按 `client_id` 动态加载品牌配置」，DB 侧 `models.BrandConfig` + 表 `brand_configs` 也已存在（`001_initial_schema.up.sql:90`）；删掉 handler 会让三处（API 文档 / UI 文档 / DB 模型）同时失据。
> 2. **但必须先讲清可达性**：前端消费者目前是**死代码**——`frontend-pc/src/components/BrandProvider/index.tsx` 从未被挂载，`pages/Login/index.tsx` 也没有被路由引用且相对导入路径已失效（`src/pages/components/BrandProvider` 不存在）。因此本单接线交付的是「文档 ↔ 代码一致 + 端点可用」，**不承诺任何用户可见变化**；UI 挂载另立 **#2956**。
> 3. **契约对齐是必须项**：当前 `GetBrandConfig` 直出 `handlers.BrandConfig` 结构体，会多返回 `id`；api.md §3.1 只声明 4 个字段。接线同时把响应收敛为 4 字段。
> 4. **不做 DB 读取、不做租户过滤**：`brand_configs.tenant_id` 已按 #2643 改名 `tenant_id_deprecated`，跨租户品牌口径没有产品定义；本单用现有常量作为内置缺省，`client_id` 仅作键，未知值回落 `default`。DB 化另立。
> 5. **路由归属 = 公开组**（`publicGroup` + `NoCache()`）：品牌配置是登录前主题资源、不含敏感数据，放在 `authRequired` 会让它在登录前不可用。

### 0. 现状判定（实测，基线 `develop` @ `e040636f1`）

| # | 位置 | 现状 | 判定 |
|---|---|---|---|
| 1 | `backend/handlers/brand.go:17` `GetBrandConfig` | 读 `c.Query("client_id")`，用局部 `mockConfigs`（`default` / `tuneloop-pro`）返回 `handlers.BrandConfig`（**含 `ID` 字段**） | 未接线 + 契约多一字段 |
| 2 | `backend/main.go` | `grep -n "brand-config" backend/main.go` → **0 命中** | 端点不存在 |
| 3 | `docs/spec/api/api.md:1265` §3.1 | 声明「方法 GET；路径 `/api/common/brand-config`」，入参 `client_id`，响应 `code=20000` + `primary_color`/`logo_url`/`brand_name`/`support_phone` | 文档已声明，代码未实现 |
| 4 | `docs/spec/ui/ui.md:12` / `:3812-3831` | 声明 BrandProvider 按 `client_id` 加载品牌配置（并给出 `API_BASE + /api/common/brand-config`） | 同上 |
| 5 | 消费者可达性 | `grep -rn "BrandProvider" frontend-pc/src` → 仅定义 + `pages/Login/index.tsx:3` 的 `useBrand`；`pages/Login` 未被 `App.jsx`/`main.jsx` 引用；`ls frontend-pc/src/pages/components` → 不存在（该 import 已失效） | **死代码**，本单不承诺用户可见变化 → #2956 |
| 6 | `backend/models/models.go:529` `BrandConfig` + 表 `brand_configs` | 表存在（`001_initial_schema.up.sql:90`，索引 `idx_brand_client`），`tenant_id` 已改名 `tenant_id_deprecated`（`20261128002`） | 本单**不读表**（口径未定），见 D4 |
| 7 | 公开路由组形态 | `publicGroup := api.Group("")` + `middleware.NoCache()`（`main.go:269-290`）；`/api` 组带 `middleware.RequireDatabase()`（`main.go:80-82`） | 新路由放 `publicGroup` 内一行即可 |
| 8 | 生产接线测试基建 | `backend/main_2683_test.go` 用 `newAPIGroup` + `engine.Routes()` 断言「测试绿 = 生产组上有守卫」；`backend/handlers/testfixtures.SetupTestDB` 提供一次性 PG；`services.NewIAMService()` / `services.NewPermissionRegistry()` 可在测试中构造 | R1 走 `setupAPIRoutes` 真实注册树 |
| 9 | 契约覆盖快照 | `bash scripts/api-endpoint-check.sh --coverage --json` → `{"covered":294,"missing":188,"stale":81,"total":482,"pct":60}`；`docs/spec/api/coverage-baseline.json` 为点时快照（`captured_commit=c48f6567`） | 本单会使 covered +1 / missing -1；**不重写快照**（见 D7） |
| 10 | `docs/spec/api/api.md` 是否核心文档 | `AGENTS.md` §核心文档含 `docs/spec/api/api.md` | 需 `## Core Update` |

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 路由权威 = `backend/main.go` 的注册（`grep -n '"common/brand-config"' backend/main.go`）；
  2. 契约权威 = `docs/spec/api/api.md` §3.1（4 字段 + `code=20000`）；
  3. 数据缺省 = `backend/handlers/brand.go` 的 `mockConfigs`（本单保留为内置缺省）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect）：
  1. `grep -c 'brand-config' backend/main.go` = 0；
  2. `bash scripts/scan-bind-code.sh --report` 的 `BASELINE_MISS=0`、`UNRESOLVED=0`（本单不碰绑定分支，指标应不变）；
  3. `cd backend && go build ./...` exit 0；
  4. `grep -n "BrandProvider" frontend-pc/src` 的命中集合与 §0 #5 一致（若已变化 → 说明有人挂载了它，回 Architect 重估可达性）。
- **损坏输入拒绝**：未知 `client_id` 必须回落到 `default`（不得 404/500）；空 `client_id` 与 `client_id=default` 行为一致；响应缺任一文档字段 → 断言失败。
- **工具盲区（显式登记）**
  1. 本单的「消费者存在」**无法**由后端测试证明（前端死代码）；R1 只证明**端点在生产注册树上可用**，用户可见效果归 #2956；
  2. `setupAPIRoutes` 会构造大量 handler（含微信支付 provider），测试需在 `database.SetDB(测试库)` 后调用；若某构造函数在测试环境 panic，属基础设施问题 → 记录后回 Architect，**不得**改成只测 handler 的 test-only router（#2879 的教训：test-only router 掩盖生产无路由）。
  3. `--coverage` 是点时快照对照，不参与本单断言（仅登记变化）。
- **重命令**：R1/R2 需要一次性 PG（`testfixtures.SetupTestDB`）与 Go 编译，只能由 heavy worker 在 `/work` 执行；analyze 期未执行任何 Go 命令。

### 2. 变更点

| # | 文件 | 变更 |
|---|---|---|
| C1 | `backend/main.go` | 在 `publicGroup` 块内新增一行注册：`publicGroup.GET("/common/brand-config", handlers.GetBrandConfig)`，并加注释指向 `docs/spec/api/api.md` §3.1 与 #2955（说明为何放公开组：登录前主题资源、无敏感数据） |
| C2 | `backend/handlers/brand.go` | ① 新增 `brandConfigResponse`（`primary_color`/`logo_url`/`brand_name`/`support_phone` 四字段）；② `GetBrandConfig` 改为 `gin.H{"code": 20000, "data": brandConfigResponse{...}}`，**不再直出含 `ID` 的结构体**；③ 补注释：公开只读、未知 `client_id` 回落 `default`、DB 化另立（#2955 D4） |
| C3 | `backend/main_2955_test.go`（新增） | `TestBrandConfig2955_RouteWired`：`database.SetDB(testfixtures.SetupTestDB(t))` → `engine := gin.New()` → `setupAPIRoutes(engine, services.NewIAMService(), services.NewPermissionRegistry())` → 断言 `engine.Routes()` 含「方法 GET；路径 `/api/common/brand-config`」，且真实请求返回 200 / `code=20000`。`TestBrandConfig2955_Contract`：`client_id=default` 与缺省一致、`client_id=tuneloop-pro` 返回 `TuneLoop Pro`、未知 `client_id` 回落默认，且 `data` 的键集合**恰好**是 4 个文档字段（无 `id`） |
| C4 | `docs/spec/api/api.md` §3.1 | 补齐实现口径：**公开只读**（无鉴权）、`client_id` 未知或为空回落 `default`、响应 `data` 只含 4 字段（明确「不返回 `id`」）、当前值来自内置缺省（DB 化另立） |
| C5 | `scripts/verify-2955.sh`（新增） | 证据执行器：`r1` 生产注册树 + 200 契约；`r2` 契约负例 + 红样（把响应改回直出结构体 → 键集合断言必须 FAIL）；`r3` 构建/编译冒烟/`go vet`/端点登记后 `api-endpoint-check` 对同一路径 `UNKNOWN=0` |

### 3. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `grep -c 'brand-config' backend/main.go` | 0 | **翻转** → 1（路由已注册） | §0 #2 |
| F2 | 响应 `data` 字段集合 | 5 键（含 `id`） | **翻转** → 恰好 4 键（无 `id`） | §0 #1 vs api.md §3.1 |
| F3 | 未知 `client_id` | 回落 `default` | **保持**（并新增断言钉死） | api.md 未定义 404 语义 |
| F4 | `tuneloop-pro` 的 `brand_name` | `TuneLoop Pro` | **保持** | 现有 mock |
| F5 | 手写绑定闸指标（`HANDWRITTEN_*` / `BASELINE_*`） | `BASELINE_MISS=0`、`UNRESOLVED=0` | **保持**（本单不碰 `c.ShouldBind*`） | §1 复核 2 |
| F6 | `docs/spec/api/coverage-baseline.json` | `covered=291/missing=191`（captured） | **保持**（不重写快照） | D7 |
| F7 | 前端品牌化链路可用 | 死代码 | **保持现状**（不在本单；归 #2956） | §0 #5 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 生产注册树含品牌路由且可返回契约 | `backend/main.go`、`backend/main_2955_test.go` | `bash scripts/verify-2955.sh r1` | `setupAPIRoutes` 真实注册树 + 一次性 PG；`client_id` 缺省 | Go + gin（生产路由树） | `ROUTES_HAS_BRAND=1`、`HTTP_STATUS=200`、`CODE=20000`、`DATA_KEYS=4`、`DEFAULT_BRAND_NAME=TuneLoop`；首行 provenance | `docs/evidence/2955/R1-wiring-contract.txt`（R1） |
| R2 契约负例：未知 client 回落 + 无 `id` 泄漏 + 强度红样 | `backend/handlers/brand.go`、`backend/main_2955_test.go` | `bash scripts/verify-2955.sh r2` | 未知 `client_id` / `tuneloop-pro` / 红树（响应改回直出结构体） | Go + gin | `UNKNOWN_FALLBACK=1`、`PRO_BRAND_NAME=TuneLoop Pro`、`ID_KEY_ABSENT=1`、`RED_ID_KEY_PRESENT=1`、`RED_TEST_EXIT=1` | `docs/evidence/2955/R2-contract-negative.txt`（R2） |
| R3 构建 + 编译冒烟 + 端点登记入闸 | `backend/main.go`、`backend/handlers/brand.go`、`scripts/verify-2955.sh` | `bash scripts/verify-2955.sh r3` | 修后工作树 | Go + bash | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`ENDPOINT_OK=1`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=1` | `docs/evidence/2955/R3-build-gate.txt`（R3） |
| R4 门禁 | `docs/evidence/2955/pre-ready-2955.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2955 --summary-file docs/evidence/2955/work-summary.md --changed-files docs/evidence/2955/changed-files.txt --evidence-file docs/evidence/2955/evidence.json --report docs/evidence/2955/pre-ready-2955.json` | 修后 HEAD（干净树，已 push `origin/issue-2955`） | 仓库门禁 | `RESULT: PASS`、`fail=0`；P12/P13/P14 PASS；P5 = Gate Scope local → 看板 #2450 | `docs/evidence/2955/pre-ready-2955.json`（R4） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2955.sh r1 > docs/evidence/2955/R1-wiring-contract.txt 2>&1` | `docs/evidence/2955/R1-wiring-contract.txt` | 命令 exit 0；产物含 `ROUTES_HAS_BRAND=1`、`HTTP_STATUS=200`、`CODE=20000`、`DATA_KEYS=4`、`DEFAULT_BRAND_NAME=TuneLoop`；首行 provenance | 5 个 token 全部为期望值 | `ROUTES_HAS_BRAND=0`（只测了 handler、没进生产注册树）；`HTTP_STATUS=500`（DB guard 未解除，测试实质未执行）；`DATA_KEYS=5`（`id` 泄漏未修） | dev |
| R2 | `bash scripts/verify-2955.sh r2 > docs/evidence/2955/R2-contract-negative.txt 2>&1` | `docs/evidence/2955/R2-contract-negative.txt` | 命令 exit 0；产物含 `UNKNOWN_FALLBACK=1`、`PRO_BRAND_NAME=TuneLoop Pro`、`ID_KEY_ABSENT=1`、`RED_ID_KEY_PRESENT=1`、`RED_TEST_EXIT=1` | 5 个 token 全部为期望值 | `UNKNOWN_FALLBACK=0`（未知 client 未回落）；`RED_TEST_EXIT=0`（红树仍绿 = 键集合断言测不到东西） | dev |
| R3 | `bash scripts/verify-2955.sh r3 > docs/evidence/2955/R3-build-gate.txt 2>&1` | `docs/evidence/2955/R3-build-gate.txt` | 命令 exit 0；产物含 `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`ENDPOINT_OK=1`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=1` | 6 个 token 全部为期望值 | 编译失败；或 `ENDPOINT_UNKNOWN=1`（路由没登记进 registry）；或 `ENDPOINT_TOTAL=0`（端点门禁空转） | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2955 --summary-file docs/evidence/2955/work-summary.md --changed-files docs/evidence/2955/changed-files.txt --evidence-file docs/evidence/2955/evidence.json --report docs/evidence/2955/pre-ready-2955.json` | `docs/evidence/2955/pre-ready-2955.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 非 FAIL | 门禁 0 FAIL | 任一 P FAIL；P12 缺合同行；P13 未 push；P14 provenance 失配；P5 `E_GATE_SCOPE_UNBOUND` | dev |

### 6. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 一次性 PG（`testfixtures.SetupTestDB`）+ 真实 `setupAPIRoutes(engine, services.NewIAMService(), services.NewPermissionRegistry())` | `bash scripts/verify-2955.sh r1`（生产注册函数入口） | `docs/evidence/2955/R1-wiring-contract.txt` | `engine.Routes()` 含「方法 GET；路径 `/api/common/brand-config`」；真实请求 → 200、`code=20000`、`data` 4 键、`brand_name=TuneLoop` | 路由缺失（404）或 DB guard 500 → FAIL |
| R2 | 同一 PG；三个 `client_id`（缺省 / `tuneloop-pro` / `does-not-exist`）+ 红树（响应回退为直出结构体） | `bash scripts/verify-2955.sh r2` | `docs/evidence/2955/R2-contract-negative.txt` | 未知 client 回落 `default`；`tuneloop-pro` → `TuneLoop Pro`；正常树 `data` 无 `id`；红树出现 `id` 且测试 FAIL | 红树仍绿（`RED_TEST_EXIT=0`）→ 断言被削弱，FAIL |
| R3 | 修后工作树 + 端点清单文件（仅含该端点一条引用） | `bash scripts/verify-2955.sh r3` | `docs/evidence/2955/R3-build-gate.txt` | 构建/`go vet`/编译冒烟全 0；`api-endpoint-check --check` → `OK=1 UNKNOWN=0 TOTAL=1` | `ENDPOINT_TOTAL=0`（空输入被当成功，#2946 翻转过的口径） |
| R4 | 修后 HEAD 干净树 + 已 push `origin/issue-2955` | `pre-ready-check.sh` | `docs/evidence/2955/pre-ready-2955.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 7. Artifact Provenance

- 文本产物首行统一 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；`docs/evidence/2955/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 合同产物（恰好 4 份）：`docs/evidence/2955/R1-wiring-contract.txt`、`docs/evidence/2955/R2-contract-negative.txt`、`docs/evidence/2955/R3-build-gate.txt`、`docs/evidence/2955/pre-ready-2955.json`。
- 自由产物（非合同产物）：`docs/evidence/2955/evidence.json`、`docs/evidence/2955/plan.md`、`docs/evidence/2955/work-summary.md`、`docs/evidence/2955/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 生产注册树 + HTTP 契约（无 UI） |
| R2 | static | 契约负例 + 红绿对照 |
| R3 | static | 构建 + 端点登记闸 |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 | 未锁定时的处理 |
|---|---|---|---|
| D1 | 方向 = **接线**（不删除 mock handler） | api.md §3.1 + ui.md:12 + `brand_configs` 表都已声明该能力；删除会让三处同时失据 | 已锁定 |
| D2 | 路由放**公开组**（`publicGroup` + `NoCache()`），无鉴权 | 品牌配置是登录前主题资源、无敏感字段；放 `authRequired` 会让登录前不可用 | 已锁定；若 Owner 要求鉴权 → 回 Architect（需同时改 api.md §3.1 与 ui.md 的加载时机） |
| D3 | 响应 `data` 恰好 4 字段，**不返回 `id`** | api.md §3.1 契约；当前直出结构体会泄漏 `id` | 已锁定 |
| D4 | 数据来源 = 现有常量作内置缺省；**不读 `brand_configs` 表、不做租户过滤** | `tenant_id_deprecated` 已弃用、跨租户品牌口径未定义；按 AGENTS「业务数值配置化」判断，品牌展示字段不属比例/门槛类业务数值 | 已锁定；DB 化（含租户/白名单）另立 Issue |
| D5 | 端点路径保留 `/common/brand-config`（与 api.md、ui.md、历史前端调用一致），不改成 `/public/...` | 改名会同时破两份文档与既有调用；命名统一属产品决策 | 已锁定 |
| D6 | 前端挂载 / 死代码清理**不在本单**，归 **#2956** | §0 #5；前端改动需 UI 可达性证据（`render`/截图），与本单后端接线是不同工作流 | 已锁定 |
| D7 | 不重写 `docs/spec/api/coverage-baseline.json` | 该文件是点时快照（`captured_commit` 固定）；`--coverage` 的 covered/missing 变化在 Work Summary 登记 | 已锁定 |
| D8 | `historical_baseline` = 文档声明但无路由（`grep` 0）；`target_semantics` = 路由已注册且契约 4 字段 | 本计划锁定两面口径，禁止混用 | 已锁定 |

### 10. Out of Scope

- **不做** 前端挂载与死代码清理（`frontend-pc/src/components/BrandProvider/index.tsx`、`frontend-pc/src/pages/Login/index.tsx`）→ 归 **#2956**；本单不承诺用户可见变化。
- **不读** `brand_configs` 表、**不做** 租户隔离 / `client_id` 白名单 / IAM 校验（D4）。
- **不改** 端点路径与 `/public/*` 命名统一（D5）。
- **不重写** `docs/spec/api/coverage-baseline.json`（D7）与 `docs/spec/api/cases-coverage-baseline.json`。
- **不改** `docs/spec/ui/ui.md`（UI 侧口径归 #2956）。
- **不处理** #2953 的另一子任务 `GetSites`（#2954）与 `BatchImportInstruments`（父单已裁定「不动作」）。
- **不跑全量** `go test ./...`（Gate Scope local → 看板 #2450 承担批次全量）。

### 11. 决策反思矩阵

| # | 维度 | 结论 |
|---|---|---|
| B1 | 遗留现象 | 文档（api.md §3.1 / ui.md）声明品牌配置端点，代码里只有未接线 mock，路由不存在 |
| B2 | 直接原因 | 初始 IAM 集成（`ed7e7c87f`）留下 mock handler，后续迁移只改了前端 fetch 实现（`5b2a191c3`），从未注册路由 |
| B3 | 根因 | 没有「文档声明的端点是否已注册」的持续对照：`api-endpoint-check --coverage` 只统计、不判红（`missing=188` 长期存在） |
| B4 | 为何没被发现 | 前端消费者本身是死代码（未挂载），调用从未真正发出 → 无 404 报错、无用户反馈 |
| B5 | 同类站点扫描 | 父单 #2953 已做（`GetSites` → #2954；`BatchImportInstruments` 不动作） |
| B6 | 修复口径 | 注册到公开组 + 契约收敛为 4 字段 + 用生产注册树（不是 test-only router）做证据 |
| B7 | 回归防线 | R1 路由存在性 + 200 契约；R2 未知 client 回落 + 无 `id` 泄漏 + 红样；R3 端点门禁 `UNKNOWN=0` |
| B8 | 残留风险 | 端点仍无真实消费者（#2956）；DB 化配置与租户口径未定义（D4，另立） |

### 12. Files（变更文件清单）

- `backend/main.go`
- `backend/handlers/brand.go`
- `backend/main_2955_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-2955.sh`
- `docs/evidence/2955/R1-wiring-contract.txt`
- `docs/evidence/2955/R2-contract-negative.txt`
- `docs/evidence/2955/R3-build-gate.txt`
- `docs/evidence/2955/pre-ready-2955.json`
- `docs/evidence/2955/evidence.json`
- `docs/evidence/2955/plan.md`
- `docs/evidence/2955/work-summary.md`
- `docs/evidence/2955/changed-files.txt`

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §3.1「品牌配置」 | 只写接口路径、`client_id` 入参与 `code=20000` 响应样例；未说明鉴权归属、未知 `client_id` 行为、响应是否含 `id`、数据来源 | ① 标注**公开只读**（无鉴权，登录前可用）；② 明确 `client_id` 为空或未知时回落 `default`；③ 明确 `data` 仅含 `primary_color`/`logo_url`/`brand_name`/`support_phone` 四字段，**不返回 `id`**；④ 注明当前值为内置缺省，DB 化（含租户/白名单口径）另立 | 实现落地后契约必须可被读者逐字核对；否则「文档声明 vs 实际响应」再次漂移（本单 B1–B3 的根因） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 行级证据由 `scripts/verify-2955.sh`（生产注册树契约 + 红样 + 构建/端点闸）承担；批次全量随 #2450 波次执行。
> 若 #2450 在 `/work` 前关闭或换波，必须重新绑定看板后再跑门禁（P5 会以 `E_GATE_SCOPE_UNBOUND` 拦下）。

### Workload

- Size: M
- Basis: 5 个非证据文件（路由 1 + handler 1 + 生产接线测试 1 + 核心文档 1 + 证据执行器 1）+ 4 条证据行（R1–R4）；零 migration、零外部依赖、一次核心文档更新
- Confidence: medium（接线与契约测试路径清晰；`setupAPIRoutes` 在测试环境构造全部 handler 是否零 panic 需在 `/work` 实测，若 panic 属基础设施问题，须回 Architect 而非改测试形态）

## Dependencies

- 无

### 13. 部署侧与后续

- 无部署侧回评需求（新增公开只读端点，随下一次合并生效；无迁移）。
- 后续 **#2956**：PC 品牌化链路（`BrandProvider` 未挂载 + `pages/Login` 未路由且导入失效）的删除或挂载决策。
- 后续（建议另立）：`brand_configs` 表的读取与租户/白名单口径（D4）；`api-endpoint-check --coverage` 的 `missing=188` 是否应设阈值（本单只减 1）。

*Model: DeepSeek V4.1 Flash 1017*

