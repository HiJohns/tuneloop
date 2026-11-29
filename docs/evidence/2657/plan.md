## Accepted Plan — #2657 决定 A：`user_cache.go` 的 `users.role` 写点登记为「缓存重算 / 无 IAM 镜像」并让门禁期望随登记自动收敛

> **来源**：#2653 Round 1 审计（PASS）以「验收缺口另立」登记的 follow-up。Issue 正文已经**实测** develop 清洁树红：`ROLE_SITES_ENUM=9`（期望 8）、`ROLE_SITES_UNREGISTERED=1`、`ROLE_ASSIGN_WITHOUT_MIRROR=1`、`EXIT=1`。本计划已用只读命令复现同一组数字（见 Input Truth）。
> **结论（二选一取 A）**：`backend/handlers/user_cache.go` 的 `reconcileUserCache` 是**缓存三元组重算点**，`users.role` 由**成员关系权威**（`resolveUserCache`：`merchant_members` / `site_members`）推导；`users.roles` 是 **IAM `user_org_relations` 的镜像**（#2626 D1/D2，唯一来源 `DeriveRoles`）。在缓存重算点补写 `roles` 会引入**第二个非 IAM 来源**（成员关系），可能把 IAM 功能角色（如 `repair_technician`）覆盖成单值，正好违反 #2647 R9 的「同步不得降级非空镜像」。故取 **A：显式登记 + 说明为何不需要同源镜像**，不取 B（补镜像）。

### 决策摘要（A 的具体形态）

1. `scripts/verify-2647.sh` 新增**带 reason 的 no-mirror 登记表** `REGISTRY_ROLE_NO_MIRROR`（`path` + `form` + `index` + `reason`），登记 `backend/handlers/user_cache.go` 的 `inline-map-literal` #1；`reason` 非空才算登记成功（空 reason = 红）。
2. `ROLE_ASSIGN_WITHOUT_MIRROR` 只对**已登记 no-mirror 站点**豁免；**未登记**的缺镜像写点仍然红（新增注入负例证明豁免只按站点生效，不是全局静音）。
3. 期望值从**硬编码写点计数**改为 **registry 派生**：`ROLE_SITES_ENUM = len(REGISTRY_ROLE)`、`ROLE_SITE_SAME_SOURCE = len(REGISTRY_ROLE) - len(applied no-mirror)`。因门禁同时断言 `ROLE_SITES_UNREGISTERED=0`（检测集合 ⊆ 登记集合）与 `ROLE_SITES_STALE=0`（登记集合 ⊆ 检测集合），两者相加等价于「检测集合 == 登记集合」，**强度不变**（不是放宽），但下一次新增写点只需登记一次，不再有 4 处硬编码同时漂移。
4. 新增双向闭环 token：`NO_MIRROR_REGISTRY_UNLINKED` / `_STALE` / `_NO_REASON` / `_CONFLICT` / `_EXEMPT`，登记腐烂（登记站点消失、登记站点其实已有同源镜像、reason 为空、同一站点既登记镜像又登记 no-mirror）全部判红。
5. 连带修正**同一根因**的另外 3 处硬编码（AGENTS「Check the Neighbors」）：`row_r2` 的 `ROLE_SITES_ENUM=8`、`row_r11` 的 `ROLE_SOURCE_ENUM` 期望、`row_r12` 注入后 `ROLE_SITES_ENUM` 期望；`scripts/verify-2653.sh` 的 r1 断言 `ROLE_SITES_ENUM=8` 同样翻转，并新增 `ISSUE_OVERRIDE` 支持（**不覆盖 #2653 的历史 artifact**）。
6. `backend/handlers/user_cache.go` 仅加**注释**说明「此处只写三元组、不写 `roles` 镜像，已登记为 no-mirror」，不改任何行为；`users.roles` 语义、读侧回退链、#2567 合并逻辑全部不动。

### 语义变更：被翻转的既有断言

| 位置 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `scripts/verify-2647.sh` `expected['ROLE_SITES_ENUM']` | `8` | `len(REGISTRY_ROLE)`（当前 9） | #2567 在契约冻结后新增第 9 个 role 写点；`9` 是检测事实，`8` 是过期常量。唯一性由 `UNREGISTERED=0` + `STALE=0` 双向等值承担 |
| `scripts/verify-2647.sh` `expected['ROLE_SITE_SAME_SOURCE']` | `8` | `len(REGISTRY_ROLE) - len(applied no-mirror)`（当前 8） | 新站点登记为 no-mirror，不参与同源配对；数值不变但来源改为派生，避免下一轮再漂移 |
| `scripts/verify-2647.sh` `row_r2` 自检 grep | `ROLE_SITES_ENUM=8` | 派生值（当前 9） | 同上；`ROLE_SITE_SAME_SOURCE` 仍为 8（派生） |
| `scripts/verify-2647.sh` `row_r11` `TOKEN_ROLE_SOURCE_ENUM` | `8` | 派生值（当前 9） | 同上；`TOKEN_SOURCE_ENUM`（镜像写点 = 8）保持不变 |
| `scripts/verify-2647.sh` `row_r12` `inj_enum` | `9`（注入后固定值） | `clean_enum + 1`（当前 10） | 注入点在 user_staff.go 追加第 10 个写点；固定值 9 已随清洁树变化而失效 |
| `scripts/verify-2653.sh` r1 断言 | `ROLE_SITES_ENUM=8` | `ROLE_SITES_ENUM=9` | #2653 合同冻结在 8 写点；写点事实已变，翻转由本单接管并记录在此表（其余 20 项不动） |
| `ROLE_ASSIGN_WITHOUT_MIRROR` | `0`（含义：无缺镜像写点） | `0`（含义：无**未登记**的缺镜像写点） | 语义精化，不是放宽：新增 no-mirror 登记 + 注入负例证明未登记站点仍红 |
| #2647 D8「出现第 9 点即红」 | 写点总数必须恰好 8 | 写点总数必须 == `REGISTRY_ROLE` 条目数，且每个站点**显式登记**（no-mirror 还须带 reason） | 冻结契约里的常数 8 已被 develop 事实推翻；控制点从「魔法数字」改为「登记完整性」，并保留 fail-loud（未登记 / 登记腐烂 / 空 reason 均红） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 登记后清洁树 21 项 token 全绿（含翻转的 `ROLE_SITES_ENUM=9`） | `scripts/verify-2647.sh`；`scripts/verify-2653.sh` | `ISSUE_OVERRIDE=2657 bash scripts/verify-2653.sh r1` | 修后提交的清洁树（`backend/handlers`） | CLI（bash + python 静态扫描） | `EXIT=0`；`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`；其余 16 项与 #2653 合同一致 | R1 |
| R2 写点扫描 + 7 形态注入 + 变量形态负例全绿 | `scripts/verify-2647.sh` | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r2` | 修后清洁树 + 7 个合成注入副本树 | CLI（bash + python） | exit 0；`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`DELTA_ONLY_EXEMPT=1`、`R2_NEGATIVE_CONTROL_VAR=1`、`R2_INJECT_RED_ALL=1`、`R2_FORMS_COVERED=7` | R2 |
| R3 no-mirror 登记闭环 + 三组负例（豁免非全局静音） | `scripts/verify-2657.sh`（新增）；`scripts/verify-2647.sh` | `bash scripts/verify-2657.sh r3` | 清洁基线 + 未登记注入树 + 登记漂移副本脚本 + 空 reason 副本脚本 | CLI（bash + python） | 基线 exit 0 且 `NO_MIRROR_REGISTRY_EXEMPT=1`；未登记注入 exit 1 且 `ROLE_ASSIGN_WITHOUT_MIRROR=1`；漂移副本 exit 1 且 `NO_MIRROR_REGISTRY_UNLINKED=1`；空 reason 副本 exit 1 且 `NO_MIRROR_REGISTRY_NO_REASON=1` | R3 |
| R4 token 来源可追溯（镜像写 8 / role 写 9 / cache 登记 1） | `scripts/verify-2647.sh` | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r11` | 修后清洁树 + 常量注入负例 | CLI（bash + python） | exit 0；`TOKEN_SOURCE_ENUM=8`、`TOKEN_ROLE_SOURCE_ENUM=9`、`TOKEN_SOURCE_CACHE_REGISTERED=1`、`TOKEN_SOURCE_UNREGISTERED=0`、`PROVENANCE_FILE=1`、`HARDCODED_TOKEN_HITS=0` | R4 |
| R5 同函数第二处只写 role 仍转红（注入回归，派生期望） | `scripts/verify-2647.sh`；user_staff.go（运行时临时注入并自动恢复，不入交付文件） | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r12` | 红样 = 注入后；绿样 = 恢复后 | CLI（bash + python） | `R12_INJECT_EXIT=1`、`R12_INJECT_ASSERT=ROLE_SITES_ENUM=10 ROLE_SITES_UNREGISTERED=1 ROLE_ASSIGN_WITHOUT_MIRROR=1`、`R12_CLEAN_EXIT=0`、`R12_CLEAN_ASSERT=ROLE_SITES_ENUM=9 ROLE_ASSIGN_WITHOUT_MIRROR=0`、`INJECTION_CLEANED=1` | R5 |
| R6 注释改动不破坏编译与格式 | `backend/handlers/user_cache.go`；`scripts/verify-2657.sh` | `bash scripts/verify-2657.sh r6` | 修后清洁树 | 后端（Go 编译） | `GO_BUILD_EXIT=0`、`GOFMT_DIFF=0` | R6 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  - 写点登记与门禁判定 = `scripts/verify-2647.sh` 的 `scan_sites()` / `gate_run()`（唯一实现；本单只在 `gate_run` 内扩展登记表与派生期望，`scan_sites` 形态识别**不改**）。
  - 角色权威与镜像口径 = #2626 D1/D2/D4（IAM `user_org_relations` 权威；`users.roles` 为多值镜像，唯一来源 `services.DeriveRoles`；`users.role` 为派生主角色）。
  - 缓存三元组语义 = #2567 D2（`backend/handlers/user_cache.go`：`users.role` / `tenant_id` / `org_id` 是 `merchant_members` / `site_members` 的本地缓存；**三元组不含 `roles`**，见 #2567 正文第 25 行）。
  - 门禁脚本的 follow-up 复用口径 = `ISSUE_OVERRIDE`（`scripts/verify-2647.sh` 头部注释与 #2653 D7）。
- **实施前差异核对（先跑并把结果写进 Work Summary）**
  - `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh _gate <develop 树副本> backend/handlers` → 修前实测：`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=1`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=1`、`EXIT=1`（已在本轮 analyze 复现；扫出站点 = `backend/handlers/user_cache.go:110 form=inline-map-literal expr=state.Role`）。
  - `git merge-base --is-ancestor 017bc5619 origin/develop` → 必须为 true（#2567 已在 develop）。
  - `grep -n '"role":       state.Role' backend/handlers/user_cache.go` → 必须命中 1 处（登记 index 由 `index_by_form` 在 `path+form` 内按行号升序给出 = 1）。
  - `grep -c '^REGISTRY_ROLE_NO_MIRROR=' scripts/verify-2647.sh` → 修前 0（新表由本单引入）。
- **损坏输入 / 边界拒绝规则**
  - 登记表某行字段数 ≠ 4、`reason` 全空白 → 视为无效登记并判红（`NO_MIRROR_REGISTRY_NO_REASON`）。
  - 登记键命中 0 个检测站点 → 判红（`_UNLINKED`），禁止「登记了但站点已改名/已删除」静默通过。
  - 登记键对应的站点**其实已有同源镜像**（`has_mirror && same_source`）→ 判红（`_STALE`），禁止把合法镜像点降级成豁免。
  - 同一键同时出现在 `REGISTRY_ROLE` 与 `REGISTRY_ROLE_NO_MIRROR` → 判红（`_CONFLICT`）。
  - `scripts/verify-2653.sh` 未设置 `ISSUE_OVERRIDE` 时行为必须与现在完全一致（`ISSUE=2653`、artifact 路径不变）。
- **工具盲区（必须人工复核并写入 Work Summary）**
  - 静态扫描只覆盖 `backend/handlers/*.go` 的 5 种形态（D8），跨包 / 生成代码 / 动态构造不在扫描面（与 #2647 相同边界，本单不扩）。
  - 派生期望依赖「检测集合 == 登记集合」两条闭合 token；若未来有人删掉 `UNREGISTERED`/`STALE` 断言，派生期望会退化为自证 —— 计划在 `## Decision Lock` D2 明确该依赖，并在 R1/R2 断言中保留这两个 token。
  - `row_r12` 会在工作树临时改写 `backend/handlers/user_staff.go` 再恢复；必须在清洁树上运行（`INJECTION_CLEANED=1` 自检），运行前不得有未提交改动。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 取 **A**：`user_cache.go` 登记为 no-mirror 缓存重算点，**不补** `roles` 镜像。依据：`users.roles` 是 IAM 功能角色镜像（#2626 D1/D2），在缓存重算点用成员关系派生值写镜像会成为第二来源，并可能覆盖/降级 IAM 多角色（#2647 R9） | Architect | 本计划锁定 | 若 Owner 要求「以成员关系重算镜像」→ 回 Architect（需先重定义 `users.roles` 权威口径，属规格变更另立 Issue） |
| D2 | 期望值从「魔法数字」改为 registry 派生（`ROLE_SITES_ENUM=len(REGISTRY_ROLE)`、`ROLE_SITE_SAME_SOURCE=len(REGISTRY_ROLE)-len(applied no-mirror)`）。派生依赖 `UNREGISTERED=0` + `STALE=0` 双向闭合，二者不得删除 | Architect | 本计划锁定 | 若审计要求保留固定数字 → 回 Architect（需说明下次写点变化时 4 处硬编码如何同步） |
| D3 | no-mirror 登记**必须**带 reason；空 reason、登记腐烂、镜像点误登记为 no-mirror、同站点双登记 → 全部判红（fail-loud） | Architect | 本计划锁定 | 若审计要求允许无 reason 的批量豁免 → 回 Architect（会失去可审计性） |
| D4 | 不改业务行为：`reconcileUserCache` 只加注释，不写 `roles`、不改三元组、不改读侧回退链、不动 #2567 合并逻辑 | Architect | 本计划锁定 | 若发现行为缺陷 → 另立 Issue（本单手改注释与门禁） |
| D5 | `scripts/verify-2653.sh` 增 `ISSUE_OVERRIDE` 支持，并翻转 r1 的 `ROLE_SITES_ENUM`（8 → 9）；**不重生成** `docs/evidence/2653/*` 历史 artifact（用 `ISSUE_OVERRIDE=2657` 写到本单目录） | Architect | 本计划锁定 | 若审计要求重生成 #2653 artifact → 回 Architect（会改写已关闭单的 provenance） |
| D6 | `row_r11` / `row_r12` 的期望同样派生；`TOKEN_SOURCE_ENUM`（镜像写点）保持 8，新增 `TOKEN_SOURCE_CACHE_REGISTERED=1` 记录 role 写与镜像写的差额来源 | Architect | 本计划锁定 | 若审计要求 `TOKEN_SOURCE_ENUM` 也等于 9 → 回 Architect（会把 no-mirror 站错标为镜像来源） |
| D7 | 验收器变更由**独立 Issue**（本单，`Parent: #2647`，来源 = #2653 审计「验收缺口另立」）承接，不在实现单内为迁就实现改门禁 | Architect | 本计划锁定 | — |
| D8 | 全量 `go test ./...` 不进合同行（由批次 gate / pre-ready P5 承担）；本单合同行只做静态门禁 + `go build` | Architect | 本计划锁定 | 若审计要求全量 → 走 `scripts/gate-run.sh` baseline-aware wrapper，另立行 |

## Out of Scope

- **方案 B（在 `reconcileUserCache` 补 `roles` 镜像）**：明确否决（见 D1）。
- `users.roles` 读侧回退链（`resolveInitialRole` / `mirrorRolesForRead`）与 `users.role` 删列三步走：不动。
- #2567 的账户合并 / 解绑 / 移除成员逻辑：不动（本单只加注释）。
- `docs/evidence/2647/*`、`docs/evidence/2653/*`、`scripts/verify-2626.sh`：不重生成、不修改（历史 provenance 冻结）。
- 全量 `go test ./...` / 前端构建 / weapp 构建：本单零前端、零接口变更，由批次 gate 承担。
- 预生产真机复验：无运行时行为变更，不设 ops 行。
- 扫描面扩展（跨包写入、生成代码、`site_members.roles` 表）：不在本单（#2647 D8 边界不变）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 修后提交的清洁树；`REGISTRY_ROLE` 9 条 + `REGISTRY_ROLE_NO_MIRROR` 1 条（含 reason） | `ISSUE_OVERRIDE=2657 bash scripts/verify-2653.sh r1`（内部走 `verify-2647.sh _gate`） | `docs/evidence/2657/R1-clean-gate.txt`（21 项 token + `EXIT=`） |
| R2 | 修后清洁树 + 7 个独立副本树的注入形态（injC/injD/injH/injI/injF1/injF2/injF3）+ 变量形态合成文件 | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r2` | `docs/evidence/2657/R2-write-sites.txt`（gate token + `R2_INJECT_*` + `R2_NEGATIVE_CONTROL_VAR` + `DELTA_ONLY_EXEMPT`） |
| R3 | 清洁树基线；未登记注入文件 `zz_unregistered_nomirror_2657.go`（`Updates(map[string]interface{}{"role": roleVar})`）；`scripts/verify-2647.sh` 副本（追加 index=2 漂移行 / 追加空 reason 行） | `bash scripts/verify-2657.sh r3` | `docs/evidence/2657/R3-no-mirror-registry.txt`（基线 + 三组负例 token） |
| R4 | 修后清洁树（8 个镜像写点 + 1 个 no-mirror 登记点）+ `_test.go` 常量注入负例 | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r11` | `docs/evidence/2657/R11-token-provenance.txt`（每写点 `TOKEN path=` 行 + 来源 token） |
| R5 | 红样：`user_staff.go` 在 `setUserRolesMirror` 后追加 `updates["role"] = newRole`；绿样：恢复后同一棵树 | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r12` | `docs/evidence/2657/R12-role-write-injection.txt`（`R12_INJECT_*` + `R12_CLEAN_*` + `INJECTION_CLEANED`） |
| R6 | 修后清洁树（`user_cache.go` 含说明注释） | `bash scripts/verify-2657.sh r6` | `docs/evidence/2657/R6-go-build.txt`（`GO_BUILD_EXIT` + `GOFMT_DIFF`） |

### Assertions

- R1：`EXIT=0`；`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`NO_MIRROR_REGISTRY_EXEMPT=1`、`NO_MIRROR_REGISTRY_UNLINKED=0`、`NO_MIRROR_REGISTRY_STALE=0`、`NO_MIRROR_REGISTRY_NO_REASON=0`、`NO_MIRROR_REGISTRY_CONFLICT=0`；其余 16 项（`WRITE_SITES_ENUM=8`、`ALLOWLIST_ENTRIES=3`、`INIT_IAM_ROLE_ENTRIES=11`、`COLUMN_UPDATE_EXCLUDED=4` 等）与 #2653 合同逐字一致。
  - 负例：从 `REGISTRY_ROLE` 删除 `user_cache.go` 行（保留 no-mirror 行）→ `ROLE_SITES_UNREGISTERED=1`，R1 断言失败。
- R2：exit 0；`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`DELTA_ONLY_EXEMPT=1`、`R2_NEGATIVE_CONTROL_VAR=1`、`R2_FORMS_COVERED=7`、`R2_INJECT_RED_ALL=1`，且 7 个 `R2_INJECT_*_EXIT=1`。
  - 负例：删除 `REGISTRY_ROLE_NO_MIRROR` 的登记行 → `ROLE_ASSIGN_WITHOUT_MIRROR=1` → r2 exit 1。
- R3：`NOMIRROR_BASELINE_EXIT=0`、`NO_MIRROR_REGISTRY_EXEMPT=1`、`NO_MIRROR_REGISTRY_UNLINKED=0`、`NO_MIRROR_REGISTRY_STALE=0`、`NO_MIRROR_REGISTRY_NO_REASON=0`、`NO_MIRROR_REGISTRY_CONFLICT=0`；`INJ_UNREGISTERED_EXIT=1`、`INJ_UNREGISTERED_RAM=1`、`INJ_UNREGISTERED_EXEMPT=1`；`DRIFT_UNLINKED_EXIT=1`、`DRIFT_UNLINKED=1`；`DRIFT_NO_REASON_EXIT=1`、`DRIFT_NO_REASON=1`；`NOMIRROR_CASES_PASS=3`。
  - 负例：把豁免实现成「`without_mirror` 恒为 0」→ `INJ_UNREGISTERED_RAM=0`（应 1）→ FAIL；空 reason 被放行 → `DRIFT_NO_REASON=0` → FAIL。
- R4：exit 0；`TOKEN_SOURCE_ENUM=8`、`TOKEN_ROLE_SOURCE_ENUM=9`、`TOKEN_SOURCE_CACHE_REGISTERED=1`、`TOKEN_SOURCE_UNREGISTERED=0`、`PROVENANCE_FILE=1`、`HARDCODED_TOKEN_HITS=0`、`HARDCODED_TOKEN_NEGATIVE=1`。
  - 负例：把 no-mirror 站错标为 `DeriveRoles` 来源（写 `"roles": derived.All` 让扫描把它算作镜像写）→ `TOKEN_SOURCE_ENUM=9` 或 `TOKEN_SOURCE_UNREGISTERED>0` → FAIL。
- R5：`R12_INJECT_EXIT=1`、`R12_INJECT_ASSERT=ROLE_SITES_ENUM=10 ROLE_SITES_UNREGISTERED=1 ROLE_ASSIGN_WITHOUT_MIRROR=1`、`R12_CLEAN_EXIT=0`、`R12_CLEAN_ASSERT=ROLE_SITES_ENUM=9 ROLE_ASSIGN_WITHOUT_MIRROR=0`、`INJECTION_CLEANED=1`。
  - 负例：谓词对「同函数第二处只写 role」免疫（注入后仍 exit 0）→ `R12_INJECT_EXIT=0` → FAIL。
- R6：`GO_BUILD_EXIT=0`、`GOFMT_DIFF=0`。
  - 负例：注释破坏语法 → `GO_BUILD_EXIT=1` → FAIL；格式不合 → `GOFMT_DIFF>0` → FAIL。
- 通用 provenance：每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`，第二行 `# tree=<HEAD>`。
- 负例（跨行）：任何 artifact 出现「用成员关系派生值覆盖 `users.roles`」「把未登记写点按登记站点处理」的语义 → FAIL。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2657/R1-clean-gate.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2657/R2-write-sites.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2657/R3-no-mirror-registry.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2657/R11-token-provenance.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2657/R12-role-write-injection.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2657/R6-go-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `ISSUE_OVERRIDE=2657 bash scripts/verify-2653.sh r1` | `docs/evidence/2657/R1-clean-gate.txt` | grep `EXIT=0`、`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`NO_MIRROR_REGISTRY_EXEMPT=1`、`NO_MIRROR_REGISTRY_UNLINKED=0`、`NO_MIRROR_REGISTRY_NO_REASON=0` | PASS | 从 `REGISTRY_ROLE` 删掉 `user_cache.go` 行 → `ROLE_SITES_UNREGISTERED=1`，grep 断言失配 → FAIL | dev |
| R2 | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r2` | `docs/evidence/2657/R2-write-sites.txt` | exit 0；grep `ROLE_SITES_ENUM=9`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`ROLE_SITES_UNREGISTERED=0`、`DELTA_ONLY_EXEMPT=1`、`R2_NEGATIVE_CONTROL_VAR=1`、`R2_FORMS_COVERED=7`、`R2_INJECT_RED_ALL=1` | PASS | 删掉 `REGISTRY_ROLE_NO_MIRROR` 行 → `ROLE_ASSIGN_WITHOUT_MIRROR=1` 且 exit 1 → FAIL | dev |
| R3 | `bash scripts/verify-2657.sh r3` | `docs/evidence/2657/R3-no-mirror-registry.txt` | exit 0；grep `NOMIRROR_BASELINE_EXIT=0`、`NO_MIRROR_REGISTRY_EXEMPT=1`、`NO_MIRROR_REGISTRY_UNLINKED=0`、`NO_MIRROR_REGISTRY_STALE=0`、`NO_MIRROR_REGISTRY_NO_REASON=0`、`INJ_UNREGISTERED_EXIT=1`、`INJ_UNREGISTERED_RAM=1`、`INJ_UNREGISTERED_EXEMPT=1`、`DRIFT_UNLINKED_EXIT=1`、`DRIFT_UNLINKED=1`、`DRIFT_NO_REASON_EXIT=1`、`DRIFT_NO_REASON=1`、`NOMIRROR_CASES_PASS=3` | PASS | 豁免改成全局静音（`INJ_UNREGISTERED_RAM=0`）或空 reason 放行（`DRIFT_NO_REASON=0`）→ FAIL | dev |
| R4 | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r11` | `docs/evidence/2657/R11-token-provenance.txt` | exit 0；grep `TOKEN_SOURCE_ENUM=8`、`TOKEN_ROLE_SOURCE_ENUM=9`、`TOKEN_SOURCE_CACHE_REGISTERED=1`、`TOKEN_SOURCE_UNREGISTERED=0`、`PROVENANCE_FILE=1`、`HARDCODED_TOKEN_HITS=0` | PASS | no-mirror 站被算作镜像来源（`TOKEN_SOURCE_ENUM=9`）或出现 `t.Logf` 常量 token（`HARDCODED_TOKEN_HITS>0`）→ FAIL | dev |
| R5 | `ISSUE_OVERRIDE=2657 bash scripts/verify-2647.sh r12` | `docs/evidence/2657/R12-role-write-injection.txt` | exit 0；grep `R12_INJECT_EXIT=1`、`R12_INJECT_ASSERT=ROLE_SITES_ENUM=10 ROLE_SITES_UNREGISTERED=1 ROLE_ASSIGN_WITHOUT_MIRROR=1`、`R12_CLEAN_EXIT=0`、`R12_CLEAN_ASSERT=ROLE_SITES_ENUM=9 ROLE_ASSIGN_WITHOUT_MIRROR=0`、`INJECTION_CLEANED=1` | PASS | 注入后门禁仍 exit 0（`R12_INJECT_EXIT=0`）或工作树未恢复（`INJECTION_CLEANED=0`）→ FAIL | dev |
| R6 | `bash scripts/verify-2657.sh r6` | `docs/evidence/2657/R6-go-build.txt` | exit 0；grep `GO_BUILD_EXIT=0`、`GOFMT_DIFF=0` | PASS | `user_cache.go` 注释破坏编译（`GO_BUILD_EXIT=1`）或格式不合（`GOFMT_DIFF>0`）→ FAIL | dev |

### Workload

- Size: L
- Basis: 4 个实现文件（`scripts/verify-2647.sh` 多行判定改造、`scripts/verify-2653.sh` 薄封装扩展、新增 `scripts/verify-2657.sh`、`backend/handlers/user_cache.go` 注释）+ 6 条证据行 / 6 个 artifact + 1 条 gate artifact；零 migration、零外部依赖、零前端
- Confidence: high（红状态已实测复现，判定逻辑与登记键均已定位到行）

### Files（变更文件清单）

- `scripts/verify-2647.sh`
- `scripts/verify-2653.sh`
- `scripts/verify-2657.sh`
- `backend/handlers/user_cache.go`
- `docs/evidence/2657/plan.md`
- `docs/evidence/2657/R1-clean-gate.txt`
- `docs/evidence/2657/R2-write-sites.txt`
- `docs/evidence/2657/R3-no-mirror-registry.txt`
- `docs/evidence/2657/R11-token-provenance.txt`
- `docs/evidence/2657/R12-role-write-injection.txt`
- `docs/evidence/2657/R6-go-build.txt`
- `docs/evidence/2657/evidence.json`
- `docs/evidence/2657/pre-ready-2657.json`

