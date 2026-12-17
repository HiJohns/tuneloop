#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3568.sh — evidence runner for #3568
#   Inventory monitoring restricted to merchant_admin / site_admin; warehouse
#   workbench retained for site_member; site_member permission drift fixed.
#
# Usage: bash scripts/verify-3568.sh <r1|r2|r3|r4|r5|r6>
#   r1 docs/evidence/3568/R1-role-templates.txt
#   r2 docs/evidence/3568/R2-backend-inventory-guards.txt
#   r3 docs/evidence/3568/R3-frontend-gate.txt
#   r4 docs/evidence/3568/R4-pc-wiring-build.txt
#   r5 docs/evidence/3568/R5-migration-script.txt
#   r6 docs/evidence/3568/R6-docs-regression.txt
#
# Contract tokens live only in docs/evidence/3568/plan.md; this runner appends
# verify_lib_provenance first line and verify_lib_finish tail.
# =============================================================================
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/verify-lib.sh"
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6>" >&2; exit 2 ;;
esac

REPO="$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repo" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3568
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-3568}"
export GOTMPDIR="${GOTMPDIR:-$HOME/.cache/gobuild-3568}"
export GOCACHE="${GOCACHE:-$HOME/.cache/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --dir "$LOCK_DIR" --scope host --timeout 3600 -- "$@"
  else
    "$@"
  fi
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-$MODE.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
LOG="$WORK/artifact.log"
: > "$LOG"
RC=0

note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }

tok_from() { # file name
  local file="$1" name="$2"
  grep -hoE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2
}

emit_file_token() { # file name
  local file="$1" name="$2" val
  val="$(tok_from "$file" "$name")"
  note "${name}=${val:-0}"
}

expect_token() { # name want
  local name="$1" want="$2" got
  got="$(grep -E "^${name}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${name}=${got:-<missing>} (want $want)"
  fi
}

finish() { # artifact file name
  local name="$1"
  local art="$OUT_DIR/$name" prov line lib_rc=0
  prov="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }
  { printf '%s\n' "$prov"; printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"; cat "$LOG"; } > "$art"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" | tee -a "$art"
    lib_rc=${PIPESTATUS[0]}
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
    verify_lib_result fail | tee -a "$art"
    lib_rc=1
  fi
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    echo "RESULT: FAIL ($MODE rc=$RC lib=$lib_rc)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

case "$MODE" in
r1)
  NAME="R1-role-templates.txt"
  GO_LOG="$WORK/r1-go.log"
  ( cd "$REPO/backend" && heavy go test ./services -run '^TestRoleTemplates3568$' -count=1 -v -timeout 10m ) > "$GO_LOG" 2>&1
  T=$?
  if ! gtg_require_ran "$GO_LOG" "r1" >> "$LOG"; then RC=1; fi
  for key in SITE_MEMBER_HAS_DELETE MERCHANT_STAFF_HAS_DELETE SITE_MEMBER_KEEPS_CREATE SITE_MEMBER_KEEPS_READ SITE_MEMBER_KEEPS_UPDATE SITE_MEMBER_KEEPS_MAINTAIN SITE_MEMBER_NO_PRICE SITE_ADMIN_HAS_DELETE MERCHANT_ADMIN_HAS_DELETE; do
    emit_file_token "$GO_LOG" "$key"
  done
  note "ROLE_TEMPLATE_TESTS_EXIT=$T"
  [ "$T" = "0" ] || fail "role template test exit=$T"
  expect_token SITE_MEMBER_HAS_DELETE 0
  expect_token MERCHANT_STAFF_HAS_DELETE 0
  expect_token SITE_MEMBER_KEEPS_CREATE 1
  expect_token SITE_MEMBER_KEEPS_READ 1
  expect_token SITE_MEMBER_KEEPS_UPDATE 1
  expect_token SITE_MEMBER_KEEPS_MAINTAIN 1
  expect_token SITE_MEMBER_NO_PRICE 1
  expect_token SITE_ADMIN_HAS_DELETE 1
  expect_token MERCHANT_ADMIN_HAS_DELETE 1
  expect_token ROLE_TEMPLATE_TESTS_EXIT 0
  finish "$NAME"
  ;;
r2)
  NAME="R2-backend-inventory-guards.txt"
  H_LOG="$WORK/r2-handlers.log"
  R_LOG="$WORK/r2-routes.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestInventoryAccess3568$' -count=1 -v -timeout 15m ) > "$H_LOG" 2>&1
  TH=$?
  if ! gtg_require_ran "$H_LOG" "r2-handlers" >> "$LOG"; then RC=1; fi
  ( cd "$REPO/backend" && heavy go test . -run '^TestInventoryRoutes3568$' -count=1 -v -timeout 10m ) > "$R_LOG" 2>&1
  TR=$?
  if ! gtg_require_ran "$R_LOG" "r2-routes" >> "$LOG"; then RC=1; fi
  for key in STAFF_LIST_PRICE_FIELDS_ABSENT STAFF_LIST_NONPRICE_FIELDS_PRESENT ADMIN_LIST_PRICE_FIELDS_PRESENT STAFF_DETAIL_PRICE_FIELDS_ABSENT ADMIN_DETAIL_PRICE_FIELDS_PRESENT STAFF_PRICE_WRITE_REJECTED ADMIN_PRICE_WRITE_ALLOWED STAFF_EXPORT_PRICE_TRIMMED ADMIN_EXPORT_PRICE_KEPT STAFF_STALE_DELETE_BIT_INERT; do
    emit_file_token "$H_LOG" "$key"
  done
  for key in ROUTE_MANAGER_GUARDS_PRESENT ROUTE_WAREHOUSE_UNCHANGED; do
    emit_file_token "$R_LOG" "$key"
  done
  note "INVENTORY_HANDLER_TESTS_EXIT=$TH"
  note "INVENTORY_ROUTE_TESTS_EXIT=$TR"
  [ "$TH" = "0" ] || fail "handler tests exit=$TH"
  [ "$TR" = "0" ] || fail "route tests exit=$TR"
  expect_token STAFF_LIST_PRICE_FIELDS_ABSENT 1
  expect_token STAFF_LIST_NONPRICE_FIELDS_PRESENT 1
  expect_token ADMIN_LIST_PRICE_FIELDS_PRESENT 1
  expect_token STAFF_DETAIL_PRICE_FIELDS_ABSENT 1
  expect_token ADMIN_DETAIL_PRICE_FIELDS_PRESENT 1
  expect_token STAFF_PRICE_WRITE_REJECTED 1
  expect_token ADMIN_PRICE_WRITE_ALLOWED 1
  expect_token STAFF_EXPORT_PRICE_TRIMMED 1
  expect_token ADMIN_EXPORT_PRICE_KEPT 1
  expect_token STAFF_STALE_DELETE_BIT_INERT 1
  expect_token ROUTE_MANAGER_GUARDS_PRESENT 1
  expect_token ROUTE_WAREHOUSE_UNCHANGED 1
  expect_token INVENTORY_HANDLER_TESTS_EXIT 0
  expect_token INVENTORY_ROUTE_TESTS_EXIT 0
  finish "$NAME"
  ;;
r3)
  NAME="R3-frontend-gate.txt"
  N_LOG="$WORK/r3-node.log"
  ( cd "$REPO/frontend-pc" && heavy node --test --test-reporter=tap tests/inventoryAccessGate-3568.test.mjs ) > "$N_LOG" 2>&1
  T=$?
  note "NODE_TEST_EXIT=$T"
  [ "$T" = "0" ] || fail "node test exit=$T"
  for key in ROLE_WHITELIST_SIZE ROLE_WHITELIST_HAS_MERCHANT_ADMIN ROLE_WHITELIST_HAS_SITE_ADMIN MENU_SITE_MEMBER_HIDDEN MENU_MERCHANT_ADMIN_VISIBLE MENU_SITE_ADMIN_VISIBLE MENU_REPAIR_TECH_HIDDEN MENU_MERCHANT_STAFF_HIDDEN MENU_CUSTOMER_HIDDEN WAREHOUSE_SITE_MEMBER_VISIBLE WAREHOUSE_SITE_ADMIN_VISIBLE STOCK_MENU_SHARED_CONSTANT STOCK_ROUTE_GATED STOCK_LEGACY_ROUTE_GATED WAREHOUSE_MENU_ROUTE_UNCHANGED; do
    emit_file_token "$N_LOG" "$key"
  done
  expect_token ROLE_WHITELIST_SIZE 2
  expect_token ROLE_WHITELIST_HAS_MERCHANT_ADMIN 1
  expect_token ROLE_WHITELIST_HAS_SITE_ADMIN 1
  expect_token MENU_SITE_MEMBER_HIDDEN 1
  expect_token MENU_MERCHANT_ADMIN_VISIBLE 1
  expect_token MENU_SITE_ADMIN_VISIBLE 1
  expect_token MENU_REPAIR_TECH_HIDDEN 1
  expect_token MENU_MERCHANT_STAFF_HIDDEN 1
  expect_token MENU_CUSTOMER_HIDDEN 1
  expect_token WAREHOUSE_SITE_MEMBER_VISIBLE 1
  expect_token WAREHOUSE_SITE_ADMIN_VISIBLE 1
  expect_token STOCK_MENU_SHARED_CONSTANT 1
  expect_token STOCK_ROUTE_GATED 1
  expect_token STOCK_LEGACY_ROUTE_GATED 1
  expect_token WAREHOUSE_MENU_ROUTE_UNCHANGED 1
  expect_token NODE_TEST_EXIT 0
  finish "$NAME"
  ;;
r4)
  NAME="R4-pc-wiring-build.txt"
  STOCK="frontend-pc/src/pages/InstrumentStock.jsx"
  LIST="frontend-pc/src/pages/admin/instrument/List.jsx"
  DETAIL="frontend-pc/src/pages/admin/instrument/Detail.jsx"
  FORM="frontend-pc/src/pages/admin/instrument/Form.jsx"
  flag=0
  v=0; grep -Fq 'isInventoryManagerRole(businessRole)' "$STOCK" && grep -Fq 'const isManagerLike = isInventoryManagerRole(businessRole)' "$STOCK" && v=1; note "STOCK_USES_INVENTORY_PREDICATE=$v"
  v=0; ! grep -Fq "hasCusPerm('instrument:delete')" "$STOCK" && ! grep -Fq 'hasCusPerm' "$STOCK" && v=1; note "STOCK_NO_DELETE_CUSPERM_PROXY=$v"
  v=0; grep -Fq '...(isManagerLike ? [' "$STOCK" && grep -Fq 'buildStockExportParams({ filters, isManagerLike })' "$STOCK" && v=1; note "STOCK_HIDES_NON_MANAGER_ACTIONS=$v"
  v=0; grep -Fq 'if (id && isInventoryManager)' "$DETAIL" && grep -Fq 'pricingApi.getInstrumentPricingV2(id)' "$DETAIL" && v=1; note "DETAIL_SKIPS_PRICING_FOR_STAFF=$v"
  v=0; grep -Fq "isInventoryManager || !['daily_rate', 'overdue_daily_fee', 'deposit', 'deposit_reduced', 'total_price'].includes(item.key)" "$DETAIL" && v=1; note "DETAIL_HIDES_PRICE_SUMMARY_FOR_STAFF=$v"
  v=0; grep -Fq '...(isInventoryManager ? [{' "$DETAIL" && grep -Fq "label: '价格策略'" "$DETAIL" && v=1; note "DETAIL_HIDES_PRICE_TAB_FOR_STAFF=$v"
  v=0; grep -Fq '{isInventoryManager && (' "$DETAIL" && grep -Fq 'onConfirm={handleDelete}' "$DETAIL" && v=1; note "DETAIL_HIDES_DELETE_FOR_STAFF=$v"
  v=0; grep -Fq 'setHasPricePerm(isInventoryManagerRole(readCachedBusinessRole()))' "$FORM" && grep -Fq '{hasPricePerm && (' "$FORM" && v=1; note "FORM_PRICING_MANAGER_ONLY=$v"
  v=0
  form_cond_line="$(grep -n 'if (isInventoryManagerRole(readCachedBusinessRole()))' "$FORM" | head -1 | cut -d: -f1)"
  price_key_line="$(grep -n 'base_daily_rate: values.base_daily_rate' "$FORM" | head -1 | cut -d: -f1)"
  if [ -n "$form_cond_line" ] && [ -n "$price_key_line" ] && [ "$price_key_line" -gt "$form_cond_line" ]; then v=1; fi
  note "FORM_OMITS_PRICE_FIELDS_FOR_STAFF=$v"
  v=0; grep -Fq 'const isInventoryManager = isInventoryManagerRole(businessRole)' "$LIST" && [ "$(grep -c -F '{isInventoryManager && (' "$LIST")" -ge 2 ] && v=1; note "LIST_DELETE_MANAGER_ONLY=$v"
  v=0
  import_line="$(grep -n '<ImportOutlined' "$LIST" | head -1 | cut -d: -f1)"
  if [ -n "$import_line" ]; then
    sed -n "$((import_line-6)),$((import_line+4))p" "$LIST" | grep -Fq '{isInventoryManager && (' && v=1
  fi
  note "LIST_IMPORT_MANAGER_ONLY=$v"
  v=0
  field_line="$(grep -n 'const fieldOptions = \[' "$LIST" | head -1 | cut -d: -f1)"
  if [ -n "$field_line" ]; then
    field_block="$(sed -n "${field_line},$((field_line+16))p" "$LIST")"
    if printf '%s\n' "$field_block" | grep -Fq '...(isInventoryManager ? [' && \
       printf '%s\n' "$field_block" | grep -Fq "{ label: '日租金', value: 'daily_rate' }" && \
       printf '%s\n' "$field_block" | grep -Fq "{ label: '押金', value: 'deposit' }" && \
       printf '%s\n' "$field_block" | grep -Fq "{ label: '逾期租金', value: 'overdue_daily_fee' }"; then
      v=1
    fi
  fi
  note "LIST_EXPORT_FIELD_OPTIONS_MANAGER_ONLY=$v"

  for k in STOCK_USES_INVENTORY_PREDICATE STOCK_NO_DELETE_CUSPERM_PROXY STOCK_HIDES_NON_MANAGER_ACTIONS DETAIL_SKIPS_PRICING_FOR_STAFF DETAIL_HIDES_PRICE_SUMMARY_FOR_STAFF DETAIL_HIDES_PRICE_TAB_FOR_STAFF DETAIL_HIDES_DELETE_FOR_STAFF FORM_PRICING_MANAGER_ONLY FORM_OMITS_PRICE_FIELDS_FOR_STAFF LIST_DELETE_MANAGER_ONLY LIST_IMPORT_MANAGER_ONLY LIST_EXPORT_FIELD_OPTIONS_MANAGER_ONLY; do
    expect_token "$k" 1
  done

  B_LOG="$WORK/r4-build.log"
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$B_LOG" 2>&1
  TB=$?
  note "PC_BUILD_EXIT=$TB"
  [ "$TB" = "0" ] || fail "PC build exit=$TB"

  E_LOG="$WORK/r4-eslint.log"
  ( cd "$REPO/frontend-pc" && heavy npx eslint src/utils/businessRole.js src/config/menuPermissions.js src/App.jsx src/pages/InstrumentStock.jsx src/pages/admin/instrument/List.jsx src/pages/admin/instrument/Detail.jsx src/pages/admin/instrument/Form.jsx ) > "$E_LOG" 2>&1
  TE=$?
  UNDEF="$(grep -o 'no-undef' "$E_LOG" | wc -l | tr -d ' ')"
  note "PC_ESLINT_EXIT=$TE"
  note "PC_ESLINT_UNDEF=$UNDEF"
  [ "$TE" = "0" ] || fail "ESLint exit=$TE"
  [ "$UNDEF" = "0" ] || fail "ESLint no-undef=$UNDEF"
  expect_token PC_BUILD_EXIT 0
  expect_token PC_ESLINT_UNDEF 0
  expect_token PC_ESLINT_EXIT 0
  finish "$NAME"
  ;;
r5)
  NAME="R5-migration-script.txt"
  M_LOG="$WORK/r5-migrate.log"
  ( cd "$REPO" && heavy bash scripts/tests/test_migrate_3568.sh ) > "$M_LOG" 2>&1
  T=$?
  [ "$T" = "0" ] || fail "migrate test exit=$T"
  for key in MIGRATE_PLAN_UPDATES MIGRATE_SKIPPED MIGRATE_BAD_ROW MIGRATE_MALFORMED_EXIT MIGRATE_DRY_RUN_WRITES MIGRATE_DELETE_BIT_CLEARED MIGRATE_OTHER_BITS_PRESERVED MIGRATE_IDEMPOTENT MIGRATE_CONFIRM_REQUIRED MIGRATE_FIXTURE_APPLY_REJECTED MIGRATE_RESULT_PASS MIGRATE_LIVE_CONTRACT_MISSING MIGRATE_LIVE_NO_SILENT_PASS MIGRATE_LIVE_WRITE_UNSUPPORTED MIGRATE_FIXTURE_STDIN; do
    emit_file_token "$M_LOG" "$key"
  done
  expect_token MIGRATE_PLAN_UPDATES 1
  expect_token MIGRATE_SKIPPED 1
  expect_token MIGRATE_BAD_ROW 0
  expect_token MIGRATE_MALFORMED_EXIT 3
  expect_token MIGRATE_DRY_RUN_WRITES 0
  expect_token MIGRATE_DELETE_BIT_CLEARED 1
  expect_token MIGRATE_OTHER_BITS_PRESERVED 1
  expect_token MIGRATE_IDEMPOTENT 1
  expect_token MIGRATE_CONFIRM_REQUIRED 1
  expect_token MIGRATE_FIXTURE_APPLY_REJECTED 1
  expect_token MIGRATE_RESULT_PASS 1
  expect_token MIGRATE_LIVE_CONTRACT_MISSING 1
  expect_token MIGRATE_LIVE_NO_SILENT_PASS 1
  expect_token MIGRATE_LIVE_WRITE_UNSUPPORTED 1
  expect_token MIGRATE_FIXTURE_STDIN 1
  finish "$NAME"
  ;;
r6)
  NAME="R6-docs-regression.txt"
  PERM="docs/spec/permissions.md"; UI="docs/spec/ui/ui.md"; API="docs/spec/api/api.md"
  FEAT="docs/spec/features.md"; INST="docs/cases/instrument.md"; CASES="docs/cases/cases.md"

  v=0
  grep -Fq '| instrument:delete | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |' "$PERM" && \
  grep -Fq '网点员工 | site_member | 13' "$PERM" && \
  grep -Fq '商户直属员工 | merchant_staff | 14' "$PERM" && \
  grep -Fq '**无 `instrument:delete`、无 `instrument:price`**' "$PERM" && v=1
  note "DOC_PERMISSIONS_STAFF_NO_DELETE=$v"

  v=0
  grep -Fq '| instrument:media_delete | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |' "$PERM" && \
  grep -Fq '| repair:start | ❌ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |' "$PERM" && \
  grep -Fq '| repair:read | ❌ | ✅ | ✅ | ❌ | ✅ | ❌ | ❌ |' "$PERM" && \
  grep -Fq '| instrument:delete | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |' "$PERM" && v=1
  note "DOC_PERMISSIONS_MATRIX_ALIGNED=$v"

  v=0
  grep -Fq 'INVENTORY_STOCK_PERMISSION' "$PERM" && \
  grep -Fq '管理角色唯一白名单' "$PERM" && \
  grep -Fq 'businessRoles: merchant_admin / site_admin' "$PERM" && \
  grep -Fq '库管工作台 `/warehouse` 保留给 `site_member`' "$PERM" && v=1
  note "DOC_PERMISSIONS_STOCK_ROLE=$v"

  v=0
  grep -Fq 'cusPerm: instrument:read, instrument:update（#3568 保留给 site_member）' "$PERM" && v=1
  note "DOC_PERMISSIONS_WAREHOUSE_STAFF=$v"

  v=0
  grep -Fq 'scripts/migrate-3568-site-member-cusperm.sh' "$PERM" && \
  grep -Fq '存量 relation cus_perm 迁移' "$PERM" && \
  grep -Fq 'new = old & ~8' "$PERM" && \
  grep -Fq -- '--yes --confirm-rows' "$PERM" && v=1
  note "DOC_PERMISSIONS_MIGRATION=$v"

  v=0
  grep -Fq 'API_CONTRACT_MISSING' "$PERM" && \
  grep -Fq 'API_CONTRACT_UNSUPPORTED=relation_cus_perm_write' "$PERM" && \
  grep -Fq 'RESULT: FAIL' "$PERM" && \
  grep -Fq "printf 'u1|a@b|8\\n'" "$PERM" && v=1
  note "DOC_PERMISSIONS_MIGRATION_FAILCLOSED=$v"

  # Execute the documented runbook example verbatim (not just grep the string):
  # it must exit 0 and emit ACTION=UPDATE + RESULT: PASS. The old broken
  # process-substitution form is explicitly rejected.
  v=0
  DOC_CMD_LINE="$(grep -F 'migrate-3568-site-member-cusperm.sh --fixture' "$PERM" | head -1 | sed 's/^[[:space:]]*//')"
  DOC_RUN_LOG="$WORK/r6-doc-runbook.log"
  DOC_RUN_RC=1
  if [ -n "$DOC_CMD_LINE" ] && ! printf '%s\n' "$DOC_CMD_LINE" | grep -Fq -- '--fixture <('; then
    ( cd "$REPO" && bash -c "$DOC_CMD_LINE" ) > "$DOC_RUN_LOG" 2>&1
    DOC_RUN_RC=$?
  fi
  if [ "$DOC_RUN_RC" = "0" ] && \
     grep -q '^ACTION=UPDATE uid=u1 email=a@b old_perm=8 new_perm=0$' "$DOC_RUN_LOG" && \
     grep -q '^PLAN_UPDATES=1$' "$DOC_RUN_LOG" && \
     grep -q '^RESULT: PASS$' "$DOC_RUN_LOG"; then
    v=1
  elif [ -f "$DOC_RUN_LOG" ]; then
    note "DOC_RUNBOOK_OUTPUT=$(tr '\n' ' ' < "$DOC_RUN_LOG" | cut -c1-300)"
  fi
  note "DOC_RUNBOOK_EXIT=$DOC_RUN_RC"
  note "DOC_PERMISSIONS_MIGRATION_RUNBOOK_EXEC=$v"
  [ "$v" = "1" ] || fail "documented migration runbook command failed (exit=$DOC_RUN_RC cmd=$DOC_CMD_LINE)"

  v=0
  grep -Fq '库存监控角色边界' "$UI" && grep -Fq 'INVENTORY_STOCK_PERMISSION' "$UI" && grep -Fq '仅对 `merchant_admin` / `site_admin` 可见可进' "$UI" && v=1
  note "DOC_UI_STOCK_ROLE=$v"

  v=0
  grep -Fq '库管工作台 `/warehouse` 保留给 `site_member`' "$UI" && v=1
  note "DOC_UI_WAREHOUSE_ROLE=$v"

  v=0
  grep -Fq '价格可见性（#3568）' "$UI" && grep -Fq 'isInventoryManagerRole' "$UI" && grep -Fq '不再用 `hasCusPerm' "$UI" && v=1
  note "DOC_UI_PRICE_VISIBILITY=$v"

  v=0
  grep -Fq 'CanViewInstrumentPrice' "$API" && grep -Fq '省略六个价格键' "$API" && grep -Fq '不返回 `base_daily_rate`、`total_price`、`pricing`' "$API" && v=1
  note "DOC_API_PRICE_FIELDS_CONDITIONAL=$v"

  v=0
  grep -Fq 'RequireRole("ADMIN","OWNER","site_admin")' "$API" && grep -Fq 'inventoryRequired' "$API" && grep -Fq '403 / 40300' "$API" && v=1
  note "DOC_API_MANAGER_GUARDS=$v"

  v=0
  grep -Fq '库存监控仅 `merchant_admin` / `site_admin`' "$INST" && grep -Fq '库管工作台 `/warehouse` 保留给 `site_member`' "$INST" && grep -Fq 'CanViewInstrumentPrice' "$INST" && v=1
  note "DOC_CASES_ROLE_SEPARATION=$v"

  v=0
  grep -Fq '库存监控 `/site/stock` 仅 `merchant_admin` / `site_admin` 可见' "$CASES" && grep -Fq '库管工作台 `/warehouse` 保留给 `site_member`' "$CASES" && v=1
  note "DOC_CASES_MENU_TABLE=$v"

  v=0
  grep -Fq '库存监控（`/site/stock`）仅 `merchant_admin` / `site_admin` 可见' "$FEAT" && grep -Fq '库管工作台 `/warehouse` 保留给 `site_member`' "$FEAT" && grep -Fq 'CanViewInstrumentPrice' "$FEAT" && v=1
  note "DOC_FEATURES_ROLE_SEPARATION=$v"

  # Old contradictory text must no longer be present as current guidance.
  STALE_DOC=0
  grep -Fq '价格列按 `instrument:delete` 裁剪' "$UI" && STALE_DOC=1
  grep -Fq '无 `instrument:delete` 的账号' "$API" && STALE_DOC=1
  grep -Fq '网点员工 | site_member | 11' "$PERM" && STALE_DOC=1
  grep -Fq "uid|email|cus_perm\\n" "$PERM" && STALE_DOC=1
  if [ "$STALE_DOC" != "0" ]; then fail "stale contradictory doc wording remains"; fi

  expect_token DOC_PERMISSIONS_STAFF_NO_DELETE 1
  expect_token DOC_PERMISSIONS_MATRIX_ALIGNED 1
  expect_token DOC_PERMISSIONS_STOCK_ROLE 1
  expect_token DOC_PERMISSIONS_WAREHOUSE_STAFF 1
  expect_token DOC_PERMISSIONS_MIGRATION 1
  expect_token DOC_PERMISSIONS_MIGRATION_FAILCLOSED 1
  expect_token DOC_PERMISSIONS_MIGRATION_RUNBOOK_EXEC 1
  expect_token DOC_UI_STOCK_ROLE 1
  expect_token DOC_UI_WAREHOUSE_ROLE 1
  expect_token DOC_UI_PRICE_VISIBILITY 1
  expect_token DOC_API_PRICE_FIELDS_CONDITIONAL 1
  expect_token DOC_API_MANAGER_GUARDS 1
  expect_token DOC_CASES_ROLE_SEPARATION 1
  expect_token DOC_CASES_MENU_TABLE 1
  expect_token DOC_FEATURES_ROLE_SEPARATION 1

  B_LOG="$WORK/r6-build.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$B_LOG" 2>&1
  TB=$?
  note "GO_BUILD_EXIT=$TB"
  [ "$TB" = "0" ] || fail "go build ./... exit=$TB"

  REG_LOG="$WORK/r6-regression.log"
  REG_RC=0
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^(TestInstrumentListPricing2528_R[12]|TestInstrumentListOverdue2537_R1|TestAssetDetail2529_R1|TestExportFieldValues2579|TestExportUnknownFields2579|TestExportRoleFields2579|TestInstrumentWriteScope3241|TestInstrumentReadEndpointsPerm2587|TestAuthorizedPassthrough2587|TestInventoryAccess3568|TestCreateInstrumentSavesAllFields|TestUpdateInstrumentPricingField|TestCreateInstrumentExplicitZeroDeposit_2444|TestUpdateInstrumentExplicitZeroDeposit_2444|TestUpdateInstrumentPricingClearsOverride3198|TestUpdateInstrumentUnmentionedOverrideKept3198|TestUpdateInstrumentBaseRateAndDepositClearsOverride3198|TestUpdateInstrumentPricingReadPathParity3198)$' -count=1 -v -timeout 20m ) >> "$REG_LOG" 2>&1 || REG_RC=1
  ( cd "$REPO/backend" && heavy go test . -run '^(TestInstrumentPermRoutes2586|TestInstrumentReadRoutes2587|TestInventoryRoutes3568)$' -count=1 -v -timeout 10m ) >> "$REG_LOG" 2>&1 || REG_RC=1
  ( cd "$REPO/backend" && heavy go test ./middleware -run '^(TestInventoryManagerRole3568|TestRequireInventoryManagerRole3568)$' -count=1 -v -timeout 10m ) >> "$REG_LOG" 2>&1 || REG_RC=1
  ( cd "$REPO/backend" && heavy go test ./services -run '^TestRoleTemplates3568$' -count=1 -v -timeout 10m ) >> "$REG_LOG" 2>&1 || REG_RC=1
  if ! gtg_verify_log "$REG_LOG" "r6-regression" >> "$LOG"; then RC=1; fi
  note "AFFECTED_REGRESSION_EXIT=$REG_RC"
  expect_token GO_BUILD_EXIT 0
  expect_token AFFECTED_REGRESSION_EXIT 0
  finish "$NAME"
  ;;
esac
