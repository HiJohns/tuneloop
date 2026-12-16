#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3125.sh — evidence runner for #3125
#   [Bug] trunk 自检红：verify-runners-use-lib 在 develop 上有未登记 runner
#         未 source verify-lib（2839/2849/2992/3042/3047）
#
# 用法：bash scripts/verify-3125.sh <r1|r2|r3|r4|r5|r6>
#   r1  docs/evidence/3125/R1-guard.txt
#       守卫真实扫描：在改造后的工作树根跑
#       `bash scripts/tests/test_verify_runners_use_lib.sh`
#       → GUARD_EXIT / RUNNERS_NONCOMPLIANT / ALLOWLIST_COUNT / ALLOWLIST_BASELINE
#         / ALLOWLIST_SHRINK_OK / UNLISTED_FAIL / SELFTEST_EXIT
#   r2  docs/evidence/3125/R2-allowlist.txt
#       allowlist 冻结未被放宽：条目数 == baseline_count、5 个 runner 均未命中、
#       相对 origin/develop 的 diff 行数为 0；负例（真实执行）：在 HEAD 的干净副本里
#       向 allowlist 追加 1 条 → 守卫必须判红（ALLOWLIST_SHRINK_OK=0）
#       → ALLOWLIST_COUNT / ALLOWLIST_BASELINE / FROZEN_HITS / ALLOWLIST_DIFF_LINES
#         / ALLOWLIST_NEG
#   r3  docs/evidence/3125/R3-runner-shape.txt
#       5 个 runner 的形态（source lib / provenance / finish / selfcheck）逐项断言，
#       并在 HEAD 的干净 worktree 副本里真跑 4 个 runner 的 provenance 写入函数：
#         * 修复后 → tracked 产物首行 dirty=false（PROV_PATH_<N>=1）
#         * 旧写法（provenance 直写 tracked 产物，负例）→ dirty=true（PROV_PATH_NEG_<N>=1）
#       另对失败分支断言产物末行 RESULT: FAIL（3042/3047），并用「合同 token 齐全的
#       入库产物 + rc≠0」复现旧行为会追加 RESULT: PASS（FAIL_PATH_NEG_<N>=1）
#       → SOURCES_LIB_<N> / PROVENANCE_<N> / FINISH_<N> / SELFCHECK_<N>
#         / PROV_PATH_<N> / PROV_PATH_NEG_<N> / FAIL_PATH_<N> / FAIL_PATH_NEG_<N>
#         / SHAPE_MISMATCH
#   r4  docs/evidence/3125/R4-contract-verify.txt
#       5 份历史计划合同仍可对账（不重跑业务模式）+ tmp 副本删 token 的负例自证
#       → VERIFY_PASS_<N> / VERIFY_MISS_TOTAL / VERIFY_MISMATCH_TOTAL
#         / NEG_DETECTED_<N>
#   r5  docs/evidence/3125/R5-wiring.txt
#       依次跑 5 个 runner 的 selfcheck（只做接线自检，不触发工具链/重命令）；
#       负例（真实执行）：去掉 lib source 的 runner 副本 selfcheck 必须非 0 且无 provenance
#       → WIRING_<N> / WIRING_PROVENANCE / WIRING_FAIL / WIRING_NEG
#   r6  docs/evidence/3125/R6-negative.txt
#       守卫负例：临时 tracked（`git add -N`）且不 source lib 的探针必须被判红，
#       清理后守卫回绿
#       → PROBE_TRACKED / GUARD_RC / PROBE_NONCOMPLIANT / PROBE_LISTED
#         / PROBE_CLEANED / POST_CLEAN_GUARD_RC
#
# 约定（#3046 / #3125）：
#   * 首行 provenance（verify_lib_provenance）、末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 合同对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3125/...txt`，调用方不需要重定向
#     （计划的合同命令带 `>` 也只是把同一路径再截断一次，内容以本脚本落盘为准）。
#   * `verify_lib_finish` 按合同对账**全部** 6 行，因此首次运行时后续产物尚未落盘，
#     前几个模式会是 `RESULT: FAIL`（预期）：r1→r2→r3→r4→r5→r6 落盘一遍后再跑一遍，
#     以第二遍的结果为准（同 #3121 的多行新 runner 口径）。
#   * 负例（可执行）：R6 现场制造「tracked 但不 source lib」的探针，守卫必须判红并点名它；
#     清理后守卫必须回绿。R4 另用 tmp 副本删掉一个合同 token，证明对账不是恒绿。
#     R2/R3/R5 的负例（#3125 修复轮补充）在 HEAD 的干净 worktree 副本里真实执行。
#   * 落盘路径仿真（#3125 修复轮）：R3 不再只 grep 调用存在，而是在干净副本里执行各
#     runner 真实的 provenance 写入函数，断言 tracked 产物首行 dirty=false；旧写法
#     （verify_lib_provenance 直写 tracked 产物）必须被同一条断言判成 dirty=true。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e26082cfd204ba27729483cbfe35391e7e540f56"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3125
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

GUARD="scripts/tests/test_verify_runners_use_lib.sh"
ALLOWLIST="scripts/tests/verify-runners-allowlist.txt"
CONTRACT_TOKENS="scripts/contract-tokens.sh"
RUNNERS=(2839 2849 2992 3042 3047)

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-guard.txt" ;;
  r2) OUT="$OUT_DIR/R2-allowlist.txt" ;;
  r3) OUT="$OUT_DIR/R3-runner-shape.txt" ;;
  r4) OUT="$OUT_DIR/R4-contract-verify.txt" ;;
  r5) OUT="$OUT_DIR/R5-wiring.txt" ;;
  r6) OUT="$OUT_DIR/R6-negative.txt" ;;
esac

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_REF="${FIX_REF:-HEAD}"
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'sim_teardown; rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <NAME> <file> — value of the last `NAME=<int>` line; `-` when absent (never 0,
# so a missing measurement can not masquerade as a green zero).
tok() {
  local name="$1" file="$2" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$value" ]; then
    echo "MISSING_TOKEN:$name" >&2
    printf '%s\n' "-"
    return 0
  fi
  printf '%s\n' "$value"
}

count_lines() { # <file> -> number of non-empty lines (0 when absent/empty)
  local n
  n="$(grep -c . "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# ---------------------------------------------------------------------------
# 落盘路径仿真（#3125 修复轮 R1/R2）
#
# R1（provenance dirty）：把 verify_lib_provenance 直接重定向进 **已被 git 跟踪** 的证据
#   产物时，shell 先 O_TRUNC 该文件，lib 的 dirty 判定（`git status --untracked-files=no`）
#   立刻看到「已跟踪文件被修改」→ provenance 恒为 dirty=true。R3 只 grep 调用存在、R5 走
#   stdout，都覆盖不到这条真实落盘路径。这里在 HEAD 的干净 worktree 副本里真跑各 runner
#   的写入函数（不触发 go/PG/node），断言首行 dirty=false；再用旧写法复现 dirty=true。
#
# R2（失败路径真值）：断言失败时无条件调用 verify_lib_finish，会在合同 token 齐全时追加
#   `RESULT: PASS`（与 exit 1 矛盾）。这里用「合同 token 齐全的入库产物 + rc≠0」复现旧
#   行为（追加 PASS），并对修后函数断言末行 `RESULT: FAIL`。
# ---------------------------------------------------------------------------
SIM=""

sim_teardown() {
  local sim="${SIM:-}"
  SIM=""
  [ -n "$sim" ] || return 0
  [ -d "$sim" ] && git worktree remove --force "$sim" >/dev/null 2>&1
  git worktree prune >/dev/null 2>&1
  return 0
}

sim_ensure() {
  [ -n "${SIM:-}" ] && [ -d "$SIM" ] && return 0
  SIM="$WORK/sim"
  rm -rf "$SIM"
  if ! git worktree add --detach "$SIM" HEAD > "$WORK/sim-setup.log" 2>&1; then
    echo "SIM_SETUP_FAILED" >&2
    SIM=""
    return 1
  fi
  return 0
}

extract_fn() { # <runner-file> <fn-name> — 抽函数定义（大括号配平，容忍单行定义）
  awk -v fn="$2" '
    !inside && $0 ~ "^" fn "\\(\\)" { inside = 1 }
    !inside { next }
    {
      print
      depth += gsub(/\{/, "{") - gsub(/\}/, "}")
      if (depth <= 0) exit
    }
  ' "$1"
}

# 每个被改造 runner 的「第一个已入库产物」与其写入函数入口
sim_prov_target() { # <issue> -> "<fn>:<arg-mode>:<artifact>"
  case "$1" in
    2839) echo "header:path:R1-client-typed-404.txt" ;;
    2849) echo "header:path:R1-scope-predicate.txt" ;;
    2992) echo "header:path:R1-expect-identity.txt" ;;
    3047) echo "finish:name:R1-sort-contract.txt" ;;
    *) echo "" ;;
  esac
}

sim_run_fn() { # <issue> <fn> <artifact> <arg-mode: path|name|var> [fn-rc]
  local n="$1" fn="$2" art="$3" argmode="$4" fnrc="${5:-0}"
  git -C "$SIM" checkout -- docs/evidence >/dev/null 2>&1 || true
  (
    cd "$SIM" || exit 2
    # shellcheck source=scripts/verify-lib.sh
    . scripts/verify-lib.sh
    head_sha="$(git rev-parse HEAD)"
    ISSUE="$n"
    COMMIT="$head_sha"; FIX_SHA="$head_sha"; HEAD_SHA="$head_sha"; BASE_REF="$head_sha"
    EDIR="docs/evidence/$n"; OUT_DIR="docs/evidence/$n"
    LOG="$WORK/sim-$n.log"; : > "$LOG"
    RC="$fnrc"; MODE=r1
    eval "$(extract_fn "$REPO/scripts/verify-$n.sh" prov)" || true
    eval "$(extract_fn "$REPO/scripts/verify-$n.sh" "$fn")" || exit 2
    case "$argmode" in
      path) "$fn" "docs/evidence/$n/$art" ;;
      name) "$fn" "$art" ;;
      var) ARTIFACT="$PWD/docs/evidence/$n/$art"; "$fn" "$fnrc" ;;
    esac
  ) > "$WORK/sim-$n-$fn.out" 2>&1 || true
}

sim_first_dirty() { # <issue> <artifact> -> true|false|<empty>
  sed -n '1s/.*dirty=\(true\|false\).*/\1/p' "$SIM/docs/evidence/$1/$2" 2>/dev/null
}

sim_last_line() { # <issue> <artifact>
  tail -n 1 "$SIM/docs/evidence/$1/$2" 2>/dev/null
}

sim_old_write_prov() { # <issue> <artifact> — 复现修复前写法（provenance 直写 tracked 产物）
  local n="$1" art="$2"
  git -C "$SIM" checkout -- docs/evidence >/dev/null 2>&1 || true
  (
    cd "$SIM" || exit 2
    . scripts/verify-lib.sh
    sha="$(git rev-parse HEAD)"
    FIX_REF="$sha" verify_lib_provenance "$n" > "docs/evidence/$n/$art"
  ) >/dev/null 2>&1 || true
  sim_first_dirty "$n" "$art"
}

sim_old_finish() { # <issue> <artifact> — 复现修复前写法（断言失败仍无条件对账）
  local n="$1" art="$2"
  git -C "$SIM" checkout -- docs/evidence >/dev/null 2>&1 || true
  (
    cd "$SIM" || exit 2
    . scripts/verify-lib.sh
    verify_lib_finish "$n" >> "docs/evidence/$n/$art"
  ) >/dev/null 2>&1 || true
  sim_last_line "$n" "$art"
}

# ---------------------------------------------------------------------------
# r1: 守卫在改造后的工作树上转绿（exit 0，非合规计数 0，负例断言仍为 1）
# ---------------------------------------------------------------------------
run_r1() {
  local rc=0
  bash "$GUARD" > "$WORK/guard.txt" 2>&1 || rc=$?
  printf '# --- bash %s (exit=%s) ---\n' "$GUARD" "$rc"
  cat "$WORK/guard.txt"
  emit GUARD_EXIT "$rc"
  emit RUNNERS_NONCOMPLIANT "$(tok RUNNERS_NONCOMPLIANT "$WORK/guard.txt")"
  emit ALLOWLIST_BASELINE "$(tok ALLOWLIST_BASELINE "$WORK/guard.txt")"
  emit ALLOWLIST_COUNT "$(tok ALLOWLIST_COUNT "$WORK/guard.txt")"
  emit ALLOWLIST_SHRINK_OK "$(tok ALLOWLIST_SHRINK_OK "$WORK/guard.txt")"
  emit UNLISTED_FAIL "$(tok UNLISTED_FAIL "$WORK/guard.txt")"
  emit SELFTEST_EXIT "$(tok SELFTEST_EXIT "$WORK/guard.txt")"
  return 0
}

# ---------------------------------------------------------------------------
# r2: allowlist 条目数 == baseline_count、5 个 runner 均未冻结、相对基线零 diff
# ---------------------------------------------------------------------------
run_r2() {
  local n hits=0 diff_lines count baseline
  count="$(grep -v '^[[:space:]]*#' "$ALLOWLIST" | grep -c . || true)"
  baseline="$(sed -n 's/^#[[:space:]]*baseline_count:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$ALLOWLIST" | head -n 1)"
  baseline="${baseline:-0}"

  printf '# --- frozen hits: 5 个 runner 在 %s 中的命中次数 ---\n' "$ALLOWLIST"
  for n in "${RUNNERS[@]}"; do
    if grep -qxF -- "scripts/verify-$n.sh" "$ALLOWLIST"; then
      hits=$((hits + 1))
      printf 'scripts/verify-%s.sh\tHIT\n' "$n"
    else
      printf 'scripts/verify-%s.sh\tMISS\n' "$n"
    fi
  done

  git diff origin/develop -- "$ALLOWLIST" > "$WORK/allowlist.diff" 2>&1 || true
  diff_lines="$(grep -E '^[+-]' "$WORK/allowlist.diff" 2>/dev/null | grep -vcE '^(\+\+\+|---)' || true)"
  printf '# --- git diff origin/develop -- %s（空 = 未被放宽）---\n' "$ALLOWLIST"
  cat "$WORK/allowlist.diff"

  emit ALLOWLIST_COUNT "$count"
  emit ALLOWLIST_BASELINE "$baseline"
  emit FROZEN_HITS "$hits"
  emit ALLOWLIST_DIFF_LINES "${diff_lines:-0}"

  # 负例（真实执行）：在 HEAD 的干净副本里向 allowlist 追加 1 条合规 runner →
  # 条目数 253 > baseline 252，守卫的「只减不增」判定必须转假。
  local neg=0 nrc=0
  if sim_ensure; then
    git -C "$SIM" checkout -- "$ALLOWLIST" >/dev/null 2>&1 || true
    printf 'scripts/verify-2839.sh\n' >> "$SIM/$ALLOWLIST"
    ( cd "$SIM" && bash "$GUARD" ) > "$WORK/allowlist-neg-guard.txt" 2>&1 || nrc=$?
    printf '# --- 负例：向 %s 追加 1 条后守卫输出（exit=%s；token 加 NEG_ 前缀，避免与合同值混读）---\n' \
      "$ALLOWLIST" "$nrc"
    grep -E '^(FAIL:|ALLOWLIST_(COUNT|BASELINE|SHRINK_OK)=|SELFTEST_EXIT=)' \
      "$WORK/allowlist-neg-guard.txt" | head -n 6 \
      | sed 's/^/# NEG /; s/ALLOWLIST_\([A-Z_]*\)=/NEG_ALLOWLIST_\1=/' || true
    if [ "$nrc" != "0" ] && grep -qxF 'ALLOWLIST_SHRINK_OK=0' "$WORK/allowlist-neg-guard.txt"; then
      neg=1
    fi
    git -C "$SIM" checkout -- "$ALLOWLIST" >/dev/null 2>&1 || true
  fi
  emit ALLOWLIST_NEG "$neg"
  return 0
}

# ---------------------------------------------------------------------------
# r3: 5 个 runner 的形态 —— source lib / provenance / finish / selfcheck
# ---------------------------------------------------------------------------
run_r3() {
  local n file src prov fin self mismatch=0
  for n in "${RUNNERS[@]}"; do
    file="scripts/verify-$n.sh"
    src=0; prov=0; fin=0; self=0
    grep -qE '^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh' "$file" && src=1
    grep -q 'verify_lib_provenance' "$file" && prov=1
    grep -q 'verify_lib_finish' "$file" && fin=1
    grep -q 'selfcheck' "$file" && self=1
    printf '# %s: sources_lib=%s provenance=%s finish=%s selfcheck=%s\n' "$file" "$src" "$prov" "$fin" "$self"
    emit "SOURCES_LIB_$n" "$src"
    emit "PROVENANCE_$n" "$prov"
    emit "FINISH_$n" "$fin"
    emit "SELFCHECK_$n" "$self"
    [ "$src$prov$fin$self" = "1111" ] || mismatch=$((mismatch + 1))
  done

  # ---- 落盘路径仿真（真实执行；#3125 R1/R2 修复轮）-----------------------------
  local spec fn argmode art got chk old last
  if sim_ensure; then
    for n in 2839 2849 2992 3047; do
      spec="$(sim_prov_target "$n")"
      fn="${spec%%:*}"; argmode="${spec#*:}"; argmode="${argmode%%:*}"; art="${spec##*:}"
      sim_run_fn "$n" "$fn" "$art" "$argmode" 0
      got="$(sim_first_dirty "$n" "$art")"
      chk=0; [ "$got" = "false" ] && chk=1
      printf '# prov-path %s %s(%s): dirty=%s (want false)\n' "$n" "$fn" "$art" "${got:-<none>}"
      emit "PROV_PATH_$n" "$chk"
      [ "$chk" = "1" ] || mismatch=$((mismatch + 1))

      # 负例：修复前写法（provenance 直接重定向进 tracked 产物）必须被判成 dirty=true
      old="$(sim_old_write_prov "$n" "$art")"
      chk=0; [ "$old" = "true" ] && chk=1
      printf '# prov-path negative（旧写法直写 tracked 产物）%s: dirty=%s (want true)\n' "$n" "${old:-<none>}"
      emit "PROV_PATH_NEG_$n" "$chk"
      [ "$chk" = "1" ] || mismatch=$((mismatch + 1))
    done

    # ---- 失败路径真值（#3125 R2 修复轮）：末行必须与退出码一致 -----------------
    for n in 3042 3047; do
      if [ "$n" = "3042" ]; then
        spec="R1-type-face.txt"; fn="lib_finish_artifact"; argmode="var"
      else
        spec="R1-sort-contract.txt"; fn="finish"; argmode="name"
      fi
      sim_run_fn "$n" "$fn" "$spec" "$argmode" 1
      last="$(sim_last_line "$n" "$spec")"
      chk=0; [ "$last" = "RESULT: FAIL" ] && chk=1
      printf '# fail-path %s %s(rc=1): last=%s (want RESULT: FAIL)\n' "$n" "$fn" "${last:-<none>}"
      emit "FAIL_PATH_$n" "$chk"
      [ "$chk" = "1" ] || mismatch=$((mismatch + 1))

      # 负例：旧写法（无条件 verify_lib_finish）在合同 token 齐全的入库产物上追加 PASS
      old="$(sim_old_finish "$n" "$spec")"
      chk=0; [ "$old" = "RESULT: PASS" ] && chk=1
      printf '# fail-path negative（旧写法无条件对账）%s: last=%s (want RESULT: PASS)\n' "$n" "${old:-<none>}"
      emit "FAIL_PATH_NEG_$n" "$chk"
      [ "$chk" = "1" ] || mismatch=$((mismatch + 1))
    done
    sim_teardown
  else
    printf '# 落盘路径仿真：SIM_SETUP_FAILED（worktree 副本创建失败）\n'
    for n in 2839 2849 2992 3047; do
      emit "PROV_PATH_$n" 0
      emit "PROV_PATH_NEG_$n" 0
    done
    for n in 3042 3047; do
      emit "FAIL_PATH_$n" 0
      emit "FAIL_PATH_NEG_$n" 0
    done
    mismatch=$((mismatch + 8))
  fi

  emit SHAPE_MISMATCH "$mismatch"
  return 0
}

# ---------------------------------------------------------------------------
# r4: 5 份历史计划合同仍可对账（tmp 副本删 token 的负例自证）
# ---------------------------------------------------------------------------
run_r4() {
  local n plan rc miss mismatch pass total_miss=0 total_mismatch=0
  local cl_tag cl_row cl_art cl_tokens cl_cmd first_token neg nrc det
  for n in "${RUNNERS[@]}"; do
    plan="docs/evidence/$n/plan.md"
    bash "$CONTRACT_TOKENS" --plan "$plan" --issue "$n" --verify > "$WORK/verify-$n.txt" 2>&1
    rc=$?
    miss="$(sed -n 's/^VERIFY_MISS=//p' "$WORK/verify-$n.txt" | tail -n 1)"
    mismatch="$(sed -n 's/^VERIFY_MISMATCH=//p' "$WORK/verify-$n.txt" | tail -n 1)"
    miss="${miss:-0}"; mismatch="${mismatch:-0}"
    pass=0
    [ "$rc" = "0" ] && pass=1
    printf '# --- bash %s --plan %s --verify (exit=%s) ---\n' "$CONTRACT_TOKENS" "$plan" "$rc"
    tail -n 6 "$WORK/verify-$n.txt"
    emit "VERIFY_PASS_$n" "$pass"
    total_miss=$((total_miss + miss))
    total_mismatch=$((total_mismatch + mismatch))

    # 负例自证：tmp 副本里删掉第一行合同 token，对账必须报 MISS 且转红。
    cl_tag=""; cl_art=""; cl_tokens=""; cl_cmd=""
    bash "$CONTRACT_TOKENS" --plan "$plan" --issue "$n" --checklist 2>/dev/null | head -n 1 \
      > "$WORK/checklist-$n.txt"
    IFS='|' read -r cl_tag cl_art cl_tokens cl_cmd < "$WORK/checklist-$n.txt"
    first_token="${cl_tokens%% *}"
    first_token="${first_token%%=*}"
    neg="$WORK/neg-$n"
    rm -rf "$neg"
    mkdir -p "$neg/docs/evidence/$n"
    cp docs/evidence/"$n"/*.txt "$neg/docs/evidence/$n/" 2>/dev/null || true
    if [ -n "$first_token" ] && [ "$first_token" != "none" ]; then
      sed -i "/^${first_token}=/d" "$neg/docs/evidence/$n/"*.txt 2>/dev/null || true
    fi
    bash "$CONTRACT_TOKENS" --plan "$plan" --issue "$n" --verify --dir "$neg" \
      > "$WORK/neg-$n.txt" 2>&1
    nrc=$?
    det=0
    if [ "$nrc" != "0" ] && grep -q '^MISS:' "$WORK/neg-$n.txt" 2>/dev/null; then det=1; fi
    printf '# --- negative control: drop %s in tmp copy (exit=%s) ---\n' "${first_token:-<none>}" "$nrc"
    grep -E '^(MISS:)' "$WORK/neg-$n.txt" 2>/dev/null | head -n 3 || true
    emit "NEG_DETECTED_$n" "$det"
  done
  emit VERIFY_MISS_TOTAL "$total_miss"
  emit VERIFY_MISMATCH_TOTAL "$total_mismatch"
  return 0
}

# ---------------------------------------------------------------------------
# r5: 5 个 runner 的 selfcheck 接线自检（不触发工具链/重命令）
# ---------------------------------------------------------------------------
run_r5() {
  local n out rc ok has_prov has_pass prov hit=0 fails=0
  for n in "${RUNNERS[@]}"; do
    out="$WORK/selfcheck-$n.txt"
    rc=0
    bash "scripts/verify-$n.sh" selfcheck > "$out" 2>&1 || rc=$?
    printf '# --- bash scripts/verify-%s.sh selfcheck (exit=%s) ---\n' "$n" "$rc"
    tail -n 6 "$out"
    has_prov=0; has_pass=0; ok=0
    grep -qE '^# build=1\.0\.[0-9a-f]{7,40} # commit=[0-9a-f]{7,40} # dirty=(true|false)$' "$out" && has_prov=1
    grep -qxF 'RESULT: PASS' "$out" && has_pass=1
    if [ "$rc" = "0" ] && [ "$has_prov" = "1" ] && [ "$has_pass" = "1" ]; then
      ok=1
    else
      fails=$((fails + 1))
    fi
    [ "$has_prov" = "1" ] && hit=$((hit + 1))
    emit "WIRING_$n" "$ok"
  done

  # 负例（真实执行）：去掉 lib source 的 runner 副本 → selfcheck 必须非 0 且无 provenance 行。
  local neg=0 nrc=0 copy
  if sim_ensure; then
    mkdir -p "$SIM/tmp"
    copy="$SIM/tmp/selfcheck-neg-2839.sh"
    sed '/verify-lib\.sh/d' "$SIM/scripts/verify-2839.sh" > "$copy"
    ( cd "$SIM" && bash "$copy" selfcheck ) > "$WORK/wiring-neg.txt" 2>&1 || nrc=$?
    printf '# --- 负例：去掉 lib source 的 2839 副本 selfcheck（exit=%s）---\n' "$nrc"
    tail -n 3 "$WORK/wiring-neg.txt" | sed "s#$WORK#<work>#g" | sed 's/^/# NEG /' || true
    if [ "$nrc" != "0" ] && ! grep -qE '^# build=1\.0\.' "$WORK/wiring-neg.txt"; then neg=1; fi
    rm -f "$copy"
    sim_teardown
  fi
  emit WIRING_NEG "$neg"

  emit WIRING_PROVENANCE "$hit"
  emit WIRING_FAIL "$fails"
  return 0
}

# ---------------------------------------------------------------------------
# r6: 守卫负例 —— tracked 但不 source lib 的探针必须判红，清理后回绿
# ---------------------------------------------------------------------------
PROBE="scripts/verify-3125-probe.sh"
probe_cleanup() {
  git rm -f --cached --ignore-unmatch -- "$PROBE" >/dev/null 2>&1 || true
  rm -f -- "$PROBE"
}
run_r6() {
  trap 'probe_cleanup; sim_teardown; rm -rf "$WORK"' EXIT
  probe_cleanup
  cat > "$PROBE" <<'PROBE_BODY'
#!/usr/bin/env bash
# 临时探针（#3125 R6 负例）：故意不 source scripts/verify-lib.sh，守卫必须判红并点名本文件。
echo "PROBE_TOKEN=1"
echo "RESULT: PASS"
PROBE_BODY
  chmod +x "$PROBE"
  git add -N -- "$PROBE" >/dev/null 2>&1 || git add -- "$PROBE" >/dev/null 2>&1 || true

  local tracked=0 guard_rc=0 noncomp="-" listed=0 cleaned=0 post_rc=0
  git ls-files --error-unmatch -- "$PROBE" >/dev/null 2>&1 && tracked=1
  printf '# probe=%s tracked=%s\n' "$PROBE" "$tracked"

  bash "$GUARD" > "$WORK/probe-guard.txt" 2>&1 || guard_rc=$?
  grep -E '^(FAIL:|RUNNERS_NONCOMPLIANT=|ALLOWLIST_|UNLISTED_FAIL=|SELFTEST_EXIT=)' \
    "$WORK/probe-guard.txt" > "$WORK/probe-guard-filtered.txt" 2>/dev/null || true
  printf '# --- bash %s（探针在树时，exit=%s；只保留断言行，避免混入本轮 RESULT）---\n' "$GUARD" "$guard_rc"
  cat "$WORK/probe-guard-filtered.txt"
  noncomp="$(tok RUNNERS_NONCOMPLIANT "$WORK/probe-guard.txt")"
  grep -qF -- "$PROBE" "$WORK/probe-guard-filtered.txt" && listed=1

  probe_cleanup
  if ! git ls-files --error-unmatch -- "$PROBE" >/dev/null 2>&1 && [ ! -e "$PROBE" ]; then cleaned=1; fi
  bash "$GUARD" > "$WORK/post-guard.txt" 2>&1 || post_rc=$?
  printf '# --- 清理探针后 bash %s (exit=%s) ---\n' "$GUARD" "$post_rc"
  grep -E '^(RUNNERS_NONCOMPLIANT=|ALLOWLIST_|UNLISTED_FAIL=|SELFTEST_EXIT=)' \
    "$WORK/post-guard.txt" 2>/dev/null || true

  emit PROBE_TRACKED "$tracked"
  emit GUARD_RC "$guard_rc"
  emit PROBE_NONCOMPLIANT "$noncomp"
  emit PROBE_LISTED "$listed"
  emit PROBE_CLEANED "$cleaned"
  emit POST_CLEAN_GUARD_RC "$post_rc"
  return 0
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
# ---------------------------------------------------------------------------
run_body() {
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    printf 'ERROR=provenance_failed\n'
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1) run_r1 || return $? ;;
    r2) run_r2 || return $? ;;
    r3) run_r3 || return $? ;;
    r4) run_r4 || return $? ;;
    r5) run_r5 || return $? ;;
    r6) run_r6 || return $? ;;
  esac
}

BODY="$WORK/artifact-body.txt"
run_body > "$BODY" 2>&1
BODY_RC=$?
cat "$BODY" > "$OUT"

if [ "$BODY_RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$BODY_RC" >&2
  verify_lib_result fail >> "$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

verify_lib_finish "$ISSUE" >> "$OUT"
LIB_RC=$?
echo "ARTIFACT:$OUT" >&2
sed -n '1,6p' "$OUT" >&2
tail -n 1 "$OUT" >&2
exit "$LIB_RC"
