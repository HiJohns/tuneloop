## Accepted Plan — #2838 [Bug] 身份徽标：site_admin 应隐含 site_member，不并列显示「管理员 · 员工」

> **[Core Update Required]** `docs/spec/ui/ui.md` §2.5a「职位标签」需要补「`site_admin` 隐含 `site_member`，不重复展示」——见 `## Core Update`。
>
> Tags: bug, code:frontend, code:test, code:doc

> **Architect 裁定摘要**：Owner 已裁定「管理员隐含员工」。当前 `roleBadgeTextFromRoles()` 把 `roles` 数组逐条映射后 `join(' · ')`，于是同一成员的 `['site_admin','site_member']` 产出「管理员 · 员工」。修复 = 在映射前做**集合精简**（存在 `site_admin` 时剔除 `site_member`），其余角色（`repair_technician`）仍并列；函数仍是徽标文案的唯一 owner（H5 与 weapp 共用，双端自动一致）。单文件实现 + 一份新用例 + `ui.md` 口径补充。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 徽标文案唯一 owner = `utils/identity.js`；H5 与 weapp 都调用 `identityBadgeText()` | `frontend-mobile/src/utils/identity.js:11-27`；H5 `pages/Profile.jsx:338`；weapp `pages-weapp/Profile.jsx:424` |
| 2 | `roleBadgeTextFromRoles` 现状 = 按 `ROLE_BADGE_LABELS` 顺序逐条映射再 `join(' · ')`，**没有层级/隐含关系** | `identity.js:11-23` |
| 3 | 角色集合来源 = `/site-members/me` 的 `roles`（`myRoles`），可能同时含 `site_admin` 与 `site_member` | `pages/Profile.jsx:171,244-247`、`pages-weapp/Profile.jsx:424`（真机账号 `haidian_admin@tuneloop.com` 即此形态） |
| 4 | 现有可执行回归 = `profile-identity-badge-2502.test.jsx`（`render` H5+weapp Profile、`fireEvent` 无需、6 组纯函数断言）与 `scripts/verify-2502.sh`（token `BADGE_TEXT` / `ROLE_MULTI` / `ROLE_FALLBACK`） | `frontend-mobile/scripts/page-smoke/profile-identity-badge-2502.test.jsx:203-240`；`scripts/verify-2502.sh:115-132` |
| 5 | 既有断言 `['site_admin','repair_technician']` → `管理员 · 维修师傅`、`[]` → `员工`、`['site_admin'],false` → `顾客` **均不受本单影响**（无冲突断言需翻转） | 同上 |
| 6 | 规格现状只写「多角色以 ` · ` 连接」，未写隐含关系 | `docs/spec/ui/ui.md:679` |
| 7 | 商户名段（`tenant_name`）由后端提供，#2734 已在 `develop` 实现；真机缺段属旧构建（#2835 已判定） | `docs/evidence/2734/`、#2835 关单报告 |
| 8 | 本单不改后端、不改角色数据、不改可见性谓词 | 见 Out of Scope |

**结论**：用户可见缺陷 = 徽标把同一身份的两个层级并列。可交付修复 = ① `identity.js` 集合精简；② 6 行期望表 + 三元组 + 负例的可执行用例（`render` 断言）；③ H5/weapp 真实 Profile 渲染一致性；④ `ui.md` §2.5a 口径补充。

### Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 徽标显示「管理员 · 员工」 | `site_admin`+`site_member` 账号打开「我的」（H5/weapp） | `roleBadgeTextFromRoles` 逐条映射 `join`，无层级语义 | 无「同一成员多角色集合」的期望表；#2502 只测了不同角色的并列 | 网点成员编辑页角色多选初值、PC 成员列表角色列、邀请条目角色文案 | 前端共享 util（`identity.js`） | R1 六行表 + R2 Profile 渲染；旧实现产出「管理员 · 员工」→ 断言判红 | 角色集合 → 展示文案收敛到单函数，并把 6 行表写进用例 |
| 普通员工被误显示为管理员 | 只有 `site_member` 的账号 | 若用「有 admin 才显示」的反向写法容易把 member 也过滤 | 无该负例组合 | 同上 | 同一函数 | R1 `ROLE_MEMBER=员工` + R2 负例（member-only 账号） | 负例断言固化进验收 |
| 管理员兼维修师傅被吞掉 | `['site_admin','repair_technician']` | 抑制逻辑若写成「管理员时只显示管理员」 | #2502 覆盖了二元组但未覆盖「admin+member+tech」三元组 | 维修工作台入口判定 | 同一函数 | R1 `ROLE_ADMIN_TECH=管理员 · 维修师傅`、`ROLE_TRIPLE=管理员 · 维修师傅` | 用集合语义（先剔除被隐含角色，再按固定顺序映射） |
| H5 与 weapp 徽标不一致 | 两端各自拼装（历史 #2455/#2502 漂移） | 页面自拼 `filter(Boolean).join()` | 多角色形态缺跨端 parity 断言 | 页面级拼装 | 共享 util + 双端 `render` | R2 `PARITY=1` | 只允许 `utils/identity.js` 拼装；用例同时渲染两端 |
| 规格未定义层级关系 | 按 `ui.md` §2.5a 实现 | 文档只写「多角色以 ` · ` 连接」 | 无文档断言 | 其它多角色展示（成员列表、邀请） | 文档 | R3 `UI_ADMIN_IMPLIES_MEMBER=1`、`OLD_MULTI_ROLE_SENTENCE=0` | Core Update + 文档断言进证据 |
| 徽标缺商户名段（#2835 真机现象） | 旧构建（v1.0.bdf6e0b8） | 构建早于 #2734 | 验收未写构建门槛 | — | 部署侧 | 本单不判（见 D6）；#2835 已判为部署滞后，#2503 跟踪真机复验 | 验收写「商户名依赖含 #2734 的构建」 |
| 角色集合来源不一致（镜像 vs membership） | `/site-members/me` 返回 | 后端 `resolveStaffRoleSet` 的读侧兜底 | 无「镜像为空」用例 | 编辑页角色初值 | 后端（不在本单） | 本单只消费 `myRoles`，不改来源（Out of Scope） | 记为已知边界，不改展示层语义 |
| 徽标出现空段/前导分隔符 | 角色集合为空 | 直接 `join` 未过滤空串 | #2502 已覆盖 fallback | 全部组合 | 同一函数 | R1 `ROLE_EMPTY=员工`、`NO_LEADING_SEP=1` | 保持 `filter(Boolean)` 口径 |

### 变更点

B1. `frontend-mobile/src/utils/identity.js`：

- `roleBadgeTextFromRoles(roles, isStaff)`：映射前做集合精简——`roles.includes('site_admin')` 时移出 `site_member`（**只**这一对；`repair_technician` 等不受影响），随后仍按 `ROLE_BADGE_LABELS` 固定顺序映射、`join(' · ')`、空集合 → `员工`、非员工 → `顾客`；
- 导出面与函数签名不变（H5/weapp 调用点零改动）；不新增文件、不改 `formatOrgIdentity` / `identityBadgeText` 的拼装规则。

B2. 新增用例 `frontend-mobile/scripts/page-smoke/profile-identity-badge-2838.test.jsx`（vitest + `@testing-library/react`）：

- R1 六行期望表 + 三元组，每行 `render` 一个 `<View>`（H5 侧）承载 `identityBadgeText()` 结果并断言 `textContent`：
  `['site_admin','site_member']`→`管理员`、`['site_admin']`→`管理员`、`['site_member']`→`员工`、`['site_admin','repair_technician']`→`管理员 · 维修师傅`、`['site_member','repair_technician']`→`员工 · 维修师傅`、`[]`→`员工`；三元组 `['site_admin','site_member','repair_technician']`→`管理员 · 维修师傅`；
- R2 真实页面渲染：按 #2502 的 fetch 打桩方式渲染 H5 `Profile` 与 weapp `Profile`，`/site-members/me` 返回 `roles=['site_admin','site_member']`、`/users/me` 返回 `tenant_name=cadenza`、`site_name=海淀店` → 徽标 `cadenza · 海淀店 · 管理员`，且**不得**出现叶子文案 `cadenza · 海淀店 · 管理员 · 员工`；负例：`roles=['site_member']` → `cadenza · 海淀店 · 员工`（不得出现「管理员」）；
- 负例自证伪：用旧实现（`roles.filter(...).map(...).join(' · ')`，无集合精简）算出 `管理员 · 员工`，断言 `!==` 新结果（emit `NAIVE_OLD_IMPL_RED=1`）。

B3. `scripts/verify-2838.sh`（`r1`–`r3`，沿用 `verify-2502.sh` / `verify-2735.sh` 结构：provenance 首行、node 22 探测、`FIX_REF` 锚点、重命令经 `~/.config/opencode/scripts/heavy-run.sh`、`tmp/` 不作证据）。

B4. `docs/spec/ui/ui.md` §2.5a「职位标签」补一句：`site_admin` 隐含 `site_member`（存在管理员时只展示「管理员」，维修师傅等其它角色仍并列），其余口径不变。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 角色段映射 6 行表 + 三元组（@testing-library `render` 承载文案后断言 DOM） | `frontend-mobile/src/utils/identity.js`、`frontend-mobile/scripts/page-smoke/profile-identity-badge-2838.test.jsx` | `bash scripts/verify-2838.sh r1` | 六种角色集合 + 三元组 | H5（jsdom 真实渲染，共享 util） | 六行与三元组全部等于期望表；`render` 出的节点文案不含「管理员 · 员工」；旧实现结果与新结果不等（`NAIVE_OLD_IMPL_RED=1`） | R1 |
| R2 真实 Profile 渲染（H5 + weapp 同口径） | `frontend-mobile/src/utils/identity.js`、`frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx` | `bash scripts/verify-2838.sh r2` | `site_admin+site_member` 账号（`tenant_name=cadenza`、`site_name=海淀店`）；负例 `site_member` only | H5 + weapp（两端 `render`） | `BADGE_TEXT=H5_BADGE_TEXT=cadenza · 海淀店 · 管理员`、`PARITY=1`、`MEMBER_ONLY_BADGE_TEXT=cadenza · 海淀店 · 员工`、`ADMIN_WORD_ABSENT_ON_MEMBER=1`、无 `undefined`/前导 ` · ` | R2 |
| R3 规格口径 | `docs/spec/ui/ui.md` | `bash scripts/verify-2838.sh r3` | 修后 §2.5a | 文档 | §2.5a 含「`site_admin` 隐含 `site_member`」；旧句「多角色以 ` · ` 连接」不再单独存在（改后为带隐含关系的表述） | R3 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions（机器可判定） |
|---|---|---|---|---|
| R1 | 6 组角色集合（上表）+ 三元组；`identityBadgeText({tenantName:'cadenza', siteName:'海淀店', roles, isStaff:true})` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/profile-identity-badge-2838.test.jsx`（包装于 `scripts/verify-2838.sh r1`） | `docs/evidence/2838/R1-role-mapping.txt` | `VITEST_EXIT=0`、`ROLE_ADMIN_MEMBER=管理员`、`ROLE_ADMIN=管理员`、`ROLE_MEMBER=员工`、`ROLE_ADMIN_TECH=管理员 · 维修师傅`、`ROLE_MEMBER_TECH=员工 · 维修师傅`、`ROLE_EMPTY=员工`、`ROLE_TRIPLE=管理员 · 维修师傅`、`NO_ADMIN_MEMBER_PAIR=1`、`NAIVE_OLD_IMPL_RED=1` |
| R2 | `staffToken()`（`role=STAFF`、`oid/tid` 非空）+ `/users/me` = `{tenant_name:'cadenza', site_name:'海淀店'}` + `/site-members/me` = `{roles:['site_admin','site_member']}`；负例同构但 `roles:['site_member']` | 同一用例文件（`scripts/verify-2838.sh r2`） | `docs/evidence/2838/R2-profile-render.txt` | `VITEST_EXIT=0`、`BADGE_TEXT=cadenza · 海淀店 · 管理员`、`H5_BADGE_TEXT=cadenza · 海淀店 · 管理员`、`PARITY=1`、`MEMBER_ONLY_BADGE_TEXT=cadenza · 海淀店 · 员工`、`ADMIN_WORD_ABSENT_ON_MEMBER=1`、`NO_UNDEFINED=1`、`NO_LEADING_SEP=1`、`ESLINT_NOUNDEF=0` |
| R3 | 修后 `docs/spec/ui/ui.md` §2.5a | `bash scripts/verify-2838.sh r3` | `docs/evidence/2838/R3-docs.txt` | `DOCS_EXIT=0`、`UI_ADMIN_IMPLIES_MEMBER=1`、`UI_TECH_STILL_PARALLEL=1`、`OLD_MULTI_ROLE_SENTENCE=0` |

### Assertions

- R1：`VITEST_EXIT=0`、`ROLE_ADMIN_MEMBER=管理员`、`ROLE_ADMIN=管理员`、`ROLE_MEMBER=员工`、`ROLE_ADMIN_TECH=管理员 · 维修师傅`、`ROLE_MEMBER_TECH=员工 · 维修师傅`、`ROLE_EMPTY=员工`、`ROLE_TRIPLE=管理员 · 维修师傅`、`NO_ADMIN_MEMBER_PAIR=1`、`NAIVE_OLD_IMPL_RED=1`。
- R2：`VITEST_EXIT=0`、`BADGE_TEXT=cadenza · 海淀店 · 管理员`、`H5_BADGE_TEXT=cadenza · 海淀店 · 管理员`、`PARITY=1`、`MEMBER_ONLY_BADGE_TEXT=cadenza · 海淀店 · 员工`、`ADMIN_WORD_ABSENT_ON_MEMBER=1`、`NO_UNDEFINED=1`、`NO_LEADING_SEP=1`、`ESLINT_NOUNDEF=0`。
- R3：`DOCS_EXIT=0`、`UI_ADMIN_IMPLIES_MEMBER=1`、`UI_TECH_STILL_PARALLEL=1`、`OLD_MULTI_ROLE_SENTENCE=0`。
- 负例（必须判红，不得恒真）：恢复旧实现（无集合精简）→ R1 `ROLE_ADMIN_MEMBER=管理员 · 员工`、`NO_ADMIN_MEMBER_PAIR=0`、`NAIVE_OLD_IMPL_RED=0`；写成「有 admin 就只显示 admin」→ `ROLE_ADMIN_TECH` 与 `ROLE_TRIPLE` 丢失维修师傅 → 判红；把抑制逻辑写进页面而非 util → R2 `PARITY` 可能仍为 1 但 R1 的纯函数断言判红（页面级实现无法通过 R1）；只改页面改不了 util → R1 判红。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2838.sh r1 > docs/evidence/2838/R1-role-mapping.txt` | `docs/evidence/2838/R1-role-mapping.txt` | exit 0 且含 `VITEST_EXIT=0` `ROLE_ADMIN_MEMBER=管理员` `ROLE_ADMIN=管理员` `ROLE_MEMBER=员工` `ROLE_ADMIN_TECH=管理员 · 维修师傅` `ROLE_MEMBER_TECH=员工 · 维修师傅` `ROLE_EMPTY=员工` `ROLE_TRIPLE=管理员 · 维修师傅` `NO_ADMIN_MEMBER_PAIR=1` `NAIVE_OLD_IMPL_RED=1`（@testing-library render + DOM 断言） | PASS（10 项 token 全为期望值） | 旧实现仍判绿、维修师傅被吞、空集合显示成「顾客」 → FAIL | dev |
| R2 | `bash scripts/verify-2838.sh r2 > docs/evidence/2838/R2-profile-render.txt` | `docs/evidence/2838/R2-profile-render.txt` | exit 0 且含 `VITEST_EXIT=0` `BADGE_TEXT=cadenza · 海淀店 · 管理员` `H5_BADGE_TEXT=cadenza · 海淀店 · 管理员` `PARITY=1` `MEMBER_ONLY_BADGE_TEXT=cadenza · 海淀店 · 员工` `ADMIN_WORD_ABSENT_ON_MEMBER=1` `NO_UNDEFINED=1` `NO_LEADING_SEP=1` `ESLINT_NOUNDEF=0`（H5 与 weapp 双端 render + fireEvent 打桩 fetch） | PASS（9 项 token 全为期望值） | 双端口径漂移、member-only 账号显示「管理员」、出现 `undefined`/前导分隔符 → FAIL | dev |
| R3 | `bash scripts/verify-2838.sh r3 > docs/evidence/2838/R3-docs.txt` | `docs/evidence/2838/R3-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `UI_ADMIN_IMPLIES_MEMBER=1` `UI_TECH_STILL_PARALLEL=1` `OLD_MULTI_ROLE_SENTENCE=0` | PASS（4 项 token 全为期望值） | §2.5a 未补隐含关系、把维修师傅也一并抑制、旧句残留 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2838.sh`（`r1`–`r3`；首行 provenance、node 22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 并非 0 退出）、`FIX_REF` 可覆盖锚点、vitest 与 eslint 经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2838)"`）。
- 逐条清单（全部位于 `docs/evidence/2838/`）：
  - `docs/evidence/2838/R1-role-mapping.txt`
  - `docs/evidence/2838/R2-profile-render.txt`
  - `docs/evidence/2838/R3-docs.txt`
- 修前红样锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）用于 `git show <base>:frontend-mobile/src/utils/identity.js`，断言基线「无集合精简」= `BASE_ROLE_FN_NO_DEDUP=1`，只作红绿对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2838 --summary-file tmp/pre-ready-2838-summary.md --changed-files tmp/pre-ready-2838-changed.txt --evidence-file docs/evidence/2838/evidence.json --report docs/evidence/2838/pre-ready-2838.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 展示文案单一 owner = `frontend-mobile/src/utils/identity.js`（页面不得自拼；H5/weapp 两个调用点只传参）；
  - 角色集合来源 = `/site-members/me` 的 `roles`（`myRoles`），本单不改变其来源与后端 `resolveStaffRoleSet` 语义；
  - 规格 = `docs/spec/ui/ui.md` §2.5a（本单更新后为准）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rn "roleBadgeTextFromRoles" frontend-mobile/src` → 1 处定义 + 2 处调用（H5/weapp Profile），修后不变；
  - `grep -rn "管理员 · 员工" frontend-mobile/src` → 修前 0 处硬编码（该串只由函数产出），修后仍为 0；
  - `git diff --stat <fix>` 只应出现 `identity.js` + 新用例 + `verify-2838.sh` + `ui.md`；
  - `npx vitest run --config vitest.config.js scripts/page-smoke/profile-identity-badge-2502.test.jsx` 修前修后均须全绿（本单不翻转其断言）。
- **损坏输入拒绝规则（R1/R2 必须覆盖）**：
  - `/site-members/me` 未打桩或返回空 → `myRoles=[]` → 徽标只剩商户/网点段，R2 判红（不得当成「通过」）；
  - `/users/me` 未返回 `tenant_name` → 徽标缺商户名段，R2 的 `BADGE_TEXT` 与期望不等 → 判红（本单不修改后端，纯属夹具错误）；
  - 用例只断言纯函数、不 `render` → R2 判红（真机路径未被覆盖）；
  - 旧实现被误判为通过（断言恒真）→ `NAIVE_OLD_IMPL_RED` 必须为 1，否则判红。
- **工具盲区（必须由 Work Summary 记录）**：
  - jsdom 能验证文案与 DOM 结构，**不能**验证真机字体/间距观感 → 真机复验属部署侧（D6）；
  - `npm run build:weapp` 非本单必需（本单只改 JS 逻辑与文案，不改样式）；weapp 构建归批次 gate；
  - `myRoles` 在运行时来自接口，可能出现「镜像 `users.roles` 与 membership 集合不一致」的后端形态（#2703 读侧兜底），本单不改该来源，只在展示层做集合精简。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 抑制关系只锁一对：存在 `site_admin` 时剔除 `site_member`；`repair_technician` 等其它角色仍并列 | 本计划锁定 |
| D2 | 修复层 = 共享 util `utils/identity.js`（不在页面里做），H5 与 weapp 自动一致 | 本计划锁定 |
| D3 | 空集合 → `员工`、非员工 → `顾客`、`filter(Boolean)` 去空段的口径不变 | 本计划锁定 |
| D4 | 既有 `profile-identity-badge-2502.test.jsx` 与 `verify-2502.sh` **不修改**（无冲突断言），仅复跑作回归证据 | 本计划锁定 |
| D5 | `ui.md` §2.5a 只补「`site_admin` 隐含 `site_member`」，不改可见性谓词、不改数据源、不改回退口径 | 本计划锁定 |
| D6 | 真机 `cadenza · 海淀店 · 管理员` 截图确认属部署侧：收口时创建 `[Ops-Followup of #2838]`（`waitForConfirm`，无 `status:*`），且**依赖含 #2734 的构建**（`d8f043d05` 之后）；不作为合同行 | Architect / ops |
| D7 | 不改后端角色集合来源（`resolveStaffRoleSet` / `users.roles` 镜像），也不改 PC 端角色列展示 | 本计划锁定 |
| D8 | 证据全部由 `scripts/verify-2838.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 不作证据 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest + `@testing-library` `render` 承载 `identityBadgeText()` 输出并断言 DOM 文案（6 行表 + 三元组 + 负例自证伪） |
| R2 | render | 双端真实 `Profile` `render`（fetch 打桩）断言徽标文案与 parity |
| R3 | doc | `ui.md` §2.5a 口径断言 |

### Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.5a「职位标签」 | 「`site_admin` → 管理员、`site_member` → 员工、`repair_technician` → 维修师傅（多角色以 ` · ` 连接）；无匹配角色 → 员工；非员工 → 顾客」 | 改为：…（多角色以 ` · ` 连接；**`site_admin` 隐含 `site_member`，两者同时存在时只展示「管理员」**；其它角色（如维修师傅）仍并列）；无匹配角色 → 员工；非员工 → 顾客 | Owner 在 #2838 裁定「管理员隐含员工，不并列展示」；文档必须与实现一致，否则口径漂移 |

### Out of Scope

- 后端角色集合来源（`users.roles` 镜像 / `resolveStaffRoleSet` 读侧兜底 / `site_members.roles` 集合语义）——不改。
- PC 端成员列表/邀请条目的角色文案（`admin`/`staff` 英文码与中文文案分离，另立评估）。
- 徽标商户名段（`tenant_name`）与其解析（#2734 已实现；真机缺段属部署滞后，见 #2835 / #2503）。
- 徽标样式/字号/间距（`ui.md` §2.5a 视觉部分不动）。
- weapp 构建与产物探针（本单不改样式；weapp 构建归批次 gate）。
- 真机截图确认（部署侧 Follow-up，D6）。

### Dependencies

- 无

### Workload

- Size: S
- Basis: 1 个实现文件（`identity.js`，单函数集合精简）+ 1 个新用例文件 + 1 个证据脚本 + 1 份文档口径补充 + 3 条证据行；不改接口/数据/样式/构建
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/utils/identity.js`
- `frontend-mobile/src/pages/Profile.jsx`（只读复用：R2 渲染入口，不改动）
- `frontend-mobile/src/pages-weapp/Profile.jsx`（只读复用：R2 渲染入口，不改动）
- `frontend-mobile/scripts/page-smoke/profile-identity-badge-2838.test.jsx`
- `scripts/verify-2838.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/2838/plan.md`
- `docs/evidence/2838/R1-role-mapping.txt`
- `docs/evidence/2838/R2-profile-render.txt`
- `docs/evidence/2838/R3-docs.txt`
- `docs/evidence/2838/evidence.json`
- `docs/evidence/2838/pre-ready-2838.json`

Model: DeepSeek V4.1 Flash 1017

