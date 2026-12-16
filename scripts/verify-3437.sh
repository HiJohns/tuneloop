#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3437.sh — evidence runner for #3437
#   [Sub-task of #3436] 收敛 evidence runner 历史反推 pin — B01/14（15 个 runner）
#   + 吸收 #3481（verify-3481.sh）
#
# 用法：bash scripts/verify-3437.sh <r1|r2|r3|r4|r5|r6>
#   r1  docs/evidence/3437/R1-guard-scan.txt     仓库级守卫 + ratchet 清单计数
#   r2  docs/evidence/3437/R2-pin-baseline.txt   16 个 pin ↔ 历史证据基线
#   r3  docs/evidence/3437/R3-pin-wiring.txt     pin 接线 + 残余反推清零
#   r4  docs/evidence/3437/R4-bash-n.txt         17 个脚本 bash -n 语法检查
#   r5  docs/evidence/3437/R5-scope-diff.txt     改动面守恒（verify-*.sh + allowlist）
#   r6  docs/evidence/3437/R6-no-product-diff.txt 零产品改动
#
# 约定：
#   * 全静态、无重命令（不跑 go build/test/npm；本单零产品改动）。
#   * 首行 provenance（verify_lib_provenance），末行 RESULT（verify_lib_finish 对账）。
#   * 16 个路径与 pin 以冻结常量表 SCOPE 写在脚本内，禁止用 git log 反推 scope。
#   * token 唯一来源是计划 ## Evidence Contract；本脚本只计算取值。
# =============================================================================
set -uo pipefail

usage() {
  sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *) usage ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3437
PLAN="$REPO/docs/evidence/$ISSUE/plan.md"
OUT_DIR="$REPO/docs/evidence/$ISSUE"
ALLOWLIST_FILE="$REPO/scripts/evidence-pins-allowlist.txt"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# 冻结常量表：<path>|<pin>（16 个 runner，逐字来自 Accepted Plan pin 表）。
SCOPE=(
  "scripts/verify-2257.sh|76c7d1a81acaf535130f27c02b71dee49caeee96"
  "scripts/verify-2344-hygiene.sh|d49c0944064f1c8bfb6cbdca500999e78a62b499"
  "scripts/verify-2349-hygiene.sh|44fba3f6c4305bab838a0d767ee7f6acace63f92"
  "scripts/verify-2454.sh|4494a64ba90f5f7df06256b8f63ab5d08b65864c"
  "scripts/verify-2455.sh|f66d3beaf1856b885fc345b4aa5ff80b51187aa0"
  "scripts/verify-2457.sh|0a256c8dd0f69cd109dd3ba020a5f049f962c816"
  "scripts/verify-2459.sh|d59c220ad4a0f356aa0e7f5eda1e156c193c710a"
  "scripts/verify-2470.sh|ceea4038e3f2c85f2df7196ceed9d210721836f9"
  "scripts/verify-2475.sh|b4f2b3c33e07c6d71a00c9b493efe80bc9ddc2ab"
  "scripts/verify-2477.sh|1f1513e5073bc59360f1fddc181efa8290fc97e0"
  "scripts/verify-2478.sh|3959f40eb6583d935604f8b7f5901ce39497d021"
  "scripts/verify-2479.sh|ddd45358060d6e403dccb83596e07a38cf3b1475"
  "scripts/verify-2480.sh|c931502a0152238d6f5a70c4a0a310dda8410db0"
  "scripts/verify-2482.sh|719e649291800235e48194c8ef10ad0420a3c70a"
  "scripts/verify-2483.sh|c58d75df6249d562023296fd8f52f436369e5669"
  "scripts/verify-3481.sh|d7a55d3b84731c41c2467b385eb5d65fe31b7052"
)

SELF_PATH="scripts/verify-3437.sh"
FAILED=0

emit() { # emit NAME=VALUE
  verify_lib_emit "$1" || FAILED=1
}

want() { # want NAME expected actual
  local name="$1" expected="$2" actual="$3"
  if [ "$actual" = "$expected" ]; then
    emit "${name}=${actual}"
  else
    echo "WANT_FAIL:${name} expected=${expected} actual=${actual}"
    verify_lib_emit "${name}=${actual}" || true
    FAILED=1
  fi
}

in_scope_path() { # <path>
  local target="$1" entry
  for entry in "${SCOPE[@]}"; do
    [ "${entry%%|*}" = "$target" ] && return 0
  done
  return 1
}

run_r1() {
  local guard_out guard_rc v old_file old_hits cur_hits removed pre_baseline allowlisted baseline derive stale growth scope_allowed entry path

  guard_out="$(bash "$REPO/scripts/check-evidence-pins.sh" 2>&1)"
  guard_rc=$?
  if ! printf '%s\n' "$guard_out" | grep -qxF 'RESULT: PASS'; then
    echo "GUARD_FAIL: result line missing or not PASS (rc=$guard_rc)"
    FAILED=1
  fi
  echo "GUARD_RC=$guard_rc"
  echo "GUARD_RESULT=$([ "$guard_rc" = "0" ] && echo PASS || echo FAIL)"

  g() { printf '%s\n' "$guard_out" | sed -n "s/^$1=//p" | head -1; }
  allowlisted="$(g ALLOWLISTED)"
  baseline="$(g ALLOWLIST_BASELINE)"
  derive="$(g DERIVE_VIOLATIONS)"
  stale="$(g ALLOWLIST_STALE)"
  growth="$(g ALLOWLIST_GROWTH)"

  scope_allowed=0
  for entry in "${SCOPE[@]}"; do
    path="${entry%%|*}"
    if grep -qxF "$path" "$ALLOWLIST_FILE" 2>/dev/null; then
      scope_allowed=$((scope_allowed + 1))
    fi
  done

  old_file="$(mktemp "$REPO/tmp/verify-3437-allowlist.XXXXXX")" || exit 2
  if ! git show origin/develop:scripts/evidence-pins-allowlist.txt > "$old_file" 2>/dev/null; then
    echo "ERROR: cannot read origin/develop:scripts/evidence-pins-allowlist.txt" >&2
    exit 2
  fi
  old_hits=0
  cur_hits=0
  for entry in "${SCOPE[@]}"; do
    path="${entry%%|*}"
    grep -qxF "$path" "$old_file" 2>/dev/null && old_hits=$((old_hits + 1))
    grep -qxF "$path" "$ALLOWLIST_FILE" 2>/dev/null && cur_hits=$((cur_hits + 1))
  done
  removed=$((old_hits - cur_hits))
  pre_baseline="$(sed -n 's/^#[[:space:]]*baseline_count:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$old_file" | head -1)"
  rm -f "$old_file"
  echo "BASELINE_PRE=${pre_baseline:-unknown}"
  echo "SCOPE_ALLOWLIST_HITS_PRE=$old_hits"
  echo "SCOPE_ALLOWLIST_HITS_CUR=$cur_hits"

  want ALLOWLISTED 193 "$allowlisted"
  want ALLOWLIST_BASELINE 193 "$baseline"
  want ALLOWLIST_REMOVED 15 "$removed"
  want SCOPE_PATHS_ALLOWLISTED 0 "$scope_allowed"
  want DERIVE_VIOLATIONS 0 "$derive"
  want ALLOWLIST_STALE 0 "$stale"
  want ALLOWLIST_GROWTH 0 "$growth"
}

run_r2() {
  local entry path file pin_line pin issue baseline match resolvable ancestor subject_ok subj
  local total=0 match_n=0 resolvable_n=0 ancestor_n=0 subject_n=0
  local seen=()
  local mode_ambiguous=0

  for entry in "${SCOPE[@]}"; do
    path="${entry%%|*}"
    file="$REPO/$path"
    total=$((total + 1))

    pin_line="$(grep -E '^(FIX_COMMIT_PIN|FIX_FIRST_PIN)="[0-9a-f]{40}"$' "$file" 2>/dev/null | head -1 || true)"
    pin="$(printf '%s\n' "$pin_line" | sed -E 's/^[A-Z_]+="([0-9a-f]{40})"$/\1/')"
    issue="$(basename "$path" | sed -n 's/^verify-\([0-9][0-9]*\).*/\1/p')"

    baseline=""
    if [ "$issue" = "2344" ]; then
      baseline="$(head -1 "$REPO/docs/evidence/2344/R5-hygiene.txt" 2>/dev/null \
        | grep -oE 'commit=[0-9a-f]{40}' | head -1 | sed 's/^commit=//')"
    elif [ "$issue" = "2349" ]; then
      baseline="$(awk '/^BASE [0-9a-f]{40}\^/ { line=$0; sub(/^BASE /, "", line); sub(/\^$/, "", line); print line; exit }' \
        "$REPO/docs/evidence/2349/R3-hygiene.txt" 2>/dev/null)"
    else
      local prov
      prov="$(grep -rhoE '^# build=[^ ]+ # commit=[0-9a-f]{40}' "$REPO/docs/evidence/$issue" 2>/dev/null \
        | sed 's/.*commit=//' | sort | uniq -c | sort -rn || true)"
      baseline="$(printf '%s\n' "$prov" | awk 'NR==1 { print $2 }')"
      local top_n second_n
      top_n="$(printf '%s\n' "$prov" | awk 'NR==1 { print $1 }')"
      second_n="$(printf '%s\n' "$prov" | awk 'NR==2 { print $1 }')"
      if [ -n "$second_n" ] && [ "$second_n" = "$top_n" ]; then
        mode_ambiguous=$((mode_ambiguous + 1))
      fi
    fi

    if [ -n "$pin" ] && [ "$pin" = "$baseline" ]; then match=1; else match=0; fi
    match_n=$((match_n + match))

    resolvable=0
    if printf '%s\n' "$pin" | grep -qE '^[0-9a-f]{40}$' \
      && git -C "$REPO" rev-parse --verify "${pin}^{commit}" >/dev/null 2>&1; then
      resolvable=1
    fi
    resolvable_n=$((resolvable_n + resolvable))

    ancestor=0
    if [ "$resolvable" = "1" ] && git -C "$REPO" merge-base --is-ancestor "$pin" HEAD >/dev/null 2>&1; then
      ancestor=1
    fi
    ancestor_n=$((ancestor_n + ancestor))

    subject_ok=0
    if [ "$resolvable" = "1" ]; then
      subj="$(git -C "$REPO" log -1 --format=%s "$pin" 2>/dev/null || true)"
      if printf '%s' "$subj" | grep -Eq "(^|[^0-9])${issue}([^0-9]|$)"; then
        subject_ok=1
      fi
    fi
    subject_n=$((subject_n + subject_ok))

    [ -n "$pin" ] && seen+=("$pin")
    echo "PIN_CHECK:${path} issue=${issue} match=${match} resolvable=${resolvable} ancestor=${ancestor} subject_ok=${subject_ok}"
  done

  local unique_n
  unique_n="$(printf '%s\n' "${seen[@]}" | grep -E '^[0-9a-f]{40}$' | sort -u | wc -l | tr -d ' ')"

  echo "BASELINE_AMBIGUOUS=$mode_ambiguous"
  want PIN_TOTAL 16 "$total"
  want BASELINE_MATCH 16 "$match_n"
  want PIN_RESOLVABLE 16 "$resolvable_n"
  want PIN_ANCESTOR 16 "$ancestor_n"
  want PIN_SUBJECT_OWN_ISSUE 16 "$subject_n"
  want PIN_UNIQUE 16 "$unique_n"
}

run_r3() {
  local entry path file defined consumed selfcheck derive_count
  local defined_n=0 consumed_n=0 selfcheck_n=0 derive_total=0

  for entry in "${SCOPE[@]}"; do
    path="${entry%%|*}"
    file="$REPO/$path"
    defined=0
    consumed=0
    selfcheck=0

    if grep -Eq '^[[:space:]]*(FIX_COMMIT_PIN|FIX_FIRST_PIN)="[0-9a-f]{40}"' "$file" 2>/dev/null; then
      defined=1
    fi
    if grep -Fq 'FIX_SHA="${FIX_SHA:-$FIX_COMMIT_PIN}"' "$file" 2>/dev/null \
      || grep -Fq 'COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"' "$file" 2>/dev/null \
      || grep -Fq 'FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"' "$file" 2>/dev/null \
      || grep -Fq 'BASE="${FIX_FIRST_PIN}^"' "$file" 2>/dev/null; then
      consumed=1
    fi
    if grep -Eq 'git rev-parse --verify "\$\{(FIX_SHA|COMMIT|FIX_REF|FIX_FIRST_PIN)\}\^\{commit\}"' "$file" 2>/dev/null; then
      selfcheck=1
    fi

    derive_count="$(awk '
      function trim(s) { sub(/^[ \t]+/, "", s); return s }
      BEGIN {
        g = "git lo" "g"
        p1 = "--gr" "ep="
        p2 = "--forma" "t=%H -- "
      }
      {
        t = trim($0)
        if (t ~ /^#/) next
        if (index($0, g) > 0 && (index($0, p1) > 0 || index($0, p2) > 0)) n++
      }
      END { print n + 0 }
    ' "$file")"

    defined_n=$((defined_n + defined))
    consumed_n=$((consumed_n + consumed))
    selfcheck_n=$((selfcheck_n + selfcheck))
    derive_total=$((derive_total + derive_count))
    echo "WIRING_CHECK:${path} defined=${defined} consumed=${consumed} selfcheck=${selfcheck} derive=${derive_count}"
  done

  want PIN_CONST_DEFINED 16 "$defined_n"
  want PIN_CONSUMED 16 "$consumed_n"
  want VERIFY_SELF_CHECK 16 "$selfcheck_n"
  want DERIVE_LINES_IN_SCOPE 0 "$derive_total"
}

run_r4() {
  local entry path total=0 fails=0
  for entry in "${SCOPE[@]}"; do
    path="${entry%%|*}"
    total=$((total + 1))
    if bash -n "$REPO/$path" 2>/dev/null; then
      echo "BASH_N_OK:$path"
    else
      echo "BASH_N_ERR:$path"
      fails=$((fails + 1))
    fi
  done
  total=$((total + 1))
  if bash -n "$REPO/$SELF_PATH" 2>/dev/null; then
    echo "BASH_N_OK:$SELF_PATH"
  else
    echo "BASH_N_ERR:$SELF_PATH"
    fails=$((fails + 1))
  fi

  want BASH_N_TOTAL 17 "$total"
  want BASH_N_FAIL 0 "$fails"
}

run_r5() {
  local changed f scope_changed=0 out_of_scope=0 allow_changed=0
  changed="$(git -C "$REPO" diff --name-only origin/develop -- 'scripts/verify-*.sh' 2>/dev/null || true)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    echo "RUNNER_CHANGED:$f"
    if [ "$f" = "$SELF_PATH" ]; then
      continue
    fi
    if in_scope_path "$f"; then
      scope_changed=$((scope_changed + 1))
    else
      out_of_scope=$((out_of_scope + 1))
    fi
  done <<< "$changed"

  if [ -n "$(git -C "$REPO" diff --name-only origin/develop -- scripts/evidence-pins-allowlist.txt 2>/dev/null || true)" ]; then
    allow_changed=1
  fi

  want SCOPE_RUNNERS_CHANGED 16 "$scope_changed"
  want OUT_OF_SCOPE_RUNNERS_CHANGED 0 "$out_of_scope"
  want ALLOWLIST_CHANGED 1 "$allow_changed"
}

run_r6() {
  local changed count=0 f
  changed="$(git -C "$REPO" diff --name-only origin/develop -- backend frontend-pc frontend-mobile docs/spec 2>/dev/null || true)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    echo "PRODUCT_CHANGED:$f"
    count=$((count + 1))
  done <<< "$changed"

  want PRODUCT_DIFF_FILES 0 "$count"
}

# ---- contract: provenance must be the FIRST output line ----------------------
if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance unavailable" >&2
  exit 2
fi

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
esac

# ---- contract: reconcile rows + RESULT must be the LAST line ----------------
FIN_OUT="$(verify_lib_finish "$ISSUE" --plan "$PLAN")"
FRC=$?
if [ "$FAILED" != "0" ]; then
  if [ "$FRC" = "0" ]; then
    FIN_OUT="$(printf '%s\n' "$FIN_OUT" | sed '$s/^RESULT: PASS$/RESULT: FAIL/')"
    FRC=1
  fi
fi
printf '%s\n' "$FIN_OUT"
exit "$FRC"
