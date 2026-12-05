## Work Summary — #2998 PC 顾客域下单身份门控可达性

### 修改内容

| 文件 | 改动 |
|------|------|
| `frontend-pc/src/utils/role.js` | 新增 PC 身份判据唯一 owner：parseJwtPayload + isStaffRole，镜像后端 middleware.IsStaffContext（oid/tid 非空或 role 非空且非 USER/GUEST）；不读 user_business_role（#2686） |
| `frontend-pc/src/pages/InstrumentDetailUser.jsx` | 员工身份：按钮 disabled 增加 staffBlocked、按钮下方渲染 Alert 提示（data-testid=staff-order-blocked-hint，文案取 ERROR_CODE_MAP[40312]）；handleRent 前置守卫先于 orderData/POST；catch 改走 userFacingErrorMessage(error, '创建订单失败') |
| `frontend-pc/src/services/api.js` | **未改动**（见「计划偏差」）：getToken 早已由文件末尾 export { getToken, request, fetchBlob } 导出，计划 B2 的 export 改造会造成重复导出并打断构建 |
| `frontend-pc/tests/staffRole-2998.test.mjs` | 新增：判据真值表（4 员工形态 + 3 顾客/访客形态 + 损坏/缺失 token 不抛异常） |
| `frontend-pc/tests/staffOrderGateWiring-2998.test.mjs` | 新增：8 项接线断言 + BASE_REF 修前锚点 + 两条注入负例（修前固定串版、删提示元素版） |
| `frontend-pc/tests/staffOrderMessage-2998.test.mjs` | 新增：403 → ApiError(40312) → userFacingErrorMessage 可达 + PC/mobile 字面量逐字一致 + 兜底边界 |
| `docs/spec/ui/ui.md` | 新增 §3.30「PC 顾客域下单身份门控（#2964 / #2998）」：判据、员工可见形态、唯一错误出口 |
| `scripts/verify-2998.sh` | 新增证据执行器（r1–r5），产物落 docs/evidence/2998/ |

### Commit / Remote

- fix commit：86e63f0a315aeef97d658572a4ee81cd6af0b50f（fix(issue-2998): PC instrument detail gates staff from customer checkout）
- evidence commit：docs(evidence): issue-2998 …
- remote：origin/issue-2998（fix 与证据均已 push，见 P13 结果）

### 计划偏差（须审计确认）

计划的 B2 要求把 frontend-pc/src/services/api.js 第 7 行 的 `function getToken()` 改成 `export function getToken()`，其开工基线第 4 条只检查 `export function getToken` 字面量命中为 0。
实际代码在文件末尾已有 `export { getToken, request, fetchBlob }`（第 750 行），即 getToken **早已导出**；按 B2 改造会与既有 export 列表重复，`vite build` 直接报 Multiple exports with the same name（本轮已实测：eslint Parsing error + build 失败）。

处理：**撤回 api.js 改动**（该文件在本单零变更），页面仍从 services/api 模块取 getToken——计划意图（复用既有 token 语义、不重复实现取 token）完全达成，验收合同（R1–R6 的 assert/expected）逐字未改。按 work.md「计划偏差」条款如实登记：未修改任何验收口径，仅跳过一条不可实施且不必要的编辑。

### 验证层级

- 本单（Gate Scope local）：三个 node --test 定向文件 + docs 口径断言 + 三个改动文件 eslint + frontend-pc 生产构建（vite，经 host 锁）。
- 批次全量：由 Gate-Board #2450 承担（P5 PASS：covered by gate wave board）。

### 红绿实证（缺陷版 FAIL → 修复版 PASS）

一、构建级红样（本轮真实发生，已修正后转绿）：

```
首版把 getToken 改成 export function 后：
  eslint: /frontend-pc/src/services/api.js 751 null Parsing error: Duplicate export 'getToken'
  vite build: ERROR: Multiple exports with the same name "getToken"
  → R5_ESLINT_ERRORS=1 R5_BUILD_EXIT=1 R5_BUILD_INDEX=0 → RESULT: FAIL
撤回 api.js 改动后重跑：
  → R5_ESLINT_ERRORS=0 R5_BUILD_EXIT=0 R5_BUILD_INDEX=1 → RESULT: PASS
```

二、接线级红样（BASE_REF 修前锚点 + 两条注入负例，均在 R2 产物内）：

- BASE_REF=origin/develop 的修前页面：staffBlocked/isStaffRole 命中 0、userFacingErrorMessage 命中 0，同一断言函数判定 ok=false。
- 注入修前朴素片段（固定串、无身份门控）：buttonDisabled=0、hintElement=0、bareGenericGone=0，ok=false。
- 注入「有守卫但删掉 Alert 提示」片段：hintElement=0，ok=false。
- 三种形态均判红，说明 R2 的接线断言不是恒真守卫。

### Accepted Plan 对照（12/12）

| # | 计划项 | 状态 |
|---|--------|:---:|
| 1 | B1 新增 PC 身份判据 utils/role.js | 完成 |
| 2 | B2 api.js 导出 getToken | 不适用（早已导出，改动会致重复导出；见「计划偏差」） |
| 3 | B3 页面身份前置 + 提示 + handler 守卫 + 错误透传 | 完成 |
| 4 | B4 三个 node --test 测试文件（含两条注入负例） | 完成 |
| 5 | B5 scripts/verify-2998.sh（r1–r5） | 完成 |
| 6 | B6 ui.md §3.30 口径（Core Update Required） | 完成 |
| 7 | 语义变更 F1 翻转（员工 → 禁用 + 文案 + 不发 POST） | 完成 |
| 8 | F2–F6 保持（顾客下单、ApiError 契约、兜底、双端文案、无调用方 API 不动） | 完成 |
| 9 | D3 守卫先于 POST（双保险） | 完成（R2_HANDLER_GUARD_BEFORE_POST=1） |
| 10 | D5 fail-open（无/过期 token 判顾客） | 完成（R1_NULL_TOKEN=0 + 判据返回 false） |
| 11 | D6 UI static exemption（源码接线 + 注入负例 + BASE_REF） | 完成（R2） |
| 12 | D10 Gate Scope local + Gate-Board #2450 | 完成 |

### Verification Matrix（计划 6 行全覆盖）

| 变更点 | 状态 | 证据 |
|--------|:---:|------|
| R1 PC 身份判据真值表：员工（oid/tid/非 USER 角色，含遗留 USER+oid）为真，顾客/访客/损坏 token 为假 | PASS | docs/evidence/2998/R1-staff-role.txt |
| R2 页面接线：员工身份禁用「立即租赁」并显示 40312 文案，handleRent 守卫先于 POST；catch 改用透传；修前片段与「删提示」片段均判红 | PASS | docs/evidence/2998/R2-wiring.txt |
| R3 40312 文案可达：403 → ApiError(code=40312) → userFacingErrorMessage 返回员工可行动文案；PC/mobile 字面量逐字一致 | PASS | docs/evidence/2998/R3-message.txt |
| R4 UI 规格口径：PC /instruments/:id 的门控与文案出口写入规格，且不再允许固定串兜底 | PASS | docs/evidence/2998/R4-docs.txt |
| R5 改动文件 lint 零 error + PC 生产构建通过 | PASS | docs/evidence/2998/R5-lint-build.txt |
| R6 pre-ready 门禁（静态 + 证据 + P5 批次绑定） | PASS | docs/evidence/2998/pre-ready-2998.json |

### Evidence Contract（计划 6 行全覆盖）

| 行 | 命令 | 结果 | 产物 |
|----|------|:---:|------|
| R1 | bash scripts/verify-2998.sh r1 | PASS（11 token） | docs/evidence/2998/R1-staff-role.txt |
| R2 | bash scripts/verify-2998.sh r2 | PASS（14 token） | docs/evidence/2998/R2-wiring.txt |
| R3 | bash scripts/verify-2998.sh r3 | PASS（7 token） | docs/evidence/2998/R3-message.txt |
| R4 | bash scripts/verify-2998.sh r4 | PASS（5 token） | docs/evidence/2998/R4-docs.txt |
| R5 | bash scripts/verify-2998.sh r5 | PASS（4 token） | docs/evidence/2998/R5-lint-build.txt |
| R6 | pre-ready-check.sh 2998（见 Gate 段） | PASS（gate 0 FAIL） | docs/evidence/2998/pre-ready-2998.json |

`docs/evidence/2998/evidence.json`：schema v1，6 行全部 pass=true，build=1.0.86e63f0，commit=86e63f0a315aeef97d658572a4ee81cd6af0b50f，dirty=false，plan_sha256 与 plan.md 一致，5 份文本产物首行 provenance 与之一致（P14）。

### G0 Golden Acceptance（逐行 fixture / 入口 / artifact / 断言 / 负例）

| 行 | fixture | entry | artifact | 断言（实测） | 负例（实测） |
|----|---------|-------|----------|--------------|--------------|
| R1 | 10 组 JWT claims（USER+oid、USER+tid、STAFF、OWNER、USER、无角色、GUEST、not-a-jwt、a.b.c、null） | node --test 判据真值表 | docs/evidence/2998/R1-staff-role.txt | 11 token 全为期望值 | 损坏/缺失 token 不抛异常且判假 |
| R2 | 修后页面源码 + BASE_REF 修前源码 + 两条注入片段 | node --test 接线守卫 | docs/evidence/2998/R2-wiring.txt | 14 token 全为期望值 | BASE_REF 与两条注入片段均判红 |
| R3 | resolveHttpFailure(403, code=40312) + 中文 message 形态 + 两端源文件字面量 | node --test 文案链路 | docs/evidence/2998/R3-message.txt | 7 token 全为期望值 | 非 ApiError 仍回落中文兜底（不透出 ASCII） |
| R4 | 修后 ui.md §3.30 | grep 口径断言 | docs/evidence/2998/R4-docs.txt | 5 token 全为期望值 | 缺任一段落即 0 |
| R5 | 三个改动文件 + frontend-pc 生产构建 | eslint + vite build（host 锁） | docs/evidence/2998/R5-lint-build.txt | 4 token 全为期望值 | 重复导出时实测 1/1/0 → FAIL |
| R6 | 修后 HEAD（干净树 + 已 push） | pre-ready-check.sh | docs/evidence/2998/pre-ready-2998.json | gate 0 FAIL（P5 走批次看板 #2450） | 首跑因 R6 产物未生成而 P12 artifact not found（自引用行两段式） |

### 同类路径对称扫描

- `grep -rn "user/orders" frontend-pc/src` 仅 2 处：本页（已加门控）与 services/api.js 的 ordersApi.create（无调用方，Out of Scope 明列不改）。
- `grep -rln "POST /api/user/orders\|api.post('/user/orders'" frontend-pc/src` 仅本页 → 无第二个 PC 下单调用点（计划「损坏输入拒绝规则 3」不触发，无需扩面）。
- 其他 PC 顾客域页面（结算/支付）在 PC 端不存在对应路由，移动端同类门控已由 #2962 / #2964 覆盖（本单不改 frontend-mobile）。

### 死代码 / 调用方检查

- 新增 isStaffRole 被本页消费（每渲染调用一次），另有真值表与接线断言消费；无「新代码无调用方」问题。
- getToken 的导出列表既有，本单未新增导出；未新增环境变量或配置项。

### 测试保真

- R1/R3 为真值 + 链路断言（真实 import 生产模块，非 mock）。
- R2 的 8 项接线断言与两条负例共用同一 evaluate() 函数，负例真能判红（已实测三条红样）。
- R5 的 eslint/build 使用真实 frontend-pc 依赖与真实 vite 构建产物（dist/index.html）。

### 人工 / 部署侧（不由 Developer 完成）

- 真实浏览器复验（D9）：员工身份 → 按钮禁用 + 40312 提示可见 + 网络面板无 POST /api/user/orders；顾客身份 → 可正常建单。归部署侧，收口时按需创建 [Ops-Followup of #2998]。

### Pre-ready gate

RESULT: PASS（exit 0），报告 `docs/evidence/2998/pre-ready-2998.json`；6 行证据（R1–R6）全部通过 P12 合同比对与 P14 provenance 校验。

| 检查 | 结果 |
|------|------|
| P1 plan 四段 | PASS |
| P2 Work Summary 覆盖矩阵 | PASS（6 行） |
| P3 证据路径可持久 | PASS |
| P4 affected-cmd | WARN（计划 Gate 行未指定；受影响测试由 R1/R2/R3 行级证据覆盖） |
| P5 full gate | PASS（批次看板 #2450，local scope） |
| P6 变更范围 | PASS |
| P11 worktree/祖先 | PASS |
| P12 Evidence Contract | PASS（6 行与计划逐字一致 + 产物齐全） |
| P13 push 校验 | PASS |
| P14 产物 provenance | PASS（6 份） |
| P16 UI static exemption | PASS（D6 已登记豁免） |
| P17 plan 快照一致 | PASS |
| P18 tooling_commit | PASS |
| P19 claim-base 祖先 | PASS |
| P20 无本地全量痕迹 | PASS |

说明：R6 行引用 gate 自身的报告，首跑因该产物尚未生成而 P12/P13/P14 报 not found；生成并 push 报告后二次运行全部 PASS（自引用合同行的两段式验证，非合同漂移）。

plan_sha256=d030753ad8ad8cffcc824de314ca4b14d81b9a5dfc874fc01347b1619d97d9e3

### plan 快照

- plan_sha256=d030753ad8ad8cffcc824de314ca4b14d81b9a5dfc874fc01347b1619d97d9e3（docs/evidence/2998/plan.md，取自最新一条 Accepted Plan（Rev 1）评论）
- plan-source 自检：PLAN_SOURCE FRESH

*Model: DeepSeek V4.1 Flash 1017*
