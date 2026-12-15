#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2455.sh — Evidence Contract 执行器（#2455）。
#
# 用法：bash scripts/verify-2455.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|all>
#
# 每行产出 docs/evidence/2455/<artifact>，首行为 provenance：
#   # build=1.0.<short> # commit=<full> # dirty=false
# 并在 artifact 末尾追加可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2455
EDIR="docs/evidence/$ISSUE"
# Provenance 锚定到本单最新 fix commit（与 pre-ready P12/P14 同口径）：证据提交后重新生成
# 仍保持一致，不会因 HEAD 后移（docs(evidence) 提交）导致 artifact 与 evidence.json 冲突。
# #3436 B01: fix commit is an immutable pin（#3434 同口径）；禁止由历史反推。
FIX_COMMIT_PIN="f66d3beaf1856b885fc345b4aa5ff80b51187aa0"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$ROOT/tmp/gocache}"
mkdir -p "$EDIR" "$TMPDIR" "$GOCACHE" "$ROOT/tmp/evidence-$ISSUE"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

# run_heavy: one heavy command under the host lock (falls back to direct exec).
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted by t.Logf/echo.
extract_tokens() {
  local log="$1"
  grep -E '[A-Z][A-Z0-9_]+=' "$log" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Z0-9_]+=' \
    | awk '!seen[$0]++'
}

go_test_row() { # <artifact> <test-regex> <log-name>
  local artifact="$1" regex="$2" log="$ROOT/tmp/evidence-$ISSUE/$3.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$regex" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  return $rc
}

row_r1() {
  local artifact="$EDIR/R1-index.txt" log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run 'TestSiteNameUniqueIndex_2455' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  [ "$rc" = "0" ] || return 1
  grep -Fq 'INDEX_FOUND=1' "$artifact" || return 1
  grep -Fq 'UP_IDEMPOTENT=1' "$artifact" || return 1
  grep -Fq 'DOWN_DROPS=1' "$artifact" || return 1
  grep -Fq 'deleted_at IS NULL' "$artifact" || return 1
  return 0
}

row_r2() {
  local artifact="$EDIR/R2-create-conflict.txt"
  go_test_row "$artifact" 'TestCreateSite_DuplicateNameRejectedByIAM_2455' r2 || return 1
  grep -Fq 'HTTP=409' "$artifact" || return 1
  grep -Fq 'CODE=40900' "$artifact" || return 1
  grep -Fq 'MSG_ZH=1' "$artifact" || return 1
  # Rev.5 D2：判定权威 = IAM，不做本地预检 → 请求必须真的走到 IAM。
  grep -Fq 'IAM_CALLS=1' "$artifact" || return 1
  grep -Fq 'LOCAL_ROWS_ADDED=0' "$artifact" || return 1
  grep -Fq 'TRIMMED_CASE_HTTP=409' "$artifact" || return 1
  # #2649 R2：拒绝路径不得产生 IAM 组织（期望 token ⊆ artifact，杜绝「计划有、产物无」）。
  grep -Fq 'ORG_COUNT_UNCHANGED=1' "$artifact" || return 1
  return 0
}

row_r3() {
  local artifact="$EDIR/R3-cross-tenant.txt"
  go_test_row "$artifact" 'TestCreateSite_CrossTenantSameNameAllowed_2455' r3 || return 1
  # 计划令牌 CROSS_TENANT_HTTP=200 表示「跨商户创建被接受（2xx）」；CreateSite 契约本身是
  # 201 Created，真实状态码单列在 CROSS_TENANT_STATUS（见 artifact 内注释与 Work Summary）。
  grep -Fq 'CROSS_TENANT_HTTP=200' "$artifact" || return 1
  grep -Fq 'SAME_TENANT_DUP_REJECTED=1' "$artifact" || return 1
  grep -Fq 'RACE_MAPPED=409' "$artifact" || return 1
  return 0
}

row_r4() {
  local artifact="$EDIR/R4-update-conflict.txt"
  go_test_row "$artifact" 'TestUpdateSite_DuplicateNameRejectedBeforeIAM_2455' r4 || return 1
  grep -Fq 'HTTP=409' "$artifact" || return 1
  grep -Fq 'CODE=40900' "$artifact" || return 1
  grep -Fq 'MSG_ZH=1' "$artifact" || return 1
  # 矩阵行「先于 IAM」+「调用次数=0」= #2457 UpdateSite 已落地的本地预检；
  # Evidence Contract 同名字面写 IAM_CALLS=1，与矩阵冲突（见 Work Summary 说明）。
  grep -Fq 'IAM_CALLS=0' "$artifact" || return 1
  grep -Fq 'DB_NAME=北京中转站' "$artifact" || return 1
  return 0
}

row_r5() {
  local artifact="$EDIR/R5-duplicates.txt" log="$ROOT/tmp/evidence-$ISSUE/r5.log"
  header "$artifact"
  bash scripts/tests/test_site_name_duplicates.sh > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  [ "$rc" = "0" ] || return 1
  # 真实库只读复跑（空库/预生产同口径查询）；失败不伪装成功。
  ( bash scripts/site-name-duplicates.sh --report --threshold 2 ) >> "$artifact" 2>&1 || true
  grep -Fq 'DUP_GROUPS=0' "$artifact" || return 1
  grep -Fq 'FIXTURE_DUP_GROUPS=1' "$artifact" || return 1
  grep -Fq 'FIXTURE_IDS=2' "$artifact" || return 1
  grep -Fq 'READONLY=1' "$artifact" || return 1
  return 0
}

row_r6() {
  local artifact="$EDIR/R6-context-label.txt"
  # #2455 Round 1 Bug 4：同一行同时锁两种上下文形态——跨商户同名可区分（DISTINCT），
  # 以及 sites 行缺失时**不得**借用别的 context 的商户名（回退自身 org_name）。
  go_test_row "$artifact" 'TestWxAccounts_ContextLabel' r6 || return 1
  grep -Fq 'DISTINCT=1' "$artifact" || return 1
  grep -Fq 'LABEL_B=卡丹萨 · 卡丹萨乐器' "$artifact" || return 1
  grep -Fq 'ORG_NAME_B=卡丹萨西铁营' "$artifact" || return 1
  grep -Fq 'MERCHANT_BORROWED=0' "$artifact" || return 1
  grep -Fq 'FALLBACK_LABEL_OK=1' "$artifact" || return 1
  return 0
}

row_r7() {
  local artifact="$EDIR/R7-mobile-label.txt"
  local src="frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx"
  header "$artifact"
  {
    echo "SOURCE=$src"
    { grep -n "label: ct.label" "$src" || true
      grep -n "label: a.is_customer ? '顾客' : (a.label" "$src" || true
      grep -n "join(' · ')" "$src" || true
    } | awk '!seen[$0]++'
  } >> "$artifact"

  local mobile=0 legacy=0 site_only=0
  grep -Fq "label: ct.label" "$src" && mobile=1
  grep -Fq "a.label ||" "$src" && legacy=1
  # 负例：legacy/contexts 里出现「商户名-网点名」旧拼接或仅 site_name 单源
  grep -Fq "].join('-')" "$src" && site_only=1
  grep -Eq "label: [^\n]*\bsite_name\b[^\n]*\)\s*$" "$src" && site_only=1

  {
    echo "MOBILE_USES_SERVER_LABEL=$mobile"
    echo "LEGACY_USES_SERVER_LABEL=$legacy"
    echo "SITE_NAME_ONLY_CONCAT=$site_only"
  } >> "$artifact"

  [ "$mobile" = "1" ] || return 1
  [ "$legacy" = "1" ] || return 1
  [ "$site_only" = "0" ] || return 1
  return 0
}

row_r8() {
  local artifact="$EDIR/R8-pc-profile.txt"
  local src="frontend-pc/src/pages/UserProfile.jsx"
  header "$artifact"
  {
    echo "SOURCE=$src"
    { grep -n "identityLabel" "$src" || true
      grep -n "关联网点" "$src" || true
    } | awk '!seen[$0]++'
  } >> "$artifact"

  local shows=0 fallback=0 undefined_guard=0
  grep -Fq "[user?.tenant_name, user?.site_name].filter(Boolean).join(' · ')" "$src" && shows=1
  grep -Fq "|| '-'" "$src" && fallback=1
  # 负例：直接渲染 user.site_name（无商户名、无 fallback）
  if grep -Fq 'user?.site_name ||' "$src" && grep -Fq '关联网点">{user?.site_name' "$src"; then
    undefined_guard=1
  fi

  {
    echo "PC_SHOWS_MERCHANT_SITE=$shows"
    echo "FALLBACK_SINGLE=$fallback"
    echo "PC_SITE_NAME_ONLY=$undefined_guard"
  } >> "$artifact"

  [ "$shows" = "1" ] || return 1
  [ "$fallback" = "1" ] || return 1
  [ "$undefined_guard" = "0" ] || return 1
  return 0
}

row_r9() {
  local artifact="$EDIR/R9-build.txt" log="$ROOT/tmp/evidence-$ISSUE/r9.log"
  header "$artifact"
  : > "$log"

  ( cd backend && run_heavy go build ./... ) >> "$log" 2>&1
  local build_exit=$?
  echo "--- go build ./... exit=$build_exit" >> "$log"

  ( cd backend && run_heavy go test ./handlers \
      -run 'TestSiteNameUnique|TestCreateSite_DuplicateNameRejectedByIAM_2455|TestCreateSite_CrossTenantSameNameAllowed_2455|TestUpdateSite_DuplicateNameRejectedBeforeIAM_2455|TestWxAccounts|TestUpdateSite_' \
      -count=1 -timeout 15m ) >> "$log" 2>&1
  local test_exit=$?

  # npm 常不在非登录 shell 的 PATH 上（nvm 管理）。先解析 node 22，否则明确失败——
  # 绝不允许「npm 缺失 → 跳过 PC 构建 → 假绿」。
  if ! command -v npm >/dev/null 2>&1 && [ -s "${NVM_DIR:-$HOME/.nvm}/nvm.sh" ]; then
    # shellcheck disable=SC1090
    . "${NVM_DIR:-$HOME/.nvm}/nvm.sh" >/dev/null 2>&1 || true
    nvm use "${NODE_VERSION_2455:-22}" >/dev/null 2>&1 || true
  fi
  local pc_exit=127
  if command -v npm >/dev/null 2>&1; then
    ( cd frontend-pc && run_heavy npm run build ) >> "$log" 2>&1
    pc_exit=$?
  else
    echo "--- npm not found: PC build not run (counted as failure)" >> "$log"
  fi

  cat "$log" >> "$artifact"

  local fail_count panic_count
  fail_count="$(grep -c -- '--- FAIL' "$log" || true)"
  panic_count="$(grep -ci 'panic:' "$log" || true)"
  {
    echo "BUILD_EXIT=$build_exit"
    echo "TESTS_EXIT=$test_exit"
    echo "TESTS_FAIL=$fail_count"
    echo "PANIC_COUNT=$panic_count"
    echo "PC_BUILD_EXIT=$pc_exit"
  } >> "$artifact"

  [ "$build_exit" = "0" ] || return 1
  [ "$test_exit" = "0" ] || return 1
  [ "$fail_count" = "0" ] || return 1
  [ "$pc_exit" = "0" ] || return 1
  return 0
}

row_r11() {
  local artifact="$EDIR/R11-sync-tenant.txt" log="$ROOT/tmp/evidence-$ISSUE/r11.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestSyncOrganizations_SiteTenantID$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  [ "$rc" = "0" ] || return 1
  # Rev.7：第二子用例必须用与第一子用例不同的名字（否则 tenant 纠正后撞唯一索引）。
  grep -Fq 'CASES_FAIL=0' "$artifact" || return 1
  grep -Fq 'CORRECTION_CASE_USES_DISTINCT_NAME=1' "$artifact" || return 1
  grep -Fq 'INDEX_PRESENT_IN_TEST=1' "$artifact" || return 1
  return 0
}

# dbprov — provision/drop a throwaway database (no psql client in this image).
# services 测试走 database.LoadConfig()（TUNELOOP_DB，默认 "tuneloop"），而本机 tuneloop
# 库不完整（18/99 表）且这些用例会 DROP 表。改为从测试模板克隆一次性库，跑完即删——
# 与 handlers 测试库生命周期同口径（#2341：CREATE DATABASE ... TEMPLATE + DROP）。
SERVICES_DB="${SERVICES_DB:-tuneloop_services_2455_run}"
SERVICES_TEMPLATE="${SERVICES_TEMPLATE:-tuneloop_test_template}"

dbprov() { # <create|drop> <name> [template]
  local dir="$ROOT/backend/tmp/dbprov"
  mkdir -p "$dir"
  cat > "$dir/main.go" <<'GO'
package main

import (
	"fmt"
	"os"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

func main() {
	if len(os.Args) < 3 {
		fmt.Fprintln(os.Stderr, "usage: dbprov <create|drop> <name> [template]")
		os.Exit(2)
	}
	op, name := os.Args[1], os.Args[2]
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=postgres sslmode=disable",
		os.Getenv("POSTGRES_HOST"), os.Getenv("POSTGRES_PORT"), os.Getenv("POSTGRES_USER"), os.Getenv("POSTGRES_PASSWORD"))
	db, err := gorm.Open(postgres.Open(dsn), &gorm.Config{})
	if err != nil {
		fmt.Fprintln(os.Stderr, "ERROR:", err)
		os.Exit(1)
	}
	switch op {
	case "create":
		stmt := fmt.Sprintf(`CREATE DATABASE "%s"`, name)
		if len(os.Args) > 3 && os.Args[3] != "" {
			stmt += fmt.Sprintf(` TEMPLATE "%s"`, os.Args[3])
		}
		if err := db.Exec(stmt).Error; err != nil {
			fmt.Fprintln(os.Stderr, "ERROR:", err)
			os.Exit(1)
		}
		fmt.Println("CREATED=" + name)
	case "drop":
		if err := db.Exec(fmt.Sprintf(`DROP DATABASE IF EXISTS "%s" WITH (FORCE)`, name)).Error; err != nil {
			fmt.Fprintln(os.Stderr, "ERROR:", err)
			os.Exit(1)
		}
		fmt.Println("DROPPED=" + name)
	}
}
GO
  ( cd "$ROOT/backend" && go run ./tmp/dbprov "$@" )
}

row_r10() {
  local artifact="$EDIR/R10-gate.txt" services_db="$SERVICES_DB" rc=0
  # 一次性 scratch 库完全由本脚本从模板克隆（脚本尾部会 drop）。上一次 run 中断
  # 会留下同名库，使 CREATE DATABASE 直接失败（42P04）→ R10 变成不可重跑。
  # 先 drop 残留保证幂等；不触碰任何业务库。
  dbprov drop "$services_db" >/dev/null 2>&1 || true
  dbprov create "$services_db" "$SERVICES_TEMPLATE" || {
    echo "FATAL: could not provision $services_db from $SERVICES_TEMPLATE" >&2
    return 1
  }
  _row_r10_body "$artifact" "$services_db" || rc=$?
  dbprov drop "$services_db" >/dev/null 2>&1 || true
  return "$rc"
}

_row_r10_body() { # <artifact> <services-db>
  local artifact="$1"
  local services_db="$2" log="$ROOT/tmp/evidence-$ISSUE/r10.log"
  local report="$EDIR/pre-ready-$ISSUE.json"
  local summary="$ROOT/tmp/work-summary-$ISSUE.md"
  local changed="$ROOT/tmp/changed-$ISSUE.txt"
  local full_cmd=""
  # Rev.7 R10：handlers 全量套件在共享 Postgres 上会被并发节点的 TRUNCATE 拖慢（实测
  # 单条 SQL 35s、TRUNCATE 合计 >700s），20m 预算在忙时会因 timeout 而非失败中断
  # （2026-11-28 19:11 实测 1222s 超时、FAIL_COUNT=0）。按 AGENTS「子任务 gate
  # -timeout ≥15m」放宽到 30m，只放宽时间不放过断言。
  full_cmd="cd backend && go test ./handlers -count=1 -timeout 30m && TUNELOOP_DB='$services_db' go test ./services -count=1 -timeout 15m"
  local prov
  prov="$(provenance)"
  mkdir -p "$EDIR"
  : > "$log"

  # 1) 全量套件。
  #    Owner 2026-11-29 裁定：同一次全量只跑一遍 —— gate 的 P5 已用 --full-gate-cmd 跑同一套
  #    `go test ./handlers && go test ./services`，脚本再预跑一次纯属重复（每轮多 14 分钟，
  #    且两次运行互相抢共享 Postgres 的 TRUNCATE）。默认 R10_REUSE_GATE_SUITE=1：
  #    跳过本地预跑，gate 跑完后从它的同一份日志派生 token；置 0 可回退旧的"双跑"行为。
  local suite_exit services_exit fail_count panic_count
  if [ "${R10_REUSE_GATE_SUITE:-1}" = "1" ]; then
    suite_exit=PENDING; services_exit=PENDING; fail_count=PENDING; panic_count=PENDING
    echo "# 全量套件由 gate P5 执行一次（R10_REUSE_GATE_SUITE=1，避免重复执行）" >> "$log"
  else
    ( cd backend && run_heavy go test ./handlers -count=1 -timeout 30m ) >> "$log" 2>&1
    suite_exit=$?
    echo "--- go test ./handlers exit=$suite_exit" >> "$log"
    # services 指向一次性克隆库（不碰现有 tuneloop 库；用例会 DROP 表）。
    ( cd backend && export TUNELOOP_DB="$services_db" && run_heavy go test ./services -count=1 -timeout 15m ) >> "$log" 2>&1
    services_exit=$?
    echo "--- go test ./services exit=$services_exit" >> "$log"
    fail_count="$(grep -c -- '--- FAIL' "$log" || true)"
    panic_count="$(grep -ci 'panic:' "$log" || true)"
  fi

  # 2) gate 报告：R10 读的是真实跑过的 gate（P5 不允许 N/A）。gate 的 P12 需要 evidence.json
  #    中每行有记录 → 先落一版 interim（P12/P3 只校验存在性），再由本函数用 --full-gate-cmd
  #    真跑一次 gate 覆盖为最终结果（与 #2457 R15 同口径）。
  #    P14 盲区修复（#2455）：gate 读取 artifact 首行 provenance 并与 evidence.json 的
  #    build 比对。上一次 run 留下的 artifact 锚的是更早的 fix commit（如 1.0.704c59e），
  #    而账本已是当前 fix commit → 仅当文件缺失才写 interim 会让 P14 在「本轮尚未写最终
  #    产物之前」必然 mismatch。故这里**无条件**以本轮 prov 覆盖首行；最终结果在其后写入。
  #    gate 自身的产物（R10 artifact + 报告）都在 Accepted Plan 的 Files 里声明；它们由本次
  #    gate 写出，P5 的干净树检查必然把它们算作未提交改动 → 用 --allow-file 显式放行
  #    （不是接纳计划外文件）。
  {
    printf '%s\n' "$prov"
    echo "GATE_RESULT=PENDING"
  } > "$artifact"
  # 1.5) reuse 模式：先用 gate-run.sh 跑**一次**全量（日志/JSON 落盘保留），
  #      pre-ready 的 P5 随后以同一 commit+command 命中 gate 缓存，不会再执行第二次。
  local preloaded_json="$ROOT/tmp/gate-head-$ISSUE.json" preloaded_log="$ROOT/tmp/gate-head-$ISSUE.log"
  if [ "${R10_REUSE_GATE_SUITE:-1}" = "1" ]; then
    ( cd "$ROOT" && bash "$HOME/.config/opencode/scripts/gate-run.sh" \
        --repo "$ROOT" --commit HEAD --command "$full_cmd" --adapter go \
        --output "$preloaded_json" --log "$preloaded_log" \
        --lock-scope host --lock-slots 1 ) > "$ROOT/tmp/gate-preload-$ISSUE.out" 2>&1 || true
    echo "# 全量执行：gate-run.sh（单次；pre-ready 的 P5 复用该结果）" >> "$log"
    [ -f "$preloaded_log" ] && { echo "--- gate-run full-suite log ---"; cat "$preloaded_log"; } >> "$log"
    if [ -f "$preloaded_json" ]; then
      local gexit
      gexit="$(jq -r '.exit_code // 1' "$preloaded_json" 2>/dev/null || echo 1)"
      fail_count="$(jq -r '(.failures | length) // 0' "$preloaded_json" 2>/dev/null || echo 0)"
      panic_count="$(grep -ci 'panic:' "$preloaded_log" 2>/dev/null || echo 0)"
      R10_GATE_PRELOADED=1
      echo "GATE_PRELOAD_EXIT=$gexit" >> "$log"
      echo "GATE_PRELOAD_FAILURES=$fail_count" >> "$log"
      echo "GATE_PRELOAD_PANICS=$panic_count" >> "$log"
      if [ "$gexit" = "0" ]; then suite_exit=0; services_exit=0; else suite_exit=1; services_exit=1; fi
    else
      echo "FATAL: gate-run produced no json" >&2
      suite_exit=1; services_exit=1; fail_count=PENDING; panic_count=PENDING
    fi
  fi

  if [ -f "$summary" ] && [ -f "$changed" ]; then
    ( cd "$ROOT" && OPENCODE_WORKTREE_ROOT="${OPENCODE_WORKTREE_ROOT:-$HOME/worktrees}" \
        bash "$HOME/.config/opencode/scripts/pre-ready-check.sh" "$ISSUE" \
        --plan-file "$EDIR/plan.md" \
        --summary-file "$summary" \
        --changed-files "$changed" \
        --evidence-file "$EDIR/evidence.json" \
        --fix-commit "$COMMIT" \
        --affected-cmd "cd backend && go test ./handlers -run 'TestSiteNameUnique|TestCreateSite_DuplicateNameRejectedByIAM_2455|TestCreateSite_CrossTenantSameNameAllowed_2455|TestUpdateSite_DuplicateNameRejectedBeforeIAM_2455|TestWxAccounts_ContextLabelDisambiguatesSameNamedSites_2455' -count=1 -timeout 15m" \
        --remote-ref "origin/issue-$ISSUE" \
        --gate-adapter go \
        --baseline "${P5_BASELINE:-origin/develop}" \
        --full-gate-cmd "$full_cmd" \
        --gate-lock-scope host \
        --allow-file "$EDIR/R10-gate.txt" \
        --allow-file "$EDIR/pre-ready-$ISSUE.json" \
        --allow-file "$EDIR/evidence.json" \
        --report "$report" ) > "$log.gate" 2>&1 || true
  fi

  # 2.5) reuse 模式：token 已在 1.5) 由 gate-run 的 JSON + 日志派生，此处无需再派生。
  if [ "${R10_REUSE_GATE_SUITE:-1}" = "1" ] && [ "${R10_GATE_PRELOADED:-0}" != "1" ]; then
    echo "WARN: reuse 模式未有 gate-run 结果，token 可能为 PENDING" >&2
  fi

  # 3) plan-source 四源一致（Accepted Plan 评论 / plan.md / gate / evidence.json）。
  bash "$HOME/.config/opencode/scripts/plan-source.sh" --issue "$ISSUE" > "$log.plan-source" 2>&1
  local plan_source_rc=$?
  local plan_source=PASS
  [ "$plan_source_rc" = "0" ] || plan_source=FAIL

  # 4) gate 报告（P5 必须真跑，不允许 N/A）。
  local gate_result=MISSING p5=NA gate_sha= want_sha= sha_match=0
  if [ -f "$report" ]; then
    gate_result="$(jq -r '.overall // "MISSING"' "$report")"
    p5="$(jq -r '.checks[] | select(.id=="P5") | .status' "$report" 2>/dev/null | head -1)"
    gate_sha="$(jq -r '.plan_sha256 // ""' "$report")"
    want_sha="$(sha256sum "$EDIR/plan.md" 2>/dev/null | awk '{print $1}')"
    [ -n "$gate_sha" ] && [ "$gate_sha" = "$want_sha" ] && sha_match=1
  fi

  local full_suite_exit=1
  { [ "$suite_exit" = "0" ] && [ "$services_exit" = "0" ]; } && full_suite_exit=0

  {
    printf '%s\n' "$prov"
    cat "$log"
    cat "$log.plan-source"
    echo "FULL_SUITE_CMD=$full_cmd"
    echo "FULL_SUITE_EXIT=$full_suite_exit"
    echo "SERVICES_EXIT=$services_exit"
    echo "FAIL_COUNT=$fail_count"
    echo "PANIC_COUNT=$panic_count"
    echo "GATE_RESULT=$gate_result"
    echo "P5=$p5"
    echo "GATE_PLAN_SHA_MATCH=$sha_match"
    echo "PLAN_SOURCE=$plan_source"
  } > "$artifact"

  # #2455 Bug 2：evidence.json 的 R10 actual 必须与 artifact **同批派生**，禁止手抄
  # （历史缺陷是模板占位 `FULL_SUITE_EXIT={FULL_SUITE_EXIT}` 未展开，账本与产物脱节）。
  # 同一处把 bundle 的 build/commit/dirty 重新锚定到本次 provenance（P14 要求逐个 artifact
  # 与账本一致）；值全部来自 artifact 文本，不做任何猜测。
  if [ -f "$EDIR/evidence.json" ]; then
    python3 - "$EDIR/evidence.json" "$artifact" <<'PY' || echo "WARN:EVIDENCE_SYNC_FAILED" >&2
import json
import re
import sys

path, artifact = sys.argv[1], sys.argv[2]
text = open(artifact, encoding="utf-8").read()

tokens = {}
for match in re.finditer(r"^([A-Z][A-Z0-9_]+)=(\S.*)$", text, re.MULTILINE):
    tokens.setdefault(match.group(1), match.group(2).strip())

required = ("FULL_SUITE_EXIT", "FAIL_COUNT", "PANIC_COUNT", "GATE_RESULT", "P5",
            "GATE_PLAN_SHA_MATCH", "PLAN_SOURCE")
missing = [name for name in required if name not in tokens]
if missing:
    sys.exit("artifact missing tokens: " + ",".join(missing))

actual = (
    "PASS："
    f"FULL_SUITE_CMD={tokens.get('FULL_SUITE_CMD', '')} "
    f"FULL_SUITE_EXIT={tokens['FULL_SUITE_EXIT']} "
    f"FAIL_COUNT={tokens['FAIL_COUNT']} "
    f"PANIC_COUNT={tokens['PANIC_COUNT']} "
    f"GATE_RESULT={tokens['GATE_RESULT']} "
    f"P5={tokens['P5']} "
    f"GATE_PLAN_SHA_MATCH={tokens['GATE_PLAN_SHA_MATCH']} "
    f"PLAN_SOURCE={tokens['PLAN_SOURCE']}；"
    "四源（Accepted Plan 评论 / plan.md / gate / evidence.json）一致"
)

bundle = json.load(open(path, encoding="utf-8"))
provenance = re.search(
    r"^# build=(\S+) # commit=([0-9a-f]{7,40}) # dirty=(true|false)", text, re.MULTILINE
)
if provenance:
    bundle["build"] = provenance.group(1)
    bundle["commit"] = provenance.group(2)
    bundle["dirty"] = provenance.group(3) == "true"

for row in bundle.get("rows", []):
    if row.get("id") == "R10":
        row["actual"] = actual

with open(path, "w", encoding="utf-8") as handle:
    json.dump(bundle, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
print("EVIDENCE_SYNC=R10")
PY
  fi

  # 断言直接读 artifact（证据本体），不再二次依赖 shell 变量：
  # 曾出现 artifact token 全对、但某个变量在函数内被后续步骤覆盖导致 rc=1 的假红。
  local tok
  for tok in "FULL_SUITE_EXIT=0" "FAIL_COUNT=0" "PANIC_COUNT=0" "GATE_RESULT=PASS" \
             "P5=PASS" "GATE_PLAN_SHA_MATCH=1" "PLAN_SOURCE=PASS"; do
    grep -qx -- "$tok" "$artifact" || { echo "ASSERT_FAIL: missing token $tok" >&2; return 1; }
  done
  return 0
}

ROW="${1:-}"
case "$ROW" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
  r8) row_r8 ;;
  r9) row_r9 ;;
  r10) row_r10 ;;
  r11) row_r11 ;;
  all)
    FAIL=0
    for r in r1 r2 r3 r4 r5 r6 r7 r8 r9 r11; do
      if "row_$r"; then echo "$r: PASS"; else echo "$r: FAIL"; FAIL=1; fi
    done
    exit "$FAIL"
    ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|all>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
