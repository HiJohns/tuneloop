#!/usr/bin/env bash
# verify-3304.sh — evidence runner for #3304（Phase 1A 设计冻结合入 develop）
#
# Usage:
#   bash scripts/verify-3304.sh r1   # 冻结点与 6 个原始提交的祖先关系
#   bash scripts/verify-3304.sh r2   # 合并内容完整性（文件/章节/清单/反排除）
#   bash scripts/verify-3304.sh r3   # 分支自带测试套件全绿（17 条）
#   bash scripts/verify-3304.sh r4   # 静态门禁在集成分支上的实跑
#   bash scripts/verify-3304.sh r5   # 设计文档的 Phase 1A 边界声明
#   bash scripts/verify-3304.sh r6   # 历史保留（merge 边 / 祖先 / 提交数下界）
#   bash scripts/verify-3304.sh r7   # tracker #3303 子单链接（不提前勾选）
#   bash scripts/verify-3304.sh r1 r2 r3 r4 r5 r6 r7
#
# 产物写入标准输出（由计划合同重定向到 docs/evidence/3304/<ROW>.txt）。
# token 的唯一源是计划 `## Evidence Contract`（verify_lib_finish 对账）。
set -uo pipefail

ISSUE=3304
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/docs/evidence/$ISSUE"
# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

# 冻结点（D1）：远端分支 ref 的实际 tip，不因 Issue 正文的「3 个提交」描述而改写。
FROZEN_SHA="6a0385cb8284cdb93155f0efbd194841cd256187"
FROZEN_SHORT="6a0385cb8"
BRANCH_REF="feat/release-data-migration-check"
# 冻结分支上的 6 个原始提交（三轮评审的连续结果，禁止 squash/rebase 改写）。
FROZEN_COMMITS="
a577e1a98662e474e4d97aa0ac2b4cc8fea9f415
b3e1096312d8302f5163e91298b69d45cb78c0e6
2cfb10cf45929aae77b6c27c459df340f6f14303
081831aab58167a81cd6a38600d910e9733bfbf9
cd1233e27f3cfe7517336cd4f97023be617f7247
6a0385cb8284cdb93155f0efbd194841cd256187
"
TRACKER=3303

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-7]) ROWS+=("$1"); shift ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>..." >&2; exit 2 ;;
  esac
done
[ "${#ROWS[@]}" -gt 0 ] || { echo "usage: $0 <r1|...|r7>..." >&2; exit 2; }

git_repo() { git -C "$REPO_ROOT" "$@"; }

# 解析远端分支 tip；分支被删（ls-remote 成功但无输出）视为损坏输入，不回落。
resolve_branch_tip() {
  local out rc
  out="$(git_repo ls-remote origin "refs/heads/$BRANCH_REF" 2>/dev/null)"; rc=$?
  if [ "$rc" = "0" ]; then
    [ -n "$out" ] || { echo "ERROR:branch-deleted:refs/heads/$BRANCH_REF" >&2; return 2; }
    # ls-remote 对单个 ref 只输出一行；不用 `| head -1`（pipefail 下 SIGPIPE 会污染返回值）。
    printf '%s\n' "$out" | awk 'NR==1 {print $1}'
    return 0
  fi
  echo "WARN:LS_REMOTE_UNAVAILABLE falling back to origin/$BRANCH_REF" >&2
  git_repo rev-parse --verify "origin/$BRANCH_REF^{commit}" 2>/dev/null || return 2
}

count_ancestors() { # 冻结的 6 个提交里，有多少是 HEAD 的祖先
  local sha n=0
  for sha in $FROZEN_COMMITS; do
    git_repo merge-base --is-ancestor "$sha" HEAD 2>/dev/null && n=$((n + 1))
  done
  printf '%s\n' "$n"
}

repo_slug() {
  local url
  url="$(git_repo config --get remote.origin.url 2>/dev/null)" || return 2
  printf '%s\n' "$url" | sed -E 's#.*github\.com[:/](.+)\.git$#\1#' | sed -E 's#/$##'
}

# ---------------------------------------------------------------------------
# R1 — 冻结点与提交祖先
# ---------------------------------------------------------------------------
row_r1() {
  verify_lib_provenance "$ISSUE" || return 2

  local tip mb branch_commits match=0 ancestors literal=0
  tip="$(resolve_branch_tip)" || return 2
  [ "$tip" = "$FROZEN_SHA" ] && match=1
  mb="$(git_repo merge-base origin/develop "$tip" 2>/dev/null)" || return 2
  branch_commits="$(git_repo rev-list --count "$mb..$tip" 2>/dev/null || echo 0)"
  ancestors="$(count_ancestors)"
  literal="$(git_repo rev-list --count "origin/develop..$tip" 2>/dev/null || echo 0)"

  echo "frozen_tip=$FROZEN_SHA"
  echo "resolved_tip=$tip"
  echo "branch_merge_base=$mb"
  echo "branch_commits=$branch_commits"
  echo "frozen_commits_as_ancestors_of_head=$ancestors"
  echo "# info: git rev-list --count origin/develop..$tip = $literal (informational, moves once develop merges)"

  verify_lib_emit "R1_FREEZE_SHA_MATCH=$match" || return 1
  verify_lib_emit "R1_BRANCH_COMMITS=$branch_commits" || return 1
  verify_lib_emit "R1_ANCESTOR_COMMITS=$ancestors" || return 1
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R2 — 合并内容完整性
# ---------------------------------------------------------------------------
row_r2() {
  verify_lib_provenance "$ISSUE" || return 2

  local new_files="
docs/ops/release-data-migration.md
docs/ops/releases/_template/data-migration.md
docs/ops/releases/_template/data-migrations.yaml
scripts/release-data-migration-check.sh
scripts/tests/test_release_data_migration_check.sh
"
  local f new_count=0
  for f in $new_files; do
    git_repo cat-file -e "HEAD:$f" 2>/dev/null && new_count=$((new_count + 1))
  done

  local tmpl_file="$WORK/r2-template.md" checklist_file="$WORK/r2-checklist.md"
  git_repo show HEAD:docs/ops/releases/_template/data-migration.md > "$tmpl_file" 2>/dev/null || true
  git_repo show HEAD:docs/ops/release-checklist.md > "$checklist_file" 2>/dev/null || true

  local sections=0 heading n
  for heading in 变更清单 数据版本与步进 数据迁移 重算 预演 回滚 验证; do
    n="$(grep -cE "^## ${heading}$" "$tmpl_file" 2>/dev/null || true)"
    [ "${n:-0}" = "1" ] && sections=$((sections + 1))
  done

  local s34=0 s40=0 s5=0
  grep -qE '^### 3\.4 ' "$checklist_file" 2>/dev/null && s34=1
  grep -qE '^### 4\.0 ' "$checklist_file" 2>/dev/null && s40=1
  grep -qE '^## 5\. ' "$checklist_file" 2>/dev/null && s5=1

  local negations
  negations="$(git_repo show HEAD:.gitignore 2>/dev/null | grep -cE '^!docs/ops/releases' || true)"
  negations="${negations:-0}"

  echo "new_files_present=$new_count/5"
  echo "template_sections=$sections/7"
  echo "checklist_s34=$s34 checklist_s40=$s40 checklist_s5=$s5"
  echo "gitignore_negations=$negations"

  verify_lib_emit "R2_NEW_FILES=$new_count" || return 1
  verify_lib_emit "R2_TEMPLATE_SECTIONS=$sections" || return 1
  verify_lib_emit "R2_CHECKLIST_S34=$s34" || return 1
  verify_lib_emit "R2_CHECKLIST_S40=$s40" || return 1
  verify_lib_emit "R2_CHECKLIST_S5=$s5" || return 1
  verify_lib_emit "R2_GITIGNORE_NEGATIONS=$negations" || return 1
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R3 — 分支自带测试套件（17 条断言）
# ---------------------------------------------------------------------------
row_r3() {
  verify_lib_provenance "$ISSUE" || return 2

  local log="$WORK/r3-test.log" rc=0 pass fail
  ( cd "$REPO_ROOT" && bash scripts/tests/test_release_data_migration_check.sh ) >"$log" 2>&1 || rc=$?
  pass="$(grep -c '^PASS:' "$log" 2>/dev/null || true)"
  fail="$(grep -c '^FAIL:' "$log" 2>/dev/null || true)"
  pass="${pass:-0}"
  fail="${fail:-0}"

  echo "test_exit=$rc pass=$pass fail=$fail"
  echo "--- tail ---"
  tail -n 5 "$log" 2>/dev/null || true

  verify_lib_emit "R3_TEST_EXIT=$rc" || return 1
  verify_lib_emit "R3_TEST_PASS_COUNT=$pass" || return 1
  verify_lib_emit "R3_TEST_FAIL_COUNT=$fail" || return 1
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R4 — 静态门禁在集成分支上的实跑
# ---------------------------------------------------------------------------
row_r4() {
  verify_lib_provenance "$ISSUE" || return 2

  local log="$WORK/r4-gate.log" rc=0 mig dml res pass=0
  ( cd "$REPO_ROOT" && bash scripts/release-data-migration-check.sh \
      --base origin/develop --head HEAD ) >"$log" 2>&1 || rc=$?

  mig="$(awk -F= '/^MIGRATION_FILES=/{print $2; exit}' "$log" 2>/dev/null)"
  dml="$(awk -F= '/^DML_FILES=/{print $2; exit}' "$log" 2>/dev/null)"
  res="$(awk '/^RESULT: /{r=$2} END{print r}' "$log" 2>/dev/null)"
  [ "$res" = "PASS" ] && pass=1
  mig="${mig:-0}"
  dml="${dml:-0}"

  echo "--- gate output ---"
  cat "$log" 2>/dev/null || true
  echo "gate_exit=$rc migration_files=$mig dml_files=$dml result=${res:-<none>}"

  verify_lib_emit "R4_GATE_EXIT=$rc" || return 1
  verify_lib_emit "R4_MIGRATION_FILES=$mig" || return 1
  verify_lib_emit "R4_DML_FILES=$dml" || return 1
  verify_lib_emit "R4_RESULT_PASS=$pass" || return 1
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R5 — Phase 1A 边界声明（设计文档特征串 + 运行时缺口反证）
# ---------------------------------------------------------------------------
row_r5() {
  verify_lib_provenance "$ISSUE" || return 2

  local doc_file="$WORK/r5-doc.md" unwired=0 warnonly=0 phasenote=0 nongoals=0
  git_repo show HEAD:docs/ops/release-data-migration.md > "$doc_file" 2>/dev/null || true
  grep -qF '尚未接入 `make release`/CI' "$doc_file" 2>/dev/null && unwired=1
  grep -qF '生产 `--warn-only` 尚未机器拒绝' "$doc_file" 2>/dev/null && warnonly=1
  grep -qF 'Phase 1A 完成 ≠ 运行时能力完成' "$doc_file" 2>/dev/null && phasenote=1
  grep -qF 'Phase 1A 不实现 `definitions/runs` DDL / `migrate-data` / PITR' "$doc_file" 2>/dev/null && nongoals=1

  local ddl_files migrate_entry
  ddl_files="$(git_repo grep -l 'data_migration_runs' -- '*.sql' 2>/dev/null | wc -l | tr -d ' ' || true)"
  migrate_entry="$(git_repo grep -l -- '--migrate-data' backend/ 2>/dev/null | wc -l | tr -d ' ' || true)"
  ddl_files="${ddl_files:-0}"
  migrate_entry="${migrate_entry:-0}"

  echo "make_release_unwired=$unwired warn_only_unrejected=$warnonly"
  echo "phase_table_note=$phasenote non_goals=$nongoals"
  echo "runtime_ddl_files=$ddl_files migrate_data_entry=$migrate_entry"

  verify_lib_emit "R5_MAKERELEASE_UNWIRED=$unwired" || return 1
  verify_lib_emit "R5_WARNONLY_UNREJECTED=$warnonly" || return 1
  verify_lib_emit "R5_PHASE_TABLE_NOTE=$phasenote" || return 1
  verify_lib_emit "R5_NONGOALS=$nongoals" || return 1
  verify_lib_emit "R5_RUNTIME_DDL_FILES=$ddl_files" || return 1
  verify_lib_emit "R5_MIGRATE_DATA_ENTRY=$migrate_entry" || return 1
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R6 — 历史保留（结构性断言：merge 边 / 祖先 / 下界）
# ---------------------------------------------------------------------------
row_r6() {
  verify_lib_provenance "$ISSUE" || return 2

  local range="origin/develop..HEAD"
  local merge_edges ancestors total gte=0
  merge_edges="$(git_repo rev-list --merges --parents "$range" 2>/dev/null \
    | awk -v tip="$FROZEN_SHA" 'NF>=3 && $3==tip {n++} END {print n+0}')"
  ancestors="$(count_ancestors)"
  total="$(git_repo rev-list --count "$range" 2>/dev/null || echo 0)"
  [ "${total:-0}" -ge 8 ] && gte=1

  echo "freeze_tip=$FROZEN_SHA"
  echo "merge_edges_with_frozen_tip=$merge_edges"
  echo "frozen_commits_as_ancestors_of_head=$ancestors"
  echo "# info: R6_TOTAL_COMMITS=$total (informational, not a contract token)"

  verify_lib_emit "R6_FREEZE_MERGE_COUNT=$merge_edges" || return 1
  verify_lib_emit "R6_ORIGIN_ANCESTOR=$ancestors" || return 1
  verify_lib_emit "R6_COUNT_GTE_MIN=$gte" || return 1
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R7 — tracker #3303 子单链接（work 时点快照，不提前勾选）
# ---------------------------------------------------------------------------
row_r7() {
  verify_lib_provenance "$ISSUE" || return 2

  local slug body_file="$WORK/r7-tracker.md" tag_line subtask=0 freeze=0 premature=0
  slug="$(repo_slug)" || return 2
  gh issue view "$TRACKER" --repo "$slug" --json body --jq .body > "$body_file" 2>/dev/null || return 2
  [ -s "$body_file" ] || { echo "ERROR:tracker-body-unreadable:#$TRACKER" >&2; return 2; }

  tag_line="$(grep -m1 -E "^- \[.\] #${ISSUE}( |\$)" "$body_file" 2>/dev/null || true)"
  [ -n "$tag_line" ] && subtask=1
  case "$tag_line" in *"$FROZEN_SHORT"*) freeze=1 ;; esac
  grep -qE "^- \[x\] #${ISSUE}( |\$)" "$body_file" 2>/dev/null && premature=1

  echo "tracker=$slug#$TRACKER"
  echo "subtask_line=$subtask freeze_sha_linked=$freeze premature_checked=$premature"
  echo "--- subtask line ---"
  printf '%s\n' "${tag_line:-<missing>}"

  verify_lib_emit "R7_SUBTASK_LINE=$subtask" || return 1
  verify_lib_emit "R7_FREEZE_SHA_LINKED=$freeze" || return 1
  verify_lib_emit "R7_PREMATURE_CHECKED=$premature" || return 1
  verify_lib_finish "$ISSUE"
}

FAILED=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 || FAILED=1 ;;
    r2) row_r2 || FAILED=1 ;;
    r3) row_r3 || FAILED=1 ;;
    r4) row_r4 || FAILED=1 ;;
    r5) row_r5 || FAILED=1 ;;
    r6) row_r6 || FAILED=1 ;;
    r7) row_r7 || FAILED=1 ;;
  esac
done
exit "$FAILED"
