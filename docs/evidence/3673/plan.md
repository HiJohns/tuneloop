## Accepted Plan (Rev 1)

Issue: #3673 — [Enhancement][维修服务] 完成维修应强制拍照留痕（当前无照片可直接完成修理）
Checks-Index: v1

Tags: enhancement, code:go, code:js, frontend, ui, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:M,code:go,code:js,frontend,ui" --files "backend/handlers/repair_service.go,backend/handlers/repair_service_complete_3673_test.go,backend/handlers/repair_service_test.go,backend/handlers/repair_service_receive_2116_test.go,backend/handlers/repair_service_adjust_3622_test.go,backend/handlers/repair_service_adjust_split_3662_test.go,frontend-mobile/src/components/TechRepairSections.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-complete-photo-3673.test.jsx,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/repair-service.md,scripts/verify-3673.sh,scripts/verify-3673-pc.mjs" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `enum-validation.md` / `import-removal.md`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:M` / `frontend` 为流程/规模/宽泛标签（登记于 Decision Lock D8）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、API 路径、迁移、前端诊断等由本文只读核对与 R1–R5 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`、`npm`、`vitest`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md` §7.15.11、`docs/spec/ui/ui.md` §3.25、`docs/spec/features.md`、`docs/cases/repair-service.md`（RS-06/RS-07/RS-API）、`docs/cases/h5-weapp-differences.md`。现状冲突：`docs/spec/api/api.md` §7.15.11 写的是旧占位路径 旧占位端点 done-repair 且未定义完成照片必填；`docs/spec/ui/ui.md` §3.25 的维修师工作台/详情「完成修理」未要求拍照；`docs/cases/repair-service.md` RS-07 未定义维修留痕照片。Issue 正文无 `## Core Update` / `## 核心修改`，按 `[Core Update Required]` 处理：先修订核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`）与 `docs/cases/repair-service.md`，再实现代码；`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 无需新增条目（H5/weapp 共用同一 `.jsx` 与 `ImageUploader`，无新增可接受差异）；`README.md` 无相关描述。

## 0. 现状与根因（只读核对，baseline `origin/develop` `1bda2defa`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | `Complete` 不接收请求体：直接更新状态 `repairing → done_repair`，再写时间线 `repair_completed`（comment「师傅完成修理」），不写 photos；不做任何照片校验 | `backend/handlers/repair_service.go:1735-1771` | Issue 直接现象：无照片可完成维修；预生产 `FB5B31` `repair_completed` 记录 `photos=[]` |
| F2 | 收货环节 RS-06 已强制照片：`Receive` 绑定 `{photos []string}`，`len==0 → 40002 请先拍照留档`，`len>9 → 40002 收货照片最多 9 张`，落 `receive_photos` 列；时间线 `received_by_tech`/`received_by_staff` 当前不写照片（照片在 `repair_requests.receive_photos`） | `backend/handlers/repair_service.go:1291-1361`；测试 `backend/handlers/repair_service_receive_2116_test.go:46-197` | 本单复用同一上传/校验/存储管线口径（`/upload` 返回 `file_key`，1–9 张） |
| F3 | `repair_request_records` 已有 `photos jsonb default '[]'` 列，模型 `RepairRequestRecord.Photos string`；详情 `Get` 把时间线记录整体 JSON 序列化返回（`photos` 字段随记录返回，历史行默认 `[]`） | `backend/models/models.go:747-755`；`backend/handlers/repair_service.go:762-785`；迁移无需新增（表/列已存在） | 无需新迁移/新表；只需在 `repair_completed` 记录写入照片 JSON 并在前端解析展示 |
| F4 | 现有时间线写入 `appendRepairServiceTimeline(db, repairID, operatorID, recordType, comment)` 不接收 photos、失败仅记日志；`Complete` 状态更新与时间线写入不在同一事务，写入失败会留下「done_repair 但无留痕记录」 | `backend/handlers/repair_service.go:328-343,1758-1763` | 本单新增带照片的原子写入（状态 + `repair_completed` 记录同事务），失败返回 50000 回滚 |
| F5 | 工作台 `TechRepairSections` repairing 卡片只有「完成修理」按钮直接 `submitComplete(id)`，无拍照控件、无照片校验、POST 无 body；`submitReceive` 的 `ImageUploader` 用法在 shipping 卡片已存在（但 `submitReceive` 仅允许小程序端上传，本单完工需 H5+weapp 均可用） | `frontend-mobile/src/components/TechRepairSections.jsx:132-213,285-336`；`frontend-mobile/src/components/ImageUploader.jsx:1-117` | 需在 repairing 卡片加入共享 `ImageUploader` + 上传 + POST `{photos}`；H5 与 weapp 分支都要工作（`platform.uploadFile` 在 H5 返回 fetch Response，在 weapp 返回 `{data:string}`） |
| F6 | 详情 `RepairServiceDetail` 员工「可执行操作」卡 `repairing` 仅有「完成修理」按钮 `doComplete`，POST 无 body 无照片；时间线「进度记录」只渲染注释/操作者/时间，不渲染记录 `photos`（`receive_photos` 另有独立「收货存档照」卡） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:193-204,1021-1039,1043-1062` | 需加照片上传（共享 `ImageUploader`、≥1 张）、POST `{photos}`，并在时间线展示记录照片（`parsePhotos`+`photoSrc`，历史 `[]` 可读不崩溃） |
| F7 | PC 维修管理服务单详情 Modal 时间线只渲染 `[时间]类型 — comment`，不解析/展示 `t.photos`；评价照片已有渲染（直接用 `src={p}`，未兼容裸 `file_key`） | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:350-380`（时间线）、`:389-403`（评价照片） | 需在时间线渲染照片（`photos` 字符串/数组均兼容，裸 key 映射 `/uploads/media/<key>`，历史 `[]` 不崩溃）；PC 端无 vitest，用现有 esbuild + headless Chromium 脚本模式做真实 DOM 渲染证据 |
| F8 | 既有成功路径测试全部以 `nil` body 调 `POST /api/repair-services/:id/complete` 并期望 20000（#1942/#2116/#3622/#3662 等多处）；状态/权限负例（409/404）也以 nil body 调用，但应在状态/权限检查后才校验照片以保持 409/404 语义 | `backend/handlers/repair_service_test.go:245,302,365,561,610,686,829`（成功）；`:392,402`（409/404 负例）；`repair_service_receive_2116_test.go:155,305`（成功），`:138`（409 负例）；`repair_service_adjust_3622_test.go:176,212,255`；`repair_service_adjust_split_3662_test.go:203,234,293,350` | 语义变更：成功路径断言必须翻转（附带 `{photos:[...]}`）；409/404 负例断言保持不变。见「被翻转的既有断言」 |
| F9 | 仪表器旧维修流程 `POST /api/repair/:id/complete`（`repair.go:68-119`）已有「至少一条含照片记录」校验（#1875）；本单只针对维修服务单 `repair_requests.type='service'` 的 `POST /api/repair-services/:id/complete`，不改 legacy 流程 | `backend/handlers/repair.go:68-119`；`backend/handlers/repair_complete_1875_test.go` | 范围边界写入 Out of Scope |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 点击「完成维修/完成修理」时没有拍照入口，也没有强制照片校验，直接进入 `done_repair` | 后端 `Complete` 绑定 `{photos []string}`，在角色/租户/状态校验后强制 `len(photos) >= 1` 且 `<= 9`（空/缺失/`[]` → 40002「请先拍照留档」，超限 → 40002「维修照片最多 9 张」），失败不改状态不写时间线；移动端工作台 `TechRepairSections` repairing 卡片与详情 `RepairServiceDetail` 员工 repairing 操作卡均渲染共享 `ImageUploader`（H5/weapp 共用），未选照片按钮禁用且提交函数兜底 `dialog.alert('请先拍照留档')`，成功才上传并 POST `{photos}` |
| 2. 后端 `POST /api/repair-services/:id/complete` 不接收也不校验照片，只更新时间线 | 同 1：新增请求体校验；防绕过直接调接口返回 40002 且 `status` 保持 `repairing`、无新增 `repair_completed` 记录（R1 负例 token 锁定） |
| 3. 完成成功后照片写入 `repair_completed` 时间线记录 | `repair_request_records.record_type='repair_completed'` 写入 `photos` JSON 数组（上传返回的 `file_key` 列表），与状态更新在同一 DB 事务；写入失败回滚返回 50000；`Get` 已返回 timeline 记录，R1 断言 DB 与 GET 响应均含照片；通知与响应字段不变 |
| 4. 照片在服务单详情/PC 维修管理详情可见 | 移动端 `RepairServiceDetail` 进度记录逐条解析 `entry.photos`（兼容字符串 JSON/数组/空）并用 `photoSrc` 渲染缩略图可预览；PC `MerchantRepairList` 服务单详情 Modal 时间线渲染每条记录照片（裸 key → `/uploads/media/<key>`，`http(s)`/根路径原样）；历史无照片记录不渲染图片块但保留时间线文字 |
| 5. 历史无照片记录保持可读，不因新增必填而回退展示 | 后端 `repair_request_records.photos` 列已有默认 `'[]'`，不迁移历史数据；前端解析空/缺失/`[]` 返回空数组、不崩溃；R1/R2/R3 分别有 `COMPLETE_LEGACY_NO_PHOTO_READABLE`/`LEGACY_TIMELINE_EMPTY_PHOTOS_OK`/`PC_DETAIL_LEGACY_EMPTY_PHOTOS_OK` 断言 |
| 6. H5 与 weapp 共用同一套拍照/上传控件，未选择照片时禁用或提示明确中文错误 | 两端共用 `ImageUploader`（Taro 组件；H5 的 `<input type=file>` 在 `!env.isMiniProgram` 分支内，weapp 走 `Taro.chooseImage`）；上传调用 `platform.uploadFile` 并按 `env.isMiniProgram` 解析响应（H5 `await resp.json()`，weapp `JSON.parse(resp.data)`）；按钮禁用 + 提交兜底中文提示；R2 验证 H5 DOM 交互，R4 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针（计数 0） |

## Core Update（[Core Update Required]，先文档后代码）

1. `docs/spec/api/api.md` §7.15.11 完成修理（维修师）：
   - 接口路径由旧占位 旧占位端点 done-repair 修正为实际注册的 `POST /api/repair-services/:id/complete`（`backend/main.go:703`；`bash scripts/api-endpoint-check.sh --extract` 可复现）；
   - 请求：`{photos: string[]}`，**必填且 ≥1 张、≤9 张**（上传走 `POST /api/upload` 返回 `file_key` 列表，与收货同口径）；
   - 说明/错误：无 body 或 `photos` 缺失/空 → `40002 请先拍照留档`；`>9` → `40002 维修照片最多 9 张`；非法 JSON → `40002`（`bindmsg` 中文消息）；非 `repairing` → `40900 当前状态无法完成维修`；无权限/跨商户 → `40300`/`40400`（既有语义）；
   - 副作用：状态 `repairing → done_repair` 与 `repair_request_records(record_type='repair_completed', comment='师傅完成修理', photos=[...])` 同事务写入；响应保持 `{id, status}`；历史无照片记录（`photos=[]`/缺省）继续可读。
2. `docs/spec/ui/ui.md` §3.25 维修服务页组（weapp + PC 后台）：在维修师工作台条目与 `#2297` 详情条目/PC 后台条目补充：`repairing`「完成修理」强制先拍照留档（共享 `ImageUploader`，至少 1 张、最多 9 张；未选择时提交按钮禁用/点击提示「请先拍照留档」）；成功后时间线「完成修理」展示照片，服务单详情 `RepairServiceDetail` 进度记录与 PC `MerchantRepairList` 服务单详情 Modal 时间线均展示照片；历史无照片记录保持可读；H5/weapp 共享同一 `.jsx`。
3. `docs/cases/repair-service.md` RS-07 完成修理 + RS-API 表：补「完成修理必须拍照留档（≥1 张，最多 9 张，走 `/api/upload` 取 `file_key`；直接调接口无照片返回 40002 且状态不变），照片写入 `repair_completed` 时间线记录并在服务单详情/PC 维修管理详情可见；历史无照片记录保持可读」；RS-API 表 `POST /api/repair-services/:id/complete` 行补请求 `{photos[]}` 必填 ≥1 与校验。

## 被翻转的既有断言（语义变更）

> 权威：`target_semantics` = 本 Issue（完成修理必须上传 ≥1 张照片，后端拒绝无照片请求）。`historical_baseline` = 旧测试以 nil body 成功完成。所有**成功路径** complete 调用必须改为携带 `{"photos": ["<file_key>"]}`；**状态/权限负例**（409/404/403）因校验顺序设计为「角色/租户/状态先于照片」而保持不变。

| 文件:行（baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/repair_service_test.go:245,302,365,561,610,686,829` | `POST /api/repair-services/:id/complete` 以 `nil` body 返回 `20000` 成功并进入 `done_repair` | 改传 `gin.H{"photos": []string{"done.jpg"}}` 才返回 `20000`；另由新测试断言无照片返回 `40002` 且状态不变 | Issue 要求后端 photos 必填 ≥1；成功路径旧请求违反新契约 |
| `backend/handlers/repair_service_test.go:392,402` | 未支付/非 repairing 时 `complete`（nil body）返回 `40900`；跨租户返回 `40400` | 保持不变（状态/租户检查先于照片校验，`40900`/`40400` 语义不翻转） | 保持既有状态/隔离负例；无照片拒绝在 repairing 上由新测试覆盖 |
| `backend/handlers/repair_service_receive_2116_test.go:155` | `TestComplete2116_FromRepairing` 以 `nil` body 返回 `20000` | 改传 `gin.H{"photos": []string{"done.jpg"}}` 返回 `20000`，并断言 `repair_completed` 时间线含照片 | 同 Issue 必填照片；顺带覆盖时间线留痕 |
| `backend/handlers/repair_service_receive_2116_test.go:138` | `TestComplete2116_ShippingDirectBlocked` 以 `nil` body 返回 `40900` | 保持不变 | 状态守卫先于照片校验 |
| `backend/handlers/repair_service_receive_2116_test.go:305` | `TestDispatch2122_ShortfallNotification` 内 `complete` 以 `nil` body 成功（不检查响应体） | 改传 `gin.H{"photos": []string{"done.jpg"}}` | 成功路径旧请求违反新契约 |
| `backend/handlers/repair_service_adjust_3622_test.go:176,212,255` | 三处 `complete` 以 `nil` body 返回 `20000` | 三处改传 `gin.H{"photos": []string{"done.jpg"}}` | 成功路径旧请求违反新契约 |
| `backend/handlers/repair_service_adjust_split_3662_test.go:203,234,293,350` | 四处 `complete` 以 `nil` body 返回 `20000` | 四处改传 `gin.H{"photos": []string{"done.jpg"}}` | 成功路径旧请求违反新契约 |

## 1. 实现设计（实现前锁定）

### 1.1 后端（`backend/handlers/repair_service.go`）

- 新增时间线带照片写入 helper（保留既有 `appendRepairServiceTimeline` 签名给其他 15+ 调用点，行为不变；其内部委托）：
  ```go
  // 返回 error 供事务调用方感知失败；photos 为 nil 时写 "[]"（避免 jsonb 空串非法）
  func appendRepairServiceTimelineWithPhotos(db *gorm.DB, repairID, operatorID, recordType, comment string, photos []string) error
  ```
  - 构造 `repair_request_records`（`ID uuid.New().String()`、`RepairRequestID`、`WorkerID=operatorID`、`RecordType`、`Comment`、`Photos=string(marshal(photos或空数组))`、`CreatedAt=time.Now()`）并 `db.Create(...).Error` 返回错误；
  - 既有 `appendRepairServiceTimeline` 调 `appendRepairServiceTimelineWithPhotos(..., nil)`，失败保持 `log.Printf("[RepairService.Timeline] write failed ...")` 不阻断（既有行为）。
- `Complete`（`POST /api/repair-services/:id/complete`）改造：
  1. 保持既有顺序：`isRepairStaffRole` 403 → `loadRepairService` 404 → `repairServiceStaffAllowed` 403 → `rr.Status != RepairReqStatusRepairing` 409 `当前状态无法完成维修`（这样既有 403/404/409 负例与文案不翻转）。
  2. 绑定并校验请求体：
     ```go
     var body struct { Photos []string `json:"photos"` }
     if err := c.ShouldBindJSON(&body); err != nil && !errors.Is(err, io.EOF) {
         c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
         return
     }
     if len(body.Photos) == 0 {
         c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先拍照留档"})
         return
     }
     if len(body.Photos) > 9 {
         c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "维修照片最多 9 张"})
         return
     }
     ```
     （空 body/EOF 与 `{"photos":[]}` 均落到 `请先拍照留档`；导入 `errors`、`io`；不得删除 `encoding/json` 等既有 import——见 import-removal 检查。）
  3. 事务写入（状态更新 + `repair_completed` 时间线带照片）：
     ```go
     uid := middleware.GetUserID(ctx)
     err := db.Transaction(func(tx *gorm.DB) error {
         if err := tx.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
             Updates(map[string]interface{}{"status": models.RepairReqStatusDoneRepair, "updated_at": time.Now()}).Error; err != nil {
             return err
         }
         return appendRepairServiceTimelineWithPhotos(tx, rr.ID, uid, "repair_completed", "师傅完成修理", body.Photos)
     })
     if err != nil {
         c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "完成维修失败"})
         return
     }
     ```
     失败事务回滚（状态仍 `repairing`、无半条时间线），返回 50000。
  4. 通知与响应不变：`services.Notify(... "维修完成" ...)`、`c.JSON(200, {code:20000, data:{id, status: done_repair}})`。
  5. `Get` 时间线逻辑无需改（`models.RepairRequestRecord` 序列化自带 `photos`，历史行 `[]`/缺失不报错）。

### 1.2 移动端共享工作台（`frontend-mobile/src/components/TechRepairSections.jsx`，H5 + weapp）

- 新增 state `completeFiles`（待完工照片，File/临时路径数组）与 `expanded` 新 mode `${id}:complete`（沿用现有 `toggle(id, mode)` 模式；切换时 `setCompleteFiles([])`）。
- `renderWorkCard` 的 `rr.status === 'repairing'`：
  - 行按钮改为切换拍照面板：`label: isCompleteOpen ? '收起' : '完成修理（拍照留档）'`，`onClick: () => toggle(rr.id, 'complete')`（secondary 样式，不再直接 `submitComplete`）；
  - 展开面板（`isCompleteOpen`）内渲染：
    - 文案 `完成修理拍照（可拍多张，至少 1 张后统一提交）`；
    - `<ImageUploader maxImages={9} onChange={(files) => setCompleteFiles(files)} />`（跨端组件；H5 隐藏 input + weapp Taro.chooseImage 已内建）；
    - 提交按钮 `disabled={submitting || completeFiles.length === 0}`，样式不透明度随禁用态，文案 `{submitting ? '处理中...' : `提交完工（${completeFiles.length} 张）`}`，点击 `submitComplete(rr.id)`；
  - 既有的「发起加价/收起加价」面板继续保留（两个 mode 互斥，切换时清理对应 state）。
- `submitComplete(id)` 改造（H5/weapp 共用，不沿用 `submitReceive` 的「仅小程序」限制）：
  1. `if (completeFiles.length === 0) { dialog.alert('请先拍照留档'); return }`（兜底明确中文错误）；
  2. 逐张上传：`const resp = await uploadFileApi(`${baseUrl}/upload`, f)`；`const r = env.isMiniProgram ? JSON.parse(resp.data || '{}') : await resp.json()`；`resolveUploadError(resp, r)` → 抛错；`r.code !== 20000 || !r.data?.file_key` → 抛错（`r.message || '上传失败'`）；收集 `keys.push(r.data.file_key)`；
  3. `POST /api/repair-services/:id/complete`，`headers: {'Content-Type':'application/json'}`，`body: JSON.stringify({ photos: keys })`；
  4. 成功：`dialog.alert('已完工，等待网点发回')`，清空 `completeFiles`、`setExpanded('')`、`fetchLists()`；失败 `dialog.alert(resolveErrorMessage(result))`；异常 `dialog.alert(resolveErrorMessage(e))`；`finally setSubmitting(false)`。
- 不改 shipping 收货面板与 `submitReceive` 既有行为（本单聚焦完工留痕）；不改 `RepairServiceQuoteForm`/`RepairServiceAdjustForm`。

### 1.3 移动端服务单详情（`frontend-mobile/src/pages/RepairServiceDetail.jsx`，H5 + weapp）

- 新增 state `completeFiles`（`useState([])`）。
- `doComplete` 改造：
  1. `if (completeFiles.length === 0) { dialog.alert('请先拍照留档'); return }`；
  2. 复用既有 `uploadOne(file)`（内部已按 `env.isMiniProgram` 解析 `uploadFileApi` 响应并返回 `file_key`）逐张上传收集 `keys`；
  3. `POST /api/repair-services/:id/complete` body `JSON.stringify({ photos: keys })`；
  4. 成功 `dialog.alert('已完工，等待网点发回')`、清空 `completeFiles`、`loadDetail()`；失败/异常保持中文 `resolveErrorMessage` 提示；`finally setActBusy(false)`。
- 员工「可执行操作」卡 `rr.status === 'repairing'` 分支：
  - 现有「完成修理」按钮上方增加文案 `完成修理拍照（至少 1 张后提交）` 与 `<ImageUploader maxImages={9} onChange={(files) => setCompleteFiles(files)} />`；
  - 按钮 `disabled={actBusy || completeFiles.length === 0}`，样式含禁用 opacity；文案保持 `{actBusy ? '处理中...' : `完成修理（${completeFiles.length} 张）`}`（含「完成修理」）；
  - 「发起加价」面板保持不变。
- 进度记录（时间线）展示照片：
  - import `parsePhotos` 与既有 `photoSrc`；
  - 每条 `entry` 解析 `const entryPhotos = parsePhotos(typeof entry.photos === 'string' ? entry.photos : JSON.stringify(entry.photos || []))`；
  - `entryPhotos.length > 0` 时渲染缩略图行（Taro `Image` 64×64，`mode="aspectFill"`，`src={photoSrc(p)}`，点击 `Taro.previewImage` 多图预览）；`entryPhotos.length === 0`（含历史 `photos: "[]"`/缺失）不渲染图片块、保留原有操作者/时间/comment；
  - 收货存档照 `receive_photos` 卡片保持不动。
- 仅使用 Taro 组件（`View/Text/Image/Button/Input/Textarea`）与共享 `ImageUploader`，不新增原生 HTML 交互/媒体标签。

### 1.4 PC 维修管理详情（`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`）

- 文件内新增纯 helper：
  ```js
  function parseTimelinePhotos(raw) {
    let arr = raw
    if (typeof raw === 'string') { try { arr = JSON.parse(raw || '[]') } catch { arr = [] } }
    if (!Array.isArray(arr)) return []
    return arr.filter(p => typeof p === 'string' && p)
  }
  function resolvePhotoUrl(p) {
    if (!p) return ''
    if (/^https?:\/\//.test(p) || p.startsWith('data:')) return p
    return p.startsWith('/') ? p : `/uploads/media/${p}`
  }
  ```
- 服务单详情 Modal 的「状态时间线」`items` 渲染：每条 `t` 在现有 `[时间] 类型 — comment` 下方追加照片行（仅当 `parseTimelinePhotos(t.photos).length > 0`）：
  ```jsx
  <div key={t.id}>
    ...existing label/comment...
    {parseTimelinePhotos(t.photos).length > 0 && (
      <Image.PreviewGroup>
        <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', marginTop: 4 }}>
          {parseTimelinePhotos(t.photos).map((p, i) => (
            <Image key={i} src={resolvePhotoUrl(p)} width={64} height={64} style={{ objectFit: 'cover', borderRadius: 6 }} />
          ))}
        </div>
      </Image.PreviewGroup>
    )}
  </div>
  ```
- 历史记录 `t.photos === '[]'` / `undefined` / `null` / 非 JSON 字符串 → helper 返回 `[]`，仅显示文字不崩溃；不修改评价照片现有逻辑（不在本单范围）。

### 1.5 测试与证据

- 新增 `backend/handlers/repair_service_complete_3673_test.go`（复用 `setupRepairServiceFixture` / `svcPost` / `svcPay` / `svcReceive2116`；遵守夹具契约：`testfixtures` 统一句柄，无自建连接/DDL；辅助函数 `setup3673RepairingOrder` 建单至 repairing 并返回 id/customer/staff）：
  - `TestComplete3673_RequiresPhotos`：对 repairing 服务单以 staff 身份依次请求：
    - 无 body（`nil`）→ HTTP 400 + `code=40002`，message 含 `请先拍照留档`；输出 `COMPLETE_NO_BODY_REJECTED=1`；
    - `{"photos": []}` → `40002` 含 `请先拍照留档`；输出 `COMPLETE_EMPTY_PHOTOS_REJECTED=1`；
    - `{"photos": [10 个 key]}` → `40002` 含 `维修照片最多 9 张`；输出 `COMPLETE_TOO_MANY_PHOTOS_REJECTED=1`；
    - 每次拒绝后重新查 DB：`status == repairing` 且 `repair_request_records` 中无 `record_type='repair_completed'` 新记录；输出 `COMPLETE_STATUS_UNCHANGED_ON_REJECT=1`（同时作为防绕过直接调接口负例）。
  - `TestComplete3673_PersistsPhotosAndLegacyReadable`：
    - `POST /api/repair-services/:id/complete` 带 `{"photos":["done_a.jpg","done_b.jpg"]}` → `20000`、`data.status == done_repair`；DB `status == done_repair`；查 `repair_completed` 记录 `photos` JSON 反序列化恰为 `["done_a.jpg","done_b.jpg"]`；输出 `COMPLETE_TIMELINE_PHOTOS_PERSISTED=1`；
    - 用顾客上下文 `GET /api/user/repair-services/:id` → `20000`，响应 `timeline` 中 `repair_completed` 条目 `photos` 含 `done_a.jpg`、`done_b.jpg`；输出 `COMPLETE_GET_TIMELINE_PHOTOS=1`；
    - 另建一条 repairing 单直接插入历史形态 `repair_request_records`（`record_type='repair_completed'`, `comment='师傅完成修理'`, `photos='[]'`）并调 `GET` → `20000`，该时间线条目仍返回且 `photos` 为 `[]`/空可解析；输出 `COMPLETE_LEGACY_NO_PHOTO_READABLE=1`。
  - `TestComplete3673_ExistingGuardsPreserved`（或复用既有测试）：非 repairing 状态（shipping）即使无照片仍返回 `40900`；其他租户/非员工保持 `40300/40400`；确认既有负例语义不翻转（不新增状态断言冲突）。
- 翻转既有成功 complete 调用（见「被翻转的既有断言」），可在 `repair_service_test.go` 新增 helper `svcCompleteWithPhotos(t, f, actor, id)` 内部 `svcPost(..., "/repair-services/"+id+"/complete", gin.H{"photos": []string{"done.jpg"}})` 供同包测试复用（或逐处 `gin.H{"photos": []string{"done.jpg"}}`）。
- 新增 `frontend-mobile/scripts/page-smoke/repair-service-complete-photo-3673.test.jsx`（vitest + jsdom + `@testing-library/react`，真实 `render(` + `fireEvent` + `waitFor` + `screen`，`process.stdout.write` 输出 token；stub `globalThis.fetch` 与 `platform.uploadFile` 或多段 mock）：
  - 夹具：工作台 repairing 列表行 `{id:'r-3673', repair_code:'R3673A', status:'repairing', quote_repair_cents:20000, quote_logistics_cents:5000, user_name:'顾客甲', created_at:'2026-12-20T10:00:00Z'}`；服务详情 repairing 员工视角夹具（`repair` 含同状态 + timeline 含 `{record_type:'repair_completed', comment:'师傅完成修理', photos:'["done_a.jpg"]', created_at:...}`）；员工 token 用 `makeToken()`（`utils/role.js::isStaffRole` 为 true）。
  - 用例 1（工作台拍照门禁）：渲染 `<TechRepairSections />` → 等待卡片；断言初始「提交完工」不可用/未直接发 POST（点击行按钮展开面板后查不到已选照片，点击提交无 `/complete` POST）；通过 H5 隐藏 `input[type=file]` `fireEvent.change(..., {target:{files:[new File(['x'],'done.jpg',{type:'image/jpeg'})]}})` 选择 1 张后按钮变为 `提交完工（1 张）` 且可点；点击后断言先调用上传（`/api/upload` 或 uploadFile mock 返回 `file_key:'done_key_1'`），再发 `POST /api/repair-services/:id/complete` 且 body 解析 `{photos:['done_key_1']}`；成功弹窗「已完工，等待网点发回」；输出 `WORKBENCH_COMPLETE_REQUIRES_PHOTO=1`、`WORKBENCH_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1`。
  - 用例 2（详情页拍照门禁）：渲染 `<RepairServiceDetail />`（员工 token，`MemoryRouter /repair-service-detail?order_id=r-3673`，stub `GET /api/user/repair-services/:id` 返回 repairing 详情）；断言「完成修理」按钮初始禁用/点击不 POST；选择 1 张图片后启用；点击后 `uploadOne`（stub `uploadFileApi` 或 fetch `/api/upload` 返回 `{code:20000,data:{file_key:'detail_key_1'}}`）→ `POST /api/repair-services/:id/complete` body `{photos:['detail_key_1']}`；输出 `DETAIL_COMPLETE_REQUIRES_PHOTO=1`、`DETAIL_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1`。
  - 用例 3（时间线照片展示 + 历史空照片可读）：详情 timeline 同时含带 `photos:'["done_a.jpg"]'` 的 `repair_completed` 条目与历史 `photos:'[]'` 的 `repair_completed` 条目，以及 `comment:'师傅完成修理'`；断言 DOM 中存在 `img` 且 `src` 包含 `/uploads/media/done_a.jpg`（经 `photoSrc` 补 origin），历史条目文案仍在且未抛错；输出 `DETAIL_TIMELINE_PHOTOS_VISIBLE=1`、`LEGACY_TIMELINE_EMPTY_PHOTOS_OK=1`。
  - 负例（可证伪）：同文件内联 `NaiveOldSubmitComplete`（复刻修复前「不发 `/upload`、直接 complete 端点 POST 无 body」），在相同断言下被检出 body 缺少 `photos`/无上传调用（判红逻辑输出 `NEGATIVE_NO_PHOTO_NOT_SUBMITTED=1` 仅当新实现确实满足「无照片不发 POST」；若实现回退，用例 1/2 的 `queryByText`/POST 捕获断言失败，vitest 非 0）。
  - `afterEach` 执行 `cleanup()` + `vi.unstubAllGlobals()` + `vi.restoreAllMocks()`。
- 新增 `scripts/verify-3673-pc.mjs`（复用 `scripts/verify-3656-ui.mjs` 的 esbuild 打包 `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx` + headless Chromium `--dump-dom`/页面探针模式；Node 22；Chromium 缺失返回 exit 2 判 FAIL 不 SKIP）：
  - 驱动真实组件：localStorage 写入商户管理员权限态；`window.fetch` stub `GET /api/admin/repair-services` 返回一条服务单 `{id:'pc-3673', repair_code:'S3673', status:'done_repair', ...}` 与 `GET /api/user/repair-services/:id` 返回详情 `{repair:{id:'pc-3673', repair_code:'S3673', status:'done_repair', ...}, logistics_fees:[], timeline:[{id:'t1', record_type:'repair_completed', comment:'师傅完成修理', photos:'["pc_done.jpg"]', created_at:'2026-12-20T10:00:00Z'}, {id:'t2', record_type:'repair_completed', comment:'历史无照片记录', photos:'[]', created_at:'2026-12-19T10:00:00Z'}], payments:{made_cents:0, pending_shortfall_cents:0, refund_cents:0}}`；
  - 点击「服务单」Tab → 点击行「详情」打开 Modal → 断言 Modal 内存在 `img[src*="/uploads/media/pc_done.jpg"]`、含「完成修理」与「历史无照片记录」文字、页面无 runtime error；
  - 输出 `PC_DETAIL_TIMELINE_PHOTOS_VISIBLE=1`、`PC_DETAIL_LEGACY_EMPTY_PHOTOS_OK=1`、`PC_DETAIL_EMPTY_NO_IMG=1`（对只返回 `photos:'[]'` 的详情加载，`/uploads/media/` 图片数量为 0 且不报错）、`PC_RENDER_FATAL=0`。
- 新增 `scripts/verify-3673.sh`（结构复用 `scripts/verify-3661.sh` / `scripts/verify-3622.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3673`；末行 `verify_lib_finish 3673`；`verify_lib_dirty` 排除 `docs/evidence/3673` 与 `tmp`；支持 `r1`..`r5`、`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3673/R*.txt`；基础设施缺失 exit 2 不得 PASS；`r1` 导出测试用 PG 默认 `POSTGRES_HOST=127.0.0.1`/`POSTGRES_PORT=15433`/`POSTGRES_USER=tuneloop_user`/`POSTGRES_PASSWORD=trust` 与仓库 verify 脚本一致）：
  - `r1`：`cd backend && go build ./...`（token `BACKEND_BUILD_EXIT`）＋ `go test ./handlers -run 'TestComplete3673|TestRepairService_|TestComplete2116|TestReceive2116|TestStart2116|TestDispatch2122|TestAdjust3622|TestRepairService3622|TestRepairService3662' -v -count=1` 收集/校验 R1 token 写 `docs/evidence/3673/R1-backend-complete-photos.txt`；负例：无照片请求被放行/状态改变/时间线无照片/GET 缺照片/历史 `[]` 读取失败或编译/测试非 0 → 对应 token 0 或置失败行。
  - `r2`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-complete-photo-3673.test.jsx` 收集/校验 R2 token 写 `docs/evidence/3673/R2-mobile-complete-photo-render.txt`。
  - `r3`：Node 22 `node scripts/verify-3673-pc.mjs` 收集/校验 R3 token + 输出 JSON 写 `docs/evidence/3673/R3-pc-detail-timeline-photos.txt`。
  - `r4`：Node 22：移动端 `eslint --no-ignore -f json src/components/TechRepairSections.jsx src/pages/RepairServiceDetail.jsx`（`no-undef` 计数）、定向 vitest 回归（新 3673 + `repair-service-detail-3657.test.jsx` + `repair-service-detail-3661.test.jsx` + `repair-service-adjust-3622.test.jsx` + `repair-service-adjust-split-3662.test.jsx` + `repair-visibility-3656.test.jsx`）、fresh `npm run build:h5`、fresh `npm run build:weapp`、wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数必须 0；PC 端 `eslint --no-ignore -f json src/pages/admin/repair/MerchantRepairList.jsx`（`no-undef` 计数）+ fresh `npm run build`；写 `docs/evidence/3673/R4-regression-builds.txt`。
  - `r5`：文档静态断言（`grep -q`/`! grep`）：`docs/spec/api/api.md` §7.15.11 含 `POST /api/repair-services/:id/complete`、`photos`、`请先拍照留档`、不再含 旧占位端点 done-repair；`docs/spec/ui/ui.md` §3.25 含完成修理拍照留档/时间线照片/PC 详情说明；`docs/cases/repair-service.md` RS-07 含照片必填与时间线/PC 可见/历史可读；校验失败 token 0/FAIL；写 `docs/evidence/3673/R5-docs-sync.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3673/plan.md`（与本计划评论一致）、`docs/evidence/3673/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `enum-validation.md` / `import-removal.md`）与 `docs/evidence/3673/pre-ready-3673.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端完成修理强制照片 ≥1 且 ≤9，无照片/空/超限返回 40002 且状态不变、无时间线；成功时状态 `done_repair` 与 `repair_completed` 时间线照片（key JSON）同事务落库，GET 详情时间线返回照片；历史 `photos=[]` 记录仍可读；既有 403/404/409 语义不变 | `backend/handlers/repair_service.go`、`backend/handlers/repair_service_complete_3673_test.go`、`backend/handlers/repair_service_test.go`、`backend/handlers/repair_service_receive_2116_test.go`、`backend/handlers/repair_service_adjust_3622_test.go`、`backend/handlers/repair_service_adjust_split_3662_test.go` | `bash scripts/verify-3673.sh r1`（`cd backend && go build ./...` + 定向 `go test ./handlers -run 'TestComplete3673|TestRepairService_|TestComplete2116|TestReceive2116|TestStart2116|TestDispatch2122|TestAdjust3622|TestRepairService3622|TestRepairService3662' -v -count=1`） | repairing 服务单（staff/tech 上下文）；请求：无 body、`{photos:[]}`、`{photos:[10 项]}`、`{photos:["done_a.jpg","done_b.jpg"]}`；另建含历史 `repair_completed` `photos='[]'` 记录的单 | Go 后端（PostgreSQL 测试库） | 无 body/空/超限 → HTTP 400 `code=40002` 中文消息（`请先拍照留档` / `维修照片最多 9 张`），DB 状态仍 `repairing` 且无 `repair_completed` 记录；合法 2 张 → `20000`、`status=done_repair`、DB 记录 `photos` JSON 恰为 2 个 key；GET 时间线返回该记录含照片 key；历史 `photos=[]` 记录 GET 正常 200 且可解析为空；既有 shipping 409 / 跨租户 404 不变；`go build ./...` 通过 | `bash scripts/verify-3673.sh r1` → `docs/evidence/3673/R1-backend-complete-photos.txt` |
| R2 移动端 H5/weapp 共用工作台与详情：`repairing`「完成修理」新增共享 `ImageUploader`（≥1 张、最多 9 张），未选择时按钮禁用且不 POST，选择后先 `/upload` 再 POST `complete {photos:[file_key]}`；服务单详情时间线渲染记录照片（历史 `[]` 可读不崩溃） | `frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-complete-photo-3673.test.jsx` | `bash scripts/verify-3673.sh r2`（vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 渲染 `TechRepairSections` 与 `RepairServiceDetail`，stub fetch/upload） | 工作台 repairing 列表单；详情 repairing 员工视角 + timeline 含照片与历史空照片记录；员工 token `makeToken()` | 移动端 H5 + weapp 共享 `.jsx`（jsdom 渲染；同一组件供两端） | 工作台：初始无照片时「提交完工」不可用/点击不产生 `/complete` POST；选择 1 张图片后出现 `提交完工（1 张）`，点击先上传拿到 `done_key_1`，再 POST `/api/repair-services/:id/complete` body `{photos:["done_key_1"]}`，弹「已完工，等待网点发回」；详情：初始「完成修理」禁用/不 POST，选择后上传 `detail_key_1` 并 POST `{photos:["detail_key_1"]}`；详情时间线含带 `photos:'["done_a.jpg"]'` 的条目时 DOM 出现 `img[src*="/uploads/media/done_a.jpg"]` 且历史 `photos:'[]'` 条目文案仍显示；Naive 无照片提交负例不满足断言 | `bash scripts/verify-3673.sh r2` → `docs/evidence/3673/R2-mobile-complete-photo-render.txt` |
| R3 PC 维修管理服务单详情 Modal 时间线展示记录照片（裸 key → `/uploads/media/<key>`），历史 `photos:[]`/缺失保持只读可读且不渲染图片 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3673-pc.mjs` | `bash scripts/verify-3673.sh r3`（Node 22 esbuild 打包真实 `MerchantRepairList.jsx` + headless Chromium 打开 Modal 断言 DOM） | 商户管理员权限态；服务单详情 timeline 含带 `photos:'["pc_done.jpg"]'` 的 `repair_completed` 记录与 `photos:'[]'` 历史记录；另一次加载仅含 `photos:'[]'` 的详情 | PC 浏览器（Chromium DOM 渲染） | Modal 内存在 `img[src*="/uploads/media/pc_done.jpg"]`；展示「完成修理」与「历史无照片记录」文字；仅历史空照片的详情加载不出现 `/uploads/media/` 图片且无 runtime error；`PC_RENDER_FATAL=0` | `bash scripts/verify-3673.sh r3` → `docs/evidence/3673/R3-pc-detail-timeline-photos.txt` |
| R4 回归与双端构建：移动端 ESLint（变更源文件 `no-undef=0`）+ 定向 vitest 回归（新测试 + 3657 角色门控 + 3661 返回入口 + 3622/3662 加价 + 3656 可见性）+ fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针；PC ESLint + fresh `build` | `frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-complete-photo-3673.test.jsx` | `bash scripts/verify-3673.sh r4`（Node 22：移动端/PC eslint JSON 统计 `no-undef`；移动端定向 vitest；`npm run build:h5`、`npm run build:weapp`、`npm run build`；wxml grep 计数） | fix commit 后干净工作树；Node 22；frontend-mobile/frontend-pc 依赖可用 | mobile H5 + weapp + PC 构建产物 | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`PC_ESLINT_EXIT=0`、`PC_ESLINT_UNDEF=0`、`PC_BUILD_EXIT=0`；负例：任一非 0、`no-undef>0`、wxml 非 `base.wxml` 含原生 HTML 标签即 FAIL | `bash scripts/verify-3673.sh r4` → `docs/evidence/3673/R4-regression-builds.txt` |
| R5 核心文档同步（先文档后代码）：`docs/spec/api/api.md` §7.15.11 修正完成接口路径并定义 `photos` 必填 1–9 与 40002/40900/timeline/legacy；`docs/spec/ui/ui.md` §3.25 补完成修理拍照与时间线/PC 展示；`docs/cases/repair-service.md` RS-07/RS-API 补照片留痕与历史可读 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md` | `bash scripts/verify-3673.sh r5`（`grep -q`/`! grep` 静态契约断言） | fix commit 后文档工作树 | 文档（仓库文本） | api.md §7.15.11 含 `POST /api/repair-services/:id/complete`、`photos`、`请先拍照留档`、`最多 9 张`，不再含旧 旧占位端点 done-repair；ui.md §3.25 含完成修理拍照留档、时间线照片、PC 时间线；repair-service.md RS-07 含 ≥1 张、时间线/PC 可见、历史无照片可读；`DOCS_CHECK_EXIT=0` | `bash scripts/verify-3673.sh r5` → `docs/evidence/3673/R5-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | 后端 `go build ./...` + 定向 handler 测试真实 DB 事务/契约断言 + 可证伪负例 |
| R2 | render | 移动端 vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 断言控件可用性、上传/提交请求体、时间线照片 DOM + 负例 |
| R3 | render | PC Chromium 真实渲染 `MerchantRepairList` 详情 Modal 断言时间线照片 DOM 与历史空照片可读 + 负例 |
| R4 | command+render | 定向 vitest `render(` 回归 + 移动端/PC ESLint + 双端 fresh 构建 + wxml 原生 HTML 探针 |
| R5 | command | 文档静态契约断言（路径/照片必填/UI/案例同步，旧路径不得出现） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 修复型服务单（`repairing`，预付/收货完成）；请求体：无 body、`{photos:[]}`、`{photos:[k1..k10]}`、`{photos:["done_a.jpg","done_b.jpg"]}`；另建历史 `repair_request_records(record_type='repair_completed', photos='[]')` 的单；staff/tech 上下文 | `POST /api/repair-services/:id/complete`（`RepairServiceHandler.Complete`）与 `GET /api/user/repair-services/:id`（`repairServiceHandler.Get`）；runner `bash scripts/verify-3673.sh r1` | `docs/evidence/3673/R1-backend-complete-photos.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `COMPLETE_NO_BODY_REJECTED=1` `COMPLETE_EMPTY_PHOTOS_REJECTED=1` `COMPLETE_TOO_MANY_PHOTOS_REJECTED=1` `COMPLETE_STATUS_UNCHANGED_ON_REJECT=1` `COMPLETE_TIMELINE_PHOTOS_PERSISTED=1` `COMPLETE_GET_TIMELINE_PHOTOS=1` `COMPLETE_LEGACY_NO_PHOTO_READABLE=1` | 无照片/空照片/超 9 张被接受；拒绝后状态变 `done_repair` 或写入 `repair_completed`；成功完成但时间线无 photos 或 key 缺失；GET 时间线无 photos；历史 `[]` 记录导致 400/500；既有 409/404 语义被照片校验先拦截翻转；任一构建/测试非 0 |
| R2 | `TechRepairSections` repairing 列表夹具 + `RepairServiceDetail` repairing 员工详情夹具（timeline 同时含 `repair_completed photos:'["done_a.jpg"]'` 与历史 `photos:'[]'`）；员工 token；H5 `input[type=file]` 选 1 张 File；stub `/api/upload` 返回 `file_key`；Naive 旧无照片提交负例 | `render(` `TechRepairSections`（`MyRepairs` 工作台内联同源组件）与 `RepairServiceDetail`（`MemoryRouter /repair-service-detail?order_id=r-3673`）；runner `bash scripts/verify-3673.sh r2` | `docs/evidence/3673/R2-mobile-complete-photo-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`COMPLETE_RENDER_TEST_EXIT=0` `WORKBENCH_COMPLETE_REQUIRES_PHOTO=1` `WORKBENCH_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1` `DETAIL_COMPLETE_REQUIRES_PHOTO=1` `DETAIL_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1` `DETAIL_TIMELINE_PHOTOS_VISIBLE=1` `LEGACY_TIMELINE_EMPTY_PHOTOS_OK=1` `NEGATIVE_NO_PHOTO_NOT_SUBMITTED=1` | 无照片时按钮可点且发 `/complete`；POST body 缺 `photos` 或为空；未先 `/upload` 即提交；详情时间线不渲染照片或历史 `[]` 导致渲染异常；Naive 无照片提交被断言放过；vitest 非 0 |
| R3 | 商户管理员权限 localStorage；服务单列表行 `pc-3673`；详情 timeline 含 `repair_completed photos:'["pc_done.jpg"]'` 与 `photos:'[]'` 历史记录；另一场景详情仅含 `photos:'[]'` | 真实 `MerchantRepairList`（esbuild 打包在 Chromium 中打开 `/repair/requests?tab=service` → 点「详情」Modal）；runner `bash scripts/verify-3673.sh r3` | `docs/evidence/3673/R3-pc-detail-timeline-photos.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_DETAIL_RENDER_EXIT=0` `PC_DETAIL_TIMELINE_PHOTOS_VISIBLE=1` `PC_DETAIL_LEGACY_EMPTY_PHOTOS_OK=1` `PC_DETAIL_EMPTY_NO_IMG=1` `PC_RENDER_FATAL=0` | Modal 未渲染 `img` 或 src 缺 `/uploads/media/pc_done.jpg`；历史 `photos:'[]'` 导致渲染崩溃/白屏；仅历史空照片详情出现照片 img；Chromium 缺失当 SKIP；任一 token 不符 |
| R4 | fix commit 后干净工作树；Node 22；变更源文件（移动端 2 + PC 1）；定向回归 6 个移动端测试；fresh `dist-h5`/`dist-weapp`/`frontend-pc/dist` | `bash scripts/verify-3673.sh r4`（Node 22 ESLint JSON + 定向 vitest `render(` 回归 + `npm run build:h5` + `npm run build:weapp` + `npm run build` + wxml 探针） | `docs/evidence/3673/R4-regression-builds.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 任一 ESLint/vitest/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke`/全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 |
| R5 | fix commit 后文档文本；`docs/spec/api/api.md` §7.15.11、`docs/spec/ui/ui.md` §3.25、`docs/cases/repair-service.md` RS-07/RS-API | `bash scripts/verify-3673.sh r5`（grep 静态契约断言） | `docs/evidence/3673/R5-docs-sync.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_COMPLETE_PATH=1` `DOC_API_COMPLETE_PHOTOS_REQUIRED=1` `DOC_UI_COMPLETE_PHOTOS=1` `DOC_CASE_RS07_PHOTOS=1` `DOCS_CHECK_EXIT=0` | api.md 仍含旧 旧占位端点 done-repair 或缺少 `photos` 必填/40002 文案；ui.md 缺少完成修理拍照/时间线/PC 说明；repair-service.md RS-07 缺少照片必填或历史可读；任一 token 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3673`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 9 个 token；R2 8 个 token；R3 5 个 token；R4 9 个 token；R5 5 个 token）。
- ID set：R1 tokens = `BACKEND_BUILD_EXIT`、`BACKEND_TESTS_EXIT`、`COMPLETE_NO_BODY_REJECTED`、`COMPLETE_EMPTY_PHOTOS_REJECTED`、`COMPLETE_TOO_MANY_PHOTOS_REJECTED`、`COMPLETE_STATUS_UNCHANGED_ON_REJECT`、`COMPLETE_TIMELINE_PHOTOS_PERSISTED`、`COMPLETE_GET_TIMELINE_PHOTOS`、`COMPLETE_LEGACY_NO_PHOTO_READABLE`；R2 tokens = `COMPLETE_RENDER_TEST_EXIT`、`WORKBENCH_COMPLETE_REQUIRES_PHOTO`、`WORKBENCH_COMPLETE_UPLOADS_AND_POSTS_PHOTOS`、`DETAIL_COMPLETE_REQUIRES_PHOTO`、`DETAIL_COMPLETE_UPLOADS_AND_POSTS_PHOTOS`、`DETAIL_TIMELINE_PHOTOS_VISIBLE`、`LEGACY_TIMELINE_EMPTY_PHOTOS_OK`、`NEGATIVE_NO_PHOTO_NOT_SUBMITTED`；R3 tokens = `PC_DETAIL_RENDER_EXIT`、`PC_DETAIL_TIMELINE_PHOTOS_VISIBLE`、`PC_DETAIL_LEGACY_EMPTY_PHOTOS_OK`、`PC_DETAIL_EMPTY_NO_IMG`、`PC_RENDER_FATAL`；R4 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`、`PC_ESLINT_EXIT`、`PC_ESLINT_UNDEF`、`PC_BUILD_EXIT`；R5 tokens = `DOC_API_COMPLETE_PATH`、`DOC_API_COMPLETE_PHOTOS_REQUIRED`、`DOC_UI_COMPLETE_PHOTOS`、`DOC_CASE_RS07_PHOTOS`、`DOCS_CHECK_EXIT`。
- language：用户/接口中文文案逐字断言「请先拍照留档」「维修照片最多 9 张」「维修照片最多 9 张」「师傅完成修理」「已完工，等待网点发回」「完成修理拍照（可拍多张，至少 1 张后统一提交）」「完成修理拍照（至少 1 张后提交）」「提交完工（1 张）」。
- derived values：时间线 `photos` JSON 解析后恰为 `["done_a.jpg","done_b.jpg"]`（R1）与 `["done_key_1"]`/`["detail_key_1"]`（R2）；PC 图片 src 为 `/uploads/media/pc_done.jpg`（R3）；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`PC_RENDER_FATAL=0`。
- title/section order：R2 时间线同时含照片条目与历史空照片条目；R3 历史空照片详情不渲染 `/uploads/media/` 图片为成对正负断言。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3673` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `enum-validation.md` / `import-removal.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3673.sh r1` | `docs/evidence/3673/R1-backend-complete-photos.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `COMPLETE_NO_BODY_REJECTED=1` `COMPLETE_EMPTY_PHOTOS_REJECTED=1` `COMPLETE_TOO_MANY_PHOTOS_REJECTED=1` `COMPLETE_STATUS_UNCHANGED_ON_REJECT=1` `COMPLETE_TIMELINE_PHOTOS_PERSISTED=1` `COMPLETE_GET_TIMELINE_PHOTOS=1` `COMPLETE_LEGACY_NO_PHOTO_READABLE=1` | 同左 | 无照片/空/超 9 张被接受；拒绝后状态翻转或写入时间线；成功完成无时间线照片或 GET 不返回照片；历史 `[]` 记录读取报错；既有 409/404 语义翻转；编译/测试非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3673.sh r2` | `docs/evidence/3673/R2-mobile-complete-photo-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`COMPLETE_RENDER_TEST_EXIT=0` `WORKBENCH_COMPLETE_REQUIRES_PHOTO=1` `WORKBENCH_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1` `DETAIL_COMPLETE_REQUIRES_PHOTO=1` `DETAIL_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1` `DETAIL_TIMELINE_PHOTOS_VISIBLE=1` `LEGACY_TIMELINE_EMPTY_PHOTOS_OK=1` `NEGATIVE_NO_PHOTO_NOT_SUBMITTED=1` | 同左 | 无照片可提交或直接发 `/complete`；POST body 缺 `photos`；未上传即提交；时间线不显示照片或历史空照片崩溃；Naive 负例不红；vitest 非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3673.sh r3` | `docs/evidence/3673/R3-pc-detail-timeline-photos.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_DETAIL_RENDER_EXIT=0` `PC_DETAIL_TIMELINE_PHOTOS_VISIBLE=1` `PC_DETAIL_LEGACY_EMPTY_PHOTOS_OK=1` `PC_DETAIL_EMPTY_NO_IMG=1` `PC_RENDER_FATAL=0` | 同左 | Modal 不显示 `img` 或 src 错误；历史 `[]` 崩溃；空照片详情出现图片；Chromium 缺失当 SKIP；任一 token 不符 | dev |
| R4 | `bash scripts/verify-3673.sh r4` | `docs/evidence/3673/R4-regression-builds.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 同左 | 任一 ESLint/vitest/构建非 0；`no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke`/全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 | dev |
| R5 | `bash scripts/verify-3673.sh r5` | `docs/evidence/3673/R5-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_COMPLETE_PATH=1` `DOC_API_COMPLETE_PHOTOS_REQUIRED=1` `DOC_UI_COMPLETE_PHOTOS=1` `DOC_CASE_RS07_PHOTOS=1` `DOCS_CHECK_EXIT=0` | 同左 | api.md 保留旧 `/done-repair` 或缺 photos/40002；ui.md/repair-service.md 缺完成拍照或历史可读说明；任一 token 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3673/R1-backend-complete-photos.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3673/R2-mobile-complete-photo-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3673/R3-pc-detail-timeline-photos.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3673/R4-regression-builds.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3673/R5-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3673 正文与 Owner 2026-12-20 预生产复测 `FB5B31`；② 后端完成端点 = `backend/main.go:703`（`POST /api/repair-services/:id/complete`），实现 `backend/handlers/repair_service.go:1735-1771`（现状无 body/无校验），收货对照 `:1291-1361`；③ 时间线模型 = `backend/models/models.go:747-755`（`photos jsonb default '[]'` 已存在，无迁移）；④ 详情读取 = `backend/handlers/repair_service.go:762-785`（timeline 序列化返回）；⑤ 上传契约 = `backend/main.go:759` `POST /api/upload`（`userOptionalAuth`），返回 `{code:20000,data:{url,file_key}}`；前端 `frontend-mobile/src/platform/browser.js:97-113`（FormData fetch）与 `index.weapp.js:85-120`（`Taro.uploadFile`）；⑥ 共享控件 = `frontend-mobile/src/components/ImageUploader.jsx:1-117`（Taro 组件；H5 hidden input 在 `!env.isMiniProgram` 内）+ `frontend-mobile/src/utils/media.js:11-31`（`parsePhotos`/`photoSrc`）；⑦ 工作台/详情 = `frontend-mobile/src/components/TechRepairSections.jsx:132-213,285-336`、`frontend-mobile/src/pages/RepairServiceDetail.jsx:193-204,1021-1039,1043-1062`；⑧ PC 详情 = `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:350-403`；⑨ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`，PC 渲染模式 = `scripts/verify-3656-ui.mjs`（esbuild + Chromium）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- backend/handlers/repair_service.go frontend-mobile/src/components/TechRepairSections.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`；`git grep -n 'Complete\|repair_completed\|submitComplete\|doComplete' origin/develop -- backend/handlers/repair_service.go frontend-mobile/src/components/TechRepairSections.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx`；若同区域已被他人改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/api/api.md` §7.15.11 旧路径 `/done-repair` 与注册表不一致且缺照片契约（本单 R5 修正）；`docs/spec/ui/ui.md` §3.25 缺完成修理拍照与时间线/PC 照片说明（本单补）；`docs/cases/repair-service.md` RS-07/RS-API 缺照片留痕（本单补）；`docs/spec/features.md` 未覆盖该细节，无需改；`docs/cases/h5-weapp-differences.md` 无新增差异（同一 `.jsx` 与同一 `ImageUploader`，两端等价）。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改端点，仅完善 `complete` 请求体契约与前端调用）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/repair-services/:id/complete` | `backend/main.go:703`；`repairServiceHandler.Complete` | 维修师/员工完成修理；本单强制 `{photos:string[]}` 1–9 张并写 `repair_completed` 时间线 |
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`repairServiceHandler.Get` | 详情/时间线读取（返回 `timeline[].photos`，历史 `[]` 可读） |
| `POST /api/upload` | `backend/main.go:759`；`handlers.HandleUpload` | 完成修理照片上传（返回 `file_key` 作为 `photos` 元素） |
| `POST /api/repair-services/:id/receive` | `backend/main.go:701`；`repairServiceHandler.Receive` | 对照既有 RS-06 收货拍照口径（不改） |
| `GET /api/admin/repair-services` | `backend/main.go:494`；`repairServiceHandler.ListMerchantRepairServices` | PC 服务单列表（本单不改，仅详情 Modal 时间线展示照片） |
| `POST /api/repair-services/:id/start` | `backend/main.go:702`；`repairServiceHandler.Start` | 既有 `pending_repair → repairing` 前置（不改，测试夹具使用） |
| `POST /api/repair-services/:id/dispatch` | `backend/main.go:704`；`repairServiceHandler.Dispatch` | 既有 `done_repair → closed` 后续（不改，回归测试使用） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3673/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划与 Issue body 的端点引用均可在注册表命中（旧 `/done-repair` 仅作为文档旧值引用，不在本计划端点表中作为有效端点）。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`/`npm`/`vitest`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行真实微信原生渲染；R2 真实 `render(`/`fireEvent` 验证共享 JSX DOM 可见性与请求体，R4 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实真机/H5 浏览器与预生产复测归 accept 后人工验收清单（部署侧项，不在本单运行）。
- **数据初始化/执行顺序**：先更新核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`）与 `docs/cases/repair-service.md` → 改后端 `repair_service.go` → 新增/翻转后端测试 → 改移动端 `TechRepairSections.jsx` / `RepairServiceDetail.jsx` → 新增 page-smoke 测试 → 改 PC `MerchantRepairList.jsx` → 新增 `scripts/verify-3673-pc.mjs` 与 `scripts/verify-3673.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3673.sh all` 生成 R1–R5 产物 → 生成 `docs/evidence/3673/plan.md` / `evidence.json` / `pre-ready-3673.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 后端 `Complete` 在角色/租户/状态检查之后绑定 `{photos []string}`：空 body/EOF、`photos` 缺失或空 → `40002 请先拍照留档`；`len>9` → `40002 维修照片最多 9 张`；非法 JSON → `bindmsg` 40002；既有 403/404/409 语义与顺序不变（状态负例不翻转） | Architect（依据 Issue「前端禁用/提示 + 后端同步校验」、RS-06 收货对称口径与既有状态守卫测试） | 已锁定：R1 `COMPLETE_NO_BODY_REJECTED=1`、`COMPLETE_EMPTY_PHOTOS_REJECTED=1`、`COMPLETE_TOO_MANY_PHOTOS_REJECTED=1`、`COMPLETE_STATUS_UNCHANGED_ON_REJECT=1` | 无 |
| D2 `repair_completed` 时间线记录照片与状态更新同事务写入（`photos` 为上传 `file_key` 数组的合法 JSON；写入失败回滚并返回 50000）；响应 `{id,status}` 与通知保持既有文案；历史无照片记录不迁移、继续可读 | Architect（依据 Issue「写入 repair_completed 时间线记录」「历史无照片记录保持可读」及 #1875 jsonb 空串教训） | 已锁定：R1 `COMPLETE_TIMELINE_PHOTOS_PERSISTED=1`、`COMPLETE_GET_TIMELINE_PHOTOS=1`、`COMPLETE_LEGACY_NO_PHOTO_READABLE=1` | 无 |
| D3 移动端共用控件与门禁：工作台 `TechRepairSections` repairing 卡片与详情 `RepairServiceDetail` 员工 repairing 操作卡都使用 `ImageUploader`（max 9，至少 1 张；H5 hidden input 在 `!env.isMiniProgram` 分支内，weapp `Taro.chooseImage`），提交按钮在 0 张时禁用且 handler 兜底 `dialog.alert('请先拍照留档')`；上传走 `platform.uploadFile` 双端解析，POST `complete {photos:[file_key...]}`；成功后清空并刷新 | Architect（依据 Issue「H5 与 weapp 共用同一套拍照/上传控件，未选择照片时禁用或点击提示明确中文错误」） | 已锁定：R2 `WORKBENCH_COMPLETE_REQUIRES_PHOTO=1`、`WORKBENCH_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1`、`DETAIL_COMPLETE_REQUIRES_PHOTO=1`、`DETAIL_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=1`、`NEGATIVE_NO_PHOTO_NOT_SUBMITTED=1` | 无 |
| D4 照片展示：移动端详情时间线逐条解析 `entry.photos`（字符串 JSON/数组/空/缺失兼容）并以 `photoSrc` 补 origin 渲染可预览缩略图；PC `MerchantRepairList` 服务单详情 Modal 时间线同样解析并映射裸 key 到 `/uploads/media/<key>`；历史 `[]`/缺失不渲染图片块、不崩溃、保留文字 | Architect（依据 Issue「在服务单详情/PC 维修管理详情可见」「历史无照片记录保持可读」） | 已锁定：R2 `DETAIL_TIMELINE_PHOTOS_VISIBLE=1`、`LEGACY_TIMELINE_EMPTY_PHOTOS_OK=1`；R3 `PC_DETAIL_TIMELINE_PHOTOS_VISIBLE=1`、`PC_DETAIL_LEGACY_EMPTY_PHOTOS_OK=1`、`PC_DETAIL_EMPTY_NO_IMG=1`、`PC_RENDER_FATAL=0` | 无 |
| D5 核心文档先行修订（`[Core Update Required]`）：`docs/spec/api/api.md` §7.15.11（修正 `/done-repair` → `/complete`，定义 `{photos}` 必填 1–9、40002/40900、事务写时间线、历史可读）、`docs/spec/ui/ui.md` §3.25（工作台/详情完成修理拍照、时间线照片、PC 详情）、`docs/cases/repair-service.md` RS-07/RS-API（照片留痕与历史可读） | Architect（依据 AGENTS `## Core Documents` 与 #3662 先例：任务 body 无 `## Core Update` 但按 `[Core Update Required]` 处理） | 已锁定：R5 5 个文档 token 全为 1；负例旧 `/done-repair` 不得残留 | 无 |
| D6 语义变更与断言翻转：仅成功路径 complete 调用（11+ 处，见「被翻转的既有断言」）改为带 `{photos:["done.jpg"]}`；状态/权限负例（`repair_service_test.go:392,402`、`repair_service_receive_2116_test.go:138`）保持不变；不得通过放宽后端校验来保留旧断言 | Architect（依据 AGENTS「语义变更：必须翻转旧断言」） | 已锁定：R1 既有回归测试 `BACKEND_TESTS_EXIT=0` 且新负例 token 全 1 | 无 |
| D7 范围边界：仅维修服务单 `repair_requests.type='service'` 的 `POST /api/repair-services/:id/complete` 链路；不改 legacy 仪表器维修 `POST /api/repair/:id/complete` 与 `RepairWorkflow.jsx`（#1875 已有照片校验）；不改 `Receive` 收货逻辑；不改模型/迁移（复用既有 `repair_request_records.photos` jsonb default `[]`）；不新增路由/端点/上传接口；不改 `docs/cases/h5-weapp-differences.md`（共享 `.jsx` 无新增差异）；不改 `docs/topics/iam/iam.md`；不做预生产真机/发布验收 | Architect（依据 Issue 与最小修复范围） | 已锁定：Out of Scope 逐项列出；Files 只列受影响文件 | 无 |
| D8 标签/检查模块与证据运行方式：`WARN:CHECK_UNKNOWN_TAG enhancement`/`status:todo`/`size:M`/`frontend` 登记为流程/规模/宽泛标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `enum-validation.md` / `import-removal.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；R1–R5 各自单行命令 `bash scripts/verify-3673.sh rN`，重命令经 `heavy-run.sh --scope host` 持锁；Chromium 缺失 R3 判 FAIL 不得 SKIP；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不修改 legacy 仪表器维修端点 `POST /api/repair/:id/complete`（`backend/handlers/repair.go`）与 `frontend-mobile/src/pages/RepairWorkflow.jsx`（#1875 已有至少一条含照片记录校验）。
- 不修改收货 `Receive` 的请求/校验/`receive_photos` 存储逻辑与 `RepairServiceDetail` 的「收货存档照」卡；不修改 `submitReceive` 的现有行为。
- 不修改 `repair_requests` 表、`repair_request_records` 表结构/模型/迁移（`photos jsonb default '[]'` 已存在）；不新增数据库迁移；不修改 `models.go`。
- 不新增/修改 API 路由或上传接口（`POST /api/upload` 既有）；不改变 `GET /api/user/repair-services/:id` 响应结构。
- 不修改 `ImageUploader.jsx`、`utils/media.js`、`utils/role.js`、`RepairServiceQuoteForm.jsx`、`RepairServiceAdjustForm.jsx`、`RepairServiceCreate.jsx`、`RepairWorkflow.jsx`。
- 不修改 PC 评价照片渲染与 `MerchantRepairList` 列表/筛选/转派逻辑（仅服务单详情 Modal 时间线照片）；不修改 `frontend-pc` 其他页面。
- 不改 `docs/cases/h5-weapp-differences.md`（两端同一共享 `.jsx` 与同一 `ImageUploader`，无新增可接受差异）；不改 `docs/topics/iam/iam.md`（symlink）；不改 `docs/spec/features.md`（无相关章节）。
- 不运行全量 `npm run smoke` / 全量后端测试作为行级证据（全量回归由批次 gate 承担）；不执行预生产部署、真机/H5 人工复测（accept 后人工验收清单另行）；不修改与本单无关的既有测试断言（仅按「被翻转的既有断言」表更新成功路径 complete 调用）。

### Workload

- Size: M
- Basis: 后端 1 文件（`Complete` 校验 + 事务时间线 helper）+ 1 个新后端测试 + 5 个既有测试文件成功路径翻转；移动端 2 文件（工作台与详情拍照门禁 + 时间线照片）+ 1 个新 page-smoke 渲染测试；PC 1 文件（详情 Modal 时间线照片）+ 1 个 Chromium 渲染脚本；1 个证据 runner（5 行合同）+ 5 个证据产物 + 3 份文档同步 + plan/evidence/pre-ready 文件；无迁移、无新增端点、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/repair_service.go`
- `backend/handlers/repair_service_complete_3673_test.go`
- `backend/handlers/repair_service_test.go`
- `backend/handlers/repair_service_receive_2116_test.go`
- `backend/handlers/repair_service_adjust_3622_test.go`
- `backend/handlers/repair_service_adjust_split_3662_test.go`
- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-complete-photo-3673.test.jsx`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `scripts/verify-3673.sh`
- `scripts/verify-3673-pc.mjs`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`

证据产物：

- `docs/evidence/3673/plan.md`
- `docs/evidence/3673/R1-backend-complete-photos.txt`
- `docs/evidence/3673/R2-mobile-complete-photo-render.txt`
- `docs/evidence/3673/R3-pc-detail-timeline-photos.txt`
- `docs/evidence/3673/R4-regression-builds.txt`
- `docs/evidence/3673/R5-docs-sync.txt`
- `docs/evidence/3673/evidence.json`
- `docs/evidence/3673/pre-ready-3673.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

