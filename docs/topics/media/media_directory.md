# Media Storage Architecture

> Unified media storage system. Business media (instrument/order/repair) go through `instrument_media` table; JSONB `photos` fields deprecated. A unified `media_assets` registry tracks every physical file on disk for orphan detection and periodic cleanup.

## Data Model

### `instrument_media` — business media records

```
instrument_media
├── id              UUID (PK)
├── tenant_id       UUID (NOT NULL)
├── org_id          UUID
├── instrument_id   UUID (nullable — FK to instruments)
├── object_type     VARCHAR(30)  — "repair_request", "transit_order", etc.
├── object_id       UUID         — FK to the entity identified by object_type
├── batch_id        UUID (NOT NULL) — groups files from the same operation
├── batch_type      VARCHAR(20)  — "shipping", "receiving", "repair", "repaired", "relaying"
├── file_name       VARCHAR(255)
├── file_type       VARCHAR(10)  — "image", "video", "video_thumb"
├── file_size       BIGINT
├── storage_key     VARCHAR(500) — backend storage key or URL
├── is_display      BOOLEAN      — true=display image, false=process record
├── sort_order      INT
└── created_at      TIMESTAMP
```

### `media_assets` — unified physical file registry

```
media_assets
├── id                  UUID (PK)
├── storage_key         VARCHAR(500) (NOT NULL, UNIQUE) — physical file key (relative to uploads/media)
├── source_type         VARCHAR(30)  — "content_image", "avatar", "id_photo", "instrument_media", "technician"
│   └── avatar 键约定：`avatar_{owner}.webp`（256²WebP）；owner=本人 iam_sub（`POST /users/me/avatar`）
│       或 本地 users.id（管理员端点 `POST /admin/users/:id/avatar`，#2073）
├── source_id           VARCHAR(100) — reference entity (setting_key / user_id / instrument_id / technician_profile_id …)
├── is_referenced       BOOLEAN      — still referenced by any content?
├── ref_count           INT          — reference count (increment on reuse)
├── file_size           BIGINT
├── file_type           VARCHAR(10)
├── created_at          TIMESTAMP
└── last_referenced_at  TIMESTAMP    — last time a reference was observed (drives orphan grace period)
```

`instrument_media` remains the authoritative source for business media (source_type=`instrument_media`); `media_assets` is a unified index used only for orphan detection and physical-file sweep — it never makes deletion decisions for business media.

**#2049 师傅档案照片**（`technician_profiles.photo`，`POST /api/technician-profiles/:id/photo`）走同一媒体管线：
- 原图 `technician_{profileID}.webp`（长边 ≤800，WebP Q80）→ 详情/大图
- 缩略图 `technician_{profileID}_thumb.jpg`（128px）→ 师傅列表
- 两者登记 `media_assets`（`source_type='technician'`, `source_id=profileID`）；`photo` 字段存原图 URL（`/uploads/media/technician_*.webp`）
- 无照片 → 前端人像占位符（`师`）

### Two-tier linking

| Link Type | Fields | Entities |
|-----------|--------|----------|
| Instrument-linked | `instrument_id` (NOT NULL) | maintenance_tickets, repair_records, damage_assessments |
| Entity-linked | `object_type` + `object_id` (NOT NULL) | repair_requests, transit_orders, appeals, orders（`object_type='order'` + `object_id=orders.id` 用于归还/验收照片，#3617） |

### Data scope（#3617）

损坏定损面板（`order.damage.photos`）与员工端活动日志（`activity-log`）按订单关联优先：`object_type='order'` + `object_id=orders.id` 归属当前订单；legacy 无关联数据按报告/事件时间窗口回退（定损面板 `damage_report.created_at -1m ~ +5m`，活动日志事件 `changed_at ±1h`），不再按乐器全量聚合，也不把其他订单的已关联媒体挂入当前订单事件。

### Key constraints

- At least one of `instrument_id` or (`object_type` + `object_id`) must be set
- `batch_id` + `tenant_id` uniquely identify an upload batch
- `video_thumb` entries share the same `batch_id` as the source video

## Batch Types

| batch_type | Usage | Status Transition |
|-----------|-------|-------------------|
| `shipping` | Pre-shipment photos | → shipped |
| `forwarding` | Inter-site forwarding | internal transfer |
| `accepting` | Acceptance photos | receiving dock |
| `returning` | Return photos | in_lease/expired → returning（历史 → returned） |
| `relaying` | Transit site unpack/repack | transit_order arrived/repacked |
| `receiving` | Return inspection photos | → returned, → assessed, → pending_damage_response, → completed |
| `repair` | Repair process photos | maintenance/repair workflow |
| `repaired` | Repair completion photos | → maintenance, → repaired |
| `face_capture` | 用户自拍核身素材（图片+视频，人工审核用） | 实名核身流程（未审核期间保留且 GC 豁免；**审核完成后删除（零宽限期）**，经 `identity_media_purge_tasks` 主动清理，#3827） |

## File Types

| file_type | Description | Thumbnail |
|-----------|------------|-----------|
| `image` | JPEG/PNG/GIF/WebP | `_display.webp` (1040×1400 max) + `_thumb.jpg` (128px, legacy) auto-generated |
| `video` | MP4/WebM/MOV | via `video_thumb` entry in same batch |
| `video_thumb` | Auto-generated video thumbnail | N/A |

## Upload Flow

```
Frontend                           Backend
   │                                  │
    ├── POST /upload (multipart) ──────→  HandleUpload
    │   (file)                          │  validate type/size
    │                                   │  storage.Upload()
    │                                   │  media_registry.RegisterAsset(source_type=content_image)
    │   ←── { file_key, url } ──────────┘
    │
    │   #2057 裁定3：学生证介绍信复用本端点（source_type=content_image，
    │   无新增 batch_type）；file_key 作为 users.intro_letter_url。
    │
    ├── POST /api/instruments/:id/media ──→  CreateInstrumentMedia
    │   { batch_type, is_display, files }   │  validate batch_type
    │                                        │  create InstrumentMedia records
    │                                        │  media_registry.RegisterAsset(source_type=instrument_media)
    │                                        │  generate thumbnails (images)
    │   ←── { media: [...] } ────────────────┘
```

### Upload-then-submit pattern

1. Upload files → get `file_key` (storage key)
2. Construct payload with `file_key` as the URL reference
3. Backend handler creates `instrument_media` records automatically

## Retention Policy

| Category | Retention | Configurable |
|----------|-----------|-------------|
| Display images (`is_display=true`) | Permanent | No |
| Process record images | 180 days | `system_settings.media_retention_days` |
| Video files | 180 days | (same as process records) |
| **Identity face-capture materials (`batch_type=face_capture`)** | **未审核（pending）期间保留（GC 豁免）；人工审核完成后立即删除（零宽限期）** | **No — GC 豁免仅适用于未审核素材；审核完成由 `identity_media_purge_tasks` 主动删除（无宽限期、可重试）** |
| **ID document photos (`id_photo_front` / `id_photo_back` / `id_photo_other`)** | **审核完成后保留；账户注销或实名失效后保留 3 年（归档），期满删除/匿名化（2027-01-03 口径）** | **No — 归档保留期内 GC 豁免；到期由保留清理任务删除** |
| Orphan files (unreferenced) | grace period (default 30 days) | `system_settings.media_orphan_grace_days` |

Cleanup is handled by `services/media_cleanup.go` scheduler which runs periodically and deletes eligible `instrument_media` records **along with their physical storage files** (including derived `_display.webp` / `_thumb.jpg` and `video_thumb` entries). A separate orphan GC pass reconciles `media_assets` against the `uploads/media/` directory — files no longer referenced (rich-text image removed, avatar/id_photo replaced, batch-import session expired) are physically deleted after the grace period.

**Orphan cleanup policy (#3780 frozen)**: rich-text image deletion never deletes physical files on save. Saving `PUT /api/admin/content/:key` runs `ReconcileHTMLRefs`, which marks images removed from the HTML as `is_referenced=false` (refreshing `last_referenced_at`) while still-referenced images stay referenced. Deletion waits for `media_orphan_grace_days` (default 30 days). `MediaCleanupService.Start()` runs only retention `clean()` on initial startup; the 24h ticker calls `runScheduledMaintenance()`, which runs `clean()` and `GCOrphans(false)` in sequence (first error logged and returned, both phases always attempted). Assets unreferenced past the grace period are removed from storage and `media_assets`; `--gc-media [--dry-run]` remains the manual fallback and face_capture/agreement exemptions are unchanged (**未审核** `face_captures/` 继续豁免；人工审核完成后由清理任务删除，不依赖 GC；证件照归档保留期内不得被 GC 回收).

### 实名材料留存与删除（2027-01-03 Owner 确认；取代 #3827 全量删除口径）

- **保留**：身份证正反面照片与第二证件照（`media_assets.source_type='id_photo'`，`uploads/media/id_photos/...`）**不因审核完成而删除**；保留至**账户注销或实名失效后 3 年**，期间用于审核留档/复核/申诉/争议处理，加密存储、严格访问控制与审计；到期删除或匿名化。账户注销/实名失效后原照进入受限归档（不参与订单资格/审核队列展示），保留 3 年后清理。
- **立即删除**：实名核身自拍照片/动态视频（`source_type='face_capture'`，`face_captures/{userID}/...`）在**人工审核完成后即刻删除，零宽限期**（approve/reject 均删）；仅同用户仍有待审身份证审核需要继续使用时保留至该次审核完成再删除。
- **任务与元数据**：人脸素材审核事务内写入 `identity_media_purge_tasks`（`idempotency_key='batch:'+batch_id` 唯一、`payload`、`status`、`attempts`、`last_error`、`completed_at`）并删除对应 `media_assets` 行；事务提交后同步尝试物理删除。`media_assets.content_sha256`（可空）与审计快照 `media_purge` 仅保留被删除人脸素材的摘要 `{source_type, file_type, size_bytes, sha256, key_ref}`（`key_ref=sha256(normalized storage key)[:16]`，不含原始 key/URL）；不列保留的 `id_photo_*` 证件照。
- **失败重试与可观测**：物理删除失败保留 `pending`、`attempts++`、写 `last_error` 并打 `ERROR:IDENTITY_MEDIA_PURGE_FAILED`（含 `task`/`user`/`key_ref`，**不含原始 key**）；5 分钟调度器扫描重试；`attempts >= 10` 转 `failed`，写 `audit_logs action=identity_media_purge_failed` 并打 `ERROR:IDENTITY_MEDIA_PURGE_EXHAUSTED`。不静默吞错；存储失败不回滚已提交审核结果。
- **隔离与 GC**：仅处理该用户/该批次关联的 `face_capture` 对象；**禁止**删除 `id_photo_front`/`id_photo_back`/`id_photo_other`、`content_image`、`avatar`、`instrument_media`、`agreement_*` 等其他资产或其他用户媒体；未审核 `face_captures/` 保持 GC 豁免；证件照归档保留期内 GC 豁免（需纳入保留台账），到期由清理任务删除。
- **归档台账与到期清理**：`identity_media_archives`（迁移 `20270103001_identity_media_archive_3827`）记录 `user_id`/`storage_key`/`side`/`reason`/`idempotency_key`/`archived_at`/`expires_at=archived_at+3 年`/`status=archived|purged|failed`/`attempts`/`last_error`/`purged_at`；归档/当前证件照保留期内 GC 豁免（`GCOrphans` 保护），到期由 `PurgeExpiredIdentityMediaArchives` 删除存储对象与 `media_assets` 行、将 `storage_key` 匿名化为空串并写 `audit_logs action=identity_media_archive_purged`；失败重试 10 次耗尽置 `failed` + `identity_media_archive_purge_failed` 审计 + `ERROR:IDENTITY_ARCHIVE_PURGE_EXHAUSTED`。`identity_media_purge_tasks.purge_prefix` 仅允许 `face_captures/{userID}/`，遇到 `source_type=id_photo` 或非法前缀报错 `ERROR:IDENTITY_MEDIA_PURGE_UNEXPECTED_SOURCE` 且拒绝删除。
- **存量兼容**：历史 #3827 已清理证件照的存量数据不可恢复；重传按 #3517/#3836 重新核身（`#3887` 已认证且旧列空重新上传必须触发实名失效并派生 `uploaded`/`none`，`#3876` 合并审核会话/Token CAS 语义保留）；存量 `face_verified=true` 且证件照缺失的历史数据仍可保持已认证派生，但新口径下不得再清理证件照。

## Storage Directories

| Directory | Purpose | Governed by |
|-----------|---------|-------------|
| `uploads/media/` | Unified media (rich-text content images, avatars, id photos, instrument media) | `media_assets` registry + `media_cleanup.go` GC |
| `uploads/media/face_captures/{userID}/{batchID}/` | 实名核身自拍素材（图片 + 可选视频），未审核期间保留；**人工审核完成后即刻删除（零宽限期）** | **经 `MediaStorage` 写入**（key=`face_captures/...` → OSS 私有桶；#1995）；`media_assets` registry（未审核 GC 豁免；审核完成经 `identity_media_purge_tasks` 精确键/前缀删除） |
| `uploads/media/id_photos/...` | 身份证正反面/第二证件照（`source_type=id_photo`） | **审核完成后保留；账户注销或实名失效后 3 年归档留存**，归档期内 GC 豁免，到期清理任务删除/匿名化（2027-01-03 口径） |
| `uploads/batch/`（key=`batch/{sessionID}/...`） | Batch-import ZIP extraction temp (`{sessionID}/`) | **经 `MediaStorage` 写入/清理**（`DeletePrefix`；#1995），不再直写 `./uploads/batch` |
| `uploads/photos/{tenant}/{sn}/` | Legacy outbound photo mechanism (manifest + per-batch photos) | **遗留本地机制**（未改造）：zip 导出经 `MediaStorage` 落 key `photos/{tenant}/{sn}/batch_*.zip`（#1995）；photodir/latest symlink 仍为本地 |

### Storage Backend (write modes, #1914)

`storage_key` 语义不变（key 不换、DB 不改）；后端由 `STORAGE_MODE` 统一选择（`services/media_storage.go` 工厂）：

| `STORAGE_MODE` | 写 | 读 | 说明 |
|----------------|----|----|------|
| `local`（缺省） | 本地 `uploads/media/` | 相对路径 `/uploads/media/<key>` | 现状 |
| `dual` | OSS + 本地双写（先 OSS 后本地） | OSS（#1993 起） | 过渡期；本地为**冷备** |
| `oss` | 仅 OSS | OSS | 停本地写后（P6） |

- **失败策略**：OSS 写失败默认**阻断**（显式 error）；`OSS_FAIL_SOFT=true` 降级 WARN + `tmp/oss_write_failures.log`；本地冷备写失败仅 WARN。
- **敏感素材**：`face_captures/**` 经 `MediaStorage` 路由到**私有桶**（`OSS_PRIVATE_BUCKET`），仅签名 URL 可读（#1993）。
- **URL 规则（`GetURL`）**：公开 → `{OSS_CDN_PREFIX}/<key>`（缺省 bucket 直连域）；**私有（`face_captures/`）→ 预签名 URL**（TTL `OSS_SIGNED_URL_TTL`，默认 900s）；本地模式 → `/uploads/media/<key>`。前端 `photoSrc` 对相对路径补 origin、绝对 URL 透传。
- **历史相对 URL 兼容**：nginx `/uploads/media/` 未命中 302 到 OSS（`docs/deploy/nginx-uploads.conf`，无需改库）。
- **GC / 孤儿清扫**：每日 24h ticker 经 `runScheduledMaintenance()` 执行 `clean()` + `GCOrphans(false)`（启动首次仅 `clean()`）；`gc-media`（`--gc-media`）经 `MediaStorage.List` 枚举（Local 遍历 / OSS `ListObjects`）+ `DeletePrefix` 删除，后端无关；`batch/{session}/` 暂存按对象 `LastModified` 判定 grace；`face_captures/` 合规豁免仅覆盖**未审核**素材（人工审核完成由清理任务主动删除）；`id_photos` 归档留存期内不得 GC 回收。
- 回填历史数据见 `--migrate-media-oss`（`docs/topics/media/oss.md §5.1`）。

## Image Hierarchy

See `AGENTS.md` → "Instrument Image Hierarchy" for per-field display rules.

### Frontend consumption

- **Cover image** (`cover_image`): dedicated square upload (≤72×72, WebP Q0.8) → all list views (home, staff, orders, cart)
- **Display images** (`media.display`): instrument detail page carousel (uses `_display.webp` variant)
- **Process images** (`media` by batch_type): activity log, repair panel
- **Video**: instrument detail page, thumb URL in `video_thumb` entry
- **Poster**: instrument detail page (max width 1040px, WebP Q0.8)

## Image Processing Variants (v3)

| Variant | Format | Quality | Max Size | Purpose |
|---------|--------|---------|----------|---------|
| `{key}_display.webp` | WebP | 0.8 | 1040×1400px | Display thumbnail (carousel) |
| `{key}_thumb.jpg` | JPEG | 85 | 128×128px | Legacy list thumbnail |
| `cover_{id}.webp` | WebP | 0.8 | 72×72px | Square cover image |
| Poster | WebP | 0.8 | max-width 1040px | Detail page poster |

## Migration Status

| Table | JSONB Field | Migrated | Dual-write |
|-------|------------|----------|------------|
| maintenance_tickets | `repair_photos`, `completion_photos` | ✅ | ✅ |
| repair_records | `photos` | ✅ | ✅ |
| damage_assessments | `photos` | ✅ | ❌ 表已废弃（#1708/#1710/#1711）——验收统一写入 damage_reports，照片统一 instrument_media（receiving 批次）；迁移 `--migrate-damage-photos` 回填存量 |
| repair_requests | `photos` | ✅ | ✅ |
| repair_request_records | `photos` | ✅ (handler N/A) | — |
| transit_orders | `unpack_photos` | ✅ | ✅ |
| repair_transit_orders | `unpack_photos` | ✅ (handler N/A) | — |

All new writes go to `instrument_media`. Old JSONB fields are kept for backward compatibility.
