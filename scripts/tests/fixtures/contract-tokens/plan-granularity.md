# Fixture plan (granularity) — aggregate token and per-platform tokens in the
# same row without an `aggregate_of:` declaration (#2993 R4 failure mode).

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh granularity` | `scripts/tests/fixtures/contract-tokens/artifact-ok.txt` | exit 0；含 `FIXTURE_ORDER_SENSITIVE=1`、`FIXTURE_ORDER_SENSITIVE_H5=1`、`FIXTURE_ORDER_SENSITIVE_WEAPP=1` | 3 token | 聚合/分端混用不报 | dev |

## Out of Scope

- fixture only
