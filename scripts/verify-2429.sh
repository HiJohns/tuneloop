#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# #2429：编辑员工字段规则 + org 级站点幂等 + 多网点/双身份 + 人工回执。
# 用法：bash scripts/verify-2429.sh <r1-go|r2-pc-build|r3-probe|r4-manual|r5-multisite|r6-dual>
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1-go) ART="docs/evidence/2429/R1-go.txt" ;;
  r2-pc-build) ART="docs/evidence/2429/R2-pc-build.txt" ;;
  r3-probe) ART="docs/evidence/2429/R3-probe.txt" ;;
  r4-manual) ART="docs/evidence/2429/R4-manual.md" ;;
  r5-multisite) ART="docs/evidence/2429/R5-multisite.txt" ;;
  r6-dual) ART="docs/evidence/2429/R6-dual.txt" ;;
  *) echo "usage: $0 <r1-go|r2-pc-build|r3-probe|r4-manual|r5-multisite|r6-dual>" >&2; exit 2 ;;
esac

REPO_ROOT="$(git rev-parse --show-toplevel)"; cd "$REPO_ROOT"
export PATH="/usr/local/go/bin:${PATH}"
# node 不在默认 PATH（nvm 安装）时补 v22 LTS 目录；R6 的 node --test 需要它。
if ! command -v node >/dev/null 2>&1; then
  for _node_bin in "$HOME"/.nvm/versions/node/v22*/bin; do
    [ -d "$_node_bin" ] && PATH="$_node_bin:${PATH}" && break
  done
  export PATH
fi
if [ -f "$REPO_ROOT/backend/.env" ]; then
  set -a; . "$REPO_ROOT/backend/.env"; set +a
fi
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_verify2429}"
export IAM_NAMESPACE="test-ns"
export IAM_SECRET="test-secret-1489"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export TMPDIR="${TMPDIR:-$REPO_ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$REPO_ROOT/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE" "$(dirname "$ART")"

BUILD="1.0.$(git rev-parse --short HEAD)"
COMMIT="$(git rev-parse HEAD)"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no | grep -v 'docs/evidence/2429/' || true)" ]; then
  DIRTY=true
fi
PROVENANCE="# build=$BUILD # commit=$COMMIT # dirty=$DIRTY"

case "$MODE" in
  r1-go)
    {
      echo "$PROVENANCE"
      ( cd "$REPO_ROOT/backend" && go test ./handlers/ -run 'TestUpdateUser_(SameSiteSkipsIAM|MultiSiteSameOrgSkipsIAM)_2429|TestGetStaffUser_ReturnsSiteAndDirectFlag_2429' -count=1 -v )
    } 2>&1 | tee "$ART"
    exit "${PIPESTATUS[0]}"
    ;;
  r5-multisite)
    {
      echo "$PROVENANCE"
      ( cd "$REPO_ROOT/backend" && go test ./handlers/ -run 'TestUpdateUser_MultiSiteSameOrgSkipsIAM_2429|TestGetStaffUser_MultiSiteDual_2429' -count=1 -v )
    } 2>&1 | tee "$ART"
    exit "${PIPESTATUS[0]}"
    ;;
  r6-dual)
    {
      echo "$PROVENANCE"
      ( cd "$REPO_ROOT/frontend-pc" && node --test src/utils/staffForm.test.js )
    } 2>&1 | tee "$ART"
    exit "${PIPESTATUS[0]}"
    ;;
  r2-pc-build)
    {
      echo "$PROVENANCE"
      ( cd "$REPO_ROOT/frontend-pc" && NODE_OPTIONS="--max-old-space-size=2048" npm run build )
    } 2>&1 | tee "$ART"
    exit "${PIPESTATUS[0]}"
    ;;
  r3-probe)
    {
      echo "$PROVENANCE"
      fail=0
      chk() { if eval "$1"; then echo "OK: $2"; else echo "MISSING: $2"; fail=1; fi; }
      chk "! grep -q 'siteIDChanged' backend/handlers/user_staff.go" "siteIDChanged removed"
      chk "! grep -q 'currentSiteID' backend/handlers/user_staff.go" "single-site Scan removed"
      chk "grep -q 'orgChanged := targetOrg != oldOrg' backend/handlers/user_staff.go" "org-level compare (performSiteTransfer, #2466)"
      chk "grep -q 'site_memberships' backend/handlers/user_staff.go" "memberships returned"
      chk "grep -q 'func (h \\*UserStaffHandler) GetStaffUser' backend/handlers/user_staff.go" "GetStaffUser present"
      chk "grep -q '/admin/staff/:id' backend/main.go" "route registered"
      chk "grep -q 'staffApi.getUser(id)' frontend-pc/src/pages/StaffEdit.jsx" "edit loads by id"
      chk "grep -q 'AutoComplete' frontend-pc/src/pages/StaffEdit.jsx" "position AutoComplete"
      chk "grep -q 'resolveStaffFormMode' frontend-pc/src/pages/StaffEdit.jsx" "staffForm helper used"
      chk "! grep -q 'title=\"编辑员工\"' frontend-pc/src/pages/StaffManagement.jsx" "legacy modal removed"
      [ "$fail" = "0" ] && echo "PROBE-OK" || echo "PROBE-FAIL"
      exit "$fail"
    } 2>&1 | tee "$ART"
    exit "${PIPESTATUS[0]}"
    ;;
  r4-manual)
    # 人工回执不是命令产出，但 P14（evidence-artifacts.sh）要求每个 artifact 首行为
    # `# build=… # commit=… # dirty=…`。此处由脚本幂等维护首行 provenance，
    # Owner 的核对内容与 RESULT 行保持原样、不被改写。
    {
      existing="$(cat "$ART" 2>/dev/null || true)"
      printf '%s\n' "$PROVENANCE"
      if printf '%s\n' "$existing" | head -n 1 | grep -Eq '^# build=[^ ]+ # commit=[0-9a-f]{7,40} # dirty=(true|false)$'; then
        printf '%s\n' "$existing" | tail -n +2
      else
        printf '%s\n' "$existing"
      fi
    } > "$ART.tmp" && mv "$ART.tmp" "$ART"
    if tail -5 "$ART" | grep -q '^RESULT: PASS'; then
      echo "MANUAL_OK: $ART"
      exit 0
    fi
    echo "MANUAL_PENDING: $ART（Owner 未签）"
    exit 1
    ;;
esac
