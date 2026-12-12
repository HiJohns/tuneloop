## Work Summary

### Build & Gate

- evidence: `docs/evidence/3358/evidence.json`
- build: 1.0.158cc9480eb3
- commit: 158cc9480eb30aa684e2eac53021115b6cb34d19
- dirty: false
- gate: PASS (pre-ready-3358.json @ 20261213-020126)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3358/R1-guard-selftest.txt |
| R2 | PASS | docs/evidence/3358/R2-guard-scan.txt |
| R3 | PASS | docs/evidence/3358/R3-targeted-tests.txt |
| R4 | PASS | docs/evidence/3358/R4-fixtures-compile.txt |
| R5 | PASS | docs/evidence/3358/R5-gate.txt |
| R6 | PASS | docs/evidence/3358/R6-retirement-doc.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 去掉 guarded 判定 → R1_GUARDED_EXIT 变 1、R1_UNGUARDED_EXIT 变 0；删掉 allow 分支 → R1_ALLOW_EXIT 变 1; observed: 负例已在自测内执行：unguarded 夹具 exit=1 且 VIOLATION 标记=1（R1_UNGUARDED_EXIT=1）。
- R2: PASS; negative: 保留任一无条件 skip → R2_HEAD_VIOLATIONS 非 0、R2_GUARD_EXIT 非 0；baseline 未清空 → R2_HEAD_BASELINED 非 0; observed: 负例未触发：HEAD 无违规 skip；base 34 → HEAD 19 的差额恰为退役/改写集合。
- R3: PASS; negative: 任一用例回退为 t.Skip → R3_SKIP_COUNT 非 0、R3_PASS_COUNT 小于 12；hasRequiredTables 未删 → R3_PLACEHOLDER_SKIPS 非 0; observed: 负例未触发：0 SKIP / 0 FAIL；两处占位 E2E 文件已不存在（R3_DELETED_FILES=0）。
- R4: PASS; negative: 新增局部 DDL/gorm.Open → R4_FIXTURE_VIOLATIONS 非 0；编译错误 → R4_BUILD_EXIT 非 0; observed: 负例未触发：相对 claim base 无新增 DDL/gorm.Open/TRUNCATE（delta=0）；建表死守卫引用=0。
- R5: PASS; negative: 删除非 skip 用例导致回归 → R5_NEW_FAILURES 非 0；baseline worktree 不可建 → R5_BASELINE_RESULT_PRESENT 变成 0 且 exit 非 0; observed: 负例未触发：HEAD 相对 baseline 无新增失败、无 panic，且两侧结果均落盘。
- R6: PASS; negative: 文档漏域/漏行 → R6_DOMAINS 或 R6_DOC_ROWS 变小；AFTER 与 R5 不一致 → R6_AFTER_SEC_MATCH 变成 0；顺手新增一个 `func Test` → R6_TESTS 非 1431; observed: 负例未触发：34 行/5 域/5 复现命令齐全，AFTER 绑定 R5 实测值（无数字漂移）。

### Matrix n/n

- (R1) 守卫自测红绿 — PASS
- (R2) 守卫对仓库实跑（退役前 baseline → 退役后 0 违规） — PASS
- (R3) order 路径迁移 3 例改写 — PASS
- (R3) user_staff IAM 2 例改写（mock IAM） — PASS
- (R3) 占位与死守卫退役（cus_perm + merchant_setup） — PASS
- (R3) 两个占位 E2E 文件退役 — PASS
- (R4) testfixtures 契约 + 编译冒烟 — PASS
- (R5) 删除后不扩大失败集 + 墙钟 — PASS
- (R6) 退役/去重清单文档落库 — PASS
- total: 6/6 rows PASS

### Provenance

- build: 1.0.158cc9480eb3
- commit: 158cc9480eb30aa684e2eac53021115b6cb34d19
- dirty: false
- plan_sha256: 6f368a07a237e9d561bda3041f2839eb5267dbf48840c3e59ae5ad67f29a8134
- head: ea651b8ad6f2899deb14b1e7ab6b18b5771ab187

### Conclusion

- **结论**：34 处 skip 收敛为 19（retire 10 / rewrite 5 / keep 19），无条件占位 skip 9 → 0；handlers 测试文件 426 → 424、顶层 `func Test` 1435 → 1431；守卫 `scripts/check-test-skips.sh` + 7 例红绿自测落地，HEAD 侧 `SKIPS=19 GUARDED=19 VIOLATIONS=0`。
- **风险（已披露）**：`backend/handlers/registration_address_3313_test.go` 在 claim base（`295f40ff8`）已存在本地建表/删表调用的夹具契约违规，`scripts/check-test-fixtures.sh` 原始退出码 1。本单 R4 采用计划行原文「无局部 DDL/TRUNCATE **新增**」口径：相对 base 的**新增**违规数为 0（`R4_FIXTURE_DELTA=0`），存量违规属 #3313 范围，建议另立单收敛；本单未改动该文件（不在 Files 清单内）。
- **风险（已披露）**：`TestLeaseFlow_*` 三条旧断言从未真实执行过，rewrite 后按 handler 现语义翻转：`pending → reserved`（#2352 Rev.2 D1）、`instrument unavailable → rented`（`CreateOrder` 写 `StockStatusRented`）、`return new_status completed → returning`。计划 D5 的「断言不变」按「Step 结构保留」执行，逐条登记在 `docs/ops/handlers-test-retirement.md` §2.1。
- **未决**：unit/integration 分层、并行化（`-p >1`）与 `all` 墙钟下降仍属 #3357 / #3339 / #3340 口径，本单不实施、不承诺下降。
- **checks**：selector 返回并实读 light-heavy / verification-matrix / plan-completeness / contract-check / external-api-check 五个模块；另有 `WARN:CHECK_UNKNOWN_TAG status:accepted`、`WARN:CHECK_UNKNOWN_TAG size:L` 与 `WARN:CHECK_CAP dropped=13`，已按原样登记。

*Model: deepseek/deepseek-v4.1-flash*
