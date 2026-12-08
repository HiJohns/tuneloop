## Accepted Plan (Rev 1)

Issue: #3185 — [Follow-up of #3184] migrate.sh 主组织解析残留缺口：多 primary 静默取首个 / 无分页 / 单组织回退 / 无回归夹具
Checks-Index: v1

> 角色：Chief Architect（PLAN MODE）。本计划不修改任何业务代码；实现由 `/work` 执行。
> 复核对象：`origin/develop` 上的 `scripts/migrate.sh`（#3184 合入版 `6a9e96e4b`，`git show origin/develop:scripts/migrate.sh`）。
> 语义权威：`backend/services/iam_client.go:585-655`（`ResolveNamespacePrimaryOrg` + `PrimaryOrgConfigError`，`is_primary` 恰好 1 个）、`backend/services/iam_client.go:520-573`（组织列表分页常量与循环）。
> 外部契约（beaconiam，只读核对，不在本仓改）：`internal/handler/org_handler.go:592-668`（组织列表返回 `organizations` / `total` / `page` / `page_size`，固定 `ORDER BY created_at DESC`）、`internal/handler/org_handler.go:764-833`（组织用户列表不分页、返回 `users` + `total`）。

### 现状（historical_baseline）

| 缺口 | 当前实现（`origin/develop` `scripts/migrate.sh`） | 后果 |
|------|-----------------------------------------------|------|
| G1 多 primary | `primary = [o for o in orgs if o.get('is_primary')]` 后直接 `print(primary[0].get('id',''))` | 静默挑第一个组织，把 `cus_perm` 写到错误对象，且无回滚 |
| G2 无分页 | 单次请求 `page_size=100`，仅解析第一页 | 组织数大于 100 时 `is_primary`（最早创建的组织）落在最后一页 → 解析失败，dry-run/apply 都跑不起来 |
| G3 单组织回退 | `elif len(orgs) == 1: print(orgs[0].get('id',''))` | 唯一可见组织可能不是主组织 → 把权限写到错误组织，等于重新引入 #3184 的「猜一个 ID」 |
| G4 无回归夹具 | `git show --stat 6a9e96e4b` 仅 `scripts/migrate.sh`（+37/−4）；既有 `scripts/tests/test_migrate_2490.sh` 全走 `--fixture` 离线短路 | 第 1–3 步网络路径零覆盖，同类退化无法红绿 |

目标判定（target_semantics，与 Go 服务同口径）：`is_primary` **恰好 1 个** 才算解析成功；0 个或多个 → 显式失败并列出候选，不猜、不回退、不发写请求。组织列表必须按 `total` 翻页取全；累计不足 `total` 时显式失败，不静默截断。

### 实现步骤

**S1 — 分页取全组织列表（替换 `[2/4]` 的解析块）**

在 token 获取与 `NS_ID` 提取之后，用一个循环替换现有单次请求：

1. 常量：`ORG_PAGE_SIZE=100`、`ORG_PAGE_MAX=100`（与 Go 服务同为「有界翻页 + 显式失败」，不镜像其 1000/100 的具体取值）。
2. 每页 URL 形如 `/api/v1/organizations` 加查询参数 `namespace_id`、`page`、`page_size`（沿用现有 `curl -sf` + `Authorization: Bearer` 调用方式；无 METHOD 前缀仅为避免本仓端点注册表误判，实际仍为 HTTP GET）。
3. 每页响应经 python 解析出 `total` 与该页 `organizations`，按 `id` 去重后追加到累加文件（累加文件放 `$PROJECT_ROOT/tmp`，沿用 `mktemp` + `trap` 清理）。
4. 停止条件：累计唯一组织数 `>= total`，或该页返回 0 条。达到 `ORG_PAGE_MAX` 仍未取全 → `ORG_PAGINATION_ABORTED=1` + 失败（exit 1）。
5. 循环结束若 `total > 0` 且累计数 `< total` → `ORG_LIST_TRUNCATED=1` + 失败（exit 1）。
6. 无论成功失败，输出机器可读键 `ORG_TOTAL=`、`ORG_PAGES=`、`ORG_FETCHED=`。

**S2 — 严格解析主组织（删除猜测路径）**

对累加后的组织集合做一次 python 判定，只接受恰好一个 `is_primary` 且其 `id` 非空：

| 情况 | 输出键 | 退出码 | 写请求 |
|------|--------|--------|--------|
| 恰好 1 个且 id 非空 | `PRIMARY_ORG_COUNT=1`、`PRIMARY_ORG_ID=<id>`，`NS_ORG_ID=<id>` 供后续步骤使用 | 0（继续） | 允许 |
| 0 个 | `PRIMARY_ORG_COUNT=0`、`PRIMARY_ORG_NONE=1`、逐行 `CANDIDATE_ORG id=<id> name=<name> is_primary=true 或 is_primary=false` | 1 | 禁止 |
| 多于 1 个 | `PRIMARY_ORG_COUNT=<n>`、`PRIMARY_ORG_MULTIPLE=1`、逐行 `CANDIDATE_ORG ...` | 1 | 禁止 |
| 1 个但 id 为空 | `PRIMARY_ORG_EMPTY_ID=1` | 1 | 禁止 |

- 删除 `elif len(orgs) == 1` 单组织回退分支。
- 所有失败分支统一输出 `DB_WRITES=0` 与 `RESULT: FAIL`（与 #2490 的 `DB_WRITES` 口径一致），并在人可读行里带上 `namespace=<ns-id>` 与候选清单。
- `NS_ORG_ID` 名称与下游第 3/4 步（用户列表、`customer-permissions` PUT）保持不变，避免牵连 #2490 闸门。
- 脚本头 `# >>> usage` 区补登新增机器可读键与退出码（G1/G2/G3 = 1；输入畸形仍 3；参数错误仍 2）。

**S3 — 新增离线回归夹具（G4）**

新增 `scripts/tests/test_migrate_3184.sh`，只用 PATH 注入的 `curl` 影子，不引入新脚本 flag、不联网、不碰真实 IAM：

- 影子脚本生成在用例自己的 `tmp/` 目录并置于 `PATH` 首位；它读取用例导出的参数（组织总数、主组织所在页、主组织 id、是否返回空页、用户行）生成响应 JSON，并把每次调用的 `METHOD PATH` 追加到日志，供「不得请求用户列表」的负例断言使用。
- 影子必须模拟 `curl -sf` 语义：未匹配的路径返回非 0 且不输出正文（这样 #3184 之前的脚本请求 `organizations/<namespace-id>/users` 会自然 404 失败）。
- 用例把被测脚本复制到 `tmp` 下的临时目录再执行（`SCRIPT_DIR` 随之改变），从而杜绝仓库内 `.env` 覆盖测试环境变量，并让脚本的 `tmp/` 落到用例目录内随用例清理。
- 参数：`--case g1|g2|g3|redgreen|suite2490`（默认全部）、`--out FILE`（同时写 stdout 与文件，首行写 provenance）、`--migrate PATH`（默认 `scripts/migrate.sh`）。
- `--out` 首行固定 `# build=<build> # commit=<sha> # dirty=false`（取 `EVIDENCE_BUILD` / `EVIDENCE_COMMIT` 环境变量，缺省用 `git rev-parse`），供 `pre-ready` P14 校验。
- 输出固定为「大写子用例前缀的键 + 末行 `RESULT: PASS`」；用例内部对被试脚本的**非 0 退出**是预期结果，只有断言不符才计入 `FAIL`。

**S4 — 红绿实证**

| 运行对象 | 夹具 | 预期 |
|----------|------|------|
| `6a9e96e4b^:scripts/migrate.sh`（#3184 之前） | g2 分页夹具 | 请求 `organizations/11111111-1111-1111-1111-111111111111/users`（把 namespace.id 当 org id）→ 404 → 非 0 退出 |
| `6a9e96e4b:scripts/migrate.sh`（#3184 合入版） | g1 多 primary 夹具 | 静默取第一个 primary 并继续（exit 0）→ G1 缺陷可复现 |
| 同上 | g2 分页夹具 | 第一页无 primary 且 `len(orgs)==100` → 解析失败（exit 1）→ G2 缺陷可复现 |
| 本单修复版 | g1 / g2 / g3 | 全部按 target_semantics 断言通过 |

git 引用不可解析时用例必须显式 `FAIL`（`RED_REF_UNAVAILABLE=1`），不得静默跳过。

**S5 — #2490 不回归**

`--case suite2490` 直接执行既有 `scripts/tests/test_migrate_2490.sh`（`--fixture` 离线短路路径不变），断言 `SUMMARY pass=n fail=0` 且 exit 0；本单不改任何既有键与退出码。

**S6 — 证据与 gate**

在 fix commit 之后生成 `docs/evidence/3185/` 下的 5 个 artifact（见合同）与 `evidence.json`，然后运行 `pre-ready-check.sh`，将报告的 `docs/evidence/3185/pre-ready-3185.json` 一并提交。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| G1 多 primary 显式失败并列出候选 | `scripts/migrate.sh` `scripts/tests/test_migrate_3184.sh` | `bash scripts/tests/test_migrate_3184.sh --case g1 --out docs/evidence/3185/R1-multi-primary.txt` | 夹具 2 个 `is_primary=true` 组织 | Linux shell（离线 curl 影子） | 被试脚本 exit 1，输出 `PRIMARY_ORG_MULTIPLE=1`、`PRIMARY_ORG_COUNT=2`、2 行 `CANDIDATE_ORG`、`DB_WRITES=0`，且不请求组织用户列表 | R1 |
| G2 按 total 翻页取全并解析第 3 页的主组织 | `scripts/migrate.sh` `scripts/tests/test_migrate_3184.sh` | `bash scripts/tests/test_migrate_3184.sh --case g2 --out docs/evidence/3185/R2-pagination.txt` | 夹具 total=250，主组织位于第 3 页；另有截断页与超页数两个子夹具 | Linux shell（离线 curl 影子） | 成功子夹具 exit 0 且 `ORG_PAGES=3`、`ORG_FETCHED=250`、`PRIMARY_ORG_ID=org-primary-201`、`PLAN_UPDATES=1`；截断子夹具 `ORG_LIST_TRUNCATED=1` exit 1；超页数子夹具 `ORG_PAGINATION_ABORTED=1` exit 1 | R2 |
| G3 无 primary 时不回退单组织 | `scripts/migrate.sh` `scripts/tests/test_migrate_3184.sh` | `bash scripts/tests/test_migrate_3184.sh --case g3 --out docs/evidence/3185/R3-no-primary.txt` | 夹具 total=1 且唯一组织 `is_primary=false` | Linux shell（离线 curl 影子） | 被试脚本 exit 1，输出 `PRIMARY_ORG_NONE=1`、`PRIMARY_ORG_COUNT=0`、1 行 `CANDIDATE_ORG`、`DB_WRITES=0`，且不请求组织用户列表 | R3 |
| G4 红绿实证（旧版失败 / 新版通过） | `scripts/tests/test_migrate_3184.sh` | `bash scripts/tests/test_migrate_3184.sh --case redgreen --out docs/evidence/3185/R4-redgreen.txt` | git 历史版本 `6a9e96e4b^`、`6a9e96e4b` 与本单修复版同夹具 | Linux shell（离线 curl 影子） | 旧版分别因 namespace-id 当 org-id、无分页而失败，修复版全部断言通过 | R4 |
| #2490 安全闸门不回归 | `scripts/tests/test_migrate_3184.sh` | `bash scripts/tests/test_migrate_3184.sh --case suite2490 --out docs/evidence/3185/R5-migrate-2490.txt` | 既有 `--fixture` 离线套件 | Linux shell | `MIGRATE_2490_EXIT=0`、`MIGRATE_2490_FAIL_COUNT=0` | R5 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 多 primary 守卫 | 影子响应 total=2、两条 `is_primary=true`（`org-a`、`org-b`）；namespace id `11111111-1111-1111-1111-111111111111` | `scripts/migrate.sh` 第 2 步解析（真实迁移入口的同一段代码） | `docs/evidence/3185/R1-multi-primary.txt` |
| R2 分页取全 | 影子响应 total=250、每页 100 条、主组织 `org-primary-201` 在第 3 页；截断子夹具第 2 页起空页；超页数子夹具 total=100000 且页页满 | 同上解析循环 | `docs/evidence/3185/R2-pagination.txt` |
| R3 无 primary 不回退 | 影子响应 total=1、唯一组织 `org-child` 非 primary | 同上解析判定 | `docs/evidence/3185/R3-no-primary.txt` |
| R4 红绿 | 同 R1/R2 夹具，分别喂 `6a9e96e4b^` 与 `6a9e96e4b` 版本脚本 | 同上入口（历史版本） | `docs/evidence/3185/R4-redgreen.txt` |
| R5 #2490 不回归 | 既有离线夹具（空 email、畸形行、`--confirm-rows` 三态） | `scripts/tests/test_migrate_2490.sh` | `docs/evidence/3185/R5-migrate-2490.txt` |

### Assertions

- headers: artifact 首行逐字为 `# build=<build> # commit=<sha> # dirty=false`；第二行 `CASE=<case>`。
- row count: R1 至少 8 个键行；R2 至少 16 个键行；R3 至少 7 个键行；R4 至少 8 个键行；R5 至少 3 个键行。
- ID set: 每个 artifact 末行恰为 `RESULT: PASS`；无 `FAIL:` 行。
- derived values: R2 的 `ORG_PAGES` 必须等于 ceil(250/100)=3；`ORG_FETCHED` 必须等于 250（去重后）。
- language: 输出为 ASCII 键名 + 英文句；允许人名/组织名 fixture 值。
- provenance: build 含 fix commit 短码，`dirty=false`，且 evidence.json 的 `commit` 与本轮 fix commit 相同。
- negative: R1/R3 不得出现 `ACTION=UPDATE`、不得出现任何组织用户列表请求日志；R2 成功子夹具不得出现 `ORG_LIST_TRUNCATED=1`，且不得以 namespace id 请求组织用户列表；R5 不得出现 `FAIL:` 行。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_migrate_3184.sh --case g1 --out docs/evidence/3185/R1-multi-primary.txt` | `docs/evidence/3185/R1-multi-primary.txt` | `VERIFY` 脚本内部逐键比对；gate 侧 `grep -qx` 断言 `G1_EXIT=1`、`G1_PRIMARY_ORG_MULTIPLE=1`、`G1_PRIMARY_ORG_COUNT=2`、`G1_CANDIDATE_COUNT=2`、`G1_USERS_REQUEST=0`、`G1_DB_WRITES=0`、末行 `RESULT: PASS` | `G1_EXIT=1 G1_PRIMARY_ORG_MULTIPLE=1 G1_PRIMARY_ORG_COUNT=2 G1_CANDIDATE_COUNT=2 G1_USERS_REQUEST=0 G1_DB_WRITES=0 RESULT: PASS` | `G1_USERS_REQUEST` 非 0 或 `G1_EXIT` 非 1 即判定失败（猜测路径复活） | dev |
| R2 | `bash scripts/tests/test_migrate_3184.sh --case g2 --out docs/evidence/3185/R2-pagination.txt` | `docs/evidence/3185/R2-pagination.txt` | gate 侧 `grep -qx` 断言 `G2_SUCCESS_EXIT=0`、`G2_SUCCESS_ORG_PAGES=3`、`G2_SUCCESS_ORG_TOTAL=250`、`G2_SUCCESS_ORG_FETCHED=250`、`G2_SUCCESS_PRIMARY_ORG_ID=org-primary-201`、`G2_SUCCESS_PLAN_UPDATES=1`、`G2_TRUNC_EXIT=1`、`G2_TRUNC_ORG_LIST_TRUNCATED=1`、`G2_ABORT_EXIT=1`、`G2_ABORT_ORG_PAGINATION_ABORTED=1`、末行 `RESULT: PASS` | `G2_SUCCESS_ORG_PAGES=3 G2_SUCCESS_ORG_FETCHED=250 G2_TRUNC_ORG_LIST_TRUNCATED=1 G2_ABORT_ORG_PAGINATION_ABORTED=1 RESULT: PASS` | 出现 `G2_SUCCESS_NS_ID_USERS_REQUEST=1` 或缺失 `ORG_LIST_TRUNCATED` 键即失败（静默截断） | dev |
| R3 | `bash scripts/tests/test_migrate_3184.sh --case g3 --out docs/evidence/3185/R3-no-primary.txt` | `docs/evidence/3185/R3-no-primary.txt` | gate 侧 `grep -qx` 断言 `G3_EXIT=1`、`G3_PRIMARY_ORG_NONE=1`、`G3_PRIMARY_ORG_COUNT=0`、`G3_CANDIDATE_COUNT=1`、`G3_USERS_REQUEST=0`、`G3_DB_WRITES=0`、末行 `RESULT: PASS` | `G3_EXIT=1 G3_PRIMARY_ORG_NONE=1 G3_PRIMARY_ORG_COUNT=0 G3_CANDIDATE_COUNT=1 G3_USERS_REQUEST=0 G3_DB_WRITES=0 RESULT: PASS` | `G3_EXIT` 非 1（回退单组织）或 `G3_USERS_REQUEST` 非 0 即失败 | dev |
| R4 | `bash scripts/tests/test_migrate_3184.sh --case redgreen --out docs/evidence/3185/R4-redgreen.txt` | `docs/evidence/3185/R4-redgreen.txt` | gate 侧 `grep -qx` 断言 `RED_PRE_3184_EXIT=1`、`RED_PRE_3184_NS_ID_USERS_REQUEST=1`、`RED_PRE_3185_G1_EXIT=0`、`RED_PRE_3185_G2_EXIT=1`、`GREEN_ALL=1`、末行 `RESULT: PASS` | `RED_PRE_3184_EXIT=1 RED_PRE_3185_G1_EXIT=0 RED_PRE_3185_G2_EXIT=1 GREEN_ALL=1 RESULT: PASS` | 出现 `RED_REF_UNAVAILABLE=1` 或 `GREEN_ALL` 非 1 即失败（红绿不成立或静默跳过） | dev |
| R5 | `bash scripts/tests/test_migrate_3184.sh --case suite2490 --out docs/evidence/3185/R5-migrate-2490.txt` | `docs/evidence/3185/R5-migrate-2490.txt` | gate 侧 `grep -qx` 断言 `MIGRATE_2490_EXIT=0`、`MIGRATE_2490_FAIL_COUNT=0`、末行 `RESULT: PASS` | `MIGRATE_2490_EXIT=0 MIGRATE_2490_FAIL_COUNT=0 RESULT: PASS` | 出现 `MIGRATE_2490_FAIL_COUNT` 非 0 或 `FAIL:` 行即失败（#2490 闸门回归） | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3185/R1-multi-primary.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3185/R2-pagination.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3185/R3-no-primary.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3185/R4-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3185/R5-migrate-2490.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| 维度 | 内容 |
|------|------|
| symptom | 多 `is_primary` 时静默选第一个；组织数大于 100 时解析直接失败；仅 1 个非主组织时回退到该组织，把 `cus_perm` 写到错误对象 |
| trigger | 真实执行 `--yes --confirm-rows N`，且 IAM 命名空间存在多个主组织、组织数超过一页、或唯一可见组织不是主组织 |
| root cause | #3184 只把「namespace.id 当 org.id」换成「列表里找 is_primary」，但沿用了单请求 + 取首元素 + 单组织兜底三条猜测路径，未对齐 `ResolveNamespacePrimaryOrg` 的「恰好 1 个」不变量 |
| test blind spot | 既有 `test_migrate_2490.sh` 全部走 `--fixture` 短路，第 1–3 步网络路径零覆盖；#3184 合入时无新增测试，`git show --stat` 仅脚本一个文件 |
| same-class paths | `scripts/report-merchant-direct-role-drift-2462.sh`、`scripts/` 下其他直连 IAM 的运维脚本仍需扫描是否存在同样的「单请求 + 取首元素」；本单在 Work Summary 记录扫描结果（`grep -rn is_primary scripts/`） |
| fix layer | 脚本层（运维入口）：分页取全 + 严格唯一判定 + 显式失败键；不把 `is_primary` 语义下沉或改写 Go 服务判定 |
| red-green | 同一离线夹具分别喂 `6a9e96e4b^`、`6a9e96e4b`、本单修复版：旧版本必须失败，修复版必须通过（R4） |
| prevention | 夹具并入 pre-ready 的 affected-cmd；新增机器可读键（`ORG_TOTAL`/`ORG_PAGES`/`ORG_FETCHED`/`PRIMARY_ORG_*`）使失败可被 grep 断言，不再依赖人读英文错误行 |
| blast radius | 仅 `scripts/migrate.sh` 与新增测试；`--fixture` 路径、`--yes`/`--confirm-rows` 语义、`DB_WRITES` 键不改，#2490 套件必须仍全绿（R5） |

## Input Truth & Tool Preflight

- **Source of truth（实现基线）**：`origin/develop:scripts/migrate.sh`（含 #3184 修复）。实施前先 `git fetch origin --prune` 并从 `origin/develop` 切 `issue-3185`，禁止基于过期本地树改；`git show origin/develop:scripts/migrate.sh | sha256sum` 记录到 Work Summary。
- **语义权威**：`backend/services/iam_client.go:620-649`（恰好 1 个 primary，0/多/空 id 分别报错）、`:520-573`（有界翻页：满页且未达 total 继续）。
- **外部契约核对（beaconiam，只读）**：组织列表查询参数 `page`、`page_size`（`parseOrgInt` 会把非法值归 1），响应键 `organizations`/`total`/`page`/`page_size`，排序 `created_at DESC`（主组织通常落在最后一页）；组织用户列表无分页参数、一次返回全部 `users` 与 `total` → 不存在同类截断缺口，故本单不扩面。
- **差异核对**：`is_primary` 在组织列表响应中为布尔字段（beaconiam `OrgResponse.IsPrimary`）；本仓 `Organization.IsPrimary` 同名。夹具必须建模 `namespace id ≠ org id`（G4 的红条件正来自这一点）。
- **工具预检**：新增夹具用 PATH 注入的 `curl` 影子，先 `--case g1 --out tmp/...` 干跑确认：影子对未匹配路径返回非 0 且无正文（等价 `-sf` 404）、组织列表按 `page` 返回不同页、用户列表只对主组织 id 返回 200。盲区：影子无法复现服务端 `parseOrgInt` 的钳制与真实并发写入导致的 `total` 漂移 → 由「截断子夹具」与「超页数子夹具」覆盖可观测部分，真实执行仍要求先 dry-run 人工核对 `PLAN_UPDATES`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| 主组织判定口径：`is_primary` 恰好 1 个，否则失败（不回退、不猜） | Architect（依据 #2597 / #3184 / #3185） | 已锁定：与 `ResolveNamespacePrimaryOrg` 文本一致 | 不阻塞；实现必须逐字对齐该不变量 |
| 解析来源：组织列表分页（而非 namespace 详情里的 `organizations` 简报字段） | Architect | 已锁定：与 Go 服务同一 API 与同一分页语义，避免依赖聚合字段的版本一致性 | 不阻塞 |
| 分页参数：`page_size=100`，最多 100 页（上限 10,000 组织），超出显式失败 | Architect | 已锁定：`ORG_PAGINATION_ABORTED=1` 可见失败优于静默截断 | 不阻塞 |
| 退出码：G1/G2/G3 = 1（沿用既有解析失败码），输入畸形仍 3，参数错误仍 2 | Architect | 已锁定：#2490 套件对 2/3 的断言不得回归 | 不阻塞 |
| 语义权威：本计划中「当前实现」标注为 `historical_baseline`，验收期望为 `target_semantics`（对齐 Go 服务） | Architect | 已锁定：`target_semantics` 为唯一权威 | 不阻塞 |
| 真实 IAM 的 apply（预生产/生产写库）不在本单执行 | Owner | 需要 Owner 显式授权（#2498 语境） | 记录 RISK，本单只交 dry-run 证据；不阻塞代码合入 |
| 检查模块选择器输出 `WARN:CHECK_UNKNOWN_TAG status:todo` | Architect | 已识别：`status:*` 是状态标签而非任务特征标签，不产生检查模块 | 不阻塞；`SKIP:CHECK_NOT_SELECTED external-api-check` 等未选中模块按选择器口径不读取 |

## Out of Scope

- 不修改 beaconiam / 后端 Go 代码；`ResolveNamespacePrimaryOrg` 与 `listOrganizations` 仅作语义权威引用（其静默返回部分结果的行为不在本单范围）。
- 不执行任何真实 IAM 写操作（预生产/生产 `--yes` apply）；生产迁移执行仍需 Owner 授权。
- 不改 `--fixture` 离线短路、`--confirm-rows` 严格相等、畸形行 exit 3、空 email 列位等 #2490 闸门语义。
- 不改组织用户列表接口的分页（该接口不分页，已核对无截断风险）。
- 不改其他运维脚本中同类 `is_primary` 用法；若扫描发现同族路径，按 Bug Reflection Matrix 的 same-class paths 在 Work Summary 记录并另立 Follow-up。
- 不引入新的脚本 flag（夹具只用 PATH 注入的 `curl` 影子 + 既有参数）。

## Dependencies

无

### Files（变更文件清单）

- `scripts/migrate.sh`
- `scripts/tests/test_migrate_3184.sh`
- `docs/evidence/3185/plan.md`
- `docs/evidence/3185/evidence.json`
- `docs/evidence/3185/pre-ready-3185.json`
- `docs/evidence/3185/R1-multi-primary.txt`
- `docs/evidence/3185/R2-pagination.txt`
- `docs/evidence/3185/R3-no-primary.txt`
- `docs/evidence/3185/R4-redgreen.txt`
- `docs/evidence/3185/R5-migrate-2490.txt`

### Workload

- Size: L
- Basis: 2 个代码/测试文件 + 5 条证据行与 5 个 artifact + 外部 IAM 组织列表查询契约（分页参数与响应键）+ 7 个子夹具（多 primary / 分页成功 / 截断 / 超页数 / 无 primary / 红绿 / 2490 不回归）
- Confidence: high

### 计划自检

- `bash ~/.config/opencode/scripts/plan-lint.sh --issue 3185 --require-gate-artifact --require-validator-suites tmp/plan-3185.md` → `PLAN-LINT: PASS`
- 端点表规则：本计划不引用本仓注册表端点（IAM 地址按相对路径描述、不带 METHOD 前缀），`E_ENDPOINT_UNKNOWN` 不适用。

*Model: deepseek/deepseek-flash*

