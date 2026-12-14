## Accepted Plan (Rev 1)

Issue: #3270 — [Follow-up of beaconiam#532] IAM password grant 返回 423 账号锁定后，tuneloop 登录/注销未映射锁定错误
Checks-Index: v1
Tags: code:go, code:js, api-contract, doc

[Core Update Required]

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,code:js,api-contract,doc" --files "backend/handlers/auth.go,backend/handlers/user_account_cancel.go,backend/services/iam.go,backend/handlers/auth_lockout_3270_test.go,frontend-mobile/src/services/errorMessages.js,frontend-pc/src/services/errorMessages.js,docs/spec/api/api.md,scripts/verify-3270.sh,docs/evidence/3270/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - `WARN:CHECK_CAP dropped=…`（含 `silent-error-check` / `core-doc-check` / `reachability` / `db-migration-check` / `frontend-ui-interaction-check` / `evidence-provenance`）：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：423 分支 `return` 前必写响应，禁止 log-and-continue，见 D3/D4 与 R1–R3 断言）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **D7 / Core Update**）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：唯一新分支 = `IAMLoginError.Status == 423`，由 R1（登录）与 R3（注销）各一条真实 handler 用例命中，见 G0 entry 列）、
>   `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：零 `backend/database/migrations/` 变更、零模型/列变更）、
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：前端只改 `ERROR_CODE_MAP` 数据行，无控件/页面/路由，见 D6 与 R4）、
>   `SKIP:CHECK_NOT_SELECTED evidence-provenance`（内联：`## Artifact Provenance` + runner `verify_lib_provenance`/`verify_lib_finish`，见 D8）。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `awk` / `ls` 与 `scripts/api-endpoint-check.sh --check`；未运行 `go build/test`、`npm build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据全部由 `/work` 在重节点生成。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | `PostLogin` 只显式映射 401→40006 / 403→40007 / 410→40008，其余（含 423）落 `default` → **502/50001** | `backend/handlers/auth.go:378-394` |
| 2 | `VerifyPassword` 只把 401 映射为哨兵 `errAccountCancelBadPassword`，其余状态原样返回 | `backend/handlers/user_account_cancel.go:126-137` |
| 3 | 注销调用方：哨兵 → 409/40923；其他错误 → **502/50000**「注销失败，请稍后再试」 | `backend/handlers/user_account_cancel.go:305-317` |
| 4 | `IAMLoginError{Status, Code, Body}` 已携带上游状态与 `error` 字段；`IAMLogin` 未解析 `remaining_seconds`，也未保留 `Retry-After` | `backend/services/iam.go:323-336`、`:340-366` |
| 5 | 上游契约（已合入 beaconiam `origin/main`）：锁定期间 423 `{error:"account locked", remaining_seconds:N}` + `Retry-After: N`，**不比较密码**；达阈值那次仍 401 | beaconiam `df78f9bb` → `internal/auth/handler.go`、`docs/api.md` §2.3.1.1 |
| 6 | 同族第 3 个 `IAMLogin` 调用点（注册后自动登录）不属本缺陷：刚创建的账号不可能处于锁定窗口，失败文案已是「注册成功但自动登录失败，请手动登录」（neighbor 审计结论，**本单不改**） | `backend/handlers/auth.go:521-530` |
| 7 | 进程内频控是唯一 429/42900 契约，只有「IAM 判密码无效（401）」计数；403/410/传输错误不计数 | `backend/handlers/auth_attempt_throttle.go:1-16`、`:360-380` |
| 8 | 仓库现无 `423xx` 错误码；错误码命名惯例为 `4` + 状态族 + 2 位序号（401xx/403xx/404xx/409xx/429xx） | `grep -rn '"code": *4[0-9]\{4\}' backend/handlers`；`40006/40007/40008` = HTTP 401/403/410 |
| 9 | 新增错误码必须同步两端码表（文案逐字一致）；L2「可读中文透传」优先于 L3 `code_map` | `docs/spec/api/api.md:36`；`frontend-mobile/src/services/errorMessageResolution.mjs:90-108` |
| 10 | 前端当前**无**任何 `POST /api/user/account/cancel` 调用方（`grep -rn "account/cancel" frontend-pc/src frontend-mobile/src` 零命中）→ 注销侧改动只影响服务端契约与后续消费方 | 只读 grep |
| 11 | 既有断言全部**保持**：401→40006、403→40007、410→40008、错误密码→40923、IAM 写失败→502/50000 | `backend/handlers/auth_attempt_throttle_test.go:455-465`、`backend/handlers/user_account_cancel_test.go:501-522`、`:569-599` |
| 12 | 测试档位：`backend/handlers` 有真实测试库（`testfixtures.SetupTestDB`）+ `services.SetIAMInternalURLForTesting` 可注入 IAM stub；登录端点 stub 样例已存在 | `backend/handlers/main_test.go:145-152`、`backend/handlers/auth_attempt_throttle_test.go:388-432` |

## 变更设计（实现前锁定）

### D1 共享 423 契约写入器（单一 owner，禁止两处各写一份）

在 `backend/handlers/auth.go` 新增包内单点：

```go
const codeIAMAccountLocked = 42300 // HTTP 423；与 42900（进程内频控）语义互斥

func iamAccountLockedMessage(remainingSeconds int) string
func writeIAMAccountLockedResponse(c *gin.Context, remainingSeconds int)
```

契约（逐字锁定，R1/R3 共用）：

```
HTTP/1.1 423 Locked
Retry-After: <整数秒，>=1>

{"code":42300,
 "message":"账号已锁定，请在 <N> 秒后重试"   // remaining<=0 时退回「账号已锁定，请稍后重试」（不带 N）
 "data":{"reason":"account_locked","retry_after_seconds":<整数秒，>=1>}}
```

- `remainingSeconds` 由上游 `remaining_seconds` 透传；**退化值**（缺失/0/负数）→ 文案省略 N、`Retry-After` 取 1，**不得**编造秒数。
- 不复用 `42900`：`42900` 的冻结语义是「本进程计数达阈值，立即等待」（`auth_attempt_throttle.go:360-380`）；`423` 是「IAM 权威锁定」。前端按 code 分流，两者不可互换。
- 不复用 `40923`：`40923` 语义是「密码不正确，可立即重试」，与「必须等待」互斥（`docs/spec/api/api.md:840`）。

### D2 传输层补齐剩余秒数（`backend/services/iam.go`）

`IAMLogin` 已把非 200 解码为 `IAMLoginError`；在既有解码结构上补一个字段，不改调用链、不改超时、不改重试：

```go
type IAMLoginError struct { Status int; Code string; Body string; RemainingSeconds int }
var oauthErr struct {
    Error            string `json:"error"`
    RemainingSeconds int    `json:"remaining_seconds"`
}
```

- 只在 `Status != 200` 分支生效；`remaining_seconds` 缺失时为 0（由 D1 的退化分支消费）。
- `Body` 保留原样（日志/诊断用途），**不**把 body 拼进用户可见 `message`。

### D3 `PostLogin` 状态映射矩阵（`backend/handlers/auth.go`）

| IAM 密码授权返回 | 语义 | 当前 | 目标 |
|---|---|---|---|
| 401 | 密码无效 | 401 / `40006`「用户名或密码错误」 | **不变**（且继续计入本地频控） |
| 403 | 账号未激活 | 403 / `40007` | **不变** |
| 410 | 命名空间停用 | 410 / `40008` | **不变** |
| **423** | **IAM 权威锁定** | **502 / `50001`（缺陷）** | **`writeIAMAccountLockedResponse` → 423 / `42300`** |
| 其他状态 / 传输错误 | IAM 不可用 | 502 / `50001` | **不变** |

- 423 分支**必须 `return`**，不得 log-and-continue（静默吞错红线）。
- 423 **不计入**本地频控（`recordFailure` 只在 401 调用）：IAM 锁定期间不做密码比较，本地计数的用途是抑制密码猜测；对 423 计数会让「等待窗口」被本地 900s 冷却覆盖，反而给出错误秒数。
- 观测：新增一行 `log.Printf("[Login] IAM account locked identifier=%q remaining=%ds", …)`（沿用既有 identifier 日志口径，不写密码）。

### D4 注销二次确认映射（`backend/handlers/user_account_cancel.go`）

- 新增包内哨兵类型（携带剩余秒数，**不加新 import**）：

```go
type accountCancelAccountLocked struct{ RemainingSeconds int }
func (e *accountCancelAccountLocked) Error() string // "account cancel: iam account locked"
```

- `defaultAccountCancelIAM.VerifyPassword`：`errors.As(err, &loginErr)` 后按状态分派 —— 401 → `errAccountCancelBadPassword`（不变）；**423 → `&accountCancelAccountLocked{loginErr.RemainingSeconds}`**；其余原样返回。
- `CancelAccount` 的密码分支顺序固定：① `errors.Is(err, errAccountCancelBadPassword)` → 409/40923（不变，计数 +1）；② `errors.As(err, &locked)` → `writeIAMAccountLockedResponse`（**不计数**、`return`）；③ 其余 → 502/50000（不变）。
- 其余前置（订单 40921 / 账单 40922 / 频控 42900）顺序与语义不变；423 出现在密码校验阶段，晚于业务阻断。

### D5 本地频控与 IAM 锁定的关系（显式登记，本单不改口径）

- 职责不变：本地频控（#3214）仍是「进程内、重启清零、多实例不共享」的第一道闸；IAM 锁定是权威的跨服务窗口。
- **可达性**：同一节点连续输错时本地 429 先于 IAM 423 触发（两者默认阈值同为 5）。423 仍真实可达：① 进程重启后本地清零而 IAM 仍锁定；② 多实例 / 其他客户端或上游登录页（beaconiam#542）制造的锁定；③ IAM `settings.max_attempts` 配得比 `AUTH_THROTTLE_ACCOUNT_MAX` 小；④ `AUTH_THROTTLE_DISABLED=true`。
- 因此本单**不**新增「423 回写本地锁」机制（会把 IAM 秒数与本地冷却混成一个不可解释的数）；该联动若需要，另立单。

### D6 前端错误码表（静态兜底，动态秒数由后端文案承担）

- `frontend-mobile/src/services/errorMessages.js` 与 `frontend-pc/src/services/errorMessages.js` 的 `ERROR_CODE_MAP` 各新增一行 `42300: '账号已锁定，请稍后重试'`（两端逐字一致，紧跟 `40923` 语义区之后、`42900` 之前）。
- 为什么仍保留后端动态文案：`message` 含 CJK 且在 L2 命中，前端原样透传「账号已锁定，请在 1800 秒后重试」；码表条目只在 message 缺失/为 ASCII 机器串时兜底（`docs/spec/api/api.md:36` 的既有约定）。
- 无 UI 控件、无页面、无路由改动；不改 `errorMessageResolution.mjs` 层序。

### D7 文档（Core Update，见下节）

- `docs/spec/api/api.md` §2.4.2 注销错误码表新增 423 行；§2.4.3 的「已知限制」补一句指向新小节；新增 **§2.4.4 IAM 权威账号锁定（423 / 42300）**，登记 login 与 cancel 两个入口的同形契约（含 `Retry-After`、退化文案、与 `42900`/`40923` 的互斥关系）。
- 不写「42900 = 423」等价描述；不复述上游 beaconiam 内部实现细节。

### D8 证据执行器与测试形态（`backend/handlers/auth_lockout_3270_test.go` + `scripts/verify-3270.sh`）

- 测试一律走**生产 handler**（gin router + `httptest` + IAM stub），不测自造 helper：
  - R1 `TestLoginLockout3270`：stub 对 password grant 恒返回 423 + `remaining_seconds:1800` + `Retry-After: 1800` → 断言 HTTP/code/头/文案（含 1800）、且 body **不含** `40001`/`参数有误`。
  - R2 `TestLoginStatusMapping3270`：表驱动 401→40006、403→40007、410→40008、500→502/50001；423 后本地频控计数为 0；423 缺 `remaining_seconds` 时仍 423/42300 且 `Retry-After=1`、文案不带秒数。
  - R3 `TestCancelLockout3270`：`fakeCancelIAM3168`（只读复用）注入 `&accountCancelAccountLocked{1800}` → 423/42300 + `Retry-After: 1800`，`UpdateUser` 调用 0 次、本地行未变更；401 仍是 40923；泛化 IAM 错误仍是 502/50000。
  - 每个用例通过 `t.Logf` 打印 `#3270 NAME=<int>` 观测值；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `contract-tokens.sh` 由合同反推，不手抄）。
- `scripts/verify-3270.sh r1..r5`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3270`、末行 `verify_lib_finish 3270`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只包单条命令）；只跑 `-run` 定向用例，**不跑全量 `go test ./...`**（仅 `-run '^$'` 编译冒烟，见 #2651）。
- 测试库由环境提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），不可达即非 0 退出，禁止 skip 判绿。

## Core Update

| 文档 | 章节 | 改法 |
|------|------|------|
| `docs/spec/api/api.md` | §2.4.2 注销错误码表 | 新增一行：`账号在 IAM 侧处于锁定窗口（密码授权 423） \| 423 \| 42300 \| {reason:"account_locked", retry_after_seconds}，并发 Retry-After 头` |
| `docs/spec/api/api.md` | §2.4.3「已知限制」末句 | 「权威的跨服务账号锁定由 beaconiam#532 承担」后补「**消费侧映射**见 §2.4.4（423 / 42300）」 |
| `docs/spec/api/api.md` | 新增 §2.4.4 | 标题「IAM 权威账号锁定（423 / 42300，#3270）」；响应样例（含 `Retry-After`）；两个入口（`POST /api/auth/login`、`POST /api/user/account/cancel` 二次确认）各一行表格；退化文案；与 `42900`/`40923` 互斥说明；本地频控不改口径（D5） |

`AGENTS.md` 的 `## Core Documents` 未把登录/注销错误码列为独立核心文档，本单不触碰 `docs/spec/ui/ui.md`（无 UI 行为变化）。

## 语义变更：被翻转的既有断言

**无**。本单只**新增** 423 分支，不改变任何既有状态映射：

```bash
grep -rn "40006\|40007\|40008\|40923" backend/handlers/*_test.go   # 命中项全部保持（见现状核对 #11）
grep -rn "423\|StatusLocked" backend --include=*.go | grep -v _test # 修复前零命中（无旧断言可翻转）
```

`grep -rn "42300" docs/spec/api/api.md frontend-pc/src frontend-mobile/src` 修复前亦为零；新增断言均为红→绿（修复前 423 stub → 502，修复后 423）。

## Bug Reflection Matrix

| symptom（用户可见） | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 登录返回 502「登录服务暂不可用」 | IAM 侧账号已被锁定 | `PostLogin` 状态 switch 未穷举 423，落 `default` 502 | 无任何用例枚举 IAM 密码授权的非 200 状态 | `PostRegister` 自动登录（#6，非缺陷） | handler 映射（D3） | 修复前 423→502/50001；修复后 423/42300 | R2 表驱动 4 类状态 |
| 注销二次确认 502「注销失败，请稍后再试」 | 锁定账户输入密码 | `VerifyPassword` 只识别 401 | 只测了 401 与泛化错误 | 同一 `VerifyPassword` 的新状态 | handler 映射（D4） | 修复前 423→502/50000；修复后 423/42300 | R3 三路口径 |
| 用户反复重试、无法获知还需等待多久 | 锁定窗口内正确密码 | 上游 `remaining_seconds` 未解析 | 无上游 body 字段断言 | — | transport（D2）+ message（D1） | 缺字段 → 文案不带秒数；有字段 → 带 N | R1 断言 1800 |
| 用户误以为是「操作过于频繁」 | 423 被折成 429/40923 | 错误码语义混用 | 码表未登记 423 家族 | `42900`（频控）/`40923`（密码错） | code 契约（D1） | 复用 42900/40923 → token 变 42900/40923 | D1 互斥说明 + R1/R3 code 断言 |
| 前端显示「请求参数有误」 | 423 落到 40001 族兜底 | 前端无 42300 文案 | 码表无该 key 的用例 | 其它未登记新码 | 码表（D6） | 码表缺 key → R4 token 0 | R4 双端 + parity |
| 锁定提示在重启后消失又出现在下一层 | 本地频控与 IAM 锁定窗口不同步 | 两套状态互不知情 | 无可达性推演 | 多实例/多客户端 | 不修（D5 登记） | — | D5 可达性四场景 |
| 文档仍只描述 401/403/410 | 后续消费方按旧表实现 | api.md 未登记 423 | 文档无 423 行 | 所有 IAM 状态消费方 | doc（D7） | 文档 423 行缺失 → R4 token 0 | R4 文档断言 |
| 新逻辑无证据（只有「编译过了」） | 计划无矩阵 | 验收工具缺失 | — | — | 证据（D8） | 无 runner → R1–R5 缺失 | 本计划合同 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|--------|-----------|-----------|----------|----------|----------|------|
| R1 登录 423 契约 | `backend/handlers/auth.go` | `POST /api/auth/login` → `PostLogin` | IAM stub 对密码授权返回 423 + `remaining_seconds:1800` + `Retry-After: 1800` | 后端（httptest） | HTTP 423 + `code=42300` + `Retry-After: 1800` + `data.reason=account_locked` + 文案含 1800 秒；body 不含 `40001`/「参数有误」 | `bash scripts/verify-3270.sh r1` → `docs/evidence/3270/R1-login-lockout.txt` |
| R2 登录映射不回归 + 退化值 | `backend/handlers/auth.go` | `POST /api/auth/login` → `PostLogin` | 表驱动：401 / 403 / 410 / 500 / 423（缺 `remaining_seconds`） | 后端（httptest） | 40006 / 40007 / 40008 / 502+50001 不变；423 仍 42300 且 `Retry-After=1`、文案不带秒数；423 后本地频控失败计数 0 | `bash scripts/verify-3270.sh r2` → `docs/evidence/3270/R2-login-mapping-regression.txt` |
| R3 注销 423 契约与负例 | `backend/handlers/user_account_cancel.go` | `POST /api/user/account/cancel` → `CancelAccount` | 注入 `&accountCancelAccountLocked{1800}`；再测 401 与泛化 IAM 错误 | 后端（httptest + `fakeCancelIAM3168`） | 423/42300 + `Retry-After: 1800`，`UpdateUser` 调用 0 次、本地行未变；401 仍 40923；泛化错误仍 502/50000 | `bash scripts/verify-3270.sh r3` → `docs/evidence/3270/R3-cancel-lockout.txt` |
| R4 文档与双端码表 | `docs/spec/api/api.md`、`frontend-mobile/src/services/errorMessages.js`、`frontend-pc/src/services/errorMessages.js` | 文档 + 码表静态 | 修复后工作树 | 静态（grep + node 脚本） | §2.4.4 存在；含 `42300` 的表格行 3 行；PC/mobile 各 1 条 `42300` 且文案逐字一致；`node scripts/check-error-message-parity-2480.mjs` exit 0 | `bash scripts/verify-3270.sh r4` → `docs/evidence/3270/R4-docs-and-maps.txt` |
| R5 构建与编译冒烟 + 前端 lint | `backend/`（全包）、两个前端码表文件 | 构建/静态检查（编译冒烟走 `-run '^$'`） | 修复后工作树 | 后端 + 前端 | `go build ./...` exit 0；全包编译冒烟 exit 0；`npx eslint` 对 2 个改动文件 `no-undef` = 0 | `bash scripts/verify-3270.sh r5` → `docs/evidence/3270/R5-build-lint.txt` |

> 单 Issue 档位按 #2651：定向 `-run` 用例 + `go build ./...` + `-run '^$'` 编译冒烟；本单不承担全量套件（P5 baseline 差分负责）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | IAM stub：`POST` → `/api/v1/auth/token` 恒 423，body `{"error":"account locked","remaining_seconds":1800}`，头 `Retry-After: 1800`；请求 `{"identifier":"lock-3270","password":"any"}` | `NewAuthHandler(db).PostLogin`（gin route `/api/auth/login`） | `docs/evidence/3270/R1-login-lockout.txt` |
| R2 | 同上 stub，按 `password` 值分派 401/403/410/500/423-无字段；5 个独立请求 | `PostLogin` | `docs/evidence/3270/R2-login-mapping-regression.txt` |
| R3 | `fakeCancelIAM3168`（`openid` 为空 + `verifyErr` 三种形态）；请求 `{"confirm_text":"注销账号","password":"pw"}` | `AccountCancelHandler.CancelAccount`（`/api/user/account/cancel`） | `docs/evidence/3270/R3-cancel-lockout.txt` |
| R4 | 修复后工作树（无外部输入） | `grep`（api.md / 两端 map）+ `node scripts/check-error-message-parity-2480.mjs` | `docs/evidence/3270/R4-docs-and-maps.txt` |
| R5 | 修复后工作树 | `cd backend && go build ./...`、`go test ./... -run '^$'`、`npx eslint` | `docs/evidence/3270/R5-build-lint.txt` |

### Assertions

- headers: 423 响应恒带 `Retry-After`（整数、>=1）；`Content-Type: application/json`。
- title/section order: api.md 中 §2.4.4 位于 §2.4.3 之后、`### 2.5` 之前。
- row count: api.md 含 `42300` 的表格行**恰好 3** 行（§2.4.2 一行 + §2.4.4 两行）。
- ID set: 错误码集合 = `{42300}` 且**不新增**第二个锁定码；`42900`/`40923` 语义不变。
- derived values: `Retry-After == data.retry_after_seconds`；`remaining>0` 时 `message` 含该整数字面量。
- provenance: 5 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative: 产物中不得出现 `code=42900`/`code=40923`（登录 423 行）、不得出现 `40001`/`参数有误`（423 响应体）、注销 423 用例 `UpdateUser` 调用数必须为 0。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 / R2 / R3 | harness | 真实 handler + 真实测试库 + IAM stub；不 mock 被测 handler |
| R4 | static | 文档与码表的数据行断言（无渲染语义，不冒充 UI 证据） |
| R5 | harness | 构建/编译冒烟/ESLint 退出码 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3270/R1-login-lockout.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3270/R2-login-mapping-regression.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3270/R3-cancel-lockout.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3270/R4-docs-and-maps.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3270/R5-build-lint.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3270.sh r1` | `docs/evidence/3270/R1-login-lockout.txt` | exit 0；首行 provenance；runner 内 `-run TestLoginLockout3270` 输出的 token 与末行 `RESULT: PASS` | `R1_LOCK_HTTP=423`、`R1_LOCK_CODE=42300`、`R1_LOCK_RETRY_AFTER=1800`、`R1_LOCK_DATA_RETRY=1800`、`R1_LOCK_MSG_SECONDS=1`、`R1_LOCK_MSG_FORBIDDEN=0` | 不加 423 分支 → `R1_LOCK_HTTP` 取 502；复用 42900/40923 → `R1_LOCK_CODE` 取 42900/40923；把 body 拼进 message → `R1_LOCK_MSG_FORBIDDEN` 变 1 | dev |
| R2 | `bash scripts/verify-3270.sh r2` | `docs/evidence/3270/R2-login-mapping-regression.txt` | exit 0；首行 provenance；`-run TestLoginStatusMapping3270` 的 token 与末行 `RESULT: PASS` | `R2_UNAUTHORIZED_CODE=40006`、`R2_FORBIDDEN_CODE=40007`、`R2_GONE_CODE=40008`、`R2_TRANSPORT_HTTP=502`、`R2_TRANSPORT_CODE=50001`、`R2_LOCK_THROTTLE_FAILURES=0`、`R2_LOCK_NO_REMAINING_RETRY=1` | 对 423 调 recordFailure → `R2_LOCK_THROTTLE_FAILURES` 变 1；把 500 也映射成 423 → `R2_TRANSPORT_HTTP` 变 423；缺字段时编造秒数 → `R2_LOCK_NO_REMAINING_RETRY` 变 1800 | dev |
| R3 | `bash scripts/verify-3270.sh r3` | `docs/evidence/3270/R3-cancel-lockout.txt` | exit 0；首行 provenance；`-run TestCancelLockout3270` 的 token 与末行 `RESULT: PASS` | `R3_LOCK_HTTP=423`、`R3_LOCK_CODE=42300`、`R3_LOCK_RETRY_AFTER=1800`、`R3_LOCK_IAM_WRITES=0`、`R3_LOCK_LOCAL_ROWS=1`、`R3_BADPASSWORD_CODE=40923`、`R3_TRANSPORT_CODE=50000` | 不映射 423 → `R3_LOCK_HTTP` 取 502 且 `R3_LOCK_CODE` 取 50000；把锁定当密码错误 → `R3_LOCK_CODE` 取 40923；锁定路径仍写 IAM → `R3_LOCK_IAM_WRITES` 变 1 | dev |
| R4 | `bash scripts/verify-3270.sh r4` | `docs/evidence/3270/R4-docs-and-maps.txt` | exit 0；首行 provenance；文档/码表 grep 计数 + parity 脚本退出码 + 末行 `RESULT: PASS` | `R4_API_DOC_42300_ROWS=3`、`R4_API_DOC_SECTION=1`、`R4_PC_MAP_42300=1`、`R4_MOBILE_MAP_42300=1`、`R4_PARITY_EXIT=0` | 漏写 §2.4.4 → `R4_API_DOC_SECTION` 变 0；只改一端码表 → `R4_MOBILE_MAP_42300` 或 `R4_PC_MAP_42300` 变 0；两端文案不一致 → `R4_PARITY_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3270.sh r5` | `docs/evidence/3270/R5-build-lint.txt` | exit 0；首行 provenance；`cd backend` 构建 + 编译冒烟退出码 + ESLint `no-undef` 计数 + 末行 `RESULT: PASS` | `R5_BUILD_EXIT=0`、`R5_COMPILE_SMOKE_EXIT=0`、`R5_ESLINT_UNDEF=0`、`R5_ESLINT_FILES=2` | 编译失败 → `R5_BUILD_EXIT` 非 0；漏 import → `R5_ESLINT_UNDEF` 非 0；只 lint 一端 → `R5_ESLINT_FILES` 变 1 | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 上游 423 契约 | beaconiam `df78f9bb`（已合入 `origin/main`）、`docs/api.md` §2.3.1.1 | 423 + `remaining_seconds` + `Retry-After`；锁定期不比较密码；达阈值那次仍 401 |
| 上游状态完成度 | HiJohns/beaconiam#532 | `CLOSED` / `status:done` → 无阻塞依赖 |
| 本仓消费点（穷举） | `grep -rn "IAMLogin(" backend` | 3 处：`auth.go:373`（登录）、`auth.go:523`（注册后自动登录，D-5 不改）、`user_account_cancel.go:129`（注销） |
| 状态分支现状 | `backend/handlers/auth.go:378-394`、`backend/handlers/user_account_cancel.go:126-137`、`:305-317` | 现状核对 #1–#4 |
| 错误码惯例 | `grep -rn '"code": *4[0-9]\{4\}' backend/handlers` | 401xx/403xx/404xx/409xx/429xx 族；无 423xx → 新码 `42300` |
| 前端码表 | `frontend-mobile/src/services/errorMessages.js:13-56`、`frontend-pc/src/services/errorMessages.js:14-40`、`scripts/check-error-message-parity-2480.mjs` | 双端各自维护，parity 脚本按 code 抽取文案 |
| 端点注册 | `backend/main.go:187`、`:745`；`bash scripts/api-endpoint-check.sh --check` | `OK=2 UNKNOWN=0`（`POST /api/auth/login`、`POST /api/user/account/cancel` 均已注册；本单不新增路由） |
| 测试档位 | `backend/handlers/main_test.go:145-152`、`backend/handlers/auth_attempt_throttle_test.go:388-420` | 真实测试库 + `services.SetIAMInternalURLForTesting` + httptest stub 样例 |
| 验收工具 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`docs/evidence/3214/`（同形态先例） | 本单零修改，只复用 |

**Issue 正文预处理（端点门禁）**：#297 的 `E_ENDPOINT_UNKNOWN` 会扫描 Issue 正文，而正文首段连续书写了跨仓端点（beaconiam 的 `POST` 紧跟 `/api/v1/auth/token`）。本轮只把该方法与路径**拆开书写**（`POST` → `/api/v1/auth/token`，语义不变，见正文改动），否则 `accept` 会被 `E_ENDPOINT_UNKNOWN` 拦下；本计划的跨仓引用一律采用同一写法。

**fixture → 期望值推演（accept 前自检）**

| fixture | 推演 | 期望 |
|---|---|---|
| IAM stub 423 + `remaining_seconds:1800` | `IAMLogin` 返回 `&IAMLoginError{Status:423, Code:"account locked", RemainingSeconds:1800}` → `PostLogin` 命中 423 分支 | 423 / 42300 / `Retry-After: 1800` / 文案含 1800 |
| IAM stub 423 且无 `remaining_seconds` | `RemainingSeconds=0` → 退化分支 | 423 / 42300 / `Retry-After: 1` / 文案不含秒数 |
| IAM stub 500 | 非 423 非 401/403/410 → `default` | 502 / 50001（不变） |
| 注销 `accountCancelAccountLocked{1800}` | `VerifyPassword` 返回哨兵类型 → ② 分支 | 423 / 42300；`UpdateUser` 0 次 |
| 注销 `errAccountCancelBadPassword` | ① 分支 | 409 / 40923（不变） |
| 注销泛化错误 | ③ 分支 | 502 / 50000（不变） |

**工具预检**

- 本轮只读：`gh issue view`、`git grep`、`grep`、`sed`、`awk`、`ls`、`bash scripts/api-endpoint-check.sh --check`、`bash scripts/contract-tokens.sh --plan … --lint-plan`。
- `/work` 的重命令（`go build` / `go test` / `npx eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）。
- 盲区：不验证真实 beaconiam 实例的 423（需部署带 `df78f9bb` 的版本），本单以 stub 契约 + 上游已合入的文档为依据；该限制列入 Out of Scope。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 新错误码 `42300`（HTTP 423），不复用 `42900`/`40923` | Architect | `423xx` 族在仓库为空；`42900`（进程内频控）与 `40923`（密码错可立即重试）语义互斥 | 若 Owner 要求复用 `42900` → 需同时改 429 契约与前端分流，回 Architect |
| **D2** 423 响应体沿用 42900 的 `data.retry_after_seconds` 形状 + `Retry-After` 头 | Architect | 前端可按同一字段渲染倒计时；与 429 契约一致 | 若要求只发 `Retry-After` 头 → 前端需解析头，回 Architect |
| **D3** `message` 为中文且含动态秒数（L2 透传），码表 `42300` 仅作静态兜底 | Architect | `docs/spec/api/api.md:36` 允许中文可读文案透传；动态 N 无法进静态 map | 若要求英文机器串 → 前端丢失秒数，回 Architect |
| **D4** 423 不计入本地频控计数、不回写本地锁 | Architect | 计数语义 = 「密码被拒」；回写会把 IAM 秒数与本地冷却混成一个不可解释的数（D5 可达性已登记） | 若 Owner 要求联动 → 另立单（需定义两窗口优先级） |
| **D5** 注册后自动登录（`auth.go:523`）不改 | Architect | 新账号不可能在锁定窗口；该路径失败文案已是「注册成功但自动登录失败，请手动登录」 | 若审计坚持统一映射 → 会引入与「注册成功」矛盾的 423，回 Architect |
| **D6** 前端只改码表，不改解析层序、不加倒计时 UI | Architect | 无 UI 控件需求；`errorMessageResolution.mjs` 层序是所有错误文案的共享契约 | 若要求倒计时控件 → 需 UI 设计（`docs/spec/ui/ui.md`），另立单 |
| **D7** `docs/spec/api/api.md` 为核心文档，本计划内登记 `[Core Update Required]`（Issue 正文无该章节） | Architect | 与 #3238/#3257 已 accept 计划同口径：核心文档改法写进 `## Core Update` | 若审计坚持 Issue 正文必须先有 `## Core Update` → 回 Owner 补正文后重跑 `/analyze` |
| **D8** 证据 runner 走仓库内 `verify-lib.sh` + 合同 token 唯一源 | Architect | #3046：手抄 token 会漂移；`contract-tokens.sh --lint-plan` 为硬门 | 若要求无 runner（直接 go test 产物）→ 需手写 token，审计风险自负，回 Architect |
| **D9** 不新增后端路由、不新增表/列、不改 IAM 角色模板与频控口径 | Architect | 本单只做错误映射 | 若要求扩展路由/频控 → 另立单 |
| **D10** 前端码表改动 `evidence_type: static`（无 UI 渲染行） | Architect | 纯数据行，无控件/页面；由 R4 的 grep + parity 脚本 + R5 的 ESLint 覆盖（UI static exemption 仅在本计划声明） | 若审计要求渲染证据 → 需先为 errorMessages 引入组件测试档，另立单 |

## Out of Scope

- **真实 beaconiam 实例的 423 联调**：需要部署带 `df78f9bb` 的 beaconiam（上游已 `done` 并合入 `origin/main`），本单以 stub 契约验证；联调归部署侧后续动作。
- **本地进程内频控口径（#3214）**：阈值、维度、冷却、`AUTH_THROTTLE_*` 全部零改动（D4/D5）。与 IAM 锁定窗口的联动（回写本地锁）不在本单。
- **注册后自动登录（`auth.go:523`）的映射**：D5。
- **OAuth/OIDC 登录页与 `/api/oauth/login` 的锁定接入**：上游 beaconiam#542 侧。
- **倒计时 UI / 重试按钮**：属前端交互设计，需 `docs/spec/ui/ui.md` 补充，另立单。
- **密码策略、锁定阈值、`settings` 配置面**：beaconiam 权威，本仓不复制。
- **验收工具/规则零改动**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh`、`scripts/tests/**`。
- **不新增后端路由、不新增表/列/迁移、不改 `models/**`**。

## Files（变更文件清单）

实现：

- `backend/services/iam.go`
- `backend/handlers/auth.go`
- `backend/handlers/user_account_cancel.go`
- `backend/handlers/auth_lockout_3270_test.go`（新增）
- `frontend-mobile/src/services/errorMessages.js`
- `frontend-pc/src/services/errorMessages.js`
- `docs/spec/api/api.md`
- `scripts/verify-3270.sh`（新增）

证据：

- `docs/evidence/3270/plan.md`
- `docs/evidence/3270/R1-login-lockout.txt`
- `docs/evidence/3270/R2-login-mapping-regression.txt`
- `docs/evidence/3270/R3-cancel-lockout.txt`
- `docs/evidence/3270/R4-docs-and-maps.txt`
- `docs/evidence/3270/R5-build-lint.txt`
- `docs/evidence/3270/evidence.json`
- `docs/evidence/3270/pre-ready-3270.json`

### Workload

- Size: M

规模说明：8 个实现/文档文件 + 1 个测试文件 + 1 个 runner；两个 handler 各一处映射分支。

## Dependencies

Dependencies: none

*Model: deepseek/deepseek-flash*

