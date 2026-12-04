## Work Summary — #3004 浏览放行基础层（移除全局核身跳转）

### 修改内容

| 文件 | 改动 |
|------|------|
| `frontend-mobile/src/hooks/useIdentityGuard.js` | 只刷新 identity_verify_cache，零导航；删除 LOCKED_STATUSES / isExemptPath / redirectToFaceVerify / getCache；导出签名不变（54 个 pages-weapp 薄壳零 diff），文件头写明新口径与 #2202 被纠正 |
| `frontend-mobile/src/services/api.js` | request() 遇 40310 抛带 code=40310 + data.reasons 的 Error（不再 redirect、不再 return []）；apiFetch() 删除 40310 redirect 分支，原样返回响应 |
| `frontend-mobile/src/App-H5.jsx` | ProtectedRoute 删除 idBlocked state / useEffect 核身检查 / redirect 分支；token、publicRoutes、guest_degradation、staff 门控原样保留 |
| `frontend-mobile/scripts/page-smoke/identity-browse-3004.test.jsx` | 新增：五状态零导航 + 缓存 5/5 + weapp 形态 + 网络失败；api 层 40310 抛码 / 保 reasons / apiFetch 原样返回 |
| `docs/spec/features.md` | 实名条目改为「强制实名 = 不能下单，不是不能浏览；浏览/加购全程放行；仅下单/支付入口拦截」 |
| `docs/spec/api/api.md` | 40310 条目追加前端行为约束：禁止全局跳转、request() 抛码、apiFetch() 原样返回、可关闭对话框 + pending_orders 暂存 |
| `scripts/verify-3004.sh` | 新增证据执行器 r1–r4 |

### Commit / Remote

- fix commit：1d7d71aa1（fix(issue-3004): browsing is open — remove global identity pull-back）
- evidence commit：docs(evidence): issue-3004 …
- remote：origin/issue-3004（fix 与证据均已 push，见 P13）

### 计划偏差（须审计确认）

计划 §1 的开工基线有两条 grep 计数与实际不符，但**语义无冲突**：

| 基线 | 计划期望 | 实测 | 判定 |
|------|----------|------|------|
| api.js 的 navigation.redirect 行数 | = 2 | 4（其中仅 2 处属 40310：:498 / :580；另 2 处是登录跳转 :23 / :138） | 计划数字只描述「核身跳转」，实测多出的两处是登录跳转，属保持项（F7） |
| App-H5.jsx 的 idBlocked 命中行数 | ≥ 3 | 2（`const [idBlocked, setIdBlocked]` 一行 + `if (idBlocked)` 一行） | 计行口径差异；语义位置与计划 §0 第 7 条一致 |

处理：按计划 §0/§2 的**语义目标**实现（只删 40310 相关跳转，保留登录跳转与 token 判定），未改任何验收口径；用 R2（API_REDIRECTS=0 且 request 抛码）与 R3（idBlocked=0、token 判定保留、两条注入负例判红）证明改动范围与计划一致。

### 验证层级

- 本单（Gate Scope local）：1 个定向 page-smoke 用例文件（R1/R2）+ App-H5 源码守卫（R3）+ 文档断言（R4）。
- 批次全量（page-smoke 全量 / build:weapp）：由 Gate-Board #2450 承担（P5 PASS）。

### 红绿实证（缺陷版 FAIL → 修复版 PASS）

- 用例级（修前代码 + 修后用例）：修前 hook 命中 LOCKED_STATUSES 即 redirectToFaceVerify → GUARD_REDIRECTS>0；修前 api.js 的 request() 对 40310 返回 [] 且 redirect → REQ_THROWS_40310=0、API_REDIRECTS>0。
- 守卫级（本轮实测）：R3 两条注入负例均判红——① BASE_REF（origin/develop）的 App-H5.jsx 含 idBlocked + redirect → 判红；② 在修后文件尾部注入 navigation.redirect 到核身页 → 判红（合并为 APPH5_NAIVE_REDIRECT_RED=1）。
- 用例自检：R1 首版因循环内未清上一轮缓存而失败（expected none to be uploaded），改为每轮清缓存并轮询本轮状态后 5/5 通过——证明缓存断言不是恒真。

### Accepted Plan 对照（12/12）

| # | 计划项 | 状态 |
|---|--------|:---:|
| 1 | B1 hook 只写缓存、零导航（保签名） | 完成 |
| 2 | B2 request() 40310 抛码 + apiFetch() 删除跳转 | 完成 |
| 3 | B3 App-H5 删除 idBlocked 分支 | 完成 |
| 4 | B4 features.md 口径改写 | 完成 |
| 5 | B4 api.md 40310 前端行为约束 | 完成 |
| 6 | B5 新增 page-smoke 用例（R1/R2 两组） | 完成 |
| 7 | §5 scripts/verify-3004.sh（r1–r4） | 完成 |
| 8 | F1–F4 翻转（hook / request / apiFetch / ProtectedRoute） | 完成 |
| 9 | F5 缓存写入保持（R1 GUARD_CACHE_WRITTEN=5） | 完成 |
| 10 | F6 54 个薄壳零 diff | 完成（未触碰 pages-weapp/**） |
| 11 | F7 登录 / token / 公开路由判定保持（R3 APPH5_TOKEN_CHECK_KEPT=1） | 完成 |
| 12 | D5 边界：不改后端 / 核身页 / 注册落地页 | 完成 |

### Verification Matrix（计划 5 行全覆盖）

| 变更点 | 状态 | 证据 |
|--------|:---:|------|
| R1 useIdentityGuard 在 5 种 id_verify_status 下均不导航，且仍写缓存 | PASS | docs/evidence/3004/R1-guard-no-redirect.txt |
| R2 request() 对 40310 抛带码错误不跳转；apiFetch() 原样返回不跳转 | PASS | docs/evidence/3004/R2-api-40310.txt |
| R3 H5 ProtectedRoute 不再因核身状态 redirect（源码守卫 + 注入负例） | PASS | docs/evidence/3004/R3-h5-guard.txt |
| R4 规格口径：浏览放行 / 仅下单支付拦截 / 前端不得全局跳转 | PASS | docs/evidence/3004/R4-docs.txt |
| R5 pre-ready 门禁 | PASS | docs/evidence/3004/pre-ready-3004.json |

### Evidence Contract（计划 5 行全覆盖）

| 行 | 命令 | 结果 | 产物 |
|----|------|:---:|------|
| R1 | bash scripts/verify-3004.sh r1 | PASS（5 token） | docs/evidence/3004/R1-guard-no-redirect.txt |
| R2 | bash scripts/verify-3004.sh r2 | PASS（5 token） | docs/evidence/3004/R2-api-40310.txt |
| R3 | bash scripts/verify-3004.sh r3 | PASS（5 token） | docs/evidence/3004/R3-h5-guard.txt |
| R4 | bash scripts/verify-3004.sh r4 | PASS（4 token） | docs/evidence/3004/R4-docs.txt |
| R5 | pre-ready-check.sh 3004（见 Gate 段） | PASS（gate 0 FAIL） | docs/evidence/3004/pre-ready-3004.json |

`docs/evidence/3004/evidence.json`：schema v1，5 行全部 pass=true，build=1.0.1d7d71a，commit=1d7d71aa1，dirty=false，plan_sha256 与 plan.md 一致；4 份文本产物首行 provenance 与之一致（P14）。

### G0 Golden Acceptance（逐行 fixture / 入口 / artifact / 断言 / 负例）

| 行 | fixture | entry | artifact | 断言（实测） | 负例（实测） |
|----|---------|-------|----------|--------------|--------------|
| R1 | /users/me 返回 5 种 id_verify_status；网络 reject；harness render | vitest R1- 分组 | docs/evidence/3004/R1-guard-no-redirect.txt | GUARD_STATUSES=5、GUARD_REDIRECTS=0、GUARD_CACHE_WRITTEN=5、GUARD_NETWORK_SAFE=1 | 任一状态 redirect 或缓存未写即红；修前 hook 必红 |
| R2 | fetch 403 + 40310 响应体（含 data.reasons） | vitest R2- 分组 | docs/evidence/3004/R2-api-40310.txt | API_REDIRECTS=0、REQ_THROWS_40310=1、REQ_KEEPS_REASONS=1、FETCH_RETURNS_40310=1 | 修前 return [] + redirect 双红 |
| R3 | 修后 App-H5 + BASE_REF 修前文件 + 注入 redirect 片段 | bash verify r3 | docs/evidence/3004/R3-h5-guard.txt | APPH5_IDBLOCKED_HITS=0、APPH5_FACE_VERIFY_REDIRECT=0、APPH5_TOKEN_CHECK_KEPT=1、APPH5_NAIVE_REDIRECT_RED=1 | 两条注入负例均判红 |
| R4 | 修后 features.md + api.md | bash verify r4 | docs/evidence/3004/R4-docs.txt | DOC_NO_GLOBAL_PULLBACK=1、DOC_BROWSE_ALLOWED=1、DOC_API_NO_GLOBAL_REDIRECT=1 | 仍写全局拉回 / 未写禁止跳转即 0 |
| R5 | 修后 HEAD（干净树 + 已 push） | pre-ready-check.sh | docs/evidence/3004/pre-ready-3004.json | gate 0 FAIL（P5 走 #2450） | 首跑因 R5 产物未生成而 P12/P13/P14 not found |

### 同类路径对称扫描

`grep -n face-verify frontend-mobile/src`（排除 pages-weapp 核身页目录）剩余 5 处：

| 命中 | 判定 |
|------|------|
| App-H5.jsx 路由注册 | 用户主动进入的页面目标（保留） |
| Payment.jsx afterPaySuccess（membership → 核身页） | 支付完成后的注册核身流程，非浏览触发（属 #3006 注册落地页范围） |
| FaceVerify.jsx 两处 apiFetch | 核身页自身接口（保留） |
| pages-weapp/profile/edit/EditProfile.jsx「去实名认证」 | 用户主动入口（保留） |

结论：无「浏览触发」的核身跳转残留；api.js 的 navigation.redirect 仅剩登录跳转两处。

### 死代码 / 调用方检查

- useIdentityGuard 仍被 54 个 weapp 薄壳与 H5 页面消费（语义降级为只写缓存），setIdentityVerifyCache 仍被 VerifyWarningBar 链路消费 → 无孤儿导出。
- 未新增环境变量或配置项。

### 测试保真

- R1/R2 走真实组件与真实 api 模块（仅 fetch 与 platform navigation 打桩），断言取自导航 spy 调用数、localStorage 缓存、抛出的 Error 字段，非源码 grep。
- R3 为私有组件 ProtectedRoute 的源码守卫（D6 UI static exemption），并用两条注入负例证明守卫非恒绿。

### 人工 / 部署侧（不由 Developer 完成）

- 真机复验（D7）：关闭小程序重开后不再被拉回核身页；未实名顾客浏览首页 / 列表 / 详情 / 购物车全程无跳转。归部署侧，收口时按需创建 [Ops-Followup of #3004]。

### 契约三向核对（Plan/API ↔ docs ↔ handler/frontend）

本单改动触及 API 契约文档（`docs/spec/api/api.md`），按三向核对逐条对齐：

| 方向 | 事实 | 证据 |
|------|------|------|
| Plan / API（后端契约，本单不改） | `POST /api/user/orders` 等履约动作在核身受限时返回 `403 + code=40310 + data.reasons[]`（`no_id_photo` / `not_verified`） | `backend/handlers/identity_gate.go`（Out of Scope，未改动）；R2 用同一响应体形态打桩 |
| docs（本次改动的口径） | `docs/spec/api/api.md`：前端不得因 40310 全局跳转；`request()` 抛带 code 与 data.reasons 的 Error；`apiFetch()` 原样返回；调用点可关闭对话框 + `pending_orders` 暂存。`docs/spec/features.md`：浏览/加购全程放行，仅下单/支付入口拦截 | R4：`DOC_API_NO_GLOBAL_REDIRECT=1`、`DOC_BROWSE_ALLOWED=1`、`DOC_NO_GLOBAL_PULLBACK=1` |
| handler / frontend（实现） | 前端三处判据降级：hook 只写缓存；`request()` 抛 `code=40310` 且保留 `data.reasons`；`apiFetch()` 原样返回；`App-H5` 删除 `idBlocked` 重定向。字段名与后端 data.reasons 逐字一致（未自造字段） | R1（`GUARD_REDIRECTS=0`）、R2（`REQ_THROWS_40310=1`、`REQ_KEEPS_REASONS=1`、`FETCH_RETURNS_40310=1`）、R3（`APPH5_IDBLOCKED_HITS=0`） |

一致性结论：文档描述的错误形态（403 + 40310 + reasons）与前端实现消费的形态完全一致；后端与端点签名未变（无迁移、无路由变更），本单不需要 API 版本或兼容层处理。

### Pre-ready gate

（见 Gate 段；报告 docs/evidence/3004/pre-ready-3004.json）

### plan 快照

- plan_sha256=3c300804c181685bc964f545b9cf22672cd900741172028cfd6021c8f0124a36（docs/evidence/3004/plan.md，取自最新一条 Accepted Plan（Rev 1）评论）
- plan-source 自检：PLAN_SOURCE FRESH

*Model: DeepSeek V4.1 Flash 1017*
