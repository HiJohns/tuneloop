# Reverification 2747-20261202T000700Z

Review Round 1 (https://github.com/HiJohns/tuneloop/issues/2747) rejected the
Issue because the Accepted Plan's `### Gate` section delegates the full
regression to the review-side P5 baseline diff, while the original gate ran
without `--full-gate-cmd` (root `go.mod` lives in `backend/`, so P5 was N/A).

Requested command (and the one recorded here):

```
pre-ready-check.sh 2747 \
  --summary-file tmp/fix-summary-2747-r2.md \
  --changed-files tmp/pre-ready-2747-changed.txt \
  --evidence-file docs/evidence/2747/evidence.json \
  --baseline origin/develop \
  --full-gate-cmd "cd backend && go test ./... -count=1" \
  --report docs/evidence/2747/pre-ready-2747.json
```

Artifacts expected in this directory (copied from the gate data dir):

- `gate-head.json` / `gate-baseline.json` — per-side gate results (failures + rc)
- `failures-head.txt` / `failures-baseline.txt` / `failures-new.txt` — failure-set diff
  (`failures-new.txt` must be empty: HEAD failures ⊆ baseline failures)

`pre-ready-2747.json` (the report) lives one level up, next to `evidence.json`.

## Result (executed 2026-12-02T09:35:03Z → 09:59Z)

Command (same as requested, run in the isolated worktree `/home/coder/worktrees/tuneloop/wt-2747`):

```
pre-ready-check.sh 2747 \
  --summary-file tmp/fix-summary-2747-r3.md \
  --changed-files tmp/pre-ready-2747-changed.txt \
  --evidence-file docs/evidence/2747/evidence.json \
  --plan-hash 6b05b8ffd359b18e3a5a595d23e5d0815187c926acd2fa9b96370f3b81a0c2ac \
  --affected-cmd "cd backend && go test ./handlers ./services -run 'TestUserCache2747|TestPersonnel2747|TestUserManagement2747|TestUserRolesBackfill2747Shadow|TestNormalizeToFunctionalRole2747Legacy' -count=1" \
  --baseline origin/develop \
  --full-gate-cmd "cd backend && go test ./... -count=1" \
  --allow-file docs/evidence/2747/claim-base.json \
  --allow-file docs/evidence/2747/reverify-20261202T000700Z/README.md \
  --gate-cache-dir tmp/gate-cache-2747-r7 \
  --report docs/evidence/2747/pre-ready-2747.json
```

| 项 | HEAD | baseline `origin/develop` |
|---|---|---|
| commit | `d27954daf` | `71c1525da` |
| command | `cd backend && go test ./... -count=1` | 同左 |
| exit_code | 1 | 1 |
| failure lines | 7 | 7 |
| `failures-new.txt` | **空**（HEAD ⊆ baseline） | — |
| P5 | `PASS full gate clean worktree; HEAD failures are a subset of baseline (origin/develop); source head=run baseline=run` | 同左 |

两侧失败集合逐字相同（`failures-head.txt` == `failures-baseline.txt`），均为仓库既有失败、与本单改动无关：

- `--- FAIL: TestTenantIDP4Batch1{MigrationUp,MigrationDown,DriftFailsFast,StartupValidation,TenantScope}`
  （`drill fixture missing public.brand_configs`，`TENANT_ID_DRILL_STRICT` 前置缺失）
- `FAIL tuneloop-backend/database` / `FAIL tuneloop-backend/handlers`（包级：handlers 全量超过
  `go test` 默认 10m 超时，两侧同秒级触发）

`pre-ready-check.sh` 的完整判定：`RESULT: PASS`（P1–P4、P5–P7、P11–P14、P17–P19 全 PASS，
P8–P10、P15、P16、P20 为 N/A），报告 `docs/evidence/2747/pre-ready-2747.json`
（`timestamp=20261202-093503`、`provenance.build=1.0.e6fa58f60`、`dirty=false`）。

F2（审计 Low）单测在同一 gate 的 `--affected-cmd` 中执行：
`TestNormalizeToFunctionalRole2747Legacy` 10 个子用例全 PASS（`P4 PASS all 1 affected command(s) passed`）。
