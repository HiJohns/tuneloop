## Work Summary — #3048（Rev 1）首页价格模式切换服务端排序 + 50/页无限滚动 + 口径文档

- **fix commit**: 2076da747b4c68d64b680ce64905b11331fb5a42（fix(issue-3048): home price sort via server sort= + 50/page paging）
- **branch / worktree**: issue-3048（base origin/develop = 825c2cb31，含依赖 #3047 的合入）
- **Remote**: remote: origin/issue-3048@2076da747b4c; fix=2076da747b4c pushed=yes; evidence=3e67d136e pushed=yes

### 修改内容

| 变更点 | 文件 | 改动 |
|---|---|---|
| B1 口径文档先行（D6） | `docs/spec/ui/ui.md`、`docs/topics/frontpage.md`、`docs/cases/h5-weapp-differences.md` | 首页「数据」行 → 服务端 sort=price_asc\|price_desc + 50/页无限滚动；§2.6 重写「取数与分页 / 排序归属 / 实例缓存」；A21「全量拉取」→「服务端排序取数」 |
| B2 契约层收敛（D1） | `frontend-mobile/src/utils/homeSort.js` | SORT_PAGE_SIZE 100→50；新增 SORT_QUERY（mode → price_asc/price_desc）；删除 planPriceFetchPages、sortHomeInstruments（客户端第二套排序退役）；把 pricing 的 import 改为显式扩展名 `frontend-mobile/src/utils/pricing.js`（供 node --test 的 ESM 探测导入） |
| B3 缓存键含 mode（D3） | `frontend-mobile/src/utils/homeListCache.js` | homeListCacheKey({tenant,categoryId,sort}) → tenant\|category_id\|sort；默认模式 sort 为空 → 保持旧形态 tenant\|category_id（既有 `frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx` 断言不回退） |
| B4 H5 取数与切换 | `frontend-mobile/src/pages/Home.jsx` | 删除 fetchAllSorted / fullInstrumentsRef；默认与价格模式共用一条分页取数（带 sort）；loadMore 价格模式同样生效；切换先读实例缓存（命中 0 请求、恢复 page/hasMore）否则取第 1 页；失败保留原列表 + toast + 标签回滚 |
| B5 weapp 同构 | `frontend-mobile/src/pages-weapp/Home.jsx` | 与 B4 逐条同构（回顶仍走 resetHomeListScroll；useDidShow 非首次先 clear() 再重取） |
| B6 测试翻转（F1–F9） | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx`、`frontend-mobile/src/utils/homeSort3048.test.mjs` | 删除页计划/客户端排序用例；改为「1 请求 + sort= + pageSize=50」「服务端序列 == DOM」「缓存键含 mode」「返回/重挂载失效」「顺序来源反证」；新增夹具对照纯函数测试（逐件展示价 + 缓存键 + 死 helper 扫描） |
| B7 证据 runner | `scripts/verify-3048.sh` | r1–r4，source scripts/verify-lib.sh + verify_lib_finish；重命令经 heavy-run.sh（host 锁只覆盖单条命令）；Node 固定 v22 |

### 验证层级（Issue #70）

- 本单为子任务（Parent: #2995），按计划只跑**定向**验证：node --test（homeSort3048.test.mjs）、vitest（home-sort.test.jsx）、定向 ESLint。
- 额外补充：在 `frontend-mobile` 下跑全量页面冒烟 npm run smoke → **40 files / 220 tests 全绿**，确认改动未波及其它页面。
- **未执行**（计划 Out of Scope，由 Gate-Board #2450 波次承担）：npm run build:weapp 与 weapp 产物探针、全量 go build/test（本单未改后端）、真机 ≤1.0s（Owner 预生产 HAR 回评，D7）。

### 红绿实证（负例逐条可执行）

| 负例 | 注入 | 判红结果 | 还原后 |
|---|---|---|---|
| N1（R1） | `docs/spec/ui/ui.md`「数据」行退回「全量 100/页」 | UI_DOC_NEW=0、UI_DOC_STALE=1 | UI_DOC_NEW=1、UI_DOC_STALE=0 |
| N2（R2） | `frontend-mobile/src/utils/homeSort.js` 追加 export function sortHomeInstruments(...) | DEAD_HELPERS=1 | DEAD_HELPERS=0 |
| N3（R3） | homeListCacheKey 忽略 sort（直接 return base） | R4_CACHE_OTHER_MODE=1（asc/desc 互相命中） | R4_CACHE_OTHER_MODE=0 |
| N4（R4） | `frontend-mobile/src/pages/Home.jsx` 注入 undefinedProbeIdentifier | ESLINT_NO_UNDEF=1 | ESLINT_NO_UNDEF=0 |

> N3 是一次真实缺陷复现：证明 R4_CACHE_OTHER_MODE 对「缓存键不含 mode」确有区分力（否则该 token 恒 0 无意义）。

### Accepted Plan 对照（n/n）

| 计划项 | 状态 |
|---|---|
| B1 文档三处翻转（同批提交） | 完成 |
| B2 homeSort 契约层：50 / SORT_QUERY / 删两个 helper | 完成 |
| B3 homeListCache 键含 mode | 完成 |
| B4 H5 统一分页 + 缓存 + 失败回滚 | 完成 |
| B5 weapp 同构 | 完成 |
| B6 F1–F9 翻转 + homeSort3048.test.mjs | 完成 |
| B7 scripts/verify-3048.sh（r1–r4，verify-lib） | 完成 |

8/8 完成。F1–F9 逐条：F1 删除页计划用例 ✅｜F2 删除客户端排序用例 ✅｜F3 价格模式 1 请求 ✅｜F4 首屏失败回滚 ✅｜F5 缓存键含 mode ✅｜F6 失效语义保持 ✅｜F7 顺序来自服务端 ✅｜F8 pageSize=50 ✅｜F9 fetch mock 以 sort= 识别价格模式 ✅。F10/F11：三份文档翻转 ✅；三态胶囊 52×32、回顶、跨分类保留、重挂载恢复、11 键裁剪、默认模式 50/页 —— 逐条保持（未改样式/文案/尺寸）✅。

### Evidence Contract（逐行）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | `docs/evidence/3048/R1-doc-contract.txt` |
| R2 | PASS | `docs/evidence/3048/R2-js-contract.txt` |
| R3 | PASS | `docs/evidence/3048/R3-ui-home-sort.txt` |
| R4 | PASS | `docs/evidence/3048/R4-eslint.txt` |

`docs/evidence/3048/evidence.json`：4 行全部 pass=true、dirty=false、build=1.0.2076da747b4c、commit=2076da747b4c…、plan_sha256=bea9e136dbde…；`scripts/contract-tokens.sh --plan docs/evidence/3048/plan.md --issue 3048 --verify` → VERIFY_HIT=23、MISS=0、MISMATCH=0、VERIFY: PASS。

> 说明：verify_lib_finish 对账**整份合同**（四行产物都要在），因此首次 sweep 时后三行尚不存在 → 首轮 RESULT: FAIL 属预期；四份产物齐备后第二次 sweep 四行均 RESULT: PASS，最终落盘的是 PASS 版本。

### G0 Golden Acceptance

| 变更点 | fixture | 入口 | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 文档 | 三份文档目标段落 | `scripts/verify-3048.sh` r1 | `docs/evidence/3048/R1-doc-contract.txt` | 6 token 命中 + RESULT: PASS | 任一文档未改 / 旧句残留 |
| R2 契约层 | `backend/testdata/public_instruments_price_sort.json`（17 行） | `scripts/verify-3048.sh` r2 | `docs/evidence/3048/R2-js-contract.txt` | FIXTURE_ROWS=17、id 集合一致、逐行价相等、键随 mode 变、死 helper 0 | 重新导出 helper / 键忽略 mode |
| R3 渲染交互 | mock 服务端按 sort 返回序列 + 首屏 500 注入 | `scripts/verify-3048.sh` r3 | `docs/evidence/3048/R3-ui-home-sort.txt` | 11 token 命中（含 R1_PAGE_SIZE=50、RENDER_TOKENS=1、VITEST_EXIT=0） | 3 请求 / 缺 sort / 跨 mode 命中缓存 / weapp 不同步 / 无 render 断言 |
| R4 静态质量 | 4 个改动源文件 | `scripts/verify-3048.sh` r4 | `docs/evidence/3048/R4-eslint.txt` | ESLINT_NO_UNDEF=0、ESLINT_EXIT=0 | 注入未定义标识符 |

### Dependency Order / 验收规则

- 前置 #3047（S2a 服务端排序 + 共享夹具）已 status:done 并合入 origin/develop（825c2cb31 Merge PR #3057）；本单只**只读**消费其夹具，未复制、未改后端（Out of Scope 遵守）。
- 未修改任何验收工具/规则（`scripts/verify-lib.sh`、`scripts/contract-tokens.sh` 均未改；本单只新增 runner）。
- 无延期项：真机 ≤1.0s 按 D7 由 Owner 回评，不属本单矩阵行。

### 矩阵 n/n（对照计划 §4 Verification Matrix，行键逐字一致）

| 变更点 | 状态 | 证据 |
|---|---|---|
| B1 口径文档翻转 | PASS | `docs/evidence/3048/R1-doc-contract.txt` |
| B2+B3 契约层收敛（删死 helper、价展示对齐夹具、缓存键含 mode） | PASS | `docs/evidence/3048/R2-js-contract.txt` |
| B4+B5+B6 H5/weapp 交互与渲染（价格模式 1 请求、排序切换、缓存、回滚、回顶） | PASS | `docs/evidence/3048/R3-ui-home-sort.txt` |
| B2+B4+B5 静态质量 | PASS | `docs/evidence/3048/R4-eslint.txt` |

四行全部 PASS，无风险状态行；四行证据各自独立产物，未复用。

### 证据真实性 / 持久化

- 四份 artifact 均由 fix commit 2076da747b4c 的干净树生成（首行 dirty=false），首行 provenance + 次行 GENERATED_AT_HEAD + 末行 RESULT: PASS。
- 证据全部落在仓库内 docs/evidence 目录；临时目录只承载 runner 的中间日志（每次运行自清理），从未作为证据路径。

### Pre-ready gate

- 命令：`~/.config/opencode/scripts/pre-ready-check.sh 3048 --summary-file docs/evidence/3048/work-summary.md --changed-files docs/evidence/3048/changed-files.txt --evidence-file docs/evidence/3048/evidence.json --report docs/evidence/3048/pre-ready-3048.json`
- 结果：`RESULT: PASS`（overall=PASS），报告：`docs/evidence/3048/pre-ready-3048.json`
- plan 快照：`docs/evidence/3048/plan.md`，plan_sha256=bea9e136dbdeb760bc481b3d60df5bb59ca76ef2c564f29a8a2497fdff35a728（Accepted Plan 评论 IC_kwDORm6ATM8AAAABueHGhA）
- 关键项：P2 矩阵 4 行全覆盖 PASS；P3 证据路径均存在且持久；P6 changed-files 均在计划 Files 内；P11 fix commit 为 HEAD 祖先且工作在隔离 worktree；P12 Evidence Contract 4 行齐全；P13 fix + 证据已在 origin/issue-3048；P14 provenance 与 evidence 一致；P19 claim-base 祖先成立；P20 无本地全量套件痕迹
- P4（WARN）：未提供 `--affected-cmd`；本单为前端子任务，定向验证已由 R2/R3/R4 三个证据行承担（node --test / vitest / eslint），全量 go 套件不属于本单（P5 N/A，Gate-Board #2450 承担）

### 已知的既有环境缺陷（非本单引入）

- `scripts/tests/test_verify_runners_use_lib.sh` 在 base 825c2cb31 上即为红：`scripts/verify-2839.sh`、`scripts/verify-3047.sh` 未 source `scripts/verify-lib.sh` 且不在冻结 allowlist（该 allowlist 只减不增）。本单新增的 `scripts/verify-3048.sh` 已合规（source verify-lib + verify_lib_finish），未被列为 noncompliant。该缺陷属 #2839/#3047 的遗留，需另立 Issue 收敛，未在本单扩面。

*Model: DeepSeek V4.1 Flash 1017*
