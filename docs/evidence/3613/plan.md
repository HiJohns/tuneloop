## Accepted Plan (Rev 2)

Issue: #3613 — 【bug】维修师手机员工账户，看不到维修订单，无法进行报价。
Checks-Index: v1

> Rev 2（plan_gap，Round 1 fixreview）：按 Investigation Packet 修订 §1.1 / §1.2 / §1.6 / Core Update / R1 断言，将 `Requote` 的有效角色门控与报价归属查询纳入本单；不新增矩阵行/合同行/Files，D1–D9 其余决策不变。

Tags: bug, code:go, code:js, frontend-ux, role-gate

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,scope:mobile,code:frontend" --files "backend/handlers/repair_request.go,backend/handlers/quote.go,frontend-mobile/src/utils/role.js,frontend-mobile/src/pages/RepairRequestDetail.jsx,frontend-mobile/src/pages/MyRepairs.jsx" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> `WARN:CHECK_UNKNOWN_TAG scope:mobile` / `WARN:CHECK_UNKNOWN_TAG code:frontend` 是宽泛/非枚举标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选中的模块只按内联最小步骤处理，不打开未选模块。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与测试阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：[Core Update Required] 已读 `AGENTS.md` 核心文档清单及 `docs/spec/ui/ui.md` §2.9、`docs/spec/api/api.md` §7.12/§7.13；两处仍写「本单站点 / 员工按本人全部站点」，未覆盖 #3257/#3258 后的商户级技师（无 site_members 行、JWT fn_roles=repair_technician 且 oid==tid）。本计划先按 `## Core Update` 同步两份核心文档，再改实现与测试。

## 0. 现状与根因（只读核对）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 维修师身份已是**商户级**（无 `site_members` 行；能力来自 JWT `fn_roles=repair_technician`，登录组织 `oid==tid==商户根`）；`services.IsMerchantLevelTechnician` 是唯一谓词 | `backend/services/technician_scope.go:30-46`、`docs/ops/technician-identity.md` | #3257 D-12 / #3258 去网点化后的生产标准形态 |
| F2 | 旧 v3 维修工单列表 `GET /api/repair-requests` 对非 USER 只取 `resolveOperatorSiteMemberships`（`site_members`）的站点；商户级技师没有 `site_members` 行 → `siteIDs` 为空 → 恒返回空列表 | `backend/handlers/repair_request.go:30-67`（尤其 48-61） | 与 `GET /api/repair-requests/:id` 已支持 `merchantTechnicianCoversSite` 不一致（`repair_request.go:1331-1344`） |
| F3 | 旧 v3 报价列表 `GET /api/repair-requests/:id/quotes` 同样只按 `site_members` 的站点过滤；商户级技师看到空报价列表 | `backend/handlers/quote.go:111-152`（尤其 138-151） | 对比 `SubmitQuote` 已有 `merchantTechnicianCoversSite` 兜底（`quote.go:66`） |
| F4 | `SubmitQuote` 只匹配主角色 `m.Role == "repair_technician"`，未读 `m.EffectiveRoles()`；`site_members.roles` 含技师的复合角色（员工+技师）会被拒绝 | `backend/handlers/quote.go:53-68`、`backend/models/models.go:1086-1119` | 同族角色集合口径（#2034）漏用；后端 `hasSiteRole` 已按 `Roles` 判定（`repair.go:647`） |
| F5 | 移动端 `RepairRequestDetail` 以 `sites.some(role === 'repair_technician')` 作为唯一技师门控；`/site-members/me` 的 `sites` 只来自 `site_members` 行，商户级技师 `sites=[]` → 隐藏「添加报价/提交报价/重新报价/添加记录」 | `frontend-mobile/src/pages/RepairRequestDetail.jsx:55-67, 385-391, 640-715`；`backend/handlers/role.go:16-85` | 直接导致「无法进行报价」；同时未读 `site.roles` 多角色集合 |
| F6 | `GET /api/repair/mine`、`GET /api/repair/pending`、`GET /api/repair-requests/:id`、`POST /api/repair-requests/:id/quotes` 已具备商户级技师能力（#2849/#3258），但移动端列表/详情门控未跟上 | `backend/handlers/repair.go:505-545, 654-675`、`repair_request.go:817-824, 1331-1344`、`quote.go:53-70` | 「商户级技师能在 v3 报价/维修」后端已通，前端列表/详情却被站点门控隐藏 |
| F7 | `MyRepairs` 对员工默认 `svcTab='legacy'`（维修工单），纯维修师的工作台/待报价在新「维修服务」Tab；从底部「维修」Tab 进入时无 `?tab=service`（BottomNav 只跳 `/my-repairs`），技师首屏看不到待报价维修服务单 | `frontend-mobile/src/pages/MyRepairs.jsx:52-53, 75, 88-92, 146, 224-229, 316-326`；`frontend-mobile/src/components/BottomNav.jsx:34` | 直接导致「看不到维修订单」；Profile 金刚区/通知虽带 `?tab=service`，底部导航未带 |
| F8 | 新维修服务（`type=service`）的 `scope=mine` 列表与 `POST /api/repair-services/:id/quote` 对 `STAFF + fn repair_technician + oid==tid`（无 site_members）按现有代码可通（`isRepairStaffRole("STAFF")=true`、`repairServiceStaffAllowed` 走商户范围、`me=localUserIDBySub` 匹配 `technician_id=users.id`） | `backend/handlers/repair_service.go:143-152, 320-335, 1904-1955, 1047-1080`；`backend/services/technician_scope.go` | 新服务链路无需改后端；R1 增加回归断言锁定该形态，前端仅修默认入口/门控 |
| F9 | 现有测试盲区：`repair_request_auth_1881_test.go` 只测站点技师；`technician_scope_2849_test.go` / `repair_technician_merchant_3258_test.go` 未覆盖旧 v3 `GET /api/repair-requests` 与 `GET /api/repair-requests/:id/quotes` 的商户级技师可见性；page-smoke 无维修师 v3 报价面板/`MyRepairs` 默认 Tab 用例 | `backend/handlers/repair_request_auth_1881_test.go:92-106, 240-270`、`backend/handlers/repair_technician_merchant_3258_test.go`、`frontend-mobile/scripts/page-smoke/` | 本次缺陷正落在未覆盖的「商户级技师 + v3 列表/报价列表/前端详情门控」组合 |
| F10 | 文档契约过期：`docs/spec/ui/ui.md` §2.9.0 R7 仅写「顾客本人 / 报价所属站点成员」；`/repair-request` 写「本单站点」；§2.9.1 未写维修师默认 Tab；`docs/spec/api/api.md` §7.12.2/§7.13.1/§7.13.2 未载商户级技师口径 | `docs/spec/ui/ui.md:1343-1370, 1400-1411`；`docs/spec/api/api.md:4932-4935, 4961-4971` | 需同批 `## Core Update` |
| F11 | `Requote` 站点技师门控只认主角色 `m.Role == "repair_technician"`；报价归属查询只按 `role = "repair_technician"`；复合角色站点技师（`site_members.roles=["site_member","repair_technician"]`、主 `role=site_member`）在前端显示「重新报价」但后端 403；`merchantTechnicianCoversSite` 仅兜底商户级技师 | `backend/handlers/repair_request.go:1085-1090, 1130-1140`；`backend/handlers/repair.go:679-700`（`hasSiteRole` 按 `Roles` 有效集合）；`frontend-mobile/src/pages/RepairRequestDetail.jsx:76-78, 651-715` | Round 1 Audit Bug 1（High）；同族 #2034 有效角色口径漏用，Rev 2 纳入修复 |
| F12 | 既有 `Requote` 测试仅覆盖单角色站点技师与商户级技师，缺复合角色站点技师正例/非本站点与普通 site_member 负例 | `backend/handlers/repair_request_auth_1881_test.go:218-234`；`backend/handlers/repair_technician_merchant_3258_test.go:87-96, 162-167` | R1 增补回归断言（沿用既有测试文件与 R1 合同行） |

## 1. 实现设计

### 1.0 先文档（[Core Update Required]）

先按 `## Core Update` 修订 `docs/spec/ui/ui.md` §2.9 与 `docs/spec/api/api.md` §7.12/§7.13（目标口径：`target_semantics` —— 商户级技师 = JWT `fn_roles` 含 `repair_technician` 且 `oid==tid`，无 `site_members` 行；覆盖其商户所属全部网点 `sites.tenant_id == tid`），再写代码与测试。`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md` 与本次改动不冲突，不改；README 无相关维修描述，无需同步。

### 1.1 后端旧 v3 工单列表（`backend/handlers/repair_request.go`）

- 新增包内 helper `merchantSiteIDsForTechnician(ctx, db) ([]string, error)`：
  - 仅当 `services.IsMerchantLevelTechnician(middleware.GetFunctionalRoles(ctx), middleware.GetOrgID(ctx), middleware.GetTenantID(ctx))` 为真时查询；
  - 查询 `sites` 表 `WHERE tenant_id = middleware.GetTenantID(ctx)` 的 `id`（与 `merchantTechnicianCoversSite` 的 `site.TenantID == tid` 同一口径；不查他商户、不返回空集时放大范围）；
  - 查询失败返回 error，handler 返回 `500` + 中文 message（禁止静默降级为全量；fail-closed）。
- `RepairRequestHandler.List` 非 USER 分支：
  - 先保留原有 `resolveOperatorSiteMemberships` 站点集合；
  - 再并入 `merchantSiteIDsForTechnician` 返回的商户站点（去重）；
  - 仍 `len(siteIDs)==0` 返回空列表；按 `site_id IN ?` 过滤（保持 v3 legacy `type <> 'service'` 与站点隔离）；
  - 无 `site_members` 且非商户级技师、或 `fn_roles` 无 repair_technician 的 STAFF 仍返回空（不回退全量）。
- `Requote`（同一文件，Rev 2 增补；Round 1 Audit Bug 1）：
  - 站点技师鉴权改为有效角色集合：`hasSiteRole(resolveOperatorSiteMemberships(db, userID), requoteSiteID, services.RoleRepairTechnician)`（`Roles` 优先、回退主 `Role`），替换 `m.Role == "repair_technician"`；
  - 保留 `merchantTechnicianCoversSite(ctx, db, requoteSiteID)` 商户级技师兜底；跨站点/跨商户仍拒绝（同商户非本站点 403；tenant scope 外 404/不可见），不得放宽；
  - 技师报价归属查询（`backend/handlers/repair_request.go:1130-1140`）改为按成员有效角色集合（`EffectiveRoles`/`Roles` 含 `repair_technician`）查找本工单站点，不再只读主 `role`；找不到时仍回退 `requoteSiteID`（工单/受控站点）；不改请求/响应字段与通知逻辑。
- 不改 `Get` / `AddRecord` / `CompleteRepairRequest` / `TakeoverRepair`（已按 #3258 走 `merchantTechnicianCoversSite`）；不改 `Response` 结构。

### 1.2 后端旧 v3 报价与列表（`backend/handlers/quote.go`）

- `SubmitQuote`：
  - 站点技师匹配改为使用成员有效角色集合（`hasSiteRole([]siteMembership{m}, m.SiteID, "repair_technician")` 或等价 `m.Roles` 判定），修复 `site_members.roles` 含技师但主角色为 `site_member` 的复合角色被拒；
  - 保留 `merchantTechnicianCoversSite(ctx, db, reqModel.SiteID)` 兜底（商户级技师无 site_members → `siteID=reqModel.SiteID`），跨商户仍 403；不改请求/响应字段。
- `ListQuotes`：
  - 非 USER 分支在现有 `resolveOperatorSiteMemberships` 站点集合上，用同一 `merchantSiteIDsForTechnician(ctx, db)` 并入商户站点（去重）；
  - 查询失败返回 `500` 中文 message（不静默空集）；`len(siteIDs)==0` 仍返回空列表；
  - 仍按 `repair_quotes.site_id IN siteIDs` 过滤（跨站点/跨商户不可见）；不改受控脱敏逻辑。
- `Requote`（`repair_request.go`，Rev 2 增补）：其有效角色门控与报价归属口径与本节 `SubmitQuote` 一致（`hasSiteRole` + 商户级技师兜底；归属工单/受控站点），`ListQuotes` 可见性规则不变。

### 1.3 前端角色谓词（`frontend-mobile/src/utils/role.js`）

- 新增 `isMerchantLevelTechnician(token = getToken())`：
  - `parseJWT(token)` 解析 claims；`claims.fn_roles` 数组逐项 trim + lower 含 `repair_technician`；
  - `oid`、`tid` 非空且 `oid === tid`（与后端 `services.IsMerchantLevelTechnician` 同口径）；
  - 仅用于前端显示门控，后端仍是鉴权权威。
- 保留 `isStaffRole` / `isPureTechnician` 语义不变。

### 1.4 移动端维修工单详情（`frontend-mobile/src/pages/RepairRequestDetail.jsx`）

- 读取 JWT 中的 `roles`/`sites`（`/site-members/me`）时按每条站点成员的 `roles` 数组（缺省回退 `role`）计算有效角色：
  - `isRequestSiteStaff`：`requestSiteIds` 命中站点且有效角色含 `site_admin` 或 `site_member`；
  - `isRequestSiteTech`：`requestSiteIds` 命中站点且有效角色含 `repair_technician`，**或** `isMerchantLevelTechnician(token) && !!request`（`request` 已由 `GET /api/repair-requests/:id` 服务端鉴权通过后才会设置；后端 `SubmitQuote`/`ListQuotes`/`Get` 再次校验，不在前端扩权）。
- 效果：
  - 商户级技师无 `sites` 行也能看到待估价报价列表/「添加报价」/提交表单/「重新报价」/过程记录表单；
  - 复合角色站点技师（`roles` 含 `repair_technician`）同样可见；
  - 普通 site_member / 顾客 / 非商户根 fn 技师（oid!=tid）不显示技师报价表单。
- 不改报价提交 API、表单字段、文案与其它状态分支；不新增原生 HTML 控件（沿用 Taro 组件）。

### 1.5 移动端维修中心默认 Tab（`frontend-mobile/src/pages/MyRepairs.jsx`）

- 初始 Tab 规则保持：顾客→`service`；员工若 `searchParams.get('tab')==='service'`→`service`，否则初始 `legacy`；
- 在 `/site-members/me` 返回后，若 `isPureTech`（`roles` 含 `repair_technician` 且无 `site_admin`/`site_member`）、用户未显式点选过 Tab、且 URL 未指定 `tab` 参数 → 自动切到 `service`（维修师工作台内联 `TechRepairSections`，待报价/报价入口立即可见）；
- 显式 `?tab=legacy` 或用户点选 Tab 后不再自动切换；site 员工默认仍为 `legacy`；`isCustomer` 行为不变。
- 不改列表查询参数、BottomNav 组件与路由；weapp 复用同一 `MyRepairs.jsx`（两端同步生效）。

### 1.6 测试

- 后端新增 `backend/handlers/repair_request_merchant_tech_3613_test.go`：使用 `testfixtures.SetupTestDB(t)`（禁止自建连接/局部 DDL），构造商户 A（tid=oid=A）、网点 S1/S2（`tenant_id=A`）、他商户网点 FS（`tenant_id=foreign`）、他商户租户请求；演员 JWT：`Role="STAFF"`、`FunctionalRoles=["repair_technician"]`、`TenantID=A`、`OrgID=A`、无 `site_members`；覆盖：
  - R1 `GET /api/repair-requests` 返回商户 A 两个网点的 legacy 工单；排除 `site_id=FS`（即使 tenant_id=A，证明按商户站点过滤）与他商户 tenant 请求；普通 site_member 仍只见本网点；无站点员工仍空；商户级技师 `POST /api/repair-requests/:id/quotes` 200 且 quote `site_id=req.SiteID`；`GET /api/repair-requests/:id/quotes` 可见本商户站点报价、排除他商户站点报价；复合角色站点技师（`site_members.roles=["site_member","repair_technician"]`、主 `role=site_member`）`SubmitQuote` 200；旧站点技师报价隔离不回归；
  - R1 `Requote` 回归（Rev 2 增补）：增补 `repairing` 状态工单（S1、S2）与他商户商户级技师夹具；复合角色站点技师对本网点 `repairing` 工单 `POST /api/repair-requests/:id/requote` 200 且 quote `site_id` = 工单/受控站点；既有单角色站点技师与商户级技师 `Requote` 200 不回归；负例：非本网点站点技师（S1 技师对 S2 工单）403、普通 site_member 403、他商户技师（tenant scope 外）拒绝（403/404）；令牌通过 `fmt.Printf` 输出；
  - 新服务回归：商户级技师创建/选师后的 `type=service` 单在 `/api/repair-services?scope=mine&status=pending_quote` 命中，`POST /api/repair-services/:id/quote` 200；跨商户仍不可见/403（fixture 用另一商户对照）；令牌通过 `fmt.Printf` 输出，由 runner 提取。
- 前端新增 `frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx`（vitest + jsdom `render(` + `fireEvent` + `@testing-library/react`）：
  - `RQ3613` describe：商户级技师 token（`role=STAFF`、`fn_roles=["repair_technician"]`、`oid==tid=merchant-a`）、`/site-members/me` 返回 `{roles:["repair_technician"],sites:[]}`、`/repair-requests/rq-1` 为 `pending_assessment`、`/quotes` 返回 1 条待报价（quote_no `Q3613`）、`/records` 返回空；断言「添加报价」可见、点击后出现「提交报价」、`Q3613` 报价单号可见、「添加记录」可见；负例：普通 site_member（无技师角色）无「添加报价」但有「添加记录」；非商户根 fn 技师（oid!=tid 且 sites=[]）无「添加报价」；顾客 token 无「添加报价」；
  - `MYREPAIRS3613` describe：商户级技师 token + `?` 无 tab、`/site-members/me` 返回纯技师 roles/sites、`/repair-services?scope=mine...` 返回一张 `pending_quote` 维修单（repair_code `RS3613`）；断言页面直接渲染「维修师工作台」「待报价」并含 `RS3613`，点击「填写报价」展开「修理费（元）/提交报价」；负例：site_member 员工默认仍为「维修工单」Tab（含「维修工单管理」/本网点工单区，不含「维修师工作台」）；技师带 `?tab=legacy` 保持维修工单 Tab；
  - token 通过 `process.stdout.write` 输出，由 runner 提取。
- 证据 runner `scripts/verify-3613.sh`：source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3613`，末行 `verify_lib_finish 3613`；`r1` Go 定向测试，`r2` vitest RQ3613，`r3` vitest MYREPAIRS3613，`r4` 重命令回归（Go build + ESLint + 定向 vitest 回归 + H5/weapp 构建 + wxml 原生 HTML 探针，重命令经 `heavy-run.sh --scope host` 单条持锁），`r5` 文档静态断言；产物只写 `docs/evidence/3613/R*.txt`，`/work` 生成 `evidence.json` 与 `docs/evidence/3613/pre-ready-3613.json`。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.9.0 / §2.9.1 / §2.9.3 | R7 仅写「顾客本人 / 报价所属站点成员」；`/repair-request` 写「本单站点：报价/维修/过程记录」；`/my-repairs` 维修师视图未写过默认 Tab 与商户级技师 | §2.9.0 R7 改为「顾客本人 / 该单所属站点成员 / 覆盖该站点的商户级技师（JWT fn_roles 含 repair_technician 且 oid==tid）」；`/repair-request` 维修师傅列补「含商户级技师（覆盖本商户所属站点）」；§2.9.1 维修师视图补「商户级技师按本商户全部网点可见；纯维修师未指定 tab 时默认展示『维修服务』Tab（维修师工作台，含待报价），显式 `?tab=legacy` 保留维修工单 Tab」；§2.9.3 待估价/过程记录口径同步 | 目标行为依据 #3257/#3258 商户级技师身份模型；当前文档仍为去网点化前口径，测试/实现需先对齐 |
| `docs/spec/api/api.md` §7.12.2 / §7.13.1 / §7.13.2 | §7.12.2 写「员工 → 本网点」；§7.13.2 写「员工按本人全部站点过滤」；未提商户级技师/有效角色集合/重新报价口径 | §7.12.2 增「商户级技师（JWT fn_roles 含 repair_technician 且 oid==tid）按其商户所属网点集合（sites.tenant_id = tid）查看本商户维修工单，跨商户/跨站点不可见」；§7.13.1 增「站点技师按 site_members 有效角色集合（roles 优先）判定（提交报价与重新报价同一口径）；无 site_members 的商户级技师经 merchantTechnicianCoversSite 兜底，报价归属工单站点」；§7.13.2 增「商户级技师按本商户所属站点过滤报价可见集合」 | 同批 API 契约文档同步（含 Rev 2 Requote 口径），避免实现/文档漂移 |

## Verified Existing Assertions（不翻转既有断言）

- 既有 `repair_request_auth_1881_test.go` 的站点隔离断言（`tech at A must not see B's quotes`、`member at A sees only site A requests`、无站点员工空集）全部保持为真；本单新增商户级技师用例，不改写旧断言。
- 既有 `repair_service_test.go` / `repair_service_quote_flow_2293_test.go` / `technician_scope_2849_test.go` / `repair_technician_merchant_3258_test.go` 语义不变；新增回归只读现有行为。
- 既有前端 `#3372`（MyRepairs 顾客分页）、`#3376`（滚动容器契约）断言不翻转；仅 `MyRepairs` 纯技师无 `tab` 参数时默认 Tab 变化，顾客与 site 员工默认不变。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 维修师手机端 v3「维修工单」列表总为空，无法打开工单去报价 | 商户级技师（relation STAFF + fn repair_technician + oid==tid，无 site_members 行）打开 `/my-repairs` 维修工单列表 | `RepairRequestHandler.List` 非 USER 分支仅从 `resolveOperatorSiteMemberships` 取站点，商户级技师无行 | #1881 只测站点成员；#2849/#3258 未覆盖 v3 列表 | `GET /api/repair-requests/:id/quotes` 同一站点集合过滤 | `repair_request.go` 列表并入 `merchantSiteIDsForTechnician`（sites.tenant_id==tid） | R1：商户级技师列表命中本商户两网点/排除他商户与 FS；站点员工/无站点负例保持 | R1 Go 定向测试 + 同族 `merchantSiteIDsForTechnician` 复用 |
| v3 维修工单详情能看到工单但无「添加报价」按钮，点不了报价 | 商户级技师在 `/repair-request?request_id=...`（`GET` 已允许、`SubmitQuote` 后端已允许兜底） | 前端 `isRequestSiteTech` 只查 `/site-members/me` 的 `sites[role]`，无 site_members 行为空；且不读站点 `roles` 数组 | page-smoke 无维修师报价面板用例 | 复合角色站点技师（`roles=[site_member,repair_technician]`）同样被主角色过滤隐藏 | `role.js::isMerchantLevelTechnician` + `RepairRequestDetail` 有效角色/商户技师门控 | R2：商户级技师 render 有「添加报价」、fireEvent 展开「提交报价」、Q3613 报价列表/添加记录可见；site_member/非商户根 fn/顾客负例无报价表单 | R2 双向渲染断言 + R4 既有 RepairRequestDetail/滚动回归 |
| 报价列表 `GET /api/repair-requests/:id/quotes` 返回空，刚提交的报价也不可见 | 商户级技师或复合角色技师查看工单报价列表 | `ListQuotes` 仅按 site_members 站点过滤，与 `SubmitQuote` 的商户级/有效角色口径不一致 | #1881 R7 只覆盖站点技师 | `SubmitQuote` 也用 `m.Role` 忽略 `site_members.roles` 多角色 | `quote.go`：`ListQuotes` 并入商户站点；`SubmitQuote` 按有效角色匹配 | R1：提交 200 且归属工单站点、本商户报价可见、他商户站点报价排除、复合角色技师 200、原站点隔离保持 | `merchantSiteIDsForTechnician` 单点 + `hasSiteRole` 复用 |
| 维修师从底部「维修」Tab 进入只看到「维修工单」，看不到新维修服务待报价单，无法报价 | 纯维修师无 `?tab=service` 点击底部导航「维修」→ `/my-repairs` | 初始 `svcTab` 对员工固定 `legacy`，未按 pure technician 切换；工作台/报价在 `service` Tab | 现有 page-smoke 无 MyRepairs 技师默认 Tab/维修服务工作台用例 | 独立页 `/tech-repair-workbench` 与 Profile 待报价入口带 `?tab=service` 已可达，底部导航遗漏 | `MyRepairs.jsx` roles 加载后仅纯技师且无显式 tab 默认切 service | R3：render 直接出现「维修师工作台」「待报价」`RS3613`；fireEvent 点「填写报价」出现「提交报价」；site_member 默认 legacy、`?tab=legacy` 显式保留负例 | R3 双向 + R4 `#3372` 顾客分页回归 |
| 商户级技师在新维修服务工作台看不到待报价单 | 商户级技师进入新维修服务列表（`/api/repair-services?scope=mine&status=pending_quote`） | （回归核对）现有后端按 STAFF + local user id 匹配；未发现后端缺陷 | 既有验收多使用带 site_members 的技师夹具 | `ListTasks scope=mine` 与 `Quote` 对无 site_members 形态无显式用例 | 无需改后端；R1 增加回归断言 | R1：商户级技师 service `scope=mine` 命中、`POST /api/repair-services/:id/quote` 200；跨商户不可见负例 | R1 显式用无 site_members 夹具锁定 #3258 后形态 |
| 修复只按商户整体放宽，导致他商户/他网点工单或报价泄漏 | 在 `List`/`ListQuotes` 直接省略 site 过滤或使用 tid 代替商户站点集合 | 错误把「商户级」理解为「租户级全量」 | 原 #1881 只有站点级隔离用例，缺商户级正负对照 | 他商户站点挂在本商户 tenant 下的脏数据（#3258 测试同形） | 过滤集合固定 = 原有成员站点 ∪ `sites.tenant_id==tid` 的商户站点；仍按 `site_id IN` | R1 负例：FS（tenant_id=A 但 site 属他商户）与他商户 tenant 请求均不出现；他商户站点 quote 不出现 | R1 正负对照 + Decision Lock D3 |
| 只修后端列表但仍用 role 字符串判定，复合角色员工+技师继续被拒 | 站点员工 `site_members.role=site_member`、`roles=[site_member,repair_technician]` 提交报价 | 代码读 `m.Role` 而非 `EffectiveRoles`，`/site-members/me` 角色并集与站点角色列表都未按集合判 | 现有报价测试只用单一 `repair_technician` 行 | `RepairRequestDetail` 的 `sites.some(role===...)` 同样忽略 `roles` | 后端 `SubmitQuote` 用有效角色；前端按站点 `roles` 计算 `isRequestSiteTech` | R1：复合角色 `MULTI_ROLE_TECH_QUOTE_STATUS=200`；R2 商户级/复合正例 + site_member 负例 | 统一复用 `hasSiteRole` / `EffectiveRoles`，计划 Decision Lock D2 |
| 修完实现但核心文档仍写旧站点口径，后续按文档回退 | 维护者按 `ui.md`/`api.md` 开发新维修页面或评审 | §2.9/§7.12/§7.13 未覆盖 #3257/#3258 商户级技师模型 | 文档无代码检查，只靠人工 | `docs/ops/technician-identity.md` 非核心文档已写新模型 | 先 `## Core Update` 修订两份核心文档再改代码；R5 静态断言 | R5：`DOC_UI_3613=1`（含「覆盖该站点的商户级技师」「默认展示「维修服务」Tab」）与 `DOC_API_3613=1`（含 `sites.tenant_id = tid`、商户级技师口径）；缺失即 0 | Core Update 表 + R5 合同行 + Files 清单 |
| 复合角色站点技师在 `repairing` 工单看到「重新报价」UI，但提交被拒 403 | 站点员工 `site_members.role=site_member`、`roles=[site_member,repair_technician]` 对本网点 `repairing` 工单 `POST /api/repair-requests/:id/requote` | `Requote` 站点技师判定只读主 `Role`；报价归属查询只按 `role=repair_technician`；`merchantTechnicianCoversSite` 只兜底商户级技师 | 既有 `TestRequote_SiteTechnicianOnly` 只测单角色站点技师；#3258 只测商户级技师 | `SubmitQuote` 已有同类修复；前端 `isRequestSiteTech` 已放行复合角色 | `Requote` 改用 `hasSiteRole(... services.RoleRepairTechnician)`；归属按有效角色集合查找，找不到回退 `requoteSiteID` | R1：复合角色 `MULTI_ROLE_TECH_REQUOTE_STATUS=200` 且归属工单站点；站点技师/商户级技师 200 不回归；非本站点/`site_member`/他商户拒绝 | 复用 `hasSiteRole`/`EffectiveRoles` 单点 + R1 正负回归 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端：商户级技师 v3 工单列表/报价可见 + 复合角色提交/重新报价 + 新维修服务回归 + 跨商户负例 | `backend/handlers/repair_request.go`、`backend/handlers/quote.go`、`backend/handlers/repair_request_merchant_tech_3613_test.go` | `GET /api/repair-requests`、`GET /api/repair-requests/:id/quotes`、`POST /api/repair-requests/:id/quotes`、`POST /api/repair-requests/:id/requote`、`GET /api/repair-services`、`POST /api/repair-services/:id/quote` | 商户级技师 JWT：role=STAFF、fn_roles=[repair_technician]、oid==tid==商户根，无 site_members；对照 site_member / 复合角色 / 他商户；S1/S2 repairing 工单 | backend（Go 测试库，httptest） | 列表含商户两网点 legacy 工单、排除他商户 tenant 与挂本商户 tenant 的他商户站点；商户级提交 200 且 quote site=工单站点；报价列表含本商户站点、排除他商户站点；复合角色提交 200；复合角色 requote 200 且归属工单站点；站点技师/商户级技师 requote 200 不回归；非本站点/普通 site_member/他商户 requote 拒绝；站点员工隔离/无站点空集保持；新服务 `scope=mine` 命中且报价 200 | `bash scripts/verify-3613.sh r1` → `docs/evidence/3613/R1-backend-legacy-list-quotes.txt` |
| R2 前端：商户级技师/复合角色技师在维修工单详情可见报价与记录表单（render+fireEvent），非授权角色负例 | `frontend-mobile/src/utils/role.js`、`frontend-mobile/src/pages/RepairRequestDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx` | `render(` H5 `/repair-request?request_id=rq-1`；`fireEvent.click` 添加报价 | pending_assessment 工单；商户级技师 token + `/site-members/me` sites=[]；对照 site_member / 非商户根 fn / 顾客 | mobile H5（jsdom 渲染，共享 JSX 覆盖 weapp） | 商户级技师见「添加报价」→点击出现「提交报价」、「Q3613」报价单、「添加记录」；site_member 无「添加报价」但有「添加记录」；非商户根 fn 与顾客无「添加报价」 | `bash scripts/verify-3613.sh r2` → `docs/evidence/3613/R2-repair-request-quote-ui.txt` |
| R3 前端：纯技师进入 `/my-repairs`（无 tab 参数）默认落维修服务工作台，可见待报价并展开报价表单（render+fireEvent）；员工/显式 legacy 负例 | `frontend-mobile/src/utils/role.js`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx` | `render(` H5 `/my-repairs`；`fireEvent.click` 填写报价 | 纯技师 roles=[repair_technician] sites=[]；`/repair-services?scope=mine...` 返回 pending_quote `RS3613`；对照 site_member 默认、`?tab=legacy` | mobile H5（jsdom 渲染，共享 JSX 覆盖 weapp） | 技师无需切换 Tab 即见「维修师工作台」「待报价」「RS3613」；点击「填写报价」展开「修理费（元）/提交报价」；site_member 默认「维修工单管理」无工作台；`?tab=legacy` 保留维修工单视图 | `bash scripts/verify-3613.sh r3` → `docs/evidence/3613/R3-my-repairs-tech-workbench.txt` |
| R4 回归：Go 构建 + 变更前端 ESLint + 定向 vitest render 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `scripts/verify-3613.sh`、`backend/handlers/repair_request.go`、`backend/handlers/quote.go`、`frontend-mobile/src/utils/role.js`、`frontend-mobile/src/pages/RepairRequestDetail.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx` | `bash scripts/verify-3613.sh r4`（重命令经 heavy-run host 锁） | fix commit 后干净工作树；Node 22；测试库可用 | backend 编译 + mobile H5/weapp 构建与渲染回归 | `cd backend && go build ./...` exit 0；ESLint 3 个变更源文件 exit 0 且 no-undef=0；定向 vitest（新测试全文件 + `h5-scroll-family-3376` + `scroll-pagination-3372` + `scroll-prefix-3372`）exit 0；build:h5 / build:weapp exit 0；dist-weapp wxml 原生 HTML 命中 0 | `bash scripts/verify-3613.sh r4` → `docs/evidence/3613/R4-regression-build.txt` |
| R5 核心文档同步（ui.md §2.9 与 api.md §7.12/§7.13 静态断言） | `docs/spec/ui/ui.md`、`docs/spec/api/api.md` | `bash scripts/verify-3613.sh r5`（`grep -F` 计数） | fix commit 后工作树 | docs（Markdown 静态断言） | ui.md 含「覆盖该站点的商户级技师」「默认展示「维修服务」Tab」；api.md 含「sites.tenant_id = tid」「商户级技师」；缺任一文档 token 归零 | `bash scripts/verify-3613.sh r5` → `docs/evidence/3613/R5-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向 handler 测试（真实测试库 + httptest） |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `@testing-library/react`，含可证伪负例 |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `@testing-library/react`，含可证伪负例 |
| R4 | render+command | 定向 vitest 渲染回归 + ESLint + Go build + H5/weapp 构建 + wxml 探针 |
| R5 | static | 两份核心文档关键口径静态 grep 断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 测试库：商户 A（tid=oid=A）、网点 S1/S2（tenant_id=A）、他商户 FS（tenant_id=F）、FS 与 tenant=A 的脏请求、他商户请求、商户级技师（role=STAFF + fn_roles=[repair_technician] + oid==tid=A + 无 site_members）、他商户商户级技师、site_member、复合角色站点技师、单角色站点技师、顾客；S1/S2 repairing 工单；service fixture（technician_profile+merchant） | `bash scripts/verify-3613.sh r1`（`cd backend && go test ./handlers -run '^TestMerchantTechLegacyRepairVisibility3613$' -count=1 -v`） | `docs/evidence/3613/R1-backend-legacy-list-quotes.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_GO_TEST_EXIT=0` `TECH_LIST_HAS_MERCHANT_SITE1=1` `TECH_LIST_HAS_MERCHANT_SITE2=1` `TECH_LIST_EXCLUDES_FOREIGN_SITE=1` `TECH_LIST_EXCLUDES_FOREIGN_TENANT=1` `SITE_STAFF_LIST_UNCHANGED=1` `NO_SITE_STAFF_LIST_EMPTY=1` `TECH_QUOTE_SUBMIT_STATUS=200` `TECH_QUOTE_ATTRIBUTED_REQUEST_SITE=1` `TECH_QUOTES_LIST_HAS_OWN=1` `TECH_QUOTES_LIST_EXCLUDES_FOREIGN_SITE=1` `SITE_TECH_QUOTES_ISOLATED=1` `MULTI_ROLE_TECH_QUOTE_STATUS=200` `MULTI_ROLE_TECH_REQUOTE_STATUS=200` `MULTI_ROLE_REQUOTE_ATTRIBUTED_REQUEST_SITE=1` `SITE_TECH_REQUOTE_REGRESSION_STATUS=200` `MERCHANT_TECH_REQUOTE_STATUS=200` `NON_SITE_TECH_REQUOTE_STATUS=403` `SITE_MEMBER_REQUOTE_STATUS=403` `FOREIGN_TECH_REQUOTE_DENIED=1` `SERVICE_MINE_LIST_HAS_PENDING=1` `SERVICE_QUOTE_STATUS=200` | 任一跨商户/跨站点隔离 token 归零（`TECH_LIST_EXCLUDES_FOREIGN_*=0`、`TECH_QUOTES_LIST_EXCLUDES_FOREIGN_SITE=0`、`SITE_TECH_QUOTES_ISOLATED=0`、`NO_SITE_STAFF_LIST_EMPTY=0`）；复合角色提交/重新报价被拒 `MULTI_ROLE_TECH_QUOTE_STATUS!=200` / `MULTI_ROLE_TECH_REQUOTE_STATUS!=200`；归属错误 `MULTI_ROLE_REQUOTE_ATTRIBUTED_REQUEST_SITE=0`；既有站点技师/商户级技师 requote 回归失败 `SITE_TECH_REQUOTE_REGRESSION_STATUS!=200` / `MERCHANT_TECH_REQUOTE_STATUS!=200`；非本站点/site_member/他商户 requote 未被拒 `NON_SITE_TECH_REQUOTE_STATUS!=403` / `SITE_MEMBER_REQUOTE_STATUS!=403` / `FOREIGN_TECH_REQUOTE_DENIED=0`；service 新链路不可见 `SERVICE_MINE_LIST_HAS_PENDING=0` 或报价失败 `SERVICE_QUOTE_STATUS!=200`；`R1_GO_TEST_EXIT!=0` 即 FAIL |
| R2 | H5 env；token=商户级技师（`role=STAFF, fn_roles:[repair_technician], oid=tid=merchant-a`）；`/site-members/me`→{roles:[repair_technician],sites:[]}；`/repair-requests/rq-1` pending_assessment（site_id=site-1, tenant_id=merchant-a），`/records` 空，`/quotes` 含 Q3613；负例 token：site_member / 非商户根 fn / 顾客 | `bash scripts/verify-3613.sh r2`（`cd frontend-mobile && vitest run --config vitest.config.js scripts/page-smoke/repair-merchant-tech-3613.test.jsx -t RQ3613`） | `docs/evidence/3613/R2-repair-request-quote-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_VITEST_EXIT=0` `RQ_MERCHANT_TECH_ADD_QUOTE=1` `RQ_MERCHANT_TECH_FORM_OPENS=1` `RQ_MERCHANT_TECH_QUOTE_LIST=1` `RQ_MERCHANT_TECH_RECORD_FORM=1` `RQ_SITE_MEMBER_NO_QUOTE=1` `RQ_NON_MERCHANT_FN_NO_QUOTE=1` `RQ_CUSTOMER_NO_QUOTE=1` | 商户级技师无「添加报价」→ `RQ_MERCHANT_TECH_ADD_QUOTE=0`；点击后无「提交报价」→ `RQ_MERCHANT_TECH_FORM_OPENS=0`；Q3613 不见→ `RQ_MERCHANT_TECH_QUOTE_LIST=0`/无「添加记录」→ `RQ_MERCHANT_TECH_RECORD_FORM=0`；任一非授权角色出现「添加报价」→ `RQ_SITE_MEMBER_NO_QUOTE=0` 等；`R2_VITEST_EXIT!=0` 即 FAIL |
| R3 | H5 env；token=纯技师（`role=STAFF, fn_roles:[repair_technician], oid=tid=merchant-a`）；`/site-members/me`→{roles:[repair_technician],sites:[]}；`/repair-services?scope=mine...` 返回 pending_quote `RS3613`；`/repair/mine`、`/repair/pending`、`/repair-requests` 空；负例 site_member token + `?tab=legacy` | `bash scripts/verify-3613.sh r3`（`cd frontend-mobile && vitest run --config vitest.config.js scripts/page-smoke/repair-merchant-tech-3613.test.jsx -t MYREPAIRS3613`） | `docs/evidence/3613/R3-my-repairs-tech-workbench.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_VITEST_EXIT=0` `MYREPAIRS_TECH_DEFAULT_SERVICE=1` `MYREPAIRS_TECH_PENDING_CARD=1` `MYREPAIRS_TECH_QUOTE_FORM_OPENS=1` `MYREPAIRS_STAFF_DEFAULT_LEGACY=1` `MYREPAIRS_EXPLICIT_TAB_RESPECTED=1` | 技师无 tab 仍落维修工单→ `MYREPAIRS_TECH_DEFAULT_SERVICE=0`；无 RS3613 卡片→ `MYREPAIRS_TECH_PENDING_CARD=0`；点填写报价无表单→ `MYREPAIRS_TECH_QUOTE_FORM_OPENS=0`；site_member 默认变 service 或显式 `?tab=legacy` 被覆盖→对应 token 0；`R3_VITEST_EXIT!=0` 即 FAIL |
| R4 | fix commit 后干净工作树；Node 22；contract fixtures 与 page-smoke mock；heavy-run host 锁 | `bash scripts/verify-3613.sh r4` | `docs/evidence/3613/R4-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | Go build 失败 / ESLint 失败或 no-undef>0 / 任一 vitest 回归失败 / H5 或 weapp 构建失败 / wxml 命中原生 HTML 标签 → 对应 token 非 0 即 FAIL |
| R5 | 仓库内 `docs/spec/ui/ui.md` 与 `docs/spec/api/api.md` 真身文档 | `bash scripts/verify-3613.sh r5`（`grep -F` 计数，无网络无 DB） | `docs/evidence/3613/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_3613=1` `DOC_API_3613=1` | ui.md 缺「覆盖该站点的商户级技师」或「默认展示「维修服务」Tab」→ `DOC_UI_3613=0`；api.md 缺 `sites.tenant_id = tid` 或「商户级技师」→ `DOC_API_3613=0` 即 FAIL |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3613`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{R1_GO_TEST_EXIT, TECH_LIST_HAS_MERCHANT_SITE1, TECH_LIST_HAS_MERCHANT_SITE2, TECH_LIST_EXCLUDES_FOREIGN_SITE, TECH_LIST_EXCLUDES_FOREIGN_TENANT, SITE_STAFF_LIST_UNCHANGED, NO_SITE_STAFF_LIST_EMPTY, TECH_QUOTE_SUBMIT_STATUS, TECH_QUOTE_ATTRIBUTED_REQUEST_SITE, TECH_QUOTES_LIST_HAS_OWN, TECH_QUOTES_LIST_EXCLUDES_FOREIGN_SITE, SITE_TECH_QUOTES_ISOLATED, MULTI_ROLE_TECH_QUOTE_STATUS, MULTI_ROLE_TECH_REQUOTE_STATUS, MULTI_ROLE_REQUOTE_ATTRIBUTED_REQUEST_SITE, SITE_TECH_REQUOTE_REGRESSION_STATUS, MERCHANT_TECH_REQUOTE_STATUS, NON_SITE_TECH_REQUOTE_STATUS, SITE_MEMBER_REQUOTE_STATUS, FOREIGN_TECH_REQUOTE_DENIED, SERVICE_MINE_LIST_HAS_PENDING, SERVICE_QUOTE_STATUS}`；R2 `{R2_VITEST_EXIT, RQ_MERCHANT_TECH_ADD_QUOTE, RQ_MERCHANT_TECH_FORM_OPENS, RQ_MERCHANT_TECH_QUOTE_LIST, RQ_MERCHANT_TECH_RECORD_FORM, RQ_SITE_MEMBER_NO_QUOTE, RQ_NON_MERCHANT_FN_NO_QUOTE, RQ_CUSTOMER_NO_QUOTE}`；R3 `{R3_VITEST_EXIT, MYREPAIRS_TECH_DEFAULT_SERVICE, MYREPAIRS_TECH_PENDING_CARD, MYREPAIRS_TECH_QUOTE_FORM_OPENS, MYREPAIRS_STAFF_DEFAULT_LEGACY, MYREPAIRS_EXPLICIT_TAB_RESPECTED}`；R4 `{BACKEND_BUILD_EXIT, MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R5 `{DOC_UI_3613, DOC_API_3613}`。
- language：用户文案逐字断言（「添加报价」「提交报价」「添加记录」「维修师工作台」「待报价」「维修工单管理」「填写报价」「修理费（元）」）；页面标签中文。
- derived values：布尔标志为 1；`*_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R2 商户级技师先断言「添加报价」可见再 `fireEvent` 展开；R3 先断言默认 service 工作台/待报价卡再 `fireEvent` 展开；负例分别断言 site_member/非商户根/顾客无报价表单、site_member 与 `?tab=legacy` 的 Tab/标题口径。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3613.sh r1` | `docs/evidence/3613/R1-backend-legacy-list-quotes.txt` | `R1_GO_TEST_EXIT=0` `TECH_LIST_HAS_MERCHANT_SITE1=1` `TECH_LIST_HAS_MERCHANT_SITE2=1` `TECH_LIST_EXCLUDES_FOREIGN_SITE=1` `TECH_LIST_EXCLUDES_FOREIGN_TENANT=1` `SITE_STAFF_LIST_UNCHANGED=1` `NO_SITE_STAFF_LIST_EMPTY=1` `TECH_QUOTE_SUBMIT_STATUS=200` `TECH_QUOTE_ATTRIBUTED_REQUEST_SITE=1` `TECH_QUOTES_LIST_HAS_OWN=1` `TECH_QUOTES_LIST_EXCLUDES_FOREIGN_SITE=1` `SITE_TECH_QUOTES_ISOLATED=1` `MULTI_ROLE_TECH_QUOTE_STATUS=200` `MULTI_ROLE_TECH_REQUOTE_STATUS=200` `MULTI_ROLE_REQUOTE_ATTRIBUTED_REQUEST_SITE=1` `SITE_TECH_REQUOTE_REGRESSION_STATUS=200` `MERCHANT_TECH_REQUOTE_STATUS=200` `NON_SITE_TECH_REQUOTE_STATUS=403` `SITE_MEMBER_REQUOTE_STATUS=403` `FOREIGN_TECH_REQUOTE_DENIED=1` `SERVICE_MINE_LIST_HAS_PENDING=1` `SERVICE_QUOTE_STATUS=200` | 同左，末行 `RESULT: PASS` | 任一跨商户/跨站点隔离 token 归零（`TECH_LIST_EXCLUDES_FOREIGN_*=0`、`TECH_QUOTES_LIST_EXCLUDES_FOREIGN_SITE=0`、`SITE_TECH_QUOTES_ISOLATED=0`、`NO_SITE_STAFF_LIST_EMPTY=0`）；复合角色提交/重新报价被拒 `MULTI_ROLE_TECH_QUOTE_STATUS!=200` / `MULTI_ROLE_TECH_REQUOTE_STATUS!=200`；归属错误 `MULTI_ROLE_REQUOTE_ATTRIBUTED_REQUEST_SITE=0`；既有站点技师/商户级技师 requote 回归失败 `SITE_TECH_REQUOTE_REGRESSION_STATUS!=200` / `MERCHANT_TECH_REQUOTE_STATUS!=200`；非本站点/site_member/他商户 requote 未被拒 `NON_SITE_TECH_REQUOTE_STATUS!=403` / `SITE_MEMBER_REQUOTE_STATUS!=403` / `FOREIGN_TECH_REQUOTE_DENIED=0`；service 新链路遗漏 `SERVICE_MINE_LIST_HAS_PENDING=0` 或报价失败 `SERVICE_QUOTE_STATUS!=200`；`R1_GO_TEST_EXIT!=0` 即 FAIL | dev |
| R2 | `bash scripts/verify-3613.sh r2` | `docs/evidence/3613/R2-repair-request-quote-ui.txt` | `R2_VITEST_EXIT=0` `RQ_MERCHANT_TECH_ADD_QUOTE=1` `RQ_MERCHANT_TECH_FORM_OPENS=1` `RQ_MERCHANT_TECH_QUOTE_LIST=1` `RQ_MERCHANT_TECH_RECORD_FORM=1` `RQ_SITE_MEMBER_NO_QUOTE=1` `RQ_NON_MERCHANT_FN_NO_QUOTE=1` `RQ_CUSTOMER_NO_QUOTE=1` | 同左，末行 `RESULT: PASS` | 商户级技师无「添加报价」`RQ_MERCHANT_TECH_ADD_QUOTE=0`；点击无提交表单 `RQ_MERCHANT_TECH_FORM_OPENS=0`；Q3613 报价消息/添加记录缺失 `RQ_MERCHANT_TECH_*=0`；site_member/非商户根 fn/顾客出现添加报价 `RQ_*_NO_QUOTE=0`；`R2_VITEST_EXIT!=0` 即 FAIL | dev |
| R3 | `bash scripts/verify-3613.sh r3` | `docs/evidence/3613/R3-my-repairs-tech-workbench.txt` | `R3_VITEST_EXIT=0` `MYREPAIRS_TECH_DEFAULT_SERVICE=1` `MYREPAIRS_TECH_PENDING_CARD=1` `MYREPAIRS_TECH_QUOTE_FORM_OPENS=1` `MYREPAIRS_STAFF_DEFAULT_LEGACY=1` `MYREPAIRS_EXPLICIT_TAB_RESPECTED=1` | 同左，末行 `RESULT: PASS` | 技师无 tab 仍落 legacy `MYREPAIRS_TECH_DEFAULT_SERVICE=0`；无 RS3613 卡片 `MYREPAIRS_TECH_PENDING_CARD=0`；点填写报价无表单 `MYREPAIRS_TECH_QUOTE_FORM_OPENS=0`；site_member 默认被改或 `?tab=legacy` 失效 `MYREPAIRS_*=0`；`R3_VITEST_EXIT!=0` 即 FAIL | dev |
| R4 | `bash scripts/verify-3613.sh r4` | `docs/evidence/3613/R4-regression-build.txt` | `BACKEND_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左，末行 `RESULT: PASS` | Go build 失败 `BACKEND_BUILD_EXIT!=0`；ESLint 失败或 no-undef>0 `MOBILE_ESLINT_*=0`；任一 vitest 回归失败 `MOBILE_VITEST_EXIT!=0`；H5/weapp 构建失败 `MOBILE_*_BUILD_EXIT!=0`；wxml 含原生 HTML `WEAPP_RAW_HTML_COUNT>0` 即 FAIL | dev |
| R5 | `bash scripts/verify-3613.sh r5` | `docs/evidence/3613/R5-docs.txt` | `DOC_UI_3613=1` `DOC_API_3613=1` | 同左，末行 `RESULT: PASS` | ui.md 缺「覆盖该站点的商户级技师」或「默认展示「维修服务」Tab」`DOC_UI_3613=0`；api.md 缺 `sites.tenant_id = tid` 或「商户级技师」`DOC_API_3613=0` 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3613/R1-backend-legacy-list-quotes.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3613/R2-repair-request-quote-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3613/R3-my-repairs-tech-workbench.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3613/R4-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3613/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 唯一技师谓词 = `backend/services/technician_scope.go::IsMerchantLevelTechnician`（fn 含 repair_technician 且 oid==tid）；后端商户站点范围 = `sites.tenant_id == JWT tid`（与 `merchantTechnicianCoversSite` 同口径）；② 旧 v3 可见性权威 = `backend/handlers/repair_request.go:30-67`、`backend/handlers/quote.go:19-152`、`backend/handlers/repair_request.go:1085-1140, 1331-1344`；有效角色权威 = `backend/models/models.go::SiteMember.EffectiveRoles` + `backend/handlers/repair.go::hasSiteRole`；③ 前端角色谓词权威 = `frontend-mobile/src/utils/role.js`；④ 文档权威 = `docs/spec/ui/ui.md` §2.9、`docs/spec/api/api.md` §7.12/§7.13；⑤ 新维修服务链路权威 = `backend/handlers/repair_service.go`（`isRepairStaffRole` / `repairServiceTenantScope` / `ListTasks` / `Quote`）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'isMerchantLevelTechnician\|merchantSiteIDsForTechnician' origin/develop -- backend frontend-mobile`（应在修前为 0/仅既有后端谓词，确认无人先落地）；`git log -1 -- backend/handlers/repair_request.go backend/handlers/quote.go frontend-mobile/src/pages/RepairRequestDetail.jsx frontend-mobile/src/pages/MyRepairs.jsx docs/spec/ui/ui.md docs/spec/api/api.md`；若他人已改同区域，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点核对（Endpoint Table Rule）**：`bash scripts/api-endpoint-check.sh --extract` 取自 `backend/main.go`；本计划涉及端点均已在注册表：

| 端点（完整 `METHOD /api/path`） | 注册位置 | 用途 |
|---|---|---|
| `GET /api/repair-requests` | `backend/main.go`（userOptionalAuth） | 旧 v3 维修工单列表（R1） |
| `GET /api/repair-requests/:id` | `backend/main.go`（userOptionalAuth） | 旧 v3 维修工单详情（R1/R2 前置鉴权） |
| `GET /api/repair-requests/:id/records` | `backend/main.go`（userOptionalAuth） | 旧 v3 过程记录列表（R2/R1） |
| `POST /api/repair-requests/:id/records` | `backend/main.go`（userOptionalAuth） | 旧 v3 过程记录写入（R2 可见表单） |
| `GET /api/repair-requests/:id/quotes` | `backend/main.go`（userOptionalAuth） | 旧 v3 报价列表（R1/R2） |
| `POST /api/repair-requests/:id/quotes` | `backend/main.go`（authRequired） | 旧 v3 提交报价（R1） |
| `POST /api/repair-requests/:id/requote` | `backend/main.go`（userOptionalAuth） | 旧 v3 重新报价（R1） |
| `GET /api/repair-services` | `backend/main.go`（authRequired） | 新维修服务任务列表 `scope=mine`（R1 回归/R3） |
| `POST /api/repair-services/:id/quote` | `backend/main.go`（authRequired） | 新维修服务报价（R1 回归） |
| `GET /api/site-members/me` | `backend/main.go`（userOptionalAuth） | 移动端角色/站点集合（R2/R3） |

- **差异核对与损坏输入拒绝**：商户级技师必须有 `oid==tid` 且非空、fn_roles 含 `repair_technician`；否则 `IsMerchantLevelTechnician` 必须返回 false（不得按关系角色或 role 字符串兜底）。商户站点查询以 `tenant_id = JWT tid` 为唯一条件，查询失败 fail-closed 500；不得把空 tenant 当作全量。`SubmitQuote` 有效角色集合为空或非技师 → 403，不回退跨站。旧站点成员/顾客行为保持。
- **工具预检（light 边界）**：本轮只用 `gh` / `git` / `grep` / `sed` / `ls` / `awk` / `cat` 与只读代码阅读；未运行 `go` / `npm` / `make` / 全量 pre-ready，未创建 worktree。运行期证据由 `/work` 在 heavy 结点执行，重命令经 `scripts/heavy-run.sh --scope host` 单条持锁。`WARN:CHECK_UNKNOWN_TAG scope:mobile` / `code:frontend` 为未识别宽泛标签（D6）；未选模块不打开，`SKIP:CHECK_NOT_SELECTED` 内联最小步骤处理。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|------|------|--------|----------|------------|
| D1 修复范围 | 旧 v3 工单列表/报价列表 + SubmitQuote 复合角色 + Requote 复合角色门控与报价归属 + 移动端详情报价门控 + MyRepairs 纯技师默认 Tab；新维修服务后端不改（仅 R1 回归锁定） | architect | 本计划 accept | 漏修任一链路 → 对应 R 行红 |
| D2 技师判定权威 | 后端 `services.IsMerchantLevelTechnician` 单点 + `merchantTechnicianCoversSite`；站点角色统一用 `SiteMember.EffectiveRoles` / `hasSiteRole`（`Roles` 优先）；前端 `role.js::isMerchantLevelTechnician` 仅镜像供显示门控，后端始终鉴权 | architect | 本计划 accept | 任一处自写 `"repair_technician"` 主角色比较或按关系角色判定 → R1/R2 红/审计 REJECT |
| D3 商户站点范围 | `sites.tenant_id == JWT tid`；列表集合 = 原有成员站点 ∪ 商户站点，按 `site_id IN`；查询失败 500 fail-closed；不按 tid 直接全量 | architect | 本计划 accept | 放宽为租户全量 → R1 `TECH_LIST_EXCLUDES_FOREIGN_*` 判红/安全缺陷 |
| D4 MyRepairs 默认 Tab | 仅纯技师且无显式 `tab` 参数时默认 `service`；site 员工默认 `legacy`；显式 `?tab=legacy` 与用户点选后不覆盖 | architect | 本计划 accept | 员工/顾客默认被改或显式 tab 失效 → R3 负例红 |
| D5 核心文档与语义权威 | `docs/spec/ui/ui.md` + `docs/spec/api/api.md` 按 `## Core Update` 修订；目标口径权威 = `target_semantics`（#3257/#3258 商户级技师模型），历史站点技师仅兼容 | architect | 本计划 accept | 未改文档或按旧站点口径放宽 → R5 红 / 审计 REJECT |
| D6 selector 未知标签 | `scope:mobile`、`code:frontend` 非任务特征标签，登记不阻塞；未选中模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED` | architect | 本计划 accept | 擅自读取未选模块 → 违反 checks index 规则 |
| D7 数据/模型/迁移 | 零 DDL、零 migration、零模型字段变更；不改 `repair_requests`/`repair_quotes` schema | architect | 已核对 Files 不含模型/迁移文件 | 触碰迁移 → `db-migration-check` 转强制并重写计划 |
| D8 测试夹具契约 | 新 Go 测试只用 `testfixtures.SetupTestDB(t)` / `testutil`，清理 `t.Cleanup`；禁止自建连接/局部 DDL/清表；前端测试用 page-smoke vitest/jsdom 现成 harness | architect | 本计划 accept | 违反 `check-test-fixtures.sh` 或打开隔离库 → 审计 REJECT |
| D9 验证边界 | 单 Issue 行级命令仅定向 `-run`/vitest 文件，不跑全量 `go test ./...` / `npm run smoke`；全量回归由 P5/批次 gate 承担 | architect | 本计划 accept | 合同命令跑全量 → P20 `E_LOCAL_FULL_SUITE` |

## Out of Scope

- 新维修服务（`type=service`）后端创建/报价/支付/结算逻辑不在本单修改（现有代码在 #3257/#3258 后已支持商户级技师；R1 仅加回归断言）。
- 旧 v3 维修工单创建端点（已随 #2055 删除，当前路由表无注册）不恢复。
- 中转网点处理、退发物流、验收面板（`ListAcceptanceRepairs`）与其他员工权限改动不在本单范围；PC 后台列表/详情与 `docs/ops/technician-identity.md` 不改。
- 不新增 i18n 文案/新英文 message/新 API 字段/新状态枚举；不改 `isStaffRole` 语义与 BottomNav 结构。
- 不修改既有 `#3372`/`#3376` 测试语义；不重写历史证据 runner（`verify-1881.sh`/`verify-2849.sh`/`verify-3258.sh` 等）。
- Bug 2（`frontend-mobile/src/pages/RepairWorkflow.jsx:158` 只读主 `role`）不在本单 Frozen Files，已按 Round 1 Audit 允许路径另立 Follow-up #3626（`Parent: #3613`，`status:todo`）；本单不改该文件。
- 性能优化（列表 N+1、缓存）与预生产存量数据纠偏（归 Ops，按 `docs/ops/technician-identity.md` §存量纠偏 执行）不在本单。

### Workload

- Size: L
- Basis: Rev 2 沿用原有 5 个实现/文档文件（backend 2 + frontend 3）+ 2 份核心文档 + 2 个测试文件 + 1 个证据 runner + 5 条证据行，并在既有 `Requote` 路径增补有效角色门控与回归断言；无新增文件/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/repair_request.go`
- `backend/handlers/quote.go`
- `backend/handlers/repair_request_merchant_tech_3613_test.go`
- `frontend-mobile/src/utils/role.js`
- `frontend-mobile/src/pages/RepairRequestDetail.jsx`
- `frontend-mobile/src/pages/MyRepairs.jsx`
- `frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx`
- `scripts/verify-3613.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`

证据产物：

- `docs/evidence/3613/plan.md`
- `docs/evidence/3613/R1-backend-legacy-list-quotes.txt`
- `docs/evidence/3613/R2-repair-request-quote-ui.txt`
- `docs/evidence/3613/R3-my-repairs-tech-workbench.txt`
- `docs/evidence/3613/R4-regression-build.txt`
- `docs/evidence/3613/R5-docs.txt`
- `docs/evidence/3613/evidence.json`
- `docs/evidence/3613/pre-ready-3613.json`

*Model: deepseek/deepseek-flash*


