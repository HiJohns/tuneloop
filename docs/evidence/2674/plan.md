## Accepted Plan — #2674 [Follow-up of #2477] 中转网点名称归一化 + IAM-first 改名（复用 `NormalizeSiteName`）
> 本单接 #2477（已合入 `origin/develop` = `bfd803f80`）同一缺陷类，但缺陷面在**中转网点**：`CreateAdminTransitSite` 原样写 `req.Name`（本地 `sites.name` 与 IAM 组织名各写一份，且不归一化），`UpdateAdminTransitSite` 只写本地 `name` 列、**完全不调 IAM**（单边改名 → `sites.name ≠ organizations.name` 漂移）。本单只做「归一化 + 两处同串 + 改名 IAM 先写」，不重开 #2477 的冻结合同。

Tags: code:go

### 背景与现状核对（代码为据，`origin/develop`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 两个 handler 都以原始 `req.Name` 落库：创建时 `orgName := req.Name`（空则回落「中转网点」）同时传给 IAM 与 `models.Site{Name: req.Name}` | `backend/handlers/transit_site_admin.go`（CreateAdminTransitSite） |
| 2 | 编辑只写本地：`updates["name"] = *req.Name`，全程无 IAM 调用；站点不存在也返回 200（`Updates` 未检查 `RowsAffected`） | 同文件（UpdateAdminTransitSite） |
| 3 | 单一归一化入口已存在：`NormalizeSiteName`（trim + 连续空白折叠，含 U+3000 / `\t` / `\n`；不折大小写；不预检本地重名） | #2477（`backend/handlers/site_name_2477.go`，本单只调用、不修改） |
| 4 | 普通网点的 IAM-first 改名口径已落地：归一化后与现值不同才写 IAM；IAM 失败 → 不写本地；IAM 403/404/409 映射 40301/40400/40900；本地写失败 → 「IAM 已改名，本地同步失败，请重试」 | #2457（UpdateSite） |
| 5 | 中转网点必须有自己的一级 `branch` 子组织（`sites.org_id`），`sites.tenant_id` 仍是平台租户；两列不同域 | #2547 / #2552（`CreateAdminTransitSite` 注释与 `ResolveNamespacePrimaryOrg` 调用） |
| 6 | PC 编辑分支不看响应码：`await api.put(...)` 后无条件 `message.success('已更新')`；创建分支已检查 `r.code !== 20000` | `frontend-pc/src/pages/admin/transit/TransitCenter.jsx`（handleSiteSubmit） |
| 7 | PC 传输层契约：409 → 返回对象（不抛）；400/403/5xx → 抛 `ApiError`；`userFacingErrorMessage(err, fallback)` 是唯一异常文案出口 | #2563 / #2609（`frontend-pc/src/services/apiError.js`） |
| 8 | 既有 PC 接线守卫先例：`node --test frontend-pc/tests/siteFormConflictWiring.test.mjs` 用源码结构断言锁「错误分支必须落到可见反馈」 | #2569 R14 |

**结论**：本单缺陷是「名称真值分裂」的两个入口（创建不归一化、改名单边写本地）+ 由此新增的失败分支在 PC 侧被显示成成功。三个面同属一条故障链，必须同批收口，否则任一环节留空都会继续制造视觉重名或虚假成功。

### 变更点

1. **创建（`CreateAdminTransitSite`）**：`siteName := NormalizeSiteName(req.Name)`；归一化后为空 → `400/40002`「中转网点名称不能为空」，且在**任何 IAM 调用之前**返回；同一 `siteName` 传给 `CreateOrganizationRequest.Name` 与 `models.Site.Name`；删除旧 `orgName` 变量与「空则回落『中转网点』」的兜底（binding `required` 仍在，空白串由此进入归一化判定）。
2. **改名（`UpdateAdminTransitSite`）**：先 `First` 载入站点（不存在 → `404/40400`），再按 #2457 口径处理 `name`：
   - `rawChanged := *req.Name != site.Name`、`nameChanged := NormalizeSiteName(*req.Name) != site.Name`；
   - `rawChanged` 为真时先过守卫（全部在 IAM 之前）：归一化后为空 → `400/40002`「中转网点名称不能为空」；`site.OrgID` 为空 → `400/40002`「该中转网点未绑定 IAM 组织，无法改名（禁止本地单边改名）」；`site.OrgID == site.TenantID` → `400/40002`「该中转网点是平台锚点组织，禁止改名」（防止把平台租户/根组织改名）；
   - `nameChanged` 为真 → **先写 IAM**（有调用者 token 用 `UpdateOrganizationNameWithToken`，无 token 用服务凭据；`ErrIAMForbidden` 且调用者持 `SysPermOrganizationUpdate` 位时按 #2457 D3 用服务凭据重试一次并留审计日志），失败按哨兵映射 `403/40301`、`404/40400`、`409/40900`、其余 `502/50000` 并 **return，不写本地**；
   - IAM 成功后 `updates["name"] = 归一化名`；本地写失败且已改名 → `500/50000`「IAM 已改名，本地同步失败，请重试」。
   - `address` / `phone` / `contact_name` 的既有行为与错误码不变（本单不扩面）。
3. **PC 反馈（`TransitCenter.jsx`）**：`handleSiteSubmit` 合并创建/编辑两条路径——非 `20000` → `message.error(r.message || '更新失败'/'创建失败')` 且不关弹窗、不 `fetchAll`；catch 分支用 `userFacingErrorMessage(e, ...)`（400/403/5xx 由传输层抛出）。新增接线守卫测试锁死这两条。
4. **文档**：`docs/spec/api/api.md` 网点创建章节的 #2477 注后追加一条 `注（#2674）`：中转网点（`POST/PUT /api/admin/transit-sites`）共用同一归一化函数与 IAM-first 改名口径，含新增 `400/40002`、`409/40900` 分支。

### 范围边界说明（为什么不是计划缺口）

- 中转网点管理端点（`/api/admin/transit-sites`）在 `api.md` 里**从未建过章节**（#1935 遗留）。本单不补整章（避免大段新契约一次性引入无证据面），只在既有网点章节追加 1 条口径注；整章另立见 `## Out of Scope`。
- #2674 正文的建议断言「`中转 网点` 与 `中转网点` 归一化后同串」**与 #2477 D2 相反**：D2 只折叠**连续**空白，内部单个空格是语义分隔符（`海淀 店 ≠ 海淀店`）。本单按 D2 口径：`"中转\u3000\u3000网点"`/`"中转\t网点"`/`"中转  网点"` → `"中转 网点"`（同串），而 `"中转 网点" ≠ "中转网点"`（`SPACE_SIGNIFICANT=1` 显式断言，防后续误把归一化扩成「删全部空白」）。「有空格 vs 无空格」的视觉近似仍由 beaconiam#517 在 IAM 唯一性比较侧消除（与 #2477 一致的登记）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| 归一化在中转样本上的口径（复用既有函数，不改实现） | `backend/handlers/transit_site_name_2674_test.go` | `go test ./handlers -run TestNormalizeTransitName2674 -v` | `" 中转网点 "` / `"中转\u3000\u3000网点"` / `"中转\t网点"` / `"\u3000 "` 四个样本 | backend（单元） | `NORM_TRANSIT_TRIM=1` `NORM_TRANSIT_FULLWIDTH=1` `NORM_TRANSIT_TAB=1` `NORM_EMPTY=1` `SPACE_SIGNIFICANT=1` `RED_OLD_TRIMSPACE_DISTINCT=1` `GREEN_NORMALIZED_SAME=1` | R1 |
| 创建：归一化名同时写 IAM 组织名与本地 `sites.name` | `backend/handlers/transit_site_admin.go` / `backend/handlers/transit_site_name_2674_test.go` | `POST /api/admin/transit-sites` | `{"name":" 中转\u3000\u3000网点 ","address":"...","phone":"..."}` | backend（集成，fake IAM） | `HTTP=200` `IAM_CREATE_CALLS=1` `IAM_NAME=中转 网点` `LOCAL_NAME=中转 网点` `NAMES_EQUAL=1` | R2 |
| 创建：归一化后为空在 IAM 之前拒绝 | 同上 | 同上 | `{"name":"\u3000  ",...}` | backend（集成） | `HTTP=400` `CODE=40002` `MSG_ZH=1` `IAM_CREATE_CALLS=0` `SITES=0` | R3 |
| 改名：IAM 先写、本地后写，两处同串 | `backend/handlers/transit_site_admin.go` / `backend/handlers/transit_site_name_2674_test.go` | `PUT /api/admin/transit-sites/:id` | 现名 `旧中转站` + `{"name":" 新\u3000站 "}` | backend（集成，fake IAM 记录 PUT 名） | `HTTP=200` `IAM_PUT_CALLS=1` `RENAME_IAM_NAME=新 站` `RENAME_LOCAL_NAME=新 站` `NAMES_EQUAL=1` | R4 |
| 改名守卫与幂等（空名 / 空白变体 / 未绑组织） | `backend/handlers/transit_site_admin.go` | 同上 | (a) `{"name":"\u3000 "}` (b) 现值 `新 站` + `{"name":"新\u3000站"}` (c) `org_id` 为空 | backend（集成） | (a)`EMPTY_HTTP=400` `EMPTY_CODE=40002` (b)`VARIANT_IAM_PUT_CALLS=0` `VARIANT_LOCAL_UNCHANGED=1` (c)`NOORG_HTTP=400` `NOORG_CODE=40002` `NOORG_IAM_PUT_CALLS=0` | R5 |
| 改名失败门禁：IAM 冲突/权限失败时本地不得落笔 | `backend/handlers/transit_site_admin.go` | 同上 | (a) IAM 返回 409 (b) IAM 返回 403 且调用者无 `organization_update` 位 | backend（集成） | (a)`CONFLICT_HTTP=409` `CONFLICT_CODE=40900` `CONFLICT_LOCAL_UNCHANGED=1` (b)`FORBIDDEN_HTTP=403` `FORBIDDEN_CODE=40301` `FORBIDDEN_LOCAL_UNCHANGED=1` | R6 |
| 后端构建 + 定向回归（handlers 包 2674 用例 + #2477/#2552 既有用例） | `backend/handlers/transit_site_admin.go` / `backend/handlers/transit_site_name_2674_test.go` | `bash scripts/verify-2674.sh r7` | 修后树（fix commit 之后） | backend | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_HANDLERS_OK=1` | R7 |
| PC 编辑/创建提交的失败分支接线（非 20000 → 错误提示且不关弹窗） | `frontend-pc/src/pages/admin/transit/TransitCenter.jsx` / `frontend-pc/tests/transitSiteSubmitWiring.test.mjs` | `node --test frontend-pc/tests/transitSiteSubmitWiring.test.mjs` | 源码接线（`api.put`/`api.post` 结果判定 + catch 兜底） | frontend-pc（静态接线守卫，`evidence_type: static`） | `EDIT_CHECKS_CODE=1` `CREATE_CHECKS_CODE=1` `CATCH_USES_USER_FACING=1` `SUCCESS_ONLY_ON_20000=1` | R8 |
| PC 构建（改动页可编译挂载） | `frontend-pc/src/pages/admin/transit/TransitCenter.jsx` | `bash scripts/verify-2674.sh r9` | 修后树 | frontend-pc | `PC_LINT_OK=1` `PC_BUILD_OK=1` | R9 |

### Input Truth & Tool Preflight

- **source of truth**：`origin/develop`（含 #2477 的 `NormalizeSiteName`、#2457 的 IAM-first 改名、#2552 的中转组织域）。开工前 `git fetch origin` 并以 `origin/develop` 为 base 创建 worktree，确认 `backend/handlers/site_name_2477.go` 存在；缺失 → 停止（说明 base 错），不得本地重写归一化函数。
- **口径权威**：#2477 Decision Lock D1–D5（IAM 判重、归一化范围、两处同串、空名 400/40002 且在 IAM 前）+ #2457（IAM-first、错误码映射）+ #2552（`sites.org_id` ≠ `sites.tenant_id`）。
- **差异核对**：实现前 `git grep -n "NormalizeSiteName" origin/develop` 应为 2 处调用（CreateSite / UpdateSite）；本单新增 2 处调用后为 4 处，禁止出现第三套归一化实现。
- **损坏输入拒绝**：`NormalizeSiteName` 对纯空白返回空串；handler 必须在写任何一侧之前拒绝（R3/R5 断言 IAM 调用计数为 0）。
- **工具盲区**：fake IAM 只覆盖本单用到的端点（token / organizations 列表 / 命名空间建组织 / `PUT /api/v1/organizations/{id}` / role-templates）；`UpdateOrganizationNameWithToken` 成功路径要求响应含 `id`，fake 必须返回，否则会出现「IAM 假失败」。PC 无 jsdom/@testing-library，故 R8 走仓库既有「源码接线守卫 + `node --test`」先例（#2569），不做渲染级断言（见 D9）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 归一化 owner | 唯一入口 = `NormalizeSiteName`（#2477）；本单**只调用**，不复制/不改实现；`grep` 复核无第二套 |
| D2 | 归一化范围 | trim + 连续空白折叠（含 U+3000 / `\t` / `\n`）；**不**折大小写；`"中转 网点" ≠ "中转网点"`（内部单空格有意义，`SPACE_SIGNIFICANT=1` 钉死）；「有空格 vs 无空格」的视觉近似归 beaconiam#517（与 #2477 §D2 登记一致） |
| D3 | 写库一致性 | 同一归一化串写 IAM 组织名与本地 `sites.name`（创建）/ 先 IAM 后本地（改名）；禁止本地单边改名 |
| D4 | 改名守卫 | `org_id` 空 → 400/40002；`org_id == tenant_id`（平台锚点）→ 400/40002；两者都在 IAM 调用之前 |
| D5 | 空名 | 归一化后为空 → 400/40002 + 中文；创建路径在租户校验与 IAM 之前；改名前置于守卫链首 |
| D6 | 重名判重 | 唯一权威 = IAM；本单**不加**本地重名预检、**不加**唯一索引；IAM 409 → 409/40900 |
| D7 | 失败不落笔 | IAM 改名失败（403/404/409/其它）→ 不写本地并返回映射错误码；本地写失败且 IAM 已改名 → 500/50000 + 「请重试」可重试口径 |
| D8 | PC 反馈 | 非 `20000` 一律错误提示并保留弹窗（不得显示「已更新」）；异常文案唯一出口 = `userFacingErrorMessage`；禁止直接用 `e.message` |
| D9 | UI static exemption | R8 声明 `evidence_type: static`：`frontend-pc` 无 jsdom/@testing-library（`package.json` 仅 `lint`/`build`），渲染级断言不可得；沿用 #2569 R14 的接线守卫先例 + R9 全量 `vite build`。本行由 Architect 记录，属 **UI static exemption**（Owner 豁免口径见 `prompts/checks/verification-matrix.md`）；若审计要求渲染级证据，须先由 Owner 追加前端测试栈（另立 Issue），不在本单扩面 |
| D10 | 既有断言翻转 | **0 处翻转**：`TestUpdateAdminTransitSiteContactName` 传 `name` = 现值 → `rawChanged=false` → 不进守卫、不调 IAM，仍 200；`TestCreateAdminTransitSiteValidation` 的 `"北京中转站"` 归一化后不变 → 断言不变 |

### Out of Scope

- `api.md` 为 `/api/admin/transit-sites` 补完整章节（含成员/路由端点）——历史遗留，非本单缺陷面；本单只加 1 条口径注。
- 存量中转网点改名（尤其 `org_id == tenant_id` 的历史行）：本单只加守卫拒绝，不提供批量修正脚本/数据订正。
- 大小写折叠、Unicode NFC 全量规范化、「删除全部空白」的近似判重（D2 边界，归 beaconiam#517）。
- 成员/路由/停用删除端点的行为与错误码。
- 前端渲染级测试栈引入（D9 记录为豁免，不由本单承担）。
- 中转网点名称在移动端/H5 的展示差异（无相关入口）。

### G0 Golden Acceptance

| 行 | fixture | 执行 | 产物 | 断言 | 负例 |
|---|---|---|---|---|---|
| R1 | 4 组中转网点名样本 + 修前 `TrimSpace` 对照 | `bash scripts/verify-2674.sh r1 > docs/evidence/2674/R1-normalize.txt` | `docs/evidence/2674/R1-normalize.txt` | `NORM_TRANSIT_TRIM=1` `NORM_TRANSIT_FULLWIDTH=1` `NORM_TRANSIT_TAB=1` `NORM_EMPTY=1` `SPACE_SIGNIFICANT=1` `RED_OLD_TRIMSPACE_DISTINCT=1` `GREEN_NORMALIZED_SAME=1` | 归一化过宽（`SPACE_SIGNIFICANT=0`，把「中转网点」与「中转 网点」判同）或过窄（`NORM_TRANSIT_FULLWIDTH=0`）→ FAIL |
| R2 | 平台租户 + fake IAM（记录 `POST .../organizations` body） | `bash scripts/verify-2674.sh r2 > docs/evidence/2674/R2-create.txt` | `docs/evidence/2674/R2-create.txt` | `HTTP=200` `IAM_CREATE_CALLS=1` `IAM_NAME=中转 网点` `LOCAL_NAME=中转 网点` `NAMES_EQUAL=1` | IAM 名或本地名仍含 `U+3000`/首尾空格（`NAMES_EQUAL=0`）、或本地/IAM 各写一份不同串 → FAIL |
| R3 | 纯空白名 `"\u3000  "` | `bash scripts/verify-2674.sh r3 > docs/evidence/2674/R3-create-empty.txt` | `docs/evidence/2674/R3-create-empty.txt` | `HTTP=400` `CODE=40002` `MSG_ZH=1` `IAM_CREATE_CALLS=0` `SITES=0` | 调了 IAM（计数 >0）、或返回 500、或落了空名站点 → FAIL |
| R4 | 既有中转网点（`org_id` 为独立 branch 组织）+ fake IAM | `bash scripts/verify-2674.sh r4 > docs/evidence/2674/R4-rename.txt` | `docs/evidence/2674/R4-rename.txt` | `HTTP=200` `IAM_PUT_CALLS=1` `RENAME_IAM_NAME=新 站` `RENAME_LOCAL_NAME=新 站` `NAMES_EQUAL=1` | 只写本地（`IAM_PUT_CALLS=0`）、IAM 带未归一化名、或两处不同串 → FAIL |
| R5 | (a) 空白名 (b) 现值 `新 站` + `新\u3000站` (c) `org_id=''` | `bash scripts/verify-2674.sh r5 > docs/evidence/2674/R5-guards.txt` | `docs/evidence/2674/R5-guards.txt` | `EMPTY_HTTP=400` `EMPTY_CODE=40002` `VARIANT_IAM_PUT_CALLS=0` `VARIANT_LOCAL_UNCHANGED=1` `NOORG_HTTP=400` `NOORG_CODE=40002` `NOORG_IAM_PUT_CALLS=0` | 空白变体被当成改名（`IAM_PUT_CALLS=1` 并用全角变体覆盖本地）、或未绑组织仍本地改名 → FAIL |
| R6 | fake IAM：`PUT` 返回 409；调用者无 `organization_update` 位时返回 403 | `bash scripts/verify-2674.sh r6 > docs/evidence/2674/R6-iam-failure.txt` | `docs/evidence/2674/R6-iam-failure.txt` | `CONFLICT_HTTP=409` `CONFLICT_CODE=40900` `CONFLICT_LOCAL_UNCHANGED=1` `FORBIDDEN_HTTP=403` `FORBIDDEN_CODE=40301` `FORBIDDEN_LOCAL_UNCHANGED=1` | IAM 失败仍写本地（`*_LOCAL_UNCHANGED=0`）、或错误码退化成 500 → FAIL |
| R7 | 修后树（`FIX_REF` = 最新 `fix(issue-2674)` 提交） | `bash scripts/verify-2674.sh r7 > docs/evidence/2674/R7-go-gate.txt` | `docs/evidence/2674/R7-go-gate.txt` | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_HANDLERS_OK=1` | 编译失败、gofmt 有差异、或 handlers 定向用例失败（含 #2477/#2552 回归）→ FAIL |
| R8 | `TransitCenter.jsx` 源码 + 接线守卫用例 | `bash scripts/verify-2674.sh r8 > docs/evidence/2674/R8-pc-wiring.txt` | `docs/evidence/2674/R8-pc-wiring.txt` | `EDIT_CHECKS_CODE=1` `CREATE_CHECKS_CODE=1` `CATCH_USES_USER_FACING=1` `SUCCESS_ONLY_ON_20000=1` | 编辑分支不判 `r.code`（409 显示「已更新」）、或 catch 直出 `e.message` → FAIL |
| R9 | 修后树 `frontend-pc` | `bash scripts/verify-2674.sh r9 > docs/evidence/2674/R9-pc-build.txt` | `docs/evidence/2674/R9-pc-build.txt` | `PC_LINT_OK=1` `PC_BUILD_OK=1` | eslint 报 `no-undef`/`no-unused-vars` 或 `vite build` 失败 → FAIL |

### Evidence Types

| 行 | 类型 | 说明 |
|---|---|---|
| R1 | unit | 纯函数表驱动 + 修前/修后对照样本 |
| R2–R6 | integration | handler + fake IAM（记录建组织/PUT 组织名与调用计数） |
| R7 | build | `go build ./...` + `gofmt` + handlers 定向回归 |
| R8 | static | 源码接线守卫（`node --test`），`evidence_type: static`（D9 UI static exemption） |
| R9 | build | `frontend-pc` eslint + `vite build` |

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2674.sh r1 > docs/evidence/2674/R1-normalize.txt` | `docs/evidence/2674/R1-normalize.txt` | exit 0 且含 `NORM_TRANSIT_TRIM=1` `NORM_TRANSIT_FULLWIDTH=1` `NORM_TRANSIT_TAB=1` `NORM_EMPTY=1` `SPACE_SIGNIFICANT=1` `RED_OLD_TRIMSPACE_DISTINCT=1` `GREEN_NORMALIZED_SAME=1` | PASS（7 token） | 归一化过宽/过窄 → FAIL | dev |
| R2 | `bash scripts/verify-2674.sh r2 > docs/evidence/2674/R2-create.txt` | `docs/evidence/2674/R2-create.txt` | exit 0 且含 `HTTP=200` `IAM_CREATE_CALLS=1` `IAM_NAME=中转 网点` `LOCAL_NAME=中转 网点` `NAMES_EQUAL=1` | PASS（5 token） | 两处名字不一致 → FAIL | dev |
| R3 | `bash scripts/verify-2674.sh r3 > docs/evidence/2674/R3-create-empty.txt` | `docs/evidence/2674/R3-create-empty.txt` | exit 0 且含 `HTTP=400` `CODE=40002` `MSG_ZH=1` `IAM_CREATE_CALLS=0` `SITES=0` | PASS（5 token） | 调 IAM / 落库 / 500 → FAIL | dev |
| R4 | `bash scripts/verify-2674.sh r4 > docs/evidence/2674/R4-rename.txt` | `docs/evidence/2674/R4-rename.txt` | exit 0 且含 `HTTP=200` `IAM_PUT_CALLS=1` `RENAME_IAM_NAME=新 站` `RENAME_LOCAL_NAME=新 站` `NAMES_EQUAL=1` | PASS（5 token） | 只写本地 / 名字不一致 → FAIL | dev |
| R5 | `bash scripts/verify-2674.sh r5 > docs/evidence/2674/R5-guards.txt` | `docs/evidence/2674/R5-guards.txt` | exit 0 且含 `EMPTY_HTTP=400` `EMPTY_CODE=40002` `VARIANT_IAM_PUT_CALLS=0` `VARIANT_LOCAL_UNCHANGED=1` `NOORG_HTTP=400` `NOORG_CODE=40002` `NOORG_IAM_PUT_CALLS=0` | PASS（7 token） | 守卫缺失 / 空白变体触发改名 → FAIL | dev |
| R6 | `bash scripts/verify-2674.sh r6 > docs/evidence/2674/R6-iam-failure.txt` | `docs/evidence/2674/R6-iam-failure.txt` | exit 0 且含 `CONFLICT_HTTP=409` `CONFLICT_CODE=40900` `CONFLICT_LOCAL_UNCHANGED=1` `FORBIDDEN_HTTP=403` `FORBIDDEN_CODE=40301` `FORBIDDEN_LOCAL_UNCHANGED=1` | PASS（6 token） | IAM 失败仍写本地 / 码退化 → FAIL | dev |
| R7 | `bash scripts/verify-2674.sh r7 > docs/evidence/2674/R7-go-gate.txt` | `docs/evidence/2674/R7-go-gate.txt` | exit 0 且含 `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_HANDLERS_OK=1` | PASS（3 token） | 构建/回归失败 → FAIL | dev |
| R8 | `bash scripts/verify-2674.sh r8 > docs/evidence/2674/R8-pc-wiring.txt` | `docs/evidence/2674/R8-pc-wiring.txt` | exit 0 且含 `EDIT_CHECKS_CODE=1` `CREATE_CHECKS_CODE=1` `CATCH_USES_USER_FACING=1` `SUCCESS_ONLY_ON_20000=1` | PASS（4 token） | 接线缺失 → FAIL | dev |
| R9 | `bash scripts/verify-2674.sh r9 > docs/evidence/2674/R9-pc-build.txt` | `docs/evidence/2674/R9-pc-build.txt` | exit 0 且含 `PC_LINT_OK=1` `PC_BUILD_OK=1` | PASS（2 token） | lint/build 失败 → FAIL | dev |

### Artifact Provenance

- R1–R9 首行：`# build=1.0.<短码> commit=<40位> dirty=false`（三 token：`# build=1.0.` / `# commit=` / `# dirty=false`）
- `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`
- 产物：
  - `docs/evidence/2674/R1-normalize.txt`
  - `docs/evidence/2674/R2-create.txt`
  - `docs/evidence/2674/R3-create-empty.txt`
  - `docs/evidence/2674/R4-rename.txt`
  - `docs/evidence/2674/R5-guards.txt`
  - `docs/evidence/2674/R6-iam-failure.txt`
  - `docs/evidence/2674/R7-go-gate.txt`
  - `docs/evidence/2674/R8-pc-wiring.txt`
  - `docs/evidence/2674/R9-pc-build.txt`
- `docs/evidence/2674/evidence.json`（每行 `pass=true`，`dirty=false`）

### Dependencies

无
（说明：base = `origin/develop` `bfd803f80`，已含归一化入口、IAM-first 改名口径、中转组织域与 PC 错误映射等先决实现，故本单无前置 Issue。）

### Workload

- Size: L
- Basis: 9 条证据行；2 个后端 handler 入口 + 1 个新 Go 测试文件 + 1 个 PC 页面接线 + 1 个 PC 接线守卫 + 证据 harness + 1 条文档注；2 个模块（backend / frontend-pc）；无 migration、无 DB 变更、无跨仓依赖
- Confidence: high

### Files（变更文件清单）

- `backend/handlers/transit_site_admin.go`
- `backend/handlers/transit_site_name_2674_test.go`
- `frontend-pc/src/pages/admin/transit/TransitCenter.jsx`
- `frontend-pc/tests/transitSiteSubmitWiring.test.mjs`
- `docs/spec/api/api.md`
- `scripts/verify-2674.sh`
- `docs/evidence/2674/plan.md`
- `docs/evidence/2674/R1-normalize.txt`
- `docs/evidence/2674/R2-create.txt`
- `docs/evidence/2674/R3-create-empty.txt`
- `docs/evidence/2674/R4-rename.txt`
- `docs/evidence/2674/R5-guards.txt`
- `docs/evidence/2674/R6-iam-failure.txt`
- `docs/evidence/2674/R7-go-gate.txt`
- `docs/evidence/2674/R8-pc-wiring.txt`
- `docs/evidence/2674/R9-pc-build.txt`
- `docs/evidence/2674/evidence.json`
- `docs/evidence/2674/pre-ready-2674.json`
- `docs/evidence/2674/summary.md`

*Model: DeepSeek V4.1 Flash 1017*

