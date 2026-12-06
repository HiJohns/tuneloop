# Fixture plan (value mismatch) — artifact holds the right token name, wrong value

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh mismatch` | `scripts/tests/fixtures/contract-tokens/artifact-mismatch.txt` | exit 1；含 `FIXTURE_ALPHA=1`、`FIXTURE_BETA=2` | 2 token 全为期望值 | 取值不同仍判绿 | dev |

## Out of Scope

- fixture only
