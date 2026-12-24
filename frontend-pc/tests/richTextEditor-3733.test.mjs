// #3733 R1 — shared PC rich text editor helper unit tests (node --test).
import test from 'node:test'
import assert from 'node:assert/strict'
import {
  RICH_TEXT_TOOLBAR_CONTAINER,
  insertImageAtCursor,
  createImageHandler,
  createRichTextModules,
} from '../src/utils/richTextEditor.js'

const bit = (v) => (v ? '1' : '0')

function makeQuill({ selection = { index: 5 }, length = 12 } = {}) {
  const calls = { insertEmbed: [], setSelection: [], getSelection: 0 }
  return {
    calls,
    getSelection() {
      calls.getSelection += 1
      return selection
    },
    getLength() {
      return length
    },
    insertEmbed(index, format, url) {
      calls.insertEmbed.push([index, format, url])
    },
    setSelection(index) {
      calls.setSelection.push(index)
    },
  }
}

function makeInput() {
  return {
    type: 'file',
    accept: 'image/*',
    files: [],
    clicked: 0,
    onchange: null,
    click() { this.clicked += 1 },
  }
}

function setupHandler({ quill, uploadFile, notifyError } = {}) {
  const input = makeInput()
  const errors = []
  const handler = createImageHandler({
    getQuill: () => quill,
    uploadFile: uploadFile || (async () => ({ code: 20000, data: { url: '/uploads/a.png' } })),
    notifyError: notifyError || ((msg) => errors.push(msg)),
    createFileInput: () => input,
  })
  return { handler, input, errors }
}

async function pickAndChange(handler, input, files = [{ name: 'a.png' }]) {
  await handler(true)
  input.files = files
  await input.onchange()
}

test('R1 cursor insert: selection index + fallback to end + null quill', () => {
  const q1 = makeQuill({ selection: { index: 5 } })
  const ok1 = insertImageAtCursor(q1, '/uploads/a.png')
  const atSelection = ok1 === true
    && q1.calls.insertEmbed.length === 1
    && q1.calls.insertEmbed[0][0] === 5
    && q1.calls.insertEmbed[0][1] === 'image'
    && q1.calls.insertEmbed[0][2] === '/uploads/a.png'
    && q1.calls.setSelection[0] === 6

  const q2 = makeQuill({ selection: null, length: 12 })
  const ok2 = insertImageAtCursor(q2, '/uploads/b.png')
  const fallbackEnd = ok2 === true
    && q2.calls.insertEmbed.length === 1
    && q2.calls.insertEmbed[0][0] === 12
    && q2.calls.setSelection[0] === 13

  const nullQuill = insertImageAtCursor(null, '/uploads/c.png') === false

  console.log(`T3733_CURSOR_INSERT_AT_SELECTION=${bit(atSelection)}`)
  console.log(`T3733_CURSOR_FALLBACK_END=${bit(fallbackEnd)}`)
  assert.equal(atSelection, true, 'insertEmbed/setSelection must use selection index')
  assert.equal(fallbackEnd, true, 'missing selection must insert at getLength()')
  assert.equal(nullQuill, true, 'null quill returns false')
})

test('R1 handler ignores toolbar value and inserts into bound editor', async () => {
  const quill = makeQuill()
  const { handler, input, errors } = setupHandler({ quill })
  await pickAndChange(handler, input)
  const ignored = quill.calls.insertEmbed.length === 1 && input.clicked === 1
    && input.type === 'file' && input.accept === 'image/*'
  const successNoError = errors.length === 0
  console.log(`T3733_HANDLER_IGNORES_TOOLBAR_VALUE=${bit(ignored)}`)
  console.log(`T3733_UPLOAD_SUCCESS_NO_ERROR=${bit(successNoError)}`)
  assert.equal(ignored, true, 'handler must ignore toolbar value arg')
  assert.equal(successNoError, true, 'successful upload must not notify error')
})

test('R1 handler explicit failure messages', async () => {
  const q1 = makeQuill()
  const s1 = setupHandler({ quill: q1, uploadFile: async () => ({ code: 50000, message: '服务端拒绝' }) })
  await pickAndChange(s1.handler, s1.input)
  const failMessage = s1.errors.length === 1 && s1.errors[0] === '服务端拒绝' && q1.calls.insertEmbed.length === 0

  const q2 = makeQuill()
  const s2 = setupHandler({ quill: q2, uploadFile: async () => ({ code: 50000 }) })
  await pickAndChange(s2.handler, s2.input)
  const failDefault = s2.errors.length === 1 && s2.errors[0] === '图片上传失败' && q2.calls.insertEmbed.length === 0

  const q3 = makeQuill()
  const s3 = setupHandler({ quill: q3, uploadFile: async () => { throw new Error('network') } })
  await pickAndChange(s3.handler, s3.input)
  const throwDefault = s3.errors.length === 1 && s3.errors[0] === '图片上传失败' && q3.calls.insertEmbed.length === 0

  const missing = makeQuill()
  const s4 = setupHandler({ quill: undefined })
  await pickAndChange(s4.handler, s4.input)
  const editorMissing = s4.errors.length === 1 && s4.errors[0] === '图片上传失败'

  console.log(`T3733_UPLOAD_FAIL_MESSAGE=${bit(failMessage)}`)
  console.log(`T3733_UPLOAD_FAIL_DEFAULT=${bit(failDefault)}`)
  console.log(`T3733_UPLOAD_THROW_DEFAULT=${bit(throwDefault)}`)
  console.log(`T3733_EDITOR_MISSING_TOAST=${bit(editorMissing)}`)
  assert.equal(failMessage, true, 'business message must be surfaced')
  assert.equal(failDefault, true, 'missing message falls back to 图片上传失败')
  assert.equal(throwDefault, true, 'thrown error falls back to 图片上传失败')
  assert.equal(editorMissing, true, 'missing editor must notify instead of silent return')
})

test('R1 multi-instance isolation', async () => {
  const qA = makeQuill()
  const qB = makeQuill()
  const a = setupHandler({ quill: qA })
  const b = setupHandler({ quill: qB, uploadFile: async () => ({ code: 20000, data: { url: '/uploads/b.png' } }) })
  await pickAndChange(a.handler, a.input)
  const isolatedInitial = qA.calls.insertEmbed.length === 1 && qB.calls.insertEmbed.length === 0
  await pickAndChange(b.handler, b.input)
  const isolated = isolatedInitial
    && qA.calls.insertEmbed.length === 1
    && qB.calls.insertEmbed.length === 1
    && qB.calls.insertEmbed[0][2] === '/uploads/b.png'
  console.log(`T3733_MULTI_INSTANCE_ISOLATED=${bit(isolated)}`)
  assert.equal(isolated, true, 'each handler must only touch its bound editor')
})

test('R1 createRichTextModules provides toolbar container and image handler', () => {
  const quill = makeQuill()
  const input = makeInput()
  const errors = []
  const modules = createRichTextModules({
    getQuill: () => quill,
    uploadFile: async () => ({ code: 20000, data: { url: '/uploads/m.png' } }),
    notifyError: (msg) => errors.push(msg),
    createFileInput: () => input,
  })
  assert.deepEqual(modules.toolbar.container, RICH_TEXT_TOOLBAR_CONTAINER)
  assert.equal(typeof modules.toolbar.handlers.image, 'function')
  assert.equal(errors.length, 0)
})
