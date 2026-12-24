## Accepted Plan (Rev 1)

Issue: #3723 — [Bug][H5][维修服务] 创建维修服务单页照片/视频「＋」点击无响应（input 使用 hidden 类不可点击）
Checks-Index: v1

Tags: bug, code:js, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui" --files "frontend-mobile/src/pages/RepairServiceCreate.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx,scripts/verify-3723.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> * `WARN:CHECK_UNKNOWN_TAG`：无。
> * `WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤处理并记录：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage`（本单不改核心文档，已做一致性扫描：`docs/spec/ui/ui.md` §3.25 与 `docs/cases/repair-service.md` 的表单口径均为「描述 + 照片 ≤6 + 视频可选 ≤1 段」，无冲突）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` / `render-smoke-check`（R1/R2 用 vitest jsdom 真实 `render(` + `fireEvent` 验证 H5 照片/视频/评价照片控件可达可点、预览删除与提交载荷，R3 fresh `build:weapp` + wxml 探针）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（不新增 locale 分支，沿用既有中文文案）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无 section/locale/export 体系变更）；`SKIP:CHECK_NOT_SELECTED api-path-check`（不新增/修改 API 路径）；其余 dropped 模块与本单范围无关，均执行内联最小步骤。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / plan-lint；未运行 `go build/test`、`npm`、`vitest`、`make`、全量 pre-ready，未创建 worktree。
> * `[Core Update Required]`：无（核心文档不约束 H5 `<input type="file">` 触发方式，任务目标无冲突）。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `31db6c676`）

| # | 事实 | 位置（可复现） |
|---|------|----------------|
| F1 | 创建页 H5 照片 `＋` 是 `<View>`（无 `onClick`），内嵌 `<input type="file" ... className="hidden" style={{ position: 'absolute', inset: 0, opacity: 0 }} />`；Tailwind `hidden` = `display:none`，内联 `position/inset/opacity` 覆盖不了 `display:none`，且外层无 `position:relative`、无 ref/点击转发 → 点击 `＋` 无任何响应 | `frontend-mobile/src/pages/RepairServiceCreate.jsx:235-239` |
| F2 | 创建页 H5 视频 `＋ 选择试奏视频` 同样是 `<View>`（无 `onClick`）+ `<input type="file" accept="video/*" className="hidden" style={{ position: 'absolute', inset: 0, opacity: 0 }} />`；外层虽有 `position:relative`，input 仍因 `display:none` 不参与命中测试 → 点击无响应 | `frontend-mobile/src/pages/RepairServiceCreate.jsx:262-266` |
| F3 | 创建页小程序端走 `Taro.chooseImage` / `Taro.chooseMedia` 分支（`env.isMiniProgram ? ... : ...`），不受 H5 `<input>` 影响；H5 选图回调 `addPhotosH5` 与选视频回调 `addVideoH5` 本身逻辑完整（多选、上限 6、清空 `e.target.value`） | `frontend-mobile/src/pages/RepairServiceCreate.jsx:84-88,90-97,100-108,109-113,229-240,256-267` |
| F4 | 同类遗漏：详情页评价区 H5 `＋` 是 `<View>`（无 `onClick`）内嵌 `<input type="file" accept="image/*" multiple className="hidden" style={{ position: 'absolute', inset: 0, opacity: 0 }} />`，同样不可点击 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:965-974` |
| F5 | 同仓既有可用先例（H5 专用 `input` 放在 `!env.isMiniProgram` 分支，通过 `ref` + `onClick={() => inputRef.current?.click()}` 触发，input 保持 `className="hidden"`）：`ImageUploader`、`RepairScan`、`ReceivingRepairScan`；`ReceiveConfirm`/`RepairWorkflow`/`ShippingInterface`/`ReceivingInterface`/`RepairRecordPanel`/`StaffInstrumentForm`/`TransitReceive` 使用 `<label>` 包裹 `hidden` input | `frontend-mobile/src/components/ImageUploader.jsx:50-56,89-112`；`frontend-mobile/src/pages/RepairScan.jsx:155-162`；`frontend-mobile/src/pages/ReceivingRepairScan.jsx:210-217`；`frontend-mobile/src/pages/ReceiveConfirm.jsx:224-232` |
| F6 | 创建/详情两页均为 H5 与 weapp 共享唯一业务源：H5 由 `App-H5.jsx` 注册 `/repair-service-create`、`/repair-service-detail`；weapp 由 `pages-weapp/repair-service-create/index.tsx`、`pages-weapp/repair-service-detail/index.tsx` 直接 import 同一 `.jsx` | `frontend-mobile/src/App-H5.jsx:317-319`；`frontend-mobile/src/pages-weapp/repair-service-create/index.tsx:2`；`frontend-mobile/src/pages-weapp/repair-service-detail/index.tsx:2` |
| F7 | 创建页提交载荷：`POST /api/user/repair-services`，body `{description, photos[], video?, technician_id}`；照片/视频先经 `POST /api/upload` 取 `file_key`（`#2060` 视频可选）；评价提交 `POST /api/user/repair-services/:id/review`，body `{rating, message, photos[]}` | `frontend-mobile/src/pages/RepairServiceCreate.jsx:126-156`；`frontend-mobile/src/pages/RepairServiceDetail.jsx:450-466`；`backend/main.go:759,854,863` |
| F8 | 现有 page-smoke 无 `RepairServiceCreate` 专属渲染测试；详情页既有测试（3657/3697/3673）未覆盖评价区 H5 `＋` 文件选择点击；本单新增独立测试文件，不改既有测试 | `frontend-mobile/scripts/page-smoke/`（`grep -l RepairServiceCreate` 无匹配） |
| F9 | 文档口径：`docs/spec/ui/ui.md` §3.25 描述创建页字段/流程，`docs/cases/repair-service.md:53-54,203` 描述照片 ≤6、视频可选 ≤1 段、评价照片 ≤6；未规定 H5 文件选择器触发机制，无冲突 | `docs/spec/ui/ui.md:3644,3668-3669`；`docs/cases/repair-service.md:53-54,203` |
| F10 | 基线文件确为缺陷形态：两页合计 3 处 `position: 'absolute', inset: 0, opacity: 0` 叠加 `className="hidden"`，且 0 处 `photoInputRef`/`videoInputRef`/`reviewPhotoInputRef` 触发 | `git show 9f137a0b0:frontend-mobile/src/pages/RepairServiceCreate.jsx`；`git show 9f137a0b0:frontend-mobile/src/pages/RepairServiceDetail.jsx` |

## 1. 变更设计（实现前锁定）

### B1 `frontend-mobile/src/pages/RepairServiceCreate.jsx`（产品源文件 1）

1. 第 1 行 `import { useState, useEffect } from 'react'` → 增加 `useRef`。
2. 在状态声明后新增两个 ref：`const photoInputRef = useRef(null)` 与 `const videoInputRef = useRef(null)`。
3. H5 照片分支（`:235-239`）：
   - 外层 `<View>` 增加 `onClick={() => photoInputRef.current?.click()}`（与同仓 `ImageUploader`/`RepairScan` 一致）；
   - `<input>` 增加 `ref={photoInputRef}`，保留 `type="file" accept="image/*" capture="environment" multiple className="hidden"` 与 `onChange={addPhotosH5}`；移除无效的 `style={{ position: 'absolute', inset: 0, opacity: 0 }}`（`hidden` 下是死样式）；
   - H5 回调 `addPhotosH5`（多选、slice 到 `MAX_PHOTOS=6`）保持不变。
4. H5 视频分支（`:262-266`）：
   - 外层 `<View>` 增加 `onClick={() => videoInputRef.current?.click()}`（可保留或移除无用的 `position: 'relative'`，本计划移除死样式）；
   - `<input>` 增加 `ref={videoInputRef}`，保留 `type="file" accept="video/*" className="hidden"` 与 `onChange={addVideoH5}`；移除 `style={{ position: 'absolute', inset: 0, opacity: 0 }}`；
   - H5 回调 `addVideoH5` 与预览/删除逻辑保持不变。
5. 小程序端（`env.isMiniProgram`）分支、提交/上传逻辑、页面布局与文案均不改；不新增原生 HTML 交互/媒体标签到 weapp 可达路径（`<input>` 仅存在于 `!env.isMiniProgram` 的 H5 分支，符合 AGENTS 规则）。

### B2 `frontend-mobile/src/pages/RepairServiceDetail.jsx`（产品源文件 2）

1. 第 1 行 import 增加 `useRef`。
2. 在评价表单状态 `reviewPhotos` 附近（`:112-115`）新增 `const reviewPhotoInputRef = useRef(null)`。
3. 评价区 H5 分支（`:965-974`）：
   - 外层 `<View>` 增加 `onClick={() => reviewPhotoInputRef.current?.click()}`；
   - `<input>` 增加 `ref={reviewPhotoInputRef}`，保留 `type="file" accept="image/*" multiple className="hidden"` 与既有 `onChange`（追加、slice 到 `MAX_PHOTOS=6`、清空 value）；移除死样式 `style={{ position: 'absolute', inset: 0, opacity: 0 }}`；
   - 预览（点击删除）与 `submitReview` 上传/提交逻辑保持不变。
4. 小程序评价分支、其他面板与 API 均不改。

### B3 新增 `frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx`

复用 page-smoke vitest/jsdom 模式（`@testing-library/react` `render(` + `fireEvent` + `waitFor` + `screen`，`MemoryRouter`，真实 `src/platform` + `taro-shim.js`，`URL.createObjectURL` stub 返回 `blob:3723`）：

- **describe `#3723 H5 create file picker`**（默认 `env.isMiniProgram=false`，`MemoryRouter` `/repair-service-create?technician_id=tech-3723`，fetch 桩返回师傅、`/upload` 顺序返回 `photo_key_1`/`video_key_1`、`POST /api/user/repair-services` 返回 `{id:'rs-3723', repair_code:'RS3723'}`）：
  1. 渲染真实 `RepairServiceCreate`，等待「照片（0/6）」；定位 `input[type="file"][accept="image/*"]`，`vi.spyOn(input, 'click')` 拦截；
  2. `fireEvent.click(screen.getByText('＋'))` 后断言 `input.click` 调用 1 次 → `H5_CREATE_PHOTO_PLUS_OPENS_INPUT=1`；
  3. `fireEvent.change(input, { target: { files: [f1, f2] } })` → 等待「照片（2/6）」→ `H5_CREATE_PHOTO_MULTI_SELECT=1`；
  4. 点击第一个 `✕` 删除照片 → 等待「照片（1/6）」→ `H5_CREATE_PHOTO_REMOVE=1`；
  5. 定位 `input[type="file"][accept="video/*"]`，spy `click`，点击「＋ 选择试奏视频」→ 断言 `video input.click` 调用 1 次 → `H5_CREATE_VIDEO_PLUS_OPENS_INPUT=1`；`fireEvent.change` 选视频文件后断言 `<video>` 渲染（`URL.createObjectURL` 预览）→ `H5_CREATE_VIDEO_SELECTED=1`；
  6. 填「描述乐器问题（无需填写识别码）」=`琴键失灵` 后点击「提交维修服务单」，等待 `POST /api/user/repair-services`；断言 body `description=琴键失灵`、`photos=['photo_key_1']`、`video='video_key_1'`、`technician_id='tech-3723'` → `H5_CREATE_SUBMIT_PAYLOAD=1`；
  7. 负例（可证伪）：若旧实现点击 `＋` 不调用 `input.click()`，`H5_CREATE_PHOTO_PLUS_OPENS_INPUT=0`；本用例直接断言 `expect(clickSpy).toHaveBeenCalledTimes(1)`，旧代码必红。
- **describe 同组第二用例**：多个文件超过 6 张（一次 `change` 7 个文件）→ 断言「照片（6/6）」且 `照片（7/6）` 不存在 → `H5_CREATE_PHOTO_MAX6=1`。
- **describe `#3723 H5 detail review picker`**（`setToken(customerToken())`，`MemoryRouter` `/repair-service-detail?order_id=repair-3723-detail`，fetch 桩 `GET /api/user/repair-services/:id` 返回 `status=closed` + `timeline=[{record_type:'settled'}]` + `review=null`，`POST /api/upload` 返回 `review_key_1`，`POST /api/user/repair-services/:id/review` 记录 body 返回 success；`dialog.alert` spy `Promise.resolve`）：
  1. 渲染真实 `RepairServiceDetail`，等待「评价本次维修服务」；定位 `input[type="file"]` 并 spy `click`；
  2. 点击 `＋` → 断言 `input.click` 调用 1 次 → `H5_DETAIL_REVIEW_PLUS_OPENS_INPUT=1`；
  3. `fireEvent.change(input, { target: { files: [reviewFile] } })` → 断言 `img[src="blob:3723"]` 预览出现 → `H5_DETAIL_REVIEW_PHOTO_PREVIEW=1`；
  4. 点击该预览图删除 → 断言预览消失 → `H5_DETAIL_REVIEW_PHOTO_REMOVE=1`；
  5. 再次选择照片，点击第 5 颗星、填留言「服务很好」、点击「提交评价」，等待 `POST /api/user/repair-services/:id/review`；断言 body `{rating:5,message:'服务很好',photos:['review_key_1']}` 且 `dialog.alert` 收到「评价成功，感谢反馈」→ `H5_DETAIL_REVIEW_SUBMIT=1`。
- 现有测试文件（`repair-service-detail-3657`、`repair-service-detail-refresh-h5-3697`、`repair-service-detail-refresh-weapp-3697`、`repair-service-complete-photo-3673`）保持不变，R3 纳入回归。

### B4 新增证据 runner `scripts/verify-3723.sh`

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3723`；末行 `verify_lib_finish 3723`（产物只写 `docs/evidence/3723/R*.txt`）；支持 `r1`–`r4` / `all`；重命令（vitest/eslint/build）逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测（缺失 → exit 2）；依赖缺失 → exit 2；不跑全量 `npm run smoke` / `go test`。
- `r1`: vitest 新测试 `-t "#3723 H5 create file picker"`，提取 7 个 `H5_CREATE_*` token + `H5_CREATE_VITEST_EXIT`，产出 `R1-h5-create-picker.txt`；
- `r2`: vitest 新测试 `-t "#3723 H5 detail review picker"`，提取 4 个 `H5_DETAIL_*` token + `H5_DETAIL_VITEST_EXIT`，产出 `R2-h5-review-picker.txt`；
- `r3`: Node 22 ESLint（`RepairServiceCreate.jsx`、`RepairServiceDetail.jsx`、新测试文件，`no-undef=0`）+ 定向 vitest 回归（新测试 + 4 个既有 repair-service 测试，真实 `render`/`fireEvent`）+ fresh `npm run build:h5` + fresh `npm run build:weapp`（先 `rm -rf dist-h5 dist-weapp`）+ wxml 原生 HTML 探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l` 期望 0），产出 `R3-regression-build.txt`；
- `r4`: 静态断言（`grep` / `git show` / `git merge-base origin/develop HEAD` 基线）：fix 后两文件 `onClick={() => .*InputRef.current?.click()}` 命中 2+1，`className="hidden"` 保留 3，`position: 'absolute', inset: 0, opacity: 0` 命中 0；基线文件 `InputRef` 命中 0 且 overlay 命中 3，产出 `R4-static-baseline.txt`。

## 被翻转的既有断言

- 无自动化断言翻转：既有 `repair-service-detail-3657` / `repair-service-detail-refresh-h5-3697` / `repair-service-detail-refresh-weapp-3697` / `repair-service-complete-photo-3673` 保持原样并纳入 R3 回归。
- 文档口径不翻转：`docs/spec/ui/ui.md` §3.25 与 `docs/cases/repair-service.md` 仅描述字段与上限（照片 ≤6、视频 ≤1、评价照片 ≤6），本单不改业务语义，不修改文档。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5 创建页照片 `＋` 点击无任何响应，无法打开文件选择 | 顾客在 H5 `prewx` 创建维修服务单，点击照片区 `＋` | H5 分支 `<View>` 无 `onClick`/ref，内嵌 `<input className="hidden">`（`display:none`）即使内联 absolute/inset/opacity 也覆盖不了 `display:none`，不参与命中测试 | 既有 page-smoke 无 `RepairServiceCreate` 渲染测试；H5 构建通过不等于控件可点 | 同页视频 `＋`、详情页评价 `＋` | 外层 `View` 加 `onClick={() => photoInputRef.current?.click()}`，input 加 ref（复用同仓 `ImageUploader`/`RepairScan` 先例） | R1 用 `render(` + `fireEvent` 断言点击 `＋` 触发 `input.click`（旧代码 0 次必红）；R4 基线 `InputRef`=0、修后 trigger=2 | R1 点击→input.click 断言 + R4 静态红绿基线 |
| H5 创建页 `＋ 选择试奏视频` 点击无响应 | 顾客在 H5 创建页点击视频选择区 | 同上：`<View>` 无 `onClick`，`<input className="hidden">` 被 `display:none` 移出命中测试 | 无 H5 视频选择交互测试 | 其他共享页 H5-only 文件 input | 外层 `View` 加 `onClick={() => videoInputRef.current?.click()}`，input 加 ref | R1 断言视频 `input.click` 触发且选文件后 `<video>` 预览；R4 修后 trigger 命中、overlay=0 | R1 视频选择 + 提交载荷断言 |
| H5 详情页评价区 `＋` 添加照片点击无响应（同类遗漏） | 顾客在 H5 详情页已结算服务单评价区点击 `＋` | 评价 H5 分支 `<View>` 无 `onClick`/ref + `<input className="hidden">` | 既有详情测试 3657/3697 只覆盖支付/刷新，无评价文件选择 | 同仓任何 `<View><input className="hidden" .../></View>` 无触发 | `<View onClick={() => reviewPhotoInputRef.current?.click()}>` + input ref | R2 断言点击 `＋` 触发 `input.click`；R4 `DETAIL_TRIGGER_HITS=1` | R2 render 断言 + R4 静态基线 |
| 选完照片/视频后无预览或不可删除 | 修复只加 click 未保留 change 逻辑 | 若替换 `<input>` 时丢失 `onChange` 或 `e.target.value=''` 导致同文件不能重选 | 只断言 input.click 被调用会漏掉 change/预览/删除链路 | 其他图片选择入口 | 保留既有 `onChange={addPhotosH5}` / `addVideoH5` 与评价 change；仅加 ref/onClick | R1 选 2 张→2/6、删除→1/6、选视频→`<video>`；R2 预览出现→点击删除消失→重选 | R1/R2 端到端交互断言 |
| 超过 6 张照片未截断或视频无法随表单提交 | 一次多选 7 张 / 同时选照片与视频后提交 | 若新 click 触发走错状态更新或提交漏 `video` 字段 | 无提交载荷断言 | 同页其他上传/提交表单 | 保持 `slice(0, MAX_PHOTOS)` 与提交体 `{description, photos, video, technician_id}` 不变 | R1 `H5_CREATE_PHOTO_MAX6=1` 且提交 body 断言 `photos=['photo_key_1']`/`video='video_key_1'` | R1 提交载荷逐字段断言 |
| 修复破坏 weapp 分支（把 H5 `<input>` 渲染到小程序端） | 在共享 `.jsx` 误把 H5 input 放到 `env.isMiniProgram` 分支外 | 违反 AGENTS weapp 可达路径禁用原生 HTML 交互控件规则 | 仅 H5 测试无法发现 weapp 产物异常 | 所有共享 `.jsx` 页面 | 只改 H5 分支（`env.isMiniProgram ? ... : ...` 的 else 侧），weapp 分支保持 `Taro.chooseImage/chooseMedia` | R3 fresh `build:weapp` + wxml 原生 HTML 探针 `WEAPP_RAW_HTML_COUNT=0` + 既有 weapp 测试回归 | R3 构建探针 + 回归套件 |
| 修复引入 `no-undef` 或破坏既有详情页行为 | 新增 `useRef` 忘记 import、ref 命名冲突 | 编辑遗漏 | 未跑 ESLint / 既有回归 | 修改的两页 | import `useRef`，新增 ref 与既有 state 不冲突 | R3 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、定向 vitest 全绿 | R3 ESLint + 定向回归 |
| 旧实现被静态断言误判为通过 | R4 只 grep 修复后文件，不校验基线红样 | 缺少红绿对照，探针可能永远 PASS | 静态断言无法证明修复前失败 | 全部 bug 计划 | R4 同时取 `git merge-base origin/develop HEAD` 基线断言 `BASELINE_TRIGGER_HITS=0` 与 `BASELINE_OVERLAY_HITS=3` | R4 修后 `CREATE_TRIGGER_HITS=2`/`DETAIL_TRIGGER_HITS=1`/`POSTFIX_OVERLAY_HITS=0` 与基线值同时断言 | R4 红绿基线静态守卫 |

## 2. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 创建页照片/视频 `＋` 可点击打开文件选择、多选/6 张上限/删除/视频预览/提交载荷（`render(` + `fireEvent`） | `frontend-mobile/src/pages/RepairServiceCreate.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx` | `bash scripts/verify-3723.sh r1`（MemoryRouter `/repair-service-create?technician_id=tech-3723`，H5 分支） | 点击照片 `＋`/视频 `＋ 选择试奏视频`；选 2 张/7 张照片；删除 1 张；选视频；填描述提交；旧实现点击无反应负例 | mobile H5（jsdom shim `render(` + `fireEvent`） | 点击 `＋` 触发对应 `input.click`；多选 2 张→照片（2/6），删除→（1/6）；7 张截断为（6/6）；选视频出现 `<video>`；提交 body 含 `photos:['photo_key_1']`、`video:'video_key_1'`、`description:'琴键失灵'`、`technician_id:'tech-3723'` | `bash scripts/verify-3723.sh r1` → `docs/evidence/3723/R1-h5-create-picker.txt` |
| R2 H5 详情页评价区 `＋` 可点击打开文件选择、预览/删除照片并随评价提交（`render(` + `fireEvent`） | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx` | `bash scripts/verify-3723.sh r2`（MemoryRouter `/repair-service-detail?order_id=repair-3723-detail`，假设 `closed` + `settled` + `review=null`） | 点击评价 `＋`；选照片预览；点击预览删除；重选并点 5 星+留言提交；旧实现点击无反应负例 | mobile H5（jsdom shim `render(` + `fireEvent`） | 点击 `＋` 触发 `input.click`；预览 `img[src="blob:3723"]` 出现→点击后消失；提交 body `{rating:5,message:'服务很好',photos:['review_key_1']}` 且 alert「评价成功，感谢反馈」 | `bash scripts/verify-3723.sh r2` → `docs/evidence/3723/R2-h5-review-picker.txt` |
| R3 变更源/测试 ESLint + 新增与既有 repair-service render 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针（`render`/`fireEvent` 回归） | `frontend-mobile/src/pages/RepairServiceCreate.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx`、`scripts/verify-3723.sh` | `bash scripts/verify-3723.sh r3`（Node 22 ESLint + 定向 vitest `render`/`fireEvent` + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；定向回归新测试 + `repair-service-detail-3657` + `repair-service-detail-refresh-h5-3697` + `repair-service-detail-refresh-weapp-3697` + `repair-service-complete-photo-3673` | H5 + weapp 构建与移动端回归 | ESLint exit 0 且 `no-undef=0`；定向 vitest exit 0；双端 fresh 构建 exit 0；wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3723.sh r3` → `docs/evidence/3723/R3-regression-build.txt` |
| R4 源码静态结构断言（fix 后 ref 触发命中、hidden 保留、surface overlay 清零；基线红样 ref 命中 0、overlay 3）（`evidence_type: static`，Owner 豁免见 D5） | `frontend-mobile/src/pages/RepairServiceCreate.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`scripts/verify-3723.sh` | `bash scripts/verify-3723.sh r4`（`grep` / `git show` / `git merge-base` 静态断言） | fix commit 后工作树 + `origin/develop` merge-base 基线文件 | 源码（静态） | `CREATE_TRIGGER_HITS=2`、`DETAIL_TRIGGER_HITS=1`、`HIDDEN_INPUTS_KEPT=3`、`POSTFIX_OVERLAY_HITS=0`、`BASELINE_TRIGGER_HITS=0`、`BASELINE_OVERLAY_HITS=3` | `bash scripts/verify-3723.sh r4` → `docs/evidence/3723/R4-static-baseline.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 断言 H5 创建页照片/视频控件点击、多选上限、删除、预览与提交载荷 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 断言 H5 详情页评价区照片控件点击、预览删除与评价提交载荷 |
| R3 | command | ESLint + 定向 vitest（含 `render`/`fireEvent` 回归）+ fresh H5/weapp 构建 + wxml 探针 |
| R4 | static | 源码静态结构断言 + 基线红样（Owner 豁免：UI static exemption，见 Decision Lock D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `MemoryRouter` 初始 `/repair-service-create?technician_id=tech-3723`；默认 token；fetch 桩 `/common/repair-technicians/tech-3723`→`{technician_id:'tech-3723',name:'张师傅'}`、`/upload` 顺序返回 `photo_key_1`/`video_key_1`、`POST /api/user/repair-services`→`{id:'rs-3723',repair_code:'RS3723'}`；文件 `f1`/`f2` 及 7 文件、`clip.mp4`；描述 `琴键失灵`；间距 `URL.createObjectURL`→`blob:3723` | `bash scripts/verify-3723.sh r1`（vitest `repair-service-filepicker-3723.test.jsx -t "#3723 H5 create file picker"`） | `docs/evidence/3723/R1-h5-create-picker.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_CREATE_PHOTO_PLUS_OPENS_INPUT=1` `H5_CREATE_PHOTO_MULTI_SELECT=1` `H5_CREATE_PHOTO_MAX6=1` `H5_CREATE_PHOTO_REMOVE=1` `H5_CREATE_VIDEO_PLUS_OPENS_INPUT=1` `H5_CREATE_VIDEO_SELECTED=1` `H5_CREATE_SUBMIT_PAYLOAD=1` `H5_CREATE_VITEST_EXIT=0` | 点击照片 `＋` 未触发 `input.click`（旧 `<View>` 无 onClick/ref）→ `H5_CREATE_PHOTO_PLUS_OPENS_INPUT=0`；多选后计数不为 2/6/1/6 → 对应 token 0；7 张未截断为 6 → `H5_CREATE_PHOTO_MAX6=0`；视频点击未触发或未渲染 `<video>` → 对应 token 0；提交 body 缺 `video` 或 `photos` 不匹配 → `H5_CREATE_SUBMIT_PAYLOAD=0`；vitest 失败 → `H5_CREATE_VITEST_EXIT!=0` |
| R2 | `MemoryRouter` `/repair-service-detail?order_id=repair-3723-detail`；`customerToken()`；fetch 桩 GET 返回 `repair.status=closed` + `timeline=[{record_type:'settled'}]` + `review=null`、`/upload`→`review_key_1`、`POST /api/user/repair-services/:id/review`→success；`dialog.alert` spy；文件 `review.jpg`；5 星；留言 `服务很好`；`URL.createObjectURL`→`blob:3723` | `bash scripts/verify-3723.sh r2`（vitest `repair-service-filepicker-3723.test.jsx -t "#3723 H5 detail review picker"`） | `docs/evidence/3723/R2-h5-review-picker.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_DETAIL_REVIEW_PLUS_OPENS_INPUT=1` `H5_DETAIL_REVIEW_PHOTO_PREVIEW=1` `H5_DETAIL_REVIEW_PHOTO_REMOVE=1` `H5_DETAIL_REVIEW_SUBMIT=1` `H5_DETAIL_VITEST_EXIT=0` | 点击评价 `＋` 未触发 `input.click` → `H5_DETAIL_REVIEW_PLUS_OPENS_INPUT=0`；选照片无预览 → `H5_DETAIL_REVIEW_PHOTO_PREVIEW=0`；点击预览未删除 → `H5_DETAIL_REVIEW_PHOTO_REMOVE=0`；提交 body 非 `{rating:5,message:'服务很好',photos:['review_key_1']}` 或 alert 文案不符 → `H5_DETAIL_REVIEW_SUBMIT=0`；vitest 失败 → `H5_DETAIL_VITEST_EXIT!=0` |
| R3 | fix commit 后干净工作树；Node 22；`frontend-mobile` 依赖；变更文件 ESLint；定向 vitest（新测试 + 4 个既有 repair-service 测试）；fresh `dist-h5`/`dist-weapp` 与 wxml 探针 | `bash scripts/verify-3723.sh r3`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3723/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/vitest/构建失败 → 对应 token 非 0；ESLint `no-undef>0` → `MOBILE_ESLINT_UNDEF>0`；wxml 命中原生 HTML 标签 → `WEAPP_RAW_HTML_COUNT>0`；行级跑全量套件 → 由 P20 拒绝 |
| R4 | fix 后 `RepairServiceCreate.jsx`、`RepairServiceDetail.jsx`；`git merge-base origin/develop HEAD` 基线同两文件 | `bash scripts/verify-3723.sh r4`（`grep` / `git show` / `git merge-base` 静态断言） | `docs/evidence/3723/R4-static-baseline.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CREATE_TRIGGER_HITS=2` `DETAIL_TRIGGER_HITS=1` `HIDDEN_INPUTS_KEPT=3` `POSTFIX_OVERLAY_HITS=0` `BASELINE_TRIGGER_HITS=0` `BASELINE_OVERLAY_HITS=3` | 修复后触发命中不足 2/1 → 对应 token 非期望；仍残留 absolute overlay → `POSTFIX_OVERLAY_HITS>0`；hidden 类丢失 → `HIDDEN_INPUTS_KEPT!=3`；基线出现 InputRef 触发 → `BASELINE_TRIGGER_HITS>0`；基线 overlay 不为 3（红样失效）→ `BASELINE_OVERLAY_HITS!=3` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3723`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{H5_CREATE_PHOTO_PLUS_OPENS_INPUT, H5_CREATE_PHOTO_MULTI_SELECT, H5_CREATE_PHOTO_MAX6, H5_CREATE_PHOTO_REMOVE, H5_CREATE_VIDEO_PLUS_OPENS_INPUT, H5_CREATE_VIDEO_SELECTED, H5_CREATE_SUBMIT_PAYLOAD, H5_CREATE_VITEST_EXIT}`；R2 `{H5_DETAIL_REVIEW_PLUS_OPENS_INPUT, H5_DETAIL_REVIEW_PHOTO_PREVIEW, H5_DETAIL_REVIEW_PHOTO_REMOVE, H5_DETAIL_REVIEW_SUBMIT, H5_DETAIL_VITEST_EXIT}`；R3 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R4 `{CREATE_TRIGGER_HITS, DETAIL_TRIGGER_HITS, HIDDEN_INPUTS_KEPT, POSTFIX_OVERLAY_HITS, BASELINE_TRIGGER_HITS, BASELINE_OVERLAY_HITS}`。
- language：用户面文案逐字「照片（0/6）」「＋」「＋ 选择试奏视频」「提交维修服务单」「评价本次维修服务」「提交评价」「评价成功，感谢反馈」「请先登录后再提交维修服务单」不触发（已登录）。
- derived values：标志位为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`POSTFIX_OVERLAY_HITS=0`、`BASELINE_TRIGGER_HITS=0`、`BASELINE_OVERLAY_HITS=3`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3723` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3723.sh r1` | `docs/evidence/3723/R1-h5-create-picker.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_CREATE_PHOTO_PLUS_OPENS_INPUT=1` `H5_CREATE_PHOTO_MULTI_SELECT=1` `H5_CREATE_PHOTO_MAX6=1` `H5_CREATE_PHOTO_REMOVE=1` `H5_CREATE_VIDEO_PLUS_OPENS_INPUT=1` `H5_CREATE_VIDEO_SELECTED=1` `H5_CREATE_SUBMIT_PAYLOAD=1` `H5_CREATE_VITEST_EXIT=0` | 8 个 token 取上述值 | 点击 `＋` 未触发 input.click / 计数/上限/预览/提交载荷不匹配 / vitest 失败 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3723.sh r2` | `docs/evidence/3723/R2-h5-review-picker.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_DETAIL_REVIEW_PLUS_OPENS_INPUT=1` `H5_DETAIL_REVIEW_PHOTO_PREVIEW=1` `H5_DETAIL_REVIEW_PHOTO_REMOVE=1` `H5_DETAIL_REVIEW_SUBMIT=1` `H5_DETAIL_VITEST_EXIT=0` | 5 个 token 取上述值 | 点击评价 `＋` 未触发 input.click / 预览删除失效 / 评价提交载荷不符 / vitest 失败 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3723.sh r3` | `docs/evidence/3723/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 6 个 token 取上述值 | ESLint/no-undef/vitest/双端构建失败或 wxml 含原生 HTML 交互媒体标签 → 对应 token 非 0 | dev |
| R4 | `bash scripts/verify-3723.sh r4` | `docs/evidence/3723/R4-static-baseline.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CREATE_TRIGGER_HITS=2` `DETAIL_TRIGGER_HITS=1` `HIDDEN_INPUTS_KEPT=3` `POSTFIX_OVERLAY_HITS=0` `BASELINE_TRIGGER_HITS=0` `BASELINE_OVERLAY_HITS=3` | 6 个 token 取上述值 | 修后 ref 触发缺失/hidden 丢失/overlay 残留/基线红样失效 → 对应 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3723/R1-h5-create-picker.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3723/R2-h5-review-picker.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3723/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3723/R4-static-baseline.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  1. 任务范围：Issue #3723 正文「H5（prewx）创建维修服务单照片/视频 `＋` 点击无响应」+「同类遗漏 RepairServiceDetail 评价区 H5 添加照片」。
  2. 现有实现：`frontend-mobile/src/pages/RepairServiceCreate.jsx:84-88,100-113,229-240,256-267`；`frontend-mobile/src/pages/RepairServiceDetail.jsx:112-115,450-466,954-975`。
  3. 两端挂载：H5 `App-H5.jsx:317-319`；weapp `pages-weapp/repair-service-create/index.tsx:2`、`pages-weapp/repair-service-detail/index.tsx:2` 共享 import。
  4. 同仓可用先例：`ImageUploader.jsx:50-56,89-112`（ref + `onClick` + hidden input）、`RepairScan.jsx:155-162`、`ReceivingRepairScan.jsx:210-217`；`<label>` 包裹先例见 `ReceiveConfirm.jsx:224-232` 等。
  5. API 权威：`POST /api/upload`（`backend/main.go:759`）、`POST /api/user/repair-services`（`backend/main.go:854`）、`POST /api/user/repair-services/:id/review`（`backend/main.go:863`），本单均不改。
  6. 核心文档：`docs/spec/ui/ui.md` §3.25（`:3644,3668-3669`）、`docs/cases/repair-service.md:53-54,203`（照片 ≤6、视频可选 ≤1 段、评价照片 ≤6）——与任务无冲突，无需 Core Update。
  7. 回归基线：`frontend-mobile/vitest.config.js`（jsdom + aliases）、`frontend-mobile/scripts/page-smoke/setup.js`、`mock-platform.js`、`taro-stub.js`；`scripts/verify-lib.sh` / `scripts/contract-tokens.sh` 证据契约。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/upload` | `backend/main.go:759`；`RepairServiceCreate.jsx:126`、`RepairServiceDetail.jsx:440` 既有调用 | 既有上传端点（不改） |
| `POST /api/user/repair-services` | `backend/main.go:854`；`RepairServiceCreate.jsx:140` 既有调用 | 既有创建维修服务单端点（不改） |
| `POST /api/user/repair-services/:id/review` | `backend/main.go:863`；`RepairServiceDetail.jsx:456` 既有调用 | 既有评价端点（不改） |

- **差异核对与损坏输入拒绝**：
  - `git diff --stat HEAD origin/develop -- frontend-mobile/src/pages/RepairServiceCreate.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx` 为空（两页在 `main` HEAD 与 `origin/develop@31db6c676` 一致）；若开工时文件与本文事实不符 → `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 回 Architect，不擅自覆盖。
  - R4 断言基线 `BASELINE_OVERLAY_HITS=3` 且 `BASELINE_TRIGGER_HITS=0`；若基线不符则红样失效判 FAIL。
  - R1/R2 必须真正渲染页面并点击 `＋`/检查 `input.click` 被调用、change 后状态变化与提交载荷；找不到控件或点击无反应 → token 失配判 FAIL，不得以“无元素即通过”。
  - R3 不得复用旧 `dist-h5`/`dist-weapp`，先删除再 fresh build；Node 22 缺失/依赖缺失 → exit 2（不得跳过）。
- **工具预检与盲区**：
  1. Vitest + jsdom + `@tarojs/components`→`src/taro-shim.js` + `@tarojs/taro`→`taro-stub.js`：验证真实 React 渲染、事件与提交；**盲区**：jsdom 不真正打开系统文件选择器，只验证控件触发 `input.click()` 与 `change` 链路；浏览器原生文件对话框由 H5 真机/人工验收补充，R4 源码结构断言补足触发机制；weapp 端由 R3 fresh `build:weapp` + wxml 原生 HTML 探针 + 既有 weapp 页面测试回归，不主张真机观感。
  2. `URL.createObjectURL` 在 jsdom 未实现，测试显式 stub 为 `blob:3723` 以断言预览元素；`dialog.alert` 在详情提交后为 async，测试 spy 返回 `Promise.resolve()` 避免悬挂。
  3. `select-checks.sh` 结果已在头部逐项登记（无未知标签；cap dropped 模块执行内联最小步骤）。
  4. 重命令（vitest / eslint / build）由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 单条持锁执行；`/analyze` 未运行任何重命令。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 修复方式沿用同仓可用先例：H5 分支外层 Taro `View` 增加 `onClick={() => <ref>.current?.click()}`，`<input type="file">` 加对应 `ref` 并保留 `className="hidden"`，移除无效 absolute/inset/opacity 死样式 | Architect（依据 F1–F5 与 AGENTS 跨端规则） | 已锁定：不用原生 `<label>` 替换共享控件（保持与 ImageUploader/RepairScan 一致的 Taro 组件结构）；不改 weapp 分支 | 若 `input.click()` 在目标 H5 浏览器不可用 → 另立 Follow-up 改为 label 包裹，但先在本单用现有先例达成 |
| D2 范围仅两页 H5 分支 + 对应测试/runner/证据：`RepairServiceCreate.jsx` 照片与视频、`RepairServiceDetail.jsx` 评价照片 | Architect | 已锁定：Out of Scope 明列其他页面同类 `<View>+hidden input` 模式不扩张 | 若发现同页第三处阻断缺陷 → 记录并另立 Follow-up，不在本单加补丁 |
| D3 不改后端、DB、API、weapp 分支、共享 ImageUploader、页面布局/文案/上传与提交语义 | Architect | 已锁定：R3 回归既有点击/构建/weapp 探针全部保持 | 无 |
| D4 核心文档无需更新：`docs/spec/ui/ui.md` / `docs/cases/repair-service.md` 仅约束字段与上限，与任务无冲突 | Architect | 已锁定：不修改核心文档 | 若扫描发现口径冲突 → 回 Architect 补 `## Core Update`，本计划暂不实施 |
| D5 R4 为源码结构静态断言（`evidence_type: static`），Owner 豁免（UI static exemption）；R1/R2 用真实 `render(` + `fireEvent` 承担交互可达性验证 | Architect / Owner（静态豁免仅限 R4） | 已锁定：R1/R2 为 render 行；R4 仅断言源码结构与基线红样 | 若 R1/R2 无法渲染真实入口 → 不得以静态替代，判红 |
| D6 不翻转既有断言：4 个既有 repair-service 测试保持原样并纳入 R3 回归；不修改既有测试文件 | Architect | 已锁定：R3 回归须全绿 | 若回归失败先核对是否本单引入，不修改既有断言 |
| D7 标签与检查模块：`Tags: bug, code:js, ui` 均在 selector 索引内；无 `WARN:CHECK_UNKNOWN_TAG`；`WARN:CHECK_CAP` dropped 模块按内联最小步骤处理并在头部登记；已读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility` | Architect | 已登记 | 无 |

## Out of Scope

- 不改后端（`backend/` 无 diff）、不改数据库/migration、不新增或修改 API 端点（`POST /api/upload`、`POST /api/user/repair-services`、`POST /api/user/repair-services/:id/review` 保持既有行为）；不改 PC 前端。
- 不改小程序（weapp）分支的 `Taro.chooseImage` / `Taro.chooseMedia` 逻辑与路由薄壳 `pages-weapp/repair-service-create/index.tsx` / `pages-weapp/repair-service-detail/index.tsx`。
- 不改 `RepairServiceCreate.jsx` / `RepairServiceDetail.jsx` 的请求/上传/提交/预览布局/文案语义，不改共享 `ImageUploader`。
- 不改其他页面/组件中既有 `<View>+hidden input` 或 `<label>` 文件选择模式（如 `RepairRecordPanel`、`TransitReceive` 等）；若需收敛另立 Issue，不在本单扩张。
- 不修改 `docs/cases/h5-weapp-differences.md`（本单为向既有跨端规则收敛的缺陷修复，不新增可接受平台差异）。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；`/analyze` 阶段未运行任何重命令）。
- 不含真机系统文件选择对话框/Safari/微信内置浏览器观感验证与小程序上传发布（部署侧/人工验收由后续流程执行）。

### Workload

- Size: S
- Basis: 2 个共享产品源文件（仅 H5 分支小改）+ 1 个新增 page-smoke 测试 + 1 个证据 runner + 4 条证据行；无后端/迁移/API/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/RepairServiceCreate.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-filepicker-3723.test.jsx`
- `scripts/verify-3723.sh`

证据产物：

- `docs/evidence/3723/plan.md`
- `docs/evidence/3723/R1-h5-create-picker.txt`
- `docs/evidence/3723/R2-h5-review-picker.txt`
- `docs/evidence/3723/R3-regression-build.txt`
- `docs/evidence/3723/R4-static-baseline.txt`
- `docs/evidence/3723/evidence.json`
- `docs/evidence/3723/pre-ready-3723.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

