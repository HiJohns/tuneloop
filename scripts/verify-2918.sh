#!/usr/bin/env bash
# verify-2918.sh — Evidence Contract executor for #2918.
#
# 把 #2852 的「零用例 = 假绿」判据推广到其余全部 `go test` 证据执行器：
#   r1 → docs/evidence/2918/R1-guard-selftest.txt       守卫三形态红绿自检 + 编译冒烟豁免
#   r2 → docs/evidence/2918/R2-shim-runtime.txt         source-once shim 运行期四形态 + 显式 runner
#   r3 → docs/evidence/2918/R3-inventory-baseline.tsv   base 清点（文件集事实/恒等式/确定性/批清单）
#   r4 → docs/evidence/2918/R4-batch1-audit.tsv         批 1（S 类）覆盖 + 负例自检
#   r5 → docs/evidence/2918/R5-batch2-audit.tsv         批 2（V 类）覆盖 + 负例自检
#   r6 → docs/evidence/2918/R6-batch3-audit.tsv         批 3（F 类）覆盖 + 负例自检
#   r7 → docs/evidence/2918/R7-strict-audit.tsv         HEAD strict 覆盖 + 选择器存活清点
#   r8 → docs/evidence/2918/R8-syntax-and-diff.txt      语法 + diff 形态恒等式（每文件 +2/-0）
#   r9 → docs/evidence/2918/R9-real-executor.txt        真实执行器回归（verify-2423 r1 重跑）
#
# 用法：bash scripts/verify-2918.sh <r1..r9> [<row> ...]
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="85dfb8d729d17f67583ef235c7891031f8e38aa8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2918
EDIR="docs/evidence/$ISSUE"
TMP="$ROOT/tmp/evidence-$ISSUE"
AUDIT="scripts/audit-verify-guard.py"
ALLOWLIST="$EDIR/selector-allowlist.txt"

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-9]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1..r9> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1..r9> [<row> ...]" >&2
  exit 2
fi

mkdir -p "$EDIR" "$TMP" || exit 2

# 本机 /tmp 是 tmpfs：编译缓存必须落 HOME 大磁盘，否则 go test 编译期 quota exceeded。
export PATH="/usr/local/go/bin:${PATH}"
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" || exit 2

# 重命令（go build / go test）统一经 host 锁（#2651）。
HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-2700}" -- "$@"
  else
    "$@"
  fi
}

COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

dirty_flag() {
  local d
  # 只排除本单产物目录与 tmp/（不排除整棵 docs/evidence），跨 Issue 改写照样可见。
  d="$(git status --porcelain --untracked-files=no -- . ":(exclude)$EDIR" ':(exclude)tmp' 2>/dev/null)"
  if [ -z "$d" ]; then printf 'false'; else printf 'true'; fi
}

provenance() { printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)"; }

LAST_ARTIFACT=""
header() {
  LAST_ARTIFACT="$1"
  provenance > "$1"
}

token_is() { grep -Eq "^$2=$3\$" "$1"; }

# 逐行审计：在给定 git ref 上跑一次清点，把逐文件 TSV 写进 $TMP。
audit_tsv() { # <ref-or-HEAD> <outfile>
  local ref="$1" out="$2"
  python3 "$AUDIT" --ref "$ref" --out "$out" > "$out.tokens" 2>&1
}

finish() { # <artifact> <label>
  if [ "$1" = "PASS" ]; then
    printf 'RESULT: PASS\n' >> "$LAST_ARTIFACT"
    return 0
  fi
  printf 'RESULT: FAIL\n' >> "$LAST_ARTIFACT"
  return 1
}

# ---------------------------------------------------------------------------
# R1 守卫三形态红绿自检
# ---------------------------------------------------------------------------
row_r1() {
  local art="$EDIR/R1-guard-selftest.txt" dir rc log
  dir="$TMP/r1"
  mkdir -p "$dir"
  header "$art"

  # 7 段合成日志（与 G0 R1 fixture 一一对应）。
  printf 'ok  \ttuneloop-backend/handlers\t0.012s [no tests to run]\n' > "$dir/verbose-zero.log"
  {
    printf '=== RUN   TestSynthetic\n'
    printf -- '--- PASS: TestSynthetic (0.00s)\n'
    printf 'ok  \ttuneloop-backend/handlers\t0.013s\n'
  } > "$dir/verbose-real.log"
  {
    printf '=== RUN   TestSkippedOnly\n'
    printf -- '--- SKIP: TestSkippedOnly (0.00s)\n'
    printf 'ok  \ttuneloop-backend/handlers\t0.014s\n'
  } > "$dir/verbose-skip.log"
  printf 'ok  \ttuneloop-backend/handlers\t0.015s [no tests to run]\n' > "$dir/nonverbose-zero.log"
  printf 'ok  \ttuneloop-backend/handlers\t0.016s\n' > "$dir/nonverbose-real.log"
  printf '{"Time":"2026-01-01T00:00:00Z","Action":"pass","Package":"p","Test":"TestJsonGuard"}\n' > "$dir/json-real.log"

  bash scripts/go-test-guard.sh --self-test > "$dir/selftest.log" 2>&1
  rc=$?
  cat "$dir/selftest.log" >> "$art"
  printf 'SELFTEST_EXIT=%d\n' "$rc" >> "$art"

  guard_case() { # <log> <label>
    bash scripts/go-test-guard.sh --log "$1" "$2"
  }

  guard_case "$dir/verbose-zero.log" r1-verbose-zero > "$dir/verbose-zero.out" 2>&1
  printf 'VERBOSE_ZERO_EXIT=%d\n' "$?" >> "$art"
  cat "$dir/verbose-zero.out" >> "$art"
  if grep -qF '# RESULT: FAIL (r1-verbose-zero:' "$dir/verbose-zero.out"; then
    printf 'VERBOSE_ZERO_MARKER=1\n' >> "$art"
  else
    printf 'VERBOSE_ZERO_MARKER=0\n' >> "$art"
  fi

  guard_case "$dir/verbose-skip.log" r1-verbose-skip > "$dir/verbose-skip.out" 2>&1
  printf 'ALL_SKIP_EXIT=%d\n' "$?" >> "$art"

  guard_case "$dir/verbose-real.log" r1-verbose-real > "$dir/verbose-real.out" 2>&1
  printf 'VERBOSE_REAL_EXIT=%d\n' "$?" >> "$art"

  guard_case "$dir/nonverbose-zero.log" r1-nonverbose-zero > "$dir/nonverbose-zero.out" 2>&1
  printf 'NONVERBOSE_ZERO_EXIT=%d\n' "$?" >> "$art"

  guard_case "$dir/nonverbose-real.log" r1-nonverbose-real > "$dir/nonverbose-real.out" 2>&1
  printf 'NONVERBOSE_REAL_EXIT=%d\n' "$?" >> "$art"

  guard_case "$dir/json-real.log" r1-json-real > "$dir/json-real.out" 2>&1
  printf 'JSON_SELECTOR_EXIT=%d\n' "$?" >> "$art"

  # 编译冒烟豁免：走真实 go() 包装器（合成执行器 smoke 形态）。
  bash scripts/fixtures/gtg-synthetic-executor.sh "$dir/shim" > /dev/null 2>&1
  run_heavy bash "$dir/shim/smoke.sh" > "$dir/smoke.out" 2>&1
  if grep -qF 'ZERO_CASE_GUARD: exempt (compile-smoke)' "$dir/smoke.out"; then
    printf 'COMPILE_SMOKE_EXEMPT=1\n' >> "$art"
  else
    printf 'COMPILE_SMOKE_EXEMPT=0\n' >> "$art"
  fi
  # source 不得改变调用方 shell 选项（D6）。Round 1 audit Bug 2：
  # 旧夹具先 `set +eu` 再 source，缺陷实现（`$(set +o)` 在命令替换里丢失 errexit）
  # 同样 PASS → 不可区分。现在：**先 set -euo pipefail 再 source**，断言 `$-` 逐字不变。
  cat > "$dir/opts.sh" <<'OPTS'
#!/usr/bin/env bash
set -euo pipefail
before="$-"
. "$GUARD"
after="$-"
case "$before" in *e*) be=1 ;; *) be=0 ;; esac
case "$after" in *e*) ae=1 ;; *) ae=0 ;; esac
printf 'SOURCE_OPTIONS_BEFORE=%s\n' "$before"
printf 'SOURCE_OPTIONS_AFTER=%s\n' "$after"
if [ "$before" = "$after" ] && [ "$be" = "$ae" ]; then
  printf 'SOURCE_OPTIONS_PRESERVED=1\n'
else
  printf 'SOURCE_OPTIONS_PRESERVED=0\n'
  exit 1
fi
OPTS
  GUARD="$ROOT/scripts/go-test-guard.sh" bash "$dir/opts.sh" > "$dir/opts.out" 2>&1
  printf 'SOURCE_OPTIONS_EXIT=%d\n' "$?" >> "$art"
  cat "$dir/opts.out" >> "$art"

  # 负例（同路径红样）：上一版守卫（`$(set +o)` 快照）跑同一夹具必须判红，
  # 否则该 token 无鉴别力。上一版 = 最近第二次改动 scripts/go-test-guard.sh 的版本。
  local prev_guard_commit
  prev_guard_commit="$(git log --format=%H -2 -- scripts/go-test-guard.sh | tail -1)"
  if [ -n "$prev_guard_commit" ]; then
    mkdir -p "$dir/defect/scripts"
    git show "${prev_guard_commit}:scripts/go-test-guard.sh" > "$dir/defect/scripts/go-test-guard.sh" 2>/dev/null || true
  fi
  printf 'DEFECTIVE_GUARD_COMMIT=%s\n' "${prev_guard_commit:-none}" >> "$art"
  GUARD="$dir/defect/scripts/go-test-guard.sh" bash "$dir/opts.sh" > "$dir/opts-defect.out" 2>&1
  printf 'DEFECTIVE_GUARD_EXIT=%d\n' "$?" >> "$art"
  cat "$dir/opts-defect.out" >> "$art"
  if grep -qF 'SOURCE_OPTIONS_PRESERVED=0' "$dir/opts-defect.out" 2>/dev/null; then
    printf 'DEFECTIVE_GUARD_DETECTED=1\n' >> "$art"
  else
    printf 'DEFECTIVE_GUARD_DETECTED=0\n' >> "$art"
  fi

  local ok=1
  [ "$rc" -eq 0 ] || ok=0
  token_is "$art" SELFTEST PASS || ok=0
  token_is "$art" VERBOSE_ZERO_EXIT 1 || ok=0
  token_is "$art" VERBOSE_ZERO_MARKER 1 || ok=0
  token_is "$art" ALL_SKIP_EXIT 1 || ok=0
  token_is "$art" VERBOSE_REAL_EXIT 0 || ok=0
  token_is "$art" NONVERBOSE_ZERO_EXIT 1 || ok=0
  token_is "$art" NONVERBOSE_REAL_EXIT 0 || ok=0
  token_is "$art" JSON_SELECTOR_EXIT 0 || ok=0
  token_is "$art" COMPILE_SMOKE_EXEMPT 1 || ok=0
  token_is "$art" SOURCE_OPTIONS_PRESERVED 1 || ok=0
  token_is "$art" SOURCE_OPTIONS_EXIT 0 || ok=0
  token_is "$art" DEFECTIVE_GUARD_DETECTED 1 || ok=0
  [ "$ok" -eq 1 ] && finish PASS || finish FAIL
}

# ---------------------------------------------------------------------------
# R2 shim 运行期四形态 + 显式 runner
# ---------------------------------------------------------------------------
row_r2() {
  local art="$EDIR/R2-shim-runtime.txt" dir
  dir="$TMP/r2"
  mkdir -p "$dir"
  header "$art"

  bash scripts/fixtures/gtg-synthetic-executor.sh "$dir/shim" > "$dir/gen.log" 2>&1
  cat "$dir/gen.log" >> "$art"

  run_heavy bash "$dir/shim/real.sh" > "$dir/real.out" 2>&1
  printf 'REAL_SELECTOR_EXIT=%d\n' "$?" >> "$art"
  if grep -qE '^TESTS_EXECUTED=([1-9][0-9]*)' "$dir/real.out"; then
    printf 'REAL_SELECTOR_EXECUTED_GE1=1\n' >> "$art"
  else
    printf 'REAL_SELECTOR_EXECUTED_GE1=0\n' >> "$art"
  fi
  grep -E '^(TESTS_EXECUTED|ZERO_CASE_GUARD)=' "$dir/real.out" >> "$art" || true

  run_heavy bash "$dir/shim/dead.sh" > "$dir/dead.out" 2>&1
  printf 'DEAD_SELECTOR_EXIT=%d\n' "$?" >> "$art"
  if grep -qF 'ZERO_CASE_GUARD=FAIL' "$dir/dead.out"; then
    printf 'DEAD_SELECTOR_MARKER=1\n' >> "$art"
  else
    printf 'DEAD_SELECTOR_MARKER=0\n' >> "$art"
  fi
  grep -E '^(TESTS_EXECUTED|ZERO_CASE_GUARD)=' "$dir/dead.out" >> "$art" || true

  run_heavy bash "$dir/shim/full.sh" > "$dir/full.out" 2>&1
  printf 'FULL_PKG_EXIT=%d\n' "$?" >> "$art"
  grep -E '^(TESTS_EXECUTED|ZERO_CASE_GUARD)=' "$dir/full.out" >> "$art" || true

  run_heavy bash "$dir/shim/smoke.sh" > "$dir/smoke.out" 2>&1
  if grep -qF 'ZERO_CASE_GUARD: exempt (compile-smoke)' "$dir/smoke.out"; then
    printf 'COMPILE_SMOKE_EXEMPT=1\n' >> "$art"
  else
    printf 'COMPILE_SMOKE_EXEMPT=0\n' >> "$art"
  fi

  run_heavy bash scripts/run-go-test-verified.sh --workdir backend --pkg ./middleware \
    --selector '^TestAuditRouteTransferOwnership_2546$' --verbose --label r2-runner \
    > "$dir/runner.out" 2>&1
  printf 'RUNNER_EXIT=%d\n' "$?" >> "$art"
  grep -E '^(TESTS_EXECUTED|ZERO_CASE_GUARD)' "$dir/runner.out" >> "$art" || true

  # --- child-shell 形态（Round 1 audit Bug 1）------------------------------------
  # 真实执行器的拓扑是「父 shell source 守卫 → `run_heavy`/`bash -c` 在**新的 bash 进程**
  # 里跑 go test」。导出函数是唯一继承通道：只导出 go 会让 helper 在 child 里不可见，
  # 把通过的测试判成失败。这里用 stub go 隔离编译，只验守卫的继承行为。
  local stubbin="$dir/stub-bin"
  mkdir -p "$stubbin"
  cat > "$stubbin/go" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *NoSuchGuardFixture*) printf 'ok  \ttuneloop-backend/middleware\t0.010s [no tests to run]\n'; exit 0 ;;
esac
printf '=== RUN   TestStub\n'
printf -- '--- PASS: TestStub (0.00s)\n'
printf 'PASS\n'
printf 'ok  \ttuneloop-backend/middleware\t0.011s\n'
exit 0
STUB
  chmod +x "$stubbin/go"

  cat > "$dir/child-heavy.sh" <<'CHILD'
#!/usr/bin/env bash
set -uo pipefail
REPO_ROOT="$1"; STUB="$2"; SELECTOR="$3"
export PATH="$STUB:$PATH"
. "$REPO_ROOT/scripts/go-test-guard.sh"
run_heavy() { bash "$HOME/.config/opencode/scripts/heavy-run.sh" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-600}" -- "$@"; }
run_heavy go test ./middleware -run "$SELECTOR" -count=1 -v
CHILD
  cat > "$dir/child-bashc.sh" <<'CHILD'
#!/usr/bin/env bash
set -uo pipefail
REPO_ROOT="$1"; STUB="$2"; SELECTOR="$3"
export PATH="$STUB:$PATH"
. "$REPO_ROOT/scripts/go-test-guard.sh"
bash -c "go test ./middleware -run '$SELECTOR' -count=1 -v"
CHILD

  bash "$dir/child-heavy.sh" "$ROOT" "$stubbin" '^TestStub$' > "$dir/child-heavy.out" 2>&1
  printf 'CHILD_HEAVY_EXIT=%d\n' "$?" >> "$art"
  bash "$dir/child-heavy.sh" "$ROOT" "$stubbin" '^TestNoSuchGuardFixture_9999$' > "$dir/child-heavy-dead.out" 2>&1
  printf 'CHILD_HEAVY_DEAD_EXIT=%d\n' "$?" >> "$art"
  bash "$dir/child-bashc.sh" "$ROOT" "$stubbin" '^TestStub$' > "$dir/child-bashc.out" 2>&1
  printf 'CHILD_BASHC_EXIT=%d\n' "$?" >> "$art"
  bash "$dir/child-bashc.sh" "$ROOT" "$stubbin" '^TestNoSuchGuardFixture_9999$' > "$dir/child-bashc-dead.out" 2>&1
  printf 'CHILD_BASHC_DEAD_EXIT=%d\n' "$?" >> "$art"

  if grep -qE '^TESTS_EXECUTED=([1-9][0-9]*)' "$dir/child-heavy.out"; then
    printf 'CHILD_HEAVY_EXECUTED_GE1=1\n' >> "$art"
  else
    printf 'CHILD_HEAVY_EXECUTED_GE1=0\n' >> "$art"
  fi
  if grep -qF 'ZERO_CASE_GUARD=FAIL' "$dir/child-heavy-dead.out"; then
    printf 'CHILD_HEAVY_DEAD_MARKER=1\n' >> "$art"
  else
    printf 'CHILD_HEAVY_DEAD_MARKER=0\n' >> "$art"
  fi
  if grep -qE '^TESTS_EXECUTED=([1-9][0-9]*)' "$dir/child-bashc.out"; then
    printf 'CHILD_BASHC_EXECUTED_GE1=1\n' >> "$art"
  else
    printf 'CHILD_BASHC_EXECUTED_GE1=0\n' >> "$art"
  fi
  if grep -qF 'ZERO_CASE_GUARD=FAIL' "$dir/child-bashc-dead.out"; then
    printf 'CHILD_BASHC_DEAD_MARKER=1\n' >> "$art"
  else
    printf 'CHILD_BASHC_DEAD_MARKER=0\n' >> "$art"
  fi
  # 负例：child 内 helper 不可见（`gtg_verify_log: command not found`）→ 不得出现。
  local helper_missing=0
  if grep -qE 'gtg_[a-z_]+: command not found|command not found: gtg_' \
      "$dir/child-heavy.out" "$dir/child-heavy-dead.out" "$dir/child-bashc.out" "$dir/child-bashc-dead.out" 2>/dev/null; then
    helper_missing=1
  fi
  printf 'CHILD_HELPER_MISSING=%d\n' "$helper_missing" >> "$art"

  local ok=1
  token_is "$art" REAL_SELECTOR_EXIT 0 || ok=0
  token_is "$art" REAL_SELECTOR_EXECUTED_GE1 1 || ok=0
  token_is "$art" DEAD_SELECTOR_EXIT 1 || ok=0
  token_is "$art" DEAD_SELECTOR_MARKER 1 || ok=0
  token_is "$art" FULL_PKG_EXIT 0 || ok=0
  token_is "$art" COMPILE_SMOKE_EXEMPT 1 || ok=0
  token_is "$art" RUNNER_EXIT 0 || ok=0
  token_is "$art" CHILD_HEAVY_EXIT 0 || ok=0
  token_is "$art" CHILD_HEAVY_EXECUTED_GE1 1 || ok=0
  token_is "$art" CHILD_HEAVY_DEAD_EXIT 1 || ok=0
  token_is "$art" CHILD_HEAVY_DEAD_MARKER 1 || ok=0
  token_is "$art" CHILD_BASHC_EXIT 0 || ok=0
  token_is "$art" CHILD_BASHC_EXECUTED_GE1 1 || ok=0
  token_is "$art" CHILD_BASHC_DEAD_EXIT 1 || ok=0
  token_is "$art" CHILD_BASHC_DEAD_MARKER 1 || ok=0
  token_is "$art" CHILD_HELPER_MISSING 0 || ok=0
  [ "$ok" -eq 1 ] && finish PASS || finish FAIL
}

# ---------------------------------------------------------------------------
# R3 base 清点 + 冻结批清单一致性
# ---------------------------------------------------------------------------
row_r3() {
  local art="$EDIR/R3-inventory-baseline.tsv" tsv="$TMP/r3-base.tsv" base
  local tokens="$TMP/r3-tokens.txt"
  header "$art"
  base="$(git merge-base origin/develop HEAD)"
  printf 'BASE_REF=%s\n' "$base" >> "$art"
  printf 'TOOL_SHA=%s\n' "$(git hash-object "$AUDIT")" >> "$art"

  python3 "$AUDIT" --ref "$base" --out "$tsv" --determinism-check \
    --verify-batches "$EDIR" > "$tokens" 2>&1
  cat "$tokens" >> "$art"

  local total with got guarded unguarded raw inv literal variable nosel smoke cat_sum
  total="$(sed -n 's/^TOTAL_FILES=//p' "$tokens" | head -1)"
  with="$(sed -n 's/^WITH_GO_TEST=//p' "$tokens" | head -1)"
  guarded="$(sed -n 's/^GUARDED=//p' "$tokens" | head -1)"
  unguarded="$(sed -n 's/^UNGUARDED=//p' "$tokens" | head -1)"
  raw="$(sed -n 's/^RAW_GO_TEST_OCCURRENCES=//p' "$tokens" | head -1)"
  inv="$(sed -n 's/^INVOCATIONS=//p' "$tokens" | head -1)"
  literal="$(sed -n 's/^LITERAL=//p' "$tokens" | head -1)"
  variable="$(sed -n 's/^VARIABLE=//p' "$tokens" | head -1)"
  nosel="$(sed -n 's/^NO_SELECTOR=//p' "$tokens" | head -1)"
  smoke="$(sed -n 's/^COMPILE_SMOKE=//p' "$tokens" | head -1)"
  cat_sum="$(sed -n 's/^CATEGORY_SUM=//p' "$tokens" | head -1)"
  printf 'INVENTORY_TOTAL_FILES=%s\n' "$total" >> "$art"
  printf 'INVENTORY_WITH_GO_TEST=%s\n' "$with" >> "$art"
  printf 'INVENTORY_UNGUARDED=%s\n' "$unguarded" >> "$art"

  # 已接入基线：名单精确（#2852 的 4 个）。
  printf 'GUARDED_BEFORE=%s\n' "$guarded" >> "$art"
  local expected_guards
  expected_guards="scripts/verify-2375.sh scripts/verify-2454.sh scripts/verify-2461.sh scripts/verify-2852.sh"
  local actual_guards
  actual_guards="$(awk -F'\t' '$7==1 {print $1}' "$tsv" | sort | tr '\n' ' ' | sed 's/ $//')"
  printf 'GUARDED_NAMES=%s\n' "$actual_guards" >> "$art"
  if [ "$actual_guards" = "$expected_guards" ] && [ "$guarded" = "4" ]; then
    printf 'GUARDED_NAMES_MATCH=1\n' >> "$art"
  else
    printf 'GUARDED_NAMES_MATCH=0\n' >> "$art"
  fi

  ge() { if [ "${1:-0}" -ge "$2" ]; then printf 1; else printf 0; fi; }
  printf 'WITH_GO_TEST_GE_145=%s\n' "$(ge "$with" 145)" >> "$art"
  if [ "${unguarded:-0}" = "$((with - guarded))" ]; then
    printf 'UNGUARDED_IDENTITY=1\n' >> "$art"
  else
    printf 'UNGUARDED_IDENTITY=0\n' >> "$art"
  fi
  printf 'RAW_GO_TEST_OCCURRENCES_GE_400=%s\n' "$(ge "$raw" 400)" >> "$art"
  if [ "${inv:-0}" -ge "${with:-0}" ]; then
    printf 'INVOCATIONS_GE_FILES=1\n' >> "$art"
  else
    printf 'INVOCATIONS_GE_FILES=0\n' >> "$art"
  fi
  if [ "${cat_sum:-0}" = "${inv:-1}" ]; then
    printf 'CATEGORY_SUM_IDENTITY=1\n' >> "$art"
  else
    printf 'CATEGORY_SUM_IDENTITY=0\n' >> "$art"
  fi
  printf 'LITERAL_GE_50=%s\n' "$(ge "$literal" 50)" >> "$art"
  printf 'VARIABLE_GE_100=%s\n' "$(ge "$variable" 100)" >> "$art"
  printf 'NO_SELECTOR_GE_50=%s\n' "$(ge "$nosel" 50)" >> "$art"
  printf 'COMPILE_SMOKE_GE_30=%s\n' "$(ge "$smoke" 30)" >> "$art"

  # 冻结批清单正文（人读）+ 行数。
  local n
  for n in 1 2 3; do
    local list="$EDIR/batch-$n-files.txt"
    printf 'BATCH%s_FILES=%s\n' "$n" "$(grep -c . "$list" 2>/dev/null || echo 0)" >> "$art"
    sed 's/^/BATCH_FILE_'"$n"'=/' "$list" >> "$art"
  done

  local ok=1
  token_is "$art" GUARDED_BEFORE 4 || ok=0
  token_is "$art" GUARDED_NAMES_MATCH 1 || ok=0
  token_is "$art" WITH_GO_TEST_GE_145 1 || ok=0
  token_is "$art" UNGUARDED_IDENTITY 1 || ok=0
  token_is "$art" RAW_GO_TEST_OCCURRENCES_GE_400 1 || ok=0
  token_is "$art" INVOCATIONS_GE_FILES 1 || ok=0
  token_is "$art" CATEGORY_SUM_IDENTITY 1 || ok=0
  token_is "$art" LITERAL_GE_50 1 || ok=0
  token_is "$art" VARIABLE_GE_100 1 || ok=0
  token_is "$art" NO_SELECTOR_GE_50 1 || ok=0
  token_is "$art" COMPILE_SMOKE_GE_30 1 || ok=0
  token_is "$art" TOOL_DETERMINISTIC 1 || ok=0
  token_is "$art" BATCH_TOTAL_MATCH_UNGUARDED 1 || ok=0
  token_is "$art" BATCH_LISTS_DISJOINT 1 || ok=0
  token_is "$art" BATCH_NONEMPTY 3 || ok=0
  token_is "$art" BATCH_INVENTORY_MATCH 1 || ok=0
  token_is "$art" BATCH_LISTS_MATCH_BASELINE 1 || ok=0
  [ "$ok" -eq 1 ] && finish PASS || finish FAIL
}

# ---------------------------------------------------------------------------
# R4/R5/R6 批次覆盖审计（+ 负例自检）
# ---------------------------------------------------------------------------
row_batch() { # <1|2|3>
  local batch="$1" art="$EDIR/R4-batch1-audit.tsv" list tsv tokens
  case "$batch" in
    1) art="$EDIR/R4-batch1-audit.tsv" ;;
    2) art="$EDIR/R5-batch2-audit.tsv" ;;
    3) art="$EDIR/R6-batch3-audit.tsv" ;;
  esac
  list="$EDIR/batch-$batch-files.txt"
  tsv="$TMP/r${batch}-head.tsv"
  header "$art"
  printf 'BATCH=%s\n' "$batch" >> "$art"

  python3 "$AUDIT" --ref HEAD --out "$tsv" > "$tsv.tokens" 2>&1

  local declared actual unguarded_count inv_sum
  declared="$(grep -c . "$list" 2>/dev/null || echo 0)"
  actual=0
  unguarded_count=0
  inv_sum=0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    actual=$((actual + 1))
    local guard inv
    guard="$(awk -F'\t' -v f="$rel" '$1==f {print $7}' "$tsv")"
    inv="$(awk -F'\t' -v f="$rel" '$1==f {print $2}' "$tsv")"
    [ "${guard:-0}" = "1" ] || unguarded_count=$((unguarded_count + 1))
    inv_sum=$((inv_sum + ${inv:-0}))
  done < "$list"

  printf 'BATCH_FILES=%s\n' "$actual" >> "$art"
  printf 'BATCH_DECLARED=%s\n' "$declared" >> "$art"
  sed 's/^/BATCH_FILE=/' "$list" >> "$art"
  if [ "$actual" -ge 1 ]; then printf 'BATCH_FILES_GE_1=1\n' >> "$art"; else printf 'BATCH_FILES_GE_1=0\n' >> "$art"; fi
  if [ "$actual" = "$declared" ]; then printf 'BATCH_FILES_MATCH_LIST=1\n' >> "$art"; else printf 'BATCH_FILES_MATCH_LIST=0\n' >> "$art"; fi
  printf 'BATCH_UNGUARDED=%s\n' "$unguarded_count" >> "$art"
  if [ "$inv_sum" -ge 1 ]; then printf 'BATCH_INVOCATIONS_GE_1=1\n' >> "$art"; else printf 'BATCH_INVOCATIONS_GE_1=0\n' >> "$art"; fi

  python3 "$AUDIT" --self-test > "$TMP/r${batch}-selftest.out" 2>&1
  awk -F= '/^(DETECTS_UNGUARDED|DETECTS_DEAD_SELECTOR|GUARDED_NOT_FLAGGED)=/ {print "AUDIT_SELFTEST_" $0; next} {print}' \
    "$TMP/r${batch}-selftest.out" >> "$art"

  local ok=1
  token_is "$art" "BATCH" "$batch" || ok=0
  token_is "$art" BATCH_FILES_GE_1 1 || ok=0
  token_is "$art" BATCH_FILES_MATCH_LIST 1 || ok=0
  token_is "$art" BATCH_UNGUARDED 0 || ok=0
  token_is "$art" BATCH_INVOCATIONS_GE_1 1 || ok=0
  token_is "$art" AUDIT_SELFTEST_DETECTS_UNGUARDED 1 || ok=0
  [ "$ok" -eq 1 ] && finish PASS || finish FAIL
}

# ---------------------------------------------------------------------------
# R7 HEAD strict 覆盖 + 选择器存活清点
# ---------------------------------------------------------------------------
row_r7() {
  local art="$EDIR/R7-strict-audit.tsv" tsv="$TMP/r7-head.tsv"
  local tokens="$TMP/r7-tokens.txt"
  header "$art"
  printf 'TOOL_SHA=%s\n' "$(git hash-object "$AUDIT")" >> "$art"

  python3 "$AUDIT" --ref HEAD --out "$tsv" --strict --selectors \
    --allowlist "$ALLOWLIST" > "$tokens" 2>&1
  local rc=$?
  cat "$tokens" >> "$art"
  printf 'STRICT_EXIT=%d\n' "$rc" >> "$art"

  local with guarded unguarded resolved dynamic indirect
  with="$(sed -n 's/^WITH_GO_TEST=//p' "$tokens" | head -1)"
  guarded="$(sed -n 's/^GUARDED=//p' "$tokens" | head -1)"
  unguarded="$(sed -n 's/^UNGUARDED_FILES=//p' "$tokens" | head -1)"
  resolved="$(sed -n 's/^RESOLVED=//p' "$tokens" | head -1)"
  dynamic="$(sed -n 's/^DYNAMIC=//p' "$tokens" | head -1)"
  indirect="$(sed -n 's/^INDIRECT=//p' "$tokens" | head -1)"

  printf 'TOTAL_FILES_WITH_GO_TEST=%s\n' "$with" >> "$art"
  printf 'GUARDED_FILES=%s\n' "$guarded" >> "$art"
  if [ "${with:-0}" -ge 145 ]; then printf 'TOTAL_FILES_WITH_GO_TEST_GE_145=1\n' >> "$art"; else printf 'TOTAL_FILES_WITH_GO_TEST_GE_145=0\n' >> "$art"; fi
  if [ "${guarded:-0}" = "${with:-x}" ] && [ "${with:-0}" -gt 0 ]; then
    printf 'GUARDED_EQ_TOTAL=1\n' >> "$art"
  else
    printf 'GUARDED_EQ_TOTAL=0\n' >> "$art"
  fi
  if [ "${resolved:-0}" -ge 100 ]; then printf 'SELECTORS_RESOLVED_GE_100=1\n' >> "$art"; else printf 'SELECTORS_RESOLVED_GE_100=0\n' >> "$art"; fi
  printf 'DYNAMIC_SELECTORS=%s\n' "${dynamic:-0}" >> "$art"
  printf 'INDIRECT_INVOCATIONS=%s\n' "${indirect:-0}" >> "$art"

  python3 "$AUDIT" --self-test > "$TMP/r7-selftest.out" 2>&1
  awk -F= '/^(DETECTS_UNGUARDED|DETECTS_DEAD_SELECTOR|GUARDED_NOT_FLAGGED)=/ {print "AUDIT_SELFTEST_" $0; next} {print}' \
    "$TMP/r7-selftest.out" >> "$art"

  local ok=1
  [ "$rc" -eq 0 ] || ok=0
  token_is "$art" TOTAL_FILES_WITH_GO_TEST_GE_145 1 || ok=0
  token_is "$art" GUARDED_EQ_TOTAL 1 || ok=0
  token_is "$art" UNGUARDED_FILES 0 || ok=0
  token_is "$art" DEAD_UNEXEMPTED 0 || ok=0
  token_is "$art" GATED_DEAD 3 || ok=0
  token_is "$art" SELECTORS_RESOLVED_GE_100 1 || ok=0
  token_is "$art" AUDIT_SELFTEST_DETECTS_DEAD_SELECTOR 1 || ok=0
  [ "$ok" -eq 1 ] && finish PASS || finish FAIL
}

# ---------------------------------------------------------------------------
# R8 语法 + diff 形态恒等式
# ---------------------------------------------------------------------------
row_r8() {
  local art="$EDIR/R8-syntax-and-diff.txt" base tsv
  header "$art"
  base="$(git merge-base origin/develop HEAD)"
  printf 'BASE_REF=%s\n' "$base" >> "$art"

  # 1) bash -n：改动过的 144 个执行器 + 新增脚本 + 守卫。
  local files=() n bash_fail=0
  while IFS= read -r rel; do
    [ -n "$rel" ] && files+=("$rel")
  done < <(cat "$EDIR"/batch-?-files.txt)
  files+=("scripts/go-test-guard.sh" "scripts/run-go-test-verified.sh" "scripts/verify-2918.sh")
  for n in "${files[@]}"; do
    if ! bash -n "$n" 2>> "$art"; then
      bash_fail=$((bash_fail + 1))
      printf 'BASH_N_FAIL_FILE=%s\n' "$n" >> "$art"
    fi
  done
  printf 'BASH_N_FILES=%s\n' "${#files[@]}" >> "$art"
  printf 'BASH_N_FAIL=%s\n' "$bash_fail" >> "$art"
  if [ "${#files[@]}" -ge 141 ]; then printf 'BASH_N_FILES_GE_141=1\n' >> "$art"; else printf 'BASH_N_FILES_GE_141=0\n' >> "$art"; fi

  # 2) py_compile：审计工具。
  if python3 -m py_compile "$AUDIT" 2>> "$art"; then
    printf 'PY_COMPILE_OK=1\n' >> "$art"
  else
    printf 'PY_COMPILE_OK=0\n' >> "$art"
  fi

  # 3) diff 形态：每个接线文件只允许 +2/-0，且从 HEAD 去掉这 2 行后必须与 base 逐字一致。
  tsv="$TMP/r8-numstat.tsv"
  # 本单证据执行器 scripts/verify-2918.sh 自身不算「接线文件」（它是新增，不是 +2 行转换）。
  git diff --numstat "$base"..HEAD -- 'scripts/verify-*' ':(exclude)scripts/verify-2918.sh' > "$tsv"
  local changed added removed
  changed="$(grep -c . "$tsv" || true)"
  added="$(awk '{a+=$1} END {print a+0}' "$tsv")"
  removed="$(awk '{r+=$2} END {print r+0}' "$tsv")"
  printf 'VERIFY_FILES_CHANGED=%s\n' "$changed" >> "$art"
  printf 'ADDED_LINES=%s\n' "$added" >> "$art"
  printf 'REMOVED_LINES=%s\n' "$removed" >> "$art"

  local batch_total=0
  while IFS= read -r rel; do [ -n "$rel" ] && batch_total=$((batch_total + 1)); done < <(cat "$EDIR"/batch-?-files.txt)
  if [ "$changed" = "$batch_total" ]; then printf 'VERIFY_FILES_CHANGED_MATCH_BATCH_TOTAL=1\n' >> "$art"; else printf 'VERIFY_FILES_CHANGED_MATCH_BATCH_TOTAL=0\n' >> "$art"; fi
  if [ "$added" = "$((2 * changed))" ]; then printf 'ADDED_LINES_EQ_2X=1\n' >> "$art"; else printf 'ADDED_LINES_EQ_2X=0\n' >> "$art"; fi
  printf 'REMOVED_LINES_CHECK=%s\n' "$removed" >> "$art"
  if [ "$removed" = "0" ]; then printf 'REMOVED_LINES_ZERO=1\n' >> "$art"; else printf 'REMOVED_LINES_ZERO=0\n' >> "$art"; fi

  # 4) 非转换 hunk：去掉新增的 2 行后与 base 完全一致。
  local nonconv=0 rel
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if ! python3 - "$base" "$rel" >> "$art" 2>&1 <<'PY'
import subprocess, sys
base, rel = sys.argv[1], sys.argv[2]
head = subprocess.run(["git", "show", f"HEAD:{rel}"], capture_output=True, text=True).stdout
old = subprocess.run(["git", "show", f"{base}:{rel}"], capture_output=True, text=True).stdout
marker = "# #2918: 零用例守卫"
source = "go-test-guard.sh"
lines = head.splitlines(keepends=True)
if len(lines) < 3 or marker not in lines[1] or source not in lines[2]:
    print(f"NON_CONVERSION={rel}")
    sys.exit(1)
stripped = lines[0] + "".join(lines[3:])
if stripped != old:
    print(f"NON_CONVERSION={rel}")
    sys.exit(1)
PY
    then
      nonconv=$((nonconv + 1))
    fi
  done < <(cat "$EDIR"/batch-?-files.txt)
  printf 'NON_CONVERSION_HUNKS=%s\n' "$nonconv" >> "$art"

  local ok=1
  token_is "$art" BASH_N_FILES_GE_141 1 || ok=0
  token_is "$art" BASH_N_FAIL 0 || ok=0
  token_is "$art" PY_COMPILE_OK 1 || ok=0
  token_is "$art" VERIFY_FILES_CHANGED_MATCH_BATCH_TOTAL 1 || ok=0
  token_is "$art" ADDED_LINES_EQ_2X 1 || ok=0
  token_is "$art" REMOVED_LINES 0 || ok=0
  token_is "$art" NON_CONVERSION_HUNKS 0 || ok=0
  [ "$ok" -eq 1 ] && finish PASS || finish FAIL
}

# ---------------------------------------------------------------------------
# R9 真实执行器回归
# ---------------------------------------------------------------------------
row_r9() {
  local art="$EDIR/R9-real-executor.txt" outdir regen hist_before hist_after rc
  outdir="$EDIR/regen-2423"
  regen="$outdir/R1-t23.txt"
  header "$art"
  mkdir -p "$outdir"

  hist_before="$(sha256sum docs/evidence/2423/R1-t23.txt 2>/dev/null | awk '{print $1}')"
  printf 'HISTORICAL_SHA256_BEFORE=%s\n' "${hist_before:-missing}" >> "$art"

  export OUT_DIR="$outdir"
  run_heavy bash scripts/verify-2423.sh r1 > "$TMP/r9-executor.out" 2>&1
  rc=$?
  unset OUT_DIR
  printf 'EXECUTOR_EXIT=%d\n' "$rc" >> "$art"
  grep -E '^(TESTS_EXECUTED|ZERO_CASE_GUARD)' "$TMP/r9-executor.out" | head -6 >> "$art" || true

  if grep -qF -- '--- PASS: TestComputeRefundSpecT23_2423' "$regen" 2>/dev/null; then
    printf 'REAL_PASS_LINE=1\n' >> "$art"
  else
    printf 'REAL_PASS_LINE=0\n' >> "$art"
  fi
  if grep -qF 'ZERO_CASE_GUARD' "$regen" 2>/dev/null; then
    printf 'SHIM_MARKER=1\n' >> "$art"
  else
    printf 'SHIM_MARKER=0\n' >> "$art"
  fi
  if grep -qE '^TESTS_EXECUTED=([1-9][0-9]*)' "$regen" 2>/dev/null; then
    printf 'TESTS_EXECUTED_GE1=1\n' >> "$art"
  else
    printf 'TESTS_EXECUTED_GE1=0\n' >> "$art"
  fi

  hist_after="$(sha256sum docs/evidence/2423/R1-t23.txt 2>/dev/null | awk '{print $1}')"
  printf 'HISTORICAL_SHA256_AFTER=%s\n' "${hist_after:-missing}" >> "$art"
  if [ -n "$hist_before" ] && [ "$hist_before" = "$hist_after" ]; then
    printf 'HISTORICAL_UNTOUCHED=1\n' >> "$art"
  else
    printf 'HISTORICAL_UNTOUCHED=0\n' >> "$art"
  fi

  # --- 真实执行器经 run_heavy 执行（Round 1 audit Bug 1 的真实拓扑）-------------
  # 在一次性 worktree 里跑 scripts/verify-2706.sh r1（其内部 `run_heavy go test ./services`），
  # 不触碰主工作树的历史证据；红样把上一版守卫（未导出 helper）放回同一 worktree 再跑一次。
  local wt="$TMP/r9-wt" heavy_rc=0 red_rc=0 prev_guard_commit
  git worktree remove --force "$wt" >/dev/null 2>&1 || true
  rm -rf "$wt"
  if git worktree add --detach "$wt" HEAD >/dev/null 2>&1; then
    # verify-2706.sh 把 go test 日志写进 worktree 内的 artifact（stdout 只有 `r1: PASS/FAIL`），
    # 因此 PASS 行 / 守卫 token / helper 缺失都从该 artifact 读取。
    local wt_art="$wt/docs/evidence/2706/R1-endpoint-missing-table.txt"
    ( cd "$wt" && run_heavy bash scripts/verify-2706.sh r1 ) > "$TMP/r9-heavy.out" 2>&1
    heavy_rc=$?
    printf 'HEAVY_EXECUTOR_EXIT=%d\n' "$heavy_rc" >> "$art"
    grep -E '^(GO_TEST_EXIT|ZERO_CASE_GUARD|TESTS_EXECUTED|MISSING_CASES|R1_OK)=' "$wt_art" >> "$art" 2>/dev/null || true
    if grep -qF -- '--- PASS: TestIAMEndpointMissing_2706' "$wt_art" 2>/dev/null; then
      printf 'HEAVY_REAL_PASS_LINE=1\n' >> "$art"
    else
      printf 'HEAVY_REAL_PASS_LINE=0\n' >> "$art"
    fi
    if grep -qE 'gtg_[a-z_]+: command not found|command not found: gtg_' "$wt_art" "$TMP/r9-heavy.out" 2>/dev/null; then
      printf 'HEAVY_HELPER_MISSING=1\n' >> "$art"
    else
      printf 'HEAVY_HELPER_MISSING=0\n' >> "$art"
    fi

    prev_guard_commit="$(git log --format=%H -2 -- scripts/go-test-guard.sh | tail -1)"
    if [ -n "$prev_guard_commit" ]; then
      git show "${prev_guard_commit}:scripts/go-test-guard.sh" > "$wt/scripts/go-test-guard.sh" 2>/dev/null || true
    fi
    ( cd "$wt" && run_heavy bash scripts/verify-2706.sh r1 ) > "$TMP/r9-heavy-red.out" 2>&1
    red_rc=$?
    printf 'HEAVY_RED_EXECUTOR_EXIT=%d\n' "$red_rc" >> "$art"
    if grep -qE 'gtg_[a-z_]+: command not found|command not found: gtg_' "$wt_art" "$TMP/r9-heavy-red.out" 2>/dev/null; then
      printf 'HEAVY_RED_HELPER_MISSING=1\n' >> "$art"
    else
      printf 'HEAVY_RED_HELPER_MISSING=0\n' >> "$art"
    fi
  else
    printf 'HEAVY_EXECUTOR_EXIT=worktree-failed\n' >> "$art"
    printf 'HEAVY_RED_EXECUTOR_EXIT=worktree-failed\n' >> "$art"
    printf 'HEAVY_HELPER_MISSING=missing\n' >> "$art"
    printf 'HEAVY_RED_HELPER_MISSING=missing\n' >> "$art"
  fi
  git worktree remove --force "$wt" >/dev/null 2>&1 || true
  git worktree prune >/dev/null 2>&1 || true

  local ok=1
  token_is "$art" EXECUTOR_EXIT 0 || ok=0
  token_is "$art" REAL_PASS_LINE 1 || ok=0
  token_is "$art" SHIM_MARKER 1 || ok=0
  token_is "$art" TESTS_EXECUTED_GE1 1 || ok=0
  token_is "$art" HISTORICAL_UNTOUCHED 1 || ok=0
  token_is "$art" HEAVY_EXECUTOR_EXIT 0 || ok=0
  token_is "$art" HEAVY_REAL_PASS_LINE 1 || ok=0
  token_is "$art" HEAVY_HELPER_MISSING 0 || ok=0
  token_is "$art" HEAVY_RED_HELPER_MISSING 1 || ok=0
  grep -Eq '^HEAVY_RED_EXECUTOR_EXIT=[1-9]' "$art" || ok=0
  [ "$ok" -eq 1 ] && finish PASS || finish FAIL
}

RC=0
for row in "${ROWS[@]}"; do
  echo "== $row =="
  case "$row" in
    r1) row_r1 || RC=1 ;;
    r2) row_r2 || RC=1 ;;
    r3) row_r3 || RC=1 ;;
    r4) row_batch 1 || RC=1 ;;
    r5) row_batch 2 || RC=1 ;;
    r6) row_batch 3 || RC=1 ;;
    r7) row_r7 || RC=1 ;;
    r8) row_r8 || RC=1 ;;
    r9) row_r9 || RC=1 ;;
  esac
done
exit "$RC"
