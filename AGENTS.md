# AGENTS.md

> Universal coding rules: see `prompts/instructions.md` §1.1

This file contains instructions and guidelines for AI coding agents working in this repository.

## 核心文档 (Core Documents)

以下文档被视为项目的核心文档，修改这些文档需要同步更新相关配置和代码：

- `README.md` - 项目主文档，包含开发环境和预生产环境配置
- `AGENTS.md` - AI 助手工作指南
- `docs/spec/features.md` - 功能需求文档
- `docs/spec/api/api.md` - API 接口文档
- `docs/spec/ui/ui.md` - UI 设计文档
- `docs/topics/iam/iam.md` - IAM 集成说明（**symlink → `../../../../beaconiam/README.md`，禁止本地修改，I AM 权威文档以 beaconiam 仓库为准**）
- `docs/topics/iam/iam-notes.md` - tuneloop 侧对 IAM 的补充说明和过渡期记录
- `docs/spec/permissions.md` - 权限-人员矩阵
- `docs/ops/account-lifecycle.md` - 账户生命周期与数据完整性
- `docs/topics/wechat/weapp.md` - 微信小程序架构与部署（Taro 构建策略、三端架构、登录流程、发布流程）
- `docs/topics/wechat/wechat-login.md` - 微信小程序登录架构（三通道登录、注册流程、身份合并、安全审计）
- `docs/topics/media/media_directory.md` - 媒体存储架构（instrument_media 表结构、batch_type 全集、目录体系）
- `docs/topics/wechat/wechat-pay-integration.md` - 微信支付集成架构（对接点、手动配置清单、.env 设计、测试模式、核查体系、失败处置）
- `docs/cases/h5-weapp-differences.md` - **H5（`wx.cadenzayueqi.com`）与微信小程序「可被接受的功能实现差异」权威清单**

> **强制同步要求（H5 ↔ weapp）**：实现/调试/评审任何涉及 H5 与 weapp 差异的改动时，若发现某处差异**未被 `docs/cases/h5-weapp-differences.md` 覆盖**，**必须先更新该文档**（补登"可接受差异"条目，或判定为"真分歧"并建收敛 Issue 关联 #2172），**再**继续实现。禁止静默引入两端差异。机械快照见 `scripts/h5-weapp-parity.sh` + `docs/topics/h5-weapp-parity.md`。

## 分支策略（main / develop，#1694）

**自 2026-08-18 起采用双分支**：

| 分支 | 用途 | 版本号 | 对应环境 |
|------|------|--------|---------|
| `develop` | 日常开发与集成（功能分支/并发 agent 均基于 develop 切出，杜绝与 main 长期分叉） | `1.0.x-dev`（或 `1.0.<git短码>` 自动） | 本地开发（dev） |
| `main` | 仅发布：make release / 预生产部署 / 生产提升 全部从 main | `1.0.x`（发布时 bump，语义化，高于线上/审核中小程序版本） | 预生产 + 生产 |

### 发布流程

> **核心规则**：`main` = 审核/发布分支（只从 develop 合并重建）；`develop` = 开发/集成分支。
> 发布版小程序**必须在 main 上构建**（否则打进 `prewx` 地址）；`make release` **不含 weapp**，小程序需单独 build + upload。

```
develop（开发累积，随时可部署 dev 验证）
  → 发布时：git checkout main && git merge develop（push）
  → bump VERSION（1.0.x）+ commit + push
  → make release（预生产部署）→ 预生产验证
  → ssh cadenza release.sh 提升生产
  → git tag v1.0.x（可选）
  → 小程序发布版：make weapp-build-prod + weapp-upload-prod APP_VERSION=1.0.x（见 docs/topics/wechat/weapp.md 发布清单）
```

#### 每次发布的完整动作清单

**① 合并前（在 develop 上）**
- [ ] 验证：`go build .`、相关 `go test ./...`、前端构建 / ESLint（无 CI，必须手动）
- [ ] 待发 Issue 均 `status:ready`（审计 PASS）；`status:wip` 的不得混入
- [ ] 迁移完整性：`database/migrations/` 的 up/down 成对，且**不少于** DB `schema_migrations` 已应用版本（#1913 停机根因）

**② 合并**
- [ ] `git fetch origin` 后**以 `origin/develop` 为准**（本地 develop 可能过期）：`git log origin/develop..main` 应为空、`git log main..origin/develop` 即本版待发内容；确认无误再合并（2026-10-15 教训：本地 develop 落后 4 提交导致首轮发布漏合 #2218/#2219/#2220，补发 v1.0.62）
- [ ] `git checkout main && git merge origin/develop && git push`（无分叉为 ff；有分叉用 `--no-ff`）

**③ 版本 + 服务端构建（在 main 上）**
- [ ] bump `VERSION`（服务器语义化，**必须高于线上**）
- [ ] `make release` → 后端(注入 VERSION)+PC+H5 → Seafile → `ssh cadenza ~/download.sh`（**不含 weapp**）
- [ ] 预生产验证：端口 5562/5563/5564、`/api/config` 版本、`Successfully applied migrations` 日志、前端 JS hash、真机

**④ 小程序**
- [ ] 预生产：`make weapp-build-pre` + `make weapp-upload-dev VERSION=<归档号> APP_VERSION=1.0.0-dev` → 微信后台**手动设体验版** → 真机验收
- [ ] 生产：`make weapp-build-prod` + `make weapp-upload-prod VERSION=<归档号> APP_VERSION=1.0.<x> DESC="…"`（appid `wxcb44a1be70e356ed`）→ 微信后台**手动提交审核 → 发布**（AI 无后台权限）
- [ ] 归档保留 ≥180 天（回退 = 上传更早归档）

**⑤ 生产提升与收尾**
- [ ] `ssh cadenza 'cd /opt/flow && ./release.sh tuneloop-pre_*.zip'`
- [ ] `git tag v1.0.<x>`（可选）
- [ ] Hotfix 必须合回 **main + develop**（防遗漏）
- [ ] 预生产若改动挂载 symlink → `docker restart tuneloop-nginx`

**⑥ 发布后监控（≥30 分钟，强制，见「发布后监控提醒」）**
- [ ] `systemctl is-active` / `NRestarts` 不持续增长 / FATAL·panic 为空 / 版本号正确 / 关键接口可用 / 小程序真机核心路径
- [ ] 含迁移的发布：确认 bootstrap 日志 `Successfully applied migrations + schema validation passed`

> **三个最易漏点**：① `make release` 不含 weapp；② `APP_VERSION` 必须高于线上/审核中版本；③ 生产小程序必须从 `main` 构建。
>
> 详细验证命令见 `docs/release-checklist.md`；小程序发布/归档细则见 `docs/weapp.md`。

### Hotfix

线上紧急修复：从 `main` 切短分支（hotfix/xxx）→ 修复 → 合回 **main + develop**（防修复遗漏）。

### 版本号规范

- 语义化 `major.minor.patch`；`1.0.x` 为正式版本号（小程序审核版必须高于线上）
- develop 不长期领先 main 的版本号（发布时才 bump）；开发版小程序版本号 `1.0.x-dev`


### 版本管理（#1694）

**版本号定义位置**：

| 版本 | 定义位置 | 说明 |
|------|---------|------|
| 服务器版本（major.minor.patch） | 仓库根 `VERSION` 文件（如 `1.0.0`） | 发布时手动 bump（必须高于线上） |
| 前端版本（build） | Makefile `FRONTEND_VERSION := 1.0.<git短码>`（自动） | 每次构建自动取 commit 短码 |
| 小程序微信版本号 | 上传参数 `APP_VERSION` | `1.0.x-dev`（开发版）/ `1.0.x`（发布版） |

**各端注入与查看**：

| 端 | 注入方式 | 查看位置 |
|----|---------|---------|
| 服务器（Go） | `make release` ldflags `-X main.Version=$(VERSION文件)` → `main.go var Version` | `GET /api/config` 的 `version` |
| 小程序（weapp） | `TARO_APP_VERSION=$(FRONTEND_VERSION)` → defineConstants → `env.version` | 「我的」页底部 `v1.0.<短码>` |
| H5 移动端 | `VITE_APP_VERSION=$(FRONTEND_VERSION)` → `env.version` | 「我的」页底部（同 Profile） |
| PC 管理后台 | 无独立前端版本（与后端同包发布） | App.jsx 页脚 `v{/api/config.version}` |

**发布时版本动作**：

```
1. echo "1.0.<x+1>" > VERSION          # bump 服务器版本（高于线上/审核中）
2. make release                         # 后端注入 VERSION，前端注入 1.0.<git短码>
3. 预生产验证 → release.sh 提升生产
4. 小程序发布：make weapp-build-prod + weapp-upload-prod APP_VERSION=1.0.<x+1>
5. 提交审核 → 发布
```

## Environment Guide

See `prompts/instructions.md` for full port mapping. Key rule:

**默认上下文是开发环境 (Dev)，不是预生产 (Prerelease)。**

| 环境 | beaconiam | tuneloop PC | tuneloop Backend | tuneloop Mobile |
|------|-----------|-------------|------------------|-----------------|
| Dev | 5552 (Vite) / 5561 (API) | 5554 (Vite) / 5557 (Go) | `BEACONIAM_INTERNAL_URL=http://localhost:5561` | 5553 (Vite/Taro H5) |
| Prerelease (cadenza) | `preiam` :5562 | `preweb` :5563 | `BEACONIAM_INTERNAL_URL=http://localhost:5562` | `prewx` :5564 |
| Production (cadenza) | `iam` :5560 | `web` :5558 | `BEACONIAM_INTERNAL_URL=http://localhost:5560` | `wx` :5566 |

**Prerelease vs Production database isolation**:
| 环境 | tuneloop DB | IAM DB | IAM_NAMESPACE |
|------|-------------|--------|:---:|
| Prerelease | `tuneloop_pre_snapshot` | `beaconiam_pre_snapshot` | `tuneloop-pre` |
| Production | `tuneloop` | `beaconiam` | `tuneloop` |

> **⚠️ 预生产用快照库（2026-08-30 起，已多次查错库）**：预生产服务实际连接的数据库是 **`tuneloop_pre_snapshot`**（tuneloop）和 **`beaconiam_pre_snapshot`**（IAM），由 `.env` 的 `TUNELOOP_DB` / `BEACONIAM_DB` 决定——**不是** `tuneloop_pre` / `beaconiam_pre`。库里仍存在同名的旧库 `tuneloop_pre` / `beaconiam_pre`（废弃/过期，migration 未执行、缺列），查错库会误判「迁移没跑 / 缺字段」。查询预生产数据前务必先确认 `.env` 的实际库名：
> ```bash
> ssh cadenza "grep -E 'TUNELOOP_DB|BEACONIAM_DB' /opt/tuneloop-pre/apps/tuneloop-pre/.env /opt/tuneloop-pre/apps/beaconiam/.env"
> ```

- 除非用户明确指明"预生产"，否则所有讨论、调试、Issue 都指 Dev 环境
- Production/Prerelease 各有独立的 beaconiam 实例、独立的 RSA 密钥对、独立的数据库、独立的 OAuth client
- Never mix: 预生产的 token 在开发环境验证必报 `crypto/rsa: verification error`

### Dev 环境工作流

H5 移动端开发环境无需额外配置——代码修改通过 Vite HMR 实时生效，**不存在"代码未更新"的系统性问题**：

```bash
# 终端 1：后端（每次修改后重启）
make run
# → Go backend on :5556 (mobile) / :5557 (PC)，tee backend.log
#   fuser -k 5557 确保旧进程被清理

# 终端 2：H5 前端（一次启动，HMR 持续更新）
make mobile-dev
# → Vite dev server on :5553，@tarojs/components 别名 → taro-shim.js
#   /api/* 请求 proxy → localhost:5556
```

**已知的 HMR 边缘情况**：新增 `platform/` 模块导出（如 `getInputValue`）后，已有的 import 链可能不自动刷新——硬刷新浏览器（`Ctrl+Shift+R`）即可。不是 bug。

**后端代码变更**：Go 修改后必须 `make run` 重启。AI 无法操作你的终端——当怀疑后端未生效时，直接杀掉开发线程重新 `make run`，不要浪费时间猜测"代码是否最新"。

## Node.js 版本要求

**Taro v4 在 Node.js v24 下存在兼容性问题**（`module is not defined in ES module scope`）。`frontend-mobile` 构建必须使用 **Node.js v22 LTS**（当前: v22.22.3）。

```bash
# 使用 nvm 切换
nvm use 22
```

### Weapp 构建与部署

```bash
# 开发期监听构建
make mobile-weapp-dev
# 或手动：nvm use 22 && cd frontend-mobile && npm run dev:weapp

# 生产构建（编译 → 归档，不上传）
make weapp-build-pre VERSION=x   # 预生产（prewx apiBaseUrl）
make weapp-build-prod VERSION=x  # 生产（wx apiBaseUrl）
# VERSION 默认自动生成：YYYYMMDD-HHMMSS_COMMITID

# 上传已归档版本（不重新编译——保证发布内容 = 已验证内容）
make weapp-upload-pre VERSION=20260811-021851_abcd1234 DESC="release note"
make weapp-upload-prod VERSION=20260811-021851_abcd1234 DESC="release note"

# 回退 = 上传更早归档
make weapp-upload-pre VERSION=20260810-123456_OLDER_HASH DESC="rollback"

# 清理 180 天前归档
make weapp-cleanup DRY=1   # 预览
make weapp-cleanup          # 实际执行
```

#### 归档结构（#1619）

```
releases/
├── weapp-pre/           # 预生产归档（prewx apiBaseUrl）
│   └── YYYYMMDD-HHMMSS_COMMITID/
│       └── dist-weapp/  （构建产物，app.wxss 已清理 !important）
└── weapp-prod/          # 生产归档（wx apiBaseUrl）
    └── ...
```

> **单 appid 策略（#1694）**：预生产/生产小程序共用 appid `wxcb44a1be70e356ed`，**不存在独立的预生产小程序 appid**。预生产 = `weapp-build-pre`（prewx apiBaseUrl）+ `weapp-upload-dev`（上传为**开发版**，微信版本号 `1.0.0-dev`）；生产 = `weapp-build-prod`（wx apiBaseUrl）+ `weapp-upload-prod`（上传为**正式版**）。`weapp-upload-pre` 是历史命令名别名（= `weapp-upload-dev`，语义为开发版上传）。

#### 关键规则
- **上传不重新编译**：`weapp-upload-*` 依赖归档已存在（不存在则报错 exit 2），保证发布内容 = 已验证内容
- **归档是成品**：wxss 清理在归档时执行一次，归档即 ready-to-upload
- **回退简单**：上传更早归档即可（无需重新编译旧 commit）
- **保留 ≥180 天**：`weapp-cleanup` 定期清理，确保审核/灰度周期内可回退
- **私钥文件**：`frontend-mobile/private.{APPID}.key`（已 gitignore）

#### 全量打包（含 weapp）
```bash
make release
# 全量打包 → make release 构建后端+PC+H5，weapp 需单独 make weapp-build-*
```

---

## Project Structure

```
tuneloop/
├── backend/                 # Go REST API server
│   ├── main.go              # Route registration & server entry
│   ├── middleware/           # Auth (IAMInterceptor), permission guards
│   ├── handlers/            # HTTP handlers
│   ├── services/            # IAM client, permission registry
│   ├── models/              # GORM data models
│   └── database/            # DB init, migrations, context keys
├── frontend-pc/             # PC Web admin (React + Vite + Ant Design)
│   └── src/
│       ├── App.jsx          # Main layout, menu config, permission filter
│       ├── pages/           # Page components
│       ├── components/      # Shared components (ProtectedRoute, etc.)
│       ├── services/api.js  # Axios API client + auth interceptors
│       └── config/          # menuPermissions.js — permission rules
├── frontend-mobile/         # WeChat mini-program / mobile web (Vite + Taro)
│   └── src/
│       ├── platform/         # 跨端适配层（浏览器 ↔ 小程序）
│       │   ├── browser.js    # 浏览器实现（localStorage, fetch, lucide-react）
│       │   ├── index.js      # 条件导出（TARO_ENV → weapp/browser）
│       │   └── index.weapp.js # 小程序实现（Taro Storage, Taro.request, text-icon）
│       ├── taro-shim.js      # Vite 模式：@tarojs/components → HTML 元素映射
│       ├── pages/            # 页面组件（.jsx，多端共用唯一业务逻辑源）
│       └── utils/            # 通用工具
├── docs/                    # Core documentation (bilingual: zh + en)
└── scripts/                 # Build & CI helper scripts
```

## 跨端代码复用架构（强制工程原则）

> **来源**: #882 — 前端双代码库问题分析与架构决策。

`frontend-mobile` 必须在**一套 `.jsx` 代码**上同时支撑 Vite H5（浏览器）和 Taro weapp（微信小程序）两端的编译运行。**禁止**为两端创建独立的业务逻辑副本。

### 架构模式

```
.jsx 文件 (唯一业务逻辑源)
   │
   ├── 平台 API               → import { storage, navigation, env } from '../platform'
   ├── 图标组件               → import { ArrowLeft, ChevronRight } from '../platform'
   ├── Taro 组件 (<View>等)   → import from '@tarojs/components'
   │                              ├─ Vite mode: taro-shim.js → HTML 元素
   │                              └─ Taro mode: 原生小程序组件
   │
   └── 平台抽象层 (src/platform/)
        ├── browser.js          → localStorage, fetch, lucide-react, window.location
        ├── index.weapp.js      → Taro.getStorageSync, Taro.request, text图标, Taro.navigateTo
        └── index.js            → 条件导出 (process.env.TARO_ENV)
```

### 强制规则

| 规则 | 说明 |
|------|------|
| **禁止** `import ... from 'react-router-dom'` | 用 `import { navigation } from '../platform'` 替代 |
| **禁止** `import ... from 'lucide-react'` | 用 `import { IconName } from '../platform'` 替代 |
| **禁止** `import { useDidShow } from '@tarojs/taro'` | 用 `import { useDidShow } from '../platform'` 替代（H5 无此 API，直用会整页崩溃；#2267） |
| **禁止** 直接 `localStorage` / `fetch` | 用 `import { storage, request } from '../platform'` 替代 |
| `.tsx` 只能做薄壳 | `.tsx` = `export { default } from '../../Xxx'` —— 任何业务逻辑必须写在 `.jsx` 中 |
| **⚠️ pages-weapp 文件被 H5 薄壳引用时** | 必须本地 `npm run dev:h5` 手动验证该页所有 Input/Textarea 可输入。来源：#1589 EditProfile.jsx（weapp 独有）被 H5 薄壳引用后在 H5 下所有输入框失效 |
| **⚠️ 共享 .jsx 禁止裸 `navigate('/xxx')`（H5 短路径）** | weapp 端 Taro 兼容层把 `navigate(p)` 实现为 `Taro.navigateTo('/pages'+p+'/index')`，但 weapp 构建只注册 `pages-weapp/xxx/index` → 跳转静默失败（无报错无提示）。必须跨端适配：H5 用 `navigate(path)`，weapp 用完整 `Taro.navigateTo({url:'/pages-weapp/<page>/index'})`（tabBar 页用 `switchTab`，返回用 `navigateBack`）。参照：Cart.jsx `nav()` 封装（commit `b81388b8`）、StaffInstruments.jsx:125 条件分支。来源：#1665 去结算无反应、#1673 系统性清理 |

### 前端多步流程：独立页面原则（强制）

> **来源**: #2217 — 多步流程实现不一致（`Invoice.jsx` 的 `confirming`、`RepairServiceCreate.jsx` 的 `created` 用页内 state 切换步骤视图）。

**同一业务的多步骤**（选择 → 确认 → 提交 → 成功 等），**每一步必须是独立页面/路由**（H5：`react-router` 路由；weapp：独立页面 + 薄壳），**禁止用页内 state 在同一路由内切换步骤视图**。

**理由**：
1. 两端返回语义一致（原生返回＝上一步）；
2. weapp 页面不得自绘页首/回退按钮（依赖原生导航栏，见 `docs/spec/ui/ui.md` L136）；
3. 与既有流程一致（`/return`、`/return-settlement`、`/receive`、`/payment`、`/success`、`/payment-complete`）。

**例外**：非「步骤」的 UI 状态（tab 切换、弹窗开合、加载/成功提示态）不受此限。

### ⚠️ weapp 样式禁区规则（#1831 沉淀）

> **原理**：`frontend-mobile/postcss.config.mjs` 的 wxsCompat 对含 `[`（任意值）或残留 `\` 的 Tailwind 规则**直接删除**，含 `:`/`/` 的规则在 stage2 被清理（原生小程序无伪类/透明度体系）。此类样式在微信端**静默失效**——无报错、无提示，源代码看起来正确但产物无对应规则。

#### 硬禁区（weapp 规则被删、样式静默失效，**存量已清零，禁绝新增**）

| 禁区类 | 典型示例 | 替代写法 |
|--------|---------|---------|
| space-y/x | `space-y-3` / `space-x-2` | 内联 `gap: '12px'` / `gap: '8px'` |
| 分数类 | `w-1/2` / `top-1/2` / `-translate-y-1/2` | 内联 `width: '50%'` / `top: '50%'` + `transform: 'translateY(-50%)'` |

#### 软禁区（存量存在但**新代码禁止新增**，存量归 #1832 内联）

| 禁区类 | 典型示例 | 存量规模 |
|--------|---------|:---:|
| 变体类 | `active:opacity-80` / `hover:` / `focus:` / `first:` / `last:` / `sm:` / `md:` / `lg:` | 71 |
| 透明度类 | `bg-zinc-50/80` / `bg-zinc-200/60` | 25 |
| 任意值类（全部含 `[`，含颜色） | `text-[10px]` / `bg-[#FDFBF7]` / `w-[72px]` / `max-h-[90vh]` | 55+ 尺寸 + 61 颜色 |

#### 审计清单

- **diff 新增任一硬/软禁区类 → REJECT**（Weapp 端样式静默失效，不可接受）
- 存量禁区类不在本规则禁止范围（仅禁止新增），由 issue #1832 统一内联收敛

### 🚨 前端流程可达性审计（强制 — 审核第一条，优先于一切代码风格）

> 来源：#2122 ImageUploader 用原生 HTML（`div/img/button`）→ weapp 整块不渲染 → 核心流程「收货」面板有文案、`确认收货` 按钮置灰，却**没有可点的「添加照片」控件**，流程直接走不通；且该界面已通过构建/自审（只验证了「字符串在产物里」，未验证「控件可见可点」）。**核心流程走不通是最严重缺陷，任何审核项都不应排在它前面。**

**审核/自审前端改动，必须先做「流程沙盘」**（逐角色 × 逐状态）：

| 步骤 | 问题 | 交付证据 |
|------|------|---------|
| 1 谁能进 | 该页面/面板预设哪些角色（顾客/维修师/商户直属员工/网点员工…）？入口是什么？ | 列出角色清单 + 进入条件 |
| 2 看到什么 | 该角色进入后应看到哪些信息？ | 逐条列出 |
| 3 能做什么 | 该状态 × 角色允许哪些**操作**？ | 逐条列出（对齐用例状态机） |
| 4 谁完成它 | 每个操作由**哪个控件**完成（按钮/输入/选择器/上传）？ | 控件 ↔ 操作 一一对应 |
| 5 **它可见吗** | 该控件在 **weapp 真机渲染**吗？（不是 H5，不是"能编译"） | 见下方探针 |

**规则（强制）**：

1. **禁用原生 HTML 交互/媒体标签做 weapp 可达控件**：`<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>`。必须用 Taro 组件（`View/Image/Button/Input/Textarea/Text`）或 platform 封装。H5 专用标签（如 `<input type="file">`）**必须**包在 `{!env.isMiniProgram && (...)}` 内。
2. **验证必须包含「控件可见可点」**，不得以「构建 exit 0 / 文案在产物里」代替。可用下方**产物探针**做静态兜底 + 真机截图/操作确认交互控件。
3. **复用组件前先确认其跨端可用性**：`ImageUploader` 曾为 H5-only（已修）；引入任何共享组件到 weapp 流程前，先核对其是否含原生 HTML 标签（下方探针可查产物）。

**产物探针（编译后 wxml 不得含原生 HTML 标签，`base.wxml` 除外）**：

```bash
cd frontend-mobile && nvm use 22 && npm run build:weapp && \
  grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'
# 输出为空 = 通过；有输出 = 该 wxml 对应的控件在 weapp 不渲染（REJECT）
```

**审计清单**：
- diff 新增 weapp 可达的原生 HTML 交互/媒体标签（未包 `!env.isMiniProgram`）→ **REJECT**
- 核心流程（创建/支付/收货/发货/归还/发回…）的任一应做操作**没有可见可点的控件** → **REJECT**（附角色×状态沙盘表说明缺哪一步/哪个控件）
- 仅凭构建通过 + grep 文案存在就宣告前端验证通过 → **REJECT**

### ⚠️ 富文本渲染组件红线（#1907 沉淀）

> **原理**：微信小程序 `<rich-text>` 是独立原生组件，其内部 HTML 节点既不受 page/body 外部 CSS 影响（`img{max-width:100%}` 对 H5 有效、对 weapp 无效），也不响应 onTap 事件——因此无法直接约束图片宽度、无法挂载 images preview。
> **对策**：所有富文本渲染必须统一走共享组件 `RichContent`（`frontend-mobile/src/components/RichContent.jsx`），由其在内部完成 origin 推导、URL 规范化、图片内联 `max-width` 注入、图片拆分渲染（`<Image>` + 点击 previewImage 多图横滑）。

| 规则 | 说明 |
|------|------|
| **必须** 用共享组件 `<RichContent html={...} />` | 新增页面/组件渲染任何富文本（含图片）一律走它，调用方只传 `html`，无需关心 origin/分片/预览细节 |
| **禁止** 裸 `<RichText nodes={...} />` | 直接 import `@tarojs/components` 的 RichText 渲染含图片的富文本 → weapp 图片溢出 / 不可预览 |
| **禁止** 新写富文本 HTML 片段解析逻辑 | `splitRichTextImages`/`injectResponsiveImageStyle` 已收拢在 `utils/content.js`，新逻辑须扩展该模块而非旁路复制 |

#### 审计清单

- **diff 新增裸 `<RichText`（排除 `RichContent.jsx`/`taro-shim.js`）→ REJECT**（weapp 富文本图片静默失效/不可预览，不可接受）
- 新富文本图片处理逻辑若有在 `utils/content.js` 之外的复制实现 → REJECT
- 存量 `RichText` 直用已由 #1907 收敛，后续新增一律必须 `RichContent`

### ⚠️ 跨端导航排查方法论（#1665 沉淀）

「点击按钮无反应、无错误提示」的排查顺序（按成本递增）：

1. **后端日志**：`tail backend/backend.log` 或预生产 `journalctl`——**无对应请求 = 纯前端问题**（按钮 disabled / JS 错误 / 导航失败）
2. **按钮状态**：`disabled={grandTotal <= 0}` 类条件是否满足（灰色按钮点击本来就静默）
3. **JS 运行时错误**：要求用户提供 Console 截图（React 事件处理器内抛错不会崩页面，但 console 有报错）
4. **⚠️ 关键：验证运行时的平台转换层**——共享 .jsx 的跨端行为不能只看源码！检查 weapp 构建产物中该页面的编译结果（`dist-weapp/pages-weapp/<page>/index.js`），确认 `navigate('/xxx')` 被 Taro 兼容层转换为 `'/pages/xxx/index'`（错误）而非实际存在的 `'/pages-weapp/xxx/index'`
5. **静态审计盲区**：路由存在（App.jsx / app.config.ts）、调用点存在 ≠ 运行时可用——Taro shim 的路径转换错误在源码和路由表里都"看起来对"

**本案例教训（#1665 去结算）**：多轮排查（路由→storage key→乐器状态→grandTotal 计算）后才在构建产物中发现 `common.js` 模块 9350 的 `useNavigate` 实现 `var t="/pages"+e+"/index"`——**第 4 步应在第 2 步之后就做**，能省 90% 时间。

**审计清单补充**（frontend-ui-interaction-check）：共享 .jsx 的任何 `navigate('/xxx')` 调用必须验证 weapp 端路径映射，或要求跨端封装（`nav()` 模式），否则 REJECT。

### ⚠️ lineHeight 数字 = 倍数陷阱（#暖心提示 沉淀）

> 来源：确认订单页「暖心提示」上下留白 120/210px——`lineHeight: 20`（数字）编译为无单位 CSS → 被解释为 **20 × fontSize(11) = 220px** 行盒，11px 文字垂直居中于 220px 行盒，上下各 ~104px 留白。

**规则**：
- React 与 Taro 都把 `line-height` 视为 **unitless 属性**（数字不加 px）——与 `width`/`padding`/`fontSize` 不同！
- `style={{ lineHeight: 20 }}` = CSS `line-height: 20` = **20 × fontSize**（倍数），**不是 20px**
- 要精确像素必须写字符串：`lineHeight: '20px'`
- 仅当确实想要倍数时才用数字（如 `lineHeight: 1.4` 是合法用法）
- 排查方法：`grep -rn "lineHeight: [0-9]" frontend-mobile/src/`（排除字符串与 1.x 倍数）
- **审计清单**：`.jsx`/`.js` 中 `lineHeight: <整数>` 直接 REJECT（除非明确倍数意图），要求改 `'<n>px'` 字符串

### ⚠️ 前端实现先搜索类似实现（#归还页 沉淀）

> 来源：归还页（ReturnConfirm）与发货页（ShippingInterface）同一套业务（物流信息+拍照留档），却实现了两套不同的控件：
> - 输入框：发货页用 Taro `<Input>`（跨端可用）；归还页用原生 `<input>`（**weapp 不渲染为可编辑控件** → 无法输入）
> - 拍照：发货页自实现 PhotoCapture（weapp 有「拍摄」按钮）；归还页用 `ImageUploader` 组件（**全 HTML 标签 div/img/button → weapp 整块不渲染** → 无添加按钮）

**规则（强制）**：
1. **实现任何 UI 功能前，先搜索仓库是否已有类似实现**：`grep -rn "关键词" frontend-mobile/src/`（如拍照/上传 → PhotoCapture/ImageUploader；物流输入 → ShippingInterface）
2. 同业务域页面（发货/归还/接收）必须**复用同一套控件实现**，差异字段（如物流费）用条件渲染，不复制新实现
3. 跨端页面**禁止原生 HTML 标签**（`<input>/<div>/<img>/<button>/<span>`）做交互控件——weapp 不渲染！必须用 Taro 组件（`<Input>/<View>/<Image>/<Button>`）或 platform 封装
4. **审计清单**：diff 中出现新的原生 HTML 标签交互控件、或与既有页面重复的 UI 实现 → REJECT，要求复用/改造既有控件

### ⚠️ weapp 按钮高度/样式陷阱（#归还页 沉淀）

> 来源：提交归还按钮"明显比其他页高"。根因：weapp 端 Taro `<Button>` 是**原生 button 元素，自带默认样式**（padding/margin/line-height），className 的 `py-3` 等 Tailwind 类可能被原生默认样式叠加/干扰；Checkout 等页用**内联 style 固定 height 才可靠**。

**规则**：
- weapp 端按钮要精确高度 → **内联 style 固定**：`style={{ width:'100%', margin: 0, height: 48, display:'flex', alignItems:'center', justifyContent:'center' }}`（Taro Button 默认 `margin` 也会干扰，必须显式 `margin: 0`）
- 按钮/输入框等控件高度以**全站基准**统一（如提交按钮 48px），不靠 `py-*` 推算
- **审计清单**：新按钮依赖 className 高度且未显式 `margin: 0` → 提示核对 weapp 渲染高度；同一页面/同域按钮与基准高度不一致 → REJECT

### ⚠️ 参数解析跨端一致性（#归还页 沉淀）

> 来源：weapp 跳转 `?order=&instrument=` 传参，组件却用 `useParams().orderId`（H5 路径参数）读取——weapp 下 orderId 为空、instrument 未传 → 页面数据加载失败。H5 用路径参数 `/return/:orderId`，weapp 用 query 参数，**同一组件必须兼容两种来源**。

**规则**：
- 共享 .jsx 读参数必须**双源兼容**：`const id = useParams().id || searchParams.get('id') || searchParams.get('order') || ''`
- **跳转方与接收方参数名必须一致**：weapp 跳转 URL 与组件读取的 key 逐字核对（`?order=` vs `get('order')`）
- **审计清单**：跳转 URL 参数与目标页读取参数不一致、或组件只读一种来源 → REJECT

### 📌 跨端页面参数统一约定（#1674 沉淀）

> 来源：#1674——双源兼容是治标（H5 路径参数 vs weapp query 两套格式并存，已致 `PUT /orders/null/delivery` 等事故）。两端（H5 react-router / weapp Taro 兼容层）均支持 `useSearchParams()` 读 query → **统一 query 格式**，消灭 useParams 兼容。

**规则（强制）**：
- **跳转一律 query 格式**：`/return?order_id=xxx`、`/receive?order_id=xxx`、`/return-settlement?order_id=xxx`、`/staff/shipping?order_id=xxx`——**禁止路径参数**（`/return/:orderId`）作为新跳转方式（H5 旧路由保留兼容老链接）
- **参数名统一**：订单类参数一律 `order_id`（禁 `order` / `orderId` / `id` 混用）；乐器 `instrument`；页面自身参数 `key`/`id` 按语义
- **读取一律 `searchParams.get('order_id')`**：共享 .jsx **禁止 `useParams()`** 读取（weapp 无路径参数）
- **审计清单**：diff 中共享 .jsx 出现 `useParams`、或跳转 URL 含 `/:xxx` 路径参数、或参数名非 `order_id` → REJECT

### 📌 提交按钮文本规范（客户体验统一方法论）

> 来源：#归还页 调查——各页按钮文本/进行中文案不统一（提交/提交归还/确认支付/发起支付 + 提交中/处理中/确认中 混用）。按钮文本是用户感知操作意图的第一触点。

**规则**：
1. **动词 + 宾语**（行动导向）：`提交归还` / `提交发货` / `确认支付` / `发起支付` / `支付会员费` / `确认退款`——**禁止裸动词**（『提交』『确认』必须带宾语）
2. **支付/退款类按钮带金额**：`确认支付 ¥6000.00`、`发起支付 ¥0.99`（金额两位小数，`¥xx.xx`）
3. **进行中状态统一**：`处理中...`（所有页面一致，不得混用 提交中/确认中/处理中）
4. **disabled 状态**：按钮灰显（内联 style `opacity` 或灰底）+ **文本说明前置条件**（如 `请先拍照存档` / `请填写物流信息`），让用户知道为什么不能点
5. **成功反馈**：轻操作 toast（`发货成功`）+ 业务跳转；重操作（支付/退款）进对应结果页
6. **审计清单**：diff 出现裸『提交』『确认』按钮、或 `提交中/确认中` 等非 `处理中...` 文案 → REJECT 要求按本规范统一

### 页面入口架构

```
src/pages/
├── Home.jsx                    ← 唯一业务逻辑 (两端共用)
├── home/
│   └── index.tsx               ← 薄壳: export { default } from '../Home'
├── Profile.jsx                 ← 唯一业务逻辑
├── profile/
│   └── index.tsx               ← 薄壳: export { default } from '../Profile'
...

app.config.ts                   ← Taro 页面注册 (指向 .tsx 薄壳)
```

> **页面注册一致性（#1989）**：`app.config.ts` 的 `h5Pages` 每个条目必须存在对应 `src/pages/<kebab>/index.tsx` 薄壳（`weappPages` ↔ `pages-weapp/<p>/index.tsx` 同理）；**新增页面时两端注册 + 薄壳 + 路由必须同一提交内完成**，否则 `npm run build:h5` 直接失败（`Module not found: pages/<kebab>/index`）。H5 构建验收以 `npm run build:h5` **实际退出码**为准（不得仅凭「H5 构建 ✅」的口头声明）。

---

## Build & Development Commands

### Database Access (PostgreSQL)

```bash
# Access PostgreSQL in development environment
docker exec -it jobmaster-postgres psql -U tuneloop_user -d postgres
```

### Package Managers
**Detect package manager by checking for:**
- `package-lock.json` → Use `npm`
- `yarn.lock` → Use `yarn`
- `pnpm-lock.yaml` → Use `pnpm`

### Common Commands
```bash
# Install dependencies
npm install        # or yarn, pnpm install

# Development server
npm run dev        # or yarn dev, pnpm dev

# Build for production
npm run build

# Run linter
npm run lint

# Run type checking
npm run typecheck  # or npm run tsc

# Run tests
npm test           # or npm run test
npm run test:watch # Watch mode
npm run test:unit  # Unit tests only
npm run test:ui    # Component tests

# Run a single test
npm test -- path/to/test.spec.ts
npm test -- --testNamePattern="test description"
```

### Framework-Specific Commands
- **Next.js**: `next dev`, `next build`, `next lint`
- **Vite**: `vite`, `vite build`
- **Create React App**: `react-scripts start`, `react-scripts build`
- **Turborepo**: `turbo run dev`, `turbo run build`, `turbo run lint`

## Learning More
As the codebase grows, this file should be updated with:
- Specific commands from `package.json` scripts
- Project-specific architectural decisions
- Component library conventions
- API patterns and data fetching strategies
- State management patterns
- Styling conventions (CSS modules, styled-components, etc.)

> Detailed UI specifications, navigation structure, permissions, and code locations: see `docs/spec/ui/ui.md`

---

## 🛡️ 前后端集成审核清单 (Frontend-Backend Integration Audit Checklist)

> 统一审核框架，源自 #403（路径重复）、#697（参数名不匹配 + api.get 丢参）、#695（数据一致性审计遗漏）等教训。
> **每次审核新增/修改 API 端点时，必须逐项检查以下 5 个维度。**

### 维度 1：路径一致性 (Path Contract)

| 检查项 | 说明 |
|--------|------|
| 前端调用路径 vs 后端注册路由是否一致 | `api.js` 中的 `/xxx` 必须与 `main.go` 中注册的路径匹配 |
| baseURL 是否导致路径前缀重复 | `API_BASE_URL = '/api'`，前端不应再加 `/api` 前缀（#403 教训） |
| 后端路由是否实际存在 | 前端调用的端点必须能在 `main.go` 中找到对应注册 |

**检查方法：**
```bash
# 提取后端所有路由
grep -E '^\s+\w+\.(GET|POST|PUT|DELETE|PATCH)' backend/main.go

# 提取前端所有 API 调用路径
grep -rn "api\.\(get\|post\|put\|delete\)\|request(" frontend-pc/src/services/api.js | grep -oP "'/[^']*'" | sort -u

# 对比差异
diff <(grep -oP "'/[^']*'" frontend-pc/src/services/api.js | sort -u) <(grep -oP '"\/[^"]*"' backend/main.go | sort -u)
```

### 维度 2：参数名一致性 (Parameter Contract)

| 检查项 | 说明 |
|--------|------|
| Query 参数名：前端发送名 vs 后端 `c.Query()` 读取名 | 如前端发 `?identifier=` 但后端读 `c.Query("phone")` → 400（#697 教训） |
| Body 字段名：前端发送名 vs 后端 `ShouldBindJSON()` 结构体字段名 | 如前端发 `{ amount }` 但后端要求 `{ damage_amount }` → 绑定失败 |
| 分页参数命名约定 | 前端常用 `pageSize`（camelCase），后端常用 `page_size`（snake_case）——必须确认对应关系 |
| 传输层是否实际发送参数 | 确认 `api.get` 等 HTTP 方法函数是否支持并传递了调用方传入的 params（#697 教训：旧 `api.get` 忽略第二个参数） |

**检查方法：**
```bash
# 后端 handler 读取的所有 query param 名
grep -n 'c\.Query\|c\.DefaultQuery' backend/handlers/*.go | grep -oP 'Query\("([^"]+)"' | sort -u

# 前端发送的所有 query param 名
grep -rn 'params:' frontend-pc/src/ --include='*.js' --include='*.jsx' | grep -oP '(\w+):' | sort -u

# 后端结构体绑定字段
grep -n 'ShouldBindJSON\|ShouldBind\|json:"' backend/handlers/*.go | head -40
```

### 维度 3：响应访问模式 (Response Contract)

| 检查项 | 说明 |
|--------|------|
| 前端访问 `response.code` vs `response.data.code` | `request()` 返回完整 JSON `{ code, data, message }`，应使用 `response.code` |
| 前端访问 `response.data.xxx` vs `response.xxx` | 内层数据在 `response.data` 中，列表应为 `response.data.list` |
| 前端检查的成功码是否与后端一致 | 后端成功返回 `code: 20000`，前端不应检查 `=== 20100` |

**标准响应访问模式：**
```js
const result = await staffApi.list(params)
if (result.code === 20000) {        // ✅ 正确：result 是完整响应
  const list = result.data?.list     // ✅ 正确：data 是内层数据
  const total = result.data?.total
}
```
```js
if (result.data.code === 20000) {   // ❌ 错误：多了一层 data
  const list = result.data.data?.list // ❌ 错误：应该是 result.data.list
}
```

### 维度 4：数据源权威性 (Data Source Authority)

| 检查项 | 说明 |
|--------|------|
| 用户/权限操作是否以 IAM 为准 | 本地 DB 仅是缓存，操作顺序：先调 IAM → 再更新本地（#685 教训） |
| 数据隔离是否使用 JWT claims | 禁止用 `c.GetString("tenant_id")`，必须用 `middleware.GetTenantID(ctx)`（#688 教训） |
| Update 操作是否显式加 WHERE | GORM Update 回调未注册自动 scoping，必须手动加 `WHERE tenant_id = ?`（#688 教训） |

### 维度 5：环境一致性 (Environment Contract)

| 检查项 | 说明 |
|--------|------|
| Token 签发方与验证方是否同一实例 | 两套 beaconiam 有独立 RSA 密钥对，混用必报 `crypto/rsa: verification error`（#JWT 教训） |
| `BEACONIAM_INTERNAL_URL` 是否指向正确的实例 | Dev=5561, Prerelease=5560，不可混用 |
| 前端 baseURL 是否与当前环境匹配 | Dev: `/api` → Vite proxy → 5557, Prerelease: 不同的代理配置 |

> **端点表核对（强制）**：计划/单据里出现的每个端点都必须用 `scripts/api-endpoint-check.sh --check <文件>` 过一遍，
> 见下节「Endpoint Table Rule（计划 / 单据）」。

---

### Endpoint Table Rule（计划 / 单据）

> 来源：#2772 —— 计划与跟踪单按 handler 名臆造端点路径，实测 14 条**全部不存在**（`/merchant/discount-policies`
> → 真实是 `/admin/discount-policies`；`/addresses` → 真实是 `/user/addresses` …），导致实现与验收阶段反复返工。

**规则（强制）**：

1. 端点的**唯一权威**是 `backend/main.go` 里的路由注册（`r.Group("/api")` 下的 `METHOD("/path")`）。
   计划、跟踪单、验收清单中出现的每个端点必须写成 `METHOD /api/path`（含方法 + 完整路径）。
2. 端点的来源必须可复现：附上 `bash scripts/api-endpoint-check.sh --extract` 的输出（或 `--check <文件>` 的
   `OK=n UNKNOWN=0` 结论），不得只写「参见某 handler」。
3. **禁止**按 handler 名 / 函数名 / 表名直接翻译成路径；**禁止**沿用旧版路径（`/merchant/...`、`/addresses`）。
4. 交付前自查：`bash scripts/api-endpoint-check.sh --check <计划或单据文件>` 必须 `UNKNOWN=0`
   **且 `TOTAL>0`**；`TOTAL=0` 时脚本输出 `WARN:NO_ENDPOINTS_FOUND` 并 exit 1（空文件/纯散文不算通过）——
   有未知端点时先改文档，不得在实现阶段「按文档补路由」（那是需求变更，要另立 Issue）。
5. 文档漂移统计用 `bash scripts/api-endpoint-check.sh --coverage --json`（只报告，不判定阈值）。
6. **缺 `/api` 前缀同样判违规**（#2946）：`--check` 对 `POST /merchant/discount-policies`、
   `PUT /addresses` 这类裸路径输出 `BAD_PREFIX: <METHOD> <原始路径> (line N)` 并计入 unknown（exit 1），
   **不会**自动补前缀后放过。复现：`bash scripts/api-endpoint-check.sh --check <文件>`；
   修法一律是把单据里的引用写成完整 `/api/...` 路径。方法集含 `HEAD`/`OPTIONS`
   （与外部 `ENDPOINT_RE` 对齐），因此外部触发不会因方法过滤而空转。

**本次实测的 14 条偏差（全部不存在，用作反例）**：

> 表内路径为 #2772 的**历史原文**（缺少 `/api` 前缀的形态）；正式单据必须写完整 `METHOD /api/path`，
> `--check` 会对裸路径报 `BAD_PREFIX`（见规则 6）。

| 臆造路径（不存在） | 真实注册 |
|---|---|
| `POST /merchant/discount-policies` | `POST /admin/discount-policies` |
| `POST /merchant/discount-codes` | `POST /admin/discount-codes` |
| `PUT /merchant/gift-policies` | `PUT /admin/gift-policies` |
| `PUT /merchant/instruments/:id/promo-overrides` | `PUT /instruments/:id/promo-overrides` |
| `PUT /merchant/membership-levels/:id/benefits` | `PUT /admin/membership-levels/:id/benefits` |
| `POST /merchant/membership-levels` | `POST /admin/membership-levels` |
| `PUT /merchant/membership-levels/:id` | `PUT /admin/membership-levels/:id` |
| `POST /merchant/users/:id/points` | `POST /admin/user-management/:id/points-grant` |
| `PUT /admin/warning-settings` | `PUT /warning-settings` |
| `PUT /merchant/webhook` | `PUT /merchant/notification-webhook` |
| `POST /addresses` | `POST /user/addresses` |
| `POST /guarantors` | `POST /user/guarantors` |
| `POST /leases` | `POST /merchant/leases` |
| `POST /deposits` | `POST /merchant/deposits` |

**审计清单**：

- 计划/单据出现端点但未附 `--extract` 来源 → REJECT。
- 计划/单据的端点在 `--check` 下报 `UNKNOWN_ENDPOINT` → REJECT（先改文档）。
- 同一端点在不同单据里方法不同（如 `PUT` vs `POST`）→ REJECT。

---

### 历史案例索引 (Historical Incident Reference)

| 日期 | Issue | 类型 | 维度 | 一句话描述 |
|------|-------|------|------|-----------|
| 2026-04-30 | #403 | 路径重复 | 1-路径 | 前端 `baseURL='/api'` + 方法内又写 `/api/` → `/api/api/xxx` |
| 2026-05-06 | JWT | 密钥不匹配 | 5-环境 | Dev/Prerelease 各自 RSA 密钥，token 混用 → verification error |
| 2026-05-23 | #685 | 数据源 | 4-数据源 | 本地 DB 当权威源，IAM 侧无数据 → 用户无法访问 |
| 2026-05-29 | #688 | 数据隔离 | 4-数据源 | `c.GetString` 返回空 + GORM Update 无 scoping → 跨租户泄漏 |
| 2026-05-30 | #695 | 审计盲区 | 2-参数 | 数据一致性审计只查字段值，未查 API 参数名 → 漏掉 #697 |
| 2026-05-30 | #697 | 参数名+传输层 | 2-参数 | `api.get` 忽略第二参数 + `identifier` ≠ `phone`/`email` → 400 |

### 2026-05-06 JWT 密钥不匹配 — 检查方法备忘

```bash
# 对比各 beaconiam 实例公钥
curl -s http://localhost:5560/api/v1/auth/public-key.pem | sha256sum
curl -s http://localhost:5561/api/v1/auth/public-key.pem | sha256sum

# 解码 token 查看签发方
echo "TOKEN" | cut -d. -f2 | base64 -d 2>/dev/null | jq '.iss'

# 确认后端配置（在仓库根目录执行，路径随机器不同）
grep "BEACONIAM_INTERNAL_URL" .env
```

---

*Last updated: 2026-05-06*

---

## Page URL Checklist

Add new pages must verify:
- [ ] Support list page URL (`/:page`)
- [ ] Support detail page URL (`/:page/:id`)
- [ ] Support edit page URL (`/:page/:id/edit`)
- [ ] Support create page URL (`/:page/new`)
- [ ] URL updates correctly after operations
- [ ] Browser forward/back works correctly
- [ ] Left menu active state syncs correctly

## Properties & Instrument Level

### Properties Data Model

> **平台级资源声明**: Categories, Properties, and PropertyOptions are **platform-level shared resources** — readable by all authenticated users, writable only by namespace_admin (cus_perm: `category:manage`, `attribute:manage`). The `tenant_id` on these models stores creator metadata, NOT access scope.

```
properties (属性定义)              property_options (属性选项)         instrument_properties (乐器属性)
├── id                            ├── id                             ├── id
├── name                          ├── property_id (FK)               ├── instrument_id (FK)
├── property_type                 ├── value                          ├── property_id (FK)
├── is_required                   ├── status (pending/confirmed/abort) └── ...
├── unit                          ├── alias (FK → property_options.id)
├── scope_type (global/category/  ├── scope_category_id (FK → categories.id)
│    property)                    └── scope_parent_value (varchar)
├── related_category_id (FK)
└── related_property_id (FK)
```

**Scope Types**:
- `global` — 与类别无关（如"产地"），所有乐器共享同一套属性值
- `category` — 与类别相关（如"品牌"），属性值按 `scope_category_id` 隔离
- `property` — 与父属性相关（如"型号"依赖"品牌"），属性值按 `scope_parent_value` 隔离

### Property Value Approval Workflow

属性值有三种状态：`pending`（待核定）→ `confirmed`（已核定）/ `abort`（已废弃/别名）

**场景一：核定** — 新值合理，直接采用 → `PUT /api/property/confirm { property_id, value }` → status=confirmed

**场景二：归并** — 应使用已有值（如 "yamaha" → "雅马哈"） → `PUT /api/property/merge { property_id, source_value, target_value }` → source.status=abort, source.alias=target.id，已使用该值的乐器自动更新

**场景三：修正** — 接受但需改名（如 typo 修正） → `PUT /api/property/confirm { property_id, value, new_value }` → 创建 new_value(confirmed)，原值 status=abort, alias=new.id，已使用该值的乐器自动更新

**别名自动映射**：当用户输入已知别名值时，后端 `processPropertiesWithScope` 自动解析为标准值（透明替换，无需再次审批）

### Create Instrument with Properties

When POST /api/instruments includes `properties` field:
1. Look up property definition by `key` in `properties` table (`name = key`)
2. Determine scope: `scope_type=category` → use instrument's `category_id`; `scope_type=property` → use parent property's value
3. Match options by `property_name`, `value`, `scope_category_id`, `scope_parent_value` in `property_options` table
4. If option has `alias` → auto-resolve to target option's value (别名自动映射)
5. Auto-create missing options with `status = 'pending'` (inheriting scope fields)
6. Create `instrument_properties` association records

### Instrument Level Data Model

```sql
instrument_levels
├── id (UUID, PK)
├── caption (varchar) - display name: 入门/专业/大师
├── code (varchar) - code: entry/professional/master
└── sort_order (int) - sort order
```

Usage:
1. Prefer `level_id`: `POST /api/instruments {"level_id": "uuid-here", ...}`
2. Backward compatible: `POST /api/instruments {"level": "专业", ...}` (auto match)
3. Fallback: if level not defined in instrument_levels table, use legacy string mapping

---

*Migrated from prompts/project.md during consolidation*-

---

## Instrument Image Hierarchy（乐器图像分层规范）

> 来源：#1099 — 避免后端图像字段在前端各处混用，定义每类图像的使用范围。
> 统一存储架构：见 `docs/topics/media/media_directory.md`。

### 数据库字段分类

| 来源 | 存储 | 字段 | 用途 |
|------|------|------|------|
| `instruments.poster` | `text` | 乐器海报 | 大尺寸封面图，仅用于乐器详情页 |
| `instrument_media` (is_display=true) | `storage_key` | 展示图片 | 选定的乐器展示照，详情页用原图，列表/订单卡片用小图(≤128px) |
| `instrument_media` (is_display=false) | `storage_key` | 流程记录图 | 发货/收货/定损等环节中手机随手拍的记录照，仅在员工乐器详情日志面板中使用 |
| `instrument_media` (file_type='video_thumb') | `storage_key` | 视频缩略图 | 乐器视频的封面图，在列表/详情页显示 |
| `instruments.images` | `jsonb` (array) | 旧版图片数组 | 过渡期兼容字段，新功能不应再写入此字段 |

### 前端引用规则

| 图片类型 | 顾客详情页 | 员工详情页 | 员工日志面板 | 乐器列表 | 订单卡片 | 订单详情 |
|----------|:---:|:---:|:---:|:---:|:---:|:---:|
| Poster / 海报 | ✅ 原图 | ✅ 原图 | ❌ | ❌ | ❌ | ❌ |
| Display 展示图 (is_display=true) | ✅ 原图 | ✅ 原图 | ❌ | ✅ 小图(128px) | ✅ 小图(128px) | ✅ 小图(128px) |
| Process 记录图 (is_display=false) | ❌ | ❌ | ✅ 原图 | ❌ | ❌ | ❌ |
| Video 缩略图 | ❌ | ✅ 替代视频 | ❌ | ❌ | ❌ | ❌ |

### API 字段命名约定

| API 字段 | 对应数据源 | 说明 |
|----------|-----------|------|
| `cover_image` | `instrument_media` WHERE is_display=true LIMIT 1 → `{storage_key}_thumb.jpg` | 列表/卡片用封面小图 |
| `images` (instrument) | `instruments.images` JSONB | 旧版字段，逐步废弃 |
| `poster` | `instruments.poster` | 详情页海报 |

---

## Repair Request Tables（维修工单表字段说明）

> 来源：#1110 — 客户维修工单流程数据模型。

### 表结构

| 表 | 说明 | 关键字段 |
|----|------|---------|
| `user_instruments` | 用户自有乐器 | id, user_id, sn, instrument_type, brand, model |
| `repair_requests` | 维修工单 | id, tenant_id, site_id, user_id, user_instrument_id, status(11个状态), description, quote_amount, inspection_fee, shipping_fee, tracking_number, return_tracking_number, worker_id |
| `repair_request_records` | 维修工单日志 | id, repair_request_id, worker_id, comment, photos, record_type |
| `appeals` | 申诉（定损/维修工单通用） | id, tenant_id, site_id, category, object_type, object_id, appellant_id, description, images, status |

### 状态枚举

```go
pending_ship → shipping → inspecting → quoted → pending_payment → pending_cancel → repairing → return_pending → returned → closed → appealing
```

---

## 维修页角色×页面矩阵

> 来源：#1109审计复盘。多角色项目中，每个页面必须明确各角色分别看到什么内容。

### 移动端维修相关页面

| 页面 | 顾客 (USER) | 网点员工 (site_member/admin) | 维修师傅 (repair_technician) | 商户管理员 (merchant_admin) |
|------|:---|:---|:---|:---|
| `/my-repairs` | 我的维修工单列表 (repair_requests by user_id) + 创建按钮 | 本网点维修工单列表 + 待发回填物流 | 我的维修 (my repairs) + 质检中/维修中维修工单列表 | — (PC端) |
| `/repair` | ❌ | 验收面板（已修复乐器→通过/不通过） | 维修面板 + 接手 | — |
| `/repair-request` | 维修工单详情 + 确认/拒绝报价 + 支付 + 评价 | 查看维修工单详情 + 发回物流 | 质检+报价面板 / 维修中完成面板 | — |
| `/create-repair` | 创建维修工单（SN防抖+表单+网点选择） | — | — | — |
| `/receiving-repair-scan` | — | 收货智能匹配 | — | — |

### 底部导航 tab 差异

| 角色 | 首页 | 租赁 | 维修 | 我的 |
|------|:---:|:---:|:---:|:---:|
| 顾客 | ✅ | ✅ | ✅ `/my-repairs` | ✅ |
| 网点员工 | ✅ | ✅ | ✅ `/my-repairs` | ✅ |
| 纯维修师傅 (无 site_member) | ✅ | ❌ | ✅ `/my-repairs` | ✅ |
| 维修师傅 + site_member | ✅ | ✅ | ✅ `/my-repairs` | ✅ |

---



## 🔑 凭据管理（credentials.csv，Owner 2026-12-13）

- 项目根目录的 `credentials.csv` 由 Owner 维护（**已 gitignore**，`.gitignore` 第 98 行）。**需要账号时先查它**，不要重复向 Owner 索要，也不要自行猜测 / 枚举账号。
- 按任务所需**最小权限**选用：能只读就不取写权限账号；同一任务申请更高权限前先说明原因。
- 凭据**不得**出现在 Issue / 评论 / commit message / 日志 / 证据产物 / shell 回显中：读取后只在进程内使用（`export` 后不 `echo`），回执里只写账号标识与权限位，不写密码或完整 token。
- `credentials.csv` 缺失、或其中没有满足权限的账号 → **直接回报 Owner**；禁止改用其他账号越权执行，也禁止为此修改 `credentials.csv`。

---

## 🚫 红线禁令 (Absolute Prohibitions)

**严禁**：AI 不得自行终止任何非自己启动的进程（包括但不限于 `pkill`、`kill`、`fuser -k` 等命令）。
- 如需终止进程，**必须先告知用户**，由用户手动执行。

**严禁**：AI 不得自行修改数据库记录。
- 如需修改 DB，**必须先告知用户**，由用户手动执行或获得明确授权。

**严禁**：AI 不得自行修改生产服（prerelease/production）的数据和数据库定义（DDL）。
- 包括但不限于 `ALTER TABLE`、`CREATE TABLE`、`DROP TABLE`、`INSERT`、`UPDATE`、`DELETE` 等。
- 即使 SSH 可达，也**必须先与用户确认**，由用户决定是否执行。
- 此规则同时适用于开发环境的数据库，修改前也需确认。

**严禁**：API 调用链中**静默吞错**（silent error swallowing）。
- 任何 handler 调用外部 API（IAM / 微信支付 / 微信登录）返回 error 时，**必须将错误信息返回给前端**——不得仅 `log.Printf` 后继续执行，返回 HTTP 200。
- 包括但不限于：注册时微信绑定失败（WxBind 409）、IAM 创建用户失败、支付回调验签失败等。
- 违反判定：`if err != nil { log.Printf(...); /* 无 return */ }` 且后续代码路径可达 HTTP 200 → **红线违规**。
- 反例：#1637 注册时 WxBind 返回 409 被静默吞掉，用户注册成功但微信未绑定，换端登录收到 `wx_user_not_found`。

**严禁**：在 shell **双引号字符串内使用反引号 `` ` `` 或 `$()`**（命令替换会在“只想传文本”时**真实执行命令**）。
- 所有 Issue/Comment 正文、commit message、多行文本一律使用 **`--body-file <文件>`** 或 heredoc `<<'EOF'`（单引号 heredoc 不展开），**禁止** `--body "…`cmd`…"` 内联。
- 反例（2026-09-19 停机事故）：`gh issue comment 1984 --body "…`make release`…"` → bash 执行了 `make release`，**意外部署预生产**并因快照库缺列导致 `tuneloop-pre` 崩溃循环 ~8h（NRestarts≈5714）。事故记录见 #1986。
- 发布类命令（`make release` / `deploy.sh` / `weapp-upload-*`）只能由用户显式请求后执行，绝不允许作为命令替换的副作用发生。

**严禁**：提交**平台专属 / 本机专属**文件（会与其它平台的同名产物**互相覆盖**）。
- **共享文件只放跨平台内容**：Windows 专属的 Makefile 目标（`tunnel-ssh`/`mount-sshfs`/`check-uploads`/`ensure-junction` 等）、`NODE22_PATH`、`include backend/.env` / `include frontend-mobile/.env.local` 一律**本机化**——放入**未提交**的 `Makefile.local`（已 gitignore），不得写进共享 `Makefile`。
- **禁止提交**：平台原生依赖与产物（`node_modules/**`，含 `@esbuild/*`、`@rollup/*` 等平台包与 `.bin` shim）、编译二进制（`backend/service/tuneloop`、`backend/migrate` 等）、本机脚本/密钥（`scripts/sync-opencode.sh`、`oss-accounts.md`、`*.key`）、本机环境覆盖（`.env.local`）。
- **提交前自检**：`git status` / `git diff --cached --stat` 若出现上述路径（或任何 `node_modules/`、ELF/EXE 二进制、`.env*` 本机文件）→ **停止**，加入 `.gitignore` 并用 `git rm --cached` 移出索引（保留本地文件）。
- **`prepare.sh` 生成的软链属本机运行时状态（#3195）**：`scripts/{find_issue,opencode_gh,prepare,worktree-create,worktree-guard,cleanup-worktrees,cleanup-all-worktrees,escalation_router,escalation_causes,holdon,work_deps,node_id,need_more,dep_graph,parent_children,non_pipeline,check_unlabeled,check_agent_labels,prune_agent_labels,escalate_analysis}.sh`、`prompts/instructions{,.core,.work,.analyze,.review,.fixreview,.probe}.md`、`prompts/task-profiles.md`、`start.sh` 均已列入 `.gitignore`，由每台机器执行 `bash ~/.config/opencode/scripts/prepare.sh` 重建；**禁止** `git add -f`，也禁止 `git add -A` 后再用 `-f` 追回。新增 prepare 软链时必须同步 `.gitignore` 与 `scripts/verify-3195.sh` 的 29 条清单；本仓 `git ls-tree -r HEAD | awk '$1=="120000"'` 应恰为 **2** 个软链（`backend/uploads_prerelease`、`docs/topics/iam/iam.md`）。
- 反例（2026-09-19 #1970 合并）：main 的 Windows 版 `Makefile`（`NODE22_PATH` + `include frontend-mobile/.env.local` + `cmd //c`/sshfs 目标）与 Linux 构建服务器冲突；`frontend-pc/node_modules`（**36,845** 文件）、`backend/service/tuneloop`（36MB ELF）、`backend/migrate`（26MB ELF）被提交，跨平台/跨机构互相覆盖。

**严禁**：在 Issue / 计划 / 评论正文中写入**本机专属状态**（多节点协作下其他节点无法复现，会被当作项目事实去执行，产生错误结论或错误动作）。

- **只写项目级、可复现的事实**：仓库内文件路径与行号、`git ls-files` / `git log` / `git show` 的输出、代码符号、配置项、文档章节号。
- **禁止写入**：家目录或绝对路径形式的个人布局（把 `~/git/xxx`、`/tmp/opencode/...` 当成「我的主树/worktree」）、某台机器的 `git status` 条目数（如「主树 12 项 `M`」）、本地未入库文件、只有某节点才有的实验分支/脚本/进程、单机实测耗时（除非同时给出可复现命令并标明环境）。
- **需要记录本机观察时**：写成「在 #N 实施中观察到 X（命令：`...`）」，只保留可复现部分；不可复现的部分不写。确需保留时放进 Issue 评论并标明节点，不进正文。
- **平台差异不算本机状态**：Windows（Git Bash）无符号链接权限、macOS 自带 bash 3.2 等属于受支持平台的既知差异，可以写；「我这台机器没有 X」不算。
- 反例（#3024）：「不处理"主树 12 项 tracked 软链长期 `M`"的问题」——该计数只在跑过 `prepare.sh` 的某个节点上成立（`git show HEAD:<软链>` 的目标是另一台机器的家目录路径，本机工作树被改写为本机家目录下的同路径），其他节点读数不同或为 0。

**严禁**：用「我这边是 `status:wip`」这类叙述代替实时查询。状态一律以 `gh issue view <N> --json labels` 的结果为准，不写进正文。

---

## 🖥️ 生产服务器访问 (Production Server Access)

### SSH 配置

| 主机别名 | 主机名 | 用户 | 密钥路径 |
|----------|--------|------|----------|
| `cadenza` | `web.cadenzayueqi.com` | `root` | `~/cert/cadenza.key` |

```bash
# SSH 登录
ssh cadenza
```

### 生产服务

| 服务 | 路径 | 日志查看 |
|------|------|----------|
| **tuneloop** | `/opt/tuneloop/apps/tuneloop/service/tuneloop` | `journalctl --unit=tuneloop --since "8 hours ago" --no-pager` |
| **beaconiam** | `/opt/tuneloop/apps/beaconiam/service/beaconiam` | `journalctl --unit=beaconiam --since "8 hours ago" --no-pager` |

### 生产环境端口

| 项目 | Port |
|------|------|
| tuneloop Backend | 5558 (Prerelease) |
| beaconiam Internal | 5560 (NGINX) |
| IAM API | 5560 |

### 发布策略

- 部署流程为半手动流水线：`git push → 构建机 make release → Seafile → cadenza download.sh`
- **上传统一走 Seafile 迂回**（tuneloop 与 beaconiam 均如此，不再区分工作时间/非工作时间）：本地 `make release` 内已自动完成 `cp ~/test.zip → upload_to_seafile.sh → ssh cadenza "~/download.sh <pkg>.zip"`，无需手动 scp
- 生产服的版本快照按时间戳命名（如 `tuneloop_20260703-061912_720fb6c0`）
- 本地 Windows 开发机不参与部署链路（无 SSH 通道、无 Linux 构建环境）
- **`make release` 在哪台机器执行由本机守护进程配置决定（opencode #449）**：serve 配置的 `heavy:` 块 —— `local: true`（缺省，本机可跑）/ `local: false` + `remote_host: <ssh 目标>`（转交 heavy 结点）。先 `bash ~/.config/opencode/scripts/heavy-exec.sh --check` 确认位置，不要在任何文档里把某台主机写成唯一构建机
- `/opt/tuneloop/apps/tuneloop/` 内的 `service`/`www`/`mobile`/`database` 为指向版本快照的软链接
- **⚠️ deployment 脚本的主机副本需手动同步**：cadenza 实际执行的是 host-local 副本 `/opt/flow/deploy.sh`（预生产 `download.sh` 与生产 `release.sh` 共用同一份），repo 里 `scripts/cadenza/deploy.sh` 的改动**不会自动生效**，必须 `scp` 覆盖并核对两侧 `md5sum` + `wc -l`（#3288 实测主机副本 176 行，缺 #2105 属主块 → 修复静默失效）。运行期目录属主契约（`$TARGET_DIR` / `tmp` / `debug` / `uploads_private`（仅 tuneloop/tuneloop-pre）= `deploy:deploy 755`）与主机纠偏命令见 `docs/ops/cadenza-deploy-runtime-dirs.md`。
- **严禁**直接在生产服修改代码或运行 `go build`。所有变更必须先通过 Git → 构建打包 → 生产部署流程。
- **⚠️ 结构变化必须伴随迁移逻辑**（教训：#483 wx_user_bindings 新增表未迁移旧 `users.wx_openid` → 生产所有旧绑定用户微信登录 `wx_user_not_found`）。判断标准：合并前 `git diff` 涉及任何表/字段（含 AutoMigrate 模型、SQL 迁移、结构相关 DDL）时，必须同时提供迁移/回填方案，并在预生产执行 + 幂等重启验证。完整发布检查见 `docs/release-checklist.md`。
- **⚠️ 模型变更必须配 migration + 启动校验兜底**（#1716/#1715 教训）：新增/修改 `backend/models/*.go` 的持久化模型时，必须同步提供对应 migration SQL（up/down）；启动时 `validateDatabaseSchema` 会校验**全部持久化模型表存在**（缺失即 FATAL 拒绝启动），模型表必须加入 `modelsToValidate` 清单（非豁免模型）。豁免模型（无表/废弃）仅限 `confirmation_sessions` / `labels` / `damage_assessments`。对齐 opencode `/review` 的 `db-migration-check`（M1 迁移存在 / M2 启动执行 fail-fast / M3 校验覆盖 / M4 预生产验证）。
- **⚠️ 迁移工件断言 + 快照库恢复 SOP**（#1986 教训：预生产快照库 `orders.order_no` 在 `schema_migrations` 记录已应用却实际缺列 → 启动 FATAL）：
  - 迁移若**增表/增列**，必须同步在 `backend/database/db.go` 的 `defaultMigrationArtifacts` **登记断言**（版本 → 表/列）；启动 `verifyMigrationArtifacts` 交叉校验「`schema_migrations` 版本 ≥ N 但工件缺失」→ **FATAL 拒绝启动**（fail-fast，早于业务路由）。
  - **快照库恢复/重建后必须**：① 校验 `schema_migrations` 与实表工件一致（或直接依赖启动校验）；② 不一致时按迁移语义**重放缺失工件**（等价 DDL）；③ **禁止只改版本号**（会造成记录 ≠ 实表）。
- **beaconiam 结构迁移**：beaconiam 用启动时幂等迁移（`cmd/api/main.go` 的 `runXxxMigration` + `schema_migrations` 标记），不依赖 AutoMigrate 自动建列。读写路径如有旧机制遗留数据（如 `users.wx_openid`），同时提供运行时 fallback 双保险，避免迁移未跑时功能全断。

### beaconiam 部署方式（2026-08-14 起与 tuneloop 统一）

- beaconiam `make release` 与 tuneloop 一致：构建 `beaconiam_YYYYMMDD-HHMMSS_COMMITID.zip` → `cp ~/test.zip` → `upload_to_seafile.sh ~/test.zip /debug/uem-core/5.2/test` → `ssh cadenza "~/download.sh beaconiam_<ts>.zip"`
- `cadenza:~/download.sh` 用**固定 Seafile 分享链接**下载并执行 `sudo TUNELOOP_APPS_BASE=/opt/tuneloop-pre/apps ./deploy.sh <pkg>`——`deploy.sh` 按 zip 内目录名自动识别 beaconiam（预生产），**不再需要手动 `cd /opt/flow && TUNELOOP_APPS_BASE=... ./deploy.sh`**
- **生产部署**（预生产验证后）：`ssh cadenza 'cd /opt/flow && ./deploy.sh beaconiam_<ts>.zip'`（不带 TUNELOOP_APPS_BASE → 生产 `/opt/tuneloop/apps/beaconiam`）
- 注意：tuneloop 与 beaconiam 共用同一个固定 Seafile 链接（`test.zip`），两个 `make release` 需顺序执行（上传→立即 download.sh），不可并行

### 预生产环境完整更新流程（服务 + 小程序）

> ⚠️ **关键**：`make release` 只构建**后端 + PC 前端 + H5 移动端**，**不含小程序（weapp）**。若改动涉及小程序（`frontend-mobile/src/pages-weapp/`、`pages/`、`platform/`、`components/` 等），必须单独 `make weapp-build-pre` + `make weapp-upload-dev`，否则小程序仍是旧版（教训：2026-09-07 续期支付明细修复只跑 `make release`，小程序仍是旧版 `v1.0.c17f20b0`）。

#### 1. 服务端（后端 + PC + H5 移动端）

```bash
make release
# 自动：构建后端（注入 VERSION）+ PC + H5（mode prerelease）
#   → 打包 tuneloop-pre_YYYYMMDD-HHMMSS_COMMITID.zip
#   → cp ~/test.zip → Seafile 上传 → ssh cadenza "~/download.sh <pkg>.zip"
#   → cadenza deploy.sh 切换软链接 + 重启 tuneloop-pre + nginx
```

验证（逐项）：
```bash
# 服务状态
ssh cadenza "systemctl is-active tuneloop-pre"
# 端口（5562 IAM / 5563 PC / 5564 Mobile）
ssh cadenza "ss -tlnp | grep -E '556[234]'"
# 版本号
ssh cadenza "curl -s http://localhost:5563/api/config | grep -oE '\"version\":\"[^\"]*\"'"
# 迁移 + schema 校验
ssh cadenza "sudo journalctl -u tuneloop-pre --since '1 min ago' --no-pager | grep -iE 'migration|schema validation'"
# 后端 FATAL/panic
ssh cadenza "sudo journalctl -u tuneloop-pre --since '1 min ago' --no-pager | grep -iE 'FATAL|panic'"
# 前端 JS hash 已更新
ssh cadenza "curl -s -k https://prewx.cadenzayueqi.com/index.html | grep -oE 'index-[a-zA-Z0-9]+\.js'"
```

#### 2. 小程序（weapp，仅当改动涉及小程序时）

```bash
make weapp-build-pre
# 构建（prewx apiBaseUrl，TARO_APP_VERSION=1.0.<git短码>）+ 自动归档
# 输出归档号如 20260907-014231_1181c021

make weapp-upload-dev VERSION=20260907-014231_1181c021 APP_VERSION=1.0.0-dev DESC="描述"
# 上传开发版（appid wxcb44a1be70e356ed）
# ⚠️ 上传后需人工在微信公众平台后台「版本管理 → 开发版本」设为【体验版】分发，
#    否则测试者无法在手机微信打开新版本
```

#### 3. 版本号对照（各端「我的」页/页脚显示）

| 端 | 版本号来源 | 显示位置 |
|----|-----------|---------|
| 服务端 | `VERSION` 文件（发布时手动 bump） | `GET /api/config` 的 `version` |
| PC 前端 | `1.0.<git短码>`（FRONTEND_VERSION） | App.jsx 页脚 `v{/api/config.version}` |
| H5 移动端 | `1.0.<git短码>`（VITE_APP_VERSION） | 「我的」页底部 |
| 小程序 | `1.0.<git短码>`（TARO_APP_VERSION） | 「我的」页底部 `v1.0.<短码>` |

> 排查「版本没更新」：小程序显示 `v1.0.<短码>`，短码 = 构建时 `git rev-parse --short HEAD`。看到旧短码 = 小程序未重新构建上传（`make release` 不含 weapp）。

#### 4. 预生产数据修复（红线：必须用户授权）

```bash
# ⚠️ 预生产库是 tuneloop_pre_snapshot（非 tuneloop_pre）
ssh cadenza "docker ps | grep postgres"   # 取容器名
ssh cadenza "docker exec <container> psql -U tuneloop_user -d tuneloop_pre_snapshot -c 'UPDATE ...'"
```

---

### 发布后监控提醒（强制，来源 #1913 / #1929）

> **教训**：2026-09-13 生产因「DB schema 超前于部署包 + systemd 无限重启」静默崩溃 29h（~20k 次重启）才被人工发现。发布完成 ≠ 发布成功。

**规则**：AI 每次完成发布动作后（`make release` / `release.sh` 生产提升 / `weapp-upload-*`），**必须主动输出监控提醒**并向用户明确「发布后观察窗口」，不得在未提醒的情况下结束发布流程。提醒内容 = 发布确认 + 以下核对项 + 明确告知"若有异常立即回滚（上传更早归档/切回上一快照）":

**① 立即核对（发布后 5 分钟内，AI 应主动执行并报告）**：
```bash
ssh cadenza "systemctl is-active tuneloop"                     # active（不是 activating/auto-restart）
ssh cadenza "sudo journalctl -u tuneloop --since '5 min ago' --no-pager | grep -iE 'FATAL|panic' | head"   # 必须为空
ssh cadenza "curl -s localhost:5558/api/config | grep version"  # 版本号 = 预期
ssh cadenza "systemctl show tuneloop -p NRestarts"              # 重启计数不应持续增长
```

**② 观察窗口（≥30 分钟，提醒用户关注）**：错误率、`journalctl` 中 FATAL/panic、关键接口可用性（`web.cadenzayueqi.com` / `wx.cadenzayueqi.com`）、小程序真机核心路径（登录/下单/支付）。

**③ 迁移相关发布加严**：只要本次发布包含 `database/migrations/` 变更（或曾对生产库单独执行过迁移），监控窗口内必须确认 bootstrap 日志为「Successfully applied migrations + schema validation passed」，且**不得在验证前关闭终端/中断观察**。

> **迁移完整性纪律（#1913/#1929）**：发布快照中的 `database/migrations` 必须包含 `schema_migrations` 已应用过的**全部版本（up+down 成对）**——DB 版本超前于包会导致启动 `FATAL: database schema is AHEAD of this build (db=…, package max=…) — this package is outdated`（停机根因 #1913）。unit 应配 `StartLimitBurst` 防热循环（`scripts/cadenza/deploy.sh` 启动前会 WARN 检查）。

**④ 小程序发布**：提醒用户在微信后台「提交审核 → 发布」，并说明 AI 无微信后台权限、无法监控审核状态。

---

### 部署流程 (Deployment Flow)

```bash
# 1. 本地构建发布包（含 Go 二进制 + PC 前端 + 微信前端 + DB 迁移文件）
make release
# 产物: tuneloop_YYYYMMDD-HHMMSS_COMMITID.zip

# 2. 上传到生产服 /opt/flow/
# 注：scp 直传到 cadenza 链路不稳定（北京时间上班时段大概率失败）。
# 上传 zip 到 /opt/flow 后，SSH 执行：
ssh cadenza

# 3. 解压并切换软链接（自动重启服务）
cd /opt/flow
./deploy.sh tuneloop_20*.zip

# 4. 验证
sudo journalctl -u tuneloop --since "30 seconds ago" --no-pager | grep -E "listening|error|FATAL"

> **预发布→正式升级**：如需将 pre-release 包提升为正式版本，在 cadenza 上执行：
> ```bash
> cd /opt/flow && ./release.sh tuneloop-pre_20260717-184337_55758503.zip
> ```
> 该脚本将重命名 `tuneloop-pre` → `tuneloop` 并重新打包后调用 `deploy.sh`。
```

### scp/二进制部署陷阱

- **scp 常超时**（上班时段几乎必然失败）：scp 多个文件单独复制时，混合在 ssh 命令链中会导致整体超时。
- **binary 升级失败后必须验证**：即使 scp 显示完成，也应 SSH 登录 `md5sum` 比对二进制是否真的被覆盖。
- **正确的部署顺序**：
  ```bash
  scp BINARY cadenza:/tmp/          # 先单独上传
  ssh cadenza                       # 再 SSH 登录执行
  sudo systemctl stop SERVICE       # 停止服务
  cp OLD NEW_BACKUP                 # 备份旧版
  cp /tmp/BINARY TARGET             # 复制新版
  sudo systemctl start SERVICE      # 启动服务
  ```
- **看不到日志不等于成功**：scp 完成后不验证二进制 hash 和 service 重启状态，可能跑着旧版。`sudo journalctl -u SERVICE --since "1 min ago"` 确认新进程已启动。

### 远程数据库访问 (Remote Database Access)

> **⚠️ 预生产库名（2026-08-30）**：预生产 tuneloop=`tuneloop_pre_snapshot`、IAM=`beaconiam_pre_snapshot`（**不是** `tuneloop_pre`/`beaconiam_pre`，那俩是废弃旧库）。IAM 库用户是 `beaconiam_user`，非 `tuneloop_user`。查预生产数据前先 `grep -E 'TUNELOOP_DB|BEACONIAM_DB' /opt/tuneloop-pre/apps/*/.env` 确认。

```bash
# 获取 PostgreSQL 容器名
ssh cadenza "docker ps | grep postgres"

# 直接查询（单行 SQL）
ssh cadenza "docker exec <container-name> psql -U tuneloop_user -d tuneloop -c 'SELECT ...'"

# 管道 SQL 文件（复杂查询）
cat query.sql | ssh cadenza "docker exec -i <container-name> psql -U tuneloop_user -d tuneloop"

# 常用查询
ssh cadenza "docker exec <container> psql -U tuneloop_user -d tuneloop -c '\dt'"  # 列出所有表
ssh cadenza "docker exec <container> psql -U tuneloop_user -d tuneloop -c \"SELECT version, dirty FROM schema_migrations\""  # 迁移版本
```

### 迁移执行 (Running Migrations)

```bash
# 主二进制带迁移 flag，需要从 WorkingDirectory 执行以加载 .env 和 migrations/ 目录
ssh cadenza 'cd /opt/tuneloop/apps/tuneloop && source .env && ./service/tuneloop --migrate-cover-images --dry-run'
ssh cadenza 'cd /opt/tuneloop/apps/tuneloop && source .env && ./service/tuneloop --migrate-display-webp'

# 迁移执行后要重启服务：
ssh cadenza 'sudo systemctl restart tuneloop'
```

### 生产目录结构

```
/opt/tuneloop/apps/tuneloop/
├── .env              ← 数据库凭据 + 环境变量
├── service -> /opt/flow/tuneloop_.../tuneloop/service   ← 软链接
├── database -> /opt/flow/tuneloop_.../tuneloop/database ← 含 migrations/
├── www -> ...
├── mobile -> ...
└── uploads -> /opt/uploads
```

### 开发数据库访问 (Development Database Access)

```bash
# 开发服 PostgreSQL（Docker 容器 jobmaster-postgres）
docker exec jobmaster-postgres psql -U tuneloop_user -d tuneloop_debug -c 'SELECT ...'
```

### IAM 数据库访问 (IAM Database Access)

```bash
# IAM 独立数据库，凭据在 ../beaconiam/.env
PGPASSWORD=iam_secret_2026 psql -h localhost -U iam_user -d beaconiam_debug -c 'SELECT ...'

# IAM 角色模板权限检查
SELECT frt.code, frt.cus_perm, ns.name AS ns_name
FROM functional_role_templates frt
JOIN namespaces ns ON ns.id = frt.namespace_id
WHERE frt.code = 'site_admin';
```

---

## 🧪 调试效率经验 (Debugging Efficiency Lessons)

### ⚠️ 强制规则：排查任何 Issue 必须先检查后端日志

接收到任何排查请求时（无论表面是前端问题、API 错误、还是数据异常），**第一步永远是检查后端日志**：

```bash
tail -100 backend/backend.log
```

**同时**，如果是前端问题，要求用户提供**浏览器 Console 的 JavaScript 错误截图**。大部分前端 Bug（如 `ReferenceError`、`TypeError`）在 Console 中有明确报错，比任何诊断日志都快。

**理由**：
- Go 后端错误（SQLSTATE、panic、nil dereference 等）只在日志中可见，前端只能看到 HTTP 状态码和通用错误信息
- 本次 #699 事故：前端问题描述看似纯前端（40900 未提示 + 输入时去重缺 username），实际根因是后端 `column "username" does not exist` 导致 500 错误，而前端没有收到预期响应
- 如果第一时间看了 `backend.log`，SQLSTATE 42703 错误一目了然，不会浪费时间去追溯前端代码

> 日志文件路径：`backend/backend.log`（`make run` 通过 `tee backend.log` 写入）。
> 如果日志文件不存在（例如用其他方式启动），检查 `make run` 启动的终端输出，或用 `docker logs` 查看容器日志。

---

> 来自 #569 — 商户创建流程调试（15 个 Bug，11 个回合）

### Pre-Work: 追踪完整数据流

在写任何代码前，画完整路径：
```
请求 → 中间件链 → 处理器 → 外部调用(IAM) → DB 写入 → 响应
```
逐层检查每一环的条件判断，尤其是角色/权限检查。

### Ghost Code Audit（幽灵代码审计）

搜索并审计所有运行时可能永假的判断：
- `RequireRole("xxx")` — 角色名在 IAM 中真实存在吗？
- `if GetBusinessRole(ctx) != BusinessRoleXxx` — `BusinessRoleXxx` 有代码路径能返回吗？
- `if condition1; if condition2` — 两者是互斥还是顺序执行？

### Cross-Repo Boundary（跨仓库边界）

- **严禁**在未经确认的情况下修改 beaconiam 或其他外部仓库代码
- 先在目标仓库建 Issue 描述问题，等待该侧分析
- 跨仓库调试的 99% 时间消耗在"这是谁的问题"的判断上 — 先确认归属

### 外部 API 调用错误处理 SOP（#1600）

调用 IAM / 微信支付等外部依赖返回 error 时：

1. **中止当前操作**——`return` 或 `c.Abort()`
2. **禁止**打日志后继续执行本地 DB 写操作（反例：UpdateCurrentUser 调 IAM 失败后仍写本地缓存 → 脏数据）
3. HTTP 状态码透传（409/400/500），附原始错误信息供前端展示
4. 调外部写入 API 前，应先在本地做预检（如 phone/email 唯一性）→ 减少无效跨仓调用
5. **静默吞错是红线违禁**（见上方 🚫 红线禁令）：`if err != nil { log.Printf(...); /* 无 return */ }` 且后续 HTTP 200 可达 → 禁止

### Environment Parity（环境差异显式化）

记录 DEV vs PRERELEASE 的关键差异：
- `IAM_SECRET` 是否真实值？
- OAuth App 是否已通过 `ActivateNamespace` 注册？
- 数据库状态：冷启动是否已完成？tenant 表是否有记录？

### Integration Test for Critical Paths（关键路径集成测试）

商户创建、OAuth 登录等关键流程必须有端到端测试：
- Go: `go test -run TestCreateMerchant_FullFlow`
- 验证：请求 → 响应码 → DB 记录 → IAM 侧数据一致

### "Check the Neighbors" Rule（邻居检查）

发现一个 Bug 后，搜索同样模式在代码库中是否重复出现。
例：发现 `project_admin` 是虚构角色 → 审计所有 `RequireRole` 调用。

> 来自 #1014 — PC 前端闪回登录（10 次迭代才找到一行 bug）

**⚠️ 强制检查步骤**:
1. 从 Bug 代码中提取**可 grep 的精确模式**（如 `¥{t.daily_rate}/天`、`RequireRole("project_admin"`）
2. `rg` 全库搜索，确认所有命中文件是否都需要修复
3. 如果时间不够修全部 → 打开新 Issue 列出遗漏文件，不在当前 Issue 关闭

**反面案例**: #1046 修复 `Detail.jsx` 的浮点数显示，`rg 'daily_rate}/天'` 就能发现 `Checkout.jsx` 同一行，但没搜 → 部分修复 →

### Revert Before Patches（先还原，不要叠修复）

每加一层修复都把真正问题藏得更深。如果第一轮没修好，**先 `git stash` 回到干净状态**，从头追踪完整链路。不要在一个已有 3 层 workaround 的基础上继续加第 4 层。

### ⚠️ 表层修补不能关 Issue

如果你的 commit message 或 PR comment 中出现了以下模式，说明**根因未修**，禁止将 Issue 设为 `status:ready` 或 `status:done`：
- `"Consider adding/fixing X"`
- `"Backend note: ... not from the main ... field"`
- `"Would be better to ..."`
- `"TODO: ..."`

**处理方式**：
- 当前 Issue 保持 `status:wip` 或设为 `status:todo`（阻塞）
- 在 Issue 中 comment 标记"已知未修根因 + 需要做什么"
- 如根因属其他仓库 → 按 IAM 问题处理原则创建上游 Issue

**反面案例**: #1049 commit message 写了「CalculatePricing only reads shipping_fee from pricing_overrides JSONB, not from the main pricing field. Consider adding pricing field fallback to CalculatePricing」却还是关了 → 用户所见物流费仍是 ¥0 →

### Trace the Data, Not the Symptom（追踪数据流，不要追症状）

用户报告"闪退到登录页"时，直觉反应是做"退出过渡页"。但问题不在退出——在于 **token 从未被存储**。应追踪整条数据链路：OAuth 回调到达了吗？code 参数被传递了吗？API 返回了 token 吗？每一点都可以用 Console 日志验证，不需要猜。

### Compare the Working Path（对比能工作的路径）

本案例中 admin 能登录、staff 不能。唯一差异是 admin 通过常规 OAuth 流、staff 来自 admin 主动退出后的重登录。直接 diff 两个 IAM 重定向 URL 就能发现 `/callback` 缺失——不需要碰任何代码。

### Console Logs Are Evidence, Not Noise（Console 日志是真相信号）

`[CALLBACK DEBUG]` 从未打印 → OAuthCallback 没有被调用 → code 没有到达前端。这个信号在日志中出现了 5 轮才被认真对待。**当 debug log 显示某个函数从未执行时，立即向上追溯为什么它没被调用，不要继续在调用链下游猜原因。**

### The Simplest Explanation（最简单的解释往往是对的）

没有 token = token 没有存 = callback 没有收到 code = 重定向 URL 少了 `/callback`。在 cookie domain、HttpOnly、useEffect 时序、Gin SetCookie 上调试了 8 轮，全都是错误方向。

### ⚠️ URL Builder Checklist（URL 拼接检查清单）

任何拼接 OAuth/redirect URL 的地方必须检查：
- [ ] `redirect_uri` 是否包含 `/callback`？
- [ ] `client_id` 是否使用 **app 级** client_id（如 `tuneloop_1_web`）而非 namespace 级（如 `tuneloop_1`）？
- [ ] `response_type=code` 是否缺失？
- [ ] `redirect_uri` 是否被 `encodeURIComponent` 包裹？

### 2026-05-23: 用户账户操作必须以 IAM 为准，本地库仅是缓存

**问题现象：**
网点管理中添加/切换/移除成员后，本地 `site_members` 表正确更新，但 IAM 侧的 `user_org_relations` 始终为空。用户登录后 JWT 的 `oid`/`tid` 为空字符串，无法访问任何资源。

同时影响 `CreateSite`、`UpdateSite`、`UpdateMemberRole`、`RemoveMember` 四个 handler——它们都只更新了本地数据库，未调用 IAM 的 BindUser/UnbindUser/UpdateUserRole。

**根因：**
Tuneloop 将本地数据库当作真实数据源。但用户账户和权限相关的操作必须以 **IAM 为准**。本地 `users`、`site_members` 等表只是 IAM 数据的本地缓存快照，不应作为操作目标。

**原则：**
```
用户账户相关操作：
  1. 首先调用 IAM API 完成绑定/解绑/角色变更
  2. IAM 成功后，同步更新本地缓存
  3. 本地缓存仅用于前端展示加速，不用于权限判断
```

**以后审核新增 Handler 时必须检查：**
1. [ ] 是否涉及用户账户/权限/绑定操作？
2. [ ] 如果是，是否调用了对应的 IAM API（BindUserToOrganization / UnbindUser / UpdateUserRoleInOrg）？
3. [ ] IAM 调用是否在本地 DB 更新**之前**执行？
4. [ ] 是否把本地 DB 当作唯一数据源（应该以 IAM 为准）？

**检查方法：**
```bash
# 查找所有直接更新 site_members / users 表但未调 IAM 的地方
grep -n 'db.Model\|db.Create\|db.Update' handlers/site_member.go | while read line; do
  echo "Check if IAM call precedes this line: $line"
done
```

#### 2026-05-28: 本地仅缓存，真实数据源是 IAM（#685）

**原则**：所有用户账户、权限、角色绑定相关操作必须以 IAM 为准，本地 DB（`users`、`site_members`、`roles` 等）仅为缓存加速。

**操作顺序**：
```
1. 先调 IAM API 完成绑定/解绑/授权/角色变更
2. IAM 成功后，同步更新本地缓存
3. 本地缓存仅用于前端展示加速，不用于权限判断
```

**检查清单**（审核新增 Handler 时必查）：
- [ ] 是否涉及用户账户/权限/绑定操作？
- [ ] 如果涉及，是否调用了对应的 IAM API（`BindUserToOrganization` / `AssignRoleTemplateToUserWithToken` / `SetUserCustomerPermissions`）？
- [ ] IAM 调用是否在本地 DB 更新**之前**执行？
- [ ] 是否把本地 DB 当作唯一数据源（禁止，应以 IAM 为准）？

**涉及的操作**：
- `CreateMerchant` — 创建商户后必须初始化角色（#663 已修）
- `CreateSite` — 创建网点后必须绑定管理员
- `AddMember` — 添加成员后必须绑定 + 分配角色模板（#685）
- `UpdateMemberRole` — 变更角色后必须在 IAM 侧同步
- `RemoveMember` — 移除成员后必须在 IAM 侧解绑

---

#### 2026-05-29: 数据隔离系统性漏洞 — 全系统 137 Handler 审计发现 44 处隔离缺失（#688）

**问题**：site_admin 可跨网点访问其他网点的乐器和人员数据。

**根因分类**：

| 根因 | 影响 | 典型位置 |
|------|:--:|------|
| `c.GetString("tenant_id")` 始终返回空字符串 | 17 处 | `lease.go`, `maintenance.go`, `label.go`, `admin.go` |
| GORM Update 未注册自动 scoping 回调 | 15+ 处 | `instrument.go`, `warehouse.go`, `maintenance.go` |
| 完全无 tenant/org 过滤 | 10 处 | `outbound.go`, `assessment.go`, `inventory.go` |
| 依赖本地 `users` 缓存做 scoping 决策 | 2 处 | `api.go:GetInstruments`, `user_staff.go:ListStaff` |

**隔离规则（强制）**：

| 角色 | 可见范围 | 实现方式 |
|------|---------|---------|
| namespace_admin | namespace 内所有租户 | `GetVisibleOrgIDs` + `ApplyOrgScope` |
| merchant_admin | 本商户全部网点 | JWT `tid` 过滤 |
| site_admin | 本网点 + 下级网点 | JWT `oid` 过滤 |
| site_member | 本网点 | JWT `oid` 过滤 |
| worker | 本网点 | JWT `oid` 过滤 |
| customer (USER) | 无组织/网点边界 | JWT 中 `oid`/`tid` 为空；操作订单时从 instrument 推导 merchant/site |

**审查新增 Handler 时必须检查**：

1. [ ] DB 实例是否调用 `.WithContext(ctx)`？（否则自动 scoping 被绕过）
2. [ ] C(R)UD 操作是否包含 `tenant_id` / `org_id` / `site_id` WHERE 子句？
3. [ ] 是否使用了 `c.GetString("tenant_id")`？（**禁止** — 必须用 `middleware.GetTenantID(ctx)`）
4. [ ] 是否使用了 `GetVisibleOrgIDs()` 或 `ApplyOrgScope()` 进行 org 级隔离？
5. [ ] Update 操作是否显式加了 `WHERE tenant_id = ?`？（GORM Update 回调未注册自动 scoping）
6. [ ] 是否依赖本地 `users` 表的 `SiteID`/`Role` 做 scoping 决策？（**禁止** — 必须用 JWT claims）
7. [ ] 如果处理 instrument，operate 后是否保持了 `tenant_id`/`org_id` 不变？
8. [ ] 是否允许 customer 角色访问？若是，路由是否在 `userOptionalAuth` 组？handler 是否从 instrument/order 推导 tenant/org？（#833 教训）

**公共路由豁免**：`/api/public/*` 路由有意跨租户暴露数据——如需限制，需在 Issue 中独立提出。

**Customer 路由规则（强制）**：Customer (USER) 角色没有组织/租户绑定（JWT 中 `oid`/`tid` 为空字符串）。任何 customer 可调用的订单操作接口（支付、取消、确认收货等）必须：
1. 注册在 `userOptionalAuth` 路由组（使用 `OptionalIAMInterceptor`，不强制要求 tid）
2. Handler 中通过 order → instrument 推导 `tenant_id`/`org_id`（参考 `user_rental.go:214-224` 模式）
3. **严禁**注册在 `authRequired` 组 — 该组使用 `IAMInterceptor`，空 tid 会触发 40104（#833 教训）

---

### 动态属性设计原则

> 动态属性输入框允许手动输入新值。新值自动写入 `property_options` 表（`status='pending'`）。网点经理在属性管理页可看到各属性下的新增值，可以：
> - **接受**：将 pending 值改为 active
> - **归并**：设为已有值的别名（如 "YAMAHA" → "雅马哈"）
> - **修正**：直接修改 pending 值（修正 typo）

---

> *Last updated: 2026-06-10*

---

## 📐 设计准则：业务数值必须配置化（#1939）

> 来源：#1939 乐币/会员体系对齐《平台会员规则与权益手册》（9.14.docx，2026-09-01 起执行）。

**准则**：产品文档（会员手册/权益手册等）中给出的**所有业务数值**——比例、上限、门槛、有效期、奖励数额——一律视为**可调整**：

1. **禁止硬编码**：数值必须来自配置（后台配置页 / DB 表 / 系统设置），不得写死在代码中
2. **必须提供配置入口**：每个可调数值都要有后台管理界面 + 调整用例（含越界拒绝/默认值/回退行为）
3. **运行时读取**：业务逻辑在执行时读取当前配置值，修改即时生效（或明确缓存/刷新语义）
4. **文档对齐义务**：产品手册变更时，先更新 `docs/cases/*.md` 用例与配置默认值，再对齐代码
5. **测试覆盖**：每个可配置数值至少覆盖 手册默认值 / 越界拒绝 / 边界值 三类用例

**适用示例**：赠点抵扣比例（pay_ratio）、裂变奖励比例（referral_ratio，乐手 2%/首席 5%/演奏家 8%）、会员晋升门槛（5000/10000 元）、乐币效期（2 年）、到期提醒提前量（30 天）、丢失赔偿的责任比例——全部可配置，禁止以常量写死。

---

## 🔧 编译框架强审核

> 来源：#1771 — human/AI 审计反复遗漏同类缺陷，编译器是唯一不疲劳、不遗漏的审核者。

### 核心原理

将审计规则编码到**类型系统或编译器**中，让违反规则的代码无法编译通过——比人工/AI 审计更可靠。

### 审计清单（强制）

| 审计项 | 方法 | 来源 |
|--------|------|------|
| **废弃模型删除** | 删除 struct 后 `go build .` 必须通过（编译器发现所有引用点） | #1771 M1 |
| **Schema 列校验** | `validateModelColumns` 启动时校验每个模型的所有列是否存在；缺列 = FATAL 拒绝启动 | #1716/#1727 |
| **`Cents` 字段禁止裸字面量** | struct 赋值必须用 `models.FromYuan(n)` 或 `models.ToCentsPtr()`，禁止 `Cents(10000)` 或 `DepositDeducted: 10000` | #1757 |
| **`models.Cents` 别名审计** | 禁止 `type Cents = int64`（别名无编译期保护）；必须 `type Cents int64`（独立类型） | #1757 |

### 典型反例

```go
// ❌ 编译通过但语义错误：裸字面量无类型保护
DepositDeducted: 10000,  // 10000 分？10000 元？编译器不检查

// ✅ 强制使用构造函数：语义明确
DepositDeducted: models.FromYuan(100),  // 100 元 = 10000 分
```

---

> *Last updated: 2026-08-24*

---

## 🚨 IAM 问题处理原则

### beaconiam 问题由 tuneloop 团队直接负责修复（2026-08-09 起）

**以后 beaconiam 的问题都由 tuneloop 团队负责**：直接修复，并完成新版部署（预生产）。

**操作步骤**：
1. 在 beaconiam 仓库创建/定位 Issue（如 `gh issue create --repo HiJohns/beaconiam --label "status:todo"`）
2. 在 beaconiam 仓库直接实施修复（改代码 + 补测试 + commit + push）
3. 在 tuneloop 侧同步调整调用方式（如有）
4. 完成 beaconiam 新版部署到预生产（`make release` 自动 Seafile 上传 + `download.sh` 部署，见上「beaconiam 部署方式」）
5. 在 Issue 中记录修复内容 + 部署版本，关闭 Issue
6. 关联的 tuneloop Issue 同步更新状态

### 遗留旧规则（已由上述新规则替代）

当遇到以下情况时，**应先在 beaconiam 仓库创建 Issue 要求协助调查**，而非在 tuneloop 侧做 workaround：

- IAM API 返回 `access denied`、`unauthorized` 等权限/认证错误
- JWT token 签发或验证相关问题
- IAM 用户数据（name/email/phone）与实际不符或无法获取
- OAuth 流程异常（code exchange、redirect_uri 等）

**操作步骤**：
1. 在 `https://github.com/HiJohns/beaconiam` 创建 Issue，描述调用方（tuneloop）的请求详情（URL、token、响应）
2. 附上对应的 tuneloop Issue 链接
3. 等待 beaconiam 侧分析后给出结论或修复方案
4. 在 tuneloop 侧仅配合调整调用方式，不做逻辑替代
5. **每次为其他仓库创建 Issue 后，必须将关联的 tuneloop Issue 标记为 `status:todo`**（表示阻塞等待外部修复，不做不必要的前端/后端 workaround）
6. **为其他仓库创建的 Issue 本身必须打上 `status:todo` 标签**（如 `gh issue create --repo HiJohns/beaconiam --label "status:todo" ...`）

---

> *Last updated: 2026-08-09*

---

## 📋 Phase 0: 页面审计 (Page Audit)

> **目的**：在对一个页面/场景做任何修改之前，先对比 `cases.md` → `ui.md` → 代码，发现设计缺失和实现缺失。

### 触发条件

当用户说"分析一下 XX 页面"、"XX 页面应该有哪些功能"、"对比 cases.md 和 XX 页面"时，执行以下流程。

### 执行步骤

#### Step 1: 从 `cases.md` 推导页面契约

从 cases.md 中找到与目标页面相关的所有段落，提取以下信息：

| 维度 | 要提取的内容 | 示例 |
|------|-------------|------|
| 目标用户 | 谁能进入这个页面 | "员工在PC端登录" → 角色=STAFF |
| 前置条件 | 进入页面时数据应处于什么状态 | "归还的乐器到货后" → order.status=returning |
| 信息展示 | 用户能看到什么数据 | "乐器相关信息" → 乐器SN/分类/网点 |
| 操作 | 用户可以做什么 | "点击定损，输入评论，金额" |
| 权限 | 什么角色能做什么操作 | "网点员工" → site_admin/site_member |
| 操作结果 | 操作后数据如何变化 | "乐器进入维修状态" → stock_status=maintenance |
| API | 操作对应什么后端调用 | "定损" → PUT /api/warehouse/orders/:id/return-inspect |
| 导航 | 从哪里来，到哪里去 | "从订单详情点击收货" → /staff/receiving |

#### Step 2: 对比 `docs/spec/ui/ui.md`

将 Step 1 的推导结果与 `docs/spec/ui/ui.md` 中对应该页面的描述逐项对比。

| 检查项 | 方法 |
|--------|------|
| 页面是否存在 | ui.md 中是否有该页面的描述章节 |
| 路由是否正确 | ui.md 中声明的路由是否与 App.jsx 一致 |
| 权限声明是否完整 | ui.md 中的权限声明是否覆盖 cases.md 的角色要求 |
| 功能描述是否覆盖 | ui.md 是否列出了 cases.md 要求的所有信息和操作 |

**发现设计缺失时→输出关键结论，等待用户确认才建议改 ui.md。**

#### Step 3: 对比代码

将 Step 1+2 的结论与前端代码逐项对比。

| 检查项 | 方法 |
|--------|------|
| 路由权限门控 | 页面组件是否有权限检查（`businessRole`、`has()`） |
| 信息展示 | 页面 JSX 中是否渲染了所需的字段 |
| 操作按钮 | 按钮是否按状态/权限条件渲染 |
| API 调用 | 调用的 endpoint、method、body 是否与后端一致 |
| 导航 | 按钮/链接的 `navigate()` 目标是否正确 |

**发现实现缺失时→输出关键结论，等待用户确认才建议修改代码。**

#### Step 3.5: 入口可达性 BFS 审计（Reachability Audit）

> 来源：#1589 H5 个人中心编辑资料——weapp 有 `✏️ 编辑资料` 菜单行，H5 只有头像 `onClick`（无文字标签），用户找不到入口。

**目的**：静态确认每个功能页（从 cases.md 功能列表中提取）存在一条**人可识别的路径**可从首页通过界面点击到达。

**方法**——从首页根节点出发逐跳做静态 BFS：

```
1. 首页 JSX 提取所有 onClick / navigate / redirectTo / switchTab / Taro.navigateTo
2. 将每个跳转目标加入队列递归（去重，最大深度 ≤5）
3. 对每个功能页判定至少有一条路径经过【文字标签】或【图标】：
   - 有效标签：<Text>"xxx"</Text>、<Button>xxx</Button>、CSS ::after content
   - 无效标签：头像 onClick（裸图片无文案）、无任何外层标签的 onClick
4. 跨端对等性：H5 与 weapp 进入同一功能的入口是否存在且位置一致
```

**模板**（替代 "Key Findings" 中的实现缺失表述）：

```
| 功能页 | weapp 路径 | H5 路径 | 判定 |
|--------|-----------|---------|:---:|
| 编辑资料 | Profile→"✏️ 编辑资料"→EditProfile | Profile→头像onClick→Modal | ❌ H5 无文字入口 |
```

**判定规则**：
- 两端口径不一致且一端无文字入口 → **设计缺失**（ui.md 未规定入口样式）
- 两端口径一致 → 正常
- 功能页不可达（无路径）→ **实现缺失**

#### Step 4: 输出 Page Audit Card

使用以下模板输出审计卡片：

```markdown
## Page Audit Card: {场景名称}

来源: cases.md:XXX-XXX

| 需求 | cases.md | ui.md | 代码 | 差距 |
|------|----------|-------|------|------|
| {信息/操作} | ✅ LXXX | ✅/❌ | ✅/❌ | 设计/实现/— |

### 关键发现
- {设计缺失：ui.md 未覆盖的}
- {实现缺失：代码未实现的}
- {设计冲突：ui.md 与 cases.md 矛盾的}
- {权限不一致：代码权限与声明的差异}
```

### 示例

```
## Page Audit Card: 归还验收

来源: cases.md:612-648

| 需求 | cases.md | ui.md | 代码 | 差距 |
|------|----------|-------|------|------|
| 乐器信息 | ✅ L624 | ✅ §3.19 | ✅ StaffReceive | — |
| 租赁信息 | ✅ L624 | ✅ | ✅ | — |
| 出库照片对比 | ✅ L619 | ❌ | ❌(修复前) | 设计+实现缺失 |
| 拍照规格要求 | ✅ L615 | ❌ | ❌(修复前) | 设计+实现缺失 |
| 无损验收 | ✅ L626 | ✅ | ✅ | — |
| 定损 | ✅ L629 | ✅ | ✅ | — |
| 角色 | 员工 | 员工 | site_admin/member | 一致 |

### 关键发现
- ui.md §3.19 对出库照片对比和拍照规格描述不足
- StaffReceiveConfirm 实现时缺少这两个功能
```

### 注意

- **只分析，不修改代码**。发现差距后先报告，等用户决策。
- 分析完成后应提供明确的建议："是否将此差距创建为 Issue？"
- 如果 ui.md 完全缺失某页面，应在报告中明确标注"设计缺失"而非"实现缺失"。


### 📋 列表页纵深审计 (List Page Vertical Audit)

> 来源：#1545 用户管理列表演练。适用于包含数据列表展示的页面。

对每个列表字段逐一检查以下三个维度：

#### 维度 1：数据来源

**API → DB 表/列映射**：列表字段从哪个 API 的哪个字段读取？最终数据来源是哪张表哪个列？有无 JOIN 或中间处理？

```bash
# 提取后端所有返回字段
grep -n 'gin.H{\|"json:' handlers/user_management.go | grep -oP '"\w+"' | sort -u
# 对比前端期望的 dataIndex
grep -n "dataIndex" frontend-pc/src/pages/System/UserManagement.jsx
```

**特别注意**：字段名与实际语义不一致的（如 `last_active` = `UpdatedAt` 而非实际活跃时间）。

#### 维度 2：前后端契约

| 方向 | 检查 |
|------|------|
| **上行**（前端→后端） | 请求参数名 vs `c.Query()`/`c.DefaultQuery()` 名称是否一致；分页参数约定（`pageSize` vs `page_size`）是否统一 |
| **下行**（后端→前端） | 响应 JSON key 与前端的 `dataIndex`/`resp.data.xxx` 访问路径是否一致 |
| **写入**（前端→DB） | 前端发送字段名 vs 后端 `ShouldBindJSON` json tag vs DB 列名三者是否对齐 |

**参考**：AGENTS.md §《前后端集成审核清单》维度 1-3。

#### 维度 3：空值安全

- 前端对每个 `dataIndex` 字段是否有 `null`/`undefined` 防御（如 `v ? v : '-'`、`v \|\| '-'`）
- 后端返回的可能为空的字段：`*int`、`*string`、可选 JOIN 结果
- 特别关注状态枚举字段——后端可能返回非预期值（旧数据/未初始化），前端应有 fallback 渲染

#### 维度 4：性能

- 列表查询是否有 N+1 问题（每条记录触发一次独立 SQL）
- 导出是否全量扫描
- 分页/搜索是否走索引

#### 输出模板

```markdown
## 列表审计卡：{页面名称}

### 数据来源
| 列表字段 | API | DB 表/列 | 中间处理 |
|---------|-----|---------|---------|
| {字段}  | ... | users.{col} | ... |

### 前后端契约
| 方向 | 前端 | 后端 | 匹配 |
|------|------|------|:--:|
| ... | ... | ... | ✅/❌ |

### 发现问题
| # | 类型 | 问题 |
|---|------|------|
```

## 🎨 移动端 UI 开发方法论 (Mobile UI Development Methodology)

> 来源：首页 UI 多轮迭代（Home.jsx），横跨字体尺寸、搜索框、走马灯、Z 轴布局、配色。

### 方法论 1：精确值 → 视觉反馈闭环 (Exact-Spec → Visual Feedback Loop)

**模式**：用户给出像素级规格 → 实现 → 视觉对比 → 逐轮微调。

**适用场景**：字体尺寸、间距、边框等 UI 精调。

**操作原则**：
1. 先落地用户给出的精确值（如 `w-[300px]`、`text-[42px]`）
2. 在真实渲染环境中对比后，再按"相对变化"微调（如 +2px、再大一个字号、`py-2` → `py-[3px]`）
3. **禁止**在首轮就做"看起来更好"的主观调整 —— 先按规格来，再迭代

**反面案例**：用户给 `text-[42px]`，先落地，再改为 `text-2xl +2px` → `text-[26px]` → `text-3xl`。

### 方法论 2：根因分析法（不修补表象）(Root Cause Over Patchwork)

**模式**：标准方案失败 → 不换组件参数 → 先检查数据/尺寸/层叠关系。

**典型案例** — 分类菜单水平拖动失效：
1. ❌ 先试 `catchMove` on ScrollView → 无效
2. ❌ 将菜单移出外层 ScrollView → 破坏垂直滚动
3. ✅ **发现根因：菜单内容超宽，导致页面级水平滚动** → 用 `overflow-hidden` + touch 手动 `translateX` 解决

**检查清单**（Taro/微信小程序 ScrollView 问题排查）：
- [ ] 数据是否超出容器宽度？用 `overflow-hidden` 剪裁
- [ ] 是否嵌套 ScrollView？优先用 touch 事件 + `transform` 替代内层 ScrollView
- [ ] `catchMove` 是否真的在运行时生效？（可能被平台忽略）

### 方法论 3：Z 轴图层分解 (Z-Axis Layer Decomposition)

**模式**：将页面从"垂直堆叠"改为"背景层 + 透明内容层"。

**要点**：

| 层 | 定位 | 职责 | 背景 |
|-----|------|------|------|
| Z=0 | `fixed` 全屏 | 走马灯/背景装饰 | 有颜色/图片 |
| Z=10 | `relative` 可滚动 | 交互内容 | **透明** |
| (局部) | 卡片/菜单 | 信息容器 | 保留原有底色 |

**适用信号**：
- 设计意图是"背景变化 + 内容独立滚动"
- 多个 section 共享同一个背景图/色
- 需要走马灯覆盖全屏而非仅某个区域

**实现模板**：
```jsx
<View className="relative">
  {/* Z=0: fixed full-screen background */}
  <View className="fixed inset-0 z-0">{carousel}</View>
  {/* Z=10: scrollable transparent content */}
  <ScrollView className="relative z-10">{content}</ScrollView>
</View>
```

### 方法论 4：平台约束显式化 (Platform Constraint Awareness)

**原则**：在写小程序 UI 变更前，明确了解以下组件原生行为边界：

| 平台行为 | 影响 | 应对 |
|---------|------|------|
| `ScrollView scrollY` 不裁切水平溢出 | 超宽内容必拖页 | 外层加 `overflow-hidden` |
| `fixed` 定位在 ScrollView 内可能异常 | 不能依赖嵌套 fixed | 将 fixed 层放到 ScrollView 外层 |
| `catchMove` 可能被运行时忽略 | 不能作为唯一防线 | 配合 `overflow-hidden` + 手动 scroll |

**补充：小程序 CSS 默认值与浏览器差异（#1514 MyLeases 溢出调试总结）**

Taro/微信小程序中 View 组件的 CSS 默认值与浏览器不同，以下三项是最常见的溢出根源：

| 属性 | 浏览器默认 | 小程序默认 | 影响 | 应对 |
|------|:---:|:---:|------|------|
| `box-sizing` | `border-box`（Tailwind reset）| `content-box` | `width:100%` + `padding` → 总宽 = 100% + padding → 溢出 | 显式 `boxSizing: 'border-box'` |
| `flex-shrink` | `1` | `0` | `flex-1` 只 grow 不 shrink → 内容撑破容器 | 显式 `flexShrink: 1, minWidth: 0` |
| `flex: 1` 展开 | `flex: 1 1 0%` | `flex-grow: 1` only | `flex-basis` 不重置为 0 → 元素按内容撑宽 | 显式 `flex: '1 1 0%'` |
| ScrollView 子元素宽度 | 受 ScrollView padding 约束 | 子元素仍按**屏宽 100%** 计算（padding 无效） | 左右 padding 不砍子元素宽度 | padding 移到 ScrollView **内部**的普通 `<View>` 上 |

**调试方法论**：
1. **确权**：`grep -rn "关键词" src/pages-weapp/ src/pages/` —— 跨端项目先确认改哪个文件（weapp 有独立副本）
2. **标定**：加肉眼标记（版本号/颜色）确认新版已加载
3. **分层**：从外到内逐层检查容器→子元素→内容是否溢出
4. **硬约束**：Tailwind class 不生效时直接 `style={{}}` 显式 CSS

### 方法论 5：配色增量迭代 (Incremental Color Palette Design)

**流程**：同色系（保守）→ 视觉对比判断 → 不够 → 跨色系（激进）。

**案例**：
1. 首轮：`#915F38`（赭石）/ `#A6794E`（琥珀）→ 太接近
2. 第二轮：放大差异，引入跨色系的 `#4A6B7C`（钢蓝）→ 对比明确

**原则**：先在同 hue 内调整 saturation/lightness，视觉对比不足时再换 hue。

### 方法论 6：Record Keeper 模式 (Record Keeper Pattern)

**原则**：多轮交互完成后，立即用 Record Keeper 流程将修改正式记录为 GitHub Issue + Commit 绑定。

**触发条件**：满足以下即应创建 Record Issue：
- 与 AI 多轮交互后问题已解决但未事先创建 Issue
- 进行的修改跨越多个独立 topic（如字体调整、布局重构、配色迭代）
- 需要与一个 Issue 绑定以通过审计流程

**流程**：
1. 收集工作摘要（改动范围 + 调查过程 + 解决方案）
2. 创建 Issue（`opencode_gh.sh record`，`status:ready`）
3. Commit + Push（绑定 `Closes #N`）
4. Comment commit hash 到 Issue

### 方法论 7：自定义导航栏规范 (Custom Navigation Bar)

> 来源：#1510 首页全屏沉浸改造（custom nav + 胶囊对齐搜索框）+ #1511 各页原生导航标题。核心教训：**胶囊坐标是绝对 X 坐标，误当距离会压碎 flex 容器**。

#### 适用场景划分

| 页面类型 | 方案 | 配置 |
|---------|------|------|
| **首页**（全屏沉浸 + 自定义搜索框） | `navigationStyle: 'custom'` + 手动对齐胶囊 | `pages-weapp/home/index.config.ts` |
| **普通页**（标准返回 + 中间标题） | 原生导航栏 + `navigationBarTitleText` | 各页 `pages-weapp/*/index.config.ts` |

#### 关键规则

1. **weapp 页面配置必须在 `pages-weapp/*/index.config.ts`**：`pages/*/index.config.ts`（H5 目录）**不影响 weapp 构建**——已验证 dist-weapp 产物不含其标题，页面全部继承全局 `TuneLoop`
2. **胶囊位置 API**：`Taro.getMenuButtonBoundingClientRect()` 返回 `{ top, right, left, width, height }`，其中 **`right` 是绝对 X 坐标**（距屏幕左缘，如 365px），**不是**距右缘的距离！
   - ❌ 错误：`paddingRight: menu.right - 40` → 365-40=325px 压碎容器 → 150px 按钮缩成 ~30px 文字竖排
   - ✅ 正确：`paddingRight: windowWidth - menu.right + 8`（胶囊距右缘 ~8px）
3. **搜索框对齐公式**：`top: menu.top`（与胶囊同水平线）、`height: menu.height - 2`（视觉略矮更协调）、宽度需配合 `paddingRight` 预留胶囊空间
4. **胶囊背景参考**：半透明白 `rgba(255,255,255,0.45)` + 边框 `0.55`；背景变亮后文字需加深（`rgba(0,0,0,0.75)`）保对比度
5. **手写标题条跨端规则**（#1511/#1513）：
   - `pages-weapp/` 独有 jsx（仅 weapp 用）→ 直接删除标题条（原生导航栏接管）
   - `pages/` 共享 jsx（H5+weapp 共用）→ `{!env.isMiniProgram && (...)}` 条件包裹（H5 无原生导航栏必须保留）
6. **custom 后 Z 轴各层 top 值失效**：原基于原生导航栏高度（~44px）的 hardcode（如 112px/142px）必须改为动态计算（`menu.top + menu.height + 偏移`）

#### 标准实现模板

```jsx
const getNavBarLayout = () => {
  try {
    const sys = Taro.getSystemInfoSync()
    const menu = Taro.getMenuButtonBoundingClientRect()
    return {
      statusBarHeight: sys.statusBarHeight || 20,
      menuTop: menu.top,
      menuHeight: menu.height,
      menuRight: menu.right,
      windowWidth: sys.windowWidth || 375,
    }
  } catch {
    return { statusBarHeight: 20, menuTop: 10, menuHeight: 32, menuRight: 0, windowWidth: 375 }
  }
}
// 搜索条: top=menuTop, paddingRight=windowWidth-menuRight+8
// 菜单/内容层: top = menuTop + menuHeight + 偏移
```




---

### 方法论 8：微信小程序页面调试效率提升（Home.jsx 16轮实战）

> 来源：#1540 首页点击不灵敏 + 粘连菜单回弹 + 背景露白，横跨 16 个提交。

#### 核心教训

**1. 条件渲染是回弹之母**

微信 `<scroll-view>` 中任何 `{cond && <Element/>}` 都会导致 DOM 插入/移除 → ScrollView 内容高度变化 → 原生重排 → 视觉回弹。**在滚动路径中，一律用 `opacity` 替代 `&&`。**

```jsx
// ❌ 回弹根源
{menuStuck && <View><Menu/></View>}

// ✅ 无重排
<View style={{ opacity: menuStuck ? 1 : 0, height: 48 }}><Menu/></View>
```

例外：主动触摸捕获层（如 swipe 手势层）用 `z-index` 切换（`scrolled ? 0 : 10002`）而非 opacity——因为 opacity:0 仍拦截触摸事件。

**2. `position:sticky` 在微信中不可靠**

微信 `<scroll-view>` 内及 `position:fixed` 容器内 `sticky` 均不生效。用双菜单（in-flow + fixed）+ 透明度切换模拟。

**3. 全屏 `position:fixed` 层产生触摸死区**

即使 `z-index:0`（最低），`position:fixed; inset:0` 的透明层在微信 WebView 中仍可拦截触摸事件（尤其安卓）。限高或设为绝对定位。

**4. 内容高度稳定是防回弹的关键**

- 菜单/占位区域保持**固定高度**（不可因条件渲染伸缩）
- 列表底部加**大垫片**（2000px）确保 ScrollView 内容始终 > viewport
- 分类切换时**不重置** scroll 引用（`scrollYRef`）

**5. 背景层必须有 fallback 颜色**

即使图片 404，背景色（banner `bg_color`）仍能轮换，避免全白。模糊层也要带 `backgroundColor` 兜底。

#### 调试效率原则

| 原则 | 方法 |
|------|------|
| **一次改一件事** | 每次只改 1 个元素 / 1 个属性，构建上传，立即验证 |
| **数据多样性测试** | 必须用「多/中/少 三项」类别切换验证（#1540 绝大多数问题只在短列表时暴露） |
| **scroll 相关 → 先关 debounce** | 500ms 延迟掩盖 root cause，临时注释 `setTimeout` 快速定位 |
| **布局不变性优先** | 任何 JS 状态变化都不应改变 ScrollView 内任何元素的 **尺寸和位置**——这是零回弹的充要条件 |
| **预生产先验再推** | 手机真机 + 桌面模拟器双验证；桌面端微信打开的是正式版旧代码，只有预生产体验版才有修复 |

#### 最终生效的首页布局原则

遵循方法论 3（Z 轴图层分解）：

```
Z=0    → 走马灯 (fixed, fullscreen, banner bg_color)
Z=40   → 指示点 (absolute, opacity)
Z=50   → 购物车 (fixed)
Z=100  → 内容区 (fixed, top=contentTop, 透明 ScrollView)
Z=10000→ 搜索栏 (fixed, 居中对齐胶囊)
Z=10002→ swipe层 (absolute, 滚动时 z→0 穿透)
Z=10002→ 粘连菜单 (fixed, 双菜单 opacity 切换, 固定高度 48px)
```

**关键规则**：
- 走马灯始终 `bottom:0`（全屏），永不限高
- 菜单始终占 48px（in-flow + fixed 双份，opacity 切换）
- 列表底部始终 `height:2000px` 垫片
- 所有 `&&` 条件渲染均已替换

---

### 2026-07-07: 生产服发布/调试/数据库操作经验总结

#### 发布流程
1. 本地 `make release` → 生成 `tuneloop_YYYYMMDD-HHMMSS_COMMITID.zip`
2. 上传 zip 到 cadenza 的 `/opt/flow/`（scp 在上班时段大概率失败，用户会走迂回线路）
3. SSH 执行 `cd /opt/flow && ./deploy.sh tuneloop_*.zip`（自动解压、切换软链接、重启）
4. 验证：`sudo journalctl -u tuneloop --since "30 seconds ago" --no-pager | grep "listening"`

#### scp/二进制部署陷阱
- **scp 常超时**（上班时段几乎必然失败）：scp 多个文件单独复制时，混合在 ssh 命令链中会导致整体超时。
- **binary 升级失败后必须验证**：即使 scp 显示完成，也应 SSH 登录 `md5sum` 比对二进制是否真的被覆盖。
- **正确的部署顺序**：
  ```bash
  scp BINARY cadenza:/tmp/          # 先单独上传
  ssh cadenza                       # 再 SSH 登录执行
  sudo systemctl stop SERVICE       # 停止服务
  cp OLD NEW_BACKUP                 # 备份旧版
  cp /tmp/BINARY TARGET             # 复制新版
  sudo systemctl start SERVICE      # 启动服务
  ```
- **看不到日志不等于成功**：scp 完成后不验证二进制 hash 和 service 重启状态，可能跑着旧版。`sudo journalctl -u SERVICE --since "1 min ago"` 确认新进程已启动。

#### 迁移执行注意事项
- 迁移必须在 `WorkingDirectory` 下跑，否则找不到 `.env` 和 `database/migrations/`
- 正确做法：`cd /opt/tuneloop/apps/tuneloop && source .env && ./service/tuneloop --migrate-cover-images`
- 迁移后必须 `systemctl restart tuneloop`（迁移二进制执行后自动退出，不会启动服务）

#### 数据库远程操作
- 生产 DB 在 Docker 内：`docker exec <container> psql -U tuneloop_user -d tuneloop`
- 开发 DB：`docker exec jobmaster-postgres psql -U tuneloop_user -d tuneloop_debug`
- IAM DB：`PGPASSWORD=iam_secret_2026 psql -h localhost -U iam_user -d beaconiam_debug`
- 生产 DB 表不全？先查 `schema_migrations` 确认哪些迁移跑过了

#### 调试黄金法则
- **前端页面路径决定调哪个文件**：用户粘贴的 HTML 里的 `费用信息` vs `费用明细`、URL 里 `/order/` vs `/checkout/` 是区分 OrderDetail vs Checkout 的关键线索
- **改完代码没生效 → 先排查三件事**：1) 改对了文件吗 2) 服务重启了吗 3) 新二进制里有这个改动吗
- **数据问题是码农的第一陷阱**：数据没录入（cover_image 为空）时前端显示 placeholder 是**正确的**，不是 Bug
- **API 返回什么，前端才能显示什么**：加字段先看后端有没有返回

#### 常见排障序列
1. 生产日志：`sudo journalctl -u tuneloop --since "2 hours ago" --no-pager | grep "ERROR\|FATAL\|panic"`
2. 数据库状态：`SELECT version, dirty FROM schema_migrations`（确认哪个迁移最后跑）
3. API 验证：`curl -s https://wx.cadenzayueqi.com/api/public/instruments?page=1 | python3 -c "import json,sys; ..."`
4. 单条数据：`SELECT ... FROM instruments WHERE id = '...'`（确认数据落库正确）

> *Last updated: 2026-07-07*

---

### 2026-07-31: 预生产服务器调试全流程 & Docker 部署经验

> 来源：预生产服务器（cadenza）首次端到端调试，跨 OAuth、IAM、DB、Nginx、Docker、系统服务。

#### 预生产服务器架构

| 层 | 生产 | 预生产 |
|----|------|--------|
| PC 前端 | `web.cadenzayueqi.com` :5558 | `preweb.cadenzayueqi.com` :5563 |
| Mobile 前端 | `wx.cadenzayueqi.com` :5566 | `prewx.cadenzayueqi.com` :5564 |
| IAM | `iam.cadenzayueqi.com` :5560 | `preiam.cadenzayueqi.com` :5562 |
| tuneloop DB | `tuneloop` | `tuneloop_pre_snapshot`（⚠️ 快照库，非 `tuneloop_pre`） |
| IAM DB | `beaconiam` | `beaconiam_pre_snapshot`（⚠️ 快照库，非 `beaconiam_pre`） |
| IAM namespace | `tuneloop` | `tuneloop-pre` |
| systemd unit | `tuneloop.service` | `tuneloop-pre.service` |
| 工作目录 | `/opt/tuneloop/apps/tuneloop` | `/opt/tuneloop-pre/apps/tuneloop-pre` |
| 上传目录 | `/opt/uploads` | `/opt/tuneloop-pre/uploads`（独立隔离！） |

#### Docker Nginx 部署注意

- **bind mount 使用 inode 追踪**：修改挂载源路径的 symlink 后，容器内仍看到旧 inode。**必须 `docker restart tuneloop-nginx`**
- **挂载源路径必须与 deploy.sh 目标一致**：`/opt/tuneloop-pre/apps/tuneloop-pre/mobile` (deploy 写这里) ≡ Docker mount source → 容器内 `/opt/tuneloop-pre/mobile` (nginx root)
- Nginx 挂载映射清单：
  ```
  Host /opt/tuneloop-pre/apps/tuneloop-pre/mobile → Container /opt/tuneloop-pre/mobile
  Host /opt/tuneloop-pre/apps/tuneloop-pre/www    → Container /opt/tuneloop-pre/www
  Host /opt/tuneloop-pre/apps/tuneloop-pre/uploads → Container /opt/tuneloop-pre/uploads
  ```

#### 预生产调试检查清单

部署后逐项验证：

```bash
# 1. 服务状态
systemctl is-active tuneloop-pre beaconiam
ss -tlnp | grep -E '556[234]'

# 2. IAM 连通性
curl -s 'http://localhost:5562/api/v1/auth/public-key.pem' | sha256sum
curl -s 'https://preiam.cadenzayueqi.com/oauth/authorize?client_id=tuneloop-pre_web&response_type=code&redirect_uri=https://preweb.cadenzayueqi.com/callback' -o /dev/null -w '%{http_code}'

# 3. Token 验证（无 Invalid issuer）
journalctl -u tuneloop-pre --no-pager | grep 'Invalid issuer' | wc -l  # 必须为 0

# 4. 前端文件版本
curl -s 'https://prewx.cadenzayueqi.com/index.html' | grep -oP 'index-[a-zA-Z0-9]+.js'
# → 与本地 frontend-mobile/dist/ 对比

# 5. 上传目录
ls -la /opt/tuneloop-pre/apps/tuneloop-pre/uploads  # 不能指向 /opt/uploads

# 6. 后端配置
grep -E 'BEACONIAM_INTERNAL|EXTERNAL_WEB_URL|IAM_NAMESPACE' /opt/tuneloop-pre/apps/tuneloop-pre/.env
# EXTERNAL_WEB_URL 必须 = https://preweb.cadenzayueqi.com（不是 web）
# EXTERNAL_MOBILE_URL 必须 = https://prewx.cadenzayueqi.com（不是 wx）
# BEACONIAM_INTERNAL_URL 必须 = http://localhost:5562（不是 5560）
```

#### 常见预生产配置错误

| 错误 | 症状 | 修复 |
|------|------|------|
| `EXTERNAL_WEB_URL` 指向生产 | Token exchange `invalid credentials` | 改为 `https://preweb.cadenzayueqi.com` |
| `validIssuers` 缺 `preiam` | Token 验证通过但 issuer 拒绝 (40102) | `iam.go` 加 `https://preiam.cadenzayueqi.com` |
| `uploads` 指向 `/opt/uploads` | 预生产和生产上传文件互相覆盖 | 独立目录 `/opt/tuneloop-pre/uploads` |
| Docker 改 symlink 未重启 nginx | 前端仍返回旧 JS 文件 | `docker restart tuneloop-nginx` |
| 只换 binary 不跑 deploy.sh | 前端文件仍是旧版本 | 跑 `deploy.sh` 更新所有软链接 |

#### Go 在 cadenza 上编译

```bash
# cadenza 在中国，用国内 Go proxy
GOPROXY=https://goproxy.cn,direct go build -o ... .

# go.mod 要求高版本 Go 时临时降级（仅用于测试构建，不要提交）
sed -i 's/^go 1.25.0/go 1.22.2/' go.mod && go build ... && git checkout -- go.mod
```

#### WeChat 小程序上传

```bash
# 预生产 app: wx9f96827856269a6c (key: private.wx9f96827856269a6c.key)
make weapp-upload-pre VERSION=x.x.x DESC="pre-release"

# 生产 app: wxcb44a1be70e356ed (key: private.wxcb44a1be70e356ed.key)
make weapp-upload-prod VERSION=x.x.x DESC="release"

# 41001 access_token missing → 微信后台重新生成上传密钥
```

> *Last updated: 2026-07-31*

---

## 🧪 语义变更：必须翻转旧断言（强制）

> 来源：#2418 / #2334 审计教训——「测试全绿」但断言写的是**旧语义**，缺陷藏在绿灯里：
> - #2418：`full` 档未评测仍放行，而既有测试 `payscore_gate_test.go:54` 断言「full 档始终放行」，与 Owner「三档一致」裁定相反；
> - #2334：合同断言写 `smoke 16/16`，产物实际 `63/63`（断言过期，产物才对）。

**规则**：

1. **计划必须列出「被翻转的既有断言」**：文件:行、旧期望 → 新期望、理由（引用 Issue/裁定/文档）。缺此清单 → 计划不完整，不得 accept。
2. **Evidence Contract 必须新增负例行**：至少一条断言「旧行为**已不再发生**」（如 `full + payscore + 未评测 → 拒绝`、`smoke 计数 = 63`），不能只堆正向用例。
3. **禁止保留与需求相反的测试**：任何与新语义冲突的既有断言必须同批修改；确需保留兼容语义（历史/旧客户端），必须显式标注 scope，并在计划 Decision Lock 中写明，不得静默通过。
4. **审计判定**：diff 中每个与新语义相关但未修改的断言 → 必须能在计划中找到对应行说「保持」，否则 **REJECT**（根因：验收未覆盖 / 旧断言固化）。
5. **断言与产物冲突以产物为准**：plan/`evidence.json` 的 assert 与 artifact 实际输出不一致（如 16/16 vs 63/63）→ 先修订计划再重生成证据，禁止用「gate 通过」掩盖。

**同类扫描**：改一个档位/分支的判定后，必须 `grep` 同函数/同语义的所有既有断言（`grep -rn "expected rejection\|始终放行\|16/16"`），逐条核对是否需要翻转。

---

## ✅ 强制验证清单 (Mandatory Verification)

每次修改完成后，必须执行对应的验证步骤：

| 修改类型 | 强制验证 | 命令 |
|---------|---------|------|
| JS/MJS (前端) | ESLint `no-undef` 零错误（`no-use-before-define` 为 warning，仅观察不阻塞） | `npx eslint "src/**/*.{js,jsx,mjs}"` |
| 移动端页面 (frontend-mobile/src) | 页面渲染冒烟：构建通过 ≠ 页面可打开 | `cd frontend-mobile && npm run smoke` |
| Go (后端) | 编译通过 | `go build ./...` |
| Go 单 Issue 验收 | **定向测试**（受影响包/符号）+ 编译冒烟；**不再逐 Issue 跑全量** | `go test ./<pkg> -run '<affected>' -count=1` + `go test ./... -run '^$' -count=1`（≈2–3 分钟） |
| 批次验收（每个批次一次） | **全量**（唯一入口 `scripts/gate.sh`，固定包串行 `-p 1`），产物供各 Issue 计划引用 | `bash scripts/batch-gate.sh --batch <id>`（默认委托 `bash scripts/gate.sh`） |
| 静态守卫 | fail-closed（聚合器/前置阶段失败即非 0） | `make gate-static` / `bash scripts/run-static-guards.sh` |
| **预生产发布后（每次 `make release` / 部署）** | 发布冒烟：版本/路由/鉴权/页面渲染 | `ssh cadenza "bash -s" < scripts/prerelease-smoke/api-smoke.sh`；`node scripts/prerelease-smoke/smoke.mjs`（详规见 `scripts/prerelease-smoke/README.md`） |

> **#2651 吞吐规则（Owner 2026-11-26）**：逐 Issue 跑全量（且 `pre-ready` P5 还要跑 baseline 第二遍）实测 10–30 分钟/单，是吞吐瓶颈。改为：
> 1. 单 Issue gate 只跑 `go build ./...` + 定向测试 + 编译冒烟（`-run '^$'`，全包编译 ≈148s）；
> 2. 一批合并到集成分支后跑一次 `bash scripts/batch-gate.sh`，产出 `docs/evidence/batch/<id>/full-gate.txt`；
> 3. 计划里用 `### Batch Gate Reference`（`source/source_tree/result/timeout/marker: BATCH_GATE_REF_OK`）引用它，`pre-ready` 的 P15 校验该引用、**P5 直接采信不再重跑**；
> 4. 批次 gate 失败 → 该批次所有 Issue 暂停 ready/合并，失败修复后重跑。
> 5. **全量命令只有一处定义**：`scripts/gate.sh`（`go build ./...` + `go test ./... -count=1 -timeout 30m -p 1`；另含静态守卫前置阶段 `scripts/run-static-guards.sh`，可用 `GATE_STATIC_GUARDS=0` 显式跳过）。并行度固定包串行（handlers DROP 自己的 run 库、services/database 连同一库名，包级并行会互相 FORCE 断开 / 清表，见 #3315）；禁止在计划或脚本里另写一份 `-p`；`pre-ready` 的 P5 以 `--full-gate-cmd 'bash scripts/gate.sh'` 调用。

### 验证原则

- **JS/MJS 修改**（含 `frontend-mobile/src/**/*.mjs`，覆盖范围见 `frontend-mobile/eslint.config.mjs` 的 `files`）：必须针对**修改涉及的文件**执行 ESLint，确认无 `no-undef` 错误。不要求无 warning（如 `no-unused-vars`），但必须 0 `no-undef`。
- **移动端页面修改**：除 ESLint 外必须运行 `cd frontend-mobile && npm run smoke`，捕获渲染期 `TypeError`/`ReferenceError`（规则见 `docs/ops/page-smoke.md`）。
- **Go 修改**：必须执行 `go build .` 确认编译通过。
- **预生产发布后**：必跑 `scripts/prerelease-smoke/`（API + 页面渲染）。判定只看 `RESULT: PASS` 与 `PASS=n FAIL=0`；`SKIP:playwright-missing` / `SKIP:chromium-missing`（exit 78）**不得**当作 PASS 或 FAIL。该冒烟 API 全 stub / 无账号，**不覆盖业务正确性**（下单金额、支付回调、库存扣减、weapp 真机仍需人工）。
- **Both**：同时涉及前后端的修改，两组验证都要做。
- 验证结果必须写入 Work Summary Comment。

---

## 🧪 测试夹具契约（新增/修改测试，强制）

> 来源：#3316 / #2271 / #2264。目的：所有测试经**统一入口**访问测试库，禁止自建连接与局部 DDL，避免测试顺序耦合，以及将来改测试库生命周期（分片 / 并行 / 隔离）时的例外点。

**契约（对新增/修改的 `backend/handlers/*_test.go` 生效）**

1. **统一句柄**：数据访问必须经 `testfixtures.GetTestDB(t)` / `SetupTestDB(t)` / `ResetTestDB(t)`（或 `testutil.SetDB(t, db)`）；**禁止**测试内 `gorm.Open(...)` / `sql.Open(...)`。确实要验证 DSN/连接层时，在文件内写注释标记 `fixture-guard:allow-conn`。
2. **禁止局部 DDL / 清表**：不得 `Migrator().DropTable` / `CreateTable` / `TRUNCATE`；清库用 `ResetTestDB`，缺结构时扩展 `testfixtures`。
3. **命名与清理**：新建业务夹具命名 `seed*` / `setup*`，签名 `(*testing.T, *gorm.DB)`，清理一律 `t.Cleanup`。
4. **自包含**：用例不得依赖其他测试或其他包留下的数据（#2264）。

**守卫**：`bash scripts/check-test-fixtures.sh`（默认扫 `backend/handlers/*_test.go`；`--root <dir>` 指向任意夹具树，`--list` 打印扫描根与清单）。输出 `SCANNED= / GRANDFATHER= / CONN= / DDL= / TRUNCATE= / VIOLATIONS=` 与 `VIOLATION:<rule>:<file>`，违规 exit 1；`fixture-guard:allow` 标记与 grandfather 清单放行。

**grandfather（契约生效前存量，禁止新增条目）**

| 规则 | 文件 |
|---|---|
| conn | `handlers/error_copy_2771_test.go`、`handlers/instrument_import_test.go`、`handlers/instrument_update_test.go`、`handlers/user_staff_direct_2904_test.go` |
| truncate | `handlers/iam_orphan_ledger_2773_test.go`、`handlers/promo_override_1863_test.go` |
| ddl | `handlers/pc_idle_2456_test.go` |

> 这 7 个文件在契约生效前已存在：本单不修改、也不作为后续改造的阻塞项；日后修改它们时应顺带迁移到契约写法。新增条目会让守卫的 `GRANDFATHER` 计数偏离 7，审计判红。

**已知限制**：该守卫目前**无自动调用点**（#2271 起即如此），由人工或计划内步骤执行；接入 `pre-ready` / Makefile 属另立单。

---

## 🧾 证据 runner 与合同 token（#3046，强制）

> 来源：#2993 Round 1/2 的 4 个 FAIL 全部是同一类结构性缺陷——同一组验收 token 被**手写**在四处（计划合同、`scripts/verify-<N>.sh` 断言、测试里的 token 输出、`docs/evidence/<N>/evidence.json` 的 `assert`）。任一次改名/新增只落到其中一两处，就出现「`pass=true` 但产物里根本没有该 token」，而 `pre-ready-check.sh` P12 只比对字符串、不读产物，于是 gate 放行。

**规则**：

| # | 规则 | 违反后果 |
|---|------|---------|
| 1 | **计划合同是 token 的唯一源**：`## Evidence Contract` 表（`行 ID / 命令 / 产物 / 断言 / 期望值 / 负例 / 责任人`）定义了产物必须出现的 `NAME=VALUE` | 手打的 token 与合同漂移 → `MISS:` / `VALUE_MISMATCH:` |
| 2 | 实现前先跑 `bash scripts/contract-tokens.sh --plan docs/evidence/<N>/plan.md --checklist`，按输出照抄 token | 凭记忆写 token → 对账失败 |
| 3 | 新增/修改的 `scripts/verify-<N>.sh` **必须** `source scripts/verify-lib.sh`，并用 `verify_lib_finish <N>` 收尾（自动对账 + 输出 `RESULT:` 行） | runner 未 source lib → `test_verify_runners_use_lib.sh` 判红 |
| 4 | 产物首行 provenance（`verify_lib_provenance <N>`）、末行 `RESULT: PASS\|FAIL`；对账失败必须让该行 `RESULT: FAIL`，不得判绿 | 缺 provenance → `PROVENANCE_MISSING` |
| 5 | 同一行 token 粒度一致：聚合 token 与分端 token（`T` 与 `T_<后缀>`）混用必须显式 `aggregate_of:` | 未声明 → `INCONSISTENT_GRANULARITY` |
| 6 | 散文断言是唯一豁免通道，必须显式 `assert_type: prose`（列入人工判定行） | 散文断言无豁免 → `NO_TOKENS:<row>` |
| 7 | 每行**恰好一个**仓库可见产物；`tmp/` 路径不作证据 | 多产物/`tmp/` → `BAD_ARTIFACT` |
| 8 | `scripts/tests/verify-runners-allowlist.txt` 冻结存量 runner（`# baseline_count:` 头注），**只减不增** | 追加条目 → `ALLOWLIST_SHRINK_OK=0` |

> `scripts/verify-request.sh` 是 #3357 的 verification-decision 生产 CLI，不在证据 runner 采用约束内（守卫仅在 `scripts/tests/test_verify_runners_use_lib.sh` 按精确路径豁免，不放宽扫描面、不改 allowlist）。

**工具与检查**（全部 repo-local，不依赖 `~/.config/opencode`）：

```bash
# 实现清单：每行 → 产物 / 必含 token / 合同命令
bash scripts/contract-tokens.sh --plan docs/evidence/<N>/plan.md --checklist
# 对账：产物缺 token 或取值不同 → exit 1
bash scripts/contract-tokens.sh --plan docs/evidence/<N>/plan.md --verify
# 计划改版：列出 token 增/删/改（含改名）
bash scripts/contract-tokens.sh --plan docs/evidence/<N>/plan.md --diff tmp/plan-<N>-old.md
# 合同格式校验：列数 / 单产物 / tmp 拒绝 / 粒度一致性
bash scripts/contract-tokens.sh --plan docs/evidence/<N>/plan.md --lint-plan
```

- 判定前缀固定：`MISS:` / `VALUE_MISMATCH:` / `BAD_ARTIFACT:` / `PROVENANCE_MISSING:` / `NO_TOKENS:` / `INCONSISTENT_GRANULARITY:`。
- 退出码：`0` 通过 / `1` 判红 / `2` 用法或基础设施错误（不得当通过）。
- 边界：只校验「token 存在且取值一致」，不校验业务语义（DOM 顺序等仍由 fixture 负责）；不解析散文语义。

---

### 2026-07-11: WeChat mini-program 调试方法论

> 来源：Profile.jsx `fixImg` 作用域 bug，耗时 ~20 轮迭代。

#### 核心教训：React 静默吞错

当渲染阶段抛出 `ReferenceError`（如变量未定义），React **不报错**，而是**静默回退到上一次有效渲染**。这导致：
- 症状表现为「页面卡在加载中」
- API 日志显示 200（请求成功）
- `setLoading(false)` 确实执行了
- 但渲染崩溃被 React 吞掉，用户看不到任何错误

**排查规则**：当页面卡在 loading 且后端日志显示 200，第一反应应该是**渲染崩溃**，不是 API 超时。

#### 最小渲染测试法（终极二分法）

```jsx
// 替换整个 return，只渲染最简单的 JSX
if (loading) return <LoadingView />
return <View><Text>loaded user={user ? 'yes' : 'no'}</Text></View>
// ↑ 如果这个能显示 → 渲染逻辑有问题，逐步加回 JSX 定位崩溃点
// ↑ 如果仍然卡住 → setLoading(false) 根本没执行
```

#### Taro.showModal 是真机唯一调试手段

微信真机无法看 `console.log`。`Taro.showModal` 是唯一能在真机上确认执行路径的方法。

```jsx
Taro.showModal({ title: 'Debug', content: 'step 1: before API call', showCancel: false })
const resp = await apiFetch(...)
Taro.showModal({ title: 'Debug', content: 'step 2: API returned ' + resp.status, showCancel: false })
```

#### 常见 WeChat mini-program 渲染崩溃原因

| 原因 | 检查方法 |
|------|---------|
| 变量作用域错误（函数定义在使用者的作用域外） | `grep -n "function\|const.*=" 检查定义位置 |
| `user.property` 缺少可选链 | `grep -n "user\." 确认所有访问用 `user?.` |
| Webpack 缓存导致旧代码被使用 | `rm -rf node_modules/.cache` 后重新编译 |
| Taro.reLaunch 导致框架内部错误 | 改用 `navigateBack` 或 `redirectTo` |

#### Webpack 缓存陷阱

Taro v4 的 `cache: { type: 'filesystem' }` 可能缓存旧版模块。修改源码后如果构建产物不含新代码：
```bash
rm -rf frontend-mobile/node_modules/.cache frontend-mobile/dist-weapp
npm run build:weapp
```

> *Last updated: 2026-07-11*

