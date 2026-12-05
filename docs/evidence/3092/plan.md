## Accepted Plan (Rev 2)

Issue: #3092 — [Sub-task of #2778] P2-B4 顾客可见英文 message：public 家族残留（settings / common sites / 维修师傅，9 条）
Checks-Index: v1

> **Architect 裁定摘要（只读核对：`origin/develop` @ `9bc62c133`）**
>
> 1. **范围按路由唯一权威重算，正文的 9 处 / 8 串经实测成立**：`backend/main.go` 注册行逐个核对后，本单只改 5 个**顾客可直连**函数（`GetPublicSetting`、`GetNearbySites`、`GetSiteDetail`、`TechProfile.PublicList`、`TechProfile.PublicGet`）里的 9 个 ASCII 站点；同文件其余分支（admin/staff）一律不动（负例钉死）。
> 2. **本单的 3 个文件在 `docs/ops/ascii-message-scope.md` §2 冻结清单内**：`site.go`（15/22）、`technician_profile.go`（23/28）被登记为「P2 之外，冻结」。本单是**按路由枚举扩围**的补充批次（父单 #2778 Owner 决策 P2 的延伸，由 #3091 的 Architect 拆出），因此计划**必须**在 §2 追加冻结口径注释 + 新增 §4 补充批次登记，避免「静默扩围」（R5 钉死：§2 的 15 行数字零改动，只加注释/新节）。
> 3. **`scripts/verify-2827.sh r5` 的冻结清单核对在本单之前就已经是红的（pre-existing）**，与本单无关：r5 断言 `FROZEN_RECALC_UNIQUE=246` / `FROZEN_RECALC_OCC=345`，但 `row_r5()` 调 `scan_rows ""` → `ASCII_SCAN_ROOT` 为空 → 扫描器回落 **HEAD**；在 `9bc62c133` 上按同一 15 文件重算实测 **231 unique / 327 occ**（`user_staff` 46→44、`repair_request` 49→45、`instrument_media` 34→33、`technician_profile` 23→20、`quote` 13→12、`repair_admin` 12→9、`client_error` 4→3）。该时间耦合缺陷**不在本单修**（改验收工具需独立 Issue）→ 已登记 **#3093**，本单 R5 只把「修前已红」与「本批只减少本单 5 个键」钉成事实行。
> 4. **两条 5xx 拼接必须拆成「固定中文 + 日志」**：`"failed to query nearby sites: " + err.Error()`（`site.go:104`）与 `"failed to get site: " + err.Error()`（`site.go:154`）若译成「中文前缀 + `err.Error()`」会新增表达式基线键，`scan-ascii-messages.sh --check` 直接判红（`docs/spec/api/api.md` §1.3：5xx 文案必须是固定字面量，禁止拼接 `err.Error()`）→ 改为固定文案 + `log.Printf` 记录原始错误。
> 5. **前端零改动**：8 个旧串里只有 2 个是两端 `ERROR_MESSAGE_MAP` 的 L1 键，且本单之后**仍有**其它发射方（`setting key is required` → `settings.go:21/80/129` 的 admin/staff 分支；`site not found` → `site.go:693/848/892/1007` 与 `user_staff.go:345/1567`）→ **保留键**；其余 6 串本来就不在两端映射表里 → 无键可删。因此本单 `FRONTEND_FILES_CHANGED=0`。
> 6. **新中文文案对 2 个 L1 键逐字等于映射值**（`缺少配置项标识`、`未找到网点`），顾客可见文本零变化（中文走 L2 直通）。

### Rev 2 变更说明（2026-12-05，Architect）

**触发**：`/own 3092` 的 fixreview 在 `origin/develop@88a77da8f` 上重跑证据时，R1 与 R5 各出现 1 条**与本单实现无关**的红（详见 `#3092` 的 owner-drive 交接评论）。Rev 2 **只修「验收度量口径」**：不改范围、不改实现、不改任何期望数值、不改 `Files`。

#### 变更 1：R5 `AT_HEAD` 绝对值 → `AT_BATCH` 批次口径（消除时间耦合）

- **旧**：`FROZEN_*_AT_HEAD` 取**工作树**（= `origin/develop` + 本单），把同父单 `#2778` 兄弟批次（#2797 / #2798 / #3089 / #3090 / #3091）在 trunk 上的**合法消减**算进本单 → 实测 222/314 vs 合同 226/319，**永久不可达**。
- **新**：`FROZEN_UNIQUE_AT_BATCH` / `FROZEN_OCC_AT_BATCH` 的测量树 = **`BASE_REF`（`first-fix^`）的 15 个冻结文件 ⊕ 本单 3 个批内文件取分支版本**；期望值仍为 **226 / 319**（= 231−5 / 327−8），与负例「本批减少的冻结键不止本单 5 个」一一对应。
- **观测行（不进合同）**：`FROZEN_UNIQUE_AT_WORKTREE` / `FROZEN_OCC_AT_WORKTREE` 记录裸工作树读数，把 trunk 漂移**可视化**而非判红。
- **前置事实（已实测）**：`git diff 9bc62c133..88a77da8f -- backend/handlers/settings.go backend/handlers/site.go backend/handlers/technician_profile.go` 为空 → trunk 未触碰这 3 个文件，批次口径读数唯一无歧义。
- **同类先例**：`#3093`（把 `verify-2827.sh r5` 的冻结计数 pin 到固定提交，消除同一类漂移）。

#### 变更 2：R1 新增键 → 归因口径（trunk 既有红不再算本单违约）

- **旧**：`ASCII_NEW_KEY=0` + `SCAN_CHECK_EXIT=0` 以**全仓** `--check` 为准 → trunk 一红（如 `#2849` 未登记基线导致 trunk 侧 3 条既有 `NEW`）本单即不可收口。
- **新**：`BRANCH_ONLY_NEW_ASCII=0`（断言）—— 本分支新增 = 全仓 `NEW` − trunk `NEW`；`SCAN_CHECK_EXIT` 明确为**归因后退出码**（仅存在 trunk 既有 NEW 时为 0）。
- **观测行（不进合同）**：`TRUNK_NEW_ASCII` / `WORKTREE_NEW_ASCII` 记录实测值。
- trunk 侧缺行由独立单 `#3121` 修复（baseline-only 3 行）；**本单不得向基线新增任何行**（R4 的 `BASELINE_ADDED_ROWS=0` 不变）。

> **未改动**：R1–R5 行数、`Files` 清单、R2/R3/R4 的全部 token 与期望值、`CUSTOMER_SITES_*` / `BASELINE_*` / `L1_*` 口径；`Workload` 仍为 `M`（仅度量口径 + 1 处 token 更名）。

### 0. 现状判定（逐条，只读核对 `9bc62c133`）

**A. 路由归属（唯一权威 = `backend/main.go` 注册行）**

| handler | 注册（方法 路径） | 组 / 中间件 | 顾客可达 | 判定 |
|---|---|---|---|---|
| `GetPublicSetting` | `GET /api/public/settings/:key`（`main.go:283`） | `publicGroup`（`NoCache`，无鉴权） | 是 | 本单改（1 处） |
| `GetNearbySites` | `GET /api/common/sites/nearby`（`main.go:820`） | `userOptionalAuth`（`OptionalIAMInterceptor`） | 是 | 本单改（2 处） |
| `GetSiteDetail` | `GET /api/common/sites/:id`（`main.go:827`） | `userOptionalAuth` | 是 | 本单改（3 处） |
| `TechnicianProfileHandler.PublicList` | `GET /api/common/repair-technicians`（`main.go:823`） | `userOptionalAuth` | 是 | 本单改（1 处） |
| `TechnicianProfileHandler.PublicGet` | `GET /api/common/repair-technicians/:id`（`main.go:824`） | `userOptionalAuth` | 是 | 本单改（2 处） |
| `GetSetting` | `GET /api/settings/:key`（`main.go:948`） | `authRequired` | 否（staff） | 不动 |
| `UpsertSetting` | `PUT /api/settings/:key`（`main.go:949`） | `authRequired` + `RequireSysPerm(tenant:update)` | 否（staff） | 不动 |
| `UpsertGlobalSetting` | `PUT /api/admin/content/:key`（`main.go:950`） | `authRequired` | 否（staff） | 不动 |
| `ListSites` | `GET /api/common/sites`（`main.go:557`） | `siteRequired`（`ExplicitTenantScope`） | 否（staff） | 不动 |
| `CreateSite` / `UpdateSite` / `DeleteSite` | `POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`、`DELETE /api/merchant/sites/:id`（`main.go:558-560`） | `siteRequired` + `RequireSysPerm` | 否（staff） | 不动 |
| `GetSiteTree` | `GET /api/sites/tree`（`main.go:561`） | `siteRequired` | 否（staff） | 不动 |
| `TechnicianProfileHandler.List/Create/Update/SetStatus/UploadPhoto` | `GET /api/technician-profiles`、`POST /api/technician-profiles`、`PUT /api/technician-profiles/:id`、`PUT /api/technician-profiles/:id/status`、`POST /api/technician-profiles/:id/photo`（`main.go:462-467`） | `authRequired` + `RequireCusPerm(instrument:*)` | 否（staff） | 不动 |
| `TechnicianProfileHandler.ActiveSessionCount` | `GET /api/common/repair-technicians/active-session-count`（`main.go:826`） | `userOptionalAuth`（handler 内要求登录） | 登录后任意角色 | 不动（见 D6） |

**B. ASCII 站点清单（口径 = `scripts/scan-ascii-messages.sh`：`"message": "<literal>"` 且整串不含 CJK；逐函数按 `^func ` 归属）**

| 文件 | 修前 ASCII（unique / occ） | 本单改（处） | 修后 ASCII（unique / occ） |
|---|---:|---:|---:|
| `backend/handlers/settings.go` | 1 / 4 | 1 | 1 / 3 |
| `backend/handlers/site.go` | 15 / 22 | 5 | 13 / 17 |
| `backend/handlers/technician_profile.go` | 20 / 25 | 3 | 18 / 22 |
| **合计** | **36 / 51** | **9** | **32 / 42** |

本单改的 9 个站点（函数 ↔ 行 ↔ 次数）：`GetPublicSetting`（`settings.go:53`，1）；`GetNearbySites`（`site.go:84`、`:104`，各 1）；`GetSiteDetail`（`site.go:136`、`:148`、`:154`，各 1）；`PublicList`（`technician_profile.go:365`，1）；`PublicGet`（`technician_profile.go:413`、`:417`，各 1）。

**C. 目标文案（`code` / HTTP 状态 / 分支顺序 / 判定条件 / `data` 零改动）**

| # | 位置 | code / HTTP | 旧（ASCII） | 新（中文） | 依据 |
|---|---|---|---|---|---|
| 1 | `settings.go:53` | 40001 / 400 | `setting key is required` | `缺少配置项标识` | 与两端 L1 值逐字一致（PC `errorMessages.js:71`、mobile `:68`）→ 顾客可见文本不变 |
| 2 | `site.go:84` | 40002 / 400 | `lat and lng are required` | `缺少位置信息` | 400 族服务校验文案须为中文业务原因（`api.md` §1.3 #2639） |
| 3 | `site.go:104` | 50000 / 500 | `"failed to query nearby sites: " + err.Error()` | `获取附近网点失败` + `log.Printf("[GetNearbySites] query failed: %v", err)` | 5xx 固定字面量 + 诊断入日志（`api.md` §1.3 #2560/#2497） |
| 4 | `site.go:136` | 40002 / 400 | `site id is required` | `缺少网点信息` | 同 #2；不点名 JSON 字段 |
| 5 | `site.go:148` | 40400 / 404 | `site not found` | `未找到网点` | 与两端 L1 值逐字一致（PC `:63`、mobile `:60`）→ 顾客可见文本不变 |
| 6 | `site.go:154` | 50000 / 500 | `"failed to get site: " + err.Error()` | `获取网点信息失败` + `log.Printf("[GetSiteDetail] query failed: %v", err)` | 同 #3 |
| 7 | `technician_profile.go:365` | 50000 / 500 | `failed to list technicians` | `加载维修师傅列表失败` | 固定中文文案；该函数已有 `log.Printf("[TechnicianProfile.PublicList] query failed: %v", err)`（`:364`），不新增日志 |
| 8 | `technician_profile.go:413` | 40400 / 404 | `technician not found` | `未找到维修师傅` | 403/404 业务分支文案须为中文（`api.md` §1.3 #2771） |
| 9 | `technician_profile.go:417` | 40400 / 404 | `technician not found` | `未找到维修师傅` | 同 #8（同函数第二处，`user_id` 有档案但条件不满足） |

**D. 基线现状（`docs/ops/ascii-message-baseline.txt`）**：本单涉及 8 行 —— `settings.go → setting key is required 4`；`site.go → lat and lng are required 1`、`failed to query nearby sites:  1`、`site id is required 3`、`site not found 5`、`failed to get site:  1`；`technician_profile.go → failed to list technicians 1`、`technician not found 2`。修后：**删 5 行**（`lat and lng are required`、`failed to query nearby sites: `、`failed to get site: `、`failed to list technicians`、`technician not found`）+ **改 3 行计数**（`setting key is required` 4→3、`site id is required` 3→2、`site not found` 5→4）。基线全仓 `--check` 修前读数：`NEW=0`、`NEW_EXPR=0`、`NEW_ASCII=0`、`PARSE_ERROR=0`、`REMOVED=37`（37 为历史 stale 键，与本单无关）。

**E. L1 映射键逐条判定（两端 `ERROR_MESSAGE_MAP`）**

| 旧串 | 在两端映射表？ | 本单后仍有发射方？ | 处理 |
|---|---|---|---|
| `setting key is required` | 是（PC `:71`、mobile `:68`） | 是（`settings.go:21` `GetSetting`、`:80` `UpsertGlobalSetting`、`:129` `UpsertSetting`） | **保留键** |
| `site not found` | 是（PC `:63`、mobile `:60`） | 是（`site.go:693` `UpdateSite`、`:848` `UpdateSite`、`:892` `DeleteSite`、`:1007` `DeleteSite`、`user_staff.go:345`、`:1567`） | **保留键** |
| `lat and lng are required` | 否 | 否（全仓唯一） | 无键可删（no-op） |
| `failed to query nearby sites: ` | 否 | 否（唯一） | 无键可删（no-op） |
| `site id is required` | 否 | 是（`site.go:657` `UpdateSite`、`:878` `DeleteSite`，staff） | 无键可删（no-op） |
| `failed to get site: ` | 否 | 否（唯一） | 无键可删（no-op） |
| `failed to list technicians` | 否 | 否（唯一） | 无键可删（no-op） |
| `technician not found` | 否 | 否（仅 `PublicGet` 两处） | 无键可删（no-op） |

→ 结论：**前端两端映射表零改动**（`L1_KEYS_KEPT=2`、`L1_KEYS_ABSENT=6`、`FRONTEND_FILES_CHANGED=0`），Issue 正文步骤 4 的「其余文案若已无发射方 → 同步删除两端键」在本单是空操作（这些键从未登记）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 路由唯一权威 | `backend/main.go` 注册行（§0.A 逐行核对）；`bash scripts/api-endpoint-check.sh --check <本计划>` 必须 `UNKNOWN=0` 且 `TOTAL>0` |
| 文案扫描唯一权威 | `scripts/scan-ascii-messages.sh`（`--report` / `--check` / `--update-baseline` / `--self-test`），根 = `backend/handlers` + `backend/middleware`（排除 `*_test.go`），CJK 判定 `U+4E00..U+9FFF` |
| 修前全仓读数（`9bc62c133`） | `CURRENT_TOTAL=1017`、`CURRENT_ROWS=723`、`BASELINE_ROWS=760`、`NEW=0`、`REMOVED=37`、`EXPR_TOTAL=47`、`EXPR_KEYS=24`、`NEW_EXPR=0`、`NEW_ASCII=0`、`PARSE_ERROR=0` → `--check` exit 0 |
| 三文件修前 ASCII 计数（权威扫描器复算） | `settings.go` 1 unique / 4 occ；`site.go` 15 unique / 22 occ；`technician_profile.go` 20 unique / 25 occ → 合计 36 unique / 51 occ（§0.B） |
| 表达式基线 | `docs/ops/ascii-message-expr-baseline.txt` 中**没有**这 3 个文件的任何行：`site.go:104` 与 `:154` 属「ASCII 前缀 + `err.Error()`」拼接，按扫描器 D2 只计入字面量基线 |
| 差异核对（Input Truth vs Issue 正文） | 正文 9 处 / 8 唯一串与实测一致；正文未列 `site.go` 的同文件 admin/staff 17 处（`:330/:343/:550/:559/:598/:657/:693/:699/:718/:743/:840/:848/:878/:892/:898/:1007/:1139`）与 `technician_profile.go` 的 22 处 admin/staff 站点 → 本单按正文「不得顺手扩到同文件其它分支」排除（负例钉死）。`docs/ops/ascii-message-scope.md` §1.1 给 `settings.go` 的 6/10 是 #2827 时点值（含后来由 #2881 收口为 `bindmsg` 的手写绑定分支），当前实测为 1/4 |
| 既有测试断言 | 全仓 `grep -rn` 8 个旧串于 `backend/**/*_test.go` = **0 命中** → 无既有断言需要翻转；新增测试断言新中文 |
| 冻结清单双口径 | `docs/ops/ascii-message-scope.md` §2 冻结本单 3 个文件中的 2 个（`site.go` 15/22、`technician_profile.go` 23/28），`settings.go` 属 §1.1 的 P2-4 批次（6/10）→ §2 追加注释 + 新增 §4 补充批次登记（R5 钉死「§2 数字零改动」） |
| `verify-2827.sh r5` 现状 | **修前即红（pre-existing）**：r5 的 `scan_rows ""` 扫 HEAD，实测 231/327 ≠ 断言的 246/345（§0 摘要 3）；本单不修验收工具 → #3093 |
| 文档平价闸 | `bash scripts/check-api-doc-messages.sh`（默认 `--prefix user,orders,public,auth,wx`）：`--prefix public` 读数为 `SCOPE_ENDPOINTS=6`、`SCOPE_EXAMPLES=0`、`VIOLATION=0`；`docs/spec/api/api.md` §4.2/§4.3（`/api/common/sites*`）只有成功示例、无错误 `message` 示例；`/api/common/*` 不在平价闸前缀族 → **本单不改 api.md**（无 `[Core Update Required]`） |
| 损坏输入拒绝 | ① 归因后 `BRANCH_ONLY_NEW_ASCII>0`（本分支新增的 ASCII 键）或 `NEW_EXPR>0` → 把英文搬到了别处，R1 判 FAIL（**纯 trunk 既有 NEW 不计入本单**，只记 `TRUNK_NEW_ASCII` 观测行）；② 基线 diff 命中 3 个文件以外的行 → R4 的 `BASELINE_UNRELATED_ROWS_CHANGED` 非 0 判 FAIL；③ 中文文案与 L1 值不等（如写成「配置项标识不能为空」）→ R4 的 `L1_KEYS_KEPT` 仍为 2 但 R2 用响应断言判 FAIL；④ `PARSE_ERROR>0` 一律判 FAIL（不得当 0） |
| 工具盲区（逐条登记） | ① 扫描器只匹配字面量/已知拼接形态，`fmt.Sprintf` 与变量形态不计数 → 本单 9 处全部是字面量或 ASCII 前缀拼接，无盲区遗漏；② 扫描器不做「函数 → 路由」归属，故 §0.A 由人工逐行核对 `main.go`，并用「批外 ASCII 站点数不变」反向钉死；③ 注释块内同形文本可能被计入（不新增解析器）；④ 只扫 `backend/handlers` + `backend/middleware` |
| 轻/重边界 | analyze/review 只读（`gh` / `git` / `grep` / 扫描器 / `plan-lint`）；`go build` / `go test` 属 work 阶段，经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令） |
| checks 选择器输出 | `bash scripts/select-checks.sh --tags "code:go,subtask,api-contract" --files "backend/handlers/settings.go backend/handlers/site.go backend/handlers/technician_profile.go frontend-pc/src/services/errorMessages.js frontend-mobile/src/services/errorMessages.js" --list` → `light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`contract-check` + `WARN:CHECK_UNKNOWN_TAG subtask` / `WARN:CHECK_CAP dropped=…`；`evidence.json` 的 `checks_applied` 必须记录实际读取的模块 basename（含 baseline 三件） |

### 2. 语义变更：被翻转 / 保持的既有断言

**翻转：无。** 全仓 `*_test.go` 无任何用例断言本单 8 个旧串（`grep -rn` 0 命中）；新增测试断言的是新中文，属新增而非翻转。

**保持（必须在证据中反向证明未变）**

| # | 断言 / 事实 | 保持值 | 理由 |
|---|---|---|---|
| K1 | 全部 HTTP 状态与业务 `code` 三元组 | 原值（40001/400、40002/400、40400/404、50000/500） | 只改 `message` 字面量（D3） |
| K2 | 同文件 admin/staff 分支的 ASCII 站点 | `settings.go` 3 occ、`site.go` 17 occ（含 `site id is required` 2、`site not found` 4）、`technician_profile.go` 22 occ | 正文「不得顺手扩到同文件其它分支」（D2） |
| K3 | 两端 `ERROR_MESSAGE_MAP` 全部键 | 原值（含 2 个 L1 键仍在） | 键仍被批外 emitter 使用（§0.E / D1） |
| K4 | `docs/ops/ascii-message-baseline.txt` 中 3 个文件以外的行 | 原值 | 行为级 scoped 编辑（D4） |
| K5 | `docs/ops/ascii-message-scope.md` §2 冻结表 15 行数字 | 原值 | 该表是「#2827 fix commit 时点快照」，本单只加注释/新节（D7） |
| K6 | `backend/main.go` 路由注册 | 原值 | 不改路由/中间件（D3） |

### 3. 变更点（逐项，含验证方式）

- **B1 顾客可达分支文案中文化（`backend/handlers/settings.go`）**：`:53` 改为 `缺少配置项标识`。验证：R1（`SETTINGS_ASCII_AFTER=3`）、R2（case 7）。
- **B2 顾客可达分支文案中文化 + 两条 5xx 拆日志（`backend/handlers/site.go`）**：`:84`→`缺少位置信息`；`:104`→`获取附近网点失败` + `log.Printf("[GetNearbySites] query failed: %v", err)`；`:136`→`缺少网点信息`；`:148`→`未找到网点`；`:154`→`获取网点信息失败` + `log.Printf("[GetSiteDetail] query failed: %v", err)`（`log` 已在该文件 import，无新 import）。验证：R1（`SITE_ASCII_AFTER=17`、`EXPR_NEW_KEY=0`）、R2（case 1–5）、R3。
- **B3 顾客可达分支文案中文化（`backend/handlers/technician_profile.go`）**：`:365`→`加载维修师傅列表失败`（该函数 `:364` 已有 `log.Printf`，不新增）；`:413`/`:417`→`未找到维修师傅`。验证：R1（`TECH_ASCII_AFTER=22`）、R2（case 6）。
- **B4 新增定向测试（`backend/handlers/public_msgs_3092_test.go`）**：`TestPublicMsgs3092`，8 个子用例，走真实测试库（`testfixtures.SetupTestDB`，`TUNELOOP_TEST_ALLOW_SKIP` 未设置时 DB 不可用即**硬失败**，禁 skip）：

  | # | 入口 | fixture（精确输入） | 断言 |
  |---|---|---|---|
  | 1 | `GET /api/common/sites/nearby` | query 只有 `lng=116.4` | 400 + `40002` + `缺少位置信息` |
  | 2 | `GET /api/common/sites/nearby` | query 只有 `lat=39.9` | 400 + `40002` + `缺少位置信息` |
  | 3 | `GET /api/common/sites/:id` | `id=00000000-0000-4000-8000-000000000001`（合法 UUID、不存在） | 404 + `40400` + `未找到网点` |
  | 4 | `GET /api/common/sites/:id` | `id=not-a-uuid`（`sites.id` 是 `type:uuid` → PG 报错走非 ErrRecordNotFound 分支） | 500 + `50000` + `获取网点信息失败`（运行时覆盖 `failed to get site` 那条 5xx） |
  | 5 | `GET /api/common/sites/` | 空路径参数（gin `:id` 不匹配空段，实际 301/404） | 状态码 ≠ 200 且响应体不含 `缺少网点信息`（证明 `site id is required` 分支在顾客入口不可达） |
  | 6 | `GET /api/common/repair-technicians/:id` | `id=00000000-0000-4000-8000-000000000002`（不存在） | 404 + `40400` + `未找到维修师傅` |
  | 7 | `GET /api/public/settings/:key` 的**空尾段变体**（请求路径 = 前缀加单个 `/`，gin `:key` 不匹配空段） | 状态码 ≠ 200 且响应体不含 `缺少配置项标识`（证明空 key 分支不可达） |
  | 8 | case 1–7 的响应汇总（负例） | 同上 | 7 个响应体不含任一旧 ASCII 串（8 串全查）；且所有出现的 `message` 均含 CJK |

  > `GetNearbySites` 的 5xx 分支（`:104`）与 `PublicList` 的 5xx 分支（`:365`）无法在共享测试库上确定性触发（查询为参数化 `db.Raw`，无注入面；`PublicList` 仅 JOIN 失败才报错）→ 这两处用**静态断言**（`证据类型: static`）：函数体内存在固定中文字面量、且不含 `+ err.Error()` 拼接（见 `## Evidence Types`）。空 key / 空 id 两分支同属 `static`（不可达），但测试用 case 5/7 的行为断言做二次证明。
- **B5 基线行为级同步（`docs/ops/ascii-message-baseline.txt`）**：按 §0.D 删 5 行、改 3 行计数；**不跑全仓 `--update-baseline`**（会顺带删除 37 条历史 stale 键，破坏已关闭 #2827 的 `verify-2827.sh r4` 契约 `EXEMPT_ROWS_PRESENT=9`；同族先例 #2797 / #3090 均为 scoped 删除）。验证：R4。
- **B6 冻结清单注释（`docs/ops/ascii-message-scope.md`）**：§2 表格后追加注释（冻结口径不变 + 本单已收口哪些顾客可直连分支 + 指向 #3093），新增 §4「补充批次（P2-B4 #3092）路由枚举扩围」小节；**§2 的 15 行数字与合计行一字不改**。验证：R5。
- **B7 证据执行器（`scripts/verify-3092.sh`）**：`source scripts/verify-lib.sh`，`r1..r5` 各产出一份 artifact（首行 `verify_lib_provenance 3092`、末行由 `verify_lib_finish 3092` 对账输出）；重命令（`go build` / `go test`）经 `scripts/heavy-run.sh`。验证：R1–R5 的 command 列。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 顾客可达 9 站点 ASCII 归零、批外站点不变、闸门不新增 | `backend/handlers/settings.go`、`backend/handlers/site.go`、`backend/handlers/technician_profile.go`、`scripts/verify-3092.sh` | `bash scripts/verify-3092.sh r1` | 修后 HEAD（`FIX_REF` 修复提交）+ 已提交基线 | 后端 | 修前 3 文件 51 occ / 36 unique → 修后 42 occ / 32 unique；9 个批内站点归零；`OUT_OF_SCOPE_UNCHANGED=1`（批外站点逐行相等）；扫描器**归因** `--check` exit 0（`BRANCH_ONLY_NEW_ASCII=0` = 全仓 `NEW` − trunk `NEW`；`EXPR_NEW_KEY=0`、`PARSE_ERROR_COUNT=0`）；trunk 既有 `NEW` 仅记 `TRUNK_NEW_ASCII` 观测行；`--self-test` exit 0 | R1（`docs/evidence/3092/R1-scan.txt`） |
| R2 定向运行时断言（8 子用例，含 2 个不可达分支行为断言 + 1 条 5xx 运行时） | `backend/handlers/public_msgs_3092_test.go`、`backend/handlers/settings.go`、`backend/handlers/site.go`、`backend/handlers/technician_profile.go` | `bash scripts/verify-3092.sh r2` | 修后 HEAD + 真实测试库；顾客上下文（`MakeCustomer("", …)`，`tid`/`oid` 空） | 后端：`GET /api/common/sites/nearby`、`GET /api/common/sites/:id`、`GET /api/common/repair-technicians/:id`、`GET /api/public/settings/:key` | `CASES_PASSED=8`、`CASES_FAILED=0`、`DB_UNAVAILABLE_SKIPS=0`、`GO_TEST_EXIT=0`；每例同时断言 `code`+HTTP+新中文三元组 | R2（`docs/evidence/3092/R2-tests.txt`） |
| R3 构建与编译冒烟 | `backend/handlers/settings.go`、`backend/handlers/site.go`、`backend/handlers/technician_profile.go` | `bash scripts/verify-3092.sh r3` | 修后干净工作树（经 `heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3（`docs/evidence/3092/R3-build.txt`） |
| R4 基线只删不增 + 2 个 L1 键保留 + 前端零改动 | `docs/ops/ascii-message-baseline.txt`、`scripts/verify-3092.sh` | `bash scripts/verify-3092.sh r4` | 修前基线（`FIX_REF^`）vs 修后基线；两端映射表只读核对 | 仓库 | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=5`、`BASELINE_COUNT_DECREMENTS=3`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_SETTINGS_KEY_COUNT=3`、`BASELINE_SITE_ID_COUNT=2`、`BASELINE_SITE_NOT_FOUND_COUNT=4`、`L1_KEYS_KEPT=2`、`L1_KEYS_ABSENT=6`、`FRONTEND_FILES_CHANGED=0` | R4（`docs/evidence/3092/R4-baseline-l1.txt`） |
| R5 冻结清单文档口径 + api.md 平价未回归 + `verify-2827` 时间耦合事实登记 | `docs/ops/ascii-message-scope.md`、`scripts/verify-3092.sh` | `bash scripts/verify-3092.sh r5` | 批次口径（`FIX_REF^` 的 15 个冻结文件 ⊕ 本单 3 个批内文件取分支版本）+ 裸工作树观测行；`docs/spec/api/api.md` 只读 | 仓库（静态） | `SCOPE_DOC_FROZEN_ROWS=15`、`SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15`、`SCOPE_DOC_B4_SECTION=1`、`SCOPE_DOC_SITE_NOTE=1`、`SCOPE_DOC_TECH_NOTE=1`、`API_DOC_VIOLATIONS=0`、`DOC_PARITY_EXIT=0`、`FROZEN_UNIQUE_AT_PARENT=231`、`FROZEN_OCC_AT_PARENT=327`、`FROZEN_UNIQUE_AT_BATCH=226`、`FROZEN_OCC_AT_BATCH=319` | R5（`docs/evidence/3092/R5-doc-consistency.txt`） |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修前树 = `git show <first-fix>^:backend/handlers/<file>`（3 个文件）；修后 = 工作树同名文件；基线 = 已提交版本 | `bash scripts/verify-3092.sh r1` | `docs/evidence/3092/R1-scan.txt` | 首行 provenance；`BATCH_FILES=3`、`CUSTOMER_SITES_BEFORE=9`、`CUSTOMER_SITES_AFTER=0`、`BEFORE_TOTAL_ASCII=51`、`AFTER_TOTAL_ASCII=42`、`SETTINGS_ASCII_AFTER=3`、`SITE_ASCII_AFTER=17`、`TECH_ASCII_AFTER=22`、`OUT_OF_SCOPE_UNCHANGED=1`、`BRANCH_ONLY_NEW_ASCII=0`、`EXPR_NEW_KEY=0`、`PARSE_ERROR_COUNT=0`、`SCAN_CHECK_EXIT=0`、`SELF_TEST_EXIT=0`；末行 `RESULT: PASS` | 漏改任一顾客可达站点 → `CUSTOMER_SITES_AFTER` 大于 0；顺手改 staff 分支 → `OUT_OF_SCOPE_UNCHANGED` 为 0 且 `SITE_ASCII_AFTER`/`TECH_ASCII_AFTER` 小于期望；把 5xx 译成「中文前缀 + `err.Error()`」→ `EXPR_NEW_KEY` 大于 0；把英文挪到 `data`/变量形态 → `BRANCH_ONLY_NEW_ASCII` 大于 0；未跑扫描 → `SCAN_CHECK_EXIT` 非 0 |
| R2 | 真实测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB` 可覆盖；不可达硬失败，禁 skip）；不存在 UUID = `…-000000000001/2`；`id=not-a-uuid`；顾客上下文 `MakeCustomer("", "cust-3092")` | `bash scripts/verify-3092.sh r2` | `docs/evidence/3092/R2-tests.txt` | `CASES_PASSED=8`、`CASES_FAILED=0`、`DB_UNAVAILABLE_SKIPS=0`、`GO_TEST_EXIT=0`；产物含 8 条 `--- PASS: TestPublicMsgs3092/…`，且断言对象是响应三元组（`code`+HTTP+`message`） | 任一文案仍为英文 → 对应用例 FAIL（`CASES_FAILED` 非 0）；改 `code`/HTTP → 对应用例 FAIL；DB 不可用却 skip → `CASES_PASSED` 小于 8 或 `DB_UNAVAILABLE_SKIPS` 非 0；把空参数分支判据写成恒真（例如只断言「响应存在」）→ case 5/7 无法区分，runner 的 `CASES_PASSED` 少 1 |
| R3 | 修后干净工作树（`dirty=false`） | `bash scripts/verify-3092.sh r3` | `docs/evidence/3092/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`；末行 `RESULT: PASS` | 编译失败 → 非 0；产物出现无 `-run` 的全量套件行 → P20 判红 |
| R4 | 修前基线 `git show <first-fix>^:docs/ops/ascii-message-baseline.txt`；修后工作树基线；两端 `ERROR_MESSAGE_MAP` | `bash scripts/verify-3092.sh r4` | `docs/evidence/3092/R4-baseline-l1.txt` | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=5`、`BASELINE_COUNT_DECREMENTS=3`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_SETTINGS_KEY_COUNT=3`、`BASELINE_SITE_ID_COUNT=2`、`BASELINE_SITE_NOT_FOUND_COUNT=4`、`L1_KEYS_KEPT=2`、`L1_KEYS_ABSENT=6`、`FRONTEND_FILES_CHANGED=0`；末行 `RESULT: PASS` | 只改代码不重写基线 → `BASELINE_REMOVED_ROWS` 小于 5 / `BASELINE_COUNT_DECREMENTS` 小于 3；全仓刷新 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_KEPT` 小于 2；改前端文件 → `FRONTEND_FILES_CHANGED` 非 0；新增 ASCII 文案 → `BASELINE_ADDED_ROWS` 非 0 |
| R5 | 修后工作树的 `docs/ops/ascii-message-scope.md`；`git show <first-fix>^:` 同文件作对照；冻结计数用批次树（`FIX_REF^` 15 文件 ⊕ 本单 3 文件）；`docs/spec/api/api.md` 只读 | `bash scripts/verify-3092.sh r5` | `docs/evidence/3092/R5-doc-consistency.txt` | `SCOPE_DOC_FROZEN_ROWS=15`、`SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15`、`SCOPE_DOC_B4_SECTION=1`、`SCOPE_DOC_SITE_NOTE=1`、`SCOPE_DOC_TECH_NOTE=1`、`API_DOC_VIOLATIONS=0`、`DOC_PARITY_EXIT=0`、`FROZEN_UNIQUE_AT_PARENT=231`、`FROZEN_OCC_AT_PARENT=327`、`FROZEN_UNIQUE_AT_BATCH=226`、`FROZEN_OCC_AT_BATCH=319`；末行 `RESULT: PASS` | 改了 §2 冻结表的数字 → `SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED` 小于 15；忘了登记补充批次 → `SCOPE_DOC_B4_SECTION` 或 `SCOPE_DOC_SITE_NOTE` 为 0；把 api.md 公共段改成与实现不一致的示例 → `API_DOC_VIOLATIONS` 大于 0；本批减少的冻结键不止本单 5 个 → `FROZEN_UNIQUE_AT_BATCH` 小于 226 / `FROZEN_OCC_AT_BATCH` 小于 319 |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3092`）；`dirty=true` 视为证据无效，必须在 fix commit 后的干净树重跑。
- **title/section order**：provenance → 本合同 token 行 → `RESULT: PASS|FAIL`（`verify_lib_finish 3092` 对账）。
- **ID set**：R1 = 14 token、R2 = 4、R3 = 2、R4 = 10、R5 = 11；不得增删。
- **language**：token 名全大写英文，取值非负整数。
- **derived values**：`BEFORE_*` 由 `FIX_REF^` 三文件派生；`AFTER_*` 由权威扫描口径在当前树按 `<file>\t<message>` 行派生；`OUT_OF_SCOPE_UNCHANGED` 由「批外站点行集合修前修后逐行相等」派生；`FROZEN_*` 由 §2 的 15 个冻结文件按同一口径在 `FIX_REF^`（`AT_PARENT`）与**批次树**（`FIX_REF^` 15 文件 ⊕ 本单 3 个批内文件取分支版本，`AT_BATCH`）上重算；裸工作树读数只作 `AT_WORKTREE` 观测行，不进合同；`SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED` 由「§2 表 15 行数字修前修后相等」派生；禁止手填。
- **产物生成顺序**：`verify_lib_finish` 对账**全部**合同行，故首轮推荐 `r1 → r3 → r5 → r4 → r2`，之后再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物未落盘），不得据此跳过。
- **negative**：见 G0 各行 negative 列；`negative_result` 必须写入 `docs/evidence/3092/evidence.json`。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3092.sh r1` | `docs/evidence/3092/R1-scan.txt` | exit 0；首行 provenance；含 `BATCH_FILES=3`、`CUSTOMER_SITES_BEFORE=9`、`CUSTOMER_SITES_AFTER=0`、`BEFORE_TOTAL_ASCII=51`、`AFTER_TOTAL_ASCII=42`、`SETTINGS_ASCII_AFTER=3`、`SITE_ASCII_AFTER=17`、`TECH_ASCII_AFTER=22`、`OUT_OF_SCOPE_UNCHANGED=1`、`BRANCH_ONLY_NEW_ASCII=0`、`EXPR_NEW_KEY=0`、`PARSE_ERROR_COUNT=0`、`SCAN_CHECK_EXIT=0`、`SELF_TEST_EXIT=0`；末行 `RESULT: PASS` | PASS（14 token 全为期望值） | 漏改任一站点 → `CUSTOMER_SITES_AFTER` 大于 0；改到 staff 分支 → `OUT_OF_SCOPE_UNCHANGED` 为 0；中文前缀拼接 → `EXPR_NEW_KEY` 大于 0；英文搬到 `data` → `BRANCH_ONLY_NEW_ASCII` 大于 0 | dev |
| R2 | `bash scripts/verify-3092.sh r2` | `docs/evidence/3092/R2-tests.txt` | exit 0；首行 provenance；含 `CASES_PASSED=8`、`CASES_FAILED=0`、`DB_UNAVAILABLE_SKIPS=0`、`GO_TEST_EXIT=0`；末行 `RESULT: PASS` | PASS（4 token 全为期望值） | 文案仍英文 / 改码 → `CASES_FAILED` 非 0；DB 不可用而 skip → `DB_UNAVAILABLE_SKIPS` 非 0；空参数分支判据恒真 → `CASES_PASSED` 小于 8 | dev |
| R3 | `bash scripts/verify-3092.sh r3` | `docs/evidence/3092/R3-build.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`；末行 `RESULT: PASS` | PASS（2 token 全为期望值） | 编译失败 → 非 0；出现无 `-run` 的全量套件行 → P20 判红 | dev |
| R4 | `bash scripts/verify-3092.sh r4` | `docs/evidence/3092/R4-baseline-l1.txt` | exit 0；首行 provenance；含 `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=5`、`BASELINE_COUNT_DECREMENTS=3`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_SETTINGS_KEY_COUNT=3`、`BASELINE_SITE_ID_COUNT=2`、`BASELINE_SITE_NOT_FOUND_COUNT=4`、`L1_KEYS_KEPT=2`、`L1_KEYS_ABSENT=6`、`FRONTEND_FILES_CHANGED=0`；末行 `RESULT: PASS` | PASS（10 token 全为期望值） | 未重写基线 → `BASELINE_REMOVED_ROWS` 小于 5；全仓刷新 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_KEPT` 小于 2；改前端 → `FRONTEND_FILES_CHANGED` 非 0 | dev |
| R5 | `bash scripts/verify-3092.sh r5` | `docs/evidence/3092/R5-doc-consistency.txt` | exit 0；首行 provenance；含 `SCOPE_DOC_FROZEN_ROWS=15`、`SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=15`、`SCOPE_DOC_B4_SECTION=1`、`SCOPE_DOC_SITE_NOTE=1`、`SCOPE_DOC_TECH_NOTE=1`、`API_DOC_VIOLATIONS=0`、`DOC_PARITY_EXIT=0`、`FROZEN_UNIQUE_AT_PARENT=231`、`FROZEN_OCC_AT_PARENT=327`、`FROZEN_UNIQUE_AT_BATCH=226`、`FROZEN_OCC_AT_BATCH=319`；末行 `RESULT: PASS` | PASS（11 token 全为期望值） | 改 §2 数字 → `SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED` 小于 15；缺补充批次登记 → `SCOPE_DOC_B4_SECTION` 为 0；api.md 示例漂移 → `API_DOC_VIOLATIONS` 大于 0；扩大收口面 → `FROZEN_UNIQUE_AT_BATCH` 小于 226 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3092/R1-scan.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3092/R2-tests.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3092/R3-build.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3092/R4-baseline-l1.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3092/R5-doc-consistency.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |

- `docs/evidence/3092/evidence.json`：`schema_version=1`、`issue=3092`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（记录实际读取的检查模块 basename）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 扫描器前后计数 + `--check` + `--self-test`（源码字符串口径，非 UI 行） |
| R2 | runtime | 真实测试库 + gin 路由 + `httptest`：断言响应 `code`/HTTP/`message` 三元组 |
| R3 | build | `go build ./...` + `go test ./handlers -run '^$'` 编译冒烟 |
| R4 | static | 基线 diff + 两端映射键静态核对（非 UI 行） |
| R5 | static | 冻结清单文档口径 + 文档平价闸 + 冻结计数事实行 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 顾客可达 emitter 中文化；两端 `ERROR_MESSAGE_MAP` 一字不改（2 个 L1 键保留，其余 6 串本就无键） | Architect | 本计划接受即锁定 | 删/改映射键会让 `site.go` 的 staff 分支与 `user_staff.go` 的英文重新外溢到顾客；新中文与 L1 值不一致会让 R2 的响应三元组断言失败 |
| D2 范围 = `publicGroup` + `userOptionalAuth` 的 5 个顾客可直连函数（9 站点）；`authRequired` / `siteRequired` / `RequireCusPerm` 分支不动（`site.go` 17 occ、`settings.go` 3 occ、`technician_profile.go` 22 occ） | Architect | 本计划接受即锁定 | 扩围会让 `OUT_OF_SCOPE_UNCHANGED` 为 0 并违反正文「不得顺手扩到同文件其它分支」 |
| D3 只改 `"message"` 字面量（+ 两条 5xx 拆出 `log.Printf`）：`code`、HTTP 状态、分支顺序、判定条件、`data`、路由注册零改动 | Architect | 本计划接受即锁定 | 改码会让 R2 三元组断言失败、前端 `code_map` 与既有用例漂移 |
| D4 基线按本单 8 行 scoped 编辑（删 5 行 + 改 3 行计数），不跑全仓 `--update-baseline` | Architect | 本计划接受即锁定 | 全仓刷新会删 37 条历史 stale 键（含 `invalid request body`），使已关闭 #2827 的 `verify-2827.sh r4`（`EXEMPT_ROWS_PRESENT=9`）重跑变红；同族先例 #2797 / #3090 均 scoped 删除 |
| D5 两条 5xx 改为固定中文 + `log.Printf`，禁止「中文前缀 + `err.Error()`」 | Architect | 本计划接受即锁定 | 中文前缀拼接会被扫描器判为新表达式键（`NEW_EXPR>0`）；5xx 保留原始错误直出违反 `api.md` §1.3 |
| D6 `ActiveSessionCount`（`main.go:826`，`authentication required` 401 族）不动：属 401 鉴权族机器码 + 本单正文未列 | Architect | 本计划接受即锁定 | 改它等于扩大本单范围，且 401 族按 `api.md` §1.3 ① 豁免 |
| D7 冻结清单文档只加注释/新节，§2 的 15 行数字与合计行一字不改；`verify-2827.sh r5` 的时间耦合缺陷另立 #3093，本单不改验收工具 | Architect | 本计划接受即锁定 | 改 §2 数字会让已关闭 #2827 的 `verify-2827.sh r5` 契约（`FROZEN_RECALC_MATCH`）彻底失去意义；改 r5 属「同单修改验收工具」，审计 REJECT |
| D8 全量 `go test ./...` 不在本单行级执行（#2651）：行级只跑定向用例 + 编译冒烟，全量由 Gate-Board #2450 波次承担 | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D9 本单不新增 i18n 键、不改 `resolveErrorMessage` 层序、不改扫描器/基线语义（验收工具不动） | Architect | 本计划接受即锁定 | 同批改验收工具（`scan-ascii-messages.sh` / 基线语义 / `verify-2827.sh`）会构成「改规则适配实现」，审计 REJECT |

## Out of Scope

- **同文件 admin/staff/debug 分支**：`settings.go` 的 `GetSetting`（`:21`）、`UpsertGlobalSetting`（`:80`）、`UpsertSetting`（`:129`）；`site.go` 的 `CreateSite` / `UpdateSite` / `DeleteSite` / `GetSiteTree`（17 occ）；`technician_profile.go` 的 `List` / `Create` / `Update` / `SetStatus` / `UploadPhoto`（22 occ 全部）。本单不改、不删基线行。
- **`ActiveSessionCount` 的 `authentication required`（401 族机器码）**：Decision Lock D6 豁免，且正文未列。
- **前端 `ERROR_MESSAGE_MAP` / `resolveErrorMessage` / 层序**：零改动（D1）；其余 6 条旧串本就无键，故无键可删。
- **`docs/spec/api/api.md`**：`/api/common/*` 不在文档平价闸前缀族，且 §4.2/§4.3 只有成功示例、无错误 `message` 示例 → 不改（无 `[Core Update Required]`）。
- **`scripts/verify-2827.sh` 的时间耦合修复**：属验收工具改动，需独立 Issue → **#3093**（本单只把「修前已红」与「本批只减少 5 个冻结键」钉成 R5 事实行）。
- **全仓基线刷新（`--update-baseline`）**：不做，理由见 D4。
- **全量 `go test ./...` 与前端构建**：由 Gate-Board #2450 波次承担（D8）。

## Dependencies

- 无

（与两个兄弟批次的产品文件集不相交；共享的 `docs/ops/ascii-message-baseline.txt` 按行为级 scoped 编辑，互不覆盖；若并行合入需按 `origin/develop` 重新对齐后重跑 R4。相关但非前置的收尾事项已另立跟踪单，见 `## Out of Scope`。）

## Core Update

- `docs/spec/api/api.md`、`AGENTS.md` 等 `## Core Documents` 清单内文档：**零改动**（口径已存在于 `api.md` §1.3 的 400 族 / 403-404 / 5xx 三段）。
- 非核心但权威的范围文档：`docs/ops/ascii-message-scope.md` → 当前状态：§2 把 `site.go`（15/22）、`technician_profile.go`（23/28）整文件登记为「P2 之外，冻结」；修改内容：§2 表格后追加冻结口径注释（本单已收口哪些顾客可直连分支、其余分支仍冻结、指向 #3093），新增 §4「补充批次（P2-B4 #3092）路由枚举扩围」小节；原因：父单 #2778 的 P2 范围按**路由族**定义，`/api/common/*` 的顾客可直连分支此前未被任何批次登记，若不登记就会成为「静默扩围」。**§2 的 15 行数字与合计行保持不变**（该表是 #2827 fix commit 时点快照）。

### Files（变更文件清单）

- `backend/handlers/settings.go`
- `backend/handlers/site.go`
- `backend/handlers/technician_profile.go`
- `backend/handlers/public_msgs_3092_test.go`
- `docs/ops/ascii-message-baseline.txt`
- `docs/ops/ascii-message-scope.md`
- `scripts/verify-3092.sh`
- `docs/evidence/3092/plan.md`
- `docs/evidence/3092/R1-scan.txt`
- `docs/evidence/3092/R2-tests.txt`
- `docs/evidence/3092/R3-build.txt`
- `docs/evidence/3092/R4-baseline-l1.txt`
- `docs/evidence/3092/R5-doc-consistency.txt`
- `docs/evidence/3092/evidence.json`
- `docs/evidence/3092/work-summary.md`
- `docs/evidence/3092/changed-files.txt`
- `docs/evidence/3092/pre-ready-3092.json`

### Workload

- Size: M
- Basis: 3 个产品源文件（9 处文案 + 2 行日志）+ 1 个新增测试（8 子用例）+ 1 份基线（删 5 行 / 改 3 行）+ 1 份冻结清单文档注释与补充小节 + 1 个证据 runner（5 模式）；无 migration、无 API 契约变更、无前端改动、无跨仓依赖；证据 4 类（scan / runtime / build / static×2）
- Confidence: high（9 处映射按 `grep -n` 逐行固定；三文件修前 ASCII 计数由权威扫描器复算；8 个子用例全部落在既有 handler 的可达分支或显式标注的不可达分支；`verify-2827` 时间耦合已用扫描器实测证明为 pre-existing）
- 备注：`select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG subtask`（非任务特征标签，未映射 checks 模块）+ `WARN:CHECK_CAP dropped=…`（选择器上限截断，已按 baseline 三件 + `api-path-check` + `contract-check` 执行内联最小步骤）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3092.sh r1`、`bash scripts/verify-3092.sh r2`、`bash scripts/verify-3092.sh r3`、`bash scripts/verify-3092.sh r4`、`bash scripts/verify-3092.sh r5`（runner 接受一个或多个模式，如 `bash scripts/verify-3092.sh r1 r2 r3 r4 r5`；每个模式产出各自 artifact，末尾由 `verify_lib_finish 3092` 逐行对账）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3092 --summary-file docs/evidence/3092/work-summary.md --changed-files docs/evidence/3092/changed-files.txt --evidence-file docs/evidence/3092/evidence.json --report docs/evidence/3092/pre-ready-3092.json`
- 全量：`go test ./...` 由 Gate-Board #2450 波次承担（本单不改前端、不改 DB/API 契约）。
- 部署侧：无（只改后端文案字面量、测试、基线与范围文档；不触碰预生产/生产数据）。

*Model: DeepSeek V4.1 Flash 1017*


