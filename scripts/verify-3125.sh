#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3125.sh — evidence runner for #3125
#   [Bug] trunk 自检红：verify-runners-use-lib 在 develop 上有未登记 runner
#         未 source verify-lib（2839/2849/2992/3042/3047）
#
# 用法：bash scripts/verify-3125.sh <r1|r2|r3|r4|r5|r6>
#   r1  docs/evidence/3125/R1-guard.txt
#       守卫真实扫描：在改造后的工作树根跑
#       `bash scripts/tests/test_verify_runners_use_lib.sh`
#       → GUARD_EXIT / RUNNERS_NONCOMPLIANT / ALLOWLIST_COUNT / ALLOWLIST_BASELINE
#         / ALLOWLIST_SHRINK_OK / UNLISTED_FAIL / SELFTEST_EXIT
#   r2  docs/evidence/3125/R2-allowlist.txt
#       allowlist 冻结未被放宽：条目数 == baseline_count、5 个 runner 均未命中、
#       相对 origin/develop 的 diff 行数为 0
#       → ALLOWLIST_COUNT / ALLOWLIST_BASELINE / FROZEN_HITS / ALLOWLIST_DIFF_LINES
#   r3  docs/evidence/3125/R3-runner-shape.txt
#       5 个 runner 的形态（source lib / provenance / finish / selfcheck）逐项断言
#       → SOURCES_LIB_<N> / PROVENANCE_<N> / FINISH_<N> / SELFCHECK_<N>
#         / SHAPE_MISMATCH
#   r4  docs/evidence/3125/R4-contract-verify.txt
#       5 份历史计划合同仍可对账（不重跑业务模式）+ tmp 副本删 token 的负例自证
#       → VERIFY_PASS_<N> / VERIFY_MISS_TOTAL / VERIFY_MISMATCH_TOTAL
#         / NEG_DETECTED_<N>
#   r5  docs/evidence/3125/R5-wiring.txt
#       依次跑 5 个 runner 的 selfcheck（只做接线自检，不触发工具链/重命令）
#       → WIRING_<N> / WIRING_PROVENANCE / WIRING_FAIL
#   r6  docs/evidence/3125/R6-negative.txt
#       守卫负例：临时 tracked（`git add -N`）且不 source lib 的探针必须被判红，
#       清理后守卫回绿
#       → PROBE_TRACKED / GUARD_RC / PROBE_NONCOMPLIANT / PROBE_LISTED
#         / PROBE_CLEANED / POST_CLEAN_GUARD_RC
#
# 约定（#3046 / #3125）：
#   * 首行 provenance（verify_lib_provenance）、末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 合同对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3125/...txt`，调用方不需要重定向
#     （计划的合同命令带 `>` 也只是把同一路径再截断一次，内容以本脚本落盘为准）。
#   * `verify_lib_finish` 按合同对账**全部** 6 行，因此首次运行时后续产物尚未落盘，
#     前几个模式会是 `RESULT: FAIL`（预期）：r1→r2→r3→r4→r5→r6 落盘一遍后再跑一遍，
#     以第二遍的结果为准（同 #3121 的多行新 runner 口径）。
#   * 负例（可执行）：R6 现场制造「tracked 但不 source lib」的探针，守卫必须判红并点名它；
#     清理后守卫必须回绿。R4 另用 tmp 副本删掉一个合同 token，证明对账不是恒绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3125
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

GUARD="scripts/tests/test_verify_runners_use_lib.sh"
ALLOWLIST="scripts/tests/verify-runners-allowlist.txt"
CONTRACT_TOKENS="scripts/contract-tokens.sh"
RUNNERS=(2839 2849 2992 3042 3047)

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-guard.txt" ;;
  r2) OUT="$OUT_DIR/R2-allowlist.txt" ;;
  r3) OUT="$OUT_DIR/R3-runner-shape.txt" ;;
  r4) OUT="$OUT_DIR/R4-contract-verify.txt" ;;
  r5) OUT="$OUT_DIR/R5-wiring.txt" ;;
  r6) OUT="$OUT_DIR/R6-negative.txt" ;;
esac

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
FIX_REF="${FIX_REF:-HEAD}"
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <NAME> <file> — value of the last `NAME=<int>` line; `-` when absent (never 0,
# so a missing measurement can not masquerade as a green zero).
tok() {
  local name="$1" file="$2" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$value" ]; then
    echo "MISSING_TOKEN:$name" >&2
    printf '%s\n' "-"
    return 0
  fi
  printf '%s\n' "$value"
}

count_lines() { # <file> -> number of non-empty lines (0 when absent/empty)
  local n
  n="$(grep -c . "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# ---------------------------------------------------------------------------
# r1: 守卫在改造后的工作树上转绿（exit 0，非合规计数 0，负例断言仍为 1）
# ---------------------------------------------------------------------------
run_r1() {
  local rc=0
  bash "$GUARD" > "$WORK/guard.txt" 2>&1 || rc=$?
  printf '# --- bash %s (exit=%s) ---\n' "$GUARD" "$rc"
  cat "$WORK/guard.txt"
  emit GUARD_EXIT "$rc"
  emit RUNNERS_NONCOMPLIANT "$(tok RUNNERS_NONCOMPLIANT "$WORK/guard.txt")"
  emit ALLOWLIST_BASELINE "$(tok ALLOWLIST_BASELINE "$WORK/guard.txt")"
  emit ALLOWLIST_COUNT "$(tok ALLOWLIST_COUNT "$WORK/guard.txt")"
  emit ALLOWLIST_SHRINK_OK "$(tok ALLOWLIST_SHRINK_OK "$WORK/guard.txt")"
  emit UNLISTED_FAIL "$(tok UNLISTED_FAIL "$WORK/guard.txt")"
  emit SELFTEST_EXIT "$(tok SELFTEST_EXIT "$WORK/guard.txt")"
  return 0
}

# ---------------------------------------------------------------------------
# r2: allowlist 条目数 == baseline_count、5 个 runner 均未冻结、相对基线零 diff
# ---------------------------------------------------------------------------
run_r2() {
  local n hits=0 diff_lines count baseline
  count="$(grep -v '^[[:space:]]*#' "$ALLOWLIST" | grep -c . || true)"
  baseline="$(sed -n 's/^#[[:space:]]*baseline_count:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$ALLOWLIST" | head -n 1)"
  baseline="${baseline:-0}"

  printf '# --- frozen hits: 5 个 runner 在 %s 中的命中次数 ---\n' "$ALLOWLIST"
  for n in "${RUNNERS[@]}"; do
    if grep -qxF -- "scripts/verify-$n.sh" "$ALLOWLIST"; then
      hits=$((hits + 1))
      printf 'scripts/verify-%s.sh\tHIT\n' "$n"
    else
      printf 'scripts/verify-%s.sh\tMISS\n' "$n"
    fi
  done

  git diff origin/develop -- "$ALLOWLIST" > "$WORK/allowlist.diff" 2>&1 || true
  diff_lines="$(grep -E '^[+-]' "$WORK/allowlist.diff" 2>/dev/null | grep -vcE '^(\+\+\+|---)' || true)"
  printf '# --- git diff origin/develop -- %s（空 = 未被放宽）---\n' "$ALLOWLIST"
  cat "$WORK/allowlist.diff"

  emit ALLOWLIST_COUNT "$count"
  emit ALLOWLIST_BASELINE "$baseline"
  emit FROZEN_HITS "$hits"
  emit ALLOWLIST_DIFF_LINES "${diff_lines:-0}"
  return 0
}

# ---------------------------------------------------------------------------
# r3: 5 个 runner 的形态 —— source lib / provenance / finish / selfcheck
# ---------------------------------------------------------------------------
run_r3() {
  local n file src prov fin self mismatch=0
  for n in "${RUNNERS[@]}"; do
    file="scripts/verify-$n.sh"
    src=0; prov=0; fin=0; self=0
    grep -qE '^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh' "$file" && src=1
    grep -q 'verify_lib_provenance' "$file" && prov=1
    grep -q 'verify_lib_finish' "$file" && fin=1
    grep -q 'selfcheck' "$file" && self=1
    printf '# %s: sources_lib=%s provenance=%s finish=%s selfcheck=%s\n' "$file" "$src" "$prov" "$fin" "$self"
    emit "SOURCES_LIB_$n" "$src"
    emit "PROVENANCE_$n" "$prov"
    emit "FINISH_$n" "$fin"
    emit "SELFCHECK_$n" "$self"
    [ "$src$prov$fin$self" = "1111" ] || mismatch=$((mismatch + 1))
  done
  emit SHAPE_MISMATCH "$mismatch"
  return 0
}

# ---------------------------------------------------------------------------
# r4: 5 份历史计划合同仍可对账（tmp 副本删 token 的负例自证）
# ---------------------------------------------------------------------------
run_r4() {
  local n plan rc miss mismatch pass total_miss=0 total_mismatch=0
  local cl_tag cl_row cl_art cl_tokens cl_cmd first_token neg nrc det
  for n in "${RUNNERS[@]}"; do
    plan="docs/evidence/$n/plan.md"
    bash "$CONTRACT_TOKENS" --plan "$plan" --issue "$n" --verify > "$WORK/verify-$n.txt" 2>&1
    rc=$?
    miss="$(sed -n 's/^VERIFY_MISS=//p' "$WORK/verify-$n.txt" | tail -n 1)"
    mismatch="$(sed -n 's/^VERIFY_MISMATCH=//p' "$WORK/verify-$n.txt" | tail -n 1)"
    miss="${miss:-0}"; mismatch="${mismatch:-0}"
    pass=0
    [ "$rc" = "0" ] && pass=1
    printf '# --- bash %s --plan %s --verify (exit=%s) ---\n' "$CONTRACT_TOKENS" "$plan" "$rc"
    tail -n 6 "$WORK/verify-$n.txt"
    emit "VERIFY_PASS_$n" "$pass"
    total_miss=$((total_miss + miss))
    total_mismatch=$((total_mismatch + mismatch))

    # 负例自证：tmp 副本里删掉第一行合同 token，对账必须报 MISS 且转红。
    cl_tag=""; cl_art=""; cl_tokens=""; cl_cmd=""
    bash "$CONTRACT_TOKENS" --plan "$plan" --issue "$n" --checklist 2>/dev/null | head -n 1 \
      > "$WORK/checklist-$n.txt"
    IFS='|' read -r cl_tag cl_art cl_tokens cl_cmd < "$WORK/checklist-$n.txt"
    first_token="${cl_tokens%% *}"
    first_token="${first_token%%=*}"
    neg="$WORK/neg-$n"
    rm -rf "$neg"
    mkdir -p "$neg/docs/evidence/$n"
    cp docs/evidence/"$n"/*.txt "$neg/docs/evidence/$n/" 2>/dev/null || true
    if [ -n "$first_token" ] && [ "$first_token" != "none" ]; then
      sed -i "/^${first_token}=/d" "$neg/docs/evidence/$n/"*.txt 2>/dev/null || true
    fi
    bash "$CONTRACT_TOKENS" --plan "$plan" --issue "$n" --verify --dir "$neg" \
      > "$WORK/neg-$n.txt" 2>&1
    nrc=$?
    det=0
    if [ "$nrc" != "0" ] && grep -q '^MISS:' "$WORK/neg-$n.txt" 2>/dev/null; then det=1; fi
    printf '# --- negative control: drop %s in tmp copy (exit=%s) ---\n' "${first_token:-<none>}" "$nrc"
    grep -E '^(MISS:)' "$WORK/neg-$n.txt" 2>/dev/null | head -n 3 || true
    emit "NEG_DETECTED_$n" "$det"
  done
  emit VERIFY_MISS_TOTAL "$total_miss"
  emit VERIFY_MISMATCH_TOTAL "$total_mismatch"
  return 0
}

# ---------------------------------------------------------------------------
# r5: 5 个 runner 的 selfcheck 接线自检（不触发工具链/重命令）
# ---------------------------------------------------------------------------
run_r5() {
  local n out rc ok has_prov has_pass prov hit=0 fails=0
  for n in "${RUNNERS[@]}"; do
    out="$WORK/selfcheck-$n.txt"
    rc=0
    bash "scripts/verify-$n.sh" selfcheck > "$out" 2>&1 || rc=$?
    printf '# --- bash scripts/verify-%s.sh selfcheck (exit=%s) ---\n' "$n" "$rc"
    tail -n 6 "$out"
    has_prov=0; has_pass=0; ok=0
    grep -qE '^# build=1\.0\.[0-9a-f]{7,40} # commit=[0-9a-f]{7,40} # dirty=(true|false)$' "$out" && has_prov=1
    grep -qxF 'RESULT: PASS' "$out" && has_pass=1
    if [ "$rc" = "0" ] && [ "$has_prov" = "1" ] && [ "$has_pass" = "1" ]; then
      ok=1
    else
      fails=$((fails + 1))
    fi
    [ "$has_prov" = "1" ] && hit=$((hit + 1))
    emit "WIRING_$n" "$ok"
  done
  emit WIRING_PROVENANCE "$hit"
  emit WIRING_FAIL "$fails"
  return 0
}

# ---------------------------------------------------------------------------
# r6: 守卫负例 —— tracked 但不 source lib 的探针必须判红，清理后回绿
# ---------------------------------------------------------------------------
PROBE="scripts/verify-3125-probe.sh"
probe_cleanup() {
  git rm -f --cached --ignore-unmatch -- "$PROBE" >/dev/null 2>&1 || true
  rm -f -- "$PROBE"
}
run_r6() {
  trap 'probe_cleanup; rm -rf "$WORK"' EXIT
  probe_cleanup
  cat > "$PROBE" <<'PROBE_BODY'
#!/usr/bin/env bash
# 临时探针（#3125 R6 负例）：故意不 source scripts/verify-lib.sh，守卫必须判红并点名本文件。
echo "PROBE_TOKEN=1"
echo "RESULT: PASS"
PROBE_BODY
  chmod +x "$PROBE"
  git add -N -- "$PROBE" >/dev/null 2>&1 || git add -- "$PROBE" >/dev/null 2>&1 || true

  local tracked=0 guard_rc=0 noncomp="-" listed=0 cleaned=0 post_rc=0
  git ls-files --error-unmatch -- "$PROBE" >/dev/null 2>&1 && tracked=1
  printf '# probe=%s tracked=%s\n' "$PROBE" "$tracked"

  bash "$GUARD" > "$WORK/probe-guard.txt" 2>&1 || guard_rc=$?
  grep -E '^(FAIL:|RUNNERS_NONCOMPLIANT=|ALLOWLIST_|UNLISTED_FAIL=|SELFTEST_EXIT=)' \
    "$WORK/probe-guard.txt" > "$WORK/probe-guard-filtered.txt" 2>/dev/null || true
  printf '# --- bash %s（探针在树时，exit=%s；只保留断言行，避免混入本轮 RESULT）---\n' "$GUARD" "$guard_rc"
  cat "$WORK/probe-guard-filtered.txt"
  noncomp="$(tok RUNNERS_NONCOMPLIANT "$WORK/probe-guard.txt")"
  grep -qF -- "$PROBE" "$WORK/probe-guard-filtered.txt" && listed=1

  probe_cleanup
  if ! git ls-files --error-unmatch -- "$PROBE" >/dev/null 2>&1 && [ ! -e "$PROBE" ]; then cleaned=1; fi
  bash "$GUARD" > "$WORK/post-guard.txt" 2>&1 || post_rc=$?
  printf '# --- 清理探针后 bash %s (exit=%s) ---\n' "$GUARD" "$post_rc"
  grep -E '^(RUNNERS_NONCOMPLIANT=|ALLOWLIST_|UNLISTED_FAIL=|SELFTEST_EXIT=)' \
    "$WORK/post-guard.txt" 2>/dev/null || true

  emit PROBE_TRACKED "$tracked"
  emit GUARD_RC "$guard_rc"
  emit PROBE_NONCOMPLIANT "$noncomp"
  emit PROBE_LISTED "$listed"
  emit PROBE_CLEANED "$cleaned"
  emit POST_CLEAN_GUARD_RC "$post_rc"
  return 0
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
# ---------------------------------------------------------------------------
run_body() {
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    printf 'ERROR=provenance_failed\n'
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1) run_r1 || return $? ;;
    r2) run_r2 || return $? ;;
    r3) run_r3 || return $? ;;
    r4) run_r4 || return $? ;;
    r5) run_r5 || return $? ;;
    r6) run_r6 || return $? ;;
  esac
}

BODY="$WORK/artifact-body.txt"
run_body > "$BODY" 2>&1
BODY_RC=$?
cat "$BODY" > "$OUT"

if [ "$BODY_RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$BODY_RC" >&2
  verify_lib_result fail >> "$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

verify_lib_finish "$ISSUE" >> "$OUT"
LIB_RC=$?
echo "ARTIFACT:$OUT" >&2
sed -n '1,6p' "$OUT" >&2
tail -n 1 "$OUT" >&2
exit "$LIB_RC"
