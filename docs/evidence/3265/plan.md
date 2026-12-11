## Accepted Plan (Rev 1)

Issue: #3265 — docs(api): 关系角色旧口径残留清理（api.md §10.18.4/§10.18.7 + verify-2690/2540 一次性证据 runner）
Checks-Index: v1

Tags: docs, api-contract, code:go（间接：目标断言的实现由 #3257 落地）

Rev 1 依据：本单正文的「现状证据 / 待办 / 验收方向」+ 只读核对（`origin/issue-3257` 与当前 `origin/develop` 双向比对）。本单**只改文档口径与一次性证据 runner**，不改产品代码、不改 API 契约（状态码/字段名/成功响应结构不变），不改 `docs/evidence/2690|2540|2687` 归档产物。

### 0. 事实口径（只读核对，2026-12-10）

| 事实 | 证据（可复现命令） |
|------|--------------------|
| 旧口径残留**只有 2 行**（api.md 范围内） | `grep -c 'NormalizeIAMRelationRole' docs/spec/api/api.md` → `2`（`7752`、`7819`）；`grep -cE 'repair_technician.{0,20}→.{0,20}repair_technician' docs/spec/api/api.md` → `2`（同两行）；其余 `repair_technician` 命中（`7559`/`7562`/`7571`/`8090` 等）讲 `user_type`、网点域禁止、商户管理员 `OWNER`，与新口径不冲突 |
| 写侧新口径（#3257 已实现） | `git show origin/issue-3257:backend/services/role_templates.go`：`IAMRelationRoles = {OWNER, ADMIN, STAFF, member}`（恰好 4 值）；`ToIAMRole`：`merchant_admin`→`OWNER`、`site_admin`→`ADMIN`、`site_member`/`merchant_staff`→`STAFF`、`{repair_technician, member, merchant_member, user, ""}`→`STAFF`、`default`→`""`；`ResolveIAMRelationRole` fail-closed 返回 `ErrInvalidIAMRelationRole`；`NormalizeIAMRelationRole` 已删除 |
| 技师身份落点 | `origin/issue-3257:backend/handlers/user_activate_role_2540_test.go` 新增用例 `{"repair_technician", ..., services.IAMRoleStaff, "repair_technician", "TECH_BIND_ROLE=STAFF", "TECH_ROLE_TEMPLATE"}`：**关系角色 STAFF、功能角色模板 repair_technician** |
| CSV 导入失败形态 | `origin/issue-3257:backend/services/bulk_import_accounts.go:305-320`：`iamRole := ToIAMRole(acc.Role)` → `BindUserToOrganization` 错误 → `LogImportError` + `DeleteUser` + `Failed++` + `Reason: IAM bind failed: ...`（无静默兜底） |
| `#3257` **尚未合入** develop | `gh issue view 3257` → `status:accepted` + `needMore`；`git grep ResolveIAMRelationRole origin/develop -- '*.go'` → 0 命中（仅 `origin/issue-3257` 有）；因此本单**必须**以 `#3257` 为前置（见 `## Dependencies`） |
| 一次性 runner 的漂移点（**不止正文列的 2 处**） | 见 §1.2 的「邻居扫描」表：`verify-2690.sh` r1/r2/r5 与 `verify-2540.sh` r3/r4 **以及 `verify-2687.sh` r3** 全部与新语义相反 |
| 三个 runner 均无流水线自动执行 | `grep -rn 'verify-2690\|verify-2540\|verify-2687' scripts/ .github/ --include='*.sh' --include='*.yml'` → 仅自身定义；均在 `scripts/tests/verify-runners-allowlist.txt`（#3046 冻结清单）内，改动不需套 `verify-lib.sh` |
| 复跑会覆盖归档产物 | `verify-2690.sh:110` `tee "$OUT_DIR/$artifact"`；`verify-2687.sh` `> "$ART"`（`docs/evidence/<N>/...`）；`verify-2540.sh` 只写 stdout |

> 前置语义（本节只声明依赖号，说明放在此处避免被依赖解析器当成声明）：`#3257` 未达 `done|ready` 时 `/work` 必须 `HOLD`，禁止在 develop 上提前改本单断言——新断言引用的 `ResolveIAMRelationRole` / `TECH_BIND_ROLE` / `bind=STAFF` 在合入前不存在，提前实施只会得到与现状相反的“红”。

## Dependencies

#3257

### 1. 变更设计

#### 1.1 `docs/spec/api/api.md`：2 处口径同步（单行段落，保持既有文档风格）

**(a) §10.18.4 CSV 批量导入（当前 7752 行）** —— 整行替换为：

```
**IAM 关系角色（#2540 / #3257）**: `role` 列先经 `services.ToIAMRole` 映射、再由写入口 `services.ResolveIAMRelationRole` 做**唯一** fail-closed 校验后写入 IAM 组织关系。写侧白名单**恰好 4 个**值：`OWNER` / `ADMIN` / `STAFF` / `member`。映射口径：`merchant_admin`→`OWNER`、`site_admin`→`ADMIN`、`site_member`/`merchant_staff`→`STAFF`；**技师身份只写 `functional_roles` 的 `repair_technician`，关系角色取 `STAFF`**（`member` 会归零 `cus_perm` 并跳过登录上下文，维修链路因此 404）；`repair_technician`/`member`/`merchant_member`/`user`/空值等成员级业务码同样映射为 `STAFF`。**非白名单值不再静默回落 `STAFF`**：映射层对未知码（`tenant_admin`、`organization_admin`、小写 `staff` 等）返回空串，写入口返回 `ErrInvalidIAMRelationRole`，该行导入以 `INVALID_IAM_RELATION_ROLE` 明确失败（`Reason: IAM bind failed: invalid iam relation role ...`）并回滚已建 IAM 用户。存量 `user_org_relations.role` 为技师取值的历史行仅作**读兼容**（`role_derive` 仍识别），写侧不再产生。**#2849**：技师的关系行只出现在**商户根组织**（网点域写入/邀请被 `400`+`40002` 拒绝）；导入侧同样不得借网点 `role` 制造网点级技师。
```

**(b) §10.18.7 激活员工「IAM 关系角色」表格行（当前 7819 行）** —— 整行替换为：

```
| IAM 关系角色 | `iamRole = services.ToIAMRole(roleTemplate)`（技师 → `STAFF`；`merchant_staff` 与成员级业务码 → `STAFF`；未知码返回空串），写入前由 `services.ResolveIAMRelationRole` 做**唯一** fail-closed 校验——写侧白名单**恰好 4 个**值 `OWNER` / `ADMIN` / `STAFF` / `member`，非规范值返回 `ErrInvalidIAMRelationRole` 且**不下发 IAM 请求**（不再静默回落 `STAFF`，调用点也不再自行兜底）。**技师身份只写 `functional_roles` 的 `repair_technician`，关系角色取 `STAFF`**——`member` 会归零 `cus_perm` 并跳过登录上下文，导致「接手/开始/完成维修」返回 404 |
```

**(c) 其余不动**：同章 `7818` 行「业务角色模板 → legacy 兜底 `site_member`」描述的是**激活模板**解析（`resolveActivationRoleTemplate`），#3257 未改；`8090` 行商户管理员 → `OWNER` 仍成立。二者保留，属 `## Out of Scope`。

#### 1.2 一次性证据 runner 修边（选择 **(a) 改写为新实现，保持可复跑**）

决策理由见 `## Decision Lock` D-2。邻居扫描（同模式全库 `grep`）后的**完整**漂移面：

| runner | 行 | 现状（旧口径断言） | #3257 后 | 修法 |
|--------|----|--------------------|----------|------|
| `scripts/verify-2690.sh` | `119-131` | `-run 'TestNormalizeIAMRelationRole_2690'` + 描述行 + `grep -E '^NORMALIZE_…'` + `require_tokens … NORMALIZE_*=…`（7 个命名 token） | 用例已改名 `TestResolveIAMRelationRole_2690`（配 `TestNormalizeIAMRelationRoleRemoved_2690`）；新 token 为 `RESOLVE2690_CANONICAL_ACCEPT=4`、`RESOLVE2690_NONCANONICAL_REJECT=8` 与逐例 `RESOLVE2690_CASE=…` → 选择器零匹配 + token 全缺 → 守卫判红 | 选择器改为 `'TestResolveIAMRelationRole_2690|TestNormalizeIAMRelationRoleRemoved_2690'`；描述行与 token grep/期望改为 `RESOLVE2690_CANONICAL_ACCEPT=4`、`RESOLVE2690_NONCANONICAL_REJECT=8` |
| `scripts/verify-2690.sh` | `133-146` | `require_tokens … ENTRYPOINTS=4 PAYLOAD_ROWS=32 BIND_NON_WHITELIST=0 RAW_UNKNOWN_PAYLOAD=0` | 用例重写为翻转版，改输出 `FLIP2690_CASE=… / FLIP2690_REJECTED=32 / FLIP2690_HTTP_CALLS=0` | token grep 与期望改为 `FLIP2690_REJECTED=32`、`FLIP2690_HTTP_CALLS=0` |
| `scripts/verify-2690.sh` | `217`/`235`/`244-252` | 断言写入口含 `NormalizeIAMRelationRole(role)`（4/4） | 写入口改为 `ResolveIAMRelationRole(role)` | 断言字符串（两处 `grep -Fq`）、`R5_OK` 条件、`ENTRYPOINT … normalize=` 输出与 token（`NORMALIZE_AT_ENTRYPOINTS` → `RESOLVE_AT_ENTRYPOINTS`）同步改 |
| `scripts/verify-2690.sh` | `52`/`110` | `OUT_DIR` 默认写 `docs/evidence/2690/` | 复跑会覆盖归档 | 保留既有 `OUT_DIR` 覆盖能力，头注释写明「复跑请用 `OUT_DIR=tmp/...`，不得覆盖归档」 |
| `scripts/verify-2540.sh` | `150`/`164` | `NORMALIZE=$(grep -c '^func NormalizeIAMRelationRole(' …)`；`=1` 否则 fail | 函数已删除 → 恒 0 → 判红 | 改为断言 `ResolveIAMRelationRole` 存在（`=1`）**且** `NormalizeIAMRelationRole` 不存在（`=0`） |
| `scripts/verify-2540.sh` | `173`/`183` | 断言 api.md **必须**出现 `NormalizeIAMRelationRole` 兜底描述（`≥1`） | 与本单 §1.1(a) 直接冲突 | 改为断言 api.md 出现 `ResolveIAMRelationRole`（`≥1`）**且** `NormalizeIAMRelationRole` 残留 `=0` |
| `scripts/verify-2540.sh` | `96-110` | r1 token 列表停在 6 个用例 | 测试新增第 7 个技师用例（`TECH_BIND_ROLE=STAFF` / `TECH_ROLE_TEMPLATE=repair_technician`） | 补这 2 个 token，使「技师只写 functional_roles」被 r1 真正断言 |
| `scripts/verify-2687.sh` | `383` | `report_result … BIND_repair_technician=repair_technician …` | 用例已翻转为 `bind=STAFF` → `report_result` 报 `missing=BIND_repair_technician=STAFF` → 红 | 期望值改为 `BIND_repair_technician=STAFF` |
| `scripts/verify-2687.sh` | `20-24` + `ART` 赋值 | `ART` 固定 `docs/evidence/2687/...`，复跑覆盖归档 | 同 2690 | 引入 `ART_ROOT="${ARTIFACT_DIR:-docs/evidence/2687}"`，`ART="$ART_ROOT/<原名>"`（仅路径可覆盖，产物内容与断言不变） |

> `verify-2687.sh` 不在正文「待办」里，但属**同模式邻居**（AGENTS「Check the Neighbors」）：它与 2690/2540 是同一批把旧语义写死进断言的一次性 runner，不修则 `bash scripts/verify-2687.sh r3` 在 #3257 合入后必红。本单一并修，避免再开一单重复劳动。

#### 1.3 新增 `scripts/verify-3265.sh`（证据 runner，遵循 #3046）

- `source scripts/verify-lib.sh`；每个模式首行 `verify_lib_provenance 3265`、末行 `verify_lib_finish 3265`（对账合同 token，失败即 `RESULT: FAIL`）；
- 4 个模式对应 4 条合同行：`r1` 文档口径静态 + 扫描器自检；`r2` 2690 复跑（r1/r2/r5）；`r3` 2540 复跑（r1/r3/r4）；`r4` 2687 复跑（r3，含 handlers 测试）；
- 复跑子 runner 时**强制**落 `tmp/`：`OUT_DIR=tmp/verify-3265`（2690）、`ARTIFACT_DIR=tmp/verify-3265`（2687），**不得**覆盖 `docs/evidence/2690|2687` 归档；
- 重命令统一经子 runner 内部的 `heavy-run.sh`（host 锁只覆盖单条命令），本脚本自身不直接调 `go`；
- token 一律整数（`verify_lib_emit` 只接受 `NAME=<整数|->`）；子 runner 的非数字 token（如 `resolvedRole=…`）在本层归一成 `V*_..._IS_STAFF=1` 之类的整数断言。

### 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3265 --fresh`；确认 `#3257` 已 `done|ready`（未满足 → `holdon.sh hold --self-block --deps #3257`，不得开工）；
1. 改 `docs/spec/api/api.md` 两行（§1.1 a/b）；
2. 改 3 个一次性 runner（§1.2，共 9 处）；
3. 写 `scripts/verify-3265.sh`，用 `bash scripts/contract-tokens.sh --plan docs/evidence/3265/plan.md --checklist` 照抄 token，禁止手打；
4. 生成证据：`for r in r1 r2 r3 r4; do bash scripts/verify-3265.sh $r > docs/evidence/3265/<artifact> 2>&1; done` —— **首轮**因兄弟产物尚未齐全会按合同对账输出 `RESULT: FAIL`（预期），再整体复跑一遍使四条产物均为 `RESULT: PASS`（幂等；对账范围是整张合同）；
5. 写 `docs/evidence/3265/evidence.json`（4 行 `pass=true`）；
6. 提交 fix commit 后重跑第 4 步（证据必须 post-fix，`dirty=false`）；
7. `~/.config/opencode/scripts/pre-ready-check.sh`（独立 Issue，P5 承担全量）→ `exit 0` 后 `status:ready`。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md` 属 `AGENTS.md` §Core Documents 的 API 接口文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §10.18.4（`7752`）写 `repair_technician`→`repair_technician`，并称「无法识别/空值回落 `STAFF`（白名单 `NormalizeIAMRelationRole`）」；§10.18.7（`7819`）写 `iamRole = NormalizeIAMRelationRole(ToIAMRole(roleTemplate))` + 同款回落 | 两处改写为「写侧白名单恰好 4 值 `OWNER`/`ADMIN`/`STAFF`/`member`」「`repair_technician` → `STAFF`，技师身份只写 `functional_roles`」「未知码 fail-closed（`ErrInvalidIAMRelationRole`），不再静默回落」；具体行文见 §1.1 | #3257 已把写侧收口为 fail-closed（实现与旧文档**相反**）；旧文描述的 `NormalizeIAMRelationRole` 已被删除，文档继续照抄会让读者按不存在的函数与相反语义实现 |

> 本单 Issue 正文无字面 `## Core Update` 标题，但其「背景」逐条给出目标文档、修改内容（两处表格）与原因（#3257 已实现新口径、旧文相反），与本节等价；本节为流程要求的机器可读形态。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 api.md §10.18.4/§10.18.7 口径与新实现一致，且旧口径零残留 | `docs/spec/api/api.md` | `bash scripts/verify-3265.sh r1` | 仓库当前 HEAD（#3257 已合入） | 文档（仓库内 Markdown） | `DOC_NORMALIZE_HITS=0`、`DOC_TECH_SELF_MAP_HITS=0`、`DOC_WHITELIST_4VALUE_LINES=2`、`DOC_TECH_FNROLE_LINES=2`、`DOC_RESOLVE_REFS=2`、`DOC_RESOLVE_FUNC=1`、`DOC_SCANNER_SELFTEST=1` | `docs/evidence/3265/R1-api-md.txt` |
| R2 `verify-2690.sh` 对新写侧判定可复跑（r1 纯函数 / r2 写入口 / r5 写路径） | `scripts/verify-2690.sh`、`scripts/verify-3265.sh` | `bash scripts/verify-3265.sh r2` | 一次性历史 runner 复跑（`OUT_DIR=tmp/verify-3265`，不覆盖归档） | backend / Go test（`-run` 定向 + 静态清点） | `V2690_R1_PASS=1`、`V2690_R1_CANON_ACCEPT=4`、`V2690_R1_NONCANON_REJECT=8`、`V2690_R2_PASS=1`、`V2690_R2_REJECTED=32`、`V2690_R2_HTTP_CALLS=0`、`V2690_R5_PASS=1`、`V2690_R5_RESOLVE_ENTRYPOINTS=4` | `docs/evidence/3265/R2-verify-2690.txt` |
| R3 `verify-2540.sh` 对激活/导入口径可复跑（r1 技师映射 / r3 静态 fail-closed / r4 文档口径） | `scripts/verify-2540.sh`、`scripts/verify-3265.sh` | `bash scripts/verify-3265.sh r3` | 一次性历史 runner 复跑（stdout，无归档覆盖） | backend / Go test（`-run` 定向）+ 静态 | `V2540_R1_PASS=1`、`V2540_R1_TECH_BIND_STAFF=1`、`V2540_R1_TECH_TEMPLATE_REPAIR=1`、`V2540_R3_PASS=1`、`V2540_R3_RESOLVE_FUNC=1`、`V2540_R3_NORMALIZE_FUNC=0`、`V2540_R4_PASS=1`、`V2540_R4_DOC_RESOLVE=1`、`V2540_R4_DOC_NORMALIZE=0` | `docs/evidence/3265/R3-verify-2540.txt` |
| R4 `verify-2687.sh` 对邀请绑定口径可复跑（r3：技师 bind=STAFF） | `scripts/verify-2687.sh`、`scripts/verify-3265.sh` | `bash scripts/verify-3265.sh r4` | 一次性历史 runner 复跑（`ARTIFACT_DIR=tmp/verify-3265`，不覆盖归档）；handlers 测试库 `tuneloop_test_2687` | backend / Go test（handlers，真实测试库） | `V2687_R3_PASS=1`、`V2687_R3_BIND_TECH_STAFF=1`、`V2687_R3_NON_WHITELIST=0`、`V2687_R3_BIND_TOTAL=7` | `docs/evidence/3265/R4-verify-2687.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 仓库内 `docs/spec/api/api.md` 真身 + 由它派生的两份临时副本（一份追加旧口径行用于扫描器自检） | `bash scripts/verify-3265.sh r1`（内部只用 `grep -cE` 与 `git grep`，无网络/无 DB） | `docs/evidence/3265/R1-api-md.txt`（文本，provenance + token + RESULT） |
| R2 | 纯函数表驱动（4 规范值 + 8 非规范值）、4 个 IAMClient 角色写入口 × 8 非法输入 = 32 次拒绝、写路径静态清点 | `bash scripts/verify-2690.sh r1` / `r2` / `r5`（由 `scripts/verify-3265.sh r2` 依次调用；`go test ./services -run` 定向） | `docs/evidence/3265/R2-verify-2690.txt`（文本） |
| R3 | `TestActivateUser2540_RoleMapping` 7 用例（含技师）、`role_templates.go` 静态结构、api.md 文档口径 | `bash scripts/verify-2540.sh r1` / `r3` / `r4`（由 `scripts/verify-3265.sh r3` 调用） | `docs/evidence/3265/R3-verify-2540.txt`（文本） |
| R4 | `bindRoleCases2687` 7 条邀请角色用例（`repair_technician` 期望 `STAFF`）；测试库 `tuneloop_test_2687` | `bash scripts/verify-2687.sh r3`（由 `scripts/verify-3265.sh r4` 调用，`-run 'TestBindInvitee_NormalizesIAMRelationRole_2687'`） | `docs/evidence/3265/R4-verify-2687.txt`（文本） |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（provenance 由 `contract-tokens.sh --verify` 断言）。
- row count：四条产物各恰好 1 条 `RESULT:` 尾行；R1 扫描器自检恰好 1 组（注入 2 处旧口径 → 两个计数都变 1）。
- ID set：R1 `{DOC_NORMALIZE_HITS, DOC_TECH_SELF_MAP_HITS, DOC_WHITELIST_4VALUE_LINES, DOC_TECH_FNROLE_LINES, DOC_RESOLVE_REFS, DOC_RESOLVE_FUNC, DOC_SCANNER_SELFTEST}`；R2 `{V2690_R1_PASS, V2690_R1_CANON_ACCEPT, V2690_R1_NONCANON_REJECT, V2690_R2_PASS, V2690_R2_REJECTED, V2690_R2_HTTP_CALLS, V2690_R5_PASS, V2690_R5_RESOLVE_ENTRYPOINTS}`；R3 `{V2540_R1_PASS, V2540_R1_TECH_BIND_STAFF, V2540_R1_TECH_TEMPLATE_REPAIR, V2540_R3_PASS, V2540_R3_RESOLVE_FUNC, V2540_R3_NORMALIZE_FUNC, V2540_R4_PASS, V2540_R4_DOC_RESOLVE, V2540_R4_DOC_NORMALIZE}`；R4 `{V2687_R3_PASS, V2687_R3_BIND_TECH_STAFF, V2687_R3_NON_WHITELIST, V2687_R3_BIND_TOTAL}`；不得出现计划外 token。
- language：产物内说明行中文/英文均可，token 行与 `RESULT:` 行必须逐字一致。
- derived values：`DOC_TECH_FNROLE_LINES` = 含 `技师身份只写` 的行数（两处改写各 1）；`DOC_WHITELIST_4VALUE_LINES` = 含精确串 `OWNER` / `ADMIN` / `STAFF` / `member` 的行数（2）；`V2690_R2_REJECTED` 取自用例自断言的 32（4 入口 × 8 非法输入）。
- provenance：产物必须由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 文件）。
- negative：R1 的 `DOC_SCANNER_SELFTEST` 必须证明判据能抓到回归（注入后计数 = 1）；R2/R3/R4 的负例见 `### Evidence Contract` 负例列，且任一子 runner 的 `RESULT: FAIL` 必须使本行 FAIL（不得吞错、不得 skip）。

## Input Truth & Tool Preflight

- **Source of truth**：① 写侧语义以 `origin/issue-3257`（合入后为 `origin/develop`）的 `backend/services/role_templates.go` / `iam_client.go` 为准；② 文档旧口径以 `docs/spec/api/api.md` 当前 2 行为准；③ 一次性 runner 的期望值以 `origin/issue-3257` 中被翻转的测试源码为准（`role_templates_2690_test.go`、`iam_client_bind_role_2690_test.go`、`user_activate_role_2540_test.go`、`staff_invite_role_2687_test.go`）。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git grep -n 'ResolveIAMRelationRole\|NormalizeIAMRelationRole' origin/develop -- 'backend/**/*.go' 'scripts/*.sh' 'docs/spec/api/api.md'`；若 `origin/develop` 与 §0 表不一致（例如 #3257 Rev 3 改名/改口径）→ 停止并按 `plan_gap` 回 Architect，**不猜**。
- **损坏输入拒绝**：`grep -c` 为 0 时不当作「干净」——R1 先断言两处改写行**存在**（`DOC_RESOLVE_REFS=2`），再断言旧口径为 0；子 runner 缺失/不可执行 → 直接非 0（不 `|| true`）。
- **工具预检**：`bash scripts/contract-tokens.sh --plan docs/evidence/3265/plan.md --checklist` 与 `--lint-plan` 在写 runner 前执行；`go test -run` 选择器先在 heavy 上 `-list` 确认非空（R2 期望 2 个顶层用例、R3 期望 1 个、R4 期望 1 个），零匹配即判红。
- **核心文档一致性**：命中 `docs/spec/api/api.md` → 已在 `## Core Update` 逐条登记；`AGENTS.md` 其余 Core Documents（`ui.md`/`cases.md`/`iam.md` 等）不涉及关系角色写侧口径，无冲突。
- **检查模块选择**：`bash scripts/select-checks.sh --tags "api-contract,docs" --files "docs/spec/api/api.md,scripts/verify-2690.sh,scripts/verify-2540.sh,scripts/verify-2687.sh,scripts/verify-3265.sh" --list` → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。其中 `api-path-check` 与 `contract-check` 经内容判定不适用（无前端/无 API 调用改动、API 契约字段与状态码不变），记录 `SKIP:NOT_APPLICABLE api-path-check`、`SKIP:NOT_APPLICABLE contract-check`；`WARN:CHECK_UNKNOWN_TAG docs` 记录于此（非管线标签，按 baseline 三模块执行）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**（#3257 写侧 fail-closed 口径）。矩阵里出现的「旧口径」只作被清理对象（`historical_baseline`），不作为验收依据 | Architect（本单） | `origin/issue-3257` 实现 + Owner 2026-12-10 方案 A 裁定（D-11/D-14） | 若审计认为应保留旧口径 → 回 Architect，本单 abort 并另立合同 |
| D2 一次性 runner 处理方式 = **(a) 改写为新实现断言**（非归档标注） | Architect（本单） | 正文「待办 2」二选一；选 (a) 因：仓库不应长期保留与当前语义**相反**的可执行断言（AGENTS「语义变更」规则 3 只允许在显式 scope 下保留），且本单目标即「旧口径残留清理」；改后仍保留历史归档产物不动 | 若实现期发现改写成本失控（例如某 runner 依赖已删除的整组测试）→ 该 runner 单独改走 (b)（头注释标注「历史归档，不复跑」+ 子命令 `exit 3`），并在 Work Summary 说明，不改其他行 |
| D3 复跑不得覆盖归档：`docs/evidence/2690|2540|2687` 的产物是已关闭 Issue 的证据快照 | Architect（本单） | 2690 走既有 `OUT_DIR`；2687 新增 `ARTIFACT_DIR`（仅改路径推导）；2540 只写 stdout | 若某 runner 无法在不覆盖的前提下复跑 → 该行改用「直接跑其底层 `go test -run`」取证，并在计划外说明（须 Architect 追加行，不得静默替换） |
| D4 `verify-2687.sh` 纳入本单（正文未列） | Architect（本单） | 邻居扫描证明它属同模式漂移（`BIND_repair_technician=repair_technician` 与 #3257 翻转后的 `bind=STAFF` 相反） | 若审计认为应另立 Issue → 本单仍需修该行（否则该 runner 在 #3257 合入后必红），或另立后本单 R4 降级为直接 `go test` 取证（须回 Architect 改合同） |
| D5 全量回归归属：本单是独立 Issue（正文无 `Parent:`），`go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例与静态清点 | Architect（本单） | `pre-ready-check.sh` 的 P5 定义 | 合同行不得出现全量套件命令；P5 失败按 `plan_gap` 回 Architect |
| D6 合同证据需**两轮**生成（首轮兄弟产物缺失会对账红） | Architect（本单） | `verify_lib_finish` → `contract-tokens.sh --verify` 校验整张合同 | 若 /work 只跑一轮即判 `RESULT: FAIL` → 按 §2 第 4 步复跑；仍红则按合同 token 对账（`MISS:`/`MISMATCH:`）定位，不得手改产物 |

## Out of Scope

- **不改产品代码**（`backend/**`）：写侧收口属 #3257；本单只同步文档与一次性 runner 断言。
- **不改 API 契约**：状态码、字段名、成功响应结构一律不变；本单不新增/删除端点（`scripts/api-endpoint-check.sh` 无新增引用）。
- **不改 `7818` 行（激活模板 legacy 兜底 `site_member`）与 `8090` 行（商户管理员 → `OWNER`）**：二者与新口径不冲突（见 §1.1 c）。
- **不改 `docs/ops/user-cache-reconcile.md`**：#3257 已同步，且为非核心文档。
- **不改 `docs/evidence/2690|2540|2687` 归档产物**（D3）。
- **不改 `scripts/tests/verify-runners-allowlist.txt`**：三个 runner 本就在冻结清单内，本单不新增条目（#3046「只减不增」）。
- **不为 `verify-2703/2849/2949` 追加断言**：邻居扫描确认它们断言的是**业务角色**（`users.roles` 镜像、`user_type`、doc 角色枚举），与 IAM 关系角色无关，不在本单扩张。
- **不跑全量 `go test ./...`** 作为合同行（D5）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3265.sh r1 > docs/evidence/3265/R1-api-md.txt 2>&1` | `docs/evidence/3265/R1-api-md.txt` | `DOC_NORMALIZE_HITS=0`、`DOC_TECH_SELF_MAP_HITS=0`、`DOC_WHITELIST_4VALUE_LINES=2`、`DOC_TECH_FNROLE_LINES=2`、`DOC_RESOLVE_REFS=2`、`DOC_RESOLVE_FUNC=1`、`DOC_SCANNER_SELFTEST=1` | `0` / `0` / `2` / `2` / `2` / `1` / `1` | 把任一旧口径句（`repair_technician`→`repair_technician` 与 `NormalizeIAMRelationRole`）写回 api.md → 对应 `DOC_*_HITS` 变 1，`RESULT: FAIL`；把扫描器改成恒 0 → `DOC_SCANNER_SELFTEST` 变 0 | dev |
| R2 | `bash scripts/verify-3265.sh r2 > docs/evidence/3265/R2-verify-2690.txt 2>&1` | `docs/evidence/3265/R2-verify-2690.txt` | `V2690_R1_PASS=1`、`V2690_R1_CANON_ACCEPT=4`、`V2690_R1_NONCANON_REJECT=8`、`V2690_R2_PASS=1`、`V2690_R2_REJECTED=32`、`V2690_R2_HTTP_CALLS=0`、`V2690_R5_PASS=1`、`V2690_R5_RESOLVE_ENTRYPOINTS=4` | `1` / `4` / `8` / `1` / `32` / `0` / `1` / `4` | 把 r1 选择器改回 `TestNormalizeIAMRelationRole_2690` → 零匹配守卫判红 → `V2690_R1_PASS` 变 0、`V2690_R1_CANON_ACCEPT` 缺失；把 r5 断言改回 `NormalizeIAMRelationRole(role)` → `V2690_R5_RESOLVE_ENTRYPOINTS` 变 0 | dev |
| R3 | `bash scripts/verify-3265.sh r3 > docs/evidence/3265/R3-verify-2540.txt 2>&1` | `docs/evidence/3265/R3-verify-2540.txt` | `V2540_R1_PASS=1`、`V2540_R1_TECH_BIND_STAFF=1`、`V2540_R1_TECH_TEMPLATE_REPAIR=1`、`V2540_R3_PASS=1`、`V2540_R3_RESOLVE_FUNC=1`、`V2540_R3_NORMALIZE_FUNC=0`、`V2540_R4_PASS=1`、`V2540_R4_DOC_RESOLVE=1`、`V2540_R4_DOC_NORMALIZE=0` | 全 `1`，`V2540_R3_NORMALIZE_FUNC=0`、`V2540_R4_DOC_NORMALIZE=0` | 把 r3 的静态断言换回 `grep -c '^func NormalizeIAMRelationRole('` → `V2540_R3_RESOLVE_FUNC` 变 0；把 api.md 的 `ResolveIAMRelationRole` 删掉 → `V2540_R4_DOC_RESOLVE` 变 0 | dev |
| R4 | `bash scripts/verify-3265.sh r4 > docs/evidence/3265/R4-verify-2687.txt 2>&1` | `docs/evidence/3265/R4-verify-2687.txt` | `V2687_R3_PASS=1`、`V2687_R3_BIND_TECH_STAFF=1`、`V2687_R3_NON_WHITELIST=0`、`V2687_R3_BIND_TOTAL=7` | `1` / `1` / `0` / `7` | 把 `verify-2687.sh` 该行期望改回 `BIND_repair_technician=repair_technician` → `report_result` 报 `missing=` → `V2687_R3_PASS` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3265/R1-api-md.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3265/R2-verify-2690.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3265/R3-verify-2540.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3265/R4-verify-2687.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- `docs/spec/api/api.md`（§10.18.4 / §10.18.7 两行口径同步）
- `scripts/verify-2690.sh`（r1/r2/r5 断言改为新实现；头注释写明复跑用 `OUT_DIR` 不覆盖归档）
- `scripts/verify-2540.sh`（r1 补技师 token；r3/r4 静态与文档断言改为 fail-closed 口径）
- `scripts/verify-2687.sh`（r3 期望技师 bind=STAFF；新增 `ARTIFACT_DIR` 路径覆盖）
- `scripts/verify-3265.sh`（新增证据 runner：r1/r2/r3/r4）
- `docs/evidence/3265/plan.md`（本计划）
- `docs/evidence/3265/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3265/R1-api-md.txt`
- `docs/evidence/3265/R2-verify-2690.txt`
- `docs/evidence/3265/R3-verify-2540.txt`
- `docs/evidence/3265/R4-verify-2687.txt`
- `docs/evidence/3265/pre-ready-3265.json`（持久 gate 报告）

### Workload

- Size: M
- Basis: 5 个实现/脚本文件（1 文档 + 3 修复的 runner + 1 新增 runner）+ 4 条合同行；无迁移、无 API 契约变更、无新增外部依赖（复跑复用既有 tests/runner）
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017*

