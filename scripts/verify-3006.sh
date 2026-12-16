#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3006.sh — 证据生成器（#3006 核身页任何状态可退出 + 注册落地页不再强制核身）
#
# 行定义（Accepted Plan #3006 Rev 3 / D1–D11）：
#   r1  weapp 七个静态状态各有两个出口 + 点击导航 + 无出口负例控制
#                                        → docs/evidence/3006/R1-weapp-exits.txt
#   r2  H5 卡片态逃生入口不退化（#2202） → docs/evidence/3006/R2-h5-exit.txt
#   r3  注册/rebind 落地接线守卫 + 两条注入负例
#                                        → docs/evidence/3006/R3-rebind-landing.txt
#   r4  ui.md §2.6.2a-1 口径（禁全局 redirect / 仅履约入口拦截 / 任何状态可退出 / 5 类状态）
#                                        → docs/evidence/3006/R4-docs.txt
#
# 用法：bash scripts/verify-3006.sh r1|r2|r3|r4
# 产物：首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       末行 `# RESULT=PASS|FAIL`；dirty=true 判 FAIL；只输出 NAME=VALUE token
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="3139a89b81cb97172a1562bc3c2af775e15f9e56"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=3006
MOBILE_DIR="$REPO/frontend-mobile"
UI_DOC="$REPO/docs/spec/ui/ui.md"
EVIDENCE_DIR="docs/evidence/$ISSUE"
OUT_DIR="${OUT_DIR:-$REPO/$EVIDENCE_DIR}"; mkdir -p "$OUT_DIR"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

RC=0
LOG="$(mktemp "${TMPDIR:-/tmp}/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
RAW="$(mktemp "${TMPDIR:-/tmp}/verify-$ISSUE-$MODE-raw-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG" "$RAW"' EXIT
: > "$LOG"

finish() {
  local art="$OUT_DIR/$1"
  if [ "$DIRTY" = "true" ]; then
    echo "EVIDENCE_DIRTY: uncommitted changes outside $EVIDENCE_DIR" >&2
    RC=1
  fi
  if [ "$RC" = "0" ]; then printf '# RESULT=PASS\n' >> "$LOG"; else printf '# RESULT=FAIL\n' >> "$LOG"; fi
  { printf '%s\n' "$PROV"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fxq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

run_vitest() { # <test-file> <token-prefix-regex>
  (
    cd "$MOBILE_DIR" || exit 2
    source "$HOME/.nvm/nvm.sh" >/dev/null 2>&1 || true
    nvm use 22 >/dev/null 2>&1 || true
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$1"
  ) > "$RAW" 2>&1
  local rc=$?
  grep -E "$2" "$RAW" | sort -u >> "$LOG" || true
  if [ "$rc" != "0" ]; then
    echo "VITEST_EXIT=$rc" >> "$LOG"
    tail -30 "$RAW" | sed 's/^/vitest: /' >> "$LOG"
    RC=1
  else
    echo "VITEST_EXIT=0" >> "$LOG"
  fi
}

case "$MODE" in
r1)
  run_vitest "scripts/page-smoke/face-verify-exit-3006.test.jsx" '^(FY_[A-Z_]+=[0-9]+)$'
  if ! grep -Fxq 'FY_STATES=7' "$LOG"; then echo "R1_OK=0" >> "$LOG"; RC=1; else echo "R1_OK=1" >> "$LOG"; fi
  require_tokens "$LOG" "FY_STATES=7" "FY_EXIT_BACK=7" "FY_EXIT_PROFILE=7" \
    "FY_BACK_NAV=1" "FY_BACK_RELAUNCH=1" "FY_PROFILE_NAV=1" "FY_NEG_CONTROL_EMPTY=1" "R1_OK=1"
  finish "R1-weapp-exits.txt"
  ;;

r2)
  run_vitest "scripts/page-smoke/face-verify-exit-3006.test.jsx" '^(H5_[A-Z_]+=[0-9]+)$'
  if ! grep -Fxq 'H5_PROFILE_NAV=1' "$LOG"; then echo "R2_OK=0" >> "$LOG"; RC=1; else echo "R2_OK=1" >> "$LOG"; fi
  require_tokens "$LOG" "H5_EXIT_PROFILE=1" "H5_PROFILE_NAV=1" "R2_OK=1"
  finish "R2-h5-exit.txt"
  ;;

r3)
  run_vitest "scripts/page-smoke/rebind-landing-3006.test.jsx" '^(REBIND_[A-Z_]+=[0-9]+)$'
  if ! grep -Fxq 'REBIND_NO_NAV_RED=1' "$LOG"; then echo "R3_OK=0" >> "$LOG"; RC=1; else echo "R3_OK=1" >> "$LOG"; fi
  require_tokens "$LOG" "REBIND_FACE_VERIFY_HITS=0" "REBIND_HOME_SWITCH=1" \
    "REBIND_NAIVE_REDIRECT_RED=1" "REBIND_NO_NAV_RED=1" "R3_OK=1"
  finish "R3-rebind-landing.txt"
  ;;

r4)
  [ -f "$UI_DOC" ] || { echo "FATAL: ui.md missing" >&2; exit 3; }
  SECTION="$(awk '/^##### 2\.6\.2a-1 /{f=1} f&&/^#### 2\.6\.2b /{exit} f' "$UI_DOC")"
  printf '%s\n' "$SECTION" > "$RAW"

  # 1) 旧「全局拉回」口径必须消失，且必须显式禁止全局 redirect
  OLD_PULLBACK="$(grep -c '拉回（强制）' "$RAW" 2>/dev/null || true)"; OLD_PULLBACK="${OLD_PULLBACK:-0}"
  GLOBAL_PULLBACK="$(grep -c '全局拉回核身页' "$RAW" 2>/dev/null || true)"; GLOBAL_PULLBACK="${GLOBAL_PULLBACK:-0}"
  FORBID="$(grep -c '不得.*全局 .redirect.' "$RAW" 2>/dev/null || true)"; FORBID="${FORBID:-0}"
  echo "DOC_UI_OLD_PULLBACK_HITS=$OLD_PULLBACK" >> "$LOG"
  echo "DOC_UI_GLOBAL_PULLBACK_HITS=$GLOBAL_PULLBACK" >> "$LOG"
  if [ "$OLD_PULLBACK" = "0" ] && [ "$GLOBAL_PULLBACK" = "0" ] && [ "$FORBID" -ge 1 ]; then
    echo "DOC_UI_NO_FORCE_PULLBACK=1" >> "$LOG"
  else
    echo "DOC_UI_NO_FORCE_PULLBACK=0" >> "$LOG"; RC=1
  fi

  # 2) 门控只在履约入口（40310）
  if grep -q '40310' "$RAW" && grep -q '下单/支付' "$RAW"; then
    echo "DOC_UI_ORDER_ONLY_GATE=1" >> "$LOG"
  else
    echo "DOC_UI_ORDER_ONLY_GATE=0" >> "$LOG"; RC=1
  fi

  # 3) 任何状态可退出
  if grep -q '任何状态都必须有可见出口' "$RAW"; then
    echo "DOC_UI_ANY_STATE_EXIT=1" >> "$LOG"
  else
    echo "DOC_UI_ANY_STATE_EXIT=0" >> "$LOG"; RC=1
  fi

  # 4) 5 类状态关键字齐全（loading / status-only / 自动核身 / 桌面微信 / 相机采集）
  STATES=0
  for kw in 'loading' 'status-only' '自动核身' '桌面微信' '相机采集'; do
    grep -q -- "$kw" "$RAW" && STATES=$((STATES + 1))
  done
  echo "DOC_UI_EXIT_STATES=$STATES" >> "$LOG"
  [ "$STATES" = "5" ] || RC=1

  if [ "$RC" = "0" ]; then echo "R4_OK=1" >> "$LOG"; else echo "R4_OK=0" >> "$LOG"; fi
  require_tokens "$LOG" "DOC_UI_NO_FORCE_PULLBACK=1" "DOC_UI_ORDER_ONLY_GATE=1" \
    "DOC_UI_ANY_STATE_EXIT=1" "DOC_UI_EXIT_STATES=5" "R4_OK=1"
  finish "R4-docs.txt"
  ;;
esac
