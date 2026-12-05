## Work Summary

### Build & Gate

- evidence: `docs/evidence/3092/evidence.json`
- build: 1.0.564386335842
- commit: 564386335842dbebf9d54b45298fde76f9ca2015
- dirty: false
- gate: FAIL (pre-ready-3092.json @ 20261205-200747)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3092/R1-scan.txt |
| R2 | PASS | docs/evidence/3092/R2-tests.txt |
| R3 | PASS | docs/evidence/3092/R3-build.txt |
| R4 | PASS | docs/evidence/3092/R4-baseline-l1.txt |
| R5 | PASS | docs/evidence/3092/R5-doc-consistency.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 漏改任一站点 → `CUSTOMER_SITES_AFTER` 大于 0；改到 staff 分支 → `OUT_OF_SCOPE_UNCHANGED` 为 0；中文前缀拼接 → `EXPR_NEW_KEY` 大于 0；英文搬到 `data` → `BRANCH_ONLY_NEW_ASCII` 大于 0; observed: 负例未触发：漏改任一顾客可达站点会令 CUSTOMER_SITES_AFTER>0（实测 0）；顺手改 staff 分支会令 OUT_OF_SCOPE_UNCHANGED=0 且 SITE_ASCII_AFTER/TECH_ASCII_AFTER 小于期望（实测 1 / 17 / 22）；把 5xx 译成「中文前缀 + err.Error()」会令 EXPR_NEW_KEY>0（实测 0）；把英文搬到 data/变量形态会令 BRANCH_ONLY_NEW_ASCII>0（实测 0，全仓 NEW=3 全部来自 trunk user_staff.go 的既有键，trunk 同口径读数同为 3）；未跑扫描会令 SCAN_CHECK_EXIT 非 0（实测 0）。
- R2: PASS; negative: 文案仍英文 / 改码 → `CASES_FAILED` 非 0；DB 不可用而 skip → `DB_UNAVAILABLE_SKIPS` 非 0；空参数分支判据恒真 → `CASES_PASSED` 小于 8; observed: 负例未触发：文案仍为英文或 code/HTTP 被改会令对应子用例 FAIL（实测 CASES_FAILED=0，8 个子用例全部 PASS）；测试库不可用若被 skip 会令 DB_UNAVAILABLE_SKIPS>0（实测 0）；空参数分支判据若恒真，case5/case7 无法区分（实测两例均断言「状态!=200 且不含该文案」，CASES_PASSED=8）。
- R3: PASS; negative: 编译失败 → 非 0；出现无 `-run` 的全量套件行 → P20 判红; observed: 负例未触发：编译失败会令 BUILD_EXIT/COMPILE_SMOKE_EXIT 非 0（实测均 0）；产物不含无 -run 的全量套件行（编译冒烟命令为 go test ./... -run '^$'）。
- R4: PASS; negative: 未重写基线 → `BASELINE_REMOVED_ROWS` 小于 5；全仓刷新 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_KEPT` 小于 2；改前端 → `FRONTEND_FILES_CHANGED` 非 0; observed: 负例未触发：只改代码不重写基线会令 BASELINE_REMOVED_ROWS<5 / BASELINE_COUNT_DECREMENTS<3（实测 5 / 3）；全仓 --update-baseline 会令 BASELINE_UNRELATED_ROWS_CHANGED>0（实测 0）；删 L1 键会令 L1_KEYS_KEPT<2（实测 2）；改前端会令 FRONTEND_FILES_CHANGED!=0（实测 0）；新增 ASCII 文案会令 BASELINE_ADDED_ROWS!=0（实测 0）。
- R5: PASS; negative: 改 §2 数字 → `SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED` 小于 15；缺补充批次登记 → `SCOPE_DOC_B4_SECTION` 为 0；api.md 示例漂移 → `API_DOC_VIOLATIONS` 大于 0；扩大收口面 → `FROZEN_UNIQUE_AT_BATCH` 小于 226; observed: 负例未触发：改 §2 冻结表数字会令 SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED<15（实测 15）；缺补充批次登记会令 SCOPE_DOC_B4_SECTION 或 SCOPE_DOC_SITE_NOTE 为 0（实测均 1）；api.md 示例漂移会令 API_DOC_VIOLATIONS>0（实测 0）；本批减少的冻结键多于本单 5 个会令 FROZEN_UNIQUE_AT_BATCH<226 / FROZEN_OCC_AT_BATCH<319（实测 226 / 319；裸工作树观测行 FROZEN_*_AT_WORKTREE=222/314 只记录 trunk 漂移，不进合同）。

### Matrix n/n

- R1 顾客可达 9 站点 ASCII 归零、批外站点不变、闸门不新增 — PASS (docs/evidence/3092/R1-scan.txt)
- R2 定向运行时断言（8 子用例，含 2 个不可达分支行为断言 + 1 条 5xx 运行时） — PASS (docs/evidence/3092/R2-tests.txt)
- R3 构建与编译冒烟 — PASS (docs/evidence/3092/R3-build.txt)
- R4 基线只删不增 + 2 个 L1 键保留 + 前端零改动 — PASS (docs/evidence/3092/R4-baseline-l1.txt)
- R5 冻结清单文档口径 + api.md 平价未回归 + verify-2827 时间耦合事实登记 — PASS (docs/evidence/3092/R5-doc-consistency.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.564386335842
- commit: 564386335842dbebf9d54b45298fde76f9ca2015
- dirty: false
- plan_sha256: 9f67b41049cd49ff6f2bf89add71916ce6e557a9ed7e3a488bc33fcf17813e05
- head: 564386335842dbebf9d54b45298fde76f9ca2015

### Plan Source

- Accepted Plan: Rev 2（`## Accepted Plan (Rev 2)`；`createdAt 2026-12-05T21:03:15Z`）
- Plan snapshot: `docs/evidence/3092/plan.md`，sha256 = 9f67b41049cd49ff6f2bf89add71916ce6e557a9ed7e3a488bc33fcf17813e05
- `scripts/plan-source.sh --issue 3092 --fresh` → `PLAN_SOURCE: FRESH sha=9f67b410…`
- Rev 2 只改验收度量口径（R1 归因、R5 批次口径）；范围、实现、`Files`、R2/R3/R4 的 token 与期望值均未变。
- fix commit（本轮）: 564386335842dbebf9d54b45298fde76f9ca2015；修前基点 `BASE_REF` = 3ad3e2a61e526ec7352031289802500a49a9996d^。

### Checks Applied（selector 是唯一权威）

select-checks.sh --tags code:go,subtask,api-contract --files <plan Files> --list 实际读取 5 个模块：
light-heavy、verification-matrix、plan-completeness、api-path-check、contract-check
（模块文件位于配置仓库 ~/.config/opencode/prompts/checks/，不在本仓库内）。docs/evidence/3092/evidence.json 的 `checks_applied` 同源。

需登记的告警：

- WARN:CHECK_UNKNOWN_TAG subtask（非任务特征标签，选择器无对应模块）
- WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md

### 同类路径对称扫描

- `grep -rn "ASCII_NEW_KEY\|AT_HEAD" scripts/verify-3092.sh` → 0 命中（token 更名/改口径后无残留旧名）。
- `grep -rn "FROZEN_UNIQUE_AT_HEAD\|FROZEN_OCC_AT_HEAD" docs/ scripts/` → 0 命中（合同 Rev 2 已无 `AT_HEAD`）。
- 其它 verify-3xxx.sh runner 未触碰：本单只改 `scripts/verify-3092.sh`（R1/R5 口径属本单合同，不外溢）。

### Conclusion

- 结论：R1/R5 已按 Rev 2 口径转绿——R1 `BRANCH_ONLY_NEW_ASCII=0`（全仓 NEW=3 全部来自 trunk `backend/handlers/user_staff.go` 既有键，trunk 同口径读数同为 3，`SCAN_CHECK_EXIT=0`），R5 `FROZEN_UNIQUE_AT_BATCH=226` / `FROZEN_OCC_AT_BATCH=319`；R2/R3/R4 读数与上一轮一致。5/5 合同行 `pass=true`。
- 实现零改动：本轮只改证据 runner 的度量口径（`scripts/verify-3092.sh`），3 个产品源文件、测试、基线、范围文档均保持上一轮已审计内容。
- 风险：裸工作树冻结读数为 `FROZEN_UNIQUE_AT_WORKTREE=222` / `FROZEN_OCC_AT_WORKTREE=314`（与 AT_BATCH 差 4/5），差值来自 trunk 兄弟批次的合法收口，只作观测行、不进合同；trunk 侧 3 条缺基线行由 #3121 收口。
- 未决项：无。前端零改动（`FRONTEND_FILES_CHANGED=0`）；`verify-2827.sh r5` 的时间耦合缺陷属验收工具改动，已另立 #3093，本单不修。

*Model: DeepSeek V4.1 Flash 1017*
