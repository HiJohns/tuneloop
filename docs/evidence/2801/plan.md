## Accepted Plan — #2801 [Follow-up] PC 成员 Modal 消费 `deferred_roles`：ui.md 承诺的「已添加，激活后自动分配权限」落地

Tags: code, code:test, code:doc

> **Follow-up of #2788**（`followup:acceptance`，fingerprint `a36ac8355aa8`）。#2788 把 `deferred_roles`（pending 账号角色顺延）
> 写进 `docs/spec/ui/ui.md:3089`，但前端从未消费该字段；#2788 当时的「不可达」判定被本单证伪（见 §可达性证明）。
>
> **方案裁定**：采纳 Follow-up 的 **选项 ①（实现提示）**，不采纳选项 ②（回改 ui.md 删除承诺）——
> 因为该分支**在现网入口可达**（下节证据），删文档等于把「管理员看不到顺延提示」固化成规范。

### 1. 结论与范围

1. 新增单一判定源 `frontend-pc/src/utils/deferredRoles.js`（`pendingActivationNotice(data)`），把 `data.deferred_roles`
   的语义收在一处；页面只消费，不各自解析。
2. `SiteMemberManagement.jsx`（网点 + 中转网点共用）与 `MerchantMemberManagement.jsx`（商户成员）的
   **绑定既有账号（`user_ids`）成功分支**调用该判定，命中即 `message.info('已添加，激活后自动分配权限')`
   （与 ui.md 逐字一致），**不产生失败告警**；`role_errors` 仍走 `message.warning`。
3. 新建用户（`new_users`）分支**不消费** `deferred_roles`：该路径的所有通道（`auto_generate` / 手填密码）都是**直接激活**，
   IAM bind 不会排队 → 加了即不可达代码（D4 + R2 守卫 `NEW_USERS_BRANCH_UNTOUCHED=1`）。
4. `docs/spec/ui/ui.md` §成员管理区 `:3089` **保留承诺原文**，补两句精度：`deferred_roles` 只可能出现在「绑定既有 pending 账号」
   路径；商户成员管理（`MerchantMemberManagement.jsx`）同规则。
5. 证据执行器 `scripts/verify-2801.sh`（r1–r5）+ 5 份产物 + `evidence.json`。

**明确不做**：不改后端（`deferred_roles` 契约与门闩由 #2788 交付，本单只消费）；不改 H5/weapp（无该成员管理 UI）；
不改 `resolveErrorMessage` / `apiError` 传输层；不新增前端测试运行器。

### 2. 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | ui.md 已承诺：`deferred_roles` **不产生失败告警**，仅提示「已添加，激活后自动分配权限」 | `docs/spec/ui/ui.md:3089` |
| 2 | `SiteMemberManagement.jsx` 的绑定既有账号分支成功后只 `message.success('成员已绑定')` + `role_errors` 告警，**无 `deferred_roles` 分支** | `frontend-pc/src/components/SiteMemberManagement.jsx:217-236` |
| 3 | `MerchantMemberManagement.jsx` 同形（`user_ids` 绑定成功只提示「管理员已添加」+ `role_errors`） | `frontend-pc/src/components/MerchantMemberManagement.jsx:249-262` |
| 4 | 后端三端点均透出 `deferred_roles`（response `data`） | `backend/handlers/site_member.go:154-158`、`backend/handlers/transit_site_admin.go:479-482`、`backend/handlers/merchant_member.go:481-484` |
| 5 | `deferred_roles` 由 IAM bind「排队」（`queued`）触发，reason 恒为 `pending_activation`；此时**不**写 `role_errors` | `backend/handlers/site_member_common.go:354-372` |
| 6 | 新建用户路径的密码模式判定决定直接激活（`auto_generate` ⇒ 生成密码 + 直接激活；手填密码 ⇒ 直接激活） | `backend/handlers/site_member_common.go:70-160`（`decidePasswordMode` 一族）；`#2788` D1/D2 |
| 7 | 既有 pending 账号通过 `user_ids` 绑定 → bind 排队 → `deferred_roles` | `backend/handlers/member_password_modes_2788_test.go:291-330`（`TestAddMember2788_ExistingPendingUserDefersRoles`，token `CASE_B_*`） |

### 3. 可达性证明（#2788「不可达」判定的证伪）

链路：`GET /api/users/check` → 命中既有 pending 用户 → 「改为绑定现有用户」→ `POST …/members {user_ids}` → bind 排队 → `deferred_roles`。

| 环节 | 条件 | 证据（只读核对） |
|---|---|---|
| ① pending 用户能被检索到 | `/users/check` 的本地查询**不带** `status` 过滤，仅 `deleted_at IS NULL AND (phone/email/username)` | `backend/handlers/user_staff.go:2107-2129`；响应 `data.exists/data.user`（`:2175-2181`） |
| ② UI 提供绑定入口 | 命中即标红「已注册」+「改为绑定现有用户」，切到只读确认 + 提交 `user_ids` | `SiteMemberManagement.jsx:134-149`（`checkField`）、`:217-224`（`existing` 分支） |
| ③ 后端不为该路径短路 | P2/P3 门控对 `merchant_admin` / `system_admin` / `platform_staff` 与 `site.Type == "transit"` 放行 | `backend/handlers/site_member_common.go:185-192` |
| ④ bind 排队 → 顺延 | `queued == true` → `DeferredRoles` 追加、`role_errors` 不写 | `backend/handlers/site_member_common.go:354-372` |
| ⑤ 测试已钉死该响应 | 用例断言 `CASE_B_DEFERRED=1` / `CASE_B_ASSIGN=0` / `CASE_B_ROLE_ERRORS=0` | `backend/handlers/member_password_modes_2788_test.go:323-327`（R3 复跑） |

→ 结论：**REACHABLE**（管理员级 + 中转网点 + 同租户 pending 账号），ui.md 的承诺应被实现，而非删除。

### 4. 变更点

**B1. 新增单一判定源 `frontend-pc/src/utils/deferredRoles.js`**

```js
// #2801：pending 账号角色顺延（#2788 D2 契约：data.deferred_roles[{user_id,template_code,reason}]）
// 单一来源：deferred_roles 的语义只在本文件解析，页面禁止重复判断（守卫见 R2）。
export const PENDING_ACTIVATION_NOTICE = '已添加，激活后自动分配权限'

export function pendingActivationNotice(data) {
  const roles = Array.isArray(data?.deferred_roles) ? data.deferred_roles : []
  return roles.length > 0 ? PENDING_ACTIVATION_NOTICE : ''
}
```

- 纯函数、无副作用、无 import（`node --test` 可直接跑）；`''` 表示「无需提示」。
- 容忍损坏输入（`null` / 非数组 / 缺字段）→ `''`，不抛错。

**B2. `frontend-pc/src/components/SiteMemberManagement.jsx`（网点 + 中转共用）**

- 顶部：`import { pendingActivationNotice } from '../utils/deferredRoles';`
- `formMode === 'existing'` 成功分支（`:222-236`）在 `role_errors` 告警之后追加：
  ```js
  const deferredNotice = pendingActivationNotice(response.data);
  if (deferredNotice) message.info(deferredNotice);
  ```
- 不改该分支的 `message.success('成员已绑定')`、`role_errors → message.warning` 与刷新顺序（`fetchMembers()` / `onRefresh`）。

**B3. `frontend-pc/src/components/MerchantMemberManagement.jsx`（商户成员，同规则）**

- 同样的 import + `existing` 成功分支（`:253-262`）追加同一 3 行；不改 `message.success('管理员已添加')` 与 `role_errors` 分支。
- 理由（邻居检查）：`POST /admin/merchants/:id/members` 同样透出 `deferred_roles`（`merchant_member.go:481-484`），
  只修网点侧会留下同类用户可见缺口。

**B4. 测试（`node --test`，PC 既有基建）**

- `frontend-pc/tests/deferredRoles-2801.test.mjs`（单元）：5 形态 + 文案逐字 + `''` 语义；每条断言把 token 打到 stdout。
- `frontend-pc/tests/deferredRolesWiring-2801.test.mjs`（接线守卫，**UI 行证据**）：
  - 每个组件**恰 1 处** `pendingActivationNotice(response.data)`，且位于 `formMode === 'existing'` 分支内，
    紧邻 `message.info(`；
  - 两个 `.jsx` 内**不得**出现 `deferred_roles` 字面量（单源约束，防止第二份解析）；
  - `new_users` 分支未引入该调用；`role_errors` 仍为 `message.warning`（既有语义不变）。

**B5. 文档 `docs/spec/ui/ui.md`（核心）§成员管理区 `:3089`**

- 保留原句不变；补两点精度（同一 bullet 内追加）：
  - `deferred_roles` 只可能出现在**绑定既有 pending 账号**（`user_ids`）路径；新建用户路径走密码模式，不会顺延；
  - 商户成员管理（`MerchantMemberManagement.jsx`，`POST /admin/merchants/:id/members`）同规则。

**B6. `scripts/verify-2801.sh`（r1–r5 证据生成器）**

- 首行 provenance `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，末行 `# RESULT=PASS|FAIL`；
- 重命令（`go test` / `npm run build` / `node --test`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁，#2651）；
- `r3` 用一次性 PG（`POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433`，不可达 → `exit 2` 基础设施错误，禁止连 dev 库）；
- Node 取 `$HOME/.nvm/versions/node/v22.*/bin`（缺失 → `RISK:no-node-v22` + fail，不静默跳过，沿用 `verify-2733.sh:78-83`）；
- `tmp/` 不作证据，全部产物落 `docs/evidence/2801/`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 提示判定纯函数：5 形态 + 损坏输入 | `frontend-pc/src/utils/deferredRoles.js`、`frontend-pc/tests/deferredRoles-2801.test.mjs` | `bash scripts/verify-2801.sh r1`（`node --test`） | `data` = ①`deferred_roles:[{…}]` ②字段缺失 ③空数组 ④`deferred_roles` + `role_errors` 并存 ⑤`null`/非数组 | PC（node --test，无渲染） | ①返回「已添加，激活后自动分配权限」（逐字）②③⑤返回 `''`④仍返回提示（不因 `role_errors` 判失败） | R1 |
| R2 UI 接线（两组件 existing 分支消费、单源、`new_users` 不动）—— `evidence_type: static`（PC 无组件测试运行器，Architect/Owner 豁免见 D6） | `frontend-pc/src/components/SiteMemberManagement.jsx`、`frontend-pc/src/components/MerchantMemberManagement.jsx`、`frontend-pc/tests/deferredRolesWiring-2801.test.mjs` | `bash scripts/verify-2801.sh r2`（`node --test` 源码结构断言） | `formMode === 'existing'` 绑定既有 pending 账号成功（20100 + `deferred_roles`） | PC（静态结构断言 + 接线守卫） | 每文件恰 1 处 `pendingActivationNotice(response.data)` 且位于 existing 分支并紧跟 `message.info(`；两 `.jsx` 内 `deferred_roles` 字面量计数为 0；`new_users` 分支无该调用；`role_errors` 仍 `message.warning` | R2 |
| R3 端点响应复验（可达性 + 契约未被改坏） | 后端 handler（既有 #2788 用例，不改代码） | `bash scripts/verify-2801.sh r3`（`go test ./handlers -run 'TestAddMember2788_(ExistingPendingUser|LegacyInvite)DefersRoles'`） | ①既有 pending 账号 `user_ids` 绑定 ②新用户邀请分支 | backend（一次性 PG） | `CASE_B_DEFERRED=1`、`CASE_B_ASSIGN=0`、`CASE_B_REASON=pending_activation`、`CASE_B_ROLE_ERRORS=0`、`CASE_B_LOCAL_STATUS=pending`、`CASE_A_DEFERRED=1` | R3 |
| R4 静态检查 + PC 构建 | 3 个前端文件（2 组件 + 1 工具） | `bash scripts/verify-2801.sh r4`（`npx eslint` + `npm run build`，PC） | 修后工作树 | PC（vite build） | `ESLINT_EXIT=0`、`NO_UNDEF=0`、`PC_BUILD_EXIT=0` | R4 |
| R5 文档口径（承诺保留 + 精度补充） | `docs/spec/ui/ui.md` | `bash scripts/verify-2801.sh r5` | 修后文本 | 文档 | `UI_DEFERRED_NOTICE_KEPT=1`、`UI_PENDING_PATH_CLARIFIED=1`、`UI_MERCHANT_SAME_RULE=1` | R5 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 5 个 `data` 形态（见矩阵 R1 列） | `pendingActivationNotice`（两组件生产调用的同一函数） | `docs/evidence/2801/R1-notice-unit.txt` |
| R2 | 修后两个 `.jsx` 源文件 + 守卫解析出的分支片段 | 组件源码的 `existing` 成功分支（`user_ids` 提交路径） | `docs/evidence/2801/R2-wiring.txt` |
| R3 | 既有 pending 账号（`fake.markPending`）+ 本地 pending `users` 行 + site/tenant seed | `SiteMemberHandler.AddMember`（`POST /api/sites/:id/members`） | `docs/evidence/2801/R3-endpoint.txt` |
| R4 | 修后干净树 + `frontend-pc/node_modules` 就绪 | `npx eslint`（3 文件）+ `npm run build`（`frontend-pc`） | `docs/evidence/2801/R4-build.txt` |
| R5 | 修后 `ui.md` | `bash scripts/verify-2801.sh r5`（文本断言） | `docs/evidence/2801/R5-docs.txt` |

### Assertions

- R1：`NODE_TEST_EXIT=0`、`NOTICE_TEXT_OK=1`、`NOTICE_ABSENT_EMPTY=1`、`NOTICE_EMPTY_ARR_EMPTY=1`、`NOTICE_WITH_ROLE_ERRORS=1`、`NOTICE_GARBAGE_EMPTY=1`。
- R2：`NODE_TEST_EXIT=0`、`SITE_EXISTING_CONSUMES=1`、`MERCHANT_EXISTING_CONSUMES=1`、`CALLSITE_COUNT_SITE=1`、`CALLSITE_COUNT_MERCHANT=1`、`DEFERRED_LITERAL_OUTSIDE_UTIL=0`、`NEW_USERS_BRANCH_UNTOUCHED=1`、`ROLE_ERRORS_WARNING_KEPT=1`。
- R3：`GO_TEST_EXIT=0`、`CASE_B_DEFERRED=1`、`CASE_B_ASSIGN=0`、`CASE_B_REASON=pending_activation`、`CASE_B_ROLE_ERRORS=0`、`CASE_B_LOCAL_STATUS=pending`、`CASE_A_DEFERRED=1`。
- R4：`ESLINT_EXIT=0`、`NO_UNDEF=0`、`PC_BUILD_EXIT=0`。
- R5：`DOCS_EXIT=0`、`UI_DEFERRED_NOTICE_KEPT=1`、`UI_PENDING_PATH_CLARIFIED=1`、`UI_MERCHANT_SAME_RULE=1`。
- 负例（必须判红，不得恒真）：
  - 把 `pendingActivationNotice` 改成「非空即返回」而不判 `deferred_roles`（例如判 `data` 非空）→ R1 `NOTICE_ABSENT_EMPTY` 变 0 → 判红；
  - 组件里直接写 `data?.deferred_roles?.length`（绕过单源）→ R2 `DEFERRED_LITERAL_OUTSIDE_UTIL` ≥ 1 → 判红；
  - 把提示接到 `new_users` 分支 → R2 `NEW_USERS_BRANCH_UNTOUCHED` 变 0 → 判红；
  - 用 `message.warning`/`message.error` 承载该提示（变成失败告警）→ R2 `ROLE_ERRORS_WARNING_KEPT=1` 仍成立但 `SITE_EXISTING_CONSUMES` 断言要求 `message.info(` 相邻 → 判红；
  - 删掉 ui.md 承诺原句（选方案 ② 的半成品）→ R5 `UI_DEFERRED_NOTICE_KEPT` 变 0 → 判红。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2801.sh r1` | `docs/evidence/2801/R1-notice-unit.txt` | 首行 provenance + exit 0；含 `NODE_TEST_EXIT=0`、`NOTICE_TEXT_OK=1`、`NOTICE_ABSENT_EMPTY=1`、`NOTICE_EMPTY_ARR_EMPTY=1`、`NOTICE_WITH_ROLE_ERRORS=1`、`NOTICE_GARBAGE_EMPTY=1` | PASS（6 个 token 全为期望值） | 缺字段也弹提示 / 空数组弹提示 / 有 `role_errors` 时提示丢失 → FAIL | dev |
| R2 | `bash scripts/verify-2801.sh r2` | `docs/evidence/2801/R2-wiring.txt` | 首行 provenance + exit 0；含 `NODE_TEST_EXIT=0`、`SITE_EXISTING_CONSUMES=1`、`MERCHANT_EXISTING_CONSUMES=1`、`CALLSITE_COUNT_SITE=1`、`CALLSITE_COUNT_MERCHANT=1`、`DEFERRED_LITERAL_OUTSIDE_UTIL=0`、`NEW_USERS_BRANCH_UNTOUCHED=1`、`ROLE_ERRORS_WARNING_KEPT=1` | PASS（8 个 token 全为期望值） | 任一组件未接、组件内自解析 `deferred_roles`、误接 `new_users` 分支 → FAIL | dev |
| R3 | `bash scripts/verify-2801.sh r3` | `docs/evidence/2801/R3-endpoint.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`CASE_B_DEFERRED=1`、`CASE_B_ASSIGN=0`、`CASE_B_REASON=pending_activation`、`CASE_B_ROLE_ERRORS=0`、`CASE_B_LOCAL_STATUS=pending`、`CASE_A_DEFERRED=1` | PASS（7 个 token 全为期望值） | 端点不再透出 `deferred_roles`、pending 账号被写 `role_errors`、assign 被调用 → FAIL | dev |
| R4 | `bash scripts/verify-2801.sh r4` | `docs/evidence/2801/R4-build.txt` | 首行 provenance + exit 0；含 `ESLINT_EXIT=0`、`NO_UNDEF=0`、`PC_BUILD_EXIT=0` | PASS（3 个 token 全为期望值） | ESLint `no-undef`（漏 import）、构建失败 → FAIL | dev |
| R5 | `bash scripts/verify-2801.sh r5` | `docs/evidence/2801/R5-docs.txt` | 首行 provenance + exit 0；含 `DOCS_EXIT=0`、`UI_DEFERRED_NOTICE_KEPT=1`、`UI_PENDING_PATH_CLARIFIED=1`、`UI_MERCHANT_SAME_RULE=1` | PASS（4 个 token 全为期望值） | 承诺原句被删、未标注 pending 路径、未写商户同规则 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2801.sh`（`r1`–`r5`；首行 provenance、`FIX_REF` 可覆盖锚点、重命令经 `heavy-run.sh`、
  一次性 PG `127.0.0.1:15433`、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，其后 `GENERATED_AT_HEAD=<HEAD sha>` 与 `FIX_REF=<fix sha>`。
- 逐条清单（全部位于 `docs/evidence/2801/`）：
  - `docs/evidence/2801/R1-notice-unit.txt`
  - `docs/evidence/2801/R2-wiring.txt`
  - `docs/evidence/2801/R3-endpoint.txt`
  - `docs/evidence/2801/R4-build.txt`
  - `docs/evidence/2801/R5-docs.txt`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | unit | `node --test` 纯函数（无渲染、无 DB） |
| R2 | static | 源码结构断言（接线守卫）——PC 无组件测试运行器，D6 豁免 |
| R3 | runtime | 一次性 PG + 真实 handler（`POST /api/sites/:id/members` 共同实现） |
| R4 | build | `npx eslint`（3 文件）+ `npm run build`（PC） |
| R5 | doc | `ui.md` 文本断言 |

### Input Truth & Tool Preflight

- **Source of truth**
  - 契约（响应字段） = `backend/handlers/site_member.go:154-158`、`transit_site_admin.go:479-482`、`merchant_member.go:481-484`
    （`data.deferred_roles[{user_id,template_code,reason}]`，`reason` 恒 `pending_activation`）；
  - 文案 = `docs/spec/ui/ui.md:3089`（「已添加，激活后自动分配权限」逐字，不得改写）；
  - 语义 = #2788 D2/D4（顺延 ≠ 失败，`role_errors` 只记真实失败）。
- **实施前差异核对（先跑，结果写进 Work Summary）**
  - `grep -n "deferred_roles" frontend-pc/src -r` → 实施前应只有 0 命中（实施后仅 `utils/deferredRoles.js`）；
  - `grep -n "pendingActivationNotice" frontend-pc/src -r` → 实施前 0（实施后 2 处组件 + 1 处定义 + 测试）；
  - `grep -n "message.warning" frontend-pc/src/components/{Site,Merchant}MemberManagement.jsx` → 保留原样（R2 断言）；
  - `git diff --stat <fix>` 只应出现：2 个组件、1 个新 util、2 个新测试、`docs/spec/ui/ui.md`、`scripts/verify-2801.sh`、`docs/evidence/2801/*`。
- **损坏输入拒绝规则**
  - `data` 为 `null` / `deferred_roles` 非数组 → 返回 `''`（不抛错，不弹提示）；
  - `deferred_roles` 为空数组 → `''`（后端在无顺延时**不返回**该键，空数组属防御分支，语义同「无」）；
  - 后端 `role_errors` 与 `deferred_roles` 并存 → 两者各自提示（失败告警 + 顺延提示），不得互相吞掉。
- **工具盲区（必须由 Work Summary 记录）**
  - `node --test` 只证明纯函数与源码结构，**不证明真机可见性**；PC 无组件测试运行器（`frontend-pc/package.json`
    无 vitest/jsdom/@testing-library）→ 真机/浏览器回评归 PASS 时创建的 `[Ops-Followup of #2801]`（`waitForConfirm`）；
  - `analyze` 阶段只读代码与文档，不跑 `npm build` / `go test`（轻节点口径，#123）。

### Decision Lock

| ID | 项 | 裁定 | 状态 |
|---|---|---|---|
| D1 | 方案选择（实现 vs 回改文档） | **实现（选项 ①）**：§3 已证明链路可达（`merchant_admin`/`system_admin`/`platform_staff`/中转网点 + 同租户 pending 账号）；回改 ui.md 会把「无提示」固化成规范 | 本计划锁定 |
| D2 | 解析单一来源 | `frontend-pc/src/utils/deferredRoles.js` 是 `deferred_roles` 语义唯一 owner；组件内禁止出现 `deferred_roles` 字面量（R2 守卫） | 本计划锁定 |
| D3 | 提示形态与文案 | `message.info('已添加，激活后自动分配权限')`，与 ui.md 逐字一致；**不得**用 `message.warning`/`message.error`（那是失败告警） | 本计划锁定 |
| D4 | `new_users` 分支是否也消费 | **不消费**：该路径密码模式恒直接激活，IAM bind 不排队，消费分支不可达（加了即死代码） | 本计划锁定 |
| D5 | 商户成员管理是否同修 | **同修**（`MerchantMemberManagement.jsx`）：同一端点契约、同一用户可见缺口（邻居检查）；ui.md 补一句 | 本计划锁定 |
| D6 | UI 行证据形态 | PC 无组件测试运行器（`frontend-pc/package.json` 无 vitest/jsdom/@testing-library）→ UI 行 `evidence_type: static` + **Architect/Owner 豁免**（沿用 #2485 D6 / #2733 D9 惯例）；真实浏览器/真机回评由 PASS 时的 `[Ops-Followup of #2801]` 承担 | Architect + Owner 豁免 |
| D7 | 全量回归 | Gate Scope local + 看板 #2450（OPEN + `type:batch`）；本单只跑定向 `node --test` + 定向 `go test` + PC 构建 | Architect + Owner |
| D8 | 证据一律由 `scripts/verify-2801.sh` 生成，重命令经 `heavy-run.sh`，`tmp/` 不作证据 | 一次性 PG `127.0.0.1:15433`，不可达 → `exit 2` | 本计划锁定 |

### Out of Scope

- 后端 `deferred_roles` 契约/门闩实现（#2788 已交付，本单不改后端代码，仅复验）。
- H5 / weapp 的成员管理（无该 UI；两端口径见 `docs/cases/h5-weapp-differences.md`，本单不涉及差异）。
- 撤回 ui.md 承诺（选项 ②）：不采纳（D1）。
- 新增前端测试运行器（vitest/jsdom/@testing-library）到 `frontend-pc`：不在本单（D6 用豁免路径，避免 lockfile 大改）。
- `DirectMemberManagement.jsx` / `StaffManagement.jsx`：走邀请 API（`/sites/:id/invites/send` 等），**不返回** `deferred_roles` → 无该缺口。
- `deferred_roles` 的**后端**语义演进（例如顺延后自动补分配）：归 beaconiam/后端后续，不在本单。

### Workload

- Size: S
- Basis: 1 个新纯函数（约 8 行）+ 2 个组件各 3 行接线 + 2 个 `node --test` 文件 + 1 份核心文档 2 句 + 1 个证据脚本（5 模式）+ 5 条证据行 + 证据包；无后端改动、无 migration、无新依赖
- Confidence: high（契约与门控均在代码中逐行核对；测试基建 `node --test` 为仓库既有）

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 文档承诺未接线 | ui.md 写了提示，前端从未消费 → 管理员绑定 pending 账号后无任何提示 | B2/B3 接线 + R2 守卫 `*_EXISTING_CONSUMES` |
| 「不可达」判定未验证 | #2788 以「现网入口不产生 pending 成员」推断不可达，漏了**绑定既有 pending 账号**与 `user_ids` 路径 | §3 逐环节可达性证明（5 步）+ R3 复跑端点用例 |
| 同一语义多处解析 | 若两个组件各写一遍 `data?.deferred_roles?.length` → 迟早分叉 | D2 单源 `pendingActivationNotice` + R2 `DEFERRED_LITERAL_OUTSIDE_UTIL=0` |
| 失败与顺延混淆 | 把顺延提示写成 warning/error，会重演 #2788 的「假失败信号」 | D3 只用 `message.info`；R2 `ROLE_ERRORS_WARNING_KEPT=1` |
| 为写提示造死代码 | 在 `new_users` 分支也加提示，看似「更完整」，实际不可达 | D4 + R2 `NEW_USERS_BRANCH_UNTOUCHED=1` |

### 既有断言/夹具变更清单（语义变更必备）

| 位置 | 旧期望/旧输入 | 新期望/新输入 | 理由 |
|---|---|---|---|
| `docs/spec/ui/ui.md:3089` | 承诺句（保留） | **原文保留** + 追加「只出现在绑定既有 pending 账号路径」「商户成员同规则」 | 语义精度提升；不改承诺内容（R5 `UI_DEFERRED_NOTICE_KEPT=1`） |
| `backend/handlers/member_password_modes_2788_test.go` | `TestAddMember2788_*` 断言 | **不改**（本单只复跑，作为端点证据） | 后端契约不变 |
| `SiteMemberManagement.jsx` / `MerchantMemberManagement.jsx` 既有 `message.success` / `role_errors` 分支 | 原样 | **原样**（仅新增 `message.info` 分支） | 不改变既有成功/告警语义（R2 断言保留） |

### Files（变更文件清单）

- `frontend-pc/src/utils/deferredRoles.js`
- `frontend-pc/src/components/SiteMemberManagement.jsx`
- `frontend-pc/src/components/MerchantMemberManagement.jsx`
- `frontend-pc/tests/deferredRoles-2801.test.mjs`
- `frontend-pc/tests/deferredRolesWiring-2801.test.mjs`
- `docs/spec/ui/ui.md`
- `scripts/verify-2801.sh`
- `docs/evidence/2801/plan.md`
- `docs/evidence/2801/R1-notice-unit.txt`
- `docs/evidence/2801/R2-wiring.txt`
- `docs/evidence/2801/R3-endpoint.txt`
- `docs/evidence/2801/R4-build.txt`
- `docs/evidence/2801/R5-docs.txt`
- `docs/evidence/2801/evidence.json`
- `docs/evidence/2801/pre-ready-2801.json`

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md`（核心）§成员管理区 `:3089` | 已承诺「`deferred_roles` 不产生失败告警，仅提示『已添加，激活后自动分配权限』」，但未说明该字段出现在哪条路径，也未覆盖商户成员管理 | 保留承诺句；追加「`deferred_roles` 只可能出现在**绑定既有 pending 账号**（`user_ids`）路径；新建用户路径走密码模式不会顺延」+「商户成员管理（`MerchantMemberManagement.jsx`，`POST /admin/merchants/:id/members`）同规则」 | 本单把承诺落地到代码；文档需与实现的路径边界一致，避免下次再出现「文档领先实现」的漂移 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 全量 `go test ./...` 与 PC 全量构建不在本单行级执行（#2651）：本单跑定向 `node --test`、定向 `go test ./handlers -run '…2788…'`、`npx eslint`、`npm run build`（PC），全量由 develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）。

## Dependencies

- 无

Model: DeepSeek V4.1 Flash 1017

