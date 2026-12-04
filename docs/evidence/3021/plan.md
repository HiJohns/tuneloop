## Accepted Plan — #3021 `ui.md` §7 覆盖率表逐行 as-built 核对 + 机器判据（Rev 1）

**Tags**: doc, meta

> **Architect 裁定摘要（`origin/develop` @ `2e87bbf77`）**
>
> 1. **§7 是「验收型主张」而不是说明文字**：表体 16 行逐行给 `✅ / 100%`，会被评审与排期当作「已交付」依据。
>    初核已证 **6 行不成立**（详见 §0），另有 9 行需逐行核对；`白标化` 行（未实现）是唯一已诚实标注的行。
> 2. **收敛方式**：给 §7 增加**机器可解析的 `依据` 列**，取值只能四选一：
>    `evidence:<path>` / `partial:<path>` / `missing:#N` / `missing:unfiled`；覆盖率单元格必须与依据自洽
>    （`evidence:` ⇔ `100%`；`partial:` ⇔ 非 `100%`；`missing:*` ⇔ `0%`/`未实现`）。
> 3. **判据前移**：新增 `scripts/check-coverage-table-3021.sh`（r1–r3）把「每行主张必须有 as-built 依据」变成机器判据；
>    修前（fix 父提交）该表**无依据列 ⇒ 16 行全部无依据（红）**，修后必须 **0 行无依据（绿）**。
> 4. **不改产品代码、不恢复已删页面**：地图 / Timeline / 影子用户标识 / 租转售进度条若需实现 → 另立需求 Issue，
>    本单只把「文档主张」修到与 as-built 一致（D4）。
> 5. **与 `features.md` 口径显式对齐**：在 §7 表前写明「本表行 = 能力面（含替代实现）；`features.md` 16 行 = 功能清单」，
>    避免再次出现「不同轴混用」（#3018 D6/D7 的根因）。

### 0. 现状判定（初核，逐条实测）

> 取数：`git show origin/develop:docs/spec/ui/ui.md | sed -n '3770,3790p'`（§7 表体 16 行 + 表尾「总体覆盖率 15/16」）。
> 行号口径与 #3018 一致：以**表行名**为锚，不把行号写进断言（`awk NR` 与 `grep -n` 在长文件上存在偏移）。

| # | 行名（功能点摘要） | 当前主张 | 初核结论 | 证据（可复现） |
|---|---|---|---|---|
| 1 | 注册登录（微信快捷登录） | ✅ ✅ 100% | **待核**（两端口径：PC 为 IAM OAuth） | 交付时补 `evidence:` 路径 |
| 2 | 乐器租赁（分类列表/详情/阶梯定价/租期折扣） | ✅ ✅ 100% | **待核** | — |
| 3 | 订单支付（免押金/首期汇总/协议签署） | ✅ ✅ 100% | **待核** | — |
| 4 | 维保服务（在线维修/工单追踪/服务包查询） | ✅ ✅ 100% | **待核**（「服务包查询」仅 PC `FinanceConfig.jsx` 命中「服务包」，移动端 0 命中 → 可能为 `partial:`） | `git grep -ln "服务包" -- frontend-mobile/src` = 0 |
| 5 | 个人中心（租约管理/收藏/地址） | ✅ - 100% | **不成立**：`收藏` 无实现（租约/地址存在） | `git grep -n "收藏" -- frontend-mobile/src` = **1** 处（`pages/Detail.jsx` 顶部为**静态 Text 文案，无 onClick**）；`favorites`/`Favorite` 接口与后端模型 0 命中 |
| 6 | 租转售（进度条/电子证书） | ✅ ✅ 100% | **不成立**：无进度条组件、无证书签发；`电子证书` 仅命中「数字证书授权使用协议」内容页 | `git grep -n "ownershipProgress\|OwnershipProgress\|租转售" -- frontend-pc/src frontend-mobile/src` = 0 |
| 7 | 商家管理（设备台账/库存监控/所有权监控） | - ✅ 100% | **待核**（「所有权监控/即将转售」在 `AssetAuditDashboard.jsx` 内，但该页未路由，见 #8） | — |
| 8 | 租赁管理（租约台账/逾期预警） | - ✅ 100% | **待核**（`LeaseLedger.jsx`、`OverdueAlerts.jsx` 均存在且已注册路由） | `App.jsx` 含 `/lease/ledger`、`/overdue-alerts` |
| 9 | 维保调度（工单管理/报价中心） | - ✅ 100% | **待核** | — |
| 10 | 财务结算（佣金明细/流水报表） | - ✅ 100% | **不成立**：PC 无「佣金」实现（`commission` 仅后端一个测试文件命中） | `git grep -ln "commission\|佣金" -- frontend-pc/src` = 0 |
| 11 | 平台治理（商家准入/RBAC/定价矩阵/押金监管） | - ✅ 100% | **待核**（定价矩阵 = `/pricing/config` 配置表单，非 `PricingMatrix` 网格 → 可能为 `partial:`） | #3018 §0 #2 |
| 12 | 资产审计（流转轨迹/统计大屏） | - ✅ 100% | **不成立**：流转轨迹页未注册（能力由详情页日志视图 `ActivityLogTab` 替代）；统计大屏 `frontend-pc/src/pages/AssetAuditDashboard.jsx` **存在但 `App.jsx` 无路由**（不可达） | `git show origin/develop:frontend-pc/src/App.jsx \| grep -c AssetAuditDashboard` = 0；`git grep -l ActivityLogTab -- frontend-pc/src` = `pages/admin/instrument/Detail.jsx` |
| 13 | 增强功能（LBS网点地图/服务包对比/免押开关） | ✅ - 100% | **待核**（`免押开关` 有 `frontend-mobile/src/utils/depositWaiver.js`；`服务包对比`/`LBS网点地图` 需核） | — |
| 14 | 管理增强（调拨申请/全网资产地图/Timeline） | - ✅ 100% | **不成立**：地图无依赖/无路由/无组件；Timeline 仅维修工单（`WorkOrderList.jsx`）；`调拨` 0 命中 | `git grep -ln "调拨" -- frontend-pc/src` = 0；`git grep -n "Timeline" -- frontend-pc/src` 仅 `WorkOrderList.jsx` |
| 15 | 技术增强（影子用户标识） | ✅ ✅ 100% | **不成立**：两端均无 `is_shadow`/`isShadow` | `git grep -n "is_shadow\|isShadow" -- frontend-pc/src frontend-mobile/src` = 0 |
| 16 | 技术增强（白标化） | - - 未实现 | **正确**（唯一诚实行）；转为 `missing:#2956`（已有需求 Issue） | 表体原文已写 `#2956` |

**初核结论**：16 行中 **6 行主张不成立**（#5 #6 #10 #12 #14 #15）、**9 行待逐行核对**、**1 行正确**（#16）。
表尾「已实现 15/16」按当前口径**站不住**（至少 6 行需降级/改写）。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. 文档 = `docs/spec/ui/ui.md` §7（本单唯一文档改动面）；
  2. 代码真伪 = `git ls-tree -r --name-only <ref>` / `git cat-file -e <ref>:<path>`；**可达性** = `frontend-pc/src/App.jsx` 的 `<Route>` 注册（页面类依据必须额外满足「已路由」，否则标 `partial:` 并在依据里写明「未路由」）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL` 回 Architect）：
  1. `sed -n '3770,3790p' docs/spec/ui/ui.md` 表体 **16** 行，无 `依据` 列（`grep -c '依据' <(sed -n '3770,3790p' …)` = 0）；
  2. §0 的 6 条「不成立」证据命令逐条复跑，结论不变（若已被他人修好 → 回 Architect 复核红样锚，禁止改期望值迁就）；
  3. `ls scripts/check-coverage-table-3021.sh` = 不存在（脚本名未被占用）。
- **损坏输入拒绝规则**：
  1. 依据单元格语法非法（不在 `evidence:` / `partial:` / `missing:#N` / `missing:unfiled` 四类）→ `COVERAGE_ROWS_INVALID_BASIS>0` 判红；
  2. `evidence:` ⇔ 覆盖率必须为 `100%`；`partial:` ⇔ 必须**不是** `100%`；`missing:*` ⇔ 必须为 `0%` 或 `未实现` —— 任一对不上 → 判红（防止「写个路径就继续标 100%」的绕过）；
  3. 表行数 ≠ 16 → 判红（防止删行降难度）；表尾计数与行统计不一致 → 判红。
- **工具盲区（显式登记）**：
  1. 判据只能证明「**文件存在 + 页面已路由**」，不能证明「功能按 features.md 全部子项可用」；子项级差异必须在依据里用 `partial:` + 说明表达（人工评审按 §0 逐行核对）；
  2. 移动端（weapp）不可达性由 `frontend-mobile/src/app.config.ts` 页面注册 + `pages/` 薄壳判断，不作为本单硬断言（避免把文档任务扩大为全端可达性审计）；
  3. 静态断言不替代真机验证；但本单目标是**文档主张与 as-built 一致**，真机功能可用性由既有功能 Issue 承担。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| C1 | `docs/spec/ui/ui.md` §7（表前） | 新增 2 行口径说明：①本表行 = **能力面**（允许替代实现，须在依据列写明）；②与 `docs/spec/features.md` 16 行的关系（功能清单 vs 能力交付核对） |
| C2 | `docs/spec/ui/ui.md` §7（表体） | 增加 `依据` 列（6 列），16 行逐行填四类之一；`覆盖率` 单元格按 D2 自洽规则改写（6 条已知不成立的行降级为 `partial:`/`missing:`） |
| C3 | `docs/spec/ui/ui.md` §7（表尾） | 「已实现 15/16」改为按新口径的计数（`evidence:` 行数 + `partial:` 行数 + `missing:` 行数 = 16，并写明三者含义）；删除与行统计不符的旧结论 |
| C4 | `scripts/check-coverage-table-3021.sh`（新增） | 证据 runner：`r1` 表结构/依据语法/表尾一致性；`r2` 依据路径存在性 + 覆盖率自洽 + `missing:` 必有引用；`r3` 红绿对照（fix 父提交 vs HEAD）。首行 provenance、末行 `# RESULT=PASS/FAIL`、dirty 判 FAIL |
| C5 | `docs/evidence/3021/**` | R1/R2/R3 文本产物 + `pre-ready-3021.json` + `evidence.json` + `plan.md` + `work-summary.md` + `changed-files.txt` |

### 3. 语义变更：保持 / 翻转

| # | 既有断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | §7 表 16 行存在性 | 16 行 | **保持**（不得删行降难度；`COVERAGE_ROWS=16`） | D1 |
| F2 | 6 条已知不成立行的 `✅/100%` 主张 | 与 as-built 相反 | **翻转**：改为 `partial:`/`missing:` 并写明依据 | §0 #5 #6 #10 #12 #14 #15 |
| F3 | 表尾「已实现 15/16」 | 与行统计不符 | **翻转**：改成按 `依据` 列的计数，并写明口径 | D3 |
| F4 | 其余 9 行的 `✅/100%` 主张 | 未核对 | **待判**：核对后保留（补 `evidence:`）或降级；**不得**无依据保留 100% | D1/D2 |
| F5 | `白标化` 行（未实现，`#2956`） | 正确 | **保持**，仅把说明搬进依据列（`missing:#2956`） | §0 #16 |
| F6 | #3018 的 fence 判据与证据 | 已冻结 | **保持**（本单不改 `ui.md` 的 fence 首行、不改 `check-doc-paths-3018.sh`） | #3018 Rev 1 |

> 注：F2/F3 是对**文档主张**的语义修正（不涉产品行为）；F4 要求逐行核对后逐行裁决，禁止整表「一刀切标 100%」。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 §7 表结构与依据语法：16 行、每行依据 ∈ 四类、覆盖率与依据自洽、表尾计数与行统计一致 | `docs/spec/ui/ui.md`、`scripts/check-coverage-table-3021.sh` | `bash scripts/check-coverage-table-3021.sh r1` | 修后 HEAD（纯 git/文本判据） | 仓库文档 | `COVERAGE_ROWS=16`、`COVERAGE_ROWS_INVALID_BASIS=0`、`COVERAGE_RATE_BASIS_MISMATCH=0`、`COVERAGE_FOOTER_CONSISTENT=1`、`R1_OK=1` | R1 |
| R2 依据路径存在性 + `missing:` 必带引用 + 覆盖率自洽：`evidence:`/`partial:` 路径全部存在；6 条已知不成立行已改写 | `docs/spec/ui/ui.md`、`scripts/check-coverage-table-3021.sh` | `bash scripts/check-coverage-table-3021.sh r2` | 修后 HEAD | 仓库文档 | `COVERAGE_EVIDENCE_PATHS_MISSING=0`、`COVERAGE_CLAIM_WITHOUT_EVIDENCE=0`、`COVERAGE_MISSING_WITHOUT_REF=0`、`COVERAGE_KNOWN_FALSE_CORRECTED=6`、`R2_OK=1` | R2 |
| R3 红绿对照：同一解析器对 fix 父提交判红（16 行无依据列），对 HEAD 判绿（0 行无依据） | `scripts/check-coverage-table-3021.sh`、fix 父提交快照 | `bash scripts/check-coverage-table-3021.sh r3` | `BASE=<fix 父提交>` 与 HEAD | 仓库文档 | `R3_BASE_KIND=parent`、`R3_BASE_CLAIM_WITHOUT_EVIDENCE=16`、`R3_HEAD_CLAIM_WITHOUT_EVIDENCE=0`、`R3_RED_GREEN=1`、`R3_OK=1` | R3 |
| R4 pre-ready 门禁 | `docs/evidence/3021/pre-ready-3021.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3021 --summary-file docs/evidence/3021/work-summary.md --changed-files docs/evidence/3021/changed-files.txt --evidence-file docs/evidence/3021/evidence.json --report docs/evidence/3021/pre-ready-3021.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3021` | 仓库 + 门禁 | `summary.result=PASS`、`fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/check-coverage-table-3021.sh r1` | `docs/evidence/3021/R1-table-shape.txt` | exit 0；产物首行 provenance；含 `COVERAGE_ROWS=16`、`COVERAGE_ROWS_INVALID_BASIS=0`、`COVERAGE_RATE_BASIS_MISMATCH=0`、`COVERAGE_FOOTER_CONSISTENT=1`、`R1_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 删行（行数 < 16）、依据写成其它文案（非法语法）、`evidence:` 却标非 100%、`missing:` 却标 100%、表尾计数与行统计不一致 → 失败 | dev |
| R2 | `bash scripts/check-coverage-table-3021.sh r2` | `docs/evidence/3021/R2-basis-paths.txt` | exit 0；含 `COVERAGE_EVIDENCE_PATHS_MISSING=0`、`COVERAGE_CLAIM_WITHOUT_EVIDENCE=0`、`COVERAGE_MISSING_WITHOUT_REF=0`、`COVERAGE_KNOWN_FALSE_CORRECTED=6`、`R2_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 依据路径不存在、某行仍 `✅/100%` 但依据为空或缺失、`missing:` 未写 `#N`/`unfiled`、6 条已知不成立行仍有任一行保留 100% → 失败 | dev |
| R3 | `bash scripts/check-coverage-table-3021.sh r3` | `docs/evidence/3021/R3-baseline-red.txt` | exit 0；含 `R3_BASE_KIND=parent`、`R3_BASE_CLAIM_WITHOUT_EVIDENCE=16`、`R3_HEAD_CLAIM_WITHOUT_EVIDENCE=0`、`R3_RED_GREEN=1`、`R3_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 红样取自工作树/复制进仓库的副本、父提交解析行数 ≠ 16、修后仍 >0 → 失败 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3021 --summary-file docs/evidence/3021/work-summary.md --changed-files docs/evidence/3021/changed-files.txt --evidence-file docs/evidence/3021/evidence.json --report docs/evidence/3021/pre-ready-3021.json` | `docs/evidence/3021/pre-ready-3021.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行 / P13 未 push / P14 provenance 失配 / P5 `E_GATE_SCOPE_UNBOUND`）→ 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 修后 HEAD 的 §7 表：16 行 × 6 列，每行依据 ∈ 四类，表尾计数与行统计一致 | 读者打开 `docs/spec/ui/ui.md` §7；扫描器 `scripts/check-coverage-table-3021.sh r1` | `docs/evidence/3021/R1-table-shape.txt`（逐行 `ROW=<n> BASIS=<class> RATE=<cell> RESULT=<ok\|bad>` + 汇总 token） |
| R2 | 同上，附加 `git cat-file -e` 对每个 `evidence:`/`partial:` 路径的校验 | `r2` | `docs/evidence/3021/R2-basis-paths.txt` |
| R3 | `git show <fix 父提交>:docs/spec/ui/ui.md`（无依据列）与 `git show HEAD:docs/spec/ui/ui.md` | `r3` | `docs/evidence/3021/R3-baseline-red.txt` |
| R4 | 修后 HEAD（干净树、已 push `origin/issue-3021`） | `pre-ready-check.sh` | `docs/evidence/3021/pre-ready-3021.json`（gate JSON） |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；产物在 fix commit 之后生成。
- **自检结论**：每份文本产物末行必须为 `# RESULT=PASS`，且 `<RN>_OK=1` 存在。
- **R1**：`COVERAGE_ROWS=16`（不增不减）；`COVERAGE_ROWS_INVALID_BASIS=0`（依据只能四类）；`COVERAGE_RATE_BASIS_MISMATCH=0`（`evidence:`⇔`100%`、`partial:`⇔非 100%、`missing:*`⇔`0%`/`未实现`）；`COVERAGE_FOOTER_CONSISTENT=1`（表尾三类计数之和 = 16 且与逐行统计一致）。
- **R2**：`COVERAGE_EVIDENCE_PATHS_MISSING=0`（所有 `evidence:`/`partial:` 路径 `git cat-file -e` 通过；页面类依据还需在 `frontend-pc/src/App.jsx` 注册，未注册只能 `partial:`）；`COVERAGE_CLAIM_WITHOUT_EVIDENCE=0`；`COVERAGE_MISSING_WITHOUT_REF=0`（每行 `missing:` 带 `#N` 或 `unfiled`）；`COVERAGE_KNOWN_FALSE_CORRECTED=6`（§0 的 #5 #6 #10 #12 #14 #15 六行都已离开 `100%`）。**负例**：把 §0 #14 行改回 `✅ 100%` 且依据留空 → R1/R2 同时变红（证明断言可证伪）。
- **R3**：`R3_BASE_KIND=parent`（红样来自 fix 父提交，不取工作树、不复制副本进仓库）；`R3_BASE_CLAIM_WITHOUT_EVIDENCE=16`（父提交无依据列 ⇒ 16 行全部无依据）；`R3_HEAD_CLAIM_WITHOUT_EVIDENCE=0`；`R3_RED_GREEN=1`。
- **R4**：`jq -r .summary.result` = `PASS` 且 `.summary.fail` = `0`。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 go 测试行 → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3021/R1-table-shape.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3021/R2-basis-paths.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3021/R3-baseline-red.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3021/pre-ready-3021.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3021/evidence.json`：`schema_version=1`、`issue=3021`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且带 `exit=0`、`pass=true`、`negative_result`。
- 自由产物（非合同产物）：`docs/evidence/3021/plan.md`、`docs/evidence/3021/work-summary.md`、`docs/evidence/3021/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | §7 表结构 / 依据语法 / 表尾一致性静态断言 |
| R2 | static | 依据路径存在性 + 覆盖率自洽 + 已知错误行回归断言 |
| R3 | static | 修前红样（父提交）+ 修后绿样（同一解析器） |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | §7 每行必须给**机器可解析**依据，四类取值：`evidence:<path>` / `partial:<path>` / `missing:#N` / `missing:unfiled`；`evidence:` 表示该行能力已 as-built 交付且路径真实存在（页面类还须已注册路由）；`partial:` 表示仅部分交付或替代实现（必须在同行文字里写清缺哪项）；`missing:` 表示未交付 | 本计划锁定；#3018 同判据 |
| D2 | 覆盖率单元格与依据**强制自洽**（`evidence:`⇔`100%`；`partial:`⇔非 100%；`missing:*`⇔`0%`/`未实现`）。**禁止**「写了路径就继续标 100%」的绕过 | 本计划锁定 |
| D3 | 表尾改为三类计数（`evidence` / `partial` / `missing` = 16），并写明「行 = 能力面（含替代实现）」定义；旧的「已实现 15/16」必须删除（与行统计不符） | 本计划锁定；Issue `proposed_acceptance` 2 |
| D4 | **不新增产品代码、不恢复已删除页面**（地图 / Timeline / 影子用户标识 / 租转售进度条）：若需实现 → 另立需求 Issue（`missing:unfiled` 或 `missing:#N`），本单只让文档与 as-built 一致 | Issue `proposed_acceptance` 4 |
| D5 | `missing:#N` 只引用**已存在**的需求 Issue；`#2956`（白标化）沿用；不存在需求 Issue 时写 `missing:unfiled`，**禁止**臆造编号 | D4；§0 #16 |
| D6 | 与 `features.md` 的关系写在 §7 表前 2 行：`features.md` = 功能清单（16 行）、§7 = 能力交付核对（同一组能力，允许替代实现）；两表口径不再混用 | #3018 D6/D7 的根因复盘 |
| D7 | 红样锚 = fix 父提交（`git show <parent>:docs/spec/ui/ui.md`），不复制旧文档进仓库；`COVERAGE_ROWS=16` 为解析护栏（防「删行 → 0 无依据」假绿） | #3001 D6/D7、#3018 D9 |
| D8 | 不改 #3018 已冻结的 fence 面（11 个 fence 首行 + §4.1 说明行 + 文档头规则行）与 `scripts/check-doc-paths-3018.sh`；本单只动 §7 | Acceptance Freeze（`instructions.md` §7.2a） |
| D9 | 纯文档任务：R1–R3 为 `evidence_type: static`，UI static exemption（Owner 豁免）沿用 #3001 D5 / #3018 D10 / #2674 D9；子项级功能可用性由既有功能 Issue 承担 | Architect / Owner |
| D10 | `historical_baseline` = 修前 §7（16 行全部 `✅/100%` 或未实现，无依据列，含 6 行与 as-built 相反）；`target_semantics` = 16 行四类依据 + 覆盖率自洽 + 表尾三类计数 | 本计划锁定 |

### 10. Out of Scope

- 不改任何产品代码（`frontend-pc/**`、`frontend-mobile/**`、`backend/**`）。
- 不实现/恢复 地图、资产流转 Timeline、影子用户标识、租转售进度条、电子证书签发、统计大屏路由（另立需求 Issue）。
- 不改 `docs/spec/features.md`（本单只在 §7 表前写明两表关系，不改其内容）。
- 不改 #3018 已冻结面：§3.3/§3.6–§3.9/§4.1/§4.2/§4.3 的 fence 与说明行、`scripts/check-doc-paths-3018.sh`、`docs/evidence/3018/**`。
- 不改 `ui.md` 其它章节（§1–§6）与 `README.md`、`docs/archive/**`、历史报告。
- 不跑全量 `npm run build` / `go test`（纯文档 + 只读判据）。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 评审/排期据 §7 认为「全网资产地图/Timeline/影子用户标识/租转售进度」已交付 | 看 §7 覆盖率表 | 表是 v2.0 设计稿时期的乐观快照，从无 as-built 核对 | 无「文档主张 ↔ 代码」判据 | §4.1 组件清单（#3018 已修）、fence 首行路径（#3018） | 文档层 | 父提交 16 行无依据 → HEAD 0 行无依据 | R1/R2 判据 + 依据列 |
| 同一条能力在 `features.md` 与 §7 用不同口径表达 | 两处各自维护 | 未定义「能力面 vs 功能清单」关系 | 无口径一致性断言 | `ui.md:5` 覆盖度、`features.md` 16 行 | 文档层 | D6 写入 §7 表前 | R1 表前说明断言（人工）+ Decision Lock |
| 为了转绿把「未实现」行直接删掉 | 想让表变好看 | 无行数护栏 | 无 `COVERAGE_ROWS` 下限 | 任何表格类文档 | 判据层 | `COVERAGE_ROWS=16` | D7 |
| 写个存在路径但继续标 100% | 想快速转绿 | 依据与覆盖率无耦合校验 | 无 ⇔ 关系断言 | 其它覆盖率表 | 判据层 | `COVERAGE_RATE_BASIS_MISMATCH>0` 判红 | D2 |
| 顺手把地图/Timeline 实现掉「让文档变真」 | 看到缺失就动手 | 把文档修正误当功能实现 | 无范围守卫 | §3.6–§3.9（#3018） | 范围层 | Out of Scope + `missing:` 标记 | D4 |

### 12. Files（变更文件清单）

- `docs/spec/ui/ui.md`
- `scripts/check-coverage-table-3021.sh`
- `docs/evidence/3021/R1-table-shape.txt`
- `docs/evidence/3021/R2-basis-paths.txt`
- `docs/evidence/3021/R3-baseline-red.txt`
- `docs/evidence/3021/pre-ready-3021.json`
- `docs/evidence/3021/evidence.json`
- `docs/evidence/3021/plan.md`
- `docs/evidence/3021/work-summary.md`
- `docs/evidence/3021/changed-files.txt`

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §7 表前 | 无口径说明，与 `features.md` 关系不明 | 新增 2 行：本表行 = 能力面（含替代实现）；`features.md` 16 行 = 功能清单 | 防止两表口径再次混用（#3018 D6/D7 根因） |
| `docs/spec/ui/ui.md` §7 表体 | 5 列 × 16 行；逐行 `✅/100%`，其中至少 6 行与 as-built 相反，且无任何依据列 | 增加 `依据` 列（`evidence:`/`partial:`/`missing:#N`/`missing:unfiled`）；16 行逐行核对后填写；6 条已知不成立行降级（租转售、个人中心-收藏、财务结算-佣金、资产审计、管理增强、影子用户标识） | 该表被当作「已交付」验收依据；无依据的 100% 会直接导致漏排需求 |
| `docs/spec/ui/ui.md` §7 表尾 | 「总体覆盖率: 已实现 15/16 项；未实现 1 项：白标化」 | 改为三类计数（`evidence` / `partial` / `missing` 之和 = 16）+ 口径定义 | 旧结论与行统计不符 |

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 本单为**纯文档 + 只读判据**：不跑 `npm run build` / `build:weapp` / `go test`；全量回归由批次波次（#2450，`type:batch`）承担。
> 若 #2450 在 `/work` 前关闭 → 显式记录理由或改跑全量 gate，不静默跳过。

### Workload

- Size: M
- Basis: 2 个实现面文件（`docs/spec/ui/ui.md` §7 表前/表体/表尾；新增 `scripts/check-coverage-table-3021.sh` r1–r3）+ 4 条证据行（R1–R3 + pre-ready）；无产品代码、无 migration、无 API/DB 契约变更、无外部依赖
- Confidence: medium（6 行不成立已逐条实测；其余 9 行需实施时逐行核对并裁决，存在个别行从「待核」转为 `partial:` 的可能）

*Model: DeepSeek V4.1 Flash 1017*

