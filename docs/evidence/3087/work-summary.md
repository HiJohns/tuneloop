## Work Summary

### Build & Gate

- evidence: `docs/evidence/3087/evidence.json`
- build: 1.0.25a6797b7781
- commit: 25a6797b77813379538253b04ecacd822f1823f9
- dirty: false
- gate: FAIL (pre-ready-3087.json @ 20261205-073252)
- evidence rows: 7/7 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3087/R1-merge.txt |
| R2 | PASS | docs/evidence/3087/R2-resolver.txt |
| R3 | PASS | docs/evidence/3087/R3-label-flip.txt |
| R4 | PASS | docs/evidence/3087/R4-badge-unit.txt |
| R5 | PASS | docs/evidence/3087/R5-h5-render.txt |
| R6 | PASS | docs/evidence/3087/R6-weapp-render.txt |
| R7 | PASS | docs/evidence/3087/R7-contract-lint.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 按商户名分组 → MERGE_ROWS_SAME_NAME 变 1；抑制 merchant_staff → MERGE_ROWS_MERCHANT_STAFF 变 1；歧义时取任意行 → MERGE_ROWS_AMBIGUOUS 变 1；用底层行数计数 → GROUP_COUNT_MATCH 变 0；被抑制 id 未进 group_invite_ids → SUPPRESSED_IN_GROUP_IDS 变 0；被抑制条目仍在 list → SUPPRESSED_NOT_IN_LIST 变 0；merchant_id 为空 → MERCHANT_ID_PRESENT 变 0；编译失败 → BUILD_EXIT 非 0; observed: 负例方向已锁定：MERGE_FAIL=0；按商户名分组→MERGE_ROWS_SAME_NAME 失配(1)、抑制 merchant_staff→MERGE_ROWS_MERCHANT_STAFF 失配(1)、歧义取任意行→MERGE_ROWS_AMBIGUOUS 失配(1)、按 staff_invites 行数计数→GROUP_COUNT_MATCH=0；组①另断言被抑制 id 只出现在 group_invite_ids（SUPPRESSED_NOT_IN_LIST=1 / SUPPRESSED_IN_GROUP_IDS=1）
- R2: PASS; negative: 只按 tenant_id 命中 → RESOLVER_ORG_WINS 变 0；歧义取任意行 → RESOLVER_AMBIGUOUS_EMPTY 变 0；缺 org_id=siteOrg 回退 → RESOLVER_SITE_ORG_FALLBACK 变 0；商户级走错锚 → RESOLVER_MERCHANT_LEVEL 变 0；id 与 name 顺序不一致 → RESOLVER_NAME_SAME 变 0; observed: 负例方向已锁定：RESOLVER_FAIL=0 且 RESOLVER_AMBIGUOUS_EMPTY=1；只按 tenant_id 命中→RESOLVER_ORG_WINS=0、歧义取 Limit(1)→RESOLVER_AMBIGUOUS_EMPTY=0、缺 org_id=site.org 回退→RESOLVER_SITE_ORG_FALLBACK=0、商户级走 tenant 回退→RESOLVER_MERCHANT_LEVEL=0、id/name 不同源→RESOLVER_NAME_SAME=0
- R3: PASS; negative: 未合并 → PENDING_ROWS=5；标签回退英文 → PENDING_RAW_LEAK 大于 0；抑制了 merchant_staff → PENDING_LABELS_OK 变 0；网点条目缺 merchant_id → PENDING_MERCHANT_ID_SET 变 0; observed: 负例方向已锁定：未合并保留 5 条→PENDING_ROWS=5（当前 4）、抑制 merchant_staff→PENDING_LABELS_OK=0、标签回退英文→PENDING_RAW_LEAK>0、网点条目缺 merchant_id→PENDING_MERCHANT_ID_SET=0
- R4: PASS; negative: 员工分支加订单计数 → BADGE_STAFF 变 10；漏未读 → BADGE_CUSTOMER 变 6；NaN 透传 → BADGE_INVALID_SAFE 变 0；按底层邀请行数计 → BADGE_ENTRY_COUNT 变 0（用例⑥得 2）; observed: 红证 token：BADGE_RED_MISSING_UNREAD=6（漏未读≠期望 8）、BADGE_RED_EXTRA_ORDERS=10（员工分支加订单≠期望 5）；非法入参若透传 NaN 则 BADGE_INVALID_SAFE=0 且断言抛错
- R5: PASS; negative: 不合并（桩 2 条）→ H5_INVITE_ROWS 变 2；角标仍用 isStaff?0:unreadCount → H5_NAV_BADGE 变 2；行角标缺失 → H5_JOIN_ROW_BADGE 变 0；渲染英文码 → H5_MODAL_RAW_CODE 变 1；渲染报错 → H5_RENDER_ERRORS 大于 0；修前形态自证失败（判定恒绿）→ H5_PREFIX_RED 变 0; observed: 自证用例 H5_PREFIX_RED=1：修前角标公式（顾客只取未读=2≠8）与未合并 2 行（H5_PREFIX_RED_ROWS=2≠1）都会让正向断言判红；角色码回显时 H5_MODAL_RAW_CODE=1
- R6: PASS; negative: 员工恒 0 → WEAPP_NAV_BADGE 变 0；员工分支加订单计数 → WEAPP_NAV_BADGE 变 7；行角标缺失 → WEAPP_JOIN_ROW_BADGE 变 0；渲染报错 → WEAPP_RENDER_ERRORS 大于 0; observed: 自证用例 WEAPP_PREFIX_RED=1：员工恒 0（≠4）与未合并 2 行（WEAPP_PREFIX_RED_ROWS=2≠1）都会判红；行角标缺失→WEAPP_JOIN_ROW_BADGE=0
- R7: PASS; negative: 文档缺 4 字段之一 → API_DOC_FIELDS 变 0；文档写了未实现字段 → CODE_DOC_FIELDS_MATCH 变 0；§2.20 仍写「未读数」→ DOC_BADGE_SUM 变 0；§2.6.4 未写数量角标 → DOC_JOIN_COUNT 变 0；漏 import → LINT_NO_UNDEF 大于 0; observed: 负例方向已锁定：只改代码不改文档→API_DOC_FIELDS=0、文档写未实现字段(group_role_ids)→CODE_DOC_FIELDS_MATCH=0、§2.20 未改→DOC_BADGE_SUM=0、§2.6.4 未写数量角标→DOC_JOIN_COUNT=0、漏 import→LINT_NO_UNDEF>0（当前全 1 / 0）

### Matrix n/n

- R1 同商户合并与计数：1 网点 + 1 商户 → 1 条岗位条目；仅商户级 → 1 条「商户成员」；重名商户不合并；merchant_staff 不被抑制；歧义/悬空 → 不合并；group_count/data.count 与展示条目一致 — PASS (docs/evidence/3087/R1-merge.txt)
- R2 商户解析单一实现：ResolveMerchantForInvite 与 resolveMerchantNameForSite 同源同序（org_id=siteTenant → tenant_id=siteTenant → org_id=siteOrg）；歧义/未知 fail-closed 返回空；商户级按 org_id 锚 — PASS (docs/evidence/3087/R2-resolver.txt)
- R3 翻转既有断言（#3061 端点用例）：同商户 4 条商户级 + 1 条网点级 → 4 条（merchant_member 被抑制），标签全中文、无业务码回显，被抑制 id 仍在 group_invite_ids — PASS (docs/evidence/3087/R3-label-flip.txt)
- R4 角标求和纯函数：顾客=未读+邀请+待支付+服务中；员工/纯师傅=未读+邀请+(师傅的)待报价，不含订单计数；非法入参归零 — PASS (docs/evidence/3087/R4-badge-unit.txt)
- R5 H5 渲染：render( Profile 与共享 JoinSiteModal——「加入商户」行角标 = 合并条目数，「我的」tab 角标 = 可见徽标之和，弹窗只有 1 条岗位条目且文案「卡丹萨」+「卡丹萨西铁营 · 网点员工」、无英文码 — PASS (docs/evidence/3087/R5-h5-render.txt)
- R6 weapp 渲染：render( pages-weapp/Profile 与其 BottomNav——「加入商户」行角标 = 1，「我的」tab 角标 = 未读+邀请+待报价 = 4，pending 列表 1 条 — PASS (docs/evidence/3087/R6-weapp-render.txt)
- R7 契约与文档一致 + 变更文件 lint：api.md 记录 4 个新字段与合并规则、ui.md §2.20 记录「tab 数字 = 徽标之和」、§2.6.4 记录合并条目与数量角标；实现下发的字段集与文档一致；ESLint 无 no-undef — PASS (docs/evidence/3087/R7-contract-lint.txt)
- total: 7/7 rows PASS

### Provenance

- build: 1.0.25a6797b7781
- commit: 25a6797b77813379538253b04ecacd822f1823f9
- dirty: false
- plan_sha256: 4ae7ea6df8e6d149e3cc89e584d87663443e122b17a40455ded982593eca0841
- head: 9d259832db45ea89ec7e0ea99469d2a8ba7e317a

### Conclusion

**结论**：S1 的合并/计数/角标三处口径均按 Accepted Plan Rev 2 落地。merchant_member 在同商户存在网点级条目时只并入 group_invite_ids，展示条目与 data.count / group_count 同口径（8 组 fixture 全绿）。商户解析收敛为 ResolveMerchantForInvite 单一实现（resolveMerchantNameForSite 改为薄包装），歧义 / 未知 / 悬空网点一律 fail-closed；#3061 的端点断言按 F1 翻转为 4 条并新增抑制与 merchant_id 断言。前端两端共用 profileBadgeTotal，「加入商户」行与「我的」tab 角标同源；JoinSiteModal 的英文码兜底改为中文「成员」。

### 契约三向核对

| 方向 | 权威 | 本单落地 |
|------|------|----------|
| Plan / API 合同 | `docs/spec/api/api.md` 的 `GET /api/user/invitations/pending` 行 + 「#3087 合并口径」段 | 响应新增 merchant_id / group_key / group_count / group_invite_ids / data.count；合并四条规则逐条落地（R7 的 API_DOC_FIELDS=1 / API_DOC_GROUP_RULES=1 机器校验，CODE_DOC_FIELDS_MATCH=1 保证文档字段集与 handler 下发字段集逐一相等） |
| 文档（UI 口径） | `docs/spec/ui/ui.md` §2.20（tab 数字 = 可见数字徽标之和）与 §2.6.4（加入商户合并条目 + 数量角标） | 两端 Profile 消费同一 profileBadgeTotal、同一 JoinSiteModal（D12 不新增可接受差异）；R7 的 DOC_BADGE_SUM=1 / DOC_JOIN_COUNT=1 机器校验 |
| Handler / Frontend | `backend/handlers/staff_invite.go` + `backend/handlers/merchant_name_resolve.go` ↔ `frontend-mobile/src/pages/Profile.jsx` / `frontend-mobile/src/pages-weapp/Profile.jsx` / `frontend-mobile/src/components/JoinSiteModal.jsx` / `frontend-mobile/src/utils/profileBadge.mjs` | 上行：无新增请求参数（端点形状不变）；下行：前端按 group_key / group_count / merchant_id / role_label 读取，旧字段全保留并有回退（group_key || id、role_label || '成员'）；R5/R6 以 render( 断言用户可见文本 |

**风险 / 未决项**：R5/R6 是 jsdom 渲染证据，微信真机视觉由 Owner 在预体验版回评（Out of Scope，不计为已完成）；docs/evidence/3061/ 历史快照未改写（D10），将来重跑 scripts/verify-3061.sh r3 需 Owner 另立 Issue 重基线。

**说明（与计划的描述性差异）**：计划 G0 / 矩阵中的「sqlite 测试库」为描述性文字，§3 B3 指定的 testfixtures.SetupTestDB 实为 15433 端口的一次性 Postgres 测试库（本单 TUNELOOP_TEST_DB=tuneloop_test_3087）；断言与 token 未变，已在此登记。

**checks_applied**：light-heavy.md / verification-matrix.md / plan-completeness.md / api-path-check.md / contract-check.md（selector 返回的 5 个模块）。其余模块按 D11 记录为 SKIP:CHECK_NOT_SELECTED（frontend-ui-interaction-check / ux-walkthrough / core-doc-check / i18n-scan / render-smoke-check / presentation-contract 等），以 D12 两端同步 + 核心文档更新（本文件的契约三向核对表）内联最小步骤覆盖；selector 的 WARN:CHECK_CAP dropped=... 为唯一权威输出，未静默忽略。

*Model: DeepSeek V4.1 Flash 1017*
