#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3092.sh — evidence runner for #3092（P2-B4 顾客可见英文 message：
#   public 家族残留 / settings + common sites + 维修师傅，9 处）
#
# 用法：bash scripts/verify-3092.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3092/R1-scan.txt
#       以 `scripts/scan-ascii-messages.sh` 同一口径（`"message": "<literal>"` 且整串不含
#       CJK）逐函数归属，比较 BASE_REF（首个 fix 提交的父提交）与工作树：9 个顾客可直连
#       站点归零、批外站点逐行相等、
#       全仓 `--check` **归因**（Rev 2）：BRANCH_ONLY_NEW_ASCII = 全仓 NEW − trunk
#       （origin/develop 干净导出树）NEW；trunk 既有红不计入本单，只写观测行。
#       扫描器 `--self-test` 判绿。
#       → BATCH_FILES / CUSTOMER_SITES_BEFORE / CUSTOMER_SITES_AFTER / BEFORE_TOTAL_ASCII
#         / AFTER_TOTAL_ASCII / SETTINGS_ASCII_AFTER / SITE_ASCII_AFTER / TECH_ASCII_AFTER
#         / OUT_OF_SCOPE_UNCHANGED / BRANCH_ONLY_NEW_ASCII / EXPR_NEW_KEY / PARSE_ERROR_COUNT
#         / SCAN_CHECK_EXIT / SELF_TEST_EXIT
#       观测行（不进合同）：TRUNK_REF / TRUNK_NEW_ASCII / WORKTREE_NEW_ASCII。
#   r2  docs/evidence/3092/R2-tests.txt
#       真实测试库上的 8 子用例定向运行（`go test ./handlers -run TestPublicMsgs3092`），
#       每例断言 code + HTTP + 中文 message 三元组（含 2 个不可达空参数分支的行为断言）。
#       → CASES_PASSED / CASES_FAILED / DB_UNAVAILABLE_SKIPS / GO_TEST_EXIT
#   r3  docs/evidence/3092/R3-build.txt
#       `go build ./...` + `go test ./... -run '^$'` 编译冒烟（重命令经 heavy-run.sh）。
#       → BUILD_EXIT / COMPILE_SMOKE_EXIT
#   r4  docs/evidence/3092/R4-baseline-l1.txt
#       `docs/ops/ascii-message-baseline.txt` 行为级 scoped 编辑核对（只删不增）+ 两端
#       `ERROR_MESSAGE_MAP` 的 2 个 L1 键保留 / 6 串无键 + 前端零改动。
#       修前基线 = trunk 对齐基（`R4_BASE_REF` = merge-base HEAD origin/develop），
#       排除兄弟批次对基线的非本单改动；legacy `BASE_REF` 读数以 info 行并列记录。
#       → BASELINE_ADDED_ROWS / BASELINE_REMOVED_ROWS / BASELINE_COUNT_DECREMENTS
#         / BASELINE_UNRELATED_ROWS_CHANGED / BASELINE_SETTINGS_KEY_COUNT
#         / BASELINE_SITE_ID_COUNT / BASELINE_SITE_NOT_FOUND_COUNT / L1_KEYS_KEPT
#         / L1_KEYS_ABSENT / FRONTEND_FILES_CHANGED
#   r5  docs/evidence/3092/R5-doc-consistency.txt
#       `docs/ops/ascii-message-scope.md` §2 冻结表 15 行数字一字不改 + §4 补充批次登记 +
#       冻结集合重算 + api.md 平价闸未回归 +
#       §4「本批之后」计数 vs 扫描器复算（SCOPE_DOC_B4_*，扩展断言：文档计数必须等于
#       `CURRENT_ROWS` / `CURRENT_TOTAL` 与逐文件 unique，否则该行 `RESULT: FAIL`）。
#       冻结计数口径（Rev 2）：AT_PARENT = BASE_REF 的 15 个冻结文件；
#       AT_BATCH = BASE_REF 的 15 个文件 ⊕ 本单 3 个批内文件取分支版本（消除 trunk 漂移）；
#       AT_WORKTREE 只作观测行（裸工作树读数，不进合同）。
#       → SCOPE_DOC_FROZEN_ROWS / SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED / SCOPE_DOC_B4_SECTION
#         / SCOPE_DOC_SITE_NOTE / SCOPE_DOC_TECH_NOTE / API_DOC_VIOLATIONS / DOC_PARITY_EXIT
#         / FROZEN_UNIQUE_AT_PARENT / FROZEN_OCC_AT_PARENT / FROZEN_UNIQUE_AT_BATCH
#         / FROZEN_OCC_AT_BATCH
#         （扩展断言 SCOPE_DOC_B4_TOTAL_UNIQUE / SCOPE_DOC_B4_TOTAL_OCC
#          / SCOPE_DOC_B4_SCANNER_UNIQUE / SCOPE_DOC_B4_SCANNER_OCC / SCOPE_DOC_B4_MATCH）
#
# 「修前」基点：BASE_REF = 本单首个 `fix(issue-3092)` 提交的父提交；FIX_REF = 最新 fix
#   提交（provenance 归属）。不得用 FIX_REF^ 做修前快照——新增 fix 提交会让它变成已修复态。
#   R4 例外：`R4_BASE_REF` = 已合并的 trunk（`merge-base HEAD origin/develop`，不可用时回退
#   BASE_REF）。依据计划「## Files」注记「按 origin/develop 重新对齐后重跑 R4」——对齐后
#   兄弟批次对基线的非本单改动不得计入 BASELINE_UNRELATED_ROWS_CHANGED。R1/R5 仍用 BASE_REF。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3092），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：全量由 Gate-Board #2450 波次承担；r3 只做编译冒烟
#     `go test ./... -run '^$'`。
#
# 产物生成顺序（重要）：`verify_lib_finish` 对账**全部**合同行，因此兄弟产物未落盘时
# 本行末行必然 `RESULT: FAIL`（预期，不得据此跳过）。推荐首轮顺序：
#   r1 → r3 → r5 → r4 → r2（此时五份产物齐备，r2 判绿）→ 再按同一顺序跑一遍（幂等，全绿）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="564386335842dbebf9d54b45298fde76f9ca2015"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="3ad3e2a61e526ec7352031289802500a49a9996d"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3092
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# BASE_REF — 「修前」快照的固定基点 = 本单**首个** fix 提交的父提交。
# 不得改用 `FIX_REF^`：每新增一个 `fix(issue-N)` 提交，FIX_REF 前移一档，`FIX_REF^`
# 随之变成「已修复」状态 → BEFORE_TOTAL_ASCII / CUSTOMER_SITES_BEFORE / 基线 diff /
# 冻结集合 parent 读数全部失真（#3092 Round 1 审计点出的 FIX_REF 陷阱）。
# FIX_REF 仍指**最新** fix 提交，供 provenance / P12 / P14 使用；BASE_REF 只用于「修前」。
if [ -z "${BASE_REF:-}" ]; then
  FIRST_FIX_REF="${FIRST_FIX_REF:-$FIX_FIRST_PIN}"
  if [ -n "$FIRST_FIX_REF" ]; then
    BASE_REF="${FIRST_FIX_REF}^"
  else
    BASE_REF="$FIX_REF"
  fi
fi
export BASE_REF

MODE_FAIL=0

# Go 链接器单次需要 >1GB 临时空间；容器内 /tmp 常是 tmpfs（余量不足时报
# `No space left on device`，与代码无关）。统一落到主工作树的 tmp/（大磁盘），
# 且符合“临时产物只写项目 tmp/”的项目约定。
GO_TMP="${GO_TMP:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp/gotmp}"
mkdir -p "$GO_TMP" 2>/dev/null || true
export TMPDIR="$GO_TMP"

# 运行期 scratch 同源：worktree 若位于 tmpfs（/tmp 有 usrquota 上限），日志/快照会
# 触发 `Disk quota exceeded`（与代码无关）。默认落到主工作树 tmp/（同一仓库的大磁盘），
# 可用 WORK_BASE 覆盖。
WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true

WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"
PROVENANCE="$WORK/provenance.txt"
# provenance：沿用仓库既有证据 runner 约定（verify-2454 / verify-2466 / verify-2470 …）。
# dirty 只统计**被跟踪的代码改动**，排除本单证据目录与 tmp/ —— 生成证据本身会重写
# 这些已跟踪产物，若一并计入则计划要求的 `dirty=false` 永远无法满足（#2454 同一理由）。
# 「工作树整体洁净（仅 tmp/ 豁免）」仍由 pre-ready P5 独立把关，语义没有被放宽。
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

# log_token NAME FILE [DEFAULT] — 取最后一次出现的 `NAME=<int>`。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

BATCH_FILES_LIST=(settings site technician_profile)
CUSTOMER_FUNCS="GetPublicSetting GetNearbySites GetSiteDetail PublicList PublicGet"

# ---------------------------------------------------------------------------
# ascii-count.py — 与 `scripts/scan-ascii-messages.sh` 的 `collect()` 同口径
# （`"message": *"<literal>"`，整串不含 CJK），额外做 `^func ` 归属。
# 输出：
#   FILE_TOTAL<TAB>file<TAB>occ
#   FILE_UNIQUE<TAB>file<TAB>unique
#   SITE<TAB>func<TAB>message<TAB>occ      （ASCII_INCLUDE_FUNCS=1 时）
# ---------------------------------------------------------------------------
cat > "$WORK/ascii-count.py" <<'PY'
import os
import re
import sys

MSG_RE = re.compile(r'"message": *"([^"]*)"')
FUNC_RE = re.compile(r'^func\s+(?:\([^)]*\)\s*)?([A-Za-z0-9_]+)\s*\(', re.M)
CJK_RE = re.compile(r'[\u4e00-\u9fff]')

root = sys.argv[1]
files = sys.argv[2:]

for rel in files:
    path = os.path.join(root, rel)
    if not os.path.exists(path):
        continue
    text = open(path, encoding='utf-8').read()
    starts = [(m.start(), m.group(1)) for m in FUNC_RE.finditer(text)]

    def owner(pos):
        cur = '<file>'
        for start, name in starts:
            if start <= pos:
                cur = name
            else:
                break
        return cur

    occ = 0
    per_site = {}
    uniques = set()
    for m in MSG_RE.finditer(text):
        msg = m.group(1)
        if CJK_RE.search(msg):
            continue
        occ += 1
        uniques.add(msg)
        if 'ASCII_INCLUDE_FUNCS' in os.environ:
            key = (owner(m.start()), msg)
            per_site[key] = per_site.get(key, 0) + 1
    print('FILE_TOTAL\t%s\t%d' % (rel, occ))
    print('FILE_UNIQUE\t%s\t%d' % (rel, len(uniques)))
    if 'ASCII_INCLUDE_FUNCS' in os.environ:
        for (func, msg), count in sorted(per_site.items()):
            print('SITE\t%s\t%s\t%d' % (func, msg, count))
PY

# snapshot_ref <ref> <dest> — 把 3 个批内文件落到 <dest>（失败 exit 2）。
snapshot_ref() {
  local ref="$1" dest="$2" f
  mkdir -p "$dest/backend/handlers"
  for f in "${BATCH_FILES_LIST[@]}"; do
    if ! git show "$ref:backend/handlers/$f.go" > "$dest/backend/handlers/$f.go" 2>/dev/null; then
      echo "ERROR: cannot read $ref:backend/handlers/$f.go" >&2
      return 2
    fi
  done
}

case "$MODE" in
  r1)
    ARTIFACT="$OUT_DIR/R1-scan.txt"
    BEFORE_DIR="$WORK/before"
    AFTER_DIR="$WORK/after"
    if ! snapshot_ref "${BASE_REF}" "$BEFORE_DIR"; then
      emit BATCH_FILES 0; emit CUSTOMER_SITES_BEFORE 0; emit CUSTOMER_SITES_AFTER 0
      emit BEFORE_TOTAL_ASCII 0; emit AFTER_TOTAL_ASCII 0
      emit SETTINGS_ASCII_AFTER 0; emit SITE_ASCII_AFTER 0; emit TECH_ASCII_AFTER 0
      emit OUT_OF_SCOPE_UNCHANGED 0; emit BRANCH_ONLY_NEW_ASCII 1; emit EXPR_NEW_KEY 1
      emit PARSE_ERROR_COUNT 1; emit SCAN_CHECK_EXIT 2; emit SELF_TEST_EXIT 2
    else
      mkdir -p "$AFTER_DIR/backend/handlers"
      for f in "${BATCH_FILES_LIST[@]}"; do
        cp "backend/handlers/$f.go" "$AFTER_DIR/backend/handlers/$f.go"
      done

      emit BATCH_FILES "${#BATCH_FILES_LIST[@]}"

      ASCII_INCLUDE_FUNCS=1 python3 "$WORK/ascii-count.py" "$BEFORE_DIR" \
        backend/handlers/settings.go backend/handlers/site.go backend/handlers/technician_profile.go \
        > "$WORK/before.count"
      ASCII_INCLUDE_FUNCS=1 python3 "$WORK/ascii-count.py" "$AFTER_DIR" \
        backend/handlers/settings.go backend/handlers/site.go backend/handlers/technician_profile.go \
        > "$WORK/after.count"

      BEFORE_TOTAL="$(awk -F'\t' '$1=="FILE_TOTAL"{s+=$3} END{print s+0}' "$WORK/before.count")"
      AFTER_TOTAL="$(awk -F'\t' '$1=="FILE_TOTAL"{s+=$3} END{print s+0}' "$WORK/after.count")"
      emit BEFORE_TOTAL_ASCII "$BEFORE_TOTAL"
      emit AFTER_TOTAL_ASCII "$AFTER_TOTAL"

      for f in "${BATCH_FILES_LIST[@]}"; do
        cnt="$(awk -F'\t' -v f="backend/handlers/$f.go" '$1=="FILE_TOTAL" && $2==f {print $3}' "$WORK/after.count")"
        case "$f" in
          settings) emit SETTINGS_ASCII_AFTER "${cnt:-0}" ;;
          site) emit SITE_ASCII_AFTER "${cnt:-0}" ;;
          technician_profile) emit TECH_ASCII_AFTER "${cnt:-0}" ;;
        esac
      done

      # 顾客可直连 5 个函数的 ASCII 站点计数（修前 / 修后）
      customer_sites() {
        awk -F'\t' -v funcs="$CUSTOMER_FUNCS" 'BEGIN{n=split(funcs,a," "); for(i=1;i<=n;i++) want[a[i]]=1}
          $1=="SITE" && want[$2]==1 {s+=$4} END{print s+0}' "$1"
      }
      emit CUSTOMER_SITES_BEFORE "$(customer_sites "$WORK/before.count")"
      emit CUSTOMER_SITES_AFTER "$(customer_sites "$WORK/after.count")"

      # 批外站点（非本单 5 个函数）逐行相等 → OUT_OF_SCOPE_UNCHANGED=1
      out_of_scope() {
        awk -F'\t' -v funcs="$CUSTOMER_FUNCS" 'BEGIN{n=split(funcs,a," "); for(i=1;i<=n;i++) want[a[i]]=1}
          $1=="SITE" && want[$2]!=1 {print $2"\t"$3"\t"$4}' "$1" | sort
      }
      out_of_scope "$WORK/before.count" > "$WORK/out.before"
      out_of_scope "$WORK/after.count" > "$WORK/out.after"
      OUT_OF_SCOPE_UNCHANGED=0
      if diff -q "$WORK/out.before" "$WORK/out.after" >/dev/null 2>&1; then
        OUT_OF_SCOPE_UNCHANGED=1
      else
        diff -u "$WORK/out.before" "$WORK/out.after" | sed 's/^/# DIFF /' | head -40
      fi
      info "批外站点（函数|文案|次数）修前后共 $(grep -c . "$WORK/out.after" || true) 行"
      info "OUT_OF_SCOPE_UNCHANGED=$OUT_OF_SCOPE_UNCHANGED"
      emit OUT_OF_SCOPE_UNCHANGED "$OUT_OF_SCOPE_UNCHANGED"

      # 自校验：本计数器读数必须与权威扫描器（ASCII_SCAN_ROOT 前缀树）一致。
      ASCII_SCAN_ROOT="$BEFORE_DIR" bash scripts/scan-ascii-messages.sh --report > "$WORK/scan-before.log" 2>&1
      SCAN_BEFORE_RC=$?
      ASCII_SCAN_ROOT="$AFTER_DIR" bash scripts/scan-ascii-messages.sh --report > "$WORK/scan-after.log" 2>&1
      SCAN_AFTER_RC=$?
      SCAN_BEFORE_TOTAL="$(log_token CURRENT_TOTAL "$WORK/scan-before.log" -1)"
      SCAN_AFTER_TOTAL="$(log_token CURRENT_TOTAL "$WORK/scan-after.log" -1)"
      info "权威扫描器 CURRENT_TOTAL: before=$SCAN_BEFORE_TOTAL after=$SCAN_AFTER_TOTAL（rc=$SCAN_BEFORE_RC/$SCAN_AFTER_RC）"
      info "本计数器 FILE_TOTAL: before=$BEFORE_TOTAL after=$AFTER_TOTAL"
      COUNTER_CONSISTENT=0
      if [ "$SCAN_BEFORE_RC" = "0" ] && [ "$SCAN_AFTER_RC" = "0" ] \
        && [ "$SCAN_BEFORE_TOTAL" = "$BEFORE_TOTAL" ] && [ "$SCAN_AFTER_TOTAL" = "$AFTER_TOTAL" ]; then
        COUNTER_CONSISTENT=1
      fi
      info "COUNTER_CONSISTENT_WITH_SCANNER=$COUNTER_CONSISTENT"

      # 全仓闸（Rev 2 归因口径）：本分支新增 = 全仓 NEW − trunk（origin/develop）NEW。
      # trunk 自身为红（如 #2849 在 user_staff.go 留下 3 条未登记基线）不计入本单违约，
      # 只写 TRUNK_NEW_ASCII / WORKTREE_NEW_ASCII 观测行；`SCAN_CHECK_EXIT` 是归因后退出码。
      bash scripts/scan-ascii-messages.sh --check > "$WORK/scan-check.log" 2>&1
      SCAN_RAW_EXIT=$?
      grep -E '^(CURRENT_TOTAL|CURRENT_ROWS|BASELINE_ROWS|NEW|REMOVED|EXPR_TOTAL|EXPR_KEYS|NEW_EXPR|NEW_ASCII|PARSE_ERROR)=' \
        "$WORK/scan-check.log" | sed 's/^/# SCAN /' | tee -a "$BODY"
      WORKTREE_NEW_ASCII="$(log_token NEW "$WORK/scan-check.log" -1)"
      EXPR_NEW_KEY_VALUE="$(log_token NEW_EXPR "$WORK/scan-check.log" -1)"
      PARSE_ERROR_VALUE="$(log_token PARSE_ERROR "$WORK/scan-check.log" -1)"

      BRANCH_KEYS="$WORK/branch-new-keys.txt"
      TRUNK_KEYS="$WORK/trunk-new-keys.txt"
      : > "$BRANCH_KEYS"
      : > "$TRUNK_KEYS"
      grep -E '^NEW_ASCII:' "$WORK/scan-check.log" | sed 's/^NEW_ASCII: //' | sort -u > "$BRANCH_KEYS"
      grep -E '^NEW_ASCII:' "$WORK/scan-check.log" | sed 's/^NEW_ASCII: /# WORKTREE_NEW_ASCII_KEY /' | tee -a "$BODY"
      info "TRUNK_REF=origin/develop"
      info "WORKTREE_NEW_ASCII=$WORKTREE_NEW_ASCII（全仓 --check 的 NEW 计数，含 trunk 既有红）"

      # trunk 对照：origin/develop 的干净导出树（不要用工作树）跑同一 `--check`。
      TRUNK_ATTRIBUTION_AVAILABLE=0
      TRUNK_NEW_ASCII=-1
      if git rev-parse --verify -q origin/develop >/dev/null 2>&1; then
        TRUNK_DIR="$WORK/trunk-tree"
        rm -rf "$TRUNK_DIR"
        mkdir -p "$TRUNK_DIR"
        if git archive origin/develop | tar -x -C "$TRUNK_DIR" 2>/dev/null; then
          ( cd "$TRUNK_DIR" && bash scripts/scan-ascii-messages.sh --check ) > "$WORK/trunk-check.log" 2>&1
          TRUNK_NEW_ASCII="$(log_token NEW "$WORK/trunk-check.log" -1)"
          if [ "$TRUNK_NEW_ASCII" != "-1" ]; then
            TRUNK_ATTRIBUTION_AVAILABLE=1
            grep -E '^NEW_ASCII:' "$WORK/trunk-check.log" | sed 's/^NEW_ASCII: //' | sort -u > "$TRUNK_KEYS"
            grep -E '^NEW_ASCII:' "$WORK/trunk-check.log" | sed 's/^NEW_ASCII: /# TRUNK_NEW_ASCII_KEY /' | tee -a "$BODY"
          fi
        fi
      fi
      info "TRUNK_NEW_ASCII=$TRUNK_NEW_ASCII"
      info "TRUNK_ATTRIBUTION_AVAILABLE=$TRUNK_ATTRIBUTION_AVAILABLE"

      BRANCH_ONLY="0"
      if [ "$TRUNK_ATTRIBUTION_AVAILABLE" = "1" ]; then
        BRANCH_ONLY="$(comm -23 "$BRANCH_KEYS" "$TRUNK_KEYS" | grep -c . || true)"
        BRANCH_ONLY="${BRANCH_ONLY:-0}"
      else
        # 无法归因 → fail-closed：把全仓 NEW 当成本分支新增。
        info "TRUNK_ATTRIBUTION_UNAVAILABLE：回退为全仓 NEW（fail-closed）"
        BRANCH_ONLY=1
        [ "$WORKTREE_NEW_ASCII" = "0" ] && BRANCH_ONLY=0
      fi
      info "BRANCH_ONLY_NEW_ASCII=$BRANCH_ONLY（本单引入的非 trunk 既有 NEW 键数）"
      emit BRANCH_ONLY_NEW_ASCII "$BRANCH_ONLY"
      if [ "$EXPR_NEW_KEY_VALUE" = "-1" ]; then EXPR_NEW_KEY_VALUE=1; fi
      if [ "$PARSE_ERROR_VALUE" = "-1" ]; then PARSE_ERROR_VALUE=1; fi
      emit EXPR_NEW_KEY "$EXPR_NEW_KEY_VALUE"
      emit PARSE_ERROR_COUNT "$PARSE_ERROR_VALUE"

      # 归因后退出码：只有「本分支新增 / 新表达式键 / 解析失败 / 自建计数器与权威扫描器不一致」
      # 才判红；trunk 既有 NEW 不判红（Rev 2）。
      if [ "$TRUNK_ATTRIBUTION_AVAILABLE" = "1" ]; then
        SCAN_CHECK_EXIT=0
        [ "$BRANCH_ONLY" = "0" ] || SCAN_CHECK_EXIT=1
        [ "$EXPR_NEW_KEY_VALUE" = "0" ] || SCAN_CHECK_EXIT=1
        [ "$PARSE_ERROR_VALUE" = "0" ] || SCAN_CHECK_EXIT=1
        [ "${COUNTER_CONSISTENT:-0}" = "1" ] || SCAN_CHECK_EXIT=1
      else
        SCAN_CHECK_EXIT="$SCAN_RAW_EXIT"
        [ "${COUNTER_CONSISTENT:-0}" = "1" ] || SCAN_CHECK_EXIT=1
      fi
      info "SCAN_RAW_EXIT=$SCAN_RAW_EXIT（trunk 既有红时为 1，非本单违约）"
      emit SCAN_CHECK_EXIT "$SCAN_CHECK_EXIT"

      bash scripts/scan-ascii-messages.sh --self-test > "$WORK/scan-selftest.log" 2>&1
      SELF_TEST_EXIT=$?
      grep -E '^(SELF_TEST_DETECTED|SELF_TEST_CLEAN|SELFTEST_EXIT)=' "$WORK/scan-selftest.log" \
        | sed 's/^/# SELFTEST /' | tee -a "$BODY"
      emit SELF_TEST_EXIT "$SELF_TEST_EXIT"
    fi
    ;;

  r2)
    ARTIFACT="$OUT_DIR/R2-tests.txt"
    if [ ! -f backend/.env ]; then
      MAIN_ROOT="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")"
      if [ -f "$MAIN_ROOT/backend/.env" ]; then
        ln -sf "$MAIN_ROOT/backend/.env" backend/.env 2>/dev/null || true
      fi
    fi
    (
      cd "$REPO/backend" || exit 2
      heavy go test ./handlers -run 'TestPublicMsgs3092' -count=1 -v
    ) > "$WORK/gotest.log" 2>&1
    GO_TEST_EXIT=$?
    strip_ansi "$WORK/gotest.log" > "$WORK/gotest.clean.log"
    grep -E '^[[:space:]]*(=== RUN|--- PASS|--- FAIL|--- SKIP)|^(ok|FAIL|PASS)' "$WORK/gotest.clean.log" \
      | sed 's/^/# GOTEST /' | tee -a "$BODY" | tail -40

    CASES_PASSED="$(grep -cE '^[[:space:]]*--- PASS: TestPublicMsgs3092/' "$WORK/gotest.clean.log" || true)"
    CASES_FAILED="$(grep -cE '^[[:space:]]*--- FAIL: TestPublicMsgs3092/' "$WORK/gotest.clean.log" || true)"
    DB_UNAVAILABLE_SKIPS="$(grep -cE '^[[:space:]]*--- SKIP: TestPublicMsgs3092|test database unavailable' "$WORK/gotest.clean.log" || true)"
    CASES_PASSED="${CASES_PASSED:-0}"
    CASES_FAILED="${CASES_FAILED:-0}"
    DB_UNAVAILABLE_SKIPS="${DB_UNAVAILABLE_SKIPS:-0}"
    if [ "$GO_TEST_EXIT" -ne 0 ]; then
      echo '--- go test output (tail) ---' >&2
      tail -40 "$WORK/gotest.clean.log" >&2
    fi
    emit CASES_PASSED "$CASES_PASSED"
    emit CASES_FAILED "$CASES_FAILED"
    emit DB_UNAVAILABLE_SKIPS "$DB_UNAVAILABLE_SKIPS"
    emit GO_TEST_EXIT "$GO_TEST_EXIT"
    ;;

  r3)
    ARTIFACT="$OUT_DIR/R3-build.txt"
    (
      cd "$REPO/backend" || exit 2
      heavy go build ./...
    ) > "$WORK/build.log" 2>&1
    BUILD_EXIT=$?
    strip_ansi "$WORK/build.log" | tail -10 | sed 's/^/# BUILD /' | tee -a "$BODY"
    if [ "$BUILD_EXIT" -ne 0 ]; then
      echo '--- go build output (tail) ---' >&2
      strip_ansi "$WORK/build.log" | tail -40 >&2
    fi
    (
      cd "$REPO/backend" || exit 2
      heavy go test ./... -run '^$' -count=1
    ) > "$WORK/smoke.log" 2>&1
    COMPILE_SMOKE_EXIT=$?
    strip_ansi "$WORK/smoke.log" | grep -E '^(FAIL|ok|---|# )' | tail -15 | sed 's/^/# SMOKE /' | tee -a "$BODY"
    if [ "$COMPILE_SMOKE_EXIT" -ne 0 ]; then
      echo '--- compile smoke output (tail) ---' >&2
      strip_ansi "$WORK/smoke.log" | tail -40 >&2
    fi
    emit BUILD_EXIT "$BUILD_EXIT"
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
    ;;

  r4)
    ARTIFACT="$OUT_DIR/R4-baseline-l1.txt"
    BASELINE="docs/ops/ascii-message-baseline.txt"
    # R4 对照基 = 已合并的 trunk（`merge-base HEAD origin/develop`）。
    # 依据：计划「## Files」注记要求「若并行合入需按 origin/develop 重新对齐后重跑 R4」。
    # 对齐后兄弟批次（#3090 / #3091 / #2849 …）对基线的**非本单**改动必须排除在
    # BASELINE_UNRELATED_ROWS_CHANGED 之外，否则会被误算成本单的越界编辑。
    # 本单 3 个产品源文件在 BASE_REF 与 trunk 上逐字节相同，故 R1 的修前读数不受影响。
    # 不可用 origin/develop（离线/浅克隆）时回退 BASE_REF（首个 fix 提交的父提交）。
    R4_BASE_REF="${R4_BASE_REF:-}"
    if [ -z "$R4_BASE_REF" ]; then
      R4_BASE_REF="$(git merge-base HEAD origin/develop 2>/dev/null || true)"
    fi
    [ -n "$R4_BASE_REF" ] || R4_BASE_REF="$BASE_REF"
    info "R4_BASE_REF=$R4_BASE_REF (trunk-aligned) BASE_REF=$BASE_REF (legacy)"
    info "legacy BASE_REF baseline numstat(added/removed)=$(git diff --numstat "${BASE_REF}" HEAD -- "$BASELINE" | awk '{print $1"/"$2}')"
    if ! git show "${R4_BASE_REF}:$BASELINE" > "$WORK/base.before" 2>/dev/null; then
      echo "ERROR: cannot read ${R4_BASE_REF}:$BASELINE" >&2
      for t in BASELINE_ADDED_ROWS BASELINE_REMOVED_ROWS BASELINE_COUNT_DECREMENTS \
               BASELINE_UNRELATED_ROWS_CHANGED L1_KEYS_KEPT L1_KEYS_ABSENT \
               FRONTEND_FILES_CHANGED BASELINE_SETTINGS_KEY_COUNT BASELINE_SITE_ID_COUNT \
               BASELINE_SITE_NOT_FOUND_COUNT; do emit "$t" 0; done
    else
      cp "$BASELINE" "$WORK/base.after"

      python3 - "$WORK/base.before" "$WORK/base.after" > "$WORK/diff.log" <<'PY'
import sys

BATCH = ('backend/handlers/settings.go', 'backend/handlers/site.go',
         'backend/handlers/technician_profile.go')


def rows(path):
    out = {}
    for ln in open(path, encoding='utf-8'):
        if ln.startswith('#') or not ln.strip():
            continue
        parts = ln.rstrip('\n').split('\t')
        if len(parts) != 3:
            continue
        out[(parts[0], parts[1])] = int(parts[2])
    return out


before = rows(sys.argv[1])
after = rows(sys.argv[2])

added = [k for k in after if k not in before]
removed = [k for k in before if k not in after]
decrements = [(k, before[k], after[k]) for k in before
              if k in after and after[k] < before[k]]
increments = [(k, before[k], after[k]) for k in before
              if k in after and after[k] > before[k]]

unrelated = []
for k in set(before) | set(after):
    if k[0] in BATCH:
        continue
    if before.get(k) != after.get(k):
        unrelated.append((k, before.get(k), after.get(k)))

for k in added:
    print('# BASELINE_ADDED_ROW=%s|%s' % k)
for k in removed:
    print('# BASELINE_REMOVED_ROW=%s|%s' % k)
for k, b, a in decrements:
    print('# BASELINE_COUNT_DECREMENT=%s|%s|%d->%d' % (k[0], k[1], b, a))
for k, b, a in increments:
    print('# BASELINE_COUNT_INCREMENT=%s|%s|%d->%d' % (k[0], k[1], b, a))
for k, b, a in unrelated:
    print('# BASELINE_UNRELATED_CHANGED=%s|%s|%s->%s' % (k[0], k[1], b, a))

print('BASELINE_ADDED_ROWS=%d' % len(added))
print('BASELINE_REMOVED_ROWS=%d' % len(removed))
print('BASELINE_COUNT_DECREMENTS=%d' % len(decrements))
print('BASELINE_COUNT_INCREMENTS=%d' % len(increments))
print('BASELINE_UNRELATED_ROWS_CHANGED=%d' % len(unrelated))

for name, key in (('BASELINE_SETTINGS_KEY_COUNT',
                   ('backend/handlers/settings.go', 'setting key is required')),
                  ('BASELINE_SITE_ID_COUNT',
                   ('backend/handlers/site.go', 'site id is required')),
                  ('BASELINE_SITE_NOT_FOUND_COUNT',
                   ('backend/handlers/site.go', 'site not found'))):
    print('%s=%d' % (name, after.get(key, 0)))
PY
      grep '^#' "$WORK/diff.log" | tee -a "$BODY" | head -30
      grep -E '^[A-Z_]+=[0-9]+$' "$WORK/diff.log" | sed 's/^/# /' | head -20

      emit BASELINE_ADDED_ROWS "$(log_token BASELINE_ADDED_ROWS "$WORK/diff.log" -1)"
      emit BASELINE_REMOVED_ROWS "$(log_token BASELINE_REMOVED_ROWS "$WORK/diff.log" -1)"
      emit BASELINE_COUNT_DECREMENTS "$(log_token BASELINE_COUNT_DECREMENTS "$WORK/diff.log" -1)"
      emit BASELINE_UNRELATED_ROWS_CHANGED "$(log_token BASELINE_UNRELATED_ROWS_CHANGED "$WORK/diff.log" -1)"
      emit BASELINE_SETTINGS_KEY_COUNT "$(log_token BASELINE_SETTINGS_KEY_COUNT "$WORK/diff.log" -1)"
      emit BASELINE_SITE_ID_COUNT "$(log_token BASELINE_SITE_ID_COUNT "$WORK/diff.log" -1)"
      emit BASELINE_SITE_NOT_FOUND_COUNT "$(log_token BASELINE_SITE_NOT_FOUND_COUNT "$WORK/diff.log" -1)"

      # 两端 ERROR_MESSAGE_MAP：2 个 L1 键保留、6 串无键。
      PC="frontend-pc/src/services/errorMessages.js"
      MOBILE="frontend-mobile/src/services/errorMessages.js"
      KEPT_KEYS=("setting key is required" "site not found")
      ABSENT_KEYS=("lat and lng are required" "failed to query nearby sites: "
                   "site id is required" "failed to get site: "
                   "failed to list technicians" "technician not found")
      L1_KEYS_KEPT=0
      for k in "${KEPT_KEYS[@]}"; do
        if grep -Fq "'$k'" "$PC" 2>/dev/null && grep -Fq "'$k'" "$MOBILE" 2>/dev/null; then
          L1_KEYS_KEPT=$((L1_KEYS_KEPT + 1))
          info "L1_KEY_KEPT=$k"
        fi
      done
      L1_KEYS_ABSENT=0
      for k in "${ABSENT_KEYS[@]}"; do
        if grep -Fq "'$k'" "$PC" 2>/dev/null || grep -Fq "'$k'" "$MOBILE" 2>/dev/null; then
          info "L1_KEY_UNEXPECTED=$k"
        else
          L1_KEYS_ABSENT=$((L1_KEYS_ABSENT + 1))
        fi
      done
      info "L1_KEYS_KEPT=$L1_KEYS_KEPT L1_KEYS_ABSENT=$L1_KEYS_ABSENT"
      emit L1_KEYS_KEPT "$L1_KEYS_KEPT"
      emit L1_KEYS_ABSENT "$L1_KEYS_ABSENT"

      FRONTEND_CHANGED="$(git diff --name-only "${R4_BASE_REF}" HEAD -- \
        frontend-pc/src frontend-mobile/src 2>/dev/null | grep -c . || true)"
      FRONTEND_CHANGED="${FRONTEND_CHANGED:-0}"
      info "FRONTEND_FILES_CHANGED=$FRONTEND_CHANGED"
      emit FRONTEND_FILES_CHANGED "$FRONTEND_CHANGED"
    fi
    ;;

  r5)
    ARTIFACT="$OUT_DIR/R5-doc-consistency.txt"
    SCOPE_DOC="docs/ops/ascii-message-scope.md"
    if ! git show "${BASE_REF}:$SCOPE_DOC" > "$WORK/scope.before" 2>/dev/null; then
      echo "ERROR: cannot read ${BASE_REF}:$SCOPE_DOC" >&2
      for t in SCOPE_DOC_FROZEN_ROWS SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED SCOPE_DOC_B4_SECTION \
               SCOPE_DOC_SITE_NOTE SCOPE_DOC_TECH_NOTE API_DOC_VIOLATIONS DOC_PARITY_EXIT \
               FROZEN_UNIQUE_AT_PARENT FROZEN_OCC_AT_PARENT FROZEN_UNIQUE_AT_BATCH \
               FROZEN_OCC_AT_BATCH; do emit "$t" 0; done
    else
      cp "$SCOPE_DOC" "$WORK/scope.after"

      # §2 冻结表：15 行 `| \`backend/handlers/X.go\` | unique | occ |`
      frozen_rows() {
        python3 - "$1" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r'^## 2\. .*$', text, re.M)
if not m:
    sys.exit(0)
rest = text[m.end():]
nxt = re.search(r'^## ', rest, re.M)
section = rest[:nxt.start()] if nxt else rest
row = re.compile(r'^\|\s*`([^`]+)`\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|')
for ln in section.splitlines():
    hm = row.match(ln)
    if hm:
        print('%s\t%s\t%s' % (hm.group(1), hm.group(2), hm.group(3)))
PY
      }
      frozen_rows "$WORK/scope.before" > "$WORK/frozen.before"
      frozen_rows "$WORK/scope.after" > "$WORK/frozen.after"
      FROZEN_ROWS="$(grep -c . "$WORK/frozen.after" || true)"
      FROZEN_ROWS="${FROZEN_ROWS:-0}"
      FROZEN_UNCHANGED="$(comm -12 <(sort "$WORK/frozen.before") <(sort "$WORK/frozen.after") | grep -c . || true)"
      FROZEN_UNCHANGED="${FROZEN_UNCHANGED:-0}"
      info "SCOPE_DOC_FROZEN_ROWS=$FROZEN_ROWS SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED=$FROZEN_UNCHANGED"
      emit SCOPE_DOC_FROZEN_ROWS "$FROZEN_ROWS"
      emit SCOPE_DOC_FROZEN_NUMBERS_UNCHANGED "$FROZEN_UNCHANGED"

      # §4 补充批次登记 + 两个文件的冻结口径注释
      B4_SECTION=0
      if grep -Fq '## 4. 补充批次（P2-B4 #3092）' "$WORK/scope.after"; then B4_SECTION=1; fi
      SITE_NOTE=0
      if grep -Fq 'backend/handlers/site.go`（`GET /api/common/sites/nearby`' "$WORK/scope.after"; then SITE_NOTE=1; fi
      TECH_NOTE=0
      if grep -Fq 'backend/handlers/technician_profile.go`' "$WORK/scope.after" \
        && grep -Fq 'GET /api/common/repair-technicians` + `GET /api/common/repair-technicians/:id`' "$WORK/scope.after"; then
        TECH_NOTE=1
      fi
      info "SCOPE_DOC_B4_SECTION=$B4_SECTION SCOPE_DOC_SITE_NOTE=$SITE_NOTE SCOPE_DOC_TECH_NOTE=$TECH_NOTE"
      emit SCOPE_DOC_B4_SECTION "$B4_SECTION"
      emit SCOPE_DOC_SITE_NOTE "$SITE_NOTE"
      emit SCOPE_DOC_TECH_NOTE "$TECH_NOTE"

      # api.md 平价闸（/api/common/* 不在默认前缀族，只确认未回归）
      bash scripts/check-api-doc-messages.sh --prefix public > "$WORK/api-doc.log" 2>&1
      DOC_PARITY_EXIT=$?
      grep -E '^(DOC|SCOPE_ENDPOINTS|SCOPE_EXAMPLES|MATCH|SKIP_CJK|SKIP_UNRESOLVED|ASCII_EXAMPLES|ASCII_UNMATCHED|VIOLATION|RESULT)' \
        "$WORK/api-doc.log" | sed 's/^/# APIDOC /' | tee -a "$BODY"
      emit API_DOC_VIOLATIONS "$(log_token VIOLATION "$WORK/api-doc.log" -1)"
      emit DOC_PARITY_EXIT "$DOC_PARITY_EXIT"

      # 冻结集合（§2 的 15 个文件）三口径重算（Rev 2）：
      #   AT_PARENT   = BASE_REF 的 15 个文件（父提交读数，不随 trunk 漂移）
      #   AT_BATCH    = BASE_REF 的 15 个文件 ⊕ 本单 3 个批内文件取分支版本（批次口径，进合同）
      #   AT_WORKTREE = 裸工作树读数（含 trunk 漂移，只作观测行）
      FROZEN_LIST=()
      while IFS= read -r f; do [ -n "$f" ] && FROZEN_LIST+=("$f"); done < <(cut -f1 "$WORK/frozen.after" | sed 's#^backend/handlers/##')
      info "冻结集合文件数=${#FROZEN_LIST[@]}"

      FROZEN_PARENT_DIR="$WORK/frozen-parent"
      FROZEN_BATCH_DIR="$WORK/frozen-batch"
      FROZEN_TREE_DIR="$WORK/frozen-worktree"
      mkdir -p "$FROZEN_PARENT_DIR/backend/handlers" "$FROZEN_BATCH_DIR/backend/handlers" \
               "$FROZEN_TREE_DIR/backend/handlers"
      FROZEN_RELS=()
      for f in "${FROZEN_LIST[@]}"; do
        git show "${BASE_REF}:backend/handlers/$f" > "$FROZEN_PARENT_DIR/backend/handlers/$f" 2>/dev/null || true
        cp "backend/handlers/$f" "$FROZEN_TREE_DIR/backend/handlers/$f" 2>/dev/null || true
        case "$f" in
          settings.go|site.go|technician_profile.go)
            cp "backend/handlers/$f" "$FROZEN_BATCH_DIR/backend/handlers/$f" 2>/dev/null || true ;;
          *)
            git show "${BASE_REF}:backend/handlers/$f" > "$FROZEN_BATCH_DIR/backend/handlers/$f" 2>/dev/null || true ;;
        esac
        FROZEN_RELS+=("backend/handlers/$f")
      done
      for sub in parent batch worktree; do
        python3 "$WORK/ascii-count.py" "$WORK/frozen-$sub" "${FROZEN_RELS[@]}" > "$WORK/frozen-$sub.count"
      done
      fz_sum() { # <count-file> <FIELD_TOTAL|FIELD_UNIQUE>
        awk -F'\t' -v k="$2" '$1==k{s+=$3} END{print s+0}' "$1"
      }
      FZ_PARENT_U="$(fz_sum "$WORK/frozen-parent.count" FILE_UNIQUE)"
      FZ_PARENT_O="$(fz_sum "$WORK/frozen-parent.count" FILE_TOTAL)"
      FZ_BATCH_U="$(fz_sum "$WORK/frozen-batch.count" FILE_UNIQUE)"
      FZ_BATCH_O="$(fz_sum "$WORK/frozen-batch.count" FILE_TOTAL)"
      FZ_TREE_U="$(fz_sum "$WORK/frozen-worktree.count" FILE_UNIQUE)"
      FZ_TREE_O="$(fz_sum "$WORK/frozen-worktree.count" FILE_TOTAL)"
      info "冻结集合重算（unique / occ）：AT_PARENT=$FZ_PARENT_U/$FZ_PARENT_O AT_BATCH=$FZ_BATCH_U/$FZ_BATCH_O AT_WORKTREE=$FZ_TREE_U/$FZ_TREE_O"
      info "FROZEN_UNIQUE_AT_WORKTREE=$FZ_TREE_U"
      info "FROZEN_OCC_AT_WORKTREE=$FZ_TREE_O"
      emit FROZEN_UNIQUE_AT_PARENT "$FZ_PARENT_U"
      emit FROZEN_OCC_AT_PARENT "$FZ_PARENT_O"
      emit FROZEN_UNIQUE_AT_BATCH "$FZ_BATCH_U"
      emit FROZEN_OCC_AT_BATCH "$FZ_BATCH_O"

      # §4「本批之后」计数 vs 权威扫描器复算（Round 1 Bug 1 的复发闸）。
      # 合同行未登记这些 token（计划已冻结，本轮不得改合同），但它们同样是机器断言：
      # 文档写的合计 / 逐文件 unique 与 occ 必须等于扫描器 CURRENT_ROWS / CURRENT_TOTAL
      # 与逐文件复算；任一不等则该行 RESULT: FAIL。
      B4_DIR="$WORK/b4-after"
      mkdir -p "$B4_DIR/backend/handlers"
      B4_RELS=()
      for f in "${BATCH_FILES_LIST[@]}"; do
        cp "backend/handlers/$f.go" "$B4_DIR/backend/handlers/$f.go"
        B4_RELS+=("backend/handlers/$f.go")
      done
      python3 "$WORK/ascii-count.py" "$B4_DIR" "${B4_RELS[@]}" > "$WORK/b4-after.count"
      B4_OCC="$(awk -F'\t' '$1=="FILE_TOTAL"{s+=$3} END{print s+0}' "$WORK/b4-after.count")"
      B4_UNIQUE_SUM="$(awk -F'\t' '$1=="FILE_UNIQUE"{s+=$3} END{print s+0}' "$WORK/b4-after.count")"
      ASCII_SCAN_ROOT="$B4_DIR" bash scripts/scan-ascii-messages.sh --report > "$WORK/b4-scan.log" 2>&1
      B4_SCAN_RC=$?
      B4_SCAN_UNIQUE="$(log_token CURRENT_ROWS "$WORK/b4-scan.log" -1)"
      B4_SCAN_OCC="$(log_token CURRENT_TOTAL "$WORK/b4-scan.log" -1)"
      info "§4 复算：scan unique=$B4_SCAN_UNIQUE occ=$B4_SCAN_OCC（rc=$B4_SCAN_RC）；逐文件 unique 合计=$B4_UNIQUE_SUM occ=$B4_OCC"

      # 文档侧：§4 的「合计 N unique / M occ」与逐文件 `... N unique / M occ`
      doc_b4_counts() {
        python3 - "$1" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r'^## 4\. ', text, re.M)
if not m:
    sys.exit(0)
rest = text[m.end():]
nxt = re.search(r'^## ', rest, re.M)
section = rest[:nxt.start()] if nxt else rest
tm = re.search(r'合计[^0-9]{0,10}(\d+)\s*\**\s*unique\s*/\s*(\d+)\s*\**\s*occ', section)
print('TOTAL\t%s\t%s' % (tm.group(1), tm.group(2)) if tm else 'TOTAL\t-1\t-1')
for fm in re.finditer(r'`backend/handlers/([A-Za-z0-9_]+)\.go`\s*(\d+)\s*\**\s*unique\s*/\s*(\d+)\s*\**\s*occ', section):
    print('FILE\t%s\t%s\t%s' % (fm.group(1), fm.group(2), fm.group(3)))
PY
      }
      doc_b4_counts "$WORK/scope.after" > "$WORK/b4-doc.count"
      DOC_B4_UNIQUE="$(awk -F'\t' '$1=="TOTAL"{print $2}' "$WORK/b4-doc.count")"
      DOC_B4_OCC="$(awk -F'\t' '$1=="TOTAL"{print $3}' "$WORK/b4-doc.count")"
      DOC_B4_UNIQUE="${DOC_B4_UNIQUE:--1}"
      DOC_B4_OCC="${DOC_B4_OCC:--1}"
      emit SCOPE_DOC_B4_TOTAL_UNIQUE "$DOC_B4_UNIQUE"
      emit SCOPE_DOC_B4_TOTAL_OCC "$DOC_B4_OCC"
      emit SCOPE_DOC_B4_SCANNER_UNIQUE "$B4_SCAN_UNIQUE"
      emit SCOPE_DOC_B4_SCANNER_OCC "$B4_SCAN_OCC"

      B4_MATCH=1
      if [ "$B4_SCAN_RC" != "0" ] \
        || [ "$DOC_B4_UNIQUE" != "$B4_SCAN_UNIQUE" ] \
        || [ "$DOC_B4_OCC" != "$B4_SCAN_OCC" ] \
        || [ "$B4_SCAN_UNIQUE" != "$B4_UNIQUE_SUM" ] \
        || [ "$B4_SCAN_OCC" != "$B4_OCC" ]; then
        info "B4_TOTAL_MISMATCH doc=$DOC_B4_UNIQUE/$DOC_B4_OCC scanner=$B4_SCAN_UNIQUE/$B4_SCAN_OCC counter=$B4_UNIQUE_SUM/$B4_OCC rc=$B4_SCAN_RC"
        B4_MATCH=0
      fi
      while IFS=$'\t' read -r kind name d_u d_o; do
        [ "$kind" = "FILE" ] || continue
        a_u="$(awk -F'\t' -v f="backend/handlers/$name.go" '$1=="FILE_UNIQUE" && $2==f {print $3}' "$WORK/b4-after.count")"
        a_o="$(awk -F'\t' -v f="backend/handlers/$name.go" '$1=="FILE_TOTAL" && $2==f {print $3}' "$WORK/b4-after.count")"
        if [ "${a_u:-x}" != "$d_u" ] || [ "${a_o:-y}" != "$d_o" ]; then
          info "B4_FILE_MISMATCH file=$name doc=$d_u/$d_o scanner=${a_u:-?}/${a_o:-?}"
          B4_MATCH=0
        fi
      done < "$WORK/b4-doc.count"
      emit SCOPE_DOC_B4_MATCH "$B4_MATCH"
      if [ "$B4_MATCH" != "1" ]; then
        echo "ERROR: §4 本批计数与权威扫描器不一致（doc=$DOC_B4_UNIQUE/$DOC_B4_OCC scanner=$B4_SCAN_UNIQUE/$B4_SCAN_OCC）" >&2
        MODE_FAIL=1
      fi
    fi
    ;;
esac

# --- 写 artifact：首行 provenance + 合同 token 行，末行由对账结果决定 ---
mkdir -p "$OUT_DIR"
if [ "${MODE_FAIL:-0}" = "1" ]; then
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf 'RESULT: FAIL\n'
  } > "$ARTIFACT"
  echo "ERROR: $MODE 的机器断言未通过（见上方 B4_* / MISMATCH 行）" >&2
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
exit "$FINISH_RC"
