#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3423.sh — evidence runner for #3423
#   [Bug] trunk 自检红：scripts/verify-2363-settlement.sh 未 source
#         scripts/verify-lib.sh（verify-runners-use-lib 守卫 FAIL）
#
# 用法：bash scripts/verify-3423.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3423/R1-guard.txt
#       trunk 守卫真实扫描：跑 `bash scripts/tests/test_verify_runners_use_lib.sh`
#       → GUARD_EXIT / RUNNERS_NONCOMPLIANT / ALLOWLIST_BASELINE / ALLOWLIST_COUNT
#         / ALLOWLIST_SHRINK_OK / UNLISTED_FAIL / SELFTEST_EXIT
#   r2  docs/evidence/3423/R2-2363-wiring.txt
#       `scripts/verify-2363-settlement.sh` 的改造形态（静态 3 项）+ 真实跑
#       `selfcheck`（SELFCHECK_EXIT / WIRING_PROVENANCE / WIRING_RESULT）
#       + `contract-tokens --lint-plan` 对 2363 回执合同（CONTRACT2363_LINT）
#       + 负例（真实执行）：tmp/ 副本删掉 lib source 行后 selfcheck 必须非 0
#         → NEG_SELFCHECK_NONZERO
#   r3  docs/evidence/3423/R3-2363-receipt.txt
#       R2 回执 token 产物**只校验不重写**：
#         * 重生成只落 tmp/，与已提交产物逐字节比对 → RECEIPT_REPRO
#         * 已提交产物首行 provenance（RECEIPT_PROV）/ 末行 RESULT（RECEIPT_RESULT）
#         * contract-tokens --verify 对账 → CONTRACT2363_HIT / CONTRACT2363_MISS
#           / CONTRACT2363_MISMATCH（Rev 2 改名，避免撞 lib 保留名 VERIFY_*）
#         * 静态不变量 RESERVED_TOKEN_CLASH（本单合同段不得取用保留名）
#         * 负例①（真实执行）：tmp 产物副本删一条 R2_* token → 对账转红
#           → DRIFT_DETECTED=1
#         * 负例②：tmp plan 副本合同段注入保留名 → RESERVED_CLASH_INJECTED=1
#   r4  docs/evidence/3423/R4-negative.txt
#       守卫负例（红→绿）：临时删掉 tracked runner 的 lib source 行 → 守卫必须判红
#       并点名该文件；`trap` + `git checkout --` 恢复后守卫必须回绿
#       → NEG_GUARD_RC / NEG_NONCOMPLIANT / NEG_LISTED / CLEAN_GUARD_RC
#         / CLEAN_NONCOMPLIANT / RESTORED
#
# 约定（#3046 / #3423）：
#   * 首行 provenance（verify_lib_provenance）、末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划 `## Evidence Contract` 对账）。
#   * 每个模式自己写 `docs/evidence/3423/...txt`，调用方不需要重定向。
#   * `verify_lib_finish` 每次对账**全部 4 行**，因此首次通跑时后续产物尚未落盘
#     → `RESULT: FAIL`（预期）。按 r1→r2→r3→r4 落盘一遍后再跑一遍，以第二遍为准。
#   * 全部命令为纯 bash + git + python3（无 go / PG / node / npm），临时目录落仓库 `tmp/`。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="b173aa83482e14d9a40cb56805c50b16e421f8c2"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3423
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

GUARD="scripts/tests/test_verify_runners_use_lib.sh"
RUNNER_2363="scripts/verify-2363-settlement.sh"
CONTRACT_2363="docs/evidence/2363/R2-contract.md"
RECEIPT_ART="docs/evidence/2363/R2-scenarios-verify.txt"
PLAN_3423="docs/evidence/$ISSUE/plan.md"
CONTRACT_TOKENS="scripts/contract-tokens.sh"
PROV_RE='^#[[:space:]]+build=1\.0\.[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+commit=[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+dirty=(true|false)'
SOURCES_LIB_RE='^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh'

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-guard.txt" ;;
  r2) OUT="$OUT_DIR/R2-2363-wiring.txt" ;;
  r3) OUT="$OUT_DIR/R3-2363-receipt.txt" ;;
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
  git checkout -- "$RUNNER_2363" >/dev/null 2>&1 || true
  return 0
}

# ---------------------------------------------------------------------------
# r1: trunk 守卫真实扫描（exit 0，非合规 runner 计数 0，负例断言仍为 1）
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
# r2: 改造形态（static）+ selfcheck 真实执行 + lint + 删 lib source 的负例
# ---------------------------------------------------------------------------
run_r2() {
  local bad=0 lint_rc=0 sc_rc=0 neg_rc=0 neg="$WORK/neg-verify-2363-settlement.sh"

  printf '# --- static shape: %s ---\n' "$RUNNER_2363"
  # 1) sources scripts/verify-lib.sh（与守卫同一正则口径）
  if grep -qE "$SOURCES_LIB_RE" "$RUNNER_2363"; then
    printf 'shape.sources_lib\tOK\n'; emit SOURCES_LIB 1
  else
    printf 'shape.sources_lib\tMISSING\n'; emit SOURCES_LIB 0; bad=$((bad + 1))
  fi
  # 2) 首行 provenance 走 lib
  if grep -q 'verify_lib_provenance' "$RUNNER_2363"; then
    printf 'shape.provenance_lib\tOK\n'; emit PROVENANCE_LIB 1
  else
    printf 'shape.provenance_lib\tMISSING\n'; emit PROVENANCE_LIB 0; bad=$((bad + 1))
  fi
  # 3) 末行 RESULT 走 lib 对账
  if grep -q 'verify_lib_finish' "$RUNNER_2363"; then
    printf 'shape.finish_lib\tOK\n'; emit FINISH_LIB 1
  else
    printf 'shape.finish_lib\tMISSING\n'; emit FINISH_LIB 0; bad=$((bad + 1))
  fi

  printf '# --- bash %s --plan %s --lint-plan ---\n' "$CONTRACT_TOKENS" "$CONTRACT_2363"
  bash "$CONTRACT_TOKENS" --plan "$CONTRACT_2363" --lint-plan > "$WORK/lint.txt" 2>&1 || lint_rc=$?
  cat "$WORK/lint.txt"
  if [ "$lint_rc" = "0" ] && grep -qx 'LINT: PASS' "$WORK/lint.txt"; then
    emit CONTRACT2363_LINT 1
  else
    emit CONTRACT2363_LINT 0
    bad=$((bad + 1))
  fi

  printf '# --- bash %s selfcheck（真实执行，不触发 go / PG）---\n' "$RUNNER_2363"
  bash "$RUNNER_2363" selfcheck > "$WORK/selfcheck.txt" 2>&1 || sc_rc=$?
  cat "$WORK/selfcheck.txt"
  emit SELFCHECK_EXIT "$sc_rc"
  if head -n 1 "$WORK/selfcheck.txt" | grep -qE "$PROV_RE"; then
    emit WIRING_PROVENANCE 1
  else
    emit WIRING_PROVENANCE 0
    bad=$((bad + 1))
  fi
  if [ "$(tail -n 1 "$WORK/selfcheck.txt")" = "RESULT: PASS" ]; then
    emit WIRING_RESULT 1
  else
    emit WIRING_RESULT 0
    bad=$((bad + 1))
  fi

  # 负例（真实执行）：删掉 lib source 行后 selfcheck 必须非 0
  printf '# --- negative: tmp copy without the verify-lib.sh lines ---\n'
  cp "$RUNNER_2363" "$neg"
  sed -i.dropped -e '/verify-lib\.sh/d' "$neg"
  rm -f "$neg.dropped"
  bash "$neg" selfcheck > "$WORK/selfcheck-neg.txt" 2>&1 || neg_rc=$?
  grep -n 'verify_lib_provenance\|command not found\|selfcheck' "$WORK/selfcheck-neg.txt" 2>/dev/null \
    | head -n 4 || true
  printf 'NEG_SELFCHECK_RC=%s\n' "$neg_rc"
  if [ "$neg_rc" != "0" ]; then
    emit NEG_SELFCHECK_NONZERO 1
  else
    emit NEG_SELFCHECK_NONZERO 0
    bad=$((bad + 1))
  fi

  emit SHAPE_BAD "$bad"
  return 0
}

# ---------------------------------------------------------------------------
# r3: R2 回执产物只校验不重写（复现 / 对账 / 两个负例）
# ---------------------------------------------------------------------------
run_r3() {
  local regen_rc=0 verify_rc=0 repro=0 prov=0 res=0

  printf '# --- regenerate to tmp only: bash %s scenarios ---\n' "$RUNNER_2363"
  bash "$RUNNER_2363" scenarios > "$WORK/2363-scenarios.txt" 2>&1 || regen_rc=$?
  printf 'REGEN_EXIT=%s\n' "$regen_rc"
  if [ "$regen_rc" = "0" ] && cmp -s "$WORK/2363-scenarios.txt" "$RECEIPT_ART"; then
    repro=1
  fi
  printf 'RECEIPT_REPRO_RAW=%s\n' "$repro"
  emit RECEIPT_REPRO "$repro"
  printf 'regen_first_line=%s\nregen_last_line=%s\n' \
    "$(head -n 1 "$WORK/2363-scenarios.txt")" "$(tail -n 1 "$WORK/2363-scenarios.txt")"

  printf '# --- committed artifact shape: %s ---\n' "$RECEIPT_ART"
  if head -n 1 "$RECEIPT_ART" 2>/dev/null | grep -qE "$PROV_RE"; then prov=1; fi
  if [ "$(tail -n 1 "$RECEIPT_ART" 2>/dev/null)" = "RESULT: PASS" ]; then res=1; fi
  printf 'committed_first_line=%s\ncommitted_last_line=%s\n' \
    "$(head -n 1 "$RECEIPT_ART" 2>/dev/null)" "$(tail -n 1 "$RECEIPT_ART" 2>/dev/null)"
  emit RECEIPT_PROV "$prov"
  emit RECEIPT_RESULT "$res"

  printf '# --- bash %s --plan %s --verify ---\n' "$CONTRACT_TOKENS" "$CONTRACT_2363"
  bash "$CONTRACT_TOKENS" --plan "$CONTRACT_2363" --verify > "$WORK/verify.txt" 2>&1 || verify_rc=$?
  cat "$WORK/verify.txt"
  printf 'VERIFY_EXIT=%s\n' "$verify_rc"
  # Rev 2：三条测量改名，避免与本 runner 自己的 lib 摘要（VERIFY_HIT/MISS/...）撞名。
  emit CONTRACT2363_HIT "$(tok VERIFY_HIT "$WORK/verify.txt")"
  emit CONTRACT2363_MISS "$(tok VERIFY_MISS "$WORK/verify.txt")"
  emit CONTRACT2363_MISMATCH "$(tok VERIFY_MISMATCH "$WORK/verify.txt")"

  # 静态不变量：本单合同段不得取用 lib 摘要保留名
  # （verify_lib_finish 无条件打印 VERIFY_HIT/MISS/MISMATCH/MANUAL，
  #  contract-tokens 会把同名 token 的全部取值并集判等 → 必须换限定名）。
  local reserve_re='VERIFY_(HIT|MISS|MISMATCH|MANUAL)=[0-9]+'
  local sec="$WORK/contract-section.txt" clash=0
  awk '/^###[[:space:]]+Evidence Contract/{f=1;next} f&&/^###?[[:space:]]/{exit} f' \
    "$PLAN_3423" > "$sec"
  clash="$(grep -oE "$reserve_re" "$sec" 2>/dev/null | wc -l | tr -d ' ')"
  emit RESERVED_TOKEN_CLASH "${clash:-0}"

  # 负例②：同一扫描对「合同段注入保留名」的副本必须给出 1（证明不是恒定 0）。
  local negplan="$WORK/plan-reserved-neg.md" negsec="$WORK/contract-section-neg.txt" clash_neg=0
  awk '{print} /^###[[:space:]]+Evidence Contract/{print "VERIFY_HIT=38"}' \
    "$PLAN_3423" > "$negplan"
  awk '/^###[[:space:]]+Evidence Contract/{f=1;next} f&&/^###?[[:space:]]/{exit} f' \
    "$negplan" > "$negsec"
  clash_neg="$(grep -oE "$reserve_re" "$negsec" 2>/dev/null | wc -l | tr -d ' ')"
  printf 'RESERVED_TOKEN_CLASH_NEG=%s\n' "${clash_neg:-0}"
  if [ "${clash_neg:-0}" -ge 1 ]; then
    emit RESERVED_CLASH_INJECTED 1
  else
    emit RESERVED_CLASH_INJECTED 0
  fi

  # 负例①（真实执行）：tmp 产物副本删掉一条合同 token → 对账必须转红。
  # 被删的 token 从 2363 合同的 R2 行里取（token 的唯一源是合同，禁止在 runner
  # 里硬编码 token 名，否则改名后负例会假绿）。
  printf '# --- negative: tmp copy of %s with one contract token removed ---\n' "$RECEIPT_ART"
  local negroot="$WORK/neg-root" neg_token="" negrc=0
  neg_token="$(grep -E '^\| R2 \|' "$CONTRACT_2363" | head -n 1 \
    | grep -oE '[A-Z][A-Z0-9_]*=[0-9]+' | head -n 1 | cut -d= -f1 || true)"
  printf 'NEG_TOKEN=%s\n' "${neg_token:-MISSING}"
  rm -rf "$negroot"
  mkdir -p "$negroot/docs/evidence/2363"
  cp -a "$RECEIPT_ART" "$negroot/docs/evidence/2363/R2-scenarios-verify.txt"
  if [ -n "$neg_token" ] \
    && grep -qE "^${neg_token}=[0-9]+" "$negroot/docs/evidence/2363/R2-scenarios-verify.txt"; then
    grep -vE "^${neg_token}=" "$negroot/docs/evidence/2363/R2-scenarios-verify.txt" \
      > "$WORK/art-copy.txt"
    mv "$WORK/art-copy.txt" "$negroot/docs/evidence/2363/R2-scenarios-verify.txt"
  else
    echo "NEG_FIXTURE_UNUSABLE: token=${neg_token:-none} not found in the artifact copy" >&2
  fi
  bash "$CONTRACT_TOKENS" --plan "$CONTRACT_2363" --verify --dir "$negroot" \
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
# r4: 守卫负例（红→绿）：删 lib source 行必判红，恢复后回绿
# ---------------------------------------------------------------------------
run_r4() {
  local neg_rc=0 clean_rc=0 restored=0 before after

  before="$(sha256sum "$RUNNER_2363" | cut -d' ' -f1)"
  printf '# --- negative: drop the verify-lib.sh lines from the tracked %s ---\n' "$RUNNER_2363"
  cp "$RUNNER_2363" "$WORK/runner.bak"
  RESTORE_PENDING=1
  sed -i.dropped -e '/verify-lib\.sh/d' "$RUNNER_2363"
  rm -f "$RUNNER_2363.dropped"
  printf 'dropped_lines=%s\n' "$(( $(grep -c . "$WORK/runner.bak") - $(grep -c . "$RUNNER_2363") ))"

  bash "$GUARD" > "$WORK/guard-neg.txt" 2>&1 || neg_rc=$?
  sed -n '1,4p' "$WORK/guard-neg.txt"
  emit NEG_GUARD_RC "$neg_rc"
  emit NEG_NONCOMPLIANT "$(tok RUNNERS_NONCOMPLIANT "$WORK/guard-neg.txt")"
  if grep -qF "$RUNNER_2363" "$WORK/guard-neg.txt"; then
    emit NEG_LISTED 1
  else
    emit NEG_LISTED 0
  fi

  restore_tracked
  after="$(sha256sum "$RUNNER_2363" | cut -d' ' -f1)"
  if git diff --quiet -- "$RUNNER_2363" && [ "$before" = "$after" ]; then
    restored=1
  fi
  printf 'RESTORED_RAW=%s\n' "$restored"
  emit RESTORED "$restored"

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
