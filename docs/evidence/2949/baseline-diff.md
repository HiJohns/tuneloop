# Baseline 差分 — #2949（batch `2026-12-03-2949`）

- fix commit：`f9b6d1036890439041bdda5e79ba24e780c7cc66`
- 批次产物：`docs/evidence/batch/2026-12-03-2949/full-gate.txt`
- 命令：`cd backend && go build ./... && go test ./... -count=1 -timeout 40m -p 1`
- 环境：`POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust`、
  `TUNELOOP_DB=TUNELOOP_TEST_DB=tuneloop_test_2949`、`KEEP_TEST_DB=1`
- baseline：`origin/develop`（本次 gate 时的 tip；`merge-base` = claim base `aca2405331`）

## 汇总

| 指标 | 值 |
|---|---|
| `FULL_SUITE_EXIT` | `0` |
| `FAIL_COUNT` | `0` |
| `PANIC_COUNT` | `0` |
| `BASELINE_FAIL_COUNT` | `17`（16 条 `--- FAIL:` + 1 条 `PKG:` 行） |
| `FULL_GATE_NEW_FAILURES` | `0` |
| `NEW_PANIC_COUNT` | `0` |
| `FLAKY_TESTS` | （空） |

## HEAD（`f9b6d1036`）`--- FAIL:` 清单

无（全部包 `ok`：`handlers` 807s、`database` 9.4s、`services` 11.2s、`middleware`、`models`、`service` 等）。

## baseline（`origin/develop`）`--- FAIL:` 清单（16 条 + 1 条 PKG 行）

| # | 用例 | 归类 |
|---|---|---|
| 1 | `TestAccountMergeSiteVariant_2794` | 本单 F1 / F1b 修复（角色派生断言 + 损坏输入拒绝） |
| 2 | `TestComplete2116_ShippingDirectBlocked` | 本单 F2 修复（#2827 中文文案断言） |
| 3 | `TestReassignRepairService_2229_Validation` | 本单 F3 修复（#2827 中文文案断言） |
| 4 | `TestSyncUsers_ScopeFilter` | 本单 F4 修复（补 `sites` 夹具） |
| 5 | `TestBatchCreateOrder_DepositWaiverGate` | baseline 独有（HEAD 基线树早于该用例语义变更，HEAD 全绿） |
| 6 | `TestBatchCreateOrder_RentDaysOverridesEndDate` | 同上 |
| 7 | `TestCreateOrder_DepositWaiverGate` | 同上 |
| 8 | `TestCreateOrder_NoRentDays_LegacyPath` | 同上 |
| 9 | `TestCreateOrder_RentDaysOverridesEndDate` | 同上 |
| 10 | `TestCreateRentalOrder` | 同上 |
| 11 | `TestDepositTiers_2321_BatchMixed` | 同上 |
| 12 | `TestDepositTiers_2321_OrderDetailExposesReducedFields` | 同上 |
| 13 | `TestDepositTiers_2321_Single` | 同上 |
| 14 | `TestErrorCopy2771_BatchImport` | 同上 |
| 15 | `TestIntegration_Scenario1_RentalClosedLoop` | 同上 |
| 16 | `TestPayscorePath` | 同上 |
| — | `PKG:tuneloop-backend/handlers` | baseline 包级 `FAIL` 行（由上述失败推出） |

> 说明：`BASELINE_FAIL_COUNT` 受 baseline 树的实际 tip 影响（`origin/develop` 在 Rev 3 定稿后前移了 255 个提交），
> 故 §6 只把它当「实测值」记录，判据仍为 `FULL_SUITE_EXIT=0` / `FAIL_COUNT=0` / `PANIC_COUNT=0` /
> `FULL_GATE_NEW_FAILURES=0` / `FLAKY_TESTS` 为空。

## 结论

HEAD 相对 baseline **没有新增失败**，且全量套件 **0 FAIL / 0 panic / 无 flaky**；#2949 正文登记的残留失败在 HEAD 上已全部消失
（`docs/evidence/2949/R1..R8` 的定向红/绿回放见各自产物）。
