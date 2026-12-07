import base from './vitest.config.js'

// #3160 R9：只跑「修前副本 vs 修后源码」的红绿对照 spec。
// 副本（src/components/IdPhotoUploaderPrefix.jsx）由 scripts/verify-3160.sh r9 从
// `git show <fix_commit>^:frontend-mobile/src/components/IdPhotoUploader.jsx` 生成，
// 跑完即删除；与 `vitest.defect.config.js`（#3081）同构。
export default {
  ...base,
  test: {
    ...base.test,
    include: ['scripts/page-smoke/id-photo-prefix-3160.spec.jsx'],
  },
}
