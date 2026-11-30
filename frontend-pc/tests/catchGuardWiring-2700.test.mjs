// #2700 接线守卫：3 处 catch 必须走唯一出口 `userFacingErrorMessage`。
//
// 背景：`message.error(e?.message || '中文兜底')` 在断网时把浏览器 TypeError 的
// ASCII 技术串（`Failed to fetch` / `NetworkError when attempting to fetch resource.` /
// `Load failed`）直接弹给用户，违反 docs/spec/api/api.md §1.3「ASCII 机器串不外溢」。
// 守卫函数（services/apiError.js，由 #2612 锁定 ApiError-only 透传）早已存在，
// 缺的是调用点接线：新页（#2459 的 MerchantProfile）与合并残留
// （MerchantManagement.jsx:210，#2489 合入时保留旧分支）都漏用了它。
//
// 本守卫只锁「接线」：每个 catch 片段必须含带**逐字中文兜底**的 helper 调用，
// 且片段内不得再有「异常接收者 .message」形式的直出。
// 兜底文案必须区分动作（扫描器 / verify-2612.sh gate 只断言中文存在，
// 措辞由本测试钉死，防「换成别的翻兜底」）。
//
// 输出 token（供 scripts/verify-2700.sh r2 断言）：`WIRING_SITES=3`、`WIRING_RAW=0`。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const PROFILE_PATH = 'frontend-pc/src/pages/merchant/MerchantProfile.jsx'
const MANAGEMENT_PATH = 'frontend-pc/src/pages/MerchantManagement.jsx'
const profile = readFileSync(join(here, '../src/pages/merchant/MerchantProfile.jsx'), 'utf8')
const management = readFileSync(join(here, '../src/pages/MerchantManagement.jsx'), 'utf8')

const PROFILE_IMPORT = "import { userFacingErrorMessage } from '../../services/apiError'"
const MANAGEMENT_IMPORT = "import { userFacingErrorMessage } from '../services/apiError'"

// 异常接收者的 `.message` 直出（与 scripts/scan-catch-guard-2609.sh 的 RAW_RE 同口径，
// 但限定在 catch 片段内，避免把响应体分支 `res.message || '...'` 误判为缺陷）。
const RAW_RE = /(^|[^A-Za-z0-9_.])(e|err|error|ex|exc)\?*\.message/

function catchBlockOf(src, anchor) {
  const start = src.indexOf(anchor)
  assert.notEqual(start, -1, `缺少定位锚点：${anchor}`)
  const catchStart = src.indexOf('} catch (', start)
  assert.notEqual(catchStart, -1, `锚点之后必须有自己的 catch 分支：${anchor}`)
  const catchEnd = src.indexOf('} finally', catchStart)
  assert.notEqual(catchEnd, -1, `catch 之后必须有 finally：${anchor}`)
  return src.slice(catchStart, catchEnd)
}

const SITES = [
  {
    name: 'MerchantProfile 读取商户资料',
    path: PROFILE_PATH,
    src: profile,
    importLine: PROFILE_IMPORT,
    anchor: 'const load = async () => {',
    call: "userFacingErrorMessage(e, '读取商户资料失败')",
  },
  {
    name: 'MerchantProfile 保存',
    path: PROFILE_PATH,
    src: profile,
    importLine: PROFILE_IMPORT,
    anchor: 'const onFinish = async (values) => {',
    call: "userFacingErrorMessage(e, '保存失败')",
  },
  {
    name: 'MerchantManagement 提交',
    path: MANAGEMENT_PATH,
    src: management,
    importLine: MANAGEMENT_IMPORT,
    anchor: 'const handleSubmit = async (values) => {',
    call: "userFacingErrorMessage(error, '操作失败')",
  },
]

// 模块级预计算（供末尾 token 行使用；测试逐个断言，避免「一个失败掩盖其余」）。
const RAW_BY_SITE = SITES.map((site) => RAW_RE.test(catchBlockOf(site.src, site.anchor)))

for (const [index, site] of SITES.entries()) {
  test(`${site.name}：catch 走 userFacingErrorMessage，无裸透传`, () => {
    const block = catchBlockOf(site.src, site.anchor)

    assert.equal(
      site.src.includes(site.importLine),
      true,
      `${site.path} 必须 import userFacingErrorMessage（唯一出口，禁止页面层自行判 error.name）`,
    )
    assert.equal(
      block.includes(site.call),
      true,
      `${site.path} 的 catch 必须逐字调用 ${site.call}`,
    )
    assert.equal(
      RAW_BY_SITE[index],
      false,
      `${site.path} 的 catch 片段仍把异常 .message 直出（断网会弹 ASCII 技术串）`,
    )

    if (index === SITES.length - 1) {
      const raw = RAW_BY_SITE.filter(Boolean).length
      console.log(`WIRING_SITES=${SITES.length}`)
      console.log(`WIRING_RAW=${raw}`)
    }
  })
}
