#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3427.sh — evidence runner for #3427
#   [Task] [Split of #3164] 协议模板管理 + 订单实例 PDF 生成与鉴权下载
#
# 用法：bash scripts/verify-3427.sh <r1|..|r12> [r1 ...]
#   r1  docs/evidence/3427/R1-upload.txt
#       go test -run '^TestAgreement3427Upload$' → 上传校验/版本/sha256/占位符 token
#   r2  docs/evidence/3427/R2-enable.txt
#       go test -run '^TestAgreement3427EnableConflict$' → 启用唯一性/并发 409/replace token
#   r3  docs/evidence/3427/R3-instance.txt
#       go test -run '^TestAgreement3427InstanceComplete$' → 实例 PDF 要素完整/冻结幂等 token
#   r4  docs/evidence/3427/R4-missing.txt
#       go test -run '^TestAgreement3427InstanceIncomplete$' → 要素缺失 5xx/不落盘 token
#   r5  docs/evidence/3427/R5-authz.txt
#       go test -run '^TestAgreement3427AuthzStorage$' → 鉴权/私有存储/公开路径不可达 token
#   r6  docs/evidence/3427/R6-versioning.txt
#       go test -run '^TestAgreement3427Versioning$' → 历史版本/停用/冻结语义 token
#   r7  docs/evidence/3427/R7-mobile-h5.txt
#       vitest agreement-download-3427.test.jsx → H5 render 下载入口 token
#   r8  docs/evidence/3427/R8-mobile-weapp.txt
#       vitest agreement-download-weapp-3427.test.jsx → weapp 下载分支 token
#   r9  docs/evidence/3427/R9-pc-admin.txt
#       node --test agreementTemplateWiring-3427.test.mjs + PC ESLint
#   r10 docs/evidence/3427/R10-weapp-build.txt
#       npm run build:weapp（Node 22）+ wxml 原生标签探针 + 移动端 ESLint
#   r11 docs/evidence/3427/R11-docs.txt
#       api.md §6.19 / ui.md / cases/lease.md / features.md 静态契约断言
#   r12 docs/evidence/3427/R12-mutation.txt
#       注错（删要素校验 / 去启用锁与 409 分支）→ 对应用例必红；恢复 → 必绿
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance）、末行 RESULT（verify_lib_finish 对账）。
#   * 每个模式只写自己的 artifact（先落 tmp/ 再 cp，避免 tracked 截断造成 dirty）。
#   * 重命令经 heavy-run.sh 持 host 锁（单条命令粒度，不包住整批）。
#   * verify_lib_finish 每次对账全部 12 行：首遍必有部分行 FAIL（预期）；
#     以第二遍（产物齐备、树干净）为验收值（Decision Lock D11）。
# =============================================================================
set -uo pipefail

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-9]|r1[0-2]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|..|r12> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3427
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true (#3427/#2454/#3125).
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

# 证据归属 commit（默认 HEAD；fix 后可显式 FIX_REF=<sha> 固定）。
FIX_REF="${FIX_REF:-HEAD}"
export FIX_REF

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

# 测试库参数：优先 backend/.env；linked worktree 回落主工作树 backend/.env；缺失用 env 兜底。
ENV_FILE="backend/.env"
if [ ! -f "$ENV_FILE" ]; then
  COMMON_DIR="$(git rev-parse --git-common-dir 2>/dev/null || true)"
  if [ -n "$COMMON_DIR" ]; then
    MAIN_ROOT="$(cd "$(dirname "$COMMON_DIR")" && pwd)"
    if [ -f "$MAIN_ROOT/backend/.env" ]; then
      ENV_FILE="$MAIN_ROOT/backend/.env"
    fi
  fi
fi
if [ -f "$ENV_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  set +a
fi
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-5432}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-tune_secret_2026}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
RESTORE_PENDING=""
restore_tracked() {
  if [ -n "$RESTORE_PENDING" ] && [ -f "$WORK/$(basename "$RESTORE_PENDING").bak" ]; then
    cp "$WORK/$(basename "$RESTORE_PENDING").bak" "$RESTORE_PENDING"
  fi
  rm -rf "$WORK"
}
trap restore_tracked EXIT

# emit_bare <file> — 把 `#3427 NAME=VALUE` 行转成契约 token 行 `NAME=VALUE`。
emit_bare() {
  local file="$1" name value line
  while IFS= read -r line; do
    name="${line%% *}"
    value="${line#* }"
    [ -n "$name" ] && [ -n "$value" ] || continue
    printf '%s=%s\n' "$name" "$value"
  done < <(grep -oE '#3427 [A-Za-z0-9_]+=[A-Za-z0-9_]+' "$file" 2>/dev/null \
    | sed 's/^#3427 //' | awk -F= '!seen[$1]++ {print $1" "$2}')
}

go_test_run() { # go_test_run <label> <regex>
  local label="$1" regex="$2" out="$WORK/$1.log" rc=0
  ( cd backend && heavy go test ./handlers -run "$regex" -count=1 -v ) > "$out" 2>&1 || rc=$?
  printf '# --- cd backend && go test ./handlers -run %s -count=1 -v (exit=%s) ---\n' "$regex" "$rc"
  emit_bare "$out"
  return 0
}

write_artifact() { # write_artifact <mode> <body-file>
  local mode="$1" body="$2" target
  case "$mode" in
    r1) target="$OUT_DIR/R1-upload.txt" ;;
    r2) target="$OUT_DIR/R2-enable.txt" ;;
    r3) target="$OUT_DIR/R3-instance.txt" ;;
    r4) target="$OUT_DIR/R4-missing.txt" ;;
    r5) target="$OUT_DIR/R5-authz.txt" ;;
    r6) target="$OUT_DIR/R6-versioning.txt" ;;
    r7) target="$OUT_DIR/R7-mobile-h5.txt" ;;
    r8) target="$OUT_DIR/R8-mobile-weapp.txt" ;;
    r9) target="$OUT_DIR/R9-pc-admin.txt" ;;
    r10) target="$OUT_DIR/R10-weapp-build.txt" ;;
    r11) target="$OUT_DIR/R11-docs.txt" ;;
    r12) target="$OUT_DIR/R12-mutation.txt" ;;
  esac
  {
    verify_lib_provenance "$ISSUE"
    cat "$body"
  } > "$WORK/final-$mode.txt"
  cp "$WORK/final-$mode.txt" "$target"
  # 对本合同全部 12 行对账，并把 VERIFY_* / RESULT 行追加进 artifact（#3046）。
  verify_lib_finish "$ISSUE" >> "$target" || RC=1
}

run_r1() { go_test_run r1 '^TestAgreement3427Upload$'; }
run_r2() { go_test_run r2 '^TestAgreement3427EnableConflict$'; }
run_r3() { go_test_run r3 '^TestAgreement3427InstanceComplete$'; }
run_r4() { go_test_run r4 '^TestAgreement3427InstanceIncomplete$'; }
run_r5() { go_test_run r5 '^TestAgreement3427AuthzStorage$'; }
run_r6() { go_test_run r6 '^TestAgreement3427Versioning$'; }

run_vitest() { # run_vitest <mode> <test-file> <token-regex>
  local mode="$1" file="$2" re="$3" out="$WORK/$1.log" rc=0
  ( cd frontend-mobile && heavy npx vitest run --config vitest.config.js "scripts/page-smoke/$file" ) > "$out" 2>&1 || rc=$?
  printf '# --- cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/%s (exit=%s) ---\n' "$file" "$rc"
  grep -E "^(${re})" "$out" || true
  return 0
}

run_r7() { run_vitest r7 'agreement-download-3427.test.jsx' 'R7_[A-Z0-9_]+=[A-Za-z0-9_]+'; }
run_r8() { run_vitest r8 'agreement-download-weapp-3427.test.jsx' 'R8_[A-Z0-9_]+=[A-Za-z0-9_]+'; }

run_r9() {
  local out="$WORK/r9.log" rc=0 eslint_err=0 erc=0
  printf '# --- cd frontend-pc && node --test tests/agreementTemplateWiring-3427.test.mjs ---\n'
  ( cd frontend-pc && heavy node --test tests/agreementTemplateWiring-3427.test.mjs ) > "$out" 2>&1 || rc=$?
  printf 'node_test.exit=%s\n' "$rc"
  emit_bare "$out"
  printf '# --- cd frontend-pc && npx eslint <changed pc files> -f json ---\n'
  ( cd frontend-pc && npx eslint \
      src/pages/admin/agreement/AgreementTemplates.jsx \
      src/services/api.js \
      src/config/menuPermissions.js \
      src/App.jsx \
      -f json ) > "$WORK/r9-eslint.json" 2>/dev/null || erc=$?
  eslint_err="$(python3 - "$WORK/r9-eslint.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    print(sum(int(x.get("errorCount", 0)) for x in data))
except Exception:
    print("ERR")
PY
)"
  printf 'eslint.exit=%s errors=%s\n' "$erc" "$eslint_err"
  printf 'R9_ESLINT_ERRORS=%s\n' "$eslint_err"
  local ok=0
  if [ "$rc" = "0" ] && [ "$eslint_err" = "0" ] \
    && grep -q '#3427 R9_UPLOAD_FORMDATA=1' "$out" \
    && grep -q '#3427 R9_CONFLICT_REPLACE=1' "$out" \
    && grep -q '#3427 R9_BLOB_AUTH=1' "$out" \
    && grep -q '#3427 R9_DOWNLOAD_ERROR_MESSAGE=1' "$out" \
    && grep -q '#3427 R9_MENU_PERMISSION=1' "$out" \
    && grep -q '#3427 R9_NEG_PUBLIC_PATH=1' "$out" \
    && grep -q '#3427 R9_NEG_DOWNLOAD_MESSAGE=1' "$out"; then
    ok=1
  fi
  printf 'R9_OK=%s\n' "$ok"
}

run_r10() {
  local n22 build_rc=0 native route eslint_err=0 erc=0
  n22="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | tail -n 1 || true)"
  printf '# --- node22: %s ---\n' "${n22:-MISSING}"
  printf '# --- cd frontend-mobile && npm run build:weapp ---\n'
  if [ -n "$n22" ]; then
    ( cd frontend-mobile && PATH="$n22:$PATH" heavy npm run build:weapp ) > "$WORK/r10-build.log" 2>&1 || build_rc=$?
  else
    ( cd frontend-mobile && heavy npm run build:weapp ) > "$WORK/r10-build.log" 2>&1 || build_rc=$?
  fi
  printf 'build.exit=%s\n' "$build_rc"
  native="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  route=0
  if grep -q '"pages-weapp/order-detail/index"' frontend-mobile/dist-weapp/app.json 2>/dev/null; then route=1; fi
  printf 'probe.native_wxml_hits=%s\n' "$native"
  printf 'probe.order_detail_route_registered=%s\n' "$route"

  printf '# --- cd frontend-mobile && npx eslint <changed mobile files> -f json ---\n'
  ( cd frontend-mobile && npx eslint \
      src/pages/OrderDetail.jsx \
      src/pages-weapp/order-detail/OrderDetail.jsx \
      src/platform/browser.js \
      src/platform/index.weapp.js \
      src/services/api.js \
      -f json ) > "$WORK/r10-eslint.json" 2>/dev/null || erc=$?
  eslint_err="$(python3 - "$WORK/r10-eslint.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    print(sum(int(x.get("errorCount", 0)) for x in data))
except Exception:
    print("ERR")
PY
)"
  printf 'eslint.exit=%s errors=%s\n' "$erc" "$eslint_err"

  printf 'R10_BUILD_EXIT=%s\n' "$build_rc"
  printf 'R10_NATIVE_TAGS=%s\n' "$native"
  printf 'R10_ROUTE_PRESENT=%s\n' "$route"
  printf 'R10_ESLINT_NOUNDEF=%s\n' "$eslint_err"
  if [ "$build_rc" = "0" ] && [ "$native" = "0" ] && [ "$route" = "1" ] && [ "$eslint_err" = "0" ]; then
    printf 'R10_OK=1\n'
  else
    printf 'R10_OK=0\n'
  fi
}

run_r11() {
  local sec="$WORK/3427-api-section.md" out="$WORK/r11-endpoint.txt" total unknown hits
  sed -n '/^### 6\.19 /,/^## 七/p' docs/spec/api/api.md > "$sec"
  printf '# --- sed -n /^### 6.19 /,/^## 七/p docs/spec/api/api.md | scripts/api-endpoint-check.sh --check ---\n'
  bash scripts/api-endpoint-check.sh --check "$sec" > "$out" 2>&1 || true
  cat "$out"
  total="$(grep -oE 'TOTAL=[0-9]+' "$out" | tail -n1 | cut -d= -f2)"
  unknown="$(grep -oE 'UNKNOWN=[0-9]+' "$out" | tail -n1 | cut -d= -f2)"

  hits="$(grep -cE '^\| `(GET|POST|PUT|DELETE|PATCH) /api/' "$sec" || true)"

  local conflict=0 docx_only=0 selection=0 stale_note_clean=0
  if grep -q '40900' "$sec" && grep -q '409' "$sec"; then conflict=1; fi
  if grep -q '仅 docx 可启用' "$sec" || grep -q '仅 \.docx 可启用' "$sec"; then docx_only=1; fi
  # Rev 4 / A8：模板选择口径必须登记实际共享实现（#3481 已合入），且不得残留旧口径/未来时。
  if grep -q '模板选择口径' "$sec" \
    && grep -q 'AgreementRequirementFor' "$sec" \
    && grep -q 'selectAgreementTemplate' "$sec" \
    && grep -q '存量豁免' "$sec" \
    && grep -q '档位优先' "$sec" \
    && grep -q 'enabled_at DESC' "$sec" \
    && grep -q 'version DESC' "$sec" \
    && grep -q 'id ASC' "$sec" \
    && grep -q '#3481 已合入' "$sec" \
    && ! grep -q '无档位优先' "$sec" \
    && ! grep -q '改进见 #3481' "$sec"; then
    selection=1
  fi
  # §6.18 末尾过期「后续单…待补齐」备注必须清理并指向 §6.19。
  local sec618="$WORK/3427-api-section-618.md"
  sed -n '/^### 6\.18 /,/^### 6\.19 /p' docs/spec/api/api.md > "$sec618"
  if [ -s "$sec618" ] \
    && ! grep -q '待补齐' "$sec618" \
    && ! grep -q '后续单的端点在本节只登记路径' "$sec618" \
    && grep -q '§6\.19' "$sec618"; then
    stale_note_clean=1
  fi

  local ui_download=0 ui_admin=0 cases_flow=0 features_chain=0
  if grep -q '^### 2.15c 担保协议下载' docs/spec/ui/ui.md \
    && grep -q '下载担保协议' docs/spec/ui/ui.md \
    && grep -q 'downloadFile 合法域名' docs/spec/ui/ui.md; then ui_download=1; fi
  if grep -q '/system/agreement-templates' docs/spec/ui/ui.md \
    && grep -q 'banner:manage' docs/spec/ui/ui.md \
    && grep -q '启用冲突弹窗' docs/spec/ui/ui.md; then ui_admin=1; fi
  if grep -q '启用模板' docs/cases/lease.md \
    && grep -q '下载实例' docs/cases/lease.md \
    && grep -q '实例 PDF' docs/cases/lease.md; then cases_flow=1; fi
  if grep -q '协议材料链' docs/spec/features.md \
    && grep -q '服务端生成' docs/spec/features.md \
    && grep -q '实例 PDF' docs/spec/features.md \
    && grep -q '担保协议模板' docs/spec/features.md; then features_chain=1; fi

  printf 'R11_API_ENDPOINTS=%s\n' "$hits"
  printf 'R11_API_CONFLICT_CODE=%s\n' "$conflict"
  printf 'R11_API_DOCX_ONLY=%s\n' "$docx_only"
  printf 'R11_API_TEMPLATE_SELECTION=%s\n' "$selection"
  printf 'R11_API_SECTION618_STALE_NOTE_CLEAN=%s\n' "$stale_note_clean"
  printf 'R11_UI_DOWNLOAD_ENTRY=%s\n' "$ui_download"
  printf 'R11_UI_TEMPLATE_ADMIN=%s\n' "$ui_admin"
  printf 'R11_CASES_FLOW=%s\n' "$cases_flow"
  printf 'R11_FEATURES_CHAIN=%s\n' "$features_chain"
  printf 'R11_ENDPOINT_SECTION_TOTAL=%s\n' "${total:-0}"
  printf 'R11_ENDPOINT_UNKNOWN=%s\n' "${unknown:-ERR}"
  if [ "$hits" = "6" ] && [ "$conflict" = "1" ] && [ "$docx_only" = "1" ] && [ "$selection" = "1" ] \
    && [ "$stale_note_clean" = "1" ] \
    && [ "$ui_download" = "1" ] && [ "$ui_admin" = "1" ] && [ "$cases_flow" = "1" ] && [ "$features_chain" = "1" ] \
    && [ "${total:-0}" = "6" ] && [ "${unknown:-x}" = "0" ]; then
    printf 'R11_OK=1\n'
  else
    printf 'R11_OK=0\n'
  fi
}

run_r12() {
  local inst_src="backend/handlers/agreement_instance.go" inst_bak="$WORK/agreement_instance.go.bak"
  local tpl_src="backend/handlers/agreement_templates.go" tpl_bak="$WORK/agreement_templates.go.bak"
  local inst_target='	if err := requiredAgreementElements(order, &customer, &instrument, guarantors); err != nil {'
  local inst_repl='	if false && requiredAgreementElements(order, &customer, &instrument, guarantors) != nil {'
  local tpl_target='			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该适用范围已有启用版本，请确认后使用替换方式重新启用"})'
  local tpl_repl='			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "该适用范围已有启用版本，请确认后使用替换方式重新启用"})'
  local before_i after_i before_t after_t applied1=0 applied2=0 red1_rc=0 red2_rc=0 green1_rc=0 green2_rc=0 count restored=0

  cp "$inst_src" "$inst_bak"
  cp "$tpl_src" "$tpl_bak"
  RESTORE_PENDING="$inst_src"
  before_i="$(sha256sum "$inst_src" | awk '{print $1}')"
  before_t="$(sha256sum "$tpl_src" | awk '{print $1}')"

  printf '# --- mutation M1: 删要素校验（agreement_instance.go） ---\n'
  count="$(grep -cF -- "$inst_target" "$inst_src" || true)"
  printf 'm1.match_count=%s\n' "$count"
  if [ "$count" = "1" ]; then
    python3 - "$inst_src" "$inst_target" "$inst_repl" <<'PY'
import sys
p, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(p, encoding='utf-8').read()
assert s.count(old) == 1, s.count(old)
open(p, 'w', encoding='utf-8').write(s.replace(old, new, 1))
PY
    applied1=1
  fi
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3427InstanceIncomplete$' -count=1 -v ) > "$WORK/r12-red1.log" 2>&1 || red1_rc=$?
  printf '# --- M1 mutated go test exit=%s ---\n' "$red1_rc"
  cp "$inst_bak" "$inst_src"
  after_i="$(sha256sum "$inst_src" | awk '{print $1}')"
  [ "$before_i" = "$after_i" ] || restored=0

  printf '# --- mutation M2: 去掉启用冲突 409 分支（agreement_templates.go；advisory lock/唯一索引兜底仍在） ---\n'
  RESTORE_PENDING="$tpl_src"
  count="$(grep -cF -- "$tpl_target" "$tpl_src" || true)"
  printf 'm2.match_count=%s\n' "$count"
  if [ "$count" = "1" ]; then
    python3 - "$tpl_src" "$tpl_target" "$tpl_repl" <<'PY'
import sys
p, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(p, encoding='utf-8').read()
assert s.count(old) == 1, s.count(old)
open(p, 'w', encoding='utf-8').write(s.replace(old, new, 1))
PY
    applied2=1
  fi
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3427EnableConflict$' -count=1 -v ) > "$WORK/r12-red2.log" 2>&1 || red2_rc=$?
  printf '# --- M2 mutated go test exit=%s ---\n' "$red2_rc"
  cp "$tpl_bak" "$tpl_src"
  after_t="$(sha256sum "$tpl_src" | awk '{print $1}')"
  RESTORE_PENDING=""
  if [ "$before_i" = "$after_i" ] && [ "$before_t" = "$after_t" ]; then restored=1; fi

  printf '# --- restored: 两组用例复跑必绿 ---\n'
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3427InstanceIncomplete$' -count=1 -v ) > "$WORK/r12-green1.log" 2>&1 || green1_rc=$?
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3427EnableConflict$' -count=1 -v ) > "$WORK/r12-green2.log" 2>&1 || green2_rc=$?
  printf '# --- restored go test exits: m1=%s m2=%s ---\n' "$green1_rc" "$green2_rc"

  printf 'R12_M1_APPLIED=%s\n' "$applied1"
  if [ "$red1_rc" != "0" ]; then printf 'R12_M1_RED=1\n'; else printf 'R12_M1_RED=0\n'; fi
  printf 'R12_M2_APPLIED=%s\n' "$applied2"
  if [ "$red2_rc" != "0" ]; then printf 'R12_M2_RED=1\n'; else printf 'R12_M2_RED=0\n'; fi
  printf 'R12_RESTORED=%s\n' "$restored"
  if [ "$green1_rc" = "0" ] && [ "$green2_rc" = "0" ]; then printf 'R12_GREEN=1\n'; else printf 'R12_GREEN=0\n'; fi
  if [ "$applied1" = "1" ] && [ "$red1_rc" != "0" ] && [ "$applied2" = "1" ] && [ "$red2_rc" != "0" ] \
    && [ "$restored" = "1" ] && [ "$green1_rc" = "0" ] && [ "$green2_rc" = "0" ]; then
    printf 'R12_OK=1\n'
  else
    printf 'R12_OK=0\n'
  fi
}

RC=0
for mode in "${MODES[@]}"; do
  body="$WORK/body-$mode.txt"
  case "$mode" in
    r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|r12) "run_$mode" > "$body" ;;
  esac
  write_artifact "$mode" "$body"
done

verify_lib_finish "$ISSUE" || RC=1
exit "$RC"
