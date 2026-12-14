#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3363.sh — evidence runner for #3363
#   registration_address_3313_test.go 的夹具契约违规收敛（去掉局部 DDL 注入）。
#
# 用法（每个模式只产出一份 artifact，stdout 由计划合同重定向）：
#   bash scripts/verify-3363.sh r1   # 夹具守卫转绿 + 目标文件零 DDL/零 AutoMigrate/零豁免标记 + 同类残留
#   bash scripts/verify-3363.sh r2   # R4 失败注入仍在 Postgres 侧生效（含 GORM 层负例对照）
#   bash scripts/verify-3363.sh r3   # R1…R5 同轮全绿，既有 token 与 #3313 合同逐字一致
#   bash scripts/verify-3363.sh r4   # go build ./... + handlers 编译冒烟 + 改动面计数
#
# 约定（#3046 / AGENTS.md「证据 runner 与合同 token」）：
#   * 首行 provenance（verify_lib_provenance）、末行 `RESULT: PASS|FAIL`；
#     token 的唯一源是计划 `## Evidence Contract`（verify_lib_finish 对账，禁止手打）。
#   * 重命令（go build / go test）逐条经 heavy-run.sh 走 host 锁，锁只包单条命令。
#   * 测试库是一次性 PG（POSTGRES_PORT 默认 15433），绝不指向 dev/生产库。
#   * `go test` 一律 -v 并经 go-test-guard.sh 判定用例真实性（防死选择器假绿）。
#   * 负例对照用 `go test -overlay`，不修改工作树（不留 dirty 状态）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR:not-a-git-repo" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3363
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
TEST_FILE="backend/handlers/registration_address_3313_test.go"
GUARD="scripts/check-test-fixtures.sh"
GRANDFATHER_REMAIN="backend/handlers/pc_idle_2456_test.go"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$REPO/scripts/go-test-guard.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR:heavy-run.sh-not-executable:$HEAVY_RUN" >&2; exit 2; }

# 一次性测试库（白名单 ^tuneloop_test(_[a-z0-9_]+)?$，见 backend/handlers/main_test.go）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3363}"
case "$TUNELOOP_TEST_DB" in
  tuneloop_test|tuneloop_test_*) ;;
  *) echo "ERROR:TUNELOOP_TEST_DB must match ^tuneloop_test(_[a-z0-9_]+)?\$ (got $TUNELOOP_TEST_DB)" >&2; exit 2 ;;
esac

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || { echo "ERROR:workdir-create-failed" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  [ -n "$actual" ] || actual=0
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=$actual"
  fi
}

# heavy <timeout> <cwd> <cmd...> — one heavy command under the host lock.
heavy() {
  local tmo="$1" cwd="$2"
  shift 2
  local quoted
  quoted="$(printf '%q ' "$@")"
  bash "$HEAVY_RUN" --timeout "$tmo" -- bash -c "cd $(printf '%q' "$cwd") && exec $quoted"
}

# tok <log> TOKEN — last emitted value of a test token.
tok() {
  grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | tail -1 | sed -E "s/.*$2=//"
}

# ---------------------------------------------------------------------------
# R1 — 夹具守卫转绿；目标文件零 DDL / 零豁免标记；同类残留只剩 grandfather
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2

  local guard_out guard_rc pass=0 scanned=0 gf=0 ddl=0 viol=0
  guard_out="$(bash "$GUARD" 2>&1)"
  guard_rc=$?
  printf '%s\n' "$guard_out"
  printf 'GUARD_EXIT=%s\n' "$guard_rc"

  grep -qx 'RESULT: PASS' <<< "$guard_out" && [ "$guard_rc" = "0" ] && pass=1
  scanned="$(sed -n 's/^SCANNED=//p' <<< "$guard_out" | tail -1)"
  gf="$(sed -n 's/^GRANDFATHER=//p' <<< "$guard_out" | tail -1)"
  ddl="$(sed -n 's/^DDL=//p' <<< "$guard_out" | tail -1)"
  viol="$(sed -n 's/^VIOLATIONS=//p' <<< "$guard_out" | tail -1)"
  [ -n "$scanned" ] || scanned=0

  local scanned_ok=0
  [ "$scanned" -ge 420 ] 2>/dev/null && scanned_ok=1

  # 目标文件本身：局部 DDL 判据命中数 + 豁免标记数（两者都必须为 0）。
  # 守卫的 `ddl` 判据只覆盖 `Migrator().(DropTable|CreateTable)`（见
  # scripts/check-test-fixtures.sh 的 `ddl` grep）；文件里同属局部 DDL 的
  # `AutoMigrate` 不在守卫范围，因此这里单独计数，避免「守卫绿」被读成
  # 「AutoMigrate 也被拦住了」。
  local file_ddl file_allow file_automigrate
  file_ddl="$(grep -cE 'Migrator\(\)\.(DropTable|CreateTable)' "$TEST_FILE" 2>/dev/null || true)"
  file_allow="$(grep -c 'fixture-guard:allow' "$TEST_FILE" 2>/dev/null || true)"
  file_automigrate="$(grep -cE '\.AutoMigrate\(' "$TEST_FILE" 2>/dev/null || true)"
  case "$file_ddl" in ''|*[!0-9]*) file_ddl=0 ;; esac
  case "$file_allow" in ''|*[!0-9]*) file_allow=0 ;; esac
  case "$file_automigrate" in ''|*[!0-9]*) file_automigrate=0 ;; esac

  # 同类扫描：整个 handlers 测试树里还剩多少文件命中同一 DDL 判据（本文件之外）。
  local same_class=0 hit
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    [ "$hit" = "$TEST_FILE" ] && continue
    same_class=$((same_class + 1))
  done < <(git grep -lE 'Migrator\(\)\.(DropTable|CreateTable)' -- 'backend/handlers/*_test.go' 2>/dev/null || true)
  printf 'same_class_files=%s\n' "$same_class"
  printf 'grandfather_file=%s\n' "$GRANDFATHER_REMAIN"

  want GUARD_3363_PASS 1 "$pass"
  want GUARD_3363_SCANNED_MIN_OK 1 "$scanned_ok"
  want GUARD_3363_GRANDFATHER 7 "$gf"
  want GUARD_3363_DDL 0 "$ddl"
  want GUARD_3363_VIOLATIONS 0 "$viol"
  want FILE_3363_DDL_HITS 0 "$file_ddl"
  want FILE_3363_ALLOW_MARKER 0 "$file_allow"
  want FILE_3363_AUTOMIGRATE_HITS 0 "$file_automigrate"
  want SAME_CLASS_3363_REMAIN 1 "$same_class"

  # 红侧对照：claim base 的同一守卫必须仍是红的（证明本单真的把它改绿，
  # 而不是守卫本来就不看这个文件）。基线树从 git 对象导出到临时目录，不动工作树。
  local base_sha="$WORK/base" pre_out pre_rc pre_ddl pre_viol
  base_sha="$(git merge-base HEAD origin/develop 2>/dev/null || true)"
  if [ -z "$base_sha" ]; then
    fail "cannot resolve merge-base with origin/develop for the pre-fix control"
    printf 'PRE_FIX_3363_DDL=0\nPRE_FIX_3363_VIOLATIONS=0\n'
    return 0
  fi
  mkdir -p "$WORK/base" || { fail "cannot create pre-fix workdir"; return 0; }
  if ! git archive "$base_sha" backend/handlers 2>/dev/null | tar -x -C "$WORK/base" 2>/dev/null; then
    fail "cannot export the pre-fix tree ($base_sha)"
    printf 'PRE_FIX_3363_DDL=0\nPRE_FIX_3363_VIOLATIONS=0\n'
    return 0
  fi
  pre_out="$(bash "$GUARD" --root "$WORK/base/backend" 2>&1)"
  pre_rc=$?
  printf 'pre_fix_base=%s pre_fix_guard_exit=%s\n' "$base_sha" "$pre_rc"
  # 只回显判据行与违规清单；守卫自己的结论行用独立 token 表达，避免产物内出现
  # 与「本产物判定」混淆的守卫结论字样。
  printf '%s\n' "$pre_out" | grep -E '^(VIOLATION:|DDL=|VIOLATIONS=|SCANNED=)' || true
  if [ "$pre_rc" = "0" ]; then
    printf 'pre_fix_guard_verdict=GREEN\n'
  else
    printf 'pre_fix_guard_verdict=RED\n'
  fi
  pre_ddl="$(sed -n 's/^DDL=//p' <<< "$pre_out" | tail -1)"
  pre_viol="$(sed -n 's/^VIOLATIONS=//p' <<< "$pre_out" | tail -1)"
  want PRE_FIX_3363_DDL 1 "$pre_ddl"
  want PRE_FIX_3363_VIOLATIONS 1 "$pre_viol"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — R4 的失败注入仍在 Postgres 侧生效（含 GORM 层注入负例对照）
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\n' "$(verify_lib_commit)"
  printf 'test_db=%s host=%s port=%s\n' "$TUNELOOP_TEST_DB" "$POSTGRES_HOST" "$POSTGRES_PORT"

  local log="$WORK/r2.log" rc
  heavy 1800 "$REPO/backend" env \
    POSTGRES_HOST="$POSTGRES_HOST" POSTGRES_PORT="$POSTGRES_PORT" \
    POSTGRES_USER="$POSTGRES_USER" POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
    TUNELOOP_TEST_DB="$TUNELOOP_TEST_DB" \
    go test ./handlers -run '^TestRegistrationAddress3313R4FailureIsolated$' -count=1 -v >"$log" 2>&1
  rc=$?
  grep -E '^(=== RUN|--- (PASS|FAIL|SKIP):|PASS|FAIL|ok )|REG_ADDR_' "$log" || true
  printf 'R4_3363_TEST_EXIT=%s\n' "$rc"

  if ! gtg_verify_log "$log" "3363-r2"; then
    fail "go-test-guard: no test case actually executed"
  fi

  # 负例对照：同一用例、同一 fixture，但注入退化为 GORM 层 AddError（不动 DB）。
  # 用 -overlay 替换文件内容，不修改工作树。
  local overlay="$WORK/overlay.json" patched="$WORK/patched_test.go" neg_log="$WORK/r2-neg.log"
  sed -e 's|^\t\taddr.Detail = strings.Repeat("x", 501).*$|\t\t_ = tx.AddError(fmt.Errorf("injected gorm-layer failure for %s", addr.Detail))|' \
    "$TEST_FILE" >"$patched"
  if ! grep -q 'injected gorm-layer failure' "$patched"; then
    fail "negative control: patched copy does not contain the GORM-layer injection"
  else
    printf '{"Replace":{"%s":"%s"}}\n' "$REPO/$TEST_FILE" "$patched" >"$overlay"
    heavy 1800 "$REPO/backend" env \
      POSTGRES_HOST="$POSTGRES_HOST" POSTGRES_PORT="$POSTGRES_PORT" \
      POSTGRES_USER="$POSTGRES_USER" POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
      TUNELOOP_TEST_DB="$TUNELOOP_TEST_DB" \
      go test -overlay "$overlay" ./handlers -run '^TestRegistrationAddress3313R4FailureIsolated$' -count=1 -v >"$neg_log" 2>&1
    local neg_rc=$?
    grep -E '^(REG_ADDR_[A-Z0-9_]+=|--- (PASS|FAIL):)' "$neg_log" | sed -e 's/^REG_ADDR_/NEG_3363_/' | sed 's/^/neg:/' || true
    printf 'NEG_3363_EXIT=%s\n' "$neg_rc"
    printf 'NEG_3363_FAIL_DB_ERROR=%s\n' "$(tok "$neg_log" REG_ADDR_FAIL_DB_ERROR)"

    [ "$neg_rc" -ne 0 ] || fail "negative control: GORM-layer injection must turn the test red"
    [ "$(tok "$neg_log" REG_ADDR_FAIL_DB_ERROR)" = "0" ] \
      || fail "negative control: GORM-layer injection must not produce a Postgres SQLSTATE"
  fi

  want REG_ADDR_FAIL_BLOCKED 0 "$(tok "$log" REG_ADDR_FAIL_BLOCKED)"
  want REG_ADDR_FAIL_AUDIT_ROWS 1 "$(tok "$log" REG_ADDR_FAIL_AUDIT_ROWS)"
  want REG_ADDR_FAIL_DB_ERROR 1 "$(tok "$log" REG_ADDR_FAIL_DB_ERROR)"
  want R4_3363_TEST_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — R1…R5 同轮全绿；既有 token 与 #3313 合同逐字一致（回调无残留副作用）
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'test_db=%s host=%s port=%s\n' "$TUNELOOP_TEST_DB" "$POSTGRES_HOST" "$POSTGRES_PORT"

  local log="$WORK/r3.log" rc
  heavy 1800 "$REPO/backend" env \
    POSTGRES_HOST="$POSTGRES_HOST" POSTGRES_PORT="$POSTGRES_PORT" \
    POSTGRES_USER="$POSTGRES_USER" POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
    TUNELOOP_TEST_DB="$TUNELOOP_TEST_DB" \
    go test ./handlers -run '^TestRegistrationAddress3313R[1-5]' -count=1 -v >"$log" 2>&1
  rc=$?
  grep -E '^(--- (PASS|FAIL|SKIP):|PASS|FAIL|ok )|REG_ADDR_' "$log" || true
  printf 'R1R5_3363_EXIT=%s\n' "$rc"

  if ! gtg_verify_log "$log" "3363-r3"; then
    fail "go-test-guard: R1…R5 selector executed nothing"
  fi
  local ran
  ran="$(grep -cE '^--- PASS: TestRegistrationAddress3313R[1-5]' "$log" 2>/dev/null || true)"
  case "$ran" in ''|*[!0-9]*) ran=0 ;; esac
  [ "$ran" = "5" ] || fail "expected 5 passing R1…R5 cases, got $ran"

  want R1R5_3363_EXIT 0 "$rc"
  want REG_ADDR_PERSISTED 1 "$(tok "$log" REG_ADDR_PERSISTED)"
  want REG_ADDR_IS_DEFAULT 1 "$(tok "$log" REG_ADDR_IS_DEFAULT)"
  want REG_ADDR_REPLAY_ROWS 1 "$(tok "$log" REG_ADDR_REPLAY_ROWS)"
  want REG_ADDR_ABSENT_ROWS 0 "$(tok "$log" REG_ADDR_ABSENT_ROWS)"
  want REG_ADDR_FIRST_DEFAULT 1 "$(tok "$log" REG_ADDR_FIRST_DEFAULT)"
  want REG_ADDR_SECOND_DEFAULT 0 "$(tok "$log" REG_ADDR_SECOND_DEFAULT)"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — go build ./... + handlers 编译冒烟 + 基线→HEAD 改动面计数
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2

  local head base build_log build_rc smoke_log smoke_rc
  head="$(verify_lib_commit)" || return 2
  base="$(git merge-base "$head" origin/develop 2>/dev/null)" \
    || { echo "ERROR:cannot-resolve-merge-base-with-origin/develop" >&2; return 2; }
  printf 'head=%s\nbase=%s\n' "$head" "$base"

  build_log="$WORK/r4-build.log"
  heavy 1800 "$REPO/backend" go build ./... >"$build_log" 2>&1
  build_rc=$?
  tail -20 "$build_log" || true
  printf 'R4_3363_BUILD_EXIT=%s\n' "$build_rc"

  smoke_log="$WORK/r4-smoke.log"
  heavy 1800 "$REPO/backend" env \
    POSTGRES_HOST="$POSTGRES_HOST" POSTGRES_PORT="$POSTGRES_PORT" \
    POSTGRES_USER="$POSTGRES_USER" POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
    TUNELOOP_TEST_DB="$TUNELOOP_TEST_DB" \
    go test ./handlers -run '^$' -count=1 >"$smoke_log" 2>&1
  smoke_rc=$?
  tail -5 "$smoke_log" || true
  printf 'R4_3363_COMPILE_SMOKE_EXIT=%s\n' "$smoke_rc"

  local changed prod_files test_files
  changed="$(git diff --name-only "$base..$head" -- backend 2>/dev/null || true)"
  prod_files="$(printf '%s\n' "$changed" | grep '\.go$' | grep -v '_test\.go$' | grep -c . || true)"
  test_files="$(printf '%s\n' "$changed" | grep '_test\.go$' | grep -c . || true)"
  case "$prod_files" in ''|*[!0-9]*) prod_files=0 ;; esac
  case "$test_files" in ''|*[!0-9]*) test_files=0 ;; esac
  printf 'changed_backend_files=%s\n' "$(printf '%s\n' "$changed" | grep -c . || true)"

  want R4_3363_BUILD_EXIT 0 "$build_rc"
  want R4_3363_COMPILE_SMOKE_EXIT 0 "$smoke_rc"
  want R4_3363_PROD_FILES 0 "$prod_files"
  want R4_3363_TEST_FILES 1 "$test_files"
  return 0
}

BODY="$WORK/body.txt"
case "$MODE" in
  r1) run_r1 >"$BODY" 2>&1 ;;
  r2) run_r2 >"$BODY" 2>&1 ;;
  r3) run_r3 >"$BODY" 2>&1 ;;
  r4) run_r4 >"$BODY" 2>&1 ;;
esac
BODY_RC=$?
cat "$BODY"

if [ "$BODY_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  printf 'MODE_FAILED=%s rc=%s failed=%s\n' "$MODE" "$BODY_RC" "$FAILED" >&2
  verify_lib_result fail
  exit 1
fi

verify_lib_finish "$ISSUE" || exit 1
exit 0
