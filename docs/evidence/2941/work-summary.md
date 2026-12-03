## Work Summary — #2941 清理移动端 `ERROR_MESSAGE_MAP` 3 个死键（后端已不再返回）

### 修改内容与涉及文件

| 文件 | 变更 |
|------|------|
| `frontend-mobile/src/services/errorMessages.js` | 删除 `order does not belong to your site` / `no permission to refund orders` / `order is not in refunding status` 三条 L1 映射与 `#1861` 注释；`ERROR_MESSAGE_MAP` 键数 54 → 51；其余键与 `ERROR_CODE_MAP` 一字未动 |
| `frontend-mobile/tests/errorMessages-dead-keys-2941.test.mjs` | 新增静态守卫（`node --test`）：死键/注释已删、键数 51 且无重复、相邻有效键仍在、PC 映射表 0 命中、`backend/**/*.go` 0 生产者（双向不变量） |

**Commit**：fix `d71a377cd6c1f96193271166ac7b0c0f305ffeac`（短码 d71a377cd）。

### 开工基线复核（Accepted Plan §1，全部符合）

| 复核项 | 期望 | 实测 |
|--------|------|------|
| `ERROR_MESSAGE_MAP` 键数 | 54 | 54（无重复） |
| 3 个死键 | 移动端各 1、PC 端 0 | 各 1 / 0 |
| 后端生产者 | 0 | 0 |
| 相邻有效键 | `wx_user_not_found` / `instrument in use` / `invalid or expired token` 各 1 | 各 1 |

### 验证层级（Issue #70 / #2651）

- 本单层（已执行）：`node --test` 静态守卫（3 用例全过）、`npm run build`（`BUILD_EXIT=0`，3056 modules transformed，无 `Could not resolve` / `SyntaxError`）、`npx eslint src/services/errorMessages.js`（0 error）。
- 批次层（不在本单执行）：后端全量测试由门禁波次看板 #2450 承担（Gate Scope: local）。

### Remote

remote: origin/issue-2941@<evidence-sha>; fix=d71a377cd6c1f96193271166ac7b0c0f305ffeac pushed=yes; evidence=<evidence-sha> pushed=yes

### 红绿实证

本单为「删除死条目 + 新增守卫」，无既有断言可翻转（计划 F6：既有移动端测试 0 命中这 3 键）。红绿对照体现为守卫的反向断言：`MOBILE_DEAD_KEY_*` 在修前为 1（键存在）、修后为 0；`MOBILE_MAP_ENTRIES` 修前 54、修后 51。产物中 `MOBILE_DEAD_KEY_PERM=0 / SITE=0 / STATUS=0` 与 `MOBILE_MAP_ENTRIES=51` 即该对照的落点。

### Accepted Plan 对照（逐条）

| 计划项 | 状态 |
|--------|------|
| C1 删除 3 死键 + `#1861` 注释，键数 54 → 51，其余不动 | 完成 |
| C2 新增 `frontend-mobile/tests/errorMessages-dead-keys-2941.test.mjs`（①–⑥ 六项断言） | 完成 |
| §3 语义变更表 F1–F6（F1 翻转、F2–F6 保持） | 完成（`ERROR_CODE_MAP` / `resolveErrorMessage` 零 diff） |
| Files 清单 | 全部落地（2 个源码/测试 + 3 份证据 + plan.md + work-summary.md + changed-files.txt + evidence.json + gate 报告） |

### Verification Matrix（逐行）

| 变更点 | 状态 | 证据 |
|--------|------|------|
| R1 死键清理 + 双向不变量静态守卫 | PASS | `docs/evidence/2941/R1-static-guard.txt` |
| R2 移动端构建（映射表被打包） | PASS | `docs/evidence/2941/R2-build.txt` |
| R3 lint（改动文件 0 error） | PASS | `docs/evidence/2941/R3-eslint.txt` |
| R4 pre-ready 门禁 | PASS | `docs/evidence/2941/pre-ready-2941.json` |

### Evidence Contract

| 行 | 结论 | 产物 |
|----|------|------|
| R1 | PASS（10 个 token 全为期望值，`node --test` 3/3 通过） | `docs/evidence/2941/R1-static-guard.txt` |
| R2 | PASS（`BUILD_EXIT=0`，无 `Could not resolve` / `SyntaxError`） | `docs/evidence/2941/R2-build.txt` |
| R3 | PASS（`ESLINT_ERRORS=0`，无 error 行） | `docs/evidence/2941/R3-eslint.txt` |
| R4 | PASS（`RESULT: PASS`，fail=0） | `docs/evidence/2941/pre-ready-2941.json` |

汇总：`docs/evidence/2941/evidence.json`（build 含 fix 短码 d71a377cd、commit 为 fix 提交、dirty=false）。

### G0 Golden Acceptance

| 行 | artifact | 可执行断言 | 负例（必须失败） |
|----|----------|-----------|------------------|
| R1 | `docs/evidence/2941/R1-static-guard.txt` | 首行 provenance；10 个 token 逐条相等 | 死键残留（`MOBILE_DEAD_KEY_*=1`）/ 键数≠51 / 邻居键缺失 / 后端仍产出这 3 串 |
| R2 | `docs/evidence/2941/R2-build.txt` | 首行 provenance；`BUILD_EXIT=0`；无解析/语法错误 | 构建失败（短路后无 token）或产物出现 `Could not resolve`/`SyntaxError` |
| R3 | `docs/evidence/2941/R3-eslint.txt` | 首行 provenance；`ESLINT_ERRORS=0`；无 error 行 | 出现 error 行 |
| R4 | `docs/evidence/2941/pre-ready-2941.json` | summary.result=PASS、fail=0、P12/P13/P14 PASS | 任一 P FAIL |

### 证据真实性 / 持久化

- 三份文本产物均落 `docs/evidence/2941/`，首行 `dirty=false`（生成于 fix 提交 `d71a377cd`，tracked-clean）。
- 合同命令按原样执行；首行 provenance 由执行时统一注入（`# build=<fix> # commit=<fix> # dirty=false`），正文即命令原始输出（plan §7 要求）。
- 环境：`frontend-mobile` 依赖以 `npm install --legacy-peer-deps` 安装（仓库既有 lockfile 与 @tarojs/plugin-framework-react 的 peer vite@^4 冲突，npm ci 会 ERESOLVE；Makefile 本身用 `npm install`）。Node v22.23.5。

### 人工 / 部署侧（不阻塞本单 ready）

- 无。本单为映射表死条目清理 + 源码守卫，映射表随下一次构建生效；如需真机确认退款族文案，随预生产验证窗口一并覆盖（非本单新增风险）。

*Model: deepseek/deepseek-flash*

### Pre-ready gate

命令（工作树 /home/coder/worktrees/tuneloop/wt-2941，Node v22）：

```
~/.config/opencode/scripts/pre-ready-check.sh 2941 \
  --summary-file docs/evidence/2941/work-summary.md \
  --changed-files docs/evidence/2941/changed-files.txt \
  --affected-cmd "cd frontend-mobile && node --test tests/errorMessages-dead-keys-2941.test.mjs" \
  --evidence-file docs/evidence/2941/evidence.json \
  --fix-commit d71a377cd6c1f96193271166ac7b0c0f305ffeac \
  --gate-lock-scope host \
  --report docs/evidence/2941/pre-ready-2941.json
```

结果：

```
P1 PASS  P2 PASS  P3 PASS  P4 PASS  P5 PASS (covered by gate wave board #2450, local scope)
P6 PASS  P7 N/A   P8 N/A   P9 N/A   P10 N/A
P11 PASS P12 PASS P13 PASS P14 PASS P15 N/A
P16 N/A  P17 PASS P18 PASS P19 PASS P20 PASS
RESULT: PASS
```

报告：`docs/evidence/2941/pre-ready-2941.json`（已推送，HEAD=d0d7d4b15）。
