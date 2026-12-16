## Accepted Plan (Rev 1)

Issue: #3558 — [Bug][H5] /register 省市区选择与小程序不一致：直辖市选到区后仍显示空的第三个「区」下拉框
Checks-Index: v1

Tags: bug, ui

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,ui" --files "frontend-mobile/src/pages/Register.jsx,frontend-mobile/src/pages/Checkout.jsx,frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx,frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx,frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx,frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx,scripts/verify-3558.sh,docs/evidence/3558/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `frontend-ui-interaction-check`。
> `WARN:CHECK_CAP dropped=24`（未选中模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED render-smoke-check` 由新增 jsdom `render(` 测试 + `npm run smoke` 覆盖；`SKIP:CHECK_NOT_SELECTED i18n-scan` 本单不新增/修改用户可见文案；`SKIP:CHECK_NOT_SELECTED presentation-contract` 无 section/label/export 共享契约变更；`SKIP:CHECK_NOT_SELECTED api-path-check` 不改 API 路径/调用，只改提交字段 district 空值归一；`SKIP:CHECK_NOT_SELECTED contract-check` 不改 `.rpt`/模型/API 契约；其余被 cap 丢弃模块与本单（纯 H5 地区级联条件渲染）无关）。无 `WARN:CHECK_UNKNOWN_TAG`。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / `python3`（读取 regions.json 数据形状）/ selector；未跑 go/npm/make 构建、未跑全量 pre-ready、未创建 worktree。R1–R9 行为证据由 `/work` 在 heavy 结点生成（重命令经 `heavy-run.sh --scope host` 单条持锁）。

## 现状核对（只读，baseline `origin/develop` `adbe643c1`）

| # | 事实 | 位置（可复现） | 说明 |
|---|---|---|---|
| 1 | `regions.json` 共 34 个省级项；直辖市（北京市/天津市/上海市/重庆市）的 `children` 直接是区级对象，且区级对象的 `children` 为 `[]`（北京市 6 个区、上海市 6 个区等）；普通省份如河北省的 `children` 是地级市，石家庄市的 `children` 有长安区等 4 个区 | `frontend-mobile/src/data/regions.json`（python3 只读核对：北京市/上海市 children[0].children.length=0；河北 4 市、石家庄市 4 区） | 直辖市没有第三级区，第二级即区级；普通省份有三级 |
| 2 | H5 `/register` 无条件渲染省/市/区三个 `<select>`，固定宽度 50% / 25% / 25% | `frontend-mobile/src/pages/Register.jsx:70-74`（provinceNames/cityNames/districtNames 计算）、`:214-230`（三个 select） | 直辖市选完 city（如 东城区/徐汇区）后 `districtNames=[]`，第三框仍显示且只有空「区」option；布局留 25% 空白占位 |
| 3 | H5 `/register` 保存地址时直接提交 `district` state，未按 `districtNames` 归一 | `frontend-mobile/src/pages/Register.jsx:131-146`（POST `/api/user/addresses` body） | 直辖市口径应为 `province=上海市, city=徐汇区, district=''`；隐藏第三框后若草稿/切换残留 district 需归空 |
| 4 | H5 `Checkout.jsx` 的 SingleCheckout 与 BatchCheckout 各有一份固定三列 `grid-cols-3` + 常渲染区 `<select>` | `frontend-mobile/src/pages/Checkout.jsx:799-820`（Single）、`:1359-1380`（Batch） | 同形态缺陷：直辖市选到区级后仍有空第三下拉；Issue 明确要求「建议一并核对（如有同样问题）」 |
| 5 | 小程序对照实现：第三 Picker 仅在 `districtNames.length > 0` 时渲染；AddressManager 按是否有区动态 `grid-cols-3`/`grid-cols-2` | `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:326-339`、`frontend-mobile/src/pages-weapp/Checkout.jsx:779-803,1310-1326`、`frontend-mobile/src/components/AddressManager.jsx:131-185` | weapp 与 AddressManager 已正确，作为口径参考；本单不改它们 |
| 6 | 既有 H5 测试固化了旧三框假设：`register-address-3313.test.jsx` 断言上海市时 `selects.length === 3`；`checkout-h5-scroll-3369.test.jsx` 断言初始新地址表单第 3 个 select 首项为「区」并输出 `H5_FIELD_DISTRICT=1` | `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx:53-54,55-63`；`frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx:168-195` | 修复后直辖市/未选省市时 `selects.length` 为 2；普通省份选到市后仍为 3；必须同步翻转断言（见「被翻转的既有断言」），避免旧断言固化缺陷 |
| 7 | `checkout-address-save-2774.test.jsx` 的直辖市夹具按索引取真 select，不使用固定三框计数；`checkout-duplicate-address-2979.test.jsx` / `identity-gate-3005.test.jsx` 只测 weapp 副本（已动态隐藏） | `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx:87-96` | 修复后按索引取 2 个 select 仍成立，R8 全量 smoke 复跑确认 |
| 8 | 核心文档口径：`docs/spec/ui/ui.md:1880` 明确 `district` 可选（直辖市/特别行政区无区级）；`:1966` 仅列地址表单字段，不强制恒显三框；`docs/cases/h5-weapp-differences.md:52` A26 记录 H5/weapp 地址语义一致（district 可空） | `docs/spec/ui/ui.md:1880,1966`；`docs/cases/h5-weapp-differences.md:52` | 本单是向既有「district 可选 + 与小程序一致」口径收敛，不新增/冲突核心文档规则，无需 `## Core Update` |

## 变更设计

### D1 `frontend-mobile/src/pages/Register.jsx`：按 `districtNames.length > 0` 条件渲染 + 动态两/三列布局 + 提交归一

- 计算 `const hasDistrict = districtNames.length > 0`（沿用现有 `provinceNames` / `cityNames` / `districtNames` 推导，不新增数据源或外部依赖）。
- 省 `<select>` 保持 `width: '50%'`；市 `<select>` 宽度改为 `hasDistrict ? '25%' : '50%'`（无区时省/市各 50% 两列，消除 25% 空白占位）；区 `<select>` 改为仅在 `hasDistrict` 为真时渲染（`{hasDistrict && (<select ...>)}` 或等价条件表达式），不渲染空占位控件。
- 切换行为沿用现有：省 `onChange` 清空 city/district；市 `onChange` 清空 district。必要时在 `city` 变化后若 `district` 不在新的 `districtNames` 中则置空（可在同一 handler 内计算新 city 对应区列表，或提交前归一兜底）。
- 提交归一：POST `/api/user/addresses` 前构造 `const effectiveDistrict = hasDistrict ? district : ''`，body 使用 `district: effectiveDistrict`；其余字段/请求路径/注册成功/失败提示逻辑不变，保证直辖市 body 为 `province=上海市, city=徐汇区, district=''`，normal 省份保留所选区。
- 不修改注册页其他字段、协议流、身份证上传、会员费跳转逻辑；不引入新文案/i18n key。

### D2 `frontend-mobile/src/pages/Checkout.jsx`：SingleCheckout 与 BatchCheckout 两处同形态修复

- `SingleCheckout`（约 `:799-820`）：
  - 用已导入的 `regions` 计算 `const selectedProvince = regions.find(r => r.name === newAddress.province)`、`const selectedCity = selectedProvince ? selectedProvince.children.find(c => c.name === newAddress.city) : null`、`const checkoutDistrictNames = selectedCity ? selectedCity.children.map(d => d.name) : []`（或等价的 `hasCheckoutDistrict = checkoutDistrictNames.length > 0`）；
  - 地址网格容器 `className` 从固定 `grid grid-cols-3 gap-2 mt-3` 改为按 `hasCheckoutDistrict ? 'grid-cols-3' : 'grid-cols-2'` 动态选择；
  - 第三 district `<select>` 仅在 `hasCheckoutDistrict` 为真时渲染；省/市 `onChange` 继续清空 `city`/`district`；
  - 提交时对新地址做归一 `district: hasCheckoutDistrict ? newAddress.district : ''`，用于 `saveCheckoutAddress`、`deliveryAddress` 拼接与下单 body（避免残留 district 混入直辖市地址）。
- `BatchCheckout`（约 `:1359-1380`）：以同一规则独立修复第二份复制代码块（动态 `grid-cols-2/3`、条件渲染第三 select、提交归一）；不抽跨组件框架（仅两处，保持改动最小且与现有复制结构一致）。
- 保持 `addressFlow.mjs` 判定/请求错误分流/重复地址/loading 等逻辑不变；仅调整省市区控件渲染与 district 空值归一。

### D3 测试（红绿回归 + 新增双入口/双路径渲染测试）

- 新增 `frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx`（vitest + jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen`，沿用 `register-address-3313.test.jsx` 的 MemoryRouter/fetch stub/dialog mock/localStorage agreement 模式）：
  - `R1`（直辖市隐藏）：打开 `/register`，选省「上海市」，等市 options > 1，选市「徐汇区」；断言 `document.querySelectorAll('select').length === 2`、无任一 select 首项文本为「区」、省 width 50% + 市 width 50%；同时渲染一个 synthetic「旧形态 3 select 且第三框空 options」DOM 夹具，用同一检测函数必须检出（`R1_LEGACY_EMPTY_THIRD_DETECTED=1`，证明测试可红而非恒真）；渲染无 fatal。
  - `R2`（普通省份三框 + 切换归零）：选「河北省」→ 等市 options → 选「石家庄市」；断言 3 个 select、第三 select options 含「长安区」、宽度 50%/25%/25%；选「长安区」后 value 为该区；再切回省「北京市」并选市「东城区」，断言回到 2 个 select 且无空区框。
  - `R3`（提交口径）：填写姓名/手机/密码/确认密码；先选普通省份 河北省→石家庄市→长安区，再切直辖市 上海市→徐汇区，填详细地址，点击注册；stub `/auth/register` 返回 20000（access_token/expires_in/membership_fee=99）与 `/user/addresses` POST 捕获 JSON；断言 address body `province==='上海市'`、`city==='徐汇区'`、`district===''` 且请求成功（不出现残留「长安区」）。
- 新增 `frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx`（同 harness/fetch stub 模式，顾客 token，`/user/addresses` GET 返回空 list 让新地址表单直接展示，POST 捕获 body；沿用 `checkout-address-save-2774.test.jsx` stubApi 结构）：
  - `R4`（Single 直辖市）：渲染 `/checkout?id=inst-1`，等「姓名」输入；选省「上海市」→ 市「徐汇区」；断言 select 数 2、地址网格容器 class 含 `grid-cols-2` 且不含 `grid-cols-3`；填姓名/手机/详细地址后点击「提交订单」，断言 `/user/addresses` POST body `district===''` 且 `city==='徐汇区'`。
  - `R5`（Single 普通省份）：选「河北省」→「石家庄市」；断言 select 数 3、网格 class 含 `grid-cols-3`、第三 select 含「长安区」并可选中。
  - `R6`（Batch 直辖市）：渲染 `/checkout`（seeded `cart_user-1` 非空，地址簿空），等「姓名」；选「上海市」→「徐汇区」；断言 select 数 2、网格 class `grid-cols-2` 且无空区框。
  - `R7`（Batch 普通省份）：选「河北省」→「石家庄市」；断言 select 数 3、网格 class `grid-cols-3`、第三 select 含「长安区」并可选中。
  - 所有 Checkout 用例捕获 fatal render 错误数 0（复用 harness 或等价 console.error/window error 捕获）。
- 更新既有测试（显式翻转，见专节）：
  - `register-address-3313.test.jsx`：上海市 fixture 的 select 计数断言 3 → 2，保持「地址保存失败可见」两用例与 token 不变。
  - `checkout-h5-scroll-3369.test.jsx`：H5 字段在场用例先断言初始 2 select（省/市、无区）；随后选择普通省份「河北省」→「石家庄市」，断言第三 select 出现且首项「区」，再输出既有 `H5_FIELD_DISTRICT=1` 并继续详细地址/邮编断言；weapp 块（已断言未选市 2 select）保持不动。

### D4 `scripts/verify-3558.sh`：证据 runner（遵守 #3046）

- 支持 `r1..r9` 与 `all`/`finalize`；`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3558`，收尾 `verify_lib_finish 3558` 对账并输出 `RESULT: PASS|FAIL`；重命令（vitest / npm smoke / npm build / eslint）经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；Node 22 自动探测（`frontend-mobile/node_modules/.bin/vitest` 缺失 → 基础设施 exit 2，不得 PASS）。
- `r1`/`r2`/`r3`：运行 `frontend-mobile` vitest `scripts/page-smoke/register-region-3558.test.jsx -t '^R1'` / `'^R2'` / `'^R3'`，采集测试输出的 `R1_*` / `R2_*` / `R3_*` token 并输出（缺失 token 取 0）；写 `docs/evidence/3558/R1-register-municipal.txt`、`R2-register-province.txt`、`R3-register-submit.txt`。
- `r4`/`r5`/`r6`/`r7`：运行 `checkout-region-3558.test.jsx -t '^R4'` ... `'^R7'`，采集 `R4_*`..`R7_*` token；写 `R4-checkout-single-municipal.txt`、`R5-checkout-single-province.txt`、`R6-checkout-batch-municipal.txt`、`R7-checkout-batch-province.txt`。
- `r8`：在 `frontend-mobile` 运行 `npm run smoke`（全量 page-smoke，含两个新增测试与翻转后的 `register-address-3313` / `checkout-h5-scroll-3369` 以及 `checkout-address-save-2774`）记录 exit；对 `src/pages/Register.jsx` 与 `src/pages/Checkout.jsx` 运行 ESLint（`npx eslint`），采集 `R8_ESLINT_NO_UNDEF` 计数；写 `docs/evidence/3558/R8-smoke-eslint.txt`。
- `r9`：在 `frontend-mobile` 运行 `npm run build`（H5 Vite 生产构建），校验 `dist/index.html` 与 `dist/assets/*.js` 存在；写 `docs/evidence/3558/R9-h5-build.txt`。
- runner 失败/前置缺失时仍输出对应 token 非期望值并使 `verify_lib_finish` 判 FAIL（exit 1）；单元测试 runner 本身不得吞错或把 infra 错误当 PASS。

### D5 被翻转的既有断言（强制同批修改）

| 文件:行（当前） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx:53-54` | 选省「上海市」后 `selects.length === 3` | 选省/市（徐汇区）后 `selects.length === 2`（第三区 select 不渲染）；`selects[1].value === '徐汇区'` 仍成立 | #3558 target_semantics：直辖市无第三级区，第三框按 `districtNames.length` 条件渲染；该断言固化了缺陷 |
| `frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx:168-195` | 新地址表单初始恒有 3 个 select，`selects[2]` 首项为「区」，`H5_FIELD_DISTRICT=1` | 初始为 2 个 select（省/市、无区框）；选择普通省份「河北省」→「石家庄市」后出现第 3 个 select 且首项为「区」，仍输出 `H5_FIELD_DISTRICT=1` | 与 weapp 块 / AddressManager 对齐：未选到有区城市时无空区框；普通省份三框行为保持并有断言 |

> `checkout-address-save-2774.test.jsx` 无需翻转（按 select 索引与 option 数断言，直辖市两框仍满足）；R8 复跑确认。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 Register 直辖市条件隐藏第三框 + 两列布局（jsdom `render(` + `fireEvent`） | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx` | `bash scripts/verify-3558.sh r1`（`/register` H5 页面真实 `render(`） | 选省「上海市」→ 市「徐汇区」；synthetic 旧 3-select 空区框负例夹具 | H5（jsdom + taro-shim） | `R1_MUNICIPAL_TWO_SELECTS=1`、`R1_MUNICIPAL_NO_DISTRICT_OPTION=1`、`R1_MUNICIPAL_TWO_COLUMN=1`、`R1_LEGACY_EMPTY_THIRD_DETECTED=1`、`R1_RENDER_FATAL=0` | `docs/evidence/3558/R1-register-municipal.txt` |
| R2 Register 普通省份三框与切直辖市重置（jsdom `render(`） | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx` | `bash scripts/verify-3558.sh r2` | 省「河北省」→ 市「石家庄市」→ 区「长安区」；再切省「北京市」→ 市「东城区」 | H5（jsdom） | `R2_PROVINCE_THREE_SELECTS=1`、`R2_PROVINCE_THREE_COLUMN=1`、`R2_DISTRICT_SELECTABLE=1`、`R2_MUNICIPAL_SWITCH_RESET=1`、`R2_RENDER_FATAL=0` | `docs/evidence/3558/R2-register-province.txt` |
| R3 Register 直辖市保存地址提交口径（jsdom `render(` + POST 捕获） | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx` | `bash scripts/verify-3558.sh r3` | 先选 河北省/石家庄市/长安区 再切 上海市/徐汇区，填表注册 | H5（jsdom，fetch stub） | `R3_SUBMIT_PROVINCE_MUNICIPAL=1`、`R3_SUBMIT_CITY_DISTRICT_LEVEL=1`、`R3_SUBMIT_DISTRICT_EMPTY=1`、`R3_SUBMIT_SAVE_OK=1`、`R3_RENDER_FATAL=0` | `docs/evidence/3558/R3-register-submit.txt` |
| R4 Checkout Single 直辖市隐藏区框 + 动态两列 + 保存 district 空（jsdom `render(`） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx` | `bash scripts/verify-3558.sh r4`（`/checkout?id=inst-1`） | 地址簿空 → 新地址表单；选 上海市→徐汇区；填必填并提交 | H5（jsdom） | `R4_SINGLE_MUNICIPAL_TWO_SELECTS=1`、`R4_SINGLE_MUNICIPAL_GRID_TWO=1`、`R4_SINGLE_SAVE_DISTRICT_EMPTY=1`、`R4_RENDER_FATAL=0` | `docs/evidence/3558/R4-checkout-single-municipal.txt` |
| R5 Checkout Single 普通省份保留三框 + 三列网格（jsdom `render(`） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx` | `bash scripts/verify-3558.sh r5`（`/checkout?id=inst-1`） | 新地址表单选 河北省→石家庄市 | H5（jsdom） | `R5_SINGLE_PROVINCE_THREE_SELECTS=1`、`R5_SINGLE_PROVINCE_GRID_THREE=1`、`R5_SINGLE_DISTRICT_SELECTABLE=1`、`R5_RENDER_FATAL=0` | `docs/evidence/3558/R5-checkout-single-province.txt` |
| R6 Checkout Batch 直辖市隐藏区框 + 动态两列（jsdom `render(`） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx` | `bash scripts/verify-3558.sh r6`（`/checkout` 批量，cart 非空） | 新地址表单选 上海市→徐汇区 | H5（jsdom） | `R6_BATCH_MUNICIPAL_TWO_SELECTS=1`、`R6_BATCH_MUNICIPAL_GRID_TWO=1`、`R6_RENDER_FATAL=0` | `docs/evidence/3558/R6-checkout-batch-municipal.txt` |
| R7 Checkout Batch 普通省份保留三框 + 三列网格（jsdom `render(`） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx` | `bash scripts/verify-3558.sh r7`（`/checkout` 批量，cart 非空） | 新地址表单选 河北省→石家庄市 | H5（jsdom） | `R7_BATCH_PROVINCE_THREE_SELECTS=1`、`R7_BATCH_PROVINCE_GRID_THREE=1`、`R7_BATCH_DISTRICT_SELECTABLE=1`、`R7_RENDER_FATAL=0` | `docs/evidence/3558/R7-checkout-batch-province.txt` |
| R8 全量 page-smoke 回归（含翻转后的既有用例与新 render 测试）+ 改动源文件 ESLint no-undef=0 | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx`、`frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx` | `bash scripts/verify-3558.sh r8` | fix commit 后干净工作树，Node 22；`npm run smoke` 全量 jsdom render 套件 + ESLint | H5 mobile（vitest jsdom render + ESLint） | `R8_SMOKE_EXIT=0`、`R8_ESLINT_EXIT=0`、`R8_ESLINT_NO_UNDEF=0` | `docs/evidence/3558/R8-smoke-eslint.txt` |
| R9 H5 生产构建通过（/register 与 /checkout 入口可打包） | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/src/pages/Checkout.jsx` | `bash scripts/verify-3558.sh r9` | fix commit 后干净工作树，Node 22；`npm run build` | H5（Vite build） | `R9_H5_BUILD_EXIT=0`、`R9_H5_BUILD_BUNDLE=1` | `docs/evidence/3558/R9-h5-build.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `/register` + 真实 `regions.json`；选省「上海市」→ 市「徐汇区」；fetch stub 基线；synthetic 旧形态 3-select 夹具含空区 select | `bash scripts/verify-3558.sh r1`（vitest `@testing-library/react` `render(` + `fireEvent`） | `docs/evidence/3558/R1-register-municipal.txt` | `R1_MUNICIPAL_TWO_SELECTS=1`、`R1_MUNICIPAL_NO_DISTRICT_OPTION=1`、`R1_MUNICIPAL_TWO_COLUMN=1`、`R1_LEGACY_EMPTY_THIRD_DETECTED=1`、`R1_RENDER_FATAL=0`；首行 provenance、末行 `RESULT: PASS` | 回退为恒渲染三 select → select 计数为 3、`R1_MUNICIPAL_TWO_SELECTS` 跌落；第三 select 仍有无内容「区」option → `R1_MUNICIPAL_NO_DISTRICT_OPTION` 跌落；城市宽度仍 25% → `R1_MUNICIPAL_TWO_COLUMN` 跌落；检测函数对 synthetic 旧夹具返回 false → `R1_LEGACY_EMPTY_THIRD_DETECTED` 跌落 |
| R2 | `/register` + 真实 `regions.json`；选「河北省」→「石家庄市」→「长安区」；再切「北京市」→「东城区」 | `bash scripts/verify-3558.sh r2` | `docs/evidence/3558/R2-register-province.txt` | `R2_PROVINCE_THREE_SELECTS=1`、`R2_PROVINCE_THREE_COLUMN=1`、`R2_DISTRICT_SELECTABLE=1`、`R2_MUNICIPAL_SWITCH_RESET=1`、`R2_RENDER_FATAL=0`；末行 `RESULT: PASS` | 普通省份第三框被误隐藏 → `R2_PROVINCE_THREE_SELECTS` 跌落；宽度全 50% → `R2_PROVINCE_THREE_COLUMN` 跌落；第三框无长安区/不可选 → `R2_DISTRICT_SELECTABLE` 跌落；切直辖市仍保留 3 框或残留区 → `R2_MUNICIPAL_SWITCH_RESET` 跌落 |
| R3 | `/register`；先选 河北省/石家庄市/长安区 再切 上海市/徐汇区；`/auth/register` 20000 + `/user/addresses` 捕获 JSON body 返回 20000；姓名/手机/密码/确认密码/详细地址已填 | `bash scripts/verify-3558.sh r3`（jsdom `render(` + POST 捕获） | `docs/evidence/3558/R3-register-submit.txt` | `R3_SUBMIT_PROVINCE_MUNICIPAL=1`、`R3_SUBMIT_CITY_DISTRICT_LEVEL=1`、`R3_SUBMIT_DISTRICT_EMPTY=1`、`R3_SUBMIT_SAVE_OK=1`、`R3_RENDER_FATAL=0`；末行 `RESULT: PASS` | 提交仍带残留「长安区」→ `R3_SUBMIT_DISTRICT_EMPTY` 跌落；city 写成「上海市」而非「徐汇区」→ `R3_SUBMIT_CITY_DISTRICT_LEVEL` 跌落；未发地址保存请求 → `R3_SUBMIT_SAVE_OK` 跌落 |
| R4 | `/checkout?id=inst-1`，customerToken，`/user/addresses` GET 空 list，POST 捕获 body；选 上海市→徐汇区；填姓名/手机/详细地址；点击「提交订单」 | `bash scripts/verify-3558.sh r4`（jsdom `render(` + `fireEvent`） | `docs/evidence/3558/R4-checkout-single-municipal.txt` | `R4_SINGLE_MUNICIPAL_TWO_SELECTS=1`、`R4_SINGLE_MUNICIPAL_GRID_TWO=1`、`R4_SINGLE_SAVE_DISTRICT_EMPTY=1`、`R4_RENDER_FATAL=0`；末行 `RESULT: PASS` | Single 仍固定 grid-cols-3/三 select → 前两 token 跌落；POST body district 非空 → `R4_SINGLE_SAVE_DISTRICT_EMPTY` 跌落 |
| R5 | `/checkout?id=inst-1` 同上地址簿空；选 河北省→石家庄市 | `bash scripts/verify-3558.sh r5` | `docs/evidence/3558/R5-checkout-single-province.txt` | `R5_SINGLE_PROVINCE_THREE_SELECTS=1`、`R5_SINGLE_PROVINCE_GRID_THREE=1`、`R5_SINGLE_DISTRICT_SELECTABLE=1`、`R5_RENDER_FATAL=0`；末行 `RESULT: PASS` | 普通省份第三框误隐藏/网格变 2 列/无长安区 → 对应 token 跌落 |
| R6 | `/checkout`（批量，`cart_user-1` 非空），customerToken，`/user/addresses` GET 空 list；选 上海市→徐汇区 | `bash scripts/verify-3558.sh r6` | `docs/evidence/3558/R6-checkout-batch-municipal.txt` | `R6_BATCH_MUNICIPAL_TWO_SELECTS=1`、`R6_BATCH_MUNICIPAL_GRID_TWO=1`、`R6_RENDER_FATAL=0`；末行 `RESULT: PASS` | Batch 块未改仍 grid-cols-3/三 select → 前两 token 跌落 |
| R7 | `/checkout`（批量）同上；选 河北省→石家庄市 | `bash scripts/verify-3558.sh r7` | `docs/evidence/3558/R7-checkout-batch-province.txt` | `R7_BATCH_PROVINCE_THREE_SELECTS=1`、`R7_BATCH_PROVINCE_GRID_THREE=1`、`R7_BATCH_DISTRICT_SELECTABLE=1`、`R7_RENDER_FATAL=0`；末行 `RESULT: PASS` | Batch 普通省份第三框误隐藏/无长安区/网格错列 → 对应 token 跌落 |
| R8 | fix commit 后干净工作树；Node 22；`frontend-mobile` 全量 `npm run smoke`（含新增两文件 + 翻转后的 `register-address-3313` / `checkout-h5-scroll-3369` + `checkout-address-save-2774`）；`npx eslint src/pages/Register.jsx src/pages/Checkout.jsx` | `bash scripts/verify-3558.sh r8` | `docs/evidence/3558/R8-smoke-eslint.txt` | `R8_SMOKE_EXIT=0`、`R8_ESLINT_EXIT=0`、`R8_ESLINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 任一既有/新增 render 用例失败 → `R8_SMOKE_EXIT` 非 0；改动源文件出现 `no-undef` → `R8_ESLINT_NO_UNDEF` 非 0/`R8_ESLINT_EXIT` 非 0 |
| R9 | fix commit 后干净工作树；Node 22；`frontend-mobile` H5 Vite 生产构建 | `bash scripts/verify-3558.sh r9` | `docs/evidence/3558/R9-h5-build.txt` | `R9_H5_BUILD_EXIT=0`、`R9_H5_BUILD_BUNDLE=1`；末行 `RESULT: PASS` | 构建失败或缺少 `dist/index.html` 或 `dist/assets/*.js` → 对应 token 跌落 |

### Assertions

- headers：每份产物首行严格为 `# build=1.0.<fix 短码> # commit=<sha> # dirty=false`（`verify_lib_provenance 3558` 生成）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；runner/测试自检输出不得出现 `FAIL`、`ERROR`、`MISMATCH`、`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 `{R1_MUNICIPAL_TWO_SELECTS,R1_MUNICIPAL_NO_DISTRICT_OPTION,R1_MUNICIPAL_TWO_COLUMN,R1_LEGACY_EMPTY_THIRD_DETECTED,R1_RENDER_FATAL}`；R2 `{R2_PROVINCE_THREE_SELECTS,R2_PROVINCE_THREE_COLUMN,R2_DISTRICT_SELECTABLE,R2_MUNICIPAL_SWITCH_RESET,R2_RENDER_FATAL}`；R3 `{R3_SUBMIT_PROVINCE_MUNICIPAL,R3_SUBMIT_CITY_DISTRICT_LEVEL,R3_SUBMIT_DISTRICT_EMPTY,R3_SUBMIT_SAVE_OK,R3_RENDER_FATAL}`；R4 `{R4_SINGLE_MUNICIPAL_TWO_SELECTS,R4_SINGLE_MUNICIPAL_GRID_TWO,R4_SINGLE_SAVE_DISTRICT_EMPTY,R4_RENDER_FATAL}`；R5 `{R5_SINGLE_PROVINCE_THREE_SELECTS,R5_SINGLE_PROVINCE_GRID_THREE,R5_SINGLE_DISTRICT_SELECTABLE,R5_RENDER_FATAL}`；R6 `{R6_BATCH_MUNICIPAL_TWO_SELECTS,R6_BATCH_MUNICIPAL_GRID_TWO,R6_RENDER_FATAL}`；R7 `{R7_BATCH_PROVINCE_THREE_SELECTS,R7_BATCH_PROVINCE_GRID_THREE,R7_BATCH_DISTRICT_SELECTABLE,R7_RENDER_FATAL}`；R8 `{R8_SMOKE_EXIT,R8_ESLINT_EXIT,R8_ESLINT_NO_UNDEF}`；R9 `{R9_H5_BUILD_EXIT,R9_H5_BUILD_BUNDLE}`。
- derived values：R1/R2/R3/R4/R5/R6/R7 全部行为 token 为 1、`*_RENDER_FATAL=0`；R8 全部为 0；R9 `R9_H5_BUILD_EXIT=0`、`R9_H5_BUILD_BUNDLE=1`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 仅在 tracked 产品变更时判真；证据文件自身写入不算 dirty）；provenance 首行 build 短码 = fix commit 短码。
- negative：R1 synthetic 旧 3-select 空区夹具必须被检出；R1–R7 任一旧行为（空区框/固定三列/残留 district）出现时对应 token 跌落；R8 任一 smoke 用例或 ESLint 失败对应 exit 非 0；R9 构建失败或缺少 bundle 产物时 token 跌落。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3558.sh r1` | `docs/evidence/3558/R1-register-municipal.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_MUNICIPAL_TWO_SELECTS=1`、`R1_MUNICIPAL_NO_DISTRICT_OPTION=1`、`R1_MUNICIPAL_TWO_COLUMN=1`、`R1_LEGACY_EMPTY_THIRD_DETECTED=1`、`R1_RENDER_FATAL=0`（`render(` 断言） | 同左 5 个 token | 修前恒渲染第三框 → `R1_MUNICIPAL_TWO_SELECTS`/`R1_MUNICIPAL_NO_DISTRICT_OPTION` 跌落；宽度仍 25% → `R1_MUNICIPAL_TWO_COLUMN` 跌落；负例夹具未被检出 → `R1_LEGACY_EMPTY_THIRD_DETECTED` 跌落；渲染异常 → `R1_RENDER_FATAL` 非 0 | dev |
| R2 | `bash scripts/verify-3558.sh r2` | `docs/evidence/3558/R2-register-province.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_PROVINCE_THREE_SELECTS=1`、`R2_PROVINCE_THREE_COLUMN=1`、`R2_DISTRICT_SELECTABLE=1`、`R2_MUNICIPAL_SWITCH_RESET=1`、`R2_RENDER_FATAL=0` | 同左 5 个 token | 普通省份第三框被误隐藏或切直辖市未重置 → 对应行为 token 跌落；渲染异常 → `R2_RENDER_FATAL` 非 0 | dev |
| R3 | `bash scripts/verify-3558.sh r3` | `docs/evidence/3558/R3-register-submit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_SUBMIT_PROVINCE_MUNICIPAL=1`、`R3_SUBMIT_CITY_DISTRICT_LEVEL=1`、`R3_SUBMIT_DISTRICT_EMPTY=1`、`R3_SUBMIT_SAVE_OK=1`、`R3_RENDER_FATAL=0` | 同左 5 个 token | POST body 带残留区或 city 误写为直辖市名或未保存成功 → 对应 token 跌落；渲染异常 → `R3_RENDER_FATAL` 非 0 | dev |
| R4 | `bash scripts/verify-3558.sh r4` | `docs/evidence/3558/R4-checkout-single-municipal.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_SINGLE_MUNICIPAL_TWO_SELECTS=1`、`R4_SINGLE_MUNICIPAL_GRID_TWO=1`、`R4_SINGLE_SAVE_DISTRICT_EMPTY=1`、`R4_RENDER_FATAL=0` | 同左 4 个 token | Single 仍三框/固定 grid-cols-3 或保存 body district 非空 → 对应 token 跌落；渲染异常 → `R4_RENDER_FATAL` 非 0 | dev |
| R5 | `bash scripts/verify-3558.sh r5` | `docs/evidence/3558/R5-checkout-single-province.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_SINGLE_PROVINCE_THREE_SELECTS=1`、`R5_SINGLE_PROVINCE_GRID_THREE=1`、`R5_SINGLE_DISTRICT_SELECTABLE=1`、`R5_RENDER_FATAL=0` | 同左 4 个 token | 普通省份三框/三列/区可选任一丢失 → 对应 token 跌落；渲染异常 → `R5_RENDER_FATAL` 非 0 | dev |
| R6 | `bash scripts/verify-3558.sh r6` | `docs/evidence/3558/R6-checkout-batch-municipal.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_BATCH_MUNICIPAL_TWO_SELECTS=1`、`R6_BATCH_MUNICIPAL_GRID_TWO=1`、`R6_RENDER_FATAL=0` | 同左 3 个 token | Batch 仍三框/固定 grid-cols-3 → 对应 token 跌落；渲染异常 → `R6_RENDER_FATAL` 非 0 | dev |
| R7 | `bash scripts/verify-3558.sh r7` | `docs/evidence/3558/R7-checkout-batch-province.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R7_BATCH_PROVINCE_THREE_SELECTS=1`、`R7_BATCH_PROVINCE_GRID_THREE=1`、`R7_BATCH_DISTRICT_SELECTABLE=1`、`R7_RENDER_FATAL=0` | 同左 4 个 token | Batch 普通省份三框/三列/区可选任一丢失 → 对应 token 跌落；渲染异常 → `R7_RENDER_FATAL` 非 0 | dev |
| R8 | `bash scripts/verify-3558.sh r8` | `docs/evidence/3558/R8-smoke-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R8_SMOKE_EXIT=0`、`R8_ESLINT_EXIT=0`、`R8_ESLINT_NO_UNDEF=0`（含翻转后的既有 jsdom render 用例） | 同左 3 个 token | `npm run smoke` 任一用例失败 → `R8_SMOKE_EXIT` 非 0；ESLint 报错/`no-undef` → `R8_ESLINT_*` 非期望 | dev |
| R9 | `bash scripts/verify-3558.sh r9` | `docs/evidence/3558/R9-h5-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R9_H5_BUILD_EXIT=0`、`R9_H5_BUILD_BUNDLE=1` | 同左 2 个 token | 构建失败或缺少 `dist/index.html` / `dist/assets/*.js` → 对应 token 跌落 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3558/R1-register-municipal.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R2-register-province.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R3-register-submit.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R4-checkout-single-municipal.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R5-checkout-single-province.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R6-checkout-batch-municipal.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R7-checkout-batch-province.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R8-smoke-eslint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/R9-h5-build.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3558/pre-ready-3558.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | test | H5 `/register` jsdom `render(` + `fireEvent`：直辖市隐藏第三框/两列/旧形态负例 |
| R2 | test | H5 `/register` jsdom `render(`：普通省份三框/三列/切换直辖市重置 |
| R3 | test | H5 `/register` jsdom `render(` + POST 捕获：直辖市保存地址 district 空口径 |
| R4 | test | H5 Checkout Single jsdom `render(`：直辖市隐藏/两列/保存 district 空 |
| R5 | test | H5 Checkout Single jsdom `render(`：普通省份三框/三列/区可选 |
| R6 | test | H5 Checkout Batch jsdom `render(`：直辖市隐藏/两列 |
| R7 | test | H5 Checkout Batch jsdom `render(`：普通省份三框/三列/区可选 |
| R8 | test | 全量 page-smoke jsdom render 回归 + ESLint no-undef=0 |
| R9 | static | H5 Vite 生产构建 exit 0 + 产物存在 |

## Bug Reflection Matrix

| # | symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|---|
| B1 | H5 `/register` 直辖市选到区后仍显示空的第三个「区」下拉框 | 选北京市/上海市等直辖市 → 第二框选东城区/徐汇区 | `Register.jsx:214-230` 无条件渲染三个 `<select>`，未按 `districtNames.length` 隐藏 | 既有 `/register` 用例只验地址保存失败可见，未断言 select 数量与空 option | `pages/Checkout.jsx` Single/Batch 固定三列 + 常渲染区 select | UI 条件渲染（`hasDistrict`） | R1：修前 3 select（红），修复后 2 select（绿）；synthetic 旧夹具检出空第三框 | 新增 page-smoke 断言直辖市/普通省份/提交三路径 |
| B2 | 直辖市布局出现 25% 空白占位，控件排布不均 | 同上（无条件三列） | `Register.jsx` 固定宽度 50%/25%/25%；`Checkout.jsx` 固定 `grid-cols-3` | 无布局列数/宽度断言 | Checkout Single+Batch 固定 `grid-cols-3`；AddressManager 已动态 2/3 列 | 内联 width / grid class 动态切换 | R1/R2/R4-R7 断言宽度与 grid class | 布局断言随数据形态覆盖两列/三列 |
| B3 | 修复隐藏第三框可能误伤普通省份三框，或切回直辖市残留旧区 | 选河北省→石家庄市→长安区后再切北京市→东城区 | 若仅按 `province` 特判或不在 onChange/提交归一会遗留 state | 既有测试只有直辖市单路径，无普通省份/切换 | Checkout Single/Batch 同样需切换重置 | 统一 `hasDistrict=districtNames.length>0` + onChange 清空 + 提交归一 | R2/R3：普通省份 3 框与可选区、切直辖市后 2 框且提交 district 空 | 双路径 fixture 覆盖直辖市、普通省份与切换 |
| B4 | H5 注册保存的地址字段可能与小程序口径不一致（直辖市 district 非空） | 直辖市填表注册并保存收货地址 | 提交 body 直接使用 state `district`，隐藏控件后不可见残留值 | 旧 #3313 用例只断言保存失败提示，未断言 address body 字段值 | Checkout Single/Batch 新地址保存/配送字符串 | 提交前 `district: hasDistrict ? district : ''` 归一 | R3/R4 断言 POST body province/city/district 空 | 复用 addressFlow 的 district 可选语义并断言实际 body |
| B5 | H5 结算 Single 新地址直辖市也出现空第三下拉 | `/checkout?id=inst-1` 选上海市→徐汇区 | `Checkout.jsx:799-820` 固定 grid-cols-3 + 常渲染第三 select | #2774/#2979 只测保存错误分流，未断言 select 数与 grid | BatchCheckout `:1359-1380` 同代码复制 | SingleCheckout 条件渲染 + 动态 grid | R4：2 select + grid-cols-2 + 保存 district 空 | 新增 Checkout 双入口地区级联渲染测试 |
| B6 | H5 结算 Batch 新地址直辖市同样出现空第三下拉 | `/checkout` 批量选上海市→徐汇区 | `Checkout.jsx:1359-1380` 复制块未做动态隐藏 | 无 batch 地址地区渲染断言 | SingleCheckout | BatchCheckout 条件渲染 + 动态 grid | R6：2 select + grid-cols-2 | 与 Single 分别保留独立证据行，防只修一处 |
| B7 | 既有 #3369 H5 表单断言固化为恒三框（含未选省时的空「区」） | 打开 `/checkout` 新地址表单未选省 | 旧测试记录 H5 与 weapp 的「结构差异」，未随新语义更新 | 断言本身成为缺陷保护伞（绿测试掩盖旧行为） | weapp block 已有未选市 2 select 断言；register-address-3313 同样固化 3 | 同步翻转既有测试断言，保留 H5_FIELD_DISTRICT token 在普通省份路径 | R8 全量 smoke 绿；R4/R5 新断言双路径 | 计划列出被翻转断言清单并同批修改 |
| B8 | 旧注册测试 #3313 对直辖市 select 数量假设过时 | 上海市 fixture 注册地址保存用例 | `register-address-3313.test.jsx:53-54` 写死 `selects.length === 3` | 只关注保存失败提示，无地区级联断言 | checkout-h5-scroll-3369 初态三框断言 | 更新为直辖市 2 框并保留保存失败可见两用例/token | R8 复跑 register-address-3313 exit 0 且 REG_ADDR_H5_CASES_PASS token 保持 | 同批翻转旧断言并纳入 R8 回归 |
| B9 | 地区级联缺陷向其他 H5/weapp 地址表单扩散 | 新增/修改地址表单选择直辖市 | 历史上多处复制省市区三框实现，只有部分做了条件隐藏 | 无跨入口对照测试（Register/Checkout/AddressManager/weapp） | `AddressManager.jsx:131-185`、`pages-weapp/ProfileComplete.jsx:326-339`、`pages-weapp/Checkout.jsx:779-803,1310-1326` 已正确 | 本单修 H5 未动态三处（Register + Checkout×2）；weapp/AddressManager 作为参考实现不改 | R8 回归确认既有测试不破坏；R1-R7 覆盖全部 H5 入口 | 后续地址表单统一按 `districtNames.length > 0` 条件渲染 + 动态列 |

## Input Truth & Tool Preflight

- **Source of truth**：① 仓库 `origin/develop` @ `adbe643c1` 的真实源码与 `frontend-mobile/src/data/regions.json`（34 省，4 直辖市 children 为区级且其 children 为空）；② 参考实现 `pages-weapp/profile-complete/ProfileComplete.jsx:326-339`、`pages-weapp/Checkout.jsx:779-803,1310-1326`、`components/AddressManager.jsx:131-185`；③ 语义文档 `docs/spec/ui/ui.md:1880,1966`（district 可选）与 `docs/cases/h5-weapp-differences.md:52` A26（H5/weapp 地址语义一致）；④ Issue #3558 的 expected 三条（直辖市隐藏第三框、与 weapp 选择/提交口径一致、普通省份三框不回归）。
- **差异核对（开工即做）**：`git fetch origin --prune` 后核对 `git show origin/develop:frontend-mobile/src/pages/Register.jsx` 与 `.../pages/Checkout.jsx`；若 `origin/develop` 已存在等价的条件渲染/动态网格修复，停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不重复/覆盖。核对 `regions.json` 结构与测试断言一致（直辖市无第三级、河北省/石家庄市有区级）。
- **损坏输入拒绝规则**：测试直接使用真实 `regions.json`，不得用本地硬编码假数据替代；若 `regions.json` 缺省/结构变更导致 fixture 名称失配（上海市/徐汇区、河北省/石家庄市/长安区、北京市/东城区），测试判红而不是改期望。fetch stub 必须返回带 `code`/`data` 的 JSON；`/user/addresses` POST body 解析失败或未发出保存请求 → `R3_SUBMIT_SAVE_OK`/`R4_SINGLE_SAVE_DISTRICT_EMPTY` 判红。缺 `frontend-mobile/node_modules/.bin/vitest` 或 Node 22 → runner exit 2 基础设施错误，不得当 PASS；ESLint JSON/输出解析失败 → `R8_ESLINT_NO_UNDEF` 判红；构建产物缺失 → `R9_H5_BUILD_BUNDLE` 判红。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3558/plan.md --lint-plan`、`--checklist` 与 `bash ~/.config/opencode/scripts/plan-lint.sh --issue 3558 --require-gate-artifact docs/evidence/3558/plan.md`；`scripts/verify-3558.sh` 必须 `source scripts/verify-lib.sh` 并用 `verify_lib_finish 3558` 收尾；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22 自动探测（`~/.nvm/versions/node/v22*/bin`）。
- **静态扫描盲区**：本单不用源码 grep 替代 UI 证据；R1-R7 全部以 jsdom 真实 `render(` + `fireEvent` + DOM 断言产出；synthetic 旧 3-select 负例夹具单独证明检测器非恒真；`region` 切换后的异步 React 状态用 `waitFor` 等待 option 更新；`grid-cols-*` 断言检查实际容器 `className` 而非样式计算结果（jsdom 不计算 Tailwind CSS）。
- **核心文档一致性扫描**：按 `AGENTS.md ## Core Documents` 核对 `docs/spec/features.md` / `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/spec/permissions.md` / `docs/cases/h5-weapp-differences.md`——本单不新增/改变地址语义，只让 H5 页面向既有「district 可选 / 与小程序一致」口径收敛；`docs/cases/h5-weapp-differences.md` A26 已覆盖 H5/weapp 地址语义一致，无未登记新差异，无核心文档冲突，无需 `## Core Update`。
- **frontend-ui-interaction-check 内联执行**：本单不改 `navigate()`/路由/角色可见性（`Register` `/register`、`Checkout` `/checkout` 路由不变，均对顾客/H5 入口保持可达）；新增样式仅复用既有 Tailwind `grid-cols-2`/`grid-cols-3` 与内联 width，不新增 weapp 禁区类（`space-y/x`、分数类、变体/透明度/任意值类）；weapp 副本零改动，仅在 H5 页面生效。
- **light/heavy 说明**：`/analyze` 未执行 go test/build、npm、make、pre-ready 或 worktree；R1–R9 在 `/work` 由 heavy 结点生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 行为权威为 `target_semantics`：第三「区」控件仅在 `districtNames.length > 0` 时渲染，直辖市/未选到有区城市时不出现空占位，与 weapp ProfileComplete/AddressManager 一致 | Architect（本单） | Issue expected + 小程序参考实现 + `docs/spec/ui/ui.md:1880`（district 可选）已定义；同一语义在 Register 与 Checkout 两处单入口 | 若发现用户依赖旧 H5 恒三框占位行为 → 回 Architect 记录并调整，不静默保留空框 |
| D-2 一并修复 H5 `Checkout.jsx` SingleCheckout 与 BatchCheckout 两处同形态缺陷（Issue 明确「建议一并核对（如有同样问题）」），不改 weapp/AddressManager | Architect（本单） | 源码核对两处均固定 `grid-cols-3` + 常渲染区 select；weapp 与 AddressManager 已有正确条件实现 | 若审计认为 Checkout 超出本单范围 → 回 Architect 拆 Follow-up，不无计划扩大或回退已发现缺陷 |
| D-3 布局方案：Register 无区时省/市各 50% 两列；Checkout 网格按 `grid-cols-2` / `grid-cols-3` 动态切换；不保留空白第三列占位 | Architect（本单） | `Checkout.jsx` 现有 AddressManager 先例 `grid-cols-2/3`；Issue 要求「两列/合适宽度，不出现空白占位」 | 若视觉评审要求其他宽度 → 由 Architect 更新计划与测试期望行，不临时改断言 |
| D-4 提交口径归一：直辖市 `province=北京市/上海市, city=区级, district=''`；普通省份保留所选 district；Register 与 Checkout 保存/配送均使用归一后的地址 | Architect（本单） | 与 weapp ProfileComplete/Checkout 现有 state 重置行为、`addressFlow.mjs` district 可选判定一致；R3/R4 断言实际 POST body | 若真实后端拒绝空 district 或字段口径变化 → 回 Architect（plan_gap），不得静默改 body 语义 |
| D-5 既有断言翻转：`register-address-3313.test.jsx` 3→2 select（直辖市）；`checkout-h5-scroll-3369.test.jsx` H5 初态 3→2 select，并通过普通省份路径保留 `H5_FIELD_DISTRICT=1` token；同批修改并经 R8 全量 smoke 验证 | Architect（本单） | 两条断言与 #3558 新语义直接冲突；历史 `verify-3369.sh` 依赖的 `H5_FIELD_DISTRICT=1` 在普通省份路径仍成立 | 若审计要求保留旧断言 → 以 #3558 裁定为准并记录原因；不得保留与新语义相反的断言 |
| D-6 验证采用 jsdom `render(` + `fireEvent` + `@testing-library/react` 的真实渲染/DOM 断言，不用源码 grep/静态探针替代 UI 证据；全量 `npm run smoke` 与 H5 `npm run build` 作为独立行；synthetic 旧 3-select 夹具证明测试可红 | Architect（本单） | AGENTS 强制验证清单（frontend-mobile:`npm run smoke`；JS lint；独立 Issue 全量 build）与 #3046 证据合同 | 环境缺 Node 22/vitest/node_modules → `/work` 记基础设施阻塞（exit 2），不得降级为 static PASS |
| D-7 不新增/不改用户可见文案、不新增 i18n key、不改 API/路由/后端/数据库、不改 weapp/AddressManager；无核心文档修改 | Architect（本单） | Issue 仅要求 H5 表单条件显示与布局/提交口径；核心文档口径已一致 | 若发现新差异需扩大范围 → 另立 Follow-up，不在本单静默扩张 |

## Out of Scope

- 不改 `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/components/AddressManager.jsx`（现有实现已按 `districtNames.length > 0` 条件隐藏与动态列，作为参考实现）。
- 不改后端/API/数据库/迁移/权限/文案/i18n 资源；不改 `addressFlow.mjs` 必填与错误分流语义；不改注册成功/支付/身份证上传流程。
- 不处理与 #3558 无关的地址/结算缺陷（如其他错误分流、字段校验、UI 视觉重设计）；不新增地址表单抽象框架。
- 不改历史 `docs/evidence/**` 快照；不改 `scripts/verify-3369.sh` 等历史验证脚本本体（仅保持 `H5_FIELD_DISTRICT=1` token 在更新后的测试中成立）。
- 不做预发布/真机部署验证（本单纯 H5 jsdom 渲染 + 全量 smoke + H5 构建覆盖）。
- 不改核心文档（`docs/spec/**`、`docs/cases/h5-weapp-differences.md`）；若审计发现新未覆盖的 H5/weapp 差异 → 回 Architect 另立 Follow-up。

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/Register.jsx`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/scripts/page-smoke/register-region-3558.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-region-3558.test.jsx`
- `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx`
- `scripts/verify-3558.sh`

证据产物与计划：

- `docs/evidence/3558/plan.md`
- `docs/evidence/3558/R1-register-municipal.txt`
- `docs/evidence/3558/R2-register-province.txt`
- `docs/evidence/3558/R3-register-submit.txt`
- `docs/evidence/3558/R4-checkout-single-municipal.txt`
- `docs/evidence/3558/R5-checkout-single-province.txt`
- `docs/evidence/3558/R6-checkout-batch-municipal.txt`
- `docs/evidence/3558/R7-checkout-batch-province.txt`
- `docs/evidence/3558/R8-smoke-eslint.txt`
- `docs/evidence/3558/R9-h5-build.txt`
- `docs/evidence/3558/evidence.json`
- `docs/evidence/3558/pre-ready-3558.json`

### Workload

- Size: S
- Basis: 2 个 H5 页面源文件（条件渲染 + 动态列 + 提交归一）+ 2 个新增 jsdom 渲染测试 + 2 个既有测试断言同步翻转 + 1 个 9 行证据 runner；无后端/数据库/迁移/文案变更；风险集中在多入口（Register + Checkout Single/Batch）UI 渲染与既有断言翻转。
- Confidence: high

## Dependencies

Dependencies: none

## 被翻转的既有断言

| # | 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|---|
| 1 | `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx:53-54` | 选省「上海市」后 `document.querySelectorAll('select').length === 3` | 选省「上海市」→ 市「徐汇区」后 `length === 2`（无第三区 select）；`selects[0]` 省、`selects[1]` 市，后续填写与 `REG_ADDR_H5_CASES_PASS` token 保持 | #3558 target_semantics：直辖市无第三级区；旧断言保护了缺陷 |
| 2 | `frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx:168-195` | H5 新地址表单未选省时恒有 3 个 select，`selects[2]` 首项为「区」，直接输出 `H5_FIELD_DISTRICT=1` | 未选省时 `length === 2`（省/市，无区框）；随后选择「河北省」→「石家庄市」，断言第 3 个 select 出现且首项「区」，再输出 `H5_FIELD_DISTRICT=1`，保持后续详细地址/邮编断言 | 与 weapp 块/AddressManager 对齐；普通省份三框行为继续被断言覆盖 |

*Model: deepseek/deepseek-flash*

