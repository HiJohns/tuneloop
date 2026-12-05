## Accepted Plan — #3008 `docs/spec/ui/ui.md` 两个 `### 3.30` 收敛：人员节改 `§3.31` 并回位第八章之前（Rev 2）

Tags: doc

> **Rev 2 增量（响应 `root_cause: plan_gap` escalation，仅补 `### Files`，实现口径零变更）**
>
> 1. **唯一缺口**：Rev 1 的 `### Files（变更文件清单）` 漏登记两个 **pre-ready 证据包元数据文件**（非实现文件）——`docs/evidence/3008/work-summary.md`、`docs/evidence/3008/changed-files.txt`。它们是 `pre-ready-check.sh --summary-file/--changed-files` 的必需输入且随证据入库，因此必然出现在 `git diff --name-only <base>^..HEAD` 中，触发 **P6 Scope isolation**（`changed files not declared in the plan`）。
> 2. **修法**：仅在本节 `### Files` 追加上述两行；矩阵 R1–R8、Evidence Contract、G0、Decision Lock、Out of Scope、Workload 全部沿用 Rev 1，不新增验收行、不改任何期望值/负例。
> 3. **禁止的绕过**：不得用 `--allow-file` 绕过 P6，也不得把这两份文件从 `changed-files.txt` 中剔除制造「全在计划内」的假象（它们确实被本单提交改动）。
> 4. **P4 WARN**（`no --affected-cmd supplied`）属本单 doc/comment-only 形态（无受影响包可跑），非计划缺口，不因此扩范围。

> **Architect 裁定摘要（develop @ `f409c58e9`，PR #3010 合并 #2998 之后）**
>
> 1. **缺陷成立**：`docs/spec/ui/ui.md` 现存两个 `### 3.30`——`### 3.30 PC 顾客域下单身份门控（#2964 / #2998）`（L3954）与 `### 3.30 人员创建/邀请与重置入口（#2448，#2934 落地）`（L4000，位于 `## 八、` L3971 之后）。全文件编号唯一性实测：`grep -oE '^#{2,4} [0-9]+(\.[0-9]+)* ' | sort | uniq -d` 的唯一输出就是 `### 3.30` —— 本次收敛后全文次级编号全局唯一。
> 2. **编号归属（D1）**：门控节**保留** `### 3.30`（`scripts/verify-2998.sh:173` 的 r4 断言逐字锚定 `^### 3\.30 PC 顾客域下单身份门控`，改名会让该行永久失效）；人员节改为 `### 3.31`。
> 3. **物理位置（D2）**：人员节整块上移到 `## 八、` **之前**（紧随 §3.30）。历史错位可证：章八由 #2334（`b15232591`，2026-11-17）引入，人员节由 #2448（`64a6d2cf6`，2026-11-21）**在文件末尾追加**，越过了当时已在 EOF 之前的章八。备选 `### 8.5` 被否：章八主题是「微信支付分与三档押金」，人员创建/邀请入口挂在该章语义错误。
> 4. **引用同步（D3）**：活引用 6 处（`docs/spec/ui/ui.md` ×2、Go 注释 ×2、JSX 注释 ×2）+ 脚本锚点 1 处（`scripts/verify-2934.sh:386`）。`scripts/verify-2998.sh:9`/`:173` 指向门控节，**不动**。`docs/evidence/{2934,2939,2958,2998}/plan.md` 内的 `§3.30` 属已冻结的历史证据，**不改**。
> 5. **零运行时逻辑**：本单只改 1 份规格文档的编号与位置 + 5 处注释/锚点。JSX 仅 `//` 注释改动 → 静态结构断言 + UI static exemption（Owner 豁免，沿用 #2674 D9 / #2703 D6 / #2733 D6 先例）。

### Workload

- Size: S
- Basis: 5 个源/文档文件（`docs/spec/ui/ui.md` 17 行整块搬移 + 1 行标题重编号 + 2 处入站引用；2 个 Go 注释行；2 个 JSX 注释行；1 个验证脚本注释 + 1 个分片锚点字符串），零运行时分支变更；8 条证据行，全部静态命令或单包编译/lint
- Confidence: high

### 0. 现状判定（逐条，实测为据）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `docs/spec/ui/ui.md:3954` | `### 3.30 PC 顾客域下单身份门控（#2964 / #2998）`（#2998 新增） | 保留 `### 3.30`（D1） |
| 2 | `docs/spec/ui/ui.md:4000` | `### 3.30 人员创建/邀请与重置入口（#2448，#2934 落地）`，位于 `## 八、`（L3971）之后、文件末尾（L4000–4017） | 改 `### 3.31` 并上移（D2） |
| 3 | `docs/spec/ui/ui.md:2696`、`:2700` | 两处「见 §3.30」指向人员节；按文档顺序首个命中的 `### 3.30` 是门控节 → 读者落到无关章节 | 改指 §3.31 |
| 4 | `backend/handlers/user_role_2934.go:29` | 注释「docs/spec/ui/ui.md §3.30 的 403 文案逐字一致」 | 改 §3.31 |
| 5 | `backend/handlers/create_user_2934_test.go:29` | 注释「与 ui.md §3.30 的 403 文案逐字一致」 | 改 §3.31 |
| 6 | `frontend-pc/src/components/SiteMemberApplyModal.jsx:10`、`:22` | 注释「ui.md §3.30 同口径」「与 ui.md §3.30 一致」 | 改 §3.31 |
| 7 | `scripts/verify-2934.sh:385-386` | 注释 `# §3.30：申请弹窗字段…`；锚点 `section = ui.split('### 3.30', 1)` | 改 §3.31（注释 + 锚点字符串） |
| 8 | `scripts/verify-2998.sh:9`、`:173` | 注释「ui.md §3.30 门控口径」；r4 断言 `grep -q '^### 3\.30 PC 顾客域下单身份门控'` | **不动**（门控节编号保持 3.30） |
| 9 | `scripts/verify-2934.sh:330-395` r5 token | 在 develop 上实测：锚点切片（当前首命中 = 门控节 → 章八 → 人员节，直到 EOF）→ `UI_APPLY_MODAL_FIELDS=1`、`UI_40311_GUIDANCE_HONEST=0`；把锚点换成人员节切片后仍为 `1` / `0` | token 集合与取值不变（D4） |
| 10 | `docs/evidence/{2934,2939,2958,2998}/plan.md` | 含 `§3.30` 引用（人员节语义） | 冻结历史证据，不改（D3） |
| 11 | `docs/en/spec/` | 不存在（`ui.md` 无英文镜像） | 无双语同步义务 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：`origin/develop`（`f409c58e9`）的 `docs/spec/ui/ui.md`；以下事实全部由命令复算，不引用 Issue 正文结论：
  1. `grep -cE '^### 3\.30' docs/spec/ui/ui.md` → **2**（修前）；
  2. `grep -oE '^#{2,4} [0-9]+(\.[0-9]+)* ' docs/spec/ui/ui.md | sed -E 's/ +$//' | sort | uniq -d` → 唯一输出 `### 3.30`（全局唯一重复项）；
  3. `grep -c '### 3\.31' docs/spec/ui/ui.md` → **0**（目标编号未被占用）；
  4. `grep -rn '§3\.30' backend frontend-pc/src frontend-mobile/src scripts docs/spec docs/cases docs/topics` → 仅 6 处活引用 + 1 处脚本锚点（见 §0）；
  5. 标题串 `人员创建/邀请与重置入口` 全仓命中仅 `docs/spec/ui/ui.md:4000` 自身 → 无 `#330-...` 形式的锚点链接（`§` 形式之外无第二类引用）。
- **基线 token 取值（复算，非引用）**：按 `scripts/verify-2934.sh:330-395` 的同款表达式在 develop 版 `ui.md` 上求值 —— 锚点 `### 3.30`（现切片含门控节+章八+人员节）→ `UI_APPLY_MODAL_FIELDS=1`、`UI_40311_GUIDANCE_HONEST=0`；锚点取人员节切片（改后 `### 3.31` 的等价切片）→ 仍为 `1` / `0`。**结论**：换锚点后 token 集合与取值不变；`UI_40311_GUIDANCE_HONEST=0` 是 develop 既有基线（该项要求切片内含 `#2939`，而 `#2939` 只出现在 §3.28.4），**不是本单引入的回归**。
- **差异核对**：修前 `### 3.30` 两处、修后 `### 3.30`/`### 3.31` 各一处；`## 八、` 前后顺序由「3.30 → 八 → 3.30」变为「3.30 → 3.31 → 八」。
- **工具前置**：本单不使用抽取/扫描器，无需 dry-run；证据全部是 `grep`/`npx eslint`/`go build` 可复算输出。**手工步骤**：块搬移由人工编辑完成（17 行），搬移后以 R1/R2 两条命令机械校验边界与顺序。**盲区声明**：`grep '§3.3x'` 无法发现 Markdown 相对锚点链接（`#330-...`），已用标题串全仓 grep 复核（命中 0）。
- **损坏输入拒绝（PRECONDITION_FAIL → 回 Architect，不自行改口径）**：
  1. develop 上 `grep -cE '^### 3\.30' docs/spec/ui/ui.md` ≠ 2；
  2. `grep -c '### 3\.31' docs/spec/ui/ui.md` ≠ 0；
  3. `scripts/verify-2998.sh` 的 r4 锚点已不再是 `^### 3\.30 PC 顾客域下单身份门控`。

### 2. 变更设计（唯一方案）

`docs/spec/ui/ui.md` 的章八之前块序目标：

```
### 3.29 维修管理「服务单」Tab（#2129）
### 3.30 PC 顾客域下单身份门控（#2964 / #2998）      ← 保持不动
### 3.31 人员创建/邀请与重置入口（#2448，#2934 落地）  ← 由 L4000 整块搬入 + 重编号
## 八、微信支付分与三档押金 UI（#2327 S3/S4）
### 8.1 … ### 8.4
（文件结束）
```

除标题编号外，§3.31 正文**逐字不变**（含「403 文案（固定，逐字）：仅商户管理员可创建/邀请，请提交申请」等口径）。

### 3. 变更步骤

1. `docs/spec/ui/ui.md`：把 L4000–L4017 的人员节整块剪切，插到 `### 3.30 PC 顾客域下单身份门控` 小节结束之后、`## 八、` 之前（与前后各留一个空行），标题改为 `### 3.31 人员创建/邀请与重置入口（#2448，#2934 落地）`；确保文件结尾单换行、无尾随空行。
2. `docs/spec/ui/ui.md` §3.10：L2696 与 L2700 的「见 §3.30」→「见 §3.31」。
3. `backend/handlers/user_role_2934.go:29`、`backend/handlers/create_user_2934_test.go:29`：注释 `§3.30` → `§3.31`（仅注释，不改常量的中文文案）。
4. `frontend-pc/src/components/SiteMemberApplyModal.jsx:10`、`:22`：注释 `§3.30` → `§3.31`（仅注释，不改行为）。
5. `scripts/verify-2934.sh:385-386`：注释 `# §3.30：…` → `# §3.31：…`；`ui.split('### 3.30', 1)` → `ui.split('### 3.31', 1)`。
6. 生成证据（commit 之后、干净树）：按 §6 逐行执行并把命令、`actual`、`negative_result` 写入 `docs/evidence/3008/evidence.json`；`docs/evidence/3008/plan.md` 保存本计划正文。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 标题编号唯一化 | `docs/spec/ui/ui.md` | 仓库根 `grep -nE '^### 3\.3[01]' docs/spec/ui/ui.md` | 修后工作树 | 文档 | 恰 2 行：`### 3.30 PC 顾客域…` 与 `### 3.31 人员创建…`；`### 3.30` 不出现第二次 | `docs/evidence/3008/R1-headings.txt` |
| R2 人员节回位第八章之前 | `docs/spec/ui/ui.md` | 仓库根 `grep -nE '^### 3\.3[01]' docs/spec/ui/ui.md` 追加 `grep -n '^## 八、' docs/spec/ui/ui.md` | 修后工作树 | 文档 | 3 行且行号严格递增：3.30 → 3.31 → `## 八、` | `docs/evidence/3008/R2-order.txt` |
| R3 入站引用改指 §3.31 | `docs/spec/ui/ui.md` | 仓库根 `grep -n '见 §3\.3[01]' docs/spec/ui/ui.md` | 修后工作树 | 文档 | 恰 2 行且全部为「见 §3.31」；无「见 §3.30」 | `docs/evidence/3008/R3-ui-refs.txt` |
| R4 代码/脚本注释同步 | `backend/handlers/user_role_2934.go` `backend/handlers/create_user_2934_test.go` `frontend-pc/src/components/SiteMemberApplyModal.jsx` `scripts/verify-2934.sh` | 仓库根 `grep -rn '§3\.3[01]'`（4 个显式文件） | 修后工作树 | 代码注释 | 静态结构断言：5 行（Go 2 / JSX 2 / shell 注释 1）全为 `§3.31`，0 行 `§3.30` | `docs/evidence/3008/R4-code-refs.txt` |
| R5 verify-2934 分片锚点指向人员节 | `scripts/verify-2934.sh` | 仓库根 `grep -n "split('### 3" scripts/verify-2934.sh` | 修后工作树 | 验证脚本 | 恰 1 行且为 `split('### 3.31', 1)`，无 `split('### 3.30'` | `docs/evidence/3008/R5-anchor-2934.txt` |
| R6 verify-2998 门控锚点保持 3.30 | `docs/spec/ui/ui.md` + scripts/verify-2998.sh（只读，不改） | 仓库根 `grep -n 'PC 顾客域下单身份门控'`（ui.md 只取 `^### 3\.30` 标题行） | 修后工作树 | 文档/脚本 | 3 行：ui.md 标题仍为 `### 3.30 PC 顾客域下单身份门控`，verify-2998.sh 两行（`:2` 注释、`:173` r4 断言）均不含 `3.31` | `docs/evidence/3008/R6-gate-anchor.txt` |
| R7 Go 注释改动可编译 | `backend/handlers/user_role_2934.go` `backend/handlers/create_user_2934_test.go` | `cd backend && go build ./...` | 修后工作树 | 后端 | exit 0，产物仅 provenance 头（无编译错误行） | `docs/evidence/3008/R7-go-build.txt` |
| R8 JSX 注释改动 lint 干净 | `frontend-pc/src/components/SiteMemberApplyModal.jsx` | `cd frontend-pc && npx eslint --quiet src/components/SiteMemberApplyModal.jsx` | 修后工作树 | PC 前端（静态结构断言） | exit 0，产物仅 provenance 头（无 error 行） | `docs/evidence/3008/R8-eslint.txt` |

### Evidence Types

| 行 ID | evidence_type | 理由 |
|-------|---------------|------|
| R4 | static | 仅改注释/锚点字符串，无渲染与交互；静态结构断言 + UI static exemption（Owner 豁免） |
| R8 | static | JSX 仅 `//` 注释行改动，无渲染与交互；静态结构断言 + UI static exemption（Owner 豁免） |

### 5. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 修后 `docs/spec/ui/ui.md`（`### 3.30` ×1 + `### 3.31` ×1） | `grep -nE '^### 3\.3[01]'` | `docs/evidence/3008/R1-headings.txt`（文本） |
| R2 | 同 R1 文件 | `grep -nE '^### 3\.3[01]|^## 八、'` | `docs/evidence/3008/R2-order.txt`（文本） |
| R3 | 同 R1 文件（§3.10 两处引用改指） | `grep -n '见 §3\.3[01]'` | `docs/evidence/3008/R3-ui-refs.txt`（文本） |
| R4 | 4 个显式文件修后内容 | `grep -rn '§3\.3[01]'` | `docs/evidence/3008/R4-code-refs.txt`（文本） |
| R5 | `scripts/verify-2934.sh` 修后内容 | `grep -n "split('### 3"` | `docs/evidence/3008/R5-anchor-2934.txt`（文本） |
| R6 | `docs/spec/ui/ui.md` + `scripts/verify-2998.sh` 修后内容 | ui.md 门控标题行 + verify-2998.sh 的 `PC 顾客域下单身份门控` 两行 | `docs/evidence/3008/R6-gate-anchor.txt`（文本） |
| R7 | `backend` 模块修后工作树 | `go build ./...` | `docs/evidence/3008/R7-go-build.txt`（编译日志） |
| R8 | `frontend-pc` 修后工作树 | `npx eslint --quiet src/components/SiteMemberApplyModal.jsx` | `docs/evidence/3008/R8-eslint.txt`（lint 日志） |

#### Assertions

- headers: 每个 artifact 首行逐字为 `# build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false`（模板见 §7）。
- title/section order: R2 的三行顺序固定为 `### 3.30 PC 顾客域下单身份门控` → `### 3.31 人员创建/邀请与重置入口` → `## 八、微信支付分与三档押金 UI`（行号严格递增）。
- row count: R1 恰 2 行、R3 恰 2 行、R4 恰 5 行、R5 恰 1 行、R6 恰 3 行（均指 provenance 头之后的正文行）。
- ID set: 标题集合恰为 {`### 3.30 PC 顾客域下单身份门控（#2964 / #2998）`, `### 3.31 人员创建/邀请与重置入口（#2448，#2934 落地）`}；负例 ID：第二个 `### 3.30`、任何 `### 3.31 PC 顾客域…`。
- language: 中文；不得出现英文占位或半改（不得残留 `§3.30` 指向人员节）。
- derived values: R4 行数 = 2（Go）+ 2（JSX）+ 1（shell 注释）= 5；R7/R8 正文行数 = 0。
- provenance: 8 个 artifact 首行 build/commit 均指向本轮 fix commit（`dirty=false`）。
- negative: 修前样本上的取值分别为 R1=3 行、R3=2 行全 `§3.30`、R4=5 行全 `§3.30`、R5=`split('### 3.30'`、R2=`## 八、` 早于人员节；任何一行复现修前取值 → 该行 FAIL。
- 自检结论断言：8 行 evidence 记录均须 `pass=true` 且 `negative_result` 非空；`evidence.json` 的 `dirty=false`、`commit` 等于本轮 fix commit；产物中不得出现 `FAIL` / `ERROR` / `MISMATCH` / `ANOMALY` 结论行（命中即 failure）。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false" > docs/evidence/3008/R1-headings.txt; grep -nE '^### 3\.3[01]' docs/spec/ui/ui.md >> docs/evidence/3008/R1-headings.txt` | `docs/evidence/3008/R1-headings.txt` | 头行匹配 provenance 模板；正文恰 2 行；含 `### 3.30 PC 顾客域下单身份门控` 与 `### 3.31 人员创建/邀请与重置入口`；`### 3.30` 只出现 1 次 | 正文 2 行 | 修前同命令正文为 3 行（两个 `### 3.30` + 人员节原位置）；修后若出现 2 行 `### 3.30` 判 FAIL | dev |
| R2 | `printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false" > docs/evidence/3008/R2-order.txt; grep -nE '^### 3\.3[01]' docs/spec/ui/ui.md >> docs/evidence/3008/R2-order.txt; grep -n '^## 八、' docs/spec/ui/ui.md >> docs/evidence/3008/R2-order.txt` | `docs/evidence/3008/R2-order.txt` | 正文恰 3 行；三行前缀行号严格递增；第 1 行含 `### 3.30 `、第 2 行含 `### 3.31 `、第 3 行含 `## 八、` | 正文 3 行且 3.30 < 3.31 < 八 | 修前正文为 3 行但行号为 3954 类 3.30、4000 类 3.30、3971 类 八（不递增，顺序错）判 FAIL | dev |
| R3 | `printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false" > docs/evidence/3008/R3-ui-refs.txt; grep -n '见 §3\.3[01]' docs/spec/ui/ui.md >> docs/evidence/3008/R3-ui-refs.txt` | `docs/evidence/3008/R3-ui-refs.txt` | 正文恰 2 行；两行均含 `见 §3.31`；不含 `见 §3.30` | 正文 2 行全为 §3.31 | 修前两行均为 `见 §3.30`（指向门控节，语义错章）判 FAIL | dev |
| R4 | `printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false" > docs/evidence/3008/R4-code-refs.txt; grep -rn '§3\.3[01]' backend/handlers/user_role_2934.go backend/handlers/create_user_2934_test.go frontend-pc/src/components/SiteMemberApplyModal.jsx scripts/verify-2934.sh >> docs/evidence/3008/R4-code-refs.txt` | `docs/evidence/3008/R4-code-refs.txt` | 正文恰 5 行；5 行均含 `§3.31`；不含 `§3.30`；含 2 个 `backend/handlers/`、2 个 `SiteMemberApplyModal.jsx`、1 个 `scripts/verify-2934.sh` | 正文 5 行全为 §3.31 | 修前 5 行全为 `§3.30` 判 FAIL；漏改任一处则行数小于 5 判 FAIL | dev |
| R5 | `printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false" > docs/evidence/3008/R5-anchor-2934.txt; grep -n "split('### 3" scripts/verify-2934.sh >> docs/evidence/3008/R5-anchor-2934.txt` | `docs/evidence/3008/R5-anchor-2934.txt` | 正文恰 1 行；含 `split('### 3.31', 1)`；不含 `split('### 3.30'` | 正文 1 行 | 修前该行为 `split('### 3.30', 1)`（切片首命中门控节并延伸到 EOF，属假通过）判 FAIL | dev |
| R6 | `printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false" > docs/evidence/3008/R6-gate-anchor.txt; grep -n '^### 3\.30 PC 顾客域下单身份门控' docs/spec/ui/ui.md >> docs/evidence/3008/R6-gate-anchor.txt; grep -n 'PC 顾客域下单身份门控' scripts/verify-2998.sh >> docs/evidence/3008/R6-gate-anchor.txt` | `docs/evidence/3008/R6-gate-anchor.txt` | 正文恰 3 行；第 1 行为 ui.md 的 `### 3.30 PC 顾客域下单身份门控…`；第 2 行为 verify-2998.sh `:2` 注释；第 3 行为 verify-2998.sh `:173` 断言（含 `^### 3\.30 PC 顾客域下单身份门控`）；三行均不含 `3.31` | 正文 3 行 | 若门控节被误改为 `### 3.31`，第 1 条 grep 命中 0 行、正文降为 2 行判 FAIL；r4 断言随之永久失效 | dev |
| R7 | `cd backend && { printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false"; go build ./...; } > ../docs/evidence/3008/R7-go-build.txt 2>&1` | `docs/evidence/3008/R7-go-build.txt` | exit 0；正文（头行之后）0 行；不含 `cannot` 与 `undefined` 与 `syntax error` | exit 0 且正文 0 行 | 在临时副本注入语法错误（未闭合 `func broken(`）后编译失败、正文非空 → 判 FAIL；命令 exit 非 0 亦判 FAIL | dev |
| R8 | `cd frontend-pc && { printf '%s\n' "# build=1.0.$(git rev-parse --short=10 HEAD) # commit=$(git rev-parse HEAD) # dirty=false"; npx eslint --quiet src/components/SiteMemberApplyModal.jsx; } > ../docs/evidence/3008/R8-eslint.txt 2>&1` | `docs/evidence/3008/R8-eslint.txt` | exit 0；正文（头行之后）0 行；不含 `no-undef` 与 ` error ` | exit 0 且正文 0 行 | 在临时副本注入 `undefinedVar;` 后 `no-undef` 至少 1 条、正文非空 → 判 FAIL | dev |

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3008/R1-headings.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3008/R2-order.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3008/R3-ui-refs.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3008/R4-code-refs.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3008/R5-anchor-2934.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3008/R6-gate-anchor.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3008/R7-go-build.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3008/R8-eslint.txt | # build=1.0.<10 位短 sha> # commit=<40 位 sha> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Decision Lock

| # | 决策 | 责任人 | 锁定条件 | 未锁定/偏离处理 |
|---|------|--------|----------|-----------------|
| D1 | 门控节保留 `### 3.30`，人员节改 `### 3.31` | Architect | 本计划接受即锁定 | 反向编号会让 `scripts/verify-2998.sh:173` 的 r4 断言永久失效；偏离 → 回 Architect |
| D2 | 人员节物理位置移到 `## 八、` 之前（紧随 §3.30），编号 `### 3.31` | Architect（`historical_baseline` 说明：错位源于 #2448 在 EOF 追加） | 本计划接受即锁定 | 备选 `### 8.5`（原地不改位置）被否 —— 章八为支付分/押金主题，人员入口挂入属语义错章；如需改判须 Owner 另裁 |
| D3 | 引用同步范围 = 6 处活引用 + 1 处脚本锚点；历史证据 `docs/evidence/*` 不动 | Architect | 本计划接受即锁定 | 修改冻结证据会破坏既有 gate 产物 → 按 REJECT 处理 |
| D4 | `scripts/verify-2934.sh` 只改注释与分片锚点，r5 token 取值保持基线（`UI_APPLY_MODAL_FIELDS=1`、`UI_40311_GUIDANCE_HONEST=0`） | Architect | 本计划接受即锁定 | 若在 §3.31 补 `#2939` 回链会改变该 token 取值（规格内容变更）→ Out of Scope，另立 Issue |
| D5 | 证据形态：R4/R8 采用 UI static exemption（Owner 豁免）+ 静态结构断言 | Architect（Owner 豁免先例 #2674 D9 / #2703 D6 / #2733 D6） | 本计划接受即锁定 | 要求真实渲染证据会引入无关的浏览器/构建链；偏离 → 回 Architect 补豁免或拆分 |

### 9. Out of Scope

- 不重构 §3.28–§3.31 整体位于「附录 A: 页面路由清单」之后的既有结构（历史遗留，涉及大范围重排，需另立 Issue）。
- 不修改 `docs/evidence/{2934,2939,2958,2998}` 下的历史证据与其 plan（冻结产物）。
- 不改变 §3.31 正文任何规格语义/文案：不新增 `#2939` 回链、不调整 403 文案、不新增 8.5 小节。
- 不改 `scripts/verify-2998.sh`、`docs/spec/api/api.md`、`docs/cases/organization.md`。
- 不对前端行为/样式/渲染做任何改动（JSX 仅注释）；不为 weapp/H5 增加或修改入口。
- 不新增 `docs/en/spec/ui/ui.md` 镜像（该英文目录树不存在）。

### 10. Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | 两个 `### 3.30`（门控节 L3954、人员节 L4000 位于 `## 八、` 之后）；§3.10 两处「见 §3.30」 | 人员节整块移到章八之前并重编号为 `### 3.31 人员创建/邀请与重置入口（#2448，#2934 落地）`；§3.10 两处引用改指 §3.31；正文逐字不变 | `AGENTS.md` 核心文档；编号重复使 `§3.30` 引用按文档顺序落到无关章节，并让 `scripts/verify-2934.sh` 的分片锚点指向错误小节（当前仅因切片延伸到 EOF 而假通过） |

### Files（变更文件清单）

- `docs/spec/ui/ui.md`
- `backend/handlers/user_role_2934.go`
- `backend/handlers/create_user_2934_test.go`
- `frontend-pc/src/components/SiteMemberApplyModal.jsx`
- `scripts/verify-2934.sh`
- `docs/evidence/3008/plan.md`
- `docs/evidence/3008/evidence.json`
- `docs/evidence/3008/pre-ready-3008.json`
- `docs/evidence/3008/work-summary.md`
- `docs/evidence/3008/changed-files.txt`
- `docs/evidence/3008/R1-headings.txt`
- `docs/evidence/3008/R2-order.txt`
- `docs/evidence/3008/R3-ui-refs.txt`
- `docs/evidence/3008/R4-code-refs.txt`
- `docs/evidence/3008/R5-anchor-2934.txt`
- `docs/evidence/3008/R6-gate-anchor.txt`
- `docs/evidence/3008/R7-go-build.txt`
- `docs/evidence/3008/R8-eslint.txt`

*Model: deepseek/deepseek-flash*


