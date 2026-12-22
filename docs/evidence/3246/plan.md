## Accepted Plan (Rev 2)

Issue: #3246 — [P1] 乐器按 ID 写/读端点仍缺组织级隔离（status/batch/media/scrap/lost/restore/GET）
Checks-Index: v1

> **Rev 2 变更范围（Rev 1 → Rev 2，仅计划缺口修复）**
>
> - 触发：执行侧 Investigation Packet（comment #7，`root_cause: plan_gap`）：迁移版本号冲突/过期、`GET media` 跨租户既有断言与 D6 矛盾、loss 夹具与 D5 新谓词冲突未列入 Files。
> - 采纳 **Option A** 三项：
>   1. 迁移改版本 `20261222001_instrument_org_backfill_3246.{up,down}.sql`（`20261209001` 已被 `site_type_enum_3256` 占用；当前 develop 最大版本 `20261220001_repair_request_created_by`，新版本号大于它）。
>   2. **翻转** `backend/handlers/instruments_media_2276_test.go:70-78` 的跨租户 `GET /api/instruments/:id/media` 断言 `200 + 0 groups → 404`（D6 哨兵取行）；同批翻转 `backend/handlers/instruments_misc_2276_test.go:65-68` 的跨租户 `GET /api/instruments/:id/activity-log` 隐式 200 断言 → 显式 404（同一语义面）。两文件列入 Files。
>   3. **修正既有夹具（不改断言）**：`backend/handlers/instrument_loss_test.go:85-89` `mkLossInstrument` 的 `OrgID: &f.tenantID → &f.siteOrg`（与 actor `OrgID=siteOrg` 对齐），并把该文件列入 Files；`TestInstrumentLoss*` / `TestInstrumentLoss2510_*` 断言一字不改。
> - 新增 Decisions **D17**（既有断言翻转与夹具修正清单）、**D18**（哨兵落点：请求 bind/parse 校验之后）、**D19**（by-ID 读取哨兵 vs 列表 #3234 谓词分工）；D4/D6/D7/D8/D9 措辞按 `develop` 实际（#3234 已合入、#3241 已 done/合入）更新。
> - 新增 R6 跨租户 token `RD_MEDIA_XTENANT_HTTP` / `RD_ACTIVITY_XTENANT_HTTP`（锁定翻转后的 404 语义）；R8 迁移文件名同步；R9 回归族补入受影响族。
> - R1–R5、R7、R10、R11 的 token 与期望值不变。

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract,security,backend" --files "backend/handlers/api.go,backend/handlers/instrument.go,backend/handlers/pricing.go,backend/handlers/instrument_media.go,backend/handlers/instrument_loss.go,backend/handlers/instrument_scrap.go,backend/handlers/instrument_photo.go,backend/handlers/activity_log.go,backend/handlers/instrument_promo_override.go,backend/handlers/instrument_import.go,backend/service/instrument.go,backend/handlers/instrument_byid_scope_3246_test.go,backend/handlers/instruments_media_2276_test.go,backend/handlers/instruments_misc_2276_test.go,backend/handlers/instrument_loss_test.go,docs/spec/api/api.md,docs/spec/permissions.md,backend/database/migrations/20261222001_instrument_org_backfill_3246.up.sql,scripts/verify-3246.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - `WARN:CHECK_UNKNOWN_TAG security` / `WARN:CHECK_UNKNOWN_TAG backend`：两个标签不在 `prompts/checks/index.tsv`，按 D15 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：按命令文件”未选中即禁止打开”执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED golden-acceptance`（内联：G0 六列在本计划内自带，fixture/entry/artifact/assertions/negative 逐行给出）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：零 `frontend-*/src/**` 变更；PC 端 `userFacingErrorMessage` 已把 `40300` 映射为「暂无权限执行此操作」）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：本次仅数据回填 migration（无 DDL/无列变更），up/down 成对，见 D9）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **## Core Update**）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/title/label/locale/export 变更）。
> - 本轮未执行 `go build` / `go test` / `make` / 全量 pre-ready、未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | Issue 正文的「待收口端点」按 `backend/main.go` 路由注册列出 13 个；实测同一缺陷类还有 7 个 by-ID 端点（`POST /api/instruments/:id/photos/upload`、`GET /api/instruments/:id/photos/latest`、`GET /api/instruments/:id/media`、`GET /api/instruments/:id/activity-log`、`GET /api/instruments/:id/pricing-v2`、`PUT /api/instruments/:id/promo-overrides`、`GET /api/instruments/:id/promo-overrides`），本计划按「权威来源 = 路由注册」一并纳入（D13） | `backend/main.go:365`、`:398`、`:399`、`:422`、`:423`、`:425`、`:426`、`:427`-`:433`、`:434`、`:435`、`:460`、`:566`、`:567`、`backend/main.go:340` |
| 2 | `UpdateInstrumentStatus` 只 `id + tenant_id` 更新，跨网点可改 | `backend/handlers/instrument.go:1019`-`:1021` |
| 3 | `BatchUpdateInstrumentStatus` 逐条 `id + tenant_id` 更新，跨网点可改 | `backend/handlers/instrument.go:956`-`:958` |
| 4 | `BatchSetInstrumentPricing` 逐条按 `id + tenant_id` 取行后写价 | `backend/handlers/pricing.go:319`、取数在写入循环内 |
| 5 | `SetMediaDisplay` **完全不校验乐器存在性**，直接按 `instrument_id + tenant_id` 改媒体行 | `backend/handlers/instrument_media.go:306`-`:313` |
| 6 | `DeleteMediaBatch` / `DeleteSingleMedia` 按 `instrument_id + tenant_id` 删媒体行 + 物理文件 | `backend/handlers/instrument_media.go:341`、`:391` |
| 7 | `CreateInstrumentMedia` / `UploadDisplayImage` / `UploadCoverImage` 取乐器只 `id + tenant_id` | `backend/handlers/instrument_media.go:108`、`:554`、`:723` |
| 8 | `loadLossInstrument` 是第三套自写谓词：`current_site_id` → `sites.org_id == oid`，`CurrentSiteID == nil` 时**跳过校验**（fail-open），且不认多网点 membership | `backend/handlers/instrument_loss.go:46`-`:73` |
| 9 | `ScrapInstrument` 取乐器只 `id + tenant_id` | `backend/handlers/instrument_scrap.go:24` |
| 10 | `GetInstrumentByID` 取乐器只 `id + tenant_id`（读取面同样跨网点） | `backend/handlers/api.go:52` |
| 11 | `GetInstrumentMedia` / `GetLatestInstrumentPhotos` / `GetInstrumentActivityLog` / `GetInstrumentPricingV2` / `resolveOverrideAnchor` 全部只按 `tenant_id`（或 `instrument_id + tenant_id`）取数 | `backend/handlers/instrument_media.go:426`、`backend/handlers/instrument_photo.go:375`、`backend/handlers/activity_log.go:63`、`backend/handlers/pricing.go:918`、`backend/handlers/instrument_promo_override.go:19`-`:30` |
| 12 | `GET /api/instruments/:id/pricing` 是**静态桩**（`PricingService.GetInstrumentPricing` 返回硬编码套餐，无任何乐器读取），无数据面 | `backend/handlers/instrument.go:252`、`backend/internal/service/lease.go:135`-`:153` |
| 13 | 列表/导出/台账/排序的读取谓词 `applyInstrumentListScope` 现为 **`ApplyOrgScope` 的薄包装**（`#3234`，commit `fcbaf28a5`）：可见范围 = 当前登录组织上下文（`GetVisibleOrgIDs`），不再是 #1911 的「多网点 membership 聚合」；`SortInstrument` 已用它做 by-ID 取数。写路径哨兵 `resolveInstrumentScope`（#3241）对 `site_admin`/`site_member` 仍按 `site_members` membership 取 `SiteIDs`，无 membership 时回退 `GetVisibleOrgIDs` | `backend/handlers/api.go:391`、`:434`、`backend/handlers/instrument.go:1362`、`:1376`、`backend/handlers/instrument_export_scope_2578_test.go`、`git log -1 fcbaf28a5` |
| 14 | `PUT /api/instruments/:id` 允许改 `site_id` 但**不同步 `org_id`**（`CreateInstrument` 会解析站点 org，Update 不会）→ 乐器搬家后 org 级可见性与 site 级判定漂移 | `backend/handlers/instrument.go:592`-`:596`（写）对比 `:384`-`:392`（Create 解析） |
| 15 | Excel 导入 `ImportInstruments` 只写 `tenant_id`，`org_id` / `site_id` 全空；`headerMap` 也无站点列 → 导入乐器对商户级账号既不可见也不可写 | `backend/service/instrument.go:182`-`:224`、`:25`-`:35` |
| 16 | 既有数据回填先例：`align_instrument_org_with_site`（幂等 UPDATE，down 为 no-op） | `backend/database/migrations/20260912002_align_instrument_org_with_site.up.sql`、`.down.sql` |
| 17 | 前端已具备 403 语义（`40300` → 「暂无权限执行此操作」），本单零前端改动 | `frontend-pc/src/services/errorMessages.js:28` |
| 18 | 新 403 文案必须是中文（`scan-ascii-messages.sh` 禁新增纯 ASCII `"message"` 字面量） | `scripts/scan-ascii-messages.sh`、`docs/ops/ascii-message-baseline.txt` |
| 19 | 本单**依赖 #3241 已满足**：`status:done`（closed），已合入 develop（merge `63ea04f94` / fix `f04926b19`）；`resolveInstrumentScope`（`api.go:391`）与 `loadInstrumentForWrite`（`instrument.go:552`，返回 `writeScopeOK/NotFound/Forbidden`，同租户越权 403、跨租户 404、`Deny` fail-closed）已在 develop；本单只做兄弟端点接线 | `gh issue view 3241 --json state,labels`、`git merge-base --is-ancestor 63ea04f94 HEAD`、`backend/handlers/api.go:391`、`backend/handlers/instrument.go:552` |
| 20 | 端点注册核对：计划内端点全部在 `backend/main.go` 注册表命中，`UNKNOWN=0` | 本计划「Input Truth & Tool Preflight」小节 |
| 21 | **迁移版本冲突**：`backend/database/migrations/20261209001_*` 已被 `20261209001_site_type_enum_3256.{up,down}.sql` 占用；当前 develop 最大迁移版本为 `20261220001_repair_request_created_by.{up,down}.sql`（`ls backend/database/migrations \| tail -4`）；旧版本号若小于生产/预生产 `schema_migrations` 则 `m.Up()` 不会回放 | `ls backend/database/migrations \| grep 20261209001`、`ls backend/database/migrations \| tail -4` |
| 22 | **既有断言冲突 #2（media）**：`GET /api/instruments/:id/media` 跨租户现有断言为 `200` 且 `groups=0`（on/off 等价）；D6 改为哨兵取行后跨租户应为 `404/40400`（同租户越权 403） | `backend/handlers/instruments_media_2276_test.go:70-78`、`backend/handlers/instrument_media.go:413-431` |
| 23 | **既有断言冲突 #3（activity-log）**：`GET /api/instruments/:id/activity-log` 跨租户现有测试仅断言 `0` sessions（HTTP 200 隐式通过）；D6 哨兵追加后跨租户应为 `404/40400` | `backend/handlers/instruments_misc_2276_test.go:54-68`、`backend/handlers/activity_log.go:72-86` |
| 24 | **既有 loss 夹具与 D5 冲突**：`setupLossFixture` 的 actor 为 `Role=site_member`、`TenantID=tenantID`、`OrgID=siteOrg` 且**无 `site_members` 行** → `resolveInstrumentScope` 回退 `GetVisibleOrgIDs` = `[siteOrg]`；而 `mkLossInstrument` 写 `OrgID: &f.tenantID`（≠ `siteOrg`）且无 `SiteID` → 9 个正例用例（`InLease_Settlement`/`PreLease_FullRefund`/`Returning_Rent`/`Restore_Reversal`/`Restore_Damaged_Hold`/`NoLease_RecordsOnly`/`ShortfallPayCallback`/`2510_RegisterBySiteOrg`/`2510_RestoreBySiteOrg`）会变 403 | `backend/handlers/instrument_loss_test.go:39-60`、`:80-91`、`:126-340`、`:409-453` |
| 25 | **绑定错误面既有用例**：`bind_error_2603/2604/2608`、`error_message_2639`、`bind_migration_2878/2880` 用畸形/缺字段 body 断言 `400/40002..40005`；这些端点当前均在请求解析/枚举校验后才触库。哨兵必须放在**既有请求校验之后、取数/写入之前**，否则会把 400 退化为 403 | `backend/handlers/bind_error_2603_test.go:114`、`bind_error_2604_test.go:155`、`bind_error_2608_test.go:100`、`bind_migration_2880_test.go:199-203`、`backend/handlers/instrument.go:1059-1099`、`backend/handlers/instrument_media.go:69-110` |
| 26 | **既有用例依赖 `OrgID/SiteID` 形状**：`instruments_media_2276_test.go` 的 DELETE 跨（租户）断言 `404` 与 D4 一致（不变）；`instruments_misc_2276_test.go` 的 scrap 跨租户 `404` 与 D2 一致（不变）；`promo_override_1863_test.go` / `write_attribution_2260_test.go` / `instruments_detail_2276_test.go` 的 actor 可见集均含目标 `org_id`；`instrument_read_perm_2587_test.go` 的 `siteAdmin` 有 `site_members(siteA)` + 目标行 `site_id=siteA` | 本轮逐文件 grep + 推演（R9 selector 覆盖） |

**缺陷链（Issue 复现 ↔ 代码事实）**

1. 操作者是网点 A 的 `site_admin` / `site_member`（持 `instrument:update`、`instrument:media_upload` 等 cus_perm）。
2. 他知道同租户网点 B 的乐器 ID（列表虽已按网点过滤，ID 仍可从订单、导出、日志、旧链接获得）。
3. 他对网点 B 的乐器发起上述 20 个 by-ID 端点中的任意一个 → handler 只查 `id + tenant_id`（事实 2–11）→ 200 且写库/读走数据。
4. 丢失/找回是**另一套**谓词（事实 8）：`current_site_id` 为 NULL 时整段跳过（fail-open），且多网点员工被误拒。
5. 数据完整性面（事实 14/15）：乐器搬家后 `org_id` 陈旧、导入乐器 `org_id` 为空 → 即使补上可见性谓词，可见集也会在真实数据上漂移。

## 变更设计（实现前锁定）

### D1 谓词与哨兵：全部复用 #3241 的单一实现（不新写）

- `resolveInstrumentScope(db, ctx) instrumentScope`（`api.go:391`，含 `SiteIDs` / `OrgIDs` / `Deny`）与写路径哨兵 `loadInstrumentForWrite(db, ctx, tenantID, id) (*models.Instrument, int)`（`instrument.go:552`，`writeScopeOK` / `writeScopeNotFound` / `writeScopeForbidden`）由 **#3241** 交付（已合入 develop，见事实 19），本单只消费。
- `applyInstrumentListScope`（`api.go:434`）为 **#3234** 的 `ApplyOrgScope` 薄包装；本单**不改**列表/导出/台账/排序行为。
- 落地形态与本计划不一致（改名、改签名、哨兵常量不同）→ `/work` 记 `root_cause: plan_gap` + `plan_delta:`，走 `scripts/escalation_router.sh` 到 `accepted + needMore`；**禁止**各 handler 自写第二套取数谓词。

### D2 单条端点错误面（写 + 读统一）

| 情形 | 响应 |
|------|------|
| 取行命中（`writeScopeOK`） | 继续既有逻辑，响应不变 |
| 同租户、可见范围外（`writeScopeForbidden`） | `403 / 40300`，文案「无权操作该乐器：超出当前账号的数据范围」 |
| 不存在 / 跨租户（`writeScopeNotFound`） | 该端点**既有** 404 码：`40400`（大多数）、`40401`（`PUT /api/instruments/:id`，已在 #3241 范围） |

**哨兵落点（D18，保持既有 400 契约）**：哨兵取代该端点**原有的乐器取行点**（`db.Where("id = ? AND tenant_id = ?")`），位置在**请求级校验之后、取数/写入之前**：
- 先执行既有参数的必填/类型/枚举校验（`ShouldBindJSON` → `40002`、`batch_type` → `40003` 等）；
- 再调用 `loadInstrumentForWrite` 并在其返回 `Forbidden/NotFound` 时立即返回 403/404（或批量进 `failed[]`），**不得**先查库写库再判范围；
- 不得把哨兵前移到 bind 之前（否则 `bind_error_2603/2604/2608`、`bind_migration_2878/2880`、`error_message_2639` 的 `400/40002..40005` 会退化为 `403`，事实 25）。
- 对 multipart 端点（`UploadInstrumentPhotos`/`UploadDisplayImage`/`UploadCoverImage`）：保持现有 parse 顺序，哨兵放在原取行点（解析/文件名校验之后）；R4/R7 的越权请求携带格式合法的 multipart，仍应在哨兵处 403。

### D3 批量端点（`PUT /api/instruments/batch/status`、`PUT /api/instruments/batch-pricing`）

- 保持「200 + 部分成功」契约不变；越权条目进 `failed[]`，`reason = "access denied"`，**零写库**；不存在/跨租户沿用既有 reason（`update_failed` / `not_found_or_forbidden` / `query_failed` 等），不新增泄漏。
- 实现顺序：请求级绑定/校验（`BatchSetInstrumentPricing` 的请求级 reduced 校验、`BatchUpdateInstrumentStatus` 的 ids/status 必填）保持最前；逐条保留既有廉价校验（空 id / duplicate_id / invalid_status）→ 调哨兵：`Forbidden` → `failed[{id, "access denied"}]`，`NotFound` → 既有 reason `not_found_or_forbidden`（与现有跨租户/不存在同一字符串，测试未依赖 `query_failed`）→ 仅 `OK` 才进入既有写价/更新逻辑。

### D4 媒体写端点（6 个）

- `SetMediaDisplay` / `DeleteMediaBatch` / `DeleteSingleMedia`：在既有 bind/参数校验后、**媒体事务之前**用哨兵取乐器，越权 403、不存在 404（跨租户 404）；媒体行自身的 404（`batch not found` / `media not found`）在可见范围内保持原样。
- `CreateInstrumentMedia` / `UploadDisplayImage` / `UploadCoverImage`：把 `Where("id = ? AND tenant_id = ?")` 取行换成哨兵（位置不变：`CreateInstrumentMedia` 在 bind/枚举校验之后，`Upload*` 在原取行处），其余逻辑（文件落盘、`syncBackwardCompat`、`media_assets` 登记）不变。
- 写库条件仍用 `instrument_id + tenant_id`（行已被哨兵校验），不给调拨后的行制造二义性。

### D5 丢失 / 找回谓词收敛（`loadLossInstrument`）

- 改为消费 `resolveInstrumentScope(...)` 的哨兵语义：`site_id IN (memberships)` 或 `org_id IN (visible orgs)`；租户条件仍 `tenant_id = ?`；实现为 `loadLossInstrument` 内用 `scope.apply(query)` 取行（`scope.Deny` → 直接 403，不探存在性），**删除** `current_site_id → sites.org_id` 的自写谓词。
- `CurrentSiteID == nil` **不再 fail-open**：NULL `current_site_id` 乐器照样受 `site_id`/`org_id` 谓词约束；`org_id`/`site_id` 也为 NULL 的陈旧行同样不可见（403）。
- 响应语义保持 `historical_baseline`：未知 id、跨租户、越权**三者同为** `403 / 40300`（现状即如此，且互不可区分 → 不泄露存在性）。因此本单**不**把 lost/restore 改成 404（Issue 的「跨租户仍为 404」只约束原本 404 的端点，见 D12）。
- 行为差异显式化（`target_semantics`）：判定基准从「乐器的 `current_site_id` 所属 org」改为「与 by-ID 写哨兵同源的可见性谓词」；多网点员工从「被误拒」变为「按其 memberships 放行」。
- **既有夹具修正（D17，断言不变）**：`backend/handlers/instrument_loss_test.go:85-89` `mkLossInstrument` 的 `OrgID: &f.tenantID` 改为 `OrgID: &f.siteOrg`（fixture actor `OrgID=siteOrg`、`Role=site_member` 无 `site_members` → 可见集 `[siteOrg]`）；见事实 24。

### D6 读取面（6 个）

`GET /api/instruments/:id`、`GET /api/instruments/:id/media`、`GET /api/instruments/:id/photos/latest`、`GET /api/instruments/:id/activity-log`、`GET /api/instruments/:id/pricing-v2`、`GET /api/instruments/:id/promo-overrides`。

- 取乐器一律走哨兵；`writeScopeForbidden` → `403 / 40300`（同文案），`writeScopeNotFound` → `404 / 40400`（跨租户/不存在均 404，不泄露存在性）。媒体列表本身为空仍返回 200（不把「无媒体」当越权）。
- `GetInstrumentMedia`：哨兵放在 id 参数校验后、媒体查询前（新增取行；旧实现无乐器存在性校验）→ 跨租户由 **200 空集翻转为 404**（D17：`instruments_media_2276_test.go` 断言同步翻转）；同租户越权 403。
- `GetInstrumentActivityLog`：哨兵放在 id 参数校验后、订单/媒体查询前（新增取行）→ 跨租户 **200 空集翻转为 404**（D17：`instruments_misc_2276_test.go` 断言同步加 404 断言）；同租户越权 403；本网点仍按既有查询返回日志。
- `GetLatestInstrumentPhotos`、`GetInstrumentPricingV2`：原取行点换哨兵（`GetInstrumentPricingV2` 的 UUID 格式校验仍先于哨兵 → 非法 id 保持 `40003`）；跨租户 `404 / 40400`（既有），同租户越权 `403 / 40300`。
- `GetInstrumentByID`：原 `id + tenant_id` 取行换哨兵；跨租户 `404 / 40400`（既有），同租户越权 `403 / 40300`。
- `GET /api/instruments/:id/pricing` 是静态桩（事实 12），只补一条「无数据面、不参与范围判定」的断言与文档说明，不改代码。

### D7 促销覆盖写（`PUT /api/instruments/:id/promo-overrides`）

`resolveOverrideAnchor(c, db, instrumentID)` 由「只 `tenant_id`」改为「调 `loadInstrumentForWrite` 取行 + 返回 `(tenantID string, scopeStatus int)`」：`writeScopeOK` 返回 `inst.TenantID`；`writeScopeForbidden` / `writeScopeNotFound` 由 `GET`/`PUT` 两个调用点映射：`Forbidden → 403 / 40300`（中文文案）、`NotFound → 404 / 40400`（既有「instrument not found」）；既有 `uuid.Parse` 与 `override_type` 白名单校验仍保持在哨兵之前（`400 / 40002`，事实 25）。`GET`/`PUT` 共用同一 anchor 取数。

### D8 数据完整性：`site_id` 变化时同步 `org_id`

- `UpdateInstrument` 在 `req.SiteID != nil` 且 `uuid.Parse` 成功时（原逻辑在 `instrument.go:668-672`）：设 `instrument.SiteID = &siteUUID` 后解析站点 org：查 `models.Site`（`id = siteUUID`，tenant 条件与 `CreateInstrument` 同口径）：`site.OrgID` 非空 → `instrument.OrgID = &site.OrgID`；否则若操作者 org（`middleware.GetOrgID(ctx)`）非空 → `instrument.OrgID = &operatorOrgID`；两者都空则保持原值不变（不清空、不返回 400）。站点 UUID 非法仍按现状忽略（不新增 400）。
- 目的：搬家后 `org_id` 与 `site_id` 同步，否则本单新增的 org 级可见性会随真实调拨漂移。

### D9 数据回填 migration（数据面，无 DDL）

- 新增 **`backend/database/migrations/20261222001_instrument_org_backfill_3246.up.sql`** / **`.down.sql`**（Rev 2 版本号：`20261209001` 已被 `20261209001_site_type_enum_3256` 占用，事实 21；`20261222001` > develop 当前最大版本 `20261220001_repair_request_created_by`，且不冲突）。
- 幂等两段：① `site_id` 存在且 `org_id IS DISTINCT FROM sites.org_id` → 用站点 org 覆盖（`sites.org_id IS NOT NULL`）；② 仍为 NULL → 回填 `tenant_id`（`tenant_id IS NOT NULL`）。`down` 为 `SELECT 1`（与事实 16 同约定；回退会重新隐藏乐器，不做反向写）。
- 无表/列变更，不触发 `defaultMigrationArtifacts` 断言，也不改 `modelsToValidate`。

### D10 Excel 导入补 org

`ImportInstruments(file, tenantID)` → `ImportInstruments(file, tenantID, operatorOrgID)`；handler 从 `middleware.GetOrgID(ctx)` 取值传入，service 在 `instrument.TenantID = tenantID` 后写 `instrument.OrgID = &operatorOrgID`（空则回退 `tenantID`）。导入模板无站点列，故不写 `site_id`（与现状一致）。

### D11 NULL `org_id` 存量口径

`instruments.org_id IS NULL` 的乐器对商户级账号不可见、不可写（与列表 `ApplyOrgScope` 同口径）；D9 回填后再评估。**不**在本单放宽写路径以迁就 NULL 行。

### D12 批量/读取的 403 与 404 边界

- 单条写/读端点：越权 403、跨租户 404（存在性不泄露）。
- 批量端点：`200 + failed[access denied]`（同租户越权）与既有 not-found reason（跨租户）——保持部分成功契约。
- 丢失/找回：三者统一 403（`historical_baseline`，见 D5）。

### 被翻转的既有断言与夹具调整（Rev 2，AGENTS.md 语义变更纪律）

| # | 文件:行 | 类别 | 旧期望 | 新期望 | 理由 / 关联 |
|---|---------|------|--------|--------|-------------|
| 1 | `backend/handlers/instruments_media_2276_test.go:70-78` | **断言翻转** | `GET /api/instruments/:id/media` 跨租户（explicit on/off）→ `200` 且 `groups=0` | 跨租户 → `404`（`40400`）；本商户 `200` 且 1 group 不变 | D6 哨兵取行：跨租户与不存在同样 404（不泄露存在性）；旧「200 空集」与 D2 冲突（事实 22）。文件列入 Files |
| 2 | `backend/handlers/instruments_misc_2276_test.go:54-68` | **断言翻转** | 跨租户 `GET /api/instruments/:id/activity-log` → HTTP 200（仅断言 sessions=0） | 跨租户 → HTTP `404`（显式断言 status + `40400`）；本商户 `200` 且 sessions ≥1 不变 | D6 哨兵取行（事实 23）；misc 的 scrap 404 断言不变。文件列入 Files |
| 3 | `backend/handlers/instrument_loss_test.go:85-89` | **夹具修正（非断言翻转）** | `mkLossInstrument` 写 `OrgID: &f.tenantID`（actor `OrgID=siteOrg`、无 site_members）→ 新哨兵下正例全 403 | `OrgID: &f.siteOrg`（fixture comment 同步说明）；`TestInstrumentLoss*` 与 `TestInstrumentLoss2510_*` 的断言全部保持原样（`CrossOrgDenied` 自带 `OrgID=&f.tenantID` 行仍 403） | D5 复用 `resolveInstrumentScope`（事实 24）：actor 可见集 `[siteOrg]`；生产形状 `org_id` 与站点 org 一致。文件列入 Files |

> 其余受影响端点既有用例经逐文件推演**不改断言**：`instruments_media_2276_test.go` 的 DELETE 跨租户 404 / 本商户 200；`instruments_misc_2276_test.go` scrap 跨租户 404；`instruments_detail_2276_test.go`、`instrument_leftovers_scope_2276_test.go`、`instrument_batch_2519_test.go`、`instrument_read_perm_2587_test.go`、`instrument_media_2764_test.go`、`promo_override_1863_test.go`、`write_attribution_2260_test.go`、`pricing_overdue_2315_test.go`、`pricing_legacy_overrides_3183_test.go`、`instrument_batch_pricing_reduced_2711_test.go`、`audit_jsonb_2062_test.go`、`api_test.go`、`asset_detail_2529_test.go`、`damage_photos_3617_test.go`、`inventory_access_3568_test.go`、`repair_detail_1868_test.go`、`bind_error_2603/2604/2608_test.go`、`error_message_2639_test.go`、`bind_migration_2878/2880_test.go`（事实 25/26）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 网点 A 员工对同租户网点 B 的乐器改状态、批量改价、改媒体、报废、登记丢失、读详情：HTTP 200 且写库/读到数据 |
| trigger | 操作者 `business_role ∈ {site_admin, site_member}`（或 `merchant_admin`），目标乐器 `site_id` / `org_id` 不在其可见集合；`instrument_loss.go` 另有一套 `current_site_id` 谓词 |
| root cause | 列表侧有单一可见性谓词，by-ID 端点只有 `tenant_id`；`ExplicitTenantScope` 关的是 GORM 自动租户范围，不是组织范围 |
| test blind spot | 既有用例只覆盖「跨租户 404」（`instruments_write_2276_test.go`、`instruments_media_2276_test.go`、`instrument_leftovers_scope_2276_test.go`），**没有同租户跨网点用例**，缺陷在两轮审计下仍全绿 |
| same-class paths | 本计划 20 个端点全覆盖（13 个 Issue 明确列出 + 7 个路由注册面同族：photos upload/latest、media 读、activity-log、pricing-v2、promo 读/写） |
| fix layer | HTTP handler 取数层（哨兵），不下沉 GORM 回调（会波及 public/user 路由） |
| red-green | 红：修前跨网点单条写 200 且落库、批量写 updated=1、媒体行被改、lazy loss 通过；绿：403 / `failed[access denied]` / 零写库 |
| prevention | R1–R8 运行期断言（含 fail-closed、多网点、NULL site、跨租户不泄露）+ R9 既有用例族回归（含 D17 翻转与夹具修正）+ R11 ASCII 文案闸 + R10 文档契约同批更新 |
| dependency | #3241 交付谓词与哨兵（拓扑序：#3241 → 本单） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 状态端点按可见范围隔离 | `backend/handlers/instrument.go` | PUT /api/instruments/:id/status, PUT /api/instruments/batch/status | 修后工作树；fixture：tenant T、org OA/OB、site SA/SB、乐器 IA(SA,OA)、IB(SB,OB)；actor = SA 的 `site_member` / `site_admin` | Go + 一次性测试库 | 本网点 200 且状态落库；跨网点 403 且状态不变；批量混合 `[IA,IB]` → `updated=1`、`failed[{IB,access denied}]`、IB 状态不变 | `bash scripts/verify-3246.sh r1` → `docs/evidence/3246/R1-status.txt` |
| R2 批量设价按可见范围隔离 | `backend/handlers/pricing.go` | PUT /api/instruments/batch-pricing | 修后工作树；fixture 同 R1 另加 org=OM 的乐器 IM（无 site）；actor = SA 的 `site_admin` 与 `merchant_admin`(OM) | Go + 一次性测试库 | 本网点改价成功且 `base_daily_rate` 落地；跨网点 `failed[{IB,access denied}]` 且价格不变；商户管理员可改本商户根 org 乐器 IM | `bash scripts/verify-3246.sh r2` → `docs/evidence/3246/R2-batch-pricing.txt` |
| R3 报废端点按可见范围隔离 | `backend/handlers/instrument_scrap.go` | POST /api/instruments/:id/scrap | 修后工作树；fixture 同 R1 | Go + 一次性测试库 | 本网点 200 且 `stock_status=archived`；跨网点 403 且仍 `available`；跨租户 404 且行保留 | `bash scripts/verify-3246.sh r3` → `docs/evidence/3246/R3-scrap.txt` |
| R4 媒体写 6 端点按可见范围隔离 | `backend/handlers/instrument_media.go` | POST /api/instruments/:id/media, PUT /api/instruments/:id/media/display, DELETE /api/instruments/:id/media/:batch_id, DELETE /api/instruments/:id/media/key/*storage_key, POST /api/instruments/:id/display-image, POST /api/instruments/:id/cover-image | 修后工作树；fixture 同 R1 + 每台乐器 1 条 `instrument_media` 行（含 batch_id / storage_key） | Go + 一次性测试库 | 6 个端点跨网点均 403 且零写库（媒体行数不变、`is_display` 不变、`poster`/封面不变）；本网点 `POST .../media` 200 | `bash scripts/verify-3246.sh r4` → `docs/evidence/3246/R4-media-writes.txt` |
| R5 丢失/找回谓词收敛 | `backend/handlers/instrument_loss.go` | POST /api/instruments/:id/lost, POST /api/instruments/:id/restore | 修后工作树；fixture 同 R1 + 乐器 IX(`site_id=SA`、`current_site_id` 为 NULL) + 同时属 SA/SB 的员工 | Go + 一次性测试库 | 本网点登记 200；跨网点 403 且无丢失记录；IX 跨网点 403（不再 fail-open）；多网点员工对 IA 200；未知 id 与跨租户响应完全一致（均 403） | `bash scripts/verify-3246.sh r5` → `docs/evidence/3246/R5-loss-restore.txt` |
| R6 读取面 6 端点按可见范围隔离 | `backend/handlers/api.go`、`backend/handlers/instrument_media.go`、`backend/handlers/instrument_photo.go`、`backend/handlers/activity_log.go`、`backend/handlers/pricing.go` | GET /api/instruments/:id, GET /api/instruments/:id/media, GET /api/instruments/:id/photos/latest, GET /api/instruments/:id/activity-log, GET /api/instruments/:id/pricing-v2 | 修后工作树；fixture 同 R1 | Go + 一次性测试库 | 本网点 200；跨网点 5 个读端点均 403；跨租户 `GET /api/instruments/:id`、`GET /api/instruments/:id/media`、`GET /api/instruments/:id/activity-log` 均 404；静态桩 `GET /api/instruments/:id/pricing` 仍 200 且不读库 | `bash scripts/verify-3246.sh r6` → `docs/evidence/3246/R6-read-paths.txt` |
| R7 促销覆盖与照片上传端点隔离 | `backend/handlers/instrument_promo_override.go`、`backend/handlers/instrument_photo.go` | PUT /api/instruments/:id/promo-overrides, GET /api/instruments/:id/promo-overrides, POST /api/instruments/:id/photos/upload | 修后工作树；fixture 同 R1 + 每台乐器 1 条 `instrument_promo_override` 行 | Go + 一次性测试库 | 跨网点 GET/PUT promo 均 403 且 override 行不变；跨网点 photos/upload 403 且无新增照片行；本网点 photos/upload 200 | `bash scripts/verify-3246.sh r7` → `docs/evidence/3246/R7-promo-and-photos.txt` |
| R8 数据完整性（搬家同步 org + 导入补 org + 幂等回填） | `backend/handlers/instrument.go`、`backend/handlers/instrument_import.go`、`backend/service/instrument.go`、`backend/database/migrations/20261222001_instrument_org_backfill_3246.up.sql` | PUT /api/instruments/:id, POST /api/instruments/import, migration up | 修后工作树；fixture：乐器 IA 从 SA 调到 SB（org 应随站点变 OB）、导入 1 行无 site 数据（org 应为操作者 org）、两类脏行（org 陈旧 / org NULL） | Go + 一次性测试库 | 搬家后 `site_id=SB` 且 `org_id=OB`；导入行 `org_id=操作者 org`；回填后站点行取站点 org、无站点行取 `tenant_id`，二次执行 0 行变更、无残留 NULL | `bash scripts/verify-3246.sh r8` → `docs/evidence/3246/R8-org-integrity.txt` |
| R9 既有用例族回归 + 编译 | `backend/handlers/instrument.go`、`backend/handlers/api.go`、`backend/handlers/instrument_media.go`、`backend/handlers/instrument_loss.go`、`backend/handlers/instruments_media_2276_test.go`、`backend/handlers/instruments_misc_2276_test.go`、`backend/handlers/instrument_loss_test.go`、`backend/service/instrument.go` | 定向 `go test ./handlers -run '<既有用例族>'`；`cd backend && go build ./...`；`cd backend && go test ./... -run '^$'` | 修后工作树 | Go 1.25 / 一次性测试库 | 受影响用例族全绿（`TestInstrumentCRUD`、`TestBatchDeleteInstruments`、`TestInstrumentsWrite_ExplicitScope_2276`、`TestInstrumentMedia_ExplicitScope_2276`、`TestInstrumentMisc_ExplicitScope_2276`、`TestInstrumentsLeftovers_*_2276`、`TestInstrumentDetail_ExplicitScope_2276`、`TestBatchUpdateInstrumentStatus_*_2519`、`TestUpdateInstrumentStatusRoute_2519`、`TestBatchSetInstrumentPricing_*`、`TestBatchPricingLegacyOverridesCompat3183`、`TestInstrumentReadEndpointsPerm2587`、`TestAuthorizedPassthrough2587`、`TestInstrumentMediaBatchType2764`、`TestPromoOverride_*`、`TestPromoOverride_CrossMerchantForbidden_2260`、`TestGetInstrument_MediaDisplayStorageKey`、`TestDeleteSingleMedia_StructuredKey`、`TestGetInstruments_MultiSiteTechnician`、`TestInstrumentExportScope2578`、`TestBindScoped2883`、`TestInstrumentLoss*`、`TestInstrumentLoss2510_*`、`TestBindMigration2878*`、`TestBindMigration2880*`、`TestBindError2603/2604/2608`、`TestErrorMessage2639*`）；`go build ./...` 通过；编译冒烟通过 | `bash scripts/verify-3246.sh r9` → `docs/evidence/3246/R9-regression.txt` |
| R10 文档契约同步 | `docs/spec/api/api.md`、`docs/spec/permissions.md` | 静态文档断言（§5.5、§5.5.2、§5.6.1、§5.6.2、§5.6.3、§5.7.2、§5.7.4、§5.7.5、§5.9.1、§5.9.2、§5.10.2、§5.10.3、§5.10.4、§5.10.5、§5.10.7、§5.10.8、§5.11.1、§5.11.2、§5.12.3、§3.2.1） | 修后工作树 | 仓库文本 | 每个受影响端点段落有 `403 / 40300` 行或数据范围说明；批量端点 `failed.reason` 含 `access denied`；`docs/spec/permissions.md` §3.2.1 增「+ 数据范围（本网点 / 本商户子树）」；无残留「仅 tenant 作用域」旧口径 | `bash scripts/verify-3246.sh r10` → `docs/evidence/3246/R10-docs.txt` |
| R11 文案闸 | `backend/handlers/instrument.go`、`backend/handlers/instrument_media.go`、`backend/handlers/instrument_loss.go` | `bash scripts/scan-ascii-messages.sh --check` | 修后工作树 | 仓库文本扫描 | `ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0`、exit 0 | `bash scripts/verify-3246.sh r11` → `docs/evidence/3246/R11-ascii-gate.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | tenant T + org OA/OB + site SA/SB + 乐器 IA/IB + `users`/`site_members`（SA）+ actor SA 的 `site_member`/`site_admin` | `PUT /api/instruments/:id/status`（真实 gin 路由 + `ExplicitTenantScope`）；`PUT /api/instruments/batch/status` | `docs/evidence/3246/R1-status.txt` | `ST_OWN_HTTP=200`、`ST_OWN_APPLIED=1`、`ST_OTHER_HTTP=403`、`ST_OTHER_UNCHANGED=1`、`BST_OWN_UPDATED=1`、`BST_OTHER_FAILED=1`、`BST_OTHER_UNCHANGED=1`、`BST_OTHER_REASON_AD=1` | 去掉哨兵（旧实现）→ `ST_OTHER_HTTP` 变 `200`、`ST_OTHER_UNCHANGED` 变 `0`、`BST_OTHER_UPDATED` 变 `1` |
| R2 | 同 R1 + 乐器 IM(org=OM, site NULL) + actor `merchant_admin`(OM) | `PUT /api/instruments/batch-pricing` | `docs/evidence/3246/R2-batch-pricing.txt` | `BP_OWN_UPDATED=1`、`BP_OWN_RATE_APPLIED=1`、`BP_OTHER_FAILED=1`、`BP_OTHER_RATE_UNCHANGED=1`、`BP_OTHER_REASON_AD=1`、`BP_MERCHANT_ROOT_HTTP=200` | 去掉哨兵 → `BP_OTHER_UPDATED` 变 `1`、`BP_OTHER_RATE_UNCHANGED` 变 `0` |
| R3 | 同 R1（ia/ib 均 `available`）+ 跨租户 actor | `POST /api/instruments/:id/scrap` | `docs/evidence/3246/R3-scrap.txt` | `SC_OWN_HTTP=200`、`SC_OWN_ARCHIVED=1`、`SC_OTHER_HTTP=403`、`SC_OTHER_AVAILABLE=1`、`SC_XTENANT_HTTP=404` | 旧实现 → `SC_OTHER_HTTP` 变 `200`、`SC_OTHER_AVAILABLE` 变 `0`；把跨租户判定挪到 403 → `SC_XTENANT_HTTP` 变 `403`（存在性泄露） |
| R4 | 同 R1 + IA/IB 各 1 条 `instrument_media`（batch_id + storage_key + `is_display=false`） | 6 个媒体写路由（`POST .../media`、`PUT .../media/display`、`DELETE .../media/:batch_id`、`DELETE .../media/key/*storage_key`、`POST .../display-image`、`POST .../cover-image`） | `docs/evidence/3246/R4-media-writes.txt` | `MW_OWN_CREATE_HTTP=200`、`MW_CREATE_OTHER_HTTP=403`、`MW_CREATE_OTHER_ROWS=0`、`MW_DISPLAY_OTHER_HTTP=403`、`MW_DISPLAY_OTHER_UNCHANGED=1`、`MW_DELBATCH_OTHER_HTTP=403`、`MW_DELBATCH_OTHER_KEPT=1`、`MW_DELKEY_OTHER_HTTP=403`、`MW_DELKEY_OTHER_KEPT=1`、`MW_DISPLAYIMG_OTHER_HTTP=403`、`MW_DISPLAYIMG_OTHER_UNCHANGED=1`、`MW_COVER_OTHER_HTTP=403`、`MW_COVER_OTHER_UNCHANGED=1` | 旧实现 → `MW_*_OTHER_HTTP` 变 `200`、`MW_DELBATCH_OTHER_KEPT`/`MW_DELKEY_OTHER_KEPT` 变 `0`、`MW_DISPLAY_OTHER_UNCHANGED` 变 `0` |
| R5 | 同 R1 + IX(`site_id=SA`, `current_site_id=NULL`) + 同时属 SA/SB 的员工 + 跨租户 actor | `POST /api/instruments/:id/lost`；`POST /api/instruments/:id/restore` | `docs/evidence/3246/R5-loss-restore.txt` | `LR_OWN_HTTP=200`、`LR_OTHER_HTTP=403`、`LR_NULLSITE_OTHER_HTTP=403`、`LR_NULLSITE_UNTOUCHED=1`、`LR_MULTISITE_HTTP=200`、`LR_UNKNOWN_HTTP=403`、`LR_XTENANT_HTTP=403`、`LR_UNKNOWN_MATCHES_XTENANT=1`、`RS_OWN_HTTP=200`、`RS_OTHER_HTTP=403` | 保留旧 `current_site_id` 谓词 → `LR_NULLSITE_OTHER_HTTP` 变 `200`、`LR_MULTISITE_HTTP` 变 `403`；把未知 id 改成 404 → `LR_UNKNOWN_MATCHES_XTENANT` 变 `0`（存在性泄露） |
| R6 | 同 R1 + IA/IB 各 1 条媒体行 + 1 条活动日志 + 1 条定价字段 + 跨租户 actor | `GET /api/instruments/:id`；`GET /api/instruments/:id/media`；`GET /api/instruments/:id/photos/latest`；`GET /api/instruments/:id/activity-log`；`GET /api/instruments/:id/pricing-v2`；`GET /api/instruments/:id/pricing` | `docs/evidence/3246/R6-read-paths.txt` | `RD_GET_OWN_HTTP=200`、`RD_GET_OTHER_HTTP=403`、`RD_MEDIA_OTHER_HTTP=403`、`RD_PHOTOS_OTHER_HTTP=403`、`RD_ACTIVITY_OTHER_HTTP=403`、`RD_PRICINGV2_OTHER_HTTP=403`、`RD_GET_XTENANT_HTTP=404`、`RD_MEDIA_XTENANT_HTTP=404`、`RD_ACTIVITY_XTENANT_HTTP=404`、`RD_PRICING_STUB_HTTP=200` | 旧实现 → 5 个 `RD_*_OTHER_HTTP` 变 `200`；`GET media`/`activity-log` 无哨兵 → `RD_MEDIA_XTENANT_HTTP`/`RD_ACTIVITY_XTENANT_HTTP` 变 `200`；把静态桩也加范围判定 → `RD_PRICING_STUB_HTTP` 变 `403` |
| R7 | 同 R1 + IA/IB 各 1 条 `instrument_promo_override` | `PUT /api/instruments/:id/promo-overrides`；`GET /api/instruments/:id/promo-overrides`；`POST /api/instruments/:id/photos/upload` | `docs/evidence/3246/R7-promo-and-photos.txt` | `NW_PHOTOS_OWN_HTTP=200`、`NW_PHOTOS_OTHER_HTTP=403`、`NW_PHOTOS_OTHER_ROWS=0`、`NW_PROMO_GET_OTHER_HTTP=403`、`NW_PROMO_PUT_OTHER_HTTP=403`、`NW_PROMO_OTHER_UNCHANGED=1` | 旧实现 → `NW_PROMO_PUT_OTHER_HTTP` 变 `200`、`NW_PROMO_OTHER_UNCHANGED` 变 `0`、`NW_PHOTOS_OTHER_ROWS` 变 `1` |
| R8 | 乐器 IA(site=SA,org=OA) → 调到 SB；导入 1 行（无 site，actor org=OA）；脏行：D1(org=OA 但 site=SB)、D2(org NULL, site=SB)、D3(org NULL, site NULL, tenant=T) | `PUT /api/instruments/:id`；`POST /api/instruments/import`；migration up 两次 | `docs/evidence/3246/R8-org-integrity.txt` | `DI_MOVE_SITE_APPLIED=1`、`DI_MOVE_ORG_SYNCED=1`、`DI_MOVE_ORG_MATCH=1`、`DI_IMPORT_ORG_SET=1`、`DI_BACKFILL_SITE_ORG_ROWS=2`、`DI_BACKFILL_TENANT_ROWS=1`、`DI_BACKFILL_IDEMPOTENT=1`、`DI_BACKFILL_LEFTOVER=0` | 去掉 Update 的 org 同步 → `DI_MOVE_ORG_SYNCED` 变 `0`；migration 写成非幂等（无 `IS DISTINCT FROM`）→ `DI_BACKFILL_IDEMPOTENT` 变 `0`；漏第二段回填 → `DI_BACKFILL_LEFTOVER` 变 `1` |
| R9 | 修后工作树 + 一次性测试库 + Go 1.25 | 定向 `go test ./handlers -run '<既有用例族>'`；`cd backend && go build ./...`；`cd backend && go test ./... -run '^$'` | `docs/evidence/3246/R9-regression.txt` | `REG_SCOPE_SUITE_EXIT=0`、`REG_INSTRUMENT_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 漏改任一调用点 → `BUILD_EXIT` 非 `0`；改坏列表谓词 → `REG_SCOPE_SUITE_EXIT` 非 `0` |
| R10 | 修后工作树的两份文档 | `rg` 段落级静态断言 | `docs/evidence/3246/R10-docs.txt` | `DOC_GET_403=1`、`DOC_STATUS_403=1`、`DOC_BATCHSTATUS_AD=1`、`DOC_BATCHPRICING_AD=1`、`DOC_MEDIA_WRITE_403=1`、`DOC_MEDIA_READ_403=1`、`DOC_PHOTOS_403=1`、`DOC_ACTIVITY_403=1`、`DOC_PRICINGV2_403=1`、`DOC_PROMO_403=1`、`DOC_SCRAP_SCOPE=1`、`DOC_COVER_SCOPE=1`、`DOC_LOSS_SCOPE=1`、`DOC_PERM_RANGE=1`、`DOC_CONTRADICTION=0` | 任一文档段落缺行 → 对应 token 变 `0`；残留「仅 tenant 作用域」→ `DOC_CONTRADICTION` 变 `1` |
| R11 | 修后工作树 | `bash scripts/scan-ascii-messages.sh --check` | `docs/evidence/3246/R11-ascii-gate.txt` | `ASCII_SCAN_EXIT=0`、`ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0` | 新 403 文案写成英文 `"access denied"` → `ASCII_NEW_LITERAL` 非 `0`；把 `err.Error()` 塞进 `message` → `ASCII_NEW_EXPR` 非 `0` |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3246/R1-status.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R2-batch-pricing.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R3-scrap.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R4-media-writes.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R5-loss-restore.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R6-read-paths.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R7-promo-and-photos.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R8-org-integrity.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R9-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R10-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3246/R11-ascii-gate.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3246.sh r1` | `docs/evidence/3246/R1-status.txt` | exit 0；首行 provenance；`./handlers` 定向用例（`-run '^TestInstrumentByIDScope3246Status'`）输出 `ST_OWN_HTTP=200`、`ST_OWN_APPLIED=1`、`ST_OTHER_HTTP=403`、`ST_OTHER_UNCHANGED=1`、`BST_OWN_UPDATED=1`、`BST_OTHER_FAILED=1`、`BST_OTHER_UNCHANGED=1`、`BST_OTHER_REASON_AD=1`；末行 `RESULT: PASS` | `ST_OWN_HTTP=200`、`ST_OWN_APPLIED=1`、`ST_OTHER_HTTP=403`、`ST_OTHER_UNCHANGED=1`、`BST_OWN_UPDATED=1`、`BST_OTHER_FAILED=1`、`BST_OTHER_UNCHANGED=1`、`BST_OTHER_REASON_AD=1` | 旧实现（无哨兵）→ `ST_OTHER_HTTP` 变 `200`、`ST_OTHER_UNCHANGED` 变 `0` | dev |
| R2 | `bash scripts/verify-3246.sh r2` | `docs/evidence/3246/R2-batch-pricing.txt` | exit 0；首行 provenance；`-run '^TestInstrumentByIDScope3246BatchPricing'` 输出 `BP_OWN_UPDATED=1`、`BP_OWN_RATE_APPLIED=1`、`BP_OTHER_FAILED=1`、`BP_OTHER_RATE_UNCHANGED=1`、`BP_OTHER_REASON_AD=1`、`BP_MERCHANT_ROOT_HTTP=200`；末行 `RESULT: PASS` | `BP_OWN_UPDATED=1`、`BP_OWN_RATE_APPLIED=1`、`BP_OTHER_FAILED=1`、`BP_OTHER_RATE_UNCHANGED=1`、`BP_OTHER_REASON_AD=1`、`BP_MERCHANT_ROOT_HTTP=200` | 旧实现 → `BP_OTHER_UPDATED` 变 `1`、`BP_OTHER_RATE_UNCHANGED` 变 `0` | dev |
| R3 | `bash scripts/verify-3246.sh r3` | `docs/evidence/3246/R3-scrap.txt` | exit 0；首行 provenance；`-run '^TestInstrumentByIDScope3246Scrap'` 输出 `SC_OWN_HTTP=200`、`SC_OWN_ARCHIVED=1`、`SC_OTHER_HTTP=403`、`SC_OTHER_AVAILABLE=1`、`SC_XTENANT_HTTP=404`；末行 `RESULT: PASS` | `SC_OWN_HTTP=200`、`SC_OWN_ARCHIVED=1`、`SC_OTHER_HTTP=403`、`SC_OTHER_AVAILABLE=1`、`SC_XTENANT_HTTP=404` | 旧实现 → `SC_OTHER_HTTP` 变 `200`、`SC_OTHER_AVAILABLE` 变 `0`；跨租户挪到 403 → `SC_XTENANT_HTTP` 变 `403` | dev |
| R4 | `bash scripts/verify-3246.sh r4` | `docs/evidence/3246/R4-media-writes.txt` | exit 0；首行 provenance；`-run '^TestInstrumentByIDScope3246MediaWrites'` 输出 `MW_OWN_CREATE_HTTP=200`、`MW_CREATE_OTHER_HTTP=403`、`MW_CREATE_OTHER_ROWS=0`、`MW_DISPLAY_OTHER_HTTP=403`、`MW_DISPLAY_OTHER_UNCHANGED=1`、`MW_DELBATCH_OTHER_HTTP=403`、`MW_DELBATCH_OTHER_KEPT=1`、`MW_DELKEY_OTHER_HTTP=403`、`MW_DELKEY_OTHER_KEPT=1`、`MW_DISPLAYIMG_OTHER_HTTP=403`、`MW_DISPLAYIMG_OTHER_UNCHANGED=1`、`MW_COVER_OTHER_HTTP=403`、`MW_COVER_OTHER_UNCHANGED=1`；末行 `RESULT: PASS` | `MW_OWN_CREATE_HTTP=200`、`MW_CREATE_OTHER_HTTP=403`、`MW_CREATE_OTHER_ROWS=0`、`MW_DISPLAY_OTHER_HTTP=403`、`MW_DISPLAY_OTHER_UNCHANGED=1`、`MW_DELBATCH_OTHER_HTTP=403`、`MW_DELBATCH_OTHER_KEPT=1`、`MW_DELKEY_OTHER_HTTP=403`、`MW_DELKEY_OTHER_KEPT=1`、`MW_DISPLAYIMG_OTHER_HTTP=403`、`MW_DISPLAYIMG_OTHER_UNCHANGED=1`、`MW_COVER_OTHER_HTTP=403`、`MW_COVER_OTHER_UNCHANGED=1` | 旧实现 → `MW_*_OTHER_HTTP` 变 `200`、`MW_DELBATCH_OTHER_KEPT` 与 `MW_DELKEY_OTHER_KEPT` 变 `0`、`MW_DISPLAY_OTHER_UNCHANGED` 变 `0` | dev |
| R5 | `bash scripts/verify-3246.sh r5` | `docs/evidence/3246/R5-loss-restore.txt` | exit 0；首行 provenance；`-run '^TestInstrumentByIDScope3246Loss'` 输出 `LR_OWN_HTTP=200`、`LR_OTHER_HTTP=403`、`LR_NULLSITE_OTHER_HTTP=403`、`LR_NULLSITE_UNTOUCHED=1`、`LR_MULTISITE_HTTP=200`、`LR_UNKNOWN_HTTP=403`、`LR_XTENANT_HTTP=403`、`LR_UNKNOWN_MATCHES_XTENANT=1`、`RS_OWN_HTTP=200`、`RS_OTHER_HTTP=403`；末行 `RESULT: PASS` | `LR_OWN_HTTP=200`、`LR_OTHER_HTTP=403`、`LR_NULLSITE_OTHER_HTTP=403`、`LR_NULLSITE_UNTOUCHED=1`、`LR_MULTISITE_HTTP=200`、`LR_UNKNOWN_HTTP=403`、`LR_XTENANT_HTTP=403`、`LR_UNKNOWN_MATCHES_XTENANT=1`、`RS_OWN_HTTP=200`、`RS_OTHER_HTTP=403` | 保留旧谓词 → `LR_NULLSITE_OTHER_HTTP` 变 `200`、`LR_MULTISITE_HTTP` 变 `403`；未知 id 改 404 → `LR_UNKNOWN_MATCHES_XTENANT` 变 `0` | dev |
| R6 | `bash scripts/verify-3246.sh r6` | `docs/evidence/3246/R6-read-paths.txt` | exit 0；首行 provenance；`-run '^TestInstrumentByIDScope3246Reads'` 输出 `RD_GET_OWN_HTTP=200`、`RD_GET_OTHER_HTTP=403`、`RD_MEDIA_OTHER_HTTP=403`、`RD_PHOTOS_OTHER_HTTP=403`、`RD_ACTIVITY_OTHER_HTTP=403`、`RD_PRICINGV2_OTHER_HTTP=403`、`RD_GET_XTENANT_HTTP=404`、`RD_MEDIA_XTENANT_HTTP=404`、`RD_ACTIVITY_XTENANT_HTTP=404`、`RD_PRICING_STUB_HTTP=200`；末行 `RESULT: PASS` | `RD_GET_OWN_HTTP=200`、`RD_GET_OTHER_HTTP=403`、`RD_MEDIA_OTHER_HTTP=403`、`RD_PHOTOS_OTHER_HTTP=403`、`RD_ACTIVITY_OTHER_HTTP=403`、`RD_PRICINGV2_OTHER_HTTP=403`、`RD_GET_XTENANT_HTTP=404`、`RD_MEDIA_XTENANT_HTTP=404`、`RD_ACTIVITY_XTENANT_HTTP=404`、`RD_PRICING_STUB_HTTP=200` | 旧实现 → 5 个 `RD_*_OTHER_HTTP` 变 `200`；`media`/`activity-log` 无哨兵 → `RD_MEDIA_XTENANT_HTTP`/`RD_ACTIVITY_XTENANT_HTTP` 变 `200`；静态桩加判定 → `RD_PRICING_STUB_HTTP` 变 `403` | dev |
| R7 | `bash scripts/verify-3246.sh r7` | `docs/evidence/3246/R7-promo-and-photos.txt` | exit 0；首行 provenance；`-run '^TestInstrumentByIDScope3246PromoAndPhotos'` 输出 `NW_PHOTOS_OWN_HTTP=200`、`NW_PHOTOS_OTHER_HTTP=403`、`NW_PHOTOS_OTHER_ROWS=0`、`NW_PROMO_GET_OTHER_HTTP=403`、`NW_PROMO_PUT_OTHER_HTTP=403`、`NW_PROMO_OTHER_UNCHANGED=1`；末行 `RESULT: PASS` | `NW_PHOTOS_OWN_HTTP=200`、`NW_PHOTOS_OTHER_HTTP=403`、`NW_PHOTOS_OTHER_ROWS=0`、`NW_PROMO_GET_OTHER_HTTP=403`、`NW_PROMO_PUT_OTHER_HTTP=403`、`NW_PROMO_OTHER_UNCHANGED=1` | 旧实现 → `NW_PROMO_PUT_OTHER_HTTP` 变 `200`、`NW_PROMO_OTHER_UNCHANGED` 变 `0`、`NW_PHOTOS_OTHER_ROWS` 变 `1` | dev |
| R8 | `bash scripts/verify-3246.sh r8` | `docs/evidence/3246/R8-org-integrity.txt` | exit 0；首行 provenance；`-run '^TestInstrumentByIDScope3246OrgIntegrity'` 输出 `DI_MOVE_SITE_APPLIED=1`、`DI_MOVE_ORG_SYNCED=1`、`DI_MOVE_ORG_MATCH=1`、`DI_IMPORT_ORG_SET=1`、`DI_BACKFILL_SITE_ORG_ROWS=2`、`DI_BACKFILL_TENANT_ROWS=1`、`DI_BACKFILL_IDEMPOTENT=1`、`DI_BACKFILL_LEFTOVER=0`；末行 `RESULT: PASS` | `DI_MOVE_SITE_APPLIED=1`、`DI_MOVE_ORG_SYNCED=1`、`DI_MOVE_ORG_MATCH=1`、`DI_IMPORT_ORG_SET=1`、`DI_BACKFILL_SITE_ORG_ROWS=2`、`DI_BACKFILL_TENANT_ROWS=1`、`DI_BACKFILL_IDEMPOTENT=1`、`DI_BACKFILL_LEFTOVER=0` | 去掉 org 同步 → `DI_MOVE_ORG_SYNCED` 变 `0`；migration 非幂等 → `DI_BACKFILL_IDEMPOTENT` 变 `0`；漏 tenant 段 → `DI_BACKFILL_LEFTOVER` 变 `1` | dev |
| R9 | `bash scripts/verify-3246.sh r9` | `docs/evidence/3246/R9-regression.txt` | exit 0；首行 provenance；定向既有用例族 + `go build ./...` + 编译冒烟的退出码进 token：`REG_SCOPE_SUITE_EXIT=0`、`REG_INSTRUMENT_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`；末行 `RESULT: PASS` | `REG_SCOPE_SUITE_EXIT=0`、`REG_INSTRUMENT_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 漏改调用点或改坏列表谓词 → 对应 token 非 `0` | dev |
| R10 | `bash scripts/verify-3246.sh r10` | `docs/evidence/3246/R10-docs.txt` | exit 0；首行 provenance；段落级 `rg` 断言输出 `DOC_GET_403=1`、`DOC_STATUS_403=1`、`DOC_BATCHSTATUS_AD=1`、`DOC_BATCHPRICING_AD=1`、`DOC_MEDIA_WRITE_403=1`、`DOC_MEDIA_READ_403=1`、`DOC_PHOTOS_403=1`、`DOC_ACTIVITY_403=1`、`DOC_PRICINGV2_403=1`、`DOC_PROMO_403=1`、`DOC_SCRAP_SCOPE=1`、`DOC_COVER_SCOPE=1`、`DOC_LOSS_SCOPE=1`、`DOC_PERM_RANGE=1`、`DOC_CONTRADICTION=0`；末行 `RESULT: PASS` | `DOC_GET_403=1`、`DOC_STATUS_403=1`、`DOC_BATCHSTATUS_AD=1`、`DOC_BATCHPRICING_AD=1`、`DOC_MEDIA_WRITE_403=1`、`DOC_MEDIA_READ_403=1`、`DOC_PHOTOS_403=1`、`DOC_ACTIVITY_403=1`、`DOC_PRICINGV2_403=1`、`DOC_PROMO_403=1`、`DOC_SCRAP_SCOPE=1`、`DOC_COVER_SCOPE=1`、`DOC_LOSS_SCOPE=1`、`DOC_PERM_RANGE=1`、`DOC_CONTRADICTION=0` | 任一文档缺行 → 对应 token 变 `0`；残留旧口径 → `DOC_CONTRADICTION` 变 `1` | dev |
| R11 | `bash scripts/verify-3246.sh r11` | `docs/evidence/3246/R11-ascii-gate.txt` | exit 0；首行 provenance；`scan-ascii-messages.sh --check` 输出 `ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0`、`ASCII_SCAN_EXIT=0`；末行 `RESULT: PASS` | `ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0`、`ASCII_SCAN_EXIT=0` | 新文案写成纯 ASCII → `ASCII_NEW_LITERAL` 非 `0`；`err.Error()` 直出 → `ASCII_NEW_EXPR` 非 `0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 路由注册 | `backend/main.go` | `bash scripts/api-endpoint-check.sh --check docs/evidence/3246/plan.md` → `OK=79 UNKNOWN=0 TOTAL=79`（Rev 1 临时清单也全命中；本轮直接检查计划文件，含正文引用） |
| 可见性谓词（前置，已合入） | `#3241`（merge `63ea04f94` / fix `f04926b19`）+ `backend/handlers/api.go:391` / `instrument.go:552` | `resolveInstrumentScope` / `loadInstrumentForWrite` 已在 develop；哨兵语义锁定为 `writeScopeOK/NotFound/Forbidden`、同租户越权 403、跨租户 404、`Deny` fail-closed；本单只接线 |
| 现状读取谓词（#3234） | `backend/handlers/api.go:423`-`:438` | `applyInstrumentListScope` = `ApplyOrgScope` 薄包装（当前登录组织上下文），列表/导出/台账/排序共用；本单不改其语义 |
| 写路径网点域 | `backend/handlers/api.go:391`-`:420` | site_admin/site_member 且有 `site_members` → `SiteIDs`（多网点）；无 membership → `GetVisibleOrgIDs`（`site_member` `oid!=tid` → `[oid]`；`oid==tid` → 商户子树） |
| 组织作用域 | `backend/middleware/iam.go:690`、`:751` | `nil` = 不过滤；`getOrgDescendants` 无 IAM client 时降级为 `[orgID]`（测试需注入 httptest IAM，见 R2） |
| 业务角色派生 | `backend/middleware/iam.go:625`-`:671` | `site_member` / `merchant_admin` 判定（`STAFF` → `site_member`；`OWNER`/`ADMIN` 且 `tid==oid` → `merchant_admin`） |
| 丢失/找回现状 | `backend/handlers/instrument_loss.go:46`-`:73` | `current_site_id` → `sites.org_id == oid`，NULL 时跳过（fail-open） |
| 数据完整性现状 | `backend/handlers/instrument.go:668`、`backend/service/instrument.go:182` | 搬家不同步 org；导入不写 org |
| 回填先例与版本 | `backend/database/migrations/20260912002_align_instrument_org_with_site.up.sql`、`ls backend/database/migrations \| tail -4` | 幂等 UPDATE + down no-op；最大版本 `20261220001_repair_request_created_by`，`20261209001` 已被 `site_type_enum_3256` 占用 → 新版本 `20261222001` |
| 既有用例族 | `backend/handlers/instruments_write_2276_test.go`、`instruments_media_2276_test.go`、`instruments_misc_2276_test.go`、`instrument_loss_test.go`、`instrument_loss_2515_test.go`、`instrument_export_scope_2578_test.go`、`instrument_scope_1911_test.go` | fixture 形状（`testutil.TestActor` / `testfixtures.NewTenantIDs` / `SeedTenantFK`）可复用；两份既有断言翻转 + loss 夹具 `OrgID` 对齐见 D17 |
| 文案闸基线 | `scripts/scan-ascii-messages.sh`、`docs/ops/ascii-message-baseline.txt` | 只禁**新增**纯 ASCII `"message"` |
| 测试库 | `backend/handlers/testfixtures/db.go`、`POSTGRES_*` / `TUNELOOP_TEST_DB`（15433） | 不可达时 `go test` 直接非 0（禁 skip） |

**差异核对与损坏输入拒绝**

- fixture → 期望值推演（逐条核过）：
  - `site_member`（`site_members(SA)`）→ SiteIDs=[SA] → IA 命中、IB 未命中 → 单条 403 / 批量 `access denied`。
  - `site_admin`（`oid=OA`、无 membership）→ `GetVisibleOrgIDs` = `[OA]`（`getOrgDescendants(OA)` 无 IAM client 降级）→ IA 命中、IB 未命中。
  - 多网点员工（`site_members(SA+SB)`）→ SiteIDs=[SA,SB] → IA/IB 均命中（按 `site_id`）；by-ID 哨兵仍消费 membership（D19），列表/导出仍按 #3234 当前组织（不在本单范围）。
  - `merchant_admin`（`OWNER`、`tid==oid==OM`）→ OrgIDs=descendants(OM)；测试注入 httptest IAM（OM→S1/S2），乐器 org=S1 命中、org=O 未命中。
  - IX（`site_id=SA`、`current_site_id=NULL`）→ 新谓词按 `site_id` 命中 SA、按 org 命中 OA；SA 员工 200、SB 员工 403（旧实现 SB 员工 200 = fail-open）。
  - 未知 id / 跨租户（lost/restore）→ 均 403 且 body 相同（`LR_UNKNOWN_MATCHES_XTENANT=1`）。
  - 既有 loss 夹具（D17）：actor `OrgID=siteOrg`、无 membership、`Role=site_member` → `GetVisibleOrgIDs` = `[siteOrg]`；`mkLossInstrument` 改 `OrgID=&f.siteOrg` 后正例可见、`CrossOrgDenied` 自带行 `OrgID=&f.tenantID` 仍 403。
  - 既有 media/activity-log 跨租户（D17）：哨兵 `id + tenant` 未命中且同租户探测 0 → `writeScopeNotFound` → `404/40400`（从 200 空集翻转）。
  - 回填：D1(org=OA, site=SB) → 站点段命中 1 行；D2(org NULL, site=SB) → 站点段命中 1 行；D3(org NULL, site NULL) → tenant 段命中 1 行；二次执行两段命中 0 行。
- 损坏/异常输入拒绝：`tenantID == ""` → 404（不查库、不 500）；`id` 为空 → 既有 `40001`/`40002` 分支；请求 body 畸形/缺字段 → 既有 `400 / 40002..40005`（哨兵在 bind/param 校验之后，D18）；`GetVisibleOrgIDs` 返回 error → 写路径 `Deny`（403），**不**吞错放行；migration 文件缺失或 down 不成对 → R8 直接失败（不静默跳过）；migration 同版本重复（如 `20261209001`）→ R8 失败（版本唯一性检查）。
- 若 `/work` 复核发现 `applyInstrumentListScope` 还有本计划未列出的调用点被波及 → 先回 Architect 扩矩阵，不得顺手改列表语义。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`grep`、`sed`、`git log/ls-remote`、`ls backend/database/migrations`、`bash scripts/api-endpoint-check.sh --check`、`bash scripts/plan-lint.sh`、`bash scripts/contract-tokens.sh --lint-plan`。
- `/work` 的重命令（`go test` / `go build`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）；不跑全量 `go test ./...`（用 `-run` 定向 + `-run '^$'` 编译冒烟）。
- 盲区：断言全部走 gin 路由 + 一次性测试库，**不覆盖**预生产真机联调（本单是纯后端授权面 + 数据回填，部署侧只需确认 migration 应用成功，由发布监控承担）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 谓词/哨兵全部复用 #3241，本单不新写 | Architect | Issue 验收要求「谓词统一复用 #3241 抽出的单一可见性谓词，禁止各 handler 另写一套」 | 已锁定：R1–R8 全部经该谓词断言；#3241 形态不符 → `plan_gap` 回 Architect |
| **D2** 错误面：同租户越权 403、跨租户 404（单条；lost/restore 见 D5） | Architect | Issue 验收「跨租户仍为 404」，且不得泄露存在性 | 已锁定：R3/R6 断言 404、R1/R4/R6/R7 断言 403 |
| **D3** 批量端点保持 200 部分成功，越权进 `failed[access denied]` | Architect | Issue 的「返回 403」对批量端点不可满足（部分成功契约）；与 #3241 的 `DELETE /api/instruments/batch` 同口径 | 已锁定：R1/R2 断言 200 + `access denied` + 零写库 |
| **D4** by-ID 哨兵的网点域按 `site_members`（多网点），商户域按 org 子树（消费 #3241 `resolveInstrumentScope`） | Architect | #3241 交付的写哨兵对 site_admin/site_member 按 `site_members` membership 取 `SiteIDs`，无 membership 回退 `GetVisibleOrgIDs`；#3234 已将列表读取谓词改为当前登录组织（`ApplyOrgScope`），本单不改列表，见 D19 | 已锁定：R1 含两 actor、R5 多网点、R2 含商户根 org |
| **D5** lost/restore 三者（未知/跨租户/越权）统一 403，`historical_baseline` 保持 | Architect | 现状即 403 且互不可区分；改成 404 会改变既有前端契约且引入存在性差异 | 已锁定：R5 断言 `LR_UNKNOWN_MATCHES_XTENANT=1` |
| **D5b** lost/restore 判定基准从 `current_site_id` 改为可见性谓词，`target_semantics` | Architect | Issue 明确要求收敛为单一谓词；NULL `current_site_id` 不得 fail-open | 已锁定：R5 的 NULL site 与多网点两行 |
| **D6** 读取面越权同样 403（不是静默空集） | Architect | Issue 把 `GET /api/instruments/:id` 列入「读取面同样跨网点」 | 已锁定：R6 |
| **D7** `GET /api/instruments/:id/pricing`（静态桩）不参与范围判定 | Architect | 该 handler 无任何乐器读取（事实 12），加判定只会制造假 403 | 已锁定：R6 的 `RD_PRICING_STUB_HTTP=200` + R10 文档说明 |
| **D8** 批量端点越权 reason 用 `access denied`（同租户），跨租户保持既有 not-found reason | Architect | 与 #3241 批量删除 reason 对齐；同租户内不构成跨租户存在性泄露 | 已锁定：R1/R2 |
| **D9（Rev 2 重写）** 回填用幂等 migration（无 DDL），down 为 no-op；版本号改 **`20261222001`**（`20261209001` 已被 `site_type_enum_3256` 占用，且 develop 最大版本已到 `20261220001_repair_request_created_by`） | Architect | 事实 21：`compare` 均按当前 develop 实测；无表/列变更故不触发迁移工件断言；反向写会重新隐藏乐器 | 已锁定：R8 断言幂等与残留 0；文件名同步 D9 / R8 / Files |
| **D10** Excel 导入补 operator org（模板无站点列） | Architect | 导入乐器是商户级资产（无 `site_id`），org 取操作者 org 与 `CreateInstrument` 回退一致 | 已锁定：R8 的 `DI_IMPORT_ORG_SET` |
| **D11** `org_id` NULL 存量：不可见也不可写（与列表同口径），由 D9 回填治理 | Architect | 放宽写路径会与列表口径分裂 | 已锁定：回填后 `DI_BACKFILL_LEFTOVER=0`；回填前行为记入 R10 文档 |
| **D12** 不拆分：20 个端点共享一个谓词、一份 fixture、两份文档 | Architect | 同组端点同属「by-ID 必须走可见性谓词」这一不变量；拆分会把同一 doc 段落与同一测试夹具分叉到多个 Issue | 若 Owner 要求拆分：S1 写路径状态/定价/报废、S2 媒体族、S3 lost/restore、S4 读取面、S5 数据完整性（谓词仍来自 #3241） |
| **D13** Issue 正文端点清单不完整：按路由注册补齐 7 个同族端点 | Architect | Issue 自称「权威来源：`backend/main.go` 路由注册」，实测漏 photos upload/latest、media 读、activity-log、pricing-v2、promo 读/写 | 已在「现状核对」事实 1 记录；如 Owner 要求只做 13 个 → 回 Architect 缩减矩阵 |
| **D14** 新增 403 文案用中文 | Architect | 事实 18（ASCII 文案闸）；前端 L3 已映射 `40300` | 已锁定：R11 |
| **D15** `WARN:CHECK_UNKNOWN_TAG security` / `backend` | Architect | 两个标签不派生检查模块，只标注领域 | 已登记 |
| **D16** 本单不扩面：不把商户直属员工的可见集扩到网点子树 | Owner 决策（沿用 #3241 D3b） | 扩面属授权变更，且列表侧已是同一口径 | 已锁定：R2 只断言「商户根 org 200」 |
| **D17（Rev 2）** 既有断言/夹具三处处置：① media GET 跨租户 200→404 翻转；② activity-log 跨租户 200→404（显式断言）翻转；③ loss 既有夹具 `mkLossInstrument` `OrgID: tenantID→siteOrg`（断言不变） | Architect | 执行侧 comment #7 三项 Plan Gap；AGENTS.md「语义变更：必须翻转旧断言」；事实 22–24 | 已锁定：「被翻转的既有断言与夹具调整（Rev 2）」表 + R6 新 token + R9 回归族；三个既有测试文件列入 Files |
| **D18（Rev 2）** 哨兵落点 = 原取行点、请求 bind/parse/param 校验之后、取数/写入之前 | Architect | 事实 25：binding 错误面用例断言 `400/40002..40005`；提前哨兵会让畸形请求 403，破坏既有错误契约 | 已锁定：D2/D3/D4/D6/D7 落点描述 + R9 回归族含 bind_error/error_message/bind_migration |
| **D19（Rev 2）** by-ID 读取端点（D6）与写端点共用 #3241 哨兵（`resolveInstrumentScope`）；列表/导出/台账/排序读取继续用 #3234 `applyInstrumentListScope`（`ApplyOrgScope`），本单不改 | Architect | Issue 只要求 by-ID 端点收敛到单一可见性谓词；#3234 已把读取列表语义改为当前登录组织，改它会扩大范围并影响 R9 既有列表用例 | 已锁定：R6 断言哨兵语义（含跨租户 404）；列表相关回归由 R9 `TestGetInstruments_MultiSiteTechnician` / `TestInstrumentExportScope2578` 守护；多网点 by-ID 行为以 R5 为准 |

## Core Update

> `[Core Update Required]`：本单改变**已文档化的 API 契约与权限口径**，两份核心文档必须与代码同批更新（先文档、后代码）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | 受影响段落只写 `cus_perm` 与租户作用域，无 `403 / 40300` / 跨租户 404 行；`POST /api/instruments/:id/scrap`、`POST /api/instruments/:id/cover-image` 无独立段落 | 逐段落增 `403 / 40300`（文案「无权操作该乐器：超出当前账号的数据范围」）+ 跨租户 `404`（读取面含 media/activity-log 由 200 空集改为 404，D17）+ 一句「数据范围（本网点 / 本商户子树；`system_admin`/`platform_staff` 不限）」；批量两段 `failed.reason` 增 `access denied`；scrap/cover-image 在最近段落补范围说明；`GET /api/instruments/:id/pricing` 注明静态桩不参与范围判定 | 事实 2–11：by-ID 端点新增组织级判定，契约必须显式 |
| `docs/spec/permissions.md` | §3.2.1「乐器管理页 操作-权限矩阵」的操作行只有 cus_perm，无数据范围说明 | 「更新状态 / 批量状态 / 批量设价 / 媒体写 / 报废 / 丢失登记 / 详情读取」等行补「+ 数据范围（本网点 / 本商户子树）；超出范围 → `403 / 40300` 且零写库」 | 权限矩阵缺数据范围描述，是本次缺陷长期未被发现的文档面原因 |

## Out of Scope

- 谓词本体（`resolveInstrumentScope` / `loadInstrumentForWrite`）与 `PUT`/`DELETE`/`DELETE batch` 的接线：由 #3241 交付，本单只做兄弟端点接线（拓扑序：#3241 → 本单）。
- `PUT /api/instruments/:id`、`DELETE /api/instruments/:id`、`DELETE /api/instruments/batch` 的行为变更：同上，属 #3241。
- 列表/导出/台账/排序路径的可见性语义（`#3234` `applyInstrumentListScope` = `ApplyOrgScope`）与 fail-open 边界：本单零改动（R9 只做回归，D19）。
- `GET /api/instruments/:id/media` 的「跨租户 200 空集」旧行为：按 D17 翻转（不在兼容保留范围）。
- 商户直属员工可见集是否扩到网点子树：授权变更，另议（D16）。
- 前端改动：零（`40300` 已映射）。
- 表结构/列变更：零 `backend/models/**` 变更；本次 migration 只做数据回填。
- 维修任务与身份模型改造（Issue「不包含」明确排除）。
- 验收工具零改动：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/scan-ascii-messages.sh`、`scripts/tests/**` 零 diff。
- 全量 `go test ./...`：本单为独立 Issue，全量 gate 由 `pre-ready-check.sh` 的 P5 baseline 差分承担，不进证据合同。

## Dependencies

- #3241

## Files（变更文件清单）

- `backend/handlers/api.go`
- `backend/handlers/instrument.go`
- `backend/handlers/pricing.go`
- `backend/handlers/instrument_media.go`
- `backend/handlers/instrument_loss.go`
- `backend/handlers/instrument_scrap.go`
- `backend/handlers/instrument_photo.go`
- `backend/handlers/activity_log.go`
- `backend/handlers/instrument_promo_override.go`
- `backend/handlers/instrument_import.go`
- `backend/service/instrument.go`
- `backend/handlers/instrument_byid_scope_3246_test.go`
- `backend/handlers/instruments_media_2276_test.go`
- `backend/handlers/instruments_misc_2276_test.go`
- `backend/handlers/instrument_loss_test.go`
- `backend/database/migrations/20261222001_instrument_org_backfill_3246.up.sql`
- `backend/database/migrations/20261222001_instrument_org_backfill_3246.down.sql`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `scripts/verify-3246.sh`
- `docs/evidence/3246/plan.md`
- `docs/evidence/3246/evidence.json`
- `docs/evidence/3246/pre-ready-3246.json`
- `docs/evidence/3246/R1-status.txt`
- `docs/evidence/3246/R2-batch-pricing.txt`
- `docs/evidence/3246/R3-scrap.txt`
- `docs/evidence/3246/R4-media-writes.txt`
- `docs/evidence/3246/R5-loss-restore.txt`
- `docs/evidence/3246/R6-read-paths.txt`
- `docs/evidence/3246/R7-promo-and-photos.txt`
- `docs/evidence/3246/R8-org-integrity.txt`
- `docs/evidence/3246/R9-regression.txt`
- `docs/evidence/3246/R10-docs.txt`
- `docs/evidence/3246/R11-ascii-gate.txt`

### Workload

- Size: L
- Basis: 11 个 Go 源文件 + 4 个测试文件（1 个新测试 + 2 个既有断言翻转 + 1 个既有夹具修正）+ 2 个 migration 文件（`20261222001`）+ 2 份核心文档 + 1 个证据 runner + 11 行证据；API 契约变更（20 个端点新增 403/跨租户 404 语义）；无跨仓代码依赖（#3241 已合入）
- Confidence: medium

*Model: opencode-go/deepseek-v4.1-flash*


