## Accepted Plan — #3004 浏览放行基础层：移除全局核身跳转（hook / api.js 40310 / H5 ProtectedRoute）+ 规格口径（Rev 1）

Tags: bug, code:frontend, code:cross-platform, doc

> **Architect 裁定摘要（develop @ `1df1b9f7a`）**
>
> 1. **「全局拉回」只有三处判据**（Issue 现象「关了小程序重开又被拉回」的直接来源）：
>    ① `frontend-mobile/src/hooks/useIdentityGuard.js:46-83`（`LOCKED_STATUSES` → `redirectToFaceVerify()`，被 **54 个** `pages-weapp/**/index.tsx` 调用）；
>    ② `frontend-mobile/src/services/api.js:495-499`（`request()` 遇 `40310` → 写缓存 + `navigation.redirect`，**并返回 `[]` 吞掉错误**）与 `:575-582`（`apiFetch()` 同型，redirect 后返回原 response）；
>    ③ `frontend-mobile/src/App-H5.jsx:121-156`（`ProtectedRoute` 的 `idBlocked` → `navigation.redirect('/face-verify')` 并 `return null`）。
> 2. **Owner 口径（Issue Core Update，2026-12-04）**：「强制实名」= **不能下单**，不是不能浏览。因此三处判据必须从「全局跳转」降级为「只写缓存 / 只透出错误」，拦截交给下单/支付调用点（#3005）。
> 3. **本单是 foundation**：不保留任何自动跳转；54 个薄壳不改（保 `useIdentityGuard` 导出签名，语义改为只刷新缓存），避免 54 文件扩散与巨型 diff。
> 4. **`request()` 的 `[]` 吞错必须一并修**：现状 `40310` 返回空数组，调用点既拿不到 code 也无法提示（红线：禁止静默吞错）。改为抛出带 `code=40310` 的 Error。
> 5. **证据形态**：hook 与 api.js 可用 page-smoke 真实 `render()`/fetch 打桩断言「无 redirect + 错误带码」（沿用 `cart-29963` / `checkout-duplicate-2979` 手法）；`App-H5.jsx` 的 `ProtectedRoute` 为内部组件，用源码守卫 + 注入负例（UI static exemption，见 D6）。

### 0. 现状判定（逐条）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `hooks/useIdentityGuard.js:9` | `LOCKED_STATUSES = {none, uploaded, rejected}` | 删除「拉回」语义，保留常量仅用于缓存判定或整体移除 |
| 2 | `hooks/useIdentityGuard.js:17-33` | `isExemptPath()` / `redirectToFaceVerify()` | 删除（不再需要豁免页概念） |
| 3 | `hooks/useIdentityGuard.js:46-83` | `check()`：命中锁定态 → `redirectToFaceVerify()` | 改为「只写缓存」，**不导航** |
| 4 | 54 × `pages-weapp/**/index.tsx` | `useIdentityGuard()` | **不改**（保留导出签名） |
| 5 | `services/api.js:495-499` | `request()`：`40310` → 写缓存 + redirect + `return []` | 改为抛 `Error`（带 `code=40310`、文案 `resolveErrorMessage`），不 redirect |
| 6 | `services/api.js:575-582` | `apiFetch()`：`403` + `40310` → 写缓存 + redirect + `return response` | 改为**不 redirect**，原样返回 response（调用点自行判 `code`） |
| 7 | `App-H5.jsx:121-156` | `idBlocked` 异步核身检查 → redirect + `return null` | 删除该分支（保留 token/公开路由判定） |
| 8 | `docs/spec/features.md:18` | 「未提交核身材料则**全局拉回**核身页…」 | 改为「浏览放行，仅下单/支付拦截」 |
| 9 | `docs/spec/api/api.md:588` 附近 | `40310 need_identity` 契约（不含前端行为约束） | 补「前端不得因 40310 做全局跳转，只能由调用点对话框处理」 |
| 10 | `frontend-mobile/scripts/page-smoke/` | 无针对 identity guard / 40310 的用例 | 新增 1 个用例文件（R1/R2） |

**结论**：三处判据同批降级；`request()` 的吞错一并修；54 个薄壳零改动；文档两处口径同步。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. Owner 口径 = Issue `## Core Update`（2026-12-04）与 `docs/spec/features.md:18` 改写后文本；
  2. 错误契约 = `backend/handlers/identity_gate.go:56-68`（`403 + 40310 + data.reasons`）；
  3. 缓存 key = `identity_verify_cache`（`VerifyWarningBar` 等只读消费，必须继续写）；
  4. 现有 page-smoke 手法 = `scripts/page-smoke/cart-item-nav-2963.test.jsx`（`vi.mock('../../src/platform', ...)` + `__envState`）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**：
  1. `grep -c "redirectToFaceVerify" frontend-mobile/src/hooks/useIdentityGuard.js` ≥ 2；
  2. `grep -c "navigation.redirect" frontend-mobile/src/services/api.js` = 2；
  3. `grep -c "idBlocked" frontend-mobile/src/App-H5.jsx` ≥ 3；
  4. `grep -c "全局拉回" docs/spec/features.md` = 1。
- **损坏输入拒绝规则**：
  1. 若改完后 `grep -rn "redirect('/face-verify')\|redirect('/pages-weapp/face-verify/index')" frontend-mobile/src` 仍有**非用户主动入口**命中 → 判红；
  2. 若 `request()` 对 `40310` 仍返回 `[]` 或吞掉 code → 判红（红线：静默吞错）；
  3. 若为「让测试过」而删掉 `identity_verify_cache` 写入 → 判红（`VerifyWarningBar` 依赖）。
- **工具盲区（登记）**：
  1. 54 个薄壳不在本单 diff 内（保签名），因此「无跳转」只能由 hook 行为用例 + 源码守卫证明；
  2. `App-H5.jsx` 的 `ProtectedRoute` 是文件内私有组件 → 源码守卫（R3）；
  3. 真机「重开不拉回」归部署侧（D7）。

### 2. 变更点（逐文件）

**B1. `frontend-mobile/src/hooks/useIdentityGuard.js`**

```js
// #3004（纠正 #2202）：浏览放行。本 hook 只负责把 id_verify_status 写入缓存，
// 供 VerifyWarningBar 等展示层消费；**不得**做任何导航。
export function useIdentityGuard() {
  const check = useCallback(() => {
    if (!isPureCustomer()) return
    apiFetch(`${env.apiBaseUrl}/users/me`)
      .then(r => r.json())
      .then(data => {
        if (data.code === 20000 && data.data?.id_verify_status) {
          setIdentityVerifyCache(data.data.id_verify_status)
        }
      })
      .catch(() => {})
  }, [])
  useEffect(() => { check() }, [check])
  useDidShow(check)
}
```

- 删除 `LOCKED_STATUSES` / `isExemptPath` / `redirectToFaceVerify` / `getCache`（缓存读取仅在需要时保留，若 `getCache` 无其它消费方可删；**保留** `setIdentityVerifyCache` 导出）；
- **不改**导出名与参数（54 个薄壳零 diff）。

**B2. `frontend-mobile/src/services/api.js`**

`request()`（`:495-499`）改为：

```js
if (error.code === 40310) {
  // #3004：不做全局跳转；把结构化错误交回调用点（可关闭对话框见 #3005）
  const blocked = new Error(resolveErrorMessage({ code: error.code, message: error.message }, '请先完成实名认证'))
  blocked.code = 40310
  if (error.data !== undefined) blocked.data = error.data
  throw blocked
}
```

`apiFetch()`（`:575-582`）改为：删除整段 40310 分支（原样 `return response`）。

**B3. `frontend-mobile/src/App-H5.jsx`**

删除 `ProtectedRoute` 内的 `idBlocked` state 与 `useEffect` 核身检查，以及 `if (idBlocked) { navigation.redirect('/face-verify'); return null }`；
保留 token 判定、公开路由判定、`guest_degradation` 处理（其余零改动）。

**B4. 文档（`## Core Update`）**

- `docs/spec/features.md:18`：删除「全局拉回」，改为「**浏览/加购全程放行**；`id_verify_status ∈ {none, uploaded, rejected}` 只在**下单/支付入口**拦截（`40310` → 可关闭对话框 + 暂存订单 + 「去实名认证」，见 §2.6.2a-1 改写）；`pending_review` 可浏览不可下单」；
- `docs/spec/api/api.md` §（`40310 need_identity` 契约处，`:588` 附近）：补一句「**前端不得因 `40310` 触发全局跳转**；调用点必须以便于关闭的对话框处理，并保留 `pending_orders` 暂存」。

**B5. 测试 `frontend-mobile/scripts/page-smoke/identity-browse-3004.test.jsx`**

1. R1（hook 行为，真实 `render()`）：极小组件 `function Harness(){ useIdentityGuard(); return <div data-testid="harness" /> }`；
   - `apiFetch` stub 返回 `{code:20000, data:{id_verify_status:'none'}}` → 断言 `navigation.redirect` **未被调用**、`storage.getItem('identity_verify_cache')` 含 `none`；
   - 同 fixture 分别跑 `uploaded` / `rejected` / `pending_review` / `verified`；
   - `apiFetch` reject（网络失败）→ 不抛、不导航。
2. R2（api 层，真实 `fetch` stub）：`request()`（经 `api.get('/users/me')`）遇 `403` + `{code:40310, message:'请先完成实名认证', data:{reasons:['not_verified']}}` →
   - 断言 `navigation.redirect` **未被调用**；
   - 断言抛出的 Error `code===40310` 且 `data.reasons` 保留；
   - `apiFetch()` 同响应 → 返回 response 且 `code===40310`、无 redirect。

### 3. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 未实名顾客浏览任意页被 `useIdentityGuard` 拉回核身页 | 现状 | **翻转**为不导航（只写缓存） | Owner 口径 |
| F2 | `40310` 在 `request()` 内 redirect 并 `return []` | 现状 | **翻转**为抛 `Error(code=40310)`、不 redirect | 红线（禁吞错）+ Owner 口径 |
| F3 | `40310` 在 `apiFetch()` 内 redirect | 现状 | **翻转**为不 redirect，原样返回 | 同上 |
| F4 | H5 `ProtectedRoute` 的 `idBlocked` redirect | 现状 | **翻转**为删除该分支 | 同上 |
| F5 | `identity_verify_cache` 写入 | 现状 | **保持**（`VerifyWarningBar` 依赖） | §0 第 3 条 |
| F6 | 54 个 `pages-weapp/**/index.tsx` 的 `useIdentityGuard()` 调用 | 现状 | **保持**（签名不变） | D2 |
| F7 | 登录/token/公开路由判定 | 现状 | **保持** | §0 第 7 条 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `useIdentityGuard` 在 5 种 `id_verify_status` 下均不导航，且仍写缓存 | `frontend-mobile/src/hooks/useIdentityGuard.js`、`frontend-mobile/scripts/page-smoke/identity-browse-3004.test.jsx` | `bash scripts/verify-3004.sh r1` | `none` / `uploaded` / `rejected` / `pending_review` / `verified`；含网络失败 | H5 + weapp（jsdom 真实 render） | `GUARD_STATUSES=5`、`GUARD_REDIRECTS=0`、`GUARD_CACHE_WRITTEN=5`、`GUARD_NETWORK_SAFE=1`、`R1_OK=1` | R1 |
| R2 `request()` 对 40310 抛带码错误不跳转；`apiFetch()` 原样返回不跳转 | `frontend-mobile/src/services/api.js`、`frontend-mobile/scripts/page-smoke/identity-browse-3004.test.jsx` | `bash scripts/verify-3004.sh r2` | `403 + 40310 + data.reasons` | H5 + weapp（jsdom fetch 打桩） | `API_REDIRECTS=0`、`REQ_THROWS_40310=1`、`REQ_KEEPS_REASONS=1`、`FETCH_RETURNS_40310=1`、`R2_OK=1` | R2 |
| R3 H5 `ProtectedRoute` 不再因核身状态 redirect（源码守卫 + 注入负例） | `frontend-mobile/src/App-H5.jsx` | `bash scripts/verify-3004.sh r3` | 修后源码 + 两条注入片段（修前 `idBlocked` 版；「删了分支但保留 redirect」版） | H5（源码守卫） | `APPH5_IDBLOCKED_HITS=0`、`APPH5_FACE_VERIFY_REDIRECT=0`、`APPH5_TOKEN_CHECK_KEPT=1`、`APPH5_NAIVE_REDIRECT_RED=1`、`R3_OK=1` | R3 |
| R4 规格口径：浏览放行 / 仅下单支付拦截 / 前端不得全局跳转 | `docs/spec/features.md`、`docs/spec/api/api.md` | `bash scripts/verify-3004.sh r4` | 修后文档 | 文档 | `DOC_NO_GLOBAL_PULLBACK=1`、`DOC_BROWSE_ALLOWED=1`、`DOC_API_NO_GLOBAL_REDIRECT=1`、`R4_OK=1` | R4 |
| R5 pre-ready 门禁 | `docs/evidence/3004/pre-ready-3004.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3004 --summary-file docs/evidence/3004/work-summary.md --changed-files docs/evidence/3004/changed-files.txt --evidence-file docs/evidence/3004/evidence.json --report docs/evidence/3004/pre-ready-3004.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3004` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R5 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3004.sh r1` | `docs/evidence/3004/R1-guard-no-redirect.txt` | exit 0；首行 provenance；含 `GUARD_STATUSES=5`、`GUARD_REDIRECTS=0`、`GUARD_CACHE_WRITTEN=5`、`GUARD_NETWORK_SAFE=1`、`R1_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 任一状态触发 redirect（`GUARD_REDIRECTS` 非 0）或缓存未写（`GUARD_CACHE_WRITTEN` 小于 5）→ 失败 | dev |
| R2 | `bash scripts/verify-3004.sh r2` | `docs/evidence/3004/R2-api-40310.txt` | exit 0；含 `API_REDIRECTS=0`、`REQ_THROWS_40310=1`、`REQ_KEEPS_REASONS=1`、`FETCH_RETURNS_40310=1`、`R2_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 仍有 redirect、`request()` 返回 `[]` 或丢 code/reasons → 失败（静默吞错） | dev |
| R3 | `bash scripts/verify-3004.sh r3` | `docs/evidence/3004/R3-h5-guard.txt` | exit 0；含 `APPH5_IDBLOCKED_HITS=0`、`APPH5_FACE_VERIFY_REDIRECT=0`、`APPH5_TOKEN_CHECK_KEPT=1`、`APPH5_NAIVE_REDIRECT_RED=1`、`R3_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 仍含 `idBlocked`/核身 redirect、或把 token 判定一并删掉、注入片段未判红 → 失败 | dev |
| R4 | `bash scripts/verify-3004.sh r4` | `docs/evidence/3004/R4-docs.txt` | exit 0；含 `DOC_NO_GLOBAL_PULLBACK=1`、`DOC_BROWSE_ALLOWED=1`、`DOC_API_NO_GLOBAL_REDIRECT=1`、`R4_OK=1`；末行 `# RESULT=PASS` | 4 个 token 全为期望值 | 文档仍写「全局拉回」或未写「前端不得全局跳转」→ 失败 | dev |
| R5 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3004 --summary-file docs/evidence/3004/work-summary.md --changed-files docs/evidence/3004/changed-files.txt --evidence-file docs/evidence/3004/evidence.json --report docs/evidence/3004/pre-ready-3004.json` | `docs/evidence/3004/pre-ready-3004.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL → 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `/users/me` 返回 `id_verify_status` 五种值；`apiFetch` 网络 reject；harness 组件真实 `render()` | `npx vitest run --config vitest.config.js scripts/page-smoke/identity-browse-3004.test.jsx`（R1 分组，包装于 `verify-3004.sh r1`） | `docs/evidence/3004/R1-guard-no-redirect.txt` |
| R2 | `fetch` 返回 `403 {code:40310, data:{reasons:['not_verified']}}` | 同一用例文件的 R2 分组（`verify-3004.sh r2`） | `docs/evidence/3004/R2-api-40310.txt` |
| R3 | 修后 `App-H5.jsx` + 两条注入片段 | `bash scripts/verify-3004.sh r3` | `docs/evidence/3004/R3-h5-guard.txt` |
| R4 | 修后 `docs/spec/features.md` 与 `docs/spec/api/api.md` | `bash scripts/verify-3004.sh r4` | `docs/evidence/3004/R4-docs.txt` |
| R5 | 修后 HEAD（干净树、已 push `origin/issue-3004`） | `pre-ready-check.sh` | `docs/evidence/3004/pre-ready-3004.json` |

### Assertions

- **provenance**：首行 `# build=<含 fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 一致（P14）。
- **自检结论**：每份文本产物末行 `# RESULT=PASS` 且 `<RN>_OK=1`。
- **R1**：5 种状态均 `redirect` 调用数 0，缓存写入 5/5；网络失败不抛异常。
- **R2**：`API_REDIRECTS=0`；`request()` 抛错且 `code=40310`、`data.reasons` 保留；`apiFetch()` 返回 response 且 `code=40310`。
- **R3**：`App-H5.jsx` 中 `idBlocked` 与核身 redirect 命中 0，token 判定仍在；两条注入片段判红。
- **R4**：两份文档三段口径齐全。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3004/R1-guard-no-redirect.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3004/R2-api-40310.txt` | 同上 |
| `docs/evidence/3004/R3-h5-guard.txt` | 同上 |
| `docs/evidence/3004/R4-docs.txt` | 同上 |
| `docs/evidence/3004/pre-ready-3004.json` | gate JSON |

- `docs/evidence/3004/evidence.json`：`schema_version=1`、`issue=3004`、`build`/`commit`/`dirty=false`/`plan_sha256`；每行与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render()` harness + `useIdentityGuard` + 导航 spy |
| R2 | render | jsdom 真实 `api.get`/`apiFetch` + fetch 打桩 + 导航 spy |
| R3 | static | `App-H5.jsx` 源码守卫 + 两条注入负例（UI static exemption，Owner 豁免见 D6） |
| R4 | doc | 两份规格口径断言 |
| R5 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 三处判据同批降级：hook 只写缓存、`request()` 抛码、`apiFetch()` 原样返回、`App-H5` 删除 `idBlocked` | Owner 口径 + 红线（禁吞错） |
| D2 | **保留** `useIdentityGuard` / `setIdentityVerifyCache` 导出签名，54 个薄壳零改动（避免 54 文件扩散）；文件头写明新口径 | 本计划锁定 |
| D3 | `identity_verify_cache` 继续写入（`VerifyWarningBar` 等展示层依赖） | §0 第 3 条 |
| D4 | `request()` 的 `40310` 必须带 `code` 与 `data.reasons` 抛出，不得返回 `[]` | 调用点（#3005）按 reasons 分流的前提 |
| D5 | 不改后端；不改核身页/注册落地页（#3006）；不改上传链路（#3007） | 子任务边界 |
| D6 | R3 证据 = 源码守卫（`ProtectedRoute` 为私有组件），**UI static exemption（Owner 豁免）** 沿用 #2674 D9 / #2703 D6 / #2733 D6；R1/R2 必须有真实 render | Architect / Owner |
| D7 | 真机「重开不拉回 / 浏览全程放行」复验归部署侧 `[Ops-Followup of #3004]`（`waitForConfirm`，无 `status:*`） | Architect / ops |
| D8 | 全量 page-smoke / `build:weapp` 交批次 gate #2450；行级只跑 1 个定向用例文件 | #2651 |
| D9 | `historical_baseline` = 修前三处全局跳转 + `40310` 返回 `[]`；`target_semantics` = 零自动跳转 + 结构化抛出 | 本计划锁定 |

### 10. Out of Scope

- 不改 54 个 `pages-weapp/**/index.tsx` 薄壳（D2）。
- 不改下单/支付调用点的对话框（#3005）。
- 不改核身页出口、注册落地页（#3006）。
- 不改上传链路（#3007）。
- 不改后端 `identity_gate.go` 与 `40310` 契约本身（只补文档口径）。
- 不改 `docs/spec/ui/ui.md`（§2.6.2a-1 由 #3006 负责，避免同文件并行冲突）。
- 不跑全量 `npm run smoke` / `npm run build:weapp`。

### Dependencies

- none

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 未实名顾客一进首页就被搬到核身页 | 纯顾客 + `id_verify_status ∈ {none,uploaded,rejected}` | hook 把「未实名」当「禁止浏览」 | 无「浏览不得导航」断言 | 54 个页面薄壳 | 判据层 | R1 五状态 `GUARD_REDIRECTS=0` | D1 + R1 |
| 关掉小程序重开又被拉回 | 冷启动再次触发 hook | 同上（缓存态即拉回） | 无冷启动回归 | 同上 | 判据层 | R1 覆盖 `useDidShow` 路径 | D1 + 部署侧复验 |
| 下单被拦时前端无提示（只跳页面） | `40310` 命中 api 层 | `request()` 返回 `[]` 吞错 | 无「错误必须带码」断言 | 所有 `request()` 调用点 | 传输层 | R2 `REQ_THROWS_40310=1` | D4 |
| 调用点拿不到 `reasons` 无法分流 | 同上 | 结构化 `data` 被丢弃 | 无 reasons 断言 | #3005 四个调用点 | 传输层 | R2 `REQ_KEEPS_REASONS=1` | D4 |
| H5 与 weapp 口径不一致（只改一端） | 两套入口 | 无跨端对等断言 | 无双端行 | `App-H5` vs 54 壳 | 判据层 | R1（两端形态）+ R3 | 计划双端 |
| 为让测试过而删掉缓存写入 | 「简化」hook | 误以为缓存无用 | 无缓存断言 | `VerifyWarningBar` | 判据层 | R1 `GUARD_CACHE_WRITTEN=5` | D3 |
| 54 文件大 diff 引入回归 | 直接删 hook 调用 | 低估扩散面 | 无「薄壳零 diff」断言 | 所有页面薄壳 | 范围层 | D2 + 只改 1 个 hook 文件 | D2 |
| 规格继续写「全局拉回」 | 文档未同步 | 口径与实现脱节 | 无文档断言 | `ui.md` §2.6.2a-1（#3006） | 文档层 | R4 | 文档断言纳入合同 |

### 12. Files（变更文件清单）

- `frontend-mobile/src/hooks/useIdentityGuard.js`（只写缓存、零导航；删除豁免页与跳转）
- `frontend-mobile/src/services/api.js`（`request()` 40310 抛码；`apiFetch()` 删除跳转）
- `frontend-mobile/src/App-H5.jsx`（删除 `idBlocked` 核身跳转分支）
- `frontend-mobile/scripts/page-smoke/identity-browse-3004.test.jsx`（新增：R1/R2 用例）
- `docs/spec/features.md`（实名核身条目改为浏览放行）
- `docs/spec/api/api.md`（40310 前端行为约束）
- `scripts/verify-3004.sh`（新增：r1–r4 证据生成器）
- `docs/evidence/3004/R1-guard-no-redirect.txt`
- `docs/evidence/3004/R2-api-40310.txt`
- `docs/evidence/3004/R3-h5-guard.txt`
- `docs/evidence/3004/R4-docs.txt`
- `docs/evidence/3004/pre-ready-3004.json`
- `docs/evidence/3004/evidence.json`
- `docs/evidence/3004/plan.md`
- `docs/evidence/3004/work-summary.md`
- `docs/evidence/3004/changed-files.txt`

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/features.md:18` | 「未提交核身材料则**全局拉回**核身页（仅纯顾客，`我的`页/核身页豁免…）」 | 改为「**浏览/加购全程放行**；`{none,uploaded,rejected}` 只在**下单/支付入口**拦截（`40310` → 可关闭对话框 + 暂存订单）；`pending_review` 可浏览不可下单」 | 与 Owner 2026-12-04 口径一致；旧文本是「小黑屋」的成文依据 |
| `docs/spec/api/api.md`（`40310 need_identity` 契约处，`:588` 附近） | 只写服务端返回码与 `data.reasons` | 追加「前端**不得**因 `40310` 触发全局跳转；调用点必须以可关闭对话框处理并保留 `pending_orders` 暂存」 | 修复三处全局跳转的口径依据；防止再次漂移 |

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Workload

- Size: M
- Basis: 3 个产品文件（hook / api / App-H5）+ 1 个新增用例文件 + 2 份规格 + 1 个证据脚本 + 5 条证据行；无后端、无 migration、无端点变更；54 个薄壳零改动
- Confidence: high（三处判据行号与吞错行为均静态可证；hook/api 可用既有 page-smoke 手法真实 render）

*Model: DeepSeek V4.1 Flash 1017*

