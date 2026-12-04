## Work Summary — #3021 docs/spec/ui/ui.md §7 覆盖率表逐行 as-built 核对 + 机器判据

### 修改内容

| 文件 | 变更 |
|---|---|
| `docs/spec/ui/ui.md` §7 | 表前补 2 行口径（本表行 = 能力面，允许替代实现；features.md 16 行 = 功能清单，两表口径不混用；并定义 ✅/⚠️/- 三态）；表体新增「依据」列（第 6 列），16 行逐行给出 evidence:/partial:/missing: 依据，并把与 as-built 相反的 100% 主张降级；表尾改为 evidence: 4 项 / partial: 8 项 / missing: 4 项 = 16 项（旧「已实现 15/16」与行统计不符，已删除） |
| `scripts/check-coverage-table-3021.sh` | 新增只读判据：r1 表结构/依据语法/覆盖率自洽/表尾计数；r2 依据路径存在性 + PC 页面路由 + missing: 引用 + 6 条已知不成立行回归；r3 同一解析器对 fix 父提交判红、对 HEAD 判绿 |

- fix commit: `3ea2a81df`（`docs/spec/ui/ui.md` + `scripts/check-coverage-table-3021.sh`）；evidence commit 见 `git log --grep docs(evidence): issue-3021`。
- **Remote**：`remote: origin/issue-3021@3ea2a81df; fix=3ea2a81df pushed=yes; evidence=docs/evidence/3021 目录随 docs(evidence) commit 一并 push=yes`
- 验证层级：纯文档 + 只读脚本任务，无 Go / 前端构建面；行级只跑 checker r1/r2/r3 静态判据 + pre-ready 门禁。全量 gate 由 **Gate Scope: local** 交给批次日 #2450（OPEN + type:batch）承担，本单不跑 go test / npm run build。

### 逐行裁决（16/16）

| # | 功能模块 | 依据（四类之一） | 覆盖率 | 裁决理由 |
|---|---|---|---|---|
| 1 | 注册登录 | partial:frontend-mobile/src/pages-weapp/login/Login.jsx | 50% | 小程序微信快捷登录已交付；PC 无微信快捷登录，走 IAM OAuth 账号登录（`frontend-pc/src/pages/AuthCallback/index.tsx`） |
| 2 | 乐器租赁 | evidence:frontend-mobile/src/pages/Home.jsx | 100% | 分类列表 + 详情（`frontend-mobile/src/pages/Detail.jsx`）+ 阶梯定价（tiers）+ 租期折扣（`backend/services/rent_calculator.go` 的 defaultTiers 30/180/365 天 0/5/30/50%） |
| 3 | 订单支付 | evidence:frontend-mobile/src/pages/Checkout.jsx | 100% | 免押金/首期汇总在 Checkout + Payment；协议签署 Checkout 内联 + PC `frontend-pc/src/pages/ContractView.jsx`（`/user/contracts/:id`） |
| 4 | 维保服务 | partial:frontend-mobile/src/pages/MyRepairs.jsx | 67% | 在线维修/工单追踪已交付；服务包查询仅在 PC `frontend-pc/src/pages/FinanceConfig.jsx` 作为配置项（`git grep -ln 服务包 -- frontend-mobile/src` = 0） |
| 5 | 个人中心 | partial:frontend-mobile/src/pages/Profile.jsx | 67% | 租约管理/地址已交付；收藏无实现（`git grep -n 收藏 -- frontend-mobile/src` 仅 1 处静态 Text、无 onClick） |
| 6 | 租转售 | missing:unfiled | 0% | ownershipProgress / OwnershipProgress / 租转售 两端源码 0 命中；进度条与电子证书均无实现，且无需求 Issue |
| 7 | 商家管理 | partial:frontend-pc/src/pages/AssetAuditDashboard.jsx | 67% | 设备台账/库存监控已路由（/instruments/list、/site/stock）；所有权监控（即将转售）只在 AssetAuditDashboard.jsx，而 `frontend-pc/src/App.jsx` 对该页 0 命中 → 不可达 |
| 8 | 租赁管理 | evidence:frontend-pc/src/pages/LeaseLedger.jsx | 100% | /lease/ledger + /overdue-alerts 均已注册路由 |
| 9 | 维保调度 | evidence:frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx | 100% | /workorders（工单管理）、/repair/requests（含报价列与报价流程）、/repair/settings 均已注册 |
| 10 | 财务结算 | partial:frontend-pc/src/pages/admin/billing/BillingDashboard.jsx | 50% | 流水报表可用（/admin/billing 账单报表、/admin/payments 对账）；佣金无实现（`git grep -ln commission -- frontend-pc/src` = 0） |
| 11 | 平台治理 | partial:frontend-pc/src/pages/admin/pricing/MerchantPricingConfig.jsx | 75% | 商家准入 /merchants、RBAC /system/permissions 已交付；定价矩阵以配置表单实现（非矩阵视图）；押金监管页 `frontend-pc/src/pages/DepositFlow.jsx` 未注册路由 |
| 12 | 资产审计 | partial:frontend-pc/src/pages/admin/instrument/Detail.jsx | 50% | 流转轨迹由乐器详情 ActivityLogTab 替代；统计大屏 AssetAuditDashboard.jsx 存在但未注册路由 |
| 13 | 增强功能 | partial:frontend-mobile/src/utils/depositWaiver.js | 33% | 免押开关已交付（`frontend-mobile/src/pages/Checkout.jsx` 引用）；LBS 网点地图、服务包对比两端 0 命中 |
| 14 | 管理增强 | missing:unfiled | 0% | 调拨 0 命中；无地图 SDK/路由/组件；Timeline 仅维修工单 `frontend-pc/src/pages/WorkOrderList.jsx`（非资产流转） |
| 15 | 技术增强（影子用户标识） | missing:unfiled | 0% | is_shadow / isShadow 在 `frontend-pc/src` 与 `frontend-mobile/src` 均 0 命中 |
| 16 | 技术增强（白标化） | missing:#2956 | 未实现（规划中） | 沿用既有需求 Issue #2956（PC 渲染层未接入），本单不改其状态 |

### 红绿实证

- R3 同一解析器：fix 父提交 6f1700360（用 git show 读取，未复制进仓库）→ R3_BASE_CLAIM_WITHOUT_EVIDENCE=16（16 行全无依据列）；HEAD → R3_HEAD_CLAIM_WITHOUT_EVIDENCE=0；R3_RED_GREEN=1。
- R1 负例（fixture 只在本地临时目录，未入库）：删 1 行 → COVERAGE_ROWS=15、R1_OK=0；依据写「待核」→ COVERAGE_ROWS_INVALID_BASIS=1、R1_OK=0；evidence: 标 80% 或 missing: 标 100% → COVERAGE_RATE_BASIS_MISMATCH=1；表尾改 15/0/1 → COVERAGE_FOOTER_CONSISTENT=0。
- R2 负例：依据路径改成不存在的页面 → COVERAGE_EVIDENCE_PATHS_MISSING=1；依据留「-」→ COVERAGE_CLAIM_WITHOUT_EVIDENCE=1；missing: 缺 #N/unfiled → COVERAGE_MISSING_WITHOUT_REF=3；管理增强行改回 100% → COVERAGE_KNOWN_FALSE_CORRECTED=5。
- R3 负例：改传 --base HEAD → R3_BASE_KIND=explicit、R3_RED_GREEN=0、R3_OK=0（红样必须来自 fix 父提交）。

### Accepted Plan 对照（逐条）

1. C1 §7 表前 2 行口径（能力面 + features.md 关系）→ 完成。
2. C2 §7 表体新增「依据」列（6 列）、16 行四类取值、6 条已知不成立行降级 → 完成（16/16 行有依据，COVERAGE_ROWS_INVALID_BASIS=0）。
3. C3 表尾改为三类计数并删除旧「15/16」→ 完成（COVERAGE_FOOTER_CONSISTENT=1）。
4. C4 新增 `scripts/check-coverage-table-3021.sh`（r1/r2/r3，provenance + RESULT 行 + dirty 判 FAIL）→ 完成。
5. C5 证据目录（3 份文本产物 + 门禁 JSON + `docs/evidence/3021/evidence.json` + `docs/evidence/3021/plan.md` + 本摘要 + `docs/evidence/3021/changed-files.txt`）→ 完成。
6. D4 不新增产品代码、不恢复已删页面（地图 / Timeline / 影子用户标识 / 租转售进度条）→ 遵守（diff 仅文档 + 判据）。
7. D8 不改 #3018 已冻结面（fence 首行 / #3018 的 docs 路径判据脚本 / 其证据目录）→ 遵守。

### Precondition 复核（计划 §1）

- 表体 16 行、3770–3790 范围内「依据」命中 0 → ✅（16 行、无依据列）。
- §0 六条「不成立」证据逐条复跑：收藏=1（静态 Text 无 onClick）、租转售=0、佣金/commission=0、`frontend-pc/src/App.jsx` 的 AssetAuditDashboard=0、调拨=0、Timeline 仅维修工单、is_shadow/isShadow=0 → ✅ 结论不变。
- `scripts/check-coverage-table-3021.sh` 不存在 → ✅（本单新增）。

### Pre-ready gate

- 命令：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3021 --summary-file docs/evidence/3021/work-summary.md --changed-files docs/evidence/3021/changed-files.txt --evidence-file docs/evidence/3021/evidence.json --report docs/evidence/3021/pre-ready-3021.json`
- 结果：RESULT PASS（报告 `docs/evidence/3021/pre-ready-3021.json`，overall=PASS、0 FAIL；P12/P13/P14/P17 PASS；P5 = Gate Scope local → 批次日 #2450）。
- plan 快照 sha256 = 2fc800624e2a95d7426549ad8619a8e3c7e3466b3cdf7ac0a92711f0c2b8069a（Accepted Plan Rev 1，comment IC_kwDORm6ATM8AAAABuV4RZw）。

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（COVERAGE_ROWS=16、COVERAGE_ROWS_INVALID_BASIS=0、COVERAGE_RATE_BASIS_MISMATCH=0、COVERAGE_FOOTER_CONSISTENT=1、R1_OK=1） | `docs/evidence/3021/R1-table-shape.txt` |
| R2 | PASS（COVERAGE_EVIDENCE_PATHS_MISSING=0、COVERAGE_CLAIM_WITHOUT_EVIDENCE=0、COVERAGE_MISSING_WITHOUT_REF=0、COVERAGE_KNOWN_FALSE_CORRECTED=6、R2_OK=1） | `docs/evidence/3021/R2-basis-paths.txt` |
| R3 | PASS（R3_BASE_KIND=parent、R3_BASE_CLAIM_WITHOUT_EVIDENCE=16、R3_HEAD_CLAIM_WITHOUT_EVIDENCE=0、R3_RED_GREEN=1、R3_OK=1） | `docs/evidence/3021/R3-baseline-red.txt` |
| R4 | PASS（overall=PASS 即合同所述 summary.result、0 FAIL 即 summary.fail=0、P12/P13/P14/P17 PASS、P5 非 FAIL） | `docs/evidence/3021/pre-ready-3021.json` |

`docs/evidence/3021/evidence.json`：schema v1，4 行 pass=true，commit=3ea2a81df0a477c1af1cffe34e37787ff2926fba、dirty=false；每行的 command/assert/expected/negative 由构建脚本从 `docs/evidence/3021/plan.md` 合同表逐字提取。

### G0 Golden Acceptance

| R 行 | fixture | entry | artifact | assertions |
|---|---|---|---|---|
| R1 | 修后 HEAD 的 §7 表（16 行 × 6 列） | `scripts/check-coverage-table-3021.sh r1` | `docs/evidence/3021/R1-table-shape.txt` | 16 条 ROW=<n> … RESULT=ok；四个计数为 0/0/1；R1_OK=1；负例 5 例判红 |
| R2 | 修后 HEAD + 依据路径存在性 + App.jsx 路由 | `scripts/check-coverage-table-3021.sh r2` | `docs/evidence/3021/R2-basis-paths.txt` | 12 条依据路径逐行 ROUTING/存在性；三个 0 计数；COVERAGE_KNOWN_FALSE_CORRECTED=6；负例 4 例判红 |
| R3 | git show 6f1700360:docs/spec/ui/ui.md 对比 HEAD | `scripts/check-coverage-table-3021.sh r3` | `docs/evidence/3021/R3-baseline-red.txt` | R3_BASE_KIND=parent、BASE=16、HEAD=0、R3_RED_GREEN=1；负例 --base HEAD 判红 |
| R4 | 已 push 的 fix commit + 干净证据树 | `scripts/check-coverage-table-3021.sh` 之外的门禁 | `docs/evidence/3021/pre-ready-3021.json` | overall=PASS、0 FAIL、P12/P13/P14/P17 PASS |

### 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 §7 表结构与依据语法：16 行、每行依据 ∈ 四类、覆盖率与依据自洽、表尾计数与行统计一致 | PASS | `docs/evidence/3021/R1-table-shape.txt` |
| R2 依据路径存在性 + missing: 必带引用 + 覆盖率自洽：evidence:/partial: 路径全部存在；6 条已知不成立行已改写 | PASS | `docs/evidence/3021/R2-basis-paths.txt` |
| R3 红绿对照：同一解析器对 fix 父提交判红（16 行无依据列），对 HEAD 判绿（0 行无依据） | PASS | `docs/evidence/3021/R3-baseline-red.txt` |
| R4 pre-ready 门禁 | PASS | `docs/evidence/3021/pre-ready-3021.json` |

### 证据真实性 / 持久化

- 三份文本产物首行均为 build=1.0.3ea2a81df、commit=3ea2a81df0a477c1af1cffe34e37787ff2926fba、dirty=false，末行为 RESULT=PASS，且都是在 fix commit 之后重新运行生成（非脏树、非修复前构建）。
- 负例 fixture 只存在于本地临时目录（已被 gitignore 忽略），未入库，也未替代任何合同产物。
- 不同矩阵行使用不同产物；R4 报告由门禁自身产出（P14 运行时对该路径整体豁免，提交后按普通 JSON 校验其 provenance 的 build/commit/dirty 三个字段）。

### 同类路径扫描（同根修复的全局扫描义务）

`git grep -n "总体覆盖率|Features.md 覆盖率验证" -- .` 与 `git grep -ln "Features.md 覆盖率验证"` 的结论：

- 只有本单新增的 `scripts/check-coverage-table-3021.sh` 与 `docs/spec/ui/ui.md` 命中（预期）。
- `scripts/check-doc-paths-3001.sh` 虽引用 `docs/spec/ui/ui.md`，但只解析 §3.4/§3.5 菜单 fence，不涉及 §7 → 不受影响。
- **`scripts/verify-2956.sh` 的 r4** 会解析 §7 表尾：其 `coverage()` 按旧格式 `已实现 n/m 项` 取 `(n,m)`，并假设「行要么 100%、要么未实现」。本单把表尾改为 evidence/partial/missing 三类计数、并引入 partial 行后，该断言不再成立（用其解析逻辑对修后文档实测 `(rows=16, impl=4, unimpl=1, ok=0)`，修前为 `ok=1`）。
  - **未修改理由**：该文件不在 Accepted Plan 的 Files 清单内（P6 禁止把计划外文件塞进 gate）；它是 #2956 的一次性证据生成器，`git grep -n verify-2956` 仅命中 docs/evidence/2956 的历史记录，没有任何流水线/定时任务调用。按 Acceptance Freeze，若要翻转这处旧断言应另立 Follow-up（由审计/Owner 决定是否开单）。
  - 本单自身对「表体与表尾自洽」的判据由 r1 的 `COVERAGE_FOOTER_CONSISTENT=1` 承担，语义不缺失。

### 人工 / 部署侧

- 无。本单为文档 + 只读判据，无部署、无数据变更、无真机验证面。

### 验收规则独立性

- 未修改任何验收工具或规则（pre-ready 脚本、plan lint、批次日脚本均未改动）；新增的 `scripts/check-coverage-table-3021.sh` 是本单交付物（判据本身），只读 `docs/spec/ui/ui.md` 与 git 树，不参与其它 Issue 的验收。

*Model: DeepSeek V4.1 Flash 1017*
