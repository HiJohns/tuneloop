## Work Summary

### Build & Gate

- evidence: `docs/evidence/3007/evidence.json`
- build: 1.0.db961f04b
- commit: db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1
- dirty: false
- gate: not recorded (docs/evidence/3007/pre-ready-3007.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3007/R1-id-photo-upload.txt |
| R2 | PASS | docs/evidence/3007/R2-face-capture.txt |
| R3 | PASS | docs/evidence/3007/R3-edit-save.txt |
| R4 | PASS | docs/evidence/3007/R4-doc.txt |

### G0 Golden Acceptance

- R1: PASS; negative: choose 失败无 toast、失败仍 onChange → FAIL; observed: 红绿实证（真实执行）：把 IdPhotoUploader.jsx 还原为 fix commit 前形态（git checkout -- frontend-mobile/src/components/IdPhotoUploader.jsx）后重跑同一命令 → CHOOSE_FAIL_TOAST 相关用例 FAIL（空 catch 无 toast），整个文件 5 tests | 3 failed（日志留在 tmp/redgreen）；恢复修复版后 CHOOSE_FAIL_TOAST=1。负例判定：chooseImage reject 时无 toast → CHOOSE_FAIL_TOAST=0 → R1 FAIL；uploadFile reject 时仍调用 onChange → ONCHANGE_ON_FAIL=1 → R1 FAIL；选图后不调用上传 → UPLOAD_CALLED=0 → R1 FAIL。
- R2: PASS; negative: chooseMedia reject 静默 → FAIL; observed: 红绿实证（真实执行）：还原 FaceCaptureUploader.jsx 为修前形态后同一命令 FAIL（chooseMedia reject 静默，无任何提示），恢复修复版后 FACE_CHOOSE_TOAST=1 / FACE_SILENT_CATCH=0。负例判定：chooseMedia reject 走空 catch 静默 → FACE_SILENT_CATCH=1 且 FACE_CHOOSE_TOAST=0 → R2 FAIL；选图成功但不设预览 → FACE_PICK_PREVIEW 缺失 → R2 FAIL。
- R3: PASS; negative: 上传失败仍提示保存成功 → FAIL; observed: 红绿实证（真实执行）：还原 EditProfile.jsx 为修前形态（无保存门禁）后同一命令 FAIL——选中文件上传 500 后点「保存」仍发出 PUT /api/users/me 并提示「保存成功」（正是 #2978 的假成功形态）；恢复修复版后 SAVE_BLOCKED_ON_UPLOAD_FAIL=1 / FALSE_SUCCESS_TOAST=0。负例判定：上传失败仍提示「保存成功」→ FALSE_SUCCESS_TOAST=1 → R3 FAIL；失败态未阻断保存 → SAVE_BLOCKED_ON_UPLOAD_FAIL=0 → R3 FAIL。
- R4: PASS; negative: 文档仍只写 user 端点 → FAIL; observed: 红绿实证（真实执行，同一 grep）：修前文档 grep -c registration-sessions = 5（seq 3 已登记会话端点），故该 ≥1 断言是「端点口径存在」守卫而非本次差分；本次差分的判别 token 是 DOC_UPLOAD_FAILURE —— 修前 grep -c 上传失败与重试口径 = 0、修后 = 1。负例判定：文档仍只写 /user/id-photo（不含 registration-sessions）→ grep 计数 0 → R4 FAIL；未写失败/重试口径 → DOC_UPLOAD_FAILURE=0 → R4 FAIL。

### Matrix n/n

- R1 IdPhotoUploader 选图/上传/失败显式 — PASS (docs/evidence/3007/R1-id-photo-upload.txt)
- R2 FaceCaptureUploader 选图失败显式 — PASS (docs/evidence/3007/R2-face-capture.txt)
- R3 EditProfile 保存门禁 — PASS (docs/evidence/3007/R3-edit-save.txt)
- R4 文档：注册期 session 端点 / 失败口径 — PASS (docs/evidence/3007/R4-doc.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.db961f04b
- commit: db961f04bf354ebf7f8d9a98d8e7dc05e584e5b1
- dirty: false
- plan_sha256: 42e0d186620944b91f554763d37b6082f0b54ef37f87b6ed4a6d726fba12c8e0
- head: bcea2787ed07ec5c1181038ba8f6647e5c2aaca0

### Conclusion

- 结论：Probe 已排除 H1/H3，剩余 H2/H4 统一收口为「选图必须发起上传、失败必须显式中文原因、成功才回调 URL」。本轮把 IdPhotoUploader / FaceCaptureUploader 的空 catch 全部改成显式失败分支，并把失败回传父组件；EditProfile 增加「已选图但上传未成功 → 阻断保存 + 中文原因」门禁，消除 #2978 的「保存成功但 DB 无证件照」假成功。R1–R4 4/4 矩阵行 PASS，红绿实证见 docs/evidence/3007/evidence.json 的 negative_result（修前 3 个用例 FAIL、修复后 5 个用例全绿）。
- 验证层级（#70 子任务）：本单为 #2978 子任务，只跑定向 render 用例（-t IdPhotoUploader / -t FaceCapture / -t EditProfile，各 artifact exit 0）＋ npx eslint（0 error / 50 条既有 i18n 风格 warning，无 no-undef）；全量 go build / go test 与 npm run build:weapp 由父任务 #2978 批次 gate 承担（本单不改后端、不改 weapp 页面注册表）。
- 检查模块：selector 实测返回 light-heavy、verification-matrix、plan-completeness、diag-feasibility、fn-contract-check（已写入 evidence 的 checks_applied）；WARN:CHECK_UNKNOWN_TAG code:test（selector 不识别该标签，按 code:js 内联处理）；WARN:CHECK_CAP dropped 11 个可选模块（core-doc-check、core-update-audit、design-doc-coverage、api-path-check、frontend-diag、frontend-ui-interaction-check、i18n-scan、presentation-contract、render-smoke-check、rich-content-check、ux-walkthrough），全部按 SKIP:CHECK_NOT_SELECTED 处理、未打开。code:js 内联步骤已核对：API 路径不重复加 /api 前缀；uploadFile 在 H5 返回 fetch Response（用 ok / json()），weapp 返回 ok + data 对象（用 JSON.parse）；无新增死代码。
- 同根扫描：grep 全仓上传链路已无空 catch —— IdPhotoUploader 的 chooseImage 与 uploadToServer / uploadPending、FaceCaptureUploader 的 chooseMedia（照片 + 视频）、以及注册页 uploadPending 调用方均走显式失败分支；其余命中项属导入/展示组件，与本单无关，未改。
- 风险/未决（不阻塞 ready）：① weapp 真机 chooseImage / chooseMedia 的 fail 回调无法在 jsdom 复现，本轮以 env.isMiniProgram=true + Taro stub 走 weapp 分支断言中文 toast；真机抽检属发布后人工观察项（计划 §2 盲区已登记）。② 计划 Files 未登记 workflow 证据元文件（plan 快照、evidence、changed-files、work-summary、claim-base），故 changed-files 只列计划声明的 10 条交付/证据路径（同仓先例 #3073/#3081 对 claim-base 亦未列入）；如需纳入验收口径，请 Architect 下轮补登。
- 部署侧/人工观察项（非代码缺陷）：真机上传抽检需在体验版执行（开发者无真机/生产权限）；若抽检仍无请求，依计划 D1 转客户端 Probe 另立 Issue。

*Model: DeepSeek V4.1 Flash 1017*
