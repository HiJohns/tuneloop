## Work Summary

### Build & Gate

- evidence: `docs/evidence/3073/evidence.json`
- build: 1.0.82624a099a36
- commit: 82624a099a36ab2c5e93e63a317879b6c79f083f
- dirty: false
- gate: not recorded (docs/evidence/3073/pre-ready-3073.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3073/R1-render-center.txt |
| R2 | PASS | docs/evidence/3073/R2-weapp-artifact.txt |
| R3 | PASS | docs/evidence/3073/R3-docs.txt |
| R4 | PASS | docs/evidence/3073/R4-cart-regression.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 主文案只留 `items-center`（不给 `display`/`width`/`textAlign`）→ `CART_EMPTY_TITLE_BLOCK` / `CART_EMPTY_TITLE_CENTER` 变 0；容器去掉 `boxSizing` → `CART_EMPTY_BOX_SIZING` 变 0；链接删 `inline-block` 或删 `border-b` → `CART_EMPTY_LINK_UNDERLINE` 变 0；包一层容器后丢 `onClick` → `CART_EMPTY_GO_SHOP_NAV` 变 0；空态条件放宽 → `CART_EMPTY_HIDDEN_WHEN_NONEMPTY` 变 0；旧形态被误判为居中 → `CART_EMPTY_NAIVE_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0; observed: 红绿实证（真实执行）：把 `frontend-mobile/src/pages/Cart.jsx` 临时还原为修前形态（保留 testid，去掉 `boxSizing` / 主文案块级三件套 / 行动链接外层容器）后重跑同一用例文件 → 3 failed | 2 passed，`CART_EMPTY_BOX_SIZING`、`CART_EMPTY_TITLE_BLOCK`、`CART_EMPTY_TITLE_CENTER`、`CART_EMPTY_ACTION_CENTER`、`CART_EMPTY_LINK_UNDERLINE`、`CART_EMPTY_GO_SHOP_NAV` 六个 token 全部缺席（按 0 计），仅两个负例 token 仍为 1（红线日志留在 tmp/red-green-old-form.log，属本地复核物，不作为证据）。还原修复版后 10 个 token 全为期望值。
- R2: PASS; negative: `build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；样式未进产物（例如写成 `#ifdef` 分支）→ 对应 `PRODUCT_*` 变 0；探针窗内旧形态也可命中 → `PROBE_SELFTEST_OLD_FORM` 变 0（探针不可证伪）；新增原生 `div`/`span` 等标签 → `NATIVE_HTML_TAGS` 大于 0；新增任意禁区类（`space-y` / `w-1/2` / `text-[10px]` / `hover:` / `bg-zinc-50/80` 等）→ `FORBIDDEN_CLASS_ADDED` 大于 0; observed: 红绿实证（真实执行）：构建产物探针在修复前后有明确差分——修前形态窗口 `OLD_FORM_EMPTY_TITLE_BLOCK=0`、`OLD_FORM_EMPTY_BOX_SIZING=0`，而修后产物 `PRODUCT_EMPTY_TITLE_BLOCK=1`、`PRODUCT_EMPTY_TITLE_CENTER=1`、`PRODUCT_EMPTY_ACTION_CENTER=1`、`PRODUCT_EMPTY_BOX_SIZING=1`；`PROBE_SELFTEST_OLD_FORM=1` 证明该探针对旧形态判红，不是恒真断言。另：本 runner 在修复前（旧产物）实际跑过一次，产物 token 为 0——即「删除 boxSizing / 块级居中即判红」。
- R3: PASS; negative: ui.md §2.7 未加空态条目 → `UI_CART_EMPTY_SPEC` 变 0；未写块级/doc 级居中口径（`display:block` + `textAlign:center`）→ `UI_CART_EMPTY_CENTER` 变 0；未写 H5/weapp 同源或未写 `boxSizing` → `UI_CART_EMPTY_PARITY` 变 0; observed: 红绿实证（真实执行，同一 runner）：本条目首次写入时用「空购物车视觉规范（#3073」作为单一 needle，因为文档里该词被 **加粗** 拆开（`- **空购物车视觉规范**（#3073，…`），runner 实测 `UI_CART_EMPTY_SPEC=0` / `DOCS_EXIT=1`（对真实文档判红）→ 改为「空购物车视觉规范」+「（#3073」双 needle 后为 1；同理删除居中条款或删除同源/border-box 表述时 `UI_CART_EMPTY_CENTER` / `UI_CART_EMPTY_PARITY` 会归 0。
- R4: PASS; negative: 任一带内用例失败 → `CART_REGRESSION_EXIT` 非 0；改了既有 4 个用例之一 → `CART_REGRESSION_UNCHANGED` 变 0；删掉某个用例文件 → `CART_REGRESSION_FILES` 小于 4; observed: 红绿实证（真实执行）：本 runner 的 `CART_REGRESSION_FILES` 起初按仓库根相对路径判定，实测 `0`（对真实路径判红）→ 改为 `frontend-mobile/<test>` 后为 4；若改动任一既有用例文件，`CART_REGRESSION_UNCHANGED` 会归 0（diff 命中即判红）。

### Matrix n/n

- R1 空态三元素显式居中契约 + 点击行为 + 两处负例（jsdom 真实 render( + fireEvent） — PASS (docs/evidence/3073/R1-render-center.txt)
- R2 weapp 构建产物探针：三处显式样式存活、旧形态消失、原生标签 0、新增禁区类 0（探针自证伪） — PASS (docs/evidence/3073/R2-weapp-artifact.txt)
- R3 规格口径：空态居中契约（块级、border-box、链接 inline-block 保下划线、文案与点击不变） — PASS (docs/evidence/3073/R3-docs.txt)
- R4 既有 cart 冒烟回归：4 个用例全绿且文件未被改动 — PASS (docs/evidence/3073/R4-cart-regression.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.82624a099a36
- commit: 82624a099a36ab2c5e93e63a317879b6c79f083f
- dirty: false
- plan_sha256: 655039177f217bcceb4b0b17e062d22dce198912e6bd1f9f9dced54a8a0fd4de
- head: ce59458955b1eebe9bd92d1d865e96404670ff50

### Conclusion

_Model: add 3-5 lines of conclusion / risk / open items here._

### Conclusion

- 结论：#3073 的修法是把「居中」从**平台默认**改成**显式契约**——空态容器 `boxSizing: border-box`（weapp 无 Tailwind preflight，`w-full` + `px-6` 按 content-box 会溢出 48px、整块右移 24px），主文案改为块级盒（`display:block` + `width:100%` + `textAlign:center`，不再只依赖 `items-center`），行动链接包一层满宽居中块、链接自身 `inline-block` 让下划线仍贴合文字；文案（`购物车还是空的` / `去逛逛`）、图标结构、`handleGoHome` 点击行为逐字/逐行为不变。
- 证据：R1 = jsdom 真实 `render(` + `fireEvent`（空态正向 7 token + 非空车负例 + 旧形态自证伪 + `useLocation` 路由探针）；R2 = `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp` 的 cart 页面编译产物锚点窗口探针（三处样式存活 + 旧形态自证伪 + 原生标签 0 + 新增禁区类 0）；R3 = `docs/spec/ui/ui.md` §2.7 规格口径；R4 = 既有 4 个 cart 冒烟用例回归（26 passed）且文件未被本单改动。红绿实证见 `### G0 Golden Acceptance` 的 observed 段（还原修前形态 → 3 failed、6 个正向 token 归 0；runner 的 R3/R4 判定也曾对真实输入判红后修正）。
- 文档：`docs/spec/ui/ui.md` §2.7 新增「空购物车视觉规范（#3073）」（Core Update，与代码同一提交）；`docs/cases/h5-weapp-differences.md` 未新增条目——本单方向是**消除**两端差异（同一 jsx 源 + 同一显式契约），不是登记新的可接受差异（Out of Scope）。
- 风险 / 未决：真机像素观感不在本单证据面内（jsdom 不做布局）——本单入口 `去逛逛` 不新增控件，点击行为由 R1 的 `fireEvent` 断言；weapp 真机回执按 Decision Lock D10 走**在跑中的** weapp 真机核心测试计划 Issue，本单不新开跟踪 Issue。全量 `go test ./...` / `npm run smoke` 由 Gate-Board #2450 波次承担（D6）。
- 计划内一处口径落细（非扩面）：B3 的 `style` 除 `display:'inline-block'` 外同时写入 `borderBottomWidth/Style/Color`（与保留的 `border-b border-blue-600` 同值同色）——因为 R1-2 要求从渲染元素读到 `borderBottomStyle=solid`，而 jsdom 不解析 Tailwind 类；视觉零变化，`className` 逐字保留。
- checks（selector 输出登记）：`WARN:CHECK_UNKNOWN_TAG status:wip / size:M / frontend / mobile / weapp`（GitHub 分类/自定义标签，不映射任何检查模块）；`WARN:CHECK_CAP` 丢弃的可选模块：contract-check / external-api-check / import-removal / reachability / silent-error-check / test-and-audit-card / diag-feasibility / fn-contract-check / e2e-replay-assertion / replay-equivalence / core-doc-check / core-update-audit / design-doc-coverage / migration-audit / frontend-ui-interaction-check / i18n-scan / presentation-contract / render-smoke-check / rich-content-check / ux-walkthrough / multi-node-collaboration；实际读取并写入 `checks_applied`：light-heavy / verification-matrix / plan-completeness / frontend-diag / api-path-check。

*Model: DeepSeek V4.1 Flash 1017*
