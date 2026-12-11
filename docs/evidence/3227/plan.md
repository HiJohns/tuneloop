## Accepted Plan (Rev 1)

Issue: #3227 — [Task] Refactor technician list layout with archived prototype
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,frontend,ui" --files "frontend-mobile/src/pages/TechList.jsx,frontend-mobile/src/utils/content.js,docs/spec/ui/ui.md,docs/page_design/techlist/technician-list.html" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-ui-interaction-check` / `i18n-scan`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG frontend` / `WARN:CHECK_UNKNOWN_TAG ui`：三个标签不在 `prompts/checks/index.tsv`，按 **D9** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：selector 的 5 个上限丢弃了 `presentation-contract.md` / `render-smoke-check.md` / `ux-walkthrough.md` / `core-doc-check.md` 等；按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：AGENTS.md `## Core Documents` 覆盖面见 `## Core Update`，本单只改 `docs/spec/ui/ui.md`，其余核心文档不涉及）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/title/label/locale/export 共享契约变更，无新增多 section）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改 API/模型/`.rpt`，后端零 diff）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无替代型迁移，不触碰 `database/migrations/`）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表/执行链路变更，结果正确性不依赖数据回放）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。
> - **正文修正（元数据，非产品面）**：Issue 正文 `## Out of Scope` 内的接口引用写作裸路径 `/common/repair-technicians`（缺 `/api` 前缀），`scripts/api-endpoint-check.sh --check` 判 `BAD_PREFIX`（该行未带 `/api`）；与 `backend/main.go:775` 的注册（`userOptionalAuth.GET("/common/repair-technicians", ...)`，group `/api`）对齐后改为完整路径 `GET /api/common/repair-technicians`。同批补入机器可读的 `## Core Update` 小节（内容与既有 `## 文档改造（纳入本单）` 一致），供步骤 4 的核心文档一致性扫描识别。

## 现状核对（只读）

| 对象 | 现状 | 位置 |
|---|---|---|
| 列表项容器 | 整卡 `onClick` → `nav('/tech-detail?technician_id=')`（**本单要求改为整卡不可点**） | `frontend-mobile/src/pages/TechList.jsx:97-104`（`onClick` 在 :99） |
| 头像 | 64px 圆（半径 32），`avatar_thumb || avatar`，占位为 `#F4F4F5` 底 + `#A1A1AA`「师」20px | `TechList.jsx:105-111`（`:106`、`:108-110`） |
| 姓名 | 15px bold，颜色 `#18181B` | `TechList.jsx:113` |
| 专长摘要 | `exp.slice(0, 2)` 拼 `craft years 年`，单行 12px `#71717A` | `TechList.jsx:93`（`:114` 渲染） |
| 简介摘要 | `htmlToPlainText(t.bio)` + `numberOfLines={1}`，11px `#A1A1AA` | `TechList.jsx:94`（`:116` 渲染） |
| 右侧箭头 | `›` 18px `#D4D4D8`（**本单移除**，整卡不再可点） | `TechList.jsx:119` |
| 角色门控 | `isStaffRole()` → `nav('/my-repairs')` 并 `return null`（**本单不得改动**） | `TechList.jsx:34-35`、`:44` |
| 页面框架 | 头部「维修 + 我的维修」（`#915F38`）、`ScrollView`、`BottomNav`/`BottomNavWeapp`（**本单不得改动**） | `TechList.jsx:46-84`、`:126-131` |
| 双端壳 | H5 薄壳 `export { default } from '../TechList'`；weapp 壳 `PageShell` + `useIdentityGuard`，`index.config.ts` 标题「维修」 | `frontend-mobile/src/pages/tech-list/index.tsx`、`frontend-mobile/src/pages-weapp/tech-list/index.tsx`、`frontend-mobile/src/pages-weapp/tech-list/index.config.ts` |
| 路由 | `/tech-list`（H5 `App-H5.jsx:318`）、weapp `navigation.js:19-20` 已注册 `tech-detail`/`tech-list` → **无新增路由** | `frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/platform/navigation.js` |
| 截断 helper | `summarizePlainText` **不存在**（`git grep -n summarizePlainText` → 无命中）；`htmlToPlainText` 在 `utils/content.js` 末尾导出 | `frontend-mobile/src/utils/content.js:56-68` |
| 既有测试 | `frontend-mobile/scripts/page-smoke/` 内无 `TechList`/`tech-list` 用例（`git grep -ln` → 无命中）→ **无既有断言需要翻转** | `frontend-mobile/scripts/page-smoke/` |
| 设计规范 | §3.25 首屏条目仍写「照片 64px 语义 + `experience` 前 2 条 + 点项 → 详情」；同节另一条写「`TechList` 列表摘要用 `htmlToPlainText(bio)`」 | `docs/spec/ui/ui.md:3328`、`docs/spec/ui/ui.md:3336` |
| 设计资产目录 | `docs/page_design/` 现有 5 个历史原型（`cart.psx`、`checkout.jsx`、`home.jsx`、`instrument.jsx`、`profile.jsx`）+ `页面效果/`；**无 `techlist/` 子目录** | `git ls-files docs/page_design` |
| 归档运行时引用 | `git grep -n page_design -- frontend-mobile backend` → 无命中（历史原型同样零引用） | 同上 |
| 后端接口 | `GET /api/common/repair-technicians`（列表）、`GET /api/common/repair-technicians/active-session-count`（角标）→ 本单**零后端 diff** | `backend/main.go:775`、`:778` |
| ESLint 口径 | `no-undef: error`；`i18n/no-hardcoded-ui-string: warn`；`ignores` 含 `**/*.test.jsx`（新增测试文件不参与 lint） | `frontend-mobile/eslint.config.mjs:68-89` |

## 变更设计（实现前锁定）

### D1 页面结构（仅替换列表项，卡片外层与状态分支不动）

`TechList.jsx` 的 `techs.map(...)` 内部整体替换为「白底圆角卡片（纵向 flex）」：上层 140px 定高两栏（左：108px 头像 + 姓名；右：3 行 craft 槽位 + 简介），下层通栏按钮「维修师详情」。

- 卡片：`{ display:'flex', flexDirection:'column', gap:16, backgroundColor:'#FFFFFF', borderRadius:12, padding:16, marginBottom:10 }`，**无 `onClick`**（整卡不可点）。
- 上层两栏：`{ display:'flex', gap:16, height:140 }` —— `height` 定高是「右栏数据不撑高卡片」的唯一保证（左列标准高 `108 + 10 + 22 = 140`）。
- 左列：`{ width:116, flex:'0 0 116px', display:'flex', flexDirection:'column', alignItems:'center', gap:10 }`。
- 右列：`{ flex:1, minWidth:0, display:'flex', flexDirection:'column', overflow:'hidden' }`。
- `loading` / `techs.length === 0` 两个既有分支、头部、`ScrollView`、`BottomNav` 一律保持原样。

### D2 头像 / 姓名

- 有图：`<Image src={photoSrc(avatar)} mode="aspectFill" style={{ width:108, height:108, borderRadius:54 }} />`（`avatar = t.avatar_thumb || t.avatar` 语义不变，#2049）。
- 无图占位：`<View style={{ width:108, height:108, borderRadius:54, backgroundColor:'#F4F4F5', border:'1px solid #D4D4D8', display:'flex', alignItems:'center', justifyContent:'center' }}><Text style={{ fontSize:36, fontWeight:'bold', color:'#915F38' }}>师</Text></View>` —— 底色/描边沿用页面既有色值（`#F4F4F5` 占位底、`#D4D4D8` 描边、`#915F38` 主色），占位字符语义仍为「师」。
- 姓名：`{ fontSize:17, fontWeight:'bold', color:'#18181B', textAlign:'center', lineHeight:'22px', maxWidth:116, wordBreak:'break-all' }`，`{t.name || '维修师'}` 回退不变。

### D3 craft 固定 3 行槽位（数据缺失不塌陷）

```js
const TECH_CRAFT_SLOTS = 3
const exp = parseExperience(t.experience).slice(0, TECH_CRAFT_SLOTS)
const craftLines = Array.from({ length: TECH_CRAFT_SLOTS }, (_, i) =>
  exp[i] ? `${exp[i].craft} ${exp[i].years} 年` : ''
)
```

- **满槽**：`<Text style={{ height:20, lineHeight:'20px', fontSize:12, color:'#71717A', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis' }}>{line}</Text>`
- **空槽**：`<View style={{ height:20 }} />`（**只占高、无内容**）。原型用 `visibility:hidden` 保留行高；weapp 对 `visibility` 支持不一致，改用「定高空容器」达成同一效果（原型仅作视觉参考，见 D8）。
- 满 3 条以上（本单夹具 4 条）只显示前 3 条 → `slice(0, 3)`。
- 文案格式 `${craft} ${years} 年` **沿用现有实现**，不新增/不删除字段逻辑（`years` 缺失时的表现与现状一致，属既有行为，见 Out of Scope）。

### D4 简介：按句截断 4 行（新增 `utils/content.js` helper）

右栏简介：`<Text style={{ marginTop:4, maxHeight:72, fontSize:11, lineHeight:'18px', color:'#A1A1AA', overflow:'hidden', display:'-webkit-box', WebkitLineClamp:4, WebkitBoxOrient:'vertical' }}>{bioText}</Text>`，`bioText = summarizePlainText(t.bio, TECH_BIO_MAX_CHARS)`。

- `TECH_BIO_MAX_CHARS = 56`（**页面内常量**）：右栏宽 ≈ `375 - 16×2(列表) - 16×2(卡片) - 116 - 16 = 179px`，11px 中文 ≈ 16 字/行 → 4 行 ≈ 64 字；取 56 留边，避免「按句截断后的文本被 CSS 再次半句裁切」。
- 行高一律 px 字符串（`lineHeight:'18px'` / `'20px'` / `'22px'`），**禁止** `lineHeight: <数字>`（倍数陷阱，AGENTS.md）。
- `maxHeight:72` = 4 × 18px；`-webkit-line-clamp:4` 为视觉兜底（更窄机型下的最后防线，原型场景 C 明确允许）。卡片总高由 D1 的 `height:140` 决定，简介长短不改变卡片高度。
- 文本截断写法沿用仓库既有 `Messages.jsx:154`（`overflow:hidden` + `display:-webkit-box` + `WebkitLineClamp` + `WebkitBoxOrient`），不引入 line-clamp 依赖。

`frontend-mobile/src/utils/content.js` 新增唯一导出（复用既有 `htmlToPlainText`，禁止页面内复制实现）：

```js
// #3227 列表摘要：富文本 → 纯文本，再按「句末标点」截断到 <= maxChars 的最后一个完整句子；
// 无句末标点则退词边界，最后才硬截断；任何裁剪都以 '…' 收尾。
export const summarizePlainText = (html, maxChars = 56) => {
  const plain = htmlToPlainText(html)
  if (!plain) return ''
  if (!Number.isFinite(maxChars) || maxChars <= 0) return plain   // fail-open：不静默截成空串
  if (plain.length <= maxChars) return plain
  const head = plain.slice(0, maxChars)
  const floor = Math.ceil(maxChars / 2)
  const SENTENCE_ENDS = '。！？；!?;'
  let cut = -1
  for (let i = head.length - 1; i >= 0; i -= 1) {
    if (SENTENCE_ENDS.includes(head[i])) { cut = i; break }
  }
  if (cut >= floor) return `${plain.slice(0, cut + 1)}…`
  const sp = head.lastIndexOf(' ')
  if (sp >= floor) return `${plain.slice(0, sp).trimEnd()}…`
  const isWord = (c) => /[A-Za-z0-9]/.test(c || '')
  let end = maxChars
  while (end > 1 && isWord(plain[end - 1]) && isWord(plain[end])) end -= 1
  if (end <= 1 && isWord(plain[0])) end = maxChars
  return `${plain.slice(0, end)}…`
}
```

不变量（测试逐条断言）：输出长度 ≤ `maxChars + 1`；非截断路径与入参纯文本相等；截断路径必以 `…` 结尾；句末截断路径去掉 `…` 后必以句末标点结尾；不产生半个拉丁词。

### D5 底部通栏按钮（唯一可点入口）

```jsx
<Button
  onClick={() => nav(`/tech-detail?technician_id=${t.technician_id}`)}
  style={{ width:'100%', margin:0, padding:0, height:48, lineHeight:'48px', borderRadius:12,
           border:'none', outline:'none', backgroundColor:'#915F38',
           display:'flex', alignItems:'center', justifyContent:'center' }}
><Text style={{ color:'#FFFFFF', fontSize:16, fontWeight:'bold', letterSpacing:'0.5px' }}>维修师详情</Text></Button>
```

- weapp 的 Taro `Button` 自带原生默认样式：**必须**显式 `margin:0` + 定高 `height:48` + `lineHeight:'48px'`（AGENTS.md「weapp 按钮高度/样式陷阱」；范式同 `Checkout.jsx:833`）。
- 导航继续走页面现有 `nav()` 封装（H5 → `navigate`；weapp → `toWeappRoute`，`navigation.js:19` 已有映射），**不得**裸 `navigate('/tech-detail')`。
- 移除 `›` 箭头（`:119`），整卡不再有 `onClick`。

### D6 `docs/spec/ui/ui.md` §3.25 口径同步

- `:3328` 首屏条目改写为：每张卡片 = 左侧 108px 圆形头像 + 姓名；右栏 = 3 行 craft 固定槽位 + 简介（纯文本按句截断，最多 4 行）；底部通栏「维修师详情」→ `/tech-detail?technician_id=…`；**整卡不可点击**；`#3227` 标注。
- 新增 `#3227 维修师列表卡片布局` 说明块（9 条与 Issue 规格表一一对应），并写明「**无新增路由，路由沿用既有**（`/tech-list` → `/tech-detail?technician_id=`）」。
- `:3336` 「`TechList` 列表摘要用 `htmlToPlainText(bio)`」改为「`summarizePlainText(bio, …)`（按句截断，helper 在 `utils/content.js`）」。
- 链路核对结论：`ui.md:1309`（顾客 → 维修师列表 → 维修师详情 → 创建维修服务单）与 `:3322`（角色门控）与新交互**不矛盾**，不改；`:3337`（占位「师」/`avatar_thumb` 优先级）继续成立，不改。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §3.25 `#2051 首屏与下单路径` 首条（:3328）写「照片 + 姓名 + 简介摘要 + `experience` 前 2 条；点项 → 详情」；同节 :3336 写「`TechList` 列表摘要用 `htmlToPlainText(bio)`」 | :3328 改写为新布局（108px 头像 + 3 行 craft 固定槽位 + 按句截断 4 行 + 底部通栏「维修师详情」+ 整卡不可点）；新增 `#3227` 规格块与「无新增路由」声明；:3336 摘要 helper 改为 `summarizePlainText` | `docs/spec/ui/ui.md` 是 AGENTS.md `## Core Documents` 内的核心文档，Issue「目标」第 2 条与「文档改造（纳入本单）」明确要求同步，避免规范与实现漂移 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 列表卡片布局与摘要截断契约：整卡不可点、底部通栏按钮跳详情、3 行 craft 固定槽位、108px 头像、简介 4 行上限、`summarizePlainText` 按句截断 | `frontend-mobile/src/pages/TechList.jsx`、`frontend-mobile/src/utils/content.js`、`frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx` | `bash scripts/verify-3227.sh r1`（内部 `vitest run scripts/page-smoke/tech-list-3227.test.jsx`，jsdom `render(` + `fireEvent`） | 修后工作树；夹具 3 张卡片（avatar/无 avatar、experience 2/1/4 条、多句/单句超长 bio） | H5（jsdom）+ 纯函数 | 卡片 3 张；点卡片主体不跳转、点按钮跳到 `/tech-detail?technician_id=tech-1`；每卡恰 3 个 craft 槽（高度 20px），filled 分别为 2/1/3；头像 108px；简介 `-webkit-line-clamp: 4` + `max-height:72px`；无 `›`；helper 6 类断言全绿 | `bash scripts/verify-3227.sh r1 > docs/evidence/3227/R1-layout-contract.txt` |
| R2 H5 构建通过 | `scripts/verify-3227.sh`、`frontend-mobile/src/pages/TechList.jsx` | `bash scripts/verify-3227.sh r2`（内部 `npm run build:h5`，Node 22） | 修后工作树 | H5 | `npm run build:h5` exit 0 | `bash scripts/verify-3227.sh r2 > docs/evidence/3227/R2-h5-build.txt` |
| R3 全量前端冒烟回归通过（含新增 R1 用例） | `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx`、`scripts/verify-3227.sh` | `bash scripts/verify-3227.sh r3`（内部 `npm run smoke`） | 修后工作树 | H5（jsdom 全量） | `npm run smoke` exit 0，且无失败用例 | `bash scripts/verify-3227.sh r3 > docs/evidence/3227/R3-h5-smoke.txt` |
| R4 weapp 构建通过且产物无原生 HTML 交互标签 | `frontend-mobile/src/pages/TechList.jsx`、`scripts/verify-3227.sh` | `bash scripts/verify-3227.sh r4`（内部 `npm run build:weapp` + wxml 探针） | 修后工作树 | weapp | 构建 exit 0；`grep -rlE '<(div\|span\|img\|button\|input\|textarea\|p\|select\|a)\b' dist-weapp --include='*.wxml'`（排除 `base.wxml`）命中 0；`pages-weapp/tech-list/index.wxml` 含「维修师详情」 | `bash scripts/verify-3227.sh r4 > docs/evidence/3227/R4-weapp-probe.txt` |
| R5 改动源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages/TechList.jsx`、`frontend-mobile/src/utils/content.js` | `bash scripts/verify-3227.sh r5`（内部 `npx eslint` 两文件） | 修后工作树 | H5 + weapp 共用源 | `ESLINT_EXIT=0` 且 `no-undef` 命中 0 | `bash scripts/verify-3227.sh r5 > docs/evidence/3227/R5-eslint.txt` |
| R6 复用硬约束：全内联 style、未粘贴原型 CSS/类名、无新增 npm 包、helper 唯一落点 `utils/content.js`、复用既有模块 | `frontend-mobile/src/pages/TechList.jsx`、`frontend-mobile/src/utils/content.js`、`scripts/verify-3227.sh` | `bash scripts/verify-3227.sh r6` | 修后工作树 | H5 + weapp 共用源 | `className=` 0 处；原型特征串（`-webkit-tap-highlight`、`--brand`、`cursor:`、`<style`）0 处；`package.json` 无 diff；`summarizePlainText` 只从 `../utils/content` 导入；`photoSrc`/`isStaffRole`/`toWeappRoute`/`nav()` 复用保持 | `bash scripts/verify-3227.sh r6 > docs/evidence/3227/R6-reuse.txt` |
| R7 `docs/spec/ui/ui.md` §3.25 口径与实现一致（旧「前 2 条 + 点项」表述消失） | `docs/spec/ui/ui.md` | `bash scripts/verify-3227.sh r7` | 修后工作树 | 文档 | 新口径 7 个特征串全在；旧「`experience` 前 2 条」「点项 →」不再命中；`#3227` 与「无新增路由」声明在 | `bash scripts/verify-3227.sh r7 > docs/evidence/3227/R7-docs-ui.txt` |
| R8 原型归档为静态设计资产且未被运行时接入 | `docs/page_design/techlist/technician-list.html` | `bash scripts/verify-3227.sh r8` | 修后工作树 | 文档资产 | 文件存在；首行固定注释齐全；`git grep` 在 `frontend-mobile/`、`backend/` 对该路径 0 命中；无 `/home/` 绝对路径；植入负例可被同一判据捕获 | `bash scripts/verify-3227.sh r8 > docs/evidence/3227/R8-archive.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | `globalThis.fetch` 桩返回 3 位维修师：C1 `{technician_id:'tech-1', name:'张鸿波', avatar_thumb:'/uploads/media/zhang_thumb.jpg', experience:'[{"craft":"提琴制作与维修","years":26},{"craft":"琴弓更换弓毛","years":26}]', bio:'<p>张鸿波，毕业于中央音乐学院提琴制作中心，师承国际提琴制作大师郑荃教授，从事提琴制作、修复与声学调试工作。提琴制作 26 年。</p>'}`；C2 `{id:'tech-2', name:'李敏', avatar_thumb:null, experience:[1 条 钢琴 12 年], bio:'<p>钢琴维修 12 年，熟悉施坦威、雅马哈立式与三角钢琴调律、击弦机整修，可提供琴房长期保养。</p>'}`；C3 `{id:'tech-3', name:'陈志远', experience:[4 条], bio:'<p>小提琴维修 8 年，2 级技工，擅长琴颈校正、指板更换、音柱调整与整体手感调校，并可提供上门维修与长期保养方案以及跨城寄修服务与到店急修加急通道</p>'}`；顾客 token（`customerToken()`）写入 `localStorage` | `render(<MemoryRouter><Routes><Route path="/tech-list" element={<TechList/>}/><Route path="/tech-detail" element={<Probe/>}/></Routes></MemoryRouter>)` + `fireEvent.click`；`summarizePlainText` 直接调用 | `docs/evidence/3227/R1-layout-contract.txt` | 见下方 Assertions R1 | 去掉 `slice(0,3)` → `C3` craft 行数 4；保留整卡 `onClick` → `R1_CARD_CLICK_NAV=1`；恢复 `numberOfLines={1}` / 去掉 clamp → `R1_BIO_CLAMP_4=0`；helper 改成纯按字符硬切 → `R1_SUMMARY_SENTENCE_ONLY=0`；`maxChars<=0` 返回空串 → `R1_SUMMARY_FAILOPEN=0`；渲染抛错 → `R1_RENDER_ERRORS>0` |
| R2 | 修后 fix commit 工作树 + Node `v22.22.3` | `npm run build:h5`（`frontend-mobile/`） | `docs/evidence/3227/R2-h5-build.txt` | 见 Assertions R2 | 构建失败 → `R2_H5_BUILD_EXIT` 非 0；用 Node 16/24 构建 Taro v4 → 已知不兼容，必须用 22 |
| R3 | 修后 fix commit 工作树 + Node `v22.22.3`（全量 `scripts/page-smoke/**/*.test.jsx`，含新增 R1 文件） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3227/R3-h5-smoke.txt` | 见 Assertions R3 | 任一既有用例回归 → `R3_SMOKE_EXIT` 非 0；新增用例被误排除（未进入 vitest include）→ `R3_SMOKE_PASSED_FILES_POSITIVE=0` |
| R4 | 修后 fix commit 工作树 + Node `v22.22.3`；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 探针 | `docs/evidence/3227/R4-weapp-probe.txt` | 见 Assertions R4 | 在 weapp 可达路径引入原生 `div/img/button` → `R4_WEAPP_NATIVE_TAGS` 非 0；页面未进构建 → `R4_WEAPP_TECHLIST_PAGE=0`；按钮文案丢失 → `R4_WEAPP_CTA_TEXT=0` |
| R5 | 修后 fix commit 工作树 | `npx eslint src/pages/TechList.jsx src/utils/content.js` | `docs/evidence/3227/R5-eslint.txt` | 见 Assertions R5 | 漏 import（如 `summarizePlainText`）→ `R5_ESLINT_NO_UNDEF` 非 0 且 `R5_ESLINT_EXIT` 非 0 |
| R6 | 修后 fix commit 工作树；基线 `fix^`（用于 `package.json` 与新增行 diff） | `git diff` / `grep` 静态结构断言（源码结构，非运行期；Owner 口径见 Decision Lock D10） | `docs/evidence/3227/R6-reuse.txt` | 见 Assertions R6 | 粘贴原型 `.card/.cta` 类名或 `-webkit-tap-highlight` → 对应计数非 0；新增 npm 依赖 → `R6_NO_NEW_DEPS=0`；在页面内复制截断实现 → `R6_HELPER_FROM_CONTENT=0` |
| R7 | 修后 fix commit 工作树的 `docs/spec/ui/ui.md` | `grep -F` 特征串（静态结构断言；Owner 口径见 Decision Lock D10） | `docs/evidence/3227/R7-docs-ui.txt` | 见 Assertions R7 | 文档仍写「前 2 条」或「点项 → 详情」→ `R7_OLD_TWO_ENTRIES_GONE=0` / `R7_OLD_TAP_ITEM_GONE=0`；漏写「无新增路由」→ `R7_NO_NEW_ROUTE=0` |
| R8 | `docs/page_design/techlist/technician-list.html` + 植入副本 `$WORK/plant/frontend-mobile/src/pages/__plant.js`（含归档路径字符串） | `git grep` + 首行注释读取（静态结构断言；Owner 口径见 Decision Lock D10） | `docs/evidence/3227/R8-archive.txt` | 见 Assertions R8 | 归档缺失 → `R8_ARCHIVE_EXISTS=0`；首行注释不全 → `R8_ARCHIVE_HEADER_OK=0`；源码引用该路径 → `R8_RUNTIME_REFS` 非 0；判据失效（植入不被捕获）→ `R8_PLANT_NEGATIVE=0`；含本机绝对路径 → `R8_HOME_PATHS` 非 0 |

### Assertions

- **R1**：`R1_RENDER_ERRORS=0`、`R1_CARD_COUNT=3`、`R1_CARD_CLICK_NAV=0`、`R1_CTA_TARGET_OK=1`、`R1_CTA_COUNT_PER_CARD=1`、`R1_CRAFT_SLOTS_CARD1=3`、`R1_CRAFT_SLOTS_CARD2=3`、`R1_CRAFT_SLOTS_CARD3=3`、`R1_CRAFT_FILLED_CARD1=2`、`R1_CRAFT_FILLED_CARD2=1`、`R1_CRAFT_FILLED_CARD3=3`、`R1_AVATAR_IMG_108=1`、`R1_AVATAR_PLACEHOLDER_108=2`、`R1_BIO_CLAMP_4=3`、`R1_BIO_MAX_H_72=3`、`R1_LEGACY_CHEVRON=0`、`R1_SUMMARY_SHORT_PASSTHROUGH=1`、`R1_SUMMARY_SENTENCE_ONLY=1`、`R1_SUMMARY_NO_HALF_SENTENCE=1`、`R1_SUMMARY_NO_TERMINATOR=1`、`R1_SUMMARY_WORD_BOUNDARY=1`、`R1_SUMMARY_HTML_STRIPPED=1`、`R1_SUMMARY_FAILOPEN=1`、`R1_SUMMARY_MAX_LEN=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的卡片**（按钮文案「维修师详情」、craft 行文本、简介文本、头像尺寸），不是源码变量名；「整卡不可点」用 `fireEvent.click(卡片主体)` 后路由**不变**证明，「唯一入口」用 `fireEvent.click(按钮)` 后路由**等于** `/tech-detail?technician_id=tech-1` 证明。
  - 纯函数语义：`summarizePlainText('短简介。', 56)` 原样返回（无 `…`）；多句超长 → 去掉尾部 `…` 后以 `。` 结尾且长度 ≤ 57；单句无标点 → 长度 = 57（56 + `…`）；拉丁长词 → 不以半个单词结尾；HTML 入参 → 输出不含 `<`；`maxChars=0` → 返回全文；全部探针 `length <= maxChars + 1`。
- **R2**：`R2_H5_BUILD_EXIT=0`。
- **R3**：`R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`（vitest 汇总的通过文件数 > 0）、`R3_SMOKE_FAILED_TOKENS=0`（汇总行内 `failed` 计数为 0）。
- **R4**：`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_NATIVE_TAGS=0`、`R4_WEAPP_TECHLIST_PAGE=1`（`dist-weapp/pages-weapp/tech-list/index.js` 存在）、`R4_WEAPP_CTA_TEXT=1`（该页 wxml 含「维修师详情」）。
- **R5**：`R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=2`。
- **R6**：`R6_CLASSNAME_USES=0`、`R6_PROTOTYPE_LEAK=0`、`R6_NO_NEW_DEPS=1`、`R6_HELPER_FROM_CONTENT=1`、`R6_REUSED_MODULES=1`。
- **R7**：`R7_AVATAR_108=1`、`R7_CRAFT_SLOTS_3=1`、`R7_BIO_SENTENCE_CLAMP=1`、`R7_CTA_DETAIL=1`、`R7_CARD_NOT_CLICKABLE=1`、`R7_NO_NEW_ROUTE=1`、`R7_SUMMARY_HELPER=1`、`R7_OLD_TWO_ENTRIES_GONE=1`、`R7_OLD_TAP_ITEM_GONE=1`。
- **R8**：`R8_ARCHIVE_EXISTS=1`、`R8_ARCHIVE_HEADER_OK=1`、`R8_RUNTIME_REFS=0`、`R8_PLANT_NEGATIVE=1`、`R8_HOME_PATHS=0`。
- **provenance**：8 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；`verify_lib_finish` 按本计划合同对账（token 唯一源 = `## Evidence Contract`）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`VALUE_MISMATCH:`、`MISS:`、`EMIT_INVALID:`、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；`docs/evidence/3227/` 内不得出现无 `-run` 的 `go test` 行。
- **静态行的 Owner 口径**：R6/R7/R8 是**源码/文档结构断言**，不是运行期行为证据；运行期行为只由 R1（jsdom render+fireEvent）与 R4（weapp 产物 + 构建）承担，禁止用 R6/R7/R8 替代 R1。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3227/R1-layout-contract.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3227/R2-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3227/R3-h5-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3227/R4-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3227/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3227/R6-reuse.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3227/R7-docs-ui.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3227/R8-archive.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3227.sh r1 > docs/evidence/3227/R1-layout-contract.txt` | `docs/evidence/3227/R1-layout-contract.txt` | exit 0；首行 provenance；jsdom `render(` + `fireEvent` 断言卡片结构/交互 + `summarizePlainText` 纯函数断言；末行 `RESULT: PASS` | `R1_RENDER_ERRORS=0`、`R1_CARD_COUNT=3`、`R1_CARD_CLICK_NAV=0`、`R1_CTA_TARGET_OK=1`、`R1_CRAFT_SLOTS_CARD3=3`、`R1_CRAFT_FILLED_CARD3=3`、`R1_AVATAR_IMG_108=1`、`R1_AVATAR_PLACEHOLDER_108=2`、`R1_BIO_CLAMP_4=3`、`R1_LEGACY_CHEVRON=0`、`R1_SUMMARY_SENTENCE_ONLY=1`、`R1_SUMMARY_NO_TERMINATOR=1`、`R1_SUMMARY_FAILOPEN=1`、`R1_VITEST_EXIT=0` | 保留整卡 `onClick` → `R1_CARD_CLICK_NAV` 变 `1`；`slice(0,3)` 丢失 → `R1_CRAFT_SLOTS_CARD3` 或 `R1_CRAFT_FILLED_CARD3` 偏离 `3`；简介改回单行 → `R1_BIO_CLAMP_4` 变 `0`；helper 改成按字符硬切 → `R1_SUMMARY_SENTENCE_ONLY` 变 `0`；非法 `maxChars` 返回空串 → `R1_SUMMARY_FAILOPEN` 变 `0` | dev |
| R2 | `bash scripts/verify-3227.sh r2 > docs/evidence/3227/R2-h5-build.txt` | `docs/evidence/3227/R2-h5-build.txt` | exit 0；首行 provenance；`npm run build:h5` 退出码进 token；末行 `RESULT: PASS` | `R2_H5_BUILD_EXIT=0` | 构建失败 → `R2_H5_BUILD_EXIT` 非 `0`；用 Node 24 构建 Taro v4 → 失败（须 Node 22） | dev |
| R3 | `bash scripts/verify-3227.sh r3 > docs/evidence/3227/R3-h5-smoke.txt` | `docs/evidence/3227/R3-h5-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总行通过文件数、失败标记计数；末行 `RESULT: PASS` | `R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0` | 任一用例回归 → `R3_SMOKE_EXIT` 非 `0`；新增用例未被 include 收录 → `R3_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现失败标记 → `R3_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R4 | `bash scripts/verify-3227.sh r4 > docs/evidence/3227/R4-weapp-probe.txt` | `docs/evidence/3227/R4-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + wxml 原生标签探针命中数 + 页面/按钮产物存在；末行 `RESULT: PASS` | `R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_NATIVE_TAGS=0`、`R4_WEAPP_TECHLIST_PAGE=1`、`R4_WEAPP_CTA_TEXT=1` | 引入原生 `div/img/button` 到 weapp 可达路径 → `R4_WEAPP_NATIVE_TAGS` 非 `0`；页面未进构建 → `R4_WEAPP_TECHLIST_PAGE` 变 `0`；按钮文案未产出 → `R4_WEAPP_CTA_TEXT` 变 `0` | dev |
| R5 | `bash scripts/verify-3227.sh r5 > docs/evidence/3227/R5-eslint.txt` | `docs/evidence/3227/R5-eslint.txt` | exit 0；首行 provenance；两个改动源文件的 ESLint 退出码与 `no-undef` 命中数；末行 `RESULT: PASS` | `R5_ESLINT_EXIT=0`、`R5_ESLINT_NO_UNDEF=0`、`R5_ESLINT_FILES=2` | 漏 import → `R5_ESLINT_NO_UNDEF` 非 `0` 且 `R5_ESLINT_EXIT` 非 `0`；只 lint 一个文件 → `R5_ESLINT_FILES` 变 `1` | dev |
| R6 | `bash scripts/verify-3227.sh r6 > docs/evidence/3227/R6-reuse.txt` | `docs/evidence/3227/R6-reuse.txt` | exit 0；首行 provenance；`className=` 计数、原型特征串计数、`package.json` diff 行数、helper 导入来源、复用模块命中；末行 `RESULT: PASS` | `R6_CLASSNAME_USES=0`、`R6_PROTOTYPE_LEAK=0`、`R6_NO_NEW_DEPS=1`、`R6_HELPER_FROM_CONTENT=1`、`R6_REUSED_MODULES=1` | 粘贴原型类名/`-webkit-tap-highlight` → `R6_PROTOTYPE_LEAK` 非 `0` 或 `R6_CLASSNAME_USES` 非 `0`；加依赖 → `R6_NO_NEW_DEPS` 变 `0`；页面内自写截断 → `R6_HELPER_FROM_CONTENT` 变 `0`；改用裸 `navigate(` 或去掉 `photoSrc` → `R6_REUSED_MODULES` 变 `0` | dev |
| R7 | `bash scripts/verify-3227.sh r7 > docs/evidence/3227/R7-docs-ui.txt` | `docs/evidence/3227/R7-docs-ui.txt` | exit 0；首行 provenance；新口径特征串命中、旧口径特征串零命中；末行 `RESULT: PASS` | `R7_AVATAR_108=1`、`R7_CRAFT_SLOTS_3=1`、`R7_BIO_SENTENCE_CLAMP=1`、`R7_CTA_DETAIL=1`、`R7_CARD_NOT_CLICKABLE=1`、`R7_NO_NEW_ROUTE=1`、`R7_SUMMARY_HELPER=1`、`R7_OLD_TWO_ENTRIES_GONE=1`、`R7_OLD_TAP_ITEM_GONE=1` | 文档仍写「`experience` 前 2 条」→ `R7_OLD_TWO_ENTRIES_GONE` 变 `0`；仍写「点项 →」→ `R7_OLD_TAP_ITEM_GONE` 变 `0`；漏「无新增路由」→ `R7_NO_NEW_ROUTE` 变 `0`；摘要 helper 未改 → `R7_SUMMARY_HELPER` 变 `0` | dev |
| R8 | `bash scripts/verify-3227.sh r8 > docs/evidence/3227/R8-archive.txt` | `docs/evidence/3227/R8-archive.txt` | exit 0；首行 provenance；归档存在/首行注释/运行时引用计数/植入负例命中/本机路径计数；末行 `RESULT: PASS` | `R8_ARCHIVE_EXISTS=1`、`R8_ARCHIVE_HEADER_OK=1`、`R8_RUNTIME_REFS=0`、`R8_PLANT_NEGATIVE=1`、`R8_HOME_PATHS=0` | 归档缺失 → `R8_ARCHIVE_EXISTS` 变 `0`；首行注释残缺 → `R8_ARCHIVE_HEADER_OK` 变 `0`；源码 import/引用该路径 → `R8_RUNTIME_REFS` 非 `0`；判据失效 → `R8_PLANT_NEGATIVE` 变 `0`；含 `/home/` → `R8_HOME_PATHS` 非 `0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 列表项现状 | `frontend-mobile/src/pages/TechList.jsx:91-122` | `exp.slice(0, 2)`（:93）、`htmlToPlainText(t.bio)`（:94）、整卡 `onClick`（:99）、头像 64px（:106、:108）、姓名 15px（:113）、`numberOfLines={1}`（:116）、`›`（:119） |
| 角色门控与框架 | `TechList.jsx:33-44`、`:46-84`、`:126-131` | `isStaffRole()` → `nav('/my-repairs')` + `return null`；头部/`ScrollView`/`BottomNav` 不属本单变更点 |
| 路由注册 | `frontend-mobile/src/App-H5.jsx:318`；`frontend-mobile/src/platform/navigation.js:19-20` | `/tech-list`、`/tech-detail` 均已注册 → 本单**零路由新增** |
| 接口 | `backend/main.go:775`、`:778` | `GET /api/common/repair-technicians`、`GET /api/common/repair-technicians/active-session-count`（`bash scripts/api-endpoint-check.sh --check` → `OK=2 UNKNOWN=0`） |
| 既有 helper | `frontend-mobile/src/utils/content.js:56-68` | `htmlToPlainText` 已导出；`summarizePlainText` 不存在（`git grep` 零命中） |
| 现有测试面 | `frontend-mobile/scripts/page-smoke/`（63 个 `*.test.jsx` 由 `vitest include: scripts/page-smoke/**/*.test.jsx` 收录） | 无 `TechList`/`tech-list` 用例 → 无需翻转既有断言；新增用例自动纳入 `npm run smoke` |
| 设计规范 | `docs/spec/ui/ui.md:3328`、`:3336`、`:1309`、`:3322`、`:3337` | :3328 旧表述「前 2 条 + 点项 → 详情」；:3336 旧表述「`TechList` 列表摘要用 `htmlToPlainText(bio)`」；:1309/:3322/:3337 与本单不矛盾（不改） |
| 设计资产目录 | `git ls-files docs/page_design` | 5 个历史原型 + `页面效果/`；`techlist/` 子目录不存在（新建）；`git grep page_design -- frontend-mobile backend` 零命中 |
| ESLint 口径 | `frontend-mobile/eslint.config.mjs:68-89` | `no-undef: error`；`i18n/no-hardcoded-ui-string: warn`；`ignores` 含 `**/*.test.jsx` |
| Node 版本 | `~/.nvm/versions/node/v22.22.3` | Taro v4 在 Node 24 下 `module is not defined in ES module scope`（AGENTS.md）→ 构建必须 Node 22 |

**差异核对与损坏输入拒绝**

- Issue 正文的接口引用是裸路径 `/common/repair-technicians`（缺 `/api` 前缀），与 `backend/main.go:775` 真实注册不一致 → 本轮已按注册修正正文（改为完整路径 `GET /api/common/repair-technicians`），否则 `accept` 会被 `E_ENDPOINT_UNKNOWN`/`BAD_PREFIX` 拒绝。
- 原型 HTML 是**视觉参考**，与实现存在允许的偏离（D3 的空槽用定高空 `View` 代替 `visibility:hidden`；页首/tabBar 属原型框架示意，不入实现）：以 `docs/spec/ui/ui.md` + 规格表为准，禁止整段粘贴。
- 夹具必须同时覆盖「多句超长」「单句无标点」「0/1/2/4 条 experience」四种形态；只有单一形态 → 判据失去区分力（R1 negative 已锁）。
- jsdom 能力预检（避免用不可断言的属性）：`-webkit-line-clamp`、`display:-webkit-box`、`max-height` 在 jsdom 上可写入并可回读；`webkitBoxOrient` 会被丢弃 → R1 只断言前三者，不断言 box-orient。

**工具预检（light 边界）**

- 本轮只用 `gh issue view` / `git grep` / `git show` / `grep` / `sed` / `ls` / `bash scripts/api-endpoint-check.sh --check` 等只读命令；未运行 `npm`、`go`、`make`、全量 pre-ready，未创建 worktree。
- `/work` 的重命令（`build:h5` / `smoke` / `build:weapp` / `eslint` / 定向 `vitest`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `export PATH=~/.nvm/versions/node/v22.22.3/bin:$PATH`。
- 盲区：jsdom 不做布局计算，「108px」「4 行」只能证明**样式契约**与文本截断语义，不证明像素位置；weapp 真机视觉需人工/后续 Ops 确认（不在本单矩阵内，见 Out of Scope）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 只改列表项：头部 / `ScrollView` / 空态 / 加载态 / `BottomNav` / 角色门控零改动 | Architect | Issue「本单是改造单：不新增页面、不新增路由、不改 tabBar、不改后端接口」 | 已锁定：越界改动 → R6/R7 判红 |
| **D2** craft 槽位 = **固定 3 行**，显示 `experience` 前 **3** 条（`slice(0,3)`），第 4 条起不显示 | Architect | Issue 规格表 #4「无论数据条数多少都占位 3 行」+ 原型注释「experience 2 条 → 第 3 行留空」；`ui.md:3328` 现写「前 2 条」→ 本单同步改为前 3 条（**口径翻转，已登记**，无既有测试断言 2 条） | 若 Owner 要求仍只显示 2 条：R1 的 `R1_CRAFT_FILLED_CARD3` 期望值需由 Architect 改为 2，Developer 不得自行改 |
| **D3** 空槽实现 = 定高 `20px` 的空 `View`（不用原型 `visibility:hidden`） | Architect | 原型仅作视觉参考；weapp 对 `visibility` 支持不一致，定高空容器在三端等价且不依赖伪类 | 已锁定：R1 用「每卡 3 个 `height:20px` 槽」断言 |
| **D4** 简介上限 = `maxHeight:72` + `-webkit-line-clamp:4`（4×18px），**不**固定 `height` | Architect | 规格表 #5「最多 4 行」；卡片高度由 D1 的 `height:140` 决定，简介长短不改变卡片高度 | 若要求像素等同原型（固定 `height:72`）：只影响 R1 的 `R1_BIO_MAX_H_72` 断言写法，需 Architect 改期望 |
| **D5** 按句截断口径 = `summarizePlainText(html, maxChars=56)`，页面常量 `TECH_BIO_MAX_CHARS=56` | Architect | 右栏 ≈179px / 11px ≈ 16 字/行 × 4 行 ≈ 64 字，取 56 留边；算法（句末标点 ≥ maxChars/2 → 空白词边界 ≥ maxChars/2 → 拉丁词回退 → 硬截断 + `…`）与 6 条不变量已写入 D4 | 未锁定 → R1 的 helper 断言不可判定；阻塞实现 |
| **D6** `maxChars` 非法（≤0 / 非有限数）**fail-open 返回全文** | Architect | 截断 helper 不得把可见文本静默变成空串（用户可见信息丢失） | 已锁定：`R1_SUMMARY_FAILOPEN=1` |
| **D7** 文档只改 `docs/spec/ui/ui.md` §3.25（:3328 改写 + 新增 `#3227` 块 + :3336 helper 口径）；`:1309`/`:3322`/`:3337` 经核对不矛盾，不改 | Architect | Issue「文档改造（纳入本单）」；`## Core Update` 列明 | 若发现新矛盾 → 回 Architect 补行，不得静默扩张 |
| **D8** 原型归档路径 = `docs/page_design/techlist/technician-list.html`（Issue 指定），首行为固定中文注释 | Architect | Issue「原型归档（纳入本单）」；目录既有前例为 `.jsx/.psx` 单文件原型，新子目录由本单引入 | 已锁定：`R8_ARCHIVE_HEADER_OK=1` 校验首行 |
| **D9** `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `ui` | Architect | 三个标签只标注状态/领域，不派生检查模块；selector 已显式告警 | 已登记（本行），不静默忽略 |
| **D10** R6/R7/R8 采用**源码/文档结构断言**（非运行期），仅用于「复用硬约束/文档一致性/归档未被接入」这三类不可运行化的约束；运行期行为由 R1/R4 承担 | Architect | `verification-matrix.md` §9.1 允许 static 行，但不得替代 render 证据；本计划已显式限制其适用范围 | 若审计认定 R6/R7/R8 属 UI 行为证据 → 需 Architect 换成 render 行，Developer 不得改判据 |
| **D11** 不引入 i18n 改造：新增唯一文案「维修师详情」，沿用页面既有中文内联约定（`i18n/no-hardcoded-ui-string` 仅 warn，TechList 及同目录页均为内联中文） | Architect | `i18n-scan` 模块对「用户面语言」的要求是「回复语言可达 + 不泄漏机器名」；本单不新增 locale/语言分支，全仓中文硬编码收敛非本单范围 | 若 Owner 要求本单接入 i18n → 回 Architect 重出计划（Files 扩张） |
| **D12** `years` 缺失时 craft 行文案保持现状（`${craft} ${years} 年`），不新增「年限未知」分支 | Architect | 与现有实现一致，避免夹带行为变更；缺失数据的展示优化另立单 | 记录为发现项（Out of Scope），不加矩阵行 |

## Out of Scope

- **不新增页面 / 路由 / tabBar**：不改 `frontend-mobile/src/app.config.ts`、`App-H5.jsx` 路由表、`platform/navigation.js`；不改 weapp 壳 `pages-weapp/tech-list/index.tsx` 与 `index.config.ts` 标题。
- **不改后端**：沿用 `GET /api/common/repair-technicians`（`backend/main.go:775`）与既有字段，零 `backend/**` diff。
- **不改共享组件**：`BottomNav`、`BottomNavWeapp`、`PageShell`、`RichContent` 不动；不新建共享组件。
- **不做全局样式/设计系统重构**：不新增全局 CSS、不新增 Tailwind plugin、不新增 npm 依赖、不新增 `className`（该页约定全内联 style）。
- **不做 `TechDetail` / `RepairServiceCreate` 等其他维修页的布局联动**；`repair-service-create` 的维修师选择器不在本单范围。
- **i18n 全仓中文硬编码收敛**（D11）不在本单；`i18n/no-hardcoded-ui-string` 维持 warn。
- **`years` 缺失 / `craft` 为空的展示优化**（D12）不在本单。
- **weapp 真机视觉/像素比对**不在本单矩阵；R4 只证明「构建通过 + 产物无原生 HTML 交互标签 + 按钮文案进入产物」。
- **不改任何验收工具/规则**：`scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/api-endpoint-check.sh` 零 diff。

## Files（变更文件清单）

- `frontend-mobile/src/pages/TechList.jsx`
- `frontend-mobile/src/utils/content.js`
- `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx`
- `docs/spec/ui/ui.md`
- `docs/page_design/techlist/technician-list.html`
- `scripts/verify-3227.sh`
- `docs/evidence/3227/plan.md`
- `docs/evidence/3227/evidence.json`
- `docs/evidence/3227/pre-ready-3227.json`
- `docs/evidence/3227/R1-layout-contract.txt`
- `docs/evidence/3227/R2-h5-build.txt`
- `docs/evidence/3227/R3-h5-smoke.txt`
- `docs/evidence/3227/R4-weapp-probe.txt`
- `docs/evidence/3227/R5-eslint.txt`
- `docs/evidence/3227/R6-reuse.txt`
- `docs/evidence/3227/R7-docs-ui.txt`
- `docs/evidence/3227/R8-archive.txt`

### Workload

- Size: L
- Basis: 4 个产品/文档文件（`TechList.jsx`、`utils/content.js`、`docs/spec/ui/ui.md`、归档 HTML）+ 1 个新增 jsdom 用例文件 + 1 个证据 runner；8 条证据行（覆盖 H5 构建、全量 smoke、weapp 构建+探针、ESLint、文档、归档、复用约束）；无 migration / 无 API / 无 DB / 无跨仓依赖；卡片布局为多元素组合改造（非单行改动），不确定性来自 weapp 产物与全量 smoke 的既有状态
- Confidence: medium

## Dependencies

无

*Model: deepseek-flash*

