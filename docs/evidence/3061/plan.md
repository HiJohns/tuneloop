## Accepted Plan — #3061（Rev 1）邀请角色标签单一出口：`role_label` 按 kind+role 归一，禁止回显英文业务码

Tags: bug, code:go, code:js, test-fixture

> **Architect 裁定摘要（只读核对 `origin/develop` @ `13a2fb3cf`）**
>
> 1. **根因已静态定位，且比正文更宽**：`backend/handlers/staff_invite.go:77-82` 的 `roleLabel` 以 **role 值**为键，
>    而 `InviteToMerchant`（`backend/handlers/member_invite_2114.go:417-426`）写入的是 **`role="member"` +
>    `kind="merchant_member"`**；键缺失 → `label = inv.Role`（`:124-127` 的行内兜底）→ 前端原样渲染 `member`。
>    同表还缺 `site_admin`（`ApplySiteMembership` 可写入）、`repair_technician`（`InviteToMerchant` 的维修师分支），
>    且 `platform_staff` 邀请写入 `role="site_member"`（`member_invite_2114.go:514` 注释「结构角色 STAFF」）→
>    当前会被错误显示为「网点员工」。因此**只补 `member` 一个键不够**：判定必须改为 `kind` + `role` 联合解析。
> 2. **同类路径（Check the Neighbors）**：同一「角色码直接透给用户」的形态还有两处用户可见文案，均与本单同一根因、
>    同一修复层：
>    - `staff_invite.go:523` 发给被邀请人的站内消息 →「邀请你加入网点「X」（角色：site_member），是否接受？」；
>    - `member_invite_2114.go:192` 发给商户管理员的申请通知 →「网点「X」申请邀请 Y 加入（角色：site_member）」。
>    两处均在同文件/同包内一行改动，本单同批修复（`SendStaffInvite` 的 `kind` 为空、`role` 为 `site_member`，走 role 表）。
> 3. **修法边界（单一 owner）**：新增 `inviteRoleLabel(kind, role)` 作为**唯一**标签出口（`staff_invite.go`），
>    删除文件内局部 `roleLabel` 映射；**前端不新增任何 kind/role→中文 映射**（PC 侧 `InviteManagement.jsx`
>    的自有 `KIND_LABEL`/`ROLE_LABEL` 是既有 pin，不在本单迁移，见 `## Out of Scope`）。
>    `JoinSiteModal.jsx:72` 已有 `invite.role_label || invite.role` 消费形态**不改**——修后 `role_label` 恒为非空中文，
>    英文残留只可能来自服务端，故负例由 R1 服务端断言 + R2 渲染断言共同钉死。
> 4. **展示结构不变**：商户级 = 标题商户名 + 副标题角色标签；网点级 = 「商户名 · 网点名 · 角色」（`docs/spec/ui/ui.md`
>    §2.6.4 既有约定）。本单不新增 ` · ` 拼接、不改弹窗排版。
> 5. **证据形态**：R1 = 真实生产 handler（httptest）+ 标签表纯函数 + 旧映射缺陷注入（红绿）；R2 = jsdom 真实
>    `render(` 组件；R3 = 单一出口源码守卫。行级不跑全量 `go test ./...`（Gate-Board #2450）。

### 0. 现状核对（只读，`origin/develop` @ `13a2fb3cf`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `backend/handlers/staff_invite.go:77-82` | `roleLabel` 仅 4 键：`site_member` / `merchant_member` / `merchant_staff` / `platform_staff` | 键集与真实 writer 不符（缺 `member`/`site_admin`/`repair_technician`） |
| 2 | `backend/handlers/staff_invite.go:124-127` | `label := roleLabel[inv.Role]`；未命中 → `label = inv.Role` | 兜底把业务码直接回显给用户（缺陷出口） |
| 3 | `backend/handlers/member_invite_2114.go:417-426` | `kind=merchant_member` 默认 `role="member"`；维修师 `role="repair_technician"`；直属员工 `role="merchant_staff"` | 标签必须按 kind 解析（`member` 是 kind 的默认业务码） |
| 4 | `backend/handlers/member_invite_2114.go:509-514` | `kind="platform_staff"`，`role="site_member"`（注释：结构角色 STAFF，O5 复用） | 只按 role 查表 → 平台邀请被显示为「网点员工」（同根因的错标签） |
| 5 | `backend/handlers/member_invite_2114.go:170-176` | `kind="site_member"`，`role=normalizeRole(req.Role)`（可为 `site_admin`；空串可能） | 表缺 `site_admin` → 英文码；空 role 需要 kind 兜底 |
| 6 | `backend/handlers/staff_invite.go:471-474,505-515` | `SendStaffInvite` 未写 `Kind`（空串），role 默认 `site_member` | kind 为空时必须以 role 解析（顺序不能反） |
| 7 | `backend/handlers/staff_invite.go:521-524` | 通知正文 `（角色：%s）` 拼 `role` | 用户可见英文码（同类缺陷） |
| 8 | `backend/handlers/member_invite_2114.go:192` | 申请通知正文 `（角色：%s）` 拼 `inv.Role` | 用户可见英文码（同类缺陷） |
| 9 | `frontend-mobile/src/components/JoinSiteModal.jsx:71-72` | 副标题 `invite.role_label || invite.role`；商户级只渲染标签 | 消费方无本地映射（保持）；服务端修好后即中文 |
| 10 | `backend/handlers/staff_invite_test.go:196-292` | `TestListMyPendingInvitations` 只断言条数 / 商户名 / 不发邀请码 | 无 `role_label` 断言（本缺陷的测试盲区） |
| 11 | `frontend-mobile/scripts/page-smoke/mock-platform.js:24` | `/user/invitations/pending` 固定返回 `{list: []}` | page-smoke 无「邀请条目」渲染用例（测试盲区） |

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 邀请数据真实写入点（唯一）：`InviteToMerchant`、`InvitePlatformStaff`、`ApplySiteMembership`（`backend/handlers/member_invite_2114.go`）与 `SendStaffInvite`（`backend/handlers/staff_invite.go`）；本单标签表必须覆盖这 4 个 writer 的全部 `kind × role` 组合。
  2. 展示契约：`docs/spec/api/api.md:539`（`GET /api/user/invitations/pending` 下发 `merchant_name` 供「商户名（网点名）· 角色」）+ `docs/spec/ui/ui.md` §2.6.4（「加入商户」条目展示约定）。
  3. 修前现象：Issue 正文记录的预生产响应（`kind=merchant_member`,`role=member`,`role_label=member`）。
- **修前基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c '"merchant_member": "商户成员"' backend/handlers/staff_invite.go` = 1（修前：标签表存在且缺 `member` 键）；
  2. `grep -c '"member": "商户成员"' backend/handlers/staff_invite.go` = 0（修前：`member` 键缺失）；
  3. `grep -c 'label = inv.Role' backend/handlers/staff_invite.go` = 1（修前：存在英文码兜底）；
  4. `grep -c '（角色：%s）' backend/handlers/staff_invite.go backend/handlers/member_invite_2114.go` 各 1（修前：两处通知透码）。
- **损坏输入拒绝规则**
  1. 邀请行 `role`/`kind` 为空、为空白、为非 ASCII 值 → 仍必须返回中文兜底（`成员`），禁止 panic、禁止回显原值；
  2. 未知 `kind` + 未知 `role` → 返回兜底 `成员`，不得返回空串（空串会让前端回退到 `invite.role`）；
  3. 不允许通过「删掉/放宽既有断言」换取绿灯：`TestListMyPendingInvitations` 的条数/商户名/邀请码断言逐条保持。
- **工具盲区（登记）**
  1. 标签表是 `map[string]string`，静态 grep 只能守住「唯一 owner」与「无第二份映射」，不能证明取值正确 → 取值由 R1 表驱动用例 + 生产 handler 断言证明；
  2. 通知正文经 `services.Notify` 落 `notifications` 表，R1 直接读表断言（不 mock `Notify`，避免「测了假实现」）；
  3. jsdom 下 `JoinSiteModal` 的 `fetch` 由测试桩接管（`env.apiBaseUrl` 为浏览器实现），不触碰真实网络；
  4. handler 测试的库是 `backend/handlers/main_test.go` 的 `TestMain` 自建模板库 + 克隆 run 库（`tuneloop_test_3061`），因此 `r1` 只依赖一次性测试 PG（`127.0.0.1:15433`），**不读写 dev 库**；若 PG 不可达必须 `RESULT: FAIL`（不得当作 PASS 或 SKIP）；
  5. 本单零 migration、零响应字段集变更（`role_label` 字段已存在，仅修正取值）→ 不涉及结构性契约推导。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 商户级邀请（`kind=merchant_member`,`role=member`）的 `role_label` | `member`（英文） | **翻转**为 `商户成员` | Issue 正文「期望」第 1 条 |
| F2 | 平台邀请（`kind=platform_staff`,`role=site_member`）的 `role_label` | `网点员工`（错标签） | **翻转**为 `平台员工` | §0 第 4 条；kind 优先于被复用的结构 role |
| F3 | 门店管理员申请（`role=site_admin`）的 `role_label` | `site_admin`（英文） | **翻转**为 `网点管理员` | §0 第 5 条 |
| F4 | 维修师邀请（`role=repair_technician`）的 `role_label` | `repair_technician`（英文） | **翻转**为 `维修师傅` | §0 第 3 条 |
| F5 | 未知 role/kind 的 `role_label` | 原样业务码 | **翻转**为兜底 `成员` | 负例要求「不得出现英文 member/merchant_member」 |
| F6 | 网点级邀请（`role=site_member`）的 `role_label` | `网点员工` | **保持** | Issue 正文「期望」第 2 条 |
| F7 | `merchant_staff` 邀请标签 | `商户员工` | **保持**（改字属产品文案变更，不在本单） | 见 D4 |
| F8 | `JoinSiteModal` 的展示结构与 `role_label || role` 消费形态 | 现状 | **保持**（零改动） | 见 D1/D5 |
| F9 | `TestListMyPendingInvitations` 既有断言（条数/商户名/邀请码/过期过滤） | 全绿 | **保持**（零修改） | 本单只补标签断言 |
| F10 | `ListMerchantInvites` 响应的 `role` 原始字段（PC 自渲染） | 现状 | **保持**（不加 `role_label`，避免第二 owner） | 见 `## Out of Scope` |

### 3. 变更点（逐项，含验证方式）

**B1 `backend/handlers/staff_invite.go`：标签唯一出口 + 消费点替换**

1. 删除函数内局部 `roleLabel` 映射（`:77-82`），`ListMyPendingInvitations` 改为
   `label := inviteRoleLabel(inv.Kind, inv.Role)`（去掉 `label = inv.Role` 兜底）。
2. 新增包级实现（同文件，紧随 `newInviteCode()` 之后）：

   ```go
   // #3061：邀请角色 → 用户可见中文标签的**唯一出口**。
   //  1. kind=platform_staff 优先：该 kind 的 role 被结构性复用为 site_member（O5），
   //     按 role 解析会得到「网点员工」（错标签）；
   //  2. 其余按 role 业务码解析（SendStaffInvite 不写 kind，只有 role）；
   //  3. role 未命中时用 kind 兜底（ApplySiteMembership 的 role 可能为空）；
   //  4. 仍未命中返回「成员」——**禁止**回显业务码（#3061 缺陷形态）。
   func inviteRoleLabel(kind, role string) string
   ```

   `inviteRoleLabels`（role 码表）：`site_member`→网点员工、`site_admin`→网点管理员、`member`→商户成员、
   `merchant_member`→商户成员、`merchant_staff`→商户员工、`merchant_admin`→商户管理员、
   `platform_staff`→平台员工、`repair_technician`→维修师傅。
   `inviteKindLabels`（kind 码表）：`site_member`、`merchant_member`、`merchant_staff`、`platform_staff`、
   `repair_technician`（取值同 role 表）。键在解析前做 `strings.ToLower(strings.TrimSpace(...))` 归一。
3. `SendStaffInvite` 通知正文（`:521-524`）改为
   `fmt.Sprintf("邀请你加入网点「%s」（角色：%s），是否接受？", site.Name, inviteRoleLabel("", role))`。

验证：R1（`LABEL_CASES` / `LABEL_MISMATCH` / `RAW_CODE_LEAK` / `NOTIF_SEND_OK` / `NEG_OLD_MAP_RED`）。

**B2 `backend/handlers/member_invite_2114.go`：申请通知正文同批收口**

`ApplySiteMembership` 的 `content`（`:192`）把 `inv.Role` 换成 `inviteRoleLabel(inv.Kind, inv.Role)`；
其余（申请人 / 网点名 / 去重 / 状态机）零改动。

验证：R1（`NOTIF_APPLY_OK`）。

**B3 `backend/handlers/invite_role_label_3061_test.go`（新增，三组生产入口断言）**

1. `TestInviteRoleLabel3061`：14 行 `kind × role` 表（§0 覆盖 4 个 writer 全部组合 + 空值 + 未知码）。
   逐行输出 `I3061_TOKEN LABEL_CASE_<n>=<ok>`；汇总 `LABEL_CASES=14`、`LABEL_MISMATCH=<n>`；
   `RAW_CODE_LEAK` = 结果匹配 `^[a-z][a-z0-9_]*$`（纯 ASCII 业务码）的条数。
2. `TestListMyPendingInvitations3061`：`testfixtures.SetupTestDB` + `testutil.SetDB`；播种 1 个本人用户、
   1 个商户/网点、5 条可见 pending 邀请（`merchant_member+member`、`merchant_staff+merchant_staff`、
   `repair_technician+repair_technician`、`platform_staff+site_member`、`site_member+site_member`）与
   2 条不可见（他人 / 已过期）；`httptest` 调 `GET /api/user/invitations/pending`；
   断言 5 条各自的 `role_label` 逐字等于期望中文，输出 `PENDING_ROWS=5`、`PENDING_LABELS_OK=<0|1>`、
   `PENDING_RAW_LEAK`（`role_label == role` 的条数）。
3. `TestInviteNotificationLabels3061`：复用既有夹具 `setupMemberInvite2114`（同包，`member_invite_2114_test.go:23`）：
   `POST /api/sites/:id/members/apply` 后读 `notifications` 表断言 `invite_application` 正文含「网点员工」
   且不含 ASCII `site_member`；另注册 `POST /api/sites/:id/invites/send`，对既有用户发邀请后读被邀请人通知
   断言正文含「网点员工」且不含 ASCII `site_member`。输出 `NOTIF_APPLY_OK`、`NOTIF_SEND_OK`。
4. 每组用例结束打印 `I3061_TOKEN GO_TEST_DONE=<n>`；runner 以测试进程退出码作为 `GO_TEST_EXIT`。

验证：R1（全部 token + 缺陷注入红绿）。

**B4 `frontend-mobile/scripts/page-smoke/join-invite-role-label-3061.test.jsx`（新增，渲染层证据）**

`render(` `JoinSiteModal`（`frontend-mobile/src/components/JoinSiteModal.jsx`，**源码零改动**），`globalThis.fetch`
桩返回两条邀请：`{site_id:null,name:'卡丹萨',merchant_name:'卡丹萨',role:'member',role_label:'商户成员'}` 与
`{site_id:'site-1',name:'西铁营店',merchant_name:'卡丹萨',role:'site_member',role_label:'网点员工'}`。断言：

- `screen.getByText('商户成员')` 命中 → `RENDER_MERCHANT_OK`；
- 正文含 `西铁营店 · 网点员工` → `RENDER_SITE_OK`；
- 正文不匹配 `member|merchant_member|site_member|repair_technician`（ASCII 业务码）→ `RENDER_NO_RAW_CODE`；
- 用例通过数/失败数由 runner 从 vitest 输出解析 → `VITEST_FAILED` / `VITEST_EXIT`。

**B5 `scripts/verify-3061.sh`（新增证据 runner，`r1` / `r2` / `r3`）**

`. scripts/verify-lib.sh`（#3046 硬要求）与 `. scripts/go-test-guard.sh`（#2852 零用例守卫）；
`verify_lib_provenance 3061` 起首、`verify_lib_finish 3061` 收尾；token 只经 `verify_lib_emit` 输出；
重命令经 `scripts/heavy-run.sh`；不跑全量 `go test ./...`。

- `r1`：一次性测试 PG（`POSTGRES_HOST=127.0.0.1`、`POSTGRES_PORT=15433`、`POSTGRES_USER=tuneloop_user`、
  `POSTGRES_PASSWORD=trust`、`TUNELOOP_TEST_DB=tuneloop_test_3061`、`TUNELOOP_DB_SIMPLE_PROTOCOL=1`；
  `backend/handlers/main_test.go` 的 `TestMain` 会自建模板库并克隆 run 库，**不碰 dev 库**
  `jobmaster-postgres`）→ `cd backend && go test ./handlers -run '^(TestInviteRoleLabel3061|TestListMyPendingInvitations3061|TestInviteNotificationLabels3061)$' -count=1 -v`；
  `gtg_verify_log` 判定「真跑过用例」；
  随后**缺陷注入**：用 `-overlay` 把 `backend/handlers/staff_invite.go` 换成本地副本，并在 `inviteRoleLabel`
  入口插入 `kind = ""`（等价于修前「只按 role 解析」），再跑同一选择器 → 用例必须转红且 `LABEL_MISMATCH>0`
  → `NEG_OLD_MAP_RED=1`（红绿实证）；
- `r2`：`cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/join-invite-role-label-3061.test.jsx`
  （Node 22；本地 `node_modules` 缺失时 `RESULT: FAIL` 并说明，不许 skip 过绿）；
- `r3`：静态守卫（见 R3 断言）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 标签归一（kind+role）与两处通知文案收口 | `backend/handlers/staff_invite.go`、`backend/handlers/member_invite_2114.go`、`backend/handlers/invite_role_label_3061_test.go` | `GET /api/user/invitations/pending`、`POST /api/sites/:id/invites/send`、`POST /api/sites/:id/members/apply` | 修后 HEAD；一次性测试库 `testfixtures.SetupTestDB`；5 条可见邀请 + 2 条不可见 | Go（httptest 生产 handler） | `LABEL_CASES=14`、`LABEL_MISMATCH=0`、`RAW_CODE_LEAK=0`、`PENDING_ROWS=5`、`PENDING_LABELS_OK=1`、`PENDING_RAW_LEAK=0`、`NOTIF_SEND_OK=1`、`NOTIF_APPLY_OK=1`、`NEG_OLD_MAP_RED=1`、`GO_TEST_EXIT=0` | R1（`docs/evidence/3061/R1-role-label.txt`） |
| R2 「加入商户」弹窗渲染中文角色标签（商户级 / 网点级） | `frontend-mobile/src/components/JoinSiteModal.jsx`、`frontend-mobile/scripts/page-smoke/join-invite-role-label-3061.test.jsx` | 组件 `render(`（vitest jsdom，桩 `/user/invitations/pending`） | 修后 HEAD；两条邀请（`role_label` = 商户成员 / 网点员工） | H5 / weapp（jsdom 真实 `render(`） | `RENDER_MERCHANT_OK=1`、`RENDER_SITE_OK=1`、`RENDER_NO_RAW_CODE=1`、`VITEST_FAILED=0`、`VITEST_EXIT=0` | R2（`docs/evidence/3061/R2-join-modal-render.txt`） |
| R3 标签单一出口守卫（无第二份映射、无英文码兜底） | `scripts/verify-3061.sh` | `bash scripts/verify-3061.sh r3` | 修后 HEAD（源码静态结构断言） | 仓库（backend + frontend 源码） | `LABEL_TABLE_OWNERS=1`、`LOCAL_ROLELABEL_MAP=0`、`FRONTEND_INLINE_ROLEMAP=0`、`GUARD_OK=1` | R3（`docs/evidence/3061/R3-guard.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3061.sh r1 > docs/evidence/3061/R1-role-label.txt` | `docs/evidence/3061/R1-role-label.txt` | exit 0；首行 provenance；含 `LABEL_CASES=14`、`LABEL_MISMATCH=0`、`RAW_CODE_LEAK=0`、`PENDING_ROWS=5`、`PENDING_LABELS_OK=1`、`PENDING_RAW_LEAK=0`、`NOTIF_SEND_OK=1`、`NOTIF_APPLY_OK=1`、`NEG_OLD_MAP_RED=1`、`GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 10 token 全为期望值 | 保留修前 role-only 映射 → `LABEL_MISMATCH>0`、`PENDING_MERCHANT_OK` 不成立且 `NEG_OLD_MAP_RED=0`；handler 直接回显 `inv.Role` → `PENDING_RAW_LEAK>0`、`RAW_CODE_LEAK>0`；只改弹窗不改通知 → `NOTIF_SEND_OK=0` 或 `NOTIF_APPLY_OK=0` | dev |
| R2 | `bash scripts/verify-3061.sh r2 > docs/evidence/3061/R2-join-modal-render.txt` | `docs/evidence/3061/R2-join-modal-render.txt` | exit 0；首行 provenance；含 `RENDER_MERCHANT_OK=1`、`RENDER_SITE_OK=1`、`RENDER_NO_RAW_CODE=1`、`VITEST_FAILED=0`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 5 token 全为期望值 | 桩数据把 `role_label` 换成 `member` → `RENDER_NO_RAW_CODE=0`；弹窗只渲染 title 不渲染副标题 → `RENDER_MERCHANT_OK=0`；用例被 skip / 删除 → `VITEST_FAILED`/退出码不符 | dev |
| R3 | `bash scripts/verify-3061.sh r3 > docs/evidence/3061/R3-guard.txt` | `docs/evidence/3061/R3-guard.txt` | exit 0；首行 provenance；含 `LABEL_TABLE_OWNERS=1`、`LOCAL_ROLELABEL_MAP=0`、`FRONTEND_INLINE_ROLEMAP=0`、`GUARD_OK=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | 在 `member_invite_2114.go` 再抄一份中文标签表 → `LABEL_TABLE_OWNERS=2`；恢复 `label = inv.Role` 兜底 → `LOCAL_ROLELABEL_MAP>0`；前端自写 `merchant_member→商户成员` 映射 → `FRONTEND_INLINE_ROLEMAP>0` | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 14 行 `kind × role` 表 + 5 条可见邀请（含 `merchant_member+member`、`platform_staff+site_member`）+ 2 条不可见 + 2 条通知 | `httptest` 调 `GET /api/user/invitations/pending`、`POST /api/sites/:id/invites/send`、`POST /api/sites/:id/members/apply`（`bash scripts/verify-3061.sh r1`） | `docs/evidence/3061/R1-role-label.txt` | 每行标签逐字等于期望中文；5 条待接受邀请条数与 `role_label` 逐条匹配；`role_label != role`；通知正文含中文标签且不含 ASCII 业务码；`-overlay` 旧映射注入后用例转红 | 旧 role-only 映射 → `NEG_OLD_MAP_RED=0`；回显业务码 → `PENDING_RAW_LEAK>0`；漏改通知 → `NOTIF_*_OK=0` |
| R2 | 两条邀请桩（商户级 / 网点级），`role_label` 为中文 | `render(` `JoinSiteModal`（`bash scripts/verify-3061.sh r2`） | `docs/evidence/3061/R2-join-modal-render.txt` | 商户级出现「商户成员」；网点级出现「西铁营店 · 网点员工」；正文无 ASCII 业务码；0 失败用例 | 英文标签桩 → `RENDER_NO_RAW_CODE=0`；副标题缺失 → `RENDER_MERCHANT_OK=0` |
| R3 | 修后源码树（backend 标签表 + frontend 消费点） | `bash scripts/verify-3061.sh r3` | `docs/evidence/3061/R3-guard.txt` | 中文标签表定义恰好 1 处；`staff_invite.go` 无 `roleLabel[` 局部映射；目标前端文件不含角色业务码 | 第二份标签表 → `LABEL_TABLE_OWNERS=2`；前端自写映射 → `FRONTEND_INLINE_ROLEMAP>0` |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3061`）。
- **section order**：provenance → token 行（`NAME=<整数>`）→ `RESULT: PASS|FAIL`；对账失败必须落 `RESULT: FAIL`。
- **ID set**：R1 = 10 token、R2 = 5 token、R3 = 4 token；不得增删（新增/改名须同批改计划）。
- **语言**：token 名全大写英文，取值整数；禁用 `>=`/字符串取值（`verify_lib_emit` 会拒绝）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=` / `FULL_GATE_NEW_FAILURES=` / `PANIC_COUNT=` → P20 判红（本单不跑全量）。
- **用户面语义行**：R1 的 `role_label` 断言对象是**用户可见中文名词**（商户成员/网点员工/平台员工/维修师傅/网点管理员），不得与业务码相等。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3061/R1-role-label.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3061/R2-join-modal-render.txt` | 同上 |
| `docs/evidence/3061/R3-guard.txt` | 同上 |
| `docs/evidence/3061/pre-ready-3061.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3061/evidence.json`：`schema_version=1`、`issue=3061`、`build`/`commit`/`dirty=false`/`plan_sha256`；每行与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | go-test | httptest 生产 handler + 标签纯函数表 + `-overlay` 缺陷注入（红绿） |
| R2 | render | jsdom 真实 `render(` 组件，断言用户可见文案 |
| R3 | static | 源码结构断言（单一 owner / 无英文码兜底；非 UI 行为断言，Owner 豁免见 D7） |

### 10. Decision Lock

| # | 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|---|---|---|---|---|
| D1 | 标签**唯一 owner** = 后端 `inviteRoleLabel(kind, role)`（`staff_invite.go`）；前端不新增 kind/role→中文 映射；`JoinSiteModal` 源码零改动 | Architect | 本计划接受即锁定 | 前端新增映射 → R3 `FRONTEND_INLINE_ROLEMAP>0` 判红；后端再抄一份 → `LABEL_TABLE_OWNERS=2` |
| D2 | `kind=platform_staff` 优先于 role（其 role 被结构性复用为 `site_member`） | Architect | 本计划接受即锁定 | 不实现该优先级 → R1 `PENDING_LABELS_OK=0`（平台邀请显示「网点员工」） |
| D3 | 未知 `kind`/`role` 兜底 `成员`，**禁止**回显业务码；新增角色码必须同批补表 | Architect | 本计划接受即锁定 | 保留英文兜底 → `RAW_CODE_LEAK>0`；返回空串 → 前端会回退 `invite.role`（缺陷复现） |
| D4 | `merchant_staff` 标签保持既有文案「商户员工」（与 PC「商户直属员工」的措辞差异不在本单） | Architect | 本计划接受即锁定 | 顺手改字 = 未请求的文案变更；如需统一另立 Issue |
| D5 | 展示结构不变：商户级「标题=商户名 + 副标题=角色标签」，网点级「商户名 · 网点名 · 角色」；不新增 ` · ` 拼接 | Architect | 本计划接受即锁定 | 改排版 → R2 断言需重写且超出 Issue 期望范围 |
| D6 | `SendStaffInvite` / `ApplySiteMembership` 两处用户可见通知文案同批改为标签（同类路径，非 scope creep） | Architect | 本计划接受即锁定 | 不改 → Issue 同一缺陷在消息中心复现（`NOTIF_*_OK=0`） |
| D7 | R3 为源码静态守卫（`evidence_type: static`），**UI static exemption（Owner 豁免）**，沿用 #3031 D5 / #2703 D6；R2 必须有真实 `render(` | Architect / Owner | R3 不承载 UI 行为断言 | 若要求 R3 也做渲染断言 → 与 R2 重复且无法证明「无第二份映射」 |
| D8 | 全量 `go test ./...` / `npm run smoke` 交批次 gate #2450；行级只跑本单 3 个 Go 用例 + 1 个 vitest 文件 | Architect | 本计划接受即锁定 | 行级跑全量 → P20/E_LOCAL_FULL_SUITE 判红 |
| D9 | `historical_baseline` = 修前「`role_label` 回显 `member`／平台邀请显示网点员工」；`target_semantics` = 「4 个 writer 的 kind×role 全部映射到中文标签，未知码兜底成员」 | Architect | 本计划接受即锁定 | 混用两套口径 → 审计按合同错误处理 |
| D10 | 不拆分：5 个文件 = 2 个生产文件（同包、同一标签出口）+ 2 个测试文件 + 1 个证据 runner，属于不可分割的最小可验收集合（拆开会出现「改了实现没有回归测试」或「测试先于实现」） | Architect | 本计划接受即锁定 | 若要求按文件拆分 → 子任务之间必然共享 `inviteRoleLabel` 契约，回 Architect 重新评估 |

### 11. Out of Scope

- 不改 `frontend-mobile/src/components/JoinSiteModal.jsx`（消费形态 `role_label || role` 保持）；不改弹窗排版/文案。
- 不迁移 PC 既有标签 pin：`frontend-pc/src/pages/InviteManagement.jsx` 的 `KIND_LABEL` / `ROLE_LABEL` 与 `frontend-pc/src/utils/staffForm.js` 的 `ROLE_LABELS` 保持一致，迁移归既有单一 owner 收敛任务。
- 不给 `GET /api/admin/invites` 增加 `role_label`（PC 自渲染；新增会造成第二 owner）。
- 不改 `docs/spec/api/api.md` / `docs/spec/ui/ui.md`：`role_label` 是既有字段，本单仅修正取值，不新增契约面（若要把标签词表写进核心文档，另立 Issue）。
- 不改 `staff_invites` 表结构 / 状态机 / 去重规则 / 通知投递时机。
- 不本地跑全量 `go test ./...`、`npm run smoke`、`build:weapp`（归批次 gate #2450）。

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 「加入商户」商户级条目显示英文 `member` | `kind=merchant_member` 写入 `role=member` | `roleLabel` 以 role 为键，缺 `member` 键后行内兜底回显原值 | 既有 `TestListMyPendingInvitations` 不校验 `role_label` | 平台/维修师/网点管理员邀请 | 后端标签出口 | R1 `PENDING_LABELS_OK=1`（修前 0） | 表驱动 14 行组合 + `RAW_CODE_LEAK=0` |
| 平台邀请显示「网点员工」 | `kind=platform_staff` 但 `role=site_member` | 只按 role 解析，忽略 kind | 无 kind×role 交叉用例 | 所有复用结构 role 的 kind | 后端标签出口（kind 优先） | R1 平台行断言（`PENDING_LABELS_OK`） | D2 + 组合表固定该行 |
| 网点管理员申请显示英文 `site_admin` | `ApplySiteMembership` 传 `role=site_admin` | 表缺 `site_admin` 键 | 无该角色用例 | 直属员工/商户管理员 | 后端标签出口 | R1 `LABEL_MISMATCH=0` | 覆盖 4 个 writer 的全部角色码 |
| PC 消息中心「网点「X」申请邀请 Y 加入（角色：site_member）」 | `ApplySiteMembership` 通知拼 `inv.Role` | 文案直接透出业务码 | 既有测试只断言通知条数 | 被邀请人站内消息 | 后端标签出口 | R1 `NOTIF_APPLY_OK=1`（修前 0） | D6 同批修复 + 通知正文断言 |
| 被邀请人站内消息「（角色：site_member）」 | `SendStaffInvite` 通知拼 `role` | 同上 | 无 | 申请通知 | 后端标签出口 | R1 `NOTIF_SEND_OK=1` | 同上 |
| 新增邀请类型后再次出现英文码 | 新 writer 未登记标签键 | 兜底策略是「回显原值」而非「中文兜底」 | 无「不得输出纯 ASCII 业务码」断言 | 全部邀请展示面 | 后端标签出口 | R1 `RAW_CODE_LEAK=0` | D3 兜底 + `RAW_CODE_LEAK` 断言 |
| 两端各写一份标签表后口径漂移 | 前端图省事硬编码 | 缺单一 owner 守卫 | 无静态守卫 | PC `InviteManagement` 既有 pin | 后端标签出口 | R3 `FRONTEND_INLINE_ROLEMAP=0` | D1 + R3 |
| 只修弹窗、漏修通知 | 只按 Issue 描述改一处 | 未做同类路径扫描 | 无同类路径清单 | 两处通知文案 | 后端标签出口 | R1 双 NOTIF token | Bug Reflection 同批修复 |
| 证据只做 `grep` 就宣告通过 | 验收形态漂移 | 静态探针替代生产入口 | 无生产入口断言 | 全部 | 证据 | R1 来自 httptest 生产 handler、R2 真实 `render(` | G0 + Evidence Contract |

### 13. Files（变更文件清单）

- `backend/handlers/staff_invite.go`（标签唯一出口 + 受邀通知文案）
- `backend/handlers/member_invite_2114.go`（申请通知文案）
- `backend/handlers/invite_role_label_3061_test.go`（新增：14 行标签表 + 生产 handler + 通知断言）
- `frontend-mobile/scripts/page-smoke/join-invite-role-label-3061.test.jsx`（新增：组件真实 `render(`）
- `scripts/verify-3061.sh`（新增：r1/r2/r3 证据 runner）
- `frontend-mobile/src/components/JoinSiteModal.jsx`（只读引用：R2 渲染断言对象，本单零改动）
- `docs/evidence/3061/plan.md`
- `docs/evidence/3061/R1-role-label.txt`
- `docs/evidence/3061/R2-join-modal-render.txt`
- `docs/evidence/3061/R3-guard.txt`
- `docs/evidence/3061/pre-ready-3061.json`
- `docs/evidence/3061/evidence.json`
- `docs/evidence/3061/work-summary.md`
- `docs/evidence/3061/changed-files.txt`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3061.sh r1`（Go 生产 handler + 缺陷注入）/ `r2`（vitest 渲染）/ `r3`（静态守卫）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3061 --summary-file docs/evidence/3061/work-summary.md --changed-files docs/evidence/3061/changed-files.txt --evidence-file docs/evidence/3061/evidence.json --report docs/evidence/3061/pre-ready-3061.json`
- 全量：`go build ./...` 本地执行；`go test ./...` 与 `npm run smoke` 由 Gate-Board #2450 波次承担。

### Workload

- Size: M
- Basis: 5 个实现/测试/工具文件（2 个后端消费点 + 1 个新增 Go 契约测试 + 1 个新增前端渲染测试 + 1 个证据 runner）＋ 3 条证据行；仅改既有字段取值，无 migration、无新端点、无跨仓依赖
- Confidence: high（根因已由 4 个 writer 的 kind/role 写入点静态确证；同类两处通知文案同包内可验证）

*Model: DeepSeek V4.1 Flash 1017*

