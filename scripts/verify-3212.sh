#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3212.sh — evidence runner for #3212
#   [Bug] trunk 自检红：verify-runners-use-lib 在 develop 上命中
#         scripts/verify-2949.sh 未 source verify-lib
#
# 用法：bash scripts/verify-3212.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3212/R1-guard.txt
#       守卫真实扫描：在改造后的工作树根跑
#       `bash scripts/tests/test_verify_runners_use_lib.sh`
#       → GUARD_EXIT / RUNNERS_NONCOMPLIANT / ALLOWLIST_BASELINE / ALLOWLIST_COUNT
#         / ALLOWLIST_SHRINK_OK / UNLISTED_FAIL / SELFTEST_EXIT
#   r2  docs/evidence/3212/R2-runner-shape.txt
#       `scripts/verify-2949.sh` 的改造形态（static 4 项）+ 真实执行 `selfcheck`：
#         * SHAPE_CHECKS / SHAPE_BAD（source lib / provenance / finish / selfcheck 模式）
#         * SELFCHECK_EXIT / WIRING_PROVENANCE / WIRING_RESULT（真跑，不只看调用存在）
#         * 负例（真实执行）：tmp/ 副本删掉 verify-lib.sh 行后 selfcheck 必须非 0
#           → SELFCHECK_NEG_NONZERO
#   r3  docs/evidence/3212/R3-contract-2949.txt
#       #2949 原合同仍可对账（不重跑 r1–r8 业务模式）：
#         * CONTRACT2949_HIT / CONTRACT2949_MISS / CONTRACT2949_MISMATCH
#           （contract-tokens --verify；Rev 2 改名，避免与 lib 摘要保留名撞名）
#         * EXISTING_PROV / EXISTING_RESULT（8 份既有产物首行 provenance / 末行 RESULT）
#         * RESERVED_TOKEN_CLASH（本单合同段不得取用 lib 摘要保留名）
#         * 负例（真实执行）：docs/evidence/2949 的 tmp/ 副本删掉一条合同 token 后
#           对账必须转红 → DRIFT_DETECTED；合同段注入保留名后
#           RESERVED_TOKEN_CLASH_NEG=1（证明该不变量不是恒定 0）
#   r4  docs/evidence/3212/R4-negative.txt
#       守卫负例（红→绿）：临时删掉 tracked 文件里的 verify-lib.sh 行 → 守卫必须判红
#       并点名该文件；`trap` + `git checkout --` 恢复后守卫必须回绿
#       → NEG_GUARD_RC / NEG_NONCOMPLIANT / NEG_LISTED / CLEAN_GUARD_RC
#         / CLEAN_NONCOMPLIANT
#
# 约定（#3046 / #3212）：
#   * 首行 provenance（verify_lib_provenance）、末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 合同对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3212/...txt`，调用方不需要重定向。
#   * `verify_lib_finish` 按合同对账**全部** 4 行，因此首次运行 r1/r2 时后续产物尚未
#     落盘 → `RESULT: FAIL`（预期）；r1→r2→r3→r4 落盘一遍后再跑一遍，以第二遍为准。
#   * 全部命令为纯 bash + git（无 go / PG / node / npm），临时目录落在仓库 `tmp/`。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="92e47737cf0e08ba01a921009f7a7187f8360aed"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3212
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

GUARD="scripts/tests/test_verify_runners_use_lib.sh"
RUNNER_2949="scripts/verify-2949.sh"
PLAN_2949="docs/evidence/2949/plan.md"
CONTRACT_TOKENS="scripts/contract-tokens.sh"
PROV_RE='^#[[:space:]]+build=1\.0\.[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+commit=[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+dirty=(true|false)'
SOURCES_LIB_RE='^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh'

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-guard.txt" ;;
  r2) OUT="$OUT_DIR/R2-runner-shape.txt" ;;
  r3) OUT="$OUT_DIR/R3-contract-2949.txt" ;;
  r4) OUT="$OUT_DIR/R4-negative.txt" ;;
esac

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_REF="${FIX_REF:-HEAD}"
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'restore_tracked; rm -rf "$WORK"' EXIT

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

# restore_tracked — put the tracked runner back after the r4 negative probe.
# Guarded by RESTORE_PENDING so a normal run never touches the working tree
# (an unconditional `git checkout --` would silently discard uncommitted work).
RESTORE_PENDING=0
restore_tracked() {
  [ "${RESTORE_PENDING:-0}" = "1" ] || return 0
  RESTORE_PENDING=0
  git checkout -- "$RUNNER_2949" >/dev/null 2>&1 || true
  return 0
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
# r2: 改造形态（static）+ selfcheck 真实执行 + 删 lib source 的负例
# ---------------------------------------------------------------------------
run_r2() {
  local checks=0 bad=0 neg="$WORK/neg-verify-2949.sh"

  printf '# --- static shape: %s ---\n' "$RUNNER_2949"
  # 1) sources scripts/verify-lib.sh（与守卫同一正则口径）
  if grep -qE "$SOURCES_LIB_RE" "$RUNNER_2949"; then
    printf 'shape.sources_lib\tOK\n'; emit SOURCES_LIB 1
  else
    printf 'shape.sources_lib\tMISSING\n'; emit SOURCES_LIB 0; bad=$((bad + 1))
  fi
  checks=1
  # 2) 首行 provenance 走 lib
  if grep -q 'verify_lib_provenance' "$RUNNER_2949"; then
    printf 'shape.provenance_lib\tOK\n'; emit PROVENANCE_LIB 1
  else
    printf 'shape.provenance_lib\tMISSING\n'; emit PROVENANCE_LIB 0; bad=$((bad + 1))
  fi
  checks=$((checks + 1))
  # 3) 末行 RESULT 走 lib 对账
  if grep -q 'verify_lib_finish' "$RUNNER_2949"; then
    printf 'shape.finish_lib\tOK\n'; emit FINISH_LIB 1
  else
    printf 'shape.finish_lib\tMISSING\n'; emit FINISH_LIB 0; bad=$((bad + 1))
  fi
  checks=$((checks + 1))
  # 4) selfcheck 模式已在模式白名单里（否则接线自检不可达）
  if grep -qE '^[[:space:]]*r1\|r2\|r3\|r4\|r5\|r6\|r7\|r8\|selfcheck' "$RUNNER_2949"; then
    printf 'shape.selfcheck_mode\tOK\n'; emit SELFCHECK_MODE 1
  else
    printf 'shape.selfcheck_mode\tMISSING\n'; emit SELFCHECK_MODE 0; bad=$((bad + 1))
  fi
  checks=$((checks + 1))

  emit SHAPE_CHECKS "$checks"
  emit SHAPE_BAD "$bad"

  printf '# --- bash %s selfcheck（真实执行，不触发 go / PG）---\n' "$RUNNER_2949"
  local sc_rc=0
  bash "$RUNNER_2949" selfcheck > "$WORK/selfcheck.txt" 2>&1 || sc_rc=$?
  cat "$WORK/selfcheck.txt"
  emit SELFCHECK_EXIT "$sc_rc"
  if head -n 1 "$WORK/selfcheck.txt" | grep -qE "$PROV_RE"; then
    emit WIRING_PROVENANCE 1
  else
    emit WIRING_PROVENANCE 0
  fi
  if [ "$(tail -n 1 "$WORK/selfcheck.txt")" = "RESULT: PASS" ]; then
    emit WIRING_RESULT 1
  else
    emit WIRING_RESULT 0
  fi

  # 负例（真实执行）：删掉 lib source 行后 selfcheck 必须非 0
  printf '# --- negative: tmp copy without the verify-lib.sh lines ---\n'
  cp "$RUNNER_2949" "$neg"
  sed -i.dropped -e '/verify-lib\.sh/d' "$neg"
  rm -f "$neg.dropped"
  local neg_rc=0
  bash "$neg" selfcheck > "$WORK/selfcheck-neg.txt" 2>&1 || neg_rc=$?
  grep -n 'verify_lib_provenance\|command not found\|SELFCHECK' "$WORK/selfcheck-neg.txt" 2>/dev/null || true
  printf 'NEG_SELFCHECK_RC=%s\n' "$neg_rc"
  if [ "$neg_rc" != "0" ]; then
    emit SELFCHECK_NEG_NONZERO 1
  else
    emit SELFCHECK_NEG_NONZERO 0
  fi
  return 0
}

# ---------------------------------------------------------------------------
# r3: #2949 原合同对账 + 8 份既有产物形态 + 删 token 的负例
# ---------------------------------------------------------------------------
run_r3() {
  local rc=0

  printf '# --- bash %s --plan %s --issue 2949 --verify ---\n' "$CONTRACT_TOKENS" "$PLAN_2949"
  bash "$CONTRACT_TOKENS" --plan "$PLAN_2949" --issue 2949 --verify > "$WORK/verify.txt" 2>&1 || rc=$?
  cat "$WORK/verify.txt"
  printf 'VERIFY_EXIT=%s\n' "$rc"
  # Rev 2：三条测量改名，避免与本 runner 自己的 lib 摘要（VERIFY_HIT/MISS/...）撞名。
  # token 的唯一源仍是 #2949 计划对账输出，不在此处硬编码取值。
  emit CONTRACT2949_HIT "$(tok VERIFY_HIT "$WORK/verify.txt")"
  emit CONTRACT2949_MISS "$(tok VERIFY_MISS "$WORK/verify.txt")"
  emit CONTRACT2949_MISMATCH "$(tok VERIFY_MISMATCH "$WORK/verify.txt")"

  local f prov=0 res=0
  printf '# --- existing artifacts: first/last line shape ---\n'
  for f in docs/evidence/2949/R[0-9]-*.txt; do
    [ -f "$f" ] || continue
    if head -n 1 "$f" | grep -qE "$PROV_RE"; then
      prov=$((prov + 1))
      printf '%s\tPROV=OK\tLAST=%s\n' "$f" "$(tail -n 1 "$f")"
    else
      printf '%s\tPROV=MISSING\tLAST=%s\n' "$f" "$(tail -n 1 "$f")"
    fi
    if tail -n 1 "$f" | grep -qE '^#?[[:space:]]*RESULT:[[:space:]]*(PASS|FAIL)'; then
      res=$((res + 1))
    fi
  done
  emit EXISTING_PROV "$prov"
  emit EXISTING_RESULT "$res"

  # Rev 2 静态不变量：本单合同段不得取用 lib 摘要保留名
  # （verify_lib_finish 无条件打印 VERIFY_HIT/MISS/MISMATCH/MANUAL，
  #  contract-tokens 会把同名 token 的全部取值并集判等 → 必须换限定名）。
  local reserve_re='VERIFY_(HIT|MISS|MISMATCH|MANUAL)=[0-9]+'
  local contract_sec="$WORK/contract-section.txt" clash=0
  awk '/^###[[:space:]]+Evidence Contract/{f=1;next} f&&/^###?[[:space:]]/{exit} f' \
    docs/evidence/3212/plan.md > "$contract_sec"
  clash="$(grep -oE "$reserve_re" "$contract_sec" 2>/dev/null | wc -l | tr -d ' ')"
  emit RESERVED_TOKEN_CLASH "${clash:-0}"

  # 负例：同一扫描对「合同段注入保留名」的副本必须给出 1（证明不是恒定 0）。
  local negplan="$WORK/plan-reserved-neg.md" negsec="$WORK/contract-section-neg.txt" clash_neg=0
  awk '{print} /^###[[:space:]]+Evidence Contract/{print "VERIFY_HIT=38"}' \
    docs/evidence/3212/plan.md > "$negplan"
  awk '/^###[[:space:]]+Evidence Contract/{f=1;next} f&&/^###?[[:space:]]/{exit} f' \
    "$negplan" > "$negsec"
  clash_neg="$(grep -oE "$reserve_re" "$negsec" 2>/dev/null | wc -l | tr -d ' ')"
  printf 'RESERVED_TOKEN_CLASH_NEG=%s\n' "${clash_neg:-0}"

  # 负例（真实执行）：tmp 副本删掉一条合同 token → 对账必须转红。
  # 被删的 token 从 #2949 计划的 R1 合同行里取（token 的唯一源是计划，禁止在 runner
  # 里硬编码 token 名，否则改名后负例会假绿）。
  printf '# --- negative: tmp copy of docs/evidence/2949 with one contract token removed ---\n'
  local negroot="$WORK/neg-root"
  local neg_token=""
  neg_token="$(grep -E '^\| R1 \|' "$PLAN_2949" | head -n 1 \
    | grep -oE '[A-Z][A-Z0-9_]*=[0-9]+' | head -n 1 | cut -d= -f1 || true)"
  printf 'NEG_TOKEN=%s\n' "${neg_token:-MISSING}"
  rm -rf "$negroot"
  mkdir -p "$negroot/docs/evidence"
  cp -a docs/evidence/2949 "$negroot/docs/evidence/2949"
  if [ -n "$neg_token" ] \
    && grep -qE "^${neg_token}=[0-9]+" "$negroot/docs/evidence/2949/R1-handlers-stale.txt"; then
    grep -vE "^${neg_token}=" "$negroot/docs/evidence/2949/R1-handlers-stale.txt" \
      > "$WORK/r1-copy.txt"
    mv "$WORK/r1-copy.txt" "$negroot/docs/evidence/2949/R1-handlers-stale.txt"
  else
    echo "NEG_FIXTURE_UNUSABLE: token=${neg_token:-none} not found in the R1 copy" >&2
  fi
  local negrc=0
  bash "$CONTRACT_TOKENS" --plan "$PLAN_2949" --issue 2949 --verify --dir "$negroot" \
    > "$WORK/verify-neg.txt" 2>&1 || negrc=$?
  grep -E '^(MISS|VALUE_MISMATCH|VERIFY)' "$WORK/verify-neg.txt" 2>/dev/null \
    | sed -e 's/^VERIFY_/NEG_VERIFY_/' || true
  local negmiss
  negmiss="$(tok VERIFY_MISS "$WORK/verify-neg.txt")"
  printf 'NEG_VERIFY_EXIT=%s\nNEG_CONTRACT_MISS=%s\n' "$negrc" "$negmiss"
  if [ "$negrc" != "0" ] && [ "$negmiss" != "-" ] && [ "$negmiss" -ge 1 ]; then
    emit DRIFT_DETECTED 1
  else
    emit DRIFT_DETECTED 0
  fi
  return 0
}

# ---------------------------------------------------------------------------
# r4: 守卫负例（红→绿）：删 verify-lib.sh 行必判红，恢复后回绿
# ---------------------------------------------------------------------------
run_r4() {
  local neg_rc=0 clean_rc=0 restored=0

  printf '# --- negative: drop the verify-lib.sh lines from the tracked %s ---\n' "$RUNNER_2949"
  cp "$RUNNER_2949" "$WORK/runner.bak"
  RESTORE_PENDING=1
  sed -i.dropped -e '/verify-lib\.sh/d' "$RUNNER_2949"
  rm -f "$RUNNER_2949.dropped"
  printf 'dropped_lines=%s\n' "$(( $(grep -c . "$WORK/runner.bak") - $(grep -c . "$RUNNER_2949") ))"

  bash "$GUARD" > "$WORK/guard-neg.txt" 2>&1 || neg_rc=$?
  sed -n '1,4p' "$WORK/guard-neg.txt"
  emit NEG_GUARD_RC "$neg_rc"
  emit NEG_NONCOMPLIANT "$(tok RUNNERS_NONCOMPLIANT "$WORK/guard-neg.txt")"
  if grep -qF "$RUNNER_2949" "$WORK/guard-neg.txt"; then
    emit NEG_LISTED 1
  else
    emit NEG_LISTED 0
  fi

  restore_tracked
  if git diff --quiet -- "$RUNNER_2949"; then
    restored=1
  fi
  printf 'RESTORED=%s\n' "$restored"

  bash "$GUARD" > "$WORK/guard-clean.txt" 2>&1 || clean_rc=$?
  printf '# --- after restore: bash %s (exit=%s) ---\n' "$GUARD" "$clean_rc"
  sed -n '1,4p' "$WORK/guard-clean.txt"
  emit CLEAN_GUARD_RC "$clean_rc"
  emit CLEAN_NONCOMPLIANT "$(tok RUNNERS_NONCOMPLIANT "$WORK/guard-clean.txt")"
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
