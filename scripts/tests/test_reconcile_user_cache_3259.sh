#!/usr/bin/env bash
# #3259 证据/回归测试：对账口径按角色模型收口
#   （平台组织排除 / 层级化 allow 集合 / 关系角色大小写归一 / member 行证据）。
#
# 用法：
#   bash scripts/tests/test_reconcile_user_cache_3259.sh r1   # 平台组织 OWNER 不参与角色比对（+ 反例）
#   bash scripts/tests/test_reconcile_user_cache_3259.sh r2   # 关系角色小写 staff 归一（+ 反例）
#   bash scripts/tests/test_reconcile_user_cache_3259.sh r3   # 商户级 STAFF + 本地 repair_technician + fn 技师 → 一致
#   bash scripts/tests/test_reconcile_user_cache_3259.sh r4   # 负例：无 fn 技师 / 网点越权 / member 行证据
#   bash scripts/tests/test_reconcile_user_cache_3259.sh r5   # 文档口径静态断言
#
# 每行输出 machine-readable token；任一断言不成立即打印期望/实际并以非 0 退出。
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3259
TOOL="scripts/reconcile-user-cache.sh"
FIXTURE_DIR="scripts/fixtures/reconcile-$ISSUE"
DOC="docs/ops/user-cache-reconcile.md"
ROW="${1:-}"

PLATFORM_ORG="99999999-9999-9999-9999-999999999999"
MERCHANT_ORG="11111111-1111-1111-1111-111111111111"
SITE_ORG="22222222-2222-2222-2222-222222222222"

# ---------------------------------------------------------------- provenance
HEAD_SHA="$(git rev-parse HEAD)"
FIX_REF="${FIX_COMMIT:-$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)}"
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}" 2>/dev/null || git rev-parse HEAD)"
if ! git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null; then
  echo "FATAL: FIX_COMMIT is not an ancestor of HEAD" >&2
  exit 3
fi
FIX_SHORT="$(git rev-parse --short=12 "$FIX_SHA")"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp')" ]; then
  DIRTY=true
fi
echo "# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
echo "GENERATED_AT_HEAD=$HEAD_SHA"

# ------------------------------------------------------------------- helpers
TMP="$(mktemp -d "${TMPDIR:-$REPO/tmp}/reconcile-$ISSUE.XXXXXX")" || exit 2
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

FAILED=0
expect() { # name expected actual
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '%s=%s\n' "$name" "$actual"
  else
    printf '%s=MISMATCH(expected=%s actual=%s)\n' "$name" "$expected" "$actual"
    FAILED=1
  fi
}

token_of() { # file name -> value (last occurrence)
  local file="$1" name="$2"
  grep -E "^${name}=" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2-
}

run_tool() { # outfile args...
  local out="$1"; shift
  bash "$TOOL" "$@" > "$out" 2>&1
  printf '%s' "$?"
}

run_tool_at() { # tool_path outfile args...
  # 缺陷注入副本用：同一 fixture、同一参数，只换被测工具文件。
  local tool="$1" out="$2"; shift 2
  bash "$tool" "$@" > "$out" 2>&1
  printf '%s' "$?"
}

row_categories() { # json_file iam_sub -> space separated categories
  local file="$1" sub="$2"
  jq -r --arg s "$sub" '[.rows[] | select(.iam_sub == $s) | .category] | join(" ")' "$file" 2>/dev/null
}

flag_reason() { # json_file iam_sub -> "" when not flagged
  row_categories "$1" "$2"
}

subset() { # out_iam out_local iam_sub...
  # 只保留给定 iam_sub 的行（两侧都过滤，避免未配对本地行被算成 ORPHAN_LOCAL）。
  local oi="$1" ol="$2"; shift 2
  local pat="" s
  for s in "$@"; do pat="${pat}${pat:+|}^${s}[[:space:]]"; done
  awk -F'\t' -v OFS='\t' -v pat="$pat" '$0 ~ pat { print }' "$FIXTURE_DIR/iam.tsv" > "$oi"
  awk -F'\t' -v OFS='\t' -v pat="$pat" '$0 ~ pat { print }' "$FIXTURE_DIR/local.tsv" > "$ol"
}

run_subset() { # out_json iam_sub...
  local out="$1"; shift
  local oi oi_local
  oi="$TMP/sub-iam.tsv"
  oi_local="$TMP/sub-local.tsv"
  subset "$oi" "$oi_local" "$@"
  run_tool "$out" --iam-fixture "$oi" --local-fixture "$oi_local" --json --limit 0
}

finish() { # mode
  if [ "$FAILED" = "0" ]; then
    echo "TEST_EXIT=0"
    echo "RESULT: PASS"
    exit 0
  fi
  echo "TEST_EXIT=1"
  echo "RESULT: FAIL"
  exit 1
}

case "$ROW" in
r1)
  # 平台组织（is_primary=1）上的 OWNER 是平台管理员：本地 namespace_admin 不得报 ROLE_MISMATCH。
  # 只取该用户 → ROLE_MISMATCH / ROLE_UNVERIFIED 是这一行的字面结果。
  OUT="$TMP/r1.json"
  RC="$(run_subset "$OUT" u-platform-owner)"
  expect TOOL_EXIT 0 "$RC"
  expect PLATFORM_ADMIN 1 "$(jq -r '.tokens.PLATFORM_ADMIN // ""' "$OUT")"
  expect ROLE_MISMATCH 0 "$(jq -r '.tokens.ROLE_MISMATCH // ""' "$OUT")"
  expect ROLE_UNVERIFIED 0 "$(jq -r '.tokens.ROLE_UNVERIFIED // ""' "$OUT")"
  expect DETAIL_ROWS 0 "$(jq -r '.rows | length' "$OUT")"
  PLATFORM_EXCLUDED=0
  if [ "$(jq -r '.tokens.PLATFORM_ADMIN // "0"' "$OUT")" = "1" ] && \
     [ "$(jq -r '.tokens.ROLE_MISMATCH // "0"' "$OUT")" = "0" ] && \
     [ "$(jq -r '.rows | length' "$OUT")" = "0" ]; then
    PLATFORM_EXCLUDED=1
  fi
  expect PLATFORM_EXCLUDED 1 "$PLATFORM_EXCLUDED"

  # 反例：把该组织第 7 列 is_primary 去掉（=0）→ 它退化为商户根，OWNER 只允许 merchant_admin，
  # 本地 namespace_admin 必须报 ROLE_MISMATCH（证明放行来自 is_primary 判定而非无条件跳过）。
  NEG_IAM="$TMP/iam-no-primary.tsv"
  awk -F'\t' -v OFS='\t' '/^u-platform-owner\t/ { $7 = 0 } { print }' "$TMP/sub-iam.tsv" > "$NEG_IAM"
  NEG_OUT="$TMP/r1-neg.json"
  NEG_RC="$(run_tool "$NEG_OUT" --iam-fixture "$NEG_IAM" --local-fixture "$TMP/sub-local.tsv" --json --limit 0)"
  expect NEG_TOOL_EXIT 0 "$NEG_RC"
  expect NEG_PLATFORM_ADMIN 0 "$(jq -r '.tokens.PLATFORM_ADMIN // ""' "$NEG_OUT")"
  expect NEG_ROLE_MISMATCH 1 "$(jq -r '.tokens.ROLE_MISMATCH // ""' "$NEG_OUT")"
  NEG_PLATFORM_MISMATCH=0
  [ "$(flag_reason "$NEG_OUT" u-platform-owner)" = "ROLE_MISMATCH" ] && NEG_PLATFORM_MISMATCH=1
  expect NEG_PLATFORM_MISMATCH 1 "$NEG_PLATFORM_MISMATCH"

  # 反例 2（D-1/D4 授权范围）：平台组织排除**只授权 OWNER/ADMIN**。平台组织上的 `STAFF`
  # 属于可疑数据，必须可见（ROLE_UNVERIFIED + 明细行），不得静默计入 PLATFORM_ADMIN。
  STAFF_OUT="$TMP/r1-platform-staff.json"
  STAFF_RC="$(run_subset "$STAFF_OUT" u-platform-staff)"
  expect PLATFORM_STAFF_TOOL_EXIT 0 "$STAFF_RC"
  expect PLATFORM_STAFF_COUNTED 0 "$(jq -r '.tokens.PLATFORM_ADMIN // ""' "$STAFF_OUT")"
  expect PLATFORM_STAFF_UNVERIFIED 1 "$(jq -r '.tokens.ROLE_UNVERIFIED // ""' "$STAFF_OUT")"
  PLATFORM_STAFF_VISIBLE=0
  if [ "$(flag_reason "$STAFF_OUT" u-platform-staff)" = "ROLE_UNVERIFIED" ] && \
     [ "$(jq -r '.tokens.ROLE_MISMATCH // "0"' "$STAFF_OUT")" = "0" ] && \
     [ "$(jq -r '.rows | length' "$STAFF_OUT")" = "1" ] && \
     jq -r '.rows[] | select(.iam_sub == "u-platform-staff") | .iam' "$STAFF_OUT" | grep -q 'level=platform'; then
    PLATFORM_STAFF_VISIBLE=1
  fi
  expect PLATFORM_STAFF_VISIBLE 1 "$PLATFORM_STAFF_VISIBLE"
  finish r1
  ;;

r2)
  # 关系角色 `staff`（小写）必须归一为 STAFF 后判定，不得落 ROLE_UNVERIFIED。
  #
  # 判别行：`u-lower-staff-nofn`（小写 `staff` + **无** functional_roles）。带 fn 的同名行
  # 会被 #2747 的 fn 并集救回，删掉归一也仍然 PASS ——回归 #3259 R1 审计 Bug 1（空转假绿）。
  # 因此一致性断言、大小写等价断言、缺陷注入红证明都以无 fn 行为准。
  OUT="$TMP/r2.json"
  RC="$(run_subset "$OUT" u-lower-staff u-lower-staff-nofn)"
  expect TOOL_EXIT 0 "$RC"
  expect ROLE_UNVERIFIED 0 "$(jq -r '.tokens.ROLE_UNVERIFIED // ""' "$OUT")"
  expect ROLE_MISMATCH 0 "$(jq -r '.tokens.ROLE_MISMATCH // ""' "$OUT")"
  expect LOWERCASE_ROW_CHECKED 1 "$([ -z "$(flag_reason "$OUT" u-lower-staff)" ] && echo 1 || echo 0)"
  expect LOWERCASE_NOFN_CHECKED 1 "$([ -z "$(flag_reason "$OUT" u-lower-staff-nofn)" ] && echo 1 || echo 0)"

  UPPER_IAM="$TMP/iam-upper.tsv"
  awk -F'\t' -v OFS='\t' '$1 == "u-lower-staff" || $1 == "u-lower-staff-nofn" { $3 = "STAFF" } { print }' \
    "$TMP/sub-iam.tsv" > "$UPPER_IAM"
  UPPER_OUT="$TMP/r2-upper.json"
  UPPER_RC="$(run_tool "$UPPER_OUT" --iam-fixture "$UPPER_IAM" --local-fixture "$TMP/sub-local.tsv" --json --limit 0)"
  expect UPPER_TOOL_EXIT 0 "$UPPER_RC"
  LOWERCASE_NORMALIZED=0
  if [ "$(jq -r '.tokens.ROLE_UNVERIFIED // "0"' "$OUT")" = "0" ] && \
     [ "$(jq -r '.tokens.ROLE_UNVERIFIED // "0"' "$UPPER_OUT")" = "0" ] && \
     [ "$(jq -S '.tokens' "$OUT")" = "$(jq -S '.tokens' "$UPPER_OUT")" ] && \
     [ "$(jq -S '.rows' "$OUT")" = "$(jq -S '.rows' "$UPPER_OUT")" ]; then
    LOWERCASE_NORMALIZED=1
  fi
  expect LOWERCASE_NORMALIZED 1 "$LOWERCASE_NORMALIZED"

  # 红证明（缺陷注入）：删掉 `load_iam_line` 里唯一一处 `tr '[:lower:]' '[:upper:]'`，
  # 用同一 fixture 重跑 → 无 fn 的小写行必须落 ROLE_UNVERIFIED（明细里 iam_role=staff）。
  # 缺少这一步时 R2 无法自证「归一是必要的」，只能证明「两份输出相同」。
  DEFECT_COPY=0
  NORM_HITS="$(grep -cF "tr '[:lower:]' '[:upper:]'" "$TOOL" 2>/dev/null || true)"
  NORM_LINE="$(grep -nF "tr '[:lower:]' '[:upper:]'" "$TOOL" 2>/dev/null | head -n 1 | cut -d: -f1)"
  if [ "$NORM_HITS" = "1" ] && [ -n "$NORM_LINE" ]; then
    DEFECT="$TMP/reconcile-no-normalize.sh"
    sed "${NORM_LINE}s/.*/  : # ToUpper removed (red proof: case normalization disabled)/" "$TOOL" > "$DEFECT"
    if ! cmp -s "$TOOL" "$DEFECT"; then
      DEF_OUT="$TMP/r2-defect.json"
      DEF_RC="$(run_tool_at "$DEFECT" "$DEF_OUT" --iam-fixture "$TMP/sub-iam.tsv" --local-fixture "$TMP/sub-local.tsv" --json --limit 0)"
      if [ "$DEF_RC" = "0" ]; then
        DEFECT_COPY=1
        expect NEG_NORMALIZE_UNVERIFIED 1 "$(jq -r '.tokens.ROLE_UNVERIFIED // ""' "$DEF_OUT")"
        expect NEG_NORMALIZE_NOFN_ROW 1 \
          "$([ "$(flag_reason "$DEF_OUT" u-lower-staff-nofn)" = "ROLE_UNVERIFIED" ] && echo 1 || echo 0)"
        expect NEG_NORMALIZE_IAM_ROLE 1 \
          "$(jq -r '.rows[] | select(.iam_sub == "u-lower-staff-nofn") | .iam' "$DEF_OUT" | grep -c 'iam_role=staff')"
      fi
    fi
  fi
  expect DEFECT_COPY 1 "$DEFECT_COPY"

  # 反例：同一小写 `staff` 关系，本地写成 site_admin → 必须报 ROLE_MISMATCH
  # （证明归一后真的进入集合比对，而不是被整行跳过）。
  NEG_LOCAL="$TMP/local-lower-neg.tsv"
  awk -F'\t' -v OFS='\t' '/^u-lower-staff\t/ { $5 = "site_admin" } { print }' "$TMP/sub-local.tsv" > "$NEG_LOCAL"
  NEG_OUT="$TMP/r2-neg.json"
  NEG_RC="$(run_tool "$NEG_OUT" --iam-fixture "$TMP/sub-iam.tsv" --local-fixture "$NEG_LOCAL" --json --limit 0)"
  expect NEG_TOOL_EXIT 0 "$NEG_RC"
  NEG_LOWERCASE_MISMATCH=0
  [ "$(flag_reason "$NEG_OUT" u-lower-staff)" = "ROLE_MISMATCH" ] && NEG_LOWERCASE_MISMATCH=1
  expect NEG_LOWERCASE_MISMATCH 1 "$NEG_LOWERCASE_MISMATCH"
  finish r2
  ;;

r3)
  # 商户级 STAFF + 本地 repair_technician + fn 含技师 → 一致（不再误报）。
  OUT="$TMP/r3.json"
  RC="$(run_subset "$OUT" u-merchant-tech)"
  expect TOOL_EXIT 0 "$RC"
  expect ROLE_MISMATCH 0 "$(jq -r '.tokens.ROLE_MISMATCH // ""' "$OUT")"
  MERCHANT_TECH_CONSISTENT=0
  [ -z "$(flag_reason "$OUT" u-merchant-tech)" ] && MERCHANT_TECH_CONSISTENT=1
  expect MERCHANT_TECH_CONSISTENT 1 "$MERCHANT_TECH_CONSISTENT"
  # 非空证明：同一行若本地改成 site_admin 必须报差异（说明该行确实参与比对，不是被跳过）。
  NEG_LOCAL="$TMP/local-tech-neg.tsv"
  awk -F'\t' -v OFS='\t' '/^u-merchant-tech\t/ { $5 = "site_admin" } { print }' "$TMP/sub-local.tsv" > "$NEG_LOCAL"
  NEG_OUT="$TMP/r3-neg.json"
  NEG_RC="$(run_tool "$NEG_OUT" --iam-fixture "$TMP/sub-iam.tsv" --local-fixture "$NEG_LOCAL" --json --limit 0)"
  expect NEG_TOOL_EXIT 0 "$NEG_RC"
  MERCHANT_TECH_COMPARED=0
  [ "$(flag_reason "$NEG_OUT" u-merchant-tech)" = "ROLE_MISMATCH" ] && MERCHANT_TECH_COMPARED=1
  expect MERCHANT_TECH_COMPARED 1 "$MERCHANT_TECH_COMPARED"
  finish r3
  ;;

r4)
  # 负例：不得因新口径放行。
  OUT="$TMP/r4.json"
  RC="$(run_subset "$OUT" u-merchant-tech-nofn u-site-role-neg u-member-zero u-member-fn)"
  expect TOOL_EXIT 0 "$RC"

  # （a）商户级 STAFF + 本地 repair_technician 但 IAM **无**技师 fn → 仍报差异。
  NEG_TECH_MISMATCH=0
  [ "$(flag_reason "$OUT" u-merchant-tech-nofn)" = "ROLE_MISMATCH" ] && NEG_TECH_MISMATCH=1
  expect NEG_TECH_MISMATCH 1 "$NEG_TECH_MISMATCH"

  # （b）本地 site_admin 而 IAM 只有 STAFF(site_member) → 必须仍报 ROLE_MISMATCH。
  NEG_SITE_ROLE_MISMATCH=0
  [ "$(flag_reason "$OUT" u-site-role-neg)" = "ROLE_MISMATCH" ] && NEG_SITE_ROLE_MISMATCH=1
  expect NEG_SITE_ROLE_MISMATCH 1 "$NEG_SITE_ROLE_MISMATCH"

  # （c）零权限 member 行不产生角色差异。
  MEMBER_ZERO_SKIPPED=0
  if [ "$(flag_reason "$OUT" u-member-zero)" = "MEMBER_ONLY" ] && \
     [ "$(jq -r '.tokens.MEMBER_ONLY // "0"' "$OUT")" = "1" ]; then
    MEMBER_ZERO_SKIPPED=1
  fi
  expect MEMBER_ZERO_SKIPPED 1 "$MEMBER_ZERO_SKIPPED"

  # （d）带 fn 的 member 行仍参与比对：本地角色不在 fn 证据内 → ROLE_MISMATCH（不得被 member 跳过放行）。
  MEMBER_FN_MISMATCH=0
  [ "$(flag_reason "$OUT" u-member-fn)" = "ROLE_MISMATCH" ] && MEMBER_FN_MISMATCH=1
  expect MEMBER_FN_MISMATCH 1 "$MEMBER_FN_MISMATCH"

  # 计数恒等式：六类 + ROLE_UNVERIFIED + CONTEXT_AMBIGUOUS + MEMBER_ONLY = 明细行数。
  SIX=$(( $(jq -r '.tokens.TENANT_MISMATCH // 0' "$OUT") + $(jq -r '.tokens.ORG_MISMATCH // 0' "$OUT") + \
          $(jq -r '.tokens.NIL_UUID // 0' "$OUT") + $(jq -r '.tokens.MISSING_LOCAL // 0' "$OUT") + \
          $(jq -r '.tokens.ORPHAN_LOCAL // 0' "$OUT") + $(jq -r '.tokens.ROLE_MISMATCH // 0' "$OUT") ))
  SUM=$(( SIX + $(jq -r '.tokens.ROLE_UNVERIFIED // 0' "$OUT") + \
          $(jq -r '.tokens.CONTEXT_AMBIGUOUS // 0' "$OUT") + $(jq -r '.tokens.MEMBER_ONLY // 0' "$OUT") ))
  expect DETAIL_ROWS 4 "$(jq -r '.rows | length' "$OUT")"
  expect COUNT_SUM_MATCHES_ROWS "$SUM" "$(jq -r '.rows | length' "$OUT")"
  expect ROLE_MISMATCH 3 "$(jq -r '.tokens.ROLE_MISMATCH // ""' "$OUT")"
  expect MEMBER_ONLY 1 "$(jq -r '.tokens.MEMBER_ONLY // ""' "$OUT")"
  finish r4
  ;;

r5)
  # 文档口径：层级 allow 表 / 平台组织排除 / 大小写归一 / member 行 / PLATFORM_ADMIN。
  DOC_LEVEL_ALLOW=0
  if grep -qF '| `merchant`（`parent_id` 为空的根组织） | `STAFF` |' "$DOC" 2>/dev/null && \
     grep -qF '| `site`（商户下的子组织） | `STAFF` |' "$DOC" 2>/dev/null; then
    DOC_LEVEL_ALLOW=1
  fi
  expect DOC_LEVEL_ALLOW 1 "$DOC_LEVEL_ALLOW"

  DOC_PLATFORM=0
  if grep -qF 'is_primary' "$DOC" 2>/dev/null && \
     grep -qF 'PLATFORM_ADMIN' "$DOC" 2>/dev/null && \
     grep -qF '平台组织' "$DOC" 2>/dev/null; then
    DOC_PLATFORM=1
  fi
  expect DOC_PLATFORM 1 "$DOC_PLATFORM"

  DOC_CASE=0
  if grep -qF '大小写归一' "$DOC" 2>/dev/null && grep -qF 'ToUpper' "$DOC" 2>/dev/null; then
    DOC_CASE=1
  fi
  expect DOC_CASE 1 "$DOC_CASE"

  DOC_MEMBER=0
  if grep -qF 'member` 且 fn 非空' "$DOC" 2>/dev/null || grep -qF 'fn 非空' "$DOC" 2>/dev/null; then
    DOC_MEMBER=1
  fi
  expect DOC_MEMBER 1 "$DOC_MEMBER"
  finish r5
  ;;

*)
  echo "usage: bash scripts/tests/test_reconcile_user_cache_3259.sh <r1|r2|r3|r4|r5>" >&2
  exit 2
  ;;
esac
