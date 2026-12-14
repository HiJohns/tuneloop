## Accepted Plan (Rev 1)

Issue: #3229 — [Task] Staff instrument detail shows blank title instead of SN
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,frontend,bug,scope:mobile" --files "frontend-mobile/src/pages/StaffInstrumentDetail.jsx,frontend-pc/src/pages/InstrumentDetailUser.jsx,frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `scope:mobile`：三个标签不在 `prompts/checks/index.tsv`，按 **D8** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不改交互控件/导航，只改标题绑定字段，可达性由 R1 渲染断言 + R4 产物探针承担）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **D10**，无冲突）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/label/locale/export 共享契约变更）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改 API/模型/`.rpt`，零 `backend/**` diff）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言直接判定）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | 标题渲染裸用 `instrument.name`（无兜底），该元素上方无其它标题 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:245` |
| 2 | 同页 SN 行已用 `instrument.sn` 加 `-` 兜底，即页面自身已证明 sn 可用 | `StaffInstrumentDetail.jsx:253` |
| 3 | 页面数据来自 `GET /api/instruments/:id`（注册于 `backend/main.go:365`） | `StaffInstrumentDetail.jsx:64` |
| 4 | 该 handler 的响应 map **只输出 `sn`，没有 `name` 键** | `backend/handlers/api.go:43`（函数）、`:140-167`（map，`"sn": instrument.SN` 在 `:146`） |
| 5 | `models.Instrument`（87-123 行）**没有 Name 字段**，只有 `SN string json:"sn"`（:99）→ 查询永不 SELECT name，接口不可能返回 name | `backend/models/models.go:87`、`:99` |
| 6 | `instruments.name` 列是死列：迁移 064 加过 `name VARCHAR(255)`，模型已不再映射；Issue 实测 221 行全 NULL | `backend/database/migrations/064_add_instrument_name.up.sql:1` |
| 7 | 公开列表/详情同样只输出 `sn`（列表 map 无 name） | `backend/handlers/api.go:525` |
| 8 | 其它移动端页面均带兜底：`instrument.name` 加 `sn` 兜底 | `pages/Home.jsx:63`、`pages/Detail.jsx:295`、`pages/Checkout.jsx:483`、`pages-weapp/Home.jsx:99`、`pages-weapp/Detail.jsx:273`、`pages-weapp/Checkout.jsx:497` |
| 9 | 仅剩两处非展示位裸用：加购快照 `name: instrument?.name`（消费者早已 `item.sn` 加 `item.name` 兜底，`Cart.jsx:580` / `Checkout.jsx:1181`） | `pages/Detail.jsx:93`、`pages-weapp/Detail.jsx:97` |
| 10 | PC 顾客详情图片 `alt` 裸用 `instrument.name` → 渲染为 `undefined N` | `frontend-pc/src/pages/InstrumentDetailUser.jsx:175` |
| 11 | 共享组件 `InstrumentInfo` 只用 `sn`，不含 name（本单不受影响） | `frontend-mobile/src/components/InstrumentInfo.jsx:62` |
| 12 | 双端共用同一 `.jsx`：H5 路由 `/staff/instrument/:id` 与 `/staff/instrument`（入口用 query），weapp 页 `pages-weapp/staff-instrument-detail` 薄壳直接复用该 jsx | `frontend-mobile/src/App-H5.jsx:301-302`、`frontend-mobile/src/pages-weapp/staff-instrument-detail/index.tsx`、`frontend-mobile/src/app.config.ts:40` |
| 13 | 该页**无既有渲染用例**（`scripts/page-smoke/` 无 `StaffInstrumentDetail` 命中）→ 无需翻转既有断言；新用例自动被 `vitest include: scripts/page-smoke/**/*.test.jsx` 收录进 `npm run smoke` | `frontend-mobile/vitest.config.js` |
| 14 | 既有 smoke 档位：`installFetchMock`（setup 自动安装）+ `makeToken()`（STAFF + tid/oid）+ `data-testid` 断言范式 | `frontend-mobile/scripts/page-smoke/setup.js`、`mock-platform.js`、`staff-order-gate-2964.test.jsx` |
| 15 | `data-testid` 在两端产物均可保留：weapp 侧既有多处（含 `detail-title`） | `frontend-mobile/src/pages-weapp/Detail.jsx:273` |
| 16 | ESLint 口径：`no-undef: error`，`i18n/no-hardcoded-ui-string: warn`；`*.test.jsx` 在 ignores 内 | `frontend-mobile/eslint.config.mjs` |
| 17 | 构建必须 Node 22（Taro v4 在 Node 24 下 `module is not defined in ES module scope`） | `AGENTS.md` §Node.js 版本要求 |

## 变更设计（实现前锁定）

### D1 `StaffInstrumentDetail.jsx` 标题改用 SN（本单核心）

```jsx
// frontend-mobile/src/pages/StaffInstrumentDetail.jsx:245（修前）
<Text className="text-lg font-black">{instrument.name}</Text>
// 修后
<Text data-testid="staff-instrument-title" className="text-lg font-black">{instrument.sn || '-'}</Text>
```

- 用 `sn`（不写 name 与 sn 的双分支兜底）：接口与模型都没有 name（事实 4/5），双分支兜底等价于只写 sn，但会保留一个永不生效的分支，误导后续读者。
- 空值兜底：`sn` 列无 NOT NULL 约束（`varchar(100)`，`models.go:99`），空值不得渲染空白。
- 只改这一个展示点；`className`、状态徽标、SN 行、其余版块不动（页面结构零改动）。

### D2 为标题加 `data-testid="staff-instrument-title"`（证据钩子）

- 仅测试钩子，不改视觉/文案；仓库既有范式 `data-testid="detail-title"`（`pages-weapp/Detail.jsx:273` 已进 weapp 构建，风险为零）。
- 让 R1 能断言**标题元素本身**，而不是 `document.body.textContent` 里任意一处 SN（后者在修复前也会被 SN 行命中 → 无法判红）。

### D3 PC 顾客详情图片 `alt` 去 name

```jsx
// frontend-pc/src/pages/InstrumentDetailUser.jsx:175（修前）
alt={`${instrument.name} ${idx + 1}`}
// 修后
alt={`${instrument.sn || '乐器'} ${idx + 1}`}
```

- Issue「同类扫描」要求裸用一律改 sn 或加 name/sn 双兜底；该页 h1 已用 `instrument.brand || instrument.sn`（`:191`），alt 与标题口径对齐。
- 该页数据来自公开接口（只返回 `sn`，事实 7），修前 alt 实际是 `undefined 1`。

### D4 同类扫描口径（R6）

- 扫描 `frontend-mobile/src` + `frontend-pc/src` 的 `instrument.name` / `instrument?.name`。
- **判红条件**：非加购快照（`name: instrument?.name`）且不带空值兜底的命中 = 文案/标题位裸用。
- **allowlist（精确 2 行，禁止新增）**：`pages/Detail.jsx:93`、`pages-weapp/Detail.jsx:97` 的加购快照赋值 — 非展示位，消费者 `item.sn` 加 `item.name` 兜底（`Cart.jsx:580`、`Checkout.jsx:1181`），语义收敛另立单（Out of Scope）。
- 判据必须可假：对 `tmp/` 内的植入文件（含一行裸展示位）执行同一函数，必须命中 1（`R6_PLANT_NEGATIVE=1` 证明扫描不是恒 0）。

### D5 证据形态

- R1 = jsdom `render(` 真实渲染（`@testing-library/react` + `MemoryRouter`），修复前形态用内联 `NaiveTitle` 复现（标题为空），证明断言可假。
- R2/R3/R4 = 构建/全量冒烟/weapp 产物探针（共用同一份共享 jsx，两端同源）。
- R5 = 改动源文件 ESLint；R6 = 静态结构扫描（不得替代 R1 的运行期渲染证据，见 D5/D9）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 员工端「乐器详情」标题空白；对**所有**乐器成立（生产/预生产 `instruments.name` 全 NULL） |
| trigger | H5 打开 `/staff/instrument?id=<id>`；weapp 打开 `pages-weapp/staff-instrument-detail/index?id=<id>` |
| root cause | 展示层读取 `instrument.name`，但接口不返回该字段（模型无 `Name`，handler map 无 `name`），且组件无空值兜底 → React 渲染空文本 |
| test blind spot | `scripts/page-smoke/` 无该页渲染用例；构建通过 + 无 JS 报错，空白标题不进任何断言 |
| same-class paths | 其余页面均为 name/sn 双兜底（合规）；PC `InstrumentDetailUser` 的 `alt` 裸用；加购快照 `name` 恒 undefined（消费者已兜底） |
| fix layer | 前端展示层（唯一共享 jsx，H5/weapp 同源）；后端零改动 |
| red-green | 红：修前 `NaiveTitle` 渲染为空（`R1_NAIVE_TITLE_EMPTY=1`）且标题断言取不到 sn；绿：修后标题文本 = `sn`（`R1_TITLE_EQUALS_SN=1`） |
| prevention | 新增该页 jsdom 渲染回归；R6 静态扫描（裸用归零 + 植入负例）；R2/R3/R4 双端构建与冒烟 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 标题绑定 SN：渲染后标题元素文本 = 该乐器 `sn`；`sn` 为空时显示 `-`；修前形态（裸 `instrument.name`）渲染为空（可假） | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx` | `bash scripts/verify-3229.sh r1`（内部 `vitest run` 单文件，`render(` + `@testing-library` DOM 断言） | 修后工作树；夹具 A `sn=32143124153`（无 name 键）、夹具 B `sn=''`；`GET /api/instruments/:id` 与 `/activity-log` 均打桩 | H5（jsdom 渲染同一共享 jsx） | `R1_RENDER_ERRORS=0`、`R1_TITLE_EQUALS_SN=1`、`R1_TITLE_DASH_FALLBACK=1`、`R1_NAIVE_TITLE_EMPTY=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3229/R1-title-render.txt` |
| R2 H5 构建通过 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`scripts/verify-3229.sh` | `bash scripts/verify-3229.sh r2`（内部 `npm run build:h5`） | 修后工作树，Node 22 | H5 | `R2_H5_BUILD_EXIT=0` | `docs/evidence/3229/R2-h5-build.txt` |
| R3 全量页面冒烟回归通过（含 R1 新用例） | `frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx`、`scripts/verify-3229.sh` | `bash scripts/verify-3229.sh r3`（内部 `npm run smoke`） | 修后工作树，Node 22 | H5（jsdom 全量） | `R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3229/R3-h5-smoke.txt` |
| R4 weapp 构建通过且产物无原生 HTML 交互标签、该页进入产物 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`scripts/verify-3229.sh` | `bash scripts/verify-3229.sh r4`（内部 `npm run build:weapp` + wxml 探针） | 修后工作树，Node 22 | weapp | `R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_NATIVE_TAGS=0`、`R4_WEAPP_PAGE_BUNDLE=1` | `docs/evidence/3229/R4-weapp-probe.txt` |
| R5 改动源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-pc/src/pages/InstrumentDetailUser.jsx` | `bash scripts/verify-3229.sh r5`（两个包各自 `eslint.config.mjs`，分别执行一次 `npx eslint`） | 修后工作树 | H5 + weapp 共用源 / PC | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=2` | `docs/evidence/3229/R5-eslint.txt` |
| R6 同类扫描：文案位裸用 `instrument.name` 归零；仅允许 2 行加购快照；植入负例可被同一判据捕获（源码结构断言） | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-pc/src/pages/InstrumentDetailUser.jsx` | `bash scripts/verify-3229.sh r6`（`grep` 静态扫描 + `tmp/` 植入负例） | 修后工作树 | H5 + weapp 共用源 / PC（静态） | `R6_NAKED_DISPLAY_USES=0`、`R6_SNAPSHOT_ALLOWLIST=2`、`R6_PLANT_NEGATIVE=1` | `docs/evidence/3229/R6-naked-scan.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩：`/api/instruments/inst-1` → `{code:20000,data:{id:'inst-1', sn:'32143124153', stock_status:'available', category_name:'小提琴', level_name:'专业', site_name:'朝阳网点', pricing:'[]', properties:{}, images:[], media:{display:[]}}}`（**无 `name` 键**，与真实接口一致）；`/api/instruments/inst-1/activity-log` → `{sessions:[]}`；夹具 B 同结构但 `sn:''`；`localStorage.token=makeToken()`（STAFF） | `render(<MemoryRouter initialEntries={['/staff/instrument?id=inst-1']}><Routes><Route path="/staff/instrument" element={<StaffInstrumentDetail/>}/></Routes></MemoryRouter>)` | `docs/evidence/3229/R1-title-render.txt` | 见 Assertions R1 | 标题改回 `{instrument.name}` → `R1_TITLE_EQUALS_SN` 变 `0`；去掉 `data-testid` → 取不到标题（`R1_TITLE_EQUALS_SN` 变 `-`）；`-` 兜底丢失 → `R1_TITLE_DASH_FALLBACK` 变 `0`；NaiveTitle 不再为空 → 判据失效（`R1_NAIVE_TITLE_EMPTY` 变 `0`） |
| R2 | 修后 fix commit 工作树 + Node 22 | `npm run build:h5`（`frontend-mobile/`） | `docs/evidence/3229/R2-h5-build.txt` | `R2_H5_BUILD_EXIT=0` | 构建失败 → 非 `0`；Node 24 构建 Taro v4 → 失败（须 Node 22） |
| R3 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含新增 R1 文件） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3229/R3-h5-smoke.txt` | `R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0` | 任一既有用例回归 → `R3_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R3_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R3_SMOKE_FAILED_TOKENS` 非 `0` |
| R4 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 探针 | `docs/evidence/3229/R4-weapp-probe.txt` | `R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_NATIVE_TAGS=0`、`R4_WEAPP_PAGE_BUNDLE=1` | weapp 可达路径引入原生 `div/img/button` → `R4_WEAPP_NATIVE_TAGS` 非 `0`；页面未进构建（`pages-weapp/staff-instrument-detail/index.js` 缺失）→ `R4_WEAPP_PAGE_BUNDLE` 变 `0` |
| R5 | 修后 fix commit 工作树 | runner 内分两个 cwd 执行：`frontend-mobile` 跑 `npx eslint src/pages/StaffInstrumentDetail.jsx`；`frontend-pc` 跑 `npx eslint src/pages/InstrumentDetailUser.jsx`（两个包各有 `eslint.config.mjs`，合计 2 文件） | `docs/evidence/3229/R5-eslint.txt` | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=2` | 漏 import / 变量未定义 → `R5_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 个文件 → `R5_ESLINT_FILES` 变 `1` |
| R6 | 修后 fix commit 工作树；植入副本 `tmp/plant-3229/frontend-mobile/src/__plant.js`（含 `<Text>{instrument.name}</Text>`） | `grep -rnE 'instrument\??\.name'` + 判定函数（文案位裸用 / 加购快照 / 兜底） | `docs/evidence/3229/R6-naked-scan.txt` | `R6_NAKED_DISPLAY_USES=0`、`R6_SNAPSHOT_ALLOWLIST=2`、`R6_PLANT_NEGATIVE=1` | 漏改标题或 PC alt → `R6_NAKED_DISPLAY_USES` 非 `0`；扫描正则失效（植入不被命中）→ `R6_PLANT_NEGATIVE` 变 `0`；新增第三处快照裸用 → `R6_SNAPSHOT_ALLOWLIST` 非 `2` |

### Assertions

- **R1**：`R1_RENDER_ERRORS=0`、`R1_TITLE_EQUALS_SN=1`、`R1_TITLE_DASH_FALLBACK=1`、`R1_NAIVE_TITLE_EMPTY=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的标题元素**（`[data-testid="staff-instrument-title"]`）文本等于夹具 A 的 `sn`（`32143124153`），不是源码变量名；夹具 A **不含 `name` 键**，与 `GET /api/instruments/:id` 实际响应同形。
  - 可假性：同一文件内 `NaiveTitle`（`{instrument.name}` 修前形态）渲染文本必须为空串 → 证明「标题取到 sn」不是恒真断言。
- **R2**：`R2_H5_BUILD_EXIT=0`。
- **R3**：`R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0`。
- **R4**：`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_NATIVE_TAGS=0`、`R4_WEAPP_PAGE_BUNDLE=1`。
- **R5**：`R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=2`。
- **R6**：`R6_NAKED_DISPLAY_USES=0`、`R6_SNAPSHOT_ALLOWLIST=2`、`R6_PLANT_NEGATIVE=1`。
- **provenance**：6 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`FAILED_TOKENS` 非零；`docs/evidence/3229/` 内不得出现无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3229/R1-title-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3229/R2-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3229/R3-h5-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3229/R4-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3229/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3229/R6-naked-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3229.sh r1` | `docs/evidence/3229/R1-title-render.txt` | exit 0；首行 provenance；单文件 `vitest run` + `@testing-library` 渲染断言 `R1_RENDER_ERRORS=0`、`R1_TITLE_EQUALS_SN=1`、`R1_TITLE_DASH_FALLBACK=1`、`R1_NAIVE_TITLE_EMPTY=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_RENDER_ERRORS=0`、`R1_TITLE_EQUALS_SN=1`、`R1_TITLE_DASH_FALLBACK=1`、`R1_NAIVE_TITLE_EMPTY=1`、`R1_VITEST_EXIT=0` | 标题改回 `{instrument.name}` → `R1_TITLE_EQUALS_SN` 变 `0`；漏 `-` 兜底 → `R1_TITLE_DASH_FALLBACK` 变 `0`；NaiveTitle 不为空（断言失效）→ `R1_NAIVE_TITLE_EMPTY` 变 `0` | dev |
| R2 | `bash scripts/verify-3229.sh r2` | `docs/evidence/3229/R2-h5-build.txt` | exit 0；首行 provenance；`npm run build:h5` 退出码进 token `R2_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R2_H5_BUILD_EXIT=0` | 构建失败 → `R2_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） | dev |
| R3 | `bash scripts/verify-3229.sh r3` | `docs/evidence/3229/R3-h5-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数/失败计数 `R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `R3_SMOKE_EXIT` 非 `0`；新用例未收录 → `R3_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `R3_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R4 | `bash scripts/verify-3229.sh r4` | `docs/evidence/3229/R4-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中 + 页面产物存在 `R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_NATIVE_TAGS=0`、`R4_WEAPP_PAGE_BUNDLE=1`；末行 `RESULT: PASS` | `R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_NATIVE_TAGS=0`、`R4_WEAPP_PAGE_BUNDLE=1` | 引入原生 `div/img/button` → `R4_WEAPP_NATIVE_TAGS` 非 `0`；页面未进构建 → `R4_WEAPP_PAGE_BUNDLE` 变 `0` | dev |
| R5 | `bash scripts/verify-3229.sh r5` | `docs/evidence/3229/R5-eslint.txt` | exit 0；首行 provenance；两文件 ESLint 退出码与 `no-undef` 命中 `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=2`；末行 `RESULT: PASS` | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=2` | 漏 import → `R5_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `R5_ESLINT_FILES` 变 `1` | dev |
| R6 | `bash scripts/verify-3229.sh r6` | `docs/evidence/3229/R6-naked-scan.txt` | exit 0；首行 provenance；文案位裸用计数 + 快照 allowlist 计数 + 植入负例命中 `R6_NAKED_DISPLAY_USES=0`、`R6_SNAPSHOT_ALLOWLIST=2`、`R6_PLANT_NEGATIVE=1`；末行 `RESULT: PASS` | `R6_NAKED_DISPLAY_USES=0`、`R6_SNAPSHOT_ALLOWLIST=2`、`R6_PLANT_NEGATIVE=1` | 漏改标题或 PC alt → `R6_NAKED_DISPLAY_USES` 非 `0`；正则失效（植入不命中）→ `R6_PLANT_NEGATIVE` 变 `0`；新增第三处快照裸用 → `R6_SNAPSHOT_ALLOWLIST` 非 `2` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 标题/SN 现状 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:245`、`:253` | `:245` 裸用 `instrument.name`；`:253` 已 `instrument.sn` 加 `-` 兜底 |
| 页面数据源 | `backend/main.go:365` → `backend/handlers/api.go:43`、`:140-167` | 响应 map 含 `"sn": instrument.SN`（:146），**无 `name` 键**；另有 `activity-log`（`backend/main.go:434`） |
| 模型 | `backend/models/models.go:87-123` | 无 `Name` 字段；`SN string json:"sn"`（:99） |
| 死列来源 | `backend/database/migrations/064_add_instrument_name.up.sql:1` | 曾加 `name VARCHAR(255)`；模型已不映射 → 接口永不返回 |
| 公开口径 | `backend/handlers/api.go:525` | 列表/详情 map 只有 `sn` |
| 其它页面口径 | `Home.jsx:63`、`Detail.jsx:295`、`Checkout.jsx:483`、`pages-weapp/Home.jsx:99`、`pages-weapp/Detail.jsx:273`、`pages-weapp/Checkout.jsx:497`、`Cart.jsx:580` | 均为 name/sn 双兜底（合规） |
| 加购快照 | `pages/Detail.jsx:93`、`pages-weapp/Detail.jsx:97` | `name: instrument?.name`（非展示位；消费者已兜底） |
| PC alt | `frontend-pc/src/pages/InstrumentDetailUser.jsx:175`（h1 口径 `:191`） | 裸用 `instrument.name` |
| 双端壳与路由 | `App-H5.jsx:301-302`、`pages-weapp/staff-instrument-detail/index.tsx`、`app.config.ts:40` | 同一共享 jsx；**无新增路由/页面** |
| 测试档位 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`staff-order-gate-2964.test.jsx` | include `scripts/page-smoke/**/*.test.jsx`；setup 自动 `installFetchMock`；身份用 `makeToken()` |
| 既有测试面 | `frontend-mobile/scripts/page-smoke/` | 无 `StaffInstrumentDetail` 用例 → 无既有断言需翻转 |
| ESLint / Node | `frontend-mobile/eslint.config.mjs`；`AGENTS.md` Node 章节 | `no-undef: error`；构建须 Node 22 |
| 验收工具边界 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh` | 本单零修改；runner 只 source 仓库内 lib |

**差异核对与损坏输入拒绝**

- Issue 正文「当前命中仅本页与 `InstrumentDetailUser.jsx` 的图片 alt」与实际 `grep` 一致，**另加**两处加购快照（事实 9）：它们在正文命中清单里未出现，因为不是展示位。计划用 D4 精确 allowlist 处理，禁止把「快照赋值」与「文案位裸用」混为一谈。
- 若实现时发现 `GET /api/instruments/:id` 已开始返回 `name`（本轮核对为不返回），以 `sn` 为准的 D1 仍然成立（公开接口与列表仍只有 sn），不需回 Architect。
- 夹具必须**不含 `name` 键**（而非 `name: null`）：与真实响应同形，避免 `name ?? sn` 这类写法意外通过。
- R1 必须同时 Stub `/instruments/:id` **与** `/instruments/:id/activity-log`；缺后者会落到 setup 的通用桩 `{list:[]}`，断言仍可能通过但夹具失真（判据失去意义）。

**工具预检（light 边界）**

- 本轮只读：`gh issue view` / `git grep` / `grep` / `sed` / `ls` / `awk` / `bash scripts/api-endpoint-check.sh --check`（本计划端点自检 `OK=2 UNKNOWN=0`）。
- `/work` 的重命令（`vitest` / `build:h5` / `smoke` / `build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算，R1 只证明「标题文本 = sn」与兜底语义，不证明字号/位置；weapp 真机视觉不在本单（Out of Scope）。R4 只证明构建通过 + 产物无原生 HTML 交互标签 + 页面产物存在，不证明运行期文本。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 标题字段 = `sn`（不写 name 与 sn 的双分支兜底），兜底 `'-'` | Architect | 接口与模型都无 name（Input Truth 事实 3-7）；Issue「标题改为使用 sn」 | 若 Owner 要求 name/sn 双兜底：属等价但保留死分支，需 Architect 改 R1 断言（当前实现已锁定为 sn） |
| **D2** 增加 `data-testid="staff-instrument-title"` | Architect | 需要断言标题元素本身；既有范式 `data-testid="detail-title"` 已进 weapp 产物 | 已锁定：R1 以该 testid 取元素 |
| **D3** PC `InstrumentDetailUser.jsx:175` alt 一并改为 sn | Architect | Issue「同类扫描：裸用一律改 sn 或加 name/sn 双兜底」；该页 h1 已用 sn | 已锁定：R6 计数覆盖该文件 |
| **D4** 加购快照 `name: instrument?.name` 两行**不改**，列入扫描 allowlist（精确 2 行） | Architect | 非展示位；消费者已用 `item.sn` 或 `item.name` 兜底；语义收敛另立单 | 若审计认为必须改 → 需 Architect 改 R6 断言与 Files，Developer 不得自行改 |
| **D5** R6 是**源码结构断言**（静态），只承担「文案位裸用归零 + allowlist + 植入负例」，不替代 R1 运行期渲染 | Architect | `verification-matrix.md` §9.1 允许 static 行；运行期由 R1 承担 | 若要求把 R6 改成渲染证据 → 回 Architect（会改变 Files/合同） |
| **D6** 标题与下方 SN 行显示同一值（视觉重复） | Architect | Issue 明确要求标题用 sn；SN 行是既有字段行，不在本单删除 | 已锁定：不删 SN 行 |
| **D7** 证据 6 行，全部由 `scripts/verify-3229.sh` 生成（`verify-lib` 对账） | Architect | `#3046`；token 唯一源 = 本计划合同 | 缺行 → plan-lint / P12 判红 |
| **D8** `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `scope:mobile` | Architect | 三个标签只标注状态/领域，不派生检查模块 | 已登记 |
| **D9** 不改 `docs/spec/ui/ui.md` | Architect | `## Core Documents` 逐项核对：ui.md 对 staff 详情页只在 `:191`/`:223` 登记路由与「必须」权限，**没有标题字段规范**；`:1219` 的 name 与 sn 双兜底契约作用对象是**顾客**详情页标题（`data-testid="detail-title"`，`Detail.jsx:295`），staff 页不是它的消费方；`:451` 的 `{{instrument.name}}` 属客户详情页遗留草图（同段仍写已删除的 `instrument.brand`）。故本单无 spec 冲突 | 若审计认定必须为 staff 页也在 ui.md 登记标题口径 → 回 Architect 扩 Files |
| **D10** H5 `/staff/instrument/:id` 路径参数未被组件读取（组件只读 `?id=`） | Architect | 既有缺陷，与本单标题无关；入口 `StaffInstruments.jsx:154` 用 query 形态 | 记录为发现项（Out of Scope），不在本单修 |

## Out of Scope

- **后端零改动**：不改 `backend/**`、不改 `instruments.name` 列与迁移、不改 `GET /api/instruments/:id` 响应字段（删除/接线 `name` 另议，Issue 已明确）。
- **创建/编辑表单「乐器名称」接线**：`StaffInstrumentForm.jsx:294` 收集的 `name` 后端无字段接收（`CreateInstrumentRequest`/`UpdateInstrumentRequest` 均无 Name），属另一单。
- **加购快照 `name` 字段语义收敛**（D4）：`Detail.jsx:93`、`pages-weapp/Detail.jsx:97` 保持不变，另立单。
- **其它页面展示口径统一**：name/sn 双兜底已合规，不改；PC 管理端搜索文案对齐另议。
- **H5 `/staff/instrument/:id` 路径参数未读取**（D10）与 `/staff/instrument/new` 路由重叠问题，另立单。
- **`docs/spec/ui/ui.md` 不同步**（D9）：staff 详情页无标题字段规范；客户详情页遗留草图同步另立单。
- **weapp 真机像素/视觉比对**：R4 只证明构建通过 + 产物无原生 HTML 交互标签 + 页面产物存在。
- **不改验收工具/规则**：`scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff。
- **不新增页面/路由/依赖**：`app.config.ts`、`App-H5.jsx`、`platform/navigation.js`、`package.json` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`
- `frontend-pc/src/pages/InstrumentDetailUser.jsx`
- `frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx`
- `scripts/verify-3229.sh`
- `docs/evidence/3229/plan.md`
- `docs/evidence/3229/evidence.json`
- `docs/evidence/3229/pre-ready-3229.json`
- `docs/evidence/3229/R1-title-render.txt`
- `docs/evidence/3229/R2-h5-build.txt`
- `docs/evidence/3229/R3-h5-smoke.txt`
- `docs/evidence/3229/R4-weapp-probe.txt`
- `docs/evidence/3229/R5-eslint.txt`
- `docs/evidence/3229/R6-naked-scan.txt`

### Workload

- Size: S
- Basis: 2 个产品源文件（各 1 处绑定/属性）+ 1 个新增 jsdom 用例 + 1 个证据 runner；6 条证据行（渲染、H5 构建、全量 smoke、weapp 构建+探针、ESLint、同类扫描）；无 migration / 无 API / 无 DB / 无跨仓依赖
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

