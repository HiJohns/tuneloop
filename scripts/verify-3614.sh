#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3614.sh — evidence runner for #3614
#   顾客注销请求字段可选化 + 注销页交互修订（只读手机号 / H5 保留密码框 / weapp 无密码框）
#
# 用法：
#   bash scripts/verify-3614.sh r1   # 后端 {} 注销成功（绑定/未绑定双夹具）
#   bash scripts/verify-3614.sh r2   # 后端可选字段非法非空值仍拒绝（40002/40923/42300/42900）
#   bash scripts/verify-3614.sh r3   # H5 页面渲染/交互（真实 render/fireEvent）
#   bash scripts/verify-3614.sh r4   # weapp 分支 + 阻断/错误/终态回归（真实 render/fireEvent）
#   bash scripts/verify-3614.sh r5   # ESLint + 定向 vitest + fresh H5/weapp 构建 + wxml 探针
#   bash scripts/verify-3614.sh r6   # 五份文档新口径与端点注册表静态断言
#   bash scripts/verify-3614.sh all  # 依次跑 r1..r6 两遍（第一遍落产物，第二遍对账）
#
# 约定（#3046）：
#   * source scripts/verify-lib.sh；首行 provenance（dirty 只统计产品代码，
#     排除 docs/evidence/3614 与 tmp），末行 RESULT: PASS|FAIL 由合同对账决定。
#   * 重命令逐条经 heavy-run.sh --scope host；不跑全量测试套件（P20）。
#   * Node 22（Taro v4 在 Node 24 下 `module is not defined`）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3614
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
SMOKE_3614="scripts/page-smoke/account-cancel-3614.test.jsx"
SMOKE_3169="scripts/page-smoke/account-cancel-3169.test.jsx"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

# fix commit 由 HEAD/FIX_REF 决定（不硬编码历史 commit）。
export FIX_REF="${FIX_REF:-HEAD}"

work_base="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp"
mkdir -p "$work_base" 2>/dev/null || true
WORK="$(mktemp -d "$work_base/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# Node 22（Taro v4 在 Node 24 下报 `module is not defined in ES module scope`）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    if [ -x "$cand" ]; then NODE_BIN="$cand"; break; fi
  done
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node v22 not found" >&2; exit 2; }
export PATH="$(dirname "$NODE_BIN"):$PATH"

heavy() {
  bash "$HEAVY_RUN" --scope host --timeout 1800 -- "$@"
}

BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计产品代码改动。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(git rev-parse "${FIX_REF}^{commit}" 2>/dev/null)" || return 2
  if [ "$FIX_REF" != "HEAD" ] && ! git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
    echo "ERROR: FIX_REF=$FIX_REF is not an ancestor of HEAD (stale artifact reference)" >&2
    return 2
  fi
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    MODE_FAIL=1
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

info() { printf '# %s\n' "$*" | tee -a "$BODY" >/dev/null; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick_token LOG TOKEN — 取日志中最后一次 `TOKEN=<int>`（go test 的 #3614 前缀或 vitest 输出）。
pick_token() {
  local log="$1" token="$2"
  grep -oE "(^|[^A-Za-z0-9_])${token}=[0-9]+" "$log" 2>/dev/null | tail -n 1 | sed -E "s/.*${token}=//"
}

# want_from_log TOKEN EXPECTED LOG — 匹配则写期望值，否则写实际值（或 0）并置红。
want_from_log() {
  local token="$1" expected="$2" log="$3" actual value
  actual="$(pick_token "$log" "$token")"
  value="${actual:-0}"
  emit "$token" "$value"
  if [ "$actual" != "$expected" ]; then
    info "MISMATCH $token expected=$expected actual=${actual:-<missing>}"
    MODE_FAIL=1
  fi
}

# want_rc TOKEN EXPECTED RC — 直接以退出码为观测值（0/1/...），非期望值置红。
want_rc() {
  local token="$1" expected="$2" actual="$3"
  emit "$token" "$actual"
  if [ "$actual" != "$expected" ]; then
    info "MISMATCH $token expected=$expected actual=$actual"
    MODE_FAIL=1
  fi
}

finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  mkdir -p "$(dirname "$artifact")"
  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$artifact"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  printf '%s\n' "$result_line" >> "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 15
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  # 本机 /tmp 是 tmpfs 且配额有限；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

run_go_test() { # <label> <package> <run-regex> <logfile>
  local label="$1" pkg="$2" selector="$3" log="$4" rc
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" >/dev/null || true
  cat "$log.clean" >> "$log.all"
  return "$rc"
}

run_vitest_cmd() { # <test-file> <tag> <logfile>
  local file="$1" tag="$2" log="$3" rc
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "$file" -t "$tag" --reporter=verbose ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '✓|×|R[0-9]_[A-Z0-9_]+=|Test Files|Tests ' "$log.clean" | tee -a "$BODY" >/dev/null || true
  return "$rc"
}

# ---------------------------------------------------------------------------
# r1 — 后端无字段注销成功
# ---------------------------------------------------------------------------
run_r1() {
  local log="$WORK/r1.log" rc
  test_db_env
  run_go_test R1 ./handlers '^TestAccountCancelNoRequiredFields3614$' "$log" || rc=$?
  rc="${rc:-0}"
  want_from_log R1_HTTP 200 "$log.clean"
  want_from_log R1_CODE 20000 "$log.clean"
  want_from_log R1_LOCAL_DELETED 1 "$log.clean"
  want_from_log R1_IAM_WRITES 1 "$log.clean"
  want_from_log R1_AUDIT_HAS_CREDENTIAL 0 "$log.clean"
  want_from_log R1_WX_UNBOUND_NO_BINDING 0 "$log.clean"
  want_from_log R1_WX_UNBOUND_BOUND 1 "$log.clean"
  want_from_log R1_BINDINGS_AFTER 0 "$log.clean"
  want_from_log R1_IAM_FINAL_STATUS 1 "$log.clean"
  want_from_log R1_OK 1 "$log.clean"
  if [ "$rc" != "0" ]; then
    info "go test exit=$rc"
    MODE_FAIL=1
  fi
  finish_artifact "$OUT_DIR/R1-backend-no-fields.txt"
}

# ---------------------------------------------------------------------------
# r2 — 后端可选字段非法非空值仍拒绝
# ---------------------------------------------------------------------------
run_r2() {
  local log="$WORK/r2.log" rc
  test_db_env
  run_go_test R2 ./handlers '^TestAccountCancelOptionalFieldValidation3614$' "$log" || rc=$?
  rc="${rc:-0}"
  want_from_log R2_MISMATCH_HTTP 400 "$log.clean"
  want_from_log R2_MISMATCH_CODE 40002 "$log.clean"
  want_from_log R2_WRONG_PASSWORD_HTTP 409 "$log.clean"
  want_from_log R2_WRONG_PASSWORD_CODE 40923 "$log.clean"
  want_from_log R2_LOCKED_HTTP 423 "$log.clean"
  want_from_log R2_LOCKED_CODE 42300 "$log.clean"
  want_from_log R2_THROTTLE_HTTP 429 "$log.clean"
  want_from_log R2_THROTTLE_CODE 42900 "$log.clean"
  want_from_log R2_ZERO_WRITES 1 "$log.clean"
  want_from_log R2_OK 1 "$log.clean"
  if [ "$rc" != "0" ]; then
    info "go test exit=$rc"
    MODE_FAIL=1
  fi
  finish_artifact "$OUT_DIR/R2-backend-optional-validation.txt"
}

# ---------------------------------------------------------------------------
# r3 — H5 渲染/交互（真实 render/fireEvent）
# ---------------------------------------------------------------------------
run_r3() {
  local log="$WORK/r3.log" rc=0
  run_vitest_cmd "$SMOKE_3614" AC3614-H5 "$log" || rc=$?
  want_from_log R3_H5_RENDER_ERRORS 0 "$log.clean"
  want_from_log R3_H5_CONFIRM_INPUT_ABSENT 1 "$log.clean"
  want_from_log R3_H5_PASSWORD_INPUT_PRESENT 1 "$log.clean"
  want_from_log R3_H5_MASKED_PHONE_VISIBLE 1 "$log.clean"
  want_from_log R3_H5_CONFIRM_HINT_VISIBLE 1 "$log.clean"
  want_from_log R3_H5_NO_PHONE_FALLBACK 1 "$log.clean"
  want_from_log R3_H5_NOTICE_ITEMS 4 "$log.clean"
  want_from_log R3_H5_SUBMIT_HEIGHT 48 "$log.clean"
  want_from_log R3_H5_REQUEST_ON_CLICK 1 "$log.clean"
  want_from_log R3_H5_BODY_NO_FORBIDDEN_FIELDS 1 "$log.clean"
  want_from_log R3_H5_TOKEN_CLEARED 1 "$log.clean"
  want_from_log R3_H5_TOAST_CALLS 1 "$log.clean"
  want_from_log R3_H5_HOME_RESET_CALLS 1 "$log.clean"
  want_from_log R3_H5_PRIOR_FORM_NEGATIVE 1 "$log.clean"
  want_rc R3_VITEST_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R3-h5-ui-render.txt"
}

# ---------------------------------------------------------------------------
# r4 — weapp 分支 + 阻断/错误/终态回归（真实 render/fireEvent）
# ---------------------------------------------------------------------------
run_r4() {
  local log="$WORK/r4.log" logw="$WORK/r4-weapp.log" logs="$WORK/r4-state.log"
  local rcw=0 rcs=0 rc=0
  : > "$log"
  run_vitest_cmd "$SMOKE_3614" AC3614-WEAPP "$logw" || rcw=$?
  run_vitest_cmd "$SMOKE_3614" AC3614-STATE "$logs" || rcs=$?
  cat "$logw.clean" "$logs.clean" > "$log.clean"
  if [ "$rcw" != "0" ]; then rc="$rcw"; elif [ "$rcs" != "0" ]; then rc="$rcs"; fi
  want_from_log R4_WEAPP_RENDER_ERRORS 0 "$log.clean"
  want_from_log R4_WEAPP_CONFIRM_INPUT_ABSENT 1 "$log.clean"
  want_from_log R4_WEAPP_PASSWORD_INPUT_ABSENT 1 "$log.clean"
  want_from_log R4_WEAPP_MASKED_PHONE_VISIBLE 1 "$log.clean"
  want_from_log R4_WEAPP_SUBMIT_BODY_EMPTY 1 "$log.clean"
  want_from_log R4_WEAPP_SUCCESS 1 "$log.clean"
  want_from_log R4_ORDERS_RENDERED 1 "$log.clean"
  want_from_log R4_ORDER_JUMP 1 "$log.clean"
  want_from_log R4_BILLS_RENDERED 1 "$log.clean"
  want_from_log R4_BILL_JUMP 1 "$log.clean"
  want_from_log R4_FORBIDDEN_NO_RETRY 1 "$log.clean"
  want_from_log R4_SERVER_ERROR_RETRY 1 "$log.clean"
  want_rc R4_VITEST_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R4-weapp-ui-blockers.txt"
}

# ---------------------------------------------------------------------------
# r5 — ESLint + 定向 vitest + fresh H5/weapp 构建 + wxml 探针
# ---------------------------------------------------------------------------
run_r5() {
  local eLog="$WORK/eslint.log" vLog="$WORK/vitest-r5.log" h5Log="$WORK/h5.log" waLog="$WORK/weapp.log"
  local eslint_rc=0 vitest_rc=0 h5_rc=0 weapp_rc=0 noUndef=0 raw=0

  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/eslint --no-ignore \
      src/pages/AccountCancel.jsx "$SMOKE_3614" "$SMOKE_3169" ) > "$eLog" 2>&1 || eslint_rc=$?
  strip_ansi "$eLog" > "$eLog.clean"
  tail -n 12 "$eLog.clean" | sed 's/^/# eslint /' | tee -a "$BODY" >/dev/null || true
  noUndef="$(grep -cE 'no-undef' "$eLog.clean" 2>/dev/null || true)"
  [ -n "$noUndef" ] || noUndef=0
  want_rc R5_ESLINT_EXIT 0 "$eslint_rc"
  want_rc R5_ESLINT_UNDEF 0 "$noUndef"

  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "$SMOKE_3614" "$SMOKE_3169" --reporter=verbose ) > "$vLog" 2>&1 || vitest_rc=$?
  strip_ansi "$vLog" > "$vLog.clean"
  grep -E 'Test Files|Tests |FAIL' "$vLog.clean" | tail -n 10 | sed 's/^/# vitest /' | tee -a "$BODY" >/dev/null || true
  want_rc R5_VITEST_EXIT 0 "$vitest_rc"

  rm -rf "$REPO/$FM/dist-h5" "$REPO/$FM/dist-weapp" 2>/dev/null || true
  ( cd "$REPO/$FM" && heavy npm run build:h5 ) > "$h5Log" 2>&1 || h5_rc=$?
  strip_ansi "$h5Log" | tail -n 8 | sed 's/^/# h5 /' | tee -a "$BODY" >/dev/null || true
  want_rc R5_H5_BUILD_EXIT 0 "$h5_rc"

  ( cd "$REPO/$FM" && heavy npm run build:weapp ) > "$waLog" 2>&1 || weapp_rc=$?
  strip_ansi "$waLog" | tail -n 8 | sed 's/^/# weapp /' | tee -a "$BODY" >/dev/null || true
  want_rc R5_WEAPP_BUILD_EXIT 0 "$weapp_rc"

  if [ -d "$REPO/$FM/dist-weapp" ]; then
    raw="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      --include='*.wxml' "$REPO/$FM/dist-weapp" 2>/dev/null | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
  fi
  [ -n "$raw" ] || raw=0
  want_rc R5_WEAPP_RAW_HTML_COUNT 0 "$raw"
  finish_artifact "$OUT_DIR/R5-lint-build-regression.txt"
}

# ---------------------------------------------------------------------------
# r6 — 五份文档新口径 + 端点注册表（静态断言）
# ---------------------------------------------------------------------------
run_r6() {
  local api_doc="docs/spec/api/api.md"
  local ui_doc="docs/spec/ui/ui.md"
  local feat_doc="docs/spec/features.md"
  local life_doc="docs/ops/account-lifecycle.md"
  local diff_doc="docs/cases/h5-weapp-differences.md"
  local section="$WORK/ui-226.md"
  local api_ok=0 ui_ok=0 feat_ok=0 life_ok=0 diff_ok=0 no_old=0 ep_ok=0

  awk '/^### 2[.]26 /{f=1; print; next} f && /^### /{exit} f{print}' "$ui_doc" > "$section"
  info "ui_md_section=2.26 lines=$(wc -l < "$section" | tr -d ' ')"

  if grep -qF 'POST /api/user/account/cancel' "$api_doc" \
    && grep -qF '`confirm_text` 与 `password` 均为可选字段' "$api_doc" \
    && grep -qF '空请求 `{}` 可直接注销' "$api_doc" \
    && grep -qF '非空时仍必须等于「注销账号」' "$api_doc" \
    && grep -qF '无微信绑定账户不再要求必填密码' "$api_doc"; then
    api_ok=1
  fi

  if grep -qF 'data-testid="account-cancel-readonly-account"' "$section" \
    && grep -qF 'data-testid="account-cancel-confirm-hint"' "$section" \
    && grep -qF '将注销手机号' "$section" \
    && grep -qF '138****8926' "$section" \
    && grep -qF '未获取到手机号' "$section" \
    && grep -qF '登录密码输入框（H5）' "$section" \
    && grep -qF '不渲染' "$section" \
    && grep -qF 'A34' "$section" \
    && ! grep -qF '逐字确认输入框' "$section" \
    && ! grep -qF '密码必填条件' "$section"; then
    ui_ok=1
  fi

  if grep -qF '无需填写确认文本或登录密码' "$feat_doc" \
    && grep -qF '只读展示当前账号脱敏手机号' "$feat_doc" \
    && grep -qF 'A34' "$feat_doc"; then
    feat_ok=1
  fi

  if grep -qF '交互与契约修订（#3614' "$life_doc" \
    && grep -qF '不要求填写确认文本与密码' "$life_doc" \
    && grep -qF '请求体 `{}` 即可注销' "$life_doc" \
    && grep -qF '手机号/账号标识只展示、不提交、不参与后端定位' "$life_doc" \
    && grep -qF 'A34' "$life_doc"; then
    life_ok=1
  fi

  if grep -qF '| A34 |' "$diff_doc" \
    && grep -qF '注销账号页密码框（#3614）' "$diff_doc" \
    && grep -qF 'weapp 不显示密码输入框' "$diff_doc"; then
    diff_ok=1
  fi

  no_old=1
  local phrase
  for phrase in '无微信绑定的账户缺' '必须逐字等于' '两个输入框' '逐字确认输入框' \
    '密码必填条件' '请输入登录密码以确认注销' '请输入「注销账号」以确认'; do
    if grep -qF "$phrase" "$api_doc" "$ui_doc" "$feat_doc" "$life_doc" "$diff_doc" 2>/dev/null; then
      info "OLD_PHRASE_RESIDUE: $phrase"
      no_old=0
    fi
  done

  if ! bash scripts/api-endpoint-check.sh --extract > "$WORK/endpoints.txt" 2>/dev/null; then
    info "WARN: endpoint registry extraction failed"
    : > "$WORK/endpoints.txt"
  fi
  info "registry=$(grep -c . "$WORK/endpoints.txt" || true) endpoints"
  if grep -qx 'POST /api/user/account/cancel' "$WORK/endpoints.txt" \
    && grep -qx 'GET /api/users/me' "$WORK/endpoints.txt"; then
    ep_ok=1
  fi

  want_rc R6_DOC_API 1 "$api_ok"
  want_rc R6_DOC_UI 1 "$ui_ok"
  want_rc R6_DOC_FEATURES 1 "$feat_ok"
  want_rc R6_DOC_LIFECYCLE 1 "$life_ok"
  want_rc R6_DOC_H5WEAPP 1 "$diff_ok"
  want_rc R6_DOC_NO_OLD_REQUIRED 1 "$no_old"
  want_rc R6_ENDPOINT_IN_REGISTRY 1 "$ep_ok"
  finish_artifact "$OUT_DIR/R6-docs-sync.txt"
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
    r5) run_r5 ;;
    r6) run_r6 ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4 r5 r6; do
      printf '=== pass %s mode %s ===\n' "$pass" "$mode"
      MODE="$mode"
      run_mode || [ "$pass" = "1" ] || overall=1
    done
  done
  if [ "$overall" = "0" ]; then
    echo "ALL_MODES: PASS"
    exit 0
  fi
  echo "ALL_MODES: FAIL"
  exit 1
fi

run_mode
exit $?
