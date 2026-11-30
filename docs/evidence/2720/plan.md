## Accepted Plan — #2720 [Follow-up] merchant.go 与 transit_site_admin.go 改名入口的端点缺失夹具

Tags: code:go

来源：`#2707` 的同型验证缺口（§7.2a 验收缺口分流）。`#2707` 只对 `PUT /api/sites/:id`
建立了生产入口夹具（`site_rename_endpoint_missing_2707_test.go`），另两处改名入口
（`backend/handlers/merchant.go` 的 `renameMerchantOrgName`、`backend/handlers/transit_site_admin.go`
的 `UpdateAdminTransitSite`）只由静态接线断言（`RENAME_CALL_SITES=3` / `HELPER_USES=3`）覆盖。

本单**只补测试**（不改生产代码）：为这两处入口补 handler 级夹具，回放
「上游 IAM 端点缺失（传输层 404）→ `500 / 50015` + 固定文案」与
「业务 404（`{"error":…}`）→ `404 / 40400`」两条分支，并断言本地名称未被写入。

### 现状核对（`origin/develop` 2026-11-30，`fe43c2f80`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 商户改名唯一出口 `renameMerchantOrgName` 已插入端点缺失分支（`iamEndpointMissingFailure`），返回 `*gin.H{code:50015}` | `backend/handlers/merchant.go:615-624`（`#2707` 交付） |
| 2 | 两个商户入口各自用 `code → HTTP status` 的 `switch` 映射，`50015` **不在任何 case 内**，HTTP 状态来自 `default = 500` | `backend/handlers/merchant.go:718-733`（self）、`backend/handlers/merchant.go:815-830`（平台） |
| 3 | 中转网点改名已插入端点缺失分支，直接 `c.JSON(500, 50015, iamConfigErrorMessage)` | `backend/handlers/transit_site_admin.go:276-281` |
| 4 | 网点改名（`site.go`）已有生产入口夹具（两轮 fake IAM 404） | `backend/handlers/site_rename_endpoint_missing_2707_test.go` |
| 5 | 商户夹具 `fakeIAMMerchant2459` 的 `PUT /organizations/:id` 对任何非 200 **只回** `{"error":"iam rejected"}`（业务信封），无法构造端点缺失形状 | `backend/handlers/merchant_update_iam_first_2459_test.go:142-146` |
| 6 | 中转夹具 `transitNameIAM2674` 只有 `ok` / `conflict` / `forbidden` 三种改名结果，无 404 形状 | `backend/handlers/transit_site_name_2674_test.go:60-100` |
| 7 | 判据唯一性由 `services.IAMEndpointMissing`（404 且无 `{"error":…}` 信封）承担；`iamEndpointMissingFailure` 只做三元组映射，诊断日志含 `endpoint_missing=true` | `backend/services/iam_failure.go:97`、`backend/handlers/iam_failure.go:55-63` |

**结论**：生产代码无需变更；缺口在**夹具表达力**（事实 5/6）与**失败测试覆盖**（事实 2/3）。
本单给两个夹具各加一个零值等价的 404 旋钮，再为两处入口各补一个 handler 级用例。

### 变更点

1. **商户夹具扩旋钮（测试代码）** `backend/handlers/merchant_update_iam_first_2459_test.go`
   - `fakeIAMMerchant2459` 增字段 `putErrorRaw string` / `putErrorAsText bool` 与 setter `setPutError(body string, asText bool)`；
   - `PUT /api/v1/organizations/:id` 非 200 分支：`putErrorRaw != ""` 时写该字节串；`putErrorAsText` 时 `Content-Type: text/plain`（空 body 形状）；
   - **零值 = 现有行为逐字不变**（仍回 `{"error":"iam rejected"}`），既有 `#2459` 断言零翻转。

2. **中转夹具扩旋钮（测试代码）** `backend/handlers/transit_site_name_2674_test.go`
   - `transitNameIAM2674` 增字段 `rename404Body string` / `rename404Text bool` 与 setter `setRename404(body string, asText bool)`；
   - 改名分支在 `userTokenStatus` / `renameMode` 判定**之前**插入：404 旋钮命中即写 404 + 指定 body（`rename404Text` 时 `text/plain`）；
   - **零值 = 现有行为逐字不变**（既有 `#2674/#2677` 的六个用例与 R10 断言不受影响）。

3. **商户改名夹具（新用例）** `backend/handlers/merchant_rename_endpoint_missing_2720_test.go`
   - `TestMerchantRenameEndpointMissing_2720`：一个 fake IAM，两轮 body，两条入口：
     - 入口 A `PUT /api/merchant/self`（actor：`Role=OWNER`、`tenant==org` → `merchant_admin`）；
     - 入口 B `PUT /api/merchants/:id`（actor：`NAMESPACE_ADMIN` → `system_admin`，携 `tenant_update` 位）；
   - 轮 1 端点缺失 `{"message":"Not Found"}` → HTTP `500`、`code=50015`、`message == iamConfigErrorMessage`、
     响应不含上游串与「组织不存在」、`merchants.name` 不变、每次请求 IAM 改名恰好 1 次、诊断日志含 `endpoint_missing`；
   - 轮 2 业务 404 `{"error":"organization not found"}` → HTTP `404`、`code=40400`、文案含「IAM 组织不存在」、`merchants.name` 不变。

4. **中转改名夹具（新用例）** `backend/handlers/transit_rename_endpoint_missing_2720_test.go`
   - `TestTransitRenameEndpointMissing_2720`：`PUT /api/admin/transit-sites/:id` 两轮；
   - 轮 1 端点缺失 → `500` / `50015` / 固定文案 / 无上游串 / `sites.name` 不变 / IAM 改名 1 次 / 日志含 `endpoint_missing`；
   - 轮 2 业务 404 → `404` / `40400` / 文案含「IAM 组织不存在」/ `sites.name` 不变。

5. **证据执行器** `scripts/verify-2720.sh`（`r1` / `r2` / `r3`），写法对齐 `scripts/verify-2707.sh`
   （provenance 首行 + `TOKEN=VALUE` 抽取 + `token_is` 断言 + `heavy-run.sh` 包重命令）：
   - `r1` → `cd backend && go test ./handlers -run '^TestMerchantRenameEndpointMissing_2720$' -count=1 -v`
   - `r2` → `cd backend && go test ./handlers -run '^TestTransitRenameEndpointMissing_2720$' -count=1 -v`
   - `r3` → 既有改名套件回归（`-run '^(TestUpdateMerchant_.*|TestUpdateTransitName26(74|77)_.*|TestSiteRenameEndpointMissing_2707)$'`）
     + `go build ./...` + `gofmt -l`（四个改动文件）+ 全包编译冒烟（`-run '^$'`）

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `merchant_update_iam_first_2459_test.go` 全部用例 | 非 200 PUT 回 `{"error":"iam rejected"}` → `ErrIAMOrgNotFound` / `40900` 等既有映射 | **保持**（旋钮零值时字节不变） | 新用例显式设置 `putErrorRaw` 才改变 body |
| `transit_site_name_2674_test.go` 既有六个用例（R1 至 R6）、`transit_site_name_2677_test.go` R10 | `renameMode` 三态 + 用户令牌 403 降级 | **保持**（404 旋钮零值时分支不进入） | 旋钮默认 `""` / `false` |
| `site_rename_endpoint_missing_2707_test.go` R2 | 网点入口两轮 404 | **保持**（不改该文件） | 本单不动 `site.go` 路径 |
| **合计翻转既有断言：0 处** | — | — | 新增分支/新增用例；R3 以既有套件回归证明零翻转 |

### Reachability

- 入口（用户面）：`PUT /api/merchant/self` → `UpdateSelfMerchant` → `renameMerchantOrgName`；
  `PUT /api/merchants/:id` → `UpdateMerchant` → `renameMerchantOrgName`；
  `PUT /api/admin/transit-sites/:id` → `UpdateAdminTransitSite`。
- 前置 1（上游缺路由）：`services.updateOrganizationName` 在 404 且无 `{"error":…}` 信封时返回
  `*IAMClientHTTPError`（`IsEndpointMissing()=true`）——`#2707` 已在 `origin/develop` 交付，本单仅消费。
- 前置 2（错误不打到升级重试）：端点缺失错误不是 `ErrIAMForbidden`，`errors.Is` 为 false → 不触发服务凭据重试，
  因此「每次请求 IAM 改名恰好 1 次」可断言。
- 前置 3（失败分支可达）：两处 handler 的 `switch` 均把未列出的 code 落到 `default`（`500`），
  transit 直接使用 helper 返回的 status → `500`。
- 结论：**REACHABLE**（两处入口均由真实 router + fake IAM + 一次性 PG 实测，非静态推断）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户改名两处入口的 404 二分（端点缺失 vs 业务 404） | `backend/handlers/merchant_rename_endpoint_missing_2720_test.go` `backend/handlers/merchant_update_iam_first_2459_test.go` | `PUT /api/merchant/self` 与 `PUT /api/merchants/:id`（`bash scripts/verify-2720.sh r1`） | fake IAM 改名回 404 `{"message":"Not Found"}`；另一轮回 404 `{"error":"organization not found"}` | backend（handler 集成 + PG 夹具） | 端点缺失：HTTP `500` + `50015` + `iamConfigErrorMessage`，无上游串与「组织不存在」，`merchants.name` 不变，IAM 改名 1 次，日志含 `endpoint_missing`；业务 404：HTTP `404` + `40400` | R1 |
| R2 中转网点改名的 404 二分 | `backend/handlers/transit_rename_endpoint_missing_2720_test.go` `backend/handlers/transit_site_name_2674_test.go` | `PUT /api/admin/transit-sites/:id`（`bash scripts/verify-2720.sh r2`） | fake IAM 改名回 404 `{"message":"Not Found"}`；另一轮回 404 `{"error":"organization not found"}` | backend（handler 集成 + PG 夹具） | 端点缺失：HTTP `500` + `50015` + `iamConfigErrorMessage`，无上游串，`sites.name` 不变，IAM 改名 1 次，日志含 `endpoint_missing`；业务 404：HTTP `404` + `40400` + 「IAM 组织不存在」 | R2 |
| R3 既有改名套件零翻转回归 + 构建门禁 | `backend/handlers/merchant_update_iam_first_2459_test.go` `backend/handlers/transit_site_name_2674_test.go` `scripts/verify-2720.sh` | `bash scripts/verify-2720.sh r3` | 修后干净树（fix commit 之上） | backend | `#2459` 套件、`#2674` 套件、`#2707` 网点夹具三者全绿（夹具旋钮零值等价）；`go build ./...`、`gofmt -l` 与全包编译冒烟（`-run '^$'`，见脚本 r3）均为 0 | R3 |

### G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | 断言（首行 provenance + token） | 负例 |
|---|---|---|---|---|---|
| R1 | 一次性 PG + `fakeIAMMerchant2459`（`setPutError` 两轮：`{"message":"Not Found"}` / `{"error":"organization not found"}`）；商户 `name="A"`，`tenant_id == org_id`；两轮各两条入口 | `PUT /api/merchant/self`、`PUT /api/merchants/:id` | `docs/evidence/2720/R1-merchant-rename-endpoint-missing.txt` | 首行 `# build=1.0.<fix短码> # commit=<40位> # dirty=false`；`ME_SELF_EM_HTTP=500`、`ME_SELF_EM_CODE=50015`、`ME_SELF_EM_MSG_CANONICAL=1`、`ME_SELF_EM_LOCAL_NAME_UNCHANGED=1`、`ME_SELF_BIZ_HTTP=404`、`ME_SELF_BIZ_CODE=40400`、`ME_PLAT_EM_HTTP=500`、`ME_PLAT_EM_CODE=50015`、`ME_PLAT_BIZ_HTTP=404`、`ME_PLAT_BIZ_CODE=40400`、`ME_EM_UPSTREAM_LEAK=0`、`ME_EM_IAM_CALLS=1`、`ME_EM_LOG_ENDPOINT_MISSING=1`、`R1_OK=1` | 端点缺失回 `404/40400`；响应含上游串或「组织不存在」；`merchants.name` 被写；IAM 改名调用 0 次或 2 次；业务 404 被改成 `50015` → FAIL |
| R2 | 一次性 PG + `transitNameIAM2674`（`setRename404` 两轮同上）；中转网点 `org_id != tenant_id`，`name="旧站名-2720"`，请求改名为 `新站名-2720` | `PUT /api/admin/transit-sites/:id` | `docs/evidence/2720/R2-transit-rename-endpoint-missing.txt` | 首行同上 provenance；`TR_EM_HTTP=500`、`TR_EM_CODE=50015`、`TR_EM_MSG_CANONICAL=1`、`TR_EM_UPSTREAM_LEAK=0`、`TR_EM_LOCAL_NAME_UNCHANGED=1`、`TR_EM_IAM_CALLS=1`、`TR_EM_LOG_ENDPOINT_MISSING=1`、`TR_BIZ_HTTP=404`、`TR_BIZ_CODE=40400`、`TR_BIZ_MSG_ORG_NOT_FOUND=1`、`R2_OK=1` | 端点缺失回 `404/40400`；响应含 `Not Found`；`sites.name` 被写；IAM 改名调用 0 次；业务 404 被改成 `50015` → FAIL |
| R3 | 修后源码树（fix commit，`dirty=false`）；既有三套改名用例 + 构建/格式化/编译冒烟 | `bash scripts/verify-2720.sh r3` | `docs/evidence/2720/R3-regression-build.txt` | 首行同上 provenance；`MERCHANT_2459_EXIT=0`、`TRANSIT_2674_EXIT=0`、`SITE_2707_EXIT=0`、`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`R3_OK=1` | 任一既有套件失败（旋钮零值不等价）；任一 `≠0`（build/gofmt/编译冒烟）→ FAIL |

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop` 上 `#2707` 的交付（`services.IAMEndpointMissing`、
  `IAMClientHTTPError.IsEndpointMissing`、`handlers.iamEndpointMissingFailure`、`iamConfigErrorMessage`）。
  开工前 `bash ~/.config/opencode/scripts/plan-source.sh --issue 2720 --fresh` 与
  `git log --oneline -1 --grep='^fix(issue-2707)'` 双向确认依赖已在基线上。
- **夹具现状核对**（必须用真实文件，不用记忆）：`grep -n "putErrorRaw\|iam rejected" backend/handlers/merchant_update_iam_first_2459_test.go`、
  `grep -n "renameMode" backend/handlers/transit_site_name_2674_test.go`；两者零值必须保持既有字节输出。
- **三处入口定位**：`grep -n "iamEndpointMissingFailure(" backend/handlers/*.go` 期望 3 处使用 + 1 处定义（不得新增第 2 份判据）。
- **损坏输入拒绝**：`status != 404` 不进端点缺失判据；带非空 `{"error":…}` 信封的 404 一律按业务 404（`40400`）；
  `409`/`403` 映射不变；`iamConfigErrorMessage` 不得改动（与 PC / mobile `ERROR_CODE_MAP[50015]` 逐字一致）。
- **工具盲区（披露）**：① 本单只补两处入口夹具，网点入口（`site.go`）不重做（`#2707` 已覆盖）；
  ② 夹具旋钮只能表达「上游 body 形状」，不模拟真实版本落后（真实缺路由无法在本机复现，`#2706` 已记录鉴权先于路由）；
  ③ 全量 `go test ./...` 不在本单 gate 内（按 #2651 单 Issue 口径 = 定向 + 编译冒烟），
  全量回归由批次 gate 承担；R3 以三套既有改名用例作为零翻转证据。
- **重命令前置**：`go build` / `go test` 一律经 `scripts/heavy-run.sh`（host 锁、单命令持有）；
  测试库按 `docs/ops/test-db-lifecycle.md`（模板库 + 一次性 run 库，`POSTGRES_PORT=15433`）。
- **light/heavy**：本计划在 analyze 阶段只读代码/Issue；全部重命令由 `/work` 在 heavy 结点执行。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 生产代码 | Architect | **零改动**（`merchant.go` / `transit_site_admin.go` / `iam_failure.go` 均不改） | 若测试暴露真实缺陷 → 按 `root_cause: plan_gap` 回 Architect，不在本单顺手改 |
| D2 | 夹具旋钮默认值 | Architect | 新增字段零值 = 现有字节输出（`{"error":"iam rejected"}` / 三条 `renameMode`） | 若需改默认 body → 会翻转 `#2459` 断言，回 Architect |
| D3 | 入口选择 | Architect | 商户两条入口（self + 平台）各两轮，用以覆盖两处各自 `switch` 的 `default` 兜底；中转 `PUT /api/admin/transit-sites/:id` 两轮 | 只覆盖其中一条 → 另一处 `default` 无失败测试兜底，回 Architect |
| D4 | 码与文案 | Architect | 沿用 `500 / 50015` + `iamConfigErrorMessage`，与 `#2706`/`#2707` 同码同文案；禁止新码/新文案 | 若要求新码 → 另立 Issue |
| D5 | 断言强度 | Architect | 必须同时断言「HTTP + code + 文案逐字 + 本地未写 + IAM 调用次数 + 无上游串」，只断言 code 视为不足 | 缺任一 → REJECT |
| D6 | 证据形态 | Architect | 三条 handler 级证据（无 UI 行、无 E2E replay 行）；证据由 `scripts/verify-2720.sh` 生成并持久化 | 阻塞实现 |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 只测一处入口 | `#2707` 只给了网点入口夹具，另两处靠静态断言 | R1/R2 补两处生产入口夹具 |
| 静态断言当行为证据 | `RENAME_HELPER_USES=3` 只能证明「接线了」，不能证明「返回 500/50015」 | G0 以真实 router + fake IAM 断言 HTTP/code/文案 |
| 夹具表达力不足 | 既有 fake 只能表达业务 404，端点缺失无法构造 | D2 增零值等价旋钮 |
| switch 默认兜底无兜底 | 商户两条入口的 `50015 → 500` 依赖 `default`，重构易漂移 | D3 两条入口都覆盖 |
| 一刀切扩大 | 把业务 404 也改成 50015 会让「组织确实不存在」失去语义 | 每个用例第二轮回放业务 404 |
| 本地单边写 | 端点缺失时若写本地名会制造 `sites.name ≠ organizations.name` 漂移 | 断言本地名不变 |
| 改写既有断言凑绿 | 改共享夹具默认值会让 `#2459/#2674` 断言失去意义 | 零值等价 + R3 回归三套既有用例 |
| 证据只留 tmp | `tmp/` 不是持久证据，审计无法重放 | 产物落 `docs/evidence/2720/`，首行 provenance |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2720/R1-merchant-rename-endpoint-missing.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2720/R2-transit-rename-endpoint-missing.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2720/R3-regression-build.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Out of Scope

- 生产代码变更（`merchant.go` / `transit_site_admin.go` / `iam_failure.go` / `services`）——D1。
- 网点改名入口（`site.go`）夹具：`#2707` 已交付，不重做。
- 成员绑定族（`BindUserToOrganization*` / `UpdateUserRoleInOrg*` / `UnbindUserFromOrganization*`）的失败分类。
- 非 404 的端点/契约不匹配（`405`、`401`、`403`、`409`）映射。
- 前端码表 / 文案改动、上游 beaconiam 升级、预生产/生产部署（ops）。
- 全量 `go test ./...` 回归（由批次 gate 承担，见 Input Truth 工具盲区 ③）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2720.sh r1` | `docs/evidence/2720/R1-merchant-rename-endpoint-missing.txt` | exit 0；grep `GO_TEST_EXIT=0`、`ME_SELF_EM_HTTP=500`、`ME_SELF_EM_CODE=50015`、`ME_SELF_EM_MSG_CANONICAL=1`、`ME_SELF_EM_LOCAL_NAME_UNCHANGED=1`、`ME_SELF_BIZ_HTTP=404`、`ME_SELF_BIZ_CODE=40400`、`ME_PLAT_EM_HTTP=500`、`ME_PLAT_EM_CODE=50015`、`ME_PLAT_BIZ_HTTP=404`、`ME_PLAT_BIZ_CODE=40400`、`ME_EM_UPSTREAM_LEAK=0`、`ME_EM_IAM_CALLS=1`、`ME_EM_LOG_ENDPOINT_MISSING=1` | PASS | 端点缺失回 `404/40400`、或响应含上游串/「组织不存在」、或 `merchants.name` 被写、或 IAM 改名次数不为 1、或业务 404 被改成 `50015` → FAIL | dev |
| R2 | `bash scripts/verify-2720.sh r2` | `docs/evidence/2720/R2-transit-rename-endpoint-missing.txt` | exit 0；grep `GO_TEST_EXIT=0`、`TR_EM_HTTP=500`、`TR_EM_CODE=50015`、`TR_EM_MSG_CANONICAL=1`、`TR_EM_UPSTREAM_LEAK=0`、`TR_EM_LOCAL_NAME_UNCHANGED=1`、`TR_EM_IAM_CALLS=1`、`TR_EM_LOG_ENDPOINT_MISSING=1`、`TR_BIZ_HTTP=404`、`TR_BIZ_CODE=40400`、`TR_BIZ_MSG_ORG_NOT_FOUND=1` | PASS | 端点缺失回 `404/40400`、或响应含 `Not Found`、或 `sites.name` 被写、或 IAM 改名次数不为 1、或业务 404 被改成 `50015` → FAIL | dev |
| R3 | `bash scripts/verify-2720.sh r3` | `docs/evidence/2720/R3-regression-build.txt` | exit 0；grep `MERCHANT_2459_EXIT=0`、`TRANSIT_2674_EXIT=0`、`SITE_2707_EXIT=0`、`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS | 任一既有改名套件失败（旋钮零值不等价）、或 build/gofmt/编译冒烟任一 `≠0` → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/merchant_update_iam_first_2459_test.go`
- `backend/handlers/transit_site_name_2674_test.go`
- `backend/handlers/merchant_rename_endpoint_missing_2720_test.go`
- `backend/handlers/transit_rename_endpoint_missing_2720_test.go`
- `scripts/verify-2720.sh`
- `docs/evidence/2720/plan.md`
- `docs/evidence/2720/claim-base.json`
- `docs/evidence/2720/R1-merchant-rename-endpoint-missing.txt`
- `docs/evidence/2720/R2-transit-rename-endpoint-missing.txt`
- `docs/evidence/2720/R3-regression-build.txt`
- `docs/evidence/2720/evidence.json`
- `docs/evidence/2720/pre-ready-2720.json`

### Dependencies

#2707

（说明：本单消费上游单交付的 `iamEndpointMissingFailure` 与 `services.IAMEndpointMissing`；
上游已于 2026-11-30 合入 `origin/develop`（`fe43c2f80`），若基线上缺失则 `/work` 必须 HOLD。）

### Workload

- Size: M
- Basis: 2 个新测试文件 + 2 个既有测试夹具扩旋钮 + 1 个证据脚本 + 3 条证据行 + evidence.json + gate 报告；无生产代码、无 migration、无 API 契约变更
- Confidence: high（生产分支已由 `#2707` 落地；本单只把同一形状在两个入口上夹具化，夹具旋钮零值等价且由 R3 回归证明）

*Model: DeepSeek V4.1 Flash 1017*

