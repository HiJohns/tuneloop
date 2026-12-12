## Work Summary

### Build & Gate

- evidence: `docs/evidence/3358/evidence.json`
- build: 1.0.a20bdf1624a8
- commit: a20bdf1624a82326111ff7c595460c3c94719e0d
- dirty: false
- gate: not recorded (docs/evidence/3358/pre-ready-3358.json absent)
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

- R1: PASS; negative: 去掉 guarded 判定 → `R1_GUARDED_EXIT` 变 1、`R1_UNGUARDED_EXIT` 变 0；删掉 allow 分支 → `R1_ALLOW_EXIT` 变 1; observed: 负例已在自测内执行：unguarded 合成夹具 exit=1 且 VIOLATION 标记=1（R1_UNGUARDED_EXIT=1、R1_UNGUARDED_MARKERS=1）；guarded/allow/baseline 三例 exit=0。
- R2: PASS; negative: 保留任一无条件 skip → `R2_HEAD_VIOLATIONS` 非 0、`R2_GUARD_EXIT` 非 0；baseline 未清空 → `R2_HEAD_BASELINED` 非 0; observed: 负例未触发：HEAD 侧 0 违规、baseline 0 命中（BASELINED=0），base 34 → HEAD 19 的差额恰为退役/改写集合。
- R3: PASS; negative: 任一用例回退为 `t.Skip` → `R3_SKIP_COUNT` 非 0、`R3_PASS_COUNT` 小于 12；恢复任一条旧断言 → `R3_FLIP_OLD_ASSERTIONS` 非 0；`hasRequiredTables` 未删 → `R3_PLACEHOLDER_SKIPS` 非 0; observed: 负例未触发：12 用例 0 SKIP / 0 FAIL；D5 台账三处旧断言的精确文本计数全为 0（F1=F2=F3=0，R3_FLIP_OLD_ASSERTIONS=0）；占位 skip 与遗留 E2E 文件均为 0。
- R4: PASS; negative: 新增局部 DDL/`gorm.Open` → `R4_FIXTURE_DELTA` 非 0；删掉原始守卫输出行 → `R4_GUARD_RAW_VIOLATIONS` 缺失（MISS）判红；base worktree 建失败 → `R4_FIXTURE_BASE_VIOLATIONS` 变 0 判红；编译错误 → `R4_BUILD_EXIT` 非 0; observed: 负例未触发：相对 claim base 新增违规 0（delta=0），而守卫原始输出仍保留 VIOLATIONS=1 / RESULT: FAIL（存量 registration_address_3313_test.go，归 #3363）；base 工作树建成且 base 违规数=1，与冻结值一致（未退化为空集相减）。
- R5: PASS; negative: 删除非 skip 用例导致回归 → `R5_NEW_FAILURES` 非 0；gate 红且解析不到失败行 → `R5_FAILSET_FAILCLOSED` 变 1 且 `RESULT: FAIL`；BEFORE 取历史 925s → `R5_BEFORE_IS_SAME_HOST` 变 0；baseline worktree 不可建 → `R5_BASELINE_RESULT_PRESENT` 变 0; observed: 负例未触发：HEAD 与同机 baseline 失败集完全相同（13=13，两侧排序清单 sha256 相同，NEW_FAILURES=0）；红跑但解析不到失败行时 fail-closed 分支会判红（本轮 R5_FAILSET_FAILCLOSED=0 说明两侧失败行均已解析）。
- R6: PASS; negative: 文档漏域/漏行 → `R6_DOMAINS` 或 `R6_DOC_ROWS` 变小；漏翻转台账 → `R6_FLIP_LEDGER_ROWS` 小于 3；未回链 #3363 → `R6_KNOWN_VIOLATION_LINKED` 变 0；AFTER/BEFORE 与 R5 不一致 → 对应 MATCH token 变 0；篡改 AFTER 仍判绿 → `R6_NEG_TAMPER_MATCH` 变 1；顺手新增一个 `func Test` → `R6_TESTS` 非 1431; observed: 负例已执行：把文档 AFTER 篡改为 1689 后同一比较被拒绝（R6_NEG_TAMPER_PERFORMED=1、R6_NEG_TAMPER_MATCH=0）；文档 BEFORE=165 与 R5 同机 baseline 165 一致、AFTER=168 与 R5 实测一致；翻转台账 3 行与 #3363 回链均被计数。

### Matrix n/n

- (R1) 守卫自测红绿 — PASS (docs/evidence/3358/R1-guard-selftest.txt)
- (R2) 守卫对仓库实跑（退役前 baseline → 退役后 0 违规） — PASS (docs/evidence/3358/R2-guard-scan.txt)
- (R3) order 路径迁移 3 例改写（含 3 条断言翻转 + 旧断言清零） — PASS (docs/evidence/3358/R3-targeted-tests.txt)
- (R3) user_staff IAM 2 例改写（mock IAM + 调用计数） — PASS (docs/evidence/3358/R3-targeted-tests.txt)
- (R3) 占位与死守卫退役（cus_perm + merchant_setup） — PASS (docs/evidence/3358/R3-targeted-tests.txt)
- (R3) 两个占位 E2E 文件退役 — PASS (docs/evidence/3358/R3-targeted-tests.txt)
- (R4) 夹具守卫 delta + 原始输出保留 + 编译冒烟（Rev 2 改写） — PASS (docs/evidence/3358/R4-fixtures-compile.txt)
- (R5) 删除后不扩大失败集 + 同机前/后墙钟（Rev 2 改写） — PASS (docs/evidence/3358/R5-gate.txt)
- (R6) 退役/去重清单文档落库（Rev 2 改写：翻转台账 + #3363 回链 + 墙钟一致） — PASS (docs/evidence/3358/R6-retirement-doc.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.a20bdf1624a8
- commit: a20bdf1624a82326111ff7c595460c3c94719e0d
- dirty: false
- plan_sha256: 7d9da967c0301b52d374367b505144ff6b13f418cbd674230f53c2d1d9c07a4e
- head: 2131aa5216ac881c88f888dafc0f1de479f5030f

### Conclusion

_Model: add 3-5 lines of conclusion / risk / open items here._

### Conclusion

- **结论（Rev 2 对齐）**：计划 Rev 2 冻结的 5 项口径已全部落地——R3 增加 D5 翻转台账断言计数（`R3_FLIP_OLD_ASSERTIONS=0`）、R4 改为「相对 claim base 增量 0 + 两侧总量冻结 + 守卫原始输出保留」、R5 以**同机 baseline 实测**为 BEFORE（`R5_BEFORE_IS_SAME_HOST=1`，165s → AFTER 168s）、R6 计数翻转台账 3 行与 #3363 回链并保持 AFTER/BEFORE 双向一致（篡改负例被拒）。
- **风险（已披露）**：`backend/handlers/registration_address_3313_test.go` 的存量夹具违规（`Migrator().DropTable`）在 claim base 与 HEAD 两侧**同时存在**，本单按 D11 选 A 只验收增量，收敛由 **#3363** 承担；守卫原始 `VIOLATIONS=1` / `RESULT: FAIL` 原样保留在 R4 产物正文，产物末行仍是 `RESULT: PASS`（D12）。
- **风险（已披露）**：`TestLeaseFlow_*` 三条旧断言按 handler 现语义翻转（`pending → reserved`、`unavailable → rented`、`completed → returning`），台账 F1–F3 与精确文本计数一起入库；旧断言从未真实执行，翻转不改变任何历史绿/红结论。
- **成本（已接受）**：R5 按 D9/D13 使用 `--no-cache` 实跑两次全量（HEAD + 同机 baseline），P5 因此无法复用 R5 缓存、会在 fix commit 上再跑一次全量（计划已登记为已接受成本）；同机前后差值（165s → 168s）在噪声范围内，**本单不承诺也不宣称墙钟下降**。
- **未决**：unit/integration 分层、并行化（`-p >1`）与 `all` 墙钟下降仍属 #3357 / #3339 / #3340 口径；`WARN:CHECK_UNKNOWN_TAG status:wip` / `WARN:CHECK_UNKNOWN_TAG size:L` 与 `WARN:CHECK_CAP dropped=13` 已按原样登记（checks_applied 为 selector 实读的 5 个模块）。

*Model: opencode-go/deepseek-v4.1-flash*
