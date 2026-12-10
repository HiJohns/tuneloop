## Accepted Plan (Rev 1)

Issue: #3261 — [Sub-task of #3256] PC 网点表单/详情经营模式收敛：合作店移除、加盟店暂关、类型中文标签
Checks-Index: v1
Tags: code:js, ui, doc

[Core Update Required]

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:js,ui,doc" --files "frontend-pc/src/pages/SiteManagement.jsx,frontend-pc/src/pages/SiteBulkImport.jsx,frontend-pc/src/pages/admin/transit/TransitCenter.jsx,frontend-pc/src/utils/siteType.js,frontend-pc/tests/siteType-3261.test.mjs,frontend-pc/tests/siteTypeWiring-3261.test.mjs,docs/spec/ui/ui.md,scripts/verify-3261.sh" --list`
>   → baseline 三项 `light-heavy` / `verification-matrix` / `plan-completeness` + `diag-feasibility` / `fn-contract-check`。
> - 无 `WARN:CHECK_UNKNOWN_TAG`（`code:js` / `ui` / `doc` 均在 `prompts/checks/index.tsv` 内；Issue 侧无 `scope:pc` / `sub-task` 标签，未引入未知标签）。
> - `WARN:CHECK_CAP dropped=...`（21 项，含 `frontend-ui-interaction-check` / `i18n-scan` / `core-doc-check` / `core-update-audit` / `api-path-check`）：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不新增路由/角色门控，仅收敛既有表单与详情展示；控件可达性由 R2 接线守卫 + `npm run build` 承担，见 D7）、
>   `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：PC 用户可见文案为中文，与既有页面同源同风格；`docs/ops/i18n-inventory.*` 是生成物且已长期滞后，本单不手改，见 Out of Scope）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 `## Input Truth` 文档行 + `## Core Update`）、
>   `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：`docs/spec/ui/ui.md` 由 R5 文档 token 行验证落地）、
>   `SKIP:CHECK_NOT_SELECTED api-path-check`（内联：零新增端点，仅沿用既有 `sitesApi.create/update`，见 `## Input Truth` 端点行；`partner` 传值已被 `docs/spec/api/api.md:1710` 判 `40002`）。
> - 本轮未执行 `npm run build` / `node --test` / `npx eslint` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读，origin/main 812a39b1e）

| # | 事实 | 位置 |
|---|------|------|
| 1 | 创建/编辑表单类型下拉是三**中文**字面量值（含「合作店」），且与后端枚举 `direct`/`franchise`/`transit` 不同源 | `frontend-pc/src/pages/SiteManagement.jsx:529-537`（`name="type"` + 三个 `<Option>`，value 分别是「直营店」「加盟店」「合作店」） |
| 2 | 详情页**直接渲染枚举原值**：Tag 与 Descriptions 都输出 `selectedSite.type`（英文 `direct`/`franchise` 会原样显示） | `frontend-pc/src/pages/SiteManagement.jsx:425`、`:449` |
| 3 | 编辑态把整条 site 记录塞进表单（`form.setFieldsValue(selectedSite)`），枚举值进入中文选项 Select → 选中项无法匹配，界面表现为空/原值 | `frontend-pc/src/pages/SiteManagement.jsx:219` |
| 4 | 提交 payload **无条件**带 `type: values.type \|\| ''`（编辑也会写回，空串会覆盖后端原值） | `frontend-pc/src/pages/SiteManagement.jsx:247-259`（`:256`） |
| 5 | 批量导入页提示仍是「直营店 / 加盟店 / 合作店」 | `frontend-pc/src/pages/SiteBulkImport.jsx:108` |
| 6 | 另一处展示 `site.type` 的页面已内联 `transit → 中转网点`，其余原值直出 | `frontend-pc/src/pages/admin/transit/TransitCenter.jsx:192` |
| 7 | `frontend-pc` **没有** `test` script，但**已有** `node --test` 测试档（40 个 `tests/*.test.mjs` + 5 个 `src/utils/*.test.js`，含纯函数真值表与「接线守卫」两类） | `frontend-pc/package.json:6-11`；`frontend-pc/tests/siteFormConflictWiring.test.mjs`、`frontend-pc/tests/instrumentQuote-3204.test.mjs` |
| 8 | 后端 `UpdateSite` 目前**无条件**写 `"type": req.Type`（缺省即空串）；`CreateSite` 亦原样落 `req.Type` → 「编辑 payload 省略 type」必须以后端 #3260 的保留语义为前提 | `backend/handlers/site.go:814-815`（update map）、`:573`（create） |
| 9 | 后端枚举口径已在 API 文档固化：`direct`（默认）/`franchise`，`partner`（合作店）**暂不支持，传值 → 40002** | `docs/spec/api/api.md:1710` |
| 10 | 设计文档目标态：合作店「不提供」，加盟店需 OWNER + 独立组织（依赖 `org_link`） | `docs/spec/ui/ui.md:2714-2721`；`docs/cases/cases.md:1132` |
| 11 | 批量导入 CSV 的 `type` 被原样写入 `sites.type`（不映射枚举），模板示例仍是中文「直营店/加盟店」 → 存量库可能出现中文值 | `backend/services/bulk_import_orgs.go:43`、`:192`；`backend/handlers/bulk_import.go:113-117` |
| 12 | 依赖 #3260 当前 `status:todo`（未完成）；本单声明的 `dependencies: #3260` 可被 `work_deps.sh --list-deps` 正确解析为 `3260` | `bash ~/.config/opencode/scripts/work_deps.sh --list-deps`（正文）→ `3260`；`gh issue view 3260 --json labels` |

## 变更设计（实现前锁定）

### D1 类型标签与选项收敛到单一纯函数模块

新增 `frontend-pc/src/utils/siteType.js`（唯一判定源，页面只调用、禁止内联字面量）：

```js
export const SITE_TYPE_LABELS = { direct: '直营店', franchise: '加盟店', transit: '中转网点' }
export const FRANCHISE_CLOSED_LABEL = '加盟店（暂未开放）'

export function siteTypeLabel(value)          // ''/null/undefined → '-'；已知 → 中文；其他 → 原值
export function buildTypeOptions({ mode = 'create', currentValue = '' } = {})
export function resolveCreateSiteType(value)  // 仅 'direct' 原样，其余（含 ''/'franchise'/'partner'/遗留中文）→ 'direct'
export function buildSitePayload({ values, mode, editingSite })
```

- `buildTypeOptions`：固定两项 `direct`（可选）+ `franchise`（**`disabled: true`**，文案「加盟店（暂未开放）」）；`mode === 'edit'` 且 `currentValue === 'franchise'` 时该选项文案回落为纯「加盟店」（存量加盟店不是「未开放」）。
- 当前值不在已知集合（`transit` 或批量导入遗留的中文/未知值）→ 追加一条 `{ value: currentValue, label: siteTypeLabel(currentValue), disabled: true }`，避免 antd Select 在无匹配选项时**直出英文原值**。
- **任何模式都不产生「合作店」/`partner` 选项。**
- `buildSitePayload`：`mode === 'edit'` → **不写 `type` 键**（后端 #3260 保留原值）；`mode === 'create'` → `type = resolveCreateSiteType(values.type)`，恒为 `'direct'`（不选/清空也落 `direct`，不再发空串）。其余字段（`name`/`address`/`phone`/`postal_code`/`parent_id`/`transit_site_id`/`merchant_id`）保持现状。

### D2 创建/编辑表单（`SiteManagement.jsx`）

- `<Form>` 增 `initialValues={{ type: 'direct' }}`：`resetFields()`（三条创建入口：`/organization/sites/new`、`/new?parent`、`handleCreateTopLevel`/`handleCreateSubSite`）天然得到「直营店」默认值，不新增 4 处重复赋值。
- 类型 `Form.Item` 改为 `options={buildTypeOptions({ mode: formMode, currentValue: editingSite?.type })}`；`disabled={formMode === 'edit'}`；`allowClear={formMode === 'create'}`；`extra` 说明「加盟店暂未开放：待 IAM 组织独立性模型（HiJohns/beaconiam#509）就绪后开放」。
- 编辑态 `form.setFieldsValue(selectedSite)` **保留**（Disabled 的 Select 通过 D1 的 `currentValue` 选项显示中文标签；不再需要改写入参）。

### D3 详情展示（`SiteManagement.jsx`）

- 标题旁 Tag：`{selectedSite.type && <Tag color="blue">{siteTypeLabel(selectedSite.type)}</Tag>}`（空值仍不出 Tag）。
- Descriptions「网点类型」：`{siteTypeLabel(selectedSite.type)}`（空 → `-`，未知 → 原值）。

### D4 批量导入提示（`SiteBulkImport.jsx`）

`description` 改为 `parent_name 为 - 表示顶级网点。type 可选：直营店（direct）；加盟店暂不支持`（不得再出现「合作店」）。CSV 模板本身由后端提供，本单不改（见 Out of Scope）。

### D5 中转中心列表复用同一标签函数（`TransitCenter.jsx`）

`render: v => <Tag color="purple">{siteTypeLabel(v)}</Tag>`（原内联三元等价，收敛到单点，避免后续漂移）。

### D6 测试档位（`node --test`，无 DOM）

沿用 `frontend-pc/tests/*.test.mjs` 既有两档：

- `frontend-pc/tests/siteType-3261.test.mjs`：纯函数真值表（标签 6 类输入 / 选项集合与 disabled / 编辑当前值 / 创建归一化 / payload 键集合），并注入两条**朴素实现对照**负例（naive 编辑 payload 带 `type`、naive 创建 `type: values.type || ''`）证明断言可判别。
- `frontend-pc/tests/siteTypeWiring-3261.test.mjs`：页面接线守卫（源码结构断言 + 源码变异负例），锁死 D2/D3/D4/D5 的接线，并断言页面内不再出现 `{selectedSite.type}` 直出与 `type: values.type` 内联 payload。

## 语义翻转清单（被翻转的既有断言）

| # | 文件:行 | 旧断言（旧语义） | 新断言（新语义） | 理由 |
|---|---|---|---|---|
| F1 | `frontend-pc/src/pages/SiteManagement.jsx:534-536` | 选项 `value` 为中文字面量「直营店/加盟店/合作店」 | 选项 `value` 为枚举 `direct`/`franchise`；`franchise` `disabled`；**无**「合作店」 | 后端枚举 #3260 + `api.md:1710` |
| F2 | `frontend-pc/src/pages/SiteManagement.jsx:425`、`:449` | 直接渲染 `selectedSite.type`（英文原值） | 渲染 `siteTypeLabel(selectedSite.type)` | Issue 目标规则 2 |
| F3 | `frontend-pc/src/pages/SiteManagement.jsx:256` | payload 恒含 `type: values.type \|\| ''` | 编辑不含 `type` 键；创建恒为 `'direct'` | Issue 目标规则 3/4；后端保留语义由 #3260 提供（事实 8） |
| F4 | `frontend-pc/src/pages/SiteBulkImport.jsx:108` | 「type 可选：直营店 / 加盟店 / 合作店」 | 「type 可选：直营店（direct）；加盟店暂不支持」 | Issue 目标规则 5 |
| F5 | `frontend-pc/src/pages/admin/transit/TransitCenter.jsx:192` | 内联 `v === 'transit' ? '中转网点' : (v \|\| '-')` | `siteTypeLabel(v)`（同一单点，语义扩展为全枚举） | Issue 目标规则 2「任何展示 `site.type` 的位置」 |

**保持不变（显式声明，防止「顺手改」）**：

- 网点树、搜索、成员管理、删除、`merchant_id` 平台代建逻辑不变；`sitesApi.create/update` 端点与请求外层结构不变（只改 `type` 字段的有无/取值）。
- 移动端/小程序网点展示零改动（无该入口）。
- 后端 `sites.type` 校验、迁移、加盟店建店流程 → #3260 / #3256。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 类型标签/选项/创建归一化/payload 键集合（纯函数真值表 + 朴素实现负例） | `frontend-pc/src/utils/siteType.js`、`frontend-pc/tests/siteType-3261.test.mjs` | `node --test frontend-pc/tests/siteType-3261.test.mjs` | 修后工作树；输入覆盖 `direct`/`franchise`/`transit`/空/未知中文/`partner` | PC（Node 运行时） | 标签 6 类正确；创建选项只有 `direct` 可选 + `franchise` disabled；无「合作店」；编辑存量 `franchise` 文案为「加盟店」；创建 `type` 恒 `direct`；编辑 payload 无 `type` 键；两条朴素实现对照均被判红。Issue 验收「后端返回 20000」属此后端契约，归属见 D9 | `bash scripts/verify-3261.sh r1` → `docs/evidence/3261/R1-site-type-util.txt` |
| R2 页面接线：详情标签、表单选项来源、编辑只读、payload 走单点、三处页面不再直出原值 | `frontend-pc/src/pages/SiteManagement.jsx`、`frontend-pc/src/pages/admin/transit/TransitCenter.jsx`、`frontend-pc/tests/siteTypeWiring-3261.test.mjs` | `node --test frontend-pc/tests/siteTypeWiring-3261.test.mjs` | 修后工作树 + 两条源码变异负例（回填 `{selectedSite.type}` / 回填 `type: values.type`） | PC（static，见 D7） | Tag/Descriptions/中转中心均调用 `siteTypeLabel`；选项由 `buildTypeOptions` 产生；编辑 `disabled`；`initialValues={{ type: 'direct' }}` 在；payload 由 `buildSitePayload` 产生；`{selectedSite.type}` 与 `type: values.type` 命中 0；两条变异负例判红 | `bash scripts/verify-3261.sh r2` → `docs/evidence/3261/R2-page-wiring.txt` |
| R3 批量导入提示文案：含 `direct` 与「加盟店暂不支持」，全 PC 源码目录无「合作店」 | `frontend-pc/src/pages/SiteBulkImport.jsx` | `grep`/源码断言（runner 内：提示串 token + 全 src 计数 + 合成前像负例） | 修后工作树；负例输入为合成前像串（旧文案） | PC（static） | 提示含「直营店（direct）」与「加盟店暂不支持」；`frontend-pc/src` 内「合作店」计数 0；合成前像必须判红 | `bash scripts/verify-3261.sh r3` → `docs/evidence/3261/R3-bulk-import-hint.txt` |
| R4 ESLint `no-undef` 零错误 + PC 生产构建可编译 | `frontend-pc/src/utils/siteType.js`、`frontend-pc/src/pages/SiteManagement.jsx`、`frontend-pc/src/pages/SiteBulkImport.jsx`、`frontend-pc/src/pages/admin/transit/TransitCenter.jsx` | `npx eslint`（上列 4 个改动文件）+ `npm run build`，均 `cd frontend-pc &&` 执行（见 runner `r4`） | 修后工作树（未提交改动仅证据产物） | PC | ESLint exit 0 且输出 `no-undef` 命中 0；`npm run build` exit 0 | `bash scripts/verify-3261.sh r4` → `docs/evidence/3261/R4-pc-lint-build.txt` |
| R5 文档口径：`ui.md` 增补「当前阶段 / 解锁条件」，且无「可选合作店」残留 | `docs/spec/ui/ui.md` | `grep` 文档 token 计数（runner 内：区间定位 + 残留计数 + 合成前像负例） | 修后工作树；负例输入为修改前表段（无「当前阶段」行） | 文档 | 段落含「当前阶段」+ `beaconiam#509` + 「暂未开放」；「合作店 ... 可选/提供」残留 0；合成前像必须判红 | `bash scripts/verify-3261.sh r5` → `docs/evidence/3261/R5-ui-doc.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `siteType-3261.test.mjs` 真值表：`siteTypeLabel` 6 类输入；`buildTypeOptions({mode:'create'})` / `({mode:'edit', currentValue:'franchise'})` / `({mode:'edit', currentValue:'transit'})`；`resolveCreateSiteType` 5 类输入；`buildSitePayload` 创建/编辑两支；朴素实现对照 2 条 | `node --test frontend-pc/tests/siteType-3261.test.mjs` | `docs/evidence/3261/R1-site-type-util.txt`（text，含 token 行） |
| R2 | 修后 `SiteManagement.jsx` / `TransitCenter.jsx` 源码 + 两条变异注入（回填裸渲染、回填内联 payload） | `node --test frontend-pc/tests/siteTypeWiring-3261.test.mjs` | `docs/evidence/3261/R2-page-wiring.txt` |
| R3 | 修后 `SiteBulkImport.jsx` + 全 `frontend-pc/src` 扫描 + 合成前像串 `type 可选：直营店 / 加盟店 / 合作店` | runner 内 `grep -c` 计数 | `docs/evidence/3261/R3-bulk-import-hint.txt` |
| R4 | 修后工作树（4 个产品文件） | `npx eslint` + `npm run build` | `docs/evidence/3261/R4-pc-lint-build.txt` |
| R5 | 修后 `docs/spec/ui/ui.md` §3.10.2.1 段 + 合成前像（修改前后端表段原文） | runner 内区间 + token 计数 | `docs/evidence/3261/R5-ui-doc.txt` |

### Assertions

- **R1**：`R1_NODE_TEST_EXIT=0`；`R1_LABEL_MAP=1`（`direct/franchise/transit` 三个标签逐字正确）；`R1_LABEL_EMPTY=1`（`''`/`null`/`undefined` → `-`）；`R1_LABEL_UNKNOWN_RAW=1`（`partner` 与遗留中文「直营店」原值返回）；`R1_OPTION_CREATE_SET=1`（创建模式 value 集合恰为 `['direct','franchise']`）；`R1_OPTION_FRANCHISE_DISABLED=1`；`R1_OPTION_NO_COOP=1`（无 `partner`/「合作店」）；`R1_OPTION_EDIT_CURRENT=1`（编辑 `franchise` 标签为「加盟店」、编辑 `transit` 追加只读项）；`R1_CREATE_TYPE_DEFAULT=1`（`''`/`undefined`/`franchise`/`partner` 全部归一化 `direct`）；`R1_EDIT_PAYLOAD_NO_TYPE=1`（`'type' in payload === false`）；`R1_NEG_NAIVE_EDIT_PAYLOAD=1`、`R1_NEG_NAIVE_CREATE_TYPE=1`（朴素实现在同一输入上给出不同结果 → 断言非恒真）。
- **R2**：`R2_NODE_TEST_EXIT=0`；`R2_DETAIL_USES_LABEL=1`（Tag 与 Descriptions 两处都走 `siteTypeLabel`）；`R2_FORM_OPTIONS_FROM_UTIL=1`（`options={buildTypeOptions(...)}`，且 `Form.Item name="type"` 内无 `<Option` 中文字面量）；`R2_EDIT_TYPE_DISABLED=1`（`disabled={formMode === 'edit'}`）；`R2_CREATE_DEFAULT_TYPE=1`（`initialValues={{ type: 'direct' }}`）；`R2_PAYLOAD_VIA_UTIL=1`（`handleSubmit` 用 `buildSitePayload`）；`R2_RAW_TYPE_RENDER_HITS=0`；`R2_INLINE_TYPE_PAYLOAD_HITS=0`；`R2_TRANSIT_CENTER_USES_LABEL=1`；`R2_NEG_RAW_RENDER_RED=1`、`R2_NEG_INLINE_PAYLOAD_RED=1`。
- **R3**：`R3_HINT_DIRECT=1`（提示含「直营店（direct）」）；`R3_HINT_FRANCHISE_CLOSED=1`（含「加盟店暂不支持」）；`R3_COOP_HITS_SRC=0`（`frontend-pc/src` 内「合作店」计数）；`R3_NEG_PREFIX_COOP_RED=1`（合成前像被同一判定判红）。
- **R4**：`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_EXIT=0`、`R4_PC_BUILD_EXIT=0`。
- **R5**：`R5_DOC_STAGE_LINE=1`（§3.10.2.1 出现「当前阶段」）；`R5_DOC_UNLOCK_REF=1`（含 `beaconiam#509`）；`R5_DOC_FRANCHISE_CLOSED=1`（含「暂未开放」）；`R5_STALE_SELECTABLE_COOP=0`（同时含「合作店」与「可选/提供」的行数）；`R5_NEG_PREFIX_STAGE_RED=1`（修改前表段判红）。
- **provenance**：5 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | `node --test` 纯函数真值表（Node 运行时，无 DOM）；非 UI 渲染行 |
| R2 | static | PC 无组件测试运行器（`package.json` 无 vitest/jsdom/@testing-library）：`node --test` 源码结构断言 + 源码变异负例；UI static exemption 见 Decision Lock D7 |
| R3 | static | 文案 token + 源码计数 + 合成前像负例 |
| R4 | static | ESLint + 生产构建 |
| R5 | static | 文档 token 计数 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3261/R1-site-type-util.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3261/R2-page-wiring.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3261/R3-bulk-import-hint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3261/R4-pc-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3261/R5-ui-doc.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3261.sh r1` | `docs/evidence/3261/R1-site-type-util.txt` | exit 0；首行 provenance；`node --test frontend-pc/tests/siteType-3261.test.mjs` 退出码与 token 行；末行 `RESULT: PASS` | `R1_NODE_TEST_EXIT=0`、`R1_LABEL_MAP=1`、`R1_LABEL_EMPTY=1`、`R1_LABEL_UNKNOWN_RAW=1`、`R1_OPTION_CREATE_SET=1`、`R1_OPTION_FRANCHISE_DISABLED=1`、`R1_OPTION_NO_COOP=1`、`R1_OPTION_EDIT_CURRENT=1`、`R1_CREATE_TYPE_DEFAULT=1`、`R1_EDIT_PAYLOAD_NO_TYPE=1`、`R1_NEG_NAIVE_EDIT_PAYLOAD=1`、`R1_NEG_NAIVE_CREATE_TYPE=1` | 若 `buildSitePayload` 在编辑态仍写 `type` → `R1_EDIT_PAYLOAD_NO_TYPE` 变 0 且 `R1_NEG_NAIVE_EDIT_PAYLOAD` 变 0；若创建态沿用 `values.type` 原值 → `R1_CREATE_TYPE_DEFAULT` 变 0 | dev |
| R2 | `bash scripts/verify-3261.sh r2` | `docs/evidence/3261/R2-page-wiring.txt` | exit 0；首行 provenance；`node --test frontend-pc/tests/siteTypeWiring-3261.test.mjs` 退出码与 token 行；末行 `RESULT: PASS` | `R2_NODE_TEST_EXIT=0`、`R2_DETAIL_USES_LABEL=1`、`R2_FORM_OPTIONS_FROM_UTIL=1`、`R2_EDIT_TYPE_DISABLED=1`、`R2_CREATE_DEFAULT_TYPE=1`、`R2_PAYLOAD_VIA_UTIL=1`、`R2_RAW_TYPE_RENDER_HITS=0`、`R2_INLINE_TYPE_PAYLOAD_HITS=0`、`R2_TRANSIT_CENTER_USES_LABEL=1`、`R2_NEG_RAW_RENDER_RED=1`、`R2_NEG_INLINE_PAYLOAD_RED=1` | 回填 `{selectedSite.type}` → `R2_RAW_TYPE_RENDER_HITS` 变 1 且 `R2_NEG_RAW_RENDER_RED` 变 0；回填 `type: values.type` → `R2_INLINE_TYPE_PAYLOAD_HITS` 变 1 | dev |
| R3 | `bash scripts/verify-3261.sh r3` | `docs/evidence/3261/R3-bulk-import-hint.txt` | exit 0；首行 provenance；提示串 token、`frontend-pc/src` 计数与合成前像负例；末行 `RESULT: PASS` | `R3_HINT_DIRECT=1`、`R3_HINT_FRANCHISE_CLOSED=1`、`R3_COOP_HITS_SRC=0`、`R3_NEG_PREFIX_COOP_RED=1` | 提示仍写「合作店」→ `R3_COOP_HITS_SRC` 非 0 且 `R3_NEG_PREFIX_COOP_RED` 变 0 | dev |
| R4 | `bash scripts/verify-3261.sh r4` | `docs/evidence/3261/R4-pc-lint-build.txt` | exit 0；首行 provenance；ESLint 退出码与 `no-undef` 计数、`npm run build` 退出码；末行 `RESULT: PASS` | `R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_EXIT=0`、`R4_PC_BUILD_EXIT=0` | 引入未定义符号 → `R4_ESLINT_NO_UNDEF` 非 0；语法错误 → `R4_PC_BUILD_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3261.sh r5` | `docs/evidence/3261/R5-ui-doc.txt` | exit 0；首行 provenance；文档 token 计数、残留计数与合成前像负例；末行 `RESULT: PASS` | `R5_DOC_STAGE_LINE=1`、`R5_DOC_UNLOCK_REF=1`、`R5_DOC_FRANCHISE_CLOSED=1`、`R5_STALE_SELECTABLE_COOP=0`、`R5_NEG_PREFIX_STAGE_RED=1` | 文档未更新 → `R5_DOC_STAGE_LINE` 变 0；把「合作店」写成可选 → `R5_STALE_SELECTABLE_COOP` 非 0 | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 父契约经营模式目标态（合作店不提供、加盟店待 IAM 独立组织） | `docs/spec/ui/ui.md:2714-2721`、`docs/cases/cases.md:1132`、`docs/cases/organization.md:61,73` | 事实 10；D2/D3 与之对齐 |
| 后端枚举与校验（`direct`/`franchise`/`transit`，`partner` → 40002） | `docs/spec/api/api.md:1710`、`backend/handlers/site.go:236-260,573,654-700,814-815` | 事实 8/9 |
| Issue 现状证据表（5 处文件:行） | Issue 正文「现状证据」 | 逐条复核：1–5 与事实 1–5 完全一致（行号 `SiteManagement.jsx:219/247-259/425/449/534-536`、`SiteBulkImport.jsx:108`） |
| PC 测试档位 | `frontend-pc/package.json:6-11`、`frontend-pc/tests/`（40 个 `.test.mjs`） | 事实 7：**Issue 正文「frontend-pc 无测试运行器」表述不准确** → 本单改为 `node --test` 真值表 + 接线守卫（比 `evidence_type: static` + 构建更强），仍保留 D7 的 UI static exemption |
| 端点注册表 | `frontend-pc/src/services/api.js:475-483`（`POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`） | **零新增端点**，本单只改请求体 `type` 字段的有无/取值；`bash scripts/api-endpoint-check.sh --check docs/evidence/3261/plan.md` → `UNKNOWN=0` |
| 验收工具 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/heavy-run.sh` | 本单零修改；runner 只 source 仓库内 lib（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`） |
| 依赖单 | `#3260`（`status:todo`） | 事实 12；未 `done` 前 `/work` 必须 HOLD |

**三层合约核对**

- **Contract C（入口）**：`POST /api/merchant/sites` / `PUT /api/merchant/sites/:id` 请求体字段名不变；只改 `type` 的存在性与取值（创建恒 `direct`、编辑省略）。`parent_id`/`merchant_id`/`transit_site_id` 语义不变。
- **Contract B（出口）**：页面消费的 `type` 字段仍是 `GET /api/sites/tree` 的 `type`（`backend/handlers/site.go:1151`）；本单只改「如何显示」，不改后端响应。
- **Contract A（持久化）**：零迁移、零模型/列变更；`sites.type` 的写入由后端 #3260 交接（本单不改后端）。

**差异核对与损坏输入拒绝**

- **枚举 vs 中文**：库内可能存在批量导入遗留的中文值（事实 11）→ `siteTypeLabel` 兜底返回原值，不得抛错、不得渲染成空。
- **编辑省略 `type` 的语义依赖 #3260**：若 #3260 未提供「缺省保留原值」，编辑保存会把 `type` 置空（事实 8）→ 本单以 `## Dependencies` + D5 锁定，`/work` 在 `R0` 只读核对前不得提交编辑分支改动。
- **`transit` 网点**：平台端由中转中心创建，若在本页出现，编辑态必须能显示「中转网点」且不可改（D1 追加只读项），不得回退成英文原值。

**工具预检（light 边界）**

- 本轮只读：`gh issue view` / `git log` / `grep` / `sed` / `read` / `bash scripts/select-checks.sh` / `bash ~/.config/opencode/scripts/work_deps.sh --list-deps`。
- `/work` 的重命令（`node --test`、`npx eslint`、`npm run build`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）；`frontend-pc` 用默认 Node（本机 v24 已验证可跑既有 `tests/*.test.mjs`）。
- 盲区：`frontend-pc` 无组件测试运行器 → 控件可见性/点击不在本单自动化范围（D7，UI static exemption）；真实浏览器点击与视觉验收归发布后冒烟 / Ops 回评，不进矩阵行。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 标签/选项/归一化/payload 收敛到 `frontend-pc/src/utils/siteType.js` 单点，页面只调用 | Architect | 事实 6/7（既有 `utils/*.js` + `tests/*.test.mjs` 先例）；避免三处页面各自内联映射 | 若要求页面内联 → 失去真值表覆盖，回 Architect |
| **D2** 编辑态**不提交 `type`**（依赖后端 #3260 缺省保留原值）；创建态恒提交 `direct` | Architect | Issue 目标规则 3/4；事实 8/9；`api.md:1710` 枚举口径 | 若 #3260 最终采用「显式传值」语义 → `/work` 按 `root_cause: plan_gap` 升级（`plan_delta:` 写清 payload 规则），禁止局部改后端 |
| **D3** 创建表单默认值走 `<Form initialValues>`（不新增 4 处 `setFieldsValue`） | Architect | 三条创建入口共用 `resetFields()`；减少漂移面 | 若 `resetFields()` 行为不符（antd 版本差异）→ 改为单一 helper `resetCreateForm()`，仍不得散落 4 处 |
| **D4** 存量 `franchise` 在编辑态文案为「加盟店」（不带「暂未开放」）；`transit`/遗留中文值追加**只读**当前值选项 | Architect | Issue 目标规则 1/2（下拉不含英文原值；已存在类型必须可见） | 若要求编辑态也显示「暂未开放」→ 语义误导，回 Architect |
| **D5** 依赖 `#3260` 完成（`status:done`）后才可执行；执行前先只读核对 `UpdateSite` 的 `type` 保留语义 | Architect | Issue 正文 `dependencies: #3260`（`work_deps.sh --list-deps` 已可解析）；事实 8/12 | 依赖未满足 → `/work` HOLD（`dependency_blocked`）；语义不符 → `plan_gap` 升级 |
| **D6** 批量导入页只改提示文案，不改 CSV 模板/后端导入逻辑 | Architect | Issue 目标规则 5 + Out of scope；事实 11 | 若要统一导入枚举 → 另立 Issue（后端 `ImportOrganizationsCSV` 需映射与迁移） |
| **D7** R2/R3/R4/R5 行 `evidence_type: static` + Owner 豁免（UI static exemption；沿用 #3204 D6 / #3238 D12 / #3239 D12 口径） | Architect | `frontend-pc` 无组件测试运行器（事实 7）：以 `node --test` 真值表 + 源码变异负例 + 生产构建替代；本单无权引入 vitest/jsdom | 若要求真实浏览器渲染证据 → 需先引入 PC 组件测试运行器（另立单，见 Out of Scope） |
| **D8** 不新增/不修改后端、不改端点、不改移动端/小程序 | Architect | Issue Out of scope；`api.js:475-483` 端点不变 | 若发现后端必须配合 → 记 `#3260` 缺口，本单不越界 |
| **D9** Issue 验收行「创建直营店 → 后端返回 20000」的**后端侧**归属 `#3260`（`CreateSite` 枚举校验）；本单只锁定前端 payload（创建恒 `type=direct`、编辑无 `type` 键） | Architect | Issue Out of scope「后端 `type` 校验与迁移 → #3260」；前端无后端集成测试档（事实 7），在本单造一次真实建店请求会污染 dev 数据 | 若要求本单自带 20000 证据 → 需引入 PC E2E 档与可弃测试库，另立 Issue |

## Out of Scope

- 后端 `sites.type` 校验、枚举迁移、加盟店建店 400/40002 收口 → **#3260**；加盟店建店全流程（owner 选择器、独立组织、`org_link`）→ **#3256** + 外部依赖 `HiJohns/beaconiam#509`。
- 批量导入 CSV 模板与导入映射（`backend/handlers/bulk_import.go:113-117`、`backend/services/bulk_import_orgs.go:43,192` 原样落中文）→ 不在本单；若需统一枚举，另立 Issue（D6）。
- 移动端 / 小程序网点展示（无该入口）。
- PC 组件测试基建（vitest/jsdom/@testing-library）引入 → 另立 Issue；本单用 `node --test` + 源码断言（D7）。
- `docs/spec/ui/ui.md` 之外的核心文档（`api.md` 已固化枚举口径、`cases.md:1132` 已声明合作店不提供）→ 无需改动。
- `docs/ops/i18n-inventory.md` / `.csv`（由 `node scripts/i18n-inventory-build.mjs` 生成，**禁止手改**，且已自 2026-11-11 起滞后于源码）→ 重建归 i18n 抽取波次。
- 验收工具/规则零改动：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/tests/**`。

## Files（变更文件清单）

- `frontend-pc/src/utils/siteType.js`
- `frontend-pc/src/pages/SiteManagement.jsx`
- `frontend-pc/src/pages/SiteBulkImport.jsx`
- `frontend-pc/src/pages/admin/transit/TransitCenter.jsx`
- `frontend-pc/tests/siteType-3261.test.mjs`
- `frontend-pc/tests/siteTypeWiring-3261.test.mjs`
- `docs/spec/ui/ui.md`
- `scripts/verify-3261.sh`
- `docs/evidence/3261/plan.md`
- `docs/evidence/3261/evidence.json`
- `docs/evidence/3261/pre-ready-3261.json`
- `docs/evidence/3261/R1-site-type-util.txt`
- `docs/evidence/3261/R2-page-wiring.txt`
- `docs/evidence/3261/R3-bulk-import-hint.txt`
- `docs/evidence/3261/R4-pc-lint-build.txt`
- `docs/evidence/3261/R5-ui-doc.txt`

### Workload

- Size: S
- Basis: 1 个新纯函数模块（~60 行）+ 3 个页面小改（表单 1 处、详情 2 处、导入文案 1 行、中转中心 1 行）+ 2 个 `node --test` 测试文件 + 1 份文档增补 + 1 个证据 runner；5 条证据行全部为 PC static/Node 运行时；零后端、零迁移、零新端点、零移动端改动。
- Confidence: high（除 #3260 的 `type` 保留语义外无外部依赖；该点由 D5 的只读核对与 R1 的 payload 键断言双重锁定）

## Dependencies

- #3260

前置语义：后端 `PUT /api/merchant/sites/:id` 必须在 `type` **缺省时保留原值**（当前实现是无条件覆盖，见事实 8）。未 `status:done` 时 `/work` 必须 HOLD（`dependency_blocked`），禁止把「编辑提交 `type` 原值」当作局部补丁塞进本单（那会与 Issue 目标规则 3 冲突）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §3.10.2.1「网点类型（2026-11-26 组织模型）」表（`:2714-2718`） | 表内「加盟店」写「所有人（OWNER）必填 + 管理员可选」；「合作店」写「不提供（暂不做）」；无阶段说明 | ① 表内「加盟店」表单表现改为「**暂未开放**：选项 `disabled`（文案「加盟店（暂未开放）」），待 `HiJohns/beaconiam#509`（IAM 独立组织模型）就绪后开放」；② 表后增补「**当前阶段（父单 #3256 未收口前）**：创建表单只提供「直营店」可选（默认值，提交 `type=direct`）；「加盟店」保留但 `disabled`；「合作店」不提供。编辑存量网点时类型字段只读，提交 payload 不含 `type`（保留后端原值）。解锁条件：`HiJohns/beaconiam#509`」；「合作店」维持「不提供」 | Issue 正文 `## Core Update`；实现与设计表暂时不完全一致，必须在设计文档标注临时口径与解锁条件，禁止静默偏离 |

*Model: deepseek-flash*

