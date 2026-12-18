#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3604.sh — evidence runner for #3604
#   second_doc 复审批次驳回文案/弹窗按 kind 使用第二证件语义（不得出现身份证文案），
#   registration/identity 保持既有身份证/人脸口径，wire 五值枚举不变。
#
# 用法：bash scripts/verify-3604.sh <r1|r2|r3|r4|r5> [<row> ...]
#   r1 docs/evidence/3604/R1-backend-second-doc-reject.txt  后端 second_doc 驳回文案/通知/快照/历史 + 全 wire 码
#   r2 docs/evidence/3604/R2-registration-regression.txt    registration/identity 回归 + 编译/既有定向测试
#   r3 docs/evidence/3604/R3-reject-modal-dom.txt           PC 驳回弹窗真实 DOM（second_doc 2 项 / registration 5 项）
#   r4 docs/evidence/3604/R4-frontend-code-table.txt        前端纯函数/码表一致性 + 注入负例 + ESLint + PC 构建
#   r5 docs/evidence/3604/R5-docs.txt                       三份文档锚点静态计数
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish
#     对账；token 的唯一源是 docs/evidence/3604/plan.md 的 ## Evidence Contract）。
#   * 重命令（go test / Chromium+esbuild / node --test / ESLint / vite build）经
#     ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * go 用例日志经 scripts/go-test-guard.sh 判定确实执行用例（零用例判红）。
#   * Chromium 缺失 → exit 2（基础设施错误，不得当 PASS）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3604.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3604.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3604
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Go 测试环境（fresh worktree 无 backend/.env；测试库显式；临时目录在 home 盘避免 /tmp 配额）。
export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3604}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3604}"
export GIN_MODE=release
BUILD_ROOT="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
mkdir -p "$BUILD_ROOT/tmp"
export TMPDIR="$BUILD_ROOT/tmp"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"

# 证据产物自身（docs/evidence/<issue>/）与 tmp 不计入 dirty。
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }

token_of() { # <file> <NAME> [default]
  local file="$1" name="$2" def="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$def}"
}

measure() { # <json> <TOKEN> → 整数值，缺失/非法一律 '-'
  python3 - "$1" "$2" <<'PY'
import json
import sys

path, name = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
value = (data.get('measurements') or {}).get(name)
print(value if isinstance(value, int) and not isinstance(value, bool) else '-')
PY
}

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

R1_TOKENS=(
  S3604_SD_REJECT_STATUS S3604_SD_BATCH_TEXT_SECOND_DOC S3604_SD_NO_ID_CARD_COPY
  S3604_SD_NOTIFY_MATCHES S3604_SD_NOTIFY_NO_FACE_COPY S3604_SD_SNAPSHOT_MATCHES
  S3604_SD_HISTORY_MATCHES S3604_WIRE_CODES_UNCHANGED S3604_SD_ALL_CODES_NO_ID_CARD
)

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3604 R1：second_doc 驳回 id_photo_unclear → 批次/通知/快照/历史同源第二证件文案（无身份证文案）；全 5 wire 码映射无身份证文案"
  local log="$WORK/go-r1.log" rc guard_rc=0 token
  ( cd "$REPO/backend" && heavy go test ./handlers -v -count=1 -timeout 15m \
      -run '^TestFaceReviewSecondDoc3604_(RejectSemantics|AllWireCodes)$' ) > "$log" 2>&1
  rc=$?
  if bash "$REPO/scripts/go-test-guard.sh" --log "$log" "verify-3604 r1" > "$WORK/guard.out" 2>&1; then
    cat "$WORK/guard.out"
  else
    cat "$WORK/guard.out"
    guard_rc=1
  fi
  grep -E '^(ok |FAIL|--- (PASS|FAIL): )' "$log" | tail -30 || true

  if [ "$rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# go: /'
    for token in "${R1_TOKENS[@]}"; do emit "$token" "-"; done
    emit S3604_SD_TEST_EXIT "$rc"
  else
    for token in "${R1_TOKENS[@]}"; do emit "$token" "$(token_of "$log" "$token" 0)"; done
    emit S3604_SD_TEST_EXIT 0
  fi
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3604 R2：registration/identity 回归（文案/通知/快照逐字不变）+ go build + 既有 face-review 定向测试"
  local log="$WORK/go-r2-target.log" reglog="$WORK/go-r2-existing.log"
  local rc1 rc2 g1=0 g2=0 build_rc=0 regression_exit=0 token

  ( cd "$REPO/backend" && heavy go test ./handlers -v -count=1 -timeout 15m \
      -run '^TestFaceReviewSecondDoc3604_RegistrationRegression$' ) > "$log" 2>&1
  rc1=$?
  bash "$REPO/scripts/go-test-guard.sh" --log "$log" "verify-3604 r2 target" > "$WORK/guard1.out" 2>&1 || g1=1
  grep -E '^(ok |FAIL|--- (PASS|FAIL): )' "$log" | tail -20 || true

  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -timeout 15m \
      -run '^(TestFaceReview_(Approve|Reject|SecondDoc)|TestFaceReviewRejectReason_.*|TestFaceReviewNotify3545_.*|TestFaceReviewNameCheck_.*)$' ) > "$reglog" 2>&1
  rc2=$?
  bash "$REPO/scripts/go-test-guard.sh" --log "$reglog" "verify-3604 r2 existing" > "$WORK/guard2.out" 2>&1 || g2=1
  grep -E '^(ok |FAIL)' "$reglog" | tail -10 || true

  if [ "$rc1" -ne 0 ] || [ "$g1" -ne 0 ] || [ "$rc2" -ne 0 ] || [ "$g2" -ne 0 ]; then
    tail -30 "$log" | sed 's/^/# go: /'
    tail -30 "$reglog" | sed 's/^/# go-reg: /'
    regression_exit=1
    for token in S3604_REG_BATCH_TEXT_UNCHANGED S3604_REG_NOTIFY_UNCHANGED \
                 S3604_REG_SNAPSHOT_UNCHANGED S3604_IDENTITY_TEXT_UNCHANGED; do
      emit "$token" "-"
    done
  else
    for token in S3604_REG_BATCH_TEXT_UNCHANGED S3604_REG_NOTIFY_UNCHANGED \
                 S3604_REG_SNAPSHOT_UNCHANGED S3604_IDENTITY_TEXT_UNCHANGED; do
      emit "$token" "$(token_of "$log" "$token" 0)"
    done
  fi

  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  build_rc=$?
  printf '# --- cd backend && go build ./... (exit=%s) ---\n' "$build_rc"
  tail -n 5 "$WORK/build.log" | sed 's/^/# build: /' || true
  emit S3604_GO_BUILD_EXIT "$build_rc"
  emit S3604_REGRESSION_EXIT "$regression_exit"
  verify_lib_finish "$ISSUE"
}

R3_TOKENS=(
  S3604_DOM_SD_LABEL_SECOND_DOC S3604_DOM_SD_NO_ID_CARD_COPY
  S3604_DOM_SD_SUBMIT_NO_REASON S3604_DOM_SD_PAYLOAD S3604_DOM_REG_ID_CARD_LABEL_KEPT
  S3604_DOM_RENDER_ERRORS S3604_DOM_NEG_KIND_FILTER_RED
)

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3604 R3：PC 驳回弹窗真实 DOM——second_doc 仅 2 项（无身份证文案）且空原因可提交 payload 正确；registration 5 项保留；绕过 kind 过滤的植入负例被判红"
  local node_bin log="$WORK/r3.log" measure_file="$WORK/r3.json" rc token
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3604.mjs reject > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3604.mjs reject (exit=%s) ---\n' "$rc"
  grep -E '^(HARNESS_OK|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" || true
  if [ "$rc" = "2" ]; then
    echo "CHROMIUM_NOT_FOUND: chromium missing (infrastructure error, not PASS)"
    return 2
  fi
  if [ "$rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# dom: /'
    emit S3604_DOM_SD_OPTION_COUNT "-"
    emit S3604_DOM_REG_OPTION_COUNT "-"
    for token in "${R3_TOKENS[@]}"; do emit "$token" "-"; done
  else
    emit S3604_DOM_SD_OPTION_COUNT "$(measure "$measure_file" S3604_DOM_SD_OPTION_COUNT)"
    emit S3604_DOM_REG_OPTION_COUNT "$(measure "$measure_file" S3604_DOM_REG_OPTION_COUNT)"
    for token in "${R3_TOKENS[@]}"; do emit "$token" "$(measure "$measure_file" "$token")"; done
  fi
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3604 R4：前端纯函数/码表一致性（含 2 条注入负例）+ 既有前端测试 4 文件 + 定向 ESLint + PC 构建"
  local node_bin token_file="$WORK/tokens.txt" log="$WORK/r4.log" failed=0 rc token
  local test_file passed=0 undef build_rc
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  : > "$token_file"

  for test_file in tests/faceReviewSecondDoc-3604.test.mjs tests/faceReviewCheck-3298.test.mjs \
                   tests/faceReviewCheck-3547.test.mjs tests/faceReviewWiring-3298.test.mjs; do
    ( cd "$REPO/frontend-pc" && VERIFY_TOKEN_FILE="$token_file" heavy "$node_bin" --test "$test_file" ) >> "$log" 2>&1
    rc=$?
    printf '# --- node --test frontend-pc/%s (exit=%s) ---\n' "$test_file" "$rc"
    grep -E '^# (tests|pass|fail) ' "$log" | tail -3 || true
    if [ "$rc" = "0" ]; then
      passed=$((passed + 1))
    else
      failed=1
    fi
  done
  emit S3604_FE_NODE_TEST_FILES_PASSED "$passed"

  if [ "$failed" -ne 0 ]; then
    tail -50 "$log" | sed 's/^/# node: /'
    for token in S3604_FE_SD_OPTIONS_TWO S3604_FE_SD_NO_ID_CARD_LABEL \
                 S3604_FE_SD_LABELS_MATCH_BACKEND S3604_FE_REG_OPTIONS_FIVE \
                 S3604_FE_REG_COPY_UNCHANGED S3604_FE_NEG_KIND_TABLE_RED \
                 S3604_FE_NEG_LABEL_PARITY_RED; do
      emit "$token" "-"
    done
  else
    for token in S3604_FE_SD_OPTIONS_TWO S3604_FE_SD_NO_ID_CARD_LABEL \
                 S3604_FE_SD_LABELS_MATCH_BACKEND S3604_FE_REG_OPTIONS_FIVE \
                 S3604_FE_REG_COPY_UNCHANGED S3604_FE_NEG_KIND_TABLE_RED \
                 S3604_FE_NEG_LABEL_PARITY_RED; do
      emit "$token" "$(token_of "$token_file" "$token" 0)"
    done
  fi

  local eslint_json="$WORK/eslint.json"
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js \
      src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx src/utils/faceReviewCheck.js \
      --format json ) > "$eslint_json" 2> "$WORK/eslint.err"
  undef="$(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
print(sum(1 for entry in data for message in entry.get('messages', []) if message.get('ruleId') == 'no-undef'))
PY
)"
  printf '# eslint files=3 no-undef=%s\n' "$undef"
  emit S3604_FE_ESLINT_NO_UNDEF "$undef"

  local build_log="$WORK/build.log"
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$build_log" 2>&1
  build_rc=$?
  printf '# --- cd frontend-pc && vite build (exit=%s) ---\n' "$build_rc"
  tail -n 8 "$build_log" | sed 's/^/# build: /'
  emit S3604_FE_PC_BUILD_EXIT "$build_rc"
  verify_lib_finish "$ISSUE"
}

has_lit() { grep -Fq -- "$2" "$1" 2>/dev/null; }

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3604 R5：三份文档锚点（api/ui/cases 同步 second_doc 第二证件驳回口径，保留 registration 原口径）"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  local v=0

  v=0
  if has_lit "$api" '#3604' \
     && has_lit "$api" 'kind=second_doc' \
     && has_lit "$api" '第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片' \
     && has_lit "$api" 'wire 五值枚举不变'; then
    v=1
  fi
  emit S3604_DOC_API_KIND_COPY "$v"

  v=0
  if has_lit "$ui" '#3604' \
     && has_lit "$ui" 'kind=second_doc' \
     && has_lit "$ui" '仅提供 2 项' \
     && has_lit "$ui" '第二证件照片不清晰或不完整' \
     && has_lit "$ui" '不含「身份证」文案'; then
    v=1
  fi
  emit S3604_DOC_UI_KIND_COPY "$v"

  v=0
  if has_lit "$cases" '#3604 第二证件驳回语义' \
     && has_lit "$cases" '第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片' \
     && has_lit "$cases" 'wire `reject_code` 五值枚举不变' \
     && has_lit "$cases" 'kind=second_doc'; then
    v=1
  fi
  emit S3604_DOC_CASES_KIND_COPY "$v"

  v=0
  if has_lit "$api" '身份证照片不清晰或不完整' \
     && has_lit "$ui" '身份证照片不清晰或不完整' \
     && has_lit "$cases" '身份证照片不清晰或不完整' \
     && has_lit "$api" 'registration' && has_lit "$ui" 'registration' && has_lit "$cases" 'registration'; then
    v=1
  fi
  emit S3604_DOC_REG_KEPT "$v"

  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-backend-second-doc-reject.txt" ;;
    r2) artifact="$OUT_DIR/R2-registration-regression.txt" ;;
    r3) artifact="$OUT_DIR/R3-reject-modal-dom.txt" ;;
    r4) artifact="$OUT_DIR/R4-frontend-code-table.txt" ;;
    r5) artifact="$OUT_DIR/R5-docs.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  if [ "$rc" = "2" ]; then
    rc_all=2
  elif [ "$rc" != "0" ] && [ "$rc_all" = "0" ]; then
    rc_all=1
  fi
done

exit "$rc_all"
