#!/usr/bin/env bash
# =============================================================================
# gate-applicability.sh — Evidence Applicability v0（#3357 / V3.1 §3–§4，D5）
#
# 问题：一份证据能不能被复用？「PASS 过」不等于「这份 PASS 适用于当前 commit」。
# 三态：
#   APPLICABLE  证据 commit 是目标 commit 的祖先，且证据包的闭包未被 diff 触及，
#               selector / runner revision 一致，环境可证明等价
#   INVALID     祖先关系不成立 / diff 触及证据包闭包 / selector 或 runner 变化
#   UNKNOWN     无法证明等价（环境变化等）——**UNKNOWN 永不当作 APPLICABLE**
#
# 为什么 UNKNOWN 用 exit 3：调用方不能把它写成 `if applicable; then reuse` 的
# 布尔分支；必须显式处理"未知"（拒绝复用或人工复核）。
#
# Usage:
#   gate-applicability.sh --evidence <FILE> --target-commit <REF> [--json-out FILE]
#
# 输出：`APPLICABILITY:<STATUS>` + `APPLICABILITY_REASON:<reason>`；
#   `--json-out` 写 `gate-applicability-v0`（assessor_revision / checks{...}）。
#
# Exit: 0 APPLICABLE；1 INVALID；3 UNKNOWN；2 用法 / 基础设施错误。
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
GATE="$SCRIPT_DIR/gate.sh"
ASSESSOR_REVISION="applicability-v0"

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; }

EVIDENCE=""
TARGET=""
JSON_OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --evidence) [ $# -ge 2 ] || { echo "ERROR:--evidence requires a value" >&2; exit 2; }; EVIDENCE="$2"; shift 2 ;;
    --target-commit) [ $# -ge 2 ] || { echo "ERROR:--target-commit requires a value" >&2; exit 2; }; TARGET="$2"; shift 2 ;;
    --json-out) [ $# -ge 2 ] || { echo "ERROR:--json-out requires a value" >&2; exit 2; }; JSON_OUT="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; exit 2 ;;
  esac
done

[ -n "$EVIDENCE" ] || { echo "ERROR:--evidence is required" >&2; exit 2; }
[ -n "$TARGET" ] || { echo "ERROR:--target-commit is required" >&2; exit 2; }
[ -r "$EVIDENCE" ] || { echo "ERROR:evidence not readable: $EVIDENCE" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "ERROR:jq missing" >&2; exit 2; }
jq -e . "$EVIDENCE" >/dev/null 2>&1 || { echo "ERROR:evidence is not valid JSON: $EVIDENCE" >&2; exit 2; }

cd "$REPO_ROOT" || exit 2
TARGET_SHA="$(git rev-parse --verify "${TARGET}^{commit}" 2>/dev/null)" \
  || { echo "ERROR:target commit invalid: $TARGET" >&2; exit 2; }

EV_COMMIT="$(jq -r '.commit // ""' "$EVIDENCE")"
EV_ID="$(jq -r '.evidence_id // ""' "$EVIDENCE")"
EV_SELECTOR="$(jq -r '.selector_revision // ""' "$EVIDENCE")"
EV_RUNNER="$(jq -r '.runner_revision // ""' "$EVIDENCE")"
EV_ENV="$(jq -r '.environment_revision // ""' "$EVIDENCE")"

[ -n "$EV_COMMIT" ] || { echo "ERROR:evidence missing commit" >&2; exit 2; }

EV_SHA="$(git rev-parse --verify "${EV_COMMIT}^{commit}" 2>/dev/null)" \
  || { echo "ERROR:evidence commit not in this repo: $EV_COMMIT" >&2; exit 2; }

# --- 证据包目录（闭包） ------------------------------------------------------
# `package_dirs` 优先（gate.sh 写入的仓库相对目录）；缺失时由 import path 推导
# （`tuneloop-backend/handlers` → `backend/handlers`）。
DIRS=()
while IFS= read -r d; do
  [ -n "$d" ] || continue
  DIRS+=("$d")
done < <(jq -r '(.package_dirs // []) | .[] | select(length > 0)' "$EVIDENCE" 2>/dev/null)

if [ "${#DIRS[@]}" -eq 0 ]; then
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in
      tuneloop-backend/*) DIRS+=("backend/${p#tuneloop-backend/}") ;;
      *) DIRS+=("$p") ;;
    esac
  done < <(jq -r '(.packages // []) | .[] | select(length > 0)' "$EVIDENCE" 2>/dev/null)
fi

ANCESTOR=1
if ! git merge-base --is-ancestor "$EV_SHA" "$TARGET_SHA" 2>/dev/null; then
  ANCESTOR=0
fi

DIFF_TOUCH=0
if [ "$ANCESTOR" = "1" ]; then
  if [ "${#DIRS[@]}" -gt 0 ]; then
    CHANGED="$(git diff --name-only "$EV_SHA" "$TARGET_SHA" -- "${DIRS[@]}" 2>/dev/null | head -1)"
    [ -n "$CHANGED" ] && DIFF_TOUCH=1
  fi
fi

RUNNER_NOW="$(sha256sum "$GATE" 2>/dev/null | awk '{print substr($1,1,12)}')"
REV_MATCH=1
[ "$EV_SELECTOR" = "tia-v1" ] || REV_MATCH=0
[ "$EV_RUNNER" = "$RUNNER_NOW" ] || REV_MATCH=0

ENV_NOW="$(uname -srm 2>/dev/null || echo unknown)"
ENV_MATCH=1
[ "$EV_ENV" = "$ENV_NOW" ] || ENV_MATCH=0

STATUS="APPLICABLE"
REASON="ok"
if [ "$ANCESTOR" != "1" ]; then
  STATUS="INVALID"; REASON="commit_not_ancestor"
elif [ "$DIFF_TOUCH" = "1" ]; then
  STATUS="INVALID"; REASON="diff_touches_closure"
elif [ "$REV_MATCH" != "1" ]; then
  STATUS="INVALID"; REASON="revision_mismatch"
elif [ "$ENV_MATCH" != "1" ]; then
  STATUS="UNKNOWN"; REASON="environment_changed"
fi

printf 'APPLICABILITY:%s\n' "$STATUS"
printf 'APPLICABILITY_REASON:%s\n' "$REASON"
printf 'ASSESSOR_REVISION:%s\n' "$ASSESSOR_REVISION"

if [ -n "$JSON_OUT" ]; then
  mkdir -p "$(dirname "$JSON_OUT")" 2>/dev/null || true
  jq -n \
    --arg status "$STATUS" --arg reason "$REASON" \
    --arg assessor "$ASSESSOR_REVISION" \
    --arg evidence_id "$EV_ID" --arg evidence_commit "$EV_SHA" \
    --arg target_commit "$TARGET_SHA" \
    --argjson ancestor "$ANCESTOR" --argjson diff "$DIFF_TOUCH" \
    --argjson rev "$REV_MATCH" --argjson env "$ENV_MATCH" \
    '{
      schema_version: "gate-applicability-v0",
      assessor_revision: $assessor,
      evidence_id: $evidence_id,
      evidence_commit: $evidence_commit,
      target_commit: $target_commit,
      status: $status,
      reason: $reason,
      checks: {
        ancestor: ($ancestor == 1),
        diff_touches_closure: ($diff == 1),
        revision_match: ($rev == 1),
        environment_match: ($env == 1)
      }
    }' >"$JSON_OUT.tmp.$$" && mv "$JSON_OUT.tmp.$$" "$JSON_OUT" \
    || { echo "ERROR:applicability json write failed: $JSON_OUT" >&2; exit 2; }
fi

case "$STATUS" in
  APPLICABLE) exit 0 ;;
  INVALID) exit 1 ;;
  *) exit 3 ;;
esac
