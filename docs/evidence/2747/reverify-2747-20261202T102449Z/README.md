# Reverification 2747-20261202T102449Z

Round 2 audit (`#2747`, 2026-12-02T10:24:49Z) rejected the Issue for exactly one
blocking reason (F1): the previous full-suite run used the bare
`go test ./...`, so `tuneloop-backend/handlers` — the only product package changed
by this Issue — was cut off by the `go test` default `-timeout 10m` on **both**
sides. An empty `failures-new.txt` then proved nothing, because both sides stopped
at the same second.

The Auditor therefore issued `## Verification Request (no code changes)` with
request_id `2747-20261202T102449Z`: re-run the same gate with the repository's own
batch-gate convention (`-timeout 20m -p 2`) so the changed package runs to the end.
No business code, plan row, or frozen evidence is modified by this round.

## Requested command

```
bash ~/.config/opencode/scripts/pre-ready-check.sh 2747 \
  --summary-file tmp/fix-summary-2747-r4.md \
  --changed-files tmp/pre-ready-2747-changed.txt \
  --evidence-file docs/evidence/2747/evidence.json \
  --plan-hash 6b05b8ffd359b18e3a5a595d23e5d0815187c926acd2fa9b96370f3b81a0c2ac \
  --affected-cmd "cd backend && go test ./handlers ./services -run 'TestUserCache2747|TestPersonnel2747|TestUserManagement2747|TestUserRolesBackfill2747Shadow|TestNormalizeToFunctionalRole2747Legacy' -count=1" \
  --baseline origin/develop \
  --full-gate-cmd "cd backend && go test ./... -count=1 -timeout 20m -p 2" \
  --allow-file docs/evidence/2747/claim-base.json \
  --report docs/evidence/2747/pre-ready-2747.json
```

The gate result is persisted through `--gate-cache-dir tmp/gate-cache-2747-rv5`
(the request explicitly allows recovering the P5 artifacts from the gate cache,
because `pre-ready-check.sh` deletes its own data directory on exit).

## Artifacts

| file | content |
|---|---|
| `gate-head.json` / `head-full-gate.log` | full gate at HEAD `a8e74dc7f` (the fix commit lineage) |
| `gate-baseline.json` / `baseline-full-gate.log` | full gate at today's `origin/develop` `a37dee7e1` |
| `failures-head.txt` / `failures-baseline.txt` / `failures-new.txt` | failure-set diff (must be empty) |
| `gate-baseline-requesttime.json` / `baseline-requesttime-full-gate.log` / `failures-baseline-requesttime.txt` | supplementary run at `71c1525da`, the `origin/develop` the Round 2 audit actually recorded |
| `run-context.txt` | commit SHAs used for each side |

## Gate results (command: `cd backend && go test ./... -count=1 -timeout 20m -p 2`)

| side | commit | handlers | unit-test failures | exit |
|---|---|---|---|---|
| HEAD | `a8e74dc7f` | `ok tuneloop-backend/handlers 786.977s` | 5 (`TestTenantIDP4Batch1*`, package `database`) | 1 |
| `origin/develop` (request time) | `71c1525da` | `ok tuneloop-backend/handlers 785.899s` | 5, **identical set** | 1 |
| `origin/develop` (today) | `a37dee7e1` | 5 test failures (see below) | 10 | 1 |

- F1 is resolved: `tuneloop-backend/handlers` runs **to completion on both the
  request-time baseline and HEAD** (`~786s`, well under the 20m budget), so the
  failure sets are now distinguishable.
- HEAD `failures-head.txt` is byte-identical to the request-time baseline
  `failures-baseline-requesttime.txt` (5 pre-existing `database` drill failures,
  `TENANT_ID_DRILL_STRICT` fixture missing `public.brand_configs`).
- `failures-new.txt` is empty against both baselines.

## Baseline drift on `origin/develop` (not caused by this Issue)

`origin/develop` moved from `71c1525da` (the commit the Auditor recorded) to
`a37dee7e1` while this round ran. Between the two, three merges added stale
expectations in `backend/handlers`, so today's develop tip is red while HEAD and
the request-time baseline are green:

| failing test on today's develop | introduced by | why |
|---|---|---|
| `TestCreateUserMissingUsername_2366` (expected `40001`, got `40002`) | `de805ae69` (#2769) | binding failure code unified to `40002`; the older test still expects `40001` |
| `TestCreateUser2309_BindFailurePurgesIAM`, `TestCreateUser2309_LocalTxFailurePurgesIAM`, `TestResolveMerchantScopePreFixRed_2364` (expected `500`, got `403`) | `c9a99dfb5` (#2766) | new scope pre-check returns `403` before `iamClient.CreateUser`, so the IAM-failure path is no longer reached |
| `TestSyncUsers_ScopeFilter` (expected `1`, got `0`) | `70a7d27f6` (#2767) | sync scope now derives from the user's deepest relation |

None of these files, tests, or code paths are touched by this Issue (`### Files`
covers `role_deref`/`user_cache`/`personnel`/`user_management`/`user_roles_backfill`
/`reconcile-user-cache.sh` only). They are a develop-side regression to be fixed by
the Issues that own those expectations, not by extending this Issue's frozen
contract.

## Status of the three assertions in the request

1. `grep -cE '^ok[[:space:]]+tuneloop-backend/handlers' head-full-gate.log` = **1** ✅
2. same for the baseline: **1** on the request-time baseline (`71c1525da`,
   `baseline-requesttime-full-gate.log`) ✅ — on today's moved `origin/develop` the
   package also ran to completion, it simply reports real failures introduced after
   the request (drift table above), which is why the supplementary pinned run exists.
3. `wc -c < failures-new.txt` = **0** ✅ and neither `failures-*.txt` contains
   `FAIL tuneloop-backend/handlers` ✅

## Gate report regeneration (`pre-ready-2747.json`)

The Auditor request also asks for the gate report to be regenerated with the
same full-gate command. It was re-run through `tmp/run-pre-ready-rv6.sh`
(log: `command-2-pre-ready.log`), byte-identical to the request's argument list
except for two kinds of `--allow-file`:

- `docs/evidence/2747/claim-base.json` — host-local claim marker, named by the request;
- `docs/evidence/2747/pre-ready-2747.json` and the 15 files under
  `docs/evidence/2747/reverify-*/` — the artifact tree the request itself
  mandates (`artifact_dir`), which cannot appear in the frozen `### Files` list.
  No product/source file is allowed through.

Result: `RESULT: PASS`, `overall=PASS`, all 20 checks PASS/N/A
(`P4 PASS`, `P5 PASS`, `P6 PASS`, `P12/P13/P14/P17/P19 PASS`). P5 reused the
gate cache for `a8e74dc7f` (HEAD) and `a37dee7e1` (today's `origin/develop`),
which is the recovery path the request explicitly allows; the full logs of both
runs are kept next to this file.

### Why the report shows `P5 PASS` while today's baseline log shows `FAIL handlers`

P5 diffs the failure **sets**; `failures-new.txt` is empty, i.e. HEAD adds no
new failure against `origin/develop`. The HEAD-side log is the one that matters
for F1 and it is green (`ok tuneloop-backend/handlers 786.977s`), as is the
request-time baseline. The five handler failures on today's develop tip were
merged in after the request (`de805ae69`, `c9a99dfb5`, `70a7d27f6`) and belong
to #2769 / #2766 / #2767 — none of them touches a file of this Issue.
