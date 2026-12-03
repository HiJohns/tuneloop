# Work Summary — #2939 网点成员管理「添加成员」40311 引导可达

- 修复提交: abc4aacdf（fix）+ 本证据提交
- 分支: issue-2939（base origin/develop 4a63d345a）
- Plan sha256: f6987d4f84629f37a9c1227aae116c3bd85b3ee75f815bec7fce12356c58adf5（Accepted Plan Rev 1）
- 验证层级: 子任务定向（node --test 两个用例文件 + 两个改动文件 eslint + 文档 grep）；全量 gate 归父单 #2934 / 批次（P5 = N/A）。

## 修改内容

| 层 | 文件 | 改动 |
|----|------|------|
| 纯函数（新增） | frontend-pc/src/utils/siteMemberApply.js | NEED_APPLY_CODES=[40311,40911]；isNeedApplyError（只认 ApiError + 数字 code，其它一律 false 且不抛错）；buildSiteApplyPayload（existing：手机号→邮箱→用户名；new：手机号→邮箱；统一 trim） |
| 组件 | frontend-pc/src/components/SiteMemberManagement.jsx | ① import 两个纯函数 + userFacingErrorMessage；② handleSubmit 的 catch 先 isNeedApplyError 守卫 → promptApply(buildSiteApplyPayload(...))，否则 userFacingErrorMessage(error, '操作失败')；③ 既有 2 处 `response.code === 40311 || response.code === 40911` 响应分支保留（existing/new 与 same_tenant===false 前置引导均改用同一 payload 派生） |
| 测试（新增） | frontend-pc/tests/siteMemberApply-2939.test.mjs | R1 运行时真值表（403 抛错 40311 / 40301 / 40002 / 409 result / 断网 / null / 非 ApiError / 字符串 code + 4 类 payload）含红绿对照 token |
| 测试（新增） | frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs | R2 接线守卫（import 可解析 / catch 顺序 / 无裸 .message / 响应分支保留 2 处） |
| 文档 | docs/spec/ui/ui.md | §3.28.4 补两条错误形态与运行时路径、payload 口径；§3.30 把「申请引导尚未接线」改为与运行时一致的入口说明 |

## 语义变更：被翻转 / 保持的断言

| # | 位置 | 现状 | 本单结论 |
|---|------|------|----------|
| F1 | SiteMemberManagement 的 `response.code === 40311 || 40911` 分支 | 40911 可达、40311 不可达 | **保持**（2 处未删），改由 buildSiteApplyPayload 派生 payload |
| F2 | apiError.js 的 403 → `kind: 'throw'`（#2563） | 不变 | **保持**（本单不改传输层；回退会让 256 个无 else 分支调用点静默成功） |
| F3 | catch 无差别 `message.error('操作失败')` | 40311 也被吞成通用 toast | **翻转**：need-apply → 确认框；其它 → userFacingErrorMessage 透出后端可读文案 |
| F4 | catchGuardWiring-2700 的 RAW_RE 口径 | 覆盖 3 个站点 | **扩展**：本单新增 catch 走同一 helper，R2 对同站点做同口径断言（无裸 .message） |
| F5 | siteFormConflictWiring 的 SiteManagement 断言 | 不涉及本组件 | **保持**（不改） |

## 红绿实证

- R1：修前实现只看响应对象（naiveResponseBranch）在 403 throw 形态上恒为 false；新判定 isNeedApplyError=true（NAIVE_IMPL_BLIND=1，NEEDAPPLY_40311_THROW_TRUE=1）。
- R2：catch 顺序与兜底接线被钉死；把 promptApply 挪出守卫或无守卫时对应 token 变 0（WIRING_GUARD_BEFORE_FALLBACK / WIRING_CATCH_RAW_MESSAGE）。

## Accepted Plan 对照（逐条）

| 计划条目 | 状态 |
|----------|------|
| C1 utils/siteMemberApply.js（判定 + payload 派生纯函数） | 完成 |
| C2 组件 catch 接线 + 响应分支改用同一派生 | 完成 |
| C3 tests/siteMemberApply-2939.test.mjs（R1 fixture + token） | 完成 |
| C4 tests/siteMemberApplyWiring-2939.test.mjs（R2 结构断言 + token） | 完成 |
| C5 docs/spec/ui/ui.md §3.28.4 / §3.30 | 完成 |
| D1–D8 Decision Lock | 全部遵守（未改传输层、未删响应分支、未改 promptApply 文案/端点） |

## Verification Matrix 覆盖（n/n）

| 变更点 | 状态 | 证据 |
|--------|------|------|
| R1 传输层判定 + payload 派生纯函数 | PASS | docs/evidence/2939/R1-site-member-apply.txt |
| R2 handleSubmit catch 接线（确认框引导 + 错误透出） | PASS | docs/evidence/2939/R2-wiring.txt |
| R3 lint（改动文件 0 error） | PASS | docs/evidence/2939/R3-eslint.txt |
| R4 文档口径与运行时一致 | PASS | docs/evidence/2939/R4-ui-spec.txt |
| R5 pre-ready 门禁（P12 合同完整、P13 push、P14 provenance） | PASS | docs/evidence/2939/pre-ready-2939.json |

## Evidence Contract

| 行 | 命令 | 结果 | 产物 |
|----|------|------|------|
| R1 | cd frontend-pc && node --test tests/siteMemberApply-2939.test.mjs > ../docs/evidence/2939/R1-site-member-apply.txt 2>&1 | PASS（3/3） | docs/evidence/2939/R1-site-member-apply.txt |
| R2 | cd frontend-pc && node --test tests/siteMemberApplyWiring-2939.test.mjs > ../docs/evidence/2939/R2-wiring.txt 2>&1 | PASS（4/4） | docs/evidence/2939/R2-wiring.txt |
| R3 | cd frontend-pc && npx eslint src/components/SiteMemberManagement.jsx src/utils/siteMemberApply.js > ../docs/evidence/2939/R3-eslint.txt 2>&1 && echo "ESLINT_EXIT=0" >> ../docs/evidence/2939/R3-eslint.txt | PASS（0 error） | docs/evidence/2939/R3-eslint.txt |
| R4 | grep -n 'isNeedApplyError' docs/spec/ui/ui.md > docs/evidence/2939/R4-ui-spec.txt 2>&1 && grep -n '40911' docs/spec/ui/ui.md >> docs/evidence/2939/R4-ui-spec.txt 2>&1 && grep -n 'members/apply' docs/spec/ui/ui.md >> docs/evidence/2939/R4-ui-spec.txt 2>&1 | PASS（5 marker） | docs/evidence/2939/R4-ui-spec.txt |
| R5 | bash ~/.config/opencode/scripts/pre-ready-check.sh 2939 … --report docs/evidence/2939/pre-ready-2939.json | PASS（fail=0） | docs/evidence/2939/pre-ready-2939.json |

docs/evidence/2939/evidence.json：5 行、每行 1 条记录、pass=true；build=1.0.abc4aacdf、commit=abc4aacdf000ff14a53e459c4cd3d8aa4f349731、dirty=false，与 4 份文本产物首行 provenance 一致。

## 契约三向核对

| 方向 | 内容 | 一致性 |
|------|------|--------|
| Plan ↔ 后端运行时 | 40311 由 HTTP 403 返回（backend/handlers/site_member_common.go 的 needApplyFail()，P3 与 P2/P1 两处调用），40911 由 HTTP 409 返回 | 一致（R1 用真实 resolveHttpFailure 复现 throw/result 两形态） |
| Plan ↔ PC 传输层 | apiError.resolveHttpFailure：404/409 → result；403/400/429/5xx → throw（#2563 契约不变） | 一致（R1 NEEDAPPLY_40311_TRANSPORT_KIND=throw；未改传输层） |
| Plan ↔ 组件接线 | catch 先 isNeedApplyError 再 promptApply 再 userFacingErrorMessage；既有响应分支保留 2 处 | 一致（R2 WIRING_* 7 token） |
| 文档 ↔ 运行时 | ui.md §3.28.4/§3.30 描述的两条错误形态与实际代码一致（不再出现「尚未接线」） | 一致（R4） |

## 开工基线复核（计划 §1）

| # | 计划要求 | 实际（develop 4a63d345a） | 判定 |
|---|----------|--------------------------|------|
| 1 | `grep 'code":    40311' site_member_common.go` 命中 2 处 | 命中 **1 处**：40311 已被 #2934 收敛为 `needApplyFail()` 帮助函数，**2 个调用点**（P3 new_users、P2/P1 existing）语义不变 | 语义等价，继续（结构重构导致的字面量收敛） |
| 2 | apiError 403 → kind:'throw' 且带 code | 仍为 `return { kind: 'throw', value: error }`（:58） | 一致 |
| 3 | SiteMemberManagement 仍有 2 处 `response.code === 40311` | 2 处（R2 WIRING_RESPONSE_BRANCH_KEPT=1） | 一致 |
| 4 | ui.md §3.28.4 仍含 40311 句子 | 仍含（:4010） | 一致 |

## 部署侧（不阻塞 ready，按 §14 由审计收口建跟踪单）

预生产 preweb 用 haidian_admin 走「/staff → 网点成员管理 → 添加成员（未注册手机号）」，确认弹出「需要商户管理员同意…是否提出加入申请？」并在确认后落 pending_approval。Developer 无预生产账号操作权限，未伪造该证据。

*Model: DeepSeek V4.1 Flash 1017*
