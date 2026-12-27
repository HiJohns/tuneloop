## Accepted Plan (Rev 1)

Issue: #3781 — [Follow-up of #3636] [Enhancement][PC] 商户分账配置：比例数字输入与启用开关语义
Checks-Index: v1
Tags: enhancement, code:go, code:js, doc

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,code:go,code:js,doc" --files "backend/handlers/billing.go,backend/handlers/billing_settlement_ratio_3781_test.go,frontend-pc/src/pages/MerchantManagement.jsx,frontend-pc/src/utils/settlementForm.js,frontend-pc/tests/settlementForm-3781.test.mjs,frontend-pc/tests/settlementWiring-3781.test.mjs,scripts/verify-3781-ui.mjs,scripts/verify-3781.sh,docs/spec/ui/ui.md,docs/spec/api/api.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `enum-validation.md` / `import-removal.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`（性质标签，不是 checks 模块；登记于 Decision Lock D7，不静默忽略）。
> * `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`（未选模块不打开；本单内联最小覆盖：handler 参数校验与错误透传由 R1 真实 Go handler 测试承担；UI 控件/校验/开关恢复由 R2 真实 headless Chromium DOM 取证承担，不以编译/字符串代替；不新增/修改迁移或持久化模型；无外部 API 调用；`docs/spec/ui/ui.md` 与 `docs/spec/api/api.md` 同步见 R4）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `selector` / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `eslint` / `vite build` / 全量 pre-ready，未创建 worktree；运行期/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 与近期完成记录（包含 #3636 分账作用域修复上下文），无与 #3781 冲突的既有结论。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md`（商户分账配置表单控件与开关语义）与 `docs/spec/api/api.md`（分账配置端点比例范围校验拒绝语义）；详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `d0a1aad41`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | PC 分账表单已有 `InputNumber min={0} max={100}`，但无 `rules`、无 `step`/百分比后缀/占位提示/非法值文案；`Form.Item` 仅 `label="分账比例（%）"` + `tooltip` | `frontend-pc/src/pages/MerchantManagement.jsx:562-564` | 数字控件存在，但「0–100 仅接受并展示校验」未显式表达：可输入越界/非数字后直接提交，无中文校验提示 |
| F2 | `saveSettlement` 直接 `settlementForm.validateFields()` 后 PUT；表单当前无自定义校验规则，空值/越界值会透传给后端 | `frontend-pc/src/pages/MerchantManagement.jsx:336-380` | 前端缺少明确校验规则 |
| F3 | `is_enabled` 使用 `Switch`，`label="启用"`，`initialValue={true}`；无任何说明文字 | `frontend-pc/src/pages/MerchantManagement.jsx:565-567` | 「关闭后配置仍保留但不生效」的用户语义不可见 |
| F4 | 后端 `UpsertSettlementConfig` 绑定 `profit_share_ratio float64` 后直接落库；无 0–100 范围/有限数校验 | `backend/handlers/billing.go:296-341` | 直接调用 API 可写入 `<0` / `>100` / `NaN`（JSON 不接受 NaN，但极端浮点与越界可入库），DB `decimal(5,2)` 不约束业务范围 |
| F5 | `is_enabled` 缺省按 `true` 处理（`*bool` 为空），显式 `false` 会写入并保留配置行；读取配置的消费方按 `is_enabled=true` 才生效 | `backend/handlers/billing.go:302-341`；`backend/handlers/user_rental.go:1920-1927` | 产品口径已客观为「关闭保留配置但不生效」；错误不是「未清空」，而是 UI 未说明 |
| F6 | `openSettlement` 在 GET 成功且有 data 时 `setFieldsValue(resp.data)`，无配置时 `resetFields()`（回到 `is_enabled=true`） | `frontend-pc/src/pages/MerchantManagement.jsx:292-304` | 保存后重新读取/刷新可回显 `false` 与比例；需以真实 DOM 验证保存→重新读取开关状态一致 |
| F7 | 既有 PC 测试为 `frontend-pc/tests/*.test.mjs` 的 `node --test` 纯函数/源码接线守卫；真实 DOM 证据可由既有 `scripts/verify-*-ui.mjs` 的 esbuild + headless Chromium 模式承担 | `frontend-pc/package.json`（无 vitest/jsdom）；`scripts/verify-3746-ui.mjs` / `verify-3758-ui.mjs` | 本单新增真实 DOM 脚本，覆盖控件可见可点与校验/状态一致，不以静态字符串代替 UI 证据 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 分账比例输入控件采用明确数字输入框（0–100，步进/校验清晰） | `InputNumber` 保留 `min=0`/`max=100`，增加 `step=1`、`addonAfter="%"`、`placeholder="0–100"`、`data-testid="settlement-ratio-input"`；`Form.Item` 增加必填 + 自定义校验（非数字/非有限数/越界均中文报错，见 D1） |
| 分账比例仅接受 0–100 数字并展示校验 | 前端纯函数 `settlementForm.js` 提供唯一范围/校验判定（D1），页面自定义 validator 消费；后端 `UpsertSettlementConfig` 同步拒绝越界/非有限数为 `400/40002`（D2），保证 API 与 UI 同一口径 |
| 启用开关语义清晰 | `Switch` 标签改为「启用分账配置」，额外展示固定说明「仅启用后参与分账；关闭保留配置但暂不生效」（单一常量，D1/D3）；保留配置不删除（与 F5 后端行为一致） |
| 保存/刷新后状态一致 | 后端测试覆盖 `is_enabled=false` 保存后 GET 仍返回 false 且配置保留（D2/R1）；真实 DOM 测试覆盖保存关闭→切换 Tab 重新读取→开关为关闭状态（D3/R2） |
| 若线上渲染为普通文本/选择控件则修复构建/组件 | 源码已是 `InputNumber`；本单补充控件属性与真实 DOM 断言，由 R2 直接证明显式数字输入框（`role=spinbutton` + `%` 后缀）渲染可见可操作 |

## 变更设计（实现前锁定）

### D1 前端唯一校验/文案来源：`frontend-pc/src/utils/settlementForm.js`

新增纯函数模块（无 React/antd 依赖，可被 `node --test` 直接导入）：

- `export const SETTLEMENT_RATIO_MIN = 0;`
- `export const SETTLEMENT_RATIO_MAX = 100;`
- `export const SETTLEMENT_RATIO_RANGE_MESSAGE = '分账比例必须为 0–100 的数字';`
- `export const SETTLEMENT_RATIO_REQUIRED_MESSAGE = '请输入分账比例';`
- `export const SETTLEMENT_ENABLED_HINT = '仅启用后参与分账；关闭保留配置但暂不生效';`
- `export function settlementRatioError(value)`：
  - `value === null || value === undefined || value === ''` → 返回 `SETTLEMENT_RATIO_REQUIRED_MESSAGE`；
  - `typeof value !== 'number' || !Number.isFinite(value)` → 返回 `SETTLEMENT_RATIO_RANGE_MESSAGE`；
  - `value < SETTLEMENT_RATIO_MIN || value > SETTLEMENT_RATIO_MAX` → 返回 `SETTLEMENT_RATIO_RANGE_MESSAGE`；
  - 否则返回 `null`。
- `export function settlementRatioValidatorRule()` 返回 antd 兼容 validator：调用 `settlementRatioError`，有错 `Promise.reject(new Error(msg))`，否则 `Promise.resolve()`。

`MerchantManagement.jsx` 只从该模块导入常量/判定，不在页面重复字面量与边界（单一 owner）。

### D2 后端范围校验：`backend/handlers/billing.go::UpsertSettlementConfig`

在 `ShouldBindJSON` 成功之后、查库之前增加唯一参数校验：

- 若 `math.IsNaN(req.ProfitShareRatio) || math.IsInf(req.ProfitShareRatio, 0) || req.ProfitShareRatio < 0 || req.ProfitShareRatio > 100`：
  - 返回 `http.StatusBadRequest`，JSON `{"code":40002,"message":"分账比例必须在 0–100 之间"}` 并 `return`（不写库、不执行作用域查询）；
- 合法范围含端点 `0` 与 `100`；保留既有 `IsEnabled *bool` 缺省 true、显式 false 落库且配置行保留的行为（不删除配置、不新增/修改迁移或模型）。
- 不改 `GetSettlementConfig` 响应结构、不改权限判定 `settlementConfigAllowed`、不改路由。

### D3 PC 页面表单：`frontend-pc/src/pages/MerchantManagement.jsx`

- 引入 `SETTLEMENT_ENABLED_HINT`、`SETTLEMENT_RATIO_RANGE_MESSAGE`（及 validator 或 `settlementRatioError`）。
- `profit_share_ratio` 的 `Form.Item`：
  - `rules={[{ required: true, message: SETTLEMENT_RATIO_REQUIRED_MESSAGE }, { validator: <wrapper 调 settlementRatioError> }]}`
    （使用 `settlementRatioError` 作为唯一判定，避免页面再造第二套范围判断）；
  - `tooltip` 保留，标签「分账比例（%）」保留；
  - 控件 `InputNumber` 保留 `min={SETTLEMENT_RATIO_MIN}` `max={SETTLEMENT_RATIO_MAX}`，新增 `step={1}`、`addonAfter="%"`、`placeholder="0–100"`、`data-testid="settlement-ratio-input"`。
- `is_enabled` 的 `Form.Item`：
  - `label="启用分账配置"`，保留 `valuePropName="checked"` `initialValue={true}`；
  - 增加 `extra={<span data-testid="settlement-enabled-hint">{SETTLEMENT_ENABLED_HINT}</span>}`（关闭不清理配置）。
- 不改变 `openSettlement` / `saveSettlement` / 失败核对（#3330）与成功判定（`resp.code !== 20000` 恰 2 处，保持 #2841/#3330 既有守卫）。
- `onFinish` 拿到的 `profit_share_ratio` 保持 number；`is_enabled` 保持 boolean。

### D4 PC 真实 DOM 证据脚本：`scripts/verify-3781-ui.mjs` 与 `scripts/verify-3781.sh`

- `scripts/verify-3781-ui.mjs`（参考 `verify-3746-ui.mjs` / `verify-3758-ui.mjs`）：
  - 用 esbuild 将真实 `MerchantManagement.jsx` + `React`/`react-dom`/`react-router-dom` 打包到 `tmp/verify-3781/`，headless Chromium 打开；
  - mock fetch：`GET /api/merchants?page=1&pageSize=20` 返回 1 个 active 商户；`GET /api/admin/merchant/:id/settlement` 返回当前内存配置（无配置返回 data:null）；`PUT` 记录请求体并更新内存配置；
  - 进入 `/merchants/m-1` → 点击「分账配置」Tab → 等待表单渲染：
    1. 断言比例控件为数字输入（`input[role="spinbutton"]` / 数字输入框可输入）且带 `%` 后缀，空值/越界校验可见；
    2. 输入 `150` 失焦/提交 → 出现含 `0–100` 的中文错误文案，表单校验阻止 PUT（`PUT` 调用数保持 0）；
    3. 输入 `30` 并保存 → 发出 `PUT` 且请求体 `profit_share_ratio===30`；
    4. 断言开关旁说明文本逐字 `仅启用后参与分账；关闭保留配置但暂不生效` 可见；
    5. 关闭开关（点击 Switch）→ 保存 → 发出 `PUT` 且 `is_enabled===false`；切到「编辑信息」再切回「分账配置」重新 GET → 开关仍为关闭（aria-checked=false）、比例仍为 30；
    6. 无 console/pageerror；输出 R2_* token；Chromium 缺失 `CHROMIUM_NOT_FOUND` exit 2（不降级 PASS）；
  - 不修改页面以适配测试（无生产分支/测试专用开关）；仅通过真实 UI 控件交互。
- `scripts/verify-3781.sh`：`source scripts/verify-lib.sh`，`verify_lib_provenance 3781` 开头，`verify_lib_finish 3781 --dir docs/evidence/3781` 收尾；支持 `r1|r2|r3|r4|r5|all`；重命令（Go test、Chromium DOM、ESLint/vite build）经 `~/.config/opencode/scripts/heavy-run.sh --scope host --timeout ...` 单条持锁；Node 22 探测失败 exit 2；Go 使用 `testfixtures.SetupTestDB`（不建连接/不做 DDL）。
- 测试文件：
  - `backend/handlers/billing_settlement_ratio_3781_test.go`：真实 handler + gin 路由 + `TestActor`，断言 0/100 接受、-0.01/100.01 拒绝 400/40002 且不落库、显式 `is_enabled=false` 保存后 GET 返回 false 且配置行仍存在；日志 token 供 R1。
  - `frontend-pc/tests/settlementForm-3781.test.mjs`：`node --test` 导入纯函数模块，断言边界 0/100 合法、null/字符串/NaN/越界拒绝、文案单一常量；负例（旧无校验/错误文案必须判红）。
  - `frontend-pc/tests/settlementWiring-3781.test.mjs`：源码结构断言页面接上 `InputNumber` 属性、rules/validator、hint 单一来源、`resp.code !== 20000` 计数保持 2；含注入负例判红；并回归运行 `operationOutcomeWiring-3330.test.mjs`、`merchantDeleteFailure-3636.test.mjs` 保持通过。
  - 不改既有测试断言（无翻转）。

### D5 文档口径同步（Core Update）

- `docs/spec/ui/ui.md` 商户管理条目下补充分账配置表单契约（数字输入 0–100、step 1、% 后缀、必填与越界中文提示、开关标签与说明「仅启用后参与分账；关闭保留配置但暂不生效」、关闭保存后重新读取保持关闭）。
- `docs/spec/api/api.md` 在平台运营端商户相关章节新增/补充分账配置端点（`GET /api/admin/merchant/:id/settlement`、`PUT /api/admin/merchant/:id/settlement`）参数范围契约：`profit_share_ratio` 必须为有限数字且 `0 <= x <= 100`，越界/非法返回 `400/40002`「分账比例必须在 0–100 之间」；`is_enabled=false` 保留配置行但不生效。
- 不修改 `docs/cases/h5-weapp-differences.md`（仅 PC 平台管理端，不引入 H5↔weapp 差异）。

### D6 测试/证据边界与命令

- `frontend-pc` 无 jsdom/vitest，但本单 UI 行为采用 `scripts/verify-3781-ui.mjs` 的真实 headless Chromium DOM 证据（非静态字符串替代），R2 不以 `build exit 0` 或 grep 代替；
- 本单不跑全量 `go test ./...` / 全量 `npm run build:weapp`（后端只受影响包定向、PC 只 vite build）；全量由批次 gate 承担；
- 所有证据产物写入仓库可见 `docs/evidence/3781/`，`tmp/` 仅用于运行期缓存不作为合同产物。

### D7 范围与排除

- 不修改 `frontend-mobile/**`、不修改 weapp；
- 不修改 `merchant_settlement_configs` 迁移/模型/其他字段（`payment_timeout` 等）；
- 不改 `settlementConfigAllowed` / #3636 作用域修复 / #3330 失败核对语义；
- 不把关闭开关实现为删除配置（与 F5 现行产品/后端行为及 Issue 首选项一致）。

## Core Update

[Core Update Required] —— 同步两份核心文档，使 UI/API 规格与实现一致。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | 商户管理章节仅描述分账表单字段名/失败核对（#3330），未定义比例输入校验与启用开关语义 | 在商户管理「商户详情 → 分账配置」处补充：① `profit_share_ratio` 为必填数字输入（0–100，步进 1，`%` 后缀），越界/非数字显示中文校验「分账比例必须为 0–100 的数字」，保存前阻断；② `is_enabled` 标签「启用分账配置」旁固定说明「仅启用后参与分账；关闭保留配置但暂不生效」，关闭保存后重新读取仍保持关闭；③ 成功/失败核对路径保持 #3330 口径 | 核心 UI 规格必须与 PC 可观察行为一致，避免开关语义再次漂移 |
| `docs/spec/api/api.md` | 平台运营端商户章节未记录分账配置端点参数范围 | 新增分账配置端点小节：`GET /api/admin/merchant/:id/settlement` 读取（无配置 `data:null`）；`PUT /api/admin/merchant/:id/settlement` 请求体字段 `receiver_type`/`receiver_account`/`profit_share_ratio`/`is_enabled`；`profit_share_ratio` 有限数字 0–100，越界/非法返回 `400/40002` 固定中文「分账比例必须在 0–100 之间」；`is_enabled=false` 保留配置但不生效 | 后端新增范围校验属于 API 契约变更，必须在 API 规格落字 |

## 既有旧断言翻转清单（强制）

本计划**不翻转**任何既有断言：

- `frontend-pc/tests/operationOutcome-3330.test.mjs`、`operationOutcomeWiring-3330.test.mjs`、`merchantDeleteFailure-3636.test.mjs`、`catchGuardWiring-2700.test.mjs`、`merchantCreateSuccess-2841.test.mjs`：全部保持通过（本单不改失败核对/成功判定接线与 `resp.code !== 20000` 计数 2）。
- `backend/handlers/billing_settlement_scope_3636_test.go`、`merchant_settlement_scope_2261_test.go`、`write_attribution_2260_test.go`：全部保持通过（比例用例 0.4/0.5/0.6 仍在 0–100 内；作用域语义不变）。
- 新增测试仅补齐比例范围/开关语义与真实 DOM 断言，不改写旧测试期望。

## Input Truth & Tool Preflight

- **Source of truth**：
  1. 分账配置读写 = `backend/handlers/billing.go:259-363`（`GetSettlementConfig` / `UpsertSettlementConfig`），路由 `backend/main.go:940-941`；
  2. 消费方生效口径 = `backend/handlers/user_rental.go:1920-1927`（`Where("tenant_id = ? AND is_enabled = ?", tenantID, true)`），证明关闭保留行但不生效；
  3. PC 分账表单 = `frontend-pc/src/pages/MerchantManagement.jsx:292-380,544-570`；成功判定 `resp.code !== 20000` 两处（#2841/#3330 冻结）；
  4. 失败核对/纯函数 = `frontend-pc/src/utils/operationOutcome.js`（不改）；
  5. UI 规格 = `docs/spec/ui/ui.md` 商户管理章；API 规格 = `docs/spec/api/api.md` 平台运营端章；
  6. DOM 取证先例 = `scripts/verify-3746-ui.mjs` / `verify-3758-ui.mjs`（esbuild bundle + Playwright Chromium `--dump-dom`，Chromium 缺失 exit 2）。
- **差异/基线核对（只读命令，baseline `d0a1aad41`）**：
  - `sed -n '540,575p' frontend-pc/src/pages/MerchantManagement.jsx`：确认 `InputNumber min={0} max={100}` 存在、无 rules/step/addonAfter、Switch 无说明；
  - `sed -n '290,365p' backend/handlers/billing.go`：确认无比例范围校验、`IsEnabled *bool` 缺省 true、false 落库；
  - `rg -n "profit_share_ratio" backend/handlers --glob '*.go'`：无其他写入路径（仅 #2260/#2261/#3636 测试）。
- **损坏输入拒绝规则**：
  1. 前端若用页面内硬编码范围/文案而不是 `settlementForm.js` 单一来源，或删除 `InputNumber` 改为普通 Input/文本 → R3/R2 判红，实现应修正而非改断言；
  2. 后端若接受 `<0`、`>100` 或非有限数 → R1 判红；若越界时仍写库或先执行作用域查询导致状态泄漏 → R1 负例判红；
  3. 若关闭 `is_enabled` 时删除配置行或 GET 不再返回配置 → R1/R2 判红（产品口径为保留但不生效）；
  4. 若 DOM 脚本把静态 `textContent` 当交互验证、或 Chromium 缺失时 exit 0/跳过 → 违反证据契约，必须判 FAIL/exit 2。
- **工具盲区与 preflight**：
  1. `frontend-pc` 无 jsdom/@testing-library/vitest：本单用 headless Chromium 真实 DOM（R2）覆盖 UI 交互，不依赖仅静态断言；
  2. `go test`/Chromium/`eslint`/`vite build` 均为重命令，`/work` 必须经 `heavy-run.sh --scope host`；本轮 `/analyze` 未执行；
  3. Node 22 缺失、Chromium 缺失、PG 测试库不可用均 exit 2 基础设施失败，不得降级 PASS；
  4. 证据产物首行 provenance（`dirty=false`）由 `verify_lib_provenance` 生成，末行 `RESULT: PASS` 由 `verify_lib_finish` 对账生成；fix commit 后于干净工作树运行。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端比例范围校验 + 开关保留配置（Go 定向真实 handler） | `backend/handlers/billing.go`、`backend/handlers/billing_settlement_ratio_3781_test.go` | `bash scripts/verify-3781.sh r1`（路由 `PUT /api/admin/merchant/:id/settlement`、`GET /api/admin/merchant/:id/settlement`） | 平台管理员写入比例 0 / 100 / -0.01 / 100.01；随后写 30 + `is_enabled=false` 并 GET | Go（真实 handler + `testfixtures.SetupTestDB`） | 0/100 返回 200；-0.01/100.01 返回 400/40002 且不落库；false 保存后 GET 仍返回 `is_enabled=false` 且配置行保留；`R1_GO_TEST_EXIT=0`、`R1_TESTS_RAN=1`、`R1_RATIO_ZERO_OK=200`、`R1_RATIO_HUNDRED_OK=200`、`R1_RATIO_NEGATIVE_REJECTED=400`、`R1_RATIO_OVER_REJECTED=400`、`R1_RATIO_OVER_CODE=40002`、`R1_RATIO_REJECT_NOT_PERSISTED=1`、`R1_SWITCH_OFF_SAVED=200`、`R1_SWITCH_OFF_RELOADED=0`、`R1_CONFIG_RETAINED_ON_DISABLE=1` | `bash scripts/verify-3781.sh r1` → `docs/evidence/3781/R1-backend-ratio-switch.txt` |
| R2 PC 分账配置真实 DOM：数字输入/0–100 校验/开关说明/关闭保存后重新读取一致 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/settlementForm.js`、`scripts/verify-3781-ui.mjs` | `bash scripts/verify-3781.sh r2`（真实 DOM：headless Chromium 渲染 `/merchants/m-1` → 分账配置 Tab） | 打开详情 → 分账配置；输入 150 提交；输入 30 保存；关闭开关保存；切 Tab 重新 GET | PC（headless Chromium 真实 DOM） | 比例为数字输入且带 `%`；150 显示含 `0–100` 校验且 PUT 未发出；30 保存发出 PUT=30；开关说明逐字可见；关闭后保存 PUT `is_enabled=false`，重新读取开关为关闭；无 JS 错误；`R2_UI_EXIT=0`、`R2_NUMBER_INPUT_PRESENT=1`、`R2_INPUT_PERCENT_SUFFIX=1`、`R2_INVALID_OVER_SHOWS_ERROR=1`、`R2_INVALID_SUBMIT_BLOCKED=1`、`R2_VALID_RATIO_SAVED=1`、`R2_SWITCH_HINT_TEXT=1`、`R2_SWITCH_OFF_SAVED=1`、`R2_SWITCH_OFF_RELOADED=1`、`R2_NO_JS_ERRORS=1` | `bash scripts/verify-3781.sh r2` → `docs/evidence/3781/R2-pc-dom.txt` |
| R3 前端纯函数/接线守卫 + 既有回归（evidence_type: static，源码结构断言 + 纯函数；Owner 豁免 D5） | `frontend-pc/src/utils/settlementForm.js`、`frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/tests/settlementForm-3781.test.mjs`、`frontend-pc/tests/settlementWiring-3781.test.mjs` | `bash scripts/verify-3781.sh r3`（Node 22 `node --test`） | 纯函数边界 0/100/null/字符串/NaN/越界；页面源码接线注入负例；既有 #3330/#3636 回归 | PC（Node 纯函数 + 源码静态） | 校验边界与文案正确；页面 `InputNumber`/rules/validator/hint 单一来源接线齐全；注入负例判红；#3330/#3636 回归通过；`R3_NODE_TEST_EXIT=0`、`R3_RATIO_ZERO_VALID=1`、`R3_RATIO_HUNDRED_VALID=1`、`R3_RATIO_NEGATIVE_INVALID=1`、`R3_RATIO_OVER_INVALID=1`、`R3_RATIO_NON_NUMBER_INVALID=1`、`R3_HINT_SINGLE_SOURCE=1`、`R3_PAGE_USES_INPUT_NUMBER=1`、`R3_PAGE_USES_VALIDATOR=1`、`R3_PAGE_HINT_WIRED=1`、`R3_REGRESSION_3330_EXIT=0`、`R3_REGRESSION_3636_EXIT=0` | `bash scripts/verify-3781.sh r3` → `docs/evidence/3781/R3-frontend-unit.txt` |
| R4 核心文档同步（UI + API 规格） | `docs/spec/ui/ui.md`、`docs/spec/api/api.md` | `bash scripts/verify-3781.sh r4`（只读 Node 静态审计 文档） | 修后工作树 | 文档（静态） | UI 规格含 0–100/数字输入/开关说明；API 规格含端点/范围校验/40002 文案/关闭保留不生效；`R4_DOC_AUDIT_EXIT=0`、`R4_UI_SPEC_RATIO_RANGE=1`、`R4_UI_SPEC_SWITCH_HINT=1`、`R4_UI_SPEC_BACKEND_ENFORCE=1`、`R4_API_SPEC_RANGE_40002=1` | `bash scripts/verify-3781.sh r4` → `docs/evidence/3781/R4-docs.txt` |
| R5 改动文件 ESLint + PC 生产构建 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/settlementForm.js` | `bash scripts/verify-3781.sh r5`（Node 22 ESLint + vite build） | fix commit 后干净工作树 | PC（lint + build） | ESLint `errorCount=0` 且 exit 0；`vite build` exit 0 且产出 `frontend-pc/dist/index.html`；`R5_ESLINT_ERRORS=0`、`R5_ESLINT_EXIT=0`、`R5_BUILD_EXIT=0`、`R5_BUILD_INDEX=1` | `bash scripts/verify-3781.sh r5` → `docs/evidence/3781/R5-lint-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go 定向测试（真实 handler + 测试 DB，经 go-test-guard 判真跑用例） |
| R2 | e2e | 真实 headless Chromium DOM 渲染与交互（点击/输入/保存/重读），含负例与无 JS 错误断言 |
| R3 | static | Node 22 纯函数 `node --test` + 源码接线静态断言（含注入负例与既有回归；UI static exemption 见 D5） |
| R4 | static | 只读文档静态断言（`docs/spec/ui/ui.md` / `docs/spec/api/api.md`） |
| R5 | static | Node 22 ESLint + `frontend-pc` 生产构建（无 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 测试 DB seed：平台管理员 actor + 商户；请求体 ratio 0/100/-0.01/100.01，随后 30 + `is_enabled=false` | `bash scripts/verify-3781.sh r1`（真实 `UpsertSettlementConfig` / `GetSettlementConfig` handler + gin 路由 + TestActor context） | `docs/evidence/3781/R1-backend-ratio-switch.txt`（文本：provenance + token + RESULT） |
| R2 | 真实 `MerchantManagement.jsx` + `settlementForm.js` esbuild bundle；mock fetch 商户列表/分账 GET/PUT；操作序列 150→报错→30 保存→开关键切换→关闭保存→重新 GET | `bash scripts/verify-3781.sh r2`（headless Chromium `--dump-dom` 真实 DOM） | `docs/evidence/3781/R2-pc-dom.txt`（文本） |
| R3 | 真实 `settlementForm.js` 函数边界用例、真实页面源码 + 注入负例片段；既有 #3330/#3636 测试 | `bash scripts/verify-3781.sh r3`（Node 22 `node --test`） | `docs/evidence/3781/R3-frontend-unit.txt`（文本） |
| R4 | 修后 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` | `bash scripts/verify-3781.sh r4`（只读 Node 静态审计） | `docs/evidence/3781/R4-docs.txt`（文本） |
| R5 | 修后两个 PC 源文件 + `frontend-pc/node_modules` 依赖可用 + Node 22 | `bash scripts/verify-3781.sh r5`（ESLint + vite build，经 heavy-run） | `docs/evidence/3781/R5-lint-build.txt`（文本） |

### Assertions

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3781`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3781 --dir docs/evidence/3781` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **R1**：handler 接受 0/100（200）、拒绝 -0.01/100.01（400 + code 40002）且拒绝后配置表无对应行的 ratio 写入；写入 30 + `is_enabled=false` 后 GET 返回 `is_enabled=false` 且配置行仍存在；`go-test-guard` 确认 TESTS_EXECUTED>0。
- **R2**：真实 DOM 中断言输入框 `role=spinbutton`、`%` 后缀、提交 150 时无 PUT 且出现含 `0–100` 的错误提示、30 保存 PUT=`30`、提示文案逐字「仅启用后参与分账；关闭保留配置但暂不生效」、关闭保存 PUT `is_enabled=false`、切 Tab 重新 GET 后开关 `aria-checked=false` 且 ratio=30、页面无 JS 错误。
- **R3**：`settlementRatioError` 对 `0/100` 为 null，对 `null/undefined/''/字符串/NaN/Infinity/-1/100.01` 返回中文错误；页面同时含 `InputNumber` 属性、`settlementRatioError`/validator 与 hint 常量引用且无重复字面量；三个注入负例判红；#3330/#3636 回归 exit 0。
- **R4**：`docs/spec/ui/ui.md` 含比例 0–100/数字输入/开关说明；`docs/spec/api/api.md` 含两个端点、`400/40002` 与「分账比例必须在 0–100 之间」及关闭保留不生效。
- **R5**：ESLint `errorCount=0` 且 exit 0；`vite build` exit 0 且 `frontend-pc/dist/index.html` 存在。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → pre-ready P20 判红（本单不跑全量套件）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3781.sh r1` | `docs/evidence/3781/R1-backend-ratio-switch.txt` | exit 0；首行 provenance；`R1_GO_TEST_EXIT=0` `R1_TESTS_RAN=1` `R1_RATIO_ZERO_OK=200` `R1_RATIO_HUNDRED_OK=200` `R1_RATIO_NEGATIVE_REJECTED=400` `R1_RATIO_OVER_REJECTED=400` `R1_RATIO_OVER_CODE=40002` `R1_RATIO_REJECT_NOT_PERSISTED=1` `R1_SWITCH_OFF_SAVED=200` `R1_SWITCH_OFF_RELOADED=0` `R1_CONFIG_RETAINED_ON_DISABLE=1`；末行 `RESULT: PASS` | 11 个 token 取断言列值 | 后端缺范围校验 → `R1_RATIO_NEGATIVE_REJECTED`/`R1_RATIO_OVER_REJECTED` 为 200；错误码非 40002 → `R1_RATIO_OVER_CODE` 失配；越界仍落库 → `R1_RATIO_REJECT_NOT_PERSISTED=0`；关闭开关删除配置或 GET 丢行 → `R1_SWITCH_OFF_RELOADED=1` 或 `R1_CONFIG_RETAINED_ON_DISABLE=0`；go 测试失败 → `R1_GO_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3781.sh r2` | `docs/evidence/3781/R2-pc-dom.txt` | exit 0；首行 provenance；`R2_UI_EXIT=0` `R2_NUMBER_INPUT_PRESENT=1` `R2_INPUT_PERCENT_SUFFIX=1` `R2_INVALID_OVER_SHOWS_ERROR=1` `R2_INVALID_SUBMIT_BLOCKED=1` `R2_VALID_RATIO_SAVED=1` `R2_SWITCH_HINT_TEXT=1` `R2_SWITCH_OFF_SAVED=1` `R2_SWITCH_OFF_RELOADED=1` `R2_NO_JS_ERRORS=1`；末行 `RESULT: PASS` | 10 个 token 取断言列值 | 控件仍为普通文本无数字输入 → `R2_NUMBER_INPUT_PRESENT=0`/`R2_INPUT_PERCENT_SUFFIX=0`；无前端校验 → `R2_INVALID_OVER_SHOWS_ERROR=0`/`R2_INVALID_SUBMIT_BLOCKED=0`；30 保存失败 → `R2_VALID_RATIO_SAVED=0`；缺提示 → `R2_SWITCH_HINT_TEXT=0`；关闭后重新读取不保持 → `R2_SWITCH_OFF_RELOADED=0`；Chromium 缺失或 JS 报错 → `R2_UI_EXIT` 非 0/`R2_NO_JS_ERRORS=0` | dev |
| R3 | `bash scripts/verify-3781.sh r3` | `docs/evidence/3781/R3-frontend-unit.txt` | exit 0；首行 provenance；`R3_NODE_TEST_EXIT=0` `R3_RATIO_ZERO_VALID=1` `R3_RATIO_HUNDRED_VALID=1` `R3_RATIO_NEGATIVE_INVALID=1` `R3_RATIO_OVER_INVALID=1` `R3_RATIO_NON_NUMBER_INVALID=1` `R3_HINT_SINGLE_SOURCE=1` `R3_PAGE_USES_INPUT_NUMBER=1` `R3_PAGE_USES_VALIDATOR=1` `R3_PAGE_HINT_WIRED=1` `R3_REGRESSION_3330_EXIT=0` `R3_REGRESSION_3636_EXIT=0`；末行 `RESULT: PASS` | 12 个 token 取断言列值 | 纯函数边界错误 → 对应 `R3_RATIO_*` 归零；页面未接 `InputNumber`/validator/hint → 对应接线 token 归零；注入负例未判红 → 测试失败 `R3_NODE_TEST_EXIT` 非 0；既有 #3330/#3636 回归坏 → 对应 `*_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3781.sh r4` | `docs/evidence/3781/R4-docs.txt` | exit 0；首行 provenance；`R4_DOC_AUDIT_EXIT=0` `R4_UI_SPEC_RATIO_RANGE=1` `R4_UI_SPEC_SWITCH_HINT=1` `R4_UI_SPEC_BACKEND_ENFORCE=1` `R4_API_SPEC_RANGE_40002=1`；末行 `RESULT: PASS` | 5 个 token 取断言列值 | 规格缺比例范围/开关说明 → 对应 UI token 归零；API 规格缺 40002/范围文案 → `R4_API_SPEC_RANGE_40002=0`；审计脚本异常 → `R4_DOC_AUDIT_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3781.sh r5` | `docs/evidence/3781/R5-lint-build.txt` | exit 0；首行 provenance；`R5_ESLINT_ERRORS=0` `R5_ESLINT_EXIT=0` `R5_BUILD_EXIT=0` `R5_BUILD_INDEX=1`；末行 `RESULT: PASS` | 4 个 token 取断言列值 | eslint errorCount>0 或 exit 非 0 → 对应 token 失配；vite build 非 0 或缺 `dist/index.html` → `R5_BUILD_EXIT`/`R5_BUILD_INDEX` 失配 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3781/R1-backend-ratio-switch.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3781/R2-pc-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3781/R3-frontend-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3781/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3781/R5-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | 前端范围/文案唯一 owner = `frontend-pc/src/utils/settlementForm.js`（`SETTLEMENT_RATIO_MIN=0`、`MAX=100`、`SETTLEMENT_RATIO_RANGE_MESSAGE='分账比例必须为 0–100 的数字'`、`SETTLEMENT_ENABLED_HINT='仅启用后参与分账；关闭保留配置但暂不生效'`、`settlementRatioError`）；页面不得写第二套范围/文案 | Architect 已锁定 |
| D2 | 后端 `UpsertSettlementConfig` 必须拒绝非有限/越界比例为 `400/40002` 固定中文「分账比例必须在 0–100 之间」；合法端点 0 与 100 接受；不改作用域/响应结构/路由/迁移；`is_enabled=false` 保留配置行（不删除） | Architect 已锁定 |
| D3 | `is_enabled` 不实现「关闭即清空配置」；采用说明文案方案（Issue 首选项）并在 UI/API 规格同批落字；保存关闭后重新读取必须仍为关闭 | Architect 已锁定 |
| D4 | R2 为真实 headless Chromium DOM（esbuild bundle 真实页面 + mock API），不得以静态字符串/构建通过代替；Chromium/Node 缺失 exit 2 不降级 | Architect 已锁定 |
| D5 | 不新增 jsdom/vitest 依赖；R3 用纯函数 + 源码接线静态断言 + 既有回归（evidence_type: static，Owner 豁免沿用 #2998）；全量 Go/weapp 由批次 gate 承担 | Architect 已锁定 |
| D6 | 工作量 Size: S（≤5 个产品/文档文件：billing.go、MerchantManagement.jsx、settlementForm.js、ui.md、api.md；若审计发现需改迁移/其他模块 → 回 Architect） | Architect 已锁定 |
| D7 | `WARN:CHECK_UNKNOWN_TAG enhancement` 为性质标签，不映射 checks 模块；未选模块按计划头部说明内联处理 | Architect 已锁定 |

## Out of Scope

- 不修改 `frontend-mobile/**`、weapp、H5 页面或移动端分账 UI；不引入 H5↔weapp 差异。
- 不修改 `merchant_settlement_configs` 的迁移/模型/索引（`payment_timeout` 等字段保持），不新增数据库约束。
- 不修改 `backend/handlers/billing.go` 的 `settlementConfigAllowed` / #3636 平台管理员作用域逻辑、`GetSettlementConfig` 响应结构、路由或权限中间件。
- 不修改 `frontend-pc/src/pages/MerchantManagement.jsx` 的 #3330 失败核对（`reconcileSettlement` / `reportSettlementFailure` / `openSettlement` 恢复入口）与 `resp.code !== 20000` 两处成功判定语义。
- 不实现「关闭开关即清空/删除分账配置」（与现行后端/消费方口径和 Issue 首选项相反）。
- 不修改既有测试断言或历史证据 `docs/evidence/3636/**` / `scripts/verify-3636.sh`；不跑全量 `go test ./...` / 全量 `npm run build:weapp`。

### Workload

- Size: S
- Basis: 1 个后端 handler 校验 + 1 个 PC 页面表单调整 + 1 个纯函数工具模块 + 2 份核心文档 + 2 个前端测试 + 1 个 Go 测试 + 2 个证据脚本（UI DOM + runner）；5 行证据产物/持久 gate；无迁移/新端点/新依赖。
- Confidence: high（现状 F1-F6 已由源码定位；后端/消费方语义明确；DOM 取证有 #3746/#3758 既有模式可复用）。

### Files（变更文件清单）

实现：

- `backend/handlers/billing.go`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/src/utils/settlementForm.js`

文档：

- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`

测试：

- `backend/handlers/billing_settlement_ratio_3781_test.go`
- `frontend-pc/tests/settlementForm-3781.test.mjs`
- `frontend-pc/tests/settlementWiring-3781.test.mjs`
- `scripts/verify-3781-ui.mjs`
- `scripts/verify-3781.sh`

证据产物：

- `docs/evidence/3781/plan.md`
- `docs/evidence/3781/R1-backend-ratio-switch.txt`
- `docs/evidence/3781/R2-pc-dom.txt`
- `docs/evidence/3781/R3-frontend-unit.txt`
- `docs/evidence/3781/R4-docs.txt`
- `docs/evidence/3781/R5-lint-build.txt`
- `docs/evidence/3781/evidence.json`
- `docs/evidence/3781/pre-ready-3781.json`

*Model: deepseek-v4.1-flash*

