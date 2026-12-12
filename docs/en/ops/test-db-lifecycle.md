# Test database lifecycle (handlers)

> #2341 (template DB + fail-fast + dirty self-healing) and #2342 (fresh-install replay of the migration chain).
> Applies to the `backend/handlers` test suite only; production paths are unaffected.

## Initialization order

1. `TestMain` resolves the run DB name (`TUNELOOP_TEST_DB` or per-node `tuneloop_test_<node>_<hash>`).
2. `PrepareRunDatabase` (#3340) ensures the shared template `tuneloop_test_template` exists and is fresh **and** clones the run database on the same maintenance connection under the same `pg_advisory_lock`; when missing/stale it rebuilds in production fresh-install order:
   **`CREATE DATABASE` → migration chain replay (idempotent shim, #2342) → AutoMigrate (missing tables only) → PostAutoMigrate (iam_sub / plain SQL tables) → seed (system default pricing template) → write meta stamp**.
3. `CREATE DATABASE <run> TEMPLATE tuneloop_test_template` (fast clone) inside that same lock section, so concurrent workers serialize ensure+clone.
4. `database.InitDB(run)` → `AssertCentsSchema` (money columns must be bigint) → `m.Run()`.

The meta stamp (`_test_template_meta`) is the model-list hash + seed fingerprint + **migration-chain fingerprint / up-file count / final schema version**; any change marks the template stale and triggers a rebuild.

## Migration replay and the idempotent shim (#2342)

The 217 up files in `backend/database/migrations/` are **not** modified (golang-migrate tracks version + dirty only, with no content checksum; editing history gives zero benefit on applied databases and costs merge conflicts). Instead the test template builder applies an idempotent transform in memory and replays the whole chain; files on disk stay untouched and the production `migrate` path never references this code.

| Original statement | Rewrite | Why |
|---|---|---|
| `CREATE TABLE x` | `CREATE TABLE IF NOT EXISTS x` | historical tables (e.g. 001) coexist with AutoMigrate and repeated replays |
| `CREATE [UNIQUE] INDEX i ON t` | `CREATE [UNIQUE] INDEX IF NOT EXISTS i ON t` | indexes can be created repeatedly |
| same, but the target table does not exist yet | wrap in `DO $$ ... IF to_regclass('t') IS NOT NULL THEN EXECUTE ...` | `20260630003` indexes `appeals` while the table is created later by `20260706002` |
| `ALTER TABLE t ...` | `ALTER TABLE IF EXISTS t ...` | historical ALTER-before-CREATE ordering |
| `ALTER TABLE t ADD COLUMN c` | `ADD COLUMN IF NOT EXISTS c` | repeated column adds |
| `INSERT/UPDATE/DELETE/WITH ...` referencing a possibly missing table | wrap in `DO $$ ... IF to_regclass(...) IS NOT NULL THEN EXECUTE ...` | early backfills precede table creation; on an empty database there is nothing to backfill, so skipping is equivalent |

Final schema = migration chain ∪ AutoMigrate(missing tables), matching a long-lived database's end state. On success the meta records `migrations_hash / migrations_count / migrations_version`, and the log prints:

```text
[test-template] migrations replayed: files=399 up=217 statements=1730 ... version=20261112003
```

### Failure handling (no silent skips)

- A replay failure produces `FATAL: ensure template: template: build failed: ...` and **exits the process**; it never degrades into "skip migrations". The error names the failing statement and SQLSTATE.
- A statement shape not covered by the rules (D5) must be handled by adding a rule for that statement (`CREATE/ALTER/index/DML guard`) — never by relaxing the failure into `|| true`.
- A missing or empty migrations directory fails explicitly (`template: migrations signature` / `migration source: no .sql files`).
- Evidence/diagnostic mode only: `TUNELOOP_TEMPLATE_MIGRATION_SHIM=off` skips the transform and replays raw files, reproducing #2341's red (`relation "appeals" does not exist`). The signature carries `shim=off`, so such a build can never be considered up to date by a normal template.

## fail-fast (money columns)

After cloning, every `models.Cents` column of every model is checked. Any non-`bigint` column (e.g. a test downgraded it to `numeric(10,2)`) fails with:
`FATAL: cents schema drifted (expected bigint): <table.column>=<type>; rebuild the template with FORCE_TEMPLATE_REBUILD=1`.
Reason: `Cents.Scan` treats numeric as yuan and multiplies by 100, silently producing 100x amounts.

## Cleanup

- On suite exit: close the pool → `DROP DATABASE <run> WITH (FORCE)`; the **template is kept** as a shared fixture (rebuildable at any time).
- Set `KEEP_TEST_DB=1` to keep the run DB for debugging.
- Force a template rebuild: `FORCE_TEMPLATE_REBUILD=1 go test ./handlers/ ...` (drops the template first).

## Per-worker isolation (#3340)

### Concurrency model: a worker is a test process

`GATE_HANDLERS_SHARDS` in `scripts/gate.sh` selects how many `handlers` shard processes run. The **unit of concurrency is the test process**; each process still runs its tests serially (no `t.Parallel`, see below).

| Concept | Definition |
|---|---|
| N (requested shards) | `GATE_HANDLERS_SHARDS`; when unset, the built-in default in `scripts/gate.sh` applies |
| Effective shards N_eff | `N_eff = min(N, nproc, MemAvailable / GATE_SHARD_MIN_MEM_MB)`; `GATE_SHARD_MIN_MEM_MB` derives from the measured R1 peak (see "Per-worker memory floor derivation") |
| M (in-process parallelism) | 1 (Go default; `-parallel` is not set) |
| Concurrent test processes | N_eff (handlers) + `GATE_GO_PARALLEL` (non-handler packages, default 1) |

When `N_eff < N` the gate prints `WARN:HANDLERS_SHARDS_CLAMPED requested=<n> effective=<n> mem_available_mb=<n> nproc=<n>` (fail-safe, never a silent downgrade); `N_eff < 1` becomes 1. `GATE_HANDLERS_SHARDS=1` is the **one-switch rollback**: the command string is byte-identical to the #3315 serial command and `TUNELOOP_TEST_WORKER` is explicitly unset.

Non-handler packages run **after every shard has finished** (serial, `GATE_GO_PARALLEL`): the `services` / `database` scratch tests resolve the same base database as worker 0, and worker 0 runs `DROP DATABASE … WITH (FORCE)` when its `TestMain` exits, so overlapping them terminates the other package's connections and produces `SQLSTATE 57P01` (an absolute red token).

### Database/schema naming and cleanup

- worker 0: keeps the original run DB name (`TUNELOOP_TEST_DB` or the per-node `tuneloop_test_<node>_<hash>`); **the serial path is unchanged**.
- worker k>0: `<base>_w<k>` (still matching the `^tuneloop_test(_[a-z0-9_]+)?$` allowlist).
- `TUNELOOP_TEST_WORKER` unset / empty / `0` → no suffix; non-integer, negative or `>63` → `FATAL` (never sanitized and reused).
- `TestMain` prints `TEST_DB_NAME=<name>` and `TEST_DB_WORKER=<k>` at startup (machine-checkable tokens).
- Each worker runs `DROP DATABASE <run> WITH (FORCE)` when its `TestMain` exits; `KEEP_TEST_DB=1` keeps it; leftovers from killed workers are healed by the next clone's `DROP IF EXISTS`.

### Template reuse and the clone lock

All workers share the template `tuneloop_test_template`. `TestMain` calls `testfixtures.PrepareRunDatabase`, which performs "ensure template → clone run DB" on **one maintenance connection under one `pg_advisory_lock(7341001)`**.

Previously `EnsureTemplate` and `CloneTemplate` were two independent calls and only the former took the lock; `templateUpToDate` opens a connection to the template database, so interleaving with another worker's `CREATE DATABASE … TEMPLATE` produced `source database "tuneloop_test_template" is being accessed by other users`. After the merge, ensure (including the meta query) and clone are serialized and no template session survives the lock section; `EnsureTemplate` / `CloneTemplate` remain as equivalent wrappers.

### Why process workers instead of `t.Parallel` (evaluation)

| Obstacle | Fact (reproducible) | Impact |
|---|---|---|
| The DB handle is a process-wide singleton | `backend/database/db.go` `SetDB`/`GetDB` read `var dbInstance *gorm.DB`; handlers use `database.GetDB()` 800+ times | Parallel tests calling `SetDB` trample each other; making this safe requires routing DB resolution through a context/goroutine, touching every production call site |
| Every test truncates the whole database | `testfixtures.SetupTestDB` / `ResetTestDB` `TRUNCATE` all `public` tables (600+ call sites) | Even with one DB per worker, in-process parallelism still shares a DB → every test would have to be classified parallel/exclusive |
| Some tests change the process-level cwd | `handlers/migrate_banner_webp_test.go` calls `os.Chdir(t.TempDir())` | In-process parallelism tramples cwd; process isolation does not |
| Ceiling | 2 vCPU; handlers take ~800s | Process sharding and `t.Parallel` share the same theoretical ceiling (≈2x), and sharding avoids in-process GC/global-lock contention |

Conclusion: this model covers the Issue's "one clone database per worker" form; `t.Parallel` needs `database.GetDB()` routed through a context first and belongs to a separate Issue.

### Evidence shape and downstream parsing contract

Shard processes use `-v` **plain text** (**not** `-json`). Each shard still emits its own `ok|FAIL tuneloop-backend/handlers <sec>s` summary line and `--- FAIL:` / `panic:` lines; the gate concatenates shard logs in shard order into `--log` (and to stdout under `--stream`). Therefore:

- the `SLOWEST_PKG` / `BUDGET_OK` budget parsing in `scripts/gate.sh` keeps its semantics;
- the `^FAIL <pkg>` / `^--- FAIL:` / `^panic:` failure and flaky accounting in `scripts/batch-gate.sh` keeps its semantics.

Switching to `-json` would silently break both parsers (that requires changing downstream consumers too and belongs to a separate Issue).

### Failure-set diff criteria (#3340)

The handlers suite has **environment-level permanent failures** on this node (9 tests need a local IAM, tracked as `IAM_GAP_ISSUE: HiJohns/tuneloop#3356`), so "absolutely zero failures" is not an executable criterion; Issue goal 2 is literally "the failure set matches the non-parallel baseline". The implemented criteria are:

- `failset` = the set of top-level `^--- FAIL: <Name>` names in a log (indented subtests never count);
- `handler failset` = `failset ∩ static handlers test names` (non-handler packages such as `middleware` are excluded, so their load-dependent flakes cannot turn this red);
- `SHARDED_FAILDIFF` = `comm -3` line count between the serial and the sharded handler failset of the same commit — both directions must be empty;
- `ROUND2_FAILDIFF` = the same diff between the first and the second sharded round.

Failure sets are persisted under `docs/evidence/3340/raw/` (`serial-fails.txt`, `serial-handlers-fails.txt`, `r2-fails.txt`, `r3-fails.txt`) so a review can recompute the diff. New failures on the serial side are caught independently by pre-ready P5 (HEAD failure set ⊆ `--baseline` failure set); this model introduces **no failure allowlist**. Once the environment self-heals (IAM available) the serial failset shrinks to zero while `SHARDED_FAILDIFF` stays 0, so the plan needs no change.

### Per-worker memory floor derivation (#3340)

The default of `GATE_SHARD_MIN_MEM_MB` is no longer the fixed 1200; it derives from the measured R1 peak:

- measure: warm the build cache first (`go build ./...` plus `go test -run '^$' ./...`), then wrap the serial full gate in `/usr/bin/time -v` and read `Maximum resident set size (kbytes)` → `SERIAL_PEAK_RSS_MB` (largest single process in the tree). The sharded path also builds before running shards, so warming avoids counting the cold-cache linker peak (~1.4GB) as a worker peak;
- derive: `GATE_SHARD_MIN_MEM_MB = max(300, ceil(SERIAL_PEAK_RSS_MB × 1.25 / 50) × 50)`;
- admission: sharded rounds wait for `MemAvailable ≥ N × GATE_SHARD_MIN_MEM_MB` (poll every 15s, cap `GATE_SHARD_MEM_WAIT_SEC`=900s); when still short they run anyway and record `MEM_AVAILABLE_MB` — **never downgrade to a single shard**;
- correctness never depends on this heuristic: memory pressure surfaces as `SQLSTATE 57P01` / `panic` / new failures / clone errors, which are absolute red flags.

### gate-wave per-package budget evaluation (#3340)

The wave-side per-package budget in `scripts/gate-wave.sh` is still a fixed constant (`GATE_WAVE_P4_TIMEOUT`, default 600s) with no coupling to the measured runtime in this repository; this work only evaluates it and files the upstream Issue. The recommendation is that the wave consumes the repository budget source (`GATE_TIMEOUT` in `scripts/gate.sh`). Numbers live in the "Budget/runtime decoupling evaluation (#3340)" section of `docs/ops/gate-wave-budget.md`; upstream tracking: `HiJohns/opencode#455`.

## Troubleshooting

| Symptom | Action |
|---|---|
| `FATAL: ensure template ... build failed: shimmed migrations: up: ...` | Replay failure: add a shim rule for the failing statement (#2342 D5), **never** skip it; then rerun with `FORCE_TEMPLATE_REBUILD=1` |
| `relation "..." does not exist` while `TUNELOOP_TEMPLATE_MIGRATION_SHIM=off` is exported | Expected red in evidence mode (#2341); do not set that variable for normal builds |
| `cents schema drifted` | Some test mutated shared column types (e.g. migration tests); drop the template or rebuild with `FORCE_TEMPLATE_REBUILD=1` |
| Stale template meta (models/seeds/migration files changed) | Automatic rebuild; no manual action |
| Old template reused after a migration edit | Should not happen: `migrations_hash` is computed from the shimmed content and participates in freshness; if in doubt use `FORCE_TEMPLATE_REBUILD=1` |
| Concurrent first build on multiple nodes | Serialized by `pg_advisory_lock(7341001)`; the second node waits and reuses |
| `go: could not import ... no such file` (corrupted GOCACHE under concurrent builds) | `go clean -cache` or use a dedicated `GOCACHE=<repo>/tmp/gocache` |
| Suite is slow | TRUNCATE is slow on local overlayfs; template cloning avoids full rebuilds; for order-of-magnitude gains use the per-worker isolation (#3340) `GATE_HANDLERS_SHARDS` (one clone DB per shard) |

## Related

- #2335: dev PG exposure/passwordless access (tests must **not** TRUNCATE the shared `jobmaster-postgres:5432`).
- #2341: template DB + meta stamp + money-column fail-fast (origin of this document).
- #2342: fresh-install replay of the migration chain (shim design and verification).
- #2344: modernizing 6 existing fixtures under the strict (production-shaped) schema (separate workflow).
