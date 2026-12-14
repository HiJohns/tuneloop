#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3357.sh — evidence runner for #3357
#   Gate 分层（L0/L1/L3）、TIA 三态、结果模型（decision_status）、Execution
#   Evidence v1 + Applicability v0、VaaS decision 边界、L3 单飞锁 + Join 去重、
#   非 Go 改动映射、L2 契约格式冻结。
#
# 用法：bash scripts/verify-3357.sh <r1|...|r12>
#   r1  docs/evidence/3357/R1-result-model.txt       结果模型 schema + 三份好证据 / 三份坏证据
#   r2  docs/evidence/3357/R2-changed-closure.txt    changed 档反向依赖闭包 + 默认 base
#   r3  docs/evidence/3357/R3-changed-empty.txt      无 Go 改动 → L0，不执行任何 Go 命令
#   r4  docs/evidence/3357/R4-tia-states.txt         TIA 三态严格语义（complete/conservative/incomplete）
#   r5  docs/evidence/3357/R5-fail-closed.txt        坏输入 fail-closed（不执行/不取锁/不写证据）
#   r6  docs/evidence/3357/R6-vaas-boundary.txt      VaaS 决策边界 + Owner 豁免留痕
#   r7  docs/evidence/3357/R7-budget-escalation.txt  预算超限升级 L3（不删包）
#   r8  docs/evidence/3357/R8-lock-join.txt          L3 单飞锁 + Join 去重 + 接管
#   r9  docs/evidence/3357/R9-evidence-applicability.txt evidence_id 确定性 + Applicability 三态
#   r10 docs/evidence/3357/R10-observation.txt       观测 token（时长/RSS/load/PG）
#   r11 docs/evidence/3357/R11-non-go-map.txt        非 Go 映射六类 + 高风险升级
#   r12 docs/evidence/3357/R12-docs-pin.txt          文档/口径收口（真实仓库文件）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 全部夹具都在 `git init` 的临时仓库里，桩 `go` 只做编排断言：零真实
#     build/test、零 DB、零网络。产物只输出 token 与计数，不回显被测命令日志
#     （否则会把全量痕迹带进证据，触发 pre-ready P20）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|r12) ;;
  *)
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3357
OUT_DIR="docs/evidence/$ISSUE"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'if [ "${VERIFY_KEEP:-0}" != "1" ]; then rm -rf "$WORK"; fi' EXIT

GIT_ID=(-c user.name=verify-3357 -c user.email=verify-3357@example.invalid)
FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

tok() { printf '%s\n' "${1:-}" | sed -n "s/^$2=//p" | head -1; }
is_int_tok() { case "${1:-}" in ''|*[!0-9]*) printf '0\n' ;; *) printf '1\n' ;; esac; }
has_pkg() { case ",${1:-}," in *",$2,"*) return 0 ;; esac; return 1; }

command -v jq >/dev/null 2>&1 || { echo "ERROR: jq missing" >&2; exit 2; }

# ---------------------------------------------------------------------------
# 桩 `go`（PATH 首位；夹具根由 STUB_ROOT 传入）
# ---------------------------------------------------------------------------
write_stub() {
  mkdir -p "$WORK/bin"
  cat >"$WORK/bin/go" <<'STUB'
#!/usr/bin/env bash
root="${STUB_ROOT:?STUB_ROOT missing}"
log="${STUB_LOG:-$root.stub.log}"
[ -n "${STUB_SLEEP:-}" ] && sleep "$STUB_SLEEP"
printf 'go %s\n' "$*" >>"$log" 2>/dev/null || true
cmd="${1:-}"
case "$cmd" in
  list)
    if [ "${STUB_LIST_FAIL:-0}" = "1" ]; then
      echo "stub: list failed" >&2
      exit 1
    fi
    b="$root/backend"
    printf '%s|tuneloop-backend|tuneloop-backend/services tuneloop-backend/models\n' "$b"
    printf '%s|tuneloop-backend/cmd/tool|tuneloop-backend/util\n' "$b/cmd/tool"
    printf '%s|tuneloop-backend/handlers|tuneloop-backend/models\n' "$b/handlers"
    printf '%s|tuneloop-backend/models|\n' "$b/models"
    printf '%s|tuneloop-backend/services|tuneloop-backend/models\n' "$b/services"
    printf '%s|tuneloop-backend/util|\n' "$b/util"
    exit 0
    ;;
  build) exit "${STUB_BUILD_EXIT:-0}" ;;
  test) exit "${STUB_EXIT:-0}" ;;
  *) exit 0 ;;
esac
STUB
  chmod +x "$WORK/bin/go"

  # GNU time 桩：把 KB 写进 -o 文件（R10 用）
  cat >"$WORK/bin/gtime" <<'GT'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -f) shift 2 ;;
    -o) out="${2:-}"; shift 2 ;;
    *) break ;;
  esac
done
"$@"
rc=$?
[ -n "$out" ] && printf '%s\n' "${STUB_RSS_KB:-204800}" >"$out"
exit "$rc"
GT
  chmod +x "$WORK/bin/gtime"
}

# ---------------------------------------------------------------------------
# 夹具仓
# ---------------------------------------------------------------------------
make_fixture() { # <dir>
  local d="$1"
  mkdir -p "$d/backend/models" "$d/backend/services" "$d/backend/handlers" \
    "$d/backend/util" "$d/backend/cmd/tool" "$d/docs" "$d/scripts"
  cp "$REPO/scripts/gate.sh" "$REPO/scripts/gate-impact-map.sh" \
    "$REPO/scripts/gate-evidence-lint.sh" "$REPO/scripts/gate-applicability.sh" \
    "$REPO/scripts/verify-request.sh" "$d/scripts/" || return 2
  chmod +x "$d/scripts/"*.sh
  printf 'module tuneloop-backend\n\ngo 1.22\n' >"$d/backend/go.mod"
  printf 'package main\n\nimport _ "tuneloop-backend/services"\n\nfunc main() {}\n' >"$d/backend/main.go"
  printf 'package models\n\ntype Pricing struct{}\n' >"$d/backend/models/pricing.go"
  printf 'package services\n\nimport _ "tuneloop-backend/models"\n' >"$d/backend/services/svc.go"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n' >"$d/backend/handlers/order.go"
  printf 'package handlers\n\nimport "testing"\n\nfunc TestOrderCreate(t *testing.T) {}\n' \
    >"$d/backend/handlers/order_test.go"
  printf 'package util\n\nfunc Str() string { return "" }\n' >"$d/backend/util/str.go"
  printf 'package main\n\nimport _ "tuneloop-backend/util"\n\nfunc main() {}\n' >"$d/backend/cmd/tool/main.go"
  printf 'notes\n' >"$d/docs/notes.md"
  git -C "$d" init -q -b main >/dev/null 2>&1 || return 2
  git -C "$d" "${GIT_ID[@]}" add -A >/dev/null 2>&1 || return 2
  git -C "$d" "${GIT_ID[@]}" commit -qm init >/dev/null 2>&1 || return 2
  git -C "$d" update-ref refs/remotes/origin/main HEAD || return 2
  return 0
}

fcommit() { # <dir> <msg>
  git -C "$1" "${GIT_ID[@]}" add -A >/dev/null 2>&1
  git -C "$1" "${GIT_ID[@]}" commit -qm "$2" >/dev/null 2>&1
}

gate_run() { # <dir> <lockdir> [args...]
  local d="$1" lk="$2"
  shift 2
  mkdir -p "$lk" 2>/dev/null || true
  LAST_OUT="$( cd "$d" && STUB_ROOT="$d" STUB_LOG="${STUB_LOG:-$d.stub.log}" \
    PATH="$WORK/bin:$PATH" GATE_LOCK_DIR="$lk" \
    bash "$d/scripts/gate.sh" "$@" 2>"$WORK/last.err" )"
  LAST_RC=$?
}

# gate_bg: 后台启动 gate，stdout/stderr 落到 <outfile>；pid 写入全局 BG_PID。
# 整个子 shell 必须一起重定向（否则子 shell 的 fd1 仍持有调用方的管道，
# `$(...)` 会一直等到被测命令结束）。
BG_PID=""
gate_bg() { # <dir> <lockdir> <outfile> [args...]
  local d="$1" lk="$2" out="$3"
  shift 3
  mkdir -p "$lk" 2>/dev/null || true
  ( cd "$d" && STUB_ROOT="$d" STUB_LOG="${STUB_LOG:-$d.stub.log}" \
    PATH="$WORK/bin:$PATH" GATE_LOCK_DIR="$lk" \
    bash "$d/scripts/gate.sh" "$@" ) >"$out" 2>&1 &
  BG_PID=$!
}

vreq() { # <dir> <outfile> [args...]
  local d="$1" out="$2"
  shift 2
  VREQ_OUT="$( cd "$d" && bash "$d/scripts/verify-request.sh" --out "$out" "$@" 2>&1 )"
  VREQ_RC=$?
}

lint_ev() { # <evidence> [--require-formal]
  LINT_OUT="$(bash "$REPO/scripts/gate-evidence-lint.sh" --evidence "$1" ${2:-} 2>&1)"
  LINT_RC=$?
}

appl() { # <dir> <evidence> <target>
  APPL_OUT="$( cd "$1" && bash "$1/scripts/gate-applicability.sh" \
    --evidence "$2" --target-commit "$3" 2>&1 )"
  APPL_RC=$?
}

# 执行类桩调用计数（build/test 才是"执行"；`go list` 是元数据解析）
stub_exec_count() { # <log>
  local n=0
  if [ -r "$1" ]; then n="$(grep -cE '^go (build|test)( |$)' "$1" 2>/dev/null)"; fi
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}
stub_full_suite_count() { # <log>
  local n=0
  if [ -r "$1" ]; then n="$(grep -cE '^go test \./\.\.\. ' "$1" 2>/dev/null)"; fi
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

write_stub
# 夹具仓只有一个 handlers 用例：分片请求固定 1 片（避免空分片，保持串行语义）
export GATE_HANDLERS_SHARDS=1

# ===========================================================================
# R1 — 结果模型 / schema / assurance / combination
# ===========================================================================
row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r1"
  make_fixture "$d" || return 2
  mkdir -p "$WORK/out/r1" "$WORK/locks/r1"
  local out="$WORK/out/r1"
  local base
  base="$(git -C "$d" rev-parse HEAD)"

  # (a) L0：纯文档
  printf 'more\n' >>"$d/docs/notes.md"; fcommit "$d" docs-only
  vreq "$d" "$out/dec0.json" --scope changed --base "$base" || fail "vreq l0 rc=$VREQ_RC"
  gate_run "$d" "$WORK/locks/r1" --scope changed --decision "$out/dec0.json" \
    --evidence-out "$out/e0.json" >/dev/null
  local rc0=$LAST_RC
  lint_ev "$out/e0.json"; local l0=$LINT_RC

  # (b) L1：单包改动
  git -C "$d" checkout -q main 2>/dev/null || true
  git -C "$d" reset -q --hard "$base"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers
  vreq "$d" "$out/dec1.json" --scope changed --base "$base" || fail "vreq l1 rc=$VREQ_RC"
  gate_run "$d" "$WORK/locks/r1" --scope changed --decision "$out/dec1.json" \
    --evidence-out "$out/e1.json" >/dev/null
  local rc1=$LAST_RC
  lint_ev "$out/e1.json"; local l1=$LINT_RC

  # (c) L3：全量
  vreq "$d" "$out/decA.json" --scope all || fail "vreq l3 rc=$VREQ_RC"
  gate_run "$d" "$WORK/locks/r1" --scope all --decision "$out/decA.json" \
    --evidence-out "$out/eA.json" >/dev/null
  local rcA=$LAST_RC
  lint_ev "$out/eA.json"; local lA=$LINT_RC

  local schema_ok=1
  [ "$rc0" = "0" ] && [ "$rc1" = "0" ] && [ "$rcA" = "0" ] || schema_ok=0
  [ "$l0" = "0" ] && [ "$l1" = "0" ] && [ "$lA" = "0" ] || schema_ok=0
  printf 'R1_GOOD_EXITS=%s,%s,%s\n' "$rc0" "$rc1" "$rcA"
  printf 'R1_GOOD_LINT=%s,%s,%s\n' "$l0" "$l1" "$lA"
  want R1_SCHEMA_OK 1 "$schema_ok"

  # 坏证据 1：缺 decision_status
  jq 'del(.decision_status)' "$out/eA.json" >"$out/bad-keys.json"
  lint_ev "$out/bad-keys.json"
  local keys_ok=0
  [ "$LINT_RC" = "1" ] && printf '%s' "$LINT_OUT" | grep -q 'EVIDENCE:missing_key:decision_status' && keys_ok=1
  [ "$keys_ok" = "1" ] || fail "bad-keys not rejected: $LINT_OUT"
  want R1_KEYS_OK 1 "$keys_ok"

  # 坏证据 2：L1 证据把 business_integration 写成 verified
  jq '.assurance.business_integration = "verified"' "$out/e1.json" >"$out/bad-assurance.json"
  lint_ev "$out/bad-assurance.json"
  local ass_ok=0
  [ "$LINT_RC" = "1" ] && printf '%s' "$LINT_OUT" | grep -q 'EVIDENCE:assurance_level_mismatch:L1:business_integration' && ass_ok=1
  [ "$ass_ok" = "1" ] || fail "bad-assurance not rejected: $LINT_OUT"
  want R1_ASSURANCE_OK 1 "$ass_ok"

  # 坏证据 3：非法 combination_assurance 枚举
  jq '.combination_assurance.status = "verified_by_L4"' "$out/eA.json" >"$out/bad-comb.json"
  lint_ev "$out/bad-comb.json"
  local comb_ok=0
  [ "$LINT_RC" = "1" ] && printf '%s' "$LINT_OUT" | grep -q 'EVIDENCE:bad_combination_status' && comb_ok=1
  [ "$comb_ok" = "1" ] || fail "bad-comb not rejected: $LINT_OUT"
  want R1_COMBINATION_OK 1 "$comb_ok"

  # required_level 由 decision 决定（三份证据逐一）
  local req_ok=1
  [ "$(jq -r '.required_level' "$out/e0.json")" = "L0" ] || req_ok=0
  [ "$(jq -r '.required_level' "$out/e1.json")" = "L1" ] || req_ok=0
  [ "$(jq -r '.required_level' "$out/eA.json")" = "L3" ] || req_ok=0
  printf 'R1_REQUIRED_LEVELS=%s,%s,%s\n' \
    "$(jq -r '.required_level' "$out/e0.json")" \
    "$(jq -r '.required_level' "$out/e1.json")" \
    "$(jq -r '.required_level' "$out/eA.json")"
  want R1_REQUIRED_LEVEL_OK 1 "$req_ok"

  # decision_status 枚举与语义
  local ds_ok=1 ds0 ds1 dsA
  ds0="$(jq -r '.decision_status' "$out/e0.json")"
  ds1="$(jq -r '.decision_status' "$out/e1.json")"
  dsA="$(jq -r '.decision_status' "$out/eA.json")"
  [ "$ds0" = "NOT_APPLICABLE" ] || ds_ok=0
  [ "$ds1" = "SATISFIED" ] || ds_ok=0
  [ "$dsA" = "SATISFIED" ] || ds_ok=0
  printf 'R1_DECISION_STATUS=%s,%s,%s\n' "$ds0" "$ds1" "$dsA"
  want R1_DECISION_ENUM_OK 1 "$ds_ok"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R2 — changed 闭包 = 反向依赖；默认 base 可解析
# ===========================================================================
row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r2"
  make_fixture "$d" || return 2
  local base
  base="$(git -C "$d" rev-parse HEAD)"

  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers

  gate_run "$d" "$WORK/locks/r2" --print --scope changed >/dev/null
  local rc=$LAST_RC out="$LAST_OUT"
  local got_base pkg_count pkg_list level
  got_base="$(tok "$out" GATE_BASE)"
  pkg_count="$(tok "$out" GATE_PACKAGES)"
  pkg_list="$(tok "$out" GATE_PACKAGE_LIST)"
  level="$(tok "$out" GATE_LEVEL)"

  printf 'R2_EXIT=%s\n' "$rc"
  printf 'R2_BASE=%s\n' "$got_base"
  printf 'R2_PACKAGES=%s\n' "$pkg_count"
  printf 'R2_LEVEL=%s\n' "$level"
  # 包名不含 "go test" 片段；只列 import path
  printf 'R2_PACKAGE_LIST=%s\n' "$pkg_list"

  local base_ok=0
  [ "$got_base" = "$base" ] && base_ok=1
  want R2_BASE_RESOLVED 1 "$base_ok"
  want R2_PKG_COUNT 2 "$pkg_count"
  want R2_LEVEL_L1 1 "$([ "$level" = "L1" ] && echo 1 || echo 0)"

  local excl=1
  has_pkg "$pkg_list" tuneloop-backend/handlers || excl=0
  has_pkg "$pkg_list" tuneloop-backend || excl=0
  for bad in tuneloop-backend/models tuneloop-backend/services tuneloop-backend/util tuneloop-backend/cmd/tool; do
    has_pkg "$pkg_list" "$bad" && excl=0
  done
  want R2_EXCLUDE_UNRELATED 1 "$excl"

  # 反向依赖证据：改 models → services 与 handlers 都必须进闭包
  git -C "$d" reset -q --hard "$base"
  printf 'package models\n\ntype Pricing struct{ A int }\n' >"$d/backend/models/pricing.go"
  fcommit "$d" models
  gate_run "$d" "$WORK/locks/r2" --print --scope changed >/dev/null
  local rev_list rev=0
  rev_list="$(tok "$LAST_OUT" GATE_PACKAGE_LIST)"
  printf 'R2_REVERSE_LIST=%s\n' "$rev_list"
  if has_pkg "$rev_list" tuneloop-backend/models \
     && has_pkg "$rev_list" tuneloop-backend/services \
     && has_pkg "$rev_list" tuneloop-backend/handlers; then
    rev=1
  fi
  want R2_REVERSE_DEP 1 "$rev"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R3 — 无 Go 改动 → L0，不执行任何 Go 命令
# ===========================================================================
row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r3"
  make_fixture "$d" || return 2
  local base log="$WORK/r3.stub.log"
  base="$(git -C "$d" rev-parse HEAD)"
  printf 'more\n' >>"$d/docs/notes.md"; fcommit "$d" docs-only

  vreq "$d" "$WORK/r3-dec.json" --scope changed --base "$base" || fail "vreq rc=$VREQ_RC"
  STUB_LOG="$log" gate_run "$d" "$WORK/locks/r3" --scope changed \
    --decision "$WORK/r3-dec.json" --evidence-out "$WORK/r3.json" >/dev/null
  local rc=$LAST_RC out="$LAST_OUT"
  local level pkg decision omitted runs
  level="$(tok "$out" GATE_LEVEL)"
  pkg="$(tok "$out" GATE_PACKAGES)"
  decision="$(jq -r '.decision_status' "$WORK/r3.json" 2>/dev/null)"
  omitted="$(jq -r '.omitted | length' "$WORK/r3.json" 2>/dev/null)"
  runs="$(stub_exec_count "$log")"
  local list_calls
  list_calls="$(grep -cE '^go list' "$log" 2>/dev/null || echo 0)"

  printf 'R3_EXIT=%s\n' "$rc"
  printf 'R3_LEVEL=%s\n' "$level"
  printf 'R3_PACKAGES=%s\n' "$pkg"
  printf 'R3_EXEC_CALLS=%s\n' "$runs"
  printf 'R3_METADATA_CALLS=%s\n' "$list_calls"
  printf 'R3_DECISION_STATUS=%s\n' "$decision"
  printf 'R3_OMITTED_LEN=%s\n' "$omitted"

  want R3_LEVEL_L0 1 "$([ "$level" = "L0" ] && echo 1 || echo 0)"
  want R3_PKG_COUNT 0 "$pkg"
  want R3_GO_RUNS 0 "$runs"
  want R3_DECISION_STATUS_NOTA 1 "$([ "$decision" = "NOT_APPLICABLE" ] && echo 1 || echo 0)"
  want R3_OMITTED_NONE 1 "$([ "$omitted" = "0" ] && echo 1 || echo 0)"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R4 — TIA 三态严格语义
# ===========================================================================
row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r4"
  make_fixture "$d" || return 2
  local base
  base="$(git -C "$d" rev-parse HEAD)"

  # (1) complete：只改 handlers
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers
  gate_run "$d" "$WORK/locks/r4" --print --scope changed >/dev/null
  local tia1 pkg1
  tia1="$(tok "$LAST_OUT" GATE_TIA_STATE)"
  pkg1="$(tok "$LAST_OUT" GATE_PACKAGES)"
  printf 'R4_COMPLETE_TIA=%s\nR4_COMPLETE_PACKAGES=%s\n' "$tia1" "$pkg1"
  want R4_TIA_COMPLETE 1 "$([ "$tia1" = "complete" ] && echo 1 || echo 0)"

  # (2) conservative：改模块根包（package main）
  git -C "$d" reset -q --hard "$base"
  printf 'package main\n\nimport _ "tuneloop-backend/services"\n\nfunc main() { _ = 1 }\n' \
    >"$d/backend/main.go"
  fcommit "$d" root
  gate_run "$d" "$WORK/locks/r4" --print --scope changed >/dev/null
  local tia2 pkg2
  tia2="$(tok "$LAST_OUT" GATE_TIA_STATE)"
  pkg2="$(tok "$LAST_OUT" GATE_PACKAGES)"
  printf 'R4_CONSERVATIVE_TIA=%s\nR4_CONSERVATIVE_PACKAGES=%s\n' "$tia2" "$pkg2"
  want R4_TIA_CONSERVATIVE 1 "$([ "$tia2" = "conservative" ] && echo 1 || echo 0)"
  want R4_CONSERVATIVE_WIDENED 1 "$([ "${pkg2:-0}" -gt "${pkg1:-0}" ] 2>/dev/null && echo 1 || echo 0)"

  # (3) incomplete：backend 下新增非 Go 文件（SQL）
  git -C "$d" reset -q --hard "$base"
  mkdir -p "$d/backend/db"
  printf 'CREATE TABLE t (id int);\n' >"$d/backend/db/schema.sql"
  fcommit "$d" sql
  vreq "$d" "$WORK/r4-dec.json" --scope changed --base "$base" || fail "vreq rc=$VREQ_RC"
  STUB_LOG="$WORK/r4.stub.log" gate_run "$d" "$WORK/locks/r4" --scope changed \
    --decision "$WORK/r4-dec.json" --evidence-out "$WORK/r4.json" >/dev/null
  local tia3 esc3 lvl3 ds3 unres3
  tia3="$(jq -r '.tia.status' "$WORK/r4.json" 2>/dev/null)"
  esc3="$(jq -r '.escalated' "$WORK/r4.json" 2>/dev/null)"
  lvl3="$(jq -r '.level' "$WORK/r4.json" 2>/dev/null)"
  ds3="$(jq -r '.decision_status' "$WORK/r4.json" 2>/dev/null)"
  unres3="$(jq -r '.tia.unresolved_dependencies | length' "$WORK/r4.json" 2>/dev/null)"
  printf 'R4_INCOMPLETE_TIA=%s\nR4_INCOMPLETE_ESCALATED=%s\nR4_INCOMPLETE_LEVEL=%s\n' \
    "$tia3" "$esc3" "$lvl3"
  printf 'R4_INCOMPLETE_DECISION=%s\nR4_UNRESOLVED_LEN=%s\n' "$ds3" "$unres3"
  want R4_TIA_INCOMPLETE 1 "$([ "$tia3" = "incomplete" ] && echo 1 || echo 0)"
  want R4_INCOMPLETE_ESCALATES 1 "$([ "$esc3" = "true" ] && [ "$lvl3" = "L3" ] && echo 1 || echo 0)"
  want R4_INCOMPLETE_INSUFFICIENT 1 "$([ "$ds3" = "INSUFFICIENT" ] && echo 1 || echo 0)"
  want R4_UNRESOLVED_NOT_CONSERVATIVE 1 \
    "$([ "$unres3" -gt 0 ] 2>/dev/null && [ "$tia3" = "incomplete" ] && echo 1 || echo 0)"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R5 — 坏输入 fail-closed
# ===========================================================================
row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r5"
  make_fixture "$d" || return 2
  local base lock="$WORK/locks/r5" log="$WORK/r5.stub.log"
  base="$(git -C "$d" rev-parse HEAD)"
  mkdir -p "$lock"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers

  local rc_scope rc_base rc_list rc_dec rc_exp
  # 1) 非法 scope
  STUB_LOG="$log" gate_run "$d" "$lock" --scope bogus >/dev/null
  rc_scope=$LAST_RC
  printf 'R5_BAD_SCOPE_MSG=%s\n' "$(grep -o 'ERROR:GATE_SCOPE_INVALID' "$WORK/last.err" | head -1)"

  # 2) 不可解析 base
  STUB_LOG="$log" gate_run "$d" "$lock" --scope changed --base nosuchref >/dev/null
  rc_base=$LAST_RC
  printf 'R5_BAD_BASE_MSG=%s\n' "$(grep -o 'ERROR:GATE_SCOPE_BASE_INVALID' "$WORK/last.err" | head -1)"

  # 3) go list 失败
  STUB_LOG="$log" STUB_LIST_FAIL=1 gate_run "$d" "$lock" --scope changed --base "$base" >/dev/null
  rc_list=$LAST_RC
  printf 'R5_LIST_FAIL_MSG=%s\n' "$(grep -o 'ERROR:GATE_SCOPE_LIST_FAILED' "$WORK/last.err" | head -1)"

  # 4) decision commit 不匹配（先出 decision，再提交新改动）
  vreq "$d" "$WORK/r5-dec.json" --scope changed --base "$base" || fail "vreq rc=$VREQ_RC"
  printf 'package util\n\nfunc Str() string { return "x" }\n' >"$d/backend/util/str.go"
  fcommit "$d" second
  STUB_LOG="$log" gate_run "$d" "$lock" --scope changed --base "$base" \
    --decision "$WORK/r5-dec.json" --evidence-out "$WORK/r5-evm.json" >/dev/null
  rc_dec=$LAST_RC
  printf 'R5_BAD_DECISION_MSG=%s\n' "$(grep -o 'ERROR:GATE_DECISION_COMMIT_MISMATCH' "$WORK/last.err" | head -1)"

  # 5) 过期 decision（篡改 expires_at；校验顺序保证先判过期再判 hash）
  vreq "$d" "$WORK/r5-dec2.json" --scope changed --base "$base" || fail "vreq rc=$VREQ_RC"
  jq '.expires_at = "2000-01-01T00:00:00Z"' "$WORK/r5-dec2.json" >"$WORK/r5-dec2-expired.json"
  STUB_LOG="$log" gate_run "$d" "$lock" --scope changed --base "$base" \
    --decision "$WORK/r5-dec2-expired.json" --evidence-out "$WORK/r5-evx.json" >/dev/null
  rc_exp=$LAST_RC
  printf 'R5_EXPIRED_MSG=%s\n' "$(grep -o 'ERROR:GATE_DECISION_EXPIRED' "$WORK/last.err" | head -1)"

  printf 'R5_EXITS=%s,%s,%s,%s,%s\n' "$rc_scope" "$rc_base" "$rc_list" "$rc_dec" "$rc_exp"

  want R5_BAD_SCOPE_EXIT 2 "$rc_scope"
  want R5_BAD_BASE_EXIT 2 "$rc_base"
  want R5_LIST_FAIL_EXIT 2 "$rc_list"
  want R5_BAD_DECISION_EXIT 2 "$rc_dec"
  want R5_EXPIRED_DECISION_EXIT 2 "$rc_exp"

  local execs no_lock no_ev
  execs="$(stub_exec_count "$log")"
  no_lock=1; no_ev=1
  if ls "$lock"/gate-*.lock >/dev/null 2>&1; then
    [ -s "$(ls "$lock"/gate-*.lock | head -1)" ] && no_lock=0
  fi
  for f in "$WORK/r5-evm.json" "$WORK/r5-evx.json"; do [ -e "$f" ] && no_ev=0; done
  printf 'R5_EXEC_CALLS=%s\nR5_LOCK_FILES=%s\n' "$execs" "$(ls "$lock" 2>/dev/null | wc -l | tr -d ' ')"
  want R5_NO_EXEC_ON_ERROR 1 "$([ "$execs" = "0" ] && echo 1 || echo 0)"
  want R5_NO_LOCK_ON_ERROR 1 "$no_lock"
  want R5_NO_EVIDENCE_ON_ERROR 1 "$no_ev"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R6 — VaaS 决策边界
# ===========================================================================
row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r6"
  make_fixture "$d" || return 2
  local base
  base="$(git -C "$d" rev-parse HEAD)"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers

  # (1) 有 decision → 正式证据
  vreq "$d" "$WORK/r6-dec.json" --scope changed --base "$base" || fail "vreq rc=$VREQ_RC"
  gate_run "$d" "$WORK/locks/r6" --scope changed --decision "$WORK/r6-dec.json" \
    --evidence-out "$WORK/r6-formal.json" >/dev/null
  lint_ev "$WORK/r6-formal.json" --require-formal
  local formal_true=0
  [ "$(jq -r '.formal' "$WORK/r6-formal.json")" = "true" ] && [ "$LINT_RC" = "0" ] && formal_true=1
  printf 'R6_FORMAL=%s\nR6_FORMAL_LINT_RC=%s\n' \
    "$(jq -r '.formal' "$WORK/r6-formal.json" 2>/dev/null)" "$LINT_RC"
  want R6_FORMAL_TRUE 1 "$formal_true"

  # (2) 无 decision → ad-hoc，正式门禁拒绝
  gate_run "$d" "$WORK/locks/r6" --scope changed --evidence-out "$WORK/r6-adhoc.json" >/dev/null
  local adhoc_formal adhoc_status
  adhoc_formal="$(jq -r '.formal' "$WORK/r6-adhoc.json" 2>/dev/null)"
  adhoc_status="$(jq -r '.decision_status' "$WORK/r6-adhoc.json" 2>/dev/null)"
  lint_ev "$WORK/r6-adhoc.json" --require-formal
  printf 'R6_ADHOC_FORMAL=%s\nR6_ADHOC_STATUS=%s\nR6_ADHOC_LINT_RC=%s\n' \
    "$adhoc_formal" "$adhoc_status" "$LINT_RC"
  want R6_ADHOC_FORMAL_FALSE 1 "$([ "$adhoc_formal" = "false" ] && echo 1 || echo 0)"
  want R6_ADHOC_UNVERIFIED 1 "$([ "$adhoc_status" = "UNVERIFIED" ] && echo 1 || echo 0)"
  want R6_DOWNSTREAM_REJECT 1 "$([ "$LINT_RC" = "3" ] && echo 1 || echo 0)"

  # (3) decision 要求 L3 + 传 changed → 升级，不降级
  vreq "$d" "$WORK/r6-dec3.json" --scope changed --base "$base" --level L3 || fail "vreq l3 rc=$VREQ_RC"
  gate_run "$d" "$WORK/locks/r6" --scope changed --decision "$WORK/r6-dec3.json" \
    --evidence-out "$WORK/r6-l3.json" >/dev/null
  local lvl3 req3
  lvl3="$(tok "$LAST_OUT" GATE_LEVEL)"
  req3="$(tok "$LAST_OUT" GATE_REQUIRED_LEVEL)"
  printf 'R6_NO_DOWNGRADE_LEVEL=%s\nR6_NO_DOWNGRADE_REQUIRED=%s\n' "$lvl3" "$req3"
  want R6_NO_DOWNGRADE 1 "$([ "$lvl3" = "L3" ] && [ "$req3" = "L3" ] && echo 1 || echo 0)"

  # (4) Owner 豁免：独立留痕 + 正式
  local head oid
  head="$(git -C "$d" rev-parse HEAD)"
  jq -n --arg owner "owner@example.invalid" --arg reason "phase1-trust-boundary" \
    --arg commit "$head" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema_version:"owner-override-v1", override_id:"owner-override-r6",
      owner:$owner, reason:$reason, scope:"changed", commit:$commit,
      timestamp:$ts, expires_at:"2099-01-01T00:00:00Z"}' >"$WORK/r6-ov-stage.json"
  oid="$(jq -S -c 'del(.override_hash)' "$WORK/r6-ov-stage.json" | sha256sum | awk '{print $1}')"
  jq --arg h "$oid" '.override_hash = $h' "$WORK/r6-ov-stage.json" >"$WORK/r6-ov.json"
  gate_run "$d" "$WORK/locks/r6" --scope changed --owner-override "$WORK/r6-ov.json" \
    --evidence-out "$WORK/r6-ov-ev.json" >/dev/null
  local ov_ev="$WORK/r6-ov-ev.owner-override.json" ov_ok=0 ov_formal=0
  if [ -r "$ov_ev" ]; then
    [ "$(jq -r '.owner_override.owner // ""' "$ov_ev")" = "owner@example.invalid" ] && ov_ok=1
    [ "$(jq -r '.formal' "$ov_ev")" = "true" ] && ov_formal=1
  fi
  printf 'R6_OVERRIDE_FILE=%s\nR6_OVERRIDE_RECORDED=%s\nR6_OVERRIDE_FORMAL=%s\n' \
    "$( [ -r "$ov_ev" ] && echo present || echo missing)" "$ov_ok" "$ov_formal"
  want R6_OVERRIDE_RECORDED 1 "$ov_ok"
  want R6_OVERRIDE_FORMAL 1 "$ov_formal"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R7 — 预算超限升级 L3（不删包）
# ===========================================================================
row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r7"
  make_fixture "$d" || return 2
  local base log="$WORK/r7.stub.log"
  base="$(git -C "$d" rev-parse HEAD)"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers
  vreq "$d" "$WORK/r7-dec.json" --scope changed --base "$base" || fail "vreq rc=$VREQ_RC"

  STUB_LOG="$log" GATE_L1_MAX_PACKAGES=1 gate_run "$d" "$WORK/locks/r7" --scope changed \
    --decision "$WORK/r7-dec.json" --evidence-out "$WORK/r7.json" >/dev/null
  local rc=$LAST_RC out="$LAST_OUT"
  local esc reason lvl omitted ds full
  esc="$(tok "$out" GATE_ESCALATED)"
  reason="$(tok "$out" GATE_ESCALATION_REASON)"
  lvl="$(tok "$out" GATE_LEVEL)"
  omitted="$(jq -r '.omitted | length' "$WORK/r7.json" 2>/dev/null)"
  ds="$(jq -r '.decision_status' "$WORK/r7.json" 2>/dev/null)"
  full="$(stub_full_suite_count "$log")"
  printf 'R7_EXIT=%s\nR7_ESCALATED=%s\nR7_REASON=%s\nR7_LEVEL=%s\n' "$rc" "$esc" "$reason" "$lvl"
  printf 'R7_OMITTED_LEN=%s\nR7_DECISION_STATUS=%s\nR7_FULL_SUITE_RUNS=%s\n' \
    "$omitted" "$ds" "$full"
  want R7_ESCALATED 1 "$([ "$esc" = "1" ] && echo 1 || echo 0)"
  want R7_REASON_BUDGET 1 "$([ "$reason" = "budget_exceeded" ] && echo 1 || echo 0)"
  want R7_LEVEL_L3 1 "$([ "$lvl" = "L3" ] && echo 1 || echo 0)"
  want R7_DECISION_INSUFFICIENT 1 "$([ "$ds" = "INSUFFICIENT" ] && echo 1 || echo 0)"
  want R7_OMITTED_NONE 1 "$([ "$omitted" = "0" ] && echo 1 || echo 0)"
  want R7_FULL_SUITE_RUNS 1 "$full"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R8 — L3 单飞锁 + Join 去重 + 接管 + 跨 scope 不 Join
# ===========================================================================
row_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r8"
  make_fixture "$d" || return 2
  local lock="$WORK/locks/r8" ablog="$WORK/r8-ab.stub.log" cdlog="$WORK/r8-cd.stub.log"
  mkdir -p "$lock"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers

  # --- (a) 运行期持锁 + 元数据
  local pidA
  STUB_LOG="$ablog" STUB_SLEEP=3 GATE_HANDLERS_SHARDS=1 \
    gate_bg "$d" "$lock" "$WORK/r8-a.out" --scope all --evidence-out "$WORK/r8-a.json"
  pidA="$BG_PID"
  local i=0 lockfile=""
  while [ "$i" -lt 80 ]; do
    lockfile="$(ls "$lock"/gate-*.lock 2>/dev/null | head -1)"
    if [ -n "$lockfile" ] && [ -n "$(ls "$lock"/join/*.json 2>/dev/null)" ]; then break; fi
    sleep 0.2
    i=$((i + 1))
  done
  local held=0
  if [ -n "$lockfile" ]; then
    if ! flock -n "$lockfile" true 2>/dev/null; then held=1; fi
  fi
  local meta_ok=1
  for k in owner_pid scope commit started_at; do
    grep -q "^${k}=" "$lockfile" 2>/dev/null || meta_ok=0
  done
  printf 'R8_LOCK_FILE=%s\nR8_HELD=%s\nR8_META=%s\n' \
    "$( [ -n "$lockfile" ] && echo present || echo missing)" "$held" "$meta_ok"
  want R8_LOCK_HELD 1 "$held"
  want R8_LOCK_META_OK 1 "$meta_ok"

  # --- (b) --print 不取锁（运行期也立即返回）
  local t0 t1 print_ok=0 prc
  t0="$(date +%s)"
  gate_run "$d" "$lock" --print --scope all >/dev/null
  prc=$LAST_RC
  t1="$(date +%s)"
  [ "$prc" = "0" ] && [ $((t1 - t0)) -le 2 ] && print_ok=1
  printf 'R8_PRINT_RC=%s\nR8_PRINT_SECONDS=%s\n' "$prc" "$((t1 - t0))"
  want R8_PRINT_NOLOCK 1 "$print_ok"

  # --- (c) 并发同 fingerprint → 只执行一次；第二个 join 并引用 leader 证据
  local pidB
  STUB_LOG="$ablog" GATE_HANDLERS_SHARDS=1 \
    gate_bg "$d" "$lock" "$WORK/r8-b.out" --scope all --evidence-out "$WORK/r8-b.json"
  pidB="$BG_PID"
  wait "$pidA" 2>/dev/null || true
  wait "$pidB" 2>/dev/null || true
  local join_b full execs
  join_b="$(sed -n 's/^GATE_JOIN=//p' "$WORK/r8-b.out" 2>/dev/null | head -1)"
  full="$(stub_full_suite_count "$ablog")"
  execs="$(stub_exec_count "$ablog")"
  printf 'R8_CONCURRENT_EXEC_CALLS=%s\nR8_CONCURRENT_FULL_SUITE=%s\nR8_SECOND_JOIN=%s\n' \
    "$execs" "$full" "${join_b:-none}"
  want R8_JOIN_SINGLE_EXEC 1 "$([ "$full" = "1" ] && echo 1 || echo 0)"

  local idA idB reused=0
  idA="$(jq -r '.evidence_id' "$WORK/r8-a.json" 2>/dev/null)"
  idB="$(jq -r '.evidence_id' "$WORK/r8-b.json" 2>/dev/null)"
  [ -n "$idA" ] && [ "$idA" = "$idB" ] && reused=1
  printf 'R8_EVIDENCE_IDS=%s,%s\nR8_REUSED=%s\n' "$idA" "$idB" "$reused"
  want R8_JOIN_REUSED 1 "$reused"

  # --- (d) 结束后可重获
  local released=0
  if [ -n "$lockfile" ] && flock -n "$lockfile" true 2>/dev/null; then released=1; fi
  printf 'R8_RELEASED=%s\n' "$released"
  want R8_LOCK_RELEASED 1 "$released"

  # --- (e) leader 被杀 → 等待者接管
  #     先做一个新提交：fingerprint 变化，避免直接复用上一轮的 completed 证据。
  printf 'package util\n\nfunc Str() string { return "y" }\n' >"$d/backend/util/str.go"
  fcommit "$d" takeover-basis
  STUB_ROOT="$d" STUB_LOG="$cdlog" STUB_SLEEP=5 GATE_HANDLERS_SHARDS=1 \
    GATE_LOCK_DIR="$lock" PATH="$WORK/bin:$PATH" \
    bash "$d/scripts/gate.sh" --scope all --evidence-out "$WORK/r8-c.json" \
    >"$WORK/r8-c.out" 2>&1 &
  local pidC=$! newest
  i=0
  while [ "$i" -lt 80 ]; do
    newest="$(ls -t "$lock"/join/*.json 2>/dev/null | head -1)"
    grep -q '"state": "running"' "$newest" 2>/dev/null && break
    sleep 0.2
    i=$((i + 1))
  done
  sleep 0.4
  kill -9 "$pidC" 2>/dev/null || true
  wait "$pidC" 2>/dev/null || true
  sleep 0.6
  STUB_LOG="$cdlog" GATE_HANDLERS_SHARDS=1 gate_run "$d" "$lock" --scope all \
    --evidence-out "$WORK/r8-d.json" >/dev/null
  local join_d takeover=0
  join_d="$(printf '%s\n' "$LAST_OUT" | sed -n 's/^GATE_JOIN=//p' | head -1)"
  [ "$join_d" = "takeover" ] && takeover=1
  printf 'R8_TAKEOVER_JOIN=%s\n' "${join_d:-none}"
  want R8_TAKEOVER 1 "$takeover"

  # --- (f) 跨 scope 不 Join
  local pidE
  STUB_LOG="$cdlog" STUB_SLEEP=3 GATE_HANDLERS_SHARDS=1 \
    gate_bg "$d" "$lock" "$WORK/r8-e.out" --scope all --evidence-out "$WORK/r8-e.json"
  pidE="$BG_PID"
  sleep 1
  gate_run "$d" "$lock" --scope changed --evidence-out "$WORK/r8-f.json" >/dev/null
  local join_f split=0
  join_f="$(printf '%s\n' "$LAST_OUT" | sed -n 's/^GATE_JOIN=//p' | head -1)"
  wait "$pidE" 2>/dev/null || true
  case "$join_f" in joined|reused) split=0 ;; *) split=1 ;; esac
  printf 'R8_SCOPE_CHANGED_JOIN=%s\n' "${join_f:-none}"
  want R8_SCOPE_SPLIT 1 "$split"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R9 — evidence_id 确定性 + Applicability 三态
# ===========================================================================
row_r9() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r9"
  make_fixture "$d" || return 2
  local base
  base="$(git -C "$d" rev-parse HEAD)"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers
  vreq "$d" "$WORK/r9-dec.json" --scope changed --base "$base" || fail "vreq rc=$VREQ_RC"

  gate_run "$d" "$WORK/locks/r9" --scope changed --decision "$WORK/r9-dec.json" \
    --evidence-out "$WORK/r9-1.json" >/dev/null
  gate_run "$d" "$WORK/locks/r9" --scope changed --decision "$WORK/r9-dec.json" \
    --evidence-out "$WORK/r9-2.json" >/dev/null
  local id1 id2 stable=0
  id1="$(jq -r '.evidence_id' "$WORK/r9-1.json" 2>/dev/null)"
  id2="$(jq -r '.evidence_id' "$WORK/r9-2.json" 2>/dev/null)"
  [ -n "$id1" ] && [ "$id1" = "$id2" ] && stable=1
  printf 'R9_EVIDENCE_ID_1=%s\nR9_EVIDENCE_ID_2=%s\n' "$id1" "$id2"
  want R9_EVIDENCE_ID_STABLE 1 "$stable"

  # 同 commit → APPLICABLE
  appl "$d" "$WORK/r9-1.json" HEAD
  local applicable=0
  [ "$APPL_RC" = "0" ] && printf '%s' "$APPL_OUT" | grep -q 'APPLICABILITY:APPLICABLE' && applicable=1
  printf 'R9_SAME_COMMIT_RC=%s\n' "$APPL_RC"
  want R9_APPLICABLE 1 "$applicable"

  # 新提交触及证据包闭包 → INVALID
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() { _ = 1 }\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" touch-closure
  appl "$d" "$WORK/r9-1.json" HEAD
  local invalid_diff=0
  [ "$APPL_RC" = "1" ] && printf '%s' "$APPL_OUT" | grep -q 'APPLICABILITY:INVALID' && invalid_diff=1
  printf 'R9_TOUCHED_RC=%s\n' "$APPL_RC"
  want R9_INVALID_DIFF 1 "$invalid_diff"

  # selector/runner 变化 → INVALID（对证据自己的 commit 评估，排除 diff 干扰）
  local orig
  orig="$(jq -r '.commit' "$WORK/r9-1.json")"
  jq '.selector_revision = "tia-v2"' "$WORK/r9-1.json" >"$WORK/r9-bad-selector.json"
  appl "$d" "$WORK/r9-bad-selector.json" "$orig"
  local invalid_rev=0
  [ "$APPL_RC" = "1" ] && printf '%s' "$APPL_OUT" | grep -q 'APPLICABILITY:INVALID' && invalid_rev=1
  printf 'R9_SELECTOR_RC=%s\n' "$APPL_RC"
  want R9_INVALID_REVISION 1 "$invalid_rev"

  # environment 变化 → UNKNOWN（exit 3，永不 APPLICABLE）
  jq '.environment_revision = "SomeOS 0.0 other"' "$WORK/r9-1.json" >"$WORK/r9-bad-env.json"
  appl "$d" "$WORK/r9-bad-env.json" "$orig"
  local unknown_env=0 unknown_not=0
  printf '%s' "$APPL_OUT" | grep -q 'APPLICABILITY:UNKNOWN' && unknown_env=1
  [ "$APPL_RC" = "3" ] && unknown_not=1
  printf 'R9_ENV_RC=%s\nR9_ENV_STATUS=%s\n' "$APPL_RC" "$(printf '%s\n' "$APPL_OUT" | sed -n 's/^APPLICABILITY://p' | head -1)"
  want R9_UNKNOWN_ENV 1 "$unknown_env"
  want R9_UNKNOWN_NOT_ACCEPTED 1 "$unknown_not"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R10 — 观测 token
# ===========================================================================
row_r10() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r10"
  make_fixture "$d" || return 2
  local log="$WORK/r10.stub.log"
  printf 'package handlers\n\nimport _ "tuneloop-backend/models"\n\nfunc Order() {}\n' \
    >"$d/backend/handlers/order.go"
  fcommit "$d" handlers

  # (a) GNU time 桩 → RSS 可解析
  STUB_LOG="$log" GATE_TIME_BIN="$WORK/bin/gtime" GATE_HANDLERS_SHARDS=1 \
    gate_run "$d" "$WORK/locks/r10" --scope all --evidence-out "$WORK/r10-a.json" >/dev/null
  local dur rss rss_src load pg
  dur="$(tok "$LAST_OUT" DURATION_SEC)"
  rss="$(tok "$LAST_OUT" MAX_RSS_MB)"
  rss_src="$(tok "$LAST_OUT" RSS_SOURCE)"
  load="$(tok "$LAST_OUT" HOST_LOAD1)"
  pg="$(tok "$LAST_OUT" PG_CONNECTIONS)"
  printf 'R10_DURATION=%s\nR10_RSS=%s\nR10_RSS_SOURCE=%s\nR10_LOAD=%s\nR10_PG=%s\n' \
    "$dur" "$rss" "$rss_src" "$load" "$pg"
  want R10_DURATION_INT 1 "$(is_int_tok "$dur")"
  want R10_RSS_INT 1 "$(is_int_tok "$rss")"
  want R10_RSS_SOURCE_OK 1 "$([ "$rss_src" = "gnu-time" ] && echo 1 || echo 0)"
  want R10_HOST_LOAD 1 "$(is_int_tok "$load")"
  want R10_PG_NONE 1 "$([ "$pg" = "none" ] && echo 1 || echo 0)"

  # (b) time 缺失 → none/0（不得伪造）
  STUB_LOG="$log" GATE_TIME_BIN="/nonexistent/time" GATE_HANDLERS_SHARDS=1 \
    gate_run "$d" "$WORK/locks/r10" --scope all >/dev/null
  local rss2 src2
  rss2="$(tok "$LAST_OUT" MAX_RSS_MB)"
  src2="$(tok "$LAST_OUT" RSS_SOURCE)"
  printf 'R10_MISSING_TIME_RSS=%s\nR10_MISSING_TIME_SOURCE=%s\n' "$rss2" "$src2"
  want R10_NO_FAKE_RSS 1 "$([ "$rss2" = "0" ] && [ "$src2" = "none" ] && echo 1 || echo 0)"

  # (c) 失败退出码不被观测改写
  STUB_LOG="$log" STUB_EXIT=7 GATE_HANDLERS_SHARDS=1 \
    gate_run "$d" "$WORK/locks/r10" --scope all >/dev/null
  local rc=$LAST_RC
  printf 'R10_FAIL_EXIT=%s\n' "$rc"
  want R10_EXIT_UNCHANGED 1 "$([ "$rc" = "7" ] && echo 1 || echo 0)"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R11 — 非 Go 映射六类 + 高风险升级
# ===========================================================================
row_r11() {
  verify_lib_provenance "$ISSUE" || return 2
  local d="$WORK/r11"
  make_fixture "$d" || return 2
  local base
  base="$(git -C "$d" rev-parse HEAD)"

  local paths="$WORK/r11-paths.txt"
  cat >"$paths" <<'P'
backend/handlers/order.go
backend/database/migrations/001_init.sql
frontend-mobile/src/pages/Home.jsx
scripts/gate.sh
docs/ops/example.md
backend/unknown.bin
P
  local map
  map="$(cd "$d" && bash "$d/scripts/gate-impact-map.sh" --file "$paths")"
  local cats lines
  lines="$(printf '%s\n' "$map" | grep -c .)"
  cats="$(printf '%s\n' "$map" | cut -f2 | LC_ALL=C sort -u | paste -sd, -)"
  printf 'R11_MAP_LINES=%s\nR11_MAP_CATEGORIES_LIST=%s\n' "$lines" "$cats"
  want R11_MAP_CATEGORIES 6 "$(printf '%s\n' "$map" | cut -f2 | LC_ALL=C sort -u | wc -l | tr -d ' ')"

  local no_ignore=1
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    printf '%s\n' "$map" | grep -q "^${p}	" || no_ignore=0
  done <"$paths"
  want R11_NO_SILENT_IGNORE 1 "$no_ignore"

  # 高风险 → required_level=L3
  mkdir -p "$d/backend/database/migrations"
  printf 'CREATE TABLE t (id int);\n' >"$d/backend/database/migrations/001_init.sql"
  vreq "$d" "$WORK/r11-sql.json" --scope changed --base "$base" || fail "vreq sql rc=$VREQ_RC"
  local req_sql
  req_sql="$(jq -r '.required_level' "$WORK/r11-sql.json" 2>/dev/null)"
  printf 'R11_SQL_REQUIRED=%s\n' "$req_sql"
  want R11_HIGH_RISK_L3 1 "$([ "$req_sql" = "L3" ] && echo 1 || echo 0)"

  # 前端 → non_go_impacts 且 covered=not_verified
  git -C "$d" checkout -q -- . 2>/dev/null || true
  rm -f "$d/backend/database/migrations/001_init.sql"
  mkdir -p "$d/frontend-mobile/src/pages"
  printf 'export default function Home() { return null }\n' >"$d/frontend-mobile/src/pages/Home.jsx"
  vreq "$d" "$WORK/r11-fe.json" --scope changed --base "$base" || fail "vreq fe rc=$VREQ_RC"
  local fe_cov
  fe_cov="$(jq -r '.non_go_impacts[] | select(.path=="frontend-mobile/src/pages/Home.jsx") | .covered' \
    "$WORK/r11-fe.json" 2>/dev/null)"
  printf 'R11_FRONTEND_COVERED=%s\n' "${fe_cov:-missing}"
  want R11_FRONTEND_DECLARED 1 "$([ "$fe_cov" = "not_verified" ] && echo 1 || echo 0)"

  # 未知扩展名 → unresolved_changes（端到端：decision → 真实 gate 执行 → 证据 → lint）
  rm -rf "$d/frontend-mobile"
  printf 'x\n' >"$d/notes.weird"
  vreq "$d" "$WORK/r11-unk.json" --scope changed --base "$base" || fail "vreq unk rc=$VREQ_RC"
  local unk
  unk="$(jq -r '.unresolved_changes | index("notes.weird") // "missing"' "$WORK/r11-unk.json" 2>/dev/null)"
  printf 'R11_UNRESOLVED_ENTRY=%s\n' "$unk"

  # R11_UNRESOLVED_RECORDED 不再只看 decision 字段：D9 的 unresolved 路径必须落在
  # `unresolved_changes`，且**不得**混进 `tia.unresolved_dependencies`（否则
  # tia.status=complete + 非空依赖会被 gate-evidence-lint 判红）。
  STUB_LOG="$WORK/r11.stub.log" gate_run "$d" "$WORK/locks/r11" --scope changed \
    --decision "$WORK/r11-unk.json" --evidence-out "$WORK/r11-unk-ev.json" >/dev/null
  local e2e_rc=$LAST_RC e2e_tia e2e_deps e2e_changes e2e_lint_rc e2e_lint
  e2e_tia="$(jq -r '.tia.status' "$WORK/r11-unk-ev.json" 2>/dev/null)"
  e2e_deps="$(jq -r '.tia.unresolved_dependencies | length' "$WORK/r11-unk-ev.json" 2>/dev/null)"
  e2e_changes="$(jq -r '.unresolved_changes | length' "$WORK/r11-unk-ev.json" 2>/dev/null)"
  e2e_lint="$(cd "$d" && bash "$d/scripts/gate-evidence-lint.sh" \
    --evidence "$WORK/r11-unk-ev.json" 2>&1)"
  e2e_lint_rc=$?
  printf 'R11_E2E_EXIT=%s\nR11_E2E_TIA=%s\nR11_E2E_TIA_UNRESOLVED=%s\n' \
    "$e2e_rc" "$e2e_tia" "${e2e_deps:-missing}"
  printf 'R11_E2E_UNRESOLVED_CHANGES=%s\nR11_E2E_LINT=%s\n' \
    "${e2e_changes:-missing}" "$(printf '%s' "$e2e_lint" | grep -o 'EVIDENCE: [A-Z]*' | head -1)"

  local e2e=1
  case "${e2e_tia:-}" in complete) ;; *) e2e=0 ;; esac
  case "${e2e_deps:-x}" in ''|*[!0-9]*) e2e=0 ;; *) [ "$e2e_deps" -eq 0 ] || e2e=0 ;; esac
  case "${e2e_changes:-x}" in ''|*[!0-9]*) e2e=0 ;; *) [ "$e2e_changes" -ge 1 ] || e2e=0 ;; esac
  [ "$e2e_lint_rc" -eq 0 ] || e2e=0
  [ "$(printf '%s' "$e2e_lint" | grep -o 'EVIDENCE: PASS' | head -1)" = "EVIDENCE: PASS" ] || e2e=0
  [ "$unk" != "missing" ] || e2e=0
  want R11_UNRESOLVED_RECORDED 1 "$e2e"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
# R12 — 文档与口径收口（真实仓库）
# ===========================================================================
row_r12() {
  verify_lib_provenance "$ISSUE" || return 2
  local dec="docs/ops/gate-design-review.md"
  local v31="docs/ops/gate-design-review-v3.1.md"
  local flow="docs/ops/gate-flow-contract.md"
  local wave="docs/ops/gate-wave-budget.md"
  local batch="scripts/batch-gate.sh"
  local n=0

  for f in "$dec" "$v31" "$flow" "$wave" "$batch"; do
    [ -r "$f" ] || { fail "missing doc: $f"; }
  done

  local dec_count
  dec_count="$(grep -cE '^### D[0-9]+ ' "$dec" 2>/dev/null || echo 0)"
  printf 'R12_D1_TO_D12=%s\n' "$dec_count"
  want R12_DECISION_COUNT 12 "$dec_count"

  local step_count
  step_count="$(grep -cE '^\| \*\*S[1-9]\*\* ' "$v31" 2>/dev/null || echo 0)"
  printf 'R12_STEP1_ROWS=%s\n' "$step_count"
  want R12_STEP1_TASKS 9 "$step_count"

  # 机器块键齐全
  local keys="scope_default scope_values changed_consumers changed_p5_wiring changed_closure compile_smoke levels result_model decision_status_values formal_requires_decision adhoc_formal adhoc_decision_status downgrade_policy owner_override tia_states incomplete_policy budget_overflow_policy omitted_policy assurance_dimensions combination_assurance_values l3_lock l3_lock_source l3_lock_timeout_default_sec join_policy join_vs_reuse non_go_mapping unresolved_policy evidence_schema evidence_emit evidence_emit_default applicability_schema applicability_values unknown_policy l2_contract l2_contract_revision l2_flow_contract_revision_recorded step1_tasks test_retirement_issue handlers_test_files handlers_top_tests handlers_skips handlers_issue_files handlers_parallel_calls"
  local missing=""
  for k in $keys; do
    grep -qE "^${k}:" "$dec" || missing="${missing}${missing:+,}${k}"
  done
  printf 'R12_MISSING_KEYS=%s\n' "${missing:-none}"
  want R12_MACHINE_BLOCK 1 "$([ -z "$missing" ] && echo 1 || echo 0)"

  # V3.1 章节 0–11
  local sec ok=1
  for sec in 0 1 2 3 4 5 6 7 8 9 10 11; do
    grep -qE "^## ${sec}\. " "$v31" || ok=0
  done
  local declared
  declared="$(grep -cE '^## [0-9]+\. ' "$v31" 2>/dev/null || echo 0)"
  printf 'R12_V31_SECTIONS=%s\n' "$declared"
  want R12_V31_SPEC_OK 1 "$ok"

  # L2 契约格式
  local fk fmiss=""
  for fk in flow owner contract_revision triggers required_tests environment criticality missing_test_policy; do
    grep -qE "(^|[^a-z_])${fk}:" "$flow" || fmiss="${fmiss}${fmiss:+,}${fk}"
  done
  local rev_rule=0
  grep -q 'contract_revision' "$flow" && grep -qE '递增|\+1|increment' "$flow" && rev_rule=1
  printf 'R12_FLOW_MISSING=%s\nR12_FLOW_REV_RULE=%s\n' "${fmiss:-none}" "$rev_rule"
  want R12_FLOW_CONTRACT_OK 1 "$([ -z "$fmiss" ] && [ "$rev_rule" = "1" ] && echo 1 || echo 0)"

  # 事实统计与实仓一致
  local live_files live_tests live_skips live_issue live_par
  live_files="$(git ls-tree -r HEAD --name-only backend/handlers | grep -c '_test\.go$')"
  live_tests="$(git grep -c '^func Test' HEAD -- 'backend/handlers/*_test.go' | awk -F: '{s+=$NF} END {print s+0}')"
  live_skips="$(git grep -c 't\.Skip' HEAD -- 'backend/handlers/*_test.go' | awk -F: '{s+=$NF} END {print s+0}')"
  live_issue="$(git ls-tree -r HEAD --name-only backend/handlers | grep '_test\.go$' | grep -cE '_[0-9]{3,5}_test\.go$')"
  live_par="$(git grep -c 't\.Parallel' HEAD -- 'backend/handlers/*_test.go' | awk -F: '{s+=$NF} END {print s+0}')"
  printf 'R12_LIVE=%s,%s,%s,%s,%s\n' "$live_files" "$live_tests" "$live_skips" "$live_issue" "$live_par"
  local facts=1
  [ "$(sed -n 's/^handlers_test_files: *//p' "$dec" | head -1)" = "$live_files" ] || facts=0
  [ "$(sed -n 's/^handlers_top_tests: *//p' "$dec" | head -1)" = "$live_tests" ] || facts=0
  [ "$(sed -n 's/^handlers_skips: *//p' "$dec" | head -1)" = "$live_skips" ] || facts=0
  [ "$(sed -n 's/^handlers_issue_files: *//p' "$dec" | head -1)" = "$live_issue" ] || facts=0
  [ "$(sed -n 's/^handlers_parallel_calls: *//p' "$dec" | head -1)" = "$live_par" ] || facts=0
  want R12_FACTS_MATCH_LIVE 1 "$facts"

  # 批次默认命令未变、无 --scope changed
  local batch_ok=0 changed_hits
  changed_hits="$(grep -c -- '--scope changed' "$batch" 2>/dev/null)"
  case "$changed_hits" in ''|*[!0-9]*) changed_hits=0 ;; esac
  grep -qxF "CMD='bash scripts/gate.sh --stream'" "$batch" && [ "$changed_hits" = "0" ] && batch_ok=1
  printf 'R12_BATCH_SCOPE_CHANGED_HITS=%s\n' "$changed_hits"
  want R12_BATCH_NO_CHANGED 1 "$batch_ok"

  # 波次 pin
  local pin=0
  grep -qE '^scope_default: all$' "$wave" && pin=1
  want R12_WAVE_SCOPE_PIN 1 "$pin"

  verify_lib_finish "$ISSUE"
}

# ===========================================================================
case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
  r8) row_r8 ;;
  r9) row_r9 ;;
  r10) row_r10 ;;
  r11) row_r11 ;;
  r12) row_r12 ;;
esac
rc=$?
[ "$FAILED" = "0" ] && [ "$rc" = "0" ] && exit 0
exit 1
