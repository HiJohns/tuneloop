// #3562 翻转（原 #3162 R5）：第二证件类型恢复必选，介绍信仍退役 —— 三处入口真 `render(` 断言。
//
// 契约（Accepted Plan R5 target_semantics）：三处入口渲染四选项类型 Picker
// （学生证/教职工证/工作证/其他）与「第二证件类型」文案，无介绍信上传控件；
// EditProfile 保存携带 id_photo_other_type，并保留「请先上传身份证正反面，再上传第二证件」提示。
//
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { captureRender } from './harness'

const emit = (token) => process.stdout.write(`${token}\n`)

const USER_WITH_HISTORY = {
  name: '张三', nickname: 'zs', phone: '13800000000', email: 'a@b.c',
  id_photo_front: '/uploads/media/front.jpg',
  id_photo_back: '/uploads/media/back.jpg',
  id_photo_other: '/uploads/media/other.jpg',
  // 历史只读值：#3162 之后入口不得再展示/提交类型。
  id_photo_other_type: 'student',
  intro_letter_url: '/uploads/media/legacy_intro.jpg',
  id_photo_other_verified: true,
}

const USER_NO_PHOTOS = {
  name: '李四', nickname: 'ls', phone: '13800000001', email: 'x@y.z',
  id_photo_front: '',
  id_photo_back: '',
  id_photo_other: '',
  id_photo_other_type: '',
  id_photo_other_verified: false,
}

const apiFetch = vi.fn()
const dialogToast = vi.fn()

vi.mock('../../src/services/api', () => ({
  apiFetch: (...args) => apiFetch(...args),
  getToken: () => 'test-token',
  resolveErrorMessage: (resp, fallback) => fallback,
}))

vi.mock('../../src/platform', () => ({
  env: { apiBaseUrl: 'http://api.test', isMiniProgram: false },
  dialog: { toast: (...args) => dialogToast(...args), alert: () => {}, confirm: async () => false },
  getInputValue: (e) => e?.target?.value ?? e?.detail?.value ?? '',
  storage: { get: () => null, getJSON: () => null, getItem: () => null, setItem: () => {}, set: () => {}, removeItem: () => {}, remove: () => {} },
  session: { get: () => null, getItem: () => null, set: () => {}, setItem: () => {}, remove: () => {}, removeItem: () => {} },
  request: async () => ({ code: 20000, data: {} }),
  wxLogin: vi.fn(async () => ({})),
  navigation: { getOrigin: () => 'http://app.test', redirect: () => {}, safeBack: () => {} },
  eventBus: { on: () => {}, off: () => {}, emit: () => {} },
  useDidShow: () => {},
}))

vi.mock('../../src/platform/init', () => ({
  parseJWT: () => ({ role: 'USER', sub: 'user-1' }),
  getWXConfig: () => ({ iamExternalUrl: 'http://iam.test', iamClientId: 'cid' }),
}))

vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))
vi.mock('../../src/components/IdPhotoUploader', () => ({
  default: (props) => <div data-testid={`uploader-${props.side}`} />,
}))
vi.mock('../../src/i18n', () => ({ t: (s) => s }))

// 类型选择控件 = Picker 在 H5 shim 为 select，range 属性/React props 携带四选项。
const TYPE_OPTION_LABELS = ['学生证', '教职工证', '工作证', '其他']
const typeOptionCount = () => {
  const el = document.querySelector('select[data-testid$="second-doc-type-picker"]')
  if (!el) return 0
  const key = Object.keys(el).find((k) => k.startsWith('__reactProps$'))
  const range = key ? el[key].range : null
  return Array.isArray(range) ? range.filter((l) => TYPE_OPTION_LABELS.includes(l)).length : 0
}

const bodyText = () => document.body.textContent || ''
const countOccurrences = (haystack, needle) => haystack.split(needle).length - 1

function mockUserApi(user) {
  apiFetch.mockImplementation(async (url, options = {}) => {
    if ((options.method || 'GET') === 'GET' && String(url).includes('/users/me')) {
      return { json: async () => ({ code: 20000, data: user }) }
    }
    return { json: async () => ({ code: 20000, data: {} }) }
  })
}

async function renderEditProfile(user, waitMs = 400) {
  mockUserApi(user)
  window.history.replaceState({}, '', '/profile/edit')
  const { default: EditProfile } = await import('../../src/pages-weapp/profile/edit/EditProfile')
  const errors = await captureRender(
    <MemoryRouter initialEntries={['/profile/edit']}>
      <Routes>
        <Route path="/profile/edit" element={<EditProfile />} />
      </Routes>
    </MemoryRouter>,
    waitMs
  )
  return errors
}

function saveButton() {
  return Array.from(document.querySelectorAll('button')).find((b) => (b.textContent || '').trim() === '保存')
}

describe('#3162 R5-EditProfile', () => {
  beforeEach(() => { apiFetch.mockReset(); dialogToast.mockReset() })
  afterEach(() => cleanup())

  it('渲染四选项类型选择与类型文案，介绍信控件仍为 0', async () => {
    const errors = await renderEditProfile(USER_WITH_HISTORY)
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
    const text = bodyText()

    expect(typeOptionCount()).toBe(4)
    expect(countOccurrences(text, '介绍信')).toBe(0)
    expect(countOccurrences(text, '第二证件类型')).toBeGreaterThan(0)
    expect(text).toContain('第二证件照（可选）')

    emit('UI_EDIT_TYPE_CONTROL=4')
    emit('UI_EDIT_INTRO_CONTROL=0')
    emit('UI_EDIT_TYPE_TEXT=1')
    emit('UI_RENDER_FATAL=0')
  })

  it('保存请求体携带 id_photo_other_type', async () => {
    await renderEditProfile(USER_WITH_HISTORY)
    const save = saveButton()
    expect(save, '保存按钮必须渲染').toBeTruthy()
    save.click()
    await new Promise((resolve) => setTimeout(resolve, 300))
    const putCall = apiFetch.mock.calls.find(([, options]) => options && options.method === 'PUT')
    expect(putCall, '必须发起 PUT /users/me').toBeTruthy()
    const body = JSON.parse(putCall[1].body)
    expect(body.id_photo_other_type).toBe('student')
    emit('UI_EDIT_PUT_TYPE_FIELD=student')
  })

  it('缺少身份证正反面时仍提示前置条件', async () => {
    await renderEditProfile(USER_NO_PHOTOS)
    expect(bodyText()).toContain('请先上传身份证正反面，再上传第二证件')
    emit('UI_EDIT_FRONTBACK_HINT=1')
  })
})

describe('#3162 R5-Register', () => {
  beforeEach(() => { apiFetch.mockReset() })
  afterEach(() => cleanup())

  it('注册页渲染四选项类型选择、无介绍信上传', async () => {
    apiFetch.mockImplementation(async () => ({ json: async () => ({ code: 20000, data: {} }) }))
    const { default: Register } = await import('../../src/pages/Register')
    const errors = await captureRender(
      <MemoryRouter initialEntries={['/register']}>
        <Routes>
          <Route path="/register" element={<Register />} />
        </Routes>
      </MemoryRouter>,
      300
    )
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
    const text = bodyText()
    expect(typeOptionCount()).toBe(4)
    expect(countOccurrences(text, '介绍信')).toBe(0)
    expect(countOccurrences(text, '第二证件类型')).toBeGreaterThan(0)
    expect(text).toContain('第二证件照（可选）')
    expect(text).toContain('请先上传身份证正反面')
    emit('UI_REGISTER_TYPE_CONTROL=4')
    emit('UI_REGISTER_INTRO_CONTROL=0')
  })
})

describe('#3162 R5-ProfileComplete', () => {
  beforeEach(() => { apiFetch.mockReset() })
  afterEach(() => cleanup())

  it('注册资料完善页渲染四选项类型选择、无介绍信上传', async () => {
    apiFetch.mockImplementation(async () => ({ json: async () => ({ code: 20000, data: {} }) }))
    const { default: ProfileComplete } = await import('../../src/pages-weapp/profile-complete/ProfileComplete')
    const errors = await captureRender(
      <MemoryRouter initialEntries={['/profile-complete']}>
        <Routes>
          <Route path="/profile-complete" element={<ProfileComplete />} />
        </Routes>
      </MemoryRouter>,
      300
    )
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
    const text = bodyText()
    expect(typeOptionCount()).toBe(4)
    expect(countOccurrences(text, '介绍信')).toBe(0)
    expect(countOccurrences(text, '第二证件类型')).toBeGreaterThan(0)
    expect(text).toContain('请先上传身份证正反面，再上传第二证件')
    emit('UI_PROFILE_TYPE_CONTROL=4')
    emit('UI_PROFILE_INTRO_CONTROL=0')
  })
})
