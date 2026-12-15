// #3530 R1：H5 /profile/edit 薄壳复用 weapp EditProfile 时不得从 @tarojs/taro 导入
// useDidShow（H5 运行时无该命名导出 → TypeError: useDidShow is not a function）。
//
// 形态：@tarojs/taro mock 与 H5 运行时同形（默认对象存在，但不存在命名 useDidShow），
// platform mock 展开真实 browser.js（useDidShow = 挂载 + pageshow(persisted) +
// visibilitychange(visible)），仅覆写 dialog 以避免 jsdom 原生 alert。
// 被测入口是真实 H5 薄壳 src/pages/profile/edit/index（不是直接 import pages-weapp 文件）。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已静音 console.log）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, act, waitFor, cleanup, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import fs from 'node:fs'
import path from 'node:path'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (value) => (value ? 1 : 0)

// H5 运行时形状：@tarojs/taro 默认对象可调用，但没有命名 useDidShow。
const taroWithoutDidShow = {
  getCurrentInstance: () => ({ router: { params: {} } }),
  navigateTo: () => {},
  navigateBack: () => {},
  reLaunch: () => {},
  redirectTo: () => {},
  switchTab: () => {},
  showToast: () => {},
  showModal: () => {},
  getCurrentPages: () => [],
  getSystemInfoSync: () => ({ windowWidth: 375, windowHeight: 667, statusBarHeight: 20 }),
}

vi.mock('@tarojs/taro', () => ({ default: taroWithoutDidShow }))

const apiFetch = vi.fn()
const dialogToast = vi.fn()

vi.mock('../../src/services/api', () => ({
  apiFetch: (...args) => apiFetch(...args),
  getToken: () => 'test-token',
  resolveErrorMessage: (resp, fallback) => fallback,
}))

vi.mock('../../src/platform', async () => {
  const browser = await import('../../src/platform/browser')
  return {
    ...browser,
    dialog: {
      ...browser.dialog,
      toast: (...args) => dialogToast(...args),
      alert: () => Promise.resolve(),
      confirm: async () => true,
    },
  }
})

vi.mock('../../src/platform/init', () => ({
  parseJWT: () => ({ role: 'USER', sub: 'user-1' }),
}))

vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))
vi.mock('../../src/components/IdPhotoUploader', () => ({
  default: (props) => <div data-testid={`uploader-${props.side}`} />,
}))
vi.mock('../../src/i18n', () => ({ t: (s) => s }))

const FATAL_RE = /TypeError|ReferenceError|is not a function|The above error occurred|Cannot read propert/i

const USER_FIXTURE = {
  name: '林测试',
  nickname: '原昵称',
  phone: '13800000000',
  email: 'test@example.com',
  id_photo_front: '/uploads/media/front.jpg',
  id_photo_back: '/uploads/media/back.jpg',
  id_photo_other: '',
  face_verified: false,
  id_verify_status: '',
  id_verify_reject_reason: '',
}

const mockApi = () => {
  apiFetch.mockImplementation(async (url, options = {}) => {
    if ((options.method || 'GET') === 'GET' && String(url).includes('/users/me')) {
      return { json: async () => ({ code: 20000, data: USER_FIXTURE }) }
    }
    if (options.method === 'PUT') {
      return { json: async () => ({ code: 20000, data: {} }) }
    }
    return { json: async () => ({ code: 20000, data: {} }) }
  })
}

describe('R1 #3530 H5 /profile/edit useDidShow 导入来源', () => {
  beforeEach(() => {
    apiFetch.mockReset()
    dialogToast.mockReset()
  })
  afterEach(() => cleanup())

  it('R1 负例：@tarojs/taro 无命名 useDidShow，按修前形态调用抛 TypeError', async () => {
    const taroModule = await import('@tarojs/taro')
    // Vitest 的 mock proxy 对「未定义的命名导出」读取会直接抛错；两者都证明
    // 该模块与 H5 运行时同形：没有可用的命名 useDidShow。
    let namedExport
    let namedMissing = false
    try {
      namedExport = taroModule.useDidShow
    } catch (err) {
      namedMissing = true
    }
    const defaultHasDidShow = typeof taroModule.default?.useDidShow !== 'undefined'
    const noDidShow = (namedMissing || typeof namedExport === 'undefined') && !defaultHasDidShow
    emit(`R3530_H5_TARO_NO_DIDSHOW=${bit(noDidShow)}`)
    expect(noDidShow, '@tarojs/taro mock 必须与 H5 运行时同形（无 useDidShow）').toBe(true)

    let prefixError = null
    try {
      const useDidShow = taroModule.default?.useDidShow
      useDidShow(() => {})
    } catch (err) {
      prefixError = err
    }
    const prefixFails = prefixError instanceof TypeError && /not a function/i.test(String(prefixError.message))
    emit(`R3530_H5_PREFIX_SHAPE_FAILS=${bit(prefixFails)}`)
    expect(prefixFails, '修前形态必须复现 useDidShow is not a function').toBe(true)
  })

  it('R1 H5 薄壳渲染 / 改昵称保存 / visibilitychange 重取', async () => {
    mockApi()
    window.history.replaceState({}, '', '/profile/edit')

    const { default: H5EditProfileShell } = await import('../../src/pages/profile/edit/index')
    const shellLoaded = typeof H5EditProfileShell === 'function'
    emit(`R3530_H5_RENDER_SHELL_LOADED=${bit(shellLoaded)}`)
    expect(shellLoaded, 'H5 薄壳必须导出默认组件').toBe(true)

    const fatal = []
    const consoleErrorSpy = vi.spyOn(console, 'error').mockImplementation((...args) => {
      const text = args.map((a) => (a && a.stack) || String(a)).join(' ')
      if (FATAL_RE.test(text)) fatal.push(text)
    })
    let renderThrew = false
    try {
      render(
        <MemoryRouter initialEntries={['/profile/edit']}>
          <Routes>
            <Route path="/profile/edit" element={<H5EditProfileShell />} />
          </Routes>
        </MemoryRouter>,
      )
    } catch (err) {
      renderThrew = true
      fatal.push(err?.stack || String(err))
    }

    try {
      expect(renderThrew, `render 抛出致命错误:\n${fatal.join('\n\n')}`).toBe(false)
      await waitFor(() => {
        expect(screen.getByDisplayValue('原昵称')).toBeTruthy()
      }, { timeout: 5000 })

      const noFatal = fatal.length === 0
      emit(`R3530_H5_RENDER_NO_FATAL=${bit(noFatal)}`)
      expect(fatal, `fatal render errors:\n${fatal.join('\n\n')}`).toEqual([])

      const inputs = Array.from(document.querySelectorAll('input'))
      const fieldsPresent = inputs.length === 4 && inputs.every((el) => el.tagName === 'INPUT')
      const nicknameInput = inputs[1]
      const nicknamePrefilled = Boolean(nicknameInput) && nicknameInput.value === '原昵称'
      const fieldsOk = fieldsPresent && nicknamePrefilled
      emit(`R3530_H5_RENDER_FIELDS=${bit(fieldsOk)}`)
      expect(inputs.length, '四个可编辑输入框（姓名/昵称/手机号/邮箱）必须出现').toBe(4)
      expect(nicknamePrefilled, '昵称必须被 GET 用户资料预填为夹具值').toBe(true)

      const uploaderIds = Array.from(document.querySelectorAll('[data-testid^="uploader-"]'))
        .map((el) => el.getAttribute('data-testid'))
      const uploadSlotsOk = ['uploader-front', 'uploader-back', 'uploader-other']
        .every((id) => uploaderIds.includes(id))
      emit(`R3530_H5_RENDER_UPLOAD_SLOTS=${bit(uploadSlotsOk)}`)
      expect(uploadSlotsOk, '证件照三个槽位（front/back/other）必须渲染').toBe(true)

      fireEvent.input(nicknameInput, { target: { value: '新昵称' } })
      expect(nicknameInput.value).toBe('新昵称')

      const saveButton = Array.from(document.querySelectorAll('button'))
        .find((btn) => (btn.textContent || '').trim() === '保存')
      expect(saveButton, '保存按钮必须渲染').toBeTruthy()
      fireEvent.click(saveButton)

      await waitFor(() => {
        expect(apiFetch.mock.calls.some(([, options]) => options && options.method === 'PUT')).toBe(true)
      }, { timeout: 5000 })
      const putCall = apiFetch.mock.calls.find(([, options]) => options && options.method === 'PUT')
      const putBody = JSON.parse(putCall[1].body)
      const savePutNickname = putBody.nickname === '新昵称'
      emit(`R3530_H5_SAVE_PUT_NICKNAME=${bit(savePutNickname)}`)
      expect(savePutNickname, 'PUT /users/me 必须携带修改后的昵称').toBe(true)

      await waitFor(() => {
        expect(dialogToast).toHaveBeenCalledWith('保存成功')
      }, { timeout: 5000 })

      const getCount = () => apiFetch.mock.calls.filter(([url, options = {}]) => (
        (options.method || 'GET') === 'GET' && String(url).includes('/users/me')
      )).length
      const beforeRefetch = getCount()
      expect(beforeRefetch).toBeGreaterThanOrEqual(1)

      const originalVisibility = Object.getOwnPropertyDescriptor(document, 'visibilityState')
      if (document.visibilityState !== 'visible') {
        Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'visible' })
      }
      await act(async () => {
        document.dispatchEvent(new Event('visibilitychange'))
        await new Promise((resolve) => { setTimeout(resolve, 50) })
      })
      if (originalVisibility) Object.defineProperty(document, 'visibilityState', originalVisibility)

      const afterRefetch = getCount()
      const visibilityRefetch = afterRefetch > beforeRefetch
      emit(`R3530_H5_VISIBILITY_REFETCH=${bit(visibilityRefetch)}`)
      expect(visibilityRefetch, 'visibilitychange(visible) 后 platform.useDidShow 必须再次触发 GET 用户资料').toBe(true)
    } finally {
      consoleErrorSpy.mockRestore()
    }
  })

  it('R1 源码导入来源：EditProfile 的 platform 导入含 useDidShow、@tarojs/taro 导入不含', () => {
    const sourcePath = path.resolve(process.cwd(), 'src/pages-weapp/profile/edit/EditProfile.jsx')
    const lines = fs.readFileSync(sourcePath, 'utf8').split('\n')
    const taroImportLine = lines.find((line) => /from\s+['"]@tarojs\/taro['"]/.test(line)) || ''
    const platformImportLine = lines.find((line) => /from\s+['"]\.\.\/\.\.\/\.\.\/platform['"]/.test(line)) || ''
    const taroHasDidShow = /useDidShow/.test(taroImportLine)
    const platformHasDidShow = /useDidShow/.test(platformImportLine)
    emit(`R3530_H5_PREFIX_TARO_IMPORT=${bit(taroHasDidShow)}`)
    emit(`R3530_H5_PLATFORM_IMPORT=${bit(platformHasDidShow)}`)
    expect(taroHasDidShow, '@tarojs/taro 导入行不得包含 useDidShow').toBe(false)
    expect(platformHasDidShow, '../../../platform 导入行必须包含 useDidShow').toBe(true)
  })
})
