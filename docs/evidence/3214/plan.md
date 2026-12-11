## Accepted Plan (Rev 1)

Issue: #3214 — [Follow-up] 顾客自助注销端点把 IAM 密码登录当作二次确认通道，但没有任何失败计数/冷却/锁定
Checks-Index: v1

Tags: code:go, code:test, code:api-contract, code:doc

Rev 1 依据：Follow-up 正文（`## Follow-up of #3168`，fingerprint `8b13c5df7913`）+ #3168 Round 1 Audit `Bug 4（Low，观察项）` + 本单只读核对（beaconiam 侧 `PasswordService` 死代码）。

本单只交付**凭据尝试频控**（失败计数 + 冷却 + 锁定），不改注销业务语义、不改 IAM 写路径、不加前端页面。

### 0. 范围裁定（Architect，非交互 run；Owner 可在 `/work` 前否决）

Follow-up 的 `proposed_acceptance` 允许两种口径：「429」或「40923 的限流子码」，并允许「若确定口径归 S2（#3169）则本单仍需给出配置项与默认值」。本轮裁定如下。

| 维度 | 事实（只读核对） | 归属 |
|---|---|---|
| 注销二次确认 = IAM 密码授权 | `backend/handlers/user_account_cancel.go:128` `defaultAccountCancelIAM.VerifyPassword` 直接调 `services.NewIAMService().IAMLogin` | 本单（前置频控闸门） |
| 登录端点同族 | `backend/handlers/auth.go:347` `PostLogin` → `services/iam.go:340` `IAMLogin`；`backend/main.go:187` 注册 `POST /api/auth/login` | 本单（同口径） |
| IAM 侧账号锁定 | beaconiam 已有 `PasswordService.CheckLocked/RecordFailedAttempt/ClearFailedAttempts`（`internal/service/password_service.go:62/79/100`）与 `users.failed_attempts` / `locked_until`（`internal/models/user.go:34-35`），但 `grep -rn "RecordFailedAttempt\|CheckLocked\|ClearFailedAttempts"` **只命中定义本身** → 自建成起从未生效；`handlePasswordGrant`（`internal/auth/handler.go:745`）无任何锁定判定 | 跨仓 Follow-up `HiJohns/beaconiam#532`（本单**不阻塞**） |
| IP 维度 | tuneloop → IAM 是**服务端到服务端**调用：`services/iam.go:340-355` 的 payload 只有 `grant_type/username/password/client_id/client_secret`，不转发任何客户端地址；IAM 看到的 `RemoteAddr` 是 tuneloop 后端 IP → **IP 维度只能在 tuneloop（edge）实现** | 本单 |

**本轮 Architect 裁定**

- **A1（分层）**：本单在 tuneloop（edge）实现「进程内失败计数 + 冷却」，同时覆盖 `POST /api/auth/login`（`PostLogin`）与 `POST /api/user/account/cancel`（密码二次确认）。
  理由：① IP 维度只能在 edge（上表第 4 行，IAM 看不到真实客户端 IP）；② 账号维度在 edge 同样是必要的第一道闸——IAM 侧锁定目前**完全不存在**（上表第 3 行），不做则两端点继续无上限试；③ 全链路只有这两个入口使用 password grant 校验用户密码（PC/H5 走 OAuth `authorization_code`，不经过 `handlePasswordGrant`）。
- **A2（响应口径）**：限流统一返回 `HTTP 429` + `code=42900`（与仓库既有 `user_reset_password.go:66`、`user_change_password.go:43` 的 42900 口径一致），响应体附 `data.reason="too_many_attempts"`、`data.dimension`、`data.retry_after_seconds`，并下发 `Retry-After` 头。**不**复用 `40923`：40923 的既有语义是「密码不正确，可立即重试」，与「被限流、必须等待」互斥；混用会让 S2 无法区分「重试」与「等待」。
  连带：`#3169`（S2 前端）是 `status:holdon`、**尚未出计划也未实现**（与 #3168 Rev 2 改动 `iam_cleanup`/`40924` 时同形），本单在 `#3169` 留评补充 429 行，契约变更零返工成本。
- **A3（配置化）**：阈值/窗口/冷却/内存上限全部走环境变量，代码内置默认值；非法值回落默认值并显式 `log.Printf` 告警（不静默）。理由是 AGENTS.md「业务数值必须配置化（#1939）」的同族要求 + Follow-up 明确要求「配置项与默认值」。
- **A4（进程内状态）**：限流状态放进程内存，**不落库**。理由：Follow-up 负例要求「第 M+1 次被限流、**本地零写入**、IAM 写 0 次」——DB 计数器会违反「本地零写入」；同时避免新增表/迁移与额外的写放大。代价（重启清零、多实例不共享、不跨服务）写入 Decision Lock D3，并作为 `beaconiam#532`（DB 级权威锁定）的存在理由。

### 1. 现状核对（只读；代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 注销端点的密码二次确认**没有任何频控**：每请求直接调 IAM 密码授权，失败仅回 409/40923 | `backend/handlers/user_account_cancel.go:283-300` |
| 2 | 登录端点同样无频控：`IAMLogin` 失败按状态码映射 401/40006、403/40007、410/40008、其他 502/50001 | `backend/handlers/auth.go:347-386` |
| 3 | 仓库已有**进程内**频控先例（`sync.Map` + 固定窗口），但**只用于**重置密码 / 修改密码，且无冷却与内存上限 | `backend/handlers/user_reset_password.go:19-48`（3 次 / 30 分钟）、`backend/handlers/user_change_password.go:17-40`（3 次 / 5 分钟） |
| 4 | 全仓无其它 rate limit / lockout 基础设施（`grep -rniE "rate.?limit\|throttl\|lockout"` 只命中上面两处 handler 变量） | `grep -rniE "rate.?limit\|ratelimit\|throttl\|lockout\|failed.?attempt" --include=*.go backend/ \| grep -v _test` |
| 5 | `IAMLogin` 只发 5 个字段，不带客户端 IP / 转发头 | `backend/services/iam.go:340-355` |
| 6 | IAM 侧 `handlePasswordGrant` 查用户 → `CheckPassword` → 状态判定，无失败计数、无锁定判定 | beaconiam `internal/auth/handler.go:745-778` |
| 7 | IAM 侧锁定实现存在但**无调用点**（死代码）；字段/设置在 `users.failed_attempts`、`users.locked_until`、`settings.max_attempts`（默认 5）、`settings.lockout_duration`（默认 30 分钟） | beaconiam `internal/service/password_service.go:62/79/100`、`internal/models/user.go:34-35` |
| 8 | 注销端点的密码校验 identifier 由本地行推导（username → phone → email → iamSub） | `backend/handlers/user_account_cancel.go:372-380` `accountCancelLoginIdentifier` |
| 9 | gin 默认信任全部代理（`trustedProxies = 0.0.0.0/0, ::/0`），`c.ClientIP()` 取 `X-Forwarded-For` 首值 → **IP 维度可被伪造头绕过**（风险已写入 Decision Lock D4） | gin v1.9.1 `gin.go:205`；本仓无 `SetTrustedProxies`（`grep -rn "SetTrustedProxies" backend/` 空） |
| 10 | 注销端点执行顺序固定为「业务只读校验 → 二次确认 → 唯一一次 IAM 写 → 本事务」 | `backend/handlers/user_account_cancel.go` 文件头注释 + `:190-330` |
| 11 | `docs/spec/api/api.md` §2.4.2 的错误码表当前**没有**任何限流语义 | `docs/spec/api/api.md:792-805` |
| 12 | `#3169`（S2 前端）为 `status:holdon`，其冻结契约表无 429 行 | `gh issue view 3169` |

### 2. 冻结契约（本单新增）

#### 2.1 限流响应（两个端点共用）

```
HTTP/1.1 429 Too Many Requests
Retry-After: <整数秒>

{
  "code": 42900,
  "message": "操作过于频繁，请稍后再试",
  "data": {
    "reason": "too_many_attempts",
    "dimension": "account" | "ip",
    "retry_after_seconds": <整数秒，>=1>
  }
}
```

- `dimension` 表示**首先**触发的维度（先判账号，再判 IP）；被限流时**不调用 IAM**（登录端点不发密码授权请求、注销端点不调 `VerifyPassword`），因此 IAM 写 0 次、本地 DB 写 0 次、审计 0 行。
- 端点内位置：登录 = 请求体解析之后、`IAMLogin` 之前；注销 = `confirm_text` 校验与业务阻断（40921/40922）之后、`ResolveUserOpenid` / `VerifyPassword` 之前，且**仅当请求带 `password` 时**判定（微信绑定免密码路径不消耗额度）。保留既有 `40921`/`40922` 优先级，`#3168` 的 R2/R3 期望值不变。

#### 2.2 配置项与默认值（环境变量，启动时读取一次）

| 变量 | 默认值 | 语义 | 非法值处理 |
|---|---|---|---|
| `AUTH_THROTTLE_ACCOUNT_MAX` | `5` | 单账号在窗口内允许的失败次数（达到后下一次请求 429） | 非整数或 `<1` → 用默认值 + `log.Printf` 告警 |
| `AUTH_THROTTLE_ACCOUNT_COOLDOWN_SECONDS` | `900` | 账号维度锁定冷却（秒） | 同上 |
| `AUTH_THROTTLE_IP_MAX` | `30` | 单 IP 在窗口内允许的失败次数 | 同上 |
| `AUTH_THROTTLE_IP_COOLDOWN_SECONDS` | `300` | IP 维度冷却（秒） | 同上 |
| `AUTH_THROTTLE_WINDOW_SECONDS` | `900` | 计数窗口（秒）；窗口过期即清零重新计数 | 同上 |
| `AUTH_THROTTLE_MAX_ENTRIES` | `20000` | 内存条目上限；超出先删过期项，仍超则淘汰最旧 | 同上 |
| `AUTH_THROTTLE_DISABLED` | `false` | `true` → 全部放行（运维回退开关，不改代码） | 非 true 一律视为 false |

#### 2.3 计数口径

- **键**：`acct:<sha256(normalize(identifier))>` 与 `ip:<clientIP>`；`normalize = strings.ToLower(strings.TrimSpace(...))`。identifier 取**实际送进 IAM 密码授权的字符串**（登录 = `req.Identifier`；注销 = `accountCancelLoginIdentifier(user)`）→ 同一凭据在两个端点共享同一账号桶，攻击者无法用 `/auth/login` 免费试、再拿结果去打注销。
- **计数**：只在「密码被 IAM 判定为无效凭据」时 +1（登录 = `IAMLoginError.Status == 401`；注销 = `errAccountCancelBadPassword`）。`403`（账号未激活）/`410`（namespace 停用）/传输错误 / `502` **不计**，避免把服务故障变成锁定。
- **锁定**：`check` 时若 `count >= max` → 置 `lockedUntil = now + cooldown` 并拒绝；冷却到期后计数清零。
- **清零**：登录成功 / 注销二次确认成功 → 只清该账号桶；**不清 IP 桶**（否则攻击者可用一个已知正确凭据重置 IP 预算）。
- 键里只存 sha256 摘要，不存明文 identifier/邮箱/手机号；日志只打摘要前 8 位与 IP。

### 3. 执行顺序与失败语义

**B1 登录（`PostLogin`）**：解析 body → `check(account, ip)` → 拒绝则 429（不调 IAM）→ `IAMLogin` → 401 时 `recordFailure` 后按既有映射返回 401/40006 → 成功时 `recordSuccess(account)` 并按既有逻辑下发 token。

**B2 注销（`CancelAccount`）**：鉴权 → 员工守卫 → body → `confirm_text` → 本地行 → 40921 → 40922 → **`password = TrimSpace(req.Password)`（提前到此处计算）** → `password != ""` 时 `check(account, ip)` → 拒绝则 429（不调 IAM、不写 DB）→ `ResolveUserOpenid` → 免密码分支 / `VerifyPassword` → 401 时 `recordFailure` 后 409/40923 → 成功时 `recordSuccess` → 后续 IAM 写与本地事务**完全不变**。

### 4. 变更点

**B1. 新增 `backend/handlers/auth_attempt_throttle.go`**

```go
type authAttemptThrottleConfig struct {
    AccountMax      int
    AccountCooldown time.Duration
    IPMax           int
    IPCooldown      time.Duration
    Window          time.Duration
    MaxEntries      int
    Disabled        bool
}

type authAttemptThrottleEntry struct {
    count       int
    windowStart time.Time
    lockedUntil time.Time
}

type authAttemptDecision struct {
    Allowed    bool
    Dimension  string        // "account" | "ip"
    RetryAfter time.Duration
}

type authAttemptThrottle struct {
    mu      sync.Mutex
    cfg     authAttemptThrottleConfig
    now     func() time.Time                 // 注入时钟：单测确定性
    entries map[string]*authAttemptThrottleEntry
}

func newAuthAttemptThrottleFromEnv() *authAttemptThrottle       // 生产实例（包级 var，进程内单例）
func (t *authAttemptThrottle) check(accountKey, ip string) authAttemptDecision
func (t *authAttemptThrottle) recordFailure(accountKey, ip string)
func (t *authAttemptThrottle) recordSuccess(accountKey string)   // 只清账号桶
func (t *authAttemptThrottle) evictLocked(now time.Time)         // 过期清理 + 上限淘汰（最旧 windowStart 优先）
func normalizeAuthAttemptIdentifier(s string) string             // 纯函数
func passwordAttemptAccountKey(identifier string) string         // 纯函数：sha256(归一化)
func writeAuthAttemptThrottleResponse(c *gin.Context, d authAttemptDecision)
```

- 包级变量 `var authAttemptThrottle = newAuthAttemptThrottleFromEnv()`；env 由 `strconv.Atoi` 读取，非法/越界 → 默认值 + `log.Printf("[AuthThrottle] WARN: invalid %s=%q, fallback=%d", ...)`（**显式告警，不静默**）。
- `check` 先判账号、再判 IP；`Disabled` 时直接 `Allowed=true`。
- 上限淘汰只在 `recordFailure` 插入后触发，避免读路径加锁成本。

**B2. `backend/handlers/auth.go`（`PostLogin` 接线）**：如上 B1 执行顺序；429 分支在 body 解析失败（40002）之后，既有 `bind_error_2604` 用例期望不变。

**B3. `backend/handlers/user_account_cancel.go`（二次确认接线）**：把 `password := strings.TrimSpace(req.Password)` 提前到 `ResolveUserOpenid` 之前；新增 `check`/`recordFailure`/`recordSuccess` 三处调用；**不改** 40921/40922/40923/40924/50000 的既有语义与顺序，不改 IAM 写与本地事务。

**B4. `backend/handlers/auth_attempt_throttle_test.go`（新增测试，不动 `#3168` 夹具）**

- 纯逻辑行（注入时钟，不触 DB/网络）：`TestAuthThrottleConfigDefaults3214`、`TestAuthThrottleMemoryBoundAndKeyNormalization3214`。
- 端点行（复用 `testfixtures.SetupTestDB` 与 `#3168` 的 `cancel3168`/`seedUser3168` 夹具，新增**自带 verify 计数的** `countingCancelIAM3214` 实现 `AccountCancelIAM`；不修改 `fakeCancelIAM3168`）：`TestAuthThrottleCancelAccountDimension3214`、`TestAuthThrottleCancelCooldownAndReset3214`、`TestAuthThrottleIPDimension3214`。
- 登录端点行：`TestAuthThrottleLoginEndpoint3214`（`services.SetIAMInternalURLForTesting(httptest)` + `defer` 还原，计数 `/api/v1/auth/token` 命中次数）。
- 每个用例用 `installAuthThrottle3214(t, cfg, fakeNow)` 安装被测实例并在 `t.Cleanup` 还原包级变量；用例内 `req.RemoteAddr` 显式设置，避免共用 `httptest` 默认 `192.0.2.1`。

**B5. `docs/spec/api/api.md`**

- §2.4.2 错误码表新增一行：`限流（密码连续失败达阈值）` → `429` / `42900` / `{reason:"too_many_attempts", dimension, retry_after_seconds}`。
- 新增 §2.4.3「凭据尝试频控（`POST /api/auth/login` 与注销二次确认共用口径）」：两维度键与计数规则、429 响应体、7 个配置项与默认值、`Retry-After` 头、与 `#3169` 的关系（S2 需渲染 429 文案）。

**B6. `.env.example`**：在 IAM 段后新增 `AUTH_THROTTLE_*` 七项（带注释与默认值）。

**B7. `scripts/verify-3214.sh`（新增证据 runner）**：`r1`…`r8` 八模式；`source scripts/verify-lib.sh`；`verify_lib_provenance 3214` 首行、`verify_lib_finish 3214` 末行；重命令经 `scripts/heavy-run.sh`；只跑 `-run` 定向用例 + `go test ./... -run '^$'` 编译冒烟（不跑全量，P20）；每模式只写自己的 artifact。

**B8. 协调动作（无代码）**：在 `#3169` 追加评论，登记 429/42900 行（S2 实现时渲染「操作过于频繁，请稍后再试」+ 剩余秒数，按钮保持可重试但需等待）；不修改 `#3169` 正文与标签。

### 5. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 注销端点账号维度限流（第 M+1 次被拒、零 IAM 调用/写、零本地写入） | `backend/handlers/user_account_cancel.go`、`backend/handlers/auth_attempt_throttle.go` | `POST /api/user/account/cancel` | 测试阈值 M=3、冷却 120s；同一账号连续 4 次错密码（无订单/无账单/无微信绑定） | 后端（Postgres 测试库 + 计数假 IAM + 注入时钟） | 前 3 次 `409/40923`；第 4 次 `429/42900`，`data.dimension="account"`，`Retry-After` 存在且 `retry_after_seconds=120`；假 IAM `VerifyPassword` 调用数保持 3（无第 4 次）、`UpdateUser` 写 0 次；本地 `users` 存活且审计 0 行 | `bash scripts/verify-3214.sh r1` → `docs/evidence/3214/R1-cancel-account-throttle.txt` |
| R2 冷却到期自动恢复 + 成功后计数清零 | 同上 | 同 R1 | 与 R1 同夹具；触发限流后把注入时钟推过冷却；随后 1 次正确密码 + 再 3 次错密码 | 后端 | 冷却后正确密码 `200/20000`（账号未被永久锁死）；成功清零后仍允许 3 次失败（第 4 次才再次 429） | `bash scripts/verify-3214.sh r2` → `docs/evidence/3214/R2-cancel-cooldown-reset.txt` |
| R3 IP 维度限流（跨账号；账号桶不被误锁） | 同上 | 同 R1 | 阈值 IP=2、账号=5；同一 IP 用 2 个不同账号各错 1 次，第 3 次换第 3 个账号 | 后端 | 第 3 次 `429/42900` 且 `data.dimension="ip"`；假 IAM `VerifyPassword` 调用数 = 2；第 2 个账号清理后单独请求不被账号桶拒绝 | `bash scripts/verify-3214.sh r3` → `docs/evidence/3214/R3-ip-dimension.txt` |
| R4 登录端点同口径（`POST /api/auth/login`） | `backend/handlers/auth.go` | `POST /api/auth/login` | 阈值 M=3；打桩 IAM `POST` + `/api/v1/auth/token` 恒 401；4 次错密码 → 时钟推过冷却 → 1 次正确密码 | 后端（httptest IAM stub + 注入时钟） | 前 3 次 `401/40006`；第 4 次 `429/42900`（IAM stub 命中次数保持 3）；冷却后正确密码 `200/20000` | `bash scripts/verify-3214.sh r4` → `docs/evidence/3214/R4-login-throttle.txt` |
| R5 配置项默认值 / 非法值回落 / 回退开关 | `backend/handlers/auth_attempt_throttle.go` | `newAuthAttemptThrottleFromEnv` | `t.Setenv` 覆盖为空 / 合法 / 非法（`0`、`abc`）/ `AUTH_THROTTLE_DISABLED=true` | 后端（纯函数，无 DB 读写） | 默认值 5/900/30/300/900/20000；非法值回落默认且输出告警行；Disabled 时 `check` 恒 `Allowed=true` | `bash scripts/verify-3214.sh r5` → `docs/evidence/3214/R5-config-defaults.txt` |
| R6 内存上限、过期清理、键归一化 | 同上 | `check`/`recordFailure`/`evictLocked`/`passwordAttemptAccountKey` | `MaxEntries=3`；插入 5 个键 → 再推进时钟越过窗口插入 1 键；同一标识的大小写/空白变体 | 后端（纯函数，注入时钟） | 条目数上界 = 3（不随失败次数无限增长）；过期项被清理；`passwordAttemptAccountKey(" User@Example.test ")` 与 `passwordAttemptAccountKey("user@example.test")` 相等（两端点共享账号桶） | `bash scripts/verify-3214.sh r6` → `docs/evidence/3214/R6-memory-and-keys.txt` |
| R7 文档与配置样例可核验 | `docs/spec/api/api.md`、`.env.example` | 静态核验 | 实现完成后 | 文档 | api.md §2.4.2 错误码表含 429/42900；新增小节含 `too_many_attempts` 与 7 个 `AUTH_THROTTLE_*`；`.env.example` 含全部 7 个键 | `bash scripts/verify-3214.sh r7` → `docs/evidence/3214/R7-docs-and-env.txt` |
| R8 既有行为不回归（`#3168` 全量用例 + 登录既有用例 + 编译冒烟） | `backend/handlers/auth.go`（以及既有 `#3168` 夹具，只读引用不修改） | `bash scripts/verify-3214.sh r8`（runner 内部只跑定向 `-run` 用例与编译冒烟） | 频控改动完成后 | 后端 | 既有用例全部 PASS（单次错密码仍 `409/40923`）；编译冒烟与构建 exit 0 | `bash scripts/verify-3214.sh r8` → `docs/evidence/3214/R8-existing-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 测试库 `users{iam_sub:<uuid>, tenant_id:零 UUID, status:active, username:"throttle-3214", deleted_at:NULL}`；无订单/账单/绑定；假 IAM `verifyErr=errAccountCancelBadPassword`、`writes` 计数；限流实例 `{AccountMax:3, AccountCooldown:120s, Window:15m}` + 固定时钟 | `POST /api/user/account/cancel`（gin 路由 + `AccountCancelHandler{iam:...}`） | `docs/evidence/3214/R1-cancel-account-throttle.txt` | 首行 provenance；`R1_ATTEMPT_HTTP=409`、`R1_ATTEMPT_CODE=40923`、`R1_FAILURES_ALLOWED=3`、`R1_VERIFY_CALLS=3`、`R1_THROTTLE_HTTP=429`、`R1_THROTTLE_CODE=42900`、`R1_RETRY_AFTER_SECONDS=120`、`R1_RETRY_AFTER_HEADER=1`、`R1_NO_EXTRA_VERIFY_CALL=1`、`R1_IAM_WRITES=0`、`R1_LOCAL_UNCHANGED=1`、`R1_AUDIT_ROWS=0`、`R1_OK=1`；末行 `RESULT: PASS` | 第 4 次仍调 `VerifyPassword` → `R1_NO_EXTRA_VERIFY_CALL` 取 0；限流仍产生 IAM 写 → `R1_IAM_WRITES` 非 0；限流时写了本地行/审计 → `R1_LOCAL_UNCHANGED` 取 0 或 `R1_AUDIT_ROWS` 非 0；阈值少算 1（第 3 次就 429）→ `R1_FAILURES_ALLOWED` 取 2 |
| R2 | 同 R1；时钟由测试推进（`now += cooldown + 1s`）；随后 1 次正确密码（假 IAM `verifyErr=nil`），再 3 次错密码 | 同 R1 | `docs/evidence/3214/R2-cancel-cooldown-reset.txt` | 首行 provenance；`R2_THROTTLED_HTTP=429`、`R2_THROTTLED_CODE=42900`、`R2_AFTER_COOLDOWN_HTTP=200`、`R2_AFTER_COOLDOWN_CODE=20000`、`R2_RESET_ALLOWS_3=1`、`R2_OK=1`；末行 `RESULT: PASS` | 冷却后仍 429（永久锁死）→ `R2_AFTER_COOLDOWN_HTTP` 非 200；成功后计数未清零（下一次错密码立刻 429）→ `R2_RESET_ALLOWS_3` 取 0 |
| R3 | 同 R1 夹具 ×3（三个不同账号）；限流实例 `{IPMax:2, AccountMax:5, IPCooldown:300s}`；三次请求 `RemoteAddr` 均为 `198.51.100.7:4000` | 同 R1 | `docs/evidence/3214/R3-ip-dimension.txt` | 首行 provenance；`R3_BLOCKED_HTTP=429`、`R3_BLOCKED_CODE=42900`、`R3_BLOCKED_DIMENSION=ip`、`R3_VERIFY_CALLS=2`、`R3_ACCOUNT_BUCKET_CLEAR=1`、`R3_OK=1`；末行 `RESULT: PASS` | IP 维度未生效（第 3 次仍 40923）→ `R3_BLOCKED_HTTP` 取 409；误把账号桶当拒绝维度 → `R3_BLOCKED_DIMENSION` 取 account；第 3 次仍打到 IAM → `R3_VERIFY_CALLS` 取 3 |
| R4 | `services.SetIAMInternalURLForTesting(httptest)`；stub 对 `POST` + `/api/v1/auth/token` 恒 `401 {"error":"invalid credentials"}` 并计数；限流实例 `{AccountMax:3, AccountCooldown:60s}`；`NewAuthHandler(db).PostLogin` | `POST /api/auth/login` | `docs/evidence/3214/R4-login-throttle.txt` | 首行 provenance；`R4_WRONG_HTTP=401`、`R4_WRONG_CODE=40006`、`R4_FAILURES_ALLOWED=3`、`R4_IAM_TOKEN_CALLS=3`、`R4_THROTTLE_HTTP=429`、`R4_THROTTLE_CODE=42900`、`R4_AFTER_COOLDOWN_HTTP=200`、`R4_AFTER_COOLDOWN_CODE=20000`、`R4_OK=1`；末行 `RESULT: PASS` | 登录端点未接频控（第 4 次仍 401 且 stub 命中 4）→ `R4_IAM_TOKEN_CALLS` 取 4；429 复用了 40923 → `R4_THROTTLE_CODE` 取 40923 |
| R5 | `t.Setenv` 分别构造：空环境、`AUTH_THROTTLE_ACCOUNT_MAX=0`、`=abc`、`AUTH_THROTTLE_DISABLED=true` | `newAuthAttemptThrottleFromEnv` | `docs/evidence/3214/R5-config-defaults.txt` | 首行 provenance；`R5_DEFAULT_ACCOUNT_MAX=5`、`R5_DEFAULT_ACCOUNT_COOLDOWN=900`、`R5_DEFAULT_IP_MAX=30`、`R5_DEFAULT_IP_COOLDOWN=300`、`R5_DEFAULT_WINDOW=900`、`R5_DEFAULT_MAX_ENTRIES=20000`、`R5_INVALID_FALLBACK=1`、`R5_DISABLED_ALLOWS=1`、`R5_OK=1`；末行 `RESULT: PASS` | 非法值被当成 0 生效（永不限流）→ `R5_INVALID_FALLBACK` 取 0；默认值与契约不符 → 任一 `R5_DEFAULT_*` 不匹配；Disabled 仍拦截 → `R5_DISABLED_ALLOWS` 取 0 |
| R6 | 限流实例 `{MaxEntries:3, Window:1m, AccountMax:5}` + 固定时钟；5 个不同账号各失败 1 次；推进时钟 `+2m` 后再插 1 键；另对同一标识的大小写/空白变体取键 | `recordFailure`/`evictLocked`/`passwordAttemptAccountKey` | `docs/evidence/3214/R6-memory-and-keys.txt` | 首行 provenance；`R6_MAX_ENTRIES=3`、`R6_LEN_AFTER_FIVE=3`、`R6_EXPIRED_PURGED=1`、`R6_KEY_NORMALIZED=1`、`R6_OK=1`；末行 `RESULT: PASS` | 无上限（5 个键全留）→ `R6_LEN_AFTER_FIVE` 取 5；过期项不被清 → `R6_EXPIRED_PURGED` 取 0；大小写变体生成不同键（可绕过账号桶）→ `R6_KEY_NORMALIZED` 取 0 |
| R7 | 实现完成后的仓库状态 | 静态核验（`grep`） | `docs/evidence/3214/R7-docs-and-env.txt` | 首行 provenance；`R7_API_DOC_429=1`、`R7_API_DOC_CONFIG=1`、`R7_API_DOC_CANCEL_429=1`、`R7_ENV_EXAMPLE=1`、`R7_OK=1`；末行 `RESULT: PASS` | api.md 缺 42900 → `R7_API_DOC_429` 取 0；§2.4.2 表未加 429 行 → `R7_API_DOC_CANCEL_429` 取 0；`.env.example` 缺任一键 → `R7_ENV_EXAMPLE` 取 0 |
| R8 | 既有 `#3168` 夹具与登录既有用例（不改动其断言） | `go test ./handlers -run` 定向 + `go test ./... -run '^$'` 编译冒烟 + `go build ./...` | `docs/evidence/3214/R8-existing-regression.txt` | 首行 provenance；`R8_EXISTING_CANCEL=1`、`R8_EXISTING_LOGIN=1`、`R8_COMPILE_SMOKE=1`、`R8_OK=1`；末行 `RESULT: PASS` | `#3168` 任一用例 FAIL（如单次错密码变 429）→ `R8_EXISTING_CANCEL` 取 0；登录既有用例 FAIL → `R8_EXISTING_LOGIN` 取 0；编译失败 → `R8_COMPILE_SMOKE` 取 0 |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3214/evidence.json` 的 `build` / `commit` / `dirty` 逐字一致（P12/P14）。
- **section order**：`provenance` → 定向测试摘要 → 合同 token 行（按 R 行顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **ID set**：限流结论一律来自「测试内可观测计数」（假 IAM 的 `verifyCalls` / `writes`、stub 的 token 命中次数、本地 DB 前后快照），不用 handler 返回值自证。
- **derived values**：`R1_NO_EXTRA_VERIFY_CALL` 由「第 4 次请求前后 verify 计数相等」得出；`R1_LOCAL_UNCHANGED` 由「请求前后 `users` 存活行数/`status`/`deleted_at` 相等」得出；`R2_RESET_ALLOWS_3` 由「成功后连续 3 次仍 40923、第 4 次 429」得出。
- **negative**：见上表 negative 列（每行至少一条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3214.sh r1` | `docs/evidence/3214/R1-cancel-account-throttle.txt` | exit 0；首行 provenance；含 `R1_ATTEMPT_HTTP=409`、`R1_ATTEMPT_CODE=40923`、`R1_FAILURES_ALLOWED=3`、`R1_VERIFY_CALLS=3`、`R1_THROTTLE_HTTP=429`、`R1_THROTTLE_CODE=42900`、`R1_RETRY_AFTER_SECONDS=120`、`R1_RETRY_AFTER_HEADER=1`、`R1_NO_EXTRA_VERIFY_CALL=1`、`R1_IAM_WRITES=0`、`R1_LOCAL_UNCHANGED=1`、`R1_AUDIT_ROWS=0`、`R1_OK=1`；末行 `RESULT: PASS` | 13 个 token 全为期望值且 `R1_OK=1` | 第 4 次仍调 `VerifyPassword` → `R1_NO_EXTRA_VERIFY_CALL` 取 0；限流产生 IAM 写 → `R1_IAM_WRITES` 非 0；限流写本地行/审计 → `R1_LOCAL_UNCHANGED` 取 0 或 `R1_AUDIT_ROWS` 非 0 | dev |
| R2 | `bash scripts/verify-3214.sh r2` | `docs/evidence/3214/R2-cancel-cooldown-reset.txt` | exit 0；首行 provenance；含 `R2_THROTTLED_HTTP=429`、`R2_THROTTLED_CODE=42900`、`R2_AFTER_COOLDOWN_HTTP=200`、`R2_AFTER_COOLDOWN_CODE=20000`、`R2_RESET_ALLOWS_3=1`、`R2_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R2_OK=1` | 冷却后仍 429 → `R2_AFTER_COOLDOWN_HTTP` 非 200；成功后计数未清零 → `R2_RESET_ALLOWS_3` 取 0 | dev |
| R3 | `bash scripts/verify-3214.sh r3` | `docs/evidence/3214/R3-ip-dimension.txt` | exit 0；首行 provenance；含 `R3_BLOCKED_HTTP=429`、`R3_BLOCKED_CODE=42900`、`R3_BLOCKED_DIMENSION=ip`、`R3_VERIFY_CALLS=2`、`R3_ACCOUNT_BUCKET_CLEAR=1`、`R3_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R3_OK=1` | IP 维度未生效 → `R3_BLOCKED_HTTP` 取 409；拒绝维度错标 → `R3_BLOCKED_DIMENSION` 取 account；仍打到 IAM → `R3_VERIFY_CALLS` 取 3 | dev |
| R4 | `bash scripts/verify-3214.sh r4` | `docs/evidence/3214/R4-login-throttle.txt` | exit 0；首行 provenance；含 `R4_WRONG_HTTP=401`、`R4_WRONG_CODE=40006`、`R4_FAILURES_ALLOWED=3`、`R4_IAM_TOKEN_CALLS=3`、`R4_THROTTLE_HTTP=429`、`R4_THROTTLE_CODE=42900`、`R4_AFTER_COOLDOWN_HTTP=200`、`R4_AFTER_COOLDOWN_CODE=20000`、`R4_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值且 `R4_OK=1` | 登录未接频控 → `R4_IAM_TOKEN_CALLS` 取 4；429 复用 40923 → `R4_THROTTLE_CODE` 取 40923 | dev |
| R5 | `bash scripts/verify-3214.sh r5` | `docs/evidence/3214/R5-config-defaults.txt` | exit 0；首行 provenance；含 `R5_DEFAULT_ACCOUNT_MAX=5`、`R5_DEFAULT_ACCOUNT_COOLDOWN=900`、`R5_DEFAULT_IP_MAX=30`、`R5_DEFAULT_IP_COOLDOWN=300`、`R5_DEFAULT_WINDOW=900`、`R5_DEFAULT_MAX_ENTRIES=20000`、`R5_INVALID_FALLBACK=1`、`R5_DISABLED_ALLOWS=1`、`R5_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值且 `R5_OK=1` | 非法值当 0 生效 → `R5_INVALID_FALLBACK` 取 0；默认值与契约不符 → 对应 `R5_DEFAULT_*` 不匹配；Disabled 仍拦截 → `R5_DISABLED_ALLOWS` 取 0 | dev |
| R6 | `bash scripts/verify-3214.sh r6` | `docs/evidence/3214/R6-memory-and-keys.txt` | exit 0；首行 provenance；含 `R6_MAX_ENTRIES=3`、`R6_LEN_AFTER_FIVE=3`、`R6_EXPIRED_PURGED=1`、`R6_KEY_NORMALIZED=1`、`R6_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值且 `R6_OK=1` | 无上限 → `R6_LEN_AFTER_FIVE` 取 5；过期项不清 → `R6_EXPIRED_PURGED` 取 0；键未归一化 → `R6_KEY_NORMALIZED` 取 0 | dev |
| R7 | `bash scripts/verify-3214.sh r7` | `docs/evidence/3214/R7-docs-and-env.txt` | exit 0；首行 provenance；含 `R7_API_DOC_429=1`、`R7_API_DOC_CONFIG=1`、`R7_API_DOC_CANCEL_429=1`、`R7_ENV_EXAMPLE=1`、`R7_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值且 `R7_OK=1` | api.md 缺 42900 → `R7_API_DOC_429` 取 0；§2.4.2 表缺 429 行 → `R7_API_DOC_CANCEL_429` 取 0；`.env.example` 缺键 → `R7_ENV_EXAMPLE` 取 0 | dev |
| R8 | `bash scripts/verify-3214.sh r8` | `docs/evidence/3214/R8-existing-regression.txt` | exit 0；首行 provenance；含 `R8_EXISTING_CANCEL=1`、`R8_EXISTING_LOGIN=1`、`R8_COMPILE_SMOKE=1`、`R8_OK=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值且 `R8_OK=1` | `#3168` 用例回归（单次错密码变 429）→ `R8_EXISTING_CANCEL` 取 0；登录既有用例回归 → `R8_EXISTING_LOGIN` 取 0；编译失败 → `R8_COMPILE_SMOKE` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 生产 gin 路由 + 测试库 + 计数假 IAM + 注入时钟（前 3 次 40923、第 4 次 429、IAM 调用数不增） |
| R2 | runtime | 注入时钟推进冷却 + 成功后清零（避免永久锁死） |
| R3 | runtime | 同 IP 跨账号触发 IP 维度，账号桶不受影响 |
| R4 | runtime | `PostLogin` + httptest IAM stub 的 token 命中计数 |
| R5 | runtime | 环境变量解析的默认/非法/回退三分支 |
| R6 | runtime | 纯内存结构上界、过期清理、键归一化 |
| R7 | static | 两份文档静态核验（`grep`） |
| R8 | runtime | 既有 `#3168` 用例 + 登录既有用例 + 编译冒烟回归 |

### Files（变更文件清单）

- `backend/handlers/auth_attempt_throttle.go`
- `backend/handlers/auth_attempt_throttle_test.go`
- `backend/handlers/auth.go`
- `backend/handlers/user_account_cancel.go`
- `docs/spec/api/api.md`
- `.env.example`
- `scripts/verify-3214.sh`
- `docs/evidence/3214/plan.md`
- `docs/evidence/3214/R1-cancel-account-throttle.txt`
- `docs/evidence/3214/R2-cancel-cooldown-reset.txt`
- `docs/evidence/3214/R3-ip-dimension.txt`
- `docs/evidence/3214/R4-login-throttle.txt`
- `docs/evidence/3214/R5-config-defaults.txt`
- `docs/evidence/3214/R6-memory-and-keys.txt`
- `docs/evidence/3214/R7-docs-and-env.txt`
- `docs/evidence/3214/R8-existing-regression.txt`
- `docs/evidence/3214/evidence.json`
- `docs/evidence/3214/pre-ready-3214.json`

### Workload

- Size: M
- Basis: 4 个产品 Go 文件（1 新增模块 + 1 新增测试 + 2 处 handler 接线）+ 2 份文档/配置样例 + 1 个证据 runner（8 模式）+ 8 条证据行；无 migration、无模型变更、无前端改动；跨仓引用 1 个（`HiJohns/beaconiam#532`，非阻塞）
- Confidence: high（纯服务端进程内逻辑，确定性时钟注入；风险集中在 IP 维度可伪造与多实例口径，均已在 Decision Lock 显式裁定）

## Input Truth & Tool Preflight

- **Source of truth**：① 凭据权威 = IAM（本单只读 IAM 的 401 语义，不新增 IAM 调用）；② 限流阈值/窗口 = 环境变量（代码默认值即契约）；③ 端点注册表 = `backend/main.go`（`bash scripts/api-endpoint-check.sh --extract`），本单不改路由。
- **差异核对**：Follow-up 的 `evidence` 断言「与登录端点同样无保护」已用两条独立证据复核（本仓 `grep` 无任何 limit/lockout；beaconiam `PasswordService` 无调用点），成立。
- **损坏输入拒绝规则**：`AUTH_THROTTLE_*` 非整数 / `<=0` → 回落默认并告警；`AUTH_THROTTLE_DISABLED` 只认 `true`；identifier 归一化后为空 → 退回原始字符串的摘要（不 panic、不共享空键）。
- **工具预检**：`scripts/verify-3214.sh` 只跑 `-run` 定向用例 + `go test ./... -run '^$'` 编译冒烟（P20）；重命令经 `scripts/heavy-run.sh`；测试库由环境变量提供（`POSTGRES_HOST/PORT/USER/PASSWORD` + `TUNELOOP_TEST_DB`），不可达时 `go test` 直接非 0（禁 skip）。
- **已知盲区（手工步骤）**：① `c.ClientIP()` 依赖 gin 默认 `trustedProxies=0.0.0.0/0`，伪造 `X-Forwarded-For` 可放大 IP 额度——单测无法覆盖真实 nginx 拓扑，按 D4 以「账号维度为主控制」兜底；② 真实多实例/重启后状态清零无法在单机单测内验证，按 D3 记为已知限制，权威层由 `beaconiam#532` 承担。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 分层：频控落在 tuneloop edge（`PostLogin` + 注销二次确认），IAM 侧 DB 级锁定另立 `HiJohns/beaconiam#532` | Architect | 本计划接受即锁定 | 若改为「只做 IAM 侧」，IP 维度不可能实现（IAM 只看到后端 IP，§1 第 5 行）且本单被跨仓依赖永久阻塞 |
| D2 响应口径：`429` + `code=42900` + `data.reason=too_many_attempts` + `Retry-After`；不复用 `40923` | Architect | 本计划接受即锁定 | 复用 40923 会让「可立即重试」与「必须等待」不可区分；S2（`#3169`）按 429 渲染，若改口径需同步改 S2 契约（本单已在 `#3169` 留评） |
| D3 `target_semantics`：限流状态为**进程内内存**，重启清零、多实例不共享、不跨服务；不落库（负例要求「本地零写入」） | Architect | 本计划接受即锁定 | 需要跨实例/持久语义时必须落 DB 或 Redis，属另一 Issue（与 `beaconiam#532` 同族），不得在本单放宽「本地零写入」验收 |
| D4 `historical_baseline`（IP 可信度）：`c.ClientIP()` 继承 gin 默认信任全部代理，`X-Forwarded-For` 可伪造 → **账号维度是主控制，IP 维度是尽力而为**；不改 nginx/代理信任配置（不在本单） | Architect | 本计划接受即锁定 | 若把 IP 维度当作唯一防线，伪造头即可绕过；对应负例与已知盲区已写入 §Input Truth |
| D5 计入口径：只有 IAM 判定「密码无效」（401）计数；403/410/传输错误/502 不计 | Architect | 本计划接受即锁定 | 把服务故障计入会把 IAM 抖动放大成用户锁定（可用性事故） |
| D6 清零口径：成功只清账号桶，不清 IP 桶 | Architect | 本计划接受即锁定 | 清 IP 桶会让攻击者用一个已知正确凭据重置 IP 预算 |
| D7 账号键 = 送进 IAM 密码授权的 identifier 的归一化摘要（登录与注销共享同一桶） | Architect | 本计划接受即锁定 | 若不共享，攻击者可在 `/auth/login` 免费试错后再打注销端点，频控失去意义 |
| D8 配置只在进程启动读取一次（改配置需重启），非法值回落默认并显式告警 | Architect | 本计划接受即锁定 | 热加载需要文件/DB 配置中心，属另一 Issue；静默回落会让运维误以为生效 |
| D9 保留 40921/40922 优先级：被限流的账号若存在进行中订单/欠款，仍先返回业务阻断码 | Architect | 本计划接受即锁定 | 反序会让 `#3168` R2/R3 期望值失效，且用户拿不到可执行的阻断原因 |
| D10 已知限制（`historical_baseline`）：IAM 密码授权只按 email/username 匹配，phone-only 账户校验恒失败（`#3168` 既有语义），本单不修 | Architect | 本计划接受即锁定 | 修它需要改 IAM 查询或在 tuneloop 侧补 identifier 解析，属另一 Issue；其后果是该类账户每次尝试都计数（D5 口径不变） |

## Out of Scope

- IAM 侧 DB 级账号锁定（`PasswordService` 接线、`failed_attempts`/`locked_until` 持久化、跨服务生效）→ `HiJohns/beaconiam#532`（本单**不阻塞**）。
- `password` grant 的图形验证码绕过 → `HiJohns/beaconiam#521`（已存在，不在本单）。
- 分布式/跨实例限流（Redis、DB 计数、网关 WAF、nginx `limit_req`）与热加载配置中心（见 D3 / D8）。
- 前端二次确认页（S2 = `#3169`）：本单只补 429 契约行并留评，不实现页面、不改其标签。
- 其它凭据通道的频控：`POST /api/auth/wx-login`、`POST /api/auth/register` 与微信绑定系列端点（`/api/wechat-bind/*`，微信 code / 绑定令牌，不是密码尝试）。
- 重置密码 / 修改密码既有两个频控器的重构（`sync.Map` 版本保留原样，不合并）。
- phone-only 账户的 IAM 登录 identifier 缺口（D10 已知限制）。
- 员工侧/管理端密码校验路径（走 OAuth `authorization_code`，不经过 password grant）。

## Dependencies

- none

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3214 --summary-file tmp/pre-ready-3214-summary.md --changed-files tmp/pre-ready-3214-changed.txt --evidence-file docs/evidence/3214/evidence.json --report docs/evidence/3214/pre-ready-3214.json`
- 受影响命令（P4）：`bash scripts/verify-3214.sh r1` 至 `r8`（本单八条合同行）。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3214/R1-cancel-account-throttle.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3214/R2-cancel-cooldown-reset.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3214/R3-ip-dimension.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3214/R4-login-throttle.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3214/R5-config-defaults.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3214/R6-memory-and-keys.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3214/R7-docs-and-env.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3214/R8-existing-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |

- 每份产物首行由 `verify_lib_provenance 3214` 生成；`docs/evidence/3214/evidence.json` 的 `build` 与首行逐字一致。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 产物末行统一 `RESULT: PASS`（`verify_lib_finish` 对账失败时写 `RESULT: FAIL` 并 exit 1）。
- 证据必须在 fix commit **之后**生成；禁止只改 `evidence.json` 的 `build`/`commit` 冒充新证据。

## 既有断言影响 / 语义变更清单

| 断言 / 行为 | 旧期望 | 本单后 | 说明 |
|---|---|---|---|
| `#3168` R4 `R4_WRONG_PASSWORD_HTTP/CODE` | `409` / `40923` | **不变**（单次错密码） | 频控阈值远大于 1 次；R4 未达阈值 |
| `#3168` R2/R3（40921/40922 阻断） | `409` / 对应码 | **不变** | 频控闸门在业务阻断之后（D9） |
| `#3168` R1/R5（成功注销） | `200` / `20000` | **不变** | 成功路径只多一次 `recordSuccess`（内存），无副作用 |
| `TestPCIdleR12_WeappLoginUnaffected`（登录成功） | `200` / `20000` | **不变** | 未达阈值，仅多一次 `recordSuccess` |
| `TestBindErrorMessages2604`（登录缺密码 → 40002） | `400` / `40002` | **不变** | 频控闸门在 body 解析失败之后 |
| 新增：密码连续失败达阈值 | （无） | `429` / `42900` | 新增断言，见 R1/R2/R3/R4 |

*Model: DeepSeek V4.1 Flash 1017*

