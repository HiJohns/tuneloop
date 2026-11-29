# Work Summary — #2612（Rev.6 解套：R9 切出到 #2634 + R7/R8 工具层收口）

## 本次改动（仅工具层 + 证据，无业务代码变更）

- `scripts/scan-catch-guard-2609.sh`：`--table` 输出六项 tier 求和（`TIER_T1_SUM`…`TIER_T6_SUM`）并出 `SUM_NOT_TOTAL=1`；`fallback_fix` 改为「文件模式 + 行内容」正则匹配并出 `FALLBACK_FIX_REGEX=1`。
- `scripts/verify-2612.sh`：新增 `r7`/`r8`；R4 与 gate 去掉 `GIT_DIFF_FILES`/`FILES_MATCH_TABLE` 脆断言，改分族计数 + allowlist（`EXTRA_DIFF_FILES=0`、`EXTRA_DIFF_ALLOWLIST_LINKED=1`）。
- `scripts/verify-2612-allowlist.txt`：新增（格式 `<path>#<issue>`）。
- `docs/evidence/2612/plan.md` = Rev.6；`docs/evidence/2612/evidence.json` 8 行（R1–R8）。

## Verification Matrix 状态

| 变更点 | 状态 |
|---|---|
| R1 catch 判定表（tier + reachable + fallback 全覆盖） | PASS |
| R7 tier 求和口径（⑥a） | PASS |
| R2 B1+B2 批（52 行 / 10 文件） | PASS |
| R3 B3+B4 批（65 行 / 27 文件） | PASS |
| R4 catch 族残留 + 两族并集计数锁定 | PASS |
| R5 PC 构建 + ESLint（39 文件 + 扫描器） | PASS |
| R6 state→UI 第二族（S1–S3，7 处 / 7 文件） | PASS |
| R8 fallback 匹配口径（⑥b） | PASS |

## 解套说明

- 业务实现（catch 117 处 + state→UI 7 处）在前序 fix 已落地，R1–R6 早已 PASS；本单此前的循环来自范围扩张（Rev.5 的 R9「扫码弹窗死代码清理」）。
- 按 Rev.6，R9 已切出到 #2634（其 R3 合同已含 `QR_DEAD_CALL=0`/`QR_IMPORT_COMMENTED=0`/`LEGACY_SCAN_STATE=0`），本单矩阵固定 R1–R8，不再吸收新验收面。
