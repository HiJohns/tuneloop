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
