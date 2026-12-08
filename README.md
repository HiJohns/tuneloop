# TuneLoop - 乐器租赁系统

> 版本: 2.2 | 最后更新: 2026-07-17

基于 **12-Factor App** 和 **Lin-IAM** 身份底座的乐器租赁平台，支持 **租转售 (Rent-to-Own)** 模式。

---

## 📖 项目简介

TuneLoop 是一个面向乐器租赁业务的 SaaS 平台，提供：
- **用户端（微信小程序）**：便捷的乐器浏览、租赁、维保服务
- **商家管理端（PC Web）**：多网点库存管理、订单处理、财务结算
- **平台运营端（PC Web）**：全局治理、商家准入、计费规则配置

---

## 🎯 核心功能

### 用户端（微信小程序）
- ✅ 微信快捷登录，游客可浏览 30 天免登录，注册后会话 1 小时（超时需重新一键登录）
- ✅ 乐器分类与阶梯定价（入门/专业/大师）
- ✅ 3/6/12个月租期选择，12个月享95折
- ✅ **租转售**：租满12个月自动获得所有权
- ✅ 信用免押金体系（信用分达标）
- ✅ 在线维保申请与进度追踪
- ✅ 电子所有权证书下载

### 商家管理端（PC）
- ✅ 设备台账（SN码管理、折旧计算）
- ✅ 库存监控（在库/在租/维保三态）
- ✅ 所有权预警（即将转售资产）
- ✅ 逾期提醒与工单管理
- ✅ 网点间资产调拨
- ✅ 佣金结算与流水报表
- ✅ **Excel批量导入/导出** - 支持乐器信息批量导入，字段映射，错误行提示；支持按条件导出，自定义字段

### 平台运营端（PC）
- ✅ 商家准入审核与RBAC权限配置
- ✅ 定价矩阵（Excel网格编辑）
- ✅ 维保服务包配置
- ✅ 全局结算与押金监管
- ✅ 资产全流程Timeline追踪
- ✅ 全网资产分布地图

---

## 🏗️ 技术架构

### 后端
- **语言**: Go 1.21+
- **框架**: Gin Web Framework
- **数据库**: PostgreSQL (支持JSONB)
- **认证**: Lin-IAM 集成
- **迁移**: golang-migrate

### 前端
- **PC端**: React 18 + TypeScript + Ant Design 5.x + Tailwind CSS
- **移动端**: Taro 4.x（一套 React 代码同时输出 **H5** 和 **微信小程序**）
- **地图**: 高德地图 AMap

> **架构要点**：移动端通过 `src/platform/` 抽象层实现跨端适配。同一份 `.jsx` 代码经 Vite 编译为 H5（浏览器），经 Taro 编译为微信小程序。`.tsx` 文件仅为 Taro 页面注册所需的薄壳（`export { default } from '../../Xxx'`），业务逻辑全在 `.jsx` 中。详见 `docs/topics/wechat/weapp.md` 和 `AGENTS.md §跨端代码复用架构`。

### 核心依赖
```
backend:
  - github.com/gin-gonic/gin v1.9.1
  - github.com/golang-jwt/jwt/v5 v5.0.0
  - gorm.io/gorm v1.25.5
  - gorm.io/driver/postgres v1.5.4
  - github.com/golang-migrate/migrate/v4 v4.16.2

frontend-pc:
  - react: ^18.2.0
  - antd: ^5.12.0
  - react-router-dom: ^6.20.0
  - tailwindcss: ^3.3.5

frontend-mobile:
  - react: ^18.2.0
  - @tarojs/cli: ^4.2.0
  - @tarojs/components: ^4.2.0
  - @tarojs/taro: ^4.2.0
  - tailwindcss: ^3.3.5
  - vite: ^5.0.0
```

---

## 🔐 Lin-IAM 集成

### 认证流程
1. **重定向**: 业务系统引导用户至 IAM 登录页
2. **回调**: IAM 携带 `code` 跳转回业务系统
3. **令牌交换**: 后端用 `code` 换取 JWT
4. **上下文注入**: 自动提取 `tid` (租户)、`oid` (组织)、`sub` (用户ID)

### JWT Claims
```json
{
  "iss": "beacon-iam",
  "sub": "uuid-user-id",
  "tid": "uuid-tenant-id",
  "oid": "uuid-org-id",
  "role": "OWNER",
  "own": true
}
```

### 会话有效期

| 用户类型 | 有效期 | 配置位置 |
|---------|--------|---------|
| 游客 (GUEST) | 30 天 | `init.js` → `ensureGuestToken()` |
| 已注册用户 | 1 小时 | IAM `JWT_SESSION_TIMEOUT=60` (分钟) |

注册用户超时后点击「微信一键登录」即可恢复会话（无需重新注册，wx_openid 已绑定）。

### DEBUG 模式

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `DEBUG_MODE` | `false` | 设为 `true` 开启调试功能（库存/订单状态编辑等） |

### 白标化 (White-labeling)
- **动态主题**: 根据 `client_id` 加载品牌色和 Logo
- **配置端点**: `GET /api/common/brand-config`
- **覆盖范围**: 登录页、Dashboard、所有组件

---

## 🔖 版本管理

- **服务器版本**：仓库根 `VERSION` 文件（语义化 `1.0.x`），`make release` 经 ldflags 注入 Go 二进制，`GET /api/config` 返回
- **前端版本**：Makefile `FRONTEND_VERSION := 1.0.<git短码>` 自动生成，构建时注入小程序（`TARO_APP_VERSION`）与 H5（`VITE_APP_VERSION`），「我的」页底部显示
- **小程序微信版本号**：上传时 `APP_VERSION` 指定（`1.0.x-dev` 开发版 / `1.0.x` 发布版，审核版必须高于线上）
- **分支策略**：main（仅发布）+ develop（日常开发），发布流程与版本动作详见 `AGENTS.md` §分支策略/版本管理

---
## 🚀 快速开始

### 环境要求
- Go 1.21+
- Node.js 22 LTS（Taro 4.x 不兼容 Node.js v24）
- PostgreSQL 14+
- 微信开发者工具（用于 weapp 预览和调试）

### 环境初始化（新克隆第一步）

克隆仓库后**先**执行（注意是全局仓的绝对路径——首次初始化前，仓库内的 `scripts/prepare.sh` 并不存在）：

```bash
bash ~/.config/opencode/scripts/prepare.sh
```

它会重建三类**本机运行时软链**（目标指向本机 `~/.config/opencode/**`）：

- 工作流脚本：`scripts/*.sh`（如 `find_issue.sh`、`opencode_gh.sh`、`prepare.sh`、`worktree-create.sh`、`worktree-guard.sh`、`cleanup-*.sh`）
- 角色与指令文档：`prompts/instructions*.md`、`prompts/task-profiles.md`
- 会话入口：`start.sh`

这些软链**不随仓库分发**（已被 `.gitignore` 忽略，仓库只跟踪 2 个业务/跨仓软链）。因此：

- `git pull` 后若发现上述工作流脚本「消失」或指向不存在路径，即为**未跑 prepare**；
- 新增 prepare 软链时须同步 `.gitignore`，禁止 `git add -f` 把本机状态提交回仓库。

前置条件：`~/.config/opencode` 已存在且包含 `scripts/` 与 `prompts/`（即已安装本工作流仓库）。

### WeChat Pay 配置

**运行时一律为真实微信支付**（#1719 起模拟支付已移除，`WECHAT_PAY_MOCK_MODE` 不再生效）。支付页支持优惠码（OREZ 全免 / ENO 1%），金额由后端服务端重算。

配置详见 `docs/topics/wechat/wechat-pay-integration.md §一`：

#### .env 配置（tuneloop 侧）

| 变量 | 说明 | 从哪获取 |
|------|------|---------|
| `WECHAT_PAY_MCH_ID` | 商户号 | 商户平台 → 账户中心 → 商户信息 |
| `WECHAT_PAY_API_V3_KEY` | APIv3 密钥 | 商户平台 → API 安全 → APIv3 密钥（自己设置 32 位随机串） |
| `WECHAT_PAY_CERT_SERIAL_NO` | 证书序列号 | 商户平台 → API 安全 → API 证书（下载后提取） |
| `WECHAT_PAY_PRIVATE_KEY_PATH` | 私钥路径 | 同上，`apiclient_key.pem` 文件路径 |

#### 微信平台操作（不需修改 tuneloop 代码）

- **产品授权**：商户平台 → 产品中心 → 分别申请开通 **JSAPI / H5 / Native 支付**（审核通过即生效，无值需填写）
- **关联商户号**：小程序后台 → 功能 → 微信支付 → 关联商户号（绑定 `wxcb44a1be70e356ed`）
- **H5 支付**：开放平台 → 管理中心 → 网站应用 → 开发 → 微信支付 → 关联商户号

#### 回调域名（填入微信商户平台 — 域名白名单）

支付和退款的回调 URL 由 tuneloop 代码在调用微信 API 时动态传入（`notify_url` 参数），不必也无法在平台上预配置。

但微信要求回调域名必须提前加入白名单。在商户平台填入**域名**（非完整 URL）：

| 用途 | 值 |
|------|-----|
| 支付回调域名 | `wx.cadenzayueqi.com` |

> 👆 只填域名，**不要**加 `https://` 和路径。填入位置：商户平台 → 产品中心 → JSAPI 支付 → 开发配置 → 支付回调域名。

### 后端启动
```bash
cd backend

# 1. 安装依赖
go mod tidy

# 2. 配置环境变量
cp .env.example .env
# 编辑 .env 文件，配置数据库和IAM参数

# 3. 数据库迁移
go run cmd/migrate/main.go

# 4. 启动服务
go run main.go
# 后端 API: http://localhost:5557
```

### PC端前端启动
```bash
cd frontend-pc

# 1. 安装依赖
npm install

# 2. 配置环境变量
cp .env.example .env
# 编辑 .env 文件

# 3. 开发模式
npm run dev

# 4. 构建生产包
npm run build
```

### 移动端 (H5 + 微信小程序)

```bash
cd frontend-mobile

# 1. 安装依赖
npm install

# 2. H5 开发模式 (浏览器)
npm run dev
# → http://localhost:5553

# 3. 微信小程序开发模式 (需 Node.js v22)
nvm use 22
npm run dev:weapp
# → 微信开发者工具 → 导入 dist-weapp/ 目录

# 4. 构建生产包
npm run build      # H5
npm run build:weapp # 小程序
```

> **架构说明**：同一套 `.jsx` 代码同时编译为 H5（Vite）和微信小程序（Taro）。`src/platform/` 层根据编译目标自动切换浏览器 API ↔ Taro API。详见 `docs/topics/wechat/weapp.md`。

> **预生产小程序**：预生产环境使用独立的小程序账户，编译后**归档到本地 `releases/weapp-pre/`**，再从归档上传（不重新编译——保证发布内容 = 已验证内容）。生产版 AppID = `wxcb44a1be70e356ed`，预生产 AppID = `wx9f96827856269a6c`。归档保留 ≥180 天，可随时回退到更早版本。详见 §小程序发布流程（#1619）。

---

## 🚀 开发环境

### 工作目录
项目根目录

### 启动服务
```bash
# 启动后端服务
make run

# 启动 PC 前端 Vite 服务
make web-dev

# 启动移动端 H5 Vite 服务
make mobile-dev

# 启动移动端小程序开发编译 (watch)
make mobile-weapp-dev

# 构建全量发布包（预生产，晋升生产见 §预生产/生产发布流程）
make release

# 小程序：构建 → 归档（不上传，版本号自动生成 YYYYMMDD-HHMMSS_COMMITID）
make weapp-build-pre VERSION=20260811-021851_abcd1234    # 预生产（prewx apiBaseUrl，appid wx9f96827856269a6c）
make weapp-build-prod VERSION=20260811-021851_abcd1234   # 生产（wx apiBaseUrl，appid wxcb44a1be70e356ed）

# 小程序：上传已归档版本（不重新编译——保证发布内容 = 已验证内容）
make weapp-upload-pre VERSION=20260811-021851_abcd1234 DESC="release note"
make weapp-upload-prod VERSION=20260811-021851_abcd1234 DESC="release note"

# 小程序：回退 = 上传更早归档（无需重新编译旧 commit）
make weapp-upload-pre VERSION=20260810-123456_OLDER DESC="rollback"

# 小程序：清理 180 天前归档
make weapp-cleanup DRY=1   # 预览
make weapp-cleanup          # 实际执行
```

### 访问地址
- https://opencode.linxdeep.com:5552 → IAM (Vite)
- https://opencode.linxdeep.com:5553 → Mobile H5 (Vite)
- https://opencode.linxdeep.com:5554 → PC Web (Vite)
- https://opencode.linxdeep.com:5557 → 后端 API
- https://opencode.linxdeep.com:5561 → IAM API

### 配置
在根目录的 `.env` 中完成 IAM 相关跳转配置

---

## 🚀 预生产 / 生产发布流程

### 设计原则

**所有构建都经过预生产验证，再晋升到生产。** 同一份构建产物（zip）先部署到预生产环境验证，确认无误后通过 `release.sh` 晋升到生产。前端 IAM 配置通过 `/api/config` 运行时获取（非编译时注入），因此同一份构建在不同环境的 backend `.env` 下自动适配。

### 1. 编译

```bash
# 修改版本号（按需）
make bump-build     # 1.0.0 → 1.0.1
make bump-minor     # 1.0.1 → 1.1.0
make bump-major     # 1.1.0 → 2.0.0

# 查看当前版本
make version

# 编译发布包（始终输出 tuneloop-pre_*.zip）
make release
```

产物：`/opt/flow/tuneloop-pre_<timestamp>_<hash>.zip`（自动 scp 到 cadenza）

### 2. 部署到预生产

```bash
# 在 cadenza 上
cd /opt/flow
TUNELOOP_APPS_BASE=/opt/tuneloop-pre/apps ./deploy.sh tuneloop-pre_*.zip
```

验证：https://preweb.cadenzayueqi.com 和 https://prewx.cadenzayueqi.com

### 3. 晋升到生产

```bash
# 在 cadenza 上（会在解压时将内部目录 tuneloop-pre → tuneloop，复制为新文件，再走 deploy.sh）
/opt/flow/release.sh tuneloop-pre_20260717-184337_55758503.zip
```

验证：https://web.cadenzayueqi.com 和 https://wx.cadenzayueqi.com

### 预生产环境架构

| 组件 | 端口 | 域名 | 服务名 |
|------|------|------|--------|
| beaconiam-pre (IAM) | 5562 | preiam.cadenzayueqi.com | `beaconiam-pre.service` |
| tuneloop-pre (Web) | 5563 | preweb.cadenzayueqi.com | `tuneloop-pre.service` |
| tuneloop-pre (WX) | 5564 | prewx.cadenzayueqi.com | (同一服务，双端口) |
| tuneloop-pre (WeApp) | — | 预生产小程序 (`wx9f96827856269a6c`) | **归档流程**：构建 → `releases/weapp-pre/` → 从归档上传 |
| DB | 5432 | — | `tuneloop_pre` / `beaconiam_pre` |

### 预生产微信小程序

预生产环境使用**独立的小程序账户** `wx9f96827856269a6c`（与生产 `wxcb44a1be70e356ed` 不同），需准备以下文件：

| 文件 | 位置 | 说明 |
|------|------|------|
| 私钥文件 | `frontend-mobile/private.wx9f96827856269a6c.key` | 微信公众平台 → 开发 → 开发设置 → 小程序代码上传，生成下载 |
| App Secret | 后端 `.env` | 用于微信登录、支付等 API 调用（不参与小程序上传） |

> **注意**：生产版和预生产版使用**不同的 apiBaseUrl** 编译（`weapp-build-pre` → prewx，`weapp-build-prod` → wx），分别归档到 `releases/weapp-pre/` 和 `releases/weapp-prod/`。**上传不重新编译**——每次上传必须指定已存在的归档版本号（`make weapp-upload-pre VERSION=x`），确保发布内容 = 已验证内容。归档保留 ≥180 天，回退只需上传更早归档。

### 小程序发布流程（#1619）

```bash
# 构建 + 归档（不上传，版本号自动生成 YYYYMMDD-HHMMSS_COMMITID）
make weapp-build-pre VERSION=20260811-021851_abcd1234    # 预生产
make weapp-build-prod VERSION=20260811-021851_abcd1234   # 生产

# 上传已归档版本（不重新编译——保证发布内容 = 已验证内容）
make weapp-upload-pre VERSION=20260811-021851_abcd1234 DESC="..."
make weapp-upload-prod VERSION=20260811-021851_abcd1234 DESC="..."

# 回退 = 上传更早归档（无需重新编译旧 commit）
make weapp-upload-pre VERSION=20260810-OLDER_HASH DESC="rollback"

# 清理 180 天前归档
make weapp-cleanup DRY=1   # 预览
make weapp-cleanup          # 实际执行
```

### 脚本说明

| 脚本 | 位置 | 功能 |
|------|------|------|
| `deploy.sh` | `/opt/flow/` | 解压 → 停止服务 → 更新 symlink → 启动服务 → 重载 nginx。支持 `TUNELOOP_APPS_BASE` 环境变量切换目标目录 |
| `release.sh` | `/opt/flow/` | 接受 `tuneloop-pre_*.zip` → 解压、改名内部目录 → 重新压缩为 `tuneloop_*.zip` → 调用 `deploy.sh` 部署到生产 |

### 首次部署预生产环境

首次部署需要先创建目录、数据库、系统服务（已在 #1386 完成），后续只需 `make release` + 部署命令。

---

## 🏷️ 版本管理

### 版本号规则（SemVer）

```
major.minor.build
  │     │     └── 每次编译递增（make bump-build）
  │     └──────── 功能迭代递增（make bump-minor），重置 build
  └────────────── 重大变更递增（make bump-major），重置 minor 和 build
```

版本号存储在 `VERSION` 文件中，编译时通过 `-ldflags` 注入 Go binary。

### 版本查看

| 位置 | 说明 |
|------|------|
| **PC 端** | Header 栏用户信息左侧显示 `v1.0.0`（仅非 dev 版本显示） |
| **移动端** | Profile 页面底部显示 `v1.0.0`（仅非 dev 版本显示） |
| **命令行** | `make version` |
| **API** | `GET /api/config` 响应中的 `version` 字段 |

---

## 📁 项目结构

> 以下为真实布局（每条路径都在本仓库中存在）。新增/删除目录时请同步本树；
> `scripts/check-doc-paths-3001.sh r1` 会逐条校验路径存在性。

```
tuneloop/
├── backend/                          # Go 后端（REST API）
│   ├── main.go                      # 入口文件 / 路由注册
│   ├── handlers/                    # HTTP 处理器（按域拆分：api.go / auth.go / brand.go …）
│   ├── middleware/                  # 中间件（iam.go：IAM JWT 校验）
│   ├── services/                    # 业务服务（iam.go：IAM 交互）
│   ├── database/                    # 数据库连接与迁移
│   │   ├── db.go                    # 连接管理
│   │   └── migrations/              # SQL 迁移文件（001_initial_schema.up.sql …）
│   └── models/                      # GORM 数据模型（models.go 等）
│
├── frontend-pc/                     # PC 管理后台（React + Vite + Ant Design）
│   ├── src/
│   │   ├── App.jsx                  # 根组件 / 菜单数组 / 权限过滤
│   │   ├── main.jsx                 # 渲染入口
│   │   ├── components/              # 共享组件
│   │   ├── pages/                   # 页面组件（Dashboard.jsx 等）
│   │   ├── config/                  # 配置（menuPermissions.js：菜单权限）
│   │   ├── hooks/                   # 自定义 Hooks
│   │   ├── services/                # API 客户端（api.js）
│   │   └── utils/                   # 工具函数
│   └── package.json
│
├── frontend-mobile/                 # 移动端（Taro：微信小程序 + H5）
│   ├── src/
│   │   ├── app.config.ts            # Taro 页面注册
│   │   ├── app.tsx                  # 小程序入口
│   │   ├── App-H5.jsx               # H5 入口
│   │   ├── pages/                   # 页面组件（两端共用 .jsx）
│   │   ├── pages-weapp/             # 小程序独有页面
│   │   ├── components/              # 共享组件
│   │   ├── platform/                # 跨端适配层（browser.js / index.weapp.js）
│   │   └── taro-shim.js             # H5 构建时的 Taro 组件垫片
│   └── package.json
│
├── docs/                            # 文档
│   ├── README.md                    # 文档索引
│   ├── spec/                        # 规格（features.md / api/api.md / ui/ui.md）
│   ├── cases/                       # 用例与跨端差异清单
│   ├── topics/                      # 专题文档（iam/iam.md、wechat/、media/）
│   └── ops/                         # 运维（release-checklist.md 等）
│
└── scripts/                         # 构建与 CI 辅助脚本
```

---

## 🔧 关键功能实现

### 1. 数据库迁移
```bash
# 创建新迁移
cd backend/database/migrations
goose create add_new_table sql

# 执行迁移
go run cmd/migrate/main.go
```

### 2. IAM 中间件使用
```go
// 在路由组中应用
api := r.Group("/api")
api.Use(middleware.IAMInterceptor(publicKey))
{
    api.GET("/orders", handlers.GetOrders)
}
```

### 3. 上下文提取
```go
func GetOrders(c *gin.Context) {
    tenantID := middleware.GetTenantID(c.Request.Context())
    orgID := middleware.GetOrgID(c.Request.Context())
    
    // 自动过滤当前租户数据
    orders := db.Where("tenant_id = ?", tenantID).Find(&orders)
}
```

### 4. 白标化配置
```tsx
// 在组件中使用
const { config } = useBrand();

<Button style={{ 
  backgroundColor: config?.primary_color 
}}>
  主题按钮
</Button>
```

---

## 📜 环境变量

### 后端 (.env)
```bash
# PostgreSQL Database
POSTGRES_HOST=localhost          # Database host (default: localhost)
POSTGRES_PORT=5432              # Database port (default: 5432)
POSTGRES_USER=tuneloop          # Database username (default: tuneloop)
POSTGRES_PASSWORD=your_password # Database password
TUNELOOP_DB=tuneloop            # Database name (default: tuneloop)
DB_SSLMODE=disable              # SSL mode (default: disable)

# Beacon IAM Integration
BEACONIAM_EXTERNAL_URL=https://iam.example.com  # External IAM URL (frontend redirect)
BEACONIAM_INTERNAL_URL=http://localhost:8080    # Internal IAM URL (backend API calls)
IAM_CLIENT_ID=tuneloop
IAM_CLIENT_SECRET=your_secret_key

# Service URLs
TUNELOOP_WWW_URL=http://localhost:5554  # PC Web service URL (default)
EXTERNAL_MOBILE_URL=http://localhost:5553   # WeChat mobile service URL (default)

# WeChat Pay (required for real payments; no mock fallback since #1719)
WECHAT_PAY_MCH_ID=                     # Merchant ID (required; no mock fallback since #1719)
WECHAT_PAY_API_V3_KEY=                 # API v3 key (32 chars)
WECHAT_PAY_CERT_SERIAL_NO=             # Certificate serial number
WECHAT_PAY_PRIVATE_KEY_PATH=           # Path to apiclient_key.pem

# 回调 URL 由 tuneloop 代码固定，不需在 .env 中配置
# 需将以下 URL 填入微信商户平台（见下方 §WeChat Pay 回调 URL）
```

### WeChat Pay 回调 URL（固定值，填到微信商户平台）

| 用途 | URL |
|------|-----|
| 支付回调 | `https://wx.cadenzayueqi.com/api/wechatpay/notify` |
| 退款回调 | `https://wx.cadenzayueqi.com/api/wechatpay/refund-notify` |

> 路径由 `backend/main.go`（第 189-190 行）注册，域名随部署环境变化。
> 将此 URL 填入微信商户平台：产品中心 → JSAPI 支付 → 开发配置 → 支付回调域名。

### 前端 (.env)
```bash
# IAM (uses external URL for frontend redirect)
VITE_IAM_URL=https://iam.example.com
VITE_CLIENT_ID=tuneloop

# API (backend service)
VITE_API_BASE=http://localhost:5554/api
```

---

## 📝 开发规范

### Commit 规范
```bash
feat: 新功能
fix: 修复bug
docs: 文档更新
test: 测试代码
refactor: 重构代码
```

### 代码风格
- Go: 遵循 Uber Go Style Guide
- React: 遵循 Airbnb React Style Guide
- TypeScript: 严格模式，禁用 `any`

---

## 🤝 贡献指南

1. **Fork** 项目
2. **创建分支**: `git checkout -b feature/your-feature`
3. **提交变更**: `git commit -am 'feat: add new feature'`
4. **推送分支**: `git push origin feature/your-feature`
5. **创建 Pull Request**

---

## 📄 许可证

MIT License

---

## 📞 联系方式

- **项目主页**: https://github.com/HiJohns/tuneloop
- **问题反馈**: https://github.com/HiJohns/tuneloop/issues
- **文档**: https://github.com/HiJohns/tuneloop/tree/main/docs

---

*最后更新: 2026-07-17 | 基于 docs/spec/features.md v26.3.16*
*Model: minimax-m2.5-free*
