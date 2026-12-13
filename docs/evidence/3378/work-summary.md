## Work Summary

### Build & Gate

- evidence: docs/evidence/3378/evidence.json
- build: 1.0.eae770a97576
- commit: eae770a97576f54d4051f2b4eade9b1feac6440c
- dirty: false
- gate: 本评论对应的 pre-ready 运行报告见 docs/evidence/3378/pre-ready-3378.json（RESULT 以该报告为准）
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3378/R1-reason-labels.txt |
| R2 | PASS | docs/evidence/3378/R2-wiring.txt |
| R3 | PASS | docs/evidence/3378/R3-regression.txt |
| R4 | PASS | docs/evidence/3378/R4-lint-build.txt |

### G0 Golden Acceptance

- R1: PASS；负例：把 fallback 改回 reason 原文 → BDR_UNKNOWN_ASCII_CN 与 BDR_NEG_RED_OLD_PATH 归 0；把 key 塞进全局 map → BDR_NEG_GLOBAL_KEY 归 0（同时 R3 的 40303 护栏判红）；去掉登记项 → BDR_ACCESS_DENIED_TEXT 归 0；用例失败 → BDR_TEST_EXIT 非 0。实测红：fallback 改回 reason 原文后 node --test 4/11 FAIL（用例 2/3/6/8），BDR_UNKNOWN_ASCII_CN、BDR_LEGACY_REASONS_CN、BDR_JOIN_COUNT、BDR_NEG_LABELS_INJECT 四个 token 不再输出（合同判 MISS）；恢复后 11/11 PASS。
- R2: PASS；负例：写回旧表达式 → WIRING_LEGACY_PATTERN 变 1 且 WIRING_NEG_PLANT_RED 归 0；漏 import → WIRING_IMPORT 归 0（同时 R4 的 ESLINT_ERRORS 非 0）；第二处调用点 → WIRING_CALL_SITES 不等于 1；弹窗内容不再取自格式化结果 → WIRING_MODAL_CONTENT 归 0。实测红：把页面退回修前写法后，用例 7 FAIL、WIRING_IMPORT 与 WIRING_NEG_PLANT_RED 无输出（合同判 MISS）；恢复后 PASS。
- R3: PASS；负例：全局 map 增加 access denied → GLOBAL_MAP_ACCESS_DENIED 变 1、P40303_LAYER_CODE_MAP 归 0；改 PC 侧码表文案 → PARITY_DIFFS 非 0；既有解析器用例失败 → REG_TEST_EXIT 非 0。实测：既有四份解析器用例 31/31 PASS，40303 仍为 code_map +「暂无权限访问该页面」，双端 parity CASES=17、DIFFS=0。
- R4: PASS；负例：漏 import 或未用变量 → ESLINT_ERRORS 非 0；构建失败 → BUILD_EXIT 非 0；只 lint 1 个文件 → ESLINT_FILES 变 1；未产出入口 HTML → BUILD_INDEX 归 0。实测：3 文件 ESLint severity=2 计数 0，vite build exit 0 并产出 dist 入口文件。

### Matrix n/n

- R1 批量删除 reason → 中文（含中文兜底） — PASS (docs/evidence/3378/R1-reason-labels.txt)
- R2 页面接线：失败弹窗内容唯一来源 — PASS (docs/evidence/3378/R2-wiring.txt)
- R3 既有错误解析语义不回归（#2504 护栏） — PASS (docs/evidence/3378/R3-regression.txt)
- R4 改动文件 lint 与 PC 生产构建 — PASS (docs/evidence/3378/R4-lint-build.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.eae770a97576
- commit: eae770a97576f54d4051f2b4eade9b1feac6440c
- dirty: false
- plan_sha256: 98eda701475640fea7c0541420d1ec7ad31ffd685ce4c2794dc3387de3dae2b8
- head: 提交 docs(evidence) 后为证据提交

### checks_applied / 扫描 / 边界

- checks_applied：light-heavy、verification-matrix、plan-completeness（baseline）、frontend-diag、diag-feasibility（selector 实际返回并读取；后两者触发条件不涉及，无诊断代码引入）。
- WARN:CHECK_UNKNOWN_TAG scope:pc, followup:acceptance（GitHub 分类标签，不映射检查模块，按标签直读）。
- WARN:CHECK_CAP dropped=contract-check/api-path-check/external-api-check/import-removal/reachability/silent-error-check/frontend-ui-interaction-check/render-smoke-check/rich-content-check/i18n-scan/ux-walkthrough/migration-audit 等（本单无接口契约、控件类型、富文本、多语言、迁移改动）。
- 同类路径对称扫描（frontend-pc/src）：唯一旧直出调用点（乐器列表批量删除）已修；另外 4 处（乐器详情批量设价、批量设价/批量状态 util、库存页忽略 failed）属前置单 3380，不在本单。移动端无批量删除调用方。
- 未决/风险：PC 无 React 渲染测试档（Decision Lock D2），R2 为源码结构 + 注入负例证据；真实弹窗观感由本单验收阶段人工核对。
