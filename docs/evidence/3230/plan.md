## Accepted Plan (Rev 1)

Issue: #3230 — [Task] Identity flips to staff after switching mini-program environments
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:cross-platform,frontend,api-contract" --files "frontend-mobile/src/platform/index.weapp.js,frontend-mobile/src/platform/init.js,frontend-mobile/src/utils/envStorage.mjs,frontend-mobile/src/utils/envStorage.test.mjs,docs/topics/wechat/weapp.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG code:cross-platform` / `frontend`：两个标签不在 `prompts/checks/index.tsv`，按 **D8** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不改任何页面/控件/导航，改的是 storage 与启动会话层，可达性由 R1/R3 运行期断言 + R6/R7 双端构建承担）、`SKIP:CHECK_NOT_SELECTED frontend-diag`（内联：缺陷已由 Issue 复现步骤 + 代码路径锁定，无需浏览器诊断）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/title/label/locale/export 变更）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **D7/Core Update**，三处文档同批更新）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：零 `backend/database/migrations/` 变更）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | weapp 的 `storage` 直接透传 `Taro.*StorageSync`，键名 **不含环境维度**（`token` / `token_expiry` / `refresh_token` / `login_context` / `login_contexts` / `app_config` / `user_cus_perm` … 全是全局键） | `frontend-mobile/src/platform/index.weapp.js:14-33` |
| 2 | weapp 的 `session` 只是 `storage` 的别名（同一个 Taro Storage），不是进程内会话 | `frontend-mobile/src/platform/index.weapp.js:35-39` |
| 3 | 小程序 Storage 以 **appid** 为唯一标识，开发版/体验版/正式版共用同一份 Storage；预生产与生产是**同一个 appid**（`wxcb44a1be70e356ed`），仅 `TARO_APP_API_BASE_URL` 不同 | `Makefile:85`（生产 `https://wx.cadenzayueqi.com/api`）、`Makefile:91`（预生产 `https://prewx.cadenzayueqi.com/api`）、`docs/topics/wechat/weapp.md:66-72` |
| 4 | 冷启动无 token 时，weapp 会 **静默**调 `ensureGuestToken()`：`POST /api/auth/wx-login { code }`，并把返回的 `data.token` **无条件**写入 `storage` | `frontend-mobile/src/platform/init.js:113`、`:119-135`（写盘在 `:128`） |
| 5 | 后端把「只有 code」的请求当作 Channel 3「静默游客」：IAM 认得该 openid 就**原样返回 IAM 令牌**（不看 role，不校验是否 GUEST） | `backend/handlers/auth.go:782-846`（`WxLogin` 定义在 `:648`） |
| 6 | IAM 侧 `wx-login` 端点（beaconiam 路径 `/api/v1/auth/wx-login`）的歧义判定只看 `resolveUserOrg` 的 **非 member relation** 数：员工 relation + 顾客角色（顾客角色挂在 `role='member'` 的 relation 上）→ `len(rels)==1` → **静默签出员工上下文令牌**，而 `contextsForUser()` 明明会枚举出「员工 + 顾客」两个身份 | `beaconiam internal/auth/handler.go:2401`（`len(rels) > 1`）、`internal/auth/handler.go:289`（`resolveUserOrg` 过滤 `role != "member"`）、`internal/auth/wx_context.go:32`（`contextsForUser`）、`internal/service/customer_role.go:60`（顾客角色挂在任意 relation 上，可为 `member`） |
| 7 | 因此当前存在「员工 + 顾客」双身份账号被静默签成**员工**令牌的路径，前端随后按 JWT `role` 渲染员工身份与员工金刚区 | `frontend-mobile/src/pages-weapp/Profile.jsx:216-218`（`isStaff = claims.role !== 'USER'`）、`frontend-mobile/src/utils/role.js:10-17` |
| 8 | `degradeToGuest()` 清理 token/权限/上下文，但**不清 `refresh_token`**；后续 401 会用陈旧 refresh token 静默续签（同族静默换身份路径） | `frontend-mobile/src/services/api.js:294-312`（清理列表）、`:402-433`（`refreshAccessToken` 使用 `storage.getItem('refresh_token')`） |
| 9 | 三处文档把当前行为写成契约：静默通道可能返回 `role=USER`；小程序版本迭代说明未提 storage 环境隔离 | `docs/topics/wechat/wechat-login.md:56-64`、`:159-176`；`docs/topics/wechat/weapp.md:66-96`；`docs/cases/h5-weapp-differences.md` §2.1（无存储环境隔离条目） |
| 10 | 账号选择/切换路径本身是**正确**的：`resolveLogin` 在 N 个上下文时进 `account-select`，由用户显式选 `customer` 或 `org` | `frontend-mobile/src/services/api.js:170-290`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:120-150` |
| 11 | 全仓写入 `token` 的调用点共 8 处：`init.js:14`（storeToken，OAuth 回调）、`init.js:128`（**静默游客，本单收口**）、`api.js:146`（storeLoginToken）、`api.js:69-80`（`wxLogin()` 封装，全仓无调用方）、`Register.jsx:121`、`pages-weapp/login/Login.jsx:35`、`AccountSelect.jsx:128`（选身份）与 `:196`（账密） | `grep -rn "setItem('token'" frontend-mobile/src` |
| 12 | `pages-weapp/login` 已注册但**全仓无导航调用点**（`grep -rn "pages-weapp/login" src` 只命中 `app.config.ts`）；`services/api.js` 的 `wxLogin()` 亦无调用方 → `/api/wx/login`、`/api/auth/wx-login` 的显式登录分支在本仓没有活跃入口 | 同上 + `frontend-mobile/src/app.config.ts:11` |

**缺陷链（Issue 复现 ↔ 代码事实）**

1. 体验版登录为顾客：写 `token=<pre 顾客令牌>`、`refresh_token`、`login_context(s)`（键名无环境维度，事实 1/2）。
2. 打开正式版：同一 appid 共用 Storage → 读到 **pre 的令牌**，生产后端 401 → 清理/降级；用户在正式版登录后，`token`/`refresh_token` 被**生产令牌覆盖**（同键）。
3. 再回体验版：手里是生产令牌或空账号位。若走到「无 token → 冷启动」（事实 4），`POST /api/auth/wx-login` 对已绑定的双身份账号返回**员工上下文 IAM 令牌**（事实 5/6/7），前端无条件落盘 → **身份自动变成员工**。

## 变更设计（实现前锁定）

### D1 环境命名空间存储（新模块 `frontend-mobile/src/platform/envStorage.js`）

```js
// #3230：小程序 Storage 以 appid 为维度（体验版/正式版共用），键名不带环境 →
// 跨环境互写令牌/上下文。所有 weapp 键按构建环境命名空间隔离：
//   prewx.cadenzayueqi.com → 'pre'；wx.cadenzayueqi.com → 'prod'；
//   其它/空 → 'default' 或归一化后的 host（不同 host 永不共享命名空间）。
export function resolveEnvNamespace(apiBaseUrl) { /* 纯函数 */ }
export function namespacedKey(namespace, key) { return `${namespace}:${key}` }
export function createEnvScopedStorage(backend, namespace) { /* getItem/setItem/removeItem/getJSON/setJSON */ }
export function purgeLegacySessionKeys(backend, namespace) { /* 一次性清理未加前缀的身份键 + 写 marker */ }
```

- `createEnvScopedStorage` 必须保持现有语义：`getItem` 缺键返回 `''`（与 `Taro.getStorageSync` 一致，禁止改成 `null`），`getJSON` 解析失败返回默认值，读写异常静默（与现状一致）。
- `purgeLegacySessionKeys` 删除的遗留键**仅限身份/会话键**（`token`、`token_expiry`、`refresh_token`、`login_context`、`login_contexts`、`user_info`、`user_sys_perm`、`user_cus_perm`、`user_cus_perm_ext`、`permission_mapping`、`identity_verify_cache`，共 11 个），写命名空间内 marker `storage_schema=v2`；marker 已存在即 no-op。
- **不迁移**遗留 `token`：同一份 Storage 里无法判定它属于哪个环境（事实 1/3），迁移等于把跨环境身份重新引回来（见 D2）。

### D2 接线 `frontend-mobile/src/platform/index.weapp.js`

- `storage` 改为 `createEnvScopedStorage(Taro, resolveEnvNamespace(process.env.TARO_APP_API_BASE_URL))`；`session` 继续别名 `storage`（事实 2）；模块初始化时 `purgeLegacySessionKeys(...)` 一次（`try/catch` 包裹，失败不阻断启动）。
- 导出面（`storage` / `session` / `cookie` / `request` / `env` / `uploadFile` …）**签名不变**，调用方零改动。
- 非身份型直连 Taro 的 3 处（`components-weapp/BottomNav.jsx:33`、`pages-weapp/Home.jsx:449` 的 `tab_params`；`stubs/react-router-dom.js:23` 的页面状态）保持原样（Out of Scope）。

### D3 静默启动只接纳 GUEST（新模块 `frontend-mobile/src/platform/guestSession.js` + `init.js` 接线）

```js
export function isSilentGuestClaims(claims) { return !!claims && claims.role === 'GUEST' }
export async function adoptSilentGuestSession({ request, storage, wxLogin, apiBaseUrl, parseJWT }) {
  // 1) wxLogin() 取 code；2) 调用 `POST /api/auth/wx-login`；3) 仅当 role === 'GUEST' 才落盘
  //    并 set-or-clear refresh_token；非 GUEST → 丢弃 + 清 refresh_token，返回 { adopted:false }
  // 4) 任何异常静默返回 { adopted:false }（与现状一致：游客登录失败不阻断浏览）
}
```

- `frontend-mobile/src/platform/init.js` 的 `ensureGuestToken()` 改为委托 `adoptSilentGuestSession(...)`，**删除**无条件写盘（事实 4）。`initializeApp` 的调度（`:113`）与对外行为（失败静默）保持不变。
- 非 GUEST 时**不跳转登录页、不弹窗**：保持未登录状态，由用户点击「我的」走 `resolveLogin`（事实 10，多身份将进 `account-select` 由用户显式选顾客/员工）。

### D4 `degradeToGuest()` 清 `refresh_token`（`frontend-mobile/src/services/api.js`）

- 在清理列表（`:294-312`）中增加 `storage.removeItem('refresh_token')`，与 `#2111` set-or-clear 口径一致：会话降级后不得再用陈旧 refresh token 静默续签（事实 8）。

### D5 文档（Core Update）

- `docs/topics/wechat/weapp.md`：新增「### 环境隔离（storage 命名空间，#3230）」，写明同 appid 共用 Storage、`pre:` / `prod:` 键前缀、升级后一次性重新登录、静默启动只接纳 GUEST。
- `docs/topics/wechat/wechat-login.md`：§3.3 / §4.2 静默通道处补充「IAM 可能返回 `role=USER` 的令牌；**客户端冷启动只消费 `role=GUEST`**，其余丢弃并要求显式登录」。
- `docs/cases/h5-weapp-differences.md` §2.1：登记「环境隔离实现方式：H5 按 origin 天然隔离 / weapp 按 storage key 命名空间隔离（#3230）」，作为已核对一致行为防回归。

### D6 证据与测试（`frontend-mobile/scripts/page-smoke/session-isolation-3230.test.jsx` + `scripts/verify-3230.sh`）

- 单个 vitest 文件，4 个 `describe` 以 `R1 `/`R2 `/`R3 `/`R4 ` 开头（供 `vitest -t` 分档），token 走 `process.stdout.write`（仓库既有范式，见 `cart-checkbox-2616.test.jsx:18`）。
- `scripts/verify-3230.sh` 提供 `r1..r8`，首行 provenance、末行 `RESULT:`，`source scripts/verify-lib.sh` + `verify_lib_finish 3230`；重命令经 `~/.config/opencode/scripts/heavy-run.sh` 且 `nvm use 22`。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 同一账号在体验版/正式版之间来回切换后，回到体验版「仍登录」但身份变成员工（Issue 正文） |
| trigger | 同一 appid 的 Storage 被两个环境共用（事实 1/2/3）→ 令牌互相覆盖；随后冷启动走静默登录，双身份账号被签成员工令牌（事实 4/5/6） |
| root cause | ①客户端把「登录端点」当作「游客端点」使用，且无条件落盘任意令牌（事实 4/5）；②会话键无环境维度（事实 1/3）。IAM 侧歧义判定忽略合成「顾客」上下文是本缺陷的**上游契约缝隙**（事实 6），但本仓唯一活跃调用点就是被收口的这一处（事实 11/12） |
| test blind spot | `scripts/page-smoke/` 无 storage/启动会话用例；构建通过 + 页面可打开不对「跨环境令牌」与「静默令牌角色」做任何断言 |
| same-class paths | ①`degradeToGuest` 留 `refresh_token`（事实 8）→ 同族静默续签；②`init.js:14` storeToken 为 OAuth 回调显式写入（合规）；③`AccountSelect.jsx:128/196`、`Register.jsx:121` 为显式登录（合规）；④`api.js:69`/`pages-weapp/login` 无调用方（事实 12） |
| fix layer | 客户端平台层（storage 命名空间 + 静默会话闸门 + 降级清理），零后端/零 IAM 改动（D1/D3/D4） |
| red-green | 红：同一命名空间模拟 → `R1_CROSS_ENV_OVERWRITE=1`（体验版令牌被覆盖）；旧逻辑内联复现 → `R3_LEGACY_ANY_TOKEN_ADOPTED=1`、`R3_STAFF_TOKEN_STORED` 在新实现下必须为 `0` |
| prevention | R1/R2/R3/R4 运行期断言 + R8 全量 page-smoke；文档三处登记（D5）；IAM 契约缝隙另立 follow-up（Out of Scope） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 环境命名空间：两个环境各写一份令牌后互不覆盖；遗留未加前缀键不可见；`prewx`/`wx`/未知 host 映射正确；`index.weapp.js` 已接线（无裸 Taro storage 调用） | `frontend-mobile/src/platform/envStorage.js`、`frontend-mobile/src/platform/index.weapp.js`、`frontend-mobile/scripts/page-smoke/session-isolation-3230.test.jsx` | `bash scripts/verify-3230.sh r1`（内部 `vitest run -t "R1 "`，假 backend 模拟 Taro Storage） | 修后工作树；夹具：同一假 backend 同时承载 `pre`/`prod` 命名空间；另跑「单命名空间」对照证明判据可假 | weapp（平台层纯逻辑，Node 22 + vitest） | `R1_PRE_TOKEN_KEPT=1`、`R1_PROD_TOKEN_KEPT=1`、`R1_CROSS_ENV_OVERWRITE=1`、`R1_UNPREFIXED_TOKEN_INVISIBLE=1`、`R1_NS_PRE=1`、`R1_NS_PROD=1`、`R1_NS_UNKNOWN=1`、`R1_WEAPP_SCOPED_WIRED=1`、`R1_WEAPP_RAW_STORAGE_CALLS=0`、`R1_VITEST_EXIT=0` | `docs/evidence/3230/R1-env-storage.txt` |
| R2 遗留会话键一次性清理：11 个未加前缀身份键被删、marker 落盘、二次调用 no-op | `frontend-mobile/src/platform/envStorage.js`、`frontend-mobile/scripts/page-smoke/session-isolation-3230.test.jsx` | `bash scripts/verify-3230.sh r2` | 修后工作树；夹具：假 backend 预置 11 个遗留键 + 1 个非身份键（`search_history`） | weapp（平台层纯逻辑） | `R2_LEGACY_KEYS_REMOVED=11`、`R2_LEGACY_TOKEN_GONE=1`、`R2_NON_IDENTITY_KEY_KEPT=1`、`R2_MARKER_SET=1`、`R2_SECOND_RUN_NOOP=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3230/R2-legacy-purge.txt` |
| R3 静默启动只接纳 GUEST：GUEST 落盘；STAFF/USER/无 role 一律丢弃且不写 token；陈旧 `refresh_token` 被清；网络异常静默；`init.js` 无无闸门写盘 | `frontend-mobile/src/platform/guestSession.js`、`frontend-mobile/src/platform/init.js`、`frontend-mobile/scripts/page-smoke/session-isolation-3230.test.jsx` | `bash scripts/verify-3230.sh r3` | 修后工作树；夹具：5 份 `/api/auth/wx-login` 响应（GUEST/STAFF/USER/无 role/无 token）+ 1 个网络异常；旧逻辑内联复现作红样本 | weapp（启动会话层，依赖注入，无 Taro） | `R3_GUEST_ADOPTED=1`、`R3_STAFF_REJECTED=1`、`R3_USER_REJECTED=1`、`R3_NO_ROLE_REJECTED=1`、`R3_STAFF_TOKEN_STORED=0`、`R3_REFRESH_CLEARED=1`、`R3_NETWORK_FAIL_SILENT=1`、`R3_LEGACY_ANY_TOKEN_ADOPTED=1`、`R3_INIT_UNGATED_WRITE=0`、`R3_VITEST_EXIT=0` | `docs/evidence/3230/R3-silent-guest.txt` |
| R4 `degradeToGuest()` 同时清 `refresh_token`（会话降级后不得静默续签） | `frontend-mobile/src/services/api.js`、`frontend-mobile/scripts/page-smoke/session-isolation-3230.test.jsx` | `bash scripts/verify-3230.sh r4` | 修后工作树；夹具：mock `../../src/platform`，预置 token/refresh_token/权限键 | weapp + H5 共用 `services/api.js` | `R4_REFRESH_REMOVED=1`、`R4_TOKEN_REMOVED=1`、`R4_HOME_RESET=1`、`R4_VITEST_EXIT=0` | `docs/evidence/3230/R4-degrade-refresh.txt` |
| R5 变更源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/platform/envStorage.js`、`frontend-mobile/src/platform/guestSession.js`、`frontend-mobile/src/platform/index.weapp.js`、`frontend-mobile/src/platform/init.js`、`frontend-mobile/src/services/api.js` | `bash scripts/verify-3230.sh r5`（内部 `npx eslint` 5 个文件） | 修后工作树 | weapp + H5 共用源 | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=5` | `docs/evidence/3230/R5-eslint.txt` |
| R6 H5 构建通过（`init.js` / `services/api.js` 同属 H5 包） | `frontend-mobile/src/platform/init.js`、`frontend-mobile/src/services/api.js` | `bash scripts/verify-3230.sh r6`（内部 `npm run build:h5`，Node 22） | 修后工作树 | H5 | `R6_H5_BUILD_EXIT=0` | `docs/evidence/3230/R6-h5-build.txt` |
| R7 weapp 构建通过且产物含应用包（命名空间接线不破坏构建） | `frontend-mobile/src/platform/index.weapp.js`、`frontend-mobile/src/platform/envStorage.js`、`frontend-mobile/src/platform/guestSession.js` | `bash scripts/verify-3230.sh r7`（内部 `npm run build:weapp`，Node 22） | 修后工作树 | weapp | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_APP_BUNDLE=1` | `docs/evidence/3230/R7-weapp-build.txt` |
| R8 全量 page-smoke 回归通过（含本单 4 个新用例，证明未引入页面回归） | `frontend-mobile/scripts/page-smoke/session-isolation-3230.test.jsx`、`scripts/verify-3230.sh` | `bash scripts/verify-3230.sh r8`（内部 `npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量 page-smoke） | `R8_SMOKE_EXIT=0`、`R8_SMOKE_FAILED=0` | `docs/evidence/3230/R8-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 假 backend（`Map`）同时承载 `pre:`/`prod:`；写入 `pre:token=guest-pre`（顾客）与 `prod:token=guest-prod`（员工）；另预置遗留裸键 `token=legacy-pre` | `createEnvScopedStorage(backend,'pre')` / `('prod')` + `resolveEnvNamespace('https://prewx.cadenzayueqi.com/api')` | `docs/evidence/3230/R1-env-storage.txt` | 见 Assertions R1 | 两个环境共用同一命名空间 → `R1_PRE_TOKEN_KEPT` 变 `0`；`index.weapp.js` 仍裸调 `Taro.getStorageSync` → `R1_WEAPP_RAW_STORAGE_CALLS` 非 `0`；映射把 `prewx` 判成 `prod` → `R1_NS_PRE` 变 `0` |
| R2 | 假 backend 预置 11 个遗留身份键（含 `token`）+ `search_history`；marker 不存在 | `purgeLegacySessionKeys(backend,'pre')` | `docs/evidence/3230/R2-legacy-purge.txt` | 见 Assertions R2 | 清理列表漏项 → `R2_LEGACY_KEYS_REMOVED` 非 `11`；连 `search_history` 一起删 → `R2_NON_IDENTITY_KEY_KEPT` 变 `0`；不写 marker → `R2_SECOND_RUN_NOOP` 变 `0` |
| R3 | 5 份 `POST /api/auth/wx-login` 响应：`{code:20000,data:{token:<GUEST 令牌>,expires_in:3600}}`、`{...<STAFF 令牌>}`、`{...<USER 令牌>}`、`{...token 无 role}`、`{code:20000,data:{}}`；1 次 `wxLogin()` 抛错；`storage` 预置 `refresh_token=stale` | `adoptSilentGuestSession({request,storage,wxLogin,apiBaseUrl,parseJWT})`（`frontend-mobile/src/platform/init.js:119` 的唯一消费方） | `docs/evidence/3230/R3-silent-guest.txt` | 见 Assertions R3 | 去掉 role 判定（旧逻辑）→ `R3_STAFF_TOKEN_STORED` 变 `1`；清 `refresh_token` 丢失 → `R3_REFRESH_CLEARED` 变 `0`；`init.js` 仍直接写盘 → `R3_INIT_UNGATED_WRITE` 变 `1` |
| R4 | mock `../../src/platform`：`storage` 预置 `token`/`token_expiry`/`refresh_token`/`user_sys_perm`/`user_cus_perm`；`navigation.resetToHome` 为 spy | `degradeToGuest()`（`frontend-mobile/src/services/api.js:294`） | `docs/evidence/3230/R4-degrade-refresh.txt` | 见 Assertions R4 | 漏清 `refresh_token` → `R4_REFRESH_REMOVED` 变 `0`；不 reset 首页 → `R4_HOME_RESET` 变 `0` |
| R5 | 修后工作树；5 个变更源文件 | `npx eslint <5 files>`（`frontend-mobile/`） | `docs/evidence/3230/R5-eslint.txt` | 见 Assertions R5 | 漏 import（如 `process`/`URL`）→ `R5_ESLINT_NO_UNDEF` 非 `0`；只 lint 部分文件 → `R5_ESLINT_FILES` 非 `5` |
| R6 | 修后工作树 + Node 22 | `npm run build:h5` | `docs/evidence/3230/R6-h5-build.txt` | `R6_H5_BUILD_EXIT=0` | 构建失败 → 非 `0`；Node 24 构建 Taro v4 → 失败 |
| R7 | 修后工作树 + Node 22 | `npm run build:weapp` | `docs/evidence/3230/R7-weapp-build.txt` | 见 Assertions R7 | 构建失败 → `R7_WEAPP_BUILD_EXIT` 非 `0`；产物无 `app.js` → `R7_WEAPP_APP_BUNDLE` 变 `0` |
| R8 | 修后工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含本单新文件） | `npm run smoke` | `docs/evidence/3230/R8-smoke.txt` | 见 Assertions R8 | 任一既有页面回归 → `R8_SMOKE_EXIT` 非 `0`；新用例未被 include 收录（文件名不以 `.test.jsx` 结尾）→ `R8_SMOKE_FAILED` 判定失去意义且 R1–R4 会先失败 |

### Assertions

- **R1**：`R1_PRE_TOKEN_KEPT=1`、`R1_PROD_TOKEN_KEPT=1`、`R1_CROSS_ENV_OVERWRITE=1`、`R1_UNPREFIXED_TOKEN_INVISIBLE=1`、`R1_NS_PRE=1`、`R1_NS_PROD=1`、`R1_NS_UNKNOWN=1`、`R1_WEAPP_SCOPED_WIRED=1`、`R1_WEAPP_RAW_STORAGE_CALLS=0`、`R1_VITEST_EXIT=0`。
  - 用户面语义：`pre` 命名空间读回的令牌必须**等于本环境写入的顾客令牌**，不是另一环境写入的员工令牌（断言对象是读回的令牌值，不是键名）。
  - 可假性：同一 backend 上用**同一命名空间**复刻旧行为，第二次写入必须覆盖第一次 → `R1_CROSS_ENV_OVERWRITE=1`（证明「互不覆盖」不是恒真）。
- **R2**：`R2_LEGACY_KEYS_REMOVED=11`、`R2_LEGACY_TOKEN_GONE=1`、`R2_NON_IDENTITY_KEY_KEPT=1`、`R2_MARKER_SET=1`、`R2_SECOND_RUN_NOOP=1`、`R2_VITEST_EXIT=0`。
- **R3**：`R3_GUEST_ADOPTED=1`、`R3_STAFF_REJECTED=1`、`R3_USER_REJECTED=1`、`R3_NO_ROLE_REJECTED=1`、`R3_STAFF_TOKEN_STORED=0`、`R3_REFRESH_CLEARED=1`、`R3_NETWORK_FAIL_SILENT=1`、`R3_LEGACY_ANY_TOKEN_ADOPTED=1`、`R3_INIT_UNGATED_WRITE=0`、`R3_VITEST_EXIT=0`。
  - 用户面语义：员工身份只能由用户在 `account-select` 显式选择后产生；冷启动不得产生任何非 GUEST 身份。
- **R4**：`R4_REFRESH_REMOVED=1`、`R4_TOKEN_REMOVED=1`、`R4_HOME_RESET=1`、`R4_VITEST_EXIT=0`。
- **R5**：`R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=5`。
- **R6**：`R6_H5_BUILD_EXIT=0`。
- **R7**：`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_APP_BUNDLE=1`。
- **R8**：`R8_SMOKE_EXIT=0`、`R8_SMOKE_FAILED=0`。
- **provenance**：8 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`MISMATCH ` 非预期行；`docs/evidence/3230/` 内不得出现全量 `go test` 行（P20 与本单无关，但保持同口径）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3230/R1-env-storage.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3230/R2-legacy-purge.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3230/R3-silent-guest.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3230/R4-degrade-refresh.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3230/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3230/R6-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3230/R7-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3230/R8-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3230.sh r1` | `docs/evidence/3230/R1-env-storage.txt` | exit 0；首行 provenance；单文件 `vitest run -t "R1 "` 输出 `R1_PRE_TOKEN_KEPT=1`、`R1_PROD_TOKEN_KEPT=1`、`R1_CROSS_ENV_OVERWRITE=1`、`R1_UNPREFIXED_TOKEN_INVISIBLE=1`、`R1_NS_PRE=1`、`R1_NS_PROD=1`、`R1_NS_UNKNOWN=1`、`R1_WEAPP_SCOPED_WIRED=1`、`R1_WEAPP_RAW_STORAGE_CALLS=0`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_PRE_TOKEN_KEPT=1`、`R1_PROD_TOKEN_KEPT=1`、`R1_CROSS_ENV_OVERWRITE=1`、`R1_UNPREFIXED_TOKEN_INVISIBLE=1`、`R1_NS_PRE=1`、`R1_NS_PROD=1`、`R1_NS_UNKNOWN=1`、`R1_WEAPP_SCOPED_WIRED=1`、`R1_WEAPP_RAW_STORAGE_CALLS=0`、`R1_VITEST_EXIT=0` | 两环境共用同一命名空间 → `R1_PRE_TOKEN_KEPT` 变 `0`；`index.weapp.js` 仍裸调 Taro storage → `R1_WEAPP_RAW_STORAGE_CALLS` 非 `0`；`prewx` 映射错误 → `R1_NS_PRE` 变 `0` | dev |
| R2 | `bash scripts/verify-3230.sh r2` | `docs/evidence/3230/R2-legacy-purge.txt` | exit 0；首行 provenance；`vitest run -t "R2 "` 输出 `R2_LEGACY_KEYS_REMOVED=11`、`R2_LEGACY_TOKEN_GONE=1`、`R2_NON_IDENTITY_KEY_KEPT=1`、`R2_MARKER_SET=1`、`R2_SECOND_RUN_NOOP=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R2_LEGACY_KEYS_REMOVED=11`、`R2_LEGACY_TOKEN_GONE=1`、`R2_NON_IDENTITY_KEY_KEPT=1`、`R2_MARKER_SET=1`、`R2_SECOND_RUN_NOOP=1`、`R2_VITEST_EXIT=0` | 清理列表漏项 → `R2_LEGACY_KEYS_REMOVED` 非 `11`；误删非身份键 → `R2_NON_IDENTITY_KEY_KEPT` 变 `0`；不写 marker → `R2_SECOND_RUN_NOOP` 变 `0` | dev |
| R3 | `bash scripts/verify-3230.sh r3` | `docs/evidence/3230/R3-silent-guest.txt` | exit 0；首行 provenance；`vitest run -t "R3 "` 输出 `R3_GUEST_ADOPTED=1`、`R3_STAFF_REJECTED=1`、`R3_USER_REJECTED=1`、`R3_NO_ROLE_REJECTED=1`、`R3_STAFF_TOKEN_STORED=0`、`R3_REFRESH_CLEARED=1`、`R3_NETWORK_FAIL_SILENT=1`、`R3_LEGACY_ANY_TOKEN_ADOPTED=1`、`R3_INIT_UNGATED_WRITE=0`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R3_GUEST_ADOPTED=1`、`R3_STAFF_REJECTED=1`、`R3_USER_REJECTED=1`、`R3_NO_ROLE_REJECTED=1`、`R3_STAFF_TOKEN_STORED=0`、`R3_REFRESH_CLEARED=1`、`R3_NETWORK_FAIL_SILENT=1`、`R3_LEGACY_ANY_TOKEN_ADOPTED=1`、`R3_INIT_UNGATED_WRITE=0`、`R3_VITEST_EXIT=0` | 旧逻辑（任意令牌都落盘）→ `R3_STAFF_TOKEN_STORED` 变 `1`；漏清 refresh → `R3_REFRESH_CLEARED` 变 `0`；`init.js` 仍直接写盘 → `R3_INIT_UNGATED_WRITE` 变 `1`；异常未静默 → `R3_NETWORK_FAIL_SILENT` 变 `0` | dev |
| R4 | `bash scripts/verify-3230.sh r4` | `docs/evidence/3230/R4-degrade-refresh.txt` | exit 0；首行 provenance；`vitest run -t "R4 "` 输出 `R4_REFRESH_REMOVED=1`、`R4_TOKEN_REMOVED=1`、`R4_HOME_RESET=1`、`R4_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R4_REFRESH_REMOVED=1`、`R4_TOKEN_REMOVED=1`、`R4_HOME_RESET=1`、`R4_VITEST_EXIT=0` | 漏清 `refresh_token` → `R4_REFRESH_REMOVED` 变 `0`；不重置首页 → `R4_HOME_RESET` 变 `0` | dev |
| R5 | `bash scripts/verify-3230.sh r5` | `docs/evidence/3230/R5-eslint.txt` | exit 0；首行 provenance；`npx eslint` 退出码与 `no-undef` 计数 `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=5`；末行 `RESULT: PASS` | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=5` | 漏 import → `R5_ESLINT_NO_UNDEF` 非 `0`；少 lint 文件 → `R5_ESLINT_FILES` 非 `5` | dev |
| R6 | `bash scripts/verify-3230.sh r6` | `docs/evidence/3230/R6-h5-build.txt` | exit 0；首行 provenance；`npm run build:h5` 退出码进 token `R6_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R6_H5_BUILD_EXIT=0` | 构建失败 → `R6_H5_BUILD_EXIT` 非 `0` | dev |
| R7 | `bash scripts/verify-3230.sh r7` | `docs/evidence/3230/R7-weapp-build.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + `dist-weapp/app.js` 存在 `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_APP_BUNDLE=1`；末行 `RESULT: PASS` | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_APP_BUNDLE=1` | 构建失败 → `R7_WEAPP_BUILD_EXIT` 非 `0`；产物缺 `app.js` → `R7_WEAPP_APP_BUNDLE` 变 `0` | dev |
| R8 | `bash scripts/verify-3230.sh r8` | `docs/evidence/3230/R8-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码与 failed 计数 `R8_SMOKE_EXIT=0`、`R8_SMOKE_FAILED=0`；末行 `RESULT: PASS` | `R8_SMOKE_EXIT=0`、`R8_SMOKE_FAILED=0` | 既有页面回归 → `R8_SMOKE_EXIT` 非 `0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| weapp 存储层 | `frontend-mobile/src/platform/index.weapp.js:14-39` | 全局键、`session` 别名 `storage`（事实 1/2） |
| 静默启动 | `frontend-mobile/src/platform/init.js:113`、`:119-135` | 无 token → 100ms 后静默请求；`data.token` 无条件落盘（事实 4） |
| 后端静默通道 | `backend/handlers/auth.go:648`（`WxLogin`）、`:782-846`（Channel 3） | IAM 认得 openid 就返回 IAM 令牌，不判 role（事实 5） |
| IAM 歧义判定 | `beaconiam internal/auth/handler.go:289`、`:2401`；`internal/auth/wx_context.go:32`；`internal/service/customer_role.go:60` | `len(rels)` 只数非 member relation；顾客角色可挂在 member relation 上 → 双身份账号被静默签成员工（事实 6） |
| 身份渲染 | `frontend-mobile/src/pages-weapp/Profile.jsx:216-218`、`frontend-mobile/src/utils/role.js:10-17` | `isStaff = role !== 'USER'`（事实 7） |
| 降级清理 | `frontend-mobile/src/services/api.js:294-312`、`:402-433` | 不清 `refresh_token`，可静默续签（事实 8） |
| 显式身份选择 | `frontend-mobile/src/services/api.js:170-290`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:120-150` | N 个上下文 → 进选择页，用户显式选（事实 10） |
| 写 token 调用点 | `grep -rn "setItem('token'" frontend-mobile/src` | 8 处；其中 `init.js:128` 为静默路径，`api.js:69`/`pages-weapp/login` 无调用方（事实 11/12） |
| 构建注入 | `Makefile:85`、`Makefile:91`；`frontend-mobile/config/index.js:22` | `TARO_APP_API_BASE_URL` 构建期注入，prewx / wx 两值确定（事实 3） |
| 端点注册表 | `backend/main.go:163`（`GET /api/config`）、`:189`（`POST /api/auth/wx-login`）、`:190`（`GET /api/auth/wx-accounts`）、`:191`（`POST /api/auth/wx-login-select`）、`:193`（`POST /api/auth/refresh`） | `bash scripts/api-endpoint-check.sh --check` 本计划引用端点 `OK=5 UNKNOWN=0` |
| 测试档位 | `frontend-mobile/vitest.config.js`、`frontend-mobile/scripts/page-smoke/setup.js`、`cart-checkbox-2616.test.jsx:18` | include 仅 `scripts/page-smoke/**/*.test.jsx`；token 走 `process.stdout.write` |
| 既有测试面 | `frontend-mobile/scripts/page-smoke/` | 无 storage/启动会话用例 → 无既有断言需翻转 |
| ESLint / Node | `frontend-mobile/eslint.config.mjs:70`；`AGENTS.md` §Node.js | `**/*.test.jsx` 被忽略；`no-undef: error`；构建须 Node 22 |

**差异核对与损坏输入拒绝**

- Issue 正文只描述现象，未给日志；本计划用「代码事实链」替代运行期日志（事实 1–7 可 `git grep` 复现），并把**唯一活跃的静默令牌来源**（`init.js:128`）作为收口点（事实 11/12）。若 `/work` 复核发现存在第二个活跃静默写入点，必须先回 Architect 扩矩阵，不得自行加改。
- 「同 appid 共用 Storage」是微信平台语义（appid 为 Storage 唯一标识）；本单不依赖该语义的细节版本，因为**命名空间按构建期 `TARO_APP_API_BASE_URL` 计算**，两个环境必然不同（事实 3）。
- 若 `TARO_APP_API_BASE_URL` 为空（本地 dev 构建），命名空间回落 `default`：本地 dev 与预生产/生产互不干扰，且 `resolveEnvNamespace` 对未知 host 用归一化 host，禁止把不同 host 归一到同一命名空间。
- 夹具里的 GUEST/STAFF/USER 令牌必须是**结构等价**的 JWT（`base64url(payload).signature` 形态，`parseJWT` 只取 payload），不得用整串假值绕过 `parseJWT`。

**工具预检（light 边界）**

- 本轮只读：`gh issue view` / `grep` / `sed` / `git log` / `bash scripts/api-endpoint-check.sh --check`（`OK=5 UNKNOWN=0`）。
- `/work` 的重命令（`vitest` / `eslint` / `build:h5` / `build:weapp` / `smoke`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：本期证据全部为 Node/jsdom 层（平台纯逻辑 + 双端构建），**不覆盖真机 Storage 物理隔离**；真机复验（体验版↔正式版来回切换）作为部署侧回评写在 Out of Scope，不当作本单 PASS 条件。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 用**构建期环境命名空间**（`TARO_APP_API_BASE_URL` 派生），不用 token `iss` 比对 | Architect | `iss` 可能为 `beacon-iam` / `localhost:5552`（`backend/middleware/iam.go:82-88` 的合法 issuer 列表），无法稳定区分环境；构建参数由 `Makefile:85/91` 固定 | 已锁定：R1 断言 `pre`/`prod`/未知 host 三种映射 |
| **D2** 遗留未加前缀身份键**不迁移**，只一次性清掉（升级后需重新登录一次） | Owner/Architect | 同一份 Storage 无法判定遗留 token 属于哪个环境（事实 1/3），迁移=重新引入跨环境身份 | 已锁定：R2 断言清理计数与二次 no-op；**用户可见影响**：发布后小程序用户首次打开需重新登录一次（一次性） |
| **D3** 静默启动**只接纳 `role=GUEST`**，非 GUEST 丢弃 + 清 `refresh_token`，不跳登录页 | Architect | Issue 现象即「静默把顾客换成员工」；显式登录/选身份路径已正确（事实 10） | 若 Owner 要求「静默自动恢复顾客身份」，需改 R3 期望并新增 `customer` 上下文请求（会触达 IAM 契约，另立单） |
| **D4** IAM `wx-login` 歧义判定缺陷**不在本单修**（跨仓），本单以客户端闸门收口 | Architect | 本仓唯一活跃静默调用点即被收口处（事实 11/12）；`pages-weapp/login` 与 `api.js wxLogin()` 无调用方（事实 12） | 已在 Out of Scope 写明另立 beaconiam follow-up；若审计要求同单修 IAM，需另立跨仓 Issue |
| **D5** `degradeToGuest()` 同批清 `refresh_token` | Architect | 同族静默换身份路径（事实 8）；`#2111` 已确立 set-or-clear 口径 | 已锁定：R4 断言 |
| **D6** H5 侧不改存储键（不同 origin 天然隔离） | Architect | 预生产/生产 H5 是不同域名（`prewx`/`wx`），localStorage 天然隔离（`docs/topics/wechat/weapp.md:66-72`） | 若审计认为需统一命名空间 → 会改变 H5 全部既有用户本地状态，回 Architect 另立单 |
| **D7** 三处文档同批更新（`weapp.md` / `wechat-login.md` / `h5-weapp-differences.md`） | Architect | `AGENTS.md ## Core Documents` 含前两者；`h5-weapp-differences.md` 为强制同步清单 | 已锁定：`## Core Update` 列出 |
| **D8** `WARN:CHECK_UNKNOWN_TAG code:cross-platform` / `frontend` | Architect | 两个标签不派生检查模块，只标注领域 | 已登记 |
| **D9** 不拆分（5 个产品源文件、2 个新模块） | Architect | 两个半区（存储隔离 / 静默闸门）属**同一不变量**「身份只在用户显式选择时产生，且按环境隔离」；单独任一半仍可复现 Issue 现象（存储隔离后令牌过期仍会静默变员工；只加闸门则跨环境仍互相踢下线） | 若 Owner 要求拆分，按 S1=envStorage、S2=guestSession+degrade 拆两单，R1/R2 与 R3/R4 各自独立可验收 |
| **D10** 真机体验版↔正式版来回切换复验属部署侧回评 | ops | 需要发布小程序体验版（`make weapp-build-pre` + `upload-dev`）与正式版，AI 无微信后台权限 | 记入 Work Summary 的部署侧待办；不作为本单 PASS 条件 |
| **D11** 证据 8 行，全部由 `scripts/verify-3230.sh` 生成（`verify-lib` 对账） | Architect | `#3046`；token 唯一源 = 本计划合同 | 缺行 → plan-lint / P12 判红 |

## Core Update

> `[Core Update Required]`：本单修改的行为被以下核心文档明文记录，文档须与代码同批更新（先文档、后代码）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/topics/wechat/weapp.md` | §66-96 只讲版本/发布，无环境隔离 | 新增「### 环境隔离（storage 命名空间，#3230）」：同 appid 共用 Storage、`pre:`/`prod:` 前缀、升级一次性重新登录、静默启动只接纳 GUEST | 事实 1/3：跨环境键冲突是本缺陷触发器 |
| `docs/topics/wechat/wechat-login.md` | §56-64、§159-176 写「静默通道签发 role=GUEST 或 USER」 | 补充：客户端**冷启动只消费 role=GUEST**，非 GUEST 丢弃并清 `refresh_token`；显式登录/选身份仍是唯一身份来源 | 事实 4/5：静默通道可能返回真实账号令牌 |
| `docs/cases/h5-weapp-differences.md` | §2.1 无存储环境隔离条目 | 登记「环境隔离实现：H5 按 origin 天然隔离 / weapp 按 storage key 命名空间隔离（#3230）」为已核对一致行为 | `AGENTS.md` 强制同步：涉及两端差异必须落到清单 |

## Out of Scope

- **后端/IAM 零改动**：不改 `backend/**`（含 `WxLogin` Channel 3 与 `CreateGuestToken`）、不改 `beaconiam` 仓库代码。
- **IAM `wx-login` 歧义判定缺陷**（事实 6）：`HandleWxLogin` 只用非 member relation 数判歧义，未并入合成「顾客」上下文 → 双身份账号被静默签成员工。属上游契约缝隙；本单以客户端闸门收口，**另立 beaconiam follow-up**（见 Work Summary 待办），不在本单矩阵内。
- **`accounts`/`wx-login-select` 路径重构**：`resolveLogin` 与 `account-select` 已正确，零改动。
- **`pages-weapp/login` 页面**（已注册但无导航入口）与 `services/api.js:67 wxLogin()`（无调用方）：不删除、不改写，另议。
- **非身份型直连 Taro Storage 的 3 处**（`tab_params`、router state）：不改，命名空间只覆盖平台 `storage`/`session` 导出面。
- **H5 存储键命名空间**（D6）：不改。
- **购物车/搜索历史的跨环境迁移**：不迁移（可能把 A 环境的购物车带进 B 环境造成错误下单）；用户本地购物车在升级后不可读（一次性）。
- **真机复验**（D10）：体验版↔正式版真实切换、微信后台设体验版、观察 24h 无身份漂移 → 部署侧回评，不当作 PASS 条件。
- **验收工具零改动**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/tests/**` 零 diff。
- **不新增页面/路由/依赖**：`app.config.ts`、`App-H5.jsx`、`platform/navigation.js`、`package.json` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/platform/envStorage.js`
- `frontend-mobile/src/platform/guestSession.js`
- `frontend-mobile/src/platform/index.weapp.js`
- `frontend-mobile/src/platform/init.js`
- `frontend-mobile/src/services/api.js`
- `frontend-mobile/scripts/page-smoke/session-isolation-3230.test.jsx`
- `docs/topics/wechat/weapp.md`
- `docs/topics/wechat/wechat-login.md`
- `docs/cases/h5-weapp-differences.md`
- `scripts/verify-3230.sh`
- `docs/evidence/3230/plan.md`
- `docs/evidence/3230/evidence.json`
- `docs/evidence/3230/pre-ready-3230.json`
- `docs/evidence/3230/R1-env-storage.txt`
- `docs/evidence/3230/R2-legacy-purge.txt`
- `docs/evidence/3230/R3-silent-guest.txt`
- `docs/evidence/3230/R4-degrade-refresh.txt`
- `docs/evidence/3230/R5-eslint.txt`
- `docs/evidence/3230/R6-h5-build.txt`
- `docs/evidence/3230/R7-weapp-build.txt`
- `docs/evidence/3230/R8-smoke.txt`

### Workload

- Size: M
- Basis: 5 个产品/平台源文件（2 个新模块 + 3 处接线/清理）+ 1 个 vitest 用例文件（4 档）+ 1 个证据 runner（8 行）+ 3 处文档；8 条证据行（4 运行期断言、ESLint、H5 构建、weapp 构建、全量 page-smoke）；零 migration / 零 API / 零 DB / 零跨仓代码依赖
- Confidence: medium（缺陷根因链由代码事实锁定；真机物理隔离属部署侧回评，不改变实现）

## Dependencies

无

*Model: deepseek-flash*

