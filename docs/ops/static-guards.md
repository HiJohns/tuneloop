# Static Guards

> Issue #3473 — automatic call points for the static guards introduced by #3431/#3046.

## Single aggregate entry

`scripts/run-static-guards.sh` is the only aggregate static-guard entry. It runs
every registered guard, fails closed when a guard is missing or exits non-zero,
and prints machine-readable tokens:

```bash
bash scripts/run-static-guards.sh            # run all registered guards
bash scripts/run-static-guards.sh --list     # print registered guard paths
bash scripts/run-static-guards.sh --root DIR # resolve guards under another root
```

Exit code `0` only when every registered guard exists and exits `0`.
Tokens: `GUARDS_LISTED`, `GUARDS_RUN`, `GUARDS_FAILED`, `GUARDS_MISSING`,
followed by `RESULT: PASS|FAIL`.

Registered guards (exactly two in this change):

| Guard | Purpose |
|-------|---------|
| `scripts/tests/test_verify_heavy_lock_dir.sh` | `scripts/verify-*.sh` must pass a lock-dir variable (`$LOCK_DIR` / `$HEAVY_LOCK_DIR` / `$OPENCODE_LOCK_DIR`) to `heavy-run.sh`/`heavy-lock.sh` `--dir` |
| `scripts/tests/test_verify_runners_use_lib.sh` | Evidence runners (`scripts/verify-*.sh`) must source `scripts/verify-lib.sh` (frozen allowlist may only shrink); `scripts/verify-request.sh` is exempt by exact path as the #3357 production CLI; must pass `scripts/check-evidence-pins.sh` (no history-derived fix commit) |

## Three call points

1. **Full gate / pre-ready P5**: repository root `.opencode-full-gate` contains
   the single line `bash scripts/gate.sh`. `pre-ready` P5 resolves that file and
   runs `scripts/gate.sh`, whose static-guard pre-stage executes
   `scripts/run-static-guards.sh` before creating the log, validating a
   decision, planning scope, or taking the repo lock. Failures are hard failures
   (`STATIC_GUARDS_FAILED>=1`, `RESULT: FAIL`, exit 1).
2. **Batch gate**: `scripts/batch-gate.sh` delegates to
   `bash scripts/gate.sh --stream`, so every batch gate runs the same static
   pre-stage without any second wiring point.
3. **Manual entry**: `make gate-static` calls
   `bash scripts/run-static-guards.sh` for developers who want to run only the
   static guards.

The gate pre-stage supports `--static-only` (run only the static stage and
print `RESULT: PASS|FAIL` without lock/decision/Go/DB) and the explicit escape
hatch `GATE_STATIC_GUARDS=0` (prints `STATIC_GUARDS_ENABLED=0`; invalid values
fail with `ERROR:GATE_STATIC_GUARDS_INVALID` and exit 2). `--print` only emits
`STATIC_GUARDS_ENABLED=<0|1>` and never executes guards; `--selftest` stays
offline (its nested execution cases set `GATE_STATIC_GUARDS=0`).

## Extending the guard list

1. Add the new guard's repository-relative path to the `GUARDS` array in
   `scripts/run-static-guards.sh` (one path per line).
2. Keep the guard's own entry point self-contained and fail-closed (exit 1 on
   violation; print machine-readable tokens).
3. Add or update a case in `scripts/tests/test_run_static_guards.sh` if the
   aggregate contract changes.
4. Update the table above and run `make gate-static` (or
   `bash scripts/run-static-guards.sh`) to confirm `GUARDS_FAILED=0`.

## Scope

This change wires only the two guards named in #3473. Other static checks
(`scripts/check-test-fixtures.sh`, `scripts/check-test-skips.sh`, doc checkers)
are intentionally out of scope and can be added later through the extension
steps above. No file under `~/.config/opencode` is modified; the automatic
call point is closed by the repository-local `.opencode-full-gate` file read
by `pre-ready` P5.
