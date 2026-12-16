#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3123.sh — evidence runner for #3123
#   网点管理员侧栏不应显示「维修师档案」，且直接访问应被拒绝
#   （维修师档案 = 商户级人员管理 → 门控由 instrument:read/update 改为 member:invite）
#
# 用法：bash scripts/verify-3123.sh <r1|r2|r3|r4|r5|r6|r7|r8>
#   r1  docs/evidence/3123/R1-archive-denied.txt
#       负例：site_admin / site_member 的真实位图被档案门控拒（403/40305）+ 位图真值
#       → MEMBER_INVITE_BIT / SITE_ADMIN_HAS_MEMBER_INVITE / SITE_MEMBER_HAS_MEMBER_INVITE
#         / MERCHANT_ADMIN_HAS_MEMBER_INVITE / ARCHIVE_DENIED_40305
#   r2  docs/evidence/3123/R2-archive-allowed.txt
#       正例：merchant_admin 与平台角色不被误拒（#1964 旁路保留）
#       → ARCHIVE_ALLOWED_NON_403 / ARCHIVE_ALLOWED_5XX
#   r3  docs/evidence/3123/R3-route-wiring.txt
#       生产路由接线：5 个档案端点挂 member:invite、旧 instrument:* 守卫清零、
#       选项端点挂 repair:read
#       → ARCHIVE_MEMBER_INVITE_GUARDED / ARCHIVE_INSTRUMENT_GUARD_LEFT
#         / OPTIONS_REPAIR_READ_GUARDED
#   r4  docs/evidence/3123/R4-options-contract.txt
#       选项端点契约（真实 handler + 真实门控 + 一次性测试库）
#       → OPTIONS_STATUS / OPTIONS_KEY_SET_OK / OPTIONS_DEFAULT_ACTIVE_ONLY
#         / OPTIONS_SITE_MEMBER_STATUS
#   r5  docs/evidence/3123/R5-frontend-access.txt
#       前端菜单/路由判定（生产常量 + 生产判定函数 + Go 算出的真实位图）
#       → MENU_SITE_ADMIN_ALLOWED / MENU_SITE_MEMBER_ALLOWED
#         / MENU_MERCHANT_ADMIN_ALLOWED / PROTECTED_ROUTE_WIRED
#   r6  docs/evidence/3123/R6-reassign-dropdown.txt
#       转派下拉数据源切换到选项端点（#2229 不回归）
#       → REASSIGN_OPTIONS_CALLS / REASSIGN_ARCHIVE_CALLS / REASSIGN_VALUE_FIELD_OK
#   r7  docs/evidence/3123/R7-docs.txt
#       核心文档口径同步（旧口径清零 + 新口径落字）
#       → UI_DOC_OLD_CLAUSE / UI_DOC_NEW_CLAUSE / PERM_MENU_ROW / API_GUARD_DOC
#         / RS13_MERCHANT_ONLY / P08_VISIBILITY
#   r8  docs/evidence/3123/R8-build.txt
#       编译 + 受影响包编译冒烟（不跑全量套件）
#       → BUILD_EXIT / COMPILE_SMOKE_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账）。token 的唯一源是计划 `## Evidence Contract`。
#   * `verify_lib_finish` 对账**全部**合同行，首轮中间态 `RESULT: FAIL` 属预期
#     （兄弟产物未落盘）；8 份产物齐备后再跑一遍即全绿。
#   * 产物由调用方的 `> docs/evidence/3123/...` 重定向落盘（本脚本不自己写文件，
#     避免截断已 tracked 的产物把 provenance 记成 dirty=true）。
#   * 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3123），不碰开发库。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：全量由 pre-ready P5 baseline 差分承担。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="051901b7423c9c76e2ef1a2eb72817399493095c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8) ;;
  *)
    sed -n '2,45p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3123
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

GTG_DISABLE=1
# shellcheck disable=SC1091
. "$REPO/scripts/go-test-guard.sh"
# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

# heavy CMD... —— 单条重命令走 host 锁；无 heavy-run 时直接执行。
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }
int_or() { case "${1:-}" in ''|*[!0-9]*) printf '%s' "${2:-0}" ;; *) printf '%s' "$1" ;; esac; }

# redact_tokens —— token 只由 emit 输出一次；日志里的同名取值一律打码，
# 避免同一产物出现两个取值（CONTEXT 保持可读）。
redact_tokens() {
  sed -E 's/([A-Z][A-Z0-9_]*)=[0-9]+/\1=<emit>/g' "${1:-/dev/stdin}"
}

# token_of <log> <NAME> [default] —— 从日志取 NAME=<int>（取最后一条）。
token_of() {
  local log="$1" name="$2" def="${3:-0}" val
  val="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$log" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "$(int_or "$val" "$def")"
}

test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3123}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3123}"
  # /tmp 是 tmpfs（本机可用 <1GB），ld 链接会 ENOSPC → 构建临时目录与缓存放 $HOME/.cache。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

go_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
}

# go_test_pkg <log> <pkg> <run-regex> <label> —— 跑定向用例并做零用例守卫。
# 返回 go test 的退出码（守卫判红也返回非 0，避免死选择器假绿）。
go_test_pkg() {
  local log="$1" pkg="$2" run_re="$3" label="$4" rc
  ( cd "$REPO/backend" && heavy go test "$pkg" -run "$run_re" -v -count=1 ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "$label" >> "$log" 2>&1; then
    rc=1
  fi
  return "$rc"
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
printf 'FIX_REF=%s\n' "$(git rev-parse "$FIX_REF")"

RC=0
case "$MODE" in
  # ── r1：负例（网点角色被拒）+ 位图真值 ─────────────────────────────────────
  r1)
    go_env
    go_test_pkg "$WORK/r1.log" ./middleware '^(TestTechnicianGuard3123_Bitmap|TestTechnicianGuard3123_Denied)$' 'verify-3123 r1' || RC=$?
    sed -n '1,40p' "$WORK/r1.log" | redact_tokens
    echo "# （日志取值已打码；token 由 emit 统一输出）"
    if [ "$RC" != "0" ]; then
      echo "GO_TEST_FAILED: r1（用例或零用例守卫判红）"
    fi
    emit MEMBER_INVITE_BIT "$(token_of "$WORK/r1.log" MEMBER_INVITE_BIT 0)"
    emit SITE_ADMIN_HAS_MEMBER_INVITE "$(token_of "$WORK/r1.log" SITE_ADMIN_HAS_MEMBER_INVITE 0)"
    emit SITE_MEMBER_HAS_MEMBER_INVITE "$(token_of "$WORK/r1.log" SITE_MEMBER_HAS_MEMBER_INVITE 0)"
    emit MERCHANT_ADMIN_HAS_MEMBER_INVITE "$(token_of "$WORK/r1.log" MERCHANT_ADMIN_HAS_MEMBER_INVITE 0)"
    emit ARCHIVE_DENIED_40305 "$(token_of "$WORK/r1.log" ARCHIVE_DENIED_40305 0)"
    ;;

  # ── r2：正例（商户管理员 / 平台角色不回归）─────────────────────────────────
  r2)
    go_env
    go_test_pkg "$WORK/r2.log" ./middleware '^TestTechnicianGuard3123_Allowed$' 'verify-3123 r2' || RC=$?
    sed -n '1,40p' "$WORK/r2.log" | redact_tokens
    echo "# （日志取值已打码；token 由 emit 统一输出）"
    if [ "$RC" != "0" ]; then
      echo "GO_TEST_FAILED: r2（用例或零用例守卫判红）"
    fi
    emit ARCHIVE_ALLOWED_NON_403 "$(token_of "$WORK/r2.log" ARCHIVE_ALLOWED_NON_403 0)"
    emit ARCHIVE_ALLOWED_5XX "$(token_of "$WORK/r2.log" ARCHIVE_ALLOWED_5XX 1)"
    ;;

  # ── r3：生产路由接线 ──────────────────────────────────────────────────────
  r3)
    MAIN="backend/main.go"
    # 只看真实注册行（排除注释块），逐行解析。
    grep -nE 'authRequired\.(GET|POST|PUT|DELETE)\("/technician-(profiles|options)' "$MAIN" > "$WORK/routes.txt" || true
    echo "# 维修师端点注册行（backend/main.go）："
    sed -E 's/[[:space:]]+/ /g' "$WORK/routes.txt"

    guarded=0
    instrument_left=0
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if printf '%s' "$line" | grep -q '/technician-profiles'; then
        if printf '%s' "$line" | grep -q 'RequireCusPerm("member:invite")'; then
          guarded=$((guarded + 1))
        fi
        if printf '%s' "$line" | grep -qE 'RequireCusPerm\("instrument:(read|update)"\)'; then
          instrument_left=$((instrument_left + 1))
        fi
      fi
    done < "$WORK/routes.txt"

    options_guarded=0
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if printf '%s' "$line" | grep -q '/technician-options' \
         && printf '%s' "$line" | grep -q 'RequireCusPerm("repair:read")'; then
        options_guarded=$((options_guarded + 1))
      fi
    done < "$WORK/routes.txt"

    echo "# 档案端点 member:invite 守卫数：$guarded（期望 5）"
    echo "# 档案端点残留 instrument:* 守卫数：$instrument_left（期望 0）"
    echo "# 选项端点 repair:read 守卫数：$options_guarded（期望 1）"
    emit ARCHIVE_MEMBER_INVITE_GUARDED "$guarded"
    emit ARCHIVE_INSTRUMENT_GUARD_LEFT "$instrument_left"
    emit OPTIONS_REPAIR_READ_GUARDED "$options_guarded"
    ;;

  # ── r4：选项端点契约（真实 handler + 真实门控 + 一次性测试库）──────────────
  r4)
    test_db_env
    go_test_pkg "$WORK/r4.log" ./handlers '^TestTechnicianOptions3123_Contract$' 'verify-3123 r4' || RC=$?
    sed -n '1,60p' "$WORK/r4.log" | redact_tokens
    echo "# （日志取值已打码；token 由 emit 统一输出）"
    if [ "$RC" != "0" ]; then
      echo "GO_TEST_FAILED: r4（用例或零用例守卫判红；测试库 tuneloop_test_3123 需可用）"
    fi
    emit OPTIONS_STATUS "$(token_of "$WORK/r4.log" OPTIONS_STATUS 0)"
    emit OPTIONS_KEY_SET_OK "$(token_of "$WORK/r4.log" OPTIONS_KEY_SET_OK 0)"
    emit OPTIONS_DEFAULT_ACTIVE_ONLY "$(token_of "$WORK/r4.log" OPTIONS_DEFAULT_ACTIVE_ONLY 0)"
    emit OPTIONS_SITE_MEMBER_STATUS "$(token_of "$WORK/r4.log" OPTIONS_SITE_MEMBER_STATUS 0)"
    ;;

  # ── r5：前端菜单/路由判定（生产常量 + 真实位图）────────────────────────────
  r5)
    go_env
    # 位图/映射的唯一来源 = Go 侧真实注册表 + 真实角色模板（R1 同一个用例）。
    go_test_pkg "$WORK/r5-bitmap.log" ./middleware '^TestTechnicianGuard3123_Bitmap$' 'verify-3123 r5 bitmap' || RC=$?
    if [ "$RC" != "0" ]; then
      echo "GO_TEST_FAILED: r5 位图用例（真实位图未产出）"
    fi
    mapping_line="$(grep -o 'CUSPERM_MAPPING_JSON={.*}' "$WORK/r5-bitmap.log" | tail -n 1)"
    mapping_json="${mapping_line#CUSPERM_MAPPING_JSON=}"
    if [ -z "$mapping_json" ]; then
      echo "MISSING_INFRA: CUSPERM_MAPPING_JSON not produced by the Go-side bitmap test"
      RC=1
      mapping_json='{}'
    fi
    echo "# 位图来源（Go 侧真实注册表 + 真实角色模板）："
    grep -oE 'CUSPERM_MAPPING_JSON=\{.{0,40}' "$WORK/r5-bitmap.log" | head -1

    (
      cd "$REPO/frontend-pc" || exit 2
      SITE_ADMIN_CUSPERM="$(token_of "$WORK/r5-bitmap.log" SITE_ADMIN_CUSPERM 0)" \
      SITE_MEMBER_CUSPERM="$(token_of "$WORK/r5-bitmap.log" SITE_MEMBER_CUSPERM 0)" \
      MERCHANT_ADMIN_CUSPERM="$(token_of "$WORK/r5-bitmap.log" MERCHANT_ADMIN_CUSPERM 0)" \
      SITE_ADMIN_SYSPERM="$(token_of "$WORK/r5-bitmap.log" SITE_ADMIN_SYSPERM 0)" \
      SITE_MEMBER_SYSPERM="$(token_of "$WORK/r5-bitmap.log" SITE_MEMBER_SYSPERM 0)" \
      MERCHANT_ADMIN_SYSPERM="$(token_of "$WORK/r5-bitmap.log" MERCHANT_ADMIN_SYSPERM 0)" \
      CUSPERM_MAPPING_JSON="$mapping_json" \
        heavy node --test --test-reporter=tap tests/technicianProfilesAccess-3123.test.mjs
    ) > "$WORK/r5-node.log" 2>&1
    node_rc=$?
    redact_tokens "$WORK/r5-node.log" | tail -n 25
    echo "# （日志取值已打码；token 由 emit 统一输出）"
    if [ "$node_rc" != "0" ]; then
      echo "NODE_TEST_FAILED: r5（frontend-pc/tests/technicianProfilesAccess-3123.test.mjs）"
      RC=1
    fi
    emit MENU_SITE_ADMIN_ALLOWED "$(token_of "$WORK/r5-node.log" MENU_SITE_ADMIN_ALLOWED 1)"
    emit MENU_SITE_MEMBER_ALLOWED "$(token_of "$WORK/r5-node.log" MENU_SITE_MEMBER_ALLOWED 1)"
    emit MENU_MERCHANT_ADMIN_ALLOWED "$(token_of "$WORK/r5-node.log" MENU_MERCHANT_ADMIN_ALLOWED 0)"
    emit PROTECTED_ROUTE_WIRED "$(token_of "$WORK/r5-node.log" PROTECTED_ROUTE_WIRED 0)"
    ;;

  # ── r6：转派下拉数据源（#2229 不回归）──────────────────────────────────────
  r6)
    PAGE="frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx"
    API="frontend-pc/src/services/api.js"
    echo "# 转派下拉数据源（$PAGE）"
    grep -nE 'technicianApi\.options|/technician-profiles|reassignTechs\.map' "$PAGE" || true
    echo "# api.js 选项端点声明（$API）"
    grep -nE "options: \(params = \{\}\) => api\.get\('/technician-options'" "$API" || true

    options_calls="$(grep -cE 'technicianApi\.options\(' "$PAGE" || true)"
    archive_calls="$(grep -cE '/technician-profiles' "$PAGE" || true)"
    value_field_ok=0
    if grep -qE 'reassignTechs\.map\(t => \(\{ value: t\.id, label: t\.name \|\| t\.id \}\)\)' "$PAGE"; then
      value_field_ok=1
    fi
    echo "# 选项端点调用数：$options_calls（期望 1）；档案端点残留：$archive_calls（期望 0）"
    echo "# 下拉 value 取 id：$value_field_ok（期望 1）"
    emit REASSIGN_OPTIONS_CALLS "$(int_or "$options_calls" 0)"
    emit REASSIGN_ARCHIVE_CALLS "$(int_or "$archive_calls" 0)"
    emit REASSIGN_VALUE_FIELD_OK "$value_field_ok"
    ;;

  # ── r7：核心文档口径 ──────────────────────────────────────────────────────
  r7)
    UI_DOC="docs/spec/ui/ui.md"
    PERM_DOC="docs/spec/permissions.md"
    API_DOC="docs/spec/api/api.md"
    RS_DOC="docs/cases/repair-service.md"
    P08_DOC="docs/cases/user-management.md"

    ui_old="$(grep -cE '商户/网点管理员若仅有 .instrument:read.，平台管理分组仅显示维修师档案' "$UI_DOC" || true)"
    ui_new="$(grep -cE '维修师档案 = 商户级人员管理' "$UI_DOC" || true)"
    perm_row="$(grep -cE '^\| 组织管理 \| 维修师档案 \| /technician-profiles \|' "$PERM_DOC" || true)"
    api_guard="$(grep -cE '端点门控（#3123）' "$API_DOC" || true)"
    rs13="$(grep -cE '\*\*商户管理员\*\*（.member:invite.）在 PC 维护维修师档案' "$RS_DOC" || true)"
    p08="$(grep -cE '页面可见性（#3123）' "$P08_DOC" || true)"

    echo "# ui.md 旧口径残留：$ui_old（期望 0）；新口径落字：$ui_new（期望 1）"
    echo "# permissions.md 菜单行：$perm_row（期望 1）；api.md 门控小节：$api_guard（期望 1）"
    echo "# RS-13 商户管理员口径：$rs13（期望 1）；P-08 可见性口径：$p08（期望 1）"
    grep -nE '维修师档案 = 商户级人员管理' "$UI_DOC" | head -2 || true

    emit UI_DOC_OLD_CLAUSE "$(int_or "$ui_old" 0)"
    emit UI_DOC_NEW_CLAUSE "$(int_or "$ui_new" 0)"
    emit PERM_MENU_ROW "$(int_or "$perm_row" 0)"
    emit API_GUARD_DOC "$(int_or "$api_guard" 0)"
    emit RS13_MERCHANT_ONLY "$(int_or "$rs13" 0)"
    emit P08_VISIBILITY "$(int_or "$p08" 0)"
    ;;

  # ── r8：编译 + 受影响包编译冒烟 ───────────────────────────────────────────
  r8)
    # handlers 包的 TestMain 无论选择器如何都会初始化测试库（compile smoke 也走
    # TestMain），因此这里必须给出一次性测试库环境，否则会以「role 不存在」失败。
    test_db_env
    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
    build_rc=$?
    if [ -s "$WORK/build.log" ]; then sed -n '1,20p' "$WORK/build.log"; fi
    echo "# go build ./... 退出码：$build_rc（期望 0）"

    # `-run '^$'` 只编译不跑用例（P20 允许）；按 #2918 D4 显式声明零用例守卫豁免。
    ( cd "$REPO/backend" && heavy go test ./handlers ./services ./middleware -run '^$' -count=1 ) > "$WORK/smoke.log" 2>&1
    smoke_rc=$?
    redact_tokens "$WORK/smoke.log" | tail -n 10
    echo "# ZERO_CASE_GUARD: exempt (compile-smoke: -run '^$' only compiles packages)"
    echo "# 受影响包编译冒烟（-run '^$'）退出码：$smoke_rc（期望 0）"

    emit BUILD_EXIT "$build_rc"
    emit COMPILE_SMOKE_EXIT "$smoke_rc"
    ;;
esac

if [ "$RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$RC" >&2
  verify_lib_result fail
  exit 1
fi
verify_lib_finish "$ISSUE"
exit $?
