#!/usr/bin/env bash
# =============================================================================
# verify-request.sh — verification_decision 的生产者（#3357 / V3.1 §2，Decision D7）
#
# 强制路径：verify-request.sh → verification-decision-v1 JSON → gate.sh --decision
#
# 为什么需要它：Agent 有 shell 权限时可以直接跑 `gate.sh`；VaaS 若只是「建议」，
# 就不能成为执行边界。Phase 1 的诚实边界是：**没有 decision 的执行不产生正式
# 证据**（`gate.sh` 标记 `formal=false` + `decision_status=UNVERIFIED`，下游
# `gate-evidence-lint.sh --require-formal` 拒绝）。本脚本是 decision 的唯一生产者，
# Agent 不得自选正式测试集合、也不得降级。
#
# Usage:
#   verify-request.sh --scope all|changed [--base REF] [--level auto|L0|L1|L3]
#                     [--commit REF] [--ttl SEC] [--out FILE]
#
#   --scope     必填。`changed` 用 base..commit 的改动集推导等级；`all` 要求 L3。
#   --base      `changed` 的基线；缺省 `git merge-base HEAD origin/main`
#               （不可解析 → exit 2，不猜）。
#   --level     只能**抬高** required_level（`--level L3` 可以，降低不允许）。
#   --commit    默认 HEAD。
#   --ttl       decision 有效期，默认 3600 秒。
#   --out       默认 `tmp/gate-decision.json`；`-` 表示写 stdout（纯 JSON）。
#
# 输出（`--out` 为文件时）：`DECISION_ID=` / `REQUIRED_LEVEL=` / `DECISION_HASH=`
# / `DECISION_PATH=` 四行机器可读 token；`--out -` 只输出 JSON。
#
# required_level 推导（D9 + V3.1 §5）:
#   含 high_risk 或 unresolved          → L3
#   仅 docs_only                        → L0
#   仅 go_package                       → L1
#   其余（frontend_manual / ops_script）→ L3（impact 记 covered=not_verified）
#
# Exit: 0 正常；2 用法错误 / 坏输入（不可解析的 commit 或 base、空 scope、坏 ttl）。
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
IMPACT_MAP="$SCRIPT_DIR/gate-impact-map.sh"
GATE="$SCRIPT_DIR/gate.sh"

usage() { sed -n '2,44p' "$0" | sed 's/^# \{0,1\}//'; }

SCOPE=""
BASE_OPT=""
LEVEL_OPT="auto"
COMMIT_OPT="HEAD"
TTL="${OPENCODE_DECISION_TTL:-3600}"
OUT="tmp/gate-decision.json"

while [ $# -gt 0 ]; do
  case "$1" in
    --scope) [ $# -ge 2 ] || { echo "ERROR:--scope requires a value" >&2; exit 2; }; SCOPE="$2"; shift 2 ;;
    --base) [ $# -ge 2 ] || { echo "ERROR:--base requires a value" >&2; exit 2; }; BASE_OPT="$2"; shift 2 ;;
    --level) [ $# -ge 2 ] || { echo "ERROR:--level requires a value" >&2; exit 2; }; LEVEL_OPT="$2"; shift 2 ;;
    --commit) [ $# -ge 2 ] || { echo "ERROR:--commit requires a value" >&2; exit 2; }; COMMIT_OPT="$2"; shift 2 ;;
    --ttl) [ $# -ge 2 ] || { echo "ERROR:--ttl requires a value" >&2; exit 2; }; TTL="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || { echo "ERROR:--out requires a value" >&2; exit 2; }; OUT="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; exit 2 ;;
  esac
done

case "$SCOPE" in
  all|changed) ;;
  "") echo "ERROR:VERIFY_REQUEST_SCOPE_MISSING" >&2; exit 2 ;;
  *) echo "ERROR:VERIFY_REQUEST_SCOPE_INVALID scope=$SCOPE" >&2; exit 2 ;;
esac
case "$LEVEL_OPT" in
  auto|L0|L1|L2|L3) ;;
  *) echo "ERROR:VERIFY_REQUEST_LEVEL_INVALID level=$LEVEL_OPT" >&2; exit 2 ;;
esac
case "$TTL" in
  ''|*[!0-9]*) echo "ERROR:VERIFY_REQUEST_TTL_INVALID ttl=$TTL" >&2; exit 2 ;;
esac
[ "$TTL" -ge 1 ] || { echo "ERROR:VERIFY_REQUEST_TTL_INVALID ttl=$TTL" >&2; exit 2; }
[ -r "$IMPACT_MAP" ] || { echo "ERROR:VERIFY_REQUEST_IMPACT_MAP_MISSING $IMPACT_MAP" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "ERROR:VERIFY_REQUEST_JQ_MISSING" >&2; exit 2; }

cd "$REPO_ROOT" || exit 2

COMMIT="$(git rev-parse --verify "${COMMIT_OPT}^{commit}" 2>/dev/null)" \
  || { echo "ERROR:VERIFY_REQUEST_COMMIT_INVALID commit=$COMMIT_OPT" >&2; exit 2; }
COMMIT_SHORT="$(git rev-parse --short=12 "$COMMIT")"

if [ "$SCOPE" = "all" ]; then
  BASE="${BASE_OPT:-none}"
  if [ "$BASE" != "none" ]; then
    BASE="$(git rev-parse --verify "${BASE}^{commit}" 2>/dev/null)" \
      || { echo "ERROR:VERIFY_REQUEST_BASE_INVALID base=$BASE_OPT" >&2; exit 2; }
  fi
else
  if [ -n "$BASE_OPT" ]; then
    BASE="$(git rev-parse --verify "${BASE_OPT}^{commit}" 2>/dev/null)" \
      || { echo "ERROR:VERIFY_REQUEST_BASE_INVALID base=$BASE_OPT" >&2; exit 2; }
  else
    BASE="$(git merge-base "$COMMIT" origin/main 2>/dev/null)" \
      || { echo "ERROR:VERIFY_REQUEST_BASE_INVALID default_base=origin/main" >&2; exit 2; }
  fi
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-request-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# --- 改动集（已跟踪 diff + 未跟踪但未被忽略；未跟踪必须并进来） -------------
: >"$WORK/changed.txt"
if [ "$SCOPE" = "changed" ]; then
  git diff --name-only "$BASE" -- . >>"$WORK/changed.txt" 2>/dev/null || true
  git ls-files -o --exclude-standard >>"$WORK/changed.txt" 2>/dev/null || true
  # 与 gate.sh `collect_changed_paths` 同口径：gate 自身产物（默认日志/分片目录/
  # 自测目录）不是改动，否则 decision 的 changed_files_hash 会与执行侧不一致。
  awk '
    /^tmp\/(gate-[0-9]|gate-shards-|selftest-)/ { next }
    { print }
  ' "$WORK/changed.txt" >"$WORK/changed.clean" 2>/dev/null || true
  mv "$WORK/changed.clean" "$WORK/changed.txt"
  LC_ALL=C sort -u "$WORK/changed.txt" -o "$WORK/changed.txt"
  # 去掉空行
  grep -v '^[[:space:]]*$' "$WORK/changed.txt" >"$WORK/changed.clean" 2>/dev/null || true
  mv "$WORK/changed.clean" "$WORK/changed.txt"
fi

CHANGED_COUNT="$(wc -l <"$WORK/changed.txt" | tr -d ' ')"
CHANGED_HASH="$(sha256sum "$WORK/changed.txt" | awk '{print $1}')"

# --- 逐路径分类（唯一分类器） ------------------------------------------------
: >"$WORK/mapped.tsv"
if [ "$CHANGED_COUNT" -gt 0 ]; then
  bash "$IMPACT_MAP" --file "$WORK/changed.txt" >"$WORK/mapped.tsv" 2>"$WORK/map.err" \
    || { cat "$WORK/map.err" >&2; echo "ERROR:VERIFY_REQUEST_IMPACT_MAP_FAILED" >&2; exit 2; }
fi
MAPPED_COUNT="$(wc -l <"$WORK/mapped.tsv" | tr -d ' ')"
if [ "$MAPPED_COUNT" -ne "$CHANGED_COUNT" ]; then
  echo "ERROR:VERIFY_REQUEST_IMPACT_MAP_INCOMPLETE changed=${CHANGED_COUNT} mapped=${MAPPED_COUNT}" >&2
  exit 2
fi

# --- 等级推导 ---------------------------------------------------------------
HAS_HIGH=0; HAS_UNRESOLVED=0; HAS_NONGO_SAFE=0; GO_ONLY=1; DOCS_ONLY=1
while IFS=$'\t' read -r _p cat _act; do
  [ -n "${cat:-}" ] || continue
  case "$cat" in
    go_package) DOCS_ONLY=0 ;;
    docs_only) GO_ONLY=0 ;;
    high_risk) HAS_HIGH=1; GO_ONLY=0; DOCS_ONLY=0 ;;
    unresolved) HAS_UNRESOLVED=1; GO_ONLY=0; DOCS_ONLY=0; HAS_NONGO_SAFE=1 ;;
    *) GO_ONLY=0; DOCS_ONLY=0; HAS_NONGO_SAFE=1 ;;
  esac
done <"$WORK/mapped.tsv"

if [ "$CHANGED_COUNT" -eq 0 ]; then
  DERIVED="L0"
elif [ "$HAS_HIGH" = "1" ] || [ "$HAS_UNRESOLVED" = "1" ]; then
  DERIVED="L3"
elif [ "$DOCS_ONLY" = "1" ]; then
  DERIVED="L0"
elif [ "$GO_ONLY" = "1" ]; then
  DERIVED="L1"
else
  DERIVED="L3"
fi
[ "$SCOPE" = "all" ] && DERIVED="L3"

rank() { case "${1:-}" in L0) echo 0 ;; L1) echo 1 ;; L2) echo 2 ;; L3) echo 3 ;; *) echo 99 ;; esac; }
REQUIRED="$DERIVED"
if [ "$LEVEL_OPT" != "auto" ] && [ "$(rank "$LEVEL_OPT")" -gt "$(rank "$REQUIRED")" ]; then
  REQUIRED="$LEVEL_OPT"
fi

# --- 非 Go impact / unresolved ----------------------------------------------
jq -n --argjson list "$(jq -R -s 'split("\n") | map(select(length > 0))' "$WORK/mapped.tsv")" \
  '$list | map(split("\t") | {path: .[0], category: .[1], action: .[2]})' \
  >"$WORK/mapped.json" 2>"$WORK/jq.err" \
  || { cat "$WORK/jq.err" >&2; echo "ERROR:VERIFY_REQUEST_IMPACT_JSON_FAILED" >&2; exit 2; }

NON_GO_JSON="$(jq -c '[ .[] | select(.category != "go_package")
  | {path, category, action,
     covered: (if .category == "docs_only" then "n/a" else "not_verified" end)} ]' "$WORK/mapped.json")"
UNRESOLVED_JSON="$(jq -c '[ .[] | select(.category == "unresolved") | .path ]' "$WORK/mapped.json")"

RUNNER_REVISION="$(sha256sum "$GATE" 2>/dev/null | awk '{print substr($1,1,12)}')"
[ -n "$RUNNER_REVISION" ] || RUNNER_REVISION="none"

NOW_EPOCH="$(date -u +%s)"
CREATED_AT="$(date -u -d "@$NOW_EPOCH" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
  || date -u -r "$NOW_EPOCH" +%Y-%m-%dT%H:%M:%SZ)"
EXPIRES_AT="$(date -u -d "@$((NOW_EPOCH + TTL))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
  || date -u -r "$((NOW_EPOCH + TTL))" +%Y-%m-%dT%H:%M:%SZ)"

DECISION_ID="decision-${COMMIT_SHORT}-${REQUIRED}-$(printf '%s' "$CHANGED_HASH" | cut -c1-12)"

jq -n \
  --arg commit "$COMMIT" --arg base "$BASE" --arg scope "$SCOPE" \
  --arg required_level "$REQUIRED" --arg changed_files_hash "$CHANGED_HASH" \
  --arg runner_revision "$RUNNER_REVISION" \
  --arg created_at "$CREATED_AT" --arg expires_at "$EXPIRES_AT" \
  --arg changed_files "$CHANGED_COUNT" --arg decision_id "$DECISION_ID" \
  --argjson non_go "$NON_GO_JSON" --argjson unresolved "$UNRESOLVED_JSON" \
  '{
    schema_version: "verification-decision-v1",
    decision_id: $decision_id,
    commit: $commit,
    base: $base,
    scope: $scope,
    required_level: $required_level,
    selector_revision: "tia-v1",
    runner_revision: $runner_revision,
    changed_files: ($changed_files | tonumber),
    changed_files_hash: $changed_files_hash,
    non_go_impacts: $non_go,
    unresolved_changes: $unresolved,
    created_at: $created_at,
    expires_at: $expires_at
  }' >"$WORK/stage.json" || { echo "ERROR:VERIFY_REQUEST_JSON_FAILED" >&2; exit 2; }

DECISION_HASH="$(jq -S -c 'del(.decision_hash)' "$WORK/stage.json" \
  | sha256sum | awk '{print $1}')"

jq --arg h "$DECISION_HASH" \
  '.decision_hash = $h' "$WORK/stage.json" >"$WORK/decision.json" \
  || { echo "ERROR:VERIFY_REQUEST_JSON_FAILED" >&2; exit 2; }

if [ "$OUT" = "-" ]; then
  jq -S '.' "$WORK/decision.json"
  exit 0
fi

mkdir -p "$(dirname "$OUT")" 2>/dev/null || true
cp "$WORK/decision.json" "$OUT.tmp.$$" && mv "$OUT.tmp.$$" "$OUT" \
  || { echo "ERROR:VERIFY_REQUEST_WRITE_FAILED out=$OUT" >&2; exit 2; }

printf 'DECISION_ID=%s\n' "$DECISION_ID"
printf 'REQUIRED_LEVEL=%s\n' "$REQUIRED"
printf 'DECISION_HASH=%s\n' "$DECISION_HASH"
printf 'DECISION_PATH=%s\n' "$OUT"
exit 0
