#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3207.sh — evidence runner for #3207
#   `membershipAttributionOrg` 在多成员关系/跨租户场景下的组织取值：站点段排序必须
#   与调动主行同序（D2），两段都必须带租户作用域（D1）。
#
# 用法：bash scripts/verify-3207.sh <r9|r10|r11|r12|r13> [<row> ...]
#   r9   docs/evidence/3207/R9-multi-membership-order.txt
#        多网点成员（网点创建顺序 A<B，成员行 B 更早）→ 调动以主行组织 orgA 为
#        unbind 目标，不碰 orgB；bind = orgC；主行迁走、副行保留。
#        → R9_HTTP / R9_CODE / R9_UNBIND_PRIMARY_ORG / R9_UNBIND_OTHER_ORG
#          / R9_BIND_TARGET_ORG / R9_PRIMARY_ROW_MOVED / R9_SECONDARY_ROW_KEPT
#          / R9_USERS_ORG / R9_OK
#   r10  docs/evidence/3207/R10-cross-merchant-scope.txt
#        跨商户成员（他商户 T2 更早、本商户 T 较晚）→ unbind 只发本商户 org。
#        → R10_HTTP / R10_CODE / R10_UNBIND_SCOPE_ORG / R10_UNBIND_FOREIGN_ORG
#          / R10_BIND_TARGET_ORG / R10_OK
#   r11  docs/evidence/3207/R11-attribution-scope-unit.txt
#        归属判定单元语义（主行同序 / 跨租户站点 / 商户作用域 / 跨商户行 /
#        影子行 / 空作用域 fail-closed / effectiveOrgID 回退）。
#        → R11_SITE_PRIMARY_ORDER / R11_FOREIGN_SITE_IGNORED / R11_MERCHANT_SCOPE
#          / R11_MERCHANT_FOREIGN_IGNORED / R11_SHADOW_IGNORED
#          / R11_SCOPE_MISSING / R11_EFFECTIVE_FALLBACK / R11_OK
#   r12  docs/evidence/3207/R12-structure-and-build.txt
#        结构断言（两处排序同序、两段都带作用域）+ go build + 编译冒烟。
#        → R12_STATIC_SITE_ORDER / R12_STATIC_PRIMARY_ORDER
#          / R12_STATIC_SITE_SCOPE / R12_STATIC_MERCHANT_SCOPE
#          / R12_BUILD_EXIT / R12_SMOKE_EXIT / R12_OK
#   r13  docs/evidence/3207/R13-existing-regression.txt
#        既有用例定向回归（2466 / 3180 / 2849 / 2375 / 2527）。
#        → R13_2466_EXIT / R13_3180_EXIT / R13_2849_EXIT / R13_2375_EXIT
#          / R13_2527_EXIT / R13_OK
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r9→r13 顺序跑完，再跑一遍即可全绿。
#   * 重命令（go build / go test）经 heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER /
#   POSTGRES_PASSWORD / TUNELOOP_TEST_DB）；不可达时 go test 直接非 0（禁 skip）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      sed -n '3,44p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    r9|r10|r11|r12|r13) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3207.sh <r9|r10|r11|r12|r13> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3207.sh <r9|r10|r11|r12|r13> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3207
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="8b481bb24c727d00af20986034236e8df8c784f0"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3156/#3180 同口径的 15433 实例），绝不连开发库。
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
  # 本机 /tmp 是 tmpfs（usrquota 经常打满），Go 链接会 EDQUOT；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY=""

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3139/#3156/#3180 同口径）。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(verify_lib_commit)" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3207 … NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -E '^#3207 ' "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# check NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  info "MISMATCH $name want=$want got=$got"
  return 1
}

MODE_FAIL=0
ARTIFACT=""

run_go_test() { # <label> <run-regex> <logfile>
  local label="$1" selector="$2" log="$3"
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -8
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

# row_go_case <row> <artifact> <title> <TestName> <NAME=WANT>...
row_go_case() {
  local row="$1" artifact="$2" title="$3" test_name="$4"
  shift 4
  ARTIFACT="$OUT_DIR/$artifact"
  BODY="$WORK/$row.body"
  : > "$BODY"
  test_db_env
  case_common_headers "$title"

  local rc
  run_go_test "${row^^}" "^${test_name}\$" "$WORK/$row.log"
  rc=$?
  info "go test ./handlers -run '^${test_name}\$' exit=$rc"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  local pair name want actual
  for pair in "$@"; do
    name="${pair%%=*}"
    want="${pair#*=}"
    actual="$(pick "$name" "$WORK/$row.log.clean")"
    check "$name" "$want" "$actual" || ok=0
    emit "$name" "$actual" || ok=0
  done
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# extract_func_body <file> <func-name> <out> — awk 提取顶层函数体（到首个顶格 '}'）。
extract_func_body() {
  local src="$1" fn="$2" out="$3"
  awk -v fn="$fn" '$0 ~ "^func " fn "\\(" {f=1} f{print} f && /^}$/ {exit}' "$src" > "$out"
}

# normalize_order <string> — 只保留排序表达式并把别名映射为表名（`s.`→`sites.`、
# `sm.`→`site_members.`）、折叠空白，用于「站点段与主行判定逐字同序」的语义比对。
# 必须保留键名与键序：把表名/别名整体删掉后，`s.created_at, sm.created_at` 与互换后的
# `sm.created_at, s.created_at` 会归一化成同一个字符串，D2 最可能的漂移形态
# （排序键互换）就检不出来（#3207 Round 1 Bug 2）。
normalize_order() {
  printf '%s\n' "$1" \
    | sed -E 's/[`"]//g' \
    | sed -E 's/^.*ORDER BY //' \
    | sed -E 's/^Order\(//' \
    | sed -E 's/\bsm\./site_members./g' \
    | sed -E 's/\bs\./sites./g' \
    | tr -s ' ' | sed -E 's/^ | $//g'
}

row_r9() {
  row_go_case r9 R9-multi-membership-order.txt \
    "#3207 R9：多网点成员（网点 A 更早、成员行 B 更早）→ unbind 主行组织 orgA" \
    TestSiteTransferAttribution3207R9 \
    R9_HTTP=200 R9_CODE=20000 R9_UNBIND_PRIMARY_ORG=1 R9_UNBIND_OTHER_ORG=0 \
    R9_BIND_TARGET_ORG=1 R9_PRIMARY_ROW_MOVED=1 R9_SECONDARY_ROW_KEPT=1 \
    R9_USERS_ORG=1 R9_OK=1
}

row_r10() {
  row_go_case r10 R10-cross-merchant-scope.txt \
    "#3207 R10：跨商户成员（他商户 T2 更早）→ unbind 只发本商户组织" \
    TestSiteTransferAttribution3207R10 \
    R10_HTTP=200 R10_CODE=20000 R10_UNBIND_SCOPE_ORG=1 R10_UNBIND_FOREIGN_ORG=0 \
    R10_BIND_TARGET_ORG=1 R10_OK=1
}

row_r11() {
  row_go_case r11 R11-attribution-scope-unit.txt \
    "#3207 R11：归属判定单元语义（主行同序 / 作用域 / 影子行 / 空作用域 / 回退）" \
    TestSiteTransferAttribution3207R11 \
    R11_SITE_PRIMARY_ORDER=1 R11_FOREIGN_SITE_IGNORED=1 R11_MERCHANT_SCOPE=1 \
    R11_MERCHANT_FOREIGN_IGNORED=1 R11_SHADOW_IGNORED=1 R11_SCOPE_MISSING=1 \
    R11_EFFECTIVE_FALLBACK=1 R11_OK=1
}

row_r12() {
  ARTIFACT="$OUT_DIR/R12-structure-and-build.txt"
  BODY="$WORK/r12.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3207 R12：结构断言（两处排序同序 / 两段作用域）+ go build + 编译冒烟"

  local src="$REPO/backend/handlers/user_staff.go"
  local attr_body="$WORK/r12-attribution-body.txt"
  local primary_body="$WORK/r12-primary-body.txt"
  extract_func_body "$src" "membershipAttributionOrg" "$attr_body"
  extract_func_body "$src" "primarySiteMemberForUser" "$primary_body"
  info "extracted membershipAttributionOrg body=$(wc -l < "$attr_body" | tr -d ' ') lines"
  info "extracted primarySiteMemberForUser body=$(wc -l < "$primary_body" | tr -d ' ') lines"

  local attr_lines primary_lines
  attr_lines="$(wc -l < "$attr_body" | tr -d ' ')"
  primary_lines="$(wc -l < "$primary_body" | tr -d ' ')"

  local site_order_raw primary_order_raw
  site_order_raw="$(grep -oE 'ORDER BY [^`]*' "$attr_body" 2>/dev/null | head -n 1)"
  primary_order_raw="$(grep -oE 'Order\("[^"]*"' "$primary_body" 2>/dev/null | head -n 1)"
  local site_order primary_order
  site_order="$(normalize_order "$site_order_raw")"
  primary_order="$(normalize_order "$primary_order_raw")"
  info "site ORDER BY (normalized): ${site_order:-<none>}"
  info "primary ORDER BY (normalized): ${primary_order:-<none>}"

  # 自我校验：归一化后仍必须能区分「两个排序键互换」（D2 最可能的漂移形态）。
  # 若互换后的归一化串与主行相同，说明归一化把键序信息抹平了 → 本条断言无效。
  local site_order_swapped="" swap_detected=0
  if printf '%s\n' "$site_order_raw" | grep -qE '^ORDER BY [^,]+, +[^,]+$'; then
    site_order_swapped="$(normalize_order "$(printf '%s\n' "$site_order_raw" \
      | sed -E 's/^ORDER BY ([^,]+), *(.*)$/ORDER BY \2, \1/')")"
  fi
  if [ -n "$site_order_swapped" ] && [ "$site_order_swapped" != "$primary_order" ]; then
    swap_detected=1
  fi
  info "site ORDER BY (swapped, normalized): ${site_order_swapped:-<none>}"
  info "swap detection (swapped != primary): $swap_detected"

  local site_order_hits primary_order_hits
  # 命中计数用**原始**字符串（归一化后的表达式只用于语义比对）。
  site_order_hits="$(grep -Fc "$site_order_raw" "$attr_body" 2>/dev/null || true)"
  primary_order_hits="$(grep -Fc "$primary_order_raw" "$primary_body" 2>/dev/null || true)"

  local static_site_order=0 static_primary_order=0
  if [ -n "$site_order" ] && [ "$site_order" = "$primary_order" ] &&
    [ "${site_order_hits:-0}" = "1" ] && [ "$swap_detected" = "1" ]; then
    static_site_order=1
  fi
  if [ -n "$primary_order" ] && [ "${primary_order_hits:-0}" = "1" ]; then
    static_primary_order=1
  fi

  local site_scope merchant_scope
  site_scope="$(grep -Fc 'sm.tenant_id = ?' "$attr_body" 2>/dev/null || true)"
  merchant_scope="$(grep -Fc 'mm.tenant_id = ?' "$attr_body" 2>/dev/null || true)"
  local static_site_scope=0 static_merchant_scope=0
  [ "${site_scope:-0}" = "1" ] && static_site_scope=1
  [ "${merchant_scope:-0}" = "1" ] && static_merchant_scope=1

  local build_rc smoke_rc
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r12-build.log" 2>&1
  build_rc=$?
  info "go build ./... exit=$build_rc"

  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^$' -count=1
  ) > "$WORK/r12-smoke.log" 2>&1
  smoke_rc=$?
  strip_ansi "$WORK/r12-smoke.log" > "$WORK/r12-smoke.log.clean"
  info "go test ./handlers -run '^$' (compile smoke) exit=$smoke_rc"

  local ok=1
  [ "$attr_lines" -gt 20 ] || { info "MISMATCH attribution body extraction too small lines=$attr_lines"; ok=0; }
  [ "$primary_lines" -gt 10 ] || { info "MISMATCH primary body extraction too small lines=$primary_lines"; ok=0; }
  check R12_STATIC_SITE_ORDER 1 "$static_site_order" || ok=0
  check R12_STATIC_PRIMARY_ORDER 1 "$static_primary_order" || ok=0
  check R12_STATIC_SITE_SCOPE 1 "$static_site_scope" || ok=0
  check R12_STATIC_MERCHANT_SCOPE 1 "$static_merchant_scope" || ok=0
  check R12_BUILD_EXIT 0 "$build_rc" || ok=0
  check R12_SMOKE_EXIT 0 "$smoke_rc" || ok=0
  emit R12_STATIC_SITE_ORDER "$static_site_order" || ok=0
  emit R12_STATIC_PRIMARY_ORDER "$static_primary_order" || ok=0
  emit R12_STATIC_SITE_SCOPE "$static_site_scope" || ok=0
  emit R12_STATIC_MERCHANT_SCOPE "$static_merchant_scope" || ok=0
  emit R12_BUILD_EXIT "$build_rc" || ok=0
  emit R12_SMOKE_EXIT "$smoke_rc" || ok=0

  local row_ok=0
  [ "$ok" = "1" ] && row_ok=1
  check R12_OK 1 "$row_ok" || ok=0
  emit R12_OK "$row_ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# run_regression_group <label> <run-regex> <logfile> — 只记录退出码。
run_regression_group() {
  local label="$1" selector="$2" log="$3" rc
  run_go_test "$label" "$selector" "$log"
  rc=$?
  info "$label regex=$selector exit=$rc"
  printf '%s\n' "$rc"
}

row_r13() {
  ARTIFACT="$OUT_DIR/R13-existing-regression.txt"
  BODY="$WORK/r13.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3207 R13：既有用例定向回归（2466 / 3180 / 2849 / 2375 / 2527）"

  local rc2466 rc3180 rc2849 rc2375 rc2527
  rc2466="$(run_regression_group 2466 'TestSiteTransfer_' "$WORK/r13-2466.log" | tail -1)"
  rc3180="$(run_regression_group 3180 'TestSiteTransferAttribution3180' "$WORK/r13-3180.log" | tail -1)"
  rc2849="$(run_regression_group 2849 'TestTechnicianScope2849Handlers|TestTechnicianWritePath2849' "$WORK/r13-2849.log" | tail -1)"
  rc2375="$(run_regression_group 2375 'TestUpdateUserRoleIAMPayload_2375|TestUpdateUserRole_2375|TestUpdateUserRoleForbidden_2375' "$WORK/r13-2375.log" | tail -1)"
  rc2527="$(run_regression_group 2527 'TestSiteTransferUsesDerivedOrg_2527' "$WORK/r13-2527.log" | tail -1)"

  local ok=1
  check R13_2466_EXIT 0 "${rc2466:--1}" || ok=0
  check R13_3180_EXIT 0 "${rc3180:--1}" || ok=0
  check R13_2849_EXIT 0 "${rc2849:--1}" || ok=0
  check R13_2375_EXIT 0 "${rc2375:--1}" || ok=0
  check R13_2527_EXIT 0 "${rc2527:--1}" || ok=0
  emit R13_2466_EXIT "${rc2466:--1}" || ok=0
  emit R13_3180_EXIT "${rc3180:--1}" || ok=0
  emit R13_2849_EXIT "${rc2849:--1}" || ok=0
  emit R13_2375_EXIT "${rc2375:--1}" || ok=0
  emit R13_2527_EXIT "${rc2527:--1}" || ok=0

  local row_ok=0
  [ "$ok" = "1" ] && row_ok=1
  check R13_OK 1 "$row_ok" || ok=0
  emit R13_OK "$row_ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  "row_$row"
  if [ -z "$ARTIFACT" ]; then
    echo "ERROR: row $row produced no artifact" >&2
    exit 2
  fi

  if [ "$MODE_FAIL" = "1" ]; then
    {
      cat "$PROVENANCE"
      cat "$BODY"
      printf 'RESULT: FAIL\n'
    } > "$ARTIFACT"
    echo "ERROR: $row 的机器断言未通过（见上方 MISMATCH 行）" >&2
    printf 'ARTIFACT:%s\n' "$ARTIFACT"
    exit 1
  fi

  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$ARTIFACT"

  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?

  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  printf '%s\n' "$RESULT_LINE" >> "$ARTIFACT"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$ARTIFACT"
  # 生成阶段（兄弟 artifact 尚未落盘）允许继续跑后续行；最终对账在最后一行完成。
  if [ "$FINISH_RC" != "0" ] && [ "${#ROWS[@]}" = "1" ]; then
    exit "$FINISH_RC"
  fi
done

exit 0
