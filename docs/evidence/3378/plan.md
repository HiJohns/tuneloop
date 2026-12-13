## Accepted Plan (Rev 1)

Issue: #3378 — [Follow-up] `DELETE /api/instruments/batch` 新增的 `failed[].reason =`
Checks-Index: v1
Tags: bug, code:js, scope:pc, followup:acceptance

> **Architect 裁定摘要（只读核对 `origin/develop` @ `63ea04f94`，已含 #3241）**
>
> 1. **缺陷成立，但「加一行 map」是错误解法**：`access denied` 不是本端点私有机器码。`git grep -n "access denied" origin/develop -- backend/` 命中 6 个 handler（`admin.go:104/110/193`、`billing.go:60`、`personnel.go:83/89/102`、`technician_profile.go:114/158/250/468`、`instrument_media.go:860`、`instrument_loss.go:419/502`）。把它写进全局 `ERROR_MESSAGE_MAP`（L1，且 `errorMessages.js:172` 的 L1 判定**先于** code 家族映射）会让 `personnel` 的 `40303 + access denied` 从「暂无权限访问该页面」变成乐器文案，并直接推翻 #2504 的既有断言（`frontend-pc/tests/errorMessages.test.mjs:69-78` 断言 `layer === 'code_map'` 且文案为「暂无权限访问该页面」）。因此本计划裁定：**批量删除域内映射，全局 L1 一行都不加**。
> 2. **缺陷的第二半是「兜底把机器码当文案」**：`List.jsx:391` 的 fallback 参数就是 `f.reason` 本身（`resolveErrorMessage({ message: f.reason }, f.reason)`），所以任何未登记 reason 都会把英文机器串直出中文界面。修法要求该路径的 fallback 恒为中文——这是比单个 key 更根本的止血点。
> 3. **文案逐字锁定单条删除的 403 文案**：「无权操作该乐器：超出当前账号的数据范围」（`backend/handlers/instrument.go:1253-1254`）。`docs/spec/api/api.md:2733` 已把它写成批量删除 `failed[].reason` 的承诺，两条路径必须逐字一致；不做「权限范围」等另写文案（Issue 原文给了两个候选，本计划取与实装一致的那个）。
> 4. **共享解析器零改动**：不改 `resolveErrorCore` 层序、不改 `ERROR_MESSAGE_MAP`、不改 `resolveErrorMessage` 签名。新增逻辑落在 PC 域内纯函数模块，可脱离 React/antd 用 `node --test` 覆盖并被注入负例证伪。
> 5. **证据形态**：R1 = `node --test` 真实调用格式化函数（含两条注入负例）；R2 = 源码结构断言（**UI static exemption，Architect 裁定**，见 D2）；R3 = 既有解析器语义回归 + 双端 parity 脚本；R4 = ESLint（`no-undef`）+ PC 生产构建。`frontend-pc` 无 React 渲染测试档（`frontend-pc/package.json` 无 jsdom / @testing-library / vitest），真实弹窗观感由本单自身的验收阶段（`status:waitForConfirm` → `/confirm` 前的人工核对）承担，不另立单。
> 6. **邻居同类不并入本单**：批量状态（`List.jsx` → `utils/batchPricing.js:186-195`）、批量设价（`Detail.jsx:533`、`utils/batchPricing.js:145-152`）、库存页批量删除（`InstrumentStock.jsx:323-335` 忽略 `failed[]`）同属「`failed[].reason` 机器串直出/被吞」类，跨 4 调用点 + 1 张共享登记表（>3 文件），已另立 **#3380**（前置本单）。本单按 follow-up 原口径只修删除路径。

### 0. 现状判定（逐条）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `backend/handlers/instrument.go:1218-1234` | `deleteInstrumentWithChecks` 对 `writeScopeForbidden` 返回 `access denied`（`:1222`），单条与批量共用 | 事实（#3241 已合入）：本单**不改后端** |
| 2 | `backend/handlers/instrument.go:1252-1256` | 单条删除把 `access denied` 映射为 `403 / 40300` + 中文「无权操作该乐器：超出当前账号的数据范围」 | 文案权威来源（本单逐字对齐） |
| 3 | `backend/handlers/instrument.go:1292-1296` | 批量删除把同一 reason 原样塞进 `failed[]`，`code` 恒为 20000 | 事实：前端拿不到单行 code，无法靠 `code_map` 兜底 |
| 4 | `frontend-pc/src/services/errorMessages.js:56-108` | 全局 L1 含四个 delete reason（`instrument not found`:61、`instrument in use`:106、`instrument has linked orders`:107、`delete instrument failed`:108），**无** `access denied` | 事实：本单**不新增**全局键（D1） |
| 5 | `frontend-pc/src/services/errorMessages.js:172/187-191` | 解析层序：L1 命中 → 5xx 形态判定 → CJK 透传 → code 家族 → fallback；fallback 由调用方传入 | 事实：`access denied` 无 code、无 CJK → 走到 fallback |
| 6 | `frontend-pc/src/pages/admin/instrument/List.jsx:391` | `failedItems.map(f => resolveErrorMessage({ message: f.reason }, f.reason)).join('；')` —— fallback = reason 本身 | **本单主缺陷**：未登记 reason 直出英文 |
| 7 | `frontend-pc/src/pages/admin/instrument/List.jsx:392-395` | 失败分支 `Modal.warning({ title: '成功删除 X 个，Y 个失败', content: reasons })` | 保持：标题/结构/成功分支文案不变 |
| 8 | `frontend-pc/tests/errorMessages.test.mjs:69-78` | 断言 `{code:40303,message:'access denied'}` → `layer=code_map` / 「暂无权限访问该页面」/ 不含 ASCII | **保持**（本单把它当护栏，红灯即回退设计） |
| 9 | `docs/spec/api/api.md:2709/2725/2733` | §5.7.5 已写明 `reason` 为 machine-readable English、`access denied` 对应「无权操作该乐器：超出当前账号的数据范围」 | 保持：文档已承诺，本单只补齐实现（零文档改动） |
| 10 | `frontend-pc/src/pages/InstrumentStock.jsx:323-335`、`frontend-pc/src/pages/admin/instrument/Detail.jsx:533`、`frontend-pc/src/utils/batchPricing.js:145-152/186-195` | 同契约的另外 4 个渲染点：前两者直出 reason/`unknown`，库存页直接忽略 `failed[]` | **不在本单**（已另立 #3380） |

**结论**：本单 = 1 个纯函数模块（域内映射 + 中文兜底）+ 1 行接线 + 1 个用例文件（含 2 条注入负例）+ 1 个证据 runner。零后端、零共享解析器改动、零文档改动、零新依赖。

### 1. Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 缺陷面 | `frontend-pc/src/pages/admin/instrument/List.jsx:391` | 唯一 `resolveErrorMessage(..., f.reason)` 调用点（`git grep -n "resolveErrorMessage({ message: f.reason }" origin/develop -- frontend-pc/src` = 1 命中） |
| 机器码生产者 | `backend/handlers/instrument.go:1222`、`:1296` | 批量 `failed[].reason` 与单条 message 同源 |
| 文案权威 | `backend/handlers/instrument.go:1253-1254`、`docs/spec/api/api.md:2733` | 两处逐字一致：「无权操作该乐器：超出当前账号的数据范围」 |
| 既有映射 | `frontend-pc/src/services/errorMessages.js:56-108` | 四个 delete reason 已有中文；0 处 `access denied` 键 |
| 解析层序 | `frontend-pc/src/services/errorMessages.js:164-197` | L1 → 5xx → CJK → code → fallback |
| 护栏断言 | `frontend-pc/tests/errorMessages.test.mjs:69-78`；`scripts/check-error-message-parity-2480.mjs` | `40303 + access denied` 必须仍是 `code_map` 中文；parity 输出 `PARITY=1 CASES=12 DIFFS=0 LAYER_DIFFS=0` |
| 同类实现 | `frontend-pc/src/utils/instrumentStockFilters.js`、`frontend-pc/tests/*Wiring-*.test.mjs`（`faceReviewWiring-3298` / `createOutcomeWiring-3319`） | 纯逻辑进 `utils/` + `node --test`；页面接线用「读源码 + 注入负例」的既有形态 |
| 端点 | `backend/main.go:420` | `DELETE /api/instruments/batch` 已注册（`bash scripts/api-endpoint-check.sh --check` 预期 `UNKNOWN=0`）；本单不改路由 |
| 证据契约工具 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh` | 本单零修改，只复用 |

**fixture → 期望值推演（accept 前自检）**

| fixture（`failed[]`） | 推演 | 期望文案 |
|---|---|---|
| `[{id:'a',reason:'access denied'}]` | 域内映射命中 | 无权操作该乐器：超出当前账号的数据范围 |
| `[{id:'a',reason:'instrument not found'}]` | 域内映射未命中 → L1 `:61` | 未找到乐器 |
| `[{id:'a',reason:'instrument in use'}]` | L1 `:106` | 乐器正在使用中，无法删除 |
| `[{id:'a',reason:'instrument has linked orders'}]` | L1 `:107` | 乐器存在关联订单（历史交易），无法删除 |
| `[{id:'a',reason:'delete instrument failed'}]` | L1 `:108` | 删除乐器失败，请重试 |
| `[{id:'a',reason:'brand_new_code'}]` | L1/代码族均未命中 → **中文兜底** | 删除失败，请重试（且不含 `brand_new_code`） |
| `[{id:'a',reason:'无权删除该乐器'}]` | CJK 透传（L2） | 无权删除该乐器 |
| `[{id:'a'}]`（reason 缺失） | 中文兜底 | 删除失败，请重试 |
| `[]` | 空串 | `''`（调用方仍走成功分支，不入本函数） |
| 修前路径复现 `resolveErrorMessage({message:'access denied'}, 'access denied')` | 无 code、无 CJK → fallback | **`access denied`（缺陷的确定性证据）** |

**工具预检**

- 本轮只读：`gh issue view/list`、`git grep/show/ls-tree`、`grep`、`sed`、`awk`、`bash scripts/api-endpoint-check.sh --check`、`bash ~/.config/opencode/scripts/plan-lint.sh`。未运行 `node --test` / `npm build` / `go test` / 全量 pre-ready / worktree（light 边界）。
- `/work` 侧：`node --test`（Node 22）、`npx eslint`、`npm run build` 经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只包单条命令）；`frontend-pc` 依赖需已安装，否则按环境问题处理，不得记为证据失败。
- **盲区（显式登记）**：PC 无 DOM 测试档 → 无法断言 Modal 的真实渲染；R2 只证明「弹窗内容来自唯一格式化函数、旧直出路径已消失」，渲染观感由验收阶段人工核对（D2）。

### 2. 变更设计（实现前锁定）

**B1 新增 `frontend-pc/src/utils/instrumentDeleteReasons.js`（纯函数，唯一文案登记点）**

```js
// #3378：DELETE /api/instruments/batch 的 failed[].reason → 用户可见中文。
// `access denied` 是跨端点共享机器串（admin/billing/personnel/technician_profile/
// instrument_media/instrument_loss 都产出），不能进全局 ERROR_MESSAGE_MAP：
// L1 先于 code 家族命中，会把 personnel 40303 的「暂无权限访问该页面」覆盖成乐器文案（#2504）。
export const BATCH_DELETE_REASON_LABELS = {
  'access denied': '无权操作该乐器：超出当前账号的数据范围',
}

export const BATCH_DELETE_REASON_FALLBACK = '删除失败，请重试'

export function formatBatchDeleteReasons(failedItems, labels = BATCH_DELETE_REASON_LABELS) {
  return (Array.isArray(failedItems) ? failedItems : [])
    .map((item) => {
      const reason = item && item.reason
      if (typeof reason === 'string' && labels[reason]) return labels[reason]
      return resolveErrorMessage({ message: reason }, BATCH_DELETE_REASON_FALLBACK)
    })
    .join('；')
}
```

- `labels` 形参只用于负例注入（删掉登记项即判红），默认值即产品口径；不得出现第二份文案常量。
- 其余 4 个 reason 一律走全局 L1（不复制文案，避免两处漂移）。
- 中文兜底替代「把 reason 当兜底」：未登记机器码不再外溢（`#2504` 口径），未来新增 reason 的默认表现是中文而不是英文。

**B2 接线 `frontend-pc/src/pages/admin/instrument/List.jsx:391`**

- 新增 import：`import { formatBatchDeleteReasons } from '../../../utils/instrumentDeleteReasons'`；
- 第 391 行改为 `const reasons = formatBatchDeleteReasons(failedItems)`；
- `:386-390`（成功分支）、`:392-395`（`Modal.warning` 标题/结构）、`:397-401`（清选择/刷新/错误分支）**逐字不变**；
- `resolveErrorMessage` 在该文件不再被使用 → 同步删除 `:8` 的 import（ESLint `no-unused-vars` 与「无死 import」要求）。

**B3 新增 `frontend-pc/tests/instrumentDeleteReasons-3378.test.mjs`（`node --test`，两组）**

- 语义组（`BATCH_DELETE_REASON_*` token）：§1 推演表逐行断言（含文案逐字相等、`includes('access denied') === false`、四个既有 reason 计数 = 4、CJK 透传、缺失 reason、空数组、`；` 连接）；
- 接线组（`WIRING_*` token）：读 `List.jsx` 源码断言 ① `formatBatchDeleteReasons` 已 import；② 调用点恰好 1 处且位于 `failedItems.length > 0` 分支；③ 旧表达式 `resolveErrorMessage({ message: f.reason }, f.reason)` 命中 0；④ `Modal.warning` 的 `content` 仍取自该变量；并注入负例（把旧表达式写回源码副本 → ③ 判红、①判红）；
- 负例组：`formatBatchDeleteReasons([{reason:'access denied'}], {})` → 中文兜底（不是乐器文案、不是 ASCII）；旧路径复现 → `access denied`；`ERROR_MESSAGE_MAP` 无 `access denied` 键。

**B4 新增 `scripts/verify-3378.sh`（证据 runner）**

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3378`；token 由合同反推、用 `verify_lib_emit` 输出；末行 `verify_lib_finish 3378` 对账；
- `r1`…`r4` 四个模式，各自只写自己的 artifact；重命令经 `heavy-run.sh`；
- 禁止出现全量套件痕迹（P20），本单零 Go 变更。

### 3. 语义变更 / 被翻转的既有断言

**无被翻转的既有断言。** 本单只新增「批量删除域内文案」，不改解析器层序、全局 map、code 家族与 5xx 判定：

- `frontend-pc/tests/errorMessages.test.mjs`（含 `40303 + access denied` 行）**逐字不改**，由 R3 回归证明；
- `frontend-pc/tests/errorMessages-5xx-2497.test.mjs`、`errorText-2598.test.mjs`、`apiError.test.mjs` 逐字不改，由 R3 回归；
- `scripts/check-error-message-parity-2480.mjs` 零改动，由 R3 运行（`DIFFS=0`）。

**被明确否决的替代方案（防回归）**：在 `ERROR_MESSAGE_MAP` 增加 `'access denied'` → 立即推翻 `40303` 护栏（`errorMessages.test.mjs:69-78`），并把所有共用该机器串的页面文案篡改成乐器文案。R3 的 `GLOBAL_MAP_ACCESS_DENIED=0` 把该否决固定成机器可判定的不变量。

### 4. 邻居审计（同类未修，已另立）

| 渲染点 | 症状 | 去向 |
|---|---|---|
| `frontend-pc/src/pages/InstrumentStock.jsx:323-335` | 忽略 `failed[]`，部分失败报「已成功删除 N 个乐器」 | #3380 |
| `frontend-pc/src/pages/admin/instrument/Detail.jsx:533` | `item?.reason \|\| 'unknown'` 直出（批量设价） | #3380 |
| `frontend-pc/src/utils/batchPricing.js:145-152`（批量设价）/ `:186-195`（批量状态） | `reason×count` 直出 | #3380 |

共享登记表（唯一文案源）由 #3380 抽象；本单的 `BATCH_DELETE_REASON_LABELS` 在 #3380 落地时迁入共享模块，**本单不预建半成品注册表**。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 批量删除 reason → 中文（含中文兜底） | `frontend-pc/src/utils/instrumentDeleteReasons.js` | `node --test frontend-pc/tests/instrumentDeleteReasons-3378.test.mjs`（`bash scripts/verify-3378.sh r1`） | fixture = §1 推演表 9 种 `failed[]` | PC（Node 单测，无渲染） | `access denied` → 「无权操作该乐器：超出当前账号的数据范围」且 0 ASCII；四个既有 reason 仍由全局 L1 出中文；未知 ASCII → 「删除失败，请重试」；CJK 原样透传；`；` 连接顺序保持 | `bash scripts/verify-3378.sh r1` → `docs/evidence/3378/R1-reason-labels.txt` |
| R2 页面接线：失败弹窗内容唯一来源 | `frontend-pc/src/pages/admin/instrument/List.jsx` | `/admin/instruments` 批量删除 → `result.failed` 非空分支（`Modal.warning` 的 `content`） | 修后源码 + 两条注入负例（写回旧直出表达式 / 删除调用点） | PC（源码结构断言，UI static exemption D2） | `formatBatchDeleteReasons` 已 import 且调用点恰好 1 处；旧 `resolveErrorMessage({ message: f.reason }, f.reason)` 命中 0；`Modal.warning` 标题与成功分支文案逐字不变；注入负例判红 | `bash scripts/verify-3378.sh r2` → `docs/evidence/3378/R2-wiring.txt` |
| R3 既有错误解析语义不回归（#2504 护栏） | 既有 PC 解析器用例 + 双端 parity 脚本（本轮零改动） | `node --test` 既有 PC 解析器用例 + parity 脚本（`bash scripts/verify-3378.sh r3`） | `{code:40303,message:'access denied'}`、5xx 形态、未知码、双端 12 条 fixture | PC + 双端平价 | 40303 仍走 `code_map` 且文案为权限类中文（不得含「乐器」）；全局 map 的 `access denied` 键计数 = 0；parity `DIFFS=0` | `bash scripts/verify-3378.sh r3` → `docs/evidence/3378/R3-regression.txt` |
| R4 改动文件 lint 与 PC 生产构建 | `frontend-pc/src/utils/instrumentDeleteReasons.js`、`frontend-pc/src/pages/admin/instrument/List.jsx`、`frontend-pc/tests/instrumentDeleteReasons-3378.test.mjs` | `npx eslint` + `npm run build`（`frontend-pc`，`bash scripts/verify-3378.sh r4`） | 修后干净树（Node 22，依赖已装） | PC 构建 | `no-undef`/error 计数 = 0；`vite build` exit 0 且产出 `frontend-pc/dist/index.html` | `bash scripts/verify-3378.sh r4` → `docs/evidence/3378/R4-lint-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | harness | 真实调用域内格式化函数（不 mock 被测逻辑），含两条注入负例 |
| R2 | static | 源码结构断言 + 注入负例；UI static exemption（Architect 裁定，D2）——PC 无 React 渲染档，渲染观感归验收阶段人工核对 |
| R3 | harness | 既有解析器用例 + 双端 parity 脚本的退出码/计数 |
| R4 | harness | ESLint 计数 + `vite build` 退出码与产物 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | §1 推演表 9 组 `failed[]`（含 `access denied` / 四个既有 reason / 未知 ASCII / CJK / reason 缺失 / `[]`） | `formatBatchDeleteReasons`（被 `List.jsx` 失败分支调用） | `docs/evidence/3378/R1-reason-labels.txt` |
| R2 | 修后 `List.jsx` 源码 + 注入副本（旧直出表达式 / 删除调用点） | 批量删除部分失败分支 `Modal.warning` | `docs/evidence/3378/R2-wiring.txt` |
| R3 | 既有 fixture（`40303/40900/40901/49999` + 5xx 形态 + 双端 12 条） | `resolveErrorMessage` / parity 脚本 | `docs/evidence/3378/R3-regression.txt` |
| R4 | 修后工作树 | `npx eslint` + `npm run build` | `docs/evidence/3378/R4-lint-build.txt` |

### Assertions

- text: `access denied` 的输出**逐字等于**「无权操作该乐器：超出当前账号的数据范围」（与 `backend/handlers/instrument.go:1253-1254` 及 `docs/spec/api/api.md:2733` 一致）。
- ID set: 域内登记表键集 = `{access denied}`（恰好 1）；全局 `ERROR_MESSAGE_MAP` 的 `access denied` 键 = 0。
- derived values: 四个既有 reason 的文案分别等于全局 L1 的 `:61/:106/:107/:108` 值；`；` 连接符计数 = 行数 − 1。
- language: 所有输出均为中文；任何分支都不含 ASCII `access denied` / `brand_new_code`。
- provenance: 四份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative: 注入 `labels={}` → 输出为中文兜底而非乐器文案；注入旧表达式 → R2 判红；全局 map 出现 `access denied` → R3 的 `GLOBAL_MAP_ACCESS_DENIED` 非 0。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3378/R1-reason-labels.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3378/R2-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3378/R3-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3378/R4-lint-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3378.sh r1` | `docs/evidence/3378/R1-reason-labels.txt` | exit 0；首行 provenance；`BDR_TEST_EXIT=0`、`BDR_ACCESS_DENIED_TEXT=1`、`BDR_ACCESS_DENIED_ASCII=0`、`BDR_LEGACY_REASONS_CN=4`、`BDR_UNKNOWN_ASCII_CN=1`、`BDR_CJK_PASSTHROUGH=1`、`BDR_MISSING_REASON=1`、`BDR_JOIN_COUNT=1`、`BDR_NEG_RED_OLD_PATH=1`、`BDR_NEG_LABELS_INJECT=1`、`BDR_NEG_GLOBAL_KEY=1`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 把 fallback 改回 `f.reason` → `BDR_UNKNOWN_ASCII_CN` 变 0 且 `BDR_NEG_RED_OLD_PATH` 变 0；把 key 塞进全局 map → `BDR_NEG_GLOBAL_KEY` 变 0（同时 R3 的 40303 护栏判红）；去掉登记项 → `BDR_ACCESS_DENIED_TEXT` 变 0；`node --test` 失败 → `BDR_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3378.sh r2` | `docs/evidence/3378/R2-wiring.txt` | exit 0；首行 provenance；`WIRING_TEST_EXIT=0`、`WIRING_IMPORT=1`、`WIRING_CALL_SITES=1`、`WIRING_LEGACY_PATTERN=0`、`WIRING_MODAL_CONTENT=1`、`WIRING_NEG_PLANT_RED=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 写回旧表达式 → `WIRING_LEGACY_PATTERN` 变 1 且 `WIRING_NEG_PLANT_RED` 变 0；漏 import → `WIRING_IMPORT` 变 0（同时 R4 `ESLINT_ERRORS` 非 0）；出现第二处调用点 → `WIRING_CALL_SITES` 不等于 1；弹窗 `content` 不再取自格式化结果 → `WIRING_MODAL_CONTENT` 变 0 | dev |
| R3 | `bash scripts/verify-3378.sh r3` | `docs/evidence/3378/R3-regression.txt` | exit 0；首行 provenance；`REG_TEST_EXIT=0`、`P40303_CN=1`、`P40303_LAYER_CODE_MAP=1`、`GLOBAL_MAP_ACCESS_DENIED=0`、`PARITY_EXIT=0`、`PARITY_DIFFS=0`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 全局 map 增加 `access denied` → `GLOBAL_MAP_ACCESS_DENIED` 变 1、`P40303_LAYER_CODE_MAP` 变 0（#2504 护栏红）；改 PC 侧码表文案 → `PARITY_DIFFS` 非 0；既有解析器用例失败 → `REG_TEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3378.sh r4` | `docs/evidence/3378/R4-lint-build.txt` | exit 0；首行 provenance；`ESLINT_FILES=3`、`ESLINT_ERRORS=0`、`BUILD_EXIT=0`、`BUILD_INDEX=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 漏 import 或未用变量 → `ESLINT_ERRORS` 非 0；构建失败 → `BUILD_EXIT` 非 0；只 lint 1 个文件 → `ESLINT_FILES` 变 1；未产出 `dist/index.html` → `BUILD_INDEX` 变 0 | dev |

## Bug Reflection Matrix

| symptom（用户可见） | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 批量删除弹窗出现 `access denied` | 选中超出可见范围的乐器并删除（#3241 新增 fail-closed） | `failed[].reason` 无域内文案 | 前端无「reason 全集 → 中文」用例；#3241 只核对了单条路径 | 批量状态/批量设价/库存页删除（#3380） | PC 域内映射（B1） | 修前 `access denied`；修后中文（R1 `BDR_NEG_RED_OLD_PATH`） | R1 全 fixture 表 |
| 未登记的新 reason 仍会直出英文 | 后端新增任一机器码 | 调用点把 `reason` 当 fallback | 无「未知 ASCII 不外溢」断言 | 同上 | fallback 中文化（B1/B2） | 修前 `brand_new_code` 直出；修后中文兜底 | R1 `BDR_UNKNOWN_ASCII_CN` |
| personnel 页面文案被乐器文案污染（**反例防线**） | 有人把 key 加进全局 L1 | 共享机器串跨端点复用 | 无人核对 L1 先于 code 家族 | `admin.go`/`billing.go`/`personnel.go`/`technician_profile.go` | 不进全局 map（D1） | 加键后 40303 护栏立即红（R3） | R3 `GLOBAL_MAP_ACCESS_DENIED` |
| 文案与单条删除不一致（两个中文说法） | 单条 403 与批量 reason 各自写文案 | 无单一文案权威 | 无逐字比对 | `api.md:2733` vs `instrument.go:1253` | 逐字对齐（D3） | 另写「权限范围」→ `BDR_ACCESS_DENIED_TEXT` 变 0 | R1 逐字断言 |
| 弹窗内容绕过格式化函数 | 后续改动重写 reason 渲染 | 断言只看「有弹窗」不看来源 | 无接线断言 | #3380 各调用点 | 接线唯一化（B2） | 注入旧表达式 → R2 红 | R2 `WIRING_LEGACY_PATTERN` |
| 解析器被顺手改动引发大面积文案漂移 | 「顺手优化」L1/L3 层序 | 共享解析器属多 Issue 契约 | 无回归入口 | 所有错误提示 | 零改动（D4） | 改层序 → R3 既有用例红 | R3 全量既有文件 |
| 双端文案漂移 | 只改 PC 一端 | 两包各自维护 map | parity 脚本未被本单引用 | mobile `errorMessages.js` | 零改动（本单不进全局 map） | PC 单方面改文案 → `PARITY_DIFFS` 非 0 | R3 parity |
| 证据只写「构建通过」 | 无 runner/合同 | 无矩阵行级证据 | — | — | 证据形态（B4） | 无 artifact → P12/P14 红 | 本计划合同 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 域内映射，**不**在全局 `ERROR_MESSAGE_MAP` 增加 `access denied` | Architect（本单） | 该机器串有 6 个 handler 生产者；L1 先于 code 家族（`errorMessages.js:172` vs `:188`），加键会推翻 #2504 的 `40303` 文案 | 若 Owner 要求全局键 → 必须同时改 `40303` 契约与 #2504 断言，回 Architect |
| **D2** 证据形态：R1/R3/R4 = harness，R2 = `static`（**UI static exemption，Architect 裁定**）+ 注入负例；真实弹窗观感归本单验收阶段人工核对 | Architect（本单） | `frontend-pc/package.json` 无 jsdom/@testing-library/vitest；既有先例 `faceReviewWiring-3298` 用同形态 | 若审计要求 DOM 渲染 → 需先为 PC 建组件测试档（另立 Issue），不得把 static 写成 render 证据 |
| **D3** 文案逐字取单条删除 403：「无权操作该乐器：超出当前账号的数据范围」 | Architect（本单） | `instrument.go:1253-1254` 与 `docs/spec/api/api.md:2733` 已一致；Issue 原文给了两候选，取实装一致者 | 若产品要求「权限范围」措辞 → 后端 403 文案与 api.md 同批改，回 Architect |
| **D4** 共享解析器零改动（层序 / 全局 map / `resolveErrorMessage` 签名） | Architect（本单） | #2480/#2497/#2504/#2560/#3270 的契约都在该文件上；本单只需域内映射 + 中文 fallback | 若要求扩展 `resolveErrorMessage` 选项 → 另立 Issue（跨 12 处调用点） |
| **D5** 未知 reason 一律中文兜底「删除失败，请重试」，不复用原始 reason | Architect（本单） | #2504「ASCII 机器串不外溢」；reason 按 api.md 定义就是机器码 | 若要求透出原始串排障 → 由日志/控制台承担，不进 UI |
| **D6** 邻居 4 处同类不并入本单，已另立 #3380（前置本单） | Architect（本单） | 跨 4 调用点 + 共享登记表 >3 文件；#3378 是 #3241 的验收 follow-up，范围只含删除路径 | 若审计要求同批修完 → 走 `/split`，回 Architect 重定范围 |
| **D7** 零后端、零文档、零迁移改动 | Architect（本单） | api.md §5.7.5 已承诺该映射；后端 reason 与文案已存在 | 若发现文档与实装不符 → 另立文档 Issue，不在本单改合同 |
| **D8** 证据 runner 走 `scripts/verify-lib.sh`，token 唯一源为本计划合同 | Architect（本单） | #3046：手抄 token 会漂移；`contract-tokens.sh --verify` 为硬门 | 若要求无 runner → 手写 token，审计风险自负 |

## Out of Scope

- **`InstrumentStock.jsx` / `Detail.jsx` / `batchPricing.js` 的同类直出点**：另立 **#3380**（共享登记表由其抽象；本单不预建半成品注册表）。
- **全局 `ERROR_MESSAGE_MAP` 新增 `access denied`（或任何共享机器串）**：D1 明确否决（会推翻 #2504 的 `40303` 文案与断言）。
- **共享解析器（`resolveErrorCore` / `resolveErrorMessage` 签名 / L1-L5 层序）改动**：D4。
- **移动端（`frontend-mobile`）**：无 `instruments/batch` 调用方（`git grep -n "instruments/batch" origin/develop -- frontend-mobile` 零命中），本单不涉及。
- **真实弹窗像素观感 / 真机截图**：由本单验收阶段（`status:waitForConfirm` 的人工核对项）承担，不另立单（D2）。
- **后端 reason 集合调整（例如给每行补 `code` 字段）**：属 API 契约变更，另立 Issue（本单以现契约 `{id, reason}` 为准）。
- **验收工具/规则零改动**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/tests/**`。

## Dependencies

- 无

### Files（变更文件清单）

实现：

- `frontend-pc/src/utils/instrumentDeleteReasons.js`（新增）
- `frontend-pc/src/pages/admin/instrument/List.jsx`
- `frontend-pc/tests/instrumentDeleteReasons-3378.test.mjs`（新增）
- `scripts/verify-3378.sh`（新增）

证据：

- `docs/evidence/3378/plan.md`
- `docs/evidence/3378/R1-reason-labels.txt`
- `docs/evidence/3378/R2-wiring.txt`
- `docs/evidence/3378/R3-regression.txt`
- `docs/evidence/3378/R4-lint-build.txt`
- `docs/evidence/3378/evidence.json`
- `docs/evidence/3378/work-summary.md`
- `docs/evidence/3378/changed-files.txt`
- `docs/evidence/3378/pre-ready-3378.json`

### Workload

- Size: S
- Basis: 2 个产品文件（1 新增纯函数 + 1 行接线）、1 个测试文件、1 个证据 runner、4 条矩阵/合同行；零后端/文档/迁移/新依赖
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*

