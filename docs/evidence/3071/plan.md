## Accepted Plan (Rev 1) — #3071 [Core Update Required]：实名认证绿卡四行未分行（weapp/H5 同一 `.jsx`）

Issue: #3071 — [Bug] 实名认证绿色卡片文字未分行（weapp）：已认证/姓名/身份证/时间挤在一行
Checks-Index: v1

Tags: bug, code:frontend, code:cross-platform, weapp

> **Architect 裁定摘要（只读核对 `origin/develop` @ `6ed434a57`）**
>
> 1. **根因成立且已定位到四行**：`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:312-317` 的 `face_verified=true` 绿卡只给了字号/颜色（`312` 容器、`313` 标题、`314` 姓名、`315` 身份证、`316` 认证时间），
>    四个 `<Text>` **均无 `display:'block'`**；weapp `<text>` 与 H5 Taro shim `<Text>`→`span` 默认都是 **inline**，于是四段拼接成一行（Issue 截图逐字一致）。
>    附带后果：`314/316` 的 `marginTop: 4` 写在 inline 元素上**垂直方向无效**，即使不拼接也不会有行距。
> 2. **同文件同类缺陷已被修过两轮，本卡是漏网分支**（邻居核对，逐处见 §0）：
>    `#1811`（`EditProfile.jsx:325` 注释「weapp Text 不渲染 `\n`」）、`#2103`（commit `1f08879e6`，把 `pending_review`/`none`/`rejected` **三个警告分支**全部补 `display:'block'`，commit message 原文「提示区所有 Text 补 display:'block'」）、
>    `#2435`（`285/290`）、`#2837`（`borderStyle`）。当前文件 `display: 'block'` 命中 **12** 处，全部落在其它分支；绿卡 4 行命中 **0** —— 清扫时漏掉了 `faceVerified` 分支。
> 3. **规格早已有「分行」条款，缺的是实现**：`docs/cases/id-photos.md:261`「**分行**：提示区所有文本 `display:'block'`（H5 Taro shim 的 `<Text>`→inline span，不块级化会并作一行）」。
>    而页面级规格 `docs/spec/ui/ui.md:835`（§2.6.2 实名认证区块·已认证行）只列了「✅ 已认证 + 姓名 + 身份证掩码 + 认证方式 + 认证时间」，**没有逐行布局口径** —— 本单补这一条（Core Update）。
> 4. **修法取「钉死显式块级契约」而非换结构**：不改文案、不改容器、不加新组件、不加 `data-testid`、不动 H5/weapp 分支；
>    只给四个 `<Text>` 补 `display:'block'`，并给 `315`（身份证行）补 `marginTop: 4`，使四行行距一致（当前 314/316 有 4、315 无）。
> 5. **证据形态**：R1 = jsdom 真实 `render(` + `@testing-library` 双形态（weapp / H5）四行断言 + 「修前形态必红」自证伪；
>    R2 = `npm run build:weapp` 产物探针（解码 `\uXXXX` 后按**内容锚点窗口**断言 `display:"block"` 4/4 + 旧形态 0/4 自证伪 + 原生 HTML 标签 0）；
>    R3 = 规格/用例口径静态断言；R4 = 既有同页渲染用例回归（文件未改动）。真机像素观感不在本单证据面（见 Out of Scope 与 D9）。

### 0. 现状判定（逐条，`origin/develop` @ `6ed434a57`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `EditProfile.jsx:312` | `<View style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#bbf7d0' }}>` | **保持**（卡片容器、绿底、描边不变） |
| 2 | `EditProfile.jsx:313` | `<Text style={{ fontSize: 13, color: '#16a34a', fontWeight: '600' }}>✅ 已认证</Text>`：**无 `display`** | **本单主缺陷之一**（inline → 与后续三行拼接） |
| 3 | `EditProfile.jsx:314` | `<Text style={{ fontSize: 12, color: '#6b7280', marginTop: 4 }}>姓名：{realName}</Text>`：无 `display` | **本单主缺陷之一**（且 `marginTop` 在 inline 上无效） |
| 4 | `EditProfile.jsx:315` | `<Text style={{ fontSize: 12, color: '#6b7280' }}>身份证：{maskIdCard(idCardNo)}</Text>`：无 `display`、无 `marginTop` | **本单主缺陷之一**（行距口径也不一致） |
| 5 | `EditProfile.jsx:316` | `<Text style={{ fontSize: 12, color: '#9ca3af', marginTop: 4 }}>认证时间：{formatBeijingDateTimeShort(faceVerifiedAt)}</Text>`：无 `display` | **本单主缺陷之一** |
| 6 | `EditProfile.jsx:311` | `{faceVerified ? (...) : idVerifyStatus === 'pending_review' ? ... : ...}` | **保持**（三分支结构与渲染条件不变） |
| 7 | `EditProfile.jsx:318-354` | 警告态三分支：`320/321/329/330/337/338/345/346` 均已有 `display:'block'`（#2103 沉淀） | 参照口径，**不改** |
| 8 | `EditProfile.jsx:275/285/290/303` | 第二证件区块：`display:'block'`（#2435/#2103） | 参照口径，**不改** |
| 9 | `EditProfile.jsx:37/378-381` | `formatBeijingDateTimeShort`（`utils/format.js:33-40`）→ 当年 `M月D日 HH:mm`；`maskIdCard` 保留前 3 + 后 4 | **保持**（断言不写死具体日期，见 D6） |
| 10 | `/users/me` 响应（`backend/handlers/user_staff.go:1808-1833`） | `id_card_no` 由后端 `maskIdCardNo`（`:1954-1961`）**已脱敏**；前端 `maskIdCard` 再跑一次 → 前 3 + 11 个 `*` + 后 4，**幂等**（首 3/末 4 不变） | **不改**（非缺陷；登记于 Bug Reflection Matrix） |
| 11 | `frontend-mobile/src/pages/profile/edit/index.tsx` | `export { default } from '../../../pages-weapp/profile/edit/EditProfile'`（H5 薄壳直接复用同一 `.jsx`） | **保持**：H5 与 weapp 同源，本单零跨端分叉 |
| 12 | `docs/cases/id-photos.md:258-263` | 「编辑资料页实名提示（#2103 优化口径）」已写「分行：提示区所有文本 `display:'block'`」 | **保持**（本单修复正是在补这条既有条款） |
| 13 | `docs/spec/ui/ui.md:831-836` | §2.6.2 实名认证区块表：已认证行只列内容，**无逐行布局口径** | **新增**一条分行条款（Core Update） |
| 14 | `frontend-mobile/scripts/page-smoke/*.test.jsx` | `grep "✅ 已认证"` = **0** 命中（`second-doc-type-fallback-2435` 只断言第二证件四态） | 无被翻转的既有断言；本单新增用例覆盖绿卡 |
| 15 | `frontend-mobile/dist-weapp/pages-weapp/profile/edit/index.js`（工作树现存旧产物） | 绿卡四节点编译为 `style:{...,fontWeight:"600"},children:"✅ 已认证"` 等，**均无 `display:"block"`**；同页 `pending_review` 分支含 `display:"block"` | 探针锚点可用；同时是「修前形态必红」的实证来源 |

**结论**：本单 = 一个卡片块的四个内联样式补齐（全部落在共享 `.jsx`）+ 一条页面级规格口径 + 一层可证伪渲染/产物证据；
零后端、零接口、零文案、零新增控件、零跨端分叉。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:312-317`（唯一绿卡渲染点；`grep -c "✅ 已认证" ` 该文件 = 2，业务渲染点仅 1 处，另一处是第二证件「已认证（类型由平台核定）」）；
  2. 既有分行口径：`docs/cases/id-photos.md:261`；同文件 12 处 `display: 'block'`（`grep -c "display: 'block'" ` = 12）；
  3. 页面规格：`docs/spec/ui/ui.md` §2.6.2（`:808` 起，实名认证区块 `:831-840`）；
  4. 数据真值：`GET /api/users/me` 返回 `face_verified` / `real_name` / `id_card_no`（**已脱敏**）/ `face_verified_at`（`backend/handlers/user_staff.go:1808-1833`）；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components`→`src/taro-shim.js` + `scripts/page-smoke/setup.js`）、`scripts/page-smoke/harness.jsx`（`captureRender` 捕获渲染期致命错误）、`scripts/page-smoke/second-doc-type-fallback-2435.test.jsx`（真实 `render(` 同一页面的既有手法）；
  6. 证据基建：`scripts/verify-lib.sh`（provenance / `verify_lib_finish` 对账）、`scripts/verify-3065.sh`（r4 产物探针 + `heavy-run.sh` 手法）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `sed -n 313,316p frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx | grep -c "display: 'block'"` = 0（修前：绿卡四行无块级化）；
  2. `grep -c "display: 'block'" frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` = 12（修后应为 16）；
  3. `grep -rn "✅ 已认证" frontend-mobile/scripts/page-smoke` = 0 命中（修前：无既有断言会被翻转）；
  4. `test ! -f frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx` 且 `test ! -f scripts/verify-3071.sh`（修前：无用例、无 runner）；
  5. `grep -c "编辑资料页实名提示（#2103 优化口径）" docs/cases/id-photos.md` = 1（既有分行条款在位）；
  6. `grep -c "已认证（\`face_verified=true\`）" docs/spec/ui/ui.md` = 1（规格行在位，待补布局口径）；
  7. `grep -c 'id_card_no":              maskIdCardNo' backend/handlers/user_staff.go` ≥ 1（后端已脱敏 → 前端二次掩码幂等，不作为本单缺陷）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 四行文案逐字固定（`✅ 已认证` / `姓名：` / `身份证：` / `认证时间：`）；任何改文案的实现判红；
  2. 四行顺序固定（标题 → 姓名 → 身份证 → 时间）；换序判红；
  3. `faceVerified=false` 时**不得**渲染绿卡（不得把分行改造泄漏到警告态/未认证态）；
  4. `realName` / `idCardNo` / `faceVerifiedAt` 为空时对应行不渲染（既有条件渲染保持，不得改成占位串）；
  5. 身份证展示必须是掩码（前 3 + 11 个 `*` + 后 4），不得输出明文。
- **工具盲区（登记）**
  1. **jsdom 不做布局**：R1 断言的是**显式块级契约**（每行 `style.display === 'block'`）与 DOM 行独立性，不是像素位置；几何由 R2 产物探针 + 规格条款共同钉住。
  2. **jsdom 无法区分 weapp `<text>`**：`taro-shim` 把 `Text` 映射为 `span`。因此 R1 的双形态只证明「组件不按平台分支、四行契约一致」，weapp 侧能否保留内联 `display` 由 R2 承担（`#3065` R4 同法）。
  3. **weapp 产物模板化 + 中文转义**：`dist-weapp` 的 wxml 只有 `<import base.wxml>`，静态节点在编译产物 JS 且中文被转义为 `\uXXXX`；探针必须先解码再按**内容锚点 + 窗口**断言，禁止整文件 grep（同文件警告分支已含 `display:"block"`，整文件 grep 恒真）。
  4. `npm run build:weapp` 需 Node 22（Taro v4 在 Node 24 下 ESM 报错），且必须清缓存重建（Taro v4 filesystem cache）。
  5. `formatBeijingDateTimeShort` 依赖「当年」判定 → 断言不得写死日期串（跨年即假红）。
  6. 真机像素观感无法在本单机器内证明（见 D9 / Out of Scope）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 绿卡四行的换行 | 四个 inline `Text` 拼接成一行 | **翻转**：四行各为块级盒（`display:'block'`） | Issue 期望 + §0 第 2-5 条 |
| F2 | 四行行距 | 314/316 有 `marginTop:4`（inline 无效），315 无 | **钉死**：315 补 `marginTop:4`，四行间距一致 | Issue 期望「四行分别显示」 |
| F3 | 四行文案与顺序 | `✅ 已认证` / `姓名：` / `身份证：` / `认证时间：` | **逐字保持** | Issue 期望 |
| F4 | 身份证展示 | 后端已脱敏 + 前端 `maskIdCard`（幂等） | **保持** | §0 第 10 条 |
| F5 | 绿卡渲染条件 | `faceVerified` 真 | **保持**（警告态/未认证态不渲染绿卡） | §0 第 6 条 |
| F6 | 警告态三分支样式 | 已 `display:'block'`（#2103） | **不动** | §0 第 7 条 |
| F7 | 第二证件区块样式 | 已 `display:'block'`（#2435） | **不动** | §0 第 8 条 |
| F8 | 卡片容器（绿底/描边/圆角/内边距） | `#f0fdf4` / `#bbf7d0` / 8 / 12 | **保持** | §0 第 1 条 |
| F9 | H5 与 weapp 呈现 | 同一 `.jsx`（H5 薄壳 re-export） | **保持同源**：不新增平台分支 | §0 第 11 条 |

- **被翻转的既有断言：无。** `grep -rn "✅ 已认证" frontend-mobile/scripts/page-smoke` = 0 命中；`second-doc-type-fallback-2435.test.jsx` 断言的是第二证件四态，与本卡无关（本单不改该文件，R4 证明未回归）。

### 3. 变更点（逐文件，含验证方式）

**B1 `EditProfile.jsx:313-316` 绿卡四行块级化**：每个 `<Text>` 的 `style` 增加 `display: 'block'`；`315`（身份证行）同时补 `marginTop: 4`，使四行行距统一为 4。
文案、颜色、字号、条件渲染（`realName &&` / `idCardNo &&` / `faceVerifiedAt &&`）**逐字/逐条件保持**。验证：R1（四行 `display==='block'` + 顺序 + 文案 + 合并串负例）+ R2（产物锚点窗口 4/4）。

**B2 新增 `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`**（jsdom 真实 `render(` + `@testing-library/react`，沿用 `harness.jsx` 的 `captureRender` 与 `second-doc-type-fallback-2435` 的 mock 手法）：
- 夹具 `USER_VERIFIED_FACE`：`{ face_verified: true, real_name: '林维训', id_card_no: '350*********3619', face_verified_at: '2026-12-05T03:57:00+08:00', name/nickname/phone/email 同 2435 夹具 }`；
- 定位方式（不依赖新增 `data-testid`）：在 `document` 中找 `textContent` 以 `✅ 已认证` 开头且包含 `认证时间：` 的容器，取其直接子 `span`；
- 断言：行数 = 4；四行文本依次为 `✅ 已认证` / `姓名：林维训` / `身份证：` + `350` + `'*'.repeat(11)` + `3619` / 以 `认证时间：` 开头且长度 > `认证时间：`；每行 `element.style.display === 'block'`；
- 负例一（合并串）：不存在任一元素，其 `textContent` 同时含 `已认证姓名` 或同时含 `姓名：` 与 `身份证：`；
- 负例二（修前形态自证伪）：渲染与 `313-316` 修前等价的四个无 `display` 的 `Text`，同一守卫必须判红（`display !== 'block'`）；
- 双形态：同一组件在 `env.isMiniProgram` 真/假两种取值下各跑一次四行断言（emitting `IDENTITY_CARD_LINES_WEAPP` / `IDENTITY_CARD_LINES_H5`）；
- 输出 token（`process.stdout.write`，page-smoke setup 已 mock `console.log`）：`IDENTITY_CARD_LINES_WEAPP` / `IDENTITY_CARD_LINES_H5` / `IDENTITY_MERGE_ABSENT` / `IDENTITY_PRE_FIX_RED` / `IDENTITY_VITEST_EXIT`（由 runner 汇总）。
验证：R1。

**B3 新增 `scripts/verify-3071.sh`**：`r1`–`r4` 四个子命令，`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3071`，末行由 `verify_lib_finish 3071` 输出 `RESULT:`；重命令（vitest / `npm run build:weapp`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`。
- `r1`：跑 B2 用例并汇总 token（`IDENTITY_VITEST_EXIT` 取 vitest 退出码）；
- `r2`：`rm -rf frontend-mobile/dist-weapp` 后 Node 22 `npm run build:weapp`（`WEAPP_BUILD_EXIT`）；对 `frontend-mobile/dist-weapp/pages-weapp/profile/edit/index.js` **解码 `\uXXXX`** 后按四个内容锚点（`children:"✅ 已认证"` / `children:["姓名：",` / `children:["身份证：",` / `children:["认证时间：",`）各取前 200 字符窗口，断言窗口内含 `display:"block"`，计数 `PRODUCT_LINES_BLOCK`（期望 4）；对**内嵌的修前编译片段**跑同一窗口函数，期望 0 → `PRODUCT_OLD_FORM_ABSENT`（自证伪）；对 `dist-weapp/pages-weapp/profile/edit/index.wxml` 断言原生 HTML 标签数 `NATIVE_HTML_TAGS`（期望 0）；
- `r3`：静态断言 `docs/spec/ui/ui.md` 新增「已认证卡片分行（#3071）」条款（含 `display:'block'`、禁连写、与 cases 条款同源）→ `UI_CARD_LINES_SPEC`；`docs/cases/id-photos.md` 的「分行」条款仍在（未被削弱）→ `CASES_BLOCK_RULE_PRESENT`；
- `r4`：跑既有同页渲染用例（`second-doc-type-fallback-2435.test.jsx`，本单不修改）→ `EDITPROFILE_REGRESSION_FILES` / `EDITPROFILE_REGRESSION_EXIT`；并以 `git diff --name-only` 证明该用例文件未被本单改动 → `EDITPROFILE_REGRESSION_UNCHANGED`。
验证：R1–R4 各自产物。

**B4 `docs/spec/ui/ui.md` §2.6.2（`:836` 之后、`2.6.2a` 之前）新增条款**：
`**已认证卡片分行（#3071）**：`face_verified=true` 的四行（✅ 已认证 / 姓名 / 身份证掩码 / 认证时间）必须**逐行分列**——每行 `<Text>` 显式 `display:'block'`（weapp `<text>` 与 H5 Taro shim `<Text>`→`span` 默认 inline，且 `marginTop` 对 inline 元素垂直方向无效）；文案与顺序固定，**禁止**出现「已认证姓名：…身份证：…认证时间：…」连写。与 `docs/cases/id-photos.md`「编辑资料页实名提示（#2103 优化口径）」的「分行」条款同源，H5 与 weapp 共用同一 `.jsx`。`
验证：R3。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 绿卡四行块级契约 + 顺序/文案 + 合并串负例 + 修前形态自证伪（jsdom 真实 `render(`） | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx` | `bash scripts/verify-3071.sh r1` | `face_verified=true`（对照：修前四行形态组件、`face_verified=false` 不渲染绿卡） | H5/weapp 共用 `.jsx`（jsdom 双形态渲染，`@tarojs/components`→`taro-shim`） | `IDENTITY_CARD_LINES_WEAPP=4`、`IDENTITY_CARD_LINES_H5=4`、`IDENTITY_MERGE_ABSENT=1`、`IDENTITY_PRE_FIX_RED=1`、`IDENTITY_VITEST_EXIT=0` | R1（`docs/evidence/3071/R1-render-lines.txt`） |
| R2 weapp 构建产物探针：四个锚点窗口均含 `display:"block"`、旧形态 0/4 自证伪、原生 HTML 标签 0 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`dist-weapp` 的 profile/edit 页面编译产物 | `bash scripts/verify-3071.sh r2` | `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`；内容锚点 + 窗口断言 | weapp | `WEAPP_BUILD_EXIT=0`、`PRODUCT_LINES_BLOCK=4`、`PRODUCT_OLD_FORM_ABSENT=1`、`NATIVE_HTML_TAGS=0` | R2（`docs/evidence/3071/R2-weapp-artifact.txt`） |
| R3 规格口径：§2.6.2 新增分行条款；既有 cases 分行条款未被削弱 | `docs/spec/ui/ui.md` | `bash scripts/verify-3071.sh r3` | 修后文档 | 文档（`evidence_type: static`） | `DOCS_EXIT=0`、`UI_CARD_LINES_SPEC=1`、`CASES_BLOCK_RULE_PRESENT=1` | R3（`docs/evidence/3071/R3-docs.txt`） |
| R4 既有同页渲染用例回归（文件未被本单改动） | `scripts/verify-3071.sh`（`r4` 复用 #2435 第二证件用例） | `bash scripts/verify-3071.sh r4` | 修后 HEAD，同一 vitest 配置 | H5（jsdom 渲染） | `EDITPROFILE_REGRESSION_FILES=1`、`EDITPROFILE_REGRESSION_EXIT=0`、`EDITPROFILE_REGRESSION_UNCHANGED=1` | R4（`docs/evidence/3071/R4-editprofile-regression.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3071.sh r1 > docs/evidence/3071/R1-render-lines.txt` | `docs/evidence/3071/R1-render-lines.txt` | exit 0；首行 provenance；含 `IDENTITY_CARD_LINES_WEAPP=4`、`IDENTITY_CARD_LINES_H5=4`、`IDENTITY_MERGE_ABSENT=1`、`IDENTITY_PRE_FIX_RED=1`、`IDENTITY_VITEST_EXIT=0`；末行 `RESULT: PASS` | 5 个 token 均为期望值 | 任一行去掉 `display:'block'` → 该形态行数变 0/3；保留四行但拼进同一 `Text` → `IDENTITY_MERGE_ABSENT` 变 0；把修前形态误判为已修复 → `IDENTITY_PRE_FIX_RED` 变 0；把 `face_verified=false` 也渲染绿卡 → 绿卡断言失败；vitest 失败 → `IDENTITY_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3071.sh r2 > docs/evidence/3071/R2-weapp-artifact.txt` | `docs/evidence/3071/R2-weapp-artifact.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`PRODUCT_LINES_BLOCK=4`、`PRODUCT_OLD_FORM_ABSENT=1`、`NATIVE_HTML_TAGS=0`；末行 `RESULT: PASS` | 4 个 token 均为期望值 | `build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；样式未进 weapp 产物（例如仅写 H5 分支）→ `PRODUCT_LINES_BLOCK` 小于 4；探针窗口可被旧形态命中（不可证伪）→ `PRODUCT_OLD_FORM_ABSENT` 变 0；该页 wxml 出现原生 `div`/`span` 等标签 → `NATIVE_HTML_TAGS` 大于 0 | dev |
| R3 | `bash scripts/verify-3071.sh r3 > docs/evidence/3071/R3-docs.txt` | `docs/evidence/3071/R3-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`UI_CARD_LINES_SPEC=1`、`CASES_BLOCK_RULE_PRESENT=1`；末行 `RESULT: PASS` | 3 个 token 均为期望值 | 规格未加分行条款 → `UI_CARD_LINES_SPEC` 变 0；条款缺 `display:'block'` 或未写禁连写 → `UI_CARD_LINES_SPEC` 变 0；把 `docs/cases/id-photos.md` 的既有「分行」条款删改为「可分行」→ `CASES_BLOCK_RULE_PRESENT` 变 0 | dev |
| R4 | `bash scripts/verify-3071.sh r4 > docs/evidence/3071/R4-editprofile-regression.txt` | `docs/evidence/3071/R4-editprofile-regression.txt` | exit 0；首行 provenance；含 `EDITPROFILE_REGRESSION_FILES=1`、`EDITPROFILE_REGRESSION_EXIT=0`、`EDITPROFILE_REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 均为期望值 | 既有用例失败 → `EDITPROFILE_REGRESSION_EXIT` 非 0；改了该用例以适配本单 → `EDITPROFILE_REGRESSION_UNCHANGED` 变 0；删掉用例文件 → `EDITPROFILE_REGRESSION_FILES` 变 0 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token` = 员工 token；`apiFetch('/users/me')` 桩返回 `fixtures.user + { face_verified:true, real_name:'林维训', id_card_no:'350*********3619', face_verified_at:'2026-12-05T03:57:00+08:00' }`；`env.isMiniProgram` 真/假各一轮；对照组件 = 修前四行形态 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/identity-card-lines-3071.test.jsx`（包装于 `scripts/verify-3071.sh r1`） | `docs/evidence/3071/R1-render-lines.txt` | 绿卡存在且行数 4；四行文本按序等于 `✅ 已认证` / `姓名：林维训` / `身份证：` + 前3 + 11×`*` + 后4 / 以 `认证时间：` 开头；每行 `style.display === 'block'`；无元素同时含 `姓名：` 与 `身份证：`；修前形态守卫判红；`face_verified=false` 时无绿卡 | 回退任一行到修前形态 → 该形态行数 < 4 且 `IDENTITY_PRE_FIX_RED` 失配；四行合并成单个 `Text` → `IDENTITY_MERGE_ABSENT` 变 0 |
| R2 | fix commit 的 `EditProfile.jsx` + `rm -rf dist-weapp` 后重建产物 | `cd frontend-mobile`（Node 22）`npm run build:weapp` 后由 `scripts/verify-3071.sh r2` 对 `pages-weapp/profile/edit/index.js` 做锚点探针 | `docs/evidence/3071/R2-weapp-artifact.txt` | 四个内容锚点各前 200 字符窗口均含 `display:"block"`（合计 4）；同一窗口函数对修前片段返回 0；该页 wxml 原生 HTML 标签 0 | 锚点窗口用整文件 grep 代替 → 自证伪项判红（同文件警告分支已含 `display:"block"`）；样式只写进 H5 分支 → `PRODUCT_LINES_BLOCK` < 4 |
| R3 | 修后 `docs/spec/ui/ui.md` §2.6.2 + 未改动的 `docs/cases/id-photos.md` | `bash scripts/verify-3071.sh r3` | `docs/evidence/3071/R3-docs.txt` | 规格含「已认证卡片分行（#3071）」；含 `display:'block'`；含禁「已认证姓名：…身份证：…」连写；含与 cases 条款同源表述；cases「分行」条款仍在 | 条款缺失 → `UI_CARD_LINES_SPEC` 变 0；删掉 cases 既有条款 → `CASES_BLOCK_RULE_PRESENT` 变 0 |
| R4 | fix commit 上未改动的既有同页用例 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/second-doc-type-fallback-2435.test.jsx`（包装于 `scripts/verify-3071.sh r4`） | `docs/evidence/3071/R4-editprofile-regression.txt` | 该用例退出 0；`git diff --name-only` 不含该用例文件 | 修改该用例以适配本单 → `EDITPROFILE_REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改） |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3071`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3071` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：块级契约与顺序/文案只由 R1（jsdom `render(`）承担；weapp 产物存活只由 R2 承担；规格口径只由 R3 承担；回归只由 R4 承担。禁止用「构建通过」「源码 grep 到 `display`」替代 R1/R2。
- **用户面语义**：R1/R2 的断言对象是用户可见文案（`✅ 已认证` / `姓名：` / `身份证：` / `认证时间：`）与其盒级契约，不是 `className` 拼写。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3071/R1-render-lines.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3071/R2-weapp-artifact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3071/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3071/R4-editprofile-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3071/pre-ready-3071.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3071/evidence.json`：`schema_version=1`、`issue=3071`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `@testing-library`（双形态四行 / 合并串负例 / 修前形态自证伪） |
| R2 | static | weapp 构建产物内容锚点窗口探针（非 `render(`；由 Decision Lock D8 的 UI static exemption 承接） |
| R3 | static | 文档口径静态断言（非 UI 行） |
| R4 | render | 既有 jsdom 渲染用例回归 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一块级契约**：四行的换行由「每行 `<Text>` 显式 `display:'block'`」表达；不接受「靠容器 `flexDirection: column` 或 `white-space` 兜底」的替代（容器是普通 `View`，weapp 下 Text 仍 inline） | Architect（单一判定：换行必须显式，不依赖平台默认盒模型） |
| D2 | **不加 `data-testid`、不换 `<View>` 包裹**：定位靠文案锚点（R1 用 `textContent` 前缀，R2 用编译产物内容锚点）。理由：产品 diff 必须最小，且 `data-*` 会扩大 weapp 属性面 | Issue 期望「只修分行」+ 最小变更 |
| D3 | **`315` 补 `marginTop: 4`**：使四行行距统一（当前 314/316 有、315 无）；不引入 `lineHeight` 改写（避免 #暖心提示 的「数字=倍数」陷阱） | §0 第 3/4 条 |
| D4 | **不改文案、不改渲染条件、不动警告态/第二证件区块**：本单只补绿卡四行块级化 | 最小变更 + §0 第 6/7/8 条 |
| D5 | **不渲染「认证方式」**：`ui.md:835` 列了该项，`/api/users/me` 也返回 `face_verify_method`，但当前实现未渲染 —— 该差异在 #3071 报告前即存在，属另一议题（需产品定文案「微信自动核身/人工审核」）。本单**不扩面**、也不修改 `ui.md:835` 既有表述；是否另立 Issue 由 Owner 决定 | §0 第 10 条 + Out of Scope |
| D6 | **断言不写死日期**：`formatBeijingDateTimeShort` 按「当年」切换格式，R1 只断言「以 `认证时间：` 开头且非空」 | `utils/format.js:33-40` |
| D7 | **不跑全量套件**：本单只跑 R1/R2/R3/R4 行级命令；`go build ./...` 本地编译冒烟；`go test ./...`、全量 `npm run smoke` 与 `build:weapp` 之外的批次门禁由 Gate-Board #2450 承担（`build:weapp` 本身是 R2 的证据来源，属本单必要命令） | #2651 吞吐规则 |
| D8 | **UI static exemption**：R2/R3 的断言对象是构建产物/文档（`evidence_type: static`），不适用 `render(` 形状要求；本豁免由 Architect 在计划中显式给出（Owner 复核）。R1/R4 仍是行为级 `render(` 证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D9 | **真机像素观感不在本单证据面**：本单入口不新增控件、不改交互，块级契约由 R1 断言、weapp 产物存活由 R2 断言；真机复核并入在跑的 weapp 真机核心测试计划（#3050，`testPlan` + `waitForConfirm`），本单不另开跟踪 Issue | #3050 现状 + §0 第 15 条 |
| D10 | `historical_baseline` = 修前「四行均无 `display`（inline 拼接）」；`target_semantics` = 修后「四行块级」。本单**只允许** target 口径进入断言；历史基线仅用于 R1/R2 的负例自证伪 | 本计划锁定（避免两套口径混用） |
| D11 | selector 输出 `WARN:CHECK_UNKNOWN_TAG status:todo` / `bug` / `code:frontend` / `code:cross-platform` / `weapp` 与 `WARN:CHECK_CAP dropped=...`：前五者为 GitHub 分类/自定义标签，不映射检查模块；`CHECK_CAP` 丢弃项（`contract-check` / `core-doc-check` / `frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `ux-walkthrough` 等）本单不适用（无新增交互组件、无富文本、无多语言新增、无 presentation contract 扩展、无 API 契约变更），已在此显式登记，不静默忽略。`core-doc-check` 虽被 cap 丢弃，本单仍按 AGENTS.md「核心文档」要求给出 `## Core Update` | `scripts/select-checks.sh` 输出 |

### 11. Out of Scope

- **不渲染「认证方式」**（`face_verify_method`）：`ui.md:835` 与实现差异属另一议题（D5）；本单不改该行表述、不加字段。
- 不做全仓 `<Text>` 块级化普查：同类缺口的系统性治理属于既有 `#1832` 类内联收敛面；本单只补 #3071 报告的这一张卡（并在 Bug Reflection Matrix 记录同类路径）。
- 不改警告态三分支（`318-354`）与第二证件区块（`250-307`）的任何样式/文案（#2103/#2435 已定口径）。
- 不改卡片容器配色/圆角/描边（`#f0fdf4` / `#bbf7d0` / 8 / 12）与 `borderStyle`（#2837 已修）。
- 不改 `docs/cases/id-photos.md`（其「分行」条款已是本单依据，未被削弱由 R3 断言）。
- 不新增 i18n 键：文案已存在且逐字不变（移动端文案当前为内联中文，本单不引入第二种口径）。
- 不做真机截图回执：并入在跑的 weapp 真机核心测试计划 #3050（D9），本单不新开跟踪 Issue。
- 不跑 `go test ./...` / 全量 `npm run smoke`（批次门禁 #2450，D7）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`（B1：绿卡四行补 `display:'block'`，`315` 补 `marginTop:4`）
- `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`（新增：R1 双形态四行契约 / 合并串负例 / 修前形态自证伪）
- `scripts/verify-3071.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§2.6.2 新增「已认证卡片分行（#3071）」条款）
- `docs/evidence/3071/plan.md`（本计划存档）
- `docs/evidence/3071/R1-render-lines.txt`
- `docs/evidence/3071/R2-weapp-artifact.txt`
- `docs/evidence/3071/R3-docs.txt`
- `docs/evidence/3071/R4-editprofile-regression.txt`
- `docs/evidence/3071/evidence.json`
- `docs/evidence/3071/changed-files.txt`
- `docs/evidence/3071/work-summary.md`
- `docs/evidence/3071/pre-ready-3071.json`

### Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 绿卡四行并作一行 | `face_verified=true` 进入编辑资料页 | 四个 `<Text>` 未显式 `display:'block'`；weapp `<text>` / H5 shim `span` 默认 inline | 既有用例用 `textContent` 断言文案，拼接不改变 `textContent` | 同文件 12 处已块级化分支（#2103/#1811/#2435） | JSX 内联样式（共享 `.jsx`） | R1 修前形态守卫必红 → 修后四行块级 | `ui.md` §2.6.2 落「多行卡片必须逐行块级」条款 |
| 行距缺失（4px 不生效） | 同上 | `marginTop` 写在 inline 元素上，垂直 margin 无效 | 无任何断言检查样式值 | `314` / `316` 同样问题 | 同上 | R1 断言每行 `display==='block'`（块级后 margin 才生效） | 规格条款写明「`marginTop` 对 inline 无效」 |
| 样式未进 weapp 产物 | `build:weapp` 编译 | 若只改 H5 分支/条件样式，weapp 产物无该样式 | 无产物探针，`build exit 0` 被当作通过 | 其它页（#3065 R4 同法） | 构建产物 | R2 `PRODUCT_LINES_BLOCK` 4（修前 0） | 产物锚点探针进证据合同；真机走查走 #3050 |
| H5 / weapp 分叉风险 | 同一组件双端渲染 | 若为某一端写平台分支样式，两端不一致 | 无跨端一致性断言 | `src/pages/profile/edit/index.tsx` 薄壳直接 re-export | 共享 `.jsx` | R1 双形态各 4 行 | 禁止两端分叉实现（AGENTS.md 强制） |
| 文案/顺序漂移 | 后续改动重排四行 | 无固定顺序契约 | 无人断言顺序 | 其它状态卡片（警告态三分支） | 规格 + 测试 | R1 顺序断言 + R3 规格条款 | `ui.md` 写明「文案与顺序固定」 |
| 身份证明文泄漏风险 | 掩码逻辑被改写 | 前端 `maskIdCard` 与后端 `maskIdCardNo` 双跑（幂等） | 无掩码格式断言 | 员工端审核队列（另有口径） | 前端展示层 | R1 断言前 3 + 11×`*` + 后 4 | 规格写明掩码格式，断言固定星号数 |
| 「已认证」状态不可读（对比度/可辨识） | 绿卡四行拼接 | 同上（视觉可读性被单行破坏） | 无渲染断言 | 无 | 同上 | R2 产物 + #3050 真机 | 真机走查覆盖视觉观感 |
| #2103 清扫漏分支（历史同类） | 批量补 `display:'block'` 时按「警告态」枚举 | 清扫按状态分支枚举，漏掉 `faceVerified` 绿卡 | 清扫无「本文件所有多行 Text」穷举口径 | `#1811` / `#2435` / `#2837` 三轮同类 | 流程（计划模板） | 本单 R1/R2 红绿 | 计划要求「同文件同类路径逐处核对」并写入 §0 |

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3071.sh r1`（jsdom 双形态四行）/ `r2`（weapp 产物锚点探针）/ `r3`（规格口径）/ `r4`（同页用例回归）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3071 --summary-file docs/evidence/3071/work-summary.md --changed-files docs/evidence/3071/changed-files.txt --evidence-file docs/evidence/3071/evidence.json --report docs/evidence/3071/pre-ready-3071.json`
- 全量：`go build ./...` 编译冒烟本地执行（仅 compiles 本单无 Go 改动）；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D7）；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行。

### Workload

- Size: M
- Basis: 4 个交付文件（1 个产品文件 `EditProfile.jsx`、1 个新增渲染用例、1 个证据 runner、1 份核心文档 `ui.md`）+ 4 条证据行（含 1 次 weapp 构建）；无后端、无 migration、无 API 契约、无跨仓依赖
- Confidence: high（缺陷可静态定位到四行；平台默认 inline 与既有 12 处块级化先例均已确证；渲染/产物探针手法有同仓先例 #3065 / #3073）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.6.2 编辑资料页（`:808` 起，实名认证区块 `:831-840`） | 已登记证件照四态（#2435）、实名认证区块两状态（#1787/#1807）、绑定/合并（#2228 P3）、失败三元组（#2598）、扫码绑定（#2601）；**未登记已认证卡片的逐行布局口径** | 新增「已认证卡片分行（#3071）」条款：四行逐行分列、每行 `display:'block'`、`marginTop` 对 inline 无效、文案与顺序固定、禁止「已认证姓名：…身份证：…」连写、与 `docs/cases/id-photos.md` 分行条款同源、H5 与 weapp 共用同一 `.jsx` | 页面级规格缺该口径 → 实现只写字号/颜色时 weapp/H5 都会并作一行，且下次改动无据可依（#2103 清扫即因此漏掉该分支） |

*Model: DeepSeek V4.1 Flash 1017*

