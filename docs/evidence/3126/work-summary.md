## Work Summary

### Build & Gate

- evidence: `docs/evidence/3126/evidence.json`
- build: 1.0.0592696ff130
- commit: 0592696ff130cecd24fa57a88505292227284b24
- dirty: false
- gate: PASS (pre-ready-3126.json @ 20261206-010030)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R0 | PASS | docs/evidence/3126/R0-baseline-red.txt |
| R1 | PASS | docs/evidence/3126/R1-target-green.txt |
| R2 | PASS | docs/evidence/3126/R2-neighbors.txt |
| R3 | PASS | docs/evidence/3126/R3-fixture-guard.txt |
| R4 | PASS | docs/evidence/3126/R4-build.txt |

### G0 Golden Acceptance

- R0: PASS; negative: 修前用例意外通过（红样失真）或叠加改动导致失败原因不是 40312/40001 → 失败; observed: RED_UNEXPECTED_PASS=0（9 个目标用例在修前形态下无一通过），SIGNATURE_MISS=0（无 403 之外的门控失败形态）
- R1: PASS; negative: 仍返回 40312、跳过/删除用例、放宽既有断言 → 失败; observed: GREEN_40312_HITS=0（修后日志无 40312）+ gtg zero-case guard PASS（20 个 RUN，零用例/全 skip 均判失败）
- R2: PASS; negative: 员工门控被放宽（`TestCreateOrderStaffGate2964` 不再 40312）或任一邻居用例失败 → 失败; observed: NEIGHBOR_FAILS=0 且 TestCreateOrderStaffGate2964 PASS（员工仍被判 403/40312）
- R3: PASS; negative: 新构造器被改成员工语义、或 `MakeCustomer` 陷阱断言被删 → 失败; observed: GUARD_STAFF_TRUE=1（员工仍判员工）+ GUARD_LEGACY_TRAP=1（MakeCustomer 带 tid 即被门控拦）
- R4: PASS; negative: 任一包编译失败（含未同步的调用点）→ 失败; observed: 两处 exit 均为 0；仓库内 10 个 newCustomerOrderRouter 调用点与新签名一致（编译覆盖）

### Matrix n/n

- R0 修前形态可复现红：8 个门控类用例 40312 + 1 个陈旧断言用例失败 — PASS (docs/evidence/3126/R0-baseline-red.txt)
- R1 9 个目标用例转绿（修后） — PASS (docs/evidence/3126/R1-target-green.txt)
- R2 邻居不回归（门控正向 + 顾客推导 + 侧效应 + 门控单测） — PASS (docs/evidence/3126/R2-neighbors.txt)
- R3 夹具守卫钉住身份语义（防复发） — PASS (docs/evidence/3126/R3-fixture-guard.txt)
- R4 编译与全包编译冒烟 — PASS (docs/evidence/3126/R4-build.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.0592696ff130
- commit: 0592696ff130cecd24fa57a88505292227284b24
- dirty: false
- plan_sha256: 49ba9289beb1e6bf3d0eed957ae9090d51ef9bb040b3c809c0c32bc1f44c59b2
- head: 8d02e624dc461d3c1ce307766da1eada8a524cfb

### Conclusion

- 结论：两族根因均按计划修复——顾客域下单夹具改用生产顾客身份（backend/testutil/role_factory.go 新增 MakeOrderingCustomer：role=USER、无 tid/oid），IsStaffContext（backend/middleware/iam.go）与 backend/handlers/user_rental.go 的门控/推导零改动（D1/D2）；TestErrorCopy2771_BatchImport 的绑定失败码断言按 docs/spec/api/api.md 口径（绑定失败一律 40002）翻转为 40002（D3），非绑定分支的 40001 保持（D4）。
- 红绿实证：R0 用 -overlay 把 6 个测试文件换回 FIX_REF^（生产代码不变）→ 8 个门控类 HTTP 403 + 1 个 40001/40002 陈旧断言，RED_UNEXPECTED_PASS=0；R1 修后 9/9 通过且 GREEN_40312_HITS=0；R2 证明员工门控未放松（TestCreateOrderStaffGate2964 仍 403/40312）；P5 全量 gate 与 origin/develop 差分：HEAD 失败集是基线子集（基线 9 条本单红已消除，无新增）。
- 实现细节说明（计划内细化，未扩面）：TestCreateRentalOrder 的 instrument 补 OrgID，否则顾客 actor 去掉 tid/oid 后会退化为 40002「乐器归属信息不完整」；TestIntegration_Scenario1_RentalClosedLoop 的**下单路由**注入顾客身份、**浏览路由**（ListInstruments 以 tenant_id 过滤）保留租户上下文，断言逐字未改。
- 风险/未决：无代码侧未决项。scripts/verify-2771.sh 的 BATCH_MISSING_CODE 期望自 #2878 起与本仓现状失配，按 D5 不在本单修复（重放 #2771 历史证据属另一 Issue）。gate 侧两条环境注记：本机 /tmp 为受限 tmpfs，工作树改在 /home/coder/worktrees/tuneloop/wt-3126 执行；全量 gate 用 go test -p 1 串行化包（database 与 handlers 共用测试库时会并发争用同名 DB，属本机既有环境竞态，与本单改动无关）。
- 范围注记（透明披露）：docs/evidence/3126/claim-base.json 是 scripts/claim-base.sh 的认领期机器标记（P19 读取），由工具生成、非本单交付物，已随证据提交但未列入 changed-files 的 P6 范围集；计划 Files 未声明该标记（本单未改动计划）。
- 检查模块：light-heavy、verification-matrix、plan-completeness（frontend-diag / enum-validation 由 selector 返回但不适用：无前端改动、无枚举新增）；WARN:CHECK_UNKNOWN_TAG test-fixture|trunk-red|backend（选择器未识别，按计划 D8 记录，未静默忽略）。

*Model: deepseek/deepseek-flash*
