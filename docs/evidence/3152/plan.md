## Accepted Plan (Rev 1)

Issue: #3152 — [Follow-up] 网点 / 中转网点成员创建「重复添加已是成员」仍 400（与商户 already_member 幂等口径不一致）
Checks-Index: v1
Tags: code:go, api-contract

### 0. 结论与范围

本单收口 #3139 Decision Lock **D8** 显式排除、并在 `docs/spec/api/api.md:552` 记下「对称化另立 Issue」的缺口：三个成员创建端点里，**商户**路径重复添加已是成员 → 幂等成功（`already_member`，#3136 RC4），**网点 / 中转网点**路径仍返回 `400`（网点文案还是英文 `No valid users to add`）。claim base `78fb88d2e`（= `origin/develop`）实测定位：

| 编号 | 缺陷 | 位置（claim base `78fb88d2e`） |
|------|------|-------------------------------|
| ID1 | 网点入口「已是本网点成员」被静默 `continue` 吞掉 → `directly_added` 为空 → 落「没有可添加用户」分支，返回 `400/40001` + 英文 `No valid users to add`（表单重试时 PC 走 `message.error(response.message \|\| '添加成员失败')`，用户看到英文字符串） | `backend/handlers/site_member_common.go:364-370`（跳过点）+ `backend/handlers/site_member.go:148-155`（400 分支） |
| ID2 | 中转网点入口同源：`directly_added` 为空 → `400/40002` + 「该用户已是本中转网点成员或无可添加用户」（把幂等成功报成失败） | `backend/handlers/transit_site_admin.go:466-478` |
| ID3 | 商户路径幂等条目只带 `already_member`，**无中文提示**；三端点条目形状不一致 | `backend/handlers/merchant_member.go:426-434` |
| ID4 | 文档仍写「网点/中转入口仍为 `400/40001` / `40002` … 对称化另立 Issue」 | `docs/spec/api/api.md:552` |
| ID5 | 两条既有断言把旧语义冻死：重复添加 → `400` | `backend/handlers/transit_site_admin_test.go:296-299`、`backend/handlers/transit_site_admin_2552_test.go:319-321` |

本单交付（**只改共享 core + 条目形状 + 文档 + 测试**，不改任何成功状态码）：

1. `addMembersCore`：命中「已是本网点成员」→ 计入 `directly_added`，条目 `{user_id, role(=既有角色), already_member: true, message(=中文)}`，`continue`（不写库、不调 IAM）；首次添加条目形状与状态码逐字不变（`201/20100` site、`200/20000` transit）。
2. `merchant_member.go`：同一条目补 `message` 中文（三端点条目形状对齐；`already_member` 语义与状态码不变）。
3. `docs/spec/api/api.md`：翻转 `:552` 的旧口径为「三端点统一幂等」+ 条目字段说明（`[Core Update Required]`）。
4. 新增回归 `backend/handlers/member_already_3152_test.go`（三端点 × 已是成员 / 已是成员但角色不同 + 行数不增 + IAM 不重复写 + 既有成功码不变 + 非法输入仍 400）。
5. 翻转 ID5 两条旧断言（AGENTS.md「语义变更：必须翻转旧断言」）。
6. `scripts/verify-3152.sh`（`source scripts/verify-lib.sh`，r1–r5 五条合同产物）。

**不做**：PC 面板 toast 措辞与 `directCount` 计数（`frontend-pc` 无可用测试 runner，无法给矩阵要求的渲染证据 → 见 Out of Scope）；已是成员时**隐式改角色**；邀请/申请路径（`/invites/send` 的 `40900`、`/members/apply`）语义；`addMembersCore` 的 `new_users` 冲突/一人一号语义；跨租户闸门位置与判定（#3139 D2 冻结口径）；IAM（beaconiam）侧。

#### 0.1 可达性与「幂等」边界（先钉死，避免验收歧义）

- **可达**：PC `SiteMemberManagement.jsx:273` 以 `data.directly_added?.length` 判定成功并 toast；旧行为在「表单双击 / 网关重试 / `new_users` 原样重放」时落 `400`，`else` 分支 `message.error(response.message …)` 直接显示英文 `No valid users to add`（网点）或「该用户已是本中转网点成员或无可添加用户」（中转，同组件参数化 `membersBase` 复用，见 `TransitCenter.jsx:267`）。
- **判定谓词 = 唯一约束**：`site_members` 的唯一键是 `(tenant_id, site_id, user_id)`（`backend/database/migrations/026_add_site_members.up.sql:25` `idx_site_members_unique`），因此「存在性查询」必须使用**同一三元组**（现状 `Count` 已是该谓词）。查全量再判 `(site_id,user_id)` 会把跨 tenant 的行误当「已存在」，与插入约束不一致。
- **不做隐式改角色**：已有行角色与请求角色不同时，响应回**既有角色**（DB 真值），不改写；改角色走 `PUT /api/sites/:id/members/:uid` / `PUT /api/admin/transit-sites/:id/members/:user_id`（既有端点）。R1/R2 的 `*_ROLE_DIFF_ROLE_KEPT=1` 钉死该口径。
- **跨租户闸门序不变**：网点闸门在 `SiteMemberHandler.AddMember` 内、**进入 core 之前**执行（#3139 D2 冻结）→ 同锚点重试（真实重试形态）在闸门处放行并到达 core；只有「加入后用户归属被改到别处」的锚点漂移才会 `40911`，那是归属变更的正确信号，不是幂等缺陷（Decision Lock D3）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（analyze 阶段只读实测） | 复现命令 / 依据 |
|----|------------------------------|-----------------|
| ID1 现状 | `DirectlyAdded` 为空且 `BindErrors` 为空 → `400/40001` + 英文 `No valid users to add` | `sed -n '141,160p' backend/handlers/site_member.go` |
| ID1 静默跳过点 | 命中 `(tenant_id, site_id, user_id)` 即 `continue`，不产出任何条目 | `sed -n '364,371p' backend/handlers/site_member_common.go` |
| ID2 现状 | 中转同源，`400/40002` + 中文「…或无可添加用户」；成功码 `200/20000` | `sed -n '459,486p' backend/handlers/transit_site_admin.go` |
| ID3 现状 | 商户条目 `{user_id, role, already_member}`，无 `message` | `sed -n '424,435p' backend/handlers/merchant_member.go` |
| ID4 文档 | 「**幂等（已是成员）**：网点/中转入口仍为 `400/40001` / `40002`…（对称化另立 Issue）」 | `sed -n '546,553p' docs/spec/api/api.md` |
| 唯一约束 | `idx_site_members_unique UNIQUE (tenant_id, site_id, user_id)` | `backend/database/migrations/026_add_site_members.up.sql:25` |
| 无软删 | `models.SiteMember` / `models.MerchantMember` 均无 `DeletedAt` → 查询不需 `deleted_at IS NULL` | `sed -n '1078,1091p' backend/models/models.go` |
| 既有成功码 | site `201/20100`（`site_member.go:172`）、transit `200/20000`（`transit_site_admin.go:485`）、merchant `201/20100`（`merchant_member.go:559`） | `grep -n '20100\|20000' backend/handlers/{site_member,transit_site_admin,merchant_member}.go` |
| 调用方唯一 | 两个入口共用 `addMembersCore`（site/transit），merchant 为独立实现 → 幂等改动落在 core 即同时覆盖 ID1/ID2 | `grep -rn 'addMembersCore' backend/handlers/*.go` |
| 前端消费 | 仅 `frontend-pc` 两组件读 `directly_added?.length`；`already_member` 目前无消费方 | `grep -rn 'directly_added' frontend-pc/src` |
| 端点注册表 | 三端点均已在 `backend/main.go` 注册（`:572` site、`:710` transit、`:535` merchant） | `bash scripts/api-endpoint-check.sh --extract` |
| 既有断言（翻转） | 仅两处断言旧「重复添加 → 400」，全仓无其它 | `grep -rn '重复添加\|second add should be a no-op' backend/handlers/*_test.go` |
| 夹具可复用 | `newIAM3139`（含 `allBindsOK3139=-1` / `bindCount()`）、`router3139`、`postJSON3139`、`seedSite3139`、`seedUser3139`、`seedMerchant3139`、`siteMembers3139`、`msgCJK3139`、`listLen3139`、`hasField3139`、`tok3139`；商户路由 `addMember3136` / `decodeMerchant3136` / `memberCount3136` | `grep -n '^func ' backend/handlers/site_member_3139_test.go backend/handlers/merchant_member_3136_test.go` |

**Source of truth 优先级**：Issue #3152 `proposed_acceptance`（Follow-up 前置单 #3139 的 D8 授权）> `docs/spec/api/api.md` §12（三端点同构）+ 商户幂等条目（#3136 RC4 已冻结）> handler 实现 > 既有测试。冲突面只有 ID4/ID5 两处，均由本单按目标口径收敛。

**差异核对 / 正文偏差**：Issue 正文 `evidence` 行的行号（`site_member.go:150-160`、`transit_site_admin.go:475-478`、`merchant_member.go:526-540`）与 claim base 实况略有偏移（实为 `:141-155`、`:466-478`、`:426-434`），语义一致；正文 `proposed_acceptance` 的「`data.already_member` 或等价标记」在本计划落地为**条目级** `data.directly_added[].already_member`（= #3136 已冻结的商户形状，不新造顶层布尔键，避免破坏既有消费方）。

**损坏输入拒绝规则**（必须各自走到显式分支，禁止静默当「已存在」）：
- `user_ids: []` / 条目缺 `user_id` → `directly_added` 与 `bind_errors` 同时为空 → 保持各端点既有 `400`（site `40001`、transit `40002`）——由 `TestAddMemberInvalidStillFails3152` 钉死，防止「幂等」把非法请求也吞成 2xx。
- 存在性查询返回**非 `ErrRecordNotFound` 错误**（连接失败等）→ `500/50000` + 「无法校验成员关系，请重试」并写日志，禁止把 DB 错误当「不存在」继续插入。
- 请求角色为技师（`repair_technician`）→ 既有 `400/40002` 守卫在 core 内、**先于**幂等判定执行 → 语义不变（不在本单改）。

**工具预检**：
- `-overlay` 只替换声明的产品文件（r1/r2 红样只换 `backend/handlers/site_member_common.go`），测试文件与 `merchant_member.go` 保持工作树版本；若 overlay 后编译失败视为 `fixture_mismatch` 升级（`scripts/escalation_router.sh`），不得删用例或放宽断言。
- 红样运行**允许** `go test` 非 0，但必须从日志取到旧行为 token（`*_RETRY_STATUS=400`）；取不到 → `R1_OK`/`R2_OK` 记 0（不得静默判绿）。
- 盲区：mock IAM 不模拟组织树 → `#2114` P1 门控在夹具里通过 `NAMESPACE_ADMIN` actor（`adminLevel=true`）绕过，P1 语义由既有 `TestP1Gate2114_*` 覆盖，本单不重测。
- 重命令边界：runner 内只有 `go build ./...`、`go test ./handlers -run '<选择器>'`、`go test ./... -run '^$'`（编译冒烟），全部经 `scripts/heavy-run.sh --scope host`；**不跑全量**（P20）。

### 2. 变更点与实现

#### 2.1 `backend/handlers/site_member_common.go` — 已是成员 = 幂等成功（ID1/ID2 唯一修复点）

`:364-370`（`Count` + `continue`）改为存在性查询 + 条目产出：

```go
		// #3152（与 #3136 RC4 同口径）：已是本网点成员 = 幂等成功，不是「没有可添加的用户」。
		// 重复提交（表单双击 / 网关重放 / new_users 原样重放）必须 2xx，且不重复插行、
		// 不重复调 IAM 写。判定谓词与唯一约束 (tenant_id, site_id, user_id) 完全一致
		// （migration 026 idx_site_members_unique），不得只看 (site_id, user_id)。
		var existing models.SiteMember
		err := db.Where("tenant_id = ? AND site_id = ? AND user_id = ?", tenantID, siteID, userID).
			First(&existing).Error
		if err == nil {
			res.DirectlyAdded = append(res.DirectlyAdded, gin.H{
				"user_id":        userID,
				"role":           existing.Role, // 既有角色为准：本端点不改角色（PUT 负责）
				"already_member": true,
				"message":        alreadyMemberNotice(site),
			})
			continue
		}
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("[AddMember] member lookup failed site=%s user=%s err=%v", siteID, userID, err)
			return res, &addMemberFail{http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "无法校验成员关系，请重试",
			}}
		}
```

新增（同文件，紧随 `deferredRoleEntry`）：

```go
// alreadyMemberNotice 返回「已是成员」的中文提示（#3152）。
// 普通网点与中转网点共用本 core，文案按站点类型区分；该文案是响应契约的一部分
// （docs/spec/api/api.md §「成员创建失败语义与网点跨租户闸门」），不得随端点漂移。
func alreadyMemberNotice(site models.Site) string {
	if site.Type == "transit" {
		return "该用户已是本中转网点成员，无需重复添加"
	}
	return "该用户已是本网点成员，无需重复添加"
}
```

- `errors` 与 `gorm` 已在本文件 import（`:17`、`:24`），无需新增依赖。
- 首次添加分支（bind/模板/`db.Create` + `directlyAdded` 追加）**零改动** → `201/20100`（site）、`200/20000`（transit）与 `{user_id, role}` 条目形状逐字不变。
- 两个调用方的「`DirectlyAdded` 为空」分支（`site_member.go:141-155`、`transit_site_admin.go:466-478`）**不改**：幂等命中后 `DirectlyAdded >= 1`，自然走成功分支；两空（无可添加用户）仍 `400`。

#### 2.2 `backend/handlers/merchant_member.go` — 条目补中文提示（ID3）

`:426-434` 的 `already_member` 条目追加 `message`：

```go
		if err := db.Where("merchant_id = ? AND user_id = ?", merchantID, userID).
			First(&existingMember).Error; err == nil {
			directlyAdded = append(directlyAdded, gin.H{
				"user_id":        userID,
				"role":           existingMember.Role,
				"already_member": true,
				// #3152：与 site/transit 条目同形（已是成员时带中文提示）。
				"message": "该用户已是本商户成员，无需重复添加",
			})
			continue
		}
```

幂等语义、`201/20100`、`already_member` 均不变（#3136 冻结）。

#### 2.3 `backend/handlers/member_already_3152_test.go`（新，HTTP 级，复用 3139/3136 夹具）

统一写法：**先把所有观测值算出来并 `t.Logf("#3152 <NAME>=%d", v)`，再做 `require`/`assert`**（红样运行靠日志取值，`require` 提前中止不得吞掉 token）。

| 用例 | 夹具（精确） | token（→ 期望，绿样） |
|------|--------------|----------------------|
| `TestSiteAddMemberAlreadyMember3152` | site `{tenant_id: shared, org_id: siteOrg, type: "normal"}`；actor `{tid: shared, oid: nsOrg, role: NAMESPACE_ADMIN}`；用户 U `{tenant_id: shared, org_id: siteOrg, status: active}`；`newIAM3139(t, allBindsOK3139)`；① POST `{"user_ids":[{"user_id":U,"role":"site_member"}]}`；② 同 body 重试；③ 重试但 `role: "site_admin"` | `SITE_FIRST_STATUS=201`、`SITE_FIRST_CODE=20100`、`SITE_FIRST_ALREADY_FIELD=0`（首次条目不携带 `already_member`）、`SITE_FIRST_MSG_FIELD=0`、`SITE_RETRY_STATUS=201`、`SITE_RETRY_CODE=20100`、`SITE_ALREADY=1`、`SITE_MSG_CJK=1`、`SITE_MEMBER_ROWS=1`、`SITE_BIND_CALLS=1`、`SITE_ROLE_KEPT=1`、`SITE_ROLE_DIFF_STATUS=201`、`SITE_ROLE_DIFF_ALREADY=1`、`SITE_ROLE_DIFF_ROLE_KEPT=1`（响应角色与 DB 角色均为 `site_member`，未被写成 `site_admin`） |
| `TestTransitAddMemberAlreadyMember3152` | transit site `{tenant_id: platform, org_id: branchOrg, type: "transit"}`；actor `{tid: platform, oid: nsOrg, role: NAMESPACE_ADMIN}`；用户 U `{tenant_id: platform, org_id: branchOrg}`；① POST `{"user_id":U,"role":"site_member"}`；② 同 body 重试；③ 重试 `role: "site_admin"` | `TRANSIT_FIRST_STATUS=200`、`TRANSIT_FIRST_CODE=20000`、`TRANSIT_FIRST_ALREADY_FIELD=0`、`TRANSIT_RETRY_STATUS=200`、`TRANSIT_RETRY_CODE=20000`、`TRANSIT_ALREADY=1`、`TRANSIT_MSG_CJK=1`、`TRANSIT_MEMBER_ROWS=1`、`TRANSIT_BIND_CALLS=1`、`TRANSIT_ROLE_KEPT=1`、`TRANSIT_ROLE_DIFF_STATUS=200`、`TRANSIT_ROLE_DIFF_ROLE_KEPT=1` |
| `TestMerchantAddMemberAlreadyMember3152` | merchant `{tenant_id: shared, org_id: orgA}`（`seedMerchant3139`）；actor `{tid: shared, oid: nsOrg, role: NAMESPACE_ADMIN}`；用户 U `{tenant_id: shared, org_id: orgA}`；`addMember3136` 驱动真实路由；① POST `{"user_id":U,"role":"site_member"}`；② 重试 `role: "merchant_admin"` | `MERCHANT_FIRST_STATUS=201`、`MERCHANT_FIRST_CODE=20100`、`MERCHANT_FIRST_ALREADY_FIELD=0`、`MERCHANT_RETRY_STATUS=201`、`MERCHANT_RETRY_CODE=20100`、`MERCHANT_ALREADY=1`、`MERCHANT_MSG_CJK=1`、`MERCHANT_MEMBER_ROWS=1`、`MERCHANT_ROLE_KEPT=1` |
| `TestAddMemberInvalidStillFails3152` | 同 site / transit 夹具，body `{"user_ids":[]}`（`directly_added` 与 `bind_errors` 同时为空） | `INVALID_SITE_STATUS=400`、`INVALID_SITE_CODE=40001`、`INVALID_TRANSIT_STATUS=400`、`INVALID_TRANSIT_CODE=40002` |

断言口径：`*_MEMBER_ROWS` 由 `siteMembers3139` / `memberCount3136` 直读测试库（不用响应体自证）；`*_BIND_CALLS` 取 mock 的 `bindCount()`（重试前后不得增加）；`*_ROLE_KEPT` = 响应 `data.directly_added[0].role` 与 DB `site_members.role` / `merchant_members.role` 相等；`*_MSG_CJK` 复use `msgCJK3139`。

#### 2.4 既有断言翻转（ID5，强制）

| 文件:行 / 用例 | 旧期望 | 新期望 | 理由 |
|----------------|--------|--------|------|
| `backend/handlers/transit_site_admin_test.go:296-299`（`TestTransitSiteMemberIAMSync`） | 重复添加 → `400` | `200` + `code=20000` + `data.directly_added[0].already_member=true` | 本单冻结口径：三端点幂等（AGENTS.md「语义变更必须翻转旧断言」） |
| `backend/handlers/transit_site_admin_2552_test.go:319-321`（`TestTransitMemberScope2552_RepeatedAddKeepsSingleRow`） | 重复添加 → `http.StatusBadRequest`（注释「second add should be a no-op」） | `http.StatusOK`；同用例后续三项断言（成员行数 1、`tenant_id` 锚、IAM 绑定目标 = 站点 org）**保持并加强**为「重试后 bind 次数不增」 | 同上；该用例的原始意图（「no-op」）正是幂等成功 |

其余既有断言保持（复跑核对清单）：`TestSiteAddMemberAllFail3139`、`TestTransitAddMemberAllFail3139`（全失败 502 语义不变）、`TestSiteAddMemberScope3139`（闸门不变）、`TestTransitMemberScope2552_NewUserTenantIsLocal`、`TestMerchantAddMemberRetry3136` / `TestMerchantAddMemberFailure3136`（商户条目新增 `message` 不影响既有断言）、`TestSiteMember2934_AddMemberGates`、`TestP1Gate2114_*`。扫描确认：全仓断言「重复添加 → 400」仅上述两处（`grep -rn '重复添加\|second add should be a no-op' backend/handlers/*_test.go`）。

#### 2.5 `docs/spec/api/api.md` — 契约翻转（Core Update）

| 位置（claim base） | 现文 | 改为 |
|--------------------|------|------|
| `:552` | 「**幂等（已是成员）**：网点/中转入口仍为 `400/40001` / `40002`，与商户路径的 `already_member` 不同（对称化另立 Issue）。」 | 「**幂等（已是成员，三端点统一）**：`POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members`、`POST /api/admin/merchants/:id/members` 命中「已存在成员行」时一律幂等成功——状态码与 code 保持各端点既有成功码（依次 `201/20100`、`200/20000`、`201/20100`），该条目为 `{user_id, role(=既有角色), already_member: true, message(=中文提示)}`；**不**新增成员行、**不**重复调用 IAM 写接口、**不**隐式改角色（改角色走各自 `PUT` 端点）。`directly_added` 与 `bind_errors` **同时为空**（请求无可识别/可添加条目）才保持 `400/40001`（site、merchant）/ `400/40002`（transit）。」 |
| `:548` | 失败语义段（全失败 → 502） | 段末追加一句：「`directly_added` 为空且 `bind_errors` 为空 = 无可添加条目 → 各端点既有 `400`；「已是成员」自 #3152 起不再落入该分支。」 |
| `:7970` | `directly_added` 行：「…已是本商户成员时附 `already_member: true`（其余条目不带该键）」 | 补「并附 `message`（中文提示）」+ 交叉引用 §12「三端点统一幂等」 |
| `:7978` | 商户幂等 bullet | 补「该条目另带 `message`（中文提示）；网点/中转入口同形（#3152）」 |

#### 2.6 `scripts/verify-3152.sh`（新，`source scripts/verify-lib.sh`）

`FIX_REF` = 最新 `fix(issue-3152)` 提交；`BASE_REF` = 首个 `fix(issue-3152)` 的父提交（无 fix 时取 HEAD）。一次性测试库由环境提供（`TUNELOOP_TEST_DB` 默认 `tuneloop_test_3152`；DB 不可达 → `go test` 非 0，禁 skip）。重命令经 `scripts/heavy-run.sh --scope host`。

token 约定（避免计划 / 用例 / runner 三处手写漂移）：用例只输出中性 token `#3152 <NAME>=<int>`；runner 按行映射为合同名——红样加 `RED_` 前缀（`SITE_RETRY_STATUS`→`RED_SITE_STATUS`、`SITE_RETRY_CODE`→`RED_SITE_CODE`、`SITE_ALREADY`→`RED_SITE_ALREADY`；`TRANSIT_*` 同理），绿样加 `GREEN_` 前缀（`SITE_FIRST_STATUS`→`GREEN_SITE_FIRST_STATUS` …），r3/r5 保持原名。红/绿运行多产出的 token 不在合同内，不影响 `contract-tokens.sh --verify`（只校验合同列出的 token）。

| 模式 | artifact | 步骤与 token |
|------|----------|--------------|
| `r1` | `docs/evidence/3152/R1-site-idempotent-redgreen.txt` | 红样（`-overlay` 把 `backend/handlers/site_member_common.go` 换回 `BASE_REF`）跑 `^TestSiteAddMemberAlreadyMember3152$` → `RED_SITE_STATUS=400`、`RED_SITE_CODE=40001`、`RED_SITE_ALREADY=0`；绿样（工作树，同用例）→ `GREEN_SITE_FIRST_STATUS=201`、`GREEN_SITE_FIRST_CODE=20100`、`GREEN_SITE_FIRST_ALREADY_FIELD=0`、`GREEN_SITE_STATUS=201`、`GREEN_SITE_CODE=20100`、`GREEN_SITE_ALREADY=1`、`GREEN_SITE_MSG_CJK=1`、`GREEN_SITE_MEMBER_ROWS=1`、`GREEN_SITE_BIND_CALLS=1`、`GREEN_SITE_ROLE_KEPT=1`、`GREEN_SITE_ROLE_DIFF_STATUS=201`、`GREEN_SITE_ROLE_DIFF_ALREADY=1`、`GREEN_SITE_ROLE_DIFF_ROLE_KEPT=1`；`R1_OK=1` |
| `r2` | `docs/evidence/3152/R2-transit-idempotent.txt` | 红样（同一 overlay）跑 `^TestTransitAddMemberAlreadyMember3152$` → `RED_TRANSIT_STATUS=400`、`RED_TRANSIT_CODE=40002`；绿样 → `GREEN_TRANSIT_FIRST_STATUS=200`、`GREEN_TRANSIT_FIRST_CODE=20000`、`GREEN_TRANSIT_FIRST_ALREADY_FIELD=0`、`GREEN_TRANSIT_STATUS=200`、`GREEN_TRANSIT_CODE=20000`、`GREEN_TRANSIT_ALREADY=1`、`GREEN_TRANSIT_MSG_CJK=1`、`GREEN_TRANSIT_MEMBER_ROWS=1`、`GREEN_TRANSIT_BIND_CALLS=1`、`GREEN_TRANSIT_ROLE_KEPT=1`、`GREEN_TRANSIT_ROLE_DIFF_STATUS=200`、`GREEN_TRANSIT_ROLE_DIFF_ROLE_KEPT=1`；`R2_OK=1` |
| `r3` | `docs/evidence/3152/R3-merchant-symmetry-invalid.txt` | 绿样跑 `^(TestMerchantAddMemberAlreadyMember3152|TestAddMemberInvalidStillFails3152)$` → `MERCHANT_FIRST_STATUS=201`、`MERCHANT_FIRST_CODE=20100`、`MERCHANT_FIRST_ALREADY_FIELD=0`、`MERCHANT_RETRY_STATUS=201`、`MERCHANT_RETRY_CODE=20100`、`MERCHANT_ALREADY=1`、`MERCHANT_MSG_CJK=1`、`MERCHANT_MEMBER_ROWS=1`、`MERCHANT_ROLE_KEPT=1`、`INVALID_SITE_STATUS=400`、`INVALID_SITE_CODE=40001`、`INVALID_TRANSIT_STATUS=400`、`INVALID_TRANSIT_CODE=40002`；`R3_OK=1` |
| `r4` | `docs/evidence/3152/R4-build-neighbors-parity.txt` | `cd backend && go build ./...` → `BUILD_EXIT=0`；`cd backend && go test ./... -run '^$' -count=1`（编译冒烟）→ `COMPILE_SMOKE_EXIT=0`；邻居 6 例（见下）→ `NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`；文案一致性闸：`grep -o '无需重复添加' backend/handlers/*.go`（排除 `_test.go`）计数 → `PARITY_ALREADY_CN_MSGS=3`；`R4_OK=1` |
| `r5` | `docs/evidence/3152/R5-doc-contract.txt` | 文档契约闸（`docs/spec/api/api.md`）：幂等段同时含 `already_member` 与三端点路径 → `DOC_UNIFIED_IDEMPOTENT=1`；旧口径串 `网点/中转入口仍为` 计数 → `DOC_OLD_400_LINE_REMAINS=0`；商户 `directly_added` 行含 `message` → `DOC_MERCHANT_DIRECT_ADDED_MSG=1`；`R5_OK=1` |

r4 邻居集（`-run '^(TestSiteAddMemberAllFail3139|TestTransitAddMemberAllFail3139|TestTransitMemberScope2552_RepeatedAddKeepsSingleRow|TestTransitMemberScope2552_NewUserTenantIsLocal|TestMerchantAddMemberRetry3136|TestMerchantAddMemberFailure3136)$'`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 网点入口「已是本网点成员」幂等成功（400 → 201/20100 + already_member + 中文提示，行数不增、IAM 不重复写、角色不被隐式改写） | `backend/handlers/site_member_common.go` | `POST /api/sites/:id/members` | 同一 `user_ids` 重试两次（同角色）+ 第三次异角色 | 后端 API | 修前 `400/40001` + 无 `already_member`；修后首次 `201/20100` + 条目不携带 `already_member`，重试 `201/20100` + `already_member=true` + 中文 `message` + 成员行 1 + bind 调用 1（不增）+ 角色保持 `site_member` | `bash scripts/verify-3152.sh r1` → `docs/evidence/3152/R1-site-idempotent-redgreen.txt` |
| R2 中转网点入口同源幂等（400/40002 → 200/20000），成功码不变 | `backend/handlers/site_member_common.go` | `POST /api/admin/transit-sites/:id/members` | 同一用户重试 + 异角色重试 | 后端 API | 修前 `400/40002`；修后首次 `200/20000`、重试 `200/20000` + `already_member=true` + 中文 `message` + 成员行 1 + bind 调用 1 + 角色保持 | `bash scripts/verify-3152.sh r2` → `docs/evidence/3152/R2-transit-idempotent.txt` |
| R3 商户条目与两端同形（补中文 `message`）+ 非法输入仍 400 | `backend/handlers/merchant_member.go`、`backend/handlers/site_member_common.go` | `POST /api/admin/merchants/:id/members`、`POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members` | 商户重试异角色；三端点空 `user_ids` | 后端 API | 商户首次 `201/20100`（无 `already_member`）、重试 `201/20100` + `already_member=true` + 中文 `message` + 行 1 + 角色保持；空 `user_ids` → site `400/40001`、transit `400/40002` | `bash scripts/verify-3152.sh r3` → `docs/evidence/3152/R3-merchant-symmetry-invalid.txt` |
| R4 构建 + 编译冒烟 + 邻居回归 + 三端点中文文案一致性 | `backend/handlers/site_member_common.go`、`backend/handlers/merchant_member.go`、`backend/handlers/transit_site_admin_test.go`、`backend/handlers/transit_site_admin_2552_test.go` | `bash scripts/verify-3152.sh r4`（构建 / 冒烟 / 邻居 6 例 / 静态文案计数） | 全仓编译 + 受影响用例族 | 后端 | 构建 exit 0、冒烟 exit 0、邻居 6/6 通过、三处中文提示字面量计数 3 | `bash scripts/verify-3152.sh r4` → `docs/evidence/3152/R4-build-neighbors-parity.txt` |
| R5 API 契约文档翻转（旧「仍为 400」口径清除） | `docs/spec/api/api.md` | `bash scripts/verify-3152.sh r5`（静态文档契约闸） | 文档幂等段 / 商户条目行 | 文档 | 幂等段含 `already_member` 与三端点路径；旧口径串 0 次；商户条目行含 `message` | `bash scripts/verify-3152.sh r5` → `docs/evidence/3152/R5-doc-contract.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 一次性测试库 + `newIAM3139(t, allBindsOK3139)`；site `{id: S, tenant_id: shared, org_id: siteOrg, type: normal, status: active}`；actor `{ContextKeyTenantID: shared, ContextKeyOrgID: nsOrg, ContextKeyRole: NAMESPACE_ADMIN}`；用户 U `{tenant_id: shared, org_id: siteOrg, status: active}`；请求序列 ①`{"user_ids":[{"user_id":U,"role":"site_member"}]}` ②同 body ③`role: site_admin` | `SiteMemberHandler.AddMember`（`site_member.go:77`）→ `addMembersCore`（`site_member_common.go:210`） | `docs/evidence/3152/R1-site-idempotent-redgreen.txt` | 首行 provenance；`RED_SITE_STATUS=400`、`RED_SITE_CODE=40001`、`RED_SITE_ALREADY=0`；`GREEN_SITE_FIRST_STATUS=201`、`GREEN_SITE_FIRST_CODE=20100`、`GREEN_SITE_FIRST_ALREADY_FIELD=0`、`GREEN_SITE_STATUS=201`、`GREEN_SITE_CODE=20100`、`GREEN_SITE_ALREADY=1`、`GREEN_SITE_MSG_CJK=1`、`GREEN_SITE_MEMBER_ROWS=1`、`GREEN_SITE_BIND_CALLS=1`、`GREEN_SITE_ROLE_KEPT=1`、`GREEN_SITE_ROLE_DIFF_STATUS=201`、`GREEN_SITE_ROLE_DIFF_ALREADY=1`、`GREEN_SITE_ROLE_DIFF_ROLE_KEPT=1`；`R1_OK=1`；末行 `RESULT: PASS` | 只把 400 改成 200 而不产出条目 → `GREEN_SITE_ALREADY` 取 0、`R1_OK` 记 0；幂等分支仍写库 → `GREEN_SITE_MEMBER_ROWS` 取 2；幂等分支仍调 IAM bind → `GREEN_SITE_BIND_CALLS` 取 2；隐式改角色 → `GREEN_SITE_ROLE_DIFF_ROLE_KEPT` 取 0；红样取到 201（overlay 未生效）→ `RED_SITE_STATUS` 不是 400 |
| R2 | transit site `{tenant_id: platform, org_id: branchOrg, type: transit}`；actor `{tid: platform, oid: nsOrg, role: NAMESPACE_ADMIN}`；用户 U `{tenant_id: platform, org_id: branchOrg}`；请求 ①`{"user_id":U,"role":"site_member"}` ②同 body ③`role: site_admin` | `AddTransitSiteMember`（`transit_site_admin.go:419`）→ `addMembersCore` | `docs/evidence/3152/R2-transit-idempotent.txt` | 首行 provenance；`RED_TRANSIT_STATUS=400`、`RED_TRANSIT_CODE=40002`；`GREEN_TRANSIT_FIRST_STATUS=200`、`GREEN_TRANSIT_FIRST_CODE=20000`、`GREEN_TRANSIT_FIRST_ALREADY_FIELD=0`、`GREEN_TRANSIT_STATUS=200`、`GREEN_TRANSIT_CODE=20000`、`GREEN_TRANSIT_ALREADY=1`、`GREEN_TRANSIT_MSG_CJK=1`、`GREEN_TRANSIT_MEMBER_ROWS=1`、`GREEN_TRANSIT_BIND_CALLS=1`、`GREEN_TRANSIT_ROLE_KEPT=1`、`GREEN_TRANSIT_ROLE_DIFF_STATUS=200`、`GREEN_TRANSIT_ROLE_DIFF_ROLE_KEPT=1`；`R2_OK=1`；末行 `RESULT: PASS` | 顺手把中转成功码改成 201 → `GREEN_TRANSIT_STATUS`/`GREEN_TRANSIT_FIRST_STATUS` 不再是 200/20000；中转仍 400 → `GREEN_TRANSIT_STATUS` 取 400；文案串到普通网点串 → `PARITY_ALREADY_CN_MSGS` 在 R4 掉计数 |
| R3 | merchant `{tenant_id: shared, org_id: orgA, status: active}`（`seedMerchant3139`）；actor 同 R1；用户 U `{tenant_id: shared, org_id: orgA}`；①`{"user_id":U,"role":"site_member"}` ②同 body 但 `role: merchant_admin`；另：site/transit 夹具 + `{"user_ids":[]}` | `MerchantMemberHandler.AddMember`（`merchant_member.go`）、`SiteMemberHandler.AddMember`、`AddTransitSiteMember` | `docs/evidence/3152/R3-merchant-symmetry-invalid.txt` | 首行 provenance；`MERCHANT_FIRST_STATUS=201`、`MERCHANT_FIRST_CODE=20100`、`MERCHANT_FIRST_ALREADY_FIELD=0`、`MERCHANT_RETRY_STATUS=201`、`MERCHANT_RETRY_CODE=20100`、`MERCHANT_ALREADY=1`、`MERCHANT_MSG_CJK=1`、`MERCHANT_MEMBER_ROWS=1`、`MERCHANT_ROLE_KEPT=1`、`INVALID_SITE_STATUS=400`、`INVALID_SITE_CODE=40001`、`INVALID_TRANSIT_STATUS=400`、`INVALID_TRANSIT_CODE=40002`；`R3_OK=1`；末行 `RESULT: PASS` | 空 `user_ids` 被幂等逻辑吞成 2xx → `INVALID_SITE_STATUS`/`INVALID_TRANSIT_STATUS` 不再是 400；商户条目未补 `message` → `MERCHANT_MSG_CJK` 取 0；商户幂等被改成 200 → `MERCHANT_RETRY_STATUS` 取 200 |
| R4 | 工作树（fix commit）+ 主工作树 `tmp/` 作为 `TMPDIR`；邻居 6 个顶层用例；三处中文提示字面量 | `cd backend` 构建/测试 + 源码静态抽取 | `docs/evidence/3152/R4-build-neighbors-parity.txt` | 首行 provenance；`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`、`PARITY_ALREADY_CN_MSGS=3`、`R4_OK=1`；末行 `RESULT: PASS` | 忘记了翻转旧断言 → `TestTransitMemberScope2552_RepeatedAddKeepsSingleRow` / `TestTransitSiteMemberIAMSync` 转红 → `NEIGHBOR_PASS` < 6；只改 site 不改 transit 文案 → `PARITY_ALREADY_CN_MSGS` 取 2；编译失败 → `BUILD_EXIT`/`COMPILE_SMOKE_EXIT` 非 0 |
| R5 | `docs/spec/api/api.md`（fix commit 版本） | 静态文档契约闸（`grep` 段/行） | `docs/evidence/3152/R5-doc-contract.txt` | 首行 provenance；`DOC_UNIFIED_IDEMPOTENT=1`、`DOC_OLD_400_LINE_REMAINS=0`、`DOC_MERCHANT_DIRECT_ADDED_MSG=1`、`R5_OK=1`；末行 `RESULT: PASS` | 旧口径串未删 → `DOC_OLD_400_LINE_REMAINS` 取 1；商户 `directly_added` 行未补 `message` → `DOC_MERCHANT_DIRECT_ADDED_MSG` 取 0；幂等段只写「已统一」而无 `already_member` 字段 → `DOC_UNIFIED_IDEMPOTENT` 取 0 |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3152/evidence.json` 的 `build`/`commit`/`dirty` 一致（P12/P14）。
- **section order**：`provenance` → 红/绿运行日志摘要（`# <mode> ...` 注释行）→ 合同 token 行（按 R1→R5 行内顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **row count**：5 份产物；token 数 R1=17、R2=14、R3=14、R4=6、R5=4，与合同行逐行一致。
- **ID set**：成员行数（`site_members` / `merchant_members`）、角色真值、bind 调用次数一律从一次性测试库与 mock 直读，不用响应体自证。
- **language**：`already_member` 条目的 `message` 必须含 CJK（`*_MSG_CJK=1`）；不得出现上游英文原文。
- **derived values**：`PARITY_ALREADY_CN_MSGS` = 非测试 Go 文件里 `无需重复添加` 出现次数（site/transit/merchant 三处）。
- **negative**：见上表 negative 列（R1 五条、R2 三条、R3 三条、R4 三条、R5 三条）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3152/R1-site-idempotent-redgreen.txt | # build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false |
| docs/evidence/3152/R2-transit-idempotent.txt | # build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false |
| docs/evidence/3152/R3-merchant-symmetry-invalid.txt | # build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false |
| docs/evidence/3152/R4-build-neighbors-parity.txt | # build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false |
| docs/evidence/3152/R5-doc-contract.txt | # build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 真实 gin handler + 一次性测试库；`-overlay` 修前红样 + 修后绿样（同一用例） |
| R2 | runtime | 中转入口红绿；DB 行数 / mock bind 次数为断言源 |
| R3 | runtime | 商户条目形状 + 三端点非法输入负例 |
| R4 | runtime+build | 构建 + 编译冒烟 + 邻居 6 例 + 静态文案一致性 |
| R5 | static | `docs/spec/api/api.md` 文档契约闸（非用户面渲染行，不涉及呈现契约） |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3152.sh r1` | `docs/evidence/3152/R1-site-idempotent-redgreen.txt` | exit 0；首行 provenance；含 `RED_SITE_STATUS=400`、`RED_SITE_CODE=40001`、`RED_SITE_ALREADY=0`、`GREEN_SITE_FIRST_STATUS=201`、`GREEN_SITE_FIRST_CODE=20100`、`GREEN_SITE_FIRST_ALREADY_FIELD=0`、`GREEN_SITE_STATUS=201`、`GREEN_SITE_CODE=20100`、`GREEN_SITE_ALREADY=1`、`GREEN_SITE_MSG_CJK=1`、`GREEN_SITE_MEMBER_ROWS=1`、`GREEN_SITE_BIND_CALLS=1`、`GREEN_SITE_ROLE_KEPT=1`、`GREEN_SITE_ROLE_DIFF_STATUS=201`、`GREEN_SITE_ROLE_DIFF_ALREADY=1`、`GREEN_SITE_ROLE_DIFF_ROLE_KEPT=1`、`R1_OK=1`；末行 `RESULT: PASS` | 17 个 token 全为期望值且 `R1_OK` 为 1 | 重试仍 400（`GREEN_SITE_STATUS` 取 400）或红样取到 201（`RED_SITE_STATUS` 不是 400）→ `R1_OK` 取 0；幂等分支写库/调 IAM（`GREEN_SITE_MEMBER_ROWS` 取 2 或 `GREEN_SITE_BIND_CALLS` 取 2）→ `R1_OK` 取 0；隐式改角色（`GREEN_SITE_ROLE_DIFF_ROLE_KEPT` 取 0）→ `R1_OK` 取 0 | dev |
| R2 | `bash scripts/verify-3152.sh r2` | `docs/evidence/3152/R2-transit-idempotent.txt` | exit 0；首行 provenance；含 `RED_TRANSIT_STATUS=400`、`RED_TRANSIT_CODE=40002`、`GREEN_TRANSIT_FIRST_STATUS=200`、`GREEN_TRANSIT_FIRST_CODE=20000`、`GREEN_TRANSIT_FIRST_ALREADY_FIELD=0`、`GREEN_TRANSIT_STATUS=200`、`GREEN_TRANSIT_CODE=20000`、`GREEN_TRANSIT_ALREADY=1`、`GREEN_TRANSIT_MSG_CJK=1`、`GREEN_TRANSIT_MEMBER_ROWS=1`、`GREEN_TRANSIT_BIND_CALLS=1`、`GREEN_TRANSIT_ROLE_KEPT=1`、`GREEN_TRANSIT_ROLE_DIFF_STATUS=200`、`GREEN_TRANSIT_ROLE_DIFF_ROLE_KEPT=1`、`R2_OK=1`；末行 `RESULT: PASS` | 14 个 token 全为期望值且 `R2_OK` 为 1 | 中转成功码被改（`GREEN_TRANSIT_FIRST_STATUS` 不是 200 或 `GREEN_TRANSIT_FIRST_CODE` 不是 20000）→ `R2_OK` 取 0；重试仍 400（`GREEN_TRANSIT_STATUS` 取 400）→ `R2_OK` 取 0；红样取到 200（`RED_TRANSIT_STATUS` 不是 400）→ `R2_OK` 取 0 | dev |
| R3 | `bash scripts/verify-3152.sh r3` | `docs/evidence/3152/R3-merchant-symmetry-invalid.txt` | exit 0；首行 provenance；含 `MERCHANT_FIRST_STATUS=201`、`MERCHANT_FIRST_CODE=20100`、`MERCHANT_FIRST_ALREADY_FIELD=0`、`MERCHANT_RETRY_STATUS=201`、`MERCHANT_RETRY_CODE=20100`、`MERCHANT_ALREADY=1`、`MERCHANT_MSG_CJK=1`、`MERCHANT_MEMBER_ROWS=1`、`MERCHANT_ROLE_KEPT=1`、`INVALID_SITE_STATUS=400`、`INVALID_SITE_CODE=40001`、`INVALID_TRANSIT_STATUS=400`、`INVALID_TRANSIT_CODE=40002`、`R3_OK=1`；末行 `RESULT: PASS` | 14 个 token 全为期望值且 `R3_OK` 为 1 | 空 `user_ids` 被吞成 2xx（`INVALID_SITE_STATUS` 或 `INVALID_TRANSIT_STATUS` 不是 400）→ `R3_OK` 取 0；商户条目缺中文提示（`MERCHANT_MSG_CJK` 取 0）→ `R3_OK` 取 0；商户重试状态被改（`MERCHANT_RETRY_STATUS` 不是 201）→ `R3_OK` 取 0 | dev |
| R4 | `bash scripts/verify-3152.sh r4` | `docs/evidence/3152/R4-build-neighbors-parity.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`、`PARITY_ALREADY_CN_MSGS=3`、`R4_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R4_OK` 为 1 | 旧断言未翻转（`NEIGHBOR_PASS` 小于 6）→ `R4_OK` 取 0；三端点文案不一致（`PARITY_ALREADY_CN_MSGS` 不是 3）→ `R4_OK` 取 0；编译失败（`BUILD_EXIT`/`COMPILE_SMOKE_EXIT` 非 0）→ `R4_OK` 取 0 | dev |
| R5 | `bash scripts/verify-3152.sh r5` | `docs/evidence/3152/R5-doc-contract.txt` | exit 0；首行 provenance；含 `DOC_UNIFIED_IDEMPOTENT=1`、`DOC_OLD_400_LINE_REMAINS=0`、`DOC_MERCHANT_DIRECT_ADDED_MSG=1`、`R5_OK=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值且 `R5_OK` 为 1 | 旧口径串残留（`DOC_OLD_400_LINE_REMAINS` 取 1）→ `R5_OK` 取 0；商户条目行未补 `message`（`DOC_MERCHANT_DIRECT_ADDED_MSG` 取 0）→ `R5_OK` 取 0；幂等段缺 `already_member`（`DOC_UNIFIED_IDEMPOTENT` 取 0）→ `R5_OK` 取 0 | dev |

### Files（变更文件清单）

- `backend/handlers/site_member_common.go`
- `backend/handlers/merchant_member.go`
- `backend/handlers/member_already_3152_test.go`
- `backend/handlers/transit_site_admin_test.go`
- `backend/handlers/transit_site_admin_2552_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3152.sh`
- `docs/evidence/3152/plan.md`
- `docs/evidence/3152/R1-site-idempotent-redgreen.txt`
- `docs/evidence/3152/R2-transit-idempotent.txt`
- `docs/evidence/3152/R3-merchant-symmetry-invalid.txt`
- `docs/evidence/3152/R4-build-neighbors-parity.txt`
- `docs/evidence/3152/R5-doc-contract.txt`
- `docs/evidence/3152/evidence.json`
- `docs/evidence/3152/pre-ready-3152.json`

### Workload

- Size: M
- Basis: 7 个产品/测试/文档文件（2 个生产 handler + 1 个新测试 + 2 个既有断言翻转文件 + 1 个新 runner + 1 个 API 契约文档）+ 5 条证据行；无 migration、无新增端点、无外部仓库依赖；超出 selector 提示的 `max_files=5` 的 2 个文件均为**旧语义断言翻转**（AGENTS.md「语义变更：必须翻转旧断言」强制），不属范围扩张
- Confidence: high（三处缺陷按 `file:line` 定位；谓词与唯一约束逐字对齐；夹具全部复用 3136/3139 既有 mock 与 `testfixtures`）
- Checks（selector 输出）：`light-heavy`、`verification-matrix`、`plan-completeness`、`contract-check`、`external-api-check`；`WARN:CHECK_UNKNOWN_TAG` = `status:todo`、`followup:acceptance`（仓库标签词汇，非 check 模块）；`WARN:CHECK_CAP` 丢弃项（`enum-validation` / `reachability` / `silent-error-check` / `db-migration-check` / `core-doc-check` 等）按内联最小步骤处理：本单无新枚举、无 DDL/迁移、无新增静默吞错（反而新增显式 500），核心文档变更按 §2.5 逐条列出

## Core Update

`[Core Update Required]`（`docs/spec/api/api.md` 属 AGENTS.md `## Core Documents`；Issue 正文未附 `## Core Update` 章节，但正文 `proposed_acceptance` 明确要求「`docs/spec/api/api.md` 同步」，且该文件 `:552` 自身写着「对称化另立 Issue」= 本单授权来源，故按计划内 Core Update 执行，文档改动先于 handler 改动）。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|----------|----------|----------|------|
| `docs/spec/api/api.md:552` | 「**幂等（已是成员）**：网点/中转入口仍为 `400/40001` / `40002`，与商户路径的 `already_member` 不同（对称化另立 Issue）。」 | 改为「三端点统一幂等成功 + 条目字段 `{user_id, role(既有角色), already_member, message}` + 不增行/不重复调 IAM/不隐式改角色 + 两空才 400」 | 语义翻转（target_semantics），旧文已失效 |
| `docs/spec/api/api.md:548` | 全失败 → 502 段 | 段末追加「`directly_added` 与 `bind_errors` 同时为空 → 各端点既有 400；『已是成员』不再落入该分支」 | 明确「两空」唯一含义，防止把幂等成功误判成失败 |
| `docs/spec/api/api.md:7970` | `directly_added` 行只记 `already_member` | 补 `message`（中文提示）并交叉引用 §12「三端点统一幂等」 | 条目形状三端点对齐 |
| `docs/spec/api/api.md:7978` | 商户幂等 bullet | 补「该条目另带 `message`；网点/中转入口同形（#3152）」 | 同上 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 幂等判定谓词 = 本地成员行唯一约束：网点/中转用 `(tenant_id, site_id, user_id)`（`idx_site_members_unique`），商户沿用 `(merchant_id, user_id)`（#3136 现口径，`target_semantics`） | Architect | 本计划接受即锁定 | 若把网点谓词放宽成 `(site_id, user_id)`，会把跨 tenant 行当「已存在」→ 跳过插入但返回一条不属于本 tenant 的角色真值 → R1 `GREEN_SITE_ROLE_KEPT` 语义失去锚点，且与插入冲突面不一致 |
| D2 已是成员时**不做**隐式角色变更：响应与 DB 均保持既有角色，改角色走 `PUT`（`target_semantics`） | Architect + Owner | 本计划接受即锁定 | 若改为「顺手改角色」，会绕开 `PUT` 端点的 IAM 主角色同步与 `deferred_roles` 顺延逻辑（#2461/#2815），产生本地/IAM 角色分叉 → 明确否决 |
| D3 网点跨租户闸门位置与判定不变（#3139 D2 冻结）：同锚点重试在闸门放行并到达 core；锚点漂移后重复提交仍 `409/40911` | Architect | 本计划接受即锁定 | 若把闸门挪到幂等判定之后，等于对「已是成员」用户跳过归属校验；本单不改闸门，`40911` 的既有边界由 `TestSiteAddMemberScope3139` 邻居复跑守护 |
| D4 中文提示落**条目内** `message`（三端点同形），不改上级成功响应结构、不改成功码 | Architect | 本计划接受即锁定 | 若改成顶层 `data.already_member` 布尔键，需同时改 `site_member.go` / `transit_site_admin.go` 两个调用方（文件数 +2）且与 #3136 已冻结的商户条目形状分叉 → 明确否决（Issue 正文允许「等价标记」） |
| D5 PC 面板展示面（`directCount` 计数与 toast 措辞）不在本单 | Architect | 本计划接受即锁定 | `frontend-pc` 无可用测试 runner（`package.json` 无 vitest/jest），矩阵要求的渲染证据无法产出；本单只收口 API 契约，展示面如需另立（不阻塞本单验收） |
| D6 「无损输入」负例必须显式：空 `user_ids` 仍 400（R3 `INVALID_*`） | Architect | 本计划接受即锁定 | 若把两空也改成 2xx，会掩盖真实的空请求 bug，且与 #3139 D1「失败不得伪装成功」直接冲突 → R3 判红 |
| D7 旧断言翻转清单（强制，见 §2.4）：`transit_site_admin_test.go:296-299`、`transit_site_admin_2552_test.go:319-321` 必须同批修改 | Architect | 本计划接受即锁定 | 不翻转 → R4 `NEIGHBOR_PASS` < 6；静默保留旧断言 → 审计按 AGENTS.md「禁止保留与需求相反的测试」REJECT |
| D8 全量回归不在本单行级执行（#2651）：行级只跑受影响用例族 + 编译冒烟，全量由 `Gate-Board #2450` 波次承担 | Architect + Owner | Gate-Board #2450 需 OPEN 且含 `type:batch`（实况：OPEN + `type:batch`） | 看板关闭/换波 → `/work` 需重新绑定，否则 `E_GATE_SCOPE_UNBOUND` |
| D9 `WARN:CHECK_UNKNOWN_TAG`（`status:todo`、`followup:acceptance`）不映射任何 check 模块 | Architect | 本计划接受即锁定 | 若这两个标签后续被登记进 `prompts/checks/index.tsv`，`/work` 需按新模块补读，属本地状态，不阻断本单 |

## Out of Scope

- **PC 面板文案/计数**（`frontend-pc/src/components/SiteMemberManagement.jsx` 与 `MerchantMemberManagement.jsx` 的「成功添加 N 个用户」toast）：本单只交付 API 契约（`already_member` + `message`）；展示面需要可运行的渲染测试环境，另行处理（Decision Lock D5），不阻塞本单矩阵行。
- **已是成员时隐式改角色**：改角色走既有 `PUT` 端点（D2）。
- **邀请 / 申请路径语义**：`POST /api/sites/:id/invites/send` 的「已是本网点成员 → `40900`」与 `POST /api/sites/:id/members/apply` 不变。
- **`addMembersCore` 的其它分支**：`new_users` 建号、一人一号冲突（`40902`）、技师角色守卫（`40002`）、pending 账号 `deferred_roles` 顺延均不改。
- **跨租户闸门判定与位置**（D3）、`users.tenant_id` 写锚重构与存量回填。
- **「无可添加用户」分支的英文文案本地化**（`site_member.go:152` 与 `merchant_member.go:537` 的 `No valid users to add`）：该分支只在请求本身没有可识别条目时可达（PC 表单强制选择用户，不会触发），且「已是成员」自本单起不再落入该分支；属另一轮文案收敛。
- **IAM（beaconiam）侧改动**：无需上游变更。
- **全量回归**：由 `Gate-Board #2450` 波次承担（D8）。

## Dependencies

- 无

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3152 --summary-file tmp/pre-ready-3152-summary.md --changed-files tmp/pre-ready-3152-changed.txt --evidence-file docs/evidence/3152/evidence.json --report docs/evidence/3152/pre-ready-3152.json`
- 受影响命令（P4）：`bash scripts/verify-3152.sh r1`、`r2`、`r3`、`r4`、`r5`（本单五条合同行）。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 网点重复添加已是成员 → `400/40001` + 英文 `No valid users to add` | 表单双击 / 网关重试 / `new_users` 原样重放 | `addMembersCore` 命中既有成员行即 `continue`，不产出 `directly_added` | 既有用例只测「首次添加」与「全失败」，无「重复添加」正向用例 | 中转入口共用同一 core → 同源 `400/40002` | 共享 core（`site_member_common.go`） | R1 `RED_SITE_STATUS=400` → `GREEN_SITE_STATUS=201` | 三端点幂等用例入 R3/R1/R2；`PARITY_ALREADY_CN_MSGS` 静态闸防文案漂移 |
| 中转重复添加 → `400/40002`（把幂等成功报成失败） | 同上 | 同上（ID2） | `TestTransitMemberScope2552_RepeatedAddKeepsSingleRow` 把旧行为写成「no-op = 400」 | 网点入口 | 共享 core | R2 红绿 | 翻转该断言并加强「bind 次数不增」 |
| 商户幂等条目无中文提示，三端点条目形状不一致 | 商户路径重试 | #3136 只加 `already_member`，未定条目文案 | 商户用例只断言 `already_member` | 网点/中转条目 | `merchant_member.go` | R3 `MERCHANT_MSG_CJK=1` | 三端点统一 `message`；文档 §12 记字段 |
| 文档仍宣称「网点/中转入口仍为 400」与代码相反 | 读 `api.md:552` 的实现者 | #3139 D8 只写了「另立 Issue」，未闭环 | 文档无机器校验 | 商户条目行 `:7970` | `docs/spec/api/api.md` | R5 `DOC_OLD_400_LINE_REMAINS=0` | R5 文档契约闸纳入证据行 |
| 旧断言冻结旧语义（重复添加 → 400） | 语义变更后跑测试 | 验收只测 happy path，未同步翻转断言 | — | `transit_site_admin_test.go` / `transit_site_admin_2552_test.go` | 测试文件 | R4 邻居 6/6 | 计划强制列「翻转清单」（§2.4 / D7） |
| 存在性查询用错谓词（只看 site+user）会把跨 tenant 行当已存在 | 多 tenant 同 site 数据 | 未把判定与唯一约束对齐 | 单 tenant 夹具掩盖 | 商户路径（`(merchant_id,user_id)`，无 tenant 维度） | core 查询 | R1 `GREEN_SITE_MEMBER_ROWS=1` + 角色真值断言 | 计划 §0.1 钉死谓词 = 唯一约束；迁移文件引用入 Input Truth |
| 幂等分支误写库 / 误调 IAM 写接口 | 重试 | 在 `continue` 之前插入了写操作 | 只断言状态码不断言副作用 | transit 同源 | core | R1 `GREEN_SITE_BIND_CALLS=1`、R2 `GREEN_TRANSIT_BIND_CALLS=1` | 副作用（行数/bind 次数）纳入合同 token |
| 「幂等」实现把空请求也吞成 2xx | `user_ids: []` | 把「无条目」也当「已存在」 | 无非法输入用例 | 三端点 | callers（两空分支保持不变） | R3 `INVALID_SITE_STATUS=400` / `INVALID_TRANSIT_STATUS=400` | 显式负例入合同（D6） |

