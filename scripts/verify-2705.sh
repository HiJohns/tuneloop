#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2705.sh — evidence runner for #2705
#   部署侧断网复核跟进单：静态契约证据 + 复验 runbook 契约
#
# 用法：bash scripts/verify-2705.sh <r1|r2> [r1 r2 ...]
#   r1  docs/evidence/2705/R1-static-contract.txt
#       #2700 三处断网中文兜底与 #3319 创建结果核对文案/接线未回归：
#       STATIC_NODE_EXIT / STATIC_CATCH_SITES / STATIC_CATCH_RAW /
#       STATIC_LOAD_FALLBACK / STATIC_SAVE_FALLBACK / STATIC_SUBMIT_FALLBACK /
#       STATIC_CREATED_NOTICE / STATIC_UNKNOWN_NOTICE /
#       STATIC_RECOVERY_ACTIONS / STATIC_OLD_FORM_RED
#   r2  docs/evidence/2705/R2-runbook-contract.txt
#       复验 runbook 文本契约：
#       RUNBOOK_EXISTS / RUNBOOK_REDEPLOY / RUNBOOK_PATH_LOAD / RUNBOOK_PATH_SAVE /
#       RUNBOOK_PATH_CREATE / RUNBOOK_RETRY_UNSENT / RUNBOOK_RETRY_PERSISTED /
#       RUNBOOK_ITEM2_NA / RUNBOOK_NEGATIVES / RUNBOOK_RECEIPT / RUNBOOK_CLEANUP
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/2705/<artifact>`，调用方不需要重定向。
#   * 重命令（node --test）经 ~/.config/opencode/scripts/heavy-run.sh
#     （host 锁只覆盖命令本身；VERIFY_2705_NO_LOCK=1 或 wrapper 不可执行时直跑）。
#   * Node 22 缺失 → exit 2（基础设施错误）；测量缺失一律 emit `-`（fail-closed）。
# =============================================================================
set -uo pipefail

ISSUE=2705
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-2]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|r2> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2> [r1 ...]" >&2; exit 2; }

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ "${VERIFY_2705_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY_RUN" ]; then
    "$@"
  else
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  fi
}

# Node 22（AGENTS.md 口径）；缺失 → 基础设施错误。
pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.23.4/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

WORK="$(mktemp -d "$REPO_ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <file> <TOKEN> — 从 `NAME=<int>` 行取最后一次取值；缺失一律 `-`
tok() {
  local value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

# expect <TOKEN> <value> <expected>
expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

# has_fixed <file> <literal...> — 全部字面量命中返回 0
has_fixed() {
  local file="$1"
  shift
  local s
  [ -f "$file" ] || return 1
  for s in "$@"; do
    grep -Fq -- "$s" "$file" || return 1
  done
  return 0
}

one_if() { if "$@"; then printf '1\n'; else printf '0\n'; fi; }

# ---------------------------------------------------------------------------
# r1：静态契约（既有 Node 单测 + 源码字面量断言）
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local token_file="$WORK/r1-tokens.txt" log="$WORK/r1.log"
  : > "$token_file"

  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test \
      tests/catchGuardWiring-2700.test.mjs \
      tests/createOutcome-3319.test.mjs \
      tests/createOutcomeWiring-3319.test.mjs ) > "$log" 2>&1
  local rc=$?
  printf '# --- node --test frontend-pc/tests/{catchGuardWiring-2700,createOutcome-3319,createOutcomeWiring-3319}.test.mjs (exit=%s) ---\n' "$rc"
  cat "$log"

  local failed=0
  emit STATIC_NODE_EXIT "$rc"
  expect STATIC_NODE_EXIT "$rc" 0 || failed=1

  local sites raw old_form created unknown
  sites="$(tok "$log" WIRING_SITES)"
  raw="$(tok "$log" WIRING_RAW)"
  old_form="$(tok "$token_file" WIRING_OLD_FORM_RED)"
  created="$(tok "$token_file" UNIT_CREATED_NOTICE)"
  unknown="$(tok "$token_file" UNIT_UNKNOWN_NOTICE)"

  emit STATIC_CATCH_SITES "$sites"
  expect STATIC_CATCH_SITES "$sites" 3 || failed=1
  emit STATIC_CATCH_RAW "$raw"
  expect STATIC_CATCH_RAW "$raw" 0 || failed=1
  emit STATIC_OLD_FORM_RED "$old_form"
  expect STATIC_OLD_FORM_RED "$old_form" 1 || failed=1
  printf 'UNIT_CREATED_NOTICE=%s\n' "$created"
  expect UNIT_CREATED_NOTICE "$created" 1 || failed=1
  printf 'UNIT_UNKNOWN_NOTICE=%s\n' "$unknown"
  expect UNIT_UNKNOWN_NOTICE "$unknown" 1 || failed=1

  local profile="frontend-pc/src/pages/merchant/MerchantProfile.jsx"
  local management="frontend-pc/src/pages/MerchantManagement.jsx"
  local outcome="frontend-pc/src/utils/createOutcome.js"

  local load save submit created_literal unknown_literal
  load="$(one_if has_fixed "$profile" "userFacingErrorMessage(e, '读取商户资料失败')")"
  save="$(one_if has_fixed "$profile" "userFacingErrorMessage(e, '保存失败')")"
  submit="$(one_if has_fixed "$management" "userFacingErrorMessage(error, '操作失败')")"
  created_literal="$(one_if has_fixed "$outcome" "系统内已存在同名商户，请勿重复提交；点「查看该商户」确认")"
  unknown_literal="$(one_if has_fixed "$outcome" "提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交")"

  emit STATIC_LOAD_FALLBACK "$load"
  expect STATIC_LOAD_FALLBACK "$load" 1 || failed=1
  emit STATIC_SAVE_FALLBACK "$save"
  expect STATIC_SAVE_FALLBACK "$save" 1 || failed=1
  emit STATIC_SUBMIT_FALLBACK "$submit"
  expect STATIC_SUBMIT_FALLBACK "$submit" 1 || failed=1
  emit STATIC_CREATED_NOTICE "$created_literal"
  expect STATIC_CREATED_NOTICE "$created_literal" 1 || failed=1
  emit STATIC_UNKNOWN_NOTICE "$unknown_literal"
  expect STATIC_UNKNOWN_NOTICE "$unknown_literal" 1 || failed=1

  # 恢复动作：仅当 page 带 merchant-create-outcome 容器时统计两个按钮文案（每个计 1）
  local actions=0
  if [ -f "$management" ] && grep -Fq -- 'data-testid="merchant-create-outcome"' "$management"; then
    grep -Fq -- '查看该商户' "$management" && actions=$((actions + 1))
    grep -Fq -- '刷新列表核对' "$management" && actions=$((actions + 1))
  fi
  emit STATIC_RECOVERY_ACTIONS "$actions"
  expect STATIC_RECOVERY_ACTIONS "$actions" 2 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# r2：复验 runbook 文本契约（静态断言）
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local doc="docs/ops/reverify-2705-pc-offline.md"
  local failed=0
  local exists redeploy path_load path_save path_create retry_unsent retry_persisted item2_na negatives receipt cleanup

  exists="$(one_if test -s "$doc")"
  emit RUNBOOK_EXISTS "$exists"
  expect RUNBOOK_EXISTS "$exists" 1 || failed=1

  redeploy="$(one_if has_fixed "$doc" 'preweb.cadenzayueqi.com' '/api/config' 'version' 'build' '重新部署')"
  emit RUNBOOK_REDEPLOY "$redeploy"
  expect RUNBOOK_REDEPLOY "$redeploy" 1 || failed=1

  path_load="$(one_if has_fixed "$doc" '/merchant/profile' '读取商户资料失败')"
  emit RUNBOOK_PATH_LOAD "$path_load"
  expect RUNBOOK_PATH_LOAD "$path_load" 1 || failed=1

  path_save="$(one_if has_fixed "$doc" '保存失败')"
  emit RUNBOOK_PATH_SAVE "$path_save"
  expect RUNBOOK_PATH_SAVE "$path_save" 1 || failed=1

  path_create="$(one_if has_fixed "$doc" 'merchant-create-outcome' '提交结果未知（请求中断）' '刷新列表核对')"
  emit RUNBOOK_PATH_CREATE "$path_create"
  expect RUNBOOK_PATH_CREATE "$path_create" 1 || failed=1

  retry_unsent="$(one_if has_fixed "$doc" '未送达' '恢复网络' '刷新列表核对' '重新提交（或换名新建）成功')"
  emit RUNBOOK_RETRY_UNSENT "$retry_unsent"
  expect RUNBOOK_RETRY_UNSENT "$retry_unsent" 1 || failed=1

  retry_persisted="$(one_if has_fixed "$doc" '系统内已存在同名商户' '查看该商户' '40002')"
  emit RUNBOOK_RETRY_PERSISTED "$retry_persisted"
  expect RUNBOOK_RETRY_PERSISTED "$retry_persisted" 1 || failed=1

  item2_na="$(one_if has_fixed "$doc" 'N/A' 'ERR_INTERNET_DISCONNECTED')"
  emit RUNBOOK_ITEM2_NA "$item2_na"
  expect RUNBOOK_ITEM2_NA "$item2_na" 1 || failed=1

  negatives="$(one_if has_fixed "$doc" 'Failed to fetch' 'NetworkError when attempting to fetch resource.' 'Load failed' '[object Object]')"
  emit RUNBOOK_NEGATIVES "$negatives"
  expect RUNBOOK_NEGATIVES "$negatives" 1 || failed=1

  receipt="$(one_if has_fixed "$doc" 'version' 'build' '操作时间' '截图' 'PASS' 'FAIL')"
  emit RUNBOOK_RECEIPT "$receipt"
  expect RUNBOOK_RECEIPT "$receipt" 1 || failed=1

  cleanup="$(one_if has_fixed "$doc" '清理' '2705-reverify-')"
  emit RUNBOOK_CLEANUP "$cleanup"
  expect RUNBOOK_CLEANUP "$cleanup" 1 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
# ---------------------------------------------------------------------------
artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/%s/R1-static-contract.txt\n' "$ISSUE" ;;
    r2) printf 'docs/evidence/%s/R2-runbook-contract.txt\n' "$ISSUE" ;;
  esac
}

FAILED=0
for mode in "${MODES[@]}"; do
  OUT="$(artifact_for "$mode")"
  BODY="$WORK/body-$mode.txt"

  case "$mode" in
    r1) run_r1 > "$BODY" 2>&1 ;;
    r2) run_r2 > "$BODY" 2>&1 ;;
  esac
  BODY_RC=$?
  cat "$BODY" > "$OUT"

  if [ "$BODY_RC" != "0" ]; then
    echo "MODE_FAILED=$mode rc=$BODY_RC" >&2
    verify_lib_result fail >> "$OUT"
    FAILED=1
  else
    verify_lib_finish "$ISSUE" >> "$OUT" || FAILED=1
  fi
  echo "ARTIFACT:$OUT" >&2
done

exit "$FAILED"
