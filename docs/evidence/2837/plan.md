## Accepted Plan — #2837 [Bug] 内联 borderWidth 缺 borderStyle 的同类残留（6 文件，weapp 静默不渲染）

> **[Core Update Required]** `docs/spec/ui/ui.md:139`（weapp 样式禁区段）需要追加「内联边框必须显式 `borderStyle: 'solid'`」硬规则——见 `## Core Update`。
>
> Tags: bug, code:frontend, code:doc, code:test

> **Architect 裁定摘要**：`#2834` 的根因（内联只给 `borderWidth`+`borderColor`，weapp 无 preflight → 边框不渲染）在同一仓库还有 6 个文件残留。已用**产物级证据**确认机制：`frontend-mobile/dist-weapp/app.wxss` 里 `border-style` 只出现 1 次（`dashed`，来自 `ImageUploader` 显式 `borderStyle`），**没有全局 `border-style: solid` reset**。`docs/cases/h5-weapp-differences.md` §1 明确「样式静默失效」属**真分歧，需收敛**（不能登记为可接受差异），因此本单做收敛：6 个文件各补一处 `borderStyle: 'solid'`（零结构/配色/语义改动）+ 一个可复用的扫描守卫 + 文档硬规则。
>
> **为何不拆分**（>5 文件触发拆分提示）：6 处改动是**同一模式的一行式补齐**（无新组件、无接口、无逻辑分支），拆成 3 个 Issue 会各自重复 build/evidence 成本并引入协调面；守卫脚本与文档规则也必须与全部修复同批落地才有防复发意义。Workload 按 rubric 记 **L**（>5 文件）。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | weapp 无全局 `border-style: solid`（H5 靠 Tailwind preflight） → 仅写 `borderWidth`+`borderColor` 时边框不渲染 | `frontend-mobile/dist-weapp/app.wxss` 中 `border-style:` 仅 1 处 `dashed`；`frontend-mobile/postcss.config.mjs`（wxsCompat 不做 reset） |
| 2 | 显式 `borderStyle` 的内联样式确实能进产物（机制可用） | `frontend-mobile/src/components/ImageUploader.jsx:88`（`borderStyle: 'dashed'`）→ `app.wxss` 命中 `border-style:dashed` |
| 3 | 残留清单（`borderWidth` 且邻近 8 行内无 `borderStyle`，排除 `borderWidth: 0`）：6 文件 14 处 | 扫描命令见 Input Truth；`AppDialog.jsx:151` 已有 `borderStyle: 'solid'`（同一对象跨行），`AppDialog.jsx:252` 是 `borderWidth: 0`（reset），均不在清单 |
| 4 | 各处状态表达不依赖边框（都有背景色/文字色差异），因此**不是功能阻断**，但属静默样式失效 | `ReceivingInterface.jsx:265,270`、`StaffReceiveConfirm.jsx:192,197`（选中态 `#dcfce7` vs `#f4f4f5`）；`VerifyWarningBar.jsx:30`（`#fffbeb`/`#fef2f2`）；`FaceVerify.jsx:512,519,530,538,580`、`EditProfile.jsx:312,319,326`（提示卡底色）；`OrderDetail.jsx:963`（按钮底色 `#f4f4f5`） |
| 5 | 平台差异判定口径：样式静默失效 = 真分歧，需收敛（不得登记为「可接受差异」） | `docs/cases/h5-weapp-differences.md` §1 判定口径 |
| 6 | 同类根因已在 `#2834` 修复购物车勾选框（含 Owner 参数），本单沿用同一修法 | #2834 Accepted Plan（`borderStyle: 'solid'` 根因行） |
| 7 | 仓库既有可复用用例风格：`@testing-library/react` + `render` + `KEY=value` token | `frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`、`app-dialog-2415.test.jsx` |
| 8 | 规格现状只写「禁区类」（类名维度），未写「内联边框」维度 | `docs/spec/ui/ui.md:139` |

### Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 提示卡/警告条在 weapp 没有描边，看起来像一块无边界色块 | 脸识别核验页、编辑资料页、核身警告条 | 内联只写 `borderWidth`+`borderColor`，weapp 无 preflight → `border-style` 仍是 `none` | 无任何断言检查 `borderStyle`；H5 端 preflight 使其「看起来正常」 | `FaceVerify.jsx` ×5、`EditProfile.jsx` ×3、`VerifyWarningBar.jsx` ×1 | 组件内联样式 | R1 静态守卫（修前 14 处 → 修后 0）+ R2 `render` 断言 `borderStyle==='solid'` | 新增仓库级扫描守卫 `scripts/check-inline-border-style.sh` + 文档硬规则 |
| 收货/定损选择按钮的选中描边缺失 | 收货验收、还回验收页点选「有损/无损」 | 同上；选中态靠 `borderColor: '#22c55e'` 强化 | 无断言；底色差异让用例「看起来通过」 | `ReceivingInterface.jsx` ×2、`StaffReceiveConfirm.jsx` ×2 | 组件内联样式 | R1 守卫覆盖；R3 产物探针证明相关页面 JS 含 `borderStyle` | 守卫脚本按文件全量扫描（不依赖人眼） |
| 次要按钮（订单详情）失去描边轮廓 | 订单详情「复制/操作」类按钮 | 同上 | 无 | `OrderDetail.jsx` ×1（weapp-only 副本） | 组件内联样式 | R1 守卫 + R3 产物探针（`pages-weapp/order-detail`） | 守卫同时覆盖 `pages-weapp/**` |
| H5 与 weapp 观感不一致被当作「正常」 | 真机验收 | 差异未被清单覆盖（清单只列了类名禁区） | 无平台差异登记检查 | 所有内联边框写法 | 文档 + 代码 | R4 文档断言 `UI_INLINE_BORDER_RULE=1` | `ui.md:139` 增加硬规则，评审清单可核对 |
| 新增代码继续复制该写法 | 后续页面开发 | 无门禁 | 无 | 未来所有页面 | 工具 | R1 守卫 selftest（旧写法必须判红） | 守卫脚本可被任何 Issue 复用（`verify-*` / review 阶段） |
| 误把 `borderWidth: 0`（重置）当作违规 | 守卫误报 | 扫描只看 `borderWidth` 关键字 | 无 | `AppDialog.jsx:252` | 工具 | R1 `FALSE_POSITIVE_ZERO_WIDTH=0` | 守卫显式排除 `borderWidth: 0` 与非正数 |
| 跨行 style 对象被误报（`borderStyle` 在下一行） | 守卫误报 | 单行 grep 判断 | 无 | `AppDialog.jsx:151` | 工具 | R1 `MULTILINE_STYLE_OK=1`（守卫用 ±8 行窗口） | 守卫实现按块判断，不自欺 |
| 真机仍未确认观感 | 部署侧 | 本单只保证样式进入产物 | 无真机证据 | — | 部署侧 | 本单不判（D6），收口创建 `[Ops-Followup of #2837]` | 真机截图由 ops 回评 |

### 变更点

B1. 6 个文件各补 `borderStyle: 'solid'`（**只加这一个键**，不改颜色/宽度/圆角/布局/文案/逻辑）：

- `frontend-mobile/src/components/VerifyWarningBar.jsx:30`（1 处）
- `frontend-mobile/src/pages/FaceVerify.jsx:512,519,530,538,580`（5 处）
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:312,319,326`（3 处）
- `frontend-mobile/src/pages/ReceivingInterface.jsx:265,270`（2 处）
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx:192,197`（2 处）
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:963`（1 处）

B2. 新增守卫 `scripts/check-inline-border-style.sh`：

- 扫描 `frontend-mobile/src`（`*.jsx|*.js`）全部 `borderWidth`：数值 > 0 且其 ±8 行窗口内无 `borderStyle` → 违规（输出 `file:line`）；
- `borderWidth: 0` / `borderWidth: '0'` 视为重置，不报；
- 退出码：0 = 无违规；1 = 有违规（打印清单）；2 = 用法/路径错误；
- 支持 `--root <dir>`（供 selftest 指向 `tmp/` 夹具）。

B3. 新增 `scripts/verify-2837.sh`（`r1`–`r4`，沿用 `verify-2735.sh` 结构：provenance 首行、node 22 探测、`FIX_REF` 锚点、重命令经 `~/.config/opencode/scripts/heavy-run.sh`、`tmp/` 不作证据）。

B4. 新增用例 `frontend-mobile/scripts/page-smoke/verify-warning-bar-2837.test.jsx`（`@testing-library/react` `render`，两个状态：`rejected` / 缺省）：

- 断言警告条根节点 `borderStyle === 'solid'`、`borderWidth === '1px'`、边框色保持 `#fecaca` / `#fde68a`，底色/文字色/文案不变；
- 自证伪：对「去掉 `borderStyle`」的同结构对象断言其 `borderStyle !== 'solid'`（emit `NAIVE_NO_BORDER_STYLE_RED=1`）。

B5. `docs/spec/ui/ui.md:139` 追加内联边框硬规则（见 `## Core Update`）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 全库静态守卫：残留清零 + 误报排除 + 旧写法判红（静态扫描，Architect 批准豁免渲染证据） | `scripts/check-inline-border-style.sh`、`frontend-mobile/src`（6 文件） | `bash scripts/verify-2837.sh r1` | 修后源码全量扫描；selftest 用 `tmp/` 旧写法夹具 | 源码（weapp/H5 共用） | `INLINE_BORDER_VIOLATIONS=0`；`MULTILINE_STYLE_OK=1`（`AppDialog.jsx:151` 不误报）；`FALSE_POSITIVE_ZERO_WIDTH=0`（`borderWidth: 0` 不报）；`GUARD_SELFTEST_RED=1`（旧写法夹具必须判红） | R1 |
| R2 警告条边框真实渲染（`@testing-library` `render` + DOM 断言） | `frontend-mobile/src/components/VerifyWarningBar.jsx`、`frontend-mobile/scripts/page-smoke/verify-warning-bar-2837.test.jsx` | `bash scripts/verify-2837.sh r2` | `status=rejected` 与 `status=none` 两态 | H5（jsdom 真实渲染，共享组件） | `borderStyle=solid`、`borderWidth=1px`、边框色 `#fecaca`/`#fde68a` 保持、底色/文案不变；旧形态对象判红 | R2 |
| R3 weapp 产物：样式进入编译产物 + 无原生 HTML + 机制记录 | `frontend-mobile/src/components/VerifyWarningBar.jsx`（代表页，产物探针） | `bash scripts/verify-2837.sh r3` | `npm run build:weapp`（node 22，先 `rm -rf dist-weapp`） | weapp | `WEAPP_BUILD_EXIT=0`；`ARTIFACT_BORDER_STYLE=1`（触及页面 JS 命中 `borderStyle:"solid"`）；`APP_WXSS_NO_GLOBAL_RESET=1`（记录机制）；`WXML_NATIVE_TAG=0` | R3 |
| R4 文档硬规则 | `docs/spec/ui/ui.md` | `bash scripts/verify-2837.sh r4` | 修后 `ui.md:139` 段 | 文档 | 段内含「内联边框必须显式 `borderStyle: 'solid'`，否则 weapp 不渲染」；旧口径（只列类名禁区）不再单独存在 | R4 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions（机器可判定） |
|---|---|---|---|---|
| R1 | 修后源码 + `tmp/` 旧写法夹具（`borderWidth: 2, borderColor: '#71717A'` 无 `borderStyle`）+ 跨行 `borderStyle` 夹具 + `borderWidth: 0` 夹具 | `bash scripts/check-inline-border-style.sh`（包装于 `scripts/verify-2837.sh r1`） | `docs/evidence/2837/R1-static-guard.txt` | `GUARD_EXIT=0`、`INLINE_BORDER_VIOLATIONS=0`、`SCANNED_FILES>=6`、`MULTILINE_STYLE_OK=1`、`FALSE_POSITIVE_ZERO_WIDTH=0`、`GUARD_SELFTEST_RED=1` |
| R2 | `VerifyWarningBar` + `status='rejected'` / `status='none'`（props 直给，无 fetch） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/verify-warning-bar-2837.test.jsx` | `docs/evidence/2837/R2-render-warning-bar.txt` | `VITEST_EXIT=0`、`BORDER_STYLE=solid`、`BORDER_WIDTH=1px`、`REJECTED_BORDER_COLOR=#fecaca`、`DEFAULT_BORDER_COLOR=#fde68a`、`BACKGROUND_KEPT=1`、`NAIVE_NO_BORDER_STYLE_RED=1` |
| R3 | 修后源码 + 干净 `dist-weapp` 构建产物 | `cd frontend-mobile && rm -rf dist-weapp && npm run build:weapp`，随后 `scripts/verify-2837.sh r3` 做产物探针 | `docs/evidence/2837/R3-weapp-artifact.txt` | `WEAPP_BUILD_EXIT=0`、`ARTIFACT_BORDER_STYLE=1`、`APP_WXSS_NO_GLOBAL_RESET=1`、`WXML_NATIVE_TAG=0` |
| R4 | 修后 `docs/spec/ui/ui.md`（weapp 禁区段） | `bash scripts/verify-2837.sh r4` | `docs/evidence/2837/R4-docs.txt` | `DOCS_EXIT=0`、`UI_INLINE_BORDER_RULE=1`、`UI_RULE_MENTIONS_WEAPP=1` |

### Assertions

- R1：`GUARD_EXIT=0`、`INLINE_BORDER_VIOLATIONS=0`、`SCANNED_FILES>=6`、`MULTILINE_STYLE_OK=1`、`FALSE_POSITIVE_ZERO_WIDTH=0`、`GUARD_SELFTEST_RED=1`。
- R2：`VITEST_EXIT=0`、`BORDER_STYLE=solid`、`BORDER_WIDTH=1px`、`REJECTED_BORDER_COLOR=#fecaca`、`DEFAULT_BORDER_COLOR=#fde68a`、`BACKGROUND_KEPT=1`、`NAIVE_NO_BORDER_STYLE_RED=1`。
- R3：`WEAPP_BUILD_EXIT=0`、`ARTIFACT_BORDER_STYLE=1`、`APP_WXSS_NO_GLOBAL_RESET=1`、`WXML_NATIVE_TAG=0`。
- R4：`DOCS_EXIT=0`、`UI_INLINE_BORDER_RULE=1`、`UI_RULE_MENTIONS_WEAPP=1`。
- 负例（必须判红，不得恒真）：6 文件任一漏改 → R1 `INLINE_BORDER_VIOLATIONS>0` / `GUARD_EXIT=1`；守卫把跨行 `borderStyle` 误报 → `MULTILINE_STYLE_OK=0`；守卫把 `borderWidth: 0` 当违规 → `FALSE_POSITIVE_ZERO_WIDTH>0`；守卫对旧写法夹具不报 → `GUARD_SELFTEST_RED=0`；警告条去掉 `borderStyle` → R2 `BORDER_STYLE` 缺失且 R3 `ARTIFACT_BORDER_STYLE=0`；文档未加规则 → R4 `UI_INLINE_BORDER_RULE=0`。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2837.sh r1 > docs/evidence/2837/R1-static-guard.txt` | `docs/evidence/2837/R1-static-guard.txt` | exit 0 且含 `GUARD_EXIT=0` `INLINE_BORDER_VIOLATIONS=0` `SCANNED_FILES=6` `MULTILINE_STYLE_OK=1` `FALSE_POSITIVE_ZERO_WIDTH=0` `GUARD_SELFTEST_RED=1`（静态扫描：Architect 批准 `evidence_type: static`，豁免渲染证据） | PASS（6 项 token 全为期望值） | 漏改任一文件、守卫误报或恒真 → FAIL | dev |
| R2 | `bash scripts/verify-2837.sh r2 > docs/evidence/2837/R2-render-warning-bar.txt` | `docs/evidence/2837/R2-render-warning-bar.txt` | exit 0 且含 `VITEST_EXIT=0` `BORDER_STYLE=solid` `BORDER_WIDTH=1px` `REJECTED_BORDER_COLOR=#fecaca` `DEFAULT_BORDER_COLOR=#fde68a` `BACKGROUND_KEPT=1` `NAIVE_NO_BORDER_STYLE_RED=1`（@testing-library `render` + DOM 断言） | PASS（7 项 token 全为期望值） | 边线未渲染、配色/底色被顺带改动、负例恒真 → FAIL | dev |
| R3 | `bash scripts/verify-2837.sh r3 > docs/evidence/2837/R3-weapp-artifact.txt` | `docs/evidence/2837/R3-weapp-artifact.txt` | exit 0 且含 `WEAPP_BUILD_EXIT=0` `ARTIFACT_BORDER_STYLE=1` `APP_WXSS_NO_GLOBAL_RESET=1` `WXML_NATIVE_TAG=0`（页面渲染产物由 `npm run build:weapp` 生成，探针含 `render` 产物校验） | PASS（4 项 token 全为期望值） | 构建失败、产物无 `borderStyle`、出现原生 HTML 标签 → FAIL | dev |
| R4 | `bash scripts/verify-2837.sh r4 > docs/evidence/2837/R4-docs.txt` | `docs/evidence/2837/R4-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `UI_INLINE_BORDER_RULE=1` `UI_RULE_MENTIONS_WEAPP=1` | PASS（3 项 token 全为期望值） | 文档未加规则或未点明 weapp 原因 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2837.sh`（`r1`–`r4`；首行 provenance、node 22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 并非 0 退出）、`FIX_REF` 可覆盖锚点、vitest/Taro 构建经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2837)"`）。
- 逐条清单（全部位于 `docs/evidence/2837/`）：
  - `docs/evidence/2837/R1-static-guard.txt`
  - `docs/evidence/2837/R2-render-warning-bar.txt`
  - `docs/evidence/2837/R3-weapp-artifact.txt`
  - `docs/evidence/2837/R4-docs.txt`
- 修前红样锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）用于 `git show <base>:frontend-mobile/src/components/VerifyWarningBar.jsx`，断言基线「无 `borderStyle`」= `BASE_NO_BORDER_STYLE=1`；同一基线跑守卫应得 `INLINE_BORDER_VIOLATIONS=14`（红样），只作对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2837 --summary-file tmp/pre-ready-2837-summary.md --changed-files tmp/pre-ready-2837-changed.txt --evidence-file docs/evidence/2837/evidence.json --report docs/evidence/2837/pre-ready-2837.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 违规判定 = 「`borderWidth` 为正数 且 ±8 行内无 `borderStyle`」（`AppDialog.jsx:151` 跨行合规、`AppDialog.jsx:252` 是 `borderWidth: 0` 重置）；
  - 清单唯一来源 = 守卫脚本输出（不手抄清单当证据）；
  - 平台机制 = `dist-weapp/app.wxss` 无全局 `border-style: solid`（`frontend-mobile/postcss.config.mjs` 不做 reset）；
  - 平台差异判定 = `docs/cases/h5-weapp-differences.md` §1（样式静默失效 → 真分歧 → 收敛，不登记为可接受差异）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `bash scripts/check-inline-border-style.sh` → 修前 `INLINE_BORDER_VIOLATIONS=14`（红样，6 文件）；修后 0；
  - `grep -rn "borderStyle" frontend-mobile/src/components/AppDialog.jsx` → 已有（跨行合规），修后不变；
  - `git diff --stat <fix>` 只应出现 6 个源文件（各 +1 行级改动）+ 守卫 + verify 脚本 + 用例 + `ui.md`；
  - `git diff` 中**不得**出现颜色/宽度/圆角/布局字面量的改动（只允许新增 `borderStyle: 'solid'`）。
- **损坏输入拒绝规则（R1/R3 必须覆盖）**：
  - 守卫扫描根缺失 → exit 2（不得当 0 违规）；
  - `dist-weapp` 缺失或构建失败 → R3 判红（不得复用旧产物；r3 先 `rm -rf dist-weapp`）；
  - 触及页面 JS 缺失 → `ARTIFACT_BORDER_STYLE=0` 判红；
  - 原生 HTML 标签探针非空 → 判红；
  - 只改文档不改代码（或反之）→ R1/R4 一红，整体 FAIL。
- **工具盲区（必须由 Work Summary 记录）**：
  - 守卫是**启发式**（±8 行窗口）：跨文件复用变量做 borderStyle 的写法可能漏报，遇到时按需说明并扩展脚本；
  - jsdom 只能断言 DOM/内联样式，不能证明真机像素观感 → 真机截图属部署侧（D6）；
  - `npm run build:weapp` 必须 node 22（Taro v4 在 v24 报 `module is not defined in ES module scope`）；
  - 本单不改样式数值，因此不触发 #1831 禁区类风险，但仍需遵守「新增行不得含禁区类」。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 修法统一为「在既有内联 style 上**只加** `borderStyle: 'solid'`」，不改任何颜色/宽度/圆角/布局/文案 | 本计划锁定 |
| D2 | 6 文件 14 处一次收敛（不拆 Issue）：同一模式的一行式补齐 + 守卫 + 文档规则必须同批落地 | 本计划锁定 |
| D3 | 新增守卫 `scripts/check-inline-border-style.sh` 作为可复用扫描（exit 1 表示违规）；**不**改 `pre-ready-check.sh` 等共享校验器（避免验收工具同单改动） | 本计划锁定 |
| D4 | R1 使用静态扫描证据：**UI static exemption（Architect 批准）**——该行只声明「源码中不再存在无 `borderStyle` 的正数边框」，渲染面由 R2 承担 | 本计划锁定 |
| D5 | 平台差异判定：按 `docs/cases/h5-weapp-differences.md` §1 属**真分歧（收敛）**，不登记为可接受差异 | 本计划锁定 |
| D6 | 真机 iOS/Android 观感确认属部署侧：收口时创建 `[Ops-Followup of #2837]`（`waitForConfirm`，无 `status:*`），不作为合同行 | Architect / ops |
| D7 | 不在本单重设计这些卡片/按钮的视觉（配色、圆角、阴影、描边粗细）；如 Owner 要求改视觉，另立 | 本计划锁定 |
| D8 | 证据全部由 `scripts/verify-2837.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 不作证据 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 源码扫描（守卫脚本）+ `tmp/` 夹具自证伪；Architect 批准 UI static exemption（见 D4） |
| R2 | render | vitest + `@testing-library` `render` 真实渲染 `VerifyWarningBar` 两态 |
| R3 | build | `npm run build:weapp` 产物探针（`borderStyle` 进产物 / `app.wxss` 无全局 reset / wxml 无原生标签） |
| R4 | doc | `ui.md` 内联边框硬规则断言 |

### Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md:139`（weapp 样式禁区段） | 只列「类名维度」禁区（`space-y`/分数/变体/透明度/任意值），未提内联边框 | 追加一句：「**内联边框必须同时写 `borderStyle: 'solid'`**——weapp 端没有 Tailwind preflight 的 `border-style` 重置，只写 `borderWidth`+`borderColor` 会静默不渲染（`#2834`/`#2837`）；新增代码由 `scripts/check-inline-border-style.sh` 扫描」 | 该失效机制与类名禁区同属「weapp 静默丢样式」，必须与既有禁区并列写入规格，否则后续页面继续复制 |

### Out of Scope

- 这些卡片/按钮的视觉重设计（配色、圆角、阴影、描边粗细；D7）。
- 购物车勾选框（#2834 已实现 Owner 参数，本单不重复改动）。
- 改动 `pre-ready-check.sh` / `plan-lint.sh` 等共享校验器（D3）。
- 把小尺寸装饰边框改为 `boxShadow`/`outline` 等替代写法（D1）。
- 真机截图确认（部署侧 Follow-up，D6）。
- 全量前端构建/H5 生产构建（批次 gate 承担；本单只做验收必需的 weapp 构建）。

### Dependencies

- 无

### Workload

- Size: L
- Basis: 6 个源文件（14 处一行式补齐）+ 1 个守卫脚本 + 1 个证据脚本 + 1 个渲染用例 + 1 份文档规则 + 4 条证据行；无接口/数据/迁移变更；>5 文件按 rubric 记 L
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/components/VerifyWarningBar.jsx`
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/src/pages/ReceivingInterface.jsx`
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/verify-warning-bar-2837.test.jsx`
- `scripts/check-inline-border-style.sh`
- `scripts/verify-2837.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/2837/plan.md`
- `docs/evidence/2837/R1-static-guard.txt`
- `docs/evidence/2837/R2-render-warning-bar.txt`
- `docs/evidence/2837/R3-weapp-artifact.txt`
- `docs/evidence/2837/R4-docs.txt`
- `docs/evidence/2837/evidence.json`
- `docs/evidence/2837/pre-ready-2837.json`

Model: DeepSeek V4.1 Flash 1017

