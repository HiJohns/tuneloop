#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3436.sh — evidence runner for #3436
#   [Follow-up] evidence runner 运行时反推 fix commit 收敛（单批一次清零）
#
# 用法：bash scripts/verify-3436.sh <r1|r2|r3|r4|r5|r6|r7>
#   r1  docs/evidence/3436/R1-guard-zero.txt        守卫五项全零 + allowlist 清空 + 反推命中 1 文件
#   r2  docs/evidence/3436/R2-pin-baseline.txt      198 个 pin ↔ provenance 众数/人工依据
#   r3  docs/evidence/3436/R3-pin-wiring.txt        pin 消费 + 自检 + 残余反推清零
#   r4  docs/evidence/3436/R4-tool-selftest.txt     pin 工具 8 个可证伪 fixture
#   r5  docs/evidence/3436/R5-bash-n.txt            201 个脚本 bash -n
#   r6  docs/evidence/3436/R6-token-invariance.txt  范围/断言守恒 + 零产品改动
#   r7  docs/evidence/3436/R7-drift-manual.txt      两例漂移 + 人工清单 2552 确认
#
# 约定：
#   * 全静态、无重命令（不跑 go/npm/pre-ready；零产品改动）。
#   * 首行 provenance（verify_lib_provenance），末行 RESULT（verify_lib_finish 对账）。
#   * 198 个 scope 路径冻结在脚本内，禁止由仓库状态反推 scope。
#   * token 唯一来源是计划 ## Evidence Contract；本脚本只计算取值。
# =============================================================================
set -uo pipefail

usage() {
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *) usage ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3436
PLAN="$REPO/docs/evidence/$ISSUE/plan.md"
OUT_DIR="$REPO/docs/evidence/$ISSUE"
ALLOWLIST_FILE="$REPO/scripts/evidence-pins-allowlist.txt"
SELF_PATH="scripts/verify-3436.sh"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# 冻结 scope 表（198 个 runner = origin/develop allowlist 193 + 5 个 plan_gap 扩展）。
SCOPE=(
  "scripts/verify-2484.sh"
  "scripts/verify-2485.sh"
  "scripts/verify-2488.sh"
  "scripts/verify-2489.sh"
  "scripts/verify-2490.sh"
  "scripts/verify-2497.sh"
  "scripts/verify-2502.sh"
  "scripts/verify-2504.sh"
  "scripts/verify-2510.sh"
  "scripts/verify-2511.sh"
  "scripts/verify-2512.sh"
  "scripts/verify-2515.sh"
  "scripts/verify-2518.sh"
  "scripts/verify-2519.sh"
  "scripts/verify-2526.sh"
  "scripts/verify-2529.sh"
  "scripts/verify-2532.sh"
  "scripts/verify-2537.sh"
  "scripts/verify-2538.sh"
  "scripts/verify-2540.sh"
  "scripts/verify-2542.sh"
  "scripts/verify-2552.sh"
  "scripts/verify-2560.sh"
  "scripts/verify-2563.sh"
  "scripts/verify-2565.sh"
  "scripts/verify-2567.sh"
  "scripts/verify-2575.sh"
  "scripts/verify-2576.sh"
  "scripts/verify-2577.sh"
  "scripts/verify-2578.sh"
  "scripts/verify-2579.sh"
  "scripts/verify-2581.sh"
  "scripts/verify-2586.sh"
  "scripts/verify-2587.sh"
  "scripts/verify-2590.sh"
  "scripts/verify-2591.sh"
  "scripts/verify-2592.sh"
  "scripts/verify-2597.sh"
  "scripts/verify-2598.sh"
  "scripts/verify-2601.sh"
  "scripts/verify-2603.sh"
  "scripts/verify-2604.sh"
  "scripts/verify-2605.sh"
  "scripts/verify-2608.sh"
  "scripts/verify-2609.sh"
  "scripts/verify-2612.sh"
  "scripts/verify-2615.sh"
  "scripts/verify-2616.sh"
  "scripts/verify-2620.sh"
  "scripts/verify-2621.sh"
  "scripts/verify-2626.sh"
  "scripts/verify-2634.sh"
  "scripts/verify-2639.sh"
  "scripts/verify-2643.sh"
  "scripts/verify-2647.sh"
  "scripts/verify-2649.sh"
  "scripts/verify-2653.sh"
  "scripts/verify-2657.sh"
  "scripts/verify-2660.sh"
  "scripts/verify-2667.sh"
  "scripts/verify-2671.sh"
  "scripts/verify-2674.sh"
  "scripts/verify-2677.sh"
  "scripts/verify-2679.sh"
  "scripts/verify-2680.sh"
  "scripts/verify-2683.sh"
  "scripts/verify-2686.sh"
  "scripts/verify-2687.sh"
  "scripts/verify-2690.sh"
  "scripts/verify-2700.sh"
  "scripts/verify-2702.sh"
  "scripts/verify-2703.sh"
  "scripts/verify-2706.sh"
  "scripts/verify-2707.sh"
  "scripts/verify-2708.sh"
  "scripts/verify-2710.sh"
  "scripts/verify-2711.sh"
  "scripts/verify-2720.sh"
  "scripts/verify-2729.sh"
  "scripts/verify-2732.sh"
  "scripts/verify-2733.sh"
  "scripts/verify-2734.sh"
  "scripts/verify-2735.sh"
  "scripts/verify-2743.sh"
  "scripts/verify-2747.sh"
  "scripts/verify-2755.sh"
  "scripts/verify-2763.sh"
  "scripts/verify-2764.sh"
  "scripts/verify-2765.sh"
  "scripts/verify-2766.sh"
  "scripts/verify-2767.sh"
  "scripts/verify-2769.sh"
  "scripts/verify-2771.sh"
  "scripts/verify-2773.sh"
  "scripts/verify-2774.sh"
  "scripts/verify-2776.sh"
  "scripts/verify-2777.sh"
  "scripts/verify-2780.sh"
  "scripts/verify-2788.sh"
  "scripts/verify-2794.sh"
  "scripts/verify-2799.sh"
  "scripts/verify-2800.sh"
  "scripts/verify-2801.sh"
  "scripts/verify-2815.sh"
  "scripts/verify-2816.sh"
  "scripts/verify-2819.sh"
  "scripts/verify-2827.sh"
  "scripts/verify-2837.sh"
  "scripts/verify-2839.sh"
  "scripts/verify-2841.sh"
  "scripts/verify-2842.sh"
  "scripts/verify-2849.sh"
  "scripts/verify-2852.sh"
  "scripts/verify-2866.sh"
  "scripts/verify-2878.sh"
  "scripts/verify-2879.sh"
  "scripts/verify-2880.sh"
  "scripts/verify-2881.sh"
  "scripts/verify-2882.sh"
  "scripts/verify-2883.sh"
  "scripts/verify-2918.sh"
  "scripts/verify-2934.sh"
  "scripts/verify-2940.sh"
  "scripts/verify-2956.sh"
  "scripts/verify-2958.sh"
  "scripts/verify-2962.sh"
  "scripts/verify-2963.sh"
  "scripts/verify-2964.sh"
  "scripts/verify-2967.sh"
  "scripts/verify-2971.sh"
  "scripts/verify-2979.sh"
  "scripts/verify-2980.sh"
  "scripts/verify-2992.sh"
  "scripts/verify-2993.sh"
  "scripts/verify-2995.sh"
  "scripts/verify-2998.sh"
  "scripts/verify-3004.sh"
  "scripts/verify-3006.sh"
  "scripts/verify-3028.sh"
  "scripts/verify-3030.sh"
  "scripts/verify-3031.sh"
  "scripts/verify-3042.sh"
  "scripts/verify-3047.sh"
  "scripts/verify-3048.sh"
  "scripts/verify-3056.sh"
  "scripts/verify-3059.sh"
  "scripts/verify-3061.sh"
  "scripts/verify-3065.sh"
  "scripts/verify-3071.sh"
  "scripts/verify-3072.sh"
  "scripts/verify-3073.sh"
  "scripts/verify-3080.sh"
  "scripts/verify-3081.sh"
  "scripts/verify-3084.sh"
  "scripts/verify-3087.sh"
  "scripts/verify-3089.sh"
  "scripts/verify-3090.sh"
  "scripts/verify-3091.sh"
  "scripts/verify-3092.sh"
  "scripts/verify-3093.sh"
  "scripts/verify-3105.sh"
  "scripts/verify-3108.sh"
  "scripts/verify-3109.sh"
  "scripts/verify-3110.sh"
  "scripts/verify-3111.sh"
  "scripts/verify-3121.sh"
  "scripts/verify-3123.sh"
  "scripts/verify-3125.sh"
  "scripts/verify-3126.sh"
  "scripts/verify-3132.sh"
  "scripts/verify-3157.sh"
  "scripts/verify-3181.sh"
  "scripts/verify-3195.sh"
  "scripts/verify-3201.sh"
  "scripts/verify-3202.sh"
  "scripts/verify-3204.sh"
  "scripts/verify-3212.sh"
  "scripts/verify-3222.sh"
  "scripts/verify-3241.sh"
  "scripts/verify-3244.sh"
  "scripts/verify-3245.sh"
  "scripts/verify-3255.sh"
  "scripts/verify-3257.sh"
  "scripts/verify-3260.sh"
  "scripts/verify-3266.sh"
  "scripts/verify-3267.sh"
  "scripts/verify-3276.sh"
  "scripts/verify-3298.sh"
  "scripts/verify-3305.sh"
  "scripts/verify-3339.sh"
  "scripts/verify-3340.sh"
  "scripts/verify-3372.sh"
  "scripts/verify-3378.sh"
  "scripts/verify-3397.sh"
  "scripts/verify-3423.sh"
  "scripts/verify-3492.sh"
  "scripts/verify-3519.sh"
  "scripts/verify-3528.sh"
)

FAILED=0

emit() { # emit TOKEN=VALUE
  verify_lib_emit "$1" || FAILED=1
}

want() { # want NAME expected actual
  local name="$1" expected="$2" actual="${3:-}"
  if [ "$actual" = "$expected" ]; then
    emit "${name}=${actual}"
  else
    echo "WANT_FAIL:${name} expected=${expected} actual=${actual:-<empty>}"
    verify_lib_emit "${name}=0" || true
    FAILED=1
  fi
}

tok() { # tok <transcript> NAME — last NAME=<int> value
  printf '%s\n' "$1" | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" | tail -1 | sed -E "s/.*$2=//"
}

in_scope() { # <path>
  local target="$1" p
  for p in "${SCOPE[@]}"; do
    [ "$p" = "$target" ] && return 0
  done
  return 1
}

issue_of() { # <path> -> issue number
  basename "$1" | sed -n 's/^verify-\([0-9][0-9]*\).*/\1/p'
}

prov_counts() { # <issue> -> "<count> <sha>" lines (desc count)
  local dir="$REPO/docs/evidence/$1"
  [ -d "$dir" ] || return 0
  grep -rhoE '^# build=[^ ]+ # commit=[0-9a-f]{40}' "$dir" 2>/dev/null \
    | sed 's/.*commit=//' | sort | uniq -c | sort -rn || true
}

derive_lines() { # <file> -> count non-comment derive lines (pattern split)
  awk '
    function trim(s) { sub(/^[ \t]+/, "", s); return s }
    BEGIN { g = "git lo" "g"; p1 = "--gr" "ep="; p2 = "--forma" "t=%H -- " }
    {
      t = trim($0)
      if (t ~ /^#/) next
      if (index($0, g) > 0 && (index($0, p1) > 0 || index($0, p2) > 0)) n++
    }
    END { print n + 0 }
  ' "$1"
}

derive_file_counts() { # <file> -> "<total> <nonexempt>"
  awk '
    function trim(s) { sub(/^[ \t]+/, "", s); return s }
    function marker(s) { return (s ~ /# hist-derive:allow reason=[A-Za-z0-9._-]+/) }
    BEGIN { g = "git lo" "g"; p1 = "--gr" "ep="; p2 = "--forma" "t=%H -- "; total = 0; ne = 0; prev = "" }
    {
      t = trim($0)
      if (!(t ~ /^#/) && index($0, g) > 0 && (index($0, p1) > 0 || index($0, p2) > 0)) {
        total++
        if (!marker($0) && !marker(prev)) ne++
      }
      prev = $0
    }
    END { print total " " ne }
  ' "$1"
}

allowlist_runner_lines() {
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$ALLOWLIST_FILE" | grep -vE '^(#|$)' | wc -l | tr -d ' '
}

run_r1() {
  local guard_out guard_rc guard_pass=1 g
  guard_out="$(bash "$REPO/scripts/check-evidence-pins.sh" 2>&1)"
  guard_rc=$?
  if [ "$guard_rc" != "0" ] || ! printf '%s\n' "$guard_out" | grep -qxF 'RESULT: PASS'; then
    guard_pass=0
    FAILED=1
  fi
  g() { printf '%s\n' "$guard_out" | sed -n "s/^$1=//p" | head -1; }

  local runner_lines derive_files=0 exempt_files=0 f total ne
  runner_lines="$(allowlist_runner_lines)"
  shopt -s nullglob
  for f in "$REPO"/scripts/verify-*.sh; do
    total=0
    ne=0
    read -r total ne < <(derive_file_counts "$f")
    if [ "${total:-0}" -gt 0 ]; then
      derive_files=$((derive_files + 1))
      if [ "${ne:-0}" -eq 0 ]; then
        exempt_files=$((exempt_files + 1))
      fi
    fi
  done
  shopt -u nullglob

  echo "GUARD_RC=$guard_rc"
  echo "GUARD_DERIVE_FILES=$derive_files"
  echo "GUARD_EXEMPT_FILES=$exempt_files"
  want GUARD_PASS 1 "$guard_pass"
  want ALLOWLISTED 0 "$(g ALLOWLISTED)"
  want ALLOWLIST_BASELINE 0 "$(g ALLOWLIST_BASELINE)"
  want DERIVE_VIOLATIONS 0 "$(g DERIVE_VIOLATIONS)"
  want ALLOWLIST_STALE 0 "$(g ALLOWLIST_STALE)"
  want ALLOWLIST_GROWTH 0 "$(g ALLOWLIST_GROWTH)"
  want BASELINE_MISMATCH 0 "$(g BASELINE_MISMATCH)"
  want PIN_UNRESOLVED 0 "$(g PIN_UNRESOLVED)"
  want ALLOWLIST_RUNNER_LINES 0 "$runner_lines"
  want DERIVE_FILES_WORKTREE 1 "$derive_files"
  want DERIVE_EXEMPT_FILES 1 "$exempt_files"
}

run_r2() {
  local path file issue pin prov top_sha top_n second_n distinct
  local total=0 defined=0 match=0 resolvable=0 ancestor=0
  local manual_recorded=0 src_prov=0 src_manual=0 multi=0 ambiguous=0 extra_bad=0
  local manual_pin="b31e7815d5f9372fcba580e5255ad2fba39df144"

  for path in "${SCOPE[@]}"; do
    file="$REPO/$path"
    total=$((total + 1))
    issue="$(issue_of "$path")"
    if grep -Eq '^[[:space:]]*FIX_COMMIT_PIN="[0-9a-f]{40}"' "$file" 2>/dev/null; then
      defined=$((defined + 1))
    fi
    pin="$(sed -n 's/^[[:space:]]*FIX_COMMIT_PIN="\([0-9a-f]\{40\}\)".*/\1/p' "$file" 2>/dev/null | head -1)"

    prov="$(prov_counts "$issue")"
    if [ -z "$prov" ]; then
      src_manual=$((src_manual + 1))
      if [ "$issue" = "2552" ]; then
        local ok=1
        [ "$pin" = "$manual_pin" ] || ok=0
        [ "$(grep -lE '^# build=1\.0\.b31e7815d # commit=b31e7815d # dirty=false' "$REPO"/docs/evidence/2552/R*.txt 2>/dev/null | wc -l | tr -d ' ')" = "7" ] || ok=0
        grep -qF "$manual_pin" "$REPO/docs/evidence/2552/evidence.json" 2>/dev/null || ok=0
        grep -qF "$manual_pin" "$REPO/docs/evidence/2552/pre-ready-2552.json" 2>/dev/null || ok=0
        if [ "$ok" = "1" ]; then
          manual_recorded=1
          match=$((match + 1))
        fi
      fi
    else
      top_n="$(printf '%s\n' "$prov" | awk 'NR==1 {print $1}')"
      top_sha="$(printf '%s\n' "$prov" | awk 'NR==1 {print $2}')"
      second_n="$(printf '%s\n' "$prov" | awk 'NR==2 {print $1}')"
      distinct="$(printf '%s\n' "$prov" | awk 'NF {print $2}' | sort -u | wc -l | tr -d ' ')"
      if [ -n "$second_n" ] && [ "$second_n" = "$top_n" ]; then
        ambiguous=$((ambiguous + 1))
      else
        src_prov=$((src_prov + 1))
        if [ "$pin" = "$top_sha" ]; then
          match=$((match + 1))
        fi
        if [ "${distinct:-0}" -gt 1 ]; then
          multi=$((multi + 1))
        fi
      fi
    fi

    local is_res=0
    if printf '%s\n' "$pin" | grep -qE '^[0-9a-f]{40}$' \
      && git -C "$REPO" rev-parse --verify "${pin}^{commit}" >/dev/null 2>&1; then
      is_res=1
      resolvable=$((resolvable + 1))
    fi
    if [ "$is_res" = "1" ] && git -C "$REPO" merge-base --is-ancestor "$pin" HEAD >/dev/null 2>&1; then
      ancestor=$((ancestor + 1))
    fi

    local ep_line ep_sha ep_name
    while IFS= read -r ep_line; do
      [ -n "$ep_line" ] || continue
      ep_name="$(printf '%s\n' "$ep_line" | sed -n 's/^[[:space:]]*\([A-Z][A-Z0-9_]*_PIN\)=.*/\1/p')"
      [ "$ep_name" = "FIX_COMMIT_PIN" ] && continue
      ep_sha="$(printf '%s\n' "$ep_line" | sed -n 's/^[[:space:]]*[A-Z][A-Z0-9_]*_PIN="\([0-9a-f]\{40\}\)".*/\1/p')"
      if [ -z "$ep_sha" ] \
        || ! git -C "$REPO" rev-parse --verify "${ep_sha}^{commit}" >/dev/null 2>&1 \
        || ! git -C "$REPO" merge-base --is-ancestor "$ep_sha" HEAD >/dev/null 2>&1; then
        extra_bad=1
      fi
    done < <(grep -E '^[[:space:]]*[A-Z][A-Z0-9_]*_PIN="[0-9a-f]{40}"' "$file" 2>/dev/null || true)
  done

  local extra_ok=1
  if [ "$extra_bad" != "0" ]; then extra_ok=0; fi

  echo "BASELINE_AMBIGUOUS_TIED=$ambiguous"
  want SCOPE_TOTAL 198 "$total"
  want PIN_CONST_DEFINED 198 "$defined"
  want BASELINE_MATCH 198 "$match"
  want PIN_RESOLVABLE 198 "$resolvable"
  want PIN_ANCESTOR 198 "$ancestor"
  want MANUAL_PIN_BASIS_RECORDED 1 "$manual_recorded"
  want BASELINE_SOURCE_PROVENANCE 197 "$src_prov"
  want BASELINE_SOURCE_MANUAL 1 "$src_manual"
  want MULTI_PROVENANCE_MODE_UNIQUE 8 "$multi"
  want AMBIGUOUS_TIED 0 "$ambiguous"
  want EXTRA_PIN_CONSTANTS_RESOLVABLE 1 "$extra_ok"
}

run_r3() {
  local path file consumed=0 selfcheck_n=0 residual=0 defined=0 d
  local total=0

  for path in "${SCOPE[@]}"; do
    file="$REPO/$path"
    total=$((total + 1))
    if grep -Eq '^[[:space:]]*FIX_COMMIT_PIN="[0-9a-f]{40}"' "$file" 2>/dev/null; then
      defined=$((defined + 1))
    fi
    if grep -Ev '^[[:space:]]*(#|$)' "$file" 2>/dev/null \
      | grep -Ev '^[[:space:]]*[A-Z][A-Z0-9_]*_PIN="[0-9a-f]{40}"' \
      | grep -Ev 'git rev-parse --verify "\$\{[A-Z][A-Z0-9_]*_PIN\}\^\{commit\}"' \
      | grep -E '\$\{?(FIX_COMMIT_PIN|FIX_FIRST_PIN|FIRST_ISSUE_PIN|LEGACY_COMMIT_PIN|FIXTURE_ADD_PIN|DOC_COMMIT_PIN)\}?' >/dev/null; then
      consumed=$((consumed + 1))
    fi
    if grep -Eq 'git rev-parse --verify "\$\{[A-Z][A-Z0-9_]*_PIN\}\^\{commit\}"' "$file" 2>/dev/null; then
      selfcheck_n=$((selfcheck_n + 1))
    fi
    d="$(derive_lines "$file")"
    residual=$((residual + d))
  done

  local runner_lines baseline_count
  runner_lines="$(allowlist_runner_lines)"
  baseline_count="$(sed -n 's/^#[[:space:]]*baseline_count:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$ALLOWLIST_FILE" | head -1)"

  local ov_ok=1 ov_file ov_default ov_override ov_expect ov_pin ov_src ov_got ov_rc
  while IFS='|' read -r ov_file ov_default ov_override ov_expect; do
    [ -n "$ov_file" ] || continue
    ov_src="$(awk '/^resolve_pinned_commit\(\) \{/{f=1} f{print} f&&/^}$/{exit}' "$REPO/$ov_file")"
    ov_pin="$(sed -n 's/^[[:space:]]*FIX_COMMIT_PIN="\([0-9a-f]\{40\}\)".*/\1/p' "$REPO/$ov_file" | head -1)"
    if [ -z "$ov_src" ] \
      || ! grep -qF 'resolve_pinned_commit "$FIX_COMMIT_PIN"' "$REPO/$ov_file" \
      || ! grep -qF 'git rev-parse --verify "${COMMIT}^{commit}"' "$REPO/$ov_file"; then
      echo "OVERRIDE_FAIL:$ov_file:wiring"
      ov_ok=0
      continue
    fi
    ov_got="$(bash -c "$ov_src
resolve_pinned_commit \"\$1\" \"\$2\" \"\$3\"" _ "$ov_pin" "$ov_default" "$ov_default" 2>/dev/null)" || { echo "OVERRIDE_FAIL:$ov_file:default_rc"; ov_ok=0; }
    if [ "$ov_got" != "$ov_pin" ]; then
      echo "OVERRIDE_FAIL:$ov_file:default got=$ov_got expected=$ov_pin"
      ov_ok=0
    fi
    ov_got="$(bash -c "$ov_src
resolve_pinned_commit \"\$1\" \"\$2\" \"\$3\"" _ "$ov_pin" "$ov_override" "$ov_default" 2>/dev/null)" || { echo "OVERRIDE_FAIL:$ov_file:override_rc"; ov_ok=0; }
    if [ "$ov_got" != "$ov_expect" ]; then
      echo "OVERRIDE_FAIL:$ov_file:override issue=$ov_override got=$ov_got expected=$ov_expect"
      ov_ok=0
    fi
    ov_rc=0
    bash -c "$ov_src
resolve_pinned_commit \"\$1\" \"\$2\" \"\$3\"" _ "$ov_pin" 999999 "$ov_default" >/dev/null 2>&1 || ov_rc=$?
    if [ "$ov_rc" != "2" ]; then
      echo "OVERRIDE_FAIL:$ov_file:missing_issue_rc=$ov_rc"
      ov_ok=0
    fi
  done <<'EOF'
scripts/verify-2771.sh|2771|3128|9608badb248484717b1a0a7645178e521b3028e9
scripts/verify-2647.sh|2647|2657|675470c1947ee8ecde0c7000592e40a3123e4349
scripts/verify-2653.sh|2653|2657|675470c1947ee8ecde0c7000592e40a3123e4349
scripts/verify-2657.sh|2657|2647|fe596aed634c3a75d156840a28f5793dfca057c4
scripts/verify-2743.sh|2743|2749|758edf060cea7eadb0377733777a83bab2863c2a
scripts/verify-2755.sh|2755|2749|758edf060cea7eadb0377733777a83bab2863c2a
scripts/verify-2766.sh|2766|2749|758edf060cea7eadb0377733777a83bab2863c2a
scripts/verify-2866.sh|2866|2749|758edf060cea7eadb0377733777a83bab2863c2a
EOF

  echo "PIN_CONST_DEFINED_R3=$defined"
  want SCOPE_TOTAL 198 "$total"
  want SEMANTIC_PIN_CONSUMED 198 "$consumed"
  want VERIFY_SELF_CHECK 198 "$selfcheck_n"
  want RESIDUAL_DERIVE_LINES_IN_SCOPE 0 "$residual"
  want ALLOWLIST_RUNNER_LINES 0 "$runner_lines"
  want ALLOWLIST_BASELINE_COUNT 0 "${baseline_count:-missing}"
  want OVERRIDE_PIN_RESOLUTION 1 "$ov_ok"
}

run_r4() {
  local out rc
  out="$(bash "$REPO/scripts/tests/test_pin_evidence_runners.sh" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '^FIXTURE_|^RESULT:' || true
  want TOOL_SELFTEST_EXIT 0 "$rc"
  local t
  for t in FIXTURE_TIE_AMBIGUOUS FIXTURE_NO_PROV_MANUAL FIXTURE_INSERTS_PIN \
           FIXTURE_PRESERVES_FIRST FIXTURE_DRY_RUN_NO_WRITE FIXTURE_IDEMPOTENT \
           FIXTURE_UNSUPPORTED_MANUAL FIXTURE_ALLOWLIST_PRUNE FIXTURE_PATH_REF; do
    want "$t" 1 "$(tok "$out" "$t")"
  done
}

run_r5() {
  local files=("${SCOPE[@]}" "scripts/pin-evidence-runners.sh" "scripts/tests/test_pin_evidence_runners.sh" "$SELF_PATH")
  local total=0 fails=0 f
  for f in "${files[@]}"; do
    total=$((total + 1))
    if bash -n "$REPO/$f" 2>/dev/null; then
      :
    else
      echo "BASH_N_ERR:$f"
      fails=$((fails + 1))
    fi
  done
  want BASH_N_TOTAL 201 "$total"
  want BASH_N_FAIL 0 "$fails"
}

run_r6() {
  local f scope_changed=0 out_scope=0 new_runner=0 product=0 assertion_changed=0
  local changed diff_lines
  changed="$(git -C "$REPO" diff --name-only origin/develop -- 'scripts/verify-*.sh' 2>/dev/null || true)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if in_scope "$f"; then
      scope_changed=$((scope_changed + 1))
      continue
    fi
    if [ "$f" = "$SELF_PATH" ]; then
      continue
    fi
    echo "OUT_OF_SCOPE:$f"
    out_scope=$((out_scope + 1))
  done <<< "$changed"

  if [ -f "$REPO/$SELF_PATH" ] && ! git -C "$REPO" cat-file -e "origin/develop:$SELF_PATH" 2>/dev/null; then
    new_runner=1
  fi

  diff_lines="$(git -C "$REPO" diff origin/develop -- "${SCOPE[@]}" 2>/dev/null | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)' || true)"
  assertion_changed="$(printf '%s\n' "$diff_lines" \
    | grep -cE '(^|[^A-Za-z0-9_])(want|token_want|expect_token|verify_lib_emit|verify_lib_result|assert_token|verify_lib_assert|ASSERT|EXPECT)([^A-Za-z0-9_]|$)' || true)"
  assertion_changed="${assertion_changed:-0}"

  product="$(git -C "$REPO" diff --name-only origin/develop -- backend frontend-pc frontend-mobile docs/spec 2>/dev/null | wc -l | tr -d ' ')"

  want SCOPE_RUNNERS_CHANGED 198 "$scope_changed"
  want OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED 0 "$out_scope"
  want NEW_RUNNER_ADDED 1 "$new_runner"
  want ASSERTION_LINES_CHANGED 0 "$assertion_changed"
  want PRODUCT_DIFF_FILES 0 "$product"
}

run_r7() {
  local p3361 p3389 leg3361 leg3389
  leg3361="85b29616bc48bcb139cfea9e4131675131546368"
  leg3389="0be2a33c36e7e4dc700ceb675e65c76968608666"
  p3361="$(sed -n 's/^[[:space:]]*FIX_COMMIT_PIN="\([0-9a-f]\{40\}\)".*/\1/p' "$REPO/scripts/verify-3361.sh" 2>/dev/null | head -1)"
  p3389="$(sed -n 's/^[[:space:]]*FIX_COMMIT_PIN="\([0-9a-f]\{40\}\)".*/\1/p' "$REPO/scripts/verify-3389.sh" 2>/dev/null | head -1)"

  subj_own() { # <sha> <issue>
    git -C "$REPO" show -s --format=%s "$1" 2>/dev/null \
      | grep -qE "(^|[^0-9])$2([^0-9]|$)"
  }

  local own3361=0 own3389=0 leg3361_bad=0 leg3389_bad=0 pair=0
  if [ -n "$p3361" ] && subj_own "$p3361" 3361; then own3361=1; fi
  if [ -n "$p3389" ] && subj_own "$p3389" 3389; then own3389=1; fi
  if [ -n "$p3361" ] && [ "$p3361" != "$leg3361" ] && [ -n "$leg3361" ] && ! subj_own "$leg3361" 3361; then leg3361_bad=1; fi
  if [ -n "$p3389" ] && [ "$p3389" != "$leg3389" ] && [ -n "$leg3389" ] && ! subj_own "$leg3389" 3389; then leg3389_bad=1; fi
  if [ "$own3361" = "1" ] && [ "$leg3361_bad" = "1" ]; then pair=$((pair + 1)); fi
  if [ "$own3389" = "1" ] && [ "$leg3389_bad" = "1" ]; then pair=$((pair + 1)); fi

  local path issue prov top_n second_n manual=0 ambiguous=0
  for path in "${SCOPE[@]}"; do
    issue="$(issue_of "$path")"
    prov="$(prov_counts "$issue")"
    if [ -z "$prov" ]; then
      manual=$((manual + 1))
    else
      top_n="$(printf '%s\n' "$prov" | awk 'NR==1 {print $1}')"
      second_n="$(printf '%s\n' "$prov" | awk 'NR==2 {print $1}')"
      if [ -n "$second_n" ] && [ "$second_n" = "$top_n" ]; then
        ambiguous=$((ambiguous + 1))
      fi
    fi
  done

  local manual_pin="b31e7815d5f9372fcba580e5255ad2fba39df144"
  local pin2552 manual_pin_match=0 manual_ev_match=0 short9
  pin2552="$(sed -n 's/^[[:space:]]*FIX_COMMIT_PIN="\([0-9a-f]\{40\}\)".*/\1/p' "$REPO/scripts/verify-2552.sh" 2>/dev/null | head -1)"
  if [ "$pin2552" = "$manual_pin" ]; then manual_pin_match=1; fi
  short9="$(printf '%s' "$manual_pin" | cut -c1-9)"
  if [ "$pin2552" = "$manual_pin" ] \
    && [ "$(grep -lE "^# build=1\\.0\\.${short9} # commit=${short9} # dirty=false" "$REPO"/docs/evidence/2552/R*.txt 2>/dev/null | wc -l | tr -d ' ')" = "7" ] \
    && grep -qF "$manual_pin" "$REPO/docs/evidence/2552/evidence.json" 2>/dev/null \
    && grep -qF "$manual_pin" "$REPO/docs/evidence/2552/pre-ready-2552.json" 2>/dev/null; then
    manual_ev_match=1
  fi

  want DRIFT_PAIRS_CONFIRMED 2 "$pair"
  want DRIFT_3361_SUBJECT_OWN 1 "$own3361"
  want DRIFT_3389_SUBJECT_OWN 1 "$own3389"
  want DRIFT_3361_LEGACY_NOT_OWN 1 "$leg3361_bad"
  want DRIFT_3389_LEGACY_NOT_OWN 1 "$leg3389_bad"
  want MANUAL_RUNNERS 1 "$manual"
  want MANUAL_2552_PIN_MATCH 1 "$manual_pin_match"
  want MANUAL_2552_EVIDENCE_MATCH 1 "$manual_ev_match"
  want AMBIGUOUS_RUNNERS 0 "$ambiguous"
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
  r7) run_r7 ;;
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
