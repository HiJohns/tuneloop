#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3481.sh — evidence runner for #3481
#   [Follow-up of #3428] AgreementRequirementFor 模板选择顺序不确定
#   （档位/all 平局 + 无 enabled_at 次级排序）
#
# 用法：bash scripts/verify-3481.sh <r1|..|r6> [r1 ...]
#   r1  docs/evidence/3481/R1-tier-priority.txt
#       go test -run '^TestAgreement3481TierPriority$' → 档位优先 token
#   r2  docs/evidence/3481/R2-tie-determinism.txt
#       go test -run '^TestAgreement3481TieDeterminism$' → 同版本平局确定性 token
#   r3  docs/evidence/3481/R3-shadowing-failclosed.txt
#       go test -run '^TestAgreement3481ApplicableNotShadowed$' → 不遮蔽 + 无适用 + fail-closed token
#   r4  docs/evidence/3481/R4-regression.txt
#       go build ./... + go test -run '^TestAgreement3428' → 编译与 #3428 既有定向回归 token
#   r5  docs/evidence/3481/R5-docs.txt
#       docs/spec/api/api.md §6.18 静态断言 → 选择顺序与不遮蔽规则 token
#   r6  docs/evidence/3481/R6-mutation.txt
#       注错（return aTier -> return bTier）→ R1 用例必红；恢复 → 必绿
#
# 约定：
#   * 首行 provenance（verify_lib_provenance）、末行 RESULT（verify_lib_finish 对账）。
#   * 每个模式只写自己的 artifact（先落 tmp/ 再 cp，避免 tracked 截断造成 dirty）。
#   * 重命令经 heavy-run.sh 持 host 锁（单条命令粒度，不包住整批）。
#   * verify_lib_finish 每次对账全部 6 行：首遍必有部分行 FAIL（预期，D7）；
#     以第二遍（产物齐备、树干净）为验收值。
# =============================================================================
set -uo pipefail

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-6]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|..|r6> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3481
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# #3436 B01: fix commit is an immutable pin（#3434 同口径）；禁止由历史反推。
FIX_COMMIT_PIN="d7a55d3b84731c41c2467b385eb5d65fe31b7052"
FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${FIX_REF}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: FIX_REF not resolvable: $FIX_REF" >&2; exit 2; }

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

# 测试库参数：优先 backend/.env（与后端同一份配置）；缺失时用环境变量兜底。
if [ -f backend/.env ]; then
  set -a
  # shellcheck disable=SC1091
  . backend/.env
  set +a
fi
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-5432}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-tune_secret_2026}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
RESTORE_PENDING=0
restore_tracked() {
  if [ "${RESTORE_PENDING:-0}" = "1" ]; then
    RESTORE_PENDING=0
    [ -f "$WORK/agreement.go.bak" ] && cp "$WORK/agreement.go.bak" "$REPO/backend/handlers/agreement.go"
  fi
  rm -rf "$WORK"
}
trap restore_tracked EXIT

# emit_bare <file> — 把 `#3481 NAME=VALUE` 行转成契约 token 行 `NAME=VALUE`。
emit_bare() {
  local file="$1" name value line
  while IFS= read -r line; do
    name="${line%% *}"
    value="${line#* }"
    [ -n "$name" ] && [ -n "$value" ] || continue
    printf '%s=%s\n' "$name" "$value"
  done < <(grep -oE '#3481 [A-Za-z0-9_]+=[A-Za-z0-9_]+' "$file" 2>/dev/null \
    | sed 's/^#3481 //' | awk -F= '!seen[$1]++ {print $1" "$2}')
}

go_test_run() { # go_test_run <label> <regex>
  local label="$1" regex="$2" out="$WORK/$1.log" rc=0
  ( cd backend && heavy go test ./handlers -run "$regex" -count=1 -v ) > "$out" 2>&1 || rc=$?
  printf '# --- cd backend && go test ./handlers -run %s -count=1 -v (exit=%s) ---\n' "$regex" "$rc"
  emit_bare "$out"
  return 0
}

write_artifact() { # write_artifact <mode> <body-file>
  local mode="$1" body="$2" target
  case "$mode" in
    r1) target="$OUT_DIR/R1-tier-priority.txt" ;;
    r2) target="$OUT_DIR/R2-tie-determinism.txt" ;;
    r3) target="$OUT_DIR/R3-shadowing-failclosed.txt" ;;
    r4) target="$OUT_DIR/R4-regression.txt" ;;
    r5) target="$OUT_DIR/R5-docs.txt" ;;
    r6) target="$OUT_DIR/R6-mutation.txt" ;;
  esac
  {
    verify_lib_provenance "$ISSUE"
    cat "$body"
  } > "$WORK/final-$mode.txt"
  cp "$WORK/final-$mode.txt" "$target"
  # 对本合同全部 6 行对账，并把 VERIFY_* / RESULT 行追加进 artifact（#3046）。
  verify_lib_finish "$ISSUE" >> "$target" || RC=1
}

run_r1() { go_test_run r1 '^TestAgreement3481TierPriority$'; }
run_r2() { go_test_run r2 '^TestAgreement3481TieDeterminism$'; }
run_r3() { go_test_run r3 '^TestAgreement3481ApplicableNotShadowed$'; }

run_r4() {
  local build_rc=0 test_rc=0
  printf '# --- cd backend && go build ./... ---\n'
  ( cd backend && heavy go build ./... ) > "$WORK/r4-build.log" 2>&1 || build_rc=$?
  printf 'build.exit=%s\n' "$build_rc"
  printf '# --- cd backend && go test ./handlers -run ^TestAgreement3428 -count=1 -v ---\n'
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3428' -count=1 -v ) > "$WORK/r4-test.log" 2>&1 || test_rc=$?
  printf 'test.exit=%s\n' "$test_rc"
  printf 'R4_BUILD_EXIT=%s\n' "$build_rc"
  printf 'R4_EXISTING_3428_EXIT=%s\n' "$test_rc"
  printf 'R4_DONE=1\n'
}

run_r5() {
  local doc="docs/spec/api/api.md" sel=0 shadow=0
  printf '# --- static contract assertions: %s §6.18 ---\n' "$doc"
  if grep -Fq '档位模板优先于 `all`' "$doc" \
    && grep -Fq 'enabled_at DESC（NULL 最后）' "$doc" \
    && grep -Fq 'version DESC' "$doc"; then
    sel=1
  fi
  if grep -Fq '不遮蔽仍适用的候选' "$doc"; then
    shadow=1
  fi
  printf 'doc.selection_order=%s\n' "$sel"
  printf 'doc.shadow_rule=%s\n' "$shadow"
  printf 'R5_SELECTION_ORDER_DOC=%s\n' "$sel"
  printf 'R5_SHADOW_RULE_DOC=%s\n' "$shadow"
  printf 'R5_DONE=1\n'
}

run_r6() {
  local src="backend/handlers/agreement.go" bak="$WORK/agreement.go.bak"
  local target='return aTier'
  local before after count red_rc=0 green_rc=0 applied=0 restored=0
  cp "$src" "$bak"
  RESTORE_PENDING=1
  before="$(sha256sum "$src" | awk '{print $1}')"
  count="$(grep -cF -- "$target" "$src" || true)"
  printf '# --- mutation: 档位优先比较器 return aTier -> return bTier（命中数=%s） ---\n' "$count"
  if [ "$count" = "1" ]; then
    sed -i 's/return aTier/return bTier/' "$src"
    applied=1
  fi
  printf 'mutation.applied=%s\n' "$applied"
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3481TierPriority$' -count=1 -v ) > "$WORK/r6-red.log" 2>&1 || red_rc=$?
  printf '# --- cd backend && go test ./handlers -run ^TestAgreement3481TierPriority$ -count=1 -v (mutated exit=%s) ---\n' "$red_rc"
  cp "$bak" "$src"
  RESTORE_PENDING=0
  after="$(sha256sum "$src" | awk '{print $1}')"
  [ "$before" = "$after" ] && restored=1
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3481TierPriority$' -count=1 -v ) > "$WORK/r6-green.log" 2>&1 || green_rc=$?
  printf '# --- cd backend && go test ./handlers -run ^TestAgreement3481TierPriority$ -count=1 -v (restored exit=%s) ---\n' "$green_rc"

  printf 'R6_MUTATION_APPLIED=%s\n' "$applied"
  if [ "$red_rc" != "0" ]; then printf 'R6_RED=1\n'; else printf 'R6_RED=0\n'; fi
  printf 'R6_RESTORED=%s\n' "$restored"
  if [ "$green_rc" = "0" ]; then printf 'R6_GREEN=1\n'; else printf 'R6_GREEN=0\n'; fi
  printf 'R6_DONE=1\n'
}

RC=0
for mode in "${MODES[@]}"; do
  body="$WORK/body-$mode.txt"
  case "$mode" in
    r1|r2|r3|r4|r5|r6) "run_$mode" > "$body" ;;
  esac
  write_artifact "$mode" "$body"
done

verify_lib_finish "$ISSUE" || RC=1
exit "$RC"
