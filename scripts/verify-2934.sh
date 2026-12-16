#!/usr/bin/env bash
# verify-2934.sh — evidence executor for #2934 (site_admin direct-create closure +
# reachable「网点成员管理」/「申请加入」entries).
#
# Usage: bash scripts/verify-2934.sh r1|r2|r3|r4|r5|r6
#
# Every mode writes one artifact under docs/evidence/2934/ whose first line is
#   # build=1.0.<fix-short> # commit=<fix-sha> # dirty=<true|false>
# and whose last line is `# RESULT=PASS|FAIL`. Tokens (`NAME=VALUE`) are the only
# asserted output — no raw test logs, no full-suite traces (pre-ready P20).
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="92a38d6679ae80e8c40f71e556e3a7ab89137f6d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="894273825e8823f8303e5bc8a0d34e04647d4ee9"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

OUT_DIR="$ROOT/docs/evidence/2934"
mkdir -p "$OUT_DIR"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    echo "Usage: bash scripts/verify-2934.sh r1|r2|r3|r4|r5|r6" >&2
    exit 2
    ;;
esac

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
FIX_SHA="$(git rev-parse HEAD)"
FIX_SHORT="$(git rev-parse --short=10 HEAD)"
BUILD_TAG="1.0.${FIX_SHORT}"
# dirty = tracked modifications only, excluding this script's own outputs:
# docs/evidence/** are generated artifacts (they are tracked once committed, so
# counting them would make every re-generation look dirty) and tmp is scratch.
DIRTY="false"
if [ -n "$(git status --porcelain --untracked-files=no -- backend frontend-pc scripts docs ':(exclude)docs/evidence' 2>/dev/null)" ]; then
  DIRTY="true"
fi

# Go / Node toolchain.
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-2934}"
export GOTMPDIR="${GOTMPDIR:-$HOME/.cache/ocbuild-2934/gotmp}"
export TMPDIR="${TMPDIR:-$HOME/.cache/ocbuild-2934/tmp}"
mkdir -p "$GOCACHE" "$GOTMPDIR" "$TMPDIR"
for node_bin in "$HOME/.nvm/versions/node/v22.23.5/bin" "$HOME/.nvm/versions/node/v22.22.3/bin"; do
  [ -d "$node_bin" ] && export PATH="$node_bin:$PATH" && break
done
# Go toolchain：非登录 shell 的 PATH 里常常没有 `go`（heavy-run/heavy-lock 的子进程直接用 `go`），
# 缺它会把 R1/R2/R6 变成 rc=127 而不是真正的断言失败。
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi

WORK="$(mktemp -d "$TMPDIR/verify-2934-XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# ------------------------------------------------------------------ helpers
FAILS=0
TOKEN_COUNT=0

# token NAME VALUE — record one asserted token (increments the row counter).
token() {
  printf '%s=%s\n' "$1" "$2"
  TOKEN_COUNT=$((TOKEN_COUNT + 1))
}

# token_from NAME EXPECTED FILE — assert an emitted `NAME=EXPECTED` line; a miss is a FAIL.
token_from() {
  local name="$1" want="$2" file="$3" got
  got="$(sed -n "s/^${name}=//p" "$file" | tail -1)"
  if [ "$got" = "$want" ]; then
    token "$name" "$got"
  else
    printf '%s=%s\n' "$name" "${got:-MISSING}"
    TOKEN_COUNT=$((TOKEN_COUNT + 1))
    FAILS=$((FAILS + 1))
  fi
}

# token_from_set NAME "v1 v2" FILE — allow a closed value set (e.g. 200 201).
token_from_set() {
  local name="$1" want="$2" file="$3" got v ok=0
  got="$(sed -n "s/^${name}=//p" "$file" | tail -1)"
  for v in $want; do
    [ "$got" = "$v" ] && ok=1 && break
  done
  if [ "$ok" = "1" ]; then
    token "$name" "$got"
  else
    printf '%s=%s\n' "$name" "${got:-MISSING}"
    TOKEN_COUNT=$((TOKEN_COUNT + 1))
    FAILS=$((FAILS + 1))
  fi
}

# token_want NAME ACTUAL EXPECTED — compare an in-script computed value.
token_want() {
  local name="$1" got="$2" want="$3"
  printf '%s=%s\n' "$name" "$got"
  TOKEN_COUNT=$((TOKEN_COUNT + 1))
  [ "$got" = "$want" ] || FAILS=$((FAILS + 1))
}

heavy() {
  if [ -x "$HEAVY" ]; then
    bash "$HEAVY" -- "$@"
  else
    "$@"
  fi
}

emit_header() {
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD_TAG" "$FIX_SHA" "$DIRTY"
}

emit_footer() {
  local artifact="$1"
  if [ "$FAILS" = "0" ] && [ "$DIRTY" = "false" ]; then
    printf '# TOKEN_ROWS=%d FAIL=%d\n' "$TOKEN_COUNT" "$FAILS"
    printf '# RESULT=PASS\n'
  else
    printf '# TOKEN_ROWS=%d FAIL=%d\n' "$TOKEN_COUNT" "$FAILS"
    printf '# RESULT=FAIL\n'
  fi >>"$artifact"
}

run_mode() {
  local mode="$1" artifact="$2" body="$3"
  local body_out="$WORK/$mode.out"
  $body >"$body_out" 2>&1
  {
    emit_header
    grep -E '^[A-Z][A-Z0-9_]*=' "$body_out" 2>/dev/null || true
  } >"$artifact.raw"
  emit_footer "$artifact.raw"
  mv "$artifact.raw" "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  if [ "$FAILS" = "0" ] && [ "$DIRTY" = "false" ]; then
    echo "RESULT: PASS"
    return 0
  fi
  echo "RESULT: FAIL (FAIL=$FAILS dirty=$DIRTY)"
  return 1
}

# ------------------------------------------------------------------ r1: red/green
r1() {
  local red_tree="$ROOT/tmp/wt-2934-red"
  local red_log="$WORK/r1-red.log"
  local green_log="$WORK/green.log"

  # 红树 = **首个** fix(issue-2934) 提交的父提交（= claim base）。
  # fixreview 在同一分支追加 fix commit 后，`<最新 fix>^` 已是「含守卫」的树，
  # 再用它当红树就复现不出修前状态；与 #2827 同口径固定到首个 fix commit 的父提交。
  local first_fix
  first_fix="${first_fix:-$FIX_FIRST_PIN}"
  [ -n "$first_fix" ] || first_fix="$FIX_SHA"
  local red_base
  red_base="$(git rev-parse "${first_fix}^")"

  git worktree remove --force "$red_tree" >/dev/null 2>&1 || true
  rm -rf "$red_tree"
  mkdir -p "$ROOT/tmp"
  git worktree add --detach "$red_tree" "$red_base" >/dev/null 2>&1 || {
    echo "INFRA:RED_WORKTREE_FAILED"
    return 2
  }
  # The new test file is copied in so the red tree exercises the SAME assertions.
  cp "$ROOT/backend/handlers/create_user_2934_test.go" "$red_tree/backend/handlers/create_user_2934_test.go"
  RED_TREE_SHA="$(git -C "$red_tree" rev-parse HEAD)"

  # RED (pre-fix): expect 200 + 1 IAM create + no role guard → the test fails on purpose.
  ( cd "$red_tree/backend" && heavy go test ./handlers -run '^TestCreateUser2934_RoleGuardRedGreen$' -count=1 -v >"$red_log" 2>&1 )
  RED_EXIT=$?

  # GREEN (HEAD): same test passes with 403/40301 and zero IAM creates.
  ( cd "$ROOT/backend" && heavy go test ./handlers -run '^TestCreateUser2934_RoleGuardRedGreen$' -count=1 -v >"$green_log" 2>&1 )
  GREEN_EXIT=$?

  git worktree remove --force "$red_tree" >/dev/null 2>&1 || true
  git worktree prune >/dev/null 2>&1 || true

  token_from RED_FORBID_HTTP 200 "$red_log"
  token_from RED_IAM_CREATE_CALLS 1 "$red_log"
  token_from RED_ROLE_GUARD 0 "$red_log"
  token_from RED_FAIL 1 "$red_log"
  token_want RED_TREE_IS_FIX_PARENT "$([ "$RED_TREE_SHA" = "$(git rev-parse "${first_fix}^")" ] && echo 1 || echo 0)" 1
  token_want RED_TEST_EXIT_NONZERO "$([ "$RED_EXIT" != "0" ] && echo 1 || echo 0)" 1
  token_from GREEN_FORBID_HTTP 403 "$green_log"
  token_from GREEN_FORBID_CODE 40301 "$green_log"
  token_from GREEN_IAM_CREATE_CALLS 0 "$green_log"
  token_from GREEN_ROLE_GUARD 1 "$green_log"
  token_from GREEN_FAIL 0 "$green_log"
  token_want GREEN_TEST_EXIT "$([ "$GREEN_EXIT" = "0" ] && echo 0 || echo $GREEN_EXIT)" 0
  token_want R1_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r2: role matrix
r2() {
  local log="$WORK/r2-go.log"
  ( cd "$ROOT/backend" && heavy go test ./handlers \
      -run '^(TestCreateUser2934_|TestCreateUser2766_|TestSiteMember2934_)' -count=1 -v >"$log" 2>&1 )
  GO_EXIT=$?

  token_from CASE_SA_USERS_HTTP 403 "$log"
  token_from CASE_SA_USERS_CREATES 0 "$log"
  token_from CASE_SA_BULK_HTTP 403 "$log"
  token_from CASE_SA_INVITE_SEND_HTTP 403 "$log"
  token_from CASE_SA_MEMBERS_NEW_USERS 40311 "$log"
  token_from_set CASE_SA_MEMBERS_P1_HTTP "200 201" "$log"
  token_from CASE_MA_USERS_HTTP 200 "$log"
  token_from MATRIX_CASES 6 "$log"
  token_from MATRIX_FAIL 0 "$log"
  token_from GATE_MA_NEW_USERS_HTTP 201 "$log"
  token_want GO_TEST_EXIT "$([ "$GO_EXIT" = "0" ] && echo 0 || echo "$GO_EXIT")" 0
  token_want R2_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r3: frontend pure
r3() {
  local log="$WORK/r3-node.log"
  ( cd "$ROOT/frontend-pc" && node --test tests/siteMemberEntry.test.mjs tests/staffCreateMode.test.mjs >"$log" 2>&1 )
  NODE_EXIT=$?
  # node --test prefixes child console output with "# " — normalise to bare tokens.
  sed -i 's/^# //' "$log"

  token_from ENTRY_SITE_ADMIN_CREATE 0 "$log"
  token_from ENTRY_SITE_ADMIN_MANAGE 1 "$log"
  token_from ENTRY_SITE_ADMIN_APPLY 1 "$log"
  token_from ENTRY_MERCHANT_CREATE 1 "$log"
  token_from ENTRY_SYSTEM_CREATE 1 "$log"
  token_from ENTRY_SITE_MEMBER_NONE 1 "$log"
  token_from ENTRY_UNKNOWN_CREATE 1 "$log"
  token_from APPLY_IDENTIFIER_PHONE 1 "$log"
  token_from APPLY_ROLE_DEFAULT 1 "$log"
  token_from APPLY_NOTE_OMITTED 1 "$log"
  token_from MODE_SITE_ADMIN_BLOCKED role "$log"
  token_from MODE_SITE_ADMIN_TYPE merchant_direct "$log"
  token_from MODE_MERCHANT_ADMIN_TYPE merchant_direct "$log"
  token_want NODE_TEST_EXIT "$([ "$NODE_EXIT" = "0" ] && echo 0 || echo "$NODE_EXIT")" 0
  token_want R3_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r4: wiring (static)
r4() {
  local page="$ROOT/frontend-pc/src/pages/StaffManagement.jsx"
  local modal="$ROOT/frontend-pc/src/components/SiteMemberApplyModal.jsx"
  local helper="$ROOT/frontend-pc/src/utils/siteMemberEntry.js"
  local es_log="$WORK/r4-eslint.log"

  ( cd "$ROOT/frontend-pc" && npx eslint src/pages/StaffManagement.jsx src/components/SiteMemberApplyModal.jsx \
      src/utils/siteMemberEntry.js src/utils/staffCreateMode.js >"$es_log" 2>&1 )
  ESLINT_EXIT=$?

  python3 - "$page" "$modal" "$helper" >"$WORK/r4.out" <<'PY'
import sys

page = open(sys.argv[1], encoding='utf-8').read()
modal = open(sys.argv[2], encoding='utf-8').read()
helper = open(sys.argv[3], encoding='utf-8').read()


def emit(name, ok):
    print(f"{name}={1 if ok else 0}")


emit('IMPORT_ENTRY_HELPER',
     'resolveSiteMemberEntries' in page and 'utils/siteMemberEntry' in page and 'resolveSiteMemberEntries' in helper)
# 两个创建类入口必须各自处在 canCreateStaff 门控内（精确到相邻 Button 起始行）。
emit('BULK_BUTTON_GATED', 'siteEntries.canCreateStaff && (\n              <Button\n                icon={<UploadOutlined />}' in page)
emit('CREATE_BUTTON_GATED', 'siteEntries.canCreateStaff && (\n              <Button\n                type="primary"' in page)
emit('MANAGE_ENTRY', 'siteEntries.canManageOwnSite && (' in page and '网点成员管理' in page
     and '<SiteMemberManagement' in page)
emit('APPLY_ENTRY', 'siteEntries.canApplyJoin && (' in page and '<SiteMemberApplyModal' in page
     and '申请加入' in page)
emit('APPLY_MODAL_ENDPOINT', 'invitesApi.applySiteMembership' in modal and 'buildSiteApplyPayload' in modal)
# 申请弹窗不得再引入任何「直接建号/直加成员」通道。
emit('APPLY_MODAL_NO_CREATE_CALL',
     not any(s in modal for s in ('staffApi', 'createUser', '"/users"', "'/users'", 'user_type', 'new_users')))
emit('NO_SITE_DISABLED', page.count('disabled={!meContext.siteId}') == 2
     and '「网点成员管理」「申请加入」暂不可用' in page)
# G0 负例：网点侧的 site_staff 直建路径必须已从页面消失。
emit('NO_SITE_STAFF_CREATE', page.count("user_type: 'site_staff'") == 0)
PY

  token_from IMPORT_ENTRY_HELPER 1 "$WORK/r4.out"
  token_from BULK_BUTTON_GATED 1 "$WORK/r4.out"
  token_from CREATE_BUTTON_GATED 1 "$WORK/r4.out"
  token_from MANAGE_ENTRY 1 "$WORK/r4.out"
  token_from APPLY_ENTRY 1 "$WORK/r4.out"
  token_from APPLY_MODAL_ENDPOINT 1 "$WORK/r4.out"
  token_from APPLY_MODAL_NO_CREATE_CALL 1 "$WORK/r4.out"
  token_from NO_SITE_DISABLED 1 "$WORK/r4.out"
  token_from NO_SITE_STAFF_CREATE 1 "$WORK/r4.out"
  token_want ESLINT_EXIT "$([ "$ESLINT_EXIT" = "0" ] && echo 0 || echo "$ESLINT_EXIT")" 0
  token_want R4_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r5: docs
r5() {
  local api="$ROOT/docs/spec/api/api.md"
  local ui="$ROOT/docs/spec/ui/ui.md"
  local cases="$ROOT/docs/cases/organization.md"
  local prefix_api="$WORK/r5-api-prefix.md"

  # Round-1 audit Bug 1 的红树：修前（**首个** fix(issue-2934) 提交的父提交 = claim base）
  # api.md 里参数表被章节标题截断。与 r1 同口径：fixreview 追加 fix commit 后
  # `<最新 fix>^` 已含修复，再用它当修前样本就复现不出「断表」。
  local first_fix
  first_fix="${first_fix:-$FIX_FIRST_PIN}"
  [ -n "$first_fix" ] || first_fix="$FIX_SHA"
  git show "$(git rev-parse "${first_fix}^"):docs/spec/api/api.md" >"$prefix_api" 2>/dev/null || : >"$prefix_api"

  python3 - "$api" "$ui" "$cases" "$prefix_api" >"$WORK/r5.out" <<'PY'
import sys

api = open(sys.argv[1], encoding='utf-8').read()
ui = open(sys.argv[2], encoding='utf-8').read()
cases = open(sys.argv[3], encoding='utf-8').read()
prefix_api = open(sys.argv[4], encoding='utf-8').read() if len(sys.argv) > 4 else ''

MSG = '仅商户管理员可创建/邀请，请提交申请'


def emit(name, ok):
    print(f"{name}={1 if ok else 0}")


def param_table(src):
    """§10.18.1「参数说明」后的第一张表：连续 | 行数 + 块内是否混入 ** 章节标题。"""
    anchor = src.find('**参数说明**:')
    if anchor < 0:
        return None
    lines = src[anchor:].split('\n')
    start = None
    for i, line in enumerate(lines[1:], 1):
        if line.startswith('|'):
            start = i
            break
    if start is None:
        return None
    rows = []
    for line in lines[start:]:
        if not line.startswith('|'):
            break
        rows.append(line)
    data = rows[2:] if len(rows) >= 2 else []
    heading_in_block = any(r.lstrip().startswith('**') for r in rows)
    return {'rows': len(data), 'heading': heading_in_block}


gate = api.split('**业务角色门控（#2934', 1)
gate_section = gate[1] if len(gate) > 1 else ''
emit('API_ROLE_GATE',
     bool(gate_section) and '40301' in gate_section and MSG in gate_section and 'need_apply' in gate_section)
emit('API_THREE_ENDPOINTS',
     all(ep in gate_section for ep in ('POST /api/users', 'POST /api/admin/bulk-import/accounts',
                                       'POST /api/sites/:id/invites/send')))
emit('API_SITE_MEMBERS_P1P3', '40311' in gate_section and 'new_users' in gate_section
     and 'user_ids' in gate_section)

# Round-1 audit Bug 1：参数表必须完整（12 行数据 + 表块内无 ** 章节标题）。
param = param_table(api) or {'rows': 0, 'heading': True}
emit('API_PARAM_TABLE_STRUCT', param['rows'] == 12 and not param['heading'])
# 同一断言跑在修前 api.md 上必须判红（结构性负例），否则该 token 无鉴别力。
pparam = param_table(prefix_api) or {'rows': 0, 'heading': True}
emit('API_PARAM_TABLE_PREFIX_STRUCT', pparam['rows'] == 12 and not pparam['heading'])

# §3.10：site_admin 不得再派生 site_staff（旧行已删除），改为「不提供创建入口」。
emit('UI_SITE_ADMIN_NO_CREATE',
     '| `site_admin` | 网点员工（`site_staff`）' not in ui and '不提供创建入口' in ui)

# §3.31：申请弹窗字段 = 手机号或邮箱 / 角色 / 备注，且没有「姓名」字段。
section = ui.split('### 3.31', 1)
sec = section[1] if len(section) > 1 else ''
verification = '手机号或邮箱（必填）' in sec and '备注（选填）' in sec
# 旧口径「姓名/手机号或邮箱/角色/网点/备注」必须消失；新口径显式写明「无姓名、无网点字段」。
verification = verification and '姓名/手机号或邮箱' not in ui and '无姓名' in sec
emit('UI_APPLY_MODAL_FIELDS', verification)

# Round-1 audit Bug 2：40311 的「引导提交申请」在运行时不可达（apiError 对 403 抛错），
# 文档不得再承诺引导生效，并须回链跟踪单 #2939。
emit('UI_40311_GUIDANCE_HONEST',
     '成员直加遵循 #2114' in sec and '并引导提交申请' not in sec and '#2939' in sec)

emit('CASES_O06_APPLY_ONLY',
     '网点管理员不得直接建号（#2934' in cases and MSG in cases
     and 'user_ids' in cases and '40311' in cases)
PY

  token_from API_ROLE_GATE 1 "$WORK/r5.out"
  token_from API_THREE_ENDPOINTS 1 "$WORK/r5.out"
  token_from API_SITE_MEMBERS_P1P3 1 "$WORK/r5.out"
  token_from API_PARAM_TABLE_STRUCT 1 "$WORK/r5.out"
  token_from API_PARAM_TABLE_PREFIX_STRUCT 0 "$WORK/r5.out"
  token_from UI_SITE_ADMIN_NO_CREATE 1 "$WORK/r5.out"
  token_from UI_APPLY_MODAL_FIELDS 1 "$WORK/r5.out"
  token_from UI_40311_GUIDANCE_HONEST 1 "$WORK/r5.out"
  token_from CASES_O06_APPLY_ONLY 1 "$WORK/r5.out"
  token_want DOCS_EXIT "$([ "$FAILS" = "0" ] && echo 0 || echo 1)" 0
  token_want R5_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

# ------------------------------------------------------------------ r6: build
r6() {
  local build_log="$WORK/r6-build.log" smoke_log="$WORK/r6-smoke.log"
  local pc_log="$WORK/r6-pc.log"

  ( cd "$ROOT/backend" && heavy go build ./... >"$build_log" 2>&1 )
  BUILD_EXIT=$?
  ( cd "$ROOT/backend" && heavy go test ./... -run '^$' -count=1 >"$smoke_log" 2>&1 )
  SMOKE_EXIT=$?
  local gofmt_out
  gofmt_out="$(gofmt -l \
    backend/handlers/user_role_2934.go \
    backend/handlers/user_staff.go \
    backend/handlers/bulk_import.go \
    backend/handlers/staff_invite.go \
    backend/handlers/create_user_2766_test.go \
    backend/handlers/create_user_2934_test.go \
    backend/handlers/site_member_2934_test.go 2>&1)"
  GOFMT_DIFF=$(printf '%s' "$gofmt_out" | grep -c . || true)

  ( cd "$ROOT/frontend-pc" && heavy npm run build >"$pc_log" 2>&1 )
  PC_EXIT=$?

  token_want BUILD_EXIT "$([ "$BUILD_EXIT" = "0" ] && echo 0 || echo "$BUILD_EXIT")" 0
  token_want COMPILE_SMOKE_EXIT "$([ "$SMOKE_EXIT" = "0" ] && echo 0 || echo "$SMOKE_EXIT")" 0
  token_want GOFMT_DIFF "$GOFMT_DIFF" 0
  token_want PC_BUILD "$([ "$PC_EXIT" = "0" ] && echo 0 || echo "$PC_EXIT")" 0
  token_want R6_OK "$([ "$FAILS" = "0" ] && echo 1 || echo 0)" 1
  return 0
}

case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-redgreen.txt"; run_mode r1 "$ARTIFACT" r1 ;;
  r2) ARTIFACT="$OUT_DIR/R2-role-matrix.txt"; run_mode r2 "$ARTIFACT" r2 ;;
  r3) ARTIFACT="$OUT_DIR/R3-frontend-pure.txt"; run_mode r3 "$ARTIFACT" r3 ;;
  r4) ARTIFACT="$OUT_DIR/R4-wiring-static.txt"; run_mode r4 "$ARTIFACT" r4 ;;
  r5) ARTIFACT="$OUT_DIR/R5-docs.txt"; run_mode r5 "$ARTIFACT" r5 ;;
  r6) ARTIFACT="$OUT_DIR/R6-build.txt"; run_mode r6 "$ARTIFACT" r6 ;;
esac
