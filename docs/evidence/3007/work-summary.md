## Work Summary

### Build & Gate

- evidence: `docs/evidence/3007/evidence.json`
- build: 1.0.db961f04b
- commit: db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1
- dirty: false
- gate: PASS (pre-ready-3007.json @ 20261205-092810)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3007/R1-id-photo-upload.txt |
| R2 | PASS | docs/evidence/3007/R2-face-capture.txt |
| R3 | PASS | docs/evidence/3007/R3-edit-save.txt |
| R4 | PASS | docs/evidence/3007/R4-doc.txt |
| R5 | PASS | docs/evidence/3007/eslint-3007.txt |

### G0 Golden Acceptance

- R1: PASS; negative: choose 失败无 toast、失败仍 onChange → FAIL; observed: 红绿实证（真实执行）：把 IdPhotoUploader.jsx 还原为 fix commit 前形态（git checkout -- frontend-mobile/src/components/IdPhotoUploader.jsx）后重跑同一命令 → CHOOSE_FAIL_TOAST 相关用例 FAIL（空 catch 无 toast），整个文件 5 tests | 3 failed（日志留在 tmp/redgreen）；恢复修复版后 CHOOSE_FAIL_TOAST=1。负例判定：chooseImage reject 时无 toast → CHOOSE_FAIL_TOAST=0 → R1 FAIL；uploadFile reject 时仍调用 onChange → ONCHANGE_ON_FAIL=1 → R1 FAIL；选图后不调用上传 → UPLOAD_CALLED=0 → R1 FAIL。
- R2: PASS; negative: chooseMedia reject 静默 → FAIL; observed: 红绿实证（真实执行）：还原 FaceCaptureUploader.jsx 为修前形态后同一命令 FAIL（chooseMedia reject 静默，无任何提示），恢复修复版后 FACE_CHOOSE_TOAST=1 / FACE_SILENT_CATCH=0。负例判定：chooseMedia reject 走空 catch 静默 → FACE_SILENT_CATCH=1 且 FACE_CHOOSE_TOAST=0 → R2 FAIL；选图成功但不设预览 → FACE_PICK_PREVIEW 缺失 → R2 FAIL。
- R3: PASS; negative: 上传失败仍提示保存成功 → FAIL; observed: 红绿实证（真实执行）：还原 EditProfile.jsx 为修前形态（无保存门禁）后同一命令 FAIL——选中文件上传 500 后点「保存」仍发出 PUT /api/users/me 并提示「保存成功」（正是 #2978 的假成功形态）；恢复修复版后 SAVE_BLOCKED_ON_UPLOAD_FAIL=1 / FALSE_SUCCESS_TOAST=0。负例判定：上传失败仍提示「保存成功」→ FALSE_SUCCESS_TOAST=1 → R3 FAIL；失败态未阻断保存 → SAVE_BLOCKED_ON_UPLOAD_FAIL=0 → R3 FAIL。
- R4: PASS; negative: 修前文档同命令 → DOC_UPLOAD_FAILURE=0 → FAIL; observed: 判别性实证（同一命令）：fix commit db961f04b 之前的 docs/cases/id-photos.md 无「上传失败与重试口径」小节 → DOC_UPLOAD_FAILURE=0 → R4 FAIL；本次提交后的文档 → DOC_UPLOAD_FAILURE=1 → PASS。另：删掉会话端点段落 → DOC_SESSION_ENDPOINT=0 → FAIL。
- R5: PASS; negative: 出现 no-undef / 任一 error → NO_UNDEF > 0 或 ESLINT_EXIT ≠ 0 → FAIL; observed: 负例判定：把 IdPhotoUploader.jsx 中被引入的 dialog 改成未定义标识符 → eslint 报 no-undef（NO_UNDEF>0）且退出码非 0（ESLINT_EXIT≠0）→ R5 FAIL。命令原子性：exit 码与 no-undef 计数写入同一产物，无法只改一个 token 通过。

### Matrix n/n

- R1 证件照控件 选图/上传/失败显式 — PASS (docs/evidence/3007/R1-id-photo-upload.txt)
- R2 人脸采集控件 选图失败显式 — PASS (docs/evidence/3007/R2-face-capture.txt)
- R3 编辑资料保存门禁控件 — PASS (docs/evidence/3007/R3-edit-save.txt)
- R4 文档：注册期 session 端点 / 失败口径 — PASS (docs/evidence/3007/R4-doc.txt)
- R5 ESLint 定向零错误（补充证据） — PASS (docs/evidence/3007/eslint-3007.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.db961f04b
- commit: db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1
- dirty: false
- plan_sha256: 349b3c614fde285f39a304eb3123c47ee62b4e6e08eca03312de84e5af745aa4
- head: 1cc67aaafd44fbcff544446b520846ce43d6e2e2

### Conclusion

- 结论：Rev 2 只改验收层——R4 改为机器可判定 token（`DOC_SESSION_ENDPOINT=1` 守卫、`DOC_UPLOAD_FAILURE=1` 判别），R5 新增 ESLint 定向产物（`ESLINT_EXIT=0` / `NO_UNDEF=0`）；`bash scripts/contract-tokens.sh --plan docs/evidence/3007/plan.md --verify` → `VERIFY_HIT=11 VERIFY_MISS=0 VERIFY_MISMATCH=0 VERIFY: PASS`；产品代码与文档零改动，fix commit 仍为 `db961f04b`。
- 验证层级（#70 子任务）：本单是 `#2978` 子任务，只跑定向 render 用例（`-t IdPhotoUploader` / `-t FaceCapture` / `-t EditProfile`）+ 全文件 `npx vitest ... id-photo-upload-3007.test.jsx`（P4 affected，exit 0）+ `npx eslint`（0 error / 49 既有 warning）；全量 gate 由 `### Batch Gate Reference`（`docs/evidence/batch/2978/full-gate.txt`，`source_tree=051c28287`，`FULL_GATE_NEW_FAILURES=0`、`NEW_PANIC_COUNT=0`）承担，P15 校验通过、P5 采信。
- 检查模块：selector 实测返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `diag-feasibility` / `fn-contract-check`（与 evidence.json 的 checks_applied 字段一致，P21 PASS）；`WARN:CHECK_UNKNOWN_TAG code:test`、`WARN:CHECK_UNKNOWN_TAG size:S`；`WARN:CHECK_CAP dropped` 11 个可选模块，全部按 `SKIP:CHECK_NOT_SELECTED` 处理、未打开。
- 风险/未决（不阻塞 ready）：① weapp 真机 `chooseImage` / `chooseMedia` 的 fail 回调无法在 jsdom 复现，本轮把 miniProgram 分支开关置真（env.isMiniProgram=true）+ Taro stub 走 weapp 分支断言中文提示，真机抽检属发布后人工项（计划 §2 盲区已登记）；② `P18 WARN: tooling_commit missing (legacy bundle)` 为既有状态，本轮未扩面处理。
- 部署侧/人工观察项（非代码缺陷）：体验版真机上传抽检（开发者无真机/生产权限）；若抽检仍无请求，按计划 D1 另立客户端 Probe，不在本单范围。

*Model: DeepSeek V4.1 Flash 1017*

