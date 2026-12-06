## Accepted Plan (Rev 1)

Issue: #3081 — [Task] Unify checkout notice text styles to 13px brand red
Checks-Index: v1

> **Architect 裁定摘要（只读核对 `origin/develop` @ `2c54a6953`）**
>
> 1. **Issue 的目标成立，但正文的「行号 / 行数 / 文件名」三处事实必须修正后写入计划**（详见 §0）：
>    ① H5 协议提示的样式行是 `:824`（`:825` 是文案行），确认支付处是 `:1305`（`:1306` 是文案行）；
>    ② `docs/spec/ui/ui.md` 的协议提示口径在 **`:1630`**、物流费样式口径在 **`:1636`**（正文写的 `:1612`/`:1618` 已过期，本计划一律用**内容锚定**，不引用行号）；
>    ③ 正文称「65 字物流费提示在 320 档也是 3 行」**不成立**：13px 在 320 宽下每行约 21 个汉字，68 字文案需 4 行（12px 时约 23 字/行 → 3 行）。因此「折行不变」不能作为验收断言，改为「不截断、底栏不遮挡」，并以 `pb-44`/`paddingBottom:176` 留白 176px 覆盖 +1 行（20px）的增量（§D7）。
> 2. **唯一实现口径 = 一套共享样式常量**：新增 `frontend-mobile/src/utils/noticeStyles.mjs`，H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 各自 import 后**内联使用**（`style={NOTICE_LEGAL}` / `style={NOTICE_WARNING}`），**不**抽共享 React 组件（Issue「非目标」已定）。文件扩展名取 `.mjs` 而非正文写的 `.js`：本仓既有同类样式常量 `frontend-mobile/src/utils/buttonStyles.mjs`（被 `components/AddressManager.jsx:6` 直接 import，并由 `scripts/page-smoke/address-buttons-2432.test.jsx:4` 直接引用）已确立「纯样式常量 + `node:test`/vitest 可直读」的 `.mjs` 约定；`.js` 在本包（无 `"type":"module"`）下是 CJS，供 ESM 测试直读会引入不必要的互操作风险。
> 3. **正文漏掉的一处真实缺陷（必须同批修）**：weapp 协议提示的 8px 下外边距挂在**外层 View**（`pages-weapp/Checkout.jsx` 单件 `:796` 的 `marginBottom: 8`、确认支付 `:1296` 同）而 H5 挂在 **Text 自身**（`mb-2`）。若按正文「外层 View 的 marginBottom 保留」再给 Text 套 `NOTICE_LEGAL`（内含 `marginBottom: 8`），weapp 会变成 **16px**，与 H5 的 8px 分叉——正是本单要消除的跨端漂移。修法：**外边距归 Text 自身**，weapp 外层 View 只保留 `paddingLeft/paddingRight`（§D2）。
> 4. **两端不一致的第三处**：weapp 批量物流费提示 `:1191` 多一个 `width: '100%'`。复用 `NOTICE_WARNING` 时必须显式保留（`{...NOTICE_WARNING, width: '100%'}`），不得因换样式丢宽度契约。
> 5. **证据形态**：R1 = jsdom 真实 `render(`（4 个协议提示站点 + 6 个物流费站点，覆盖单件「0 押金/已付押金」两分支与批量），逐站点读**渲染后的内联 `style`**（不读 class），并带「修前形态必红」自证伪；R2 = `npm run build:weapp` 后对产物做共享常量签名探针 + 原生标签 0 + 新增禁区类 0；R3 = `docs/spec/ui/ui.md` 口径静态断言；R4 = 既有 checkout 冒烟 5 个文件回归且未被改动；R5 = 变更文件 ESLint。
> 6. **无后端 / 无 API / 无 DB / 无 migration / 无 i18n 键变更**：只改样式与核心文档。

### 0. 现状判定（逐条，`origin/develop` @ `2c54a6953`）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/Checkout.jsx` 单件底栏协议提示（`className` 行 `:824`，文案行 `:825`） | `<Text className="block text-center text-xs text-zinc-400 leading-relaxed mb-2 px-1">` → 12px / `#a1a1aa` / 居中 / 下 8px / 左右 4px | **本单改**：`style={{ ...NOTICE_LEGAL, padding: '0 4px' }}` |
| 2 | 同文件确认支付底栏协议提示（`:1305`/`:1306`） | 同上但 `px-2`（左右 8px） | **本单改**：`style={{ ...NOTICE_LEGAL, padding: '0 8px' }}` |
| 3 | 同文件单件物流费提示 `:703`（0 押金 → 顺丰到付文案）与 `:706`（已付押金 → 押金扣除文案），互斥两分支 | `className="block text-red-500 font-medium mt-2 leading-relaxed"`；**无字号类** → 继承 16px；`#ef4444` | **本单改**：`style={NOTICE_WARNING}`（13px / 500 / `20px` / `#C21838` / 上 8px / 左对齐） |
| 4 | 同文件批量 `BatchCheckout` 物流费提示 `:1197` | 同 #3 | **本单改**：`style={NOTICE_WARNING}` |
| 5 | `frontend-mobile/src/pages-weapp/Checkout.jsx` 单件协议提示（外层 View `:796`，Text `:803`，文案 `:804`） | 外层 `{ marginBottom: 8, paddingLeft: 4, paddingRight: 4 }`；Text `{ display:'block', textAlign:'center', fontSize:12, color:'#a1a1aa', lineHeight:1.625 }` | **本单改**：外层去掉 `marginBottom`（仅留 padding）；Text 用 `NOTICE_LEGAL`（外边距归 Text，§D2） |
| 6 | 同文件确认支付协议提示（外层 View `:1296`，Text `:1297`，文案 `:1298`） | 同上，`paddingLeft/Right: 8` | **本单改**：外层去掉 `marginBottom`；Text 用 `NOTICE_LEGAL` |
| 7 | 同文件单件物流费提示 `:679` | `{ fontSize:13, color:'#ef4444', fontWeight:500, marginTop:8, lineHeight:'18px', display:'block' }` | **本单改**：`style={NOTICE_WARNING}`（`18px` → 共享 `20px`） |
| 8 | 同文件批量物流费提示 `:1191` | 同上 **另加** `width:'100%'` | **本单改**：`style={{ ...NOTICE_WARNING, width: '100%' }}`（§D2 第 4 条） |
| 9 | `frontend-mobile/src/utils/noticeStyles.mjs` | **不存在**（`ls frontend-mobile/src/utils/` 无此文件） | **新增**（共享 base + 两个语义变体） |
| 10 | `docs/spec/ui/ui.md` 协议提示口径 `:1630` | 「居中灰色纯文本（12px / `#a1a1aa` / `leading-relaxed` / 下外边距 8px）」 | **本单改**：13px / 500 / `20px` / `#C21838` / 下 8px |
| 11 | 同文档物流费样式口径 `:1636` | 「红色（`text-red-500` / `#ef4444`）13px 中等字重……（#2273 协议提示为 12px 常规字重，与物流费提醒的 13px 中等字重**区分**）」 | **本单改**：删除「12px 与 13px 区分」，改为「两处共用 `frontend-mobile/src/utils/noticeStyles.mjs`，仅对齐/外边距不同」 |
| 12 | `docs/cases/h5-weapp-differences.md` | C5（#2299 批量物流费提示）已标「已收敛」，**未登记本单的 16px↔13px 字号漂移** | **不新增条目**：本单方向是**消除**差异（两端同一套常量），不是登记可接受差异（Out of Scope） |
| 13 | `frontend-mobile/scripts/page-smoke/` | 无任何用例断言协议提示 / 物流费提示文案或样式（`grep -rn "下单之前\|物流费" frontend-mobile/scripts/page-smoke/` → 0 命中） | **无被翻转的既有断言** |
| 14 | `frontend-mobile/src/utils/buttonStyles.mjs` + `scripts/page-smoke/address-buttons-2432.test.jsx` | 既有「样式常量 `.mjs` + 直接 import 断言」先例 | **参照口径**（本单沿用同一形态） |

**结论**：本单 = 新增 1 个样式常量模块 + 两个页面共 9 处内联样式替换（H5 5 处源码位点 / weapp 4 处）+ 1 份核心文档 2 处口径 + 1 个渲染用例 + 1 个证据 runner；零后端、零接口、零文案、零新增控件。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 样式面：`frontend-mobile/src/pages/Checkout.jsx`（H5，5 个源码位点）与 `frontend-mobile/src/pages-weapp/Checkout.jsx`（weapp，4 个源码位点），逐点见 §0；
  2. 规格权威：`docs/spec/ui/ui.md` 下单页契约（协议提示 `:1630`、物流费样式 `:1636`）；
  3. 品牌色既有用法：weapp 批量确认支付金额 `pages-weapp/Checkout.jsx:1138` 的 `#C21838`；`docs/spec/ui/ui.md:55` 的「功能色点缀 `text-[#C21838]`」；
  4. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js` + `@tarojs/taro` → `scripts/page-smoke/taro-stub.js`，`include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{harness.jsx,mock-platform.js,fixtures.js}`；
  5. 夹具：`fixtures.instrument`（`id: 'inst-1'`, `deposit: 10000` → 押金扣除非零分支）与 `fixtures.zeroInstrument`（`id: 'inst-zero'`, `deposit: 0` → 顺丰到付分支），**无需新增夹具**。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c 'text-xs text-zinc-400 leading-relaxed mb-2 px-1' frontend-mobile/src/pages/Checkout.jsx` = 1 且 `... px-2'` = 1（修前：协议提示仍为灰色 12px 形态）；
  2. `grep -c 'text-red-500 font-medium mt-2 leading-relaxed' frontend-mobile/src/pages/Checkout.jsx` = 3（修前：H5 物流费 3 个源码位点）；
  3. `grep -c "fontSize: 13, color: '#ef4444'" frontend-mobile/src/pages-weapp/Checkout.jsx` = 2 且 `grep -c "lineHeight: 1.625" ...` = 2（修前：weapp 物流费 2 处 + 协议提示 2 处）；
  4. `test ! -f frontend-mobile/src/utils/noticeStyles.mjs` 且 `test ! -f frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx` 且 `test ! -f scripts/verify-3081.sh`（修前：均不存在）；
  5. `grep -rn "下单之前\|物流费\|text-zinc-400 leading-relaxed" frontend-mobile/scripts/page-smoke/` → 0 命中（无被翻转断言）；
  6. `grep -c 'noticeStyles' frontend-mobile/src/pages/Checkout.jsx frontend-mobile/src/pages-weapp/Checkout.jsx` = 0（修前：无接线）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 协议提示与物流费提示的**文案逐字不变**（41 字 / 65 字 / 68 字三串），任何改文案的实现判红；
  2. 两端协议提示**居中对齐**、物流费提示**左对齐**；把两者对齐方式统一掉 → 判红（语义不同，Issue 明确「不统一」）；
  3. 协议提示与物流费提示的字号/字重/行高/颜色**四项必须相等**（共享 base）；任一项不同 → 判红；
  4. weapp 协议提示的**垂直间距只出现一次**（Text 的 `marginBottom: 8`，外层 View 不再有 `marginBottom`）；出现 16px 叠加 → 判红；
  5. 不得引入含 `[` 的任意值 Tailwind 类（weapp 构建会删除该类规则 → 样式静默失效），不得把 `lineHeight` 写成数字（数字 = 倍数 → 20×13 = 260px 行盒）。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom 不做布局**：`getBoundingClientRect` 恒 0，无法证明折行行数。R1 断言的是**显式样式契约**（渲染后的内联 style 与对齐/间距），不是几何；折行结论按 §D7 的算术推演记录，不作为矩阵行。
  2. **`style.color` 序列化不确定**：`#C21838` 在 jsdom 中可能读回 `#c21838` 或 `rgb(194, 24, 56)`。R1 的颜色断言必须**归一化后**比较（接受上述两种序列化），token 只输出归一值 `C21838`，避免跨 jsdom 版本的假红。
  3. **weapp 产物模板化**：`dist-weapp/pages-weapp/checkout/index.wxml` 只有 `<import>`+`<template>`，静态标记不在 wxml；R2 的样式存活断言必须落在编译产物 **JS**（`dist-weapp` 全量），并用**签名窗口**（`#C21838` + `fontSize:13` + `lineHeight:"20px"` + `fontWeight:500` 在 ≤240 字符窗口内共现）而不是单关键字 grep（#2735 教训：单关键字同文件恒真）。
  4. **`npm run build:weapp` 需 Node 22** 且 Taro v4 有 filesystem cache：R2 必须先 `rm -rf dist-weapp` 再构建（`scripts/verify-3081.sh` 内做，沿用 `verify-3073.sh` 的 `node22_env` / `ensure_frontend_deps`）。
  5. **vitest reporter 会给 token 行加前缀/缩进**：runner 采集 token 用「任意行内出现 `NAME=VALUE`」匹配，不锚定行首。
  6. **真机像素观感无法在本单机器内产生**（见 Out of Scope，不写成已完成）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 协议提示字号/颜色 | H5 12px `#a1a1aa`；weapp 12px `#a1a1aa` | **翻转**：13px / 500 / `20px` / `#C21838` | Issue 目标 1 + 3 |
| F2 | 物流费提示字号/颜色 | H5 **16px**（无字号类）`#ef4444`；weapp 13px `#ef4444`、行高 `18px` | **翻转**：13px / 500 / `20px` / `#C21838`（两端一致） | Issue 目标 2 + 3 |
| F3 | 协议提示对齐 | 居中 | **保持**（居中） | Issue 样式口径表 |
| F4 | 物流费提示对齐 | 左对齐 | **保持**（左对齐） | Issue 样式口径表 |
| F5 | 协议提示外边距 | H5 Text 下 8px；weapp 外层 View 下 8px | **翻转为单一归属**：一律挂 Text 的 `marginBottom: 8`，外层 View 只留左右 padding | §0 第 5/6 条 + §D2 |
| F6 | 物流费提示外边距 | 两处均上 8px | **保持**（上 8px） | Issue 样式口径表 |
| F7 | 批量物流费提示宽度 | weapp 显式 `width: '100%'` | **保持**（`{...NOTICE_WARNING, width:'100%'}`） | §0 第 8 条 |
| F8 | 提示文案 / i18n 键 | 3 串固定中文 | **逐字保持**（不改文案、不加键） | Issue 非目标 |
| F9 | 担保人提示 `#ef4444`/`#16a34a`、归还页 `ReturnConfirm.jsx` 同类红字 | 未动 | **保持** | Issue 非目标 + Out of Scope |
| F10 | 底部留白 | H5 `pb-44`（176px）/ weapp `paddingBottom: 176` | **保持**（覆盖 13px 下最多 +1 行 = 20px 增量） | §D7 |

- **被翻转的既有断言：无。** `grep -rn "下单之前\|物流费\|text-zinc-400 leading-relaxed" frontend-mobile/scripts/page-smoke/` → 0 命中；既有 5 个 checkout 冒烟用例只断言文案/标签/地址流，不断言这两处样式，由 R4 证明未回归。

### 3. 变更点（逐文件，含验证方式）

**B1 新增 `frontend-mobile/src/utils/noticeStyles.mjs`**：

```js
// #3081：下单页辅助文案统一样式——协议提示（legal）与物流费警示（warning）共用
// 字号/字重/行高/颜色，仅对齐与外边距按语义保留差异。
// 约束：必须内联使用（weapp 会删除含 `[` 的任意值 Tailwind 类）；
//      lineHeight 必须是字符串像素值（数字在 React/Taro 中表示倍数）。
export const NOTICE_BASE = Object.freeze({ fontSize: 13, fontWeight: 500, lineHeight: '20px', color: '#C21838' })
export const NOTICE_LEGAL = Object.freeze({ ...NOTICE_BASE, display: 'block', textAlign: 'center', marginBottom: 8 })
export const NOTICE_WARNING = Object.freeze({ ...NOTICE_BASE, display: 'block', textAlign: 'left', marginTop: 8 })
```

验证：R1（站点样式逐项相等）+ R5（lint）。**禁止**在此模块引入平台判断、i18n 或组件。

**B2 `frontend-mobile/src/pages/Checkout.jsx`（H5，5 个源码位点）**：
- `:824` `<Text className="block text-center text-xs text-zinc-400 leading-relaxed mb-2 px-1">` → `<Text style={{ ...NOTICE_LEGAL, padding: '0 4px' }}>`；
- `:1305` 同形态（`px-2`）→ `<Text style={{ ...NOTICE_LEGAL, padding: '0 8px' }}>`；
- `:703` / `:706` / `:1197` `<Text className="block text-red-500 font-medium mt-2 leading-relaxed">` → `<Text style={NOTICE_WARNING}>`；
- import 增加 `import { NOTICE_LEGAL, NOTICE_WARNING } from '../utils/noticeStyles.mjs'`；文案与 `t(...)` 逐字不变。
验证：R1（4 个协议站点 + H5 3 个物流费站点渲染后内联样式）+ R2（产物）+ R5。

**B3 `frontend-mobile/src/pages-weapp/Checkout.jsx`（weapp，4 处 + 2 个外层 View）**：
- `:796` 外层 View `{ marginBottom: 8, paddingLeft: 4, paddingRight: 4 }` → `{ paddingLeft: 4, paddingRight: 4 }`；`:803` Text → `style={NOTICE_LEGAL}`；
- `:1296` 外层 View `{ marginBottom: 8, paddingLeft: 8, paddingRight: 8 }` → `{ paddingLeft: 8, paddingRight: 8 }`；`:1297` Text → `style={NOTICE_LEGAL}`；
- `:679` → `style={NOTICE_WARNING}`；`:1191` → `style={{ ...NOTICE_WARNING, width: '100%' }}`；
- import 同上（`'../utils/noticeStyles.mjs'`）；文案不变。
验证：R1（weapp 2 个协议站点 + 2 个物流费站点）+ R2。

**B4 `docs/spec/ui/ui.md` 两处口径**：
- `:1630` 协议提示：改为「居中提示文本（**13px / 字重 500 / 行高 20px / `#C21838`** / 下外边距 8px）」；
- `:1636` 物流费样式：删除「（#2273 协议提示为 12px 常规字重，与物流费提醒的 13px 中等字重区分）」，改为「协议提示与物流费提示共用 `frontend-mobile/src/utils/noticeStyles.mjs` 的同一 base（13px / 500 / `20px` / `#C21838`），仅对齐方式（居中 vs 左对齐）与外边距方向不同；两端（H5 `pages/Checkout.jsx` / weapp `pages-weapp/Checkout.jsx`）逐项一致」。
验证：R3。

**B5 新增 `frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx`**（jsdom 真实 `render(`；站点发现与 token 规则见 §4 G0 / §5）：
- 渲染矩阵：H5 单件（`?id=inst-1`）/ H5 单件（`?id=inst-zero`）/ H5 批量（`/checkout`，购物车非空）/ weapp 单件（`?id=inst-1`）/ weapp 单件（`?id=inst-zero`）/ weapp 批量；
- 每站点收集协议提示叶子（`textContent` 以 `下单之前请您仔细阅读` 开头）与物流费叶子（`textContent` 以 `尊敬的顾客您好，乐器往返物流费需您承担` 开头），读**渲染后内联 style**；
- 断言并在结束时 `process.stdout.write` 输出 token（见 §5 合同）；
- 负例自证伪：以修前形态（`fontSize:12` / `color:'#a1a1aa'` / `lineHeight:1.625`）构造元素，断言同一判定函数判红；
- 若某站点缺失（例如未渲染出提示），对应 token 输出 `0` / `MISSING`，不得静默跳过。
验证：R1。

**B6 新增 `scripts/verify-3081.sh`**（`r1`–`r5`，`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3081`，末行 `verify_lib_finish 3081` 输出 `RESULT:`）：
- `r1` vitest 单文件 + token 采集；`r2` `rm -rf dist-weapp` 后 Node 22 构建 + 产物签名窗口探针 + 原生标签 0 + 新增禁区类 0；`r3` `ui.md` 口径静态断言（含「12px 常规字重…区分」已消失）；`r4` 既有 5 个 checkout 冒烟文件（逐个）回归 + 断言这 5 个文件未被本单改动；`r5` 变更文件 ESLint；重命令经 `scripts/heavy-run.sh`。
验证：R1–R5 各自产物。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 提示样式契约（4 个协议站点 + 6 个物流费站点，jsdom 真实 `render(`，读渲染后内联 style） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/noticeStyles.mjs`、`frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx` | `bash scripts/verify-3081.sh r1` | 顾客 token；H5 单件 `?id=inst-1`（押金分支）/ `?id=inst-zero`（到付分支）/ 批量 `/checkout`（购物车非空）；weapp 同三态 | H5（jsdom，`@tarojs/components` → `taro-shim`）与 weapp 源实现（jsdom 直渲染 `pages-weapp/Checkout.jsx`） | `LEGAL_SITES=4`、`WARN_SITES=6`、`LEGAL_FONT_13=1`、`LEGAL_LINE_20=1`、`LEGAL_COLOR_BRAND=1`、`LEGAL_ALIGN_CENTER=1`、`WARN_FONT_13=1`、`WARN_LINE_20=1`、`WARN_COLOR_BRAND=1`、`WARN_ALIGN_LEFT=1`、`BASE_WEIGHT_500=1`、`SHARED_BASE_SAME=1`、`LEGAL_GAP_ONCE=1`、`OLD_GRAY_SITES=0`、`OLD_RED_SITES=0`、`NAIVE_SELFTEST_RED=1`、`VITEST_EXIT=0` | R1（`docs/evidence/3081/R1-render-notice.txt`） |
| R2 weapp 构建产物：共享常量签名存活、原生标签 0、新增禁区类 0 | `dist-weapp` 编译产物、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/noticeStyles.mjs` | `bash scripts/verify-3081.sh r2` | `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`；签名窗口探针 | weapp | `WEAPP_BUILD_EXIT=0`、`PRODUCT_NOTICE_BASE=1`、`PROBE_SELFTEST=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0` | R2（`docs/evidence/3081/R2-weapp-artifact.txt`） |
| R3 规格口径：协议提示与物流费提示共用同一 base，仅对齐/外边距不同；旧「12px 与 13px 区分」口径消失 | `docs/spec/ui/ui.md` | `bash scripts/verify-3081.sh r3` | 修后文档（内容锚定「下单页协议提示（#2273）」段与「**样式**」段） | 文档 | `DOCS_EXIT=0`、`UI_NOTICE_SPEC=1`、`UI_NOTICE_SHARED=1`、`UI_NOTICE_OLD_SPLIT_REMOVED=1` | R3（`docs/evidence/3081/R3-docs.txt`） |
| R4 既有 checkout 冒烟回归（5 个文件全绿且未被本单改动） | `frontend-mobile/scripts/page-smoke/` 下既有 5 个 checkout 用例（batch-total-2436 / address-save-2774 / duplicate-address-2979 / staff-order-gate-2964 / rent-days-input，均为既有文件，本单不修改） | `bash scripts/verify-3081.sh r4` | 修后 HEAD；同一 vitest 配置 | H5（jsdom 渲染） | `CHECKOUT_REGRESSION_FILES=5`、`CHECKOUT_REGRESSION_EXIT=0`、`CHECKOUT_REGRESSION_UNCHANGED=1` | R4（`docs/evidence/3081/R4-checkout-regression.txt`） |
| R5 变更文件 ESLint 无 `no-undef` | `frontend-mobile/src/utils/noticeStyles.mjs`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx` | `bash scripts/verify-3081.sh r5` | 修后 HEAD | H5 + weapp 共用源码 | `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0` | R5（`docs/evidence/3081/R5-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3081.sh r1 > docs/evidence/3081/R1-render-notice.txt` | `docs/evidence/3081/R1-render-notice.txt` | exit 0；首行 provenance；含 `LEGAL_SITES=4`、`WARN_SITES=6`、`LEGAL_FONT_13=1`、`LEGAL_LINE_20=1`、`LEGAL_COLOR_BRAND=1`、`LEGAL_ALIGN_CENTER=1`、`WARN_FONT_13=1`、`WARN_LINE_20=1`、`WARN_COLOR_BRAND=1`、`WARN_ALIGN_LEFT=1`、`BASE_WEIGHT_500=1`、`SHARED_BASE_SAME=1`、`LEGAL_GAP_ONCE=1`、`OLD_GRAY_SITES=0`、`OLD_RED_SITES=0`、`NAIVE_SELFTEST_RED=1`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 17 个 token 全为期望值 | 回退到修前形态（12px / `#a1a1aa` / `1.625`）→ `LEGAL_FONT_13`、`LEGAL_LINE_20`、`LEGAL_COLOR_BRAND` 失配且 `OLD_GRAY_SITES` 大于 0；物流费保留 `#ef4444` → `WARN_COLOR_BRAND` 失配且 `OLD_RED_SITES` 大于 0；把 weapp 外层 `marginBottom` 留着 → `LEGAL_GAP_ONCE` 变 0；只给协议提示改色、物流费不动 → `SHARED_BASE_SAME` 变 0；把对齐统一掉 → `LEGAL_ALIGN_CENTER` 或 `WARN_ALIGN_LEFT` 失配；判定函数不可证伪（修前形态也判绿）→ `NAIVE_SELFTEST_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3081.sh r2 > docs/evidence/3081/R2-weapp-artifact.txt` | `docs/evidence/3081/R2-weapp-artifact.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`PRODUCT_NOTICE_BASE=1`、`PROBE_SELFTEST=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | `build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；共享常量未进产物（例如被平台分支裁掉）→ `PRODUCT_NOTICE_BASE` 变 0；探针窗口不放宽（单关键字窗口也判绿）→ `PROBE_SELFTEST` 变 0；新增原生 `div`/`span` 等交互/媒体标签 → `NATIVE_HTML_TAGS` 大于 0；新增任意禁区类（`space-y-3` / `w-1/2` / `text-[13px]` / `hover:` / `bg-zinc-50/80` 等）→ `FORBIDDEN_CLASS_ADDED` 大于 0 | dev |
| R3 | `bash scripts/verify-3081.sh r3 > docs/evidence/3081/R3-docs.txt` | `docs/evidence/3081/R3-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`UI_NOTICE_SPEC=1`、`UI_NOTICE_SHARED=1`、`UI_NOTICE_OLD_SPLIT_REMOVED=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 未改协议提示口径（仍写 12px/`#a1a1aa`）→ `UI_NOTICE_SPEC` 变 0；未写「两处共用同一 base」→ `UI_NOTICE_SHARED` 变 0；仍保留「12px 常规字重…区分」→ `UI_NOTICE_OLD_SPLIT_REMOVED` 变 0 | dev |
| R4 | `bash scripts/verify-3081.sh r4 > docs/evidence/3081/R4-checkout-regression.txt` | `docs/evidence/3081/R4-checkout-regression.txt` | exit 0；首行 provenance；含 `CHECKOUT_REGRESSION_FILES=5`、`CHECKOUT_REGRESSION_EXIT=0`、`CHECKOUT_REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一用例失败 → `CHECKOUT_REGRESSION_EXIT` 非 0；改动这 5 个既有用例之一以适配本单 → `CHECKOUT_REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改）；删掉某个用例文件 → `CHECKOUT_REGRESSION_FILES` 小于 5 | dev |
| R5 | `bash scripts/verify-3081.sh r5 > docs/evidence/3081/R5-eslint.txt` | `docs/evidence/3081/R5-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | 引入未定义变量（如漏 import `NOTICE_LEGAL`）→ `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；只 lint 一个文件 → 产物缺少 4 个文件路径行（断言文件计数） | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`；`cart_user-1 = {items:[fixtures.cartItem]}`；每站点先 `history.replaceState` 到 `/checkout?id=inst-1`、`/checkout?id=inst-zero`、`/checkout`（H5 经 `MemoryRouter`，weapp 经 `taro-stub` 的 `params()` 读同一 query）；`installFetchMock()` | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-notice-styles-3081.test.jsx`（包装于 `scripts/verify-3081.sh r1`） | `docs/evidence/3081/R1-render-notice.txt` | 协议提示叶子数在 4 个渲染站点中恰为 4（每站点 1 个）、物流费叶子恰 6；每站点 `fontSize=13px`、`lineHeight=20px`、`fontWeight=500`、颜色归一后 `C21838`；协议提示 `textAlign=center`、物流费 `textAlign=left`；两组的字号/字重/行高/颜色逐项相等；weapp 协议提示垂直间距合计 8px（Text `marginBottom=8` 且外层 View 无 `marginBottom`）；修前形态判定必红 | 任一站点点叶子缺失 → `SITES` 计数失配；任一站点仍为 12px 或 `#a1a1aa` → 对应 token 失配；物流费仍 `#ef4444` 或 16px → `WARN_*` 失配；weapp 保留外层 `marginBottom` → `LEGAL_GAP_ONCE` 变 0 |
| R2 | fix commit 的 `pages-weapp/Checkout.jsx` + `utils/noticeStyles.mjs` + `rm -rf dist-weapp` 后重建的产物 | `cd frontend-mobile && npm run build:weapp`（Node 22）后由 `scripts/verify-3081.sh r2` 做签名窗口探针 | `docs/evidence/3081/R2-weapp-artifact.txt` | `dist-weapp` 内存在 ≤240 字符窗口同时含 `#C21838`、`fontSize:13`、`lineHeight:"20px"`、`fontWeight:500`（共享 base 进产物）；wxml 中非 `base.wxml` 原生 HTML 标签 0；diff 新增禁区类 0；探针自证：把同一窗口截断掉其中一项则不命中 | 共享常量被平台分支裁掉 → `PRODUCT_NOTICE_BASE` 变 0；探针实现退化为单关键字 grep（窗口恒真）→ `PROBE_SELFTEST` 变 0；新增 `<div>`/`<span>` → `NATIVE_HTML_TAGS` 大于 0 |
| R3 | 修后 `docs/spec/ui/ui.md`（内容锚定：`**下单页协议提示（#2273）**` 段 + 后随 `**样式**` 段） | `bash scripts/verify-3081.sh r3` | `docs/evidence/3081/R3-docs.txt` | 协议提示段含 `13px`、`500`、`20px`、`#C21838`、`下外边距 8px`；样式段含 `noticeStyles.mjs` 与「共用…仅对齐」表述；全文不再出现「12px 常规字重，与物流费提醒的 13px 中等字重区分」 | 只改一段 → 对应 token 为 0；把旧区分句子保留 → `UI_NOTICE_OLD_SPLIT_REMOVED` 变 0 |
| R4 | fix commit 的 5 个既有 checkout 用例（未改动） | `bash scripts/verify-3081.sh r4`（内部逐文件 `vitest run --config vitest.config.js <file>`） | `docs/evidence/3081/R4-checkout-regression.txt` | 5 个文件均 exit 0；`git diff --name-only <fix>^ <fix>` 不含这 5 个文件 | 改动既有用例以适配本单 → `CHECKOUT_REGRESSION_UNCHANGED` 变 0 |
| R5 | fix commit 的 4 个变更源文件 | `bash scripts/verify-3081.sh r5` | `docs/evidence/3081/R5-eslint.txt` | `eslint` 对 4 个文件 exit 0 且 `no-undef` 计数 0；产物列出 4 个文件路径 | 漏 import → `LINT_NO_UNDEF` 大于 0 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3081`）；`dirty=true` 视为证据无效（必须在 fix commit 后的干净树重跑）。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3081` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**（`verify_lib_finish` 对账**全部**合同行）：先 `r3 → r5 → r4 → r1 → r2`，再按任意顺序重跑一遍即全绿；中间态出现 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：样式行为只由 R1（jsdom `render(`）承担；产物存活只由 R2；规格口径只由 R3；回归只由 R4；lint 只由 R5。禁止用「构建通过」「源码里 grep 到 13px」替代 R1。
- **用户面语义**：断言对象是用户可见的两段提示文案及其渲染后样式，不是 `className` 拼写；文案逐字不变（41 / 65 / 68 字）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3081/R1-render-notice.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3081/R2-weapp-artifact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3081/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3081/R4-checkout-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3081/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3081/pre-ready-3081.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3081/evidence.json`：`schema_version=1`、`issue=3081`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom 真实 `render(` + 读渲染后内联 style（4 协议站点 + 6 物流费站点 + 修前形态自证伪） |
| R2 | static | weapp 构建产物签名窗口探针 + 原生标签/禁区类扫描（由 D6 的 UI static exemption 承接） |
| R3 | static | 文档口径静态断言（非 UI 行） |
| R4 | render | 既有 5 个 jsdom 渲染用例回归 |
| R5 | static | ESLint 静态断言（非 UI 行） |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一实现口径 = `frontend-mobile/src/utils/noticeStyles.mjs`**（`NOTICE_BASE` / `NOTICE_LEGAL` / `NOTICE_WARNING`）；两端只 import 并内联使用，**不**抽共享 React 组件、不在页面内复制数值 | Architect（单一判定：同一语义一个 owner；Issue 非目标已明确「不抽组件」） |
| D2 | **外边距归 Text 自身**：`NOTICE_LEGAL.marginBottom=8` 由 Text 承担，weapp 外层 View 只保留左右 padding（`{paddingLeft:4,paddingRight:4}` / `{paddingLeft:8,paddingRight:8}`）；批量物流费保留 `width:'100%'` | Architect（否则 weapp 8+8=16px 与 H5 8px 分叉，正是本单要消除的漂移） |
| D3 | **`lineHeight` 必须是字符串 `'20px'`**，禁止数字（数字在 React/Taro 中是倍数 → 20×13=260px 行盒） | AGENTS.md「lineHeight 数字 = 倍数陷阱」 |
| D4 | **只用内联 style**，禁止 `text-[13px]` 一类含 `[` 的任意值 Tailwind 类（weapp 构建删除该类 → 样式静默失效） | AGENTS.md「weapp 样式禁区规则（#1831）」 |
| D5 | **不改文案、不改 i18n 键、不改点击/跳转、不加新控件** | Issue 非目标 + 最小变更 |
| D6 | **UI static exemption（Owner 复核）**：R2/R3/R5 断言的是构建产物/文档/静态检查（`evidence_type: static`），不适用 `render(` 形状要求；R1 是唯一行为级 `render(` 证据。selector 告警 `WARN:CHECK_UNKNOWN_TAG status:todo` 与 `WARN:CHECK_CAP dropped=...`（`core-doc-check` / `core-update-audit` / `frontend-ui-interaction-check` / `presentation-contract` / `render-smoke-check` / `ux-walkthrough` / `i18n-scan` 等）本单不适用：无新增交互控件、无多 section/locale/export、无新增 i18n 键；已在此显式登记，不静默忽略 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D7 | **折行不设为验收行**（Issue 的「320 档均 3 行」前提不成立）：13px 下 375 宽协议提示 2 行、物流费 3 行（与 12px 相同）；320 宽协议提示仍 2 行，物流费 68 字文案由 3 行增至 **4 行**（+20px）。裁定：可接受——文案不截断、底栏自适应增高、内容区留白 176px（H5 `pb-44` / weapp `paddingBottom:176`）覆盖增量。若 Owner 要求 320 严格保持 3 行，须另立 Issue（改文案或折行策略），不并入本单 | Architect（算术推演：可用宽 = 视口 − 32（卡片 p-4）− 8（`padding: 0 4px`）） |
| D8 | **口径权威**：`historical_baseline` = 修前（H5 12px/16px 灰与 `#ef4444`、weapp 12px/13px）；`target_semantics` = 修后（13px / 500 / `20px` / `#C21838`）。本单只允许 target 口径进入断言，历史基线仅用于 R1 的负例自证伪 | 本计划锁定（避免两套口径混用） |
| D9 | **记录非本机状态**：本计划不写入任何单机路径/私有脚本；`origin/develop` 基线 commit 与行号均可由 `git show` 复现 | AGENTS.md「禁止把本机状态写进 Issue/计划」 |

### 11. Out of Scope

- 不改 weapp 担保人提示成对状态色（`#ef4444` / `#16a34a`）与归还页 `ReturnConfirm.jsx` 的同类红字：语义不同（状态 vs 辅助文案），Issue 非目标已排除；如有需要另立 Issue。
- 不改协议正文（`system_settings.setting_key='damage_standard'` 的 `setting_value`）：书名号是否调整待核对 DB 正文后另行决定（Issue 非目标）。
- 不抽共享 React 组件（只做样式常量复用）；不引入 i18n 键；不改任何后端接口 / DB / 权限 / migration。
- 不做全仓「辅助文案红字」普查与批量收敛（系统口径治理另立 Issue）；本单只落地下单页的两类提示。
- `docs/cases/h5-weapp-differences.md` **不新增条目**：本单方向是**消除** H5/weapp 字号漂移（两端同一套常量），不是登记新的可接受差异；既有 C5（#2299 批量物流费提示）无需改动。
- **真机像素观感（320/375 折行、红字观感）不作为矩阵行**：本单机器无法产生真机渲染证据。该项不构成用户可见缺陷的延后处理；若 Owner 需要真机回执，由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3081` 生成 `[Ops-Followup of #3081]`（仅 `waitForConfirm`，无 `status:*`，不进流水线），不得写成本单已完成。
- 不跑全量 `npm run smoke` / `go test ./...`（批次门禁由 Gate-Board #2450 承担，见 Gate Scope）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/utils/noticeStyles.mjs`（新增：共享样式常量）
- `frontend-mobile/src/pages/Checkout.jsx`（H5 5 处内联样式替换 + import）
- `frontend-mobile/src/pages-weapp/Checkout.jsx`（weapp 4 处内联样式替换 + 2 个外层 View 去掉 `marginBottom` + import）
- `frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx`（新增：R1 渲染契约 + 修前形态自证伪）
- `scripts/verify-3081.sh`（新增：`r1`–`r5` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（协议提示 `:1630` 与物流费样式 `:1636` 两处口径）
- `docs/evidence/3081/plan.md`（本计划存档）
- `docs/evidence/3081/R1-render-notice.txt`
- `docs/evidence/3081/R2-weapp-artifact.txt`
- `docs/evidence/3081/R3-docs.txt`
- `docs/evidence/3081/R4-checkout-regression.txt`
- `docs/evidence/3081/R5-eslint.txt`
- `docs/evidence/3081/evidence.json`
- `docs/evidence/3081/changed-files.txt`
- `docs/evidence/3081/work-summary.md`
- `docs/evidence/3081/pre-ready-3081.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3081.sh r1`（渲染契约）/ `r2`（weapp 产物）/ `r3`（规格口径）/ `r4`（checkout 回归）/ `r5`（ESLint）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3081 --summary-file docs/evidence/3081/work-summary.md --changed-files docs/evidence/3081/changed-files.txt --evidence-file docs/evidence/3081/evidence.json --report docs/evidence/3081/pre-ready-3081.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行一次。
- 前端 lint：`cd frontend-mobile && npx eslint <4 个变更源文件>`（包在 `r5` 内）。

### Workload

- Size: L
- Basis: 6 个交付文件（3 个产品源文件：1 新增样式常量 + 2 页面；1 份核心文档；1 个渲染用例；1 个证据 runner）+ 5 条证据行（含 1 次 weapp 构建，属本单必要证据）；无后端、无 migration、无 API 契约、无 DB、无跨仓依赖。产品实现面集中在「1 个常量模块 + 2 个页面的 9 处样式替换」，不存在可独立交付的实现切片，故不拆分。
- Confidence: high（缺陷与目标均静态可定位；渲染桩、weapp 产物探针、verify runner 三条路径均有同仓先例 #3073 / #2432 / #2964；两端源实现可在同一 vitest 配置内直渲染）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` 下单页协议提示口径（`:1630`） | 「居中灰色纯文本（12px / `#a1a1aa` / `leading-relaxed` / 下外边距 8px）」 | 改为「居中提示文本（13px / 字重 500 / 行高 20px / `#C21838` / 下外边距 8px）」，并注明 H5 与 weapp 同口径 | 与实现冲突：修后 13px 品牌红；旧口径会让后续改动回到 12px 灰（对比度 2.6:1 不达 AA） |
| `docs/spec/ui/ui.md` 物流费样式口径（`:1636`） | 「红色（`text-red-500` / `#ef4444`）13px 中等字重……（#2273 协议提示为 12px 常规字重，与物流费提醒的 13px 中等字重**区分**）」 | 删除「12px 与 13px 区分」表述；改为「协议提示与物流费提示共用 `frontend-mobile/src/utils/noticeStyles.mjs` 的同一 base（13px / 500 / `20px` / `#C21838`），仅对齐方式（居中 vs 左对齐）与外边距方向不同；H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 逐项一致（同时消除 H5 原 16px 默认字号漂移）」 | 与实现/Issue 口径冲突：Issue 目标 2 要求两处共用样式，旧「区分」口径会误导后续实现保留两套字号 |

*Model: DeepSeek V4.1 Flash 1017*

