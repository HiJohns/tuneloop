// #3874: PC banner manage thumbnail placeholder + missing-file hint via real
// Vite SSR renderToStaticMarkup (frontend-pc has no vitest/jsdom, #3301 范式).
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import React from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { createServer } from 'vite'

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

let viteServer = null
let BannerThumbnail = null
async function ensureBannerThumbnail() {
  if (BannerThumbnail) return BannerThumbnail
  const root = fileURLToPath(new URL('..', import.meta.url))
  viteServer = await createServer({
    root,
    server: { middlewareMode: true },
    appType: 'custom',
    logLevel: 'silent',
  })
  const mod = await viteServer.ssrLoadModule('/src/pages/System/BannerThumbnail.jsx')
  BannerThumbnail = mod.default
  return BannerThumbnail
}

async function renderThumbnail(props) {
  const Component = await ensureBannerThumbnail()
  return renderToStaticMarkup(React.createElement(Component, props))
}

after(async () => {
  if (viteServer) await viteServer.close()
})

test('fileExists=false renders missing placeholder and warning text without img', async () => {
  const html = await renderThumbnail({ url: '/uploads/media/missing.webp', fileExists: false })
  const placeholder = html.includes('data-testid="banner-thumb-missing"') && html.includes('图片缺失')
  const warning = html.includes('图片文件缺失') && html.includes('data-testid="banner-thumb-missing-hint"')
  emit('PC_MISSING_FILE_PLACEHOLDER_VISIBLE', placeholder ? 1 : 0)
  emit('PC_MISSING_FILE_WARNING_TEXT', warning ? 1 : 0)
  assert.equal(placeholder, true)
  assert.equal(warning, true)
  assert.equal(html.includes('<img'), false)
})

test('fileExists=true renders the image and no missing warning', async () => {
  const html = await renderThumbnail({ url: '/uploads/media/valid.webp', fileExists: true })
  const hasImage = html.includes('<img') && html.includes('/uploads/media/valid.webp')
  const noWarning = !html.includes('图片文件缺失') && !html.includes('图片缺失')
  emit('PC_EXISTING_FILE_RENDERS_IMAGE', hasImage ? 1 : 0)
  emit('PC_EXISTING_FILE_NO_WARNING', noWarning ? 1 : 0)
  assert.equal(hasImage, true)
  assert.equal(noWarning, true)
})

test('fileExists=undefined (legacy backend) still renders image, not missing placeholder', async () => {
  const html = await renderThumbnail({ url: '/uploads/media/legacy.webp' })
  assert.equal(html.includes('<img'), true)
  assert.equal(html.includes('图片文件缺失'), false)
})

test('BannerManagePage wires BannerThumbnail and contiguous sort_order reorder', () => {
  const source = readFileSync(
    fileURLToPath(new URL('../src/pages/System/BannerManagePage.jsx', import.meta.url)),
    'utf8'
  )
  assert.equal(source.includes('BannerThumbnail'), true)
  assert.equal(source.includes('file_exists'), true)
  assert.equal(source.includes('const sortOrder = i + 1'), true)
  assert.equal(source.includes('bannerApi.update(item.id, { sort_order: sortOrder })'), true)
})
