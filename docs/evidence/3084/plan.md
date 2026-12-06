## Accepted Plan (Rev 1)

Issue: #3084 — [Task] 收敛同族下单辅助文案红字：支付页与归还页物流费提示 #ef4444 对比度不足
Checks-Index: v1

> **Architect 裁定摘要（只读核对：`origin/develop` @ `6c986da08` + 依赖基座 `origin/issue-3081` @ `50a1247bc`）**
>
> 1. **位点确认（内容锚定，不引用易漂移行号）**：只有两处，与 Issue 位点清单一致 ——
>    ① weapp 支付页 `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 的租赁支付「费用明细」块内合计行之后的提示 `Text`，现为内联对象 `{ fontSize: 13, color: '#ef4444', fontWeight: 500, marginTop: 8, lineHeight: '18px', display: 'block' }`，文案为按 `details.deposit` 互斥的两串「乐器往返物流费需您承担…」；
>    ② 归还页 `frontend-mobile/src/pages/ReturnConfirm.jsx`（共享实现即 H5 + weapp 两端）订单信息卡之后的提示 `Text`，现为 `className="block text-red-500 font-medium leading-relaxed"`（`#ef4444`、未设字号、行高 `1.625` 倍数）。
>    其余 `#ef4444`/`text-red-500` 位点（Payment 的 `支付参数缺失`/`支付数据不存在` 文案、ReturnConfirm 的两个 `*请填写…`/`*请拍摄…` 字段提示、weapp Checkout 担保人成对状态色）语义不同，**不在本单**（见 Out of Scope）。
> 2. **唯一实现口径 = 复用 #3081 的共享常量**：`frontend-mobile/src/utils/noticeStyles.mjs` 的 `NOTICE_WARNING`（`fontSize:13` / `fontWeight:500` / `lineHeight:'20px'` / `color:'#C21838'` / `display:'block'` / `textAlign:'left'` / `marginTop:8`）。**禁止**在本单新建第二份样式常量、禁止页面内复制数值、禁止改用含 `[` 的任意值 Tailwind 类（weapp 构建删除该类 → 样式静默失效）。
> 3. **该常量当前只存在于 `origin/issue-3081`（`origin/develop` 无此文件）**，且 #3081 本轮为 `status:rejected`（fixreview 中，fix commit `d73bf241c`）。因此本单 `## Dependencies` 明确列出 **#3081（foundation）**，`/work` 前置不满足必须 HOLD；合并顺序 `#3081 → develop → #3084`。若 `origin/develop` 已含该文件（#3081 合并后）则默认基座即可。
> 4. **归还页外边距不得强加**：归还页提示是其卡片（`bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4`）的唯一子节点，留白已由 `p-4` 提供。复用 `NOTICE_WARNING` 时显式 `marginTop: 0`，否则凭空多 8px 上间距（Issue「语义差异（对齐方式 / 外边距方向）按各自页面位置保留」）。
> 5. **支付页无额外宽度契约**：该位点原本没有 `width:'100%'`（与 weapp Checkout 批量位点不同），故直接 `style={NOTICE_WARNING}`，不引入 `width` 覆写。
> 6. **文档兼容守护（跨单）**：#3081 的 `scripts/verify-3081.sh r3` 对 `docs/spec/ui/ui.md` 断言两组子串（协议提示段五项 `13px` / `字重 500` / `行高 20px` / `#C21838` / `下外边距 8px` + `noticeStyles.mjs`；「**样式**」段 `noticeStyles.mjs` / `共用` / `仅对齐` / ``13px / 500 / `20px` / `#C21838` ``）。本单改写「**样式**」段时**必须保留**这些子串，并由 R3 的 `UI_NOTICE_3081_SPEC` / `UI_NOTICE_3081_COMPAT` 反向守护，避免合并后 #3081 的 r3 变红。
> 7. **证据形态**：R1 = jsdom 真实 `render(`（支付页「押金扣除 / 快递到付」两分支 + 归还页共享实现），逐站点读**渲染后的内联 style**（不读 `className`），带「修前形态必红」自证伪；R2 = `npm run build:weapp` 后产物探针（共享 base 签名存活 + 归还页旧 class 串消失 + 原生标签 0 + 新增禁区类 0）；R3 = `ui.md` 口径 + #3081 兼容静态断言；R4 = 既有冒烟回归（`smoke.test.jsx` 渲染 weapp 支付页 + #3081 的渲染契约）且这两份文件未被本单改动；R5 = 变更文件 ESLint。
> 8. **无后端 / 无 API / 无 DB / 无 migration / 无 i18n 键 / 无控件与跳转变更**：只改两处样式与一份核心文档。

### 0. 现状判定（逐条，内容锚定）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 租赁支付提示（`data.type === 'rent'` 分支内、`pricing_breakdown` 合计行之后） | `<Text style={{ fontSize: 13, color: '#ef4444', fontWeight: 500, marginTop: 8, lineHeight: '18px', display: 'block' }}>`；文案按 `Number(data.details?.deposit \|\| 0) === 0` 互斥两串 | **本单改**：`style={NOTICE_WARNING}`（行高 `18px`→`20px`、颜色 `#ef4444`→`#C21838`；`fontSize`/`fontWeight`/`marginTop`/`display` 与 base 一致；新增 `textAlign:'left'` 与 block 文本默认对齐一致，不改变观感） |
| 2 | `frontend-mobile/src/pages/ReturnConfirm.jsx` 归还提醒（订单信息卡之后、发回地址卡之前） | `<Text className="block text-red-500 font-medium leading-relaxed">` → `#ef4444`、字号未设（继承默认）、行高 1.625 倍数 | **本单改**：`style={{ ...NOTICE_WARNING, marginTop: 0 }}`（13px / 500 / `20px` / `#C21838`；留白仍由卡片 `p-4` 提供） |
| 3 | `frontend-mobile/src/utils/noticeStyles.mjs` | **`origin/develop` 不存在**；`origin/issue-3081` 存在（`NOTICE_BASE` / `NOTICE_LEGAL` / `NOTICE_WARNING`） | **本单只 import 复用**（不新建、不复制） |
| 4 | `frontend-mobile/scripts/page-smoke/` | 无任何用例断言这两处提示的文案或样式（`grep -rn '乐器往返物流费需您承担\|尊敬的顾客您好' frontend-mobile/scripts/` → 0 命中） | **无被翻转的产品断言**（见 §2） |
| 5 | `docs/spec/ui/ui.md` §2.22「**样式**」段（内容锚定 `**样式**: 红色（`#C21838`）13px 中等字重`，基座 = `origin/issue-3081`） | 只列下单页（协议提示 + 物流费）与归还页位置，未把**支付页**列为收敛面，也未说明归还页的共享 base | **本单改**：扩为「三处共用同一 base」+ 三条位点清单（下单页 / 支付页 / 归还页）+ 历史形态不再使用 |
| 6 | `docs/spec/ui/ui.md` §2.22 在 `origin/develop` 的旧口径（`text-red-500` / `#ef4444` / 「#2273 协议提示为 12px 常规字重…区分」） | 由 #3081 翻转为品牌红共享 base 口径 | **本单不重复翻转**：基座必须已含 #3081 口径（开工前置 P3），否则 `PRECONDITION_FAIL` |
| 7 | `frontend-mobile/scripts/page-smoke/smoke.test.jsx` 的 weapp 支付页渲染用例（`criticalRoutes` 内 `weapp payment`，entry `/weapp-payment?type=rent&id=order-1`） | 只断言渲染无致命错误 + 标记文案，不断言提示样式 | **回归基线**（R4 证明未回归；本单不修改该文件） |
| 8 | `frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx`（#3081 新增） | 断言下单页两类提示的共享 base | **回归基线**（R4 证明共享常量消费方未被本单破坏；本单不修改该文件） |
| 9 | `frontend-mobile/src/taro-shim.js` + `scripts/page-smoke/taro-stub.js` + `vitest.config.js` | Text→`span`、`@tarojs/taro` → stub（`getCurrentInstance().router.params` 读 `window.location.search`）、`include` 仅 `scripts/page-smoke/**/*.test.jsx` | **证据基座**（不需修改） |
| 10 | `frontend-mobile/scripts/page-smoke/{setup.js,mock-platform.js,fixtures.js}` | `installFetchMock()` 已覆盖 `/pay/calculate`（→ `fixtures.payment`，`details.deposit = 10000`）与 `/orders/`（→ `fixtures.order`）；`customerToken()` 提供顾客身份 | **夹具基座**（两分支中的「押金扣除」分支可直接复用；「快递到付」分支在测试内用包装 fetch 覆盖同一个 `/pay/calculate`，不改共享夹具） |

**结论**：本单 = 两个产品源文件的 2 个样式位点替换 + 1 份核心文档 1 段口径扩展 + 1 个渲染用例 + 1 个证据 runner；零后端、零接口、零文案、零新增控件、零新增依赖。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 样式位点：`frontend-mobile/src/pages-weapp/payment/Payment.jsx`（租赁支付提示）与 `frontend-mobile/src/pages/ReturnConfirm.jsx`（归还提醒），逐点见 §0 第 1/2 条；
  2. 目标口径唯一源 = Issue #3084 的「目标口径」表（13px / 500 / `'20px'` / `#C21838`）+ 共享 base `frontend-mobile/src/utils/noticeStyles.mjs`（#3081 定义，`NOTICE_WARNING`）；
  3. 规格权威：`docs/spec/ui/ui.md` §2.22（下单/归还物流费提醒）；
  4. 测试基线：`frontend-mobile/vitest.config.js`、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,mock-platform.js→fixtures.js,taro-stub.js}`；
  5. 断言蓝本：`frontend-mobile/scripts/page-smoke/checkout-notice-styles-3081.test.jsx`（读渲染后内联 style、颜色归一、修前形态自证伪）与 `scripts/verify-3081.sh`（token / provenance / 签名窗口探针形态）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect / HOLD）**
  1. **依赖基座**：`git cat-file -e <BASE>:frontend-mobile/src/utils/noticeStyles.mjs` 成功，且该文件导出 `NOTICE_WARNING`；`<BASE>` 取 `origin/develop`，若其上无该文件则取 `origin/issue-3081`（堆叠基座）。
  2. **文档基座已含 #3081 口径**：`grep -Fq '共用 `frontend-mobile/src/utils/noticeStyles.mjs` 的同一 base' docs/spec/ui/ui.md` 成功（否则 #3081 未落地 → HOLD，禁止在本单重复翻转文档口径）。
  3. `grep -c "fontSize: 13, color: '#ef4444', fontWeight: 500, marginTop: 8, lineHeight: '18px', display: 'block'" frontend-mobile/src/pages-weapp/payment/Payment.jsx` = 1（修前形态仍在）。
  4. `grep -c 'block text-red-500 font-medium leading-relaxed' frontend-mobile/src/pages/ReturnConfirm.jsx` = 1。
  5. `grep -c 'noticeStyles' frontend-mobile/src/pages-weapp/payment/Payment.jsx frontend-mobile/src/pages/ReturnConfirm.jsx` = 0（修前无接线）。
  6. `test ! -f frontend-mobile/scripts/page-smoke/payment-return-notice-3084.test.jsx` 且 `test ! -f scripts/verify-3084.sh`。
- **损坏输入拒绝规则（负例设计依据）**
  1. 两处文案**逐字不变**（支付页两串互斥文案、归还页 `t(...)` 三段拼接 + `order?.merchant_name || '云租吧'`），任何改文案/改 i18n 键的实现判红；
  2. 字号 / 字重 / 行高 / 颜色四项必须与 `NOTICE_WARNING` 一致；任一项不同（尤其行高留 `18px`、颜色留 `#ef4444`）→ 判红；
  3. 归还页 `marginTop` 必须为 0（卡片已有 `p-4`）；出现 8px → `RETURN_GAP_ZERO` 变 0；
  4. 不得引入含 `[` 的任意值 Tailwind 类；不得把 `lineHeight` 写成数字（数字 = 倍数 → 20×13 = 260px 行盒）；
  5. 不得在页面内复制共享 base 的数值（同一语义两个 owner）→ 以「页面内不出现 `#C21838` 字面量」为静态判据（R2 的 `FORBIDDEN_CLASS_ADDED` 之外由 R5 侧 `grep` 断言落实于 R1 runner 的 `NO_LOCAL_BASE` 计数，见 §5 R1 断言）。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom 不做布局**：`getBoundingClientRect` 恒 0，无法证明折行/间距像素。R1 断言的是**显式样式契约**（渲染后内联 style），不是几何；不设折行矩阵行。
  2. **`style.color` 序列化不确定**：`#C21838` 可能读回 `#c21838` 或 `rgb(194, 24, 56)`；R1 颜色断言**归一化后**比较，token 只输出归一值 `C21838`。
  3. **weapp 产物模块提升**：`noticeStyles.mjs` 被多页 import，Taro/webpack 会把它提升到共享 chunk，**按页面 chunk 归因不稳定**。因此 R2 不断言「支付页 chunk 内含签名」，而是：① 全产物共享 base 签名窗口存活（`PRODUCT_NOTICE_BASE`）；② 归还页旧 `className` 串在产物中消失（`RETURN_OLD_CLASS_SIG=0`，该串唯一且逐字可匹配）；③ 支付页样式行为由 R1 的 jsdom 渲染承担。
  4. **`npm run build:weapp` 需 Node 22** 且 Taro v4 有 filesystem cache：R2 先 `rm -rf dist-weapp` 再构建（runner 内做，沿用 `scripts/verify-3081.sh` 的 `node22_env` / `ensure_frontend_deps` 形态）。
  5. **vitest reporter 会给 token 行加前缀/缩进**：runner 采集 token 用「任意行内出现 `NAME=VALUE`」匹配，不锚定行首。
  6. **真机像素观感**（红字深浅、320 档折行）无法在本单机器产生 → Out of Scope，不写成已完成。
- **开工前扫描（只读）**：`grep -rn "noticeStyles" frontend-mobile/src/` 确认除 #3081 已改的 Checkout 两副本外无其它消费者；`grep -c "text-red-500" frontend-mobile/src/pages/ReturnConfirm.jsx` = 3（本单只收敛第 1 处 = 提醒行，另两处字段提示保留）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 支付页物流费提示字号/字重 | 13px / 500 | **保持**（共享 base 同值） | Issue 目标口径 |
| F2 | 支付页物流费提示行高/颜色 | `'18px'` / `#ef4444`（白底对比度约 3.8:1） | **翻转**：`'20px'` / `#C21838`（约 6.1:1，达 AA） | Issue 立单理由 + 目标口径 |
| F3 | 支付页两串互斥文案 | 按 `details.deposit` 选串 | **逐字保持** | Issue 证据要求 5 |
| F4 | 支付页提示外边距/对齐 | `marginTop: 8`、block（默认左对齐） | **保持**（`NOTICE_WARNING` 同值；`textAlign:'left'` 与 block 默认一致） | Issue 目标口径 |
| F5 | 归还页提醒字号/行高/颜色 | 未设字号（继承默认）/ `leading-relaxed`（1.625 倍数）/ `#ef4444` | **翻转**：13px / `'20px'` / `#C21838` | Issue 目标口径 |
| F6 | 归还页提醒外边距 | 无外边距（由卡片 `p-4` 提供留白） | **保持**（显式 `marginTop: 0`） | Architect 裁定 4 |
| F7 | 归还页提醒对齐/display | block、左对齐 | **保持** | `NOTICE_WARNING` |
| F8 | 提示文案 / i18n 键 | 中文固定串 | **逐字保持**（不改文案、不加键） | Issue 证据要求 5 |
| F9 | `text-red-500` 其余位点（ReturnConfirm 两个字段提示、Payment 错误文案、weapp Checkout 担保人成对色） | 未动 | **保持** | Issue 非目标 + Out of Scope |
| F10 | `ui.md` §2.22 的 #3081 口径子串（协议提示五项 + 样式段四项） | 已由 #3081 落地 | **保持**（不删不改，只扩展） | Architect 裁定 6 + R3 守护 |

- **被翻转的既有产品断言：无。** `grep -rn '物流费需您承担\|尊敬的顾客您好' frontend-mobile/scripts/` → 0 命中；`grep -rn 'text-red-500\|ef4444' frontend-mobile/scripts/page-smoke/` → 0 命中。
- **必须保持的跨单断言**：`scripts/verify-3081.sh r3` 对 `ui.md` 的两组子串（见裁定 6）。本单**不修改** `verify-3081.sh`、`checkout-notice-styles-3081.test.jsx` 与 `noticeStyles.mjs`，验收规则不随实现一起改。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages-weapp/payment/Payment.jsx`**：
- 顶部 import 增加 `import { NOTICE_WARNING } from '../../utils/noticeStyles.mjs'`（与既有 `../../utils/*.mjs` 导入同组）；
- 租赁支付提示 `Text` 的 `style` 由内联对象改为 `style={NOTICE_WARNING}`；文案两串与 `data.details?.deposit` 判定**逐字不动**。
验证：R1（两分支渲染后内联 style）+ R2（产物）+ R5（lint）。

**B2 `frontend-mobile/src/pages/ReturnConfirm.jsx`**：
- import 增加 `import { NOTICE_WARNING } from '../utils/noticeStyles.mjs'`；
- 归还提醒 `Text` 的 `className="block text-red-500 font-medium leading-relaxed"` 改为 `style={{ ...NOTICE_WARNING, marginTop: 0 }}`（去掉旧 class，不留 Tailwind 红字类）；文案三段拼接逐字不动；同文件另两处 `text-red-500` 字段提示**不动**。
验证：R1（共享实现渲染后内联 style）+ R2（旧 class 串从产物消失）+ R5。

**B3 `docs/spec/ui/ui.md` §2.22**：
- 「**样式**」段改写为（内容锚定，逐字落盘）：
  > **样式**: 三处辅助说明文案（下单页物流费提示、支付页物流费提示、归还页归还提醒）共用 `frontend-mobile/src/utils/noticeStyles.mjs` 的同一 base（13px / 500 / `20px` / `#C21838`），仅对齐方式（居中 vs 左对齐）与外边距方向不同：
  >
  > - 下单页（`pages/Checkout.jsx` H5 与 `pages-weapp/Checkout.jsx` weapp）在合计摘要区域（单件：合计行下方；批量：分组明细之后、「暖心提示」之前）用 `NOTICE_WARNING`；协议提示用 `NOTICE_LEGAL`（居中）；
  > - 支付页（weapp `pages-weapp/payment/Payment.jsx` 租赁支付「费用明细」块内合计行之后）用 `NOTICE_WARNING`；
  > - 归还页（`pages/ReturnConfirm.jsx`，共享实现即 H5 + weapp 两端，订单信息卡之后）用 `NOTICE_WARNING`，留白由所在卡片 `p-4` 提供，`marginTop` 置 0。
  >
  > 历史形态（`text-red-500` / `#ef4444`、未设字号的默认字号、`18px` 行高）已不再用于上述三处（#3081 / #3084）。
- 首行（`**样式**: …共用 …仅对齐方式 …13px / 500 / `20px` / `#C21838`…不同：`）**必须**保留 #3081 R3 的四个子串；协议提示段落**一字不改**。
验证：R3（含 #3081 兼容守护）。

**B4 新增 `frontend-mobile/scripts/page-smoke/payment-return-notice-3084.test.jsx`**（jsdom 真实 `render(`）：
- 站点 1/2：`pages-weapp/payment/Payment.jsx`，入口 `/weapp-payment?type=rent&id=order-1`（`window.history.replaceState` + `MemoryRouter`，`taro-stub` 从 query 读 params）；站点 1 用共享 `installFetchMock()` 的 `/pay/calculate` → `fixtures.payment`（`details.deposit = 10000` → 押金扣除文案）；站点 2 用测试内包装 fetch（`beforeEach` 捕获 `global.fetch`，`afterEach` 复原）把 `POST /api/pay/calculate` 的响应替换为 `details.deposit = 0`（→ 快递到付文案）；
- 站点 3：`pages/ReturnConfirm.jsx`（共享实现），入口 `/return?order_id=order-1&instrument=inst-1`，`fixtures.order` + `fixtures.instrument`；
- 每站点取提示叶子（`textContent` 以 `尊敬的顾客您好，乐器往返物流费需您承担` / `尊敬的顾客您好，感谢您选择` 开头的**最深** `span`），读**渲染后内联 `style`**（不读 `className`）；
- 断言并在末尾 `process.stdout.write` 输出 token（§5 合同 R1）；
- 负例自证伪：以修前形态（支付页 `lineHeight:'18px'` + `color:'#ef4444'`；归还页 `fontSize` 未设 + `lineHeight:1.625` + `#ef4444`）构造叶子，同一判定函数必须判假；
- 若站点缺失/叶子为 0 → token 输出 `0`，不得静默跳过。
验证：R1。

**B5 新增 `scripts/verify-3084.sh`**（`r1`–`r5`，`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3084`，末行 `verify_lib_finish 3084`）：
- `r1` 单文件 vitest + token 采集 + 本地基座字面量计数（`NO_LOCAL_BASE`）；`r2` `rm -rf dist-weapp` 后 Node 22 构建 + 共享 base 签名窗口探针（含探针自证伪）+ 旧归还 class 串 0 + 原生标签 0 + 新增禁区类 0；`r3` `ui.md` 口径与 #3081 兼容静态断言；`r4` 既有 2 份冒烟文件逐个回归 + 断言二者未被本单改动；`r5` 变更源文件 ESLint；
- 重命令（vitest / eslint / `npm run build:weapp`）经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令）；
- 产物生成顺序：`r3 → r5 → r4 → r1 → r2` 后，再任意顺序重跑一遍即全绿（中间态 `RESULT: FAIL` 属预期）。
验证：R1–R5 各自产物。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 两处提示的渲染样式契约（支付页 2 个押金分支 + 归还页 1 个共享实现站点，jsdom 真实 render( 读渲染后内联 style） | `frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/ReturnConfirm.jsx`、共享常量 noticeStyles.mjs（#3081 提供，本单只读引用）、`frontend-mobile/scripts/page-smoke/payment-return-notice-3084.test.jsx` | `bash scripts/verify-3084.sh r1` | 顾客 token；`/weapp-payment?type=rent&id=order-1` 且 `details.deposit=10000`（押金扣除）/ `details.deposit=0`（快递到付）；`/return?order_id=order-1&instrument=inst-1` | weapp 源实现（jsdom 直渲染 `pages-weapp/payment/Payment.jsx`）+ 共享实现（`pages/ReturnConfirm.jsx`，H5/weapp 同一文件） | `PAY_NOTICE_SITES=2`、`PAY_BRANCH_DISTINCT=1`、`PAY_FONT_13=1`、`PAY_LINE_20=1`、`PAY_COLOR_BRAND=1`、`PAY_WEIGHT_500=1`、`PAY_ALIGN_LEFT=1`、`RETURN_NOTICE_SITES=1`、`RETURN_FONT_13=1`、`RETURN_LINE_20=1`、`RETURN_COLOR_BRAND=1`、`RETURN_WEIGHT_500=1`、`RETURN_GAP_ZERO=1`、`SHARED_BASE_SAME=1`、`NO_LOCAL_BASE=0`、`OLD_RED_SITES=0`、`NAIVE_SELFTEST_RED=1`、`VITEST_EXIT=0` | R1（`docs/evidence/3084/R1-render-notice.txt`） |
| R2 weapp 构建产物：共享 base 签名存活、归还页旧 class 串消失、原生标签 0、新增禁区类 0 | 构建产物 dist-weapp（目录）、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/ReturnConfirm.jsx`、共享常量 noticeStyles.mjs（#3081 提供，本单只读引用） | `bash scripts/verify-3084.sh r2` | `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`；签名窗口探针（≤240 字符内 `#C21838` + `fontSize:13` + `lineHeight:"20px"` + `fontWeight:500` 共现） | weapp | `WEAPP_BUILD_EXIT=0`、`PRODUCT_NOTICE_BASE=1`、`RETURN_OLD_CLASS_SIG=0`、`PROBE_SELFTEST=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0` | R2（`docs/evidence/3084/R2-weapp-artifact.txt`） |
| R3 规格口径：三处共用同一 base，新增支付页/归还页两个收敛面；#3081 R3 子串不回归 | `docs/spec/ui/ui.md` | `bash scripts/verify-3084.sh r3` | 修后文档（内容锚定 `### 2.22 ` 段 + `**下单页协议提示（#2273）**` 段） | 文档 | `DOCS_EXIT=0`、`UI_NOTICE_3081_SPEC=1`、`UI_NOTICE_3081_COMPAT=1`、`UI_PAYMENT_SURFACE=1`、`UI_RETURN_SURFACE=1`、`UI_SECTION_NO_OLD_RED=1` | R3（`docs/evidence/3084/R3-docs.txt`） |
| R4 既有冒烟回归（2 份文件全绿且未被本单改动） | 回归基线：既有冒烟用例 2 份（smoke.test.jsx 渲染 weapp 支付页；checkout-notice-styles-3081.test.jsx 守护 #3081 渲染契约），均为既有文件、本单不修改，故不入 Files | `bash scripts/verify-3084.sh r4` | 修后 HEAD；同一 vitest 配置 | H5（jsdom 渲染，含 weapp 支付页与下单页提示） | `REGRESSION_FILES=2`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1` | R4（`docs/evidence/3084/R4-regression.txt`） |
| R5 变更源文件 ESLint 无 `no-undef` | `frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/scripts/page-smoke/payment-return-notice-3084.test.jsx` | `bash scripts/verify-3084.sh r5` | 修后 HEAD | H5 + weapp 共用源码 | `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0` | R5（`docs/evidence/3084/R5-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3084.sh r1 > docs/evidence/3084/R1-render-notice.txt` | `docs/evidence/3084/R1-render-notice.txt` | exit 0；首行 provenance；含 `PAY_NOTICE_SITES=2`、`PAY_BRANCH_DISTINCT=1`、`PAY_FONT_13=1`、`PAY_LINE_20=1`、`PAY_COLOR_BRAND=1`、`PAY_WEIGHT_500=1`、`PAY_ALIGN_LEFT=1`、`RETURN_NOTICE_SITES=1`、`RETURN_FONT_13=1`、`RETURN_LINE_20=1`、`RETURN_COLOR_BRAND=1`、`RETURN_WEIGHT_500=1`、`RETURN_GAP_ZERO=1`、`SHARED_BASE_SAME=1`、`NO_LOCAL_BASE=0`、`OLD_RED_SITES=0`、`NAIVE_SELFTEST_RED=1`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 18 个 token 全为期望值 | 支付页保留 `lineHeight:'18px'` 或 `#ef4444` → `PAY_LINE_20` / `PAY_COLOR_BRAND` 失配且 `OLD_RED_SITES` 大于 0；归还页保留旧 class（未设字号）→ `RETURN_FONT_13` / `RETURN_LINE_20` / `RETURN_COLOR_BRAND` 失配；归还页照搬 `marginTop: 8` → `RETURN_GAP_ZERO` 变 0；只改支付页不动归还页 → `RETURN_NOTICE_SITES` 变 0 或 `SHARED_BASE_SAME` 变 0；两个押金分支只渲染其一 → `PAY_BRANCH_DISTINCT` 变 0；页面内复制 `#C21838` 字面量 → `NO_LOCAL_BASE` 大于 0；判定函数不可证伪 → `NAIVE_SELFTEST_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3084.sh r2 > docs/evidence/3084/R2-weapp-artifact.txt` | `docs/evidence/3084/R2-weapp-artifact.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`PRODUCT_NOTICE_BASE=1`、`RETURN_OLD_CLASS_SIG=0`、`PROBE_SELFTEST=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | `npm run build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；共享常量未进产物（被平台分支裁掉）→ `PRODUCT_NOTICE_BASE` 变 0；探针退化为单关键字 grep（窗口恒真）→ `PROBE_SELFTEST` 变 0；归还页仍保留 `block text-red-500 font-medium leading-relaxed` → `RETURN_OLD_CLASS_SIG` 大于 0；新增原生交互/媒体标签（`div`/`span` 等）→ `NATIVE_HTML_TAGS` 大于 0；新增禁区类（`text-[13px]` / `space-y-3` / `hover:` / `bg-zinc-50/80` 等）→ `FORBIDDEN_CLASS_ADDED` 大于 0 | dev |
| R3 | `bash scripts/verify-3084.sh r3 > docs/evidence/3084/R3-docs.txt` | `docs/evidence/3084/R3-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`UI_NOTICE_3081_SPEC=1`、`UI_NOTICE_3081_COMPAT=1`、`UI_PAYMENT_SURFACE=1`、`UI_RETURN_SURFACE=1`、`UI_SECTION_NO_OLD_RED=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 未把支付页列入收敛面 → `UI_PAYMENT_SURFACE` 变 0；未说明归还页用共享 base → `UI_RETURN_SURFACE` 变 0；改写时删掉 #3081 子串（`共用` / `仅对齐` / `13px / 500 / `20px` / `#C21838`` / 协议提示五项）→ `UI_NOTICE_3081_COMPAT` 或 `UI_NOTICE_3081_SPEC` 变 0（合并后 #3081 r3 会变红，必须判红在本单）；§2.22 重新出现 `text-red-500` / `#ef4444` / 「12px 常规字重…区分」→ `UI_SECTION_NO_OLD_RED` 变 0 | dev |
| R4 | `bash scripts/verify-3084.sh r4 > docs/evidence/3084/R4-regression.txt` | `docs/evidence/3084/R4-regression.txt` | exit 0；首行 provenance；含 `REGRESSION_FILES=2`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一用例失败 → `REGRESSION_EXIT` 非 0；改动这两份既有用例之一以适配本单 → `REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改）；删掉某个文件 → `REGRESSION_FILES` 小于 2 | dev |
| R5 | `bash scripts/verify-3084.sh r5 > docs/evidence/3084/R5-eslint.txt` | `docs/evidence/3084/R5-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | 漏 import `NOTICE_WARNING` → `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；只 lint 部分文件 → 产物缺少对应文件路径行（断言文件计数 = 3） | dev |

### 6. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom 真实 `render(` + 读渲染后内联 style（2 支付分支 + 1 归还站点 + 修前形态自证伪） |
| R2 | static | weapp 构建产物签名窗口探针 + 旧 class 串扫描 + 原生标签/禁区类扫描（Decision Lock D6 的 UI static exemption 承接） |
| R3 | static | 文档口径静态断言（非 UI 行） |
| R4 | render | 既有 jsdom 冒烟用例回归（`smoke.test.jsx` 含 weapp 支付页渲染） |
| R5 | static | ESLint 静态断言（非 UI 行） |

### 7. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 顾客 token（`customerToken()`）、`localStorage.token_expiry` 未来时间；站点 1 `POST /api/pay/calculate` → `fixtures.payment`（`details.deposit=10000`）；站点 2 同一端点 → 同构载荷但 `details.deposit=0`；站点 3 `GET /api/orders/:id`（夹具 `order-1`） → `fixtures.order`、`GET /api/public/instruments/:id`（夹具 `inst-1`） → `fixtures.instrument`；`window.history.replaceState` 到 `/weapp-payment?type=rent&id=order-1` 与 `/return?order_id=order-1&instrument=inst-1` | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/payment-return-notice-3084.test.jsx`（包装于 `scripts/verify-3084.sh r1`） | `docs/evidence/3084/R1-render-notice.txt` | 支付页两个分支各渲染 1 个提示叶子（合计 2）且两串文案互不相同；支付页/归还页叶子 `fontSize=13px`、`fontWeight=500`、`lineHeight=20px`、颜色归一后 `C21838`、`textAlign=left`；归还页 `marginTop=0px`；两处四项逐项相等；页面源文件不出现 `#C21838` 字面量（仅 import）；修前形态被同一判定判假 | 只渲染一个押金分支 → `PAY_NOTICE_SITES`/`PAY_BRANCH_DISTINCT` 失配；支付页仍 18px 或 `#ef4444` → `PAY_*` 失配；归还页仍用 Tailwind class（字号/行高/颜色取不到）→ `RETURN_*` 失配；归还页多出 8px 上边距 → `RETURN_GAP_ZERO` 变 0；页面内复制品牌色字面量 → `NO_LOCAL_BASE` 大于 0 |
| R2 | fix commit 的两处源文件 + `rm -rf frontend-mobile/dist-weapp` 后重建的产物 | `cd frontend-mobile && npm run build:weapp`（Node 22）后由 `scripts/verify-3084.sh r2` 做探针 | `docs/evidence/3084/R2-weapp-artifact.txt` | `dist-weapp` 内存在 ≤240 字符窗口同时含 `#C21838`、`fontSize:13`、`lineHeight:"20px"`、`fontWeight:500`；全产物不再出现 `block text-red-500 font-medium leading-relaxed`；wxml 中非 `base.wxml` 原生 HTML 标签 0；fix commit 新增行禁区类 0；探针自证伪（窗口缺任一项则不命中） | 共享常量被裁掉 → `PRODUCT_NOTICE_BASE` 变 0；探针退化为单关键字 → `PROBE_SELFTEST` 变 0；归还页未改 → `RETURN_OLD_CLASS_SIG` 大于 0；新增 `<div>` → `NATIVE_HTML_TAGS` 大于 0 |
| R3 | 修后 `docs/spec/ui/ui.md`（内容锚定：`### 2.22 ` 段；`**下单页协议提示（#2273）**` 至紧随 `**样式**` 段） | `bash scripts/verify-3084.sh r3` | `docs/evidence/3084/R3-docs.txt` | 协议提示段含 `13px`、`字重 500`、`行高 20px`、`#C21838`、`下外边距 8px`、`noticeStyles.mjs`（=#3081 r3 口径）；样式段首行含 `noticeStyles.mjs`、`共用`、`仅对齐`、`13px / 500 / `20px` / `#C21838``；§2.22 段含 `pages-weapp/payment/Payment.jsx`（支付页收敛面）与 `pages/ReturnConfirm.jsx`（归还页收敛面）；§2.22 段无 `text-red-500`、`#ef4444`、「12px 常规字重，与物流费提醒的 13px 中等字重区分」 | 只改字典不列支付页 → `UI_PAYMENT_SURFACE` 变 0；删掉 `共用`/`仅对齐` → `UI_NOTICE_3081_COMPAT` 变 0（合并后 #3081 r3 变红）；§2.22 重新写入 `#ef4444` → `UI_SECTION_NO_OLD_RED` 变 0 |
| R4 | fix commit 的 2 份既有用例（未改动） | `bash scripts/verify-3084.sh r4`（内部逐文件 `vitest run --config vitest.config.js <file>`） | `docs/evidence/3084/R4-regression.txt` | 两份文件均 exit 0；`git diff --name-only <fix>^ <fix>` 不含这两份文件 | 改动既有用例以适配本单 → `REGRESSION_UNCHANGED` 变 0；删文件 → `REGRESSION_FILES` 小于 2 |
| R5 | fix commit 的 3 个变更源文件 | `bash scripts/verify-3084.sh r5` | `docs/evidence/3084/R5-eslint.txt` | `eslint` 对 3 个文件 exit 0 且 `no-undef` 计数 0；产物列出 3 个文件路径 | 漏 import → `LINT_NO_UNDEF` 大于 0；只 lint 1 个文件 → 文件计数不足 |

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3084/R1-render-notice.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3084/R2-weapp-artifact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3084/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3084/R4-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3084/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3084/pre-ready-3084.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3084/evidence.json`：`schema_version=1`、`issue=3084`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Input Truth 汇总（source → 断言落点）

| source | 断言行 |
|--------|--------|
| 样式位点源码（2 处） | R1（渲染后内联 style）、R2（产物存活/旧形态消失）、R5（lint） |
| 共享常量 `noticeStyles.mjs`（#3081 提供，本单不改） | R1（四项相等）、R2（产物签名） |
| `docs/spec/ui/ui.md` §2.22 | R3 |
| 既有冒烟用例（2 份，本单不改） | R4 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一实现口径 = 复用 #3081 的 `NOTICE_WARNING`**（`frontend-mobile/src/utils/noticeStyles.mjs`）；两处只 import 并内联使用，**禁止**第二份常量、禁止页面内复制数值、禁止抽共享 React 组件 | Issue「目标口径」+ #3081 D1（同一语义一个 owner）；本单 R1 的 `NO_LOCAL_BASE=0` 作为静态判据 |
| D2 | **归还页显式 `marginTop: 0`**（`{...NOTICE_WARNING, marginTop: 0}`）：该提示是卡片唯一子节点，留白由 `p-4` 提供；不得凭空加 8px 上间距 | Issue「语义差异（对齐方式 / 外边距方向）按各自页面位置保留」+ Architect 裁定 4 |
| D3 | **支付页直接 `style={NOTICE_WARNING}`**，不加 `width` 覆写（原对象无 `width`，与 weapp Checkout 批量位点的 `width:'100%'` 契约无关） | §0 第 1 条 |
| D4 | **`lineHeight` 必须是字符串 `'20px'`**（由共享 base 提供），禁止数字（数字 = 倍数 → 260px 行盒） | AGENTS.md lineHeight 陷阱 |
| D5 | **只用内联 style**，禁止 `text-[13px]` 一类含 `[` 的任意值 Tailwind 类；归还页必须**移除**旧 `text-red-500` class | AGENTS.md weapp 样式禁区（#1831） |
| D6 | **UI static exemption（Owner 复核）**：R2/R3/R5 断言的是构建产物/文档/静态检查（`evidence_type: static`），不适用 `render(` 形状要求；R1/R4 是行为级 `render(` 证据。selector 告警 `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `weapp` / `docs`（非检查模块标签）与 `WARN:CHECK_CAP dropped=…`（`frontend-diag` / `frontend-ui-interaction-check` / `presentation-contract` / `render-smoke-check` / `ux-walkthrough` / `i18n-scan` / `core-doc-check` / `core-update-audit` 等）本单不适用：无新增交互控件、无多 section/locale/export、无新增 i18n 键、无新增 API 路径；已显式登记，不静默忽略 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D7 | **口径权威**：`historical_baseline` = 修前（支付页 `18px` / `#ef4444`；归还页未设字号 / `1.625` / `#ef4444`）；`target_semantics` = 修后（13px / 500 / `20px` / `#C21838`）。只允许 target 进入正向断言，历史基线仅用于 R1 负例自证伪 | 本计划锁定（避免两套口径混用） |
| D8 | **依赖未满足即 HOLD**：#3081 未落地时 `/work` 不得自建常量、不得重复翻转文档口径；按 `dependency_blocked` 走 `holdon`（`deps: #3081`），带 `external:` 语义不适用（同仓依赖，可自动恢复） | AGENTS.md 依赖满足判定 + 本单 §0 第 3 条 |
| D9 | **不写本机状态**：计划中所有路径/行锚点均可由 `git show <ref>:<path>` 复现，不含单机目录、进程或私有脚本 | AGENTS.md「禁止把本机状态写进 Issue/计划」 |

### 11. Out of Scope

- **不改** `frontend-mobile/src/pages/ReturnConfirm.jsx` 的另两处 `text-red-500` 字段提示（`*请填写真实返程物流信息…` / `*请拍摄完整展示…`）：语义是表单必填/操作提示（`text-xs` + `font-normal`），不属「辅助说明文案」族；如需要另立 Issue。
- **不改** 支付页 `#ef4444` 的两处错误态文案（`支付参数缺失，请从订单详情重新进入` / `支付数据不存在`）：语义是错误提示（状态色），不属本族。
- **不改** weapp 担保人提示成对状态色（`#ef4444` / `#16a34a`，`pages-weapp/Checkout.jsx`）：语义是「未满足条件 vs 已满足」，不是辅助说明文案。
- **不做** 全仓 `text-red-500` / `#ef4444` 普查与批量收敛（系统口径治理另立 Issue）。
- **不改** `frontend-mobile/src/utils/noticeStyles.mjs`（#3081 owner）、不改 `scripts/verify-3081.sh`、不改 `checkout-notice-styles-3081.test.jsx`（验收规则不得随实现一起改）。
- **不改** H5 支付页（`frontend-mobile/src/pages/Payment.jsx`）：该端无此位点（文案仅在 weapp 支付页与下单页出现）。
- **不跑** 全量 `npm run smoke` / `go test ./...`（批次门禁由 Gate-Board #2450 承担，见 Gate Scope）；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行一次。
- **真机像素观感**（红字深浅、320 档折行）不作为矩阵行：本单机器无法产生真机证据；若 Owner 需要真机回执，由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3084` 生成 `[Ops-Followup of #3084]`（仅 `waitForConfirm`，无 `status:*`，不进流水线），不得写成本单已完成。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`（1 处内联样式替换 + import）
- `frontend-mobile/src/pages/ReturnConfirm.jsx`（1 处 class → 内联共享 base + `marginTop: 0` + import）
- `docs/spec/ui/ui.md`（§2.22「**样式**」段扩展为三处收敛面）
- `frontend-mobile/scripts/page-smoke/payment-return-notice-3084.test.jsx`（新增：R1 渲染契约 + 修前形态自证伪）
- `scripts/verify-3084.sh`（新增：`r1`–`r5` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/evidence/3084/plan.md`（本计划存档）
- `docs/evidence/3084/R1-render-notice.txt`
- `docs/evidence/3084/R2-weapp-artifact.txt`
- `docs/evidence/3084/R3-docs.txt`
- `docs/evidence/3084/R4-regression.txt`
- `docs/evidence/3084/R5-eslint.txt`
- `docs/evidence/3084/evidence.json`
- `docs/evidence/3084/changed-files.txt`
- `docs/evidence/3084/work-summary.md`
- `docs/evidence/3084/pre-ready-3084.json`

### Foundation Baseline（#3081 基座与合并顺序）

- **前置 Issue：#3081（foundation，必须先落地）**：它提供 `frontend-mobile/src/utils/noticeStyles.mjs` 的 `NOTICE_WARNING`，并已把 `docs/spec/ui/ui.md` §2.22 的口径翻转为共享 base。当前 `origin/develop` 无该文件，`origin/issue-3081` 有（fix commit `d73bf241c`）；该 Issue 本轮为 `status:rejected`（fixreview 中）。
- **前置满足判据（`/work` 开工自检）**：`git cat-file -e <BASE>:frontend-mobile/src/utils/noticeStyles.mjs` 成功，且 `grep -Fq '共用 \`frontend-mobile/src/utils/noticeStyles.mjs\` 的同一 base' docs/spec/ui/ui.md` 成功。
- **基座选择**：`origin/develop` 已含该文件 → 用默认基座；否则 `scripts/worktree-create.sh --project tuneloop --issue 3084 --base origin/issue-3081`（堆叠基座，仅 main/origin/main 被脚本拒绝）。
- **合并顺序**：`#3081 → develop → #3084`。
- **不满足时**：按 `root_cause: dependency_blocked` 走 `scripts/escalation_router.sh` → `status:holdon`（`deps: #3081`），由 `holdon.sh auto` 在 #3081 达到 `status:done|ready` 时恢复；禁止本单自建常量或重复翻转文档口径。

### Dependencies

- #3081

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3084.sh r1`（渲染契约）/ `r2`（weapp 产物）/ `r3`（规格口径）/ `r4`（既有冒烟回归）/ `r5`（ESLint）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3084 --summary-file docs/evidence/3084/work-summary.md --changed-files docs/evidence/3084/changed-files.txt --evidence-file docs/evidence/3084/evidence.json --report docs/evidence/3084/pre-ready-3084.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行一次。
- 前端 lint：`cd frontend-mobile && npx eslint <3 个变更源文件>`（包在 `r5` 内）。

### Workload

- Size: L
- Basis: 5 个交付文件（2 个产品源文件 = 2 个样式位点、1 份核心文档、1 个渲染用例、1 个证据 runner）+ 5 条证据行（含 1 次 weapp 构建，属本单必要证据）；零后端、零 migration、零 API 契约、零 DB、零跨仓依赖；>4 条证据行按 rubric 记 L。
- Confidence: high（两处位点静态可定位；渲染桩、产物探针、verify runner 三条路径均有同仓先例 #3081 / #3073 / #2964；归还页为共享实现，单个渲染站点即覆盖两端）。

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.22「**样式**」段 | 只列下单页（协议提示 + 物流费提示）与归还页位置，未把支付页列为收敛面，未说明归还页使用共享 base | 改为「三处（下单页 / 支付页 / 归还页）共用 `noticeStyles.mjs` 同一 base（13px / 500 / `20px` / `#C21838`），仅对齐与外边距方向不同」+ 三条位点清单（含支付页 `pages-weapp/payment/Payment.jsx`、归还页 `pages/ReturnConfirm.jsx` 的 `marginTop: 0` 说明）+ 「历史形态（`text-red-500` / `#ef4444` / 默认字号 / `18px` 行高）已不再用于上述三处」 | 与实现冲突：修后支付页与归还页均为 13px 品牌红；旧口径未覆盖这两处，会让后续改动按文档回到 `#ef4444`（对比度 3.8:1 不达 AA）。改写时必须保留 #3081 R3 的子串（见 D6/裁定 6） |

*Model: DeepSeek V4.1 Flash 1017*

