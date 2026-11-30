## Accepted Plan — #2707 [Follow-up] IAM 404 的同类调用点（改名路径）应按端点缺失分流

Tags: code:go bug

来源：`#2706`（转让所有权路径已收口）的同类扫描。本单只收口**改名路径**：
`PUT /api/sites/:id`、`PUT /api/admin/merchants/:id`、`PUT /api/admin/transit-sites/:id`
三处把「上游 IAM 端点缺失（传输层 404）」写成 `404 / 40400`「IAM 组织不存在（org_id 失效）」，
把「beaconiam 版本未部署该路由」误导成「组织不存在」。

> 范围修正（Architect，分析阶段）：Issue 正文曾把「成员绑定」也列为同类点。实测
> `BindUserToOrganization*` / `UpdateUserRoleInOrg*` / `UnbindUserFromOrganization*`
> 的失败分支在三处 handler 均返回 `502/50000` 或写入 `bind_errors`，**从不返回 `404/40400`**
> （`site_member.go:220-236`、`site_member.go:325-330`、`site_member_common.go:330-336`、
> `merchant_member.go:392-399`），因此不属于本缺陷（false-404）；它们的「持久失败配
> '请稍后再试' + 明文串直出」属另一类，已在 Out of Scope 记录。标题已同步收窄。

### 根因（代码为据，`origin/develop` 2026-11-30）

| # | 事实 | 依据 |
|---|---|---|
| 1 | `updateOrganizationName` 把上游任何 `404` 一律映射为哨兵 `ErrIAMOrgNotFound`，**丢弃原始 body** → 调用方无法分辨「路由没部署」与「组织不存在」 | `backend/services/iam_client.go:717-724` |
| 2 | 三处改名调用点把 `ErrIAMOrgNotFound` 映射为 `404 / 40400`「IAM 组织不存在（org_id 失效）」 | `backend/handlers/site.go:734-739`、`backend/handlers/merchant.go:619-620`、`backend/handlers/transit_site_admin.go:282-283` |
| 3 | `#2706` 已在 `services` 提供唯一判据 `IAMEndpointMissing(status, body)`（404 且无 `{"error":…}` 信封 = 端点缺失），但当前只有转让路径消费它 | `backend/services/iam_failure.go`（`#2706` 交付） |
| 4 | `IAMClientHTTPError` 已携带 `Op/Status/Body`，`ClassifyIAMFailure` 会把 404 归 `config`（`500/50015`） | `backend/services/iam_client.go:74-107`、`backend/services/iam_failure.go:65-97` |

**结论**：改名路径的缺陷与 `#2706` 同型——缺少「传输层 404 vs 业务 404」的二分。
修复 = 在 `updateOrganizationName` 用 `IAMEndpointMissing` 分流并**返回可判别错误**，
三处 handler 在 `ErrIAMOrgNotFound` 分支**之前**插入端点缺失分支（`500 / 50015` + 固定文案）。

### 变更点

1. **services：改名结果可判别** `backend/services/iam_client.go`
   - `updateOrganizationName` 的 404 分支：
     `IAMEndpointMissing(statusCode, respBody)` → 返回
     `&IAMClientHTTPError{Op: "UpdateOrganizationName", Status: 404, Body: string(respBody)}`；
     否则保持 `fmt.Errorf("%w: %s", ErrIAMOrgNotFound, …)`（业务 404 语义不变）；
   - `IAMClientHTTPError` 增 `func (e *IAMClientHTTPError) IsEndpointMissing() bool`
     （委托 `IAMEndpointMissing`，与 `IAMTransferOwnershipError.IsEndpointMissing()` 同一判据）。
   - 401/403/409/其它状态的分支**不变**（`ErrIAMForbidden` 的升级重试语义不得破坏）。
2. **handlers：唯一映射辅助** `backend/handlers/iam_failure.go`
   新增 `iamEndpointMissingFailure(err error) (status, code int, message string, ok bool)`：
   `errors.As(*services.IAMClientHTTPError)` 且 `IsEndpointMissing()` → `500 / 50015 / iamConfigErrorMessage`；
   其余 `ok=false`（调用方继续走既有 switch）。**禁止**在各 handler 复制判据。
3. **三处改名调用点插入独立分支**（放在 `ErrIAMOrgNotFound` 之前）：
   `site.go`、`merchant.go`（返回 `*gin.H` 的写法）、`transit_site_admin.go`。
   端点缺失 → `500 / 50015` + 固定文案；其余映射（403/40301、409/40900、其它 502/50000 或 50000）不变。
4. **回归夹具** `backend/handlers/site_name_unique_2455_test.go`：`fakeIAMSite2455` 增
   `rename404Body string` / `rename404Text bool` 两个旋钮（默认零值 = 现有行为逐字不变），
   供新用例构造非业务信封的 404。
5. **证据生成器** `scripts/verify-2707.sh`（r1–r4）。
6. **文档** `docs/spec/api/api.md`：三处「IAM 失败映射：… 404 → 404/40400 …」补端点缺失分流（见 `## Core Update`）。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/services/iam_client_update_org_2457_test.go`（404 → `ErrIAMOrgNotFound`） | 上游 404 → `errors.Is(err, ErrIAMOrgNotFound)` | **保持**（该 fake 回的是业务形状 404） | 只有「非业务信封的 404」改判；既有夹具是业务 404 |
| `backend/handlers/site_name_unique_2455_test.go`（改名成功/重名 409/预检 409） | 既有断言 | **保持** | 本单只增分支，不改成功/冲突路径 |
| 三处 handler 的 403/409/502 映射 | 既有码 | **保持** | 分支插入，不改既有 case |
| **合计翻转既有断言：0 处** | — | — | 新合同 = 端点缺失这条新增分支（既有夹具未覆盖） |

### Reachability

- 入口（用户面）：`PUT /api/sites/:id` → `UpdateSite` → `iamClient.UpdateOrganizationName[WithToken]`
  → 404 分流 → handler 映射；同构入口 `PUT /api/admin/merchants/:id`、`PUT /api/admin/transit-sites/:id`。
- 前置 1（上游缺路由）：`#2706` Input Truth 已证（预生产 `8ca2c0b` / 本机 `/opt/beaconiam` 均无该路由族）；
  改名路由 `PUT /api/v1/organizations/:id` 是**老端点**，但同型风险来自「IAM 网关/版本裁剪」——判据与端点无关，
  代码层用 fake IAM 直接构造该 404 即可证分支可达。
- 前置 2（旧升级重试不被误触）：端点缺失错误既非 `ErrIAMForbidden`，`errors.Is` 判定为 false → 不会触发服务凭据重试。
- 结论：**REACHABLE**（handler 层由 `PUT /api/sites/:id` 生产入口实测；另两处由结构不变量 + 编译覆盖）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 改名服务的 404 二分（端点缺失 vs 业务 404） | `backend/services/iam_client.go` `backend/services/iam_client_update_org_2707_test.go` | `IAMClient.UpdateOrganizationName`（`go test ./services -run TestUpdateOrgEndpointMissing_2707`） | fake IAM 404 × {`{"message":"Not Found"}`、`{"error":"organization not found"}`} | backend（services 集成） | 端点缺失 → `errors.As(*IAMClientHTTPError)` 命中且 `IsEndpointMissing()=true`、`errors.Is(ErrIAMOrgNotFound)=false`；业务 404 → `ErrIAMOrgNotFound=true`、无端点缺失类型 | R1 |
| R2 生产入口：网点改名遇端点缺失 → `500 / 50015`（固定文案，不落本地） | `backend/handlers/site.go` `backend/handlers/site_rename_endpoint_missing_2707_test.go` | `PUT /api/sites/:id`（router + fake IAM + 一次性 PG） | fake IAM `PUT /organizations/:id` → 404 `{"message":"Not Found"}`；另一轮 → 404 `{"error":"organization not found"}` | backend（handler 集成） | 端点缺失：`500` + `50015` + `iamConfigErrorMessage`，响应无 `Not Found`/「组织不存在」，`sites.name` 不变；业务 404：`404` + `40400` +「IAM 组织不存在（org_id 失效）」 | R2 |
| R3 三处改名调用点全部接线（结构不变量） | `backend/handlers/site.go` `backend/handlers/merchant.go` `backend/handlers/transit_site_admin.go` `backend/handlers/iam_failure.go` | `bash scripts/verify-2707.sh r3` | 修后源码树（排除 `_test.go`） | backend（static） | `RENAME_CALL_SITES=3`、`RENAME_HELPER_USES=3`、`HELPER_DEFINITIONS=1`、`RAW_ENDPOINT_CHECK=0` | R3 |
| R4 构建 / 格式化 / 编译冒烟 / 文档口径 | `backend/services/iam_client.go` `docs/spec/api/api.md` | `bash scripts/verify-2707.sh r4` | 修后干净树（fix commit） | backend + docs | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_RENAME_404_SPLIT=3`、`API_ENDPOINT_MISSING_RULE=1` | R4 |

### G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | 断言（首行 provenance + token） | 负例 |
|---|---|---|---|---|---|
| R1 | fake IAM（httptest）对 `PUT /api/v1/organizations/:id` 回 404；两轮 body 分别为 `{"message":"Not Found"}` 与 `{"error":"organization not found"}` | `IAMClient.UpdateOrganizationName`（服务凭据） | `docs/evidence/2707/R1-update-org-split.txt` | 首行 `# build=1.0.<fix短码> # commit=<40位> # dirty=false`；`UPD404_TYPED=1`、`UPD404_ENDPOINT_MISSING=1`、`UPD404_ORG_NOT_FOUND=0`、`BIZ404_ORG_NOT_FOUND=1`、`BIZ404_TYPED=0`、`UPD404_CASES=2`、`UPD404_FAIL=0`、`R1_OK` | 端点缺失回 `ErrIAMOrgNotFound`，或业务 404 被升级成端点缺失类型 → FAIL |
| R2 | 一次性 PG（`127.0.0.1:15433`）+ `fakeIAMSite2455`；tenant/site（`org_id` 非空且 ≠ tenant）/操作者齐备；两次 `PUT /api/sites/:id {name:<新名>}`，fake 分别回非业务 404 与业务 404 | `PUT /api/sites/:id` | `docs/evidence/2707/R2-site-rename-endpoint-missing.txt` | `RENAME_EM_HTTP=500`、`RENAME_EM_CODE=50015`、`RENAME_EM_MSG_CANONICAL=1`、`RENAME_EM_UPSTREAM_LEAK=0`、`RENAME_EM_LOCAL_NAME_UNCHANGED=1`、`RENAME_EM_IAM_CALLS=1`、`RENAME_BIZ_HTTP=404`、`RENAME_BIZ_CODE=40400`、`RENAME_BIZ_MSG_ORG_NOT_FOUND=1`、`R2_OK` | 端点缺失仍是 `404/40400`、或 `sites.name` 被写、或业务 404 改成 50015 → FAIL |
| R3 | 修后源码树 `backend/handlers/**/*.go`（排除 `_test.go`）静态扫描：三处改名 switch 分支须调用 `iamEndpointMissingFailure` | `bash scripts/verify-2707.sh r3` | `docs/evidence/2707/R3-rename-wiring.txt` | `RENAME_CALL_SITES=3`、`RENAME_HELPER_USES=3`、`HELPER_DEFINITIONS=1`、`RAW_ENDPOINT_CHECK=0`、`R3_OK` | 任一改名点未接线（`RENAME_HELPER_USES<3`），或出现第二份判据实现（`HELPER_DEFINITIONS>1` / `RAW_ENDPOINT_CHECK>0`）→ FAIL |
| R4 | 修后干净树（fix commit 之上；`TMPDIR`/`GOTMPDIR` 落 home 侧缓存） | `bash scripts/verify-2707.sh r4`（`go build ./...`、`gofmt -l`、`go test ./... -run '^$'`、api.md 结构断言） | `docs/evidence/2707/R4-build-docs.txt` | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_RENAME_404_SPLIT=3`、`API_ENDPOINT_MISSING_RULE=1`、`R4_OK` | 任一 `≠0`/`=0` 不符，或 api.md 改名映射仍只写「404 → 404/40400」→ FAIL |

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop` 上的 `#2706` 交付（`services.IAMEndpointMissing`、
  `IAMClientHTTPError.IsEndpointMissing` 由本单补、`handlers.iamConfigErrorMessage`）；
  上游契约以 `~/beaconiam origin/main` 的 `updateOrganizationName` 端点（`PUT /api/v1/organizations/:id`）为准。
- **前置核对**：`#2706` 必须已 `status:done`（依赖声明见下）；开工前
  `bash ~/.config/opencode/scripts/plan-source.sh --issue 2707 --fresh` 与
  `grep -n "func IAMEndpointMissing" backend/services/iam_failure.go` 双向确认。
- **三处调用点定位**（`grep -n "ErrIAMOrgNotFound" backend/handlers` = 3 处，均在本单范围）：
  `site.go:734`、`merchant.go:619`、`transit_site_admin.go:282`。
- **非同类点（不做）**：`BindUserToOrganization*` / `UpdateUserRoleInOrg*` / `UnbindUserFromOrganization*`
  的失败分支返回 `502/50000` 或进 `bind_errors`，从未返回 `404/40400`（见范围修正）。
- **损坏输入拒绝**：`status != 404` 不进入端点缺失判据；401/403 仍走 `ErrIAMForbidden`（保留服务凭据重试语义）；
  业务 404（`{"error":…}`）不得被判为端点缺失。
- **工具盲区（披露）**：① 结构不变量（R3）只能证明「三处 switch 调用了 helper」，不能证明未来新增改名入口；
  ② 无法用真实无凭据请求复现上游 404（`#2706` 已记录鉴权先于路由），以 fake IAM + 判据单测为证；
  ③ merchant/transit 改名入口本单不建 E2E 夹具（其 switch 与 site 同构，由 R3 结构断言 + 编译覆盖）。
- **重命令前置**：`go build ./...` / `go test` 经 `scripts/heavy-run.sh`（host 锁、单命令持有）。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 判据复用 | Architect | 只复用 `#2706` 的 `services.IAMEndpointMissing`；`IAMClientHTTPError.IsEndpointMissing()` 与 handler helper 都委托它，禁止第二份实现 | 若新增判据副本 → 回 Architect |
| D2 | 错误类型 | Architect | `updateOrganizationName` 端点缺失 → `*IAMClientHTTPError{Op:"UpdateOrganizationName", Status:404}`；业务 404 → 既有 `ErrIAMOrgNotFound` 不变 | 若要求所有 404 都换类型 → 回 Architect（会破坏既有 `errors.Is` 调用点） |
| D3 | 码与文案 | Architect | 沿用 `500 / 50015` + `iamConfigErrorMessage`（与 `#2706` 同一文案，不新增码表条目） | 若要求新码/新文案 → 另立（破坏同码同文案不变量） |
| D4 | 影响面 | Architect | 只改三处改名 switch 的**新增分支**；403/409/其它 502 映射与升级重试逻辑不动 | 若要求重构为统一 `respondIAMFailure` → 回 Architect |
| D5 | 成员绑定族 | Architect | 不在本单（症状不同：非 false-404）；见 Out of Scope | 纳入本单 → 回 Architect 重排 |
| D6 | 证据形态 | Architect | services 二分表 + `PUT /api/sites/:id` 生产入口 + 三处结构不变量 + 构建/文档；无 UI 行 | 阻塞实现 |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 只在症状层修 | 只改转让（`#2706`），同类改名仍会把「版本旧」说成「组织不存在」 | D1 复用同一判据，三处改名全部接线（R3） |
| 判据复制粘贴 | 三处 handler 各写一份「是否端点缺失」迟早分叉 | D1 + R3 `HELPER_DEFINITIONS=1` |
| 丢弃原始响应 | `ErrIAMOrgNotFound` 只有哨兵，body 在映射处已丢 | 变更点 1：端点缺失回带 body 的类型化错误 |
| 一刀切扩大 | 把所有 404 都改成 50015 会让「组织确实不存在」失去语义 | R1/R2 双轮：业务 404 保持 `404/40400` |
| 误导可重试 | 端点缺失属持久失败，不能用「请稍后重试」 | D3 固定文案不含「稍后再试」；R2 断言 |
| 本地单边写 | IAM 改名失败若仍写本地会制造名字漂移 | R2 断言 `sites.name` 不变 |
| 证据只测 happy path | 只测「回 50015」无法证明业务 404 未被吞 | R1/R2 均含业务 404 轮次 |
| 兄弟入口遗漏 | 三处入口同构，只改一处等于没改 | R3 断言 3/3 接线 |
| 范围含混 | Issue 原文把「成员绑定」也算同类，实测并非 false-404 | 计划开头范围修正 + Out of Scope + 标题收窄 |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2707/R1-update-org-split.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2707/R2-site-rename-endpoint-missing.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2707/R3-rename-wiring.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2707/R4-build-docs.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Out of Scope

- 成员绑定族（`BindUserToOrganization*` / `UpdateUserRoleInOrg*` / `UnbindUserFromOrganization*`）的
  持久/瞬时分类与明文串直出（现状 `502/50000` + `bind_errors`，非 false-404；文案清理归 `#2489` 族）。
- 转让所有权路径（已由 `#2706` 交付）。
- 其它非 404 的端点/契约不匹配（`405` 等）。
- 前端码表 / 文案变更、上游 beaconiam 升级、预生产/生产部署（ops）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2707.sh r1` | `docs/evidence/2707/R1-update-org-split.txt` | exit 0；grep `GO_TEST_EXIT=0`、`UPD404_CASES=2`、`UPD404_FAIL=0`、`UPD404_TYPED=1`、`UPD404_ENDPOINT_MISSING=1`、`UPD404_ORG_NOT_FOUND=0`、`BIZ404_ORG_NOT_FOUND=1`、`BIZ404_TYPED=0` | PASS | 端点缺失返回 `ErrIAMOrgNotFound`，或业务 404 被判端点缺失 → FAIL | dev |
| R2 | `bash scripts/verify-2707.sh r2` | `docs/evidence/2707/R2-site-rename-endpoint-missing.txt` | exit 0；grep `GO_TEST_EXIT=0`、`RENAME_EM_HTTP=500`、`RENAME_EM_CODE=50015`、`RENAME_EM_MSG_CANONICAL=1`、`RENAME_EM_UPSTREAM_LEAK=0`、`RENAME_EM_LOCAL_NAME_UNCHANGED=1`、`RENAME_EM_IAM_CALLS=1`、`RENAME_BIZ_HTTP=404`、`RENAME_BIZ_CODE=40400`、`RENAME_BIZ_MSG_ORG_NOT_FOUND=1` | PASS | 端点缺失回 `404/40400`、或响应含上游串、或本地名字被改、或业务 404 被改成 50015 → FAIL | dev |
| R3 | `bash scripts/verify-2707.sh r3` | `docs/evidence/2707/R3-rename-wiring.txt` | exit 0；grep `RENAME_CALL_SITES=3`、`RENAME_HELPER_USES=3`、`HELPER_DEFINITIONS=1`、`RAW_ENDPOINT_CHECK=0` | PASS | 任一调用点未接线，或判据被复制（`HELPER_DEFINITIONS>1` / `RAW_ENDPOINT_CHECK>0`）→ FAIL | dev |
| R4 | `bash scripts/verify-2707.sh r4` | `docs/evidence/2707/R4-build-docs.txt` | exit 0；grep `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_RENAME_404_SPLIT=3`、`API_ENDPOINT_MISSING_RULE=1` | PASS | 任一 `≠0`，或 api.md 三处改名映射未补端点缺失分流 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/iam_client.go`
- `backend/handlers/iam_failure.go`
- `backend/handlers/site.go`
- `backend/handlers/merchant.go`
- `backend/handlers/transit_site_admin.go`
- `backend/services/iam_client_update_org_2707_test.go`
- `backend/handlers/site_rename_endpoint_missing_2707_test.go`
- `backend/handlers/site_name_unique_2455_test.go`
- `scripts/verify-2707.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2707/plan.md`
- `docs/evidence/2707/claim-base.json`
- `docs/evidence/2707/R1-update-org-split.txt`
- `docs/evidence/2707/R2-site-rename-endpoint-missing.txt`
- `docs/evidence/2707/R3-rename-wiring.txt`
- `docs/evidence/2707/R4-build-docs.txt`
- `docs/evidence/2707/evidence.json`
- `docs/evidence/2707/pre-ready-2707.json`

### Dependencies

#2706

（说明：本单消费上游单交付的 `services.IAMEndpointMissing`；上游未 `status:done` 前 `/work` 必须 HOLD。）

### Core Update

**[Core Update Required]**（Issue 的修复方向第 4 条要求更新 `docs/spec/api/api.md`）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §3.x 中转网点注（#2674，约 L1337） | 「IAM 失败不落本地：… `404` → `404/40400` …」 | 改为「业务 404（`{"error":…}`）→ `404/40400`；**端点缺失** → `500/50015`（不可重试）」 | 中转网点改名与网点改名共用同一服务调用 |
| `docs/spec/api/api.md` §（#2457 网点改名注，约 L1386） | 「IAM 失败映射：403 → `403/40301`；404 → `404/40400`；…」 | 同上补端点缺失分流 | 契约与实际三元组一致 |
| `docs/spec/api/api.md` §12.x 商户改名注（约 L7361） | 「IAM 失败映射：403 → `403/40301`；404 → `404/40400`；…」 | 同上补端点缺失分流 | 同上 |

### Workload

- Size: M
- Basis: 1 个服务方法分支 + 1 个错误类型方法 + 1 个 handler 辅助 + 3 处一行 case + 2 个新测试 + 1 个夹具扩字段 + 1 个证据脚本 + api.md 三处 + 4 个证据产物 + evidence.json + gate 报告；无 migration
- Confidence: high（判据与文案均由 `#2706` 固定；改名路径无状态机，三处 switch 同构）

*Model: DeepSeek V4.1 Flash 1017*

