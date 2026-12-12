#!/usr/bin/env bash
# verify-3315.sh — evidence runner for #3315
#   （全量 gate 并行度单一来源 `scripts/gate.sh`；batch-gate 委托；flaky 守卫顺序）
#
# Usage:
#   bash scripts/verify-3315.sh r1   # 并行度单一来源 + 委托 + 判据红绿（静态）
#   bash scripts/verify-3315.sh r2   # rerun_flaky 定义顺序 + 夹具红绿
#   bash scripts/verify-3315.sh r3   # AGENTS.md 口径
#   bash scripts/verify-3315.sh r4   # 两轮 HEAD 全量 + 一轮基线全量（heavy，共享测试库，基线差分）
#   bash scripts/verify-3315.sh r4 --baseline <ref>   # 显式指定基线（默认 claim-base.json 的 base_sha）
#   bash scripts/verify-3315.sh r1 r2 r3 r4
#
# 产物写入标准输出（由计划合同重定向到 docs/evidence/3315/<ROW>.txt）。
# token 的唯一源是计划 `## Evidence Contract`（verify_lib_finish 对账）。
set -uo pipefail

ISSUE=3315
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/docs/evidence/$ISSUE"
# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

GATE="$SCRIPT_DIR/gate.sh"
BATCH="$SCRIPT_DIR/batch-gate.sh"
DOC="$REPO_ROOT/AGENTS.md"
ACC="$REPO_ROOT/tmp/verify-$ISSUE-r4-runs.txt"

HEAVY="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() { # per-command host lock（#135）；已被锁包裹时用 VERIFY_3315_NO_LOCK=1
  if [ "${VERIFY_3315_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY" ]; then
    "$@"
  else
    bash "$HEAVY" -- "$@"
  fi
}

# 反例字面量以变量拼接，避免判据扫到自己（否则 R1 会自我命中）。
LEGACY_P=2

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-4]) ROWS+=("$1"); shift ;;
    --baseline) [ $# -ge 2 ] || { echo "ERROR:--baseline requires a ref" >&2; exit 2; }; BASELINE_REF_OPT="$2"; shift 2 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4> [--baseline <ref>]..." >&2; exit 2 ;;
  esac
done
BASELINE_REF_OPT="${BASELINE_REF_OPT:-${VERIFY_3315_BASELINE:-}}"
[ "${#ROWS[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2|r3|r4> [--baseline <ref>]..." >&2; exit 2; }

# ---------------------------------------------------------------------------
# 判据（单一实现，真实树与植入副本共用）
# ---------------------------------------------------------------------------
count_nonunit_parallelism() { # dir -> count of "-p N" where N != 1
  grep -rhoE -- "-p[[:space:]]+[0-9]+" "$1"/*.sh 2>/dev/null \
    | awk '{print $2}' | grep -vx '1' | wc -l | tr -d ' '
}

judge_dir() { # dir -> violations (0 = clean)
  local d="$1" n=0
  n=$((n + $(count_nonunit_parallelism "$d")))
  # batch-gate 的默认命令必须委托 gate.sh（不得自带全量字面量）
  # #3345: 委托必须带 `--stream`，否则消费方拿不到失败行（--baseline 假绿）。
  if ! grep -qxF "CMD='bash scripts/gate.sh --stream'" "$d/batch-gate.sh" 2>/dev/null; then
    n=$((n + 1))
  fi
  # gate.sh 默认并行度必须是 1
  if ! grep -qF 'PARALLEL="${GATE_GO_PARALLEL:-1}"' "$d/gate.sh" 2>/dev/null; then
    n=$((n + 1))
  fi
  printf '%s\n' "$n"
}

def_before_call() { # file -> 1 when rerun_flaky is defined before its first call
  local file="$1" call def
  call="$(grep -nF 'FLAKY=$(rerun_flaky' "$file" 2>/dev/null | head -1 | cut -d: -f1)"
  def="$(grep -nF 'rerun_flaky() {' "$file" 2>/dev/null | head -1 | cut -d: -f1)"
  [ -n "$call" ] && [ -n "$def" ] || { printf '0\n'; return 0; }
  [ "$def" -lt "$call" ] && printf '1\n' || printf '0\n'
}

# ---------------------------------------------------------------------------
# R1 — 并行度单一来源 + batch gate 委托 + 判据红绿
# ---------------------------------------------------------------------------
row_r1() {
  verify_lib_provenance "$ISSUE" || return 2

  # 真实树：scripts/ 下的并行度违规；以及仓库可见文档中的旧值
  local real_viol p2_hits
  real_viol="$(judge_dir "$SCRIPT_DIR")"
  p2_hits="$(grep -rnE -- "-p[[:space:]]+${LEGACY_P}([^0-9]|$)" \
    "$SCRIPT_DIR"/*.sh "$DOC" 2>/dev/null | wc -l | tr -d ' ')"

  # gate.sh --print 的默认口径
  local print_out parallel gate_cmd cmd_p1
  print_out="$(bash "$GATE" --print 2>&1)"
  parallel="$(printf '%s\n' "$print_out" | sed -n 's/^GATE_PARALLEL=//p' | head -1)"
  gate_cmd="$(printf '%s\n' "$print_out" | sed -n 's/^FULL_GATE_CMD=//p' | head -1)"
  cmd_p1=0
  case "$gate_cmd" in *"-p 1"*) cmd_p1=1 ;; esac

  # batch-gate --dry-run 的默认命令
  local dry_cmd delegates dry_gate
  dry_cmd="$(bash "$BATCH" --dry-run 2>&1 | sed -n 's/^COMMAND=//p' | head -1)"
  delegates=0
  # #3345: 委托目标带 --stream（失败行必须能被本脚本自身捕获）。
  [ "$dry_cmd" = "bash scripts/gate.sh --stream" ] && delegates=1
  dry_gate=0
  grep -qxF "CMD='bash scripts/gate.sh --stream'" "$BATCH" 2>/dev/null && dry_gate=1

  # 既有 runner 的串行口径（4 个全部 -p 1 才算 4）
  local f c=0
  for f in "$SCRIPT_DIR"/verify-2361.sh "$SCRIPT_DIR"/verify-2470.sh \
           "$SCRIPT_DIR"/verify-2497.sh "$SCRIPT_DIR"/verify-2773.sh; do
    [ -f "$f" ] || continue
    awk '/go test/ && /\.\/\.\.\./ && /-p 1/ && !/-run/ { found = 1 } END { exit !found }' "$f" \
      && c=$((c + 1))
  done

  # 植入反例 1：默认命令改写回旧值（非 1 路并行）
  local plant_p2="$WORK/plant-p2" plant_raw="$WORK/plant-raw"
  mkdir -p "$plant_p2" "$plant_raw"
  cp "$GATE" "$BATCH" "$plant_p2/"
  cp "$GATE" "$BATCH" "$plant_raw/"
  {
    echo "#!/usr/bin/env bash"
    echo "set -uo pipefail"
    echo "CMD='cd backend && go build ./... && go test ./... -count=1 -timeout 20m -p $LEGACY_P'"
  } > "$plant_p2/batch-gate.sh"
  {
    echo "#!/usr/bin/env bash"
    echo "set -uo pipefail"
    echo "CMD='cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1'"
  } > "$plant_raw/batch-gate.sh"

  local plant_p2_hits plant_raw_hits
  plant_p2_hits="$(judge_dir "$plant_p2")"
  plant_raw_hits="$(judge_dir "$plant_raw")"

  local plant_p2_detected=0 plant_raw_detected=0
  [ "$plant_p2_hits" -gt 0 ] && plant_p2_detected=1
  [ "$plant_raw_hits" -gt 0 ] && plant_raw_detected=1

  echo "real_tree_violations=$real_viol"
  echo "legacy_parallel_hits=$p2_hits"
  echo "gate_default_parallel=$parallel"
  echo "gate_cmd=$gate_cmd"
  echo "batch_dry_run_cmd=$dry_cmd"
  echo "verify_runners_p1=$c"
  echo "plant_p2_violations=$plant_p2_hits"
  echo "plant_raw_violations=$plant_raw_hits"
  echo "plant_p2_source=$(sed -n '3p' "$plant_p2/batch-gate.sh")"
  echo "plant_raw_source=$(sed -n '3p' "$plant_raw/batch-gate.sh")"

  verify_lib_emit "R1_P2_HITS=$p2_hits"
  verify_lib_emit "R1_GATE_DEFAULT_PARALLEL=$parallel"
  verify_lib_emit "R1_GATE_CMD_P1=$cmd_p1"
  verify_lib_emit "R1_BATCH_DELEGATES=$dry_gate"
  verify_lib_emit "R1_BATCH_DRYRUN_GATE=$delegates"
  verify_lib_emit "R1_VERIFY_P1=$c"
  verify_lib_emit "R1_PLANT_P2_DETECTED=$plant_p2_detected"
  verify_lib_emit "R1_PLANT_NONDELEGATE_DETECTED=$plant_raw_detected"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R2 — rerun_flaky 定义顺序 + 结构夹具红绿
# ---------------------------------------------------------------------------
row_r2() {
  verify_lib_provenance "$ISSUE" || return 2

  local order real_def real_call
  order="$(def_before_call "$BATCH")"
  real_call="$(grep -nF 'FLAKY=$(rerun_flaky' "$BATCH" | head -1 | cut -d: -f1)"
  real_def="$(grep -nF 'rerun_flaky() {' "$BATCH" | head -1 | cut -d: -f1)"

  # 结构夹具：直接复用真实文件里的函数体与调用块（形状与生产一致）
  local fn_block call_block stub
  fn_block="$(awk '/^rerun_flaky\(\) \{/{f=1} f{print} f&&/^\}$/{exit}' "$BATCH")"
  [ -n "$fn_block" ] || { echo "ERROR: cannot extract rerun_flaky from $BATCH" >&2; return 2; }
  call_block='FLAKY=""
RC=1
if [ "$RC" != "0" ]; then
  FLAKY=$(rerun_flaky "$LOG" | sort -u)
fi'

  stub="$WORK/bin"
  mkdir -p "$stub"
  cat > "$stub/go" <<'STUB'
#!/usr/bin/env bash
echo "--- PASS: TestFlaky (0.00s)"
exit 0
STUB
  chmod +x "$stub/go"

  make_fixture() { # name order(legacy|fixed)
    local name="$1" ord="$2" dir="$WORK/fixture-$1"
    mkdir -p "$dir/backend" "$dir/out"
    {
      echo '#!/usr/bin/env bash'
      echo 'set -uo pipefail'
      echo 'LOG="$1"; OUT_DIR="$2"'
      if [ "$ord" = "legacy" ]; then
        printf '%s\n' "$call_block"
        printf '%s\n' "$fn_block"
      else
        printf '%s\n' "$fn_block"
        printf '%s\n' "$call_block"
      fi
      echo 'echo "FLAKY=[$FLAKY]"'
    } > "$dir/run.sh"
    chmod +x "$dir/run.sh"
    printf 'FAIL\ttuneloop-backend/handlers\t0.10s\n--- FAIL: TestFlaky (0.00s)\n' > "$dir/failure.log"
    printf '%s\n' "$dir"
  }

  local fx_legacy fx_fixed out_legacy out_fixed rc_legacy rc_fixed
  fx_legacy="$(make_fixture legacy legacy)"
  fx_fixed="$(make_fixture fixed fixed)"

  out_legacy="$( cd "$fx_legacy" && PATH="$stub:$PATH" bash ./run.sh "$fx_legacy/failure.log" "$fx_legacy/out" 2>&1 )"
  rc_legacy=$?
  out_fixed="$( cd "$fx_fixed" && PATH="$stub:$PATH" bash ./run.sh "$fx_fixed/failure.log" "$fx_fixed/out" 2>&1 )"
  rc_fixed=$?

  local legacy_empty=0 legacy_err=0 fixed_hit=0
  printf '%s\n' "$out_legacy" | grep -qF 'FLAKY=[]' && legacy_empty=1
  printf '%s\n' "$out_legacy" | grep -qiF 'command not found' && legacy_err=1
  printf '%s\n' "$out_fixed" | grep -qF 'FLAKY=[TEST:TestFlaky]' && fixed_hit=1

  # 逆序植入：把定义块移到调用之后，判据必须翻转
  local plant="$WORK/plant-reversed.sh"
  awk -v fndef="rerun_flaky() {" '
    index($0, fndef) == 1 { in_def = 1 }
    in_def { def[++dn] = $0; if ($0 ~ /^}$/) in_def = 0; next }
    { lines[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) print lines[i]
      for (i = 1; i <= dn; i++) print def[i]
    }' "$BATCH" > "$plant"
  local reversed_order plant_detected=0
  reversed_order="$(def_before_call "$plant")"
  [ "$reversed_order" = "0" ] && plant_detected=1

  bash -n "$BATCH" 2>"$WORK/bash-n.err"
  local syntax_rc=$?
  bash -n "$GATE" 2>>"$WORK/bash-n.err" || syntax_rc=$?

  echo "rerun_flaky_def_line=$real_def"
  echo "rerun_flaky_call_line=$real_call"
  echo "legacy_fixture_rc=$rc_legacy fixed_fixture_rc=$rc_fixed"
  echo "legacy_fixture_out=$out_legacy"
  echo "fixed_fixture_out=$out_fixed"
  echo "reversed_plant_order=$reversed_order"
  [ -s "$WORK/bash-n.err" ] && { echo "bash_n_stderr:"; cat "$WORK/bash-n.err"; }

  verify_lib_emit "R2_DEF_BEFORE_CALL=$order"
  verify_lib_emit "R2_LEGACY_SHAPE_FLAKY_EMPTY=$legacy_empty"
  verify_lib_emit "R2_FIXED_SHAPE_FLAKY_HIT=$fixed_hit"
  verify_lib_emit "R2_PLANT_REVERSED_DETECTED=$plant_detected"
  verify_lib_emit "R2_BASH_SYNTAX=$syntax_rc"
  verify_lib_emit "R2_LEGACY_SHAPE_CMD_NOT_FOUND=$legacy_err"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R3 — AGENTS.md 口径
# ---------------------------------------------------------------------------
row_r3() {
  verify_lib_provenance "$ISSUE" || return 2

  local entry p1 batch_row p5 old_p2
  entry=0; p1=0; batch_row=0; p5=0; old_p2=0

  grep -qF 'scripts/gate.sh' "$DOC" && entry=1
  grep -F 'scripts/gate.sh' "$DOC" | grep -qF -- '-p 1' && p1=1
  grep -F '批次验收' "$DOC" | grep -qF 'scripts/gate.sh' && \
    grep -F '批次验收' "$DOC" | grep -qF 'batch-gate.sh' && batch_row=1
  grep -qF -- "--full-gate-cmd 'bash scripts/gate.sh'" "$DOC" && p5=1
  if grep -nE -- "-p[[:space:]]+${LEGACY_P}([^0-9]|\$)" "$DOC" >/dev/null 2>&1; then
    old_p2=1
  fi
  local legacy_p2_gone=0
  [ "$old_p2" = "0" ] && legacy_p2_gone=1

  echo "gate_entry_hits=$(grep -cF 'scripts/gate.sh' "$DOC")"
  echo "batch_row: $(grep -F '批次验收' "$DOC")"
  echo "p5_hint: $(grep -nF -- '--full-gate-cmd' "$DOC" | head -1)"
  echo "legacy_parallel_lines=$(grep -cE -- "-p[[:space:]]+${LEGACY_P}([^0-9]|\$)" "$DOC" || true)"

  verify_lib_emit "R3_DOC_GATE_ENTRY=$entry"
  verify_lib_emit "R3_DOC_P1=$p1"
  verify_lib_emit "R3_DOC_BATCH_ROW=$batch_row"
  verify_lib_emit "R3_DOC_P5_HINT=$p5"
  verify_lib_emit "R3_DOC_OLD_P2_GONE=$legacy_p2_gone"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R4 — 两轮全量实测（共享测试库配置）
# ---------------------------------------------------------------------------
r4_record() { # commit -> "COMMIT=.. RUN=.. EXIT=.. FAIL=.. PANIC=.. SQLSTATE=.. DUR=.." lines
  [ -f "$ACC" ] || return 0
  awk -v c="$1" 'index($0, "COMMIT=" c " ") == 1' "$ACC"
}

# 失败集形状与 batch-gate.sh 一致：TEST:<name> / PKG:<pkg> / PANIC:<line>
r4_fail_set() { # logfile -> sorted tokens
  {
    grep -E '^--- FAIL:' "$1" 2>/dev/null | sed -E 's/^--- FAIL: ([^ ]+).*/TEST:\1/'
    grep -E '^FAIL[[:space:]]' "$1" 2>/dev/null | sed -E 's/^FAIL[[:space:]]+([^[:space:]]+).*/PKG:\1/'
    grep -E '^panic:' "$1" 2>/dev/null | sed 's/^/PANIC:/'
  } | sort -u
}

# 解析基线 ref：--baseline / VERIFY_3315_BASELINE > claim-base.json base_sha > merge-base origin/develop
r4_baseline_ref() {
  local ref="$BASELINE_REF_OPT"
  if [ -z "$ref" ] && [ -f "$OUT_DIR/claim-base.json" ]; then
    ref="$(sed -n 's/.*"base_sha"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$OUT_DIR/claim-base.json" | head -1)"
  fi
  [ -n "$ref" ] || ref="$(git -C "$REPO_ROOT" merge-base HEAD origin/develop 2>/dev/null || true)"
  printf '%s\n' "$ref"
}

# 跑一轮基线全量（基线树可能没有 scripts/gate.sh，故用同一命令行字面量），按 commit 缓存
r4_ensure_baseline() { # ref -> 0 ok; 2 cannot resolve/run
  local ref="$1" sha wt log marker fails
  [ -n "$ref" ] || return 2
  if ! sha="$(git -C "$REPO_ROOT" rev-parse "$ref^{commit}" 2>/dev/null)"; then return 2; fi
  marker="$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-commit.txt"
  fails="$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-fails.txt"
  if [ -f "$marker" ] && [ "$(cat "$marker")" = "$sha" ] && [ -f "$fails" ]; then
    printf 'BASELINE_CACHED=%s\n' "$sha"
    return 0
  fi
  wt="$REPO_ROOT/tmp/verify-$ISSUE-baseline-wt"
  log="$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline.log"
  rm -rf "$wt"
  if ! git -C "$REPO_ROOT" worktree add --detach "$wt" "$sha" >/dev/null 2>&1; then
    echo "ERROR:cannot create baseline worktree at $sha" >&2
    return 2
  fi
  local rc=0
  ( cd "$wt/backend" && heavy go build ./... && heavy go test ./... -count=1 -timeout 30m -p 1 ) >"$log" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-exit.txt"
  r4_fail_set "$log" > "$fails"
  printf '%s\n' "$sha" > "$marker"
  git -C "$REPO_ROOT" worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"
  printf 'BASELINE_COMMIT=%s BASELINE_EXIT=%s\n' "$sha" "$rc"
  return 0
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2

  local commit
  commit="$(verify_lib_commit)" || return 2

  # 共享 run 库配置（与 verify-2497 同口径）：这是冲突会真正发生的场景。
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
  export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop}"
  mkdir -p "$REPO_ROOT/tmp/gobuild" "$REPO_ROOT/tmp/gocache" 2>/dev/null || true
  export TMPDIR="${TMPDIR:-$REPO_ROOT/tmp/gobuild}"
  export GOCACHE="${GOCACHE:-$REPO_ROOT/tmp/gocache}"
  mkdir -p "$REPO_ROOT/tmp"

  # 换 commit / 换测试库即重置累积（避免把旧提交的结果算进本轮）
  if [ -f "$ACC" ] && ! grep -qF "COMMIT=$commit RUN=" "$ACC"; then rm -f "$ACC"; fi

  # 基线轮（每个 baseline commit 只跑一次）
  local baseline_ref baseline_runs=0 baseline_fail=0 baseline_sql=0 baseline_panic=0
  baseline_ref="$(r4_baseline_ref)"
  if r4_ensure_baseline "$baseline_ref"; then
    baseline_runs=1
    baseline_fail="$(grep -c . "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-fails.txt" 2>/dev/null || true)"
    baseline_sql="$(grep -c 'SQLSTATE 57P01' "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline.log" 2>/dev/null || true)"
    baseline_panic="$(grep -c '^panic:' "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline.log" 2>/dev/null || true)"
    [ -n "$baseline_fail" ] || baseline_fail=0
    [ -n "$baseline_sql" ] || baseline_sql=0
    [ -n "$baseline_panic" ] || baseline_panic=0
  fi

  local runs_before run_no log out rc exit_tok fail panic sql dur fails_file
  runs_before="$(r4_record "$commit" | wc -l | tr -d ' ')"
  run_no=$((runs_before + 1))
  log="tmp/verify-$ISSUE-r4-run$run_no.log"
  fails_file="$REPO_ROOT/tmp/verify-$ISSUE-r4-fails-run$run_no.txt"

  out="$(heavy bash "$GATE" --log "$log" 2>&1)"
  rc=$?
  exit_tok="$(printf '%s\n' "$out" | sed -n 's/^FULL_SUITE_EXIT=//p' | head -1)"
  dur="$(printf '%s\n' "$out" | sed -n 's/^DURATION_SEC=//p' | head -1)"
  [ -n "$exit_tok" ] || exit_tok="$rc"
  fail="$(grep -cE '^(--- FAIL|FAIL[[:space:]])' "$REPO_ROOT/$log" 2>/dev/null || true)"
  panic="$(grep -c '^panic:' "$REPO_ROOT/$log" 2>/dev/null || true)"
  sql="$(grep -c 'SQLSTATE 57P01' "$REPO_ROOT/$log" 2>/dev/null || true)"
  [ -n "$fail" ] || fail=0
  [ -n "$panic" ] || panic=0
  [ -n "$sql" ] || sql=0
  r4_fail_set "$REPO_ROOT/$log" > "$fails_file"

  {
    echo "COMMIT=$commit RUN=$run_no EXIT=$exit_tok FAIL=$fail PANIC=$panic SQLSTATE=$sql DUR=${dur:-0}"
  } >> "$ACC"

  local runs
  runs="$(r4_record "$commit" | wc -l | tr -d ' ')"
  local run1 run2 first_exit first_fail total_panic total_sql r2_exit r2_fail d1 d2
  run1="$(r4_record "$commit" | sed -n '1p')"
  run2="$(r4_record "$commit" | sed -n '2p')"
  first_exit="$(printf '%s\n' "$run1" | sed -n 's/.*EXIT=\([0-9]*\).*/\1/p')"
  first_fail="$(printf '%s\n' "$run1" | sed -n 's/.*FAIL=\([0-9]*\).*/\1/p')"
  total_panic="$(r4_record "$commit" | grep -oE 'PANIC=[0-9]+' | cut -d= -f2 | awk '{s+=$1} END{print s+0}')"
  total_sql="$(r4_record "$commit" | grep -oE 'SQLSTATE=[0-9]+' | cut -d= -f2 | awk '{s+=$1} END{print s+0}')"
  r2_exit="$(printf '%s\n' "$run2" | sed -n 's/.*EXIT=\([0-9]*\).*/\1/p')"
  r2_fail="$(printf '%s\n' "$run2" | sed -n 's/.*FAIL=\([0-9]*\).*/\1/p')"
  d1="$(printf '%s\n' "$run1" | sed -n 's/.*DUR=\([0-9]*\).*/\1/p')"
  d2="$(printf '%s\n' "$run2" | sed -n 's/.*DUR=\([0-9]*\).*/\1/p')"
  [ -n "$first_exit" ] || first_exit="$rc"
  [ -n "$first_fail" ] || first_fail=0
  [ -n "$total_panic" ] || total_panic=0
  [ -n "$total_sql" ] || total_sql=0
  [ -n "$r2_exit" ] || r2_exit=0
  [ -n "$r2_fail" ] || r2_fail=0
  [ -n "$d1" ] || d1=0
  [ -n "$d2" ] || d2=0

  # 两轮 HEAD 失败集对称差（稳定性信息项）
  local set1 set2 unstable
  set1="$REPO_ROOT/tmp/verify-$ISSUE-r4-fails-run1.txt"
  set2="$REPO_ROOT/tmp/verify-$ISSUE-r4-fails-run2.txt"
  unstable="$( { cat "$set1" 2>/dev/null; cat "$set2" 2>/dev/null; } | sort | uniq -u | wc -l | tr -d ' ')"

  # 新增失败 = HEAD 两轮的并集 - 基线失败集；基线拿不到时不可判定（记 -，并判红）
  local new_fail="-"
  if [ "$baseline_runs" = "1" ] && [ -f "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-fails.txt" ]; then
    new_fail="$(
      { cat "$REPO_ROOT/tmp/verify-$ISSUE-r4-fails-run1.txt" 2>/dev/null
        cat "$REPO_ROOT/tmp/verify-$ISSUE-r4-fails-run2.txt" 2>/dev/null; } | sort -u \
        | comm -23 - "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-fails.txt" | wc -l | tr -d ' '
    )"
  fi

  local shared=0
  case "$TUNELOOP_TEST_DB" in tuneloop_test*) shared=1 ;; esac

  echo "gate_run=$run_no total_runs=$runs"
  echo "baseline_ref=${baseline_ref:-none} baseline_runs=$baseline_runs baseline_fail=$baseline_fail"
  echo "test_db_target=$TUNELOOP_TEST_DB tuneloop_db=$TUNELOOP_DB"
  printf '%s\n' "$out" | sed -n '1,8p'
  echo "run1: $run1"
  echo "run2: $run2"
  if [ -f "$REPO_ROOT/tmp/verify-$ISSUE-r4-fails-run1.txt" ]; then
    echo "--- head failures (run1) ---"
    head -n 15 "$REPO_ROOT/tmp/verify-$ISSUE-r4-fails-run1.txt" || true
  fi
  if [ -f "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-fails.txt" ]; then
    echo "--- baseline failures ---"
    head -n 15 "$REPO_ROOT/tmp/verify-$ISSUE-r4-baseline-fails.txt" || true
  fi

  verify_lib_emit "GATE_RUNS=$runs"
  verify_lib_emit "BASELINE_RUNS=$baseline_runs"
  verify_lib_emit "FULL_GATE_NEW_FAILURES=$new_fail"
  verify_lib_emit "PANIC_COUNT=$total_panic"
  verify_lib_emit "SQLSTATE_57P01=$((total_sql + baseline_sql))"
  verify_lib_emit "TEST_DB_SHARED=$shared"
  verify_lib_emit "BASELINE_FAIL_COUNT=$baseline_fail"
  verify_lib_emit "BASELINE_PANIC_COUNT=$baseline_panic"
  verify_lib_emit "FULL_SUITE_EXIT=$first_exit"
  verify_lib_emit "FAIL_COUNT=$first_fail"
  verify_lib_emit "RUN2_EXIT=$r2_exit"
  verify_lib_emit "FAIL_COUNT_RUN2=$r2_fail"
  verify_lib_emit "DURATION_SEC_RUN1=$d1"
  verify_lib_emit "DURATION_SEC_RUN2=$d2"
  verify_lib_emit "UNSTABLE_TESTS=$unstable"
  verify_lib_finish "$ISSUE"
}

FAILED=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 || FAILED=1 ;;
    r2) row_r2 || FAILED=1 ;;
    r3) row_r3 || FAILED=1 ;;
    r4) row_r4 || FAILED=1 ;;
  esac
done
exit "$FAILED"
