#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3180.sh — evidence runner for #3180
#   `performSiteTransfer` 仍优先用 `users.org_id`：归属缺失账号改网点绕过 40002
#   守卫 → 500 + CRITICAL 回滚失败。归属判定改为 membership 权威优先。
#
# 用法：bash scripts/verify-3180.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#   r1  docs/evidence/3180/R1-attribution-missing.txt
#       归属缺失（users.org_id 非空 + 无任何成员关系 + 有 iam_sub）改网点 →
#       400 40002，IAM 0 写，本地不变，无 CRITICAL。
#       → R1_HTTP / R1_CODE / R1_MSG / R1_IAM_WRITES / R1_LOCAL_UNCHANGED
#         / R1_CRITICAL / R1_OK
#   r2  docs/evidence/3180/R2-membership-authority.txt
#       有成员关系 + 缓存漂移 → 调动成功，IAM 组织取派生值（不是缓存值）。
#       → R2_HTTP / R2_SITE_MOVED / R2_UNBIND_ORG_MATCH / R2_UNBIND_STALE_ORG
#         / R2_USERS_ORG / R2_OK
#   r3  docs/evidence/3180/R3-merchant-direct-staff.txt
#       商户直属员工（无 site_members、只有直属 merchant_members）设网点仍成功。
#       → R3_HTTP / R3_UNBIND_ORG_MERCHANT / R3_SITE_ROW / R3_OK
#   r4  docs/evidence/3180/R4-not-activated-local.txt
#       归属缺失但未激活（iam_sub 空）→ 纯本地迁移，IAM 0 调用。
#       → R4_HTTP / R4_IAM_WRITES / R4_SITE_ROW / R4_USERS_ORG / R4_OK
#   r5  docs/evidence/3180/R5-attribution-unit.txt
#       归属判定单元语义（site / merchant 直属 / 影子行 / 仅缓存 / nil UUID）。
#       → R5_SITE_ORG / R5_MERCHANT_ORG / R5_SHADOW_IGNORED / R5_MISSING
#         / R5_EFFECTIVE_MEMBERSHIP_FIRST / R5_EFFECTIVE_FALLBACK / R5_OK
#   r6  docs/evidence/3180/R6-clear-site.txt
#       清空归属网点：归属缺失 → 40002；有成员关系 → unbind 派生组织。
#       → R6_HTTP / R6_CODE / R6_IAM_WRITES / R6_DERIVED_UNBIND / R6_OK
#   r7  docs/evidence/3180/R7-build-smoke.txt
#       go build ./... + 包级编译冒烟（-run '^$'）。
#       → R7_BUILD_EXIT / R7_SMOKE_EXIT / R7_OK
#   r8  docs/evidence/3180/R8-residual-scan.txt
#       静态残留：调动函数体不再调用 effectiveOrgID、改用权威判定且守卫在场。
#       → R8_TRANSFER_LEGACY_CALLS / R8_TRANSFER_MEMBERSHIP_CALLS
#         / R8_GUARD_TOKEN / R8_OK
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r1→r8 顺序跑完，再跑一遍即可全绿。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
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
      sed -n '3,45p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    r[1-8]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3180.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3180.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3180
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
FIX_COMMIT_PIN="c2f09f6e1371bc6f56250b7e2de0ddd87ca889c0"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3156/#3183 同口径的 15433 实例），绝不连开发库。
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
# 改动（与 #3139/#3156/#3183 同口径）。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3180 … NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -E '^#3180 ' "$file" 2>/dev/null \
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
# 每个 token 都按合同期望值逐个对账（不是笼统「=1」），并写入 artifact。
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

row_r1() {
  row_go_case r1 R1-attribution-missing.txt \
    "#3180 R1：归属缺失（缓存 org_id 非空 + 无成员关系 + 有 iam_sub）→ 400 40002，IAM 0 写" \
    TestSiteTransferAttribution3180R1 \
    R1_HTTP=400 R1_CODE=40002 R1_MSG=1 R1_IAM_WRITES=0 R1_LOCAL_UNCHANGED=1 \
    R1_CRITICAL=0 R1_OK=1
}

row_r2() {
  row_go_case r2 R2-membership-authority.txt \
    "#3180 R2：有成员关系 + 缓存漂移 → 调动成功，IAM 组织取派生值" \
    TestSiteTransferAttribution3180R2 \
    R2_HTTP=200 R2_SITE_MOVED=1 R2_UNBIND_ORG_MATCH=1 R2_UNBIND_STALE_ORG=0 \
    R2_USERS_ORG=1 R2_OK=1
}

row_r3() {
  row_go_case r3 R3-merchant-direct-staff.txt \
    "#3180 R3：商户直属员工（无 site_members）设网点仍成功" \
    TestSiteTransferAttribution3180R3 \
    R3_HTTP=200 R3_UNBIND_ORG_MERCHANT=1 R3_SITE_ROW=1 R3_OK=1
}

row_r4() {
  row_go_case r4 R4-not-activated-local.txt \
    "#3180 R4：归属缺失但未激活 → 纯本地迁移，IAM 0 调用" \
    TestSiteTransferAttribution3180R4 \
    R4_HTTP=200 R4_IAM_WRITES=0 R4_SITE_ROW=1 R4_USERS_ORG=1 R4_OK=1
}

row_r5() {
  row_go_case r5 R5-attribution-unit.txt \
    "#3180 R5：归属判定单元语义（site / merchant 直属 / 影子行 / 仅缓存 / nil UUID）" \
    TestSiteTransferAttribution3180R5 \
    R5_SITE_ORG=1 R5_MERCHANT_ORG=1 R5_SHADOW_IGNORED=1 R5_MISSING=1 \
    R5_EFFECTIVE_MEMBERSHIP_FIRST=1 R5_EFFECTIVE_FALLBACK=1 R5_OK=1
}

row_r6() {
  row_go_case r6 R6-clear-site.txt \
    "#3180 R6：清空归属网点——归属缺失 40002；有成员关系 unbind 派生组织" \
    TestSiteTransferAttribution3180R6 \
    R6_HTTP=400 R6_CODE=40002 R6_IAM_WRITES=0 R6_DERIVED_UNBIND=1 R6_OK=1
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-build-smoke.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3180 R7：go build ./... + 包级编译冒烟（-run '^\\$'）"

  local build_rc smoke_rc
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r7-build.log" 2>&1
  build_rc=$?
  info "go build ./... exit=$build_rc"

  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^$' -count=1
  ) > "$WORK/r7-smoke.log" 2>&1
  smoke_rc=$?
  strip_ansi "$WORK/r7-smoke.log" > "$WORK/r7-smoke.log.clean"
  info "go test ./handlers -run '^$' (compile smoke) exit=$smoke_rc"

  local ok=1
  check R7_BUILD_EXIT 0 "$build_rc" || ok=0
  check R7_SMOKE_EXIT 0 "$smoke_rc" || ok=0
  emit R7_BUILD_EXIT "$build_rc" || ok=0
  emit R7_SMOKE_EXIT "$smoke_rc" || ok=0

  local row_ok=0
  [ "$ok" = "1" ] && row_ok=1
  check R7_OK 1 "$row_ok" || ok=0
  emit R7_OK "$row_ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r8() {
  ARTIFACT="$OUT_DIR/R8-residual-scan.txt"
  BODY="$WORK/r8.body"
  : > "$BODY"
  case_common_headers "#3180 R8：静态残留扫描（performSiteTransfer 函数体）"

  local src="$REPO/backend/handlers/user_staff.go"
  local body_file="$WORK/r8-transfer-body.txt"
  awk '/^func performSiteTransfer\(/{f=1} f{print} f&&/^}$/{exit}' "$src" > "$body_file"
  local body_lines
  body_lines="$(wc -l < "$body_file" | tr -d ' ')"
  info "extracted performSiteTransfer body lines=$body_lines"

  local legacy membership guard
  legacy="$(grep -Fc 'effectiveOrgID(' "$body_file" 2>/dev/null || true)"
  membership="$(grep -Fc 'membershipAttributionOrg(' "$body_file" 2>/dev/null || true)"
  guard="$(grep -Fc '账号归属缺失，请先补全成员关系' "$body_file" 2>/dev/null || true)"
  legacy="${legacy:-0}"
  membership="${membership:-0}"
  guard="${guard:-0}"

  local ok=1
  [ "$body_lines" -gt 20 ] || { info "MISMATCH body extraction too small lines=$body_lines"; ok=0; }
  check R8_TRANSFER_LEGACY_CALLS 0 "$legacy" || ok=0
  check R8_TRANSFER_MEMBERSHIP_CALLS 1 "$membership" || ok=0
  check R8_GUARD_TOKEN 1 "$guard" || ok=0
  emit R8_TRANSFER_LEGACY_CALLS "$legacy" || ok=0
  emit R8_TRANSFER_MEMBERSHIP_CALLS "$membership" || ok=0
  emit R8_GUARD_TOKEN "$guard" || ok=0

  local row_ok=0
  [ "$ok" = "1" ] && row_ok=1
  check R8_OK 1 "$row_ok" || ok=0
  emit R8_OK "$row_ok" || ok=0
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
