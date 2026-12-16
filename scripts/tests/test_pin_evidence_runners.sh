#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_pin_evidence_runners.sh — falsifiable fixtures for
# scripts/pin-evidence-runners.sh (#3436)
#
# Builds throwaway git repositories under <repo>/tmp and asserts the tool's
# contract on each fixture. Prints FIXTURE_<name>=1|0 lines; exit 0 only when
# every fixture passes.
# =============================================================================
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
TOOL="$REPO/scripts/pin-evidence-runners.sh"
[ -x "$TOOL" ] || { echo "ERROR: missing tool: $TOOL" >&2; exit 2; }

mkdir -p "$REPO/tmp" 2>/dev/null || { echo "ERROR: cannot create $REPO/tmp" >&2; exit 2; }
WORK="$(mktemp -d "$REPO/tmp/test-pin-evidence-runners.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

FAILED=0
token() { # token NAME ok(0|1)
  local name="$1" ok="$2"
  if [ "$ok" = "1" ]; then
    echo "FIXTURE_${name}=1"
  else
    echo "FIXTURE_${name}=0"
    echo "FIXTURE_FAIL:${name}" >&2
    FAILED=1
  fi
}

git_repo() { # git_repo <dir>
  local d="$1"
  mkdir -p "$d/scripts" "$d/docs/evidence"
  git -C "$d" init -q
  git -C "$d" config user.email fixture@example.com
  git -C "$d" config user.name fixture
}

commit_base() { # commit_base <dir>
  local d="$1"
  printf 'base\n' > "$d/base.txt"
  git -C "$d" add . >/dev/null 2>&1
  git -C "$d" commit -qm "chore: base"
}

commit_file() { # commit_file <dir> <msg> <content>
  local d="$1" msg="$2" content="$3"
  printf '%s\n' "$content" >> "$d/base.txt"
  git -C "$d" add . >/dev/null 2>&1
  git -C "$d" commit -qm "$msg"
  git -C "$d" rev-parse HEAD
}

write_prov() { # write_prov <repo> <issue> <file> <commit>
  local d="$1" issue="$2" file="$3" commit="$4" short
  mkdir -p "$d/docs/evidence/$issue"
  short="$(git -C "$d" rev-parse --short=12 "$commit")"
  printf '# build=1.0.%s # commit=%s # dirty=false\n' "$short" "$commit" > "$d/docs/evidence/$issue/$file"
}

write_allowlist() { # write_allowlist <repo> <entry...>
  local d="$1"; shift
  local file="$d/scripts/evidence-pins-allowlist.txt" n="$#"
  {
    echo "# fixture allowlist"
    echo "# baseline_count: $n"
    local e
    for e in "$@"; do echo "$e"; done
  } > "$file"
}

write_standard_runner() { # write_standard_runner <repo> <issue>
  local d="$1" issue="$2"
  cat > "$d/scripts/verify-$issue.sh" <<EOF
#!/usr/bin/env bash
set -uo pipefail
ISSUE=$issue
FIX_REF="\$(git log --format=%H --grep="^fix(issue-\$ISSUE)" -1 2>/dev/null || true)"
echo "\$FIX_REF"
EOF
  chmod +x "$d/scripts/verify-$issue.sh"
}

# --- fixture 1: tied provenance is ambiguous; --apply must not rewrite -------
run_tie_ambiguous() {
  local d="$WORK/tie" issue=9101 c1 c2 out rc before after
  git_repo "$d"
  commit_base "$d"
  c1="$(commit_file "$d" "fix(issue-$issue): one" "one")"
  c2="$(commit_file "$d" "fix(issue-$issue): two" "two")"
  write_prov "$d" "$issue" A.txt "$c1"
  write_prov "$d" "$issue" B.txt "$c2"
  write_standard_runner "$d" "$issue"
  write_allowlist "$d" "scripts/verify-$issue.sh"
  out="$(bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --list 2>&1)"
  rc=$?
  local ok=1
  [ "$rc" = "0" ] || ok=0
  printf '%s\n' "$out" | grep -q "BASELINE_AMBIGUOUS scripts/verify-$issue.sh reason=tied_mode" || ok=0
  printf '%s\n' "$out" | grep -q 'BASELINE_AMBIGUOUS=1' || ok=0
  before="$(sha256sum "$d/scripts/verify-$issue.sh" | awk '{print $1}')"
  bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --apply >/dev/null 2>&1
  rc=$?
  after="$(sha256sum "$d/scripts/verify-$issue.sh" | awk '{print $1}')"
  [ "$rc" = "3" ] || ok=0
  [ "$before" = "$after" ] || ok=0
  token TIE_AMBIGUOUS "$ok"
}

# --- fixture 2: no provenance is manual; never guessed ------------------------
run_no_prov_manual() {
  local d="$WORK/noprov" issue=9102 out rc before after
  git_repo "$d"
  commit_base "$d"
  commit_file "$d" "fix(issue-$issue): fix" "fix" >/dev/null
  write_standard_runner "$d" "$issue"
  write_allowlist "$d" "scripts/verify-$issue.sh"
  out="$(bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --list 2>&1)"
  rc=$?
  local ok=1
  [ "$rc" = "0" ] || ok=0
  printf '%s\n' "$out" | grep -q "BASELINE_AMBIGUOUS scripts/verify-$issue.sh reason=no_provenance" || ok=0
  before="$(sha256sum "$d/scripts/verify-$issue.sh" | awk '{print $1}')"
  bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --apply >/dev/null 2>&1
  rc=$?
  after="$(sha256sum "$d/scripts/verify-$issue.sh" | awk '{print $1}')"
  [ "$rc" = "3" ] || ok=0
  [ "$before" = "$after" ] || ok=0
  token NO_PROV_MANUAL "$ok"
}

# --- fixture 3: standard latest single line gets an immutable pin ------------
run_inserts_pin() {
  local d="$WORK/insert" issue=9103 c1 out rc file
  git_repo "$d"
  commit_base "$d"
  c1="$(commit_file "$d" "fix(issue-$issue): fix" "fix")"
  write_prov "$d" "$issue" R1.txt "$c1"
  write_prov "$d" "$issue" R2.txt "$c1"
  write_standard_runner "$d" "$issue"
  write_allowlist "$d" "scripts/verify-$issue.sh"
  out="$(bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --apply 2>&1)"
  rc=$?
  file="$d/scripts/verify-$issue.sh"
  local ok=1
  [ "$rc" = "0" ] || ok=0
  grep -qF "FIX_COMMIT_PIN=\"$c1\"" "$file" || ok=0
  grep -qF 'FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"' "$file" || ok=0
  grep -qF 'git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}"' "$file" || ok=0
  if grep -Eq 'git log.*(--grep=|--format=%H -- )' "$file"; then ok=0; fi
  token INSERTS_PIN "$ok"
}

# --- fixture 4: first-fix semantics survive the rewrite ----------------------
run_preserves_first() {
  local d="$WORK/first" issue=9104 c1 c2 out rc file
  git_repo "$d"
  commit_base "$d"
  c1="$(commit_file "$d" "fix(issue-$issue): first" "first")"
  c2="$(commit_file "$d" "fix(issue-$issue): second" "second")"
  write_prov "$d" "$issue" R1.txt "$c2"
  write_prov "$d" "$issue" R2.txt "$c2"
  write_prov "$d" "$issue" R3.txt "$c1"
  cat > "$d/scripts/verify-$issue.sh" <<EOF
#!/usr/bin/env bash
set -uo pipefail
ISSUE=$issue
FIX_REF="\$(git log --format=%H --grep="^fix(issue-\$ISSUE)" --reverse 2>/dev/null | head -1)"
echo "\$FIX_REF"
EOF
  write_allowlist "$d" "scripts/verify-$issue.sh"
  out="$(bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --apply 2>&1)"
  rc=$?
  file="$d/scripts/verify-$issue.sh"
  local ok=1
  [ "$rc" = "0" ] || ok=0
  grep -qF "FIX_COMMIT_PIN=\"$c2\"" "$file" || ok=0
  grep -qF "FIX_FIRST_PIN=\"$c1\"" "$file" || ok=0
  grep -qF 'FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"' "$file" || ok=0
  if grep -Eq 'git log.*(--grep=|--format=%H -- )' "$file"; then ok=0; fi
  token PRESERVES_FIRST "$ok"
}

# --- fixture 5: --list is read-only ------------------------------------------
run_dry_run_no_write() {
  local d="$WORK/dry" issue=9105 c1 before after out rc
  git_repo "$d"
  commit_base "$d"
  c1="$(commit_file "$d" "fix(issue-$issue): fix" "fix")"
  write_prov "$d" "$issue" R1.txt "$c1"
  write_standard_runner "$d" "$issue"
  write_allowlist "$d" "scripts/verify-$issue.sh"
  before="$(sha256sum "$d/scripts/verify-$issue.sh" "$d/scripts/evidence-pins-allowlist.txt" | sha256sum | awk '{print $1}')"
  out="$(bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --list 2>&1)"
  rc=$?
  after="$(sha256sum "$d/scripts/verify-$issue.sh" "$d/scripts/evidence-pins-allowlist.txt" | sha256sum | awk '{print $1}')"
  local ok=1
  [ "$rc" = "0" ] || ok=0
  [ "$before" = "$after" ] || ok=0
  token DRY_RUN_NO_WRITE "$ok"
}

# --- fixture 6 + 8: second apply is a no-op and allowlist is pruned ----------
run_idempotent_and_prune() {
  local d="$WORK/idem" issue=9106 c1 out rc h1 h2 file allowlist
  git_repo "$d"
  commit_base "$d"
  c1="$(commit_file "$d" "fix(issue-$issue): fix" "fix")"
  write_prov "$d" "$issue" R1.txt "$c1"
  write_prov "$d" "$issue" R2.txt "$c1"
  write_standard_runner "$d" "$issue"
  write_allowlist "$d" "scripts/verify-$issue.sh"
  file="$d/scripts/verify-$issue.sh"
  allowlist="$d/scripts/evidence-pins-allowlist.txt"
  bash "$TOOL" --root "$d" --allowlist "$allowlist" --ref HEAD --apply >/dev/null 2>&1
  h1="$(sha256sum "$file" "$allowlist" | sha256sum | awk '{print $1}')"
  out="$(bash "$TOOL" --root "$d" --allowlist "$allowlist" --ref HEAD --apply 2>&1)"
  rc=$?
  h2="$(sha256sum "$file" "$allowlist" | sha256sum | awk '{print $1}')"
  local ok_idem=1
  [ "$rc" = "0" ] || ok_idem=0
  printf '%s\n' "$out" | grep -q '^APPLIED=0$' || ok_idem=0
  [ "$h1" = "$h2" ] || ok_idem=0
  if grep -qvE '^(#|$)' "$allowlist"; then ok_idem=0; fi
  token IDEMPOTENT "$ok_idem"

  local ok_prune=1
  grep -qE '^# baseline_count: 0$' "$allowlist" || ok_prune=0
  if grep -qF "scripts/verify-$issue.sh" "$allowlist"; then ok_prune=0; fi
  token ALLOWLIST_PRUNE "$ok_prune"
}

# --- fixture 7: unknown derive shape is reported, not rewritten --------------
run_unsupported_manual() {
  local d="$WORK/unsupported" issue=9107 c1 out rc before after file
  git_repo "$d"
  commit_base "$d"
  c1="$(commit_file "$d" "fix(issue-$issue): fix" "fix")"
  write_prov "$d" "$issue" R1.txt "$c1"
  file="$d/scripts/verify-$issue.sh"
  cat > "$file" <<'EOF'
#!/usr/bin/env bash
set -uo pipefail
local x; x="$(git log --format=%H --grep='weird' -1 2>/dev/null || true)"
echo "$x"
EOF
  write_allowlist "$d" "scripts/verify-$issue.sh"
  out="$(bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --list 2>&1)"
  rc=$?
  local ok=1
  [ "$rc" = "0" ] || ok=0
  printf '%s\n' "$out" | grep -q "UNSUPPORTED_SHAPE scripts/verify-$issue.sh reason=" || ok=0
  before="$(sha256sum "$file" | awk '{print $1}')"
  bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref HEAD --apply >/dev/null 2>&1
  rc=$?
  after="$(sha256sum "$file" | awk '{print $1}')"
  [ "$rc" = "3" ] || ok=0
  [ "$before" = "$after" ] || ok=0
  token UNSUPPORTED_MANUAL "$ok"
}

# --- fixture 9: path selectors freeze against --ref, not HEAD ----------------
run_path_ref() {
  local d="$WORK/pathref" issue=9108 c_before c_add c_fix out rc before after file
  git_repo "$d"
  commit_base "$d"
  c_before="$(git -C "$d" rev-parse HEAD)"
  printf 'echo path\n' > "$d/scripts/path-$issue.sh"
  git -C "$d" add scripts/path-$issue.sh >/dev/null 2>&1
  git -C "$d" commit -qm "chore: add path fixture"
  c_add="$(git -C "$d" rev-parse HEAD)"
  c_fix="$(commit_file "$d" "fix(issue-$issue): fix" "fix")"
  write_prov "$d" "$issue" R1.txt "$c_fix"
  write_prov "$d" "$issue" R2.txt "$c_fix"
  file="$d/scripts/verify-$issue.sh"
  cat > "$file" <<EOF
#!/usr/bin/env bash
set -uo pipefail
ISSUE=$issue
legacy_commit="\$(git log --reverse --format=%H -- scripts/path-$issue.sh | head -1)"
echo "\$legacy_commit"
EOF
  chmod +x "$file"
  write_allowlist "$d" "scripts/verify-$issue.sh"
  local ok=1
  # --ref before the path existed: path must be unresolved (--ref is a revision,
  # not a pathspec after --), marked manual, and --apply must not rewrite.
  out="$(bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref "$c_before" --list 2>&1)"
  rc=$?
  [ "$rc" = "0" ] || ok=0
  printf '%s\n' "$out" | grep -q "UNSUPPORTED_SHAPE scripts/verify-$issue.sh reason=path_unresolved" || ok=0
  before="$(sha256sum "$file" | awk '{print $1}')"
  bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref "$c_before" --apply >/dev/null 2>&1
  rc=$?
  after="$(sha256sum "$file" | awk '{print $1}')"
  [ "$rc" = "3" ] || ok=0
  [ "$before" = "$after" ] || ok=0
  # --ref after the path add: pins the commit selected on --ref.
  bash "$TOOL" --root "$d" --allowlist "$d/scripts/evidence-pins-allowlist.txt" --ref "$c_fix" --apply >/dev/null 2>&1
  rc=$?
  [ "$rc" = "0" ] || ok=0
  grep -qF "FIX_COMMIT_PIN=\"$c_fix\"" "$file" || ok=0
  grep -qF "LEGACY_COMMIT_PIN=\"$c_add\"" "$file" || ok=0
  grep -qF 'legacy_commit="${legacy_commit:-$LEGACY_COMMIT_PIN}"' "$file" || ok=0
  if grep -Eq 'git log.*(--grep=|--format=%H -- )' "$file"; then ok=0; fi
  token PATH_REF "$ok"
}

run_tie_ambiguous
run_no_prov_manual
run_inserts_pin
run_preserves_first
run_dry_run_no_write
run_idempotent_and_prune
run_unsupported_manual
run_path_ref

if [ "$FAILED" = "0" ]; then
  echo "RESULT: PASS"
  exit 0
fi
echo "RESULT: FAIL"
exit 1
