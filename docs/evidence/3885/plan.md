## Accepted Plan (Rev 1)

Issue: #3885 — [AI-Escalation] wait-confirm prerelease failed (05715891e009): make release failed
Checks-Index: v1
Tags: status:todo, docs, ops, size:S

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,docs,ops,size:S" --files "docs/ops/releases/1.0.192/data-migration.md,docs/ops/releases/1.0.192/data-migrations.yaml,scripts/verify-3885.sh" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `contract-check.md` / `external-api-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo` / `docs` / `ops` / `size:S`（标签不在 `prompts/checks/index.tsv` 模块表；登记于 Decision Lock D7，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选中的模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`（本单无 UI/API/前端/迁移语句改动：contract-check 的 Contract C/B/A/D 仅核对 release gate 的 YAML 合同结构；external-api-check 无新增/修改外部 API 调用；core-doc-check 已按核心文档清单做最小核对；其余模块不打开）。
> * **light 边界**：本轮 `/analyze` 只读（`gh` / `git` / `sed` / `grep` / `sha256sum` / selector / `plan-lint`），未运行 `go build`/`go test`/`npm`/`make`/全量 pre-ready，未创建 worktree、未修改任何业务代码。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 尾部近期上下文（最近完成批次无与 #3885 相反裁定）。
> * **Core Update Required**：否。Issue 与核心文档（`README.md` / `AGENTS.md` / `docs/spec/*`）不冲突；本单仅在 `docs/ops/releases/` 下补充发布数据迁移清单与机器合同，规则来源为既有 `docs/ops/release-data-migration.md` §9 / §15，不改规则文档。
> * **不拆分**：单一静态门禁缺口（缺 1.0.192 的 manifest + contract）加 1 个验证 runner，单 Issue 交付。

## 0. 现状核对（只读）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | preprod 当前版本 = 1.0.190 build `d3d99c189`；origin/main = `86a548a83`（VERSION `1.0.191`）；origin/develop = `c1bf1a4cf`（VERSION `1.0.130`）。失败日志：`GATE_ENV=prerelease BASE=d3d99c1892baa0cec5f592c0a529a49143652f84 HEAD=HEAD VERSION=1.0.191 MIGRATION_FILES=1 SCHEMA_FILES=0 DML_FILES=1 MANIFEST=missing CONTRACT=missing` → `E_DATA_MIGRATION_MANIFEST_MISSING:docs/ops/releases/1.0.191/data-migration.md`、`E_DATA_CONTRACT_MISSING:docs/ops/releases/1.0.191/data-migrations.yaml`、`RESULT: FAIL`、`make release exit=2` | Issue #3885 正文；`scripts/release-data-gate.sh`；`docs/ops/release-data-migration.md` §9.2/§9.5 | 门禁因缺清单/合同 fail-closed，预生产部署被阻断 |
| F2 | `git diff --name-status d3d99c189..86a548a83 -- backend/database/migrations/` 仅 2 个文件：`20270102001_identity_review_merged_3876.up.sql`（A）与 `.down.sql`（A）。up.sql 含 `ALTER TABLE` schema 变更 + `UPDATE`/`INSERT INTO` 数据归一（#3876 合并审核），门禁 DML 正则将其判为 DML（`DML_FILES=1`）；`20270102001_order_payment_records_combine_out_trade_no.up.sql` 已在基线 `d3d99c189`（1.0.190）中，不在本次 `d3d99c189..HEAD` 增量 | `git diff --name-status d3d99c189..86a548a83 -- backend/database/migrations/`；`backend/database/migrations/20270102001_identity_review_merged_3876.up.sql` | 该 DML migration 必须登记为 `legacy_schema_dml: true` + `execution.mode: schema_embedded`，并在 manifest 变更清单列出 |
| F3 | `scripts/prerelease_core.py`：develop 领先 main 且存在非文档改动时走 `create_release_commit`（merge develop into main + `bump_patch_version(origin_main VERSION)`）；当前 origin/develop 已领先 origin/main 的改动含非文档 #3822（`frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/utils/orderAmountEdit.js`、`scripts/verify-3822.sh` 等，`git diff --name-only origin/main..origin/develop`），本单实现新增 `scripts/verify-3885.sh`（非 `docs/` 路径）→ 下一次 daemon 触发将创建 release commit 并把 VERSION 从 `1.0.191` bump 到 `1.0.192`，门禁读取的 `<VERSION>` = `1.0.192` | `scripts/prerelease_core.py` `determine_plan`/`create_release_commit`；`scripts/release_lib.py` `bump_patch_version`/`docs_only`；`git show origin/main:VERSION` = `1.0.191` | 缺失目标目录应为 **`docs/ops/releases/1.0.192/`**（不是失败日志里的 1.0.191）；只补 1.0.191 会在下一次 merge+bump 后再次被 1.0.192 门禁阻断 |
| F4 | 现有历史清单仅 `docs/ops/releases/1.0.130/` 与 `docs/ops/releases/1.0.165/`；模板在 `docs/ops/releases/_template/`；`docs/ops/releases/1.0.192/` 与 `1.0.191/` 均不存在 | `ls docs/ops/releases/`；`docs/ops/releases/_template/data-migration.md`；`docs/ops/releases/_template/data-migrations.yaml` | 需按模板补齐 1.0.192 的人类清单 + 机器合同 |
| F5 | `scripts/release-data-migration-check.sh` 在 `dml_files` 非空时要求：manifest 含 `## 变更清单`/`## 数据版本与步进`/`## 数据迁移`/`## 重算`/`## 预演`/`## 回滚`/`## 验证`，每个 changed migration 文件名出现在 manifest 中，`## 数据迁移` 含 `影响行数/幂等/回滚/验证`，`## 数据版本与步进` 含 `数据版本/步进`，合同含 `release/schema_version/required_data_migrations/data_changes`，DML 文件登记 `legacy_schema_dml: true` + `migration_file`，`checksum` 非空且非 `<` 占位，`data_version` 为 int，`type ∈ {schema,data,recalc}`，`execution.mode=schema_embedded`，`applied_evidence=schema_embedded`，`migration_version` 为 int，`artifact.sha256` 非空，`consistency_strategy` 非空，`verification` 结构化（id/severity/assertion{type,expected}），`recovery.data_change_strategy ∈ {forward_fix,reverse_sql}` 且 `compensation_required` bool，`depends_on` 无环，`disaster_recovery` 含 required/method/rpo/rto | `scripts/release-data-migration-check.sh` | 合同与清单必须逐字段满足上述静态校验（不满足即 `E_DATA_*` 失败） |
| F6 | 先例 `docs/ops/releases/1.0.165/`（commit `75a0761a5`）为同类 legacy schema-embedded DML（instruments.org_id 回填）登记了 manifest + contract，格式/字段可复用；其 `data_version=2`，更早 `1.0.130` 为 `data_version=1` | `git show 75a0761a5 --stat`；`docs/ops/releases/1.0.165/data-migrations.yaml` | 本发布数据步骤推进到 `data_version=3`，登记 1 个 legacy schema-embedded DML 步骤 `identity_review_merged_3876` |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| wait-confirm prerelease 连续失败（`make release failed`）定位根因 | F1–F5：根因为发布数据变更静态门禁缺 1.0.192（下一次 release bump 后 VERSION）的 `data-migration.md` + `data-migrations.yaml`，DML migration `20270102001_identity_review_merged_3876.up.sql` 未登记 |
| 按正常流水线（/analyze → /work → /review）修复并合并，由 daemon 下一轮自动部署 | 步骤 1–2 新增 `docs/ops/releases/1.0.192/data-migration.md` 与 `data-migrations.yaml`；步骤 3 新增 `scripts/verify-3885.sh`；步骤 4–5 生成 R1/R2 证据、evidence.json、pre-ready gate；合入 develop 后 daemon 下一轮 merge+bump 1.0.192 通过门禁自动部署（无需手动迁移 waitForConfirm） |
| 不改坏既有门禁/迁移/业务逻辑 | Out of Scope 明确不改 `scripts/release-data-migration-*.sh`、不改 migration SQL、不改业务代码、不在 develop bump VERSION；仅新增清单/合同与只读验证 runner |

## Decision Lock

| # | 决策 | 决策人 | 依据 / 锁定条件 |
|---|---|---|---|
| D1 | **目标版本目录 `docs/ops/releases/1.0.192/`**（不创建 1.0.191 目录）。理由：daemon 在 develop 有非文档改动时创建 release commit：merge develop into main + bump patch，`origin/main:VERSION` 当前 `1.0.191` → 下一版固定 `1.0.192`；门禁在 release worktree 读取 `VERSION=1.0.192`。漂移保护：R2 断言 `bump_patch_version(origin/main:VERSION) == 1.0.192` 且合同 `release == "1.0.192"`；若 origin/main VERSION 变化则证据失败并按计划偏差回 Architect 重新分析 | Architect | `scripts/prerelease_core.py` + `scripts/release_lib.py`；失败日志 `origin/main=86a548a8349d`、`VERSION=1.0.191`；Issue 正文要求 daemon 下一轮自动部署 |
| D2 | **Contract 机器字段锁定**：`release: "1.0.192"`、`release_id: "release-1.0.192"`、`schema_version: 20270102001`、`required_data_migrations: [identity_review_merged_3876]`；`data_changes` 仅一条 `name: identity_review_merged_3876`、`data_version: 3`、`type: data`、`legacy_schema_dml: true`、`applied_evidence: schema_embedded`、`migration_version: 20270102001`、`migration_file: backend/database/migrations/20270102001_identity_review_merged_3876.up.sql`、`execution.mode: schema_embedded`、`execution.consistency_strategy: maintenance_window`、`artifact.path` 同 migration_file、`executor.version: "1.0.192"`、`executor.digest: "schema_embedded:m.Up"`、`depends_on: []`、`compatibility.components.api.{min_version: "1.0.192", old_version_supported: false}`、`recovery.{data_change_strategy: forward_fix, compensation_required: false, compensation_definition: "down.sql 只恢复索引并删除新增列，不回滚已归一的 pending 会话/审核数据；异常用新前向迁移修正并重跑 blocking 验证"}`、`disaster_recovery.{required: true, method: pitr, rpo: "15m", rto: "1h"}` | Architect | `scripts/release-data-migration-check.sh` 字段校验；`docs/ops/release-data-migration.md` §4.1；先例 1.0.165 |
| D3 | **Artifact SHA-256（锁定）**：`backend/database/migrations/20270102001_identity_review_merged_3876.up.sql` 内容 sha256 = `1b8331c9b2a625ca5675c7f1812fbc03574f828a7e0bbc92577783c253afe7db`（`git show origin/main:...up.sql | sha256sum` 可复现）。写入 `artifact.sha256` | Architect | 只读 `sha256sum` 实测；文件在 origin/main 与 origin/develop 字节一致 |
| D4 | **Checksum 规范化（锁定）**：对 canonical JSON（`sort_keys=True, separators=(',',':'), ensure_ascii=False`，字段为 `{applied_evidence, artifact_sha256, data_version, depends_on, executor_digest, legacy_schema_dml, migration_file, migration_version, name, type}`，值取 D2/D3 锁定值）取 sha256 = `b30ce6029fdcc6b1630242f22efd54cc44bddcd5feeec7a0db0b703b7ea02a5a`，合同写 `checksum: "sha256:b30ce6029fdcc6b1630242f22efd54cc44bddcd5feeec7a0db0b703b7ea02a5a"`；R2 用同一公式重算校验 | Architect | `docs/ops/release-data-migration.md` §4.2（Phase 1A 仅静态非空校验，R2 验收侧重算防漂移） |
| D5 | **Verification 3 条 blocking SQL 断言（锁定）**：`identity_pending_one_per_user`（`SELECT COUNT(*) FROM (SELECT user_id FROM face_capture_batches WHERE status='pending' GROUP BY user_id HAVING COUNT(*) > 1) t;` expected 0）、`second_doc_verified_requires_primary`（`SELECT COUNT(*) FROM users WHERE id_photo_other_verified = TRUE AND COALESCE(face_verified, FALSE) = FALSE;` expected 0）、`legacy_identity_pending_zero`（`SELECT COUNT(*) FROM face_capture_batches WHERE status='pending' AND kind='identity';` expected 0），均 `severity: blocking`、`assertion.type: sql_scalar`、`expected: 0` | Architect | 对应 migration 步骤 1/3/5/6 建立的业务不变量（`20270102001_identity_review_merged_3876.up.sql`） |
| D6 | **不改范围锁定**：不改 `backend/database/migrations/**`、不改 Go/JS 业务代码、不改 `scripts/release-data-migration-check.sh` / `scripts/release-data-gate.sh` / `Makefile` / `scripts/prerelease_core.py`、不在 develop 改 `VERSION`（避免与 main 发布 bump 冲突）、不修改 `docs/ops/release-data-migration.md` 规则文本；不新建 `1.0.191` 目录 | Architect | Issue 要求仅修复门禁阻断；门禁 Phase 1A 语义与发布流程保持不变 |
| D7 | **未知标签登记**：`WARN:CHECK_UNKNOWN_TAG status:todo/docs/ops/size:S` 在计划中显式记录，不静默忽略；未选模块按 SKIP:CHECK_NOT_SELECTED 内联最小步骤处理 | Architect | checks index 规则（#346） |
| D8 | **不拆分**：总改动 2 个发布文档 + 1 个只读验证 runner，远小于拆分阈值 | Architect | 单一缺口、单一交付面 |

## Out of Scope

- 修改迁移 SQL（`backend/database/migrations/20270102001_identity_review_merged_3876.{up,down}.sql`）或新增任何 migration；DML 归一逻辑由 #3876 已合入，不在本单重写。
- 修改发布门禁脚本/规则（`scripts/release-data-migration-check.sh`、`scripts/release-data-gate.sh`、`docs/ops/release-data-migration.md`、`Makefile`、`scripts/prerelease_core.py`）或新增门禁能力（例如 checksum 字节校验属 Phase 1B，另立 Issue）。
- 在 develop 分支 bump `VERSION` 或直接在 main 上提交；实际预生产部署/数据库迁移执行/cadenza 服务验证为部署侧动作，由 wait-confirm daemon 下一轮自动执行（不手动迁移 waitForConfirm）。
- 创建 `docs/ops/releases/1.0.191/` 目录（1.0.191 已被失败日志确认阻断且下一次 release 固定 bump 为 1.0.192；若 main VERSION 漂移则按 Decision Lock D1 回 Architect 重排）。
- 其他待发布改动（如 #3822 前端修改）的业务回归；本单只验证 release data-migration 门禁与清单/合同完整性。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 release 数据变更门禁在 1.0.192 清单/合同存在时放行（正例）且缺清单/缺合同仍失败（负例） | `docs/ops/releases/1.0.192/data-migration.md` / `docs/ops/releases/1.0.192/data-migrations.yaml` / `scripts/verify-3885.sh` | `bash scripts/verify-3885.sh r1`（内部调用 `scripts/release-data-gate.sh --env prerelease --base d3d99c1892baa0cec5f592c0a529a49143652f84 --head HEAD --manifest docs/ops/releases/1.0.192/data-migration.md --contract docs/ops/releases/1.0.192/data-migrations.yaml`） | base = preprod 1.0.190 `d3d99c189`，head = fix commit；diff 含 DML migration `20270102001_identity_review_merged_3876.up.sql`；正例清单/合同齐全；负例分别缺失合同文件与缺失清单文件 | release gate 静态 CLI（prerelease） | 正例 `RESULT: PASS`、`GATE_EXIT=0`、`MIGRATION_FILES=1`、`DML_FILES=1`、manifest/contract found；缺合同负例输出 `E_DATA_CONTRACT_MISSING` 且 rc=1；缺清单负例输出 `E_DATA_MIGRATION_MANIFEST_MISSING` 且 rc=1 | `bash scripts/verify-3885.sh r1` → `docs/evidence/3885/R1-release-gate.txt` |
| R2 合同/清单内容完整性与版本目标校验（release=1.0.192 = origin/main VERSION 的下一 patch；artifact sha256、canonical checksum、required set、legacy flag、3 条 blocking 验证、必需章节、changed migration 列出；篡改负例被拒） | `docs/ops/releases/1.0.192/data-migration.md` / `docs/ops/releases/1.0.192/data-migrations.yaml` / `scripts/verify-3885.sh` | `bash scripts/verify-3885.sh r2`（Python 解析 YAML + 文件 sha256 + canonical checksum 重算 + 门禁负例篡改副本） | fix commit 干净工作树；origin/main:VERSION 仍为 1.0.191；YAML 合法；篡改副本分别注入错误 sha256、`<placeholder>` checksum、删除 manifest `## 数据迁移` 章节 | release gate 静态 CLI + Python 校验 | `bump(origin/main VERSION)=1.0.192` 且合同 `release=1.0.192`；artifact sha256 与重算 checksum 匹配 D3/D4；required set 定义存在；legacy flag/mode 正确；3 条 blocking 验证结构化；7 个必需章节齐全；changed migration 文件名在 manifest 中；篡改 sha 被 R2 自家校验拒绝；占位 checksum 与缺章节被门禁拒绝 | `bash scripts/verify-3885.sh r2` → `docs/evidence/3885/R2-contract-integrity.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | git 仓库 base=`d3d99c1892baa0cec5f592c0a529a49143652f84`、head=fix commit；正例使用 `docs/ops/releases/1.0.192/{data-migration.md,data-migrations.yaml}`；负例为缺失的 contract 路径与 manifest 路径 | `bash scripts/verify-3885.sh r1`（内部执行 `scripts/release-data-gate.sh` + `scripts/release-data-migration-check.sh`） | `docs/evidence/3885/R1-release-gate.txt` |
| R2 | 同一 base/head；`docs/ops/releases/1.0.192/data-migrations.yaml` 与 `data-migration.md`；篡改副本（sha256 改错、checksum=`<tampered>`、删 `## 数据迁移`）写入 `tmp/` 临时文件 | `bash scripts/verify-3885.sh r2`（Python + `scripts/release-data-migration-check.sh`） | `docs/evidence/3885/R2-contract-integrity.txt` |

### Assertions

- headers: 每个 artifact 首行 provenance `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- title/section order: manifest 必须依次包含 `## 变更清单`、`## 数据版本与步进`、`## 数据迁移`、`## 重算`、`## 预演`、`## 回滚`、`## 验证`；`## 数据迁移` 含 `影响行数`/`幂等`/`回滚`/`验证`；`## 数据版本与步进` 含 `数据版本`/`步进`。
- row count: R1 token `RDM_MIGRATION_FILES=1`、`RDM_DML_FILES=1`；R2 `RDM_BLOCKING_VERIFICATIONS=3`。
- ID set: R1 正例 gate PASS，负例两个失败断言各自命中 `E_DATA_CONTRACT_MISSING` 与 `E_DATA_MIGRATION_MANIFEST_MISSING`；R2 篡改三类负例各自被拒（`RDM_NEG_TAMPER_REJECTED=1`/`RDM_NEG_SECTION_REJECTED=1`/`RDM_NEG_CHECKSUM_REJECTED=1`）。
- derived values: `bump_patch_version(origin/main:VERSION)=1.0.192`；artifact sha256=`1b8331c9b2a625ca5675c7f1812fbc03574f828a7e0bbc92577783c253afe7db`；canonical checksum=`sha256:b30ce6029fdcc6b1630242f22efd54cc44bddcd5feeec7a0db0b703b7ea02a5a`。
- provenance: build/commit 包含 fix commit，clean/post-fix 生成。
- negative（全局）: 产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；不得把 `tmp/` 或仓库外路径作为合同产物；不得通过修改门禁脚本绕过校验。

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3885 正文：`wait-confirm-daemon` 自动升级，`make release failed`，`reason=make release failed`，`signature=05715891e009`，`consecutive_failures=2`；尾部日志显示发布数据变更静态门禁 `E_DATA_MIGRATION_MANIFEST_MISSING:docs/ops/releases/1.0.191/data-migration.md` / `E_DATA_CONTRACT_MISSING:docs/ops/releases/1.0.191/data-migrations.yaml`，`BASE=d3d99c1892baa0cec5f592c0a529a49143652f84`，`HEAD=HEAD`，`VERSION=1.0.191`，`MIGRATION_FILES=1`，`DML_FILES=1`。
  2. 门禁真值：`scripts/release-data-migration-check.sh`（字段/章节/token 校验、DML 正则、legacy 约束）与 `scripts/release-data-gate.sh`（prerelease/production env 策略）；规则文档 `docs/ops/release-data-migration.md` §4/§9/§15。
  3. 发布流程真值：`scripts/prerelease_core.py`（`determine_plan` → `create_release_commit` / `deploy_existing_main`；`create_release_commit` 执行 merge develop into main + `bump_patch_version`）、`scripts/release_lib.py`（`bump_patch_version`、`docs_only`、`server_relevant_paths`）。
  4. Git 真值（`git fetch origin --prune` 后）：`origin/main=86a548a8349d8d472bf72e8357580cb2be399dc4`（VERSION `1.0.191`）；`origin/develop=c1bf1a4cfc63d8d20bb377cd03c5ed22ec4b230e`（VERSION `1.0.130`）；`git diff --name-status d3d99c189..86a548a83 -- backend/database/migrations/` 仅 `20270102001_identity_review_3876` 的 up/down 两个 A 条目；`sha256sum` 该 up.sql = `1b8331c9b2a625ca5675c7f1812fbc03574f828a7e0bbc92577783c253afe7db`。
  5. 模板与先例：`docs/ops/releases/_template/data-migration.md`、`docs/ops/releases/_template/data-migrations.yaml`、`docs/ops/releases/1.0.165/{data-migration.md,data-migrations.yaml}`（同类 legacy schema-embedded DML 登记）。
  6. 验证工具真值：`scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`）、`scripts/contract-tokens.sh`（token 从 Evidence Contract 断言列提取，仅整数 `[0-9]+`；granularity 检测）、`scripts/plan-lint.sh`。
- **差异核对（只读）**：F1–F6 已核对失败日志、门禁源码、版本流程与 git 对象；唯一缺口 = 缺 `docs/ops/releases/1.0.192/data-migration.md` + `data-migrations.yaml`；不修改任何既有迁移或门禁规则。
- **工具 Preflight / 盲区**：本轮只读核对使用 `gh issue view`、`git show/diff/ls-tree/log`、`sed`、`grep`、`sha256sum`、selector、`plan-lint.sh`；未运行 `go build/test`、`npm`、`make`、`pre-ready-check.sh`（light 边界）。可执行验证由 `/work` 在工作树运行 `scripts/release-data-gate.sh` / `scripts/release-data-migration-check.sh`（静态、无 DB/网络）与 `scripts/verify-3885.sh`；真实预生产部署与 cadenza 迁移执行为部署侧动作（daemon 自动触发），不在本单本地证据内；`release-data-migration-check.sh` Phase 1A 不比对 artifact.sha256 与文件字节，R2 runner 在验收侧补做独立重算与篡改负例。
- **fixture → 状态 → 期望值推演**：base `d3d99c189` + head fix commit → diff 仅 `20270102001_identity_review_merged_3876.up.sql`（含 `UPDATE`/`INSERT INTO`，DML_RE 命中）→ `MIGRATION_FILES=1`、`DML_FILES=1`；manifest 含 required 7 章节与文件名、合同含 `legacy_schema_dml: true` + `migration_file` 匹配 → 门禁 `RESULT: PASS`；移除合同文件 → `E_DATA_CONTRACT_MISSING` + rc=1；移除 manifest 文件 → `E_DATA_MIGRATION_MANIFEST_MISSING` + rc=1；manifest 删 `## 数据迁移` → `E_DATA_MIGRATION_SECTION_MISSING`；合同 checksum 改为 `<tampered>` → `E_DATA_CONTRACT_CHECKSUM_MISSING`；artifact sha256 改错 → R2 自家校验拒绝。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3885.sh r1` | `docs/evidence/3885/R1-release-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_ROW_RC=0` `RDM_GATE_EXIT=0` `RDM_GATE_PASS=1` `RDM_MIGRATION_FILES=1` `RDM_DML_FILES=1` `RDM_MANIFEST_FOUND=1` `RDM_CONTRACT_FOUND=1` `RDM_NEG_MISSING_CONTRACT=1` `RDM_NEG_MISSING_MANIFEST=1` | 9 个 token 取断言列值 | 删去 `docs/ops/releases/1.0.192/data-migrations.yaml` 或把 manifest 清空 → 门禁 `E_DATA_CONTRACT_MISSING` / `E_DATA_MIGRATION_MANIFEST_MISSING`，`RDM_NEG_MISSING_CONTRACT=0` 或 `RDM_NEG_MISSING_MANIFEST=0`；合同 legacy flag 改成 false → 门禁 `E_DATA_CONTRACT_LEGACY_FLAG_MISSING`，`RDM_GATE_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3885.sh r2` | `docs/evidence/3885/R2-contract-integrity.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ROW_RC=0` `RDM_NEXT_VERSION_MATCH=1` `RDM_ARTIFACT_SHA_OK=1` `RDM_CHECKSUM_OK=1` `RDM_REQUIRED_SET_OK=1` `RDM_LEGACY_FLAG_OK=1` `RDM_BLOCKING_VERIFICATIONS=3` `RDM_SECTIONS_OK=1` `RDM_CHANGED_FILES_LISTED=1` `RDM_NEG_TAMPER_REJECTED=1` `RDM_NEG_SECTION_REJECTED=1` `RDM_NEG_CHECKSUM_REJECTED=1` | 12 个 token 取断言列值 | 合同 release 改为 1.0.191 或 origin/main VERSION 非 1.0.191 → `RDM_NEXT_VERSION_MATCH=0`；artifact sha256 错写 → `RDM_ARTIFACT_SHA_OK=0`；checksum 非锁定值 → `RDM_CHECKSUM_OK=0`；必需章节缺失 → `RDM_SECTIONS_OK=0` 且 `RDM_NEG_SECTION_REJECTED=0`；required set 未定义或 legacy flag 缺失 → `RDM_REQUIRED_SET_OK=0` / `RDM_LEGACY_FLAG_OK=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3885/R1-release-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3885/R2-contract-integrity.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3885/pre-ready-3885.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Replay Availability

- 本单证据均为仓库内可读的确定性静态 fixture（git base `d3d99c189` + head fix commit、YAML/Markdown 文件、本地 `tmp/` 篡改副本由 runner 即时生成并清理），不依赖 live DB、session、`.rpt`、`.dat` 或 aiaudit；目标节点可从 Git 读取 `docs/evidence/3885/` 产物并按合同命令重放。

### Workload

- Size: S
- Basis: 2 个发布文档（`docs/ops/releases/1.0.192/data-migration.md` + `data-migrations.yaml`）+ 1 个只读验证 runner（`scripts/verify-3885.sh`）+ 2 行静态 Evidence Contract 与对应 2 份证据产物；无 Go/JS/前端/migration 代码改动、无外部 API、无 DB 操作。
- Confidence: high（根因与门禁字段由源码和失败日志直接确定；目标版本 1.0.192 由 `bump_patch_version(origin/main:VERSION)` 与 release 流程确定；同类先例 1.0.165 已验证格式）。

### Files（变更文件清单）

实现/文档：

- `docs/ops/releases/1.0.192/data-migration.md`
- `docs/ops/releases/1.0.192/data-migrations.yaml`
- `scripts/verify-3885.sh`

证据与计划元数据：

- `docs/evidence/3885/plan.md`
- `docs/evidence/3885/evidence.json`
- `docs/evidence/3885/R1-release-gate.txt`
- `docs/evidence/3885/R2-contract-integrity.txt`
- `docs/evidence/3885/pre-ready-3885.json`

## 实施步骤（work 执行清单）

1. **创建 `docs/ops/releases/1.0.192/data-migrations.yaml`**：按 D2 锁定字段逐字填写；`checksum` 使用 D4 锁定值 `sha256:b30ce6029fdcc6b1630242f22efd54cc44bddcd5feeec7a0db0b703b7ea02a5a`；`artifact.sha256` 使用 D3 锁定值 `1b8331c9b2a625ca5675c7f1812fbc03574f828a7e0bbc92577783c253afe7db`；`verification` 使用 D5 三条 blocking `sql_scalar` 断言（id/description/severity/assertion{type,query,expected} 完整）；`recovery` 与 `disaster_recovery` 按 D2。
2. **创建 `docs/ops/releases/1.0.192/data-migration.md`**：标题 `# 数据迁移清单 — 1.0.192`，头部说明机器合同路径与规则来源 `docs/ops/release-data-migration.md`；必须包含 gate 必需的 7 个章节标题（顺序：`## 变更清单`、`## 数据版本与步进`、`## 数据迁移`、`## 重算`、`## 预演`、`## 回滚`、`## 验证`）；`## 变更清单` 表格列出 `backend/database/migrations/20270102001_identity_review_merged_3876.up.sql`（类型 `data`、`legacy_schema_dml` 是、说明 #3876 合并审核 schema + pending 会话归一 DML、负责人 dev）并注明 1.0.190 基线已含 `20270102001_order_payment_records_combine_out_trade_no.up.sql`（schema-only，不在本次增量）；`## 数据版本与步进` 含 `数据版本` 与 `步进` 字样，登记 step 1 `data_version=3`、`name=identity_review_merged_3876`、`depends_on=—`、`applied_evidence=schema_embedded`、`consistency_strategy=maintenance_window`、verify 三条 blocking 断言、recovery `forward_fix`、status `pending`，说明上一水位为 1.0.165 的 `data_version=2`；`## 数据迁移` 表格表头/内容含 `影响行数`、`幂等`、`回滚`、`验证` 四 token（影响行数如实写 `以启动迁移执行结果为准（不记录未观测值）`，幂等写等值/条件 UPDATE，幂等重复 m.Up() 不额外变更，回滚写 down.sql 仅恢复索引删列且数据归一不反向，验证写三条 blocking SQL）；`## 重算` 写无 recalc；`## 预演` 非空（只读 SQL/验证计划，不写未观测生产数值）；`## 回滚` 非空（单步骤 forward_fix + 应用回滚/灾难恢复 PITR 15m/1h）；`## 验证` 非空（结构/数据/业务不变量/Applied Evidence）。所有章节内容不得为空占位。
3. **创建 `scripts/verify-3885.sh`**（可执行）：source `scripts/verify-lib.sh`，支持 `r1`/`r2`/`all`（无参数或未知行退出码 2）；`r1` 调用 `scripts/release-data-gate.sh --repo "$REPO" --env prerelease --base d3d99c1892baa0cec5f592c0a529a49143652f84 --head HEAD --manifest docs/ops/releases/1.0.192/data-migration.md --contract docs/ops/releases/1.0.192/data-migrations.yaml` 捕获输出并断言 `RESULT: PASS`、`GATE_EXIT=0`、`MIGRATION_FILES=1`、`DML_FILES=1`、manifest/contract 存在；再做两个负例（用 `tmp/` 下不存在的 manifest/contract 路径调用 `scripts/release-data-migration-check.sh --repo "$REPO" --base ... --head HEAD --manifest/--contract`）断言 rc=1 且分别出现 `E_DATA_MIGRATION_MANIFEST_MISSING` 与 `E_DATA_CONTRACT_MISSING`；`r2` 用 Python3+PyYAML 解析合同校验 D2–D5（`bump_patch_version(origin/main:VERSION)` 与 `release` 均为 `1.0.192`；artifact sha256 等于 `sha256sum` 实测值；按 D4 canonical JSON 重算 checksum 与合同值一致；required set 定义存在；legacy flag/mode/applied_evidence/migration_version 正确；verification 为 3 条 blocking 结构化断言；manifest 7 章节齐全且含 changed migration 文件名），并用 `tmp/` 篡改副本做负例（sha256 改错被 R2 自家校验拒绝；checksum=`<tampered>` 被门禁 `E_DATA_CONTRACT_CHECKSUM_MISSING` 拒绝；manifest 删除 `## 数据迁移` 被门禁 `E_DATA_MIGRATION_SECTION_MISSING` 拒绝）。两个子命令分别生成 `docs/evidence/3885/R1-release-gate.txt` 与 `docs/evidence/3885/R2-contract-integrity.txt`（首行 `verify_lib_provenance 3885`，末行由 `verify_lib_finish 3885` 输出 `RESULT: PASS|FAIL`，原子 mv 写回），并通过 `verify_lib_emit` 精确输出 Evidence Contract 断言列所列全部 token（值为整数）；所有临时文件写入 `$REPO/tmp/verify-3885-*` 并在 trap 中清理；`all` 顺序生成 r1/r2 后统一 `verify_lib_finish 3885` 对账；单行调用在另一产物已存在时可独立 exit 0。
4. **生成证据（fix commit 之后、干净工作树）**：先 `git status --porcelain` 确认仅待提交变更；执行 `bash scripts/verify-3885.sh all` 生成 `docs/evidence/3885/R1-release-gate.txt`、`docs/evidence/3885/R2-contract-integrity.txt`，确认首行 provenance `dirty=false` 且末行 `RESULT: PASS`；再运行合同单行命令 `bash scripts/verify-3885.sh r1` 与 `bash scripts/verify-3885.sh r2` 确认独立 exit 0（不改写失败产物）。
5. **编写 `docs/evidence/3885/evidence.json`（schema_version=1）与 `docs/evidence/3885/plan.md`**：`plan.md` 与 Accepted Plan 评论逐字一致（`scripts/plan-source.sh --issue 3885 --fresh` PASS）；`evidence.json` 含 `issue=3885`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`checks_applied=["light-heavy.md","verification-matrix.md","plan-completeness.md","contract-check.md","external-api-check.md"]`，R1/R2 两行 `command/artifact/assert/expected/negative` 与计划合同逐字匹配，`exit=0`、`pass=true`、`negative_result` 非空；然后运行 `pre-ready-check.sh 3885` 生成并提交 `docs/evidence/3885/pre-ready-3885.json`（`RESULT: PASS` 后才可 `status:ready`）。
6. **交付与状态**：仅提交上述 Files 内文件（不改业务代码/迁移/规则脚本；不提交 `tmp/`、`backend/.env.bak.*` 等无关文件）；提交署名 `Model: deepseek/deepseek-flash`；按流水线 `/review` 合并到 `develop`；合并后由 wait-confirm daemon 下一轮 merge develop→main + bump VERSION 1.0.192 并自动部署预生产（本单不手动迁移 waitForConfirm）。

*Model: deepseek/deepseek-flash*

