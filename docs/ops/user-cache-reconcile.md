# 用户缓存只读对账（`scripts/reconcile-user-cache.sh`）

> 来源：#2623（父 #2622 L1 foundation）。本工具**只读**，修复见 #2624，例行巡检/告警见 #2625，
> 角色权威来源的设计缺口见 #2626。

## 1. 它解决什么

`tuneloop.users` 是 IAM 的**本地缓存**：`iam_sub` 是 IAM 用户 id，`tenant_id`/`org_id` 是登录 JWT
`tid`/`oid` 的缓存，`role` 是业务域角色。缓存可能与 IAM 权威关系漂移（写路径漏写、历史迁移、
手工操作、多上下文用户只能存一个上下文……），表现为具体功能 404 或数据范围错乱（#2620 实例），
而此前**没有任何例行发现手段**。

本工具把「缓存 ↔ 权威」落成**唯一可执行判定**，输出分类差异 + 机器可读 token，供后续
修复（#2624）与例行（#2625）消费。

## 2. 数据源

| 侧 | 真实库模式来源 | 说明 |
|---|---|---|
| IAM（权威） | `user_org_relations`（`is_active=true`）+ `organizations`（求根）+ `users`（存在性） | env：`BEACONIAM_DB_HOST/PORT/USER/PASSWORD/NAME`（或 `BEACONIAM_DB`） |
| tuneloop（缓存） | `users WHERE deleted_at IS NULL` | env：`TUNELOOP_DB_HOST/PORT/USER/PASSWORD/NAME`（或 `TUNELOOP_DB`） |

- 两库可同名不同 host：**分别配置**，脚本不假设同一连接，脚本内零凭据。
- 只读硬闸门：连接后立即 `SET default_transaction_read_only = on`（并同时设置
  `PGOPTIONS=-c default_transaction_read_only=on`），脚本源码不含任何写入语句；
  输出恒为 `DB_WRITES=0`。
- `--fixture <dir>`（`iam.tsv` + `local.tsv`）或 `--iam-fixture/--local-fixture` 可离线复跑，
  与真实库模式**共用同一个判定函数**（同一条代码路径，不存在「测试绿、线上错」的第二套逻辑）。
  混合模式（IAM fixture + 本地真库）用于一次性 PG 验证。

fixture 格式（TSV，`#` 注释行与空行忽略）：

```
iam.tsv    6/7 列：user_id  org_id  role  functional_roles(逗号分隔或空)  is_active(0|1)  org_parent_id(空=根)  [org_is_primary(0|1|t|f|空=0)]
local.tsv  6 列：iam_sub  user_id  tenant_id  org_id  role  status
```

`org_is_primary` 是第 7 列（#3259）：真实库模式由 `organizations.is_primary` 提供（Postgres 布尔输出
`t`/`f`），fixture 用 `0|1`；**省略即为 `0`**，旧 6 列 fixture 保持可用。

## 3. 判定口径（唯一谓词）

与 beaconiam 登录时 `resolveUserOrg` 的语义对齐（`internal/auth/handler.go`）：

```
loginable = IAM 活跃关系中 role != 'member' 的记录    # member 是零权限影子绑定
```

### 3.1 上下文（租户 / 组织）

| 情形 | 判定 |
|---|---|
| `loginable == 1` | `expect_org = relation.org_id`；`expect_tenant = root(expect_org)`（`organizations.parent_id` 递归至根） |
| 根无法求出（父链成环/冲突/超过 64 跳） | `ORG_UNRESOLVED`（只计数，不猜） |
| `loginable == 0` 且**有** `member` 关系 | `MEMBER_ONLY`（只计数） |
| `loginable == 0` 且**无任何**活跃关系 | 本地非零 tenant/org → `ORPHAN_LOCAL`；本地零 UUID → 正常（顾客） |
| `loginable >= 2` | `CONTEXT_AMBIGUOUS`（只计数） |
| IAM 有可登录关系、本地无 `users` 行 | `MISSING_LOCAL` |
| 本地有行、IAM 侧无该 user_id | `IAM_MISSING`（只计数，仅在真实 IAM 库模式可判定） |

`loginable == 1` 且本地有行时按**互斥优先级**归类（一行只归一类）：

| 序 | 条件 | 类别 |
|---|---|---|
| 1 | 本地 `tenant_id` 与 `org_id` 均为 `00000000-0000-0000-0000-000000000000` | `NIL_UUID` |
| 2 | 本地 `tenant_id` ≠ `expect_tenant` | `TENANT_MISMATCH` |
| 3 | 本地 `org_id` ≠ `expect_org` | `ORG_MISMATCH` |
| 4 | 否则 | 一致（不计差异） |

### 3.2 角色（按组织层级做集合判定）

> **口径更新（#3257）**：IAM 关系角色（`user_org_relations.role`）只允许
> `OWNER` / `ADMIN` / `STAFF` / `member` 四个值。`repair_technician` / `staff` /
> `merchant_staff` / `site_member` 是**客户角色**（customer role，落 `functional_roles`），
> 不得出现在关系角色列；写侧由 `ResolveIAMRelationRole` fail-closed 拒绝，不再静默兜底。

`ToIAMRole`（`backend/services/role_templates.go`）是**多对一**：

| 正向映射 | IAM 关系角色 |
|---|---|
| `merchant_admin` | `OWNER` |
| `site_admin` | `ADMIN` |
| `site_member` / `merchant_staff` | `STAFF` |
| `repair_technician` | `STAFF`（技师身份只写 `functional_roles=repair_technician`；#3257 D-2） |
| `member` / `merchant_member` / `user` / 空串 | `STAFF`（成员级默认邀请） |
| 其它未知码 | 空串（写侧拒绝，不猜默认值） |

逆推不唯一，且同一关系角色在**不同组织层级**含义不同，因此允许集合按层级给出（#3259）：

| 组织层级 | IAM 关系角色 | 允许的本地 `users.role`（基础集合，可被 fn 并集扩展） |
|---|---|---|
| `merchant`（`parent_id` 为空的根组织） | `STAFF` | `{merchant_staff}` |
| `merchant`（`parent_id` 为空的根组织） | `OWNER` / `ADMIN` | `{merchant_admin}` |
| `site`（商户下的子组织） | `STAFF` | `{site_member}` |
| `site`（商户下的子组织） | `ADMIN` | `{site_admin, merchant_admin}` |
| `platform`（`organizations.is_primary=true`） | `OWNER` / `ADMIN` | **跳过角色比对**（计 `PLATFORM_ADMIN`，不报 `ROLE_MISMATCH`） |
| `platform`（`organizations.is_primary=true`） | 其它（如 `STAFF`） | **不跳过**（fail-closed）→ `ROLE_UNVERIFIED` + 明细行（`level=platform`） |
| 任意 | `member` 且 fn 为空（零权限影子关系） | **跳过角色比对**（计 `MEMBER_ONLY`） |
| 任意 | `member` 且 fn 非空 | 本地角色必须 ∈ fn 功能角色码，否则 `ROLE_MISMATCH` |
| `unknown`（父链冲突/缺失） | 任意 | `ROLE_UNVERIFIED`（fail-closed，同时计 `ORG_UNRESOLVED`） |

- **非法关系角色**（#3257）：`repair_technician` / `staff` / `merchant_staff` / `site_member` 等
  customer role 不属于任何允许集合——它们不是关系角色，出现即计 `ILLEGAL_RELATION_ROLES`
  （巡检见 §3.3），关系角色列只允许 `OWNER` / `ADMIN` / `STAFF` / `member`。
- **技师是 `STAFF` + fn**（#3257 D-11/D-12）：存量技师的**关系角色目标态为 `STAFF`**（禁止 `member`，
  否则失去登录上下文），技师能力只经 `functional_roles` 承载；判定入口
  `IsMerchantLevelTechnician` 看 fn 而非关系角色，因此迁移前后权限面一致。

- **平台组织排除**（#3259 D-1）：`organizations.is_primary=true` 是命名空间主组织（beaconiam 登录上下文
  标注「平台总部」）。平台组织上的 `OWNER`/`ADMIN` 是**平台管理员**，本地 `namespace_admin` 不是
  「商户角色」，因此不参与商户角色比对——只计 `PLATFORM_ADMIN`，不产生 `ROLE_MISMATCH`。
  判定只认 `is_primary`，**不按组织名/是否根节点猜测**（否则会误排除商户根）。
  **跳过范围只限 `OWNER`/`ADMIN`**：平台组织上的其它关系角色（如 `STAFF`）不在授权范围内 →
  fail-closed，走 `ROLE_UNVERIFIED` 并保留明细行（`level=platform`），不得静默计入
  `PLATFORM_ADMIN` 丢掉明细（否则可疑数据被当成「已排除的平台管理员」）。
- `PLATFORM_ADMIN` **调度报表已并入**（#3263）：`scripts/reconcile-user-cache-cron.sh` 的
  `REQUIRED_TOKENS` 与告警正文（夜报归档 `.txt`、差异单正文）都包含该 token，报表行序与工具
  `TOKEN_ORDER` 一致（`MEMBER_ONLY` → `PLATFORM_ADMIN` → `IAM_MISSING`）。缺失语义见下条。
- **`PLATFORM_ADMIN` 缺失时显式降级**（#3263）：旧工具（未与运行器同批覆盖 `scripts/`）不输出该 token 时，
  报表行记 `PLATFORM_ADMIN=unknown`、运行器输出 `PLATFORM_ADMIN_MISSING=1`，差异单正文追加升级提示
  （要求工具与运行器同批覆盖）。**禁止**写 `0`——`0` 会被读成「已排除的平台管理员=0」，与「工具没给」混淆。
  该降级**只对 `PLATFORM_ADMIN` 生效**：`MEMBER_ONLY` / `ROLE_MISMATCH` 等其余必需 token 缺失仍
  fail-closed（`missing token <t>` → 失败单 → exit 2）。
- **关系角色大小写归一**（#3259 D3）：读取后统一 `tr '[:lower:]' '[:upper:]'` 再判定。beaconiam 侧角色
  比较是大小写不敏感（`internal/middleware/permission.go` 用 `strings.ToUpper`），历史数据里存在小写
  `staff`；未归一会把正确缓存误报成 `ROLE_UNVERIFIED`。
- **允许集合 = 层级基础集合 ∪ `functional_roles` 中属于已知功能角色码的项**（#2747）：只要 fn 码是
  `merchant_admin` / `site_admin` / `site_member` / `merchant_staff` / `repair_technician`（即 `ToIAMRole`
  有正向原像），就**无条件并入**，不再要求「其正向映射等于关系角色」。旧口径会把
  `STAFF` + fn `[site_member, site_admin]` 这类**多角色用户**误报成 `ROLE_MISMATCH`（本地 `site_admin`
  其实正确）；并集不得退化成放行一切——fn 只含 `site_member` 的 `STAFF` 用户若本地写 `site_admin` 仍须报；
- **维修师是功能角色（#3259 D5）**：`repair_technician` 不再作为关系角色参与映射，只能经 fn 并入允许集合。
  即「allow 命中 ∧ fn 含技师」双条件：商户/网点级 `STAFF` + 本地 `repair_technician` 且 fn 含技师 → 一致；
  fn **不含**技师 → 仍报 `ROLE_MISMATCH`（不得放行）。
- 影子码（`member` / `site_member` / `site_admin`）出现在 **`merchant_members.role`** 上时**不算员工**
  （统计归属，见 #2747）：它们既不是直属身份，也不得被回填进 `users.roles` 镜像；
- 本地 `role` ∉ 允许集合 → `ROLE_MISMATCH`；集合内 → 一致（即使无法确定具体是哪一个）；
- IAM 角色在白名单外**且** fn 无可识别功能角色码，或本地 `role` 为空 → `ROLE_UNVERIFIED`（只计数）；
- **本工具不产出修复目标值** → `ROLE_REPAIR_SUPPORTED=0`（多对一不可逆，猜具体值就是伪造权威）。
- **脚本口径暂未改造**：`scripts/reconcile-user-cache.sh:355-392` 仍按 legacy 关系角色集合
  （含 `repair_technician`）判定存量行，本节的 4 值口径改造归 **#3259**；在此之前以 §3.3 的
  巡检脚本作为「非法关系角色」的唯一判定。

### 3.3 非法关系角色巡检与存量迁移（#3257）

`scripts/check-iam-relation-roles.sh` 是关系角色**写侧口径**的唯一只读巡检：

```bash
# 真实库（连接后立即 SET default_transaction_read_only = on；源码无写入语句）
bash scripts/check-iam-relation-roles.sh

# 离线复跑（TSV fixture，6 列：user_id org_id role functional_roles is_active org_parent_id）
bash scripts/check-iam-relation-roles.sh --iam-fixture docs/evidence/3257/fixture/iam.tsv

# 例行对账前置检查（有非法行 → exit 1）
bash scripts/check-iam-relation-roles.sh --expect-none
```

例行运行器 `scripts/reconcile-user-cache-cron.sh` **在对账前先跑**本巡检（`--expect-none`，只读，
永不传 `--apply`），并在巡检异常时建 `[Ops] IAM 关系角色巡检异常 <date>`（标签仅 `waitForConfirm`）：
`FAIL` 仍继续对账（数据不丢），`ERROR` 不执行对账并 `exit 2`（同一 IAM 连接会让对账一起失败），
连接前置未声明时显式 `PATROL=SKIPPED`（计数 token 记 `unknown`，**不冒充 0**）。详见 §8.3（#3426）。

输出 token（逐字）：`ACTIVE_RELATION_ROWS` / `ILLEGAL_RELATION_ROLES` / `ILLEGAL_ROLE_KINDS` /
`TECH_MEMBER_RELATIONS` / `INACTIVE_IGNORED` / `DB_WRITES` / `DETAIL role=<..> count=<n>` / `RESULT: PASS`。
判定是**大小写敏感**的逐字比较：`staff` 计非法、`STAFF` 计合法；`is_active=0` 的行永不计数。
`TECH_MEMBER_RELATIONS` 统计「`is_active=1` 且关系角色逐字 `member` 且 `functional_roles` 含
`repair_technician`」的行数——技师关系角色必须是 `STAFF`（`member` 不产生登录上下文），
该指标同样受 `--expect-none` 约束。

存量迁移表（预生产实测 5 行；**必须走 API，禁止裸 `UPDATE`**——角色模板分配会连带写
`cus_perm`/功能关系，裸 SQL 会漏关联）：

| # | user_id（前缀） | 现关系角色 | 目标关系角色 | API 动作 |
|---|---|---|---|---|
| 1 | `ff38af5e` | 商户级 `repair_technician`，fn `[merchant_staff, repair_technician]` | 商户级 `STAFF`，fn 不变 | `PUT /api/admin/users/:id/roles {"role_code":"merchant_staff"}` |
| 2 | `b4786cbb` | 商户级 `repair_technician`，fn `[repair_technician]` | 商户级 `STAFF`，fn 不变 | `PUT /api/admin/users/:id/roles {"role_code":"merchant_staff"}` |
| 3 | `52218b9b` | 同上 | 同上 | 同上 |
| 4 | `067ba4cb` | 同上 | 同上 | 同上 |
| 5 | `8278bc17` | 网点级 `staff`（小写），fn `[]` | 解除网点关系 + 商户级 `STAFF` | `DELETE /api/sites/:id/members/:uid` → `PUT /api/admin/users/:id/roles {"role_code":"merchant_staff"}` |

迁移后判据：

1. `bash scripts/check-iam-relation-roles.sh --expect-none` → `ILLEGAL_RELATION_ROLES=0`、`TECH_MEMBER_RELATIONS=0`、`RESULT: PASS`；
2. 5 行的 `functional_roles` 与 `cus_perm` 与迁移前一致（`UpdateUserRoleInOrg` 只改 `role`）；
3. 每个技师账号仍能执行「接手 / 开始 / 完成维修」（`cus_perm` 含 `repair:*` 且 JWT 带 `tid`）。

> 若实测分布与本表不符（行数 ≠ 5 / 出现新的非法值），**停止执行并回架构师**，不在执行期改口径。


## 4. 为什么多上下文与 `member` 只计数、不判差异

- `CONTEXT_AMBIGUOUS`（`loginable >= 2`）：beaconiam 在这种情况下**不签发** org 上下文（让用户选择），
  本地只能存一个 `tenant_id`/`org_id`。此时判「不一致」必然误报 —— 只计数，由人工看。
  这类用户也**不再**追加 `ROLE_UNVERIFIED`（同一用户双重计数会让巡检阈值失真；歧义已由
  `CONTEXT_AMBIGUOUS` 表达）。
- `MEMBER_ONLY`：`member` 是零权限影子关系，不参与上下文推导（与 `resolveUserOrg` 一致）；
  本地值可能是历史回退结果，判差异同样会误报。
- `IAM_MISSING`：本地 `iam_sub` 在 IAM 已不存在（网关/迁移侧问题），**永不**自动修复。

## 5. 输出

文本（逐字锁定，供 #2624/#2625 解析）：

```
RECONCILE_DATE=<YYYY-MM-DD>
RECONCILE_SOURCE=<live|fixture>
USERS_LOCAL=<n>
USERS_IAM_ACTIVE=<n>
TENANT_MISMATCH=<n>
ORG_MISMATCH=<n>
NIL_UUID=<n>
MISSING_LOCAL=<n>
ORPHAN_LOCAL=<n>
ROLE_MISMATCH=<n>
ROLE_UNVERIFIED=<n>
CONTEXT_AMBIGUOUS=<n>
MEMBER_ONLY=<n>
PLATFORM_ADMIN=<n>
IAM_MISSING=<n>
ORG_UNRESOLVED=<n>
ROLE_REPAIR_SUPPORTED=0
DB_WRITES=0
DETAIL_COUNT=<n>
DETAIL iam_sub=<..> category=<..> local[..] iam[..]     # 按 iam_sub 升序
RESULT: PASS
```

`PLATFORM_ADMIN`（#3259）是**只计数**类别：平台组织（`is_primary=true`）上的管理员关系，
不产生明细行、不报 `ROLE_MISMATCH`，因此不参与上面的计数恒等式。

夜报归档（`<date>.txt`）与差异单正文沿用**同一个 token 集**（`reconcile-user-cache-cron.sh` 的
`TEXT_REPORT`），因此同样逐字含 `PLATFORM_ADMIN=<n>`；工具缺该 token 时按上文降级为
`PLATFORM_ADMIN=unknown` 并输出 `PLATFORM_ADMIN_MISSING=1`。

自 #3426 起同一 token 集在 `DB_WRITES` 之后追加 4 行关系角色巡检 token：
`PATROL=<OK|FAIL|ERROR|SKIPPED>`、`PATROL_RC=<n|unknown>`、`ILLEGAL_RELATION_ROLES=<n|unknown>`、
`TECH_MEMBER_RELATIONS=<n|unknown>`（巡检本身失败/跳过时计数恒为 `unknown`，禁止写成 `0`）。

`--json` 输出 `{"tokens":{…},"rows":[{"iam_sub","email","category","local","iam"}]}`，
`rows` 按 `iam_sub` 升序，`--limit N` 截断（默认 20；`--limit 0` 全量）。

`RECONCILE_SOURCE` 语义：本地缓存侧取真实库时为 `live`（即使 IAM 侧来自 fixture），否则 `fixture`。

计数恒等式（测试断言）：六类可报告差异之和 = 明细中六类行数；
六类 + `ROLE_UNVERIFIED` + `CONTEXT_AMBIGUOUS` + `MEMBER_ONLY` = 明细行数（一用户一行）。

退出码：

| 码 | 含义 |
|---|---|
| 0 | 比对完成（**有差异也算 0**，差异靠 token 表达） |
| 2 | 参数/连接/env 错误（输出 `RESULT: FAIL`，**不得**冒充「0 差异」） |
| 3 | 输入损坏（fixture 字段数不符、`is_active` 非 0/1、`role` 非标识符） |

## 6. 怎么用

```bash
# 真实库（只读）
export BEACONIAM_DB_HOST=… BEACONIAM_DB_NAME=… BEACONIAM_DB_USER=… BEACONIAM_DB_PASSWORD=…
export TUNELOOP_DB_HOST=… TUNELOOP_DB_NAME=… TUNELOOP_DB_USER=… TUNELOOP_DB_PASSWORD=…
bash scripts/reconcile-user-cache.sh
bash scripts/reconcile-user-cache.sh --json --limit 50

# 离线复跑（不需要任何库）
bash scripts/reconcile-user-cache.sh --fixture scripts/fixtures/reconcile-2623

# 回归证据（3 行）
bash scripts/tests/test_reconcile_user_cache_2623.sh r1   # 分类 + JSON 一致性 + 计数恒等式 + 成环
bash scripts/tests/test_reconcile_user_cache_2623.sh r2   # 只读硬闸门 + 坏 fixture / 不可达 / 缺 env
bash scripts/tests/test_reconcile_user_cache_2623.sh r3   # 一次性 PG 15433 真实本地库只读跑 + 双路径一致
```

真实库只读跑在**预生产/生产**上由运维执行（#2623 的 `[Ops-Followup]`），本仓库证据只用
一次性 PostgreSQL（`127.0.0.1:15433`，`scripts/lib-2341-env.sh` 口径）与 fixture。

## 7. 已知缺口与边界

- **角色权威来源没有单一 owner**：`users.role` 到底该由 IAM 关系角色还是 `functional_roles`
  决定、两者优先级与清理规则（#2505 记录过 `functional_roles` 只增不减）尚未定义 → #2626。
  本工具因此在角色维度只做集合判定，不产出修复目标值。
- 本工具**只读**：不修数据、不写库、不改 `backend/services/role_templates.go`；
  修复见 #2624（`ORPHAN_LOCAL` / `IAM_MISSING` 永不自动修复）。
- 不通过 IAM HTTP API 枚举关系（只做只读 SQL）；若某环境 SQL 不可达，另立 Issue。
- 存量回填与 `tenant_id` 体系整体口径（#2255 P3）不在本工具范围。

## 8. 例行任务与告警（#2625）

判定与 token 契约的唯一 owner 仍是 #2623（本仓库工具）；本节只描述**调度 + 告警**。

### 8.1 安装 / 卸载

```bash
# 预览（默认，不写任何文件）
bash scripts/install-user-cache-reconcile-timer.sh

# 安装（systemd user timer 优先，失败回退 cron；只安装调度，不执行写库动作）
bash scripts/install-user-cache-reconcile-timer.sh --apply

# 指定时间/后端
bash scripts/install-user-cache-reconcile-timer.sh --apply --backend systemd --at 03:30

# 卸载（精确移除 unit 与带 marker 的 cron 行）
bash scripts/install-user-cache-reconcile-timer.sh --uninstall
```

- 默认 `03:30`（宿主本地时区；`OnCalendar=*-*-* 03:30:00` + `Persistent=true`）。
  宿主为 UTC 时，请在 env 文件里显式声明 `TZ`（D10）。
- unit 名称 `opencode-user-cache-reconcile.{service,timer}`，位于 `~/.config/systemd/user/`；
  cron 兜底使用 marker `# opencode-user-cache-reconcile`（一行，幂等，不重复追加）。
- `ExecStart` 指向 `scripts/reconcile-user-cache-cron.sh`，**不含** `--apply`（自动化只读）。
- 手工复跑（只读）：直接 `bash scripts/reconcile-user-cache-cron.sh --dry-run`，**无需**手工导出 env
  —— 运行器自行加载并导出 `reconcile.env`（§8.2）；cron 兜底路径没有 `EnvironmentFile=`，因此这一步是硬性的。
- `--apply` 结束打印 `TIMER_ENABLED=<0|1>`：`systemctl --user enable --now` 失败时 `TIMER_ENABLED=0`，
  `--backend systemd` 显式请求 → `RESULT: FAIL` + `exit 2`（unit 写盘 ≠ 定时生效）；
  `--backend auto` → 删除未启用的 unit 并回退 cron（不保留两份调度）。

### 8.2 env 文件字段（凭据不进 unit）

`~/.config/tuneloop/reconcile.env`（由运维填写，权限建议 `600`）：

| 字段 | 说明 |
|---|---|
| `BEACONIAM_DB_HOST` / `BEACONIAM_DB_PORT` / `BEACONIAM_DB_USER` / `BEACONIAM_DB_PASSWORD` / `BEACONIAM_DB_NAME` | IAM 权威库（只读连接） |
| `TUNELOOP_DB_HOST` / `TUNELOOP_DB_PORT` / `TUNELOOP_DB_USER` / `TUNELOOP_DB_PASSWORD` / `TUNELOOP_DB_NAME` | 本地缓存库 |
| `PATROL_BIN` | 可选覆盖：关系角色巡检脚本路径（缺省 `scripts/check-iam-relation-roles.sh`）。仅在明确知道 IAM 连接前置可用时设置；正常无需配置 |
| `TZ` | 宿主时区非本地时显式声明 |

`BEACONIAM_DB_HOST` 与 `BEACONIAM_DB_USER` **同时**是关系角色巡检生效的前置（#3426）：两者都未声明
且未显式指定 `PATROL_BIN` 时，夜报显式输出 `PATROL=SKIPPED` + `PATROL_SKIP_REASON=iam_env_missing`，
`ILLEGAL_RELATION_ROLES` / `TECH_MEMBER_RELATIONS` 记 `unknown`（不会被读成「巡检干净」）。

unit 内只出现 `EnvironmentFile=%h/.config/tuneloop/reconcile.env`，**不得**出现
`PASSWORD`/`SECRET`/`TOKEN` 字面量。

运行器与 env 文件的口径（#3254）：

1. 运行器用 `set -a` 加载并**导出** env 文件，派生的子进程（`reconcile-user-cache.sh`、`gh`、`jq`、`date`）都能看到其中的键；
   systemd 路径靠 `EnvironmentFile=` 导出，cron 兜底路径靠运行器自己导出，两条路径的子进程环境一致。
2. env 文件值**覆盖**调用方继承值（与 systemd `EnvironmentFile=` 的语义一致）；`GH_BIN` / `RECONCILE_BIN` 也可由 env 文件指定。
3. `TZ` 在导出后**同时**作用于运行器日期与子进程 token 日期：日期默认值在 env 加载之后求值，
   因此归档名 `<date>.json` 与子进程输出的 `RECONCILE_DATE` 同口径。`DRY_RUN` 是运行器控制变量，
   只由命令行决定，env 文件不得覆盖（避免夜间任务被误置成长期空转）。

### 8.3 运行器分支（`scripts/reconcile-user-cache-cron.sh`）

| 分支 | 行为 |
|---|---|
| `OK` | 关系角色巡检 clean（`--expect-none` **先于**对账执行）：`PATROL=OK` + `PATROL_RC=0` + 两计数 `0`，对账照常，零额外 gh 调用 |
| `FAIL` | 巡检 rc=1 或任一计数 >0：`PATROL=FAIL` + 实际计数；建/复用 `[Ops] IAM 关系角色巡检异常 <date>`（marker `.<date>.patrol-issue`），**继续**对账（归档不丢）；告警送达失败 → `PATROL_ISSUE_CREATE_FAILED=1` + `RESULT: FAIL` + `exit 2` |
| `ERROR` | 巡检 rc=2/3（psql 缺失 / IAM 连接失败 / fixture 损坏）或计数 token 缺失（版本漂移）：`PATROL=ERROR` + 计数 `unknown` + `DIFFS=unknown`；建/复用同一巡检告警单，**不执行**对账，`exit 2` |
| `SKIPPED` | `BEACONIAM_DB_HOST` 与 `BEACONIAM_DB_USER` 均未声明且未显式指定 `PATROL_BIN`：`PATROL=SKIPPED` + `PATROL_SKIP_REASON=iam_env_missing`，计数 `unknown`，继续对账且零 gh 调用 |
| 无差异（6 类计数全 0） | 只归档，**不建 Issue、不通知**（`GH_CALLS=0`） |
| 有差异 | 归档 + 建 `[Ops] 用户缓存对账差异 <date>`（标签**仅** `waitForConfirm`，正文含汇总 token + 前 20 条明细 + 人工处置指引）；同日期已存在则复用，不重复建单 |
| 同日差异单已存在（本地 marker） | `${ARCHIVE_DIR}/.<date>.issue` 纯数字命中 → `ISSUE_SOURCE=local-marker`，**跳过** `gh issue list`（`GH_CALLS=0`）；marker 内容非纯数字视为不存在 |
| 同日差异单已存在（搜索兜底） | marker 缺失 → `gh issue list --search` 命中（`ISSUE_SOURCE=search`），**命中即写** marker |
| 同日差异单不存在 | `ISSUE_SOURCE=create` 建单；**仅建单成功才写** marker（失败不写 → 次日仍会告警） |
| 同日失败单（对称加固） | 同上三条规则，marker 为 `${ARCHIVE_DIR}/.<date>.failure-issue`，token 为 `FAILURE_ISSUE_SOURCE` |
| marker 写入失败 | 不致命（去重降级），但必须显式 `MARKER_WRITE_FAILED=<issue\|failure-issue\|escalated>`，禁止静默 |
| 同类差异未降（基准 = 昨日） | 在既有差异单追加**恰好 1 条**升级评论，**不新建第二单**；措辞「连续 2 天未下降」（`ESCALATE_BASELINE_GAP=0`） |
| 同类差异未降（基准非昨日） | 归档缺口（例行任务漏跑 / 归档不可用）→ 仍升级，但措辞「较上次归档未下降」（`ESCALATE_BASELINE_GAP=1`）并打印基准间隔，**绝不冒充**「连续 2 天」 |
| 无任何更早的有效归档 | `ESCALATE_BASELINE=none` + `ESCALATE_BASELINE_GAP=1`，**不升级**（无基准不得声称「未下降」）；仍建差异单且 `exit 0` |
| 失败 / 损坏归档 | 不作为比较基准（`failed:true` 或缺 `tokens` 对象 → 跳过，继续找更早的有效归档） |
| 当日已升级过 | `${ARCHIVE_DIR}/.<date>.escalated` 命中 → 跳过评论：`ESCALATE_SKIPPED=already-escalated` + `ESCALATED=0` + `ESCALATE_COMMENTS=0` + `GH_CALLS=0` + `RESULT: PASS` + `exit 0` |
| 对账失败（`exit != 0` / 输出非法 / 缺必需 token） | 建 `[Ops] 用户缓存对账失败 <date>`（`waitForConfirm`）并 `exit 2`；**禁止**静默或冒充「0 差异」 |
| **告警送达失败**（`gh issue create` 失败） | `ISSUE=none` + `ISSUE_CREATE_FAILED=1` + `RESULT: FAIL` + `exit 2`（差异已归档，不会丢报告） |
| **升级评论送达失败**（`gh issue comment` 失败） | `ESCALATE_FAILED=1`（**不**置 `ESCALATED=1`/`ESCALATE_COMMENTS=1`）+ `RESULT: FAIL` + `exit 2` |
| **失败单自身建不成**（`gh issue create` 失败） | 仍 `exit 2`，额外 `FAILURE_ISSUE=none` + `FAILURE_ISSUE_CREATE_FAILED=1`，用于区分「已建失败单」与「告警也没送出」 |
| **`gh issue list` 失败**（去重查询失败） | `GH_LIST_FAILED=1`，**继续建单**（宁可重复也不丢告警），退出码按建单结果；去重降级但告警不静默 |
| 缺 `gh` / 缺 env / 归档目录不可写 | `exit 2` + 打印 `MISSING_ENV=<name>`；运行器自行加载并导出 `reconcile.env`，**文件缺失或字段缺失**仍按此 fail-closed（不得因导出而放行） |

> **告警送达失败一律按失败处理**（`RESULT: FAIL` + `exit 2`）：systemd `oneshot` 会显示 failed，
> 运维能从 unit 状态/日志发现「对账有差异但告警没送达」。`exit 0` 只代表**告警已送达或确认无需告警**。
>
> 告警阈值只含 6 类**差异**类别，`ORG_UNRESOLVED` / `IAM_MISSING` / `ROLE_UNVERIFIED` /
> `CONTEXT_AMBIGUOUS` / `MEMBER_ONLY` 属 §3 定义的「只计数、不判差异」类别（判定口径 owner = #2623），
> 它们仍写入归档与告警正文的汇总 token，但不单独触发建单；如需并入告警阈值，须先在 #2623 判定口径内裁定。

归档位置：`${XDG_STATE_HOME:-$HOME/.local/state}/tuneloop/reconcile/<date>.json` 与 `.txt`
（**不写仓库**，定时任务不产生 Git 变更）；`LAST_SUMMARY` token 指向当日 `.txt`。
同一目录还存放当日去重 marker：`.<date>.issue`、`.<date>.failure-issue`、`.<date>.escalated`、
`.<date>.patrol-issue`（见 §8.4）。

`--dry-run` 只打印将执行的动作（`DRY_RUN=1`、`GH_CALLS=0`、`FILES_WRITTEN=0`）：

- **所有分支一律零写入**，包括「对账失败」分支——不创建归档目录、不写、更不覆盖同日既有归档
  （`FILES_WRITTEN=0` 必须与事实一致）；失败分支仍 `exit 2` 并打印 `DRY_RUN_ACTION=create-issue`。
- 覆盖同日归档会抹掉次日「连续 2 天不降」的比较基准，使升级机制静默失效，因此该零写入约束是硬性的。

### 8.4 标签与升级规则

- 告警单**只有** `waitForConfirm`，**不带**任何 `status:*` → 永不被 `find_issue.sh` 认领（不进流水线）。
- 升级 = 在既有差异单追加 1 条评论（含 `ESCALATE_REASON=<类>:<上次归档值>-><今日值>`），不新建 Issue。
- **升级措辞与基准严格对应**（不得混用）：
  - 基准日期 = **昨日** → 标题 `## 连续 2 天未下降（升级提醒）`（`ESCALATE_BASELINE_GAP=0`）；
  - 基准日期 **非昨日**（归档缺口）→ 标题 `## 较上次归档未下降（升级提醒）`（`ESCALATE_BASELINE_GAP=1`），
    并追加「基准间隔：`<n>` 天（`<base>` → `<today>`）；昨日归档缺失或不可用，请检查例行任务是否漏跑」；
  - 无有效基准 → `ESCALATE_BASELINE=none` + `ESCALATE_BASELINE_GAP=1`，**不升级**（无基准不得声称「未下降」）。
- 基准只取「最近一份更早的**有效**归档」：`failed:true` 归档与无法解析（缺 `tokens` 对象）的归档一律跳过
  （把失败归档当基准会让升级机制永远静默失效）。
- token：`ESCALATE_BASELINE=<basename|none>`、`ESCALATE_BASELINE_DAYS=<n|unknown>`、`ESCALATE_BASELINE_GAP=<0|1>`。
  宿主 `date` 不支持 `-d` → `DAYS=unknown` 且 `GAP=1`（保守措辞，不影响告警送达）。
- **当日 marker**（`${ARCHIVE_DIR}/.<date>.*`，不写仓库；`--dry-run` 一律零写入）：
  - `.<date>.escalated`：当日升级评论已送达（内容含 `date`/`issue`/`baseline`/`gap`/`reason`/`ts`）；
    命中即跳过评论并输出 `ESCALATE_SKIPPED=already-escalated`。**只在评论成功后写入**，
    评论失败不写 → 下轮仍会重试（`ESCALATE_FAILED=1` 语义不变）。
  - `.<date>.issue` / `.<date>.failure-issue`：当日已建单号（纯数字）；本地 marker 优先于 `gh issue list` 搜索。
  - `.<date>.patrol-issue`：当日关系角色巡检告警单号（#3426）。语义与 `.issue` 相同——本地 marker 优先、
    搜索兜底、**只在建单成功后写入**；巡检 `FAIL` 继续对账，`ERROR` 不执行对账（见 §8.3）。
- marker 为准：如需同日重新升级，删除 `.<date>.escalated`；自动化不做补偿（避免重复打扰）。
- `FILES_WRITTEN` 只计归档文件（`<date>.json` + `<date>.txt`）；当日 marker 单独断言，不计入该 token。
- 人工处置（修复）走 #2624，需 Owner 授权；自动化永远只读，`--apply` 永不进入定时任务。

## 9. 可选修复通道 `--apply`（#2624）

> **红线**：AI 不得对 dev / 预生产 / 生产库执行 `--apply`。真实修复必须由 **Owner 授权**
> 后交运维执行；本仓库证据只在一次性 PostgreSQL（`127.0.0.1:15433`）产生。
> 判定逻辑与 token 契约的唯一 owner 仍是 #2623 —— 本节只描述**写通道**。

### 9.1 命令

```bash
OWNER_APPROVED_USER_CACHE_RECONCILE=1 \
bash scripts/reconcile-user-cache.sh --apply \
  --confirm-rows <本次算出的 REPAIR_ROWS> \
  --sql-out   /path/repair-<batch>.sql \
  --rollback-file /path/rollback-<batch>.sql \
  [--iam-fixture <file>] [--sql-only] [--include-role]
```

| 参数 | 语义 |
|---|---|
| `--apply` | 进入修复通道；**不加时行为与只读版完全一致**（不加即 L1 只读） |
| `--confirm-rows <n>` | 必须与本次算出的 `REPAIR_ROWS` **逐字相等**，否则 `exit 2` + `DB_WRITES=0` |
| `--sql-out` / `--rollback-file` | **必填**：分别写出「修复 SQL」「回滚 SQL」，两者都可独立执行（DBA 可复核后手动跑） |
| `--sql-only` | 只生成两份 SQL，不连库执行（`DB_WRITES=0`，离线可断言） |
| `--include-role` | 预留：只有角色映射表被锁定后才允许修 `ROLE_MISMATCH`；当前恒为 `ROLE_APPLY_SKIPPED=1` |

### 9.2 修复范围（逐类计数，禁止静默）

| 类别 | 处理 | token |
|---|---|---|
| `TENANT_MISMATCH` / `ORG_MISMATCH` / `NIL_UUID` | compare-and-set 修复 | 计入 `REPAIR_ROWS` |
| `ORPHAN_LOCAL` | 跳过（离职/解绑语义，人工处理） | `SKIPPED_ORPHAN` |
| `MISSING_LOCAL` | 跳过（是否建行属产品决策） | `SKIPPED_MISSING_LOCAL` |
| `ROLE_MISMATCH` | 默认跳过（映射多对一，需先锁表） | `SKIPPED_ROLE` + `ROLE_APPLY_SKIPPED=1` |
| `ROLE_UNVERIFIED` | 永不修 | `SKIPPED_ROLE_UNVERIFIED` |
| 目标行 `status='disabled'` | **跳过**（Issue 硬性闸门 #5：禁用账号禁止触碰）；差异类别照常计数 | `SKIPPED_DISABLED` |
| 目标行 `deleted_at` 非空 | 不进入判定（L1 只读 SQL 已 `WHERE deleted_at IS NULL`），也不进入修复谓词 | — |
| 未知类别 / 明细缺 `local_id` / 非 uuid 值 | **fail-fast `exit 3`**，不生成 SQL | `UNKNOWN_CATEGORY=1` |

> 跳过只影响**写通道**：`status='disabled'` 的漂移行仍计入 `TENANT_MISMATCH`/`ORG_MISMATCH`/`NIL_UUID`
> （只读分类与 token 契约唯一 owner 仍是 #2623）；`REPAIR_ROWS` 不含它，SQL 里也不会出现该行。

### 9.3 两份 SQL 的形态（可逐行断言）

- **单事务**：`BEGIN; … COMMIT;`，任一语句失败即整体回滚（`psql -v ON_ERROR_STOP=1 -f`）。
- **compare-and-set**：`UPDATE users SET tenant_id=…, org_id=…, updated_at=now() WHERE id=… AND iam_sub=… AND tenant_id=<旧值> AND org_id=<旧值> AND deleted_at IS NULL;`
  —— 目标行在生成与执行之间被改过 / 被软删除 → 命中 0 行，不会覆盖并发写入。
- **审计留痕**：每行一条 `audit_logs`（`action=USER_CACHE_RECONCILE`，`details={batch_id,category,old,new}`）；
  回滚文件写 `action=USER_CACHE_RECONCILE_ROLLBACK`，`old`/`new` 互换。
- **事务末后置校验（断言「达到新值」）**：每行一个
  `DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM users WHERE id=<id> AND iam_sub=<sub> AND tenant_id=<新> AND org_id=<新> AND deleted_at IS NULL) THEN RAISE EXCEPTION 'reconcile: concurrent change detected for <id> (row missing/soft-deleted/not at target)'; END IF; END $$;`
  —— 该行被改值、被**硬删除**、被软删除、或更新未命中，都会 `RAISE` 并中止整个事务（不可能「修一半」，
  也不会以「不匹配」为假而漏检行消失）。
- 语句按 `iam_sub` 升序，`BATCH_ID=<UTC yyyyMMddTHHMMSSZ>-<6 hex>` 贯穿修复 SQL、审计 `details`、回滚 SQL 与输出 token。
- **产物必须落盘**：`--sql-out` / `--rollback-file` 写不出来（目录不可建、不可写、文件为空）→ `SQL_WRITE_FAILED=1` + `exit 2`，
  绝不进入执行阶段、也不打印 `RESULT: PASS`。

### 9.4 输出 token（新增，L1 token 不变）

```
REPAIR_ROWS SKIPPED_ORPHAN SKIPPED_MISSING_LOCAL SKIPPED_DISABLED SKIPPED_ROLE
SKIPPED_ROLE_UNVERIFIED ROLE_APPLY_SKIPPED BATCH_ID AUDIT_ROWS DB_WRITES ROLLBACK_ROWS
SQL_OUT ROLLBACK_FILE
```

失败语义：未授权 `UNAUTHORIZED_APPLY=1`；行数不符 `APPLY_CONFIRM_MISMATCH=1`；
`REPAIR_ROWS=0` → `NOTHING_TO_REPAIR=1`（无事可做不是成功修复）；
SQL 产物写失败 → `SQL_WRITE_FAILED=1`；以上一律 `DB_WRITES=0` + `exit 2`。

### 9.5 运维执行顺序（真实库）

0. **前置（#3257）**：`bash scripts/check-iam-relation-roles.sh --expect-none` 必须 `ILLEGAL_RELATION_ROLES=0`
   且 `TECH_MEMBER_RELATIONS=0`
   —— 关系角色列（`user_org_relations.role`）只允许 `OWNER`/`ADMIN`/`STAFF`/`member`。有非法行时先按
   §3.3 的 5 行迁移表修完（走 API，不裸 `UPDATE`），再进入下面的对账修复，避免把脏角色当基准；
1. 只读跑一次拿到 `REPAIR_ROWS` 与明细；
2. Owner 授权（`OWNER_APPROVED_USER_CACHE_RECONCILE=1`）；
3. `--sql-only` 生成 SQL → DBA 复核 `--sql-out`；
4. 执行修复 SQL（单事务）；
5. 再跑只读对账 → 三类计数应归零；若本次 `SKIPPED_DISABLED>0`，被跳过的 disabled 行仍会留在对应差异类别里（预期，需人工处理）；`ORPHAN_LOCAL` / `MISSING_LOCAL` / 角色类仍按原样跳过；
6. 如需回退：执行 `--rollback-file`（同样单事务 + 反向审计）。

## 10. 存量合并回溯（#3156）

> 本节的命令只处理**已经完成的**账号合并。合并当下的同步（`syncMergedAccountLocal` →
> `migrateMergedAccountLocal`）在 #2794 已落地；本节补的是「修复之前就合并掉、从未回溯」
> 的存量账号（预生产实例：`linwx1978@163.com` 缺 `merchant_staff`）。

### 10.1 两侧归属（不要在一侧修）

| 层 | 权威/落点 | owner | 工具 |
|---|---|---|---|
| IAM `user_org_relations.role` / `functional_roles` | **IAM 引擎** | beaconiam | HiJohns/beaconiam#529 `cmd/iam-repair-merged-accounts --pairs-file … --dry-run/--apply` |
| 本地缓存镜像（`users.role` / `users.roles` / 三张 staff 表） | tuneloop | 本仓 | `tuneloop --replay-account-merge`（本节） |

IAM 的 relation role / functional-roles 写端点要求调用者是该 org 内的 OWNER/ADMIN 用户
（CLIENT 服务身份必然 403，见 beaconiam#526），因此 **tuneloop 不做 IAM 写补偿**：本地重放
以 IAM 权威为输入，IAM 没修好时重放读到的仍是旧关系，本地不会「自己变好」。

### 10.2 合并台账导出（只读 SQL）

回溯输入必须来自**合并台账**，不得靠推断或枚举账号（Decision Lock D3）。合并审计写入
`audit_logs`（`action='ACCOUNT_MERGE'`，`details` 含 `from_iam_sub` / `to_iam_sub`）：

```sql
-- 只读：导出 (from_iam_sub, to_iam_sub) 对，供 beaconiam#529 --pairs-file 使用。
-- legacy 行的 details.from_iam_sub 为空（#2567 Rev.3：审计保留「合并前」的历史值），
-- 用 details.from_local → users.iam_sub 兜底；仍为空的对必须跳过并记 SKIP:NO_FROM_SUB。
SELECT
    COALESCE(NULLIF(a.details->>'from_iam_sub', ''), fu.iam_sub) AS from_iam_sub,
    COALESCE(NULLIF(a.details->>'to_iam_sub', ''),   tu.iam_sub) AS to_iam_sub
FROM audit_logs a
LEFT JOIN users fu ON fu.id::text = a.details->>'from_local'
LEFT JOIN users tu ON tu.id::text = a.details->>'to_local'
WHERE a.action = 'ACCOUNT_MERGE'
ORDER BY a.created_at;
```

- 只用 `SELECT`；**不得**在预生产/生产执行任何 `UPDATE`/`INSERT`/`DELETE`/DDL。
- `from_iam_sub` 与 `to_iam_sub` 任一为空 → 该对跳过（记 `SKIP:NO_FROM_SUB`），禁止猜测。
- 导出文件即 beaconiam#529 的 `--pairs-file` 输入（每行一对，`from<TAB>to` 或等价 CSV）。

### 10.3 固定执行顺序

执行顺序（固定）：**beaconiam#529 dry-run → beaconiam#529 apply → tuneloop replay dry-run →
tuneloop replay apply → 只读复验**。顺序颠倒（先 replay 后修 IAM）时重放读到的仍是旧权威，
命令会显示 `REPLAY_CHANGED=0` 却「看起来成功」，实际两边都没修好。

```bash
# 1) IAM 侧（beaconiam#529，Owner 授权后在预生产执行）
./iam-repair-merged-accounts --pairs-file merged-pairs.tsv --dry-run
./iam-repair-merged-accounts --pairs-file merged-pairs.tsv --apply

# 2) tuneloop 侧：本地镜像重放（先 dry-run，确认 before/after 后再 apply）
#    <X> = details.from_iam_sub（被并入方，已 obsolete）；<Y> = details.to_iam_sub（存活方）
tuneloop --replay-account-merge --from-iam-sub <X> --to-iam-sub <Y> --dry-run
tuneloop --replay-account-merge --from-iam-sub <X> --to-iam-sub <Y>

# 3) 只读复验（两侧各一次）：IAM 关系为 STAFF + functional_roles 含 merchant_staff；
#    本地 users.roles 含 merchant_staff，且重复 apply 输出 REPLAY_CHANGED=0（幂等）。
tuneloop --replay-account-merge --from-iam-sub <X> --to-iam-sub <Y> --dry-run
```

`--replay-account-merge` 的输出是逐行 `KEY=VALUE`，关键字段：
`REPLAY_DRY_RUN` / `REPLAY_CHANGED` / `REPLAY_AUDIT_ROWS` / `REPLAY_AUTHORITY_ORGS` /
`REPLAY_MIGRATED_ROWS` / `REPLAY_SKIPPED_ROWS` / `REPLAY_BEFORE_*` / `REPLAY_AFTER_*` /
`REPLAY_FROM_STATUS_*` / `REPLAY_STAFF_<TABLE>_{X,Y}_{BEFORE,AFTER}`。

- `--dry-run` 在**同一事务**内跑完整迁移后整体回滚，库内保持 before。
- `REPLAY_CHANGED=0` 时 apply 同样回滚（零写入、不写第二条 `ACCOUNT_MERGE`）。
- X / Y 本地行缺失 → `E_REPLAY_NO_LOCAL_USER`（不建行）；IAM 读取失败 → `exit 1` 且零写入
  （**禁止**把失败当成「无关系」，否则会被判成未授权并静默跳过迁移）。

### 10.4 红线

- **禁止手改生产 DB**：本地镜像只能用 `--replay-account-merge` 重放，禁止直接
  `UPDATE users SET roles=…` 或手工搬 staff 表行。
- **禁止 tuneloop 直连 IAM DB 写入**：IAM 关系的唯一写者是 beaconiam（#529 / #526 口径）。
- 预生产/生产的写入一律需要 Owner 授权与回执（before/after），Agent 不执行生产写操作。
