#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3265.sh — 证据执行器（#3265 关系角色旧口径残留清理）
#
# 用法：bash scripts/verify-3265.sh <r1|r2|r3|r4|selfcheck>   # 产物写到 stdout
#   bash scripts/verify-3265.sh r1 > docs/evidence/3265/R1-api-md.txt 2>&1
#
#   r1  docs/evidence/3265/R1-api-md.txt        api.md 旧口径清零 + 新口径落地（含扫描器自检）
#   r2  docs/evidence/3265/R2-verify-2690.txt   复跑 scripts/verify-2690.sh r1/r2/r5（写侧 fail-closed）
#   r3  docs/evidence/3265/R3-verify-2540.txt   复跑 scripts/verify-2540.sh r1/r3/r4（激活/导入口径）
#   r4  docs/evidence/3265/R4-verify-2687.txt   复跑 scripts/verify-2687.sh r3（邀请绑定 bind=STAFF）
#   selfcheck   只验证接线（provenance + 合同对账），不触发工具链、不写产物
#
# #3046：验收 token 的唯一来源是 plan 的 `## Evidence Contract`；本脚本
# `. scripts/verify-lib.sh`，产物首行 `verify_lib_provenance`、末行
# `verify_lib_finish`（自动对账整张合同）。
#
# 产物只由 stdout 写一次：调用方负责重定向。脚本内部**不再**二次打开同一路径
# （否则内部 fd 与调用方 fd 的偏移互相覆盖，产物首行会被 finish 输出顶掉）。
#
# #3265 D3：复跑子 runner 时必须落 tmp/（`OUT_DIR` / `ARTIFACT_DIR`），
# 不得覆盖 `docs/evidence/2690|2540|2687` 的归档快照。
#
# #3265 D5：本脚本不直接调 `go`——重命令都在子 runner 内部经 heavy-run.sh
# 取 host 锁（AGENTS #2651），因此本层不再嵌套同一 scope 的锁。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=3265
SCRATCH="$ROOT/tmp/verify-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    echo "usage: bash scripts/verify-3265.sh r1|r2|r3|r4|selfcheck" >&2
    exit 2
    ;;
esac

# 本机 /tmp 是受限 tmpfs（写入 ~43MB 即 EDQUOT）：Go 临时目录一律放 home 侧缓存。
# 子 runner 用 `${TMPDIR:-…}` 读取本值，因此在这里统一覆盖，避免落到 tmpfs。
GO_TMP="$HOME/.cache/tuneloop-build-$ISSUE"
mkdir -p "$SCRATCH" "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"

# 子 runner（handlers 包测试）需要一次性测试库；端口/凭据与 #2690/#2540/#2687 一致。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

# #3125：provenance 先算到变量再输出——产物是 tracked 文件时，先截断再算会恒 dirty=true。
PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

# 接线自检：不跑重命令、不写产物（沿用 #2839/#3125 的口径）。
if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4)"
  verify_lib_finish "$ISSUE"
  exit $?
fi

emit() { verify_lib_emit "$1"; }

# tok <log> <NAME> → 该 log 里最后一条 NAME=<整数> 的值，缺失输出 "-"
tok() {
  local v
  v="$(sed -n "s/^$2=\([0-9][0-9]*\)$/\1/p" "$1" 2>/dev/null | tail -1)"
  printf '%s\n' "${v:--}"
}

# flag_pass <rc> <log> <grep-pattern> → 1 表示该子 runner 判定 PASS
flag_pass() {
  local rc="$1" log="$2" pat="$3"
  if [ "$rc" = "0" ] && grep -qE "$pat" "$log" 2>/dev/null; then printf '1\n'; else printf '0\n'; fi
}

# flag_eq <log> <exact-line> → 1 表示该行逐字出现
flag_eq() {
  if grep -qxF -- "$2" "$1" 2>/dev/null; then printf '1\n'; else printf '0\n'; fi
}

# ---------------------------------------------------------------------------
# R1：docs/spec/api/api.md 口径扫描（旧口径清零 + 新口径落地 + 扫描器自检）
# ---------------------------------------------------------------------------
scan_api_md() { # <file> → "NORMALIZE TECH WHITELIST FNROLE RESOLVE"
  local f="$1"
  local normalize tech whitelist fnrole resolve
  normalize="$(grep -c 'NormalizeIAMRelationRole' "$f" 2>/dev/null || true)"
  # 旧口径：技师自身映射（`repair_technician`→`repair_technician`）
  tech="$(grep -cE 'repair_technician`?[[:space:]]*(→|->)[[:space:]]*`?repair_technician' "$f" 2>/dev/null || true)"
  # 新口径：写侧白名单 4 值的精确串
  whitelist="$(grep -cF '`OWNER` / `ADMIN` / `STAFF` / `member`' "$f" 2>/dev/null || true)"
  # 新口径：技师身份只写 functional_roles
  fnrole="$(grep -c '技师身份只写' "$f" 2>/dev/null || true)"
  resolve="$(grep -c 'ResolveIAMRelationRole' "$f" 2>/dev/null || true)"
  printf '%s %s %s %s %s\n' "${normalize:-0}" "${tech:-0}" "${whitelist:-0}" "${fnrole:-0}" "${resolve:-0}"
}

row_r1() {
  local doc="docs/spec/api/api.md"
  local n t w f r selftest copy sn st resolve_func
  [ -f "$doc" ] || { echo "ERROR: missing $doc" >&2; return 2; }

  read -r n t w f r <<< "$(scan_api_md "$doc")"

  # 负例自检：注入两处旧口径后，扫描器必须分别命中 1 次（证明判据不是恒 0）。
  copy="$SCRATCH/api-md-selftest.md"
  cp "$doc" "$copy" || return 2
  {
    echo ""
    echo '<!-- selftest A: `repair_technician`→`repair_technician` -->'
    echo '<!-- selftest B: 无法识别回落 `STAFF`（白名单 `NormalizeIAMRelationRole`） -->'
  } >> "$copy"
  read -r sn st _ _ _ <<< "$(scan_api_md "$copy")"
  if [ "$sn" = "1" ] && [ "$st" = "1" ]; then selftest=1; else selftest=0; fi

  resolve_func="$(grep -c '^func ResolveIAMRelationRole(' backend/services/role_templates.go 2>/dev/null || true)"

  printf '%s\n' "$PROV"
  echo "# api.md 旧口径残留清零 + #3257 fail-closed 新口径落地"
  echo "# 扫描口径: NORMALIZE=含 NormalizeIAMRelationRole 的行; TECH=repair_technician→repair_technician;"
  echo "#           WHITELIST=含 4 值精确串 OWNER / ADMIN / STAFF / member 的行;"
  echo "#           FNROLE=含「技师身份只写」的行; RESOLVE=含 ResolveIAMRelationRole 的行"
  echo "# selftest: 注入 2 处旧口径样本后扫描器命中 normalize=${sn} tech=${st}（各自必须为 1）"
  emit "DOC_NORMALIZE_HITS=${n:-0}"
  emit "DOC_TECH_SELF_MAP_HITS=${t:-0}"
  emit "DOC_WHITELIST_4VALUE_LINES=${w:-0}"
  emit "DOC_TECH_FNROLE_LINES=${f:-0}"
  emit "DOC_RESOLVE_REFS=${r:-0}"
  emit "DOC_RESOLVE_FUNC=${resolve_func:-0}"
  emit "DOC_SCANNER_SELFTEST=$selftest"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R2：复跑 verify-2690.sh（r1 纯函数 / r2 写入口 / r5 写路径）
# ---------------------------------------------------------------------------
row_r2() {
  local out="$SCRATCH/2690"
  local r1log="$SCRATCH/v2690-r1.log" r2log="$SCRATCH/v2690-r2.log" r5log="$SCRATCH/v2690-r5.log"
  local rc1 rc2 rc5
  mkdir -p "$out" || return 2

  OUT_DIR="$out" bash scripts/verify-2690.sh r1 > "$r1log" 2>&1; rc1=$?
  OUT_DIR="$out" bash scripts/verify-2690.sh r2 > "$r2log" 2>&1; rc2=$?
  OUT_DIR="$out" bash scripts/verify-2690.sh r5 > "$r5log" 2>&1; rc5=$?

  printf '%s\n' "$PROV"
  echo "# 复跑 scripts/verify-2690.sh r1/r2/r5（OUT_DIR=${out#"$ROOT"/}，不覆盖 docs/evidence/2690 归档）"
  echo "# sub rc: r1=$rc1 r2=$rc2 r5=$rc5"
  echo "# r1 选择器: TestResolveIAMRelationRole_2690|TestNormalizeIAMRelationRoleRemoved_2690"
  emit "V2690_R1_PASS=$(flag_pass "$rc1" "$r1log" '^R1_RESULT=PASS')"
  emit "V2690_R1_CANON_ACCEPT=$(tok "$r1log" RESOLVE2690_CANONICAL_ACCEPT)"
  emit "V2690_R1_NONCANON_REJECT=$(tok "$r1log" RESOLVE2690_NONCANONICAL_REJECT)"
  emit "V2690_R2_PASS=$(flag_pass "$rc2" "$r2log" '^R2_RESULT=PASS')"
  emit "V2690_R2_REJECTED=$(tok "$r2log" FLIP2690_REJECTED)"
  emit "V2690_R2_HTTP_CALLS=$(tok "$r2log" FLIP2690_HTTP_CALLS)"
  emit "V2690_R5_PASS=$(flag_pass "$rc5" "$r5log" '^R5_RESULT=PASS')"
  emit "V2690_R5_RESOLVE_ENTRYPOINTS=$(tok "$r5log" RESOLVE_AT_ENTRYPOINTS)"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R3：复跑 verify-2540.sh（r1 技师映射 / r3 静态 fail-closed / r4 文档口径）
# ---------------------------------------------------------------------------
row_r3() {
  local r1log="$SCRATCH/v2540-r1.log" r3log="$SCRATCH/v2540-r3.log" r4log="$SCRATCH/v2540-r4.log"
  local rc1 rc3 rc4 tech_bind tech_tpl doc_resolve_raw doc_resolve
  mkdir -p "$SCRATCH" || return 2

  bash scripts/verify-2540.sh r1 > "$r1log" 2>&1; rc1=$?
  bash scripts/verify-2540.sh r3 > "$r3log" 2>&1; rc3=$?
  bash scripts/verify-2540.sh r4 > "$r4log" 2>&1; rc4=$?

  tech_bind="$(flag_eq "$r1log" 'TECH_BIND_ROLE=STAFF')"
  tech_tpl="$(flag_eq "$r1log" 'TECH_ROLE_TEMPLATE=repair_technician')"
  # 文档命中行数归一为 0/1（api.md 恰好 2 行命中时也必须记为 1）。
  doc_resolve_raw="$(tok "$r4log" DOC_RESOLVE)"
  if [ "$doc_resolve_raw" = "-" ] || [ "$doc_resolve_raw" = "0" ]; then doc_resolve=0; else doc_resolve=1; fi

  printf '%s\n' "$PROV"
  echo "# 复跑 scripts/verify-2540.sh r1/r3/r4（stdout 模式，不写 docs/evidence/2540 归档）"
  echo "# sub rc: r1=$rc1 r3=$rc3 r4=$rc4"
  echo "# r1 用例: TestActivateUser2540_RoleMapping（7 用例，含 repair_technician → bind=STAFF）"
  emit "V2540_R1_PASS=$(flag_pass "$rc1" "$r1log" '^R1_OK$')"
  emit "V2540_R1_TECH_BIND_STAFF=$tech_bind"
  emit "V2540_R1_TECH_TEMPLATE_REPAIR=$tech_tpl"
  emit "V2540_R3_PASS=$(flag_pass "$rc3" "$r3log" '^R3_OK$')"
  emit "V2540_R3_RESOLVE_FUNC=$(tok "$r3log" RESOLVE_WHITELIST)"
  emit "V2540_R3_NORMALIZE_FUNC=$(tok "$r3log" NORMALIZE_WHITELIST)"
  emit "V2540_R4_PASS=$(flag_pass "$rc4" "$r4log" '^R4_OK$')"
  emit "V2540_R4_DOC_RESOLVE=$doc_resolve"
  emit "V2540_R4_DOC_NORMALIZE=$(tok "$r4log" DOC_STAFF_FALLBACK)"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R4：复跑 verify-2687.sh r3（邀请绑定：技师 bind=STAFF）
# ---------------------------------------------------------------------------
row_r4() {
  local out="$SCRATCH/2687"
  local log="$SCRATCH/v2687-r3.log"
  local art="$out/R3-bind-role-normalization.txt"
  local rc
  mkdir -p "$out" || return 2

  ARTIFACT_DIR="$out" bash scripts/verify-2687.sh r3 > "$log" 2>&1; rc=$?

  # verify-2687.sh 把明细写进 `$ART`，stdout 只留 `RESULT:` / `ARTIFACT:` 行；
  # 因此 token 从 ARTIFACT_DIR 下的产物读，PASS 行从 stdout 读。
  printf '%s\n' "$PROV"
  echo "# 复跑 scripts/verify-2687.sh r3（ARTIFACT_DIR=${out#"$ROOT"/}，不覆盖 docs/evidence/2687 归档）"
  echo "# sub rc: r3=$rc"
  echo "# 用例: TestBindInvitee_NormalizesIAMRelationRole_2687（7 条邀请角色；repair_technician → STAFF）"
  emit "V2687_R3_PASS=$(flag_pass "$rc" "$log" '^RESULT: PASS$')"
  emit "V2687_R3_BIND_TECH_STAFF=$(flag_eq "$art" 'BIND_repair_technician=STAFF')"
  emit "V2687_R3_NON_WHITELIST=$(tok "$art" BIND_NON_WHITELIST)"
  emit "V2687_R3_BIND_TOTAL=$(tok "$art" BIND_TOTAL)"

  verify_lib_finish "$ISSUE"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac
