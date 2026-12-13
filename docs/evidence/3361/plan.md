## Accepted Plan (Rev 1) — #3361 购物车条目租期步进器：3 位数天数（100–365）单行可读

Issue: #3361 — [Follow-up] 购物车条目左列租期步进器固定 width:80（左右
Checks-Index: v1
Tags: bug, code:jsx, scope:mobile, ui-layout

> **Architect 裁定摘要（只读核对 `origin/develop` @ `b62b3356d`，#3359 已合入）**
>
> 1. **Issue 现象成立，且是算术事实而非观感差异**：`frontend-mobile/src/pages/Cart.jsx:566-600` 的步进器
>    盒 `width: 80` + 左右各 `1px` 边框（`border-box`）→ 内容宽 `78`；左右热区各 `width: 26` → 中间值区
>    只剩 **`26px`**（`:581` / `:594` 两个热区）。标签 `{days}天`（`:588`，`fontSize: 11`、`fontWeight: 900`）
>    在 3 位数时按「数字 0.6em + CJK 1em」保守上界 = `3×6.6 + 11 = 30.8px` → 值区缺口 `4.8px`。
>    值区容器 `flex: '1 1 0%' + minWidth: 0`（`:587`）**允许收缩**，因此超宽不会横向溢出，而是被压成两行
>    （`Text` 无 `nowrap`），再撑破 `height: 30` 的盒（内容高 28）。
> 2. **修复口径三选一，本计划锁定「热区微调 + 显式单行」**（Issue 提议的三选一由 Architect 定夺）：
>    热区 `26 → 22`，值区 `26 → 34px`（`80 − 2×1 − 2×22`），标签加 `whiteSpace: 'nowrap'` +
>    `lineHeight: '28px'`（像素字符串，避免 AGENTS.md 的「数字 = 倍数」陷阱）+ 值区 `overflow: 'hidden'`。
>    不选「字号降级」（3 位数降到 `9px` 时 `3×5.4+9 = 25.2 < 26` 只剩 0.8px 余量，换机型即复现，
>    且 30 天与 365 天字号不一致）；不选「加宽左列」（会再次压缩识别码，与 `#3359` Decision Lock D2 冲突）。
> 3. **Issue 提议的 `getClientRects().length === 1` 断言在本仓不可实现**：page-smoke 跑的是 `vitest` +
>    `environment: 'jsdom'`（`frontend-mobile/vitest.config.js`），jsdom 无排版引擎，`getClientRects()` 恒为空列表、
>    `offsetWidth/offsetHeight` 恒为 0。改用**同等确定性的替代证据**：真实 `render(` 后从 DOM 内联样式读出
>    盒几何（`width` / `borderWidth` / 两个热区 `width`）算值区宽度，并用同一文件内的字体度量模型
>    （数字 0.6em、CJK 1em、+2px 安全边距）判定「最宽标签是否放得下」；单行性由 `whiteSpace: 'nowrap'`
>    的 DOM 属性直接断言。该替代登记在 Decision Lock D2（jsdom 盲区）与 D5（static exemption）。
> 4. **H5 与 weapp 同源，零跨端分叉**：`frontend-mobile/src/pages-weapp/cart/index.tsx` 是薄壳
>    （`export { default } from '../../pages/Cart'`），本单只改 `Cart.jsx`，不新增 `pages-weapp` 实现、
>    不新增原生 HTML 标签、不新增 Tailwind 类（全部走内联 `style`）。
> 5. **证据形态**：R1 = jsdom 真实 `render(` + `fireEvent`（3 位数渲染 / 几何 / 单行 / 100 边界 / 365 夹紧 /
>    全范围 1..365 适配 / 修前几何自证伪）；R2 = weapp 构建产物锚点窗口探针（nowrap、热区 22、原生标签 0、
>    新增禁区类 0、修前不可命中）；R3 = `docs/spec/ui/ui.md` §2.7 口径；R4 = 9 个既有 cart 冒烟用例回归 +
>    ESLint + 单实现扫描。真机像素观感不在本单证据面内（Out of Scope）。

### 0. 现状判定（逐条，`origin/develop` @ `b62b3356d`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/Cart.jsx:571-575` | 步进器盒 `width: 80`、`height: 30`、`boxSizing: 'border-box'`、`borderWidth: 1`、`borderStyle: 'solid'` | 保持：盒宽/盒高/边框口径不变（`#3359` D2 锁定左列 80） |
| 2 | `frontend-mobile/src/pages/Cart.jsx:581`、`:594` | 左右热区各 `width: 26`、`height: 28` | **本单主缺陷的一半**：两热区吃掉 `52px`，值区只剩 `26px` |
| 3 | `frontend-mobile/src/pages/Cart.jsx:587` | 值区容器 `flex: '1 1 0%'`、`minWidth: 0`、`textAlign: 'center'` | **本单主缺陷的另一半**：`minWidth: 0` 允许压缩，超宽即折行而非溢出 |
| 4 | `frontend-mobile/src/pages/Cart.jsx:588` | `Text`（`data-testid="cart-days-value"`）`fontSize: 11`、`fontWeight: 900`，内容 `{days}天`，无 `whiteSpace` / `lineHeight` | **需加** `whiteSpace: 'nowrap'` + `lineHeight: '28px'`（像素字符串） |
| 5 | `frontend-mobile/src/pages/Cart.jsx:266-272` | `adjustRentDays(itemId, delta)`：`Math.max(1, Math.min(365, ...))` | 保持（`1..365` 夹紧不变，本单不改取值范围） |
| 6 | `frontend-mobile/src/pages/Cart.jsx:511` | `const days = item.rent_qty \|\| item.days \|\| 30` | 保持（取值来源不变） |
| 7 | `frontend-mobile/src/pages-weapp/cart/index.tsx` | 薄壳 `export { default } from '../../pages/Cart'` | 保持：H5/weapp 同源，本单无跨端分叉 |
| 8 | `docs/spec/ui/ui.md:1209` | 「左/右热区各 `26×28`，中间显示 `{days}天`」 | **改写**为 `22×28` + 值区 `34px` + 单行口径 + 最宽标签适配规则 |
| 9 | `frontend-mobile/scripts/page-smoke/cart-item-layout-3359.test.jsx` | R1-5 只覆盖 `30 → 31 → 30`；R1-1 断言 `days.style.width === '80px'`、`boxSizing`、`borderStyle` | **逐字不改**（本单不碰父单冻结合同；其断言在修后仍成立，由 R4 证明） |
| 10 | `frontend-mobile/scripts/page-smoke/` 其余 8 个 cart 用例 | `cart-checkbox-2616` / `cart-didshow-rented-3109` / `cart-empty-state-3073` / `cart-header-2616` / `cart-item-nav-2963` / `cart-rented-out-label-2735` / `cart-reshow-h5-3109` / `staff-cart-2962` | 逐字不改，由 R4 证明未回归（含员工阻断视图） |

**结论**：本单 = 一个控件内部的两处几何常量（热区 26→22）+ 两个显式样式属性（`nowrap` / `lineHeight`）
+ 一条规格口径 + 一个新证据用例（不改父单用例）+ 可证伪的几何/产物证据。零后端、零接口、零新增接口调用、
零跨端分叉、零文案改写（`{days}天` 逐字不变）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面（唯一实现点）：`frontend-mobile/src/pages/Cart.jsx` 的 `cart-item-days` 块（`:566-600`）。
  2. 规格权威：`docs/spec/ui/ui.md` §2.7「购物车页」条目布局契约（`:1208-1214`），其中 `:1209` 是租期步进器口径。
  3. 跨端同一源：`frontend-mobile/src/pages-weapp/cart/index.tsx`（薄壳）+ `frontend-mobile/src/pages/cart/index.tsx`（H5 薄壳）。
  4. 测试基线：`frontend-mobile/vitest.config.js`（`environment: 'jsdom'`，`@tarojs/components` → `src/taro-shim.js`）、
     `frontend-mobile/scripts/page-smoke/setup.js`（全局 `installFetchMock` + 顾客 token 工具）、
     `fixtures.cartItem`（`instrument_id=inst-1`、`rent_qty=30`、`stock_status=available`）、
     `cart-item-layout-3359.test.jsx`（同款 `render(` + `fireEvent` + `data-testid` 手法）。
  5. 证据 runner 约定（`#3046`）：`scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`），
     token 唯一来源是本计划 `### Evidence Contract`；`scripts/verify-3361.sh` 必须 source 该库（`scripts/tests/test_verify_runners_use_lib.sh` 约束）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c "width: 26, height: 28" frontend-mobile/src/pages/Cart.jsx` = 2（左右两个热区，修前）；
  2. `grep -c 'data-testid="cart-item-days"' frontend-mobile/src/pages/Cart.jsx` = 1；
  3. `grep -c 'data-testid="cart-days-value"' frontend-mobile/src/pages/Cart.jsx` = 1；
  4. `grep -oE '.{0,400}cart-days-value.{0,120}' frontend-mobile/src/pages/Cart.jsx | grep -c nowrap` = 0（修前值区无单行锁）；
  5. `grep -c 'adjustRentDays' frontend-mobile/src/pages/Cart.jsx` = 3（定义 + 两处调用）；
  6. `grep -c "26×28" docs/spec/ui/ui.md` = 1（修前规格口径）；
  7. `test ! -f frontend-mobile/scripts/page-smoke/cart-days-3digit-3361.test.jsx` 且 `test ! -f scripts/verify-3361.sh`。
- **工具预检（修前 dry-run，结果写进 R1/R3 产物的 provenance 之后首段）**
  - `frontend-mobile/node_modules/.bin/vitest` 存在（否则 `npm ci` 属环境问题，不得记为证据失败）。
  - Node 必须是 v22（Taro v4 在 Node 24 下报 `module is not defined`），runner 内自解析 `~/.nvm/versions/node/v22*/bin/node`。
  - 重命令（vitest / `npm run build:weapp` / eslint）一律经 `~/.config/opencode/scripts/heavy-run.sh` 走 host 锁，锁只包单条命令。
  - **ESLint 作用面（已知边界，显式登记）**：`frontend-mobile/eslint.config.mjs` 的 `ignores` 含 `**/*.test.jsx`，
    新增用例文件不进 lint 作用域；因此 R4 的 ESLint 只跑产品文件 `frontend-mobile/src/pages/Cart.jsx`，
    不把「test 文件被忽略」写成绿色证据。
  - **已知盲区（显式登记，不静默）**：jsdom 无排版引擎 → 无法用真实 glyph 度量；本单用「DOM 内联样式几何 + 字体度量上界模型」替代（D2），
    真机像素观感不在证据面（Out of Scope）。
- **证据 post-fix**：全部产物必须在 fix commit 之后、干净树上重跑（`verify_lib_provenance` 会写 `# dirty=false`）；只改 `evidence.json` 的 `build/commit` 冒充新证据 → 判红。

### 2. 修前几何与字体度量推演（唯一算术源）

| 量 | 修前 | 修后 | 推导 |
|----|------|------|------|
| 盒宽（`border-box`） | 80 | 80 | `#3359` D2 锁定（左列 80，不得加宽） |
| 边框（左右各 1） | 2 | 2 | 显式 `borderStyle: 'solid'`（weapp 必须） |
| 热区（左 + 右） | 26 + 26 = 52 | 22 + 22 = 44 | 本单决策（D1/D3） |
| **值区可用宽** | **26** | **34** | `80 − 2 − 热区和` |
| 最宽标签 `365天` @ `fontSize: 11` | 30.8 | 30.8 | 数字 `0.6em×3 = 19.8` + CJK `1em = 11` |
| 差值（值区 − 标签） | **−4.8（放不下）** | **+3.2（含 2px 安全边距仍余 1.2）** | 判定 `值区 ≥ 标签 + 2` |

- 字体度量模型是**保守上界**：系统黑体/思源黑体的数字前进宽度实测约 `0.50–0.60em`（PingFang SC ≈ 0.50em、
  Roboto Black ≈ 0.568em、Noto Sans Black ≈ 0.556em），取 `0.60em` 已覆盖 900 字重的合成加粗；
  CJK「天」为全宽 `1em`。
- 3 位数只在 `100..365` 出现（`adjustRentDays` 夹紧上限 365），本单对该闭区间**逐值**判定（R1 的 `1..365` 全范围断言）。

### 3. 变更点

- **B1（唯一产品实现）** `frontend-mobile/src/pages/Cart.jsx`：
  - 左右热区 `width: 26` → `22`（`:581`、`:594`），`height: 28` 与字形/配色不变；
  - 值区容器（`:587`）新增 `data-testid="cart-days-value-box"` + `overflow: 'hidden'`（保证越界不侵入热区）；
  - 值 `Text`（`:588`）新增 `whiteSpace: 'nowrap'` + `lineHeight: '28px'`（像素字符串，禁止数字倍数）；
  - 盒宽 80 / 盒高 30 / `boxSizing` / `borderStyle` / `borderRadius` / `adjustRentDays` 调用与夹紧 1..365 **一律不变**。
- **B2（新增用例）** `frontend-mobile/scripts/page-smoke/cart-days-3digit-3361.test.jsx`：
  - R1-a `rent_qty: 365` 渲染出 `365天`；
  - R1-b 值区 `whiteSpace === 'nowrap'`、`lineHeight === '28px'`、值区容器 `overflow === 'hidden'`；
  - R1-c 由 DOM 内联样式算出的值区宽 = 34，两热区各 22，盒高 30，盒宽 80；
  - R1-d 适配判定 `值区 ≥ required(days) + 2` 对 `1..365` 全范围成立（含 `100`/`180`/`365` 三处显式 token）；
  - R1-e 边界：种子 `99` → 点 `+` 得 `100天` 且仍适配；
  - R1-f 夹紧：种子 `365` → 点 `+` 仍 `365天`，点 `—` 得 `364天`；
  - R1-g 自证伪：把同一判定函数跑在**修前几何对象**（`{width:80, border:1, zones:52, area:26, nowrap:''}`）上，必须判假；
  - R1-h 回归：`rent_qty: 30` 的行几何与修后一致（30 天不受影响）。
- **B3（规格）** `docs/spec/ui/ui.md:1209`：`26×28` → `22×28`，补「值区 = 34、`{days}天` 单行（`nowrap` + `lineHeight: '28px'`）、
  3 位数（`100–365`）不得折行/溢出、值区宽 ≥ 最宽标签 + 2px」；保留 `#3359` 其余条目（位置/识别码/删除/同源）逐字不变。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 3 位数租期单行可读（几何 + nowrap + 100 边界 + 365 夹紧 + 1..365 全范围适配）与修前几何自证伪 | `frontend-mobile/scripts/page-smoke/cart-days-3digit-3361.test.jsx`、`frontend-mobile/src/pages/Cart.jsx` | `bash scripts/verify-3361.sh r1` | `rent_qty` = 365 / 99→100 / 365→364 / 30 | H5（jsdom `render(` + `fireEvent`） | `VITEST_EXIT=0`、`CART_365_RENDERS=1`、`CART_ZONE_W=22`、`CART_VALUE_AREA_PX=34`、`CART_BOX_HEIGHT=30`、`CART_365_NOWRAP=1`、`CART_VALUE_OVERFLOW_HIDDEN=1`、`CART_365_FITS=1`、`CART_ALL_DAYS_FIT=1`、`CART_BOUNDARY_100=1`、`CART_CLAMP_365=1`、`CART_PREFIX_GEOMETRY_RED=1` | `docs/evidence/3361/R1-render-3digit.txt` |
| R2 weapp 产物携带 nowrap 与热区 22，且无原生 HTML / 新增禁区类 | `scripts/verify-3361.sh`（产物探针，构建输出目录 `dist-weapp`） | `bash scripts/verify-3361.sh r2` | 修后重建产物（`rm -rf dist-weapp`） | weapp 构建产物（`evidence_type: static`） | `WEAPP_BUILD_EXIT=0`、`PRODUCT_ANCHOR_FILES=1`、`PRODUCT_3DIGIT_NOWRAP=1`、`PRODUCT_ZONE_WIDTH_22=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`、`PRE_FIX_HAS_NOWRAP=0` | `docs/evidence/3361/R2-weapp-artifact.txt` |
| R3 规格口径：热区 22、值区 34、3 位数单行、范围 1..365、两端同源 | `docs/spec/ui/ui.md` | `bash scripts/verify-3361.sh r3` | 修后文档 §2.7 | 文档（`evidence_type: static`） | `DOCS_EXIT=0`、`UI_CART_ZONE_22=1`、`UI_CART_VALUE_AREA_34=1`、`UI_CART_3DIGIT_SINGLE_LINE=1`、`UI_CART_RANGE_365=1`、`UI_CART_PARITY=1` | `docs/evidence/3361/R3-docs.txt` |
| R4 既有 9 个 cart 用例回归（含 `#3359` 布局契约与员工阻断视图）+ 产品文件 ESLint + 单实现扫描 | `frontend-mobile/src/pages/Cart.jsx`、`scripts/verify-3361.sh`（vitest 9 个既有 cart 用例） | `bash scripts/verify-3361.sh r4` | 修后 HEAD；同一 vitest 配置 | H5（jsdom `render(` 渲染回归）+ 静态扫描 | `CART_REGRESSION_FILES=9`、`CART_REGRESSION_EXIT=0`、`CART_UNCHANGED_FILES=9`、`ESLINT_EXIT=0`、`FIXED_STEPPER_SITES=1` | `docs/evidence/3361/R4-cart-regression.txt` |

### 5. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `localStorage.token = customerToken()`；`cart_user-1 = {items:[{...fixtures.cartItem, rent_qty: 365}]}`（`stock_status=available`）；对照 `rent_qty: 99`（→ 点 `+` 得 100）、`rent_qty: 30`（2 位数回归）、修前几何对象 | `cd frontend-mobile` + `node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/cart-days-3digit-3361.test.jsx`（包装于 `scripts/verify-3361.sh r1`） | `docs/evidence/3361/R1-render-3digit.txt` | 值文本 = `365天`；值 `Text` `whiteSpace='nowrap'`、`lineHeight='28px'`；值区容器 `overflow='hidden'`；盒宽 80 / 盒高 30 / 边框 1；两热区各 22；值区 = 34；`required(365) + 2 <= 34`；`1..365` 全范围成立；99→100 仍成立；365 点 `+` 仍 `365天`、点 `—` 得 `364天`；修前几何（值区 26、无 nowrap）判定为假 | 热区留回 26 → `CART_ZONE_W` / `CART_VALUE_AREA_PX` 失配且 `CART_365_FITS` 变 0；删掉 `nowrap` → `CART_365_NOWRAP` 变 0；删掉 `overflow:hidden` → `CART_VALUE_OVERFLOW_HIDDEN` 变 0；把夹紧上限改掉 → `CART_CLAMP_365` 变 0；修前几何也被判真 → `CART_PREFIX_GEOMETRY_RED` 变 0 |
| R2 | fix commit 的 `Cart.jsx` + `rm -rf frontend-mobile/dist-weapp` 后重建 | `cd frontend-mobile && npm run build:weapp`（Node 22）后由 `scripts/verify-3361.sh r2` 做锚点窗口探针 | `docs/evidence/3361/R2-weapp-artifact.txt` | 恰好 1 个产物 JS 含 `cart-item-days`；该文件 `cart-days-value` 窗口含 `nowrap`；`cart-days-minus` 窗口含 `width:22`；`dist-weapp` 全部 wxml（除 `base.wxml`）原生 HTML 标签命中 0；diff 新增行禁区类命中 0；修前源码 `cart-days-value` 窗口无 `nowrap` | 样式未进产物 → `PRODUCT_3DIGIT_NOWRAP` 变 0；热区未改 → `PRODUCT_ZONE_WIDTH_22` 变 0；新增原生 `div`/`span` → `NATIVE_HTML_TAGS` 大于 0；新增 `space-y` / `w-1/2` / 任意值类 / 变体类 → `FORBIDDEN_CLASS_ADDED` 大于 0；修前源码也命中 nowrap（探针不可证伪）→ `PRE_FIX_HAS_NOWRAP` 变 1 |
| R3 | 修后 `docs/spec/ui/ui.md` §2.7 | `bash scripts/verify-3361.sh r3` | `docs/evidence/3361/R3-docs.txt` | §2.7 含 `22×28`、`值区`、`34`、`nowrap`、`lineHeight: '28px'`、`100–365`、`1..365`、`H5 与 weapp 同源`；且不再含 `26×28` | 规格未同步 → `UI_CART_ZONE_22` 变 0；删掉值区宽度口径 → `UI_CART_VALUE_AREA_34` 变 0；删掉单行口径 → `UI_CART_3DIGIT_SINGLE_LINE` 变 0；删掉范围 → `UI_CART_RANGE_365` 变 0；删掉同源声明 → `UI_CART_PARITY` 变 0；`26×28` 残留 → `DOCS_EXIT` 非 0 |
| R4 | fix commit 的 9 个 cart 冒烟文件 + `Cart.jsx` | `cd frontend-mobile` + `node_modules/.bin/vitest run --config vitest.config.js`（9 个文件）+ `node_modules/.bin/eslint src/pages/Cart.jsx`（包装于 `scripts/verify-3361.sh r4`） | `docs/evidence/3361/R4-cart-regression.txt` | 9 个文件退出码 0；`git diff --name-only <fix^> <fix> -- frontend-mobile/scripts/page-smoke/` 中不含这 9 个文件；`Cart.jsx` ESLint `no-undef` 为 0 且退出码 0；`git grep -l cart-item-days -- frontend-mobile/src` 命中 1 | 任一 cart 用例失败 → `CART_REGRESSION_EXIT` 非 0；改了既有用例之一以适配本单 → `CART_UNCHANGED_FILES` 小于 9；ESLint 报 `no-undef` → `ESLINT_EXIT` 非 0；出现第二份步进器实现 → `FIXED_STEPPER_SITES` 大于 1 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3361`）；`dirty=true` 视为证据无效。
- **对账**：token 唯一来源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3361` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **归属**：几何/单行/边界行为只由 R1（`render(` + `fireEvent`）承担；weapp 产物存活只由 R2 承担；规格口径只由 R3 承担；回归与静态检查只由 R4 承担。禁止用「构建通过」「源码里 grep 到 nowrap」替代 R1。
- **用户面语义**：断言对象是用户可见文案（`{days}天`）与盒级几何（宽/高/热区/值区/单行），不是 `className` 拼写。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3361.sh r1 > docs/evidence/3361/R1-render-3digit.txt` | `docs/evidence/3361/R1-render-3digit.txt` | exit 0；首行 provenance；含 `VITEST_EXIT=0`、`CART_365_RENDERS=1`、`CART_ZONE_W=22`、`CART_VALUE_AREA_PX=34`、`CART_BOX_HEIGHT=30`、`CART_365_NOWRAP=1`、`CART_VALUE_OVERFLOW_HIDDEN=1`、`CART_365_FITS=1`、`CART_ALL_DAYS_FIT=1`、`CART_BOUNDARY_100=1`、`CART_CLAMP_365=1`、`CART_PREFIX_GEOMETRY_RED=1`；末行 `RESULT: PASS` | 12 个 token 全为期望值 | 热区回退 26 → `CART_ZONE_W` 与 `CART_VALUE_AREA_PX` 失配且 `CART_365_FITS` 变 0；删 `nowrap` → `CART_365_NOWRAP` 变 0；删 `overflow:hidden` → `CART_VALUE_OVERFLOW_HIDDEN` 变 0；区间夹紧被改 → `CART_CLAMP_365` 变 0；99→100 未覆盖 → `CART_BOUNDARY_100` 变 0；修前几何判真 → `CART_PREFIX_GEOMETRY_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3361.sh r2 > docs/evidence/3361/R2-weapp-artifact.txt` | `docs/evidence/3361/R2-weapp-artifact.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`PRODUCT_ANCHOR_FILES=1`、`PRODUCT_3DIGIT_NOWRAP=1`、`PRODUCT_ZONE_WIDTH_22=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`、`PRE_FIX_HAS_NOWRAP=0`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 构建失败 → `WEAPP_BUILD_EXIT` 非 0；nowrap 未进产物 → `PRODUCT_3DIGIT_NOWRAP` 变 0；热区未改 → `PRODUCT_ZONE_WIDTH_22` 变 0；锚点文件不唯一 → `PRODUCT_ANCHOR_FILES` 不等于 1；新增原生 HTML → `NATIVE_HTML_TAGS` 大于 0；新增禁区类 → `FORBIDDEN_CLASS_ADDED` 大于 0；修前源码也命中 nowrap → `PRE_FIX_HAS_NOWRAP` 变 1 | dev |
| R3 | `bash scripts/verify-3361.sh r3 > docs/evidence/3361/R3-docs.txt` | `docs/evidence/3361/R3-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`UI_CART_ZONE_22=1`、`UI_CART_VALUE_AREA_34=1`、`UI_CART_3DIGIT_SINGLE_LINE=1`、`UI_CART_RANGE_365=1`、`UI_CART_PARITY=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 未写热区 22 → `UI_CART_ZONE_22` 变 0；未写值区 34 → `UI_CART_VALUE_AREA_34` 变 0；未写单行口径 → `UI_CART_3DIGIT_SINGLE_LINE` 变 0；未写 1..365 → `UI_CART_RANGE_365` 变 0；未写两端同源 → `UI_CART_PARITY` 变 0；`26×28` 残留 → `DOCS_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3361.sh r4 > docs/evidence/3361/R4-cart-regression.txt` | `docs/evidence/3361/R4-cart-regression.txt` | exit 0；首行 provenance；含 `CART_REGRESSION_FILES=9`、`CART_REGRESSION_EXIT=0`、`CART_UNCHANGED_FILES=9`、`ESLINT_EXIT=0`、`FIXED_STEPPER_SITES=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | 任一 cart 用例失败 → `CART_REGRESSION_EXIT` 非 0；改既有用例 → `CART_UNCHANGED_FILES` 小于 9；ESLint 报错 → `ESLINT_EXIT` 非 0；出现第二份实现 → `FIXED_STEPPER_SITES` 大于 1；删掉某个用例文件 → `CART_REGRESSION_FILES` 小于 9 | dev |

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3361/R1-render-3digit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3361/R2-weapp-artifact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3361/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3361/R4-cart-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3361/pre-ready-3361.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3361/evidence.json`：`schema_version=1`、`issue=3361`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`）。
evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + DOM 内联样式几何断言（含修前几何自证伪） |
| R2 | static | weapp 构建产物锚点窗口探针（非 `render(`；由 Decision Lock D5 的 UI static exemption 承接） |
| R3 | static | 文档口径静态断言（非 UI 行） |
| R4 | render | 既有 9 个 jsdom 渲染用例回归（`render(`）+ ESLint 静态检查 |

### 9. Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 触发条件 | 购物车内有可用乐器（`stock_status=available`），点 `+` 把租期加到 `100..365` 天（夹紧上限 365） | `Cart.jsx:266-272`（夹紧）、`:590-596`（`+` 热区） |
| 2 | 根因（两段） | ① 值区只有 `26px`：`80 − 2×1 边框 − 2×26 热区 = 26`，而最宽标签 `365天` @ 11px ≈ `30.8px`；② 值区 `minWidth: 0` + `Text` 无 `nowrap` → 超宽被压缩成两行，撑破 `height: 30`（内容 28） | `Cart.jsx:571-575`、`:581`、`:587-588`、`:594` |
| 3 | 为何 `#3359` R1 没抓到 | R1-5 只覆盖 `30 → 31 → 30`（2 位数）；冻结合同未覆盖 3 位数；jsdom 无排版引擎，宽度/换行不可观察；D2 锁定 80 宽后没有做「最宽标签 vs 值区宽」的算术检查 | `docs/evidence/3359/plan.md`（R1-5 / D2）、`frontend-mobile/vitest.config.js` |
| 4 | 同类扫描（本单交付） | `frontend-mobile/src` 中 `cart-item-days` 命中 1 个文件（唯一实现，无 `pages-weapp` 副本）；值区单行由 `nowrap` 显式声明，不再依赖容器宽度 | `git grep -l cart-item-days -- frontend-mobile/src`（R4 `FIXED_STEPPER_SITES=1`） |
| 5 | 防复发（代码） | 值区宽度由「盒宽 − 边框 − 热区」单一推导；标签显式 `nowrap` + `lineHeight`；盒高不变 | B1 |
| 6 | 防复发（测试） | 3 位数渲染 + `1..365` 全范围适配 + `100` 边界 + `365` 夹紧 + 修前几何自证伪，全部是可判定的 token | R1 |
| 7 | 回归/负例 | 2 位数（30 天）几何与修后一致；既有 9 个 cart 用例逐字不改且全绿 | R1-h、R4 |
| 8 | 假阴性反例 | 若热区回退 26 / 删 `nowrap` / 删 `overflow:hidden` / 改夹紧上限 → 对应 token 变 0；若产物未携带 nowrap → `PRODUCT_3DIGIT_NOWRAP` 变 0 | R1 / R2 的 negative 列 |
| 9 | 影响面 | 仅购物车条目左列的租期步进器；勾选热区 / 封面 / 识别码 / 阶梯价格块 / 批量删除 / 去结算 均不改 | §0 第 5–10 条 |
| 10 | 未修边界 | 其他页面的 3 位数租期展示（订单详情 / 结算页费用明细）不在本单；真机像素观感由真机回执承担 | Out of Scope |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **布局口径唯一**：热区 `22×28`、值区 `34px`、盒宽 `80`、盒高 `30`、字号 `11`、`whiteSpace: 'nowrap'`、`lineHeight: '28px'`（像素字符串）、值区 `overflow: 'hidden'`；`{days}天` 文案与 `adjustRentDays` 夹紧 `1..365` 逐字不变 | Architect（算术推演见 §2；三选一中「热区微调」代价最小） |
| D2 | **不采用 Issue 提议的 `getClientRects()` 断言**：page-smoke 是 jsdom（无排版引擎，`getClientRects()` 恒空、`offsetWidth` 恒 0）。替代 = 真实 `render(` 后读 DOM 内联样式几何 + 同文件内的字体度量上界模型（数字 `0.6em`、CJK `1em`、安全边距 `2px`），判定函数对「修前几何」必须判假以证可证伪 | Architect |
| D3 | **热区缩小的取舍已权衡**：`26×28 → 22×28` 单侧少 `4px`，但左右热区**相邻**构成连续 `44×28` 的可点区域（中间值区不可点），且值区宽度是缺陷本体；不选「字号降级」（9px 只剩 0.8px 余量）与「加宽左列」（与 `#3359` D2 冲突，会再次压缩识别码） | Architect |
| D4 | **父单冻结合同不扩不翻**：`cart-item-layout-3359.test.jsx` 与其余 6 个 cart 用例逐字不改；本单新增独立用例文件 | Acceptance Freeze（`#3359` 过冻结合同收口，缺 3 位数覆盖按 Follow-up 另立 = 本单） |
| D5 | **UI static exemption**：R2/R3 的断言对象是构建产物/文档（`evidence_type: static`），不适用 `render(` 形状要求；本豁免由 Architect 在计划中显式给出（Owner 复核）。R1/R4 是行为级 `render(` 证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D6 | **语义权威单一**：`historical_baseline` = 修前「热区 26 / 值区 26 / 无 nowrap」；`target_semantics` = 修后「热区 22 / 值区 34 / nowrap 单行」。本单只允许 target 口径进入正向断言；历史基线仅用于 R1-g / R2 的负例自证伪 | 本计划锁定（避免两套口径混用） |
| D7 | **不跑全量套件**：行级只跑 R1–R4；`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担；`npm run build:weapp` 是 R2 的必要证据命令，属本单执行 | `#2651` 吞吐规则 |
| D8 | selector 输出 `WARN:CHECK_UNKNOWN_TAG bug` / `code:jsx` / `scope:mobile` / `ui-layout` / `followup:acceptance`：这些是 GitHub 分类/自定义标签，不映射任何检查模块；`CHECK_CAP` 丢弃项（`core-doc-check` / `frontend-ui-interaction-check` / `frontend-diag` / `reachability` / `render-smoke-check` / `i18n-scan` / `presentation-contract` / `ux-walkthrough` 等）本单不适用：无新增接口调用、无新增控件类型、无富文本、无多语言新增、无 presentation contract 扩展。已在此显式登记，不静默忽略 | `scripts/select-checks.sh` 输出 |
| D9 | **不拆单**：产品实现只有 `Cart.jsx` 一个块；其余为新增用例、证据 runner 与规格条目，拆开会出现「控件已改、断言未改」的中间红状态 | AGENTS.md 拆单原则在本单的例外理由 + Workload |
| D10 | **核心文档同步显式化**：Issue 正文把布局口径委托给 Architect（「三选一，由 Architect 定夺」），选定后必然改写 `docs/spec/ui/ui.md:1209` 的 `26×28` 口径 → 本计划用 `## Core Update` 章节登记，不静默改规格 | `AGENTS.md` Core Documents + 本计划 `## Core Update` |

### 11. Out of Scope

- 不改步进器盒宽 `80`、盒高 `30`、左列宽度与 `#3359` 的位置/识别码/右上角 `×` 契约。
- 不改其他页面的租期显示（订单详情、结算页费用明细、`Checkout.jsx` 的 3 位数天数）——如需统一另立 Issue。
- 不改 `adjustRentDays` 的夹紧范围（`1..365`）、文案（`{days}天`）、`+`/`—` 字形与配色。
- 不新增 `pages-weapp` 专用实现或跨端差异；不改 `docs/cases/h5-weapp-differences.md`（两端同源，不产生新差异）。
- 不加 i18n 键；不新增 Tailwind 类（全部内联 `style`），不引入 raw HTML 标签。
- 不做真机截图/像素回执（真机观感由在跑的真机测试计划承担）。
- 不跑 `go test ./...` / 全量 `npm run smoke`（Gate-Board #2450，D7）。
- 不改 `frontend-mobile/scripts/page-smoke/cart-item-layout-3359.test.jsx` 及其余 8 个既有 cart 用例（D4）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages/Cart.jsx`（B1 热区 22 + 值区 nowrap/lineHeight/overflow + 值区 testid）
- `frontend-mobile/scripts/page-smoke/cart-days-3digit-3361.test.jsx`（新增：R1 渲染/几何/边界/夹紧/自证伪）
- `frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`（逐字不改）
- `frontend-mobile/scripts/page-smoke/cart-didshow-rented-3109.test.jsx`（逐字不改）
- `frontend-mobile/scripts/page-smoke/cart-empty-state-3073.test.jsx`（逐字不改）
- `frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx`（逐字不改）
- `frontend-mobile/scripts/page-smoke/cart-item-layout-3359.test.jsx`（逐字不改：父单冻结合同）
- `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（逐字不改）
- `frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx`（逐字不改）
- `frontend-mobile/scripts/page-smoke/cart-reshow-h5-3109.test.jsx`（逐字不改）
- `frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx`（逐字不改）
- `docs/spec/ui/ui.md`（B3 §2.7 租期步进器口径）
- `scripts/verify-3361.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/evidence/3361/plan.md`
- `docs/evidence/3361/R1-render-3digit.txt`
- `docs/evidence/3361/R2-weapp-artifact.txt`
- `docs/evidence/3361/R3-docs.txt`
- `docs/evidence/3361/R4-cart-regression.txt`
- `docs/evidence/3361/evidence.json`
- `docs/evidence/3361/changed-files.txt`
- `docs/evidence/3361/work-summary.md`
- `docs/evidence/3361/pre-ready-3361.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3361.sh r1`（jsdom 渲染/几何/边界）/ `r2`（weapp 产物探针）/ `r3`（规格口径）/ `r4`（cart 回归 + ESLint + 单实现扫描）。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3361 --summary-file docs/evidence/3361/work-summary.md --changed-files docs/evidence/3361/changed-files.txt --evidence-file docs/evidence/3361/evidence.json --report docs/evidence/3361/pre-ready-3361.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D7）；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行。

### Workload

- Size: M
- Basis: 4 个交付文件（1 个产品文件 `Cart.jsx`、1 个新增渲染用例、1 个证据 runner、1 份核心文档 `ui.md`）+ 4 条证据行（含 1 次 weapp 构建与 1 次 ESLint）；无后端、无 migration、无 API 契约变更、无跨仓依赖
- Confidence: high（缺陷可静态定位到单个控件的三处常量；宽度缺口为算术事实；测试桩与产物探针手法均有同仓先例 `#3359` / `#2735` / `#2963`）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.7「条目布局契约（#3359）」（`:1208-1214`，其中 `:1209` 为租期步进器条目） | 写「左/右热区各 `26×28`，中间显示 `{days}天`」，未规定值区宽度与 3 位数（`100–365`）的显示形态 | 热区改 `22×28`；值区写明 `80 − 2×1 − 2×22 = 34px`；写明 `{days}天` 必须单行（`whiteSpace: 'nowrap'` + `lineHeight: '28px'` 像素字符串）且 3 位数不得折行/溢出；写明「值区宽 ≥ 最宽标签（`365天`）按数字 0.6em / CJK 1em 计 + 2px 安全边距」。`#3359` 的位置/识别码/删除/同源四条逐字保留 | 现规格口径自身把缺陷形态写成了契约（26 热区 → 值区 26 → 3 位数放不下）；修完若不同步，下一次改动会按旧口径把缺陷改回来 |

*Model: DeepSeek V4.1 Flash 1017*

