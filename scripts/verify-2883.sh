#!/usr/bin/env bash
# #2918: 零用例守卫 —— go test 选择器零匹配 / 全 skip / 无 test 文件时显式判红。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2883.sh — 证据生成器（#2883 bindmsg 称呼缺口收口）
#
# 口径（Accepted Plan Rev 2）：
#   - 称呼的唯一 owner 是 backend/bindmsg（bindFieldLabels / bindFieldLabelsScoped）
#   - 同名异义字段只走端点作用域覆盖，全局表保持中性（D1/D2/D3）
#   - 作用域只在调用方显式传入时生效 → B3–B6 的 8 个站点必须改（D4/D5）
#
# 用法：bash scripts/verify-2883.sh <r1..r5>
#   r1 docs/evidence/2883/R1-label-table.txt      28 行称呼表 + 作用域优先 + 全局不漂移
#   r2 docs/evidence/2883/R2-scoped-callsites.txt 8 个调用方站点走 MessageScoped（handler 直调）
#   r3 docs/evidence/2883/R3-downstream.txt       下游 #2879 契约套件复跑 + 2 处期望翻转
#   r4 docs/evidence/2883/R4-gates.txt            ASCII 文案闸 + 绑定出口闸不回归
#   r5 docs/evidence/2883/R5-build-audit.txt      编译冒烟 + 全族称呼盘点（label-audit.txt）
#
# 每个 artifact 首行 provenance（P14）：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，
# 其后 `GENERATED_AT_HEAD=<sha>`。锚点 = 本 Issue 的 fix commit（FIX_REF 可覆盖）。
# 重命令一律经 heavy-run.sh 取锁（D10）。handler 测试用一次性 PG（127.0.0.1:15433，
# 库名由 TUNELOOP_TEST_DB 决定），不碰 dev 库。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="2f0aa72f8024a873bc3f795ed48df973835547aa"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    echo "usage: $0 <r1..r5>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2883
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
DOWNSTREAM_TEST="backend/handlers/bind_migration_2879_test.go"
LABEL_AUDIT="$EVIDENCE_DIR/label-audit.txt"

# One-time PostgreSQL (#2341 口径): never jobmaster-postgres.
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
export TMPDIR GOCACHE

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

require_tokens() { # log tokens...
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
}

RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-label-table.txt"
    ( cd "$REPO/backend" && heavy go test ./bindmsg \
        -run '^TestFieldLabelCoverageForMigrationFamily$|^TestScopedOverridesWin$|^TestUnknownFieldStillFallsBack$' \
        -count=1 -v -timeout 10m ) > "$WORK/r1.test.log" 2>&1
    TEST_RC=$?
    gtg_verify_log "$WORK/r1.test.log" "r1" > "$WORK/r1.guard.log" 2>&1 || TEST_RC=1
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 28 行称呼表（23 全局 + 5 作用域）：无 ASCII 称呼、作用域优先、全局不漂移、未登记字段仍兜底"
      grep -E 'R1_ROW\||LABELS_[A-Z]+=|SCOPED_WINS=|GLOBAL_UNCHANGED=|UNKNOWN_SCOPE_FALLBACK=|UNRESOLVED=|UNKNOWN_FALLBACK=' \
        "$WORK/r1.test.log" | sed 's/^[[:space:]]*//'
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/r1.guard.log" | sed 's/^/# /'
      printf 'BINDMSG_UNIT_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output ---"
        tail -40 "$WORK/r1.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'BINDMSG_UNIT_EXIT=0' \
      'LABELS_CHECKED=28' 'LABELS_ASCII=0' 'SCOPED_WINS=5' 'GLOBAL_UNCHANGED=4' 'UNRESOLVED=0' \
      'UNKNOWN_FALLBACK=1' 'R1_ROW|level_id|instrument|乐器级别' 'R1_ROW|ids|user_batch|用户列表' \
      'R1_ROW|code|staff_invite|邀请码' 'R1_ROW|identifier|member_invite|手机号或邮箱' || RC=1
    ;;

  r2)
    NAME="R2-scoped-callsites.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestBindScoped2883Callsites$' \
        -count=1 -v -timeout 20m ) > "$WORK/r2.test.log" 2>&1
    TEST_RC=$?
    gtg_verify_log "$WORK/r2.test.log" "r2" > "$WORK/r2.guard.log" 2>&1 || TEST_RC=1
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 8 个调用方站点（B3–B6）走 MessageScoped：作用域称呼命中、业务码 40002 不变、与全局文案不同"
      grep -E '(^|[[:space:]])(--- (PASS|FAIL): )|SCOPED_CALLSITES=|CASE_[A-Z_]+=' "$WORK/r2.test.log" \
        | sed 's/^[[:space:]]*//'
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/r2.guard.log" | sed 's/^/# /'
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output ---"
        tail -60 "$WORK/r2.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' \
      'SCOPED_CALLSITES=8' 'CASE_SCOPE_WORD_OK=8' 'CASE_CODE_UNCHANGED=8' 'CASE_SCOPE_WINS=8' \
      'CASE_SUBTESTS_FAIL=0' || RC=1
    ;;

  r3)
    NAME="R3-downstream.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestBindMigration2879' \
        -count=1 -v -timeout 20m ) > "$WORK/r3.test.log" 2>&1
    TEST_RC=$?
    gtg_verify_log "$WORK/r3.test.log" "r3" > "$WORK/r3.guard.log" 2>&1 || TEST_RC=1
    # 本单只翻转 2 处期望构造（F1 staff_invite.code / F2 user_batch.ids）：
    # 计的是 bind2879BindCases 里带 scope 的用例行，不是日志文本。
    FLIPPED_CASES="$(grep -cE 'key: "(ACCEPT_INVITE|BATCH_DELETE)".*scope: ' "$DOWNSTREAM_TEST" 2>/dev/null || true)"
    FLIPPED_CASES="${FLIPPED_CASES:-0}"
    DOWNSTREAM_FAILS="$(grep -cE '^[[:space:]]*--- FAIL: ' "$WORK/r3.test.log" 2>/dev/null || true)"
    DOWNSTREAM_FAILS="${DOWNSTREAM_FAILS:-0}"
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# #2879 契约套件复跑：调用方换作用域后仅 2 处期望构造翻转（F1 code / F2 ids），用例结构不变"
      grep -E '(^|[[:space:]])(--- (PASS|FAIL): )|BIND_[A-Z_]+=|BIZ_[A-Z_]+=|REJECT_[A-Z_]+=' "$WORK/r3.test.log" \
        | sed 's/^[[:space:]]*//'
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/r3.guard.log" | sed 's/^/# /'
      printf 'DOWNSTREAM_EXIT=%s\n' "$TEST_RC"
      printf 'FLIPPED_CASES=%s\n' "$FLIPPED_CASES"
      printf 'DOWNSTREAM_FAILS=%s\n' "$DOWNSTREAM_FAILS"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output ---"
        tail -60 "$WORK/r3.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'DOWNSTREAM_EXIT=0' 'FLIPPED_CASES=2' 'DOWNSTREAM_FAILS=0' \
      'BIND_SUBTESTS_FAIL=0' 'BIZ_SUBTESTS_FAIL=0' || RC=1
    ;;

  r4)
    NAME="R4-gates.txt"
    bash "$REPO/scripts/scan-ascii-messages.sh" --check > "$WORK/ascii.log" 2>&1
    ASCII_RC=$?
    bash "$REPO/scripts/scan-bind-code.sh" --check > "$WORK/bind.log" 2>&1
    BIND_RC=$?
    # 负例自证：两闸自身的夹具必须仍能判红（否则「0 新增」可能只是闸失效）。
    bash "$REPO/scripts/scan-ascii-messages.sh" --self-test > "$WORK/ascii.selftest.log" 2>&1
    ASCII_SELFTEST=$?
    bash "$REPO/scripts/scan-bind-code.sh" --self-test > "$WORK/bind.selftest.log" 2>&1
    BIND_SELFTEST=$?
    ASCII_NEW_LITERAL="$(sed -n 's/^NEW=//p' "$WORK/ascii.log" | head -1)"; ASCII_NEW_LITERAL="${ASCII_NEW_LITERAL:-0}"
    ASCII_NEW_EXPR="$(sed -n 's/^NEW_EXPR=//p' "$WORK/ascii.log" | head -1)"; ASCII_NEW_EXPR="${ASCII_NEW_EXPR:-0}"
    ASCII_NEW=$(( ASCII_NEW_LITERAL + ASCII_NEW_EXPR ))
    ASCII_PARSE_ERROR="$(sed -n 's/^PARSE_ERROR=//p' "$WORK/ascii.log" | head -1)"; ASCII_PARSE_ERROR="${ASCII_PARSE_ERROR:-0}"
    BIND_VIOLATION="$(sed -n 's/^VIOLATION=//p' "$WORK/bind.log" | head -1)"; BIND_VIOLATION="${BIND_VIOLATION:-unknown}"
    BIND_UNRESOLVED="$(sed -n 's/^UNRESOLVED=//p' "$WORK/bind.log" | head -1)"; BIND_UNRESOLVED="${BIND_UNRESOLVED:-unknown}"
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 既有两闸不回归：ASCII 文案闸（本单只加中文称呼）/ bindmsg 出口闸（8 站点仍 40002）"
      echo "ASCII_SCAN_CMD=bash scripts/scan-ascii-messages.sh --check"
      grep -E '^(BASELINE_ROWS|NEW|REMOVED|EXPR_BASELINE_ROWS|NEW_EXPR|PARSE_ERROR)=' "$WORK/ascii.log"
      printf 'ASCII_SCAN_EXIT=%s\n' "$ASCII_RC"
      echo "BIND_SCAN_CMD=bash scripts/scan-bind-code.sh --check"
      grep -E '^(TOTAL_BIND_SITES|BIND_SITES|CODE_40002|CODE_OTHER|VIOLATION_EXIT|VIOLATION|HANDWRITTEN_BIND_SITES|HANDWRITTEN_VIOLATION|UNRESOLVED|SCAN_EXIT)=' "$WORK/bind.log"
      printf 'BIND_SCAN_EXIT=%s\n' "$BIND_RC"
      printf 'ASCII_NEW=%s\n' "$ASCII_NEW"
      printf 'BIND_VIOLATION=%s\n' "$BIND_VIOLATION"
      printf 'BIND_UNRESOLVED=%s\n' "$BIND_UNRESOLVED"
      echo "ASCII_SELFTEST_CMD=bash scripts/scan-ascii-messages.sh --self-test"
      grep -E '^SELF_TEST_[A-Z_]+=|^SELFTEST_EXIT=' "$WORK/ascii.selftest.log"
      printf 'ASCII_SELFTEST_EXIT=%s\n' "$ASCII_SELFTEST"
      echo "BIND_SELFTEST_CMD=bash scripts/scan-bind-code.sh --self-test"
      grep -E '^SELF_TEST_[A-Z_]+=|^SELFTEST_EXIT=' "$WORK/bind.selftest.log"
      printf 'BIND_SELFTEST_EXIT=%s\n' "$BIND_SELFTEST"
      if [ "$ASCII_NEW" != "0" ] || [ "$ASCII_PARSE_ERROR" != "0" ]; then
        echo "--- ascii scan detail ---"
        tail -30 "$WORK/ascii.log"
      fi
      if [ "$BIND_VIOLATION" != "0" ] || [ "$BIND_UNRESOLVED" != "0" ]; then
        echo "--- bind scan detail ---"
        tail -30 "$WORK/bind.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'ASCII_NEW=0' 'BIND_VIOLATION=0' 'BIND_UNRESOLVED=0' \
      'ASCII_SCAN_EXIT=0' 'BIND_SCAN_EXIT=0' \
      'ASCII_SELFTEST_EXIT=0' 'BIND_SELFTEST_EXIT=0' || RC=1
    ;;

  r5)
    NAME="R5-build-audit.txt"
    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.out" 2>&1
    BUILD=$?
    ( cd "$REPO/backend" && heavy go test ./bindmsg \
        -run '^TestFieldLabelCoverageForMigrationFamily$' -count=1 -v -timeout 10m ) > "$WORK/r5.labels.log" 2>&1
    LABELS_RC=$?
    gtg_verify_log "$WORK/r5.labels.log" "r5-labels" > "$WORK/r5.guard.log" 2>&1 || LABELS_RC=1

    # 全族称呼盘点：§0 的 28 行 × 机器扫描到的绑定站点（handlers struct 的 json tag）。
    # 生成器只读 source（bindmsg 表 + 各 struct 的 json tag），不复制称呼字符串。
    AUDIT_LOG="$WORK/audit.log"
    python3 - "$REPO" "$WORK/r5.labels.log" > "$AUDIT_LOG" 2>&1 <<'PY'
"""#2883 label audit generator (embedded in scripts/verify-2883.sh).

argv[1] = repo root, argv[2] = R1 go-test log (lines `R1_ROW|field|scope|label`).

Emits AUDIT_ROW|FIELD|SCOPE|FILE|LABEL|DISPOSITION|BINDING|SITE_COUNT plus
AUDIT_ROWS / AUDIT_COVERS_R1 / AUDIT_UNRESOLVED / AUDIT_R1_WITH_SITE /
AUDIT_FALLBACK_* metrics. Exit 1 when a binding site cannot be resolved or the
R1 fixture is not exactly 28 rows (damaged input fails, never skipped).
"""
import os
import re
import sys

root = sys.argv[1]
r1_log = sys.argv[2]

BINDMSG = os.path.join(root, "backend", "bindmsg", "bindmsg.go")


def balanced(text, open_idx):
    depth = 0
    for k in range(open_idx, len(text)):
        ch = text[k]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return text[open_idx:k + 1]
    raise SystemExit("FATAL: unbalanced block at %d" % open_idx)


def block_after(text, marker):
    i = text.index(marker)
    return balanced(text, text.index("{", i))


bindmsg_src = open(BINDMSG, encoding="utf-8").read()
global_block = block_after(bindmsg_src, "var bindFieldLabels = map[string]string")
scoped_block = block_after(
    bindmsg_src, "var bindFieldLabelsScoped = map[string]map[string]string"
)
global_labels = dict(re.findall(r'"([a-z0-9_]+)":\s+"([^"]*)"', global_block))
scoped_labels = {}
current = None
for line in scoped_block.splitlines():
    m = re.match(r'\t"([a-z0-9_]+)":\s*\{', line)
    if m:
        current = m.group(1)
        scoped_labels[current] = {}
        continue
    m = re.match(r'\t\t"([a-z0-9_]+)":\s+"([^"]*)"', line)
    if m and current:
        scoped_labels[current][m.group(1)] = m.group(2)
        continue
    if re.match(r"\t\},?$", line):
        current = None

# --- R1 fixture rows (from the Go contract test, never hand-copied) ---------
r1_rows = []
for line in open(r1_log, encoding="utf-8"):
    m = re.search(r"R1_ROW\|([a-z0-9_]*)\|([a-z_]*)\|(.*)$", line)
    if m:
        r1_rows.append((m.group(1), m.group(2), m.group(3).strip()))
r1_keys = {(f, s) for f, s, _ in r1_rows}
r1_global_fields = {f for f, s, _ in r1_rows if s == ""}

# --- Go source scan --------------------------------------------------------
TYPE_RE = re.compile(r"^type\s+(\w+)\s+struct\s*\{", re.M)
VAR_RE = re.compile(r"^\s*var\s+(\w+)\s+(struct\s*\{|\*?[\w.]+)", re.M)
BIND_RE = re.compile(r"ShouldBind[A-Za-z]*\(\s*&\s*(\w+)\s*\)")
SCOPED_CALL_RE = re.compile(r'bindmsg\.MessageScoped\(\s*"([a-z0-9_]+)"')
FIELD_RE = re.compile(r'^\s*([A-Za-z_]\w*)\s+[^`\n]*`[^`\n]*json:"([^"]*)"[^`\n]*`')


def package_types(files):
    out = {}
    for path in files:
        src = open(path, encoding="utf-8").read()
        for m in TYPE_RE.finditer(src):
            out[m.group(1)] = balanced(src, src.index("{", m.start()))
    return out


handler_dir = os.path.join(root, "backend", "handlers")
handler_files = sorted(
    os.path.join(handler_dir, n)
    for n in os.listdir(handler_dir)
    if n.endswith(".go") and not n.endswith("_test.go")
)
handler_types = package_types(handler_files)

cross_types = {}
for pkg in ("services", "models"):
    pdir = os.path.join(root, "backend", pkg)
    if os.path.isdir(pdir):
        files = sorted(
            os.path.join(pdir, n)
            for n in os.listdir(pdir)
            if n.endswith(".go") and not n.endswith("_test.go")
        )
        cross_types[pkg] = package_types(files)


def fields_of(body):
    """Returns [(json_name, has_binding_tag)] in declaration order."""
    out = []
    for line in body.splitlines():
        m = FIELD_RE.match(line)
        if not m:
            continue
        tag = m.group(2).split(",")[0].strip()
        name = tag or m.group(1)
        if name == "-":
            continue
        out.append((name, 'binding:"' in line))
    return out


site_counts = {}  # (file, scope, field, has_binding) -> count
unresolved = []

for path in handler_files:
    src = open(path, encoding="utf-8").read()
    name = os.path.basename(path)
    # Function bodies reuse `req`, so a name->type map is not enough: each bind
    # site must resolve to the nearest *preceding* declaration of that name.
    var_decls = []
    for m in VAR_RE.finditer(src):
        var = m.group(1)
        decl = m.group(2)
        if decl.startswith("struct"):
            var_decls.append((m.start(), var, balanced(src, src.index("{", m.start(2)))))
        else:
            var_decls.append((m.start(), var, decl.lstrip("*")))
    scoped_calls = [(m.start(), m.group(1)) for m in SCOPED_CALL_RE.finditer(src)]

    for m in BIND_RE.finditer(src):
        var = m.group(1)
        scope = ""
        for pos, sc in scoped_calls:
            if pos > m.start() and pos - m.start() < 600:
                scope = sc
                break
        decl = None
        for pos, name_of_decl, body_of_decl in var_decls:
            if pos < m.start() and name_of_decl == var:
                decl = body_of_decl
        if decl is None:
            unresolved.append((name, var, "bound variable not declared in file"))
            continue
        if decl.startswith("{"):
            body = decl
        elif "." in decl:
            pkg, typ = decl.split(".", 1)
            body = cross_types.get(pkg, {}).get(typ)
            if body is None:
                unresolved.append((name, decl, "cross-package struct not found"))
                continue
        else:
            body = handler_types.get(decl)
            if body is None:
                unresolved.append((name, decl, "named struct not found"))
                continue
        for field, has_binding in fields_of(body):
            key = (name, scope, field, has_binding)
            site_counts[key] = site_counts.get(key, 0) + 1


def resolve(scope, field):
    if scope and field in scoped_labels.get(scope, {}):
        return scoped_labels[scope][field]
    if field in global_labels:
        return global_labels[field]
    return field


def disposition(scope, field):
    if (field, scope) in r1_keys:
        return "R1_GLOBAL" if scope == "" else "R1_SCOPED"
    if scope and field in scoped_labels.get(scope, {}):
        return "EXISTING_SCOPED"
    if field in global_labels:
        return "GLOBAL_REGISTERED"
    return "FALLBACK_UNREGISTERED"


# --- rows: R1 first, then every other binding field -------------------------
rows = []
covered = set()
for field, scope, label in r1_rows:
    # A global row is covered by every site that resolves to the same wording,
    # including call sites that pass a scope which does not override that field.
    sites = []
    for (f, sc, fld, has_binding), c in site_counts.items():
        if fld != field:
            continue
        if scope == "":
            if field in scoped_labels.get(sc, {}):
                continue
        elif sc != scope:
            continue
        sites.append((f, has_binding, c))
    count = sum(c for _, _, c in sites)
    files = ",".join(sorted({f for f, _, _ in sites})) or "-"
    binding = "yes" if any(b for _, b, _ in sites) else ("-" if not sites else "no")
    rows.append((field, scope, files, label,
                 "R1_GLOBAL" if scope == "" else "R1_SCOPED", binding, count))
    covered.add((field, scope))

for (name, scope, field, has_binding), count in sorted(site_counts.items()):
    if field in r1_global_fields or (field, scope) in covered:
        continue
    rows.append((field, scope, name, resolve(scope, field), disposition(scope, field),
                 "yes" if has_binding else "no", count))
    covered.add((field, scope))

for name, what, why in unresolved:
    rows.append((what, "", name, "", "UNRESOLVED", "?", 0))
    print("# UNRESOLVED %s: %s (%s)" % (name, what, why), file=sys.stderr)

for row in rows:
    print("AUDIT_ROW|%s|%s|%s|%s|%s|%s|%d" % row)

r1_with_site = sum(1 for r in rows if r[4] in ("R1_GLOBAL", "R1_SCOPED") and r[6] > 0)
unresolved_rows = sum(1 for r in rows if r[4] == "UNRESOLVED" or not r[3])
fallback_rows = [r for r in rows if r[4] == "FALLBACK_UNREGISTERED"]
print("AUDIT_ROWS=%d" % len(rows))
print("AUDIT_COVERS_R1=%d" % sum(1 for r in rows if r[4] in ("R1_GLOBAL", "R1_SCOPED")))
print("AUDIT_UNRESOLVED=%d" % unresolved_rows)
print("AUDIT_R1_WITH_SITE=%d" % r1_with_site)
print("AUDIT_FALLBACK_UNREGISTERED=%d" % len(fallback_rows))
print("AUDIT_FALLBACK_VALIDATION=%d" % sum(1 for r in fallback_rows if r[5] == "yes"))
print("AUDIT_FALLBACK_TYPEONLY=%d" % sum(1 for r in fallback_rows if r[5] == "no"))

sys.exit(1 if unresolved_rows or len(r1_rows) != 28 else 0)
PY
    AUDIT_RC=$?

    AUDIT_ROWS="$(sed -n 's/^AUDIT_ROWS=//p' "$AUDIT_LOG" | head -1)"; AUDIT_ROWS="${AUDIT_ROWS:-0}"
    AUDIT_COVERS_R1="$(sed -n 's/^AUDIT_COVERS_R1=//p' "$AUDIT_LOG" | head -1)"; AUDIT_COVERS_R1="${AUDIT_COVERS_R1:-0}"
    AUDIT_UNRESOLVED="$(sed -n 's/^AUDIT_UNRESOLVED=//p' "$AUDIT_LOG" | head -1)"; AUDIT_UNRESOLVED="${AUDIT_UNRESOLVED:-unknown}"
    AUDIT_R1_WITH_SITE="$(sed -n 's/^AUDIT_R1_WITH_SITE=//p' "$AUDIT_LOG" | head -1)"; AUDIT_R1_WITH_SITE="${AUDIT_R1_WITH_SITE:-0}"
    AUDIT_FALLBACK_UNREGISTERED="$(sed -n 's/^AUDIT_FALLBACK_UNREGISTERED=//p' "$AUDIT_LOG" | head -1)"; AUDIT_FALLBACK_UNREGISTERED="${AUDIT_FALLBACK_UNREGISTERED:-0}"
    AUDIT_FALLBACK_VALIDATION="$(sed -n 's/^AUDIT_FALLBACK_VALIDATION=//p' "$AUDIT_LOG" | head -1)"; AUDIT_FALLBACK_VALIDATION="${AUDIT_FALLBACK_VALIDATION:-0}"
    AUDIT_FALLBACK_TYPEONLY="$(sed -n 's/^AUDIT_FALLBACK_TYPEONLY=//p' "$AUDIT_LOG" | head -1)"; AUDIT_FALLBACK_TYPEONLY="${AUDIT_FALLBACK_TYPEONLY:-0}"

    # label-audit.txt：provenance + 盘点行（R1 28 行 + 其余命中字段及其处置）
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 全族绑定字段称呼盘点（#2883 §0 的 28 行 + 机器扫描到其余绑定字段及其处置）"
      echo "# 生成：bash scripts/verify-2883.sh r5（扫描 handlers struct 的 json tag，不复制称呼字符串）"
      echo "FIELD|SCOPE|FILE|LABEL|DISPOSITION|BINDING|SITE_COUNT"
      grep -E '^AUDIT_ROW\|' "$AUDIT_LOG" || true
    } > "$LABEL_AUDIT"

    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "BUILD_CMD=cd backend && go build ./..."
      tail -5 "$WORK/build.out"
      printf 'BUILD_EXIT=%s\n' "$BUILD"
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/r5.guard.log" | sed 's/^/# /'
      printf 'LABEL_TEST_EXIT=%s\n' "$LABELS_RC"
      echo "AUDIT_CMD=bash scripts/verify-2883.sh r5 (embedded scan + R1 label test)"
      printf 'AUDIT_ROWS=%s\n' "$AUDIT_ROWS"
      printf 'AUDIT_COVERS_R1=%s\n' "$AUDIT_COVERS_R1"
      printf 'AUDIT_UNRESOLVED=%s\n' "$AUDIT_UNRESOLVED"
      printf 'AUDIT_R1_WITH_SITE=%s\n' "$AUDIT_R1_WITH_SITE"
      printf 'AUDIT_FALLBACK_UNREGISTERED=%s\n' "$AUDIT_FALLBACK_UNREGISTERED"
      printf 'AUDIT_FALLBACK_VALIDATION=%s\n' "$AUDIT_FALLBACK_VALIDATION"
      printf 'AUDIT_FALLBACK_TYPEONLY=%s\n' "$AUDIT_FALLBACK_TYPEONLY"
      printf 'AUDIT_EXIT=%s\n' "$AUDIT_RC"
      echo "--- R1 rows without a live binding site (defensive / nested-only) ---"
      grep -E '^AUDIT_ROW\|[^|]*\|[^|]*\|[^|]*\|[^|]*\|R1_(GLOBAL|SCOPED)\|[^|]*\|0$' "$AUDIT_LOG" \
        | sed 's/^AUDIT_ROW|//' || true
      echo "--- unregistered binding fields (outside the 28 locked rows) ---"
      grep -E '^AUDIT_ROW\|[^|]*\|[^|]*\|[^|]*\|[^|]*\|FALLBACK_UNREGISTERED\|yes\|' "$AUDIT_LOG" \
        | sed 's/^AUDIT_ROW|//' || true
      if [ "$AUDIT_RC" != "0" ]; then
        echo "--- audit output ---"
        grep -vE '^AUDIT_ROW\|' "$AUDIT_LOG" | tail -30
      fi
      echo "--- label-audit.txt head ---"
      head -8 "$LABEL_AUDIT"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'BUILD_EXIT=0' 'LABEL_TEST_EXIT=0' 'AUDIT_UNRESOLVED=0' \
      'AUDIT_COVERS_R1=28' 'AUDIT_EXIT=0' || RC=1
    if [ "${AUDIT_ROWS:-0}" -lt 28 ]; then
      echo "ASSERT_FAIL: AUDIT_ROWS=$AUDIT_ROWS (<28)" >&2
      RC=1
    fi
    ;;

esac

ART="$OUT_DIR/$NAME"
# Documented usage redirects stdout straight into $ART
# (`bash scripts/verify-2883.sh r1 > docs/evidence/2883/R1-*.txt`). Copying
# then would race with the shell's write offset and corrupt the artifact, so
# only copy when stdout is a different file.
STDOUT_PATH="$(readlink /proc/self/fd/1 2>/dev/null || true)"
ART_PATH="$(readlink -f "$ART" 2>/dev/null || true)"
if [ -z "$STDOUT_PATH" ] || [ "$STDOUT_PATH" != "$ART_PATH" ]; then
  cp "$LOG" "$ART"
fi
cat "$LOG"
echo "ARTIFACT=$ART" >&2
if [ "$RC" != "0" ]; then
  echo "RESULT: FAIL ($MODE)" >&2
  exit 1
fi
echo "RESULT: PASS ($MODE)" >&2
