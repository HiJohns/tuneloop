#!/usr/bin/env bash
# =============================================================================
# gate-evidence-lint.sh — Execution Evidence v1 schema + 正式性判定（#3357 / D5、D7）
#
# 两个职责，同一实现：
#   1) schema 校验：`gate-evidence-v1` 的必填键、枚举、assurance 与 level 一致性、
#      TIA 三态硬规则。任何一项不满足 → `EVIDENCE:<reason>` + exit 1。
#   2) 正式性判定（`--require-formal`）：下游（pre-ready / 批次 / 发布）只能消费
#      正式证据。`formal=false`、`decision_status` ∈ {UNVERIFIED, UNKNOWN,
#      INSUFFICIENT} 一律 `REJECT:<reason>` + exit 3。**UNKNOWN 永不通过**。
#
# 为什么必须这样：V3.1 §4 规定 `status: PASS` 只代表「本次选定测试执行通过」，
# 不代表满足质量门禁。谁把 PASS 当完成依据，谁就必须先过这个 lint。
#
# Usage:
#   gate-evidence-lint.sh --evidence <FILE>
#   gate-evidence-lint.sh --evidence <FILE> --require-formal
#
# Exit:
#   0  通过（schema 通过 / 正式证据）
#   1  schema 违规（`EVIDENCE:<reason>`）
#   2  用法错误 / 输入不可读 / jq 缺失
#   3  非正式证据被下游拒绝（`REJECT:<reason>`）
# =============================================================================
set -uo pipefail

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; }

EVIDENCE=""
REQUIRE_FORMAL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --evidence) [ $# -ge 2 ] || { echo "ERROR:--evidence requires a value" >&2; exit 2; }; EVIDENCE="$2"; shift 2 ;;
    --require-formal) REQUIRE_FORMAL=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; exit 2 ;;
  esac
done

[ -n "$EVIDENCE" ] || { echo "ERROR:--evidence is required" >&2; exit 2; }
[ -r "$EVIDENCE" ] || { echo "ERROR:evidence not readable: $EVIDENCE" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "ERROR:jq missing" >&2; exit 2; }
jq -e . "$EVIDENCE" >/dev/null 2>&1 || { echo "ERROR:evidence is not valid JSON: $EVIDENCE" >&2; exit 2; }

VIOL=0
violation() { printf 'EVIDENCE:%s\n' "$*"; VIOL=1; }

# --- 必填键（D5） -----------------------------------------------------------
REQUIRED_TOP="schema_version evidence_id commit base scope_requested scope level required_level status decision_status tia escalated escalation_reason assurance combination_assurance packages omitted unresolved_changes non_go_impacts test_selector selector_revision runner_revision environment_revision config_hash flow_contract_revision formal decision owner_override duration_sec max_rss_mb rss_source host_load1 pg_connections timestamp"
REQUIRED_TIA="status unresolved_dependencies expansion_rules coverage_claim"
REQUIRED_ASSURANCE="compile changed_packages reverse_dependencies business_integration full_regression"
REQUIRED_COMB="status covered_interfaces covered_flows"
REQUIRED_DECISION="source decision_id decision_hash required_level scope expires_at"

for k in $REQUIRED_TOP; do
  if [ "$(jq -r --arg k "$k" 'has($k) | if . then "1" else "0" end' "$EVIDENCE")" != "1" ]; then
    violation "missing_key:${k}"
  fi
done
for k in $REQUIRED_TIA; do
  if [ "$(jq -r --arg k "$k" '(.tia // {}) | has($k) | if . then "1" else "0" end' "$EVIDENCE")" != "1" ]; then
    violation "missing_key:tia.${k}"
  fi
done
for k in $REQUIRED_ASSURANCE; do
  if [ "$(jq -r --arg k "$k" '(.assurance // {}) | has($k) | if . then "1" else "0" end' "$EVIDENCE")" != "1" ]; then
    violation "missing_key:assurance.${k}"
  fi
done
for k in $REQUIRED_COMB; do
  if [ "$(jq -r --arg k "$k" '(.combination_assurance // {}) | has($k) | if . then "1" else "0" end' "$EVIDENCE")" != "1" ]; then
    violation "missing_key:combination_assurance.${k}"
  fi
done
for k in $REQUIRED_DECISION; do
  if [ "$(jq -r --arg k "$k" '(.decision // {}) | has($k) | if . then "1" else "0" end' "$EVIDENCE")" != "1" ]; then
    violation "missing_key:decision.${k}"
  fi
done

get() { jq -r --arg k "$1" '.[$k] | if type == "string" then . else tojson end' "$EVIDENCE" 2>/dev/null; }
getp() { jq -r --arg p "$1" 'getpath($p | split(".")) | if type == "string" then . else tojson end' "$EVIDENCE" 2>/dev/null; }

in_enum() { # value set...
  local v="$1"; shift
  local e
  for e in "$@"; do [ "$v" = "$e" ] && return 0; done
  return 1
}

# --- 枚举与形状 -------------------------------------------------------------
[ "$(get schema_version)" = "gate-evidence-v1" ] || violation "bad_schema_version:$(get schema_version)"

LEVEL="$(get level)"
in_enum "$LEVEL" L0 L1 L2 L3 || violation "bad_level:$LEVEL"
REQ="$(get required_level)"
in_enum "$REQ" L0 L1 L2 L3 || violation "bad_required_level:$REQ"
STATUS="$(get status)"
in_enum "$STATUS" PASS FAIL ERROR || violation "bad_status:$STATUS"
DS="$(get decision_status)"
in_enum "$DS" SATISFIED INSUFFICIENT UNKNOWN NOT_APPLICABLE UNVERIFIED || violation "bad_decision_status:$DS"
SCOPE="$(get scope)"
in_enum "$SCOPE" all changed || violation "bad_scope:$SCOPE"
SCOPE_REQ="$(get scope_requested)"
in_enum "$SCOPE_REQ" all changed || violation "bad_scope_requested:$SCOPE_REQ"
FORMAL="$(get formal)"
in_enum "$FORMAL" true false || violation "bad_formal:$FORMAL"

EID="$(get evidence_id)"
if ! printf '%s' "$EID" | grep -qE '^gate-[0-9a-f]{12}-L[0-3]-[0-9a-f]{12}$'; then
  violation "bad_evidence_id:$EID"
fi

# formal 与 decision_status 互斥：ad-hoc 只能是 UNVERIFIED；正式证据永不 UNVERIFIED
if [ "$FORMAL" = "false" ] && [ "$DS" != "UNVERIFIED" ]; then
  violation "adhoc_decision_status:${DS}"
fi
if [ "$FORMAL" = "true" ] && [ "$DS" = "UNVERIFIED" ]; then
  violation "formal_unverified"
fi

# 数组字段
for k in packages omitted unresolved_changes non_go_impacts; do
  t="$(jq -r --arg k "$k" '.[$k] | type' "$EVIDENCE")"
  [ "$t" = "array" ] || violation "not_array:${k}:${t}"
done

# --- TIA 三态硬规则（V3.1 §1.2） --------------------------------------------
TIA="$(getp tia.status)"
in_enum "$TIA" complete conservative incomplete || violation "bad_tia_status:$TIA"
CLAIM="$(getp tia.coverage_claim)"
in_enum "$CLAIM" exact over_approximation unknown || violation "bad_coverage_claim:$CLAIM"
UNRES_N="$(jq -r '(.tia.unresolved_dependencies // []) | length' "$EVIDENCE")"
EXP_N="$(jq -r '(.tia.expansion_rules // []) | length' "$EVIDENCE")"
case "$TIA" in
  incomplete)
    [ "$CLAIM" = "unknown" ] || violation "tia_claim_mismatch:incomplete:${CLAIM}" ;;
  conservative)
    [ "$CLAIM" = "over_approximation" ] || violation "tia_claim_mismatch:conservative:${CLAIM}"
    [ "$EXP_N" -ge 1 ] || violation "conservative_without_expansion_rules"
    [ "$UNRES_N" -eq 0 ] || violation "conservative_with_unresolved" ;;
  complete)
    [ "$CLAIM" = "exact" ] || violation "tia_claim_mismatch:complete:${CLAIM}"
    [ "$EXP_N" -eq 0 ] || violation "complete_with_expansion_rules"
    [ "$UNRES_N" -eq 0 ] || violation "complete_with_unresolved" ;;
esac

# --- assurance 与 level 一致性（D3 表） --------------------------------------
a() { getp "assurance.$1"; }
case "$LEVEL" in
  L0)
    for d in compile changed_packages reverse_dependencies business_integration full_regression; do
      [ "$(a "$d")" = "not_verified" ] || violation "assurance_level_mismatch:L0:${d}:$(a "$d")"
    done ;;
  L1)
    for d in compile changed_packages reverse_dependencies; do
      [ "$(a "$d")" = "verified" ] || violation "assurance_level_mismatch:L1:${d}:$(a "$d")"
    done
    for d in business_integration full_regression; do
      [ "$(a "$d")" = "not_verified" ] || violation "assurance_level_mismatch:L1:${d}:$(a "$d")"
    done ;;
  L2)
    for d in compile changed_packages reverse_dependencies business_integration; do
      [ "$(a "$d")" = "verified" ] || violation "assurance_level_mismatch:L2:${d}:$(a "$d")"
    done
    [ "$(a full_regression)" = "not_verified" ] || violation "assurance_level_mismatch:L2:full_regression:$(a full_regression)" ;;
  L3)
    for d in compile changed_packages reverse_dependencies business_integration full_regression; do
      [ "$(a "$d")" = "verified" ] || violation "assurance_level_mismatch:L3:${d}:$(a "$d")"
    done ;;
esac
for d in compile changed_packages business_integration full_regression; do
  in_enum "$(a "$d")" verified not_verified || violation "bad_assurance_value:${d}:$(a "$d")"
done
in_enum "$(a reverse_dependencies)" verified partial not_verified \
  || violation "bad_assurance_value:reverse_dependencies:$(a reverse_dependencies)"

COMB="$(getp combination_assurance.status)"
in_enum "$COMB" not_verified verified_by_L2 verified_by_L3 || violation "bad_combination_status:$COMB"
if [ "$LEVEL" != "L3" ] && [ "$COMB" != "not_verified" ]; then
  violation "combination_claims_l3_without_l3:${LEVEL}:${COMB}"
fi

# required_level 与 decision 一致（正式证据由 decision 决定 required_level）
D_REQ="$(getp decision.required_level)"
DEC_SRC="$(getp decision.source)"
if [ "$FORMAL" = "true" ] && [ "$DEC_SRC" != "owner-override" ] && [ "$D_REQ" != "null" ] && [ -n "$D_REQ" ]; then
  [ "$REQ" = "$D_REQ" ] || violation "required_level_decision_mismatch:${REQ}:${D_REQ}"
fi

# --- 观测量：整数或显式 none ------------------------------------------------
is_int() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
is_int "$(get duration_sec)" || violation "bad_duration_sec:$(get duration_sec)"
is_int "$(get max_rss_mb)" || violation "bad_max_rss_mb:$(get max_rss_mb)"
is_int "$(get host_load1)" || violation "bad_host_load1:$(get host_load1)"
in_enum "$(get rss_source)" gnu-time none || violation "bad_rss_source:$(get rss_source)"
PGC="$(get pg_connections)"
if [ "$PGC" != "none" ]; then is_int "$PGC" || violation "bad_pg_connections:$PGC"; fi

if [ "$VIOL" != "0" ]; then
  exit 1
fi

if [ "$REQUIRE_FORMAL" != "1" ]; then
  printf 'EVIDENCE: PASS\n'
  exit 0
fi

# --- 正式性判定（下游门禁） -------------------------------------------------
if [ "$FORMAL" != "true" ]; then
  printf 'REJECT:not_formal\n'
  exit 3
fi
if [ "$STATUS" = "ERROR" ] || [ "$DS" = "UNKNOWN" ]; then
  printf 'REJECT:execution_error\n'
  exit 3
fi
case "$DS" in
  UNVERIFIED) printf 'REJECT:unverified\n'; exit 3 ;;
  INSUFFICIENT)
    # V3.1 §2.3.5：Owner 豁免必须可追溯，且生成独立证据。带 owner_override 且
    # formal=true 的证据视为已获显式授权，允许越过 INSUFFICIENT（但仍拒绝 ERROR）。
    if [ "$(jq -r '.owner_override | if type == "object" then "1" else "0" end' "$EVIDENCE")" = "1" ]; then
      :
    else
      printf 'REJECT:insufficient\n'
      exit 3
    fi ;;
  NOT_APPLICABLE)
    if [ "$LEVEL" != "L0" ]; then
      printf 'REJECT:not_applicable_requires_l0\n'
      exit 3
    fi ;;
  SATISFIED) ;;
esac
printf 'EVIDENCE: PASS\n'
exit 0
