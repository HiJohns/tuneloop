## 一、基础规范

### 1.1 统一前缀
所有 API 端点前缀: `/api`

### 1.2 认证方式
- Header: `Authorization: Bearer <JWT_TOKEN>`
- JWT 由 Lin-IAM 统一颁发
- Token 校验中间件: `IAMInterceptor`

### 1.3 统一响应格式

**成功响应:**
```json
{
  "code": 20000,
  "data": {},
  "message": "success"
}
```

**业务成功码（#2841）**：`code` 的成功值不是一个，而是一个**集合**——查询/更新类端点返回 `20000`（HTTP 200），**创建**类端点返回 `20100`（HTTP 201，全仓 13 个创建端点一致，如 `POST /api/merchants`）。传输层（`frontend-pc/src/services/api.js`）对 2xx **原样返回** body，**不**把 `20100` 归一成 `20000`。因此：

- 客户端成功判定必须兼容 `20000` 与 `20100`；
- PC 侧唯一谓词为 `isBusinessSuccess(resp)`（`frontend-pc/src/utils/responseCodes.js`，`SUCCESS_CODES = [20000, 20100]`），**禁止**页面内联 `code !== 20000`（会把成功创建判成失败，见 #2841 现场：商户创建页弹「操作失败」并 return）；
- 既有 20+ 处内联 `code === 20000 || code === 20100` 调用点行为与该谓词等价，按 #2841 D2 不在该单机械迁移；新增/修改调用点必须使用该谓词。

**错误响应:**
```json
{
  "code": 40001,
  "message": "错误描述信息"
}
```

> **用户可见文案（#1675 / #2480 / #2504 / #2560）**：后端 `message` 为机器可读标识（英文为主，**不得原样展示给用户**），前端统一由 `resolveErrorMessage` 解析（`frontend-mobile/src/services/errorMessages.js` / `frontend-pc/src/services/errorMessages.js`，层序 owner 为 `errorMessageResolution.mjs`）翻译为用户友好中文。五层回退：L1 `message_map` 精确匹配（高频错误，如 `order not found` → 「未找到订单」）→ L2 `human_message` 可读中文透传（含 CJK **且非内部诊断形态**才透传，优先于 code 家族；#2480/#2560）→ L3 `code_map` code 家族映射（如 40400 → 「未找到相关数据」、40303 → 「暂无权限访问该页面」）→ L4 `raw_message`（**已不可达**：含 CJK 的文案在 L2 已返回，本层仅保留层名以兼容历史断言/日志；#2504 D8）→ L5 调用点业务 fallback（ASCII 机器串不外溢）。完整错误码分类见 [`docs/archive/reports/backend_api_error_codes_report.md`](../../archive/reports/backend_api_error_codes_report.md)。新增后端错误消息时，如属用户可见高频错误，请同步补充 `ERROR_MESSAGE_MAP`；新增错误码请同时补 `ERROR_CODE_MAP`（PC + mobile，文案逐字一致）。

> **5xx 文案口径（#2560）**：`code >= 50000` 的 `message` 按**形态**（不是状态族）判定，双端同口径（`isInternalDiagnosticMessage`，PC 与 mobile 逐字一致）：
> 1. **固定用户文案**（面向用户、可操作，如「切换网点失败且 IAM 回滚失败，请联系管理员人工核对 IAM 组织关系」「SMTP 配置校验失败，请检查端口与凭据后重试」）→ **原样透传**（L2 `human_message`，PC/mobile 一致）；
> 2. **内部诊断形态**（`pq:` / `sqlstate` / `rpc error` / `grpc:` / `dial tcp` / `connection refused` / `connection reset` / `no such host` / `i/o timeout` / `context deadline exceeded` / `context canceled` / `unexpected eof` / `invalid memory address` / `nil pointer` / `panic:` / `runtime error` / `unsupported protocol scheme` / `x509:` / `cannot unmarshal` / `record not found`，以及「中文前缀 + 冒号 + ASCII 尾串」形态）→ 一律由 `ERROR_CODE_MAP` 通用文案兜底（无映射则 L5 fallback），**绝不回显**；
> 3. **后端契约约束**：5xx 的 `message` 必须是**固定字面量文案**，**禁止**拼接 `err.Error()`（诊断只能进日志）。后端侧的静态扫描为主保证（#2497 `CJK_ERR_CONCAT=0`），前端形态判定只是二次网；新增诊断形态需同步更新双端 marker 表与 fixture。

> **请求体绑定失败（#2603）**：`c.ShouldBindJSON` 校验/解析失败时，`message` **必须**由唯一出口 `backend/bindmsg` 的 `bindmsg.Message(err)` 生成——中文点名「哪一项不能为空 / 格式不对 / 类型不正确」，或整体不可解析时给出「请求体格式不正确，请检查后重试」。**禁止**把 `err.Error()` 的 Go/JSON 原文（`invalid character '\x17' in string`、`invalid parameters: …`、`cannot unmarshal …`、`Field validation for …`）拼进 `message`：前端 L2 只透传含 CJK 的可读文案，英文技术串会被判「无具体原因」并降级为 L3/L5 通用兜底，用户因此看不到**哪个字段**错了。经 `backend/bindmsg` 统一出口的请求体绑定失败**一律** `400` + `code=40002`（**无例外**；#2769 已取消曾经的 `instrument` 状态更新分支例外）。该族已由 #2863 收口：全仓手写绑定分支归零，由 `scripts/scan-bind-code.sh` 的 `HANDWRITTEN_OK` / `VIOLATION` 指标持续保证（新增手写分支即判红）；本类分支不得新增，也不得自行发明第三种码；`40001` 仅用于**非绑定**的业务校验，`40000` 为历史码（仅存量非绑定分支，新增代码禁用，见 §14.4）；不得改为其它 code 或 HTTP 200；`40002` 属业务可纠正冲突白名单（见 `frontend-pc/src/utils/formConflict.js`），可落表单内常驻提示（#2569 口径）。字段称呼表与文案模板的唯一 owner 为 `backend/bindmsg/bindmsg.go`，新增请求体字段须同步登记称呼（称呼不得含 ASCII 字母）。

> **400 族服务校验文案（#2639）**：非绑定失败的 `400xx` 服务校验分支（`40001` / `40002` / `40003`）`message` **必须**是中文业务原因——例如「优惠码已过期」「推荐奖励比例必须在 0~1 之间」「推广类型必须是折扣、返利或租转售」「会员等级编号不正确」。**禁止**两种写法：① 英文常量（`invalid id`、`status required`、`could not determine scope from path`）；② 点名 JSON 字段的文案（`level_id 不能为负数`、`referral_ratio 必须在 0~1.0 之间`）——字段名属 API 词汇，不是用户词汇。原因同 #2603：前端 L2 只透传含 CJK 的文案，纯 ASCII 会被判「无具体原因」并降级为 L3 `code_map`（`40002` → 「信息不完整，请补充必填项」），把「优惠码已过期」「折扣未生效」这类**可纠正**的业务原因整体吞掉。需点名某项时唯一出口仍是 `backend/bindmsg`（`FieldLabel` / `Message`）；不点名字段的业务原因直接写中文，**不得**在 handler 内复制 bindmsg 模板或自建称呼表。HTTP 状态与 `code` 维持修前基线（400 + 原 `40001`/`40002`/`40003`），不得借文案收敛改码或改分支顺序。
> **403/404 业务分支文案（#2771）**：用户可见的业务错误——无权限、资源不存在、业务前置不满足——`message` **必须**是中文可行动文案（如「当前账号无权执行此操作」「优惠码不存在，请检查后重新输入」），`code` 与 HTTP 状态（`40303`/`40305`/`40400` 等）维持修前基线，**不得**借文案收敛改码。同类禁令与 400 族一致：禁止英文常量直出，禁止拼接 `err.Error()`（原始错误只进日志，#2560）。两类**豁免**：① IAM 401 鉴权族机器码（`account_inactive` / `token_revoked` / `invalid token …`）保持英文——它们由前端 `ERROR_MESSAGE_MAP` 的 L1 精确键映射为用户文案，改词会打断映射；② 技术标识允许 ASCII（文件格式 `.csv` / `.zip`、`SN`、`URL`、邮箱、纯数字），判定规则为「含 CJK」且「ASCII 段 ⊆ 豁免集」。拒绝接入新的纯 ASCII 文案由类级闸 `scripts/scan-ascii-messages.sh` + `docs/ops/ascii-message-baseline.txt`（增量冻结，存量清理见 #2778）保证；**上游原文直出的表达式形态**（`"message": <expr>.Error()`、`"message": string(...)`、以及 `"message": "<CJK 前缀>" + err.Error()` 拼接，#2942）同样纳入同一类级闸，冻结于 `docs/ops/ascii-message-expr-baseline.txt`——新增键或同键计数增加即判红（#2866），存量 49 处只冻结、清理另计。ASCII 前缀拼接（`"message": "failed: " + err.Error()`）仍只由字面量基线冻结，**不**重复计入表达式基线（#2942 D2）。
> **端点示例平价闸（#2902）**：端点响应示例与实现的平价由 `scripts/check-api-doc-messages.sh` 校验（P2 三前缀族：示例应为实现现存的 `message`；纯 ASCII 示例若已不是现存字面量即判红）。

> **同名异义字段的作用域（#2608）**：若同一 JSON 字段名在不同端点含义不同（如 `items` 在库存批量改租金中是「乐器列表」、在会员权益批量替换中是「权益项」），该端点**必须**调用 `bindmsg.MessageScoped(<端点作用域>, err)`，由作用域覆盖表给出本端点的称呼；**禁止**在 handler 内自定义称呼、复制文案，或为了单端点改写全局称呼表（全局表仍是单一 owner，作用域表同样唯一 owner 为 `backend/bindmsg/bindmsg.go`）。未登记作用域或作用域内未覆盖的字段一律回落全局表，因此 `bindmsg.Message(err)` 的既有语义（#2603 已交付的 28 处调用点与断言）保持不变。

**PC 客户端非 2xx 契约（#2563）**：本节定义**服务端**响应格式；客户端如何消费非 2xx 由 `frontend-pc/src/services/apiError.js`（唯一 owner，纯函数 `resolveHttpFailure`）决定，不得在页面内联解析：

| HTTP 状态 | 客户端形态 | 说明 |
|---|---|---|
| `2xx` | 返回解析后的 body | 标准格式 `{ code, data, message }` 原样返回 |
| `401` | 先走鉴权域（`40104`/`40105`/`40106`/`40107` + 刷新 + idle 超时） | **本域行为不变**，先于非 2xx 分支处理 |
| `404` | 返回对象 `{ code: 40400, data: null, status: 404 }` | 历史契约保持不变 |
| `409` | 返回对象 `{ code: 后端 code \|\| 40900, data, status: 409 }` | `40900` 等业务可纠正冲突由此可达 |
| 其余非 2xx（`400` / `403` / `429` / `5xx`） | **抛出 `Error`（`name=ApiError`），并在 Error 上携带 `error.code` / `error.status` / `error.data`** | 文案仍由 `resolveErrorMessage` 解析；`code` 仅在后端给出有限数字时写入 |

由此，业务可纠正冲突（`40002` / `40004` / `40005` / `40900` / `40911` / `40913` / `40914`，白名单唯一 owner 为 `frontend-pc/src/utils/formConflict.js`）无论由 `409` 还是 `400` 送达，调用方都能在 **`catch`** 分支用 `isBusinessCorrectableConflict(err)` 判定并落到表单内持久提示（`FormConflictAlert`）。`40910`（未细分 IAM 冲突）/ `40901` / `40902` **不**在名单内：它们需要「本人登录自助加入 / 既有账户选择」而非改一个输入即可重试，各有独立的 Modal/引导分支。**禁止**把某个 4xx 私自改成「返回对象」形态绕过本契约——会让没有 `else` 分支的调用点变成静默成功。

> **409 冲突文案禁令（#2729）**：409 响应体的 `message` 必须是**含 CJK 的具体原因**（如「该员工已是本商户的维修师，请选择其他人」），**禁止**回英文机器串或拼接上游 `err.Error()`。原因：PC 侧 `resolveErrorMessage` 把 ASCII 判为「无可读原因」，落 `ERROR_CODE_MAP[40900] = 数据冲突，请刷新后重试`——既遮蔽真实原因，又给出无效建议（刷新不能解决重名/重复关联）。共享 `conflictText` 同样带「必须含 CJK」守卫，ASCII-only message 一律回落调用点中文兜底（#2504 同口径）。

> **传输层网络错误（#2609）**：`request()` 的 `await fetch(...)` 自身 reject（断网、DNS 失败、跨域、代理中断）产生的是**浏览器原生 `TypeError`**（`Failed to fetch` / `NetworkError when attempting to fetch resource.` / `Load failed`），它**不经** `resolveHttpFailure`、**没有** `code`、`name !== 'ApiError'`——即上面「非 2xx 契约」的兜底也覆盖不到它。因此 PC 端用户可见文案**必须**经唯一出口 `frontend-pc/src/services/apiError.js` 的 `userFacingErrorMessage(err, fallback)`：仅 `name === 'ApiError'` 时透传已中文化的 `message`，其余（浏览器 `TypeError`、普通 `Error`、非对象抛出值）一律回落调用点中文兜底。**禁止**页面内联 `err?.message || '中文'`——断网时它把这个英文技术串直接弹给用户，与本节「ASCII 机器串不外溢」相反（存量域外写法已登记 #2612，由该 Issue 收敛）。

### 1.4 时间戳契约（#1759）
- 所有时间字段（`created_at` / `updated_at` / 各事件时间戳）为 **ISO8601 UTC**，JSON 序列化带 `Z` 后缀（如 `"2026-08-22T16:02:01Z"`）
- DB 存储为 `timestamptz`（迁移 `20260824002_timestamptz`：存量北京数值 → 正确 UTC）；业务时区 = Asia/Shanghai（Go 启动时显式 `time.Local`）
- 前端一律本地化显示（`new Date()` / dayjs 自动按设备时区解析 Z 后缀），禁止按 UTC 字符串直接展示

### 1.5 分页契约

> 定义「集合端点是否分页」的统一约定，以及分页 / 全量两种消费模式的边界。各列表端点**按此契约**实现；新增集合端点必须归类为「分页端点」或「全量端点」之一。

#### 1.5.1 命名约定

- 分页参数为 `page`（页码，默认 `1`）与 `pageSize` / `page_size`（每页数量）。
- 历史原因存在**两种拼写**：`pageSize`（驼峰）与 `page_size`（下划线）。**以各端点文档为准**；**同一端点的所有调用方必须使用该端点约定的同一拼写**，不得混用（混用会导致后端静默忽略参数、回退默认值）。
- 单页数量上限 **100**；越界值按 **clamp 到 100** 处理；`pageSize < 1` 时取该端点默认值。
  > 注：所有分页端点均已按本契约 clamp 到 100（`< 1` 取默认值、`> 100` 截断为 100）。

#### 1.5.2 分页端点（返回 `{ list, total, page, pageSize }`，`pageSize` / `page_size` 依端点）

| 端点 | 处理器 | 参数拼写 | 默认页大小 |
|---|---|---|---|
| `GET /instruments` | `GetInstruments` | `pageSize` | 20 |
| `GET /merchants` | `ListMerchants` | `pageSize` | 20 |
| `GET /admin/audit-logs` | `ListAuditLogs` | `pageSize` | 20 |
| `GET /merchant/leases` | `ListLeases` | `pageSize` | 10 |
| `GET /staff` | `ListStaff` | `page_size` | 20 |
| `GET /orders` | `GetOrders` | `page_size` | 10 |

> 分页端点必须返回 `total`（筛选后的总数），供前端渲染分页控件 / 计算 `hasMore`。

#### 1.5.3 全量端点（不参与翻页：不读取 `page` / `pageSize`，一次返回全部）

| 端点 | 处理器 |
|---|---|
| `GET /transit-orders` | `ListTransitOrders` |
| `GET /common/repair-technicians` | `PublicList` |
| `GET /user/invoices/eligible` | `ListEligible` |
| `GET /repair-requests` | `List` |
| `GET /technician-profiles` | `List` |
| `GET /system/tenants` | `GetTenants` |
| `GET /system/clients` | `GetClients` |

> 注：`total` 是否出现**不作为**分页 / 全量的判别依据——部分全量端点（如 `PublicList`、`technician_profile.List`）仍返回 `total = list 长度`；判别标准是**是否读取 `page` / `pageSize`**。

#### 1.5.4 need-all 消费指引

「需要全部记录」的场景（下拉选项、批量编辑器等）**不得**对**分页端点**传入超大 `pageSize` 来「凑全量」——应改用**全量端点**或新增专用 options 接口。分页端点只服务「翻页浏览」消费模式。

#### 1.5.5 维修师档案归属口径（#2247）

- **归属锚**：`technician_profiles.tenant_id` = **商户 org**（`merchants.org_id`）。`merchants.tenant_id` 可能是多商户共享值，不作为档案归属。
- **创建**（`POST /technician-profiles`）：目标用户必须存在、`status=active`、且属于本商户（`users.tenant_id` 或 `users.org_id` = 商户 org）；档案写入商户 org。
- **列表**（`GET /technician-profiles`）：解析操作者商户 → `tenant_id = 商户 org`；仅当 operator tenant **唯一**归属一个商户时才作为兼容值追加（共享 tenant 不追加）。无法解析商户时按操作者自身 tenant 键读取（确定性回退，不任取商户）。
- **列表过滤（#2393）**：`GET /api/technician-profiles` 支持可选 query `user_id`（UUID；非法 → `400 / 40002`）；按 `(user_id, tenant_id)` 1:1 精确匹配且不改变租户/商户范围，供成员详情按 `user_id` 读取历史档案（不做数据迁移）。
- **平台管理员创建限制**：`POST /users` 对 `site_staff` / `repair_technician` / `merchant_direct` 返回 `403 / 40310`（平台侧仅能通过创建商户产生商户负责人，#1718）。
- **历史回填**：迁移 `20261020001` 将档案 `tenant_id` 按 `users.tenant_id → merchants.org_id` 规范化（执行需授权）。

**端点门控（#3123）**：维修师档案属**商户级人员管理**，5 个档案端点统一由 `member:invite`（bit 30）门控，`site_admin` / `site_member` → `403 / 40305`；平台角色（`system_admin` / `platform_staff`）按 `RequireCusPerm` 的系统级旁路放行（#1964）。

| 方法 + 路径 | 门控 |
|---|---|
| `GET /technician-profiles` / `POST /technician-profiles` / `PUT /technician-profiles/:id` / `PUT /technician-profiles/:id/status` / `POST /technician-profiles/:id/photo` | `member:invite` |

**回收副作用（#3275）**：三条停用/移除入口 —— `PUT /technician-profiles/:id/status`（`inactive`）、
`DELETE /api/sites/:id/members/:uid`（#3623：site_admin 收口为 `403/40301`，仅 `merchant_admin`/`system_admin` 受控路径）、`DELETE /api/admin/merchants/:id/members/:uid`、`POST /api/admin/user-management/:id/mark-deleted` ——
在改状态/解绑/停用之前先回收 IAM 功能角色 `repair_technician`（**只删该码**，`merchant_staff` 等保留）；
回收失败 → `500` / `50000`「解除维修师能力失败，请稍后重试」且**零本地变更**（档案仍 `active`、成员行保留、
账号不停用）。IAM 侧 404 的两类「前置缺失」均视为回收完成（幂等，不判失败）：`user not found in organization`
（该 org 无 active 关系：已解绑/已停用）与 `role not assigned to user`（能力本来就没分配）；其它 404 / 403 / 5xx 仍 `500`。
实现单点 `backend/handlers/technician_capability.go::revokeTechnicianCapability`；
运维口径与只读巡检见 `docs/ops/technician-capability.md`。

**维修师选项端点（#3123，窄读）**：`GET /technician-options` —— 供 #2229 转派下拉使用，与档案管理权限解耦。

- **守卫**：`repair:read`（`site_admin` 已有；`site_member` 无 → `403 / 40305`）。
- **query**：`status` 缺省 `active`，仅接受 `active` / `inactive`（其它 → `400 / 40002`）。
- **归属**：与 `GET /technician-profiles` 完全一致（§1.5.5 的商户 org 解析）。
- **响应**：`{"code":20000,"data":{"list":[...],"total":N}}`，`list[]` 每行键集合**恰好**为 `{id,name}`——`id` = `users.id`（与档案列表 `user_id`、`/common/repair-technicians` 的 `technician_id` 同口径），不含 `bio` / `photo` / `experience` / `tenant_id` / `user_id`。

#### 1.5.6 归属锚定总则（P3，#2255）

> 全量隔离矩阵与批次证据见 [`docs/ops/tenant-id-audit.md`](../../ops/tenant-id-audit.md) §A5 / §A7；本节固化对外契约总则，端点细则见本节末尾索引。

- **数据归属锚 = 商户 org**（`merchants.org_id`）：业务数据（订单/乐器/维修/发票/结算等）的 `tenant_id` 写入**目标商户 org**。`merchants.tenant_id` 可能是**多商户共享值**，不得作为数据归属或可见性依据。
- **写入归属从对象推导**：写入/更新时归属取自业务对象（`orders` → instrument / repair_request 等）的商户 org；**不得**取操作者本地缓存 `users.tenant_id`（顾客零租户、员工共享 tenant 均不可靠）。
- **顾客（零租户）**：JWT `tid` 保持空（D1）；`/api/user*` 走 `userOptionalAuth`，归属由 instrument/order 反推，不因 `tid` 为空被拒。
- **读路径显式化（opt-in）**：已迁移路由挂 `middleware.ExplicitTenantScope()`（#2255 时点 `backend/main.go` **95 处**）→ GORM `addTenantScope` 跳过自动注入，由 handler 显式按商户 org 过滤；未迁移路由仍由 `addTenantScope` 回退（`backend/database/db.go:103`）。
- **身份查询例外**：按 JWT 身份键（`iam_sub` / user.ID）定位 `users` 行、且上下文可能带非零 `tid` 时，用 `database.IdentityCtx(ctx)`（`db.go:222`）关闭自动作用域，避免零租户用户被误伤（#2078）。
- **平台级/元数据表例外**：平台资源（P 表，如 categories / properties / labels）的 `tenant_id` 仅为创建者元数据，不作可见性锚；例外与逐路由判定以 §A5/§A7 为准。
- **端点细则索引**：维修师档案 §1.5.5；维修/定损 §7.10；网点归属（`sites.tenant_id = 商户 org`，#2266）；会员/商户员工（membership）；发票（归属由订单派生）；商户 webhook（org 键 + 旧 tenant 键只读回退，#2262）。

### 1.6 权限模型 (v2.1)

权限控制基于 JWT 中的两层位图。

> 完整 sys_perm 位码表见 [`docs/spec/permissions.md` §二](../permissions.md#二sys_perm-系统权限)
> 完整 cus_perm 业务权限列表见 [`docs/spec/permissions.md` §三](../permissions.md#三cus_perm-业务权限表)
> 角色-权限矩阵见 [`docs/spec/permissions.md` §四](../permissions.md#四角色-权限分配矩阵)

**API 权限要求汇总**：

| 端点分类 | 权限类型 | 示例权限 |
|---------|---------|---------|
| 认证（登录/回调/刷新） | 无 | — |
| 乐器查看/分类查看 | 已登录 | — |
| 乐器创建/编辑/删除 | cus_perm | instrument:create/update/delete |
| 分类配置 | cus_perm | category:manage |
| 属性管理 | cus_perm | attribute:manage |
| 库存查看 | cus_perm | instrument:read |
| 库存调拨 | cus_perm | instrument:update |
| 租金设定 | cus_perm | instrument:price |
| 订单创建 | 已登录 | — |
| 订单/租约管理 | cus_perm | order:create/read/update/cancel |
| 维修提交 | 已登录 | — |
| 维修管理 | cus_perm | instrument:maintain |
| 商户管理 | sys_perm | tenant_* (bits 5-9) |
| 商户创建 | sys_perm | tenant:create (bit 25, 命名空间管理员仅) |
| 网点管理 | sys_perm | organization_* (bits 10-14) |
| 人员管理 | sys_perm | user_* (bits 15-19) |
| IAM 同步 | sys_perm | organization_create / user_create |
| 权限管理 | sys_perm | permission:manage (bit 26) |
| 客户端管理 | sys_perm | namespace_* (bits 0-4) |
| 定价管理 | cus_perm | instrument:price |

### 1.7 客户端错误上报（#2320）

**接口**: `POST /api/client-error`（`userOptionalAuth`，匿名可调）

H5 未捕获 JS 错误（`window.onerror` / `unhandledrejection`）上报，仅写入审计日志，不产生业务副作用。

**请求体**:

```json
{
  "message": "TypeError: t is not a function",
  "stack": "at Checkout (Checkout.jsx:521)",
  "route": "/checkout?id=xxx",
  "version": "1.0.78",
  "user_agent": "Mozilla/5.0 ..."
}
```

| 字段 | 上限 | 必填 |
|------|-----:|:---:|
| `message` | 1 KB | 是 |
| `stack` | 8 KB | 否 |
| `route` | 512 B | 否 |
| `version` | 64 B | 否 |
| `user_agent` | 500 B | 否 |

- 成功/限流：`204 No Content`；无效/超长：`400`（`code=40001`）。
- 进程内按 `ip + sha256(message)` 每分钟最多 1 条，超限静默丢弃。
- 落库 `audit_logs`：`action=client_error`、`resource_type=frontend`、`status=error`、`status_code=500`；匿名 `tenant_id`/`user_id` 使用零 UUID。
- `message`/`stack` 落库前脱敏（Bearer token、token/phone/id_card/password 键值、手机号、身份证号）。
- 详细排查见 [`docs/ops/client-error.md`](../../ops/client-error.md)。

### 1.8 展示名解析（个人昵称 / 组织昵称 / 个人姓名，#3299）

> 来源：#3297（Owner 2026-12-11 需求变更）。本节是该口径的**唯一权威**，S2/S3/S4 只消费，不再各自解释。

**三层定义与存储**

| 层 | 存储 | 谁设置 | 生效范围 |
|----|------|--------|----------|
| 个人昵称 | `users.nickname`（`varchar(64)`） | 用户自己 | 仅**顾客场合** |
| 组织昵称 | `tenant_user_profiles.nickname`（唯一键 `(tenant_id, user_id)`，空串 = 未设） | 商户（该用户所属租户） | 仅**工作场合** |
| 个人姓名 | `users.name` | 平台/商户登记的姓名 | 两处回退值 |

**解析优先级（唯一实现：`backend/services/display_name.go` 的 `ResolveDisplayName`）**

| 受众（`Audience`） | 优先级 | 禁止 |
|---|---|---|
| 工作场合 `AudienceStaff`（有租户上下文） | 组织昵称 → 个人姓名（`users.name`）→ 用户名 | **不得**回退个人昵称 |
| 顾客场合 `AudienceCustomer`（顾客自身视角） | 个人昵称（`users.nickname`） → 个人姓名 → 用户名 | **不得**读取组织昵称（即使该商户已给他设过） |
| 未声明 / 未知受众 | 按顾客口径（fail-safe） | **不得**按工作场合解析（不得泄漏组织昵称） |

**强制规则**

- 受众必须由调用方**显式声明** `AudienceStaff` / `AudienceCustomer`；禁止用「请求里有没有 `tenant_id`」推断——顾客在商户内查看自己的订单同样带租户上下文，但必须按顾客口径展示。
- 任何 handler 不得再自写 `nickname || name` 一类的回退逻辑；列表批量取组织昵称一律走 `LoadTenantNicknames`（按 `tenant_id` + `user_id` 集合一次装载，禁止 N+1）。
- 多租户隔离：`tenant_user_profiles.tenant_id` 与 `users.tenant_id` / JWT `tid` 同域（商户 org，**不是** `merchants.tenant_id` 命名空间 org）；跨租户不得串号。
- **展示与实名的单一口径**：展示用 `users.name`；实名审核用 `users.real_name`（平台员工按身份证审核填写，见 §8.11a.1 实名核身自拍采集与审核）。两者不得互写、不得互相覆盖——商户设定展示名必须写组织昵称，不得再改 `users.name` 或 IAM 账户名。
- 字段落地：`org_nickname` 入参（管理入口）、绑定/合并链路、响应字段来源分别由后续子任务实现；本节只锁语义，不改任何现存端点的字段表。

---

## 二、认证与授权模块

### 2.1 IAM 回跳处理
> **说明**: 业务系统不直接处理微信登录，引导用户跳转 IAM 登录页

**接口**: `GET /api/auth/callback`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| code | string | IAM 授权码 (必填) |
| state | string | 随机状态值 (防 CSRF) |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "access_token": "eyJhbGc...",
    "refresh_token": "eyJhbGc...",
    "expires_in": 2592000,
    "token_type": "Bearer"
  }
}
```

**流程说明**:
1. 前端重定向至 IAM 登录页: `https://iam.example.com/oauth/authorize?client_id=xxx`
2. 用户登录后，IAM 回调业务系统: `/api/auth/callback?code=xxx&state=xxx`
3. 业务系统用 code 换取 JWT token

> **Cookie（#2181）**：回调成功时同时下发会话 cookie——`token`（access，maxAge=`expires_in`，非 HttpOnly，供 JS/上传通道读取）+ `refresh_token`（HttpOnly，30 天）；域按 `Host` 判定（含 `cadenzayueqi.com` → `.cadenzayueqi.com`，含 `linxdeep.com` → `.linxdeep.com`，否则 host-only）。

> **空组织上下文拒绝（#2454 D3）**：PC 分支（`client_type` 缺失）在 code 换回的 token claims 满足
> `oid=="" && tid=="" && len(fn_roles)==0 && sys_perm==0 && cus_perm==0` 时，回调返回
> `HTTP 502` + `code=50202` + message `登录上下文缺失（未选择组织），请重新登录`，**不写** auth cookie / 不落 token。
> 该形状来自「多组织账号未选择组织」的旧 IAM 授权码；H5/小程序分支（`client_type ∈ {wx,wechat,mobile}`）不受影响。
> 配套：IAM 侧授权码已绑定组织（beaconiam#500），`POST /api/v1/auth/select-org` 携带并返回该 code；legacy 多组织 code 交换返回 `400 org_not_selected`（不再静默签发空上下文 token）。
> **select-org 请求体（#2708 校正）**：`POST /api/v1/auth/select-org` 接收
> `{org_id, client_id, redirect_uri, state, original_code}`；`original_code` 是登录阶段拿到的 code。
> 响应返回**新的 `code`**（已绑定组织上下文），授权方必须用它换 token —— 用登录时的旧 code 换回的仍是未绑定上下文的 token。
>
> **IAM 构建来源要求（#2708）**：预生产/生产的 IAM 必须由 beaconiam `origin/main` 构建，且该 `origin/main`
> 必须包含「授权码组织绑定」能力（产物探针：bundle 内 `original_code` 出现次数 ≥ 1）。主线分叉时由 `origin/main`
> 重建会静默丢能力，表现即本节的 50202。
>
> **50202 的 PC 处置（#2708）**：回调失败分支必须解析 JSON 失败体并**先于任何 token 写入**展示后端 `message` +
> 可执行提示（`当前账号有多个可登录组织，需在身份中心选择组织后重新登录`）；损坏体（HTML/数组/null）降级为中文兜底，
> 不得抛二次异常，也不得退化成通用「认证失败」。
>
> PC 前端收到 `50202` 时展示后端 message 并重新发起 OAuth；受保护接口返回 `40104` 时清 token 并以
> `logout_reason=org_context_missing` 登出，登出页文案「登录上下文缺失，请重新登录并选择组织」。
>
> **登录失败页文案口径（#2732）**：回调失败页（`/callback`）的用户可见文案由
> `frontend-pc/src/services/authCallbackFailure.js` 的 `CALLBACK_FAILURE_COPY`（`title` / `retryLabel` /
> `guidance` / `fallbackMessage`）**单一提供**——标题「登录失败」、按钮「重新登录」、常驻说明
> 「请稍后重试；若仍失败，请联系平台管理员」，页面不得内联任何标题/按钮/说明文案。
> 失败页**禁止**出现英文 chrome（英文标题、英文按钮）与「查看控制台」式开发者提示：技术细节只走
> `console`（`[CALLBACK DEBUG]`），不得展示给终端用户。
> `?error=<code>` 回跳必须经 `describeOAuthErrorParam` 映射为固定中文说明，ASCII 错误码不得出现在页面上，
> 未知码统一落 `OAUTH_ERROR_FALLBACK`；缺少 `code` 时展示 `MISSING_CODE_MESSAGE`。

---

### 2.2 微信小程序登录

> 小程序使用 `wx.login()` 获取 code，调 `POST /api/wx/login` 代理到 IAM 换取 JWT。详见 `docs/topics/wechat/weapp.md`。

**接口**: `POST /api/wx/login`

**请求 Body**:
```json
{
  "code": "0b3eZklFpWsHmq4kIbjFpUVg"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "access_token": "eyJhbGc...",
    "refresh_token": "eyJhbGc...",
    "expires_in": 86400,
    "token_type": "Bearer"
  }
}
```

**错误响应**:
| code | 说明 |
|------|------|
| 40002 | 缺少必填参数 code |
| 50000 | IAM 服务调用失败 |

**流程说明**:
1. 前端 `wx.login()` → 获取临时 code
2. `POST /api/wx/login { code }` → tuneloop 后端代理 → BeaconIAM
3. IAM 调用 jscode2session → 获取 openid → 查/建用户 → 返回 JWT

---

### 2.2a 微信多身份登录与组织上下文（#2025 / #2026 身份模型）

> **模型**：一人一记录 + `customer` 顾客角色（B1）+ 多组织 relation。微信登录返回**上下文列表**（组织上下文 + 顾客上下文），选择后按其 relation/角色签发 JWT。
> 裁定见 `docs/topics/iam/iam-notes.md` 身份模型章节（D1 顾客上下文 tid 保持空 / D2 管理员信任制直接复用（无 SMS 验证）/ D3 再登录激活原户 / D4 标记删除+解除关联）。

**绑定权威源**：`wx_user_bindings`（openid ↔ user_id）；`users.wx_openid` 已废弃（#2019）。解绑必须删除绑定行（#2020）。

#### `GET /api/auth/wx-accounts`（分流/上下文列表）

**参数**: `code`（wx.login 临时码）
**响应 data**（beaconiam `wx-accounts` 返回 `accounts[]`，每个账户内嵌 `contexts[]` + `is_customer`——tuneloop 平铺给前端）:
```json
{
  "openid": "o-real-openid",
  "accounts": [
    {
      "user_id": "uuid",
      "name": "林维训",
      "nickname": "林",
      "role": "USER",
      "org_id": "",
      "tenant_id": "",
      "is_customer": true,
      "contexts": [
        { "type": "customer", "label": "顾客" }
      ]
    }
  ],
  "exchange_token": "single-use-exchange-token"
}
```
- `openid` 始终返回真实 openid（`accounts=[]` 时也可用于首次绑定）；`exchange_token` 为单次使用，供 `wx-login-select` / `wx-bind` 消费
- 0 账户 → 前端进入注册；1 账户 → 可直接登录；≥2 → 进入 `/account-select`
- **顾客上下文派生（B1）**：非组织上下文——当用户持有 `customer` 职能角色（附着于其根组织 `member` 关系）时输出 `{type:"customer", label:"顾客"}`；签发时 tid 保持空
- **登录点上下文可辨识（#2455 / #3243）**：tuneloop 在透传 IAM 的 `contexts[]` 基础上补齐展示字段（IAM 只给 `org_id`/`org_name`/`role`/`functional_roles`/`label`）
  - `merchant_name`：该网点所属商户名（`merchants.name`，按 `sites.tenant_id` 解析）
  - `site_name`：该网点本地名（`sites.name`，仍是 IAM 组织名的镜像，#2457）
  - `org_name`：IAM 组织名（原样保留）
  - **label 规则（D2，唯一展示口径）**：基名 = IAM 覆盖 label（`label` 非空且 ≠ `org_name`，如 primary 组织的「平台总部」）→ `org_name` → `site_name` → `merchant_name` → `#<org_id 前 8 位>`；顾客固定「顾客」
    - 冲突消解：同一响应内两条以上基名相同（如跨商户同名网点）→ **整体**升级为 `商户名 · 基名` → `商户名 · 网点名` → `基名 · #<org_id 前 6 位>` → `基名 · #<user_id 前 4 位>`（跨账户同一 `org_id`，靠 `user_id` 前缀区分）；仍重名时按 `(user_id, account)` 升序、从第 2 条起追加 ` · #<序数>`（序数从 2 起）。不变量：**同一响应内非顾客 label 严格互不相同**（第 5 级兜底保证），消歧与输入顺序无关且幂等
    - 无 `contexts` 的 legacy 账户同样返回 account 级 `merchant_name`/`site_name`/`label`/`rank`/`role_badges`：`is_customer=true` → 「顾客」；否则基名按 `site_name` → `merchant_name` → `name` → `nickname` → 「员工登录点」回退，**永不**是「顾客」
    - 前端不得自行拼接 `sites.name` / `商户名 · 网点名`
  - **rank（D3 机器可读排序键）**：组织登录点 `0` / 顾客 `1`；规范序 = `rank` 升序 → `label` 码点序升序 → `user_id` 升序（三级全序，幂等且与输入顺序无关）
    - 服务端在每个账户内按该比较器排 `contexts[]`；跨账户的全局序由共享比较器 `frontend-mobile/src/utils/accountSelect.mjs`（`compareLoginPoints` / `sortLoginPoints`）产出，两端（移动端现状 / PC via beaconiam#534）与本契约同源
    - `accounts[]` 元素顺序沿用 IAM 返回序
    - `rank` 缺失（legacy 响应 / 旧服务端）时前端按 `type` 回退（组织 0 / 顾客 1）：仅 `rank == null`（`null`/`undefined`）或非法值走回退，**禁止** `Number(null) → 0` 把顾客判成组织档
  - **role_badges（D4 角色徽标）**：`codes = 归一(role) ∪ 归一(functional_roles)`（`ADMIN→site_admin`、`OWNER→merchant_admin`、`STAFF/WORKER→site_member`、`repair_technician` 原样）；但 `role=ADMIN` 且 `functional_roles` 含 `merchant_admin`（且不含 `site_admin`）时归一到 `merchant_admin`，**不追加** `site_admin`（#3678：避免商户级管理员兼任误显「网点管理员」）
    - 展示序固定：网点管理员 → 员工 → 维修师傅 → 商户管理员 → 商户员工；`site_admin` 隐含 `site_member`（不并列「员工」）；未知 code 丢弃；组织登录点无已知 code → 「员工」；顾客 → 「顾客」
    - 前端只渲染 `role_badges.join(' · ')`；缺失时回退 `identityRoleText`（#2849 口径）
  - **合并规则（D1 登录点模型）**：同一账户内 `org_id` 相同的多条关系合并为**一条**登录点（角色集合取并集，徽标含全部角色），禁止按角色拆出多个选项；选择判定仍按 `context`（`org_id` / `customer`），签发路径不变
- **PC 扫码绑定（#2409/#2410）**：Bind 页从本接口读取 `openid` 与 `exchange_token`；`POST /api/wechat-bind/confirm` 以 `exchange_token` 为**唯一绑定权威**（`wx_openid` 仅兼容展示，不转发给 IAM）。
- **扫码冲突合并（#2445）**：`needs_merge` 时 IAM 同时返回一次性 `merge_ticket`；Bind 页可凭该 ticket 直接完成 X（管理员预建账户）→ Y（微信已绑个人账户）合并，无需 X 的用户名/密码。

#### `POST /api/wechat-bind/confirm`（PC 扫码绑定确认，#2410）

**Body**: `{ token, exchange_token }`
- `exchange_token` 必填（单次使用，来自 `GET /api/auth/wx-accounts`）；缺失 → `40002`。
- `wx_openid` 为兼容字段：可传但**忽略**，不得转发给 IAM，也不因与真实 openid 不一致返回 400。

**绑定通路**：只允许 beaconiam `POST /api/v1/auth/wx-bind`（`{client_id, user_id: iam_sub, exchange_token, code: ""}`）。
**禁止** tuneloop 通过 `PUT /api/v1/users/{id}` 写非空 `wx_openid`（`IAMClient.UpdateUser` / `UpdateUserWithToken` 在发请求前拒绝；空值解绑保留）。

**响应**：

| 场景 | HTTP | code | data | token 状态 |
|---|---:|---:|---|---|
| 首次绑定成功 | 200 | 20000 | — | `bound` |
| 该微信已绑定其他存活账户 | 409 | 40900 | `{needs_merge:true, existing_user_id, target_user_id, openid, merge_ticket, org_name, staff_name, retires_staff}` | `needs_merge` |
| 上游 `400`/`422`（exchange_token 失效，用户可重做） | 400 | 40002 | — | 不变 |
| 上游 `409`（绑定关系冲突） | 409 | 40900 | — | 不变 |
| 上游 `401`/`403`/`404`（持久配置/权限/数据问题） | 500 | 50015 | — | 不变 |
| 传输层失败 / 上游 `429`/`5xx`（瞬时） | 502 | 50200 | — | 不变 |

> **#2567 确认页摘要字段**：`needs_merge` 分支额外返回 `org_name`（将被绑定的组织名）、`staff_name`（原员工账户姓名）、`retires_staff:true`（原员工账户将**废止**）。三者由 tuneloop 本地缓存尽力解析（`describeMergeTarget`），解析失败返回空串/`false`，**不得**阻断合并凭证签发。

**失败三元组（#2601）**：以上失败行与 `GET /api/auth/wx-accounts` 成功后的 `needs_merge` 分支**互斥**——`needs_merge` 是成功分支（`409/40900` + `data.needs_merge=true`），其余 `409` 是失败；口径见 §14.4「错误三元组一致性（#2598）」。文案不得拼接上游原始错误串（细节只进日志）。

- `400 / 40002` → 「微信授权已失效，请重新进入页面重试」
- `409 / 40900` → 「该微信已绑定其他账户，请让管理员重新生成绑定二维码」
- `500 / 50015` → 「身份服务配置异常，请联系平台管理员处理」（与 PC/mobile `ERROR_CODE_MAP[50015]` 逐字一致）
- `502 / 50200` → 「绑定失败，请稍后再试」

#### `POST /api/wechat-bind/merge`（扫码冲突合并，#2445）

**Body**: `{ token, merge_ticket }`
- `token`：PC 生成的绑定 token；`merge_ticket`：`confirm` 返回的 `data.merge_ticket`（IAM 一次性凭证，5 分钟有效）。
- 仅当该 token 状态为 `needs_merge` 且 ticket 与 token 匹配时受理；重复调用返回幂等成功。

**行为**：
1. tuneloop 调用 IAM `POST /api/v1/auth/wx-merge-confirm`（凭证即 ticket，无需 X 访问令牌）；
2. IAM 将 X（管理员预建，`active|init|pending`）置 `obsolete`，组织关系（含职能角色）迁移到 Y（openid 已绑定的个人账户），**不迁移 X 的密码**；
   **同 org 冲突时的规则**：IAM 保留目标 Y 的存活关系（X 的关系置 `is_active=false`），**不就地升级 Y 的角色**——「角色随关系转入」由
   beaconiam#522 在共享引擎里按角色优先级取高 + `functional_roles` 并集交付；在 #522 落地前，tuneloop 的本地镜像**不得高于 IAM**；
3. tuneloop 读取 IAM 合并后的最终关系（`IAMClient.GetUserRelations` = `GET /api/v1/users/:id` 的 `organizations[]`：关系角色 + `functional_roles`），
   作为**唯一权威**逐组织判定是否同步本地员工表（`site_members` / `merchant_members` / `technician_profiles`）：IAM 授权该组织
   （关系角色 `OWNER|ADMIN|STAFF`，或含规范功能角色码）才把行挂到 Y；**未授权则行留在已废止的 X**（fail-closed，不猜测目标组织）；
   冲突行去重并合并角色；读取权威失败 → 同步失败（`local_sync:false` + `warning` / 回调 500 重试），**不得降级为空关系集**；
4. **#2567 缓存镜像**：同一事务内调用 `reconcileUserCache` 重算双方 `users.role/tenant_id/org_id` —— Y 继承组织身份（**直属商户关系优先**：`merchant_members.role ∈ {merchant_admin, merchant_staff, repair_technician}`，其次 `site_members`+`sites`；`member`/`site_member`/`site_admin` 影子行**不参与主角色派生**、仅保留归属，#2747），X 回落顾客态（`USER` + nil UUID）；
   **#2794 多值镜像**：`users.roles` 的**来源 = IAM `user_org_relations`**，经 `services.DeriveRoles` + `FilterKnownRoleCodes` 派生后**覆盖写**（空集合写 `[]`，陈旧码随 IAM 撤销而消失）；`reconcileUserCache` 仍不写该镜像（单一来源）；
   **#3297 组织昵称承继**：组织昵称初值来自管理员建员工（`POST /api/users`，同一事务写 `tenant_user_profiles`）；合并时把 C 在该商户的组织昵称（缺失回退 C 的 `users.name`）upsert 给 A；触发条件 = C 的员工行真的跟随合并（`Migrated > 0`），纯顾客合并 / IAM 未授权不写；**姓名不再迁移**（不改 `users.name` / `users.nickname`、不镜像 IAM 账户名，新建 shadow 行不再复制姓名/昵称）；
5. **#2567 本地待办关闭**：X 的 `staff_invites`（`status='pending'`）→ `rejected` + `reject_reason='account_merged'`；`confirmation_sessions`（`status='waiting'`）→ `cancelled`（表缺失时跳过并记日志）。**语义是「关闭」不是「转挂」**；IAM 侧 `user_task_queues` 属运维，tuneloop 不直连 IAM 库；
6. **#2567 审计**：同一事务写 `audit_logs`（`action=ACCOUNT_MERGE`、`resource=user`、`resource_id`=X 本地 id、`details={from_local, from_iam_sub, to_local, to_iam_sub, org_id, source:"qr_bind", reconcile_source:"membership"}`）；写入失败**整笔回滚**（合并留痕不得丢失）。归属字段取**合并后已落库**的行（`reconcileUserCache` 只用 SQL 写回，内存结构体仍是合并前的空值 → 直接取会把 `org_id` 写成 nil UUID）；`from_iam_sub` 保留 X **合并前**的本地值（legacy 行为空，不拿回填值冒充历史）；
   **#2794 审计幂等**：X→`obsolete` 的迁移改为**状态 CAS**（`WHERE id=? AND status <> 'obsolete'`），只有 CAS 成功的那一次写 `ACCOUNT_MERGE`；
   同步调用与 `user.account_merged` 回调重放/并发时**只写 1 条**（重放仍执行迁移，可修复「已 obsolete 但行未迁」的半途失败，但不写第二条审计）。
   `details` 追加 `staff_transfer`（`migrated` / `skipped_no_iam_grant`）、`staff_rows_skipped`、`iam_authority_orgs`、`org_nickname_transfer`（`migrated` / `none`）；既有键保持不变；
7. token 状态置 `merged`，PC 轮询显示合并成功。

> **#2794 单一权威（本地不得高于 IAM）**：合并路径的本地结果一律以 IAM 合并后的最终关系为准——IAM 授权到什么程度，本地就迁移/镜像到什么程度；
> 未授权 → 不迁移、不升级。权威读取的唯一实现在 `backend/services/iam_client.go` 的 `IAMClient.GetUserRelations`，判定唯一谓词在
> `backend/handlers/account_merge.go` 的 `iamGrantsOrgStaff`（三张 staff 表共用，禁止各写一份）。三个入口（`/wechat-bind/merge`、
> `/users/me/wx-merge`、`user.account_merged` 回调）统一经 `syncMergedAccountLocal` 读取权威。
> 根因（同 org 冲突合并不升级角色）由共享引擎修复：**beaconiam#522**；tuneloop 不做应用层「补偿」（避免同一策略两份实现）。

**响应**：`200 / 20000` + `data: {merged:true, from_user_id, to_user_id, needs_credentials, suggested_username}`；本地同步失败时额外返回 `local_sync:false` + `warning`（不阻断 IAM 合并，由 `user.account_merged` 回调重试）。

> **废止 ≠ 删除**：X 的 `users` 行保留（`status=obsolete`），任意时刻可按 `audit_logs.details.from_local`（恒有值）反查「Y 吸收了哪个员工账号」；`details.from_iam_sub` 对 legacy 行（合并前 `iam_sub` 为空）按历史值留痕，此时以 `from_local` 反查（legacy 行的 `users.id` 即其 IAM sub）。成员列表与人员管理三视图一律只列 `status IN ('active','pending')`（`obsolete`/`disabled`/`deleted` 不出现，`pending` 保留以兼容「待确认」行）。

**IAM 内部端点**：`POST /api/v1/auth/wx-bind` 的 `needs_merge` 响应新增 `merge_ticket`；`POST /api/v1/auth/wx-merge-confirm` 凭 ticket 执行合并（单次消费）。
| token 无效/已用/过期 | 400 | 40004 | — | — |
| token 状态非 `needs_merge`（#2601） | 400 | 40002 | — | 不变 |
| 上游 `400`/`422`（合并凭证失效） | 400 | 40002 | — | 不变 |
| 上游 `409`（合并关系冲突） | 409 | 40900 | — | 不变 |
| 上游 `401`/`403`/`404`（持久配置/权限） | 500 | 50015 | — | 不变 |
| 传输层失败 / 上游 `429`/`5xx`（瞬时） | 502 | 50200 | — | 不变 |

- **状态前置（#2601）**：token 状态非 `needs_merge` → `400 / 40002` +「绑定二维码已失效，请让管理员重新生成二维码后重试」（与相邻「合并凭证无效或已过期，请重新发起绑定」同族；`409xx` 冲突码不得配 `400`）；内部状态串（`status=…`）只进日志，不得出现在 `message`。
- 失败分类沿用 §14.4 三元组口径（`errors.As` 取上游状态，禁止字符串匹配）。
- `needs_merge` 时**不得**创建第二绑定、不得把 token 置为 `bound`；Bind 页显示合并引导（见 `ui.md`），PC 轮询读到 `needs_merge` 后提示到手机端完成合并。

#### `POST /api/auth/wx-login-select`（按上下文签发）

**tuneloop 端点**：`POST /api/auth/wx-login-select`
**Body**: `{ exchange_token, context }`（或兼容期 `user_id`）
- `context = "customer"` → 顾客上下文
- `context = <org_id>` → 组织上下文
- `context` 缺省且上下文 ≥2 → 返回 `{ needs_context_selection: true, contexts: [...] }`（**不再静默签发空权限 token**）
- `user_id`（兼容期）→ 按账户选择（存量多户）

**beaconiam 端点**：`POST /api/v1/auth/wx-login-select`（tuneloop 转发）
**Body**: `{ exchange_token|code, client_id, user_id?, context? }`
- `context="customer"` → 专用签发：`tid`/`oid` **空**、`role=USER`、`fn_roles=["customer"]`（D1）
- `context=<org_id>` → 校验 active relation → `fillOrgContext`（`tid`=根组织）
- `context` 缺省：单一上下文直接签发；≥2 → `{needs_context_selection:true, user_id, contexts}`
- `user_id` 且 openid 绑定多个 user → `{multi_account:true, accounts}`（存量兼容）

**响应**: 同 2.2（access_token / refresh_token / expires_in / token_type / wx_openid / context / contexts）
- **D1**：顾客上下文签发的 JWT `tid` 保持空（隔离体系零改动；`/api/user*` 走 userOptionalAuth，从 instrument/order 反推租户）
- 员工/商户上下文：JWT `oid`/`tid`/role 按所选 relation

#### `POST /api/users/me/wechat-unbind`（解绑，D4/#2020）

- 删除该用户对应的 `wx_user_bindings` 行（beaconiam `UpdateUser` 空 `wx_openid` 分支由 no-op 改为 DELETE）
- 解绑后 `wx-accounts` 不再返回该上下文

**失败三元组（#2601）**：解绑失败按上游状态类分流（口径见 §14.4），响应 `message` 不得拼接上游原始错误串：

| 场景 | HTTP | code | 用户可见文案 |
|---|---:|---:|---|
| 上游 `400`/`422`（请求已失效） | 400 | 40002 | 「解绑请求已失效，请刷新页面后重试」 |
| 上游 `409` | 409 | 40900 | 「解绑请求与当前数据状态冲突，请刷新页面后重试」 |
| 上游 `401`/`403`/`404`（持久配置/权限/数据） | 500 | 50015 | 「身份服务配置异常，请联系平台管理员处理」（不可重试） |
| 传输层失败 / 上游 `429`/`5xx`（瞬时） | 502 | 50200 | 「解绑失败，请稍后再试」 |

> 实现前提：`IAMClient.UpdateUser` 的非 2xx 分支以 `*services.IAMClientHTTPError`（携带 `Status`）上抛，否则分类器拿不到上游状态、持久失败会退化成瞬时类。

#### 添加成员复用（D2）

- 手机号/邮箱已有账户 → **不允许管理员挂接**（一人一号，防误绑）：返回 `40902`
  `{ "code": 40902, "message": "该手机号/邮箱已在本平台注册，不能由管理员直接添加；请让本人登录后自助加入（作为员工加入 / 注册为顾客）", "data": { "registered": true } }`
- 身份追加**仅限本人自助**（见下）

#### `POST /api/user/register-as-customer`（本人自助获得顾客身份，#2031 A）

- **组**：`userOptionalAuth`（顾客上下文可调用）
- **约束**：仅本人（取 JWT 用户）；**禁止管理员代挂**（一人一号）
- **转发**：beaconiam `POST /api/v1/users/:id/customer-role`（Admin 权限，内部调用）
- **响应**：`{ code: 20000, data: { is_customer: true } }`
- 身份以 `customer` 零权限职能角色写入用户根组织 `member` 关系（**无组织创建**，D1 tid 保持空）

#### `POST | DELETE /api/v1/users/:id/customer-role`（beaconiam，#2031 A）

- 授予 / 撤销顾客角色（调 `MarkUserAsCustomer` / `RemoveCustomerRole`）；Admin 权限（仅 tuneloop 内部调用）
- namespace 解析：优先 body `namespace_id`，否则取用户既有 relation 所属 namespace

#### 网点成员角色（#2035 多角色）

**`PUT /api/sites/:id/members/:uid`**

Body：`{ role: "<主角色>", roles: ["<角色>", ...] }`（`roles` 可选；缺省时 `roles=[role]`；仅传 `role` 的**旧调用行为不变**）
- 主角色 `role` = `roles[0]`；本地 `site_members.roles` 存全集；IAM 逐角色分配模板，`functional_roles` 为全集
- 响应：成功 `20000`；`role_errors`（若有）与 `deferred_roles`（若有）随响应透出
- **IAM 失败语义（#2461）**：主角色同步（IAM `PUT /organizations/{org}/users/{user}/role`，**JSON body** `{"role":"..."}`）失败 → `502` + code `50000`，且**不写本地**；模板/附加权限失败 → `200` + `role_errors`（沿用 #2375），本地主角色照常更新，禁止静默降级
- **pending 账号顺延（#2815）**：成员仍在 IAM `pending`（邀请未激活）时，组织关系尚未建立，角色写入必然 `404`。服务端据此**顺延**：
  - 提到 `site_admin` 的分支以 bind 的 `queued` 信号判定；其余分支以 IAM 用户详情 `status=pending` 判定；
  - 命中 → `200` + `data.deferred_roles[{user_id, template_code, reason=pending_activation}]`（**每个请求角色一条**，`user_id` = 本地 `users.id`），**不调用** update-role / 模板分配，**不写** `role_errors`；本地 `site_members.role/roles` 照常更新；
  - IAM 无法判定（详情查询失败）→ 打 WARN 后**沿用既有写路径**（不得把「未知」当 pending 顺延，也不得当作新的失败）。
- **负责人保护（#3255）**：目标成员若是本组织 OWNER → `403` + code `40303` + 「该成员是本组织负责人，请先完成负责人移交」，且**不调用** IAM 写接口、**不写**本地行。守卫按 `owner ⇒ admin` 短路：目标本地角色不是 `site_admin` 时直接放行（零 IAM 关系查询）；IAM 关系查询失败 → `502` + code `50200`（fail-closed）。`DELETE /api/sites/:id/members/:uid` 同口径。
- **网点管理员直接移除收口（#3623）**：`DELETE /api/sites/:id/members/:uid` 对 `business_role=site_admin` 返回 `403` + code `40301` + 「网点管理员不能直接移除成员，请提交转出申请」（零 IAM、零删除、零缓存写）；`merchant_admin`/`system_admin` 保留受控直接路径（仅解绑该网点 org + 删该网点行）。

#### 网点成员转出申请（#3623）

> 独立实体 `site_member_transfer_requests`（`id/tenant_id/merchant_id/merchant_org_id/site_id/site_org_id/user_id/role/roles/status/requested_by/requested_by_name/request_note/requested_at/decided_by/decided_at/decision_scope/identity_result/identity_snapshot/unbind_scope/reject_reason/created_at/updated_at`），不复用 `staff_invites`；`status ∈ pending|approved|rejected`，`decision_scope ∈ site_only|merchant_dismiss`，`identity_result ∈ single|multi`；部分唯一索引 `(site_id, user_id) WHERE status='pending'`。

**提交转出申请**：`POST /api/sites/:id/members/:uid/transfer-requests`
- **权限**：`siteRequired` 组 + `ExplicitTenantScope` + `RequireRole("ADMIN","OWNER","NAMESPACE_ADMIN")`，handler 业务门控 `business_role=site_admin` 且为目标网点 active `site_admin`；仅可对本网点 active 成员提交。
- **请求 Body**：`{ "note": "可选备注" }`（空 body 合法）。
- **成功**：`201` + code `20100`，`data = {request_id,status:"pending",site_id,user_id,created_at}`；同 `(site_id,user_id)` 已有 pending → `409/40900`「该成员已有待审批的转出申请」；非本网点管理员 → `403/40303`；非 site_admin → `403/40301`；非成员 → `404/40400`；非法 UUID → `400/40001`；商户解析失败 → `400/40002`。
- **副作用**：零 IAM 调用、零解绑、零成员删除；写审计 `SITE_MEMBER_TRANSFER_REQUESTED`；通知必须包含**目标成员姓名 + 申请网点名**（工作场景展示名按 `services.ResolveDisplayName`：组织昵称 → 姓名 → 用户名）：
  - 商户管理员收到 `member_transfer_application`（`action_type=invite_manage`，`ref_type=site_member_transfer_request`，PC 消息中心直达 `/staff/invites?tab=transfer`）；
  - 目标用户收到 `member_transfer_requested`（`action_type=info`，不展示「去处理」、点击不跳转）。

**网点侧查看转出申请**：`GET /api/sites/:id/transfer-requests`
- 权限同网点组；本网点 site_admin 仅见本网点，商户管理员校验本商户、系统管理员放行；分页 `page/page_size/status`；返回 `list[]`（`id,site_id,site_name,user_id,user_name,requested_by_name,requested_at,status,reject_reason,decided_at,decision_scope,identity_result`）与 `total/page/page_size`。
- `GET /api/sites/:id/members` 每行追加 `transfer_status`（`pending|rejected|approved|""`，取该用户在本网点最新一条申请）、`transfer_request_id`、`transfer_reject_reason`、`transfer_requested_at`。

**商户管理员待办列表**：`GET /api/admin/member-transfer-requests`
- **权限**：`authRequired` + `RequireCusPerm("member:invite")`；handler 校验 `business_role=merchant_admin` 并按操作者商户 `merchant_org_id + merchant_id` 严格过滤（跨商户不可见）。
- **Query**：`status`、`site_id`、`page`、`page_size`；返回 `list[]`（`id,site_id,site_name,user_id,user_name,user_phone,user_email,requested_by,requested_by_name,requested_at,status,decision_scope,identity_result,reject_reason`）按 `requested_at DESC`。

**商户管理员待办数**：`GET /api/admin/member-transfer-requests/pending-count`（权限同上）→ `200/20000 {data:{count}}`。

**转出申请详情**：`GET /api/admin/member-transfer-requests/:id`（权限同上；不存在 `404/40404`，跨商户 `403/40303`）
- **响应**：申请字段 + 实时身份：`identities[]`（`kind=site_member|merchant_member|technician`，含 `site_id/site_name/role/roles/org_id/label` 中文标签）、`identity_count`、`predicted_action`（`site_only|merchant_dismiss|stale`）、`predicted_outcome_text`（multi：「审批通过后仅解除「{网点名}」身份，保留其余 {N} 个身份与权限」；single：「审批通过后将执行商户级开除：解除商户及该商户下全部网点关系，保留账号为顾客」；stale：「该成员已不在本网点，无法执行转出」）、`stale`。

**审批同意**：`POST /api/admin/member-transfer-requests/:id/approve`
- **权限**：商户管理员（本商户；`business_role=merchant_admin`）；禁止自批（操作者本地 users.id == `requested_by` → `403/40303`「不能审批本人提交的转出申请」）；非 pending → `409/40910`「该申请已被处理」；目标已不在申请网点 → `409/40910`「该成员已不在本网点，无法执行转出」（零 IAM、请求保持 pending）。
- **审批时点身份重判**（基于当前 active `site_members` + `DirectMerchantRole` 的 `merchant_members` + active `technician_profiles`）：
  - 多身份 → 仅解绑申请网点 org、删除该网点 `site_members` 行，保留其它身份/权限/技师；`decision_scope=site_only`，`identity_result=multi`，审计 `SITE_MEMBER_TRANSFER_APPROVED`。
  - 单身份 → 商户级开除：先回收技师能力（失败 `500/50000`「解除维修师能力失败，请稍后重试」），再解绑商户 org + 全部网点 org（失败 `502/50000`「解除成员关系失败，请稍后重试」，无本地半态），单事务清理 `site_members`/`merchant_members`、`technician_profiles` 置 `inactive`、`reconcileUserCache`、保留 `users` active/不软删、更新申请 `decision_scope=merchant_dismiss/identity_result=single`、写审计 `OFFBOARD_MEMBER`（`source=site_transfer_request`、`request_id`、`operator_id`、`identity_result`、`identities`、`unbind_scope`、`local_removed`）。
  - IAM 解绑 404（已解绑/关系不存在）按幂等成功支持重试；其它 IAM 错误显式非 2xx，禁止静默吞错。
- **成功**：`200/20000 {request_id,status:"approved",decision_scope,identity_result,identity_count,unbind_org_ids}`；通知申请人+目标 `member_transfer_approved`（`action_type=info`，不展示「去处理」、点击不跳转；标题与正文必须包含**目标成员姓名 + 申请网点名** + 审批结果「已执行商户级开除，账号保留为顾客」或「已解除申请网点身份，其它身份保留」）。

**拒绝**：`POST /api/admin/member-transfer-requests/:id/reject`
- 权限同上；Body `{reason?}`（可空，解码失败 `400/40002`）；非 pending → `409/40910`；仅更新 `status=rejected`、`reject_reason`、`decided_by/at` + 审计 `SITE_MEMBER_TRANSFER_REJECTED` + 通知 `member_transfer_rejected`（发给申请人+目标，`action_type=info`，不展示「去处理」、点击不跳转；标题与正文必须包含**目标成员姓名 + 申请网点名**，有拒绝原因时正文追加 `：<reason>`）；不调 IAM、不解绑、不删成员、不改 `users`；成功 `200/20000 {status:"rejected"}`。

#### 中转网点成员改角色（#2815）

**`PUT /api/admin/transit-sites/:id/members/:user_id`**

Body：`{ "role": "site_admin" | "site_member" }`

- **IAM 主体 = `users.iam_sub`**（与 `DELETE` 同口径；此前误用本地 `users.id`，自注册成员改角色会被 IAM 判 `404`）。
- pending 账号（IAM `status=pending`）→ `200`，响应**顶层** `deferred_roles`（与同 handler 既有顶层 `role_errors` 同层，`data` 仍为 member 对象），条目 `{user_id(本地 id), template_code, reason=pending_activation}`；不调用 update-role / 模板分配。
- 非 pending：IAM 主角色更新失败 → `502` + `50000`；模板分配失败 → `200` + 顶层 `role_errors`（#1935 红线不变）。

#### 中转网点移除成员（#3177）

**`DELETE /api/admin/transit-sites/:id/members/:user_id`**

- **IAM 主体 = `users.iam_sub`**（与上面的改角色同口径）。本地 `users.id` ≠ `iam_sub` 的自注册 / pending / 历史账号，**不得**把本地 id 传给 beaconiam unbind（否则 IAM 判 `404 user or organization not found`，关系残留）；`iam_sub` 缺失时回退本地 id，并留 `local==iam` 日志。
- **best-effort**：unbind 失败（含 `404` / `5xx` / 网络错误）只记带 `local` / `iam` 的 WARN 日志，**不阻塞**本地 `site_members` 删除，响应仍 `200` + `20000`（#1935 冻结口径；与网点/商户移除的「失败即 500」不同）。
- 本地删除条件仍为「路径参数 `user_id` + 站点归属」，`site` 或 `member` 不存在分别 `404` + `40400`。

#### 成员创建与角色变更：密码模式与 pending 角色顺延（#2366 / #2788 / #2800 / #2815）

> **统一口径（创建 + 改角色四类端点共用）**：pending（未激活）账号在 IAM 侧只有排队的 bind，
> `user_org_relations` 没有 active 行，任何角色写入都会 `404 user not found in organization`。
> 服务端一律**顺延**为 `deferred_roles[{user_id, template_code, reason=pending_activation}]` + WARN 日志，
> `role_errors` 只保留真实失败；适用端点：
> `POST /api/users`（#2800）、`POST /api/merchants`（#2819）、`POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members`、
> `POST /api/admin/merchants/:id/members`（#2788）、`PUT /api/sites/:id/members/:uid`（`data.deferred_roles`）、
> `PUT /api/admin/merchants/:id/members/:uid`（`data.deferred_roles`）、
> `PUT /api/admin/transit-sites/:id/members/:user_id`（**顶层** `deferred_roles`）、
> `PUT /api/users/:id` 的角色变更分支与 `PUT /api/admin/users/:id/roles`（`data.deferred_roles`，#2816）。

三个成员创建端点**同构**（共用 `addMembersCore`）：
`POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members`、`POST /api/admin/merchants/:id/members`（商户直属成员）。

**`new_users[]` 条目**：`{username, name, email, phone, role, password, auto_generate, force_password_change}`。密码模式判定（顺序即优先级）：

| 输入组合 | 激活方式 | `initial_passwords` | 本地 `users.status` |
|----------|----------|---------------------|---------------------|
| `password` 非空 | 直接激活（校验强度） | 回显手动密码 | `active` |
| `auto_generate=true` | 直接激活 | 回显 12 位随机密码 | `active` |
| 旧客户端 `skip_activation=true` | 直接激活 | 回显 12 位随机密码 | `active` |
| 无密码模式 + 有邮箱 | 邀请（IAM 邮件流程，账号 pending） | 不返回 | `pending` |
| 无密码模式 + 无邮箱 | `40001`（邀请无投递通道） | — | — |

- **`auto_generate=true` 无论是否填写邮箱都直接激活**：邮箱只是通知通道（`send_notification_email = email != ""`），不再把激活方式降级为邀请。旧口径「有邮箱 + 自动生成 → 邀请」已废止（#2788）——表单承诺「12 位随机密码，创建后仅展示一次」，与邀请分支相反会导致管理员拿不到初始密码。
- `password` 与 `auto_generate` 互斥（同时出现 → `40001`）。
- 本地 `users` 缓存按请求写真值：`username`（查重/展示依赖）、`status`（`active`/`pending`）、`force_password_change`（首次登录强制改密）。

**响应 `data.deferred_roles[]`**（`{user_id, template_code, reason}`）：`reason` 恒为 `pending_activation`。

> pending 账号（邀请分支新建，或管理员挂接既有 pending 账号）在 IAM 侧 bind 只入队（`user_task_queues`），组织关系尚未建立；此时分配功能角色模板必然 `404 user not found in organization`。服务端因此**顺延**该用户的角色分配并记 `deferred_roles` + WARN 日志，`role_errors` 只保留真实失败（不得把账号状态造成的 404 报成「权限分配失败」）。

#### 成员创建失败语义与网点跨租户闸门（#3139，与 #3136 商户路径同源）

**失败语义（三个端点统一）**：`directly_added` 为空且 `bind_errors` 非空（IAM bind 全部失败）→ `502` + code `50000` + 「添加成员失败：身份服务暂时不可用，请稍后重试」，响应**不含** `data` 字段（尤其不得下发 `data.bind_errors` / `data.initial_passwords`，否则调用方会按「部分成功」处理）。部分成功（`directly_added >= 1`）保持各端点既有成功码 —— `POST /api/sites/:id/members` = `201/20100`、`POST /api/admin/transit-sites/:id/members` = `200/20000`、`POST /api/admin/merchants/:id/members` = `201/20100` —— 并照常携带 `data.bind_errors`。`directly_added` 为空且 `bind_errors` 也为空 = 请求里没有可识别/可添加的条目 → 各端点既有 `400`（site/merchant `40001`、transit `40002`）；「已是成员」自 #3152 起不再落入该分支。

**跨租户闸门（网点入口）**：判定 = 锚点集合 `{JWT tenant, sites.tenant_id, merchants.org_id, merchants.tenant_id}`（商户由唯一实现 `merchantForSite` 从 `sites.tenant_id → merchants.org_id` 解析；解析歧义（共享租户 ≥2 商户）或 0 行时只保留 `{JWT tenant, sites.tenant_id}` 并 fail-closed）。命中集合放行；否则 `409/40911` + `data.need_invite=true`；`users.tenant_id` 为零/空的用户一律拦截。真正跨商户文案不变。

**幂等（已是成员，三端点统一）**：`POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members`、`POST /api/admin/merchants/:id/members` 命中「已存在成员行」时一律幂等成功——状态码与 code 保持各端点既有成功码（依次 `201/20100`、`200/20000`、`201/20100`），该条目为 `{user_id, role(=既有角色), already_member: true, message(=中文提示)}`；**不**新增成员行、**不**重复调用 IAM 写接口、**不**隐式改角色（改角色走各自 `PUT` 端点）。`directly_added` 与 `bind_errors` **同时为空**（请求无可识别/可添加条目）才保持 `400/40001`（site、merchant）/ `400/40002`（transit）。（#3152 收口 #3139 D8）

#### 邀请制加入（#2031 → #2216 改**定向邀请制**，一人一号）

| 端点 | 组 | 说明 |
|------|----|------|
| `POST /api/user/accept-invite` | `userOptionalAuth` | （**遗留**：#2216 起匿名邀请码已下线，无移动端入口，保留接口兼容）**本人**用码接受 `{code}` → IAM `BindUserToOrganization(本人 IAMSub, org, role)` + 本地 `site_members`；码一次性、限时 |
| `POST /api/sites/:id/invites/send` | 管理员 | **#2052 邀请通知**：对既有用户（按 `identifier` 手机/邮箱定位）发起加入邀请，body `{identifier, role}` → 20100 `{invite_id, invitee_name, site_id, role}`；已是本网点成员 → `40900`；无此账户 → `40404`。同时写入 `staff_invite` 系统通知 |
| `GET /api/user/invitations/pending` | `userOptionalAuth` | **#2216**：我的待接受**定向**邀请（匹配 `invitee_user_id = 我`，或未认领时 `invitee_identifier ∈ {我的手机, 我的邮箱}`）；**不含邀请码**；未登录返回空列表。**#2222**：响应新增 `merchant_name`——网点级邀请解析商户名（展示「商户名（网点名）· 角色」），商户/平台级等于 `name`（向后兼容，缺失回退网点名）。**#3087**：响应新增 `merchant_id`（`merchants.id`，未解析为空）、`group_key`（合并组键）、`group_count`（合并后条目数）、`group_invite_ids`（同组底层邀请 id，供 #3088 选择 sibling）、`data.count`（合并后条目总数）；同商户合并见下方「#3087 合并口径」 |
| `POST /api/user/invitations/:id/accept` | `userOptionalAuth` | **#2052**：被邀请人本人接受 → 校验「处理人 = `invitee_user_id`」（#2216 起同时接受未认领的 `invitee_identifier` 匹配并在接受时**认领**，否则 `40300`）→ 复用绑定逻辑（IAM + `site_members`）；幂等 |
| `POST /api/user/invitations/:id/reject` | `userOptionalAuth` | **#2052**：被邀请人本人拒绝 → `status=rejected` |

- **#2216**：**只认定向邀请**——移动端「加入网点」入口仅在有 pending 定向邀请时显示，一键接受；匿名邀请码签发端点 `POST /api/sites/:id/invites` 已下线（`CreateSiteInvite` 已移除）
- **#3087 合并口径**（Owner D1/D2）：同一商户只展示**真正发起邀请的岗位（网点级）**条目——①同商户存在网点级条目时抑制商户级 `merchant_member`（该 id 仍出现在同组 `group_invite_ids`）；②每个网点级邀请 = 一条岗位条目；③仅有商户级时保留 1 条「商户成员」；④商户无法唯一解析（0 行 / ≥2 行 / 名称为空 / 网点悬空）→ 不合并：`merchant_id=""`、`group_key="invite:<id>"`；⑤`data.count` 与 `group_count` 一律按**合并后的条目数**计，不按 `staff_invites` 行数；`merchant_staff` / `repair_technician` / `platform_staff` 承载各自角色授予，不抑制。
- **#2230**：孤儿端点 `GET /api/sites/:id/invites`（`ListSiteInvites`，前端无调用）已删除；待接受邀请列表统一走 `GET /api/user/invitations/pending` / `GET /api/admin/invites`

- **一人一号**：绑定对象恒为**调用者自己**的 IAMSub，无管理员代挂
- **#2052 通知邀请**（不发码）：由管理员对既有账户发起，被邀请人在「系统消息」（`type=staff_invite`，`ref_id=邀请id`）点「接受/拒绝」。接受时再次校验身份归属，防止他人顶替
- 表：`staff_invites`（migration `20260922001`；#2052 增列 `invitee_user_id`，migration `20260924001`）

#### 微信绑定冲突与账户合并（#2228 P3；IAM 契约见 beaconiam #492）

| 端点 | 组 | 说明 |
|------|----|------|
| `POST /api/users/me/wx-bind` | `userOptionalAuth` | 绑定微信 `{code}`；**#2228**：该微信已绑定其他存活账户时**不静默多绑定**——返回 `20000 + data:{needs_merge:true, existing_user_id, target_user_id, openid}`（前端提示「将合并」） |
| `POST /api/users/me/wx-merge` | `userOptionalAuth` | **#2228 新增**：本人确认后合并 `{to_user_id, openid}`——`from` 恒为**当前登录用户**（透传本人令牌；IAM 以 `claims.sub` 鉴权）；IAM 事务完成「关系迁移 + 密码随迁 + from→obsolete」；成功 `20000 {merged:true}`；失败 `40900`（如实返回，不静默）。合并后当前会话应登出，重登后可见「切换登录点」 |

> 注册链路（`/auth/register` 内嵌 wx-bind）遇 `needs_merge` → 回滚并报错（不得静默成功）。

#### 邀请与成员申请（#2114，各级管各级）

> **v2 口径（#3122；#3493/#3496/#3499 2026-12-14 修订）**：成员添加/邀请的权威用例见 [`docs/cases/member-invitation-v2.md`](../../cases/member-invitation-v2.md)。旧 `{identifier, role, note}` + “P3 接受时自注册”口径待迁移；以 v2 为准：lookup 分 create/invite，默认商户审批，`member:add` 可免审批；**邮箱选填**；create 审批后按 `password_mode=none|auto|manual` 建 IAM 用户（`none`+邮箱发邀请邮件；`none`+无邮箱不发邮件、管理端生成绑定二维码、用户扫码走既有合并流程 X→Y（无绑定账户时先走**邀请专用简化注册**，免会员费/无证件实名，创建基础顾客 Y 后回 Bind 页确认合并），X 废止且姓名保留为组织昵称；`auto/manual` 直接激活）；invite 接受后仅绑定。**会员费边界**：邀请入职简化注册不收会员费；标准顾客注册 / 员工自助开顾客账户（`/auth/registration-sessions` 两阶段）保留会员费。

> **前置**：beaconiam#491（各级解绑 / customer 挂载 / bind 改角色 / 删用户收紧 / 登录上下文统一）。

| 端点 | 组 | 说明 |
|------|----|------|
| `POST /api/sites/:id/members/lookup` | `site_admin`（或 `member:add`） | v2：按 `{identifier}` 返回 `{result: not_found|existing_outside_merchant|existing_same_merchant, user, requires_approval, can_add}`；多命中/手机号与邮箱命中不同用户 → `40900`；用于驱动 create/invite 表单 |
| `POST /api/sites/:id/members/apply` | `site_admin`（或 `member:add`） | v2：`{identifier, name, username, email?, phone, position, bio, role, note, password_mode, password?, force_password_change?}` → 20100；`not_found` 为 create（审批后建号：`password_mode=none|auto|manual`，邮箱选填；`none`+有邮箱发邀请邮件、`none`+无邮箱待扫码合并、`auto/manual` 直接激活），已注册为 invite（接受后绑定）；默认 `pending_approval`，有 `member:add` 时免审批；`name` 必须持久化并在列表「对象」列展示（同时作为组织昵称初值，#3300）；已是本商户成员应改用邀请/直接添加；详见 v2 文档 |
| `GET /api/admin/invites?status=&site_id=` | `member:invite` | 邀请管理列表（提交网点 / 对象 **姓名+手机/邮箱** / 邮件 / 职位 / 时间 / 状态 / `password_mode` / `activation_channel`）；`pending_activation` 需能区分子态（邀请邮件已发 / 待扫码绑定） |
| `GET /api/sites/:id/member-invites` | `site_admin`（本网点）或 `member:invite` | 网点管理员查看本网点/本人提交的申请记录（只读状态 + 激活子态）；与 `/admin/invites` 使用同一状态字段；用于「已创建、已批准但尚未登录」可见与生成绑定二维码入口 |
| `GET /api/admin/invites/pending-count` | `member:invite` | 待审批数（人员管理徽标） |
| `POST /api/admin/invites/:id/approve` | `member:invite` | 商户管理员同意：create 按 `password_mode` + 邮箱分派——`none`+有邮箱：IAM `CreateUser(skip_activation=false, 无密码, 有邮箱)` 发邀请邮件 → `pending_activation`（邮件）；`none`+无邮箱：IAM 建 pending 用户 X 且**不发送邮件** → `pending_activation`（待扫码绑定，`email` 可为空）；`auto/manual`：初始密码直接激活 → `accepted`；建号同时写 X 的组织昵称初值=create.name（#3300）；invite 模式转 `pending` 并发邀请 |
| `POST /api/admin/invites/:id/bind-qr` | `member:invite` 或提交该申请的 `site_admin`（限本网点） | **#3493/#3496/#3499**：为 `pending_activation`（待扫码绑定）的预建账号 X 生成管理员代绑二维码（非当前登录用户）；校验 invite 状态/权限/范围；返回 `data:{token, wxacode_base64, expires_at}`；**TTL 需覆盖扫码+简化注册耗时（≥30 分钟或可刷新，单次消费于合并确认）**、可重新生成；不得对已完成/非待激活状态生成 |
| `GET /api/wechat-bind/invite-context?token=` | 公开（token 本身为凭证） | **#3499**：按绑定 token 返回邀请上下文 `{merchant_name, site_name, role_label, invitee_name}`（商户级邀请 `site_name` 为空）；供 Bind 页与简化注册页展示「邀请加入 XX（商户名）· YY（网点名）」；token 无效/过期 → `400/40002` 或 `404` 显式文案；不得返回其他敏感信息 |
| `POST /api/auth/invite-register` | 公开（`bind_token` 授权） | **#3499 新增（或等价邀请注册端点）**：`{bind_token, name, phone, nickname?, email?, agreed_terms:true, exchange_token?, wx_code?}` → 校验 token 对应 `pending_activation` 邀请与协议同意；创建 **active 基础顾客账户 Y**（`customer` 零权限角色）、绑定当前微信 openid、本地 `users` 同步；**不收会员费、不要求身份证/第二证件/实名**；必须处理预建 X 占用手机号/登录名的唯一键冲突（原子释放/迁移或等价方案，不得简单 409）；手机号属于其他非本邀请既有账户 → 409 中文提示用该账号登录/用户名密码登录后扫码；成功 `20000`（前端回 Bind 页带原 token 继续合并）；不得替代/修改标准两阶段 `POST /auth/registration-sessions` 的会员费规则 |
| `POST /api/admin/invites/:id/resend` | `member:invite` | 仅 `pending_activation` 且 `activation_channel=email`（邮箱非空）可重发 IAM 邀请邮件/设密链接；无邮箱/待扫码绑定不可调用（显式 `40002` 文案「该成员未填写邮箱，请生成绑定二维码」）；失败显式，不改状态 |
| `POST /api/admin/invites/:id/reject` | `member:invite` | 商户管理员拒绝（带原因）→ 通知申请人 |
| `POST /api/admin/merchants/:id/invites` | `member:invite` | 直接邀请加入商户 / 商户直属成员；请求体 `{identifier, kind}`，`kind` 白名单恰 `merchant_staff`（直属员工）/ `repair_technician`（维修师傅，商户级 `site_id IS NULL`）；未知 kind 落 `default` 降级 `merchant_member`（PC 前端白名单 `frontend-pc/src/utils/inviteKind.js` 收口，禁止透传任意 kind）。**PC 入口三处**（#3276）：直属成员管理「邀请直属成员」弹窗、人员管理「创建员工」撞库确认框、商户详情「添加管理员」跨租户分支——三处均需选「邀请身份」，提交的 kind 与所选逐字一致；网点管理员/网点员工**不在**该端点（走 `POST /api/sites/:id/invites/send` 的 `pending_approval` 审批流），`site_id` 无该端点语义 |
| `POST /api/admin/platform-staff/invites` | `system_admin` | 平台直属成员邀请 |

- **无邮箱扫码流程复用既有端点（#3496/#3499）**：`POST /api/admin/invites/:id/bind-qr` 为 X 生成绑定码（TTL 覆盖注册）→ Bind 页 `wx.login` + `GET /auth/wx-accounts`：
  - **已有存活个人账户 Y** → 既有 `POST /api/wechat-bind/confirm` 返回 `40900 + data.needs_merge`（target=X, existing=Y；附带 `merchant_name`/`site_name`/`role_label` 或由 invite-context 提供）→ Bind 页展示「邀请加入 XX · YY」二次确认 → `POST /api/wechat-bind/merge` → IAM `wx-merge-confirm`（`allowPendingFrom=true`，`migratePassword=false`）→ X `obsolete`、Y 保留并承接组织关系；本地迁移 staff 行 + 组织昵称转 Y（#3300）→ 邀请 `accepted`；
  - **无任何绑定账户** → Bind 页**不调用 confirm**，带 token 进邀请专用简化注册页 → `POST /api/auth/invite-register` 创建基础顾客 Y（**免会员费/无证件实名**）+ 绑定 openid → 回 Bind 页重新 `wx-accounts`（已有 Y）→ 走上一条合并确认；
  - **后端兜底**：`POST /api/wechat-bind/confirm` 对「`pending_activation`+`qr_bind` 的预建邀请 X + openid 无任何存活账户」必须返回 `20000 + data:{needs_registration:true}`（不得调用 IAM 绑定 X / 不得显示绑定成功）；必须在校验阶段识别，不得先绑定 X 再回滚。PC 轮询沿用既有状态（`pending`/`needs_merge`/`merged`/`expired` 等）；成功后变 `merged`。**不新增 set-password 端点，不要求给 X 设密码**。
- **状态机（v2）**：create——`none`+有邮箱：`pending_approval →(同意) pending_activation(邮件已发) →(用户点链接并在 /setup-password 设密成功) accepted`；`none`+无邮箱：`pending_approval →(同意) pending_activation(待扫码绑定) →(管理员生成二维码→用户扫码：已有账户直接 needs_merge，或先 invite-register 建 Y 再回 Bind)→ needs_merge 确认并合并 X→Y → accepted`；`auto/manual`：`pending_approval →(同意) accepted`；invite：`pending_approval →(同意) pending →(接受) accepted`；免审批时跳过 `pending_approval`；商户拒绝 → `abandoned`；用户拒绝 → `rejected`；超时（72h）→ `expired`；`cancelled`
- **`completed` 判据（#3496/#3499）**：`none`+有邮箱以密码设置成功为准（不得仅凭 IAM `/confirm` 的 `user.activated` 早触发事件判完成）；`none`+无邮箱以合并确认成功（X→Y）为准，不要求 X 设密或激活；取消合并/关闭页面/注册中途退出保持 `pending_activation`（待扫码绑定）。
- **状态子态（`pending_activation`）**：`email` 已发邀请邮件（可重发邮件）；`qr_bind` 待扫码绑定（可生成绑定二维码；含扫码后未注册/已注册待确认合并）；由 `staff_invites.activation_channel` + `activated_at` 派生。
- **组织昵称（#3297/#3299/#3300）**：管理员指定的 `name` 作为 X 的组织昵称初值（建号时写入 `tenant_user_profiles.nickname`）；X→Y 合并时按 #3300 转移到 Y 在本商户的组织昵称，**不覆盖** Y 的 `users.name`/`users.nickname`/IAM 账户名；工作场合展示按 #3299 解析器。
- **会员费边界（#3499）**：邀请专用简化注册 `POST /api/auth/invite-register` **不收会员费**、不要求证件/实名；标准顾客注册（`POST /auth/register`、weapp 两阶段 `POST /auth/registration-sessions` + 会员费支付回调）与员工自助开顾客账户（AccountSelect「注册为顾客」/ 结算拦截「尚未注册会员」→ 标准 profile-complete）**保留会员费**；`POST /api/user/register-as-customer` 现状保留（前端暂无调用，见 #3499 偏差记录）。
- **权限**：审批/邀请 `member:invite`（cus_perm bit 30，商户管理员默认）；免审批添加 `member:add`（新增 bit 31，默认关闭，可由商户管理员授予 `site_admin`）；申请提交为网点管理员；绑定二维码生成允许 `member:invite` 或提交该申请的网点管理员（限本网点范围）
- **各级管各级**：网点解绑仅解绑本级；商户「开除」= 解绑商户级并级联解绑其全部网点；删除用户仅系统管理员
- **新建模式（v2）**：审批通过时由 tuneloop 调 IAM 建号（`password_mode=none|auto|manual`；邮箱选填），再绑定 `A:member(+customer)` / `B:member` / `C:{role}`；不再“接受时自注册”
- **姓名不丢失**：create 申请必须持久化 `name`（`staff_invites.invitee_name` 与 `request_payload.name`）；旧 `{identifier, role, note}` 导致未注册申请对象列显示 `-` 的问题在 v2 修复；缺 `name` 返回 `40002`
- **扫码微信无任何存活个人账户（无 Y）**：已定方案为 `needs_registration` → 邀请专用简化注册（免会员费/no 证件实名）创建 Y → 回 Bind 页合并；不得静默把 X 当最终账号（见 MI-01 §5.1/§6）。
- 表：`staff_invites`（#2114 增列 `kind`、`invitee_identifier`、`requested_by`、`approved_by`、`reject_reason`、`status`；v2 增 `mode`、`request_payload`、`password_mode`、`password_ciphertext`、`force_password_change`、`iam_user_id`、`activated_at`；**#3493/#3496 增/明确** `activation_channel`，`password_mode` 取 `none|auto|manual`，`status` 增 `pending_activation/abandoned`）

#### 身份前置与待提交订单契约（#2037 / #2039 / #2040 / #2041）

**证件上传**（`POST /api/user/id-photo`、admin 版）：`side=other` 时若 `id_photo_front`/`id_photo_back` 缺失 → `40902` + `data.reasons=["no_id_photo"]`（message：请先上传身份证正反面）。**`face_verified` 豁免（#3827）**：`face_verified=true` 用户因审核完成后删除导致身份证正反面已被清理，`side=other` 上传豁免正反面前置（不返回 `40902`）；未认证用户保持原规则。

> **历史兼容（historical_baseline）**：以下 #3161/#3517/#3823/#2311/#3562/#3827 段落中的「独立 second_doc 自动建批 / 删除保留类型 / 队列按 kind 分行 / 旧 action=approve|reject 直接审核」已被 2027-01-01 目标语义（本文件 `实名认证流程重整（2027-01-01 定稿，目标语义）` 小节与 `docs/cases/id-photos.md`）取代；旧条款仅作存量只读兼容记录。

**#3161/#3517 证件变更副作用**：替换或删除**已存在**的身份证正/反（`POST/DELETE /api/user/id-photo` 的 `side=front|back`、`POST/DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me` 含清空/替换，以及 `PUT /api/admin/user-management/:id`）在同一事务内置 `face_verified=false`、`face_verify_method=NULL`、`face_verified_at=NULL`，作废 `kind IS DISTINCT FROM 'second_doc'` 的 pending 人脸批次（含 `registration`/`identity`/存量空 kind，reason=`证件已变更，请重新采集`），`second_doc` pending 独立保留；写 `audit_logs`（`action=identity_invalidated`，`details.reason` ∈ `id_photo_front_changed` / `id_photo_back_changed` / `id_photo_front_deleted` / `id_photo_back_deleted`），并发系统消息「证件已变更，需重新核身」；同值重提交 no-op（不写列、不重置、不审计；管理员 PUT 仅有同值照片字段时返回 200 成功），首次上传（该侧无旧值）不算变更（无审计、无消息）。`real_name`/`id_card_no` 信息变更作废非 `second_doc` pending 人脸批次（reason=`身份信息已变更，请重新采集`）。替换或删除第二证件（`side=other`）重置 `id_photo_other_verified=false` 并在有旧值时发消息「第二证件已变更，需重新审核」；删除 `side=other` 同时拒绝 pending `second_doc`；第二证件操作永不改 `face_verified`。**#3823**：删除 `side=other`（用户与管理员）清空 `id_photo_other`/`intro_letter_url` 并置 `id_photo_other_verified=false`、拒绝 pending `second_doc`，但**保留 `id_photo_other_type`**（用户主动选择的类型在删除照片后仍有效，重选/重进页面仍预填，仅 Picker 主动更改时由 `PUT /api/users/me` 更新）；`kind=second_doc` 审核驳回保留用户类型以派生 `rejected` 状态与审核快照（**#3827 审核完成删除优先**：approve/reject 均删除 `id_photo_other` 存储对象与列值，不再保留照片文件，仅保留类型/驳回原因/`media_purge` 摘要），移动端展示层按状态隐藏旧缩略图并显示失效提示。派生（#3517/#3827）：`face_verified=true` → `verified` 优先（不依赖证件照存在）；最新有效人脸批次为真实 `rejected` → `rejected` + 原因；其余才按 `id_photo_front`/`id_photo_back` 任一缺失 → `none`；上述两种作废 reason 的 `rejected` 批次不参与最新人脸批次派生（视为无有效批次）；`PUT /api/admin/user-management/:id` 纳入同一入口规则。

**#3561 有未归还乐器禁止删除/清空**：未归还订单状态集唯一为 `in_lease` / `returning` / `expired`（`in_lease` 在租、`expired` 逾期未归还、`returning` 已发起归还但尚未验收；`reserved`/`paid`/`pending_shipment`/`in_transit`/`shipped` 尚未签收起租、`returned` 已归还、`completed`/`cancelled`/`deposit_refunding`/`damage_appealing`/`pending_damage_response`/`transferred` 均已归还/结算/终态，不拦）。命中该状态集时 `DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`（`side=front|back|other`）以及 `PUT /api/users/me`、`PUT /api/admin/user-management/:id` 清空已有 `id_photo_front`/`id_photo_back`（`next==""` 且当前非空；替换为新图不拦）统一返回 HTTP `409` + `code=40900` + `message=「您有乐器未归还，不允许删除」`，且守卫先于任何物理文件删除、DB 写入、审计、通知（零副作用）；`side=front|back` 删除旧值非空时在同一事务内重置 `face_verified=false`/`face_verify_method=NULL`/`face_verified_at=NULL` 并拒绝 pending 非 `second_doc` 批次（`registration`/`identity`，reason=`证件已变更，请重新采集`），仅删正面或反面同样撤回全部 pending 申请；`side=other` 删除在同一事务内清空 `id_photo_other`/`intro_letter_url`、`id_photo_other_verified=false`，**保留 `id_photo_other_type`（#3823）**，并拒绝 pending `second_doc` 批次（reason=`second document deleted`，失败显式 5xx 回滚，不残留审核队列行），不改 `face_verified`；物理文件删除在事务提交后 best-effort 执行。`GET /api/users/me` 返回 `has_unreturned_rental` bool（复用同一状态集/谓词；查询失败降级为 `false` 不阻断资料读取）。

**审核端（#3562 恢复类型选择，取代 #3162 类型退役口径）**: 第二证件类型由**用户提交**（`student | teacher | work | other`）并持久化到 `users.id_photo_other_type`；`kind=second_doc` 的 approve/reject **不要求也不采用**请求体 `second_doc_type`（旧客户端字段接受并忽略，不改用户类型），只写 `id_photo_other_verified=true`/批次状态；审计快照在用户类型非空时记录 `second_doc_type`（历史空类型省略该键，不阻塞审核）。审核队列条目的 `id_photo_other_type` 返回用户本次提交所选类型（历史为空返回空串），PC 审核页只读展示。介绍信 `intro_letter_url` 仍维持退役只读（不回归 `40912 no_intro_letter`）。

> **#2311 审核分离（历史兼容，已被 2027-01-01 合并认证会话取代）**：`kind=registration` 的旧式审核只写实名；目标语义见 `实名认证流程重整（2027-01-01 定稿，目标语义）`——显式提交创建唯一合并认证会话，同用户至多一个 pending，删除第二证件清除类型与照片。

**实名认证流程重整（2027-01-01 定稿，目标语义）**（唯一权威，冲突时以 `docs/cases/id-photos.md` 同名新章节为准）:

> **媒体留存权威口径（2027-01-03 Owner 确认，覆盖本文所有 #3827 审核后删除证件照的旧条款）**：审核通过后身份证正反面/第二证件照保留在用户当前材料与存储中，不删除；保留至账户注销或实名失效后 3 年（失效/注销后进入受限归档，到期删除/匿名化）；自拍照片/动态视频等 `face_capture` 原始素材在人工审核完成后即刻删除（零宽限期），仅保留审核结论/摘要元数据。审核拒绝/删除/替换时当前有效证件照失效并进入 3 年归档，不即时物理删除。

- `GET /api/users/me` 新增五场景字段：`identity_scenario`（1=证件照不齐 / 2=身份证未认证 / 3=仅第二证件照未提交 / 4=仅第二证件照未认证 / 5=完成认证）、`identity_scenario_substate`（`""|2a|2b|2c`）、`identity_scenario_copy`；保留 `id_verify_status`/`id_photo_other_status` 兼容。五场景判定优先级命中即停；`#3827` 审核后媒体清理不使 `face_verified=true` 回退，第二证件审核通过快照同样保持。
- 租赁门禁：场景 1/2 禁止所有新租赁（`40310 need_identity`，`data.reasons` 含 `no_id_photo`/`not_verified`/`id_review_pending`/`id_review_rejected`，2b 文案「实名认证审核中，请等待审核通过后再下单」）；场景 3/4 放行完整押金，但零押金/差额押金禁止（场景 3 缺少第二证件照；场景 4 pending 文案「第二证件照审核中，请等待审核通过」、rejected 文案「第二证件照审核未通过，请重新提交」，**不得写「未提供」**）；场景 5 全部放行。
- 上传/提交分离：`POST /api/user/id-photo` 只保存草稿（`side=other` 仅 `face_verified=true` 时自动创建唯一 `second_doc` pending 会话）；`POST /api/user/face-capture` 创建/追加只写/复用 `status='draft'` 批次，不产生 pending；新增 `userOptionalAuth.POST("/user/identity/submit", SubmitIdentityReview)` 显式提交，校验身份证正反面与 draft 人脸素材，单事务取消旧 pending 并创建唯一合并认证会话 `kind=registration` + `includes_second_doc`，返回 `{batch_id,status:"pending_review",includes_second_doc,scenario:2,scenario_substate:"2b"}`；已认证返回 `40903`，缺材料 `40002`，唯一约束冲突 `40900`。
- 合并审核会话队列：`GET /api/admin/face-review/queue` 每用户一行 pending 会话；新增 `includes_second_doc`、`second_doc_type`、`second_doc_type_label`、`review_target`（`身份证和【第二证件类型名称】` / `身份证` / 第二证件类型），`id_photos` 按会话包含内容返回；删除第二证件后会话降级为身份证-only，`review_target` 变为「身份证」。
- 审核会话 Token CAS：新增 `authRequired.POST("/admin/face-review/:batchId/open", FaceReviewHandler.OpenSession)` 返回一次性随机 `session_token`（32 字节 hex，服务端只存 sha256，绑定 user_id + batch_id + reviewer_id，TTL 15 分钟，打开即覆写旧 Token，明文不落库/日志）。确认改造 `POST /api/admin/face-review/:batchId`，请求体 `{session_token, primary:{decision:"accepted"|"rejected",...}, second_doc?:{decision:"accepted"|"rejected"|"retained", reject_code?, reason?}, name_matches_id_card}`；事务内第一条写为条件更新 `UPDATE face_capture_batches SET review_session_token_hash=NULL, review_session_expires_at=NULL WHERE id=? AND user_id=? AND status='pending' AND review_session_token_hash=? AND review_session_expires_at > now()`，`RowsAffected` 必须恰为 1，否则回滚返回 HTTP 409 + `code=40904` + `message="证件材料已变化或审核会话已被其他窗口接管，请刷新后重试"` + `data.reasons=["review_session_stale"]`，零写入。Token 在用户/管理员删除或替换证件照、重新提交/身份信息变更、另一窗口打开覆写、过期、确认成功时清除/失效。取消仅清前端本地 Token，不提供释放接口。
- 结果矩阵（服务端唯一权威）：身份证接受 + 第二证件接受 → 双认证/场景5；接受 + 第二证件拒绝 → 身份证通过、第二证件照失效并归档 3 年（当前有效材料移除）、场景3；接受 + 无第二证件 → 场景3；身份证拒绝 + 保留 → 身份证照失效并归档 3 年、第二证件照保留未认证、删除本次人脸/自拍、场景1；拒绝 + 第二证件拒绝 → 身份证照与第二证件照均失效并归档 3 年、删除本次人脸/自拍、场景1；拒绝 + 无第二证件 → 身份证照失效并归档 3 年、删除本次人脸/自拍、场景1。拒绝理由沿用身份证 5 类与第二证件 2 类；人工审核完成后仅即刻删除自拍/视频，审核通过保留证件照；写审计/通知，审核后快照字段不因照片清理回退。
- 删除/替换/审核中级联：统一 helper 覆盖 `POST/DELETE /api/user/id-photo`、admin 上传/删除、`PUT /api/users/me`、`PUT /api/admin/user-management/:id`、`POST /api/user/face-capture` 与显式提交。删除/替换/拒绝主证件 → `face_verified=false`、`id_photo_other_verified=false`（保留第二证件照未认证）、取消会话、清 Token、删人脸/自拍、审计/通知；合并审核中删除第二证件 → 降级身份证-only、保留人脸/主照、清 Token；仅第二证件审核中删除第二证件 → 取消会话；场景 5 删除第二证件清除照片**与类型**→场景 3；`#3561` 未归还租赁删除身份证照仍返回 409/40900 零副作用。
- 存量迁移：`20270102001_identity_review_merged_3876` 新增会话/Token/行级决策列，归一化旧 `registration`/`identity`/`second_doc` pending 并写审计，修复 `id_photo_other_verified=true` 违例（保留 #3827 审核后清理快照合法行），替换唯一索引为 `(user_id) WHERE status='pending'`；启动 `NormalizeIdentityReviewSessions` 幂等重放并发送通知，失败 FATAL。
- 错误码：`40002` 参数/材料/理由校验失败，`40903` 已完成实名认证，`40904` 审核会话失效（统一文案见上），`40900` 唯一冲突/材料冲突。**#3876** 合并审核会话/Token CAS/行级决策与 **#3887** 已认证且旧列空重新上传必须触发实名失效语义保持。

**创建订单**（`POST /api/user/orders`、`/user/orders/batch`）：新增前置校验 →
- 缺证件照 / `face_verified=false` → `40310 need_identity`，`data.reasons: ["no_id_photo" | "not_verified"]`
- 差额档（`reduced`，仅该档位）第二证件未审核 → `403` + `40313 second_doc_not_verified` + `data.reasons=["second_doc_not_verified"]`（#3161）；顺序固定：`40310` 先于 `40313`，`40313` 先于担保人校验 `40002`；`zero` 档的 `40301` 由 #3171 登记，本码不用于零押金档
- **前端行为约束（#3004）**：前端**不得**因 `40310` 触发全局跳转（禁止 `navigation.redirect` 到核身页）；`request()` 必须抛出携带 `code=40310` 与 `data.reasons` 的 Error（禁止返回 `[]` 等静默吞错形态），`apiFetch()` 原样返回该响应；调用点必须以**可关闭对话框**处理，并保留 `pending_orders` 暂存（`#3005`）；`40313` 同样以可关闭对话框展示后端原文，不新增全局跳转
- 免押叠加校验仍为 `40301`（与 40310 并存，40310 先于 40301）
- **待补缴/逾期义务门禁（#3710）**：`POST /api/user/orders` 与 `POST /api/user/orders/batch` 在身份校验后、任何写入前调用统一义务谓词 `services.ListPendingObligations`（仅 `payment_shortfall` pending 与 `overdue_order` 两类）；命中返回 HTTP `409` + `code=40922` + `data={"reason":"pending_obligations","count":N,"items":[{"type":"payment_shortfall|overdue_order","order_id","order_no","amount","status","end_date"}]}`，零写入；查询失败 fail-closed 返回 500/50000。`renewal`/`damage`/`loss`/`repair`/普通未支付 pending 不纳入。

**待提交订单 `pending_orders`**（`userOptionalAuth`，仅本人）
| 方法 | 路径 | 说明 |
|------|------|------|
| POST | `/api/user/pending-orders` | 写/更新缓存（body=下单表单 payload）；每用户上限 5，超出替换最旧 |
| GET | `/api/user/pending-orders` | 本人 pending 列表（含 payload） |
| DELETE | `/api/user/pending-orders/:id` | 放弃（status→abandoned） |

- POST 请求体：`{ "payload": <下单表单对象> }`（与 `POST /api/orders` 的 body 一致）；响应 `20100 { data: { id } }`
- 列表项含 `payload`、`created_at`，用于前端回填续提

**续提（回跳结算，前端契约）**：`GET /checkout?id=<instrument_id>&resume_pending=<pending_id>`
- 结算页按 `resume_pending` 拉取 `GET /api/user/pending-orders` 取回 payload，回填 `rent_days` / `discount_code`
- **可租校验**：乐器 `stock_status !== 'available'`（已被他人租出）→ 提示「暂存订单已失效」并 `DELETE` 该 pending
- 提交成功后 `DELETE` 该 pending（status→submitted 侧清理）

状态：`pending → submitted`（提交成功） / `pending → abandoned`（用户放弃）

#### 删除语义（D4）

- **网点移除成员**：IAM `BindUser action=unbind`（单 relation）
- **商户删除**：级联解绑商户 + 下属网点成员 relation（用户记录保留）
- **标记删除**：beaconiam `DELETE /api/v1/users/:id`（`DeactivateUser`）——status→inactive + 停用全部 relation + 吊销 token；用户记录保留，可重新加回

#### 账密登录多上下文响应（#3565）

`POST /api/auth/login` 转发 IAM password grant。当 IAM 判定用户存在多个可登录上下文（多个非 `member` active 组织关系，或组织关系 + `customer` 功能角色）时，响应不再直接发放 token，而是：

```json
{
  "code": 20000,
  "data": {
    "needs_context_selection": true,
    "user_id": "uuid",
    "exchange_token": "single-use-exchange-token",
    "contexts": [
      { "type": "org", "org_id": "uuid", "org_name": "卡丹萨西铁营", "role": "STAFF", "functional_roles": ["site_member"], "label": "卡丹萨西铁营", "rank": 0, "role_badges": ["员工"] },
      { "type": "customer", "label": "顾客", "rank": 1, "role_badges": ["顾客"] }
    ]
  }
}
```

- **不返回** `access_token`、**不写** auth cookie；`exchange_token` 为一次性凭证（IAM TTL 5 分钟，消费即失效）。
- `contexts` 与 `GET /api/auth/wx-accounts` 同源：经 #3243 展示契约（label 消歧、组织在前/顾客最后、`rank`、`role_badges`）富化。
- 单上下文/单组织仍返回既有 `{access_token, refresh_token, expires_in, token_type}` 响应并设置 cookie。
- 登录标识：`identifier` 支持用户名 / 邮箱 / 11 位手机号（邮箱/用户名大小写不敏感；手机号接受 `+86`/`86` 前缀）。非 11 位纯数字（如 `456789`）不是手机号，按未知用户名处理（`40006` 用户名或密码错误）。
- `PostRegister` 自动登录遇到 selection 响应时内部选择 `customer` 上下文，失败则返回 `500/50000`，禁止以空 token 继续写 cookie。
- **空 token 守卫（#3601）**：当 IAM 对账密登录返回 `200` 但响应既不是 `needs_context_selection` 又缺少 `access_token`（异常/版本不匹配）时，登录接口返回 `502 / 50001`「登录服务暂不可用，请稍后重试」，**不写** auth cookie、**不返回**空 token（与 `PostRegister` 既有空 token 守卫对称）。
- **登录点派生权威（#3601）**：`member` 类型的零权限影子组织关系**不是登录点**（不进入 `contexts[]`）；例如 `linwx1978@163.com` 正确显示 3 个组织 + 顾客 = 4 个登录点。

### 2.2b 账密上下文选择与切换（#3565）

#### `POST /api/auth/login-select`

**tuneloop 端点**：登录点选择（`userOptionalAuth` 组；经 `backend/handlers/auth_login_contexts_3565.go::PostLoginSelect`）

**Body**：
```json
{ "exchange_token": "single-use-exchange-token", "context": "uuid | customer" }
```
- `context` 必填（缺失 → `400 / 40002`）。
- **exchange_token 模式**：携带 `exchange_token` 时转发 IAM password-login-select 端点，消费一次性凭证并按所选上下文签发 token；不要求登录态。
- **已登录切换模式**：未携带 `exchange_token` 时要求当前请求已登录（`40104`），从 `Authorization: Bearer` / `token` cookie 取令牌，转发 IAM select-org 端点：组织上下文传 `{org_id}`；顾客上下文传 `{context:"customer", client_id:<IAM_NAMESPACE>_wechat}`（仅 `app_type=wechat` client 允许顾客上下文）。
- **H5 复用既有端点（#3792）**：H5 个人中心与 `/account-select` 复用本端点的已登录 bearer 模式切换登录点（body `{context}`、`apiFetch` 自动带 `Authorization: Bearer <token>`）；不新增端点、字段或错误码；H5 无 `exchange_token` 模式入口。
- 成功：`200 / 20000`，`data` 为 token 响应（`access_token`/`refresh_token`/`token_type`/`expires_in`），并设置 auth cookie。
- 失败映射（不回显上游原文）：
  - 过期/已用 `exchange_token` → `401 / 40110`「登录凭证已过期，请重新登录」
  - 非成员/无权（`not a member of this organization` / `not a customer`）→ `403 / 40303`「无权选择该登录点」
  - 匿名无令牌 → `401 / 40104`
  - 上游异常/传输失败 → `502 / 50001`「登录服务暂不可用，请稍后重试」

#### `GET /api/auth/login-contexts`

**tuneloop 端点**：登录上下文查询（`userOptionalAuth` 组；经 `backend/handlers/auth_login_contexts_3565.go::LoginContexts`）

- 要求已登录（匿名 → `401 / 40104`），转发 `Authorization: Bearer <token>` 到 IAM login-contexts 端点。
- 成功：`200 / 20000`：
```json
{
  "code": 20000,
  "data": {
    "user_id": "uuid",
    "contexts": [
      { "type": "org", "org_id": "uuid", "org_name": "卡丹萨西铁营", "role": "STAFF", "functional_roles": ["site_member"], "label": "卡丹萨西铁营", "merchant_name": "卡丹萨", "site_name": "卡丹萨西铁营", "rank": 0, "role_badges": ["员工"] },
      { "type": "customer", "label": "顾客", "rank": 1, "role_badges": ["顾客"] }
    ]
  }
}
```
- contexts 复用与微信上下文列表相同的 #3243 展示契约（`loginContextsPayload3565` → `finalizeWxIdentityResponse` → `wxIdentityContextsJSON`），不另写第二套 label/排序逻辑。
- 上游错误按 `login-select` 同一映射（无权 `403/40303`、上游异常 `502/50001`）。
- **H5 复用既有端点（#3792）**：H5 个人中心（入口门槛 `contexts.length > 1`）与 `/account-select` 直接以 Bearer 调用本端点，复用 `contexts[].label` / `role_badges` / `rank`；不新增请求/响应字段或端点。

---

### 2.3 Token 刷新

**接口**: `POST /api/auth/refresh`

**请求 Body**:
```json
{
  "refresh_token": "eyJhbGc..."
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "access_token": "eyJhbGc...",
    "refresh_token": "eyJhbGc...",
    "expires_in": 2592000
  }
}
```

> **Cookie（#2181）**：刷新成功同样**续期** `token` / `refresh_token` cookie（与 §2.1 回调一致），使 cookie 生命周期与 token 同步——修复旧实现下 cookie 到期后依赖 cookie 的请求（如上传）恒 401 的问题。

**PC 静置超时（#2456）**：**只有 PC OAuth 回调**（`/api/auth/callback`，`client_type` 非 `wx`/`wechat`/`mobile`）写入 `pc_sessions`（`refresh_hash = sha256(refresh_token)`、`last_activity_at TIMESTAMPTZ`）。
账密登录 `/api/auth/login`（唯一调用方是小程序）与 H5/小程序通道**均不登记**。`/api/auth/refresh` 若命中本表行且 `now - last_activity_at > PC_IDLE_TIMEOUT_MINUTES`（默认 60，`0` 禁用），**在调用 IAM 之前**拒绝续期：

```json
{ "code": 40110, "message": "登录已超时，请重新登录" }
```

HTTP 401。H5（`client_type=wx`）与小程序 `/api/auth/wx-login` 令牌没有 `pc_sessions` 行，因此续期语义保持既有 7 天行为不变。

---

### 2.3a PC 活动上报（#2456）

**接口**: `POST /api/auth/pc-activity`（需登录，`authRequired`）

**请求 Body**: 无（身份取自 Bearer token 的 `sub`）

**响应**:
```json
{ "code": 20000, "data": { "updated": 1 } }
```

- 只在前台**显式用户交互**时上报（PC 前端 `utils/pcSession.startActivityTracking` 按 60s 节流）；后台轮询不计活动，否则 idle 永不触发。
- **续期不前移活动时间**：`POST /api/auth/refresh` 成功不会 touch `last_activity_at`；只有本接口能前移（否则 60s 轮询续期会把会话永久保活）。
- 服务端再按 60s 节流：仅当该 `iam_sub` 的 `last_activity_at <= now-60s` 时写入；只更新调用者自己的会话。
- 无 token → HTTP 401（`code 40104`）。

---


### 2.4 用户信息

**接口**: `GET /api/auth/profile`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "sub": "uuid-user-id",
    "tenant_id": "tenant-001",
    "org_id": "org-001",
    "phone": "138****8888",
    "email": "user@example.com",
    "credit_score": 750,
    "deposit_mode": "free" // free | standard
  }
}
```

---

#### 2.4.1 当前用户资料（`GET/PUT /api/users/me`）

**GET**：返回当前登录用户的本地资料（`username` / `name` / `nickname` / `phone` / `email` 等），并返回 `needs_credentials`：
- 仅员工上下文（`GetBusinessRole != customer`，含员工/合并后员工）按以下规则返回；**纯顾客恒为 `false`**（#3546，即使 `username` 为空或仍等于手机号）；
- `needs_credentials=true`：员工上下文下 `username` 为空或仍等于手机号（微信自助注册的自动形态）；
- `needs_credentials=false`：员工已设置独立用户名，或当前为纯顾客上下文。

`PUT /api/users/me` 与 `POST /api/wechat-bind/merge` 响应中的 `needs_credentials` 语义不变（#2446 主链路保持，仅收口 `GET /api/users/me` 的暴露面，#3546）。

**GET 组织上下文字段（#2449 / #2117 / #2502）**：

| 字段 | 类型 | 说明 |
|---|---|---|
| `site_id` / `site_name` | string | 员工上下文按 JWT `oid` 解析 `sites.name`（#2449）；顾客上下文不返回 |
| `tenant_name` | string | 员工上下文按**组织锚链**解析 `merchants.name`（#2734，替代 #2117 的「只按 JWT `tid`」口径）：依次用 JWT `tid`/`oid`、`users.tenant_id`、所属站点 `sites.tenant_id`/`org_id` 匹配 `merchants.org_id`，再匹配**唯一**的 `merchants.tenant_id`；同一租户对应多个商户（歧义）不解析；员工上下文取不到时为 `""`；顾客上下文不返回 |

> **为什么不是「按 `tenant_id` 查」**：`merchants.tenant_id` 是**平台级 IAM 租户**，可被多个商户共享；本地业务租户维度是 `merchants.org_id`（商户组织锚），`sites.tenant_id` = 商户 org、`sites.org_id` = 网点组织。组织级登录的 JWT `tid` 是所选组织自身（网点组织），按 `tenant_id` 恒查不到，且共享租户下会取到**他人商户名**（#2734）。解析器唯一实现：`backend/handlers/merchant_name_resolve.go`。

移动端「我的」身份徽标据此渲染 `商户名 · 网点名 · 职位`（`docs/spec/ui/ui.md` §2.5a，#2502）；前端不得自行查询 `sites`/`merchants` 拼装组织名。

**GET 实名认证派生字段（#3486）**：

| 字段 | 类型 | 说明 |
|---|---|---|
| `id_verify_status` | string | 五态 `none` / `uploaded` / `pending_review` / `verified` / `rejected`，唯一派生实现 `deriveIdVerifyStatusAndReason`（`backend/handlers/face_verify_status.go`）；**#3827 派生优先级**：`face_verified=true` → `verified`（不依赖 `id_photo_front`/`id_photo_back` 是否仍存在——审核完成后媒体清理仍保持已认证）→ 最新有效人脸批次为真实 `rejected`（非自动作废 reason）→ `rejected` + 原原因（即使照片已清理，保证驳回原因/重传入口不丢失）→ 其余按 `id_photo_front`/`id_photo_back` 任一缺失 → `none`、双面齐待审/待采集派生；只由最新**人脸**批次派生，`kind=second_doc` 批次不参与（#3314），`kind=identity` 不参与派生（#3836，历史证件复审批次），被自动作废 reason（`证件已变更，请重新采集` / `身份信息已变更，请重新采集`）的 rejected 批次不参与派生；#3836：存在最近 `identity_invalidated` 审计时仅接受 `submitted_at` 晚于该失效时间的人脸批次，旧批次（含失效前 `approved` / `rejected` / `pending`）不参与派生；主证件替换/删除后双面齐派生 `uploaded`、缺面派生 `none`，直到新的 `POST /api/user/face-capture` 批次提交 |
| `id_verify_reject_reason` | string | 仅 `id_verify_status=rejected` 时为最新**人脸**批次的 `reject_reason` 去除首尾空白；其它状态恒为 `""`（不泄漏旧原因）；`second_doc` 与 `kind=identity` 批次不参与，且忽略最近 `identity_invalidated` 之前的旧批次（#3836 同 `id_verify_status` 谓词）；**#3827**：审核完成后媒体已清理的真实驳回仍返回 `rejected` + 原原因（不因证照被删退化 `none`）；兼容新增字段，旧客户端忽略 |
| `identity_scenario` | int | 2027-01-01 五场景派生（1..5），优先级命中即停；详见「实名认证流程重整（2027-01-01 定稿，目标语义）」 |
| `identity_scenario_substate` | string | 场景 2 子态：`2a` 已上传未提交人脸 / `2b` 待审核 / `2c` 驳回；其它场景为空串 |
| `identity_scenario_copy` | string | 前端统一文案键（五场景） |
| `id_photo_other_status` | string | #3518：第二证件审核状态 `none`（无照片）/ `pending`（最新 second_doc 批次待审）/ `approved`（`id_photo_other_verified=true`）/ `rejected`（最新 second_doc 批次驳回）/ `unverified`（无可用批次）；由 `deriveSecondDocStatusAndReason` 派生，与 `id_verify_status` 五态严格独立，不改变五态；**#3827 优先级**：`id_photo_other_verified=true` → `approved`（照片已清理仍保持）→ 最新 `second_doc` 真实驳回 → `rejected` + 原因（即使 `id_photo_other` 已清空）→ 其余按空照片 → `none` / pending 等；#3562：第二证件类型恢复必选，`GET /api/users/me` 返回 `id_photo_other_type` 当前值（历史空值可为 null） |
| `id_photo_other_reject_reason` | string | #3518：仅 `id_photo_other_status=rejected` 时为最新 `second_doc` 批次 `reject_reason` 去除首尾空白；其它状态恒为 `""`；兼容新增字段，旧客户端忽略；不得重新引入类型写入 |
| `identity_invalidated_at` | string/null | #3161：最近一次第一证件变更/删除导致的实名失效时间（RFC3339）；仅未实名用户查询/返回，已实名用户或从未核身用户恒为 `null` |
| `identity_invalidation_reason` | string/null | #3161：失效原因（`id_photo_front_changed` / `id_photo_back_changed` / `id_photo_front_deleted` / `id_photo_back_deleted`）；无失效记录时为 `null` |
| `has_unreturned_rental` | bool | #3561：是否存在未归还租赁订单（状态 `in_lease` / `returning` / `expired`）；编辑资料据此提示「您有乐器未归还，不允许删除」；后端删除/清空入口仍 fail-closed 校验 |

> **示例（#3161）**：未实名且证件已变更 `GET /api/users/me` 返回 `id_verify_status` 非 `verified`、`identity_invalidated_at: "2026-12-07T10:00:00Z"`、`identity_invalidation_reason: "id_photo_back_changed"`；已实名未变更用户两字段均为 `null`。前端据此区分「从未核身」与「证件已变更」。

**PUT**：当前用户修改本人资料。新增/明确的字段：

| 字段 | 类型 | 说明 |
|---|---|---|
| `username` | string | 4–32 位字母、数字、下划线；调用 IAM `PUT /users/:id` 并同步本地 `users.username`；命名空间内冲突 → `40900`「用户名已被占用，请换一个」 |
| `password` | string | ≥8 位且含大写/小写/数字；IAM 更新后 bump `token_version`，响应 `data.relogin=true`，客户端必须重新登录 |
| `name` / `nickname` / `phone` / `email` | string | 兼容既有资料更新；`email` 变更仍走 IAM 确认邮件 |
| `id_photo_other_type` | string | **#3562 恢复必选校验**：提供时 trim；非空且非 `student/teacher/work/other` → `40002`（`id_photo_other_type 需为 student/teacher/work/other`）；用户已有 `id_photo_other` 且提交值为空（试图清空类型）→ `40002`（无类型不可保存）；`id_photo_other_verified=true` 且新值 != 当前值 → `40903`（`第二证件类型已认证，用户不可修改`）；未认证时实际变化写 `users.id_photo_other_type` 并在响应 `data.id_photo_other_type` 回显；无照片时允许空值/未提交，也允许仅更新合法 `id_photo_other_type`（#3823：删除后 Picker 保留类型，用户主动切换类型可持久化） |
| `expect_iam_sub` | string | **目标身份声明（#2992）**：写入主体应等于该 IAM user id。仅当请求**写凭据**（`username` 或 `password` 非空）时校验；与会话 JWT `sub` 不一致 → `403` + `40304`（中文「当前登录的账号不是目标账号，请重新登录后再设置」），**不调用 IAM、不写本地**，只落 `audit_logs`（`action=user.credentials_identity_mismatch`）。省略该字段时按既有单会话语义执行（兼容旧客户端）；纯资料更新（姓名/昵称/证件等）不受该字段影响 |

**响应**：`{code:20000, data:{status:"success", relogin?:true, username?:string, needs_credentials?:boolean}}`。
**错误**：
- `40002` 用户名格式/密码规则；
- `40104` 未登录；
- `40304` `expect_iam_sub` 与当前会话主体不一致（凭据写入被拒，需重新登录；不可重试）；
- `40900` 凭据冲突，`message` 按字段中文化：`username` →「用户名已被占用，请换一个」、`email` →「邮箱已被占用，请换一个」、`phone` →「手机号已被占用，请换一个」、其它 409 →「资料与已有账号冲突，请检查用户名/邮箱/手机号」（不向前端透传 IAM 英文原文）。

#### 2.4.2 顾客自助注销（`POST /api/user/account/cancel`，#3168）

**接口**: `POST /api/user/account/cancel`（登记在 `userOptionalAuth` 组：顾客无 `tid`/`oid` 也可调用）

**语义**：立即生效、不可恢复。服务端依次执行「只读前置校验（订单 → 账单 → 可选确认文本 → 可选密码）→ **唯一一次** IAM 写与终态复核 → 本地事务（软删 `users.deleted_at` + `users.status='deleted'` + 作废 `pending` 核身批次 + 审计）」，任一前置失败**零写入**。

那一次 IAM 写是 `PUT /api/v1/users/:id`，同时完成三件事：终态 `status=deleted`、解绑全部微信绑定（空 `wx_openid`）、`token_version` 自增（随机密码触发 `SetPassword` → `BumpTokenVersion`，使旧 access/refresh token 立即失效）。**不使用** `DELETE /api/v1/users/:id`——该接口会写 `inactive + mark_deleted`（可被下次微信登录复活）并覆盖终态。

**请求 Body**:
```json
{}
```
`confirm_text` 与 `password` 均为可选字段（兼容旧客户端）；空请求 `{}` 可直接注销。

| 字段 | 类型 | 说明 |
|---|---|---|
| `confirm_text` | string | **可选**；缺省或空不阻断。非空时仍必须等于「注销账号」（二次确认文本），不匹配返回 `40002` |
| `password` | string | **可选（所有账户均可不填）**；非空时走 IAM 密码登录校验（错误密码 `40923`、IAM 锁定 `42300`、频控 `42900`）。无微信绑定账户不再要求必填密码 |

**成功响应（HTTP 200）**:
```json
{
  "code": 20000,
  "data": {
    "user_id": "uuid-user-id",
    "cancelled_at": "2026-12-07T12:34:56Z",
    "wx_unbound": true,
    "face_batches_rejected": 1,
    "token_revoked": true
  }
}
```

`token_revoked` 恒为 `true`：终态写携带随机密码，IAM 因此自增 `token_version`，旧 access token 在下一个请求即被 `40107`/`40106` 拒绝。响应中**没有**任何「清理状态」字段——注销只有一次终态写，不存在后续清理步骤，保留恒为 pending 的清理字段即是假成功。

**错误码**:

| 场景 | HTTP | code | data |
|---|---|---|---|
| 未登录 | 401 | `40104` | `{message}` |
| 员工上下文（`IsStaffContext`） | 403 | `40303` | `{message:"员工账户不支持自助注销，请联系管理员处理"}` |
| 请求体不可解析 / `confirm_text` 非空且不等于「注销账号」 | 400 | `40002` | `{message}`（中文契约文案） |
| 存在进行中订单 | 409 | `40921` | `{reason:"active_orders", count, orders:[{id, order_no, status}]}` |
| 存在未结清账单 | 409 | `40922` | `{reason:"unsettled_bills", count, items:[{type, order_id, amount, status}]}` |
| 密码连续失败达阈值（凭据频控，见 §2.4.3） | 429 | `42900` | `{reason:"too_many_attempts", dimension:"account"\|"ip", retry_after_seconds}`，并发 `Retry-After` 头 |
| 账号在 IAM 侧处于锁定窗口（密码授权返回 423，见 §2.4.4） | 423 | `42300` | `{reason:"account_locked", retry_after_seconds}`，并发 `Retry-After` 头 |
| 二次确认失败（密码不正确） | 409 | `40923` | `{message:"注销确认失败，请重新输入密码"}` |
| IAM 拒绝终止（`403` 无活跃组织关系 / `404`，**不可重试**） | 409 | `40924` | `{reason:"iam_forbidden", message:"注销需要人工协助，请联系客服处理"}` |
| IAM 终态写入失败或写后复核未达终态（本地零变更，可重试） | 502 | `50000` | `{message:"注销失败，请稍后再试"}` |
| IAM 终态成功但本地提交失败（含 `RowsAffected != 1`） | 500 | `50000` | `{message:"注销未完成，请联系客服处理"}` |

员工上下文统一为 `403` + `40303` + `{message:"员工账户不支持自助注销，请联系管理员处理"}`（员工注销仍走 PC 管理后台批量删除）。

**`40921` 进行中订单状态集**（11 个，与 `models.OrderStatus*` 逐字对应）：
`reserved`、`paid`、`pending_shipment`、`in_transit`、`shipped`、`in_lease`、`returning`、`returned`、`deposit_refunding`、`damage_appealing`、`pending_damage_response`。
终态 `completed` / `cancelled` / `expired` / `transferred` **不阻塞**。

**`40922` 未结清账单来源**（不设时限；#3710 统一义务 + 在途退款合并计数）：
- `order_payment_records`：`order_type='payment_shortfall' AND status='pending'` 且按 `orders.user_id` 关联本人（不按 `order_payment_records.user_id`，覆盖历史 IAM-sub/local-id 混存）→ `items[].type="payment_shortfall"`（`amount` 为记录金额，单位分）；历史残留（后续 paid/closed 记录、结算 `net_cash_cents>=0` 或 cancelled/transferred）由统一 reaper 关闭后不暴露；旧 `renewal` pending 欠款不再纳入；
- `orders`：`status='expired'` 或 `status='in_lease' AND end_date < 今天` → `items[].type="overdue_order"`（`amount=0`、`status="expired"`、含 `end_date`）；
- `settlements`：本人订单且 `refund_status='pending'` → `items[].type="settlement_refund"`（`amount` = 落库列 `settlements.cash_refundable`（实际现金净退款），单位分）。

统一义务查询失败时 fail-closed（500/50000，不执行注销/下单写入）；`count = len(items)`。

`count = len(items)`。

**注销后行为**：旧 token 在下一个请求被中间件拦为 `40106`（IAM `status=deleted`）；微信绑定已清零，重新登录按全新用户注册处理（端到端「同手机/邮箱/用户名重新注册成功」依赖 IAM 侧 `CreateUser` 唯一性收口，见 HiJohns/beaconiam#530）。

**已知限制**：IAM `user_org_relations.is_active` 仍为 `true`（成员列表展示侧残留，不构成登录或复活通道），收敛单 HiJohns/beaconiam#531；没有任何组织关系的账户在当前 IAM 下会因 `403 user not in scope` 返回 `40924`，需人工处置。

#### 2.4.3 凭据尝试频控（`POST /api/auth/login` 与注销二次确认共用口径，#3214）

全仓只有两个入口用 password grant 校验用户密码：`POST /api/auth/login`（账密登录）与本节注销端点的密码二次确认。二者共用同一套**进程内**失败计数，避免攻击者在一个端点免费试错后再打另一个端点。

**响应**（被限流时；两个端点一致）：

```
HTTP/1.1 429 Too Many Requests
Retry-After: <整数秒>

{"code":42900,"message":"操作过于频繁，请稍后再试",
 "data":{"reason":"too_many_attempts","dimension":"account"|"ip","retry_after_seconds":<整数秒，>=1>}}
```

- `dimension` 是**首先**触发的维度（先判账号，再判 IP）。
- 被限流时**不调用 IAM**（登录不发密码授权请求、注销不调 `VerifyPassword`），本地 DB 写 0 次、审计 0 行。
- 不复用 `40923`：`40923` 的语义是「密码不正确，可立即重试」，与「必须等待」互斥。
- 注销端点的位置：可选 `confirm_text` 校验与 `40921`/`40922` 业务阻断**之后**（业务阻断保持优先），且**仅当请求携带非空 `password`** 时参与频控——无密码提交（`{}`，含微信绑定/小程序登录账户）不消耗额度。

**计数口径**：

| 维度 | 键 | 计数时机 | 清零 |
|---|---|---|---|
| 账号 | `acct:sha256(lower(trim(identifier)))`，identifier = 实际送进 IAM 密码授权的字符串（登录 = `identifier`；注销 = username → phone → email → `iam_sub`） | 仅 IAM 判「密码无效」（HTTP 401 / 注销 `40923`）；403 未激活、410 命名空间停用、传输错误、502 **不计** | 登录成功 / 注销二次确认成功 → 清该账号桶 |
| IP | `ip:<c.ClientIP()>` | 同上 | **成功不清 IP 桶**（防止用已知正确凭据重置 IP 预算） |

达到 `AUTH_THROTTLE_ACCOUNT_MAX`（或 `AUTH_THROTTLE_IP_MAX`）后，下一次请求即被拒绝并写入冷却截止时间；冷却到期自动清零重新计数。键只存 sha256 摘要，不存明文 identifier / 邮箱 / 手机号。

**配置项与默认值**（启动时读取一次，改配置需重启；非法值回落默认并打 `WARN` 日志）：

| 变量 | 默认值 | 语义 |
|---|---|---|
| `AUTH_THROTTLE_ACCOUNT_MAX` | `5` | 单账号窗口内允许的失败次数 |
| `AUTH_THROTTLE_ACCOUNT_COOLDOWN_SECONDS` | `900` | 账号维度冷却（秒） |
| `AUTH_THROTTLE_IP_MAX` | `30` | 单 IP 窗口内允许的失败次数 |
| `AUTH_THROTTLE_IP_COOLDOWN_SECONDS` | `300` | IP 维度冷却（秒） |
| `AUTH_THROTTLE_WINDOW_SECONDS` | `900` | 计数窗口（秒） |
| `AUTH_THROTTLE_MAX_ENTRIES` | `20000` | 内存条目上限（超出先删过期项，仍超则淘汰最旧） |
| `AUTH_THROTTLE_DISABLED` | `false` | `true` = 全部放行（运维回退开关） |

**已知限制**：状态是**进程内内存**——重启清零、多实例不共享、不跨服务；权威的跨服务账号锁定由 HiJohns/beaconiam#532 承担，**消费侧映射**见 §2.4.4（423 / 42300）。IP 维度沿用 gin 默认信任全部代理，`X-Forwarded-For` 可被伪造，因此**账号维度是主控制，IP 维度是尽力而为**。前端（S2 = #3169）需按 429 渲染「操作过于频繁，请稍后再试」与剩余秒数。

#### 2.4.4 IAM 权威账号锁定（423 / 42300，#3270）

beaconiam 的 password grant（`POST` → `/api/v1/auth/token`）在账号处于**持久锁定窗口**时返回 HTTP 423：body `{"error":"account locked","remaining_seconds":N}` + `Retry-After: N`，且锁定期间**不比较密码**（达到阈值的那一次仍返回 401）。tuneloop 的两个密码校验入口映射为同形契约，由 `backend/handlers/auth.go` 的 `writeIAMAccountLockedResponse` 单点写入。

**响应**（两个入口一致）：

```http
HTTP/1.1 423 Locked
Retry-After: 1800
Content-Type: application/json

{"code":42300,"message":"账号已锁定，请在 1800 秒后重试",
 "data":{"reason":"account_locked","retry_after_seconds":1800}}
```

| 入口 | 触发点 | 响应 |
|---|---|---|
| `POST /api/auth/login` | `PostLogin`：IAM 密码授权返回 423 | 423 / `42300` + `Retry-After` + `data.retry_after_seconds` |
| `POST /api/user/account/cancel`（密码二次确认） | `VerifyPassword`：IAM 密码授权返回 423 | 423 / `42300`（同形契约）；IAM 写 0 次、本地零变更、频控不计 |

- **退化值**：上游缺 `remaining_seconds`（或 ≤0）时，`message` 为「账号已锁定，请稍后重试」（**不带**秒数），`retry_after_seconds` 与 `Retry-After` 取 `1`；不编造秒数。
- **与 `42900` 互斥**：`42900` 是本进程失败计数触发的冷却（重启清零、多实例不共享），423 是 IAM 的权威跨服务窗口；两者不互换、不叠加。
- **与 `40923` 互斥**：`40923` 的语义是「密码不正确，可立即重试」；被锁定时密码根本没有被比较。
- **不计入本地凭据频控**（§2.4.3）：本地计数的语义是「IAM 判密码无效（401）」，对 423 计数会让本地冷却覆盖上游秒数，给出错误的等待时间。
- 注销端点中，423 晚于业务阻断（`40921` 进行中订单 / `40922` 未结清账单）与频控判定，仅在请求携带非空 `password` 进入密码二次确认阶段时可能返回（`{}` 无密码路径不触发）。

---

### 2.5 影子用户同步

**接口**: `POST /api/auth/sync-user`

**说明**: Hook 接口，用户首次登录时从 JWT 创建本地业务用户记录

**请求 Body**:
```json
{
  "sub": "uuid-user-id",
  "tenant_id": "tenant-001",
  "org_id": "org-001",
  "phone": "13800000000"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "user_id": "user-001",
    "is_created": true
  }
}
```

---

### 2.6 IAM 代理接口

> **说明**: 业务系统与 Lin-IAM 的代理层，支持 JIT 用户创建

#### 2.6.1 查询 IAM 用户

**接口**: `GET /api/iam/users/lookup`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| identifier | string | 邮箱或手机号查询（必填；转发 IAM 前经 `url.QueryEscape`，含 `&` 的标识不会被截断） |

**权限与门控（#2971）**:

- 仅 `merchant_admin` / `system_admin` / `platform_staff` 可调用；`site_admin` / `site_member` / `customer` → `403` + code `40301` + 固定中文「仅商户管理员可操作用户账户，请提交申请」+ `data.need_apply=true`，且**在任何 IAM 调用之前**拦截。
- 参数校验（缺 `identifier` → `40002`）优先于角色判定。
- **数据面隔离**：本端点只做角色门控 + 原样转发调用方 token；结果可见范围由 IAM 侧按该 token 的 scope 决定（tuneloop 不自证跨租户隔离，见 #2971 Decision Lock D5）。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "user_id": "user-001",
    "email": "manager@example.com",
    "phone": "13800000000",
    "role": "site_manager",
    "status": "active",
    "org_id": "org-001"
  }
}
```

#### 2.6.2 创建 IAM 用户 (JIT)

**接口**: `POST /api/iam/users`

**说明**: Just-In-Time 用户创建，用于网点负责人注册

**权限与门控（#2958）**:

- 本端点直接创建 IAM 账号 + 本地用户，属平台级「建号」能力，**严格判定**（不沿用 `RequireSysPerm` 的 `sys_perm==0` legacy 直通：位图缺失 = 拒绝）：
  `denied = (business_role == site_admin) OR (sys_perm 缺 bit 17 user:create)`。
- 命中 → `403` + code `40301` + 固定中文「仅商户管理员可创建/邀请，请提交申请」+ `data.need_apply=true`，且**在任何 IAM 调用之前**拦截（不产生 active 孤儿、不占用手机号/邮箱）。
- `tid == ""`（未认证租户）仍是 `401` / `40100`：认证层语义先于角色判定。
- 该端点是 legacy 能力：**当前前端无调用方**（`grep -rn "iam/users" frontend-pc/src frontend-mobile/src` 只命中 `POST /api/iam/users/sync` 与 `PUT /api/iam/users/:id`）。

**请求 Body**:
```json
{
  "email": "newmanager@example.com",
  "phone": "13800000000",
  "role": "site_manager",
  "org_id": "org-001"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "user_id": "user-002",
    "status": "pending",
    "message": "User creation in progress"
  }
}
```

#### 2.6.3 同步 IAM 组织

**接口**: `POST /api/iam/organizations/sync`

**说明**: 手动触发从 IAM 同步组织列表到本地 sites 表

**权限**: `business_role = merchant_admin`（后端 `middleware.GetBusinessRole` 判定，经 `GET /api/users/me` 的 `business_role` 暴露）且持有 `sys_perm organization:create`；商户直属员工（IAM 关系角色 STAFF/WORKER）即使是商户根组织成员也会被拒绝（403/40300，#2686）。

**请求 Body**: 无

**响应**:
```json
{
  "code": 20000,
  "data": {
    "synced": 3,
    "skipped": 1,
    "conflicts": 0,
    "details": [
      {
        "id": "org-001",
        "name": "海淀店",
        "parent_id": "org-tenant",
        "kind": "site",
        "result": "added"
      },
      {
        "id": "org-002",
        "name": "朝阳店",
        "parent_id": "org-tenant",
        "kind": "site",
        "result": "existing"
      }
    ]
  },
  "message": "success"
}
```

**字段说明**:
- `synced`: 成功同步的组织数量（含新增与更新）
- `skipped`: 跳过的组织数量（已存在且一致）
- `conflicts`: 发生冲突的数量
- `details`: 逐条明细数组，每项含 `id`（IAM 组织 ID）、`name`、`parent_id`、`kind`（merchant/site）、`result`（added/existing/updated/skipped/error）

---

#### 2.6.4 同步 IAM 用户

**接口**: `POST /api/iam/users/sync`

**说明**: 手动触发从 IAM 同步用户列表到本地 users 表，包括 name、email、phone、role、org_id、status

**归属派生（#2767，强制口径）**:

- `users.tenant_id` / `users.org_id` **由用户自身最深 active 关系派生**，**不取调用者 tenant**：
  命中组织是网点（本地 `sites.org_id`）→ `tenant_id = sites.tenant_id`、`org_id = 该网点组织`；
  否则该组织本身既是 `org_id` 也是 `tenant_id`（商户根组织 / 平台组织）。
- **作用域闭包** = 调用者 org 的**全部后代**（BFS：商户 → 网点，含孙子层）。调用者 scope 外的
  关系不参与匹配；闭包内多个 active 关系时取**最深**（同深度按 org id 升序，结果与 IAM 返回顺序无关）。
- **跨租户只读跳过（护栏）**：派生租户 ≠ 调用者租户 → 整行**不写任何列**（含 name/email/phone/role/status），
  计入 `skipped`，`details[].result = "skipped_out_of_tenant"`。平台身份同步**不得**改动商户用户；
  需要同步某商户的用户请以该商户管理员身份执行。
- 同租户内 name/email/phone/role/status 仍以 IAM 为准（行为不变）。

**权限**: ADMIN, OWNER

**请求 Body**: 无

**响应**:
```json
{
  "code": 20000,
  "data": {
    "synced": 5,
    "skipped": 2,
    "conflicts": 0,
    "details": [
      {
        "id": "user-001",
        "name": "张三",
        "email": "zhangsan@example.com",
        "org_id": "org-tenant",
        "result": "added"
      },
      {
        "id": "user-002",
        "name": "李四",
        "email": "lisi@example.com",
        "org_id": "org-tenant",
        "result": "existing"
      }
    ]
  },
  "message": "success"
}
```

**字段说明**:
- `synced`: 成功同步的用户数量（含新增与更新）
- `skipped`: 跳过的用户数量（已存在且一致 / 无 active 关系 / 非 active / **跨租户只读跳过**）
- `conflicts`: 发生冲突的数量
- `details`: 逐条明细数组，每项含 `id`（IAM 用户 ID）、`name`、`email`、`org_id`、`result`
- `details[].result` 取值集合（#2767 只**新增** `skipped_out_of_tenant`，既有值语义不变）：
  - `added` 新建 shadow 用户
  - `updated` 既有用户按 IAM 更新（同租户内）
  - `existing` 已一致（若补充了 site_members 行则计入 synced）
  - `skipped` 无 active 关系落在调用者 scope 内
  - `skipped_inactive` IAM 侧用户非 active
  - `skipped_out_of_tenant` 派生租户 ≠ 调用者租户（**整行不写**，平台身份不改商户用户）
  - `error` 本地写入失败（计入 conflicts）

---


#### 2.6.5 IAM 孤儿账号诊断与清理（#2470）

**背景**：创建用户时本地事务失败 → PurgeUser 被 IAM 拒绝（仅 namespace admin 可 purge），
会在 IAM 留下 `pending` 且**没有任何组织关系**的孤儿账号，同邮箱/用户名重试永久 409。
IAM 的 `GET /users?status=pending` 对非全局管理员**按活跃组织关系过滤**，这类无关系孤儿
永远不返回，因此本面板改走 IAM 专用端点 `GET /api/v1/users/orphans?min_age_minute=…`
（上游契约见 [`docs/topics/iam/iam-notes.md`](../../topics/iam/iam-notes.md) 的「IAM 孤儿查询端点」小节）。

**孤儿判定（四条缺一不可）**：IAM `status=pending` **且** `org_id` 空 **且** 本地 `users`
无该 `iam_sub` 行 **且** 创建时间早于 `min_age_minute`（服务端常量 60 分钟，用于避开正在进行的创建流程）。

> **#2773 台账（active + 已带组织关系形态）**：`POST /users` 建号后绑定组织失败（`bind_failed`）
> 或本地事务失败（`local_tx_failed`）时，回滚 `PurgeUser` 被 IAM 拒绝（403，仅 namespace admin
> 可清理他人），会留下 **active + 已带组织关系 + 本地无 users 行** 的账号——上述四条**全部不命中**。
> 这类账号由后端写入 `iam_orphan_records` 台账（`reason` 记录失败原因），面板返回时合并展示，
> 并标注 `source=ledger`。台账行清理成功后置 `status=resolved`（不删行，留审计）。

##### `GET /api/admin/iam-orphans`

**权限**：系统管理员（namespace admin / owner）；缺失用户 token → `40100`。

**请求参数**：无（`min_age_minute` 当前为服务端固定值 60，响应回显该值；后续若要可配，
需同时收窄 D2 判定语义并另立 Issue）。

**响应**:

```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "list": [
      {
        "id": "1dd0d85e-…",
        "username": "merge-c-20261202",
        "name": "",
        "email": "merge-c@example.test",
        "phone": "",
        "created_at": "2026-12-02T04:05:38Z",
        "age_minutes": 65,
        "source": "ledger",
        "reason": "bind_failed"
      },
      {
        "id": "9a44c1f0-…",
        "username": "orphan_test_2469",
        "name": "",
        "email": "orphan@example.com",
        "phone": "",
        "created_at": "2026-11-24T17:00:00Z",
        "age_minutes": 65,
        "source": "iam_scan"
      }
    ],
    "total": 2,
    "scanned": 2,
    "min_age_minute": 60,
    "fallback_unsupported": false,
    "endpoint": "orphans"
  }
}
```

**字段说明**:

| 字段 | 说明 |
|------|------|
| `list[]` | 台账 open 行 ∪ 满足四条判定的 IAM 扫描行（按 `id` 去重，台账行优先）；每项含 `id`/`username`/`name`/`email`/`phone`/`created_at`/`age_minutes`/`source`/`reason` |
| `list[].source` | `ledger` = 创建回滚失败登记在台账的孤儿（active + 已带组织关系，不受四条判定限制）；`iam_scan` = 满足四条判定的 IAM 扫描行（无 `reason`） |
| `list[].reason` | 仅台账行有值：`bind_failed`（绑定组织失败后回滚被拒）/ `local_tx_failed`（本地事务失败后回滚被拒） |
| `total` | 本次返回的孤儿数（`len(list)`，跨页聚合后） |
| `scanned` | **全量 pending 数**（新端点取上游 `scanned_pending`；回退路径取可见 pending 条数）。用于区分「全平台只有 N 个 pending」与「本页只有 N 个孤儿」，不得据 `total` 推断 pending 规模 |
| `min_age_minute` | 孤儿年龄阈值（服务端常量，回显供前端展示） |
| `fallback_unsupported` | `true` = 当前 IAM 版本不支持孤儿端点，已自动回退到旧 `status=pending` 列表。触发形态共四种：① 上游 `404`；② 上游 `405`；③ 上游 `400` 且 `error` 为 `invalid user id`（IAM 未部署 `/users/orphans`，请求被 `GET /users/:id` 抢占，#2733）；④ 响应缺 `users` 字段（协议错误）。此路径下列表受 IAM 活跃组织关系过滤，**可能漏掉无关系孤儿**（台账行不受影响） |
| `endpoint` | 本次取数来源：`orphans`（新端点）/ `pending`（回退） |

**错误码**：

- `40100`：缺少用户 token（HTTP 401）；
- `40300`：非系统管理员（HTTP 403，`requireSystemAdmin` 拦截，且不触发 IAM 调用）；
- `50200`：**瞬时失败**（网络/超时/上游 429/5xx）。`message` 为固定中文「身份服务暂时不可用，请稍后重试」，**不含上游原文/上游 JSON**；上游详情只进后端日志（`[IAMOrphan] …`，口径见 #2497/#2598/#2733）；
- `50015`：**持久配置失败**（上游 401/403/其它持久 4xx，以及服务端代发请求被上游 400/422 拒绝的配置类失败）。`message` 为固定中文「身份服务配置异常，请联系平台管理员处理」，重试无意义。本端点的上游 `404`/`405` **不属于**该分支——它们已被降级为 `200` + `fallback_unsupported=true`（见下），只有其它 IAM 调用的「对象不存在」类 404 才按持久配置处理。

> 「IAM 版本不支持孤儿端点」**不是错误码**：`404`/`405`/`400 invalid user id`（路由被 `/users/:id` 抢占）/协议缺字段一律降级为 `200` + `fallback_unsupported=true` + `endpoint=pending`，由面板显示能力缺失提示。

##### `POST /api/admin/iam-orphans/purge`

**权限**：系统管理员。

**请求 Body**:

```json
{ "user_ids": ["1dd0d85e-…"] }
```

**响应**:

```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "purged": 1,
    "resolved_iam_not_found": 1,
    "failed": [
      { "user_id": "…", "error": "not an orphan (pending/org/age check failed)" },
      { "user_id": "…", "error": "PurgeUserWithToken returned status 404: {\"error\":\"user not found\"}", "resolved": true }
    ],
    "notes": ["IAM purge 不会清理 user_task_queues …", "iam-not-found resolved: …"]
  }
}
```

**字段说明（purge 响应）**：

| 字段 | 类型 | 说明 |
|------|------|------|
| `purged` | number | IAM 删除成功的账号数（含台账行；台账行清理成功后置 `status=resolved`）。**IAM 业务 404 收敛的台账行不计入** |
| `resolved_iam_not_found` | number | IAM 明确回答「账号不存在」（业务 404）而收敛为 `resolved` 的台账行数（#2839） |
| `failed` | array | 未清理项，每项含 `user_id` 与 `error`；台账行的失败项额外带 `reason`（`bind_failed`/`local_tx_failed`） |
| `failed[].resolved` | boolean | 仅当该条是「IAM 业务 404 → 台账行已收敛」时为 `true`；其余失败项无该字段（#2839） |
| `notes` | string[] | 后续动作提示（**字符串数组**，不是单个字符串）；IAM 业务 404 收敛时追加 `iam-not-found resolved: <id>` |

**语义（D5，List/Purge 同源）**：清理前用与 `List` **同一**候选来源（同一新端点、同一回退）
实时复核；**台账 open 行**（#2773）与扫描命中行同为候选，台账行不要求满足四条判定（其形态是
active + 已带组织关系）。回退路径下对「不在旧列表」的 ID 逐条 `GetUser` 复算四条判定：
本地 `users` 已存在该 `iam_sub` → 拒绝（`refuse to purge`）；既非台账行且不满足四条 → 进
`failed` 的 `not an orphan`；`purged` 只统计 IAM 删除成功者。

**台账行关闭语义（#2773 D5，#2839 修订）**：仅当 IAM 删除成功才把该行置 `status=resolved`（写
`resolved_at`/`resolved_by`），**不删除行**（留审计）；IAM 拒绝时该行保持 `open` 并在
`failed` 中返回原因——「看得见但清不掉」必须显式可见，不得假装成功。

**D5 的显式例外（#2839）**：当 IAM 明确回答「账号不存在」（`DELETE /api/v1/users/{id}/purge`
返回 404 且响应体是业务错误体 `{"error":"…"}`）时，台账行同样置 `status=resolved`，
`resolved_by = iam-not-found:<actor>`（actor = 操作者 user id），行保留审计；
响应 `data.failed[]` 该条带 `resolved=true`，`notes` 追加 `iam-not-found resolved: <id>`，
并计入 `data.resolved_iam_not_found`（`purged` 不增加）。以下情况**不属于**该例外，
台账行保持 `open`：

- **403**（上游拒绝，如 `only namespace admin can purge users`）——权限问题不是「账号不存在」；
- **5xx**（上游故障）——可重试；
- **transport 404**（响应体为空 / 纯文本 `404 page not found` / HTML）——表示 IAM 构建缺少该路由，
  不是账号不存在，误判会错误关闭仍存在的账号。

复核调用失败与 `List` 走**同一出口**（#2733）：瞬时失败 `50200` + 固定中文、持久配置失败
`50015`；响应 `message` 不包含上游原文（上游 JSON 只进日志）。

#### 2.6.6 搜索 IAM 用户（`GET /api/iam/users/search`，#2971）

**接口**: `GET /api/iam/users/search`

**请求参数**:

| 参数 | 类型 | 说明 |
|------|------|------|
| `q` | string | 必填；模糊匹配 `name` / `email` / `phone`（`ILIKE`）。缺失 → `40002` |
| `limit` | int | 可选，1–50，默认 10（越界/非法回退默认 10） |
| `merchant_id` | string | 可选；给出时逐行计算 `associated`（该用户是否属于此商户网点） |

**响应**:

```json
{
  "code": 20000,
  "data": {
    "users": [
      { "id": "user-001", "name": "张三", "email": "z@example.com", "phone": "13800000000", "matched_field": "name", "associated": false }
    ]
  }
}
```

**权限与门控（#2971）**:

- 仅 `merchant_admin` / `system_admin` / `platform_staff` 可调用；其余（含 `site_admin`、`site_member`、`customer`）→ `403` + `40301` + 固定中文「仅商户管理员可操作用户账户，请提交申请」+ `data.need_apply=true`，且在任何 DB 读取之前。
- `tid == ""` → `401` / `40100`（认证层先于角色层）。

**范围隔离（#2971）**:

- `merchant_admin` 的结果集按 `middleware.GetVisibleOrgIDs(ctx)` 过滤（`tenant_id IN (…) OR org_id IN (…)`，即 `oid` + 后代）；不得返回其它商户的行。
- `system_admin` / `platform_staff` 的 `GetVisibleOrgIDs` 返回 `nil` → 全量（不变）。
- 实现使用 `database.ExplicitTenantScopeOnly(ctx)` 跳过单列 `tenant_id` 自动注入，改由上述显式范围过滤（双列），避免 `org_id` 口径漏筛（#2971 D6）。

#### 2.6.7 更新 IAM 用户（`PUT /api/iam/users/:id`，#2971）

**接口**: `PUT /api/iam/users/:id`

**请求 Body**:

```json
{ "name": "新名字", "email": "new@example.com", "phone": "13900139000", "password": "…" }
```

**响应**:

```json
{ "code": 20000, "data": { "id": "iam-user-id", "status": "success", "email_confirmation": "pending" } }
```

邮箱变更时 `data.email_confirmation = "pending"`（IAM 发送确认邮件）。

**权限与门控（#2971）**:

- **严格判定**（不沿用 `RequireSysPerm` 的 `sys_perm==0` legacy 直通）：
  `denied = 非系统级角色 AND (business_role == site_admin OR sys_perm 缺 bit 18 user:update)`。
- `system_admin` / `platform_staff` 豁免（#1964 口径；`GetVisibleOrgIDs` 返回 `nil` = 全量）。
- 命中 → `403` + `40301` + 固定中文「仅商户管理员可操作用户账户，请提交申请」+ `data.need_apply=true`，且**在任何 IAM 调用 / 本地缓存写入之前**拦截。
- 顺序固定：`body` 绑定失败 `40002` → `tid == ""` `401`/`40100` → 角色/位图 `403`/`40301` → IAM 调用。
- 该端点以**服务端 IAM 客户端凭据**调用 `api/v1/users/{id}`，IAM 侧看不到调用方身份，因此门控只能在 tuneloop 侧完成（#2971 D1）。

---

### 2.7 冷启动（Setup）
### 2.7.1 获取系统初始化状态

```
GET /api/setup/status
```

**说明**: 检查系统是否需要初始化（User 表是否为空），无需认证

**响应**:
```json
{
  "code": 20000,
  "data": {
    "requires_setup": true,
    "user_count": 0
  }
}
```

### 2.7.2 初始化系统

```
POST /api/setup/init
```

**说明**: 创建系统第一个管理员账户，无需认证，仅 User 表为空时可调用

**请求体**:
```json
{
  "email": "admin@example.com",
  "password": "secure_password"
}
```

**响应**:
```json
{
  "code": 20100,
  "data": {
    "user_id": "uuid",
    "oidc_url": "https://iam.example.com/oauth/authorize?..."
  }
}
```

**错误码**:
- `40300`: 系统已初始化，禁止重复操作
- `40001`: 请求参数错误（邮箱格式、密码强度）


### 2.8 确认会话
**架构变更**: 确认流程委托 IAM 管理。Tuneloop 本地 confirmation_sessions 仅用于状态跟踪，不再主动发送邮件/短信。

### 2.8.1 查询确认会话

```
GET /api/confirmation-sessions/:id
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "session_uuid",
    "user_id": "uuid",
    "iam_session_id": "iam-session-uuid",
    "confirm_type": "email",
    "confirm_target": "user@example.com",
    "merchant_id": "uuid",
    "action_type": "merchant_admin",
    "action_target_id": "uuid",
    "callback_url": "https://web.cadenzayueqi.com/api/iam/confirmation-callback",
    "status": "waiting",
    "message": null,
    "expires_at": "2024-01-16T10:00:00Z",
    "confirmed_at": null,
    "created_at": "2024-01-15T10:00:00Z"
  }
}
```

**新增字段**:
| 字段 | 类型 | 说明 |
|------|------|------|
| iam_session_id | string | IAM 侧确认会话 ID |
| callback_url | string | IAM 确认后的回调地址 |

### 2.8.2 确认执行

```
POST /api/confirmation-sessions/:id/confirm?token=<token>
```

**可确认状态白名单**（服务端唯一判定，`backend/handlers/confirmation_session.go` 的 `confirmableStatuses`）：

| 会话 `status` | 能否转 `confirmed` | 语义 |
|---|---|---|
| `waiting` | ✅ | 等待确认，正常路径 |
| `failed` | ✅ | IAM 已确认但动作执行失败，**允许重试** |
| `confirmed` | — | 幂等只读，返回 `20000 already confirmed`，不重复执行动作 |
| `rejected` | ❌ | 用户显式否决，任何路径不得翻回 |
| `expired` | ❌ | IAM 24h 超时标记 |
| 其它/空 | ❌ | 未知状态一律视为不可确认 |

**写入方式**：状态转移判定压进写操作本身（条件更新 / CAS，`WHERE id AND tenant_id AND token AND status IN (waiting, failed) AND expires_at > now`）。命中才执行动作；未命中只重读分类，**不写状态、不执行动作**。

**守卫顺序与响应**（该顺序即实现中的判定顺序）：

| # | 条件 | HTTP | code | message |
|---|---|---|---|---|
| 1 | `id`/`token` 缺失 | 400 | 40001 | session id and token are required |
| 2 | 会话不存在 / token 不匹配 | 404 | 40400 | invalid session or token |
| 3 | `expires_at` 已过期 | 400 | 40002 | confirmation link has expired |
| 4 | `status = confirmed` | 200 | 20000 | already confirmed |
| 5 | `status = rejected` | 409 | 40901 | session already rejected |
| 6 | 其它不可确认状态（`expired`/未知/空） | 409 | 40901 | session is not confirmable |
| 7 | 命中白名单且动作执行成功 | 200 | 20000 | successfully confirmed and action executed |
| 8 | 命中白名单但动作执行失败 | 500 | 50000 | failed to execute action: …（会话回写 `status=failed` + `message`，可再次 confirm 重试） |

> 第 8 行的回写是「`failed` 可重试」的必要条件：若动作失败后仍停在 `confirmed`，重试会命中第 4 行的幂等分支 → 动作永不执行（静默失效）。

**IAM 回调分类**（`GET /api/iam/confirmation-callback?session=<iam_session_id>&result=accept`）：

回调与 handler 共用同一白名单，但**不校验** `expires_at`（IAM 是确认事实的权威来源）。

| 会话 `status` | 重定向 `message` | 是否执行动作 |
|---|---|---|
| `waiting` / `failed` | （`status=success&action=<action_type>`） | ✅ 执行一次 |
| `confirmed` | `already_confirmed` | ❌ 不重复执行 |
| `rejected` / `expired` / 未知 | `not_confirmable` | ❌ |

> 已 `rejected` 的会话不会被回调翻回 `confirmed`；`result=reject` / `result=failed` 分支语义不变。

**执行失败语义与回执（#2542）**

> 来源：#2542（`merchant_admin` 确认路径的客户权限位写入失败曾被静默吞掉）。

**执行入口**（三者共用同一段执行逻辑，失败语义一致）：

| 入口 | 成功回执 | 失败回执 |
|------|----------|----------|
| `POST /api/confirmation-sessions/:id/confirm?token=<token>` | `200` / `code=20000`，会话 `status=confirmed` | `500` / `code=50000`，会话 `status=failed`，`message` 记录失败原因 |
| `GET /api/iam/confirmation-callback?session=<id>&result=accept&confirm_type=<email\|phone>` | `302 → /confirmation-result?status=success&action=<action_type>` | `302 → /confirmation-result?status=failed&action=<action_type>` |
| `GET /api/confirmation/callback/sms?token=<token>&reply=Y`（短信回调） | `200` 文本「Thank you! …」 | `500` 文本「failed to execute action: …」，会话 `status=failed` |

**`merchant_admin` 动作的执行语义**：

1. IAM `bind`（关系角色 `OWNER`，见 #2540）失败 → 直接失败，本地不落成功态；
2. IAM `customer-permissions`（客户权限位写入）失败 → **回滚绑定**（`unbind`，**不** `purge`：主体不是本流程创建的）后失败：
   - 回滚成功：`message` 为 `failed to execute action: IAM set customer permissions failed: …`；
   - 回滚本身失败：以 `CRITICAL` 级别记录日志，且 `message` 同时携带两条原因（`(rollback unbind also failed: …)`）；
3. 成功：会话 `status=confirmed`，客户权限位与 `merchant_admin` 暂存模板一致。

**IAM 主体取值（#3176，强制）**：

- 确认流执行 `merchant_admin` 动作时，IAM 主体**一律取 `users.iam_sub`**（单一解析入口
  `resolveIAMSub`）；`bind`、客户权限位写入、失败回滚 `unbind` 三处必须是**同一个主体**。
- 本地 `users.id` **不得**作为 IAM 主体传给 beaconiam：自注册 / `pending` / 历史账号的
  `users.id != users.iam_sub`，用本地 id 会得到 `404 user or organization not found`，
  表现为确认失败且回滚 `unbind` 也 404（半装配管理员）。
- `users.iam_sub` 缺失（历史行）时回退本地 `users.id`（兼容语义，不报错）。
- **本地写入仍用本地 `users.id`**：`users.status`（`pending → active`）、`site_members` 行、
  会话的 `user_id` / `tenant_id` / `org_id` 与响应形状均不变；本约束只限定 **IAM 调用主体**。

**约束**：

- 执行失败**不得**返回 `200`/`code=20000`（AGENTS.md 红线：API 调用链禁止静默吞错）；
- 会话被置 `failed` 后不影响重试：`failed` 不等于 `already confirmed`，可修复 IAM 侧后再次确认；
- 失败时 `users.status` 已按执行前逻辑置为 `active`（本语义未回退，如需回退另立 Issue）。

### 2.8.3 拒绝

```
POST /api/confirmation-sessions/:id/reject
{"token": "<token>"}
```

**语义（#2575 D1/D2/D3）**：只有 `status = waiting` 且未过期的会话可以翻转为 `rejected`。唯一写入点是条件更新 `WHERE id=? AND tenant_id=? AND token=? AND status='waiting' AND expires_at > now`，`RowsAffected=0` 时**只重新读取分类，绝不写状态**。

| 会话状态（按判定顺序） | HTTP | code | message | 是否写状态 |
|---|---|---|---|---|
| `now > expires_at` | 400 | `40002` | `confirmation link has expired` | 不写（过期优先于状态判定） |
| `status = rejected` | 200 | `20000` | `already rejected` | 不写（幂等） |
| `status = confirmed` | 409 | `40901` | `session already confirmed` | 不写（动作已执行，禁止改写） |
| `status = failed` / `expired` / 未知 / 空 | 409 | `40901` | `session is not rejectable` | 不写 |
| `status = waiting` 且未过期 | 200 | `20000` | `successfully rejected` | 写 `status=rejected` |
| `id`/`token` 不匹配 | 404 | `40400` | `invalid session or token` | 不写 |

**IAM 回调分支** `GET /api/iam/confirmation-callback?session=<id>&result=reject`：与上面同一条件更新（`status='waiting'`）。回调**不校验** `expires_at`（IAM 是确认事实权威，且 reject 不执行动作）；`RowsAffected=0` 时只重定向、不写状态：

| 重读后的状态 | 重定向 |
|---|---|
| `waiting`（更新成功） | `/confirmation-result?status=rejected&action=<action_type>` |
| `rejected` | `/confirmation-result?status=rejected&action=<action_type>`（幂等） |
| `confirmed` | `/confirmation-result?status=error&message=already_confirmed` |
| 其它（`failed` / `expired` / 未知 / 空） | `/confirmation-result?status=error&message=not_rejectable` |

**不回收已执行写入（D6）**：`rejected` 只是会话状态标签，**不回收**已执行的 IAM `BindUserToOrganization` / `SetUserCustomerPermissions`，也不回收本地 `site_members` 写入。撤销授权必须走 IAM 显式解绑（`DELETE /organizations/:oid/users/:uid` 等），不属于本接口语义。

**错误码**：`40002`（链接已过期）与 `40901`（会话状态冲突）均为仓库既有码，PC / mobile 的 `ERROR_CODE_MAP` 已含对应文案，本接口不新增错误码。## 三、白标化配置模块

### 3.0 客户端能力配置

**接口**: `GET /api/config`

**说明**: 客户端启动时读取环境与能力开关（不返回任何密钥）。与核身相关的字段：

| 字段 | 类型 | 说明 |
|------|------|------|
| `face_verify.provider` | string | `manual` / `eid` / `faceid`（非法或未配置一律返回 `manual`） |
| `face_verify.auto_enabled` | bool | 仅当腾讯云密钥就绪且 provider 所需参数齐全时为 `true`（`eid` 还需 `EID_MERCHANT_ID`） |
| `credit_assessment.enabled` | bool | 评测停用期能力位：由 `wechatpay.CreditAssessmentEnabled()`（同 `PAYSCORE_ENFORCE`）取值；`false` = 评测停用期（前端隐藏评测入口、下单不跳评测页、闸门放行），`true` = 启用期；前端缺 key / 旧后端按启用处理（fail-closed） |

**语义**：
- `auto_enabled=true`：weapp 渲染自动核身通道（隐藏手动相机/上传）；H5 **始终**仅手动。
- `auto_enabled=false`：weapp/H5 均仅手动；前端不调用 `/user/face-verify/token`。
- 服务端未配置时，`/user/face-verify/token` 返回 **40012**；前端收到后本地降级为手动并提示。

### 3.1 品牌配置

**接口**: `GET /api/common/brand-config`

**鉴权**: 公开只读（无鉴权）。该端点是登录前的主题资源、不含敏感字段，注册在公开组（`publicGroup` + `NoCache()`），登录前后都可用。

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| client_id | string | 品牌键（当前内置 `default` / `tuneloop-pro`）。为空或未知时回落 `default`，**不返回 404/500** |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "primary_color": "#6366F1",
    "logo_url": "https://cdn.example.com/logo.png",
    "brand_name": "TuneLoop",
    "support_phone": "400-123-4567"
  }
}
```

**字段说明**:
- `data` **只含** `primary_color` / `logo_url` / `brand_name` / `support_phone` 四个字段（**不返回 `id` / `client_id`**）。
- 当前取值来自后端内置缺省（不读取 `brand_configs` 表、不做租户过滤）。表驱动配置（含租户/白名单口径）另立 Issue（#2955 D4）。

---

## 四、网点与 LBS 模块

### 4.1 网点列表

**接口**: `GET /api/common/sites`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| city | string | 城市编码 |
| status | string | 状态: active, closed |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "site-001",
        "name": "北京朝阳店",
        "address": "北京市朝阳区xxx路123号",
        "latitude": 39.9042,
        "longitude": 116.4074,
        "phone": "010-12345678",
        "business_hours": "09:00-21:00",
        "status": "active"
      }
    ],
    "total": 15
  }
}
```

---

### 4.2 附近网点

**接口**: `GET /api/common/sites/nearby`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| lat | float | 纬度 (必填) |
| lng | float | 经度 (必填) |
| radius | int | 搜索半径 (米, 默认 5000) |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "site-001",
        "name": "北京朝阳店",
        "address": "北京市朝阳区xxx路123号",
        "distance": 1200, // 距离 (米)
        "phone": "010-12345678",
        "stock_status": {
          "piano": 12,
          "violin": 8
        }
      }
    ]
  }
}
```

---

### 4.3 网点详情

**接口**: `GET /api/common/sites/:id`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "site-001",
    "name": "北京朝阳店",
    "address": "北京市朝阳区xxx路123号",
    "latitude": 39.9042,
    "longitude": 116.4074,
    "phone": "010-12345678",
    "business_hours": "09:00-21:00",
    "images": ["image1.jpg", "image2.jpg"],
    "stock_status": {
      "piano": {
        "available": 12,
        "renting": 8,
        "maintenance": 2
      }
    }
  }
}
```

---

### 4.4 网点树结构

**接口**: `GET /api/sites/tree`

**说明**: 获取网点层级树，用于管理端组织架构展示

**响应**:
```json
{
  "code": 20000,
  "data": {
    "tree": [
      {
        "id": "org-001",
        "name": "北京分公司",
        "type": "org",
        "children": [
          {
            "id": "site-001",
            "name": "北京朝阳店",
            "type": "site",
            "manager": "user-001"
          }
        ]
      }
    ]
  }
}
```

### 4.5 网点管理 (商家端)

#### 4.5.1 创建网点

**接口**: `POST /api/merchant/sites`

**请求 Body**:
```json
{
  "name": "北京海淀店",
  "address": "北京市海淀区xxx路456号",
  "latitude": 39.9562,
  "longitude": 116.2987,
  "phone": "010-87654321",
  "business_hours": "09:00-21:00",
  "manager_user_id": "user-002",
  "transit_site_id": "site-003",
  "merchant_id": "merchant-001"
}
```

> **注（#2266）**: 网点归属锚 = **目标商户 org**（`sites.tenant_id = merchants.org_id`），IAM 新组织父级同为此 org。
> - 商户管理员：可省略 `merchant_id`，服务端按操作者解析本商户；若传入他人商户 → **403**。
> - 平台管理员代建：**必须**传 `merchant_id`（可用 `GET /api/merchants` 列表），否则 **40301**；`merchant_id` 无效/商户 `org_id` 为空 → **40002**。
>
> **注（#2455）—— 同商户网点名唯一**：同一 `tenant_id`（= 商户 org）下网点名不可重复（`lower(name)` 归一，排除软删除；DB 唯一部分索引 `uq_sites_tenant_name`）。
> - 重名判定**唯一权威 = IAM `CreateOrganization`**（组织名唯一性）。**创建入口（`POST /api/merchant/sites`）不做本地预检**：请求先发 IAM，IAM 拒绝 → `409/40900`（`同商户已存在同名网点`，中文），**不创建本地半态行**（无 IAM 放行则本地不写）。**编辑改名入口（`PUT /api/merchant/sites/:id`）仍沿用「本地预检 + IAM」双保险**（`D2` 只豁免创建入口，不得读成整体网点重名口径）。
> - `name` 按 `TrimSpace` 归一后再作为 IAM body 与本地写入的单一真值（`" 卡丹萨乐器 "` 与 `卡丹萨乐器` 视为同名，不能靠加空格绕过 IAM 侧组织名唯一性）；空白名 → `400/40002`。
> - 存储层兜底：**IAM 判重名通过之后**仍可能并发插入同名（或导入脚本绕行），由 `uq_sites_tenant_name` 拒绝，数据库 `23505` 映射为 `409/40900`（不返回 500）。
> - **不同商户允许同名**（`tenant_id` 不同）；同名冲突时由 wx-accounts `contexts[].label` 做冲突消解并升级为「商户名 · 基名」/「商户名 · 网点名」，非重名时 label 直接等于 IAM 组织名（#3243 D2）。
> - 存量同商户重名：迁移 `20261123002` fail-fast 并列出 tenant/name/ids；只读清单 `bash scripts/site-name-duplicates.sh --report`（无写路径，改名由 Owner 授权后交运维执行）。
>
> **注**: `transit_site_id` 为受控商户（`merchant_type=controlled`）创建网点时的必填项。可选的中转网点通过 `GET /api/public/sites?type=transit` 获取（返回含 `address`）。

> **注（2026-11-26 组织模型）**：`type` 取值收敛为 `direct`（直营店，默认）与 `franchise`（加盟店）；`partner`（合作店）**暂不支持**，传值 → `40002`。
> - **直营店**：`manager_user_id` 可省略（允许零成员）；IAM 建 `parent_id = 商户 org_id` 的**分支组织**（`kind=branch`，无 OWNER），`sites.org_id` 为该子组织。
> - **加盟店**：**必须**传 `owner_user_id`（否则 `40002`）；IAM 在命名空间下建**独立组织**（`parent_id = null`，`kind=franchise`）并把该用户绑为 **OWNER**，随后建 `org_link(kind=franchise)` 关联当前商户；`sites.org_id` 为该独立组织。
> - 角色模板：直营店继承所属商户 OWNER 定义的模板；加盟店按 `org_link` 继承（默认开）。

> **注（#3256 / #3260）—— 临时口径：只开放直营建店**
> - 本端点 `type` 白名单 = `direct`（缺省 / 空串 / `direct`）；落库前归一，IAM 与本地写同一个值。
> - `franchise`（加盟店）在建店流程开放前一律 **`400/40002`**：`加盟店建店暂未开放（待 IAM 组织独立性模型就绪）`；带不带 `owner_user_id` 都一样。
> - `transit`/`partner`/`直营店`/`加盟店` 等中文旧值/其他任意值 → **`400/40002`**：`不支持的网点类型`。
> - `owner_user_id` 在本端点当前一律 **`400/40002`**：`直营店不允许指定负责人`（直营店的负责人仍是 `manager_id`，允许省略）。
> - 所有拒绝发生在 IAM `CreateOrganization` 之前，不产生 IAM 组织、不写本地行（#2455/#2581 口径不倒退）。
> - 编辑端点 `PUT /api/merchant/sites/:id`：`type` 缺省 / 空串 → 保留库中原值；显式值只接受 `direct`；存量 `franchise`/`transit` 不可降级为 `direct`（`400/40002`，`该网点类型不支持变更`）。
> - 临时口径引用父单 #3256 与上游设计单 `HiJohns/beaconiam#509`；`org_link` / 独立组织就绪后由父单翻转本行。

> **注（#2581）**: 同一商户（`sites.tenant_id` = 商户 `org_id`）内已存在同名网点 / IAM 组织名冲突 → **`409/40900`**，
> `message` 为**中文具体原因**：`该商户下已存在同名网点「<name>」，请换一个名称`（与 §4.5.2 改名口径一致）。
> - 判据：IAM 返回 409 → 哨兵 `services.ErrOrganizationNameConflict`（`errors.Is`，见 #2552），保留字符串匹配兼容历史 message；
> - 文案必须含 CJK：PC 端 `resolveErrorMessage` 对 ASCII message 一律落 `ERROR_CODE_MAP[40900]` 通用文案
>   「数据冲突，请刷新后重试」，用户读不出真实原因（#2581 缺陷根因）；
> - PC 端据 `40900` 走**表单内持久提示**（`FormConflictAlert`），不得降级为数秒消失的 toast；
> - **跨商户同名仍允许**（唯一性 scope = 商户内，不是全局）；本地重名预检/归一化见 #2477。

> **注（#2477）: 名称归一化与判重权威**
> - **归一化（入库前，IAM 与本地同串）**：`name` 先 `trim`，再把**连续空白折叠为单个半角空格**；
>   空白含半角空格、制表 `\t`、换行 `\n` 与**全角空格 `U+3000`**。
>   例：`" 测试网点 A "`、`"测试网点　A"`（全角）、`"测试网点\tA"` 归一化后都是 `"测试网点 A"`。
> - **不折叠大小写**：`"ABC"` 与 `"abc"` 视为不同名称（大小写语义由 IAM 组织名唯一性判定）。
> - **归一化后为空** → **`400/40002`**「网点名称不能为空」，且**不调用 IAM**。
> - **重名判定唯一权威 = IAM `CreateOrganization`**（Owner 2026-11-26 裁定）：服务端**不做本地重名预检**、
>   **不新增本地唯一索引**；归一化只保证「视觉同串」在 IAM 侧落到同一个名字上。
> - 存量「仅空白差异」的同商户网点可用 `scripts/site-name-similar-2477.sh`（**只读**）列出，
>   改名须 Owner 逐条授权。

> **注（#2674）: 中转网点共用同一归一化与 IAM-first 改名口径**
> 中转网点管理端点（`POST /api/admin/transit-sites`、`PUT /api/admin/transit-sites/:id`）与普通网点
> **共用同一归一化函数**（`NormalizeSiteName`，口径见上条 #2477）与**同一改名顺序**（#2457）：
> - **创建**：`name` 归一化后为空 → **`400/40002`**「中转网点名称不能为空」，且在**租户校验与任何 IAM 调用之前**返回
>   （旧实现的「空则回落『中转网点』」兜底已移除）；同一归一化串同时写入 IAM 组织名与该网点 `sites.name`。
> - **改名（`PUT`）**：先载入站点（不存在 → **`404/40400`**），仅在**归一化后与现值不同**时才调 IAM；
>   仅空白变体（如现值 `新 站` + 请求 `新　站`）视为未改名（不调 IAM、不写 `name` 列）。
> - **改名守卫（全部在 IAM 调用之前，`400/40002`）**：归一化后为空；`org_id` 为空（未绑 IAM 组织，禁止本地单边改名）；
>   `org_id == tenant_id`（平台锚点组织，禁止改名）。
> - **IAM 失败不落本地**：IAM `403` → **`403/40301`**、`404` → **`404/40400`**（业务：组织不存在）、**端点缺失 → 500/50015**（上游未部署该路由，响应无 `{"error":…}` 信封；固定文案「身份服务配置异常，请联系平台管理员处理」，不可重试，#2707）、`409` → **`409/40900`**、其它 → **`502/50000`**；
>   本地写失败且 IAM 已改名 → **`500/50000`**「IAM 已改名，本地同步失败，请重试」。
> - 重名判重权威仍是 IAM（本端点**不做**本地重名预检）。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "site-002",
    "site": { "id": "site-002", "name": "北京海淀店", "tenant_id": "org-merchant-001", "org_id": "org-site-002" },
    "iam_org_id": "org-site-002",
    "iam_admin_id": "user-002"
  }
}
```

> **注（#2842）: 负责人角色分配顺延 / 角色失败透出（`deferred_roles` / `role_errors`）**
>
> 本端点通过 IAM `CreateOrganization` **级联建号**创建负责人（恒带 `CallbackURL`、不设 `skip_activation`），
> 因此邀请分支的 IAM 账号是 **`pending`**：pending 账号在 IAM 侧没有 active 组织关系，分配 `site_admin`
> 角色模板必然 `404 user not found in organization`。契约如下：
>
> - `data.deferred_roles[]`（仅非空时透出）——**角色分配顺延**，形状与成员创建端点 / 单用户创建逐字段一致：
>   ```json
>   { "user_id": "<本地 users.id>", "template_code": "site_admin", "reason": "pending_activation" }
>   ```
>   `user_id` 语义：本地 `users.id` 优先（`manager_id` 路径即请求给出的 `manager_id`；邀请分支本地行以 IAM 管理员 id 建行，二者相等）。
> - `data.role_errors[]`（仅非空时透出）——**真实失败**（模板列表拉取失败 / 分配重试耗尽）：
>   ```json
>   { "user_id": "<iam 用户 id>", "template_code": "site_admin", "error": "<上游原文>" }
>   ```
>   **pending 不入 `role_errors`**（账号状态导致，不是配置失败）。
> - 本地 `users.status` 取 IAM 真值（邀请 ⇒ pending），不得对 pending 账号谎报 `active`。
> - `deferred_roles` / `role_errors` 都**不改变创建成功语义**：网点与组织已建，HTTP 仍 `201` / `code` 仍 `20000`。

> **注（#2602 / beaconiam#515）: 授权口径与错误码**
>
> | 调用者 | 可否创建 | 说明 |
> |---|---|---|
> | 商户 **OWNER** | ✅ | 可在本商户 org 下建网点（顶层组织亦允许） |
> | 商户 **ADMIN** | ✅ | **仅限本商户 org 子树内**（IAM `CreateOrg` 校验 `parent` 落在调用者可见范围）；跨商户/跨命名空间 → `403` |
> | 网点管理员（`site_admin`） | ❌ | 无 `organization:create` 位 → `403/40303` |
> | 平台管理员（`namespace_admin`） | ❌（本接口） | 有无 `sys_perm` 位 12 取决于命名空间策略；平台代建请走 `merchant_id` 分支或平台运维流程 |
>
> 错误码约定：
>
> | HTTP | code | message | 触发 |
> |---|---|---|---|
> | 409 | `40900` | `该商户下已存在同名网点「<name>」，请换一个名称` | 同商户重名（IAM 组织名冲突 / 本地唯一索引） |
> | 403 | `40300` | `权限不足：当前账号无权在该商户下创建网点` | IAM 返回 401/403（哨兵 `services.ErrIAMForbidden`）；**不得**再出现 `Failed to create sub-organization in IAM: …` 这类英文原文 |
> | 403 | `40301` | 无商户归属 / 无权为其他商户创建网点 | `merchant_id` 越权 |
> | 400 | `40002` | 具体原因（中文） | 参数不合法 / `merchant_id` 无效 / 受控商户缺 `transit_site_id` / `partner` 类型 |
> | 5xx | `50000` / `50200` | `创建网点组织失败，请稍后再试`（中文，不含 IAM 原文） | IAM 不可达 / 未知失败 |
>
> 前端口径：`40900`/`40002` → 表单内持久提示（`FormConflictAlert`）；`40300` → 明确中文 toast（不可通过改输入解决，不需要常驻）；5xx → 中文兜底 + 日志留原文。

#### 4.5.2 更新网点

**接口**: `PUT /api/merchant/sites/:id`

**请求 Body**: 同创建

> **注（#2457）**: **IAM `organizations.name` 是网点名的权威源**，`sites.name` 只是它的**本地镜像**（不是独立别名）。
> 名称变更**先更新 IAM**（`PUT /api/v1/organizations/{org_id}`，body 只含 `name`），成功后才写本地；顺序不可颠倒。
> - 前置校验（全部在 IAM 调用之前）：空白 name → `400/40002`；`org_id` 为空（未绑定 IAM 组织）→ `400/40002`；
>   **锚点网点**（`org_id == tenant_id`，改它等于重命名商户/命名空间组织）→ `400/40002`；
>   同租户内已存在同名网点 → `409/40900`。
> - IAM 调用：先用**调用者令牌**；IAM 返回 403 且操作者本地已通过 `organization_update`（bit 13）→ 用服务凭据重试一次并记日志。
> - IAM 失败映射：403 → `403/40301`；404 → `404/40400`（业务：组织不存在）；**端点缺失 → 500/50015**（上游未部署该路由，响应无 `{"error":…}` 信封；固定文案「身份服务配置异常，请联系平台管理员处理」，不可重试，#2707）；409（组织重名）→ `409/40900`；其它 → `502/50000`。**任何 IAM 失败都不写本地**。
> - IAM 成功、本地写失败 → `500/50000` + 「IAM 已改名，本地同步失败，请重试」（重试走同名分支补本地，幂等）。
> - `name` 与当前值一致（仅改地址/电话/营业时间等）→ **不调用 IAM**（幂等 no-op）。
> - **名称规范化（#2457 v4）**：`name` 必须 `TrimSpace` 后同时用于「守卫校验 / IAM 请求体 / 本地写库」；trim 后与现值相同视为未改名（不写 `name` 列、不调 IAM），
>   因此 `" 现值 "` 这类空格补丁既不能绕过锚点/绑定/重名守卫，也不会制造 `sites.name` ≠ `organizations.name` 的漂移。
> - 存量漂移：只读 CLI `--site-name-drift` 打印 `DRIFT: <count>` 清单（无写路径）；对齐方向由 Owner 裁定后交运维执行。

**响应**:
```json
{
  "code": 20000,
  "data": { "updated": true }
}
```

#### 4.5.3 删除网点

**接口**: `DELETE /api/merchant/sites/:id`

> **注（#2743）**: **IAM `organizations` 是网点组织的权威源**，`sites.status` 只是本地镜像。
> - **IAM 权威先行**：删除**先**停用 IAM 组织（`DELETE /api/v1/organizations/{org_id}`，上游语义是软停用 `is_active=false`），
>   成功后才写本地 `sites.status = closed`；**任何 IAM 失败都不写本地**（网点保持原状态，前端可安全重试）。
>   历史实现先写本地再调 IAM 且只在日志里记录失败，导致接口恒返回 200、IAM 侧长期留下孤儿组织。
> - **凭据升级**：先用**调用者令牌**；IAM 返回 401/403 且操作者本地已通过 `organization_delete`（bit 14）→ 用服务凭据重试一次并记审计日志。
>   （beaconiam 的 `DELETE /organizations/:id` 要求 `PermissionOwner`，商户管理员令牌在 IAM 只是 `ADMIN`。）
> - **锚点网点守卫**：`org_id == tenant_id` 的锚点网点 → `400/40002`「该网点是商户/命名空间锚点网点，禁止删除」，**不调用 IAM**（否则会停用商户/命名空间根组织）。
> - **`org_id` 为空**（历史未绑定组织的数据）→ 跳过 IAM，记 WARN 日志，继续本地收口。
>
> | 上游结果 | HTTP / 业务码 | 文案 | 本地状态 |
> |---|---|---|---|
> | 200 / 204（组织已停用） | `200` / `20000` | — | `status=closed` |
> | 业务 404（`{"error":…}` 组织已不存在） | `200` / `20000`（幂等） | — | `status=closed` |
> | 端点缺失 → 500/50015（上游版本未部署该路由，响应无 `{"error":…}` 信封） | `500` / `50015` | 「身份服务配置异常，请联系平台管理员处理」（固定，不可重试） | 不变（`active`） |
> | 瞬时失败（网络 / 5xx / 429） | `502` / `50200` | 「网点未删除：身份服务暂不可用，请稍后重试」 | 不变（`active`） |
> | 冲突 / 其它 4xx | `409` / `40900`、`500` / `50015` | 见 #2598 分类口径 | 不变（`active`） |
> | IAM 成功但本地写失败 | `500` / `50000` | 「IAM 已停用该网点组织，本地同步失败，请重试」 | 不变（重试幂等） |
>
> 存量孤儿组织（无本地 `sites.org_id` / `merchants.org_id` 引用、且 `is_active=true`、`is_primary=false`）由只读 CLI
> `--iam-orphan-orgs` 输出 `ORPHAN_ORG: id=<id> name=<name>` 与末行 `ORPHAN_ORG: <count>`；**清理需 Owner 授权后由运维执行**（无代码内自动删除路径）。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "deleted": true,
    "deleted_at": "2026-03-22T11:00:00Z"
  }
}
```

#### 4.5.4 批量导入网点

**接口**: `POST /api/admin/bulk-import/organizations`（可选 `?dry_run=true` 预览）

**权限**: `organization:create`（沿用 `RequireSysPerm(SysPermOrganizationCreate)`；仅服务有商户归属的商户 OWNER/ADMIN）

**请求**: multipart `file` 字段（`.csv`，UTF-8），CSV 表头 `name,type,parent_name,address,phone`；`type` 与 §4.5.1 同口径（当前仅 `direct` 缺省/空/直营店）。

**归属与 parent**:
- `sites.tenant_id` = 商户根 org（服务端按操作者解析商户归属；无商户归属 → `403/40301`，商户 org 非法 → `400/40002`）。
- 顶层网点（`parent_name` 为空或 `-`）：IAM 组织 `parent_id` = 商户根 org。
- 子网点：IAM 组织 `parent_id` = 父网点的真实 IAM `org_id`（含同批新建父行返回的 `org_id`）；本地 `sites.parent_id` 仍为父网点本地 `id`。

**IAM-first 与失败语义**:
- 新建行先调用 IAM `CreateOrganizationWithToken`（携带调用者 token、`operator_id`、命名空间/语言/地址/CallbackURL），取返回的真实 `org_id` 写入 `sites.org_id`，再落本地；`sites.org_id` 不得本地随机生成。
- IAM 400/403/409 等失败 → 该行 `failed`、`summary.failed` 增加、`summary.created` 不增加、本地不落行；409 同名冲突映射中文原因「该商户下已存在同名网点」，403 映射「权限不足：当前账号无权在该商户下创建网点」。
- IAM 创建成功但本地落库失败 → best-effort 补偿停用/删除刚创建的 IAM 组织（先用调用者 token，403 升服务凭据一次）；补偿失败记 `CRITICAL: orphan org compensation failed` 日志并在该行 `reason` 明确标注「补偿失败」。
- 既有网点按名称匹配更新 `type/address/phone`，不修改 `org_id`/`parent_id`；拓扑不匹配（请求 parent 与现有 parent 不同）→ 该行 `failed`。

**dry-run**:
- `dry_run=true` 不调用 IAM 创建/删除、不写本地库；类型/降级/父级拓扑/归属锚等确定性校验与实跑共用同一判定点，并模拟批内虚拟父站点解析；行级结论（created/updated/failed）与实跑一致。

**响应**: `{code: 20000, data: {summary: {total, created, updated, skipped, failed}, details: [{row, key, action, reason}]}}`。

**原因/范围（#3690）**: 修复旧实现先写本地随机 `org_id`、忽略 IAM 失败导致本地与 IAM 组织权威分裂的问题；批量导入是 tuneloop 组合能力，逐行复用既有 IAM 组织创建语义，不修改 beaconiam。

---

## 五、乐器租赁模块

### 5.1 公共浏览
### 5.1.1 乐器列表

**接口**: `GET /api/public/instruments`

**查询参数**:

| 参数 | 类型 | 说明 |
|------|------|------|
| page | int | 页码 (默认: 1) |
| pageSize | int | 每页数量 (默认: 20, 最大: 100) |
| category_id | string | 分类 ID（可选）。含该分类自身及**全部后代分类**的乐器（递归，#1843——选顶级分类即可筛出所有子孙分类乐器） |
| site_id | string | 网点 ID (可选) |
| level_id | string | 级别 ID (可选) |
| tenant | string | 租户 ID (可选, 不传则返回所有租户) |
| sort | string | 服务端排序（可选）：`price_asc` / `price_desc`。大小写不敏感、两端去空格；缺省或未知值 → 保持 `created_at DESC`（#3047） |
| fields | string | 响应字段投影（可选）：仅 `summary` 生效。大小写不敏感、两端去空格；缺省或未知值 → full（保持既有 21 键响应）。`fields=summary` 只返回卡片所需 10 键（`id`、`sn`、`category_name`、`level_name`、`cover_image`、`thumbnail`、`images`、`daily_rate_cents`、`pricing`、`stock_status`），`images` 截断为最多 1 项（空值/非数组/坏 JSON 降级为 `[]`）；排序、过滤、`total`、分页与 full 逐件一致（#2995） |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "name": "乐器名称",
        "brand": "品牌",
        "model": "型号",
        "category_id": "cat-01",
        "category_name": "分类名",
        "level_name": "级别名",
        "images": ["url1", "url2"],
        "pricing": {},              // 读时计算产物（元语义，canonical 键集），不是 instruments.pricing 快照
        "stock_status": "available", // available/rented/maintenance/archived/lost
        "base_daily_rate": 10000,   // 分（P3 契约）
        "daily_rate_cents": 10000,  // #1750 日租金（分）——前端展示一律用此字段 /100，勿读 pricing.daily_rent（元/分历史混写）
        "tenant_id": "uuid",
        "site_id": "uuid",
        "site_name": "网点名",
        "description": "描述"
      }
    ],
    "total": 100,
    "page": 1,
    "pageSize": 20
  }
}
```

> **金额单位契约矩阵（#1750/#1755/#2047/#3181）**：`base_daily_rate`（分）、`daily_rate_cents`（分，权威展示字段）、`pricing`（**元语义的读时计算产物**，见下）、`pricing-v2`（**分**，#1755 迁移：base_daily_rate/tiers.daily_rate/deposit/shipping_fee 均为分）、`search` 的 `daily_rate_cents`（分）。**写请求（POST/PUT）输入均为元**：单条 `PUT /instruments/:id` 与批量 `PUT /instruments/batch-pricing` 的 `base_daily_rate` 均为**元**，后端 `ToCentsPtr` ×100 转分存库。前端展示价格一律消费分字段 `/100`。

> **`pricing` 读时计算（#3181）**：列表与详情的 `pricing` **不再透出 `instruments.pricing` 存量快照**，而是按「`base_daily_rate` 列（或 `pricing_overrides.daily_rent`）+ 当前商户定价配置」实时计算，因此列表最低档与详情档位表必然同源。canonical 键集（元语义，JSON 字符串）：`base_daily_rate`、`daily_rent`（= 生效 base）、`tiers[]{days_max,daily_rate}`、`deposit`、`deposit_mode`、`overdue_daily_fee`、`shipping_fee`（仅 >0）。储存在 `instruments.pricing` 的派生快照仅作排查用途，**不得**作为业务读源；手工值仍为权威：`instruments.deposit` 列（含显式 0）、`pricing_overrides`、`pricing.shipping_fee` 由 `services.CalculatePricing` 合并进结果。缺 `merchant_pricing_configs` 行 = 内置 0/20/40% 模板；配置 `tiers: []` = 无档位（卡片回退 `daily_rate_cents/100`，即生效 base）。


#### 5.1.1.1 服务端价格排序 `sort`（#3047）

**接口**：`GET /api/public/instruments`（只新增查询参数 `sort`，**不新增端点、不改方法**，也不新增 `exclude_status` 等其它参数）。

`sort=price_asc|price_desc` 把「首页价格排序」的排序 owner 从前端迁到 SQL，使价格模式一次请求即可拿到已排序的第一页（首屏 50 条 + 无限滚动）。

**排序价（展示价）口径**——与前端 `frontend-mobile/src/utils/homeSort.js::getHomeDisplayPrice` 逐件一致，唯一期望来源是共享夹具 `backend/testdata/public_instruments_price_sort.json`：

1. **生效 base（元）** = `pricing_overrides.daily_rent`（>0 的 JSON 数值）→ `base_daily_rate`（分，÷100）→ `pricing.daily_rent`（元）；对齐 `services.CalculatePricing` 的优先级；
2. **展示价（元）** = `ROUND(生效 base × (100 - 当前商户配置最大档折扣) / 100, 2)`——与 `CalculatePricing` 逐档派生出的最小档价同一公式（#3181）；缺配置行 = 内置 0/20/40% 模板（折扣 40%），配置 `tiers: []` = 0%（展示价 = 生效 base）；
3. 生效 base 缺失（或 ≤0）→ 判为「无价」，**不得**借 `instruments.pricing` 存量快照造出价格；
4. **排序价与卡片展示价是同一个值**：**十进制 half-up 保留 2 位**（PG `ROUND(numeric, 2)` 语义）；前端由 `frontend-mobile/src/utils/pricing.js::roundYuanHalfUpTwo` 实现同一口径，**不得**用 `Number(raw.toFixed(2))`——双精度舍入在 `1.005`/`2.675` 上给出 `1.00`/`2.67`，与 PG 的 `1.01`/`2.68` 分叉（#2355 红线：显示价 ≠ 排序价）。
5. **折扣只由 Go 解析**：服务端用 `services.MaxTierDiscountPercent`（与 `CalculatePricing` 同一 `defaults` 合并 + `int()` 截断 + `clamp 0..100`）算出每租户折扣，再以绑定参数注入 `ORDER BY`；SQL 内**不得**重复解析配置 JSON（双口径）。
6. **快照不参与排序**：`instruments.pricing.tiers` 的历史值（如预生产 CB-117 的 135/114.75/101.25）不再影响排序位置或展示价。

**三段分段（顺序固定，`price_desc` 只反转第 1 段）**：

| 段 | 判定 | 排序键 |
|----|------|--------|
| 类 0 | `stock_status = 'available'` 且**有价** | 展示价（`price_asc` 升序 / `price_desc` 降序） |
| 类 1 | `available` 且**无价** | 稳定序 |
| 类 2 | **非** `available` | 稳定序，恒排于类 0/1 之后（`price_desc` 也不整体反转） |

**稳定序**：`sn ASC, id ASC`（两列**元组**比较；`sn` 为 NULL/空串时按 `''` 处理）。同价/无价/非可租均使用它，同一查询重复调用顺序一致。**禁止**用 `「sn + id」` 拼接字符串比较——该写法在 `SN-1` / `SN-10` 这类前缀关系上会把 `SN-10` 排到 `SN-1` 之前，与服务端元组序相反（#3056）。

> `sort_modes` 的期望序列由共享夹具 `backend/testdata/public_instruments_price_sort.json` 拥有；**双端都不许按实测输出回填**（否则负例注入不再转红，验收不成立）。

**可见性**：`sort` 模式下服务端**排除** `stock_status IN ('archived','lost')`（与前端 `normalizeHomeInstrumentPages` 的丢弃语义一致，保证 `total` 与实际页长自洽）。本端点**不新增** `exclude_status` 参数。

**缺省不回归**：`sort` 缺省或未知值 → `ORDER BY created_at DESC`，且**不过滤** `archived`/`lost`（与 #2451 契约一致）；`page` / `pageSize`（最大 100）/ `total` 语义不变，`sort` 只影响 `ORDER BY` 与归档/丢失过滤。


#### 5.1.1.2 响应字段投影 `fields=summary` 与透明压缩（#2995）

**接口**：`GET /api/public/instruments`（新增可选查询参数 `fields`；**不新增端点、不改方法**，排序/过滤/`total`/分页与 full 完全复用现有路径）。

`fields=summary` 返回首页卡片所需的 **10 个响应键**：`id`、`sn`、`category_name`、`level_name`、`cover_image`、`thumbnail`、`images`、`daily_rate_cents`、`pricing`、`stock_status`；省略 `description`、`site_*`、`tenant_*`、`category_id`、`level_id`、`base_daily_rate`、`total_price` 等非卡片字段。`pricing`/`daily_rate_cents`/`stock_status` 与 full 逐件相同；`images` 保持 JSON 数组字符串 wire 类型且最多 1 项（空值/非数组/坏 JSON 降级为 `[]`，不得 500）。缺省或未知 `fields` 值（如 `full` / `unknown`）按 full 21 键响应处理。

**透明压缩**：publicGroup 对 `Accept-Encoding: gzip` 做响应压缩——客户端接受 gzip 时返回 `Content-Encoding: gzip` 与 `Vary: Accept-Encoding`，解压后 JSON 与明文逐字相等；缺失 `Accept-Encoding` 或 `gzip;q=0` 时返回原明文且不设置 `Content-Encoding`；保留 `Cache-Control: no-store` 等 no-cache 头。


### 5.1.2 乐器详情

**接口**: `GET /api/public/instruments/:id`

**响应**: 同上单条乐器数据, 包含 `tenant_id` 用于购物车按租户分组

> **列表与详情同源（#3181）**：两个路由共用 `instrumentPricingView`，对同一乐器返回**逐字节相同**的 `pricing` 字符串（读时计算：`base_daily_rate` + 当前商户配置）。因此"列表最低档"与"详情档位表最低档"必然相等；商户配置改动对两者同时生效，已创建订单按 `pricing_breakdown` 冻结不受影响。

### 5.1.3 分类列表

**接口**: `GET /api/public/categories` — 公开分类（不限制 tenant）
**接口**: `GET /api/categories` — 全站统一分类，需已登录（不限 tenant，由 namespace_admin 统一管理）

### 5.1.4 网点列表

**接口**: `GET /api/public/sites`

### 5.1.5 顾客端乐器浏览（PC 顾客域，#3202）

**接口**: `GET /api/user/instruments`（列表）、`GET /api/user/instruments/:id`（详情）
**认证**: `authRequired`（租户来自 JWT `tid`；顾客只能看到本租户乐器）

**查询参数（列表）**:

| 参数 | 类型 | 说明 |
|------|------|------|
| page | int | 页码（默认 1） |
| pageSize | int | 每页数量（默认 20，最大 100） |
| category_id | string | 分类 ID（可选） |
| site_id | string | 网点 ID（可选） |
| level | string | 级别 ID（可选，按 `level_id` 过滤） |
| status | string | 乐器状态（可选） |
| sort | string | `price`（默认）/ `distance` / `rating`。**`price` 为读时计算价升序**，`distance` / `rating` 目前不排序 |

**响应字段（列表 `data.list[]` / 详情 `data`）**:

| 字段 | 类型 | 说明 |
|------|------|------|
| `pricing` | string(JSON) | **读时计算产物**（元语义，canonical 键集同 §5.1.1），不是 `instruments.pricing` 快照 |
| `daily_rent` | number | **最低档展示价（元）**——即卡片起价，与 `GET /api/public/instruments` 卡片最低档、`sort=price` 排序键同值 |
| `weekly_rent` | number | 7 天档日租 × 7（元） |
| `monthly_rent` | number | 30 天档日租 × 30（元） |
| `deposit` | number | 押金（元）；`instruments.deposit` 列非 NULL 即权威（含显式 0） |
| `base_daily_rate` | number | 生效基准日租（**分**，列原值） |

> **读时计算（#3202）**：顾客端列表 / 详情与公共列表 / 详情共用同一个 `instrumentPricingView` 计算体——「`base_daily_rate` 列（或 `pricing_overrides.daily_rent`）+ **当前商户配置**」实时派生，四个路由对同一乐器返回**逐字节相同**的 `pricing` 字符串。`instruments.pricing` 存量派生快照仅作排查用途，**不得**作为读源；也不得借快照 tiers 为无 base 的乐器造出价格（无 base → `pricing` 为 `{}`、`daily_rent = 0`）。

> **展示价与排序价同源**：`daily_rent` = `CalculatePricing` 逐档派生的最小档价，数值等于 `ROUND(生效 base × (100 − 当前商户配置最大档折扣) / 100, 2)`（十进制 half-up 两位，见 §5.1.1.1 口径）；`sort=price` 复用的正是该排序表达式，因此「页面展示价」与「排序键」不可能分叉（#2355 红线）。

> **周/月租按档位派生（#3202）**：`weekly_rent` / `monthly_rent` 由档位表派生——取「`days_max >= 租期` 的最小 `days_max` 档」的日租乘以 7 / 30；`days_max < 0` 为无上限兜底档；配置 `tiers: []` 时回退生效 base。历史实现里的硬编码系数（日租 × 7 × 0.9 / × 30 × 0.8）已删除，与下单档位计价同源。

> **配置与冻结**：缺 `merchant_pricing_configs` 行 = 内置 0/20/40% 模板；配置读取失败按「回退默认模板 + WARN 日志」处理（不 500、不伪造价格）；商户配置变更即时生效，且不改写任何乐器行。**已创建订单**按订单自身的 `pricing_breakdown` 冻结，读路径不改写订单。

> **字段集合不变**：本端点不新增、不删除响应字段（不新增 `daily_rate_cents`），PC 前端 `frontend-pc/src/pages/InstrumentListUser.jsx` / `InstrumentDetailUser.jsx` 零改动，只消费上述四个价格字段。


---



### 5.2 乐器分类

**接口**: `GET /api/instruments/categories`

**响应**:
```json
{
  "code": 20000,
  "data": [
    {
      "id": "cat-01",
      "name": "钢琴",
      "icon": "piano.png",
      "children_count": 5
    },
    {
      "id": "cat-02",
      "name": "弦乐器",
      "icon": "string.png",
      "children_count": 8
    }
  ]
}
```

---

### 5.3 二级分类

**接口**: `GET /api/instruments/categories/:parentId/items`

**响应**:
```json
{
  "code": 20000,
  "data": [
    {
      "id": "sub-01",
      "name": "雅马哈立式钢琴",
      "brand": "Yamaha",
      "model": "U1",
      "min_price": 300,
      "stock_count": 15
    }
  ]
}
```

---

### 5.4.0 乐器列表查询与字段（#2043）

- **`GET /api/instruments`**：`?status=` 取值 `available|rented|maintenance|lost|delisted|sold`（可多值/逗号分隔）；分页 `page`/`page_size`
- **实际参数（#2140 校正）**：`page`/`pageSize`（服务端分页，pageSize ≤100）、`sn`（模糊）、`category_id`（含后代）、`level_id`、`stock_status`（等值）、**`exclude_status`（csv，`stock_status NOT IN`）**、`sort`（`sort_order`(默认) / `created_at` / `-created_at`）
- **返回字段（关键）**：`sn`（**识别码**，前端「识别码」列）、`site_name`（所属网点）、`category_name`、`level_name`、`stock_status`(=`status`)、`images`/`thumbnail`、`base_daily_rate`（原始配置，分）
- **价格字段条件输出（#3568）**：`canViewPrice = middleware.CanViewInstrumentPrice(ctx)`（`merchant_admin`/`site_admin` 或系统级读旁路 `system_admin`/`platform_staff`）。**非管理角色响应省略六个价格键**：`base_daily_rate`、`pricing`、`resolved_daily_rate`、`deposit`、`deposit_reduced`、`overdue_daily_fee`；并跳过把 `instrument.Pricing` 合并进 `specifications[0]`（防止经 specs 泄漏价格）。非价格字段（`id`/`sn`/`category_name`/`level`/`site_name`/`status`/`images`/`thumbnail`/`properties`/`stock`/`specifications` 等）与分页/筛选/数据范围行为不变；管理角色与系统级角色响应与旧版逐字段相同。
- **价格字段（#2528）**：
  | 字段 | 类型 | 语义 |
  |------|------|------|
  | `resolved_daily_rate` | int64（分） | **标准日租金**（pricing-v2 生效值：`resolveDailyRateCents` → `CalculatePricing`，含 `pricing_overrides.daily_rent` 覆盖）。`0` = 无法解析（pricing-v2 对同一乐器返回 `40004`）。前端列名「标准日租金」，展示走 `formatCents`（分→元） |
  | `deposit` | int64（分）或 `null` | 与 pricing-v2 **同一函数**产出（`pricingResponseWithInstrument`）：`instruments.deposit` 非 nil 即权威（**含显式 0**），NULL 才回落商户定价。`null` = 无法解析（不伪造 0） |
  | `deposit_reduced` | int64（分）或 `null` | `instruments.deposit_reduced` 原值；`null` = 无差额档，`0` = 显式零差额 |
  | `overdue_daily_fee`（#2537） | int64（分）或 `null` | **逾期租金**（pricing-v2 生效值）：与 pricing-v2 **同一条计算链**（`CalculatePricing` overrides → `pricing` JSONB 回落 → 配置默认），由 `instrumentListPriceFields` 透出。`null` = 无法解析（无基础日租/定价缺失），前端显示 `-`；**禁止**前端自行解析 `pricing` JSONB |
- **图片取源（#2528）**：`thumbnail`（`instrument_media` 优先 `is_display=true`）→ `poster` → `images[0]`（旧 JSONB，仅兼容回落）。前端不得再用 `images` 作为首选源，也不得引用未入库的静态占位文件
- ⚠️ 该接口**不返回 `name`**：列表「名称」列应显示**识别码(sn)**（#2043 合并页据此对齐）
- ⚠️ 列表金额**一律为分**（`models.Cents`）：前端必须经 `frontend-pc/src/utils/money.js` 的 `formatCents` 换算，禁止裸 `toLocaleString()`（#2528：曾放大 100 倍）

### 5.4 乐器列表

**接口**: `GET /api/instruments`

**权限**: `instrument:read`（路由保持）。#3568：非库存管理角色（`site_member`/`merchant_staff`/`repair_technician`/`customer`）仍可读非价格字段，但响应省略上述六个价格键（旧 `instrument:delete` 位不影响判定）。

**请求参数**（#2140 校正为实际实现）:
| 参数 | 类型 | 说明 |
|------|------|------|
| page | int | 页码（默认 1） |
| pageSize | int | 每页条数（1-100，默认 20） |
| sn | string | 识别码模糊匹配（ILIKE） |
| category_id | string | 分类 ID（含全部后代分类） |
| level_id | string | 级别 ID |
| stock_status | string | 库存状态等值筛选 |
| exclude_status | string | 排除状态（csv）→ `stock_status NOT IN`；#2140 角色状态范围服务端实现 |
| sort | string | `sort_order`(默认) / `created_at` / `-created_at` |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "instr-001",
        "name": "雅马哈立式钢琴 U1",
        "cover_image": "piano.jpg",
        "level": "professional",
        "level_name": "专业级",
        "monthly_rent": 800,
        "total_price": 50000,
        "deposit": 5000,
        "stock_status": "available" // available, rented, maintenance, archived, lost
      }
    ],
    "total": 120
  }
}
```

**排序说明（#1797 / #2241）**：
- 默认排序（方案 A，分类内排序）：`category_id ASC, sort_order ASC, created_at DESC, id ASC`——先按分类分组，组内按 `sort_order`（存量 0 值退化为创建时间倒序）
- `sort` 参数：`sort_order`（默认）/ `created_at` / `-created_at` / `+created_at`
- 同分类（category_id）内可通过 `PUT /instruments/:id/sort` 调整顺序（组内换位 + 序号重排）

---

### 5.4.1 乐器分类内排序

**接口**: `PUT /api/instruments/:id/sort`

**权限**: `instrument:update`

**请求体**:
```json
{
  "direction": "up"
}
```
`direction`: `up`（上移）| `down`（下移）

**逻辑（#2241 方案 A）**:
- 同 `category_id` 组内（NULL 视作独立组）按**列表默认可见顺序**（`sort_order ASC, created_at DESC, id ASC`）定位当前记录与相邻记录，**组内换位**后把整组 `sort_order` 重排为 `1..N`（消除旧实现 0 → 1/2 的值域跳变与跨组位移）
- 范围与列表同口径（tenant + 可见 org/site 范围）；顶层管理员（JWT `tid` 为空）在可见范围内同样可排序，不再 `40400`
- 边界：已在首位上移 / 已在末位下移 → `40002` + **英文机器可读 message**：`already first` / `already last`（前端映射为 warning「已在最前 / 已在最后」）
- 租户隔离：其他租户乐器 id → `40400`

**成功响应**:
```json
{
  "code": 20000,
  "sort_order": 1
}
```
（`sort_order` 为移动后的新序号）

**错误响应**:
```json
{ "code": 40002, "message": "已在最前" }
{ "code": 40400, "message": "instrument not found" }
```

---

### 5.5 乐器详情

**接口**: `GET /api/instruments/:id`

**权限**: `instrument:read`。#3568：`!middleware.CanViewInstrumentPrice(ctx)` 时不返回 `base_daily_rate`、`total_price`、`pricing`（也不计算 fallback pricing，不返回 `pricing` 键）；其余字段/媒体/关联订单摘要保持。管理角色与系统级角色保持既有全量字段。

**数据范围**: 详情读取按乐器可见范围判定（#3246），复用 by-ID 写哨兵（本网点 / 本商户子树；`system_admin`/`platform_staff` 不限）：同租户越权 → `403 / 40300`（文案「无权操作该乐器：超出当前账号的数据范围」）且不返回数据；跨租户/不存在 → `404 / 40400`（不泄露存在性）。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "instr-001",
    "name": "雅马哈立式钢琴 U1",
    "brand": "Yamaha",
    "level": "professional",
    "level_name": "专业级",
    "description": "专业级立式钢琴，适合进阶学习...",
    "images": ["img1.jpg", "img2.jpg", "img3.jpg"],
    "video": "intro.mp4",
    "poster": "https://example.com/poster.jpg",
    "specifications": {
      "material": "实木",
      "size": "121cm",
      "suitable": "进阶学习者"
    },
    "repair_status": "repair_pending",
    "repair_worker_id": null,
    "repair_worker_name": null,
    "pricing": {
      "monthly_rent": 800,
      "deposit": 5000,
      "total_price": 50000,
      "discounts": {
        "3_months": 1.0,
        "6_months": 0.98,
        "12_months": 0.95
      }
    },
    "available_sites": [
      {
        "id": "site-001",
        "name": "北京朝阳店",
        "distance": 1200
      }
    ]
  }
}
```

**维修字段说明**（#1868）：

| 字段 | 类型 | 说明 |
|------|------|------|
| `repair_status` | string | 维修状态：`repair_pending`（待维修）/ `repair_in_progress`（维修中）/ `repair_completed`（已修复）/ `""`（不在维修流程）。维修工作流页面的操作按钮（开始维修/记录/验收）依赖该字段驱动 |
| `repair_worker_id` | uuid\|null | 维修负责人用户 ID，无负责人时为 `null` |
| `repair_worker_name` | string\|null | 负责人姓名（#1873：`repair_worker_id` 存储 IAM sub，按 `users.iam_sub` 解析，回退链 `name → username → phone`；无负责人或查无此人时为 `null`） |

---

### 5.5.1 创建乐器

**接口**: `POST /api/instruments`

**权限**: `instrument:create`（main.go:389）；#3568：非管理角色（`!middleware.IsInventoryManager(ctx)`）请求任一价格字段（`pricing`/`base_daily_rate`/`total_price`/`deposit`/`deposit_reduced_enabled`/`deposit_reduced` 非 nil）→ `403 / 40300` 且零写入；不带价格字段的普通乐器档案创建仍允许。

**请求体**（`CreateInstrumentRequest`）：`category_id`（`binding:"required"`，instrument.go:23）+ `level_id`（业务校验必填，instrument.go:258-265）**双必填**；实测预生产 214/214 条乐器双字段均非空。其余字段可选。`status` 字段**创建端不读**（固定 `available`，instrument.go:336），无需传。
```json
{
  "category_id": "cat-001",
  "level_id": "lvl-professional",
  "sn": "SN20260701-001",
  "site_id": "site-001",
  "description": "专业级立式钢琴...",
  "base_daily_rate": 45,
  "total_price": 5000,
  "deposit": 300,
  "pricing": {
    "daily_rent": 45,
    "deposit": 300,
    "overdue_daily_fee": 45
  },
  "video": "",
  "poster": "",
  "images": [],
  "specifications": [{"key": "material", "value": "实木"}],
  "properties": {"品牌": ["雅马哈"], "型号": ["U1"]}
}
```

**金额单位（#2045 契约，对齐 #1750/#1755/#1987）**:

| 请求字段 | 单位 | 后端处理 |
|---------|------|---------|
| `base_daily_rate` | **元** | `ToCentsPtr` ×100 存分（instrument.go:416-418） |
| `total_price` | **元** | `ToCentsPtr` ×100 存分（instrument.go:419-421） |
| `deposit` | **元** | 传值（含 0）即 `ToCentsPtr` 落 `instruments.deposit` 列；0=显式零押金（2026-11-20 紧急修订）。缺省=不更新；历史 `0` 且 `pricing.deposit>0` 仍回落定价 | 
| `deposit_reduced_enabled` | bool | 是否启用差额档；`true` 时 `deposit_reduced` 必填（≥0） | 
| `deposit_reduced` | **元** | 差额押金；`enabled=false` 或未传=清空/NULL；0=差额 0；必须 ≤ 全额 |
| `pricing` | **元** | 整体 JSON 序列化存 `instruments.pricing` JSONB（instrument.go:401-411） |

**成功响应**:
```json
{ "code": 20100, "data": { "id": "instr-uuid", "sn": "SN20260701-001" } }
```

**错误响应**:
```json
{ "code": 40002, "message": "参数不合法：分类不能为空" }
{ "code": 40300, "message": "无权设置乐器价格字段" }  // #3568 非管理角色携带价格字段
{ "code": 40001, "message": "level_id is required" }  // 业务校验（ShouldBindJSON 成功后的必填判断），保持 40001
{ "code": 40005, "message": "invalid pricing format: ..." }
{ "code": 40901, "message": "识别码已存在" }
{ "code": 50000, "message": "failed to create instrument: ..." }
```

---

### 5.5.2 更新乐器

**接口**: `PUT /api/instruments/:id`

**权限**: `instrument:update`（main.go:371）；#3568：非管理角色请求任一价格字段 → `403 / 40300` 且零 DB 写入；不带价格字段的普通编辑仍允许，且不触碰既有价格列（保留原定价）。

**数据范围**: 编辑按**乐器可见范围**判定（#3241），与列表同一谓词：网点域员工（`business_role` = `site_admin` / `site_member`）只能改**本网点**（含其全部 `site_members` 网点）的乐器；商户管理员（`merchant_admin`）限**本商户子树**；`system_admin` / `platform_staff` 不限。目标乐器存在但不在可见范围内 → `403 / 40300` 且零写入；跨租户目标仍返回 `404 / 40401`（不泄露其他租户存在性）。

**请求体**（`UpdateInstrumentRequest`，partial update）：**指针字段区分「未传（nil，不更新）」与「显式清空（空串/0，需谨慎）」**。字段同 `POST` 减去 `category_id` 必填约束。`pricing` / `base_daily_rate` / `total_price` / `deposit` 的处理：
- `pricing`：传入即**无条件覆盖**整个 JSONB（instrument.go:671-674）——必须携带完整 pricing 对象，仅改部分键会导致其余键丢失。**写入权威位置即删除 `pricing_overrides` 的同名键**（与 §5.6.2「显式设置优先」同口径，#3198）：本次提交的 `pricing` 键在权威侧生效，历史同名 override 必须清除，否则读路径 override 优先会让「接口 200 + 已改」与「生效值不变」并存；未提及的 override 键（如 `deposit_reduced`、`shipping_fee`、历史未知键）**全部保留**。
- `base_daily_rate` / `total_price`：传入且 `> 0` 时按 **元** `ToCentsPtr` 转分更新（instrument.go:677-681）。`base_daily_rate > 0` 在写列的同时**删除 `pricing_overrides.daily_rent`**（键映射 `base_daily_rate` → `daily_rent`，#3198）；`total_price` 无对应的 override 键，不参与清理。
- `deposit`：传值（含 0）时更新 `instruments.deposit` 列（#2321；0=零押金乐器）。写列 + `pricing.deposit`（元）的同时**删除 `pricing_overrides.deposit`**（键映射 `deposit` → `deposit`，#3198）。
- `deposit_reduced_enabled` + `deposit_reduced`：启用/关闭差额档；`deposit_reduced` 0 有效，必须 ≤ 全额。
- `properties`：传入即删除重建乐器属性关联（instrument.go:733-743）。

> **override 清理的键集合（#3198）**：只删除**本次请求实际写入权威位置**的键——`pricing` 的全部键 ∪ `deposit` ∪ `daily_rent`（`base_daily_rate > 0` 时）。不做「按历史 override 全键重建」，因此未提及的键不会被隐式删除；历史 `pricing_overrides` 为空 / `null` / `{}` 时不写该列。

**成功响应**:
```json
{ "code": 20000, "data": { "id": "instr-uuid", "sn": "SN20260701-001" } }
```

**错误响应**:
```json
{ "code": 50001, "message": "instrument is missing tenant_id" }
{ "code": 50000, "message": "failed to update instrument: ..." }
{ "code": 50000, "message": "pricing_overrides 内容损坏，无法清理同名键（拒绝静默覆盖）" }
{ "code": 40300, "message": "无权操作该乐器：超出当前账号的数据范围" }
```

> `pricing_overrides` 内容损坏（非合法 JSON 对象）且本次请求写入了价格键时，端点返回 `500 / 50000` 且**零写入**（fail-closed，#3198）：既不静默跳过清理（会复现「200 但生效值不变」），也不静默重建为空对象（会丢数据）。解析细节只写服务端日志，不出现在响应文案里（`scripts/scan-ascii-messages.sh` 表达式闸口径：用户可见文案不直出上游原文）。

**⚠️ 乐器金额单位契约（#2045）**：**请求（POST/PUT）输入均为元**、后端 `ToCentsPtr` 转分存库；**GET 读取**（`GET /api/instruments/:id`）顶层 `base_daily_rate` / `total_price` 返回**分**（api.go:156-157），顶层**无 `deposit` 字段**（押金仅在 `pricing` JSONB 内，元语义）；`pricing` JSONB（L829 契约矩阵）为**元**语义。**前端展示/回填必须走共用函数 `toYuan` 分→元，禁止内联 `/100`**（frontend-pc/src/utils/money.js）。全链路：DB 分 ⇄ GET 分 → toYuan(元) → PUT 元 → ToCentsPtr(分)。

---

### 5.6 阶梯定价方案

**接口**: `GET /api/instruments/:id/pricing`

**权限**: `instrument:read` + `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568 管理角色守卫；非管理角色 → `403/40300`）。

**数据范围**: 本端点是静态桩（返回硬编码套餐，不读取任何乐器行），不参与乐器可见范围判定（#3246）：始终 `200 / 20000`，不因乐器不存在或越权变 `403 / 404`。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "entry_level": {
      "monthly_rent": 300,
      "deposit": 2000,
      "service_coverage": ["基础清洁", "免费调音 1 次/年"]
    },
    "professional_level": {
      "monthly_rent": 800,
      "deposit": 5000,
      "service_coverage": ["深度清洁", "免费调音 2 次/年", "免费维修"]
    },
    "master_level": {
      "monthly_rent": 2000,
      "deposit": 10000,
      "service_coverage": ["专家精调", "无限次调音", "免费维修", "上门保养"]
    }
  }
}
```

---

### 5.6.1 阶梯定价方案 V2（含分阶段计价）

**接口**: `GET /api/public/instruments/:id/pricing-v2`（公开只读投影）；管理端 `GET /api/instruments/:id/pricing-v2` 另需 `instrument:read` + `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568 管理角色守卫）。

**数据范围（管理端，#3246）**: 按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300`（文案「无权操作该乐器：超出当前账号的数据范围」）；跨租户/不存在 → `404 / 40400`。

> **#1755/#2321 单位**：响应金额字段（`base_daily_rate` / `tiers[].daily_rate` / `deposit` / `deposit_reduced` / `shipping_fee` / `overdue_daily_fee`）为**分**（前端 /100 显示）；`deposit` 为权威全额（`instruments.deposit` 优先，含 0），`deposit_reduced` 为 null（无差额档）或分。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "base_daily_rate": 100,
    "deposit": 2000,
    "deposit_reduced": 800,
    "shipping_fee": 50,
    "overdue_daily_fee": 150,
    "tiers": [
      { "days_max": 30, "daily_rate": 100 },
      { "days_max": 90, "daily_rate": 85 },
      { "days_max": 365, "daily_rate": 70 },
      { "days_max": 0, "daily_rate": 55 }
    ]
  }
}
```

> **注**: `days_max=0` 表示无上限（即超过 365 天后按此费率）。
>
> **押金计算**：ratio 模式下优先级为：
> 1. 用户手动录入押金（最高优先级）
> 2. 有总价时：`deposit = total_price × deposit_ratio`（`deposit_ratio` 默认 0.3，即总价 30%）
> 3. 仅日租金时：`deposit = base_daily_rate × deposit_multiplier`（`deposit_multiplier` 默认 7，即 7 倍日租金）
>
> 两参数可在商户定价策略中分别配置。网点管理员可通过批零价覆盖手动修改押金金额。

---

### 5.6.2 批量设价

**接口**: `PUT /api/instruments/batch-pricing`

**权限**: `ADMIN` / `OWNER` / `site_admin`（服务端 `RequireRole("ADMIN","OWNER","site_admin")`；租户范围由 JWT 作用域限定；#3568 保持既有管理角色守卫，非管理角色 403）

**数据范围（#3246）**: 逐条乐器按可见范围判定（本网点 / 本商户子树）；同租户越权条目进 `failed[]`，`reason = "access denied"` 且零写库；跨租户/不存在保持 `reason = "not_found_or_forbidden"`（不泄露存在性）。整批仍返回 `200 / 20000` 部分成功语义（越界不返回整批 `403 / 40300`）

**请求 Body**（#2519 Rev.5 + #2711：四个显式字段，金额单位**元**）:
```json
{
  "items": [
    { "id": "instr-001", "base_daily_rate": 100, "deposit": 800 },
    { "id": "instr-002", "overdue_daily_fee": 120 },
    { "id": "instr-003", "deposit_reduced_enabled": true, "deposit_reduced": 500 }
  ]
}
```
- `items`: **必填**（1–500 项），每项含 `id`（必填）与至少一个显式字段：
  - `base_daily_rate`（日租金，元，必须 > 0；写 `base_daily_rate` 列 + `pricing.daily_rent` 元值）
  - `overdue_daily_fee`（逾期日租金，元，必须 > 0；写 `pricing.overdue_daily_fee` 元值，无独立列）
  - `deposit`（押金（全额），元，允许 0 = 显式零押金；写 `deposit` 列 + `pricing.deposit` 元值）
  - `deposit_reduced_enabled` / `deposit_reduced`（差额押金，元，允许 0 = 显式零差额；**只写 `deposit_reduced` 列**，无 JSONB 镜像、无 override 键）
- **显式设置优先**：写入权威位置的同时删除 `pricing_overrides` 中的同名键，避免历史 override 屏蔽新值。
- 旧的 `overrides` 入参**已由兼容层接管（#3183）**：见下方「旧客户端 `overrides` 兼容层（#3183）」。只传 `overrides` 的条目按兼容层展开后落库（未识别键按键合并回 `pricing_overrides`）。
- 详情页「价格设定 → 逾期日费」也走本端点（显式 `overdue_daily_fee`），不再使用 `overrides`（#2519 Rev.7）。

#### 旧客户端 `overrides` 兼容层（#3183）

**背景**：预生产事故——旧前端包把逾期日租金放在 `overrides` 里提交，新请求结构已无该字段，Gin 静默丢弃；但同批 `base_daily_rate` 仍写入成功，响应 `updated:1, failed:[]`，旧包只判 `code===20000` → 提示「价格已更新」而目标字段从未落库。为让「写价失败在任何客户端版本下都不可能静默」，`overrides` 重新被消费。

**映射表**（显式字段优先：同一条里两者并存时用显式值，override 侧仍计入 WARN 键名）：

| 旧客户端键 | 展开目标 | 写入位置 |
|---|---|---|
| `daily_rent` | `base_daily_rate` | `instruments.base_daily_rate`（分）+ `pricing.daily_rent`（元） |
| `overdue_daily_fee` | `overdue_daily_fee` | `pricing.overdue_daily_fee`（元） |
| `deposit` | `deposit` | `instruments.deposit`（分）+ `pricing.deposit`（元） |

- `shipping_fee` 与其余未识别键：**按键合并**回 `pricing_overrides`（保留旧客户端效果，不清除其它键）。
- 展开后的显式字段与新版一致地删除 `pricing_overrides` 同名键（避免遗留 override 屏蔽新值）。
- 键值不是数字（字符串 / 对象 / 数组）→ 该键忽略（不 panic、不写脏值），仍计入 WARN 键名。
- 可观测：`WARN:LEGACY_OVERRIDES instrument=<id> keys=<key1,key2>`（键名排序后逗号分隔），用于统计旧客户端占比。
- **下线条件**：新版 PC 全量上线 **且** 连续 14 天无 `WARN:LEGACY_OVERRIDES` 日志 → 另立 Issue 删除兼容层（本端点保留显式字段契约）。

**差额押金判定矩阵（#2711）**:

| `deposit_reduced_enabled` | `deposit_reduced` | 行为 |
|---|---|---|
| `false` | 任意（含负数/越界） | **不改**，也不校验（短路优先于一切 `deposit_reduced` 校验；与单条 `PUT /api/instruments/:id` 的 `false`=清空**刻意不同**） |
| 缺省 | 缺省 | **不改**（该条若无其它字段 → `failed[]{reason:"no_fields"}`） |
| `true` | 缺省 | **请求级** `400 / 40002`：`差额押金必须填写金额（deposit_reduced）`，整批零写入 |
| 缺省 | 有值 | 写入（沿用单条 PUT 的「隐式启用」语义） |
| `true` | 有值 | 写入 |
| 非 `false` | `< 0` | **请求级** `400 / 40002`：`差额押金不能为负数（deposit_reduced）`，整批零写入 |

**上界比较基准解析顺序（差额押金 ≤ 全额押金）**:
1. 本项请求携带 `deposit` → 与该值比较；越界 → **请求级** `400 / 40002`：`差额押金不能大于全额押金（deposit_reduced > deposit）`，整批零写入；
2. 否则取该乐器库内 `instruments.deposit` → 逐项比较；越界 → 该条进 `failed[]{reason:"invalid_deposit_reduced"}`，同批其它条仍生效；
3. 库内 `instruments.deposit` 为 `null` → 无法证明上界 → 该条进 `failed[]{reason:"deposit_not_configured"}`，**不得按 0 处理**（0 会把任何正差额判成越界）。

「请求级 400」全部在写入循环之前完成并直接返回，因此对整批**零副作用**；「逐项 `failed[]`」沿用 #2519 D3 的部分失败语义。

**响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "updated": 1,
    "failed": [{ "id": "instr-002", "reason": "not_found_or_forbidden" }]
  }
}
```
- `updated`: 实际更新条数。
- `failed[]`: 逐条失败原因（机器可读），**禁止静默跳过**。取值：
  `not_found_or_forbidden` / `invalid_base_daily_rate` / `invalid_overdue_daily_fee` /
  `invalid_deposit` / `invalid_deposit_reduced` / `deposit_not_configured` / `no_fields` /
  `query_failed` / `update_failed`。

**已知边界**:
- 周租 / 月租与 `increase` / `decrease` / `multiply` 运算仍未实现（模型无字段，另立设计）。
- 逾期费 `0` 目前无法表达「免收」（`CalculatePricing` 把 0 当未配置）。
- 前端唯一实现为 `frontend-pc/src/utils/batchPricing.js`（`BATCH_PRICE_FIELDS` / `emptyBatchPricingValues` /
  `buildBatchPricingPayload` / `batchPricingFeedback`），库存监控页与乐器列表页共用，禁止各页自拼 payload；
  渲染（依赖态/缩进/提示文案）唯一 owner 为 `frontend-pc/src/components/BatchPricingFields.jsx`（#2711）。
- 历史缺陷（#2514）：旧前端调用 `PUT /api/instruments/batch/price`（不存在）并发送 `{ids, price_type, amount, operator}` → 恒 404；#2519 起 UI 改为「三项并列 + 逐项开关」（#2711 起为四项，差额押金视觉缩进从属于押金（全额））。

### 5.6.3 批量修改库存状态

**接口**: `PUT /api/instruments/batch/status`

**权限**: `instrument:update`（cus_perm，租户作用域由 JWT 限定）。单条 `PUT /api/instruments/:id/status` 自 #2519 起不再要求 DebugMode。

**数据范围（#3246）**: 逐条按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `failed[].reason = "access denied"` 且零写库；跨租户/不存在保持 `not_found_or_forbidden`；批量端点仍为 `200 / 20000` 部分成功（超出范围不返回整批 `403 / 40300`）。

**请求 Body**:
```json
{ "ids": ["instr-001", "instr-002"], "status": "maintenance" }
```
- `ids`: 1–500 个乐器 ID。
- `status`: 合法值 `available` / `rented` / `maintenance` / `archived` / `lost`。

**响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": { "updated": 2, "failed": [] }
}
```
- 单条不存在或跨租户 → `failed[]` 的 `reason=not_found_or_forbidden`（不泄漏其它租户的存在性）。
- 同租户但超出乐器可见范围 → `failed[]` 的 `reason=access denied`（对应单条 `403 / 40300`，零写库，#3246）。
- 非法 `status` **不整体报错**：HTTP 200 / `code=20000`，逐项进 `failed[]{ "reason": "invalid_status" }`（#2519 Rev.7 D13，与实现一致）。
- `failed[]` reason 全集（6 个，机器可读）：`invalid_status` / `not_found_or_forbidden` / `access denied` / `invalid_id` / `duplicate_id` / `update_failed`。
  - `invalid_id`：id 为空串；`duplicate_id`：同一请求内重复 id（只处理首次，其余显式上报）。
- `ids` 为空或超过 500 → `400 40002`。

---

### 5.6.4 租金设定批量保存

**接口**: `PUT /api/inventory/rent-setting/batch`

**权限**: `authRequired` + `inventoryRequired` 组级 `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568；仅管理角色，JWT 作用域由 `middleware.ApplyOrgScope` 限定，越界 id 按 `not_found_or_forbidden` 逐条上报，不泄漏存在性）

**请求 Body**（金额单位**元**）:
```json
{
  "items": [
    { "id": "instr-001", "daily_rent": 150, "deposit": 800, "overdue_daily_fee": 20 },
    { "id": "instr-002", "deposit_reduced_enabled": true, "deposit_reduced": 500 }
  ]
}
```
- `items`: **必填**（1–500 项），每项 `id` 必填（`{}` → `400 / 40002`）。
- `daily_rent`（元）：`<= 0` 视为**未提供**（不写、不报错）。
- `overdue_daily_fee`（元）：`> 0` 写入；`== 0` 回退为本次 `daily_rent`（历史语义，**保留**）；`< 0` → 该条 `failed[]{reason:"invalid_overdue_daily_fee"}`。
  - **回退即清理（#3193 D1）**：回退生效时**同时删除** `pricing_overrides.overdue_daily_fee`。回退值写入 `pricing`（权威位置）后，若历史同名 override 仍保留，读路径（override 优先，见 `services.CalculatePricing`）会继续取旧值 → 接口 200 + `updated:1`、`pricing` 已改但**生效值不变**，且租金设定列表（只读 `pricing`）与结算金额互相矛盾。与 §5.6.2「显式设置优先：写入权威位置的同时删除 `pricing_overrides` 中的同名键」同口径。
- `shipping_fee`（元）：`>= 0` 写入（0 = 免运费）；`< 0` → `failed[]{reason:"invalid_shipping_fee"}`。
- `deposit`（元，可选）：显式提供才写（缺省不重算，#2444）；`< 0` → `failed[]{reason:"invalid_deposit"}`。
- `deposit_reduced_enabled` / `deposit_reduced`（元）：`true` 时必须有非负金额，否则该条 `failed[]{reason:"invalid_deposit_reduced"}`（**逐条失败**，其余条目仍生效；此前为循环中途 `400` 整批返回）；`false` 清空该列。
- **`pricing_overrides` 按键合并（#3183 / #3193）**：只更新本次实际写入的键（`daily_rent` / `deposit` / `shipping_fee` / `overdue_daily_fee`），**本次写入的同名键会被删除**（含逾期回退这种隐式写入的 `overdue_daily_fee`，见上）；**未提及的键（`deposit_reduced`、历史未知键）全部保留**，不做未提及键的删除。
- **写侧三分判定表**（`overdue_daily_fee`）：

  | 请求值 | 判定 | `pricing.overdue_daily_fee` | `pricing_overrides.overdue_daily_fee` |
  |---|---|---|---|
  | `> 0` | 显式写入 | 写入请求值 | 写入同名键（`set`） |
  | `== 0` 且 `daily_rent > 0` | 回退日租 | 写入本次 `daily_rent` | **删除同名键**（`remove`） |
  | `== 0` 且 `daily_rent <= 0` | 未提及 | 不写 | 不删（历史值原样保留） |

**响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "updated": 1,
    "failed": [
      { "id": "instr-002", "reason": "invalid_overdue_daily_fee" }
    ]
  }
}
```
- `failed` 恒为数组（无失败时为 `[]`，不返回 `null`）；**禁止静默跳过**失败条目。
- `failed[]` reason 词表（机器可读）：
  `not_found_or_forbidden` / `query_failed` / `marshal_failed` / `update_failed` /
  `invalid_daily_rent` / `invalid_overdue_daily_fee` / `invalid_shipping_fee` /
  `invalid_deposit` / `invalid_deposit_reduced`。
  - `invalid_daily_rent` 为保留位：`daily_rent <= 0`（含负数）按「未提供」处理，不产生该 reason。
- `pricing_overrides` 历史内容不是合法 JSON → 该条 `failed[]{reason:"marshal_failed"}`，**不得**静默重建为空对象（会丢数据）。
- 前端唯一反馈实现为 `frontend-pc/src/utils/batchPricing.js` 的 `batchPricingFeedback` / `failedIds`；失败条目必须提示原因且保持可编辑，禁止显示纯成功提示。

---

### 5.7 乐器管理扩展

#### 5.7.1 检查乐器 SN 码

**接口**: `GET /api/instruments/check`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| sn | string | SN 码 |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "available": true,
    "message": "SN 码可用"
  }
}
```

#### 5.7.2 更新乐器状态

**接口**: `PUT /api/instruments/:id/status`

**权限与数据范围（#3246）**: `instrument:update`；按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300`（文案「无权操作该乐器：超出当前账号的数据范围」）且零写库；跨租户/不存在 → `404 / 40400`。

**报废说明（#3246）**: `POST /api/instruments/:id/scrap`（`instrument:update`）同样按乐器可见范围判定（本网点 / 本商户子树）：同租户越权 → `403 / 40300` 且零写库；跨租户/不存在 → `404 / 40400`。

**请求 Body**:
```json
{
  "status": "maintenance",
  "reason": "用户报修"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "asset_id": "instr-001",
    "old_status": "renting",
    "new_status": "maintenance",
    "updated_at": "2026-03-22T10:00:00Z"
  }
}
```

#### 5.7.3 下载导入模板

**接口**: `GET /api/instruments/import/template`

**响应**: Excel 文件流

---

#### 5.7.4 乐器删除

**接口**: `DELETE /api/instruments/:id`

**权限**: `instrument:delete` + `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568 管理角色守卫；非管理角色即使旧 token 带 `instrument:delete` 位也 403/40300）。

**说明**: 删除单个乐器。乐器有关联订单或正在使用时拒绝删除。删除按**乐器可见范围**判定（#3241）：网点域员工限本网点（含其全部 `site_members` 网点）、商户管理员限本商户子树；目标存在但不在范围内 → `403 / 40300` 且零写库；跨租户目标仍是 `404 / 40400`。

**响应（成功）**:
```json
{ "code": 20000, "message": "乐器已删除" }
```

**错误码**（machine-readable English message，前端按 #1675 L1 映射）:

| code | message | 前端显示 |
|------|---------|---------|
| 40300 | `无权操作该乐器：超出当前账号的数据范围`（中文，前端 L2 原样透传） | 无权操作该乐器：超出当前账号的数据范围 |
| 40400 | `instrument not found` | 乐器不存在 |
| 40900 | `instrument in use` | 乐器正在使用中，无法删除 |
| 40901 | `instrument has linked orders` | 乐器存在关联订单（历史交易），无法删除 |
| 50000 | `delete instrument failed` | 删除乐器失败，请重试 |

---

#### 5.7.5 批量删除乐器

**接口**: `DELETE /api/instruments/batch`

**权限**: `instrument:delete` + `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568 管理角色守卫）。

**说明**: 批量删除乐器，部分成功语义——逐个 ID 独立校验。每个 ID 的可见范围判定与单条删除一致（#3241）：不可见 → `failed[].reason = access denied` 且该行保留。

**请求 Body**:
```json
{
  "ids": ["uuid-1", "uuid-2", "uuid-3"]
}
```

**响应**:
```json
{
  "code": 20000,
  "deleted": ["uuid-1"],
  "failed": [
    { "id": "uuid-2", "reason": "instrument has linked orders" },
    { "id": "uuid-3", "reason": "access denied" }
  ]
}
```

| 字段 | 说明 |
|------|------|
| `deleted` | 成功删除的 ID 列表 |
| `failed` | 删除失败的列表，每项含 `id` + `reason`（machine-readable English，前端按 L1 映射；`access denied` 对应 `403 / 40300`「无权操作该乐器：超出当前账号的数据范围」） |

---

### 5.8 Excel批量导入/导出

#### 5.8.1 导入乐器信息

**接口**: `POST /api/instruments/import`

**权限**: `instrument:create`（cus_perm；无该位 → `403/40305`，见 #2586）+ `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568 导入族仅管理角色；`import/template`、`batch-import`、`batch-import/template`、`batch-import/preview`、`batch-import/media` 同口径）

**Content-Type**: `multipart/form-data`

**数据完整性（#3246）**: 导入模板无站点列，导入乐器的 `org_id` 取操作者 org（为空时回退 `tenant_id`），避免 org 级可见性失配。

**表单字段**:
- `file`: Excel文件 (.xlsx, .xls)

**请求示例**:
```bash
curl -X POST http://localhost:5554/api/instruments/import \  -H "Authorization: Bearer <JWT_TOKEN>" \  -F "file=@instruments.xlsx"
```

**成功响应 (部分成功)**:
```json
{
  "code": 20000,
  "data": {
    "total": 100,
    "success": 95,
    "failed": 5,
    "errors": [
      {
        "row": 10,
        "error": "Missing required field: name"
      },
      {
        "row": 25,
        "error": "Invalid price format"
      }
    ]
  },
  "message": "Import completed: 95 success, 5 failed (23.5 records/s)"
}
```

**错误响应**:
```json
{
  "code": 40003,
  "message": "Only Excel files (.xlsx, .xls) are supported"
}
```

**Excel模板字段**:
| 字段名 | 中文标题 | 必填 | 说明 |
|--------|----------|------|------|
| name | 乐器名称 | ✅ | 乐器名称 |
| brand | 品牌 | ❌ | 品牌名称 |
| model | 型号 | ❌ | 型号 |
| category_name | 分类名称 | ✅ | 分类名称，支持模糊匹配 |
| level | 级别 | ❌ | enum: entry/pro/master，默认entry |
| daily_rate | 日租金 | ❌ | 数字格式，如: 50（旧模型） |
| monthly_rate | 月租金 | ❌ | 数字格式（旧模型，建议用 base_daily_rate） |
| base_daily_rate | 第一阶梯日均价 | ❌ | 数字格式，阶梯定价锚点 |
| total_price | 乐器总价 | ❌ | 数字格式，采购价/标价 |
| deposit | 押金 | ❌ | 数字格式 |
| stock | 库存数量 | ❌ | 整数，默认0 |
| status | 状态 | ❌ | enum: available/rented/maintenance/archived/lost，默认available |
| description | 描述 | ❌ | 乐器描述 |
| images | 图片URL | ❌ | 支持多个，逗号分隔 |

**业务规则**:
- 支持部分成功导入，每行独立验证
- 重复检测: name + brand + model 组合唯一
- 分类模糊匹配，未找到时自动归类到"未分类"
- 批次提交，每100条提交一次事务

---

#### 5.8.2 导出乐器列表

**接口**: `GET /api/instruments/export`

**权限**: `instrument:read`（cus_perm；无该位 → `403/40305`，与列表同口径，见 #2586）。#3568：价格三列裁剪改由业务角色 `middleware.CanViewInstrumentPrice(ctx)` 判定（`merchant_admin`/`site_admin` + 系统级读旁路），不再依赖可能陈旧的 `instrument:delete` 位。

**查询参数**:
- `category`: 分类筛选 (可选，按分类**名称**等值；旧参数，保留兼容)
- `status`: 状态筛选 (可选；与 `stock_status` 同义，二者任一即可)
- `stock_status`: 状态筛选别名（#2578 D6，库存监控页写 `status`，Dashboard/存货页写 `stock_status`）
- `sn`: 识别码模糊匹配（#2578，与 `GET /api/instruments?sn=` 同口径）
- `category_id`: 分类筛选，**服务端展开后代分类**（#2578，与 `GET /api/instruments?category_id=` 同一实现 `getDescendantCategoryIDs`）
- `exclude_status`: 排除状态，逗号分隔，服务端按 `stock_status NOT IN (...)` 过滤（#2578，非管理级默认排除 `lost,archived,sold`）
- `search_text`: 搜索文本，匹配name或brand (可选)
- `fields`: 导出字段，逗号分隔 (可选；默认 `sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status` = 全集 7 列，价格列按角色裁剪)。**有效值**（#2579）：
  `sn`→「识别码」、`category_name`→「分类名称」、`level`→「级别」、`daily_rate`→「日租金」、
  `deposit`→「押金」、`overdue_daily_fee`→「逾期租金」、`status`→「状态」（原始码）、
  `description`→「描述」、`images`→「图片URL」

> **注（#2579 字段取值口径）**：金额三列（`daily_rate` / `deposit` / `overdue_daily_fee`）取自
> **分** → 展示为**元、2 位小数**（如 `100.00`）；无法解析（无定价、缺配置）→ `-`；
> 显式 `0` → `0.00`。`level` 取 `instrument_levels.caption`（`level_id` 关联），未设置时回落受弃用
> 字符串、仍为空则 `-`。金额口径与列表/详情/定价 v2 同为 `instrumentListPriceFields` 单一链，
> 导出侧不得自行解析 `pricing` / `pricing_overrides`。
>
> **已移除字段（#2579）**：`brand`（品牌）、`model`（型号）、`monthly_rate`（月租金）、`stock`（库存数量）——
> 模型字段已删除或定价链不产出，导出只会得到空列/恒 0 列，故不再接收。
>
> **未知 `fields` 值 → `400 / 40002`（#2579 D10）**：白名单 = 上述 9 个有数据源字段；出现任何未登记字段
> （如已移除的 `brand`）时直接拒绝 —— `message` 形如 `invalid fields: brand`，并返回
> `data.invalid_fields`（数组），**不会**返回 200 + 空列文件。
>
> **按角色裁剪（#2579 D9 / #3568）**：导出字段 ⊆ 列表可见字段。非管理角色（`site_member` / `merchant_staff` /
> `repair_technician` / `customer`，即使旧 token/relation 带 `instrument:delete` 位）请求价格列
> （`daily_rate` / `deposit` / `overdue_daily_fee`）时，后端按 `CanViewInstrumentPrice` 自动剔除这三列
> （不报错、不降级为 500）；PC 字段选择器同样按业务角色 `isInventoryManagerRole` 裁剪，避免「勾了却没有列」。
> 管理角色与系统级读旁路保留价格三列；前端选择器与后端裁剪同口径。

> **注（#2578 可见性与过滤口径）**：导出与列表 `GET /api/instruments` 使用**同一套**过滤与可见性语义——
> 可见性由 `applyInstrumentListScope` 注入（网点员工/维修师傅只看所属网点，其余按 `ApplyOrgScope`），
> 分类按后代展开，状态支持 `status`/`stock_status` 双读 + `exclude_status` 排除；
> `fields` 支持 `sn`（识别码）与 `category_name`（分类名称）。0 行结果仍返回 `400/40006`（不改为 200 空文件）。

**请求示例**:
```bash
curl -X GET "http://localhost:5554/api/instruments/export?category=钢琴&status=available&fields=sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status" \  -H "Authorization: Bearer <JWT_TOKEN>" \  --output instruments.xlsx
```bash
# 非管理角色（网点员工等，即使旧 token 带 instrument:delete 位）：请求 7 列，后端按 CanViewInstrumentPrice 剔除三个价格列，实际导出 4 列
curl -X GET "http://localhost:5554/api/instruments/export?fields=sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status" \
  -H "Authorization: Bearer <STAFF_JWT>" --output instruments.xlsx   # 实际列 = sn,category_name,level,status
```

**成功响应**:
```
HTTP/1.1 200 OK
Content-Type: application/octet-stream
Content-Disposition: attachment; filename="instruments_1234567890.xlsx"

[Binary Excel File Content]
```

**错误响应**:
```json
{
  "code": 40305,
  "message": "insufficient customer permission"
}
```
```json
{
  "code": 40006,
  "message": "Export failed: no instruments found with given filters"
}
```

**可用导出字段（有效值 9 个）**：`sn`（识别码）、`category_name`（分类名称）、`level`（级别）、`daily_rate`（日租金）、`deposit`（押金）、`overdue_daily_fee`（逾期租金）、`status`（状态）、`description`（描述）、`images`（图片URL）。出现任何未登记字段（含已移除的 `brand`/`model`/`monthly_rate`/`stock`）→ `400 / 40002` + `data.invalid_fields`，不返回空列文件。

---

#### 5.8.3 下载导入模板

**接口**: `GET /api/instruments/import/template`

**权限**: `instrument:create`（导入流程子步骤；`/api/instruments/batch-import/template` 同口径，见 #2586）+ `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568）

**请求示例**:
```bash
curl -X GET http://localhost:5554/api/instruments/import/template \  -H "Authorization: Bearer <JWT_TOKEN>" \  --output instrument_template.xlsx
```

**成功响应**:
```
HTTP/1.1 200 OK
Content-Type: application/octet-stream
Content-Disposition: attachment; filename="instrument_import_template.xlsx"

[Binary Excel File Content]
```

**模板内容**:
- 第1行: 字段标题（红色为必填）
- 第2行: 示例数据
- 第4-8行: 填写说明

**安全特性**:
- Excel公式注入防护: 自动转义以`=`, `+`, `-`, `@`开头的值
- 输入长度限制: 超过1000字符自动截断
- 严格数值验证: 价格字段必须为有效数字

---

### 5.9 乐器照片存储 (Deprecated)

> ⚠️ **已废弃**: 此模块已被 §5.9 乐器媒体管理 替代。`POST /api/instruments/:id/photos/upload` 和 `GET /api/instruments/:id/photos/latest` 保留向后兼容，不再新增记录。新功能请使用 §5.9 的接口。

#### 5.9.1 上传乐器照片批次

**接口**: `POST /api/instruments/:id/photos/upload`

**Content-Type**: `multipart/form-data`

**路径参数**:
- `id`: 乐器ID (UUID)

**表单字段**:
- `photos`: 图片文件数组 (支持多个文件)
- `batch_type`: 批次类型 (enum: outbound/return/maintenance)

**认证**: 需要 `Authorization: Bearer <JWT_TOKEN>`

**权限与数据范围（#3246）**: `instrument:media_upload`；按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库；跨租户/不存在 → `404 / 40400`。

**请求示例**:
```bash
curl -X POST http://localhost:5554/api/instruments/123e4567-e89b-12d3-a456-426614174000/photos/upload \
  -H "Authorization: Bearer <JWT_TOKEN>" \
  -F "batch_type=outbound" \
  -F "photos=@front.jpg" \
  -F "photos=@side.jpg"
```

**成功响应**:
```json
{
  "code": 20000,
  "data": {
    "batch_id": "abc123...",
    "instrument_id": "123e4567-e89b-12d3-a456-426614174000",
    "batch_type": "outbound",
    "storage_path": "/uploads/photos/tenant_abc/SN-12345/batch_20240101_120000.zip",
    "photo_count": 2,
    "created_at": "2024-01-01T12:00:00Z"
  }
}
```

**错误响应**:
```json
{
  "code": 40004,
  "message": "No photos uploaded"
}
```

**存储结构**:
```
uploads/photos/{tenant_id}/{instrument_sn}/batch_{timestamp}/
  ├─ photo1.jpg
  ├─ photo2.jpg
  └─ manifest.yaml
```

**manifest.yaml 内容**:
```yaml
version: "1.0"
batch_id: abc123...
instrument_id: 123e4567-e89b-12d3-a456-426614174000
instrument_sn: SN-12345
batch_type: outbound
operator_id: user_789
tenant_id: tenant_abc
created_at: "2024-01-01T12:00:00Z"
photos:
  - filename: front.jpg
    position: front
    timestamp: "2024-01-01T12:00:01Z"
    size: 2048576
  - filename: side.jpg
    position: side
    timestamp: "2024-01-01T12:00:02Z"
    size: 1872451
```

---

#### 5.9.2 获取最新照片批次

**接口**: `GET /api/instruments/:id/photos/latest`

**路径参数**:
- `id`: 乐器ID (UUID)

**认证**: 需要 `Authorization: Bearer <JWT_TOKEN>`

**权限与数据范围（#3246）**: `instrument:read`；按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300`；跨租户/不存在 → `404 / 40400`。

**请求示例**:
```bash
curl -X GET http://localhost:5554/api/instruments/123e4567-e89b-12d3-a456-426614174000/photos/latest \
  -H "Authorization: Bearer <JWT_TOKEN>"
```

**成功响应**:
```json
{
  "code": 20000,
  "data": {
    "instrument_id": "123e4567-e89b-12d3-a456-426614174000",
    "instrument_sn": "SN-12345",
    "photos": [
      "/uploads/photos/tenant_abc/SN-12345/latest/front.jpg",
      "/uploads/photos/tenant_abc/SN-12345/latest/side.jpg"
    ],
    "count": 2
  }
}
```

**错误响应 (无照片)**:
```json
{
  "code": 40401,
  "message": "No photo batches found for this instrument"
}
```

**存储结构**:
系统将创建 `uploads/photos/{tenant_id}/{instrument_sn}/latest/` 软链接，指向最新的员工拍照批次目录。

---

#### 5.9.3 获取乐器照片批次列表

**接口**: `GET /api/instruments/:id/photos/batches`

**路径参数**:
- `id`: 乐器ID (UUID)

**查询参数**:
- `page`: 页码 (默认: 1)
- `pageSize`: 每页数量 (默认: 20, 最大: 100)
- `batch_type`: 按批次类型筛选 (可选)

**认证**: 需要 `Authorization: Bearer <JWT_TOKEN>`

**请求示例**:
```bash
curl -X GET "http://localhost:5554/api/instruments/123e4567-e89b-12d3-a456-426614174000/photos/batches?page=1&batch_type=outbound" \
  -H "Authorization: Bearer <JWT_TOKEN>"
```

**成功响应**:
```json
{
  "code": 20000,
  "data": {
    "items": [
      {
        "batch_id": "abc123...",
        "batch_type": "outbound",
        "storage_path": "/uploads/photos/tenant_abc/SN-12345/batch_20240101_120000.zip",
        "photo_count": 2,
        "operator_id": "user_789",
        "created_at": "2024-01-01T12:00:00Z"
      },
      {
        "batch_id": "def456...",
        "batch_type": "return",
        "storage_path": "/uploads/photos/tenant_abc/SN-12345/batch_20240115_140000.zip",
        "photo_count": 3,
        "operator_id": "user_012",
        "created_at": "2024-01-15T14:00:00Z"
      }
    ],
    "total": 2,
    "page": 1,
    "pageSize": 20
  }
}
```

**错误响应**:
```json
{
  "code": 40400,
  "message": "Instrument not found"
}
```

---

### 5.10 乐器媒体管理

> 取代 §5.8 照片存储系统，支持图片/视频上传、OSS/本地双模式、按批次管理。

#### 5.10.1 通用文件上传

**接口**: `POST /api/upload`

**Content-Type**: `multipart/form-data`

**表单字段**:
- `file`: 图片或视频文件
- `filename`: 可选，指定文件名（不含扩展名）

**允许的文件类型**: JPEG, PNG, GIF, WebP, MP4, WebM, MOV

**认证**: 需要 `Authorization: Bearer <JWT_TOKEN>`

**成功响应**:
```json
{
  "code": 20000,
  "data": {
    "url": "/uploads/media/1234567890_a1b2c3d4.jpg",
    "file_key": "1234567890_a1b2c3d4.jpg",
    "fileName": "original.jpg",
    "size": 2048576
  }
}
```
`file_key` 为后续绑定到乐器时的唯一标识。

#### 5.10.2 绑定媒体到乐器

**接口**: `POST /api/instruments/:id/media`

**请求 Body**:
```json
{
  "batch_type": "shipping",
  "is_display": true,
  "files": [
    { "file_key": "1234567890_a1b2c3d4.jpg", "file_type": "image", "sort_order": 1 },
    { "file_key": "0987654321_e5f6g7h8.mp4", "file_type": "video", "sort_order": 0 }
  ]
}
```

**batch_type 枚举**: shipping / forwarding / accepting / returning / relaying / receiving / repaired

**错误**: `40002`（请求体绑定失败，字段点名）/ `40003`（`批次类型不能为空` / `批次类型取值不正确`）

**数据范围（#3246）**: `instrument:media_upload`；按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库；跨租户/不存在 → `404 / 40400`。

**行为说明**:
- `is_display=true` 时自动重置同乐器的其他展示批次
- 视频唯一性：后上传的视频自动替换旧视频（删除旧视频 + 缩略图 + DB 记录）
- 视频上传后自动提取缩略图（需容器部署 FFmpeg）

**成功响应**: `{ "code": 20000, "data": { "batch_id": "uuid" } }`

#### 5.10.3 设置展示批次

**接口**: `PUT /api/instruments/:id/media/display`

**请求 Body**: `{ "batch_id": "uuid" }`

设置后自动同步到 `Instrument.Images`/`Video` 字段以保持向后兼容。

**数据范围（#3246）**: `instrument:media_display`；按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库；跨租户/不存在 → `404 / 40400`。

#### 5.10.4 删除媒体批次

**接口**: `DELETE /api/instruments/:id/media/:batch_id`

删除对应存储文件及 DB 记录，自动同步 `Instrument.Images`/`Video`。

**单条删除**: `DELETE /api/instruments/:id/media/key/*storage_key` —— `storage_key` 为结构化路径（如 `{tenant}/{org}/{uuid}_display_*.webp`，含 `/`），通配符路由匹配整段路径；删除对应物理文件 + `instrument_media` 记录，并同步 `media_assets` 引用状态（#1646/#1692）。

**数据范围（#3246）**: 两个删除端点均按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库（媒体行与文件均保留）；跨租户/不存在 → `404 / 40400`。

#### 5.10.5 获取乐器媒体列表

**接口**: `GET /api/instruments/:id/media`

**数据范围（#3246）**: `instrument:read`；按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300`；跨租户/不存在 → `404 / 40400`（#3246 D17 翻转旧「200 空集」行为）。可见范围内无媒体仍返回 `200 / 20000` 与空列表。

**成功响应**:
```json
{
  "code": 20000,
  "data": {
    "display": [
      { "batch_id": "uuid", "batch_type": "shipping", "file_type": "image", "url": "/uploads/media/...", "sort_order": 1 }
    ],
    "batches": [
      { "batch_id": "uuid", "batch_type": "shipping", "count": 5, "created_at": "2026-06-06T00:00:00Z" }
    ],
    "video": { "batch_id": "uuid", "batch_type": "shipping", "file_type": "video", "url": "/uploads/media/...", "thumb_url": "/uploads/media/..._thumb.jpg", "sort_order": 0 },
    "groups": [
      {
        "batch_id": "uuid",
        "batch_type": "shipping",
        "created_at": "2026-06-06T00:00:00Z",
        "items": [
          { "batch_id": "uuid", "batch_type": "shipping", "file_type": "image", "url": "/uploads/media/...", "sort_order": 1 }
        ]
      }
    ]
  }
}
```

`display`: 当前设为展示的图片列表。`batches`: 所有批次的汇总信息（不含具体文件）。`groups`: 按 `batch_id` 分组的完整文件列表。

#### 5.10.6 公共乐器媒体列表

**接口**: `GET /api/public/instruments/:id/media`

**说明**: 无登录访问，仅返回当前展示图片和当前视频，不暴露历史批次数据。

**成功响应**:
```json
{
  "code": 20000,
  "data": {
    "images": [
      { "url": "/uploads/media/...", "file_type": "image" }
    ],
    "video": { "url": "/uploads/media/...", "thumb_url": "/uploads/media/..._thumb.jpg", "file_type": "video" }
  }
}
```

`images`: 当前展示的图片列表。`video`: 当前视频（含缩略图封面）。无视频时 `video` 为 `null`。

#### 5.10.7 上传/替换展示图像

**接口**: `POST /api/instruments/:id/display-image`

**权限**: `instrument:media_upload`

**请求**: multipart/form-data
- `image`: 图片文件 (jpg/png/webp, 自动缩放到最大宽度 1920px)

**成功响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "id": "uuid",
    "url": "/uploads/media/...",
    "width": 1920,
    "height": 1080,
    "file_size": 245000
  }
}
```

**行为**: 上传后自动清除此乐器的所有 `is_display` 标记，新图像设为当前展示。

**数据范围（#3246）**: 按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库；跨租户/不存在 → `404 / 40400`。

**封面图**: `POST /api/instruments/:id/cover-image`（`instrument:media_upload`）同样按乐器可见范围判定（本网点 / 本商户子树）：同租户越权 → `403 / 40300` 且零写库；跨租户/不存在 → `404 / 40400`（#3246）。

#### 5.10.8 乐器活动日志

**接口**: `GET /api/instruments/:id/activity-log`

**权限**: 认证用户（`instrument:read`）

**数据范围（#3246）**: 按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300`；跨租户/不存在 → `404 / 40400`（D17 翻转旧隐式 200）。

**成功响应**:
```json
{
  "code": 20000,
  "data": {
    "sessions": [
      {
        "order_id": "uuid",
        "status": "completed",
        "start_date": "2026-01-01",
        "end_date": "2026-06-01",
        "events": [
          {
            "event": "发货",
            "time": "2026-01-05T10:30:00Z",
            "operator": "张三",
            "media": [{ "url": "/uploads/media/...", "batch_type": "shipping" }]
          }
        ]
      }
    ]
  }
}
```

**数据来源**: `order_status_history` + `instrument_media`，按订单分组，按时间排序。

- **状态迁移 → batch_type（#3617）**：精确迁移 `in_lease → returning` / `expired → returning` → `returning`；`returning → pending_damage_response` / `returning → completed` / `returning → returned` / `returned → assessed` / `pending_damage_response → assessed` → `receiving`；保留目标状态后缀回退，`→ completed` 仍为空（`deposit_refunding → completed` 不挂 receiving）。
- **按订单隔离（#3617）**：媒体按订单 `object_type='order'` + `object_id` 隔离，属于其他订单的已关联媒体不挂入当前订单事件；legacy 无关联媒体按事件 `ChangedAt ±1h` 回退。
- **URL 归一（#3617）**：`storage_key` 已以 `/uploads/` 或 `http` 开头则原样使用；否则经 `GetURL` 并回退 `/uploads/media/<key>`，禁止二次加 `/uploads/media/` 前缀。

#### 5.10.9 上传大小限制

全站点设置，存储于 `system_settings` 表：

| 设置字段 | 默认值 | 说明 |
|---------|--------|------|
| `upload_image_max_size` | 10 MB | 图片最大尺寸 |
| `upload_video_max_size` | 100 MB | 视频最大尺寸 |

仅命名空间管理员可通过 `GET/PUT /api/settings/:key` 修改。

---

### 5.11 乐器促销覆盖配置

**权限**: `promo:override`

#### 5.11.1 查询乐器促销覆盖

**接口**: `GET /api/instruments/:id/promo-overrides`

**说明**: 返回指定乐器的所有促销覆盖配置（discount/rebate/rent_to_own）。

**数据范围（#3246）**: 按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300`；跨租户/不存在 → `404 / 40400`。

**响应**:
```json
{
  "code": 20000,
  "data": [
    {
      "id": "uuid",
      "override_type": "rent_to_own",
      "enabled": false,
      "content": "此乐器不出售"
    }
  ]
}
```

#### 5.11.2 更新乐器促销覆盖

**接口**: `PUT /api/instruments/:id/promo-overrides`

**请求 Body**:
| 参数 | 类型 | 必填 | 说明 |
|------|------|------|------|
| override_type | string | 是 | `discount` / `rebate` / `rent_to_own` |
| enabled | bool | 否 | 是否启用（不传则不更新现有值；新建设备默认 true） |
| content | string | 否 | 自定义文案（rent_to_own 类型；**不传则不更新现有值**，传空串=重置为默认文案） |

**数据范围（#3246）**: 按乐器可见范围判定（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库（override 行不变）；跨租户/不存在 → `404 / 40400`。

**说明**: `enabled` 使用 `*bool` 类型，`false` 可正常保存（不被零值覆盖）。`rent_to_own` 类型控制移动端乐器详情页的租购转化模块：
- `enabled: true`（默认）→ 显示租购转化模块
- `enabled: false` → 隐藏租购转化模块
- `content` 非空 → 显示自定义文案；空 → 默认「如需购买此乐器，请联系商户」

### 5.12 乐器丢失台账（#2615）

> 业务口径见 `docs/cases/instrument-loss.md`（LS-01/03/05/05a）；UI 形态见 `docs/spec/ui/ui.md` §3.26。
> 权限统一为 `instrument:read`（登记/恢复为 `instrument:update`）+ `middleware.RequireRole("ADMIN","OWNER","site_admin")`（#3568 库存监控管理角色守卫：`POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore`、`GET /api/instrument-loss`、`GET /api/instrument-loss/:id`；非管理角色 403/40300），全部走 `ExplicitTenantScope` + JWT `tid` 过滤。

#### 5.12.1 丢失记录列表

**接口**: `GET /api/instrument-loss`

**Query 参数**:
| 参数 | 类型 | 必填 | 说明 |
|------|------|------|------|
| page | int | 否 | 从 1 起，默认 1（`<1` 归 1） |
| pageSize | int | 否 | 默认 20，上限 100（越界截断，不改变结果集语义）；**例外见下「legacy 无参兼容」** |
| status | string | 否 | `open`（未恢复）/ `restored`（已恢复）/ `all`（默认）；其他值 → `400/40002`，**不得静默按 all 处理** |
| instrument_id | string | 否 | 按乐器过滤 |
| open | string | 否 | 旧参数兼容：`open=true` 等价 `status=open`（PC `lossApi.list` 等既有调用方不受影响） |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid", "tenant_id": "uuid", "instrument_id": "uuid", "order_id": null,
        "responsible_party": "user", "user_ratio": 100,
        "compensation_cents": 100000, "user_burden_cents": 100000,
        "description": "运输途中丢失",
        "photos": ["uploads/xxx.jpg"],
        "settled_at": null, "settle_breakdown": "{}", "created_by": "uuid",
        "restored_at": null, "restored_damaged": false,
        "restore_description": "", "restore_photos": [],
        "created_at": "2026-11-01T10:00:00Z", "updated_at": "2026-11-01T10:00:00Z",
        "instrument_brief": {
          "id": "uuid", "sn": "SN-0001", "category_name": "吉他", "level_name": "专业",
          "cover_image": "uploads/xxx_thumb.jpg", "stock_status": "lost"
        }
      }
    ],
    "total": 3, "page": 1, "page_size": 20
  }
}
```

- `total` 为**真实计数**（`COUNT(*)`），不是 `len(list)`；列表按 `created_at DESC`。
- **legacy 无参兼容（#2615 D8）**：`page` 与 `pageSize` **均未显式传**时按历史口径 `page=1&pageSize=200`（旧实现是 `Limit(200)` 无分页，PC 台账 `lossApi.list()` 仍无参调用；收到 20 会静默少显示最多 180 条）。**只缺其一**仍走新默认（`page=1` / `pageSize=20`）。该例外只影响默认值，不改变 `status`/`instrument_id` 过滤语义。
- `photos` / `restore_photos` 原为 `jsonb` 字符串，这里**归一化为字符串数组**（空值/非法 JSON → `[]`，不返回 `null`、不报 500）。
- `instrument_brief` 为一次 `IN` 查询批量取回的乐器摘要（禁 N+1）；乐器被删或跨租户 → `null`（前端按 `SN: -` 展示）。

#### 5.12.2 丢失记录详情

**接口**: `GET /api/instrument-loss/:id`

**响应**: `{ "code": 20000, "data": { ...同上单条记录形态（含 instrument_brief） } }`

**错误**:
| HTTP | code | 场景 |
|---|---|---|
| 401/403 | 40100/40300 | 未登录 / 无 `tid`（与列表一致） |
| 404 | 40400 | 记录不存在、`id` 非法、或属其他租户（**统一 404，不泄漏存在性**） |

#### 5.12.3 登记 / 恢复（既有端点，语义不变）

| 接口 | 请求体 | 说明 |
|---|---|---|
| `POST /api/instruments/:id/lost` | `{description*, responsible_party*, user_ratio, compensation_cents, user_burden_cents?, photos[]}` | LS-01；`responsible_party` ∈ `user/logistics/platform/site`，`user_ratio` 0–100；已丢失或存在未恢复记录 → `409/40900` |
| `POST /api/instruments/:id/restore` | `{damaged, description, photos[]}` | LS-05 仅「恢复上架 + 留痕」（无冲正、无重结算）；无未恢复记录 → `404/40400` |

**数据范围（#3246）**: lost/restore 收敛为复用 by-ID 写哨兵（`resolveInstrumentScope`：本网点 / 本商户子树）；未知 id、跨租户与同租户越权统一 `403 / 40300`（`historical_baseline`，不泄露存在性）；`current_site_id` 为 NULL 的乐器不再 fail-open。

---

> **存量 IAM cus_perm 迁移（#3568）**：`site_member` / `merchant_staff` 模板已移除 `instrument:delete`；历史 `user_org_relations` 级快照清理使用离线脚本 `scripts/migrate-3568-site-member-cusperm.sh`（默认 dry-run，`--fixture` 离线，`--yes --confirm-rows N` 才写 IAM；仅清除位 3，保留其余位 `new = old & ~8`；live 路径在 IAM API 缺 relation 级 `cus_perm`/`cus_perm_ext` 或写能力时 fail-closed：`API_CONTRACT_MISSING` / `API_CONTRACT_UNSUPPORTED` + `RESULT: FAIL`、零写入，不会静默 `RESULT: PASS`；详见 `docs/spec/permissions.md` §4.4）。

### 5.12 乐器丢失 / 找回 / 台账（#2515）

**接口**:

| 方法 | 路径 | 权限 | 说明 |
|---|---|---|---|
| POST | `/api/instruments/:id/lost` | `instrument:update` + `RequireRole("ADMIN","OWNER","site_admin")` | 登记丢失（写 `instrument_loss_records`，乐器 `stock_status='lost'`；#3568 管理角色守卫） |
| POST | `/api/instruments/:id/restore` | `instrument:update` + `RequireRole("ADMIN","OWNER","site_admin")` | 找回 = 恢复上架（乐器 `stock_status='available'`；订单保持 `cancelled`；#3568 管理角色守卫） |
| GET | `/api/instrument-loss` | `instrument:read` + `RequireRole("ADMIN","OWNER","site_admin")` | 丢失/赔偿台账列表（#3568 管理角色守卫；`GET /api/instrument-loss/:id` 同） |

**台账查询参数（`GET /api/instrument-loss`）**:

| 参数 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `instrument_id` | uuid | 否 | 只查该乐器的记录（与可见范围取交集） |
| `open` | bool | 否 | `true` 时只返回未找回（`restored_at IS NULL`） |

**响应**: `{ "code": 20000, "data": { "list": [...], "total": <n> } }`（`total = len(list)`，当前上限 200 条）

**可见性口径（#2515 D1，唯一权威）**:

| 账号 | 台账可见范围 |
|---|---|
| 网点员工 / 网点管理员（`business_role ∈ {site_member, site_admin}`，`oid ≠ tid`） | **本网点归属站点**：`instrument_id ∈ (instruments WHERE site_id IN 本人 site_members)`，即与乐器列表同一权威（`applyInstrumentListScope`，#1911）；无 `site_members` 行时回退 `org_id IN (自身 org)`（fail-closed） |
| 商户管理员（`oid == tid`） | 本商户全量（组织 + 下级站点） |
| 平台 / 系统管理员 | **本租户全量**（不按站点收敛；`tenant_id` 为空直接 `40300`） |

**重要约束**: 站点归属判定使用 `instruments.site_id`（**归属站点**），**不使用** `current_site_id`（调拨会改写物理位置，若据此判定会让历史凭证随乐器搬家、产生新的跨网点泄漏）。`instruments.site_id IS NULL` 的历史乐器，其台账对网点级账号不可见（fail-closed），由部署侧抽样核对。

---

## 六、订单模块

### 6.0 顾客端乐器浏览（#3204）

**接口**: `GET /api/user/instruments`

**鉴权/作用域**: `authRequired` 组（需要租户上下文）。结果恒按 `tenant_id = <当前租户> AND stock_status = 'available'` 收窄，任何筛选参数都只在**该作用域内**叠加（OR 条件必须整体加括号，禁止把租户/状态作用域短路）。

**Query 参数**:

| 参数 | 类型 | 必填 | 语义 |
|------|------|:---:|------|
| `level_id` | UUID | 否 | 乐器级别筛选（**主用**，PC 顾客端列表发送的参数）。与 `level` 同时给出时以 `level_id` 为准 |
| `level` | UUID | 否 | 历史参数（兼容保留），语义同 `level_id` |
| `search` | string | 否 | 关键词包含匹配，命中 `instruments.sn`、`instrument_properties.property_name='品牌'`、`instrument_properties.property_name='型号'` 三处（大小写不敏感、`%`/`_` 按字面通配符处理）。`strings.TrimSpace` 后为空 = 未筛选 |
| `category_id` | UUID | 否 | 分类筛选。非法 UUID → `400`/`40002` fail-closed（#3222） |
| `site_id` | UUID | 否 | 网点筛选。非法 UUID → `400`/`40002` fail-closed（#3222） |
| `status` | string | 否 | `instruments.status` 精确匹配 |
| `sort` | string | 否 | `price`（默认，展示价与排序键同源）/ `distance` / `rating` |
| `page` | int | 否 | 默认 1 |
| `pageSize` | int | 否 | 默认 20（服务端钳制上限） |

**错误码**:

| 场景 | HTTP | code | 说明 |
|------|:---:|:---:|------|
| `level_id` / `level` 不是合法 UUID | 400 | `40002` | 消息固定「级别筛选参数不合法」；**fail-closed**，禁止静默忽略筛选后返回全量 |
| `category_id` 不是合法 UUID | 400 | `40002` | 消息固定「分类筛选参数不合法」；**fail-closed**（#3222），禁止退化为 `200 + 空列表 + total=0` |
| `site_id` 不是合法 UUID | 400 | `40002` | 消息固定「网点筛选参数不合法」；**fail-closed**（#3222），禁止退化为 `200 + 空列表 + total=0` |
| 列表计数失败（`Count` 查询错误：DB 不可用 / 超时 / 连接中断） | 500 | `50000` | 消息固定「统计乐器数量失败」；**fail-closed**（#3396），禁止退化为 `200 + 空列表 + total=0` |
| 列表查询失败（`Find` 查询错误：列缺失 / 连接中断 / 超时） | 500 | `50000` | 消息固定「查询乐器列表失败」；**fail-closed**（#3396），禁止退化为 `200 + 空列表 + total=0` |
| 除上述四个 UUID 参数外的其它参数 | — | — | 不校验：`status` / `sort` / `page` / `pageSize` 保持既有行为 |

> **UUID 规范化（#3222）**：四个 UUID 参数（`level_id` / `level` / `category_id` / `site_id`）一律经 `uuid.Parse` 解析后，用**规范串**（`parsed.String()`）进入 SQL。`{uuid}` 与 `urn:uuid:uuid` 能通过 `uuid.Parse`，但直接入 SQL 会让 PG `uuid` 列报 22P02，并与非法串一样退化为空列表。
>
> **DB 错误语义（#3396）**：`Count` / `Find` 的 error **不得丢弃**。任一失败即 `500` + `code=50000` + 固定文案（诊断信息只进服务端日志，含 `tenant_id` 与查询参数）。修前形态（丢弃 error 后继续返回 `200` + 空列表 + `total=0`）会把「数据源故障」伪装成「没有数据」，与 #3222 收口的「参数写错伪装成空列表」同型，禁止回归。

**响应金额口径**: `daily_rent` / `weekly_rent` / `monthly_rent` / `deposit` 均为**读时计算**结果（#3202 口径），不是 `instruments.pricing` 快照；详情页「确认租赁」的金额唯一来源是 §8.12 `POST /api/rental/calculate`（分字段经前端 `formatCents` 展示），页面不得自造「日租 × 天数」公式。

**下单天数口径（#1762）**: 前端提交 `rent_days`，服务端权威重算 `end_date = start_date + (rent_days − 1)`，即「弹窗写 N 天 = 实收 N 天」。

### 6.1 预计算首期费用

**接口**: `POST /api/orders/preview`

**请求 Body**:
```json
{
  "instrument_id": "instr-001",
  "level": "professional",
  "lease_term": 12, // 3, 6, 12 个月
  "deposit_mode": "free" // free | standard
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "first_month_rent": 760, // 800 * 0.95
    "deposit": 0, // 免押金
    "total_amount": 760,
    "discount_info": "12个月租期享95折",
    "deposit_info": "证件齐全，押金已免除",
    "contract_preview": "租用协议摘要..."
  }
}
```

---

### 6.2 创建订单

**接口**: `POST /api/user/orders`

> **游客支持**：已认证但未绑定组织的用户（token 中 `tid`/`oid` 为空）也可调用此接口。
> 订单的 `tenant_id` 和 `org_id` 从乐器 (`instrument`) 记录中派生，无需依赖 token 中的组织绑定。
>
> **`org_id` 派生顺序（#2509 / #2512，强制）**：`instruments.org_id` → 按 `instruments.site_id` / `instruments.current_site_id` 反查 `sites.org_id`。**禁止**把 `sites.id`（站点主键）写入 `orders.org_id`（组织域）。三者均不可解析时返回 `400 / 40002`（乐器归属信息不完整），不得以站点 ID 兜底。
>
> **身份门控（#2964，强制）**：员工上下文（`middleware.IsStaffContext` 为真 = 角色非 `""`/`USER`/`GUEST` **或** JWT `oid`/`tid` 非空）→ `403` + `40312` + 固定中文「员工账户不支持下单，请切换到顾客身份后使用」，且**在任何绑定/影子用户/IAM 调用/落库之前**返回（零副作用）。该谓词与前端 `utils/role.js::isStaffRole()` 同口径；数据面 scoping 仍以 `GetBusinessRole()` 为准，两者不互相替代。在途订单的支付链路**不加**身份门控（同一自然人切回顾客身份可继续支付）。

**请求 Body**:
```json
{
  "instrument_id": "instr-001",
  "start_date": "2026-03-21",
  "end_date": "2026-06-21",
  "rent_days": 92,
  "delivery_address": {},
  "notes": "",
  "deposit_tier": "full",
  "deposit_waived": false,
  "guarantor_ids": [],
  "recommendation_letter": ""
}
```

> **#1762: `end_date` 由服务端按 `rent_days` 权威重算**——`rent_days > 0` 时服务端以 `end_date = start_date + (rent_days − 1)` 覆盖前端提交值（前端 end_date 仅供参考，不信任）；`rent_days = 0` 时按提交的 start/end 推导天数（legacy 兼容）。批量下单（6.3）同规则（按每项 `rent_days`）。
>
> **#2321 押金三态**：`deposit_tier=full|reduced|zero`。`full`=全额；`zero` 仅由乐器全额押金=0 触发，且顾客双证资格通过（`id_card_ready`（`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`，见 §6.3b），不合格返回 HTTP 403 / `40301` + `data.reasons`；`reduced` 需乐器配置 `deposit_reduced`，且需实名 + 第二证件已审核（`users.id_photo_other_verified=true`）+ 2 位本人担保人 + 支付差额（#3161：`deposit_credit_path` 由服务端固定为 `payscore`，单件与批量一致，客户端传值被忽略；**推荐信已退役，不再要求**），实付 `deposit_reduced`（可为 0）。无差额配置时回退全额。旧字段 `deposit_waived=true` 仅作 `reduced` 兼容别名，不再置 0。差额档第二证件未审核返回 `40313`（`data.reasons=["second_doc_not_verified"]`），担保人缺失返回 `40002`（`40313` 先于 `40002`）；零押金实名门禁 `40310` 先于 `40301`；请求体 `recommendation_letter` 仍接受但忽略且**不再落库**（历史订单列保留只读）。
>
> **顶层 `requires_assessment`（#3163 / #2980）**：下单响应顶层返回 `requires_assessment`（bool）——评测停用期（`PAYSCORE_ENFORCE` 未设置或 `false`）恒为 `false`；启用期为 `services.RequiresCreditAssessment(tier, credit_path, deposit, CreditAssessmentEnabled())` 的判定结果（`full` / `reduced` 恒 `true`；`zero` + `payscore` 为 `true`；历史非 payscore 零押金单为 `false`）。

**响应**:
```json
{
  "code": 20000,
  "message": "下单成功",
  "data": {
    "order_id": "order-001",
    "amount": 2800,
    "deposit": 500,
    "deposit_tier": "full",
    "requires_assessment": false,
    "deposit_full": 500,
    "deposit_reduced": 200,
    "lease_id": "lease-001",
    "contract_id": "contract-001",
    "payment_url": "https://pay.example.com/..."
  }
}
```

---

### 6.3 批量创建订单

**接口**: `POST /api/user/orders/batch`

> **游客支持**：已认证但未绑定组织的用户（token 中 `tid`/`oid` 为空）也可调用此接口。
> 订单的 `tenant_id` 和 `org_id` 从第一批乐器的记录中派生。
>
> **`org_id` 派生顺序（#2509 / #2512，强制）**：`instruments.org_id` → 按 `site_id` / `current_site_id` 反查 `sites.org_id`（**禁止**写入 `sites.id`）。批量要求**全部**条目可解析（全有或全无）：任一条目不可解析 → 整批返回 `400 / 40002`（消息含乐器 ID），且**零落库**，不得部分成功。
>
> **身份门控（#2964，强制）**：与单件同规则——员工上下文（`middleware.IsStaffContext` 为真）→ `403` + `40312` + 固定中文「员工账户不支持下单，请切换到顾客身份后使用」，在任何绑定/IAM/落库之前返回；**不得只改单件路径**（#1014 邻居检查）。

**请求 Body**:
```json
{
  "items": [
    {
      "instrument_id": "instr-001",
      "start_date": "2026-03-21",
      "end_date": "2026-06-21"
    },
    {
      "instrument_id": "instr-002",
      "start_date": "2026-03-21",
      "end_date": "2026-06-21"
    }
  ],
  "deposit_tier": "reduced",
  "guarantor_ids": [],
  "recommendation_letter": ""
}
```

> **#3562 第二证件类型展示**：`GET /api/admin/face-review/queue` 的 `id_photo_other_type` 即用户本次提交所选类型（`second_doc` 条目；历史空值返回空串 `""`），PC 队列列/弹窗/历史详情只读展示；历史空类型显示「未指定（历史数据）」，审核不因缺类型被阻塞。

**#2321 批量押金**：`deposit_tier` 作用于所有条目；每项按自身乐器配置决定 tier（全额=0 → zero；有差额且请求 reduced 且资格满足 → reduced；否则 full）。零押金项不要求担保人（#3162：推荐信已退役，单笔/批量都不再要求），但须通过零押金双证资格（见 §6.3b），不合格整批返回 HTTP 403 / `40301` + `data.reasons`；无差额配置的条目回退 full。旧 `deposit_waived=true` 仅兼容为 reduced。**批量响应每条 `data.orders[i].requires_assessment`**：停用期（`PAYSCORE_ENFORCE` 未设置或 `false`）为 `false`；启用期与单件判定同源（`services.RequiresCreditAssessment`）。

**响应**:
```json
{
  "code": 20000,
  "message": "下单成功",
  "data": {
    "orders": [
      { "order_id": "order-001", "amount": 2800, "status": "reserved", "requires_assessment": false },
      { "order_id": "order-002", "amount": 1500, "status": "reserved", "requires_assessment": false }
    ],
    "total_amount": 4300
  }
}
```

---

### 6.3a 订单计数

**接口**: `GET /api/user/orders/counts`

> **游客支持**：已认证的用户均可调用，返回当前用户各状态订单数量。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "reserved": 2,
    "in_lease": 1,
    "returning": 0,
    "completed": 5
  }
}
```

---

### 6.3b 免押金资格查询（#3163 / #3171 / #3827，取代 #1867 内部免押资格）

**接口**: `GET /api/user/deposit-waiver/eligibility`

> 零押金资格由服务端权威判定（双证）：`id_card_ready`（`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 均非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`。`id_photo_other_type`（`student` / `teacher` / `work` / `other`）仅作第二证件类型标签展示，不参与资格判定；`identity_type` 仅为历史只读回显。未登录返回 HTTP 401 / `40001`。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "eligible": false,
    "reasons": ["second_doc_not_verified"],
    "id_card_ready": true,
    "identity_type": "work",
    "face_verified": true,
    "id_photo_other_verified": false
  }
}
```

**reasons 枚举**：`id_card_photos_missing`（缺身份证正反面照片且未通过 `face_verified` 豁免）/ `face_not_verified`（未实名）/ `second_doc_missing`（未上传第二证件）/ `second_doc_not_verified`（第二证件未通过审核）/ `profile_not_ready`（本地档案未建立）/ `user_not_found`（用户不存在）/ `load_failed`（前端降级用）。

**下单门禁**：零押金档（`deposit_tier=zero`）不合格返回 HTTP 403 / `40301` + `data.reasons`（全量 reasons）；`message` 按固定优先级取首条。实名门禁 `40310` 先于 `40301`（两码并存）。

> **#1867 历史口径，已停用**：旧内部免押资格（内部信用分/旧内部免押条件）不再作为零押金条件；新 payscore 路径资格统一为上述双证。差额档第二证件未审核返回 HTTP 403 / `40313`（`data.reasons=["second_doc_not_verified"]`），先于担保人缺失 `40002`。

---

### 6.4 订单列表

**接口**: `GET /api/orders`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| status | string | 状态: reserved, paid, pending_shipment, in_transit, shipped, in_lease, returning, returned, completed, cancelled, expired |
| type | string | 类型: lease, maintenance |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "order-001",
        "instrument_name": "雅马哈立式钢琴 U1",
        "status": "active",
        "created_at": "2026-03-21T10:30:00Z",
        "next_payment_date": "2026-04-21",
        "accumulated_months": 8, // 已累计租期
        "transfer_progress": 66.7 // 租转售进度 %
      }
    ],
    "total": 5
  }
}
```

---

### 6.5 订单详情

**接口**: `GET /api/orders/:id`

**可见性口径（#3515 / #3757）**：员工分支统一使用单一谓词 `applyOrderVisibilityScope`：
- 商户直属员工（`business_role = site_member` 且 `oid == tid == 商户根组织`，无 `site_members` 行）→ `orders.tenant_id = JWT tid`（商户子树，可见本商户全部网点订单）；
- 网点级 `site_admin`/`site_member`（`oid != tid`）→ `tenant_id = JWT tid AND org_id = JWT oid`（跨网点访问详情返回 404）；
- `site_admin`/`site_member` 空 `oid` → fail-closed（`WHERE 1 = 0`）；
- `merchant_admin`/`platform_staff`/`system_admin` 按 `tenant_id` 可见本租户订单；
顾客（`USER`）仅可见 `orders.user_id` 归属本人的订单，他人订单 404；匿名 401。`GET /api/orders/:id/logs` 与 `GET /api/orders/:id/agreement` 使用同一可见性谓词（跨 scope 一律 404）。

**Additive 响应字段（#3515 D-9）**：`data` 追加只读字段 `deposit_credit_path`（`internal`/`payscore`，空=历史订单）、`credit_state`（支付分信用状态快照，空=未走支付分）、`invoice_applied`（bool）、`invoice_applied_at`（时间）。仅向后兼容扩展，不新增端点、不改变既有字段语义。

**业务订单号（#3758）**：`data` 追加只读字段 `order_no`（业务订单号 `YL<YYYYMMDD>-<NNN>`；历史订单/未生成时为空串，不返回 UUID）。不新增端点、不改变既有字段可见性与语义。

**批量支付 additive 字段（#3833 D3）**：`data` 追加只读字段 `requires_assessment`（bool，复用 `services.RequiresCreditAssessment` 唯一谓词 + `PAYSCORE_ENFORCE` 能力位）、`payable_amount`（应付合计，单位分，复用 `rentOrderPayableCents`，无 `pricing_breakdown` 时回落 `Deposit + ShippingFee`）、`payment_deadline`（RFC3339 或 `null`）。批量支付汇总页只消费这些字段，不得前端重算金额。

**日志端点（#3515）**：`GET /api/orders/:id/logs` 分页返回 `logs`，每条新增 `event_label`（后端 `orderEventLabel` 单一来源，覆盖移动端 `EVENT_LABELS` 全部键及 `amount_edited`，未知/中文事件原样回显）；PC 只消费 `event_label`，不得本地复制事件文案映射。

**日志结构化明细（#3516）**：`GET /api/orders/:id` 的 `order_logs[]` 与 `GET /api/orders/:id/logs` 的 `logs[]` 均返回 `detail` 字段——解析后的 JSON 对象（`json.RawMessage`；无明细时为 `null`），**不得返回转义字符串**。`amount_edited` 日志的 `detail` 结构见 §6.5.2。

**历史结算分账户只读降级（#3756）**：`fee_detail` 的历史落库分支（`settlements.breakdown` 含 `paid_block` 但缺 `points_account` / `cash_account` / `payable_account` 任一）仅用于展示回填：先尝试 `computeSettlement` 补全三账户；若历史数据自相矛盾导致守恒/限额校验失败（如 `total refund 200 exceeds total paid 0`），则记录日志并保留原 `paid_block` / `payable_block` / `net_block`、省略缺失的分账户键（前端按无账户态降级），订单详情仍返回 200 / `code=20000`，不写库、不改历史数据。`computeSettlement` / `ComputeRefundSpec` 的 fail-closed 守恒校验不放宽；未结算/非历史路径失败仍返回 500 `50000`。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "order-001",
    "order_no": "YL20261223-005", // #3758 业务订单号（历史订单/未生成时为空串，不返回 UUID）
    "instrument": {
      "id": "instr-001",
      "name": "雅马哈立式钢琴 U1",
      "level": "professional"
    },
    "lease_term": 12,
    "monthly_rent": 760,
    "deposit": 0,
    "deposit_refunded": false,
    "status": "active",
    "coupon_code": "WELCOME10",            // #1744 优惠码快照（无码为 null）
    "coupon_discount": 3564,         // #1744 折扣金额（分；无码 0）
    "created_at": "2026-03-21T10:30:00Z",
    "start_date": "2026-03-21",
    "end_date": "2027-03-21",
    "accumulated_months": 8,
    "transfer_progress": 66.7,
    "transfer_eligible": false, // 是否满足转售条件
    "merchant_name": "北京音乐之家", // #1764 商户名（按订单 tenant_id 查 merchants；无记录为空，前端 fallback 云租吧）
    "fee_detail": { // #1800 统一费用明细三段（单一数据源 computeSettlement；服务端计算，前端只读；金额全部分）
      "settled": false, // 按订单当前状态判定（returning/pending_damage_response/damage_appealing/deposit_refunding 为 false）
      "paid_block": { // 实付段
        "contract_rent": { // 合同租金（首期，不含押金）
          "amount": 300,             // 分
          "date": "2026-08-01",      // 下单日期
          "tiers": [                 // 首期阶梯明细（tier 编号从 1 起）
            {"tier": 1, "rate": 100, "days": 30, "subtotal": 3000}
          ]
        },
        "deposit": { "amount": 100 }, // 押金（分）
        "renewals": [                 // 各次续费（按 created_at 升序）
          {
            "amount": 100,            // 该次续费实付（分）
            "days": 10,               // 续费天数（T1 days 列；历史记录为 null）
            "tiers": [                // 续费阶梯（tier 编号全局延续首期；历史记录无 days 时为空数组）
              {"tier": 2, "rate": 90, "days": 10, "subtotal": 900}
            ]
          }
        ],
        "subtotal": 500               // 合计实付 = 合同租金 + 押金 + Σ续费
      },
      "payable_block": { // 应付段
        "actual_rent": { "amount": 300, "days": 3, "tiers": [] }, // 实际租金（标价/阶梯展示）
        "discount_amount": 0,                                     // 优惠券抵扣（分；= actual_rent − 券后租金）
        "overdue_fee": { "amount": 0, "days": 0 },                // 逾期费（含天数）
        "shipping_fee": { "amount": 100 },                        // 物流费
        "damage_fee": { "amount": 0 },                            // #3709 损坏赔偿（未争议/已裁决；争议按 #3291 隔离）
        "subtotal": 400               // #3709 实际应付合计 = 券后实际租金 + 逾期费 + 物流费 + 损坏赔偿（与 payable_account.payable_total_cents 逐分相等）
      },
      "net_block": { // 净额段（执行口径）
        "direction": "refund",        // #3709 唯一由 net_cash 决定：refund | shortfall | none（=0 为 none，不再回退 refund）
        "amount": 100,                // abs(net_cash_cents)（分，正数）
        "items": []                   // legacy fee_items 明细（仅展示，不再作为方向判定源）
      },
      "points_account": { // #3709 乐币分账户（点数/面值分列）
        "used_points": 0, "cap_points": 0, "consumed_points": 0, "refund_points": 0,
        "used_cents": 0, "consumed_cents": 0, "refund_cents": 0
      },
      "cash_account": { // #3709 现金分账户（全部为分）
        "cash_paid_collected_cents": 400,  // 支付时实收现金（账本 Paid，不因退款回调归零）
        "cash_paid_net_cents": 400,        // 现金净实收（spec 输入）
        "cash_refundable_cents": 100,      // 执行应退现金 = max(0, net_cash_cents)
        "cash_shortfall_cents": 0,         // 执行应补缴现金 = max(0, -net_cash_cents)
        "net_cash_cents": 100,             // 执行净额（唯一现金方向判定源）
        "net_cash_direction": "refund",    // refund | shortfall | none
        "cash_refundable_gross_cents": 100, // 毛额（对账/明细，不得作为并存动作下发；deprecated cash_refundable 同口径）
        "payable_shortfall_gross_cents": 0  // 毛额（deprecated payable_shortfall 同口径）
      },
      "payable_account": { // #3709 应付分账户（全部为分）
        "rent_list_cents": 300, "coupon_discount_cents": 0, "rent_after_coupon_cents": 300,
        "overdue_fee_cents": 0, "shipping_fee_cents": 100, "damage_fee_cents": 0,
        "disputed_amount_cents": 0, "payable_total_cents": 400
      }
    },
    "settlement": { // 结算信息（有 settlement 记录时返回；#1785 补缴字段见下）
      "id": "uuid",
      "actual_rent_days": 1,
      "actual_rent_amount": 100,          // 分
      "original_rent_amount": 200,        // 分
      "gift_points_refunded": 0,          // 乐币退还面值（分）；正常返还只退押金且押金不含乐币，不涉及退乐币 => 0
      "cash_refundable": 0,               // DB 列 settlements.cash_refundable = 实际现金净退款（分；不含乐币退还；API 结算预览/确认的 cash_refundable 为现金退款毛额；执行口径 breakdown.net_cash）
      "total_refund": 0,                  // #3584 订单详情实际退还合计（分）= settlements.cash_refundable（实际现金净退款）+ prepaid_refunded + gift_points_refunded；区别于归还结算预览/确认接口的毛额 total_refund 与 breakdown.total_refund（v2.3 记账毛额口径）
      "prepaid_refunded": 0,
      "refund_method": "wechat",
      "refund_status": "pending",         // #3710 枚举：pending=处理中 / refunding=退款处理中（等待 REFUND.SUCCESS）/ completed=已退回或无需退款 / failed=退款失败可重试
      "overdue_charges_total": 0,         // 分
      "payable_shortfall": 98             // 分；#3710 按统一义务谓词暴露真实 pending payment_shortfall，任意订单状态（含 completed）均返回
    },
    // #3710: orders.deposit_refunded 仅在退款侧 completed（REFUND.SUCCESS 或仅乐币恢复成功/无现金退款）
    // 且该订单无真实 pending shortfall 时置 true；现金退款 pending/failed 时保持 false。
    "damage": { // #1707/#1708：仅待回应定损/定损申诉态返回（pending_damage_response / damage_appealing）；金额全部分（#1728 P3 契约）
      "report_id": "uuid",
      "damage_amount": 10000,     // 定损金额（分；迁移后统一来自 damage_reports，见 #1708/#1711）
      "description": "弦断了",
      "status": "pending",        // pending=待决策 / agreed / appealed / completed（good 验收）
      "photos": ["/uploads/media/x.webp"], // 仅来自 instrument_media（receiving 批次）；#3617 起仅当前订单本次验收照片：object_type='order' + object_id=order.ID（legacy 无关联仅在 damage_report.created_at -1m ~ +5m 窗口回退），通知详情 ref.damage 同源
      "actual_rent_days": 29,
      "actual_rent_amount": 290000, // 分
      "shipping_fee": 5000,       // 分
      "deposit": 100000,          // 分
      "paid_total": 400000,       // 分（paid payment records 合计）
      "refund": 95000,            // 分；= 实付合计 - 未争议赔偿 - 实际租金 - 物流费（后端统一计算）
      // #3291 定损争议隔离（P6/§8）：申诉中的定损金额挂起，不进入本期扣款/退款。
      "disputed_amount": 30000,        // 分；待裁决申诉金额（cap 到 damage_amount；无申诉为 0）
      "undisputed_damage_amount": 0,   // 分；= damage_amount - disputed_amount（本期实际扣款口径）
      "dispute_status": "pending",     // ""=无争议 / pending=申诉待裁决（所有未裁决状态，含 pending/appealing/reviewing/forwarded/open）/ lookup_error=查询失败（fail-closed 全额挂起）
      "dispute_reference_id": "uuid",  // 申诉行 id；无争议为空串
      "settlement_hold": true          // 由争议状态推导（有未裁决定损申诉即为 true，与争议金额是否为 0 无关）→ 本期不可结算
    },
    "payment_history": [
      {
        "month": 1,
        "amount": 760,
        "paid_at": "2026-03-21T10:35:00Z",
        "status": "paid"
      }
    ],
    "payment_records": [ // #1856 收支记录数据源：status=paid 的支付记录（升序）；金额分
      {
        "id": "uuid",
        "amount": 36,             // 实付金额（分）；waived 优惠码全免记录为 0
        "method": "waived",       // jsapi=微信支付 / waived=优惠码全免 / native / mock
        "status": "paid",
        "coupon_code": "OREZ",    // #1856 优惠码（无码为空字符串；waived 必有）
        "coupon_discount": 65,    // #1856 优惠码减免金额（分，无码 0）——前端以其展示「优惠券抵扣」，waived 记录不作为支付行
        "created_at": "2026-09-09T12:57:08Z"
      }
    ],
    "refund_records": [ // #1856/#3584 收支记录数据源：来自 settlements，仅含实际发生退款的结算（零退款已滤除）；金额分；现金/预付点/乐币分账，每行仅承载单一方式
      {
        "id": "settlement-uuid",  // #3584 现金行沿用 settlement.id（兼容既有单现金行）
        "amount": 5000,           // 实际微信现金退款（分）
        "breakdown": { "cash": 5000, "prepaid": 0, "gift": 0 },
        "method": "wechat_pay",   // 仅实际微信现金退款（不得混入乐币/预付点）
        "status": "completed",
        "created_at": "2026-09-09T12:57:08Z"
      },
      {
        "id": "settlement-uuid:gift", // #3584 乐币行 id = "<settlement_id>:gift"
        "amount": 1500,           // 乐币退还面值（分）；不进入微信退款
        "breakdown": { "cash": 0, "prepaid": 0, "gift": 1500 },
        "method": "gift_points",  // 乐币退还单列
        "status": "completed",
        "created_at": "2026-09-09T12:57:08Z"
      }
    ]
  }
}
```

**`refund_records` 分账规则（#3584）**：每个 settlement 按实际分项拆成最多 3 行——现金分项（`settlement.CashRefundable > 0`，`method` 沿用 `settlement.RefundMethod`，正常为 `wechat_pay`，`id = settlement.id`）、预付点分项（`PrepaidRefunded > 0`，`method = "prepaid"`，`id = "<settlement_id>:prepaid"`）、乐币分项（`GiftPointsRefunded > 0`，`method = "gift_points"`，`id = "<settlement_id>:gift"`）；`breakdown` 固定三键 `cash/prepaid/gift` 零填充且每行仅本行分项非零；零分项不生成行（仅乐币 settlement 不生成 `wechat_pay` 零金额行），全零 settlement 整条滤除；`method=wechat_pay` 仅承载实际微信现金退款，不得包含乐币或预付点。

**口径区分（#3584）**：订单详情 `settlement.total_refund` = 结算记录实际退还合计（DB 净现金 + 预付点 + 乐币），与归还结算预览/确认接口的 `cash_refundable`/`total_refund` 毛额口径以及 `settlement.breakdown.total_refund`（v2.3 记账毛额）不同；前端退款区「退款合计」只读订单详情 `settlement.total_refund`，不得客户端相加。

---

### 6.5.1 订单日志时间线（#3515 补充）

**接口**: `GET /api/orders/:id/logs?page=<N>&pageSize=<M>`

**可见性**：与 `GET /api/orders/:id` 同一 `applyOrderVisibilityScope` 谓词（#3757：商户直属员工 `oid == tid` 按商户子树 `tenant_id = JWT tid`；网点级 `site_admin`/`site_member`（`oid != tid`）仅本 org，跨网点 404；空 `oid` fail-closed；顾客仅本人；匿名 401）。

**响应**：`data = { logs: [{ event, event_label, time, operator, detail, created_at }], total, page, pageSize }`；`event_label` 为后端单一来源事件文案（含 `amount_edited` = 修改金额）。`detail` 为解析后的 JSON 对象（无明细为 `null`，不得为转义字符串）：`items[].{field,label,before_cents,after_cents,delta_cents}`、`total_before_cents`/`total_after_cents`、`reason_code`/`reason_text`、`request_id`、`operator{id,name,role,org_id}`；PC 时间线展示逐项「label：¥before → ¥after」/原因/操作人，不得丢弃。

### 6.5.2 待支付订单金额修改（#3516）

| 项 | 值 |
|----|----|
| 方法 | `PUT` |
| 路径 | `/api/orders/:id/amounts` |
| 门禁 | `authRequired` + `ExplicitTenantScope` + `RequireCusPermStrict("order:amount_edit")`（fail-closed：无权限位/未知码/系统级角色默认 403 `40305`，匿名 401）；订单可见性复用 `applyOrderVisibilityScope`（#3757 口径同 §6.5：商户直属员工 `oid == tid` 按商户子树，网点级 `oid != tid` 跨网点 404，空 `oid` fail-closed），跨网点/跨租户查询 miss → 404 `40400` |
| 可编辑字段（仅 `reserved` 待支付订单） | `monthly_rent_cents`（租金，合同总租金）/ `deposit_cents`（押金）/ `shipping_fee_cents`（物流费）；`coupon_discount` 不在 v1 可编辑范围 |
| 请求体 | `{ monthly_rent_cents?, deposit_cents?, shipping_fee_cents?, reason_code?, reason_text, request_id }`；金额为整分且 `0 ≤ v ≤ 100000000000`；`reason_text` trim 后必填且 ≤200 字符；`reason_code` ∈ `negotiation_discount/fee_waiver/shipping_adjust/compensation/other`（空按 `other`）；`request_id` 必填 1..64 字符 |
| 行为 | 单事务：行锁 + scope → 按 `request_id` 幂等去重（命中返回原 `data`，不重复写入）→ 非 `reserved` / 金额基准缺失 409 `40904` → 无变化/负金额/空原因等 400 `40002` → 重写 `pricing_breakdown`（`total_amount`/`final_daily_rent`/`base_daily_rent`/`tier_segments`/`deposit`/`shipping_fee`；保留乐器原价快照 `total_price` 不被覆盖）并同步订单字段与 `order_term_versions` version=1 租金快照 → 关闭旧 pending `rent` 支付记录（`fail_reason=order_amount_edited`）并在提交后尽力 `CloseOrder` → 写 `order_logs`（`event=amount_edited`，`detail` 为 JSON 对象）与 `audit_logs`（`action=order.amount_edited`，`details` 同这份 JSON） |
| 成功响应 | `200 / 20000`，`data = { order_id, items:[{field,label,before_cents,after_cents,delta_cents}], total_before_cents, total_after_cents, reason_code, reason_text, request_id }`；`items` 仅包含实际发生变化的项 |
| 日志/审计 `detail` 结构 | `{ items, total_before_cents, total_after_cents, reason_code, reason_text, request_id, operator:{id,name,role,org_id} }`（`order_logs.detail` 与 `audit_logs.details` 同份；`audit_logs.details` 同事务写入，失败回滚 500 `50000`） |
| 支付一致性 | `rentOrderPayableCents = round(pricing_breakdown.total_amount) + deposit + shipping_fee`；rent prepay 有 PB 时忽略客户端 `req.Amount` 按该权威应付建单；改价清空 `deposit_tier`，prepay 仅在 `deposit_tier != ""` 时应用档位覆盖；回调拒绝 `closed` 记录或与当前应付不一致的旧金额记录 |
| 错误码 | `40002`（参数/金额/原因/无变化）、`40100`（匿名）、`40305`（无 `order:amount_edit` 权限位或严格门禁拒绝）、`40400`（订单不存在/跨 scope）、`40904`（非 `reserved` 或金额基准缺失）、`50000`（事务/审计写入失败回滚） |
| 关联模型/迁移 | `order_logs.detail JSONB`（迁移 `20261217001_order_logs_detail`，`defaultMigrationArtifacts` 登记）；`GET /api/orders/:id` 与 `GET /api/orders/:id/logs` 返回 `detail` 对象 |

---

### 6.6 获取合同列表

**接口**: `GET /api/user/contracts`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "contract-001",
        "order_id": "order-001",
        "contract_number": "CT-order-00",
        "status": "active",
        "contract_url": "",
        "generated_at": "2026-03-21T10:30:00Z",
        "created_at": "2026-03-21T10:30:00Z"
      }
    ]
  }
}
```

### 6.7 获取合同详情

**接口**: `GET /api/user/contracts/:id`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "contract-001",
    "order_id": "order-001",
    "contract_number": "CT-order-00",
    "status": "active",
    "contract_url": "",
    "generated_at": "2026-03-21T10:30:00Z",
    "instrument_name": "雅马哈立式钢琴 U1",
    "order_status": "reserved",
    "start_date": "2026-03-21",
    "end_date": "2026-06-21",
    "monthly_rent": 2500,
    "deposit": 500,
    "created_at": "2026-03-21T10:30:00Z"
  }
}
```

> **注**: PDF 生成和签署功能（原 §6.5 租赁协议签署 / §6.6 签署协议）尚未实现，需单独 Issue 处理。

---

### 6.8 签署协议

**接口**: `POST /api/orders/:id/sign`

**请求 Body**:
```json
{
  "signature": "data:image/png;base64,..."
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "signed_at": "2026-03-21T10:40:00Z",
    "contract_url": "https://cdn.example.com/contracts/001.pdf"
  }
}
```

---

### 6.9 终止租约

**接口**: `PUT /api/orders/:id/terminate`

**请求 Body**:
```json
{
  "reason": "个人原因"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "terminated_at": "2026-06-21T15:00:00Z",
    "refund_amount": 1500 // 押金退还金额
  }
}
```

---

### 6.10 触发所有权转移

**接口**: `POST /api/orders/:id/transfer-ownership`

> **说明**: 租满 12 个月后，由系统定时任务或管理员手动触发

**响应**:
```json
{
  "code": 20000,
  "data": {
    "transfer_completed": true,
    "ownership_certificate_id": "cert-001",
    "transferred_at": "2027-03-21T00:00:00Z"
  }
}
```

---

### 6.11 出库确认管理

#### 6.11.1 获取出库照片

**接口**: `GET /api/orders/:id/outbound-photos`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "outbound_photos": [
      {
        "url": "https://cdn.example.com/outbound/photo1.jpg",
        "batch_id": "batch-001",
        "taken_at": "2026-03-21T10:30:00Z"
      }
    ],
    "assessment_photos": []
  }
}
```

#### 6.11.2 确认出库

**接口**: `POST /api/orders/:id/outbound-confirm`

**请求 Body**:
```json
{
  "confirmed_by": "user-001",
  "photos": ["img-001", "img-002"],
  "condition_notes": "外观完好，音色正常"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "outbound_confirmed": true,
    "confirmed_at": "2026-03-21T10:35:00Z"
  }
}
```

### 6.12 损伤评估管理

#### 6.12.1 获取评估数据

**接口**: `GET /api/orders/:id/assessment`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "outbound_condition": {
      "photos": ["https://cdn.example.com/shipping/photo1.jpg"]
    },
    "return_condition": {
      "photos": ["https://cdn.example.com/receiving/photo2.jpg"],
      "damage_level": "none"
    },
    "assessment_status": "pending"
  }
}
```

#### 6.12.2 提交评估

**接口**: `POST /api/orders/:id/assessment`

**请求 Body**:
```json
{
  "damage_items": [
    {
      "label_id": "label-001",
      "severity": "minor",
      "repair_cost": 200
    }
  ],
  "liability": "user", // user, normal_wear, covered
  "total_deduction": 500,
  "notes": "琴键正常磨损"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "assessment_id": "assmt-001",
    "total_deduction": 500,
    "deposit_adjustment": 500
  }
}
```

#### 6.12.3 生成评估报告

**接口**: `GET /api/reports/assessment/:order_id`

**响应**: PDF 文件流

**Headers**:
```
Content-Type: application/pdf
Content-Disposition: attachment; filename="assessment_order_001.pdf"
```

---


### 6.13 获取订单列表
```
GET /api/warehouse/orders
```
**查询参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| status | string | 订单状态；支持单个状态或逗号分隔多状态（如 `paid,pending_shipment,damage_appealing`），前导/尾随空格与空片段忽略；状态条件同时作用于 `data.total` 与分页 `data.list`，单值保持兼容 |
| order_prefix | string | 订单号头部前缀（`orders.id::text` 与 `orders.order_no` 头部匹配，`ILIKE prefix%`，不区分大小写；`%`/`_`/`\` 按字面量转义；空值忽略；与 `status`/`keyword` 同时出现时 AND，作用于 `data.total` 与分页 `data.list`；不带 `#`） |
| keyword | string | 既有包含匹配（`%keyword%`）语义不变：同时匹配 `order_no`/`id`/乐器 SN/客户姓名/电话，PC 搜索/扫码保持兼容 |
| site_id | string | 网点 ID |
| page | int | 页码 |
| pageSize | int | 每页数量 |

**排序**: 按 `updated_at DESC, id DESC` 稳定排序，确保同一 `updated_at` 下分页不重复、不漏项。

**可见性（#3757）**：列表与详情共用 `applyOrderVisibilityScope`，口径同 §6.5——商户直属员工（`oid == tid` 商户根）按商户子树（`orders.tenant_id = JWT tid`）可见本商户全部网点订单；网点级 `site_admin`/`site_member`（`oid != tid`）仅 `tenant_id = JWT tid AND org_id = JWT oid`；`site_admin`/`site_member` 空 `oid` fail-closed（空列表）；`merchant_admin`/`platform_staff`/`system_admin` 按 `tenant_id`；列表可见的订单详情不 404。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "instrument": {...},
        "user": {...},
        "status": "shipped",
        "shipping_info": {
          "tracking_number": "SF123456",
          "company": "顺丰",
          "shipped_at": "2024-01-15T10:00:00Z"
        }
      }
    ],
    "total": 10
  }
}
```

### 6.14 录入物流信息
```
PUT /api/warehouse/orders/:id/shipping
```
**请求体**:
```json
{
  "tracking_number": "SF123456",
  "company": "顺丰",
  "shipped_at": "2024-01-15T10:00:00Z"
}
```

**响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "order_id": "uuid",
    "status": "shipped"
  }
}
```

### 6.15 确认收货（租赁中）
```
PUT /api/warehouse/orders/:id/delivery
```
**请求体**:
```json
{
  "delivered_at": "2024-01-16T15:00:00Z",
  "photos": ["https://example.com/uploads/delivery/20240116/a.webp"]
}
```

| 字段 | 类型 | 必填 | 说明 |
|------|------|:---:|------|
| `delivered_at` | ISO8601 | ✅ | 送达时间，即租赁起租点 |
| `photos` | string[] | ✅ | 收货照片 URL 列表，来源 `POST /api/upload` 的 `data.url`。**字段缺省 → 400** `参数不合法：照片不能为空`；空数组 `[]` 可通过（服务端只拦「没传」，不拦「没照片」） |

**说明**: 确认收货后订单状态变为 in_lease，以物流到达时间点为起租点。PC 库管工作台与移动端一致：先逐张 `POST /api/upload`，再把返回的 URL 打进本请求；`photos` 落 `instrument_media.storage_key`（batch_type=`delivery`）。

**调用方**: 顾客本人或员工角色（`site_admin` / `site_member` / `merchant_admin` / `system_admin`）均可调用；员工代顾客确认收货时按可见组织范围校验订单归属，并在 `order_status_history` 写入历史备注「员工代收货，物流签收，开始租赁」。H5/weapp 员工入口为 `/staff/deliver`（`StaffDeliverConfirm.jsx`），提交前逐张 `POST /api/upload`，不得以 `PUT /api/warehouse/orders/:id/return-inspect` 代替。

### 6.16 归还验收
```
PUT /api/warehouse/orders/:id/return-inspect
```
**请求体**:
```json
{
  "instrument_sn": "SN123456",
  "scan_time": "2024-01-31T10:00:00Z",
  "photos": ["url1", "url2"],
  "notes": "外观完好",
  "damage_amount": 0,
  "overdue_fee": 0,
  "additional_shipping_fee": 0
}
```

| 字段 | 类型 | 必填 | 说明 |
|------|------|:---:|------|
| `instrument_sn` | string | ✅ | 乐器序列号 |
| `scan_time` | ISO8601 | ✅ | 验收扫描时间 |
| `photos` | string[] | ✅ | 验收照片 URL 列表 |
| `notes` | string | ❌ | 备注说明 |
| `damage_amount` | float | ❌ | 损坏维修赔偿金额（元）。>0 → condition 自动推导为 `damaged`（pending_damage_response）；=0 → `good`（订单完成+结算） |
| `overdue_fee` | float | ❌ | 逾期未缴租金（元）。员工手填覆盖自动计算值，未填时用自动值 |
| `additional_shipping_fee` | float | ❌ | 追加物流费（元）。入结算 shipping 合计 |
| `condition` | string | ❌ | 向后兼容字段。现由 `damage_amount` 推导，无需前端显式传递 |

> `photos` 与 §6.15 同口径：字段**缺省**（未传）→ 400 `参数不合法：照片不能为空`；空数组 `[]` 可通过。
> `condition` 不再接受前端显式传递：服务端由 `damage_amount` 推导（`>0` → `damaged`，`=0` → `good`）。
> 因此「拒绝」路径必须提交 `damage_amount > 0`，否则订单会按 `good` 完成并自动退款。

**响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "status": "completed",
    "shortfall_amount": 0
  }
}
```

**shortfall_amount**: 单位分。#3710 起 good 验收在定稿同一链路落最终结算快照与唯一 pending `payment_shortfall` 记录；`net_cash<0` 时订单直接 `completed`（补缴不阻塞完成，完成后仍可查看/支付补缴），`net_cash>0` 时订单进入 `deposit_refunding` 等待 `REFUND.SUCCESS`，仅乐币/无现金退款直接 `completed`。响应 `status` 为 `completed` 或 `deposit_refunding`。

**重复接收防御 (#1799 / #3710)**:
- pending `payment_shortfall` 不再阻止完成；重复接收因订单已不在 `returning` 状态而返回 `40002`
- 错误码 `40002`，message: `订单状态不允许归还验收`

### 6.17 开始定损
```
POST /api/warehouse/orders/:id/assess-damage
```
**请求体**:
```json
{
  "damage_description": "琴弦断裂",
  "damage_photos": ["url1"],
  "damage_amount": 500.00,
  "notes": "需要更换琴弦"
}
```

**说明**: 提交后订单状态变为 inspecting，创建 damage_report 记录

### 6.18 担保协议签署件与审核（#3428）

> 范围：签署件上传 + 审核状态机 + 私有存储（本单 #3428）。
> 模板管理与订单实例生成/下载属 #3427；未通过审核前的支付/发货门禁（含门禁码 `40330`–`40333`）属 #3429。

#### 状态机

`order_agreements.status` 五态（`not_required` 为派生值，不落库）：

| 当前 | 动作 | 结果 | 留痕（`agreement_review_logs`） |
|------|------|------|--------------------------------|
| 无行 | 承租人上传签署件 | `pending_review`（`upload_count=1`） | `upload` |
| `not_uploaded` / `pending_review` / `approved` / `rejected` | 承租人再次上传 | `pending_review`（`upload_count+1`，清空 `reject_reason`，旧原因归档在日志） | `upload` |
| `pending_review` | 员工 `approve` | `approved`（记录 `reviewer_id`/`reviewed_at`） | `approve` |
| `pending_review` | 员工 `reject` + 原因 | `rejected`（`reject_reason` = 原因） | `reject`（带原因） |
| 非 `pending_review` | 任意审核 | `400 / 40002`（不改状态） | 无 |
| 任意 | 上传但无适用模板（`required=false`） | `400 / 40002` | 无 |

- 幂等：`order_agreements.order_id` 唯一——同一订单重复上传只更新同一行，不产生第二条待审记录。
- 是否要求协议（`AgreementRequirementFor` / `AgreementStatusFor` 为唯一共享判定）：订单状态 ∈ `reserved` / `paid` / `pending_shipment`，且存在启用的 `deposit_tier` 模板（`scope_value` ∈ 订单 `deposit_tier` 或 `all`）；存量豁免（#3429 D4）：`enabled_at` 为空视为要求，`order.created_at >= enabled_at` 视为要求，否则不要求。模板选择顺序确定：档位模板优先于 `all`（`scope_value = order.deposit_tier` 优先），同级按 `enabled_at DESC（NULL 最后）`、`version DESC`、`id ASC`；存量豁免不适用（`enabled_at` 晚于订单）的候选不遮蔽仍适用的候选。
- 上传校验：`≤10MiB`；类型按 magic-byte 判定，仅允许 `application/pdf` / `image/jpeg` / `image/png`（不信扩展名）。超限或类型不符 → `400 / 40003`。
- **私有存储**：签署件存放于私有目录/私有桶（key 前缀 `agreements_signed/`），**不得**落入 `/uploads` 公开静态路径——读取只经鉴权端点（路径 `/api/orders/:id/agreement/signed`）回字节，状态载荷不含任何存储路径；本地私有目录落在静态根内或 OSS 缺私有桶时 fail-closed（构造报错，不回落公开目录/公共桶）。
- 业务码：`40002` 参数/状态非法、`40003` 文件类型/大小非法、`40300` 越权、`40400` 订单/协议不存在（未登录沿用通用 `40100`）。本单不新增门禁码。
- 归属判定不依赖 role 字符串：`tenant_id` 非空按租户收口（员工）；`tenant_id` 为空必须按承租人（`orders.user_id` = 本地用户）收口，他人订单与无本地用户一律 `404`。

#### 端点

| 方法 + 路径 | 权限 / 组 | 说明 |
|-------------|-----------|------|
| `GET /api/orders/:id/agreement` | `userOptionalAuth`（登录；承租人 / 本租户员工） | 状态载荷：`required`/`status`/`message`/`agreement{…reject_reason…}`/`template{id,version,title,file_sha256}`；匿名 401、他人 404 |
| `POST /api/orders/:id/agreement/signed` | `userOptionalAuth`（仅承租人） | multipart `file` 上传签署件；成功 `200` + `status=pending_review`；无模板 40002、类型/大小 40003、他人 404、匿名 401 |
| `GET /api/orders/:id/agreement/signed` | `userOptionalAuth`（承租人 / 本租户员工） | 鉴权回字节；无文件 404；读取失败 500（禁止空体 200） |
| `GET /api/agreements/pending-review` | `authRequired` + `ExplicitTenantScope` + `order:update` | 本租户 `pending_review` 队列（分页 `page` / `page_size`）；字段含 `order_no`/`customer_name`/`instrument_sn`/`deposit_tier`/`upload_count`/`has_signed_file`；无 `tid` 403 |
| `POST /api/orders/:id/agreement/review` | `authRequired` + `ExplicitTenantScope` + `order:update` | 请求体 `{decision: approve\|reject, reason}`；驳回无原因 `40002`；跨租户 404；顾客 403 |

> 模板管理与订单实例（#3427）的完整端点见 §6.19。

### 6.19 担保协议模板与订单实例（#3427）

> 范围：平台级协议模板管理 + 订单侧服务端生成实例 PDF + 鉴权下载（本单 #3427）。
> 签署件上传/审核属 #3428；未签门禁属 #3429。

#### 端点

| 方法 + 路径 | 权限 / 组 | 说明 |
|-------------|-----------|------|
| `GET /api/admin/agreement-templates` | `authRequired` + `banner:manage` | 模板列表（含历史版本、`is_enabled`/`enabled_at`/`disabled_at`/`file_sha256`/`token_set`），分页 `page` / `page_size`；载荷不含任何存储路径 |
| `POST /api/admin/agreement-templates` | `authRequired` + `banner:manage` | multipart：`file`（`.doc/.docx/.pdf`）+ `scope_value`（`full|reduced|zero|all`，缺省 `all`）+ `title`；落未启用草稿，同 scope 版本自增 |
| `POST /api/admin/agreement-templates/:id/enable` | `authRequired` + `banner:manage` | `replace=0`（默认）冲突 `409 / 40900`；`replace=1` 同事务先停旧再启用新 |
| `POST /api/admin/agreement-templates/:id/disable` | `authRequired` + `banner:manage` | 停用（`is_enabled=false`，`enabled_at` 保留，历史只读） |
| `GET /api/admin/agreement-templates/:id/file` | `authRequired` + `banner:manage` | 鉴权回模板原件字节（`Content-Disposition` 原名） |
| `GET /api/orders/:id/agreement/instance` | `userOptionalAuth`（承租人 / 本租户员工） | 服务端生成/取回订单实例 PDF（首次冻结、后续同字节）；无启用模板 `404 / 40400` |

#### 模板校验与启用

- 上传校验：扩展名限 `.doc` / `.docx` / `.pdf`；按 **magic-byte** 判定内容（PDF `%PDF-`、`.doc` OLE2、`.docx` zip 且含 `word/document.xml`），内容与扩展名不符 → `400 / 40003`；单文件 ≤ **20MiB**，超限 → `400 / 40003`；`scope_value` 非法 → `400 / 40002`。
- **仅 docx 可启用**（仅 `.docx` 可启用）：`.doc`/`.pdf` 可上传、可列表、可鉴权下载（归档/参考），启用返回 `400 / 40003`「该格式不支持实例生成」。
- `.docx` 必须包含必需占位符 `{{order_no}}`、`{{customer_name}}`（缺失 → `400 / 40003` + `data.missing_tokens`）。
- 启用唯一性：同一 `scope_type`（`deposit_tier`）下同一 `scope_value` 同时只允许一个启用版本；`replace=0` 冲突返回 `409 / 40900`（复用既有冲突码族，不新占码位），`replace=1` 原子替换；事务内 advisory lock 串行 + DB 部分唯一索引兜底；并发启用同范围 N 个草稿恰 1 个成功，其余 `409`。

#### 私有存储与鉴权口径

- 模板原件与订单实例 PDF 存放于私有存储（key 前缀 `agreements_template/`、`agreements_instance/`），**不得**落入 `/uploads` 公开静态路径；读取只经鉴权端点回字节，列表/状态载荷不含 `storage_key` 等存储路径；公开 `/uploads/<key>` 直取必须 `404`。
- 拒绝口径：未携带 token（匿名）`401 / 40100`；他人顾客 / 跨租户员工 / 无本地用户顾客 `404 / 40400`（防枚举，不暴露订单存在性）；已认证但缺 `banner:manage` 访问模板端点 `403 / 40300`。

#### 订单实例生成

- 模板选择口径：唯一来源为 #3428 `AgreementRequirementFor`；`selectAgreementTemplate` 先剔除存量豁免不适用候选（`agreementAppliesToOrder` false），再按档位优先（`scope_value = order.deposit_tier` 优先于 `all`）→ `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC` 选取；#3481 已合入（`af39ca57c`）。
- 实例要素清单：订单号、乐器 SN、租期、月租+押金金额、承租人姓名、担保人（`reduced` 档要求 ≥2 位担保人）。要素缺失或 DB 读取失败 → `500 / 50000`，禁止静默产出空字段文书，也不落盘。
- 首次生成即写入私有存储并记录 `instance_sha256` / `instance_generated_at`；后续下载返回原字节（模板停用/换版不影响已冻结实例）。
- 业务码：`40002` 参数/格式非法、`40003` 文件类型/大小/占位符/非 docx 启用、`40100` 未认证、`40300` 缺权限、`40400` 无启用模板/订单不存在、`40900` 启用冲突、`50000` 渲染/存储/要素缺失失败。

## 七、维保服务模块

> ⚠️ **遗留维保模块（废弃公告）**：§7.1-§7.7 与 §9.13-§9.15 为旧的维保工单（maintenance ticket/worker/session）体系，**已决定废弃（#1888 R6，清理见 #1886）**。以下契约与实现存在多处偏差（枚举大小写/字段名/响应层级，明细见 #1886），仅存档参考，勿用于新开发。租赁乐器维修见 §7.9-§7.11，客户维修工单 v3 见 §7.12-§7.14。

### 7.1 查询服务包覆盖项

**接口**: `GET /api/maintenance/coverage/:instrumentId`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "instrument_level": "professional",
    "free_services": [
      "基础清洁",
      "免费调音 2 次/年",
      "免费维修"
    ],
    "paid_services": [
      "专家上门调律 (+￥200)",
      "深度保养 (+￥500)"
    ]
  }
}
```

---

### 7.2 提交维修工单

**接口**: `POST /api/maintenance`

**请求 Body**:
```json
{
  "order_id": "order-001",
  "instrument_id": "instr-001",
  "problem_description": "琴弦松动，音准不准",
  "images": ["img1.jpg", "img2.jpg"],
  "service_type": "self_delivery", // self_delivery, pickup
  "preferred_site_id": "site-001"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "ticket_id": "ticket-001",
    "status": "pending",
    "created_at": "2026-03-22T09:00:00Z",
    "estimated_cost": 0 // 预估费用（服务包内免费则为 0）
  }
}
```

---

### 7.3 工单列表

**接口**: `GET /api/maintenance`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| status | string | 状态: pending, processing, completed |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "ticket-001",
        "instrument_name": "雅马哈立式钢琴 U1",
        "status": "processing",
        "created_at": "2026-03-22T09:00:00Z",
        "progress": "维修中"
      }
    ],
    "total": 3
  }
}
```

---

### 7.4 工单详情

**接口**: `GET /api/maintenance/:id`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "ticket-001",
    "instrument": {
      "id": "instr-001",
      "name": "雅马哈立式钢琴 U1"
    },
    "problem_description": "琴弦松动",
    "images": ["img1.jpg"],
    "status": "processing",
    "service_type": "self_delivery",
    "assigned_site": {
      "id": "site-001",
      "name": "北京朝阳店"
    },
    "progress_updates": [
      {
        "status": "已接单",
        "description": "维修师已确认接单",
        "updated_at": "2026-03-22T10:00:00Z"
      },
      {
        "status": "维修中",
        "description": "更换琴弦，调整音准",
        "updated_at": "2026-03-22T14:00:00Z"
      }
    ],
    "estimated_cost": 0,
    "actual_cost": 0
  }
}
```

---

### 7.5 取消维修工单

**接口**: `PUT /api/maintenance/:id/cancel`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "cancelled",
    "cancelled_at": "2026-03-22T10:00:00Z"
  }
}
```

---

### 7.6 技师工作台

#### 7.6.1 技师工单列表

**接口**: `GET /api/technician/tickets`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "ticket-001",
        "instrument_name": "雅马哈立式钢琴 U1",
        "problem": "琴弦松动",
        "status": "pending",
        "created_at": "2026-03-22T09:00:00Z",
        "assigned_site": "北京朝阳店"
      }
    ],
    "total": 3
  }
}
```

#### 7.6.2 技师接单

**接口**: `PUT /api/technician/tickets/:id/accept`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "processing",
    "accepted_at": "2026-03-22T10:00:00Z",
    "technician_id": "tech-001"
  }
}
```

#### 7.6.3 完成工单

**接口**: `POST /api/technician/tickets/:id/complete`

**请求 Body**:
```json
{
  "actual_cost": 0,
  "repair_details": "更换琴弦，调整音准",
  "completion_photos": ["repair1.jpg"]
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "completed",
    "completed_at": "2026-03-22T18:00:00Z"
  }
}
```

### 7.7 工单状态更新

**接口**: `PUT /api/maintenance/tickets/:id/status`

**请求 Body**:
```json
{
  "status": "processing",
  "notes": "已分配维修师"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "processing",
    "updated_at": "2026-03-22T10:30:00Z"
  }
}
```

---

### 7.8 维修工单记录（维修进度）

**接口**: `GET /api/repair-requests/:id/records`

**说明**: 查询维修工单的所有维修进度记录（含初始创建记录和后续追加的进度记录）。创建维修工单时自动生成 `record_type=created` 的初始记录。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "records": [
      {
        "id": "uuid",
        "repair_request_id": "uuid",
        "worker_id": "uuid",
        "worker_name": "李四",
        "comment": "维修工单已创建",
        "photos": "[\"photo_key.jpg\"]",
        "record_type": "created",
        "created_at": "2026-07-04T05:01:58Z"
      }
    ]
  }
}
```

> `worker_name`（#1873）：按 `worker_id`（IAM sub）解析展示名，回退链 `name → username → phone`；无匹配时为空字符串。

---

**接口**: `POST /api/repair-requests/:id/records`

**说明**: 追加一条维修进度记录。可附带照片和视频，照片累积，视频替换旧文件（旧视频文件会被删除）。

**请求 Body**:
| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| comment | string | 否 | 进度描述 |
| photos | string[] | 否 | 照片 file_key 列表（需先通过 `/upload` 上传） |
| video_url | string | 否 | 视频 file_key（需先通过 `/upload` 上传，会替换旧视频） |

**请求示例**:
```json
{
  "comment": "已完成检查，开始维修",
  "photos": ["photo_abc123.jpg", "photo_def456.jpg"],
  "video_url": "video_xyz789.mp4"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "uuid",
    "repair_request_id": "uuid",
    "worker_id": "uuid",
    "comment": "已完成检查，开始维修",
    "photos": "[\"photo_abc123.jpg\",\"photo_def456.jpg\"]",
    "record_type": "progress",
    "created_at": "2026-07-04T06:00:00Z"
  }
}
```

---

### 7.9 待维修乐器列表（员工）

**接口**: `GET /api/repair/pending`

**说明**: 返回当前租户下所有 `repair_status=repair_pending` 的乐器，供维修师浏览和接手。按 `updated_at DESC` 排序。

**权限**: 需认证（员工/管理员）

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "tenant_id": "uuid",
        "org_id": "uuid",
        "sn": "CVZ-03",
        "stock_status": "maintenance",
        "repair_status": "repair_pending",
        "updated_at": "2026-09-10T08:00:00Z"
      }
    ]
  }
}
```

**说明**: `tenant_id` 过滤确保仅返回当前租户数据，防止跨租户泄漏。

---

### 7.10 维修记录与定损上下文（员工）

**接口**: `GET /api/repair/:id/records`

**说明**: 查询指定乐器的所有维修记录（repair_records），并附带最近一条定损报告（damage_reports）作为维修上下文。

**权限**: 需认证（员工/管理员）

**响应**:
```json
{
  "code": 20000,
  "data": {
    "records": [
      {
        "id": "uuid",
        "instrument_id": "uuid",
        "worker_id": "uuid",
        "worker_name": "李四",
        "comment": "已接手维修",
        "photos": "[\"photo_key.jpg\"]",
        "created_at": "2026-09-10T08:30:00Z"
      }
    ],
    "damage": {
      "id": "uuid",
      "lease_id": "uuid",
      "instrument_id": "uuid",
      "status": "agreed",
      "condition": "damaged",
      "damage_description": "琴盒损坏",
      "notes": "外观有划痕",
      "damage_amount": 50000,
      "created_at": "2026-09-09T10:00:00Z"
    }
  }
}
```

**说明**:
- `records`: 该乐器所有维修记录，按 `created_at ASC` 排序
- `worker_name`: 维修师展示名（#1873）——`worker_id` 存储的是 IAM sub，按 `users.iam_sub` 批量解析，名字回退链 `name → username → phone`；无匹配用户时为空字符串
- `damage`: 最近一条 `damage_report`（按 `created_at DESC` 取第一条），无定损时为 `null`
- `damage.damage_amount`: 单位为分（int64），前端需除以 100 显示元
- `damage.status`: 定损报告状态（`pending`/`completed`/`agreed`/`appealed`/`cancelled`/`resolved`）

---

### 7.11 租赁乐器维修动作端点（员工/维修师）

> 权限组：`repairRequired`（authRequired + `instrument:maintain`）。`#1882` 计划接入 `repair:start/complete/accept` 及站点/角色校验（目标契约见下）。

#### 7.11.1 开始维修
**接口**: `POST /api/repair/:id/start`
**说明**: 将 `repair_pending` 乐器置为 `repair_in_progress`，当前用户成为 `repair_worker_id`。
**响应**: `{code:20000, message}`
**错误**: 40001 id 缺失 / 40400 乐器不存在 / 40002 非 repair_pending / 50000

#### 7.11.2 维修完成
**接口**: `POST /api/repair/:id/complete`
**说明**: `repair_in_progress` → `repair_completed`；**要求至少一条当前负责人提交的、含照片的维修记录**（`photos` JSONB 数组非空，按 `jsonb_array_length > 0` 校验，#1875）。
**错误**: 40001 / 40400 / 40002 非维修中 / 40300 非指派负责人 / 40003 缺少带照片记录 / 50000
**目标契约（#1882）**: 追加站点校验（操作员站点 ∩ 乐器 current_site_id）

#### 7.11.3 接手
**接口**: `POST /api/repair/:id/takeover`
**说明**: `repair_pending`/`repair_in_progress` 下，任意用户接管为负责人。
**目标契约（#1882 R4）**: 仅同站点维修师可接手（操作员站点 ∩ 乐器 `current_site_id`）
**错误**: 40001 / 40400 / 40002 状态不符 / 50000

#### 7.11.4 改派负责人
**接口**: `POST /api/repair/:id/reassign`
**请求**: `{"worker_id": "uuid"}`
**说明**: `repair_in_progress` 下更换 `repair_worker_id`。
**目标契约（#1882 R5）**: 仅 `site_admin` 可改派，目标须为同站点成员
**错误**: 40001 / 40002 worker_id 必填 / 40400 / 40003 非维修中 / 50000

#### 7.11.5 验收通过
**接口**: `POST /api/repair/:id/accept`
**说明**: `repair_completed` → `available`，清空 `repair_status/repair_worker_id`。
**校验**: 乐器须有关联站点（`current_site_id`，否则 40003）；调用者须为该站点 `site_members` 成员。
**目标契约（#1882 R1）**: 成员角色限 `site_admin/site_member` 且 `≠ repair_worker_id`（禁止自验收）
**错误**: 40001 / 40400 乐器/用户不存在 / 40002 非 repair_completed / 40003 乐器无网点 / 40300 非该网点成员 / 50000

#### 7.11.6 验收不通过
**接口**: `POST /api/repair/:id/reject`
**请求**: `{"comment": "不通过原因"}`
**说明**: `repair_completed` → `repair_in_progress`。
**目标契约（#1882 R1/R3）**: 同 7.11.5 的站点+角色+非本单维修人校验；原因写入 `repair_records`（`comment` 前缀「验收驳回：」）
**错误**: 40001 / 40002 comment 必填 / 40400 / 40003 非 repair_completed / 50000

#### 7.11.7 添加维修记录
**接口**: `POST /api/repair/:id/records`
**请求**: `{"comment": "已更换琴弦", "photos": ["/uploads/media/x.webp"]}`
**响应**: `{"code":20000,"data":{"id":"uuid"}}`
**说明**: 记录写入 `repair_records`；`photos` 为 URL 数组（`/upload` 返回的 `data.url`），同时逐张登记 `instrument_media`（batch_type=`repair`, is_display=false）。
**错误**: 40001 / 40002 / 50000

#### 7.11.8 我的维修列表
**接口**: `GET /api/repair/mine`
**说明**: 当前用户作为 `repair_worker_id` 且 `repair_status IS NOT NULL` 的乐器，按 `updated_at DESC`。
**响应**: `{"code":20000,"data":{"list":[Instrument...]}}`
**目标契约（#1882）**: pending 列表按操作员站点过滤

#### 7.11.9 待验收列表（#1892）
**接口**: `GET /api/repair/acceptance`
**说明**: 操作员站点内 `repair_status='repair_completed'` 的乐器（`current_site_id IN 操作员站点`），按 `updated_at DESC`；无站点成员 → 空集（不回落租户全量）。列表项在原 Instrument 字段外补 `repair_worker_name`（显示名，解析失败为 null）。
**用途**: 网点员工验收入口（`repair_completed` 不再只能靠扫码发现）；操作按钮由 `/repair` 面板按 R1 裁剪。
**响应**: `{"code":20000,"data":{"list":[Instrument + repair_worker_name...]}}`

---

### 7.12 客户维修工单 v3 — 维修工单与记录

> 权限组：`userOptionalAuth`（顾客无组织绑定）。**目标契约（#1880）**：以下顾客写操作须校验属主 `req.user_id == caller`；详情按「顾客本人 / 该单站点成员」可见并脱敏；创建须校验 `user_instrument` 属主。

#### 7.12.1 创建维修工单（**已废弃 #2055**）
**状态**: **端点已删除**（`POST /api/repair-requests` 及前端 `/create-repair` 页面一并移除）。
**原因**: 顾客手选「商户-网点」的 v3 创建流程废弃。新设计：
- 顾客 → 选维修师 → 创建**维修服务单**（`POST /api/user/repair-services`，`repair_requests.type='service'` + `technician_id`）
- 员工/维修师侧「乐器维修」由接收/归还**定损有损坏**自动置 `instrument.repair_status='repair_pending'` 驱动（`assessment.go` / `warehouse.go`），**不建维修工单**
**保留**: 读取路径 `GET /api/repair-requests`（顾客只读历史 + 员工网点视图）及在途单操作端点（pay/records/requote/tracking）不受影响。

#### 7.12.2 维修工单列表
**接口**: `GET /api/repair-requests`
**Query**: `scope=all|mine|unassigned`（可选，缺省为调用者默认 scope）、`status`（可选，逗号分隔多状态）
**说明（#3656 Rev3，当前登录组织上下文）**: USER → 本人维修工单（`user_id = sub`，仅 v3 legacy）；员工/维修师 → 统一判定 `resolveRepairCallerScope` + `applyWorkOrderScope`（角色只按当前登录组织关系：当前 org 的 relation role + `fn_roles`，不合并且它组织/本地 `site_members`/`users.roles`）：
- 商户员工（`merchant_admin`/`merchant_staff`）→ `scope=all` 本商户全部工单（`tenant_id IN merchantAnchors` 且站点属于本商户或空，排除他商户站点+本商户 tenant 误归属行）；`scope=unassigned` 未分配；`scope=mine` 越权 403。
- 纯维修师（`repair_technician`）→ `scope=mine` 仅 `worker_id` 本人（双键 Sub/本地 users.id，**不含本人创建**）；`scope=unassigned` `worker_id` 空且 `status NOT IN ('closed','cancelled')`；`scope=all` 越权 403。
- 组合身份（维修师 + 商户管理/员工）→ `all`/`mine`/`unassigned`，其中 `mine` 按维修师 `worker_id` 规则。
- 网点上下文（`site_admin`/`site_member`）→ `scope=all` 严格 `site_id = 当前网点` 且 `tenant_id` 属该网点商户锚；`scope=mine` 本站点 `created_by` 匹配本人（历史 `created_by IS NULL` 不进入 mine）；无 `unassigned`（403）。
- 平台/系统管理员 → 拒绝（403/40300）；跨商户严格隔离；**仅 v3 legacy（`type <> 'service'`，#2098）**；响应保留 `list` 形状并 `created_at DESC`。
**错误**: 无能力/越权 scope → HTTP 403 `{code:40300}`；非法 scope → 400 `{code:40002}`；`GET /api/merchant/repair-requests` 无能力 → 403/40300；`page_size` 仅支持 25/50（非法 400/40002）。

#### 7.12.2b 商户维修工单列表（PC）
**接口**: `GET /api/merchant/repair-requests`
**Query**: `scope=all|mine|unassigned`（按角色 allowed/default）、`status`、`start`/`end`（ISO8601，过滤 `created_at ∈ [start,end)`）、`page`、`page_size`（白名单 **25/50**，默认 25）
**说明**: handler 内统一谓词；固定 `type <> 'service'`、`ORDER BY created_at DESC`；响应 `{list,total,page,page_size}`，行含 `sn`/`site_name` 与可空 `created_by`（IAM sub；历史不回填）。
**错误**: 无能力/越权 scope 403/40300；非法 scope/page_size 400/40002。

#### 7.12.2c 认领维修工单
方法 `POST`，路径 `/api/repair-requests/:id/claim`（authRequired + ExplicitTenantScope）。
**说明**: 仅当前商户上下文的维修师/组合身份（`can_claim=true`）可认领本商户范围内 `worker_id` 为空且非终态的工单；条件 UPDATE（`WHERE worker_id IS NULL OR worker_id='' AND status NOT IN ('closed','cancelled')`）保证并发安全；本人已认领幂等 200；他人已认领/已结束 409/40900（明确中文错误）；不存在/跨商户 404/40400；无权限 403/40300；成功返回 `{id, worker_id, status}`（不改变状态、不写时间线）。
**错误**: 40001 / 40300 / 40400 / 40900。

#### 7.12.3 维修工单详情
**接口**: `GET /api/repair-requests/:id`
**说明**: 返回维修工单 + 派生字段，并含 `reporter_phone/reporter_address/reporter_postal_code`（PII）、`transit_site_*`（受控）、`created_by`；先按 id 读取（IdentityCtx 关闭自动租户范围），顾客本人可见，否则 `scope.allowsWorkOrder`（商户员工=商户范围；维修师=商户范围内本人 `worker_id` 或未分配非终态；组合=并集；网点=本站点；平台/越权/跨商户 404）。
**目标契约（#1880/#3656）**: 顾客本人 / 统一谓词可见，否则 404；受控情形对站点成员脱敏 PII
**错误**: 40001 / 40400

#### 7.12.4 添加维修工单记录
**接口**: `POST /api/repair-requests/:id/records`
**请求**: `{"comment": "...", "photos": ["key"], "video_url": "key"}`（三者至少一项）
**响应**: `data` = RepairRequestRecord（`id/repair_request_id/worker_id/comment/photos/record_type/created_at`）
**目标契约（#1880/#1884）**: 顾客本人或该单站点成员可写；技师/员工过程记录入口（#1884）
**错误**: 40002 参数/三者全空 / 40400 / 50000

#### 7.12.5 维修工单记录列表
**接口**: `GET /api/repair-requests/:id/records`
**响应**: `{records: [{id, repair_request_id, worker_id, worker_name, comment, photos, record_type, created_at}]}`（`photos` JSONB 字符串；`worker_name` 按 IAM sub 解析）
**错误**: 50000

---

### 7.13 客户维修工单 v3 — 报价与接受

#### 7.13.1 提交报价（维修师）
**接口**: `POST /api/repair-requests/:id/quotes`
**请求**（金额单位：**元**，落库转分）: `{"material_fee": 100, "service_fee": 50, "logistics_fee": 20, "duration": "3天", "comment": "..."}`
**响应**: `data` = RepairQuote（`material_fee/service_fee/logistics_fee` 为**分**；`quote_no`；`is_renegotiation`；`status`）
**说明**: 评论过敏感信息校验；报价 `site_id` 取技师站点；站点技师按 site_members 有效角色集合（roles 优先）判定；无 site_members 的商户级技师经 merchantTechnicianCoversSite 兜底，报价归属工单站点
**目标契约（#1881 R7）**: 仅受控/目标网点 `repair_technician`（含商户级技师）可提；路由移出 userOptionalAuth（匿名拒绝）
**错误**: 40001 / 40002 敏感信息 / 50000

#### 7.13.2 报价列表
**接口**: `GET /api/repair-requests/:id/quotes`
**说明**: 顾客（全权）见报价全字段；受控情形脱敏（去 `repair_request_id/site_id/worker_id/is_renegotiation`）；员工见站点报价 + `total_amount`（分）；另返回 `accepted_quote`（无则 `null`）
**目标契约（#1881 R7）**: 员工按本人全部站点过滤（修复 members[0]/空集回退）；商户级技师按本商户所属站点过滤报价可见集合（sites.tenant_id = tid）；跨网点/跨商户互不可见
**错误**: 40002 repair_request_id required

#### 7.13.3 接受报价（顾客）
**接口**: `POST /api/repair-requests/:id/quotes/:qid/accept`
**说明**: quote → accepted，维修工单 → `pending_payment`
**目标契约（#1880）**: 仅顾客本人可接受
**错误**: 40001 / 40400 quote not found / 40002 quote 非 pending / 50000

---

### 7.14 客户维修工单 v3 — 支付与物流流转

#### 7.14.1 支付
**接口**: `POST /api/repair-requests/:id/pay`
**说明**: `pending_payment` → 创建支付记录（调试期返回 `payment_required`）
**响应**: `{"payment_required": true, "amount": 6000.0, "out_trade_no": "..."}`
**⚠️ 单位异常**: `amount` 为**元**（`amount.ToYuan()`），与全系统「分为单位」约定不一致（#1887 标注；建议后续统一为分）
**目标契约（#1880）**: 仅顾客本人可支付
**错误**: 40001 / 40400 / 40004 非 pending_payment / 40002 无已接受报价或金额非正 / 50000

#### 7.14.2 填写寄送物流（顾客）
**接口**: `PUT /api/repair-requests/:id/tracking`
**请求**: `{"tracking_company": "顺丰", "tracking_number": "SF..."}`（number 必填）
**说明**: 仅 `pending_ship` 可更新 → `shipping`
**目标契约（#1880）**: 仅顾客本人
**错误**: 40002 / 40400 / 40003 状态不符

#### 7.14.3 网点确认收货
**接口**: `POST /api/repair-requests/:id/receive`
**说明**: `shipping`/`transit_in` → `repairing`（拆箱场景另经 transit-relay）
**响应**: `{status}`
**目标契约（#1881）**: 按状态校验目标/受控/中转网点成员
**错误**: 40400 / 40002 状态不符

#### 7.14.4 中转处理（中转网点员工）
**接口**: `POST /api/repair-requests/:id/transit-process`
**请求**（单位：**元**）: `{"transit_service_fee": 30, "transit_logistics_fee": 50}`
**说明**: `transit_processing` → `pending_assessment`；写入 `repair_transit_orders` 并扇出受控网点
**目标契约（#1881）**: 仅 `transit_site_id` 成员
**错误**: 40400 / 40002 状态或 merchant_type 不符 / 50000

#### 7.14.5 中转转发（拆箱/重装）
**接口**: `POST /api/repair-requests/:id/transit-relay`
**请求**: `{"direction": "in|out", "transit_order_number": "...", "unpack_photos": ["key"], "repack_company": "...", "repack_tracking_number": "...", "note": "..."}`
**说明**: 按 direction 操作转入/转出 transit order（状态/照片/重装单号）
**目标契约（#1881）**: 仅该 transit order 的 `site_id` 成员
**错误**: 40400 维修工单/transit order not found / 40002

#### 7.14.6 维修完成（客户维修工单）
**接口**: `POST /api/repair-requests/:id/complete`
**说明**: `repairing` → `return_pending`
**目标契约（#1881）**: 仅该单站点（受控网点）成员/技师
**错误**: 40400 / 40002 状态不符

#### 7.14.7 重新报价（维修师，仅一次）
**接口**: `POST /api/repair-requests/:id/requote`
**请求**（单位：**元**）: 同 §7.13.1
**响应**: `data` = RepairQuote（`is_renegotiation=true`）
**目标契约（#1881）**: 仅受控网点 `repair_technician`；仅一次
**错误**: 40400 / 40002 非 repairing 或已重报 / 40002 敏感信息 / 50000

#### 7.14.8 拒绝重新报价（顾客）
**接口**: `POST /api/repair-requests/:id/requote-reject`
**说明**: 回退结算：`refund = (材料+服务) - 检查费`（分），维修工单 → `return_pending`
**响应**: `{"refund": 0, "retained_fees": 5000}`（分）
**目标契约（#1880）**: 仅顾客本人（资金操作）
**错误**: 40400 / 40002 非 repairing 或无可回滚报价 / 50000

#### 7.14.9 填写发回物流（员工）
**接口**: `PUT /api/repair-requests/:id/return-shipping`
**请求**: `{"return_company": "顺丰", "return_tracking_number": "SF..."}`（number 必填）
**说明**: `return_pending` → `returned`（全权）/ `transit_out`（受控）
**目标契约（#1881）**: 仅该单站点成员
**错误**: 40002 / 40400 / 40003 状态不符

#### 7.14.10 确认收货（顾客）
**接口**: `POST /api/repair-requests/:id/confirm-receipt`
**说明**: `returned` → `closed`
**目标契约（#1880）**: 仅顾客本人
**错误**: 40400 / 40002 非 returned / 50000

---

### 7.15 维修服务（#1942，type='service' 分支）

> 维修从「已出租乐器的维修工单」重构为「可独立购买的服务商品」：用户选维修师、可咨询、不绑租赁乐器。与 v3 维修工单（§7.12-7.14）并存，入口区分「维修工单」（存量，创建已废弃 #2055）/「维修服务」（本分支）。
>
> **#3727 术语范围**：仅维修服务线（`repair_requests.type='service'`）及员工后台对应展示统一为 `物流费/上门费*`（含时间线 `物流费/上门费预估`、补缴通知 `维修单需补缴物流费/上门费` / `实际物流费/上门费超出已付` / `action_data.label=物流费/上门费补缴`、支付明细 `物流费/上门费补缴` / `物流费/上门费预估`）；租赁、旧 v3 维修工单、分段物流费（`分段物流费登记` / `分段物流费（实填）` / `第 N 段物流费`）、寄递提示标签（`物流公司`/`物流单号`/`物流信息`/`寄出物流`/`发回物流`）与 AddLegFee 既有错误文案保持不变。

#### 7.15.1 创建维修服务单（用户）
**接口**: `POST /api/user/repair-services`
**请求**: `{description, photos[], video?, user_instrument_id?, technician_id, return_address}`——描述必填、照片 ≤6、**试奏视频可选 ≤1 段**（#2060：`video` 为 `/upload` 视频分支返回的 file_key → 落 `repair_requests.video_url`，≤500 字符，大小受 `video_max_size` 约束）；**#3727：`return_address` 必填**（string，地址快照；trim 后缺失/空串/纯空白返回 `40002`「请选择返程地址」；>500 字符返回 `40002`「返程地址过长（≤500）」；落 `repair_requests.return_address`；快照格式 = 收件人 + 手机号 + 省市区 + 详细地址 + 可选邮编，与 `orders.delivery_address` 同一 helper）；不填识别码
**响应**: 返回 `repair_code`（6 位唯一编码，数字+大写字母，冲突重试）
**说明**: 分配 6 位编码并展示「请将该编码写在物流单信息栏」
**副作用（#2090）**: 通知锁定的维修师（`action_type=repair_svc_quote`，`ref_id`=本单 ID）
**目标契约（#1942）**: 用户本人
**错误**: 40002（含 #3727 `return_address` 必填「请选择返程地址」/ 超 500 字符「返程地址过长（≤500）」）/ 50000

#### 7.15.2 维修服务单列表（我的）
**接口**: `GET /api/user/repair-services`
**说明**: **顾客专属**（按本人 user_id；员工/技师不展示该面板，#2128）
**目标契约（#1942）**: 用户本人

#### 7.15.2b 维修服务单任务列表（技师/员工）
**接口**: `GET /api/repair-services`
**参数**: `scope=all|mine`（缺省为调用者默认；`unassigned` 越权 403/40305，旧 `scope=site` 与未知值 400/40002「scope 仅支持 all 或 mine」）、`status=<csv>`、`start`/`end`（ISO8601，可选；`updated_at ∈ [start,end)`）、`sort`
**门控**: authRequired；仅商户上下文且具备服务单能力（`service_scopes` 非空）可调用；网点上下文/平台/顾客 → 403/40300
**说明（#3656 Rev3）**: 统一谓词 `applyServiceOrderScope`：`scope=all` → 商户员工/组合按 `tenant_id IN merchantAnchors`（本商户全部服务单）；`scope=mine` → 维修师/组合按 `tenant_id IN merchantAnchors AND CAST(technician_id AS TEXT) IN (Sub,本地 users.id)`；纯维修师仅 `mine`；不新增/改变响应 `list/total` 形状与 `user_name` 补充。
**#3728 联系信息回填**: 响应行在既有 `applyServiceOrderScope` 授权结果内附带只读 `customer_phone`（按页内 `user_id` 批量回填 `users` 双键 `id`/`iam_sub`，默认地址 `user_addresses.phone` 非空时覆盖，与详情 `customer.phone` 同源；无值输出空串）与 `return_address`（#3727 模型字段序列化输出）；不新增端点/不放宽权限。
**租户口径（#2248）**: 服务单归属锚定**商户 org**；多商户共享的 `merchants.tenant_id` 不进入 staff 可见范围，也不作为写入锚。

#### 7.15.2c 商户维修服务单列表（PC 后台，#2129 / #2229 / #3656）
**接口**: `GET /api/admin/repair-services`
**门控**: `authRequired` + `ExplicitTenantScope()`；handler 内统一谓词门控（`service_scopes` 为空/网点/平台 → HTTP 403 / `{code:40305,message:"当前账号无权执行此操作"}`；不再挂 cus_perm `repair:read`）
**参数**: `scope=all|mine`（商户员工仅 `all`；纯维修师仅 `mine`；组合 `all|mine`；越权 403/40305，非法值 400/40002）、`start`/`end`（ISO8601，可选；过滤 **`created_at ∈ [start,end)`**）、`page`、`page_size`（白名单 **25/50**，默认 25）、`status`（csv）
**排序**: 固定 `created_at DESC`（不再按 `updated_at`）
**返回**: `{list:[{id, repair_code, status, description, customer_name, customer_phone, technician_name, quote_total_cents, paid_cents, cash_paid_cents, coupon_discount_cents, shortfall_cents, created_at, updated_at}], total, page, page_size}`
**报价合计口径（#3718）**: `quote_total_cents = quote_repair_cents + quote_material_cents + quote_logistics_cents`（`quote_logistics_cents` 为物流费/上门费预估，空值按 0；字段结构不变）；PC 服务单列表列头 `报价合计（含物流费）` 按该值展示。
**支付汇总口径（#3677）**: `paid_cents = Σ(amount + coupon_discount)`、`cash_paid_cents = Σ(amount)`、`coupon_discount_cents = Σ(coupon_discount)`，均取 `order_type='repair' AND type='payment' AND status='paid'`；全额优惠 waived（`amount=0, coupon_discount=原价`）`paid_cents=原价`（非 0），补缴已支付的新 paid 记录计入已付，未支付订单三者为 0。`shortfall_cents = Σ(amount)` 取 `order_type='repair' AND type='payment' AND status='pending' AND method='shortfall'`，与详情 `payments.pending_shortfall_cents` 同源同值。
**#2229**: 顾客信息为**完整值**（不脱敏——脱敏属"受控商户"口径，当前不适用）
**维修师（#3656 Rev3）**: 纯维修师 `scope=mine` 仅返回指派给本人的服务单（列表与 `GET /api/user/repair-services/:id` 详情同一谓词 `allowsServiceOrder`，双键 Sub/本地 users.id）；网点上下文访问服务单列表/详情 → 403/40305 或 403/40300。

#### 7.15.2c2 当前用户维修域能力（`GET /api/site-members/me`）
**说明**: `data` 保留 `roles`/`sites`，新增 `repair_access`：`{context, roles, tabs, default_tab, work_scopes, default_work_scope, service_scopes, default_service_scope, can_claim}`。值来自当前登录组织上下文矩阵（商户员工 / 纯维修师 / 组合 / 网点级 / 平台或顾客无能力）；PC 与移动端均只消费该字段做 UI 门控。

#### 7.15.2c3 维修师工作台与详情（#3656 Rev3）
`GET /api/user/repair-services/:id`：顾客本人可见；否则 `allowsServiceOrder`（商户员工/组合 = 商户范围；纯维修师 = 商户范围且 `technician_id` 双键本人；网点/平台/未知 → 403/40300；跨商户/非本人 403）。
`repair_requests.created_by`（可空 varchar(255) index，迁移 `20261220001`）：新创建路径写创建人 IAM sub；历史不回填（NULL 仅出现在工单 `all` 范围，不进入网点 `mine`）。

#### 7.15.2d 转派维修服务单（网点管理员，#2229）
**接口**: `POST /api/repair-services/:id/reassign`
**请求**: `{technician_id, reason}`（`reason` **必填**，写入时间线与审计）
**说明**: 询价阶段（`pending_quote`）把维修单转派给**本商户其他在册维修师**（`technician_profiles status=active`）；线下已与顾客沟通同意（系统不留痕）；**主状态不变**（仅归属变更）；写时间线 `reassigned` + `audit_logs(action=reassign_repair_service, details={reason, from_technician_id, to_technician_id})`；通知原/新师傅（`repair_svc_reassign`）
**错误**: `40002`（缺 reason / 目标==当前师傅）、`40300`（非本商户网点管理员）、`40003`（目标非本商户在册维修师）、`40900`（非 `pending_quote`）、`40400`（单不存在）

#### 7.15.2e IAM 事件回调（HMAC，无 JWT，#2228 P1）
**接口**: `POST /api/iam/callback`
**签名**: `X-IAM-Signature: sha256=<HMAC-SHA256(body, ns.callback_secret)>`；`X-IAM-Event-ID`（幂等，5 分钟去重缓存）
**事件**:
- `user.registered`（既有）：本地补建用户（零 UUID 租户形态）
- `user.org_bound`（既有）：同步本地 org/role
- `user.activated`（**#2228 新增**）：受邀人经 IAM 邮件邀请激活（`/confirm` → `status=active`）后，完成本侧邀请绑定——本地用户补建兜底 + 其全部 pending 定向邀请执行 `bindInvitee`（组织关系 + **职能角色模板**（#2032））并标记邀请 `accepted`；失败返回 500 触发 IAM 重试（全链路幂等）

#### 7.15.3 维修服务单详情
**接口**: `GET /api/user/repair-services/:id`
**说明**: 当前用户维修服务单详情；响应 `repair` 含加价相关字段：`adjust_type`（`mandatory` 必选加价 / `optional` 可选增项 / 历史为空）、`adjust_note`、`incurred_repair_cents`（必选已产生检测/前置工时费）、`adjusted_quote_cents`（加价后新修理费总价 = 新工时费 + 新物料费，不含物流；旧 payload 记录为旧「新修理费总价」）、`adjust_labor_cents`（新工时费，拆分加价记录）、`adjust_material_cents`（新物料费，拆分加价记录；历史/旧 payload 行两列为 null）、`adjust_logistics_cents`（#3720 加价后新物流费，全量绝对值含原预估；未传该字段的历史/旧 payload 为 null，旧 payload 显式传入时落库非 NULL，读取回落 `quote_logistics_cents`）、`quote_status`；**#3727：`repair.return_address` 返回创建时保存的返程地址快照（历史老单可能为空串 `""`；快照不随地址簿修改/删除变化）；`customer.address` 仍为默认地址供历史 fallback**
**可见性（#3656 Rev2）**: 顾客本人；店员/OWNER → 本商户范围（`MerchantScopes`）；纯维修师 → 仅 `isAssignedTechnician` 双键（Sub/本地 users.id）指派给本人的服务单；无能力/跨商户 → 403/404（统一谓词 `canViewServiceOrder`）
**联系信息可见性（#3728）**: 响应 `repair.return_address` 与 `customer.phone` 仅对顾客本人或通过 `allowsServiceOrder` 的调用方返回（指派维修师/本商户员工/组合；其他 403/404）；`customer.phone` 取值 `users.phone`，默认地址 `user_addresses.phone` 非空时覆盖；手机号可见范围与既有守卫一致，不新增/不放宽权限。
**支付汇总（#3677）**: `payments = {made_cents, cash_paid_cents, coupon_discount_cents, pending_shortfall_cents, refund_cents, records[]}`；`made_cents = Σ(amount + coupon_discount)` 与列表 `paid_cents` 同口径（已付记录，含补缴已支付）；`cash_paid_cents`/`coupon_discount_cents` 为拆分子项；`pending_shortfall_cents` 与列表 `shortfall_cents` 同源同值；`records[]` 仍逐笔返回 `amount_cents`/`coupon_discount_cents`/`status`/`method`（#2120）。`POST /api/repair-services/:id/dispatch` 的现金结算数学不变（`prepaid_cents` 仍为已付现金合计，`actual_cents` 仍扣减优惠抵扣），展示汇总与结算现金口径分离。
**报价展示口径（#3718/#3720）**: 客户端仅使用详情 `repair` 既有字段派生展示（后端字段/公式不变）：`报价合计（不含物流费） = quote_repair_cents + quote_material_cents`；`报价合计（含物流费） = 报价合计（不含物流费） + quote_logistics_cents`；拆分加价 `新总价（不含物流费） = adjusted_quote_cents`，历史加价 `新总价（不含物流费） = adjusted_quote_cents + quote_material_cents`；`加价后合计（含物流费） = 新总价（不含物流费） + 有效物流费`，有效物流费 = `adjust_logistics_cents ?? quote_logistics_cents`（未传/历史 NULL 回落 `quote_logistics_cents`，空值按 0）；拆分加价详情/响应卡另展示 `加价后物流费` 行（有效物流费）。
**目标契约（#1942）**: 用户本人

#### 7.15.4 选择维修师（用户）
**接口**: `POST /api/user/repair-services/:id/select-technician`
**请求**: `{technician_id}`
**说明**: 用户选择维修师（`technician_profiles` 基础档案：姓名/照片/简介/专长）
**目标契约（#1942）**: 用户本人

#### 7.15.5 报价（维修师）
**接口**: `POST /api/repair-services/:id/quote`
**请求**: 修理费 + 料钱 + 物流费/上门费预估（`quote_repair_cents` / `quote_material_cents` / `quote_logistics_cents`；料钱 #2085，可空=0；初始报价物料费计入原总价并参与拆分加价补差基数（`quote_repair_cents + quote_material_cents`）；#3720 原报价全量合计 = `quote_repair_cents + quote_material_cents + quote_logistics_cents`，有效物流费未调整时回落 `quote_logistics_cents`）；**#3727：`quote_logistics_cents` 接受省略、`null`、空字符串 `""`、`0` 并归一为 `0`；负数或非法类型返回 `40002`「报价金额不正确」**（修理费/料钱校验不变）
**说明**: 直连 1 段受管物流；受控组合 3 段受管物流；报价时间线文案 `物流费/上门费预估`
**副作用（#2090）**: 通知顾客（`action_type=repair_svc_review`，`ref_id`=本单 ID）
**目标契约（#1942）**: 该单维修师（repairReqRequired 组）

#### 7.15.6 用户接受报价（用户）
**接口**: `POST /api/user/repair-services/:id/accept`
**说明**: 接受报价 → 虚拟商品支付 → 会话建立（状态 `paid`）
**目标契约（#1942）**: 用户本人

#### 7.15.7 用户寄出（用户）
**接口**: `POST /api/user/repair-services/:id/ship`
**请求**: `{tracking_number}`
**说明**: 用户自寄出（物流信息栏须写 6 位编码），状态 `shipped`
**目标契约（#1942）**: 用户本人

#### 7.15.8 分段物流费（网点/中转员工）
**接口**: `POST /api/repair-services/:id/legs`
**请求**: `{leg, logistics_fee_cents}`；**#3727：`logistics_fee_cents` 接受省略、`null`、空字符串 `""`、`0` 并归一为 `0`；负数或非法类型返回 `40002`「上门费金额不正确」**；既有「当前状态不允许收取上门费」/「添加上门费失败」文案保持不变
**说明**: 每段发运经手员工实填本段物流费，落库 `repair_logistics_fees`；末段触发结算；时间线 `第 N 段物流费` 与分段物流费文案不变
**目标契约（#1942）**: 经手网点/中转员工（repairReqRequired 组）

#### 7.15.9 加价申请（维修师）
**接口**: `POST /api/repair-services/:id/adjust`
**请求**: `{new_quote_cents, adjust_labor_cents?, adjust_material_cents?, adjust_logistics_cents?, adjust_type, adjust_note, incurred_cents?}`
- `new_quote_cents`：新修理费总价（必填，≥0；**全量（含原价）**口径，不含物流费）；拆分请求必须等于 `adjust_labor_cents + adjust_material_cents`；全量新总价 = `new_quote_cents + effectiveLogistics` 不得低于原报价全量合计 `quote_repair_cents + quote_material_cents + quote_logistics_cents`（旧 payload 未传新物流字段时回落 `quote_logistics_cents`，等价于不得低于原修理费 `quote_repair_cents`）
- `adjust_labor_cents`：新工时费（拆分请求成对必填，> 0；**全量（含原价）**绝对值，分）
- `adjust_material_cents`：新物料费（拆分请求成对必填，≥ 0；**全量（含原价）**绝对值，分）
- `adjust_logistics_cents`：新物流费（可空，≥ 0；**全量，含原预估**绝对值，分）；缺省/未传时沿用原报价物流费预估 `quote_logistics_cents`（`effectiveLogistics = adjust_logistics_cents ?? quote_logistics_cents`，nil→0），未传时落库 NULL 不回填；旧 payload 显式传入时同样落库非 NULL
- 拆分字段**成对提供**（`adjust_labor_cents` 与 `adjust_material_cents` 同时提供）；两者均省略 = 旧 payload 兼容形状（保持 #3622 旧语义，`adjusted_quote_cents = new_quote_cents`，两拆分列落 NULL；`adjust_logistics_cents` 未传为 NULL、旧 payload 显式传入时落库非 NULL）
- `adjust_type`：加价类型，**必填** ∈ `mandatory`（必选加价，不加价无法继续维修）/ `optional`（可选增项，不接受仍按原报价继续基础维修）
- `adjust_note`：加价说明/费用依据，**必填**，trim 后 1–200 字
- `incurred_cents`：已产生检测/前置工时费；**必选加价必填且 > 0 且 ≤ `new_quote_cents`**；**可选增项须省略或 0**
**说明**: 维修师发现与描述不符需加钱，提交加价申请，状态 `adjust_pending`（仅 `repairing` 可发起）。`adjust_labor_cents`/`adjust_material_cents`/`adjust_logistics_cents`/`new_quote_cents` 均为**全量（含原价/含原预估）**绝对值；全量新总价（`new_quote_cents + effectiveLogistics`，其中 `effectiveLogistics = adjust_logistics_cents ?? quote_logistics_cents`）不得低于原报价全量合计 `quote_repair_cents + quote_material_cents + quote_logistics_cents`（等于允许，允许内部结构调整；旧 payload 等价于 `new_quote_cents >= quote_repair_cents`）；拆分请求落库 `adjust_labor_cents` / `adjust_material_cents` / `adjust_logistics_cents`（未传保持 NULL，读取回落 `quote_logistics_cents`）/ `adjusted_quote_cents = 工时费 + 物料费`（新修理费总价，不含物流）；旧 payload 落库两拆分列为 NULL；`adjust_logistics_cents` 未传时为 NULL、旧 payload 显式传入时落库非 NULL；且 `adjusted_quote_cents = new_quote_cents`；补差统一 = `max(0, 全量新总价 − 原报价全量合计)`（拆分 = `max(0, (adjust_labor_cents + adjust_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`；旧记录 = `max(0, (adjusted_quote_cents + quote_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`，未传新物流字段时等价旧公式）；可选增项被拒（`quote_status=declined`）后可再次 adjust，基准仍为原报价；已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空）后禁止再次发起加价（40900 `该维修单已接受过加价，不能再次发起加价`）
**响应**: `{id, status, payable_cents, adjust_type, adjust_note, incurred_cents, new_quote_cents, adjust_labor_cents, adjust_material_cents, adjust_logistics_cents, new_total_cents}`（`adjust_labor_cents`/`adjust_material_cents` 仅拆分请求返回真实值；`adjust_logistics_cents` 为有效物流费，`new_total_cents` 为全量含物流新总价）
**错误 40002**: 缺 `adjust_type`/缺 `adjust_note`/说明超 200 字/非法类型/必选缺已产生工时费或为 0/超新报价/可选携带非零工时费/拆分字段只填其一（`请同时填写工时费与物料费`）/工时费或物料费为负（`工时费与物料费不能为负`）/物流费为负（`物流费不能为负`）/工时费 ≤ 0（`请填写正确的工时费`）/`new_quote_cents` ≠ 工时费+物料费（`新总价与工时费、物料费之和不一致`）/全量新总价低于原报价全量合计（`新总价不能低于原报价合计（¥W）`，金额含物流费）；40900：非 `repairing` 或缺少报价；已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空）后再次发起加价（`该维修单已接受过加价，不能再次发起加价`）
**副作用（#2090/#3622/#3662/#3720）**: 写入 `adjust_requested` 时间线，拆分请求含构成（必选：`发起必选加价：新工时费 X 元，新物料费 Y 元，新物流费 Z 元，新总价 W 元，已产生检测/前置工时费 V 元，说明：<note>`；可选：`发起可选增项：新工时费 X 元，新物料费 Y 元，新物流费 Z 元，新总价 W 元，说明：<note>`，新总价为全量含物流），旧 payload 保留旧模板；通知顾客（`action_type=repair_svc_adjust`，`ref_id`=本单 ID），拆分请求正文含类型、工时费、物料费、物流费、新总价（全量）、说明与拒绝后果（必选：拒绝将终止维修并按已产生检测/前置工时费结算退款；可选：拒绝仍按原报价继续基础维修）
**目标契约（#1942）**: 该单维修师（repairReqRequired 组）

#### 7.15.10 加价响应（用户）
**接口（接受）**: `POST /api/user/repair-services/:id/adjust/accept`
**接口（拒绝）**: `POST /api/user/repair-services/:id/adjust/decline`
**接受说明**: 必选加价/可选增项通用；返回 `{payable_cents}`。补差口径（#3720 统一全量含物流：全量新总价 = 新工时费 + 新物料费 + 有效物流费，原报价全量合计 = 工时费 + 物料费 + 物流费预估）：`effectiveLogistics = adjust_logistics_cents ?? quote_logistics_cents`（nil→0）；拆分请求（`adjust_labor_cents`/`adjust_material_cents` 均非空）= `max(0, (adjust_labor_cents + adjust_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`；旧 payload/历史记录 = `max(0, (adjusted_quote_cents + quote_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`（未传新物流字段时等价旧公式 `max(0, adjusted_quote_cents − quote_repair_cents)`）。用户随后 `POST /api/pay/prepay` 支付差价，回调置 `quote_status=accepted` 且状态回到 `repairing`。
**结算说明**: 拆分 accepted 记录结算基准 = `adjust_labor_cents + adjust_material_cents + Σ物流段实填`（新总价已含新物料费，**不重复加原 `quote_material_cents`**；补差已含物流差额，发回按实际分段物流实填对账，多退少补）；旧 payload/历史 accepted 记录保持 `adjusted_quote_cents + quote_material_cents + Σ物流段实填`；未加价/可选拒绝 = `quote_repair_cents + quote_material_cents + Σ物流段实填`；必选拒绝（含历史空类型）= `incurred_repair_cents + quote_material_cents + Σ物流段实填`；拒绝分支不收取调整后物流费。
**已接受后限制**: 已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空）后禁止再次 `POST /api/repair-services/:id/adjust`（返回 409/40900 `该维修单已接受过加价，不能再次发起加价`）。
**拒绝说明**: 仅 `adjust_pending` 可响应，按 `adjust_type` 分流：
- `optional` 可选增项 → `quote_status=declined`，状态回到 `repairing`（继续按原报价维修），响应 `{status:"repairing", action:"continue"}`；
- `mandatory` 必选加价（及历史空类型）→ `quote_status=declined`，状态置 `done_repair`（待发回），响应 `{status:"done_repair", action:"stopped"}`，发回结算扣除已产生检测/前置工时费（不得全额退款），与回程实际物流费一并结清（不采用加价中的新物料费）。
**目标契约（#1942）**: 用户本人

#### 7.15.11 完成修理（维修师）
**接口**: `POST /api/repair-services/:id/complete`
**请求**: `{photos: string[]}` —— **必填且 ≥1 张、≤9 张**（照片先经 `POST /api/upload` 上传并取返回 `file_key` 列表；与收货同口径）
**说明**: 维修师点完成 → 乐器待发回，状态 `repairing` → `done_repair`；状态更新与时间线 `repair_request_records(record_type='repair_completed', comment='师傅完成修理', photos=[...])` 在同一事务写入；响应 `{id, status}`
**错误**: 无 body 或 `photos` 缺失/为空 → HTTP 400 `40002`「请先拍照留档」；`photos` > 9 张 → HTTP 400 `40002`「维修照片最多 9 张」；非法 JSON → `40002`（`bindmsg` 中文消息）；非 `repairing` → HTTP 409 `40900`「当前状态无法完成维修」（权限/租户/状态检查先于照片校验）；无权限/跨商户 → `40300`/`40400`
**历史兼容**: 既有 `repair_request_records.photos` 列默认 `'[]'`；历史无照片记录（`photos=[]`/缺省）继续可读，`GET /api/user/repair-services/:id` 照常返回时间线
**目标契约（#1942）**: 该单维修师（repairReqRequired 组）

#### 7.15.12 网点发回（员工）
**接口**: `POST /api/repair-services/:id/dispatch`
**请求**: `{tracking_company, tracking_number, logistics_fee_cents}`（`tracking_number` 必填）；**#3727：`logistics_fee_cents` 接受省略、`null`、空字符串 `""`、`0` 并归一为 `0`；负数或非法类型返回 `40002`「物流费/上门费金额不正确」**；补缴通知标题 `维修单需补缴物流费/上门费`、正文含 `实际物流费/上门费超出已付`、补缴 `action_data.label=物流费/上门费补缴`
**说明**: 网点员工联系物流、填本段实际物流费 → 发回 → 触发结算
**目标契约（#1942）**: 经手网点员工（repairReqRequired 组）

#### 7.15.13 待发回列表（网点）
**接口**: `GET /api/repair-services/pending-dispatch`
**说明**: 待发回维修服务单列表（repairReqRequired 组）
**目标契约（#1942）**: 网点员工

#### 7.15.13a 支付明细查询（用户，#2096）
**接口**: `POST /api/pay/calculate {type:"repair_service", id:<维修单id>}`
**响应**: `{title:"维修服务支付", amount, details:{items:[修理费/料钱/物流费/上门费预估/加价补差], total}}`（金额分；repairServicePaymentAmount 服务端权威）；**#3727：`title`/`items[].label` 使用 `物流费/上门费补缴`（补缴）与 `物流费/上门费预估`（预付明细）；`GET /api/admin/repair-services` 服务单详情标签同步为 `物流费/上门费预估`**
**说明**: 供标准支付页渲染明细与优惠码；coupon 走 prepay 通用分支（waive/percent）
**目标契约（#1942）**: 用户本人

#### 7.15.14 拒绝报价（用户，#2093）
**接口**: `POST /api/user/repair-services/:id/quote/decline`
**请求**: `{reason, note?}`——reason ∈ `too_expensive` / `found_other` / `solved` / `other`；note ≤200 字
**说明**: 仅 `pending_payment` + `quote_status=pending` 可拒；终态 `cancelled`（无支付无退款）
**副作用（#2090/#2093）**: 通知师傅「报价被拒绝」（`action_type=repair_svc_declined`）
**目标契约（#1942）**: 用户本人
**错误**: 40002（非法理由/超长）/ 40300（非本人）/ 40900（非待付款态）

#### 7.15.15 评价（用户）
**接口**: `POST /api/user/repair-services/:id/review`
**请求**: 评分（1-5）+ 留言 + 照片（≤6，走 /upload）
**说明**: 结算完成（发回）后推送「维修完成」通知含评价邀请；PC 后台维修管理页可见
**目标契约（#1942）**: 用户本人

---


## 八、个人中心模块

### 8.1 租约管理

**接口**: `GET /api/user/leases`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "lease-001",
        "order_id": "order-001",
        "instrument_name": "雅马哈立式钢琴 U1",
        "start_date": "2026-03-21",
        "end_date": "2027-03-21",
        "accumulated_months": 8,
        "status": "active"
      }
    ],
    "total": 3
  }
}
```

---

### 8.2 租转售进度

**接口**: `GET /api/user/leases/:id/progress`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "lease_id": "lease-001",
    "instrument_name": "雅马哈立式钢琴 U1",
    "accumulated_months": 8,
    "total_required_months": 12,
    "progress_percentage": 66.7,
    "remaining_months": 4,
    "estimated_transfer_date": "2025-07-21",
    "transfer_eligible": false,
    "message": "🎁 距离永久拥有仅剩 4 个月"
  }
}
```

---

### 8.3 电子所有权证明

**接口**: `GET /api/user/ownership/:id`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "certificate_id": "cert-001",
    "order_id": "order-001",
    "instrument": {
      "id": "instr-001",
      "name": "雅马哈立式钢琴 U1",
      "sn": "SN-2024-0001"
    },
    "owner": {
      "user_id": "user-001",
      "name": "张三",
      "phone": "138****8888"
    },
    "transfer_date": "2027-03-21",
    "certificate_url": "https://cdn.example.com/certificates/cert-001.pdf"
  }
}
```

---

### 8.4 下载 PDF 证明

**接口**: `GET /api/user/ownership/:id/download`

**响应**: 二进制 PDF 文件流

**Headers**:
```
Content-Type: application/pdf
Content-Disposition: attachment; filename="ownership_certificate_001.pdf"
```

---

### 8.5 文件上传

**接口**: `POST /api/upload`

**Content-Type**: `multipart/form-data`

**表单字段**:
- `file`: 文件数据
- `type`: 文件类型 (optional)

**响应**:
```json
{
  "code": 20000,
  "data": {
    "file_id": "file-001",
    "url": "https://cdn.example.com/uploads/image.jpg",
    "filename": "image.jpg",
    "size": 2048576
  }
}
```

### 8.6 逾期租约列表

**接口**: `GET /api/overdue-leases`

**说明**: 获取所有逾期未归还的租约列表

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "lease_id": "lease-002",
        "order_id": "order-002",
        "instrument_name": "雅马哈立式钢琴 U3",
        "user_name": "李四",
        "user_phone": "139****9999",
        "end_date": "2026-03-15",
        "overdue_days": 7,
        "monthly_rent": 800,
        "deposit": 5000
      }
    ],
    "total": 3
  }
}
```

### 8.7 收藏列表


**接口**: `GET /api/user/favorites`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "fav-001",
        "instrument_id": "instr-001",
        "instrument_name": "雅马哈立式钢琴 U1",
        "added_at": "2026-03-20T18:00:00Z"
      }
    ],
    "total": 5
  }
}
```

---

### 8.8 添加收藏

**接口**: `POST /api/user/favorites`

**请求 Body**:
```json
{
  "instrument_id": "instr-002"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "favorite_id": "fav-002",
    "created": true
  }
}
```

---

### 8.9 取消收藏

**接口**: `DELETE /api/user/favorites/:id`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "deleted": true
  }
}
```

---

### 8.10 地址管理

#### 8.10.1 地址列表

**接口**: `GET /api/user/addresses`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "addr-001",
        "recipient_name": "张三",
        "phone": "13800000000",
        "province": "北京市",
        "city": "北京市",
        "district": "朝阳区",
        "detail": "xxx路123号",
        "postal_code": "100000",
        "is_default": true,
        "created_at": "2026-06-01T10:00:00Z",
        "updated_at": "2026-06-01T10:00:00Z"
      }
    ]
  }
}
```

---

> **前端共享选择器消费契约（#3727）**：`GET /api/user/addresses` 返回地址列表（共享 `AddressSelector` 弹窗内部滚动，自动高亮当前已选或 `is_default` 地址，用户确认后才回填）；`POST /api/user/addresses` 成功返回地址对象（HTTP 201 / `code:20000`，保存后自动选中并回填）；重复地址返回 HTTP 409 / `code:40900` + `data.address_id`（按 #2979 提示「该地址已存在，已为您选中」后自动选中既有地址）；`40002` 与网络错误保留表单并提示，不静默吞错。快照格式统一由 `formatAddressSnapshot` 生成（收件人 + 手机号 + 省市区 + 详细地址 + 可选邮编），与 `orders.delivery_address` 共用同一 helper。

#### 8.10.2 新增地址

**接口**: `POST /api/user/addresses`

**请求 Body**:
```json
{
  "recipient_name": "李四",
  "phone": "13900000000",
  "province": "上海市",
  "city": "上海市",
  "district": "浦东新区",
  "detail": "xxx路456号",
  "postal_code": "200000",
  "is_default": false
}
```

**必填字段**: `recipient_name`（收件人）、`phone`（手机号）、`province`（省份）、
`city`（城市）、`detail`（详细地址）。`district`（区/县）在直辖市与特别行政区可为空；
`postal_code` 可选（非空时由前端校验 6 位数字）。

**校验失败**: `400` + `{"code": 40002, "message": "参数不合法：<字段称呼>不能为空"}`——
只报**第一个**缺失字段，顺序为 收件人 → 手机号 → 省份 → 城市 → 详细地址；纯空白串
（`"   "`）同样按缺失处理。

**重复地址（#2979）**: `user_id + recipient_name + phone + detail` 四元组已存在时返回
`409` + 结构化 `data`（**客户端据此自动选中既有地址，不得重复创建，也不得按文案匹配**）：

```json
{
  "code": 40900,
  "message": "该收货地址已存在",
  "data": {
    "address_id": "addr-001",
    "address": {
      "id": "addr-001",
      "recipient_name": "李四",
      "phone": "13900000000",
      "province": "上海市",
      "city": "上海市",
      "district": "浦东新区",
      "detail": "xxx路456号",
      "postal_code": "200000",
      "is_default": false
    }
  }
}
```

- `data.address_id` 是既有行的 id；`data.address` 是既有行快照（`is_default` 为现值，
  服务端不改写它）。
- 客户端应：提示「该地址已存在，已为您选中」→ 选中 `data.address_id` → **中止本次提交**
  （不创建订单、不跳评测页）；用户再次提交才继续下单。
- 数据库异常不得退化成 409（会误导用户「地址已存在」）→ 返回 `500` + `50000`。

**响应**:
```json
{
  "code": 20000,
  "message": "操作成功",
  "data": {
    "id": "addr-002",
    "user_id": "user-001",
    "recipient_name": "李四",
    "phone": "13900000000",
    "province": "上海市",
    "city": "上海市",
    "district": "浦东新区",
    "detail": "xxx路456号",
    "postal_code": "200000",
    "is_default": false,
    "created_at": "2026-06-01T10:00:00Z",
    "updated_at": "2026-06-01T10:00:00Z"
  }
}
```

---

#### 8.10.3 更新地址

**接口**: `PUT /api/user/addresses/:id`

**请求 Body**: 同新增地址

**必填校验**: 同新增地址——五个必填字段（收件人 / 手机号 / 省份 / 城市 / 详细地址）任一缺失
或为纯空白 → `400` + `40002 参数不合法：<字段称呼>不能为空`，**既有地址不被修改**（全字段覆盖
语义下，直接放行空 body 会就地清空既有行）。

**响应**:
```json
{
  "code": 20000,
  "message": "操作成功"
}
```

---

#### 8.10.4 设为默认地址

**接口**: `PUT /api/user/addresses/:id/default`

**响应**:
```json
{
  "code": 20000,
  "message": "操作成功"
}
```

---

#### 8.10.5 删除地址

**接口**: `DELETE /api/user/addresses/:id`

**响应**:
```json
{
  "code": 20000,
  "message": "操作成功"
}
```

---

### 8.11 点数钱包

> **#1757 单位契约**：`promo_points` / `points_transactions.amount` 以**分**存储与传输（cents；1 乐币 = 1 元 = 100 分，即 1 整点 = 100 分；前端与支付页按乐币整点显示/提交，`÷100` 换算为乐币）。注册乐币 99 元 → 存为 `promo_points = 9900` 分；前端按 `promo_points ÷ 100` 显示 99 乐币（1 乐币 = 1 元）。支付抵扣（`gift_used` 提交单位为整数乐币/元，后端 `FromYuan` 转分）、推荐奖励、裂变返佣全链路分运算。乐币规则比例（`pay_ratio` / `referral_ratio`）为 0~1 小数，不受单位影响；`referral_reg_points` 为乐币数（元）。
>
> **#1945 乐币规则**：原「退款返点给自己」已取消（`refund_ratio` 字段废弃）。级别配置见 `gift_policies`（`pay_ratio` / `referral_ratio` / `referral_reg_points`）；全局参数 `GET/PUT /admin/point-settings`（`pay_ratio_max` / `point_batch_validity_months` / `point_expiry_reminder_days`）。
>
> **#1983 余额真源**：`promo_points` 数据源为 `SUM(point_batches.remaining_cents WHERE 未过期)`（FIFO 消费）；`users.promo_points` 快照列已删除（迁移 `20260918001`）。响应字段名与分单位**不变**。
>
> **#2180 使用单位**：乐币**最小使用单位为元（整数）**。`POST /api/rental/calculate` 的 `gift_points_max` 返回**元**（`math.Floor(cents / 100)`，向下取整）；支付页输入以元为单位（`clampPoints` 用 `parseInt` 取整），`gift_used`（prepay 请求）为元，后端 `FromYuan` 转分存储。余额展示字段（`promo_points` / `prepaid_points` / `gift_points_used` / `gift_points_refunded` 等）仍为分，前端 `/100` 或 `formatCents` 转元。

**接口**: `GET /api/user/points/balance`

**说明**: 查询当前用户点数余额（分），并下发会员费权益卡所需的配置数值（#3402）。

- `max_pay_ratio`（0~1）：当前会员等级的乐币抵扣比例，来自 `gift_policies.pay_ratio`（无等级策略时回落 level 0，默认 `0.3`）。
- `membership_gift_points`（数值，单位同乐币元）：会员注册赠点数，来自 `system_settings.membership_gift_points`（默认 `99`，解析失败回落默认值）。
- 前端会员费权益卡以这两个字段为**唯一数值源**，字段缺失/请求失败时不显示对应数值行（不得硬编码默认值）。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "promo_points": 9900,
    "max_pay_ratio": 0.3,
    "membership_gift_points": 99
  }
}
```

---

**接口**: `GET /api/user/points/transactions?page=1&page_size=20`

**说明**: 查询点数交易记录

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "type": "promo_earn",
        "amount": 100,                 // 分（= 1 乐币）
        "balance_after_prepaid": 100,  // 分
        "balance_after_promo": 100,    // 分
        "description": "签到获赠",
        "created_at": "2026-06-28T00:00:00Z"
      }
    ],
    "total": 1,
    "page": 1,
    "page_size": 20
  }
}
```

### 8.11.1 支付计算

> **乐币政策公共口径（#3578）**：仅 rent/renewal 可使用乐币；乐币只抵扣券后租金（`R_after_coupon`，比例取下单快照 `points_policy_snapshot`，1 乐币 = 1 元、整点使用），押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；押金不含乐币；正常返还只退押金，不涉及退乐币；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额退点；取消订单全额退还实际使用乐币为独立合法路径；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，前端必须分列现金退款/乐币退还/退款合计。

**接口**: `POST /api/pay/calculate`

**参数约束（#2110）**: 除 `membership` 外各类型 **`id` 必填且须为合法 UUID**（否则 40002，避免 Postgres uuid 转换 22P02）。

**说明**: 支付确认页数据（金额 + 钱包信息 + 明细）。**响应 `amount` 及明细金额均为分**（#1728 P3 / #1758 契约，前端 /100 显示；prepay 提交时再 /100 转元）。

**请求 Body**:
| 字段 | 类型 | 说明 |
|------|------|------|
| type | string | rent / repair / requote / damage / refund / deposit-refund / renewal / payment_shortfall |
| id | uuid | 订单/维修工单/定损/结算/补缴记录 ID |

**响应 data**:
| 字段 | 类型 | 说明 |
|------|------|------|
| type | string | 同请求 |
| title | string | 中文标题 |
| amount | int64(分) | 应付/应退金额（前端 /100 显示） |
| wallet | object | 赠点信息：`promo_points`（余额，分）、`max_gift_ratio`（订单快照比例，`ratio_num/ratio_den`）、`max_gift_amount`（本单可抵上限，分，整点 cap × 100 分）。**仅 `rent`/`renewal` 可使用乐币**：优先读取订单 `points_policy_snapshot` 的 `ratio_num`/`ratio_den`（旧快照仅 `pay_ratio` 时归一化为整数比；缺失/无效才按 `gift_policies → points_policies → 0.3` 只读回退，`pay_ratio=0` 为合法 0/1 禁止抵扣），`capPoints = services.CalcPointsCap(R_after_coupon_cents, ratio_num, ratio_den)`（等价 `floor(R_after_coupon_cents × ratio_num / (100 × ratio_den))`，1 乐币 = 1 元、整点），`max_gift_amount = capPoints × 100` 分；基数仅券后租金（`rent` 取订单 `pricing_breakdown.total_amount`，`renewal` 取续期券后金额），不含押金/物流/其他费用；非 `rent`/`renewal` 类型 `max_gift_amount = 0`、`max_gift_ratio = 0`（前端据此隐藏乐币入口）。 |
| details | object | 明细（各字段分契约；rent 含 pricing_breakdown；damage / payment_shortfall / refund 的分账户键见下方「`details` 分账户字段（#3709）」；refund 的 `cash_refundable` 读取落库 `settlements.cash_refundable` = 实际现金净退款） |

**`details` 分账户字段（#3709，金额分 / 乐币点分列）**:

| type | 关键字段 | 说明 |
|------|----------|------|
| `damage` | `rent_subtotal` / `deposit` / `shipping_fee` / `paid_total` / `damage_amount` / `deposit_deduction` / `pay_amount` / `refund_amount` / `points_used` / `points_cap` / `points_consumed` / `points_refund` / `points_refund_cents` / `net_cash` / `net_cash_direction` | `paid_total` = 支付期实收**现金**（不含乐币面值）；`pay_amount` = 现金应补缴（`cash_shortfall_cents`）、`refund_amount` = 现金应退（`cash_refundable_cents`），两者按 `net_cash` 互斥；`points_*` 为乐币点数、`points_refund_cents` 为乐币退还面值（分）；响应 `amount` = `pay_amount`（仅现金补缴，方向为退款/零时为 0）；`net_cash_direction` ∈ `refund\|shortfall\|none` |
| `payment_shortfall` | `shortfall_amount` / `rent` / `shipping_fee` / `overdue_fee` / `damage_amount` / `payable_total` / `paid_total` / `cash_paid_collected` / `points_consumed` / `points_refund` / `net_cash` | `rent` = 券后实际租金；`payable_total` = 券后租金+物流+逾期+未争议损坏；`paid_total` = `cash_paid_collected` = 支付期实收现金（不含乐币）；`shortfall_amount` = 现金补缴额；仅当 `net_cash < 0` 时返回补缴单数据（否则 40002「无需补缴」） |
| `refund` | `cash_refundable` / `prepaid_refunded` / `gift_refunded` / `points_refunded` / `points_refunded_cents` / `net_cash_direction`（可选 `gift_cap` / `pay_ratio`） | `cash_refundable` = 实际现金净退款（落库 `settlements.cash_refundable` = `max(0, net_cash)`）；`points_refunded`（点）/ `points_refunded_cents`（分）单列乐币退还；`net_cash_direction` 从落库 breakdown `cash_account` 读取（旧记录回退 `refund`）；不再把乐币退还与现金退款混为单一金额 |
| `refund`（取消订单回退） | `cash_paid` / `cash_refundable` / `prepaid_used` / `prepaid_refunded` / `points_used` / `points_refunded` / `points_refunded_cents` / `cancel_refund`；旧 `total_paid` / `total_refund` / `gift_used` / `gift_refunded` | 响应 `amount` = 现金执行额 `cash_paid`；`cash_refundable` 与乐币 `points_refunded` 分列；`total_paid` / `total_refund` 为旧混合语义，**deprecated**，仅兼容展示，不得用于方向判定/新页面金额合计 |

> **分账户方向规则（#3709）**：现金执行方向唯一由 `net_cash`（分）决定（>0 应退现金、<0 应补缴现金、=0 无资金动作），`net_cash_direction` 同口径；乐币点数/面值始终与现金分列，不得混加为单一「退款合计/净额」；旧 `total_refund` / `total_paid` / `cash_refundable`（毛额旧义）/ `payable_shortfall` 兼容字段标注 deprecated，新逻辑与前端新口径不读取。

### 8.11.2a 优惠码校验（预览，#2291）

**接口**: `POST /api/coupons/validate`（`userOptionalAuth`）

**说明**: 前端应用优惠码前调用；仅用于**预览**，最终扣款仍由 `POST /api/pay/prepay` 按服务端金额重算。前端**禁止**硬编码码值/折扣幅度。

**请求 Body**:
| 字段 | 类型 | 说明 |
|------|------|------|
| code | string | 优惠码（大小写不敏感） |
| amount_cents | int64 | 优惠前金额（分，≥0） |

**响应 data**:
| 字段 | 类型 | 说明 |
|------|------|------|
| code | string | 规范码（大写） |
| type | string | `waive` \| `percent` |
| value | number | percent 为**实付千分比**（10=1%，1000=原价）；waive 忽略 |
| description | string | 后台说明 |
| discount_cents | int64 | 优惠金额（分）= amount_cents − final |
| final_amount_cents | int64 | 折后应付（分） |

**错误**: 未知/停用 → `40002 优惠码无效`；percent `value` 不在 1..1000 → `40002 优惠码配置异常`。

### 8.11.2 创建预付支付

**接口**: `POST /api/pay/prepay`

**参数约束（#2110）**: `order_type ∈ {rent, repair, damage, payment_shortfall, loss}` 时 **`order_id` 必填**（空值 → 40002）；此前空 id 会走通用分支生成与订单脱钩的孤儿支付记录。`repair_service` 为 `repair` 的入口别名（服务端规范化）。

**说明**: 创建预付支付记录。仅 `rent`/`renewal` 支持乐币抵扣（整点/整元），抵扣后仅支付现金差额。

> **#1758 单位契约**：请求 `amount` / `gift_used` 为**元**（decimal，服务端 `FromYuan` 转分——前端把 calculate 响应的分值 /100 后提交）；响应为**分**契约（#1728 P3，前端 /100 显示）。**禁止分当元提交**（曾致 7d5cadd7 多扣 100 倍）。

> **#3521/#3578 乐币零现金支付与范围校验**：乐币抵扣后现金差额可为 0，`POST /api/pay/prepay` 接受 `amount=0` + `gift_used>0`（与 `coupon_code` 互斥）。**仅 `rent`/`renewal` 可带 `gift_used>0`**；`repair`/`repair_service`/`damage`/`payment_shortfall`/`loss`/`membership` 等非租金类型带 `gift_used>0` 一律返回 `40002`（`membership` 文案「会员费不支持乐币抵扣」，其余「该支付类型不支持乐币抵扣」）且不落支付记录。`gift_used` 必须为整数元/整点（100 分/点），非整元/非整点返回 `40002`「乐币必须为整点数（100 分/点）」且不落记录。服务端按订单应付总额（与 `/pay/calculate` 同一 loader）校验 `amount + gift_used == 应付额`，并校验乐币余额与**券后租金基数**的订单快照比例整点上限（`points_policy_snapshot` 的 `ratio_num`/`ratio_den`；旧快照仅 `pay_ratio` 时归一化，缺失/无效才只读回退统一 resolver；`capPoints = floor(R_after_coupon_cents × ratio_num / (100 × ratio_den))`，整点 `gift_used <= capPoints × 100` 分）；无法确定租金基数返回 `40002`「无法确定订单租金，暂不可使用乐币」，无有效比例返回 `40002`「乐币比例配置无效，暂不可使用乐币」。通过后同步记账 `order_payment_records.status=paid`、`method=points` 并扣减 FIFO 乐币批次（返回 `20000`，仅 `out_trade_no`，无 `prepay_id`/`code_url`）。乐币抵扣额持久化到独立列 `order_payment_records.gift_points_used`（分），是微信回调覆盖 `raw_response` 后的扣点权威列（旧记录回退读取 `raw_response.gift_used`）。校验失败返回 `40002`：乐币抵扣金额不合法 / 乐币必须为整点数（100 分/点） / 优惠码与乐币不可同时使用 / 会员费不支持乐币抵扣 / 该支付类型不支持乐币抵扣 / 用户信息不存在，请重新登录 / 乐币余额不足 / 无法确定订单租金，暂不可使用乐币 / 乐币抵扣超出本单上限 / 支付金额与订单金额不一致，请返回支付页刷新后重试。

> **#3400 `membership` 定价权威 = 服务端**：非两阶段 session 的 `membership` 会费由服务端读取 `system_settings.membership_fee`（**元**）→ 分计费，**客户端提交的 `amount` 被忽略**（仅用于页面展示/优惠码预览）；两阶段 session（`session_id`）沿用 `registration_sessions.amount`（分）。优惠码在此服务端金额上重算。

> **客户端能力与支付 provider（#3401）**：
> - 单一判定 `payProviderFor(isMiniProgram, openid)`：非小程序（H5/PC 浏览器）恒 **Native**（`code_url`），与 `open_id` 是否存在无关；小程序恒 **JSAPI**（`prepay_id`），缺 openid 显式 `40002`（不静默降级 Native）。rent 家族、renewal、membership 全部复用该判定。
> - `X-Client-Platform` 取值与优先级：显式声明优先于 UA——`weapp` / `miniprogram` / `mini-program` → 小程序；`h5` / `web` / `pc` / `browser` → 浏览器；缺头时回退 User-Agent 含 `miniProgram`。
> - 响应形态：小程序 → `prepay_id` + 签名参数（`app_id`/`time_stamp`/`nonce_str`/`package`/`sign_type`/`pay_sign`）；H5/PC 浏览器 → `code_url`（无 `prepay_id`，前端渲染二维码并轮询 `POST /api/pay/query`）。
> - `open_id` 请求字段仅对 JSAPI 有意义；浏览器请求不再调用 IAM 回填 openid。
> - 小程序缺 openid → `40002`（rent 家族「微信支付身份缺失，请退出后重新登录再试」/ renewal「续期支付缺少微信身份，请重新进入后重试」/ membership `membership payment requires open_id`），且不落支付记录。

> **合单支付（#3880，一键合并支付，`POST /api/pay/prepay` additive `order_ids`）**：`order_ids []string` 为 rent-only 合单支付（去重后 2–10 单），与 `order_id` 互斥；`coupon_code`/`gift_used`/`deposit_tier`/`guarantor_ids` 非空返回 40002。每个订单校验存在、归属当前用户、`status=reserved`、单笔信用闸门、应付 >0；金额逐单以服务端应付权威重算（客户端 `amount` 被忽略），**金额=待支付合计**（子单金额之和）。响应 `PrepayData` additive `combine:true` 与 `sub_orders:[{order_id,out_trade_no,amount}]`，`out_trade_no` 为 `combine_out_trade_no`；H5 返回 `code_url`（合单 Native），weapp 返回 `prepay_id`/签名参数（合单 JSAPI，缺 openid 40002）。合单为每个子单建一条 `order_payment_records`（共享 `combine_out_trade_no`，`method=combine_native|combine_jsapi`）；**逐单入口保留**（不带 `order_ids` 时单笔行为不变）。失败显式提示（返回 50000/40002，不静默落单）。
> **合单回调与查询**：`POST /api/wechatpay/notify` 合单回调解密含 `combine_out_trade_no`/`sub_orders[]`/`combine_payer_info.openid`，逐子单校验记录/金额/当前应付并记账，全部子单完成才返回 SUCCESS（重放幂等，过期金额拒绝）；`POST /api/pay/query` 对 `combine_out_trade_no` 只调合单查询 API（禁止对合单号调单笔查单），全部子单 SUCCESS 才 `paid=true`；调度器对合单只调合单查询/合单关单，超时关闭同组 pending 记录并取消 reserved 订单。

**请求 Body**:
| 字段 | 类型 | 说明 |
|------|------|------|
| order_id | uuid | 订单 ID |
| order_type | string | rent / repair / damage / renewal / membership |
| amount | decimal(元) | 现金支付金额（总额 − 乐币；有优惠码时传原金额，后端重算） |
| gift_used | decimal(元) | 乐币抵扣金额（默认 0；仅 rent/renewal；必须为整数元/整点；优惠码场景前端传 0） |
| open_id | string | 微信 openid（仅 JSAPI 支付，可选；后端可按 iam_sub 回填） |
| coupon_code | string | 优惠码（可选；后台配置的 `waive`/`percent`，前端先经 `/coupons/validate` 查询；测试码已生产停用） |

**请求示例**:
```json
{
  "order_id": "fb7f4596-4fea-458e-9ab9-cd39f4ccf8fd",
  "order_type": "rent",
  "amount": 558.00,
  "gift_used": 0,
  "coupon_code": "WELCOME10"
}
```

**优惠码行为**（#1719 通用化，服务端权威；#2291 前端改为 validate 预览）:
- `waive`：金额重算为 0 → 直接记账 `paid`（method=`waived`）并执行副作用（applySideEffects），不调微信
- `percent`：实付 = 原金额 × value / 1000（value 为**实付千分比**，10=1%，1000=原价，1..1000）→ 走正常微信 JSAPI/Native
- 测试码（OREZ/ENO）生产停用；前端不得硬编码码值，应用/展示以 `/coupons/validate` 返回为准
- **优惠快照（#1744）**：优惠码应用后回写订单 `orders.coupon_code` / `orders.coupon_discount`（分 = 优惠前金额 − 折后实付；waive 全额）——非 session 流程（有 order_id）才回写，幂等覆盖，无码订单保持 NULL/0
- 模拟支付已移除（#1719）：运行时一律真实微信支付

**响应**:
```json
{
  "code": 20000,
  "data": {
    "success": true,
    "data": { "out_trade_no": "rent65d2a8fb1785442641", "prepay_id": "wx..." }
  }
}
```

**响应（Native 扫码形态，#2185/#3400）**: 浏览器/H5/PC 无 `open_id` 时无 `prepay_id`，返回 `code_url`（前端据此渲染二维码并轮询 `POST /api/pay/query`）：

```json
{
  "code": 20000,
  "data": {
    "success": true,
    "data": { "out_trade_no": "membership65d2a8fb1785442641", "code_url": "weixin://wxpay/bizpayurl?pr=..." }
  }
}
```

---

**接口**: `GET /api/user/onboarding`

**说明**: 查询引导状态

**响应**:
```json
{
  "code": 20000,
  "data": {
    "name": "用户昵称",
    "onboarding_completed": false,
    "promo_points": 0
  }
}
```

---

**接口**: `PUT /api/user/onboarding`

**说明**: 提交引导（标记完成 + 可选更新昵称）

**请求 Body**:
| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| name | string | 否 | 用户昵称 |

**请求示例**:
```json
{ "name": "小明" }
```

**响应**:
```json
{ "code": 20000, "message": "实名认证已完成" }
```

---

**接口**: `POST /api/user/id-photo`

**说明**: 上传身份证照片（multipart/form-data）

**#3517/#3836（证件变更后重新人脸核身，取代 #3166 回流）**: `side=front|back` 写入后（以及 `DELETE /api/user/id-photo`、admin 版上传/删除、`PUT /api/users/me` 照片键实际变化、`PUT /api/admin/user-management/:id` 替换/清空与同值 no-op），主证件替换/删除在同一事务内置 `face_verified=false`、清空 `face_verify_method`/`face_verified_at`、作废 `kind IS DISTINCT FROM 'second_doc'` 的 pending 人脸批次、写 `identity_invalidated` 审计并发通知；**不再投递 `kind=identity` 批次**（#3836），双面齐派生 `uploaded`、任一面缺失派生 `none`，必须重新完成 `POST /api/user/face-capture` 人脸采集并审核通过后才恢复实名；旧人脸批次（含失效前 approved/rejected/pending）不参与新状态/审核。审核 approve `kind=identity` 一律 `409/40900` 拒绝（固定消息 `该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核`）。`40310` 的 `data.reasons` 仍为 `["no_id_photo" | "not_verified"]`，不新增第二证件相关 reason（第二证件门槛另案）。#3517：`PUT /admin/user-management/:id` 照片字段按归一化 key 比较，仅值实际变化写归一化 key 并同事务触发失效；同值仅照片字段返回 `20000` 成功 no-op。

**请求参数**: `file` (image/jpeg, image/png, image/webp, max 5MB), `side` (front|back|other)

**#3562（`side=other` 第二证件必须指定类型）**: 第二证件类型枚举 `student | teacher | work | other`（学生证/教职工证/工作证/其他），新入口无类型不可提交；介绍信仍维持 #3162 退役。
- `side=other` 必填 `second_doc_type`（trim 后必须为四值之一）；缺失/非法 → HTTP `400` + `code=40002` + `message="second_doc_type 必填且需为 student/teacher/work/other"`，且先于任何文件保存/DB 写入（零副作用）——旧客户端不传类型同样拒绝
- 合法上传：写入 `users.id_photo_other_type = second_doc_type`，同次重置 `id_photo_other_verified=false` 并幂等确保 `second_doc` pending 批次；替换第二证件同步更新类型并重新进入 `second_doc` 复审；成功文案「第二证件照已提交审核」
- `intro_letter_url` 仍接受并忽略（不校验、不落库、不返回 `40902 no_intro_letter`）；历史 `intro_letter_url` 只读值不被改动
- **保留**的前置：`side=other` 需先上传身份证正反面，否则 `40902` + `data.reasons=["no_id_photo"]`；**`face_verified` 豁免（#3827）**：`face_verified=true`（审核完成后删除导致正反面已清理）时豁免该前置；未认证用户仍受此限
- **#3161/#3517（`side=front|back`）**：替换已存在的照片 → 同一事务置 `face_verified=false`、清空 `face_verify_method`/`face_verified_at`、作废 `kind IS DISTINCT FROM 'second_doc'` 的 pending 人脸批次（reason=`证件已变更，请重新采集`，`second_doc` pending 保留）、写 `identity_invalidated` 审计并发系统消息；首次上传不算变更。`DELETE /api/user/id-photo?side=front|back` 删除已有照片触发相同失效（reason 后缀 `_deleted`），无旧值时无副作用；`side=other` 替换/删除在有旧值时发第二证件失效消息；派生（#3827）：`face_verified=true` → `verified` 优先、真实 `rejected` 保留 `rejected`+原因，其余才按 `front/back 任一缺失` 派生 `none`；`PUT /api/admin/user-management/:id` 同规则
- **#3561（删除守卫与撤回）**：存在 `in_lease`/`returning`/`expired` 订单时 `DELETE /api/user/id-photo`（`front|back|other`）与 admin 版均返回 `409` + `code=40900` + `message=「您有乐器未归还，不允许删除」`，零副作用；`PUT /api/users/me`、`PUT /api/admin/user-management/:id` 清空已有 `id_photo_front`/`id_photo_back` 同样 409/40900（替换不拦）。`DELETE /api/user/id-photo?side=front|back` 删除旧值非空时在同一事务内重置 `face_verified=false`/method/at 并拒绝 pending `registration`/`identity`（仅删单面也撤回申请），`side=other` 清列/重置 `id_photo_other_verified=false` 与拒绝 pending `second_doc` 同事务、失败 5xx 回滚（**保留 `id_photo_other_type`，#3823**）；`GET /api/users/me` 新增 `has_unreturned_rental` bool。

**响应**:
```json
{
  "code": 20000,
  "data": { "url": "/uploads/media/id_photos/uuid_123.jpg" }
}
```

---

**接口**: `POST /api/user/idcard-ocr`

**说明**: 对已上传的身份证照片进行 OCR 识别（#1782），自动提取姓名、身份证号、住址等信息。OCR 未配置或识别失败时返回 `available: false`，前端降级为手动填写。

**权限**: `userOptionalAuth`（顾客登录态）

**请求 Body**:
```json
{
  "storage_key": "uuid_123.jpg",
  "side": "FRONT"
}
```

| 字段 | 类型 | 必填 | 说明 |
|------|------|:---:|------|
| `storage_key` | string | ✅ | 身份证照片的 storage_key（`/uploads/media/` 下的文件名） |
| `side` | string | ✅ | `FRONT`（人像面）或 `BACK`（国徽面） |

**响应（识别成功）**:
```json
{
  "code": 20000,
  "data": {
    "available": true,
    "name": "张三",
    "sex": "男",
    "nation": "汉",
    "birth": "1990-01-01",
    "address": "北京市朝阳区",
    "id_num": "110101199001011234",
    "authority": "北京市公安局",
    "valid_date": "20200101-20300101",
    "warnings": ["身份证复印件"]
  }
}
```

**响应（未配置/识别失败）**:
```json
{
  "code": 20000,
  "data": { "available": false },
  "message": "证件识别服务未配置"
}
```

**告警字段说明**: `warnings` 数组包含腾讯云 IDCardOCR 返回的告警码映射：

| 告警码 | 含义 |
|--------|------|
| -9101 | 身份证边框不完整 |
| -9102 | 身份证复印件 |
| -9103 | 身份证翻拍 |
| -9105 | 身份证框内遮挡 |
| -9107 | 身份证反光 |
| -9108 | 身份证复印件 |

---

**接口**: `POST /api/user/face-verify/token`

**说明**: 获取腾讯云人脸核身 Token（需 real_name + id_card_no）。**#2109**：`FACE_VERIFY_PROVIDER=eid` 时返回 E证通 EidToken（前端以 `startEid` 跳官方「eID 数字身份」小程序核身）；`faceid` 时为慧眼 BizToken。**成功即落库** `users.real_name/id_card_no`（token 签发前置校验 18 位证号，非法 40002）

**请求 Body**:
```json
{
  "name": "张三",
  "id_card_no": "110101199001011234"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": { "biz_token": "tencent-faceid-token" }
}
```

**错误码**: 40012 — TENCENTCLOUD 未配置

---

**接口**: `POST /api/user/face-verify/result`

**说明**: 查询核身结果；**`passed=true` 落库** `users.face_verified=true + face_verified_at + face_verify_method=tencent`（eid/faceid 通用标记）；`passed=false` 不改动。E证通结果解析当前为宽松探测（`Text.ErrCode==0 && Text=='验证通过'`），真实联调后按响应收紧

**请求 Body**:
```json
{
  "biz_token": "tencent-faceid-token"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": { "passed": true, "similarity": 95.5 }
}
```

---

**接口**: `POST /api/auth/registration-sessions`

**说明**: 两阶段注册第一步：校验表单并预留 `status=init` 的 IAM 用户 + 本地用户缓存，返回 `session_id` 与会员费金额。重试时若同手机号/邮箱已有未完成的 init 用户，返回 `409 + code 40901` 与 `resume_session_id`，前端可直接继续原支付会话（不重复建号）。

**#2307 分流**: 40901 的 `data.action` 为 `pay`（未支付，pending）、`rebind`（已支付/needs_rebind）或 `restart`（failed 且无支付）；前端据此选择支付页、重新授权或重新提交。

**失败响应（#2307）**:
```json
{
  "code": 40901,
  "message": "检测到未完成的注册，可继续完成支付",
  "data": { "resume_session_id": "uuid", "amount": 9900, "session_status": "pending", "action": "pay" }
}
```

**第二证件类型（#3562）**: 请求体 `id_photo_other_type` 非空必须为 `student | teacher | work | other`，否则 `40002`；携带 `id_photos.other` 非空但类型为空同样 `40002`（无类型不可提交）；合法类型写入 `form_data.id_photo_other_type`。

**收货地址落库（#3313）**: 请求体里的 `address`（`province` / `city` / `district` / `detail` / `postal_code`）随表单存进 `registration_sessions.form_data`，并在**支付回调建户**（或 `rebind` 恢复）的同一事务内写入 `user_addresses`（`completeRegistrationFromSession`）。口径：

| 维度 | 规则 |
|------|------|
| 取值 | `recipient_name` = 表单 `name`（空则回退本地用户 `name`）；`phone` = 表单 `phone`（空则回退本地用户 `phone`）；其余字段来自 `address` 子对象原值 |
| 必填 | 与 `POST /api/user/addresses` 同一谓词（`addressRequiredFields`）：`province` / `city` / `detail` 缺失即**不建行**、不报错（`district` 可空；选填项） |
| 去重 | `user_id + recipient_name + phone + detail`（与 `CreateAddress` 的 40900 判定一致），命中即跳过；回调重放不产生重复行 |
| 默认 | `is_default = true` 当且仅当该用户当前没有任何地址；已有地址时新行非默认，且不改写既有行 |
| 失败 | 地址写库失败**不得**阻断已支付建户：`SAVEPOINT` 隔离后回滚，会话仍置 `completed`；失败写入审计 `audit_logs.action = registration_address_persist_failed`（禁止静默吞错） |

> H5 旧注册页仍走 `POST /api/auth/register` 成功后的独立 `POST /api/user/addresses`（保存失败会弹窗提示，不再静默）；两条路径的差异登记在 `docs/cases/h5-weapp-differences.md`。

---

**接口**: `POST /api/auth/registration-sessions/:id/id-photo`

**说明**: 注册阶段上传身份证照片（会话级匿名端点，无需认证）

**请求参数**: `file` (image), `side` (front|back|other)

**#3562（第二证件类型必选，取代 #3162 类型退役口径）**:
- `POST /api/auth/registration-sessions`：请求体 `id_photo_other_type` 非空时必须为 `student/teacher/work/other`，否则 `40002`（`second_doc_type 必填且需为 student/teacher/work/other`）；若携带 `id_photos.other` 非空而 `id_photo_other_type` 为空 → `40002`（无类型不可提交）；合法时写入 `registerForm.IdPhotoOtherType`（`form_data`）
- `POST /api/auth/registration-sessions/:id/id-photo`：`side=other` 必填 `second_doc_type`（缺失/非法 → `40002`，先于文件保存，零副作用）；合法时写入 `form_data.id_photos.other` 与 `form_data.id_photo_other_type`。`side=intro` 仍接受（旧客户端不报错）但不写 `form_data.intro_letter_url`
- 注册完成（预留用户与 legacy 两条路径）：`form.IDPhotos["other"]` 非空且 `form.IdPhotoOtherType` 合法时，在转移照片的同一 `photoUpdates` 中写 `users.id_photo_other_type`；`intro_letter_url` 仍不写。存量已支付历史会话若第二证件照存在但类型缺失/非法 → 照片照常转移、类型保持 NULL（只读兼容，不阻塞建户）；照片键（front/back/other）仍照常转移，`second_doc` 批次仍幂等创建。

**响应**:
```json
{
  "code": 20000,
  "data": { "side": "front", "url": "/uploads/media/id_photos/uuid_123.jpg" }
}
```

---

**接口**: `GET /api/auth/registration-sessions/:id/status`

**说明**: 支付后轮询注册会话状态。`data.status` ∈ `pending|paid|completed|failed|needs_rebind`；`needs_rebind` 表示支付已成功但微信绑定失败（exchange_token 过期），需要重新授权；`data.error` 返回错误摘要。

**接口**: `POST /api/auth/registration-sessions/:id/rebind`

**说明**: 支付成功但 WxBind 失败后的恢复端点（匿名，会话级）。只接受 `wx_code`；后端调用 `wx-accounts` 解析 openid，与 `registration_sessions.openid` 比对通过后才绑定并完成注册；不重复建号/扣款。已 `completed` 的会话幂等返回 200。

**请求 Body**:
```json
{ "wx_code": "wx.login 返回的 code" }
```

**失败**: `400` wx_code 缺失/过期、session openid 缺失；`403` 解析出的 openid 与 session.openid 不一致（不绑定）。

**响应**:
```json
{ "code": 20000, "data": { "status": "completed", "user_id": "iam-user-uuid" } }
```

> #2308：`order_payment_records` 新增 `side_effect_status`（none/pending/succeeded/failed/needs_rebind）、`side_effect_error`、`side_effect_attempts`；支付成功后 side effect 失败不得回滚 `paid`。

---

### 8.11a.1 实名核身自拍采集与审核（#1787）

> 五态状态机：`none` / `uploaded` / `pending_review` / `verified` / `rejected`（判定优先级见 docs/cases/id-photos.md §核身状态派生与消费）。

**接口**: `POST /api/user/face-capture`

**说明**: 顾客提交自拍核身素材（图片 + 可选视频），提交后状态 `uploaded → pending_review`（自动比对通道）/ `uploaded`（未配置腾讯云，等待人工审核）

**权限**: 顾客登录态

**请求 Body**（multipart/form-data）:
| 字段 | 类型 | 必填 | 说明 |
|------|------|:---:|------|
| `image` | file | 视模式 | 自拍照片（image/jpeg/png/webp）；创建模式必填 |
| `video` | file | ❌ | 自拍视频（可选，辅助人工审核） |
| `batch_id` | string | ❌ | **追加模式**（#1792 / #3491）：带 batch_id 时将素材注册到已有批次（不创建新批次）。用于 weapp 分离上传与返回后恢复（Taro.uploadFile 一次仅一个文件：先传 image 拿 batch_id，再带 batch_id 传 video；恢复时仅带 `batch_id` + `video` 对既有 pending 批次续传/重试视频）。追加要求批次存在、属于当前用户且 `status=pending`，否则 `40400 人脸采集批次不存在或已处理`；追加模式下 image/video 至少一个 |

**创建模式**（无 `batch_id`）：`image` 必选 + `video` 可选 → 建 FaceCaptureBatch(pending)（作废同一用户的旧**人脸**批次 `kind != 'second_doc'`；`second_doc` 第二证件复审批次保留并独立审结，#3328）→ 返回 batch_id

**追加模式**（有 `batch_id`，含 `video`）：不新建批次，将 `image`/`video` 至少一个注册到既有 pending 批次；重复追加同一 `video` 重试不产生重复 `media_assets` 行（`storage_key` 唯一键 upsert）。

**响应**:
```json
{
  "code": 20000,
  "data": { "batch_id": "uuid", "status": "pending", "video_saved": true }
}
```

**说明（#2105/#3491）**: `video_saved` = 视频是否成功保存（仅当请求携带 `video` 时有意义；格式不支持或保存失败 → `false`，**接口仍 200**、批次照常创建但仅含照片）。前端不得在 `video_saved=false` 时静默成功：H5/weapp 均须展示持久提示「视频保存失败，仅照片已提交」并提供「重试视频」（带 `batch_id` 追加）或「仅提交照片」；失败不再静默。

**存储**: `media_assets`（source_type=`face_capture`，source_id=batch_id，`uploads/media/face_captures/{userID}/{batchID}/`）——生物特征合规数据，**未审核期间保留且 GC 豁免**（禁止按 180 天回收，见 docs/topics/media/media_directory.md）；**审核完成后立即删除（零宽限期，#3827）**，由 `identity_media_purge_tasks` 主动清理，存量历史不回溯。

---

**接口**: `GET /api/user/face-capture/status`

**说明**: 查询当前顾客核身状态（五态） + 最近批次信息

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id_verify_status": "pending_review",
    "face_verify_method": "manual",
    "latest_batch": {
      "id": "uuid",
      "status": "pending",
      "reject_reason": null,
      "submitted_at": "2026-08-28T10:00:00Z",
      "has_image": true,
      "has_video": false
    }
  }
}
```

**字段说明**:
- `id_verify_status`: none/uploaded/pending_review/verified/rejected（派生函数输出，见 #1789 T1）。**只由「人脸/自拍批次」派生**：`kind = second_doc` 的第二证件复审批次不参与五态（#3314），`kind=identity` 不参与（#3836），第二证件状态另由 `users.id_photo_other_verified` 承载；存在最近 `identity_invalidated` 审计时仅接受 `submitted_at` 晚于该失效时间的新采集批次（#3836）
- `face_verify_method`: tencent/manual/null
- `latest_batch`: 仅当存在**有效人脸/自拍批次**时返回（排除 `kind=second_doc` 与 `kind=identity`，且忽略最近 `identity_invalidated` 之前的旧批次，#3314/#3836）；只有第二证件复审批次、历史 identity 或失效前旧批次时该字段缺省
- `latest_batch.status`：批次状态枚举（创建/追加后固定为 `pending`，人工/自动审核后为 `approved`/`rejected` 等审核结果值；**不是**用户五态 `pending_review`）。前端恢复判定与陈旧 marker 清理均以 `latest_batch.status === 'pending'` 为准
- `latest_batch.has_image` / `latest_batch.has_video`（#3491，boolean）：批次素材完整度，唯一来源 = `media_assets` 中 `source_type=face_capture` 且 `source_id=batch_id` 的 `file_type` 是否包含 `image` / `video`。旧客户端忽略新增字段向后兼容。**查询失败不得猜为 false**：素材查询出错时状态接口显式返回 `50000 查询人脸采集素材状态失败`（HTTP 500）；前端收到非 20000/字段缺失/非布尔时显示「上传状态查询失败，请重试」+ 重试入口。`latest_batch` 字段缺省视为无批次（正常）。

---

**接口**: `GET /api/admin/face-review/queue`

**说明**: 实名核身人工审核队列（待审核批次 + 按批次 `kind` 分组的证件照 + 自拍素材 URL）

**证件照分组（#3548）**：审核队列的 `id_photos` 按批次 `kind` 返回——`registration` / `identity` 仅返回身份证正面/反面（`id_photo_front` / `id_photo_back`），`second_doc` 仅返回第二证件照（`id_photo_other`），不再把三张混入同一数组。

**空素材待审过滤（#3560）**：队列只返回仍有有效证件照素材的 `pending` 批次——`second_doc` 需 `id_photo_other` 非空；`registration`（含空/未知 kind）需 `id_photo_front` 或 `id_photo_back` 非空（NULL/空串/仅空白均视为无素材）；无有效素材或用户不存在的 `pending` 不返回且不计入 `total`。删除/清空对应证件照后，该 pending 审核申请撤回（置 `rejected`）；服务启动时通过 `WithdrawEmptyPendingReviewBatches` 幂等清理存量异常空行；既有响应字段与分组口径保持不变。

**第一证件前置状态与身份证正面对比（#3825）**：每个队列条目新增 `first_doc_approved`（bool，始终序列化，`false` 不省略）——按 `deriveIdVerifyStatus(db, user) == verified`（身份证正反面齐全且 `face_verified=true`）派生，`none`/`uploaded`/`pending_review`/`rejected` 均为 `false`；`kind=second_doc` 且 `id_photo_front` 非空时另返回 `id_front_photo`（string，经 `resolveSelfieURL` 解析的**仅身份证正面** URL，不返回反面/其他资料），供 PC 审核弹窗与身份证正面比对；`id_photos` 既有分组语义不变。**正面保留生命周期（2027-01-03 口径，取代 #3825 D17 清理部分）**：审核完成后身份证正反面/第二证件照均保留（列/文件/登记，见 `identity_media_archives` 仅记录失效/注销后 3 年归档，不参与有效展示），`second_doc` approve/reject 不再清理 `id_photo_other` 或 `id_photo_front`，正常路径始终返回真实 `id_front_photo`；**存量（D18）**：已被旧 #3827 清理正面的 `id_photo_front` 为空时省略该字段，不迁移、不自动驳回、不隐藏、不阻塞审核（服务端仍可审核，PC 显示「未返回身份证正面照片」占位）。存量 pending `second_doc` 在第一证件未通过时不迁移、不自动驳回、不隐藏（仍出现在队列，`first_doc_approved=false`），第一证件通过后自动变为 `true` 并恢复可审核。

**最近核身/注册核身批次素材（#3518）**：仅 `kind=second_doc` 队列条目返回 `latest_face_capture` 字段（其它 kind 保持既有载荷，不返回该字段）：取该用户最近一条 `kind` 非 `second_doc` 且非 `identity` 的批次（含历史空 `kind`/`registration`，按 `submitted_at DESC`），含 `batch_id` / `kind` / `submitted_at` / `selfie_urls`（照片与视频素材 URL，经 `resolveSelfieURL` 归一化，照片/视频混排）；无可用批次时字段缺省。样例：`"latest_face_capture": {"batch_id": "uuid-registration", "kind": "registration", "submitted_at": "2026-08-28T10:00:00Z", "selfie_urls": ["/uploads/media/face_captures/u/b/selfie.jpg", "/uploads/media/face_captures/u/b/selfie.mp4"]}`。

**历史 identity 过滤（#3836）**：队列查询与 `total` 均过滤 `kind=identity`（历史证件复审批次不再展示/计数）；服务启动时 `WithdrawLegacyIdentityReviewBatches` 幂等将存量 pending `kind=identity` 置 `rejected`（固定 reason `证件复审已改为重新人脸核身，请重新完成人脸识别`）。

**最近核身/注册核身批次素材（#3518/#3836）**：仅 `kind=second_doc` 队列条目返回 `latest_face_capture` 字段（其它 kind 保持既有载荷，不返回该字段）：取该用户最近一条有效人脸批次（`kind` 非 `second_doc` 且非 `identity`，且 `submitted_at` 晚于最近 `identity_invalidated`，含历史空 `kind`/`registration`，按 `submitted_at DESC`），含 `batch_id` / `kind` / `submitted_at` / `selfie_urls`（照片与视频素材 URL，经 `resolveSelfieURL` 归一化，照片/视频混排）；无可用批次时字段缺省。样例：`"latest_face_capture": {"batch_id": "uuid-registration", "kind": "registration", "submitted_at": "2026-08-28T10:00:00Z", "selfie_urls": ["/uploads/media/face_captures/u/b/selfie.jpg", "/uploads/media/face_captures/u/b/selfie.mp4"]}`。

**权限**: 平台员工/系统管理员（`SysPermUserUpdate`），**非 org 隔离**（全用户可见）；商户数据仍 tenant 隔离

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "batch_id": "uuid-registration",
        "user_id": "uuid",
        "user_name": "张三",
        "kind": "registration",
        "id_photos": ["/uploads/media/id_photos/front.jpg", "/uploads/media/id_photos/back.jpg"],
        "selfie_urls": ["/uploads/media/face_captures/{userID}/{batchID}/selfie.jpg"],
        "submitted_at": "2026-08-28T10:00:00Z"
      },
      {
        "batch_id": "uuid-second-doc",
        "user_id": "uuid",
        "user_name": "张三",
        "kind": "second_doc",
        "id_photos": ["/uploads/media/id_photos/other.jpg"],
        "selfie_urls": [],
        "submitted_at": "2026-08-28T10:05:00Z",
        "first_doc_approved": true,
        "id_front_photo": "/uploads/media/id_photos/front.jpg"
      }
    ],
    "total": 2
  }
}
```

**⚠️ 字段边界**: 仅返回审核所需证件照/自拍（平台员工可见）；**禁止返回**身份证号明文（real_name 可按需展示，id_card_no 必须脱敏或省略）。

**字段口径（#3519）**: `id_info_collected=true` 当且仅当该用户 5 项实名信息（`real_name` / `id_card_no` / `id_card_expire` / `id_card_authority` / `id_card_address`）TrimSpace 后均非空；仅姓名+证号（自动核身 token 预写）或任一缺项按未采录处理（`id_info_collected=false`，不返回摘要字段）。

---

**接口**: `GET /api/admin/face-review/history`（#2242）

**说明**: 实名审核历史（approved/rejected 批次 + 审批时实名快照），支持按**实名姓名**搜索。

**权限**: 平台员工/系统管理员（`SysPermUserUpdate`），非 org 隔离（platformDB 豁免零租户）

**参数**: `page`（默认 1）/ `page_size`（默认 20）/ `real_name`（模糊匹配 **审批快照姓名 ∪ `users.real_name`**）/ `user_id` / `action`（`approve`|`reject`）

> 展示口径（#2242 审计修复）：`real_name` **以审批快照为准**（改名不影响历史）；仅旧审批无快照时回退 users 当前值。搜索同时覆盖快照姓名与当前实名。

> 快照缺字段回退（#3519）：`id_card_no_masked` / `id_card_expire` / `id_card_authority` / `id_card_address` 快照为空时回退 `users` 当前值（证件号仍仅后四位掩码 `****1234`）；快照已有值永远优先（不被当前值覆盖）；仅展示不回写 `audit_logs`。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [{
      "batch_id": "uuid", "user_id": "uuid", "user_name": "张三", "real_name": "张三",
      "kind": "registration|second_doc", "result": "approve|reject",
      "reject_reason": "…", "reviewed_by": "审核员名", "reviewed_at": "2026-10-22T10:00:00Z",
      "submitted_at": "…", "id_card_no_masked": "****1234",
      "id_card_expire": "2030-01-01", "id_card_authority": "…", "id_card_address": "…",
      "second_doc_type": "student"
    }],
    "total": 1, "page": 1, "page_size": 20
  }
}
```

**留存口径（#2242）**: `POST /api/admin/face-review/:batchId` 的 `audit_logs.details` 增补审批快照
（`batch_id/kind/real_name/id_card_no_masked/id_card_expire/id_card_authority/id_card_address/reject_reason`；**#3562**：`kind=second_doc` 的 approve/reject 快照在用户当前 `id_photo_other_type` 非空时写入 `second_doc_type`（取用户提交值，审核请求字段忽略），历史空类型省略该键；`GET /api/admin/face-review/history` 返回快照 `second_doc_type`；#3547：reject 快照新增可选 `reject_note` = trimmed 原始审核备注，空则省略该键——标准 4 类备注不展示给顾客但须留审计快照）；
证件号**仅后四位掩码**（`****1234`），历史响应与快照均**不含明文**。
**第二证件快照素材引用（#3518/#3562/#3827）**：历史 `kind=second_doc` 快照可能写出 `second_doc_photo`（当时第二证件照规范化存储键）、`latest_face_capture_batch_id` 与 `latest_face_capture_media_keys`（最近核身批次素材存储键数组；仅 storage key，不存临时签名 URL），**历史快照保持只读兼容**；**#3827 2027-01-03 口径起新快照不再写原始 `second_doc_photo` / `latest_face_capture_media_keys`**，改为写 `media_purge` 摘要（`{policy:"delete_face_capture_after_review", grace_days:0, media:[{source_type,file_type,size_bytes,sha256,key_ref}]}`，`media` 仅列本次审核实际被删除的 `face_capture` 素材；`key_ref` 为存储键 SHA-256 前 16 位，不含原始 key/URL）与 `media_archive` 摘要（`{policy:"archive_after_invalidation", retention_years:3, media:[{side,source_type,file_type,size_bytes,sha256,key_ref,expires_at}]}`，仅列本次审核拒绝进入 3 年受限归档 `identity_media_archives` 的证件照，不含原始 key/URL），并在用户类型非空时写入 `second_doc_type`（空类型省略键）；`kind=second_doc` 时最近核身批次素材另放独立只读上下文 `latest_face_capture_media: {media:[摘要]}`（无 `retained` 语义、同样无原始 key）；不改变 `face_verified` 与 `id_verify_status` 五态。

**审核完成后媒体处理（#3827 旧口径已被 2027-01-03 Owner 口径取代；现行）**：`POST /api/admin/face-review/:batchId` 的 approve/reject 响应 shape 不变（`code=20000`、`data.status` 为原批次状态）。同一 DB 事务/清理任务仅删除本次审核对应的 `face_capture` 原始素材（`media_assets.source_type='face_capture'` 与 `face_captures/{userID}/...`，写入 `identity_media_purge_tasks`，`idempotency_key='batch:'+batchId`，事务提交后物理删除，零宽限期），**不得清空或删除 `users.id_photo_front`/`id_photo_back`/`id_photo_other` 及其 `source_type='id_photo'` 存储对象**。身份证正反面与第二证件照审核通过后保留；证件照在账户注销或实名失效（用户/管理员删除或替换、审核拒绝、身份信息变更等）时进入受限归档，保留至失效/注销后 3 年，期满删除或匿名化；归档仅审计/争议/合规访问，不参与用户当前有效材料展示与订单资格。审核拒绝时当前证件照按驳回态失效（UI 不展示为有效证件），原照按 3 年归档；不得因旧口径产生新的 `face_verified=true` 但证件照被清理的缺口。`identity_media_purge_tasks` 失败保留 `pending`+`attempts++`+`last_error` 并打 `ERROR:IDENTITY_MEDIA_PURGE_FAILED`，5 分钟重试，`attempts>=10` 转 `failed` 并写 `audit_logs action=identity_media_purge_failed` + `ERROR:IDENTITY_MEDIA_PURGE_EXHAUSTED`；不静默吞错、不回滚审核结果。保留审核结论、驳回原因/码、实名 5 项、`id_photo_other_verified`/`id_photo_other_type` 与 `media_purge` 摘要元数据（摘要仅列被删除的 `face_capture` 素材，不含原始 key/URL）；存量历史已按旧 #3827 清空的证件照不回溯恢复。

**#3823 编辑资料交互**：按状态隐藏旧缩略图并显示失效提示，重提由新上传更新类型/照片；删除/驳回后保留用户所选 `id_photo_other_type`（2027-01-03 留存口径：审核通过保留证件照；审核拒绝/删除时当前第二证件照失效并按 3 年归档留存，不即时物理删除；本次自拍/视频审核完成后即刻删除，仅保留类型与驳回原因/状态及 `media_purge` 摘要）。

---

**接口**: `POST /api/admin/face-review/:batchId`

**说明**: 人工审核决定：通过或驳回

**权限**: 平台员工/系统管理员（`SysPermUserUpdate`）

**请求 Body**:
```json
{
  "action": "approve",
  "name_matches_id_card": true,
  "reason": "与证件一致"
}
```
| 字段 | 类型 | 必填 | 说明 |
|------|------|:---:|------|
| `action` | string | ✅ | `approve` / `reject` |
| `reason` | string | ❌ | 驳回原因（仅 `reject_code=other` 时必填；标准 4 类选填，空串接受） |
| `name_matches_id_card` | bool | ✅（approve，注册核身批次） | 员工已核对「证件照上的姓名 == 待确认姓名」；缺失或 `false` → `40002`（`name_matches_id_card must be true (reviewer must confirm real_name matches the ID card)`）。`kind=second_doc` 复审批次不要求（该批次无姓名录入对象） |
| `reject_code` | string | ✅（reject） | 结构化驳回类型：`name_mismatch` / `id_photo_unclear` / `selfie_mismatch` / `id_expired` / `other`；缺失或非法 → `40002`（`reject_code is required for reject and must be one of name_mismatch/id_photo_unclear/selfie_mismatch/id_expired/other`）。`#3604/#3828`：wire 五值枚举不变；`kind=second_doc` 批次按用户 `users.id_photo_other_type` 生成顾客可见文案（`student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他证件`，如 `id_photo_unclear` → `工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片`），历史空/未知类型回退「第二证件」（如 `id_photo_unclear` → `第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片`）且不输出内部英文码；全部映射不含「身份证」「人脸」「实名认证」，`registration` / `identity` / 历史空 kind 保持既有身份证/人脸口径（如 `id_photo_unclear` → `身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片`） |

**姓名一致性确认（#3298，强制）**:

- **已采录 / 未采录两条分支都必须确认**：`approve` 请求必须带 `name_matches_id_card: true`，缺失与显式 `false` 同为 `40002`。
- **校验顺序（锁定，`#3547` 起）**：`reject_code`（reject）→ `other` 的 `reason`（reject）→ 批次存在性（404）→（`second_doc` 只复核证件照与只读展示用户类型；#3562：不要求请求体 `second_doc_type`，介绍信门禁仍退役）→ 未采录 5 项实名 → `name_matches_id_card`。标准 4 类（`name_mismatch`/`id_photo_unclear`/`selfie_mismatch`/`id_expired`）`reason` 选填（空串/空白接受）；仅 `reject_code=other` 时 `reason` trim 后必须非空（缺失/空白 → `40002` `reason is required for reject`）。前序错误文案不变（前端/既有集成依赖）。
- **姓名不一致只能驳回**：员工选择 `reject_code=name_mismatch`，不得以 approve 放行；服务端无「同名覆盖」豁免。
- **审计证据**：注册核身 approve 在 `audit_logs.details` 写入 `name_checked=true` / `name_checked_at=<RFC3339>` / `name_consistency="matched"`；审计写失败 → `50000`（fail-closed，审批不生效）。

**第二证件第一证件前置门禁（#3825）**:
- `kind=second_doc` 的 `approve` 与 `reject` 在执行前校验第一证件是否审核通过（唯一判定 `deriveIdVerifyStatus(db, user) == verified`，即正反面齐全且 `face_verified=true`）；第一证件未提交/已上传/待审/驳回（非 `verified`）时返回 HTTP `409` + `{"code":40902,"message":"请先完成身份证照审核后再审核第二证件","data":{"reasons":["first_doc_not_approved"]}}`，批次保持 `pending`、用户字段不变、不写 `audit_logs`、不产生通知（零副作用）。
- 仅 `kind=second_doc` 受限；`registration` / `identity` / 缺省 kind 行为不变。第一证件通过后既有审核语义（#3562/#3604/#3545）不变；存量 pending `second_doc` 不自动驳回、不迁移，第一证件通过后自动可审。
- **保留生命周期（2027-01-03 口径，取代 #3825 D17 清理部分）**：第一证件通过后保留 `id_photo_front/back`，第二证件审核通过保留 `id_photo_other`、拒绝时仅失效并进入 `identity_media_archives` 3 年归档（列/文件/登记保留于受限归档，不即时物理删除）；删除/替换 `side=other` 仅归档第二证件照，不再清理 `id_photo_front`；账户注销或实名失效（删除/替换、审核拒绝、身份信息变更）触发 3 年归档，到期由清理任务删除/匿名化并写 `identity_media_archive_purged` 审计，耗尽转 `failed` 并写 `identity_media_archive_purge_failed`。
- **存量占位（#3825 D18）**：已被 #3827 清理正面的存量 pending `second_doc`（`id_photo_front` 为空）不阻塞审核；队列省略 `id_front_photo`，PC 显示「未返回身份证正面照片」占位；正常路径必须返回真实 `id_front_photo`。

**逻辑**:
- **完整实名口径（#3519）**: approve 的「已采录」= 库内 5 项实名信息完整（与 queue `id_info_collected` 同谓词）；未采录（含仅姓名+证号半采录）必须携带 5 项并落库，审批快照写入完整 5 项；已完整用户保持只读摘要且不覆盖已存字段（#1822）。
- **approve 服务端兜底（#3836）**：非 `second_doc` 批次 approve 在写事务前校验——`kind=identity` 一律 `409` + `code=40900` + 固定消息 `该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核`；存在最近 `identity_invalidated` 时，批次 `submitted_at` 必须晚于该失效时间（否则 `409/40900` + `证件已变更，该批次人脸素材已失效，请重新采集人脸后审核`），且该批次必须存在至少一条 `media_assets`（`source_type=face_capture`、`source_id=batch_id`；否则 `409/40900` + `未找到本次证件变更后新采集的人脸素材，禁止通过实名审核`）。拒绝时不改 `face_verified`、批次保持 `pending`；无失效历史的存量 `registration` 批次维持既有 approve 行为。
- approve → `users.face_verified=true` + `face_verify_method=manual` + 批次 approved
- reject → 批次 rejected + 结构化顾客可见文案（顾客可重新采集新批次）；`#3547`：标准 4 类文案恒为 `<类型标签>：<顾客指引>`（**不追加** `（审核备注：<reason>）`，员工可选备注仅写入审计快照 `audit_logs.details.reject_note`），仅 `reject_code=other` 追加 `（审核备注：<reason>）`；`#3604/#3828`：文案按 `batch.kind` 分流——`kind=second_doc` 使用用户所选证件类型语义（`secondDocTypeLabel`：`student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他证件`，历史空/未知类型回退「第二证件」且不输出内部英文码；如 `work` + `id_photo_unclear` → `工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片`；`other` 保持「其他（见审核备注）」），`face_capture_batches.reject_reason`、审计快照 `reject_reason`、审核历史 `reject_reason` 与通知正文同源复用 `rejectText`，`registration`/`identity` 逐字保持原身份证/人脸口径
- **审核结果通知（#3545/#3828）**: 事务提交后按 `batch.kind` 发系统通知（`ntype=id_verify`、`ref_id=user_id`、`ref_type=user`；不新增通知类型、不改前端 `typeConfig`、无需数据迁移）；`kind=second_doc` 按用户所选证件类型 `users.id_photo_other_type` 生成具体类型名（`secondDocTypeLabel`：`student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他证件`；历史空/未知类型回退「第二证件」且不输出内部英文码），approve 标题「您的<类型>认证已通过」/正文「您的<类型>已审核通过」（如 `student` → 标题「您的学生证认证已通过」/正文「您的学生证已审核通过」），reject 标题「您的<类型>审核未通过，请重新提交」/正文「您的<类型>审核未通过，请重新提交。原因：<rejectText>」（如 `teacher` → 标题「您的教职工证审核未通过，请重新提交」），不得出现「人脸核身」「实名认证已通过/未通过」表述；其余 `kind` 保持既有人脸核身通知文案不变；`second_doc` 审核只更新 `id_photo_other_verified`，不改变 `face_verified` 与 `id_verify_status` 五态派生
- **留痕双写**: `face_capture_batches.reviewed_by/at` + `audit_logs`（action=`face_review_approve`/`face_review_reject`，目标 user_id，操作人=平台员工本地 users 缓存）

**响应**:
```json
{ "code": 20000, "data": { "status": "approved" } }
```

越序审核 `second_doc`（第一证件非 `verified`）响应（#3825）：
```json
{ "code": 40902, "message": "请先完成身份证照审核后再审核第二证件", "data": { "reasons": ["first_doc_not_approved"] } }
```

**历史字段（#3298，可追溯）**:

`GET /api/admin/face-review/history` 的每行新增（旧审批记录无留痕 → `name_checked=false`、`reject_code` 空，UI 显示「未记录」，**不得**推断为已确认）：

| 字段 | 类型 | 说明 |
|------|------|------|
| `name_checked` | bool | 审核时员工是否已确认姓名与身份证一致 |
| `name_checked_at` | string | 确认时间（RFC3339） |
| `name_consistency` | string | 一致性结论（`matched`） |
| `reject_code` | string | 结构化驳回类型（仅 reject） |

支持按 `reject_code` 过滤（`?reject_code=name_mismatch`）；过滤粒度为**被驳回的批次**（同一用户驳回后重新提交会产生多个批次，其他批次不得被该过滤命中）；非法过滤值 → `40002`（不静默返回空列表）。
驳回文案由服务端生成并写入 `face_capture_batches.reject_reason`：`<类型标签>：<顾客指引>`；仅 `reject_code=other` 时追加 `（审核备注：<reason>）`（`#3547`：标准 4 类不展示「审核备注」后缀，员工可选备注仅写审计快照 `audit_logs.details.reject_note`，空则省略）。`#3604/#3828`：历史行的 `reject_code` 标签与 `reject_reason` 按批次 `kind` 展示——`kind=second_doc` 使用用户所选证件类型名（`student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他证件`，历史空/未知类型回退「第二证件」；如 `work` + `id_photo_unclear` → `工作证照片不清晰或不完整`），`registration`/`identity` 保持原身份证口径；wire 五值枚举与 `?reject_code=` 过滤不变。通知正文原因沿用同一 `rejectText`（`kind=second_doc` 标题/前缀见「审核结果通知（#3545/#3828）」）。

**订单接口买家核身状态（#1791 T3）**:
- `GET /api/orders/:id` → `data.user_id_verify_status`（五态聚合状态）
- `GET /api/merchant/orders`（员工订单列表）→ 每项 `user_id_verify_status`、`order_no`（#3758：列表项追加只读业务订单号，空串=历史无业务号；前端仅在无业务号时回退 UUID，不改变列表过滤/分页/可见范围）
- **字段边界（R2 H2）**：仅返回聚合状态（角标/校验数据源）；**禁止返回** real_name/id_card_no/证件照/自拍素材（用户对商户不可见原则）
- **N+1 优化（R2 H6）**：列表接口批量 IN 预查买家状态，禁止逐行查批次表

**发货强制校验（#1791 T3 R1）**:
- `PUT /api/warehouse/orders/:id/shipping`：买家 `id_verify_status != verified` → `40002`（message=`user id verification required`，前端 L1 映射「用户未完成实名核身，请联系平台运营完成审核」，#1675 机器码约定）
- **无豁免，全量强制**（校验权威在后端，前端置灰仅为 UX）

---

### 8.11a.2 核身超时自动取消（H8，用户决策 2026-08-29）

> 决策：**A. 超时自动取消退款**，时长 **3 天**（`FACE_VERIFY_TIMEOUT_HOURS=72`，默认 72 小时）。

**触发条件**: 订单 `paid`（或 `pending_shipment`）状态下，买家 `id_verify_status != verified` 且支付完成超过 `FACE_VERIFY_TIMEOUT_HOURS`（默认 72 小时）未核身。

**执行逻辑**（定时任务，如 cron/启动时扫描）:
1. 扫描满足条件的订单（paid/pending_shipment + 未核身 + 超时）
2. **自动取消订单**: `status → cancelled`
3. **自动退款**: 按订单实付金额发起微信退款（复用现有退款路径）
4. **乐器释放**: `stock_status → available`（取消未发货订单的占用）
5. **⚠️ 必须生成审计日志（强制）**:
   - `order_logs`: Event=`核身超时自动取消`（含超时原因、触发时间）
   - `audit_logs`: action=`auto_cancel_verify_timeout`，resource_type=order，resource_id=订单 ID，details=JSON（含 `trigger=face_verify_timeout`、`timeout_hours`、退款单号）
   - 退款记录 `order_refund_records`（reason=`核身超时自动取消退款`）
   - **禁止静默取消**——任何自动取消必须可追溯（日志 + 退款记录 + 通知顾客）

**顾客通知**: 取消后发送站内通知（type=order，标题含「核身超时订单已取消」），说明原因与退款进度。

**配置**:
| 环境变量 | 默认值 | 说明 |
|---------|-------|------|
| `FACE_VERIFY_TIMEOUT_HOURS` | `72` | 支付后未核身的自动取消时限（小时） |

**幂等性**: 定时任务重复执行不重复取消（订单状态非 paid/pending_shipment 时跳过；已取消/已退款订单不再处理）。

---

### 8.11.3b 管理员为用户上传头像（#2073）

**接口**: `POST /api/admin/users/:id/avatar`

**权限**: `sys_perm bit 18 (user:update)`

**请求**: `multipart/form-data` `file`（JPEG/PNG/WebP）

**说明**: 处理链同 `POST /api/users/me/avatar`（256×256 WebP → MediaStorage → `media_assets(source_type=avatar)`），存储键 `avatar_{users.id}.webp`，落 `users.avatar_url`；**租户隔离**（非平台级上下文仅能操作本租户用户，越权 40300）。

**响应**: `{code:20000, data:{avatar:"/uploads/media/avatar_<id>.webp"}}`

### 8.11.4 账户管理列表（#2064）

**接口**: `GET /api/admin/user-management`

**权限**: `sys_perm bit 6 (tenant:list)`（平台级，仅 system/namespace admin；商户/网点管理员不可见不可调）

**Query**: `page`、`pageSize`（≤100）、`search`（昵称/姓名/用户名/电话 ILIKE）、`personnel_type`（`all`(缺省) | `customer` | `staff`）

**说明**: 全命名空间人员查找（顾客 + 各商户员工/管理员），用于查找账户并直接关停（mark-deleted）。`staff` 判定 = 存在任一成员身份：`site_members` ∪ `merchant_members` ∪ `technician_profiles`；`customer` = 取反。前端页名「账户管理」，提供 全部/顾客/员工+管理员 三档筛选。

**响应字段（#2626）**：本端点**当前不返回** `roles[]` —— 多值角色镜像的落地端点是员工详情 `GET /api/admin/staff/:id`（§10.18.6）。人员列表的 `roles[]` 与判据迁移属三步走第二步的批次范围（#2626 Out of Scope），届时新增响应字段并同步本节。字段口径：`roles[]` = 功能角色多值镜像（权威源 = IAM `functional_roles[]`）、`role` = 派生主角色（兼容旧读路径）。

### 8.11.4b 用户详情（Get，#2108）

**接口**: `GET /api/admin/user-management/:id`

**权限**: `sys_perm.tenant_view`（平台级）

**说明**: `userDetail` 全量字段。**#2108 新增**：
- `intro_letter_url`：介绍信访问 URL（`resolveStorageKey` 同证件照口径；空值=未上传）。**#3162 起为历史只读字段**（介绍信已退役，仅历史数据有值）
- `personnel_type`：`staff` | `customer` —— 复用 §8.11.4 的 `staff` 判定（`site_members` ∪ `merchant_members` ∪ `technician_profiles` 任一成员身份）。前端据此**对员工隐藏顾客专属资料区块**（身份证照片/其他证件照片/介绍信/实名核身）。
- 说明（#2626）：本端点**当前不返回** `roles[]`（多值镜像的落地端点 = 员工详情 `GET /api/admin/staff/:id`，见 §10.18.6）。`roles[]` 口径 = 功能角色多值集合（镜像 IAM `user_org_relations.functional_roles[]` ∪ 派生主角色，派生实现 `backend/services/role_derive.go::DeriveRoles`）；`role`（单值）只是派生主角色，仅为兼容旧读路径保留。判据迁移按三步走第二步的批次推进（#2626 Out of Scope），本端点改读 `roles[]` 时须同步本节。

### 8.11.4a 标记删除用户（#2028 Step 4 / #2025 D4）

**接口**: `POST /api/admin/user-management/:id/mark-deleted`

**说明**: **解除全部关联 + 标记**（用户记录保留、可重新加回）。IAM 为权威——tuneloop 转发 beaconiam `DELETE /api/v1/users/:id`（`DeactivateUser`：`status→inactive` + **停用全部 `user_org_relations`** + 吊销 token），随后同步本地缓存（`users.status=inactive`，清除 `site_members`/`merchant_members`）。

**回收前置（#3275）**：调用 `DeactivateUser` **之前**先回收该用户全部租户的 `repair_technician` 功能角色
（业务开关 `technician_profiles.status` 同事务置 `inactive`，并重算 `users.role` 派生）。
`users.roles` 不由本条链路写入——该列的唯一 owner 是 `services.DeriveRoles`（登录/角色变更时重写），
回收后它可能仍含 `repair_technician`，直到下一次派生才收敛（#2647/#2657 单一 owner 口径；本地鉴权读
JWT claims，不读该列）。
回收失败 → `500` / `50000`「解除维修师能力失败，请稍后重试」，**不调用** `DeactivateUser`、`users.status`
保持原值（失败方向落在「能力已撤、账号仍活」）。IAM 侧 404 的两类「前置缺失」均视为回收完成（幂等，
不判失败）：`user not found in organization`（该 org 无 active 关系：已解绑/已停用）与
`role not assigned to user`（能力本来就没分配）；其它 404 / 403 / 5xx 仍 `500` 且**不调用** `DeactivateUser`。

**权限**: `sys_perm.tenant_update`

**响应**: `{ "code": 20000, "data": { "user_id": "...", "status": "inactive" } }`

> 与「禁用/可用」的区别：禁用仅标记；标记删除**额外解除全部组织关联**。均保留用户记录（非 `purge` 彻底删除）。

---

### 8.11.4 管理员加赠乐币（#1982）

**接口**: `POST /api/admin/user-management/:id/points-grant`

**说明**: 管理员人工加赠乐币——新增一条 `point_batches` 批次（`source_type=manual`），受统一有效期政策约束（获取+有效期归一化到次月首日 00:00 北京时间）；操作人与原因写入 `points_transactions`（`type=manual_grant`）留痕。**替代**原直接编辑 `users.promo_points`（该列已随 #1983 删除）。

**权限**: `sys_perm.tenant_update`

**请求 Body**:
```json
{ "amount": 12.5, "reason": "客服补偿" }
```
> `amount` 单位为**元**（服务端 ×100 转分落库）；`reason` 必填，用于台账留痕。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "batch_id": "uuid",
    "amount_cents": 1250,
    "expires_at": "2028-10-01T00:00:00+08:00",
    "balance": 1250
  }
}
```

**错误**: `40002` amount≤0 / reason 空；`40400` 用户不存在；`403` 无权限。

---

### 8.12 租金计算（v3 阶梯累加）

**接口**: `POST /api/rental/calculate`

**说明**: 计算租金阶梯明细、押金、物流费、乐币抵扣上限。**仅 `rent`/`renewal` 可使用乐币**，乐币只抵扣券后租金；用户可在返回限额内选择乐币使用量（整点/整数元）计算现金差额。

**请求 Body**:
```json
{
  "instrument_id": "uuid",
  "days": 70
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "tiers": [
      {"days_min": 1, "days_max": 30, "discount_percent": 0, "days_in_tier": 30, "effective_rate": 100, "subtotal": 3000},
      {"days_min": 31, "days_max": 70, "discount_percent": 5, "days_in_tier": 40, "effective_rate": 95, "subtotal": 3800}
    ],
    "total_rent": 6800,
    "deposit": 2000,
    "shipping_fee": 5000,
    "gift_points_max": 20,
    "gift_points_used": 0,
    "cash_to_pay": 8800
  }
}
```

> **示例复现口径（#3582）**：`total_rent=6800`、`deposit=2000` → `cash_to_pay=8800`（分，金额不变量）；按 `ratio_num=3, ratio_den=10`（0.3），乐币基数仅券后租金 `6800` 分 → `capPoints=floor(6800 × 3 / (100 × 10))=20` 点，报价侧 `gift_points_max=20`、支付侧 `wallet.max_gift_amount=2000` 分（20 点 × 100 分）；`shipping_fee=5000` 分仅披露、不进基数；押金与物流不进乐币基数。
>
> **字段语义（#3222）**：`tiers[].discount_percent` 是该段**实际生效折扣百分比**（`round((1 − 该段折扣因子) × 100)`；无促销/优惠码时等于商户档位配置的 `discount_percent`），**不再恒为 0**。`tiers[].effective_rate` 与它同源（`基准日租 × (1 − discount_percent/100)`，四舍五入的近似值）。
>
> **赠点上限唯一算式（#3397/#3582）**：仅 `rent`/`renewal` 可使用乐币；`capPoints = floor(R_after_coupon_cents × ratio_num / (100 × ratio_den))`（唯一实现 `services.CalcPointsCap`，1 乐币 = 1 元、**整点**）；比例优先订单 `points_policy_snapshot` 的 `ratio_num`/`ratio_den`（旧快照仅 `pay_ratio` 时归一化为整数比；缺失/无效才按 `gift_policies → points_policies → 0.3` 只读回退，`pay_ratio=0` 为合法 0/1 禁止抵扣）；`gift_points_max = min(余额点数, capPoints)`；`wallet.max_gift_amount = capPoints × 100` 分；非 `rent`/`renewal` 类型 `max_gift_amount = 0`；其余金额字段（`total_rent`/`deposit`/`shipping_fee`/`cash_to_pay`）为分。
>
> - **券后租金（乐币基数）**：`rent` 取订单券后租金 `R_after_coupon`（`total_rent − coupon_discount`）；`renewal` 取续期租金；押金、物流费、补缴、维修、定损、丢失赔偿、会员费、罚金一律不进基数且禁止使用乐币。
> - **两端口径关系**：`POST /api/pay/calculate` 的 `wallet.max_gift_amount`（分）与报价侧 `gift_points_max`（元）同用整点 cap（`capPoints × 100` 分），两侧严格相等：`gift_points_max × 100 == max_gift_amount`；支付侧 `max_gift_ratio` 返回快照 `ratio_num/ratio_den`。
> - **余额夹取位置不同**：报价侧 `gift_points_max` 已对余额取 `min`（`min(余额点数, capPoints)`）；支付侧 `wallet.max_gift_amount` **不含**余额夹取，余额在 `wallet.promo_points`（分）单独给出，前端按 `min(promo_points, max_gift_amount)` 计算可抵扣上限（`frontend-mobile/src/pages/Payment.jsx`）。
> - **快照比例解析（两侧同源）**：优先订单 `points_policy_snapshot`（`ratio_num`/`ratio_den`；旧快照仅合法 `pay_ratio` 时按十进制归一化）；快照缺失或字段损坏才只读回退统一 resolver：`gift_policies` 按会员等级（等级行缺失回落 `level_id=0`）→ 旧 `points_policies`（`site` > `merchant` > `system`）→ 兜底 `0.3`，不回写旧快照。`pay_ratio = 0` 表示**禁止**乐币抵扣（合法 0/1，上限为 0），不得解释为「不设上限」。
>
> **不变量（#3222 修订 #2414 D5）**：`cash_to_pay == total_rent + deposit`（金额 payable 口径，不含物流费；与 `POST /api/user/orders` 的 `amount` 同源）；`sum(tiers[].subtotal) == total_rent`。`tiers[].effective_rate` 为元/天（费率），`tiers[].subtotal` 为分。
>
> `shipping_fee` 是**预计**物流费，只披露、不计入 `cash_to_pay`（下单不收取，归还验收时结算，#1621）。**乐币基数仅为券后租金（不含押金/物流）**；`cash_to_pay` 仍为 `total_rent + deposit` 的金额不变量。

---

### 8.13 归还结算

**接口**: `GET /api/user/settlements/:orderId/calculate`

**说明**: 结算预览（不创建记录）。金额均为**分**（#1728 P3 契约，前端 /100 显示）。公式见 docs/cases/settlement-refund-spec-v2.md v2.3（#3709 分账户统一口径：乐币按点/面值分列，现金执行方向唯一由 `net_cash_cents` 决定，`payable_block.damage_fee` / `payable_total_cents` 逐分一致）。`points_account` / `cash_account` / `payable_account` 与 `GET /api/orders/:id` 的 `fee_detail` 同名对象逐字段一致；旧字段 `total_refund` / `cash_refundable` / `payable_shortfall` / `net_block` / `fee_items` 保留兼容但标注 deprecated（`net_block` 已改用执行口径）。

> #1764: `fee_items` 为逐项方向化金额（分），前端只读禁止自算：
> 每项 amount = 该项目「已付/可抵 − 应付」；>0 → `direction: "refund"`（待退，绿），<0 → `direction: "pay"`（待补缴，红），=0 前端隐藏。`fee_items` 仅保留 legacy 展示，**不再作为方向判定源**；总方向唯一由 `net_block.direction`（`refund|shortfall|none`）= `net_cash_direction` 决定（`net_cash_cents` 经 `netCashDirection()` 产出，#3709 取代 #1745 L-04C 的旧混合判定）；旧混合 `total_refund` 为 deprecated 展示字段，不得用于方向/通知/收据。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "actual_rent_days": 15,
    "final_daily_rent": 5000,
    "actual_rent_amount": 75000,
    "gift_points_used": 20000,
    "gift_cap": 7500,
    "gift_points_refunded": 12500,    // 乐币退还面值（分；= 12500 分 = 125 乐币）
    "cash_paid": 100000,
    "total_refund": 57500,            // 分 = API cash_refundable（现金退款毛额 45000）+ gift_points_refunded（乐币退还面值 12500）
    "cash_refundable": 45000,         // API cash_refundable = 现金退款毛额（分；租金可退 + 押金可退，不含乐币退还；执行口径见 breakdown.net_cash；落库 settlements.cash_refundable 为实际现金净退款）
    "payable_shortfall": 0,      // #1743 补缴金额（分；应付 > 已付时 > 0）
    "cover_days": 30,            // #1743 C = 总覆盖天数（含续期）
    "overdue_charges_total": 0,
    "breakdown": {
      "points_account": {"used_points":200,"cap_points":75,"consumed_points":75,"refund_points":125,"used_cents":20000,"consumed_cents":7500,"refund_cents":12500},
      "cash_account": {"cash_paid_collected_cents":100000,"cash_paid_net_cents":100000,"cash_refundable_cents":4000,"cash_shortfall_cents":0,"net_cash_cents":4000,"net_cash_direction":"refund","cash_refundable_gross_cents":45000,"payable_shortfall_gross_cents":41000},
      "payable_account": {"rent_list_cents":70000,"coupon_discount_cents":0,"rent_after_coupon_cents":70000,"overdue_fee_cents":0,"shipping_fee_cents":0,"damage_fee_cents":0,"disputed_amount_cents":0,"payable_total_cents":70000},
      "tier_segments": [{"tier":1,"days":30,"rate":10000,"discount":1,"subtotal":300000}],
      // #3291 定损争议隔离（P6/§8）：申诉待裁决期间，争议金额挂起、不进入本期扣款。
      // 数量关系：undisputed_deductions_cents = deductions_total_cents − disputed_amount_cents；
      //           damage_deducted = damage_fee_cents − disputed_amount_cents（实际扣款的定损额）。
      "damage_fee_cents": 30000,             // 定损全额（信息展示；来自 damage_reports.damage_amount）
      "deductions_total_cents": 40000,       // 全额合计 = 逾期 + 定损全额 + 物流
      "disputed_amount_cents": 30000,        // 待裁决申诉金额（cap 到定损全额；无申诉为 0）
      "undisputed_deductions_cents": 10000,  // 本期实际扣款 = 全额合计 − 争议金额（含逾期）
      "damage_deducted": 0,                  // 实际扣款的定损额（damage_fee_cents − disputed_amount_cents）
      "dispute_status": "pending",           // 空串=无争议 / pending（所有未裁决状态：pending/appealing/reviewing/forwarded/open）/ lookup_error（查询失败按全额挂起）
      "dispute_reference_id": "uuid",        // 申诉行 id；无争议为空串
      "settlement_hold": true,               // true = 有未裁决定损申诉（由争议状态推导，不依赖争议金额是否 > 0），本期不可结算
      "settlement_hold_reason": "dispute_pending" // dispute_pending | dispute_lookup_error | 空串
    },
    "fee_items": [               // #1764 逐项方向化（amount 分）
      {"item": "rent", "direction": "refund", "amount": 5000},        // 实付租金 − 应付租金（正=待退）
      {"item": "deposit", "direction": "refund", "amount": 10000},    // 押金 −（逾期+损坏+物流）（正=待退）
      {"item": "shipping_fee", "direction": "pay", "amount": 2000},   // −物流费（负=待补缴）
      {"item": "overdue_fee", "direction": "pay", "amount": 0},       // −逾期费（0 前端隐藏）
      {"item": "damage", "direction": "pay", "amount": 0}             // −损坏赔偿（0 前端隐藏）
    ]
  }
}
```

---

**接口**: `POST /api/user/settlements/:orderId`

**说明**: 确认结算（创建 settlement 记录，更新余额 and 订单状态）。响应金额均为**分**（#1728 P3 契约，前端 /100 显示；与 §8.13 GET 预览同单位）。

**请求 Body**:
| 字段 | 类型 | 默认 | 说明 |
|------|------|------|------|
| refund_method | string | "cash_withdrawal" | "cash_withdrawal" |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "settlement_id": "uuid",
    "cash_refundable": 45000,         // API cash_refundable = 现金退款毛额（分；与预览同口径；落库 settlements.cash_refundable 为实际现金净退款，执行口径 net_cash）
    "gift_points_refunded": 12500     // 乐币退还面值（分；= 125 乐币）
  }
}
```

**错误**:

| HTTP | code | message | 语义 |
|------|------|---------|------|
| 409 | 40900 | 定损申诉处理中，争议金额已挂起，申诉结案后可结算 | #3291：存在待裁决定损申诉 → 争议金额挂起，不建结算单、不退款（`executeRefund` 同样拒绝）。申诉结案后再次调用即可一次结算 |
| 409 | 40900 | 结算单已存在 | 该订单已结算（`settlements` 与订单 1:1） |
| 400 | 40002 | 订单不在可结算状态 | 订单状态不在 in_lease / returning / deposit_refunding（**无**待裁决申诉时才会出现这条） |
| 500 | 50000 | 结算争议状态查询失败，请稍后重试 | #3291 fail-closed：争议查询失败不得当作「无争议」扣款 |

---

**接口**: `GET /api/user/settlements/:orderId`

**说明**: 查询结算记录

---

### 8.14 逾期扣款告警

**更新说明**: 原 `GET /api/overdue-leases` 已改为从 `overdue_charges` 表读取真实数据，返回 failed/partial 状态的扣款记录。

**接口**: `GET /api/overdue-leases?page=1&page_size=10&status=`

**查询参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| page | int | 页码 |
| page_size | int | 每页条数 |
| status | string | 筛选: failed / partial |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "order_id": "uuid",
        "charge_date": "2026-06-28",
        "amount": 75.00,
        "remaining_balance": 25.00,
        "status": "partial",
        "failure_reason": null,
        "instrument_sn": "YAMAHA-001",
        "category_name": "立式钢琴",
        "user_name": "张三",
        "user_phone": "138****1234",
        "created_at": "2026-06-28T00:00:00Z"
      }
    ],
    "total": 1
  }
}
```

---

### 8.14.1 账单报表与订单导出（#1999）

**接口**: `GET /api/admin/billing/report`

**说明**: 财务对账用订单账单。订单状态排除 `reserved`/`cancelled`；权限范围：**商户管理员**限本租户、**系统管理员**全量；**平台员工（platform_staff）当前被 40300 拒绝**（如需放行须另立 Issue 扩白名单，不在本接口范围）。PC「交易管理 → 库管工作台」的「导出全部订单」按钮调用 `?format=csv`。

**查询参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| page / page_size | int | 分页（默认 1 / 20，上限 100；`format=csv` 时忽略分页=导出全部） |
| start / end | `YYYY-MM-DD` | 创建时间范围（`end` 含当日） |
| format | string | `csv` = 导出 CSV |

**响应**（JSON）: `data.summary`（`total_orders` / `total_cash_paid` / `total_prepaid_used` / `total_gift_used` / `total_refund`）+ `data.list`（订单行：`order_id` / `order_no` / `out_trade_no` / `created_at` / `user_name` / `instrument_name` / `cash_paid` / `prepaid_used` / `gift_used` / `deposit` / `shipping_fee` / `renewal_amount` / `overdue_amount` / `refund_amount` / `deposit_refunded` / `status`）+ `total` / `page` / `page_size`。

> **单位**（#1999 S1）：`orders` 等金额列 DB 存**分**（`models.Cents`，#1757），本接口 **JSON 与 CSV 统一输出元**（两位小数，经 `Cents.ToYuan()`）。聚合列 SQL 需 `::bigint`（Postgres `SUM(bigint)` 返回 numeric，否则被 `Cents.Scan` 误当元再 ×100）。CSV 列：订单号/订单ID/微信支付单号/时间/用户/乐器/实付/预付点抵扣/赠点抵扣/押金/物流费/续费/逾期费/退款/押金已退/状态。

---

### 8.14.2 仪表盘统计（角色分层，#2005 S1）

**接口**: `GET /api/admin/dashboard/stats`

**说明**: 按 `GetBusinessRole` **分层**返回；`data.role` 标识分支。

| 角色 | 分支 | 作用域 |
|------|------|--------|
| `system_admin` / `platform_staff` | 平台治理 | 全平台（不加 tenant/org 过滤） |
| `merchant_admin` | 经营 | `tenant_id = tid`；tid 为空 → 40300 |
| `site_admin` / `site_member` | 经营 | `org_id = oid`；oid 为空 → 40300 |
| 其他（customer / repair_technician） | — | **40300**（防空作用域全量泄漏） |

**治理支响应**（system_admin / platform_staff）：`merchants_count` / `tenants_count` / `users_count` / `pending_face_review`（`face_capture_batches.status='pending'`）/ `pending_appeals`（`appeals.status='pending'`）/ `recent_merchants[]`（近 10，`{id,name,tenant_id,created_at}`）。

**经营支响应**（merchant_admin / site_admin / site_member）：
`total_assets` / `rented_assets` / `available_assets` / `maintenance_assets`（`instruments.stock_status`）、
`active_leases` / `expiring_today` / `overdue`（**租约源 = `orders`（口径统一，与「逾期告警」#1966 一致）**：`active_leases`=`status='in_lease'`；`expiring_today`=`in_lease` 且 `end_date=今天`；`overdue`=`status='expired'`）、
`new_orders_today`（`orders.created_at >= 今日 0 点`）、
`status_distribution[]`（`{name,value}`，available/rented/maintenance）、
`revenue_trend[]`（`{month:"YYYY-MM", revenue:元}`，近 6 个月 `orders.status='completed'` 的 `cash_paid` 汇总，分→元）。

> **口径**：金额遵循 #1757（DB 存分，接口输出元）。**租约指标统一以 `orders` 为准**（与逾期告警页 #1966 同源）；`leases`（`models.Lease`）表仅 PC 手动台账、`lease_sessions` 存在陈旧/孤儿（见 #2005 口径裁决），均**不作为**仪表盘来源。资产以 `instruments.stock_status` 如实统计。

---

### 8.15 发票申请（#1786）

> 顾客侧。申请状态机：`pending`（待开票）→ `replied`（已开票）。一次申请 = 按商户分组的订单集合。
> **#1941 待实现**：发票类型（普通/专用）/ 抬头 / 税号三字段为用户需求，后端尚未实现，请求 body 暂为 `{tenant_id, order_ids}`；实现后每组增加 `invoice_type` / `title` / `tax_number`（见 `docs/cases/invoice.md` INV-01）。

**接口**: `GET /api/user/invoices/eligible`

**说明**: 可开票订单列表（当前用户 `completed` 且未申请发票的订单）

**响应**:
```json
{
  "code": 20000,
  "data": [
    {
      "order_id": "uuid",
      "sn": "CV-08",
      "created_at": "2026-08-01T10:00:00Z",
      "tenant_id": "uuid",
      "merchant_name": "某某琴行",
      "actual_rent_cents": 500000,
      "overdue_cents": 0,
      "total_cents": 500000
    }
  ]
}
```

**说明**: 金额均为分（`models.Cents`）；实际消费 = settlement.ActualRentAmount + OverdueChargesTotal，无 settlement 时回退 deriveActualRent

> **`merchant_name` 回退链（#1980）**：`merchants.name`（按 `tenant_id`）→ 缺失/空时回退 `tenants.name` → 均缺返回空串（前端隐藏商户名行，不再显示「未知商户」）。发票为税务凭证，**不适用** #1934「合作商户」遮罩。

---

**接口**: `POST /api/user/invoices`

**说明**: 提交发票申请（按商户分组）

**请求 Body**:
```json
{
  "groups": [
    {
      "tenant_id": "uuid（可选，仅校验；不传则由订单派生）",
      "order_ids": ["uuid1", "uuid2"]
    }
  ]
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "applications": [
      { "id": "uuid", "tenant_id": "uuid", "total_amount": 1000000 }
    ]
  }
}
```

**说明**: 逐组校验订单属于当前用户且 completed+未申请；**归属一律由订单 `tenant_id` 派生**（#2262）：
- 组内订单跨商户 → **400**（不能合并一张票）；
- 传了 `tenant_id` 且与订单归属不一致 → **400**；不传 → 使用订单归属；
- 创建 application 时写入派生值 → 标记订单 `invoice_applied=true` → 通知对应商户管理员（Notification type="invoice"）

---

**接口**: `GET /api/user/invoices`

**说明**: 已申请发票列表

**响应**:
```json
{
  "code": 20000,
  "data": [
    {
      "id": "uuid",
      "user_id": "uuid",
      "tenant_id": "uuid",
      "status": "pending",
      "total_amount": 1000000,
      "order_count": 2,
      "reply": null,
      "invoice_file": null,
      "replied_at": null,
      "created_at": "2026-08-10T10:00:00Z",
      "merchant_name": "某某琴行",
      "orders": [
        { "order_id": "uuid", "sn": "CV-08", "created_at": "...", "actual_rent_cents": 500000, "overdue_cents": 0, "total_cents": 500000 }
      ]
    }
  ]
}
```

---

**接口**: `GET /api/user/invoices/:id`

**说明**: 单条申请详情（含订单明细 + 回复 + 发票文件 + 商户名）

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "uuid",
    "user_id": "uuid",
    "tenant_id": "uuid",
    "status": "replied",
    "total_amount": 1000000,
    "order_count": 2,
    "reply": "发票已开具",
    "invoice_file": "https://.../invoice.pdf",
    "replied_at": "2026-08-12T10:00:00Z",
    "created_at": "2026-08-10T10:00:00Z",
    "merchant_name": "某某琴行",
    "orders": []
  }
}
```

---


### 8.16 用户提交申诉
```
POST /api/appeals
```
**请求体**:
```json
{
  "damage_report_id": "uuid",
  "appeal_reason": "申诉理由"
}
```

### 8.17 用户同意定损
```
POST /api/appeals/:id/agree
```

**响应**（#1858 / #3710 语义补录；金额全部分；两类互斥分支）:

分支 A（`net_cash < 0`，需补缴；订单 `completed` 不阻塞完成）:
```json
{
  "code": 20000,
  "message": "请完成支付",
  "data": {
    "payment_required": true,
    "amount": 140.0,
    "payment_type": "payment_shortfall",
    "damage_report_id": "uuid"
  }
}
```

分支 B（`net_cash >= 0`，无需补缴；无现金退款或仅乐币 → `order_status=completed`；`net_cash > 0` 现金退款处理中 → `order_status=deposit_refunding`）:
```json
{
  "code": 20000,
  "message": "操作成功",
  "data": {
    "damage_report": { "id": "uuid", "status": "agreed" },
    "order_status": "completed",
    "deposit_deducted": 100,
    "payment_required": false,
    "amount": 0
  }
}
```
- #3710 定稿即落最终 settlement 快照：`net_cash<0` 立即创建唯一 pending `payment_shortfall`（不再创建 pending `damage` 记录），返回分支 A：`payment_required=true`、`amount`（元，= `-net_cash`）、`payment_type:"payment_shortfall"`，订单 `completed`（补缴不阻塞完成）；`net_cash>0` 返回分支 B 且订单 `deposit_refunding`、`settlement.refund_status=refunding` 等待 `REFUND.SUCCESS`；仅乐币/无现金退款返回分支 B 且直接 `completed`；不再写 `instruments.stock_status`
- 前端分流以 `payment_required` 为准：仅 `payment_required=true` 进入补缴支付页（`payment_type="payment_shortfall"`）；`payment_required=false` 时 toast 后返回，`order_status=deposit_refunding` 表示现金退款处理中（不得引导付款），`order_status=completed` 表示已完成（也不得引导付款）
- 幂等（#1858）：定损已处理（非 `pending`）时重复同意返回
  `code: 40900, message: "定损已处理，请勿重复操作"`——不重复落账/不重复发通知
- `POST /api/appeals`（申诉）同守卫：非 `pending` → `code: 40900`

### 8.17.1 #3710 退款回调、续租提示与统一义务补充

- **退款回调** `POST /api/wechatpay/notify`：`REFUND.SUCCESS` 更新 `order_refund_records` 与 `settlements.refund_status=completed`，推进订单 `completed`，并在无真实 pending shortfall 时置 `orders.deposit_refunded=true`；发送标题为「结算通知」的幂等通知（`action_data.event="settlement_refund_success"`）。发起失败置 `settlement.refund_status=failed` 并发送独立失败通知（`event="settlement_refund_failed"`），保留员工重试入口。补缴到账独立发送「补缴成功」，不依赖退款是否发起/完成；`deposit_refund_scheduler` 仅只读观察，不再提前改订单/押金/库存/通知。
- **续租提示** `POST /api/orders/:id/renewal/calculate` 返回 `pending_obligations`（同统一义务结构）与 `has_pending_obligations` 提示但不阻断；`POST /api/orders/:id/renewal/confirm` 不拦截；续租成功 `expired→in_lease` 自然清除逾期义务。
- **通知文案**：结算/退款通知标题统一「结算通知」，正文按实际账户分列 `退乐币`/`退现金`/`补现金`（有几项写几项，不写「仅」）；补缴义务通知标题「订单需补缴」，仅围绕补缴义务，不引用退款进度；补缴成功通知标题「补缴成功」。
- **乐币恢复 fail-closed**：`ConfirmSettlement`/`executeRefund`/`refundOrderPoints` 校验实际恢复额 == 应退点数，不足/失败返回 error 并回滚整个事务（不落 settlement/退款/取消/状态变更）。

### 8.18 顾客（无组织绑定）可调用的接口（#1579）

以下接口注册在 `userOptionalAuth` 组，顾客 token（oid/tid 为空）无需组织绑定即可调用：

| 接口 | 说明 |
|------|------|
| `GET /api/notifications`、`GET /api/notifications/:id`、`POST /api/notifications/:id/read`、`POST /api/notifications/mark-all-read`、`GET /api/notifications/unread-count` | 系统消息列表/详情/已读（#3824 服务端按当前账号 + 登录上下文过滤，不依赖前端隐藏）。`GET /api/notifications`、`GET /api/notifications/unread-count`、`POST /api/notifications/mark-all-read` 支持 `scope=current\|all`（默认 `current`）与 `group=all\|customer\|org\|legacy`（仅 `scope=all` 可用，其余返回 400/40002）；`current` 在顾客上下文（无 org）匹配 `audience=customer`，组织上下文匹配 `audience=staff AND org_id=当前组织`；`all` 返回本人全部通知（跨组织/顾客），`legacy`（存量 NULL/空 audience）只在 `all` 出现并标注「历史通知」；未读数与全部已读复用同一谓词（默认仅当前上下文，`scope=all` 显式全量）。列表每项新增 `audience`（`customer\|staff\|legacy`）、`source_group`、`source_type`、`source_name`、`source_id`（来源标注：顾客 / 网点 / 商户 / 组织 / 历史通知）。详情/单条已读仅本人可读，不因上下文切换丢失全量入口；不新增路由。详情响应 `data.ref` 在 `ref_type=damage_report` 时额外挂载 `ref.damage`（#1858/#3709，字段与订单详情 `damage` 面板同源：`damage_amount` / `actual_rent_amount` / `shipping_fee` / `deposit` / `paid_total`（支付期实收现金，不含乐币）/ `payable_total` / `refund`（现金应退）/ `shortfall`（现金应补缴）/ `points_used` / `points_cap` / `points_consumed` / `points_refund` / `points_refund_cents` / `net_cash` / `net_cash_direction` / `cash_refundable_gross` / `payable_shortfall_gross` / `status` 等，金额全部分、乐币点分列；#3617 起 `photos` 仅当前订单本次验收照片——订单关联优先 + legacy 报告时间窗口回退，详见 `docs/cases/lease.md`）——消息详情据此展示结算方向并决定同意后分流；`refund`/`shortfall` 仅现金，乐币退还由 `points_refund`/`points_refund_cents` 单列，不得混加为「应退 ¥7/应退款 ¥9」类混合数字 |
| `POST /api/repair-appeals` | 顾客维修工单申诉（列表/关闭/审核等仍为员工接口） |
| `POST /api/appeals`、`POST /api/appeals/:id/agree` | 顾客定损申诉/同意 |
| `GET /api/orders/by-instrument-sn` | 乐器详情页"当前租赁中"（顾客/员工共用） |
| `GET /api/common/sites/:id`、`GET /api/common/sites/nearby` | 网点详情/附近网点（游客/顾客/员工） |

## 九、商家管理端

> ⚠️ **所有接口必须从 Context 获取 tenant_id 和 org_id**

### 9.1 设备台账

**接口**: `GET /api/merchant/assets`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| sn | string | SN 码筛选 |
| level | string | 级别筛选 |
| status | string | 状态筛选 |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "asset-001",
        "sn": "SN-2024-0001",
        "name": "雅马哈立式钢琴 U1",
        "level": "professional",
        "purchase_date": "2024-01-15",
        "depreciation_rate": 0.85,
        "current_value": 17000,
        "status": "renting",
        "current_order_id": "order-001",
        "accumulated_rent_months": 18
      }
    ],
    "total": 150
  }
}
```

---

### 9.2 设备详情

**接口**: `GET /api/merchant/assets/:id`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "asset-001",
    "sn": "SN-2024-0001",
    "name": "雅马哈立式钢琴 U1",
    "level": "professional",
    "purchase_info": {
      "date": "2024-01-15",
      "price": 20000,
      "supplier": "雅马哈中国"
    },
    "depreciation": {
      "rate": 0.85,
      "current_value": 17000,
      "method": "直线法"
    },
    "lifecycle": {
      "status": "renting",
      "current_order_id": "order-001",
      "rental_history": [
        {
          "order_id": "order-001",
          "user_name": "张三",
          "start_date": "2026-03-21",
          "end_date": "2027-03-21"
        }
      ],
      "maintenance_history": [
        {
          "ticket_id": "ticket-001",
          "date": "2026-08-10",
          "issue": "琴弦松动",
          "cost": 0
        }
      ]
    }
  }
}
```

---

### 9.3 库存监控

> **权限（#3568）**：`inventoryRequired` 组级 `middleware.RequireRole("ADMIN","OWNER","site_admin")`——覆盖 `GET /api/merchant/inventory`、`POST /api/merchant/inventory/transfer`、`GET /api/merchant/inventory/transfers`、`GET /api/inventory/rent-setting`、`PUT /api/inventory/rent-setting/batch`；非管理角色（site_member 等）403/40300。`/api/warehouse/*` 保持不变（库管工作台保留给 `site_member`）。

**接口**: `GET /api/merchant/inventory`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "overview": {
      "total_assets": 150,
      "in_stock": 45,
      "renting": 85,
      "maintenance": 20
    },
    "by_category": [
      {
        "category": "钢琴",
        "in_stock": 15,
        "renting": 35,
        "maintenance": 5
      }
    ]
  }
}
```

---

### 9.4 强制状态翻转

**接口**: `PUT /api/merchant/inventory/:id/status`

**请求 Body**:
```json
{
  "status": "maintenance",
  "reason": "用户报修"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "asset_id": "asset-001",
    "old_status": "renting",
    "new_status": "maintenance",
    "updated_at": "2026-03-22T10:00:00Z"
  }
}
```

---

### 9.5 网点间调拨

**接口**: `POST /api/merchant/inventory/transfer`

**请求 Body**:
```json
{
  "asset_id": "asset-001",
  "from_site_id": "site-001",
  "to_site_id": "site-002",
  "reason": "库存调配"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "transfer_id": "transfer-001",
    "asset_id": "asset-001",
    "status": "pending",
    "created_at": "2026-03-22T11:00:00Z"
  }
}
```

---

### 9.6 所有权监控

**接口**: `GET /api/merchant/ownership-monitor`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "asset_id": "asset-001",
        "sn": "SN-2024-0001",
        "name": "雅马哈立式钢琴 U1",
        "accumulated_rent_months": 11,
        "remaining_months": 1,
        "estimated_transfer_date": "2025-04-21",
        "current_user": "张三"
      }
    ],
    "total": 8
  }
}
```

---

### 9.7 租约台账

**接口**: `GET /api/merchant/leases`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "lease-001",
        "order_id": "order-001",
        "instrument_name": "雅马哈立式钢琴 U1",
        "user_name": "张三",
        "user_phone": "138****8888",
        "start_date": "2026-03-21",
        "end_date": "2027-03-21",
        "monthly_rent": 760,
        "deposit": 0,
        "status": "active"
      }
    ],
    "total": 85
  }
}
```

---

### 9.8 逾期预警

**接口**: `GET /api/merchant/leases/overdue`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "lease-002",
        "order_id": "order-002",
        "instrument_name": "雅马哈立式钢琴 U3",
        "user_name": "李四",
        "user_phone": "139****9999",
        "end_date": "2026-03-15",
        "overdue_days": 7,
        "monthly_rent": 800,
        "deposit": 5000
      }
    ],
    "total": 3
  }
}
```

---

### 9.9 发送逾期提醒

**接口**: `POST /api/merchant/leases/:id/notify`

**请求 Body**:
```json
{
  "notify_type": "sms", // sms, wechat, phone
  "template": "overdue_reminder"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "notification_sent": true,
    "sent_at": "2026-03-22T10:00:00Z"
  }
}
```

---

### 9.10 维保工单列表

**接口**: `GET /api/merchant/maintenance`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| status | string | pending, processing, completed |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "ticket-001",
        "instrument_name": "雅马哈立式钢琴 U1",
        "user_name": "张三",
        "problem": "琴弦松动",
        "status": "processing",
        "created_at": "2026-03-22T09:00:00Z",
        "assigned_technician": "李师傅"
      }
    ],
    "total": 12
  }
}
```

---

### 9.11 接单

**接口**: `PUT /api/merchant/maintenance/:id/accept`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "processing",
    "accepted_at": "2026-03-22T10:00:00Z"
  }
}
```

---

### 9.12 分配维修师

**接口**: `PUT /api/merchant/maintenance/:id/assign`

**请求 Body**:
```json
{
  "technician_id": "tech-001"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "processing",
    "technician": "李师傅",
    "assigned_at": "2026-03-22T10:30:00Z"
  }
}
```

---

> ⚠️ **§9.13-§9.15 为遗留维保（maintenance）接口，已决定废弃（#1888 R6，清理见 #1886）**，契约失真明细见 #1886，勿用于新开发。

### 9.13 确认取琴

**接口**: `PUT /api/merchant/maintenance/:id/pickup`

**请求 Body**:
```json
{
  "pickup_time": "2026-03-22T15:00:00Z",
  "notes": "用户已送至门店"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "processing",
    "picked_up_at": "2026-03-22T15:00:00Z"
  }
}
```

---

### 9.14 更新维修进度

**接口**: `PUT /api/merchant/maintenance/:id/update`

**请求 Body**:
```json
{
  "progress": "更换琴弦中",
  "images": ["repair1.jpg"],
  "estimated_completion": "2026-03-23T18:00:00Z"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "status": "processing",
    "progress": "更换琴弦中",
    "updated_at": "2026-03-22T16:00:00Z"
  }
}
```

---

### 9.15 维保报价

**接口**: `POST /api/merchant/maintenance/:id/quote`

**请求 Body**:
```json
{
  "service_item": "专家精调",
  "price": 200,
  "reason": "超出服务包范围"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "quote_id": "quote-001",
    "price": 200,
    "approval_required": true,
    "created_at": "2026-03-22T17:00:00Z"
  }
}
```

---

### 9.16 佣金明细

**接口**: `GET /api/merchant/finance/commissions`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| start_date | string | 开始日期 (YYYY-MM-DD) |
| end_date | string | 结束日期 (YYYY-MM-DD) |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "order_id": "order-001",
        "type": "lease",
        "amount": 760,
        "commission_rate": 0.15,
        "commission_amount": 114,
        "status": "settled",
        "settled_at": "2026-03-25T00:00:00Z"
      }
    ],
    "total": 25,
    "summary": {
      "total_commission": 2850,
      "pending_settlement": 450
    }
  }
}
```

---

### 9.17 流水报表导出

**接口**: `GET /api/merchant/finance/statement`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| start_date | string | 开始日期 |
| end_date | string | 结束日期 |
| format | string | csv, excel (默认 excel) |

**响应**: 二进制文件流

**Headers**:
```
Content-Type: application/vnd.openxmlformats-officedocument.spreadsheetml.sheet
Content-Disposition: attachment; filename="statement_202603.xlsx"
```

---

### 9.18 发票管理（#1786）

> 商户侧（merchant_admin / site_admin 可查看，回复仅 merchant_admin）。tenant_id 从 Context 获取（JWT）。

**接口**: `GET /api/merchant/invoices?status=`

**说明**: 本租户发票申请列表（可选状态过滤 pending/replied）

**响应**:
```json
{
  "code": 20000,
  "data": [
    {
      "id": "uuid",
      "user_id": "uuid",
      "tenant_id": "uuid",
      "status": "pending",
      "total_amount": 1000000,
      "order_count": 2,
      "reply": null,
      "invoice_file": null,
      "replied_at": null,
      "created_at": "2026-08-10T10:00:00Z",
      "customer_name": "张三",
      "orders": [
        { "order_id": "uuid", "sn": "CV-08", "created_at": "...", "actual_rent_cents": 500000, "overdue_cents": 0, "total_cents": 500000 }
      ]
    }
  ]
}
```

---

**接口**: `POST /api/merchant/invoices/:id/reply`

**说明**: 开票回复（上传发票文件 + 回复信息，至少填一项）

**请求 Body**:
```json
{
  "reply": "发票已开具",
  "invoice_file": "https://.../invoice.pdf"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "uuid",
    "status": "replied",
    "reply": "发票已开具",
    "invoice_file": "https://.../invoice.pdf",
    "replied_at": "2026-08-12T10:00:00Z"
  }
}
```

**说明**: 校验 application.tenant_id == 当前租户（否则 404）；status=replied + replied_at；通知顾客（Notification type="invoice", action_type="invoice_reply"）

---

**接口**: `GET /api/merchant/invoices/:id`

**说明**: 单条申请详情（商户核对，含顾客名 + 订单明细）

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "uuid",
    "user_id": "uuid",
    "tenant_id": "uuid",
    "status": "replied",
    "total_amount": 1000000,
    "order_count": 2,
    "reply": "发票已开具",
    "invoice_file": "https://.../invoice.pdf",
    "replied_at": "2026-08-12T10:00:00Z",
    "created_at": "2026-08-10T10:00:00Z",
    "merchant_name": "某某琴行",
    "customer_name": "张三",
    "orders": []
  }
}
```

---


### 9.19 获取申诉列表
```
GET /api/merchant/appeals
```
**查询参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| status | string | 申诉状态 (pending/reviewing/resolved) |
| site_id | string | 网点 ID |
| page | int | 页码 |
| pageSize | int | 每页数量 |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "instrument": {
          "id": "uuid",
          "category": "钢琴",
          "level": "专业级",
          "brand": "Yamaha",
          "model": "U1"
        },
        "damage_report": {
          "amount": 500.00,
          "comment": "琴弦断裂",
          "photos": ["url1"]
        },
        "user_appeal": {
          "reason": "琴弦是自然老化",
          "submitted_at": "2024-01-15T10:00:00Z"
        },
        "status": "reviewing",
        "created_at": "2024-01-15T10:00:00Z"
      }
    ],
    "total": 1,
    "page": 1,
    "pageSize": 20
  }
}
```

### 9.20 获取申诉详情
```
GET /api/merchant/appeals/:id
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "id": "uuid",
    "instrument": {...},
    "lease_info": {
      "rental_period": "2024-01-01 至 2024-01-31",
      "total_rent": 2500.00
    },
    "damage_report": {...},
    "user_appeal": {...},
    "employee_info": {
      "name": "李四",
      "damage_assessment": "用户操作不当"
    },
    "status": "reviewing"
  }
}
```

### 9.21 处理申诉
```
PUT /api/merchant/appeals/:id/resolve
```
**请求体**:
```json
{
  "decision": "adjust",  // no_damage, adjust, confirm
  "adjust_amount": 200.00,  // 仅在 decision=adjust 时有效
  "comment": "经理判定琴弦为自然老化"
}
```

**decision 说明**:
- `no_damage`: 无损坏，取消赔款，直接生成退还事务，乐器在库状态
- `adjust`: 调整定损金额
- `confirm`: 确认原判（不调整）

**响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "refund_deposit": 5000.00,
    "status": "resolved"
  }
}
```

## 十、平台运营端

### 10.1 商家准入审核

**接口**: `POST /api/admin/merchants`

**请求 Body**:
```json
{
  "merchant_name": "北京音乐之家",
  "legal_person": "王五",
  "business_license": "image.jpg",
  "contact_phone": "13800000000",
  "deposit_amount": 50000
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "merchant_id": "merchant-001",
    "audit_status": "pending",
    "created_at": "2026-03-22T10:00:00Z"
  }
}
```

---

### 10.2 商家列表

**接口**: `GET /api/admin/merchants`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| status | string | pending, approved, rejected |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "merchant-001",
        "name": "北京音乐之家",
        "legal_person": "王五",
        "status": "approved",
        "created_at": "2026-03-22T10:00:00Z",
        "deposit_paid": true
      }
    ],
    "total": 15
  }
}
```

---

### 10.3 商家资质审核

**接口**: `PUT /api/admin/merchants/:id/audit`

**请求 Body**:
```json
{
  "status": "approved", // approved, rejected
  "remark": "资料齐全，符合要求"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "merchant_id": "merchant-001",
    "audit_status": "approved",
    "audited_at": "2026-03-23T09:00:00Z"
  }
}
```

---

### 10.4 权限管理 — 成员列表

**接口**: `GET /api/admin/users`

**守卫**: `RequireSysPerm(26)` (permission:manage)

**Query 参数**: `page`（默认 1）、`page_size`（默认 20，上限 100）。

**响应**（#2161 起为服务端分页形态；`total` 与 `list` 由同一 `FROM` 片段统计，口径一致）:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "user_id": "uuid",
        "name": "张三",
        "site_id": "site-uuid",
        "site_name": "朝阳店",
        "role_code": "admin",
        "role_name": "网点管理员",
        "cus_perm_codes": ["instrument:read", "instrument:update"]
      }
    ],
    "total": 1,
    "page": 1,
    "page_size": 20
  }
}
```

**`user_id` 取值域（#3179，强制）**: `user_id` 是**本地 `users.id`**，**不是** IAM `sub`/`iam_sub`。`site_members.user_id` 同样是本地 `users.id`；服务端解析成员所属用户时以 `users.id` 优先匹配，仅当本地 id 未命中时才回退按 `users.iam_sub` 匹配历史行（一个成员行只解析出一个用户，不会重复）。

因此 `user_id` 可直接作为下列端点的 `:id` 路径参数：
- `PUT /api/admin/users/:id/permissions`（§10.5）
- `PUT /api/admin/users/:id/roles`（§10.5.1）

> 反例（#3179 缺陷）：早期实现以 `users.iam_sub = site_members.user_id::text` 连接，`users.id != users.iam_sub` 的成员（自注册 / 历史 / pending 账号）因此不出现在列表里，管理员无法在 PC 上为其配置数据权限。禁止在任何调用点把本地 id 当作 IAM sub 使用（对应 IAM 侧主体一律取 `users.iam_sub`）。

### 10.5 权限管理 — 设置个人权限

**接口**: `PUT /api/admin/users/:id/permissions`

**守卫**: `RequireSysPerm(26)`

**请求 Body**:
```json
{
  "cus_perm_codes": ["instrument:read", "instrument:maintain"]
}
```

**验证规则**: 每个 code 必须 ⊆ 当前管理员的 cus_perm，不可授予自己没有的权限。

**IAM 主体与组织（#3178）**: 写入 IAM 客户权限位时，**主体**取目标成员的 `users.iam_sub`（历史行路径参数已是 `iam_sub` 时原样使用），**组织**取该成员的归属/登录组织（`users.org_id`，缺失时按 `site_members → sites.org_id` 派生）。本地 `site_members.cus_perm_codes` 仍按本地 `users.id` 更新；归属无法解析时返回 `400/40002`，不得把调用者的组织或 nil UUID 发给 IAM（写到调用者组织或 `role=member` 影子关系上会 `404` 或静默无效）。

**响应**:
```json
{
  "code": 20000,
  "message": "permissions updated, will take effect on next login"
}
```

### 10.5.1 权限管理 — 设置成员角色

**接口**: `PUT /api/admin/users/:id/roles`

**守卫**: `RequireSysPerm(26)`

**请求 Body**:
```json
{
  "role_code": "repair_technician"
}
```

**响应**:
```json
{
  "code": 20000,
  "message": "role updated, will take effect on next login"
}
```

**pending 账号顺延（#2816）**: 目标账号在 IAM 侧仍是 `pending`（邀请未激活、无 active 关系）时，`update-role` 必然 `404`。服务端据此**顺延**：仍返回 `20000`（不再 `500`），`message` 文案不变，新增 `data = {role_code, deferred_roles[{user_id, template_code, reason=pending_activation}]}`（`user_id` = 本地 `users.id`）；本地 `site_members.role/roles` 照常更新。IAM 明确 `active` 时行为不变（`update-role` 失败仍 `500` fail-fast）；IAM 用户详情不可判定时打 WARN 并沿用既有写路径（不得把未知当 pending 顺延）。

### 10.5.2 权限管理 — 角色列表

**接口**: `GET /api/admin/roles`

**守卫**: `RequireSysPerm(26)`

**响应**:
```json
{
  "code": 20000,
  "data": [
    {
      "id": "uuid",
      "name": "商户管理员",
      "code": "owner",
      "cus_perm_codes": ["instrument:create", "instrument:read", "instrument:update", "instrument:delete", "instrument:price", "instrument:maintain", "order:create", "order:read", "order:update", "order:cancel"],
      "is_system": true,
      "permission_count": 10
    }
  ]
}
```

### 10.5.3 权限管理 — 创建角色

**接口**: `POST /api/admin/roles`

**守卫**: `RequireSysPerm(26)` + 商户管理员

**请求 Body**:
```json
{
  "name": "库管员",
  "code": "warehouse_keeper",
  "cus_perm_codes": ["instrument:read", "instrument:update"]
}
```

**响应**:
```json
{
  "code": 20000,
  "message": "role created",
  "data": { "id": "uuid" }
}
```

### 10.5.4 权限管理 — 更新角色

**接口**: `PUT /api/admin/roles/:id`

**守卫**: `RequireSysPerm(26)` + 商户管理员

**请求 Body**:
```json
{
  "cus_perm_codes": ["instrument:read", "instrument:price", "order:read"]
}
```

### 10.5.5 权限管理 — 删除角色

**接口**: `DELETE /api/admin/roles/:id`

**守卫**: `RequireSysPerm(26)` + 商户管理员

**约束**: 系统角色不可删除；有成员使用的角色不可删除（需先重新分配）

---

### 10.6 定价矩阵

**接口**: `GET /api/admin/pricing-matrix`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "matrix": {
      "piano": {
        "entry": {
          "monthly_rent": 300,
          "deposit": 2000,
          "discount_12months": 0.95
        },
        "professional": {
          "monthly_rent": 800,
          "deposit": 5000,
          "discount_12months": 0.95
        },
        "master": {
          "monthly_rent": 2000,
          "deposit": 10000,
          "discount_12months": 0.90
        }
      }
    }
  }
}
```

---

### 10.7 更新定价矩阵

**接口**: `PUT /api/admin/pricing-matrix`

**请求 Body**:
```json
{
  "category": "piano",
  "level": "professional",
  "monthly_rent": 850,
  "deposit": 5500
}
```

---

### 10.8 维保服务包配置

**接口**: `GET /api/admin/maintenance-packages`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "packages": {
      "entry": {
        "name": "基础服务包",
        "services": ["基础清洁", "免费调音 1 次/年"]
      },
      "professional": {
        "name": "标准服务包",
        "services": ["深度清洁", "免费调音 2 次/年", "免费维修"]
      },
      "master": {
        "name": "尊享服务包",
        "services": ["专家精调", "无限次调音", "免费维修", "上门保养"]
      }
    }
  }
}
```

---

### 10.9 更新服务包

**接口**: `PUT /api/admin/maintenance-packages`

**请求 Body**:
```json
{
  "level": "professional",
  "services": [
    "深度清洁",
    "免费调音 2 次/年",
    "免费维修",
    "新增服务项"
  ]
}
```

---

### 10.10 强制触发所有权转移

**接口**: `POST /api/admin/ownership/trigger`

**请求 Body**:
```json
{
  "order_id": "order-001",
  "approve": true
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "transfer_completed": true,
    "certificate_generated": true
  }
}
```

---

### 10.11 全局结算

**接口**: `GET /api/admin/settlements`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| period | string | 结算周期: weekly, monthly |
| status | string | pending, completed |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "settlement_id": "stl-001",
        "merchant_id": "merchant-001",
        "merchant_name": "北京音乐之家",
        "period": "2026-03",
        "total_revenue": 50000,
        "commission_rate": 0.15,
        "commission_amount": 7500,
        "settlement_amount": 42500,
        "status": "pending"
      }
    ],
    "total": 15
  }
}
```

---

### 10.12 结算确认

**接口**: `PUT /api/admin/settlements/:id`

**请求 Body**:
```json
{
  "status": "completed",
  "payment_transaction_id": "txn-001"
}
```

---

### 10.13 押金监管

**接口**: `GET /api/admin/deposits`

**请求参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| status | string | frozen, released, deducted |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "deposit_id": "dep-001",
        "order_id": "order-001",
        "user_name": "张三",
        "amount": 5000,
        "status": "frozen",
        "frozen_at": "2026-03-21",
        "reason": "标准押金"
      }
    ],
    "total": 120,
    "summary": {
      "total_frozen": 600000,
      "total_released": 450000,
      "total_deducted": 15000
    }
  }
}
```

---

### 10.14 押金处理

**接口**: `PUT /api/admin/deposits/:id`

**请求 Body**:
```json
{
  "action": "release", // release, deduct
  "amount": 5000,
  "reason": "租约正常结束"
}
```

**响应**:
```json
{
  "code": 20000,
  "data": {
    "deposit_id": "dep-001",
    "action": "release",
    "processed_at": "2026-03-22T10:00:00Z"
  }
}
```

---

### 10.15 资产流转轨迹

**接口**: `GET /api/admin/assets/:id/trail`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "asset_id": "asset-001",
    "sn": "SN-2024-0001",
    "timeline": [
      {
        "event": "入库",
        "date": "2024-01-15",
        "location": "北京总仓",
        "description": "采购入库"
      },
      {
        "event": "租赁",
        "date": "2026-03-21",
        "location": "北京朝阳店",
        "description": "租给用户张三"
      },
      {
        "event": "维保",
        "date": "2026-08-10",
        "location": "北京朝阳店",
        "description": "琴弦松动维修"
      }
    ]
  }
}
```

---

### 10.16 统计大屏

**接口**: `GET /api/admin/dashboard`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "overview": {
      "total_assets": 1500,
      "total_value": 30000000,
      "rental_rate": 85.3, // 在租率 %
      "total_revenue": 2500000
    },
    "by_category": {
      "piano": {
        "total": 500,
        "renting": 420,
        "revenue": 1200000
      }
    },
    "transfer_stats": {
      "total_transferred": 120,
      "conversion_rate": 8.0 // 转售转化率 %
    }
  }
}
```

---

### 10.17 仪表盘

### 10.17.1 获取统计数据
```
GET /api/admin/dashboard/stats
```

### 10.17.2 获取即将到期列表
```
GET /api/admin/dashboard/near-transfers
```


### 10.18 人员管理

#### 10.18.0 人员列表（三视图，角色感知，#2065）

**接口**: `GET /api/admin/personnel`

**权限**: `sys_perm bit 16 (user:list)`（路由守卫）+ 业务角色分流：

| businessRole | 可见范围 |
|---|---|
| merchant_admin | 本商户全员 = 各网点成员 ∪ **商户直属员工**（`merchant_members.role ∈ {merchant_admin, merchant_staff, repair_technician}`）∪ **维修师傅**（`technician_profiles`）；直属/师傅行 site_name=「直属商户」、师傅 position=「维修师傅」。**#2747 直属白名单**：`merchant_members.role` 上的 `member` / `site_member` / `site_admin` 是「商户能统计本商户 + 下属网点全部人员」的**统计影子**，不代表权限、**不算员工**——既不进列表也**不进 `direct=true`**，by-id 同口径不可见（判定单点 `services.IsDirectMerchantRole`）。**归属锚定 membership**：由 `site_members→sites.tenant_id` / `merchant_members.tenant_id` / `technician_profiles.tenant_id` 决定，users 按 id 取回（**不按 `users.tenant_id` 过滤**——本地缓存该列不可靠） |
| site_admin | **本网点（组织域）全部成员**：`JOIN sites s ON s.id = sm.site_id WHERE s.org_id = JWT oid`；不含维修师傅。JWT `oid` 是**网点自身的 IAM 组织 ID**（`sites.org_id`），与 `site_members.site_id`（`sites.id`）**不是同一域**（#2508）。一个组织下有多个站点时返回**该组织全部站点**成员，**不递归**子网点（`sites.parent_id`） |
| system_admin | **平台员工**（根组织 users，role∈staff/namespace_admin/sys_admin）∪ **中转网点成员**（`site_members.site_id → sites`，且 `sites.type='transit'` **且** `sites.tenant_id = 平台租户`；平台租户=JWT `tid`，为空回落 `oid`）；平台员工无网点归属时 site_name=「平台」 |
| 其他（customer 等） | `40303` |

**中转网点的组织域（#2552 / #2547 D2）**: 中转网点持有**自己的** `branch` 子组织（`sites.org_id`，父组织 = 命名空间主组织 `is_primary`，无 owner），成员的 IAM 绑定/角色/解绑目标 = 该组织；而 `sites.tenant_id` 仍是平台租户。两列不同域，**禁止互相替代**：
- **术语对照**：IAM 侧语义为 `kind=branch`（组织类型）；`POST /api/v1/namespaces/{ns}/organizations` 的请求字段名是 `type`，取值 `branch`（`CreateOrganizationRequest.Type`，`json:"type,omitempty"`）。同一概念的两个名字，勿引入第三种写法。
- 成员行的本地租户列（`site_members.tenant_id` / 新建用户的 `users.tenant_id`）必须是**平台租户**（唯一键含 tenant，写成组织 ID 会让幂等判定失配 → 重复成员行）；
- 中转成员判据用 `sites.tenant_id`（站点维度），**不用** `sites.org_id`（否则网点一旦有了子组织，既有成员会从系统视图/详情消失）。

**Query**: `page`（默认 1）、`page_size`（默认 20，≤100）、`name`（姓名 ILIKE；页面搜索表单参数）、`site_id`（**merchant 视图**按网点过滤成员，师傅/直属员工不属网点故排除；**site_admin 视图亦生效**，语义为「与本组织求交」——跨组织站点 ID 得到空集，不报错、不泄漏）、`direct`（**merchant 视图**：`true`=只看**直属员工**（`merchant_members.role ∈ {merchant_admin, merchant_staff, repair_technician}`，影子角色 `member`/`site_member`/`site_admin` 不计入，见 #2747）+ 维修师傅；与 `site_id` 同传时 **direct 优先**）、`search`（name/phone/email ILIKE，通用口径；name 优先）

**ID 域（#2508）**: `sites.org_id`（= JWT `oid`，组织 ID）与 `sites.id`（= `site_members.site_id`，本地主键）是两列不同域，生产上恒不相等。凡按组织隔离的查询必须 `JOIN sites` 用 `s.org_id`；把 `oid` 直接当 `site_id` 比较会恒返回 0 行且无报错（静默空列表）。

**响应行**: `{id, user_id, name, phone, email, position, role, status, iam_sub, site_id, site_name, is_technician, bio, avatar, attribution_missing}`（#2073 增 `bio`/`avatar`；#2526 增 `attribution_missing`——`users.tenant_id`/`org_id` 为空或 nil UUID 时 `true`，PC 在「所属网点」列显示「归属缺失」标签）
（一行一人；多网点归属时 `site_name` 逗号聚合；`id`/`user_id` 同值，兼容既有行操作）

**排序**（#2072）：按 `users.created_at DESC`（**新建用户置顶**；此前无 ORDER BY，行序不稳定致新建用户不在当前页）。

**隔离**: 商户/网点视图均有 tenant/org WHERE 强制（#688 纪律）；跨商户/跨网点不可见。site 视图解析出 0 名成员时返回空列表 **并记 `WARN` 日志**（含 org），使「恒空」可被巡检发现（#2427 D3 / #2508 B5）；查询失败返回 `50000`，不得以空列表代替。

#### 10.18.1 创建用户

**接口**: `POST /api/users`

**权限**: `sys_perm bit 17 (user:create)`

**请求 Body**:
```json
{
  "name": "张三",
  "phone": "13800000000",
  "email": "zhangsan@example.com",
  "username": "zhangsan",
  "position": "销售",
  "site_id": "uuid-here",
  "role": "site_member",
  "password": "MyPwd123",
  "auto_generate": false,
  "force_password_change": true
}
```

**参数说明**:

| 参数 | 类型 | 必填 | 说明 |
|------|------|------|------|
| name | string | 是 | 姓名 |
| phone | string | 否 | 手机号（**#2366 D3 起可选**；后台创建仅 username 必填） |
| email | string | 否 | 邮箱（选填；无邮箱时无法自助找回密码） |
| username | string | 是 | 登录用户名（IAM namespace 内唯一）；**后台创建必填**（#2366 D3），不再回退 email 作为登录名 |
| **user_type** | string | 否 | **#2068**：`site_staff`(缺省) \| `repair_technician` \| `merchant_direct`；决定归属与是否一并建档案/关系 |
| **bio** | string | 否 | **#2068/#2073**：简介（富文本 HTML）——**全类型**落 `users.bio`；`repair_technician` 另**双写** `technician_profiles.bio` |
| position | string | 否 | 职位 |
| site_id | string | 否 | 归属网点 ID |
| role | string | 否 | 角色：site_member / site_admin（**网点域**，`#2849`）。技师为**商户级**角色：必须用 `user_type=repair_technician`（绑定商户根组织）；`site_staff` + `repair_technician` → `400 40002` |
| password | string | 否 | 管理员设置的初始密码（8位+大写+小写+数字） |
| auto_generate | bool | 否 | 自动生成密码（true时忽略 password 字段） |
| force_password_change | bool | 否 | 首次登录强制修改密码 |

**#2068 用户类型与合并创建（单事务）**：

| user_type | 归属 | 同事务创建 |
|-----------|------|-----------|
| `site_staff`（缺省，既有行为） | 网点（`site_id` 必填） | `site_members` |
| `repair_technician` | **直属商户**（绑定商户根组织，忽略 `site_id`） | `technician_profiles`（含 `bio`；响应返回 `technician_profile_id` 供照片上传） |
| `merchant_direct` | **直属商户** | `merchant_members` |

**#2849 网点域禁止技师（修复目标口径）**: 技师是**商户级**角色（`D1/D4`）。网点域写入 `repair_technician`（`POST /users` 的 `site_staff`、`POST /sites/:id/members`、`PUT /sites/:id/members/:uid`、`POST /sites/:id/members/apply`、`POST /sites/:id/invites/send`、`POST /user/accept-invite`、`POST /user/invitations/:id/accept`，以及 IAM `user.activated` 回调命中网点级技师邀请）一律 `400` + `40002`（文案「维修师傅为商户级角色，请由商户管理员创建」），且**不调用 IAM、不写 `site_members`、邀请保持 `pending`**。商户级技师（`user_type=repair_technician` 或 `POST /admin/merchants/:id/invites` 的 `kind=repair_technician`，`site_id IS NULL`）保持放行。**#3276（Owner 裁定 A）**：该 `kind` 保留并由 PC 入口接线——三处邀请发送点（直属成员管理弹窗、人员管理创建员工撞库确认框、商户详情「添加管理员」跨租户分支）都必须让管理员显式选择「邀请身份」，提交 `merchant_staff` 或 `repair_technician`；前端白名单唯一 owner 为 `frontend-pc/src/utils/inviteKind.js`（未知 kind 不得由前端发出），接受侧按 `kind` 分写（`backend/handlers/staff_invite.go::ensureMerchantInviteRows`）：`merchant_staff` → `merchant_members(role=merchant_staff)`；`repair_technician` → `technician_profiles(active)`，**不写** `merchant_members`（`#3258` D-3：技师不必然是员工，`staff_invite.go` 该分支建档案后直接 `return nil`）。

- 本地落库（users + 归属记录）**单事务**；失败回滚 IAM 侧（Unbind + DeleteUser），消除「建了用户但档案失败」半态
- **唯一性冲突**（phone/email/username）：
  - 本地预检（同租户）：`409 40900` + `data:[{id,name,phone,email,...}]`（candidates）；前端据此前置提示/发送邀请通知（#2052）
  - IAM 创建冲突（namespace 级）：`409 40910/40911/40913/40914` + `data:{conflict_field, conflict_value}`；`40911`=用户名（username）、`40913`=手机号（phone）、`40914`=邮箱（email），未识别字段回退 `40910`（#2290）。`username` 必填（#2366 D3），不再以 email 回退。

**归属范围前置校验（#2766）**：

- **绑定目标组织**由 `user_type` 派生：`site_staff` → 网点组织（`sites.org_id`，为空回退 JWT tenant）；`merchant_direct` / `repair_technician` → **商户根组织**（`merchants.org_id`，无法解析时回退 JWT tenant）。
- 目标组织必须 ∈ 操作者的**可见组织**（`middleware.GetVisibleOrgIDs`：`system_admin`/`platform_staff` 为平台级不受限；`site_member` = `oid`；其余 = `oid + 子孙`）。该集合与 IAM `BindUser` 的可见性过滤**同源**，因此前置放行与绑定成功不会分叉。
- **越界**（目标组织不在可见组织内）→ `403` + code `40301` + 固定中文（按 `user_type` 三条：商户直属员工 / 维修师傅 / 网点员工），并且**在创建 IAM 账号之前拦截**——越界请求不在 IAM 留下账号（不产生孤儿、不占用邮箱/手机号）。依据：预生产 #2766（网点管理员创建商户直属员工 → IAM 404 → 500 + 孤儿）。
- **绑定失败**（越界以外的上游失败：404/5xx 等）仍返回 `500`，`message` 固定为中文「创建员工失败：未能加入目标组织，请联系系统管理员核对 IAM 组织关系」，IAM 原始错误只进服务端日志（不得外溢英文技术串）。`data.orphan` / `data.iam_user_id` 标记与 `create_user_orphan` 日志保持不变（#2369 契约）。

**业务角色门控（#2934，Owner 裁定）**：

- **判据唯一**：`middleware.GetBusinessRole(ctx) == site_admin`（不新增 `sys_perm` 位、不改 IAM）。路由层 `RequireRole("ADMIN", ...)` 与 `sys_perm bit17` 对 `site_admin` 都放行，因此**以 handler 内的业务角色判定为准**。
- `site_admin` 调下列端点 → `403` + code `40301` + 固定中文「仅商户管理员可创建/邀请，请提交申请」+ `data.need_apply=true`，且**在任何 IAM 调用之前**拦截（不产生 active 孤儿、不占用手机号/邮箱）：

| 端点 | 说明 |
|------|------|
| `POST /api/users` | 直接创建员工/维修师/商户直属员工（`user_type` 任意取值均拒） |
| `POST /api/admin/bulk-import/accounts` | 批量导入账户（`dry_run=true` 同样 403，避免「试运行通过、正式必失败」） |
| `POST /api/sites/:id/invites/send` | 网点直发邀请（O-06「邀请一律由商户管理员发出」） |
| `POST /api/iam/users` | IAM 直建账户 + 本地用户（#2958）。门控比前三条更严：除 `site_admin` 外，**缺 `sys_perm user:create`(bit17) 的角色也拒绝**（含 `site_member` 的 `sys_perm==0` legacy 直通面）；同样 `403` + `40301` + 固定中文 + `need_apply`，且在 IAM 调用之前 |
| `PUT /api/iam/users/:id` | 改 name/email/phone/**password**（#2971）。`site_admin` 一律拒；其余角色缺 `sys_perm user:update`(bit18) 拒（位图缺失 = 拒绝）；`system_admin`/`platform_staff` 豁免。`403` + `40301` + 固定中文「仅商户管理员可操作用户账户，请提交申请」+ `need_apply`，拒绝早于 IAM 调用；`tid==""` → `401` |
| `GET /api/iam/users/search`、`GET /api/iam/users/lookup` | IAM 账户检索（#2971）。仅 `merchant_admin` + 系统级角色；`site_admin`/`site_member`/`customer` → `403` + `40301` + 固定中文 + `need_apply`，拒绝早于 IAM 调用 / DB 读取；`search` 结果集另按 `GetVisibleOrgIDs` 过滤（禁止跨租户枚举 PII） |

- `POST /api/sites/:id/members` 的门控**保持** #2114 既有口径（本单只加回归用例，不改语义）：
  - `new_users`（P3 建号）→ `403` + code **`40311`** + `data.need_apply=true`（不是 40301：这是「需申请」而非「角色禁止」）；
  - `user_ids`（P1：已是本商户成员）→ 允许直接绑定（`201`）；非本商户成员 → `40311`。
- `merchant_admin` / `system_admin` / `platform_staff` / 未知角色不受本门控影响（既有 #2766 可见组织守卫继续作为纵深防御）。

**网点管理员成员入口（v2）**：先 `POST /api/sites/:id/members/lookup`，再 `POST /api/sites/:id/members/apply`（create/invite 按 lookup 分流）；默认 `pending_approval`，由商户管理员经 `POST /api/admin/invites/:id/approve` 审批；授予 `member:add` 后可免审批直接 `pending_activation`/`pending`。

**密码设置场景**:

| 场景 | password | auto_generate | 说明 |
|------|----------|---------------|------|
| 手动设密 | 提供 | false | 用户直接激活，无确认邮件 |
| 自动生成 | 空 | true | 后端返回 initial_password |
| 兼容旧流程 | 空 | false | IAM 发送确认邮件 |

**角色默认值逻辑**：
- 未传 `role` 时，若指定了 `site_id`，查询该网点已有成员数：
  - **第一个成员** → `site_admin`（网点管理员）
  - **后续成员** → `site_member`（网点员工）
- 未传 `role` 且未指定 `site_id` → `site_member`

**约束**：
- 本地预检 `phone`、`email`、`username` 仅在同租户内唯一，冲突返回 `40900`
- IAM 登录名（`username`）、邮箱、手机号为 **namespace 级唯一**；IAM 创建时冲突返回 `40910`/`40911`/`40913`/`40914`（见上）
- 只有 `site_admin`/`merchant_admin` 可以创建 `site_admin` 角色
- **归属范围**（#2766）：绑定目标组织必须 ∈ 操作者可见组织（见上「归属范围前置校验」），越界 → `403 / 40301` + 固定中文，且在创建 IAM 账号之前拦截（不产生孤儿）
- 创建用户后自动在 IAM 侧绑定组织、设置权限位图、分配角色模板；**邀请模式创建的是 pending 账号**，bind 只入队 → 角色模板分配**顺延**（见下方 `deferred_roles`，口径同 §成员创建端点）

**响应**:
```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "id": "uuid",
    "username": "zhangsan",
    "name": "张三",
    "phone": "13800000000",
    "email": "zhangsan@example.com",
    "position": "销售",
    "created_at": "2026-01-01T00:00:00Z",
    "updated_at": "2026-01-01T00:00:00Z",
    "initial_password": "aB3xK9mQ2pL7"
  }
}
```

> `initial_password` 仅在 `auto_generate=true` 时返回，展示一次后应丢弃。

**响应 `data.deferred_roles[]`**（#2800；`{user_id, template_code, reason}`）：`user_id` = 本地 `users.id`，`reason` 恒为 `pending_activation`；形状与三个成员创建端点（`POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members`、`POST /api/admin/merchants/:id/members`）**逐字段一致**。

```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "id": "uuid",
    "username": "invited",
    "deferred_roles": [
      {"user_id": "uuid", "template_code": "site_member", "reason": "pending_activation"}
    ]
  }
}
```

> 邀请模式（无 `password`、无 `auto_generate`、有 `email`）创建的是 **pending** 账号：IAM bind 只入队（`user_task_queues`），组织关系尚未建立，此时分配角色模板必然 `404 user not found in organization`。服务端因此**顺延**该用户的角色分配并记 `deferred_roles` + WARN 日志，账号激活（关系建立）后由 IAM 关系恢复补齐；`role_errors` **只保留真实失败**，不得把账号状态造成的 404 报成「权限分配失败」；本地 `users.status` 取 IAM 真值（`pending`）。
>
> 直接激活模式（`auto_generate=true` 或显式 `password`）bind 会立即建关系，照常分配角色模板，**不返回** `deferred_roles`。

---

#### 10.18.2 修改个人密码

**接口**: `POST /api/user/change-password`

**权限**: 登录即可（自服务）

**说明**: 当前登录用户直接修改密码（无需邮件确认）。成功后清除 `force_password_change` 标志。

**请求 Body**:
```json
{
  "new_password": "NewPwd123"
}
```

**参数说明**:

| 参数 | 类型 | 必填 | 说明 |
|------|------|------|------|
| new_password | string | 是 | 新密码（8位+大写+小写+数字） |

**频率限制**: 同用户每 5 分钟最多 3 次。

**响应**:
```json
{
  "code": 20000,
  "message": "密码修改成功"
}
```

---

#### 10.18.3 重置个人密码

**接口**: `POST /api/user/reset-password`

**说明**: 当前登录用户请求发送密码重置邮件。后端代理转发到 beaconiam 的 `POST /api/v1/users/reset-password`。

**权限**: 已登录用户（从 JWT 获取 `iam_sub`）

**频率限制**: 每用户每 30 分钟最多 3 次，超出返回 `42900`

**请求 Body**: 无（空请求体）

**成功响应**:
```json
{
  "code": 20000,
  "message": "密码重置邮件已发送至 z***@example.com，请查收",
  "data": {
    "email_masked": "z***@example.com",
    "expires_in_minutes": 60
  }
}
```

**错误响应**:
| HTTP 状态码 | code | message |
|-------------|------|---------|
| 400 | 40001 | 您的账户未绑定邮箱，请联系管理员 |
| 429 | 42900 | 操作过于频繁，请 30 分钟后再试 |
| 500 | 50002 | 邮件发送失败，请稍后重试 |

---

#### 10.18.4 批量导入用户

**接口**: `POST /api/admin/bulk-import/accounts`

**权限**: `sys_perm bit 17 (user:create)`

**Content-Type**: `multipart/form-data`

**表单字段**:

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| file | file | 是 | CSV 文件 |
| skip_activation | bool | 否 | 跳过邮箱激活（默认 false） |

**查询参数**:
- `skip_activation=true`：自动生成密码，IAM 发送通知邮件，用户直接激活
- `skip_activation=false`（默认）：用户为 pending 状态，需邮箱确认

**CSV 格式**:
```csv
username,name,email,phone,site,role
zhangsan,张三,zhangsan@example.com,13800000000,朝阳网点,site_member
```

**IAM 关系角色（#2540 / #3257）**: `role` 列先经 `services.ToIAMRole` 映射、再由写入口 `services.ResolveIAMRelationRole` 做**唯一** fail-closed 校验后写入 IAM 组织关系。写侧白名单**恰好 4 个**值：`OWNER` / `ADMIN` / `STAFF` / `member`。映射口径：`merchant_admin`→`OWNER`、`site_admin`→`ADMIN`、`site_member`/`merchant_staff`→`STAFF`；**技师身份只写 `functional_roles` 的 `repair_technician`，关系角色取 `STAFF`**（`member` 会归零 `cus_perm` 并跳过登录上下文，维修链路因此 404）；`repair_technician`/`member`/`merchant_member`/`user`/空值等成员级业务码同样映射为 `STAFF`。**非白名单值不再静默回落 `STAFF`**：映射层对未知码（`tenant_admin`、`organization_admin`、小写 `staff` 等）返回空串，写入口返回 `ErrInvalidIAMRelationRole`，该行导入失败并记录 `Reason: IAM bind failed: invalid iam relation role: "<role>"`，同时回滚已建 IAM 用户。存量 `user_org_relations.role` 为技师取值的历史行仅作**读兼容**（`role_derive` 仍识别），写侧不再产生。**#2849**：技师的关系行只出现在**商户根组织**（网点域写入/邀请被 `400`+`40002` 拒绝）；导入侧同样不得借网点 `role` 制造网点级技师。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "summary": { "total": 2, "created": 2, "failed": 0 },
    "details": [
      { "row": 1, "key": "zhangsan@example.com", "action": "created" }
    ]
  }
}
```

---

#### 10.18.5 预览批量导入

**接口**: `POST /api/admin/bulk-import/accounts?dry_run=true`

**说明**: 预览解析结果，不实际创建用户。支持 `skip_activation` 参数。

#### 10.18.6 员工详情 / 保存 / 激活的可见性口径（#2526）

**接口**: `GET /api/admin/staff/:id`、`PUT /api/users/:id`、`POST /api/users/:id/activate`

**背景**: 人员列表以 membership 为权威（§10.18.0），但上述 by-id 动作曾按 `users.tenant_id = ?` 过滤，导致 `users.tenant_id`/`org_id` 为 nil UUID 的存量行「列表可见、点开 404」（生产样本 `linwx1978@163.com`）。三者现共用同一判定。

**可见性判定（唯一口径）**:

```
可见 = 列表 membership 口径 ∪（旧 tenant/org 口径 ∧ 非顾客角色 lower(users.role) ∉ {"", "user"}）
```

| businessRole | 判定 |
|---|---|
| merchant_admin | `site_members→sites.tenant_id = tid`（active）或 `merchant_members.tenant_id = tid`（active）或 `technician_profiles.tenant_id = tid`；否则 `users.tenant_id = tid` 且 `lower(role) ∉ {"", "user"}` |
| site_admin | `site_members→sites.org_id = oid`（active）；否则 `users.tenant_id = tid` + `org_id` 在可见组织内，且 `lower(role) ∉ {"", "user"}` |
| system_admin | `users.org_id = oid` 且 `lower(role) ∈ {staff, namespace_admin, sys_admin}`；或中转网点成员（`site_members.site_id → sites`，`sites.type='transit'` **且** `sites.tenant_id = 平台租户`，平台租户=`tid`，空回落 `oid`；**不使用** `sites.org_id`——中转网点持有自己的 `branch` 子组织，与平台租户不同域，#2552）；或 `tid` 非空时 `users.tenant_id = tid` |
| 其他 | 仅旧口径：`users.tenant_id = tid` + `org_id` 在可见组织内 |

**纯顾客**: `lower(users.role) ∈ {"", "user"}` 且无任何成员关系 → 一律 `404 40400`（不得通过 `users.tenant_id` 命中被当作员工打开，避免个人信息越权读取）。

**不可见 vs 不存在**: 两者对外都返回 `404 40400`（不泄漏存在性），仅在服务端日志区分（`WARN` 含 actor/businessRole/tid/oid/user_role/user_tid）。非 UUID 的 `:id` 视为不存在 → `404`。

**保存（PUT）**: 读路径与写路径同源——写库为显式作用域（`id + deleted_at IS NULL`，不按 `users.tenant_id` 过滤）并校验 `RowsAffected`；`0` 行 → `50000`（禁止「保存成功但没写」）。

**改主角色（#2703）**: 镜像基线 = 既有 `users.roles` ∪ `users.role` ∪ 各 membership 行的 `site_members.roles` ∪ 新角色，经 `services.FilterKnownRoleCodes`（仅 7 个规范码）+ `services.DeriveRoles`（唯一派生点）得 `role`（主角色）+ `roles`（集合）；不得因「存量镜像为空」只写新角色而丢掉既有功能角色。`site_members` 逐行**原位替换该行主角色**（`oldPrimary` 取该行 `role`，不是全局 `users.role`），该行其余角色保留（#2482 合并语义不变）。

**激活（POST）**: 可见性同源；`iam_sub` 已存在仍返回 `40001 user already activated`。

**`roles[]`（#2626 / #2703，员工详情响应）**: `GET /api/admin/staff/:id` 返回 `roles[]` = 功能角色多值集合，来源是**后端派生镜像**（`users.roles` = IAM `user_org_relations.role` + `functional_roles[]` 经 `backend/services/role_derive.go::DeriveRoles` 派生），页面不得自造、不得回落单值。存量 `roles` 为空数组时读侧按 `users.roles`（非空，权威）→ `site_members.roles`（active membership 并集，仅规范码）→ `users.role` → 主 membership `site_role` → `merchant_members.role` 顺序回退（`GetStaffUser.resolveStaffRoleSet`，**只读**，写侧禁止据此回写；顾客哨兵 `USER`/`customer` 不入集合）；`role`（单值）仅是派生主角色，供旧读路径兼容。

**`attribution_missing`（§10.18.0 响应行字段）**: `users.tenant_id` 或 `users.org_id` 为空/nil UUID 时为 `true`（三视图同源）。该标记仅表示本地归属未回填，不影响可见性与编辑；存量回填需 Owner 授权（#2527）。

#### 10.18.6.1 `PUT /api/users/:id` 的 `org_nickname`（#3301）

**接口**: `PUT /api/users/:id`（`SysPermUserUpdate`）、`GET /api/admin/staff/:id`（`SysPermUserList` 只读回显）

**入参（`PUT /api/users/:id` 请求体可选扩展）**:

| 字段 | 类型 | 规则 |
|---|---|---|
| `org_nickname` | string（可选） | 缺省/`null` = 不修改；`""` = 清除本商户组织昵称（展示回退个人姓名 `users.name`）；非空 = trim 后写入，最多 64 个字符（rune） |
| 校验失败 | — | HTTP `400`：`code=40002` + `error=org_nickname_too_long`（`组织昵称最多 64 个字符`）/ `error=org_nickname_invalid`（控制字符或纯空白）；调用方无商户租户上下文 → `code=40001` + `error=org_nickname_tenant_required`。禁止静默截断；400 时零写入 |

**作用域与写入口径**:

- 写入键 =（调用方 JWT `tid`，目标 `:id`），只写 `tenant_user_profiles`（唯一键 `(tenant_id, user_id)`，upsert / 空串删除），只影响本商户；同一用户在其他商户的昵称行互不覆盖。
- **不写** `users.name` / `users.nickname`；**不调 IAM**（`name` 仍是个人姓名，个人昵称仍是 `users.nickname`）；`PUT` 成功响应结构不变。
- 审计：action=`user.org_nickname_update`，resource_type=`user`，resource_id=目标用户，details 含 `tenant_id` / `target_user_id` / `from` / `to`（值相同为 no-op，不写行、不写审计）。
- 详情只读回显：`GET /api/admin/staff/:id` 的 `data` 新增 `org_nickname`（调用方租户下的组织昵称；未设返回空串），供编辑页回填；既有 `name` 仍是个人姓名。
- 展示优先级与顾客侧规则见 §1.8；顾客场合不得读取组织昵称（`docs/spec/ui/ui.md` §1.7）。

#### 10.18.6.2 `PUT /api/users/:id` 的 `roles`（维修师兼任，#3678）

**接口**: `PUT /api/users/:id`（`SysPermUserUpdate`）

**目的**: 支持商户级维修师傅兼任 `merchant_staff`（商户直属员工）或 `merchant_admin`（商户管理员），二者互斥；修改兼任角色时必须保留 `repair_technician`（能力权威 = IAM `user_org_relations.functional_roles[]`）。

**入参（可选扩展，与既有单值 `role` 互斥）**:

| 字段 | 类型 | 规则 |
|---|---|---|
| `roles` | string[]（可选） | nil = 未提交；`[]` = 显式空集合（非法）。仅目标为**既有维修师傅**时允许；合法集合恰为 `["repair_technician"]` / `["repair_technician","merchant_staff"]` / `["repair_technician","merchant_admin"]`（trim + 小写 + 去重保序） |
| `role` + `roles` 同时提交 | — | `400 40002`（`role 与 roles 不能同时提交`） |
| `roles` + `site_id` 同时提交 | — | `400 40002`（`维修师兼任角色不支持同时修改归属网点`） |
| 校验失败 | — | 全部在任何 IAM 调用 / DB 写入之前返回 `400 40002`（零写入）：空集合或缺 `repair_technician` → `维修师角色集合必须包含 repair_technician`；`merchant_staff` 与 `merchant_admin` 同时出现 → `商户直属员工与商户管理员不能同时兼任`；含 `site_admin`/`site_member` 或其它未知码 → `只允许维修师兼任商户直属员工或商户管理员`；目标非既有技师且无 `technician_profiles` 行 → `仅维修师傅支持配置兼任角色`；目标组织属网点域 → `400 40002` + `维修师傅为商户级角色，请由商户管理员创建`（复用 `services.IsSiteDomainOrg` 与 `services.SiteScopeTechnicianMessage`） |

**既有单值 `role` 通道保持不变**: 白名单仍为 `site_member` / `site_admin` / `merchant_staff` / `repair_technician`，单值 `role=merchant_admin` 仍返回 `403 40301` 且零 IAM 调用（#2375）；网点域写技师守卫不变（#2849）。

**写入语义（`roles` 路径）**:

- 本地镜像：`users.role` = `services.DeriveRoles(services.OrgLevelMerchant, "", desired).Primary`（admin 组合 = `merchant_admin`；staff 组合 / 纯技师 = `repair_technician`），`users.roles` = 同一派生结果 `All`（经 `setUserRolesMirror` 写 jsonb）。
- 关系角色映射（IAM 单 OWNER 不变量）：`merchant_admin` 兼任组合 → IAM 关系角色 **`ADMIN`**（`#2546 D2` 同源，不得向已有 OWNER 的商户授予第二个 OWNER）；目标当前关系角色已是 `OWNER` 时**保持 OWNER**（不降级）；staff 组合 / 纯技师 → `STAFF`；目标为 `OWNER` 且请求降级为非 admin 组合（本地集合变化）→ `400 40002` `负责人不能通过兼任角色降级，请先使用转让所有权`（零 IAM 写、零本地写）；本地镜像未变时按 no-op 跳过（不降级、不报错）。
- IAM 快照、漂移自愈与同步（`iam_sub` 非空且非 pending）：先读 `GetUserRelations` 取当前 org 关系快照；本地镜像未变时仍比较关系角色与功能角色集合（漂移判定：`merchant_staff`/`merchant_admin` 精确匹配，其它历史功能角色码忽略），发现漂移按 IAM 权威收敛并写审计（半同步存量自愈）；集合与 IAM 均一致时视为 no-op（不写角色、不调 IAM 写、不写审计）。同步顺序：① 关系角色不同则 `UpdateUserRoleInOrgWithToken` 写目标关系角色（admin 组合 → `ADMIN`，绝不写 `OWNER` 除非已是 `OWNER`）；② `services.AssignFunctionalRolesWithToken` 以合并语义写入 `desired`（始终含 `repair_technician`，切换兼任不覆盖维修师能力）；③ 仅对不再在 `desired` 中的旧兼任码 `merchant_staff` / `merchant_admin` 调 `services.RemoveFunctionalRoleWithToken` 逐码回收（**永不回收 `repair_technician`**，不动 `site_admin`/`site_member`/平台码）。
- IAM 失败语义（`roles` 通道）：快照读取或上述任一步写回失败 → 显式 `502` `code=50200` + 固定中文提示 `角色权限同步失败，未保存任何更改，请稍后重试`（不透传底层错误文案），**零本地写入、零审计、无 `data.role_errors`**；写回中途失败尽力补偿回滚到同步前 IAM 快照（恢复原关系角色、回收本次新增功能角色、恢复已回收的旧兼任码）。
- 单值 `role` 通道保持既有 `#2375 D3` 语义（IAM 失败进 `data.role_errors` 非阻断，仍返回 200）；`roles` 通道不产生 `data.role_errors`。
- pending 账号：`pendingActivationGuard` 命中时按 `desired` 每个码写入 `data.deferred_roles`（`reason=pending_activation`），不调 IAM、不写 `role_errors`；本地写仅当本地集合发生变化。
- 审计：`user.role_update`，details 含 `from` / `to` / `roles_from` / `roles_to`（本地变更与漂移自愈均写；`roles_to` = 完整派生集合）；no-op 不写。
- 该路径**不改** `site_members` / `merchant_members` 行（技师为商户级，不写 `merchant_members`，见 #3258 D-3）。

**读侧**: `GET /api/admin/staff/:id` 的 `roles[]` 即保存后的组合集合；登录上下文徽标 `role_badges`（`ADMIN + functional_roles[merchant_admin]` 归一为 `merchant_admin`，不追加 `site_admin`/「网点管理员」，固定展示序输出「维修师傅」「商户管理员」）与 `GET /api/site-members/me` 的 `repair_access`（组合身份 `tabs=["service","warranty"]`、`work_scopes=["all","mine","unassigned"]`、`service_scopes=["all","mine"]`、`can_claim=true`）随 IAM 当前组织关系角色 + 功能角色呈现（#3656 Rev3）。

#### 10.18.7 激活员工（IAM 关系角色与权限模板，#2540）

**接口**: `POST /api/users/:id/activate`

**说明**: 为已存在但 `iam_sub` 为空的本地员工行创建 IAM 用户、绑定组织关系并写入客户权限位。`iam_sub` 已存在时返回 `40001 user already activated`（幂等保护）。

**关系角色与权限模板（同源，唯一口径）**:

| 项 | 取值 |
|---|---|
| 业务角色模板 | 取自 `users.role`，须命中**员工级**白名单 `site_admin`/`site_member`/`merchant_staff`/`repair_technician`；平台级（`namespace_admin`/`sys_admin`）、`merchant_admin`、`customer`、空值、未知码 → legacy 兜底 `site_member`（Rev.3 D2：平台模板 + 员工关系角色属语义混搭） |
| IAM 关系角色 | `iamRole = services.ToIAMRole(roleTemplate)`（技师 → `STAFF`；`merchant_staff` 与成员级业务码 → `STAFF`；未知码返回空串），写入前由 `services.ResolveIAMRelationRole` 做**唯一** fail-closed 校验——写侧白名单**恰好 4 个**值 `OWNER` / `ADMIN` / `STAFF` / `member`，非规范值返回 `ErrInvalidIAMRelationRole` 且**不下发 IAM 请求**（不再静默回落 `STAFF`，调用点也不再自行兜底）。**技师身份只写 `functional_roles` 的 `repair_technician`，关系角色取 `STAFF`**——`member` 会归零 `cus_perm` 并跳过登录上下文，导致「接手/开始/完成维修」返回 404 |
| 客户权限位 | 与关系角色**同一个** `roleTemplate` 的 `CusPermCodes` 计算（`ComputeCusPermBitmapExt`）——不得硬编码 `site_member` |
| 功能角色模板 | 同样来自**同一个** `roleTemplate`：`AssignRoleTemplateToUserWithToken`（`role_ids=[roleTemplate]`，`org_id` = 绑定组织，namespace 取 JWT）。只写关系角色/权限位而不分配模板会使 `RoleTemplate.SysPermBits` 不落库、JWT `fn_roles` 为空 |

**为何强制同源（#2540 / #2467）**: 早期实现固定 `GetBusinessRole("site_member")` → IAM 关系角色被写成业务码 `user`（beaconiam 不识别 → 权限 None），且客户权限位硬编码 `site_member`；激活一个 `site_admin` 会得到「关系角色 user + 权限位按 site_member」的**实质降权**。

**失败补偿**: bind 失败 → purge IAM 用户；写权限位失败 → unbind + purge；本地 `iam_sub` 回写失败 → unbind + purge（不留半态）。


---

#### 10.18.8 批量重置密码分类与 IAM 归属推导（#2527）

**接口**: `POST /api/users/reset-password`、`PUT /api/users/:id`

**批量重置密码（分类不再静默）**

- 取行口径：`id IN ? AND deleted_at IS NULL`（显式作用域，**不**按 `users.tenant_id` 过滤——归属缺失行的该列是 nil UUID）
- 可见性：逐行复用 §10.18.6 的唯一判定；不可见行、请求里不存在的 id、缺少 `iam_sub` 的可见行都必须显式分类
- 无邮箱（#2389）：**可见集合**全部无邮箱 → `400 40002`；部分无邮箱 → 计入 `skipped_no_email`
- 响应示例：

```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "sent": 1,
    "skipped": 0,
    "skipped_no_email": [],
    "skipped_invisible": ["<uuid>"],
    "skipped_missing": []
  }
}
```

| 字段 | 语义 |
|---|---|
| `sent` | IAM 实际发送数（既有语义不变） |
| `skipped` | IAM 跳过数（既有语义不变） |
| `skipped_invisible` | 不在调用者可管理范围（§10.18.6 判定为不可见） |
| `skipped_missing` | 请求 id 不存在/已删除，或可见行缺少 `iam_sub` |
| `skipped_no_email` | 可见但未配置邮箱（#2389） |

任一分类非空时调用方必须向用户提示（PC 端 `resetPasswordSummary`），禁止以 `20000` 掩盖空操作。

**IAM 归属推导（`PUT /api/users/:id`，#3180 / #3207）**

- 归属权威是 **membership**：`site_members → sites.org_id`（`status='active'`，排序 `sites.created_at ASC, site_members.created_at ASC`——与调动主行 `primarySiteMemberForUser` **逐字同序**，#3207 D2）；其次 `merchant_members` 的**直属角色**行 → `tenant_id`（影子行 `member`/`site_member`/`site_admin` 不算归属），同样按 `created_at` 取最早一条。`users.org_id` 只是缓存。
- **作用域（#3207 D1）**：两段查询都以**当前请求租户**（`middleware.GetTenantID(ctx)`，即商户 org）为作用域——`site_members.tenant_id = <tid>`、`merchant_members.tenant_id = <tid>`。`ExplicitTenantScopeOnly` 只关闭自动作用域、不追加条件，因此过滤必须显式写。同一 user 可以是多个商户的成员（#2405 F1），**跨租户/跨商户的成员行不参与派生**，否则 unbind 会摘掉用户仍应保留的 IAM 组织关系（`user_org_relations` 是 N:N，不会自动清理）。
- **作用域缺失**（空串 / nil UUID）→ 直接「无归属」（`found=false`），**不得**退化成跨租户查询（fail-closed）。
- `effectiveOrgID`（激活 / 角色同步 / 技师域守卫使用）：作用域解析顺序 = 请求租户 `middleware.GetTenantID(ctx)` → `users.tenant_id` → 空串（**作用域只在这一处解析**，#3207 D3）；membership 派生命中 → 派生值；否则回退 `users.org_id`（非空且非 nil UUID）；否则空串，由调用方显式处理。
- 网点调动（`site_id` 非 nil UUID）与清空归属网点（`site_id` = nil UUID）**不使用缓存回退**，直接以 membership 判定（作用域 = handler 的请求租户）：
  - 无任何成员关系且账号已激活（`iam_sub` 非空）→ `400 40002`「账号归属缺失，请先补全成员关系」/「账号归属缺失，请先补全成员关系后再清空归属网点」，在**任何 IAM 调用之前**中止；
  - 无任何成员关系且 `iam_sub` 为空（未激活邀请行）→ 允许纯本地迁移，不产生 IAM 调用；
  - 有成员关系 → 用派生组织做 unbind/bind；`users.org_id` 与派生值不一致时记录 `attribution drift` WARN（membership wins）。
- 派生/回退结果**只用于 IAM 参数**，不回写 `users.org_id` / `users.tenant_id`（回填需 Owner 授权）。
- 角色变更：派生为空 → 本地更新照常成功，错误写入 `data.role_errors`（`account attribution missing`，非阻断，#2375 D3）。
- 任何情况下不得把 nil UUID 当作组织 ID 发给 IAM。

**pending 账号的角色顺延（`roleChanged` 分支，#2816）**

- 目标账号在 IAM 侧仍是 `pending`（邀请未激活）→ 组织关系未建立，`update-role` / 模板分配必然 `404`。
- 命中 → 响应 `data.deferred_roles[{user_id(本地 users.id), template_code, reason=pending_activation}]` + WARN，**不调用** `update-role`、**不调用**模板分配、**不写** `data.role_errors`；本地 `users.role/roles` 与域记录（`site_members` / `merchant_members`）照常更新。
- IAM 明确 `active` → 契约不变（失败进 `data.role_errors`，非阻断）；不可判定 → 打 WARN 后沿用既有路径（不得顺延）。

**邻居写路径（同根因入口，#2527 D7）**

| 接口 | 归属缺失（`users.org_id` 为空/nil UUID）时的行为 |
|---|---|
| `DELETE /api/users/batch` | 软删照常、IAM `DeleteUser` 照常；**跳过** `UnbindUserFromOrganization`（不把 nil UUID 当组织），该 id 计入响应 `data.skipped_no_attribution` |
| `POST /api/users/:id/activate` | 能在 membership 派生组织 → 用派生值绑定；派生为空 → `400 40002`「账号归属缺失，请先补全成员关系后再激活」，且在创建 IAM 用户**之前**中止（不留孤儿账号） |

---

#### 10.18.9 成员聚合视图（`GET /api/staff/members`，#2386 / #2391）

**接口**: `GET /api/staff/members`

只读聚合视图，人员管理页（`/staff`）的唯一列表数据源（#2391 D1）。无任何写路由。

**请求参数**:

| 参数 | 类型 | 说明 |
|---|---|---|
| `scope` | string | `direct`（默认）/ `all`；非法值 → `400 40001` |
| `identity` | string | `admin` / `staff` / `technician`（可选）；非法值 → `400 40001` |
| `site_id` | string | 网点筛选（`site_members.site_id`；维修师不属网点，故被排除） |
| `status` | string | `users.status` 精确筛选 |
| `keyword` | string | 姓名 / 用户名 / 邮箱 / 手机号模糊匹配 |
| `page` | int | 默认 `1` |
| `page_size` | int | 默认 `20`，上限 `maxPageSize` |

**响应**:

```json
{
  "code": 20000,
  "message": "success",
  "data": {
    "list": [
      {
        "user_id": "<uuid>",
        "username": "zhangsan",
        "name": "张三",
        "display_name": "东城店张三",
        "phone": "13800000000",
        "email": "zhangsan@example.com",
        "status": "active",
        "role": "merchant_staff",
        "merchant_role": "merchant_staff",
        "identities": ["merchant_admin", "site_admin", "repair_technician"],
        "sites": [{ "id": "<uuid>", "name": "东城网点", "roles": ["site_member"] }],
        "is_direct": true,
        "joined_at": "2026-11-01T00:00:00Z",
        "has_iam": true,
        "attribution_missing": false,
        "position": "店长"
      }
    ],
    "total": 1,
    "page": 1,
    "page_size": 20
  }
}
```

| 字段 | 语义 |
|---|---|
| `user_id` | `users.id`（页面 `rowKey`/行操作的键，前端适配为 `id`） |
| `name` | `users.name` 个人姓名（可写，编辑页回填/提交的权威来源） |
| `display_name` | 只读，工作场合展示名（#3778）：`services.ResolveDisplayName(user, orgNickname, services.AudienceStaff)` 解析结果 = 组织昵称 → 个人姓名 → 用户名；未设/清空组织昵称回退个人姓名，**不得回退个人昵称**；按请求商户租户（平台/系统管理员按行目标租户）从 `tenant_user_profiles` 批量解析，跨商户互不影响 |
| `merchant_role` | 直属角色码；非直属为 `null`。只认 `services.DirectMerchantRoles()`（`merchant_admin` / `merchant_staff` / `repair_technician`），`member` / `site_member` / `site_admin` 等影子行不算直属（#2747 / #2391 D6.1） |
| `identities` | 去重保序的身份码（直属角色 ∪ 网点角色 ∪ `users.role` ∪ 维修师档案） |
| `sites` | 网点归属（`id` / `name` / `roles`） |
| `is_direct` | 商户直属（含只有 `technician_profiles` 的商户级师傅，#2391 D6.2） |
| `has_iam` | `users.iam_sub <> ''`；`false` = 「未激活」（#2391 D5） |
| `attribution_missing` | `users.tenant_id` / `org_id` 为 nil UUID（#2526 存量数据标记，#2391 D5） |
| `position` | `users.position` 自由文本职位（#2391 D5） |

**口径**:

- `scope=direct` = 真直属（`merchant_members` 直属角色）∪ 启用中的商户级维修师（`technician_profiles.status='active'`）。
- `scope=all` = 真直属 ∪ 网点成员 ∪ 启用中的商户级维修师；网点角色（`site_admin` / `site_member`）的 `all` 收敛到本人所在网点。
- 可见性：`users.deleted_at IS NULL` 且 `users.status IN ('active','pending')`（与 `/api/admin/personnel` 同口径，#2391 D6.3）。
- **关联列表接口（`GET /api/staff`，#3778）**：`ListStaff` 返回的列表项同样追加只读 `display_name`（`services.ResolveDisplayName(..., services.AudienceStaff)`，按调用方租户 `tid` 批量解析 `tenant_user_profiles`；租户为空时回退个人姓名），`name` 保持 `users.name` 个人姓名；筛选/分页/排序/权限/可见性不变。
- 权限矩阵：

| 角色 | `scope=direct` | `scope=all` |
|---|---|---|
| 商户管理员 | 本商户直属 ∪ 本商户师傅 | 本商户直属 ∪ 本商户全部网点 ∪ 本商户师傅 |
| 网点管理员 / 网点员工 | 本人网点内、且为直属/师傅的行（通常为空） | 本人所在网点 |
| 平台管理员（`system_admin`） | 全量（只读） | 全量（只读） |
| 其它（顾客等） | `403 40300` | `403 40300` |

---


### 10.19 平台员工管理（#1795 T6）

**接口**: `GET/POST/PUT/DELETE /api/admin/platform-staff`（CRUD 平台员工绑定）

**说明**: 平台员工（PlatformStaff）角色绑定——具有用户查看/审核权限（SysPerm user 类），用于实名审核队列等平台级操作

**权限**: **仅系统管理员**（业务角色 system_admin，`SysPermUserUpdate` 等 user 类 sys_perm 且非商户/网点角色）；列表以操作员 oid 为组织过滤条件（#1897）

**角色识别**: 平台员工通过 IAM 绑定（user_org_relations + 角色模板），或由 `PLATFORM_ROOT_ORG_ID` 环境变量指定根组织下的成员识别（见 docs/spec/permissions.md）

**响应结构**: `{ code: 20000, data: { list: [...] } }`

---

## 十一、通用模块

### 11.1 文件上传

**接口**: `POST /api/common/upload`

**请求**: multipart/form-data

**响应**:
```json
{
  "code": 20000,
  "data": {
    "file_id": "file-001",
    "url": "https://cdn.example.com/uploads/image.jpg",
    "filename": "image.jpg",
    "size": 2048576
  }
}
```

---

### 11.2 地区数据

**接口**: `GET /api/common/regions`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "provinces": [
      {
        "code": "110000",
        "name": "北京市"
      }
    ],
    "cities": [
      {
        "code": "110100",
        "name": "北京市",
        "province_code": "110000"
      }
    ]
  }
}
```

---

## 十二、系统管理模块

### 12.1 客户端管理

**接口**: `GET /api/system/clients`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "clients": [
      {
        "client_id": "tuneloop-pc",
        "client_name": "PC Web Client",
        "redirect_uris": ["http://localhost:5554/callback"]
      }
    ]
  }
}
```

### 12.2 租户管理

**接口**: `GET /api/system/tenants`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "tenants": [
      {
        "tenant_id": "tenant-001",
        "tenant_name": "TuneLoop Primary",
        "org_count": 5
      }
    ]
  }
}
```

### 12.3 商户管理

#### 12.3.1 创建商户

**接口**: `POST /api/merchants`

**请求 Body**:
```json
{
  "name": "cadenza",
  "phone": "13800000000",
  "address": "北京市海淀区",
  "admin_name": "管理员姓名",
  "admin_email": "admin@example.com",
  "admin_phone": "13800000001",
  "merchant_type": "controlled",
  "transit_address": "中转库房地址",
  "transit_phone": "13911112222",
  "transit_contact_name": "中转联系人",
  "skip_activation": true
}
```

**字段说明**:

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| name | string | ✅ | 商户名，命名空间下唯一 |
| phone | string | | 联系电话 |
| address | string | | 地址 |
| admin_uid | string | | 已有用户 UUID（与 admin_name+admin_email 二选一） |
| admin_name | string | | 新管理员姓名（与 admin_uid 二选一） |
| admin_email | string | | 新管理员邮箱（与 admin_uid 二选一） |
| admin_phone | string | | 新管理员手机号 |
| merchant_type | string | | 商户类型：`full`（全权商户，默认）或 `controlled`（受控商户）。受控商户使用中转地址隔离消费者与商户直接联系 |
| transit_address | string | | 中转地址（受控商户必填） |
| transit_phone | string | | 中转电话（受控商户必填） |
| transit_contact_name | string | | 中转联系人（可选） |
| skip_activation | bool | | 跳过邮箱验证，管理员直接激活（默认 false）。`true` 时管理员无需确认邮件即可登录，响应中返回 `initial_password` |

**响应**:
```json
{
  "code": 20100,
  "data": {
    "id": "uuid",
    "name": "cadenza",
    "code": "cadenza",
    "iam_org_id": "uuid",
    "admin_uid": "uuid",
    "directly_added": ["uuid"],
    "callback_url": "https://example.com/api/iam/confirmation-callback",
    "iam_admin_id": "uuid",
    "initial_password": "AbCd1234XyZ",
    "deferred_roles": [
      {"user_id": "uuid", "template_code": "merchant_admin", "reason": "pending_activation"}
    ]
  }
}
```

**响应字段补充**:
| 字段 | 类型 | 说明 |
|------|------|------|
| initial_password | string | 仅在 `skip_activation=true` 时返回。管理员初始密码，请尽快通知管理员修改 |
| deferred_roles | array | **仅当管理员账号仍是 pending（邀请分支）时出现**。`[{user_id, template_code, reason}]`，`template_code` 恒为 `merchant_admin`、`reason` 恒为 `pending_activation`。表示角色模板分配被**顺延**（IAM bind 只入队，关系未建立），账号激活后由 IAM 关系恢复补齐。`user_id` 解析顺序见下 |

**pending 管理员与角色顺延（#2819）**：`skip_activation=false` + `admin_name`/`admin_email` 时，管理员经 IAM 建号流程创建为 **pending** 账号，IAM bind 只入队（`user_task_queues`），组织关系尚未建立 —— 此时分配 `merchant_admin` 模板必然 `404 user not found in organization`。服务端因此：

- **顺延**角色分配：不调用 assign，`WARN` 日志 + 响应 `data.deferred_roles`；
- `role_errors` **只保留真实失败**（列模板失败 / 分配真实失败），不得把账号状态造成的 404 报成「权限分配失败」；
- 本地 `users` 镜像的 `status` 取 IAM 真值（邀请分支为 `pending`，bind 入队同为 `pending`），不再无条件写 `active`；
- `deferred_roles[].user_id` 三段解析：① 本地镜像按 `id` 命中 ⇒ `users.id`；② 否则按 `iam_sub` 反查本地镜像 ⇒ 该行 `users.id`；③ 仍无镜像行（邀请刚建号，尚未登录/同步）⇒ 回退 IAM 用户 id（与响应 `admin_uid` 同源）。
- `skip_activation=true`（直接激活）bind 立即建关系 ⇒ 照常分配模板，**不返回** `deferred_roles`。
- 与「成员创建与角色变更：密码模式与 pending 角色顺延（#2366 / #2788 / #2800 / #2815）」为同一口径，`deferred_roles` 形状逐字段一致。

**客户端消费（#2841）**：

- `20100` 视为**成功**（PC 唯一谓词 `isBusinessSuccess(resp)`）：关闭/离开表单 → 进入商户详情 → 刷新列表 → 路由到 `/merchants`；
- `data.deferred_roles` 非空 → 提示「已添加，激活后自动分配权限」（`frontend-pc/src/utils/deferredRoles.js` 的 `pendingActivationNotice` 单一来源），**只能** `message.info`，不得用 warning/error（顺延不是失败）；页面不得自行解析 `deferred_roles` 字面量；
- `409` / `40900`（商户名重名等业务可纠正冲突）仍走表单内持久提示（`FormConflictAlert` + `setFormConflict`），不得变成成功提示；
- 真机/浏览器回评属部署侧 Follow-Up（#2841 D7），本契约不以此行作为验收依据。

**错误码**:
- `40002`: 商户名已存在
- `40001`: 请求参数错误
- `40900`: IAM 组织名称冲突

**失败原子性（#3318）**：

- 任何非 2xx（含 `50000`）都保证本次请求**没有**写入 `merchants` 行 —— 客户端不需要（也不应该）在 5xx 后假设"可能已创建"。
- 本地写单元 = `users` 管理员镜像（`org_id`/`tenant_id`/`role`/`roles`/`status`）+ `merchants` 插入，同一事务提交：任一失败整体回滚，不会出现"商户行已落库 + 报失败"或"镜像已改 + 商户行不存在"。
- IAM 侧（建组织 / bind / 角色模板分配）**不可回滚**（外部系统）：本地回滚后 IAM 可能已有同名组织、已入队 bind，重试依赖 IAM `name conflict` 补偿复用同名 `iam_org_id`。因此"首次失败 + 重试成功"是**受支持路径**（重试不会撞 `40002 商户名已存在`）。
- 非错误出口保持原语义：`tenants` upsert 失败与 `initSystemRoles` 失败仍只 WARN，不改变响应码，也不回滚 `merchants` 行。
- 前端在非 2xx 后应核对实际结果（列表/详情）再决定是否重试，不得把 5xx 直接当成"未创建"或"已创建"（#3319）。

**IAM 关系角色（#2540 D4，Owner 2026-11-26 裁定）**: 商户管理员绑定商户组织的 **`OWNER`**（唯一权威映射 `toIAMRole("merchant_admin")`，见 10.18.7）。审批确认路径（`ConfirmationSession`，`action_type=merchant_admin`）同样绑定 `OWNER`，不得使用字面量 `"admin"`/`"ADMIN"`：beaconiam 的 `POST /organizations`（建网点）、角色模板定义、命名空间操作用均要求 `PermissionOwner`，绑定 `ADMIN` 会使商户创建者**无法再创建网点**。

#### 12.3.2 商户列表

**接口**: `GET /api/merchants`

**查询参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| page | int | 页码 |
| pageSize | int | 每页数量 |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "name": "cadenza",
        "phone": "13800000000",
        "address": "北京市海淀区",
        "admin_uid": "uuid",
        "merchant_type": "full",
        "transit_address": "",
        "transit_phone": "",
        "status": "active",
        "created_at": "2026-05-18T04:49:55Z"
      }
    ],
    "total": 1
  }
}
```

#### 12.3.3 更新商户

**接口**: `PUT /api/merchants/:id`

**请求 Body**:
```json
{
  "name": "new-name",
  "phone": "13900000000",
  "address": "新地址",
  "merchant_type": "controlled",
  "transit_address": "新中转地址",
  "transit_phone": "13911112222",
  "transit_contact_name": "新联系人",
  "admin_uid": "new-owner-uuid"
}
```

**字段说明（#2546 所有权语义）**:

| 字段 | 类型 | 说明 |
|------|------|------|
| admin_uid | string \| null | **所有人（OWNER）** 用户 UUID。字段缺省 → 不变更所有权；提供且与当前所有人不同 → 走**转让所有权**（IAM `POST /organizations/:id/transfer-ownership`，原所有人自动降 ADMIN）；显式置空 / `null` / 全零 UUID → `40002`「所有人不能清空，只能转让所有权」 |

**错误码（admin_uid 分支）**:
- `40002`: 目标用户已是本商户所有人 / 目标用户缺少 IAM 账号 / 尝试清空所有人
- `40303`: 仅当前所有人可转让所有权（IAM 403）
- `40400`: 目标用户不是本商户的成员（IAM 404）
- `40900`: 该商户当前没有所有人（IAM 409，需走修复流程）
- `50200`: IAM 不可用/5xx（转让单事务失败，本地指针不变）

> **组合请求顺序（#2546 D15）**：普通字段（name/phone/address/merchant_type/transit_*）先以 `Updates` 落库，再执行所有权转让；禁止「转让后重载整行再 Save」（会把同请求的普通字段覆盖回旧值）。响应中的商户对象为更新后的重新读取快照，不再写库。

**响应**: 常规成功响应 `{ code: 20000, data: { ... } }`

> **注（#2459）**: **IAM `organizations.name` 是商户名的权威源**，`merchants.name` 只是它的**本地镜像**（不是独立别名）。
> - 名称变更**先更新 IAM**（`PUT /api/v1/organizations/{org_id}`，body 只含 trim 后的 `name`），成功后才写本地；顺序不可颠倒。
> - 权限（Rev.6 / #2459 R12 翻转）：**平台/系统管理员（`tenant_update` = bit 8）**可经本接口改名；**商户管理员提交 `name` → `403/40303`**，必须走自助通道 `PUT /api/merchant/self`（12.3.3.1）。
> - 前置校验（全部在 IAM 调用之前）：空白 name → **不改名、返回 200**（部分更新兼容）；`org_id` 为空 → `400/40002`；
>   namespace 内已存在同名组织（`lower(trim(name))` 比较、排除自身）→ `409/40900`。
> - IAM 调用：先用**调用者令牌**；IAM 返回 403 且操作者本地已通过 `tenant_update`（bit 8）→ 用服务凭据重试一次并记日志。
> - IAM 失败映射：403 → `403/40301`；404 → `404/40400`（业务：组织不存在）；**端点缺失 → 500/50015**（上游未部署该路由，响应无 `{"error":…}` 信封；固定文案「身份服务配置异常，请联系平台管理员处理」，不可重试，#2707）；409（组织重名）→ `409/40900`；其它 → `502/50000`。**任何 IAM 失败都不落库**（含同请求的 `admin_uid` 变更）。
> - IAM 成功、本地写失败 → `500/50000` + 「IAM 已改名，本地同步失败，请重试」（重试走同名分支补本地，幂等）。

#### 12.3.3.1 商户管理员自助改名（#2459 D13/D15/D16）

**接口**: `PUT /api/merchant/self`（读取商户资料：`GET /api/merchant/self`）

**权限**: sys_perm bit 10（`organization:view`，`ExplicitTenantScope` + `RequireSysPerm(10)`）作为组织可见性**粗门控**；真正的写授权在 handler 内判定——`businessRole=merchant_admin`（`jwt.tid == jwt.oid`）且 `merchants.org_id == jwt.oid`。
商户管理员不经本接口的 `tenant_update`（bit 8）门槛，也不能改他人商户。

**请求 Body**:

```json
{ "name": "新商户名", "org_id": "可选；若提供必须等于 jwt.oid" }
```

**语义与错误码**:

| 场景 | HTTP / code | 说明 |
|---|---|---|
| 正常改名 | `200` / `20000` | **先更新 IAM**（`PUT /api/v1/organizations/{org_id}`，body 只含 trim 后 `name`），成功后才写本地 `merchants.name`（镜像）；顺序不可颠倒 |
| 名称未变化 / 空白 name | `200` / `20000` | 幂等，不调 IAM、不改本地（与 12.3.3 一致） |
| 非商户管理员（无 bit 10） | `403` / `40303` | 中间件拒绝，**不进入 handler**、IAM 0 次 |
| 非商户管理员（有 bit 10 但 `businessRole` 非 `merchant_admin`） | `403` / `40301` | handler 拒绝，IAM 0 次 |
| `org_id` 指向他人商户 | `403` / `40301` | 不查库、不调 IAM |
| namespace 内已有同名组织 / 本地同名商户 | `409` / `40900` | 预检或 IAM 409 透传；本地不变 |
| IAM 组织不存在 | `404` / `40400` | 本地不变 |
| IAM 不可达 / 5xx | `502` / `50000` | **不落库**（名称与所有权字段均不变） |
| IAM 成功、本地写失败 | `500` / `50000` | 固定文案「IAM 已改名，本地同步失败，请重试」；DB 细节只进日志（与 12.3.3 同口径）；重试走同名分支补本地，幂等 |

> **半态（D14）**：名称已按 IAM 权威写入后，若所有权补偿分支失败，**不回滚名称**；响应文案以「名称已更新，」开头提示可重试。
> **PC 端**：`/merchant/profile`（菜单权限 `sysPermBits: [10]`）读写均走 `/api/merchant/self`。

#### 12.3.4 删除商户

**接口**: `DELETE /api/merchants/:id`

**响应**: `{ "code": 20000, "message": "success" }`

#### 12.3.5 商户成员与所有人（#2546）

> 每商户**恰好 1 个所有人（OWNER）**：IAM `user_org_relations` 部分唯一索引保证，OWNER 只能转让、不能删除/降级。
> 本地所有权指针 = `merchants.admin_uid`；`merchant_members.role` 只表达业务角色（OWNER 与 ADMIN 在 tuneloop 内同为 `merchant_admin`，由 JWT `tid == oid` 判定）。
> 因此本地**没有** `merchant_members.is_owner` 列，`is_owner` 只是响应级计算字段（`user_id == merchants.admin_uid`）。

##### 12.3.5.1 商户成员列表

**接口**: `GET /api/admin/merchants/:id/members`

**权限**: sys_perm bit 5（`tenant:view`）**或** `businessRole=merchant_admin`（本商户，数据面按 org 收窄）

> **路由授权口径（#2546 D13）**：仅 4 条路由对 `businessRole=merchant_admin` 放行——`GET /api/merchants`、`GET /api/merchants/:id`、`GET /api/admin/merchants/:id/members`、`POST /api/merchants/:id/transfer-ownership`；创建/删除/编辑商户与成员增删改仍仅 `sys_perm`（商户管理员 `40303`）。

**查询参数**:
| 参数 | 类型 | 默认 | 说明 |
|------|------|------|------|
| page | int | 1 | 页码 |
| page_size | int | 20 | 每页数量（上限见 maxPageSize） |
| include | string | — | `all` = 返回本商户全部 active 成员（供转让候选使用）；缺省只返回 `role='merchant_admin'`（既有口径不变） |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "user_id": "uuid",
        "user_name": "张三",
        "user_email": "zhangsan@example.com",
        "role": "merchant_admin",
        "status": "active",
        "is_owner": true,
        "created_at": "2026-11-26T08:00:00Z"
      }
    ],
    "total": 1,
    "page": 1,
    "page_size": 20,
    "owner_uid": "uuid",
    "owner_anchor_present": true,
    "viewer_uid": "uuid",
    "viewer_is_owner": true
  }
}
```

**字段说明**:
| 字段 | 说明 |
|------|------|
| is_owner | 该行是否为当前所有人（由归一化后的 `merchants.admin_uid` 计算，不落库） |
| owner_uid | 本地所有人指针，**归一化到本地 `users.id` 空间**（#2546 D1b：`admin_uid` 命中 `users.id` 直接使用；否则按 `users.iam_sub = admin_uid` 解析本地 id；两者都不命中 → 空串）。 |
| owner_anchor_present | `merchants.admin_uid` 是否有值。`owner_uid=""` 时用它区分两类空态：`false` = 未锚定所有人（`admin_uid` 无值）；`true` = 成员记录缺失（有值但两种 ID 空间都不命中）。两者都禁用转让。 |
| viewer_uid | 当前登录账号的**本地 `users.id`**（`middleware.LocalUserID`，由 JWT `sub`/`iam_sub` 反查），与 `owner_uid` 同一 ID 空间。 |
| viewer_is_owner | **转让门控唯一真值**：`owner_uid == viewer_uid`（均为本地 `users.id`）。禁止用平台级 JWT `is_owner`（= `users.is_owner` 遗留标记，与组织 OWNER 无关）。 |

##### 12.3.5.2 添加商户成员

**接口**: `POST /api/admin/merchants/:id/members`

**请求 Body**: `{ "user_id": "uuid", "role": "merchant_admin" }`（或 `user_ids` / `new_users` 批量形态）

**IAM 角色映射**: `merchant_admin → ADMIN`（#2546；所有权只能转让，不得追加第二个 OWNER）。

**响应 `data` 字段**:

| 字段 | 类型 | 说明 |
|------|------|------|
| merchant_id | uuid | 目标商户 |
| directly_added | array | 本次**有效**的成员条目 `{user_id, role}`；已是本商户成员时附 `already_member: true`（其余条目不带该键）与 `message`（中文提示，三端点同形，见 §12「成员创建失败语义与网点跨租户闸门」的「三端点统一幂等」） |
| bind_errors | array? | **仅部分成功时下发**：IAM bind 失败条目 `{user_id \| identifier, error}` |
| initial_passwords | array? | 直接激活模式（`auto_generate` / `password` / `skip_activation`）一次性回显的初始密码 |
| role_errors | array? | 角色模板分配失败条目 |
| deferred_roles | array? | pending 账号的模板分配顺延条目（#2788 D4） |

**成功语义（#3136）**:
- 至少 1 条 `directly_added` → `201` / `20100`（部分成功时同时带 `bind_errors`）。
- **幂等**：重复提交同一 identifier，或目标已是本商户成员 → 仍 `201` / `20100`，该条目 `already_member=true`；**不**重复插入 `merchant_members`、**不**重复调用 IAM 写接口。该条目另带 `message`（中文提示）；网点/中转入口同形（#3152）。
- **同商户范围的登录名冲突**（本地已有该账号缓存、写锚 = 本商户 org、但尚无成员行）→ 按「续做」处理：刷新本地缓存（`status=active`、`deleted_at=NULL`）后完成绑定，同样 `201` / `20100`。

**失败语义（#3136，全失败不得 2xx）**:
- 全部 bind 失败（`directly_added` 为空且 `bind_errors` 非空）→ `502` / `50000` + 固定中文文案；**不下发** `bind_errors`（避免调用方按部分成功处理）。上游英文原文只进日志（#2887/#2729 口径）。
- 无可处理的用户（全部被跳过且无错误）→ `400` / `40001`。

**归属判定（跨商户，`40911`）**:
- 可信归属集合 = `{JWT tenant, merchants.tenant_id, merchants.org_id}`（#3136 D2）。目标用户 `users.tenant_id` ∈ 该集合 → 直接绑定；否则 `409` / `40911` + `data.need_invite=true`（提示走加入邀请）。
- 零/空 tenant 归属维持既有拦截语义。
- 用户 ID 解析（#3808）：直绑/批量路径先按 `id = ? OR iam_sub = ?` 解析到本地 `users.id`；本地无行 fail-closed `409` / `40911` + `data.need_invite=true`，零 IAM 写 / 零成员写。跨商户唯一谓词（`409` / `40904`，仅写 `audit_logs` 审计行）先于绑定与作用域闸门；`merchant_members.user_id` 恒为本地 `users.id`，IAM bind/角色模板主体使用 `users.iam_sub`（`resolveIAMSub`）。

**冲突（`40901` / `40900`）**:
- 登录名命中**其他账号**（email/phone 与请求不一致）→ `409` / `40901` + `data.conflicts[]`（`same_merchant=false`）；冲突预检必须读取 IAM 用户列表**全部分页**（#3136 D5），不得只看第一页。
- 登录名被占用但无法解析出既有账号 → `409` / `40900` + 固定中文「该登录名已被占用，请换一个登录名」。

**`new_users` 命中既有 IAM 账号冲突分支（#3808，不得静默绑定 / 不允许管理员挂接既有账户）**:
- 先按 `iam_sub = ? OR id = ?` 解析本地 `users` 行，拒绝全部发生在任何本地写与 IAM 写之前：
  - 本地无行 → `409` / `40902` + `data.registered=true`（复用 `errAlreadyRegistered` 文案）；不得创建 `id = iam_sub` 的本地 `users` 行；
  - 跨商户命中（#3233 唯一谓词，命中即 `409` / `40904`，仅允许 `audit_logs` 审计行）；
  - 本地行写锚不属本商户 org → `409` / `40902` + `data.registered=true`；
  - 仅当本地已有该行且写锚 = 本商户 org 时按「同商户续做」刷新本地缓存并完成绑定（仍 `201` / `20100`）。
- 上述拒绝路径零 IAM 写、零 `users` / `merchant_members` 业务表写；不得以 IAM sub 作为 `merchant_members.user_id`。

**所有权指针**: 添加成员**不**改写 `merchants.admin_uid`（#3136 D1）；所有人只能经创建商户或 `POST /api/merchants/:id/transfer-ownership` 变更。

**错误码**:
- `40002`: 显式请求 `role=OWNER/owner`（提示走转让所有权）

##### 12.3.5.3 修改商户成员角色

**接口**: `PUT /api/admin/merchants/:id/members/:uid`

**请求 Body**: `{ "role": "merchant_admin" }`

**响应**: 成功 `20000`，`data = {merchant_id, user_id, new_role}`。

**pending 账号顺延（#2815）**: 成员仍在 IAM `pending`（邀请未激活）时，`merchant_admin` 分支以 bind 的 `queued` 判定、其余分支以 IAM `status=pending` 判定 → `200` + `data.deferred_roles[{user_id, template_code, reason=pending_activation}]`，**不调用** update-role / 模板分配、**不返回 500**；IAM 无法判定时沿用既有写路径（active 路径「任一步失败即 `500`」契约不变）。

**错误码**:
- `40002`: 目标是当前所有人（`所有人不能改角色，请使用转让所有权`）；或显式请求 OWNER
- `40400`: 成员不存在

##### 12.3.5.4 移除商户成员

**接口**: `DELETE /api/admin/merchants/:id/members/:uid`

**级联口径（#3623）**：与单身份转出审批共用 `dismissMerchantMember` —— 解绑商户 org + 该商户下全部 active 网点 org（去重）→ 删除 `site_members`/`merchant_members` → `technician_profiles` 置 `inactive` → `reconcileUserCache`（无残余身份时回落 `USER`）→ **保留 `users` 记录**（不软删、`status=active`，可继续以顾客登录/可重新加入）→ 审计 `OFFBOARD_MEMBER`（`source=merchant_member_remove`、`request_id=""`、`identity_result`、`identities`、`unbind_scope` 含商户 org+全部网点 org、`local_removed`、`technician_revoked`）；不调用 IAM 全局删除。

**回收副作用（#3275）**：解绑商户关系**之前**先回收该用户在本商户 org 的 `repair_technician` 功能角色
（业务开关 `technician_profiles.status` 置 `inactive`，`merchant_staff` 等其它能力保留）；回收失败 →
`500` / `50000`「解除维修师能力失败，请稍后重试」且**未解绑、成员行保留**（零本地变更）。
IAM 侧 404 的两类「前置缺失」均视为回收完成（幂等，不判失败）：`user not found in organization`
（该 org 无 active 关系：已解绑/已停用）与 `role not assigned to user`（能力本来就没分配）；
其它 404 / 403 / 5xx 仍 `500` 且**未解绑、成员行保留**。
`users.role` 派生在本链路重算；`users.roles` 的唯一 owner 是 `services.DeriveRoles`，本条链路不写该列。

**错误码**:
- `40303`: 目标是当前所有人（`所有人不能移除，只能转让所有权`，不调 IAM）
- `40009`: 目标是最后一个非 owner 管理员（既有兜底，保持不变）

##### 12.3.5.5 转让所有权

**接口**: `POST /api/merchants/:id/transfer-ownership`

**权限**: sys_perm **bit 8**（`tenant:update`）**或** `businessRole=merchant_admin`（本商户）；IAM 侧必须是当前 OWNER（或平台超管）

**请求 Body**:
```json
{ "user_id": "target-user-uuid" }
```

**服务端动作**（顺序固定，失败不落本地）:
1. 本地前置校验：目标必须是本商户 active `merchant_members` 行（否则 `40400`，**不调 IAM**）、不得等于当前所有人（`40002`）、**必须已是 `merchant_admin`**（`owner ⇒ admin` 不变量 #3255，否则 `40002`「目标用户必须已是商户管理员」，**不调 IAM**）、必须有 `users.iam_sub`（`40002`）；
2. IAM `POST /api/v1/organizations/:org_id/transfer-ownership {user_id: <iam_sub>}`（单事务：旧 OWNER→ADMIN、目标→OWNER、audit、perm_version 递增）；
3. 本地同步（**单事务**）：`merchants.admin_uid = 目标本地 id`、`admin_pending=false`，并把目标 `merchant_members.role` 提升为 `merchant_admin`；任一 `RowsAffected != 1` 或报错 → **整体回滚** 并返回 `500/50000`「IAM 已转让，但本地同步失败…请联系平台人工核对」（禁止 log-only 半同步 + 200）；
4. 审计由 `auditRouteMap` 表项（`TRANSFER_OWNERSHIP` / `merchant` / `CRITICAL`）自动落 `audit_logs`，handler 不手写审计。

**响应**:
```json
{
  "code": 20000,
  "data": {
    "merchant_id": "uuid",
    "previous_owner_id": "old-owner-uuid",
    "new_owner_id": "new-owner-uuid"
  }
}
```

**错误码**:
| HTTP | code | 场景 |
|------|------|------|
| 400 | 40001 | `user_id` 缺失或非 UUID |
| 400 | 40002 | 目标已是当前所有人 / **目标不是 `merchant_admin`（`owner ⇒ admin`，#3255）** / 目标缺少 IAM 账号 / IAM 400（如 `user is already the owner`，文案透传） |
| 403 | 40303 | IAM 403「仅当前所有人可转让所有权」 |
| 404 | 40400 | 本地未命中：目标不是本商户成员；或 **IAM 结构化业务 404**（`{"error":…}` 信封，如 `target user is not an active member of this organization`，上游原因透传） |
| 500 | 50015 | **IAM 端点缺失**（上游版本未部署该路由：404 且响应无 `{"error":…}` 信封，判据 `services.IAMEndpointMissing`）；文案固定「身份服务配置异常，请联系平台管理员处理」，**不可重试**、响应不含上游串；处理方式为升级 IAM（#2706） |
| 409 | 40900 | IAM 409「该商户当前没有所有人，请走修复流程」 |
| 502 | 50200 | IAM 5xx / 网络失败（**不得**降级为 200） |

> 本地 `admin_uid` 与 IAM OWNER 的存量一致性核对由运维单（#2553）负责，本端点不做存量猜测。

#### 12.3.6 商户分账配置（#3781）

**接口**:
- `GET /api/admin/merchant/:id/settlement` — 读取商户分账配置；无配置返回 `20000` + `data: null`。
- `PUT /api/admin/merchant/:id/settlement` — 新建/更新商户分账配置。

**请求 Body** (`PUT`):
```json
{
  "receiver_type": "merchant",
  "receiver_account": "1900000109",
  "profit_share_ratio": 30,
  "is_enabled": true
}
```

**字段说明**:
| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| receiver_type | string | | 接收方类型（如 `merchant` / `personal_openid`） |
| receiver_account | string | | 接收方账号 |
| profit_share_ratio | number | | 分账比例，必须为有限数字且 `0 <= x <= 100`（含端点 0 与 100） |
| is_enabled | bool | | 是否启用分账；缺省为 `true`，显式 `false` 时配置行仍保留但不参与分账（消费方仅读取 `is_enabled=true`） |

**范围校验与错误码**:
- `profit_share_ratio` 为非有限数（NaN/Infinity）、`< 0` 或 `> 100` → `HTTP 400` / `code 40002` / 固定中文「分账比例必须在 0–100 之间」，**不写库**（不执行落库 `Save`/`Create`）；
- `is_enabled=false` 保存后配置行保留，`GET` 仍返回该配置（`is_enabled=false`）；重新启用再次 `PUT` 更新同一行；
- 读取/写入作用域与权限沿用 #2261/#3636：平台管理员可访问本租户全部商户，商户管理员仅本商户，跨租户 `40400`。

#### 12.3.7 分账个人接收方扫码授权（#3817）

**接口**:
- `POST /api/admin/merchant/:id/settlement/receiver-auth` — 创建个人接收方扫码授权会话；响应返回 `auth_id` / `status` / `wxacode_base64` / `expires_at`；二维码生成失败 → `HTTP 500` / `code 50000`「生成授权二维码失败，请稍后重试」且不落库；
- `GET /api/admin/merchant/:id/settlement/receiver-auth/:auth_id` — 轮询会话状态（`pending|authorized|expired|cancelled`），授权成功返回 `receiver_name` 与 `receiver_account_masked`，**不返回原始 openid 或 token**；
- `POST /api/public/settlement-receiver-auth/:token/confirm` — 公开端点（仅高熵 token 凭证，无 JWT）：请求体 `{wx_code, receiver_name?}`；服务端用 `wx.login` code 经 IAM `wx-accounts` 兑换 openid，**忽略任何客户端 openid 字段**；同 openid 重复确认幂等 `20000`，不同 openid → `409/40900`「该二维码已被使用，请重新生成」；过期/取消/无效 token → `400/40002` 固定中文；IAM 兑换失败 → `502/50200`「微信授权失败，请稍后重试」；
- `POST /api/public/settlement-receiver-auth/:token/cancel` — 公开取消端点（token-only）：pending → `cancelled`，重复取消幂等 `20000`，已授权 → `400/40002`「已完成授权，无法取消」。

**状态机与幂等**：会话状态 `pending → authorized | cancelled | expired`；新会话作废同商户旧 `pending`；pending 有效期 5 分钟、authorized 保存窗口 30 分钟；confirm/cancel 在事务内对会话行加锁（`SELECT ... FOR UPDATE`）；所有响应只返回脱敏标识，不返回原始 openid。

**请求/响应字段（管理端 `PUT /api/admin/merchant/:id/settlement` 扩展）**:
- `receiver_auth_id`（string）：个人接收方必须携带有效已授权会话 ID，且会话 `tenant_id` 必须等于目标商户 `org_id`（跨商户 → `400/40002`「授权凭证无效，请重新扫码」）；
- `keep_existing_receiver`（bool）：保留既有个人接收方配置，仅更新比例/开关（须既有 `receiver_type=personal_openid` 且账号非空）；
- `receiver_type=personal_openid` 时，任何非空 `receiver_account` → `400/40002`「个人接收方账号须通过微信扫码授权获取，不支持手工填写」，不落库；无授权且无保留既有配置 → `400/40002`「个人接收方需先微信扫码授权」；
- 个人类型 `GET/PUT` 响应中 `receiver_account` 为空串，返回 `receiver_name` 与 `receiver_account_masked`（历史 personal 行现场推导掩码，名称缺省「微信用户」）；`merchant` 及其他历史类型响应与既有行为一致；
- 管理端作用域沿用 `settlementConfigAllowed`（平台管理员本租户全部商户 / 商户管理员本商户，跨租户 `404/40400`）。

### 12.4 审计日志

#### 12.4.1 查询审计日志列表

**接口**: `GET /api/admin/audit-logs`

**查询参数**:
| 参数 | 类型 | 说明 |
|------|------|------|
| page | int | 页码，默认 1 |
| pageSize | int | 每页数量，默认 20，最大 100 |
| resource_type | string | 资源类型筛选 |
| action | string | 操作类型筛选 |
| user_id | string | 操作用户 ID |
| date_from | string | 起始时间 (YYYY-MM-DD) |
| date_to | string | 结束时间 (YYYY-MM-DD) |
| keyword | string | 关键词搜索（resource_type/resource_id/action） |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "uuid",
        "tenant_id": "uuid",
        "org_id": "uuid",
        "user_id": "uuid",
        "actor_role": "ADMIN",
        "action": "CREATE",
        "resource_type": "order",
        "resource_id": "uuid",
        "details": null,
        "request_body": null,
        "ip_address": "192.168.1.1",
        "user_agent": "Mozilla/5.0",
        "created_at": "2026-05-19T03:00:00Z"
      }
    ],
    "total": 100,
    "page": 1,
    "pageSize": 20
  }
}
```

**RBAC 可见范围**:
| 角色 | 可见范围 |
|------|---------|
| ADMIN/OWNER | 全租户（tenant_id 范围） |
| site_admin | 本组织（org_id 范围） |
| 其他用户 | 仅本人日志（user_id 范围） |

#### 12.4.2 获取审计日志详情

**接口**: `GET /api/admin/audit-logs/:id`

**响应**: 单条审计日志对象，格式同列表中的元素

#### 12.4.3 导出审计日志

**接口**: `POST /api/admin/audit-logs/export`

**请求 Body**（可选筛选参数，同列表接口）:
```json
{
  "resource_type": "order",
  "action": "CREATE",
  "user_id": "uuid",
  "date_from": "2026-01-01",
  "date_to": "2026-12-31",
  "keyword": ""
}
```

**响应**: CSV 文件下载（Content-Type: text/csv, Content-Disposition: attachment; filename=audit_logs.csv）

**CSV 列**: Time, UserID, ActorRole, Action, ResourceType, ResourceID, IPAddress

---

### 12.5 会员级别管理

**权限码**: `membership:manage`

**接口**: `GET /api/admin/membership-levels` — 列出所有会员级别

> **金额单位契约（#1987）**：所有金额字段的**请求输入为「元」**，后端调用 `models.FromYuan()` / `models.ToCentsPtr()` 转换后以**分**存库；`GET` 响应返回的是**分**（`models.Cents`，如 `min_amount: 1000000` = 10000 元）。Create 与 Update handler 行为一致。
> **说明**: 级别名称（`name`）和门槛金额（`min_amount`）由管理员在后台配置，此处仅为示例结构。

**响应**（`min_amount` 为分）:
```json
{
  "code": 20000,
  "data": [
    { "id": 1, "name": "级别名称", "min_amount": 0 },
    { "id": 2, "name": "级别名称", "min_amount": 1000000 }
  ]
}
```

**接口**: `POST /api/admin/membership-levels` — 创建会员级别

**请求 Body**（`min_amount` 输入为**元**）:
| 字段 | 类型 | 说明 |
|------|------|------|
| id | int | 级别 ID |
| name | string | 级别名称（由管理员定义） |
| min_amount | number | 升级所需累计消费（**元**，后端转分存储） |

**接口**: `PUT /api/admin/membership-levels/:id` — 更新会员级别

**请求 Body**（可选字段，`min_amount` 输入为**元**）:
| 字段 | 类型 | 说明 |
|------|------|------|
| name | string | 级别名称（可选） |
| min_amount | number | 升级所需累计消费（**元**，后端转分存储；可选） |

**接口**: `DELETE /api/admin/membership-levels/:id` — 删除会员级别

**接口**: `GET /api/admin/membership-levels/:id/benefits` — 列出某档会员权益行（#1830）

**权限码**: `membership:manage`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "level_id": 2,
    "list": [
      { "id": "uuid", "level_id": 2, "sort_order": 1, "title": "租金返现", "description": "按当期比例返现积分", "created_at": "...", "updated_at": "..." }
    ]
  }
}
```

**接口**: `PUT /api/admin/membership-levels/:id/benefits` — 整档替换会员权益行（#1830）

**请求 Body**（items 顺序即展示顺序；空数组 = 清空该档权益）:
```json
{
  "items": [
    { "title": "租金返现", "description": "每笔实付租单结算完成后，按当期返现比例赠送积分" },
    { "title": "积分抵用", "description": "下单支付时可按当期政策使用积分抵扣" }
  ]
}
```

**接口**: `GET /api/membership/benefits?level_id=N` — 顾客端读取指定档位权益（#1830，移动端会员中心）

- `level_id` 必填，缺失/非法返回 40002
- 响应结构同上（`data.level_id` + `data.list`），无需登录态以外的权限（userOptionalAuth）
- 前端用法：`/users/me` 取 `membership_level_id` → 本接口取权益行；空 list 时前端隐藏权益卡

**表结构**: `membership_level_benefits`（20260907001 migration，含三档种子文案草案）:
| 列 | 类型 | 说明 |
|----|------|------|
| id | uuid PK | 行 ID |
| level_id | int | 会员级别 ID（membership_levels.id） |
| sort_order | int | 展示顺序（1 起） |
| title | varchar(100) | 权益标题 |
| description | varchar(500) | 权益说明 |
| created_at / updated_at | timestamptz | 时间戳 |

---

### 12.6 返点配置（系统级已下线 / 商户级开关现役）

> ⚠️ **系统级已下线（#1899 方案 A，端点已移除）**：旧的系统级「返点配置」端点（`rebate-config`）已从 PC 菜单/路由与后端一并移除，仅保留表数据。**该端点不再存在，按旧路径调用必然 404**，任何单据/客户端都不得再引用。现役的按级别返点/乐币规则见 §12.10「乐币规则」。
>
> 商户级「返点参与开关」**仍在役**（`merchant/rebate-opt-in`，`backend/handlers/merchant_rebate.go`）：语义是「本商户是否参与平台返点/乐币活动」，写 `merchants.rebate_opt_in`，与 §12.10 的按级别 `pay_ratio` 配置互不替代。

**权限码**: 登录 + 商户上下文（无额外 `cus_perm`）

**接口**: `GET /api/merchant/rebate-opt-in` — 获取本商户返点参与状态

**响应**:
```json
{
  "code": 20000,
  "data": { "rebate_opt_in": true }
}
```

**响应字段**:
| 字段 | 类型 | 说明 |
|------|------|------|
| rebate_opt_in | bool | 本商户是否参与返点/乐币活动（`merchants.rebate_opt_in`） |

**接口**: `PUT /api/merchant/rebate-opt-in` — 更新本商户返点参与状态

**请求 Body**:
| 字段 | 类型 | 说明 |
|------|------|------|
| opt_in | bool | 是否参与返点/乐币活动（**必填**） |

**响应**: `{ "code": 20000, "message": "updated" }`

**错误码**: `40300` 缺少租户上下文；`40400` 无商户归属（`resolveOperatorMerchantConfig` 失败）；`40002` 请求体绑定失败；`50000` 落库失败

---

### 12.7 折扣政策管理

**权限码**: `cus_perm rebate:manage`（§12.7.1 / §12.7.2 管理端）；§12.7.3 顾客侧仅需登录（`userOptionalAuth`）

现役模型由 `discount_policies`（政策，定义租金/押金/物流折扣系数与上限）与 `discount_codes`（折扣码，挂在政策下）两部分组成。

#### 12.7.1 折扣政策（discount-policies）

**接口**: `GET /api/admin/discount-policies` — 列出折扣政策（按创建时间倒序）

**响应**（`data` 为政策数组）:
```json
{
  "code": 20000,
  "data": [
    {
      "id": "uuid",
      "name": "秋季租金 9 折",
      "rent_discount": 0.9,
      "deposit_discount": 0.9,
      "shipping_discount": 0.9,
      "max_amount": 0,
      "valid_from": null,
      "valid_to": null,
      "is_active": true,
      "created_at": "2026-12-01T10:00:00Z",
      "updated_at": "2026-12-01T10:00:00Z"
    }
  ]
}
```

**接口**: `POST /api/admin/discount-policies` — 创建折扣政策

**请求 Body**（`name` 必填）:
| 字段 | 类型 | 说明 |
|------|------|------|
| name | string | 政策名称（**必填**） |
| rent_discount | number | 租金折扣系数（0.9 = 9 折；默认 1 = 不打折） |
| deposit_discount | number | 押金折扣系数 |
| shipping_discount | number | 物流费折扣系数 |
| max_amount | number | 优惠上限（**元**，后端 `models.FromYuan()` 转分存储；0 = 不封顶） |
| valid_from | timestamp | 生效时间（可空） |
| valid_to | timestamp | 失效时间（可空） |

**响应**: `data` = 政策对象（含 `id` / `name` / `rent_discount` / `deposit_discount` / `shipping_discount` / `max_amount` / `valid_from` / `valid_to` / `is_active` / `created_at` / `updated_at`）

**错误码**: `40002` 请求体绑定失败（`bindmsg.Message`）；`50000` 落库失败

#### 12.7.2 折扣码（discount-codes）

**接口**: `GET /api/admin/discount-codes` — 列出折扣码（可选 Query `code` 精确过滤）

**接口**: `POST /api/admin/discount-codes` — 创建折扣码（挂在某个政策下）

**请求 Body**（`code` / `policy_id` 必填）:
| 字段 | 类型 | 说明 |
|------|------|------|
| code | string | 折扣码（**必填**，全局唯一） |
| policy_id | string | 关联折扣政策 ID（**必填**） |
| max_uses | int | 最大使用次数（0 = 不限） |
| expires_at | timestamp | 过期时间（可空） |

**响应**: `data` = 折扣码对象（含 `id` / `code` / `policy_id` / `max_uses` / `usage_count` / `expires_at` / `is_active` / `created_at` / `updated_at`）

**错误码**: `40002` 请求体绑定失败；`50000` 落库失败

#### 12.7.3 顾客侧试算（下单前）

**接口**: `POST /api/discount-codes/apply` — 校验折扣码并返回可用折扣系数（顾客下单前试算）

**请求 Body**（`code` 必填）:
| 字段 | 类型 | 说明 |
|------|------|------|
| code | string | 折扣码（**必填**） |

**响应**:
```json
{
  "code": 20000,
  "data": {
    "code_id": "uuid",
    "policy_id": "uuid",
    "policy_name": "秋季租金 9 折",
    "rent_discount": 0.9,
    "deposit_discount": 0.9,
    "shipping_discount": 0.9,
    "max_amount": 0
  }
}
```

**错误码**:
- `40400` 折扣码不存在
- `40002` 折扣码已停用 / 使用次数已达上限 / 已过期；或政策已停用、尚未生效、已过期

---

### 12.8 乐器促销覆盖

**权限码**: `promo:override`

**接口**: `GET /api/instruments/:id/promo-overrides` — 获取乐器折扣/返点开关

**响应**:
```json
{
  "code": 20000,
  "data": {
    "discount_enabled": true,
    "rebate_enabled": true
  }
}
```

**接口**: `PUT /api/instruments/:id/promo-overrides` — 更新乐器折扣/返点开关

**请求 Body**:
```json
{ "discount_enabled": false, "rebate_enabled": true }
```

---

### 12.9 点数政策管理

**权限码**: `points:manage`

三级可覆盖（网点＞商户＞系统），定义点数可支付上限和有效期。

#### 12.9.1 系统级

**接口**: `GET /api/admin/points-policies` — 列出系统点数政策
**接口**: `POST /api/admin/points-policies` — 创建系统点数政策
**接口**: `PUT /api/admin/points-policies/:id` — 更新系统点数政策

**请求 Body**:
| 字段 | 类型 | 说明 |
|------|------|------|
| cap_rate | decimal | 支付上限比率（如 10 表示 10%） |
| valid_days | int | 点数有效期（天） |
| is_active | bool | 是否启用 |

#### 12.9.2 商户级

**接口**: `GET /api/merchant/points-policies` — 列出商户点数政策
**接口**: `POST /api/merchant/points-policies` — 创建
**接口**: `PUT /api/merchant/points-policies/:id` — 更新

#### 12.9.3 网点级

**接口**: `GET /api/site/points-policies` — 列出网点点数政策
**接口**: `POST /api/site/points-policies` — 创建
**接口**: `PUT /api/site/points-policies/:id` — 更新

---

### 12.10 乐币规则（gift-policies）

**权限码**: `cus_perm rebate:manage`

按会员级别配置乐币（赠点）抵扣与裂变奖励。`level_id=0` 是**默认兜底行**：未单独配置的级别在运行时使用 0 号行的值，列表接口对这类级别返回 `is_fallback=true`。

**接口**: `GET /api/admin/gift-policies` — 列出所有会员级别的乐币规则（含未配置级别的占位行）

**响应**（`data` 按 `level_id` 升序；`level_id=0` 仅在已存在兜底行时出现）:
```json
{
  "code": 20000,
  "data": [
    {
      "level_id": 0,
      "name": "默认（未设置级别）",
      "pay_ratio": 0.3,
      "referral_ratio": 0.02,
      "referral_reg_points": 10,
      "is_active": true,
      "is_fallback": false
    }
  ]
}
```

**响应字段**:
| 字段 | 类型 | 说明 |
|------|------|------|
| level_id | int | 会员级别 ID（0 = 默认兜底行） |
| name | string | 级别名称 |
| pay_ratio | number | 赠点抵扣比例（0~`pay_ratio_max`） |
| referral_ratio | number | 裂变奖励比例（0~1） |
| referral_reg_points | number | 邀请注册赠点（0~100000） |
| is_active | bool | 是否启用 |
| is_fallback | bool | 本行是否沿用 0 号兜底值（该级别未单独配置） |

**接口**: `PUT /api/admin/gift-policies` — 更新某会员级别的乐币规则（行不存在时自动创建）

**请求 Body**（`level_id` 必填；其余字段可选，未传则保持原值）:
| 字段 | 类型 | 说明 |
|------|------|------|
| level_id | int | 会员级别 ID（0 = 默认兜底行，**不得为负**） |
| pay_ratio | number | 赠点抵扣比例（0~`pay_ratio_max`） |
| referral_ratio | number | 裂变奖励比例（0~1） |
| referral_reg_points | number | 邀请注册赠点（0~100000） |
| is_active | bool | 是否启用 |

**响应**: `{ "code": 20000, "message": "updated" }`

**错误码**: `40002`（会员等级为负数 / 比例或赠点超界，文案含允许区间）；`50000` 落库失败

> **全局参数**（同一模块的 `point-settings` 端点维护，不属于上表的级别行字段，改动即时生效）：`pay_ratio_max`（赠点最高抵扣比例，默认 1.0，范围 0~1）、`point_batch_validity_months`（乐币有效期月数，1~120）、`point_expiry_reminder_days`（到期提醒提前天数，0~365）。`pay_ratio` 允许的上界由 `pay_ratio_max` 决定。
>
> | 字段 | 类型 | 说明 |
> |------|------|------|
> | pay_ratio_max | number | 赠点最高抵扣比例（0~1，默认 1.0） |
> | point_batch_validity_months | number | 乐币有效期月数（1~120，默认 24） |
> | point_expiry_reminder_days | number | 到期提醒提前天数（0~365，默认 30） |

---

### 12.11 预警设置（warning-settings）

**权限码**: `sys_perm tenant:view`

预警通知是**单一配置**（不按严重级别拆分）：收件人为自由填写的邮箱（不限于平台用户），可另配企业微信机器人 Webhook。机器人地址只写不回显（#1909）。

**接口**: `GET /api/warning-settings` — 读取预警通知配置

**响应**:
```json
{
  "code": 20000,
  "data": {
    "enabled": true,
    "emails": ["ops@example.com"],
    "cooldown_minutes": 30,
    "webhook_enabled": false,
    "webhook_url": "",
    "webhook_configured": false
  }
}
```

**响应字段**:
| 字段 | 类型 | 说明 |
|------|------|------|
| enabled | bool | 是否启用邮件通知 |
| emails | array<string> | 收件邮箱列表（自由填写，不限平台用户） |
| cooldown_minutes | int | 同一预警的通知冷却分钟数 |
| webhook_enabled | bool | 是否启用企业微信机器人 |
| webhook_url | string | **恒为空串**：已存的机器人地址不回显（#1909） |
| webhook_configured | bool | 是否已保存机器人地址（前端据此显示「已配置」） |

**接口**: `PUT /api/warning-settings` — 保存预警通知配置

**请求 Body**:
| 字段 | 类型 | 说明 |
|------|------|------|
| enabled | bool | 是否启用邮件通知 |
| emails | array<string> | 收件邮箱列表（最多 50 个） |
| cooldown_minutes | int | 通知冷却分钟数（0~1440） |
| webhook_enabled | bool | 是否启用企业微信机器人 |
| webhook_url | string | 机器人地址（留空表示保留原值） |

**响应**: `{ "code": 20000, "message": "saved" }`

**错误码**: `40002`（绑定失败；收件箱超过 50 个、邮箱格式不正确、冷却时间越界、机器人地址非企业微信域名）；`50000` 落库失败

**接口**: `POST /api/warning-settings/test-webhook` — 向**平台**机器人发送测试消息

**响应**: `{ "code": 20000, "message": "测试消息已发送" }`

**错误码**: `40002` 未配置或未启用机器人、测试发送失败；`50000` 读取配置失败

---

### 12.12 商户通知 Webhook

**权限码**: 仅商户管理员（`business_role = merchant_admin`）；非商户管理员或无商户归属 → `40300`

商户为自己**本商户**的企业微信群配置机器人，接收本商户业务通知；未配置或推送失败时降级为站内通知，不阻断业务。

**接口**: `GET /api/merchant/notification-webhook` — 读取本商户机器人配置

**响应**:
```json
{
  "code": 20000,
  "data": {
    "enabled": true,
    "url_set": true,
    "url": "",
    "tenant_id": "uuid"
  }
}
```

**响应字段**:
| 字段 | 类型 | 说明 |
|------|------|------|
| enabled | bool | 是否启用机器人推送 |
| url_set | bool | 是否已保存机器人地址 |
| url | string | **恒为空串**：机器人地址不回显（#1909） |
| tenant_id | string | 配置归属的商户组织 ID（#2262：配置键 = 商户 org） |

**接口**: `PUT /api/merchant/notification-webhook` — 保存本商户机器人配置

**请求 Body**:
| 字段 | 类型 | 说明 |
|------|------|------|
| enabled | bool | 是否启用机器人推送 |
| url | string | 机器人地址（留空表示保留原值） |

**响应**: `{ "code": 20000, "message": "saved" }`

**错误码**: `40300` 非商户管理员 / 无商户归属；`40002` 绑定失败或机器人地址校验失败

**接口**: `POST /api/merchant/notification-webhook/test` — 向本商户机器人发送测试消息

**响应**: `{ "code": 20000, "message": "测试消息已发送" }`

**错误码**: `40300` 非商户管理员 / 无商户归属；`40002` 未配置或未启用、测试发送失败

---

## 十三、标签与属性管理模块

### 13.1 标签管理

#### 13.1.1 获取标签列表

**接口**: `GET /api/labels`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "label-001",
        "name": "琴弦松动",
        "status": "pending",
        "created_at": "2026-03-22T09:00:00Z"
      }
    ],
    "total": 25
  }
}
```

#### 13.1.2 创建标签

**接口**: `POST /api/labels`

**请求 Body**:
```json
{
  "name": "键盘磨损",
  "category": "damage"
}
```

#### 13.1.3 审批标签

**接口**: `PUT /api/labels/:id/approve`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "approved": true,
    "status": "approved"
  }
}
```

#### 13.1.4 拒绝标签

**接口**: `PUT /api/labels/:id/reject`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "rejected": true,
    "status": "rejected"
  }
}
```

#### 13.1.5 合并标签

**接口**: `POST /api/labels/merge`

**请求 Body**:
```json
{
  "source_id": "label-002",
  "target_id": "label-001",
  "reason": "重复标签合并"
}
```

---

### 13.2 属性管理

#### 13.2.1 属性列表

**接口**: `GET /api/properties`

**响应**:
```json
{
  "code": 20000,
  "data": {
    "list": [
      {
        "id": "prop-001",
        "name": "琴键数",
        "type": "number",
        "options": []
      },
      {
        "id": "prop-002",
        "name": "颜色",
        "type": "select",
        "options": ["黑色", "白色", "棕色"]
      }
    ]
  }
}
```

#### 13.2.2 创建属性

**接口**: `POST /api/property`

**请求 Body**:
```json
{
  "name": "材质",
  "type": "select",
  "category": "instrument"
}
```

#### 13.2.3 更新属性

**接口**: `PUT /api/property/:id`

**请求 Body**: 同创建

#### 13.2.4 创建属性选项

**接口**: `POST /api/property/option`

**请求 Body**:
```json
{
  "property_id": "prop-002",
  "value": "红色"
}
```

#### 13.2.5 确认属性值

**接口**: `PUT /api/property/confirm`

**请求 Body**:
```json
{
  "asset_id": "asset-001",
  "property_id": "prop-001",
  "value": "88键"
}
```

#### 13.2.6 合并属性值

**接口**: `PUT /api/property/merge`

**请求 Body**:
```json
{
  "from_value": "黑色",
  "to_value": "深黑色",
  "property_id": "prop-002"
}
```

---

## 十四、技术实现要点

### 14.1 IAM 集成
- JWT 校验中间件: `IAMInterceptor`
- 从 JWT 提取: `sub`, `tenant_id`, `org_id`
- Token 失效自动刷新机制

### 14.2 数据模型约束
- `Order` 表必须包含 `accumulated_months` 字段
- `User` 表支持 `is_shadow` 标记（IAM 同步用户）

### 14.3 关键业务逻辑
- **租转售状态机**: 定时任务每月检查 `accumulated_months >= 12`
- **计费计算器**: 前端实时计算，后端签名验证
- **零押金双证资格（#3163 / #3171 / #3827）**: 零押金档下单校验双证（`id_card_ready`（`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`），不合格返回 HTTP 403 / `40301` + `data.reasons`；差额档第二证件未审核返回 `40313`
- **LBS 排序**: 使用 geohash 加速地理位置查询

### 14.4 错误码定义
| 错误码 | 说明 |
|--------|------|
| 20000 | 成功 |
| 40000 | 请求参数/上下文不满足（**历史码**：仅存量非绑定分支，新增代码禁用；#2769） |
| 40001 | 通用错误（**非绑定**业务校验；经 `bindmsg` 出口的请求体绑定失败不得使用） |
| 40002 | 参数错误（**含经 `backend/bindmsg` 出口的请求体绑定失败**：`c.ShouldBindJSON` 失败一律 `400` + `40002`，无例外；#2769） |
| 40100 | 认证失败（缺 Authorization） |
| 40101 | Token 过期 / 签名校验失败 |
| 40102 | Token issuer 不合法 |
| 40104 | Token 无组织绑定 |
| 40105 | 账户不存在（已在 IAM 删除，#1735） |
| 40106 | 账户已禁用（IAM status ≠ active，#1735） |
| 40107 | Token 已吊销（签发时间早于 token_version bump，#1735） |
| 40300 | 权限不足 |
| 40303 | 权限不足（角色/权限范围不匹配；`personnel` 等接口对非授权角色返回 `access denied` 机器码 → 前端映射「暂无权限访问该页面」，#2504） |
| 40312 | 员工上下文使用顾客域下单接口（`POST /api/user/orders`、`/batch`；员工账户不支持下单，请切换到顾客身份后使用；#2964） |
| 40313 | 差额押金第二证件门禁（仅 `reduced` 档；`data.reasons=["second_doc_not_verified"]`；`40310` 先于 `40313`，`40313` 先于担保人 `40002`；#3161） |
| 40400 | 资源不存在 |
| 40900 | 资源冲突 |
| 40910 | IAM 创建冲突（未细分字段，#2243/#2290） |
| 40911 | IAM 用户名冲突（登录名 namespace 内唯一；#2729 **双语义**：亦用于跨租户禁止 direct bind，响应 `data.need_invite`，消费页必须在共享 rubric（`isBusinessCorrectableConflict`）之前用专用分支拦截，不得当作「改输入即可重试」） |
| 40913 | IAM 手机号冲突 |
| 40914 | IAM 邮箱冲突 |
| 42200 | 业务逻辑错误 |
| 50000 | 服务器错误 |
| 50014 | 命名空间主组织配置异常（命名空间主组织数 ≠ 1，持久配置不变量违反；`POST /api/admin/transit-sites` 返回，需平台管理员修数据，**不可重试**） |
| 50015 | 身份服务配置/权限异常（上游 IAM 401/403/404 或服务端代发请求被上游拒绝；需平台管理员修数据/权限，**不可重试**） |

> **错误码占用说明**：`40912` 原由 #2057（学生证作为第二证件需介绍信）占用；#3162 起该门禁已退役，**不再返回** `40912`（号码仍不复用给 IAM 创建冲突）。

> **#2597 失败分类口径**：配置类失败（持久不变量违反，如命名空间主组织数 ≠ 1）用专用码 + 可行动文案（「…请联系平台管理员处理」），即**配置类失败用专用码 + 可行动文案，禁止写成「请稍后再试」**；瞬时故障（IAM 不可达/超时等）保持 `50000` + 「稍后再试」。计数、组织 id 等内部细节只进服务端日志，不进响应体；前端 `ERROR_CODE_MAP` 必须为专用码登记与后端 `message` **逐字一致**的文案（PC + mobile 两端同串）。

> **错误三元组一致性（#2598）**：`status` ≡ `code` 家族 ≡ `message` 可行动性，禁止把持久失败表达成可重试、或把瞬时故障表达成数据冲突。
>
> | 失败类别 | 判据（只用 `errors.As` 取上游状态，禁止字符串匹配） | HTTP / code | 文案要求 |
> |---|---|---|---|
> | 瞬时 | 传输层错误（无上游状态）/ 上游 `429`、`5xx` | `502 / 50200` | 含「请稍后再试」 |
> | 冲突 | 上游 `409` | `409 / 40900` | 指明冲突对象 + 可纠正动作 |
> | 用户可重做 | 上游 `400` / `422` | `400 / 40002` | 指明用户动作（重新扫码/重新发起），**不含**「稍后再试」 |
> | 持久配置/权限 | 上游 `401` / `403` / `404` / 其余 4xx | `500 / 50015` | 「身份服务配置异常，请联系平台管理员处理」（与 PC/mobile `ERROR_CODE_MAP[50015]` 逐字一致），**不含**「稍后再试」 |
>
> 适用端点：`POST /api/admin/transit-sites`（上游建组织失败）、`POST /api/users/me/wx-bind`、`POST /api/users/me/wx-merge`、`POST /api/wechat-bind/confirm`（#2601）、`POST /api/wechat-bind/merge`、`POST /api/users/me/wechat-unbind`（#2601）。
> 特例：服务端**代发起**的上游请求（如中转建组织）其上游 `400/422` 只能是本服务请求/配置缺陷 → 归「持久配置」（`500/50015`），不提示用户重做动作。
> 瞬时类不新增 `50200` 到前端码表（全站影响另议）→ 前端落调用点 fallback，仍不含误导性「数据冲突」。

> **上游端点缺失（#2706）**：IAM 返回 `404` 但响应体**不是**业务信封时，说明上游版本未部署该路由（跨仓发布顺序问题，见 #2559），不得按「资源/用户不存在」透出。
>
> - **判据**（唯一实现 `services.IAMEndpointMissing(status int, body []byte) bool`）：`status == 404` **且** 响应体不满足「可解析为 JSON 且 `error` 字段非空」→ 端点缺失；业务 404（beaconiam 一律 `{"error":"<reason>"}`）仍按业务处理。判据只读**信封结构**，**禁止**匹配 `Not Found` / `page not found` 等文案（形状多样且会吞掉真实业务原因）。
> - **三元组**：`500 / 50015` + 「身份服务配置异常，请联系平台管理员处理」，**禁止**映射为 `404 / 40400`；上游串与版本信息只进服务端日志（含 `endpoint missing`），不进响应体。
> - **适用端点**：`POST /api/merchants/:id/transfer-ownership`（#2706）；其余同类 IAM 404 调用点由 #2707 收口。
> - `405 Method Not Allowed` 以及其它非 `404` 的端点/契约不匹配**不在**本判据内。

> **#1735 会话失效语义**：收到 `40105`/`40106`/`40107` 时前端**不得尝试静默续期**（refresh），必须清除本地凭证并引导重新登录；网络/临时错误保持登录态可重试。

---

## 附录 A: 角色权限说明

> 完整角色定义和权限分配参见 [`docs/spec/permissions.md` §一](../permissions.md#一权限体系概述) 和 [`docs/spec/permissions.md` §四](../permissions.md#四角色-权限分配矩阵)。

---

## 附录 B: 乐器状态说明

| 状态 | 说明 |
|------|------|
| available | 可租 |
| rented | 已租出 |
| maintenance | 维修中 |

---

## 附录 C: 订单状态说明

| 状态 | 说明 |
|------|------|
| pending | 待支付 |
| paid | 已支付 |
| in_lease | 租赁中 |
| completed | 已完成 |
| cancelled | 已取消 |

---


## 版本记录

| 版本 | 日期 | 变更内容 |
|------|------|----------|
| v1.0 | 2026-03-20 | 初始版本 |
| v2.0 | 2026-03-21 | 整合 Lin-IAM 深度集成要求 |

---


---

## 十五、微信支付分押金契约（#2327 S1–S4）

### 15.1 订单字段（快照）

| 字段 | 类型 | 说明 |
|---|---|---|
| `deposit_tier` | string | `full` / `reduced` / `zero`（下单快照） |
| `credit_state` | string | `''` / `pending` / `approved` / `rejected` / `cancelled` / `failed` |
| `credit_risk_amount_cents` | int64 | 评测标的/减免额度（分），= 零押金减免额度 |
| `credit_service_order_no` | string | 微信支付分服务订单号（幂等键） |
| `credit_assessed_at` | timestamp | 最近一次评测完成时间 |

### 15.2 接口

- `POST /api/orders/:id/credit-assessment`：创建/复用支付分服务单；已 `approved` 直接返回现状，`pending` 复用同一 `credit_service_order_no`（不重复建单）。返回 `credit_state`、`credit_service_order_no`、`risk_amount_cents`、`requires_assessment`。
- `GET /api/orders/:id/credit-status`：查询并推进状态机（pending → approved/rejected），返回同上字段。
- `requires_assessment`（#2980 / #3163）：是否需要信用评测，由 `services.RequiresCreditAssessment(tier, credit_path, deposit, CreditAssessmentEnabled())` 唯一判定——评测停用期（`PAYSCORE_ENFORCE` 未设置或 `false`）一律 `false`；启用期与既有档位/押金规则一致（`full` / `reduced` 恒为 `true`；`zero` 在 `deposit_credit_path=payscore` 时为 `true`；仅「历史非 payscore 且 `orders.deposit=0`」的订单为 `false`）。下单响应、`GET /api/orders/:id/credit-status`、`POST /api/orders/:id/credit-assessment` 三处共用同一判定，不得各自内联。
- **停用期语义（`PAYSCORE_ENFORCE` 未设置或 `false`，默认现行口径）**：
  - `requires_assessment=false`；下单 `credit_state=''`（不写 `pending`、无服务单）；
  - `POST /api/orders/:id/credit-assessment` → HTTP 400 / `40002` + 文案「信用评测已停用」（`full` / `reduced` / `zero` 三档一致，不建单、不调 provider、不写库）；
  - `GET /api/orders/:id/credit-status` 返回 `requires_assessment=false` 且不查询 provider、不推进状态；
  - 支付闸门放行（`AssertOrderPayableIfEnforced` 不拦截，不返回 `40320`）；
  - `GET /api/config` 下发 `credit_assessment.enabled=false`（前端隐藏评测入口、不跳评测页）。
- **启用期（`PAYSCORE_ENFORCE=true`）**：保留既有口径（建单/复用、状态机推进、三档一致未 `approved` 支付 HTTP 403 / `40320`；`full` / `reduced` / `zero` 均要求 `approved`，评估标的 = 乐器原价，Owner 2026-12-04 裁定；豁免只限历史非 payscore 零押金单）。
- **支付闸门**：`PAYSCORE_ENFORCE=true` 时 `full` / `reduced` / `zero` 三档一致 —— `credit_state != approved` 一律拦截（HTTP 403 / 业务码 `40320`）。零押金 payscore 新单不豁免评测（评估标的 = 乐器原价，Owner 2026-12-04 裁定）；豁免只限历史非 payscore 零押金单。停用期放行。
- **`40002` 三种触发条件**：① 评测停用期调用 `POST /api/orders/:id/credit-assessment`（文案「信用评测已停用」）；② 历史非 payscore 零押金单调用发起评测（该订单无需信用评估）；③ 乐器原价 `<= 0`，无法确定评估标的（不得伪造成功）。

### 15.3 配置

| 变量 | 默认 | 说明 |
|---|---|---|
| `PAYSCORE_ENFORCE` | false | 评测停用期开关：`false`/未设置 = 评测停用期（默认，隐藏入口、不跳评测页、端点 400/`40002`「信用评测已停用」、闸门放行）；`true` = 启用期（三档一致要求 `approved`，闸门 403/`40320`）。同时决定 `CreditAssessmentEnabled()` 与 `GET /api/config` 的 `credit_assessment.enabled` |
| `PAYSCORE_ENABLED` | false | false=mock provider（零网络）；true=真实微信支付分 |
| `PAYSCORE_SERVICE_ID` | 空 | 微信支付分服务 ID（S0 商务开通后配置） |
| `PAYSCORE_RISK_MAX_CENTS` | 0 | 单笔风险上限（分），须 >= 减免额度 |

> **能力位与恢复条件**：`GET /api/config` 的 `credit_assessment.enabled` 由 `wechatpay.CreditAssessmentEnabled()`（与 `PAYSCORE_ENFORCE` 同源）取值；前端缺 key / 旧后端按启用（fail-closed）。恢复启用评测：Owner/ops 置 `PAYSCORE_ENFORCE=true` 并完成 `PAYSCORE_SERVICE_ID` / `PAYSCORE_RISK_MAX_CENTS` 等支付分配置。

### 15.4 回调

支付分回调走既有微信支付回调验签链路；`credit_state` 只由服务端状态机推进，客户端上报的状态不采信。

### 16.6 人员创建/邀请与网点流转（#2448）

- `POST /api/users`：**仅商户管理员/平台管理员**可调用；网点管理员返回 `403`（不得创建 IAM 用户、不得留孤儿）。
- `POST /api/sites/:id/members/apply`：网点管理员提交申请；body 含 `identifier`（手机或邮箱）、`role`、`note`；重复 `pending_approval|pending` → `409`；跨租户 → `40911`。
- 审批：商户管理员 `approve/reject`；通过后状态 `pending`（邀请已发），被邀请人接受后 `accepted`；`expired` 为 72h。
- 网点流转：body 支持 `mode=transfer|multi_site`；缺省 **`transfer`**，`multi_site` 仅商户管理员可选。
- 无邮箱重置：本单不新增直设端点；前端统一提示，直设执行归 #2374。已有邮箱重置端点不变。
- 错误码：`40300` 无权限；`40900` 重复申请；`40911` 跨租户冲突；`40404` 目标不存在。


### `PUT /api/users/:id` 的 `site_id` 语义（#2466 / #3180）

- `site_id` 表示员工「归属网点」；保存时按 `site_members` 主行做迁移：
  已隶属目标 → 删除旧主行；未隶属 → 迁移旧主行；无行 → 插入。
- 归属权威是 membership（`site_members → sites.org_id`，其次 `merchant_members` 直属行 → `tenant_id`），`users.org_id` 只作缓存：调动与清空归属都用派生组织与 IAM 交互，缓存值不发给 IAM。
- **仅当目标网点所属组织（org）变化时**才重绑 IAM（unbind 旧 org → bind 新 org，角色由主行角色映射：`site_admin→ADMIN`、`site_member/merchant_staff→STAFF`），并按主行 `roles` 重建 `functional_roles`。
- 主网点未变（no-op）不校验归属；技师域守卫（#2849）先于归属守卫，保留其专有文案。
- 错误码：
  - `40001`：目标网点不存在/跨租户/非 active；
  - `40002`（HTTP 400）：`账号归属缺失，请先补全成员关系` —— 无任何成员关系（`site_members` 与 `merchant_members` 直属行皆无）且账号已激活（`iam_sub` 非空）时，迁移在**任何 IAM 调用之前**中止；无 `iam_sub` 的未激活行仍允许纯本地迁移；
  - `50200`（HTTP 502，body `code=50000`）：IAM 重绑或模板同步失败，本地不变（含「切换网点失败」）；
  - `50000`（HTTP 500）：IAM 补偿失败，需人工核对组织关系。
