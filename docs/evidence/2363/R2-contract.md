# #2363 R2 回执 token 合同（非计划）

本文件由 **#3423** 引入，是 `scripts/verify-2363-settlement.sh` 调用
`verify_lib_finish`（`scripts/verify-lib.sh`，#3046 契约）时的对账输入。

- **这不是 #2363 的 Accepted Plan。** #2363 的 Accepted Plan 只存在于 GitHub 评论，
  从未落盘 `docs/evidence/2363/plan.md`；本目录**不新建** `plan.md`，以免与 #2363
  后续 `/analyze` 的写入冲突。
- 覆盖范围只有一个产物：R2 预生产 12 场景回执的**确定性 token 抽取产物**
  `docs/evidence/2363/R2-scenarios-verify.txt`，由 runner 的 `scenarios` 模式生成。
- 不重跑业务：#2363 的回执 `docs/evidence/2363/R2-owner-receipt.md` 是 Owner/ops 已在
  预生产签署的人工证据；本文件与 runner 都不读写数据库、不写业务数据，只做纯 python3
  的 markdown 结构化抽取。
- token 命名的唯一源是本文件的合同行；runner 侧不得另抄一份（#3046 规则 1）。
  `verify_lib_finish` 会把自身的 `VERIFY_HIT` / `VERIFY_MISS` / `VERIFY_MISMATCH` /
  `VERIFY_MANUAL` 摘要写进同一产物，因此本合同**只允许** `R2_*` 前缀，禁止占用
  lib 保留名（#3423 D7）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R2 | `FIX_REF=<fix sha> bash scripts/verify-2363-settlement.sh scenarios > tmp/2363-scenarios.txt && cp tmp/2363-scenarios.txt docs/evidence/2363/R2-scenarios-verify.txt` | `docs/evidence/2363/R2-scenarios-verify.txt` | exit 0 且含 `R2_ROWS=12` `R2_PASS=12` `R2_FAIL=0` `R2_MISSING=0` `R2_RECEIPT_VERSION=1` `R2_SIGNED=1` `R2_RECEIPT_OK=1` `R2_SCENARIOS_OK=1` | 8 个 token 全为期望值且末行 `RESULT: PASS` | 回执缺场景 / 订单号非法 / 结论非 PASS 或 FAIL → `R2_MISSING` 非 0 且 `R2_RECEIPT_OK=0`，产物末行 `RESULT: FAIL` | dev |
