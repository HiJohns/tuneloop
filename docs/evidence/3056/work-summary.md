## Work Summary — #3056（Rev 1）双端排序口径收口：排序价 = 展示价（十进制 half-up）＋ 稳定序 (sn, id) 元组

- **fix commit**: e6d7e57ff03ce473924c0352fd6384d6da785bfa（fix(issue-3056): align sort price rounding and stable order across both ends）
- **branch / worktree**: issue-3056（base origin/develop = 6e75537）
- **Remote**: remote: origin/issue-3056@e6d7e57ff03c; fix=e6d7e57ff03c pushed=yes; evidence pushed=yes

### 修改内容

| 变更点 | 文件 | 改动 |
|---|---|---|
| B3 夹具边界 | `backend/testdata/public_instruments_price_sort.json` | rows 17→22：新增 SN-1/SN-10（同价 5，前缀关系）、SN-015(1.005)、SN-016(2.675)、SN-017(1.004)；`sort_modes` 按计划 §B3 人工推导重算（20 条，`fixture_version`/`order_contract_version` 保持 1，`excluded` 仍 2 条）；修正「sn 等长无前缀关系」「9.125 对齐 toFixed」两处旧注释 |
| B4 Go 契约测试 | `backend/handlers/public_instruments_sort_3047_test.go` | 镜像舍入改为十进制 half-up（`sort3047RoundHalfUpTwo`，基于 `FormatFloat('g',-1,64)` 的十进制进位），替换 math.Round(raw*100)/100；新增 FIXTURE_CASES_OK（5 行边界齐备）、PREFIX_TUPLE_OK（SN-1 紧随先于 SN-10，且证明拼接键反序）、ROUND_HALF_UP_OK（PG 侧 1.01/2.68/1.00 + 旧镜像判别位）；既有 11 个 token 全部保留 |
| B1 舍入实现 | `frontend-mobile/src/utils/pricing.js` | 新增并导出 `roundYuanHalfUpTwo(value)`：对 `String(value)`（最短往返十进制）逐位进位到 2 位，规避 `1.005*100 = 100.49999999999999`；非有限值返回 null；指数形态回退双精度 |
| B2 helper 收口 | `frontend-mobile/src/utils/homeSort.js` | `getHomeDisplayPrice` 末步改用它（其余语义不变：档位最小正价 → daily_rate_cents 回退 → ≤0 无价 → showFrom）；`compareStable` 由 `「sn|id」` 拼接改为 `(sn, id)` 元组；删除 `stableKey` |
| B5 前端证据测试 | `frontend-mobile/src/utils/homeSort3056.test.mjs` | 夹具 22 行逐件价、half-up 边界表（含 1.004 不进位、9.125、12.5、负数、非数字）、`toFixed` 判别位、客户端排序 == `sort_modes`（helper 存在时；被 #3048 删除则空真并输出 SORT_HELPER_PRESENT=0） |
| B6 API 文档口径 | `docs/spec/api/api.md` §5.1.1.1 | 第 4 条改为「排序价 = 展示价 = 十进制 half-up 2 位（PG ROUND(numeric,2)），前端用 roundYuanHalfUpTwo，禁止 toFixed」；稳定序改为「(sn,id) 两列元组，禁止拼接」并给出 SN-1/SN-10 反例；补「sort_modes 不许按实测回填」 |
| B7 证据 runner | `scripts/verify-3056.sh` | r1（一次性 PG + 生产 handler + 两次 `go test -overlay` 缺陷注入）/ r2（node --test）/ r3（§5.1.1.1 段落 + 端点注册表）；source `scripts/verify-lib.sh` + `verify_lib_finish`；重命令经 heavy-run.sh |

### 验证层级（Issue #70）

- 定向：`go test ./handlers -run '^TestPublicInstrumentsPriceSort3047$' -count=1`（14 token 全绿）、`node --test frontend-mobile/src/utils/homeSort3056.test.mjs`（4/4）、定向 ESLint（pricing.js / homeSort.js：0 error 0 warning）。
- 编译：`go build ./...` 与 `go vet ./handlers/` 通过。
- 前端回归：`frontend-mobile` 全量页面冒烟 **40 files / 223 tests 全绿**。
- 未执行（Out of Scope）：全量 `go test ./...`（Gate-Board #2450 波次）、weapp 构建（本单无 UI/产物变化）。

### 红绿实证（缺陷注入两次，均经 `go test -overlay` 换入缺陷版 public.go）

| 注入 | 判红结果 | 还原后 |
|---|---|---|
| N1 稳定键 `COALESCE(sn,'') ASC, id ASC` → `COALESCE(sn,'') \|\| '\|' \|\| id ASC` | 用例 exit 1；PREFIX_TUPLE_OK=0、ASC_MATCH=0 → NEG_CONCAT_RED=1 | 主运行 ASC_MATCH=1、PREFIX_TUPLE_OK=1 |
| N2 摘掉 `ROUND(..., 2)`（`ROUND(x)` 退化为取整） | 用例 exit 1；ROUND_HALF_UP_OK=0、PRICE_MATCH=0 → NEG_ROUND_RED=1 | 主运行 ROUND_HALF_UP_OK=1、PRICE_MATCH=1 |

前端侧判别位：`Number((1.005).toFixed(2)) === 1 ≠ 1.01`、`Number((2.675).toFixed(2)) === 2.67 ≠ 2.68`（JS_TOFIX_DIFF=1），证明「改用十进制 half-up」不是同义改写。

### Accepted Plan 对照（n/n）

| 计划项 | 状态 |
|---|---|
| B1 pricing.js 的 roundYuanHalfUpTwo | 完成 |
| B2 `getHomeDisplayPrice` 改用 + `compareStable` 元组 | 完成 |
| B3 夹具 +5 行边界 + 重算 `sort_modes` + 修注释 | 完成 |
| B4 Go 测试十进制 half-up 镜像 + 3 个新 token | 完成 |
| B5 frontend-mobile/src/utils/homeSort3056.test.mjs | 完成 |
| B6 `docs/spec/api/api.md` §5.1.1.1 | 完成 |
| B7 `scripts/verify-3056.sh`（r1/r2/r3） | 完成 |

7/7 完成。F1–F6 逐条：F1 测试内镜像改 half-up ✅｜F2 `getHomeDisplayPrice` 改 half-up ✅｜F3 `compareStable` 改元组 ✅｜F4 夹具 9.125 行注释改正 ✅｜F5 既有 page-smoke `homeSort` 用例逐条保持（未改期望值，smoke 全绿）✅｜F6 `FIXTURE_INTEGRITY` 保持（版本不 bump、excluded 2 条、rows 22）✅。

### Evidence Contract（逐行）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | `docs/evidence/3056/R1-sort-contract.txt` |
| R2 | PASS | `docs/evidence/3056/R2-js-rounding.txt` |
| R3 | PASS | `docs/evidence/3056/R3-api-doc.txt` |

`docs/evidence/3056/evidence.json`：3 行全部 pass=true、dirty=false、build=1.0.e6d7e57ff03c、commit=e6d7e57ff03c…、plan_sha256=4502bfba75f8…；`bash scripts/contract-tokens.sh --plan docs/evidence/3056/plan.md --issue 3056 --verify` → VERIFY_HIT=22、MISS=0、MISMATCH=0、VERIFY: PASS。

### G0 Golden Acceptance

| 变更点 | fixture | 入口 | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 排序契约 | `backend/testdata/public_instruments_price_sort.json`（rows=22：SN-1/SN-10 同价、1.004/1.005/2.675、既有 17 行；excluded 2） | `scripts/verify-3056.sh` r1（一次性 PG 播种 → `GetPublicInstruments`） | `docs/evidence/3056/R1-sort-contract.txt` | 两模式序列逐字等于 `sort_modes`；…3064 紧随先于 …3065；…3066=1.01 / …3067=2.68 / …3068=1.00；三段分段；类 1/2 稳定序；两次注入各自转红 | 拼接稳定键 → NEG_CONCAT_RED=0；去 ROUND → NEG_ROUND_RED=0；夹具回避边界 → FIXTURE_CASES_OK=0 |
| R2 前端口径 | 同一夹具 + `roundYuanHalfUpTwo` 边界表 | `scripts/verify-3056.sh` r2（node --test） | `docs/evidence/3056/R2-js-rounding.txt` | 逐行派生价 == 夹具值；1.005→1.01、2.675→2.68、1.004→1.00；toFixed 判别位；客户端序 == `sort_modes` | 用 toFixed → JS_ROUND_HALF_UP=0；拼接键 → JS_ORDER_OK=0 |
| R3 API 文档 | §5.1.1.1 段落 + `--extract` | `scripts/verify-3056.sh` r3 | `docs/evidence/3056/R3-api-doc.txt` | 段落含 half-up 单一权威 / 元组 / 禁止 toFixed；端点仍只有 `GET /api/public/instruments` | 出现「对齐前端…toFixed」→ API_DOC_TOFIX_CALLS=1；未写元组 → API_DOC_TIEBREAK=0 |

### Dependency Order / 验收规则

- 计划声明「依赖：无」；前置 #3047 已 done 并合入 origin/develop（`6e75537`）。
- 未修改任何验收工具/规则（`scripts/verify-lib.sh`、`scripts/contract-tokens.sh` 均未改；只新增 runner）。
- 与 #3048 的同文件重叠按 D6 处理：本单只改 `getHomeDisplayPrice` 末步舍入与 `compareStable`；#3048 若先合入并删除 `sortHomeInstruments`，B5 第 4 项自动降级为 `SORT_HELPER_PRESENT=0` 空真（当前该 helper 仍在，故实测 `SORT_HELPER_PRESENT=1`、`JS_ORDER_OK=1`）。
- 无延期项。

### 矩阵 n/n（对照计划 §4 Verification Matrix，行键逐字一致）

| 变更点 | 状态 | 证据 |
|---|---|---|
| B3+B4+B7 排序契约（夹具边界、元组稳定序、half-up、负例注入） | PASS | `docs/evidence/3056/R1-sort-contract.txt` |
| B1+B2+B5 前端价与稳定键口径 | PASS | `docs/evidence/3056/R2-js-rounding.txt` |
| B6 API 文档口径更正 | PASS | `docs/evidence/3056/R3-api-doc.txt` |

### 观察（未扩面，Out of Scope）

- `backend/handlers/public.go` 的注释仍写「比较前统一 ROUND(x, 2)，对齐前端 Number(raw.toFixed(2))」，与 D1 新口径不符。该文件按计划 Out of Scope 未改（排序表达式现状符合裁定），注释漂移留待后续文档/注释清理单处理。

### 契约三向核对

| 方向 | 内容 | 结论 |
|---|---|---|
| Plan（Accepted Plan） | D1「排序价 = 展示价 = 十进制 half-up 2 位」+ D2「稳定序 = (sn, id) 元组」+ B3 夹具边界与人工推导序列 | 实现与 B1–B7 逐项对应，无偏离 |
| API 文档 | `docs/spec/api/api.md` §5.1.1.1：第 4 条 half-up 单一权威、稳定序元组、禁止 toFixed、禁止回填 `sort_modes` | 与实现一致（R3 静态核对 + `--extract` 端点未变） |
| handler / frontend | 服务端 `publicInstrumentSortOrderSQL`（未改，现状已符合）+ 前端 `frontend-mobile/src/utils/homeSort.js` 的 getHomeDisplayPrice / compareStable | 双端同口径：夹具 22 行逐件价与两模式序列都由 R1（PG + handler）与 R2（前端模块）各自独立验证并与同一夹具逐字比对 |

### Pre-ready gate

- 命令：`~/.config/opencode/scripts/pre-ready-check.sh 3056 --summary-file docs/evidence/3056/work-summary.md --changed-files docs/evidence/3056/changed-files.txt --evidence-file docs/evidence/3056/evidence.json --report docs/evidence/3056/pre-ready-3056.json`
- 结果：`RESULT: PASS`（overall=PASS），报告：`docs/evidence/3056/pre-ready-3056.json`
- plan 快照：`docs/evidence/3056/plan.md`，plan_sha256=4502bfba75f8198af1b51650005d52b23f0ac76d1b2c6f1e29f8d298194787b3
- 关键项：P2 矩阵 3 行全覆盖 PASS；P3 证据路径均存在且持久；P5 由 Gate-Board #2450 波次承担（local scope）；P6 changed-files 全在计划 Files 内；P7 契约三向核对已补；P12 Evidence Contract 3 行与计划合同逐字一致；P13 fix + 证据已推 origin/issue-3056；P14 provenance 一致；P19 claim-base 祖先成立；P20 无本地全量套件痕迹
- P4（WARN）：未提供 `--affected-cmd`；本单定向验证由 R1（go test 定向 + 两次 overlay 注入）/R2（node --test）/R3（文档静态）承担

*Model: DeepSeek V4.1 Flash 1017*
