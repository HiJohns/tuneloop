# Work Summary — #3378

批量删除 `failed[].reason` 机器串直出（Follow-up of #3241）

## 变更

| 文件 | 内容 |
|------|------|
| `frontend-pc/src/utils/instrumentDeleteReasons.js`（新增） | 批量删除域内文案登记表（`access denied` → 「无权操作该乐器：超出当前账号的数据范围」，逐字对齐单条删除 403）+ 中文兜底「删除失败，请重试」+ `formatBatchDeleteReasons` 纯函数 |
| `frontend-pc/src/pages/admin/instrument/List.jsx` | 失败分支改用 `formatBatchDeleteReasons(failedItems)`；删除不再使用的 `resolveErrorMessage` 导入；成功分支文案、`Modal.warning` 标题/结构逐字不变 |
| `frontend-pc/tests/instrumentDeleteReasons-3378.test.mjs`（新增） | 11 例：语义组 + 接线组（含 2 条注入负例）+ 负例组（全局 map 越界护栏） |
| `scripts/verify-3378.sh`（新增） | r1–r4 证据 runner（`verify-lib.sh` 对账，token 由计划合同反推） |

零后端、零共享解析器、零全局 `ERROR_MESSAGE_MAP`、零文档、零依赖改动。

## checks_applied

`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`（baseline）、`frontend-diag.md`、`diag-feasibility.md`
（selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,scope:pc,followup:acceptance" ... --list`）

- `WARN:CHECK_UNKNOWN_TAG scope:pc`、`WARN:CHECK_UNKNOWN_TAG followup:acceptance` — selector 未登记这两个 tag，按标签/计划 Tags 直读，无替代模块可读。
- `WARN:CHECK_CAP dropped=...` — cap 之外的可选模块未读取（含 `contract-check.md`、`external-api-check.md`、`frontend-ui-interaction-check.md` 等），按内联最小步骤执行；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（本单不改控件与交互，只改弹窗文案来源，且 R2 以源码结构 + 注入负例覆盖）。
- `frontend-diag.md` / `diag-feasibility.md` 的触发条件（Console 报错诊断、插入 `console.*` 诊断）本单不涉及 → 无诊断代码引入。

## 同类路径对称扫描

`git grep -n "reason }, f.reason\|item?.reason\|\.reason || 'unknown'" -- frontend-pc/src`：

| 命中 | 状态 |
|------|------|
| `frontend-pc/src/pages/admin/instrument/List.jsx:391` | 本单已修（唯一 `resolveErrorMessage(..., f.reason)` 调用点，命中归 0） |
| `frontend-pc/src/pages/admin/instrument/Detail.jsx:533` | 不在本单（批量设价，`#3380`） |
| `frontend-pc/src/utils/batchPricing.js:145` / `:186` | 不在本单（批量设价 / 批量状态，`#3380`） |
| `frontend-pc/src/pages/InstrumentStock.jsx:323-335` | 不在本单（忽略 `failed[]`，`#3380`） |

移动端无 `instruments/batch` 调用方（`git grep -n "instruments/batch" -- frontend-mobile` 零命中）。

## 红绿实证

| 注入 | 结果 |
|------|------|
| 把 `formatBatchDeleteReasons` 的 fallback 改回 `reason` | node --test 4/11 FAIL（用例 2/3/6/8）；`BDR_UNKNOWN_ASCII_CN`/`BDR_LEGACY_REASONS_CN`/`BDR_JOIN_COUNT`/`BDR_NEG_LABELS_INJECT` 不再输出（合同 MISS） |
| 把 `List.jsx` 退回修前写法（`resolveErrorMessage({ message: f.reason }, f.reason)`） | 用例 7 FAIL；`WIRING_IMPORT`/`WIRING_NEG_PLANT_RED` 不再输出 |
| 恢复后 | 11/11 PASS，R1–R4 四份产物 `RESULT: PASS` |

## 结论

- 批量删除部分失败时，`access denied` 及任何未登记 reason 都不再以英文机器串出现在中文弹窗；已知四个 reason 仍由全局 L1 出中文（无文案复制）。
- 不做全局 L1 映射是刻意的：`access denied` 由 6 个 handler 产出，加键会推翻 #2504 的 40303 文案；R3 以既有断言 + 双端 parity（CASES=17 DIFFS=0）守住该不变量。
- 风险：PC 无 React 渲染测试档（D2），R2 为源码结构 + 注入负例；真实弹窗观感由本单验收阶段人工核对。
- 未决：`InstrumentStock.jsx` / `Detail.jsx` / `batchPricing.js` 同类直出点由前置单 #3380 承担。
