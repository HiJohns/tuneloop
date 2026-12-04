# Fixture plan (ok) — all contract tokens present with the expected values

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh ok` | `scripts/tests/fixtures/contract-tokens/artifact-ok.txt` | exit 0；首行 provenance；含 `FIXTURE_ALPHA=1`、`FIXTURE_BETA=2`；末行 `RESULT: PASS` | 2 token 全为期望值 | 缺 token 不判红 | dev |

## Out of Scope

- fixture only
