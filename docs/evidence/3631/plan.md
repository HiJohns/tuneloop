## Accepted Plan (Rev 2)

Issue: #3631 — [Bug][weapp][#3520] 确认订单担保人表单布局重叠：已选 X/2 与收起/新增同行、三上传槽同行互相遮挡
Checks-Index: v1

Tags: bug, code:js, ui, doc

> **Rev 2（Round 1 plan_gap 补遗）**：仅增补独立 Issue 的全量 gate 归属——新增 `### Gate Scope`（`Gate Scope: local` + `Gate-Board: #2450`，分析时只读核对 `gh issue view 2450 --json state,labels` 为 `OPEN` 且含 `type:batch`）；执行侧重跑 `pre-ready-check.sh` 时**禁止** `--no-full-gate`，使 P5 由 Gate-Board `#2450` 承担（行级证据保持定向 vitest/ESLint/构建/文档断言，不由本单跑全量套件），并同步刷新 `docs/evidence/3631/pre-ready-3631.json`、`docs/evidence/3631/plan.md` 与 Work Summary。`Verification Matrix` / `Evidence Contract` / `### Files` / R1–R6 实现与冻结断言均不变；本轮 `/analyze` 仅只读核对，未改业务代码、未创建 worktree、未运行重命令。
>
> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui,scope:mobile" --files "frontend-mobile/src/pages-weapp/Checkout.jsx,frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx,scripts/verify-3631.sh,docs/evidence/3631/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`；`WARN:CHECK_UNKNOWN_TAG scope:mobile`（宽泛平台标签，已登记 Decision Lock D7）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / selector / plan-lint），未运行 `npm` / `go` / `make` / 全量 pre-ready、未创建 worktree、未修改业务代码；运行期证据由 `/work` 在 heavy 结点生成。
>
> **核心文档一致性**：已读 `AGENTS.md` `## Core Documents` 与 `docs/spec/ui/ui.md` §8.1（#3520/#3585 担保人材料口径）、`docs/cases/h5-weapp-differences.md` §2。两份文档当前只定义担保人材料上传/保存功能口径，未定义担保人新增表单在 weapp 的防重叠布局，也未登记该 H5↔weapp 布局差异；本计划标记 `[Core Update Required]`，先按 `## Core Update` 更新两份文档，再改代码与测试。`docs/spec/features.md`、`docs/cases/lease.md` 仅描述功能/上传端点，不含布局约束，本单不改。

## 0. 现状核对（只读，baseline `origin/develop` @ `6837bfdd7`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 「− 收起 / + 新增担保人」与「已选 X/2（需至少 2 位担保人）」是同一外层 `View` 内的两个相邻裸 Taro `<Text>`；切换按钮的 `marginBottom: 8` 写在 inline `<Text>` 上不产生独立行 | `frontend-mobile/src/pages-weapp/Checkout.jsx:686-692` | weapp 的 Taro `<Text>` 编译为原生 `<text>`（默认 inline 排版），两个相邻 Text 无 block 容器/垂直间距，窄屏下视觉叠在一起 |
| F2 | 三个上传槽位于同一行 `display: flex; width: 100%; flexWrap: wrap; justifyContent: space-between` 容器，子包装 `width: 30%`；`IdPhotoUploader` 上传框固定 `w-32 h-20`（128×80px） | `frontend-mobile/src/pages-weapp/Checkout.jsx:665-678`；`frontend-mobile/src/components/IdPhotoUploader.jsx:331,333,341` | 卡片内可用宽度下 30% 约为 80–100px < 128px，子上传框溢出 30% 包装并与相邻槽重叠（weapp 默认 `flex-shrink: 0` 见 `AGENTS.md` 移动端 UI 方法论 §4）；预览态 `w-32` 同样是 128px 固定宽 |
| F3 | 三槽均已传 `uploadPath="/upload"`，上传/删除/保存、OCR 填充、模板下载与 ≥2 位担保人选择逻辑均已由 #3520/#3585 实现并通过测试 | `frontend-mobile/src/pages-weapp/Checkout.jsx:604,627-693`；`frontend-mobile/scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx`；`frontend-mobile/scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx` | 本单只修布局，不改上传端点/保存 body/校验逻辑 |
| F4 | H5 确认订单页为独立副本：担保人三上传槽使用 `flex gap-2` + 三个 `flex-1` 包装；「已选」位于担保人信息区顶部 | `frontend-mobile/src/pages/Checkout.jsx:573,616-629` | 本单不改 H5 页面与共享 `IdPhotoUploader`，避免 H5 与其它调用点（注册/编辑资料/第二证件）回归；H5 行为由既有 #3520/#3585 测试回归 |
| F5 | 共享 `IdPhotoUploader` 同时被 H5、weapp、Register、ProfileComplete、EditProfile 使用，默认 `uploadPath=''` 语义必须保持 | `frontend-mobile/src/components/IdPhotoUploader.jsx:111-130,280-302`；`rg -n "IdPhotoUploader" frontend-mobile/src` | 禁止改共享组件的固定尺寸/默认行为；只在 weapp 页面容器层做纵向全宽布局 |
| F6 | 既有 weapp #3520/#3585 测试只断言文案、按钮可点、上传端点与保存 body，不断言「已选/收起」行结构与三槽容器排版，因此布局重叠漏检 | `frontend-mobile/scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx`（仅 getByText/上传/保存）；`frontend-mobile/scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx`（仅文案/下载/上传） | 新增布局 render 测试做红绿实证与防回归 |
| F7 | jsdom 测试配置把 Taro `View` 映射为 `div`、`Text` 映射为 `span`，可真实 `render(` 检测 block 行包装、容器 `flexDirection: column`、槽宽 `100%` 与无 `30%` 宽度；但不能替代真机像素级渲染 | `frontend-mobile/src/taro-shim.js:3-5`；`frontend-mobile/vitest.config.js` | 自动化证据锁结构契约；真实 weapp 真机复测归验收阶段人工回执（Decision Lock D6） |
| F8 | 文档现状：`docs/spec/ui/ui.md` §8.1（L4513）只写担保人三槽上传/模板口径，未写 weapp 布局；`docs/cases/h5-weapp-differences.md` §2 现有 A33 担保合同模板下载，无担保人表单布局条目 | `docs/spec/ui/ui.md:4513`；`docs/cases/h5-weapp-differences.md:59`（及 §2 表） | 按 `AGENTS.md` 强制同步要求，先补登可接受平台差异 A35 与 UI 布局口径 |
| F9 | 本单零后端/零 API/零 DB/零迁移：沿用既有 `POST /api/upload`、`GET/POST /api/user/guarantors` 等；不新增端点或业务码 | `frontend-mobile/src/pages-weapp/Checkout.jsx:404-478,668-676` | 不改后端、模型、迁移与权限 |
| F10 | 独立 Issue（正文无 `Parent: #N`）全量 gate 归属：Round 1 使用 `--no-full-gate` 且计划无 `### Gate Scope` / `### Batch Gate Reference`，P5 为 N/A 被判红；只读核对 `Gate-Board #2450` 当前 `OPEN` 且含 `type:batch` | `gh issue view 2450 --json state,labels`；`git show origin/issue-3631:docs/evidence/3631/pre-ready-3631.json` | Rev 2 增补 `### Gate Scope`（local + `Gate-Board: #2450`）；执行侧重跑 `pre-ready-check.sh`（禁止 `--no-full-gate`） |

## 1. 实现设计（实现前锁定）

### 1.1 先文档（`[Core Update Required]`）

按 `## Core Update` 先更新 `docs/spec/ui/ui.md` §8.1 与 `docs/cases/h5-weapp-differences.md` §2（新增 A35），再做代码与测试。

### 1.2 weapp 确认订单页担保人区布局修复（`frontend-mobile/src/pages-weapp/Checkout.jsx`）

仅修改 `SingleCheckout` 的 `depositWaived` 块（当前 L665-692），全部使用 Taro `View`/`Text`，不引入原生 HTML 标签：

1. **三上传槽改纵向逐行（修 Bug 2）**：把 L665-678 的同行 `display:flex` + 三个 `width:'30%'` 包装替换为：
   - 外层容器 `<View data-testid="guarantor-photo-slots" style={{ display: 'flex', flexDirection: 'column', width: '100%', marginBottom: 8 }}>`；
   - 三个纵向子槽（依次 `data-testid="guarantor-slot-front"` / `guarantor-slot-back` / `guarantor-slot-contract`）每个 `style={{ width: '100%', display: 'flex', flexDirection: 'column', alignItems: 'center', marginBottom: 8 }}`（最后一槽 `marginBottom: 0` 或保持 0 均可，但三槽不得同 `flexDirection: 'row'`）；
   - 每槽保留标签文案「身份证正面*」「身份证反面*」「担保合同*」与现有 `<IdPhotoUploader side="..." uploadPath="/upload" ... onChange={...} />` 调用（三槽 `uploadPath`/`onChange`/`label` 逐字不变，`IdPhotoUploader.jsx` 不改）；
   - 不保留任何 `width: '30%'` 或同行等高布局。
2. **「已选 X/2…」与「收起/新增担保人」分行（修 Bug 1）**：把 L686-692 的两个裸相邻 `<Text>` 替换为两个独立 block 行 `View`（都在同一 `depositWaived` 容器内，且状态行在切换行上方）：
   - `<View data-testid="guarantor-selected-status" style={{ width: '100%', marginBottom: 8 }}><Text style={{ display: 'block', fontSize: 12, color: selectedGuarantorIds.length < 2 ? '#ef4444' : '#16a34a', fontWeight: '600' }}>{selectedGuarantorIds.length >= 2 ? ... : ...}</Text></View>`（文案逻辑逐字保留）；
   - `<View data-testid="guarantor-toggle-row" style={{ width: '100%', marginBottom: 8 }} onClick={() => setShowAddGuarantor(!showAddGuarantor)}><Text style={{ display: 'block', fontSize: 13, color: '#915F38' }}>{showAddGuarantor ? '− 收起' : '+ 新增担保人'}</Text></View>`；
   - 点击切换仍在 `toggle-row` 上触发；`showAddGuarantor` 展开/收起表单与保存按钮逻辑不变。
3. 不修改 H5 `frontend-mobile/src/pages/Checkout.jsx`、不改 `IdPhotoUploader.jsx`、不改任何上传/保存/校验/下载/选择逻辑。

### 1.3 新增 weapp 布局 render 测试（`frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx`）

按既有 weapp page-smoke 模式：`window.__wxjs_environment='miniprogram'`、`vi.resetModules()`、spy `dialog`、`Taro.chooseImage`/`Taro.uploadFile`，复用 `installFetchMock` + `customerToken()`，加载 `../../src/pages-weapp/Checkout`（URL `/weapp-checkout?id=inst-1`），点「差额押金（减免）」→「+ 新增担保人」；用 `@testing-library/react` 真实 `render(`/`fireEvent`/`screen`/`waitFor`：

- `it('R1 ...')`：等待 `− 收起` 与 `/已选 0\/2/`；查 `data-testid="guarantor-selected-status"` 与 `data-testid="guarantor-toggle-row"`，断言：二者均存在且为独立 block 行（`taro-shim` 下为 `div`，对应 weapp `view`）；两者不是同一个父元素下的相邻 inline `span`；状态行在 DOM 顺序上位于切换行之前；两行分别 `width: 100%` 且 `marginBottom` 非空（`8px`）；状态行只包含状态 Text、切换行只包含切换 Text；点击切换行可收起表单（`− 收起` → `+ 新增担保人`）且状态行仍在。输出 `R1_RENDER=1` `R1_STATUS_SEPARATE_ROW=1` `R1_STATUS_ABOVE_TOGGLE=1` `R1_ROWS_HAVE_SPACING=1`；并用同文件内联合成的旧 DOM 片段（同一父 `div` 内相邻 `<span>− 收起</span><span>已选 0/2...</span>`）跑同一结构判据必须为 false，输出 `R1_NEGATIVE_RED=1` `R1_OK=1`。
- `it('R2 ...')`：等待 `身份证正面*`/`身份证反面*`/`担保合同*`；查 `data-testid="guarantor-photo-slots"` 及三个 `guarantor-slot-*`；断言外层容器 `flexDirection === 'column'`，三个子槽各为 `width: 100%`、容器内 `flexDirection === 'column'`，容器子树不存在 inline `width: '30%'` 元素；三槽文本分别含标签与上传占位文案（「正面」/「反面」/「担保合同」）；依次点击三槽占位文案，`Taro.chooseImage` 被调用 3 次（证明三槽完整可见可点）。输出 `R2_RENDER=1` `R2_SLOTS_CONTAINER_COLUMN=1` `R2_SLOTS_FULL_WIDTH=1` `R2_NO_30_PERCENT=1` `R2_SLOTS_CLICKABLE=1`；内联合成旧 DOM 片段（同一 `display:flex` 容器内三个 `width:30%` 子槽）跑同一结构判据必须为 false，输出 `R2_NEGATIVE_RED=1` `R2_OK=1`。
- 红绿实证：新增测试在基线源码（改前）下运行必然失败（状态/切换同父相邻 inline、容器 row/30% 槽），修复后全部 PASS；内联负例保证判据不是恒真。测试不得修改既有 #3520/#3585 断言；既有测试继续运行回归。

### 1.4 证据 runner：`scripts/verify-3631.sh`

- `source scripts/verify-lib.sh`，产物首行 `verify_lib_provenance 3631`，末行 `verify_lib_finish 3631`；支持 `r1|r2|r3|r4|r5|r6|all`；`dirty` 排除 `docs/evidence/3631` 与 `tmp`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；Node 22 自动探测（缺失或 `frontend-mobile/node_modules` 缺失 → `MISSING_INFRA` exit 2，不得判 PASS）；产物只写 `docs/evidence/3631/`。
- `r1`：`vitest run --config vitest.config.js scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx -t 'R1'` → 提取 R1 tokens，写 `docs/evidence/3631/R1-status-toggle-rows.txt`。
- `r2`：`vitest run --config vitest.config.js scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx -t 'R2'` → 提取 R2 tokens，写 `docs/evidence/3631/R2-photo-slots-stack.txt`。
- `r3`：一次 vitest 运行 `guarantor-layout-weapp-3631.test.jsx` + `guarantor-id-upload-weapp-3585.test.jsx` + `guarantee-contract-weapp-3520.test.jsx`，写 `R3_VITEST_EXIT`/`R3_OK` 到 `docs/evidence/3631/R3-weapp-functional-regression.txt`。
- `r4`：vitest 运行 `guarantor-id-upload-h5-3585.test.jsx` + `guarantee-contract-h5-3520.test.jsx`，并执行 `git diff --quiet origin/develop -- frontend-mobile/src/pages/Checkout.jsx`（H5 源码未改），写 `R4_H5_VITEST_EXIT`/`R4_H5_SOURCE_UNCHANGED`/`R4_OK` 到 `docs/evidence/3631/R4-h5-regression.txt`。
- `r5`：Node 22 下 `./node_modules/.bin/eslint src/pages-weapp/Checkout.jsx -f json` 统计 `no-undef`；`npm run build:h5`；`npm run build:weapp`；对 `frontend-mobile/dist-weapp/**/*.wxml`（排除 `base.wxml`）用 `grep -lE '<(div|span|img|button|input|textarea|p|select|a)\b'` 统计命中文件数；写 `R5_ESLINT_UNDEF=0` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML_COUNT=0` `R5_OK=1` 到 `docs/evidence/3631/R5-build-lint-probe.txt`。
- `r6`：静态断言 `docs/spec/ui/ui.md` 含 #3631 布局句、`docs/cases/h5-weapp-differences.md` 含 A35 行；负例：临时副本删除对应句子后检测器必须判红；写 `R6_UI_DOC_LAYOUT=1` `R6_DIFF_DOC_A35=1` `R6_NEG_DETECTOR=1` `R6_OK=1` 到 `docs/evidence/3631/R6-docs-layout.txt`。
- 任一行失败/断言失败 → 产物 `RESULT: FAIL`、exit 1；基础设施失败 exit 2；不得伪造 token。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 本单为独立 Issue（正文无 `Parent: #N`），按 #170 将全量 `go test ./...` / 全量回归交给 Gate-Board `#2450`（分析时只读核对 `gh issue view 2450 --json state,labels`：`OPEN` 且含 `type:batch`）批次 gate 承担；行级证据仍只跑定向 vitest（R1–R4）、ESLint + fresh `build:h5`/`build:weapp` + wxml 探针（R5）与文档静态断言（R6），不得在合同行或证据产物中出现无 `-run` 的全量套件（避免 P20 `E_LOCAL_FULL_SUITE`）。
- 返工 gate：本轮 Rev 2 仅补全 Gate 归属；执行侧必须重跑 `pre-ready-check.sh`，**禁止** `--no-full-gate`，使其 P5 通过 `Gate-Board #2450`（`pass: covered by gate wave board #2450 (local scope)`），并刷新 `docs/evidence/3631/pre-ready-3631.json`、`docs/evidence/3631/plan.md`（与新 Accepted Plan 评论逐字一致）与 Work Summary（删除 `no-full-gate` 跳过表述）。

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §8.1（L4513 附近） | 仅写担保人三槽上传/模板下载功能口径，未定义 weapp 布局 | 在该节新增一条 #3631 布局口径：weapp 三个上传槽纵向逐行、每槽宽度 100%，不得同行 30% 宽导致固定 128px 上传框互相遮挡；「已选 X/2…」独立 block 行位于「+ 新增担保人 / − 收起」上方，两行均保留行间距，不得作为相邻 inline Text 叠放 | UI 规格是布局验收依据；补登防止 #3520 复测类重叠再次回归 |
| `docs/cases/h5-weapp-differences.md` §2（A34 之后） | 无担保人表单布局差异条目（仅 A33 模板下载） | 新增 A35「确认订单页担保人表单布局（#3631）」：H5 三上传槽同行 flex 保持现有布局；weapp 三槽纵向逐行（100% 宽）、已选计数独立行在新增/收起上方；判定为平台渲染差异（weapp `<text>` 默认 inline、上传框固定 128×80，30% 同行容器会遮挡），两端功能/交互语义等价（三槽可见可点、上传/删除/预览/保存与 ≥2 位选择逻辑一致，H5 不回归） | AGENTS.md 强制同步要求：涉及 H5↔weapp 差异且未覆盖时必须先补登可接受差异或另立收敛 Issue |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 「已选 X/2（需至少 2 位担保人）」与「− 收起 / + 新增担保人」同行重叠无间距 | 确认订单页展开差额押金 → 展开或收起「+ 新增担保人」 | `pages-weapp/Checkout.jsx:686-692` 两个相邻裸 Taro `<Text>` 默认 inline，`marginBottom` 写在 inline Text 上不产生独立行 | #3585/#3520 只断言文本存在/点击/上传/保存，不断言行结构与间距 | weapp 页面裸相邻 `<Text>` 对；本单担保人区状态/切换行 | 两个 `<Text>` 各自包进独立 `View` block 行（width 100%、marginBottom 8），状态行在上、切换行在下 | 新 R1 render 在修前同父相邻 span 判据为 false；修后 true；内联旧片段负例必须判 false | R1 render 结构断言 + `R1_NEGATIVE_RED` 自证伪 |
| 收起/新增切换后状态行与切换行仍贴在一起 | 点击切换表单后 `+ 新增担保人` 变 `− 收起` | 同 F1；切换仅改文案未改布局容器 | 既有测试只查 `+ 新增担保人` 文案存在，未查两行独立布局 | 同一担保人区 fallback/展开两态 | 两态共用独立 `View` 行结构，`onClick` 仅在 toggle-row | R1 点击收起后切换行仍独立且状态行仍在，结构判据保持 true | R1 断言展开/收起两态 DOM 结构 |
| 三上传槽（身份证正面/反面/担保合同）同行互相遮挡 | 打开「+ 新增担保人」表单 | `Checkout.jsx:665-678` 容器 `display:flex` 同行 + 子槽 `width:30%`，而 `IdPhotoUploader` 上传框固定 `w-32 h-20` 128×80，窄屏 30% 宽小于 128px 溢出覆盖相邻槽 | #3585/#3520 用 getByText 点击文案与 mock 上传，jsdom 不做几何测量；无布局断言 | 三槽空态占位框与已上传预览态（内部 `w-32` 128px） | weapp 页面容器改 `flexDirection: column` + 每槽 `width:100%`，不改固定尺寸上传组件 | 新 R2 render 修前容器 row/子槽 30% 判据为 false；修后 column/100% 为 true | R2 render 布局断言 + `R2_NEGATIVE_RED` 负例 |
| 已上传预览图的 ✕ 热区与相邻槽重叠/误触 | 某槽已上传（预览 128px 宽）且同排相邻槽也有占位框 | 预览框 `w-32` 在 30% 包装内溢出；相邻槽边界重叠 | 既有测试点击 `✕` 时 mock 总是能找到元素，未验证布局隔离 | `IdPhotoUploader` 预览态 `relative w-32` 与三槽同行包装 | 纵向全宽逐行后每槽独占一行，预览框与 ✕ 不再跨槽重叠 | R2 断言纵向容器与槽宽 100%，结合 R3 既有删除测试保持通过 | R2 结构断言 + R3 既有 3585 删除流程回归 |
| 三槽标签（身份证正面*/反面*/担保合同*）在 30% 窄列中挤压/换行错位 | 320–375px 窄屏打开新增担保人表单 | 30% 列宽约 80–100px，标签与固定 128px 上传框宽度不匹配 | 原有 weapp 测试未覆盖 320/375 窄屏布局 | 三个槽标签与上传占位框；同页其它 flex 30% 布局（本单不扩面） | 每槽 100% 宽、标签在上、上传框在下居中 | R2 断言三槽均 width 100% 且容器 column，标签/占位文案完整存在 | R2 结构断言 + 文档 ui.md 布局口径 |
| 三槽点击上传在布局改动后不可达 | 布局容器改为纵向后点击占位框「正面/反面/担保合同」 | 若误删 onClick/IdPhotoUploader 或包裹层遮罩，控件不可点 | 既有测试只点击一次/部分槽；新布局需证明三槽均可点 | 三槽 `IdPhotoUploader` 各自 `handleWeappChoose` | 保留原 `<IdPhotoUploader>` 组件与 props，仅改外层布局样式 | R2 依次点击三槽占位文案，`Taro.chooseImage` 被调用 3 次；未改前仍靠旧布局点击但仍失败于结构断言 | R2_SLOTS_CLICKABLE + R3 既有上传/删除/保存 render 回归 |
| 改动共享 `IdPhotoUploader` 或 H5 `Checkout.jsx` 导致 H5 或其它页面回归 | 误在共享组件加固定宽度/改默认 `uploadPath` 或顺手改 H5 布局 | 共享组件被 Register/ProfileComplete/EditProfile/H5 复用；H5 页面为独立副本 | 只跑 weapp 新测试无法发现 H5/共享组件回归 | H5 `pages/Checkout.jsx`、`IdPhotoUploader` 默认分支、Register/ProfileComplete/EditProfile 调用点 | 不改共享组件与 H5 页面，只在 weapp 页面包裹层改布局 | R4 既有 H5 #3585/#3520 render 必须通过且 H5 源码 diff 为空；R3 既有 weapp #3585/#3520 通过 | R4_H5_SOURCE_UNCHANGED + R4_H5_VITEST_EXIT + R3 回归 + ui/diff 文档口径 |
| 重排状态/切换节点顺序或换行后破坏保存/收起交互 | 调整 JSX 顺序时误把 onClick 放到状态行或删掉表单状态 | JSX 节点替换时事件绑定/条件渲染错位 | 既有测试只查 `+ 新增担保人` 点击展开，未覆盖收起后状态与切换共存 | 担保人新增表单 `showAddGuarantor` 状态、模板下载、选中 ≥2 逻辑 | 保留 `showAddGuarantor`/`setShowAddGuarantor` 原逻辑，仅给 toggle-row 绑定 onClick，状态行纯展示 | R1 展开→收起切换通过；R3 既有 3585/3520 保存/模板/选择测试全绿 | R1 交互断言 + R3 既有功能回归 |
| weapp 真机仍出现视觉重叠但 jsdom 结构断言通过 | jsdom 仅按 DOM 结构/内联样式判断，真机 CSS 盒模型/引擎可能不同 | 自动化证据边界：jsdom 不测量真实像素布局；`View`/`Text` 仅以 div/span 近似 | 本地 render 无法发现真机字体/盒模型差异 | weapp 真机确认订单页 | 结构上改为块级纵向全宽 + 行分隔，并保留 wxml 原生标签探针/构建证据；真机复测在验收阶段人工执行 | R1/R2 结构证据 + R5 fresh build:weapp + wxml 探针；真机由 Owner 在验收阶段复测 | Decision Lock D6 明确验收侧人工回执，不把本地证据当已验证真机 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 weapp 担保人「已选 X/2…」与「− 收起/+ 新增担保人」独立 block 行，状态在上、切换在下，不重叠（真实 `render(`/`fireEvent`/`screen`） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx` | `bash scripts/verify-3631.sh r1`（vitest jsdom 真实 `render(`/`fireEvent`/`screen`，weapp 分支） | `window.__wxjs_environment='miniprogram'` + `vi.resetModules()`；顾客 token + `pricingV2`；点「差额押金（减免）」→「+ 新增担保人」→ 查询两行并点击收起 | weapp 渲染分支（jsdom render） | 状态行与切换行为两个独立 `View` block（taro-shim 下 div），各 `width:100%`、`marginBottom:8px`，状态行 DOM 顺序在切换行之前，状态行只含状态 Text、切换行只含切换 Text；无同父相邻 inline span；点击切换行可展开/收起且结构保持；内联旧结构负例判据为 false | `bash scripts/verify-3631.sh r1` → `docs/evidence/3631/R1-status-toggle-rows.txt` |
| R2 weapp 担保人三上传槽纵向逐行、全宽 100%，无同行 30% 遮挡，三槽完整可见可点（真实 `render(`/`fireEvent`/`screen`） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx` | `bash scripts/verify-3631.sh r2`（vitest jsdom 真实 `render(`/`fireEvent`/`screen`，weapp 分支） | 同 R1 打开新增担保人表单（六项字段/三槽可见）；依次点击三槽占位文案「正面」「反面」「担保合同」，spy `Taro.chooseImage`/`Taro.uploadFile` | weapp 渲染分支（jsdom render） | 容器 `flexDirection: column` 且三子槽各 `width:100%`、`flexDirection: column`；子树不存在 `width:30%`；三槽标签/占位文案完整；三次点击均触发 chooseImage（共 3 次）；内联旧 row+30% 片段负例判据为 false | `bash scripts/verify-3631.sh r2` → `docs/evidence/3631/R2-photo-slots-stack.txt` |
| R3 weapp 担保人既有功能回归（布局改动不破坏三槽上传/删除/保存、模板下载、选择逻辑） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx` | `bash scripts/verify-3631.sh r3`（vitest jsdom 真实 `render(`/`fireEvent`/`waitFor` 定向回归 3 文件） | fix commit 后干净工作树；Node 22；新布局测试 + 既有 weapp #3585 上传/删除/保存测试 + 既有 weapp #3520 担保合同模板/上传测试 | weapp 渲染分支（jsdom render） | 3 个 vitest 文件 exit 0；既有 #3585 三槽上传 `/api/upload`、删除仅清本地、OCR key、保存 body 与 #3520 模板下载/降级/合同上传断言保持通过 | `bash scripts/verify-3631.sh r3` → `docs/evidence/3631/R3-weapp-functional-regression.txt` |
| R4 H5 确认订单页不回归（既有 H5 #3585/#3520 测试通过且 H5 源码未改） | `frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx`（仅作为 runner 入口脚本引用）、既有 H5 #3585/#3520 测试（未修改） | `bash scripts/verify-3631.sh r4`（vitest jsdom 真实 `render(` 定向回归 2 文件 + H5 页面源码未改断言） | fix commit 后干净工作树；Node 22；既有 H5 确认订单 render 测试 | H5（jsdom render） | H5 #3585 与 #3520 测试均 exit 0；H5 页面源码无 diff（未改），H5 三槽上传/删除/保存/模板下载语义不变 | `bash scripts/verify-3631.sh r4` → `docs/evidence/3631/R4-h5-regression.txt` |
| R5 变更源文件 ESLint（no-undef=0）+ fresh H5/weapp 构建 + weapp wxml 原生 HTML 探针 | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx` | `bash scripts/verify-3631.sh r5`（Node 22 ESLint + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；`frontend-mobile/node_modules` 可用 | weapp 构建与静态 | `R5_ESLINT_UNDEF=0`（`no-undef` 计数 0）；`R5_H5_BUILD_EXIT=0`；`R5_WEAPP_BUILD_EXIT=0`；`R5_WEAPP_RAW_HTML_COUNT=0`（dist-weapp 除 base.wxml 外无原生 HTML 交互/媒体标签） | `bash scripts/verify-3631.sh r5` → `docs/evidence/3631/R5-build-lint-probe.txt` |
| R6 核心文档同步口径（ui.md 布局规则 + h5-weapp-differences A35 可接受差异）静态断言与负例 | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`scripts/verify-3631.sh` | `bash scripts/verify-3631.sh r6`（`grep -Fq` 静态断言 + 负例副本检测） | fix commit 后工作树；文档已按 Core Update 更新 | docs（Markdown 静态断言） | ui.md 含 #3631 担保人新增表单 weapp 纵向逐行/状态切换分行布局口径；h5-weapp-differences.md 含 A35 行且写明 H5 保持/weapp 纵向逐行与平台判定；负例：临时副本删除对应句子后检测器必须判红 | `bash scripts/verify-3631.sh r6` → `docs/evidence/3631/R6-docs-layout.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest + jsdom 真实 `render(`/`fireEvent`/`screen` 渲染 weapp 分支 Checkout，断言状态/切换行结构与交互 + 内联旧结构负例 |
| R2 | render | vitest + jsdom 真实 `render(`/`fireEvent`/`screen` 渲染 weapp 分支 Checkout，断言三上传槽纵向全宽/无 30% 布局、三槽可点 + 内联旧结构负例 |
| R3 | render | vitest `render(` 定向回归 3 文件（新布局测试 + 既有 weapp #3585/#3520 功能断言） |
| R4 | render | vitest `render(` 定向回归 2 个既有 H5 文件 + H5 源码 diff 空检查 |
| R5 | static | ESLint no-undef + fresh build:h5/build:weapp + weapp wxml 原生 HTML 探针（非 UI 交互行为行；行为由 R1–R4 覆盖，Decision Lock D8 声明 Owner 豁免） |
| R6 | static | 文档口径静态断言 + 负例检测（非 UI 交互行为行，Decision Lock D8 声明 Owner 豁免） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | weapp jsdom：`window.__wxjs_environment='miniprogram'` + `vi.resetModules()`；顾客 token + `fixtures.pricingV2`；`fetch` mock 拦截 `/user/deposit-waiver/eligibility`（eligible true/id_photo_other_verified true）、`/public/instruments`、`/user/guarantors`、`/users/me`；`dialog` spy；内联旧 DOM 负例片段（div 内相邻 span 对） | weapp 确认订单页 `pages-weapp/Checkout` → 点「差额押金（减免）」→「+ 新增担保人」→ 等待「− 收起」与「已选 0/2…」→ 读取 `data-testid="guarantor-selected-status"` / `guarantor-toggle-row` → 点击切换行收起 | `docs/evidence/3631/R1-status-toggle-rows.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_RENDER=1` `R1_STATUS_SEPARATE_ROW=1` `R1_STATUS_ABOVE_TOGGLE=1` `R1_ROWS_HAVE_SPACING=1` `R1_NEGATIVE_RED=1` `R1_OK=1` | 状态行/切换行仍为同一父节点下相邻 inline span、状态不在切换上方、行无 width 100%/marginBottom、旧结构负例未被判红 → 对应 token 非 1 |
| R2 | weapp jsdom：同 R1 渲染/打开新增担保人表单；spy `Taro.chooseImage` 依次返回 3 个临时路径、spy `Taro.uploadFile` 返回 code 20000 url；内联旧 DOM 负例片段（flex row 容器 + 三个 width 30% 子槽） | weapp 确认订单页 `pages-weapp/Checkout` → 点「差额押金（减免）」→「+ 新增担保人」→ 读取 `data-testid="guarantor-photo-slots"` / 三个 `guarantor-slot-*` → 依次点击占位文案「正面」「反面」「担保合同」 | `docs/evidence/3631/R2-photo-slots-stack.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_RENDER=1` `R2_SLOTS_CONTAINER_COLUMN=1` `R2_SLOTS_FULL_WIDTH=1` `R2_NO_30_PERCENT=1` `R2_SLOTS_CLICKABLE=1` `R2_NEGATIVE_RED=1` `R2_OK=1` | 三槽容器仍为 row/flexWrap 同行、任一子槽仍 30% 宽或子树仍含 30% 宽、容器非 column、任一槽点击不触发 chooseImage、旧 row+30% 负例未被判红 → 对应 token 非 1 |
| R3 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；3 个 weapp vitest 文件：新布局测试 + `guarantor-id-upload-weapp-3585.test.jsx` + `guarantee-contract-weapp-3520.test.jsx`；既有 mock/fixtures 不修改 | `bash scripts/verify-3631.sh r3`（Node 22 vitest `render(`/`fireEvent`/`waitFor` 定向回归） | `docs/evidence/3631/R3-weapp-functional-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_VITEST_EXIT=0` `R3_OK=1` | 任一 weapp 测试失败/exit 非 0（如布局改动破坏三槽上传、删除、OCR key、保存或模板下载）→ exit 非 0 或对应 token 非期望值 |
| R4 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；2 个 H5 vitest 文件：`guarantor-id-upload-h5-3585.test.jsx` + `guarantee-contract-h5-3520.test.jsx`；`git diff origin/develop -- frontend-mobile/src/pages/Checkout.jsx` | `bash scripts/verify-3631.sh r4`（Node 22 vitest `render(` 定向回归 + H5 源码未改断言） | `docs/evidence/3631/R4-h5-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_H5_VITEST_EXIT=0` `R4_H5_SOURCE_UNCHANGED=1` `R4_OK=1` | 任一 H5 回归测试失败或 H5 源文件出现 diff → 对应 token 非期望值/exit 非 0 |
| R5 | fix commit 后干净工作树；Node 22；ESLint 检查 `frontend-mobile/src/pages-weapp/Checkout.jsx`；fresh `npm run build:h5`、`npm run build:weapp`；weapp 产物 wxml 探针 | `bash scripts/verify-3631.sh r5`（Node 22 ESLint + 双端 fresh 构建 + wxml 原生标签探针） | `docs/evidence/3631/R5-build-lint-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_ESLINT_UNDEF=0` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML_COUNT=0` `R5_OK=1` | ESLint no-undef > 0、H5/weapp 构建失败、dist-weapp 非 base.wxml 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签 → 对应 token 非期望值 |
| R6 | 更新后的 `docs/spec/ui/ui.md` 与 `docs/cases/h5-weapp-differences.md`；负例：`tmp/` 下临时副本分别删除 #3631 布局句与 A35 行 | `bash scripts/verify-3631.sh r6`（`grep -Fq` 文档静态断言 + 负例判定） | `docs/evidence/3631/R6-docs-layout.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_UI_DOC_LAYOUT=1` `R6_DIFF_DOC_A35=1` `R6_NEG_DETECTOR=1` `R6_OK=1` | 任一份文档缺对应布局/差异句、或负例副本未被检测器判红 → 对应 token 非 1 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3631`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 6 tokens（`R1_RENDER` `R1_STATUS_SEPARATE_ROW` `R1_STATUS_ABOVE_TOGGLE` `R1_ROWS_HAVE_SPACING` `R1_NEGATIVE_RED` `R1_OK`）；R2 7 tokens（`R2_RENDER` `R2_SLOTS_CONTAINER_COLUMN` `R2_SLOTS_FULL_WIDTH` `R2_NO_30_PERCENT` `R2_SLOTS_CLICKABLE` `R2_NEGATIVE_RED` `R2_OK`）；R3 2 tokens；R4 3 tokens；R5 5 tokens；R6 4 tokens。
- language：用户文案逐字断言「已选 0/2（需至少 2 位担保人）」「+ 新增担保人」「− 收起」「身份证正面*」「身份证反面*」「担保合同*」「正面」「反面」「担保合同」；DOM 结构断言 `data-testid` 逐字 `guarantor-selected-status` `guarantor-toggle-row` `guarantor-photo-slots` `guarantor-slot-front` `guarantor-slot-back` `guarantor-slot-contract`。
- derived values：布局布尔 token 均为 1；构建/退出 token 期望为 0；`R2_SLOTS_CLICKABLE=1` 对应 `Taro.chooseImage` 调用次数 3（非 0/1/2）。
- title/section order：R1 断言状态行 DOM 顺序在切换行之前且两态（展开/收起）均成立；R2 断言三槽顺序为正面→反面→担保合同；R6 断言 docs/spec/ui/ui.md 含 #3631 布局句、docs/cases/h5-weapp-differences.md 含 A35 行。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3631` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3631/R1-status-toggle-rows.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3631/R2-photo-slots-stack.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3631/R3-weapp-functional-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3631/R4-h5-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3631/R5-build-lint-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3631/R6-docs-layout.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3631.sh r1` | `docs/evidence/3631/R1-status-toggle-rows.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + `@testing-library` render/fireEvent/screen 结构断言全绿 + 旧结构负例判红 | `R1_RENDER=1` `R1_STATUS_SEPARATE_ROW=1` `R1_STATUS_ABOVE_TOGGLE=1` `R1_ROWS_HAVE_SPACING=1` `R1_NEGATIVE_RED=1` `R1_OK=1` | 两个 Text 仍同父相邻 inline、状态不在切换上方、行缺 width 100%/marginBottom、旧结构负例未被检测器判红 → 对应 token 非期望值或 exit 非 0 | dev |
| R2 | `bash scripts/verify-3631.sh r2` | `docs/evidence/3631/R2-photo-slots-stack.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + `@testing-library` render/fireEvent/screen 布局与可点断言全绿 + 旧结构负例判红 | `R2_RENDER=1` `R2_SLOTS_CONTAINER_COLUMN=1` `R2_SLOTS_FULL_WIDTH=1` `R2_NO_30_PERCENT=1` `R2_SLOTS_CLICKABLE=1` `R2_NEGATIVE_RED=1` `R2_OK=1` | 三槽仍同行 row/任一槽 30% 宽/容器非 column、三槽点击未全部触发 chooseImage、旧结构负例未被判红 → 对应 token 非期望值或 exit 非 0 | dev |
| R3 | `bash scripts/verify-3631.sh r3` | `docs/evidence/3631/R3-weapp-functional-regression.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + vitest 定向 render 回归 3 文件 | `R3_VITEST_EXIT=0` `R3_OK=1` | 任一 weapp 回归测试失败（上传/删除/保存/模板/布局）→ vitest exit 非 0 或 token 非期望值 | dev |
| R4 | `bash scripts/verify-3631.sh r4` | `docs/evidence/3631/R4-h5-regression.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + vitest 定向 render 回归 2 文件 + H5 源码未改 | `R4_H5_VITEST_EXIT=0` `R4_H5_SOURCE_UNCHANGED=1` `R4_OK=1` | 任一 H5 回归测试失败或 H5 源文件有 diff → 对应 token 非期望值或 exit 非 0 | dev |
| R5 | `bash scripts/verify-3631.sh r5` | `docs/evidence/3631/R5-build-lint-probe.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + Node 22 ESLint no-undef 计数 + fresh build:h5/build:weapp + wxml 探针 | `R5_ESLINT_UNDEF=0` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML_COUNT=0` `R5_OK=1` | ESLint no-undef > 0、构建 exit 非 0、dist-weapp 非 base.wxml 含原生 HTML 交互/媒体标签 → 对应 token 非期望值；跑全量测试套件作为行级命令 → 不允许（由批次 gate 承担） | dev |
| R6 | `bash scripts/verify-3631.sh r6` | `docs/evidence/3631/R6-docs-layout.txt` | exit 0 + 首行 provenance + 末行 RESULT PASS + `verify_lib_finish` 对账 + 文档静态断言 + 负例判定 | `R6_UI_DOC_LAYOUT=1` `R6_DIFF_DOC_A35=1` `R6_NEG_DETECTOR=1` `R6_OK=1` | 任一份文档缺 #3631 布局/差异句或负例副本未被检测器判红 → 对应 token 非期望值或 exit 非 0 | dev |

## Input Truth & Tool Preflight

- Source of truth：Issue #3631 正文 + `origin/develop` 源码（baseline `6837bfdd7`）；`frontend-mobile/src/pages-weapp/Checkout.jsx:665-692` 为缺陷定位；`frontend-mobile/src/components/IdPhotoUploader.jsx:328-351` 为固定上传框尺寸来源；`docs/spec/ui/ui.md:4513` 与 `docs/cases/h5-weapp-differences.md` 为文档口径来源。
- 差异核对（只读，analyze 已执行）：
  - `sed -n '660,696p' frontend-mobile/src/pages-weapp/Checkout.jsx` → 三槽 30% 同行容器 + 相邻裸 Text（与 Issue 描述一致）。
  - `sed -n '540,650p' frontend-mobile/src/pages/Checkout.jsx` → H5 独立副本为 flex 同行三槽 + 顶部已选计数；本单不改 H5。
  - `sed -n '325,352p' frontend-mobile/src/components/IdPhotoUploader.jsx` → 上传框 `w-32`/`w-32 h-20`（128×80），共享组件不修改。
  - `rg -n "IdPhotoUploader" frontend-mobile/src` → 确认共享组件被 Register/ProfileComplete/EditProfile/Checkout/Checkout-weapp 共用。
  - `git log --oneline -5 -- frontend-mobile/src/pages-weapp/Checkout.jsx` → 最近 #3585/#3561/#3518 等相关提交；`#3585` 已把三槽 `uploadPath="/upload"` 固定。
- 工具前置：Node 22（Taro v4 不支持 Node 24）；`frontend-mobile/node_modules` 已安装；vitest 配置别名 `@tarojs/components` → `src/taro-shim.js`、`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`；重命令经 `scripts/heavy-run.sh --scope host` 单条持锁；缺失依赖/Node 22 → runner 输出 `MISSING_INFRA` exit 2，不得判 PASS。
- 工具盲区：① jsdom 以 div/span 近似 Taro View/Text，断言的是 DOM 结构与内联样式契约，不测量真实像素；weapp 真机视觉复测属验收阶段人工回执（Decision Lock D6）；② `Taro.chooseImage`/`uploadFile` 在测试中为 spy，不验证真实相册权限/上传网络；③ 本单纯前端改动，R3/R4 只跑定向 vitest、R5 跑 ESLint + 构建，不含全量 `npm run smoke` 或 `go test ./...`（避免 P20 `E_LOCAL_FULL_SUITE`）；④ 不触碰后端/DB/生产数据。
- 损坏输入/失败出口：缺失 `data-testid` 或布局结构不符合 → R1/R2 render 断言失败判红；文档缺关键句/负例未判红 → R6 判红；构建/ESLint/回归失败 → 对应 runner 行 `RESULT: FAIL` 且 exit 1；基础设施缺失 exit 2。

### Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 weapp 担保人三上传槽采用纵向逐行全宽布局（容器 `flexDirection: column`，每槽 `width:100%`、`flexDirection: column`、标签在上上传框在下居中）；状态行在上、切换行在下，两行独立 `View` block（`width:100%`、`marginBottom:8px`） | Architect | Issue 验收建议明确允许「纵向逐行」与「状态单独一行在切换上方/两端分置」；本单取左右不依赖宽度的纵向方案 | 若实现仍用同行百分比宽度或相邻 inline Text → R1/R2 判红，必须按本锁定重做 |
| D2 仅改 `frontend-mobile/src/pages-weapp/Checkout.jsx` 的担保人区外层布局，不改 `frontend-mobile/src/components/IdPhotoUploader.jsx` 与 H5 `frontend-mobile/src/pages/Checkout.jsx` | Architect | 共享组件被多页面复用；H5 为独立副本且 Issue 要求 H5 不回归；源码与既有测试守护 | 若误改共享组件/H5 → R4 回归/diff 断言判红并回滚；H5 若窄屏另有重叠问题另立 Issue |
| D3 不改上传端点、保存 body、OCR 填充、模板下载、担保人选择/校验与 ≥2 位拦截逻辑；保留三槽 `uploadPath="/upload"` 与 `onChange` | Architect | #3585/#3520 已实现并通过；本单纯布局修复 | 若功能测试回归失败 → R3 判红，必须修复布局时保留原逻辑 |
| D4 新增布局测试必须含真实 `render(`/`fireEvent`/`screen` 结构断言与内联旧结构负例（旧结构判据必须为 false）；要求红绿实证 | Architect | Issue `bug` 标签 + `verification-matrix` 要求红绿；旧结构负例证明断言非恒真 | 若测试在基线上不失败或负例不判红 → 视为测试无效，不得 accept |
| D5 文档先行：按 Core Update 更新 `docs/spec/ui/ui.md` §8.1 与 `docs/cases/h5-weapp-differences.md` §2（新增 A35），并纳入 R6 静态断言 | Architect | `AGENTS.md` 核心文档一致性 + H5↔weapp 强制同步 | 若文档未先更新 → R6 判红；不得以代码绕过文档同步 |
| D6 weapp 真机视觉复测（真机窄屏无重叠、三槽可点/上传/删除/预览正常）由 Owner 在验收阶段（status:waitForConfirm/readyForConfirm）人工执行并回执；本单自动化证据边界为 jsdom 结构 render + fresh build:weapp + wxml 探针 | Architect | jsdom 不测量真实像素/真机引擎；本地无真机自动化环境；属验收侧人工确认，不是代码未完成项 | 不得把 R1/R2/R5 的本地证据写成「真机已验证」；若真机复测仍重叠，按 fixreview 返工而非关闭 |
| D7 selector 返回 `WARN:CHECK_UNKNOWN_TAG scope:mobile`（宽泛平台标签，未匹配 check tag）；baseline 5 模块按选择器读取，未选模块执行内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED`（core-doc-check/core-update-audit 已在前文与 Core Update 覆盖；frontend-ui-interaction-check 由 R1/R2/R3 真实 render 覆盖；render-smoke-check 由 R1/R2/R3/R4 render 覆盖；api-path-check 本单无 API 改动；i18n-scan 不新增文案 key；其余按最小步骤跳过） | Architect | 选择器输出已记录；`WARN:CHECK_UNKNOWN_TAG` 必须登记不得静默 | 无阻塞 |
| D8 R5/R6 的 `evidence_type: static` 属非 UI 交互行为行；真实 UI 交互行为由 R1–R4 render 覆盖；Owner 豁免 R5/R6 静态证据行 | Architect | 遵循 `verification-matrix.md` §2.1/§2.2 与既有静态豁免先例 | 若评审拒绝豁免 → 回 Architect 将静态检查并入 render/命令行（不删断言） |
| D9 口径权威：本单为缺陷修复，采用 `target_semantics`（担保人表单在三槽/状态切换上不得重叠且控件可见可点）；现状 30% 同行与相邻 inline Text 仅作缺陷事实，不作为目标口径 | Architect | Issue 正文现象与验收建议；不构成 `historical_baseline` 与规格混用 | 不得以现状实现否定修复目标 |
| D10 真实 weapp 认证/上传权限、预生产/线上发布包版本验证属部署/验收侧；本单不做部署动作 | Architect | 本单仅本地修复与证据；`make release`/上传小程序不由 AI 执行 | 不以本地构建成功声称线上已验证 |
| D11 独立 Issue 全量 gate 归属：`Gate Scope: local` + `Gate-Board: #2450`（OPEN + `type:batch`，由批次 gate 承担全量回归）；本单行级证据只跑定向测试，`pre-ready-check.sh` 禁止 `--no-full-gate` | Architect | Issue #3631 无 `Parent:`；`pre-ready.md` §7「No build system」豁免不成立；Round 1 plan_gap 要求补齐合法全量 gate 归属 | 若看板关闭/失去 `type:batch` 或仍以 `--no-full-gate` 跳过 → P5 `E_GATE_SCOPE_UNBOUND`/N/A 判红，必须先修复 gate 归属再 ready |

### Out of Scope

- H5 确认订单页担保人布局改造（H5 独立副本保持现状，只要求不回归；若 H5 窄屏也有重叠另立 Issue 关联 #2172）。
- 共享 `IdPhotoUploader` 固定尺寸（`w-32`/`h-20`）与默认 `uploadPath=''` 行为改造，及其它调用点（Register / ProfileComplete / EditProfile / 其他 IdPhoto 页面）重构。
- 后端 `POST /api/upload` / `POST/DELETE /api/user/id-photo` / `POST /api/user/guarantors` / `POST /api/user/idcard-ocr` 等接口行为、模型、迁移、权限改动（全部保持现状；本单只改 weapp 页面布局）。
- 担保合同模板 PDF 汉字方框问题（Issue 已说明待确认是否属模板源文档，非本单运行时代码布局范围；另行处理）。
- 新增 `docs/cases/h5-weapp-differences.md` 之外的平台差异条目；H5/weapp 功能语义修改（上传/删除/保存/选择/校验逻辑不变）。
- 真机/预生产/线上发布包版本验证与部署（属验收阶段人工回执，Decision Lock D6/D10；本地证据不替代）。
- `SKIP:CHECK_NOT_SELECTED`：`core-doc-check`（内联：已读核心文档并列出 Core Update）、`core-update-audit`（内联：Core Update 表列明目标/内容/原因）、`frontend-ui-interaction-check`（内联：R1/R2/R3 真实 render 覆盖控件可见可点，R5 覆盖 wxml 原生标签探针）、`render-smoke-check`（内联：R1–R4 即 jsdom render 冒烟）、`i18n-scan`（内联：不新增用户可见文案 key）、`api-path-check`（内联：无 API 改动）、`reachability`（内联：weapp 页面 `pages-weapp/Checkout` 已注册路由且 `depositWaived` 路径既有 #3520/#3585 测试可达）、其余未选中模块按最小内联步骤跳过。

### Files（变更文件清单）

实现（移动端）：

- `frontend-mobile/src/pages-weapp/Checkout.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx`

文档：

- `docs/spec/ui/ui.md`
- `docs/cases/h5-weapp-differences.md`

脚本与证据：

- `scripts/verify-3631.sh`
- `docs/evidence/3631/plan.md`
- `docs/evidence/3631/R1-status-toggle-rows.txt`
- `docs/evidence/3631/R2-photo-slots-stack.txt`
- `docs/evidence/3631/R3-weapp-functional-regression.txt`
- `docs/evidence/3631/R4-h5-regression.txt`
- `docs/evidence/3631/R5-build-lint-probe.txt`
- `docs/evidence/3631/R6-docs-layout.txt`
- `docs/evidence/3631/evidence.json`
- `docs/evidence/3631/pre-ready-3631.json`

## Replay Availability

- 全部证据仓库内可复跑：R1/R2 为 `frontend-mobile/scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx` 的 vitest jsdom 真实 `render(`/`fireEvent`/`screen` 断言（mock fetch/Taro，无网络/真实账号/后端依赖，并内联旧结构负例自证伪）；R3 为 weapp 3 个定向 render 测试（新布局 + #3585 + #3520）；R4 为 H5 2 个既有定向 render 测试 + H5 源码未改检查；R5 为 Node 22 ESLint + fresh `build:h5`/`build:weapp` + weapp wxml 原生标签探针；R6 为文档口径静态断言 + 负例判定。不引用 session/`.rpt`/`.dat`，无需 Seafile，不触碰开发/预生产数据库。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`diag-feasibility.md`）。

### Workload

- Size: S
- Basis: 1 个 weapp 页面文件（担保人区两处布局改造）+ 1 个新 page-smoke render 测试 + 1 个 verify runner + 2 份文档（ui.md 布局口径 + h5-weapp-differences A35）+ 6 条合同行；无后端/无 API/无迁移/无新依赖
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*


