# Fixture plan (multi artifact) — one row must own exactly one artifact

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh multi` | `scripts/tests/fixtures/contract-tokens/artifact-ok.txt`、`scripts/tests/fixtures/contract-tokens/artifact-miss.txt` | exit 0；含 `FIXTURE_ALPHA=1` | 1 token | 一行多产物仍判绿 | dev |

## Out of Scope

- fixture only
