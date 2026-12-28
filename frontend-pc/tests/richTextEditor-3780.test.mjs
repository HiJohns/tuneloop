// #3780 R1 — PC rich text editor cursor capture, upload state and duplicate guard.
import test from 'node:test'
import assert from 'node:assert/strict'
import {
  captureSelection,
  insertImageAtCursor,
  createImageHandler,
  createRichTextModules,
} from '../src/utils/richTextEditor.js'

const bit = (v) => (v ? '1' : '0')

function makeQuill(initialSelection = { index: 5, length: 0 }) {
  const calls = { insertEmbed: [], setSelection: [], getSelection: [] }
  let selection = initialSelection
  return {
    calls,
    setSelectionValue(value) { selection = value },
    getSelection(...args) {
      calls.getSelection.push(args)
      return selection
    },
    getLength() { return 12 },
    insertEmbed(index, format, url) { calls.insertEmbed.push([index, format, url]) },
    setSelection(index) { calls.setSelection.push(index) },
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

function deferred() {
  let resolve
  let reject
  const promise = new Promise((res, rej) => { resolve = res; reject = rej })
  return { promise, resolve, reject }
}

test('R1 captures selection at toolbar click and inserts at saved range after delayed upload', async () => {
  const quill = makeQuill({ index: 5, length: 0 })
  const input = makeInput()
  const upload = deferred()
  const states = []
  const handler = createImageHandler({
    getQuill: () => quill,
    uploadFile: () => upload.promise,
    notifyError: () => {},
    createFileInput: () => input,
    onUploadStateChange: (v) => states.push(v),
  })

  await handler('image-toolbar-value')
  const capturedAtClick = quill.calls.getSelection.length === 1
    && quill.calls.getSelection[0].length === 0 // capture must not call getSelection(true)
  const directCapture = captureSelection(quill)

  // Simulate the user selection being lost/changed while the async upload runs.
  quill.setSelectionValue({ index: 0, length: 0 })
  input.files = [{ name: '3780.png' }]
  const change = input.onchange()
  const started = states[0] === true
  upload.resolve({ code: 20000, data: { url: '/uploads/3780.png' } })
  await change

  const inserted = quill.calls.insertEmbed.length === 1
    && quill.calls.insertEmbed[0][0] === 5
    && quill.calls.insertEmbed[0][1] === 'image'
    && quill.calls.insertEmbed[0][2] === '/uploads/3780.png'
  const selectionRestored = quill.calls.setSelection.length === 1 && quill.calls.setSelection[0] === 6

  console.log(`RT3780_CURSOR_CAPTURED_AT_CLICK=${bit(capturedAtClick && directCapture?.index === 5)}`)
  console.log(`RT3780_CURSOR_INSERT_AT_SAVED_RANGE=${bit(inserted)}`)
  console.log(`RT3780_SELECTION_RESTORED_AFTER_UPLOAD=${bit(selectionRestored)}`)
  assert.equal(capturedAtClick && directCapture?.index === 5, true, 'selection must be captured at toolbar click')
  assert.equal(started, true, 'upload state must flip to true before await')
  assert.equal(inserted, true, 'image must be inserted at saved range index 5, not 0')
  assert.equal(selectionRestored, true, 'selection must be restored after the inserted image')
})

test('R1 upload state true→false and duplicate trigger blocked while uploading', async () => {
  const quill = makeQuill()
  const inputs = []
  let uploadCalls = 0
  const upload = deferred()
  const states = []
  const handler = createImageHandler({
    getQuill: () => quill,
    uploadFile: () => {
      uploadCalls += 1
      return upload.promise
    },
    notifyError: () => {},
    createFileInput: () => {
      const input = makeInput()
      inputs.push(input)
      return input
    },
    onUploadStateChange: (v) => states.push(v),
  })

  await handler()
  inputs[0].files = [{ name: 'a.png' }]
  const change = inputs[0].onchange()
  const stateStart = states.length === 1 && states[0] === true
  // Duplicate toolbar click while uploading must be ignored.
  await handler()
  const noNewInput = inputs.length === 1
  upload.resolve({ code: 20000, data: { url: '/uploads/a.png' } })
  await change
  const stateEnd = states.length === 2 && states[1] === false
  const duplicateBlocked = uploadCalls === 1 && noNewInput

  console.log(`RT3780_UPLOAD_STATE_START_END=${bit(stateStart && stateEnd)}`)
  console.log(`RT3780_DUPLICATE_UPLOAD_BLOCKED=${bit(duplicateBlocked)}`)
  assert.equal(stateStart && stateEnd, true, 'upload state must be true then false')
  assert.equal(duplicateBlocked, true, 'duplicate upload must be blocked')
  assert.equal(quill.calls.insertEmbed[0][0], 5)
})

test('R1 upload failure resets state and notifies error', async () => {
  const quill = makeQuill()
  const input = makeInput()
  const states = []
  const errors = []
  const handler = createImageHandler({
    getQuill: () => quill,
    uploadFile: async () => { throw new Error('network') },
    notifyError: (msg) => errors.push(msg),
    createFileInput: () => input,
    onUploadStateChange: (v) => states.push(v),
  })
  await handler()
  input.files = [{ name: 'fail.png' }]
  await input.onchange()
  const reset = states.length === 2 && states[0] === true && states[1] === false
  const notified = errors.length === 1 && errors[0] === '图片上传失败'
  const noInsert = quill.calls.insertEmbed.length === 0

  console.log(`RT3780_UPLOAD_STATE_RESET_ON_FAILURE=${bit(reset && notified && noInsert)}`)
  assert.equal(reset && notified && noInsert, true, 'failed upload must reset state and notify error')
})

test('R1 createRichTextModules forwards onUploadStateChange', () => {
  const quill = makeQuill()
  const input = makeInput()
  const states = []
  const modules = createRichTextModules({
    getQuill: () => quill,
    uploadFile: async () => ({ code: 20000, data: { url: '/uploads/mod.png' } }),
    notifyError: () => {},
    createFileInput: () => input,
    onUploadStateChange: (v) => states.push(v),
  })
  assert.equal(typeof modules.toolbar.handlers.image, 'function')
  return modules.toolbar.handlers.image().then(async () => {
    input.files = [{ name: 'mod.png' }]
    await input.onchange()
    assert.deepEqual(states, [true, false])
  })
})

test('R1 negatives: no-capture inserts at 0 and no-guard allows duplicate upload', async () => {
  // NoCapture negative: same quill/selection timeline, but the legacy path
  // calls getSelection(true) after upload when the selection has collapsed to 0.
  const quill = makeQuill({ index: 5, length: 0 })
  quill.setSelectionValue({ index: 0, length: 0 })
  insertImageAtCursor(quill, '/uploads/legacy.png', null)
  const legacyInsertedAtStart = quill.calls.insertEmbed[0]?.[0] === 0
  const noCaptureRed = legacyInsertedAtStart === true

  // NoGuard negative: legacy handler without the uploading flag lets two
  // concurrent uploads pass through.
  let legacyUploadCalls = 0
  const pending = []
  const legacyHandler = async () => {
    const input = makeInput()
    input.onchange = async () => {
      legacyUploadCalls += 1
      await new Promise((resolve) => pending.push(resolve))
    }
    input.click()
    return input
  }
  const in1 = await legacyHandler()
  const in2 = await legacyHandler()
  in1.files = [{ name: '1.png' }]
  in2.files = [{ name: '2.png' }]
  const ch1 = in1.onchange()
  const ch2 = in2.onchange()
  const noGuardRed = legacyUploadCalls === 2
  pending.forEach((resolve) => resolve())
  await Promise.all([ch1, ch2])

  console.log(`RT3780_NEGATIVE_NO_CAPTURE_RED=${bit(noCaptureRed)}`)
  console.log(`RT3780_NEGATIVE_NO_GUARD_RED=${bit(noGuardRed)}`)
  assert.equal(noCaptureRed, true, 'no-capture negative must land at index 0 and be detected')
  assert.equal(noGuardRed, true, 'no-guard negative must issue 2 uploads and be detected')
})
