# Fixture plan (prose) — the only exemption channel is `assert_type: prose`

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh prose` | `scripts/tests/fixtures/contract-tokens/artifact-ok.txt` | assert_type: prose；DOM 顺序与文案需人工 rubric 判定 | 人工判定 | 散文断言被静默跳过 | auditor |

## Out of Scope

- fixture only
