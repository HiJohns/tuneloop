#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# R4: run DB removed, template kept.
set -euo pipefail
source scripts/lib-2341-env.sh
require_pg
echo "PROVENANCE $PROVENANCE"
( cd backend && go test -v ./handlers/ -run '^TestDepositTiers_2321_Single$' -count=1 -timeout 8m >/dev/null 2>&1)
RUN_EXISTS=$(psql_admin "SELECT 1 FROM pg_database WHERE datname='$TUNELOOP_TEST_DB'")
TPL_EXISTS=$(psql_admin "SELECT 1 FROM pg_database WHERE datname='tuneloop_test_template'")
test -z "$RUN_EXISTS" || { echo "run DB leaked"; exit 1; }
test -n "$TPL_EXISTS" || { echo "template missing"; exit 1; }
echo "R4 CLEAN PASS"
