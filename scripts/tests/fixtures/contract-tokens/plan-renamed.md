# Fixture plan (renamed) — `FIXTURE_BETA` was renamed to `FIXTURE_GAMMA` in the contract,
# the artifact still carries the old name (exactly the #2993 failure mode).

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh renamed` | `scripts/tests/fixtures/contract-tokens/artifact-ok.txt` | exit 1；含 `FIXTURE_ALPHA=1`、`FIXTURE_GAMMA=2` | 2 token 全为期望值 | 产物仍是旧名 `FIXTURE_BETA` 仍判绿 | dev |

## Out of Scope

- fixture only
