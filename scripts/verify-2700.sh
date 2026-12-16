#!/usr/bin/env bash
# #2700 证据生成器 — 3 处 catch 裸透传收敛到 userFacingErrorMessage（断网不再弹 ASCII 技术串）。
#
# 用法：bash scripts/verify-2700.sh <r1|r2|r3|r4>
#   r1  docs/evidence/2700/R1-red.txt    修前基线（首个 fix 的父提交）仍为 3 处裸透传，fallback 文案逐条对得上
#   r2  docs/evidence/2700/R2-green.txt  修后清零 + 全站护栏（verify-2612.sh gate）+ 接线守卫（node --test）
#   r3  docs/evidence/2700/R3-lint.txt   两个改动文件 + 新增接线测试的 ESLint（error=0）
#   r4  docs/evidence/2700/R4-build.txt  frontend-pc 生产构建（经 scripts/heavy-run.sh 取 host 锁）
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix 40 位> # dirty=<bool>`
# （dirty 排除 docs/evidence/2700/ 与 tmp/），末行 `# RESULT=PASS|FAIL`。
#
# 判定口径唯一实现 = scripts/scan-catch-guard-2609.sh（本脚本只消费，不改口径）；
# 全站护栏 = scripts/verify-2612.sh gate（#2612 锁定；本脚本同样只消费）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="f5d0098ae0c2d9207c33048f2ab2e20fa3c2d0c4"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="f5d0098ae0c2d9207c33048f2ab2e20fa3c2d0c4"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)" || {
  echo "FATAL: not inside a git repository" >&2
  exit 2
}
cd "$REPO" || exit 2
mkdir -p "$REPO/tmp"

ISSUE=2700
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"
mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
HEAD_SHA="$(git rev-parse HEAD)"

if [ -z "${FIX_COMMIT:-}" ]; then
  FIX_COMMIT="${FIX_COMMIT:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_COMMIT:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || {
  echo "FATAL: fix commit not ancestor of HEAD" >&2
  exit 3
}
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"

DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ':(exclude)tmp')" ]; then
  DIRTY=true
fi
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
TREE_LINE="# tree=$HEAD_SHA"

SCANNER="scripts/scan-catch-guard-2609.sh"
GLOBAL_GATE="scripts/verify-2612.sh"
WIRING_TEST="tests/catchGuardWiring-2700.test.mjs"
PROFILE="src/pages/merchant/MerchantProfile.jsx"
MANAGEMENT="src/pages/MerchantManagement.jsx"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# node v22（计划 Decision Lock）：优先 22.22.3，其次任一 v22.*；无 v22 则记 RISK + 失败（不静默跳过）。
NODE_BIN=""
if [ -x "$HOME/.nvm/versions/node/v22.22.3/bin/node" ]; then
  NODE_BIN="$HOME/.nvm/versions/node/v22.22.3/bin"
else
  NODE_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22.*/bin 2>/dev/null | sort -V | tail -1)"
fi
if [ -n "$NODE_BIN" ]; then
  export PATH="$NODE_BIN:$PATH"
fi
NODE_VERSION="$(node -v 2>/dev/null || echo missing)"

val() { # <log> <key>
  sed -n "s/^$2=//p" "$1" | tail -1
}

require_tokens() { # <log> tok...
  local log="$1"
  shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
}

LOG="$REPO/tmp/verify-2700-${MODE}.log"
: > "$LOG"
RC=0
ART=""
NAME=""

case "$MODE" in
  r1)
    NAME="R1-red.txt"
    # 修前快照 = 最早 fix(issue-2700) 提交的父提交（工作树保持在 fix commit，不动）。
    BASE_REF="${BASE_REF:-$(git rev-parse "${FIX_FIRST_PIN}^" 2>/dev/null || true)}"
    if [ -z "$BASE_REF" ]; then
      { printf '%s\n%s\n' "$PROV" "$TREE_LINE"
        echo "BASE_REF="
        echo "FATAL: cannot resolve BASE_REF (first fix(issue-$ISSUE) commit not found)"
        echo "# RESULT=FAIL"
      } > "$LOG"
      RC=1
    else
      git merge-base --is-ancestor "$BASE_REF" "$HEAD_SHA" || {
        echo "FATAL: BASE_REF not ancestor of HEAD" >&2
        exit 3
      }
      SCAN_OUT="$REPO/tmp/verify-2700-r1-scan.out"
      bash "$SCANNER" --table --base "$BASE_REF" > "$SCAN_OUT" 2>&1
      SCAN_EXIT=$?
      RED_SITES="$(val "$SCAN_OUT" PRE_SITES)"
      RED_FILES="$(val "$SCAN_OUT" PRE_FILES)"
      RED_T3="$(val "$SCAN_OUT" TIER_T3_SUM)"
      RED_ROWS="$(grep -c $'^ROW\t' "$SCAN_OUT" || true)"
      [ -n "$RED_ROWS" ] || RED_ROWS=0
      row_fallback() { # <file>
        awk -F'\t' -v f="$1" '$1=="ROW" && $2==f { sub(/^fallback=/, "", $6); print $6; exit }' "$SCAN_OUT"
      }
      FB_MANAGEMENT="$(row_fallback frontend-pc/src/pages/MerchantManagement.jsx)"
      FB_PROFILE_LOAD="$(awk -F'\t' '$1=="ROW" && $2=="frontend-pc/src/pages/merchant/MerchantProfile.jsx" { n++; if (n==1) { sub(/^fallback=/, "", $6); print $6 } }' "$SCAN_OUT")"
      FB_PROFILE_SAVE="$(awk -F'\t' '$1=="ROW" && $2=="frontend-pc/src/pages/merchant/MerchantProfile.jsx" { n++; if (n==2) { sub(/^fallback=/, "", $6); print $6 } }' "$SCAN_OUT")"
      {
        printf '%s\n%s\n' "$PROV" "$TREE_LINE"
        echo "SCAN_CMD=bash $SCANNER --table --base $BASE_REF"
        echo "BASE_REF=$BASE_REF"
        printf '%s\n' "--- scanner table (pre-fix snapshot) ---"
        cat "$SCAN_OUT"
        echo "--- derived ---"
        echo "SCAN_EXIT=$SCAN_EXIT"
        echo "RED_SITES=$RED_SITES"
        echo "RED_FILES=$RED_FILES"
        echo "RED_T3=$RED_T3"
        echo "RED_ROWS=$RED_ROWS"
        echo "RED_ROW_FALLBACK_MANAGEMENT=$FB_MANAGEMENT"
        echo "RED_ROW_FALLBACK_PROFILE_LOAD=$FB_PROFILE_LOAD"
        echo "RED_ROW_FALLBACK_PROFILE_SAVE=$FB_PROFILE_SAVE"
      } > "$LOG" 2>&1
      require_tokens "$LOG" \
        'SCAN_EXIT=0' 'RED_SITES=3' 'RED_FILES=2' 'RED_T3=3' 'RED_ROWS=3' \
        'UNCLASSIFIED_ROWS=0' 'FALLBACK_ASCII_LEAK=0' 'NO_FALLBACK_ROWS=0' \
        'RED_ROW_FALLBACK_MANAGEMENT=操作失败' \
        'RED_ROW_FALLBACK_PROFILE_LOAD=读取商户资料失败' \
        'RED_ROW_FALLBACK_PROFILE_SAVE=保存失败' || RC=1
    fi
    ;;

  r2)
    NAME="R2-green.txt"
    POST_TABLE="$REPO/tmp/verify-2700-r2-table.out"
    POST_SUM="$REPO/tmp/verify-2700-r2-summary.out"
    GATE_OUT="$REPO/tmp/verify-2700-r2-gate.out"
    WIRE_OUT="$REPO/tmp/verify-2700-r2-wiring.out"

    bash "$SCANNER" --table > "$POST_TABLE" 2>&1
    TABLE_EXIT=$?
    bash "$SCANNER" > "$POST_SUM" 2>&1
    SUM_EXIT=$?
    bash "$GLOBAL_GATE" gate > "$GATE_OUT" 2>&1
    GATE_EXIT=$?
    ( cd "$REPO/frontend-pc" && node --test "$WIRING_TEST" ) > "$WIRE_OUT" 2>&1
    WIRE_EXIT=$?

    GREEN_SITES="$(val "$POST_TABLE" PRE_SITES)"
    GREEN_FILES="$(val "$POST_TABLE" PRE_FILES)"
    CATCH_SITES="$(val "$POST_SUM" CATCH_SITES)"
    CATCH_RAW="$(val "$POST_SUM" CATCH_RAW)"
    CATCH_GUARDED="$(val "$POST_SUM" CATCH_GUARDED)"
    CATCH_FALLBACK_OK="$(val "$POST_SUM" CATCH_FALLBACK_OK)"
    CATCH_NETWORK_FALLBACK="$(val "$POST_SUM" CATCH_NETWORK_FALLBACK)"
    WIRING_SITES="$(sed -n 's/^# WIRING_SITES=//p' "$WIRE_OUT" | tail -1)"
    WIRING_RAW="$(sed -n 's/^# WIRING_RAW=//p' "$WIRE_OUT" | tail -1)"
    WIRING_PASS=0
    if [ "$WIRE_EXIT" = "0" ] && grep -Fq '# fail 0' "$WIRE_OUT" && grep -Fq '# pass 3' "$WIRE_OUT"; then
      WIRING_PASS=1
    fi
    GATE_2612="FAIL"
    if [ "$GATE_EXIT" = "0" ] && grep -Fq 'RESULT: PASS (gate)' "$GATE_OUT"; then
      GATE_2612="PASS"
    fi

    {
      printf '%s\n%s\n' "$PROV" "$TREE_LINE"
      echo "NODE_VERSION=$NODE_VERSION"
      echo "--- scanner --table (post-fix working tree) ---"
      cat "$POST_TABLE"
      echo "--- scanner summary (post-fix working tree) ---"
      cat "$POST_SUM"
      echo "--- verify-2612.sh gate ---"
      cat "$GATE_OUT"
      echo "--- catchGuardWiring-2700.test.mjs ---"
      cat "$WIRE_OUT"
      echo "--- derived ---"
      echo "TABLE_EXIT=$TABLE_EXIT"
      echo "SUM_EXIT=$SUM_EXIT"
      echo "GREEN_SITES=$GREEN_SITES"
      echo "GREEN_FILES=$GREEN_FILES"
      echo "CATCH_SITES=$CATCH_SITES"
      echo "CATCH_RAW=$CATCH_RAW"
      echo "CATCH_GUARDED=$CATCH_GUARDED"
      echo "CATCH_FALLBACK_OK=$CATCH_FALLBACK_OK"
      echo "CATCH_NETWORK_FALLBACK=$CATCH_NETWORK_FALLBACK"
      echo "GATE_2612=$GATE_2612"
      echo "WIRING_SITES=$WIRING_SITES"
      echo "WIRING_RAW=$WIRING_RAW"
      echo "WIRING_PASS=$WIRING_PASS"
    } > "$LOG" 2>&1

    require_tokens "$LOG" \
      'TABLE_EXIT=0' 'SUM_EXIT=0' \
      'GREEN_SITES=0' 'GREEN_FILES=0' \
      'CATCH_SITES=128' 'CATCH_RAW=0' 'CATCH_GUARDED=128' \
      'CATCH_FALLBACK_OK=128' 'CATCH_NETWORK_FALLBACK=1' \
      'GATE_2612=PASS' 'WIRING_SITES=3' 'WIRING_RAW=0' 'WIRING_PASS=1' \
      '# pass 3' '# fail 0' || RC=1
    ;;

  r3)
    NAME="R3-lint.txt"
    LINT_LOG="$REPO/tmp/verify-2700-r3-eslint.out"
    ( cd "$REPO/frontend-pc" && npx eslint "$PROFILE" "$MANAGEMENT" "$WIRING_TEST" ) > "$LINT_LOG" 2>&1
    LINT_EXIT=$?
    LINT_ERRORS="$(sed -n 's/.*(\([0-9]\+\) errors\?.*/\1/p' "$LINT_LOG" | tail -1)"
    if [ -z "$LINT_ERRORS" ]; then
      # 无汇总行 = 无任何问题（eslint 静默成功）。
      LINT_ERRORS=0
    fi
    {
      printf '%s\n%s\n' "$PROV" "$TREE_LINE"
      echo "NODE_VERSION=$NODE_VERSION"
      echo "LINT_CMD=cd frontend-pc && npx eslint $PROFILE $MANAGEMENT $WIRING_TEST"
      cat "$LINT_LOG"
      echo "LINT_EXIT=$LINT_EXIT"
      echo "LINT_ERRORS=$LINT_ERRORS"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'LINT_EXIT=0' 'LINT_ERRORS=0' || RC=1
    if [ -z "$NODE_BIN" ]; then
      echo "RISK:no-node-v22 (NODE_VERSION=$NODE_VERSION)" >> "$LOG"
      RC=1
    fi
    ;;

  r4)
    NAME="R4-build.txt"
    BUILD_LOG="$REPO/tmp/verify-2700-r4-build.out"
    ( cd "$REPO/frontend-pc" && "$HEAVY_RUN" --timeout 1800 -- npm run build ) > "$BUILD_LOG" 2>&1
    PC_BUILD=$?
    BUILD_DONE=0
    grep -Fq '✓ built in' "$BUILD_LOG" && BUILD_DONE=1
    {
      printf '%s\n%s\n' "$PROV" "$TREE_LINE"
      echo "NODE_VERSION=$NODE_VERSION"
      echo "BUILD_CMD=cd frontend-pc && npm run build (via heavy-run.sh)"
      tail -12 "$BUILD_LOG"
      echo "PC_BUILD=$PC_BUILD"
      echo "BUILD_DONE=$BUILD_DONE"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'PC_BUILD=0' 'BUILD_DONE=1' || RC=1
    if [ -z "$NODE_BIN" ]; then
      echo "RISK:no-node-v22 (NODE_VERSION=$NODE_VERSION)" >> "$LOG"
      RC=1
    fi
    ;;
esac

if [ "$RC" != "0" ]; then
  echo "# RESULT=FAIL" >> "$LOG"
else
  echo "# RESULT=PASS" >> "$LOG"
fi

if [ -n "$NAME" ]; then
  ART="$OUT_DIR/$NAME"
  cp "$LOG" "$ART"
  echo "ARTIFACT=$ART" >&2
fi
tail -1 "$LOG" >&2
if [ "$RC" != "0" ]; then
  exit 1
fi
exit 0
