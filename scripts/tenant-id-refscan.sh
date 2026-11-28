#!/usr/bin/env bash
# tenant-id-refscan.sh — read-only, DB-free, deterministic tenant_id reference scanner
#
# Issue: #2642 (P4-S1, plan Rev.5). This tool produces the single decision input
# for the P4 batch (tenant_id column/index removal): per-table reference counts,
# a mechanically derived class bucket, the environment each table lives in, and
# whether the tenant column is still consumed by the automatic tenant scope.
#
# ---------------------------------------------------------------------------
# Inputs (static repository files only; no DB, no network)
#   docs/ops/tenant-id-p4-tables.txt       authoritative live universe (53 rows)
#   docs/ops/tenant-id-backfill-p2.md      cross-check: P2 §3 pre-snapshot tables
#   backend/models/*.go                    struct TenantID / OrgID / TableName()
#   backend/database/migrations/*.up.sql   DDL: org_id, DEFAULT, indexes, CREATE TABLE
#   backend/**/*.go                        literal references (identity/sql/field)
#   frontend-pc/src, frontend-mobile/src   tenant_id occurrences (global token)
#   docs/**                                docs mentioning a table + tenant_id
#   tmp/refscan-fixture/**/*.go            red/green gate fixture (absent normally)
#
# ---------------------------------------------------------------------------
# Attribution rule (D2, plan Rev.5). A line carrying `tenant_id` / `TenantID`
# is attributed to AT MOST ONE table, taking the first rule that matches:
#
#   1 quoted table name   the line, or its statement interval, contains "<table>"
#                         (exact full name)
#   2 Model / Table       the statement interval contains
#                         Model(&models.X{}) / Model(models.X{}) / Table("<table>")
#   3 inline literal      the line contains models.X{
#   4 outer literal       the line sits inside the brace-matched nearest
#                         models.X{ … } container (multi-line struct literals)
#   5 receiver variable   the line uses &v / v. / v[ / Model(&v) and v is
#                         declared or passed as models.X in the SAME function
#                         scope. Tie-break: when a line has both `&v` (argument of
#                         First/Find/Take/Scan/Model) and `v.Field`, `&v` wins and
#                         `v.Field` never competes; among several `&v` the one
#                         closest to the SQL string argument wins.
#   6 unattributed        none of the above -> UNATTRIBUTED_LINES (diagnostic;
#                         neighbouring lines are never used to guess)
#
# Statement interval (rules 1-2 only) is lexical continuation, never a fixed
# window: expand upward while the previous line ends with `.` `,` `(` `&&` `||`
# or an operator, and downward while the next line starts with `.`.
#
# Fixed ±N windows are FORBIDDEN: measured counter-examples are
# backend/handlers/system.go (`clients` missed by the old ±3 window) and
# backend/handlers/orders_by_trade_no_2261_test.go (7 false `payment_sessions`
# hits created by the old ±5 window).
#
# Channels
#   identity_refs        non-test Go: attributed (line, table) pairs, tenant_id
#                        and TenantID channels united; drives `class`
#   test_identity_refs   *_test.go, same rule
#   gate_refs            identity_refs + test_identity_refs; the ONLY input of
#                        --require-zero (test fixtures break the build too)
#   sql_refs / field_refs  same attribution split by channel — diagnostics only,
#                        never a gate, never a class input
#   plumbing_dep         auto-scope (model carries TenantID => addTenantScope
#                        injects `tenant_id = ?`) / none (bak_* only)
#   plumbing_refs        GLOBAL single token (db.go, middleware/*, models/*);
#                        not attributed to any table
#   excluded             backend/models/** (plumbing layer), and
#                        tenant_id_deprecated in every channel (word boundary)
#
# Classification (fixed four buckets; backup first, the rest only look at
# identity_refs)
#   backup            source=backup-only
#   redundant         has_org_id=yes
#   metadata          has_org_id=no and identity_refs == 0
#   anchor-candidate  has_org_id=no and identity_refs > 0
#
# Environment / dual accounting
#   INV_SNAPSHOT        52  P2 pre-snapshot universe (pre + pre-only rows)
#   INV_PRE_ONLY         3  bak_2211_* (absent from prod)
#   POST_SNAPSHOT_TABLES 1  order_payment_allocations (#2360, after the snapshot)
#   INV_LIVE            53  = INV_SNAPSHOT + POST_SNAPSHOT_TABLES - DROPPED_IN_SNAPSHOT
#
# ---------------------------------------------------------------------------
# Known blind spots (registered in docs/ops/tenant-id-p4-inventory.md §8)
#   dynamically built column names (fmt.Sprintf), reflection/LookUpField,
#   JSON tags (json:"tenant_id"), DB-side objects (DEFAULT/trigger/view),
#   other repositories, non-model tenant carriers (testutil.TestActor), and the
#   implicit auto-scope consumer (backend/database/db.go:103/118).
#
# Modes
#   --tsv (default)                 rows + "# KEY=VALUE" token block
#   --json                          same content as JSON
#   --explain <table> [--include-tests]
#                                   per-hit detail: HIT|file:line|channel|table|text
#   --table <T> --require-zero       exit 0 only when gate_refs == 0; else exit 1
#                                   and print the hit lines
#   --assert-no-live-literal        whole-repo `tenant_id` literal gate; allowlist
#                                   is tenant_id_deprecated,
#                                   backend/database/migrations/**, docs/** and
#                                   this tool group. Prints LIVE_LITERAL_BASE
#   --check-doc <path>              inventory document coverage assertions
#
# Exit codes: 0 ok, 1 gate failed, 2 invalid/damaged input (never downgraded to
# a warning).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

MODE="tsv"
TARGET=""
DOC=""
INCLUDE_TESTS=0

while [ $# -gt 0 ]; do
  case "$1" in
    --tsv) MODE="tsv"; shift ;;
    --json) MODE="json"; shift ;;
    --explain) [ $# -ge 2 ] || { echo "ERROR:--explain requires a table" >&2; exit 2; }
               TARGET="$2"; MODE="explain"; shift 2 ;;
    --include-tests) INCLUDE_TESTS=1; shift ;;
    --table) [ $# -ge 2 ] || { echo "ERROR:--table requires a value" >&2; exit 2; }
             TARGET="$2"; [ "$MODE" = "explain" ] || MODE="require-zero"; shift 2 ;;
    --require-zero) [ "$MODE" = "explain" ] || MODE="require-zero"; shift ;;
    --assert-no-live-literal) MODE="live-literal"; shift ;;
    --check-doc) [ $# -ge 2 ] || { echo "ERROR:--check-doc requires a path" >&2; exit 2; }
                 DOC="$2"; MODE="check-doc"; shift 2 ;;
    -h|--help) sed -n '2,88p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "ERROR:unknown argument: $1" >&2; exit 2 ;;
  esac
done

exec python3 - "$ROOT" "$MODE" "$TARGET" "$DOC" "$INCLUDE_TESTS" <<'PYEOF'
import glob
import json
import os
import re
import sys

ROOT, MODE, TARGET, DOC = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
INCLUDE_TESTS = sys.argv[5] == "1"

TABLES_REL = "docs/ops/tenant-id-p4-tables.txt"
P2_REL = "docs/ops/tenant-id-backfill-p2.md"
MODELS_REL = "backend/models"
MIG_REL = "backend/database/migrations"
FIXTURE_REL = "tmp/refscan-fixture"
SELF_REL = "scripts/tenant-id-refscan.sh"
VERIFY_REL = "scripts/verify-2642.sh"
TESTS_REL = "scripts/tests/test_tenant_id_refscan.sh"

SNAPSHOT_EXPECTED = 52
LIVE_EXPECTED = 53
POST_SNAPSHOT_EXPECTED = 1

TENANT_LIT = re.compile(r'(?<![A-Za-z0-9_])tenant_id(?![A-Za-z0-9_])')
TENANT_FIELD = re.compile(r'(?<![A-Za-z0-9_])TenantID(?![A-Za-z0-9_])')


def die(msg):
    sys.stderr.write("ERROR:%s\n" % msg)
    sys.exit(2)


def rel(path):
    return os.path.relpath(path, ROOT)


def read(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()


# ---------------------------------------------------------------------------
# 1. Authoritative table universe + damage checks
# ---------------------------------------------------------------------------
def load_tables():
    path = os.path.join(ROOT, TABLES_REL)
    if not os.path.isfile(path):
        die("table list not found: " + TABLES_REL)
    rows = []
    seen = set()
    bad = []
    with open(path, encoding="utf-8") as fh:
        for n, raw in enumerate(fh, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            parts = [x.strip() for x in line.split("|")]
            if len(parts) != 3:
                bad.append("BADLINE:%d:%s" % (n, line))
                continue
            table, source, env = parts
            if not re.fullmatch(r"[a-z0-9_]+", table):
                bad.append("BADNAME:%d:%s" % (n, table))
                continue
            if source not in ("model", "backup-only"):
                bad.append("BADSOURCE:%d:%s" % (n, source))
                continue
            if env not in ("pre", "pre-only", "post-snapshot"):
                bad.append("BADENV:%d:%s" % (n, env))
                continue
            if table in seen:
                bad.append("DUP:%d:%s" % (n, table))
                continue
            seen.add(table)
            rows.append({"table": table, "source": source, "env": env})
    if bad:
        die("damaged table list: " + " ".join(bad[:3]))

    for row in rows:
        if row["table"].startswith("bak_"):
            if row["source"] != "backup-only" or row["env"] != "pre-only":
                die("backup table %s must be backup-only/pre-only" % row["table"])
        elif row["source"] != "model":
            die("non-backup table %s must have source=model" % row["table"])

    snapshot = [r for r in rows if r["env"] in ("pre", "pre-only")]
    post = [r for r in rows if r["env"] == "post-snapshot"]
    if len(snapshot) != SNAPSHOT_EXPECTED:
        die("snapshot rows must be %d (got %d)" % (SNAPSHOT_EXPECTED, len(snapshot)))
    if len(post) != POST_SNAPSHOT_EXPECTED:
        die("post-snapshot rows must be %d (got %d)" % (POST_SNAPSHOT_EXPECTED, len(post)))
    if len(rows) != LIVE_EXPECTED:
        die("live rows must be %d (got %d)" % (LIVE_EXPECTED, len(rows)))
    return rows


def load_p2_tables():
    path = os.path.join(ROOT, P2_REL)
    if not os.path.isfile(path):
        die("P2 report not found: " + P2_REL)
    tables = []
    insec = False
    for line in read(path).split("\n"):
        if line.startswith("## 3."):
            insec = True
            continue
        if line.startswith("## 4."):
            insec = False
        if not insec:
            continue
        m = re.match(r"^\|\s*`([^`]+)`", line)
        if m:
            tables.append(m.group(1))
    if not tables:
        die("P2 §3 table set could not be parsed")
    return tables


ROWS = load_tables()
P2_TABLES = load_p2_tables()
KNOWN_TABLES = {r["table"] for r in ROWS}
SNAPSHOT_TABLES = {r["table"] for r in ROWS if r["env"] in ("pre", "pre-only")}

if set(P2_TABLES) != SNAPSHOT_TABLES:
    die("snapshot rows != P2 §3 table set; diff: %s"
        % " ".join(sorted((set(P2_TABLES) ^ SNAPSHOT_TABLES))[:6]))

# ---------------------------------------------------------------------------
# 2. Models: structs with TenantID -> table (TableName() override or GORM naming)
# ---------------------------------------------------------------------------
def brace_body(src, open_idx):
    depth = 0
    i = open_idx
    while i < len(src):
        ch = src[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return src[open_idx:i + 1]
        i += 1
    return src[open_idx:]


def parse_models():
    structs = {}
    overrides = {}
    files = sorted(f for f in glob.glob(os.path.join(ROOT, MODELS_REL, "*.go"))
                   if not f.endswith("_test.go"))
    if not files:
        die("no model files under " + MODELS_REL)
    for path in files:
        src = read(path)
        for m in re.finditer(r"^type\s+(\w+)\s+struct\s*\{", src, re.M):
            body = brace_body(src, m.end() - 1)
            if not TENANT_FIELD.search(body):
                continue
            structs[m.group(1)] = {
                "org": bool(re.search(r'(?<![A-Za-z0-9_])OrgID(?![A-Za-z0-9_])', body)),
                "file": rel(path),
            }
        for m in re.finditer(
                r"func\s*\(\s*(?:\w+\s+)?\*?(\w+)\s*\)\s*TableName\(\)\s*string\s*\{", src):
            rest = src[m.end():m.end() + 400]
            mm = re.search(r'"([^"]+)"', rest)
            if mm:
                overrides[m.group(1)] = mm.group(1)
    return structs, overrides


def snake(name):
    out = ""
    prev = ""
    for ch in name:
        if ch.isupper() and (prev.islower() or prev.isdigit()):
            out += "_"
        out += ch.lower()
        prev = ch
    return out


STRUCTS, OVERRIDES = parse_models()

# ---------------------------------------------------------------------------
# 3. Migrations: created tables, org_id, tenant_id default, tenant indexes
# ---------------------------------------------------------------------------
def parse_migrations():
    created, org, defaults, indexes = set(), set(), {}, set()
    files = sorted(glob.glob(os.path.join(ROOT, MIG_REL, "*.up.sql")))
    if not files:
        die("no executable migrations under " + MIG_REL)
    for path in files:
        src = "\n".join(line.split("--")[0] for line in read(path).split("\n"))
        for m in re.finditer(
                r'CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?"?([a-z0-9_]+)"?\s*\((.*?)\)\s*;',
                src, re.I | re.S):
            table, body = m.group(1), m.group(2)
            created.add(table)
            if re.search(r'(?:^|[(,])\s*"?org_id"?\s+', body):
                org.add(table)
            dm = re.search(
                r'"?tenant_id"?[^,)]*DEFAULT\s+(get_default_tenant\(\)|\'[0-9a-fA-F-]{36}\')',
                body)
            if dm:
                defaults[table] = ("get_default_tenant"
                                   if "get_default_tenant" in dm.group(1) else "zero-uuid")
        for m in re.finditer(
                r'ALTER\s+TABLE\s+(?:IF\s+EXISTS\s+)?(?:ONLY\s+)?"?([a-z0-9_]+)"?([^;]*);',
                src, re.I | re.S):
            table, body = m.group(1), m.group(2)
            if re.search(r'ADD\s+(?:COLUMN\s+)?(?:IF\s+NOT\s+EXISTS\s+)?"?org_id"?\s+',
                         body, re.I):
                org.add(table)
            if re.search(r'"?tenant_id"?\s+(?:SET\s+)?DROP\s+DEFAULT', body, re.I):
                defaults[table] = "none"
            else:
                dm = re.search(
                    r'"?tenant_id"?[^,;]*DEFAULT\s+(get_default_tenant\(\)|\'[0-9a-fA-F-]{36}\')',
                    body, re.I)
                if dm:
                    defaults[table] = ("get_default_tenant"
                                       if "get_default_tenant" in dm.group(1) else "zero-uuid")
        for m in re.finditer(
                r'CREATE\s+(?:UNIQUE\s+)?INDEX\s+(?:CONCURRENTLY\s+)?(?:IF\s+NOT\s+EXISTS\s+)?'
                r'"?([a-z0-9_]+)"?\s+ON\s+"?([a-z0-9_]+)"?\s*\(([^)]*)\)', src, re.I):
            if TENANT_LIT.search(m.group(3)):
                indexes.add((m.group(2), m.group(1)))
    return created, org, defaults, indexes


CREATED_TABLES, MIG_ORG, MIG_DEFAULT, MIG_INDEX = parse_migrations()

# GORM index tags on the TenantID field of a model struct.
def gorm_tenant_indexes():
    out = set()
    files = sorted(f for f in glob.glob(os.path.join(ROOT, MODELS_REL, "*.go"))
                   if not f.endswith("_test.go"))
    for path in files:
        src = read(path)
        for m in re.finditer(r"^type\s+(\w+)\s+struct\s*\{", src, re.M):
            model = m.group(1)
            body = brace_body(src, m.end() - 1)
            field = re.search(r"TenantID[^\n]*", body)
            if not field:
                continue
            for tag in re.finditer(r"index:([A-Za-z0-9_,]+)", field.group(0)):
                for name in tag.group(1).split(","):
                    if name:
                        out.add((model, name))
    return out


GORM_INDEX = gorm_tenant_indexes()

# ---------------------------------------------------------------------------
# 4. Model -> table resolution (must be unambiguous, else exit 2)
# ---------------------------------------------------------------------------
UNIVERSE = set(P2_TABLES) | CREATED_TABLES
MODEL_TO_TABLE = {}
NO_TABLE = []
RESOLVE_BAD = []

for model in sorted(STRUCTS):
    if model in OVERRIDES:
        table = OVERRIDES[model]
        if table not in UNIVERSE:
            RESOLVE_BAD.append("BADOVERRIDE|%s|%s" % (model, table))
            continue
        MODEL_TO_TABLE[model] = table
        continue
    base = snake(model)
    cands = [base, base + "s", base + "es"]
    if base.endswith("y") and not re.search(r"[aeiou]y$", base):
        cands.append(base[:-1] + "ies")
    hits = [c for c in dict.fromkeys(cands) if c in UNIVERSE]
    if len(hits) == 1:
        MODEL_TO_TABLE[model] = hits[0]
    elif not hits:
        NO_TABLE.append(model)
    else:
        RESOLVE_BAD.append("AMBIGUOUS|%s|%s" % (model, ",".join(hits)))

if RESOLVE_BAD:
    die("model->table resolution failed: " + " ".join(RESOLVE_BAD[:3]))

MODEL_STRUCTS = len(STRUCTS)
MODEL_NO_TABLE = len(NO_TABLE)
MODEL_TABLE_ROWS = sum(1 for t in MODEL_TO_TABLE.values() if t in SNAPSHOT_TABLES)
MODEL_POST_SNAPSHOT = sum(1 for t in MODEL_TO_TABLE.values() if t not in SNAPSHOT_TABLES)
POST_SNAPSHOT_TABLES = MODEL_POST_SNAPSHOT
DROPPED_IN_SNAPSHOT = 0
INV_LIVE = len(ROWS)
INV_PRE_ONLY = sum(1 for r in ROWS if r["env"] == "pre-only")

if MODEL_STRUCTS != SNAPSHOT_EXPECTED:
    die("model structs with TenantID must be %d (got %d)" % (SNAPSHOT_EXPECTED, MODEL_STRUCTS))
if MODEL_STRUCTS != MODEL_TABLE_ROWS + MODEL_NO_TABLE + MODEL_POST_SNAPSHOT:
    die("model decomposition mismatch: %d + %d + %d != %d"
        % (MODEL_TABLE_ROWS, MODEL_NO_TABLE, MODEL_POST_SNAPSHOT, MODEL_STRUCTS))

TABLE_MAP_MISMATCH = 0
for model, table in sorted(MODEL_TO_TABLE.items()):
    if table not in KNOWN_TABLES:
        TABLE_MAP_MISMATCH += 1
    if table not in CREATED_TABLES:
        TABLE_MAP_MISMATCH += 1
for row in ROWS:
    if row["source"] != "model":
        continue
    if row["table"] not in set(MODEL_TO_TABLE.values()):
        die("table %s is source=model but no TenantID model resolves to it" % row["table"])
if TABLE_MAP_MISMATCH:
    die("TABLE_MAP_MISMATCH>0: model table name disagrees with migrations/CREATE TABLE")

ORGID_MODEL_ROWS = sum(1 for m, t in MODEL_TO_TABLE.items()
                       if STRUCTS[m]["org"] and t in SNAPSHOT_TABLES)

# ---------------------------------------------------------------------------
# 5. Attribution engine
# ---------------------------------------------------------------------------
CONT_END_CHARS = ".,(+*/=&|?:<>-"


def ends_continuation(line):
    s = line.rstrip()
    if not s:
        return False
    if s.endswith("&&") or s.endswith("||"):
        return True
    return s[-1] in CONT_END_CHARS


def statement_interval(lines, idx):
    top = bot = idx
    while top > 0 and ends_continuation(lines[top - 1]):
        top -= 1
    while bot < len(lines) - 1 and lines[bot + 1].lstrip().startswith("."):
        bot += 1
    return lines[top:bot + 1]


def enclosing_literals(lines):
    out = [None] * len(lines)
    stack = []
    for i, line in enumerate(lines):
        model = None
        for entry in reversed(stack):
            if entry is not None:
                model = entry
                break
        out[i] = model
        j = 0
        while j < len(line):
            m = re.match(r"models\.(\w+)\s*\{", line[j:])
            if m:
                stack.append(m.group(1))
                j += m.end()
                continue
            c = line[j]
            if c == "{":
                stack.append(None)
            elif c == "}":
                if stack:
                    stack.pop()
            j += 1
    return out


def function_scopes(lines):
    scopes = []
    i, n = 0, len(lines)
    while i < n:
        if not re.match(r"^func\b", lines[i]):
            i += 1
            continue
        depth = 0
        started = False
        j = i
        while j < n:
            for ch in lines[j]:
                if ch == "{":
                    depth += 1
                    started = True
                elif ch == "}":
                    depth -= 1
            if started and depth <= 0:
                break
            j += 1
        body = "\n".join(lines[i:j + 1])
        scalars = {}
        for m in re.finditer(r"(\w+)\s+\*?models\.(\w+)", "\n".join(lines[i:j + 1])):
            scalars[m.group(1)] = m.group(2)
        for m in re.finditer(r"var\s+(\w+)\s+\*?models\.(\w+)", body):
            scalars[m.group(1)] = m.group(2)
        for m in re.finditer(r"(\w+)\s*:=\s*&?models\.(\w+)\s*\{", body):
            scalars[m.group(1)] = m.group(2)
        scopes.append((i, j, scalars))
        i = j + 1
    return scopes


def scope_vars(scopes, line_idx):
    best = None
    for start, end, scalars in scopes:
        if start <= line_idx <= end:
            if best is None or start >= best[0]:
                best = (start, scalars)
    return best[1] if best else {}


def attribute(lines, idx, scopes, enclosure):
    line = lines[idx]
    interval = statement_interval(lines, idx)

    # 1. quoted exact table name
    for chunk in interval:
        for m in re.finditer(r'"([A-Za-z0-9_]+)"', chunk):
            if m.group(1) in KNOWN_TABLES:
                return m.group(1), "order1"

    # 2. Model(&models.X{}) / Model(models.X{}) / Table("<table>")
    for chunk in interval:
        m = re.search(r"Model\s*\(\s*&?\s*models\.(\w+)", chunk)
        if m and m.group(1) in MODEL_TO_TABLE:
            return MODEL_TO_TABLE[m.group(1)], "order2"
        m = re.search(r"Table\s*\(\s*\"([A-Za-z0-9_]+)\"\s*\)", chunk)
        if m and m.group(1) in KNOWN_TABLES:
            return m.group(1), "order2"

    # 3. inline struct literal
    m = re.search(r"models\.(\w+)\s*\{", line)
    if m and m.group(1) in MODEL_TO_TABLE:
        return MODEL_TO_TABLE[m.group(1)], "order3"

    # 4. enclosing (multi-line) struct literal
    outer = enclosure[idx]
    if outer and outer in MODEL_TO_TABLE:
        return MODEL_TO_TABLE[outer], "order4"

    # 5. receiver variable type inside the same function scope
    scalars = scope_vars(scopes, idx)
    if scalars:
        amp = []
        for m in re.finditer(r"\b(?:First|Find|Take|Scan|Model)\s*\(\s*&(\w+)", line):
            if m.group(1) in scalars:
                amp.append((m.start(), m.group(1)))
        if amp:
            sql_pos = line.find('"')
            if sql_pos < 0:
                sql_pos = 0
            amp.sort(key=lambda c: (abs(c[0] - sql_pos), c[0]))
            return MODEL_TO_TABLE.get(scalars[amp[0][1]]), "order5amp"
        for m in re.finditer(r"\b(\w+)\s*[.\[]", line):
            var = m.group(1)
            if var in scalars:
                return MODEL_TO_TABLE.get(scalars[var]), "order5field"

    return None, None


def go_files():
    tests, norm = [], []
    for path in sorted(glob.glob(os.path.join(ROOT, "backend", "**", "*.go"), recursive=True)):
        if os.sep + "models" + os.sep in path:
            continue
        if path.endswith("_test.go"):
            tests.append(path)
        else:
            norm.append(path)
    fixture = []
    if os.path.isdir(os.path.join(ROOT, FIXTURE_REL)):
        fixture = sorted(glob.glob(os.path.join(ROOT, FIXTURE_REL, "**", "*.go"), recursive=True))
    return norm, tests, fixture


def scan(paths, hits, unattributed):
    for path in paths:
        text = read(path)
        lines = text.split("\n")
        scopes = function_scopes(lines)
        enclosure = enclosing_literals(lines)
        relpath = rel(path)
        for idx, line in enumerate(lines):
            lit = bool(TENANT_LIT.search(line))
            fld = bool(TENANT_FIELD.search(line))
            if not lit and not fld:
                continue
            table, rule = attribute(lines, idx, scopes, enclosure)
            if not table:
                unattributed[0] += 1
                continue
            channels = []
            if lit:
                channels.append("sql_refs")
            if fld:
                channels.append("field_refs")
            for channel in channels:
                hits.setdefault(table, []).append(
                    {"file": relpath, "line": idx + 1, "channel": channel,
                     "rule": rule, "text": line.strip()})


NORM_FILES, TEST_FILES, FIXTURE_FILES = go_files()
NON_TEST_HITS = {}
TEST_HITS = {}
UNATTRIBUTED = [0]
scan(NORM_FILES + FIXTURE_FILES, NON_TEST_HITS, UNATTRIBUTED)
scan(TEST_FILES, TEST_HITS, [0])

# ---------------------------------------------------------------------------
# 6. Global (non-attributed) counters
# ---------------------------------------------------------------------------
FRONTEND_REFS_GLOBAL = 0
for sub in ("frontend-pc/src", "frontend-mobile/src"):
    for path in sorted(glob.glob(os.path.join(ROOT, sub, "**", "*"), recursive=True)):
        if not os.path.isfile(path) or os.path.getsize(path) > 4_000_000:
            continue
        try:
            FRONTEND_REFS_GLOBAL += len(TENANT_LIT.findall(read(path)))
        except OSError:
            continue

PLUMBING_REFS = 0
plumbing_paths = [os.path.join(ROOT, "backend/database/db.go")]
for sub in ("backend/middleware", "backend/models"):
    plumbing_paths.extend(sorted(glob.glob(os.path.join(ROOT, sub, "**", "*.go"), recursive=True)))
for path in plumbing_paths:
    if not os.path.isfile(path):
        continue
    src = read(path)
    PLUMBING_REFS += len(TENANT_LIT.findall(src)) + len(TENANT_FIELD.findall(src))

# per-table doc_refs: docs/** files mentioning the table AND tenant_id
DOC_REFS = {t: 0 for t in KNOWN_TABLES}
for path in sorted(glob.glob(os.path.join(ROOT, "docs", "**", "*.md"), recursive=True)):
    if not os.path.isfile(path):
        continue
    src = read(path)
    if not TENANT_LIT.search(src):
        continue
    for table in KNOWN_TABLES:
        if table in src:
            DOC_REFS[table] += 1

# ---------------------------------------------------------------------------
# 7. Rows
# ---------------------------------------------------------------------------
def table_facts(table):
    model = next((m for m, t in sorted(MODEL_TO_TABLE.items()) if t == table), "-")
    has_org = "no"
    if model != "-" and STRUCTS[model]["org"]:
        has_org = "yes"
    if has_org == "no" and table in MIG_ORG:
        has_org = "yes"
    return model, has_org


def tenant_default(table, model):
    if table in MIG_DEFAULT:
        return MIG_DEFAULT[table]
    return "none"


def tenant_indexes(table, model):
    names = set(n for (t, n) in MIG_INDEX if t == table)
    if model != "-":
        names |= {n for (m, n) in GORM_INDEX if m == model}
    return ",".join(sorted(names)) if names else "-"


OUT_ROWS = []
for row in ROWS:
    table = row["table"]
    model, has_org = table_facts(table)
    if row["source"] == "backup-only":
        # No model struct exists for bak_* tables: org_id was never inspected.
        has_org = "unknown"
    non_test = NON_TEST_HITS.get(table, [])
    test = TEST_HITS.get(table, [])
    identity_lines = {(h["file"], h["line"]) for h in non_test}
    test_identity_lines = {(h["file"], h["line"]) for h in test}
    identity_refs = len(identity_lines)
    test_identity_refs = len(test_identity_lines)
    sql_refs = len({(h["file"], h["line"]) for h in non_test if h["channel"] == "sql_refs"})
    field_refs = len({(h["file"], h["line"]) for h in non_test if h["channel"] == "field_refs"})
    plumbing_dep = "auto-scope" if model != "-" else "none"

    if row["source"] == "backup-only":
        cls = "backup"
    elif has_org == "yes":
        cls = "redundant"
    elif identity_refs == 0:
        cls = "metadata"
    else:
        cls = "anchor-candidate"

    OUT_ROWS.append({
        "table": table,
        "source": row["source"],
        "model": model,
        "has_org_id": has_org,
        "identity_refs": identity_refs,
        "gate_refs": identity_refs + test_identity_refs,
        "test_identity_refs": test_identity_refs,
        "sql_refs": sql_refs,
        "field_refs": field_refs,
        "plumbing_dep": plumbing_dep,
        "frontend_refs": FRONTEND_REFS_GLOBAL,
        "doc_refs": DOC_REFS.get(table, 0),
        "db_default": tenant_default(table, model),
        "index_names": tenant_indexes(table, model),
        "class": cls,
        "env": row["env"],
    })

CLASS_BACKUP = sum(1 for r in OUT_ROWS if r["class"] == "backup")
CLASS_REDUNDANT = sum(1 for r in OUT_ROWS if r["class"] == "redundant")
CLASS_METADATA = sum(1 for r in OUT_ROWS if r["class"] == "metadata")
CLASS_ANCHOR = sum(1 for r in OUT_ROWS if r["class"] == "anchor-candidate")
CLASS_SUM = CLASS_BACKUP + CLASS_REDUNDANT + CLASS_METADATA + CLASS_ANCHOR
if CLASS_SUM != INV_LIVE:
    die("CLASS_SUM_CHECK mismatch: %d != %d" % (CLASS_SUM, INV_LIVE))
if INV_LIVE != SNAPSHOT_EXPECTED + POST_SNAPSHOT_TABLES - DROPPED_IN_SNAPSHOT:
    die("INV_LIVE formula violated")

AUTOSCOPE_TABLES = sum(1 for r in OUT_ROWS if r["plumbing_dep"] == "auto-scope")
AUTOSCOPE_ONLY_TABLES = sum(1 for r in OUT_ROWS
                            if r["plumbing_dep"] == "auto-scope" and r["gate_refs"] == 0)

TSV_COLUMNS = [
    "table", "source", "model", "has_org_id", "identity_refs", "gate_refs",
    "test_identity_refs", "sql_refs", "field_refs", "plumbing_dep",
    "frontend_refs", "doc_refs", "db_default", "index_names", "class", "env",
]

# ---------------------------------------------------------------------------
# 8. Whole-repo literal gate
# ---------------------------------------------------------------------------
def live_literal_scan():
    excludes = [
        ":(exclude)backend/database/migrations/**",
        ":(exclude)docs/**",
        ":(exclude)" + SELF_REL,
        ":(exclude)" + VERIFY_REL,
        ":(exclude)" + TESTS_REL,
    ]

    def grep(pattern):
        import subprocess
        cmd = ["git", "-C", ROOT, "grep", "-I", "-o", "--full-name", pattern, "--"] + excludes
        proc = subprocess.run(cmd, capture_output=True, text=True)
        if proc.returncode not in (0, 1):
            die("git grep failed: " + proc.stderr.strip())
        counts = {}
        for line in proc.stdout.split("\n"):
            if not line:
                continue
            path = line.rsplit(":", 1)[0]
            counts[path] = counts.get(path, 0) + 1
        return counts

    raw = grep("tenant_id")
    deprecated = grep("tenant_id_deprecated")
    hits = {}
    for path, count in raw.items():
        left = count - deprecated.get(path, 0)
        if left > 0:
            hits[path] = left
    return hits


def tokens():
    return [
        ("INV_SNAPSHOT", SNAPSHOT_EXPECTED),
        ("INV_PRE_ONLY", INV_PRE_ONLY),
        ("INV_LIVE", INV_LIVE),
        ("POST_SNAPSHOT_TABLES", POST_SNAPSHOT_TABLES),
        ("DROPPED_IN_SNAPSHOT", DROPPED_IN_SNAPSHOT),
        ("MODEL_STRUCTS", MODEL_STRUCTS),
        ("MODEL_TABLE_ROWS", MODEL_TABLE_ROWS),
        ("MODEL_NO_TABLE", MODEL_NO_TABLE),
        ("MODEL_POST_SNAPSHOT", MODEL_POST_SNAPSHOT),
        ("ORGID_MODEL_ROWS", ORGID_MODEL_ROWS),
        ("CLASS_BACKUP", CLASS_BACKUP),
        ("CLASS_REDUNDANT", CLASS_REDUNDANT),
        ("CLASS_METADATA", CLASS_METADATA),
        ("CLASS_ANCHOR", CLASS_ANCHOR),
        ("CLASS_SUM_CHECK", CLASS_SUM),
        ("AUTOSCOPE_TABLES", AUTOSCOPE_TABLES),
        ("AUTOSCOPE_ONLY_TABLES", AUTOSCOPE_ONLY_TABLES),
        ("TABLE_MAP_MISMATCH", TABLE_MAP_MISMATCH),
        ("PLUMBING_REFS", PLUMBING_REFS),
        ("UNATTRIBUTED_LINES", UNATTRIBUTED[0]),
        ("FRONTEND_REFS_GLOBAL", FRONTEND_REFS_GLOBAL),
        ("LIVE_LITERAL_BASE", LIVE_LITERAL_BASE),
    ]


def print_hit(h):
    print("HIT|%s:%d|%s|%s|%s|%s"
          % (h["file"], h["line"], h["channel"], h["table_owner"], h["rule"], h["text"]))


LIVE_LITERAL_BASE = 0
if MODE in ("tsv", "json", "live-literal"):
    LIVE_HITS = live_literal_scan()
    LIVE_LITERAL_BASE = sum(LIVE_HITS.values())

# ---------------------------------------------------------------------------
# 9. Modes
# ---------------------------------------------------------------------------
def hits_for(table, include_tests):
    out = []
    for h in NON_TEST_HITS.get(table, []):
        item = dict(h)
        item["table_owner"] = table
        out.append(item)
    if include_tests:
        for h in TEST_HITS.get(table, []):
            item = dict(h)
            item["table_owner"] = table
            out.append(item)
    return sorted(out, key=lambda h: (h["file"], h["line"], h["channel"]))


def require_zero(table):
    row = next((r for r in OUT_ROWS if r["table"] == table), None)
    if row is None:
        die("unknown table: %s (not in live universe)" % table)
    print("REQUIRE_ZERO_TABLE=" + table)
    print("REQUIRE_ZERO_IDENTITY_REFS=%d" % row["identity_refs"])
    print("REQUIRE_ZERO_TEST_IDENTITY_REFS=%d" % row["test_identity_refs"])
    print("REQUIRE_ZERO_GATE_REFS=%d" % row["gate_refs"])
    print("REQUIRE_ZERO_REFS=%d" % row["gate_refs"])
    print("REQUIRE_ZERO_EXIT=%d" % (0 if row["gate_refs"] == 0 else 1))
    if row["gate_refs"] == 0:
        return 0
    for hit in hits_for(table, True):
        print_hit(hit)
    return 1


def live_literal_mode():
    print("LIVE_LITERAL_BASE=%d" % LIVE_LITERAL_BASE)
    print("LIVE_LITERAL_ALLOWLIST=tenant_id_deprecated,backend/database/migrations/**,"
          "docs/**,%s,%s,%s" % (SELF_REL, VERIFY_REL, TESTS_REL))
    print("LIVE_LITERAL_FILES=%d" % len(LIVE_HITS))
    for path in sorted(LIVE_HITS, key=lambda p: (-LIVE_HITS[p], p)):
        print("LIVE_LITERAL_FILE=%d|%s" % (LIVE_HITS[path], path))
    if LIVE_LITERAL_BASE > 0:
        print("LIVE_LITERAL_EXIT=1")
        return 1
    print("LIVE_LITERAL_EXIT=0")
    return 0


def doc_section(lines, number):
    """Return the body lines of the `## <number>.` markdown section."""
    start = None
    out = []
    for line in lines:
        if start is None:
            if re.match(r"^##\s+%s\." % re.escape(number), line):
                start = True
            continue
        if re.match(r"^##\s+\d", line):
            break
        out.append(line)
    return out


def matrix_rows(section_lines):
    """(table, cells) for markdown table rows starting with a `table` cell."""
    rows = []
    for line in section_lines:
        if not line.startswith("|"):
            continue
        if re.match(r"^\|[-: ]+\|", line):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        name = cells[0].replace("`", "").strip()
        if name == "table":  # header row
            continue
        if re.fullmatch(r"[a-z0-9_]+", name):
            rows.append((name, cells))
    return rows


def check_doc(path):
    doc_path = path if os.path.isabs(path) else os.path.join(ROOT, path)
    if not os.path.isfile(doc_path):
        die("document not found: " + path)
    lines = read(doc_path).split("\n")

    sec2 = doc_section(lines, "2")
    sec3 = doc_section(lines, "3")
    sec4 = doc_section(lines, "4")
    sec5 = doc_section(lines, "5")
    sec8 = doc_section(lines, "8")
    full = "\n".join(lines)

    snap_rows = matrix_rows(sec2)
    post_rows = matrix_rows(sec3)
    DOC_TABLES = sum(1 for t, _ in snap_rows if t in SNAPSHOT_TABLES)
    DOC_POST_SNAPSHOT = sum(1 for t, _ in post_rows if t not in SNAPSHOT_TABLES)
    DOC_LIVE_TOTAL = DOC_TABLES + DOC_POST_SNAPSHOT

    documented = {t for t, _ in snap_rows} | {t for t, _ in post_rows}
    missing = sorted(t for t in KNOWN_TABLES if t not in documented)
    DOC_MISSING = len(missing)

    header = next((line for line in sec2 if line.startswith("|")), "")
    cols = [c.strip().replace("`", "") for c in header.strip().strip("|").split("|")]
    DOC_CLASS_COVERED = 0
    DOC_PLUMBING_DEP_COVERED = 0
    if "class" in cols and "plumbing_dep" in cols:
        ci, pi = cols.index("class"), cols.index("plumbing_dep")
        ok_class = ok_dep = 0
        for _, cells in snap_rows:
            if len(cells) > max(ci, pi):
                if cells[ci] in ("backup", "redundant", "metadata", "anchor-candidate"):
                    ok_class += 1
                if cells[pi] in ("auto-scope", "none"):
                    ok_dep += 1
        DOC_CLASS_COVERED = 1 if snap_rows and ok_class == len(snap_rows) else 0
        DOC_PLUMBING_DEP_COVERED = 1 if snap_rows and ok_dep == len(snap_rows) else 0

    DOC_LISTS = sum(1 for marker in ("可立即处置", "需语义裁定") if marker in full)
    DOC_DB_BACKLOG = 1 if ("information_schema.columns" in full
                           and "pg_indexes" in full
                           and "pg_constraint" in full) else 0
    DOC_AUTOSCOPE_SECTION = 1 if re.search(r"^###\s*4\.1", full, re.M) else 0

    sec4_tables = {t for t, _ in matrix_rows(sec4)}
    raw_sql_tables = {"clients", "payment_sessions", "system_settings"}
    DOC_ACTIONABLE_RAW_SQL_TABLES = len(sec4_tables & raw_sql_tables)

    sec5_tables = {t for t, _ in matrix_rows(sec5)}
    DOC_ANCHOR_RAW_SQL_TABLES = len(sec5_tables & raw_sql_tables)

    DOC_BLINDSPOT_RAW_SQL = 1 if re.search(r'Where\("tenant_id', "\n".join(sec8)) else 0

    print("DOC_TABLES=%d" % DOC_TABLES)
    print("DOC_POST_SNAPSHOT=%d" % DOC_POST_SNAPSHOT)
    print("DOC_LIVE_TOTAL=%d" % DOC_LIVE_TOTAL)
    print("DOC_MISSING=%d" % DOC_MISSING)
    print("DOC_LISTS=%d" % DOC_LISTS)
    print("DOC_CLASS_COVERED=%d" % DOC_CLASS_COVERED)
    print("DOC_DB_BACKLOG=%d" % DOC_DB_BACKLOG)
    print("DOC_AUTOSCOPE_SECTION=%d" % DOC_AUTOSCOPE_SECTION)
    print("DOC_PLUMBING_DEP_COVERED=%d" % DOC_PLUMBING_DEP_COVERED)
    print("DOC_ACTIONABLE_RAW_SQL_TABLES=%d" % DOC_ACTIONABLE_RAW_SQL_TABLES)
    print("DOC_ANCHOR_RAW_SQL_TABLES=%d" % DOC_ANCHOR_RAW_SQL_TABLES)
    print("DOC_BLINDSPOT_RAW_SQL=%d" % DOC_BLINDSPOT_RAW_SQL)
    if missing:
        print("DOC_MISSING_TABLES=" + " ".join(missing))

    ok = (DOC_TABLES == SNAPSHOT_EXPECTED
          and DOC_POST_SNAPSHOT == POST_SNAPSHOT_TABLES
          and DOC_LIVE_TOTAL == INV_LIVE
          and DOC_MISSING == 0
          and DOC_LISTS == 2
          and DOC_CLASS_COVERED == 1
          and DOC_DB_BACKLOG == 1
          and DOC_AUTOSCOPE_SECTION == 1
          and DOC_PLUMBING_DEP_COVERED == 1
          and DOC_ACTIONABLE_RAW_SQL_TABLES == 0
          and DOC_ANCHOR_RAW_SQL_TABLES == 3
          and DOC_BLINDSPOT_RAW_SQL == 1)
    return 0 if ok else 1


def emit_tsv():
    print("\t".join(TSV_COLUMNS))
    for row in OUT_ROWS:
        print("\t".join(str(row[col]) for col in TSV_COLUMNS))
    for key, value in tokens():
        print("# %s=%s" % (key, value))


def emit_json():
    payload = {
        "inventory": {
            "snapshot": SNAPSHOT_EXPECTED,
            "pre_only": INV_PRE_ONLY,
            "live": INV_LIVE,
            "post_snapshot_tables": POST_SNAPSHOT_TABLES,
            "dropped_in_snapshot": DROPPED_IN_SNAPSHOT,
            "model_structs": MODEL_STRUCTS,
            "model_table_rows": MODEL_TABLE_ROWS,
            "model_no_table": MODEL_NO_TABLE,
            "model_post_snapshot": MODEL_POST_SNAPSHOT,
            "orgid_model_rows": ORGID_MODEL_ROWS,
            "classes": {"backup": CLASS_BACKUP, "redundant": CLASS_REDUNDANT,
                        "metadata": CLASS_METADATA, "anchor-candidate": CLASS_ANCHOR},
            "autoscope_tables": AUTOSCOPE_TABLES,
            "autoscope_only_tables": AUTOSCOPE_ONLY_TABLES,
            "table_map_mismatch": TABLE_MAP_MISMATCH,
            "plumbing_refs": PLUMBING_REFS,
            "unattributed_lines": UNATTRIBUTED[0],
            "frontend_refs_global": FRONTEND_REFS_GLOBAL,
            "live_literal_base": LIVE_LITERAL_BASE,
        },
        "tables": OUT_ROWS,
    }
    print(json.dumps(payload, indent=2, sort_keys=True))


if MODE == "require-zero":
    if not TARGET:
        die("--table <T> is required with --require-zero")
    sys.exit(require_zero(TARGET))
if MODE == "explain":
    if not TARGET:
        die("--explain requires a table")
    if TARGET not in KNOWN_TABLES:
        die("unknown table: " + TARGET)
    hits = hits_for(TARGET, INCLUDE_TESTS)
    print("EXPLAIN_TABLE=" + TARGET)
    print("EXPLAIN_HITS=%d" % len(hits))
    for hit in hits:
        print_hit(hit)
    sys.exit(0)
if MODE == "live-literal":
    sys.exit(live_literal_mode())
if MODE == "check-doc":
    if not DOC:
        die("--check-doc requires a path")
    sys.exit(check_doc(DOC))
if MODE == "json":
    emit_json()
    sys.exit(0)

emit_tsv()
sys.exit(0)
PYEOF
