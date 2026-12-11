#!/usr/bin/env bash
# =============================================================================
# verify-3307.sh — evidence runner for #3307
#   （Phase 1A 静态门禁：同名重复判定 + 边界测试 + 文档同步）
#
# Usage:
#   bash scripts/verify-3307.sh r1   # 套件绿证（55 条断言）
#   bash scripts/verify-3307.sh r2   # 变异红证（7 个变异体全部被判红）
#   bash scripts/verify-3307.sh r3   # Go/Shell 发现边界 + 文档保证范围
#   bash scripts/verify-3307.sh r4   # 文档同步（§9.2 规则 / §9.4 勾选清单）
#   bash scripts/verify-3307.sh all  # r1 r2 r3 r4 r1 r2 r3（末轮四份产物全 PASS）
#
# Tokens are not hand-typed: scripts/verify-lib.sh reads them from the plan's
# `## Evidence Contract` (#3046). Every artifact starts with a provenance line
# and ends with the reconciled RESULT line.
#
# r2 mutates a *copy* of the gate under tmp/verify-3307/ (never the repo file)
# and requires the suite to turn red for each mutant, proving the assertions are
# not self-certifying. A mutant only counts as detected when (a) the mutated
# gate still parses as valid Python (a crashing gate is not "detection") and
# (b) exactly the mutant's targeted case ids fail — collateral collapse of the
# whole suite is reported as targeted=0 instead of being counted.
# =============================================================================
set -uo pipefail

ISSUE=3307
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2
GATE="$SCRIPT_DIR/release-data-migration-check.sh"
SUITE="$SCRIPT_DIR/tests/test_release_data_migration_check.sh"
OPS_DOC="docs/ops/release-data-migration.md"
ART="$REPO_ROOT/docs/evidence/$ISSUE"
VAR_DIR="$REPO_ROOT/tmp/verify-$ISSUE"
# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

mkdir -p "$ART" "$REPO_ROOT/tmp" || exit 2
rm -rf "$VAR_DIR"
mkdir -p "$VAR_DIR" || exit 2

usage() { sed -n '2,18p' "$0"; echo "usage: $0 <r1|r2|r3|r4|all> ..."; }

count_lines() { # <file> <grep-args...> — safe count (0 when no match)
  local file="$1"
  shift
  grep -c "$@" "$file" 2>/dev/null || true
}

doc_section() { # <heading-regex> <file> — body of one markdown section
  awk -v pat="$1" '
    $0 ~ pat { inside = 1; next }
    inside && /^## / { exit }
    inside { print }
  ' "$2"
}

gate_metric() { # <output> <NAME> — numeric metric from the gate's own output
  local out="$1" name="$2"
  printf '%s\n' "$out" | grep -oE "^${name}=[0-9]+" | head -n 1 | cut -d= -f2-
}

# ---------------------------------------------------------------------------
# r1 — the suite is green (17 legacy assertions + 38 boundary assertions)
# ---------------------------------------------------------------------------
mode_r1() {
  local out="$ART/R1-suite-green.txt" log="$VAR_DIR/r1-suite.log"
  local rc passed failed
  RDM_GATE_SCRIPT= bash "$SUITE" > "$log" 2>&1
  rc=$?
  passed="$(count_lines "$log" -E '^PASS: ')"
  failed="$(count_lines "$log" -E '^FAIL: ')"
  {
    verify_lib_provenance "$ISSUE" || exit 2
    verify_lib_emit "RDM_ASSERTIONS_PASSED=$passed"
    verify_lib_emit "RDM_ASSERTIONS_FAILED=$failed"
    if [ "$rc" = "0" ]; then
      verify_lib_emit "RDM_SUITE_RESULT=1"
    else
      verify_lib_emit "RDM_SUITE_RESULT=0"
    fi
  } > "$out"
  verify_lib_finish "$ISSUE" >> "$out"
  local fin=$?
  echo "ARTIFACT:$out rc=$fin suite_rc=$rc pass=$passed fail=$failed"
  return "$fin"
}

# ---------------------------------------------------------------------------
# r2 — 7 mutated gates, each removing exactly one judgement, must all be caught
# ---------------------------------------------------------------------------
mutant_source() { # <name> — print the mutated gate, or nothing when not unique
  python3 - "$GATE" "$1" <<'PY'
import sys

src_path, name = sys.argv[1], sys.argv[2]
src = open(src_path, encoding="utf-8").read()

DUP = """        # One name == one immutable definition (design \u00a73 / \u00a74.2): a contract
        # must not register the same step twice, even with identical content.
        for _dup in sorted({n for n in change_names
                            if sum(1 for c in valid_changes if c.get("name") == n) > 1}):
            errors.append(f"E_DATA_CONTRACT_DUPLICATE_NAME:{_dup}")
"""

MUTANTS = {
    "DUPNAME": (
        DUP,
        "",
    ),
    "APPLIED": (
        '                if c.get("applied_evidence") != "schema_embedded":\n'
        '                    errors.append(f"E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:{name}")\n',
        "",
    ),
    "MIGVER": (
        '                if not isinstance(c.get("migration_version"), int):\n'
        '                    errors.append(f"E_DATA_CONTRACT_MIGRATION_VERSION_MISSING:{name}")\n',
        "",
    ),
    "LIMITS": (
        '                    if not isinstance(execution.get(field), int):\n'
        '                        errors.append(f"E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:{name}:{field}")\n',
        '                    pass  # mutant: single-mode limit check removed\n',
    ),
    "CYCLE": (
        '                errors.append(f"E_DATA_CONTRACT_DEPENDENCY_CYCLE:{node}")\n',
        '                pass  # mutant: dependency cycle detection removed\n',
    ),
    "VERIF_FIELDS": (
        '                        errors.append(f"E_DATA_CONTRACT_VERIFICATION_FIELDS_MISSING:{name}")\n',
        '                        pass  # mutant: verification field check removed\n',
    ),
    "VERIF_ASSERT": (
        '                        errors.append(f"E_DATA_CONTRACT_VERIFICATION_ASSERTION_MISSING:{name}")\n',
        '                        pass  # mutant: verification assertion check removed\n',
    ),
    # Historical defect (#3307 Round 1): removing the *whole* for block leaves an
    # empty `if mode == "single":` body, so the gate cannot be parsed at all.
    # Kept as a negative control for the parser guard, never as a real mutant.
    "LIMITS_BROKEN": (
        '                for field in ("max_expected_rows", "max_duration_seconds",\n'
        '                              "lock_timeout_seconds", "statement_timeout_seconds"):\n'
        '                    if not isinstance(execution.get(field), int):\n'
        '                        errors.append(f"E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:{name}:{field}")\n',
        "",
    ),
}

def parse_ok(text):
    """Compile the gate's embedded Python block; a crash is not a detection."""
    block = []
    inside = False
    for line in text.splitlines():
        if not inside:
            if line.strip().startswith("python3 - <<") and "PY" in line:
                inside = True
            continue
        if line.rstrip() == "PY":
            break
        block.append(line)
    if not inside or not block:
        return False, "NO_EMBEDDED_PYTHON"
    try:
        compile("\n".join(block) + "\n", "<gate-embedded-python>", "exec")
    except SyntaxError as exc:
        return False, "SYNTAX_ERROR:%s:%s" % (exc.lineno, exc.msg)
    return True, "PARSE_OK"

if name not in MUTANTS:
    sys.stderr.write("ERROR: unknown mutant: %s\n" % name)
    sys.exit(2)

old, new = MUTANTS[name]
hits = src.count(old)
if hits != 1:
    sys.stderr.write("EDITED=0\nPARSE=0 REPLACEMENT_HITS=%d\n" % hits)
    sys.exit(3)
mutant = src.replace(old, new)
ok, detail = parse_ok(mutant)
if not ok:
    sys.stderr.write("EDITED=0\nPARSE=0 %s\n" % detail)
    sys.exit(3)
sys.stderr.write("PARSE=1 %s\n" % detail)
sys.stdout.write(mutant)
PY
}

MUTANTS=(
  "DUPNAME|dupname|dup-name-identical dup-name-different-checksum"
  "APPLIED|applied|applied-evidence-missing applied-evidence-wrong"
  "MIGVER|migver|migration-version-missing"
  "LIMITS|limits|single-limits"
  "CYCLE|cycle|dep-cycle-mutual dep-cycle-self"
  "VERIF_FIELDS|verif_fields|verification-fields"
  "VERIF_ASSERT|verif_assert|verification-assertion"
)

mutant_token() { # <lower-name>
  printf 'RDM_MUT_%s_DETECTED' "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')"
}

# exactly_the_targeted_cases <expected-space-list> <actual-space-list>
# true when both sets are non-empty and identical: the mutant must not collapse
# unrelated cases (a crashing gate fails everything) and must fail each case it
# was built to break.
exactly_the_targeted_cases() {
  local want="$1" got="$2" item
  [ -n "$got" ] || return 1
  for item in $got; do
    case " $want " in *" $item "*) ;; *) return 1 ;; esac
  done
  for item in $want; do
    case " $got " in *" $item "*) ;; *) return 1 ;; esac
  done
  return 0
}

mode_r2() {
  local out="$ART/R2-mutation-red.txt"
  local edited=0 detected=0 selftest=0 entry name lower cases token gate mut log rc
  local parse fail_n fail_cases targeted parse_note
  local -a tokens=()
  : > "$VAR_DIR/mutants.tsv"

  for entry in "${MUTANTS[@]}"; do
    IFS='|' read -r name lower cases <<< "$entry"
    token="$(mutant_token "$lower")"
    gate="$VAR_DIR/gate-mut-$name.sh"
    log="$VAR_DIR/mut-$name.log"
    rm -f "$gate"
    mut="$(mutant_source "$name" 2>"$VAR_DIR/mut-$name.err")"
    if grep -q '^PARSE=1' "$VAR_DIR/mut-$name.err" 2>/dev/null; then parse=1; else parse=0; fi
    if [ -n "$mut" ] && [ "$parse" = "1" ]; then
      printf '%s\n' "$mut" > "$gate"
      chmod +x "$gate"
      edited=$((edited + 1))
      RDM_GATE_SCRIPT="$gate" bash "$SUITE" > "$log" 2>&1
      rc=$?
      fail_n="$(count_lines "$log" -E '^FAIL: ')"
      fail_cases="$(grep -E '^FAIL: ' "$log" 2>/dev/null \
        | sed -E 's/^FAIL: ([^ ]+).*/\1/' | sort -u | tr '\n' ' ' || true)"
      targeted=0
      if [ "$rc" != "0" ] && exactly_the_targeted_cases "$cases" "$fail_cases"; then
        targeted=1
        detected=$((detected + 1))
        tokens+=("$token=1")
      else
        tokens+=("$token=0")
      fi
    else
      : > "$log"
      rc=-1
      fail_n=0
      fail_cases=""
      targeted=0
      tokens+=("$token=0")
    fi
    printf '%s\tedited=%s parse=%s suite_rc=%s fails=%s targeted=%s cases=%s\n' \
      "$name" "$([ -s "$gate" ] && echo 1 || echo 0)" "$parse" "$rc" \
      "$fail_n" "$targeted" "${fail_cases:-none}" >> "$VAR_DIR/mutants.tsv"
  done

  # Negative control for the parser guard: the historical (broken) LIMITS mutant
  # left an empty `if` body, so the gate crashed on *every* input and the suite
  # went red for the wrong reason. The guard must refuse it.
  rm -f "$VAR_DIR/gate-selftest-unparsable.sh"
  if mutant_source LIMITS_BROKEN > "$VAR_DIR/gate-selftest-unparsable.sh" \
      2> "$VAR_DIR/selftest-unparsable.err"; then
    selftest=0
  elif [ -s "$VAR_DIR/gate-selftest-unparsable.sh" ]; then
    selftest=0
  elif grep -q '^PARSE=0 ' "$VAR_DIR/selftest-unparsable.err" 2>/dev/null; then
    selftest=1
  else
    selftest=0
  fi
  parse_note="$(sed -n 's/^PARSE=0 //p' "$VAR_DIR/selftest-unparsable.err" 2>/dev/null | head -n 1)"

  {
    verify_lib_provenance "$ISSUE" || exit 2
    verify_lib_emit "RDM_MUTANTS_EDITED=$edited"
    verify_lib_emit "RDM_MUTANTS_DETECTED=$detected"
    for entry in "${tokens[@]}"; do
      verify_lib_emit "$entry"
    done
    echo "# 变异体（每个只删一个判定；parse 校验通过 + 定向用例集合恰好失败才计 detected）"
    while IFS=$'\t' read -r name rest; do
      echo "MUT:$name:$rest"
    done < "$VAR_DIR/mutants.tsv"
    echo "MUT:SELFTEST-unparsable:parse=0 targeted=0 rejected=$selftest reason=${parse_note:-none}"
  } > "$out"
  if [ "$selftest" != "1" ]; then
    echo "RESULT: FAIL" >> "$out"
    echo "ARTIFACT:$out rc=1 edited=$edited detected=$detected selftest=0"
    return 1
  fi
  verify_lib_finish "$ISSUE" >> "$out"
  local fin=$?
  echo "ARTIFACT:$out rc=$fin edited=$edited detected=$detected selftest=$selftest"
  return "$fin"
}

# ---------------------------------------------------------------------------
# r3 — Go/Shell entries stay out of the discovery set; SQL entries are caught
# ---------------------------------------------------------------------------
make_boundary_repo() { # <dir> — git repo whose head only touches Go/Shell
  local dir="$1"
  mkdir -p "$dir/backend/tools" "$dir/scripts"
  git -C "$dir" init -q
  git -C "$dir" config user.email test@example.com
  git -C "$dir" config user.name test
  printf '%s\n' '# fixture' > "$dir/README.md"
  git -C "$dir" add . && git -C "$dir" commit -qm base
  cat > "$dir/backend/tools/backfill.go" <<'GO'
package tools

// Run issues an UPDATE base SET name = 'x' WHERE name IS NULL statement.
const run = "UPDATE base SET name = 'x' WHERE name IS NULL"
GO
  cat > "$dir/scripts/backfill.sh" <<'SH'
#!/usr/bin/env bash
# psql -c "DELETE FROM base WHERE name IS NULL"
echo "DELETE FROM base WHERE name IS NULL"
SH
  git -C "$dir" add . && git -C "$dir" commit -qm go-shell
}

mode_r3() {
  local out="$ART/R3-go-shell-boundary.txt"
  local repo_a="$VAR_DIR/repo-go-shell" repo_b="$VAR_DIR/repo-sql"
  local base_a base_b out_a out_b rc_a rc_b
  local dml_a dml_b pass_a fail_b scope policy

  rm -rf "$repo_a" "$repo_b"
  make_boundary_repo "$repo_a"
  base_a="$(git -C "$repo_a" rev-parse HEAD)"
  out_a="$(bash "$GATE" --repo "$repo_a" --base "$base_a" --head HEAD \
    --manifest "$VAR_DIR/absent.md" --contract "$VAR_DIR/absent.yaml" 2>&1)"
  rc_a=$?

  cp -a "$repo_a" "$repo_b"
  base_b="$base_a"
  mkdir -p "$repo_b/backend/database/migrations"
  cat > "$repo_b/backend/database/migrations/004_data.up.sql" <<'SQL'
UPDATE base SET name = 'y' WHERE name IS NULL;
SQL
  git -C "$repo_b" add . && git -C "$repo_b" commit -qm data
  out_b="$(bash "$GATE" --repo "$repo_b" --base "$base_b" --head HEAD \
    --manifest "$VAR_DIR/absent.md" --contract "$VAR_DIR/absent.yaml" 2>&1)"
  rc_b=$?

  dml_a="$(gate_metric "$out_a" DML_FILES)"
  dml_b="$(gate_metric "$out_b" DML_FILES)"
  [ -n "$dml_a" ] || dml_a=-1
  [ -n "$dml_b" ] || dml_b=-1
  if [ "$rc_a" = "0" ] && printf '%s\n' "$out_a" | grep -q 'RESULT: PASS'; then pass_a=1; else pass_a=0; fi
  if [ "$rc_b" = "1" ] && printf '%s\n' "$out_b" | grep -q 'RESULT: FAIL'; then fail_b=1; else fail_b=0; fi

  if doc_section '^### 9[.]1 ' "$OPS_DOC" | grep -q '已知数据变更入口的发现集合'; then
    scope=1
  else
    scope=0
  fi
  if doc_section '^### 9[.]4 ' "$OPS_DOC" | grep -q 'Go/Shell 数据入口的静态边界'; then
    policy=1
  else
    policy=0
  fi

  {
    verify_lib_provenance "$ISSUE" || exit 2
    verify_lib_emit "RDM_BOUNDARY_GO_SHELL_DML_FILES=$dml_a"
    verify_lib_emit "RDM_BOUNDARY_GO_SHELL_PASS=$pass_a"
    verify_lib_emit "RDM_BOUNDARY_SQL_DML_FILES=$dml_b"
    verify_lib_emit "RDM_BOUNDARY_SQL_FAIL=$fail_b"
    verify_lib_emit "RDM_DOC_GUARANTEE_SCOPE=$scope"
    verify_lib_emit "RDM_DOC_GO_SHELL_POLICY=$policy"
    echo "# Go/Shell 改动：DML_FILES=$dml_a rc=$rc_a ; 追加 DML *.up.sql：DML_FILES=$dml_b rc=$rc_b"
  } > "$out"
  verify_lib_finish "$ISSUE" >> "$out"
  local fin=$?
  echo "ARTIFACT:$out rc=$fin go_shell(DML=$dml_a,rc=$rc_a) sql(DML=$dml_b,rc=$rc_b)"
  return "$fin"
}

# ---------------------------------------------------------------------------
# r4 — the ops doc records the duplicate rule and the §9.4 checklist
# ---------------------------------------------------------------------------
mode_r4() {
  local out="$ART/R4-doc-sync.txt"
  local sec92 sec94 checked deferred dup_rule test_ref selftest copy reduced
  sec92="$(doc_section '^### 9[.]2 ' "$OPS_DOC")"
  sec94="$(doc_section '^### 9[.]4 ' "$OPS_DOC")"
  checked="$(printf '%s\n' "$sec94" | grep -c '\[x\]' || true)"
  deferred="$(printf '%s\n' "$sec94" | grep -c '\[ \]' || true)"
  if printf '%s\n' "$sec92" | grep -q 'E_DATA_CONTRACT_DUPLICATE_NAME'; then dup_rule=1; else dup_rule=0; fi
  if printf '%s\n' "$sec94" | grep -q 'scripts/tests/test_release_data_migration_check.sh'; then
    test_ref=1
  else
    test_ref=0
  fi

  # selftest: dropping one checked item from a copy must move the count to 6,
  # otherwise the counter above is tautological.
  copy="$VAR_DIR/doc-selftest.md"
  cp "$OPS_DOC" "$copy"
  reduced=0
  if [ "$checked" -gt 0 ]; then
    python3 - "$copy" <<'PY'
import sys

path = sys.argv[1]
lines = open(path, encoding="utf-8").read().splitlines(keepends=True)
inside = False
for i, line in enumerate(lines):
    if line.startswith("### 9.4"):
        inside = True
        continue
    if inside and line.startswith("## "):
        break
    if inside and "[x]" in line:
        lines[i] = line.replace("[x]", "[ ]", 1)
        break
open(path, "w", encoding="utf-8").writelines(lines)
PY
    reduced="$(doc_section '^### 9[.]4 ' "$copy" | grep -c '\[x\]' || true)"
  fi
  if [ "$reduced" = "6" ]; then selftest=1; else selftest=0; fi

  {
    verify_lib_provenance "$ISSUE" || exit 2
    verify_lib_emit "RDM_DOC_94_CHECKED=$checked"
    verify_lib_emit "RDM_DOC_94_DEFERRED=$deferred"
    verify_lib_emit "RDM_DOC_92_DUPLICATE_RULE=$dup_rule"
    verify_lib_emit "RDM_DOC_94_TEST_REF=$test_ref"
    verify_lib_emit "RDM_DOC_94_SELFTEST=$selftest"
    echo "# selftest: 副本删一个 [x] 后 §9.4 checked=$reduced（期望 6，非恒真）"
  } > "$out"
  verify_lib_finish "$ISSUE" >> "$out"
  local fin=$?
  echo "ARTIFACT:$out rc=$fin checked=$checked deferred=$deferred selftest=$selftest"
  return "$fin"
}

# ---------------------------------------------------------------------------
# dispatch
# ---------------------------------------------------------------------------
main() {
  local mode rc overall=0
  local -A last=()
  for mode in "$@"; do
    case "$mode" in
      r1|r2|r3|r4) ;;
      all) ;;
      -h|--help) usage; exit 0 ;;
      *) echo "ERROR: unknown mode: $mode" >&2; usage >&2; exit 2 ;;
    esac
  done

  for mode in "$@"; do
    if [ "$mode" = "all" ]; then
      for mode in r1 r2 r3 r4 r1 r2 r3; do
        "mode_$mode"
        last[$mode]=$?
      done
      for mode in r1 r2 r3 r4; do
        if [ "${last[$mode]}" = "0" ]; then
          echo "MODE:$mode=PASS"
        else
          echo "MODE:$mode=FAIL"
          overall=1
        fi
      done
    else
      "mode_$mode"
      rc=$?
      last[$mode]=$rc
      [ "$rc" = "0" ] || overall=1
    fi
  done
  return "$overall"
}

if [ $# -eq 0 ]; then
  usage >&2
  exit 2
fi
main "$@"
