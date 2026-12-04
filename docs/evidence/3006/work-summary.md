## Work Summary — #3006 核身页任何状态可退出 + 注册落地页不再强制进核身页

### 修改内容

| 文件 | 变更 |
|---|---|
| `frontend-mobile/src/pages/FaceVerify.jsx` | 新增页内统一出口渲染器 `renderExitControls()`（「返回」+「暂不实名认证？前往退出登录」），复用于 weapp 四段静态分支：status-only 卡片、能力加载中（`!capabilityLoaded`）、自动核身表单（`autoAvailable`）、桌面微信提示；`goBack`/`goToProfile` 语义与相机采集/错误态、H5 分支均未改动 |
| `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx` | `doResumeRebind()` 成功后不再 `redirectTo` 核身页：改为 toast「注册完成，可稍后完成实名认证」+ `switchTab` 回首页（失败回退 `reLaunch`） |
| `docs/spec/ui/ui.md` | §2.6.2a-1 改写为「实名核身门控与退出（#2202 → #3006）」：仅下单/支付 `40310` 拦截、禁止因 `id_verify_status` 全局 redirect、核身页任何状态都必须有可见出口（5 类状态表）、注册落地回首页 |
| `frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx` | 新增 R1/R2 用例：7 个 weapp 静态状态真实 `render()` + 两个出口锚点 + 点击导航分流（栈 2/1）+ 无出口负例控制；H5 逃生入口点击落到 `/profile` |
| `frontend-mobile/scripts/page-smoke/rebind-landing-3006.test.jsx` | 新增 R3 用例：`doResumeRebind` 源码接线守卫 + 两条注入负例（修前 redirect / 只 toast 不导航） |
| `scripts/verify-3006.sh` | 新增 r1–r4 证据生成器（provenance + FIX_REF + `# RESULT=PASS|FAIL`，重命令经 heavy-run 主机锁） |

- fix commit: `3139a89b8`；evidence commit 见 git log `docs(evidence): issue-3006`。
- 红绿实证：R3 两条注入片段判红（`REBIND_NAIVE_REDIRECT_RED=1`、`REBIND_NO_NAV_RED=1`），修后守卫 `REBIND_FACE_VERIFY_HITS=0`；R1 负例控制 `FY_NEG_CONTROL_EMPTY=1`（锚点断言非恒真）。
- 验证层级：子任务级定向验证（2 个 page-smoke 用例文件 + 受影响文件 ESLint 0 error）；全量 `npm run smoke` / `build:weapp` 由 Gate-Board #2450 批次承担。

### Accepted Plan 对照（逐条）

1. B1 `renderExitControls()` + 4 个调用点（status-only / 能力加载中 / auto / 桌面微信）→ 完成。
2. B2 rebind 落地改回首页 + 可稍后认证（face-verify 命中 0）→ 完成。
3. B3 `docs/spec/ui/ui.md` §2.6.2a-1 四段口径 → 完成。
4. B4 两个测试文件（R1 七状态 + 点击 + 负例 / H5 回归；R3 守卫 + 注入负例）→ 完成。
5. B5 证据与门禁（`scripts/verify-3006.sh` r1–r4 + pre-ready 报告）→ 完成。

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（FY_STATES=7、FY_EXIT_BACK=7、FY_EXIT_PROFILE=7、FY_BACK_NAV=1、FY_BACK_RELAUNCH=1、FY_PROFILE_NAV=1、FY_NEG_CONTROL_EMPTY=1、R1_OK=1） | `docs/evidence/3006/R1-weapp-exits.txt` |
| R2 | PASS（H5_EXIT_PROFILE=1、H5_PROFILE_NAV=1、R2_OK=1） | `docs/evidence/3006/R2-h5-exit.txt` |
| R3 | PASS（REBIND_FACE_VERIFY_HITS=0、REBIND_HOME_SWITCH=1、REBIND_NAIVE_REDIRECT_RED=1、REBIND_NO_NAV_RED=1、R3_OK=1） | `docs/evidence/3006/R3-rebind-landing.txt` |
| R4 | PASS（DOC_UI_NO_FORCE_PULLBACK=1、DOC_UI_ORDER_ONLY_GATE=1、DOC_UI_ANY_STATE_EXIT=1、DOC_UI_EXIT_STATES=5、R4_OK=1） | `docs/evidence/3006/R4-docs.txt` |
| R5 | PASS（summary.result=PASS、summary.fail=0） | `docs/evidence/3006/pre-ready-3006.json` |

`docs/evidence/3006/evidence.json`：schema v1，5 行 `pass=true`，provenance commit=3139a89b81cb97172a1562bc3c2af775e15f9e56、dirty=false。

### 矩阵 n/n

| 变更点（矩阵行） | 状态 | 证据 |
|---|---|---|
| R1 weapp 七个静态状态（loading / verified / 无证件照 / pending_review / 能力加载中 / 自动核身 / 桌面微信）各自同时具备「返回」与「暂不实名认证」出口，且点击行为符合 goBack/goToProfile | PASS | `docs/evidence/3006/R1-weapp-exits.txt` |
| R2 H5 卡片态与逃生入口不退化，点击回「我的」 | PASS | `docs/evidence/3006/R2-h5-exit.txt` |
| R3 注册/rebind 落地不再强制进核身页，且落到首页（不留在原地） | PASS | `docs/evidence/3006/R3-rebind-landing.txt` |
| R4 ui.md §2.6.2a-1 口径：仅下单/支付拦截、禁止全局 redirect、任何状态可退出且 5 类状态列全（含 auto / 能力加载中） | PASS | `docs/evidence/3006/R4-docs.txt` |
| R5 pre-ready 门禁（静态 + 证据 + 批次绑定） | PASS | `docs/evidence/3006/pre-ready-3006.json` |

### Pre-ready gate

- 命令：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3006 --summary-file docs/evidence/3006/work-summary.md --changed-files docs/evidence/3006/changed-files.txt --evidence-file docs/evidence/3006/evidence.json --report docs/evidence/3006/pre-ready-3006.json`
- 结果：`RESULT: PASS`（报告 `docs/evidence/3006/pre-ready-3006.json`；P12/P13/P14/P17/P19/P20 全 PASS，P6 变更文件均在计划 Files 内，P5 为子任务→父/批次 gate）。

### 人工/部署侧

- D7：真机 iOS/Android 复验（状态态出口可点、重开小程序不再被拉回）归部署侧 `[Ops-Followup of #3006]`（`waitForConfirm`，无 `status:*`），不作为合同行。

### 同类路径扫描

- `grep -n "goBack\|goToProfile" frontend-mobile/src/pages/FaceVerify.jsx`：静态四段分支均经 `renderExitControls()` 复用同一实现，未复制导航逻辑；相机采集/错误态与 H5 分支保持原实现。
- `grep -c "face-verify" frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx` = 0。
- `grep -c 'layouts/.*menu\.tsx' docs/spec/ui/ui.md` 不涉及本单（#3001 处理）；本单只改 §2.6.2a-1。

*Model: DeepSeek V4.1 Flash 1017*
