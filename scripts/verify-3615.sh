#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3615.sh — evidence runner for #3615
#   顾客注销不再要求输入登录密码（后端 Optional password + 前端移除密码框）
#
# 用法：bash scripts/verify-3615.sh <r1|r2|r3|r4|all>
#   r1  docs/evidence/3615/R1-backend-no-password.txt
#       无微信绑定顾客仅提交 confirm_text → 200/20000 + 本地软删 + IAM 终态
#       deleted（生效写 1 次）+ SELF_CANCEL 审计 has_credential=false；
#       旧「缺密码 → 40002」行为消失；可选 password 旧路径与频控/锁定回归通过；
#       go build ./... + 编译冒烟（go test ./... -run '^$'）。
#   r2  docs/evidence/3615/R2-frontend-no-password.txt
#       vitest jsdom 真实 render( + fireEvent：页面无密码框/无「登录密码」文案、
#       请求体仅 confirm_text（无 password 键）、旧错误文案不存在、成功 toast。
#   r3  docs/evidence/3615/R3-regression-build.txt
#       ESLint（exit + no-undef 计数）+ 全文件 vitest 回归 + fresh build:h5 /
#       build:weapp + weapp wxml 原生 HTML 交互/媒体标签探针。
#   r4  docs/evidence/3615/R4-docs.txt
#       三份核心文档新口径命中 + 旧契约片段归零（静态 grep）。
#   all 依次跑 r1..r4，落四份产物后统一对账并写 RESULT 行。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3615），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 唯一源是计划 `## Evidence Contract`）。
#   * 重命令（go build/test、vitest、eslint、npm build:*）逐条经 heavy-run.sh
#     （host 锁只覆盖单条命令）。
#   * 不跑全量套件（P20）：只跑 -run 定向用例/编译冒烟与本单文件回归+构建。
#   * FIX_REF 默认为 HEAD（不硬编码历史 commit）。
#
# 测试库由环境提供（POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER /
#   POSTGRES_PASSWORD / TUNELOOP_TEST_DB），与 #3168/#3214/#3270 同口径的
#   一次性 15433 实例；数据库不可达时 go test 直接非 0（禁 skip）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3615
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
SMOKE_FILE="scripts/page-smoke/account-cancel-3169.test.jsx"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

export FIX_REF="${FIX_REF:-HEAD}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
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
  # 本机 /tmp 是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

# Node 22（Taro v4 在 Node 24 下报 `module is not defined in ES module scope`）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    if [ -x "$cand" ]; then NODE_BIN="$cand"; break; fi
  done
fi

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；整数或 `-`）。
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

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY" >/dev/null; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick3615 NAME LOG — 取用例最后一次输出的 `#3615 NAME=<int>`。
pick3615() {
  local name="$1" file="$2" value
  value="$(grep -oE "#3615 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

# pickhex NAME LOG — 取 `NAME=<int>`（前端 console.info token）。
pickhex() {
  local name="$1" file="$2" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

write_body_artifact() { # <artifact>
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$artifact"
}

# ---------------------------------------------------------------------------
# r1 — 后端：构建 + 编译冒烟 + 定向测试（真实生产路由 + 一次性测试库）
# ---------------------------------------------------------------------------
run_r1() {
  local artifact="$OUT_DIR/R1-backend-no-password.txt"
  local blog="$WORK/build.log" clog="$WORK/compile.log" tlog="$WORK/tests.log"
  local rc_build=1 rc_compile=1 rc_tests=1

  test_db_env

  ( cd "$REPO/backend" && heavy go build ./... ) > "$blog" 2>&1
  rc_build=$?
  strip_ansi "$blog" | tail -n 8 | sed 's/^/# build /' | tee -a "$BODY" >/dev/null
  info "go_build_exit=$rc_build"

  ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$clog" 2>&1
  rc_compile=$?
  strip_ansi "$clog" | tail -n 8 | sed 's/^/# compile /' | tee -a "$BODY" >/dev/null
  info "go_compile_exit=$rc_compile"

  ( cd "$REPO/backend" && heavy go test ./handlers \
      -run 'TestAccountCancelNoPassword3615|TestAccountCancelConfirmAndPassword3168|TestAccountCancelSuccess3168|TestAccountCancelWxBoundNoPassword3168|TestCancelLockout3270|TestAuthThrottleCancelAccountDimension3214' \
      -count=1 -v ) > "$tlog" 2>&1
  rc_tests=$?
  strip_ansi "$tlog" > "$tlog.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$tlog.clean" \
    | sed 's/^/# test /' | tee -a "$BODY" >/dev/null | tail -12
  info "go_tests_exit=$rc_tests"

  local name token value
  for name in HTTP CODE LOCAL_DELETED IAM_DELETED IAM_WRITES AUDIT_HAS_CREDENTIAL OLD_REQUIRED; do
    value="$(pick3615 "$name" "$tlog.clean")"
    emit "NO_PASSWORD_${name}" "$value" || true
  done
  emit BACKEND_BUILD_EXIT "$rc_build" || true
  emit BACKEND_COMPILE_EXIT "$rc_compile" || true
  emit BACKEND_TESTS_EXIT "$rc_tests" || true
  [ "$rc_build" = 0 ] && [ "$rc_compile" = 0 ] && [ "$rc_tests" = 0 ] || MODE_FAIL=1

  write_body_artifact "$artifact"
}

# ---------------------------------------------------------------------------
# r2 — 前端行为：#3615 渲染 + 请求体捕获
# ---------------------------------------------------------------------------
run_r2() {
  local artifact="$OUT_DIR/R2-frontend-no-password.txt"
  local log="$WORK/vitest-r2.log" rc=1
  if [ -n "${NODE_BIN:-}" ] && [ -x "$NODE_BIN" ]; then
    export PATH="$(dirname "$NODE_BIN"):$PATH"
    ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        "$SMOKE_FILE" -t '#3615 无密码注销' --reporter=verbose ) > "$log" 2>&1
    rc=$?
  else
    echo "ERROR: node v22 not found" > "$log"
    rc=2
  fi
  strip_ansi "$log" > "$log.clean"
  grep -E '✓|×|FRONTEND_[A-Z0-9_]+=|Test Files|Tests ' "$log.clean" \
    | sed 's/^/# vitest /' | tee -a "$BODY" >/dev/null | tail -20
  info "frontend_vitest_exit=$rc"

  local name value
  for name in FRONTEND_PASSWORD_INPUT_ABSENT FRONTEND_PASSWORD_LABEL_ABSENT \
      FRONTEND_REQUEST_NO_PASSWORD FRONTEND_REQUEST_CONFIRM_TEXT \
      FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT; do
    value="$(pickhex "$name" "$log.clean")"
    emit "$name" "$value" || true
  done
  emit FRONTEND_VITEST_EXIT "$rc" || true
  [ "$rc" = 0 ] || MODE_FAIL=1

  write_body_artifact "$artifact"
}

# ---------------------------------------------------------------------------
# r3 — 前端回归 + ESLint + fresh H5/weapp 构建 + wxml 原生标签探针
# ---------------------------------------------------------------------------
run_r3() {
  local artifact="$OUT_DIR/R3-regression-build.txt"
  local elog="$WORK/eslint.log" vlog="$WORK/vitest-all.log"
  local h5log="$WORK/h5.log" wlog="$WORK/weapp.log"
  local rc_lint=1 rc_undef=1 rc_vitest=1 rc_h5=1 rc_weapp=1 raw_html=1

  if [ -n "${NODE_BIN:-}" ] && [ -x "$NODE_BIN" ]; then
    export PATH="$(dirname "$NODE_BIN"):$PATH"

    ( cd "$REPO/$FM" && heavy ./node_modules/.bin/eslint --no-ignore \
        src/pages/AccountCancel.jsx "$SMOKE_FILE" ) > "$elog" 2>&1
    rc_lint=$?
    strip_ansi "$elog" | tail -n 20 | sed 's/^/# eslint /' | tee -a "$BODY" >/dev/null
    rc_undef="$(grep -cE 'no-undef' "$elog" 2>/dev/null || true)"
    [ -n "$rc_undef" ] || rc_undef=0
    info "eslint_exit=$rc_lint no_undef=$rc_undef"

    ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        "$SMOKE_FILE" --reporter=verbose ) > "$vlog" 2>&1
    rc_vitest=$?
    strip_ansi "$vlog" | grep -E '✓|×|Test Files|Tests ' | tail -n 20 \
      | sed 's/^/# vitest /' | tee -a "$BODY" >/dev/null
    info "full_file_vitest_exit=$rc_vitest"

    rm -rf "$REPO/$FM/dist-h5" "$REPO/$FM/dist-weapp" 2>/dev/null || true
    ( cd "$REPO/$FM" && heavy npm run build:h5 ) > "$h5log" 2>&1
    rc_h5=$?
    strip_ansi "$h5log" | tail -n 10 | sed 's/^/# h5 /' | tee -a "$BODY" >/dev/null
    info "h5_build_exit=$rc_h5"

    ( cd "$REPO/$FM" && heavy npm run build:weapp ) > "$wlog" 2>&1
    rc_weapp=$?
    strip_ansi "$wlog" | tail -n 10 | sed 's/^/# weapp /' | tee -a "$BODY" >/dev/null
    info "weapp_build_exit=$rc_weapp"

    if [ -d "$REPO/$FM/dist-weapp" ]; then
      raw_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
        --include='*.wxml' "$REPO/$FM/dist-weapp" 2>/dev/null \
        | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
      [ -n "$raw_html" ] || raw_html=0
    fi
  else
    info "node v22 not found"
  fi

  emit MOBILE_ESLINT_EXIT "$rc_lint" || true
  emit MOBILE_ESLINT_UNDEF "$rc_undef" || true
  emit MOBILE_VITEST_EXIT "$rc_vitest" || true
  emit MOBILE_H5_BUILD_EXIT "$rc_h5" || true
  emit MOBILE_WEAPP_BUILD_EXIT "$rc_weapp" || true
  emit WEAPP_RAW_HTML_COUNT "$raw_html" || true
  [ "$rc_lint" = 0 ] && [ "$rc_undef" = 0 ] && [ "$rc_vitest" = 0 ] \
    && [ "$rc_h5" = 0 ] && [ "$rc_weapp" = 0 ] && [ "$raw_html" = 0 ] || MODE_FAIL=1

  write_body_artifact "$artifact"
}

# ---------------------------------------------------------------------------
# r4 — 核心文档静态口径
# ---------------------------------------------------------------------------
run_r4() {
  local artifact="$OUT_DIR/R4-docs.txt"
  local api_doc="docs/spec/api/api.md"
  local ui_doc="docs/spec/ui/ui.md"
  local feat_doc="docs/spec/features.md"
  local doc_api=0 doc_ui=0 doc_features=0 old_hits=0

  if grep -qF '注销不再要求输入登录密码' "$api_doc" \
    && grep -qF 'password 仅保留为旧客户端可选字段' "$api_doc"; then
    doc_api=1
  fi
  if grep -qF '不展示登录密码输入框' "$ui_doc"; then
    doc_ui=1
  fi
  if grep -qF '注销不再要求输入登录密码' "$feat_doc"; then
    doc_features=1
  fi

  old_hits="$(grep -cF -e '无微信绑定的账户缺 `password`' \
    -e '密码/微信身份校验' \
    -e '登录密码（微信登录账户可留空）' \
    "$api_doc" "$ui_doc" "$feat_doc" 2>/dev/null \
    | awk -F: '{s += $2} END {print s + 0}')"
  [ -n "$old_hits" ] || old_hits=0
  info "doc_api=$doc_api doc_ui=$doc_ui doc_features=$doc_features old_doc_hits=$old_hits"

  emit DOC_API_3615 "$doc_api" || true
  emit DOC_UI_3615 "$doc_ui" || true
  emit DOC_FEATURES_3615 "$doc_features" || true
  emit OLD_PASSWORD_DOC_HITS "$old_hits" || true
  [ "$doc_api" = 1 ] && [ "$doc_ui" = 1 ] && [ "$doc_features" = 1 ] && [ "$old_hits" = 0 ] || MODE_FAIL=1

  write_body_artifact "$artifact"
}

run_mode_body() {
  case "$1" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
  esac
}

# ---------------------------------------------------------------------------
# all：落全部产物后统一对账，并把统一 RESULT 写入每份产物尾行
# ---------------------------------------------------------------------------
if [ "$MODE" = "all" ]; then
  : > "$BODY"
  for m in r1 r2 r3 r4; do
    : > "$BODY"
    MODE_FAIL=0
    run_mode_body "$m" || MODE_FAIL=1
    if [ "$MODE_FAIL" != 0 ]; then
      info "$m failed"
      : > "$WORK/${m}_failed"
    fi
  done
  if [ -e "$WORK/r1_failed" ] || [ -e "$WORK/r2_failed" ] || [ -e "$WORK/r3_failed" ] || [ -e "$WORK/r4_failed" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1 || true)"
    result_line="RESULT: FAIL"
  else
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    if [ "$?" = 0 ]; then result_line="RESULT: PASS"; else result_line="RESULT: FAIL"; fi
  fi
  for artifact in \
      "$OUT_DIR/R1-backend-no-password.txt" \
      "$OUT_DIR/R2-frontend-no-password.txt" \
      "$OUT_DIR/R3-regression-build.txt" \
      "$OUT_DIR/R4-docs.txt"; do
    [ -f "$artifact" ] || continue
    # 去掉可能残留的旧 RESULT 行再追加本轮统一结果。
    grep -v '^RESULT: ' "$artifact" > "$artifact.tmp" && mv "$artifact.tmp" "$artifact"
    printf '%s\n' "$result_line" >> "$artifact"
  done
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 20
  for artifact in \
      "$OUT_DIR/R1-backend-no-password.txt" \
      "$OUT_DIR/R2-frontend-no-password.txt" \
      "$OUT_DIR/R3-regression-build.txt" \
      "$OUT_DIR/R4-docs.txt"; do
    [ -f "$artifact" ] && printf 'ARTIFACT:%s\n' "$artifact"
  done
  echo "$result_line"
  [ "$result_line" = "RESULT: PASS" ] && exit 0 || exit 1
fi

# 单模式：落本行产物并做全合同对账（兄弟产物未落盘时 FAIL 属预期；all 为完整入口）。
run_mode_body "$MODE" || MODE_FAIL=1
case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-backend-no-password.txt" ;;
  r2) ARTIFACT="$OUT_DIR/R2-frontend-no-password.txt" ;;
  r3) ARTIFACT="$OUT_DIR/R3-regression-build.txt" ;;
  r4) ARTIFACT="$OUT_DIR/R4-docs.txt" ;;
esac

verification="$(verify_lib_finish "$ISSUE" 2>&1)"
vrc=$?
if [ "$MODE_FAIL" = 0 ] && [ "$vrc" = 0 ]; then
  result_line="RESULT: PASS"
else
  result_line="RESULT: FAIL"
fi
printf '%s\n' "$result_line" >> "$ARTIFACT"
printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 20
printf 'ARTIFACT:%s\n%s\n' "$ARTIFACT" "$result_line"
[ "$result_line" = "RESULT: PASS" ] && exit 0 || exit 1
