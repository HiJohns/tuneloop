## Accepted Plan (Rev 1) — #3073 购物车空态「购物车还是空的 / 去逛逛」未水平居中（weapp）

Issue: #3073 — [Bug] 购物车空态「购物车还是空的 / 去逛逛」未水平居中（weapp）
Checks-Index: v1

> **Architect 裁定摘要（只读核对 `origin/develop` @ `6ed434a57`）**
>
> 1. **Issue 的根因方向成立，但必须说清「哪一层契约缺失」**：`frontend-mobile/src/pages/Cart.jsx:415-422` 的空态容器只有 `flex flex-col items-center`，
>    其两行文案（`:420` / `:421`）**没有任何显式水平对齐契约**（无 `textAlign`、无 `display`、无 `width`）。`items-center` 只约束**子元素盒子**在交叉轴的位置；
>    一旦平台把 `text` 渲染成满宽盒子，盒内文字就按默认 `text-align: left` 贴左 —— 这正是 Issue 描述的「与上方 🛒 图标不居中对齐」。
> 2. **同仓既有实现全部显式钉死，本空态是唯一漏网**（邻居核对）：`Cart.jsx` 员工阻断视图的两行文案显式写了 `textAlign: 'center'`（`:388-389`）；
>    `Checkout.jsx:1137-1140` 用 `flex flex-col items-center` 后再套 `<View className="text-center">` + `Text ... block`；`Checkout.jsx:568/572/576` 直接写 `items-center text-center`；
>    `Messages.jsx:127` 写 `textAlign: 'center'` + `display: 'block'`。`#2735`（同一文件、同一类缺陷）已确立口径：**居中必须落在块级容器/块级盒上，不能只靠内联元素的自对齐**。
> 3. **第二成因（weapp 独有，必须同批修）**：该容器 `w-full` + `px-6` 但**没有 `boxSizing`**。weapp 样式入口只有 `frontend-mobile/src/app.css`（`@tailwind components` + `@tailwind utilities`，**无 `@tailwind base` preflight**），
>    因此 weapp 是 CSS 默认 `content-box` → 边框盒 = `100% + 48px`，整块相对视口中心右移 24px；而 H5 生产走 Vite 入口 `frontend-mobile/src/main.jsx:4` → `src/index.css:12-13` 的 `* { box-sizing: border-box }`。
>    这就是「H5 看起来对、weapp 不对」的第二条平台不对称。AGENTS.md「小程序 CSS 默认值与浏览器差异（#1514）」已把 `width:100% + padding` 记为溢出根因，修法是显式 `boxSizing: 'border-box'`。
> 4. **修法取「钉死显式契约」而非换布局**：不引入新组件、不改文案、不改图标、不改点击行为；只给已有的三个节点补显式样式（容器 `boxSizing`、主文案 `display:block` + `width:100%` + `textAlign:center`、行动链接包一层满宽居中块 + 自身 `display:inline-block` 保住「下划线贴合文字」）。
>    这样在「text 满宽」与「text 贴合内容」两种平台默认下都成立（`width:100%` + `textAlign:center` 对两者等价居中；`inline-block` 让 `border-b` 只画在文字下方）。
> 5. **证据形态**：R1 = jsdom 真实 `render(` + `fireEvent`（含「旧形态必红」负例 + 非空购物车不渲染空态）；R2 = weapp 构建产物探针（`npm run build:weapp` 后对页面编译产物 JS 做锚点窗口断言 + 原生标签 0 + 新增禁区类 0，含探针自证伪）；
>    R3 = `docs/spec/ui/ui.md` §2.7 空态视觉契约；R4 = 既有 4 个 cart 冒烟用例回归（文件未被改动）。真机回执不在本单：本单入口（`去逛逛`）不新增控件，且 weapp 真机核心走查由在跑中的测试计划 Issue 承载（见 Out of Scope）。

### 0. 现状判定（逐条，`origin/develop` @ `6ed434a57`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/Cart.jsx:415` | `<View className="w-full flex flex-col items-center justify-center pt-24 px-6" style={{ gap: 16 }}>`：**无 `boxSizing`** | **本单主缺陷之一**（weapp `content-box` → 边框盒 `100% + 48px`，整块右移 24px） |
| 2 | `frontend-mobile/src/pages/Cart.jsx:420` | 主文案 `Text` 仅 `className="text-zinc-500 text-lg font-medium tracking-wide"`：无 `display` / `width` / `textAlign` | **本单主缺陷之二**（盒内文字按平台默认 `text-align: left`，`items-center` 无法居中字形） |
| 3 | `frontend-mobile/src/pages/Cart.jsx:421` | 行动链接 `Text` 带 `border-b border-blue-600 pb-0.5` + `onClick={handleGoHome}`，无对齐契约 | 文本/下划线/点击**保持**；只补 `display: 'inline-block'` 并包一层满宽居中容器（避免 `border-b` 横贯整行） |
| 4 | `frontend-mobile/src/pages/Cart.jsx:416-419` | 图标容器 `w-48 h-48 ... flex items-center justify-center relative`（🛒 + 右下 🎸 角标） | **保持**（固定 192px 盒，不受文字对齐影响） |
| 5 | `frontend-mobile/src/pages/Cart.jsx:414` | 空态条件 `cartItems.length === 0` | **保持**（空态只应在空车时出现） |
| 6 | `frontend-mobile/src/pages/Cart.jsx:388-389` | 员工阻断视图两行文案已显式 `textAlign: 'center'` | 参照口径（同文件、同类文案，本单不改该视图） |
| 7 | `frontend-mobile/src/pages/Cart.jsx:390-394` | 员工阻断视图「去首页」链接：`borderBottom`，无 `textAlign` | **保持**（属员工阻断视图，#2965 的在跑真机走查覆盖该面；本单不动，见 Out of Scope） |
| 8 | `frontend-mobile/src/app.css:1-2` | `@tailwind components` + `@tailwind utilities`（**无** `@tailwind base`） | weapp 无 preflight → 默认 `content-box`（第 1 条的成因） |
| 9 | `frontend-mobile/src/main.jsx:4` + `src/index.css:12-13` | Vite 入口引入 `index.css`，其中 `* { box-sizing: border-box }` | H5 生产（`Makefile:36` / `Makefile:201` 均走 `npm run build` → Vite）已有 border-box → 无溢出 |
| 10 | `frontend-mobile/src/pages/Cart.jsx:10` | `import { View, Text, Image, Button, ScrollView } from '@tarojs/components'` | 保持：空态只用 Taro 组件，无原生 HTML 标签 |
| 11 | `frontend-mobile/src/pages-weapp/cart/index.tsx` | `export { default } from '../Cart'`（薄壳） | 保持：H5 与 weapp 同一 `.jsx`，本单无新增跨端差异 |
| 12 | `docs/spec/ui/ui.md` §2.7（`:1067-1154`） | 已登记勾选框、胶囊约束、批量删除、已租出标签、身份范围、条目进详情、识别码全文 | **新增**一条空态视觉契约（Core 文档同步） |
| 13 | `frontend-mobile/scripts/page-smoke/` | 已有 4 个 cart 用例：`cart-checkbox-2616` / `cart-header-2616` / `cart-item-nav-2963` / `cart-rented-out-label-2735` | 保持不改，作为 R4 回归面 |
| 14 | `docs/cases/h5-weapp-differences.md` | 空态差异未登记（本单修复方向是**消除**差异，不是登记差异） | 不新增条目（Out of Scope） |

**结论**：本单 = 一个页面块的三处显式样式补齐（容器 `boxSizing` + 主文案块级居中 + 行动链接满宽居中/`inline-block`）+ 一条规格口径 + 可证伪渲染/产物证据；
零后端、零接口、零文案、零新增控件、零跨端分叉。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages/Cart.jsx:414-422`（唯一空态渲染点，`grep -n "cartItems.length === 0" frontend-mobile/src/pages/Cart.jsx` = 1）；
  2. 平台样式入口：weapp = `frontend-mobile/src/app.css`（`:1-2` 只有 components/utilities）；H5 生产 = `frontend-mobile/src/main.jsx:4` → `src/index.css:12-13`（`* { box-sizing: border-box }`）；
  3. 同仓对齐口径：`Cart.jsx:388-389`、`Checkout.jsx:568/572/576`、`Checkout.jsx:1137-1140`、`Messages.jsx:127`，以及 `docs/spec/ui/ui.md` §2.7「已租出覆盖标签」的块级居中条款（#2735）；
  4. 规格权威：`docs/spec/ui/ui.md` §2.7（购物车页契约，`:1067-1154`）；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js` 别名）、`frontend-mobile/scripts/page-smoke/mock-platform.js`、`fixtures.js`、`cart-rented-out-label-2735.test.jsx`（fetch 桩 + `waitFor` + token 输出手法）、`cart-item-nav-2963.test.jsx`（`useLocation` 探针断言路由）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c 'w-full flex flex-col items-center justify-center pt-24 px-6' frontend-mobile/src/pages/Cart.jsx` = 1（修前：无 `boxSizing`）；
  2. `grep -c 'cart-empty-title' frontend-mobile/src/pages/Cart.jsx` = 0（修前：主文案无 testid、无显式对齐）；
  3. `grep -c 'cart-empty' frontend-mobile/src/pages/Cart.jsx` = 0（修前：空态容器无 testid）；
  4. `grep -c '购物车还是空的' frontend-mobile/scripts/page-smoke/*.test.jsx` = 0（修前：无既有用例断言空态 → 无被翻转的断言）；
  5. `test ! -f frontend-mobile/scripts/page-smoke/cart-empty-state-3073.test.jsx`（修前：无用例）；
  6. `test ! -f scripts/verify-3073.sh`（修前：无 runner）；
  7. `grep -c 'box-sizing' frontend-mobile/src/app.css` = 0 且 `grep -c 'box-sizing: border-box' frontend-mobile/src/index.css` ≥ 1（平台不对称成立）。
- **损坏输入拒绝规则（负例设计的依据）**
  1. 空态必须在 `cartItems.length === 0` 时渲染，非空购物车**不得**出现 `data-testid="cart-empty"`（负例 R1-4）；
  2. 主文案/行动链接文案逐字不变（`购物车还是空的` / `去逛逛`），任何改文案的实现都判红；
  3. `去逛逛` 点击必须仍走 `handleGoHome` → `nav('/')`（不得因包一层容器丢事件）；
  4. 行动链接 `border-b`（`borderBottomStyle: solid` + 非 0 宽度）必须保留（不得为居中而删下划线）；
  5. 员工身份（`isStaffRole()` 真）只渲染阻断视图，本单不得把空态泄漏到员工视图（R1 的 staff 分支负例）。
- **工具盲区（登记）**
  1. **jsdom 不做布局**：无法证明像素级居中。R1 断言的是**显式对齐契约**（`display` / `width` / `textAlign` / `boxSizing` / `inline-block`）与交互行为，不是几何位置；几何由 R2 的 weapp 产物探针 + `docs/spec/ui/ui.md` 口径共同钉住。
  2. **weapp 产物模板化**：`dist-weapp/pages-weapp/cart/index.wxml` 只有一行 `<import src="../../base.wxml"/><template is="taro_tmpl" …/>`，静态标记不在 wxml 里；探针必须落在编译产物 JS（`dist-weapp/pages-weapp/cart/index.js`），且用**锚点 + 窗口截断**，禁止整文件 grep（#2735 r2 教训：同文件页头标题也含 `textAlign:center`，整文件 grep 恒真）。
  3. `npm run build:weapp` 需 Node 22（`frontend-mobile/.nvmrc`/AGENTS.md），且必须 `rm -rf dist-weapp node_modules/.cache` 后重建，否则命中旧缓存（Taro v4 filesystem cache）。
  4. `process.stdout.write` 的 token 行可能被 vitest reporter 加前缀/缩进 → runner 采集 token 时用「任意非空行内出现 `TOKEN=VALUE`」匹配，不锚定行首。
  5. 真机像素观感无法在本单机器内证明（见 Out of Scope：真机回执走在跑中的测试计划）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 空态三元素（图标 / 主文案 / 行动链接）的水平对齐 | 仅靠 `items-center`，无显式对齐契约；weapp 依赖平台默认盒模型 | **钉死**：主文案 `display:block` + `width:100%` + `textAlign:center`；行动链接满宽居中容器 + `inline-block` | Issue 期望 + §0 第 1/2 条 |
| F2 | 空态容器宽度 | `w-full` + `px-6` 无 `boxSizing` → weapp 溢出 48px | **钉死**：`boxSizing: 'border-box'` | AGENTS.md #1514；§0 第 8/9 条 |
| F3 | 空态文案与链接文案 | 「购物车还是空的」/「去逛逛」 | **逐字保持** | Issue 期望（只改对齐） |
| F4 | `去逛逛` 的行为 | `onClick={handleGoHome}` → `nav('/')` | **保持**（包一层容器后仍必须触发） | §0 第 3 条 |
| F5 | 行动链接下划线 | `border-b border-blue-600 pb-0.5`（贴合文字） | **保持视觉**（`inline-block` 让下划线仍只画在文字下方，不得变成横贯整行） | Issue 期望「三者对齐」而非改样式 |
| F6 | 图标块（🛒 + 🎸 角标，192×192） | `items-center` 居中 | **保持不变** | §0 第 4 条 |
| F7 | 空态显示条件 | `cartItems.length === 0` | **保持** | §0 第 5 条 |
| F8 | 员工阻断视图（`cart-staff-blocked`） | 两行文案已 `textAlign:center`；「去首页」链接无对齐契约 | **不动**（属 #2965 面，在跑真机走查覆盖） | §0 第 6/7 条 + Out of Scope |
| F9 | H5 侧观感 | 已有 preflight（border-box）；`Text` → `span` | **不变**（新增样式在 H5 上等价/中性：块级居中把已居中的结果显式化） | §0 第 9 条 |

- **被翻转的既有断言：无。** `grep -rn '购物车还是空的\|cart-empty' frontend-mobile/scripts/page-smoke/` → 0 命中；`grep -rn 'cart-empty' frontend-mobile/src/` → 0 命中（仅本次新增 testid）。既有 4 个 cart 用例（`cart-checkbox-2616` / `cart-header-2616` / `cart-item-nav-2963` / `cart-rented-out-label-2735`）不含空态断言，本单不改这 4 个文件，由 R4 证明未回归。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/Cart.jsx:415` 空态容器**：加 `data-testid="cart-empty"`，`style` 由 `{ gap: 16 }` 改为 `{ gap: 16, boxSizing: 'border-box' }`。验证：R1（`boxSizing === 'border-box'`）+ R2（产物锚点窗口含 `boxSizing:"border-box"`）。

**B2 `Cart.jsx:420` 主文案**：加 `data-testid="cart-empty-title"` 与 `style={{ display: 'block', width: '100%', textAlign: 'center' }}`；`className`（`text-zinc-500 text-lg font-medium tracking-wide`）与文案**逐字不变**。验证：R1（三个样式值）+ R2（锚点窗口含三者）。

**B3 `Cart.jsx:421` 行动链接**：外包 `<View data-testid="cart-empty-action" style={{ width: '100%', textAlign: 'center' }}>`；`Text` 增加 `style={{ display: 'inline-block' }}`，保留 `className`（含 `border-b border-blue-600 pb-0.5`）、文案、`onClick={handleGoHome}`。验证：R1（容器 `width:100%` + `textAlign:center`、链接 `display:inline-block` + `borderBottomStyle !== 'none'`；`fireEvent.click` 后路由为 `/`）+ R2（锚点窗口）。

**B4 `docs/spec/ui/ui.md` §2.7（`:1154` 之后、`### 2.8` 之前）新增空态视觉契约条目**：
`- **空购物车视觉规范**（#3073，用户可见契约；H5 与 weapp 同源，frontend-mobile/src/pages/Cart.jsx）：图标块、主文案「购物车还是空的」、行动链接「去逛逛」三者**水平同轴居中**；容器 `boxSizing: border-box`（weapp 无 preflight，`width:100%` + 横向 padding 必须按 border-box 计算）；主文案为块级盒（`display:block` + `width:100%` + `textAlign:center`），**不得**只依赖父容器 `items-center`；行动链接外层为满宽居中块、自身 `inline-block` 以保留下划线贴合文字；文案、图标、点击行为不变。`
验证：R3。

**B5 新增 `frontend-mobile/scripts/page-smoke/cart-empty-state-3073.test.jsx`**（jsdom 真实 `render(` + `@testing-library`）：
- 夹具：`beforeEach` 设顾客 token（`customerToken()`，沿用 `mock-platform.js`）、**不写** `cart_user-1` 键（空车）、`installFetchMock()`；`afterEach` `cleanup()` + `vi.unstubAllGlobals()`；
- R1-1 空车渲染：`waitFor` 出现 `[data-testid="cart-empty"]`；断言主文案叶子节点文本 = `购物车还是空的`，其 `style.display === 'block'`、`style.width === '100%'`、`style.textAlign === 'center'`；容器 `style.boxSizing === 'border-box'`；输出 `CART_EMPTY_PRESENT=1` / `CART_EMPTY_TITLE_BLOCK=1` / `CART_EMPTY_TITLE_CENTER=1` / `CART_EMPTY_BOX_SIZING=1`；
- R1-2 行动链接：`[data-testid="cart-empty-action"]` 的 `style.width === '100%'` 且 `style.textAlign === 'center'`；其内文案叶子 = `去逛逛`，`style.display === 'inline-block'`，`style.borderBottomStyle === 'solid'` 且 `borderBottomWidth !== '0px'`；输出 `CART_EMPTY_ACTION_CENTER=1` / `CART_EMPTY_LINK_UNDERLINE=1`；
- R1-3 点击行为：复刻 `cart-item-nav-2963.test.jsx` 的 `useLocation` 探针路由，`fireEvent.click(去逛逛)` 后探针 pathname = `/`；输出 `CART_EMPTY_GO_SHOP_NAV=1`；
- R1-4 负例（非空购物车）：`seedCart([fixtures.cartItem])` 后 `[data-testid="cart-empty"]` 数量 = 0；输出 `CART_EMPTY_HIDDEN_WHEN_NONEMPTY=1`；
- R1-5 负例（旧形态可证伪）：渲染与 `Cart.jsx:420` 修前等价的 `<Text className="text-zinc-500 text-lg font-medium tracking-wide">购物车还是空的</Text>`，断言其 `display !== 'block'` 且 `textAlign !== 'center'`（即 R1-1 的守卫在旧形态上判红）；输出 `CART_EMPTY_NAIVE_RED=1`。
验证：R1。

**B6 新增 `scripts/verify-3073.sh`**：`r1`–`r4` 四个子命令，`source scripts/verify-lib.sh`，产物首行 `verify_lib_provenance 3073`、末行由 `verify_lib_finish 3073` 输出 `RESULT:`；`r1` 跑 vitest 单文件并采 token；`r2` 重建 `dist-weapp` 后做产物探针（含探针自证伪）；`r3` 静态断言 ui.md 新条目；`r4` 跑既有 4 个 cart 用例并断言这 4 个文件未被修改（`git diff --name-only "$FIX_SHA^" "$FIX_SHA"`）。验证：R1–R4 各自产物。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 空态三元素显式居中契约 + 点击行为 + 两处负例（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-empty-state-3073.test.jsx` | `bash scripts/verify-3073.sh r1` | 顾客 token + 空车（未写 `cart_user-1`）；对照夹具：非空车 1 件、旧形态组件 | H5/weapp 共用 `.jsx`（jsdom 渲染，`@tarojs/components` → `taro-shim`） | `CART_EMPTY_PRESENT=1`、`CART_EMPTY_TITLE_BLOCK=1`、`CART_EMPTY_TITLE_CENTER=1`、`CART_EMPTY_BOX_SIZING=1`、`CART_EMPTY_ACTION_CENTER=1`、`CART_EMPTY_LINK_UNDERLINE=1`、`CART_EMPTY_GO_SHOP_NAV=1`、`CART_EMPTY_HIDDEN_WHEN_NONEMPTY=1`、`CART_EMPTY_NAIVE_RED=1`、`VITEST_EXIT=0` | R1（`docs/evidence/3073/R1-render-center.txt`） |
| R2 weapp 构建产物探针：三处显式样式存活、旧形态消失、原生标签 0、新增禁区类 0（探针自证伪） | `frontend-mobile/src/pages/Cart.jsx`、`dist-weapp` 的 cart 页面编译产物 | `bash scripts/verify-3073.sh r2` | `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`；锚点窗口断言 | weapp | `WEAPP_BUILD_EXIT=0`、`PRODUCT_EMPTY_TITLE_CENTER=1`、`PRODUCT_EMPTY_TITLE_BLOCK=1`、`PRODUCT_EMPTY_ACTION_CENTER=1`、`PRODUCT_EMPTY_BOX_SIZING=1`、`PROBE_SELFTEST_OLD_FORM=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0` | R2（`docs/evidence/3073/R2-weapp-artifact.txt`） |
| R3 规格口径：空态居中契约（块级、border-box、链接 `inline-block` 保下划线、文案与点击不变） | `docs/spec/ui/ui.md` | `bash scripts/verify-3073.sh r3` | 修后文档 §2.7 | 文档（`evidence_type: static`） | `DOCS_EXIT=0`、`UI_CART_EMPTY_SPEC=1`、`UI_CART_EMPTY_CENTER=1`、`UI_CART_EMPTY_PARITY=1` | R3（`docs/evidence/3073/R3-docs.txt`） |
| R4 既有 cart 冒烟回归：4 个用例全绿且文件未被改动 | `frontend-mobile/scripts/page-smoke/` 下既有 4 个 cart 用例（`cart-checkbox-2616` / `cart-header-2616` / `cart-item-nav-2963` / `cart-rented-out-label-2735`，均为既有 test 文件，本单不修改） | `bash scripts/verify-3073.sh r4` | 修后 HEAD；同一 vitest 配置 | H5（jsdom 渲染） | `CART_REGRESSION_FILES=4`、`CART_REGRESSION_EXIT=0`、`CART_REGRESSION_UNCHANGED=1` | R4（`docs/evidence/3073/R4-cart-regression.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3073.sh r1 > docs/evidence/3073/R1-render-center.txt` | `docs/evidence/3073/R1-render-center.txt` | exit 0；首行 provenance；含 `VITEST_EXIT=0`、`CART_EMPTY_PRESENT=1`、`CART_EMPTY_TITLE_BLOCK=1`、`CART_EMPTY_TITLE_CENTER=1`、`CART_EMPTY_BOX_SIZING=1`、`CART_EMPTY_ACTION_CENTER=1`、`CART_EMPTY_LINK_UNDERLINE=1`、`CART_EMPTY_GO_SHOP_NAV=1`、`CART_EMPTY_HIDDEN_WHEN_NONEMPTY=1`、`CART_EMPTY_NAIVE_RED=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 主文案只留 `items-center`（不给 `display`/`width`/`textAlign`）→ `CART_EMPTY_TITLE_BLOCK` / `CART_EMPTY_TITLE_CENTER` 变 0；容器去掉 `boxSizing` → `CART_EMPTY_BOX_SIZING` 变 0；链接删 `inline-block` 或删 `border-b` → `CART_EMPTY_LINK_UNDERLINE` 变 0；包一层容器后丢 `onClick` → `CART_EMPTY_GO_SHOP_NAV` 变 0；空态条件放宽 → `CART_EMPTY_HIDDEN_WHEN_NONEMPTY` 变 0；旧形态被误判为居中 → `CART_EMPTY_NAIVE_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3073.sh r2 > docs/evidence/3073/R2-weapp-artifact.txt` | `docs/evidence/3073/R2-weapp-artifact.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`PRODUCT_EMPTY_TITLE_CENTER=1`、`PRODUCT_EMPTY_TITLE_BLOCK=1`、`PRODUCT_EMPTY_ACTION_CENTER=1`、`PRODUCT_EMPTY_BOX_SIZING=1`、`PROBE_SELFTEST_OLD_FORM=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | `build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；样式未进产物（例如写成 `#ifdef` 分支）→ 对应 `PRODUCT_*` 变 0；探针窗内旧形态也可命中 → `PROBE_SELFTEST_OLD_FORM` 变 0（探针不可证伪）；新增原生 `div`/`span` 等标签 → `NATIVE_HTML_TAGS` 大于 0；新增任意禁区类（`space-y` / `w-1/2` / `text-[10px]` / `hover:` / `bg-zinc-50/80` 等）→ `FORBIDDEN_CLASS_ADDED` 大于 0 | dev |
| R3 | `bash scripts/verify-3073.sh r3 > docs/evidence/3073/R3-docs.txt` | `docs/evidence/3073/R3-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`UI_CART_EMPTY_SPEC=1`、`UI_CART_EMPTY_CENTER=1`、`UI_CART_EMPTY_PARITY=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | ui.md §2.7 未加空态条目 → `UI_CART_EMPTY_SPEC` 变 0；未写块级/doc 级居中口径（`display:block` + `textAlign:center`）→ `UI_CART_EMPTY_CENTER` 变 0；未写 H5/weapp 同源或未写 `boxSizing` → `UI_CART_EMPTY_PARITY` 变 0 | dev |
| R4 | `bash scripts/verify-3073.sh r4 > docs/evidence/3073/R4-cart-regression.txt` | `docs/evidence/3073/R4-cart-regression.txt` | exit 0；首行 provenance；含 `CART_REGRESSION_FILES=4`、`CART_REGRESSION_EXIT=0`、`CART_REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一带内用例失败 → `CART_REGRESSION_EXIT` 非 0；改了既有 4 个用例之一 → `CART_REGRESSION_UNCHANGED` 变 0；删掉某个用例文件 → `CART_REGRESSION_FILES` 小于 4 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`；`cart_user-1` **不存在**（空车）；`installFetchMock()`；对照：`cart_user-1 = {items:[fixtures.cartItem]}`；负例组件 = 修前 `Text` 形态 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/cart-empty-state-3073.test.jsx --reporter=verbose`（包装于 `scripts/verify-3073.sh r1`） | `docs/evidence/3073/R1-render-center.txt` | 空态存在；主文案叶子文本 `购物车还是空的` 且 `display=block` / `width=100%` / `textAlign=center`；容器 `boxSizing=border-box`；行动容器 `width=100%` / `textAlign=center`；链接叶子 `去逛逛` 且 `display=inline-block` / `borderBottomStyle=solid` / 宽度非 0；点击后探针路由 `/`；非空车无空态；旧形态 `display !== block` 且 `textAlign !== center` | 回退到修前主文案形态 → `CART_EMPTY_TITLE_BLOCK`、`CART_EMPTY_TITLE_CENTER`、`CART_EMPTY_NAIVE_RED` 三项失配；删 `onClick` → `CART_EMPTY_GO_SHOP_NAV` 变 0 |
| R2 | fix commit 的 `Cart.jsx` + `rm -rf dist-weapp` 后重建的产物（页面编译产物 JS） | `cd frontend-mobile && npm run build:weapp`（Node 22）后由 `scripts/verify-3073.sh r2` 做锚点窗口探针 | `docs/evidence/3073/R2-weapp-artifact.txt` | 锚点 `cart-empty-title` 窗口内同时出现 `display:"block"`、`width:"100%"`、`textAlign:"center"`；锚点 `cart-empty-action` 窗口内出现 `textAlign:"center"`；锚点 `cart-empty`（精确带收尾引号）窗口内出现 `boxSizing:"border-box"`；wxml 内原生 HTML 标签 0；diff 新增禁区类 0；探针自证伪：把同一窗口裁到修前形态时不满足上述任一断言 | 用整文件 grep 代替锚点窗口 → 探针自证伪项判红（页头标题已含 `textAlign:"center"`，恒真）；样式未进产物 → 对应 `PRODUCT_*` 变 0 |
| R3 | 修后 `docs/spec/ui/ui.md` §2.7 | `bash scripts/verify-3073.sh r3` | `docs/evidence/3073/R3-docs.txt` | §2.7 含「空购物车视觉规范（#3073」条目；含「同轴居中」+ `boxSizing` / `border-box`；含块级口径（`display:block` + `textAlign:center`）；含 `inline-block` 保下划线；含「H5 与 weapp 同源」与「文案/点击不变」 | 删掉居中条款 → `UI_CART_EMPTY_CENTER` 变 0；删掉同源/`border-box` 表述 → `UI_CART_EMPTY_PARITY` 变 0 |
| R4 | fix commit 的 4 个既有 cart 用例（未改动） | `cd frontend-mobile && npx vitest run --config vitest.config.js` 指定 4 个文件（包装于 `scripts/verify-3073.sh r4`） | `docs/evidence/3073/R4-cart-regression.txt` | 4 个文件均退出 0；`git diff --name-only "$FIX_SHA^" "$FIX_SHA"` 不含这 4 个文件 | 改动其中任一文件以适配本单 → `CART_REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改） |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3073`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3073` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：居中契约与点击行为只由 R1（jsdom `render(` + `fireEvent`）承担；weapp 产物存活只由 R2 承担；规格口径只由 R3 承担；回归只由 R4 承担。禁止用「构建通过」「源码里 grep 到 `textAlign`」替代 R1/R2。
- **用户面语义**：R1/R2 的断言对象是用户可见文案（`购物车还是空的` / `去逛逛`）与其盒级对齐契约，不是 `className` 拼写。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3073/R1-render-center.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3073/R2-weapp-artifact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3073/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3073/R4-cart-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3073/pre-ready-3073.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3073/evidence.json`：`schema_version=1`、`issue=3073`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `useLocation` 探针（空态正向 / 非空负例 / 旧形态自证伪） |
| R2 | static | weapp 构建产物锚点窗口探针（非 `render(`；由 Decision Lock D7 的 UI static exemption 承接） |
| R3 | static | 文档口径静态断言（非 UI 行） |
| R4 | render | 既有 4 个 jsdom 渲染用例回归 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一对齐契约**：空态三元素的水平居中由「块级盒 + `width:100%` + `textAlign:center`」表达；父容器 `items-center` 只作为兜底，**不得**作为唯一手段 | Architect（单一判定：居中必须显式，不依赖平台 `text` 默认盒模型） |
| D2 | **行动链接保留下划线贴合文字**：外层满宽块负责居中（`textAlign:center`），链接自身 `display:inline-block` 负责贴合；**禁止**用「给链接加 `width:100%` + `textAlign:center`」的做法（会让 `border-b` 横贯整行，视觉回归） | Issue 期望「三者对齐」+ F5 |
| D3 | **容器必须 `boxSizing: 'border-box'`**：weapp 无 Tailwind preflight，`w-full` + `px-6` 按 `content-box` 会溢出 48px；显式写在容器上，不依赖全局 reset | AGENTS.md #1514；§0 第 8/9 条 |
| D4 | **不改文案、不改图标、不改点击目标、不加新控件、不引入新组件文件**：本单是样式契约补齐，页面结构保持 | 最小变更 + Issue 期望 |
| D5 | **不动员工阻断视图（`cart-staff-blocked`）与其「去首页」链接**：该面属 #2965 的契约，且在跑中的 weapp 真机核心走查会覆盖；本单若改会扩大 #2965 的验收面 | §0 第 6/7 条 + Out of Scope |
| D6 | **不跑全量套件**：本单只跑 R1/R2/R3/R4 行级命令；`go build ./...` 本地编译冒烟；`go test ./...`、`npm run smoke` 全量与 `build:weapp` 之外的批次门禁由 Gate-Board #2450 承担（`build:weapp` 本身是 R2 的证据来源，属本单必要命令） | #2651 吞吐规则；R2 的必要性见 §0 第 11 条（薄壳共用） |
| D7 | **UI static exemption**：R2/R3 的断言对象是构建产物/文档（`evidence_type: static`），不适用 `render(` 形状要求；本豁免由 Architect 在计划中显式给出（Owner 复核）。R1 仍是唯一的行为级 `render(` 证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D8 | `historical_baseline` = 修前「仅 `items-center` + 无 `boxSizing`」；`target_semantics` = 修后「显式块级居中 + `border-box`」。本单**只允许** target 口径进入断言；历史基线仅用于负例自证伪 | 本计划锁定（避免两套口径混用） |
| D9 | selector 输出 `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `mobile` / `weapp` 与 `WARN:CHECK_CAP dropped=...`：前四者为 GitHub 分类/自定义标签，不映射任何检查模块；`CHECK_CAP` 丢弃项（`diag-feasibility` / `fn-contract-check` / `frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough`）本单不适用（无新增交互组件、无富文本、无多语言新增、无 presentation contract 扩展），已在此显式登记，不静默忽略 | `scripts/select-checks.sh` 输出 |
| D10 | 真机像素观感不在本单证据面内：本单入口（`去逛逛`）不新增控件，点击行为由 R1 的 `fireEvent` 断言；weapp 真机回执走**在跑中的** weapp 真机核心测试计划 Issue（Out of Scope 已写明），本单不新开跟踪 Issue | §0 第 11 条 + Architect 裁定第 5 条 |

### 11. Out of Scope

- 不改 `Cart.jsx` 员工阻断视图（`cart-staff-blocked`，`:383-396`）及其「去首页」链接的样式：该面契约属 #2965，且已列入在跑中的 weapp 真机核心测试计划 Issue 的待回执清单；本单若同批改动会把两条契约耦合。
- 不改图标块内部结构（🛒 `text-9xl` / 🎸 `absolute bottom-6 right-8`）、不改 `<ScrollView>` 容器、不改页面根 `<View>` 的 `container h-screen` 组合。
- 不做全仓 `w-full` + `px-*` 的 `box-sizing` 普查与批量内联（系统性口径归 AGENTS.md #1514 记录的既有治理路径；本单只在缺陷容器上落地）。
- 不改 `docs/cases/h5-weapp-differences.md`：本单方向是**消除** H5/weapp 差异（两端同一 `.jsx`、同一显式契约），不是登记一条新的可接受差异。
- 不加 i18n 键：文案已存在且逐字不变（本仓移动端文案当前为内联中文，未走 i18n 抽取，本单不引入第二种口径）。
- 不做真机截图回执：真机像素观感无法在本单机器内产生，回执通道见 D10（在跑中的 weapp 真机核心测试计划 Issue），不另开跟踪 Issue。
- 不跑 `go test ./...` / 全量 `npm run smoke`（批次门禁 #2450，D6）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages/Cart.jsx`（B1 容器 `boxSizing` + `data-testid`；B2 主文案块级居中；B3 行动链接满宽居中容器 + `inline-block`）
- `frontend-mobile/scripts/page-smoke/cart-empty-state-3073.test.jsx`（新增：R1 空态契约 / 点击行为 / 非空负例 / 旧形态自证伪）
- `scripts/verify-3073.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§2.7 新增「空购物车视觉规范（#3073）」条目）
- `docs/evidence/3073/plan.md`（本计划存档）
- `docs/evidence/3073/R1-render-center.txt`
- `docs/evidence/3073/R2-weapp-artifact.txt`
- `docs/evidence/3073/R3-docs.txt`
- `docs/evidence/3073/R4-cart-regression.txt`
- `docs/evidence/3073/evidence.json`
- `docs/evidence/3073/changed-files.txt`
- `docs/evidence/3073/work-summary.md`
- `docs/evidence/3073/pre-ready-3073.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3073.sh r1`（jsdom 渲染契约）/ `r2`（weapp 产物探针）/ `r3`（规格口径）/ `r4`（cart 冒烟回归）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3073 --summary-file docs/evidence/3073/work-summary.md --changed-files docs/evidence/3073/changed-files.txt --evidence-file docs/evidence/3073/evidence.json --report docs/evidence/3073/pre-ready-3073.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D6）；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行。

### Workload

- Size: M
- Basis: 4 个交付文件（1 个产品文件 `Cart.jsx`、1 个新增渲染用例、1 个证据 runner、1 份核心文档 `ui.md`）+ 4 条证据行（含 1 次 weapp 构建）；无后端、无 migration、无 API 契约、无跨仓依赖
- Confidence: high（缺陷可静态定位到单个块的三处样式缺失；平台不对称已由 `app.css` / `index.css` 入口与 Makefile 构建路径确证；测试桩与探针手法均有同仓先例 #2735 / #2963）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.7 购物车页契约（`:1067-1154`） | 已登记勾选框（#2616）、胶囊约束（#2616）、批量删除（#2042）、已租出标签居中（#2735）、身份范围（#2962）、条目进详情（#2963）、识别码全文（#2963）；**未登记空购物态** | 新增「空购物车视觉规范（#3073）」条目：三元素水平同轴居中；容器 `boxSizing: border-box`；主文案块级（`display:block` + `width:100%` + `textAlign:center`）且不得只依赖 `items-center`；行动链接满宽居中块 + `inline-block` 保留下划线；文案/图标/点击不变；H5 与 weapp 同源 | 页面契约缺该口径 → 实现只写 `items-center` 时，weapp 上文字按平台默认贴左、容器因无 preflight 溢出，且下次改动无据可依 |

*Model: DeepSeek V4.1 Flash 1017*

