## Work Summary

### Build & Gate

- evidence: `docs/evidence/3126/evidence.json`
- build: 1.0.17511240e77e
- commit: 17511240e77ec2e036b560624b83793e9308ddd8
- dirty: false
- gate: PASS (pre-ready-3126.json @ 20261206-023651)
- evidence rows: 8/8 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R0 | PASS | docs/evidence/3126/R0-baseline-red.txt |
| R1 | PASS | docs/evidence/3126/R1-target-green.txt |
| R2 | PASS | docs/evidence/3126/R2-neighbors.txt |
| R3 | PASS | docs/evidence/3126/R3-fixture-guard.txt |
| R4 | PASS | docs/evidence/3126/R4-build.txt |
| R5 | PASS | docs/evidence/3126/R5-1762-order-fixtures.txt |
| R6 | PASS | docs/evidence/3126/R6-family-sweep.txt |
| R7 | PASS | docs/evidence/3126/R7-plan-source.txt |

### G0 Golden Acceptance

- R0: PASS; negative: 修前用例意外通过（红样失真）或叠加改动导致失败原因不是 40312/40001 → 失败; observed: RED_UNEXPECTED_PASS=0（9 个目标用例在修前形态下无一通过）+ SIGNATURE_MISS=0（无 403 之外的门控失败形态）
- R1: PASS; negative: 仍返回 40312、跳过/删除用例、放宽既有断言 → 失败; observed: GREEN_40312_HITS=0（修后日志无 40312）+ gtg zero-case guard PASS（20 个 RUN，零用例/全 skip 均判失败）
- R2: PASS; negative: 员工门控被放宽（`TestCreateOrderStaffGate2964` 不再 40312）或任一邻居用例失败 → 失败; observed: NEIGHBOR_FAILS=0 且 TestCreateOrderStaffGate2964 PASS（员工仍被判 403/40312）
- R3: PASS; negative: 新构造器被改成员工语义、或 `MakeCustomer` 陷阱断言被删 → 失败; observed: GUARD_STAFF_TRUE=1（员工仍判员工）+ GUARD_LEGACY_TRAP=1（MakeCustomer 带 tid 即被门控拦）
- R4: PASS; negative: 任一包编译失败（含未同步的调用点）→ 失败; observed: 两处 exit 均为 0；handlers 包内 newCustomerOrderRouter 调用点与新签名一致（编译覆盖）
- R5: PASS; negative: 任一门控类用例仍 403、用例被删改 skip、既有断言被放宽、红样里某例意外通过 → 失败; observed: RED_1762_UNEXPECTED_PASS=0（修前 3 例无一通过）+ SIGNATURE_MISS=0 + 修后日志 40312 命中 0
- R6: PASS; negative: 本族仍有失败且未逐条列出归属 Issue 号；或 `-run` 零匹配假绿（`FAMILY_TESTS_EXECUTED=0`）→ 失败; observed: 族级 10 例全 PASS，无残留 `FAIL: <TestName>` 行 → 本族 trunk 红已清空
- R7: PASS; negative: evidence.json` 缺 `plan_sha256`、gate 与 plan hash 不一致、计划评论与 `plan.md` 不同（任一源漂移）→ `PLAN_SOURCE_OK` 变为 0 → 失败; observed: 四源 sha256 全部相等且非空（任一源缺失或不一致 → PLAN_SOURCE_MISSING>0 判失败）

### Matrix n/n

- R0 修前形态可复现红：8 个门控类用例 40312 + 1 个陈旧断言用例失败 — PASS (docs/evidence/3126/R0-baseline-red.txt)
- R1 9 个目标用例转绿（修后） — PASS (docs/evidence/3126/R1-target-green.txt)
- R2 邻居不回归（门控正向 + 顾客推导 + 侧效应 + 门控单测） — PASS (docs/evidence/3126/R2-neighbors.txt)
- R3 夹具守卫钉住身份语义（防复发） — PASS (docs/evidence/3126/R3-fixture-guard.txt)
- R4 编译与全包编译冒烟 — PASS (docs/evidence/3126/R4-build.txt)
- R5 同类用例补齐（#1762 下单点）：修前 3 例恒 403、修后 3 例 201 — PASS (docs/evidence/3126/R5-1762-order-fixtures.txt)
- R6 下单族级清扫（堵 P5 subset 盲区） — PASS (docs/evidence/3126/R6-family-sweep.txt)
- R7 四源一致（计划评论 / plan.md / gate / evidence 的 plan hash） — PASS (docs/evidence/3126/R7-plan-source.txt)
- total: 8/8 rows PASS

### Provenance

- build: 1.0.17511240e77e
- commit: 17511240e77ec2e036b560624b83793e9308ddd8
- dirty: false
- plan_sha256: 0018d331165842bedf0afc6645dfa959ccb13a834137474851fbb6476229dacb
- head: 684796d229a5a2d2ddd5e4a1c36aa46ebc91bb97

### Conclusion

- 结论：Round 1 审计的两个阻断项均已闭环。① 同类路径漏检：`backend/handlers/user_rental_1762_test.go` 的 3 个顾客域下单用例改用生产顾客身份（`MakeOrderingCustomer`：role=USER、无 tid/oid），instrument fixture 补 `OrgID`、两个单件用例补 tenant/site FK seed；R5（3 例红→绿）+ R6（族级 10/10 PASS）证明本族 trunk 红已清空。② 四源不可追溯：`evidence.json` 顶层落 `plan_sha256`，R7 断言 COMMENT/PLAN/GATE/EV 四个 sha256 全部相等。
- 门控零改动（D2）：`backend/middleware/iam.go` 与 `backend/handlers/user_rental.go` 未动；R2 的 `TestCreateOrderStaffGate2964` 仍 PASS（员工拦截未放松），R3 夹具守卫钉住「顾客不是员工 / 员工仍是员工 / MakeCustomer 带 tid 会被拦」三条语义。断言零放宽：本单只改夹具身份与 seed，以及 `error_copy_2771_test.go:211,220` 的陈旧码值（40001→40002；非绑定分支 243/271 保持 40001）。
- 实现细化（计划内，已披露）：r0/r5 的红样基准由隐式 `FIX_REF^` 改为显式 `RED_BASE_REF`（默认仍为 `$FIX_REF^`，本单传 `origin/develop`=`152e5ee54`）。原因：Rev 2 的 fix commit 之前已有 Rev 1 的 fix commit，`FIX_REF^` 已包含第一轮修复，用它取「修前形态」会让红样失真（实测 9 例全绿）；provenance 仍锚定 fix commit（P14 PASS），合同断言与 token 未变。
- 风险/未决：`scripts/verify-2771.sh:139` 的 `BATCH_MISSING_CODE` 陈旧期望按 D5 不在本单修复，由 #3128 承接（`status:accepted`）；无代码侧未决项。gate 环境注记：全量 gate 用 `go test ./... -p 1` 串行化包（本机 database 与 handlers 共用测试库会并发争用），worktree 在 `/home/coder/worktrees/tuneloop/wt-3126`（本机 /tmp 为受限 tmpfs）。
- 检查模块：`light-heavy` / `verification-matrix` / `plan-completeness`（selector 另返回 `frontend-diag` / `enum-validation`：本单无前端改动、无枚举新增 → N/A）。`WARN:CHECK_UNKNOWN_TAG test-fixture|trunk-red` 按 D8 记录，未静默忽略；`WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md`。部署侧待办：none。

*Model: deepseek/deepseek-flash*
