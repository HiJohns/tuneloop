## Accepted Plan (Rev 1)

Issue: #3428 — [Task] [Split of #3164] 签署件上传与审核状态机（weapp 相册/拍照可用）
Checks-Index: v1
Tags: feature, code:go, code:js, db-migration, api-contract, doc

> **Analyze 上下文（light 节点只读；未运行 go/npm/make/pre-ready，未创建 worktree）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "feature,code:go,code:js,db-migration,api-contract,doc" --files "backend/models/agreement.go,backend/handlers/agreement.go,backend/services/agreement_storage.go,backend/main.go,frontend-mobile/src/pages/AgreementSign.jsx,frontend-pc/src/pages/admin/agreement/AgreementReview.jsx,docs/spec/api/api.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG feature` / `WARN:CHECK_UNKNOWN_TAG db-migration`：`prompts/checks/index.tsv` 无该标签映射，按 **D11** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：未选中模块按「未选中即禁止打开」执行内联最小步骤并登记（见 §12 `SKIP:CHECK_NOT_SELECTED`）。

---

### 0. 目标（一句话）

在**服务端**建立「签署件上传 → `pending_review` → 员工通过/驳回 → 重新上传回到 `pending_review`」的唯一状态机与**非公开**文件存储：上传/审核/状态/签字件读取四类接口各自鉴权，匿名与他人（含跨租户）一律拒绝；签署件**不得**落在任何公开静态路径下；weapp 端「相册 + 拍照」两条取图路径必须可达。

---

### 1. 现状核对（只读实测，origin/develop）

| # | 事实 | 位置 / 命令 | 结论 |
|---|------|-------------|------|
| 1 | 仓库**没有**任何担保协议模型/表/端点：`git grep -n "order_agreements\|agreement_templates\|AgreementTemplate" -- backend frontend-pc/src frontend-mobile/src` → 0 命中；`git grep -n "agreement" -- backend/models` → 0 命中 | `git grep` | 需新建，**不是**已实现任务 |
| 2 | 现有 `ElectronicContract`（支付后电子合同：`contract_url`/`contract_number`）与「模板 → 签字扫描件 → 审核」**不是同一业务**，不复用 | `backend/models/models.go:955-968`；`backend/handlers/user_rental.go:1048` | 新建独立表，避免污染既有合同契约 |
| 3 | 上游已实现同功能在 `origin/issue-3164`（tip `76e6167a2`，Rev 3 fix `d8054bd4d`）：`backend/models/agreement.go`、`backend/handlers/agreement.go`（1101 行）、迁移 `20261207001_lease_agreements`、weapp 薄壳 + `pages/AgreementSign.jsx`、PC `AgreementReview.jsx`、`scripts/verify-3164.sh`（660 行） | `git ls-tree -r --name-only origin/issue-3164 \| grep -i agreement`；`git log -1 d8054bd4d` | **本单按能力切割复用该实现**（非从零设计），但需按本单更严的验收修正两处（见事实 5、6） |
| 4 | `/uploads` 静态路由**无鉴权**：Go 侧 `Static("/uploads", …)`；nginx 侧 `location /uploads/ { root /opt/tuneloop[-pre]; }` 直接读盘（不经过 Go），deploy 把 `uploads` 软链到 `/opt/uploads` / `/opt/tuneloop-pre/uploads` | `backend/main.go:1369`、`:1397`；`nginx-conf/default.conf:58`、`nginx-conf/pre-prod.conf:65`；`scripts/cadenza/deploy.sh:181-189` | 签署件**必须**存到静态根之外（Go 层 403 也拦不住 nginx 直连） |
| 5 | 现状实现（#3164）把签署件写入 `uploads/media/agreement_signed_*`，仅做到「响应载荷不含公开直链」，**文件本身仍可被 `/uploads/...` 直取** | `git show origin/issue-3164:backend/handlers/agreement.go \| sed -n 455,480p`；`git show origin/issue-3164:scripts/verify-3164.sh \| grep -n "PUBLIC\|uploads"` | 本单验收要求「公共 `/uploads` 路径不可达」→ **存储层改造**为私有目录/私有桶（D3） |
| 6 | OSS 已有私有前缀机制：`privateKeyPrefix = "face_captures/"`，`isPrivate`/`target` 路由私有桶；环境已配置 `OSS_PRIVATE_BUCKET`（生产 `tuneloop-media-sec`、预生产 `tuneloop-media-sec-pre`） | `backend/services/oss_storage.go:22`、`:111-119`；`docs/topics/media/oss.md:96`、`:105` | 私有前缀扩为集合（`face_captures/` + `agreements_signed/`），签署件走私有桶；本地模式走静态根外的 `AGREEMENT_SIGNED_DIR` |
| 7 | 新增迁移必须登记工件断言与启动校验：`defaultMigrationArtifacts`（表/列）、`modelsToValidate`；测试夹具 `allTables` 必须登记新模型（`SetupTestDB` 用 GORM 建表） | `backend/database/db.go:419`、`:766`；`backend/handlers/testfixtures/db.go:23`、`:295` | 迁移/模型/夹具三处同批登记，否则预生产 FATAL（#1986） |
| 8 | 测试夹具契约：数据访问只能经 `testfixtures.SetupTestDB(t)`；禁止测试内 `gorm.Open`/局部 DDL/TRUNCATE | `backend/handlers/testfixtures/db.go:295`；`bash scripts/check-test-fixtures.sh` | 本单测试只用 `SetupTestDB` + `db.Create` seed，不触发 `fixture-guard:allow` |
| 9 | 端点注册表基线：`bash scripts/api-endpoint-check.sh --extract` → 末行合计 485 条注册路由；本单 5 个端点**尚未注册** | `--extract` | 计划内新增端点按「方法 + 路径分离」书写（沿用 #3168 计划先例），`--check` 只校验既有端点引用 |
| 10 | 员工侧权限位 `order:update` 存在（bit 8），并已有 `ExplicitTenantScope()` 用法 | `backend/services/permission_registry.go:98`；`backend/main.go:445`；`backend/middleware/explicit_tenant_scope.go:11` | 审核队列/审核动作复用 `ExplicitTenantScope + RequireCusPerm("order:update")` |
| 11 | 顾客端点组 `userOptionalAuth`（`OptionalIAMInterceptor`，顾客 `tid=""` 可调用）承载 `/orders/:id*` | `backend/main.go:729-733`、`:761-762` | 顾客侧 3 个端点挂该组，handler 内做归属校验 |
| 12 | 状态枚举：`OrderStatusReserved/Paid/PendingShipment` | `backend/models/models.go:158-160` | 「是否要求协议」的状态集合与 #3429 D4 一致 |
| 13 | 兄弟单已接受契约：#3429 计划 §3 明确只读消费 `order_agreements(order_id uuid UNIQUE, status varchar(24))` 与 `not_uploaded/pending_review/approved/rejected` 词表；D4 规定「存量单不追溯」（`order.created_at >= template.enabled_at`） | `gh issue view 3429 --json comments`（Accepted Plan §3、D4） | 本单创建该表/常量并**采用 D4 口径**，供 #3429 直接消费 |
| 14 | weapp 取图能力：`Taro.chooseImage({sourceType:['album','camera']})` 已在 20+ 页面使用；上传经 `platform.uploadFile`；H5 侧无原生标签模式（运行期隐式 `input[type=file]`）已在 #3164 Rev 3 落地 | `frontend-mobile/src/platform/index.weapp.js:85`；`git grep -n "chooseImage" frontend-mobile/src \| wc -l`→21；`git show origin/issue-3164:frontend-mobile/src/pages/AgreementSign.jsx` | 直接复用该跨端模式（weapp 图像 `chooseImage`，PDF `chooseMessageFile`） |
| 15 | 文档插入点：`docs/spec/api/api.md` §6.17 结束于 `## 七、维保服务模块`（:4217）；`docs/spec/ui/ui.md` §2.15（:1525）与 §2.16（:1543）之间；`docs/cases/lease.md` 差额档段（:1095-1097 之后）；`docs/spec/features.md`「押金三态」条目（:31-35） | `grep -n` 实测 | 四份核心文档需同批更新（Core Update） |
| 16 | `docs/spec/api/api.md` **存量漂移**：对整份文档 `--check` 得 OK 440 / 未知 136 / 合计 576（历史漂移，非本单引入） | `bash scripts/api-endpoint-check.sh --check docs/spec/api/api.md` | R11 只断言**本单新增章节**抽取块「未知 0 / 合计 5」，全局漂移另立 Issue（Out of Scope） |

---

### 2. 拆分边界与跨单契约（本单 = 状态机 + 私有存储 + 上传/审核全栈）

| 能力 | 归属 | 本单动作 |
|------|------|----------|
| `agreement_templates` / `order_agreements` / `agreement_review_logs` 三张表的 DDL、`models/agreement.go`（含状态常量 `AgreementStatus*`）、`db.go` 工件/启动校验、`testfixtures.allTables` | **本单（#3428）唯一 owner** | 新建；#3427 只消费（模板管理 + 实例生成/下载），#3429 只读 `order_agreements.status` |
| 模板上传/启用/停用/下载、订单实例 docx 生成与下载 | #3427 | 本单 Out of Scope；本单 `/api/orders/:id/agreement`（GET）只回模板**元信息**（id/version/title/sha256），不实现生成 |
| 未 `approved` 禁止支付/发货、fail-closed、4 个门禁码、审计 | #3429 | 本单 Out of Scope；本单提供 `AgreementRequirementFor` / `AgreementStatusFor` 共享判定（含 D4 存量豁免），供 #3429 复用，禁止其重复实现同语义查询 |

> 拓扑说明：#3429 计划 D8 叙述为 `#3427 → #3428 → #3429`。本单不改变其**实质依赖**（#3429 需两表齐备），但明确：**表与状态常量由本单先落地**，#3427 只加模板端点/实例渲染，#3429 只加门禁。分析期已向 #3427 留下跨单契约提示（见 §Input Truth 末条）。

---

### 3. 设计（实现前锁定）

#### D-Design 1：数据模型（三表，本单创建）

```
agreement_templates(id uuid pk, scope_type varchar(32) 'deposit_tier', scope_value varchar(32),
                    version int, title varchar(200), storage_key varchar(500), file_name, file_size,
                    file_sha256, token_set jsonb, is_enabled bool, enabled_at timestamptz,
                    disabled_at, created_by, created_at, updated_at)
  唯一：uq_agreement_templates_scope_version(scope_type,scope_value,version)
        uq_agreement_templates_single_enabled(scope_type,scope_value) WHERE is_enabled

order_agreements(id uuid pk, order_id uuid NOT NULL UNIQUE, tenant_id uuid, template_id uuid,
                 template_version int, template_snapshot jsonb,
                 status varchar(24) NOT NULL DEFAULT 'not_uploaded',
                 instance_storage_key/instance_sha256/instance_generated_at,
                 signed_storage_key varchar(500), signed_mime, signed_size bigint, signed_sha256,
                 uploaded_by varchar(100), uploaded_at, upload_count int,
                 reviewer_id varchar(100), reviewed_at, reject_reason text,
                 created_at, updated_at)

agreement_review_logs(id uuid pk, agreement_id uuid, order_id uuid, action varchar(24) 'upload|approve|reject',
                      actor_id varchar(100), reason text, signed_sha256 varchar(64), created_at)
```
- `order_id` 唯一索引 = 幂等底座（重传不产生第二条待审记录）；日志 append-only（驳回原因归档靠日志保留）。
- 迁移 `20261213001_order_agreements`（up/down 成对），同批登记 `defaultMigrationArtifacts`（3 表 + `status`/`signed_sha256` 列）与 `modelsToValidate`。

#### D-Design 2：私有存储（本单相对 #3164 的强制修正）

- key 统一 `agreements_signed/<order_id>/<upload_count><ext>`；
- 本地模式（`STORAGE_MODE=local`，开发/测试）：`AGREEMENT_SIGNED_DIR`（缺省 `./uploads_private`）为根的独立 `LocalStorage`，**静态根 `./uploads` 之外**；构造时做**路径包含守卫**：解析后的目录若落在静态根内 → 返回 error（fail-closed，禁止静默写入公开目录）。
- OSS 模式（`dual`/`oss`）：走 OSS 私有桶（`privateKeyPrefixes` 扩为 `face_captures/` + `agreements_signed/`）；`OSS_PRIVATE_BUCKET` 缺失 → 返回 error（fail-closed），**禁止**回落公共桶。
- 读取只经鉴权端点（`MediaStorage.Read` 回字节）；响应载荷不含任何存储路径（只 `has_signed_file` / `signed_file_name` / `signed_sha256`）。
- `media_assets` 注册 `source_type=agreement_signed`，并纳入 GC 豁免（合规留存）。

#### D-Design 3：状态机（唯一写入口）

| 当前 | 动作 | 结果 | 留痕 |
|------|------|------|------|
| 无行 | 上传（模板适用、承租人） | `pending_review`，`upload_count=1` | `upload` |
| `not_uploaded`/`pending_review`/`approved`/`rejected` | 上传 | `pending_review`，`upload_count+1`，`reject_reason=''`（原驳回原因归档在日志） | `upload` |
| `pending_review` | `approve` | `approved`（`reviewer_id`/`reviewed_at`） | `approve` |
| `pending_review` | `reject` + 原因 | `rejected`，`reject_reason=原因` | `reject`（带原因） |
| 非 `pending_review` | 任意审核 | `400/40002`（不改状态） | 无 |
| 任意 | 上传但无适用模板（`required=false`） | `400/40002` | 无 |

- `not_required` 是**派生值**（无启用模板/存量单豁免），不落库。
- 上传校验：`≤10MiB`；magic-byte ∈ `application/pdf` / `image/jpeg` / `image/png`（不信扩展名）；超限/类型不符 `400/40003`。
- 并发：`order_id` 唯一索引冲突 → 回读已存在行（幂等）。
- **归属判定不依赖 role 字符串**（#3164 旧实现用 `role == "USER"` 才加 `user_id` 过滤，role claim 为空即可绕过）：`tenant_id` 非空 → 按 `tenant_id` 收口（员工）；`tenant_id` 为空 → **必须** `orders.user_id = 本地用户 id`（`users.iam_sub = JWT sub`），查不到本地用户按 404（不泄漏订单存在性）。

#### D-Design 4：5 个端点（本单）

| # | 端点（方法 + 路径分写） | 组 / 权限 | 行为 |
|---|------------------------|-----------|------|
| 1 | `/api/orders/:id/agreement`（GET） | `userOptionalAuth`（登录；顾客本人 / 本租户员工） | 状态载荷：`required`/`status`/`message`/`agreement{…reject_reason…}`/`template{id,version,title,file_sha256}`；匿名 401、他人 404 |
| 2 | `/api/orders/:id/agreement/signed`（POST） | `userOptionalAuth`（仅承租人） | multipart `file`；成功 `200` + `status=pending_review` |
| 3 | `/api/orders/:id/agreement/signed`（GET） | `userOptionalAuth`（承租人 / 本租户员工） | 鉴权回字节（`MediaStorage.Read`）；无文件 404；读取失败 500（禁止空体 200） |
| 4 | `/api/agreements/pending-review`（GET） | `authRequired` + `ExplicitTenantScope` + `order:update` | 本租户 `pending_review` 队列（分页）；无 tid → 403 |
| 5 | `/api/orders/:id/agreement/review`（POST） | `authRequired` + `ExplicitTenantScope` + `order:update` | `{decision: approve\|reject, reason}`；驳回无原因 `400/40002`；跨租户 404；顾客 403 |

业务码：`40002` 参数/状态非法、`40003` 文件类型/大小非法、`40300` 越权、`40100` 未登录、`40400` 订单/协议不存在。**不新增**门禁码（`40330`–`40333` 属 #3429）。

#### D-Design 5：分阶段 gate（≥2 独立工作流，禁止压一次提交）

| 阶段 | 交付面 | 完成判据 |
|------|--------|----------|
| P1 后端 | 模型/迁移/私有存储/5 端点/测试/证据 runner | R1–R5 `RESULT: PASS` |
| P2 移动端 | 签署页（H5+weapp）+ 订单详情入口 + page-smoke + weapp 产物探针 | R6–R9 PASS |
| P3 PC | 审核页 + 菜单/权限/API 客户端 + 接线测试 | R10 PASS |
| P4 文档 | api.md / ui.md / cases/lease.md / features.md | R11 PASS |
| 全量 | 可证伪性 | R12 PASS（注错必红、恢复必绿） |

---

### 4. 变更清单（逐项可执行）

**A. `backend/models/agreement.go`（新增）**：`AgreementTemplate` / `OrderAgreement` / `AgreementReviewLog` + 常量 `AgreementStatusNotRequired|NotUploaded|PendingReview|Approved|Rejected`、`AgreementScopeTypeDepositTier`、`AgreementScopeValueAll`、`AgreementActionUpload|Approve|Reject`。字段名/类型/长度对齐 §D-Design 1（列名与 #3429 契约一致：`order_agreements.order_id` 唯一、`status varchar(24)`）。

**B. `backend/database/migrations/20261213001_order_agreements.up.sql` / `.down.sql`（新增）**：按 §D-Design 1 建三表 + 唯一/普通索引 + 列注释；down 逆序 `DROP TABLE IF EXISTS`。

**C. `backend/database/db.go`**：`defaultMigrationArtifacts` 追加 `{20261213001, "agreement_templates", "", …}`、`order_agreements`、`agreement_review_logs`、`{…, "order_agreements", "status", …}`、`{…, "signed_sha256", …}`；`modelsToValidate` 追加三模型。

**D. `backend/handlers/testfixtures/db.go`**：`allTables` 追加三模型（在 `Order`/`Guarantor` 之后，无外键依赖）。

**E. `backend/services/media_storage.go`**：`MediaStorage` 接口新增 `Read(ctx, key) ([]byte, error)`；`LocalStorage.Read`（`os.ReadFile(fullPath)`）；新增 `NewLocalStorageAt(basePath string) *LocalStorage`（`NewLocalStorage()` 委托为 `./uploads/media`）。

**F. `backend/services/oss_storage.go`**：`privateKeyPrefix` → `privateKeyPrefixes = []string{"face_captures/", "agreements_signed/"}`（`isPrivate` 改前缀集合匹配，语义向后兼容）；`OSSStorage.Read`（`GetObject` + `io.ReadAll`）。

**G. `backend/services/dual_storage.go`**：`DualStorage.Read` 委托 primary（与 Upload 主写一致）。

**H. `backend/services/agreement_storage.go`（新增）**：`AgreementSignedKey(orderID, n, ext)`、`NewSignedAgreementStorage() (MediaStorage, error)`（本地私有目录 / OSS 私有桶 + 缺失私有桶 fail-closed + 静态根包含守卫）、`AgreementSignedDir()`。

**I. `backend/services/media_registry.go` / `media_cleanup.go`**：`SourceTypeAgreementSigned`（+ `SourceTypeAgreementTemplate`/`Instance` 供 #3427 复用）、`AgreementMediaSourceTypes`；GC 豁免改为 `source_type NOT IN (face_capture, agreement_*)`。

**J. `backend/handlers/agreement.go`（新增）**：
- 共享判定（供 #3429 复用）：`AgreementRequirementFor(db, order) (*AgreementTemplate, bool, error)`（状态集合 + `scope_value ∈ {tier,'all'}` + `is_enabled` + **D4 存量豁免**：`enabled_at` 为空 → 要求；`order.created_at >= enabled_at` → 要求；否则不要求；`gorm.ErrRecordNotFound` → 非错误）、`AgreementStatusFor(db, order) (required bool, status string, err error)`（无行 → `not_uploaded`）。
- 端点 5 个 + 工具：`loadAgreementOrder`（匿名 401；`tenant_id` 非空 → 租户过滤；否则强制 `user_id` 归属 → 他人/无本地用户 404，不看 `role` 字符串）、`loadAgreementOrderForCustomer`（仅承租人；他人 404；员工 403）、`ensureAgreementRow`（get-or-create + 唯一索引冲突回读）、`agreementStatePayload`（不含存储路径）、`ReviewAgreement`（事务 + 日志）、`ListPendingAgreementReviews`（租户作用域 + 分页 + 关联订单/用户/乐器）。
- 上传：magic-byte 判定、大小上限、私有存储写入、`media_assets` 注册、事务更新状态 + 写 `upload` 日志；存储失败/DB 失败 → 500（显式，不静默）。

**K. `backend/main.go`**：注册 5 个路由（位置见 §D-Design 4；员工两条与 `PickupOrder` 同组风格）。

**L. `backend/handlers/agreement_3428_test.go`（新增）**：`TestAgreement3428Upload` / `Idempotent` / `Review` / `Authz` / `Queue`（token 由 `t.Logf("#3428 NAME=VALUE")` 输出）；R4 内含「Router + `Static("/uploads", …)` 直取 404」「私有目录落在静态根外」「目录守卫 fail-closed」三断言。

**M. `backend/services/dual_storage_test.go` / `backend/handlers/media_oss_backfill_test.go`**：`fakeBackend` / `fakeMediaStorage` 补 `Read` 方法（接口扩展的编译面）。

**N. 移动端（weapp + H5）**：
- `frontend-mobile/src/pages/AgreementSign.jsx`（新，共享业务逻辑）：状态/驳回原因/提示文案、`data-testid` 控件、weapp `Taro.chooseImage({sourceType:['album','camera']})`（图像）+ `Taro.chooseMessageFile({extension:['pdf']})`（PDF）、H5 运行期隐式 `input[type=file]`（**不进 JSX**，不引入原生 HTML 标签）、`platform.uploadFile` 上传、上传成功切 `pending_review`、失败原样展示后端 `message`；**所有控件 Taro 组件（View/Text/Button）**。
- 薄壳/注册：`frontend-mobile/src/pages/agreement-sign/index.tsx`、`frontend-mobile/src/pages-weapp/agreement-sign/index.tsx`、`frontend-mobile/src/pages-weapp/agreement-sign/index.config.ts`、`frontend-mobile/src/app.config.ts`（`h5Pages` + `weappPages` 同批登记）。
- 订单详情入口：`frontend-mobile/src/pages/OrderDetail.jsx` 与 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` 各加「担保协议」卡片（状态徽标 / 后端 `message` / `rejected` 显示驳回原因 / 顾客「上传签字件」入口；员工无入口）。**不做**「下载协议」按钮（#3427 端点）。
- `frontend-mobile/scripts/page-smoke/agreement-sign-3428.test.jsx`（H5 render）+ `agreement-picker-3428.test.jsx`（weapp 分支：`vi.resetModules` + `window.__wxjs_environment`）。

**O. PC 审核端**：`frontend-pc/src/pages/admin/agreement/AgreementReview.jsx`（新：待审队列分页、预览签字件走鉴权 `fetchBlob`、通过、驳回原因必填、失败展示后端 `message`）、`frontend-pc/src/services/api.js`（`agreementApi.listPending/review/getOrderAgreement/downloadSigned`）、`frontend-pc/src/config/menuPermissions.js`（`AGREEMENT_REVIEW_PERMISSION={cusPermCodes:['order:update']}`）、`frontend-pc/src/App.jsx`（菜单 + 路由 + 面包屑）、`frontend-pc/tests/agreementReviewWiring-3428.test.mjs`。

**P. 文档**：见 §Core Update。

**Q. `scripts/verify-3428.sh`（新增）**：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3428`、末行 `verify_lib_finish 3428`；`r1`–`r12` 每模式只写自己的 artifact（先落 `tmp/` 再 `cp`，避免 tracked 截断造成 `dirty=true`）；重命令经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令，禁止包住整批）。各模式实现约定：
- `r1`–`r5`：`cd backend && go test ./handlers -run '^TestAgreement3428(Upload|Idempotent|Review|Authz|Queue)$' -count=1 -v`，从 `t.Logf("#3428 NAME=VALUE")` 抓 token；产物内**打印的命令行必须含 `-run`**（P20 反向校验要求）。
- `r6`/`r7`/`r8`：`cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/<file>`（vitest 已配 jsdom + `taro-shim` + `taro-stub` 别名），用例用 `render(`/`fireEvent`/`screen` 断言并 `process.stdout.write` 输出 token。
- `r9`：按 #2354 先例解析 Node 22（`ls -d "$HOME"/.nvm/versions/node/v22*/bin`），`npm run build:weapp` 经 `scripts/build-slice`（默认 1800s 切片）执行；随后 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计命中数；ESLint 只跑改动文件。**禁止**在无 node_modules 的 worktree 内重新 `npm ci`（worktree post-create 已软链 node_modules）。
- `r10`：`cd frontend-pc && node --test tests/agreementReviewWiring-3428.test.mjs` + 改动文件 ESLint；负例用 `tmp/` 副本注入「公开路径拼接」断言检测器能判红。
- `r11`：`sed -n '/^### 6.18 /,/^## 七/p' docs/spec/api/api.md > tmp/3428-api-section.md`，再 `bash scripts/api-endpoint-check.sh --check tmp/3428-api-section.md`，断言「未知 0 / 合计 5」。
- `r12`：备份 `backend/handlers/agreement.go` → `sed` 单点把重传写状态改为 `rejected`（断言替换数恰 1）→ `go test ./handlers -run '^TestAgreement3428Review$'` **必须失败** → `cp` 恢复并 `sha256sum` 与备份一致 → 再跑**必须通过**。

---

### 5. Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §6.17 之后直接进入「七、维保服务模块」；无担保协议任何口径 | 新增 `### 6.18 担保协议签署件与审核（#3428）`：状态机表（5 态 + `not_required` 派生）、5 个端点表（方法 + 路径 + 权限 + 说明）、签署件校验（magic-byte/≤10MB）、**私有存储口径**（不得经 `/uploads` 公开路径；读取只经鉴权端点）、错误码（40002/40003/40100/40300/40400）；显式注明模板管理与实例下载属 #3427、支付/发货门禁属 #3429；**#3427 的端点在本节只写反引号路径、不写 HTTP 方法**（否则本单 R11 的抽取块会把尚未注册的端点计为未知而判红） | 新端点与新业务码属 API 契约（`api.md:36` 码表义务），不登记则前端/调用方按旧契约处理 |
| `docs/spec/ui/ui.md` | §2.15 电子合同（:1525）与 §2.16 归还流程（:1543）之间无担保协议页面 | 新增 `### 2.15a 担保协议签署（顾客）`：路由 `/agreement-sign?order_id=…`（weapp `pages-weapp/agreement-sign/index`）、展示项（状态/驳回原因/提示）、控件矩阵（选择签字件=相册/拍照/PDF；提交签字件；未选文件置灰）、独立页面原则（#2217）；新增 `### 2.15b 担保协议审核（员工，PC）`：路由 `/agreement/reviews`、权限 `order:update`、队列字段、通过/驳回（原因必填）、预览走鉴权端点；订单详情补「担保协议卡片」角色 × 状态表（顾客有上传入口、员工无） | 核心 UI 文档缺页会让审核无法判定「控件是否应存在」，也是 weapp 可达性验收的规格依据 |
| `docs/cases/lease.md` | 差额档材料链只写「≥2 担保人 + 推荐信退役」，无签署件上传/审核步骤 | 在「差额档」段后新增 `#### 差额档担保协议（签署件上传与审核，#3428）`：上传（PDF/JPEG/PNG ≤10MB）→ `pending_review` → 员工通过/驳回 → 重传回 `pending_review`（幂等、旧原因归档）；明确模板下载与门禁属 #3427 / #3429 | 用例是客服与验收口径权威；缺步骤会让「为什么卡在待审核/如何重传」无据可查 |
| `docs/spec/features.md` | 「押金三态」条目只写「≥2 担保人」，无协议材料链 | 「资格」条目后补一行：协议材料链（模板 → 订单实例 → 担保人签字扫描件 → 员工审核），并注明上传/审核由本单承载、门禁另立 | 功能需求文档是产品口径源头，缺该链会导致下单/支付页面再次漏入口 |

---

### 6. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 上传成功路径与坏输入拒绝（类型/大小/无模板/非本人） | `backend/handlers/agreement.go`、`backend/services/agreement_storage.go`、`backend/handlers/agreement_3428_test.go` | `/api/orders/:id/agreement/signed`（POST） | 承租人 + 启用 `reduced` 模板；PDF/JPEG 正常；`.exe`、伪装扩展名、>10MiB、无模板、他人订单、匿名 | 后端（PG 测试库 + handler 直调） | PDF=200 且 `status=pending_review`；JPEG=200；`.exe`/伪装/超限=400+40003；无模板=400+40002；他人=404；匿名=401 | `bash scripts/verify-3428.sh r1` → `docs/evidence/3428/R1-upload.txt` |
| R2 重复上传幂等（同订单 2 次 → 1 条待审） | `backend/handlers/agreement.go`、`backend/handlers/agreement_3428_test.go` | 同一 POST 连续 2 次 | 首次 `pending_review` 后再传一次 | 后端（PG 测试库） | `order_agreements` 行数=1、`upload_count=2`、待审队列行数=1、`upload` 日志=2、`signed_sha256` 为第二次内容 | `bash scripts/verify-3428.sh r2` → `docs/evidence/3428/R2-idempotent.txt` |
| R3 审核状态机（通过/驳回/驳回必填原因/重传清空并归档原因） | `backend/handlers/agreement.go`、`backend/handlers/agreement_3428_test.go` | 审核 `/api/orders/:id/agreement/review`（POST） + 重传 | 通过 → `approved`；驳回无原因 → 400；驳回有原因 → `rejected`；重传 → `pending_review` 且 `reject_reason=''`、旧原因仍在 `reject` 日志；非 `pending_review` 审核 → 400 | 后端（PG 测试库） | 各态与 DB 真值一致；日志追加而不覆盖 | `bash scripts/verify-3428.sh r3` → `docs/evidence/3428/R3-review.txt` |
| R4 鉴权与私有存储（匿名/越权/公开路径不可达/目录守卫） | `backend/handlers/agreement.go`、`backend/services/agreement_storage.go`、`backend/services/oss_storage.go`、`backend/handlers/agreement_3428_test.go` | 同上三端点 + 静态路由探针 | 匿名、他人顾客、他租户员工、公开 `/uploads` 直取、`AGREEMENT_SIGNED_DIR` 指向静态根内 | 后端（PG 测试库 + gin Static 探针） | 匿名 API=401；他人/跨租户=404；**role claim 为空的顾客 token 读他人订单仍 404**；`/uploads/...` 直取=404；落盘目录在静态根之外；目录守卫=500 且无文件落公开路径；载荷无存储路径 | `bash scripts/verify-3428.sh r4` → `docs/evidence/3428/R4-authz-storage.txt` |
| R5 员工待审队列（租户隔离 + 字段完整） | `backend/handlers/agreement.go`、`backend/handlers/agreement_3428_test.go` | `/api/agreements/pending-review`（GET） | 本租户 1 条 `pending_review` + 他租户 1 条 | 后端（PG 测试库） | 仅本租户 1 条；字段含 `order_no/customer_name/instrument_sn/deposit_tier/upload_count/has_signed_file`；无存储路径；无 tenant=403 | `bash scripts/verify-3428.sh r5` → `docs/evidence/3428/R5-queue.txt` |
| R6 移动端签署页（H5 render：状态/驳回原因/控件/提交置灰 → 上传成功切待审） | `frontend-mobile/src/pages/AgreementSign.jsx`、`frontend-mobile/scripts/page-smoke/agreement-sign-3428.test.jsx` | H5 `/agreement-sign?order_id=…` | `not_uploaded` 与 `rejected`（含原因）两态 | H5（vitest + jsdom，`render(`/`fireEvent`/`screen`） | 状态标题与驳回原因可见；未选文件时提交按钮 disabled；上传成功后状态文案切「待审核」；错误原样展示后端 message | `bash scripts/verify-3428.sh r6` → `docs/evidence/3428/R6-mobile-h5.txt` |
| R7 weapp 取图路径（相册 + 拍照 + PDF）与上传调用 | `frontend-mobile/src/pages/AgreementSign.jsx`、`frontend-mobile/scripts/page-smoke/agreement-picker-3428.test.jsx` | weapp `pages-weapp/agreement-sign/index` | 点击图像入口 / PDF 入口 | weapp 渲染分支（vitest + jsdom，`render(`/`fireEvent`/`screen`） | `chooseImage` 被调用且 `sourceType` 同时含 `album` 与 `camera`；PDF 入口走 `chooseMessageFile(extension:['pdf'])`；上传走 `uploadFile` 且成功后状态 `pending_review` | `bash scripts/verify-3428.sh r7` → `docs/evidence/3428/R7-mobile-weapp.txt` |
| R8 订单详情入口（顾客有上传入口 / 员工无 / 驳回原因展示 / 无模板不渲染） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/agreement-sign-3428.test.jsx` | 订单详情（H5 + weapp 副本） | 顾客 `rejected`；员工 `pending_review`；`required=false` | H5 + weapp（`render(`/`fireEvent`/`screen`） | 卡片与状态徽标可见；顾客有上传入口、员工无；驳回原因可见；`required=false` 不渲染卡片 | `bash scripts/verify-3428.sh r8` → `docs/evidence/3428/R8-order-entry.txt` |
| R9 weapp 构建产物断言 + 移动端 ESLint（目标端控件不被原生标签替代） | `frontend-mobile/src/pages/AgreementSign.jsx`、`frontend-mobile/src/pages-weapp/agreement-sign/index.tsx` | `npm run build:weapp` 产物 + ESLint | 修后源码 | weapp 构建（Linux host） | `dist-weapp` 全部 `*.wxml`（除 `base.wxml`）原生 HTML 交互/媒体标签命中数=0；`pages-weapp/agreement-sign/index` 已注册；移动端改动文件 ESLint `no-undef`=0 | `bash scripts/verify-3428.sh r9` → `docs/evidence/3428/R9-weapp-build.txt` |
| R10 PC 审核页接线（通过/驳回原因必填/鉴权预览/菜单权限） | `frontend-pc/src/pages/admin/agreement/AgreementReview.jsx`、`frontend-pc/src/services/api.js`、`frontend-pc/src/config/menuPermissions.js`、`frontend-pc/tests/agreementReviewWiring-3428.test.mjs` | PC `/agreement/reviews` | 队列 1 条 `pending_review` | PC（node --test 接线断言 + ESLint） | 通过调用 `agreementApi.review(id,{decision:'approve'})`；空原因时**不**发请求并提示；驳回带 `reason`；预览走 `downloadSigned`（含 Authorization）且无公开拼接；菜单/路由权限均为 `order:update` | `bash scripts/verify-3428.sh r10` → `docs/evidence/3428/R10-pc-review.txt` |
| R11 文档契约（5 端点 / 状态机 / 4 码 / 两页 UI / 用例流程 / 新章节端点零未知） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md`、`docs/spec/features.md` | 文档静态断言 + 端点注册表核对 | 修后文档 | 文档（Linux host） | `api.md` 5 端点 + 状态机 + 4 码；`ui.md` 两节 + 卡片矩阵；`cases/lease.md` 上传/审核/重传步骤；`features.md` 材料链；对 §6.18 抽取块 `scripts/api-endpoint-check.sh --check` → 未知 0 且合计 5 | `bash scripts/verify-3428.sh r11` → `docs/evidence/3428/R11-docs.txt` |
| R12 断言可证伪（把重传状态分支改错 → 用例必红；恢复必绿） | `backend/handlers/agreement.go`、`backend/handlers/agreement_3428_test.go`、`scripts/verify-3428.sh` | 临时源码注错（`sed` 单点） | 备份 → 改重传写状态分支 → 跑 R3 用例 → 恢复 | 后端（PG 测试库） | 注错后 `TestAgreement3428Review` 失败（exit≠0）；恢复后 sha256 一致且用例通过 | `bash scripts/verify-3428.sh r12` → `docs/evidence/3428/R12-mutation.txt` |

---

### 7. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 上传路径 | `SetupTestDB` 每例 TRUNCATE；tenant T + 承租人 U（`iam_sub`）+ 乐器 X + 启用 `reduced` 模板；订单 O（`reserved`, `deposit_tier=reduced`）；multipart `file` 依次为 PDF、JPEG、`.exe`、伪装 PNG、11MiB、无模板单、他人订单、匿名 | `UploadSignedAgreement`（生产同函数，httptest 直调） | `docs/evidence/3428/R1-upload.txt` |
| R2 幂等 | 同 R1 的 O；连续两次上传不同字节的 JPEG | `UploadSignedAgreement` ×2 + `ListPendingAgreementReviews` | `docs/evidence/3428/R2-idempotent.txt` |
| R3 状态机 | O 上传后 `pending_review`；依次 approve / reject(空) / reject(原因) / 重传 / 非 pending 审核 | `ReviewAgreement` + `UploadSignedAgreement` | `docs/evidence/3428/R3-review.txt` |
| R4 鉴权与私有存储 | 同 R1 + 第二租户员工 + **role claim 为空的顾客 token（`ContextKeyRole` 不设置）** + `AGREEMENT_SIGNED_DIR` 指向静态根内的一次性用例；`gin.New()` 挂 `Static("/uploads", <uploads 目录>)` | `GetOrderAgreement` / `UploadSignedAgreement` / `GetSignedAgreement` + 静态路由探针 | `docs/evidence/3428/R4-authz-storage.txt` |
| R5 待审队列 | 本租户 1 条 + 他租户 1 条 `pending_review`；员工 JWT（`tid`=本租户）与无 `tid` 员工 | `ListPendingAgreementReviews` | `docs/evidence/3428/R5-queue.txt` |
| R6 签署页 H5 | `installFetchMock` + `/orders/:id/agreement` 返回 `not_uploaded`、`rejected`（`reject_reason`）+ 上传接口返回 `{code:20000,data:{status:'pending_review'}}` | `MemoryRouter` + `/agreement-sign?order_id=order-1` | `docs/evidence/3428/R6-mobile-h5.txt` |
| R7 weapp 取图 | `window.__wxjs_environment='miniprogram'` + `vi.resetModules()`；`Taro.chooseImage`/`chooseMessageFile`/`uploadFile` 以 spy 替换 | weapp 薄壳注册的同一 `AgreementSign` 组件 | `docs/evidence/3428/R7-mobile-weapp.txt` |
| R8 订单详情入口 | 订单详情 fetch mock：`required=true,status=rejected`（顾客）/`required=true,status=pending_review`（员工）/`required=false` | `OrderDetail`（H5 共享版 + weapp 副本） | `docs/evidence/3428/R8-order-entry.txt` |
| R9 weapp 产物 | `npm run build:weapp` 产物 `dist-weapp/**/*.wxml`；ESLint 仅改动文件 | 构建命令 + `grep -rlE` 探针 | `docs/evidence/3428/R9-weapp-build.txt` |
| R10 PC 审核 | `node --test` 读源码接线（`agreementApi` 调用参数、空原因短路、鉴权下载）+ 1 个注入负例（改为公开路径拼接必须判红） | `AgreementReview.jsx` 源码接线 | `docs/evidence/3428/R10-pc-review.txt` |
| R11 文档 | 修后四份文档 + `api-endpoint-check.sh` | 静态断言 + 注册表核对 | `docs/evidence/3428/R11-docs.txt` |
| R12 可证伪 | 备份 `agreement.go` → `sed` 单点改重传写 `rejected`（替换数断言=1）→ 跑 `-run '^TestAgreement3428Review$'` → 恢复（sha256 比对）→ 再跑 | 同一生产函数 + 定向用例 | `docs/evidence/3428/R12-mutation.txt` |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`
- title/section order：Verification Matrix → G0 Golden Acceptance → Evidence Contract → Artifact Provenance → Input Truth & Tool Preflight → Decision Lock → Out of Scope → Files → Workload
- row count：矩阵 12 行、合同 12 行（1:1，ID 恰为 `R1`..`R12`）
- derived values：`R1_OK`..`R12_OK` 均为 1；`R12_RED=1` 与 `R12_GREEN=1` 同时出现
- provenance：`commit` = 本单 fix commit；`dirty=false`（产物先落 `tmp/` 再 `cp`）
- negative：R11 必须出现 `R11_ENDPOINT_UNKNOWN=0` 且 `R11_ENDPOINT_SECTION_TOTAL=5`（只对 §6.18 抽取块，不对整份 api.md）；R1 必须出现 `R1_EXE=40003`、`R1_TOO_LARGE=40003`、`R1_NOT_OWNER=404`；R3 必须出现 `R3_REJECT_NO_REASON=40002`、`R3_REJECT_REASON_CLEARED=1`；R4 必须出现 `R4_PUBLIC_UPLOADS_PATH=404`、`R4_DIR_GUARD=1`；R12 必须出现红→绿两侧
- 禁止出现：`/uploads/media/agreements_signed` 形式公开直链（R4 `R4_PAYLOAD_NO_STORAGE_PATH=1`）

---

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3428/R1-upload.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R2-idempotent.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R3-review.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R4-authz-storage.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R5-queue.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R6-mobile-h5.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R7-mobile-weapp.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R8-order-entry.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R9-weapp-build.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R10-pc-review.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R11-docs.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3428/R12-mutation.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

---

### 9. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3428.sh r1` | `docs/evidence/3428/R1-upload.txt` | exit 0 且含 `R1_PDF=200` `R1_JPEG=200` `R1_STATUS=pending_review` `R1_EXE=40003` `R1_FAKE_EXT=40003` `R1_TOO_LARGE=40003` `R1_NO_TEMPLATE=40002` `R1_NOT_OWNER=404` `R1_ANON=401` `R1_OK=1` | 10 个 token 全为期望值且末行 `RESULT: PASS` | 去掉 magic-byte 判定改看扩展名 → `R1_FAKE_EXT` 取 200；去掉大小上限 → `R1_TOO_LARGE` 取 200；去掉模板判定 → `R1_NO_TEMPLATE` 取 200；去掉归属校验 → `R1_NOT_OWNER` 取 200 | dev |
| R2 | `bash scripts/verify-3428.sh r2` | `docs/evidence/3428/R2-idempotent.txt` | exit 0 且含 `R2_ROWS=1` `R2_UPLOAD_COUNT=2` `R2_QUEUE_ROWS=1` `R2_UPLOAD_LOGS=2` `R2_SHA_SECOND=1` `R2_OK=1` | 6 个 token 全为期望值且末行 `RESULT: PASS` | 每次上传插新行 → `R2_ROWS` 取 2、`R2_QUEUE_ROWS` 取 2；只更新状态不递增 → `R2_UPLOAD_COUNT` 取 1 | dev |
| R3 | `bash scripts/verify-3428.sh r3` | `docs/evidence/3428/R3-review.txt` | exit 0 且含 `R3_APPROVE=approved` `R3_REJECT_NO_REASON=40002` `R3_REJECT=rejected` `R3_REJECT_REASON_STORED=1` `R3_REUPLOAD_STATUS=pending_review` `R3_REJECT_REASON_CLEARED=1` `R3_REJECT_LOG_ARCHIVED=1` `R3_APPROVE_AFTER_REUPLOAD=approved` `R3_NON_PENDING=40002` `R3_OK=1` | 10 个 token 全为期望值且末行 `RESULT: PASS` | 重传不清 `reject_reason` → `R3_REJECT_REASON_CLEARED` 取 0；重传不回 `pending_review` → `R3_REUPLOAD_STATUS` 取 rejected；驳回允许空原因 → `R3_REJECT_NO_REASON` 取 200；非待审可审核 → `R3_NON_PENDING` 取 200 | dev |
| R4 | `bash scripts/verify-3428.sh r4` | `docs/evidence/3428/R4-authz-storage.txt` | exit 0 且含 `R4_API_ANON=401` `R4_SIGNED_ANON=401` `R4_OTHER_CUSTOMER=404` `R4_OTHER_TENANT_STAFF=404` `R4_EMPTY_ROLE_OTHER_ORDER=404` `R4_PUBLIC_UPLOADS_PATH=404` `R4_FILE_OUTSIDE_STATIC_ROOT=1` `R4_DIR_GUARD=1` `R4_PAYLOAD_NO_STORAGE_PATH=1` `R4_READ_AUTH_OK=200` `R4_OK=1` | 11 个 token 全为期望值且末行 `RESULT: PASS` | 签署件写回 `uploads/media` → `R4_PUBLIC_UPLOADS_PATH` 取 200；去掉归属校验 → `R4_OTHER_CUSTOMER` 取 200；按 `role=="USER"` 才加归属过滤 → `R4_EMPTY_ROLE_OTHER_ORDER` 取 200；去掉目录守卫 → `R4_DIR_GUARD` 取 0；载荷回填存储路径 → `R4_PAYLOAD_NO_STORAGE_PATH` 取 0 | dev |
| R5 | `bash scripts/verify-3428.sh r5` | `docs/evidence/3428/R5-queue.txt` | exit 0 且含 `R5_QUEUE_TOTAL=1` `R5_TENANT_ONLY=1` `R5_FIELDS=1` `R5_NO_STORAGE_PATH=1` `R5_NO_TENANT=403` `R5_NON_STAFF=403` `R5_OK=1` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 去掉 `tenant_id` 过滤 → `R5_TENANT_ONLY` 取 0 且 `R5_QUEUE_TOTAL` 取 2；队列回填存储路径 → `R5_NO_STORAGE_PATH` 取 0 | dev |
| R6 | `bash scripts/verify-3428.sh r6` | `docs/evidence/3428/R6-mobile-h5.txt` | exit 0 且含 `R6_RENDER=1` `R6_STATUS_SHOWN=1` `R6_REJECT_REASON_SHOWN=1` `R6_SUBMIT_DISABLED=1` `R6_UPLOAD_POST=1` `R6_PENDING_AFTER_UPLOAD=1` `R6_ERROR_FROM_BACKEND=1` `R6_OK=1` | 8 个 token 全为期望值且末行 `RESULT: PASS` | 去掉 `disabled` → `R6_SUBMIT_DISABLED` 取 0；把错误改成固定文案 → `R6_ERROR_FROM_BACKEND` 取 0；上传后不切状态 → `R6_PENDING_AFTER_UPLOAD` 取 0 | dev |
| R7 | `bash scripts/verify-3428.sh r7` | `docs/evidence/3428/R7-mobile-weapp.txt` | exit 0 且含 `R7_CHOOSE_IMAGE=1` `R7_ALBUM=1` `R7_CAMERA=1` `R7_PDF=1` `R7_UPLOAD_CALL=1` `R7_PENDING_AFTER_UPLOAD=1` `R7_OK=1` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 改回 `chooseMessageFile` 单一入口 → `R7_ALBUM`/`R7_CAMERA` 取 0；去掉 PDF 入口 → `R7_PDF` 取 0 | dev |
| R8 | `bash scripts/verify-3428.sh r8` | `docs/evidence/3428/R8-order-entry.txt` | exit 0 且含 `R8_CUSTOMER_ENTRY=1` `R8_STAFF_NO_ENTRY=1` `R8_REJECT_REASON_SHOWN=1` `R8_NO_CARD_WHEN_NOT_REQUIRED=1` `R8_WEAPP_ENTRY=1` `R8_OK=1` | 6 个 token 全为期望值且末行 `RESULT: PASS` | 员工也渲染上传入口 → `R8_STAFF_NO_ENTRY` 取 0；`required=false` 仍渲染卡片 → `R8_NO_CARD_WHEN_NOT_REQUIRED` 取 0 | dev |
| R9 | `bash scripts/verify-3428.sh r9` | `docs/evidence/3428/R9-weapp-build.txt` | exit 0 且含 `R9_BUILD_EXIT=0` `R9_NATIVE_TAGS=0` `R9_SIGN_ROUTE_REGISTERED=1` `R9_ESLINT_NOUNDEF=0` `R9_OK=1` | 5 个 token 全为期望值且末行 `RESULT: PASS` | 用原生 `<button>` 实现提交 → `R9_NATIVE_TAGS` >0；漏注册 weapp 路由 → `R9_SIGN_ROUTE_REGISTERED` 取 0 | dev |
| R10 | `bash scripts/verify-3428.sh r10` | `docs/evidence/3428/R10-pc-review.txt` | exit 0 且含 `R10_APPROVE_CALL=1` `R10_REJECT_REASON_REQUIRED=1` `R10_REJECT_CALL=1` `R10_SIGNED_PREVIEW_AUTH=1` `R10_MENU_PERMISSION=1` `R10_NEG_PUBLIC_PATH=1` `R10_ESLINT_ERRORS=0` `R10_OK=1` | 8 个 token 全为期望值且末行 `RESULT: PASS` | 空原因也发请求 → `R10_REJECT_REASON_REQUIRED` 取 0；预览改拼 `/uploads/...` → `R10_SIGNED_PREVIEW_AUTH` 取 0 且负例转红 | dev |
| R11 | `bash scripts/verify-3428.sh r11` | `docs/evidence/3428/R11-docs.txt` | exit 0 且含 `R11_API_ENDPOINTS=5` `R11_API_CODES=4` `R11_API_STATE_MACHINE=1` `R11_UI_SIGN=1` `R11_UI_REVIEW=1` `R11_CASES_FLOW=1` `R11_FEATURES_CHAIN=1` `R11_ENDPOINT_SECTION_TOTAL=5` `R11_ENDPOINT_UNKNOWN=0` `R11_OK=1` | 10 个 token 全为期望值且末行 `RESULT: PASS` | 少登记 1 个端点 → `R11_API_ENDPOINTS` 取 4；新章节引用未注册端点 → `R11_ENDPOINT_UNKNOWN` >0；把整份 api.md 当断言对象 → 存量 136 条未知端点导致 `R11_ENDPOINT_SECTION_TOTAL` 远离 5（口径错，判红）；用例缺重传步骤 → `R11_CASES_FLOW` 取 0 | dev |
| R12 | `bash scripts/verify-3428.sh r12` | `docs/evidence/3428/R12-mutation.txt` | exit 0 且含 `R12_MUTATION_APPLIED=1` `R12_RED=1` `R12_RESTORED=1` `R12_GREEN=1` `R12_OK=1` | 5 个 token 全为期望值且末行 `RESULT: PASS` | 注错后仍绿 → `R12_RED` 取 0（断言不可证伪）；恢复 sha256 不一致 → `R12_RESTORED` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R6 | render | vitest + jsdom：`render(`/`fireEvent`/`screen` 断言签署页控件与状态切换 |
| R7 | render | 同上，weapp 分支（`__wxjs_environment` + spy 断言取图来源） |
| R8 | render | 同上，订单详情卡片/入口按角色与状态渲染 |
| R9 | static | weapp 构建产物探针 + ESLint（非 UI 行为行；Architect 已确认该行不替代 R6/R7 的 render 证据） |

---

### 10. Input Truth & Tool Preflight

- **Source of truth**：Issue #3428 正文（5 条对抗性验收）+ #3164 已 abort 的 Accepted Plan Rev 3（D3/D5/D14 口径）+ #3429 Accepted Plan §3/D4（表列/状态词表/存量豁免）；实现蓝本 `origin/issue-3164` @ `76e6167a2`（Rev 3 fix `d8054bd4d`）。
- **差异核对**：#3164 实现把签署件写入 `uploads/media/`（公开静态根），与本单验收「公共 `/uploads` 路径不可达」冲突 → 按 §D-Design 2 改造存储层（事实 5/6）；weapp 旧文档写「`chooseMessageFile` 选图片」，与 Rev 3 修复后的 `chooseImage(album+camera)` 不一致 → 本单文档按代码为准（事实 14）。
- **端点核对**：既有端点 `<METHOD> /api/...` 用 `bash scripts/api-endpoint-check.sh --extract`（`TOTAL=485`）核对；本单新增端点按「方法 + 路径分离」书写（沿用 #3168 计划先例），实现后 R11 把新增 §6.18 抽成独立文件再 `--check`，断言「未知 0 / 合计 5」（整份 api.md 存在历史漂移，见事实 16）。
- **运行时前提**：移动端构建必须 Node 22（Taro v4 在 Node 24 下 `module is not defined`，AGENTS.md「Node.js 版本要求」）；worktree 由 `worktree-post-create.sh` 软链 node_modules，不重复安装；后端测试库由环境提供，不可达即非 0（禁 skip）。
- **工具盲区**：① jsdom 不能证明 weapp 真机渲染 → R7 证明「取图来源被真实调用」，R9 证明产物无原生标签，**真机相册/拍照** 属人工回执（见 D9）；② `grep` 只能证明文档字符串存在 → R11 之外全部验收行都由生产 handler/组件断言；③ `node --test` 是源码接线断言，不启动 PC 运行时 → PC 页真实点击由 R10 接线 + 后续人工走查覆盖（D9）；④ 测试库由环境提供（`POSTGRES_*`/`TUNELOOP_TEST_DB`），不可达时 `go test` 非 0（禁 skip）。
- **损坏输入拒绝规则**：`order_agreements.status` 未知值 → 按脏数据拒绝（审核 400、上传回 `pending_review` 覆盖）；`agreement_templates.enabled_at` 为空 → 视为「要求协议」（不静默豁免）；文件 magic-byte 非白名单 → 400/40003；`AGREEMENT_SIGNED_DIR` 落在静态根内 / OSS 无私有桶 → 存储构造 error（fail-closed，500）。
- **跨单提示**：分析期已在 #3427 留评论声明「三表 + models + 状态常量由 #3428 落地，#3427 只消费不重复 DDL」，避免迁移双写。#3429 的 `## Dependencies` 已含本单，其实质依赖（两表齐备）在本单合入后满足。

---

### 11. Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 表与状态常量由本单（#3428）唯一创建；#3427 只消费 `agreement_templates`/`order_agreements`，不得重复 DDL | architect | 已锁定：迁移用 `CREATE TABLE IF NOT EXISTS`，即使 #3427 先落地也幂等；分析期已在 #3427 留契约评论 | 若 #3427 已建同名表 → 本单按 §1 事实核对表逐列比对；列集合不一致 → `root_cause: plan_gap` 回 Architect，不得就地改名 |
| D2 状态机唯一写入口 = `backend/handlers/agreement.go`；上传/审核/重传均只经该文件写 `order_agreements.status` | architect | 已锁定：`order_id` 唯一索引 + 事务（状态 + 日志同事务） | 若发现第二写入口 → 视为缺陷（REJECT） |
| D3 签署件私有存储：本地 `AGREEMENT_SIGNED_DIR`（缺省 `./uploads_private`，静态根之外，含路径守卫）；OSS 走私有桶 `agreements_signed/`；无私有桶 → fail-closed | architect | 已锁定：nginx 直接 root 服务 `/uploads/`，Go 层 403 无法保护；`OSS_PRIVATE_BUCKET` 已在生产/预生产配置 | 若运维未设置持久目录 → 部署侧待办（D9），不得回落 `uploads/` |
| D4 「是否要求协议」采用 #3429 D4 存量豁免口径（`enabled_at` 为空 → 要求；`order.created_at >= enabled_at` → 要求；否则不要求），由本单 `AgreementRequirementFor` 唯一实现 | architect | 已锁定：#3429 计划 D4；两处不同实现会导致「页面要求签署、门禁却放行」 | #3429 若在其文件内重复同语义查询 → 两处必须逐值等价，差异视为缺陷 |
| D5 上传大小上限 10MiB、类型以 magic-byte 判定（PDF/JPEG/PNG）；页数不设服务端上限（无 PDF 解析依赖） | architect | 已锁定：Issue 要求「大小与页数上限在计划中定」 | 需要更强校验 → 另立（Out of Scope） |
| D6 驳回原因：`reject` 必填；重传清空 `reject_reason` 并把旧原因保留在 `agreement_review_logs`（append-only） | architect | 已锁定：Issue「旧驳回原因清空/归档」= 字段清空 + 日志归档两条同时满足 | 只清空不归档 → R3 `R3_REJECT_LOG_ARCHIVED` 取 0，判红 |
| D7 业务码只新增 `40002/40003/40100/40300/40400`（复用既有语义），**不新增** `40330`–`40333`（属 #3429） | architect | 已锁定：`git grep -n '4033[0-3]' backend frontend-pc/src frontend-mobile/src` 当前 0 命中 | 若 #3429 提前占用码位 → 本单不冲突（不引用） |
| D8 前端只做「上传状态 + 审核 + 入口」；「下载协议实例」按钮属 #3427，本单不实现、不调用该端点 | architect | 已锁定：本单若调用未合入端点会让入口在 3427 合入前失效 | 若 Owner 要求合并交付 → 另立/改由 #3427 携带 |
| D9 人工/部署侧项（不写成已完成、不阻塞 R1–R12）：① weapp 真机相册/拍照；② PC 页真实点击走查；③ 生产 `AGREEMENT_SIGNED_DIR` 指向持久目录（非 release 目录） | architect | 已锁定：review PASS 时经 `scripts/ops-followup.sh --comment` 挂到验收清单（`waitForConfirm`），不创建裸跟踪单 | 不得把这些写成矩阵 PASS |
| D10 证据生成两遍：`verify_lib_finish` 每次对账全部 12 行，首遍必有部分行 FAIL（预期）；以第二遍（产物齐备、树干净）为验收值；产物先落 `tmp/` 再 `cp` | architect | 已锁定：#3423 Rev 2 已证明直接重定向到 tracked 产物会造成 `dirty=true` | 若仍 `dirty=true` → 清理工作树后重生成，禁止接受 |
| D11 检查模块：selector 返回 `light-heavy`/`verification-matrix`/`plan-completeness`/`api-path-check`/`contract-check`；未选中模块按内联最小步骤执行并登记 `SKIP:CHECK_NOT_SELECTED`（见 §12 末行） | architect | 已锁定 | 已锁定，无阻塞 |
| D12 Workload = L（约 30 个实现/文档文件 + 12 条合同行 + 1 个证据 runner + 1 个迁移）；按 P1–P4 分阶段 gate 交付 | architect | 已锁定：三个交付面（后端 / 移动端 / PC+文档）不可压成一次提交 | 若评审要求拆分 → 回 Architect 按 P1 / P2+P3 / P4 拆单 |
| D13 R9 采用 `evidence_type: static`（Owner 豁免：weapp 构建产物探针 + ESLint 属构建产物断言，不替代 R6/R7 的 render 证据；UI 行为仍由 R6–R8 的 `render(`/`fireEvent`/`screen` 覆盖） | architect | 已锁定：该行无控件行为语义，只有产物结构断言 | 若评审要求 render 形态覆盖产物断言 → 回 Architect 改行（不得就地删断言） |
| D14 上传人 = **订单承租人**（担保人是离线签字的联系人、无登录账号，由承租人代为上传） | architect | 已锁定：Issue「顾客/担保人上传」按「承租人代传」落地；担保人有账号后再开共享上传另立 | 若产品要求担保人独立登录上传 → 另立 Issue（涉及账号体系） |

---

### 12. Out of Scope

- 模板上传/启用/停用/下载、订单实例 docx 生成与下载（`#3427`）：本单只回模板元信息，不实现生成端点。
- 未 `approved` 时禁止支付/发货、fail-closed、门禁码 `40330`–`40333` 与审计（`#3429`）：本单只提供共享判定函数。
- 协议门禁的支付页/发货页引导对话框（`#3429` 承载）。
- 存量已支付订单的协议补签/回填与通知：需产品口径，另立 Issue。
- 电子邮件/短信提醒（待审通知、驳回通知）：另立。
- 电子签（e签宝/法大大）接入：MVP 用扫描件，替换预留由 `order_agreements` 抽象承接。
- 签署件 OCR/真伪校验、 PDF 解析页数上限、病毒扫描：另立。
- OSS 私有桶之外的 CDN 签名 URL 下发（本单只服务端回字节）。
- 全量 `go test ./...` 回归：由 P5 baseline/批次 gate 承担（#2651），本单只做定向测试 + 编译冒烟。
- `payment_calculate` 协议状态回显字段：属支付页引导，另立。
- `docs/spec/api/api.md` 的**存量端点漂移**（整份文档 136 条未知，事实 16）：本单只保证新增 §6.18 的端点零未知；全局对齐另立 Issue。
- `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：四份文档已在 §5 Core Update 逐条列出修改点）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：本单只新增表，无「替代型迁移」；up/down 成对 + 工件登记由 C/B 覆盖）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：R6–R8 用 `render(`/`fireEvent` 断言，R9 用产物探针）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：R1/R4/R5 断言 400/401/404/500 显式返回，读取失败禁止空体 200）。

---

### 13. Files（变更文件清单）

- `backend/models/agreement.go`
- `backend/database/migrations/20261213001_order_agreements.up.sql`
- `backend/database/migrations/20261213001_order_agreements.down.sql`
- `backend/database/db.go`
- `backend/handlers/testfixtures/db.go`
- `backend/services/media_storage.go`
- `backend/services/oss_storage.go`
- `backend/services/dual_storage.go`
- `backend/services/dual_storage_test.go`
- `backend/services/agreement_storage.go`
- `backend/services/media_registry.go`
- `backend/services/media_cleanup.go`
- `backend/handlers/agreement.go`
- `backend/handlers/agreement_3428_test.go`
- `backend/handlers/media_oss_backfill_test.go`
- `backend/main.go`
- `frontend-mobile/src/pages/AgreementSign.jsx`
- `frontend-mobile/src/pages/agreement-sign/index.tsx`
- `frontend-mobile/src/pages-weapp/agreement-sign/index.tsx`
- `frontend-mobile/src/pages-weapp/agreement-sign/index.config.ts`
- `frontend-mobile/src/app.config.ts`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/agreement-sign-3428.test.jsx`
- `frontend-mobile/scripts/page-smoke/agreement-picker-3428.test.jsx`
- `frontend-pc/src/pages/admin/agreement/AgreementReview.jsx`
- `frontend-pc/src/services/api.js`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/tests/agreementReviewWiring-3428.test.mjs`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/lease.md`
- `docs/spec/features.md`
- `scripts/verify-3428.sh`
- `docs/evidence/3428/plan.md`
- `docs/evidence/3428/evidence.json`
- `docs/evidence/3428/pre-ready-3428.json`
- `docs/evidence/3428/R1-upload.txt`
- `docs/evidence/3428/R2-idempotent.txt`
- `docs/evidence/3428/R3-review.txt`
- `docs/evidence/3428/R4-authz-storage.txt`
- `docs/evidence/3428/R5-queue.txt`
- `docs/evidence/3428/R6-mobile-h5.txt`
- `docs/evidence/3428/R7-mobile-weapp.txt`
- `docs/evidence/3428/R8-order-entry.txt`
- `docs/evidence/3428/R9-weapp-build.txt`
- `docs/evidence/3428/R10-pc-review.txt`
- `docs/evidence/3428/R11-docs.txt`
- `docs/evidence/3428/R12-mutation.txt`

### Workload

- Size: L
- Basis: 3 张新表 + 1 个迁移（up/down）+ 2 个新后端文件 + 6 个既有后端文件（存储接口/GC/工件登记/夹具/路由）+ 1 个后端测试 + 3 个移动端页面/薄壳 + 1 个 app 注册 + 2 个订单详情副本 + 2 个 page-smoke + 1 个 PC 页面 + 3 个 PC 接线文件 + 1 个 PC 测试 + 4 份文档 + 1 个证据 runner + 12 条合同行；无外部依赖、无新权限位
- Confidence: medium（主要风险：私有存储改造需同时满足本地/OSS 两种模式；weapp 真机为人工回执；迁移工件登记漏项会让预生产 FATAL —— 已由 C/D + R11 断言前移）

## Dependencies

无

Model: DeepSeek V4.1 Flash 1017

